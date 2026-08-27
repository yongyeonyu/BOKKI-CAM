import Testing
@testable import TimeLapseCameraMode

@Test func timeLapseCadenceUsesSelectedFixedIntervals() {
    for interval in [0.5, 1, 2, 5, 10] {
        #expect(TimeLapseCadence(captureInterval: interval).captureInterval == interval)
    }
    #expect(TimeLapseCadence(captureInterval: 4).captureInterval == 0.5)
}

@Test func timeLapseCadenceClampsPlaybackFrameRate() {
    #expect(TimeLapseCadence(captureInterval: 0.5, playbackFrameRate: 0).playbackFrameRate == 1)
    #expect(TimeLapseCadence(captureInterval: 0.5, playbackFrameRate: 24).playbackFrameRate == 24)
}

@Test func timeLapseFrameAcceptanceIsPureAndDeterministic() {
    let policy = TimeLapseFrameAcceptancePolicy(cadence: TimeLapseCadence(captureInterval: 0.5))
    let last = TimeLapseFrameTimestamp(seconds: 10)

    #expect(policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: 10)) == .accepted)
    #expect(policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: 10), lastAcceptedFrame: last) == .rejectedBeforeInterval)
    #expect(policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: 10.499), lastAcceptedFrame: last) == .rejectedBeforeInterval)
    #expect(policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: 10.5), lastAcceptedFrame: last) == .accepted)
    #expect(policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: 9), lastAcceptedFrame: last) == .rejectedBeforePreviousFrame)
}

@Test func timeLapseFrameAcceptanceRejectsInvalidTimestamps() {
    let policy = TimeLapseFrameAcceptancePolicy(cadence: TimeLapseCadence(captureInterval: 0.5))

    #expect(policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: -1)) == .rejectedInvalidTimestamp)
    #expect(policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: .infinity)) == .rejectedInvalidTimestamp)
    #expect(policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: .nan)) == .rejectedInvalidTimestamp)
    #expect(policy.evaluate(
        frame: TimeLapseFrameTimestamp(seconds: 2),
        lastAcceptedFrame: TimeLapseFrameTimestamp(seconds: .infinity)
    ) == .rejectedInvalidTimestamp)
}
