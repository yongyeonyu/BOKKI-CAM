import XCTest
@testable import ShotGuide

// STRUCT1101 / EDGE1101
final class RecordingStageTests: XCTestCase {
    func testCriticalPressureStopsOnlyAnIdleRecording() {
        let stop = CameraCaptureController.shouldSafeStopForCriticalPressure
        XCTAssertTrue(stop(.critical, false, true, false))
        XCTAssertTrue(stop(.nominal, true, true, false))
        XCTAssertFalse(stop(.critical, false, false, false), "not recording")
        XCTAssertFalse(stop(.critical, false, true, true), "finalize already running")
        XCTAssertFalse(stop(.serious, false, true, false), "CRITFL1005: serious never ends a recording")
    }

    func testForwardGapLimitsKeepPreSplitBehaviour() {
        XCTAssertEqual(RecordingReadbackVerifier.multiCamForwardGapLimitSeconds, 1)
        XCTAssertNil(RecordingReadbackVerifier.singleCameraForwardGapLimitSeconds)
    }

    func testLaunchArgumentsFollowTheBuildGate() {
        // The gate is decided by the app target's compilation conditions, not this test target's.
        XCTAssertEqual(LaunchArguments.contains(["-ShotGuideCameraDemo"], .cameraDemo), LaunchArguments.isEnabled)
        XCTAssertEqual(LaunchArguments.index(in: ["a", "-ShotGuideCameraDemo"], .cameraDemo), LaunchArguments.isEnabled ? 1 : nil)
    }
}
