import CameraContracts
import XCTest
@testable import VideoModes

// SPDOPT1021: a 4K take that needs an aspect crop uses the writer that crops while encoding,
// so Stop does not re-export the whole file.
final class SharedMovieDataAspectCropPolicyTests: XCTestCase {
    func testFourKSixteenByNineSourceNeedsAFourByThreeCrop() {
        XCTAssertTrue(VideoModeStabilizationPolicy.needsWriterAspectCrop(
            width: 3840, height: 2160, landscapeRatio: 4.0 / 3.0))
        XCTAssertTrue(VideoModeStabilizationPolicy.needsWriterAspectCrop(
            width: 3840, height: 2160, landscapeRatio: 1.0))
    }

    func testNativeFourByThreeSourceNeedsNoCrop() {
        XCTAssertFalse(VideoModeStabilizationPolicy.needsWriterAspectCrop(
            width: 4032, height: 3024, landscapeRatio: 4.0 / 3.0))
    }

    func testSixteenByNineAndMissingRatioNeedNoCrop() {
        XCTAssertFalse(VideoModeStabilizationPolicy.needsWriterAspectCrop(
            width: 3840, height: 2160, landscapeRatio: nil))
        XCTAssertFalse(VideoModeStabilizationPolicy.needsWriterAspectCrop(
            width: 3840, height: 2160, landscapeRatio: 16.0 / 9.0))
    }

    /// IP11NIGHT1101: a 10-minute FHD 4:3 take waited 88 s for the after-Stop export on iPhone 11 Pro.
    func testBelowFourKAlsoCropsInTheWriter() {
        XCTAssertTrue(VideoModeStabilizationPolicy.needsWriterAspectCrop(
            width: 1920, height: 1080, landscapeRatio: 4.0 / 3.0))
        XCTAssertTrue(VideoModeStabilizationPolicy.needsWriterAspectCrop(
            width: 2560, height: 1440, landscapeRatio: 1.0))
        XCTAssertFalse(VideoModeStabilizationPolicy.needsWriterAspectCrop(
            width: 1920, height: 1080, landscapeRatio: 16.0 / 9.0))
    }

    func testInvalidInputsNeedNoCrop() {
        XCTAssertFalse(VideoModeStabilizationPolicy.needsWriterAspectCrop(
            width: 0, height: 2160, landscapeRatio: 4.0 / 3.0))
        XCTAssertFalse(VideoModeStabilizationPolicy.needsWriterAspectCrop(
            width: 3840, height: 2160, landscapeRatio: 0))
        XCTAssertFalse(VideoModeStabilizationPolicy.needsWriterAspectCrop(
            width: 3840, height: 2160, landscapeRatio: .nan))
    }

    func testSharedMovieDataFollowsTheCropOnlyForPlainVideo() {
        func shared(
            mode: CameraMode = .video, horizon: Bool = false, interval: Double = 0,
            width: Int = 3840, height: Int = 2160, ratio: Double? = 4.0 / 3.0
        ) -> Bool {
            VideoModeStabilizationPolicy.requiresSharedHighRateMovieData(
                mode: mode, horizonLockEnabled: horizon, timeLapseIntervalSeconds: interval,
                requestedFPS: 30, requestedWidth: width, requestedHeight: height,
                requestedLandscapeCropRatio: ratio)
        }
        XCTAssertTrue(shared())
        XCTAssertFalse(shared(ratio: nil))
        XCTAssertTrue(shared(width: 1920, height: 1080))   // IP11NIGHT1101: below 4K too
        XCTAssertFalse(shared(horizon: true))
        XCTAssertFalse(shared(interval: 1))
        XCTAssertFalse(shared(mode: .cinematic))
        // The existing 60 fps and 12 MP routes keep working without a crop ratio.
        XCTAssertTrue(VideoModeStabilizationPolicy.requiresSharedHighRateMovieData(
            mode: .video, horizonLockEnabled: false, timeLapseIntervalSeconds: 0, requestedFPS: 60))
        XCTAssertTrue(VideoModeStabilizationPolicy.requiresSharedHighRateMovieData(
            mode: .video, horizonLockEnabled: false, timeLapseIntervalSeconds: 0,
            requestedFPS: 30, requestedWidth: 4032, requestedHeight: 3024))
    }
}
