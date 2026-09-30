import Foundation
import XCTest
@testable import CameraContracts

final class RideHUDStateTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func sample(_ bpm: Double, age: Double, watch: Bool = true) -> RideHeartRateSamples.Sample {
        .init(id: UUID(), bpm: bpm, timestamp: now.addingTimeInterval(-age),
              productType: watch ? "Watch7,5" : "iPhone15,2")
    }

    func testUnrelatedAndEmptyDeltasRetainRecentWatchSample() {
        var store = RideHeartRateSamples()
        let watch = sample(140, age: 1)
        XCTAssertEqual(store.merge(added: [watch], deleted: [], now: now), watch)
        XCTAssertEqual(store.merge(added: [sample(90, age: 0, watch: false)], deleted: [], now: now), watch)
        XCTAssertEqual(store.merge(added: [], deleted: [UUID()], now: now), watch)
        XCTAssertEqual(store.merge(added: [], deleted: [], now: now), watch)
    }

    func testOlderDeltaCannotReplaceNewestAndDeletionFallsBack() {
        var store = RideHeartRateSamples()
        let recent = sample(155, age: 1), older = sample(100, age: 5)
        XCTAssertEqual(store.merge(added: [recent], deleted: [], now: now), recent)
        XCTAssertEqual(store.merge(added: [older], deleted: [], now: now), recent)
        XCTAssertEqual(store.merge(added: [], deleted: [recent.id], now: now), older)
        XCTAssertNil(store.merge(added: [], deleted: [older.id], now: now))
    }

    func testExpiryAndDeletionInSameBatchCannotResurrectValue() {
        var store = RideHeartRateSamples()
        let recent = sample(140, age: 1)
        _ = store.merge(added: [recent], deleted: [], now: now)
        XCTAssertNil(store.merge(added: [], deleted: [], now: now.addingTimeInterval(9)))
        XCTAssertNil(store.merge(added: [recent], deleted: [recent.id], now: now))
    }

    func testInvalidAndStaleSamplesAreRejected() {
        var store = RideHeartRateSamples()
        XCTAssertNil(store.merge(added: [sample(.nan, age: 1), sample(300, age: 1),
                                       sample(140, age: 11), sample(140, age: -11)], deleted: [], now: now))
    }

    func testClockChangeRevalidatesRetainedSamples() {
        var store = RideHeartRateSamples()
        let recent = sample(140, age: 1)
        XCTAssertEqual(store.merge(added: [recent], deleted: [], now: now), recent)
        XCTAssertNil(store.merge(added: [], deleted: [], now: now.addingTimeInterval(-20)))
    }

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
