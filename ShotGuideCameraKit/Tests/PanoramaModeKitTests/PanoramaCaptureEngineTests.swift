import CameraContracts
import CoreVideo
import Foundation
import PanoramaModeKit
import PanoramaOpenCVBridge
import XCTest

final class PanoramaCaptureEngineTests: XCTestCase {
    func testPanoramaSelectionUsesRearFourByThreeDefaults() {
        var settings = CaptureSettings(mode: .pano, position: .front)
        settings.aspectRatio = .sixteenByNine
        PanoramaModeSelectionPolicy.applySelectionDefaults(to: &settings)
        XCTAssertEqual(settings.position, .back)
        XCTAssertEqual(settings.aspectRatio, .fourByThree)
    }

    func testPanoramaBuilderRequiresMovementAndProducesJPEG() async throws {
        let engine = PanoramaCaptureEngine()
        await engine.start(generation: 1, yaw: 0)
        _ = await engine.append(
            generation: 1,
            captureFrame: try makePanoramaFrame(width: 64, height: 32),
            yaw: 0,
            timestamp: 1
        )
        _ = await engine.append(
            generation: 1,
            captureFrame: try makePanoramaFrame(width: 64, height: 32),
            yaw: 0.10,
            timestamp: 1.2
        )
        let output = try await engine.finish(generation: 1)
        let data = try XCTUnwrap(output?.data)
        XCTAssertGreaterThan(data.count, 100)
        XCTAssertEqual(Array(data.prefix(2)), [0xFF, 0xD8])
        XCTAssertEqual(output?.pipeline, "core_image_strip_fallback")
    }

    func testPanoramaProgressDetectsDirectionSpeedAndLevel() async throws {
        let engine = PanoramaCaptureEngine()
        await engine.start(generation: 1, yaw: 0, level: 0, direction: -1)
        _ = await engine.append(
            generation: 1,
            captureFrame: try makePanoramaFrame(width: 64, height: 32),
            yaw: 0,
            level: 0,
            timestamp: 1
        )
        let wrong = await engine.append(
            generation: 1,
            captureFrame: try makePanoramaFrame(width: 64, height: 32),
            yaw: 0.03,
            level: 0.2,
            timestamp: 1.01
        )
        let progress = try XCTUnwrap(wrong?.progress)
        XCTAssertTrue(progress.isMovingWrongDirection)
        XCTAssertTrue(progress.isMovingTooFast)
        XCTAssertTrue(progress.isOffLevel)
        XCTAssertLessThan(progress.alignmentConfidence, 1)
        await engine.cancel(generation: 2)
    }

    func testPanoramaFirstFrameDoesNotEnterFastSweepRecovery() async throws {
        let engine = PanoramaCaptureEngine()
        await engine.start(generation: 1, yaw: 0)

        let first = await engine.append(
            generation: 1,
            captureFrame: try makePanoramaFrame(width: 64, height: 32),
            yaw: 0.12,
            timestamp: 10
        )
        let second = await engine.append(
            generation: 1,
            captureFrame: try makePanoramaFrame(width: 64, height: 32),
            yaw: 0.22,
            timestamp: 10.2
        )

        XCTAssertFalse(first?.progress.isMovingTooFast == true)
        XCTAssertFalse(second?.progress.isMovingTooFast == true)
        XCTAssertEqual(second?.progress.acceptedFrameCount, 2)
        await engine.cancel(generation: 2)
    }

    func testPanoramaRejectedFastSweepDoesNotAdvanceOrBecomeFinishable() async throws {
        let engine = PanoramaCaptureEngine()
        await engine.start(generation: 1, yaw: 0)
        _ = await engine.append(
            generation: 1,
            captureFrame: try makePanoramaFrame(width: 64, height: 32),
            yaw: 0,
            timestamp: 1
        )

        let fast = await engine.append(
            generation: 1,
            captureFrame: try makePanoramaFrame(width: 64, height: 32),
            yaw: .pi / 2,
            timestamp: 1.01
        )
        let stoppedAfterGap = await engine.append(
            generation: 1,
            captureFrame: try makePanoramaFrame(width: 64, height: 32),
            yaw: .pi / 2,
            timestamp: 2
        )

        XCTAssertTrue(fast?.progress.isMovingTooFast == true)
        XCTAssertTrue(stoppedAfterGap?.progress.isMovingTooFast == true)
        XCTAssertEqual(stoppedAfterGap?.progress.fraction, 0)
        XCTAssertEqual(stoppedAfterGap?.progress.acceptedFrameCount, 1)
        do {
            _ = try await engine.finish(generation: 1)
            XCTFail("Expected insufficient frames after a rejected fast sweep")
        } catch PanoramaCaptureError.insufficientFrames {
            // Expected.
        }
    }

    func testPanoramaSafeFrameGapDoesNotEnterPermanentRecovery() async throws {
        let engine = PanoramaCaptureEngine()
        await engine.start(generation: 1, yaw: 0)
        _ = await engine.append(
            generation: 1,
            captureFrame: try makePanoramaFrame(width: 64, height: 32),
            yaw: 0,
            timestamp: 1
        )

        let afterSafeGap = await engine.append(
            generation: 1,
            captureFrame: try makePanoramaFrame(width: 64, height: 32),
            yaw: .pi / 6,
            timestamp: 2
        )

        let progress = try XCTUnwrap(afterSafeGap?.progress)
        XCTAssertFalse(progress.isMovingTooFast)
        XCTAssertEqual(progress.acceptedFrameCount, 2)
        XCTAssertEqual(progress.fraction, 1.0 / 3.0, accuracy: 0.0001)
        await engine.cancel(generation: 2)
    }

    func testPanoramaBuilderRejectsStaleGenerationAfterCancel() async throws {
        let engine = PanoramaCaptureEngine()
        let firstStart = await engine.start(generation: 1, yaw: 0)
        XCTAssertTrue(firstStart)
        _ = await engine.append(generation: 1, captureFrame: try makePanoramaFrame(width: 64, height: 32), yaw: 0)

        await engine.cancel(generation: 2)

        let staleAppend = await engine.append(
            generation: 1,
            captureFrame: try makePanoramaFrame(width: 64, height: 32),
            yaw: 0.04
        )
        let staleFinish = try await engine.finish(generation: 1)
        let staleStart = await engine.start(generation: 1, yaw: 0)
        XCTAssertNil(staleAppend)
        XCTAssertNil(staleFinish)
        XCTAssertFalse(staleStart)

        let currentStart = await engine.start(generation: 3, yaw: 0)
        XCTAssertTrue(currentStart)
        let currentAppend = await engine.append(
            generation: 3,
            captureFrame: try makePanoramaFrame(width: 64, height: 32),
            yaw: 0
        )
        XCTAssertEqual(currentAppend?.progress.acceptedFrameCount, 1)
    }

    func testPanoramaBuilderUsesNativeFrameLimitAcrossNinetyDegrees() async throws {
        let engine = PanoramaCaptureEngine()
        let maximumFrameCount = Int(sgPanoramaMaximumFrameCount())
        XCTAssertEqual(maximumFrameCount, 18)
        await engine.start(generation: 1, yaw: 0)

        var update: PanoramaCaptureUpdate?
        for index in 0..<maximumFrameCount {
            let fraction = Double(index) / Double(maximumFrameCount - 1)
            update = await engine.append(
                generation: 1,
                captureFrame: try makePanoramaFrame(width: 16, height: 8),
                yaw: (.pi / 2) * fraction,
                timestamp: 1 + Double(index) * 0.2
            )
        }

        let progress = try XCTUnwrap(update?.progress)
        XCTAssertEqual(progress.fraction, 1, accuracy: 0.0001)
        XCTAssertEqual(progress.acceptedFrameCount, maximumFrameCount)
        await engine.cancel(generation: 2)
    }

    func testPanoramaAcceptsCameraBiPlanarFormats() async throws {
        for format in [
            kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        ] {
            let engine = PanoramaCaptureEngine()
            await engine.start(generation: 1, yaw: 0)
            let update = await engine.append(
                generation: 1,
                captureFrame: PanoramaCaptureFrame(
                    pixelBuffer: try makeBiPlanarPixelBuffer(width: 64, height: 32, format: format)
                ),
                yaw: 0,
                timestamp: 1
            )
            XCTAssertEqual(update?.progress.acceptedFrameCount, 1, "format \(format)")
            let rejections = await engine.frameRejectionCounts()
            XCTAssertNil(rejections["native_rejected"], "format \(format): \(rejections)")
        }
    }

    private func makeBiPlanarPixelBuffer(width: Int, height: Int, format: OSType) throws -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            format,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
            &pixelBuffer
        )
        XCTAssertEqual(status, kCVReturnSuccess)
        let buffer = try XCTUnwrap(pixelBuffer)
        CVPixelBufferLockBaseAddress(buffer, [])
        for plane in 0..<CVPixelBufferGetPlaneCount(buffer) {
            if let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane) {
                memset(
                    base,
                    127,
                    CVPixelBufferGetBytesPerRowOfPlane(buffer, plane) * CVPixelBufferGetHeightOfPlane(buffer, plane)
                )
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    private func makePanoramaFrame(width: Int, height: Int) throws -> PanoramaCaptureFrame {
        PanoramaCaptureFrame(pixelBuffer: try makePixelBuffer(width: width, height: height))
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
}
