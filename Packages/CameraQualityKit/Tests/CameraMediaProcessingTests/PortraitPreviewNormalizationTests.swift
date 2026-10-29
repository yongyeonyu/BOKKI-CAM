import CameraMediaProcessing
import CameraQualityRender
import CoreImage
import XCTest

/// PRVBLR1028B: the preview's built-in normalization must blur the whole background, with no
/// corner or edge region left at the original pixels and no offset against the Metal path.
final class PortraitPreviewNormalizationTests: XCTestCase {
    private let extent = CGRect(x: 0, y: 0, width: 768, height: 1024)

    private func checkerboard() -> CIImage {
        CIImage(color: .black).cropped(to: extent).applyingFilter("CICheckerboardGenerator", parameters: [
            "inputCenter": CIVector(x: 0, y: 0), "inputColor0": CIColor.black, "inputColor1": CIColor.white,
            "inputWidth": 4, "inputSharpness": 1
        ]).cropped(to: extent)
    }

    private func subjectCircle() -> CIImage {
        CIImage(color: .black).cropped(to: extent).applyingFilter("CIRadialGradient", parameters: [
            "inputCenter": CIVector(x: 384, y: 512), "inputRadius0": 150, "inputRadius1": 151,
            "inputColor0": CIColor.black, "inputColor1": CIColor.white
        ]).cropped(to: extent)   // black inside the subject, white background
    }

    private func pixel(_ image: CIImage, x: Int, y: Int) -> [Float] {
        var out = [Float](repeating: 0, count: 4)
        let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        context.render(image, toBitmap: &out, rowBytes: 16, bounds: CGRect(x: x, y: y, width: 1, height: 1),
                       format: .RGBAf, colorSpace: nil)
        return out
    }

    func testPRVBLR1028BBuiltInNormalizationBlursEveryBackgroundRegion() {
        let image = checkerboard()
        let mask = subjectCircle()
        let result = PortraitEffectsRenderer.render(image: image, backgroundMask: mask, apertureFNumber: 1.4,
            lighting: .natural, lightingIntensity: 1, builtInNormalization: true)
        XCTAssertTrue(result.backgroundBlurApplied)
        XCTAssertEqual(result.image.extent, extent)
        // Far background: a blurred 4 px checkerboard is mid grey everywhere; the corners sit within
        // 0.1 of it because the clamp replicates the corner pixel into the outside quadrant.
        for (x, y) in [(8, 8), (760, 8), (8, 1016), (760, 1016), (384, 40), (40, 512), (700, 900)] {
            let value = pixel(result.image, x: x, y: y)
            XCTAssertEqual(Double(value[0]), 0.5, accuracy: 0.1, "background (\(x),\(y)) stayed sharp: \(value)")
        }
        // Subject centre keeps the original checkerboard (sharp: black or white).
        let centre = pixel(result.image, x: 384, y: 512)[0]
        XCTAssertTrue(centre < 0.1 || centre > 0.9, "subject blurred: \(centre)")
        // Same math as the Metal kernel where it is available (the render fails there otherwise).
        let metal = PortraitEffectsRenderer.render(image: image, backgroundMask: mask, apertureFNumber: 1.4,
            lighting: .natural, lightingIntensity: 1, builtInNormalization: false)
        if metal.backgroundBlurApplied {
            for (x, y) in [(8, 8), (760, 1016), (384, 40), (300, 512)] {
                XCTAssertEqual(Double(pixel(metal.image, x: x, y: y)[0]), Double(pixel(result.image, x: x, y: y)[0]), accuracy: 0.05, "(\(x),\(y))")
            }
        }
    }
}
