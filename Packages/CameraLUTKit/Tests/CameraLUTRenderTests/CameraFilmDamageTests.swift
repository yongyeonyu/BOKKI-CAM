import CoreImage
import XCTest
@testable import CameraLUTRender

/// LIGHT2_1120: `CameraFilmDamage` values, reproducibility and drawing.
final class CameraFilmDamageTests: XCTestCase {
    private let canvas = CGRect(x: 0, y: 0, width: 480, height: 320)
    private var grey: CIImage { LightTest.scene(width: 480, height: 320, dots: [], background: 0.4) }

    func testDefaultIsInsideRangesAndNormalizedKeepsIt() {
        let d = CameraFilmDamage.default
        XCTAssertEqual(d.normalized, d)
        for (key, value) in ["dust": d.dust, "scratches": d.scratches, "hairs": d.hairs, "dark": d.dark] {
            XCTAssertTrue(CameraFilmDamage.ranges[key]!.contains(value), key)
        }
        XCTAssertEqual([d.dust, d.scratches, d.hairs, d.dark], [0.4, 0.2, 0.1, 0.5])
    }

    func testNormalizedClampsAndRemovesNaN() {
        let high = CameraFilmDamage(dust: 9, scratches: 9, hairs: 9, dark: 9, seed: 4).normalized
        XCTAssertEqual([high.dust, high.scratches, high.hairs, high.dark], [1, 1, 1, 1])
        XCTAssertEqual(CameraFilmDamage(dust: .nan, scratches: .infinity, hairs: -.infinity, dark: .nan, seed: 3).normalized, CameraFilmDamage(seed: 3))
        XCTAssertEqual(CameraFilmDamage(dust: -1, scratches: -1, hairs: -1, dark: -1).normalized.dust, 0)
    }

    func testCodableRoundTripAndEmptyJSONIsDefault() throws {
        let value = CameraFilmDamage(dust: 0.9, scratches: 0.7, hairs: 0.5, dark: 1, seed: -42)
        XCTAssertEqual(try LightTest.jsonRoundTrip(value), value)
        XCTAssertEqual(try JSONDecoder().decode(CameraFilmDamage.self, from: Data("{}".utf8)), .default)
    }

    func testEmptyReturnsInput() {
        let source = grey
        let off = CameraFilmDamage(dust: 0, scratches: 0, hairs: 0)
        XCTAssertTrue(off.isEmpty)
        XCTAssertEqual(LightTest.meanDifference(off.apply(to: source, canvas: canvas), source, canvas), 0)
    }

    func testSameSeedSamePixelsAndDifferentSeedDiffers() {
        let a = CameraFilmDamage(seed: 5).apply(to: grey, canvas: canvas)
        let b = CameraFilmDamage(seed: 5).apply(to: grey, canvas: canvas)
        let c = CameraFilmDamage(seed: 6).apply(to: grey, canvas: canvas)
        XCTAssertEqual(LightTest.meanDifference(a, b, canvas), 0)
        XCTAssertGreaterThan(LightTest.meanDifference(a, c, canvas), 0.0005)
        XCTAssertEqual(CameraFilmDamage(seed: 5).marks(aspect: 1.5), CameraFilmDamage(seed: 5).marks(aspect: 1.5))
    }

    func testWhiteMarksOnlyBrightenAndBlackOnlyDarken() {
        let source = grey
        let base = LightTest.pixels(source, canvas)
        let white = LightTest.pixels(CameraFilmDamage(dust: 1, scratches: 1, hairs: 1, dark: 0, seed: 2).apply(to: source, canvas: canvas), canvas)
        let black = LightTest.pixels(CameraFilmDamage(dust: 1, scratches: 1, hairs: 1, dark: 1, seed: 2).apply(to: source, canvas: canvas), canvas)
        var up = 0, down = 0
        for i in stride(from: 0, to: base.count, by: 4) {
            XCTAssertGreaterThanOrEqual(white[i], base[i] - 1e-4)
            XCTAssertLessThanOrEqual(black[i], base[i] + 1e-4)
            if white[i] > base[i] + 0.05 { up += 1 }
            if black[i] < base[i] - 0.05 { down += 1 }
        }
        XCTAssertGreaterThan(up, 100)
        XCTAssertGreaterThan(down, 100)
    }

    func testMoreAmountMoreMarksAndKinds() {
        let few = CameraFilmDamage(dust: 0.2, scratches: 0, hairs: 0).marks(aspect: 1.5)
        let many = CameraFilmDamage(dust: 1, scratches: 0, hairs: 0).marks(aspect: 1.5)
        XCTAssertGreaterThan(many.count, few.count)
        XCTAssertTrue(many.allSatisfy { $0.kind == .dust })
        XCTAssertTrue(CameraFilmDamage(dust: 0, scratches: 1, hairs: 0).marks(aspect: 1.5).allSatisfy { $0.kind == .scratch })
        XCTAssertTrue(CameraFilmDamage(dust: 0, scratches: 0, hairs: 1).marks(aspect: 1.5).allSatisfy { $0.kind == .hair })
    }

    func testFacesGetFewerMarks() {
        let value = CameraFilmDamage(dust: 1, scratches: 1, hairs: 1, dark: 0.5, seed: 3)
        let face = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)   // normalized, origin bottom left
        let all = value.marks(aspect: 1.5)
        let guarded = value.marks(aspect: 1.5, faces: [face])
        func onFace(_ marks: [CameraFilmDamage.Mark]) -> Int { marks.filter { face.contains(CGPoint(x: $0.x, y: $0.y)) }.count }
        XCTAssertGreaterThan(onFace(all), 20)
        XCTAssertLessThan(onFace(guarded), onFace(all) / 2)
        let out = value.apply(to: grey, canvas: canvas, faces: [face])
        XCTAssertEqual(LightTest.pixels(out, canvas).count, LightTest.pixels(grey, canvas).count)
    }

    func testHDRAboveOneIsKept() {
        let out = CameraFilmDamage(dust: 1, scratches: 1, hairs: 1, dark: 0, seed: 1).apply(to: LightTest.hdr(2, canvas), canvas: canvas)
        let p = LightTest.pixels(out, canvas)
        let lowest = stride(from: 0, to: p.count, by: 4).map { p[$0] }.min() ?? 0
        XCTAssertGreaterThanOrEqual(lowest, 2 - 1e-3)
    }

    func testScaleInvariance() {
        let value = CameraFilmDamage(dust: 0.6, scratches: 0.4, hairs: 0.3, seed: 9)
        let small = value.apply(to: LightTest.scene(width: 540, height: 360, dots: [], background: 0.4), canvas: CGRect(x: 0, y: 0, width: 540, height: 360))
        let largeIn = LightTest.scene(width: 2160, height: 1440, dots: [], background: 0.4)
        let large = value.apply(to: largeIn, canvas: largeIn.extent)
        XCTAssertLessThan(LightTest.meanDifference(LightTest.reduced(small, to: 270, 180), LightTest.reduced(large, to: 270, 180), CGRect(x: 0, y: 0, width: 270, height: 180)), 0.01)
    }
}
