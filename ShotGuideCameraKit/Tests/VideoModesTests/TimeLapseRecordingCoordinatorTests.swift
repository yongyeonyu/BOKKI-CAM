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
