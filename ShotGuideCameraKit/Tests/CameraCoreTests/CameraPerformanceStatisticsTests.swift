import XCTest
@testable import CameraCore

final class CameraPerformanceStatisticsTests: XCTestCase {
    func testLongRecordingIncludesLateStallsBeyondOldSampleLimit() {
        var stats = CameraFrameTimingStatistics(expectedFPS: 30)
        for index in 0..<135_000 { stats.record(presentationSeconds: Double(index) / 30) }
        stats.record(presentationSeconds: Double(134_999) / 30 + 2)
        XCTAssertEqual(stats.deliveredFrames, 135_001)
        XCTAssertEqual(stats.gaps.count, 135_000)
        XCTAssertEqual(stats.gaps.maximumMilliseconds, 2_000, accuracy: 0.001)
        XCTAssertEqual(stats.estimatedMissingFrames, 59)
        XCTAssertEqual(stats.gaps.overflowCount, 1)
        XCTAssertEqual(stats.ptsRegressions, 0)
    }

    func testFractionalFPSAndRegressionAreMeasuredWithoutSortingFrames() {
        var stats = CameraFrameTimingStatistics(expectedFPS: 60_000.0 / 1_001)
        for index in 0..<180_000 { stats.record(presentationSeconds: Double(index) * 1_001 / 60_000) }
        stats.record(presentationSeconds: 1)
        XCTAssertEqual(stats.ptsRegressions, 1)
        XCTAssertEqual(stats.estimatedMissingFrames, 0)
        XCTAssertEqual(stats.gaps.percentile(0.95)!, 1_001.0 / 60, accuracy: 0.001)
    }

    func testInvalidSamplesAndOverflowRemainExplicit() {
        var stats = CameraLatencyDistribution()
        for value in [Double.nan, .infinity, -1] { stats.record(milliseconds: value) }
        XCTAssertNil(stats.percentile(0.95))
        for _ in 0..<94 { stats.record(milliseconds: 1.02) }
        for _ in 0..<6 { stats.record(milliseconds: 2_000) }
        XCTAssertEqual(stats.percentile(0.5), 1.125)
        XCTAssertEqual(stats.percentile(0.95), 2_000)
        XCTAssertEqual(stats.overflowCount, 6)
        XCTAssertNil(stats.percentile(.nan))
        XCTAssertNil(stats.percentile(0))
    }

    func testCopiesOwnTheirCountersAndResetStartsFresh() {
        var first = CameraFrameTimingStatistics(expectedFPS: 30)
        first.record(presentationSeconds: 0)
        var second = first
        second.record(presentationSeconds: 1)
        XCTAssertEqual(first.deliveredFrames, 1)
        XCTAssertEqual(second.estimatedMissingFrames, 29)
        first = .init(expectedFPS: .nan)
        XCTAssertEqual(first.deliveredFrames, 0)
        XCTAssertNil(first.expectedFPS)
    }
}
