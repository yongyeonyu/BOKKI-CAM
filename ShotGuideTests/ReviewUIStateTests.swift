import XCTest
@testable import ShotGuide

/// REVIEW1117-UI: state-transition regressions found in the UI/state review.
final class ReviewUIStateTests: XCTestCase {
    /// Returning to the app during a Finish Now encode must not restart the camera the encode needs off.
    @MainActor
    func testResumePreviewDoesNotStartCaptureWhileFinishingTake() {
        let controller = CameraCaptureController()
        controller.isFinishingTake = true
        controller.resumePreview()
        XCTAssertFalse(controller.isLifecycleActive)
        XCTAssertFalse(controller.hasActiveCaptureSession)
    }
}
