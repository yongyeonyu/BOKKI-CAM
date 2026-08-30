import CameraContracts
import Foundation

public enum ThermalState: String, Codable, CaseIterable, Sendable {
    case nominal
    case fair
    case serious
    case critical
}

public enum QualityTier: String, Codable, CaseIterable, Sendable {
    case nativeMax
    case enhanced
    case reduced
    case realtimeSafe
}

public enum ProcessingStage: String, Codable, CaseIterable, Sendable {
    case rawDecode
    case frameAlignment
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

    public init(tier: QualityTier, stages: [ProcessingStage], maximumFrameCount: Int, preservesNativeISPResult: Bool, reason: String) {
        self.tier = tier
        self.stages = stages
        self.maximumFrameCount = max(1, maximumFrameCount)
        self.preservesNativeISPResult = preservesNativeISPResult
        self.reason = reason
    }
}

public struct QualityPlanBuilder: Sendable {
    public init() {}

    public func makePlan(settings: CaptureSettings, thermal: ThermalState = .nominal, motionScore: Double = 0, lowLight: Bool = false, macro: Bool = false, hasDepth: Bool = false, inputIsRaw: Bool = false) -> QualityProcessingPlan {
        if thermal == .critical || motionScore >= 0.8 {
            return QualityProcessingPlan(tier: .realtimeSafe, stages: [.colorManagement, .outputEncode], maximumFrameCount: 1, preservesNativeISPResult: true, reason: thermal == .critical ? "thermal_limit" : "motion_limit")
        }
        if thermal == .serious {
            return QualityProcessingPlan(tier: .reduced, stages: [.temporalDenoise, .colorManagement, .outputEncode], maximumFrameCount: 2, preservesNativeISPResult: !inputIsRaw, reason: "thermal_reduction")
        }

        var stages: [ProcessingStage] = []
        if inputIsRaw { stages.append(.rawDecode) }
        if lowLight || settings.hdrEnabled { stages.append(contentsOf: [.frameAlignment, .temporalDenoise, .exposureFusion, .hdrToneMap]) }
        if macro { stages.append(.focusStack) }
        if hasDepth { stages.append(contentsOf: [.depthMatting, .bokeh]) }
        if inputIsRaw && settings.width >= 3000 { stages.append(.superResolution) }
        stages.append(contentsOf: [.colorManagement, .outputEncode])
        let frameCount = macro ? 5 : (lowLight || settings.hdrEnabled ? 3 : 1)
        return QualityProcessingPlan(tier: inputIsRaw || macro || lowLight ? .enhanced : .nativeMax, stages: stages, maximumFrameCount: frameCount, preservesNativeISPResult: !inputIsRaw, reason: inputIsRaw ? "raw_pipeline" : "native_max_pipeline")
    }
}
