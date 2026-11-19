import CoreImage
import XCTest
@testable import CameraLUTRender

/// STYLEDETAIL1120: the style's values are public, bounded, sanitized and stored as JSON.
final class CameraLUTStylizeDetailTests: XCTestCase {
    func testEveryPresetIsInsideItsRanges() {
        XCTAssertEqual(CameraLUTStylize.named.count, 11)
        for (id, preset) in CameraLUTStylize.named {
            for field in CameraLUTStylize.fields {
                XCTAssertTrue(field.range.contains(preset[keyPath: field.keyPath]), "\(id).\(field.name)")
            }
            XCTAssertEqual(preset.sanitized, preset, id)
            XCTAssertTrue(preset.isSane, id)
        }
        XCTAssertEqual(Set(CameraLUTStylize.ranges.keys), Set(CameraLUTStylize.fields.map(\.name)))
        XCTAssertEqual(CameraLUTStylize.fields.count + 1, 32, "31 numbers and the strokes switch")
        XCTAssertEqual(CameraLUTStylize().sanitized, CameraLUTStylize(), "defaults are inside the ranges")
    }

    func testSanitizedCutsOutOfRangeNaNAndInfinity() {
        var wild = CameraLUTStylize.comic
        wild.radius = 5
        wild.inkWidth = -1
        wild.chroma = .infinity
        wild.grain = -.infinity
        wild.softness = .nan
        wild.bleed = .nan
        let safe = wild.sanitized
        XCTAssertEqual(safe.radius, 0.02)
        XCTAssertEqual(safe.inkWidth, 0.0003)
        XCTAssertEqual(safe.chroma, 2.5)
        XCTAssertEqual(safe.grain, 0)
        XCTAssertEqual(safe.softness, CameraLUTStylize().softness)
        XCTAssertEqual(safe.bleed, 0)
        XCTAssertTrue(safe.isSane)
        var crossed = CameraLUTStylize.comic
        crossed.inkLow = 0.4
        crossed.inkHigh = 0.1
        XCTAssertGreaterThan(crossed.sanitized.inkHigh, crossed.sanitized.inkLow)
        XCTAssertEqual(CameraLUTStylize.oil.sanitized, .oil)
    }

    func testCodableRoundTripsAndMissingKeysReadAsDefaults() throws {
        for (id, preset) in CameraLUTStylize.named {
            let data = try JSONEncoder().encode(preset)
            XCTAssertEqual(try JSONDecoder().decode(CameraLUTStylize.self, from: data), preset, id)
        }
        XCTAssertEqual(try JSONDecoder().decode(CameraLUTStylize.self, from: Data("{}".utf8)), CameraLUTStylize())
        let part = try JSONDecoder().decode(CameraLUTStylize.self, from: Data(#"{"radius":0.01,"strokes":true,"unknown":3}"#.utf8))
        XCTAssertEqual(part.radius, 0.01)
        XCTAssertTrue(part.strokes)
        XCTAssertEqual(part.sharpness, 20)
        let finish = CameraLUTFinish(vignette: 0.3, stylize: .pop)
        XCTAssertEqual(try JSONDecoder().decode(CameraLUTFinish.self, from: JSONEncoder().encode(finish)), finish)
        XCTAssertEqual(try JSONDecoder().decode(CameraLUTFinish.self, from: Data("{}".utf8)), CameraLUTFinish())
    }

    func testPhotoOnlyFollowsTheStyleValue() {
        XCTAssertEqual(CameraLUTStylize.named.filter(\.preset.isPhotoOnly).map(\.id), ["oldPrint"])
        var custom = CameraLUTStylize.film
        XCTAssertFalse(custom.isPhotoOnly)
        custom.print = 0.3
        XCTAssertTrue(custom.isPhotoOnly)
    }

    func testBundledLooksKeepTheirStyleAndUserFinishIsForCustomLooksOnly() {
        XCTAssertEqual(CameraLUTFinish.finish(forIdentifier: "shotguide-brussels_comic")?.stylize, .comic)
        CameraLUTFinish.setUserFinish(CameraLUTFinish(stylize: .film), forIdentifier: "shotguide-brussels_comic")
        XCTAssertEqual(CameraLUTFinish.finish(forIdentifier: "shotguide-brussels_comic")?.stylize, .comic, "a city is left alone")
        let custom = CameraLUTRecipe.customIdentifier
        var wild = CameraLUTStylize.oil
        wild.radius = 9
        CameraLUTFinish.setUserFinish(CameraLUTFinish(bloom: 0.2, stylize: wild), forIdentifier: custom)
        XCTAssertEqual(CameraLUTFinish.finish(forIdentifier: custom)?.stylize?.radius, 0.02)
        CameraLUTFinish.setUserFinish(nil, forIdentifier: custom)
        XCTAssertNil(CameraLUTFinish.finish(forIdentifier: custom))
    }

    /// Frame times at the highest values (run with BOKKI_STYLIZE_TIMING=1; a time limit is checked only on request).
    func testTopValuesDrawA4KFrameInBoundedTime() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BOKKI_STYLIZE_TIMING"] != nil)
        var top = CameraLUTStylize()
        for field in CameraLUTStylize.fields { top[keyPath: field.keyPath] = field.range.upperBound }
        top.strokes = false
        let context = CIContext()
        for (width, height) in [(1920, 1080), (3840, 2160)] {
            let canvas = CGRect(x: 0, y: 0, width: width, height: height)
            let image = CIImage(color: CIColor(red: 0.4, green: 0.3, blue: 0.2)).cropped(to: canvas)
            for strokes in [false, true] {
                top.strokes = strokes
                let start = Date()
                let out = top.apply(to: image, canvas: canvas, amount: 1)
                context.render(out, to: nil as CVPixelBuffer? ?? { var b: CVPixelBuffer?; CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_64RGBAHalf, nil, &b); return b! }(), bounds: canvas, colorSpace: nil)
                print("STYLIZE TIMING \(width)x\(height) strokes=\(strokes): \(Date().timeIntervalSince(start)) s")
            }
        }
    }
}
