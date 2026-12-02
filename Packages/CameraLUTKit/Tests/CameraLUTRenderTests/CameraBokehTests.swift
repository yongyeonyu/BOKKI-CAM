import CoreImage
import XCTest
@testable import CameraLUTRender

/// LIGHT1120: `CameraBokeh`.
final class CameraBokehTests: XCTestCase {
    private let canvas = CGRect(x: 0, y: 0, width: 480, height: 320)

    func testDefaultIsInsideRangesAndNormalizedKeepsIt() {
        let d = CameraBokeh.default
        XCTAssertEqual(d.normalized, d)
        for (key, value) in ["size": d.size, "threshold": d.threshold, "intensity": d.intensity, "backgroundBlur": d.backgroundBlur] {
            XCTAssertTrue(CameraBokeh.ranges[key]!.contains(value), key)
        }
        XCTAssertTrue(d.isPhotoOnly)
        XCTAssertEqual(CameraBokeh.Shape.allCases.map(\.rawValue), ["circle", "hexagon", "heart", "star"])
    }

    func testNormalizedClampsAndRemovesNaN() {
        let high = CameraBokeh(size: 1, shape: .star, threshold: 4, intensity: 3, backgroundBlur: 9).normalized
        XCTAssertEqual(high, CameraBokeh(size: 0.08, shape: .star, threshold: 1, intensity: 1, backgroundBlur: 1))
        let low = CameraBokeh(size: -1, shape: .heart, threshold: 0, intensity: -1, backgroundBlur: -1).normalized
        XCTAssertEqual(low, CameraBokeh(size: 0, shape: .heart, threshold: 0.5, intensity: 0, backgroundBlur: 0))
        XCTAssertEqual(CameraBokeh(size: .nan, threshold: .infinity, intensity: .nan, backgroundBlur: -.infinity).normalized, .default)
    }

    func testCodableRoundTripAndEmptyJSONIsDefault() throws {
        let value = CameraBokeh(size: 0.05, shape: .hexagon, threshold: 0.6, intensity: 0.9, backgroundBlur: 0.4)
        XCTAssertEqual(try LightTest.jsonRoundTrip(value), value)
        XCTAssertEqual(try JSONDecoder().decode(CameraBokeh.self, from: Data("{}".utf8)), .default)
        XCTAssertEqual(try JSONDecoder().decode(CameraBokeh.self, from: Data(#"{"shape":"nope"}"#.utf8)).shape, .circle)
    }

    func testEmptyReturnsInput() {
        let source = LightTest.scene(width: 480, height: 320, dots: [(0.5, 0.5, 6)])
        for off in [CameraBokeh(intensity: 0), CameraBokeh(size: 0)] {
            XCTAssertTrue(off.isEmpty)
            XCTAssertEqual(LightTest.meanDifference(off.apply(to: source, canvas: canvas), source, canvas), 0)
        }
        // Blur without a mask is ignored; with no balls either, nothing changes.
        let blurOnly = CameraBokeh(size: 0, intensity: 0, backgroundBlur: 1)
        XCTAssertFalse(blurOnly.isEmpty)
        XCTAssertEqual(LightTest.meanDifference(blurOnly.apply(to: source, canvas: canvas), source, canvas), 0)
    }

    func testAPointBecomesABallInEveryShape() {
        let source = LightTest.scene(width: 480, height: 320, dots: [(0.5, 0.5, 5)])
        for shape in CameraBokeh.Shape.allCases {
            let out = CameraBokeh(size: 0.06, shape: shape, threshold: 0.8, intensity: 1).apply(to: source, canvas: canvas)
            // 0.06 of the short side = 19 px: well outside the 5 px point, still inside the ball.
            XCTAssertGreaterThan(LightTest.level(out, 240 + 11, 160), 0.1, "\(shape) near")
            XCTAssertLessThan(LightTest.level(out, 240 + 40, 160), 0.05, "\(shape) beyond")
        }
    }

    func testSameValuesSamePixels() {
        let source = LightTest.scene(width: 480, height: 320, dots: [(0.3, 0.4, 5), (0.7, 0.6, 4)])
        let a = CameraBokeh.default.apply(to: source, canvas: canvas), b = CameraBokeh.default.apply(to: source, canvas: canvas)
        XCTAssertEqual(LightTest.meanDifference(a, b, canvas), 0)
    }

    func testMaskKeepsWhiteSharpAndBlursBlack() {
        // Vertical stripes in the picture; the mask is white on the left half and black on the right half.
        var stripes = CIImage(color: CIColor(red: 0.1, green: 0.1, blue: 0.1)).cropped(to: canvas)
        for x in stride(from: 0, to: 480, by: 8) {
            stripes = CIImage(color: CIColor(red: 0.6, green: 0.5, blue: 0.4)).cropped(to: CGRect(x: x, y: 0, width: 3, height: 320)).composited(over: stripes)
        }
        // A small mask (any size is stretched): 8 x 1 pixels, white on the left half, black on the right half.
        let mask = CIImage(color: CIColor.white).cropped(to: CGRect(x: 0, y: 0, width: 4, height: 1))
            .composited(over: CIImage(color: CIColor.black).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 1)))
            .cropped(to: CGRect(x: 0, y: 0, width: 8, height: 1))
        let value = CameraBokeh(size: 0, shape: .circle, threshold: 0.8, intensity: 0, backgroundBlur: 1)
        let out = value.apply(to: stripes, canvas: canvas, keep: mask)
        let left = CGRect(x: 0, y: 0, width: 150, height: 320)
        XCTAssertEqual(LightTest.meanDifference(out, stripes, left), 0, accuracy: 5e-4)
        let right = CGRect(x: 340, y: 0, width: 120, height: 320)
        let spread: (CIImage) -> Float = { image in
            let p = LightTest.pixels(image, right); let v = stride(from: 0, to: p.count, by: 4).map { p[$0] }
            return (v.max() ?? 0) - (v.min() ?? 0)
        }
        XCTAssertGreaterThan(spread(stripes), 0.4)
        XCTAssertLessThan(spread(out), 0.2)
        // Without a mask the blur is ignored.
        XCTAssertEqual(LightTest.meanDifference(value.apply(to: stripes, canvas: canvas), stripes, canvas), 0)
    }

    func testLightsInTheBlurredPartKeepTheShape() {
        let source = LightTest.scene(width: 480, height: 320, dots: [(0.75, 0.5, 3)], background: 0.05)
        let mask = CIImage(color: CIColor.black).cropped(to: CGRect(x: 0, y: 0, width: 4, height: 4))
        let out = CameraBokeh(size: 0, intensity: 0, backgroundBlur: 1).apply(to: source, canvas: canvas, keep: mask)
        // The point (3 px) is now a disc about 0.05 x 320 = 16 px in radius, much brighter than a Gaussian would leave it.
        XCTAssertGreaterThan(LightTest.level(out, 360 + 10, 160), 0.1)
        XCTAssertLessThan(LightTest.level(out, 360 + 30, 160), 0.12)
    }

    func testHDRAboveOneIsKept() {
        let hdr = LightTest.hdr(2, canvas)
        XCTAssertGreaterThanOrEqual(LightTest.level(CameraBokeh.default.apply(to: hdr, canvas: canvas), 240, 160), 2)
    }

    func testScaleInvariance() {
        let small = CameraBokeh.default.apply(to: LightTest.scene(width: 540, height: 360, dots: [(0.4, 0.5, 6)]), canvas: CGRect(x: 0, y: 0, width: 540, height: 360))
        let largeIn = LightTest.scene(width: 2160, height: 1440, dots: [(0.4, 0.5, 24)])
        let large = CameraBokeh.default.apply(to: largeIn, canvas: largeIn.extent)
        XCTAssertLessThan(LightTest.meanDifference(LightTest.reduced(small, to: 270, 180), LightTest.reduced(large, to: 270, 180),
                                                   CGRect(x: 0, y: 0, width: 270, height: 180)), 0.02)
    }

    /// ENGFILTER1202: a wide ball or blur is drawn on a half-size copy. On a 1440 x 1080 night picture (lamps of 4 to 30
    /// pixels; round and star, the two that differ most) that copy differs from the full-size drawing by less than the look can show: on average
    /// under 0.1 % of full scale, and no 4 x 4 cell by more than 3 %. (The full-size blur reads a lamp of a few pixels with
    /// one or two of its 256 taps, so it is itself grainy by about that much; the half-size copy is smoother.)
    func testHalfSizeDrawingLooksLikeTheFullSizeOne() {
        let frame = CGRect(x: 0, y: 0, width: 1440, height: 1080)
        let dots: [(x: Double, y: Double, radius: Double)] = (0..<24).map { i in
            (Double((i * 37) % 100) / 100, Double((i * 61) % 100) / 100, [2.0, 4, 8, 15][i % 4])
        }
        let source = LightTest.scene(width: 1440, height: 1080, dots: dots, background: 0.06)
        let mask = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 4, height: 8))
            .composited(over: CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8)))
        for shape in [CameraBokeh.Shape.circle, .star] {
            for value in [CameraBokeh(size: 0.03, shape: shape, threshold: 0.8, intensity: 0.8),
                          CameraBokeh(size: 0.08, shape: shape, threshold: 0.6, intensity: 1),
                          CameraBokeh(size: 0, shape: shape, intensity: 0, backgroundBlur: 0.6),
                          CameraBokeh(size: 0.05, shape: shape, threshold: 0.7, intensity: 0.6, backgroundBlur: 1)] {
                let full = value.render(source, canvas: frame, keep: mask, halving: false)
                let half = value.render(source, canvas: frame, keep: mask, halving: true)
                let mean = LightTest.meanDifference(full, half, frame)
                // The worst 4 x 4 cell (each cell's mean colour), as a picture seen a quarter the size would show it.
                let p = LightTest.pixels(full, frame), q = LightTest.pixels(half, frame)
                var worst: Float = 0
                p.withUnsafeBufferPointer { p in
                    q.withUnsafeBufferPointer { q in
                        var cells = [Float](repeating: 0, count: 360 * 270 * 3)
                        for y in 0..<1080 {
                            for x in 0..<1440 {
                                let i = (y * 1440 + x) * 4, c = ((y / 4) * 360 + x / 4) * 3
                                cells[c] += p[i] - q[i]; cells[c + 1] += p[i + 1] - q[i + 1]; cells[c + 2] += p[i + 2] - q[i + 2]
                            }
                        }
                        worst = cells.reduce(0) { max($0, abs($1)) } / 16
                    }
                }
                print("ENGFILTER1202 bokeh \(shape) size \(value.size) blur \(value.backgroundBlur): mean \(mean), worst cell \(worst)")
                XCTAssertLessThan(mean, 0.001, "\(value)")
                XCTAssertLessThan(worst, 0.03, "\(value)")
            }
        }
    }
}
