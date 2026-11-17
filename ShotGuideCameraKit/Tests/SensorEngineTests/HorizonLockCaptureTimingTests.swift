import XCTest
@testable import SensorEngine

/// HZSYNC1117: the roll is read where the middle of the picture was exposed, and continued past the newest
/// motion sample by its slope.
final class HorizonLockCaptureTimingTests: XCTestCase {
    func testOffsetIsHalfExposurePlusHalfReadout() {
        // 30 fps, 1/60 s exposure: readout estimate min(12 ms, 16.7 ms) = 12 ms.
        let offset = HorizonLockCaptureTiming.centerCaptureOffsetSeconds(
            exposureSeconds: 1.0 / 60, frameIntervalSeconds: 1.0 / 30)
        XCTAssertEqual(offset, 1.0 / 120 + 0.006, accuracy: 1e-9)
    }

    func testHigherFrameRateShortensTheOffset() {
        // 120 fps with a full-interval exposure: readout min(12 ms, 4.2 ms) = 4.2 ms.
        let interval = 1.0 / 120
        let offset = HorizonLockCaptureTiming.centerCaptureOffsetSeconds(
            exposureSeconds: interval, frameIntervalSeconds: interval)
        XCTAssertEqual(offset, interval / 2 + interval * 0.25, accuracy: 1e-9)
        let at30 = HorizonLockCaptureTiming.centerCaptureOffsetSeconds(
            exposureSeconds: 1.0 / 30, frameIntervalSeconds: 1.0 / 30)
        XCTAssertLessThan(offset, at30)
    }

    func testExposureLongerThanTheFrameIsClampedAndMissingExposureCountsAsZero() {
        let interval = 1.0 / 60
        XCTAssertEqual(
            HorizonLockCaptureTiming.centerCaptureOffsetSeconds(exposureSeconds: 1, frameIntervalSeconds: interval),
            interval / 2 + interval * 0.25, accuracy: 1e-9)
        XCTAssertEqual(
            HorizonLockCaptureTiming.centerCaptureOffsetSeconds(exposureSeconds: nil, frameIntervalSeconds: interval),
            interval * 0.25, accuracy: 1e-9)
        XCTAssertEqual(
            HorizonLockCaptureTiming.centerCaptureOffsetSeconds(exposureSeconds: .nan, frameIntervalSeconds: nil),
            HorizonLockCaptureTiming.maximumReadoutSeconds / 2, accuracy: 1e-9)
    }

    func testCapturedRollInterpolatesInsideHistory() throws {
        let timeline = HorizonLockMotionTimeline()
        timeline.append(HorizonLockMotionSample(hostTimestamp: 10.000, rollRadians: 0.0))
        timeline.append(HorizonLockMotionSample(hostTimestamp: 10.010, rollRadians: 0.1))
        let captured = try XCTUnwrap(timeline.capturedRoll(at: 10.005, forwardExtrapolationSeconds: 0.02))
        XCTAssertEqual(captured.roll, 0.05, accuracy: 1e-9)
        XCTAssertEqual(captured.extrapolatedSeconds, 0)
    }

    func testCapturedRollContinuesTheNewestSlopePastTheLastSample() throws {
        let timeline = HorizonLockMotionTimeline()
        // 3.5 rad/s (≈ 200°/s) turn sampled at 120 Hz.
        let rate = 3.5
        for index in 0..<4 {
            let time = 20 + Double(index) / 120
            timeline.append(HorizonLockMotionSample(hostTimestamp: time, rollRadians: rate * (time - 20)))
        }
        let last = 20 + 3.0 / 120
        let captured = try XCTUnwrap(timeline.capturedRoll(at: last + 0.008, forwardExtrapolationSeconds: 0.02))
        XCTAssertEqual(captured.roll, rate * (last + 0.008 - 20), accuracy: 1e-9)
        XCTAssertEqual(captured.extrapolatedSeconds, 0.008, accuracy: 1e-9)
        // Holding the newest value would have been 1.6° behind.
        XCTAssertGreaterThan(captured.roll - rate * (last - 20), 0.027)
    }

    func testCapturedRollRefusesTooFarAheadAndHoldsAcrossAGap() throws {
        let timeline = HorizonLockMotionTimeline()
        timeline.append(HorizonLockMotionSample(hostTimestamp: 30.0, rollRadians: 0.0))
        timeline.append(HorizonLockMotionSample(hostTimestamp: 30.2, rollRadians: 0.5))
        XCTAssertNil(timeline.capturedRoll(at: 30.25, forwardExtrapolationSeconds: 0.02))
        // 200 ms between the two samples is a gap, not a slope: the newest value is held.
        let held = try XCTUnwrap(timeline.capturedRoll(at: 30.21, forwardExtrapolationSeconds: 0.02))
        XCTAssertEqual(held.roll, 0.5, accuracy: 1e-12)
    }

    func testCapturedRollIsNilBeforeHistoryAndWhenEmpty() {
        let timeline = HorizonLockMotionTimeline()
        XCTAssertNil(timeline.capturedRoll(at: 1, forwardExtrapolationSeconds: 0.02))
        timeline.append(HorizonLockMotionSample(hostTimestamp: 5, rollRadians: 0.2))
        XCTAssertNil(timeline.capturedRoll(at: 4, forwardExtrapolationSeconds: 0.02))
        XCTAssertEqual(timeline.capturedRoll(at: 5.01, forwardExtrapolationSeconds: 0.02)?.roll, 0.2)
    }
}
