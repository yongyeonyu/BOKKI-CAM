import XCTest
@testable import CameraContracts

final class MicrophoneRouteRefreshGateTests: XCTestCase {
    private func consume(_ gate: inout MicrophoneRouteRefreshGate, requested: Bool = false,
                         running: Bool = true, interrupted: Bool = false,
                         hasInput: Bool = true, channels: Int = 1, rate: Double = 48_000) -> Bool {
        gate.shouldApplyPreferences(requested: requested, sessionRunning: running,
            sessionInterrupted: interrupted, hasInput: hasInput, inputChannels: channels, sampleRate: rate)
    }

    func testEmptyStartupRouteDefersUntilReady() {
        var gate = MicrophoneRouteRefreshGate()
        XCTAssertFalse(consume(&gate, requested: true, running: false, hasInput: false, channels: 0))
        XCTAssertFalse(consume(&gate, channels: 0))
        XCTAssertTrue(consume(&gate))
        XCTAssertFalse(consume(&gate))
    }

    func testSelfGeneratedNotificationsDoNotRepeatPreferenceWrites() {
        var gate = MicrophoneRouteRefreshGate()
        XCTAssertTrue(consume(&gate, requested: true))
        for _ in 0..<100 { XCTAssertFalse(consume(&gate)) }
    }

    func testInterruptedRoutePreservesLatestPendingRequest() {
        var gate = MicrophoneRouteRefreshGate()
        XCTAssertFalse(consume(&gate, requested: true, interrupted: true))
        XCTAssertFalse(consume(&gate, requested: true, hasInput: false))
        XCTAssertTrue(consume(&gate))
        XCTAssertFalse(consume(&gate))
    }

    func testPhysicalRouteChangeAndExplicitCameraChangeCanReapply() {
        var gate = MicrophoneRouteRefreshGate()
        XCTAssertTrue(consume(&gate, requested: true))
        XCTAssertTrue(consume(&gate, requested: true, rate: 24_000))
        XCTAssertFalse(consume(&gate, rate: 24_000))
        XCTAssertTrue(consume(&gate, requested: true))
    }

    func testInvalidSampleRateDoesNotConsumePendingRequest() {
        var gate = MicrophoneRouteRefreshGate()
        for rate in [Double.nan, .infinity, 0, -1] {
            XCTAssertFalse(consume(&gate, requested: true, rate: rate))
        }
        XCTAssertTrue(consume(&gate))
    }
}
