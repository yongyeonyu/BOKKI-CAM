import XCTest
@testable import MultiCameraModes

final class DualCaptureSupportPolicyTests: XCTestCase {
    func testSupportedMultiCamPreservesAudioAndCosts() {
        let decision = evaluate(hardwareCost: 1, systemPressureCost: 1)

        XCTAssertTrue(decision.isSupported)
        XCTAssertTrue(decision.supportsAudio)
        XCTAssertTrue(decision.supportsIndependentVideoOutputs)
        XCTAssertEqual(decision.hardwareCost, 1)
        XCTAssertEqual(decision.systemPressureCost, 1)
        XCTAssertNil(decision.issue)
    }

    func testMissingAudioLeavesVideoSupportedWithAnIssue() {
        let decision = DualCaptureSupportPolicy.evaluate(
            isMultiCamSupported: true,
            hasFrontCamera: true,
            hasBackCamera: true,
            canAddIndependentOutputs: true,
            supportsAudio: false,
            hardwareCost: nil,
            systemPressureCost: nil
        )

        XCTAssertTrue(decision.isSupported)
        XCTAssertFalse(decision.supportsAudio)
        XCTAssertEqual(decision.issue, .audioUnavailable)
    }

    func testHardwareAndPressureCostsAboveLimitAreRejected() {
        let hardware = evaluate(hardwareCost: 1.01, systemPressureCost: 0)
        XCTAssertFalse(hardware.isSupported)
        XCTAssertEqual(hardware.issue, .hardwareCostExceeded)

        let pressure = evaluate(hardwareCost: 0, systemPressureCost: 1.01)
        XCTAssertFalse(pressure.isSupported)
        XCTAssertEqual(pressure.issue, .systemPressureExceeded)
    }

    func testRequiredCapabilitiesAreCheckedInOrder() {
        let unsupported = DualCaptureSupportPolicy.evaluate(
            isMultiCamSupported: false,
            hasFrontCamera: false,
            hasBackCamera: false,
            canAddIndependentOutputs: false,
            supportsAudio: true,
            hardwareCost: nil,
            systemPressureCost: nil
        )
        XCTAssertEqual(unsupported.issue, .multiCameraUnavailable)

        let missingCamera = DualCaptureSupportPolicy.evaluate(
            isMultiCamSupported: true,
            hasFrontCamera: true,
            hasBackCamera: false,
            canAddIndependentOutputs: false,
            supportsAudio: true,
            hardwareCost: nil,
            systemPressureCost: nil
        )
        XCTAssertEqual(missingCamera.issue, .camerasMissing)

        let missingOutput = DualCaptureSupportPolicy.evaluate(
            isMultiCamSupported: true,
            hasFrontCamera: true,
            hasBackCamera: true,
            canAddIndependentOutputs: false,
            supportsAudio: true,
            hardwareCost: nil,
            systemPressureCost: nil
        )
        XCTAssertEqual(missingOutput.issue, .independentOutputsUnavailable)
    }

    private func evaluate(
        hardwareCost: Float?,
        systemPressureCost: Float?
    ) -> DualCaptureSupportDecision {
        DualCaptureSupportPolicy.evaluate(
            isMultiCamSupported: true,
            hasFrontCamera: true,
            hasBackCamera: true,
            canAddIndependentOutputs: true,
            supportsAudio: true,
            hardwareCost: hardwareCost,
            systemPressureCost: systemPressureCost
        )
    }
}
