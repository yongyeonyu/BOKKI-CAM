import CameraContracts
import Foundation
import Testing
@testable import CameraQualityCore

@Test func captureStartFreezesNoiseProfileAndBoundsUntrustedValues() throws {
    let capturedAt = Date(timeIntervalSince1970: 123)
    let snapshot = NoiseProfileSnapshot.captureStart(
        captureID: "DENOI82801-test",
        mediaKind: .video,
        inputKind: .video,
        inputSource: .nativeISP,
        sensorRole: .backWide,
        microphoneRole: "rear-omni",
        iso: .infinity,
        exposureDurationSeconds: -1,
        bitDepth: .ten,
        color: .rec2020HDR10Video,
        estimatedVariance: 0.36,
        noisePowerSpectralDensity: [0.2, .nan, 0.4],
        motionScore: 0.4,
        strength: .automatic,
        latencyBudgetMilliseconds: 800,
        thermalBudget: .fair,
        maximumFrameWindow: 99,
        capturedAt: capturedAt
    )

    #expect(snapshot.captureID == "DENOI82801-test")
    #expect(snapshot.capturedAt == capturedAt)
    #expect(snapshot.sensorRole == .backWide)
    #expect(snapshot.microphoneRole == "rear-omni")
    #expect(snapshot.iso == nil)
    #expect(snapshot.exposureDurationSeconds == nil)
    #expect(snapshot.noisePowerSpectralDensity == [0.2, 0, 0.4])
    #expect(snapshot.maximumFrameWindow == NoiseProfileSnapshot.defaultMaximumFrameWindow)
    #expect(snapshot.resolvedStrength > 0)

    let decoded = try JSONDecoder().decode(
        NoiseProfileSnapshot.self,
        from: JSONEncoder().encode(snapshot)
    )
    #expect(decoded == snapshot)
}

@Test func qualityPlanSelectsBoundedQ2ForRawLowLightAndPreservesInput() {
    let snapshot = NoiseProfileSnapshot.captureStart(
        captureID: "VIDQ828A01-q2",
        mediaKind: .photo,
        inputKind: .photo,
        inputSource: .raw,
        bitDepth: .ten,
        color: .rec2020HDR10Video,
        estimatedVariance: 0.25,
        strength: .strong,
        maximumFrameWindow: 4
    )
    let plan = QualityPlanBuilder().makePlan(
        settings: CaptureSettings(width: 4032, height: 3024, hdrEnabled: true),
        snapshot: snapshot,
        lowLight: true,
        macro: true,
        hasDepth: true
    )

    #expect(plan.qualityLevel == .q2)
    #expect(plan.tier == .enhanced)
    #expect(plan.maximumFrameCount == 4)
    #expect(plan.maximumInFlightFrames == 2)
    #expect(plan.preservesOriginalInput)
    #expect(!plan.preservesNativeISPResult)
    #expect(plan.stages.contains(.spatialDenoise))
    #expect(plan.stages.contains(.temporalDenoise))
    #expect(plan.stages.contains(.rawDecode))
    #expect(plan.stages.contains(.superResolution))
}

@Test func resolverFallsBackQ2ToQ1ToQ0ForThermalMotionAndGhosts() {
    let snapshot = NoiseProfileSnapshot.captureStart(
        captureID: "VIDQ828A01-fallback",
        mediaKind: .video,
        inputKind: .video,
        strength: .standard,
        maximumFrameWindow: 5
    )
    let plan = QualityPlanBuilder().makePlan(
        settings: CaptureSettings(hdrEnabled: false),
        snapshot: snapshot,
        thermal: .nominal,
        motionScore: 0,
        lowLight: true
    )
    let resolver = QualityDecisionResolver()

    #expect(plan.qualityLevel == .q1)
    let thermal = resolver.resolve(
        plan: plan,
        thermal: .serious,
        motionScore: 0,
        ghostConfidence: 1,
        occlusionConfidence: 1,
        availableFrameCount: 9,
        outputColor: .rec2020HLG10Video
    )
    #expect(thermal.appliedLevel == .q1)
    #expect(thermal.selectedFrameCount == 2)
    #expect(thermal.outputColor == .rec2020HLG10Video)

    let motion = resolver.resolve(
        plan: plan,
        thermal: .nominal,
        motionScore: 0.9,
        availableFrameCount: 2
    )
    #expect(motion.appliedLevel == .q0)
    #expect(motion.reason == "motion_limit")
    #expect(motion.fallbackPath == [.q1, .q0])

    let q2Plan = QualityProcessingPlan(
        tier: .enhanced,
        stages: [.spatialDenoise, .temporalDenoise, .colorManagement, .outputEncode],
        maximumFrameCount: 5,
        preservesNativeISPResult: true,
        reason: "saved_quality_pipeline",
        qualityLevel: .q2,
        inputKind: .video,
        noiseProfile: snapshot,
        maximumInFlightFrames: 3
    )
    let ghost = resolver.resolve(
        plan: q2Plan,
        thermal: .nominal,
        motionScore: 0,
        ghostConfidence: 0.1,
        occlusionConfidence: 0.9,
        availableFrameCount: 20
    )
    #expect(ghost.appliedLevel == .q0)
    #expect(ghost.fallbackPath == [.q2, .q1, .q0])
    #expect(ghost.reason == "ghost_or_occlusion")
    #expect(ghost.selectedFrameCount == 1)
    #expect(ghost.preservesOriginalInput)

    let unavailable = resolver.resolve(
        plan: q2Plan,
        thermal: .nominal,
        motionScore: 0,
        ghostConfidence: 1,
        occlusionConfidence: 1,
        availableFrameCount: 5,
        processingPassAvailable: false
    )
    #expect(unavailable.appliedLevel == .q1)
    #expect(unavailable.fallbackPath == [.q2, .q1])
}

@Test func nilConfidenceDoesNotChangeQ0OrSpatialOnlySingleFramePlans() {
    let resolver = QualityDecisionResolver()
    let q0Plan = QualityProcessingPlan(
        tier: .realtimeSafe,
        stages: [.colorManagement, .outputEncode],
        maximumFrameCount: 1,
        preservesNativeISPResult: true,
        reason: "thermal_limit",
        qualityLevel: .q0,
        inputKind: .photo
    )
    let q0 = resolver.resolve(
        plan: q0Plan,
        thermal: .nominal,
        motionScore: 0
    )
    #expect(q0.appliedLevel == .q0)
    #expect(q0.reason == "thermal_limit")
    #expect(q0.selectedFrameCount == 1)

    let spatialOnlyPlan = QualityProcessingPlan(
        tier: .reduced,
        stages: [.spatialDenoise, .colorManagement, .outputEncode],
        maximumFrameCount: 1,
        preservesNativeISPResult: true,
        reason: "spatial_only",
        qualityLevel: .q1,
        inputKind: .photo,
        maximumInFlightFrames: 1
    )
    let spatialOnly = resolver.resolve(
        plan: spatialOnlyPlan,
        thermal: .nominal,
        motionScore: 0
    )
    #expect(spatialOnly.appliedLevel == .q1)
    #expect(spatialOnly.reason == "spatial_only")
    #expect(spatialOnly.selectedFrameCount == 1)
}

@Test func legacyQualityPlanDecodesWithConservativeDefaults() throws {
    let legacy = Data(
        "{\"tier\":\"reduced\",\"stages\":[\"temporalDenoise\",\"colorManagement\",\"outputEncode\"],\"maximumFrameCount\":2,\"preservesNativeISPResult\":true,\"reason\":\"thermal_reduction\"}".utf8
    )

    let plan = try JSONDecoder().decode(QualityProcessingPlan.self, from: legacy)

    #expect(plan.qualityLevel == .q1)
    #expect(plan.fallbackOrder == [.q2, .q1, .q0])
    #expect(plan.inputKind == .photo)
    #expect(plan.inputSource == .nativeISP)
    #expect(plan.noiseProfile == nil)
    #expect(plan.preservesOriginalInput)
    #expect(plan.maximumFrameCount == 2)
    #expect(plan.maximumInFlightFrames == 2)
}

@Test func audioInputStaysNativeAndDoesNotAdvertiseImageDenoise() {
    let snapshot = NoiseProfileSnapshot.captureStart(
        captureID: "DENOI82801-audio",
        mediaKind: .audio,
        inputKind: .audio,
        microphoneRole: "front",
        strength: .strong
    )
    let plan = QualityPlanBuilder().makePlan(
        settings: .default,
        snapshot: snapshot,
        lowLight: true
    )

    #expect(plan.qualityLevel == .q0)
    #expect(plan.stages == [.outputEncode])
    #expect(!plan.stages.contains(.spatialDenoise))
    #expect(!plan.stages.contains(.temporalDenoise))
}

@Test func criticalThermalPolicyDisablesExpensiveStages() {
    let plan = QualityPlanBuilder().makePlan(
        settings: .default,
        thermal: .critical,
        lowLight: true,
        macro: true,
        hasDepth: true
    )
    #expect(plan.tier == .realtimeSafe)
    #expect(plan.qualityLevel == .q0)
    #expect(plan.maximumFrameCount == 1)
    #expect(!plan.stages.contains(.focusStack))
    #expect(plan.preservesNativeISPResult)
}
