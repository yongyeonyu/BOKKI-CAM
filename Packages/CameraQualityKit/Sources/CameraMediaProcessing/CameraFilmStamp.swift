import CoreGraphics
import CoreImage
import CoreText
import Foundation

/// STAMP1101 (user): a film-camera data-back stamp burned into the photo's lower-left corner —
/// date/time in seven-segment digits, then camera/lens and place lines, in the orange of a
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

    /// `'26 11 01  14:32` — the two-digit year with an apostrophe, as film data backs printed it.
    public static func dateText(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return String(format: "'%02d %02d %02d  %02d:%02d", (c.year ?? 0) % 100, c.month ?? 0, c.day ?? 0,
                      c.hour ?? 0, c.minute ?? 0)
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
        let digitHeight = short * 0.034
        let textSize = short * 0.023
        let lineGap = short * 0.012
        var lines: [(kind: Int, text: String)] = []      // drawn bottom-up: place, camera, date
        if let place = stamp.placeLine, !place.isEmpty { lines.append((2, place.uppercased())) }
        if let camera = stamp.cameraLine, !camera.isEmpty { lines.append((1, camera.uppercased())) }
        if let date = stamp.date { lines.append((0, CameraFilmStamp.dateText(date))) }
        guard !lines.isEmpty else { return nil }
        let width = Int(min(canvas.width - margin, short * 1.1).rounded(.up))
        let height = Int((lines.reduce(0) { $0 + ($1.kind == 0 ? digitHeight * 1.25 : textSize * 1.3) + lineGap }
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
            if line.kind == 0 {
                SevenSegment.draw(line.text, in: context, origin: CGPoint(x: 0, y: y), height: digitHeight)
                y += digitHeight * 1.25 + lineGap
            } else {
                drawText(line.text, in: context, origin: CGPoint(x: 0, y: y + textSize * 0.2), size: textSize, color: color)
                y += textSize * 1.3 + lineGap
            }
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

/// Seven-segment digits drawn as paths, slanted like an LCD date back. Supports 0–9, ', :, space.
enum SevenSegment {
    //  a
    // f b
    //  g
    // e c
    //  d
    static let segments: [Character: String] = [
        "0": "abcdef", "1": "bc", "2": "abged", "3": "abgcd", "4": "fgbc", "5": "afgcd",
        "6": "afgedc", "7": "abc", "8": "abcdefg", "9": "abcdfg",
    ]

    static func draw(_ text: String, in context: CGContext, origin: CGPoint, height h: CGFloat) {
        let w = h * 0.52
        let t = h * 0.11             // segment thickness — regular, not bold
        let gap = t * 0.18
        let advance = w + h * 0.22
        let slant = tan(8 * Double.pi / 180)
        var x = origin.x + h * slant
        for ch in text {
            switch ch {
            case " ":
                x += advance * 0.55
            case "'":
                context.fill(skewed(CGRect(x: x + t * 0.2, y: origin.y + h * 0.72, width: t, height: h * 0.28), slant: slant, base: origin.y))
                x += t * 2.2
            case ":":
                for cy in [h * 0.28, h * 0.66] {
                    context.fill(skewed(CGRect(x: x + t * 0.2, y: origin.y + cy, width: t, height: t), slant: slant, base: origin.y))
                }
                x += t * 2.4
            default:
                guard let on = segments[ch] else { x += advance; continue }
                let mid = h / 2
                let rects: [Character: CGRect] = [
                    "a": CGRect(x: x + t * 0.6, y: origin.y + h - t, width: w - t * 1.2, height: t),
                    "g": CGRect(x: x + t * 0.6, y: origin.y + mid - t / 2, width: w - t * 1.2, height: t),
                    "d": CGRect(x: x + t * 0.6, y: origin.y, width: w - t * 1.2, height: t),
                    "f": CGRect(x: x, y: origin.y + mid + gap, width: t, height: mid - t * 0.6 - gap),
                    "b": CGRect(x: x + w - t, y: origin.y + mid + gap, width: t, height: mid - t * 0.6 - gap),
                    "e": CGRect(x: x, y: origin.y + t * 0.6, width: t, height: mid - t * 0.6 - gap),
                    "c": CGRect(x: x + w - t, y: origin.y + t * 0.6, width: t, height: mid - t * 0.6 - gap),
                ]
                for segment in on { if let r = rects[segment] { context.fill(skewed(r, slant: slant, base: origin.y)) } }
                x += advance
            }
        }
    }

    /// The rect as an italic parallelogram (top shifted right), used as a filled path.
    private static func skewed(_ r: CGRect, slant: Double, base: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let dxTop = (r.maxY - base) * slant, dxBottom = (r.minY - base) * slant
        path.move(to: CGPoint(x: r.minX + dxBottom, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX + dxBottom, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX + dxTop, y: r.maxY))
        path.addLine(to: CGPoint(x: r.minX + dxTop, y: r.maxY))
        path.closeSubpath()
        return path
    }
}

private extension CGContext {
    func fill(_ path: CGPath) {
        addPath(path)
        fillPath()
    }
}
