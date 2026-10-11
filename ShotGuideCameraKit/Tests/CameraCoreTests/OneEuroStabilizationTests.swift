import XCTest
@testable import CameraCore

final class OneEuroStabilizationTests: XCTestCase {
    func testConstantPoseHasNoStartupJumpAndRejectsInvalidSamples() {
        var filter = OneEuroFilter()
        for n in 0..<120 { XCTAssertEqual(filter.filter(2, at: Double(n) / 60), 2) }
        XCTAssertEqual(filter.filter(.nan, at: 3), 2)
        XCTAssertEqual(filter.filter(20, at: .infinity), 2)
        XCTAssertEqual(filter.filter(20, at: 1), 2)
        filter.reset()
        XCTAssertEqual(filter.filter(-3, at: 0), -3)
    }

    func testStationaryJitterAttenuationAndFastPanResponseAt30And60FPS() {
        for fps in [30.0, 60] {
            var filter = OneEuroFilter()
            var inputEnergy = 0.0, outputEnergy = 0.0
            for n in 0..<Int(fps * 8) {
                let t = Double(n) / fps
                let input = 0.006 * sin(2 * .pi * 5 * t)
                let output = filter.filter(input, at: t)
                if t > 1 { inputEnergy += input * input; outputEnergy += output * output }
            }
            XCTAssertLessThan(sqrt(outputEnergy / inputEnergy), 0.3)
            var pan = OneEuroFilter()
            var fixed = OneEuroFilter(beta: 0)
            var adaptiveLag = 0.0, fixedLag = 0.0
            for n in 0..<Int(fps * 3) {
                let t = Double(n) / fps
                let input = 0.8 * t
                adaptiveLag = input - pan.filter(input, at: t)
                fixedLag = input - fixed.filter(input, at: t)
            }
            XCTAssertLessThan(adaptiveLag / 0.8, 0.06)
            XCTAssertLessThan(adaptiveLag, fixedLag * 0.25)
        }
    }

    func testCausalGyroReducesSyntheticShakeWithoutChangingRaster() {
        for fps in [30.0, 60] {
            var stabilizer = HorizonLockStabilizer()
            let width = 3840, height = 2160
            let crop = HorizonLockGeometry.fixedCropScale(width: width, height: height, maximumCorrectionDegrees: 180)
            let focal = Double(width) / (2 * tan(70 * .pi / 360))
            var camera = 0.0
            var original: [Double] = [], stabilized: [Double] = []
            for n in 0..<Int(fps * 8) {
                let t = Double(n) / fps
                let rate = 0.005 * 2 * Double.pi * 3 * cos(2 * .pi * 3 * t)
                if n > 0 { camera += rate / fps }
                let shift = stabilizer.offset(timestamp: t, rotationRate: SIMD3(0, rate, 0),
                    sourceWidth: width, sourceHeight: height, cropScale: crop,
                    rotationDegrees: 0, fieldOfViewDegrees: 70, zoomFactor: 1,
                    baseRotationDegrees: 0, mirrored: false)
                if t > 2 {
                    original.append(camera * focal)
                    stabilized.append(camera * focal + shift.x)
                }
            }
            // Motion variance, not absolute framing position: numerical rate
            // integration can introduce a constant DC offset in the trajectory.
            func variance(_ values: [Double]) -> Double {
                let mean = values.reduce(0, +) / Double(values.count)
                return values.reduce(0) { $0 + pow($1 - mean, 2) } / Double(values.count)
            }
            XCTAssertLessThan(sqrt(variance(stabilized) / variance(original)), 0.4)
        }
    }

    func testOffsetsStayInsideRotatedSourceAtEveryRoll() {
        for size in [(3840, 2160), (2160, 3840), (1920, 1080)] {
            let crop = HorizonLockGeometry.fixedCropScale(width: size.0, height: size.1, maximumCorrectionDegrees: 180)
            for angle in stride(from: -180.0, through: 180, by: 3) {
                var stabilizer = HorizonLockStabilizer()
                var shift = (x: 0.0, y: 0.0)
                for n in 0..<15 {
                    shift = stabilizer.offset(timestamp: Double(n) / 30, rotationRate: SIMD3(20, -20, 0),
                        sourceWidth: size.0, sourceHeight: size.1, cropScale: crop,
                        rotationDegrees: angle, fieldOfViewDegrees: 65, zoomFactor: 4,
                        baseRotationDegrees: 90, mirrored: true)
                }
                let transform = HorizonLockTransform(presentationTimestamp: 1, hostTimestamp: 1,
                    rotationDegrees: angle, translationX: shift.x, translationY: shift.y,
                    cropScale: crop, sourceWidth: size.0, sourceHeight: size.1)
                let dims = transform.outputDimensions
                let needed = CGRect(x: 0, y: 0, width: dims.width, height: dims.height)
                    .applying(transform.affineTransform.inverted())
                XCTAssertGreaterThanOrEqual(needed.minX, -0.001)
                XCTAssertGreaterThanOrEqual(needed.minY, -0.001)
                XCTAssertLessThanOrEqual(needed.maxX, Double(size.0) + 0.001)
                XCTAssertLessThanOrEqual(needed.maxY, Double(size.1) + 0.001)
                XCTAssertEqual(dims, HorizonLockTransform(presentationTimestamp: 1, hostTimestamp: 1,
                    rotationDegrees: angle, cropScale: crop, sourceWidth: size.0, sourceHeight: size.1).outputDimensions)
            }
        }
    }

    func testGyroResetsAcrossGapsAndMissingRates() {
        var stabilizer = HorizonLockStabilizer()
        func step(_ time: Double, _ rate: SIMD3<Double>?) -> (x: Double, y: Double) {
            stabilizer.offset(timestamp: time, rotationRate: rate, sourceWidth: 1920, sourceHeight: 1080,
                cropScale: 2.1, rotationDegrees: 0, fieldOfViewDegrees: 70, zoomFactor: 1,
                baseRotationDegrees: 0, mirrored: false)
        }
        XCTAssertEqual(step(0, SIMD3(0, 1, 0)).x, 0)
        XCTAssertNotEqual(step(0.03, SIMD3(0, 1, 0)).x, 0)
        XCTAssertEqual(step(3, SIMD3(0, 1, 0)).x, 0)
        XCTAssertEqual(step(3.03, nil).x, 0)
        XCTAssertEqual(step(3.06, SIMD3(0, 1, 0)).x, 0)
        XCTAssertEqual(step(3.06, SIMD3(0, 1, 0)).x, 0)
    }
}
