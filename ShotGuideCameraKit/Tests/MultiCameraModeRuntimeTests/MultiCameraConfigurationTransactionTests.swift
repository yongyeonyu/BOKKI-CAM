import XCTest
@testable import MultiCameraModeRuntime

final class MultiCameraConfigurationTransactionTests: XCTestCase {
    func testSuccessAppliesAndCommitsWithoutRollback() throws {
        var state = 0
        var events: [String] = []

        let result = try MultiCameraConfigurationTransaction.perform(
            beginConfiguration: { events.append("begin") },
            apply: {
                events.append("apply")
                state = 30
                return state
            },
            rollback: { events.append("rollback") },
            commitConfiguration: { events.append("commit") },
            rollbackFailed: { _ in XCTFail("Unexpected rollback failure") }
        )

        XCTAssertEqual(result, 30)
        XCTAssertEqual(state, 30)
        XCTAssertEqual(events, ["begin", "apply", "commit"])
    }

    func testApplyFailureRestoresMutationBeforeCommitAndRethrowsApplyError() {
        var state = 0
        var events: [String] = []

        XCTAssertThrowsError(try MultiCameraConfigurationTransaction.perform(
            beginConfiguration: { events.append("begin") },
            apply: {
                events.append("apply")
                state = 60
                throw Failure.apply
            },
            rollback: {
                events.append("rollback")
                state = 0
            },
            commitConfiguration: { events.append("commit") },
            rollbackFailed: { _ in XCTFail("Unexpected rollback failure") }
        )) { error in
            XCTAssertEqual(error as? Failure, .apply)
        }

        XCTAssertEqual(state, 0)
        XCTAssertEqual(events, ["begin", "apply", "rollback", "commit"])
    }

    func testRollbackFailureIsReportedAndStillCommitsOriginalFailure() {
        var events: [String] = []
        var rollbackFailure: Failure?

        XCTAssertThrowsError(try MultiCameraConfigurationTransaction.perform(
            beginConfiguration: { events.append("begin") },
            apply: {
                events.append("apply")
                throw Failure.apply
            },
            rollback: {
                events.append("rollback")
                throw Failure.rollback
            },
            commitConfiguration: { events.append("commit") },
            rollbackFailed: { rollbackFailure = $0 as? Failure }
        )) { error in
            XCTAssertEqual(error as? Failure, .apply)
        }

        XCTAssertEqual(rollbackFailure, .rollback)
        XCTAssertEqual(events, ["begin", "apply", "rollback", "commit"])
    }

    private enum Failure: Error, Equatable {
        case apply
        case rollback
    }
}
