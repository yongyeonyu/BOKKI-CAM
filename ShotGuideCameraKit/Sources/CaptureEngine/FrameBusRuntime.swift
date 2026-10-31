import CoreVideo
import Foundation

/// One frame as a consumer sees it. `pixelBuffer` is the camera's own buffer for reference
/// consumers (valid only inside the callback) and a pooled IOSurface copy for consumers
/// that declared `retainsBeyondCallback`.
public struct FrameBusFrame: @unchecked Sendable {
    public let pixelBuffer: CVPixelBuffer
    public let timestampSeconds: Double
    public let isOwnedCopy: Bool
}

public struct FrameBusStatistics: Equatable, Sendable {
    public var published = 0
    public var deliveries = 0
    public var copies = 0
    /// Retaining deliveries skipped because the pool was at its governor limit. Never a
    /// recording frame: the recording path does not go through the bus in P2.
    public var poolExhaustedDrops = 0
}

/// ENGV2BUS01: the running half of `FrameBusSchedule`. Called on the capture frame queue.
/// Reference consumers read the camera buffer directly; retaining consumers share one
/// copy per frame from an IOSurface-backed pool whose size the governor sets.
public final class FrameBus: @unchecked Sendable {
    public typealias Handler = @Sendable (FrameBusFrame) -> Void

    private struct Consumer {
        var demand: FrameConsumerDemand
        var handler: Handler
    }

    private let lock = NSLock()
    private var consumers: [Consumer] = []
    private var schedule = FrameBusSchedule()
    private var pool: OwnedFramePool?
    private var retainedLimit: Int
    private var stats = FrameBusStatistics()

    public init(retainedFrameLimit: Int = 6) {
        retainedLimit = max(1, retainedFrameLimit)
    }

    public var statistics: FrameBusStatistics { lock.withLock { stats } }
    public var consumerIDs: [String] { lock.withLock { consumers.map(\.demand.id) } }

    /// Adds or replaces the consumer with `demand.id`.
    public func register(_ demand: FrameConsumerDemand, handler: @escaping Handler) {
        lock.withLock {
            consumers.removeAll { $0.demand.id == demand.id }
            schedule.remove(demand.id)
            consumers.append(Consumer(demand: demand, handler: handler))
        }
    }

    public func unregister(_ id: String) {
        lock.withLock {
            consumers.removeAll { $0.demand.id == id }
            schedule.remove(id)
        }
    }

    /// `EngineResourcePlan.retainedPreviewFrames`. Takes effect on the next pool allocation.
    public func setRetainedFrameLimit(_ limit: Int) {
        lock.withLock {
            retainedLimit = max(1, limit)
            pool?.limit = retainedLimit
        }
    }

    /// Releases the copy pool (leaving the camera screen, memory warning).
    public func releasePool() {
        lock.withLock { pool = nil }
    }

    public func publish(_ pixelBuffer: CVPixelBuffer, timestampSeconds: Double) {
        let (due, copy): ([(Handler, Bool)], CVPixelBuffer?) = lock.withLock {
            stats.published += 1
            let demands = consumers.map(\.demand)
            let deliveries = schedule.deliveries(for: demands, at: timestampSeconds)
            guard !deliveries.isEmpty else { return ([], nil) }
            var copy: CVPixelBuffer?
            if FrameBusSchedule.copiesNeeded(deliveries) > 0 {
                copy = ownedCopy(of: pixelBuffer)
            }
            var due: [(Handler, Bool)] = []
            for delivery in deliveries {
                guard let consumer = consumers.first(where: { $0.demand.id == delivery.id }) else { continue }
                if delivery.needsOwnedCopy && copy == nil {
                    stats.poolExhaustedDrops += 1
                    continue
                }
                due.append((consumer.handler, delivery.needsOwnedCopy))
            }
            stats.deliveries += due.count
            return (due, copy)
        }
        for (handler, owned) in due {
            if owned, let copy {
                handler(FrameBusFrame(pixelBuffer: copy, timestampSeconds: timestampSeconds, isOwnedCopy: true))
            } else {
                handler(FrameBusFrame(pixelBuffer: pixelBuffer, timestampSeconds: timestampSeconds, isOwnedCopy: false))
            }
        }
    }

    /// Lock held.
    private func ownedCopy(of source: CVPixelBuffer) -> CVPixelBuffer? {
        let key = OwnedFramePool.Key(source)
        if pool?.key != key {
            pool = OwnedFramePool(key: key, limit: retainedLimit)
        }
        guard let destination = pool?.make(),
              PixelBufferPlaneCopier.copy(source, to: destination) else { return nil }
        CVBufferPropagateAttachments(source, destination)
        stats.copies += 1
        return destination
    }
}

/// IOSurface-backed buffers of one format and size. Allocation stops at `limit` buffers
/// alive at once, so a slow retaining consumer cannot grow memory.
final class OwnedFramePool {
    struct Key: Equatable {
        let format: OSType
        let width: Int
        let height: Int

        init(_ buffer: CVPixelBuffer) {
            format = CVPixelBufferGetPixelFormatType(buffer)
            width = CVPixelBufferGetWidth(buffer)
            height = CVPixelBufferGetHeight(buffer)
        }
    }

    let key: Key
    var limit: Int
    private let pool: CVPixelBufferPool?

    init(key: Key, limit: Int) {
        self.key = key
        self.limit = limit
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: key.format,
            kCVPixelBufferWidthKey: key.width,
            kCVPixelBufferHeightKey: key.height,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [CFString: Any],
            kCVPixelBufferMetalCompatibilityKey: true
        ]
        var created: CVPixelBufferPool?
        CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary, &created)
        pool = created
    }

    func make() -> CVPixelBuffer? {
        guard let pool else { return nil }
        var buffer: CVPixelBuffer?
        let auxiliary = [kCVPixelBufferPoolAllocationThresholdKey: limit] as CFDictionary
        let status = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(kCFAllocatorDefault, pool, auxiliary, &buffer)
        return status == kCVReturnSuccess ? buffer : nil
    }
}
