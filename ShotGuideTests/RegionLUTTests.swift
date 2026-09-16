@preconcurrency import AVFoundation
import CoreImage
import CoreVideo
import Foundation
import LUTKit
import XCTest
@testable import ShotGuide

final class RegionLUTTests: XCTestCase {
    func testTMPEX913A1SnapshotRoundTripsAndPreservesOptionalRegions() throws {
        let cube = try CubeLUTParser().parse(
            """
            LUT_3D_SIZE 2
            0 0 0
            0 0 1
            0 1 0
            0 1 1
            1 0 0
            1 0 1
            1 1 0
            1 1 1
            """,
            identifier: "region-test"
        )
        let original = RegionLUTSnapshot(
            person: cube,
            personIntensity: 0.4,
            background: nil,
            backgroundIntensity: 0.8
        )
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(RegionLUTSnapshot.self, from: data)

        XCTAssertEqual(decoded, original)
        XCTAssertTrue(decoded.hasEffect)
        XCTAssertEqual(decoded.person?.descriptor.identifier, "region-test")
        XCTAssertNil(decoded.background)
    }

    func testTMPEX913A1IdentityRegionDoesNotBypassOtherActiveRegion() throws {
        let identity = LUTCatalog.identity3D(size: 2)
        let cube = try CubeLUTParser().parse(
            """
            LUT_3D_SIZE 2
            0 0 0
            0 0 1
            0 1 0
            0 1 1
            1 0 0
            1 0 1
            1 1 0
            1 1 1
            """,
            identifier: "background-test"
        )
        let snapshot = RegionLUTSnapshot(
            person: identity,
            personIntensity: 1,
            background: cube,
            backgroundIntensity: 1
        )

        XCTAssertTrue(snapshot.hasEffect)
        XCTAssertEqual(snapshot.metadataIdentifier, "regions-background-test")
    }

    func testTMPEX913A1EmptySnapshotHasNoEffect() {
        let snapshot = RegionLUTSnapshot(
            person: nil,
            personIntensity: 1,
            background: nil,
            backgroundIntensity: 1
        )

        XCTAssertFalse(snapshot.hasEffect)
        XCTAssertEqual(snapshot.metadataIdentifier, "identity")
        XCTAssertEqual(snapshot.maximumIntensity, 1)
    }

    func testTMPEX913A1RendersPersonAndBackgroundFromTheSameSource() throws {
        let personCube = try solidCube(
            identifier: "person-blue",
            red: 0,
            green: 0,
            blue: 1
        )
        let backgroundCube = try solidCube(
            identifier: "background-green",
            red: 0,
            green: 1,
            blue: 0
        )
        let extent = CGRect(x: 0, y: 0, width: 64, height: 8)
        let source = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: extent)
        let personMask = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 32, height: 8))
            .composited(over: CIImage(color: .black).cropped(to: CGRect(x: 32, y: 0, width: 32, height: 8)))
        let result = try XCTUnwrap(CinematicBackgroundLUTRenderer.regionalImage(
            source: source,
            snapshot: RegionLUTSnapshot(
                person: personCube,
                personIntensity: 1,
                background: backgroundCube,
                backgroundIntensity: 1
            ),
            personMask: personMask,
            colorContract: .displayP3SDR
        ))

        let personPixel = try pixel(of: result, at: CGPoint(x: 8, y: 4))
        let backgroundPixel = try pixel(of: result, at: CGPoint(x: 56, y: 4))
        XCTAssertGreaterThan(Int(personPixel[2]), Int(personPixel[1]) + 60)
        XCTAssertGreaterThan(Int(backgroundPixel[1]), Int(backgroundPixel[2]) + 60)
    }

    func testTMPEX913A1EmptyPersonMaskUsesBackgroundWhole() throws {
        let personCube = try solidCube(identifier: "person-blue", red: 0, green: 0, blue: 1)
        let backgroundCube = try solidCube(identifier: "background-green", red: 0, green: 1, blue: 0)
        let extent = CGRect(x: 0, y: 0, width: 32, height: 8)
        let source = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: extent)
        let emptyPersonMask = CIImage(color: .black).cropped(to: extent)
        let result = try XCTUnwrap(CinematicBackgroundLUTRenderer.regionalImage(
            source: source,
            snapshot: RegionLUTSnapshot(
                person: personCube,
                personIntensity: 1,
                background: backgroundCube,
                backgroundIntensity: 1
            ),
            personMask: emptyPersonMask,
            colorContract: .displayP3SDR
        ))

        let pixel = try pixel(of: result, at: CGPoint(x: 16, y: 4))
        XCTAssertGreaterThan(Int(pixel[1]), Int(pixel[2]) + 60)
    }

    func testTMPEX913A1MissingMaskIsUnresolved() {
        let noMask: CIImage? = nil
        XCTAssertNil(CinematicBackgroundLUTRenderer.selectBackgroundMask(
            depthMask: nil,
            portraitEffectsMatteMask: nil,
            visionMask: noMask
        ))
    }

    @MainActor
    func testTMPEX913A1PreviewPreparationUsesBlackWithoutPreviousDisplay() throws {
        let extent = CGRect(x: 0, y: 0, width: 16, height: 8)
        let preparing = LUTCameraPreviewView.displayImageWhilePreparing(
            previousValidDisplayImage: nil,
            extent: extent
        )
        let pixel = try pixel(of: preparing, at: CGPoint(x: 8, y: 4))
        XCTAssertLessThan(Int(pixel[0]), 4)
        XCTAssertLessThan(Int(pixel[1]), 4)
        XCTAssertLessThan(Int(pixel[2]), 4)
    }

    @MainActor
    func testTMPEX913A1PreviewPreparationKeepsPreviousValidDisplay() throws {
        let extent = CGRect(x: 0, y: 0, width: 16, height: 8)
        let previous = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: extent)
        let preparing = LUTCameraPreviewView.displayImageWhilePreparing(
            previousValidDisplayImage: previous,
            extent: extent
        )
        let pixel = try pixel(of: preparing, at: CGPoint(x: 8, y: 4))
        XCTAssertGreaterThan(Int(pixel[2]), Int(pixel[0]) + 60)
    }

    @MainActor
    func testCILAG914A1SegmentationInputPreservesAspectRatioAtTrackingResolution() {
        let source = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 1_920, height: 1_080))
        let input = LUTCameraPreviewView.segmentationInputImage(
            source,
            maximumDimension: 512
        )

        XCTAssertEqual(max(input.extent.width, input.extent.height), 512, accuracy: 0.001)
        XCTAssertEqual(input.extent.width / input.extent.height, 16.0 / 9.0, accuracy: 0.001)
    }

    func testTMPEX913A1VideoProcessorRejectsNilFilteredFrameAndRemovesDerivative() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShotGuideRegionLUTFailureTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let sourceURL = rootURL.appendingPathComponent("source.mov")
        try makeVideo(at: sourceURL, width: 64, height: 48)
        let oneDimensional = try CubeLUTParser().parse(
            """
            LUT_1D_SIZE 2
            0 0 0
            1 1 1
            """,
            identifier: "tmpex913a1-1d-failure"
        )
        let item = CameraLUTItem(cube: oneDimensional)
        let source = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 16, height: 8))
        XCTAssertNil(CameraLUTRenderer.filteredImage(
            source,
            item: item,
            intensity: 1,
            colorContract: .displayP3SDR
        ))

        let outputDirectory = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("ShotGuide/LUTVideos", isDirectory: true)
        let before = Set((try? FileManager.default.contentsOfDirectory(
            at: outputDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? [])

        do {
            _ = try await CameraLUTVideoProcessor().process(
                sourceURL: sourceURL,
                item: item,
                intensity: 1
            )
            XCTFail("A nil filtered frame must fail the video export")
        } catch {
            // Expected: the processor must remove the raw fallback derivative.
        }

        let after = Set((try? FileManager.default.contentsOfDirectory(
            at: outputDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? [])
        XCTAssertTrue(after.subtracting(before).allSatisfy {
            !$0.lastPathComponent.contains("tmpex913a1-1d-failure")
        })
    }

    // MARK: - HZOPT916A1 — the cube domain belongs to the look, not the pipeline

    func testHZOPT916A1CubeDomainIsTheAuthoredDisplaySpace() {
        XCTAssertEqual(
            CameraLUTRenderer.cubeInputColorSpace,
            CGColorSpace(name: CGColorSpace.sRGB),
            """
            Bundled .cube looks are display-referred over Rec.709/sRGB encoding, \
            so the cube must be evaluated on those coordinates.
            """
        )
    }

    /// The preview applied Rec.709-authored `.cube` looks on Display P3
    /// coordinates, so the look was evaluated further down its curve than
    /// intended and the image rendered dark and dense.
    ///
    /// `CIColorCubeWithColorSpace` converts the input image into the cube's
    /// declared domain before indexing it. That domain has to be the space the
    /// look was authored in, so it must not follow `colorContract.working`.
    func testHZOPT916A1CubeIsEvaluatedInItsAuthoredDomainNotTheWorkingSpace() throws {
        let lut = try complementCube()
        let context = CIContext(options: [.cacheIntermediates: false])
        let source = try saturatedGreenImage()
        let probe = CGPoint(x: 2, y: 2)

        let authoredDomain = try XCTUnwrap(applyCube(
            to: source,
            lut: lut,
            inputColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
            context: context
        ))
        let workingSpaceDomain = try XCTUnwrap(applyCube(
            to: source,
            lut: lut,
            inputColorSpace: CGColorSpace(name: CGColorSpace.displayP3)!,
            context: context
        ))
        let authoredPixel = try pixel(of: authoredDomain, at: probe, context: context)
        let workingSpacePixel = try pixel(of: workingSpaceDomain, at: probe, context: context)

        // Without a coordinate-sensitive probe cube both domains would agree and
        // the assertion below would pass even with the domain bug present.
        XCTAssertGreaterThan(
            channelDelta(authoredPixel, workingSpacePixel),
            8,
            """
            Probe cube is not coordinate-sensitive: Rec.709 green must land on \
            different cube coordinates in sRGB and Display P3.
            """
        )

        let rendered = try XCTUnwrap(CameraLUTRenderer(context: context).filteredImage(
            source,
            lut: lut,
            intensity: 1,
            colorContract: .displayP3SDR
        ))
        let renderedPixel = try pixel(of: rendered, at: probe, context: context)

        // Before the fix the renderer produced `workingSpacePixel` here.
        for channel in 0..<3 {
            XCTAssertEqual(
                Int(renderedPixel[channel]),
                Int(authoredPixel[channel]),
                accuracy: 2,
                "channel \(channel): the look was not evaluated in its authored domain"
            )
        }
        XCTAssertGreaterThan(
            channelDelta(renderedPixel, workingSpacePixel),
            8,
            "The renderer still sampled the cube in the pipeline working space"
        )
    }

    func testHZOPT916A1FullIntensityCubeReachesTheRenderedPreviewContract() throws {
        let lut = try complementCube()
        let context = CIContext(options: [.cacheIntermediates: false])
        let source = try saturatedGreenImage()
        let probe = CGPoint(x: 2, y: 2)

        let sourcePixel = try pixel(of: source, at: probe, context: context)
        let rendered = try XCTUnwrap(CameraLUTRenderer(context: context).filteredImage(
            source,
            lut: lut,
            intensity: 1,
            colorContract: .displayP3SDR
        ))
        let renderedPixel = try pixel(of: rendered, at: probe, context: context)

        XCTAssertGreaterThan(
            channelDelta(sourcePixel, renderedPixel),
            8,
            "A full-intensity look must actually change the rendered frame"
        )
    }

    /// `(r, g, b) -> (1 - r, 1 - g, 1 - b)`.
    ///
    /// Affine, so trilinear interpolation reproduces it exactly at any lattice
    /// size, and it lands on visibly different coordinates for a saturated
    /// colour in sRGB versus Display P3.
    private func complementCube() throws -> CubeLUT {
        try CubeLUTParser().parse(
            """
            LUT_3D_SIZE 2
            1 1 1
            1 1 0
            1 0 1
            1 0 0
            0 1 1
            0 1 0
            0 0 1
            0 0 0
            """,
            identifier: "hzopt916a1-complement"
        )
    }

    /// A Rec.709/sRGB saturated green (`0.459, 0.984, 0.298`) tagged as sRGB.
    /// Its Display P3 coordinates are `0.192, 0.984, 0.314`, so the two domains
    /// are far apart on the red axis.
    private func saturatedGreenImage() throws -> CIImage {
        let width = 4
        let height = 4
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
            &pixelBuffer
        )
        XCTAssertEqual(status, kCVReturnSuccess)
        let buffer = try XCTUnwrap(pixelBuffer)
        CVPixelBufferLockBaseAddress(buffer, [])
        if let baseAddress = CVPixelBufferGetBaseAddress(buffer) {
            let bytes = baseAddress.assumingMemoryBound(to: UInt8.self)
            let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
            for row in 0..<height {
                for column in 0..<width {
                    let offset = row * rowBytes + column * 4
                    bytes[offset] = 76
                    bytes[offset + 1] = 251
                    bytes[offset + 2] = 117
                    bytes[offset + 3] = 255
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return CIImage(
            cvPixelBuffer: buffer,
            options: [.colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!]
        )
    }

    private func applyCube(
        to source: CIImage,
        lut: CubeLUT,
        inputColorSpace: CGColorSpace,
        context: CIContext
    ) throws -> CIImage? {
        let floats = lut.values.flatMap { value in
            [Float(value.red), Float(value.green), Float(value.blue), Float(1)]
        }
        guard let filter = CIFilter(name: "CIColorCubeWithColorSpace") else {
            throw NSError(domain: "RegionLUTTests", code: 6)
        }
        filter.setValue(source, forKey: kCIInputImageKey)
        filter.setValue(lut.descriptor.size, forKey: "inputCubeDimension")
        filter.setValue(floats.withUnsafeBytes { Data($0) }, forKey: "inputCubeData")
        filter.setValue(inputColorSpace, forKey: "inputColorSpace")
        return filter.outputImage?.cropped(to: source.extent)
    }

    private func pixel(
        of image: CIImage,
        at point: CGPoint,
        context: CIContext
    ) throws -> [UInt8] {
        let cgImage = try XCTUnwrap(context.createCGImage(
            image,
            from: image.extent,
            format: .RGBA8,
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!
        ))
        let data = try XCTUnwrap(cgImage.dataProvider?.data as Data?)
        let x = min(max(Int(point.x.rounded()), 0), cgImage.width - 1)
        let y = min(max(Int(point.y.rounded()), 0), cgImage.height - 1)
        let offset = y * cgImage.bytesPerRow + x * 4
        return Array(data[offset..<min(offset + 4, data.count)])
    }

    private func channelDelta(_ lhs: [UInt8], _ rhs: [UInt8]) -> Int {
        zip(lhs, rhs).map { abs(Int($0) - Int($1)) }.max() ?? 0
    }

    private func solidCube(
        identifier: String,
        red: Double,
        green: Double,
        blue: Double
    ) throws -> CubeLUT {
        let row = "\(red) \(green) \(blue)"
        return try CubeLUTParser().parse(
            "LUT_3D_SIZE 2\n" + Array(repeating: row, count: 8).joined(separator: "\n"),
            identifier: identifier
        )
    }

    private func pixel(of image: CIImage, at point: CGPoint) throws -> [UInt8] {
        let context = CIContext(options: [.cacheIntermediates: false])
        let cgImage = try XCTUnwrap(context.createCGImage(image, from: image.extent))
        let data = try XCTUnwrap(cgImage.dataProvider?.data as Data?)
        let bytesPerPixel = max(cgImage.bitsPerPixel / 8, 1)
        let x = min(max(Int(point.x.rounded()), 0), cgImage.width - 1)
        let y = min(max(Int(point.y.rounded()), 0), cgImage.height - 1)
        let offset = y * cgImage.bytesPerRow + x * bytesPerPixel
        return Array(data[offset..<min(offset + bytesPerPixel, data.count)])
    }

    private func makePixelBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
            &pixelBuffer
        )
        XCTAssertEqual(status, kCVReturnSuccess)
        let buffer = try XCTUnwrap(pixelBuffer)
        CVPixelBufferLockBaseAddress(buffer, [])
        if let baseAddress = CVPixelBufferGetBaseAddress(buffer) {
            memset(baseAddress, 127, CVPixelBufferGetDataSize(buffer))
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    private func makeVideo(at url: URL, width: Int, height: Int) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 500_000,
                    AVVideoExpectedSourceFrameRateKey: 30
                ]
            ]
        )
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else { throw NSError(domain: "RegionLUTTests", code: 1) }
        writer.add(input)
        guard writer.startWriting() else {
            throw writer.error ?? NSError(domain: "RegionLUTTests", code: 2)
        }
        writer.startSession(atSourceTime: .zero)
        let frame = try makePixelBuffer(width: width, height: height)
        var formatDescription: CMFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: frame,
            formatDescriptionOut: &formatDescription
        ) == noErr, let formatDescription else {
            throw NSError(domain: "RegionLUTTests", code: 3)
        }
        for index in 0..<3 {
            while !input.isReadyForMoreMediaData {
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            }
            var timing = CMSampleTimingInfo(
                duration: CMTime(value: 1, timescale: 30),
                presentationTimeStamp: CMTime(value: CMTimeValue(index), timescale: 30),
                decodeTimeStamp: .invalid
            )
            var sampleBuffer: CMSampleBuffer?
            guard CMSampleBufferCreateReadyWithImageBuffer(
                allocator: kCFAllocatorDefault,
                imageBuffer: frame,
                formatDescription: formatDescription,
                sampleTiming: &timing,
                sampleBufferOut: &sampleBuffer
            ) == noErr, let sampleBuffer, input.append(sampleBuffer) else {
                throw writer.error ?? NSError(domain: "RegionLUTTests", code: 4)
            }
        }
        input.markAsFinished()
        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting { semaphore.signal() }
        guard semaphore.wait(timeout: .now() + 10) == .success,
              writer.status == .completed else {
            throw writer.error ?? NSError(domain: "RegionLUTTests", code: 5)
        }
    }
}
