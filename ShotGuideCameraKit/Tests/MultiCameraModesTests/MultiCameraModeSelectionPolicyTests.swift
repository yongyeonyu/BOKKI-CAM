import CameraContracts
import XCTest
@testable import MultiCameraModes

final class MultiCameraModeSelectionPolicyTests: XCTestCase {
    func testSelectionCapsMultiCameraFrameRateWithoutLoweringSupportedRate() {
        var settings = CaptureSettings(mode: .creator, frameRate: 120)
        MultiCameraModeSelectionPolicy.applySelectionDefaults(for: .creator, to: &settings)
        XCTAssertEqual(settings.frameRate, 30)

        settings.frameRate = 60
        MultiCameraModeSelectionPolicy.applySelectionDefaults(for: .dualCapture, to: &settings)
        XCTAssertEqual(settings.frameRate, 60)
    }

    func testGraphFamilyRespectsDualAspectTopology() {
        XCTAssertEqual(
            MultiCameraModeSelectionPolicy.graphFamily(
                for: .dualAspect,
                dualAspectUsesIndependentLenses: true
            ),
            .dualAspect
        )
        XCTAssertEqual(
            MultiCameraModeSelectionPolicy.graphFamily(
                for: .dualAspect,
                dualAspectUsesIndependentLenses: false
            ),
            .single
        )
        XCTAssertEqual(
            MultiCameraModeSelectionPolicy.graphFamily(
                for: .dualCapture,
                dualAspectUsesIndependentLenses: false
            ),
            .multiCam
        )
        XCTAssertEqual(
            MultiCameraModeSelectionPolicy.graphFamily(
                for: .photo,
                dualAspectUsesIndependentLenses: false
            ),
            .single
        )
    }
}
