import CameraLUTCore
import CoreImage
import Foundation
import XCTest
@testable import CameraLUTRender

/// Tuning aid, not a check (LOOKMATCH1114): ranks every look by how close it brings "before" pictures to their
/// "after", then tunes the tone and tint terms of the closest ones toward the reference.
///   LOOK_MATCH_DIR=<folder with before_N.jpg / after_N.jpg> LOOK_CUBES=<ShotGuide/LUTs> LOOK_OUT=<folder>
///   swift test --package-path Packages/CameraLUTKit --filter CameraLookMatchTests
final class CameraLookMatchTests: XCTestCase {
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private let width = 72, height = 108

    private func pixels(_ image: CIImage) -> [SIMD3<Double>] {
        let extent = image.extent
        let scaled = image
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: CGFloat(width) / extent.width, y: CGFloat(height) / extent.height))
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        context.render(scaled, toBitmap: &bytes, rowBytes: width * 4, bounds: CGRect(x: 0, y: 0, width: width, height: height),
                       format: .RGBA8, colorSpace: space)
        return (0..<(width * height)).map { SIMD3(Double(bytes[$0 * 4]), Double(bytes[$0 * 4 + 1]), Double(bytes[$0 * 4 + 2])) / 255 }
    }

    private func oklab(_ c: SIMD3<Double>) -> SIMD3<Double> {
        func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let r = lin(c.x), g = lin(c.y), b = lin(c.z)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return SIMD3(0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                     1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                     0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    /// Mean OKLab distance x 100 between two pictures.
    private func distance(_ a: [SIMD3<Double>], _ b: [SIMD3<Double>]) -> Double {
        var sum = 0.0
        for index in a.indices {
            let d = oklab(a[index]) - oklab(b[index])
            sum += (d * d).sum().squareRoot()
        }
        return sum / Double(a.count) * 100
    }

    private struct Pair { let name: String; let before: CIImage; let small: CIImage; let after: [SIMD3<Double>] }

    func testRanksLooksAndTunesTheClosest() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let folder = environment["LOOK_MATCH_DIR"], let cubes = environment["LOOK_CUBES"], let out = environment["LOOK_OUT"] else {
            throw XCTSkip("Set LOOK_MATCH_DIR, LOOK_CUBES and LOOK_OUT")
        }
        let directory = URL(fileURLWithPath: folder)
        var pairs: [Pair] = []
        for index in 1...9 {
            let before = directory.appendingPathComponent("before_\(index).jpg"), after = directory.appendingPathComponent("after_\(index).jpg")
            guard let b = CIImage(contentsOf: before), let a = CIImage(contentsOf: after) else { continue }
            // The looks are tried on a small copy: only colour is compared, and a search renders it thousands of times.
            let small = b.transformed(by: CGAffineTransform(scaleX: CGFloat(width) / b.extent.width, y: CGFloat(height) / b.extent.height))
            pairs.append(Pair(name: "\(index)", before: b, small: small, after: pixels(a)))
        }
        XCTAssertFalse(pairs.isEmpty)
        let renderer = CameraLUTRenderer(context: context)
        let looks = try CameraLUTPresets.load(cubesIn: URL(fileURLWithPath: cubes))

        func score(_ lut: CubeLUT, intensity: Double = 1) -> Double {
            var total = 0.0
            for pair in pairs {
                let graded = (try? renderer.filteredImage(pair.small, lut: lut, intensity: intensity, includesCorrection: false)) ?? pair.small
                total += distance(pixels(graded), pair.after)
            }
            return total / Double(pairs.count)
        }
        let untouched = pairs.map { distance(pixels($0.small), $0.after) }.reduce(0, +) / Double(pairs.count)
        var ranking: [(name: String, id: String, full: Double, best: Double, amount: Double)] = []
        for lut in looks where lut.descriptor.identifier != "identity" && lut.descriptor.identifier != CameraLUTRecipe.customIdentifier {
            let full = score(lut)
            var best = (full, 1.0)
            for amount in [0.25, 0.5, 0.75] {
                let value = score(lut, intensity: amount)
                if value < best.0 { best = (value, amount) }
            }
            ranking.append((lut.descriptor.name, lut.descriptor.identifier, full, best.0, best.1))
        }
        ranking.sort { $0.best < $1.best }
        var report = String(format: "LOOKMATCH untouched %.2f\n", untouched)
        for row in ranking {
            report += String(format: "LOOKMATCH %-14@ %-34@ at100 %.2f  best %.2f at %.0f%%\n", row.name as NSString, row.id as NSString, row.full, row.best, row.amount * 100)
        }

        // Tuning: the closest looks' own formula (and the plain camera picture) with tone and tint terms searched.
        typealias Term = WritableKeyPath<CameraLUTRecipe, Double>
        let terms: [(String, Term, Double, Double, Double)] = [
            ("exposure", \.exposure, -1.5, 1.5, 0.2), ("contrast", \.contrast, -0.5, 0.5, 0.08),
            ("shadows", \.shadows, -0.3, 0.3, 0.05), ("highlights", \.highlights, -0.3, 0.3, 0.05),
            ("warmth", \.warmth, -0.08, 0.08, 0.012), ("tint", \.tint, -0.08, 0.08, 0.012),
            ("shadowWarmth", \.shadowWarmth, -0.08, 0.08, 0.012), ("highlightWarmth", \.highlightWarmth, -0.08, 0.08, 0.012),
            ("shadowTint", \.shadowTint, -0.08, 0.08, 0.012), ("highlightTint", \.highlightTint, -0.08, 0.08, 0.012),
            ("baseChroma", \.baseChroma, 0.2, 2.0, 0.15)
        ]
        /// `cube` nil tunes the formula alone (the custom slot); a cube look is tuned with its cube in an imported slot.
        func slot(_ cube: CubeLUT?) -> CubeLUT {
            guard let cube else { return try! LUTCatalog.identity3D(size: 2, identifier: CameraLUTRecipe.customIdentifier, name: "Custom") }
            return try! CubeLUT(descriptor: LUTDescriptor(identifier: "user-lookmatch", name: "Tuned", source: cube.descriptor.source,
                                                           dimension: cube.descriptor.dimension, size: cube.descriptor.size),
                                title: cube.title, domainMinimum: cube.domainMinimum, domainMaximum: cube.domainMaximum, values: cube.values)
        }
        func tuned(from start: CameraLUTRecipe, label: String, cube: CubeLUT? = nil) -> (CameraLUTRecipe, Double) {
            let lut = slot(cube)
            func value(_ recipe: CameraLUTRecipe) -> Double {
                CameraLUTRecipe.setUserRecipe(recipe, forIdentifier: lut.descriptor.identifier)
                return score(lut)
            }
            var recipe = start
            recipe.replacesCube = cube == nil
            var best = value(recipe)
            var scale = 1.0
            for _ in 0..<5 {
                for (_, path, low, high, step) in terms {
                    for direction in [1.0, -1.0] {
                        while true {
                            var candidate = recipe
                            candidate[keyPath: path] = min(high, max(low, candidate[keyPath: path] + direction * step * scale))
                            guard candidate[keyPath: path] != recipe[keyPath: path] else { break }
                            let v = value(candidate)
                            guard v < best - 0.002 else { break }
                            recipe = candidate
                            best = v
                        }
                    }
                }
                scale *= 0.5
            }
            CameraLUTRecipe.setUserRecipe(nil, forIdentifier: lut.descriptor.identifier)
            return (recipe, best)
        }
        var candidates: [(String, CameraLUTRecipe, CubeLUT?)] = [("camera", CameraLUTRecipe(replacesCube: true), nil)]
        for row in ranking.prefix(3) {
            guard let look = looks.first(where: { $0.descriptor.identifier == row.id }) else { continue }
            let recipe = CameraLUTRecipe.recipe(forIdentifier: row.id) ?? CameraLUTRecipe()
            guard !recipe.isStepped else { continue }
            candidates.append((row.name, recipe, recipe.replacesCube ? nil : look))
        }
        var results: [(String, CameraLUTRecipe, Double, CubeLUT?)] = []
        for (label, start, cube) in candidates {
            let (recipe, value) = tuned(from: start, label: label, cube: cube)
            results.append((label, recipe, value, cube))
            var line = String(format: "LOOKTUNE from %-12@ -> %.2f :", label as NSString, value)
            for (name, path, _, _, _) in terms where abs(recipe[keyPath: path] - start[keyPath: path]) > 0.0005 {
                line += String(format: " %@ %.3f (was %.3f)", name, recipe[keyPath: path], start[keyPath: path])
            }
            report += line + "\n"
        }
        results.sort { $0.2 < $1.2 }
        print(report)
        try report.write(to: URL(fileURLWithPath: out).appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        for result in results {
            try JSONEncoder().encode(result.1).write(to: URL(fileURLWithPath: out).appendingPathComponent("tuned_\(result.0.replacingOccurrences(of: " ", with: "_")).json"))
        }

        // Pictures to look at: the closest look as shipped, and each tuned candidate.
        func write(_ image: CIImage, _ name: String) throws {
            try context.writeJPEGRepresentation(of: image, to: URL(fileURLWithPath: out).appendingPathComponent(name), colorSpace: space)
        }
        let closest = looks.first { $0.descriptor.identifier == ranking[0].id }!
        for pair in pairs {
            try write(try renderer.filteredImage(pair.before, lut: closest, intensity: ranking[0].amount, includesCorrection: false), "shipped_\(pair.name).jpg")
            for result in results {
                let lut = slot(result.3)
                CameraLUTRecipe.setUserRecipe(result.1, forIdentifier: lut.descriptor.identifier)
                try write(try renderer.filteredImage(pair.before, lut: lut, intensity: 1, includesCorrection: false),
                          "tuned_\(result.0.replacingOccurrences(of: " ", with: "_"))_\(pair.name).jpg")
                CameraLUTRecipe.setUserRecipe(nil, forIdentifier: lut.descriptor.identifier)
            }
        }
    }
}
