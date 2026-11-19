import XCTest
import CameraCore
import CoreImage
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers
@testable import ImagePipeline

// AUDIT1113 (B3): memory of the big merge. The benchmark is opt-in because it renders 45-64 MP canvases:
//   SHOTGUIDE_MERGE_BENCH=1 swift test --package-path ShotGuideCameraKit --filter WideExtendedCompositionMemoryTests/testBenchmark
// Run one case per process (`--filter …/testBenchmark42MP`) so the lifetime peak belongs to that case.
final class WideExtendedCompositionMemoryTests: XCTestCase {

    // MERGEBLK1119: on the phone a budget under the canvas as RGBA8 left everything outside the wide black.
    func testRenderBudgetCoversTheOutputCanvas() {
        // iPhone 11 Pro, 12 MP sources, 5651x7534 canvas: 162 MB as RGBA8; 128 and 160 MB came out black.
        let canvas = 5651 * 7534
        let budget = WideExtendedCompositionCore.renderMemoryTargetMegabytes(
            largestSourcePixels: 4032 * 3024, outputPixels: canvas
        )
        XCTAssertGreaterThanOrEqual(budget, 192)
        XCTAssertGreaterThanOrEqual(Double(budget), Double(canvas) * 4 / 1_048_576)
        // Without an output size it is what it was.
        XCTAssertEqual(WideExtendedCompositionCore.renderMemoryTargetMegabytes(largestSourcePixels: 4032 * 3024), 128)
        XCTAssertEqual(WideExtendedCompositionCore.renderMemoryTargetMegabytes(largestSourcePixels: 8064 * 6048), 187)
    }

    // MARK: Benchmark (opt-in)

    /// iPhone 11 Pro: 12 MP wide + 12 MP ultra-wide, measured ratio 1.93 (ZOOMMEAS1113).
    func testBenchmark42MP() throws {
        try benchmark(name: "iphone11pro_12+12_r1.93", wide: (4032, 3024), ultraWide: (4032, 3024), ratio: 1.93)
    }

    /// 12 MP + 12 MP at the ratio that lands just under the 64 MP ceiling.
    func testBenchmark64MP() throws {
        try benchmark(name: "cap64_12+12_r2.29", wide: (4032, 3024), ultraWide: (4032, 3024), ratio: 2.29)
    }

    /// 48 MP wide + 48 MP ultra-wide (iPhone 18 Pro Max class): the ceiling applies and the wide is resampled.
    func testBenchmark48MPWide() throws {
        try benchmark(name: "48+48_r1.93_capped", wide: (8064, 6048), ultraWide: (8064, 6048), ratio: 1.93)
    }

    /// Full-size iPhone 11 Pro take: the composite before and after AUDIT1113. At this size the full-resolution
    /// maps blur by ~500 px, where Core Image's own blur is no longer exact, so the difference is printed, not
    /// held to the medium test's tolerance.
    func testBenchmarkFullSizeDifference() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["SHOTGUIDE_MERGE_BENCH"] == "1",
            "set SHOTGUIDE_MERGE_BENCH=1 to run the merge memory benchmark"
        )
        let inputs = Self.syntheticPair(wide: (4032, 3024), ultraWide: (4032, 3024), ratio: 1.93)
        let wide = try XCTUnwrap(CIImage(data: inputs.wide, options: [.applyOrientationProperty: true]))
        let ultraWide = try XCTUnwrap(CIImage(data: inputs.ultraWide, options: [.applyOrientationProperty: true]))
        func rendered(_ options: WideExtendedCompositionOptions) throws -> [UInt8] {
            let context = CIContext(options: [.cacheIntermediates: false])
            let composite = try WideExtendedCompositionCore(context: context)
                .compose(wide: wide, ultraWide: ultraWide, zoomRatio: 1.93, options: options)
            let bounds = CGRect(
                x: 0, y: 0, width: composite.diagnostics.canvasWidth, height: composite.diagnostics.canvasHeight
            )
            return try Self.bytes(try XCTUnwrap(context.createCGImage(
                composite.image, from: bounds, format: .RGBA8, colorSpace: composite.colorSpace
            )))
        }
        let before = try rendered(WideExtendedCompositionOptions(gainMapShortSide: 0))
        let after = try rendered(.default)
        let difference = Self.difference(after, before)
        print("AUDIT1113_bench full_size_difference max=\(difference.maximum) mean=\(String(format: "%.3f", difference.mean))")
    }

    /// Too small a render budget renders wrong instead of failing (48 MP at 64 MB: mostly black). The budget the
    /// core picks keeps the pixels of an unbounded render: 12 MP sources (45 and 64 MP canvases) and 48 MP.
    func testBenchmarkRenderBudgetKeepsThePixels() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["SHOTGUIDE_MERGE_BENCH"] == "1",
            "set SHOTGUIDE_MERGE_BENCH=1 to run the merge memory benchmark"
        )
        for (size, ratio) in [((4032, 3024), 1.93), ((4032, 3024), 2.29), ((8064, 6048), 1.93)] {
            try autoreleasepool {
                let inputs = Self.syntheticPair(wide: size, ultraWide: size, ratio: ratio)
                let wide = try XCTUnwrap(CIImage(data: inputs.wide, options: [.applyOrientationProperty: true]))
                let ultraWide = try XCTUnwrap(CIImage(data: inputs.ultraWide, options: [.applyOrientationProperty: true]))
                func rendered(_ context: CIContext) throws -> [UInt8] {
                    let composite = try WideExtendedCompositionCore(context: context)
                        .compose(wide: wide, ultraWide: ultraWide, zoomRatio: ratio)
                    let bounds = CGRect(
                        x: 0, y: 0, width: composite.diagnostics.canvasWidth, height: composite.diagnostics.canvasHeight
                    )
                    return try Self.bytes(try XCTUnwrap(context.createCGImage(
                        composite.image, from: bounds, format: .RGBA8, colorSpace: composite.colorSpace
                    )))
                }
                let budget = WideExtendedCompositionCore.renderMemoryTargetMegabytes(largestSourcePixels: size.0 * size.1)
                let bounded = try rendered(WideExtendedCompositionCore.makeContext(
                    usesSoftwareRenderer: false, memoryTargetMegabytes: budget
                ))
                let unbounded = try rendered(CIContext(options: [.cacheIntermediates: false]))
                let difference = Self.difference(bounded, unbounded)
                print("AUDIT1113_bench budget source=\(size.0)x\(size.1) ratio=\(ratio) budget_mb=\(budget) max=\(difference.maximum) mean=\(String(format: "%.4f", difference.mean))")
                XCTAssertLessThanOrEqual(difference.maximum, 2)
                XCTAssertLessThanOrEqual(difference.mean, 0.05)
            }
        }
    }

    private func benchmark(name: String, wide: (Int, Int), ultraWide: (Int, Int), ratio: Double) throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["SHOTGUIDE_MERGE_BENCH"] == "1",
            "set SHOTGUIDE_MERGE_BENCH=1 to run the merge memory benchmark"
        )
        let format: MultiPhotoOutputFormat =
            ProcessInfo.processInfo.environment["SHOTGUIDE_MERGE_BENCH_FORMAT"] == "jpeg" ? .jpeg : .heif
        var data: [String: Data] = [:]
        autoreleasepool {
            let inputs = Self.syntheticPair(wide: wide, ultraWide: ultraWide, ratio: ratio)
            data = ["take-wide": inputs.wide, "take-ultra": inputs.ultraWide]
        }
        let calibration = Self.calibration(ratio: ratio)
        let take = Self.take()
        // Settle: let the input encoder's buffers go before the baseline is read.
        Thread.sleep(forTimeInterval: 0.5)
        let baseline = ProcessMemoryFootprint.current()
        let sampler = FootprintSampler()
        sampler.start()
        let start = DispatchTime.now().uptimeNanoseconds
        var result: WideExtendedCompositionResult?
        // `shared`: the app's deferred queue today hands in its own long-lived context (no render budget).
        let shared = ProcessInfo.processInfo.environment["SHOTGUIDE_MERGE_BENCH_CONTEXT"] == "shared"
        try autoreleasepool {
            let core = shared
                ? WideExtendedCompositionCore(context: CIContext(options: [.cacheIntermediates: false, .priorityRequestLow: true]))
                : WideExtendedCompositionCore()
            result = try core.process(
                take: take, dataByAssetID: data, calibration: calibration, outputFormat: format
            )
        }
        let milliseconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        let sampledPeak = sampler.stop()
        let after = ProcessMemoryFootprint.current()
        let output = try XCTUnwrap(result)
        func mb(_ value: UInt64) -> String { String(format: "%.0f", Double(value) / 1_048_576) }
        let line = [
            "AUDIT1113_bench case=\(name)",
            "format=\(format.rawValue)",
            "context=\(shared ? "shared_unbounded" : "own_bounded")",
            "canvas=\(output.diagnostics.fields["canvas"] ?? "?")",
            "applied_scale=\(output.diagnostics.fields["applied_scale"] ?? "?")",
            "baseline_mb=\(mb(baseline.footprintBytes))",
            "peak_mb=\(mb(max(sampledPeak, after.footprintBytes)))",
            "delta_peak_mb=\(mb(max(sampledPeak, after.footprintBytes) &- baseline.footprintBytes))",
            "lifetime_peak_mb=\(mb(after.lifetimePeakBytes))",
            "after_mb=\(mb(after.footprintBytes))",
            "render_ms=\(String(format: "%.0f", milliseconds))",
            "bytes=\(output.data.count)",
            "logged_render_ms=\(output.diagnostics.fields["render_ms"] ?? "-")",
            "logged_peak_memory_mb=\(output.diagnostics.fields["peak_memory_mb"] ?? "-")"
        ].joined(separator: " ")
        print(line)
        XCTAssertGreaterThan(output.data.count, 0)
    }

    // MARK: Equivalence with the render it replaces

    /// Small take (overlap under twice the map grid): the maps stay at full resolution, so the only change is
    /// the bounded context and the deferred render. Identical pixels.
    func testSmallMergeMatchesTheFullResolutionRender() throws {
        try assertMatchesFullResolutionRender(size: (240, 180), ratio: 2, maximumDifference: 0, maximumMean: 0)
    }

    /// Medium take: the brightness maps now come from the coarse grid. Within one 8-bit level on average and
    /// two at most (the maps are blurred by a sixth of the overlap's short side).
    func testMediumMergeMatchesTheFullResolutionRender() throws {
        try assertMatchesFullResolutionRender(size: (1024, 768), ratio: 1.93, maximumDifference: 2, maximumMean: 0.25)
    }

    private func assertMatchesFullResolutionRender(
        size: (Int, Int), ratio: Double, maximumDifference: Int, maximumMean: Double,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let inputs = Self.syntheticPair(wide: size, ultraWide: size, ratio: ratio)
        let data = ["take-wide": inputs.wide, "take-ultra": inputs.ultraWide]
        let calibration = Self.calibration(ratio: ratio)
        // Before AUDIT1113: shared unbounded context, maps at full resolution, one immediate RGBA8 render.
        let legacyContext = CIContext(options: [.cacheIntermediates: false])
        let legacyCore = WideExtendedCompositionCore(context: legacyContext)
        let wide = try XCTUnwrap(CIImage(data: inputs.wide, options: [.applyOrientationProperty: true]))
        let ultraWide = try XCTUnwrap(CIImage(data: inputs.ultraWide, options: [.applyOrientationProperty: true]))
        let legacy = try legacyCore.compose(
            wide: wide, ultraWide: ultraWide, zoomRatio: ratio,
            options: WideExtendedCompositionOptions(gainMapShortSide: 0)
        )
        let bounds = CGRect(x: 0, y: 0, width: legacy.diagnostics.canvasWidth, height: legacy.diagnostics.canvasHeight)
        let legacyImage = try XCTUnwrap(legacyContext.createCGImage(
            legacy.image, from: bounds, format: .RGBA8, colorSpace: legacy.colorSpace
        ))
        for format in [MultiPhotoOutputFormat.heif, .jpeg] {
            let result = try WideExtendedCompositionCore().process(
                take: Self.take(), dataByAssetID: data, calibration: calibration, outputFormat: format
            )
            let source = try XCTUnwrap(CGImageSourceCreateWithData(result.data as CFData, nil))
            XCTAssertEqual(
                CGImageSourceGetType(source) as String?,
                (format == .heif ? UTType.heic : UTType.jpeg).identifier, file: file, line: line
            )
            let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
            XCTAssertEqual(properties[kCGImagePropertyOrientation] as? Int, 1, file: file, line: line)
            let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(decoded.width, legacyImage.width, file: file, line: line)
            XCTAssertEqual(decoded.height, legacyImage.height, file: file, line: line)
            XCTAssertEqual(decoded.colorSpace?.name, legacyImage.colorSpace?.name, file: file, line: line)
            XCTAssertEqual(decoded.colorSpace?.name, CGColorSpace.displayP3, file: file, line: line)
            XCTAssertEqual(result.asset.dimensions, MultiPhotoDimensions(width: legacyImage.width, height: legacyImage.height))
            XCTAssertNotNil(result.diagnostics.fields["render_ms"])
            XCTAssertNotNil(result.diagnostics.fields["peak_memory_mb"])
            // The same encoder on the legacy pixels. Encoder tolerance = what the encoder itself changes in the
            // legacy picture; the two files may differ by the pixel tolerance plus that.
            let legacyDecoded = try Self.decode(try Self.encode(legacyImage, format: format))
            let encoder = Self.difference(legacyDecoded, try Self.bytes(legacyImage))
            let difference = Self.difference(try Self.bytes(decoded), legacyDecoded)
            print("AUDIT1113_equivalence size=\(size.0)x\(size.1) \(format) encoded max=\(difference.maximum) mean=\(String(format: "%.4f", difference.mean)) encoder_own max=\(encoder.maximum) mean=\(String(format: "%.4f", encoder.mean))")
            XCTAssertLessThanOrEqual(difference.maximum, maximumDifference + encoder.maximum, "\(format)", file: file, line: line)
            XCTAssertLessThanOrEqual(difference.mean, maximumMean + encoder.mean, "\(format)", file: file, line: line)
        }
        // Before the encoder: the composite itself.
        let current = try WideExtendedCompositionCore().compose(wide: wide, ultraWide: ultraWide, zoomRatio: ratio)
        XCTAssertEqual(current.diagnostics, legacy.diagnostics, file: file, line: line)
        let currentContext = WideExtendedCompositionCore.makeContext(
            usesSoftwareRenderer: false,
            memoryTargetMegabytes: WideExtendedCompositionCore.minimumRenderMemoryTargetMegabytes
        )
        let currentImage = try XCTUnwrap(currentContext.createCGImage(
            current.image, from: bounds, format: .RGBA8, colorSpace: current.colorSpace
        ))
        let difference = Self.difference(try Self.bytes(currentImage), try Self.bytes(legacyImage))
        print("AUDIT1113_equivalence size=\(size.0)x\(size.1) max=\(difference.maximum) mean=\(String(format: "%.4f", difference.mean))")
        XCTAssertLessThanOrEqual(difference.maximum, maximumDifference, file: file, line: line)
        XCTAssertLessThanOrEqual(difference.mean, maximumMean, file: file, line: line)
    }

    static func encode(_ image: CGImage, format: MultiPhotoOutputFormat) throws -> Data {
        let output = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(
            output, (format == .heif ? UTType.heic : UTType.jpeg).identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, image, [
            kCGImagePropertyOrientation: 1,
            kCGImagePropertyHasAlpha: false,
            kCGImageDestinationLossyCompressionQuality: 1.0
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return output as Data
    }

    static func decode(_ data: Data) throws -> [UInt8] {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        return try bytes(try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil)))
    }

    /// RGBA8 in the image's own colour space, so nothing is converted on the way.
    static func bytes(_ image: CGImage) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        try bytes.withUnsafeMutableBytes { buffer in
            let bitmap = try XCTUnwrap(CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ))
            bitmap.interpolationQuality = .none
            bitmap.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return bytes
    }

    static func difference(_ lhs: [UInt8], _ rhs: [UInt8]) -> (maximum: Int, mean: Double) {
        guard lhs.count == rhs.count, !lhs.isEmpty else { return (Int.max, .infinity) }
        var maximum = 0
        var total = 0
        var count = 0
        for index in lhs.indices where index % 4 != 3 {
            let value = abs(Int(lhs[index]) - Int(rhs[index]))
            maximum = max(maximum, value)
            total += value
            count += 1
        }
        return (maximum, Double(total) / Double(count))
    }

    // MARK: Inputs

    static func calibration(ratio: Double) -> MultiPhotoCalibrationProfile {
        MultiPhotoCalibrationProfile(version: "bench", lenses: [
            .backWide: MultiPhotoLensCalibration(zoomFactor: ratio),
            .backUltraWide: MultiPhotoLensCalibration(zoomFactor: 1)
        ])
    }

    static func take() -> MultiPhotoTake {
        let start = CaptureClock(nanoseconds: 5_000_000_000)
        func asset(_ id: String, _ role: MultiCameraRole, _ delay: Int64) -> MultiPhotoAsset {
            let timestamp = CaptureClock(nanoseconds: start.nanoseconds + delay * 1_000_000)
            return MultiPhotoAsset(
                id: id, role: role, deviceID: id, url: URL(string: "memory://\(id)")!,
                captureTimestamp: timestamp, hostTimestamp: timestamp, timestampDeltaNanoseconds: delay * 1_000_000
            )
        }
        return MultiPhotoTake(
            takeID: "bench",
            plan: MultiPhotoCapturePlan(kind: .sequential, isExactSimultaneous: false),
            commonStart: start,
            assets: [asset("take-wide", .backWide, 0), asset("take-ultra", .backUltraWide, 120)]
        )
    }

    /// A textured world seen at two fields of view, encoded the way the camera delivers it (HEIF, Display P3).
    static func syntheticPair(
        wide: (Int, Int), ultraWide: (Int, Int), ratio: Double, format: UTType = .heic
    ) -> (wide: Data, ultraWide: Data) {
        let context = CIContext(options: [.cacheIntermediates: false])
        let world = Self.world(scale: Double(wide.0) / 4032)
        // World units are wide pixels; the world's centre is at the origin.
        let wideImage = world
            .transformed(by: CGAffineTransform(translationX: CGFloat(wide.0) / 2, y: CGFloat(wide.1) / 2))
            .cropped(to: CGRect(x: 0, y: 0, width: wide.0, height: wide.1))
        // The ultra-wide sees `ratio` times more of the world per side, scaled to its own pixel count.
        let ultraScale = Double(ultraWide.0) / (Double(wide.0) * ratio)
        let ultraImage = world
            .transformed(by: CGAffineTransform(scaleX: CGFloat(ultraScale), y: CGFloat(ultraScale)))
            .transformed(by: CGAffineTransform(translationX: CGFloat(ultraWide.0) / 2, y: CGFloat(ultraWide.1) / 2))
            .cropped(to: CGRect(x: 0, y: 0, width: ultraWide.0, height: ultraWide.1))
        let space = CGColorSpace(name: CGColorSpace.displayP3)!
        func encoded(_ image: CIImage) -> Data {
            let options = [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.9]
            if format == .jpeg {
                return context.jpegRepresentation(of: image, colorSpace: space, options: options)!
            }
            return context.heifRepresentation(of: image, format: .RGBA8, colorSpace: space, options: options)!
        }
        return (encoded(wideImage), encoded(ultraImage))
    }

    /// Infinite, deterministic: fine noise, a coarse checkerboard and slow colour gradients, so the
    /// registration finds texture and the encoder sees camera-like detail.
    static func world(scale: Double) -> CIImage {
        let noise = CIFilter(name: "CIRandomGenerator")!.outputImage!
            .transformed(by: CGAffineTransform(scaleX: CGFloat(3 * scale), y: CGFloat(3 * scale)))
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0.25, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 0.25, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0.25, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)
            ])
        let checker = CIFilter(name: "CICheckerboardGenerator", parameters: [
            "inputCenter": CIVector(x: 0, y: 0),
            "inputColor0": CIColor(red: 0.62, green: 0.58, blue: 0.5),
            "inputColor1": CIColor(red: 0.3, green: 0.34, blue: 0.4),
            "inputWidth": 173 * scale,
            "inputSharpness": 0.9
        ])!.outputImage!
        let gradient = CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: -6000 * scale, y: -4000 * scale),
            "inputPoint1": CIVector(x: 6000 * scale, y: 4000 * scale),
            "inputColor0": CIColor(red: 0.15, green: 0, blue: 0.05, alpha: 1),
            "inputColor1": CIColor(red: 0, green: 0.1, blue: 0.2, alpha: 1)
        ])!.outputImage!
        return noise
            .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: checker])
            .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: gradient])
    }
}

// MARK: Memory

/// Reads `phys_footprint` every millisecond on its own thread and keeps the largest value.
final class FootprintSampler: @unchecked Sendable {
    private let lock = NSLock()
    private var peak: UInt64 = 0
    private var running = false
    private var thread: Thread?

    func start() {
        lock.lock(); running = true; peak = ProcessMemoryFootprint.current().footprintBytes; lock.unlock()
        let thread = Thread { [self] in
            while true {
                let value = ProcessMemoryFootprint.current().footprintBytes
                lock.lock()
                peak = max(peak, value)
                let keepGoing = running
                lock.unlock()
                if !keepGoing { break }
                usleep(1_000)
            }
        }
        thread.qualityOfService = .userInteractive
        self.thread = thread
        thread.start()
    }

    func stop() -> UInt64 {
        lock.lock(); running = false; let value = max(peak, ProcessMemoryFootprint.current().footprintBytes); lock.unlock()
        usleep(5_000)
        return value
    }
}


