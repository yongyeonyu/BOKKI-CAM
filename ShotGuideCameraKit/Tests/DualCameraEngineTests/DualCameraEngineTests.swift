import XCTest
import CameraCore
@testable import DualCameraEngine

final class DualCameraEngineTests: XCTestCase {
    func testDirectionalAudioPairsAndLeavesUnusedPorts() {
        let decision = AudioRoutingPlanner().plan(ports: [
            AudioInputPort(id: "front-mic", label: "Front", position: .front),
            AudioInputPort(id: "back-mic", label: "Back", position: .back),
            AudioInputPort(id: "top-mic", label: "Top")
        ])
        XCTAssertEqual(decision.frontPortID, "front-mic")
        XCTAssertEqual(decision.backPortID, "back-mic")
        XCTAssertEqual(decision.unusedPortIDs, ["top-mic"])
        XCTAssertFalse(decision.usesAggregateInput)
    }

    func testSynchronizerDetectsFirstFrameDrift() {
        let clock = CaptureClock(nanoseconds: 1_000_000_000)
        let manifest = SyncPlanner().manifest(captureID: "1", commonStart: clock, streamStarts: [
            (id: "front", kind: .video, first: clock, samples: 1),
            (id: "back", kind: .video, first: CaptureClock(nanoseconds: 1_000_500_000), samples: 1)
        ])
        XCTAssertTrue(SyncPlanner().firstFrameAligned(manifest))
        XCTAssertEqual(manifest.streams[1].firstPresentationTimestamp.nanoseconds, 1_000_500_000)
    }

    func testAudioFallsBackToAggregateWithoutDirectionalPorts() {
        let decision = AudioRoutingPlanner().plan(ports: [AudioInputPort(id: "aggregate", label: "Device")])
        XCTAssertTrue(decision.usesAggregateInput)
        XCTAssertEqual(decision.reason, "directional_ports_unavailable")
    }

    func testResourceGovernorKeepsMaximumTierWhenResourcesAreNominal() {
        let decision = DualCaptureResourceGovernor().decide(
            snapshot: DualCaptureResourceSnapshot(activeProcessorCount: 8)
        )

        XCTAssertEqual(decision.tier, .maximum)
        XCTAssertEqual(decision.maxConcurrentWorkers, 7)
        XCTAssertTrue(decision.usesHighCostPreview)
        XCTAssertTrue(decision.usesMachineLearning)
        XCTAssertFalse(decision.shouldReduceFrameRate)
        XCTAssertFalse(decision.shouldReduceResolution)
        XCTAssertFalse(decision.shouldSafelyFinishRecording)
        XCTAssertTrue(decision.reasons.isEmpty)
    }

    func testResourceGovernorAppliesThermalAndPowerCaps() {
        let fair = DualCaptureResourceGovernor().decide(
            snapshot: DualCaptureResourceSnapshot(
                activeProcessorCount: 8,
                thermalState: .fair,
                lowPowerMode: true
            )
        )
        XCTAssertEqual(fair.tier, .enhanced)
        XCTAssertTrue(fair.reasons.contains("thermal_fair"))
        XCTAssertTrue(fair.reasons.contains("low_power_mode"))

        let serious = DualCaptureResourceGovernor().decide(
            snapshot: DualCaptureResourceSnapshot(
                activeProcessorCount: 8,
                thermalState: .serious
            )
        )
        XCTAssertEqual(serious.tier, .balanced)
        XCTAssertFalse(serious.usesHighCostPreview)
        XCTAssertFalse(serious.usesMachineLearning)
        XCTAssertTrue(serious.shouldReduceFrameRate)
        XCTAssertFalse(serious.shouldReduceResolution)

        let critical = DualCaptureResourceGovernor().decide(
            snapshot: DualCaptureResourceSnapshot(
                activeProcessorCount: 8,
                thermalState: .critical
            )
        )
        XCTAssertEqual(critical.tier, .survival)
        XCTAssertEqual(critical.maxConcurrentWorkers, 1)
        XCTAssertTrue(critical.shouldReduceFrameRate)
        XCTAssertTrue(critical.shouldReduceResolution)
        XCTAssertTrue(critical.shouldSafelyFinishRecording)
    }

    func testResourceGovernorCapsCostAndPressureAtTheirThresholds() {
        let enhanced = DualCaptureResourceGovernor().decide(
            snapshot: DualCaptureResourceSnapshot(hardwareCost: 0.70, systemPressureCost: 0.69)
        )
        XCTAssertEqual(enhanced.tier, .enhanced)

        let balanced = DualCaptureResourceGovernor().decide(
            snapshot: DualCaptureResourceSnapshot(hardwareCost: 0.85)
        )
        XCTAssertEqual(balanced.tier, .balanced)

        let overBudget = DualCaptureResourceGovernor().decide(
            snapshot: DualCaptureResourceSnapshot(systemPressureCost: 1.01)
        )
        XCTAssertEqual(overBudget.tier, .survival)
        XCTAssertTrue(overBudget.reasons.contains("system_pressure_over_budget"))
    }

    func testResourceGovernorRespondsToDroppedFramesAndEncoderBackPressure() {
        let elevated = DualCaptureResourceGovernor().decide(
            snapshot: DualCaptureResourceSnapshot(droppedFrameRate: 0.08)
        )
        XCTAssertEqual(elevated.tier, .enhanced)

        let high = DualCaptureResourceGovernor().decide(
            snapshot: DualCaptureResourceSnapshot(encoderBackPressure: 0.12)
        )
        XCTAssertEqual(high.tier, .balanced)

        let critical = DualCaptureResourceGovernor().decide(
            snapshot: DualCaptureResourceSnapshot(droppedFrameRate: 0.20)
        )
        XCTAssertEqual(critical.tier, .survival)
    }

    func testResourceGovernorMemoryWarningForcesSafeSurvivalDecision() {
        let decision = DualCaptureResourceGovernor().decide(
            snapshot: DualCaptureResourceSnapshot(
                activeProcessorCount: 4,
                memoryWarning: true
            )
        )

        XCTAssertEqual(decision.tier, .survival)
        XCTAssertEqual(decision.maxConcurrentWorkers, 1)
        XCTAssertTrue(decision.shouldSafelyFinishRecording)
        XCTAssertTrue(decision.reasons.contains("memory_warning"))
    }

    func testResourceGovernorHonorsRequestedLowerTierAndProcessorBounds() {
        let requested = DualCaptureResourceGovernor().decide(
            requested: .balanced,
            snapshot: DualCaptureResourceSnapshot(activeProcessorCount: 1)
        )
        XCTAssertEqual(requested.tier, .balanced)
        XCTAssertEqual(requested.maxConcurrentWorkers, 1)

        let survival = DualCaptureResourceGovernor().decide(
            requested: .survival,
            snapshot: DualCaptureResourceSnapshot(activeProcessorCount: 8)
        )
        XCTAssertEqual(survival.tier, .survival)
        XCTAssertEqual(survival.maxConcurrentWorkers, 1)
    }

    func testResourceSnapshotAndDecisionRoundTripThroughCodable() throws {
        let snapshot = DualCaptureResourceSnapshot(
            activeProcessorCount: 6,
            thermalState: .serious,
            lowPowerMode: true,
            hardwareCost: 0.7,
            systemPressureCost: 0.4,
            droppedFrameRate: 0.02,
            encoderBackPressure: 0.03,
            memoryWarning: false
        )
        let snapshotCopy = try JSONDecoder().decode(
            DualCaptureResourceSnapshot.self,
            from: JSONEncoder().encode(snapshot)
        )
        XCTAssertEqual(snapshotCopy, snapshot)

        let decision = DualCaptureResourceGovernor().decide(snapshot: snapshot)
        let decisionCopy = try JSONDecoder().decode(
            DualCaptureResourceDecision.self,
            from: JSONEncoder().encode(decision)
        )
        XCTAssertEqual(decisionCopy, decision)
    }
}
