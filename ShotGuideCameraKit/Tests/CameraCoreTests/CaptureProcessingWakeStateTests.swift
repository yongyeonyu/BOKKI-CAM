import CameraCore
import XCTest

final class CaptureProcessingWakeStateTests: XCTestCase {
    func testRepeatedEnqueuesShareOnePassAndLaterEnqueueGetsNextPass() {
        var state = CaptureProcessingWakeState()
        state.request(); state.request(); state.request()
        XCTAssertTrue(state.takeRequest(isActive: true, isRecording: false, isCritical: false))
        XCTAssertFalse(state.takeRequest(isActive: true, isRecording: false, isCritical: false))
        state.request()
        XCTAssertTrue(state.takeRequest(isActive: true, isRecording: false, isCritical: false))
    }

    func testSafetyPauseRetainsRequestUntilForegroundIsReady() {
        var state = CaptureProcessingWakeState()
        state.request()
        XCTAssertFalse(state.takeRequest(isActive: false, isRecording: false, isCritical: false))
        XCTAssertFalse(state.takeRequest(isActive: true, isRecording: true, isCritical: false))
        XCTAssertFalse(state.takeRequest(isActive: true, isRecording: false, isCritical: true))
        XCTAssertTrue(state.hasPendingRequest)
        XCTAssertTrue(state.takeRequest(isActive: true, isRecording: false, isCritical: false))
        XCTAssertFalse(state.hasPendingRequest)
    }
}
