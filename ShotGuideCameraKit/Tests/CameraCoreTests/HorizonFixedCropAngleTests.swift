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
        XCTAssertEqual(HorizonFixedCropAngle.allCases.map(\.rawValue), [10, 15, 20, 30])
    }
}
