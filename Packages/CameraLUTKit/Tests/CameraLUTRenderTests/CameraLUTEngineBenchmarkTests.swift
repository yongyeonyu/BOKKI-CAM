import CameraLUTCore
@testable import CameraLUTRender
import CoreImage
import XCTest

/// PERF1117-ENGINE: timing of the engine's launch and render costs. Skipped unless `BOKKI_BENCH=1`, so the
/// ordinary suite does not slow down. Run with `-c release` for numbers close to the app:
/// `BOKKI_BENCH=1 swift test -c release --package-path Packages/CameraLUTKit --filter CameraLUTEngineBenchmarkTests`
final class CameraLUTEngineBenchmarkTests: XCTestCase {
    private var bundledCubes: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("ShotGuide/LUTs", isDirectory: true)
    }

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BOKKI_BENCH"] == "1", "set BOKKI_BENCH=1 to run")
    }

    nonisolated(unsafe) private var sink = 0

    private func median(_ runs: Int, _ work: () throws -> Void) rethrows -> Double {
        var samples: [Double] = []
        for _ in 0..<runs {
            let began = ProcessInfo.processInfo.systemUptime
            try work()
            samples.append((ProcessInfo.processInfo.systemUptime - began) * 1_000)
        }
        return samples.sorted()[0]   // best of N: this Mac is shared and loaded, so the minimum is the least noisy
    }

    private func report(_ name: String, _ value: Double, _ unit: String = "ms") {
        print("BENCH \(name) \(String(format: "%.3f", value)) \(unit)")
    }

    func testLibraryLoad() throws {
        var cubes: [CubeLUT] = []
        report("library_load_all_cores", try median(7) { cubes = CameraLUTPresets.load(cubesIn: bundledCubes, onSkipped: nil) })
        let values = cubes.reduce(0) { $0 + $1.values.count }
        report("library_cube_count", Double(cubes.count), "cubes")
        report("library_values_bytes", Double(values * MemoryLayout<LUTRGBFloat>.stride) / 1_048_576, "MiB")
        let sources = bundledCubes.deletingLastPathComponent().appendingPathComponent("LUTSources", isDirectory: true)
        let url = sources.appendingPathComponent("seoul_film").appendingPathExtension("cube")
        let file = FileManager.default.fileExists(atPath: url.path)
            ? url : try XCTUnwrap(FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
                .first { $0.pathExtension == "cube" })
        let text = try String(contentsOf: file, encoding: .utf8)
        report("parse_one_cube_single_thread", try median(9) { _ = try CubeLUTParser().parse(text, source: .builtIn) })
        let packed = try Data(contentsOf: bundledCubes.appendingPathComponent(file.deletingPathExtension().lastPathComponent)
            .appendingPathExtension(CubeLUTBinary.fileExtension))
        report("decode_one_cubebin", try median(9) { _ = try CubeLUTBinary.decode(packed, identifier: "x", name: "x", source: .builtIn) })
        report("read_one_cube_file", try median(9) { _ = try String(contentsOf: file, encoding: .utf8) })
    }

    func testPrepare() throws {
        let cubes = CameraLUTPresets.load(cubesIn: bundledCubes, onSkipped: nil).filter { $0.descriptor.size > 2 }
        let cube = try XCTUnwrap(cubes.first)
        report("prepare_one_cube_cold", try median(9) { _ = try CameraLUTRenderer().prepare(cube) })
        let renderer = CameraLUTRenderer()
        _ = try renderer.prepare(cube)
        report("prepare_one_cube_cached", try median(9) { _ = try renderer.prepare(cube) })
        report("prepare_all_cubes_cold", try median(5) {
            let fresh = CameraLUTRenderer()
            for cube in cubes { _ = try fresh.prepare(cube) }
        })
    }

    func testRender12MP() throws {
        let cubes = CameraLUTPresets.load(cubesIn: bundledCubes, onSkipped: nil).filter { $0.descriptor.size > 2 }
        let cube = try XCTUnwrap(cubes.first { $0.descriptor.identifier.contains("seoul") } ?? cubes.first)
        let extent = CGRect(x: 0, y: 0, width: 4032, height: 3024)
        let input = CIImage(color: CIColor(red: 0.6, green: 0.4, blue: 0.3)).cropped(to: extent)
            .applyingFilter("CIGaussianGradient", parameters: [:]).cropped(to: extent)
        let context = CIContext(options: [.cacheIntermediates: false])
        let renderer = CameraLUTRenderer(context: context)
        let prepared = try renderer.prepare(cube)
        let space = CGColorSpace(name: CGColorSpace.displayP3)!
        report("render_12mp_\(cube.descriptor.identifier)", try median(5) {
            let output = try renderer.filteredImage(input, lut: cube, intensity: 1, preparedCube: prepared)
            _ = context.createCGImage(output, from: extent, format: .RGBA8, colorSpace: space)
        })
    }
}
