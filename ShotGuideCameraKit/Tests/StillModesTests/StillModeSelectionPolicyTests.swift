import CameraContracts
import XCTest
@testable import StillModes

final class StillModeSelectionPolicyTests: XCTestCase {
    func testPortraitModeUsesFourByThreeAspectRatio() {
        var settings = CaptureSettings(mode: .portrait)
        settings.aspectRatio = .sixteenByNine
        StillModeSelectionPolicy.applySelectionDefaults(for: .portrait, to: &settings)
        XCTAssertEqual(settings.aspectRatio, .fourByThree)
    }

    func testPhotoModesKeepTheirExistingAspectRatio() {
        var settings = CaptureSettings(mode: .photo)
        settings.aspectRatio = .sixteenByNine
        StillModeSelectionPolicy.applySelectionDefaults(for: .photo, to: &settings)
        StillModeSelectionPolicy.applySelectionDefaults(for: .spatialPhoto, to: &settings)
        XCTAssertEqual(settings.aspectRatio, .sixteenByNine)
    }
}
