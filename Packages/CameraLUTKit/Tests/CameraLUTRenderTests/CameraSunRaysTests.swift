import CoreImage
import XCTest
@testable import CameraLUTRender

/// LIGHT1120: `CameraSunRays`.
final class CameraSunRaysTests: XCTestCase {
    private let canvas = CGRect(x: 0, y: 0, width: 480, height: 320)

    func testDefaultIsInsideRangesAndNormalizedKeepsIt() {
        let d = CameraSunRays.default
        XCTAssertEqual(d.normalized, d)
        XCTAssertNil(d.center)
        for (key, value) in ["length": d.length, "rays": d.rays, "warmth": d.warmth, "intensity": d.intensity] {
            XCTAssertTrue(CameraSunRays.ranges[key]!.contains(value), key)
        }
        XCTAssertTrue(d.isPhotoOnly)
    }

    func testNormalizedClampsAndRemovesNaN() {
        let high = CameraSunRays(center: CGPoint(x: 3, y: -1), length: 9, rays: 2, warmth: 5, intensity: 4).normalized
        XCTAssertEqual(high, CameraSunRays(center: CGPoint(x: 1, y: 0), length: 1.5, rays: 1, warmth: 1, intensity: 1))
        let bad = CameraSunRays(center: CGPoint(x: .nan, y: 0.5), length: .nan, rays: .infinity, warmth: -.infinity, intensity: .nan).normalized
        XCTAssertEqual(bad, CameraSunRays.default)
    }

    func testCodableRoundTripAndEmptyJSONIsDefault() throws {
        let value = CameraSunRays(center: CGPoint(x: 0.3, y: 0.4), length: 0.9, rays: 0.1, warmth: 0.8, intensity: 0.2)
        XCTAssertEqual(try LightTest.jsonRoundTrip(value), value)
        XCTAssertEqual(try LightTest.jsonRoundTrip(CameraSunRays.default), .default)
        XCTAssertEqual(try JSONDecoder().decode(CameraSunRays.self, from: Data("{}".utf8)), .default)
    }

    func testEmptyReturnsInput() {
        let source = LightTest.scene(width: 480, height: 320, dots: [(0.5, 0.4, 6)])
        for off in [CameraSunRays(intensity: 0), CameraSunRays(length: 0)] {
            XCTAssertTrue(off.isEmpty)
            XCTAssertEqual(LightTest.meanDifference(off.apply(to: source, canvas: canvas), source, canvas), 0)
        }
    }

    func testRaysLeaveTheLightAndFade() {
        let source = LightTest.scene(width: 480, height: 320, dots: [(0.5, 0.5, 6)])
        let out = CameraSunRays(center: CGPoint(x: 0.5, y: 0.5), length: 0.8, rays: 0, warmth: 0, intensity: 1).apply(to: source, canvas: canvas)
        let near = LightTest.level(out, 280, 160), far = LightTest.level(out, 440, 160)
        XCTAssertGreaterThan(near, 0.1)
        XCTAssertGreaterThan(near, far)
        XCTAssertGreaterThan(far, LightTest.level(source, 440, 160))
    }

    func testAutoCenterFindsTheLightAndSameValuesSamePixels() {
        let source = LightTest.scene(width: 480, height: 320, dots: [(0.25, 0.3, 6)])
        let a = CameraSunRays.default.apply(to: source, canvas: canvas)
        let b = CameraSunRays.default.apply(to: source, canvas: canvas)
        XCTAssertEqual(LightTest.meanDifference(a, b, canvas), 0)
        XCTAssertGreaterThan(LightTest.meanDifference(a, source, canvas), 0.0005)
    }

    func testDarkPictureGetsAlmostNothing() {
        let dark = LightTest.scene(width: 480, height: 320, dots: [], background: 0.2)
        for value in [CameraSunRays.default, CameraSunRays(center: CGPoint(x: 0.5, y: 0.5), length: 1.5, intensity: 1)] {
            XCTAssertLessThan(LightTest.meanDifference(value.apply(to: dark, canvas: canvas), dark, canvas), 0.0005)
        }
    }

    func testHDRAboveOneIsKept() {
        let hdr = LightTest.scene(width: 480, height: 320, dots: [(0.5, 0.5, 6)], background: 0.02)
            .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 3, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 3, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 3, w: 0)])
        let out = CameraSunRays(center: CGPoint(x: 0.5, y: 0.5), intensity: 1).apply(to: hdr, canvas: canvas)
        XCTAssertGreaterThanOrEqual(LightTest.level(out, 240, 160), 3)
    }

    func testScaleInvariance() {
        let value = CameraSunRays(center: CGPoint(x: 0.4, y: 0.5), length: 0.5, rays: 0.3, warmth: 0.2, intensity: 0.8)
        let smallCanvas = CGRect(x: 0, y: 0, width: 540, height: 360)
        let small = value.apply(to: LightTest.scene(width: 540, height: 360, dots: [(0.4, 0.5, 8)]), canvas: smallCanvas)
        let largeIn = LightTest.scene(width: 2160, height: 1440, dots: [(0.4, 0.5, 32)])
        let large = value.apply(to: largeIn, canvas: largeIn.extent)
        XCTAssertLessThan(LightTest.meanDifference(LightTest.reduced(small, to: 270, 180), LightTest.reduced(large, to: 270, 180),
                                                   CGRect(x: 0, y: 0, width: 270, height: 180)), 0.02)
    }
}
