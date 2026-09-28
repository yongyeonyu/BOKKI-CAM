import XCTest
@testable import ShotGuide

final class ActionCaptureRequestTests: XCTestCase {
    @MainActor func testNormalLaunchDoesNotRequestCapture() {
        let requests = ActionCaptureRequest()
        XCTAssertNil(requests.id)
        XCTAssertFalse(requests.suppressesCameraEvent)
    }

    @MainActor func testRepeatedPressWhileStartingCoalescesAndConsumesOnce() throws {
        let requests = ActionCaptureRequest()
        requests.enqueue()
        let id = try XCTUnwrap(requests.id)
        requests.enqueue()
        XCTAssertEqual(requests.id, id)
        XCTAssertTrue(requests.isPending(id))
        requests.finish(id)
        XCTAssertFalse(requests.isPending(id))
        XCTAssertNil(requests.id)
        XCTAssertTrue(requests.suppressesCameraEvent)
    }

    @MainActor func testOldTaskCannotClearNewRequest() throws {
        let requests = ActionCaptureRequest()
        requests.enqueue()
        let old = try XCTUnwrap(requests.id)
        requests.finish(old)
        requests.enqueue()
        let current = try XCTUnwrap(requests.id)
        requests.finish(old)
        XCTAssertNotEqual(old, current)
        XCTAssertTrue(requests.isPending(current))
    }

    @MainActor func testBackgroundCancellationDoesNotSurviveNextLaunch() throws {
        let requests = ActionCaptureRequest()
        requests.enqueue()
        let id = try XCTUnwrap(requests.id)
        requests.cancel()
        XCTAssertNil(requests.id)
        XCTAssertFalse(requests.isPending(id))
        XCTAssertNil(ActionCaptureRequest().id)
    }
}
