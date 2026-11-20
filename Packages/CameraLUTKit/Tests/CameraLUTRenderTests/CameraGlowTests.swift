import CoreImage
import XCTest
@testable import CameraLUTRender

/// LIGHT2_1120: `CameraGlow` values and drawing.
final class CameraGlowTests: XCTestCase {
    private let canvas = CGRect(x: 0, y: 0, width: 480, height: 320)
    private var lamp: CIImage { LightTest.scene(width: 480, height: 320, dots: [(0.5, 0.5, 20)], background: 0.05) }

    func testDefaultIsInsideRangesAndNormalizedKeepsIt() {
        let d = CameraGlow.default
        XCTAssertEqual(d.normalized, d)
        for (key, value) in ["radius": d.radius, "threshold": d.threshold, "warmth": d.warmth, "intensity": d.intensity] {
            XCTAssertTrue(CameraGlow.ranges[key]!.contains(value), key)
        }
        XCTAssertEqual(d.mode, .diffusion)
    }

    func testNormalizedClampsAndRemovesNaN() {
        let high = CameraGlow(mode: .orton, radius: 1, threshold: 4, warmth: 3, intensity: 9).normalized
        XCTAssertEqual([high.radius, high.threshold, high.warmth, high.intensity], [0.08, 1, 1, 1])
        let low = CameraGlow(radius: 0, threshold: -1, warmth: -1, intensity: -1).normalized
        XCTAssertEqual([low.radius, low.threshold, low.warmth, low.intensity], [0.005, 0, 0, 0])
        XCTAssertEqual(CameraGlow(radius: .nan, threshold: .infinity, warmth: -.infinity, intensity: .nan).normalized, .default)
    }

    func testCodableRoundTripAndEmptyJSONIsDefault() throws {
        let value = CameraGlow(mode: .orton, radius: 0.05, threshold: 0.3, warmth: 0.9, intensity: 0.8)
        XCTAssertEqual(try LightTest.jsonRoundTrip(value), value)
        XCTAssertEqual(try JSONDecoder().decode(CameraGlow.self, from: Data("{}".utf8)), .default)
        XCTAssertEqual(try JSONDecoder().decode(CameraGlow.self, from: Data(#"{"mode":"unknown"}"#.utf8)).mode, .diffusion)
    }

    func testEmptyReturnsInputAndSamePixelsEveryTime() {
        let source = lamp
        let off = CameraGlow(intensity: 0)
        XCTAssertTrue(off.isEmpty)
        XCTAssertEqual(LightTest.meanDifference(off.apply(to: source, canvas: canvas), source, canvas), 0)
        let a = CameraGlow.default.apply(to: source, canvas: canvas), b = CameraGlow.default.apply(to: source, canvas: canvas)
        XCTAssertEqual(LightTest.meanDifference(a, b, canvas), 0)
    }

    func testDiffusionSpreadsOnlyBrightPartsAndKeepsThem() {
        let source = lamp
        let out = CameraGlow(mode: .diffusion, radius: 0.04, threshold: 0.6, warmth: 0, intensity: 1).apply(to: source, canvas: canvas)
        // The lamp is not dimmed; the dark just outside it is lifted; far away it is untouched.
        XCTAssertGreaterThanOrEqual(LightTest.level(out, 240, 160), 0.99)
        XCTAssertGreaterThan(LightTest.level(out, 240 + 30, 160), LightTest.level(source, 240 + 30, 160) + 0.03)
        XCTAssertEqual(LightTest.level(out, 5, 5), LightTest.level(source, 5, 5), accuracy: 0.005)
        // Nothing bright, nothing spread.
        let dark = LightTest.scene(width: 480, height: 320, dots: [], background: 0.3)
        XCTAssertLessThan(LightTest.meanDifference(CameraGlow(threshold: 0.6, intensity: 1).apply(to: dark, canvas: canvas), dark, canvas), 0.002)
    }

    func testOrtonLiftsWholePictureSoftlyAndWarmthIsWarm() {
        let source = lamp
        let plain = CameraGlow(mode: .orton, radius: 0.04, warmth: 0, intensity: 1).apply(to: source, canvas: canvas)
        let warm = CameraGlow(mode: .orton, radius: 0.04, warmth: 1, intensity: 1).apply(to: source, canvas: canvas)
        let q = LightTest.pixels(plain, CGRect(x: 240 + 40, y: 160, width: 1, height: 1))
        XCTAssertEqual(q[0], q[2], accuracy: 0.005)
        let w = LightTest.pixels(warm, CGRect(x: 240 + 40, y: 160, width: 1, height: 1))
        XCTAssertGreaterThan(w[0], w[2] + 0.02)
        // The cap: a flat mid grey does not blow out.
        let grey = LightTest.scene(width: 480, height: 320, dots: [], background: 0.5)
        XCTAssertLessThan(LightTest.level(CameraGlow(mode: .orton, intensity: 1).apply(to: grey, canvas: canvas), 100, 100), 0.9)
    }

    func testHDRAboveOneIsKept() {
        for mode in [CameraGlowMode.orton, .diffusion] {
            let out = CameraGlow(mode: mode, intensity: 1).apply(to: LightTest.hdr(2, canvas), canvas: canvas)
            XCTAssertGreaterThanOrEqual(LightTest.level(out, 240, 160), 2, "\(mode)")
        }
    }

    func testScaleInvariance() {
        let value = CameraGlow(radius: 0.04, intensity: 1)
        let small = value.apply(to: LightTest.scene(width: 540, height: 360, dots: [(0.5, 0.5, 20)], background: 0.05), canvas: CGRect(x: 0, y: 0, width: 540, height: 360))
        let largeIn = LightTest.scene(width: 2160, height: 1440, dots: [(0.5, 0.5, 80)], background: 0.05)
        let large = value.apply(to: largeIn, canvas: largeIn.extent)
        XCTAssertLessThan(LightTest.meanDifference(LightTest.reduced(small, to: 270, 180), LightTest.reduced(large, to: 270, 180), CGRect(x: 0, y: 0, width: 270, height: 180)), 0.01)
    }
}
