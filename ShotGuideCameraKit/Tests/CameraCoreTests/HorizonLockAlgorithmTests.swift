import XCTest
@testable import CameraCore

final class HorizonLockAlgorithmTests: XCTestCase {
    func testVideoCropGeometryStaysInsideSourceAndUsesEvenDimensions() {
        let portrait = VideoFramingGeometry.croppedSize(
            source: CGSize(width: 1080, height: 1920), ratio: 4.0 / 3.0)
        XCTAssertEqual(portrait, CGSize(width: 1080, height: 810))
        let landscape = VideoFramingGeometry.croppedSize(
            source: CGSize(width: 3024, height: 4032), ratio: 16.0 / 9.0)
        XCTAssertEqual(landscape, CGSize(width: 3024, height: 1700))
        XCTAssertEqual(VideoFramingGeometry.croppedSize(source: .zero, ratio: 4.0 / 3.0), .zero)
        XCTAssertEqual(VideoFramingGeometry.croppedSize(
            source: CGSize(width: CGFloat.infinity, height: 100), ratio: 1), .zero)
    }

    func testPreviewScaleInterpolationIsIndependentOfSampleCadence() {
        let single = PhotoHorizonPreviewPolicy.nextScale(current: 1, target: 1.6, elapsed: 1.0 / 30)
        var half = PhotoHorizonPreviewPolicy.nextScale(current: 1, target: 1.6, elapsed: 1.0 / 60)
        half = PhotoHorizonPreviewPolicy.nextScale(current: half, target: 1.6, elapsed: 1.0 / 60)
        XCTAssertEqual(half, single, accuracy: 1e-10)
        XCTAssertEqual(PhotoHorizonPreviewPolicy.nextScale(current: 1, target: 2, elapsed: .nan), 1)
        XCTAssertEqual(PhotoHorizonPreviewPolicy.correctionRadians(residual: .nan), 0)
        XCTAssertEqual(PhotoHorizonPreviewPolicy.correctionRadians(residual: .pi / 6), .pi / 6,
                       accuracy: 1e-10)
    }

    func testCropTracksFormatChangesAndModeReset() {
        var filter = HorizonLockAngleFilter(mode: .lock360)
        for mode in [HorizonLockMode.lock360, .off, .lock360] {
            filter.reset(mode: mode)
            for (width, height) in [(4032, 3024), (3024, 4032), (1920, 1080), (0, 0)] {
                for roll in [-Double.pi, 0, Double.pi] {
                    let transform = filter.transform(rollRadians: roll, timestamp: 1,
                                                     width: width, height: height)
                    XCTAssertEqual(transform.cropScale, HorizonLockGeometry.fixedCropScale(
                        width: width, height: height,
                        maximumCorrectionDegrees: mode.fixedCropMaximumDegrees))
                }
            }
        }
    }

    func testRollRemainsContinuousAcrossWrappedBoundary() {
        var filter = HorizonLockAngleFilter(mode: .lock360)
        let before = filter.transform(rollRadians: 179 * .pi / 180, timestamp: 1,
                                      width: 4032, height: 3024)
        let after = filter.transform(rollRadians: -179 * .pi / 180, timestamp: 2,
                                     width: 4032, height: 3024)
        XCTAssertEqual(after.rotationDegrees - before.rotationDegrees, -2, accuracy: 1e-10)
        XCTAssertEqual(after.cropScale, before.cropScale)
        XCTAssertEqual(after.presentationTimestamp, 2)
        XCTAssertEqual(after.hostTimestamp, 2)
    }
}
