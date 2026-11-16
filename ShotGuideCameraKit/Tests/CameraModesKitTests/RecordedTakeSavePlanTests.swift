import CameraModesKit
import XCTest

final class RecordedTakeSavePlanTests: XCTestCase {
    private func plan(
        multiCam: Bool = false, realtime: Bool = false, gradedLive: Bool = false, look: Bool = false,
        intensity: Double = 1, corrected: Bool = false, hud: Bool = false, regional: Bool = false,
        aperture: Bool = false, pip: Bool = false, baked: Bool = false, shared: Bool = false,
        noAsk: Bool = false
    ) -> RecordedTakeSavePlan {
        RecordedTakeSavePlan(.init(
            usesMultiCam: multiCam, hasRealtimeComposition: realtime, framesGradedLive: gradedLive,
            lookHasEffect: look, lookIntensity: intensity, hasCorrectedVideos: corrected, hasHUD: hud,
            regionalLUTHasEffect: regional, hasSoftwareAperture: aperture, isPictureInPicture: pip,
            lutBakedLive: baked, hasSharedDualAspectPlan: shared, finishesWithoutAsking: noAsk))
    }

    // REALTIME1116: a device that finishes without asking renders the same take right after Stop.
    func testREALTIME1116CapableDeviceFinishesWithoutAsking() {
        let pip = plan(multiCam: true, look: true, hud: true, pip: true, noAsk: true)
        XCTAssertFalse(pip.awaitsFinishApproval)
        XCTAssertTrue(pip.finishesWithoutAsking)
        XCTAssertFalse(pip.dropsFinish)
        XCTAssertTrue(pip.compositesPiP)
        XCTAssertTrue(pip.compositesLUTInPiP)
        XCTAssertTrue(pip.keepsEveryOriginal, "originals still reach Photos")
        let plain = plan(multiCam: true, noAsk: true)
        XCTAssertTrue(plain.dropsFinish, "nothing to finish stays nothing")
        XCTAssertFalse(plain.finishesWithoutAsking)
        let asks = plan(multiCam: true, hud: true)
        XCTAssertTrue(asks.awaitsFinishApproval)
        XCTAssertFalse(asks.finishesWithoutAsking)
        let live = plan(multiCam: true, realtime: true, hud: true, pip: true, noAsk: true)
        XCTAssertFalse(live.finishesWithoutAsking, "a composite made while recording has nothing left")
    }

    // REALTIME1116: a Video take with the GPS HUD keeps its original beside the HUD copy, with no question.
    func testREALTIME1116SingleCameraHUDKeepsOriginalWithoutAsking() {
        let hud = plan(hud: true)
        XCTAssertTrue(hud.keepsEveryOriginal)
        XCTAssertFalse(hud.awaitsFinishApproval)
        XCTAssertFalse(hud.dropsFinish)
        XCTAssertFalse(hud.compositesPiP)
        XCTAssertTrue(plan(corrected: true, hud: true).keepsEveryOriginal, "a leveled HUD copy keeps the original too")
        XCTAssertFalse(plan().keepsEveryOriginal, "no HUD, the storage setting decides")
    }

    // LITE1103
    func testOriginalsOnlyIsMultiCameraWithoutARealtimeComposite() {
        XCTAssertTrue(plan(multiCam: true).originalsOnly)
        XCTAssertFalse(plan(multiCam: true, realtime: true).originalsOnly)
        XCTAssertFalse(plan().originalsOnly)
        XCTAssertFalse(plan(realtime: true).originalsOnly)
    }

    // VIDLIVE1112
    func testLUTEffectNeedsAnUngradedTakeARealLookAndIntensity() {
        XCTAssertTrue(plan(look: true).lutEffect)
        XCTAssertFalse(plan(gradedLive: true, look: true).lutEffect, "already graded, not graded again")
        XCTAssertFalse(plan(look: false).lutEffect)
        XCTAssertFalse(plan(look: true, intensity: 0).lutEffect)
    }

    // FINISH1105
    func testPlainMultiCameraTakeDropsItsFinish() {
        let value = plan(multiCam: true)
        XCTAssertFalse(value.awaitsFinishApproval)
        XCTAssertTrue(value.dropsFinish)
        XCTAssertFalse(value.compositesPiP)
        XCTAssertFalse(value.compositesLUTInPiP)
        XCTAssertTrue(value.keepsEveryOriginal)
    }

    func testEachFinishReasonAloneAsksForApproval() {
        let reasons: [(String, RecordedTakeSavePlan)] = [
            ("look", plan(multiCam: true, look: true)),
            ("hud", plan(multiCam: true, hud: true)),
            ("regional", plan(multiCam: true, regional: true)),
            ("aperture", plan(multiCam: true, aperture: true)),
            ("pip", plan(multiCam: true, pip: true))
        ]
        for (name, value) in reasons {
            XCTAssertTrue(value.awaitsFinishApproval, name)
            XCTAssertFalse(value.dropsFinish, name)
            XCTAssertTrue(value.keepsEveryOriginal, name)
        }
    }

    func testALookGradedLiveOrAtZeroIntensityIsNoReasonToAsk() {
        XCTAssertFalse(plan(multiCam: true, gradedLive: true, look: true).awaitsFinishApproval)
        XCTAssertTrue(plan(multiCam: true, gradedLive: true, look: true).dropsFinish)
        XCTAssertFalse(plan(multiCam: true, look: true, intensity: 0).awaitsFinishApproval)
    }

    func testHorizonTakeIsNeverHeldBack() {
        let value = plan(multiCam: true, look: true, corrected: true, hud: true, pip: true)
        XCTAssertTrue(value.originalsOnly)
        XCTAssertFalse(value.awaitsFinishApproval)
        XCTAssertTrue(value.dropsFinish)
        XCTAssertFalse(value.compositesPiP)
        XCTAssertFalse(value.compositesLUTInPiP)
        XCTAssertFalse(value.keepsEveryOriginal, "its leveled copies are what reach Photos")
    }

    func testRealtimeCompositeIsKeptAndNeverAsksOrDrops() {
        let value = plan(multiCam: true, realtime: true, look: true, hud: true, pip: true)
        XCTAssertFalse(value.originalsOnly)
        XCTAssertFalse(value.awaitsFinishApproval)
        XCTAssertFalse(value.dropsFinish)
        XCTAssertTrue(value.compositesPiP)
        XCTAssertFalse(value.compositesLUTInPiP)
        XCTAssertFalse(value.keepsEveryOriginal)
    }

    func testPlainVideoIsNeverAskedAboutItsLook() {
        let value = plan(look: true, hud: true, regional: true, aperture: true)
        XCTAssertTrue(value.lutEffect)
        XCTAssertFalse(value.awaitsFinishApproval)
        XCTAssertFalse(value.dropsFinish)
        XCTAssertFalse(value.compositesPiP)
        // REALTIME1116: Video records a HUD now, and its original is kept beside the HUD copy.
        XCTAssertTrue(value.keepsEveryOriginal)
        XCTAssertFalse(plan(look: true, regional: true, aperture: true).keepsEveryOriginal)
    }

    // OUTDEF1103
    func testCompositeGradesInItsOneEncodeOnlyWhenApprovedPiPWithALook() {
        XCTAssertTrue(plan(multiCam: true, look: true, pip: true).compositesLUTInPiP)
        XCTAssertFalse(plan(multiCam: true, pip: true).compositesLUTInPiP)
        XCTAssertFalse(plan(multiCam: true, look: true).compositesLUTInPiP)
        XCTAssertFalse(plan(multiCam: true, gradedLive: true, look: true, pip: true).compositesLUTInPiP)
        XCTAssertFalse(plan(multiCam: true, realtime: true, look: true, pip: true).compositesLUTInPiP)
        XCTAssertFalse(plan(look: true, pip: true).compositesLUTInPiP)
    }

    func testPiPCompositesUnlessTheFinishIsDropped() {
        XCTAssertTrue(plan(multiCam: true, pip: true).compositesPiP)
        XCTAssertTrue(plan(pip: true).compositesPiP)
        XCTAssertFalse(plan(multiCam: true, corrected: true, pip: true).compositesPiP)
        XCTAssertFalse(plan(multiCam: true, hud: true).compositesPiP)
    }

    // SAVEHW1101 / DALIVE1107
    func testKeepsEveryOriginalTruthTable() {
        for baked in [true, false] {
            for shared in [true, false] {
                for multiCam in [true, false] {
                    for corrected in [true, false] {
                        let value = plan(multiCam: multiCam, corrected: corrected, baked: baked, shared: shared)
                        XCTAssertEqual(
                            value.keepsEveryOriginal, ((baked && !shared) || multiCam) && !corrected,
                            "baked=\(baked) shared=\(shared) multiCam=\(multiCam) corrected=\(corrected)")
                    }
                }
            }
        }
    }
}
