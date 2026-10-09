import XCTest
@testable import CameraContracts

final class DeferredPhotoFailurePolicyTests: XCTestCase {
    private let mismatch = "composition_blocked: strategy=threeSimultaneous, reason=measured_pts_delta_exceeded_50ms"

    func testPersistedTimestampMismatchRequiresNewCapture() {
        XCTAssertTrue(DeferredPhotoFailurePolicy.requiresNewCapture(["composition": mismatch]))
    }

    func testTransientAndUnknownFailuresRemainRetryable() {
        for failures in [[:], ["composition": "Interrupted export"],
                         ["processing": mismatch], ["composition": mismatch + "_unknown"]] {
            XCTAssertFalse(DeferredPhotoFailurePolicy.requiresNewCapture(failures))
        }
    }

    func testOriginalSaveOrOtherRecoverableFailuresCanStillBeRepaired() {
        XCTAssertFalse(DeferredPhotoFailurePolicy.requiresNewCapture([
            "composition": mismatch, "originals": "Photos authorization required"
        ]))
    }
}
