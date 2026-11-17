import CameraLUTCore
@testable import CameraLUTRender
import XCTest

/// PERF1117: the bundled `.cubebin` files carry what the text cubes in `ShotGuide/LUTSources` carry.
final class CubeLUTBinaryTests: XCTestCase {
    private var shotGuide: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("ShotGuide", isDirectory: true)
    }

    private func files(_ folder: String, _ ext: String) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: shotGuide.appendingPathComponent(folder), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == ext }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func testEveryTextCubeHasAMatchingBinaryAndNothingElse() throws {
        let text = try files("LUTSources", "cube").map { $0.deletingPathExtension().lastPathComponent }
        let packed = try files("LUTs", CubeLUTBinary.fileExtension).map { $0.deletingPathExtension().lastPathComponent }
        XCTAssertGreaterThan(text.count, 20)
        XCTAssertEqual(text, packed, "run Scripts/build_cubebin.py")
        XCTAssertTrue(try files("LUTs", "cube").isEmpty, "text cubes belong in LUTSources, not in the bundle folder")
    }

    /// What the renderer receives (`prepare`) is byte for byte what the text cube gives.
    func testPreparedBytesEqualTheTextCubesForEveryLook() throws {
        for url in try files("LUTSources", "cube") {
            let name = url.deletingPathExtension().lastPathComponent
            let text = try CubeLUTParser().parse(try String(contentsOf: url, encoding: .utf8),
                                                 identifier: "shotguide-\(name)", name: name, source: .builtIn)
            let packed = try CubeLUTBinary.decode(
                try Data(contentsOf: shotGuide.appendingPathComponent("LUTs/\(name).cubebin")),
                identifier: "shotguide-\(name)", name: name, source: .builtIn)
            XCTAssertEqual(packed.descriptor, text.descriptor, name)
            XCTAssertEqual(packed.title, text.title, name)
            XCTAssertEqual(try CameraLUTRenderer().prepare(packed).rgbaFloatData,
                           try CameraLUTRenderer().prepare(text).rgbaFloatData, name)
        }
    }

    /// The renderer's input is what it was before values were stored as Float: `Float(Double(text))`, worked out here
    /// straight from the file text without the parser.
    func testPreparedBytesEqualTheOriginalDoubleThenFloatConversion() throws {
        for url in try files("LUTSources", "cube") {
            let name = url.deletingPathExtension().lastPathComponent
            var expected = [Float]()
            for line in try String(contentsOf: url, encoding: .utf8).split(whereSeparator: \.isNewline) {
                let parts = line.split(separator: " ")
                guard parts.count == 3, let r = Double(parts[0]), let g = Double(parts[1]), let b = Double(parts[2]) else { continue }
                expected += [Float(r), Float(g), Float(b), 1]
            }
            let packed = try CubeLUTBinary.decode(
                try Data(contentsOf: shotGuide.appendingPathComponent("LUTs/\(name).cubebin")),
                identifier: "shotguide-\(name)", name: name, source: .builtIn)
            XCTAssertEqual(try CameraLUTRenderer().prepare(packed).rgbaFloatData, expected.withUnsafeBytes { Data($0) }, name)
        }
    }

    func testRoundTripAndBadFilesAreRefused() throws {
        let cube = LUTCatalog.identity3D(size: 5, identifier: "a", name: "A")
        let data = CubeLUTBinary.encode(cube)
        XCTAssertEqual(try CubeLUTBinary.decode(data, identifier: "a", name: "A", source: .builtIn).values, cube.values)
        XCTAssertThrowsError(try CubeLUTBinary.decode(data.dropLast(), identifier: "a", name: "A", source: .builtIn))
        XCTAssertThrowsError(try CubeLUTBinary.decode(Data("LUT_3D_SIZE 2\n".utf8), identifier: "a", name: "A", source: .builtIn))
    }
}
