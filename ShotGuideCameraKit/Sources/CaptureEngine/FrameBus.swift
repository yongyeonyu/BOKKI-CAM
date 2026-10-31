import CoreVideo
import Foundation

/// ARCHHW1031 / H1·H2: `CameraSensorDriver` copied every accepted frame row by row on the
/// CPU before any consumer saw it, and the scopes copied a whole frame to read about 12k
/// samples. The frame bus hands each consumer a reference to the camera's own buffer and
/// copies only for a consumer that keeps the frame after the callback returns.
public struct FrameConsumerDemand: Equatable, Sendable {
    public let id: String
    /// Shortest gap between two frames this consumer wants, in seconds. 0 means every frame.
    public let minimumIntervalSeconds: Double
    /// True when the consumer holds the buffer after the callback returns (a recording FIFO,
    /// an async render). The camera recycles its buffers, so such a consumer gets a copy.
    public let retainsBeyondCallback: Bool

    public init(id: String, minimumIntervalSeconds: Double, retainsBeyondCallback: Bool) {
        self.id = id
        self.minimumIntervalSeconds = max(0, minimumIntervalSeconds.isFinite ? minimumIntervalSeconds : 0)
        self.retainsBeyondCallback = retainsBeyondCallback
    }
}

public struct FrameDelivery: Equatable, Sendable {
    public let id: String
    public let needsOwnedCopy: Bool
}

/// Which consumers get a frame at `timestamp`, and which of them need an owned copy.
public struct FrameBusSchedule: Sendable {
    private var lastDelivered: [String: Double] = [:]

    public init() {}

    public mutating func deliveries(for demands: [FrameConsumerDemand], at timestamp: Double) -> [FrameDelivery] {
        guard timestamp.isFinite else { return [] }
        var result: [FrameDelivery] = []
        for demand in demands {
            if let last = lastDelivered[demand.id],
               timestamp >= last,
               timestamp - last < demand.minimumIntervalSeconds {
                continue
            }
            // A timestamp that went backwards (a new session) restarts the consumer's cadence.
            lastDelivered[demand.id] = timestamp
            result.append(FrameDelivery(id: demand.id, needsOwnedCopy: demand.retainsBeyondCallback))
        }
        return result
    }

    public mutating func remove(_ id: String) {
        lastDelivered[id] = nil
    }

    /// At most one copy per frame, however many consumers keep it: they share the copy.
    public static func copiesNeeded(_ deliveries: [FrameDelivery]) -> Int {
        deliveries.contains(where: \.needsOwnedCopy) ? 1 : 0
    }
}

public enum PixelBufferPlaneCopier {
    public enum Path: Equatable, Sendable {
        case wholePlane
        case rowByRow
    }

    /// One `memcpy` per plane when both buffers have the same row stride; row by row only
    /// when padding differs.
    public static func path(sourceBytesPerRow: Int, destinationBytesPerRow: Int) -> Path {
        sourceBytesPerRow == destinationBytesPerRow ? .wholePlane : .rowByRow
    }

    /// Copies `source` into `destination`. Both must have the same format and size.
    @discardableResult
    public static func copy(_ source: CVPixelBuffer, to destination: CVPixelBuffer) -> Bool {
        guard CVPixelBufferGetPixelFormatType(source) == CVPixelBufferGetPixelFormatType(destination),
              CVPixelBufferGetWidth(source) == CVPixelBufferGetWidth(destination),
              CVPixelBufferGetHeight(source) == CVPixelBufferGetHeight(destination) else { return false }
        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(destination, [])
        defer {
            CVPixelBufferUnlockBaseAddress(destination, [])
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
        }
        let planes = CVPixelBufferGetPlaneCount(source)
        guard planes == CVPixelBufferGetPlaneCount(destination) else { return false }
        if planes == 0 {
            guard let from = CVPixelBufferGetBaseAddress(source),
                  let to = CVPixelBufferGetBaseAddress(destination) else { return false }
            copyPlane(from: from, sourceStride: CVPixelBufferGetBytesPerRow(source),
                      to: to, destinationStride: CVPixelBufferGetBytesPerRow(destination),
                      height: CVPixelBufferGetHeight(source))
            return true
        }
        for plane in 0..<planes {
            guard let from = CVPixelBufferGetBaseAddressOfPlane(source, plane),
                  let to = CVPixelBufferGetBaseAddressOfPlane(destination, plane) else { return false }
            copyPlane(from: from, sourceStride: CVPixelBufferGetBytesPerRowOfPlane(source, plane),
                      to: to, destinationStride: CVPixelBufferGetBytesPerRowOfPlane(destination, plane),
                      height: CVPixelBufferGetHeightOfPlane(source, plane))
        }
        return true
    }

    private static func copyPlane(
        from: UnsafeRawPointer, sourceStride: Int,
        to: UnsafeMutableRawPointer, destinationStride: Int,
        height: Int
    ) {
        switch path(sourceBytesPerRow: sourceStride, destinationBytesPerRow: destinationStride) {
        case .wholePlane:
            memcpy(to, from, sourceStride * height)
        case .rowByRow:
            let rowBytes = min(sourceStride, destinationStride)
            for row in 0..<height {
                memcpy(to + row * destinationStride, from + row * sourceStride, rowBytes)
            }
        }
    }
}
