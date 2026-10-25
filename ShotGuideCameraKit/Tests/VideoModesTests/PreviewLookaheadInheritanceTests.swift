import CameraContracts
import XCTest
@testable import VideoModes

// LAT6025: at 60fps the video data output is also the recording source, so the preview
// inherits the recording rung. A lookahead rung then delays the viewfinder by about a
// second, which is the lag this rule removes.
final class PreviewLookaheadInheritanceTests: XCTestCase {
    private func inherits(
        sharesHighRateMovieData: Bool = true,
        fps: Double = 60,
        intent: VideoStabilizationIntent = .on,
        recordingPreference: VideoConnectionStabilizationPreference? = nil
    ) -> Bool {
        VideoModeStabilizationPolicy.previewInheritsRecordingLookahead(
            sharesHighRateMovieData: sharesHighRateMovieData, requestedFPS: fps,
            intent: intent, recordingPreference: recordingPreference)
    }

    func testOnlyTheExtendedAlgorithmsLookAhead() {
        XCTAssertTrue(VideoConnectionStabilizationPreference.cinematicExtended.usesLookahead)
        XCTAssertTrue(VideoConnectionStabilizationPreference.cinematicExtendedEnhanced.usesLookahead)
    }

    func testCausalAndOffModesDoNotLookAhead() {
        // `.automatic` is excluded on purpose: STBAUT1011 resolves it to lowLatency or
        // standard before it reaches a connection, so it never picks a lookahead path.
        for preference: VideoConnectionStabilizationPreference in
            [.off, .standard, .cinematic, .previewOptimized, .lowLatency, .automatic] {
            XCTAssertFalse(preference.usesLookahead, "\(preference.rawValue) must not look ahead")
        }
    }

    func testSixtyFPSOnLooksAheadSoTheTapStops() {
        XCTAssertTrue(inherits())
    }

    func testThirtyFPSOnKeepsTheStabilizedTap() {
        // The 30fps route records from MovieFileOutput, so the data output stays an
        // independent preview tap and can use a causal algorithm.
        XCTAssertFalse(inherits(fps: 30))
    }

    func testTheFullSensorAndAspectCropRoutesKeepTheirTap() {
        // Those routes share the writer too, but on the measured device they resolve to
        // `.off`/`.standard`: stopping their tap costs a stabilized preview for no gain.
        XCTAssertFalse(inherits(fps: 30))
        XCTAssertFalse(inherits(fps: 24))
    }

    func testOffIntentNeverSuppressesTheTap() {
        XCTAssertFalse(inherits(intent: .off))
    }

    func testAFormatThatFallsBackToStandardDoesNotInheritLookahead() {
        // A format that cannot run mode 3 resolves to `.standard`; the preview then gets
        // a causal algorithm and there is no delay to remove.
        XCTAssertFalse(inherits(recordingPreference: .standard))
    }

    func testResolvedLookaheadRungSuppressesTheTapForBothEnabledIntents() {
        for (intent, rung): (VideoStabilizationIntent, VideoConnectionStabilizationPreference) in
            [(.on, .cinematicExtended), (.action, .cinematicExtendedEnhanced)] {
            XCTAssertTrue(inherits(intent: intent, recordingPreference: rung),
                "\(intent.rawValue) on \(rung.rawValue) must stop the tap")
        }
    }

    func testANonNumericFrameRateKeepsTheTap() {
        // `frameRate == 0` is the "device maximum" sentinel; it must not be read as >= 60.
        XCTAssertFalse(inherits(fps: 0))
        XCTAssertFalse(inherits(fps: .nan))
        XCTAssertFalse(inherits(fps: .infinity))
    }

    func testTheSuppressedTapLeavesTheRecordingRequestUnchanged() {
        // The rule only decides whether software frames drive the preview. The rung the
        // take asks for is resolved independently, so a suppressed tap cannot soften it.
        let resolution = VideoModeStabilizationPolicy.resolution(
            intent: .on, mode: .video, horizonLockEnabled: false,
            supports: { $0 == .cinematicExtended || $0 == .standard })
        XCTAssertEqual(resolution.resolved, .cinematicExtended)
        XCTAssertTrue(inherits(recordingPreference: resolution.resolved))
    }
}
