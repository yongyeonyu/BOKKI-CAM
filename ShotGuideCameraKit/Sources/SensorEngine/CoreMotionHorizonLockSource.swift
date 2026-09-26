#if os(iOS)
@preconcurrency import CoreMotion
import Foundation
import simd

/// Emits gravity-derived image-plane roll with Core Motion's boot-relative
/// timestamp. The timestamp is aligned to the capture PTS in the frame
/// processor through CMSyncConvertTime, never through callback delivery time.
public final class CoreMotionHorizonLockSource: HorizonLockMotionSource, @unchecked Sendable {
    public init() {}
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

    public var isAvailable: Bool { manager.isDeviceMotionAvailable }

    /// Enable unbounded gyroscope free-run for orientation-agnostic (360) mode.
    /// Must be set before `start`; it configures how the roll estimator bridges
    /// a gravity outage. See `HorizonLockRollEstimator.unboundedGyroFreeRun`.
    public func setUnboundedGyroFreeRun(_ unbounded: Bool) {
        lock.withLock { estimator.unboundedGyroFreeRun = unbounded }
    }

    /// Prefetch Core Motion by starting device motion updates early.
    /// Call this when the camera UI opens to reduce Horizon Lock start delay.
    /// The prefetched source is reused on the first HorizonLockFrameProcessor.start().
    public static func prefetch() {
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
    public static func cancelPrefetch() {
        prefetchLock.withLock {
            prefetchSource?.manager.stopDeviceMotionUpdates()
            prefetchSource = nil
        }
    }

    /// Consume the prefetched source, transferring its warmed-up state to a new instance.
    /// Returns nil if no prefetch was started or if it was already consumed.
    public static func consumePrefetched() -> CoreMotionHorizonLockSource? {
        prefetchLock.withLock {
            defer { prefetchSource = nil }
            return prefetchSource
        }
    }

    public var readiness: HorizonLockMotionReadiness {
        lock.withLock { motionReadiness }
    }

    public var gravityGateDiagnostics: String {
        lock.withLock {
            let roll = estimator.lastGravityRollDegrees.map { String($0) } ?? "none"
            let outage = String(estimator.gravityOutageSeconds)
            return "gate=\(estimator.lastGravityGate.rawValue);roll_deg=\(roll);outage_s=\(outage)"
        }
    }

    /// The screen supplies a reference only until gravity establishes one.
    @discardableResult
    public func setFallbackRollRadians(_ radians: Double) -> Bool {
        guard radians.isFinite else { return false }
        return lock.withLock {
            estimator.setFallbackRollRadians(radians)
        }
    }

    @discardableResult
    public func start(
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
                let becameReady = self.motionReadiness != .ready
                self.motionReadiness = .ready
                return (
                    self.handler,
                    becameReady ? self.readinessHandler : nil,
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

    public func stop() {
        manager.stopDeviceMotionUpdates()
        lock.withLock {
            motionGeneration &+= 1
            handler = nil
            readinessHandler = nil
            motionReadiness = .stopped
            estimator.reset()
        }
    }

    public static func rollRadians(gravityX: Double, gravityY: Double) -> Double? {
        HorizonLockGravityRoll.rollRadians(gravityX: gravityX, gravityY: gravityY)
    }

    public static func rollRadians(
        gravityX: Double,
        gravityY: Double,
        outageSeconds: Double
    ) -> Double? {
        HorizonLockGravityRoll.rollRadians(
            gravityX: gravityX,
            gravityY: gravityY,
            outageSeconds: outageSeconds
        )
    }

    public static func sensorCardinalDegrees(gravityX: Double, gravityY: Double) -> Double? {
        HorizonLockGravityRoll.sensorCardinalDegrees(gravityX: gravityX, gravityY: gravityY)
    }

    public static func opticalZDeltaRadians(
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
    public static func resolvedRollRadians(
        gravityX: Double,
        gravityY: Double,
        fallback: Double?
    ) -> Double? {
        HorizonLockGravityRoll.resolvedRollRadians(
            gravityX: gravityX,
            gravityY: gravityY,
            fallback: fallback
        )
    }
}

#endif
