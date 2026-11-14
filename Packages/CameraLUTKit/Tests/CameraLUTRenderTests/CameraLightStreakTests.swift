import CoreImage
import XCTest
@testable import CameraLUTRender

/// GLOW1114: trails run one way from lights only, fade along their length, and leave the rest alone.
final class CameraLightStreakTests: XCTestCase {
    private let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
    private let size = 400

    /// Black picture with a white square of `side` centred at (`x`, `y`) and a mid-grey block in the lower left.
    private func scene(x: Int = 200, y: Int = 200, side: Int = 8) -> CIImage {
        let frame = CGRect(x: 0, y: 0, width: size, height: size)
        let lamp = CIImage(color: .white).cropped(to: CGRect(x: x - side / 2, y: y - side / 2, width: side, height: side))
        let grey = CIImage(color: CIColor(red: 0.3, green: 0.3, blue: 0.3)).cropped(to: CGRect(x: 20, y: 20, width: 60, height: 60))
        return lamp.composited(over: grey).composited(over: CIImage(color: .black).cropped(to: frame))
    }

    private func pixel(_ image: CIImage, _ x: Int, _ y: Int) -> [Float] {
        var value = [Float](repeating: 0, count: 4)
        context.render(image, toBitmap: &value, rowBytes: 16, bounds: CGRect(x: x, y: y, width: 1, height: 1),
                       format: .RGBAf, colorSpace: nil)
        return value
    }

    func testTrailRunsOneWayAndFades() {
        let output = CameraLightStreak(angleDegrees: 0, length: 0.4, intensity: 1).apply(to: scene(), canvas: scene().extent)
        let near = pixel(output, 230, 200)[0], far = pixel(output, 330, 200)[0]
        XCTAssertGreaterThan(near, 0.15)
        XCTAssertGreaterThan(near, far * 1.5)
        XCTAssertGreaterThan(far, 0.01)
        XCTAssertLessThan(pixel(output, 150, 200)[0], 0.01, "nothing behind the lamp")
        XCTAssertLessThan(pixel(output, 260, 240)[0], 0.01, "nothing beside the trail")
    }

    func testAngleTurnsTheTrail() {
        let up = CameraLightStreak(angleDegrees: 90, length: 0.4, intensity: 1).apply(to: scene(), canvas: scene().extent)
        XCTAssertGreaterThan(pixel(up, 200, 260)[0], 0.1)
        XCTAssertLessThan(pixel(up, 200, 140)[0], 0.01)
        XCTAssertLessThan(pixel(up, 260, 200)[0], 0.01)
        let diagonal = CameraLightStreak(angleDegrees: 225, length: 0.4, intensity: 1).apply(to: scene(), canvas: scene().extent)
        XCTAssertGreaterThan(pixel(diagonal, 160, 160)[0], 0.1)
        XCTAssertLessThan(pixel(diagonal, 240, 240)[0], 0.01)
    }

    func testMidTonesMakeNoTrailAndAreKept() {
        let source = scene()
        let output = CameraLightStreak(angleDegrees: 0, length: 0.5, intensity: 1).apply(to: source, canvas: source.extent)
        XCTAssertEqual(pixel(output, 50, 50)[0], 0.3, accuracy: 0.01)
        XCTAssertLessThan(pixel(output, 120, 50)[0], 0.01, "a grey block is not a light")
    }

    func testLongerAndStrongerReachFurther() {
        let source = scene()
        func level(_ length: Double, _ intensity: Double) -> Float {
            pixel(CameraLightStreak(angleDegrees: 0, length: length, intensity: intensity).apply(to: source, canvas: source.extent), 300, 200)[0]
        }
        XCTAssertGreaterThan(level(0.6, 0.6), level(0.2, 0.6) * 2)
        XCTAssertGreaterThan(level(0.4, 1.0), level(0.4, 0.3) * 1.5)
    }

    func testTrailStaysContinuousOverALongRun() {
        // Passes of four samples must not leave gaps: the level only falls along the trail.
        let source = scene(x: 30)
        let output = CameraLightStreak(angleDegrees: 0, length: 0.9, intensity: 1).apply(to: source, canvas: source.extent)
        var previous = pixel(output, 45, 200)[0]
        for x in stride(from: 50, through: 390, by: 5) {
            let value = pixel(output, x, 200)[0]
            XCTAssertLessThanOrEqual(value, previous + 0.004, "x \(x)")
            XCTAssertGreaterThan(value, 0.005, "gap at x \(x)")
            previous = value
        }
    }

    func testOffValuesAndOffsetCanvasAndSizeIndependence() {
        let source = scene()
        XCTAssertTrue(CameraLightStreak(angleDegrees: 30, length: 0, intensity: 1).isEmpty)
        XCTAssertTrue(CameraLightStreak(angleDegrees: 30, length: 0.5, intensity: 0).isEmpty)
        let untouched = CameraLightStreak(angleDegrees: 30, length: 0.5, intensity: 0).apply(to: source, canvas: source.extent)
        XCTAssertEqual(pixel(untouched, 230, 200)[0], 0)
        // The same picture moved: the trail moves with it.
        let moved = source.transformed(by: CGAffineTransform(translationX: 1000, y: -300))
        let output = CameraLightStreak(angleDegrees: 0, length: 0.4, intensity: 1).apply(to: moved, canvas: moved.extent)
        XCTAssertEqual(output.extent, moved.extent)
        let plain = CameraLightStreak(angleDegrees: 0, length: 0.4, intensity: 1).apply(to: source, canvas: source.extent)
        XCTAssertEqual(pixel(output, 1260, -100)[0], pixel(plain, 260, 200)[0], accuracy: 0.01)
        // Four times the pixels (above the working size): the trail sits at the same place in the picture.
        let large = source.transformed(by: CGAffineTransform(scaleX: 4, y: 4))
        let big = CameraLightStreak(angleDegrees: 0, length: 0.4, intensity: 1).apply(to: large, canvas: large.extent)
        XCTAssertEqual(pixel(big, 1040, 800)[0], pixel(plain, 260, 200)[0], accuracy: 0.08)
        XCTAssertLessThan(pixel(big, 600, 800)[0], 0.01)
    }

    func testNormalizedBringsValuesIntoRange() {
        let value = CameraLightStreak(angleDegrees: -90, length: 9, intensity: -.infinity).normalized
        XCTAssertEqual(value, CameraLightStreak(angleDegrees: 270, length: CameraLightStreak.maximumLength, intensity: 0))
        XCTAssertEqual(CameraLightStreak(angleDegrees: 725, length: 0.3, intensity: 0.5).normalized.angleDegrees, 5)
    }

    func testPassesCoverTheLengthOnce() {
        XCTAssertTrue(CameraLightStreak.passes(lengthPixels: 0.5).isEmpty)
        let passes = CameraLightStreak.passes(lengthPixels: 600)
        XCTAssertEqual(passes.map(\.spacing), [1, 4, 16, 64, 256])
        // Weight of the sample one full length away is the end level.
        XCTAssertEqual(pow(passes[0].attenuation, 600), CameraLightStreak.endLevel, accuracy: 1e-9)
        XCTAssertEqual(passes[2].attenuation, pow(passes[0].attenuation, 16), accuracy: 1e-12)
    }
}
