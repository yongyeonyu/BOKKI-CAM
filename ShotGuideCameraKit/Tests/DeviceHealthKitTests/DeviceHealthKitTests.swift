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
}
