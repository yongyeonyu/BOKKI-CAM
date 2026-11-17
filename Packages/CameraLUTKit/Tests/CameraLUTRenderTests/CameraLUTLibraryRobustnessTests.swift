import CameraLUTCore
@testable import CameraLUTRender
import XCTest

/// One bad bundled cube leaves that look out, not the library; the prepared-cube cache stays small.
final class CameraLUTLibraryRobustnessTests: XCTestCase {
    private var bundledCubes: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("ShotGuide/LUTs", isDirectory: true)
    }

    func testMissingAndCorruptBundledCubesAreSkippedAndReported() throws {
        let complete = CameraLUTPresets.load(cubesIn: bundledCubes, onSkipped: nil)
        XCTAssertTrue(CameraLUTPresets.lastSkippedCubes.isEmpty)
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.copyItem(at: bundledCubes, to: copy)
        defer { try? FileManager.default.removeItem(at: copy) }
        // Two listed looks whose cube is a real file (not a formula that stands in for a missing one).
        let cubes = CameraLUTPresets.cities.map(\.file).filter { file in
            let recipe = CameraLUTRecipe.recipe(forIdentifier: "shotguide-" + file)
            return recipe?.replacesCube != true && recipe?.isStepped != true
        }.map { copy.appendingPathComponent($0).appendingPathExtension("cubebin") }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        XCTAssertGreaterThan(cubes.count, 2)
        try FileManager.default.removeItem(at: cubes[0])
        try Data("LUT_3D_SIZE 33\n0 0 0\n".utf8).write(to: cubes[1])
        var skipped: [String] = []
        let loaded = try XCTUnwrap(try? CameraLUTPresets.load(cubesIn: copy))
        XCTAssertEqual(loaded.count, complete.count - 2)
        XCTAssertEqual(CameraLUTPresets.lastSkippedCubes.count, 2)
        _ = CameraLUTPresets.load(cubesIn: copy) { name, _ in skipped.append(name) }
        XCTAssertEqual(Set(skipped), Set(CameraLUTPresets.lastSkippedCubes.keys))
        XCTAssertEqual(loaded.first?.descriptor.identifier, "identity")
        XCTAssertEqual(loaded.last?.descriptor.identifier, CameraLUTRecipe.customIdentifier)
        _ = CameraLUTPresets.load(cubesIn: bundledCubes, onSkipped: nil)
        XCTAssertTrue(CameraLUTPresets.lastSkippedCubes.isEmpty)
    }

    func testEveryBundledCubeFitsTheImportLimits() throws {
        let sources = bundledCubes.deletingLastPathComponent().appendingPathComponent("LUTSources", isDirectory: true)
        let cubes = try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "cube" }
        for url in cubes {
            let cube = try CubeLUTParser().parse(try String(contentsOf: url, encoding: .utf8))
            XCTAssertLessThanOrEqual(cube.descriptor.size, CubeLUTParser.maximum3DSize, url.lastPathComponent)
        }
    }

    func testPreparedCubeCacheKeepsTheMostRecentlyUsed() throws {
        let renderer = CameraLUTRenderer()
        func cube(_ seed: Int) throws -> CubeLUT {
            var values: [LUTRGBFloat] = []
            for b in 0..<2 { for g in 0..<2 { for r in 0..<2 {
                values.append(try LUTRGBFloat(red: Float(r), green: Float(g), blue: min(1, Float(b) + Float(seed) / 1000)))
            } } }
            return try CubeLUT(descriptor: LUTDescriptor(identifier: "c\(seed)", name: "c", source: .userImported,
                                                         dimension: .threeD, size: 2),
                               title: nil, domainMinimum: try LUTRGB(red: 0, green: 0, blue: 0),
                               domainMaximum: try LUTRGB(red: 1, green: 1, blue: 1), values: values)
        }
        let first = try renderer.prepare(try cube(0))
        for seed in 1..<(CameraLUTRenderer.preparedCubeLimit + 4) {
            _ = try renderer.prepare(try cube(seed))
            _ = try renderer.prepare(try cube(0))   // kept in use, so never evicted
        }
        XCTAssertEqual(renderer.preparedCubeCount, CameraLUTRenderer.preparedCubeLimit)
        XCTAssertEqual(try renderer.prepare(try cube(0)), first)
    }
}
