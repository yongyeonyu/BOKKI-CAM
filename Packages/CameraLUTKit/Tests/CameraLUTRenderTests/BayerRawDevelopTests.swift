import CoreImage
import CoreVideo
import XCTest
@testable import CameraLUTRender

/// BAYERZERO1121: DNG tag reading, lossless JPEG, the Metal demosaic and the highlight rolloff.
final class BayerRawDevelopTests: XCTestCase {
    // MARK: Synthetic sensor

    /// A mosaic of one flat colour (linear 0...1 per channel) between `black` and `white`.
    private func mosaic(
        _ pattern: BayerCFAPattern, width: Int, height: Int, black: Double, white: Double,
        color: (_ x: Int, _ y: Int) -> [Double]
    ) -> [UInt16] {
        var samples = [UInt16](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let channel = pattern.colors[(y & 1) * 2 + (x & 1)]
                let value = black + color(x, y)[channel] * (white - black)
                samples[y * width + x] = UInt16(max(0, min(65535, value.rounded())))
            }
        }
        return samples
    }

    private func develop(_ raw: BayerRawImage, _ settings: BayerDevelopSettings = .init(highlightRolloff: 0)) throws
        -> (pixel: (Int, Int) -> [Float], all: [Float]) {
        guard let engine = CameraBayerDebayer.shared else { throw XCTSkip("Metal is not available") }
        let buffer = try XCTUnwrap(engine.developedPixelBuffer(from: raw, settings: settings))
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer))
        var all = [Float](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: Float16.self)
            for index in 0..<(width * 4) { all[y * width * 4 + index] = Float(row[index]) }
        }
        let pixels = all
        return ({ x, y in Array(pixels[(y * width + x) * 4..<(y * width + x) * 4 + 3]) }, all)
    }

    // MARK: Tiles (BAYERTILE1124)

    func testATiledDevelopMatchesTheWholeFrameAcrossTileEdges() throws {
        guard let engine = CameraBayerDebayer.shared,
              let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) else { throw XCTSkip("Metal is not available") }
        // Not a multiple of the tile side, and a picture that differs in every direction, so a tile placed at the
        // wrong origin or flipped shows.
        let width = 70, height = 53
        let metadata = BayerRawMetadata(width: width, height: height, cfaPattern: .rggb, blackLevel: [64, 64, 64, 64],
                                        whiteLevel: 1023)
        let samples = mosaic(.rggb, width: width, height: height, black: 64, white: 1023) { x, y in
            [Double(x) / Double(width), Double(y) / Double(height), Double((x * 7 + y * 3) % 11) / 11]
        }
        let raw = try XCTUnwrap(BayerRawImage(metadata: metadata, samples: samples))
        let whole = try develop(raw, .init(highlightRolloff: 0.5))
        let tiled = try XCTUnwrap(engine.tiledImage(from: raw, settings: .init(highlightRolloff: 0.5), colorSpace: space,
                                                    tileSide: 16))
        XCTAssertEqual(tiled.extent, CGRect(x: 0, y: 0, width: width, height: height))
        var bitmap = [Float16](repeating: 0, count: width * height * 4)
        let context = CIContext(options: [.workingColorSpace: space, .outputColorSpace: space])
        bitmap.withUnsafeMutableBytes {
            context.render(tiled, toBitmap: $0.baseAddress!, rowBytes: width * 8, bounds: tiled.extent,
                           format: .RGBAh, colorSpace: space)
        }
        var largest: Float = 0
        for index in bitmap.indices where index % 4 != 3 {
            largest = max(largest, abs(Float(bitmap[index]) - whole.all[index]))
        }
        XCTAssertLessThan(largest, 0.002)
        // The automatic choice: a 24 MP frame stays whole, a 48 MP frame is tiled.
        XCTAssertLessThan(5712 * 4284, CameraBayerDebayer.tiledPixelThreshold)
        XCTAssertGreaterThan(8064 * 6048, CameraBayerDebayer.tiledPixelThreshold)
    }

    // MARK: Normalisation and colour

    func testBlackAndWhiteLevelsNormaliseAFlatColourForEveryPattern() throws {
        let color = [0.6, 0.3, 0.15]
        for pattern in BayerCFAPattern.allCases {
            let metadata = BayerRawMetadata(
                width: 16, height: 12, cfaPattern: pattern, blackLevel: [64, 64, 64, 64], whiteLevel: 1023)
            let samples = mosaic(pattern, width: 16, height: 12, black: 64, white: 1023) { _, _ in color }
            let result = try develop(XCTUnwrap(BayerRawImage(metadata: metadata, samples: samples)))
            // A flat colour comes back as itself everywhere, the border included.
            for (x, y) in [(0, 0), (1, 0), (0, 1), (7, 5), (8, 6), (15, 11), (14, 11)] {
                let pixel = result.pixel(x, y)
                for channel in 0..<3 {
                    XCTAssertEqual(Double(pixel[channel]), color[channel], accuracy: 0.004, "\(pattern) \(x),\(y)")
                }
            }
        }
    }

    func testPerPositionBlackLevelsAreSubtractedSeparately() throws {
        // Each tile position has its own offset; a grey scene must still come out grey.
        let black: [Double] = [60, 70, 80, 90]
        let width = 12, height = 12
        var samples = [UInt16](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let slot = (y & 1) * 2 + (x & 1)
                samples[y * width + x] = UInt16(black[slot] + 0.5 * (1000 - black[slot]))
            }
        }
        let metadata = BayerRawMetadata(width: width, height: height, cfaPattern: .rggb, blackLevel: black, whiteLevel: 1000)
        let pixel = try develop(XCTUnwrap(BayerRawImage(metadata: metadata, samples: samples))).pixel(6, 6)
        for channel in 0..<3 { XCTAssertEqual(pixel[channel], 0.5, accuracy: 0.004) }
    }

    func testAWrongPatternOffsetSwapsRedAndBlueSoTheTagDecidesTheColour() throws {
        // A red scene written as RGGB.
        let samples = mosaic(.rggb, width: 16, height: 16, black: 0, white: 4095) { _, _ in [0.8, 0.2, 0.05] }
        func center(_ pattern: BayerCFAPattern) throws -> [Float] {
            let metadata = BayerRawMetadata(width: 16, height: 16, cfaPattern: pattern, whiteLevel: 4095)
            return try develop(XCTUnwrap(BayerRawImage(metadata: metadata, samples: samples))).pixel(8, 8)
        }
        let right = try center(.rggb)
        XCTAssertGreaterThan(right[0], right[2] + 0.5)
        XCTAssertEqual(right[1], 0.2, accuracy: 0.004)
        // Read with the opposite offset the same data is a blue scene: the engine follows the tag.
        let swapped = try center(.bggr)
        XCTAssertGreaterThan(swapped[2], swapped[0] + 0.5)
        // The pattern read from a DNG's CFAPattern bytes is the one used.
        XCTAssertEqual(BayerCFAPattern(colors: [0, 1, 1, 2]), .rggb)
        XCTAssertEqual(BayerCFAPattern(colors: [1, 2, 0, 1]), .gbrg)
        XCTAssertNil(BayerCFAPattern(colors: [0, 0, 1, 2]))
        XCTAssertNil(BayerCFAPattern(colors: [0, 1, 1]))
    }

    func testAnEdgeStaysSharpAndGreyWithoutColourFringeBeyondOnePixel() throws {
        // A vertical grey step: left 0.1, right 0.7.
        let samples = mosaic(.rggb, width: 32, height: 16, black: 0, white: 1023) { x, _ in
            x < 16 ? [0.1, 0.1, 0.1] : [0.7, 0.7, 0.7]
        }
        let metadata = BayerRawMetadata(width: 32, height: 16, cfaPattern: .rggb, whiteLevel: 1023)
        let result = try develop(XCTUnwrap(BayerRawImage(metadata: metadata, samples: samples)))
        for x in [4, 10, 13] { for channel in 0..<3 { XCTAssertEqual(result.pixel(x, 8)[channel], 0.1, accuracy: 0.01) } }
        for x in [18, 22, 28] { for channel in 0..<3 { XCTAssertEqual(result.pixel(x, 8)[channel], 0.7, accuracy: 0.01) } }
    }

    // MARK: Highlights and broken input

    func testOverexposedHighlightsStayNeutralAndInsideWhite() throws {
        // The sensor clipped all three channels above the white level; the light was warm (blue gain 2).
        let width = 24, height = 16
        let samples = mosaic(.rggb, width: width, height: height, black: 64, white: 1000) { x, _ in
            x < 12 ? [0.3, 0.4, 0.2] : [1.2, 1.2, 1.2]
        }
        let metadata = BayerRawMetadata(
            width: width, height: height, cfaPattern: .rggb, blackLevel: [64, 64, 64, 64], whiteLevel: 1000,
            asShotNeutral: [0.6, 1, 0.5])
        let raw = try XCTUnwrap(BayerRawImage(metadata: metadata, samples: samples))
        XCTAssertGreaterThan(samples.max()!, 1000)
        let result = try develop(raw)
        let blown = result.pixel(20, 8)
        // Not pink or cyan: every channel is at white, none above it.
        for channel in 0..<3 { XCTAssertEqual(blown[channel], 1, accuracy: 0.002) }
        XCTAssertLessThanOrEqual(result.all.max()!, 1.001)
        // The white balance still acts below the clip: gains are 1.67, 1, 2 scaled so the smallest is 1.
        let lit = result.pixel(4, 8)
        XCTAssertEqual(Double(lit[0]), 0.3 / 0.6, accuracy: 0.01)
        XCTAssertEqual(Double(lit[1]), 0.4, accuracy: 0.01)
        XCTAssertEqual(Double(lit[2]), 0.2 / 0.5, accuracy: 0.01)
    }

    func testRolloffKeepsPushedHighlightsBelowWhiteWithGradation() throws {
        // A ramp 0...1 pushed up two stops: without the rolloff three quarters of it is above white.
        let width = 64, height = 8
        let samples = mosaic(.rggb, width: width, height: height, black: 0, white: 4095) { x, _ in
            let v = Double(x / 2 * 2) / Double(width - 2)
            return [v, v, v]
        }
        let metadata = BayerRawMetadata(width: width, height: height, cfaPattern: .rggb, whiteLevel: 4095)
        let raw = try XCTUnwrap(BayerRawImage(metadata: metadata, samples: samples))
        let hard = try develop(raw, BayerDevelopSettings(exposureEV: 2, highlightRolloff: 0))
        let soft = try develop(raw, BayerDevelopSettings(exposureEV: 2, highlightRolloff: 1))
        XCTAssertGreaterThan(hard.all.max()!, 3.5)
        XCTAssertLessThanOrEqual(soft.all.max()!, 1.0)
        // Below the knee nothing changes; above it the tones stay in order instead of one flat white.
        XCTAssertEqual(soft.pixel(4, 4)[1], hard.pixel(4, 4)[1], accuracy: 0.002)
        let a = soft.pixel(16, 4)[1], b = soft.pixel(24, 4)[1], c = soft.pixel(32, 4)[1]
        XCTAssertGreaterThan(a, 0.5)
        XCTAssertGreaterThan(b, a)
        XCTAssertGreaterThanOrEqual(c, b)
    }

    func testBrokenLevelsAndMatricesNeverProduceNaNOrInfinity() throws {
        let samples = mosaic(.grbg, width: 8, height: 8, black: 0, white: 65535) { x, y in
            [Double((x * 37 + y * 11) % 100) / 99, Double((x * 13 + y * 7) % 100) / 99, Double((x + y) % 2)]
        }
        let broken = [
            // White equal to black, white below black, a neutral with a zero, a singular matrix.
            BayerRawMetadata(width: 8, height: 8, cfaPattern: .grbg, blackLevel: [500], whiteLevel: 500),
            BayerRawMetadata(width: 8, height: 8, cfaPattern: .grbg, blackLevel: [900], whiteLevel: 100),
            BayerRawMetadata(width: 8, height: 8, cfaPattern: .grbg, whiteLevel: .nan, asShotNeutral: [0, 1, .nan]),
            BayerRawMetadata(
                width: 8, height: 8, cfaPattern: .grbg, asShotNeutral: [0.5, 1, 0.6],
                colorMatrix2: [1, 1, 1, 1, 1, 1, 1, 1, 1], calibrationIlluminant2: 21),
            BayerRawMetadata(
                width: 8, height: 8, cfaPattern: .grbg, asShotNeutral: [1e-9, 1, 1e9],
                forwardMatrix1: [.infinity, 0, 0, 0, 1, 0, 0, 0, 1])
        ]
        for metadata in broken {
            XCTAssertTrue(metadata.normalizationScale.allSatisfy(\.isFinite))
            XCTAssertTrue(metadata.whiteBalanceGains.allSatisfy { $0.isFinite && $0 >= 1 && $0 <= 64 })
            XCTAssertTrue(metadata.cameraToLinearSRGB.allSatisfy(\.isFinite))
            let result = try develop(
                XCTUnwrap(BayerRawImage(metadata: metadata, samples: samples)),
                BayerDevelopSettings(exposureEV: .infinity, highlightRolloff: .nan))
            XCTAssertTrue(result.all.allSatisfy(\.isFinite))
        }
        // Too small for the 5 x 5 filter, or a sample count that does not fit: refused, not crashed.
        XCTAssertNil(BayerRawImage(metadata: BayerRawMetadata(width: 8, height: 8, cfaPattern: .rggb), samples: [1, 2]))
        if let engine = CameraBayerDebayer.shared {
            let tiny = try XCTUnwrap(BayerRawImage(
                metadata: BayerRawMetadata(width: 2, height: 2, cfaPattern: .rggb), samples: [1, 2, 3, 4]))
            XCTAssertNil(engine.developedPixelBuffer(from: tiny))
        }
    }

    // MARK: Colour matrices

    func testCameraMatrixKeepsNeutralNeutralAndIsNotInverted() throws {
        // ForwardMatrix of a camera whose primaries are sRGB's: white-balanced camera → XYZ D50.
        let srgbToXYZD50 = [
            0.4360747, 0.3850649, 0.1430804,
            0.2225045, 0.7168786, 0.0606169,
            0.0139322, 0.0971045, 0.7141733
        ]
        let forward = BayerRawMetadata(
            width: 8, height: 8, cfaPattern: .rggb, asShotNeutral: [0.5, 1, 0.7], forwardMatrix1: srgbToXYZD50)
        let identity = [1.0, 0, 0, 0, 1, 0, 0, 0, 1]
        for (value, expected) in zip(forward.cameraToLinearSRGB, identity) { XCTAssertEqual(value, expected, accuracy: 0.002) }

        // ColorMatrix (XYZ → camera) of the same camera under D65, with a neutral that is not grey.
        let xyzToSRGB = [
            3.2404542, -1.5371385, -0.4985314,
            -0.9692660, 1.8760108, 0.0415560,
            0.0556434, -0.2040259, 1.0572252
        ]
        let color = BayerRawMetadata(
            width: 8, height: 8, cfaPattern: .rggb, asShotNeutral: [1, 1, 1], colorMatrix2: xyzToSRGB,
            calibrationIlluminant2: 21)
        for (value, expected) in zip(color.cameraToLinearSRGB, identity) { XCTAssertEqual(value, expected, accuracy: 0.002) }

        let tinted = BayerRawMetadata(
            width: 8, height: 8, cfaPattern: .rggb, asShotNeutral: [0.45, 1, 0.62], colorMatrix1: xyzToSRGB)
        let matrix = tinted.cameraToLinearSRGB
        // Neutral stays neutral, and red stays the largest channel of a red input.
        let white: [Double] = [
            matrix[0] + matrix[1] + matrix[2], matrix[3] + matrix[4] + matrix[5], matrix[6] + matrix[7] + matrix[8]
        ]
        for channel in white { XCTAssertEqual(channel, 1, accuracy: 0.02) }
        XCTAssertGreaterThan(matrix[0], matrix[6])
        XCTAssertGreaterThan(matrix[8], matrix[2])
    }

    // MARK: Rolloff curve

    func testRolloffCurveIsIdentityBelowTheKneeMonotonicAndBounded() {
        XCTAssertEqual(CameraFilmRolloff.value(0.3, strength: 1), 0.3)
        XCTAssertEqual(CameraFilmRolloff.value(4, strength: 0), 4)
        XCTAssertEqual(CameraFilmRolloff.value(.nan, strength: 0.5), 0)
        XCTAssertEqual(CameraFilmRolloff.clampedStrength(.nan), 0)
        XCTAssertEqual(CameraFilmRolloff.clampedStrength(7), 1)
        for strength: Float in [0.1, 0.5, 1] {
            var last = -1.0
            for step in 0...400 {
                let value = CameraFilmRolloff.value(Double(step) / 50, strength: strength)
                XCTAssertGreaterThanOrEqual(value, last)
                XCTAssertLessThanOrEqual(value, 1)
                last = value
            }
            // Continuous at the knee.
            let knee = 1 - 0.5 * Double(strength)
            XCTAssertEqual(CameraFilmRolloff.value(knee + 1e-6, strength: strength), knee, accuracy: 1e-5)
        }
    }

    func testCoreImageRolloffMatchesTheCurve() throws {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        let source = CIImage(color: CIColor(red: 2, green: 0.9, blue: 0.2, colorSpace: space) ?? .white)
            .cropped(to: CGRect(x: 0, y: 0, width: 4, height: 4))
        XCTAssertEqual(CameraFilmRolloff.apply(to: source, strength: 0).extent, source.extent)
        let rolled = CameraFilmRolloff.apply(to: source, strength: 1)
        var pixel = [Float](repeating: 0, count: 4)
        CIContext(options: [.workingColorSpace: space]).render(
            rolled, toBitmap: &pixel, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf,
            colorSpace: space)
        XCTAssertEqual(Double(pixel[0]), CameraFilmRolloff.value(2, strength: 1), accuracy: 0.003)
        XCTAssertEqual(Double(pixel[1]), CameraFilmRolloff.value(0.9, strength: 1), accuracy: 0.003)
        XCTAssertEqual(Double(pixel[2]), 0.2, accuracy: 0.003)
    }

    // MARK: DNG files

    func testUncompressedDNGTagsAndMosaicAreRead() throws {
        let width = 8, height = 6
        let samples = (0..<(width * height)).map { UInt16(64 + $0 * 19) }
        let dng = DNGBuilder.file(width: width, height: height, samples: samples, compressed: false, orientation: 6)
        let metadata = try XCTUnwrap(BayerRawMetadata(dngData: dng))
        XCTAssertEqual(metadata.width, width)
        XCTAssertEqual(metadata.height, height)
        XCTAssertEqual(metadata.cfaPattern, .gbrg)
        XCTAssertEqual(metadata.blackLevel, [60, 61, 62, 63])
        XCTAssertEqual(metadata.whiteLevel, 1023)
        XCTAssertEqual(metadata.orientation, 6)
        XCTAssertEqual(metadata.asShotNeutral, [0.5, 1, 0.625])
        XCTAssertEqual(metadata.colorMatrix1?.count, 9)
        XCTAssertEqual(try XCTUnwrap(metadata.colorMatrix1)[4], -0.25, accuracy: 1e-9)
        XCTAssertEqual(metadata.calibrationIlluminant1, 21)
        XCTAssertEqual(metadata.defaultCrop, CGRect(x: 2, y: 0, width: 4, height: 6))
        let raw = try XCTUnwrap(BayerRawImage(dngData: dng))
        XCTAssertEqual(raw.samples, samples)

        if let engine = CameraBayerDebayer.shared {
            // Cropped to 4 x 6, then turned a quarter: 6 x 4.
            let image = try XCTUnwrap(engine.linearImage(from: raw))
            XCTAssertEqual(image.extent, CGRect(x: 0, y: 0, width: 6, height: 4))
        }
    }

    func testLosslessJPEGTileRoundTripsEveryValue() throws {
        let width = 16, height = 10
        // Smooth values, noise, and the extremes 0 and 65535 next to each other.
        var samples = (0..<(width * height)).map { UInt16(truncatingIfNeeded: 2000 + $0 * 7 + ($0 * 2654435761) % 97) }
        samples[5] = 0
        samples[6] = 65535
        samples[7] = 32768
        samples[width * 3] = 65535
        let dng = DNGBuilder.file(width: width, height: height, samples: samples, compressed: true, orientation: 1)
        let raw = try XCTUnwrap(BayerRawImage(dngData: dng))
        XCTAssertEqual(raw.samples, samples)
    }

    func testFilesThatAreNotBayerDNGAreRefused() {
        XCTAssertNil(BayerRawMetadata(dngData: Data()))
        XCTAssertNil(BayerRawMetadata(dngData: Data([0x49, 0x49, 42, 0, 8, 0, 0, 0])))
        XCTAssertNil(BayerRawImage(dngData: Data(repeating: 0xFF, count: 4096)))
        // Truncated in the middle of the pixel data.
        let dng = DNGBuilder.file(width: 8, height: 6, samples: [UInt16](repeating: 9, count: 48), compressed: false, orientation: 1)
        XCTAssertNil(BayerRawImage(dngData: dng.prefix(dng.count - 20)))
        var garbled = DNGBuilder.file(width: 16, height: 10, samples: [UInt16](repeating: 9, count: 160), compressed: true, orientation: 1)
        garbled.removeLast(garbled.count / 8)
        XCTAssertNil(BayerRawImage(dngData: garbled))
    }

    /// With `BOKKI_SAMPLE_DNG=<file>` (and optionally `BOKKI_SAMPLE_OUT=<folder>`): develops a real
    /// camera DNG with this engine and with Apple's decoder, and prints timings and mean colours.
    func testRealDNGSampleDevelopsWhenProvided() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["BOKKI_SAMPLE_DNG"] else { throw XCTSkip("no sample DNG given") }
        guard let engine = CameraBayerDebayer.shared else { throw XCTSkip("Metal is not available") }
        let dng = try Data(contentsOf: URL(fileURLWithPath: path))
        var mark = ProcessInfo.processInfo.systemUptime
        func lap(_ name: String) {
            let now = ProcessInfo.processInfo.systemUptime
            print("BAYERSAMPLE \(name) \(Int((now - mark) * 1000)) ms")
            mark = now
        }
        let raw = try XCTUnwrap(BayerRawImage(dngData: dng))
        lap("decode")
        print("BAYERSAMPLE metadata \(raw.metadata)")
        print("BAYERSAMPLE gains \(raw.metadata.whiteBalanceGains) matrix \(raw.metadata.cameraToLinearSRGB)")
        print("BAYERSAMPLE range \(raw.samples.min() ?? 0)...\(raw.samples.max() ?? 0)")
        let linear = try XCTUnwrap(engine.linearImage(from: raw, settings: BayerDevelopSettings(highlightRolloff: 0)))
        lap("demosaic")
        let apple = try XCTUnwrap(CIRAWFilter(imageData: dng, identifierHint: "com.adobe.raw-image"))
        apple.boostAmount = 0
        let reference = try XCTUnwrap(apple.outputImage)
        XCTAssertEqual(linear.extent.size, reference.extent.size)

        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        let context = CIContext(options: [.workingColorSpace: space])
        func mean(_ image: CIImage) -> [Float] {
            let average = image.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: image.extent)])
            var pixel = [Float](repeating: 0, count: 4)
            context.render(average, toBitmap: &pixel, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                           format: .RGBAf, colorSpace: space)
            return Array(pixel[0..<3])
        }
        let ours = mean(linear), theirs = mean(reference)
        lap("means")
        print("BAYERSAMPLE mean zero \(ours) apple \(theirs)")
        // Same hue as Apple's develop of the same file: channel ratios within a fifth.
        let oursRG = ours[0] / ours[1], theirsRG = theirs[0] / theirs[1]
        let oursBG = ours[2] / ours[1], theirsBG = theirs[2] / theirs[1]
        XCTAssertEqual(oursRG / theirsRG, 1, accuracy: 0.2)
        XCTAssertEqual(oursBG / theirsBG, 1, accuracy: 0.2)

        if let folder = environment["BOKKI_SAMPLE_OUT"] {
            let srgb = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
            let gain = theirs[1] / max(ours[1], 0.0001)
            let lifted = CameraFilmRolloff.apply(
                to: linear.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: log2(gain)]), strength: 0.5)
            for (name, image) in [("zero", lifted), ("apple", reference)] {
                let small = image.transformed(by: CGAffineTransform(scaleX: 0.25, y: 0.25))
                try context.writeJPEGRepresentation(
                    of: small, to: URL(fileURLWithPath: folder).appendingPathComponent("sample-\(name).jpg"), colorSpace: srgb)
                let center = image.cropped(to: CGRect(
                    x: image.extent.midX - 300, y: image.extent.midY - 300, width: 600, height: 600))
                try context.writeJPEGRepresentation(
                    of: center, to: URL(fileURLWithPath: folder).appendingPathComponent("sample-\(name)-crop.jpg"), colorSpace: srgb)
            }
            lap("write")
        }
    }

    func testEngineChoiceHasTwoStableNames() {
        XCTAssertEqual(RawDevelopEngine.allCases, [.appleCIRAW, .bokkiMetalZero])
        XCTAssertEqual(RawDevelopEngine(rawValue: "bokkiMetalZero"), .bokkiMetalZero)
        XCTAssertEqual(BayerDevelopSettings(exposureEV: 99, highlightRolloff: -3), BayerDevelopSettings(exposureEV: 8, highlightRolloff: 0))
    }
}

/// Writes a one-directory little-endian DNG around a mosaic, for the reader tests.
private enum DNGBuilder {
    static func file(width: Int, height: Int, samples: [UInt16], compressed: Bool, orientation: Int) -> Data {
        var pixels = Data()
        if compressed {
            pixels = losslessJPEG(width: width, height: height, samples: samples)
        } else {
            for sample in samples { pixels.append(contentsOf: [UInt8(sample & 0xFF), UInt8(sample >> 8)]) }
        }

        func short(_ values: [Int]) -> Data { values.reduce(into: Data()) { $0.append(contentsOf: [UInt8($1 & 0xFF), UInt8($1 >> 8 & 0xFF)]) } }
        func long(_ values: [Int]) -> Data {
            values.reduce(into: Data()) { data, value in
                let v = UInt32(truncatingIfNeeded: value)
                data.append(contentsOf: [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 24)])
            }
        }
        func rational(_ values: [(Int, Int)]) -> Data { values.reduce(into: Data()) { $0.append(long([$1.0, $1.1])) } }

        // (tag, type, count, bytes); the pixel offset is filled in below.
        var entries: [(Int, Int, Int, Data)] = [
            (256, 4, 1, long([width])), (257, 4, 1, long([height])), (258, 3, 1, short([16])),
            (259, 3, 1, short([compressed ? 7 : 1])), (262, 3, 1, short([32803])),
            (274, 3, 1, short([orientation])), (277, 3, 1, short([1])),
            (33421, 3, 2, short([2, 2])), (33422, 1, 4, Data([1, 2, 0, 1])),
            (50713, 3, 2, short([2, 2])), (50714, 5, 4, rational([(60, 1), (61, 1), (124, 2), (63, 1)])),
            (50717, 4, 1, long([1023])),
            (50719, 4, 2, long([2, 0])), (50720, 4, 2, long([4, 6])),
            (50721, 10, 9, rational([(1, 1), (0, 1), (0, 1), (0, 1), (-1, 4), (0, 1), (0, 1), (0, 1), (1, 1)])),
            (50728, 5, 3, rational([(1, 2), (1, 1), (5, 8)])),
            (50778, 3, 1, short([21]))
        ]
        if compressed {
            entries += [(322, 4, 1, long([width])), (323, 4, 1, long([height])), (324, 4, 1, Data()), (325, 4, 1, long([pixels.count]))]
        } else {
            entries += [(273, 4, 1, Data()), (278, 4, 1, long([height])), (279, 4, 1, long([pixels.count]))]
        }
        entries.sort { $0.0 < $1.0 }

        let directoryEnd = 8 + 2 + entries.count * 12 + 4
        let extraSize = entries.reduce(0) { $0 + ($1.3.count > 4 ? $1.3.count : 0) }
        let pixelOffset = directoryEnd + extraSize
        var directory = short([entries.count])
        var extra = Data()
        for (tag, type, count, bytes) in entries {
            directory.append(short([tag, type]))
            directory.append(long([count]))
            let value = (tag == 273 || tag == 324) ? long([pixelOffset]) : bytes
            if value.count > 4 {
                directory.append(long([directoryEnd + extra.count]))
                extra.append(value)
            } else {
                directory.append(value + Data(repeating: 0, count: 4 - value.count))
            }
        }
        directory.append(long([0]))
        return Data([0x49, 0x49, 42, 0]) + long([8]) + directory + extra + pixels
    }

    /// Two components of half the width, predictor 1, one table where every category has a 5-bit code:
    /// the layout of a DNG tile.
    static func losslessJPEG(width: Int, height: Int, samples: [UInt16]) -> Data {
        var data = Data([0xFF, 0xD8])
        // DHT: 17 symbols (categories 0...16), all of length 5.
        data.append(contentsOf: [0xFF, 0xC4, 0, 36, 0x00])
        data.append(contentsOf: (1...16).map { $0 == 5 ? 17 : 0 })
        data.append(contentsOf: (0...16).map { UInt8($0) })
        // SOF3: 16 bits, two components.
        let frameWidth = width / 2
        data.append(contentsOf: [0xFF, 0xC3, 0, 14, 16, UInt8(height >> 8), UInt8(height & 0xFF),
                                 UInt8(frameWidth >> 8), UInt8(frameWidth & 0xFF), 2, 0, 0x11, 0, 1, 0x11, 0])
        // SOS: predictor 1.
        data.append(contentsOf: [0xFF, 0xDA, 0, 10, 2, 0, 0x00, 1, 0x00, 1, 0, 0])

        var accumulator: UInt64 = 0
        var bits = 0
        func flush(_ final: Bool) {
            while bits >= 8 {
                let byte = UInt8((accumulator >> UInt64(bits - 8)) & 0xFF)
                data.append(byte)
                if byte == 0xFF { data.append(0) }
                bits -= 8
            }
            if final, bits > 0 {
                let byte = UInt8((accumulator << UInt64(8 - bits)) & 0xFF) | UInt8((1 << (8 - bits)) - 1)
                data.append(byte)
                if byte == 0xFF { data.append(0) }
                bits = 0
            }
        }
        func put(_ value: Int, _ count: Int) {
            accumulator = accumulator << UInt64(count) | UInt64(value)
            bits += count
            flush(false)
        }
        for y in 0..<height {
            for x in 0..<width {
                let index = y * width + x
                let prediction: Int
                if y == 0 { prediction = x < 2 ? 32768 : Int(samples[index - 2]) }
                else if x < 2 { prediction = Int(samples[index - width]) }
                else { prediction = Int(samples[index - 2]) }
                var difference = ((Int(samples[index]) - prediction + 32768) & 0xFFFF) - 32768
                if difference == -32768 { difference = 32768 }
                let category = difference == 0 ? 0 : Int.bitWidth - abs(difference).leadingZeroBitCount
                put(category, 5)
                if category > 0, category < 16 {
                    put(difference >= 0 ? difference : difference + (1 << category) - 1, category)
                }
            }
        }
        flush(true)
        data.append(contentsOf: [0xFF, 0xD9])
        return data
    }
}
