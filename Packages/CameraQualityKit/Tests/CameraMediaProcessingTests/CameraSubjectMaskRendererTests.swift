import CameraMediaProcessing
import CoreImage
import XCTest

final class CameraSubjectMaskRendererTests: XCTestCase {
    func testSubjectFreeSceneReturnsNoForegroundMask() throws {
        let source = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5))
            .cropped(to: CGRect(x: 0, y: 0, width: 256, height: 256))
        XCTAssertNil(try CameraSubjectMaskRenderer.backgroundMask(for: source))
    }

    func testEmptyForegroundCannotBlurTheWholeScene() {
        let extent = CGRect(x: 17, y: 29, width: 640, height: 480)
        XCTAssertNil(CameraSubjectMaskRenderer.validatedBackgroundMask(
            CIImage(color: .white).cropped(to: extent)))
        XCTAssertNil(CameraSubjectMaskRenderer.validatedBackgroundMask(
            CIImage(color: .black).cropped(to: extent)))
        XCTAssertNil(CameraSubjectMaskRenderer.validatedBackgroundMask(
            CIImage(color: CIColor(red: 0.99, green: 0.99, blue: 0.99)).cropped(to: extent)))
    }

    func testForegroundAndBackgroundSurviveMaskValidation() throws {
        let extent = CGRect(x: 17, y: 29, width: 640, height: 480)
        let background = CIImage(color: .white).cropped(to: extent)
        let foreground = CIImage(color: .black).cropped(to: CGRect(x: 200, y: 160, width: 160, height: 200))
        let mask = foreground.composited(over: background)
        XCTAssertEqual(try XCTUnwrap(CameraSubjectMaskRenderer.validatedBackgroundMask(mask)).extent, extent)
    }
}
