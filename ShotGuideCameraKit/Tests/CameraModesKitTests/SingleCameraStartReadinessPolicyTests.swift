import XCTest
@testable import CameraModesKit

final class SingleCameraStartReadinessPolicyTests: XCTestCase {
    func testInterruptionWinsOverRunning() {
        XCTAssertEqual(classify(running: true, interrupted: true), .interrupted)
        XCTAssertEqual(classify(running: false, interrupted: true), .interrupted)
    }

    func testRunningAndNotRunningAreSeparated() {
        XCTAssertEqual(classify(running: true, interrupted: false), .running)
        XCTAssertEqual(classify(running: false, interrupted: false), .notRunning)
    }

    func testGraceOutlastsOneSceneActivation() {
        // 2026-10-21 01:18 KST: the scene became active 2 s after the interrupted start.
        XCTAssertEqual(SingleCameraStartReadinessPolicy.interruptionGrace, .seconds(3))
        XCTAssertEqual(SingleCameraStartReadinessPolicy.pollInterval, .milliseconds(50))
    }

    func testRetryBackoffDoublesAndStopsAfterThreeAttempts() {
        XCTAssertEqual(CaptureStartRetryPolicy.maximumAttempts, 3)
        XCTAssertEqual(CaptureStartRetryPolicy.delay(forAttempt: 1), .milliseconds(500))
        XCTAssertEqual(CaptureStartRetryPolicy.delay(forAttempt: 2), .seconds(1))
        XCTAssertEqual(CaptureStartRetryPolicy.delay(forAttempt: 3), .seconds(2))
        XCTAssertNil(CaptureStartRetryPolicy.delay(forAttempt: 4))
        XCTAssertNil(CaptureStartRetryPolicy.delay(forAttempt: 0))
    }

    // MARK: - UXSTA1024K: the retry window is bounded by time, not by attempt count

    func testRetryBudgetIsSixSeconds() {
        XCTAssertEqual(CaptureStartRetryPolicy.totalLimit, .seconds(6))
    }

    func testBackoffStopsOnceItWouldLeaveTheBudget() {
        // 5.7s spent leaves 0.3s, so the 500ms backoff no longer fits and the loop must stop.
        XCTAssertNil(
            CaptureStartRetryPolicy.delay(forAttempt: 1, spent: .milliseconds(5_700))
        )
        // 5.5s spent still fits exactly the first 500ms backoff.
        XCTAssertEqual(
            CaptureStartRetryPolicy.delay(forAttempt: 1, spent: .milliseconds(5_500)),
            .milliseconds(500)
        )
        // At the limit nothing fits, even the smallest backoff.
        XCTAssertNil(CaptureStartRetryPolicy.delay(forAttempt: 1, spent: .seconds(6)))
    }

    func testRemainingNeverGoesNegative() {
        XCTAssertEqual(CaptureStartRetryPolicy.remaining(spent: .zero), .seconds(6))
        XCTAssertEqual(CaptureStartRetryPolicy.remaining(spent: .seconds(2)), .seconds(4))
        XCTAssertEqual(CaptureStartRetryPolicy.remaining(spent: .seconds(6)), .zero)
        XCTAssertEqual(CaptureStartRetryPolicy.remaining(spent: .seconds(9)), .zero)
    }

    func testGraceIsCappedByTheRemainingBudget() {
        // A retried attempt must not wait the full 3s grace when less budget is left.
        XCTAssertEqual(CaptureStartRetryPolicy.grace(remaining: .seconds(4)), .seconds(3))
        XCTAssertEqual(CaptureStartRetryPolicy.grace(remaining: .milliseconds(400)), .milliseconds(400))
        XCTAssertEqual(CaptureStartRetryPolicy.grace(remaining: .zero), .zero)
    }

    func testWorstCaseWindowStaysInsideTheBudget() {
        // Reproduce the controller loop: each attempt may spend its (capped) grace, then the
        // backoff. The total must never exceed totalLimit.
        var spent = Duration.zero
        var attempt = 1
        while true {
            spent += CaptureStartRetryPolicy.grace(
                remaining: CaptureStartRetryPolicy.remaining(spent: spent)
            )
            guard let delay = CaptureStartRetryPolicy.delay(forAttempt: attempt, spent: spent) else {
                break
            }
            spent += delay
            attempt += 1
        }
        XCTAssertLessThanOrEqual(spent, CaptureStartRetryPolicy.totalLimit)
        XCTAssertGreaterThan(attempt, 1, "예산 안에서 최소 한 번은 재시도해야 한다")
    }

    private func classify(running: Bool, interrupted: Bool) -> SingleCameraSessionStartState {
        SingleCameraStartReadinessPolicy.classify(
            sessionRunning: running,
            sessionInterrupted: interrupted
        )
    }
}
