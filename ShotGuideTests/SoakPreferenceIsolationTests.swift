import XCTest
@testable import ShotGuide

final class SoakPreferenceIsolationTests: XCTestCase {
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
