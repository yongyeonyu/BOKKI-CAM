@preconcurrency import AVFoundation
import CoreGraphics
import CoreMotion
import CoreMedia
import CoreVideo
import Foundation

/// Per-frame horizon correction is intentionally a Video-only capture feature.
/// The existing RotationCoordinator remains responsible for the sensor-to-device
/// base orientation; this mode corrects the changing roll in each delivered frame.
enum HorizonLockMode: String, CaseIterable, Codable, Sendable {
    case off
    case level15 = "level_15"
    case lock360 = "360_lock"

    static let level: Self = .level15
    static let full360: Self = .lock360

    var isEnabled: Bool { self != .off }

    var maximumCorrectionDegrees: Double {
        switch self {
        case .off: 0
        case .level15: 15
        case .lock360: .infinity
        }
    }

    /// Full-turn correction is unbounded. A rectangle's worst-case crop is
    /// periodic every 180 degrees, so the crop remains a fixed finite value.
    var fixedCropMaximumDegrees: Double {
        switch self {
        case .off: 0
        case .level15: 15
        case .lock360: 180
        }
    }

    var displayName: String {
        switch self {
        case .off: "Off"
        case .level15: "Level ±15°"
        case .lock360: "360 Lock"
        }
    }
}

struct HorizonLockSupport: Equatable, Sendable {
    let mode: HorizonLockMode
    let isSupported: Bool
    let reason: String?
    let sourceWidth: Int
    let sourceHeight: Int
    let frameRate: Double

    static func supported(
        mode: HorizonLockMode,
        width: Int = 0,
        height: Int = 0,
        frameRate: Double = 0
    ) -> Self {
        Self(
            mode: mode,
            isSupported: true,
            reason: nil,
            sourceWidth: width,
            sourceHeight: height,
            frameRate: frameRate
        )
    }

    static func unsupported(_ mode: HorizonLockMode, reason: String) -> Self {
        Self(
            mode: mode,
            isSupported: false,
            reason: reason,
            sourceWidth: 0,
            sourceHeight: 0,
            frameRate: 0
        )
    }
}

struct HorizonLockTransform: Equatable, Sendable {
    /// The original capture PTS, in the same clock domain as the source sample.
    let presentationTimestamp: Double
    /// The source PTS mapped to the host clock used by Core Motion.
    let hostTimestamp: Double
    /// The physical roll correction rendered into the pixel buffer.
    let rotationDegrees: Double
    /// A fixed per-session overscan. It never changes with the current roll.
    let cropScale: Double
    let sourceWidth: Int
    let sourceHeight: Int

    var isIdentity: Bool {
        abs(rotationDegrees) < 0.000_001 && abs(cropScale - 1) < 0.000_001
    }

    var affineTransform: CGAffineTransform {
        let centerX = CGFloat(sourceWidth) / 2
        let centerY = CGFloat(sourceHeight) / 2
        return CGAffineTransform(translationX: centerX, y: centerY)
            .rotated(by: CGFloat(rotationDegrees * .pi / 180))
            .scaledBy(x: CGFloat(cropScale), y: CGFloat(cropScale))
            .translatedBy(x: -centerX, y: -centerY)
    }
}

/// The transformed sample buffer and its exact timestamped transform. Both
/// preview and recording consume this same object in CameraVideoDataMultiplexer.
struct HorizonLockFrame {
    let sampleBuffer: CMSampleBuffer
    let transform: HorizonLockTransform
}

protocol HorizonLockMediaSink: AnyObject {
    func appendVideo(_ sampleBuffer: CMSampleBuffer)
    func appendAudio(_ sampleBuffer: CMSampleBuffer, routeID: String)
    func setPaused(_ paused: Bool)
    func finish() async throws -> URL
    func cancel()
}

struct HorizonLockMotionSample: Equatable, Sendable {
    let hostTimestamp: Double
    let rollRadians: Double

    init(hostTimestamp: Double, rollRadians: Double) {
        self.hostTimestamp = hostTimestamp
        self.rollRadians = rollRadians
    }
}

protocol HorizonLockMotionSource: AnyObject {
    var isAvailable: Bool { get }
    @discardableResult
    func start(_ handler: @escaping (HorizonLockMotionSample) -> Void) -> Bool
    func stop()
}

/// Maps device gravity roll to the optical image plane using the physical
/// cardinal output orientation and front-camera mirroring. This is deliberately
/// independent of AVCaptureConnection's sensor-to-upright rotation angle.
struct HorizonLockFrameOrientation: Equatable, Sendable {
    let baseRotationDegrees: Double
    let isMirrored: Bool

    init(baseRotationDegrees: Double = 0, isMirrored: Bool = false) {
        self.baseRotationDegrees = baseRotationDegrees.isFinite ? baseRotationDegrees : 0
        self.isMirrored = isMirrored
    }

    func opticalRollRadians(from deviceRollRadians: Double) -> Double {
        guard deviceRollRadians.isFinite else { return 0 }
        var roll = deviceRollRadians - baseRotationDegrees * .pi / 180
        roll.formTruncatingRemainder(dividingBy: 2 * .pi)
        if roll > .pi { roll -= 2 * .pi }
        if roll < -.pi { roll += 2 * .pi }
        return isMirrored ? -roll : roll
    }
}

/// Emits gravity-derived image-plane roll with Core Motion's boot-relative
/// timestamp. The timestamp is aligned to the capture PTS in the frame
/// processor through CMSyncConvertTime, never through callback delivery time.
final class CoreMotionHorizonLockSource: HorizonLockMotionSource, @unchecked Sendable {
    private let manager = CMMotionManager()
    private let lock = NSLock()
    private var handler: ((HorizonLockMotionSample) -> Void)?
    private lazy var queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.taption.shotguide.horizon-lock.motion"
        queue.qualityOfService = .userInteractive
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    var isAvailable: Bool { manager.isDeviceMotionAvailable }

    @discardableResult
    func start(_ handler: @escaping (HorizonLockMotionSample) -> Void) -> Bool {
        guard isAvailable else { return false }
        stop()
        lock.withLock {
            self.handler = handler
        }
        manager.deviceMotionUpdateInterval = 1.0 / 120.0
        manager.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: queue) { [weak self] motion, _ in
            guard let self, let motion,
                  let roll = Self.rollRadians(
                    gravityX: motion.gravity.x,
                    gravityY: motion.gravity.y
                  ) else { return }
            let callback = self.lock.withLock { self.handler }
            callback?(HorizonLockMotionSample(
                hostTimestamp: motion.timestamp,
                rollRadians: roll
            ))
        }
        return manager.isDeviceMotionActive
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
        lock.withLock {
            handler = nil
        }
    }

    static func rollRadians(gravityX: Double, gravityY: Double) -> Double? {
        guard gravityX.isFinite, gravityY.isFinite else { return nil }
        let magnitude = hypot(gravityX, gravityY)
        guard magnitude >= 0.1 else { return nil }
        return atan2(-gravityX, -gravityY)
    }
}

/// Thread-safe timestamped motion history. Samples are unwrapped before
/// interpolation, so a crossing from +π to -π remains a small motion.
final class HorizonLockMotionTimeline: @unchecked Sendable {
    private struct Entry {
        let timestamp: Double
        let rawRoll: Double
        let unwrappedRoll: Double
    }

    private let lock = NSLock()
    private var entries: [Entry] = []

    func reset() {
        lock.withLock { entries.removeAll(keepingCapacity: true) }
    }

    func append(_ sample: HorizonLockMotionSample) {
        guard sample.hostTimestamp.isFinite, sample.rollRadians.isFinite else { return }
        lock.lock()
        defer { lock.unlock() }
        if let last = entries.last, sample.hostTimestamp <= last.timestamp {
            return
        }
        let unwrapped = entries.last.map {
            $0.unwrappedRoll + Self.shortestAngle(sample.rollRadians - $0.rawRoll)
        } ?? sample.rollRadians
        entries.append(Entry(
            timestamp: sample.hostTimestamp,
            rawRoll: sample.rollRadians,
            unwrappedRoll: unwrapped
        ))
        if entries.count > 256 {
            entries.removeFirst(entries.count - 256)
        }
    }

    func rollRadians(at timestamp: Double) -> Double? {
        guard timestamp.isFinite else { return nil }
        lock.lock()
        defer { lock.unlock() }
        guard let first = entries.first else { return nil }
        guard timestamp > first.timestamp else { return first.unwrappedRoll }
        guard let last = entries.last else { return nil }
        guard timestamp < last.timestamp else { return last.unwrappedRoll }
        guard let upperIndex = entries.firstIndex(where: { $0.timestamp >= timestamp }) else {
            return last.unwrappedRoll
        }
        let upper = entries[upperIndex]
        let lower = entries[max(0, upperIndex - 1)]
        let duration = upper.timestamp - lower.timestamp
        guard duration > 0 else { return upper.unwrappedRoll }
        let fraction = min(1, max(0, (timestamp - lower.timestamp) / duration))
        return lower.unwrappedRoll + (upper.unwrappedRoll - lower.unwrappedRoll) * fraction
    }

    private static func shortestAngle(_ radians: Double) -> Double {
        var value = radians.truncatingRemainder(dividingBy: 2 * .pi)
        if value > .pi { value -= 2 * .pi }
        if value < -.pi { value += 2 * .pi }
        return value
    }
}

struct HorizonLockGeometry {
    static func fixedCropScale(
        width: Int,
        height: Int,
        maximumCorrectionDegrees: Double
    ) -> Double {
        guard width > 0, height > 0 else { return 1 }
        let maximum = min(180, max(0, abs(maximumCorrectionDegrees))) * .pi / 180
        guard maximum > 0 else { return 1 }
        let width = Double(width)
        let height = Double(height)
        var candidates = [0.0, maximum]
        let widthExtremum = atan(height / width)
        let heightExtremum = atan(width / height)
        for candidate in [widthExtremum, heightExtremum, .pi / 2] where candidate <= maximum {
            candidates.append(candidate)
        }
        return candidates.map { angle in
            Self.boundingScale(width: width, height: height, radians: angle)
        }.max() ?? 1
    }

    static func boundingScale(width: Double, height: Double, radians: Double) -> Double {
        let cosine = abs(cos(radians))
        let sine = abs(sin(radians))
        return max(
            (width * cosine + height * sine) / width,
            (width * sine + height * cosine) / height
        )
    }
}

struct HorizonLockAngleFilter {
    private(set) var mode: HorizonLockMode
    private var previousRoll: Double?
    private var unwrappedRoll = 0.0
    private var filteredDegrees = 0.0
    private var previousTimestamp: Double?

    init(mode: HorizonLockMode) {
        self.mode = mode
    }

    mutating func reset(mode: HorizonLockMode? = nil) {
        if let mode { self.mode = mode }
        previousRoll = nil
        unwrappedRoll = 0
        filteredDegrees = 0
        previousTimestamp = nil
    }

    mutating func transform(
        rollRadians: Double,
        timestamp: Double,
        width: Int,
        height: Int
    ) -> HorizonLockTransform {
        if let previousRoll {
            unwrappedRoll += Self.shortestAngle(rollRadians - previousRoll)
        } else {
            unwrappedRoll = rollRadians
        }
        self.previousRoll = rollRadians
        let relativeDegrees = unwrappedRoll * 180 / .pi
        let target: Double
        switch mode {
        case .off:
            target = 0
        case .level15:
            target = min(15, max(-15, -relativeDegrees))
        case .lock360:
            target = -relativeDegrees
        }
        let deltaTime = previousTimestamp.map { max(0, timestamp - $0) } ?? 0
        if deltaTime > 0, deltaTime < 1 {
            let alpha = 1 - exp(-deltaTime / 0.045)
            filteredDegrees += (target - filteredDegrees) * alpha
        } else {
            filteredDegrees = target
        }
        if abs(target - filteredDegrees) < 0.05 { filteredDegrees = target }
        previousTimestamp = timestamp

        return HorizonLockTransform(
            presentationTimestamp: timestamp,
            hostTimestamp: timestamp,
            rotationDegrees: filteredDegrees,
            cropScale: HorizonLockGeometry.fixedCropScale(
                width: width,
                height: height,
                maximumCorrectionDegrees: mode.fixedCropMaximumDegrees
            ),
            sourceWidth: width,
            sourceHeight: height
        )
    }

    private static func shortestAngle(_ radians: Double) -> Double {
        var value = radians.truncatingRemainder(dividingBy: 2 * .pi)
        if value > .pi { value -= 2 * .pi }
        if value < -.pi { value += 2 * .pi }
        return value
    }
}
