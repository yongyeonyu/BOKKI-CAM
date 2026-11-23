import AVFoundation
import Foundation
import XCTest
@testable import VideoModeRuntime

// RELFIX1123: a reported mid-take writer failure hands the written part on as the take; a writer that never
// wrote a frame still fails the take, and the report stays readable for an observer installed later.
final class TimeLapseWriterFailureTakeTests: XCTestCase {
    func testReportedFailureWithoutFramesStillFailsAndIsReadableLater() async throws {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("missing-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("timelapse.mov")
        let recorder = TimeLapseRecordingCoordinator(
            outputURL: outputURL, playbackFrameRate: 30, captureIntervalSeconds: 0.5, videoCodec: .hevc,
            hdrEnabled: false, rotationAngle: 0, metadata: [])
        XCTAssertNil(recorder.reportedFailureDescription)
        let reported = expectation(description: "failure reported")
        recorder.setFailureHandler { _ in reported.fulfill() }
        for index in 0..<4 { recorder.append(try makeSample(seconds: Double(index))) }
        await fulfillment(of: [reported], timeout: 2)
        XCTAssertNotNil(recorder.reportedFailureDescription, "an observer set after the report can still learn it")
        do {
            let summary = try await recorder.finish()
            XCTFail("No frame was written, so there is no take: \(summary.outputURL.lastPathComponent)")
        } catch let error as TimeLapseRecordingError {
            guard case .captureFailed = error else { return XCTFail("Unexpected error: \(error)") }
        }
    }

    func testUnreportedTakeHasNoEndedEarlyReport() throws {
        let recorder = TimeLapseRecordingCoordinator(
            outputURL: FileManager.default.temporaryDirectory.appendingPathComponent("unused-\(UUID().uuidString).mov"),
            playbackFrameRate: 30, captureIntervalSeconds: 0.5, videoCodec: .hevc,
            hdrEnabled: false, rotationAngle: 0, metadata: [])
        XCTAssertNil(recorder.reportedFailureDescription)
        XCTAssertEqual(TimeLapseRecordingCoordinator.endedEarlyMetadataKey, "writer_failed_mid_take")
        recorder.cancel()
    }

    private func makeSample(seconds: Double) throws -> CMSampleBuffer {
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixelBuffer)
        let buffer = try XCTUnwrap(pixelBuffer)
        var format: CMFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format)
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: 600),
            decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: buffer, formatDescription: try XCTUnwrap(format),
            sampleTiming: &timing, sampleBufferOut: &sample)
        return try XCTUnwrap(sample)
    }
}
