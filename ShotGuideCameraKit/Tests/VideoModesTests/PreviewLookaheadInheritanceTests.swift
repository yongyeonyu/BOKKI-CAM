import CameraContracts
import XCTest
@testable import VideoModes

// LAT6025: when the video data output is also the recording source, the preview inherits
// the recording rung. A lookahead rung then delays the viewfinder by about a second, which
// is the lag this rule removes.
final class PreviewLookaheadInheritanceTests: XCTestCase {
    private func inherits(
        sharesHighRateMovieData: Bool = true,
        intent: VideoStabilizationIntent = .on,
        recordingPreference: VideoConnectionStabilizationPreference? = nil
    ) -> Bool {
        VideoModeStabilizationPolicy.previewInheritsRecordingLookahead(
            sharesHighRateMovieData: sharesHighRateMovieData,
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

    func testASharedWriterWithALookaheadRungStopsTheTap() {
        XCTAssertTrue(inherits())
    }

    func testARouteThatDoesNotShareTheWriterKeepsTheTap() {
        // A 1080p30 take records from MovieFileOutput, so the data output stays an
        // independent preview tap and may use a causal algorithm.
        XCTAssertFalse(inherits(sharesHighRateMovieData: false))
    }

    /// The regression this rule shipped with: it keyed the decision on `requestedFPS >= 60`,
    /// so the route a default-settings 4K 4:3 take actually selects kept the tap — and the
    /// ~1s viewfinder delay — at 30fps. Measured on an 18 Pro Max: 4K + 4:3 resolves to the
    /// full-sensor `4032x3024` format, which is above 4K and so shares the writer.
    func testAFourByThreeFourKTakeSharesTheWriterAtThirtyFPS() {
        let fullSensor = VideoModeStabilizationPolicy.requiresSharedHighRateMovieData(
            mode: .video, horizonLockEnabled: false, timeLapseIntervalSeconds: 0,
            requestedFPS: 30, requestedWidth: 4032, requestedHeight: 3024,
            requestedLandscapeCropRatio: nil)
        XCTAssertTrue(fullSensor, "4032x3024 at 30fps is written from the shared data output")

        let cropped = VideoModeStabilizationPolicy.requiresSharedHighRateMovieData(
            mode: .video, horizonLockEnabled: false, timeLapseIntervalSeconds: 0,
            requestedFPS: 30, requestedWidth: 3840, requestedHeight: 2160,
            requestedLandscapeCropRatio: 4.0 / 3.0)
        XCTAssertTrue(cropped, "a 4K 4:3 take that needs a writer crop shares it too")

        XCTAssertTrue(inherits(sharesHighRateMovieData: fullSensor),
            "so its viewfinder cannot be given a cheaper algorithm and the tap has to stop")
    }

    func testASixteenByNineFourKTakeAtThirtyFPSKeepsTheTap() {
        // 16:9 needs no writer crop, so at 30fps the writer stays on MovieFileOutput.
        let shared = VideoModeStabilizationPolicy.requiresSharedHighRateMovieData(
            mode: .video, horizonLockEnabled: false, timeLapseIntervalSeconds: 0,
            requestedFPS: 30, requestedWidth: 3840, requestedHeight: 2160,
            requestedLandscapeCropRatio: nil)
        XCTAssertFalse(shared)
        XCTAssertFalse(inherits(sharesHighRateMovieData: shared))
    }

    func testOffIntentNeverSuppressesTheTap() {
        XCTAssertFalse(inherits(intent: .off))
    }

    func testAFormatThatFallsBackToStandardDoesNotInheritLookahead() {
        // A format that cannot run mode 3 resolves to `.standard`; the preview then gets
        // a causal algorithm and there is no delay to remove.
        XCTAssertFalse(inherits(recordingPreference: .standard))
        XCTAssertFalse(inherits(recordingPreference: .off))
    }

    func testACallerWithoutTheResolvedRungIsConservativeOnPurpose() {
        // `stabilizedSingleCameraPreviewEnabled` cannot ask a connection what it supports,
        // so it passes nil and gets the ladder's strongest rung. The two answers differ for
        // a format that would have degraded to `.standard`, and that difference is the
        // accepted cost: the tap stops even though there is no delay to remove, which
        // costs a software-stabilized preview and never costs a second of lag.
        XCTAssertTrue(inherits(recordingPreference: nil))
        XCTAssertFalse(inherits(recordingPreference: .standard))
    }

    func testResolvedLookaheadRungSuppressesTheTapForBothEnabledIntents() {
        for (intent, rung): (VideoStabilizationIntent, VideoConnectionStabilizationPreference) in
            [(.on, .cinematicExtended), (.action, .cinematicExtendedEnhanced)] {
            XCTAssertTrue(inherits(intent: intent, recordingPreference: rung),
                "\(intent.rawValue) on \(rung.rawValue) must stop the tap")
        }
    }

    func testTheActionThermalGuardRungStillLooksAhead() {
        // On a hot device Action falls back from mode 5 to mode 3. Both look ahead, so the
        // thermal transition must not silently re-enable the tap mid-take.
        XCTAssertTrue(inherits(intent: .action, recordingPreference: .cinematicExtended))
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
