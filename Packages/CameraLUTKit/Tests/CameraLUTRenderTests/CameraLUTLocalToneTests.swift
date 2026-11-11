import CameraContracts
import CameraLUTCore
@testable import CameraLUTRender
import CoreImage
import XCTest

/// LUTTONE1111: local tone is the high-performance finish of a formula look.
final class CameraLUTLocalToneTests: XCTestCase {
    override func tearDown() {
        CameraLUTHighPerformance.setEnabled(false)
        super.tearDown()
    }

    func testOffByDefaultAndOnlyHighPerformanceLooksTakeIt() {
        XCTAssertFalse(CameraLUTHighPerformance.isEnabled)
        XCTAssertNil(CameraLUTFinish.finish(forIdentifier: "shotguide-athens_white"))
        CameraLUTHighPerformance.setEnabled(true)
        XCTAssertEqual(CameraLUTFinish.finish(forIdentifier: "shotguide-athens_white")?.localTone, CameraLUTHighPerformance.localTone)
        // LUTSTEP1111: every other look, formula or cube, plain or computing, keeps its finish as it was.
        XCTAssertEqual(CameraLUTFinish.finish(forIdentifier: "shotguide-singapore_neon")?.localTone ?? 0, 0)
        XCTAssertNil(CameraLUTFinish.finish(forIdentifier: "shotguide-sapporo_cream"))
        XCTAssertEqual(CameraLUTFinish.finish(forIdentifier: "shotguide-summer_platform")?.localTone ?? 0, 0)
        XCTAssertEqual(CameraLUTFinish.finish(forIdentifier: "shotguide-brussels_comic")?.localTone ?? 0, 0)
    }

    /// LUTSTEP1111: the high-performance looks are the new kinds, and they are listed only where they run.
    func testHighPerformanceLooksAreTheNewKindsAndListedOnlyWhenOn() throws {
        let stepped = Set(CameraLUTPresets.cities.map { "shotguide-" + $0.file }.filter {
            CameraLUTRecipe.recipe(forIdentifier: $0)?.isStepped == true
        })
        XCTAssertEqual(stepped, Set(["athens_white", "edinburgh_black", "london_grey", "seville_tiles", "marseille_fold"]
            .map { "shotguide-" + $0 }))
        let cubes = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("ShotGuide/LUTs", isDirectory: true)
        let hidden = Set(try CameraLUTPresets.load(cubesIn: cubes).map(\.descriptor.identifier))
        XCTAssertTrue(hidden.isDisjoint(with: stepped))
        CameraLUTHighPerformance.setEnabled(true)
        let shown = Set(try CameraLUTPresets.load(cubesIn: cubes).map(\.descriptor.identifier))
        XCTAssertTrue(stepped.isSubset(of: shown))
    }

    /// Athens rounds up, Edinburgh down, London toward the middle: on a grey ramp the share of light, dark and mid tones
    /// moves as each says.
    func testToneStepsPushTowardWhiteBlackOrGrey() throws {
        func share(_ id: String, _ range: ClosedRange<Double>) throws -> Int {
            let recipe = try XCTUnwrap(CameraLUTRecipe.recipe(forIdentifier: id))
            return stride(from: 0.02, through: 0.98, by: 0.02).filter { level in
                let grey = recipe.evaluate(linear: SIMD3(repeating: pow(level, 2.2)))
                let encoded = pow(max(0.2126 * grey.x + 0.7152 * grey.y + 0.0722 * grey.z, 0), 1 / 2.2)
                return range.contains(encoded)
            }.count
        }
        XCTAssertGreaterThan(try share("shotguide-athens_white", 0.75...1), try share("shotguide-edinburgh_black", 0.75...1))
        XCTAssertGreaterThan(try share("shotguide-edinburgh_black", 0...0.25), try share("shotguide-athens_white", 0...0.25))
        XCTAssertGreaterThan(try share("shotguide-london_grey", 0.35...0.65), try share("shotguide-athens_white", 0.35...0.65))
    }

    /// Seville keeps the colour of its kept steps and takes it from the others; Marseille's blues land on its teals.
    func testHueStepsLeaveGapsAndTheFoldOverlaps() throws {
        let seville = try XCTUnwrap(CameraLUTRecipe.recipe(forIdentifier: "shotguide-seville_tiles"))
        func lab(_ rgb: SIMD3<Double>) -> (c: Double, h: Double) {
            func root(_ x: Double) -> Double { x < 0 ? -pow(-x, 1.0 / 3) : pow(x, 1.0 / 3) }
            let l = root(0.4122214708 * rgb.x + 0.5363325363 * rgb.y + 0.0514459929 * rgb.z)
            let m = root(0.2119034982 * rgb.x + 0.6806995451 * rgb.y + 0.1073969566 * rgb.z)
            let s = root(0.0883024619 * rgb.x + 0.2817188376 * rgb.y + 0.6299787005 * rgb.z)
            let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
            let b = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
            return ((a * a + b * b).squareRoot(), (atan2(b, a) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360))
        }
        let red = SIMD3<Double>(0.6, 0.08, 0.05), green = SIMD3<Double>(0.1, 0.45, 0.12)
        XCTAssertGreaterThan(lab(seville.evaluate(linear: red)).c, lab(red).c, "a kept step is emphasized")
        XCTAssertLessThan(lab(seville.evaluate(linear: green)).c, lab(green).c * 0.3, "a left-out step goes nearly grey")
        let marseille = try XCTUnwrap(CameraLUTRecipe.recipe(forIdentifier: "shotguide-marseille_fold"))
        let blue = SIMD3<Double>(0.05, 0.15, 0.6)
        let folded = lab(marseille.evaluate(linear: blue)).h
        XCTAssertLessThan(folded, lab(blue).h - 60, "blue folds back toward teal")
    }

    /// A dark patch inside a bright field opens; a bright patch inside a dark field holds; a flat field keeps its order.
    func testDarkAreasOpenBrightAreasHoldAndOrderIsKept() throws {
        let finish = CameraLUTFinish(localTone: 1)
        let canvas = CGRect(x: 0, y: 0, width: 400, height: 300)
        let linear = try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        let context = CIContext(options: [.workingColorSpace: linear])
        func value(_ image: CIImage, at point: CGPoint) -> Float {
            var pixel = [Float](repeating: 0, count: 4)
            context.render(image, toBitmap: &pixel, rowBytes: 16, bounds: CGRect(origin: point, size: CGSize(width: 1, height: 1)),
                           format: .RGBAf, colorSpace: linear)
            return pixel[1]
        }
        // Left half dark (0.03), right half bright (0.6), linear light.
        let dark = CIImage(color: CIColor(red: 0.03, green: 0.03, blue: 0.03, colorSpace: linear)!).cropped(to: CGRect(x: 0, y: 0, width: 200, height: 300))
        let bright = CIImage(color: CIColor(red: 0.6, green: 0.6, blue: 0.6, colorSpace: linear)!).cropped(to: CGRect(x: 200, y: 0, width: 200, height: 300))
        let split = dark.composited(over: bright)
        let toned = finish.apply(to: split, canvas: canvas, amount: 1)
        let darkOut = value(toned, at: CGPoint(x: 20, y: 150)), brightOut = value(toned, at: CGPoint(x: 380, y: 150))
        XCTAssertGreaterThan(darkOut, 0.03 * 1.15, "a large dark area opens")
        XCTAssertLessThan(brightOut, 0.6, "a large bright area holds")
        XCTAssertGreaterThan(brightOut, darkOut * 3, "bright stays clearly brighter")
        // Across the edge the dark side next to the bright one does not go brighter than the bright side.
        XCTAssertLessThan(value(toned, at: CGPoint(x: 199, y: 150)), value(toned, at: CGPoint(x: 201, y: 150)))
        // Flat greys keep their order.
        var previous: Float = -1
        for level in stride(from: 0.01, through: 1.0, by: 0.07) {
            let flat = CIImage(color: CIColor(red: level, green: level, blue: level, colorSpace: linear)!).cropped(to: canvas)
            let out = value(finish.apply(to: flat, canvas: canvas, amount: 1), at: CGPoint(x: 200, y: 150))
            XCTAssertGreaterThan(out, previous, "level \(level)")
            previous = out
        }
    }

    func testWriteLocalToneSheetWhenRequested() throws {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["LUTTONE_SHEET_DIR"], let reference = env["REFERENCE"],
              let source = CIImage(contentsOf: URL(fileURLWithPath: reference)) else {
            throw XCTSkip("set LUTTONE_SHEET_DIR and REFERENCE to write the sheet")
        }
        // LUTTONE_FULL keeps the photo's own size, which is what a saved photo gets.
        let scale = env["LUTTONE_FULL"] == nil ? 640 / max(source.extent.width, source.extent.height) : 1
        let small = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let context = CIContext()
        let contract = CameraImageColorContract(input: .sRGBSDR8Full, working: .sRGBSDR8Full, output: .sRGBSDR8Full)
        let sRGB = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let ids = env["LUTTONE_IDS"].map { $0.split(separator: ",").map { "shotguide-" + $0 } }
            ?? ["shotguide-athens_white", "shotguide-seville_tiles"]
        for id in ids {
            let look = LUTCatalog.identity3D(size: 2, identifier: id, name: id)
            for enabled in [false, true] {
                CameraLUTHighPerformance.setEnabled(enabled)
                let image = try CameraLUTRenderer().filteredImage(small, lut: look, intensity: 1, colorContract: contract)
                try context.writePNGRepresentation(of: image, to: URL(fileURLWithPath: "\(out)/\(id)-\(enabled ? "tone" : "plain").png"),
                                                   format: .RGBA8, colorSpace: sRGB)
            }
        }
    }
}
