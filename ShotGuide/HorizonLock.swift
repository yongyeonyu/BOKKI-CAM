@preconcurrency import AVFoundation
import CoreGraphics
import SensorEngine
import CoreMedia
import CoreVideo
import Foundation
import simd
import CameraCore
import VideoModes

extension HorizonLockResponsiveness {
    var displayName: String {
        switch self {
        case .fast: "Fast"
        case .medium: "Medium"
        case .slow: "Slow"
        }
    }
}

/// Crop values retained for the inactive software translation-stabilizer path.
extension ShakeStabilizationStrength {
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

}

extension HorizonLockMode {
    var displayName: String {
        switch self {
        case .off: "Off"
        case .lock360: "On"
        }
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
