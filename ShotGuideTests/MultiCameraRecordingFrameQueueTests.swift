@preconcurrency import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import MultiCameraModeRuntime
import XCTest

final class MultiCameraRecordingFrameQueueTests: XCTestCase {
    private final class Results: @unchecked Sendable {
        let lock = NSLock()
        var values: [(Double, UInt8)] = []
        func add(_ sample: CMSampleBuffer) {
            let pixels = CMSampleBufferGetImageBuffer(sample)!
            CVPixelBufferLockBaseAddress(pixels, .readOnly)
            let value = CVPixelBufferGetBaseAddressOfPlane(pixels, 0)!.load(as: UInt8.self)
            CVPixelBufferUnlockBaseAddress(pixels, .readOnly)
            lock.withLock { values.append((CMSampleBufferGetPresentationTimeStamp(sample).seconds, value)) }
        }
    }

    private func frame(_ pts: Double, value: UInt8 = 90,
                       format: OSType = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) throws -> CMSampleBuffer {
        var pixels: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault, 64, 48, format,
            [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary, &pixels), kCVReturnSuccess)
        let image = try XCTUnwrap(pixels)
        CVPixelBufferLockBaseAddress(image, [])
        for plane in 0..<CVPixelBufferGetPlaneCount(image) {
            memset(CVPixelBufferGetBaseAddressOfPlane(image, plane), Int32(value),
                   CVPixelBufferGetBytesPerRowOfPlane(image, plane) * CVPixelBufferGetHeightOfPlane(image, plane))
        }
        CVPixelBufferUnlockBaseAddress(image, [])
        CVBufferSetAttachment(image, kCVImageBufferColorPrimariesKey,
                              kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
        var description: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
            imageBuffer: image, formatDescriptionOut: &description), noErr)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMTime(seconds: pts, preferredTimescale: 600), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
            imageBuffer: image, formatDescription: try XCTUnwrap(description), sampleTiming: &timing,
            sampleBufferOut: &sample), noErr)
        return try XCTUnwrap(sample)
    }

    func testMCPREV1006BlockedWriterDoesNotBlockPreviewOrRetainCameraPixels() async throws {
        let queue = MultiCameraRecordingFrameQueue(label: "MCPREV1006.blocked")
        let started = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let results = Results()
        let original = try frame(1)
        queue.submit(original) { sample in
            started.signal()
            _ = release.wait(timeout: .now() + 3)
            results.add(sample)
        }
        XCTAssertEqual(started.wait(timeout: .now() + 1), .success)
        let cameraPixels = try XCTUnwrap(CMSampleBufferGetImageBuffer(original))
        CVPixelBufferLockBaseAddress(cameraPixels, [])
        memset(CVPixelBufferGetBaseAddressOfPlane(cameraPixels, 0), 0,
               CVPixelBufferGetBytesPerRowOfPlane(cameraPixels, 0) * CVPixelBufferGetHeightOfPlane(cameraPixels, 0))
        CVPixelBufferUnlockBaseAddress(cameraPixels, [])
        var previewDelivered = false
        let before = ProcessInfo.processInfo.systemUptime
        queue.submit(try frame(2), preview: { _ in previewDelivered = true }) { results.add($0) }
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - before, 0.06)
        XCTAssertTrue(previewDelivered)
        XCTAssertTrue(results.lock.withLock { results.values.isEmpty })
        release.signal()
        await queue.drain()
        XCTAssertEqual(results.values.map(\.0), [1, 2])
        XCTAssertEqual(results.values.map(\.1), [90, 90])
        XCTAssertEqual(queue.readback()["ordered_pressure_drains"], "0")
        XCTAssertEqual(queue.readback()["pending_frames"], "0")
    }

    func testMCPREV1006BoundedPressurePreservesEveryFrameInOrderBeforeDrain() async throws {
        let queue = MultiCameraRecordingFrameQueue(label: "MCPREV1006.pressure", maximumQueuedFrames: 1)
        let started = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let results = Results()
        queue.submit(try frame(1)) { sample in
            started.signal()
            _ = release.wait(timeout: .now() + 3)
            results.add(sample)
        }
        XCTAssertEqual(started.wait(timeout: .now() + 1), .success)
        let preview = expectation(description: "Preview precedes an ordered pressure drain")
        let completed = expectation(description: "All admitted frames completed")
        let second = try frame(2)
        DispatchQueue(label: "MCPREV1006.producer").async {
            queue.submit(second, preview: { _ in preview.fulfill() }) { results.add($0) }
            completed.fulfill()
        }
        await fulfillment(of: [preview], timeout: 1)
        XCTAssertEqual(queue.readback()["maximum_pending_frames"], "1")
        XCTAssertEqual(queue.readback()["ordered_pressure_drains"], "1")
        release.signal()
        await fulfillment(of: [completed], timeout: 2)
        await queue.drain()
        XCTAssertEqual(results.values.map(\.0), [1, 2])
        XCTAssertEqual(queue.readback()["pending_frames"], "0")
    }

    func testMCPREV1006OwnedFramesPreserveEightAndTenBitFormatColorTimingAndAttachments() async throws {
        for type in [kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                     kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange] {
            let source = try frame(7.5, format: type)
            CMSetAttachment(source, key: "MCPREV1006.metadata" as CFString,
                            value: "preserved" as CFString, attachmentMode: kCMAttachmentMode_ShouldPropagate)
            let queue = MultiCameraRecordingFrameQueue(label: "MCPREV1006.format.\(type)")
            queue.submit(source) { owned in
                let pixels = CMSampleBufferGetImageBuffer(owned)!
                XCTAssertFalse(pixels === CMSampleBufferGetImageBuffer(source))
                XCTAssertEqual(CVPixelBufferGetPixelFormatType(pixels), type)
                XCTAssertEqual(CVPixelBufferGetWidth(pixels), 64)
                XCTAssertEqual(CVPixelBufferGetHeight(pixels), 48)
                XCTAssertEqual(CMSampleBufferGetPresentationTimeStamp(owned), CMSampleBufferGetPresentationTimeStamp(source))
                XCTAssertEqual(CMSampleBufferGetDuration(owned), CMSampleBufferGetDuration(source))
                XCTAssertEqual(CMGetAttachment(owned, key: "MCPREV1006.metadata" as CFString,
                    attachmentModeOut: nil) as? String, "preserved")
                XCTAssertEqual(CMGetAttachment(owned, key: MultiCameraRecordingFrameQueue.ownedBufferAttachmentKey as CFString,
                    attachmentModeOut: nil) as? Bool, true)
                XCTAssertEqual(CVBufferCopyAttachment(pixels, kCVImageBufferColorPrimariesKey,
                    nil) as? String, kCVImageBufferColorPrimaries_ITU_R_2020 as String)
                XCTAssertTrue(CMVideoFormatDescriptionMatchesImageBuffer(CMSampleBufferGetFormatDescription(owned)!, imageBuffer: pixels))
            }
            await queue.drain()
            XCTAssertEqual(queue.readback()["owned_copies"], "1")
            XCTAssertEqual(queue.readback()["copy_failures"], "0")
        }
    }
}
