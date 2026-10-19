import XCTest
@testable import ShotGuide

final class SoakPreferenceIsolationTests: XCTestCase {
    func testIP11V1013AQueueIsolationDoesNotRequireRecordingRepeatProbe() {
        let arguments = ["-ShotGuideUITestIsolatePendingWork", "-ShotGuideUITestNoPreferencePersistence",
                         "-ShotGuideUITestPerformance", "-ShotGuideUITestModeBenchmark"]
        XCTAssertEqual(
            CameraPerformanceProbe.isolatesPendingWork(arguments: arguments),
            CameraPerformanceProbe.recordingAcceptanceCompiled
        )
        XCTAssertFalse(arguments.contains("-ShotGuideUITestRecordingRepeat"))
        XCTAssertFalse(CameraPerformanceProbe.isolatesPendingWork(arguments: ["-ShotGuideUITestIsolatePendingWork"]))
        XCTAssertFalse(CameraPerformanceProbe.isolatesPendingWork(arguments: []))
    }

    func testShouldPersistCapturePreferencesForNormalLaunch() {
        XCTAssertTrue(
            CameraCaptureController.shouldPersistCapturePreferences(arguments: [])
        )
    }

    func testShouldNotPersistCapturePreferencesForEveryRecognizedSoakProfile() {
        for profile in CameraReliabilitySoakProfile.allCases {
            XCTAssertFalse(
                CameraCaptureController.shouldPersistCapturePreferences(arguments: [
                    "-ShotGuideUITestSoak",
                    "-ShotGuideUITestSoakProfile",
                    profile.rawValue
                ]),
                "recognized soak profile should isolate persisted capture preferences: \(profile.rawValue)"
            )
        }
    }

    func testShouldPersistCapturePreferencesWhenSoakRequestIsIncompleteOrUnknown() {
        XCTAssertTrue(
            CameraCaptureController.shouldPersistCapturePreferences(arguments: [
                "-ShotGuideUITestSoak"
            ])
        )
        XCTAssertTrue(
            CameraCaptureController.shouldPersistCapturePreferences(arguments: [
                "-ShotGuideUITestSoak",
                "-ShotGuideUITestSoakProfile",
                "unknown"
            ])
        )
    }
}
