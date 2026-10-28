import CoreImage
import XCTest
@testable import CameraMediaProcessing

// REVTOP1027: the CIKL `portraitBackgroundWeight` kernel returned
// `vec4(image.rgb * mask.r, 1.0)`. Its built-in replacement measured 0/255
// against the CIKL kernel (opaque and premultiplied-alpha inputs, linear and
// sRGB contexts); this test keeps that pinned to a CPU reference.
final class PortraitBackgroundWeightTests: XCTestCase {
    func testWeightedBackgroundMultipliesPremultipliedRGBByMaskWithOpaqueAlpha() {
        let context = CIContext(options: [
            .workingColorSpace: NSNull(),
            .outputColorSpace: NSNull(),
            .cacheIntermediates: false
        ])
        let extent = CGRect(x: 0, y: 0, width: 64, height: 64)
        for premultipliedAlpha in [false, true] {
            let image = fixture(seed: 6, premultipliedAlpha: premultipliedAlpha, grey: false)
            let mask = fixture(seed: 7, premultipliedAlpha: false, grey: true)
            let output = PortraitEffectsRenderer.weightedBackground(image: image, samplingMask: mask)
            XCTAssertEqual(output.extent, extent)
            let pixels = render(image, extent, context), maskPixels = render(mask, extent, context)
            var expected = pixels
            for i in stride(from: 0, to: expected.count, by: 4) {
                for c in 0..<3 { expected[i + c] = pixels[i + c] * maskPixels[i] }
                expected[i + 3] = 1
            }
            let actual = render(output, extent, context)
            let difference = zip(actual, expected).map { abs($0 - $1) }.max() ?? .infinity
            XCTAssertLessThanOrEqual(difference, 1 / 255, "premultipliedAlpha \(premultipliedAlpha)")
        }
    }

    /// PRVBLR1028: the preview's built-in normalization matches the Metal kernel's math
    /// (`weighted / coverage`, original where coverage is zero) at any image origin.
    func testBuiltInNormalizationDividesByCoverageAndKeepsOriginalWithoutCoverage() {
        let context = CIContext(options: [
            .workingColorSpace: NSNull(),
            .outputColorSpace: NSNull(),
            .cacheIntermediates: false
        ])
        for origin in [CGPoint.zero, CGPoint(x: 37, y: -20)] {
            let move = CGAffineTransform(translationX: origin.x, y: origin.y)
            let extent = CGRect(origin: origin, size: CGSize(width: 64, height: 64))
            let original = fixture(seed: 3, premultipliedAlpha: false, grey: false).transformed(by: move)
            let rawCoverage = fixture(seed: 4, premultipliedAlpha: false, grey: true)
            // Left quarter has no coverage at all.
            let coverage = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 16, height: 64))
                .composited(over: rawCoverage.applyingFilter("CIColorMatrix", parameters: [
                    "inputBiasVector": CIVector(x: 0.05, y: 0.05, z: 0.05, w: 0)
                ]).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 64)))
                .transformed(by: move)
            let weighted = PortraitEffectsRenderer.weightedBackground(image: original, samplingMask: coverage)
            let output = PortraitEffectsRenderer.builtInBackgroundNormalize(
                weighted: weighted, coverage: coverage, original: original)
            XCTAssertEqual(output.extent, extent)
            let w = render(weighted, extent, context), c = render(coverage, extent, context)
            let o = render(original, extent, context), actual = render(output, extent, context)
            var worst: Float = 0
            for i in stride(from: 0, to: actual.count, by: 4) {
                for k in 0..<3 {
                    let expected = c[i] > 0.0001 ? w[i + k] / c[i] : o[i + k]
                    worst = max(worst, abs(actual[i + k] - expected))
                }
            }
            XCTAssertLessThanOrEqual(worst, 2 / 255, "origin \(origin)")
        }
    }

    private func fixture(seed: UInt32, premultipliedAlpha: Bool, grey: Bool) -> CIImage {
        let size = 64
        var state = seed
        var values = [Float](repeating: 0, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                var pixel = [Float](repeating: 0, count: 4)
                for c in 0..<4 {
                    state = state &* 1664525 &+ 1013904223
                    let noise = Float(state >> 8) / Float(1 << 24)
                    pixel[c] = 0.6 * Float(x + 2 * y + c * 7) / Float(3 * size + 21) + 0.4 * noise
                }
                if grey { pixel[1] = pixel[0]; pixel[2] = pixel[0] }
                let alpha: Float = premultipliedAlpha ? max(0.2, pixel[3]) : 1
                for c in 0..<3 { values[(y * size + x) * 4 + c] = pixel[c] * alpha }
                values[(y * size + x) * 4 + 3] = alpha
            }
        }
        return CIImage(
            bitmapData: values.withUnsafeBytes { Data($0) },
            bytesPerRow: size * 16,
            size: CGSize(width: size, height: size),
            format: .RGBAf,
            colorSpace: nil
        )
    }

    private func render(_ image: CIImage, _ rect: CGRect, _ context: CIContext) -> [Float] {
        var output = [Float](repeating: 0, count: Int(rect.width * rect.height) * 4)
        output.withUnsafeMutableBytes { buffer in
            context.render(image, toBitmap: buffer.baseAddress!, rowBytes: Int(rect.width) * 16,
                           bounds: rect, format: .RGBAf, colorSpace: nil)
        }
        return output
    }
}
