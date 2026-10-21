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

    private func classify(running: Bool, interrupted: Bool) -> SingleCameraSessionStartState {
        SingleCameraStartReadinessPolicy.classify(
            sessionRunning: running,
            sessionInterrupted: interrupted
        )
    }
}
