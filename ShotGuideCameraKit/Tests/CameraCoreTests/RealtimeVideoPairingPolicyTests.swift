import XCTest
@testable import CameraCore

// FINREV1003: timing cases that decide whether a live derivative is safe to append.
final class RealtimeVideoPairingPolicyTests: XCTestCase {
    func testRTPIPH1006DrainedStreamUsesLastPastFrameWithinCadence() {
        let samples = [0.98]
        XCTAssertEqual(RealtimeVideoPairingPolicy.select(mainSeconds: 1, mainFrameRate: 30,
            subFrameRate: 30, subSampleCount: 1, requiresLookahead: false,
            timestamp: { samples[$0] }), .pair(subIndex: 0, skewSeconds: 1 - 0.98))
        XCTAssertEqual(RealtimeVideoPairingPolicy.select(mainSeconds: 1.1, mainFrameRate: 30,
            subFrameRate: 30, subSampleCount: 1, requiresLookahead: false,
            timestamp: { samples[$0] }), .failure(.staleSubframe))
        XCTAssertEqual(RealtimeVideoPairingPolicy.select(mainSeconds: 0.9, mainFrameRate: 30,
            subFrameRate: 30, subSampleCount: 1, requiresLookahead: false,
            timestamp: { samples[$0] }), .failure(.futureSubframe))
    }
    private func select(_ sub: [Double], main: Double = 1,
                        mainRate: Double = 30, subRate: Double = 30) -> RealtimeVideoPairingPolicy.Decision {
        RealtimeVideoPairingPolicy.select(mainSeconds: main, mainFrameRate: mainRate,
                                         subFrameRate: subRate, subSampleCount: sub.count,
                                         timestamp: { sub[$0] })
    }

    func testEmptySubStreamWaitsWithoutTakingAMainFrame() {
        XCTAssertEqual(select([]), .waitForSubframe)
    }

    func testSameTimestampIsReadyWithoutLookahead() {
        XCTAssertEqual(select([1]), .pair(subIndex: 0, skewSeconds: 0))
    }

    func testLookaheadSelectsNewestPastFrameInsteadOfFutureFrame() {
        guard case .pair(let index, let skew) = select([0.96, 0.98, 1.01]) else {
            return XCTFail("The newest frame at or before the main clock must be chosen")
        }
        XCTAssertEqual(index, 1)
        XCTAssertEqual(skew, 0.02, accuracy: 0.000_001)
    }

    func testRecentPastFrameWaitsForLookahead() {
        XCTAssertEqual(select([0.98]), .waitForSubframe)
    }

    func testTooOldFrameFailsWithOrWithoutLookahead() {
        XCTAssertEqual(select([0.9]), .failure(.staleSubframe))
        XCTAssertEqual(select([0.9, 1.01]), .failure(.staleSubframe))
    }

    func testMULTILUT1103SensorDriftAndOneDroppedSubFrameKeepPairing() {
        guard case .pair(let index, _) = select([1 - 0.0334, 1.0001]) else {
            return XCTFail("A sub frame just over one period old is ordinary clock drift")
        }
        XCTAssertEqual(index, 0)
        guard case .pair = select([1 - 0.0667, 1.0001]) else {
            return XCTFail("One dropped sub frame repeats the frame before it")
        }
    }

    func testFutureOnlyStreamCannotBePairedToEarlierMainFrame() {
        XCTAssertEqual(select([1.01, 1.02]), .failure(.futureSubframe))
    }

    func testDifferentCadencesUseTheSlowerCameraTolerance() {
        guard case .pair(_, let skew) = select([0.95, 1.01], mainRate: 60, subRate: 15) else {
            return XCTFail("A 15fps sub-camera permits one sub-frame of skew")
        }
        XCTAssertEqual(skew, 0.05, accuracy: 0.000_001)
        XCTAssertEqual(select([0.95, 1.01], mainRate: 60, subRate: 60), .failure(.staleSubframe))
    }

    func testInvalidClockOrCadenceCannotReachTheWriter() {
        XCTAssertEqual(select([1], main: .nan), .failure(.invalidClock))
        XCTAssertEqual(select([1], mainRate: 0), .failure(.invalidClock))
        XCTAssertEqual(select([1], subRate: .infinity), .failure(.invalidClock))
        XCTAssertEqual(select([1, .infinity]), .failure(.invalidClock))
    }
}
