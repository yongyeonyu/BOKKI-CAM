import XCTest
@testable import CameraContracts

final class AccessPolicyTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let day: TimeInterval = 86_400

    func testNeverStartedIsNotStarted() {
        XCTAssertEqual(AccessPolicy.resolve(trialStartedAt: nil, unlocked: false, now: start), .notStarted)
        XCTAssertFalse(AccessState.notStarted.allowsUse)
    }

    func testTrialRunsSevenDaysThenExpires() {
        let end = start.addingTimeInterval(7 * day)
        XCTAssertEqual(AccessPolicy.resolve(trialStartedAt: start, unlocked: false, now: start), .trial(endsAt: end))
        XCTAssertEqual(AccessPolicy.resolve(trialStartedAt: start, unlocked: false, now: end.addingTimeInterval(-1)), .trial(endsAt: end))
        XCTAssertEqual(AccessPolicy.resolve(trialStartedAt: start, unlocked: false, now: end), .expired)
        XCTAssertFalse(AccessState.expired.allowsUse)
        XCTAssertTrue(AccessState.trial(endsAt: end).allowsUse)
    }

    func testUnlockBeatsExpiredAndNotStarted() {
        let late = start.addingTimeInterval(30 * day)
        XCTAssertEqual(AccessPolicy.resolve(trialStartedAt: start, unlocked: true, now: late), .unlocked)
        XCTAssertEqual(AccessPolicy.resolve(trialStartedAt: nil, unlocked: true, now: late), .unlocked)
        XCTAssertTrue(AccessState.unlocked.allowsUse)
    }

    func testClockBeforeStartDoesNotStretchTrial() {
        let end = start.addingTimeInterval(7 * day)
        XCTAssertEqual(AccessPolicy.resolve(trialStartedAt: start, unlocked: false, now: start.addingTimeInterval(-10 * day)), .trial(endsAt: end))
    }

    func testFloorKeepsTheLatestTimeWhenClockGoesBack() {
        let floor = TimeFloor.memory()
        XCTAssertEqual(floor.advance(start), start)
        let later = start.addingTimeInterval(8 * day)
        XCTAssertEqual(floor.advance(later), later)
        XCTAssertEqual(floor.advance(start), later, "a rolled-back clock still reads the later time")
        XCTAssertEqual(AccessPolicy.resolve(trialStartedAt: start, unlocked: false, now: floor.advance(start)), .expired)
    }
}
