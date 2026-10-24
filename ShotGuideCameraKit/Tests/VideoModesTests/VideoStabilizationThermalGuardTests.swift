import XCTest
@testable import VideoModes

/// ACTMODE1024: the thermal guard must not flap the recording graph. One hot
/// `ProcessInfo.thermalState` sample is not a reason to drop the Action rung.
final class VideoStabilizationThermalGuardTests: XCTestCase {
    func testACTMODE1024DegradesOnlyAfterThreeConsecutiveHotSamples() {
        var guardState = VideoStabilizationThermalGuard()
        XCTAssertEqual(guardState.band, .nominal)
        XCTAssertFalse(guardState.observe(.hot, at: 0))
        XCTAssertFalse(guardState.observe(.hot, at: 1))
        XCTAssertEqual(guardState.band, .nominal)
        XCTAssertTrue(guardState.observe(.hot, at: 2))
        XCTAssertEqual(guardState.band, .hot)
        // Already hot: further samples report no change.
        XCTAssertFalse(guardState.observe(.hot, at: 3))
    }

    func testACTMODE1024RestoresOnlyAfterTenNominalSeconds() {
        var guardState = VideoStabilizationThermalGuard()
        for index in 0..<VideoStabilizationThermalGuard.hotSamplesToDegrade {
            guardState.observe(.hot, at: Double(index))
        }
        XCTAssertEqual(guardState.band, .hot)

        // A single hot sample in the middle restarts the restore window.
        XCTAssertFalse(guardState.observe(.nominal, at: 10))
        XCTAssertFalse(guardState.observe(.nominal, at: 15))
        XCTAssertFalse(guardState.observe(.hot, at: 16))
        XCTAssertEqual(guardState.band, .hot)

        XCTAssertFalse(guardState.observe(.nominal, at: 20))
        XCTAssertFalse(guardState.observe(.nominal, at: 25))
        XCTAssertTrue(guardState.observe(.nominal, at: 30))
        XCTAssertEqual(guardState.band, .nominal)
    }

    func testACTMODE1024ResetForgetsHistory() {
        var guardState = VideoStabilizationThermalGuard()
        for index in 0..<VideoStabilizationThermalGuard.hotSamplesToDegrade {
            guardState.observe(.hot, at: Double(index))
        }
        XCTAssertEqual(guardState.band, .hot)

        guardState.reset()
        XCTAssertEqual(guardState.band, .nominal)
        // The hot counter was cleared, so two samples are not enough again.
        XCTAssertFalse(guardState.observe(.hot, at: 100))
        XCTAssertFalse(guardState.observe(.hot, at: 101))
        XCTAssertEqual(guardState.band, .nominal)
    }
}
