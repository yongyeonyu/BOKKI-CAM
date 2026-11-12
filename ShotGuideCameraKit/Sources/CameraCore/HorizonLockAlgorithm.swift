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
        fixedCropRadians: Double? = nil,
        captureRotationDegrees: Double
    ) -> CGSize? {
        let resized = resizedSize(source: source, requested: requested)
        guard resized.width.isFinite, resized.height.isFinite,
              resized.width > 0, resized.height > 0,
              captureRotationDegrees.isFinite else { return nil }

        let raster: CGSize
        if let fixed = fixedCropRadians {
            // A fixed-size crop is the same for every tilt (level included).
            raster = HorizonLeveling.outputDimensions(
                width: Int(resized.width), height: Int(resized.height),
                rollRadians: 0, fixedCropRadians: fixed
            )
        } else if let roll = horizonRollRadians {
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
    /// POLICYPKG1112: true when the sensor format already has the aspect (orientation-independent, 1% tolerance).
    /// `landscapeRatio` is long side over short side (16:9 and 9:16 are both 16/9); `nil` is an aspect no sensor
    /// format has (1:1).
    public static func isNativeAspect(width: Int, height: Int, landscapeRatio: Double?) -> Bool {
        guard width > 0, height > 0, let target = landscapeRatio else { return false }
        let ratio = Double(max(width, height)) / Double(min(width, height))
        return abs(ratio - target) < 0.01 * target
    }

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
    /// motion. Zero when stabilization is off; bounded by the available crop margin.
    public var translationX: Double = 0
    public var translationY: Double = 0
    /// A fixed per-session safe-crop factor. It never changes with the current
    /// roll and determines the reduced output raster dimensions.
    public let cropScale: Double
    /// HZFIX1029: extra magnification for a roll beyond the fixed crop's angle, so the
    /// output raster (sized by `cropScale`) stays fully covered instead of showing corners.
    /// 1 while the roll is within the angle.
    public var zoom: Double = 1
    public let sourceWidth: Int
    public let sourceHeight: Int

    public init(presentationTimestamp: Double, hostTimestamp: Double, rotationDegrees: Double,
                translationX: Double = 0, translationY: Double = 0, cropScale: Double, zoom: Double = 1,
                sourceWidth: Int, sourceHeight: Int) {
        self.presentationTimestamp = presentationTimestamp
        self.hostTimestamp = hostTimestamp
        self.rotationDegrees = rotationDegrees
        self.translationX = translationX
        self.translationY = translationY
        self.cropScale = cropScale
        self.zoom = zoom.isFinite && zoom > 1 ? zoom : 1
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
        abs(rotationDegrees) < 0.000_001 && abs(cropScale - 1) < 0.000_001 && abs(zoom - 1) < 0.000_001
            && abs(translationX) < 0.000_001 && abs(translationY) < 0.000_001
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
            .scaledBy(x: CGFloat(zoom), y: CGFloat(zoom))
            .rotated(by: CGFloat(rotationDegrees * .pi / 180))
            .translatedBy(
                x: -sourceCenterX - CGFloat(translationX),
                y: -sourceCenterY - CGFloat(translationY)
            )
    }
}

public struct HorizonLockAngleFilter: Sendable {
    public private(set) var mode: HorizonLockMode
    /// HZFIX1029: the tilt the fixed crop is sized for; nil means the mode's own default.
    public let fixedCropMaximumDegrees: Double?
    private var previousRoll: Double?
    private var unwrappedRoll = 0.0
    // The safe crop depends on format and mode, never on the instantaneous roll.
    private var cropFormat: (width: Int, height: Int)?
    private var cropScale = 1.0

    public init(mode: HorizonLockMode, fixedCropMaximumDegrees: Double? = nil) {
        self.mode = mode
        self.fixedCropMaximumDegrees = fixedCropMaximumDegrees
    }

    public var cropMaximumDegrees: Double { fixedCropMaximumDegrees ?? mode.fixedCropMaximumDegrees }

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
                maximumCorrectionDegrees: cropMaximumDegrees
            )
            cropFormat = (width, height)
        }
        // VIDCLAMP1031: a fixed angle corrects the tilt only up to that angle, as in Photo; beyond it the
        // frame stays at the limit instead of being magnified. Auto fit (angle 0) has no limit: it keeps the
        // horizon level at any tilt and magnifies by exactly what the tilt needs.
        let (rotation, zoom) = HorizonLockGeometry.correction(
            targetDegrees: target, width: width, height: height,
            cropScale: cropScale, fixedLimitDegrees: fixedCropMaximumDegrees
        )
        return HorizonLockTransform(
            presentationTimestamp: timestamp,
            hostTimestamp: timestamp,
            rotationDegrees: rotation,
            cropScale: cropScale,
            zoom: zoom,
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

// HZLIB1031: the pieces of the Horizon pipeline that used to live inline in the frame processor, so the
// rotation / zoom / crop chain is one tested unit shared by every renderer and preview.
extension HorizonLockGeometry {
    /// The rotation and zoom for a requested correction. A fixed limit (> 0) stops correcting at the limit
    /// and never magnifies; no limit (Auto fit) corrects at any tilt and magnifies by what the tilt needs.
    public static func correction(
        targetDegrees: Double,
        width: Int,
        height: Int,
        cropScale: Double,
        fixedLimitDegrees: Double?
    ) -> (rotationDegrees: Double, zoom: Double) {
        if let limit = fixedLimitDegrees, limit > 0 {
            return (min(limit, max(-limit, targetDegrees)), 1)
        }
        let needed = HorizonLeveling.boundingScale(
            width: Double(width), height: Double(height), radians: targetDegrees * .pi / 180
        )
        return (targetDegrees, max(1, needed / cropScale))
    }
}

extension HorizonLockTransform {
    /// A shake-stabilization crop larger than the roll crop wins; the zoom keeps the coverage the roll needs
    /// when the output raster shrinks to that crop.
    public func applyingShakeCrop(_ shakeCropScale: Double) -> HorizonLockTransform {
        guard shakeCropScale > cropScale else { return self }
        return HorizonLockTransform(
            presentationTimestamp: presentationTimestamp,
            hostTimestamp: hostTimestamp,
            rotationDegrees: rotationDegrees,
            cropScale: shakeCropScale,
            zoom: max(1, zoom * cropScale / shakeCropScale),
            sourceWidth: sourceWidth,
            sourceHeight: sourceHeight
        )
    }

    /// The transform handed to the renderer. The renderers rotate the opposite way from the filter's
    /// target, so the rotation is negated here; zoom and crop are carried through unchanged.
    public func forRenderer(
        presentationTimestamp: Double,
        rollEnabled: Bool,
        translationX: Double,
        translationY: Double
    ) -> HorizonLockTransform {
        HorizonLockTransform(
            presentationTimestamp: presentationTimestamp,
            hostTimestamp: hostTimestamp,
            rotationDegrees: rollEnabled ? -rotationDegrees : 0,
            translationX: translationX,
            translationY: translationY,
            cropScale: cropScale,
            zoom: zoom,
            sourceWidth: sourceWidth,
            sourceHeight: sourceHeight
        )
    }

    /// The filter-side rotation to hold when a motion sample is missing, taken from the last renderer-side
    /// transform. `forRenderer` negates the rotation, so holding must negate it back or a held frame turns
    /// the opposite way for as long as the sample is missing.
    public func heldRotationDegrees(rollEnabled: Bool) -> Double {
        rollEnabled ? -rotationDegrees : 0
    }
}
