import CameraContracts
import Foundation

public enum ThermalState: String, Codable, CaseIterable, Sendable {
    case nominal
    case fair
    case serious
    case critical
}

public enum QualityInputKind: String, Codable, CaseIterable, Sendable {
    case photo
    case video
    case audio
}

public enum QualityInputSource: String, Codable, CaseIterable, Sendable {
    case nativeISP
    case raw
}

public enum QualityNoiseStrength: String, Codable, CaseIterable, Sendable {
    case off
    case automatic
    case weak
    case standard
    case strong

    public func resolvedAmount(estimatedVariance: Double) -> Double {
        let variance = estimatedVariance.isFinite ? max(estimatedVariance, 0) : 0
        switch self {
        case .off: return 0
        case .weak: return 0.16
        case .standard: return 0.30
        case .strong: return 0.48
        case .automatic:
            return min(max(sqrt(variance) * 0.65, 0), 0.42)
        }
    }
}

/// The only noise state a quality pass may use.  It is created at capture
/// start and contains no device identifier or media payload, so the same
/// decision can be persisted with the capture without exposing source data.
public struct NoiseProfileSnapshot: Codable, Equatable, Sendable {
    public static let algorithmGeneration = "shotguide.classical.denoise.v1"
    public static let defaultMaximumFrameWindow = 5

    public let captureID: String
    public let capturedAt: Date
    public let mediaKind: CaptureMediaKind
    public let inputKind: QualityInputKind
    public let inputSource: QualityInputSource
    public let sensorRole: MultiCameraRole?
    public let microphoneRole: String?
    public let iso: Double?
    public let exposureDurationSeconds: Double?
    public let bitDepth: CameraComponentBitDepth
    public let color: CameraColorDescriptor
    public let estimatedVariance: Double
    public let noisePowerSpectralDensity: [Double]
    public let motionScore: Double
    public let strength: QualityNoiseStrength
    public let algorithmGeneration: String
    public let latencyBudgetMilliseconds: Double
    public let thermalBudget: ThermalState
    public let maximumFrameWindow: Int

    public init(
        captureID: String,
        capturedAt: Date = Date(),
        mediaKind: CaptureMediaKind,
        inputKind: QualityInputKind,
        inputSource: QualityInputSource = .nativeISP,
        sensorRole: MultiCameraRole? = nil,
        microphoneRole: String? = nil,
        iso: Double? = nil,
        exposureDurationSeconds: Double? = nil,
        bitDepth: CameraComponentBitDepth = .eight,
        color: CameraColorDescriptor = .displayP3SDR8Full,
        estimatedVariance: Double = 0,
        noisePowerSpectralDensity: [Double] = [],
        motionScore: Double = 0,
        strength: QualityNoiseStrength = .automatic,
        algorithmGeneration: String = NoiseProfileSnapshot.algorithmGeneration,
        latencyBudgetMilliseconds: Double = 16,
        thermalBudget: ThermalState = .nominal,
        maximumFrameWindow: Int = NoiseProfileSnapshot.defaultMaximumFrameWindow
    ) {
        self.captureID = captureID.isEmpty ? "capture" : captureID
        self.capturedAt = capturedAt
        self.mediaKind = mediaKind
        self.inputKind = inputKind
        self.inputSource = inputSource
        self.sensorRole = sensorRole
        self.microphoneRole = microphoneRole?.isEmpty == true ? nil : microphoneRole
        self.iso = iso.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        self.exposureDurationSeconds = exposureDurationSeconds.flatMap {
            $0.isFinite && $0 >= 0 ? $0 : nil
        }
        self.bitDepth = bitDepth
        self.color = color
        self.estimatedVariance = estimatedVariance.isFinite ? max(0, estimatedVariance) : 0
        self.noisePowerSpectralDensity = noisePowerSpectralDensity.prefix(64).map {
            $0.isFinite ? max(0, $0) : 0
        }
        self.motionScore = motionScore.isFinite ? min(max(motionScore, 0), 1) : 0
        self.strength = strength
        self.algorithmGeneration = algorithmGeneration.isEmpty
            ? Self.algorithmGeneration
            : algorithmGeneration
        self.latencyBudgetMilliseconds = latencyBudgetMilliseconds.isFinite
            ? min(max(latencyBudgetMilliseconds, 0), 500)
            : 16
        self.thermalBudget = thermalBudget
        self.maximumFrameWindow = min(max(maximumFrameWindow, 1), Self.defaultMaximumFrameWindow)
    }

    public static func captureStart(
        captureID: String,
        mediaKind: CaptureMediaKind,
        inputKind: QualityInputKind,
        inputSource: QualityInputSource = .nativeISP,
        sensorRole: MultiCameraRole? = nil,
        microphoneRole: String? = nil,
        iso: Double? = nil,
        exposureDurationSeconds: Double? = nil,
        bitDepth: CameraComponentBitDepth = .eight,
        color: CameraColorDescriptor = .displayP3SDR8Full,
        estimatedVariance: Double = 0,
        noisePowerSpectralDensity: [Double] = [],
        motionScore: Double = 0,
        strength: QualityNoiseStrength = .automatic,
        algorithmGeneration: String = NoiseProfileSnapshot.algorithmGeneration,
        latencyBudgetMilliseconds: Double = 16,
        thermalBudget: ThermalState = .nominal,
        maximumFrameWindow: Int = NoiseProfileSnapshot.defaultMaximumFrameWindow,
        capturedAt: Date = Date()
    ) -> NoiseProfileSnapshot {
        NoiseProfileSnapshot(
            captureID: captureID,
            capturedAt: capturedAt,
            mediaKind: mediaKind,
            inputKind: inputKind,
            inputSource: inputSource,
            sensorRole: sensorRole,
            microphoneRole: microphoneRole,
            iso: iso,
            exposureDurationSeconds: exposureDurationSeconds,
            bitDepth: bitDepth,
            color: color,
            estimatedVariance: estimatedVariance,
            noisePowerSpectralDensity: noisePowerSpectralDensity,
            motionScore: motionScore,
            strength: strength,
            algorithmGeneration: algorithmGeneration,
            latencyBudgetMilliseconds: latencyBudgetMilliseconds,
            thermalBudget: thermalBudget,
            maximumFrameWindow: maximumFrameWindow
        )
    }

    public var resolvedStrength: Double {
        strength.resolvedAmount(estimatedVariance: estimatedVariance)
    }

    private enum CodingKeys: String, CodingKey {
        case captureID
        case capturedAt
        case mediaKind
        case inputKind
        case inputSource
        case sensorRole
        case microphoneRole
        case iso
        case exposureDurationSeconds
        case bitDepth
        case color
        case estimatedVariance
        case noisePowerSpectralDensity
        case motionScore
        case strength
        case algorithmGeneration
        case latencyBudgetMilliseconds
        case thermalBudget
        case maximumFrameWindow
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            captureID: try values.decode(String.self, forKey: .captureID),
            capturedAt: try values.decodeIfPresent(Date.self, forKey: .capturedAt) ?? Date(),
            mediaKind: try values.decode(CaptureMediaKind.self, forKey: .mediaKind),
            inputKind: try values.decode(QualityInputKind.self, forKey: .inputKind),
            inputSource: try values.decodeIfPresent(QualityInputSource.self, forKey: .inputSource)
                ?? .nativeISP,
            sensorRole: try values.decodeIfPresent(MultiCameraRole.self, forKey: .sensorRole),
            microphoneRole: try values.decodeIfPresent(String.self, forKey: .microphoneRole),
            iso: try values.decodeIfPresent(Double.self, forKey: .iso),
            exposureDurationSeconds: try values.decodeIfPresent(
                Double.self,
                forKey: .exposureDurationSeconds
            ),
            bitDepth: try values.decodeIfPresent(
                CameraComponentBitDepth.self,
                forKey: .bitDepth
            ) ?? .eight,
            color: try values.decodeIfPresent(
                CameraColorDescriptor.self,
                forKey: .color
            ) ?? .displayP3SDR8Full,
            estimatedVariance: try values.decodeIfPresent(
                Double.self,
                forKey: .estimatedVariance
            ) ?? 0,
            noisePowerSpectralDensity: try values.decodeIfPresent(
                [Double].self,
                forKey: .noisePowerSpectralDensity
            ) ?? [],
            motionScore: try values.decodeIfPresent(Double.self, forKey: .motionScore) ?? 0,
            strength: try values.decodeIfPresent(
                QualityNoiseStrength.self,
                forKey: .strength
            ) ?? .automatic,
            algorithmGeneration: try values.decodeIfPresent(
                String.self,
                forKey: .algorithmGeneration
            ) ?? Self.algorithmGeneration,
            latencyBudgetMilliseconds: try values.decodeIfPresent(
                Double.self,
                forKey: .latencyBudgetMilliseconds
            ) ?? 16,
            thermalBudget: try values.decodeIfPresent(
                ThermalState.self,
                forKey: .thermalBudget
            ) ?? .nominal,
            maximumFrameWindow: try values.decodeIfPresent(
                Int.self,
                forKey: .maximumFrameWindow
            ) ?? Self.defaultMaximumFrameWindow
        )
    }
}

public enum QualityTier: String, Codable, CaseIterable, Sendable {
    case nativeMax
    case enhanced
    case reduced
    case realtimeSafe
}

public enum QualityLevel: String, Codable, CaseIterable, Sendable {
    case q2
    case q1
    case q0
}

public enum ProcessingStage: String, Codable, CaseIterable, Sendable {
    case rawDecode
    case frameAlignment
    case spatialDenoise
    case temporalDenoise
    case exposureFusion
    case hdrToneMap
    case focusStack
    case depthMatting
    case bokeh
    case superResolution
    case colorManagement
    case outputEncode
}

public struct QualityProcessingPlan: Codable, Equatable, Sendable {
    public let tier: QualityTier
    public let stages: [ProcessingStage]
    public let maximumFrameCount: Int
    public let preservesNativeISPResult: Bool
    public let reason: String
    public let qualityLevel: QualityLevel
    public let fallbackOrder: [QualityLevel]
    public let inputKind: QualityInputKind
    public let inputSource: QualityInputSource
    public let noiseProfile: NoiseProfileSnapshot?
    public let preservesOriginalInput: Bool
    public let maximumInFlightFrames: Int

    public init(
        tier: QualityTier,
        stages: [ProcessingStage],
        maximumFrameCount: Int,
        preservesNativeISPResult: Bool,
        reason: String,
        qualityLevel: QualityLevel = .q0,
        fallbackOrder: [QualityLevel] = [.q2, .q1, .q0],
        inputKind: QualityInputKind = .photo,
        inputSource: QualityInputSource = .nativeISP,
        noiseProfile: NoiseProfileSnapshot? = nil,
        preservesOriginalInput: Bool = true,
        maximumInFlightFrames: Int = 1
    ) {
        self.tier = tier
        self.stages = stages
        self.maximumFrameCount = max(1, maximumFrameCount)
        self.preservesNativeISPResult = preservesNativeISPResult
        self.reason = reason
        self.qualityLevel = qualityLevel
        self.fallbackOrder = fallbackOrder.isEmpty ? [.q2, .q1, .q0] : fallbackOrder
        self.inputKind = inputKind
        self.inputSource = inputSource
        self.noiseProfile = noiseProfile
        self.preservesOriginalInput = preservesOriginalInput
        self.maximumInFlightFrames = min(
            max(maximumInFlightFrames, 1),
            self.maximumFrameCount
        )
    }

    public func stages(for level: QualityLevel) -> [ProcessingStage] {
        switch level {
        case .q2:
            stages
        case .q1:
            stages.filter {
                switch $0 {
                case .rawDecode, .frameAlignment, .exposureFusion, .hdrToneMap,
                     .focusStack, .depthMatting, .bokeh, .superResolution:
                    false
                default:
                    true
                }
            }
        case .q0:
            stages.filter { $0 == .colorManagement || $0 == .outputEncode }
        }
    }

    private enum CodingKeys: String, CodingKey {
        case tier
        case stages
        case maximumFrameCount
        case preservesNativeISPResult
        case reason
        case qualityLevel
        case fallbackOrder
        case inputKind
        case inputSource
        case noiseProfile
        case preservesOriginalInput
        case maximumInFlightFrames
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let tier = try values.decode(QualityTier.self, forKey: .tier)
        let stages = try values.decode([ProcessingStage].self, forKey: .stages)
        let maximumFrameCount = try values.decode(Int.self, forKey: .maximumFrameCount)
        let preservesNativeISPResult = try values.decode(
            Bool.self,
            forKey: .preservesNativeISPResult
        )
        let reason = try values.decode(String.self, forKey: .reason)
        let qualityLevel = try values.decodeIfPresent(QualityLevel.self, forKey: .qualityLevel)
            ?? Self.legacyQualityLevel(for: tier)
        let fallbackOrder = try values.decodeIfPresent(
            [QualityLevel].self,
            forKey: .fallbackOrder
        ) ?? [.q2, .q1, .q0]
        let inputSource = try values.decodeIfPresent(
            QualityInputSource.self,
            forKey: .inputSource
        ) ?? (preservesNativeISPResult ? .nativeISP : .raw)
        self.init(
            tier: tier,
            stages: stages,
            maximumFrameCount: maximumFrameCount,
            preservesNativeISPResult: preservesNativeISPResult,
            reason: reason,
            qualityLevel: qualityLevel,
            fallbackOrder: fallbackOrder,
            inputKind: try values.decodeIfPresent(QualityInputKind.self, forKey: .inputKind)
                ?? .photo,
            inputSource: inputSource,
            noiseProfile: try values.decodeIfPresent(
                NoiseProfileSnapshot.self,
                forKey: .noiseProfile
            ),
            preservesOriginalInput: try values.decodeIfPresent(
                Bool.self,
                forKey: .preservesOriginalInput
            ) ?? true,
            maximumInFlightFrames: try values.decodeIfPresent(
                Int.self,
                forKey: .maximumInFlightFrames
            ) ?? min(max(maximumFrameCount, 1), 3)
        )
    }

    private static func legacyQualityLevel(for tier: QualityTier) -> QualityLevel {
        switch tier {
        case .enhanced: .q2
        case .reduced: .q1
        case .nativeMax, .realtimeSafe: .q0
        }
    }
}

public struct QualityDecisionReadback: Codable, Equatable, Sendable {
    public let requestedLevel: QualityLevel
    public let appliedLevel: QualityLevel
    public let fallbackPath: [QualityLevel]
    public let reason: String
    public let appliedStages: [ProcessingStage]
    public let skippedStages: [ProcessingStage]
    public let selectedFrameCount: Int
    public let ghostConfidence: Double
    public let occlusionConfidence: Double
    public let preservesOriginalInput: Bool
    public let preservesNativeISPResult: Bool
    public let outputColor: CameraColorDescriptor
    public let algorithmGeneration: String

    public init(
        requestedLevel: QualityLevel,
        appliedLevel: QualityLevel,
        fallbackPath: [QualityLevel],
        reason: String,
        appliedStages: [ProcessingStage],
        skippedStages: [ProcessingStage],
        selectedFrameCount: Int,
        ghostConfidence: Double,
        occlusionConfidence: Double,
        preservesOriginalInput: Bool,
        preservesNativeISPResult: Bool,
        outputColor: CameraColorDescriptor,
        algorithmGeneration: String
    ) {
        self.requestedLevel = requestedLevel
        self.appliedLevel = appliedLevel
        self.fallbackPath = fallbackPath
        self.reason = reason
        self.appliedStages = appliedStages
        self.skippedStages = skippedStages
        self.selectedFrameCount = max(1, selectedFrameCount)
        self.ghostConfidence = min(max(ghostConfidence.isFinite ? ghostConfidence : 0, 0), 1)
        self.occlusionConfidence = min(max(occlusionConfidence.isFinite ? occlusionConfidence : 0, 0), 1)
        self.preservesOriginalInput = preservesOriginalInput
        self.preservesNativeISPResult = preservesNativeISPResult
        self.outputColor = outputColor
        self.algorithmGeneration = algorithmGeneration
    }

    public static func native(
        outputColor: CameraColorDescriptor,
        preservesNativeISPResult: Bool = true,
        algorithmGeneration: String = NoiseProfileSnapshot.algorithmGeneration
    ) -> QualityDecisionReadback {
        QualityDecisionReadback(
            requestedLevel: .q0,
            appliedLevel: .q0,
            fallbackPath: [.q0],
            reason: "native_baseline",
            appliedStages: [.colorManagement, .outputEncode],
            skippedStages: [],
            selectedFrameCount: 1,
            ghostConfidence: 1,
            occlusionConfidence: 1,
            preservesOriginalInput: true,
            preservesNativeISPResult: preservesNativeISPResult,
            outputColor: outputColor,
            algorithmGeneration: algorithmGeneration
        )
    }
}

public struct QualityDecisionResolver: Sendable {
    public static let minimumTemporalConfidence = 0.2
    public static let minimumFusionConfidence = 0.2

    public init() {}

    public func resolve(
        plan: QualityProcessingPlan,
        thermal: ThermalState,
        motionScore: Double,
        ghostConfidence: Double? = nil,
        occlusionConfidence: Double? = nil,
        availableFrameCount: Int = 1,
        outputColor: CameraColorDescriptor = .displayP3SDR8Full,
        processingPassAvailable: Bool = true
    ) -> QualityDecisionReadback {
        let motion = min(max(motionScore.isFinite ? motionScore : 1, 0), 1)
        let confidenceIsRequired = requiresFusionConfidence(for: plan)
        let ghostValue = ghostConfidence ?? (confidenceIsRequired ? 0 : 1)
        let occlusionValue = occlusionConfidence ?? (confidenceIsRequired ? 0 : 1)
        let ghost = min(max(ghostValue.isFinite ? ghostValue : 0, 0), 1)
        let occlusion = min(max(occlusionValue.isFinite ? occlusionValue : 0, 0), 1)
        let available = min(
            max(availableFrameCount, 1),
            plan.maximumFrameCount
        )
        var level = plan.qualityLevel
        var reason = plan.reason

        if thermal == .critical {
            level = .q0
            reason = "thermal_critical"
        } else if motion >= 0.8 {
            level = .q0
            reason = "motion_limit"
        } else if confidenceIsRequired,
                  ghost < Self.minimumFusionConfidence || occlusion < Self.minimumFusionConfidence {
            level = .q0
            reason = "ghost_or_occlusion"
        } else if thermal == .serious {
            level = minimum(level, .q1)
            reason = "thermal_reduction"
        } else if motion >= 0.65 {
            level = minimum(level, .q1)
            reason = "motion_reduction"
        }

        if !processingPassAvailable {
            level = lowerFallbackLevel(from: level)
            reason = "processing_unavailable"
        }
        let selectedFrameCount = level == .q0 ? 1 : available

        return makeReadback(
            plan: plan,
            appliedLevel: level,
            reason: reason,
            selectedFrameCount: selectedFrameCount,
            ghostConfidence: ghost,
            occlusionConfidence: occlusion,
            outputColor: outputColor
        )
    }

    public func makeReadback(
        plan: QualityProcessingPlan,
        appliedLevel: QualityLevel,
        reason: String,
        selectedFrameCount: Int,
        ghostConfidence: Double,
        occlusionConfidence: Double,
        outputColor: CameraColorDescriptor,
        appliedStages: [ProcessingStage]? = nil
    ) -> QualityDecisionReadback {
        let fallbackPath = path(from: plan.qualityLevel, to: appliedLevel)
        let resolvedStages = appliedStages ?? plan.stages(for: appliedLevel)
        let resolvedFrameCount = appliedLevel == .q0 ? 1 : selectedFrameCount
        return QualityDecisionReadback(
            requestedLevel: plan.qualityLevel,
            appliedLevel: appliedLevel,
            fallbackPath: fallbackPath,
            reason: reason,
            appliedStages: resolvedStages,
            skippedStages: plan.stages.filter { !resolvedStages.contains($0) },
            selectedFrameCount: resolvedFrameCount,
            ghostConfidence: ghostConfidence,
            occlusionConfidence: occlusionConfidence,
            preservesOriginalInput: plan.preservesOriginalInput,
            preservesNativeISPResult: plan.preservesNativeISPResult,
            outputColor: outputColor,
            algorithmGeneration: plan.noiseProfile?.algorithmGeneration
                ?? NoiseProfileSnapshot.algorithmGeneration
        )
    }

    private func minimum(_ lhs: QualityLevel, _ rhs: QualityLevel) -> QualityLevel {
        rank(lhs) <= rank(rhs) ? lhs : rhs
    }

    private func requiresFusionConfidence(for plan: QualityProcessingPlan) -> Bool {
        guard plan.qualityLevel != .q0 else { return false }
        return plan.stages.contains {
            switch $0 {
            case .frameAlignment, .temporalDenoise, .exposureFusion, .focusStack:
                true
            default:
                false
            }
        }
    }

    private func lowerFallbackLevel(from level: QualityLevel) -> QualityLevel {
        switch level {
        case .q2: .q1
        case .q1, .q0: .q0
        }
    }

    private func path(from requested: QualityLevel, to applied: QualityLevel) -> [QualityLevel] {
        let levels = [QualityLevel.q2, .q1, .q0]
        guard let start = levels.firstIndex(of: requested),
              let end = levels.firstIndex(of: applied) else {
            return [applied]
        }
        if start <= end { return Array(levels[start...end]) }
        return [applied]
    }

    private func rank(_ level: QualityLevel) -> Int {
        switch level {
        case .q2: 2
        case .q1: 1
        case .q0: 0
        }
    }
}

public struct QualityPlanBuilder: Sendable {
    public init() {}

    public func makePlan(settings: CaptureSettings, thermal: ThermalState = .nominal, motionScore: Double = 0, lowLight: Bool = false, macro: Bool = false, hasDepth: Bool = false, inputIsRaw: Bool = false) -> QualityProcessingPlan {
        let inputKind: QualityInputKind = settings.mode.requiresVideoRecording ? .video : .photo
        let inputSource: QualityInputSource = inputIsRaw ? .raw : .nativeISP
        if thermal == .critical || motionScore >= 0.8 {
            return QualityProcessingPlan(
                tier: .realtimeSafe,
                stages: [.colorManagement, .outputEncode],
                maximumFrameCount: 1,
                preservesNativeISPResult: true,
                reason: thermal == .critical ? "thermal_limit" : "motion_limit",
                qualityLevel: .q0,
                inputKind: inputKind,
                inputSource: inputSource
            )
        }
        if thermal == .serious {
            return QualityProcessingPlan(
                tier: .reduced,
                stages: [.temporalDenoise, .colorManagement, .outputEncode],
                maximumFrameCount: 2,
                preservesNativeISPResult: !inputIsRaw,
                reason: "thermal_reduction",
                qualityLevel: .q1,
                inputKind: inputKind,
                inputSource: inputSource,
                maximumInFlightFrames: 2
            )
        }

        var stages: [ProcessingStage] = []
        if inputIsRaw { stages.append(.rawDecode) }
        if lowLight || settings.hdrEnabled {
            stages.append(contentsOf: [.frameAlignment, .temporalDenoise, .exposureFusion, .hdrToneMap])
        }
        if macro { stages.append(.focusStack) }
        if hasDepth { stages.append(contentsOf: [.depthMatting, .bokeh]) }
        if inputIsRaw && settings.width >= 3000 { stages.append(.superResolution) }
        stages.append(contentsOf: [.colorManagement, .outputEncode])
        let frameCount = macro ? 5 : (lowLight || settings.hdrEnabled ? 3 : 1)
        let tier: QualityTier = inputIsRaw || macro || lowLight ? .enhanced : .nativeMax
        return QualityProcessingPlan(
            tier: tier,
            stages: stages,
            maximumFrameCount: frameCount,
            preservesNativeISPResult: !inputIsRaw,
            reason: inputIsRaw ? "raw_pipeline" : "native_max_pipeline",
            qualityLevel: tier == .enhanced ? .q2 : .q0,
            inputKind: inputKind,
            inputSource: inputSource,
            maximumInFlightFrames: min(frameCount, settings.mode.requiresVideoRecording ? 3 : 2)
        )
    }

    public func makePlan(
        settings: CaptureSettings,
        snapshot: NoiseProfileSnapshot,
        thermal: ThermalState? = nil,
        motionScore: Double? = nil,
        lowLight: Bool = false,
        macro: Bool = false,
        hasDepth: Bool = false
    ) -> QualityProcessingPlan {
        let effectiveThermal = thermal ?? snapshot.thermalBudget
        let requestedMotion = motionScore ?? snapshot.motionScore
        let effectiveMotion = requestedMotion.isFinite ? min(max(requestedMotion, 0), 1) : 1
        let isVideo = snapshot.inputKind == .video || snapshot.mediaKind == .video
        let isAudio = snapshot.inputKind == .audio || snapshot.mediaKind == .audio
        let hasNoisePass = snapshot.resolvedStrength > 0.001
        let demandingScene = lowLight || settings.hdrEnabled || macro || hasDepth
        let requestedLevel: QualityLevel
        let reason: String

        if isAudio {
            requestedLevel = .q0
            reason = "audio_native_pipeline"
        } else if effectiveThermal == .critical || effectiveMotion >= 0.8 {
            requestedLevel = .q0
            reason = effectiveThermal == .critical ? "thermal_limit" : "motion_limit"
        } else if effectiveThermal == .serious || effectiveMotion >= 0.65 || isVideo {
            requestedLevel = .q1
            reason = effectiveThermal == .serious ? "thermal_reduction" : "realtime_pipeline"
        } else if demandingScene || snapshot.inputSource == .raw {
            requestedLevel = .q2
            reason = snapshot.inputSource == .raw ? "raw_pipeline" : "saved_quality_pipeline"
        } else {
            requestedLevel = .q0
            reason = "native_max_pipeline"
        }

        var stages: [ProcessingStage] = []
        if isAudio {
            stages = [.outputEncode]
        } else {
            if snapshot.inputSource == .raw { stages.append(.rawDecode) }
            if hasNoisePass && requestedLevel != .q0 {
                stages.append(.spatialDenoise)
            }
            if hasNoisePass && (isVideo || lowLight) && requestedLevel != .q0 {
                stages.append(.temporalDenoise)
            }
            if requestedLevel == .q2 && (lowLight || settings.hdrEnabled || snapshot.inputSource == .raw) {
                stages.append(contentsOf: [.frameAlignment, .exposureFusion, .hdrToneMap])
            }
            if macro && requestedLevel == .q2 { stages.append(.focusStack) }
            if hasDepth && requestedLevel == .q2 { stages.append(contentsOf: [.depthMatting, .bokeh]) }
            if snapshot.inputSource == .raw && settings.width >= 3000 && requestedLevel == .q2 {
                stages.append(.superResolution)
            }
            stages.append(.colorManagement)
            stages.append(.outputEncode)
        }

        let frameCount: Int
        switch requestedLevel {
        case .q2:
            frameCount = min(
                snapshot.maximumFrameWindow,
                macro ? 5 : (lowLight || settings.hdrEnabled || isVideo ? 3 : 1)
            )
        case .q1:
            frameCount = min(snapshot.maximumFrameWindow, isVideo || lowLight ? 2 : 1)
        case .q0:
            frameCount = 1
        }
        let tier: QualityTier = switch requestedLevel {
        case .q2: .enhanced
        case .q1: .reduced
        case .q0:
            effectiveThermal == .critical || effectiveMotion >= 0.8 ? .realtimeSafe : .nativeMax
        }

        return QualityProcessingPlan(
            tier: tier,
            stages: stages,
            maximumFrameCount: frameCount,
            preservesNativeISPResult: snapshot.inputSource == .nativeISP,
            reason: reason,
            qualityLevel: requestedLevel,
            inputKind: snapshot.inputKind,
            inputSource: snapshot.inputSource,
            noiseProfile: snapshot,
            preservesOriginalInput: true,
            maximumInFlightFrames: min(frameCount, isVideo ? 3 : 2)
        )
    }
}
