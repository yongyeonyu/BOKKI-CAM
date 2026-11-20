import CoreImage
import XCTest

/// LIGHT1120: helpers shared by the tests of the four light effects.
enum LightTest {
    static let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

    /// A dark picture (size in pixels) with white discs; `dots` are in 0…1, origin top left, radius in pixels.
    static func scene(width: Int, height: Int, dots: [(x: Double, y: Double, radius: Double)], background: Double = 0.02) -> CIImage {
        var image = CIImage(color: CIColor(red: background, green: background, blue: background))
            .cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
        for dot in dots {
            let disc = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: dot.x * Double(width), y: (1 - dot.y) * Double(height)),
                "inputRadius0": dot.radius, "inputRadius1": dot.radius + 1,
                "inputColor0": CIColor.white, "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0)])!.outputImage!
            image = disc.cropped(to: image.extent).composited(over: image)
        }
        return image
    }

    /// A flat picture brighter than 1 (HDR), made by scaling a white one.
    static func hdr(_ level: Double, _ rect: CGRect) -> CIImage {
        CIImage(color: .white).cropped(to: rect).applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: level, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: level, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: level, w: 0)])
    }

    static func pixels(_ image: CIImage, _ rect: CGRect) -> [Float] {
        var data = [Float](repeating: 0, count: Int(rect.width * rect.height) * 4)
        context.render(image, toBitmap: &data, rowBytes: Int(rect.width) * 16, bounds: rect, format: .RGBAf, colorSpace: nil)
        return data
    }

    /// Red channel at a pixel of the picture; y counts from the bottom, as Core Image does.
    static func level(_ image: CIImage, _ x: Int, _ y: Int) -> Float {
        pixels(image, CGRect(x: x, y: y, width: 1, height: 1))[0]
    }

    static func maxLevel(_ image: CIImage, _ rect: CGRect) -> Float {
        let data = pixels(image, rect)
        return stride(from: 0, to: data.count, by: 4).map { max(data[$0], data[$0 + 1], data[$0 + 2]) }.max() ?? 0
    }

    /// Mean absolute difference of the three colour channels over `rect`.
    static func meanDifference(_ a: CIImage, _ b: CIImage, _ rect: CGRect) -> Double {
        let p = pixels(a, rect), q = pixels(b, rect)
        var total = 0.0
        for i in stride(from: 0, to: p.count, by: 4) {
            total += Double(abs(p[i] - q[i]) + abs(p[i + 1] - q[i + 1]) + abs(p[i + 2] - q[i + 2])) / 3
        }
        return total / Double(p.count / 4)
    }

    /// The picture reduced to `width` x `height` for comparing renders made at different sizes.
    static func reduced(_ image: CIImage, to width: Int, _ height: Int) -> CIImage {
        let e = image.extent
        return image.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
            .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: Double(height) / Double(e.height),
                                                                    kCIInputAspectRatioKey: (Double(width) / Double(e.width)) / (Double(height) / Double(e.height))])
            .cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
    }

    static func jsonRoundTrip<T: Codable & Equatable>(_ value: T) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
    }
}
