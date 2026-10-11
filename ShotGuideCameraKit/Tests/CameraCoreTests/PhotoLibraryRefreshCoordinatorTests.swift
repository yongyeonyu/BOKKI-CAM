import XCTest
@testable import CameraCore

final class PhotoLibraryRefreshCoordinatorTests: XCTestCase {
    func testBurstHasOneActiveFetchAndOneTrailingFetch() throws {
        var coordinator = PhotoLibraryRefreshCoordinator()
        let first = try XCTUnwrap(coordinator.request())
        for _ in 0..<99 { XCTAssertNil(coordinator.request()) }
        let completed = coordinator.complete(first)
        XCTAssertTrue(completed.publish)
        let last = try XCTUnwrap(completed.next)
        XCTAssertTrue(coordinator.isRunning)
        XCTAssertNil(coordinator.complete(last).next)
        XCTAssertFalse(coordinator.isRunning)
    }

    func testDeniedPermissionRejectsOldResultAndClearsQueuedWork() throws {
        var coordinator = PhotoLibraryRefreshCoordinator()
        let first = try XCTUnwrap(coordinator.request())
        XCTAssertNil(coordinator.request())
        coordinator.invalidate()
        XCTAssertTrue(coordinator.isRunning)
        let completed = coordinator.complete(first)
        XCTAssertFalse(completed.publish)
        XCTAssertNil(completed.next)
        XCTAssertFalse(coordinator.isRunning)
    }

    func testPermissionRecoveryWaitsForOldFetchThenPublishesFreshResult() throws {
        var coordinator = PhotoLibraryRefreshCoordinator()
        let old = try XCTUnwrap(coordinator.request())
        coordinator.invalidate()
        XCTAssertNil(coordinator.request())
        let completed = coordinator.complete(old)
        XCTAssertFalse(completed.publish)
        let fresh = try XCTUnwrap(completed.next)
        XCTAssertFalse(coordinator.complete(old).publish)
        XCTAssertTrue(coordinator.isRunning)
        XCTAssertTrue(coordinator.complete(fresh).publish)
        XCTAssertFalse(coordinator.isRunning)
    }

    func testRequestsDuringTrailingFetchStillReachTheNewestState() throws {
        var coordinator = PhotoLibraryRefreshCoordinator()
        let first = try XCTUnwrap(coordinator.request())
        _ = coordinator.request()
        let second = try XCTUnwrap(coordinator.complete(first).next)
        _ = coordinator.request()
        let third = try XCTUnwrap(coordinator.complete(second).next)
        XCTAssertNil(coordinator.complete(third).next)
    }
}
