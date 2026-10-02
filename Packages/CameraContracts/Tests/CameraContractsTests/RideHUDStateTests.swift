import Foundation
import XCTest
@testable import CameraContracts

final class RideHUDStateTests: XCTestCase {
    private func motion(_ degrees: Double) -> MotionHUDPublicationGate.Snapshot {
        let roll = degrees * .pi / 180
        return .init(roll: roll, bubbleX: sin(roll), bubbleY: 0, hasLevelRoll: true, acceleration: 0)
    }

    func testSlowMotionAccumulatesAgainstPublishedValue() {
        var gate = MotionHUDPublicationGate()
        XCTAssertTrue(gate.shouldPublish(motion(5), at: 0))
        var lastPublishedDegrees = 5.0
        var count = 0
        for index in 1...300 {
            let degrees = 5 + Double(index) * 0.01
            if gate.shouldPublish(motion(degrees), at: Double(index) / 30) {
                lastPublishedDegrees = degrees
                count += 1
            }
        }
        // The UI follows the slow sweep and converges on its final stationary value.
        if gate.shouldPublish(motion(8), at: 10.2) { lastPublishedDegrees = 8 }
        XCTAssertGreaterThan(count, 0)
        XCTAssertLessThanOrEqual(count, 100)
        XCTAssertEqual(lastPublishedDegrees, 8)
        XCTAssertFalse(gate.shouldPublish(motion(8), at: 20))
    }

    func testRapidMotionIsThrottledAndLatestValueRemainsPublishable() {
        var gate = MotionHUDPublicationGate()
        XCTAssertTrue(gate.shouldPublish(motion(0), at: 0))
        XCTAssertFalse(gate.shouldPublish(motion(30), at: 0.05))
        XCTAssertTrue(gate.shouldPublish(motion(30), at: 0.11))
        XCTAssertFalse(gate.shouldPublish(motion(30), at: 0.3))
        XCTAssertTrue(gate.shouldPublish(.init(roll: .pi / 6, bubbleX: 0.5, bubbleY: 0,
                                             hasLevelRoll: false, acceleration: 0), at: 0.4))
    }
}
