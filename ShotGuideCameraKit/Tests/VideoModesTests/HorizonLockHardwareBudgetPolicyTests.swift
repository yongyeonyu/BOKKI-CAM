import XCTest
import VideoModes

final class HorizonLockHardwareBudgetPolicyTests: XCTestCase {
    // VIDREC925A, moved from ShotGuideTests with POLICYPKG1112.
    func testBudgetRejectsObserved4K120ButKeepsVideoAlternatives() {
        let cases: [(width: Int, height: Int, fps: Double, exceeds: Bool)] = [
            (4_224, 2_240, 120, true),
            (4_224, 2_240, 60, false),
            (1_920, 1_080, 120, false),
            (4_032, 3_024, 30, false),
            (4_032, 3_024, 60, false),
            (4_032, 3_024, 120, true),
            (3_840, 2_160, 30, false),
            (3_840, 2_160, 120, true),   // exactly 4K counts
            (3_840, 2_160, 60.01, false) // the 60 fps tolerance
        ]
        for item in cases {
            XCTAssertEqual(
                HorizonLockHardwareBudgetPolicy.exceedsObservedBudget(
                    width: item.width, height: item.height, frameRate: item.fps),
                item.exceeds, "\(item.width)x\(item.height)@\(item.fps)")
        }
    }
}
