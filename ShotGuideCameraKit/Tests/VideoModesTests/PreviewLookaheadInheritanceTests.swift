import CameraContracts
import XCTest
@testable import VideoModes

// LAT6025: at 60fps the video data output is also the recording source, so the preview
// inherits the recording rung. A lookahead rung then delays the viewfinder by about a
// second, which is the lag this rule removes.
final class PreviewLookaheadInheritanceTests: XCTestCase {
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
        XCTAssertTrue(VideoModeStabilizationPolicy.previewInheritsRecordingLookahead(
            sharesHighRateMovieData: true, intent: .on))
    }

    func testThirtyFPSOnKeepsTheStabilizedTap() {
        // The 30fps route records from MovieFileOutput, so the data output stays an
        // independent preview tap and can use a causal algorithm.
        XCTAssertFalse(VideoModeStabilizationPolicy.previewInheritsRecordingLookahead(
            sharesHighRateMovieData: false, intent: .on))
    }

    func testOffIntentNeverSuppressesTheTap() {
        XCTAssertFalse(VideoModeStabilizationPolicy.previewInheritsRecordingLookahead(
            sharesHighRateMovieData: true, intent: .off))
    }

    func testAFormatThatFallsBackToStandardDoesNotInheritLookahead() {
        // A format that cannot run mode 3 resolves to `.standard`; the preview then gets
        // a causal algorithm and there is no delay to remove.
        XCTAssertFalse(VideoModeStabilizationPolicy.previewInheritsRecordingLookahead(
            sharesHighRateMovieData: true, intent: .on, recordingPreference: .standard))
    }

    func testResolvedLookaheadRungSuppressesTheTapForBothEnabledIntents() {
        for (intent, rung): (VideoStabilizationIntent, VideoConnectionStabilizationPreference) in
            [(.on, .cinematicExtended), (.action, .cinematicExtendedEnhanced)] {
            XCTAssertTrue(VideoModeStabilizationPolicy.previewInheritsRecordingLookahead(
                sharesHighRateMovieData: true, intent: intent, recordingPreference: rung),
                "\(intent.rawValue) on \(rung.rawValue) must stop the tap")
        }
    }

    func testTheSuppressedTapLeavesTheRecordingRequestUnchanged() {
        // The rule only decides whether software frames drive the preview. The rung the
        // take asks for is resolved independently, so a suppressed tap cannot soften it.
        let resolution = VideoModeStabilizationPolicy.resolution(
            intent: .on, mode: .video, horizonLockEnabled: false,
            supports: { $0 == .cinematicExtended || $0 == .standard })
        XCTAssertEqual(resolution.resolved, .cinematicExtended)
        XCTAssertTrue(VideoModeStabilizationPolicy.previewInheritsRecordingLookahead(
            sharesHighRateMovieData: true, intent: .on,
            recordingPreference: resolution.resolved))
    }
}
