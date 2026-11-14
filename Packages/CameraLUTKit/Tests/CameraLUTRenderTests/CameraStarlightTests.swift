import CoreImage
import XCTest
@testable import CameraLUTRender

/// STAR1114: rays leave point lights evenly in every ray direction; large bright areas stay calm.
final class CameraStarlightTests: XCTestCase {
    private let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

    private func scene(lamp: CGRect) -> CIImage {
        CIImage(color: .white).cropped(to: lamp)
            .composited(over: CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 400, height: 400)))
    }

    private func level(_ image: CIImage, _ x: Int, _ y: Int) -> Float {
        var value = [Float](repeating: 0, count: 4)
        context.render(image, toBitmap: &value, rowBytes: 16, bounds: CGRect(x: x, y: y, width: 1, height: 1),
                       format: .RGBAf, colorSpace: nil)
        return value[0]
    }

    func testFourRaysAlongTheAxesAndNothingBetween() {
        let source = scene(lamp: CGRect(x: 196, y: 196, width: 8, height: 8))
        let output = CameraStarlight(points: 4, angleDegrees: 0, length: 0.3, intensity: 1).apply(to: source, canvas: source.extent)
        for (x, y) in [(240, 200), (160, 200), (200, 240), (200, 160)] {
            XCTAssertGreaterThan(level(output, x, y), 0.08, "ray at \(x),\(y)")
        }
        for (x, y) in [(230, 230), (170, 230), (230, 170), (170, 170)] {
            XCTAssertLessThan(level(output, x, y), 0.01, "between rays at \(x),\(y)")
        }
        XCTAssertGreaterThan(level(output, 225, 200), level(output, 270, 200) * 1.5, "rays fade")
    }

    func testAngleTurnsTheStarAndSixHasSixRays() {
        let source = scene(lamp: CGRect(x: 196, y: 196, width: 8, height: 8))
        let turned = CameraStarlight(points: 4, angleDegrees: 45, length: 0.3, intensity: 1).apply(to: source, canvas: source.extent)
        XCTAssertGreaterThan(level(turned, 230, 230), 0.08)
        XCTAssertLessThan(level(turned, 245, 200), 0.01)
        let six = CameraStarlight(points: 6, angleDegrees: 0, length: 0.3, intensity: 1).apply(to: source, canvas: source.extent)
        for degrees in stride(from: 0.0, to: 360, by: 60) {
            let x = 200 + Int((40 * cos(degrees * .pi / 180)).rounded()), y = 200 + Int((40 * sin(degrees * .pi / 180)).rounded())
            XCTAssertGreaterThan(level(six, x, y), 0.06, "ray at \(degrees)")
        }
        XCTAssertLessThan(level(six, 200, 240), 0.01, "no ray straight up with six")
    }

    func testLargeBrightAreaDoesNotFloodThePicture() {
        // A lit sign 150 wide: far from its corners, beside its long edge, almost nothing is added.
        let source = scene(lamp: CGRect(x: 125, y: 170, width: 150, height: 60))
        let output = CameraStarlight(points: 4, angleDegrees: 0, length: 0.3, intensity: 1).apply(to: source, canvas: source.extent)
        let lamp = scene(lamp: CGRect(x: 196, y: 196, width: 8, height: 8))
        let star = CameraStarlight(points: 4, angleDegrees: 0, length: 0.3, intensity: 1).apply(to: lamp, canvas: lamp.extent)
        // Per pixel of its width, the sign throws far less upward than the lamp does.
        XCTAssertLessThan(level(output, 200, 270) / 150, level(star, 200, 240) / 8 * 0.5)
    }

    func testNormalizedAndOff() {
        let value = CameraStarlight(points: 5, angleDegrees: 100, length: 3, intensity: 2).normalized
        XCTAssertEqual(value, CameraStarlight(points: 4, angleDegrees: 10, length: CameraStarlight.maximumLength, intensity: 1))
        XCTAssertEqual(CameraStarlight(points: 7, angleDegrees: -10, length: 0.1, intensity: 0.5).normalized.points, 6)
        XCTAssertEqual(CameraStarlight(points: 6, angleDegrees: -10, length: 0.1, intensity: 0.5).normalized.angleDegrees, 50)
        XCTAssertTrue(CameraStarlight(points: 4, angleDegrees: 0, length: 0.2, intensity: 0).isEmpty)
        let source = scene(lamp: CGRect(x: 196, y: 196, width: 8, height: 8))
        let off = CameraStarlight(points: 4, angleDegrees: 0, length: 0, intensity: 1).apply(to: source, canvas: source.extent)
        XCTAssertEqual(level(off, 240, 200), 0)
    }

    /// LIGHTTUNE1114: a ceiling light (a disc 40 % of the short side) throws no rays, and its Glow trail fades.
    func testALargeLightThrowsNoRaysAndItsGlowFades() throws {
        let canvas = CGRect(x: 0, y: 0, width: 800, height: 600)
        let disc = CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(x: 300, y: 300), "inputRadius0": 119.0, "inputRadius1": 121.0,
            "inputColor0": CIColor.white, "inputColor1": CIColor(red: 0.1, green: 0.1, blue: 0.1)])!.outputImage!.cropped(to: canvas)
        let context = CIContext(options: [.workingColorSpace: NSNull()])
        func level(_ image: CIImage, _ x: Double, _ y: Double) -> Double {
            var pixel = [Float](repeating: 0, count: 4)
            context.render(image, toBitmap: &pixel, rowBytes: 16, bounds: CGRect(x: x, y: y, width: 1, height: 1),
                           format: .RGBAf, colorSpace: nil)
            return Double(pixel[0])
        }
        let star = CameraStarlight.default.apply(to: disc, canvas: canvas)
        XCTAssertEqual(level(star, 300 + 100, 300 + 100), level(disc, 300 + 100, 300 + 100), accuracy: 0.03, "no ray off the rim")
        let glow = CameraLightStreak.default.apply(to: disc, canvas: canvas)
        let near = level(glow, 300 + 140, 300), far = level(glow, 300 + 420, 300)
        XCTAssertGreaterThan(near, 0.3, "the trail starts at the light")
        XCTAssertLessThan(far, near * 0.5, "and fades instead of running on as a white bar")
    }
}
