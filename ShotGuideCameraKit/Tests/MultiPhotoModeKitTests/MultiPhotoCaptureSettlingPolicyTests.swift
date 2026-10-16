import CameraContracts
import MultiPhotoModeKit
import XCTest

final class MultiPhotoCaptureSettlingPolicyTests: XCTestCase {
    private func sample(_ role: MultiCameraRole = .backTelephoto, focus: Bool = false,
                        exposure: Bool = false, scan: Bool = false,
                        lens: Double? = 0.5) -> MultiPhotoCaptureSettlingSample {
        .init(role: role, isAdjustingFocus: focus, isAdjustingExposure: exposure,
              isAutoFocusScanPending: scan, lensPosition: lens)
    }

    func testAdjustingLensCannotPassJustBecauseOutputIsReady() {
        var gate = MultiPhotoCaptureSettlingPolicy()
        XCTAssertEqual(gate.observe([sample(focus: true)], elapsedSeconds: 0), .waiting)
        XCTAssertEqual(gate.observe([sample(focus: true)], elapsedSeconds: 1), .waiting)
        XCTAssertEqual(gate.observe([sample()], elapsedSeconds: 1.1), .waiting)
        XCTAssertEqual(gate.observe([sample()], elapsedSeconds: 1.3), .ready)
    }

    func testPendingOneShotAndExposureBothDelayShutter() {
        var gate = MultiPhotoCaptureSettlingPolicy()
        XCTAssertEqual(gate.observe([sample(scan: true)], elapsedSeconds: 0), .waiting)
        XCTAssertEqual(gate.observe([sample(exposure: true)], elapsedSeconds: 0.5), .waiting)
        XCTAssertEqual(gate.observe([sample()], elapsedSeconds: 0.6), .waiting)
        XCTAssertEqual(gate.observe([sample()], elapsedSeconds: 0.8), .ready)
    }

    func testLensMovementResetsStableWindowEvenWithoutAdjustingFlag() {
        var gate = MultiPhotoCaptureSettlingPolicy()
        XCTAssertEqual(gate.observe([sample(lens: 0.2)], elapsedSeconds: 0), .waiting)
        XCTAssertEqual(gate.observe([sample(lens: 0.4)], elapsedSeconds: 0.1), .waiting)
        XCTAssertEqual(gate.observe([sample(lens: 0.4)], elapsedSeconds: 0.2), .waiting)
        XCTAssertEqual(gate.observe([sample(lens: 0.4)], elapsedSeconds: 0.4), .ready)
    }

    func testPersistentAdjustmentTimesOutInsteadOfReportingConvergence() {
        var gate = MultiPhotoCaptureSettlingPolicy()
        XCTAssertEqual(gate.observe([sample(focus: true)], elapsedSeconds: 2), .timedOut)
        XCTAssertEqual(gate.unsettledRoles, [.backTelephoto])
    }

    func testFixedFocusAndUserLockedLensCanSettleWithoutAFScan() {
        var gate = MultiPhotoCaptureSettlingPolicy()
        let samples = [sample(.backUltraWide, lens: nil), sample(lens: 0.02)]
        XCTAssertEqual(gate.observe(samples, elapsedSeconds: 0), .waiting)
        XCTAssertEqual(gate.observe(samples, elapsedSeconds: 0.2), .ready)
        // Near optical limits remain the focus UI's responsibility, never
        // a synthetic AF-success or a replacement with a wide-camera crop.
    }

    func testReplacementGroupCannotReusePreviousStableWindow() {
        var gate = MultiPhotoCaptureSettlingPolicy()
        XCTAssertEqual(gate.observe([sample(.backWide)], elapsedSeconds: 0), .waiting)
        XCTAssertEqual(gate.observe([sample()], elapsedSeconds: 0.14), .waiting)
        XCTAssertEqual(gate.observe([sample()], elapsedSeconds: 0.2), .waiting)
        XCTAssertEqual(gate.observe([sample()], elapsedSeconds: 0.4), .ready)
    }
    func testIP11V1013AColdGraphCanSettleAfterWarmDeadline() {
        var cold = MultiPhotoCaptureSettlingPolicy(isPreparedGraph: false)
        XCTAssertEqual(cold.observe([sample(focus: true)], elapsedSeconds: 2), .waiting)
        XCTAssertEqual(cold.observe([sample()], elapsedSeconds: 2.2), .waiting)
        XCTAssertEqual(cold.observe([sample()], elapsedSeconds: 2.4), .ready)
        var warm = MultiPhotoCaptureSettlingPolicy(isPreparedGraph: true)
        XCTAssertEqual(warm.observe([sample(focus: true)], elapsedSeconds: 2), .timedOut)
    }

    func testIP11V1013AColdDeadlineStillRejectsUnsettledFocus() {
        var cold = MultiPhotoCaptureSettlingPolicy(isPreparedGraph: false)
        XCTAssertEqual(cold.observe([sample(focus: true)], elapsedSeconds: 4.9), .waiting)
        XCTAssertEqual(cold.observe([sample(focus: true)], elapsedSeconds: 5), .timedOut)
        XCTAssertEqual(cold.unsettledRoles, [.backTelephoto])
        var fast = MultiPhotoCaptureSettlingPolicy(isPreparedGraph: false)
        XCTAssertEqual(fast.observe([sample()], elapsedSeconds: 0), .waiting)
        XCTAssertEqual(fast.observe([sample()], elapsedSeconds: 0.2), .ready)
    }


    // MPFASTAF1016A: automatic roles never block past the cap; roles the user focused still must settle.
    func testAutomaticRolesCapturedAtCapWhileUserFocusedRoleStillMustSettle() {
        var gate = MultiPhotoCaptureSettlingPolicy(
            isPreparedGraph: false, automaticRoleCapSeconds: 0.5, userFocusedRoles: [.backWide])
        let hunting = [sample(.backWide), sample(.backUltraWide, focus: true), sample(.backTelephoto, focus: true)]
        XCTAssertEqual(gate.observe(hunting, elapsedSeconds: 0), .waiting)
        XCTAssertEqual(gate.observe(hunting, elapsedSeconds: 0.3), .waiting)
        // Cap reached and the user-focused wide camera has been stable for 150 ms: capture now.
        XCTAssertEqual(gate.observe(hunting, elapsedSeconds: 0.55), .ready)
        var blocked = MultiPhotoCaptureSettlingPolicy(
            isPreparedGraph: false, automaticRoleCapSeconds: 0.5, userFocusedRoles: [.backWide])
        let userStillFocusing = [sample(.backWide, focus: true), sample(.backUltraWide), sample(.backTelephoto)]
        XCTAssertEqual(blocked.observe(userStillFocusing, elapsedSeconds: 0.6), .waiting)
        XCTAssertEqual(blocked.observe(userStillFocusing, elapsedSeconds: 4.9), .waiting)
        XCTAssertEqual(blocked.observe(userStillFocusing, elapsedSeconds: 5), .timedOut)
        XCTAssertEqual(blocked.unsettledRoles, [.backWide])
    }

    func testWithoutUserFocusEveryRoleIsCapturedAtTheCapAndSettledRolesStillUseTheStableWindow() {
        var gate = MultiPhotoCaptureSettlingPolicy(isPreparedGraph: false, automaticRoleCapSeconds: 0.5)
        let hunting = [sample(.backUltraWide, focus: true), sample(.backWide), sample(.backTelephoto, focus: true)]
        XCTAssertEqual(gate.observe(hunting, elapsedSeconds: 0.2), .waiting)
        XCTAssertEqual(gate.observe(hunting, elapsedSeconds: 0.5), .ready)
        var settled = MultiPhotoCaptureSettlingPolicy(isPreparedGraph: false, automaticRoleCapSeconds: 0.5)
        let calm = [sample(.backUltraWide), sample(.backWide), sample(.backTelephoto)]
        XCTAssertEqual(settled.observe(calm, elapsedSeconds: 0), .waiting)
        XCTAssertEqual(settled.observe(calm, elapsedSeconds: 0.2), .ready)
    }
}
