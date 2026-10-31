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

    func testForwardGapLimitExemptsTimeLapseOnly() {
        XCTAssertEqual(RecordingReadbackVerifier.forwardGapLimit(for: .video), 1)
        XCTAssertEqual(RecordingReadbackVerifier.forwardGapLimit(for: .slowMotion), 1)
        XCTAssertNil(RecordingReadbackVerifier.forwardGapLimit(for: .timeLapse))
    }

    func testLaunchArgumentsAreReadOnlyInGatedBuilds() {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        XCTAssertTrue(LaunchArguments.contains(["-ShotGuideCameraDemo"], .cameraDemo))
        XCTAssertEqual(LaunchArguments.index(in: ["a", "-ShotGuideCameraDemo"], .cameraDemo), 1)
        #else
        XCTAssertFalse(LaunchArguments.contains(["-ShotGuideCameraDemo"], .cameraDemo))
        #endif
    }
}
