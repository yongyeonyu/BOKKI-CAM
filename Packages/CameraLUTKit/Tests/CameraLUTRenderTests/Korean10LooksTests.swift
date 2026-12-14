import CameraLUTCore
import Foundation
import XCTest
@testable import CameraLUTRender

/// KR10-2114 (비야 브리지 20261208-2114): Korean 10 formula-only looks validation & metrics.
final class Korean10LooksTests: XCTestCase {
    private static let korean10: [(file: String, name: String, group: String)] = [
        ("jeonju_table", "Jeonju", "Clean"),
        ("gangneung_airy", "Gangneung", "Clean"),
        ("geoje_warmth", "Geoje", "Warm"),
        ("suncheon_sunset", "Suncheon", "Warm"),
        ("mokpo_moonlit", "Mokpo", "Cinematic"),
        ("gyeongju_film", "Gyeongju", "Cinematic"),
        ("yeosu_youth", "Yeosu", "Cinematic"),
        ("gunsan_vintage", "Gunsan", "Cinematic"),
        ("chuncheon_calm", "Chuncheon", "Cool"),
        ("pohang_dawn", "Pohang", "Cool")
    ]

    func testKorean10RecipesAreValidNonIdentityAndRoundTrip() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        for entry in Self.korean10 {
            let id = "shotguide-\(entry.file)"
            let recipe = try XCTUnwrap(CameraLUTRecipe.recipe(forIdentifier: id), "Missing recipe for \(id)")
            XCTAssertFalse(recipe.isIdentity, "\(id) must not be identity")
            XCTAssertTrue(recipe.replacesCube, "\(id) must be formula-only (replacesCube)")
            XCTAssertLessThanOrEqual(recipe.bands.count, CameraLUTRecipe.maximumBands, "\(id) exceeds maximumBands")
            XCTAssertFalse(CameraLUTPresets.isPhotoOnly(id), "\(id) must support video")
            XCTAssertEqual(CameraLUTPresets.flag(forIdentifier: id), "🇰🇷", "\(id) flag")
            XCTAssertEqual(CameraLUTPresets.group(forIdentifier: id), entry.group, "\(id) group")
            XCTAssertNotNil(CameraLUTFinish.finish(forIdentifier: id), "Missing finish for \(id)")

            let data = try encoder.encode(recipe)
            let decoded = try decoder.decode(CameraLUTRecipe.self, from: data)
            XCTAssertEqual(decoded, recipe, "\(id) Codable round-trip mismatch")
        }
    }

    func testKorean10SkinProtectionAndGroupSeparationMetrics() throws {
        // Representative sRGB skin swatches (light to medium-deep warm skin tones).
        let skinSwatches: [SIMD3<Double>] = [
            SIMD3(0.87, 0.72, 0.63),
            SIMD3(0.78, 0.60, 0.49),
            SIMD3(0.67, 0.48, 0.37),
            SIMD3(0.55, 0.38, 0.28)
        ]

        for entry in Self.korean10 {
            let id = "shotguide-\(entry.file)"
            let recipe = try XCTUnwrap(CameraLUTRecipe.recipe(forIdentifier: id))
            var maxHueShiftDeg = 0.0
            var maxChromaRatio = 0.0
            for swatch in skinSwatches {
                let before = Self.sRGBToOKLCh(swatch)
                let afterRGB = recipe.evaluate(sRGB: swatch, amount: 1.0)
                let after = Self.sRGBToOKLCh(afterRGB)
                var dh = abs(after.h - before.h)
                if dh > 180 { dh = 360 - dh }
                let ratio = before.C > 1e-5 ? after.C / before.C : 1.0
                maxHueShiftDeg = max(maxHueShiftDeg, dh)
                maxChromaRatio = max(maxChromaRatio, ratio)
            }
            print(String(format: "KR10_SKIN %@ maxHueShift=%.2fdeg maxChromaRatio=%.3fx",
                         entry.name, maxHueShiftDeg, maxChromaRatio))
            XCTAssertLessThanOrEqual(maxHueShiftDeg, 8.0, "\(entry.name) skin hue shift \(maxHueShiftDeg) > 8°")
            XCTAssertLessThanOrEqual(maxChromaRatio, 1.15, "\(entry.name) skin chroma ratio \(maxChromaRatio) > 1.15x")
        }

        // Measure mean OKLab distance × 100 against same-group bundled looks on a 7³ sRGB grid.
        let lutsURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // CameraLUTRenderTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // CameraLUTKit
            .deletingLastPathComponent() // Packages
            .deletingLastPathComponent() // repo root
            .appendingPathComponent("ShotGuide/LUTs", isDirectory: true)
        let loaded = CameraLUTPresets.load(cubesIn: lutsURL, onSkipped: nil)
        let byID = Dictionary(uniqueKeysWithValues: loaded.map { ($0.descriptor.identifier, $0) })

        var grid: [SIMD3<Double>] = []
        for r in 0..<7 {
            for g in 0..<7 {
                for b in 0..<7 {
                    grid.append(SIMD3(Double(r), Double(g), Double(b)) / 6.0)
                }
            }
        }

        func evalOKLab(id: String) -> [SIMD3<Double>] {
            let recipe = CameraLUTRecipe.recipe(forIdentifier: id)
            let cube = byID[id]
            return grid.map { srgb in
                let out: SIMD3<Double>
                if let recipe, recipe.replacesCube {
                    out = recipe.evaluate(sRGB: srgb, amount: 1.0)
                } else if let cube {
                    let c = Self.sampleCube(cube, sRGB: srgb)
                    out = recipe?.evaluate(sRGB: c, amount: 1.0) ?? c
                } else {
                    out = srgb
                }
                return Self.sRGBToOKLab(out)
            }
        }

        var cache: [String: [SIMD3<Double>]] = [:]
        func labs(_ id: String) -> [SIMD3<Double>] {
            if let existing = cache[id] { return existing }
            let computed = evalOKLab(id: id)
            cache[id] = computed
            return computed
        }

        for entry in Self.korean10 {
            let id = "shotguide-\(entry.file)"
            let myLab = labs(id)
            let groupFiles = CameraLUTPresets.groups.first(where: { $0.name == entry.group })?.files ?? []
            var nearestName = ""
            var nearestDist = Double.greatestFiniteMagnitude
            for otherFile in groupFiles where otherFile != entry.file {
                let otherID = "shotguide-\(otherFile)"
                let otherLab = labs(otherID)
                var sum = 0.0
                for i in 0..<myLab.count {
                    let d = myLab[i] - otherLab[i]
                    sum += sqrt(d.x * d.x + d.y * d.y + d.z * d.z)
                }
                let mean100 = (sum / Double(myLab.count)) * 100.0
                if mean100 < nearestDist {
                    nearestDist = mean100
                    nearestName = otherFile
                }
            }
            print(String(format: "KR10_DIST %@ (%@) nearest=%@ oklab100=%.2f",
                         entry.name, entry.group, nearestName, nearestDist))
            XCTAssertGreaterThanOrEqual(nearestDist, 3.0, "\(entry.name) too close to \(nearestName): \(nearestDist)")
        }
    }

    private static func sampleCube(_ cube: CubeLUT, sRGB: SIMD3<Double>) -> SIMD3<Double> {
        let n = cube.descriptor.size
        guard n > 1 else { return sRGB }
        let fx = min(max(sRGB.x, 0), 1) * Double(n - 1)
        let fy = min(max(sRGB.y, 0), 1) * Double(n - 1)
        let fz = min(max(sRGB.z, 0), 1) * Double(n - 1)
        let x0 = min(Int(fx), n - 2), y0 = min(Int(fy), n - 2), z0 = min(Int(fz), n - 2)
        let tx = fx - Double(x0), ty = fy - Double(y0), tz = fz - Double(z0)
        func at(_ x: Int, _ y: Int, _ z: Int) -> SIMD3<Double> {
            let v = cube.values[x + y * n + z * n * n]
            return SIMD3(Double(v.red), Double(v.green), Double(v.blue))
        }
        let c00 = at(x0, y0, z0) * (1 - tx) + at(x0 + 1, y0, z0) * tx
        let c10 = at(x0, y0 + 1, z0) * (1 - tx) + at(x0 + 1, y0 + 1, z0) * tx
        let c01 = at(x0, y0, z0 + 1) * (1 - tx) + at(x0 + 1, y0, z0 + 1) * tx
        let c11 = at(x0, y0 + 1, z0 + 1) * (1 - tx) + at(x0 + 1, y0 + 1, z0 + 1) * tx
        let c0 = c00 * (1 - ty) + c10 * ty
        let c1 = c01 * (1 - ty) + c11 * ty
        return c0 * (1 - tz) + c1 * tz
    }

    private static func sRGBToLinear(_ c: Double) -> Double {
        let clamped = min(max(c, 0), 1)
        return clamped <= 0.04045 ? clamped / 12.92 : pow((clamped + 0.055) / 1.055, 2.4)
    }

    private static func sRGBToOKLab(_ srgb: SIMD3<Double>) -> SIMD3<Double> {
        let r = sRGBToLinear(srgb.x), g = sRGBToLinear(srgb.y), b = sRGBToLinear(srgb.z)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return SIMD3(
            0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        )
    }

    private static func sRGBToOKLCh(_ srgb: SIMD3<Double>) -> (L: Double, C: Double, h: Double) {
        let lab = sRGBToOKLab(srgb)
        let C = hypot(lab.y, lab.z)
        var h = atan2(lab.z, lab.y) * 180.0 / .pi
        if h < 0 { h += 360 }
        return (lab.x, C, h)
    }
}
