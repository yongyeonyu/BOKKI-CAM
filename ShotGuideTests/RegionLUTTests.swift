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
