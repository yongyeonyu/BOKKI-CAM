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

    // LITE1103: a table interpolates, so narrow edges soften; away from them it is the formula. Display-encoded error.
    func testTableMatchesTheFormula() throws {
        // Output as a Display P3 screen shows it, for colours in and past sRGB.
        let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
        func shown(_ image: CIImage) -> SIMD3<Double> {
            var out = [Float](repeating: 0, count: 4)
            out.withUnsafeMutableBytes {
                context.render(image, toBitmap: $0.baseAddress!, rowBytes: 16, bounds: image.extent, format: .RGBAf, colorSpace: p3)
            }
            return SIMD3(Double(out[0]), Double(out[1]), Double(out[2])).clamped(lowerBound: .zero, upperBound: .one)
        }
        let levels: [Float] = stride(from: 0.03, through: 0.97, by: 0.235).map { Float($0) }
        var samples: [[Float]] = []
        for r in levels { for g in levels { for b in levels { samples.append([r, g, b, 1]) } } }
        for id in ["shotguide-berlin_gray", "shotguide-miami_neon", "shotguide-oslo_fjord", "shotguide-zurich_gold"] {
            let recipe = try XCTUnwrap(CameraLUTRecipe.recipe(forIdentifier: id), id)
            var total = 0.0
            for pixels in samples {
                let image = CIImage(bitmapData: pixels.withUnsafeBytes { Data($0) }, bytesPerRow: 16,
                                    size: CGSize(width: 1, height: 1), format: .RGBAf, colorSpace: p3)
                let difference = shown(recipe.applyTable(to: image, amount: 1, mode: .required)) - shown(recipe.apply(to: image, amount: 1))
                total += abs(difference.x) + abs(difference.y) + abs(difference.z)
            }
            let meanOf255 = total / Double(samples.count * 3) * 255
            print("table_difference", id, meanOf255)
            XCTAssertLessThan(meanOf255, 2.5, id)
        }
    }

    func testKernelMatchesTheSwiftFormula() {
        let recipes = [
            keepRed,
            CameraLUTRecipe(bands: [.init(hue: 140, full: 20, fade: 50, hueShift: 25, chroma: 0.7, lightness: 0.03),
                                    .init(hue: 260, full: 10, fade: 40, lightnessLow: 0.3, lightnessHigh: 0.8, chroma: 1.4)],
                            baseChroma: 0.8, tint: 0.004, warmth: -0.01, shadowWarmth: -0.01, highlightWarmth: 0.012, contrast: 0.2, shadows: 0.02, highlights: -0.03,
                            skinProtection: 0.8),
            CameraLUTRecipe(bands: [.init(hue: 140, full: 20, fade: 50, hueShift: 25)], baseChroma: 1.1, shadowTint: -0.03, highlightTint: 0.02,
                            lightnessTwist: 60, chromaTwist: 300, attractors: 3, attractorHue: 340, attractorStrength: 0.9,
                            skinProtection: 0.5),
            CameraLUTRecipe(shadowWarmth: -0.05, shadowTint: 0.05, chromaTwist: 200),
            CameraLUTRecipe(contrast: 0.1, chromaDensity: 0.4, skinProtection: 0.6),
            CameraLUTRecipe(baseChroma: 1.3, lightnessFlip: 1),
            CameraLUTRecipe(bands: [.init(hue: 40, full: 20, fade: 40, chroma: 1.2, chromaCeiling: 0.08)], baseChroma: 0),
            CameraLUTRecipe(chromaDensity: 0.2, lightnessFlip: 0.4),
            CameraLUTRecipe(baseChroma: 0.7, warmth: -0.02, contrast: 0.2, exposure: -1.5),   // NIGHT1111
            { var r = CameraLUTRecipe(contrast: 0.1, skinProtection: 0.5); r.toneCurve = [0.05, -0.04, 0.1, 0, -0.08, 0.06, -0.03]; return r }(),
            { var r = CameraLUTRecipe(lightnessFlip: 0.3); r.toneCurve = [0, 0.2]; return r }()   // CURVE1120
        ] + ["athens_white", "edinburgh_black", "london_grey", "seville_tiles", "marseille_fold"].compactMap {
            CameraLUTRecipe.recipe(forIdentifier: "shotguide-" + $0)   // LUTSTEP1111: steps and folds
        }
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
        // Skin as measured on a real person, overcast and in shade: it keeps nearly all its colour with no face found.
        for skin in [oklch(0.45, 0.04, 33), oklch(0.47, 0.045, 36), oklch(0.7, 0.04, 38), oklch(0.43, 0.068, 32)] {
            XCTAssertGreaterThan(chroma(berlin.evaluate(linear: skin)), chroma(skin) * 0.85)
        }
        XCTAssertLessThan(chroma(berlin.evaluate(linear: oklch(0.62, 0.017, 229))), 0.003)   // concrete
        XCTAssertLessThan(chroma(berlin.evaluate(linear: oklch(0.75, 0.05, 92))), 0.003)     // pale yellow wood, under the yellow band's gate
        for (name, colour) in [("orange", oklch(0.72, 0.16, 58)), ("orange", oklch(0.65, 0.14, 65)), ("pink", oklch(0.72, 0.14, 350)), ("magenta", oklch(0.6, 0.2, 328)),
                               ("purple", oklch(0.5, 0.15, 305)), ("teal", oklch(0.7, 0.11, 190)), ("cyan", oklch(0.8, 0.12, 200))] {
            XCTAssertLessThan(chroma(berlin.evaluate(linear: colour)), 0.02, name)
        }
        for (name, colour) in [("yellow", oklch(0.85, 0.17, 102)), ("green", oklch(0.6, 0.17, 142)), ("blue", oklch(0.45, 0.2, 262))] {
            XCTAssertGreaterThan(chroma(berlin.evaluate(linear: colour)), 0.2, name)
        }
    }

    func testFormulaLooksKeepSkinWhileTheyMoveColour() throws {
        let skinTone: SIMD3<Double> = [0.62, 0.36, 0.26]
        for id in ["shotguide-bali_infrared", "shotguide-prague_dusk", "shotguide-singapore_neon"] {
            let recipe = try XCTUnwrap(CameraLUTRecipe.recipe(forIdentifier: id))
            let skin = recipe.evaluate(linear: skinTone)
            XCTAssertLessThan(abs(skin.x - skinTone.x) + abs(skin.y - skinTone.y) + abs(skin.z - skinTone.z), 0.2, id)
            let foliage = recipe.evaluate(linear: [0.12, 0.34, 0.08])
            let moved = abs(foliage.x / foliage.y - 0.12 / 0.34) + abs(foliage.z / foliage.y - 0.08 / 0.34)
            XCTAssertGreaterThan(moved, 0.1, "\(id) moves greens off their hue")
        }
    }

    func testShapedKernelCompiles() {
        // A kernel that fails to compile falls back to the baked cube and would still pass the formula comparison.
        for count in 0...CameraLUTRecipe.maximumBands {
            XCTAssertNotNil(CameraLUTRecipe.kernel(bandCount: count, shaped: true), "\(count) bands")
        }
    }

    private func oklch(_ l: Double, _ c: Double, _ degrees: Double) -> SIMD3<Double> {
        let (a, b) = (c * cos(degrees * .pi / 180), c * sin(degrees * .pi / 180))
        func cube(_ x: Double) -> Double { x * x * x }
        let (m, n, o) = (cube(l + 0.3963377774 * a + 0.2158037573 * b), cube(l - 0.1055613458 * a - 0.0638541728 * b),
                         cube(l - 0.0894841775 * a - 1.2914855480 * b))
        return SIMD3(4.0767416621 * m - 3.3077115913 * n + 0.2309699292 * o,
                     -1.2684380046 * m + 2.6097574011 * n - 0.3413193965 * o,
                     -0.0041960863 * m - 0.7034186147 * n + 1.7076147010 * o)
    }

    private func hue(_ rgb: SIMD3<Double>) -> Double {
        func root(_ x: Double) -> Double { x < 0 ? -pow(-x, 1.0 / 3) : pow(x, 1.0 / 3) }
        let l = root(0.4122214708 * rgb.x + 0.5363325363 * rgb.y + 0.0514459929 * rgb.z)
        let m = root(0.2119034982 * rgb.x + 0.6806995451 * rgb.y + 0.1073969566 * rgb.z)
        let s = root(0.0883024619 * rgb.x + 0.2817188376 * rgb.y + 0.6299787005 * rgb.z)
        return atan2(0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s, 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s) * 180 / .pi
    }

    /// OKLab a and b: hue says little on the near-black and near-white tones, the distance here does.
    private func plane(_ rgb: SIMD3<Double>) -> SIMD2<Double> {
        func root(_ x: Double) -> Double { x < 0 ? -pow(-x, 1.0 / 3) : pow(x, 1.0 / 3) }
        let l = root(0.4122214708 * rgb.x + 0.5363325363 * rgb.y + 0.0514459929 * rgb.z)
        let m = root(0.2119034982 * rgb.x + 0.6806995451 * rgb.y + 0.1073969566 * rgb.z)
        let s = root(0.0883024619 * rgb.x + 0.2817188376 * rgb.y + 0.6299787005 * rgb.z)
        return SIMD2(1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s, 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    func testAttractorsGatherHuesWithoutCrossing() {
        let recipe = CameraLUTRecipe(attractors: 2, attractorHue: 70, attractorStrength: 1)
        func turned(_ degrees: Double) -> Double { hue(recipe.evaluate(linear: oklch(0.65, 0.08, degrees))) }
        XCTAssertEqual(turned(70), 70, accuracy: 0.5)
        XCTAssertEqual(turned(250), -110, accuracy: 0.5)
        XCTAssertEqual(turned(85), 70, accuracy: 2)       // gathered next to the point
        XCTAssertEqual(turned(160), 160, accuracy: 0.5)   // halfway between the points, nothing pulls
        var previous = turned(70)
        for degrees in stride(from: 75.0, through: 245, by: 5) {
            let turn = turned(degrees)
            let now = turn < 0 ? turn + 360 : turn
            XCTAssertGreaterThanOrEqual(now + 0.2, previous, "\(degrees)")
            previous = now
        }
    }

    func testLightnessTwistTurnsDarkAndLightOppositeWays() {
        let recipe = CameraLUTRecipe(lightnessTwist: 40)
        XCTAssertEqual(hue(recipe.evaluate(linear: oklch(0.5, 0.08, 200))) , -160, accuracy: 1)
        XCTAssertGreaterThan(hue(recipe.evaluate(linear: oklch(0.25, 0.05, 200))), -160 + 15)
        XCTAssertLessThan(hue(recipe.evaluate(linear: oklch(0.75, 0.08, 200))), -160 - 15 + 360)
    }

    /// What the formula looks do to the ring every city is judged on.
    private var ring: [SIMD3<Double>] {
        stride(from: 0.0, to: 360, by: 15).flatMap { degrees in
            [oklch(0.45, 0.08, degrees), oklch(0.6, 0.1, degrees), oklch(0.75, 0.08, degrees)]
        }.filter { $0.min() >= 0 && $0.max() <= 1 }
    }

    func testFormulaCitiesAreAllDifferent() throws {
        // Comic and sketch differ in their drawing, not in their recipes.
        let cities = CameraLUTRecipe.table.filter { $0.value.replacesCube && CameraLUTFinish.finish(forIdentifier: $0.key)?.stylize == nil }
        let outputs = cities.mapValues { recipe in ring.map { recipe.evaluate(sRGB: $0) } }
        let names = outputs.keys.sorted()
        for (i, a) in names.enumerated() {
            for b in names[(i + 1)...] {
                let distance = zip(outputs[a]!, outputs[b]!).map { x, y in
                    let d = x - y
                    return (d * d).sum().squareRoot()
                }.reduce(0, +) / Double(ring.count)
                XCTAssertGreaterThan(distance, 0.06, "\(a) and \(b)")
            }
        }
    }

    func testFormulaCitiesKeepTonesInOrder() throws {
        for (id, recipe) in CameraLUTRecipe.table where recipe.replacesCube && recipe.lightnessFlip == 0 {
            var previous = -Double.infinity
            for level in stride(from: 0.0, through: 1, by: 0.05) {
                let grey = recipe.evaluate(linear: [level, level, level])
                let value = 0.2126 * grey.x + 0.7152 * grey.y + 0.0722 * grey.z
                XCTAssertGreaterThan(value + 1e-3, previous, "\(id) at \(level)")
                previous = value
            }
        }
    }

    func testMergedLooksLeadToLooksThatExist() {
        let files = Set(CameraLUTPresets.cities.map { "shotguide-" + $0.file })
        for (old, new) in CameraLUTPresets.merged {
            XCTAssertFalse(files.contains(old))
            XCTAssertTrue(files.contains(new))
            XCTAssertEqual(CameraLUTPresets.currentIdentifier(old), new)
        }
        XCTAssertEqual(CameraLUTPresets.currentIdentifier("shotguide-summer_platform"), "shotguide-summer_platform")
    }

    // RELLUT1123 (LUTNOCN1031): the two renamed looks lead to their new files, which load under the same names, and no
    // identifier left in the list names a Chinese city.
    func testRenamedLooksLeadToTheirNewIdentifiersAndLoad() throws {
        XCTAssertEqual(CameraLUTPresets.currentIdentifier("shotguide-hong_kong_street"), "shotguide-tokyo_street")
        XCTAssertEqual(CameraLUTPresets.currentIdentifier("shotguide-hong_kong_90s"), "shotguide-hanoi_90s")
        let files = Set(CameraLUTPresets.cities.map { "shotguide-" + $0.file })
        for (old, new) in CameraLUTPresets.renamed {
            XCTAssertFalse(files.contains(old))
            XCTAssertTrue(files.contains(new))
            XCTAssertNil(CameraLUTPresets.merged[old])
        }
        let banned = ["hong_kong", "hongkong", "macau", "macao", "beijing", "shanghai", "shenzhen", "guangzhou", "chengdu", "hangzhou"]
        for file in CameraLUTPresets.cities.map(\.file) {
            for city in banned { XCTAssertFalse(file.contains(city), file) }
        }
        let cubes = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("ShotGuide/LUTs", isDirectory: true)
        let looks = try CameraLUTPresets.load(cubesIn: cubes)
        XCTAssertEqual(looks.first { $0.descriptor.identifier == "shotguide-tokyo_street" }?.descriptor.name, "Tokyo")
        XCTAssertEqual(looks.first { $0.descriptor.identifier == "shotguide-hanoi_90s" }?.descriptor.name, "Hanoi")
        XCTAssertEqual(looks.first { $0.descriptor.identifier == "shotguide-hanoi_90s" }?.title, "Hanoi")
        XCTAssertEqual(CameraLUTPresets.flag(forIdentifier: "shotguide-hanoi_90s"), "🇻🇳")
        XCTAssertEqual(CameraLUTPresets.group(forIdentifier: "shotguide-tokyo_street"), "Cinematic")
        XCTAssertNotNil(CameraLUTFinish.finish(forIdentifier: "shotguide-tokyo_street"))
        XCTAssertNotNil(CameraLUTFinish.finish(forIdentifier: "shotguide-hanoi_90s"))
    }

    func testGroupsCoverEveryCityInListOrderAndEachHasAFew() throws {
        let inGroups = CameraLUTPresets.groups.flatMap(\.files)
        XCTAssertEqual(inGroups, CameraLUTPresets.cities.map(\.file))
        XCTAssertEqual(Set(inGroups).count, inGroups.count)
        for group in CameraLUTPresets.groups { XCTAssertGreaterThanOrEqual(group.files.count, 3, group.name) }
    }

    func testFormulaCitiesOutsideTheFaceGuardLeaveSkinAlone() throws {
        // CameraLUTFaceGuard lists the looks that move the Monk tones by 9 a*b* units or more, and leaves out
        // the ones whose whole point is the face sharing the treatment.
        let treatment = ["shotguide-vienna_duotone", "shotguide-budapest_bleach", "shotguide-las_vegas_flip",
                         "shotguide-athens_white", "shotguide-edinburgh_black", "shotguide-london_grey",   // LUTSTEP1111: black and white
                         "shotguide-tromso_night"]   // NIGHT1111: at night the face goes dark and blue with everything else
        let monk: [SIMD3<Double>] = [[0.92, 0.84, 0.77], [0.90, 0.80, 0.70], [0.93, 0.82, 0.63], [0.82, 0.70, 0.49], [0.68, 0.51, 0.30],
                                     [0.35, 0.21, 0.09], [0.22, 0.11, 0.06], [0.12, 0.05, 0.03], [0.04, 0.03, 0.02], [0.02, 0.02, 0.01]]
        for (id, recipe) in CameraLUTRecipe.table
        where recipe.replacesCube && CameraLUTFaceGuard.strength(forIdentifier: id) == nil && !treatment.contains(id) {
            for tone in monk {
                let out = recipe.evaluate(linear: tone)
                let shift = plane(out) - plane(tone)
                XCTAssertLessThan((shift * shift).sum().squareRoot(), 0.035, "\(id) on \(tone)")
            }
        }
    }

    func testLasVegasKeepsPrimariesAndEveryStrengthKeepsItsRange() throws {
        let vegas = try XCTUnwrap(CameraLUTRecipe.recipe(forIdentifier: "shotguide-las_vegas_flip"))
        let red = oklch(0.55, 0.16, 29), grey = SIMD3<Double>(0.8, 0.8, 0.8)
        let kept = vegas.evaluate(linear: red)
        XCTAssertEqual(kept.x, red.x, accuracy: 0.02)
        XCTAssertLessThan(vegas.evaluate(linear: grey).x, 0.1)
        // A mix with the inverted picture would reach grey at 5. Here black stays black and something reaches white.
        for level in 1...9 {
            var darkest = Double.infinity, brightest = -Double.infinity
            for step in stride(from: 0.0, through: 1, by: 0.02) {
                let tone = step * step * step   // even in lightness, so the tone that turns white is sampled
                let value = vegas.evaluate(linear: [tone, tone, tone], amount: Double(level) / 10).y
                darkest = min(darkest, value)
                brightest = max(brightest, value)
            }
            XCTAssertLessThan(darkest, 0.03, "strength \(level)")
            XCTAssertGreaterThan(brightest, 0.75, "strength \(level)")
        }
    }

    func testChromaDensityDarkensColourAndLeavesGrey() {
        let recipe = CameraLUTRecipe(chromaDensity: 0.5)
        let vivid = oklch(0.6, 0.12, 60)
        XCTAssertLessThan(recipe.evaluate(linear: vivid).sum(), vivid.sum())
        XCTAssertEqual(recipe.evaluate(linear: [0.3, 0.3, 0.3]).x, 0.3, accuracy: 0.001)
    }

    func testLightnessFlipTurnsToneOverAndKeepsHue() {
        let recipe = CameraLUTRecipe(lightnessFlip: 1)
        XCTAssertLessThan(recipe.evaluate(linear: [1, 1, 1]).x, 0.001)
        XCTAssertGreaterThan(recipe.evaluate(linear: [0, 0, 0]).x, 0.9)
        XCTAssertEqual(hue(recipe.evaluate(linear: oklch(0.45, 0.06, 200))), 200 - 360, accuracy: 1)
    }

    func testEverydayCitiesKeepColoursInTheirFamily() throws {
        // User: too distorted. Only Bali and Las Vegas may leave a colour's family behind.
        let exempt = ["shotguide-bali_infrared", "shotguide-las_vegas_flip", "shotguide-vienna_duotone",
                      "shotguide-marseille_fold"]   // LUTSTEP1111: the fold moves blue into another family on purpose
        for (id, recipe) in CameraLUTRecipe.table where recipe.replacesCube && !exempt.contains(id) && recipe.baseChroma > 0 {
            for degrees in stride(from: 0.0, to: 360, by: 6) {
                let colour = oklch(0.65, 0.09, degrees)
                guard colour.min() >= 0, colour.max() <= 1 else { continue }
                let turned = abs(remainder(hue(recipe.evaluate(linear: colour)) - hue(colour), 360))
                XCTAssertLessThan(turned, 75, "\(id) at \(degrees)")
            }
        }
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
        XCTAssertEqual(recipe.attractors, 0)
        XCTAssertEqual(recipe.shadowTint, 0)
    }

    func testSoftGlowChangesOnlyTheFace() {
        let canvas = CGRect(x: 0, y: 0, width: 400, height: 400)
        let flat = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: canvas)
        let edge = CIImage(color: CIColor(red: 0.2, green: 0.2, blue: 0.2)).cropped(to: CGRect(x: 200, y: 0, width: 200, height: 400))
        let scene = edge.composited(over: flat)
        let face = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        let out = CameraLUTFaceGuard.softGlow(scene, strength: 0.4, faces: [face], canvas: canvas)
        func value(_ image: CIImage, _ x: CGFloat, _ y: CGFloat) -> Float {
            var p = [Float](repeating: 0, count: 4)
            context.render(image, toBitmap: &p, rowBytes: 16, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBAf,
                           colorSpace: linear)
            return p[0]
        }
        XCTAssertEqual(out.extent, canvas)
        XCTAssertGreaterThan(value(out, 150, 200), value(scene, 150, 200))                 // brighter on the face
        XCTAssertGreaterThan(value(out, 203, 200), value(scene, 203, 200))                 // the edge softens
        XCTAssertEqual(value(out, 5, 5), value(scene, 5, 5), accuracy: 0.001)              // nothing outside
        XCTAssertEqual(value(out, 395, 395), value(scene, 395, 395), accuracy: 0.001)
        XCTAssertNil(CameraLUTFaceGuard.softGlow(forIdentifier: "shotguide-oslo_fjord"))
    }

    func testSmoothingRemovesFineLinesAndKeepsStrongEdges() {
        let canvas = CGRect(x: 0, y: 0, width: 400, height: 400)
        let skin = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: canvas)
        let wrinkle = CIImage(color: CIColor(red: 0.46, green: 0.46, blue: 0.46)).cropped(to: CGRect(x: 120, y: 240, width: 160, height: 2))
        let eye = CIImage(color: CIColor(red: 0.03, green: 0.03, blue: 0.03)).cropped(to: CGRect(x: 180, y: 170, width: 40, height: 10))
        let scene = eye.composited(over: wrinkle.composited(over: skin))
        let out = CameraLUTFaceGuard.softGlow(scene, strength: 0.4, faces: [CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)], canvas: canvas)
        func value(_ image: CIImage, _ x: CGFloat, _ y: CGFloat) -> Float {
            var p = [Float](repeating: 0, count: 4)
            context.render(image, toBitmap: &p, rowBytes: 16, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBAf,
                           colorSpace: linear)
            return p[0]
        }
        let line = value(out, 200, 241), around = value(out, 200, 256)
        XCTAssertLessThan(around - line, (value(scene, 200, 256) - value(scene, 200, 241)) * 0.7)   // the line fades, some texture stays
        XCTAssertLessThan(value(out, 200, 175), around * 0.5)                                       // the eye stays dark
    }

    func testSharedPresetsLoadWithFlagsAndNoChineseCities() throws {
        let cubes = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("ShotGuide/LUTs", isDirectory: true)
        let looks = try CameraLUTPresets.load(cubesIn: cubes)
        XCTAssertEqual(looks.first?.descriptor.identifier, "identity")
        XCTAssertEqual(looks[1].descriptor.name, "Seoul")
        XCTAssertEqual(looks.last?.descriptor.identifier, CameraLUTRecipe.customIdentifier)
        for look in looks.dropFirst().dropLast() {
            XCTAssertNotNil(CameraLUTPresets.flag(forIdentifier: look.descriptor.identifier), look.descriptor.name)
            XCTAssertNotNil(CameraLUTPresets.group(forIdentifier: look.descriptor.identifier), look.descriptor.name)
        }
        let names = Set(looks.map(\.descriptor.name))
        for city in ["Hong Kong", "Macau", "Beijing", "Shanghai", "Shenzhen", "Guangzhou", "Chengdu"] {
            XCTAssertFalse(names.contains(city))
        }
    }

    // CURVE1120: the hand-drawn curve passes through its points, keeps black and white, and is off when it is all zero.
    func testToneCurvePassesThroughItsPointsAndKeepsTheEnds() throws {
        let values = [0.1, 0, -0.05, 0.2, 0, 0, -0.1]
        for (i, value) in values.enumerated() {
            XCTAssertEqual(CameraLUTRecipe.curveMove(Double(i + 1) / 8, values: values), value, accuracy: 1e-9)
        }
        XCTAssertEqual(CameraLUTRecipe.curveMove(0, values: values), 0)
        XCTAssertEqual(CameraLUTRecipe.curveMove(1, values: values), 0)
        // Between two points the move eases from one to the other.
        let between = CameraLUTRecipe.curveMove(0.4375, values: values)
        XCTAssertGreaterThan(between, -0.05)
        XCTAssertLessThan(between, 0.2)
        var recipe = CameraLUTRecipe()
        recipe.toneCurve = [0, 0, 0]
        XCTAssertTrue(recipe.isIdentity)
        recipe.toneCurve = [0, 0, 0.2, 9, .nan]
        XCTAssertFalse(recipe.isIdentity)
        XCTAssertEqual(recipe.curveValues, [0, 0, 0.2, CameraLUTRecipe.curveLimit, 0, 0, 0])
        let grey = SIMD3<Double>(0.18, 0.18, 0.18)
        XCTAssertGreaterThan(recipe.evaluate(linear: grey).x, grey.x, "a raised middle brightens mid grey")
        XCTAssertEqual(recipe.evaluate(linear: .zero).x, 0, accuracy: 1e-6, "black stays")
        recipe.toneCurve = [0, 0.1, -0.2]
        let data = try JSONEncoder().encode(recipe)
        XCTAssertEqual(try JSONDecoder().decode(CameraLUTRecipe.self, from: data).toneCurve, [0, 0.1, -0.2])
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
        // FACEGLOW1102: Seoul with its face glow, against the same look without it.
        if let text = try? String(contentsOfFile: "\(luts)/summer_platform.cube", encoding: .utf8) {
            let seoul = try CubeLUTParser().parse(text, identifier: "shotguide-summer_platform", name: "Seoul", source: .builtIn)
            let plain = try CubeLUTParser().parse(text, identifier: "plain-seoul", name: "Seoul", source: .builtIn)
            let faces = CameraFaceRegionDetector.detect(in: small)
            try context.writePNGRepresentation(of: CameraLUTRenderer().filteredImage(small, lut: plain, intensity: 1, colorContract: contract),
                                               to: URL(fileURLWithPath: "\(out)/seoul_plain.png"), format: .RGBA8, colorSpace: sRGB)
            try context.writePNGRepresentation(of: CameraLUTRenderer().filteredImage(small, lut: seoul, intensity: 1, colorContract: contract,
                                                                                     canvas: small.extent, faces: faces),
                                               to: URL(fileURLWithPath: "\(out)/seoul_glow.png"), format: .RGBA8, colorSpace: sRGB)
        }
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

final class CameraLUTRecipeBlackTests: XCTestCase {
    /// CORRUPT1105: `atan(0, 0)` is NaN on the iPhone GPU, and the longer kernel asked for it at pure black.
    /// The Mac GPU passes either way, so this guards the contract; `-ShotGuideUITestLiveLUTBakeStress` proves it on a device.
    func testCORRUPT1105EveryLookStaysFiniteAtBlack() throws {
        let working = try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        let context = CIContext(options: [.workingColorSpace: working])
        let values: [Float] = [0, 0, 0, 1, 0.0001, 0.0001, 0.0001, 1, 0.5, 0.5, 0.5, 1]
        let image = CIImage(bitmapData: values.withUnsafeBytes { Data($0) }, bytesPerRow: 48,
                            size: CGSize(width: 3, height: 1), format: .RGBAf, colorSpace: working)
        var broken: [String] = []
        for (identifier, recipe) in CameraLUTRecipe.table.sorted(by: { $0.key < $1.key }) {
            var out = [Float](repeating: 0, count: 12)
            out.withUnsafeMutableBytes {
                context.render(recipe.apply(to: image, amount: 1), toBitmap: $0.baseAddress!, rowBytes: 48,
                               bounds: image.extent, format: .RGBAf, colorSpace: working)
            }
            if out.contains(where: { !$0.isFinite }) { broken.append(identifier) }
        }
        XCTAssertEqual(broken, [])
    }
}
