import CameraContracts
import CameraLUTCore
import CoreImage
import Foundation
import XCTest
@testable import CameraLUTRender

/// LUTRECIPE1102: the per-pixel colour formula.
final class CameraLUTRecipeTests: XCTestCase {
    private let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    private let context = CIContext()

    private func rendered(_ recipe: CameraLUTRecipe, _ rgb: SIMD3<Double>, amount: Double = 1) -> SIMD3<Double> {
        let pixels = [Float(rgb.x), Float(rgb.y), Float(rgb.z), 1]
        let image = CIImage(bitmapData: pixels.withUnsafeBytes { Data($0) }, bytesPerRow: 16,
                            size: CGSize(width: 1, height: 1), format: .RGBAf, colorSpace: linear)
        var out = [Float](repeating: 0, count: 4)
        out.withUnsafeMutableBytes {
            context.render(recipe.apply(to: image, amount: amount), toBitmap: $0.baseAddress!, rowBytes: 16,
                           bounds: image.extent, format: .RGBAf, colorSpace: linear)
        }
        return SIMD3(Double(out[0]), Double(out[1]), Double(out[2]))
    }

    private func chroma(_ rgb: SIMD3<Double>) -> Double { max(rgb.x, rgb.y, rgb.z) - min(rgb.x, rgb.y, rgb.z) }

    private let keepRed = CameraLUTRecipe(
        bands: [.init(hue: 29, full: 15, fade: 30, chroma: 1.2)], baseChroma: 0)

    func testKernelMatchesTheSwiftFormula() {
        let recipes = [
            keepRed,
            CameraLUTRecipe(bands: [.init(hue: 140, full: 20, fade: 50, hueShift: 25, chroma: 0.7, lightness: 0.03),
                                    .init(hue: 260, full: 10, fade: 40, lightnessLow: 0.3, lightnessHigh: 0.8, chroma: 1.4)],
                            baseChroma: 0.8, tint: 0.004, warmth: -0.01, shadowWarmth: -0.01, highlightWarmth: 0.012, contrast: 0.2, shadows: 0.02, highlights: -0.03,
                            skinProtection: 0.8)
        ]
        let colours: [SIMD3<Double>] = [
            [0.5, 0.5, 0.5], [0.8, 0.1, 0.1], [0.1, 0.7, 0.2], [0.1, 0.2, 0.8], [0.6, 0.4, 0.3], [0.02, 0.01, 0.01],
            [0.95, 0.9, 0.2], [1.15, -0.05, 0.02]
        ]
        for recipe in recipes {
            for colour in colours {
                for amount in [1.0, 0.5] {
                    let a = rendered(recipe, colour, amount: amount)
                    let b = recipe.evaluate(linear: colour, amount: amount)
                    XCTAssertEqual(a.x, b.x, accuracy: 0.002, "\(colour)")
                    XCTAssertEqual(a.y, b.y, accuracy: 0.002, "\(colour)")
                    XCTAssertEqual(a.z, b.z, accuracy: 0.002, "\(colour)")
                }
            }
        }
    }

    func testBaseChromaKeepsOnlyTheSelectedColour() {
        XCTAssertGreaterThan(chroma(keepRed.evaluate(linear: [0.7, 0.03, 0.03])), 0.3)
        XCTAssertLessThan(chroma(keepRed.evaluate(linear: [0.03, 0.2, 0.7])), 0.002)
    }

    func testNeutralsStayNeutralWithoutTint() {
        let recipe = CameraLUTRecipe(bands: [.init(hue: 29, full: 30, fade: 60, hueShift: 40, chroma: 2)], baseChroma: 1.5)
        for grey in [0.02, 0.2, 0.7] {
            XCTAssertLessThan(chroma(recipe.evaluate(linear: [grey, grey, grey])), 0.001)
        }
    }

    func testSkinKeepsItsColourWhileItsNeighboursMove() {
        let skin = SIMD3<Double>(0.62, 0.36, 0.26)
        let recipe = CameraLUTRecipe(baseChroma: 0, skinProtection: 1)
        let out = recipe.evaluate(linear: skin)
        XCTAssertEqual(out.x, skin.x, accuracy: 0.02)
        XCTAssertEqual(out.z, skin.z, accuracy: 0.02)
        XCTAssertLessThan(chroma(recipe.evaluate(linear: [0.05, 0.2, 0.7])), 0.002)
    }

    func testIntensityScalesTheMoveAndZeroIsTheSource() {
        let colour = SIMD3<Double>(0.03, 0.2, 0.7)
        let half = chroma(keepRed.evaluate(linear: colour, amount: 0.5))
        XCTAssertEqual(half, chroma(colour) * 0.5, accuracy: chroma(colour) * 0.2)
        let none = keepRed.evaluate(linear: colour, amount: 0)
        XCTAssertEqual(none.z, colour.z, accuracy: 1e-4)
    }

    func testColourOutsideSRGBIsNotClipped() {
        let wide = SIMD3<Double>(1.1, -0.04, 0.01)
        let recipe = CameraLUTRecipe(contrast: 0.0001)
        XCTAssertEqual(rendered(recipe, wide).x, wide.x, accuracy: 0.01)
        XCTAssertEqual(rendered(recipe, wide).y, wide.y, accuracy: 0.01)
    }

    func testOnlyCustomAndImportedLooksTakeADeviceRecipe() {
        let id = "shotguide-berlin_gray"
        CameraLUTRecipe.setUserRecipe(keepRed, forIdentifier: id)
        XCTAssertEqual(CameraLUTRecipe.recipe(forIdentifier: id), CameraLUTRecipe.table[id])
        for editable in [CameraLUTRecipe.customIdentifier, "user-mine"] {
            CameraLUTRecipe.setUserRecipe(keepRed, forIdentifier: editable)
            XCTAssertEqual(CameraLUTRecipe.recipe(forIdentifier: editable)?.bands, keepRed.bands)
            CameraLUTRecipe.setUserRecipe(nil, forIdentifier: editable)
        }
    }

    func testCustomSlotHasNoCubeAndImportedLooksKeepTheirs() {
        XCTAssertEqual(CameraLUTRecipe.recipe(forIdentifier: CameraLUTRecipe.customIdentifier)?.replacesCube, true)
        var asked = keepRed
        asked.replacesCube = true
        CameraLUTRecipe.setUserRecipe(asked, forIdentifier: "user-mine")
        XCTAssertEqual(CameraLUTRecipe.recipe(forIdentifier: "user-mine")?.replacesCube, false)
        CameraLUTRecipe.setUserRecipe(nil, forIdentifier: "user-mine")
    }

    func testBerlinKeepsPrimariesAndGreysTheRest() throws {
        let berlin = try XCTUnwrap(CameraLUTRecipe.recipe(forIdentifier: "shotguide-berlin_gray"))
        XCTAssertGreaterThan(chroma(berlin.evaluate(linear: [0.7, 0.03, 0.03])), 0.3)   // red
        XCTAssertLessThan(chroma(berlin.evaluate(linear: [0.05, 0.5, 0.6])), 0.01)       // cyan
        XCTAssertLessThan(chroma(berlin.evaluate(linear: [0.6, 0.05, 0.6])), 0.01)       // magenta
        let skin = berlin.evaluate(linear: [0.62, 0.36, 0.26])                           // half kept
        XCTAssertGreaterThan(chroma(skin), 0.1)
        XCTAssertLessThan(chroma(skin), chroma([0.62, 0.36, 0.26]))
    }

    func testBrighterStaysBrighterAboveWhite() throws {
        let berlin = try XCTUnwrap(CameraLUTRecipe.recipe(forIdentifier: "shotguide-berlin_gray"))
        var previous = -Double.infinity
        for level in stride(from: 0.5, through: 5, by: 0.25) {
            let kernelValue = rendered(berlin, [level, level, level]).y
            let formula = berlin.evaluate(linear: [level, level, level]).y
            XCTAssertEqual(kernelValue, formula, accuracy: 0.01)
            XCTAssertGreaterThan(formula, previous, "level \(level)")
            previous = formula
        }
    }

    func testBakedFallbackMatchesTheFormula() throws {
        let recipe = CameraLUTRecipe(bands: [.init(hue: 29, full: 30, fade: 60, hueShift: 8, chroma: 1.2)],
                                     baseChroma: 0.5, contrast: 0.1)
        let pixels = [Float(0.6), 0.2, 0.15, 1]
        let image = CIImage(bitmapData: pixels.withUnsafeBytes { Data($0) }, bytesPerRow: 16,
                            size: CGSize(width: 1, height: 1), format: .RGBAf, colorSpace: linear)
        var out = [Float](repeating: 0, count: 4)
        out.withUnsafeMutableBytes {
            context.render(recipe.applyBaked(to: image, amount: 1), toBitmap: $0.baseAddress!, rowBytes: 16,
                           bounds: image.extent, format: .RGBAf, colorSpace: linear)
        }
        let expected = recipe.evaluate(linear: [0.6, 0.2, 0.15])
        XCTAssertEqual(Double(out[0]), expected.x, accuracy: 0.01)
        XCTAssertEqual(Double(out[1]), expected.y, accuracy: 0.01)
        XCTAssertEqual(Double(out[2]), expected.z, accuracy: 0.01)
    }

    func testFrozenIdentifierKeepsItsValuesAfterTuning() {
        let frozen = CameraLUTRecipe.frozenIdentifier(base: CameraLUTRecipe.customIdentifier, recipe: keepRed)
        XCTAssertEqual(CameraLUTRecipe.baseIdentifier(frozen), CameraLUTRecipe.customIdentifier)
        XCTAssertEqual(CameraLUTRecipe.baseIdentifier("user-a@b"), "user-a@b")
        XCTAssertTrue(CameraLUTRecipe.isUserEditable(frozen))
        CameraLUTRecipe.setUserRecipe(keepRed, forIdentifier: frozen)
        CameraLUTRecipe.setUserRecipe(CameraLUTRecipe(contrast: 0.3), forIdentifier: CameraLUTRecipe.customIdentifier)
        XCTAssertEqual(CameraLUTRecipe.recipe(forIdentifier: frozen)?.bands, keepRed.bands)
        XCTAssertEqual(CameraLUTRecipe.recipe(forIdentifier: frozen)?.replacesCube, true)
        CameraLUTRecipe.setUserRecipe(nil, forIdentifier: frozen)
        CameraLUTRecipe.setUserRecipe(nil, forIdentifier: CameraLUTRecipe.customIdentifier)
        XCTAssertNotEqual(CameraLUTRecipe.frozenIdentifier(base: "user-x", recipe: keepRed),
                          CameraLUTRecipe.frozenIdentifier(base: "user-x", recipe: CameraLUTRecipe(contrast: 0.3)))
    }

    func testFormulaOnlyLookIsJudgedByItsFormula() throws {
        // A cube that would warm everything; the recipe is the one in force.
        let values = (0..<8).flatMap { _ -> [Float] in [1, 0, 0, 1] }
        let cube = CameraPreparedLUTCube(identifier: "shotguide-helsinki_blue", dimension: 2, fingerprint: 1,
                                         rgbaFloatData: values.withUnsafeBytes { Data($0) })
        XCTAssertLessThan(CameraLUTSensorAdaptation.lookWarmth(cube), 0)
        let colors = CameraLUTFaceColors(face: [0.8, 0.6, 0.5], background: [0.8, 0.6, 0.5])
        XCTAssertEqual(CameraLUTFaceGuard.weight(colors: colors, cube: cube, amount: 1), 0, accuracy: 0.001)
    }

    func testOlderSavedRecipeWithoutNewerFieldsStillDecodes() throws {
        let old = Data(#"{"bands":[{"hue":29,"full":10,"fade":20}],"baseChroma":0.5}"#.utf8)
        let recipe = try JSONDecoder().decode(CameraLUTRecipe.self, from: old)
        XCTAssertEqual(recipe.baseChroma, 0.5)
        XCTAssertEqual(recipe.contrast, 0)
        XCTAssertEqual(recipe.bands.first?.chroma, 1)
    }

    func testRecipeRoundTripsThroughJSON() throws {
        let data = try JSONEncoder().encode(keepRed)
        XCTAssertEqual(try JSONDecoder().decode(CameraLUTRecipe.self, from: data), keepRed)
    }
}

/// LUTRECIPE1102: old cube beside the recipe for the converted looks, when LUTRECIPE_SHEET_DIR is set
/// (LUTS_DIR = ShotGuide/LUTs, REFERENCE = an image). Visual check only.
final class CameraLUTRecipeSheetTests: XCTestCase {
    func testWriteComparisonWhenRequested() throws {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["LUTRECIPE_SHEET_DIR"], let luts = env["LUTS_DIR"], let reference = env["REFERENCE"],
              let source = CIImage(contentsOf: URL(fileURLWithPath: reference)) else {
            throw XCTSkip("set LUTRECIPE_SHEET_DIR, LUTS_DIR and REFERENCE to write the sheet")
        }
        let scale = 640 / max(source.extent.width, source.extent.height)
        let small = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let context = CIContext()
        let contract = CameraImageColorContract(input: .sRGBSDR8Full, working: .sRGBSDR8Full, output: .sRGBSDR8Full)
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        try context.writePNGRepresentation(of: small, to: URL(fileURLWithPath: "\(out)/source.png"), format: .RGBA8, colorSpace: sRGB)
        for file in CameraLUTRecipe.table.keys.sorted() {
            let stem = String(file.dropFirst("shotguide-".count))
            let renderer = CameraLUTRenderer()
            let recipeLook: CubeLUT
            if let text = try? String(contentsOfFile: "\(luts)/\(stem).cube", encoding: .utf8) {
                recipeLook = try CubeLUTParser().parse(text, identifier: file, name: stem, source: .builtIn)
                let cubeLook = try CubeLUTParser().parse(text, identifier: "old-\(stem)", name: stem, source: .builtIn)
                try context.writePNGRepresentation(of: renderer.filteredImage(small, lut: cubeLook, intensity: 1, colorContract: contract),
                                                   to: URL(fileURLWithPath: "\(out)/\(stem)_cube.png"), format: .RGBA8, colorSpace: sRGB)
            } else {
                recipeLook = LUTCatalog.identity3D(size: 2, identifier: file, name: stem)   // a formula with no cube file
            }
            try context.writePNGRepresentation(of: renderer.filteredImage(small, lut: recipeLook, intensity: 1, colorContract: contract),
                                               to: URL(fileURLWithPath: "\(out)/\(stem)_recipe.png"), format: .RGBA8, colorSpace: sRGB)
        }
    }
}
