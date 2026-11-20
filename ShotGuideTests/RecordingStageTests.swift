import XCTest
import CameraHardwareKit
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

/// REMAIN1120: A4, A5, A6, B2, B3 and the STORAGE1114 notice length.
final class RemainFixesTests: XCTestCase {
    func testREMAIN1120A4SystemEndedNoticeDoesNotClaimTheSaveBeforeItRan() {
        let text = CaptureError.endedBySystem(savesToPhotos: true).errorDescription ?? ""
        XCTAssertFalse(text.contains("is saved to Photos"))
        XCTAssertTrue(text.contains("being saved"))
        XCTAssertFalse(CaptureError.systemEndedCopyFailedNotice.isEmpty)
        XCTAssertTrue(CaptureError.systemEndedCopyFailedNotice.contains("could not be saved"))
        XCTAssertTrue(CaptureError.systemEndedCopyFailedNotice.contains("kept"))
    }

    func testREMAIN1120A6PhotoNeedsRoomAndUnreadableSpaceNeverBlocks() {
        XCTAssertFalse(RecordingStoragePolicy.allowsPhoto(freeBytes: RecordingStoragePolicy.photoBytes - 1))
        XCTAssertTrue(RecordingStoragePolicy.allowsPhoto(freeBytes: RecordingStoragePolicy.photoBytes))
        XCTAssertTrue(RecordingStoragePolicy.allowsPhoto(freeBytes: nil))
        XCTAssertTrue(RecordingStoragePolicy.allowsPhoto(freeBytes: 0))
        XCTAssertTrue(RecordingStoragePolicy.photoBytes < RecordingStoragePolicy.startBytes)
    }

    func testREMAIN1120StorageNoticeStaysFiveSeconds() {
        XCTAssertEqual(RecordingStoragePolicy.noticeSeconds, 5.0)
    }

    func testREMAIN1120A5B2QuickTakeAlwaysRestoresThePhotoGraph() {
        XCTAssertTrue(QuickTakePreviewRestorePolicy.restores(requested: false, isQuickTake: true))
        XCTAssertTrue(QuickTakePreviewRestorePolicy.restores(requested: true, isQuickTake: false))
        XCTAssertFalse(QuickTakePreviewRestorePolicy.restores(requested: false, isQuickTake: false))
        XCTAssertFalse(QuickTakePreviewRestorePolicy.restoreFailedNotice.lowercased().contains("fail"))
        XCTAssertTrue(QuickTakePreviewRestorePolicy.restoreFailedNotice.contains("saved"))
    }

    func testREMAIN1120B3InterruptionHoldsShutterExceptWhileRecording() {
        XCTAssertTrue(CaptureInterruptionPolicy.disablesShutter(isInterrupted: true, isRecording: false))
        XCTAssertFalse(CaptureInterruptionPolicy.disablesShutter(isInterrupted: true, isRecording: true))
        XCTAssertFalse(CaptureInterruptionPolicy.disablesShutter(isInterrupted: false, isRecording: false))
    }
}
