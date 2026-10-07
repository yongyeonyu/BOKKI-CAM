import XCTest
import CameraContracts

// RFC0051006: Keep priority work and idle composition recovery independent.
final class DeferredCaptureStagePlanTests: XCTestCase {
    func testSlowMotionRetimeStaysInPriorityUnlessTimeLapseIsSelected() {
        XCTAssertFalse(DeferredCaptureStagePlan.priorityRetimeRequired(slowMotion: false, timeLapse: false))
        XCTAssertFalse(DeferredCaptureStagePlan.priorityRetimeRequired(slowMotion: false, timeLapse: true))
        XCTAssertTrue(DeferredCaptureStagePlan.priorityRetimeRequired(slowMotion: true, timeLapse: false))
        XCTAssertFalse(DeferredCaptureStagePlan.priorityRetimeRequired(slowMotion: true, timeLapse: true))
    }

    func testOneIndependentCheckpointNeverCompletesThePair() {
        XCTAssertFalse(DeferredCaptureStagePlan.independentPriorityOutputsAreComplete(vertical: false, horizontal: false))
        XCTAssertFalse(DeferredCaptureStagePlan.independentPriorityOutputsAreComplete(vertical: true, horizontal: false))
        XCTAssertFalse(DeferredCaptureStagePlan.independentPriorityOutputsAreComplete(vertical: false, horizontal: true))
        XCTAssertTrue(DeferredCaptureStagePlan.independentPriorityOutputsAreComplete(vertical: true, horizontal: true))
    }

    func testExplicitCompositionSurvivesCompletedIndependentCrops() {
        for feature in 0..<4 {
            XCTAssertTrue(DeferredCaptureStagePlan.idleCompositionRequired(hasPiP: feature == 0,
                hasHUD: feature == 1, hasAudioPlan: feature == 2, hasDualAspectPlan: feature == 3,
                hasIndependentDualAspect: true, independentPriorityOutputsAreComplete: true))
        }
    }

    func testIndependentCropRecoveryNeedsAConfiguredIncompletePair() {
        XCTAssertTrue(DeferredCaptureStagePlan.idleCompositionRequired(hasPiP: false, hasHUD: false,
            hasAudioPlan: false, hasDualAspectPlan: false, hasIndependentDualAspect: true,
            independentPriorityOutputsAreComplete: false))
        XCTAssertFalse(DeferredCaptureStagePlan.idleCompositionRequired(hasPiP: false, hasHUD: false,
            hasAudioPlan: false, hasDualAspectPlan: false, hasIndependentDualAspect: true,
            independentPriorityOutputsAreComplete: true))
        for complete in [false, true] {
            XCTAssertFalse(DeferredCaptureStagePlan.idleCompositionRequired(hasPiP: false, hasHUD: false,
                hasAudioPlan: false, hasDualAspectPlan: false, hasIndependentDualAspect: false,
                independentPriorityOutputsAreComplete: complete))
        }
    }
}
