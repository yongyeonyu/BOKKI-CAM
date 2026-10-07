import CameraContracts
import XCTest
@testable import VideoModes

final class VideoModeSelectionPolicyTests: XCTestCase {
    func testFPSSEL1007OrdinaryVideoAppliesSixtyBeforeRecording() {
        for mode in [CameraMode.video, .creator, .cinematic, .dualAspect] {
            XCTAssertEqual(VideoModeSelectionPolicy.captureFrameRate(
                forRequestedCaptureFrameRate: 60, preparesRecording: false, mode: mode), 60)
            XCTAssertEqual(VideoModeSelectionPolicy.captureFrameRate(
                forRequestedCaptureFrameRate: 60, preparesRecording: true, mode: mode), 60)
        }
        XCTAssertEqual(VideoModeSelectionPolicy.captureFrameRate(
            forRequestedCaptureFrameRate: 240, preparesRecording: false, mode: .slowMotion), 30)
    }

    func testFPSSEL1007CinematicMenuUsesItsOwnRange() {
        let candidates: [Double] = [24, 25, 30, 60]
        XCTAssertEqual(VideoModeSelectionPolicy.frameRateOptions(for: .cinematic,
            candidates: candidates, minimum: 1, maximum: 60,
            cinematicMinimum: 24, cinematicMaximum: 30), [24, 25, 30])
        XCTAssertEqual(VideoModeSelectionPolicy.frameRateOptions(for: .cinematic,
            candidates: candidates, minimum: 1, maximum: 120,
            cinematicMinimum: 24, cinematicMaximum: 60), candidates)
        XCTAssertEqual(VideoModeSelectionPolicy.frameRateOptions(for: .cinematic,
            candidates: candidates, minimum: 1, maximum: 60), [])
        XCTAssertEqual(VideoModeSelectionPolicy.frameRateOptions(for: .video,
            candidates: candidates, minimum: 1, maximum: 60), candidates)
    }

    func testFPSSEL1007PortraitAndLandscapeReferToTheSameCaptureRaster() {
        XCTAssertTrue(VideoModeSelectionPolicy.sameRaster(3840, 2160, as: 2160, 3840))
        XCTAssertTrue(VideoModeSelectionPolicy.sameRaster(3840, 2160, as: 3840, 2160))
        XCTAssertFalse(VideoModeSelectionPolicy.sameRaster(3840, 2160, as: 2160, 2880))
    }

    func testResolvedFrameRateKeepsModeSpecificRulesInOnePolicy() {
        XCTAssertEqual(VideoModeSelectionPolicy.resolvedFrameRate(for: .slowMotion, requestedFrameRate: 60), 120)
        XCTAssertEqual(VideoModeSelectionPolicy.resolvedFrameRate(for: .slowMotion, requestedFrameRate: 240), 240)
        XCTAssertEqual(VideoModeSelectionPolicy.resolvedFrameRate(for: .spatialVideo, requestedFrameRate: 60), 30)
        XCTAssertEqual(VideoModeSelectionPolicy.resolvedFrameRate(for: .timeLapse, requestedFrameRate: 120), 30)
        XCTAssertEqual(VideoModeSelectionPolicy.resolvedFrameRate(for: .cinematic, requestedFrameRate: 60), 60)
        XCTAssertEqual(VideoModeSelectionPolicy.resolvedFrameRate(for: .video, requestedFrameRate: 60), 60)
    }

    func testCaptureFrameRateCapsIdlePreviewButPreservesRecordingRate() {
        XCTAssertEqual(
            VideoModeSelectionPolicy.captureFrameRate(
                forRequestedCaptureFrameRate: 120,
                preparesRecording: false
            ),
            30
        )
        XCTAssertEqual(
            VideoModeSelectionPolicy.captureFrameRate(
                forRequestedCaptureFrameRate: 120,
                preparesRecording: true
            ),
            120
        )
        XCTAssertEqual(
            VideoModeSelectionPolicy.captureFrameRate(
                forRequestedCaptureFrameRate: 24,
                preparesRecording: false
            ),
            24
        )
        XCTAssertEqual(
            VideoModeSelectionPolicy.captureFrameRate(
                forRequestedCaptureFrameRate: 0,
                preparesRecording: true
            ),
            30
        )
        XCTAssertEqual(
            VideoModeSelectionPolicy.captureFrameRate(
                forRequestedCaptureFrameRate: .nan,
                preparesRecording: true
            ),
            30
        )
    }

    func testSlowMotionKeepsHigherRequestedRateAndSetsHDOutput() {
        var settings = CaptureSettings(mode: .slowMotion, frameRate: 240)
        VideoModeSelectionPolicy.applySelectionDefaults(for: .slowMotion, to: &settings)
        XCTAssertEqual(settings.width, 1_920)
        XCTAssertEqual(settings.height, 1_080)
        XCTAssertEqual(settings.frameRate, 240)
    }

    func testSpatialVideoAndCinematicUseStabilizedThirtyFPSDefaults() {
        var spatial = CaptureSettings(mode: .spatialVideo, frameRate: 60)
        VideoModeSelectionPolicy.applySelectionDefaults(for: .spatialVideo, to: &spatial)
        XCTAssertEqual(spatial.width, 1_920)
        XCTAssertEqual(spatial.height, 1_080)
        XCTAssertEqual(spatial.frameRate, 30)
        XCTAssertTrue(spatial.stabilizationEnabled)

        var cinematic = CaptureSettings(mode: .cinematic, frameRate: 60)
        VideoModeSelectionPolicy.applySelectionDefaults(for: .cinematic, to: &cinematic)
        XCTAssertEqual(cinematic.frameRate, 30)
        XCTAssertTrue(cinematic.stabilizationEnabled)
    }

    func testTimeLapseAndStandardVideoKeepTheirExistingDefaults() {
        var timeLapse = CaptureSettings(mode: .timeLapse, frameRate: 60, videoCodec: .h264)
        VideoModeSelectionPolicy.applySelectionDefaults(for: .timeLapse, to: &timeLapse)
        XCTAssertEqual(timeLapse.frameRate, 30)
        XCTAssertEqual(timeLapse.videoCodec, .hevc)

        var video = CaptureSettings(mode: .video, frameRate: 120)
        VideoModeSelectionPolicy.applySelectionDefaults(for: .video, to: &video)
        XCTAssertEqual(video.frameRate, 30)
        video.frameRate = 60
        VideoModeSelectionPolicy.applySelectionDefaults(for: .video, to: &video)
        XCTAssertEqual(video.frameRate, 60)
    }
}
