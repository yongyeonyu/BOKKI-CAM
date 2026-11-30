import Foundation
import CoreGraphics
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Shared horizon (roll) leveling for still images, usable from both the app
/// target and the multi-camera engine package. Ports the proven single-camera
/// algorithm from CameraCaptureService.horizonLevelledPhotoData:
///  • rotate about center by +rollRadians in the image's own pixel space
///  • crop only for the tilt BEYOND the ~2° green band (full-res within it)
///  • PRESERVE the original EXIF orientation tag (do not bake orientation)
public enum HorizonLeveling {
    /// Maximum correction the fixed crop budgets for (lock360 = 30°).
    public static let maximumCorrectionDegrees: Double = 30
    /// Within this residual tilt the image stays full resolution (no crop).
    public static let greenBandDegrees: Double = 2

    /// Pixel window used by `level(_:rollRadians:outputFormat:)`. Kept here so
    /// the live crop readout and the encoder use the same integral rounding.
    /// HZFIX1029: the crop may be sized for a fixed angle (`fixedCropRadians`) larger than
    /// the actual roll, so every still or video taken within that angle has the same output
    /// size. The crop always covers the actual roll, so a tilt beyond the fixed angle simply
    /// crops more rather than leaving corners uncovered.
    public static func outputCropRect(
        width: Int, height: Int, rollRadians: Double, fixedCropRadians: Double? = nil
    ) -> CGRect {
        guard width > 1, height > 1, rollRadians.isFinite else { return .zero }
        let w = CGFloat(width)
        let h = CGFloat(height)
        let center = CGPoint(x: w / 2, y: h / 2)
        // FIX26-1028 (#14): the picture is rotated by the whole roll, so the crop must cover
        // the whole roll too; the old 30° clamp and 2° band both left uncovered corners.
        // HZFULL1117: a fixed angle covers every tilt up to it, which past the frame's diagonal is
        // more than the bounding scale at the angle itself.
        let rollScale = boundingScale(width: Double(width), height: Double(height), radians: rollRadians)
        let fixedScale = fixedCropRadians.map {
            HorizonLockGeometry.fixedCropScale(width: width, height: height,
                                               maximumCorrectionDegrees: $0 * 180 / .pi)
        } ?? 1
        let scale = CGFloat(max(rollScale, fixedScale))
        return CGRect(x: center.x - (w / scale) / 2,
                      y: center.y - (h / scale) / 2,
                      width: w / scale, height: h / scale).integral
    }

    /// LEVELFIX1030: a fixed-size crop saves every photo at the same size, so the tilt that is
    /// corrected stops at the fixed angle; a steeper tilt is only corrected up to it.
    public static func clampedRoll(_ roll: Double, fixedCropRadians: Double?) -> Double {
        guard let fixed = fixedCropRadians, fixed.isFinite, fixed > 0 else { return roll }
        return min(max(roll, -fixed), fixed)
    }

    /// A free-size photo is left alone within this tilt.
    public static let minimumFreeRollRadians: Double = 0.5 * .pi / 180

    /// MERGEHZ1113: the angle a Multi Photo picture is turned by, or `nil` when it is not levelled at
    /// all. With a fixed crop every picture is cut (a missing roll counts as 0) and the roll stops at
    /// the fixed angle; without one, a tilt of half a degree or less is left alone. Capture and merge
    /// both read this, so they cannot disagree.
    public static func appliedRoll(rollRadians: Double?, fixedCropRadians: Double?) -> Double? {
        let roll = rollRadians.flatMap { $0.isFinite ? $0 : nil }
        if let fixed = fixedCropRadians {
            return clampedRoll(roll ?? 0, fixedCropRadians: fixed)
        }
        guard let roll, abs(roll) > minimumFreeRollRadians else { return nil }
        return roll
    }

    public static func outputDimensions(
        width: Int, height: Int, rollRadians: Double, fixedCropRadians: Double? = nil
    ) -> CGSize {
        outputCropRect(width: width, height: height, rollRadians: rollRadians,
                       fixedCropRadians: fixedCropRadians).size
    }

    public enum OutputFormat {
        case jpeg
        case heic
    }

    /// The bounding scale needed to keep a rotated w×h raster fully covering the
    /// frame — the crop factor for a given rotation.
    public static func boundingScale(width: Double, height: Double, radians: Double) -> Double {
        guard width > 0, height > 0 else { return 1 }
        let cosine = abs(cos(radians))
        let sine = abs(sin(radians))
        return max(
            (width * cosine + height * sine) / width,
            (width * sine + height * cosine) / height
        )
    }

    /// Level an encoded still image (JPEG/HEIF `Data`) by `rollRadians`.
    /// Returns nil if the image cannot be decoded/encoded; callers fall back to
    /// the unleveled bytes.
    nonisolated(unsafe) private static let levelContext = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])

    public static func level(
        _ data: Data,
        rollRadians: Double,
        fixedCropRadians: Double? = nil,
        outputFormat: OutputFormat
    ) -> Data? {
        guard rollRadians.isFinite,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        guard width > 1, height > 1 else { return nil }

        let ci = CIImage(cgImage: image)
        let center = CGPoint(x: width / 2, y: height / 2)
        let rotate = CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: rollRadians)
            .translatedBy(x: -center.x, y: -center.y)
        let rotated = ci.transformed(by: rotate)
        let cropRect = outputCropRect(width: image.width, height: image.height, rollRadians: rollRadians,
                                      fixedCropRadians: fixedCropRadians)

        // RELREVIEW1123: one shared context without cached intermediates; a new context per photo kept its own
        // full-resolution caches (three in a row for a Multi Photo take on a 4 GB phone).
        guard let outputCG = levelContext.createCGImage(rotated, from: cropRect) else { return nil }
        let output = NSMutableData()
        let type = outputFormat == .jpeg ? UTType.jpeg.identifier : UTType.heic.identifier
        guard let destination = CGImageDestinationCreateWithData(output, type as CFString, 1, nil) else { return nil }
        var encodeProperties = properties ?? [:]
        encodeProperties[kCGImageDestinationLossyCompressionQuality] = 1.0  // PHOTOQ1101 (user: no compression)
        // REVIEW1130 K5: the copied EXIF still named the uncropped raster; give it the cropped size.
        if var exif = encodeProperties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif[kCGImagePropertyExifPixelXDimension] = outputCG.width
            exif[kCGImagePropertyExifPixelYDimension] = outputCG.height
            encodeProperties[kCGImagePropertyExifDictionary] = exif
        }
        CGImageDestinationAddImage(destination, outputCG, encodeProperties as CFDictionary)
        // HDRKEEP1101: the gain map, depth and mattes are levelled with the picture.
        AuxiliaryImageGeometry.addTransformed(
            from: source, mainSize: CGSize(width: width, height: height), outputSize: cropRect.size,
            to: destination
        ) { image in
            image.transformed(by: rotate).cropped(to: cropRect)
                .transformed(by: CGAffineTransform(translationX: -cropRect.minX, y: -cropRect.minY))
        }
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}

/// HZFIX1029: the tilt a "fixed" leveling crop is sized for. Photos at an explicit resolution
/// and every video keep the same output size for any tilt up to this angle (user choice from
/// the sensor menu); a photo at the Auto resolution instead keeps the largest crop for the
/// current tilt.
public enum HorizonFixedCropAngle: Int, CaseIterable, Codable, Sendable, Identifiable {
    case degrees10 = 10
    case degrees15 = 15
    case degrees20 = 20
    case degrees30 = 30
    /// HZFULL1117: sized for every tilt, so a hard shake past 30° stays level at one fixed zoom. The
    /// crop stops growing past the frame's diagonal angle (4:3 → 1.67×), only ~8% per side under ±30°.
    case full = 180

    public static let `default`: HorizonFixedCropAngle = .degrees15
    public var id: Int { rawValue }
    public var radians: Double { Double(rawValue) * .pi / 180 }
    public var title: String { self == .full ? "Full" : "±\(rawValue)°" }

    /// Output size of a `width`×`height` raster cropped for this angle.
    public func outputDimensions(width: Int, height: Int) -> CGSize {
        HorizonLeveling.outputDimensions(width: width, height: height, rollRadians: 0, fixedCropRadians: radians)
    }
}
