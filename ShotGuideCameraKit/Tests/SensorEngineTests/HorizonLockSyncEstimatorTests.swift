import XCTest
@testable import SensorEngine

/// HZSYNC1117: the estimator finds the delay between the frame clock and the motion clock from the image
/// turn alone.
final class HorizonLockSyncEstimatorTests: XCTestCase {
    /// A hard side-to-side shake: two sines, up to ~230°/s.
    private func phoneRoll(_ time: Double) -> Double {
        0.35 * sin(2 * .pi * 2.1 * time) + 0.12 * sin(2 * .pi * 5.3 * time + 0.7)
    }

    private func observations(
        trueBase: Double,
        frameRate: Double,
        exposure: Double,
        seconds: Double = 2.5,
        gain: Double = -1,
        noise: Double = 0,
        appliedBase: Double? = nil
    ) -> [HorizonLockSyncEstimator.Observation] {
        var generator = SystemRandomNumberGenerator()
        let count = Int(seconds * frameRate)
        return (0..<count).map { index in
            let start = 100 + Double(index) / frameRate
            let end = start + 1 / frameRate
            let truth = { (time: Double) in self.phoneRoll(time + trueBase + exposure / 2) }
            let jitter = noise == 0 ? 0 : Double.random(in: -noise...noise, using: &generator)
            let applied = appliedBase.map { base in
                (self.phoneRoll(start + base + exposure / 2), self.phoneRoll(end + base + exposure / 2))
            }
            return .init(
                startHostTime: start, endHostTime: end,
                startExposureSeconds: exposure, endExposureSeconds: exposure,
                imageTurnRadians: gain * (truth(end) - truth(start)) + jitter,
                appliedStartRoll: applied?.0, appliedEndRoll: applied?.1
            )
        }
    }

    func testRecoversTheDelayAt30FPS() throws {
        var estimator = HorizonLockSyncEstimator()
        observations(trueBase: 0.023, frameRate: 30, exposure: 1.0 / 60).forEach { estimator.add($0) }
        let estimate = try XCTUnwrap(estimator.estimate(roll: phoneRoll))
        XCTAssertEqual(estimate.baseOffsetSeconds, 0.023, accuracy: 0.0005)
        XCTAssertEqual(estimate.gain, -1, accuracy: 0.01)
        XCTAssertTrue(estimate.isConfident)
        XCTAssertLessThan(estimate.residualAtBestRMSRadians, estimate.residualAtPresentationRMSRadians / 10)
    }

    func testRecoversANegativeDelayAt120FPSWithNoise() throws {
        var estimator = HorizonLockSyncEstimator()
        // ±0.1° measurement noise per pair.
        observations(trueBase: -0.011, frameRate: 120, exposure: 1.0 / 240, noise: 0.1 * .pi / 180)
            .forEach { estimator.add($0) }
        let estimate = try XCTUnwrap(estimator.estimate(roll: phoneRoll))
        XCTAssertEqual(estimate.baseOffsetSeconds, -0.011, accuracy: 0.002)
        XCTAssertTrue(estimate.isConfident)
    }

    func testAppliedResidualShowsHowFarThePipelineWasOff() throws {
        var estimator = HorizonLockSyncEstimator()
        observations(trueBase: 0.020, frameRate: 30, exposure: 0.01, appliedBase: 0)
            .forEach { estimator.add($0) }
        let late = try XCTUnwrap(estimator.estimate(roll: phoneRoll)?.residualAppliedRMSRadians)
        var synced = HorizonLockSyncEstimator()
        observations(trueBase: 0.020, frameRate: 30, exposure: 0.01, appliedBase: 0.020)
            .forEach { synced.add($0) }
        let onTime = try XCTUnwrap(synced.estimate(roll: phoneRoll)?.residualAppliedRMSRadians)
        XCTAssertLessThan(onTime, 1e-6)
        XCTAssertGreaterThan(late, 0.3 * .pi / 180)
    }

    func testAStillPhoneIsNotConfident() {
        var estimator = HorizonLockSyncEstimator()
        for index in 0..<60 {
            let start = 10 + Double(index) / 30
            estimator.add(.init(startHostTime: start, endHostTime: start + 1.0 / 30,
                                startExposureSeconds: 0.01, endExposureSeconds: 0.01,
                                imageTurnRadians: 0.0001 * sin(Double(index))))
        }
        let estimate = estimator.estimate { 0.00001 * sin($0 * 40) }
        XCTAssertFalse(estimate?.isConfident ?? false)
    }

    func testTooFewPairsGiveNoEstimate() {
        var estimator = HorizonLockSyncEstimator()
        observations(trueBase: 0.01, frameRate: 30, exposure: 0.01, seconds: 0.5).forEach { estimator.add($0) }
        XCTAssertNil(estimator.estimate(roll: phoneRoll))
    }

    func testWindowDropsOldPairs() {
        var estimator = HorizonLockSyncEstimator()
        observations(trueBase: 0, frameRate: 30, exposure: 0.01, seconds: 6).forEach { estimator.add($0) }
        XCTAssertLessThanOrEqual(estimator.count, Int(HorizonLockSyncEstimator.windowSeconds * 30) + 1)
    }

    func testMeasuredBaseReplacesTheReadoutEstimate() {
        XCTAssertEqual(
            HorizonLockCaptureTiming.centerCaptureOffsetSeconds(
                exposureSeconds: 0.01, frameIntervalSeconds: 1.0 / 30, measuredBaseOffsetSeconds: 0.031),
            0.036, accuracy: 1e-9)
        // Out of the search range: ignored.
        XCTAssertEqual(
            HorizonLockCaptureTiming.centerCaptureOffsetSeconds(
                exposureSeconds: 0.01, frameIntervalSeconds: 1.0 / 30, measuredBaseOffsetSeconds: 0.5),
            HorizonLockCaptureTiming.estimatedBaseOffsetSeconds(frameIntervalSeconds: 1.0 / 30) + 0.005,
            accuracy: 1e-9)
    }
}
