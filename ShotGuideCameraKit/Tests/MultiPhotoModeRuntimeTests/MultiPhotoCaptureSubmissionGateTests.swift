import XCTest
@testable import MultiPhotoModeRuntime

final class MultiPhotoCaptureSubmissionGateTests: XCTestCase {
    func testCancellationBeforeQueueDispatchPreventsAnyRequest() {
        let gate = MultiPhotoCaptureSubmissionGate()
        gate.cancel()
        var requests = 0
        XCTAssertFalse(gate.submitIfActive { requests += 3 })
        XCTAssertEqual(requests, 0)
    }

    func testPreparedGroupIsSubmittedTogetherAndLaterCancellationBlocksTheNextSubmission() {
        let gate = MultiPhotoCaptureSubmissionGate()
        var requests: [Int] = []
        XCTAssertTrue(gate.submitIfActive { requests.append(contentsOf: [1, 2, 3]) })
        gate.cancel()
        XCTAssertFalse(gate.submitIfActive { requests.append(4) })
        XCTAssertEqual(requests, [1, 2, 3])
    }
}
