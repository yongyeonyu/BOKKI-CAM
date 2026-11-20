import CoreGraphics
import CoreImage
import Foundation

/// LIGHT2_1120: pieces shared by the second batch of light and film effects (`CameraPrism`, `CameraFilmDamage`,
/// `CameraDateStamp`, `CameraGlow`, `CameraHaze`, `CameraGlitter`). Same rules as `CameraLightSupport`: photos only
/// (`isPhotoOnly`), formulas only, nothing clipped above 1, the same values and seed draw the same picture.
enum CameraLightHold {
    /// `value` held to `range`; NaN or infinite becomes `fallback`.
    static func clamp(_ value: Double, _ range: ClosedRange<Double>, fallback: Double) -> Double {
        value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : fallback
    }
}

/// Drawing with Core Graphics into an 8-bit bitmap that Core Image reads back without colour management, so the
/// numbers drawn are the numbers laid on the picture.
enum CameraLightBitmap {
    static let rgb = CGColorSpaceCreateDeviceRGB()

    /// A colour in the bitmap's own (device) space, so the numbers are not converted on the way in.
    static func color(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor {
        CGColor(colorSpace: rgb, components: [CGFloat(r), CGFloat(g), CGFloat(b), CGFloat(a)]) ?? CGColor(red: r, green: g, blue: b, alpha: a)
    }

    /// A bitmap of `width` x `height` pixels, black, drawn by `draw` (origin bottom left, as Core Image), with its
    /// corner at `origin`. Nil when the size is not usable.
    static func layer(width: Int, height: Int, origin: CGPoint = .zero, draw: (CGContext) -> Void) -> CIImage? {
        guard width >= 1, height >= 1, width <= 16384, height <= 16384,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: rgb,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setShouldAntialias(true)
        context.setAllowsAntialiasing(true)
        context.interpolationQuality = .high
        context.setFillColor(color(0, 0, 0))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        draw(context)
        guard let image = context.makeImage() else { return nil }
        return CIImage(cgImage: image, options: [.colorSpace: NSNull()])
            .transformed(by: CGAffineTransform(translationX: origin.x, y: origin.y))
    }

    private static let readContext = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

    /// The pixels of `image` over `rect` as RGBA floats, row 0 = top row of the rect.
    static func read(_ image: CIImage, _ rect: CGRect) -> [Float] {
        var data = [Float](repeating: 0, count: Int(rect.width) * Int(rect.height) * 4)
        readContext.render(image, toBitmap: &data, rowBytes: Int(rect.width) * 16, bounds: rect, format: .RGBAf, colorSpace: nil)
        return data
    }
}

extension CameraLightKernels {
    /// base + light x gain x (room left below 1): lays light on like screen and adds nothing to values already
    /// above 1, so HDR highlights of the base are never lowered or clipped.
    static let screenLay = try? CIColorKernel(source: """
    kernel vec4 bokkiLightScreen(__sample s, __sample t, float gain) {
      vec3 light = max(t.rgb, 0.0) * gain;
      vec3 room = 1.0 - clamp(s.rgb, 0.0, 1.0);
      return vec4(s.rgb + light * room, s.a);
    }
    """)
}
