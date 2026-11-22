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

    // RELREVIEW1122: clock set ahead, trial started, clock set back: the floor still reads the future, the trial ends.
    func testTrialStartedWithTheClockSetAheadEndsWhenTheClockComesBack() {
        let floor = TimeFloor.memory()
        let future = start.addingTimeInterval(3_000 * day)
        let forgedStart = floor.advance(future)
        XCTAssertEqual(AccessPolicy.resolve(trialStartedAt: forgedStart, unlocked: false, now: floor.advance(future), deviceClock: future),
                       .trial(endsAt: forgedStart.addingTimeInterval(7 * day)))
        XCTAssertEqual(AccessPolicy.resolve(trialStartedAt: forgedStart, unlocked: false, now: floor.advance(start), deviceClock: start),
                       .expired)
        // A real trial is unchanged, and a clock that corrects itself by minutes does not end it.
        let end = start.addingTimeInterval(7 * day)
        XCTAssertEqual(AccessPolicy.resolve(trialStartedAt: start, unlocked: false, now: start, deviceClock: start.addingTimeInterval(-600)),
                       .trial(endsAt: end))
        XCTAssertEqual(AccessPolicy.resolve(trialStartedAt: start, unlocked: true, now: start, deviceClock: start.addingTimeInterval(-9 * day)),
                       .unlocked)
    }

    func testRunningTakeKeepsTheCameraOpenAfterExpiryButNotTheNextStart() {
        XCTAssertTrue(AccessPolicy.keepsCameraOpen(.expired, captureRunning: true), "the take in progress is saved to its end")
        XCTAssertTrue(AccessPolicy.keepsCameraOpen(.notStarted, captureRunning: true), "a refund or revoke mid-take is the same")
        XCTAssertFalse(AccessPolicy.keepsCameraOpen(.expired, captureRunning: false), "once the take has ended the lock shows")
        XCTAssertFalse(AccessPolicy.keepsCameraOpen(.notStarted, captureRunning: false))
        XCTAssertFalse(AccessPolicy.keepsCameraOpen(.unknown, captureRunning: true), "launch state never holds a camera")
        XCTAssertTrue(AccessPolicy.keepsCameraOpen(.unlocked, captureRunning: false))
        XCTAssertTrue(AccessPolicy.keepsCameraOpen(.trial(endsAt: start), captureRunning: false))
        // The take that crosses the trial's end: the same moment is expired for a new start and held for the running one.
        let end = start.addingTimeInterval(7 * day)
        let after = AccessPolicy.resolve(trialStartedAt: start, unlocked: false, now: end.addingTimeInterval(30))
        XCTAssertFalse(after.allowsUse)
        XCTAssertTrue(AccessPolicy.keepsCameraOpen(after, captureRunning: true))
    }

    func testLockScreenDeadline() {
        let end = start.addingTimeInterval(7 * day)
        XCTAssertEqual(AccessState.trial(endsAt: end).lockScreenDeadline, end)
        XCTAssertEqual(AccessState.unlocked.lockScreenDeadline, .distantFuture)
        XCTAssertNil(AccessState.notStarted.lockScreenDeadline)
        XCTAssertNil(AccessState.expired.lockScreenDeadline)
        XCTAssertNil(AccessState.unknown.lockScreenDeadline)
    }
}
