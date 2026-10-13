import XCTest
@testable import ShotGuide

final class SoakPreferenceIsolationTests: XCTestCase {
    func testIP11V1013AQueueIsolationDoesNotRequireRecordingRepeatProbe() {
        let arguments = ["-ShotGuideUITestIsolatePendingWork", "-ShotGuideUITestNoPreferencePersistence",
                         "-ShotGuideUITestPerformance", "-ShotGuideUITestModeBenchmark"]
        #if SHOTGUIDE_RECORDING_ACCEPTANCE
        XCTAssertTrue(CameraPerformanceProbe.isolatesPendingWork(arguments: arguments))
        #else
        XCTAssertFalse(CameraPerformanceProbe.isolatesPendingWork(arguments: arguments))
        #endif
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
