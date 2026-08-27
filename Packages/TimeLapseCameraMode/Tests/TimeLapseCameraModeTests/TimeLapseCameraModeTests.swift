import Testing
@testable import TimeLapseCameraMode

@Test func timeLapseCadenceAdaptsToElapsedTime() {
    #expect(TimeLapseCadence(elapsedSeconds: 30).captureInterval == 0.5)
    #expect(TimeLapseCadence(elapsedSeconds: 4_000).captureInterval == 4)
}

@Test func timeLapseCadenceUsesStableIntervalBoundaries() {
    #expect(TimeLapseCadence(elapsedSeconds: 0).captureInterval == 0.5)
    #expect(TimeLapseCadence(elapsedSeconds: 599.999).captureInterval == 0.5)
    #expect(TimeLapseCadence(elapsedSeconds: 600).captureInterval == 1)
    #expect(TimeLapseCadence(elapsedSeconds: 1_199.999).captureInterval == 1)
    #expect(TimeLapseCadence(elapsedSeconds: 1_200).captureInterval == 2)
    #expect(TimeLapseCadence(elapsedSeconds: 3_599.999).captureInterval == 2)
    #expect(TimeLapseCadence(elapsedSeconds: 3_600).captureInterval == 4)
}

@Test func timeLapseCadenceClampsPlaybackFrameRate() {
    #expect(TimeLapseCadence(elapsedSeconds: 0, playbackFrameRate: 0).playbackFrameRate == 1)
    #expect(TimeLapseCadence(elapsedSeconds: 0, playbackFrameRate: 24).playbackFrameRate == 24)
}

@Test func timeLapseFrameAcceptanceIsPureAndDeterministic() {
    let policy = TimeLapseFrameAcceptancePolicy(cadence: TimeLapseCadence(elapsedSeconds: 0))
    let last = TimeLapseFrameTimestamp(seconds: 10)

    #expect(policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: 10)) == .accepted)
    #expect(policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: 10), lastAcceptedFrame: last) == .rejectedBeforeInterval)
    #expect(policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: 10.499), lastAcceptedFrame: last) == .rejectedBeforeInterval)
    #expect(policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: 10.5), lastAcceptedFrame: last) == .accepted)
    #expect(policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: 9), lastAcceptedFrame: last) == .rejectedBeforePreviousFrame)
}

@Test func timeLapseFrameAcceptanceRejectsInvalidTimestamps() {
    let policy = TimeLapseFrameAcceptancePolicy(cadence: TimeLapseCadence(elapsedSeconds: 0))

    #expect(policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: -1)) == .rejectedInvalidTimestamp)
    #expect(policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: .infinity)) == .rejectedInvalidTimestamp)
    #expect(policy.evaluate(frame: TimeLapseFrameTimestamp(seconds: .nan)) == .rejectedInvalidTimestamp)
    #expect(policy.evaluate(
        frame: TimeLapseFrameTimestamp(seconds: 2),
        lastAcceptedFrame: TimeLapseFrameTimestamp(seconds: .infinity)
    ) == .rejectedInvalidTimestamp)
}
