import Foundation
import XCTest
@testable import MultiCameraRecordingPolicy

final class DualCaptureStoragePolicyTests: XCTestCase {
    func testStorageBudgetUsesSeventyPercentWriteSafetyMargin() {
        let budget = DualCaptureStorageBudget(
            measuredWriteBytesPerSecond: 10_000_000,
            reservedNonVideoBitsPerSecond: 1_000_000
        )

        XCTAssertEqual(budget.safeWriteBitsPerSecond, 56_000_000)
        XCTAssertEqual(budget.maximumVideoBitsPerSecond, 55_000_000)
        XCTAssertEqual(budget.requiredBitsPerSecond(videoBitsPerSecond: 54_000_000), 55_000_000)
        XCTAssertEqual(budget.state(for: 55_000_000), "within")
        XCTAssertEqual(budget.state(for: 55_000_001), "over")
    }

    func testStorageBudgetDoesNotPretendUnknownThroughputIsSafe() {
        let budget = DualCaptureStorageBudget(
            measuredWriteBytesPerSecond: nil,
            reservedNonVideoBitsPerSecond: 1_000_000
        )

        XCTAssertNil(budget.safeWriteBitsPerSecond)
        XCTAssertNil(budget.maximumVideoBitsPerSecond)
        XCTAssertEqual(budget.state(for: 30_000_000), "unknown")
    }

    func testStoragePressureEscalatesAndRecoversWithHysteresis() {
        var controller = DualCaptureStoragePressureController()
        let pressure = { (now: TimeInterval) in
            controller.observe(
                requiredBitsPerSecond: 80_000_000,
                safeVideoBitsPerSecond: 20_000_000,
                backPressureRate: 0,
                now: now
            )
        }

        XCTAssertEqual(pressure(0)?.to, .bandwidthWarning)
        XCTAssertEqual(pressure(2)?.to, .bitrateReduce)
        XCTAssertEqual(pressure(4)?.to, .resolutionFPSReduce)
        XCTAssertEqual(pressure(6)?.to, .emergencyDrop)
        XCTAssertEqual(controller.adaptationAction, .dropVideoFrames)

        XCTAssertNil(controller.observe(
            requiredBitsPerSecond: 10_000_000,
            safeVideoBitsPerSecond: 20_000_000,
            backPressureRate: 0,
            now: 8
        ))
        XCTAssertEqual(controller.observe(
            requiredBitsPerSecond: 10_000_000,
            safeVideoBitsPerSecond: 20_000_000,
            backPressureRate: 0,
            now: 10
        )?.to, .resolutionFPSReduce)
        XCTAssertEqual(controller.state, .resolutionFPSReduce)
    }
}
