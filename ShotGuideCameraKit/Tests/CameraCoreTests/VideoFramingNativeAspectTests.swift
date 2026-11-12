import XCTest
import CameraCore

final class VideoFramingNativeAspectTests: XCTestCase {
    func testNativeAspectIsOrientationIndependentWithOnePercentTolerance() {
        let sixteenByNine = 16.0 / 9.0
        let fourByThree = 4.0 / 3.0
        XCTAssertTrue(VideoFramingGeometry.isNativeAspect(width: 3840, height: 2160, landscapeRatio: sixteenByNine))
        XCTAssertTrue(VideoFramingGeometry.isNativeAspect(width: 2160, height: 3840, landscapeRatio: sixteenByNine))
        XCTAssertFalse(VideoFramingGeometry.isNativeAspect(width: 4032, height: 3024, landscapeRatio: sixteenByNine))
        XCTAssertTrue(VideoFramingGeometry.isNativeAspect(width: 4032, height: 3024, landscapeRatio: fourByThree))
        XCTAssertFalse(VideoFramingGeometry.isNativeAspect(width: 3840, height: 2160, landscapeRatio: fourByThree))
        // 4224x2240 is 1.886: outside 1% of 16:9. 1920x1088 is 1.765: inside.
        XCTAssertFalse(VideoFramingGeometry.isNativeAspect(width: 4224, height: 2240, landscapeRatio: sixteenByNine))
        XCTAssertTrue(VideoFramingGeometry.isNativeAspect(width: 1920, height: 1088, landscapeRatio: sixteenByNine))
    }

    func testNoRatioOrEmptyRasterIsNeverNative() {
        // 1:1 passes no ratio: no sensor format is square, not even a square raster.
        XCTAssertFalse(VideoFramingGeometry.isNativeAspect(width: 1080, height: 1080, landscapeRatio: nil))
        XCTAssertFalse(VideoFramingGeometry.isNativeAspect(width: 0, height: 1080, landscapeRatio: 16.0 / 9.0))
        XCTAssertFalse(VideoFramingGeometry.isNativeAspect(width: 1920, height: 0, landscapeRatio: 16.0 / 9.0))
        XCTAssertFalse(VideoFramingGeometry.isNativeAspect(width: -1920, height: -1080, landscapeRatio: 16.0 / 9.0))
    }
}
