import XCTest
@testable import CameraCore

/// HZFIX1029: a fixed leveling crop keeps one output size for every tilt up to its angle.
final class HorizonFixedCropAngleTests: XCTestCase {
    func testSameOutputSizeForEveryTiltWithinTheAngle() {
        let fixed = HorizonFixedCropAngle.degrees15
        let reference = fixed.outputDimensions(width: 4032, height: 3024)
        for degrees in [0.0, 3, 8, 14.9, 15] {
            let size = HorizonLeveling.outputDimensions(width: 4032, height: 3024,
                                                        rollRadians: degrees * .pi / 180,
                                                        fixedCropRadians: fixed.radians)
            XCTAssertEqual(size, reference, "\(degrees)°")
        }
        // 4:3 at ±15°: bounding factor 1.311 (short edge governs) → ≈ 0.763 of 4032×3024.
        XCTAssertEqual(reference.width, 3076, accuracy: 2)
        XCTAssertEqual(reference.height, 2308, accuracy: 2)
    }

    func testBeyondTheAngleTheCropGrowsInsteadOfUncoveringCorners() {
        let fixed = HorizonFixedCropAngle.degrees10
        let within = fixed.outputDimensions(width: 4032, height: 3024)
        let beyond = HorizonLeveling.outputDimensions(width: 4032, height: 3024,
                                                      rollRadians: 20 * .pi / 180,
                                                      fixedCropRadians: fixed.radians)
        XCTAssertLessThan(beyond.width, within.width)
        XCTAssertEqual(beyond, HorizonLeveling.outputDimensions(width: 4032, height: 3024,
                                                                rollRadians: 20 * .pi / 180))
    }

    func testNoFixedAngleKeepsTodaysBehaviour() {
        let roll = 7 * Double.pi / 180
        XCTAssertEqual(HorizonLeveling.outputDimensions(width: 1920, height: 1080, rollRadians: roll),
                       HorizonLeveling.outputDimensions(width: 1920, height: 1080, rollRadians: roll, fixedCropRadians: nil))
        XCTAssertEqual(HorizonFixedCropAngle.default, .degrees15)
        XCTAssertEqual(HorizonFixedCropAngle.allCases.map(\.rawValue), [10, 15, 20, 30, 180])
    }

    /// HZFULL1117: the 18 Pro Max shake test reached 51° while ±30° stopped there; Full levels any tilt
    /// at one zoom, and the crop it needs is the frame's diagonal, not the 180° bounding scale (1.0).
    func testFullLevelsEveryTiltAtOneSize() {
        let full = HorizonFixedCropAngle.full
        XCTAssertEqual(full.title, "Full")
        let reference = full.outputDimensions(width: 3024, height: 4032)
        XCTAssertEqual(reference.width, 1814, accuracy: 2)
        XCTAssertEqual(reference.height, 2419, accuracy: 2)
        for degrees in stride(from: -180.0, through: 180, by: 7.5) {
            let radians = degrees * .pi / 180
            XCTAssertEqual(HorizonLeveling.clampedRoll(radians, fixedCropRadians: full.radians), radians)
            let size = HorizonLeveling.outputDimensions(width: 3024, height: 4032, rollRadians: radians,
                                                        fixedCropRadians: full.radians)
            XCTAssertEqual(size, reference, "\(degrees)°")
            let needed = HorizonLeveling.boundingScale(width: 3024, height: 4032, radians: radians)
            XCTAssertLessThanOrEqual(needed, 3024 / reference.width + 0.005, "corners show at \(degrees)°")
        }
        let video = HorizonLockGeometry.outputDimensions(width: 3024, height: 4032, maximumCorrectionDegrees: 180)
        XCTAssertEqual(video.width, 1814)
        XCTAssertEqual(video.height, 2418)
        for degrees in [-51.0, 45, 90, 135] {
            XCTAssertEqual(HorizonLockGeometry.correction(
                targetDegrees: degrees, width: 3024, height: 4032,
                cropScale: HorizonLockGeometry.fixedCropScale(width: 3024, height: 4032, maximumCorrectionDegrees: 180),
                fixedLimitDegrees: 180).rotationDegrees, degrees)
        }
    }

    func testAnglesUpToThirtyKeepTheirSize() {
        for angle in HorizonFixedCropAngle.allCases where angle != .full {
            let scale = HorizonLeveling.boundingScale(width: 4032, height: 3024, radians: angle.radians)
            let size = angle.outputDimensions(width: 4032, height: 3024)
            XCTAssertEqual(size.width, (4032 / scale).rounded(.down), accuracy: 2, "\(angle.title)")
        }
    }
}
