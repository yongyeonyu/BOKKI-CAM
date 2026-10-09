import CameraCore
import XCTest

final class RideRecordingMetricsTests: XCTestCase {
    func testPreRollAndSegmentBeforeRecordTapAreExcluded() throws {
        var metrics = RideRecordingMetrics()
        metrics.consume(segmentDistanceMeters: 500, fromSeconds: 100, toSeconds: 104)
        XCTAssertEqual(metrics.measurement.distanceMeters, 0)
        XCTAssertNil(metrics.measurement.paceSecondsPerKilometer)
        metrics.begin(atSeconds: 105)
        metrics.consume(segmentDistanceMeters: 80, fromSeconds: 104, toSeconds: 112)
        XCTAssertEqual(metrics.measurement.distanceMeters, 70, accuracy: 0.001)
        XCTAssertEqual(metrics.measurement.elapsedSeconds, 7)
        XCTAssertEqual(try XCTUnwrap(metrics.measurement.paceSecondsPerKilometer), 100)
    }

    func testFinishFreezesDistanceAndPaceAndNextRecordingStartsAtZero() throws {
        var metrics = RideRecordingMetrics()
        metrics.begin(atSeconds: 100)
        metrics.consume(segmentDistanceMeters: 50, fromSeconds: 100, toSeconds: 110)
        metrics.finish(atSeconds: 115)
        let finished = metrics.measurement
        metrics.consume(segmentDistanceMeters: 2_000, fromSeconds: 110, toSeconds: 120)
        metrics.observe(atSeconds: 500)
        XCTAssertEqual(metrics.measurement, finished)
        XCTAssertEqual(try XCTUnwrap(finished.paceSecondsPerKilometer), 300)
        metrics.begin(atSeconds: 121)
        XCTAssertEqual(metrics.measurement, .init())
        metrics.consume(segmentDistanceMeters: 40, fromSeconds: 120, toSeconds: 124)
        XCTAssertEqual(metrics.measurement.distanceMeters, 30)
        XCTAssertEqual(metrics.measurement.elapsedSeconds, 3)
    }

    func testMissingGPSAndDuplicateOutOfOrderInvalidSegmentsDoNotInventDistance() {
        var metrics = RideRecordingMetrics()
        metrics.begin(atSeconds: 100)
        metrics.observe(atSeconds: 105)
        XCTAssertNil(metrics.measurement.paceSecondsPerKilometer)
        metrics.consume(segmentDistanceMeters: 10, fromSeconds: 100, toSeconds: 106)
        let accepted = metrics.measurement
        metrics.consume(segmentDistanceMeters: 10, fromSeconds: 100, toSeconds: 106)
        metrics.consume(segmentDistanceMeters: 30, fromSeconds: 100, toSeconds: 104)
        metrics.consume(segmentDistanceMeters: .nan, fromSeconds: 106, toSeconds: 110)
        metrics.consume(segmentDistanceMeters: -10, fromSeconds: 106, toSeconds: 110)
        metrics.consume(segmentDistanceMeters: 10, fromSeconds: .nan, toSeconds: 110)
        XCTAssertEqual(metrics.measurement, accepted)
        metrics.reset()
        XCTAssertEqual(metrics.measurement, .init())
        XCTAssertNil(metrics.measurement.paceSecondsPerKilometer)
    }
}
