import XCTest
@testable import MultiCameraModes

final class MultiCameraPreviewFrameDeliveryPolicyTests: XCTestCase {
    func testHardwareOnlyMultiCameraWithoutFrameEffectsSkipsSoftwareFrames() {
        XCTAssertFalse(MultiCameraPreviewFrameDeliveryPolicy.requiresSoftwarePreviewFrames(
            isMultiCameraMode: true,
            softwarePreviewSelected: false,
            previewEffectsRequireFrames: false
        ))
    }

    func testSoftwarePreviewSelectionRequiresFrames() {
        XCTAssertTrue(MultiCameraPreviewFrameDeliveryPolicy.requiresSoftwarePreviewFrames(
            isMultiCameraMode: true,
            softwarePreviewSelected: true,
            previewEffectsRequireFrames: false
        ))
    }

    func testPreviewEffectRequiresFrames() {
        XCTAssertTrue(MultiCameraPreviewFrameDeliveryPolicy.requiresSoftwarePreviewFrames(
            isMultiCameraMode: true,
            softwarePreviewSelected: false,
            previewEffectsRequireFrames: true
        ))
    }

    func testNonMultiCameraModeDoesNotRequestMultiCameraFrames() {
        XCTAssertFalse(MultiCameraPreviewFrameDeliveryPolicy.requiresSoftwarePreviewFrames(
            isMultiCameraMode: false,
            softwarePreviewSelected: true,
            previewEffectsRequireFrames: true
        ))
    }
}
