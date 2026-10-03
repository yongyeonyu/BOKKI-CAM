import XCTest
@testable import CameraOverlayCore

// FINREV1003: portable clock/lifecycle tests; the app retains the real-clock integration test.
@MainActor
final class TeleprompterRecordingCountdownTests: XCTestCase {
    func testThreeFullSecondsBeforeRecordingMayStart() async throws {
        var clock = 20.0
        var values: [Int] = []
        var instants: [Double] = []
        try await TeleprompterRecordingCountdown.run(isCurrent: { true }, present: {
            values.append($0); instants.append(clock)
        }, now: { clock }, sleep: { clock += $0 })
        XCTAssertEqual(values, [3, 2, 1])
        XCTAssertEqual(instants, [20, 21, 22])
        XCTAssertEqual(clock, 23)
    }

    func testSchedulingDelayDoesNotAccumulateBetweenNumbers() async throws {
        var clock = 0.0
        var delays: [Double] = []
        try await TeleprompterRecordingCountdown.run(isCurrent: { true }, present: { _ in }, now: { clock }, sleep: {
            delays.append($0)
            clock += $0 + 0.2
        })
        XCTAssertEqual(delays[0], 1, accuracy: 0.000_001)
        XCTAssertEqual(delays[1], 0.8, accuracy: 0.000_001)
        XCTAssertEqual(delays[2], 0.8, accuracy: 0.000_001)
        XCTAssertEqual(clock, 3.2, accuracy: 0.000_001)
    }

    func testInvalidatedLifecycleCannotContinueOrStartRecording() async {
        var current = true
        var values: [Int] = []
        var reachedRecording = false
        do {
            try await TeleprompterRecordingCountdown.run(isCurrent: { current }, present: { values.append($0) },
                sleep: { _ in current = false })
            reachedRecording = true
            XCTFail("Stale camera generation must throw")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(values, [3])
        XCTAssertFalse(reachedRecording)
    }

    func testCancelledSleepCannotContinueOrStartRecording() async {
        var values: [Int] = []
        var reachedRecording = false
        do {
            try await TeleprompterRecordingCountdown.run(isCurrent: { true }, present: { values.append($0) },
                sleep: { _ in throw CancellationError() })
            reachedRecording = true
            XCTFail("Cancellation must not run the backend")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(values, [3])
        XCTAssertFalse(reachedRecording)
    }

}
