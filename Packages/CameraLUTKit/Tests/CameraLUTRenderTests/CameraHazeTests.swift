import CoreImage
import XCTest
@testable import CameraLUTRender

/// LIGHT2_1120: `CameraHaze` values and drawing.
final class CameraHazeTests: XCTestCase {
    private let canvas = CGRect(x: 0, y: 0, width: 480, height: 320)
    private var dark: CIImage { LightTest.scene(width: 480, height: 320, dots: [(0.3, 0.5, 40)], background: 0.05) }

    func testDefaultIsInsideRangesAndNormalizedKeepsIt() {
        let d = CameraHaze.default
        XCTAssertEqual(d.normalized, d)
        for (key, value) in ["amount": d.amount, "colour": d.colour, "gradient": d.gradient, "softness": d.softness] {
            XCTAssertTrue(CameraHaze.ranges[key]!.contains(value), key)
        }
    }

    func testNormalizedClampsAndRemovesNaN() {
        let high = CameraHaze(amount: 9, colour: 9, gradient: 9, softness: 9).normalized
        XCTAssertEqual([high.amount, high.colour, high.gradient, high.softness], [1, 1, 1, 1])
        let low = CameraHaze(amount: -9, colour: -9, gradient: -9, softness: -9).normalized
        XCTAssertEqual([low.amount, low.colour, low.gradient, low.softness], [0, -1, 0, 0])
        XCTAssertEqual(CameraHaze(amount: .nan, colour: .infinity, gradient: -.infinity, softness: .nan).normalized, .default)
    }

    func testCodableRoundTripAndEmptyJSONIsDefault() throws {
        let value = CameraHaze(amount: 0.8, colour: -0.5, gradient: 1, softness: 0.1)
        XCTAssertEqual(try LightTest.jsonRoundTrip(value), value)
        XCTAssertEqual(try JSONDecoder().decode(CameraHaze.self, from: Data("{}".utf8)), .default)
    }

    func testEmptyReturnsInputAndSamePixelsEveryTime() {
        let source = dark
        XCTAssertTrue(CameraHaze(amount: 0).isEmpty)
        XCTAssertEqual(LightTest.meanDifference(CameraHaze(amount: 0).apply(to: source, canvas: canvas), source, canvas), 0)
        let a = CameraHaze.default.apply(to: source, canvas: canvas), b = CameraHaze.default.apply(to: source, canvas: canvas)
        XCTAssertEqual(LightTest.meanDifference(a, b, canvas), 0)
    }

    func testBlacksRiseAndContrastFalls() {
        let source = dark
        let out = CameraHaze(amount: 1, colour: 0, gradient: 0, softness: 0).apply(to: source, canvas: canvas)
        XCTAssertGreaterThan(LightTest.level(out, 5, 5), 0.3)
        XCTAssertLessThan(LightTest.level(out, 144, 160), LightTest.level(source, 144, 160))
        XCTAssertGreaterThan(LightTest.level(out, 144, 160), 0.5)
    }

    func testGradientIsDenserAtTheTopAndColourFollows() {
        let source = dark
        let out = CameraHaze(amount: 0.6, colour: 0, gradient: 1, softness: 0).apply(to: source, canvas: canvas)
        XCTAssertGreaterThan(LightTest.level(out, 440, 310), LightTest.level(out, 440, 10) + 0.15)
        let blue = LightTest.pixels(CameraHaze(amount: 1, colour: -1, gradient: 0, softness: 0).apply(to: source, canvas: canvas), CGRect(x: 440, y: 10, width: 1, height: 1))
        XCTAssertGreaterThan(blue[2], blue[0] + 0.1)
        let warm = LightTest.pixels(CameraHaze(amount: 1, colour: 1, gradient: 0, softness: 0).apply(to: source, canvas: canvas), CGRect(x: 440, y: 10, width: 1, height: 1))
        XCTAssertGreaterThan(warm[0], warm[2] + 0.1)
    }

    func testMaskWhiteRegionIsNearlyUntouched() {
        let source = dark
        let white = CGRect(x: 0, y: 0, width: 240, height: 320)
        let mask = CIImage(color: .white).cropped(to: white)
        let out = CameraHaze(amount: 1, gradient: 0, softness: 1).apply(to: source, canvas: canvas, keep: mask)
        XCTAssertLessThan(LightTest.meanDifference(out, source, white.insetBy(dx: 2, dy: 2)), 0.003)
        XCTAssertGreaterThan(LightTest.meanDifference(out, source, CGRect(x: 250, y: 0, width: 230, height: 320)), 0.2)
    }

    func testHDRAboveOneIsKept() {
        let out = CameraHaze(amount: 1, gradient: 0).apply(to: LightTest.hdr(2, canvas), canvas: canvas)
        XCTAssertGreaterThan(LightTest.level(out, 240, 160), 1)
    }

    func testScaleInvariance() {
        let value = CameraHaze(amount: 0.7, gradient: 0.6, softness: 0.8)
        let small = value.apply(to: LightTest.scene(width: 540, height: 360, dots: [(0.5, 0.5, 40)], background: 0.1), canvas: CGRect(x: 0, y: 0, width: 540, height: 360))
        let largeIn = LightTest.scene(width: 2160, height: 1440, dots: [(0.5, 0.5, 160)], background: 0.1)
        let large = value.apply(to: largeIn, canvas: largeIn.extent)
        XCTAssertLessThan(LightTest.meanDifference(LightTest.reduced(small, to: 270, 180), LightTest.reduced(large, to: 270, 180), CGRect(x: 0, y: 0, width: 270, height: 180)), 0.01)
    }
}
