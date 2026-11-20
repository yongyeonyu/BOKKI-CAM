import CoreImage
import XCTest
@testable import CameraLUTRender

/// LIGHT2_1120 (9-1): `tint` and `hue` on `CameraLightStreak` (Trails) and `CameraStarlight` (Stars). Stored values
/// without them read as 0 and draw exactly as before.
final class CameraLightColourTests: XCTestCase {
    private let canvas = CGRect(x: 0, y: 0, width: 600, height: 400)
    private var lamp: CIImage { LightTest.scene(width: 600, height: 400, dots: [(0.5, 0.5, 6)], background: 0.03) }

    func testOldStreakJSONDecodesAndDrawsTheSame() throws {
        let old = Data(#"{"angleDegrees":30,"length":0.4,"intensity":0.8}"#.utf8)
        let decoded = try JSONDecoder().decode(CameraLightStreak.self, from: old)
        XCTAssertEqual(decoded, CameraLightStreak(angleDegrees: 30, length: 0.4, intensity: 0.8))
        XCTAssertEqual([decoded.tint, decoded.hue], [0, 0])
        let a = decoded.apply(to: lamp, canvas: canvas), b = CameraLightStreak(angleDegrees: 30, length: 0.4, intensity: 0.8, tint: 0, hue: 0.7).apply(to: lamp, canvas: canvas)
        XCTAssertEqual(LightTest.meanDifference(a, b, canvas), 0)   // tint 0: the hue does not matter, pixel for pixel
        XCTAssertEqual(try LightTest.jsonRoundTrip(CameraLightStreak(angleDegrees: 30, length: 0.4, intensity: 0.8, tint: 0.5, hue: 0.2)),
                       CameraLightStreak(angleDegrees: 30, length: 0.4, intensity: 0.8, tint: 0.5, hue: 0.2))
        XCTAssertEqual(try JSONDecoder().decode(CameraLightStreak.self, from: Data("{}".utf8)), .default)
    }

    func testOldStarlightJSONDecodesAndDrawsTheSame() throws {
        let old = Data(#"{"points":6,"angleDegrees":10,"length":0.2,"intensity":0.9}"#.utf8)
        let decoded = try JSONDecoder().decode(CameraStarlight.self, from: old)
        XCTAssertEqual(decoded, CameraStarlight(points: 6, angleDegrees: 10, length: 0.2, intensity: 0.9))
        XCTAssertEqual([decoded.tint, decoded.hue], [0, 0])
        let a = decoded.apply(to: lamp, canvas: canvas), b = CameraStarlight(points: 6, angleDegrees: 10, length: 0.2, intensity: 0.9, tint: 0, hue: 0.4).apply(to: lamp, canvas: canvas)
        XCTAssertEqual(LightTest.meanDifference(a, b, canvas), 0)
        XCTAssertEqual(try JSONDecoder().decode(CameraStarlight.self, from: Data("{}".utf8)), .default)
    }

    func testTintRangesAndNormalized() {
        for ranges in [CameraLightStreak.ranges, CameraStarlight.ranges] {
            XCTAssertEqual(ranges["tint"], 0...1)
            XCTAssertEqual(ranges["hue"], 0...1)
        }
        let s = CameraLightStreak(angleDegrees: 0, length: 0.5, intensity: 0.5, tint: 4, hue: -2).normalized
        XCTAssertEqual([s.tint, s.hue], [1, 0])
        XCTAssertEqual(CameraLightStreak(angleDegrees: 0, length: 0.5, intensity: 0.5, tint: .nan, hue: .infinity).normalized.tint, 0)
        let t = CameraStarlight(points: 4, angleDegrees: 0, length: 0.2, intensity: 0.5, tint: 4, hue: .nan).normalized
        XCTAssertEqual([t.tint, t.hue], [1, 0])
    }

    func testPlansCarryTintAndHue() {
        let plan = CameraLightStreak(angleDegrees: 0, length: 0.5, intensity: 0.6, tint: 0.7, hue: 0.3).trailPlan!
        XCTAssertEqual([plan.tint, plan.hue], [0.7, 0.3])
        let star = CameraStarlight(points: 4, angleDegrees: 0, length: 0.2, intensity: 0.6, tint: 0.5, hue: 0.9).trailPlan!
        XCTAssertEqual([star.tint, star.hue], [0.5, 0.9])
        XCTAssertEqual(CameraLightStreak.default.trailPlan!.tint, 0)
        XCTAssertEqual(CameraLightTrailPlan(anglesDegrees: [0], length: 0.5, threshold: 0.5, gain: 1).tint, 0)
        let blue = CameraLightTrailPlan.tintColor(hue: 0)
        XCTAssertEqual([blue.r, blue.g, blue.b], [0, 0, 1])
    }

    func testTintPaintsTheTrailAndHueTurnsIt() {
        let source = lamp
        func trail(_ tint: Double, _ hue: Double) -> [Float] {
            let out = CameraLightStreak(angleDegrees: 0, length: 0.4, intensity: 1, tint: tint, hue: hue).apply(to: source, canvas: canvas)
            return LightTest.pixels(out, CGRect(x: 300 + 60, y: 200, width: 1, height: 1))
        }
        let white = trail(0, 0), blue = trail(1, 0), red = trail(1, 0.5)
        XCTAssertEqual(white[0], white[2], accuracy: 0.02)
        XCTAssertGreaterThan(blue[2], blue[0] + 0.1)
        XCTAssertGreaterThan(red[0], red[2] + 0.1)
        XCTAssertGreaterThan(blue[2], 0.1)
        let star = CameraStarlight(points: 4, angleDegrees: 0, length: 0.3, intensity: 1, tint: 1, hue: 0).apply(to: source, canvas: canvas)
        let p = LightTest.pixels(star, CGRect(x: 300 + 40, y: 200, width: 1, height: 1))
        XCTAssertGreaterThan(p[2], p[0] + 0.05)
    }
}
