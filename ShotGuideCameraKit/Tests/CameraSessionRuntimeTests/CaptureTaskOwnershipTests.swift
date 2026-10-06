import CameraSessionRuntime
import XCTest

final class CaptureTaskOwnershipTests: XCTestCase {
    func testFinishingCancelledStartDoesNotDependOnGraphGeneration() {
        var ownership = CaptureTaskOwnership()
        let start = ownership.begin()
        // Camera recovery can change graphs before the task catches cancellation.
        XCTAssertTrue(ownership.finish(start))
        XCTAssertNil(ownership.identity)
        let nextStart = ownership.begin()
        XCTAssertTrue(ownership.owns(nextStart))
    }

    func testOldStartCannotReleaseReplacementAfterStopOrRecovery() {
        var ownership = CaptureTaskOwnership()
        let oldStart = ownership.begin()
        ownership.invalidate()
        let replacement = ownership.begin()
        XCTAssertFalse(ownership.finish(oldStart))
        XCTAssertTrue(ownership.owns(replacement))
        XCTAssertTrue(ownership.finish(replacement))
    }

    func testTerminalCleanupIsIdempotent() {
        var ownership = CaptureTaskOwnership()
        let start = ownership.begin()
        XCTAssertTrue(ownership.finish(start))
        XCTAssertFalse(ownership.finish(start))
        XCTAssertNil(ownership.identity)
    }
}
