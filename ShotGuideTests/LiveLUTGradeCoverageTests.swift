import CameraModesKit
import XCTest
@testable import ShotGuide

// REVIEW1117-SAVE Q1: a Multi Camera take whose live grader missed a few frames was treated as ungraded, so the
// Finish composite graded the already graded frames a second time.
final class LiveLUTGradeCoverageTests: XCTestCase {
    func testPartlyGradedTakeIsNotCompleteButCountsAsGraded() {
        let counts: [(graded: Int, missed: Int)] = [(900, 0), (900, 3)]
        XCTAssertFalse(LiveLUTGradeCoverage.isComplete(counts), "a composite with ungraded frames is no final file")
        XCTAssertTrue(LiveLUTGradeCoverage.gradedAny(counts), "grading these sensor files again would double the look")
    }

    func testFullyGradedAndUngradedTakes() {
        XCTAssertTrue(LiveLUTGradeCoverage.isComplete([(900, 0), (900, 0)]))
        XCTAssertFalse(LiveLUTGradeCoverage.gradedAny([(0, 5), (0, 5)]))
        XCTAssertFalse(LiveLUTGradeCoverage.gradedAny([]))
    }

    func testPartlyGradedTakeFinishesWithoutGradingAgain() {
        let facts = RecordedTakeSavePlan.Facts(
            usesMultiCam: true, hasRealtimeComposition: false,
            framesGradedLive: LiveLUTGradeCoverage.gradedAny([(900, 0), (900, 3)]),
            lookHasEffect: true, lookIntensity: 1, hasCorrectedVideos: false, hasHUD: false,
            regionalLUTHasEffect: false, hasSoftwareAperture: false, isPictureInPicture: true,
            lutBakedLive: false, hasSharedDualAspectPlan: false)
        let plan = RecordedTakeSavePlan(facts)
        XCTAssertFalse(plan.lutEffect)
        XCTAssertFalse(plan.compositesLUTInPiP)
        XCTAssertTrue(plan.compositesPiP)
    }
}
