import CoreImage
import XCTest
@testable import CameraLUTRender

/// LIGHT2_1120: `CameraDateStamp` values, text and where it draws.
final class CameraDateStampTests: XCTestCase {
    private let canvas = CGRect(x: 0, y: 0, width: 600, height: 400)
    private var picture: CIImage { LightTest.scene(width: 600, height: 400, dots: [], background: 0.15) }
    private var utc: TimeZone { TimeZone(identifier: "UTC")! }
    private var date: Date {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = utc
        return c.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 12))!
    }

    func testDefaultIsInsideRangesAndCodable() throws {
        let d = CameraDateStamp.default
        XCTAssertEqual(d.normalized, d)
        XCTAssertTrue(CameraDateStamp.ranges["size"]!.contains(d.size))
        XCTAssertTrue(CameraDateStamp.ranges["glow"]!.contains(d.glow))
        XCTAssertEqual(d.format, .apostropheYearFirst)
        XCTAssertEqual(d.corner, .bottomRight)
        XCTAssertEqual(d.colour, .orange)
        XCTAssertEqual(try JSONDecoder().decode(CameraDateStamp.self, from: Data("{}".utf8)), d)
        let value = CameraDateStamp(format: .yyMMdd, corner: .topLeft, size: 0.05, colour: .yellow, glow: 0.2)
        XCTAssertEqual(try LightTest.jsonRoundTrip(value), value)
        XCTAssertEqual(try JSONDecoder().decode(CameraDateStamp.self, from: Data(#"{"corner":"nowhere","colour":"red"}"#.utf8)).corner, .bottomRight)
    }

    func testNormalizedClampsAndRemovesNaN() {
        let high = CameraDateStamp(size: 1, glow: 5).normalized
        XCTAssertEqual([high.size, high.glow], [0.06, 1])
        let low = CameraDateStamp(size: 0, glow: -1).normalized
        XCTAssertEqual([low.size, low.glow], [0.015, 0])
        XCTAssertEqual(CameraDateStamp(size: .nan, glow: .infinity).normalized, .default)
    }

    func testTextForEveryFormat() {
        XCTAssertEqual(CameraDateStamp(format: .yyMMdd).text(for: date, timeZone: utc), "261120")
        XCTAssertEqual(CameraDateStamp(format: .apostropheYearFirst).text(for: date, timeZone: utc), "'26 11 20")
        XCTAssertEqual(CameraDateStamp(format: .apostropheYearLast).text(for: date, timeZone: utc), "11 20 '26")
    }

    func testChangesPixelsOnlyInsideTheChosenCorner() {
        let source = picture
        let before = LightTest.pixels(source, canvas)
        for corner in CameraDateStampCorner.allCases {
            let stamp = CameraDateStamp(corner: corner, size: 0.06, glow: 1)
            let out = stamp.apply(to: source, canvas: canvas, date: date, timeZone: utc)
            let after = LightTest.pixels(out, canvas)
            let box = stamp.bounds(canvas: canvas, date: date, timeZone: utc)
            // The text box lies in the chosen quarter of the picture, clear of the edges by the margin.
            let quarter = CGRect(x: corner == .topLeft || corner == .bottomLeft ? 0 : 300, y: corner == .bottomLeft || corner == .bottomRight ? 0 : 200, width: 300, height: 200)
            XCTAssertTrue(quarter.contains(box), "\(corner)")
            XCTAssertGreaterThanOrEqual(min(box.minX, canvas.maxX - box.maxX, box.minY, canvas.maxY - box.maxY), CameraDateStamp.marginFraction * 400 - 1)
            let reach = box.insetBy(dx: -0.06 * 400 * 0.5 - 2, dy: -0.06 * 400 * 0.5 - 2)
            var changed = 0
            for y in 0..<400 {
                for x in 0..<600 {
                    // Row 0 of the bitmap is the top of the picture.
                    let i = ((399 - y) * 600 + x) * 4
                    if abs(after[i] - before[i]) + abs(after[i + 1] - before[i + 1]) + abs(after[i + 2] - before[i + 2]) > 0 {
                        changed += 1
                        XCTAssertTrue(reach.contains(CGPoint(x: x, y: y)), "\(corner) changed outside at \(x),\(y)")
                    }
                }
            }
            XCTAssertGreaterThan(changed, 100, "\(corner)")
        }
    }

    func testDigitsAreLedColoured() {
        let stamp = CameraDateStamp(format: .yyMMdd, corner: .bottomRight, size: 0.06, colour: .red, glow: 0)
        let out = stamp.apply(to: picture, canvas: canvas, date: date, timeZone: utc)
        let box = stamp.bounds(canvas: canvas, date: date, timeZone: utc)
        let p = LightTest.pixels(out, box.integral)
        var best: (Float, Float) = (0, 0)
        for i in stride(from: 0, to: p.count, by: 4) where p[i] > best.0 { best = (p[i], p[i + 2]) }
        XCTAssertGreaterThan(best.0, 0.9)
        XCTAssertLessThan(best.1, 0.5)
    }

    func testSameInputSamePixelsAndHDRKept() {
        let a = CameraDateStamp.default.apply(to: picture, canvas: canvas, date: date, timeZone: utc)
        let b = CameraDateStamp.default.apply(to: picture, canvas: canvas, date: date, timeZone: utc)
        XCTAssertEqual(LightTest.meanDifference(a, b, canvas), 0)
        let hdr = LightTest.hdr(2, canvas)
        let out = CameraDateStamp(glow: 1).apply(to: hdr, canvas: canvas, date: date, timeZone: utc)
        XCTAssertEqual(LightTest.level(out, 5, 395), 2, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(LightTest.level(out, 300, 200), 2)
    }
}
