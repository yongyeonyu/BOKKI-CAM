import CameraContracts
import XCTest
@testable import MultiPhotoModeKit

final class MultiPhotoModeSelectionPolicyTests: XCTestCase {
    func testMultiPhotoSelectionUsesRearFourByThreeDefaults() {
        var settings = CaptureSettings(mode: .multiPhoto, position: .front)
        settings.aspectRatio = .sixteenByNine
        MultiPhotoModeSelectionPolicy.applySelectionDefaults(to: &settings)
        XCTAssertEqual(settings.position, .back)
        XCTAssertEqual(settings.aspectRatio, .fourByThree)
    }
}
