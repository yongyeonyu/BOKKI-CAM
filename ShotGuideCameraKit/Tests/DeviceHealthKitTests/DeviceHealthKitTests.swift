import XCTest
@testable import DeviceHealthKit

final class DeviceHealthKitTests: XCTestCase {
    func testCRITFL1005MemoryCriticalBoundaryAndRecovery() {
        XCTAssertEqual(DeviceHealthPolicy.memoryPressure(availableMemoryBytes: 49, physicalMemoryBytes: 1_000), .critical)
        XCTAssertEqual(DeviceHealthPolicy.memoryPressure(availableMemoryBytes: 50, physicalMemoryBytes: 1_000), .warning)
        XCTAssertEqual(DeviceHealthPolicy.memoryPressure(availableMemoryBytes: 149, physicalMemoryBytes: 1_000), .warning)
        XCTAssertEqual(DeviceHealthPolicy.memoryPressure(availableMemoryBytes: 150, physicalMemoryBytes: 1_000), .normal)
        XCTAssertEqual(DeviceHealthPolicy.memoryPressure(availableMemoryBytes: 0, physicalMemoryBytes: 0), .unknown)
        let recovered = DeviceHealthPolicy().decide(snapshot: ResourceSnapshot(
            thermalState: .serious, memoryPressure: DeviceHealthPolicy.memoryPressure(
                availableMemoryBytes: 50, physicalMemoryBytes: 1_000)))
        XCTAssertEqual(recovered.allowedFeatures, Set(DeviceResourceFeature.allCases))
        XCTAssertFalse(recovered.shouldSafelyFinishRecording)
    }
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

    func testCRITFL1005WarningBandsKeepEveryRequestedFeature() {
        for thermal in [DeviceThermalState.nominal, .fair, .serious] {
            for power in [false, true] {
                for memory in [DeviceMemoryPressureState.normal, .warning] {
                    let decision = DeviceHealthPolicy().decide(snapshot: ResourceSnapshot(
                        activeProcessorCount: 8, thermalState: thermal, lowPowerMode: power,
                        hardwareCost: 0.95, systemPressureCost: 0.95,
                        droppedFrameRate: 0.20, encoderBackPressure: 0.20,
                        memoryWarning: true, memoryPressure: memory,
                        availableStorageBytes: 100_000_000, storageWriteBytesPerSecond: 1))
                    XCTAssertEqual(decision.tier, .maximum)
                    XCTAssertEqual(decision.allocationTier, .maximum)
                    XCTAssertEqual(decision.allowedFeatures, Set(DeviceResourceFeature.allCases))
                    XCTAssertTrue(decision.usesHighCostPreview)
                    XCTAssertTrue(decision.usesMachineLearning)
                    XCTAssertFalse(decision.shouldReduceFrameRate)
                    XCTAssertFalse(decision.shouldReduceResolution)
                    XCTAssertFalse(decision.shouldSafelyFinishRecording)
                    XCTAssertEqual(decision.maxConcurrentWorkers, 1, "Memory warning serializes work without losing it")
                }
            }
        }
    }

    func testCRITFL1005OnlyCriticalThermalOrMemoryProtectsMedia() {
        for snapshot in [ResourceSnapshot(thermalState: .critical), ResourceSnapshot(memoryPressure: .critical)] {
            let decision = DeviceHealthPolicy().decide(snapshot: snapshot)
            XCTAssertEqual(decision.tier, .survival)
            XCTAssertEqual(decision.allocationTier, .survival)
            XCTAssertTrue(decision.allowedFeatures.isEmpty)
            XCTAssertTrue(decision.shouldSafelyFinishRecording)
            XCTAssertEqual(decision.maxConcurrentWorkers, 1)
        }
    }

    func testInvalidTelemetryDoesNotRewriteRequestedCapture() {
        let decision = DeviceHealthPolicy().decide(snapshot: ResourceSnapshot(
            hardwareCost: .nan, systemPressureCost: .infinity, encoderBackPressure: .nan))
        XCTAssertEqual(decision.tier, .maximum)
        XCTAssertFalse(decision.shouldSafelyFinishRecording)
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
        XCTAssertEqual(serious.level, .highLoad)
        XCTAssertEqual(serious.statusTitle, "High load")
        XCTAssertEqual(serious.statusSymbolName, "gauge.with.dots.needle.67percent")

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
        XCTAssertEqual(warningMemory.level, .highLoad)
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

    func testCompositionKeepsGPUUntilThermalCritical() {
        let mib = UInt64(1_024 * 1_024)
        func usesGPU(_ thermal: DeviceThermalState) -> Bool {
            MediaProcessingResourcePlan.resolve(
                snapshot: ResourceSnapshot(thermalState: thermal, availableMemoryBytes: 2_048 * mib),
                inputCount: 1, estimatedMemoryPerExport: 256 * mib,
                isForeground: true, isRecording: false, hasGPU: true).usesGPU
        }
        XCTAssertTrue(usesGPU(.nominal))
        XCTAssertTrue(usesGPU(.serious))
        XCTAssertFalse(usesGPU(.critical))
    }

    func testTwoCamera4KCompositionKeepsGPUWhenTheMemoryEstimateExceedsTheBudget() {
        let mib = UInt64(1_024 * 1_024)
        let plan = MediaProcessingResourcePlan.resolve(
            snapshot: ResourceSnapshot(activeProcessorCount: 6, thermalState: .serious, availableMemoryBytes: 1_720 * mib),
            inputCount: 1, estimatedMemoryPerExport: 1_140 * mib,
            isForeground: true, isRecording: false, hasGPU: true)
        XCTAssertTrue(plan.usesGPU)
        XCTAssertEqual(plan.maximumConcurrentVideoExports, 1)
    }
}
