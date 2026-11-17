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

    /// A mode/settings change parked during the record countdown is dropped when the take starts.
    @MainActor
    func testParkedControlIsDroppedWhenRecordingStarts() {
        let controller = CameraCaptureController()
        controller.deferredCameraControl = .mode(.video)
        controller.isRecording = true
        XCTAssertNil(controller.deferredCameraControl)
        controller.isRecording = false
    }
}
