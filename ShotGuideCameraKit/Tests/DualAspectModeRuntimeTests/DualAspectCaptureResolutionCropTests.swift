import DualAspectModeRuntime
import XCTest

/// REVTOP1027: the app's `CaptureVideoResolution.maximumAspectCrop` now delegates here, so the
/// orientation cases from `testDualAspectCropResolutionTracksPhysicalOrientation` run on the host.
final class DualAspectCaptureResolutionCropTests: XCTestCase {
    func testCropTracksPhysicalOrientation() {
        XCTAssertEqual(
            DualAspectCaptureResolution.uhd4K.maximumAspectCrop(portrait: false, deviceOrientation: .portrait),
            DualAspectCaptureResolution(width: 2_160, height: 1_216))
        XCTAssertEqual(
            DualAspectCaptureResolution.uhd4K.maximumAspectCrop(portrait: false, deviceOrientation: .landscapeRight),
            .uhd4K)
        XCTAssertEqual(
            DualAspectCaptureResolution.uhd4K.maximumAspectCrop(portrait: true, deviceOrientation: .portrait),
            DualAspectCaptureResolution(width: 2_160, height: 3_840))
        XCTAssertEqual(
            DualAspectCaptureResolution.hd1080.maximumAspectCrop(portrait: true, deviceOrientation: .portrait),
            DualAspectCaptureResolution(width: 1_080, height: 1_920))
        XCTAssertEqual(
            DualAspectCaptureResolution.hd1080.maximumAspectCrop(portrait: false, deviceOrientation: .portrait),
            DualAspectCaptureResolution(width: 1_080, height: 608))
    }

    func testAutomaticResolutionIsReturnedUnchanged() {
        XCTAssertEqual(
            DualAspectCaptureResolution.automatic.maximumAspectCrop(portrait: true, deviceOrientation: .portrait),
            .automatic)
    }
}
