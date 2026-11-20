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
                now: now,
                critical: true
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
            now: 8,
            critical: true
        ))
        XCTAssertEqual(controller.observe(
            requiredBitsPerSecond: 10_000_000,
            safeVideoBitsPerSecond: 20_000_000,
            backPressureRate: 0,
            now: 10,
            critical: true
        )?.to, .resolutionFPSReduce)
        XCTAssertEqual(controller.state, .resolutionFPSReduce)
    }

    func testNoncriticalStorageBudgetAndBackpressureNeverDegradeCaptureProfile() {
        var controller = DualCaptureStoragePressureController()

        XCTAssertEqual(controller.observe(
            requiredBitsPerSecond: 80_000_000,
            safeVideoBitsPerSecond: 20_000_000,
            backPressureRate: 0,
            now: 0
        )?.to, .bandwidthWarning)
        XCTAssertEqual(controller.adaptationAction, .observe)

        for now in [2.0, 4.0, 6.0, 8.0] {
            XCTAssertNil(controller.observe(
                requiredBitsPerSecond: 80_000_000,
                safeVideoBitsPerSecond: 20_000_000,
                backPressureRate: 0.10,
                now: now
            ))
            XCTAssertEqual(controller.state, .bandwidthWarning)
            XCTAssertEqual(controller.adaptationAction, .observe)
        }
    }

    func testNoncriticalUnknownThroughputWarnsWithoutReducingQuality() {
        var controller = DualCaptureStoragePressureController()

        XCTAssertEqual(controller.observe(
            requiredBitsPerSecond: 80_000_000,
            safeVideoBitsPerSecond: nil,
            backPressureRate: 0,
            now: 0
        )?.to, .bandwidthWarning)
        XCTAssertEqual(controller.adaptationAction, .observe)
        XCTAssertNil(controller.observe(
            requiredBitsPerSecond: 80_000_000,
            safeVideoBitsPerSecond: nil,
            backPressureRate: 0,
            now: 100
        ))
        XCTAssertEqual(controller.state, .bandwidthWarning)
    }

    func testLeavingCriticalImmediatelyRestoresWarningOrNormalState() {
        var controller = DualCaptureStoragePressureController()

        XCTAssertEqual(controller.observe(
            requiredBitsPerSecond: 80_000_000,
            safeVideoBitsPerSecond: 20_000_000,
            backPressureRate: 0,
            now: 0,
            critical: true
        )?.to, .bandwidthWarning)
        XCTAssertEqual(controller.observe(
            requiredBitsPerSecond: 80_000_000,
            safeVideoBitsPerSecond: 20_000_000,
            backPressureRate: 0,
            now: 2,
            critical: true
        )?.to, .bitrateReduce)
        XCTAssertEqual(controller.adaptationAction, .lowerBitrateAtNextSegment)

        XCTAssertEqual(controller.observe(
            requiredBitsPerSecond: 80_000_000,
            safeVideoBitsPerSecond: 20_000_000,
            backPressureRate: 0.10,
            now: 2.1
        )?.to, .bandwidthWarning)
        XCTAssertEqual(controller.adaptationAction, .observe)

        XCTAssertEqual(controller.observe(
            requiredBitsPerSecond: 10_000_000,
            safeVideoBitsPerSecond: 20_000_000,
            backPressureRate: 0,
            now: 2.2
        )?.to, .normal)
        XCTAssertEqual(controller.adaptationAction, .keepProfile)
    }

    /// C6: quality-reducing states never rotate to a smaller segment profile (no re-encode merge).
    func testQualityReducingStatesDoNotReplaceSegments() {
        XCTAssertTrue(DualCaptureStoragePressureState.normal.replacesSegmentProfile)
        XCTAssertTrue(DualCaptureStoragePressureState.bandwidthWarning.replacesSegmentProfile)
        XCTAssertFalse(DualCaptureStoragePressureState.bitrateReduce.replacesSegmentProfile)
        XCTAssertFalse(DualCaptureStoragePressureState.resolutionFPSReduce.replacesSegmentProfile)
        XCTAssertFalse(DualCaptureStoragePressureState.emergencyDrop.replacesSegmentProfile)
    }
}
