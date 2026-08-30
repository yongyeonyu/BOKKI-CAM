import XCTest
@testable import CameraModesKit

final class TimeLapsePolicyTests: XCTestCase {
    func testCadenceUsesSelectedFixedIntervals() {
        for interval in [0.5, 1, 2, 5, 10] {
            XCTAssertEqual(TimeLapseCadence(captureInterval: interval).captureInterval, interval)
        }
        XCTAssertEqual(TimeLapseCadence(captureInterval: 4).captureInterval, 0.5)
    }

    func testCadenceClampsPlaybackFrameRate() {
        XCTAssertEqual(TimeLapseCadence(captureInterval: 0.5, playbackFrameRate: 0).playbackFrameRate, 1)
        XCTAssertEqual(TimeLapseCadence(captureInterval: 0.5, playbackFrameRate: 24).playbackFrameRate, 24)
    }

    func testFrameAcceptanceIsPureAndDeterministic() {
        let policy = TimeLapseFrameAcceptancePolicy(
            cadence: TimeLapseCadence(captureInterval: 0.5)
        )
        let last = TimeLapseFrameTimestamp(seconds: 10)

        XCTAssertEqual(policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: 10)), .accepted)
        XCTAssertEqual(
            policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: 10), lastAcceptedFrame: last),
            .rejectedBeforeInterval
        )
        XCTAssertEqual(
            policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: 10.499), lastAcceptedFrame: last),
            .rejectedBeforeInterval
        )
        XCTAssertEqual(
            policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: 10.5), lastAcceptedFrame: last),
            .accepted
        )
        XCTAssertEqual(
            policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: 9), lastAcceptedFrame: last),
            .rejectedBeforePreviousFrame
        )
    }

    func testFrameAcceptanceRejectsInvalidTimestamps() {
        let policy = TimeLapseFrameAcceptancePolicy(
            cadence: TimeLapseCadence(captureInterval: 0.5)
        )

        XCTAssertEqual(
            policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: -1)),
            .rejectedInvalidTimestamp
        )
        XCTAssertEqual(
            policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: .infinity)),
            .rejectedInvalidTimestamp
        )
        XCTAssertEqual(
            policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: .nan)),
            .rejectedInvalidTimestamp
        )
        XCTAssertEqual(
            policy.evaluate(
                frame: TimeLapseFrameTimestamp(seconds: 2),
                lastAcceptedFrame: TimeLapseFrameTimestamp(seconds: .infinity)
            ),
            .rejectedInvalidTimestamp
        )
    }
}
