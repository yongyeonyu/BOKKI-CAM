import XCTest
@testable import CameraCore

final class BubbleLevelHapticPolicyTests: XCTestCase {
    func testOffCenterApproachAndRetreatNeverProduceFeedback() {
        var policy = BubbleLevelHapticPolicy()
        var time = 0.0
        let edge = BubbleLevelHapticPolicy.engageDistance + 0.000_001
        let distances = (0...500).map { edge + (1 - edge) * Double($0) / 500 }
        for distance in Array(distances.reversed()) + distances {
            for (x, y) in [(distance, 0.0), (-distance, 0.0), (0.0, distance), (0.0, -distance)] {
                XCTAssertNil(policy.update(x: x, y: y, at: time, enabled: true))
                time += 0.1
            }
        }
    }

    func testBothAxesMustBeInsideTheDisplayedPreciseCenterBand() {
        let edge = BubbleLevelHapticPolicy.engageDistance
        for (x, y) in [(edge + 0.000_001, 0.0), (0.0, edge + 0.000_001),
                       (-edge - 0.000_001, 0.0), (0.0, -edge - 0.000_001)] {
            var policy = BubbleLevelHapticPolicy()
            XCTAssertNil(policy.update(x: x, y: y, at: 0, enabled: true))
        }
        var policy = BubbleLevelHapticPolicy()
        XCTAssertEqual(policy.update(x: edge, y: -edge, at: 1, enabled: true), .centered(duration: 0.5))
    }

    func testCenteringRequestsOneHalfSecondFeedbackAndLatchesJitter() {
        var policy = BubbleLevelHapticPolicy()
        XCTAssertNil(policy.update(x: 0.2, y: 0, at: 1, enabled: true))
        XCTAssertEqual(policy.update(x: 0, y: 0, at: 1.1, enabled: true), .centered(duration: 0.5))
        XCTAssertNil(policy.update(x: 0.01, y: -0.02, at: 1.2, enabled: true))
        XCTAssertNil(policy.update(x: 0, y: 0, at: 1.6, enabled: true))
        XCTAssertNil(policy.update(x: 0, y: 0, at: 100, enabled: true))
    }

    func testLatchRearmsOnlyAfterHoldAndReleaseDistance() {
        var policy = BubbleLevelHapticPolicy()
        XCTAssertEqual(policy.update(x: 0, y: 0, at: 0, enabled: true), .centered(duration: 0.5))
        XCTAssertNil(policy.update(x: 1, y: 0, at: 0.2, enabled: true))
        XCTAssertNil(policy.update(x: 0, y: 0, at: 0.3, enabled: true))
        XCTAssertNil(policy.update(x: BubbleLevelHapticPolicy.releaseDistance * 0.99, y: 0, at: 0.5, enabled: true))
        XCTAssertEqual(policy.update(x: BubbleLevelHapticPolicy.releaseDistance + 0.001, y: 0, at: 0.6, enabled: true), .stop)
        XCTAssertNil(policy.update(x: 1, y: 0, at: 0.7, enabled: true))
        XCTAssertEqual(policy.update(x: 0, y: 0, at: 0.8, enabled: true), .centered(duration: 0.5))
    }

    func testEarlyExitAndReentryDoNotRestartCenteredFeedback() {
        var policy = BubbleLevelHapticPolicy()
        XCTAssertEqual(policy.update(x: 0, y: 0, at: 3, enabled: true), .centered(duration: 0.5))
        XCTAssertNil(policy.update(x: 1, y: 0, at: 3.1, enabled: true))
        XCTAssertNil(policy.update(x: 0, y: 0, at: 3.3, enabled: true))
        XCTAssertNil(policy.update(x: 0, y: 0, at: 3.5, enabled: true))
    }

    func testDisableStopsCenterOnceAndLatchSurvivesResume() {
        var policy = BubbleLevelHapticPolicy()
        XCTAssertNil(policy.update(x: 1, y: 0, at: 0, enabled: true))
        XCTAssertNil(policy.update(x: 1, y: 0, at: 0.1, enabled: false))
        XCTAssertEqual(policy.update(x: 0, y: 0, at: 1, enabled: true), .centered(duration: 0.5))
        XCTAssertEqual(policy.update(x: 0, y: 0, at: 1.1, enabled: false), .stop)
        XCTAssertNil(policy.update(x: 0, y: 0, at: 1.2, enabled: false))
        XCTAssertNil(policy.update(x: 0, y: 0, at: 1.3, enabled: true))
        XCTAssertNil(policy.update(x: BubbleLevelHapticPolicy.releaseDistance + 0.001, y: 0, at: 1.6, enabled: true))
        XCTAssertEqual(policy.update(x: 0, y: 0, at: 1.7, enabled: true), .centered(duration: 0.5))
    }

    func testInvalidCoordinatesAndTimeRollbackStopWithoutSpuriousFeedback() {
        var policy = BubbleLevelHapticPolicy()
        XCTAssertEqual(policy.update(x: 0, y: 0, at: 10, enabled: true), .centered(duration: 0.5))
        XCTAssertEqual(policy.update(x: .nan, y: 0, at: 10.1, enabled: true), .stop)
        XCTAssertNil(policy.update(x: .nan, y: 0, at: 10.2, enabled: true))
        XCTAssertNil(policy.update(x: 0, y: 0, at: 10.3, enabled: true))
        XCTAssertNil(policy.update(x: 1, y: 0, at: 10.6, enabled: true))
        XCTAssertEqual(policy.update(x: 0, y: 0, at: 10.7, enabled: true), .centered(duration: 0.5))
        XCTAssertEqual(policy.update(x: 0, y: 0, at: 9, enabled: true), .stop)
        XCTAssertNil(policy.update(x: 1, y: 0, at: 11.3, enabled: true))
        XCTAssertEqual(policy.update(x: 0, y: 0, at: 11.4, enabled: true), .centered(duration: 0.5))
        XCTAssertEqual(policy.update(x: 0, y: 0, at: .infinity, enabled: true), .stop)
        XCTAssertNil(policy.update(x: 0, y: 0, at: 11.6, enabled: true))
    }

    func testCoordinatesOutsideNormalizedBoundsRemainSilent() {
        var policy = BubbleLevelHapticPolicy()
        XCTAssertNil(policy.update(x: 3, y: -2, at: 0, enabled: true))
        XCTAssertNil(policy.update(x: -4, y: 2, at: 100, enabled: true))
    }
}
