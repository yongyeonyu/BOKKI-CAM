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
    public static func level(
        _ data: Data,
        rollRadians: Double,
        outputFormat: OutputFormat
    ) -> Data? {
        guard rollRadians.isFinite,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        guard width > 1, height > 1 else { return nil }

        let maxRad = maximumCorrectionDegrees * .pi / 180
        let greenBand = greenBandDegrees * .pi / 180
        let excess = max(0, min(abs(rollRadians), maxRad) - greenBand)
        let cropScale = CGFloat(boundingScale(
            width: Double(image.width),
            height: Double(image.height),
            radians: excess
        ))
        let cropW = width / cropScale
        let cropH = height / cropScale

        let ci = CIImage(cgImage: image)
        let center = CGPoint(x: width / 2, y: height / 2)
        let rotate = CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: rollRadians)
            .translatedBy(x: -center.x, y: -center.y)
        let rotated = ci.transformed(by: rotate)
        let cropRect = CGRect(
            x: center.x - cropW / 2,
            y: center.y - cropH / 2,
            width: cropW,
            height: cropH
        ).integral

        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let outputCG = context.createCGImage(rotated, from: cropRect) else { return nil }
        let output = NSMutableData()
        let type = outputFormat == .jpeg ? UTType.jpeg.identifier : UTType.heic.identifier
        guard let destination = CGImageDestinationCreateWithData(output, type as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, outputCG, (properties ?? [:]) as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
