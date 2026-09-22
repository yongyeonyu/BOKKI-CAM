import XCTest
@testable import CameraModesKit

final class SingleCameraPreviewReadbackPolicyTests: XCTestCase {
    func testReadbackScheduleCoversImmediateDelayedAndPersistentStartup() {
        XCTAssertEqual(
            SingleCameraPreviewReadbackPolicy.delayMilliseconds,
            [250, 1_000, 3_000]
        )
    }

    func testPreviewingWinsOverOtherSignals() {
        XCTAssertEqual(
            classify(running: false, interrupted: true, previewing: true),
            .previewing
        )
    }

    func testStoppedAndInterruptedSessionsAreSeparated() {
        XCTAssertEqual(classify(running: true, interrupted: true), .sessionInterrupted)
        XCTAssertEqual(classify(running: false), .sessionNotRunning)
    }

    func testConnectionFailuresAreSeparatedFromFrameWait() {
        XCTAssertEqual(
            classify(connectionAvailable: false, connectionEnabled: false),
            .connectionUnavailable
        )
        XCTAssertEqual(classify(connectionEnabled: false), .connectionDisabled)
        XCTAssertEqual(classify(), .waitingForFrames)
    }

    private func classify(
        running: Bool = true,
        interrupted: Bool = false,
        previewing: Bool = false,
        connectionAvailable: Bool = true,
        connectionEnabled: Bool = true
    ) -> SingleCameraPreviewReadbackState {
        SingleCameraPreviewReadbackPolicy.classify(
            sessionRunning: running,
            sessionInterrupted: interrupted,
            isPreviewing: previewing,
            connectionAvailable: connectionAvailable,
            connectionEnabled: connectionEnabled
        )
    }
}
