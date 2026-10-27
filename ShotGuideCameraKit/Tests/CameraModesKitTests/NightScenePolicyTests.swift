import XCTest
@testable import CameraModesKit

final class NightScenePolicyTests: XCTestCase {
    func testSceneEV100FollowsTheAPEXRelation() throws {
        // f/1.8, 1/30 s, ISO 100 → log2(3.24 × 30) ≈ 6.6 (an ordinary indoor room).
        let indoor = try XCTUnwrap(NightScenePolicy.sceneEV100(measurement(iso: 100, seconds: 1.0 / 30)))
        XCTAssertEqual(indoor, log2(1.8 * 1.8 * 30), accuracy: 0.0001)
        // Each doubling of ISO at the same shutter is one stop darker.
        let darker = try XCTUnwrap(NightScenePolicy.sceneEV100(measurement(iso: 200, seconds: 1.0 / 30)))
        XCTAssertEqual(indoor - darker, 1, accuracy: 0.0001)
    }

    func testAppliedBiasIsAddedBackSoTheNightLiftDoesNotReadAsDarker() throws {
        let plain = try XCTUnwrap(NightScenePolicy.sceneEV100(measurement(iso: 1_600, seconds: 1.0 / 30)))
        // The camera exposed 0.3 EV more because of the bias; the scene did not get darker.
        let lifted = try XCTUnwrap(NightScenePolicy.sceneEV100(
            measurement(iso: 1_600 * pow(2, 0.3), seconds: 1.0 / 30, bias: 0.3)
        ))
        XCTAssertEqual(plain, lifted, accuracy: 0.0001)
    }

    func testInvalidMeasurementsAreIgnored() {
        XCTAssertNil(NightScenePolicy.sceneEV100(measurement(iso: 0, seconds: 1.0 / 30)))
        XCTAssertNil(NightScenePolicy.sceneEV100(measurement(iso: 100, seconds: 0)))
        let state = NightScenePolicy.State(isNight: false, pendingSamples: 2)
        XCTAssertEqual(NightScenePolicy.update(state, ev100: nil), state)
    }

    func testLuxConversionUsesTheIncidentCalibration() {
        XCTAssertEqual(NightScenePolicy.approximateLux(ev100: 0), 2.5, accuracy: 0.0001)
        XCTAssertEqual(NightScenePolicy.approximateLux(ev100: 2), 10, accuracy: 0.0001)
    }

    func testEntersNightOnlyAfterConsecutiveDarkSamples() {
        var state = NightScenePolicy.State()
        state = NightScenePolicy.update(state, ev100: 1.5)
        state = NightScenePolicy.update(state, ev100: 1.5)
        XCTAssertFalse(state.isNight)
        state = NightScenePolicy.update(state, ev100: 1.5)
        XCTAssertTrue(state.isNight)
    }

    func testABrightSampleResetsThePendingCount() {
        var state = NightScenePolicy.State()
        state = NightScenePolicy.update(state, ev100: 1)
        state = NightScenePolicy.update(state, ev100: 1)
        state = NightScenePolicy.update(state, ev100: 5)
        state = NightScenePolicy.update(state, ev100: 1)
        XCTAssertFalse(state.isNight)
        XCTAssertEqual(state.pendingSamples, 1)
    }

    func testTheGapBetweenThresholdsHoldsTheCurrentMode() {
        var night = NightScenePolicy.State(isNight: true)
        for _ in 0..<10 { night = NightScenePolicy.update(night, ev100: 2.5) }
        XCTAssertTrue(night.isNight, "between enter and exit stays night")
        var day = NightScenePolicy.State()
        for _ in 0..<10 { day = NightScenePolicy.update(day, ev100: 2.5) }
        XCTAssertFalse(day.isNight, "between enter and exit stays day")
        for _ in 0..<3 { night = NightScenePolicy.update(night, ev100: 3) }
        XCTAssertFalse(night.isNight)
    }

    func testNightBiasAddsToTheUserBiasAndClamps() {
        XCTAssertEqual(NightScenePolicy.exposureBias(userBias: 0, isNight: true, minimum: -8, maximum: 8), 0.3, accuracy: 0.0001)
        XCTAssertEqual(NightScenePolicy.exposureBias(userBias: -1, isNight: true, minimum: -8, maximum: 8), -0.7, accuracy: 0.0001)
        XCTAssertEqual(NightScenePolicy.exposureBias(userBias: 0.5, isNight: false, minimum: -8, maximum: 8), 0.5, accuracy: 0.0001)
        XCTAssertEqual(NightScenePolicy.exposureBias(userBias: 7.9, isNight: true, minimum: -8, maximum: 8), 8, accuracy: 0.0001)
    }

    func testNightExposureCeilingNeverExceedsTheFrameIntervalOrShortensTheBaseline() {
        // 30 fps: the ceiling may use the whole 1/30 s interval.
        XCTAssertEqual(try XCTUnwrap(NightScenePolicy.maximumExposureDuration(
            isNight: true, frameDurationSeconds: 1.0 / 30, baselineSeconds: 1.0 / 60,
            formatMinimumSeconds: 0.00001, formatMaximumSeconds: 0.5
        )), 1.0 / 30, accuracy: 0.000001)
        // Already at the interval: nothing to change.
        XCTAssertNil(NightScenePolicy.maximumExposureDuration(
            isNight: true, frameDurationSeconds: 1.0 / 30, baselineSeconds: 1.0 / 30,
            formatMinimumSeconds: 0.00001, formatMaximumSeconds: 0.5
        ))
        // Format cannot go that long: capped at the format maximum.
        XCTAssertEqual(try XCTUnwrap(NightScenePolicy.maximumExposureDuration(
            isNight: true, frameDurationSeconds: 1.0 / 30, baselineSeconds: 1.0 / 120,
            formatMinimumSeconds: 0.00001, formatMaximumSeconds: 1.0 / 60
        )), 1.0 / 60, accuracy: 0.000001)
        XCTAssertNil(NightScenePolicy.maximumExposureDuration(
            isNight: false, frameDurationSeconds: 1.0 / 30, baselineSeconds: 1.0 / 60,
            formatMinimumSeconds: 0.00001, formatMaximumSeconds: 0.5
        ))
    }

    private func measurement(iso: Double, seconds: Double, bias: Double = 0) -> NightSceneMeasurement {
        NightSceneMeasurement(iso: iso, exposureDurationSeconds: seconds, lensAperture: 1.8, appliedExposureBias: bias)
    }
}
