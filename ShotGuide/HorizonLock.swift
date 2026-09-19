@preconcurrency import AVFoundation
import CoreGraphics
import CoreMotion
import CoreMedia
import CoreVideo
import Foundation
import simd

/// How aggressively the horizon-lock correction chases the target each frame.
/// Drives the stabilizer's output smoothing and slew limit: `fast` corrects as
/// quickly as possible (best at 60fps), `slow` follows more gently for a
/// smoother, floatier look. `medium` is the balanced default.
enum HorizonLockResponsiveness: String, CaseIterable, Codable, Sendable {
    case fast
    case medium
    case slow

    var displayName: String {
        switch self {
        case .fast: "Fast"
        case .medium: "Medium"
        case .slow: "Slow"
        }
    }

    /// Output low-pass time constant (seconds). Smaller = snappier.
    var smoothingTau: Double {
        switch self {
        case .fast: 0.03
        case .medium: 0.06
        case .slow: 0.12
        }
    }

    /// Max applied-offset change per second, as a fraction of the source
    /// dimension. Larger = the lock can catch up faster.
    var slewFractionPerSecond: Double {
        switch self {
        case .fast: 4.0
        case .medium: 2.5
        case .slow: 1.5
        }
    }
}

/// Translation (up/down/left/right) shake stabilization strength. The strength
/// selects the crop-in percentage that creates the shift headroom the
/// correction needs: a larger crop gives the stabilizer more room to move the
/// frame against shake, at the cost of a tighter field of view. Tapping the
/// top-bar button cycles Off -> 5% -> 10% -> 15% -> Off, shown green/yellow/red.
enum ShakeStabilizationStrength: String, CaseIterable, Codable, Sendable {
    case off
    case low     // 5%
    case medium  // 10%
    case high    // 15%

    /// Crop-in as a fraction (0.05 = crop 5% in on each axis). 0 when off.
    var cropInFraction: Double {
        switch self {
        case .off: 0
        case .low: 0.05
        case .medium: 0.10
        case .high: 0.15
        }
    }

    /// Multiplicative crop scale (>= 1) the stabilizer requires. 1 / (1 - crop)
    /// so a 10% crop maps to ~1.111x zoom, leaving that margin for the shift.
    var cropScale: Double {
        let f = cropInFraction
        return f > 0 ? 1.0 / (1.0 - f) : 1.0
    }

    var isEnabled: Bool { self != .off }

    /// Cycle order for the top-bar button: Off -> 5% -> 10% -> 15% -> Off.
    func next() -> ShakeStabilizationStrength {
        switch self {
        case .off: .low
        case .low: .medium
        case .medium: .high
        case .high: .off
        }
    }

    var displayName: String {
        switch self {
        case .off: "Off"
        case .low: "5%"
        case .medium: "10%"
        case .high: "15%"
        }
    }
}

/// Per-frame horizon correction is intentionally a Video-only capture feature.
/// The existing RotationCoordinator remains responsible for the sensor-to-device
/// base orientation; this mode corrects the changing roll in each delivered frame.
enum HorizonLockMode: String, CaseIterable, Codable, Sendable {
    case off
    case lock360 = "360_lock"

    static let level: Self = .lock360
    static let full360: Self = .lock360

    /// Legacy persisted values decode to the current set. The level clamp
    /// options (level_15/30/60/90) were removed in favour of a single Horizon
    /// Lock ON state, so any stored level value now reads back as the unified
    /// `lock360` lock instead of failing to decode and resetting to off.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw {
        case "level_15", "level_30", "level_60", "level_90":
            self = .lock360
        default:
            self = HorizonLockMode(rawValue: raw) ?? .off
        }
    }

    var isEnabled: Bool { self != .off }

    /// Whether the correction may be re-referenced to the cardinal screen
    /// orientation. The unified Horizon Lock is orientation agnostic: the
    /// device roll is one continuous signal and the delivered frame must look
    /// the same whether the phone is held in portrait or landscape, so no
    /// reference rebase, history trim, or frame gate may depend on it.
    var usesOrientationReference: Bool {
        switch self {
        case .off: false
        case .lock360: false
        }
    }

    /// Whether the mode levels a residual tilt around a stable horizon instead
    /// of following the device through whole turns. The unified lock follows
    /// the full continuous roll, so it is not a bounded level mode.

    /// The clamp width used by the level modes, in degrees. The unified lock is
    /// unbounded, so there is no clamp.
    var levelClampDegrees: Double? {
        switch self {
        case .off: nil
        case .lock360: nil
        }
    }

    var maximumCorrectionDegrees: Double {
        switch self {
        case .off: 0
        case .lock360: .infinity
        }
    }

    /// Full-turn correction is unbounded. A rectangle's worst-case crop is
    /// periodic every 180 degrees, so the crop remains a fixed finite value.
    /// Overscan is sized for the maximum roll the crop must hide without
    /// exposing an empty corner. A full 180° would force ~2x zoom (a rectangle
    /// rotated 90° needs its diagonal covered); in practice hand-held roll stays
    /// well under 30°, so we size the crop for 30°. That cuts the zoom to
    /// ~1.76x (from ~2.04x at 180° / ~1.96x at 45°) — a wider field of view.
    /// Tradeoff: a roll beyond 30° can briefly expose a corner; the correction
    /// still tracks, it just runs out of crop margin at extreme angles.
    var fixedCropMaximumDegrees: Double {
        switch self {
        case .off: 0
        case .lock360: 30
        }
    }

    var displayName: String {
        switch self {
        case .off: "Off"
        case .lock360: "On"
        }
    }
}

struct HorizonLockOutputDimensions: Equatable, Sendable {
    let width: Int
    let height: Int

    var isValid: Bool { width > 0 && height > 0 }
}

struct HorizonLockSupport: Equatable, Sendable {
    let mode: HorizonLockMode
    let isSupported: Bool
    let reason: String?
    let sourceWidth: Int
    let sourceHeight: Int
    let frameRate: Double

    /// Horizon rendering is a fixed crop from the selected source dimensions;
    /// it never creates a larger/upscaled output buffer.
    var outputDimensions: HorizonLockOutputDimensions {
        let dimensions = HorizonLockGeometry.outputDimensions(
            width: sourceWidth,
            height: sourceHeight,
            maximumCorrectionDegrees: mode.fixedCropMaximumDegrees
        )
        return HorizonLockOutputDimensions(
            width: dimensions.width,
            height: dimensions.height
        )
    }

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
    /// Electronic stabilization offset in SOURCE pixels, applied on top of the
    /// roll rotation: the rendered frame is shifted by (−translationX, −translationY)
    /// so a high-frequency shake is cancelled while the crop margin absorbs the
    /// motion. Zero when stabilization is off or the shake exceeds the margin.
    var translationX: Double = 0
    var translationY: Double = 0
    /// A fixed per-session safe-crop factor. It never changes with the current
    /// roll and determines the reduced output raster dimensions.
    let cropScale: Double
    let sourceWidth: Int
    let sourceHeight: Int

    var outputDimensions: HorizonLockOutputDimensions {
        let dimensions = HorizonLockGeometry.outputDimensions(
            width: sourceWidth,
            height: sourceHeight,
            cropScale: cropScale
        )
        return HorizonLockOutputDimensions(
            width: dimensions.width,
            height: dimensions.height
        )
    }

    var isIdentity: Bool {
        abs(rotationDegrees) < 0.000_001 && abs(cropScale - 1) < 0.000_001
    }

    var affineTransform: CGAffineTransform {
        let sourceCenterX = CGFloat(sourceWidth) / 2
        let sourceCenterY = CGFloat(sourceHeight) / 2
        let outputCenterX = CGFloat(outputDimensions.width) / 2
        let outputCenterY = CGFloat(outputDimensions.height) / 2
        
        // Transform order:
        // 1. Translate to output center for rotation
        // 2. Rotate by the correction angle
        // 3. Translate back to source center, then apply the stabilization
        //    offset so the sampled region shifts to cancel the shake.
        return CGAffineTransform(translationX: outputCenterX, y: outputCenterY)
            .rotated(by: CGFloat(rotationDegrees * .pi / 180))
            .translatedBy(
                x: -sourceCenterX - CGFloat(translationX),
                y: -sourceCenterY - CGFloat(translationY)
            )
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
    let quaternion: simd_quatd?
    let gravity: SIMD3<Double>?
    let rotationRate: SIMD3<Double>?
    /// Gravity-removed device-frame acceleration in G. Drives the translation
    /// (up/down/left/right) shake stabilizer via velocity integration.
    let userAcceleration: SIMD3<Double>?
    let sensorCardinalDegrees: Double?

    init(
        hostTimestamp: Double,
        rollRadians: Double,
        quaternion: simd_quatd? = nil,
        gravity: SIMD3<Double>? = nil,
        rotationRate: SIMD3<Double>? = nil,
        userAcceleration: SIMD3<Double>? = nil,
        sensorCardinalDegrees: Double? = nil
    ) {
        self.hostTimestamp = hostTimestamp
        self.rollRadians = rollRadians
        self.quaternion = quaternion
        self.gravity = gravity
        self.rotationRate = rotationRate
        self.userAcceleration = userAcceleration
        self.sensorCardinalDegrees = sensorCardinalDegrees
    }
}

enum HorizonLockMotionReadiness: String, Equatable, Sendable {
    case stopped
    case unavailable
    case starting
    case ready
    case failed
}

protocol HorizonLockMotionSource: AnyObject {
    var isAvailable: Bool { get }
    var readiness: HorizonLockMotionReadiness { get }
    @discardableResult
    func start(
        _ handler: @escaping (HorizonLockMotionSample) -> Void,
        readinessHandler: @escaping (HorizonLockMotionReadiness) -> Void
    ) -> HorizonLockMotionReadiness
    func stop()
    @discardableResult func setFallbackRollRadians(_ radians: Double) -> Bool
    /// Configure unbounded gyroscope free-run (360 mode). Optional; no-op by
    /// default for sources that do not integrate a gyroscope.
    func setUnboundedGyroFreeRun(_ unbounded: Bool)
    /// One line describing the most recent gravity gate decision.
    ///
    /// 360 mode's on-device failure was a *single* accepted reading taken while
    /// the phone was almost flat: `atan2(-gx, -gy)` reported 72.6 degrees of
    /// roll when the true roll was 8.5, the estimate followed it, and because
    /// the device stayed flat nothing ever unwound it. Whether the gate accepts
    /// or refuses a reading is therefore the difference between "360 lock
    /// holds" and "360 lock silently freezes a quarter turn off", so the
    /// verdict has to be readable on device instead of inferred from a frozen
    /// image.
    var gravityGateDiagnostics: String { get }
}

extension HorizonLockMotionSource {
    @discardableResult func setFallbackRollRadians(_ radians: Double) -> Bool { false }
    func setUnboundedGyroFreeRun(_ unbounded: Bool) {}
    var gravityGateDiagnostics: String { "n/a" }
}

/// Why the roll estimator did or did not take a gravity reading.
enum HorizonLockGravityGate: String, Sendable {
    /// The reading agreed with the propagated roll and was applied.
    case accepted
    /// The reading disagreed by more than `gravityAgreementDegrees`; ignored.
    case disagreed
    /// Too close to flat for `atan2(-gx, -gy)` to carry any roll information.
    case tooFlat
    /// No usable gravity vector at all.
    case unavailable
    /// Applied through the post-outage blend rather than as a correction.
    case rejoin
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
    private var readinessHandler: ((HorizonLockMotionReadiness) -> Void)?
    private var motionReadiness: HorizonLockMotionReadiness = .stopped
    private var estimator = HorizonLockRollEstimator()
    private var motionGeneration: UInt64 = 0
    
    /// Shared prefetch source for warming up Core Motion before capture.
    /// This reduces the 0.5-1.5s delay when Horizon Lock is first enabled.
    nonisolated(unsafe) private static var prefetchSource: CoreMotionHorizonLockSource?
    nonisolated(unsafe) private static var prefetchLock = NSLock()
    
    private lazy var queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.taption.shotguide.horizon-lock.motion"
        queue.qualityOfService = .userInteractive
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    var isAvailable: Bool { manager.isDeviceMotionAvailable }

    /// Enable unbounded gyroscope free-run for orientation-agnostic (360) mode.
    /// Must be set before `start`; it configures how the roll estimator bridges
    /// a gravity outage. See `HorizonLockRollEstimator.unboundedGyroFreeRun`.
    func setUnboundedGyroFreeRun(_ unbounded: Bool) {
        lock.withLock { estimator.unboundedGyroFreeRun = unbounded }
    }
    
    /// Prefetch Core Motion by starting device motion updates early.
    /// Call this when the camera UI opens to reduce Horizon Lock start delay.
    /// The prefetched source is reused on the first HorizonLockFrameProcessor.start().
    static func prefetch() {
        prefetchLock.withLock {
            guard prefetchSource == nil else { return }
            let source = CoreMotionHorizonLockSource()
            guard source.isAvailable else { return }
            // Warm up the sensor AND the roll estimator: feeding samples through
            // the estimator now means the first real frame after start already
            // has a valid gravity reference and gyro history, instead of the
            // pipeline reporting "waiting for a timestamped motion sample"
            // (measured 121 times in one session) while it spins up cold.
            source.manager.deviceMotionUpdateInterval = 1.0 / 120.0
            source.manager.startDeviceMotionUpdates(
                using: .xArbitraryZVertical,
                to: source.queue
            ) { [weak source] motion, _ in
                guard let source, let motion, motion.timestamp.isFinite else { return }
                let gravity = SIMD3<Double>(motion.gravity.x, motion.gravity.y, motion.gravity.z)
                let rate = SIMD3<Double>(
                    motion.rotationRate.x, motion.rotationRate.y, motion.rotationRate.z
                )
                let quaternion = finiteQuaternion(motion.attitude.quaternion)
                source.lock.withLock {
                    _ = source.estimator.update(
                        timestamp: motion.timestamp,
                        quaternion: quaternion,
                        gravity: gravity,
                        rotationRate: rate
                    )
                }
            }
            prefetchSource = source
        }
    }
    
    /// Stop the prefetched motion source if it wasn't consumed.
    static func cancelPrefetch() {
        prefetchLock.withLock {
            prefetchSource?.manager.stopDeviceMotionUpdates()
            prefetchSource = nil
        }
    }
    
    /// Consume the prefetched source, transferring its warmed-up state to a new instance.
    /// Returns nil if no prefetch was started or if it was already consumed.
    static func consumePrefetched() -> CoreMotionHorizonLockSource? {
        prefetchLock.withLock {
            defer { prefetchSource = nil }
            return prefetchSource
        }
    }

    var readiness: HorizonLockMotionReadiness {
        lock.withLock { motionReadiness }
    }

    var gravityGateDiagnostics: String {
        lock.withLock {
            let roll = estimator.lastGravityRollDegrees.map { String($0) } ?? "none"
            let outage = String(estimator.gravityOutageSeconds)
            return "gate=\(estimator.lastGravityGate.rawValue);roll_deg=\(roll);outage_s=\(outage)"
        }
    }

    /// The screen supplies a reference only until gravity establishes one.
    @discardableResult
    func setFallbackRollRadians(_ radians: Double) -> Bool {
        guard radians.isFinite else { return false }
        return lock.withLock {
            estimator.setFallbackRollRadians(radians)
        }
    }

    @discardableResult
    func start(
        _ handler: @escaping (HorizonLockMotionSample) -> Void,
        readinessHandler: @escaping (HorizonLockMotionReadiness) -> Void
    ) -> HorizonLockMotionReadiness {
        stop()
        guard isAvailable else {
            let callback = lock.withLock { () -> ((HorizonLockMotionReadiness) -> Void)? in
                motionReadiness = .unavailable
                self.readinessHandler = readinessHandler
                return self.readinessHandler
            }
            callback?(.unavailable)
            return .unavailable
        }
        let generation = lock.withLock {
            self.handler = handler
            self.readinessHandler = readinessHandler
            motionReadiness = .starting
            estimator.reset()
            return motionGeneration
        }
        readinessHandler(.starting)
        manager.deviceMotionUpdateInterval = 1.0 / 120.0
        manager.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: queue) { [weak self] motion, error in
            guard let self else { return }
            if error != nil {
                let callback = self.lock.withLock { () -> ((HorizonLockMotionReadiness) -> Void)? in
                    guard self.motionGeneration == generation else { return nil }
                    self.motionReadiness = .failed
                    return self.readinessHandler
                }
                callback?(.failed)
                return
            }
            guard let motion, motion.timestamp.isFinite else { return }
            let rawGravity = SIMD3<Double>(
                motion.gravity.x,
                motion.gravity.y,
                motion.gravity.z
            )
            let rawRotationRate = SIMD3<Double>(
                motion.rotationRate.x,
                motion.rotationRate.y,
                motion.rotationRate.z
            )
            let rawUserAcceleration = SIMD3<Double>(
                motion.userAcceleration.x,
                motion.userAcceleration.y,
                motion.userAcceleration.z
            )
            let quaternion = Self.finiteQuaternion(motion.attitude.quaternion)
            let gravity = Self.finiteVector(rawGravity)
            let rotationRate = Self.finiteVector(rawRotationRate)
            let callbacks = self.lock.withLock {
                () -> (
                    sample: ((HorizonLockMotionSample) -> Void)?,
                    readiness: ((HorizonLockMotionReadiness) -> Void)?,
                    sampleValue: HorizonLockMotionSample
                )? in
                guard self.motionGeneration == generation,
                      self.motionReadiness != .stopped else { return nil }
                guard let estimate = self.estimator.update(
                    timestamp: motion.timestamp,
                    quaternion: quaternion,
                    gravity: rawGravity,
                    rotationRate: rotationRate
                ) else { return nil }
                self.motionReadiness = .ready
                return (
                    self.handler,
                    self.readinessHandler,
                    HorizonLockMotionSample(
                        hostTimestamp: motion.timestamp,
                        rollRadians: estimate.rollRadians,
                        quaternion: quaternion,
                        gravity: gravity,
                        rotationRate: rotationRate,
                        userAcceleration: rawUserAcceleration,
                        sensorCardinalDegrees: estimate.sensorCardinalDegrees
                    )
                )
            }
            if let callbacks {
                callbacks.sample?(callbacks.sampleValue)
                callbacks.readiness?(.ready)
            }
        }
        return readiness
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
        lock.withLock {
            motionGeneration &+= 1
            handler = nil
            readinessHandler = nil
            motionReadiness = .stopped
            estimator.reset()
        }
    }

    static func rollRadians(gravityX: Double, gravityY: Double) -> Double? {
        guard gravityX.isFinite, gravityY.isFinite else { return nil }
        let magnitude = hypot(gravityX, gravityY)
        guard magnitude >= HorizonLockRollEstimator.gravityProjectionThresholdBase else {
            return nil
        }
        return atan2(-gravityX, -gravityY)
    }
    
    /// Returns roll radians with a dynamic threshold based on gravity outage duration.
    /// Starts at 0.25, relaxes to 0.35 after 0.5s to improve initial response while
    /// maintaining noise rejection during sustained flat-device scenarios.
    static func rollRadians(
        gravityX: Double,
        gravityY: Double,
        outageSeconds: Double
    ) -> Double? {
        guard gravityX.isFinite, gravityY.isFinite else { return nil }
        let magnitude = hypot(gravityX, gravityY)
        // Dynamic threshold: relax from base to max over the relax duration
        let relaxProgress = min(1, outageSeconds / HorizonLockRollEstimator.gravityThresholdRelaxSeconds)
        let threshold = HorizonLockRollEstimator.gravityProjectionThresholdBase
            + (HorizonLockRollEstimator.gravityProjectionThresholdMax - HorizonLockRollEstimator.gravityProjectionThresholdBase) * relaxProgress
        guard magnitude >= threshold else {
            return nil
        }
        return atan2(-gravityX, -gravityY)
    }

    static func sensorCardinalDegrees(gravityX: Double, gravityY: Double) -> Double? {
        guard let roll = rollRadians(gravityX: gravityX, gravityY: gravityY) else {
            return nil
        }
        return HorizonLockSensorCardinalEstimator.cardinalDegrees(for: roll)
    }

    static func opticalZDeltaRadians(
        from previous: simd_quatd,
        to current: simd_quatd
    ) -> Double? {
        HorizonLockRollEstimator.opticalZDeltaRadians(from: previous, to: current)
    }

    private static func finiteQuaternion(_ quaternion: CMQuaternion) -> simd_quatd? {
        let value = simd_quatd(
            ix: quaternion.x,
            iy: quaternion.y,
            iz: quaternion.z,
            r: quaternion.w
        )
        return HorizonLockRollEstimator.normalizedQuaternion(value)
    }

    private static func finiteVector(_ vector: SIMD3<Double>) -> SIMD3<Double>? {
        vector.x.isFinite && vector.y.isFinite && vector.z.isFinite ? vector : nil
    }

    /// A flat device can provide a valid timestamped device-motion sample
    /// while gravity has no usable image-plane projection. Keep the last
    /// valid roll (or level for the first sample) so readiness is not blocked.
    static func resolvedRollRadians(
        gravityX: Double,
        gravityY: Double,
        fallback: Double?
    ) -> Double? {
        guard gravityX.isFinite, gravityY.isFinite else { return nil }
        if let roll = rollRadians(gravityX: gravityX, gravityY: gravityY) {
            return roll
        }
        guard let fallback, fallback.isFinite else { return 0 }
        return fallback
    }
}

struct HorizonLockRollEstimate: Equatable, Sendable {
    let rollRadians: Double
    let sensorCardinalDegrees: Double?
}

struct HorizonLockSensorCardinalEstimator: Sendable {
    static let hysteresisDegrees = 5.0

    private(set) var currentDegrees: Double?

    init(currentDegrees: Double? = nil) {
        self.currentDegrees = currentDegrees
    }

    mutating func reset() {
        currentDegrees = nil
    }

    mutating func update(gravityX: Double, gravityY: Double) -> Double? {
        guard let roll = CoreMotionHorizonLockSource.rollRadians(
            gravityX: gravityX,
            gravityY: gravityY
        ) else {
            return nil
        }
        if let currentDegrees {
            let delta = Self.shortestDegrees(
                roll * 180 / .pi - currentDegrees
            )
            guard abs(delta) > 45 + Self.hysteresisDegrees else {
                return currentDegrees
            }
        }
        let cardinal = Self.cardinalDegrees(for: roll)
        currentDegrees = cardinal
        return cardinal
    }

    mutating func update(gravity: SIMD3<Double>) -> Double? {
        update(gravityX: gravity.x, gravityY: gravity.y)
    }

    static func cardinalDegrees(for rollRadians: Double) -> Double {
        var degrees = (rollRadians * 180 / .pi / 90).rounded() * 90
        while degrees > 180 { degrees -= 360 }
        while degrees < -180 { degrees += 360 }
        return degrees == -180 ? 180 : degrees
    }

    private static func shortestDegrees(_ degrees: Double) -> Double {
        var value = degrees.truncatingRemainder(dividingBy: 360)
        if value > 180 { value -= 360 }
        if value < -180 { value += 360 }
        return value
    }
}

struct HorizonLockRollEstimator: Sendable {
    /// Minimum gravity projection onto the screen plane for the roll to be
    /// derived from gravity at all.
    ///
    /// `atan2(-gx, -gy)` has no x/y component to work with as the device
    /// approaches flat, so its noise is amplified by roughly `1 / |g_xy|`. At
    /// the old value of 0.1 a reading was accepted when the projection was a
    /// tenth of gravity and the roll error could exceed five degrees; laying a
    /// phone down then ramped the derived roll by tens of degrees and left 360
    /// mode rendering a quarter-turned image. 0.35 keeps the error near two
    /// degrees and only excludes the last twenty degrees before flat, which is
    /// well outside normal shooting.
    ///
    /// HZOPT918A1: Reduced from 0.35 to 0.25 to improve response time.
    /// Dynamic threshold: starts at 0.25, relaxes to 0.35 after 0.5s if no gravity.
    static let gravityProjectionThresholdBase = 0.25
    static let gravityProjectionThresholdMax = 0.35
    static let gravityThresholdRelaxSeconds = 0.5
    // HZRESP: shortened from 0.2s so a gravity re-acquisition snaps back to the
    // true roll quickly instead of easing in over a fifth of a second, which
    // read as the horizon "slowly catching up" to the phone. Tradeoff: a very
    // large gravity/gyro disagreement at re-acquisition resolves in ~80 ms
    // instead of 200 ms, so a rare correction step is a little more abrupt —
    // acceptable for a live horizon that must feel immediate.
    static let gravityRejoinDurationSeconds = 0.08
    /// Largest disagreement between the propagated roll and a gravity reading
    /// that is still treated as drift rather than as an untrustworthy reading.
    static let gravityAgreementDegrees = 25.0
    /// How long the gyroscope may carry the roll when gravity cannot supply it,
    /// for the *level* modes. A level mode references a stable horizon, so an
    /// unbounded free-run would let gyro drift accumulate into a wrong tilt.
    /// HZOPT918A1: Reduced from 1.0s to 0.5s for faster gravity re-acquisition.
    static let gravityFreeRunLimitSeconds = 0.5
    /// Largest single-sample gyro-integrated roll delta accepted while gravity
    /// is unavailable. At 120 Hz this bounds a real turn to 3000 deg/s, which
    /// is far above any handheld motion, and rejects a spurious spike.
    static let maxFreeRunDeltaRadians = 25.0 * .pi / 180

    private(set) var rollRadians: Double
    private(set) var sensorCardinalDegrees: Double?

    /// When true, gyroscope integration carries the roll indefinitely while
    /// gravity is unavailable, instead of being cut at
    /// `gravityFreeRunLimitSeconds`. 360 lock is orientation-agnostic and must
    /// keep tracking a spin performed while the phone is flat (where gravity
    /// gives no usable roll), so it drives the correction straight from the
    /// gyro z-rate. Level modes keep the bounded free-run so gyro drift cannot
    /// accumulate into a wrong tilt around their stable horizon.
    var unboundedGyroFreeRun = false

    /// Diagnostics for the most recent gravity reading. `lastGravityRollDegrees`
    /// is the reading itself in degrees, nil when none was available;
    /// `lastGravityGate` says whether it was allowed to move the estimate.
    private(set) var lastGravityRollDegrees: Double?
    private(set) var lastGravityGate: HorizonLockGravityGate = .unavailable

    private var fallbackRollRadians: Double
    private var previousQuaternion: simd_quatd?
    private var previousTimestamp: Double?
    private var hasSample = false
    private var hasGravityReference = false
    private var gravityWasUnavailable = false
    private var gravityRejoinElapsed = 0.0
    private var isRejoiningGravity = false
    private var rejoinPredictedRollRadians = 0.0
    /// How long gravity has been unable to supply the roll. Read by the
    /// diagnostics so a sustained outage is visible on device.
    private(set) var gravityOutageSeconds = 0.0
    private var cardinalEstimator = HorizonLockSensorCardinalEstimator()

    init(fallbackRollRadians: Double? = nil) {
        let fallback = fallbackRollRadians.flatMap { $0.isFinite ? $0 : nil } ?? 0
        self.fallbackRollRadians = fallback
        rollRadians = fallback
        sensorCardinalDegrees = nil
    }

    mutating func reset() {
        rollRadians = fallbackRollRadians
        sensorCardinalDegrees = nil
        lastGravityRollDegrees = nil
        lastGravityGate = .unavailable
        previousQuaternion = nil
        previousTimestamp = nil
        hasSample = false
        hasGravityReference = false
        gravityWasUnavailable = false
        gravityRejoinElapsed = 0
        isRejoiningGravity = false
        rejoinPredictedRollRadians = rollRadians
        gravityOutageSeconds = 0
        cardinalEstimator.reset()
    }

    @discardableResult
    mutating func setFallbackRollRadians(_ radians: Double) -> Bool {
        guard radians.isFinite else { return false }
        let adjustment = Self.shortestAngle(radians - fallbackRollRadians)
        fallbackRollRadians = radians
        guard !hasGravityReference else { return false }
        // UIKit may deliver the initial landscape orientation after the first
        // flat motion sample. Rebase that arbitrary reference without losing
        // the relative rotation already tracked by the gyroscope.
        rollRadians = hasSample ? rollRadians + adjustment : radians
        return hasSample && abs(adjustment) > 0.000_001
    }

    mutating func update(
        timestamp: Double,
        quaternion: simd_quatd?,
        gravity: SIMD3<Double>,
        rotationRate: SIMD3<Double>? = nil
    ) -> HorizonLockRollEstimate? {
        guard timestamp.isFinite else { return nil }
        if let previousTimestamp, timestamp <= previousTimestamp { return nil }

        let currentQuaternion = quaternion.flatMap(Self.normalizedQuaternion)
        let deltaTime = previousTimestamp.map {
            max(0, timestamp - $0)
        } ?? 0
        let deltaRoll: Double?
        if let previousQuaternion, let currentQuaternion {
            deltaRoll = Self.opticalZDeltaRadians(
                from: previousQuaternion,
                to: currentQuaternion
            )
        } else {
            deltaRoll = rotationRate.flatMap { rate in
                rate.z.isFinite ? rate.z * deltaTime : nil
            }
        }
        previousQuaternion = currentQuaternion

        previousTimestamp = timestamp
        hasSample = true

        // Use dynamic threshold based on outage duration for faster initial response
        let gravityRoll = CoreMotionHorizonLockSource.rollRadians(
            gravityX: gravity.x,
            gravityY: gravity.y,
            outageSeconds: gravityOutageSeconds
        )
        sensorCardinalDegrees = cardinalEstimator.update(
            gravityX: gravity.x,
            gravityY: gravity.y
        )

        if let gravityRoll {
            hasGravityReference = true
            lastGravityRollDegrees = gravityRoll * 180 / .pi
            lastGravityGate = .accepted
            if gravityWasUnavailable {
                isRejoiningGravity = true
                gravityRejoinElapsed = 0
                rejoinPredictedRollRadians = rollRadians
            }
            if isRejoiningGravity {
                lastGravityGate = .rejoin
                if let deltaRoll {
                    rejoinPredictedRollRadians += deltaRoll
                }
                let target = rejoinPredictedRollRadians
                    + Self.shortestAngle(gravityRoll - rejoinPredictedRollRadians)
                gravityRejoinElapsed += deltaTime
                let progress = min(
                    1,
                    max(0, gravityRejoinElapsed / Self.gravityRejoinDurationSeconds)
                )
                let blend = progress * progress * (3 - 2 * progress)
                rollRadians = rejoinPredictedRollRadians
                    + Self.shortestAngle(target - rejoinPredictedRollRadians) * blend
                if progress >= 1 {
                    rollRadians = target
                    isRejoiningGravity = false
                }
            } else {
                // A gravity reading may only move the estimate when it agrees
                // with what the gyroscope already says. Near flat the roll
                // projection is ill-conditioned: `atan2(-gx, -gy)` swings tens
                // of degrees on ordinary sensor noise, and the phone's roll
                // about the optical axis is barely represented at all. On device
                // one such reading moved the correction 64 degrees in a single
                // frame while the phone was being laid down, and 360 mode then
                // rendered a quarter-turned image.
                //
                // No escape hatch is needed for a drifting gyroscope: the
                // free-run limit below bounds how far it can ever get, and a
                // real roll change cannot exceed this bound between samples
                // (25 degrees per sample at 120 Hz is 3000 degrees per second).
                let disagreement = Self.shortestAngle(gravityRoll - rollRadians)
                if abs(disagreement) <= Self.gravityAgreementDegrees * .pi / 180 {
                    rollRadians += disagreement
                } else {
                    lastGravityGate = .disagreed
                }
            }
            gravityWasUnavailable = false
            gravityOutageSeconds = 0
        } else {
            // Gravity cannot supply the roll. A short outage is best bridged
            // with the gyroscope, so a real turn is not lost. This is
            // deliberate: a phone lying flat that is spun in the plane is
            // genuinely rotating, the gyroscope measures exactly that rotation,
            // and the horizon must keep tracking it so the image is right when
            // the phone is tilted back up.
            //
            // A sustained outage is different. On device, laying a phone down
            // let a single bad gravity reading wind the roll to 90 degrees, and
            // because the device then stayed flat there was no further input to
            // unwind it, so 360 mode rendered a quarter-turned image for the
            // rest of the session. Stop carrying the twist past the bridge so a
            // wrong estimate can never be held indefinitely.
            gravityOutageSeconds += deltaTime
            // Direct sensor drive: while gravity gives no roll, integrate the
            // gyroscope's optical-axis rotation straight into the correction.
            //
            // Level modes bound this at `gravityFreeRunLimitSeconds` because a
            // level correction references a stable horizon and unbounded gyro
            // drift would tilt it. 360 lock is orientation-agnostic — a spin
            // performed while the phone is flat is a real turn the gyro
            // measures exactly — so it keeps integrating with no time limit,
            // clamping only a physically impossible per-sample spike. This is
            // what stops 360 lock from freezing (measured 70% of frames frozen)
            // when the phone is held near flat and gravity reads `tooFlat`.
            let withinTimeLimit = gravityOutageSeconds <= Self.gravityFreeRunLimitSeconds
            if let deltaRoll, unboundedGyroFreeRun || withinTimeLimit {
                let clamped = max(
                    -Self.maxFreeRunDeltaRadians,
                    min(Self.maxFreeRunDeltaRadians, deltaRoll)
                )
                rollRadians += clamped
            }
            lastGravityRollDegrees = nil
            lastGravityGate = hypot(gravity.x, gravity.y).isFinite ? .tooFlat : .unavailable
            gravityWasUnavailable = true
            isRejoiningGravity = false
            gravityRejoinElapsed = 0
        }

        return HorizonLockRollEstimate(
            rollRadians: rollRadians,
            sensorCardinalDegrees: sensorCardinalDegrees
        )
    }

    /// Core Motion's attitude quaternion is fixed-reference-to-device. The
    /// inverse relative twist `previous * current.inverse` matches the
    /// positive roll from `atan2(-gravity.x, -gravity.y)` for the portrait
    /// reference. The z component is the twist about the optical axis,
    /// independent of the swing components.
    static func opticalZDeltaRadians(
        from previous: simd_quatd,
        to current: simd_quatd
    ) -> Double? {
        guard let previous = normalizedQuaternion(previous),
              let current = normalizedQuaternion(current) else { return nil }
        let delta = previous * current.inverse
        let twistLength = hypot(delta.real, delta.imag.z)
        guard twistLength.isFinite, twistLength > 0.000_000_001 else {
            return nil
        }
        return shortestAngle(2 * atan2(delta.imag.z, delta.real))
    }

    static func normalizedQuaternion(_ quaternion: simd_quatd) -> simd_quatd? {
        let length = quaternion.length
        guard length.isFinite, length > 0.000_000_001 else { return nil }
        let normalized = quaternion / length
        guard normalized.vector.x.isFinite,
              normalized.vector.y.isFinite,
              normalized.vector.z.isFinite,
              normalized.vector.w.isFinite else { return nil }
        return normalized
    }

    private static func shortestAngle(_ radians: Double) -> Double {
        var value = radians.truncatingRemainder(dividingBy: 2 * .pi)
        if value > .pi { value -= 2 * .pi }
        if value < -.pi { value += 2 * .pi }
        return value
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

    /// The most recent sample's unwrapped roll and its timestamp, or nil when
    /// empty. Used as a clock-offset-immune fallback: aligning the capture PTS
    /// to Core Motion's timebase can carry a fixed offset (measured ~1.5 s on
    /// device between the converted PTS and the motion timestamp), which makes
    /// timestamped interpolation read a stale point every frame and the horizon
    /// correction jitter against the real device attitude. At preview/record
    /// rates the newest 120 Hz sample is within ~16 ms of the frame, so using
    /// it directly is accurate and does not depend on the two clocks agreeing.
    var latestUnwrappedRoll: (timestamp: Double, roll: Double)? {
        lock.withLock {
            entries.last.map { ($0.timestamp, $0.unwrappedRoll) }
        }
    }

    /// Drops history older than a coordinate-reference boundary. A rebase only
    /// invalidates samples taken before the new reference; entries after the
    /// boundary stay usable so the correction does not stall while waiting for
    /// fresh samples. Interpolation never straddles two references.
    func trim(before timestamp: Double) {
        guard timestamp.isFinite else { return }
        lock.withLock {
            entries.removeAll { $0.timestamp < timestamp }
        }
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

    func rollRadians(
        at timestamp: Double,
        maximumExtrapolationSeconds: Double = .infinity
    ) -> Double? {        guard timestamp.isFinite else { return nil }
        guard maximumExtrapolationSeconds >= 0 else { return nil }
        lock.lock()
        defer { lock.unlock() }
        guard let first = entries.first else { return nil }
        if timestamp <= first.timestamp {
            return first.timestamp - timestamp <= maximumExtrapolationSeconds
                ? first.unwrappedRoll
                : nil
        }
        guard let last = entries.last else { return nil }
        guard timestamp < last.timestamp else {
            return timestamp - last.timestamp <= maximumExtrapolationSeconds
                ? last.unwrappedRoll
                : nil
        }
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
    /// Returns the even, reduced pixel dimensions delivered to preview and
    /// recording after the fixed crop. The selected sensor/input dimensions
    /// remain unchanged; only the rendered output raster is cropped.
    static func outputDimensions(
        width: Int,
        height: Int,
        maximumCorrectionDegrees: Double
    ) -> (width: Int, height: Int) {
        outputDimensions(
            width: width,
            height: height,
            cropScale: fixedCropScale(
                width: width,
                height: height,
                maximumCorrectionDegrees: maximumCorrectionDegrees
            )
        )
    }

    static func outputDimensions(
        width: Int,
        height: Int,
        cropScale: Double
    ) -> (width: Int, height: Int) {
        guard width > 0, height > 0, cropScale.isFinite, cropScale >= 1 else {
            return (width: 0, height: 0)
        }
        return (
            width: evenFloor(Double(width) / cropScale),
            height: evenFloor(Double(height) / cropScale)
        )
    }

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

    private static func evenFloor(_ value: Double) -> Int {
        guard value.isFinite, value > 0 else { return 0 }
        let floored = Int(floor(value))
        return floored - floored % 2
    }
}

/// Gyroscope-based electronic image stabilization (translation only).
///
/// Absolute position is not observable from inertial sensors without unbounded
/// double-integration drift, so this does NOT try to hold a world position.
/// Instead it treats the gyroscope's pitch (x) and yaw (y) rates as the frame's
/// angular shake, integrates them into an accumulated angle, and high-pass
/// filters that accumulation: the low-frequency component (an intentional pan or
/// tilt) is allowed through and only the high-frequency remainder — the shake —
/// is cancelled. The shake angle is converted to a source-pixel offset with a
/// small-angle focal-length approximation and clamped to the crop margin so the
/// shifted sample never exposes an undefined edge. This is the standard action-
/// cam EIS approach and pairs with the roll correction that already runs.
struct HorizonLockStabilizer: Sendable {
    /// High-pass cutoff (Hz) for separating shake from intended motion. The
    /// two-stage cascade rolls off at −40dB/dec, so a ~2Hz walking bounce is
    /// removed while a ~0.3Hz deliberate pan passes through. 0.5Hz is the knee.
    static let highPassCutoffHz = 0.3
    /// Acceleration limit on the applied offset, as a fraction of the source
    /// dimension per second². Bounds the change in follow velocity so the
    /// correction path stays C¹-smooth through shake reversals (no visible
    /// corner). Paired with the velocity cap (maxSlewFractionPerSecond).
    static let maxAccelFractionPerSecond2 = 12.0
    /// Fraction of the crop margin below which the correction runs at full gain;
    /// above it the gain eases to 0 at the edge (cosine ease-out) so travel
    /// decelerates into the boundary instead of hard-clipping.
    static let dampStart = 0.7
    /// Fraction of the crop margin the stabilizer is allowed to use, leaving a
    /// small headroom so rounding never samples past the source edge. Raised to
    /// 0.97 so nearly the full crop margin is available to absorb shake.
    static let marginUsage = 0.97
    /// Path-smoothing dead-zone (radians of residual shake). Below this the
    /// correction is suppressed so a nearly-still hand does not produce nervous
    /// micro-jitter (the virtual camera holds a locked pose); above it the
    /// correction eases in smoothly (soft knee, not a hard step). This is the
    /// key difference from a raw high-pass: the intended path is treated as a
    /// STEADY pose to hold, and only genuine shake past the dead-zone moves it.
    static let deadZoneRadians = 0.004
    /// Gain applied to the small-angle pixel shift. >1 makes small shake produce
    /// a visibly firmer correction; the offset is clamped to the crop margin, so
    /// this only changes how quickly the lock uses its available range. Yaw
    /// (left-right) is tuned; pitch (up-down) gets a higher gain because in
    /// hand-held use vertical shake is under-corrected relative to horizontal.
    static let yawGain = 2.0
    static let pitchGain = 3.0
    /// The vertical (pitch) axis gets its low-pass time constant multiplied by
    /// this, so up-down correction eases in more smoothly than left-right and
    /// stops feeling like it snaps. 2.2 = noticeably gentler y tracking.
    static let pitchSmoothingMultiplier = 2.2
    /// Maximum change in the applied offset per second, as a fraction of the
    /// smaller source dimension. The stabilizer can produce a large jump in a
    /// single frame during a hard shake (offset was measured jumping >1000px
    /// frame-to-frame); un-smoothed, that reads as a visible jerk. Capping the
    /// slew rate makes the correction chase the target smoothly instead of
    /// snapping to it. 2.5 = the offset may traverse 2.5x the frame height per
    /// second, fast enough to keep up with real shake, slow enough not to jump.
    /// Instance values, set from the selected responsiveness (see `apply`).
    var maxSlewFractionPerSecond = HorizonLockResponsiveness.medium.slewFractionPerSecond
    /// Exponential low-pass time constant on the applied offset. A short value
    /// smooths single-frame spikes without adding visible lag.
    var outputSmoothingTau = HorizonLockResponsiveness.medium.smoothingTau

    /// Apply a responsiveness preset (fast ~ slow) to the smoothing + slew.
    mutating func apply(_ responsiveness: HorizonLockResponsiveness) {
        maxSlewFractionPerSecond = responsiveness.slewFractionPerSecond
        outputSmoothingTau = responsiveness.smoothingTau
    }

    /// Accumulated shake displacement estimate, per screen axis, in metres.
    /// Gyro angular-shake state (radians). Standard action-cam EIS: integrate
    /// the angular RATE into an accumulated angle, estimate the intended (slow)
    /// motion with a two-stage low-pass, and cancel the high-frequency residual
    /// (the shake). Walking shake is dominated by wrist/arm ROTATION, so an
    /// angular model captures it far better than accelerometer double-
    /// integration (which drifts and lags). anglePitch is about device-x
    /// (vertical image motion); angleYaw is about device-y (horizontal).
    private var anglePitch = 0.0   // raw integrated pitch angle (rad)
    private var angleYaw = 0.0     // raw integrated yaw angle (rad)
    private var lpPitch = 0.0      // stage-1 low-pass
    private var lpYaw = 0.0
    private var lp2Pitch = 0.0     // stage-2 low-pass = intended-motion estimate
    private var lp2Yaw = 0.0
    private var previousTimestamp: Double?
    /// Last applied (smoothed) offset in source pixels, plus its follow
    /// velocity, so the next frame can apply an ACCELERATION limit (2nd-order)
    /// instead of a plain slew — a velocity cap alone leaves visible corners
    /// when the shake reverses; limiting acceleration keeps the path C¹-smooth.
    private var smoothedX = 0.0
    private var smoothedY = 0.0
    private var followVelX = 0.0
    private var followVelY = 0.0

    mutating func reset() {
        anglePitch = 0; angleYaw = 0
        lpPitch = 0; lpYaw = 0
        lp2Pitch = 0; lp2Yaw = 0
        previousTimestamp = nil
        smoothedX = 0; smoothedY = 0
        followVelX = 0; followVelY = 0
    }

    /// Radians-of-shake to pixels: the small-angle image shift for a rotation is
    /// angle × focalLengthInPixels. For a phone wide lens the focal length in
    /// pixels is roughly the frame's longer dimension, so the source dimension
    /// is a good proxy. This gain multiplies that so a small residual shake
    /// produces a firm, visible correction (clamped to the crop margin).
    private static let angleToPixelGain = 1.6

    /// Advance with the newest gyro sample and return the source-pixel offset to
    /// apply. Driven by `rotationRate` (rad/s about device x=pitch, y=yaw).
    /// `userAcceleration` is accepted for signature compatibility but unused —
    /// gyro is the robust EIS signal.
    mutating func offset(
        timestamp: Double,
        userAcceleration: SIMD3<Double>?,
        rotationRate: SIMD3<Double>?,
        sourceWidth: Int,
        sourceHeight: Int,
        cropScale: Double
    ) -> (x: Double, y: Double) {
        guard timestamp.isFinite else { return (0, 0) }
        let dt = previousTimestamp.map { max(0, min(0.1, timestamp - $0)) } ?? 0
        previousTimestamp = timestamp
        guard let rate = rotationRate, rate.x.isFinite, rate.y.isFinite, dt > 0 else {
            let target = shakeOffset(sourceWidth: sourceWidth, sourceHeight: sourceHeight, cropScale: cropScale)
            return smooth(toward: target, dt: dt, sourceWidth: sourceWidth, sourceHeight: sourceHeight)
        }
        // 1. Integrate angular rate into an accumulated angle.
        anglePitch += rate.x * dt
        angleYaw += rate.y * dt
        // 2. Two-stage low-pass estimates the INTENDED (slow) motion; the shake
        //    is the residual (angle − stage2). A 2nd-order roll-off separates a
        //    ~1–2 Hz walking bounce from a ~0.3 Hz deliberate pan cleanly.
        let alphaLP = 1 - exp(-2 * Double.pi * Self.highPassCutoffHz * dt)
        lpPitch += (anglePitch - lpPitch) * alphaLP
        lp2Pitch += (lpPitch - lp2Pitch) * alphaLP
        lpYaw += (angleYaw - lpYaw) * alphaLP
        lp2Yaw += (lpYaw - lp2Yaw) * alphaLP
        let target = shakeOffset(sourceWidth: sourceWidth, sourceHeight: sourceHeight, cropScale: cropScale)
        return smooth(toward: target, dt: dt, sourceWidth: sourceWidth, sourceHeight: sourceHeight)
    }

    /// Rate-limit and low-pass the applied offset toward `target`, so a large
    /// single-frame jump in the raw target does not read as a visible jerk.
    /// With dt == 0 (first frame or missing timestamp) the target is adopted
    /// directly so there is no startup lag.
    private mutating func smooth(
        toward target: (x: Double, y: Double),
        dt: Double,
        sourceWidth: Int,
        sourceHeight: Int
    ) -> (x: Double, y: Double) {
        guard dt > 0 else {
            smoothedX = target.x
            smoothedY = target.y
            followVelX = 0
            followVelY = 0
            return target
        }
        let vMaxX = maxSlewFractionPerSecond * Double(sourceWidth)
        let vMaxY = maxSlewFractionPerSecond * Double(sourceHeight)
        let aMaxX = Self.maxAccelFractionPerSecond2 * Double(sourceWidth)
        let aMaxY = Self.maxAccelFractionPerSecond2 * Double(sourceHeight)
        // A light low-pass on the target first removes single-frame spikes.
        let alpha = 1 - exp(-dt / outputSmoothingTau)
        let alphaY = 1 - exp(-dt / (outputSmoothingTau * Self.pitchSmoothingMultiplier))
        let tx = smoothedX + (target.x - smoothedX) * alpha
        let ty = smoothedY + (target.y - smoothedY) * alphaY
        func step(pos: Double, vel: inout Double, targetPos: Double,
                  vMax: Double, aMax: Double) -> Double {
            let desiredVel = (targetPos - pos) / dt
            let vClampedByAccel = max(vel - aMax * dt, min(vel + aMax * dt, desiredVel))
            vel = max(-vMax, min(vMax, vClampedByAccel))
            return pos + vel * dt
        }
        smoothedX = step(pos: smoothedX, vel: &followVelX, targetPos: tx, vMax: vMaxX, aMax: aMaxX)
        smoothedY = step(pos: smoothedY, vel: &followVelY, targetPos: ty, vMax: vMaxY, aMax: aMaxY)
        return (x: smoothedX, y: smoothedY)
    }

    private func shakeOffset(
        sourceWidth: Int,
        sourceHeight: Int,
        cropScale: Double
    ) -> (x: Double, y: Double) {
        guard sourceWidth > 0, sourceHeight > 0, cropScale > 1 else { return (0, 0) }
        let w = Double(sourceWidth)
        let h = Double(sourceHeight)
        let marginX = (w - w / cropScale) / 2 * Self.marginUsage
        let marginY = (h - h / cropScale) / 2 * Self.marginUsage
        // Residual shake angle (rad) -> pixel shift via small-angle
        // focal-length approximation (focal ≈ source dimension), applied in the
        // OPPOSITE direction so a device yaw right moves the image left, holding
        // the framing. A yaw about device-y moves the image horizontally; a
        // pitch about device-x moves it vertically.
        let shakeYaw = angleYaw - lp2Yaw
        let shakePitch = anglePitch - lp2Pitch
        // Soft dead-zone: suppress residual below the dead-zone (hold a steady
        // virtual pose), then ease the correction in past it with a smooth knee
        // so there is no visible step at the threshold. This removes the nervous
        // micro-jitter a raw high-pass leaves when the hand is nearly still.
        let softYaw = Self.softDeadZone(shakeYaw)
        let softPitch = Self.softDeadZone(shakePitch)
        let rawX = -softYaw * w * Self.angleToPixelGain * Self.yawGain
        let rawY = -softPitch * h * Self.angleToPixelGain * Self.pitchGain
        return (
            x: Self.damp(rawX, margin: marginX),
            y: Self.damp(rawY, margin: marginY)
        )
    }

    /// Smooth dead-zone: values with magnitude below `deadZoneRadians` map to 0,
    /// and above it the output is shifted so there is no step at the threshold
    /// (|out| = |in| − deadZone, sign-preserving). Keeps a nearly-still pose
    /// locked while letting genuine shake through continuously.
    private static func softDeadZone(_ value: Double) -> Double {
        let m = abs(value)
        guard m > deadZoneRadians else { return 0 }
        return (value < 0 ? -1.0 : 1.0) * (m - deadZoneRadians)
    }

    /// Cosine ease-out of `value` as it approaches ±`margin`. Keeps full value
    /// below `dampStart`·margin, then smoothly rolls the gain to 0 at the edge.
    private static func damp(_ value: Double, margin: Double) -> Double {
        guard margin > 0 else { return 0 }
        let rho = abs(value) / margin
        let g: Double
        if rho < dampStart {
            g = 1
        } else if rho < 1 {
            g = 0.5 * (1 + cos(Double.pi * (rho - dampStart) / (1 - dampStart)))
        } else {
            g = 0
        }
        // Applying g to value alone would let a very large raw value past 1.0
        // still exceed the margin; cap the eased result at the margin too.
        let eased = value * g
        return max(-margin, min(margin, eased))
    }
}

struct HorizonLockAngleFilter {
    private(set) var mode: HorizonLockMode
    private var previousRoll: Double?
    private var unwrappedRoll = 0.0

    init(mode: HorizonLockMode) {
        self.mode = mode
    }

    /// The accumulated turn actually used for the correction, in degrees. The
    /// per-frame diagnostics record this so a divergence from the measured roll
    /// is visible on device instead of only in the rendered image.
    var accumulatedRollDegrees: Double { unwrappedRoll * 180 / .pi }

    /// Only used when a session (re)starts. Never call this for a cardinal
    /// orientation change: `transform` accumulates the shortest roll delta, so
    /// a base-rotation change is already absorbed as a single continuous step.
    /// Restarting here would re-seed `unwrappedRoll` from the wrapped roll and
    /// jump the correction by a whole turn.
    mutating func reset(mode: HorizonLockMode? = nil) {
        if let mode { self.mode = mode }
        previousRoll = nil
        unwrappedRoll = 0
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
        case .lock360:
            target = -relativeDegrees
        }

        return HorizonLockTransform(
            presentationTimestamp: timestamp,
            hostTimestamp: timestamp,
            rotationDegrees: target,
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
