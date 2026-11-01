import CoreGraphics
import CoreImage
import CoreText
import Foundation

/// STAMP1101 (user): a film-camera data-back stamp burned into the photo's lower-left corner —
/// the date, then camera/lens and place lines, in the orange of a
/// date-back LED. Composited before the colour look, the way the LED exposed the film before it
/// was developed, so each look tints the stamp in its own colours. Each line is optional.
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
    /// LED orange (sRGB) and the hotter core of the digits.
    static let ink = (r: 1.0, g: 0.47, b: 0.12)

    /// Burns `stamp` into `image`; returns the image unchanged when the stamp is empty.
    public static func apply(_ stamp: CameraFilmStamp, to image: CIImage) -> CIImage {
        let canvas = image.extent
        guard !stamp.isEmpty, !canvas.isInfinite, canvas.width > 64, canvas.height > 64,
              let overlay = overlay(stamp, canvas: canvas) else { return image }
        let short = Double(min(canvas.width, canvas.height))
        // A soft halo first (the LED light spreading in the emulsion), then the sharp digits.
        let glow = overlay.clampedToExtent()
            .applyingGaussianBlur(sigma: short * 0.004)
            .cropped(to: canvas)
            .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.55)])
        // The LED adds light: a little of the digits is added on top so they read on bright scenes.
        let boost = overlay.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0.35, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0.35, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0.35, w: 0)
        ])
        return boost.applyingFilter("CILinearDodgeBlendMode", parameters: [kCIInputBackgroundImageKey: overlay
            .applyingFilter("CIScreenBlendMode", parameters: [
                kCIInputBackgroundImageKey: glow.applyingFilter("CIScreenBlendMode", parameters: [
                    kCIInputBackgroundImageKey: image
                ])
            ])])
            .cropped(to: canvas)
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
