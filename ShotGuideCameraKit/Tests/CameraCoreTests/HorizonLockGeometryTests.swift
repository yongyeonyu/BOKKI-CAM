import XCTest
@testable import CameraCore

final class HorizonLockGeometryTests: XCTestCase {
    func testFixedCropUsesFullCorrectionRangeAndProducesEvenDimensions() {
        let scale = HorizonLockGeometry.fixedCropScale(
            width: 1_920,
            height: 1_080,
            maximumCorrectionDegrees: 30
        )
        let dimensions = HorizonLockGeometry.outputDimensions(
            width: 1_920,
            height: 1_080,
            maximumCorrectionDegrees: 30
        )

        XCTAssertEqual(scale, 1.7549142926733277, accuracy: 0.000_001)
        XCTAssertEqual(dimensions.width, 1_094)
        XCTAssertEqual(dimensions.height, 614)
        XCTAssertEqual(dimensions.width % 2, 0)
        XCTAssertEqual(dimensions.height % 2, 0)
    }

    func testCropScaleOutputDimensionsFloorToEvenPixels() {
        let dimensions = HorizonLockGeometry.outputDimensions(
            width: 161,
            height: 121,
            cropScale: 1.25
        )

        XCTAssertEqual(dimensions.width, 128)
        XCTAssertEqual(dimensions.height, 96)
    }

    func testInvalidDimensionsAndCropScalesAreRejected() {
        let zeroWidth = HorizonLockGeometry.outputDimensions(width: 0, height: 100, cropScale: 1)
        let invalidScale = HorizonLockGeometry.outputDimensions(width: 100, height: 100, cropScale: .infinity)

        XCTAssertEqual(zeroWidth.width, 0)
        XCTAssertEqual(zeroWidth.height, 0)
        XCTAssertEqual(invalidScale.width, 0)
        XCTAssertEqual(invalidScale.height, 0)
        XCTAssertEqual(
            HorizonLockGeometry.fixedCropScale(width: 0, height: 100, maximumCorrectionDegrees: 30),
            1
        )
        XCTAssertEqual(
            HorizonLockGeometry.fixedCropScale(width: 100, height: 100, maximumCorrectionDegrees: -30),
            HorizonLockGeometry.fixedCropScale(width: 100, height: 100, maximumCorrectionDegrees: 30),
            accuracy: 0.000_001
        )
    }
}
