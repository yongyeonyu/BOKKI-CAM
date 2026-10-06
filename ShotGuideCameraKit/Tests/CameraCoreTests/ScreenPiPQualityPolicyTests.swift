import XCTest
@testable import CameraCore

final class ScreenPiPQualityPolicyTests: XCTestCase {
    func testScreenPixelsCannotReplaceLargerSelectedMovie() {
        XCTAssertThrowsError(try ScreenPiPQualityPolicy.pixelCrop(
            region: CGRect(x: 0, y: 0, width: 375, height: 667),
            contentRect: CGRect(x: 0, y: 0, width: 375, height: 812),
            capturedSize: CGSize(width: 1125, height: 2436),
            outputSize: CGSize(width: 2160, height: 3840))) {
            XCTAssertEqual($0 as? ScreenPiPQualityPolicy.Failure, .rasterBelowSelection)
        }
    }

    func testWindowOffsetsCropInwardAndPreserveAspectWithoutUpscaling() throws {
        let crop = try ScreenPiPQualityPolicy.pixelCrop(
            region: CGRect(x: 30, y: 75, width: 320, height: 180),
            contentRect: CGRect(x: 10, y: 15, width: 390, height: 844),
            capturedSize: CGSize(width: 1170, height: 2532),
            outputSize: CGSize(width: 640, height: 360))
        XCTAssertEqual(crop, CGRect(x: 60, y: 180, width: 960, height: 540))
    }

    func testRotatedOrToolbarSizedRegionDoesNotStretchIntoChosenAspect() {
        XCTAssertThrowsError(try ScreenPiPQualityPolicy.pixelCrop(
            region: CGRect(x: 0, y: 0, width: 400, height: 700),
            contentRect: CGRect(x: 0, y: 0, width: 400, height: 850),
            capturedSize: CGSize(width: 1200, height: 2550),
            outputSize: CGSize(width: 640, height: 360))) {
            XCTAssertEqual($0 as? ScreenPiPQualityPolicy.Failure, .aspectMismatch)
        }
    }

    func testDisplayCadenceMustCoverTheWholeNativeTake() throws {
        try ScreenPiPQualityPolicy.validateCadence(frameCount: 301, firstPTS: 100, lastPTS: 110,
            selectedFPS: 30, maximumGap: 1 / 30, nativeStartPTS: 100, nativeEndPTS: 110)
        XCTAssertThrowsError(try ScreenPiPQualityPolicy.validateCadence(frameCount: 241,
            firstPTS: 102, lastPTS: 110, selectedFPS: 30, maximumGap: 1 / 30,
            nativeStartPTS: 100, nativeEndPTS: 110)) {
            XCTAssertEqual($0 as? ScreenPiPQualityPolicy.Failure, .incompleteCoverage)
        }
        XCTAssertThrowsError(try ScreenPiPQualityPolicy.validateCadence(frameCount: 301,
            firstPTS: 100, lastPTS: 110, selectedFPS: 30, maximumGap: 0.2,
            nativeStartPTS: 100, nativeEndPTS: 110)) {
            XCTAssertEqual($0 as? ScreenPiPQualityPolicy.Failure, .cadenceMismatch)
        }
    }
}
