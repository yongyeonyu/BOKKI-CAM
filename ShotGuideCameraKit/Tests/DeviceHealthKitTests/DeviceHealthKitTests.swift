import XCTest
@testable import DeviceHealthKit

final class DeviceHealthKitTests: XCTestCase {
    func testNominalResourcesKeepMaximumCaptureAndAllocation() {
        let decision = DeviceHealthPolicy().decide(
            snapshot: ResourceSnapshot(activeProcessorCount: 8)
        )

        XCTAssertEqual(decision.tier, .maximum)
        XCTAssertEqual(decision.allocationTier, .maximum)
        XCTAssertEqual(decision.maxConcurrentWorkers, 7)
        XCTAssertTrue(decision.allowedFeatures.contains(.multiCameraCapture))
        XCTAssertTrue(decision.reasons.isEmpty)
    }

    func testThermalThresholdsPreserveCapturePolicy() {
        XCTAssertEqual(
            DeviceHealthPolicy().decide(
                snapshot: ResourceSnapshot(thermalState: .fair)
            ).tier,
            .enhanced
        )
        XCTAssertEqual(
            DeviceHealthPolicy().decide(
                snapshot: ResourceSnapshot(thermalState: .serious)
            ).tier,
            .balanced
        )
        let critical = DeviceHealthPolicy().decide(
            snapshot: ResourceSnapshot(thermalState: .critical)
        )
        XCTAssertEqual(critical.tier, .survival)
        XCTAssertTrue(critical.shouldSafelyFinishRecording)
    }

    func testCostAndBackPressureBoundariesAreDeterministic() {
        XCTAssertEqual(
            DeviceHealthPolicy().decide(
                snapshot: ResourceSnapshot(hardwareCost: 0.70)
            ).tier,
            .enhanced
        )
        XCTAssertEqual(
            DeviceHealthPolicy().decide(
                snapshot: ResourceSnapshot(systemPressureCost: 0.85)
            ).tier,
            .balanced
        )
        let nonFinite = DeviceHealthPolicy().decide(
            snapshot: ResourceSnapshot(encoderBackPressure: .nan)
        )
        XCTAssertEqual(nonFinite.tier, .survival)
    }

    func testMemoryAndStorageRestrictAllocationFeatures() {
        let warning = DeviceHealthPolicy().decide(
            snapshot: ResourceSnapshot(memoryPressure: .warning)
        )
        XCTAssertEqual(warning.allocationTier, .resolutionPriority)
        XCTAssertFalse(warning.allows(.lutProcessing))

        let storage = DeviceHealthPolicy().decide(
            snapshot: ResourceSnapshot(availableStorageBytes: 100_000_000)
        )
        XCTAssertEqual(storage.allocationTier, .survival)
        XCTAssertTrue(storage.allowedFeatures.isEmpty)
    }

    func testDecisionRoundTripsThroughCodable() throws {
        let decision = DeviceHealthPolicy().decide(
            snapshot: ResourceSnapshot(
                activeProcessorCount: 6,
                thermalState: .serious,
                lowPowerMode: true,
                hardwareCost: 0.9,
                memoryPressure: .warning,
                physicalMemoryBytes: 8_000_000_000,
                availableMemoryBytes: 3_000_000_000,
                hardwareEncoderCount: 2,
                preferredBufferedFrames: 8,
                profileReason: "fixture"
            )
        )
        let encoded = try JSONEncoder().encode(decision)
        XCTAssertEqual(try JSONDecoder().decode(ResourceDecision.self, from: encoded), decision)
    }

    func testCameraResourceHealthNominalAndThresholdsPreserveUIResults() {
        let nominal = CameraResourceHealthSnapshot(
            thermalState: "nominal",
            memoryPressure: "normal"
        )
        let maximum = CameraResourceHealthPlan(tier: .maximum)
        let stable = CameraResourceHealth.evaluate(snapshot: nominal, plan: maximum)
        XCTAssertEqual(stable.level, .stable)
        XCTAssertEqual(stable.statusTitle, "Ready")
        XCTAssertEqual(stable.statusSymbolName, "checkmark.circle.fill")
        XCTAssertFalse(stable.shouldPresentWarning)

        let fair = CameraResourceHealth.evaluate(
            snapshot: nominal,
            plan: maximum,
            thermalStateOverride: "fair"
        )
        XCTAssertEqual(fair.level, .attention)
        XCTAssertFalse(fair.shouldPresentWarning)
        XCTAssertEqual(fair.statusSymbolName, "gauge.with.dots.needle.33percent")

        let serious = CameraResourceHealth.evaluate(
            snapshot: nominal,
            plan: maximum,
            thermalStateOverride: "serious"
        )
        XCTAssertEqual(serious.level, .limiting)
        XCTAssertEqual(serious.statusTitle, "Limited")
        XCTAssertEqual(serious.statusSymbolName, "arrow.down.right.circle.fill")

        let critical = CameraResourceHealth.evaluate(
            snapshot: nominal,
            plan: maximum,
            thermalStateOverride: "critical"
        )
        XCTAssertEqual(critical.level, .critical)
        XCTAssertTrue(critical.shouldPresentWarning)
        XCTAssertEqual(critical.statusTitle, "Critical")
        XCTAssertEqual(critical.statusSymbolName, "exclamationmark.triangle.fill")
    }

    func testCameraResourceHealthMemoryAndAllocationPressure() {
        let warningMemory = CameraResourceHealth.evaluate(
            snapshot: CameraResourceHealthSnapshot(
                thermalState: "nominal",
                memoryPressure: "warning"
            ),
            plan: CameraResourceHealthPlan(tier: .maximum)
        )
        XCTAssertEqual(warningMemory.level, .limiting)
        XCTAssertFalse(warningMemory.shouldPresentWarning)

        let criticalMemory = CameraResourceHealth.evaluate(
            snapshot: CameraResourceHealthSnapshot(
                thermalState: "nominal",
                memoryPressure: "critical"
            ),
            plan: CameraResourceHealthPlan(tier: .maximum)
        )
        XCTAssertEqual(criticalMemory.level, .critical)
        XCTAssertTrue(criticalMemory.shouldPresentWarning)

        let unknownThermalCriticalMemory = CameraResourceHealth.evaluate(
            snapshot: CameraResourceHealthSnapshot(
                thermalState: "nominal",
                memoryPressure: "critical"
            ),
            plan: CameraResourceHealthPlan(tier: .maximum),
            thermalStateOverride: "unknown"
        )
        XCTAssertEqual(unknownThermalCriticalMemory.statusTitle, "Critical")
        XCTAssertEqual(
            unknownThermalCriticalMemory.statusSymbolName,
            "exclamationmark.triangle.fill"
        )

        let survivalPlan = CameraResourceHealth.evaluate(
            snapshot: CameraResourceHealthSnapshot(
                thermalState: "nominal",
                memoryPressure: "normal"
            ),
            plan: CameraResourceHealthPlan(tier: .survival)
        )
        XCTAssertEqual(survivalPlan.level, .limiting)
    }

    func testCameraResourceHealthCameraCostDroppedFramesAndWriterBackPressure() {
        let belowLimit = CameraResourceHealth.evaluate(
            snapshot: CameraResourceHealthSnapshot(
                thermalState: "nominal",
                memoryPressure: "normal",
                cameraHardwareCost: 0.85
            ),
            plan: CameraResourceHealthPlan(tier: .maximum)
        )
        XCTAssertEqual(belowLimit.level, .stable)

        let nearLimit = CameraResourceHealth.evaluate(
            snapshot: CameraResourceHealthSnapshot(
                thermalState: "nominal",
                memoryPressure: "normal",
                cameraHardwareCost: 0.90
            ),
            plan: CameraResourceHealthPlan(tier: .maximum)
        )
        XCTAssertEqual(nearLimit.level, .attention)

        let dropped = CameraResourceHealth.evaluate(
            snapshot: CameraResourceHealthSnapshot(
                thermalState: "nominal",
                memoryPressure: "normal",
                droppedFrameCount: 1
            ),
            plan: CameraResourceHealthPlan(tier: .maximum)
        )
        XCTAssertEqual(dropped.level, .highLoad)
        XCTAssertEqual(dropped.droppedFrameCount, 1)

        let backPressure = CameraResourceHealth.evaluate(
            snapshot: CameraResourceHealthSnapshot(
                thermalState: "nominal",
                memoryPressure: "normal",
                writerBackPressureCount: 1
            ),
            plan: CameraResourceHealthPlan(tier: .maximum)
        )
        XCTAssertEqual(backPressure.level, .highLoad)
        XCTAssertEqual(backPressure.writerBackPressureCount, 1)
    }
}
