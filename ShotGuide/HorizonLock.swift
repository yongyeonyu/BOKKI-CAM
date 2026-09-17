@preconcurrency import AVFoundation
import CoreGraphics
import CoreMotion
import CoreMedia
import CoreVideo
import Foundation
import simd

/// Per-frame horizon correction is intentionally a Video-only capture feature.
/// The existing RotationCoordinator remains responsible for the sensor-to-device
/// base orientation; this mode corrects the changing roll in each delivered frame.
enum HorizonLockMode: String, CaseIterable, Codable, Sendable {
    case off
    case level15 = "level_15"
    case level30 = "level_30"
    case lock360 = "360_lock"

    static let level: Self = .level15
    static let full360: Self = .lock360

    var isEnabled: Bool { self != .off }

    /// Whether the correction may be re-referenced to the cardinal screen
    /// orientation.
    ///
    /// Level mode corrects a small residual tilt around the orientation the
    /// capture connection is currently rendering, so it needs the cardinal
    /// reference. A full-turn correction must stay orientation agnostic: the
    /// device roll is one continuous signal and the delivered frame must look
    /// the same whether the phone is held in portrait or landscape, so no
    /// reference rebase, history trim, or frame gate may depend on it.
    var usesOrientationReference: Bool {
        switch self {
        case .off: false
        case .level15: true
        case .level30: true
        case .lock360: false
        }
    }

    /// Whether the mode levels a residual tilt around a stable horizon instead
    /// of following the device through whole turns.
    ///
    /// Both level modes share the half-turn reduction in
    /// `HorizonLockAngleFilter.transform`; only the clamp width differs.
    var isLevelMode: Bool {
        switch self {
        case .off: false
        case .level15: true
        case .level30: true
        case .lock360: false
        }
    }

    /// The clamp width used by the level modes, in degrees. `nil` for the modes
    /// that have no clamp (off, and the unbounded full-turn lock).
    var levelClampDegrees: Double? {
        switch self {
        case .off: nil
        case .level15: 15
        case .level30: 30
        case .lock360: nil
        }
    }

    var maximumCorrectionDegrees: Double {
        switch self {
        case .off: 0
        case .level15: 15
        case .level30: 30
        case .lock360: .infinity
        }
    }

    /// Full-turn correction is unbounded. A rectangle's worst-case crop is
    /// periodic every 180 degrees, so the crop remains a fixed finite value.
    var fixedCropMaximumDegrees: Double {
        switch self {
        case .off: 0
        case .level15: 15
        case .level30: 30
        case .lock360: 180
        }
    }

    var displayName: String {
        switch self {
        case .off: "Off"
        case .level15: "Level ±15°"
        case .level30: "Level ±30°"
        case .lock360: "360 Lock"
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
        
        // Correct transform order:
        // 1. Translate to center for rotation
        // 2. Rotate by the correction angle
        // 3. Translate back to output center
        return CGAffineTransform(translationX: outputCenterX, y: outputCenterY)
            .rotated(by: CGFloat(rotationDegrees * .pi / 180))
            .translatedBy(x: -sourceCenterX, y: -sourceCenterY)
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
    let sensorCardinalDegrees: Double?

    init(
        hostTimestamp: Double,
        rollRadians: Double,
        quaternion: simd_quatd? = nil,
        gravity: SIMD3<Double>? = nil,
        rotationRate: SIMD3<Double>? = nil,
        sensorCardinalDegrees: Double? = nil
    ) {
        self.hostTimestamp = hostTimestamp
        self.rollRadians = rollRadians
        self.quaternion = quaternion
        self.gravity = gravity
        self.rotationRate = rotationRate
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
    private lazy var queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.taption.shotguide.horizon-lock.motion"
        queue.qualityOfService = .userInteractive
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    var isAvailable: Bool { manager.isDeviceMotionAvailable }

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
        guard magnitude >= HorizonLockRollEstimator.gravityProjectionThreshold else {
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
    static let gravityProjectionThreshold = 0.35
    static let gravityRejoinDurationSeconds = 0.2
    /// Largest disagreement between the propagated roll and a gravity reading
    /// that is still treated as drift rather than as an untrustworthy reading.
    static let gravityAgreementDegrees = 25.0
    /// How long the gyroscope may carry the roll when gravity cannot supply it.
    static let gravityFreeRunLimitSeconds = 1.0

    private(set) var rollRadians: Double
    private(set) var sensorCardinalDegrees: Double?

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

        let gravityRoll = CoreMotionHorizonLockSource.rollRadians(
            gravityX: gravity.x,
            gravityY: gravity.y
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
            if gravityOutageSeconds <= Self.gravityFreeRunLimitSeconds, let deltaRoll {
                rollRadians += deltaRoll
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
    ) -> Double? {
        guard timestamp.isFinite else { return nil }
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
        case .level15, .level30:
            // The horizon is level again every half turn, so reduce against the
            // nearest half turn before clamping. Reducing against the nearest
            // full turn flipped the clamp from -15 to +15 at exactly 180
            // degrees, which is where the image is already level and no
            // correction is needed.
            //
            // Both level modes share the reduction; only the clamp width
            // differs, so a wider mode cannot reintroduce the half-turn flip.
            let reduced = unwrappedRoll - (unwrappedRoll / .pi).rounded() * .pi
            let clamp = mode.levelClampDegrees ?? 15
            target = min(clamp, max(-clamp, -reduced * 180 / .pi))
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
