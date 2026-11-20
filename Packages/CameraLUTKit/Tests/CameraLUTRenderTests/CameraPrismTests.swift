import CoreImage
import XCTest
@testable import CameraLUTRender

/// LIGHT2_1120: `CameraPrism` values, reproducibility and drawing.
final class CameraPrismTests: XCTestCase {
    private let canvas = CGRect(x: 0, y: 0, width: 480, height: 320)
    private var picture: CIImage {
        LightTest.scene(width: 480, height: 320, dots: [(0.3, 0.4, 30), (0.7, 0.6, 20), (0.5, 0.2, 10)], background: 0.2)
    }

    private func channelMeans(_ image: CIImage) -> [Double] {
        let p = LightTest.pixels(image, canvas)
        var sums = [0.0, 0.0, 0.0]
        for i in stride(from: 0, to: p.count, by: 4) { for c in 0..<3 { sums[c] += Double(p[i + c]) } }
        return sums.map { $0 / Double(p.count / 4) }
    }

    func testDefaultIsInsideRangesAndNormalizedKeepsIt() {
        let d = CameraPrism.default
        XCTAssertEqual(d.normalized, d)
        for (key, value) in ["split": d.split, "angle": d.angle, "fringe": d.fringe, "intensity": d.intensity] {
            XCTAssertTrue(CameraPrism.ranges[key]!.contains(value), key)
        }
        XCTAssertEqual([d.split, d.angle, d.fringe, d.intensity], [0.004, 0, 0.3, 1])
    }

    func testNormalizedClampsAndRemovesNaN() {
        let high = CameraPrism(split: 1, angle: 725, fringe: 9, intensity: 3).normalized
        XCTAssertEqual([high.split, high.angle, high.fringe, high.intensity], [0.02, 5, 1, 1])
        let low = CameraPrism(split: -1, angle: -90, fringe: -2, intensity: -1).normalized
        XCTAssertEqual([low.split, low.angle, low.fringe, low.intensity], [0, 270, 0, 0])
        XCTAssertEqual(CameraPrism(split: .nan, angle: .infinity, fringe: -.infinity, intensity: .nan).normalized, .default)
    }

    func testCodableRoundTripAndEmptyJSONIsDefault() throws {
        let value = CameraPrism(split: 0.01, angle: 120, fringe: 0.8, intensity: 0.5)
        XCTAssertEqual(try LightTest.jsonRoundTrip(value), value)
        XCTAssertEqual(try JSONDecoder().decode(CameraPrism.self, from: Data("{}".utf8)), .default)
    }

    func testEmptyReturnsInput() {
        let source = picture
        for off in [CameraPrism(intensity: 0), CameraPrism(split: 0, fringe: 0)] {
            XCTAssertTrue(off.isEmpty)
            XCTAssertEqual(LightTest.meanDifference(off.apply(to: source, canvas: canvas), source, canvas), 0)
        }
    }

    func testSamePixelsEveryTime() {
        let a = CameraPrism.default.apply(to: picture, canvas: canvas), b = CameraPrism.default.apply(to: picture, canvas: canvas)
        XCTAssertEqual(LightTest.meanDifference(a, b, canvas), 0)
    }

    func testAverageBrightnessAndGreenStayAndEdgesSplit() {
        let source = picture
        let value = CameraPrism(split: 0.02, angle: 0, fringe: 0.5, intensity: 1)
        let out = value.apply(to: source, canvas: canvas)
        let before = channelMeans(source), after = channelMeans(out)
        for c in 0..<3 { XCTAssertEqual(after[c], before[c], accuracy: 0.004, "channel \(c)") }
        // Green is not moved at the picture centre (no fringe there beyond the push), red and blue differ at a disc edge.
        let edge = LightTest.pixels(out, CGRect(x: 144 - 31, y: 192, width: 4, height: 1))
        XCTAssertGreaterThan(abs(edge[0] - edge[2]) + abs(edge[4] - edge[6]), 0.1)
        let flat = LightTest.pixels(out, CGRect(x: 10, y: 160, width: 1, height: 1))
        XCTAssertEqual(flat[0], flat[2], accuracy: 0.02)
    }

    func testHDRAboveOneIsKept() {
        let out = CameraPrism.default.apply(to: LightTest.hdr(2, canvas), canvas: canvas)
        XCTAssertEqual(LightTest.level(out, 240, 160), 2, accuracy: 0.01)
    }

    func testScaleInvariance() {
        let small = CameraPrism(split: 0.02).apply(to: LightTest.scene(width: 540, height: 360, dots: [(0.5, 0.5, 40)]), canvas: CGRect(x: 0, y: 0, width: 540, height: 360))
        let largeIn = LightTest.scene(width: 2160, height: 1440, dots: [(0.5, 0.5, 160)])
        let large = CameraPrism(split: 0.02).apply(to: largeIn, canvas: largeIn.extent)
        XCTAssertLessThan(LightTest.meanDifference(LightTest.reduced(small, to: 270, 180), LightTest.reduced(large, to: 270, 180), CGRect(x: 0, y: 0, width: 270, height: 180)), 0.01)
    }
}
