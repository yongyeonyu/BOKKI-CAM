import CoreImage
import XCTest
@testable import CameraLUTRender

/// LIGHT1120: `CameraLightLeak` values, reproducibility and drawing.
final class CameraLightLeakTests: XCTestCase {
    private let canvas = CGRect(x: 0, y: 0, width: 480, height: 320)
    private var picture: CIImage { LightTest.scene(width: 480, height: 320, dots: [], background: 0.1) }

    func testDefaultIsInsideRangesAndNormalizedKeepsIt() {
        let d = CameraLightLeak.default
        XCTAssertEqual(d.normalized, d)
        for (key, value) in ["edge": d.edge, "size": d.size, "hue": d.hue, "intensity": d.intensity] {
            XCTAssertTrue(CameraLightLeak.ranges[key]!.contains(value), key)
        }
        XCTAssertTrue(d.isPhotoOnly)
    }

    func testNormalizedClampsAndRemovesNaN() {
        let high = CameraLightLeak(edge: 5, size: 9, hue: 4, intensity: 3, seed: 7).normalized
        XCTAssertEqual([high.edge, high.size, high.hue, high.intensity], [1, 1.2, 1, 1])
        let low = CameraLightLeak(edge: -2, size: -1, hue: -9, intensity: -1, seed: 7).normalized
        XCTAssertEqual([low.edge, low.size, low.hue, low.intensity], [0, 0.1, -1, 0])
        let bad = CameraLightLeak(edge: .nan, size: .infinity, hue: -.infinity, intensity: .nan, seed: 3).normalized
        XCTAssertEqual(bad, CameraLightLeak(seed: 3))
    }

    func testCodableRoundTripAndEmptyJSONIsDefault() throws {
        let value = CameraLightLeak(edge: 0.2, size: 0.9, hue: -0.4, intensity: 0.7, seed: 42)
        XCTAssertEqual(try LightTest.jsonRoundTrip(value), value)
        XCTAssertEqual(try JSONDecoder().decode(CameraLightLeak.self, from: Data("{}".utf8)), .default)
        XCTAssertEqual(try JSONDecoder().decode(CameraLightLeak.self, from: Data(#"{"seed":9}"#.utf8)).seed, 9)
    }

    func testEmptyReturnsInput() {
        let source = picture
        let off = CameraLightLeak(intensity: 0)
        XCTAssertTrue(off.isEmpty)
        XCTAssertEqual(LightTest.meanDifference(off.apply(to: source, canvas: canvas), source, canvas), 0)
    }

    func testSameSeedSamePixelsAndDifferentSeedDiffers() {
        let a = CameraLightLeak(seed: 5).apply(to: picture, canvas: canvas)
        let b = CameraLightLeak(seed: 5).apply(to: picture, canvas: canvas)
        let c = CameraLightLeak(seed: 6).apply(to: picture, canvas: canvas)
        XCTAssertEqual(LightTest.meanDifference(a, b, canvas), 0)
        XCTAssertGreaterThan(LightTest.meanDifference(a, c, canvas), 0.002)
    }

    func testBlobsAreDeterministicTwoToFour() {
        for seed in 0..<20 {
            let blobs = CameraLightLeak(seed: seed).blobs(aspect: 1.5)
            XCTAssertTrue((2...4).contains(blobs.count), "seed \(seed)")
            XCTAssertEqual(blobs, CameraLightLeak(seed: seed).blobs(aspect: 1.5))
        }
    }

    func testLightEntersAtTheEdgeAndFadesInward() {
        // edge 0.5 on a 3:2 picture is the middle of the bottom side.
        let value = CameraLightLeak(edge: 0.5, size: 0.5, hue: 0, intensity: 1, seed: 1)
        let out = value.apply(to: picture, canvas: canvas)
        let bottom = LightTest.maxLevel(out, CGRect(x: 100, y: 0, width: 280, height: 20))
        let top = LightTest.maxLevel(out, CGRect(x: 0, y: 300, width: 480, height: 20))
        XCTAssertGreaterThan(bottom, 0.5)
        XCTAssertGreaterThan(bottom, top + 0.2)
        // Warm: red above blue in the lit area.
        let p = LightTest.pixels(out, CGRect(x: 240, y: 10, width: 1, height: 1))
        XCTAssertGreaterThan(p[0], p[2])
    }

    func testHDRAboveOneIsKept() {
        let hdr = LightTest.hdr(2, canvas)
        let out = CameraLightLeak(intensity: 1).apply(to: hdr, canvas: canvas)
        XCTAssertGreaterThanOrEqual(LightTest.level(out, 240, 160), 2)
    }

    func testScaleInvariance() {
        let small = CameraLightLeak.default.apply(to: LightTest.scene(width: 540, height: 360, dots: [], background: 0.1), canvas: CGRect(x: 0, y: 0, width: 540, height: 360))
        let largeIn = LightTest.scene(width: 2160, height: 1440, dots: [], background: 0.1)
        let large = CameraLightLeak.default.apply(to: largeIn, canvas: largeIn.extent)
        let a = LightTest.reduced(small, to: 270, 180), b = LightTest.reduced(large, to: 270, 180)
        XCTAssertLessThan(LightTest.meanDifference(a, b, CGRect(x: 0, y: 0, width: 270, height: 180)), 0.01)
    }
}
