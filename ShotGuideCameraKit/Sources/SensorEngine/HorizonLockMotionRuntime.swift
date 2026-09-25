import Foundation
import simd

public struct HorizonLockMotionSample: Equatable, Sendable {
    public let hostTimestamp: Double
    public let rollRadians: Double
    public let quaternion: simd_quatd?
    public let gravity: SIMD3<Double>?
    public let rotationRate: SIMD3<Double>?
    /// Gravity-removed device-frame acceleration in G. Drives the translation
    /// (up/down/left/right) shake stabilizer via velocity integration.
    public let userAcceleration: SIMD3<Double>?
    public let sensorCardinalDegrees: Double?

    public init(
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

public enum HorizonLockMotionReadiness: String, Equatable, Sendable {
    case stopped
    case unavailable
    case starting
    case ready
    case failed
}

public protocol HorizonLockMotionSource: AnyObject {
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

public extension HorizonLockMotionSource {
    @discardableResult func setFallbackRollRadians(_ radians: Double) -> Bool { false }
    func setUnboundedGyroFreeRun(_ unbounded: Bool) {}
    var gravityGateDiagnostics: String { "n/a" }
}

/// Why the roll estimator did or did not take a gravity reading.
public enum HorizonLockGravityGate: String, Sendable {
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
public struct HorizonLockFrameOrientation: Equatable, Sendable {
    public let baseRotationDegrees: Double
    public let isMirrored: Bool

    public init(baseRotationDegrees: Double = 0, isMirrored: Bool = false) {
        self.baseRotationDegrees = baseRotationDegrees.isFinite ? baseRotationDegrees : 0
        self.isMirrored = isMirrored
    }

    public static func latchedBaseRotationDegrees(
        requested: Double,
        current: Double,
        isRunning: Bool,
        usesOrientationReference: Bool
    ) -> Double {
        let requested = requested.isFinite ? requested : 0
        guard isRunning, !usesOrientationReference else { return requested }
        return current.isFinite ? current : 0
    }

    public func opticalRollRadians(from deviceRollRadians: Double) -> Double {
        guard deviceRollRadians.isFinite else { return 0 }
        var roll = deviceRollRadians - baseRotationDegrees * .pi / 180
        roll.formTruncatingRemainder(dividingBy: 2 * .pi)
        if roll > .pi { roll -= 2 * .pi }
        if roll < -.pi { roll += 2 * .pi }
        return isMirrored ? -roll : roll
    }
}
/// Pure gravity-to-roll conversion shared by the estimator and the iOS Core Motion adapter.
public enum HorizonLockGravityRoll {
    public static func rollRadians(gravityX: Double, gravityY: Double) -> Double? {
        guard gravityX.isFinite, gravityY.isFinite else { return nil }
        let magnitude = hypot(gravityX, gravityY)
        guard magnitude >= HorizonLockRollEstimator.gravityProjectionThresholdBase else {
            return nil
        }
        return atan2(-gravityX, -gravityY)
    }

    /// Uses the relaxed projection threshold after a sustained gravity outage.
    public static func rollRadians(
        gravityX: Double,
        gravityY: Double,
        outageSeconds: Double
    ) -> Double? {
        guard gravityX.isFinite, gravityY.isFinite else { return nil }
        let magnitude = hypot(gravityX, gravityY)
        let relaxProgress = min(
            1,
            outageSeconds / HorizonLockRollEstimator.gravityThresholdRelaxSeconds
        )
        let threshold = HorizonLockRollEstimator.gravityProjectionThresholdBase
            + (HorizonLockRollEstimator.gravityProjectionThresholdMax
                - HorizonLockRollEstimator.gravityProjectionThresholdBase) * relaxProgress
        guard magnitude >= threshold else { return nil }
        return atan2(-gravityX, -gravityY)
    }

    public static func sensorCardinalDegrees(gravityX: Double, gravityY: Double) -> Double? {
        guard let roll = rollRadians(gravityX: gravityX, gravityY: gravityY) else {
            return nil
        }
        return HorizonLockSensorCardinalEstimator.cardinalDegrees(for: roll)
    }

    public static func resolvedRollRadians(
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

public struct HorizonLockRollEstimate: Equatable, Sendable {
    public init(rollRadians: Double, sensorCardinalDegrees: Double?) {
        self.rollRadians = rollRadians
        self.sensorCardinalDegrees = sensorCardinalDegrees
    }

    public let rollRadians: Double
    public let sensorCardinalDegrees: Double?
}

public struct HorizonLockSensorCardinalEstimator: Sendable {
    public static let hysteresisDegrees = 5.0

    public private(set) var currentDegrees: Double?

    public init(currentDegrees: Double? = nil) {
        self.currentDegrees = currentDegrees
    }

    public mutating func reset() {
        currentDegrees = nil
    }

    public mutating func update(gravityX: Double, gravityY: Double) -> Double? {
        guard let roll = HorizonLockGravityRoll.rollRadians(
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

    public mutating func update(gravity: SIMD3<Double>) -> Double? {
        update(gravityX: gravity.x, gravityY: gravity.y)
    }

    public static func cardinalDegrees(for rollRadians: Double) -> Double {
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

public struct HorizonLockRollEstimator: Sendable {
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
    public static let gravityProjectionThresholdBase = 0.25
    public static let gravityProjectionThresholdMax = 0.35
    public static let gravityThresholdRelaxSeconds = 0.5
    // HZRESP: shortened from 0.2s so a gravity re-acquisition snaps back to the
    // true roll quickly instead of easing in over a fifth of a second, which
    // read as the horizon "slowly catching up" to the phone. Tradeoff: a very
    // large gravity/gyro disagreement at re-acquisition resolves in ~80 ms
    // instead of 200 ms, so a rare correction step is a little more abrupt —
    // acceptable for a live horizon that must feel immediate.
    static let gravityRejoinDurationSeconds = 0.08
    /// Largest disagreement between the propagated roll and a gravity reading
    /// that is still treated as drift rather than as an untrustworthy reading.
    public static let gravityAgreementDegrees = 25.0
    /// How long a trustworthy gravity reading may keep DISAGREEING with the
    /// established estimate while the gyroscope supplies NO delta before the
    /// estimate converges to gravity anyway. Without this the gate has no
    /// convergence path: once the estimate and gravity diverge past
    /// `gravityAgreementDegrees` (e.g. a fast roll whose intervening samples
    /// arrived with no quaternion and no rotation rate, so nothing integrated
    /// the turn), every reading is refused as `.disagreed` and, with no gyro
    /// delta to move it, the estimate stays wrong for the session — the same
    /// deadlock as the landscape acquisition bug, one step later. A reading
    /// that has ANY gyro delta resets this timer, so the flat-laydown case (a
    /// single bad near-flat reading, which always carries quaternion/rate
    /// history) is still refused. 0.35 s is longer than any real sample gap yet
    /// short enough that a genuinely diverged estimate re-locks quickly.
    public static let gravityDisagreementConvergeSeconds = 0.35
    /// How long the gyroscope may carry the roll when gravity cannot supply it,
    /// for the *level* modes. A level mode references a stable horizon, so an
    /// unbounded free-run would let gyro drift accumulate into a wrong tilt.
    /// HZOPT918A1: Reduced from 1.0s to 0.5s for faster gravity re-acquisition.
    public static let gravityFreeRunLimitSeconds = 0.5
    /// Largest single-sample gyro-integrated roll delta accepted while gravity
    /// is unavailable. At 120 Hz this bounds a real turn to 3000 deg/s, which
    /// is far above any handheld motion, and rejects a spurious spike.
    static let maxFreeRunDeltaRadians = 25.0 * .pi / 180

    public private(set) var rollRadians: Double
    public private(set) var sensorCardinalDegrees: Double?

    /// When true, gyroscope integration carries the roll indefinitely while
    /// gravity is unavailable, instead of being cut at
    /// `gravityFreeRunLimitSeconds`. 360 lock is orientation-agnostic and must
    /// keep tracking a spin performed while the phone is flat (where gravity
    /// gives no usable roll), so it drives the correction straight from the
    /// gyro z-rate. Level modes keep the bounded free-run so gyro drift cannot
    /// accumulate into a wrong tilt around their stable horizon.
    public var unboundedGyroFreeRun = false

    /// Diagnostics for the most recent gravity reading. `lastGravityRollDegrees`
    /// is the reading itself in degrees, nil when none was available;
    /// `lastGravityGate` says whether it was allowed to move the estimate.
    public private(set) var lastGravityRollDegrees: Double?
    public private(set) var lastGravityGate: HorizonLockGravityGate = .unavailable

    private var fallbackRollRadians: Double
    private var previousQuaternion: simd_quatd?
    private var previousTimestamp: Double?
    private var hasSample = false
    private var hasGravityReference = false
    private var gravityWasUnavailable = false
    private var gravityRejoinElapsed = 0.0
    private var isRejoiningGravity = false
    private var rejoinPredictedRollRadians = 0.0
    /// Accumulated time a trustworthy gravity reading has been rejected as
    /// `.disagreed` while the gyroscope supplied no delta. Drives the bounded
    /// convergence in the tracking branch; any usable gyro delta resets it.
    private var disagreementWithoutRateSeconds = 0.0
    /// How long gravity has been unable to supply the roll. Read by the
    /// diagnostics so a sustained outage is visible on device.
    public private(set) var gravityOutageSeconds = 0.0
    private var cardinalEstimator = HorizonLockSensorCardinalEstimator()

    public init(fallbackRollRadians: Double? = nil) {
        let fallback = fallbackRollRadians.flatMap { $0.isFinite ? $0 : nil } ?? 0
        self.fallbackRollRadians = fallback
        rollRadians = fallback
        sensorCardinalDegrees = nil
    }

    public mutating func reset() {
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
        disagreementWithoutRateSeconds = 0
        gravityOutageSeconds = 0
        cardinalEstimator.reset()
    }

    @discardableResult
    public mutating func setFallbackRollRadians(_ radians: Double) -> Bool {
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

    public mutating func update(
        timestamp: Double,
        quaternion: simd_quatd?,
        gravity: SIMD3<Double>,
        rotationRate: SIMD3<Double>? = nil
    ) -> HorizonLockRollEstimate? {
        guard timestamp.isFinite else { return nil }
        if let previousTimestamp, timestamp <= previousTimestamp { return nil }
        // Single explicit finite gate for the gravity vector. Downstream
        // (`HorizonLockGravityRoll.rollRadians`, the cardinal estimator, the
        // gyro delta) each already reject non-finite input on their own, so a
        // NaN/Inf component never corrupted the estimate — but that safety was
        // scattered and implicit. Concentrating it here makes it one obvious
        // contract and matches the timestamp guard above. No behavior change on
        // valid input.
        guard gravity.x.isFinite, gravity.y.isFinite, gravity.z.isFinite else { return nil }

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
        let gravityRoll = HorizonLockGravityRoll.rollRadians(
            gravityX: gravity.x,
            gravityY: gravity.y,
            outageSeconds: gravityOutageSeconds
        )
        sensorCardinalDegrees = cardinalEstimator.update(
            gravityX: gravity.x,
            gravityY: gravity.y
        )

        if let gravityRoll {
            let hadGravityReference = hasGravityReference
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
                if !hadGravityReference {
                    // First trustworthy gravity reading: the estimate has never
                    // been anchored to gravity, so its current value (the
                    // fallback, or 0) is not a horizon to disagree with — it is
                    // an uninitialized guess. Acquire the reading directly.
                    // Gating it against that guess is exactly the landscape
                    // bug: a phone held steadily tilted past
                    // `gravityAgreementDegrees` gave a correct 49.87 degree
                    // reading that disagreed with the 0 fallback by more than
                    // the gate, was refused, and — with no gyro delta to nudge
                    // it — the estimate stayed pinned at 0 for the session, so
                    // the correction was always zero. Tracking (rejecting a
                    // reading that disagrees with an ESTABLISHED horizon) only
                    // begins once a reference exists.
                    rollRadians = gravityRoll
                    disagreementWithoutRateSeconds = 0
                } else if abs(disagreement) <= Self.gravityAgreementDegrees * .pi / 180 {
                    rollRadians += disagreement
                    disagreementWithoutRateSeconds = 0
                } else if deltaRoll == nil,
                          disagreementWithoutRateSeconds + deltaTime
                            >= Self.gravityDisagreementConvergeSeconds {
                    // The reading disagrees with the established horizon AND the
                    // gyroscope has supplied no delta for long enough that the
                    // estimate cannot be brought back by integration. Discarding
                    // gravity now would deadlock the estimate exactly as the
                    // acquisition bug did, one step later: a fast roll whose
                    // intervening samples carried no quaternion and no rate
                    // leaves the estimate stale, every subsequent reading is
                    // refused, and nothing ever moves it. Converge to gravity.
                    // A reading WITH any gyro delta never reaches here (it resets
                    // the timer below), so a single bad near-flat reading — which
                    // always carries quaternion/rate history — is still refused.
                    rollRadians = gravityRoll
                    disagreementWithoutRateSeconds = 0
                } else {
                    lastGravityGate = .disagreed
                    // Only a reading with no usable gyro delta accumulates toward
                    // convergence; any delta means the gyroscope can still track
                    // the turn, so the timer resets and the reading stays refused.
                    if deltaRoll == nil {
                        disagreementWithoutRateSeconds += deltaTime
                    } else {
                        disagreementWithoutRateSeconds = 0
                    }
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
    public static func opticalZDeltaRadians(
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

    public static func normalizedQuaternion(_ quaternion: simd_quatd) -> simd_quatd? {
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
