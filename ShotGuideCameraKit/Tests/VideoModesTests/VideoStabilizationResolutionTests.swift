import CameraContracts
import XCTest
@testable import VideoModes

/// EISDEF1024: the ladder is the single source of truth for "hardware
/// stabilization on by default". It may only change the stabilization rung.
///
/// ACTMODE1024: the same ladder mechanism now carries a third user state. `On`
/// resolves `cinematicExtended → standard`; `Action` resolves
/// `cinematicExtendedEnhanced → cinematicExtended → standard`. Mode 5 is
/// reserved for Action so the third state is a real hardware difference.
final class VideoStabilizationResolutionTests: XCTestCase {
    private func resolve(
        _ intent: VideoStabilizationIntent = .on,
        mode: CameraMode = .video,
        horizon: Bool = false,
        thermal: VideoStabilizationThermalBand = .nominal,
        supports: (VideoConnectionStabilizationPreference) -> Bool
    ) -> VideoStabilizationResolution {
        VideoModeStabilizationPolicy.resolution(
            intent: intent, mode: mode, horizonLockEnabled: horizon,
            thermalBand: thermal, supports: supports)
    }

    // MARK: - EISDEF1024: On

    func testEISDEF1024OnLadderIsExtendedFirst() {
        let result = resolve { _ in true }
        XCTAssertEqual(result.resolved, .cinematicExtended)
        XCTAssertEqual(result.candidates, [.cinematicExtended, .standard])
        XCTAssertNil(result.reason)
        XCTAssertFalse(result.isDegraded)
        XCTAssertFalse(result.isTerminalOff)
    }

    func testEISDEF1024UnsupportedRungDescends() {
        let result = resolve { $0 != .cinematicExtended }
        XCTAssertEqual(result.resolved, .standard)
        XCTAssertEqual(result.reason, .formatUnsupported)
        XCTAssertTrue(result.isDegraded)
    }

    func testEISDEF1024NoRungLeavesTerminalOffWithReason() {
        let result = resolve { _ in false }
        XCTAssertEqual(result.resolved, .off)
        XCTAssertEqual(result.reason, .connectionUnsupported)
        XCTAssertTrue(result.isTerminalOff)
        XCTAssertTrue(result.remainingCandidates.isEmpty)
    }

    func testEISDEF1024RequestedOffNeverResolves() {
        let result = resolve(.off) { _ in true }
        XCTAssertEqual(result.resolved, .off)
        XCTAssertEqual(result.reason, .requestedOff)
        XCTAssertFalse(result.isTerminalOff)
        XCTAssertTrue(result.candidates.isEmpty)
    }

    func testEISDEF1024HorizonForcesHardwareOff() {
        let result = resolve(horizon: true) { _ in true }
        XCTAssertEqual(result.resolved, .off)
        XCTAssertEqual(result.reason, .horizonRollConflict)
        XCTAssertTrue(result.isTerminalOff)
    }

    func testEISDEF1024CinematicKeepsExtended() {
        let result = resolve(mode: .cinematic) { _ in true }
        XCTAssertEqual(result.resolved, .cinematicExtended)
        XCTAssertEqual(result.reason, .cinematicMode)
    }

    func testEISDEF1024RemainingCandidatesStartAtResolvedRung() {
        let result = resolve { $0 != .cinematicExtended }
        XCTAssertEqual(result.remainingCandidates, [.standard])
    }

    func testEISDEF1024LadderNeverContainsAutomaticOrPreviewModes() {
        for ladder in [VideoModeStabilizationPolicy.hardwareStabilizationLadder,
                       VideoModeStabilizationPolicy.actionStabilizationLadder] {
            XCTAssertFalse(ladder.contains(.automatic))
            XCTAssertFalse(ladder.contains(.lowLatency))
            XCTAssertFalse(ladder.contains(.previewOptimized))
            XCTAssertEqual(ladder.last, .standard)
        }
    }

    // MARK: - ACTMODE1024: Action

    func testACTMODE1024ActionRequestsEnhancedExtendedFirst() {
        let result = resolve(.action) { _ in true }
        XCTAssertEqual(result.resolved, .cinematicExtendedEnhanced)
        XCTAssertEqual(result.candidates,
                       [.cinematicExtendedEnhanced, .cinematicExtended, .standard])
        XCTAssertNil(result.reason)
        XCTAssertEqual(VideoModeStabilizationPolicy.actionState(result), .active)
    }

    func testACTMODE1024ActionWithoutModeFiveReduces() {
        let result = resolve(.action) { $0 != .cinematicExtendedEnhanced }
        XCTAssertEqual(result.resolved, .cinematicExtended)
        XCTAssertEqual(result.reason, .formatUnsupported)
        XCTAssertTrue(result.isDegraded)
        XCTAssertEqual(VideoModeStabilizationPolicy.actionState(result),
                       .reduced(.cinematicExtended))
    }

    func testACTMODE1024ActionFallsBackToStandard() {
        let result = resolve(.action) { $0 == .standard }
        XCTAssertEqual(result.resolved, .standard)
        XCTAssertEqual(VideoModeStabilizationPolicy.actionState(result), .reduced(.standard))
    }

    func testACTMODE1024ActionWithoutAnyRungIsUnavailable() {
        let result = resolve(.action) { _ in false }
        XCTAssertEqual(result.resolved, .off)
        XCTAssertTrue(result.isTerminalOff)
        XCTAssertEqual(VideoModeStabilizationPolicy.actionState(result),
                       .blocked(.connectionUnsupported))
    }

    /// Horizon Lock owns roll, so hardware EIS stays off. Action reports the
    /// conflict instead of silently behaving like On.
    func testACTMODE1024ActionWithHorizonIsBlocked() {
        let result = resolve(.action, horizon: true) { _ in true }
        XCTAssertEqual(result.resolved, .off)
        XCTAssertEqual(result.reason, .horizonRollConflict)
        XCTAssertEqual(VideoModeStabilizationPolicy.actionState(result),
                       .blocked(.horizonRollConflict))
    }

    func testACTMODE1024ActionStateIsNilForOtherIntents() {
        XCTAssertNil(VideoModeStabilizationPolicy.actionState(resolve { _ in true }))
        XCTAssertNil(VideoModeStabilizationPolicy.actionState(resolve(.off) { _ in true }))
    }

    func testACTMODE1024ModeFiveIsReservedForAction() {
        XCTAssertFalse(
            VideoModeStabilizationPolicy.hardwareStabilizationLadder
                .contains(.cinematicExtendedEnhanced))
        XCTAssertEqual(
            VideoModeStabilizationPolicy.actionStabilizationLadder.first,
            .cinematicExtendedEnhanced)
        XCTAssertEqual(VideoModeStabilizationPolicy.ladder(for: .off), [])
        XCTAssertEqual(VideoModeStabilizationPolicy.ladder(for: .on),
                       VideoModeStabilizationPolicy.hardwareStabilizationLadder)
        XCTAssertEqual(VideoModeStabilizationPolicy.ladder(for: .action),
                       VideoModeStabilizationPolicy.actionStabilizationLadder)
    }

    func testACTMODE1024IntentCyclesOffOnActionOff() {
        XCTAssertEqual(VideoStabilizationIntent.off.next, .on)
        XCTAssertEqual(VideoStabilizationIntent.on.next, .action)
        XCTAssertEqual(VideoStabilizationIntent.action.next, .off)
    }

    func testACTMODE1024IntentPersistsAsSingleChoice() {
        XCTAssertEqual(VideoStabilizationIntent.off.persistedChoice, .off)
        XCTAssertEqual(VideoStabilizationIntent.on.persistedChoice, .auto)
        XCTAssertEqual(VideoStabilizationIntent.action.persistedChoice, .action)
        // The persisted value must decode back to the same intent.
        for intent in VideoStabilizationIntent.allCases {
            let restored = VideoStabilizationChoice(rawValue: intent.persistedChoice.rawValue)
            XCTAssertEqual(restored, intent.persistedChoice)
        }
    }

    // MARK: - ACTMODE1024: thermal guard

    func testACTMODE1024ThermalGuardRemovesStrongestActionRung() {
        let result = resolve(.action, thermal: .hot) { _ in true }
        XCTAssertEqual(result.resolved, .cinematicExtended)
        XCTAssertEqual(result.reason, .thermalGuard)
        XCTAssertTrue(result.isThermallyDegraded)
        // The trimmed ladder is what the settle walk must use, so the surviving
        // rung is no longer reported as a degradation of the user's request.
        XCTAssertEqual(result.candidates, [.cinematicExtended, .standard])
        XCTAssertFalse(result.isDegraded)
    }

    /// Heat is not the reason when the format could never run mode 5.
    func testACTMODE1024ThermalGuardKeepsFormatReasonWhenModeFiveUnsupported() {
        let result = resolve(.action, thermal: .hot) { $0 != .cinematicExtendedEnhanced }
        XCTAssertEqual(result.resolved, .cinematicExtended)
        XCTAssertEqual(result.reason, .formatUnsupported)
        XCTAssertFalse(result.isThermallyDegraded)
    }

    func testACTMODE1024ThermalGuardDoesNotTouchOn() {
        let result = resolve(.on, thermal: .hot) { _ in true }
        XCTAssertEqual(result.resolved, .cinematicExtended)
        XCTAssertNil(result.reason)
        XCTAssertFalse(result.isThermallyDegraded)
    }

    func testACTMODE1024ThermalGuardNeverTrimsTheOnlyRung() {
        let result = resolve(.action, thermal: .hot) { $0 == .standard }
        XCTAssertEqual(result.resolved, .standard)
        XCTAssertEqual(result.reason, .formatUnsupported)
    }

    // MARK: - Readback

    func testACTMODE1024ModeRawValueRoundTripsEveryKnownMode() {
        let all: [VideoConnectionStabilizationPreference] = [
            .off, .standard, .cinematic, .cinematicExtended,
            .previewOptimized, .cinematicExtendedEnhanced, .lowLatency, .automatic
        ]
        for preference in all {
            XCTAssertEqual(
                VideoConnectionStabilizationPreference(modeRawValue: preference.modeRawValue),
                preference)
        }
        XCTAssertNil(VideoConnectionStabilizationPreference(modeRawValue: 99))
    }

    // MARK: - Action state

    func testACTMODE1024ActionStateDiagnosticValue() {
        XCTAssertEqual(VideoActionStabilizationState.active.diagnosticValue, "active")
        XCTAssertEqual(
            VideoActionStabilizationState.reduced(.standard).diagnosticValue,
            "reduced:standard")
        XCTAssertEqual(
            VideoActionStabilizationState.blocked(.horizonRollConflict).diagnosticValue,
            "blocked:horizonRollConflict")
        XCTAssertEqual(VideoActionStabilizationState.unavailable.diagnosticValue, "unavailable")
    }

    func testACTMODE1024ActionStateReportsHorizonBlock() {
        let result = resolve(.action, horizon: true) { _ in true }
        XCTAssertEqual(VideoModeStabilizationPolicy.actionState(result),
                       .blocked(.horizonRollConflict))
    }
}
