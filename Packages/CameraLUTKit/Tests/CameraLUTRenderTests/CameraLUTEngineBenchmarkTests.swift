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
        // ENGFILTER1202: a large imported cube (65³, the biggest size BOKKI Filter takes from a user's file).
        for size in [33, 65] {
            var values: [LUTRGBFloat] = []
            values.reserveCapacity(size * size * size)
            let top = Float(size - 1)
            for b in 0..<size { for g in 0..<size { for r in 0..<size {
                values.append(try LUTRGBFloat(red: Float(r) / top, green: Float(g) / top * 0.98, blue: Float(b) / top))
            } } }
            let big = try CubeLUT(descriptor: LUTDescriptor(identifier: "bench\(size)", name: "bench", source: .userImported,
                                                            dimension: .threeD, size: size),
                                  title: nil, domainMinimum: try LUTRGB(red: 0, green: 0, blue: 0),
                                  domainMaximum: try LUTRGB(red: 1, green: 1, blue: 1), values: values)
            report("prepare_\(size)_cold", try median(9) { _ = try CameraLUTRenderer().prepare(big) })
            let kept = CameraLUTRenderer()
            _ = try kept.prepare(big)
            report("prepare_\(size)_cached", try median(9) { _ = try kept.prepare(big) })
            // The value-to-bytes step alone, the old per-value list against the direct fill, in turns.
            var old: [Double] = [], new: [Double] = []
            for _ in 0..<9 {
                var began = ProcessInfo.processInfo.systemUptime
                let floats: [Float] = values.flatMap { (value: LUTRGBFloat) -> [Float] in [value.red, value.green, value.blue, 1] }
                sink &+= floats.withUnsafeBytes { Data($0) }.count
                old.append((ProcessInfo.processInfo.systemUptime - began) * 1_000)
                began = ProcessInfo.processInfo.systemUptime
                sink &+= CameraLUTRenderer.rgbaFloatData(values).count
                new.append((ProcessInfo.processInfo.systemUptime - began) * 1_000)
            }
            report("prepare_\(size)_bytes_old_flatmap", old.sorted()[4])
            report("prepare_\(size)_bytes_direct", new.sorted()[4])
        }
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

    // MARK: - RAWSTACK1122: one developed frame against a three-frame stack

    private var linear: CGColorSpace { CGColorSpace(name: CGColorSpace.extendedLinearSRGB)! }

    /// Megabytes the process holds now and the most it has held so far.
    private func footprint() -> (now: Double, peak: Double) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return (0, 0) }
        return (Double(info.phys_footprint) / 1_048_576, Double(info.ledger_phys_footprint_peak) / 1_048_576)
    }

    /// Renders into a 16-bit float buffer, as the Metal develop hands a frame over.
    private func materialised(_ image: CIImage, extent: CGRect) throws -> CIImage {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(
            kCFAllocatorDefault, Int(extent.width), Int(extent.height), kCVPixelFormatType_64RGBAHalf,
            [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &buffer)
        let target = try XCTUnwrap(buffer)
        CameraRawBurstStacker.context.render(image, to: target, bounds: extent, colorSpace: linear)
        return CIImage(cvPixelBuffer: target, options: [.colorSpace: linear])
    }

    /// A textured 12 MP scene with its own noise per frame, moved by `shift` pixels.
    private func syntheticFrame(_ index: Int, shift: CGVector, extent: CGRect) throws -> CIImage {
        // The generator's alpha is random too; made opaque first, or the matrix divides by it.
        let noise = try XCTUnwrap(CIFilter(name: "CIRandomGenerator")?.outputImage)
            .settingAlphaOne(in: CGRect(x: -100_000, y: -100_000, width: 200_000, height: 200_000))
        let texture = noise.transformed(by: CGAffineTransform(scaleX: 24, y: 24))
            .transformed(by: CGAffineTransform(translationX: shift.dx, y: shift.dy))
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0.45, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0.4, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0.35, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: 0.08, y: 0.08, z: 0.08, w: 1)
            ])
        let grain = noise.transformed(by: CGAffineTransform(translationX: CGFloat(index * 517 + 13), y: CGFloat(index * 911 + 7)))
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0.04, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0.04, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0.04, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: -0.02, y: -0.02, z: -0.02, w: 1)
            ])
        let frame = texture.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: grain])
        return try materialised(frame.cropped(to: extent).settingAlphaOne(in: extent), extent: extent)
    }

    func testStack12MP() throws {
        let extent = CGRect(x: 0, y: 0, width: 4032, height: 3024)
        let shifts = [CGVector.zero, CGVector(dx: 5, dy: -3), CGVector(dx: -4, dy: 6)]
        let frames = try shifts.enumerated().map { RawBurstFrame(image: try syntheticFrame($0.offset, shift: $0.element, extent: extent)) }
        let before = footprint()
        report("single_12mp_rolloff", try median(5) {
            try autoreleasepool { _ = try materialised(CameraFilmRolloff.apply(to: frames[0].image, strength: 0.5), extent: extent) }
        })
        var offsets: [CGVector] = []
        report("stack3_12mp_align_merge_rolloff", try median(5) {
            try autoreleasepool {
                let stacked = try XCTUnwrap(CameraRawBurstStacker.stack(frames))
                offsets = stacked.offsets
                XCTAssertEqual(stacked.mergedFrameCount, 3)
                _ = try materialised(CameraFilmRolloff.apply(to: stacked.image, strength: 0.5), extent: extent)
            }
        })
        report("stack3_12mp_merge_only", try median(5) {
            try autoreleasepool {
                let stacked = try XCTUnwrap(CameraRawBurstStacker.stack(frames, options: .init(aligns: false)))
                _ = try materialised(CameraFilmRolloff.apply(to: stacked.image, strength: 0.5), extent: extent)
            }
        })
        let after = footprint()
        XCTAssertEqual(offsets, [.zero, CGVector(dx: -5, dy: 3), CGVector(dx: 4, dy: -6)])
        // The frames really were averaged: the grain of the merge is finer than one frame's.
        let stacked = try XCTUnwrap(CameraRawBurstStacker.stack(frames))
        let still = CGRect(x: 1800, y: 1300, width: 256, height: 256)
        func samples(_ image: CIImage) -> [Float] {
            var values = [Float](repeating: 0, count: 256 * 256 * 4)
            values.withUnsafeMutableBytes {
                CameraRawBurstStacker.context.render(
                    image, toBitmap: $0.baseAddress!, rowBytes: 256 * 16, bounds: still, format: .RGBAf, colorSpace: linear)
            }
            return values
        }
        let merged = samples(stacked.image), single = samples(frames[0].image)
        var change: Float = 0
        for i in merged.indices { change += abs(merged[i] - single[i]) }
        report("stack3_12mp_still_area_change", Double(change) / Double(merged.count) * 1000, "linear_x1000")
        XCTAssertGreaterThan(change / Float(merged.count), 0.001)
        report("stack3_12mp_frames_held", before.now, "MB")
        report("stack3_12mp_peak", after.peak, "MB")
        report("stack3_12mp_peak_over_frames", after.peak - before.now, "MB")
    }

    /// A real DNG three times over (set `BOKKI_SAMPLE_DNG`): decode, demosaic and merge at file size.
    func testStackRealDNG() throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["BOKKI_SAMPLE_DNG"], "set BOKKI_SAMPLE_DNG")
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let debayer = try XCTUnwrap(CameraBayerDebayer.shared)
        let settings = BayerDevelopSettings(exposureEV: 0, highlightRolloff: 0)
        func frame() throws -> CIImage {
            try XCTUnwrap(debayer.linearImage(from: try XCTUnwrap(BayerRawImage(dngData: data)), settings: settings))
        }
        let extent = try frame().extent
        report("real_single_decode_demosaic_rolloff", try median(3) {
            try autoreleasepool { _ = try materialised(CameraFilmRolloff.apply(to: try frame(), strength: 0.5), extent: extent) }
        })
        let before = footprint()
        report("real_stack3_decode_demosaic_merge_rolloff", try median(3) {
            try autoreleasepool {
                let frames = try (0..<3).map { _ in RawBurstFrame(image: try frame()) }
                let stacked = try XCTUnwrap(CameraRawBurstStacker.stack(frames))
                XCTAssertEqual(stacked.mergedFrameCount, 3)
                XCTAssertEqual(stacked.offsets, [.zero, .zero, .zero])
                _ = try materialised(CameraFilmRolloff.apply(to: stacked.image, strength: 0.5), extent: extent)
            }
        })
        report("real_stack3_held_before", before.now, "MB")
        report("real_stack3_peak", footprint().peak, "MB")
    }

    /// Ghost suppression and bad samples at full size: something bright in two frames only, and
    /// infinite speckles, must leave the reference's picture with every value finite. (A frame with
    /// infinite samples may also lose its alignment; it is then left out as a whole, which is the
    /// same picture.)
    func testStack12MPGhostAndBadSamples() throws {
        let extent = CGRect(x: 0, y: 0, width: 4032, height: 3024)
        let reference = try syntheticFrame(0, shift: .zero, extent: extent)
        let object = CIImage(color: CIColor(red: 0.9, green: 0.9, blue: 0.9, colorSpace: linear)!)
        let bad = try XCTUnwrap(CIColorKernel(source: "kernel vec4 bad(__sample s) { return vec4(s.rgb / (s.rgb - s.rgb), 1.0); }"))
        func moved(_ index: Int, objectAt origin: CGPoint) throws -> CIImage {
            let frame = try syntheticFrame(index, shift: .zero, extent: extent)
            let speckle = try XCTUnwrap(bad.apply(extent: extent, arguments: [frame]))
                .cropped(to: CGRect(x: 1000 + index * 40, y: 800, width: 6, height: 6))
            return try materialised(
                speckle.composited(over: object.cropped(to: CGRect(origin: origin, size: CGSize(width: 400, height: 400)))
                    .composited(over: frame)), extent: extent)
        }
        let frames = [reference, try moved(1, objectAt: CGPoint(x: 2000, y: 1500)), try moved(2, objectAt: CGPoint(x: 2100, y: 1560))]
            .map { RawBurstFrame(image: $0) }
        let stacked = try XCTUnwrap(CameraRawBurstStacker.stack(frames))
        func samples(_ image: CIImage, _ rect: CGRect) -> [Float] {
            var values = [Float](repeating: 0, count: Int(rect.width * rect.height) * 4)
            values.withUnsafeMutableBytes {
                CameraRawBurstStacker.context.render(
                    image, toBitmap: $0.baseAddress!, rowBytes: Int(rect.width) * 16, bounds: rect, format: .RGBAf, colorSpace: linear)
            }
            return values
        }
        for rect in [CGRect(x: 1950, y: 1450, width: 640, height: 600), CGRect(x: 960, y: 760, width: 200, height: 100)] {
            let merged = samples(stacked.image, rect), expected = samples(reference, rect)
            XCTAssertTrue(merged.allSatisfy(\.isFinite))
            var worst: Float = 0
            for i in merged.indices { worst = max(worst, abs(merged[i] - expected[i])) }
            XCTAssertLessThan(worst, 0.05, "ghost left in \(rect): merged up to \(merged.max() ?? 0), reference up to \(expected.max() ?? 0)")
            report("stack3_12mp_ghost_residual_\(Int(rect.minX))", Double(worst), "linear")
        }

    }
}
