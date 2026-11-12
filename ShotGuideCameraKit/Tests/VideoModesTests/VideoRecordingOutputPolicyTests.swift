import CameraContracts
import XCTest
import VideoModes

final class VideoRecordingOutputPolicyTests: XCTestCase {
    // SAVEHW1101 / DALIVE1107
    func testLiveGradeWritesFromDataOutputTruthTable() {
        for mode in [CameraMode.video, .dualAspect, .cinematic, .slowMotion, .timeLapse, .creator, .dualCapture] {
            for live in [true, false] {
                for horizon in [true, false] {
                    for interval in [0.0, 1.0] {
                        let expected = live && (mode == .video || mode == .dualAspect) && !horizon && interval == 0
                        XCTAssertEqual(
                            VideoRecordingOutputPolicy.liveGradeWritesFromDataOutput(
                                liveLUTRecording: live, mode: mode, horizonLockEnabled: horizon,
                                timeLapseIntervalSeconds: interval),
                            expected, "\(mode.rawValue) live=\(live) horizon=\(horizon) interval=\(interval)")
                    }
                }
            }
        }
    }

    private func shares(
        live: Bool, mode: CameraMode = .video, horizon: Bool = false, interval: Double = 0,
        fps: Double = 30, width: Int = 1920, height: Int = 1080, crop: Double? = nil
    ) -> Bool {
        VideoRecordingOutputPolicy.sharesHighRateMovieData(
            liveLUTRecording: live, mode: mode, horizonLockEnabled: horizon, timeLapseIntervalSeconds: interval,
            requestedFPS: fps, requestedWidth: width, requestedHeight: height, requestedLandscapeCropRatio: crop)
    }

    func testSharesHighRateMovieDataAddsLiveGradeToTheSharedWriterRule() {
        // A plain FHD/30 16:9 take records from MovieFileOutput unless it is graded live.
        XCTAssertFalse(shares(live: false))
        XCTAssertTrue(shares(live: true))
        // DALIVE1107: Dual Aspect only through the live grade.
        XCTAssertFalse(shares(live: false, mode: .dualAspect, fps: 60))
        XCTAssertTrue(shares(live: true, mode: .dualAspect))
        // Horizon and Time-lapse keep their own writers, live grade or not.
        XCTAssertFalse(shares(live: true, horizon: true, fps: 60))
        XCTAssertFalse(shares(live: true, interval: 2, fps: 60))
        // Without the live grade the existing rule decides: 60 fps, above 4K, or a writer aspect crop.
        XCTAssertTrue(shares(live: false, fps: 60))
        XCTAssertTrue(shares(live: false, width: 4032, height: 3024))
        XCTAssertTrue(shares(live: false, crop: 4.0 / 3.0))
        XCTAssertFalse(shares(live: false, crop: 16.0 / 9.0))
        XCTAssertFalse(shares(live: false, mode: .cinematic, fps: 60))
        XCTAssertFalse(shares(live: true, mode: .cinematic, fps: 60))
    }

    func testSharesHighRateMovieDataMatchesTheSharedWriterRuleWhenNotGradedLive() {
        for mode in [CameraMode.video, .dualAspect, .cinematic, .slowMotion] {
            for horizon in [true, false] {
                for fps in [0.0, 30, 60, 120] {
                    XCTAssertEqual(
                        shares(live: false, mode: mode, horizon: horizon, fps: fps),
                        VideoModeStabilizationPolicy.requiresSharedHighRateMovieData(
                            mode: mode, horizonLockEnabled: horizon, timeLapseIntervalSeconds: 0, requestedFPS: fps,
                            requestedWidth: 1920, requestedHeight: 1080, requestedLandscapeCropRatio: nil),
                        "\(mode.rawValue) horizon=\(horizon) fps=\(fps)")
                }
            }
        }
    }

    // GRIDNIGHT1112
    func testRecordsFromVideoDataOutputTruthTable() {
        func records(
            _ mode: CameraMode, single: CameraMode? = nil, horizon: Bool = false, interval: Double = 0,
            shares: Bool = false
        ) -> Bool {
            VideoRecordingOutputPolicy.recordsFromVideoDataOutput(
                mode: mode, singleCameraMode: single ?? mode, horizonLockEnabled: horizon,
                timeLapseIntervalSeconds: interval, sharesHighRateMovieData: shares)
        }
        XCTAssertFalse(records(.video))
        XCTAssertTrue(records(.timeLapse))
        XCTAssertTrue(records(.video, interval: 1))
        XCTAssertTrue(records(.video, horizon: true))
        XCTAssertTrue(records(.video, shares: true))
        // A Creator single sensor is Video for the graph.
        XCTAssertTrue(records(.creator, single: .video, horizon: true))
        XCTAssertFalse(records(.creator, single: .video))
        // Horizon alone moves only Video to the data output.
        XCTAssertFalse(records(.cinematic, horizon: true))
        XCTAssertFalse(records(.slowMotion, horizon: true))
        XCTAssertTrue(records(.dualAspect, shares: true))
        XCTAssertFalse(records(.dualAspect))
    }
}
