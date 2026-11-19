import AVFoundation
import Foundation
import XCTest
@testable import VideoModes
import VideoModeRuntime

final class TimeLapseRecordingCoordinatorTests: XCTestCase {
    func testFinishWithoutFramesRejectsTakeAndRemovesOutput() async {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("timelapse-empty-\(UUID().uuidString).mov")
        let recorder = makeRecorder(outputURL: outputURL)

        do {
            _ = try await recorder.finish()
            XCTFail("An empty take must not produce a movie.")
        } catch let error as TimeLapseRecordingError {
            XCTAssertEqual(error, .noFrames)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        XCTAssertFalse(FileManager.default.fileExists(atPath: outputURL.path))
    }

    func testCancelDeletesPartialOutputAndPreventsFinalization() async throws {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("timelapse-cancel-\(UUID().uuidString).mov")
        try Data("partial".utf8).write(to: outputURL)
        let recorder = makeRecorder(outputURL: outputURL)

        recorder.cancel()
        XCTAssertFalse(FileManager.default.fileExists(atPath: outputURL.path))
        do {
            _ = try await recorder.finish()
            XCTFail("A cancelled take must not be finalized.")
        } catch let error as TimeLapseRecordingError {
            XCTAssertEqual(error, .notRecording)
        }
    }

    // PAIDQA1120: a writer that cannot start reports once while the take runs.
    func testWriterFailureIsReportedOnceWhileRecording() throws {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("missing-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("timelapse.mov")
        let recorder = makeRecorder(outputURL: outputURL)
        let reported = expectation(description: "failure reported")
        reported.assertForOverFulfill = true
        recorder.setFailureHandler { _ in reported.fulfill() }
        for index in 0..<4 {
            recorder.append(try makeSample(seconds: Double(index)))
        }
        wait(for: [reported], timeout: 2)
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

    private func makeRecorder(outputURL: URL) -> TimeLapseRecordingCoordinator {
        TimeLapseRecordingCoordinator(
            outputURL: outputURL,
            playbackFrameRate: 30,
            captureIntervalSeconds: 0.5,
            videoCodec: .hevc,
            hdrEnabled: false,
            rotationAngle: 0,
            metadata: []
        )
    }
}
