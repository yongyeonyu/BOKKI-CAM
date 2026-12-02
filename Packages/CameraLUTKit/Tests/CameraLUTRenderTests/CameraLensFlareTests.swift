import CoreImage
import XCTest
@testable import CameraLUTRender

/// LIGHT1120: `CameraLensFlare`.
final class CameraLensFlareTests: XCTestCase {
    private let canvas = CGRect(x: 0, y: 0, width: 480, height: 320)

    func testDefaultIsInsideRangesAndNormalizedKeepsIt() {
        let d = CameraLensFlare.default
        XCTAssertEqual(d.normalized, d)
        XCTAssertNil(d.center)
        XCTAssertTrue(CameraLensFlare.ranges["ghosts"]!.contains(Double(d.ghosts)))
        for (key, value) in ["spread": d.spread, "shape": d.shape, "halo": d.halo, "tint": d.tint, "intensity": d.intensity] {
            XCTAssertTrue(CameraLensFlare.ranges[key]!.contains(value), key)
        }
        XCTAssertTrue(d.isPhotoOnly)
    }

    func testNormalizedClampsAndRemovesNaN() {
        let high = CameraLensFlare(center: CGPoint(x: 2, y: 2), ghosts: 40, spread: 9, shape: 3, halo: 2, tint: 5, intensity: 7).normalized
        XCTAssertEqual(high, CameraLensFlare(center: CGPoint(x: 1, y: 1), ghosts: 8, spread: 1.5, shape: 1, halo: 1, tint: 1, intensity: 1))
        let low = CameraLensFlare(ghosts: -3, spread: -1, shape: -1, halo: -1, tint: -5, intensity: -1).normalized
        XCTAssertEqual(low, CameraLensFlare(ghosts: 0, spread: 0, shape: 0, halo: 0, tint: -1, intensity: 0))
        let bad = CameraLensFlare(center: CGPoint(x: Double.infinity, y: 0), spread: .nan, shape: .nan, halo: .infinity, tint: .nan, intensity: .nan).normalized
        XCTAssertEqual(bad, CameraLensFlare.default)
    }

    func testCodableRoundTripAndEmptyJSONIsDefault() throws {
        let value = CameraLensFlare(center: CGPoint(x: 0.7, y: 0.2), ghosts: 6, spread: 0.8, shape: 1, halo: 0.2, tint: -0.5, intensity: 0.9)
        XCTAssertEqual(try LightTest.jsonRoundTrip(value), value)
        XCTAssertEqual(try JSONDecoder().decode(CameraLensFlare.self, from: Data("{}".utf8)), .default)
    }

    func testEmptyReturnsInput() {
        let source = LightTest.scene(width: 480, height: 320, dots: [(0.3, 0.3, 6)])
        for off in [CameraLensFlare(intensity: 0), CameraLensFlare(ghosts: 0, halo: 0)] {
            XCTAssertTrue(off.isEmpty)
            XCTAssertEqual(LightTest.meanDifference(off.apply(to: source, canvas: canvas), source, canvas), 0)
        }
    }

    func testGhostsLineUpAcrossTheMiddle() {
        // Light at 25 % across, 50 % down: ghosts lie on the horizontal line to the right of it.
        let source = LightTest.scene(width: 480, height: 320, dots: [(0.25, 0.5, 6)])
        let out = CameraLensFlare(center: nil, ghosts: 3, spread: 1, shape: 0, halo: 0, tint: 0, intensity: 1).apply(to: source, canvas: canvas)
        // ghost 1 at q = 1/4: x = 120 + (240-120)*2*0.25 = 180.
        XCTAssertGreaterThan(LightTest.maxLevel(out, CGRect(x: 160, y: 140, width: 40, height: 40)), 0.15)
        XCTAssertLessThan(LightTest.maxLevel(out, CGRect(x: 160, y: 20, width: 40, height: 30)), 0.1)
    }

    func testSameValuesSamePixelsAndTintChangesColour() {
        let source = LightTest.scene(width: 480, height: 320, dots: [(0.25, 0.5, 6)])
        let cold = CameraLensFlare(tint: -1, intensity: 1), warm = CameraLensFlare(tint: 1, intensity: 1)
        XCTAssertEqual(LightTest.meanDifference(cold.apply(to: source, canvas: canvas), cold.apply(to: source, canvas: canvas), canvas), 0)
        let spot = CGRect(x: 160, y: 140, width: 40, height: 40)
        let c = LightTest.pixels(cold.apply(to: source, canvas: canvas), spot), w = LightTest.pixels(warm.apply(to: source, canvas: canvas), spot)
        func sum(_ p: [Float], _ ch: Int) -> Float { stride(from: ch, to: p.count, by: 4).reduce(0) { $0 + p[$1] } }
        XCTAssertGreaterThan(sum(c, 2) - sum(c, 0), sum(w, 2) - sum(w, 0))
    }

    func testDarkPictureGetsAlmostNothing() {
        let dark = LightTest.scene(width: 480, height: 320, dots: [], background: 0.3)
        XCTAssertLessThan(LightTest.meanDifference(CameraLensFlare.default.apply(to: dark, canvas: canvas), dark, canvas), 0.0005)
        let explicit = CameraLensFlare(center: CGPoint(x: 0.5, y: 0.5), intensity: 1).apply(to: dark, canvas: canvas)
        XCTAssertLessThan(LightTest.meanDifference(explicit, dark, canvas), 0.0005)
    }

    func testHDRAboveOneIsKept() {
        let hdr = LightTest.hdr(2.5, canvas)
        let out = CameraLensFlare(center: CGPoint(x: 0.5, y: 0.5), intensity: 1).apply(to: hdr, canvas: canvas)
        XCTAssertGreaterThanOrEqual(LightTest.level(out, 10, 10), 2.5)
    }

    func testScaleInvariance() {
        let value = CameraLensFlare(center: CGPoint(x: 0.3, y: 0.4), intensity: 0.8)
        let small = value.apply(to: LightTest.scene(width: 540, height: 360, dots: [(0.3, 0.4, 8)]), canvas: CGRect(x: 0, y: 0, width: 540, height: 360))
        let largeIn = LightTest.scene(width: 2160, height: 1440, dots: [(0.3, 0.4, 32)])
        let large = value.apply(to: largeIn, canvas: largeIn.extent)
        XCTAssertLessThan(LightTest.meanDifference(LightTest.reduced(small, to: 270, 180), LightTest.reduced(large, to: 270, 180),
                                                   CGRect(x: 0, y: 0, width: 270, height: 180)), 0.02)
    }

    /// ENGFILTER1202: the light read once and passed in draws exactly what reading it every time draws, for the found
    /// light and a placed one, and for other settings of the same flare (a slider moving); a dark picture has no light.
    func testLightReadOnceDrawsTheSameAsReadingItEveryTime() throws {
        let source = LightTest.scene(width: 480, height: 320, dots: [(0.25, 0.3, 6), (0.7, 0.7, 3)])
        for center in [nil, CGPoint(x: 0.7, y: 0.7)] as [CGPoint?] {
            let first = CameraLensFlare(center: center, ghosts: 4, intensity: 0.5)
            let light = try XCTUnwrap(first.light(in: source, canvas: canvas))
            if center == nil { XCTAssertEqual(light.center, try XCTUnwrap(CameraLensFlare.brightestPoint(in: source, canvas: canvas))) }
            XCTAssertEqual(light.red, 1, accuracy: 0.01)
            for moved in [first, CameraLensFlare(center: center, ghosts: 7, spread: 1.3, shape: 1, halo: 0.9, tint: -0.6, intensity: 0.9),
                          CameraLensFlare(center: center, ghosts: 0, halo: 0.5, tint: 0.8, intensity: 0.2)] {
                let fresh = moved.apply(to: source, canvas: canvas)
                let reused = moved.apply(to: source, canvas: canvas, light: light)
                XCTAssertGreaterThan(LightTest.meanDifference(fresh, source, canvas), 0.0001, "\(moved) draws something")
                XCTAssertEqual(LightTest.meanDifference(fresh, reused, canvas), 0, "\(moved)")
            }
        }
        let dark = LightTest.scene(width: 480, height: 320, dots: [], background: 0.1)
        XCTAssertNil(CameraLensFlare.default.light(in: dark, canvas: canvas))
        XCTAssertEqual(LightTest.meanDifference(CameraLensFlare.default.apply(to: source, canvas: canvas, light: nil), source, canvas), 0)
        XCTAssertNil(CameraLensFlare.default.light(in: source, canvas: .infinite))
    }
}
