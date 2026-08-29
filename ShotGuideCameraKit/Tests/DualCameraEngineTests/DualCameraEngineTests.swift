import XCTest
import CameraCore
@testable import DualCameraEngine

final class DualCameraEngineTests: XCTestCase {
#if os(iOS) || os(tvOS) || os(visionOS) || targetEnvironment(macCatalyst)
    func testMultiPhotoStartupInitializesRearThreeBeforeFront() {
        XCTAssertEqual(
            MultiPhotoCaptureService.startupInitializationOrder(
                rearRoles: [.backTelephoto, .backUltraWide, .backWide],
                frontAvailable: true
            ),
            [.backUltraWide, .backWide, .backTelephoto, .front]
        )
    }

    func testMultiPhotoStartupDoesNotInventUnavailableFrontCamera() {
        XCTAssertEqual(
            MultiPhotoCaptureService.startupInitializationOrder(
                rearRoles: [.backUltraWide, .front, .backWide],
                frontAvailable: false
            ),
            [.backUltraWide, .backWide]
        )
    }
#endif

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
        XCTAssertFalse(serious.shouldSafelyFinishRecording)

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

    func testFormatRecoveryOnlyRestoresAutomaticIdleResourceFallbacks() {
        let policy = DualCaptureFormatRecoveryPolicy()

        XCTAssertTrue(policy.shouldRestoreRequestedFormat(
            performancePolicy: .automatic,
            wasResourceLimited: true,
            tier: .maximum,
            isRecording: false,
            memoryWarning: false
        ))
        XCTAssertFalse(policy.shouldRestoreRequestedFormat(
            performancePolicy: .resolutionAndFrameRatePriority,
            wasResourceLimited: true,
            tier: .maximum,
            isRecording: false,
            memoryWarning: false
        ))
        XCTAssertFalse(policy.shouldRestoreRequestedFormat(
            performancePolicy: .automatic,
            wasResourceLimited: true,
            tier: .maximum,
            isRecording: true,
            memoryWarning: false
        ))
        XCTAssertFalse(policy.shouldRestoreRequestedFormat(
            performancePolicy: .automatic,
            wasResourceLimited: true,
            tier: .maximum,
            isRecording: false,
            memoryWarning: true
        ))
        XCTAssertFalse(policy.shouldRestoreRequestedFormat(
            performancePolicy: .automatic,
            wasResourceLimited: false,
            tier: .maximum,
            isRecording: false,
            memoryWarning: false
        ))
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

    func testSensorMaximumResolutionAndFrameRateAreDifferentModes() {
        let capability = SensorVideoCapability(
            deviceID: "wide",
            position: .back,
            lensKind: .wide,
            formats: [
                SensorVideoFormat(id: "4k30", width: 3_840, height: 2_160, minimumFrameRate: 24, maximumFrameRate: 30),
                SensorVideoFormat(id: "1080p120", width: 1_920, height: 1_080, minimumFrameRate: 30, maximumFrameRate: 120),
                SensorVideoFormat(id: "4k60", width: 3_840, height: 2_160, minimumFrameRate: 24, maximumFrameRate: 60)
            ]
        )

        XCTAssertEqual(capability.maximumResolutionMode()?.formatID, "4k60")
        XCTAssertEqual(capability.maximumResolutionMode()?.frameRate, 60)
        XCTAssertEqual(capability.maximumFrameRateMode()?.formatID, "1080p120")
        XCTAssertEqual(capability.maximumFrameRateMode()?.frameRate, 120)
    }

    func testSensorMultiCamFormatsAndParetoFrontier() {
        let capability = SensorVideoCapability(
            deviceID: "front",
            position: .front,
            lensKind: .trueDepth,
            formats: [
                SensorVideoFormat(id: "full", width: 4_000, height: 3_000, minimumFrameRate: 24, maximumFrameRate: 30, supportsMultiCam: false),
                SensorVideoFormat(id: "dual1080", width: 1_920, height: 1_080, minimumFrameRate: 30, maximumFrameRate: 60, supportsMultiCam: true),
                SensorVideoFormat(id: "dual4k", width: 3_840, height: 2_160, minimumFrameRate: 24, maximumFrameRate: 30, supportsMultiCam: true)
            ]
        )

        XCTAssertNil(capability.maximumResolutionMode(requiringMultiCam: true).map { $0.formatID == "full" ? $0 : nil } ?? nil)
        XCTAssertEqual(capability.maximumResolutionMode(requiringMultiCam: true)?.formatID, "dual4k")
        XCTAssertEqual(capability.maximumFrameRateMode(requiringMultiCam: true)?.formatID, "dual1080")
        XCTAssertEqual(capability.paretoFrontier(requiringMultiCam: true).map(\.formatID), ["dual4k", "dual1080"])
    }

    func testSensorFormatHonorsDisjointFrameRateRanges() {
        let format = SensorVideoFormat(
            id: "dual",
            width: 1_920,
            height: 1_080,
            minimumFrameRate: 24,
            maximumFrameRate: 60,
            supportsMultiCam: true,
            frameRateRanges: [
                SensorFrameRateRange(minimum: 24, maximum: 30),
                SensorFrameRateRange(minimum: 60, maximum: 60)
            ]
        )

        XCTAssertTrue(format.supports(frameRate: 30))
        XCTAssertFalse(format.supports(frameRate: 45))
        XCTAssertEqual(format.nearestSupportedFrameRate(to: 50), 60)
    }

    func testDualSensorNegotiatorNegotiatesEachStreamRateAndReportsFallback() {
        let front = SensorVideoCapability(
            deviceID: "front",
            position: .front,
            lensKind: .trueDepth,
            formats: [SensorVideoFormat(
                id: "front-1080",
                width: 1_920,
                height: 1_080,
                minimumFrameRate: 24,
                maximumFrameRate: 30,
                supportsMultiCam: true
            )]
        )
        let back = SensorVideoCapability(
            deviceID: "back",
            position: .back,
            lensKind: .wide,
            formats: [SensorVideoFormat(
                id: "back-1080",
                width: 1_920,
                height: 1_080,
                minimumFrameRate: 24,
                maximumFrameRate: 60,
                supportsMultiCam: true
            )]
        )

        let result = DualSensorVideoNegotiator().negotiate(
            front: front,
            back: back,
            requestedWidth: 1_920,
            requestedHeight: 1_080,
            requestedFrameRate: 60
        )

        XCTAssertEqual(result?.front.frameRate, 30)
        XCTAssertEqual(result?.back.frameRate, 60)
        XCTAssertEqual(result?.requestedBackFrameRate, 60)
        XCTAssertEqual(result?.fallbackReasons, ["front_frame_rate_fallback"])
    }

    func testDualSensorNegotiatorAllowsIndependentRequestedFormats() {
        let front = SensorVideoCapability(
            deviceID: "front",
            position: .front,
            lensKind: .trueDepth,
            formats: [
                SensorVideoFormat(
                    id: "front-4k30",
                    width: 3_840,
                    height: 2_160,
                    minimumFrameRate: 24,
                    maximumFrameRate: 30,
                    supportsMultiCam: true
                )
            ]
        )
        let back = SensorVideoCapability(
            deviceID: "back",
            position: .back,
            lensKind: .wide,
            formats: [
                SensorVideoFormat(
                    id: "back-1080p60",
                    width: 1_920,
                    height: 1_080,
                    minimumFrameRate: 30,
                    maximumFrameRate: 60,
                    supportsMultiCam: true
                )
            ]
        )

        let result = DualSensorVideoNegotiator().negotiate(
            front: front,
            back: back,
            frontRequest: SensorVideoRequest(width: 3_840, height: 2_160, frameRate: 60),
            backRequest: SensorVideoRequest(width: 1_920, height: 1_080, frameRate: 60)
        )

        XCTAssertEqual(result?.front.formatID, "front-4k30")
        XCTAssertEqual(result?.front.frameRate, 30)
        XCTAssertEqual(result?.back.formatID, "back-1080p60")
        XCTAssertEqual(result?.back.frameRate, 60)
        XCTAssertEqual(result?.fallbackReasons, ["front_frame_rate_fallback"])
    }

    func testResolutionPriorityReducesBitrateBeforeFormat() {
        let front = PerStreamEncodingProfile(
            streamID: "front",
            deviceID: "f",
            formatID: "f4k",
            width: 3_840,
            height: 2_160,
            frameRate: 60,
            targetBitrateMbps: 80
        )
        let back = PerStreamEncodingProfile(
            streamID: "back",
            deviceID: "b",
            formatID: "b4k",
            width: 3_840,
            height: 2_160,
            frameRate: 60,
            targetBitrateMbps: 100
        )
        let decision = DualVideoQualityPolicy().decide(
            policy: .resolutionAndFrameRatePriority,
            resource: DualCaptureResourceSnapshot(thermalState: .serious),
            front: front,
            back: back
        )

        XCTAssertTrue(decision.keepsResolutionAndFrameRate)
        XCTAssertEqual(decision.front.width, front.width)
        XCTAssertEqual(decision.front.frameRate, front.frameRate)
        XCTAssertLessThan(decision.front.targetBitrateMbps, front.targetBitrateMbps)
        XCTAssertEqual(decision.appliedQuality, .economy)
    }

    func testCriticalResourceRequestsSafeFinish() {
        let profile = PerStreamEncodingProfile(
            streamID: "front",
            deviceID: "f",
            formatID: "f4k",
            width: 3_840,
            height: 2_160,
            frameRate: 30,
            targetBitrateMbps: 60
        )
        let decision = DualVideoQualityPolicy().decide(
            policy: .resolutionAndFrameRatePriority,
            resource: DualCaptureResourceSnapshot(thermalState: .critical),
            front: profile,
            back: profile
        )

        XCTAssertFalse(decision.keepsResolutionAndFrameRate)
        XCTAssertTrue(decision.shouldSafelyFinish)
        XCTAssertEqual(decision.appliedQuality, .economy)
    }

    func testAutomaticEncoderPrefersHardwareHardware() {
        let hardwareHEVC = VideoEncoderCapability(codec: .hevc, supportsHardware: true, supportsSoftware: true)
        let softwareH264 = VideoEncoderCapability(codec: .h264, supportsHardware: false, supportsSoftware: true)
        let decision = DualEncoderTopologyPlanner().choose(
            front: [hardwareHEVC, softwareH264],
            back: [hardwareHEVC, softwareH264]
        )

        XCTAssertTrue(decision.isSupported)
        XCTAssertEqual(decision.topology, .hardwareHardware)
        XCTAssertEqual(decision.frontKind, .hardware)
        XCTAssertEqual(decision.backKind, .hardware)
    }

    func testHardwareSoftwareIsExplicitAndAV1NeedsAllGates() {
        let hardwareHEVC = VideoEncoderCapability(codec: .hevc, supportsHardware: true, supportsSoftware: false)
        let softwareH264 = VideoEncoderCapability(codec: .h264, supportsHardware: false, supportsSoftware: true)
        let decision = DualEncoderTopologyPlanner().choose(
            requested: .hardwareSoftware,
            front: [hardwareHEVC],
            back: [softwareH264]
        )
        XCTAssertTrue(decision.isSupported)
        XCTAssertEqual(decision.topology, .hardwareSoftware)

        let av1WithoutGate = VideoEncoderCapability(codec: .av1, supportsHardware: true, supportsSoftware: true)
        XCTAssertFalse(av1WithoutGate.isUsable)

        let av1WithGates = VideoEncoderCapability(
            codec: .av1,
            supportsHardware: true,
            supportsSoftware: true,
            av1LicenseGatePassed: true,
            av1PerformanceGatePassed: true
        )
        XCTAssertTrue(av1WithGates.isUsable)
    }
}
