import CoreGraphics
import CameraLUTRender
import CoreImage
import CameraQualityRender
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// STAMP1101 (user): a film-camera data-back stamp burned into the photo's lower-left corner —
/// the date, then camera/lens and place lines. Each line is optional.
/// STAMPWHITE1101 (user): near-white letters with no outline, drawn after the colour look so no look
/// can turn them grey.
public struct CameraFilmStamp: Equatable, Sendable {
    public var date: Date?
    public var cameraLine: String?
    public var placeLine: String?

    public init(date: Date? = nil, cameraLine: String? = nil, placeLine: String? = nil) {
        self.date = date
        self.cameraLine = cameraLine
        self.placeLine = placeLine
    }

    public var isEmpty: Bool { date == nil && (cameraLine ?? "").isEmpty && (placeLine ?? "").isEmpty }

    /// `November 1, 2026  14:32` (STAMPDATE1101, user), always in English, 24-hour time.
    public static func dateText(_ date: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMMM d, yyyy  HH:mm"
        return formatter.string(from: date)
    }
}

public enum CameraFilmStampRenderer {
    /// Near-white (sRGB).
    static let ink = (r: 0.96, g: 0.96, b: 0.94)

    /// Burns `stamp` into `image`; returns the image unchanged when the stamp is empty.
    public static func apply(_ stamp: CameraFilmStamp, to image: CIImage) -> CIImage {
        let canvas = image.extent
        guard !stamp.isEmpty, !canvas.isInfinite, canvas.width > 64, canvas.height > 64,
              let overlay = overlay(stamp, canvas: canvas) else { return image }
        return overlay.composited(over: image).cropped(to: canvas)
    }

    /// The stamp alone, transparent elsewhere, placed on `canvas`.
    static func overlay(_ stamp: CameraFilmStamp, canvas: CGRect) -> CIImage? {
        let short = min(canvas.width, canvas.height)
        let margin = short * 0.045
        let dateSize = short * 0.034
        let textSize = short * 0.023
        let lineGap = short * 0.012
        var lines: [(kind: Int, text: String)] = []      // drawn bottom-up: place, camera, date
        if let place = stamp.placeLine, !place.isEmpty { lines.append((2, place.uppercased())) }
        if let camera = stamp.cameraLine, !camera.isEmpty { lines.append((1, camera.uppercased())) }
        if let date = stamp.date { lines.append((0, CameraFilmStamp.dateText(date))) }
        guard !lines.isEmpty else { return nil }
        let width = Int(min(canvas.width - margin, short * 1.1).rounded(.up))
        let height = Int((lines.reduce(0) { $0 + ($1.kind == 0 ? dateSize : textSize) * 1.3 + lineGap }
            + margin * 0.2).rounded(.up))
        guard width > 0, height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        let color = CGColor(srgbRed: ink.r, green: ink.g, blue: ink.b, alpha: 1)
        context.setFillColor(color)
        var y: CGFloat = 0
        for line in lines {
            let size = line.kind == 0 ? dateSize : textSize
            drawText(line.text, in: context, origin: CGPoint(x: 0, y: y + size * 0.2), size: size, color: color)
            y += size * 1.3 + lineGap
        }
        guard let cg = context.makeImage() else { return nil }
        return CIImage(cgImage: cg)
            .transformed(by: CGAffineTransform(translationX: canvas.minX + margin, y: canvas.minY + margin))
    }

    /// Menlo Regular: a plain, non-bold monospace bundled with iOS and macOS (Bitstream Vera
    /// licence, commercial use permitted), close to the dot-matrix lettering of data backs.
    private static func drawText(_ text: String, in context: CGContext, origin: CGPoint, size: CGFloat, color: CGColor) {
        let font = CTFontCreateWithName("Menlo-Regular" as CFString, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            NSAttributedString.Key(kCTKernAttributeName as String): size * 0.08
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        context.textPosition = origin
        CTLineDraw(line, context)
    }
}

/// STAMPBG1101 (user: saving was slow): the stamp is written into an encoded photo off the shutter
/// path — right before the Photos commit, or right before the deferred look — so the shutter does
/// not wait for a full-resolution re-render and re-encode.
public enum CameraFilmStampEncoder {
    /// Metadata keys carrying the stamp from the shutter to wherever it is drawn.
    public static let dateKey = "stampDate"
    public static let cameraKey = "stampCamera"
    public static let placeKey = "stampPlace"

    /// The stamp as string fields (empty when nothing is stamped). `cameraLine` is filled from the
    /// photo's own EXIF when it is drawn, so only "on" is recorded here.
    public static func fields(date: Date?, camera: Bool, place: String?) -> [String: String] {
        var fields: [String: String] = [:]
        if let date { fields[dateKey] = String(date.timeIntervalSince1970) }
        if camera { fields[cameraKey] = "1" }
        if let place, !place.isEmpty { fields[placeKey] = place }
        return fields
    }

    public static func hasStamp(_ fields: [String: String]) -> Bool {
        fields[dateKey] != nil || fields[cameraKey] != nil || fields[placeKey] != nil
    }

    /// Draws the stamp described by `fields` into `data` (HEIC or JPEG) and re-encodes it at full
    /// quality. Pixels keep their stored orientation, so the HDR gain map, depth and mattes copied
    /// across stay on the same grid. Returns nil when there is nothing to draw or the data is not a
    /// still this can re-encode.
    public static func stamped(_ data: Data, fields: [String: String],
                               context: CIContext = CameraGPUResources.context(.background)) -> Data? {
        guard hasStamp(fields),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String?,
              type == UTType.heic.identifier || type == UTType.jpeg.identifier,
              let stored = CIImage(data: data, options: [.applyOrientationProperty: false]) else { return nil }
        var properties = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        guard let stamp = stamp(fields: fields, properties: properties) else { return nil }
        let orientation = (properties[kCGImagePropertyOrientation] as? UInt32)
            .flatMap(CGImagePropertyOrientation.init(rawValue:)) ?? .up
        let back = CameraFilmStampRenderer.apply(stamp, to: stored.oriented(orientation)).oriented(orientation.inverse)
        let stamped = back.transformed(by: CGAffineTransform(translationX: -back.extent.minX, y: -back.extent.minY))
        let space = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        // REVIEW1130 QK-03: a 10-bit HEIC keeps its depth (same rule as `CameraLightEffectEncoder`); 8-bit stays 8-bit.
        let deep = type == UTType.heic.identifier && ((properties[kCGImagePropertyDepth] as? Int) ?? 8) > 8
        guard let rendered = context.createCGImage(stamped, from: stamped.extent, format: deep ? .RGBA16 : .RGBA8,
                                                   colorSpace: space) else {
            return nil
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type as CFString, 1, nil) else { return nil }
        properties[kCGImageDestinationLossyCompressionQuality] = 1.0
        CGImageDestinationAddImage(destination, rendered, properties as CFDictionary)
        CameraAuxiliaryImageData.copy(from: source, to: destination)   // HDRKEEP1101: same pixel grid
        guard CGImageDestinationFinalize(destination) else { return nil }
        return CameraColorReference.carrying(from: source, into: output as Data)   // COLORREF1118
    }

    /// The stamp `fields` describe for a photo with these properties; nil when there is nothing to draw.
    public static func stamp(fields: [String: String], properties: [CFString: Any]) -> CameraFilmStamp? {
        guard hasStamp(fields) else { return nil }
        let stamp = CameraFilmStamp(
            date: fields[dateKey].flatMap(Double.init).map { Date(timeIntervalSince1970: $0) },
            cameraLine: fields[cameraKey] != nil ? cameraLine(properties) : nil,
            placeLine: fields[placeKey]
        )
        return stamp.isEmpty ? nil : stamp
    }

    /// `iPhone 18 Pro Max  24mm  f1.8  ISO 64  1/120` from the photo's own EXIF.
    public static func cameraLine(_ properties: [CFString: Any]) -> String? {
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        var parts: [String] = []
        if let model = tiff[kCGImagePropertyTIFFModel] as? String { parts.append(model) }
        if let focal = exif[kCGImagePropertyExifFocalLenIn35mmFilm] as? Double, focal > 0 {
            parts.append("\(Int(focal.rounded()))mm")
        }
        if let f = exif[kCGImagePropertyExifFNumber] as? Double, f > 0 { parts.append(String(format: "f%.1f", f)) }
        if let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [Double])?.first { parts.append("ISO \(Int(iso))") }
        if let t = exif[kCGImagePropertyExifExposureTime] as? Double, t > 0 {
            parts.append(t >= 1 ? String(format: "%.1fs", t) : "1/\(Int((1 / t).rounded()))")
        }
        return parts.isEmpty ? nil : parts.joined(separator: "  ")
    }
}

private extension CGImagePropertyOrientation {
    /// The orientation that turns an upright image back into the stored one.
    var inverse: CGImagePropertyOrientation {
        switch self {
        case .right: .left
        case .left: .right
        default: self      // the rest are their own inverse (180° turns and mirrors)
        }
    }
}
