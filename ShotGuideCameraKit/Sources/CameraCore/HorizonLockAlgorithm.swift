import Foundation
import CoreGraphics

/// Aspect-preserving still-image downsize dimensions shared by the live
/// output readout and MultiPhoto's pre-Horizon render step.
public enum PhotoRasterGeometry {
    public static func resizedSize(source: CGSize, requested: CGSize?) -> CGSize {
        guard source.width.isFinite, source.height.isFinite,
              source.width > 0, source.height > 0,
              let requested,
              requested.width.isFinite, requested.height.isFinite,
              requested.width > 0, requested.height > 0,
              requested.width <= source.width, requested.height <= source.height,
              requested.width < source.width || requested.height < source.height else {
            return source.width > 0 && source.height > 0 ? source : .zero
        }
        let scale = min(1, max(requested.width, requested.height) / max(source.width, source.height))
        return CGSize(
            width: min(source.width, max(1, (source.width * scale).rounded())),
            height: min(source.height, max(1, (source.height * scale).rounded()))
        )
    }

    /// Estimated upright dimensions for a still whose source raster is left
    /// unrotated and whose saved orientation is carried by the capture angle / EXIF.
    /// Resizing and roll cropping stay in source-raster space; only the returned
    /// display dimensions account for a quarter-turn capture rotation.
    public static func uprightEstimatedOutputSize(
        source: CGSize,
        requested: CGSize?,
        horizonRollRadians: Double?,
        captureRotationDegrees: Double
    ) -> CGSize? {
        let resized = resizedSize(source: source, requested: requested)
        guard resized.width.isFinite, resized.height.isFinite,
              resized.width > 0, resized.height > 0,
              captureRotationDegrees.isFinite else { return nil }

        let raster: CGSize
        if let roll = horizonRollRadians {
            guard roll.isFinite else { return nil }
            if abs(roll) > (0.5 * .pi / 180) {
                raster = HorizonLeveling.outputDimensions(
                    width: Int(resized.width), height: Int(resized.height), rollRadians: roll
                )
            } else {
                raster = resized
            }
        } else {
            raster = resized
        }
        guard raster.width.isFinite, raster.height.isFinite,
              raster.width > 0, raster.height > 0 else { return nil }

        let normalized = (captureRotationDegrees.truncatingRemainder(dividingBy: 360) + 360)
            .truncatingRemainder(dividingBy: 360)
        let isQuarterTurn = [90.0, 270.0].contains { abs(normalized - $0) < 0.5 }
        let isUnturned = abs(normalized) < 0.5 || abs(normalized - 180) < 0.5
        guard isQuarterTurn || isUnturned else { return nil }
        return isQuarterTurn ? CGSize(width: raster.height, height: raster.width) : raster
    }
}

/// Pixel geometry shared by live framing readback and saved-video cropping.
public enum VideoFramingGeometry {
    /// Returns an even-sized center crop inside the source raster; it never upscales.
    public static func croppedSize(source: CGSize, ratio: CGFloat) -> CGSize {
        guard source.width.isFinite, source.height.isFinite, ratio.isFinite,
              source.width > 0, source.height > 0, ratio > 0 else { return .zero }
        let width = min(source.width, source.height * ratio)
        let height = min(source.height, source.width / ratio)
        func even(_ value: CGFloat) -> CGFloat { CGFloat(Int(value / 2) * 2) }
        return CGSize(width: even(width), height: even(height))
    }

    /// The exact pixel window used by the exporter, before moving it to (0, 0).
    public static func cropRect(source: CGSize, ratio: CGFloat) -> CGRect {
        let size = croppedSize(source: source, ratio: ratio)
        guard size.width > 0, size.height > 0 else { return .zero }
        return CGRect(x: (source.width - size.width) / 2,
                      y: (source.height - size.height) / 2,
                      width: size.width, height: size.height)
    }

    /// The center aspect crop used for rendered still images. This preserves
    /// the existing Core Graphics `.integral` behavior of the photo exporter.
    public static func photoAspectCropRect(source: CGSize, ratio: CGFloat) -> CGRect {
        guard source.width.isFinite, source.height.isFinite, ratio.isFinite,
              source.width > 0, source.height > 0, ratio > 0 else { return .zero }
        if source.width / source.height > ratio {
            let width = source.height * ratio
            return CGRect(x: (source.width - width) / 2, y: 0,
                          width: width, height: source.height).integral
        }
        let height = source.width / ratio
        return CGRect(x: 0, y: (source.height - height) / 2,
                      width: source.width, height: height).integral
    }

    public static func previewCropRect(source: CGSize, crop: CGRect, preview: CGRect,
                                       quarterTurn: Bool = false) -> CGRect {
        guard source.width > 0, source.height > 0,
              crop.width > 0, crop.height > 0,
              preview.width > 0, preview.height > 0 else { return .zero }
        let widthFraction = crop.width / source.width
        let heightFraction = crop.height / source.height
        let width = preview.width * (quarterTurn ? heightFraction : widthFraction)
        let height = preview.height * (quarterTurn ? widthFraction : heightFraction)
        return CGRect(x: preview.midX - width / 2, y: preview.midY - height / 2,
                      width: width, height: height)
    }

    /// Projects an output crop onto an aspect-fit preview of the whole source.
    /// Quarter-turn canvases exchange the crop fractions, not the pixel count.
    public static func previewCropRect(
        source: CGSize, ratio: CGFloat, preview: CGRect, quarterTurn: Bool = false
    ) -> CGRect {
        previewCropRect(source: source, crop: cropRect(source: source, ratio: ratio),
                        preview: preview, quarterTurn: quarterTurn)
    }
}

/// Display-only interpolation; saved-photo leveling keeps its measured residual.
public enum PhotoHorizonPreviewPolicy {
    public static func nextScale(current: Double, target: Double, elapsed: TimeInterval) -> Double {
        guard current.isFinite, target.isFinite, elapsed.isFinite else { return 1 }
        let weight = 1 - exp(-max(0, elapsed) / 0.06)
        return current + (target - current) * weight
    }

    public static func correctionRadians(residual: Double) -> Double {
        guard residual.isFinite else { return 0 }
        let quarter = Double.pi / 2
        let wrapped = residual - (residual / quarter).rounded() * quarter
        let boundary = Double.pi / 4
        // Half the former ±15° transition around each diagonal: 37.5...52.5°.
        let fullCorrectionLimit = boundary - 7.5 * .pi / 180
        let magnitude = abs(wrapped)
        guard magnitude > fullCorrectionLimit else { return wrapped }
        let t = min(1, (magnitude - fullCorrectionLimit) / (boundary - fullCorrectionLimit))
        let fade = 1 - t * t * (3 - 2 * t)
        return wrapped * fade
    }
}

public struct HorizonLockTransform: Equatable, Sendable {
    /// The original capture PTS, in the same clock domain as the source sample.
    public let presentationTimestamp: Double
    /// The source PTS mapped to the host clock used by Core Motion.
    public let hostTimestamp: Double
    /// The physical roll correction rendered into the pixel buffer.
    public let rotationDegrees: Double
    /// Electronic stabilization offset in SOURCE pixels, applied on top of the
    /// roll rotation: the rendered frame is shifted by (−translationX, −translationY)
    /// so a high-frequency shake is cancelled while the crop margin absorbs the
    /// motion. Zero when stabilization is off or the shake exceeds the margin.
    public var translationX: Double = 0
    public var translationY: Double = 0
    /// A fixed per-session safe-crop factor. It never changes with the current
    /// roll and determines the reduced output raster dimensions.
    public let cropScale: Double
    public let sourceWidth: Int
    public let sourceHeight: Int

    public init(presentationTimestamp: Double, hostTimestamp: Double, rotationDegrees: Double,
                translationX: Double = 0, translationY: Double = 0, cropScale: Double,
                sourceWidth: Int, sourceHeight: Int) {
        self.presentationTimestamp = presentationTimestamp
        self.hostTimestamp = hostTimestamp
        self.rotationDegrees = rotationDegrees
        self.translationX = translationX
        self.translationY = translationY
        self.cropScale = cropScale
        self.sourceWidth = sourceWidth
        self.sourceHeight = sourceHeight
    }

    public var outputDimensions: HorizonLockOutputDimensions {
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

    public var isIdentity: Bool {
        abs(rotationDegrees) < 0.000_001 && abs(cropScale - 1) < 0.000_001
    }

    public var affineTransform: CGAffineTransform {
        let sourceCenterX = CGFloat(sourceWidth) / 2
        let sourceCenterY = CGFloat(sourceHeight) / 2
        let dimensions = outputDimensions
        let outputCenterX = CGFloat(dimensions.width) / 2
        let outputCenterY = CGFloat(dimensions.height) / 2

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
public struct HorizonLockStabilizer: Sendable {
    public init() {}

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
    public mutating func apply(_ responsiveness: HorizonLockResponsiveness) {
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

    public mutating func reset() {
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
    public mutating func offset(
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

public struct HorizonLockAngleFilter: Sendable {
    public private(set) var mode: HorizonLockMode
    private var previousRoll: Double?
    private var unwrappedRoll = 0.0
    // The safe crop depends on format and mode, never on the instantaneous roll.
    private var cropFormat: (width: Int, height: Int)?
    private var cropScale = 1.0

    public init(mode: HorizonLockMode) {
        self.mode = mode
    }

    /// The accumulated turn actually used for the correction, in degrees. The
    /// per-frame diagnostics record this so a divergence from the measured roll
    /// is visible on device instead of only in the rendered image.
    public var accumulatedRollDegrees: Double { unwrappedRoll * 180 / .pi }

    /// Only used when a session (re)starts. Never call this for a cardinal
    /// orientation change: `transform` accumulates the shortest roll delta, so
    /// a base-rotation change is already absorbed as a single continuous step.
    /// Restarting here would re-seed `unwrappedRoll` from the wrapped roll and
    /// jump the correction by a whole turn.
    public mutating func reset(mode: HorizonLockMode? = nil) {
        if let mode { self.mode = mode }
        previousRoll = nil
        unwrappedRoll = 0
        cropFormat = nil
    }

    public mutating func transform(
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

        if cropFormat?.width != width || cropFormat?.height != height {
            cropScale = HorizonLockGeometry.fixedCropScale(
                width: width, height: height,
                maximumCorrectionDegrees: mode.fixedCropMaximumDegrees
            )
            cropFormat = (width, height)
        }
        return HorizonLockTransform(
            presentationTimestamp: timestamp,
            hostTimestamp: timestamp,
            rotationDegrees: target,
            cropScale: cropScale,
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
