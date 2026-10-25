import CameraContracts
import XCTest
@testable import VideoModes

// LUTSTYLE1026: a LUT needs delivered frames, and a lookahead take refuses to deliver
// them. Before this rule the LUT simply won, which put the viewfinder back on the
// recording algorithm and restored the delay LAT6025 removed.
final class LUTPreviewLookaheadPolicyTests: XCTestCase {
    private func lutFramesRequired(
        lutRequiresFrames: Bool = true,
        sharesHighRateMovieData: Bool = true,
        intent: VideoStabilizationIntent = .on,
        recordingPreference: VideoConnectionStabilizationPreference? = nil
    ) -> Bool {
        VideoModeStabilizationPolicy.lutPreviewFramesRequired(
            lutRequiresFrames: lutRequiresFrames,
            sharesHighRateMovieData: sharesHighRateMovieData,
            intent: intent, recordingPreference: recordingPreference)
    }

    func testAnIdentityLUTNeverAsksForFrames() {
        // `RegionalLUTPreference.requiresPreviewFrames` already answers false for identity,
        // and the policy must not invent a request for it.
        XCTAssertFalse(lutFramesRequired(lutRequiresFrames: false))
        XCTAssertFalse(lutFramesRequired(lutRequiresFrames: false, sharesHighRateMovieData: false))
    }

    func testALUTKeepsItsFramesWhenTheRouteHasNoLookahead() {
        // A 1080p30 take records from MovieFileOutput, so the data output is still an
        // independent preview tap: styling it costs nothing.
        XCTAssertTrue(lutFramesRequired(sharesHighRateMovieData: false))
    }

    func testALUTYieldsToTheLookaheadOnASharedWriter() {
        // 4K60 with a shared writer, or a 4K 4:3 take at 30fps: the tap is the recording
        // algorithm, so the styled preview would be about a second late.
        XCTAssertFalse(lutFramesRequired())
        XCTAssertFalse(lutFramesRequired(recordingPreference: .cinematicExtendedEnhanced))
    }

    func testTheActionModeLUTDoesNotUndoTheActionPreviewRule() {
        // ACTLAT1025 keeps Action's viewfinder on the native layer. A LUT used to put it
        // back on the data output without any measurement behind the change.
        XCTAssertFalse(lutFramesRequired(intent: .action,
                                        recordingPreference: .cinematicExtendedEnhanced))
        XCTAssertFalse(lutFramesRequired(intent: .action, recordingPreference: .cinematicExtended))
    }

    func testARungWithoutLookaheadStillGetsTheLUTPreview() {
        // A format that cannot run mode 3/5 resolves to `.standard`; there is no delay to
        // trade away, so the styled preview stays.
        XCTAssertTrue(lutFramesRequired(recordingPreference: .standard))
        XCTAssertTrue(lutFramesRequired(recordingPreference: .off))
    }

    func testStabilizationOffKeepsTheLUTPreview() {
        XCTAssertTrue(lutFramesRequired(intent: .off))
    }

    func testTheTradeOffIsOnlyEverAboutThePreviewNotTheTake() {
        // The recorded file still carries the LUT: this rule decides preview frames only,
        // and it must not touch the rung the take asks for.
        let resolution = VideoModeStabilizationPolicy.resolution(
            intent: .action, mode: .video, horizonLockEnabled: false,
            supports: { $0 == .cinematicExtendedEnhanced || $0 == .standard })
        XCTAssertEqual(resolution.resolved, .cinematicExtendedEnhanced)
        XCTAssertFalse(lutFramesRequired(intent: resolution.requested,
                                        recordingPreference: resolution.resolved))
    }
}
