@preconcurrency import AVFoundation
import CameraCore
import CameraMediaProcessing
import CameraQualityCore
import CoreImage
import CoreVideo
import Foundation
import ImageIO
import ImagePipeline
import LUTKit
@preconcurrency import UIKit
import UniformTypeIdentifiers
import Vision

enum CameraMediaReadbackAdapter {
    static func captureError(_ error: Error) -> Error {
        switch error {
        case let error as MediaTrackReadbackError:
            return CaptureError.captureFailed(error.localizedDescription)
        case let error as MediaTrackGeometryError:
            return CaptureError.captureFailed(error.localizedDescription)
        default:
            return error
        }
    }

    static func recordSkewFailure(_ error: Error) {
        guard let error = error as? MediaTrackReadbackError,
              case .audioVideoSkew(let evidence) = error else { return }
        CameraDiagnostics.shared.record("movie_track_skew_rejected", fields: skewFields(evidence))
    }

    static func skewFields(_ evidence: MediaTrackSkewEvidence) -> [String: String] {
        let isEndSkew = evidence.kind == .end
        return [
            "label": evidence.label,
            "reason": isEndSkew ? "end_skew" : "start_skew",
            "skew_seconds": String(format: "%.6f", evidence.skewSeconds),
            "tolerance_seconds": String(format: "%.6f", evidence.toleranceSeconds),
            "skew_direction": isEndSkew
                ? (evidence.audioEndSeconds > evidence.video.maximumEndSeconds
                    ? "audio_longer" : "audio_shorter")
                : (evidence.audioStartSeconds > evidence.video.minimumPresentationSeconds
                    ? "audio_later" : "audio_earlier"),
            "video_start_seconds": String(format: "%.6f", evidence.video.minimumPresentationSeconds),
            "video_end_seconds": String(format: "%.6f", evidence.video.maximumEndSeconds),
            "video_span_seconds": String(
                format: "%.6f",
                evidence.video.maximumEndSeconds - evidence.video.minimumPresentationSeconds
            ),
            "video_sample_count": String(evidence.video.sampleCount),
            "audio_start_seconds": String(format: "%.6f", evidence.audioStartSeconds),
            "audio_end_seconds": String(format: "%.6f", evidence.audioEndSeconds),
            "audio_span_seconds": String(
                format: "%.6f",
                evidence.audioEndSeconds - evidence.audioStartSeconds
            ),
            "audio_sample_count": String(evidence.audio.reduce(0) { $0 + $1.sampleCount }),
            "audio_track_count": String(evidence.audio.count)
        ]
    }
}

// RFTOP1013A: shared only by the frame pipeline and the photo LUT adapter.
struct CameraResolvedQualityContext {
    let originalPlan: QualityProcessingPlan
    let qualityPlan: QualityProcessingPlan
    let noiseProfile: NoiseProfileSnapshot?
    let thermal: ThermalState
    let motionScore: Double?
    let frameWindow: [CIImage]
    let ghostConfidence: Double
    let occlusionConfidence: Double
    let fallbackReason: CameraProcessingFallbackReason
}

enum CameraQualityProcessingBridge {
    static func resolve(
        source: CIImage,
        context: CameraProcessingQualityContext
    ) -> CameraResolvedQualityContext? {
        guard context.isExplicit else { return nil }

        let noiseProfile = context.qualityPlan?.noiseProfile ?? context.noiseProfile
        let thermal = context.thermal ?? noiseProfile?.thermalBudget ?? .nominal
        let originalPlan = context.qualityPlan ?? noiseProfile.map {
            QualityPlanBuilder().makePlan(
                settings: .default,
                snapshot: $0,
                thermal: thermal,
                motionScore: context.motionScore
            )
        }
        guard let originalPlan else { return nil }

        let suppliedFrames = context.frameWindow?.frames ?? []
        let frames = suppliedFrames.isEmpty ? [source] : suppliedFrames
        let boundedFrames = Array(frames.prefix(originalPlan.maximumFrameCount))
        let requiresMultipleFrames = originalPlan.stages.contains {
            switch $0 {
            case .frameAlignment, .temporalDenoise, .exposureFusion, .focusStack:
                true
            default:
                false
            }
        }
        let hasWindowMismatch = (requiresMultipleFrames && boundedFrames.count < 2)
            || (context.frameWindow != nil && (
                context.frameWindow?.orientation != CGImagePropertyOrientation.up
                    || boundedFrames.contains {
                        $0.extent != source.extent || !hasNormalizedOrientation($0)
                    }
            ))
        let requiresQualityConfidence = requiresMultipleFrames && originalPlan.qualityLevel != .q0
        let missingConfidence = requiresQualityConfidence && (
            context.ghostConfidence == nil || context.occlusionConfidence == nil
        )
        let fallbackReason: CameraProcessingFallbackReason = hasWindowMismatch
            ? .qualityFrameWindowMismatch
            : (missingConfidence ? .qualityConfidenceUnknown : .none)
        let qualityPlan = fallbackReason == .qualityFrameWindowMismatch
            ? nativeFallbackPlan(from: originalPlan, reason: "quality_frame_window_mismatch")
            : originalPlan

        return CameraResolvedQualityContext(
            originalPlan: originalPlan,
            qualityPlan: qualityPlan,
            noiseProfile: noiseProfile,
            thermal: thermal,
            motionScore: context.motionScore,
            frameWindow: fallbackReason == .qualityFrameWindowMismatch ? [source] : boundedFrames,
            ghostConfidence: context.ghostConfidence ?? (requiresQualityConfidence ? 0 : 1),
            occlusionConfidence: context.occlusionConfidence ?? (requiresQualityConfidence ? 0 : 1),
            fallbackReason: fallbackReason
        )
    }

    static func correctedDecision(
        _ decision: QualityDecisionReadback,
        for context: CameraResolvedQualityContext
    ) -> QualityDecisionReadback {
        guard context.fallbackReason != .none else { return decision }
        return QualityDecisionResolver().makeReadback(
            plan: context.originalPlan,
            appliedLevel: .q0,
            reason: readbackReason(for: context.fallbackReason),
            selectedFrameCount: 1,
            ghostConfidence: context.ghostConfidence,
            occlusionConfidence: context.occlusionConfidence,
            outputColor: decision.outputColor,
            appliedStages: decision.appliedStages
        )
    }

    static func metadataFallbackReason(
        existing: CameraProcessingFallbackReason,
        decision: QualityDecisionReadback,
        context: CameraResolvedQualityContext?
    ) -> CameraProcessingFallbackReason {
        guard existing == .none, let context else { return existing }
        if context.fallbackReason != .none { return context.fallbackReason }
        switch decision.reason {
        case "thermal_critical", "thermal_limit", "thermal_reduction":
            return .thermalPressure
        case "motion_limit", "motion_reduction":
            return .motionOrGhosting
        case "ghost_or_occlusion":
            return context.originalPlan.qualityLevel == .q0 ? .none : .motionOrGhosting
        case "noise_snapshot_missing", "processing_unavailable":
            return .qualitySnapshotMissing
        default:
            return .none
        }
    }

    private static func nativeFallbackPlan(
        from plan: QualityProcessingPlan,
        reason: String
    ) -> QualityProcessingPlan {
        QualityProcessingPlan(
            tier: .realtimeSafe,
            stages: [.colorManagement, .outputEncode],
            maximumFrameCount: 1,
            preservesNativeISPResult: plan.preservesNativeISPResult,
            reason: reason,
            qualityLevel: .q0,
            inputKind: plan.inputKind,
            inputSource: plan.inputSource,
            noiseProfile: plan.noiseProfile,
            preservesOriginalInput: plan.preservesOriginalInput,
            maximumInFlightFrames: 1
        )
    }

    private static func readbackReason(
        for reason: CameraProcessingFallbackReason
    ) -> String {
        switch reason {
        case .qualityFrameWindowMismatch: "quality_frame_window_mismatch"
        case .qualityConfidenceUnknown: "quality_confidence_unknown"
        default: reason.rawValue
        }
    }

    private static func hasNormalizedOrientation(_ image: CIImage) -> Bool {
        guard let raw = image.properties[kCGImagePropertyOrientation as String] else { return true }
        return (raw as? NSNumber)?.intValue == 1
    }
}

enum CameraProcessingStyle: String, CaseIterable, Codable, Hashable {
    case natural
    case warm
    case cool
    case highContrast
    case monochrome
}

enum CameraProcessingQuality: String, CaseIterable, Codable, Hashable {
    case economy
    case balanced
    case enhanced
    case maximum
}

/// Identifies the implementation that produced a result. The native cases
/// refer to a caller-provided AVFoundation result; this module never claims to
/// reproduce Apple's private ISP.
enum CameraProcessingPipeline: String, Codable, Hashable {
    case nativeSystem
    case shotGuideCoreImage
    case shotGuideBurst
    case nativeFallback
}

enum CameraProcessingFallbackReason: String, Codable, Hashable {
    case none
    case thermalPressure
    case memoryPressure
    case unsupportedFormat
    case motionOrGhosting
    case qualityFrameWindowMismatch
    case qualityConfidenceUnknown
    case qualitySnapshotMissing
    case processingFailure
}

struct CameraProcessingFrameWindow {
    let frames: [CIImage]
    let orientation: CGImagePropertyOrientation

    init(
        frames: [CIImage],
        orientation: CGImagePropertyOrientation = .up
    ) {
        self.frames = frames
        self.orientation = orientation
    }
}

struct CameraProcessingQualityContext {
    let noiseProfile: NoiseProfileSnapshot?
    let qualityPlan: QualityProcessingPlan?
    let thermal: ThermalState?
    let motionScore: Double?
    let frameWindow: CameraProcessingFrameWindow?
    let ghostConfidence: Double?
    let occlusionConfidence: Double?

    init(
        noiseProfile: NoiseProfileSnapshot? = nil,
        qualityPlan: QualityProcessingPlan? = nil,
        thermal: ThermalState? = nil,
        motionScore: Double? = nil,
        frameWindow: CameraProcessingFrameWindow? = nil,
        ghostConfidence: Double? = nil,
        occlusionConfidence: Double? = nil
    ) {
        self.noiseProfile = noiseProfile
        self.qualityPlan = qualityPlan
        self.thermal = thermal
        self.motionScore = motionScore
        self.frameWindow = frameWindow
        self.ghostConfidence = ghostConfidence
        self.occlusionConfidence = occlusionConfidence
    }

    var isExplicit: Bool {
        noiseProfile != nil || qualityPlan != nil
    }
}

/// Explicit opt-in controls for the on-device processing pipeline.
struct CameraProcessingOptions: Codable {
    var quality: CameraProcessingQuality = .balanced
    var automaticAdjustment = true
    var hdrLikeTone = true
    var lowLightRecovery = true
    var portraitDepth = true
    var style: CameraProcessingStyle = .natural
    var pipeline: CameraProcessingPipeline = .shotGuideCoreImage
    var fallbackReason: CameraProcessingFallbackReason = .none
    var noiseProfile: NoiseProfileSnapshot?
    var qualityPlan: QualityProcessingPlan?
    var thermal: ThermalState = .nominal
    var motionScore: Double?
    var ghostConfidence: Double?
    var occlusionConfidence: Double?

    init(
        quality: CameraProcessingQuality = .balanced,
        automaticAdjustment: Bool = true,
        hdrLikeTone: Bool = true,
        lowLightRecovery: Bool = true,
        portraitDepth: Bool = true,
        style: CameraProcessingStyle = .natural,
        pipeline: CameraProcessingPipeline = .shotGuideCoreImage,
        fallbackReason: CameraProcessingFallbackReason = .none,
        noiseProfile: NoiseProfileSnapshot? = nil,
        qualityPlan: QualityProcessingPlan? = nil,
        thermal: ThermalState = .nominal,
        motionScore: Double? = nil,
        ghostConfidence: Double? = nil,
        occlusionConfidence: Double? = nil
    ) {
        self.quality = quality
        self.automaticAdjustment = automaticAdjustment
        self.hdrLikeTone = hdrLikeTone
        self.lowLightRecovery = lowLightRecovery
        self.portraitDepth = portraitDepth
        self.style = style
        self.pipeline = pipeline
        self.fallbackReason = fallbackReason
        self.noiseProfile = noiseProfile
        self.qualityPlan = qualityPlan
        self.thermal = thermal
        self.motionScore = motionScore
        self.ghostConfidence = ghostConfidence
        self.occlusionConfidence = occlusionConfidence
    }

    /// Pins the automatic enhancements that are no longer user-tunable.
    ///
    /// These were exposed as toggles, but they are properties of the capture
    /// (available depth data, HDR headroom, measured light level) rather than
    /// preferences — the pipeline already no-ops when the input cannot use them.
    /// Pinning them also repairs settings saved while the toggles existed, so a
    /// device that persisted `false` starts behaving like the default again.
    mutating func applyAutomaticDefaults() {
        automaticAdjustment = true
        hdrLikeTone = true
        lowLightRecovery = true
        portraitDepth = true
    }

    private enum CodingKeys: String, CodingKey {
        case quality
        case automaticAdjustment
        case hdrLikeTone
        case lowLightRecovery
        case portraitDepth
        case style
        case pipeline
        case fallbackReason
        case noiseProfile
        case qualityPlan
        case thermal
        case motionScore
        case ghostConfidence
        case occlusionConfidence
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Self()
        quality = try values.decodeIfPresent(CameraProcessingQuality.self, forKey: .quality)
            ?? defaults.quality
        automaticAdjustment = try values.decodeIfPresent(Bool.self, forKey: .automaticAdjustment)
            ?? defaults.automaticAdjustment
        hdrLikeTone = try values.decodeIfPresent(Bool.self, forKey: .hdrLikeTone)
            ?? defaults.hdrLikeTone
        lowLightRecovery = try values.decodeIfPresent(Bool.self, forKey: .lowLightRecovery)
            ?? defaults.lowLightRecovery
        portraitDepth = try values.decodeIfPresent(Bool.self, forKey: .portraitDepth)
            ?? defaults.portraitDepth
        style = try values.decodeIfPresent(CameraProcessingStyle.self, forKey: .style)
            ?? defaults.style
        pipeline = try values.decodeIfPresent(CameraProcessingPipeline.self, forKey: .pipeline)
            ?? defaults.pipeline
        fallbackReason = try values.decodeIfPresent(
            CameraProcessingFallbackReason.self,
            forKey: .fallbackReason
        ) ?? defaults.fallbackReason
        noiseProfile = try values.decodeIfPresent(
            NoiseProfileSnapshot.self,
            forKey: .noiseProfile
        )
        qualityPlan = try values.decodeIfPresent(
            QualityProcessingPlan.self,
            forKey: .qualityPlan
        )
        thermal = try values.decodeIfPresent(ThermalState.self, forKey: .thermal) ?? .nominal
        motionScore = try values.decodeIfPresent(Double.self, forKey: .motionScore)
        ghostConfidence = try values.decodeIfPresent(Double.self, forKey: .ghostConfidence)
        occlusionConfidence = try values.decodeIfPresent(Double.self, forKey: .occlusionConfidence)
    }
}

struct CameraQualityDecision: Codable {
    let requested: CameraProcessingQuality
    let effective: CameraProcessingQuality
    let thermalState: String
    let lowPowerMode: Bool
    let memoryPressure: Bool
    let requiresNativeFallback: Bool

    var shouldUseExpensiveFilters: Bool {
        effective == .enhanced || effective == .maximum
    }

    var shouldUsePortraitDepth: Bool {
        effective != .economy
    }

    init(
        requested: CameraProcessingQuality,
        effective: CameraProcessingQuality,
        thermalState: String,
        lowPowerMode: Bool,
        memoryPressure: Bool = false,
        requiresNativeFallback: Bool = false
    ) {
        self.requested = requested
        self.effective = effective
        self.thermalState = thermalState
        self.lowPowerMode = lowPowerMode
        self.memoryPressure = memoryPressure
        self.requiresNativeFallback = requiresNativeFallback
    }
}

/// CRITFL1005: preserves requested quality until critical thermal or memory
/// state. It never changes capture authorization or uses private sensor APIs.
enum CameraQualityPolicy {
    static func decision(
        requested: CameraProcessingQuality,
        processInfo: ProcessInfo = .processInfo
    ) -> CameraQualityDecision {
        decision(
            requested: requested,
            thermalState: processInfo.thermalState,
            lowPowerMode: processInfo.isLowPowerModeEnabled,
            memoryPressure: CameraDiagnostics.currentMemoryPressure == .critical
        )
    }

    static func decision(
        requested: CameraProcessingQuality,
        thermalState: ProcessInfo.ThermalState,
        lowPowerMode: Bool,
        memoryPressure: Bool = false
    ) -> CameraQualityDecision {
        let (packageThermal, thermalNameOverride): (ThermalState, String?)
        switch thermalState {
        case .nominal: (packageThermal, thermalNameOverride) = (.nominal, nil)
        case .fair: (packageThermal, thermalNameOverride) = (.fair, nil)
        case .serious: (packageThermal, thermalNameOverride) = (.serious, nil)
        case .critical: (packageThermal, thermalNameOverride) = (.critical, nil)
        @unknown default: (packageThermal, thermalNameOverride) = (.serious, "unknown")
        }
        let packageDecision = CameraProcessingQualityPolicy().decision(
            requested: CameraProcessingQualityLevel(rawValue: requested.rawValue) ?? .balanced,
            thermalState: packageThermal,
            lowPowerMode: lowPowerMode,
            memoryPressure: memoryPressure
        )
        return CameraQualityDecision(
            requested: requested,
            effective: CameraProcessingQuality(rawValue: packageDecision.effective.rawValue) ?? .balanced,
            thermalState: thermalNameOverride ?? packageDecision.thermalState,
            lowPowerMode: packageDecision.lowPowerMode,
            memoryPressure: packageDecision.memoryPressure,
            requiresNativeFallback: thermalNameOverride == nil
                ? packageDecision.requiresNativeFallback
                : memoryPressure
        )
    }
}

struct FrameProcessingMetadata: Codable {
    let identifier: UUID
    let createdAt: Date
    let inputWidth: Int
    let inputHeight: Int
    let effectiveQuality: CameraProcessingQuality
    let thermalState: String
    let lowPowerMode: Bool
    let appliedFeatures: [String]
    let portraitDepthApplied: Bool
    let sourceIsUnmodified: Bool
    let pipeline: CameraProcessingPipeline
    let fallbackReason: CameraProcessingFallbackReason
    let qualityDecision: QualityDecisionReadback

    init(
        identifier: UUID = UUID(),
        createdAt: Date = Date(),
        inputWidth: Int,
        inputHeight: Int,
        decision: CameraQualityDecision,
        appliedFeatures: [String],
        portraitDepthApplied: Bool,
        pipeline: CameraProcessingPipeline = .shotGuideCoreImage,
        fallbackReason: CameraProcessingFallbackReason = .none,
        qualityDecision: QualityDecisionReadback? = nil
    ) {
        self.identifier = identifier
        self.createdAt = createdAt
        self.inputWidth = inputWidth
        self.inputHeight = inputHeight
        self.effectiveQuality = decision.effective
        self.thermalState = decision.thermalState
        self.lowPowerMode = decision.lowPowerMode
        self.appliedFeatures = appliedFeatures
        self.portraitDepthApplied = portraitDepthApplied
        self.sourceIsUnmodified = true
        self.pipeline = pipeline
        self.fallbackReason = fallbackReason
        self.qualityDecision = qualityDecision ?? .native(outputColor: .displayP3SDR8Full)
    }

    private enum CodingKeys: String, CodingKey {
        case identifier
        case createdAt
        case inputWidth
        case inputHeight
        case effectiveQuality
        case thermalState
        case lowPowerMode
        case appliedFeatures
        case portraitDepthApplied
        case sourceIsUnmodified
        case pipeline
        case fallbackReason
        case qualityDecision
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        identifier = try values.decode(UUID.self, forKey: .identifier)
        createdAt = try values.decode(Date.self, forKey: .createdAt)
        inputWidth = try values.decode(Int.self, forKey: .inputWidth)
        inputHeight = try values.decode(Int.self, forKey: .inputHeight)
        effectiveQuality = try values.decode(CameraProcessingQuality.self, forKey: .effectiveQuality)
        thermalState = try values.decode(String.self, forKey: .thermalState)
        lowPowerMode = try values.decode(Bool.self, forKey: .lowPowerMode)
        appliedFeatures = try values.decode([String].self, forKey: .appliedFeatures)
        portraitDepthApplied = try values.decode(Bool.self, forKey: .portraitDepthApplied)
        sourceIsUnmodified = try values.decode(Bool.self, forKey: .sourceIsUnmodified)
        pipeline = try values.decode(CameraProcessingPipeline.self, forKey: .pipeline)
        fallbackReason = try values.decode(CameraProcessingFallbackReason.self, forKey: .fallbackReason)
        qualityDecision = try values.decodeIfPresent(
            QualityDecisionReadback.self,
            forKey: .qualityDecision
        ) ?? .native(outputColor: .displayP3SDR8Full)
    }
}

struct FrameProcessingResult {
    let image: CIImage
    let metadata: FrameProcessingMetadata
}

/// Per-sensor calibration values are intentionally data-only. They can be
/// populated from public DNG metadata or an explicitly measured lab profile;
/// no sensor register or private ISP access is implied.
struct CameraNoiseProfile: Codable, Equatable {
    var shotNoiseCoefficient: Double
    var readNoiseVariance: Double
    var hotPixelThreshold: Double

    init(shotNoiseCoefficient: Double = 0, readNoiseVariance: Double = 0, hotPixelThreshold: Double = 0) {
        self.shotNoiseCoefficient = max(0, shotNoiseCoefficient)
        self.readNoiseVariance = max(0, readNoiseVariance)
        self.hotPixelThreshold = max(0, hotPixelThreshold)
    }
}

struct CameraColorCalibrationProfile: Codable, Equatable {
    var colorMatrix: [Double]
    var forwardMatrix: [Double]
    var asShotNeutral: [Double]

    init(colorMatrix: [Double] = [], forwardMatrix: [Double] = [], asShotNeutral: [Double] = []) {
        self.colorMatrix = colorMatrix
        self.forwardMatrix = forwardMatrix
        self.asShotNeutral = asShotNeutral
    }
}

struct CameraLensCalibrationProfile: Codable, Equatable {
    var shadingGrid: [Double]
    var distortionLookupTable: [Double]
    var focalLengthMillimeters: Double?

    init(shadingGrid: [Double] = [], distortionLookupTable: [Double] = [], focalLengthMillimeters: Double? = nil) {
        self.shadingGrid = shadingGrid
        self.distortionLookupTable = distortionLookupTable
        self.focalLengthMillimeters = focalLengthMillimeters
    }
}

struct CameraCalibrationProfile: Codable, Equatable {
    var identifier: String
    var deviceModel: String
    var lensIdentifier: String
    var width: Int
    var height: Int
    var isoMinimum: Double
    var isoMaximum: Double
    var blackLevel: [Double]
    var whiteLevel: Double?
    var noise: CameraNoiseProfile
    var color: CameraColorCalibrationProfile
    var lens: CameraLensCalibrationProfile
    var source: String

    var isUsable: Bool {
        width > 0 && height > 0 && isoMinimum >= 0 && isoMaximum >= isoMinimum
    }
}

enum CameraDNGMetadataReader {
    static func profile(from data: Data, lensIdentifier: String) -> CameraCalibrationProfile? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return nil }
        return profile(properties: properties, lensIdentifier: lensIdentifier)
    }

    static func profile(
        properties: [CFString: Any],
        lensIdentifier: String
    ) -> CameraCalibrationProfile? {
        guard let dng = properties[kCGImagePropertyDNGDictionary] as? [CFString: Any],
              let width = number(properties[kCGImagePropertyPixelWidth]).map(Int.init),
              let height = number(properties[kCGImagePropertyPixelHeight]).map(Int.init),
              width > 0,
              height > 0
        else { return nil }

        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let isoValues = numbers(exif?[kCGImagePropertyExifISOSpeedRatings])
        let noiseValues = numbers(dng[kCGImagePropertyDNGNoiseProfile])
        let shotCoefficients = stride(from: 0, to: noiseValues.count, by: 2).map { noiseValues[$0] }
        let readVariances = stride(from: 1, to: noiseValues.count, by: 2).map { noiseValues[$0] }
        let lensInfo = numbers(dng[kCGImagePropertyDNGLensInfo])
        let uniqueModel = dng[kCGImagePropertyDNGUniqueCameraModel] as? String
        let localizedModel = dng[kCGImagePropertyDNGLocalizedCameraModel] as? String
        let model = uniqueModel ?? localizedModel ?? "Unknown iPhone camera"
        let isoMinimum = isoValues.min() ?? 0
        let isoMaximum = isoValues.max() ?? isoMinimum

        return CameraCalibrationProfile(
            identifier: "\(model)|\(lensIdentifier)|\(width)x\(height)",
            deviceModel: model,
            lensIdentifier: lensIdentifier,
            width: width,
            height: height,
            isoMinimum: isoMinimum,
            isoMaximum: isoMaximum,
            blackLevel: numbers(dng[kCGImagePropertyDNGBlackLevel]),
            whiteLevel: number(dng[kCGImagePropertyDNGWhiteLevel]),
            noise: CameraNoiseProfile(
                shotNoiseCoefficient: average(shotCoefficients),
                readNoiseVariance: average(readVariances)
            ),
            color: CameraColorCalibrationProfile(
                colorMatrix: numbers(dng[kCGImagePropertyDNGColorMatrix1]),
                forwardMatrix: numbers(dng[kCGImagePropertyDNGForwardMatrix1]),
                asShotNeutral: numbers(dng[kCGImagePropertyDNGAsShotNeutral])
            ),
            lens: CameraLensCalibrationProfile(
                distortionLookupTable: numbers(dng[kCGImagePropertyDNGWarpRectilinear]),
                focalLengthMillimeters: lensInfo.first
            ),
            source: "public_dng_metadata"
        )
    }

    private static func numbers(_ value: Any?) -> [Double] {
        if let number = value as? NSNumber { return [number.doubleValue] }
        if let values = value as? [NSNumber] { return values.map(\.doubleValue) }
        if let values = value as? [Any] {
            return values.compactMap(number)
        }
        return []
    }

    private static func number(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }

    private static func average(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        return values.reduce(0, +) / Double(values.count)
    }
}

enum CameraBurstExposureStrategy: String, Codable, Hashable {
    case constantExposure
    case bracketed
    case nativeSingleFrame
}

struct CameraBurstFramePlan: Codable, Equatable {
    var strategy: CameraBurstExposureStrategy
    var frameCount: Int
    var exposureValues: [Double]
    var maximumDuration: TimeInterval
    var requiresStableScene: Bool

    init(
        strategy: CameraBurstExposureStrategy = .nativeSingleFrame,
        frameCount: Int = 1,
        exposureValues: [Double] = [0],
        maximumDuration: TimeInterval = 0,
        requiresStableScene: Bool = false
    ) {
        self.strategy = strategy
        self.frameCount = max(1, frameCount)
        self.exposureValues = exposureValues
        self.maximumDuration = max(0, maximumDuration)
        self.requiresStableScene = requiresStableScene
    }
}

struct CameraBurstAlignmentMetadata: Codable, Equatable {
    var referenceFrameIndex: Int
    var alignedFrameCount: Int
    var rejectedFrameIndices: [Int]
    var meanResidualPixels: Double
    var ghostingRejected: Bool

    var isReliable: Bool {
        alignedFrameCount > 1 && meanResidualPixels <= 30.6 && !ghostingRejected
    }
}

struct CameraBurstMergeDecision: Codable, Equatable {
    var accepted: Bool
    var outputPipeline: CameraProcessingPipeline
    var reason: CameraProcessingFallbackReason
    var detail: String
}

struct CameraBurstMergeResult {
    let image: CIImage
    let alignment: CameraBurstAlignmentMetadata
    let decision: CameraBurstMergeDecision
}

/// Internal quality-lab merger. Vision performs public-API frame registration,
/// and Core Image averages only frames that pass motion and residual gates.
/// Production capture keeps AVFoundation's native result until this candidate
/// passes the objective and blind-comparison adoption gate.
final class CameraBurstMerger {
    private let context: CIContext
    private let colorSpace = CGColorSpaceCreateDeviceRGB()

    init(context: CIContext = CIContext(options: [.cacheIntermediates: false])) {
        self.context = context
    }

    func merge(pixelBuffers: [CVPixelBuffer]) async -> CameraBurstMergeResult? {
        let frames = Array(pixelBuffers.suffix(8))
        guard frames.count >= 2,
              let first = frames.first,
              frames.allSatisfy({
                  CVPixelBufferGetWidth($0) == CVPixelBufferGetWidth(first)
                      && CVPixelBufferGetHeight($0) == CVPixelBufferGetHeight(first)
              })
        else { return nil }

        let referenceIndex = frames.count / 2
        let referenceBuffer = frames[referenceIndex]
        let reference = CIImage(cvPixelBuffer: referenceBuffer)
        let maximumTranslation = max(reference.extent.width, reference.extent.height) * 0.08
        var aligned: [CIImage] = [reference]
        var residuals: [Double] = []
        var rejected: [Int] = []

        for (index, frame) in frames.enumerated() where index != referenceIndex {
            do {
                let handler = TargetedImageRequestHandler(source: referenceBuffer, target: frame)
                let observation = try await handler.perform(TrackTranslationalImageRegistrationRequest())
                let transform = observation.alignmentTransform
                let translation = hypot(transform.tx, transform.ty)
                let registered = observation
                    .applyTransform(to: CIImage(cvPixelBuffer: frame).clampedToExtent())
                    .cropped(to: reference.extent)
                let residual = try meanAbsoluteDifference(reference, registered)

                guard observation.confidence >= 0.25,
                      translation <= maximumTranslation,
                      residual <= 0.12 else {
                    rejected.append(index)
                    continue
                }
                aligned.append(registered)
                residuals.append(residual)
            } catch {
                rejected.append(index)
            }
        }

        let residual = residuals.isEmpty ? 0 : residuals.reduce(0, +) / Double(residuals.count)
        let alignment = CameraBurstAlignmentMetadata(
            referenceFrameIndex: referenceIndex,
            alignedFrameCount: aligned.count,
            rejectedFrameIndices: rejected,
            meanResidualPixels: residual * 255,
            ghostingRejected: aligned.count < 2
        )
        guard aligned.count >= 2 else {
            return CameraBurstMergeResult(
                image: reference,
                alignment: alignment,
                decision: CameraBurstMergeDecision(
                    accepted: false,
                    outputPipeline: .nativeFallback,
                    reason: .motionOrGhosting,
                    detail: "No second frame passed registration and ghosting gates."
                )
            )
        }

        return CameraBurstMergeResult(
            image: average(aligned).cropped(to: reference.extent),
            alignment: alignment,
            decision: CameraBurstMergeDecision(
                accepted: true,
                outputPipeline: .shotGuideBurst,
                reason: .none,
                detail: "Merged \(aligned.count) registered frames."
            )
        )
    }

    private func meanAbsoluteDifference(_ lhs: CIImage, _ rhs: CIImage) throws -> Double {
        let difference = lhs
            .applyingFilter("CIDifferenceBlendMode", parameters: [kCIInputBackgroundImageKey: rhs])
            .applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: lhs.extent)])
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(
            difference,
            toBitmap: &pixel,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: colorSpace
        )
        return (Double(pixel[0]) + Double(pixel[1]) + Double(pixel[2])) / (3 * 255)
    }

    private func average(_ images: [CIImage]) -> CIImage {
        let weight = CGFloat(1) / CGFloat(images.count)
        let weightedImages = images.map { weighted($0, by: weight) }
        return weightedImages.dropFirst().reduce(weightedImages[0]) { partial, image in
                image.applyingFilter(
                    "CIAdditionCompositing",
                    parameters: [kCIInputBackgroundImageKey: partial]
                )
            }
    }

    private func weighted(_ image: CIImage, by weight: CGFloat) -> CIImage {
        image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: weight, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: weight, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: weight, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: weight)
        ])
    }
}

/// Objective metrics used by the internal quality lab. Higher is better for
/// SNR, MTF50, dynamic range, and blind preference; lower is better for the
/// remaining error metrics.
struct CameraQualityMetrics: Codable, Equatable {
    var snr: Double?
    var mtf50: Double?
    var dynamicRangeStops: Double?
    var deltaE2000: Double?
    var ghostingScore: Double?
    var temporalFlicker: Double?
    var droppedFrameRate: Double?
    var blindPreference: Double?
}

struct CameraQualityGateResult: Codable, Equatable {
    var passed: Bool
    var reasons: [String]
}

struct CameraQualityAdoptionGate: Codable, Equatable {
    var minimumBlindPreference: Double = 0.60
    var maximumRegressionFraction: Double = 0.05

    func evaluate(candidate: CameraQualityMetrics, baseline: CameraQualityMetrics) -> CameraQualityGateResult {
        var reasons: [String] = []
        func checkHigher(_ name: String, _ candidate: Double?, _ baseline: Double?) {
            guard let candidate, let baseline, baseline > 0 else { return }
            if candidate < baseline * (1 - maximumRegressionFraction) { reasons.append("\(name)_regressed") }
        }
        func checkLower(_ name: String, _ candidate: Double?, _ baseline: Double?) {
            guard let candidate, let baseline, baseline > 0 else { return }
            if candidate > baseline * (1 + maximumRegressionFraction) { reasons.append("\(name)_regressed") }
        }
        checkHigher("snr", candidate.snr, baseline.snr)
        checkHigher("mtf50", candidate.mtf50, baseline.mtf50)
        checkHigher("dynamic_range", candidate.dynamicRangeStops, baseline.dynamicRangeStops)
        checkLower("delta_e", candidate.deltaE2000, baseline.deltaE2000)
        checkLower("ghosting", candidate.ghostingScore, baseline.ghostingScore)
        checkLower("temporal_flicker", candidate.temporalFlicker, baseline.temporalFlicker)
        checkLower("dropped_frames", candidate.droppedFrameRate, baseline.droppedFrameRate)
        if let preference = candidate.blindPreference, preference < minimumBlindPreference {
            reasons.append("blind_preference_below_gate")
        }
        return CameraQualityGateResult(passed: reasons.isEmpty, reasons: reasons)
    }
}

enum FrameProcessingError: LocalizedError {
    case invalidPixelBuffer
    case unableToCreateImage
    case unableToRender

    var errorDescription: String? {
        switch self {
        case .invalidPixelBuffer:
            return "The camera pixel buffer has no valid dimensions."
        case .unableToCreateImage:
            return "The camera pixel buffer could not be represented as a CIImage."
        case .unableToRender:
            return "The processed image could not be rendered to the requested pixel buffer."
        }
    }
}

/// A small, synchronous contract suitable for invocation from the camera
/// sample-buffer queue. Implementations must not write to the input buffer.
protocol FrameProcessor: AnyObject {
    func process(
        pixelBuffer: CVPixelBuffer,
        depthPixelBuffer: CVPixelBuffer?,
        options: CameraProcessingOptions
    ) throws -> FrameProcessingResult

    func render(
        _ result: FrameProcessingResult,
        to outputPixelBuffer: CVPixelBuffer
    ) throws
}

/// Core Image portrait renderer backed by the depth and matte buffers that
/// AVFoundation exposes on supported devices. The input image is never
/// mutated; callers can keep the native encoded photo as a fallback.
final class DepthBokehRenderer {
    private let context: CIContext

    init(context: CIContext = CIContext(options: [.cacheIntermediates: false])) {
        self.context = context
    }

    func render(
        image: CIImage,
        depthPixelBuffer: CVPixelBuffer,
        portraitEffectsMattePixelBuffer: CVPixelBuffer? = nil,
        radius: Double = 4
    ) -> CIImage? {
        let depth = normalizedMask(CIImage(cvPixelBuffer: depthPixelBuffer), to: image.extent)
        guard let depth, !depth.extent.isEmpty else { return nil }

        var mask = depth
        if let mattePixelBuffer = portraitEffectsMattePixelBuffer {
            let matte = normalizedMask(
                CIImage(cvPixelBuffer: mattePixelBuffer),
                to: image.extent
            )?.applyingFilter("CIColorInvert")
            if let matte {
                mask = matte.applyingFilter("CIMultiplyCompositing", parameters: [
                    kCIInputBackgroundImageKey: mask
                ]).cropped(to: image.extent)
            }
        }

        let blur = CIFilter(name: "CIMaskedVariableBlur")
        blur?.setValue(image, forKey: kCIInputImageKey)
        blur?.setValue(mask, forKey: "inputMask")
        blur?.setValue(min(max(radius, 0), 24), forKey: kCIInputRadiusKey)
        return blur?.outputImage?.cropped(to: image.extent)
    }

    /// Convenience path for payloads persisted by `PhotoCapturePayload`.
    /// Data is expected to contain an image representation of the auxiliary
    /// map (PNG/HEIF/TIFF), never private sensor-register data.
    func render(
        imageData: Data,
        depthData: Data?,
        portraitEffectsMatteData: Data? = nil,
        radius: Double = 4
    ) -> Data? {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let depthData,
              let depthSource = CGImageSourceCreateWithData(depthData as CFData, nil),
              let depthImage = CGImageSourceCreateImageAtIndex(depthSource, 0, nil),
              let depthBuffer = makePixelBuffer(from: depthImage),
              let rendered = render(
                  image: CIImage(cgImage: image),
                  depthPixelBuffer: depthBuffer,
                  portraitEffectsMattePixelBuffer: portraitEffectsMatteData.flatMap {
                      guard let matteSource = CGImageSourceCreateWithData($0 as CFData, nil),
                            let matteImage = CGImageSourceCreateImageAtIndex(matteSource, 0, nil)
                      else { return nil }
                      return makePixelBuffer(from: matteImage)
                  },
                  radius: radius
              ),
              let outputImage = context.createCGImage(rendered, from: rendered.extent) else {
            return nil
        }

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            UTType.heic.identifier as CFString,
            1,
            nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, outputImage,
                                   [kCGImageDestinationLossyCompressionQuality: 1.0] as CFDictionary)  // PHOTOQ1101 (user: no compression)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    private func normalizedMask(_ image: CIImage, to extent: CGRect) -> CIImage? {
        guard !image.extent.isEmpty else { return nil }
        let scaled = image
            .oriented(.up)
            .transformed(by: CGAffineTransform(
                scaleX: extent.width / max(image.extent.width, 1),
                y: extent.height / max(image.extent.height, 1)
            ))
            .cropped(to: extent)
        return scaled.applyingFilter("CIColorControls", parameters: [
            kCIInputSaturationKey: 0,
            kCIInputContrastKey: 1.2
        ])
    }

    private func makePixelBuffer(from image: CGImage) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            image.width,
            image.height,
            kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
            &buffer
        )
        guard status == kCVReturnSuccess, let buffer else { return nil }
        context.render(
            CIImage(cgImage: image),
            to: buffer,
            bounds: CGRect(x: 0, y: 0, width: image.width, height: image.height),
            colorSpace: CGColorSpaceCreateDeviceGray()
        )
        return buffer
    }
}

/// Public-API Core Image processing. It is intentionally conservative: it
/// applies local tone and color operations, and only uses depth when the caller
/// already has a permitted depth buffer. It does not acquire camera frames.
final class CameraFrameProcessor: FrameProcessor {
    private let context: CIContext
    private let qualityRenderer: CameraQualityRenderer

    init(
        context: CIContext = CIContext(options: [.cacheIntermediates: false]),
        qualityRenderer: CameraQualityRenderer = .shared
    ) {
        self.context = context
        self.qualityRenderer = qualityRenderer
    }

    func process(
        pixelBuffer: CVPixelBuffer,
        depthPixelBuffer: CVPixelBuffer? = nil,
        options: CameraProcessingOptions = CameraProcessingOptions()
    ) throws -> FrameProcessingResult {
        try process(
            pixelBuffer: pixelBuffer,
            depthPixelBuffer: depthPixelBuffer,
            options: options,
            frameWindow: nil
        )
    }

    func process(
        pixelBuffer: CVPixelBuffer,
        depthPixelBuffer: CVPixelBuffer? = nil,
        options: CameraProcessingOptions = CameraProcessingOptions(),
        frameWindow: CameraProcessingFrameWindow?
    ) throws -> FrameProcessingResult {
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        guard width > 0, height > 0 else { throw FrameProcessingError.invalidPixelBuffer }

        let input = CIImage(cvPixelBuffer: pixelBuffer)
        guard !input.extent.isEmpty else { throw FrameProcessingError.unableToCreateImage }

        let decision = CameraQualityPolicy.decision(requested: options.quality)
        if options.pipeline == .nativeFallback || decision.requiresNativeFallback {
            let fallbackReason: CameraProcessingFallbackReason = options.fallbackReason != .none
                ? options.fallbackReason
                : (decision.memoryPressure ? .memoryPressure
                    : (decision.thermalState == "critical" ? .thermalPressure : .processingFailure))
            let metadata = FrameProcessingMetadata(
                inputWidth: width,
                inputHeight: height,
                decision: decision,
                appliedFeatures: [],
                portraitDepthApplied: false,
                pipeline: .nativeFallback,
                fallbackReason: fallbackReason,
                qualityDecision: .native(outputColor: .displayP3SDR8Full)
            )
            return FrameProcessingResult(image: input, metadata: metadata)
        }
        let qualityContext = CameraProcessingQualityContext(
            noiseProfile: options.noiseProfile,
            qualityPlan: options.qualityPlan,
            thermal: options.thermal == .nominal ? nil : options.thermal,
            motionScore: options.motionScore,
            frameWindow: frameWindow,
            ghostConfidence: options.ghostConfidence,
            occlusionConfidence: options.occlusionConfidence
        )
        let resolvedQuality = CameraQualityProcessingBridge.resolve(
            source: input,
            context: qualityContext
        )
        let baseResult = try qualityRenderer.process(
            input,
            options: CameraQualityRenderOptions(
                quality: decision.effective.renderQuality,
                style: .natural,
                automaticAdjustment: options.automaticAdjustment,
                hdrLikeTone: options.hdrLikeTone,
                lowLightRecovery: options.lowLightRecovery
            ),
            colorContract: .displayP3SDR,
            noiseProfile: resolvedQuality?.noiseProfile,
            qualityPlan: resolvedQuality?.qualityPlan,
            thermal: resolvedQuality?.thermal ?? .nominal,
            motionScore: resolvedQuality?.motionScore,
            frameWindow: resolvedQuality?.frameWindow ?? [],
            ghostConfidence: resolvedQuality?.ghostConfidence ?? 1,
            occlusionConfidence: resolvedQuality?.occlusionConfidence ?? 1
        )
        let qualityDecision = resolvedQuality.map {
            CameraQualityProcessingBridge.correctedDecision(baseResult.decision, for: $0)
        } ?? baseResult.decision
        var image = baseResult.image
        var appliedFeatures = baseResult.appliedFeatures

        var portraitDepthApplied = false
        if options.portraitDepth,
           decision.shouldUsePortraitDepth,
           (resolvedQuality == nil || qualityDecision.appliedLevel != .q0),
           let depthPixelBuffer,
           let portraitImage = applyPortraitDepth(to: image, depthPixelBuffer: depthPixelBuffer) {
            image = portraitImage
            portraitDepthApplied = true
            appliedFeatures.append("shotguide_portrait_depth")
        }

        let styleResult = try qualityRenderer.process(
            image,
            options: CameraQualityRenderOptions(
                quality: decision.effective.renderQuality,
                style: options.style.renderStyle
            ),
            colorContract: .displayP3SDR
        )
        image = styleResult.image
        appliedFeatures.append(contentsOf: styleResult.appliedFeatures)

        let metadata = FrameProcessingMetadata(
            inputWidth: width,
            inputHeight: height,
            decision: decision,
            appliedFeatures: appliedFeatures,
            portraitDepthApplied: portraitDepthApplied,
            pipeline: options.pipeline,
            fallbackReason: CameraQualityProcessingBridge.metadataFallbackReason(
                existing: options.fallbackReason,
                decision: qualityDecision,
                context: resolvedQuality
            ),
            qualityDecision: qualityDecision
        )
        return FrameProcessingResult(image: image, metadata: metadata)
    }

    func render(
        _ result: FrameProcessingResult,
        to outputPixelBuffer: CVPixelBuffer
    ) throws {
        guard CVPixelBufferGetWidth(outputPixelBuffer) > 0,
              CVPixelBufferGetHeight(outputPixelBuffer) > 0 else {
            throw FrameProcessingError.unableToRender
        }

        let bounds = CGRect(
            x: 0,
            y: 0,
            width: CVPixelBufferGetWidth(outputPixelBuffer),
            height: CVPixelBufferGetHeight(outputPixelBuffer)
        )
        try SharedCameraLUTRenderer.shared.render(
            result.image,
            to: outputPixelBuffer,
            bounds: bounds,
            colorContract: .displayP3SDR
        )
    }

    private func applyPortraitDepth(
        to image: CIImage,
        depthPixelBuffer: CVPixelBuffer
    ) -> CIImage? {
        return DepthBokehRenderer(context: context).render(
            image: image,
            depthPixelBuffer: depthPixelBuffer,
            radius: 4
        )
    }
}

private extension CameraProcessingQuality {
    var renderQuality: CameraRenderQuality {
        switch self {
        case .economy: .economy
        case .balanced: .balanced
        case .enhanced: .enhanced
        case .maximum: .maximum
        }
    }
}

private extension CameraProcessingStyle {
    var renderStyle: CameraRenderStyle {
        switch self {
        case .natural: .natural
        case .warm: .warm
        case .cool: .cool
        case .highContrast: .highContrast
        case .monochrome: .monochrome
        }
    }
}
