import XCTest
@testable import CameraCore

/// HZFIX1029: a video horizon lock sized for a user angle keeps one output size; a roll
/// beyond that angle stays at the limit (VIDCLAMP1031); Auto fit (angle 0) magnifies instead.
final class HorizonLockFixedAngleZoomTests: XCTestCase {
    func testOutputSizeIsConstantAndZoomStartsBeyondTheAngle() {
        var filter = HorizonLockAngleFilter(mode: .lock360, fixedCropMaximumDegrees: 15)
        XCTAssertEqual(filter.cropMaximumDegrees, 15)
        let level = filter.transform(rollRadians: 0, timestamp: 0, width: 1920, height: 1080)
        let within = filter.transform(rollRadians: 10 * Double.pi / 180, timestamp: 1, width: 1920, height: 1080)
        let beyond = filter.transform(rollRadians: 30 * Double.pi / 180, timestamp: 2, width: 1920, height: 1080)
        XCTAssertEqual(level.outputDimensions, within.outputDimensions)
        XCTAssertEqual(within.outputDimensions, beyond.outputDimensions, "the writer size never changes")
        XCTAssertEqual(level.zoom, 1); XCTAssertEqual(within.zoom, 1)
        XCTAssertEqual(beyond.zoom, 1, "a fixed angle stops correcting at its limit")
        XCTAssertEqual(abs(beyond.rotationDegrees), 15, accuracy: 0.001)
        // 16:9 at 15°: bounding scale 1.426 (short edge governs) → 1346 × 756 (even floor);
        // the mode's own 90° default would be 1080 × 606.
        XCTAssertEqual(within.outputDimensions.width, 1346, accuracy: 2)
        XCTAssertEqual(within.outputDimensions.height, 756, accuracy: 2)
        let legacy = HorizonLockAngleFilter(mode: .lock360)
        XCTAssertEqual(legacy.cropMaximumDegrees, 90)
    }

    func testZoomedAffineStillCoversTheOutputRaster() {
        var filter = HorizonLockAngleFilter(mode: .lock360, fixedCropMaximumDegrees: 0)
        let beyond = filter.transform(rollRadians: 25 * Double.pi / 180, timestamp: 0, width: 4032, height: 3024)
        let inverse = beyond.affineTransform.inverted()
        let out = beyond.outputDimensions
        // Every output corner must map inside the source raster.
        for corner in [CGPoint(x: 0, y: 0), CGPoint(x: CGFloat(out.width), y: 0),
                       CGPoint(x: 0, y: CGFloat(out.height)), CGPoint(x: CGFloat(out.width), y: CGFloat(out.height))] {
            let source = corner.applying(inverse)
            XCTAssertGreaterThanOrEqual(source.x, -1); XCTAssertLessThanOrEqual(source.x, 4033)
            XCTAssertGreaterThanOrEqual(source.y, -1); XCTAssertLessThanOrEqual(source.y, 3025)
        }
    }
}
