import CoreImage
import XCTest
@testable import CameraLUTRender

/// LIGHT2_1120: `CameraGlitter` values, picking and drawing.
final class CameraGlitterTests: XCTestCase {
    private let canvas = CGRect(x: 0, y: 0, width: 600, height: 400)
    /// A grid of small lamps on a dark ground.
    private var lamps: CIImage {
        var dots: [(x: Double, y: Double, radius: Double)] = []
        for row in 0..<6 { for column in 0..<8 { dots.append((0.08 + 0.12 * Double(column), 0.1 + 0.16 * Double(row), 3)) } }
        return LightTest.scene(width: 600, height: 400, dots: dots, background: 0.05)
    }

    func testDefaultIsInsideRangesAndNormalizedKeepsIt() {
        let d = CameraGlitter.default
        XCTAssertEqual(d.normalized, d)
        for (key, value) in ["density": d.density, "size": d.size, "threshold": d.threshold, "intensity": d.intensity] {
            XCTAssertTrue(CameraGlitter.ranges[key]!.contains(value), key)
        }
        XCTAssertEqual([d.density, d.size, d.threshold, d.intensity], [0.4, 0.01, 0.8, 0.6])
        XCTAssertEqual([d.points, d.seed], [4, 1])
    }

    func testNormalizedClampsAndRemovesNaN() {
        let high = CameraGlitter(density: 9, size: 1, threshold: 9, points: 9, intensity: 9, seed: 3).normalized
        XCTAssertEqual([high.density, high.size, high.threshold, high.intensity], [1, 0.03, 1, 1])
        XCTAssertEqual(high.points, 6)
        let low = CameraGlitter(density: -1, size: 0, threshold: 0, points: 1, intensity: -1, seed: 3).normalized
        XCTAssertEqual([low.density, low.size, low.threshold, low.intensity], [0, 0.003, 0.5, 0])
        XCTAssertEqual(low.points, 4)
        XCTAssertEqual(CameraGlitter(density: .nan, size: .infinity, threshold: -.infinity, points: 5, intensity: .nan, seed: 1).normalized.size, 0.01)
    }

    func testCodableRoundTripAndEmptyJSONIsDefault() throws {
        let value = CameraGlitter(density: 0.9, size: 0.02, threshold: 0.6, points: 6, intensity: 0.3, seed: 77)
        XCTAssertEqual(try LightTest.jsonRoundTrip(value), value)
        XCTAssertEqual(try JSONDecoder().decode(CameraGlitter.self, from: Data("{}".utf8)), .default)
    }

    func testEmptyReturnsInput() {
        let source = lamps
        for off in [CameraGlitter(density: 0), CameraGlitter(intensity: 0)] {
            XCTAssertTrue(off.isEmpty)
            XCTAssertEqual(LightTest.meanDifference(off.apply(to: source, canvas: canvas), source, canvas), 0)
        }
    }

    func testSameSeedSamePixelsAndDifferentSeedPicksOtherPoints() {
        let a = CameraGlitter(seed: 5).apply(to: lamps, canvas: canvas), b = CameraGlitter(seed: 5).apply(to: lamps, canvas: canvas)
        let c = CameraGlitter(seed: 6).apply(to: lamps, canvas: canvas)
        XCTAssertEqual(LightTest.meanDifference(a, b, canvas), 0)
        XCTAssertGreaterThan(LightTest.meanDifference(a, c, canvas), 0.0002)
    }

    func testOnlyAFewBrightPointsSparkleAndMoreDensityMoreSparkles() {
        let work = CameraLightWorkspace(lamps, canvas: canvas)!
        let pixels = CameraLightBitmap.read(work.picture, work.frame)
        let width = Int(work.frame.width), height = Int(work.frame.height)
        let all = CameraGlitter.candidates(pixels: pixels, width: width, height: height, threshold: 0.8)
        XCTAssertEqual(all.count, 48)
        let some = CameraGlitter(density: 0.4, seed: 1).sparkles(pixels: pixels, width: width, height: height)
        let most = CameraGlitter(density: 1, seed: 1).sparkles(pixels: pixels, width: width, height: height)
        XCTAssertGreaterThan(some.count, 5)
        XCTAssertLessThan(some.count, 40)
        XCTAssertGreaterThan(most.count, some.count)
    }

    func testNothingBrightOrOnlyALitWallGivesNothing() {
        for source in [LightTest.scene(width: 600, height: 400, dots: [], background: 0.3), LightTest.scene(width: 600, height: 400, dots: [], background: 0.95)] {
            XCTAssertEqual(LightTest.meanDifference(CameraGlitter(density: 1, intensity: 1).apply(to: source, canvas: canvas), source, canvas), 0)
        }
    }

    func testRaysAddLightAroundTheSparkleAndSixDiffersFromFour() {
        let one = LightTest.scene(width: 600, height: 400, dots: [(0.5, 0.5, 3)], background: 0.05)
        let four = CameraGlitter(density: 1, size: 0.03, points: 4, intensity: 1).apply(to: one, canvas: canvas)
        let six = CameraGlitter(density: 1, size: 0.03, points: 6, intensity: 1).apply(to: one, canvas: canvas)
        // A ray to the right of the lamp (y counts from the bottom).
        XCTAssertGreaterThan(LightTest.level(four, 300 + 12, 200), 0.1)
        XCTAssertGreaterThan(LightTest.level(four, 300 + 12, 200), LightTest.level(four, 300 + 9, 200 + 9) + 0.03)
        // Four rays have none at 30 degrees; six have none there either but one at 60.
        XCTAssertGreaterThan(LightTest.meanDifference(four, six, canvas), 0.0001)
        XCTAssertEqual(LightTest.level(four, 20, 20), LightTest.level(one, 20, 20), accuracy: 0.001)
    }

    func testHDRAboveOneIsKept() {
        let flat = LightTest.hdr(2, canvas)
        let out = CameraGlitter(density: 1, intensity: 1).apply(to: flat, canvas: canvas)
        XCTAssertGreaterThanOrEqual(LightTest.level(out, 300, 200), 2)
    }

    func testScaleInvariance() {
        let value = CameraGlitter(density: 1, size: 0.02, intensity: 1)
        let small = value.apply(to: LightTest.scene(width: 540, height: 360, dots: [(0.5, 0.5, 3)], background: 0.05), canvas: CGRect(x: 0, y: 0, width: 540, height: 360))
        let largeIn = LightTest.scene(width: 2160, height: 1440, dots: [(0.5, 0.5, 12)], background: 0.05)
        let large = value.apply(to: largeIn, canvas: largeIn.extent)
        XCTAssertLessThan(LightTest.meanDifference(LightTest.reduced(small, to: 270, 180), LightTest.reduced(large, to: 270, 180), CGRect(x: 0, y: 0, width: 270, height: 180)), 0.01)
    }
}
