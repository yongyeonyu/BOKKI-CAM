import XCTest
@testable import VideoModes

/// VIDLIVE1112 (user: a LUT video is always graded live): a take graded on the GPU never asks for a lookahead rung,
/// so its frames are not a second late; stabilization stays on at the standard rung.
final class LiveLUTStabilizationPolicyTests: XCTestCase {
    func testLiveGradeKeepsStandardStabilizationForOnAndAction() {
        for intent in [VideoStabilizationIntent.on, .action] {
            let resolution = VideoModeStabilizationPolicy.resolution(
                intent: intent, mode: .video, horizonLockEnabled: false, avoidsLookahead: true) { _ in true }
            XCTAssertEqual(resolution.resolved, .standard, "\(intent)")
            XCTAssertFalse(resolution.candidates.contains { $0.usesLookahead }, "\(intent)")
        }
    }

    func testWithoutALiveGradeTheLadderIsUnchanged() {
        let resolution = VideoModeStabilizationPolicy.resolution(
            intent: .on, mode: .video, horizonLockEnabled: false) { _ in true }
        XCTAssertEqual(resolution.resolved, .cinematicExtended)
    }

    func testOffStaysOff() {
        let resolution = VideoModeStabilizationPolicy.resolution(
            intent: .off, mode: .video, horizonLockEnabled: false, avoidsLookahead: true) { _ in true }
        XCTAssertEqual(resolution.resolved, .off)
    }

    /// The viewfinder's frame tap stays open for a live take: the standard rung has no lookahead.
    func testPreviewTapStaysOpenForTheStandardRung() {
        XCTAssertFalse(VideoModeStabilizationPolicy.previewInheritsRecordingLookahead(
            sharesHighRateMovieData: true, intent: .on, recordingPreference: .standard))
        XCTAssertTrue(VideoModeStabilizationPolicy.lutPreviewFramesRequired(
            lutRequiresFrames: true, sharesHighRateMovieData: true, intent: .on, recordingPreference: .standard))
    }
}
