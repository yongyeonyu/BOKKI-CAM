import Testing
@testable import TimeLapseCameraMode
@Test func timeLapseCadenceAdaptsToElapsedTime() {
    #expect(TimeLapseCadence(elapsedSeconds: 30).captureInterval == 0.5)
    #expect(TimeLapseCadence(elapsedSeconds: 4_000).captureInterval == 4)
}
