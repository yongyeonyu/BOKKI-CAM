import CameraContracts
import CameraMediaProcessing
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum TelephotoPanoramaExpansionOutcome: String, Codable, Equatable, Sendable {
    case expanded
    case referenceOnly
    case unavailable
}

public enum TelephotoPanoramaExpansionDisposition: String, Codable, Equatable, Sendable {
    case transferred
    case rejected
}

public enum TelephotoPanoramaExpansionRing: String, Codable, Equatable, Sendable {
    case telephotoCore
    case wideMiddleRing
    case ultraWideOuterRing
}

public enum TelephotoPanoramaExpansionRejectionReason: String, Codable, Equatable, Sendable {
    case missingRole
    case unsupportedRole
    case duplicateRole
    case missingOriginal
    case invalidDimensions
    case invalidInputBytes
    case invalidTimestamp
    case timestampSkew
    case missingOrientation
    case orientationMismatch
    case missingCalibration
    case invalidCalibrationVersion
    case invalidCalibrationGeometry
    case missingMeasurement
    case lowAlignmentConfidence
    case excessiveSeamResidual
    case excessiveOcclusion
    case excessiveMotion
    case excessiveHighlight
    case excessiveParallax
    case excessiveEdgeDistortion
    case memoryLimitExceeded
    case outputLimitExceeded
    case outputNotLargerThanReference
    case missingReference
    case renderFailed

    public var diagnosticMessage: String {
        switch self {
        case .missingRole: "telephoto_reference_or_auxiliary_role_missing"
        case .unsupportedRole: "role_not_supported_by_telephoto_expansion"
        case .duplicateRole: "duplicate_rear_role"
        case .missingOriginal: "original_data_missing"
        case .invalidDimensions: "invalid_source_dimensions"
        case .invalidInputBytes: "input_memory_limit_exceeded"
        case .invalidTimestamp: "capture_timestamp_invalid"
        case .timestampSkew: "capture_timestamp_skew"
        case .missingOrientation: "orientation_snapshot_missing"
        case .orientationMismatch: "orientation_epoch_mismatch"
        case .missingCalibration: "lens_calibration_missing"
        case .invalidCalibrationVersion: "lens_calibration_version_invalid"
        case .invalidCalibrationGeometry: "lens_calibration_geometry_invalid"
        case .missingMeasurement: "image_registration_measurement_missing"
        case .lowAlignmentConfidence: "alignment_confidence_low"
        case .excessiveSeamResidual: "seam_residual_high"
        case .excessiveOcclusion: "occlusion_rejected"
        case .excessiveMotion: "motion_rejected"
        case .excessiveHighlight: "highlight_rejected"
        case .excessiveParallax: "registration_parallax_rejected"
        case .excessiveEdgeDistortion: "edge_distortion_rejected"
        case .memoryLimitExceeded: "working_memory_limit_exceeded"
        case .outputLimitExceeded: "output_size_limit_exceeded"
        case .outputNotLargerThanReference: "output_not_larger_than_reference"
        case .missingReference: "telephoto_reference_missing"
        case .renderFailed: "render_failed_reference_only"
        }
    }
}

/// Evidence produced by the image-registration pass. Callers should obtain it
/// through `makeRequest`; it is deliberately not given a perfect default.
public struct TelephotoPanoramaExpansionEvidence: Codable, Equatable, Sendable {
    public let alignmentConfidence: Double
    public let detailConfidence: Double
    public let seamResidual: Double
    public let occlusionScore: Double
    public let motionScore: Double
    public let highlightFraction: Double
    public let registrationOffsetPixels: Int
    public let registrationOffsetX: Double
    public let registrationOffsetY: Double
    public let isMeasured: Bool

    private enum CodingKeys: String, CodingKey {
        case alignmentConfidence
        case detailConfidence
        case seamResidual
        case occlusionScore
        case motionScore
        case highlightFraction
        case registrationOffsetPixels
        case registrationOffsetX
        case registrationOffsetY
        case isMeasured
    }

    public init(
        alignmentConfidence: Double,
        detailConfidence: Double,
        seamResidual: Double,
        occlusionScore: Double,
        motionScore: Double,
        highlightFraction: Double,
        registrationOffsetPixels: Int,
        registrationOffsetX: Double = 0,
        registrationOffsetY: Double = 0,
        isMeasured: Bool = false
    ) {
        self.alignmentConfidence = Self.clamp(alignmentConfidence)
        self.detailConfidence = Self.clamp(detailConfidence)
        self.seamResidual = Self.clamp(seamResidual)
        self.occlusionScore = Self.clamp(occlusionScore)
        self.motionScore = Self.clamp(motionScore)
        self.highlightFraction = Self.clamp(highlightFraction)
        self.registrationOffsetPixels = max(0, registrationOffsetPixels)
        self.registrationOffsetX = Self.clampSigned(registrationOffsetX)
        self.registrationOffsetY = Self.clampSigned(registrationOffsetY)
        self.isMeasured = isMeasured
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            alignmentConfidence: try values.decodeIfPresent(Double.self, forKey: .alignmentConfidence) ?? 0,
            detailConfidence: try values.decodeIfPresent(Double.self, forKey: .detailConfidence) ?? 0,
            seamResidual: try values.decodeIfPresent(Double.self, forKey: .seamResidual) ?? 0,
            occlusionScore: try values.decodeIfPresent(Double.self, forKey: .occlusionScore) ?? 0,
            motionScore: try values.decodeIfPresent(Double.self, forKey: .motionScore) ?? 0,
            highlightFraction: try values.decodeIfPresent(Double.self, forKey: .highlightFraction) ?? 0,
            registrationOffsetPixels: try values.decodeIfPresent(Int.self, forKey: .registrationOffsetPixels) ?? 0,
            registrationOffsetX: try values.decodeIfPresent(Double.self, forKey: .registrationOffsetX) ?? 0,
            registrationOffsetY: try values.decodeIfPresent(Double.self, forKey: .registrationOffsetY) ?? 0,
            isMeasured: try values.decodeIfPresent(Bool.self, forKey: .isMeasured) ?? false
        )
    }

    fileprivate init(measuredFrom values: Values) {
        self.init(
            alignmentConfidence: values.alignmentConfidence,
            detailConfidence: values.detailConfidence,
            seamResidual: values.seamResidual,
            occlusionScore: values.occlusionScore,
            motionScore: values.motionScore,
            highlightFraction: values.highlightFraction,
            registrationOffsetPixels: values.registrationOffsetPixels,
            registrationOffsetX: values.registrationOffsetX,
            registrationOffsetY: values.registrationOffsetY,
            isMeasured: true
        )
    }

    fileprivate struct Values {
        let alignmentConfidence: Double
        let detailConfidence: Double
        let seamResidual: Double
        let occlusionScore: Double
        let motionScore: Double
        let highlightFraction: Double
        let registrationOffsetPixels: Int
        let registrationOffsetX: Double
        let registrationOffsetY: Double
    }

    fileprivate func rejectionReason(using policy: TelephotoPanoramaExpansionPolicy) -> TelephotoPanoramaExpansionRejectionReason? {
        guard isMeasured else { return .missingMeasurement }
        if seamResidual > policy.maximumSeamResidual { return .excessiveSeamResidual }
        if occlusionScore > policy.maximumOcclusionScore { return .excessiveOcclusion }
        if motionScore > policy.maximumMotionScore { return .excessiveMotion }
        if highlightFraction > policy.maximumHighlightFraction { return .excessiveHighlight }
        if registrationOffsetPixels > policy.maximumRegistrationOffsetPixels { return .excessiveParallax }
        if alignmentConfidence < policy.minimumAlignmentConfidence || detailConfidence < policy.minimumDetailConfidence {
            return .lowAlignmentConfidence
        }
        return nil
    }

    private static func clamp(_ value: Double) -> Double {
        value.isFinite ? min(max(value, 0), 1) : 0
    }

    private static func clampSigned(_ value: Double) -> Double {
        value.isFinite ? min(max(value, -1), 1) : 0
    }
}

public struct TelephotoPanoramaExpansionPolicy: Codable, Equatable, Sendable {
    public let maximumStagedFrames: Int
    public let maximumInputBytes: Int
    public let maximumWorkingBytes: Int
    public let maximumOutputBytes: Int
    public let maximumOutputPixels: Int64
    public let requestedExpansionScale: Double
    public let maximumExpansionScale: Double
    public let maximumPresentationSkewNanoseconds: Int64
    public let maximumRegistrationSearchPixels: Int
    public let maximumRegistrationOffsetPixels: Int
    public let minimumAlignmentConfidence: Double
    public let minimumDetailConfidence: Double
    public let maximumSeamResidual: Double
    public let maximumOcclusionScore: Double
    public let maximumMotionScore: Double
    public let maximumHighlightFraction: Double
    public let maximumEdgeDistortion: Double
    public let edgeCropFraction: Double

    public init(
        maximumStagedFrames: Int = 3,
        maximumInputBytes: Int = 48_000_000,
        maximumWorkingBytes: Int = 96_000_000,
        maximumOutputBytes: Int = 24_000_000,
        maximumOutputPixels: Int64 = 16_000_000,
        requestedExpansionScale: Double = 2,
        maximumExpansionScale: Double = 2,
        maximumPresentationSkewNanoseconds: Int64 = 50_000_000,
        maximumRegistrationSearchPixels: Int = 16,
        maximumRegistrationOffsetPixels: Int = 6,
        minimumAlignmentConfidence: Double = 0.55,
        minimumDetailConfidence: Double = 0.16,
        maximumSeamResidual: Double = 0.30,
        maximumOcclusionScore: Double = 0.30,
        maximumMotionScore: Double = 0.30,
        maximumHighlightFraction: Double = 0.16,
        maximumEdgeDistortion: Double = 0.35,
        edgeCropFraction: Double = 0.04
    ) {
        self.maximumStagedFrames = min(max(maximumStagedFrames, 1), 3)
        self.maximumInputBytes = max(1, maximumInputBytes)
        self.maximumWorkingBytes = max(1, maximumWorkingBytes)
        self.maximumOutputBytes = max(1, maximumOutputBytes)
        self.maximumOutputPixels = max(1, maximumOutputPixels)
        let boundedMaximumScale = Self.boundedScale(maximumExpansionScale)
        self.maximumExpansionScale = boundedMaximumScale
        self.requestedExpansionScale = min(
            Self.boundedScale(requestedExpansionScale),
            boundedMaximumScale
        )
        self.maximumPresentationSkewNanoseconds = max(0, maximumPresentationSkewNanoseconds)
        self.maximumRegistrationSearchPixels = min(max(maximumRegistrationSearchPixels, 1), 32)
        self.maximumRegistrationOffsetPixels = min(
            max(maximumRegistrationOffsetPixels, 0),
            self.maximumRegistrationSearchPixels
        )
        self.minimumAlignmentConfidence = Self.clamp(minimumAlignmentConfidence)
        self.minimumDetailConfidence = Self.clamp(minimumDetailConfidence)
        self.maximumSeamResidual = Self.clamp(maximumSeamResidual)
        self.maximumOcclusionScore = Self.clamp(maximumOcclusionScore)
        self.maximumMotionScore = Self.clamp(maximumMotionScore)
        self.maximumHighlightFraction = Self.clamp(maximumHighlightFraction)
        self.maximumEdgeDistortion = Self.clamp(maximumEdgeDistortion)
        self.edgeCropFraction = min(max(edgeCropFraction.isFinite ? edgeCropFraction : 0.04, 0), 0.12)
    }

    public static let `default` = TelephotoPanoramaExpansionPolicy()

    private static func clamp(_ value: Double) -> Double {
        value.isFinite ? min(max(value, 0), 1) : 0
    }

    private static func boundedScale(_ value: Double) -> Double {
        value.isFinite ? min(max(value, 1), 3) : 1
    }
}

public struct TelephotoPanoramaExpansionFrame: Codable, Equatable, Sendable {
    public let assetID: String
    public let role: MultiCameraRole
    public let presentationTimestamp: CaptureClock
    public let hostTimestamp: CaptureClock
    public let dimensions: MultiPhotoDimensions
    public let orientationResolution: CameraOrientationResolution?
    public let hasOriginalData: Bool
    public let originalByteCount: Int
    public let evidence: TelephotoPanoramaExpansionEvidence?

    public init(
        assetID: String,
        role: MultiCameraRole,
        presentationTimestamp: CaptureClock,
        hostTimestamp: CaptureClock,
        dimensions: MultiPhotoDimensions,
        orientationResolution: CameraOrientationResolution?,
        hasOriginalData: Bool,
        originalByteCount: Int = 0,
        evidence: TelephotoPanoramaExpansionEvidence? = nil
    ) {
        self.assetID = assetID
        self.role = role
        self.presentationTimestamp = presentationTimestamp
        self.hostTimestamp = hostTimestamp
        self.dimensions = dimensions
        self.orientationResolution = orientationResolution
        self.hasOriginalData = hasOriginalData
        self.originalByteCount = max(0, originalByteCount)
        self.evidence = evidence
    }
}

public struct TelephotoPanoramaExpansionRequest: Codable, Equatable, Sendable {
    public let frames: [TelephotoPanoramaExpansionFrame]
    public let calibration: MultiPhotoCalibrationProfile?
    public let policy: TelephotoPanoramaExpansionPolicy

    public init(
        frames: [TelephotoPanoramaExpansionFrame],
        calibration: MultiPhotoCalibrationProfile?,
        policy: TelephotoPanoramaExpansionPolicy = .default
    ) {
        self.frames = frames
        self.calibration = calibration
        self.policy = policy
    }
}

public struct TelephotoPanoramaExpansionTransfer: Codable, Equatable, Sendable {
    public let role: MultiCameraRole
    public let sourceAssetID: String?
    public let ring: TelephotoPanoramaExpansionRing
    public let disposition: TelephotoPanoramaExpansionDisposition
    public let confidence: Double
    public let transferWeight: Double
    public let sourceRegion: String
    public let rejectionReason: TelephotoPanoramaExpansionRejectionReason?
    public let measuredOffsetPixels: Int
    public let measuredOffsetX: Double
    public let measuredOffsetY: Double

    private enum CodingKeys: String, CodingKey {
        case role
        case sourceAssetID
        case ring
        case disposition
        case confidence
        case transferWeight
        case sourceRegion
        case rejectionReason
        case measuredOffsetPixels
        case measuredOffsetX
        case measuredOffsetY
    }

    fileprivate init(
        role: MultiCameraRole,
        sourceAssetID: String?,
        ring: TelephotoPanoramaExpansionRing,
        disposition: TelephotoPanoramaExpansionDisposition,
        confidence: Double,
        transferWeight: Double,
        sourceRegion: String,
        rejectionReason: TelephotoPanoramaExpansionRejectionReason? = nil,
        measuredOffsetPixels: Int = 0,
        measuredOffsetX: Double = 0,
        measuredOffsetY: Double = 0
    ) {
        self.role = role
        self.sourceAssetID = sourceAssetID
        self.ring = ring
        self.disposition = disposition
        self.confidence = Self.clamp(confidence)
        self.transferWeight = min(max(transferWeight.isFinite ? transferWeight : 0, 0), 0.78)
        self.sourceRegion = sourceRegion
        self.rejectionReason = rejectionReason
        self.measuredOffsetPixels = max(0, measuredOffsetPixels)
        self.measuredOffsetX = Self.clampSigned(measuredOffsetX)
        self.measuredOffsetY = Self.clampSigned(measuredOffsetY)
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            role: try values.decode(MultiCameraRole.self, forKey: .role),
            sourceAssetID: try values.decodeIfPresent(String.self, forKey: .sourceAssetID),
            ring: try values.decode(TelephotoPanoramaExpansionRing.self, forKey: .ring),
            disposition: try values.decode(TelephotoPanoramaExpansionDisposition.self, forKey: .disposition),
            confidence: try values.decodeIfPresent(Double.self, forKey: .confidence) ?? 0,
            transferWeight: try values.decodeIfPresent(Double.self, forKey: .transferWeight) ?? 0,
            sourceRegion: try values.decodeIfPresent(String.self, forKey: .sourceRegion) ?? "",
            rejectionReason: try values.decodeIfPresent(
                TelephotoPanoramaExpansionRejectionReason.self,
                forKey: .rejectionReason
            ),
            measuredOffsetPixels: try values.decodeIfPresent(Int.self, forKey: .measuredOffsetPixels) ?? 0,
            measuredOffsetX: try values.decodeIfPresent(Double.self, forKey: .measuredOffsetX) ?? 0,
            measuredOffsetY: try values.decodeIfPresent(Double.self, forKey: .measuredOffsetY) ?? 0
        )
    }

    private static func clamp(_ value: Double) -> Double {
        value.isFinite ? min(max(value, 0), 1) : 0
    }

    private static func clampSigned(_ value: Double) -> Double {
        value.isFinite ? min(max(value, -1), 1) : 0
    }
}

public struct TelephotoPanoramaExpansionProvenance: Codable, Equatable, Sendable {
    public let algorithmVersion: String
    public let appliedOutcome: TelephotoPanoramaExpansionOutcome
    public let fallbackReason: String?
    public let targetFOV: MultiPhotoCompositionFOV
    public let referenceRole: MultiCameraRole
    public let sourceAssetIDs: [String]
    public let expandedRoles: [MultiCameraRole]
    public let rejectedRoles: [MultiCameraRole]
    public let unsupportedRoles: [MultiCameraRole]
    public let transfers: [TelephotoPanoramaExpansionTransfer]
    public let calibrationVersion: String?
    public let referenceDimensions: MultiPhotoDimensions?
    public let outputDimensions: MultiPhotoDimensions?
    public let cropRect: MultiPhotoNormalizedRect
    public let outputScale: Double
    public let originalAssetsPreserved: Bool
    public let generatedPixelRatio: Double
    public let sourceMaskPolicy: String
    public let generatedPixelPolicy: String

    fileprivate init(
        plan: TelephotoPanoramaExpansionPlan,
        appliedOutcome: TelephotoPanoramaExpansionOutcome? = nil,
        fallbackReason: String? = nil,
        generatedPixelRatio: Double = 0
    ) {
        self.algorithmVersion = TelephotoPanoramaExpansionCore.algorithmVersion
        self.appliedOutcome = appliedOutcome ?? plan.outcome
        self.fallbackReason = fallbackReason ?? plan.fallbackReason
        self.targetFOV = .telephoto
        self.referenceRole = .backTelephoto
        self.sourceAssetIDs = plan.sourceAssetIDs
        self.expandedRoles = plan.transfers
            .filter { $0.disposition == .transferred }
            .map(\.role)
        self.rejectedRoles = plan.transfers
            .filter { $0.disposition == .rejected }
            .map(\.role)
        self.unsupportedRoles = plan.unsupportedRoles
        self.transfers = plan.transfers
        self.calibrationVersion = plan.calibrationVersion
        self.referenceDimensions = plan.referenceDimensions
        self.outputDimensions = plan.outputDimensions
        self.cropRect = plan.cropRect
        self.outputScale = plan.outputScale
        self.originalAssetsPreserved = plan.originalAssetsPreserved
        self.generatedPixelRatio = min(max(generatedPixelRatio.isFinite ? generatedPixelRatio : 0, 0), 1)
        self.sourceMaskPolicy = "telephoto:central-core-preserved;wide:middle-ring;ultraWide:outer-ring"
        self.generatedPixelPolicy = "none;geometry-resampling-only;no-inpainting"
    }

    public var manifestRecord: MultiPhotoFusionProvenance {
        MultiPhotoFusionProvenance(
            algorithmVersion: algorithmVersion,
            appliedOutcome: appliedOutcome.rawValue,
            fallbackReason: fallbackReason,
            targetFOV: targetFOV,
            referenceRole: referenceRole,
            sourceAssetIDs: sourceAssetIDs,
            transferredRoles: expandedRoles,
            rejectedRoles: rejectedRoles,
            unsupportedRoles: unsupportedRoles,
            transfers: transfers.map {
                MultiPhotoFusionTransferProvenance(
                    role: $0.role,
                    sourceAssetID: $0.sourceAssetID,
                    disposition: $0.disposition.rawValue,
                    confidence: $0.confidence,
                    transferWeight: $0.transferWeight,
                    sourceRegion: $0.sourceRegion,
                    rejectionReason: $0.rejectionReason?.rawValue
                )
            },
            calibrationVersion: calibrationVersion,
            referenceDimensions: referenceDimensions,
            outputDimensions: outputDimensions,
            outputScale: outputScale,
            originalAssetsPreserved: originalAssetsPreserved,
            generatedPixelRatio: generatedPixelRatio,
            sourceMaskPolicy: "\(sourceMaskPolicy);generated:\(generatedPixelPolicy)"
        )
    }
}

public struct TelephotoPanoramaExpansionPlan: Codable, Equatable, Sendable {
    public let outcome: TelephotoPanoramaExpansionOutcome
    public let referenceRole: MultiCameraRole
    public let targetFOV: MultiPhotoCompositionFOV
    public let referenceAssetID: String?
    public let sourceAssetIDs: [String]
    public let transfers: [TelephotoPanoramaExpansionTransfer]
    public let referenceDimensions: MultiPhotoDimensions?
    public let outputDimensions: MultiPhotoDimensions?
    public let cropRect: MultiPhotoNormalizedRect
    public let calibrationVersion: String?
    public let fallbackReason: String?
    public let outputScale: Double
    public let estimatedPeakBytes: Int
    public let originalAssetsPreserved: Bool
    public let unsupportedRoles: [MultiCameraRole]

    public var canProduceDerivedImage: Bool {
        outcome == .expanded && transfers.contains { $0.disposition == .transferred }
    }

    public var provenance: TelephotoPanoramaExpansionProvenance {
        TelephotoPanoramaExpansionProvenance(plan: self)
    }

    fileprivate init(
        outcome: TelephotoPanoramaExpansionOutcome,
        referenceAssetID: String?,
        sourceAssetIDs: [String],
        transfers: [TelephotoPanoramaExpansionTransfer],
        referenceDimensions: MultiPhotoDimensions?,
        outputDimensions: MultiPhotoDimensions?,
        cropRect: MultiPhotoNormalizedRect,
        calibrationVersion: String?,
        fallbackReason: String?,
        outputScale: Double,
        estimatedPeakBytes: Int,
        originalAssetsPreserved: Bool,
        unsupportedRoles: [MultiCameraRole]
    ) {
        self.outcome = outcome
        self.referenceRole = .backTelephoto
        self.targetFOV = .telephoto
        self.referenceAssetID = referenceAssetID
        self.sourceAssetIDs = sourceAssetIDs
        self.transfers = transfers
        self.referenceDimensions = referenceDimensions
        self.outputDimensions = outputDimensions
        self.cropRect = cropRect
        self.calibrationVersion = calibrationVersion
        self.fallbackReason = fallbackReason
        self.outputScale = outputScale
        self.estimatedPeakBytes = max(0, estimatedPeakBytes)
        self.originalAssetsPreserved = originalAssetsPreserved
        self.unsupportedRoles = unsupportedRoles
    }
}

public struct TelephotoPanoramaExpansionResult: Sendable {
    public let data: Data
    public let isDerived: Bool
    public let plan: TelephotoPanoramaExpansionPlan
    public let provenance: TelephotoPanoramaExpansionProvenance
    public let asset: MultiPhotoCompositionAsset?
    public let fallbackReason: String?

    fileprivate init(
        data: Data,
        isDerived: Bool,
        plan: TelephotoPanoramaExpansionPlan,
        asset: MultiPhotoCompositionAsset?,
        fallbackReason: String?,
        generatedPixelRatio: Double = 0
    ) {
        self.data = data
        self.isDerived = isDerived
        self.plan = plan
        self.provenance = TelephotoPanoramaExpansionProvenance(
            plan: plan,
            appliedOutcome: isDerived ? .expanded : .referenceOnly,
            fallbackReason: fallbackReason,
            generatedPixelRatio: generatedPixelRatio
        )
        self.asset = asset
        self.fallbackReason = fallbackReason
    }
}

public final class TelephotoPanoramaExpansionCore: @unchecked Sendable {
    public static let algorithmVersion = "shotguide.rear3.telephoto-panorama-expansion.v1"

    private static let supportedRoles: [MultiCameraRole] = [
        .backTelephoto,
        .backWide,
        .backUltraWide
    ]
    private static let auxiliaryRoles: [MultiCameraRole] = [.backWide, .backUltraWide]
    private static let measurementWidth = 96
    private static let measurementHeight = 72
    private static let measurementColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let radialUndistortionKernel = CIKernel(source: """
        kernel vec4 radialUndistort(sampler image, vec2 center, float radius, vec4 coefficients) {
            vec2 normalized = (samplerCoord(image) - center) / radius;
            float radiusSquared = dot(normalized, normalized);
            float radiusFourth = radiusSquared * radiusSquared;
            float factor = 1.0
                + coefficients.x * radiusSquared
                + coefficients.y * radiusFourth
                + coefficients.z * radiusFourth * radiusSquared;
            return sample(image, center + normalized * radius * factor);
        }
        """)

    private struct Raster {
        let width: Int
        let height: Int
        let luminance: [Double]
        let alpha: [Double]
        let highlightFraction: Double
        let gradientEnergy: Double
    }

    private struct Registration {
        let residual: Double
        let highResidualFraction: Double
        let seamResidual: Double
        let sampleCount: Int
    }

    private let context: CIContext

    public init(context: CIContext? = nil) {
        self.context = context ?? CIContext(options: [.cacheIntermediates: false])
    }

    /// Builds a request and measures auxiliary images by real image registration.
    /// No synthetic success evidence is inserted when decoding or registration
    /// fails; those frames remain ineligible for transfer.
    public func makeRequest(
        take: MultiPhotoTake,
        dataByAssetID: [String: Data],
        calibration: MultiPhotoCalibrationProfile?,
        policy: TelephotoPanoramaExpansionPolicy = .default
    ) -> TelephotoPanoramaExpansionRequest {
        let dimensionsByRole = take.plan.resolution?.appliedByRole ?? [:]
        let telephotoData = take.assets.first(where: { $0.role == .backTelephoto }).flatMap {
            dataByAssetID[$0.id]
        }
        let measurementCanvas = CGRect(
            x: 0,
            y: 0,
            width: Self.measurementWidth,
            height: Self.measurementHeight
        )
        let measurementOutputScale = min(
            policy.requestedExpansionScale,
            policy.maximumExpansionScale
        )
        let referenceRaster: Raster? = {
            guard let telephotoData,
                  let telephotoCalibration = calibration?.calibration(for: .backTelephoto) else {
                return nil
            }
            return measurementRaster(
                data: telephotoData,
                calibration: telephotoCalibration,
                role: .backTelephoto,
                targetZoomFactor: telephotoCalibration.zoomFactor,
                outputScale: measurementOutputScale,
                canvas: measurementCanvas
            )
        }()
        let measuredByAssetID: [String: TelephotoPanoramaExpansionEvidence] = take.assets.reduce(into: [:]) { result, asset in
            guard asset.role == .backWide || asset.role == .backUltraWide,
                  let data = dataByAssetID[asset.id],
                  let lensCalibration = calibration?.calibration(for: asset.role),
                  let referenceRaster,
                  let candidateRaster = measurementRaster(
                      data: data,
                      calibration: lensCalibration,
                      role: asset.role,
                      targetZoomFactor: calibration?.calibration(for: .backTelephoto)?.zoomFactor ?? 1,
                      outputScale: measurementOutputScale,
                      canvas: measurementCanvas
                  ),
                  let values = measure(
                      reference: referenceRaster,
                      candidate: candidateRaster,
                      policy: policy
                  ) else {
                return
            }
            result[asset.id] = TelephotoPanoramaExpansionEvidence(measuredFrom: values)
        }

        var frames: [TelephotoPanoramaExpansionFrame] = []
        frames.reserveCapacity(take.assets.count)
        for asset in take.assets {
            let decodedImageDimensions = dataByAssetID[asset.id].flatMap {
                self.decodedDimensions(data: $0)
            }
            let dimensions = dimensionsByRole[asset.role]
                ?? decodedImageDimensions
                ?? MultiPhotoDimensions(width: 0, height: 0)
            frames.append(TelephotoPanoramaExpansionFrame(
                assetID: asset.id,
                role: asset.role,
                presentationTimestamp: asset.captureTimestamp,
                hostTimestamp: asset.hostTimestamp,
                dimensions: dimensions,
                orientationResolution: asset.orientationResolution,
                hasOriginalData: dataByAssetID[asset.id] != nil,
                originalByteCount: dataByAssetID[asset.id]?.count ?? 0,
                evidence: measuredByAssetID[asset.id]
            ))
        }
        return TelephotoPanoramaExpansionRequest(
            frames: frames,
            calibration: calibration,
            policy: policy
        )
    }

    public func makePlan(_ request: TelephotoPanoramaExpansionRequest) -> TelephotoPanoramaExpansionPlan {
        let grouped = Dictionary(grouping: request.frames, by: \.role)
        let sourceAssetIDs = request.frames.map(\.assetID)
        let unsupportedRoles = request.frames
            .map(\.role)
            .filter { !Self.supportedRoles.contains($0) }
        let reference = grouped[.backTelephoto]?.first
        let inputBytes = request.frames.reduce(0) { partial, frame in
            partial > Int.max - frame.originalByteCount ? Int.max : partial + frame.originalByteCount
        }
        let outputScale = requestedOutputScale(
            request: request,
            reference: reference,
            inputBytes: inputBytes
        )
        let cropRect = makeCropRect(policy: request.policy)
        let outputDimensions = outputDimensions(
            reference: reference?.dimensions,
            scale: outputScale,
            cropRect: cropRect
        )
        let preserved = Self.supportedRoles.allSatisfy {
            grouped[$0]?.count == 1 && grouped[$0]?.first?.hasOriginalData == true
        }
        let estimatedPeakBytes = safeAdding(inputBytes, estimatedBitmapBytes(for: outputDimensions))

        guard let reference else {
            return plan(
                outcome: .unavailable,
                reference: nil,
                sourceAssetIDs: sourceAssetIDs,
                transfers: [],
                outputDimensions: nil,
                cropRect: cropRect,
                calibration: request.calibration,
                fallbackReason: TelephotoPanoramaExpansionRejectionReason.missingReference.diagnosticMessage,
                outputScale: outputScale,
                estimatedPeakBytes: estimatedPeakBytes,
                originalAssetsPreserved: preserved,
                unsupportedRoles: unsupportedRoles
            )
        }

        let globalReferenceReason = referenceReason(
            reference: reference,
            grouped: grouped,
            calibration: request.calibration,
            inputBytes: inputBytes,
            request: request
        )
        if let globalReferenceReason {
            return plan(
                outcome: .referenceOnly,
                reference: reference,
                sourceAssetIDs: sourceAssetIDs,
                transfers: [],
                outputDimensions: outputDimensions,
                cropRect: cropRect,
                calibration: request.calibration,
                fallbackReason: globalReferenceReason.diagnosticMessage,
                outputScale: outputScale,
                estimatedPeakBytes: estimatedPeakBytes,
                originalAssetsPreserved: preserved,
                unsupportedRoles: unsupportedRoles
            )
        }
        if outputDimensions == nil
            || (outputDimensions?.pixelCount ?? 0) > request.policy.maximumOutputPixels
            || (outputDimensions?.pixelCount ?? 0) <= reference.dimensions.pixelCount
            || estimatedPeakBytes > request.policy.maximumWorkingBytes {
            let reason: TelephotoPanoramaExpansionRejectionReason =
                (outputDimensions?.pixelCount ?? 0) <= reference.dimensions.pixelCount
                    ? .outputNotLargerThanReference
                    : .memoryLimitExceeded
            return plan(
                outcome: .referenceOnly,
                reference: reference,
                sourceAssetIDs: sourceAssetIDs,
                transfers: [],
                outputDimensions: outputDimensions,
                cropRect: cropRect,
                calibration: request.calibration,
                fallbackReason: reason.diagnosticMessage,
                outputScale: outputScale,
                estimatedPeakBytes: estimatedPeakBytes,
                originalAssetsPreserved: preserved,
                unsupportedRoles: unsupportedRoles
            )
        }

        var transfers: [TelephotoPanoramaExpansionTransfer] = []
        for role in Self.auxiliaryRoles {
            let candidates = grouped[role, default: []]
            let ring = ring(for: role)
            guard let frame = candidates.first else {
                transfers.append(transfer(
                    role: role,
                    sourceAssetID: nil,
                    ring: ring,
                    disposition: .rejected,
                    confidence: 0,
                    transferWeight: 0,
                    rejectionReason: .missingRole
                ))
                continue
            }
            let reason = auxiliaryReason(
                frame: frame,
                candidates: candidates,
                reference: reference,
                calibration: request.calibration,
                request: request
            )
            let confidence = frame.evidence?.alignmentConfidence ?? 0
            if let reason {
                transfers.append(transfer(
                    role: role,
                    sourceAssetID: frame.assetID,
                    ring: ring,
                    disposition: .rejected,
                    confidence: confidence,
                    transferWeight: 0,
                    rejectionReason: reason,
                    measuredOffsetPixels: frame.evidence?.registrationOffsetPixels ?? 0,
                    measuredOffsetX: frame.evidence?.registrationOffsetX ?? 0,
                    measuredOffsetY: frame.evidence?.registrationOffsetY ?? 0
                ))
            } else {
                transfers.append(transfer(
                    role: role,
                    sourceAssetID: frame.assetID,
                    ring: ring,
                    disposition: .transferred,
                    confidence: confidence,
                    transferWeight: transferWeight(for: role, confidence: confidence),
                    rejectionReason: nil,
                    measuredOffsetPixels: frame.evidence?.registrationOffsetPixels ?? 0,
                    measuredOffsetX: frame.evidence?.registrationOffsetX ?? 0,
                    measuredOffsetY: frame.evidence?.registrationOffsetY ?? 0
                ))
            }
        }

        let hasTransfer = transfers.contains { $0.disposition == .transferred }
        let fallbackReason: String?
        if !unsupportedRoles.isEmpty {
            fallbackReason = TelephotoPanoramaExpansionRejectionReason.unsupportedRole.diagnosticMessage
        } else if hasTransfer {
            fallbackReason = nil
        } else {
            fallbackReason = transfers
                .first(where: { $0.disposition == .rejected && $0.rejectionReason != .missingRole })?
                .rejectionReason?.diagnosticMessage
                ?? TelephotoPanoramaExpansionRejectionReason.missingRole.diagnosticMessage
        }
        return plan(
            outcome: hasTransfer ? .expanded : .referenceOnly,
            reference: reference,
            sourceAssetIDs: sourceAssetIDs,
            transfers: transfers,
            outputDimensions: outputDimensions,
            cropRect: cropRect,
            calibration: request.calibration,
            fallbackReason: fallbackReason,
            outputScale: outputScale,
            estimatedPeakBytes: estimatedPeakBytes,
            originalAssetsPreserved: preserved,
            unsupportedRoles: unsupportedRoles
        )
    }

    public func process(
        take: MultiPhotoTake,
        dataByAssetID: [String: Data],
        calibration: MultiPhotoCalibrationProfile?,
        policy: TelephotoPanoramaExpansionPolicy = .default,
        outputFormat: MultiPhotoOutputFormat = .heif
    ) throws -> TelephotoPanoramaExpansionResult {
        let request = makeRequest(
            take: take,
            dataByAssetID: dataByAssetID,
            calibration: calibration,
            policy: policy
        )
        let plan = makePlan(request)
        guard let referenceAssetID = plan.referenceAssetID,
              let referenceData = dataByAssetID[referenceAssetID] else {
            throw TelephotoPanoramaExpansionError.referenceUnavailable
        }
        guard plan.canProduceDerivedImage,
              let calibration,
              let outputDimensions = plan.outputDimensions else {
            return result(
                data: referenceData,
                isDerived: false,
                plan: plan,
                fallbackReason: plan.fallbackReason
            )
        }
        let inputBytes = dataByAssetID.values.reduce(0) { partial, data in
            partial > Int.max - data.count ? Int.max : partial + data.count
        }
        guard inputBytes <= policy.maximumInputBytes else {
            return result(
                data: referenceData,
                isDerived: false,
                plan: plan,
                fallbackReason: TelephotoPanoramaExpansionRejectionReason.invalidInputBytes.diagnosticMessage
            )
        }
        guard outputDimensions.pixelCount <= policy.maximumOutputPixels,
              plan.estimatedPeakBytes <= policy.maximumWorkingBytes else {
            return result(
                data: referenceData,
                isDerived: false,
                plan: plan,
                fallbackReason: TelephotoPanoramaExpansionRejectionReason.memoryLimitExceeded.diagnosticMessage
            )
        }

        do {
            let data = try render(
                plan: plan,
                calibration: calibration,
                dataByAssetID: dataByAssetID,
                outputDimensions: outputDimensions,
                outputFormat: outputFormat
            )
            guard data.count <= policy.maximumOutputBytes else {
                return result(
                    data: referenceData,
                    isDerived: false,
                    plan: plan,
                    fallbackReason: TelephotoPanoramaExpansionRejectionReason.outputLimitExceeded.diagnosticMessage
                )
            }
            let confidences = plan.transfers
                .filter { $0.disposition == .transferred }
                .map(\.confidence)
            let confidence = confidences.min() ?? 0
            let asset = MultiPhotoCompositionAsset(
                id: "rear3-telephoto-panorama-expansion-\(take.takeID)",
                sourceAssetIDs: plan.sourceAssetIDs,
                targetFOV: .telephoto,
                referenceRole: .backTelephoto,
                calibrationVersion: calibration.version,
                dimensions: outputDimensions,
                cropRect: plan.cropRect,
                registrationResidualPixels: (1 - confidence) * 2,
                confidence: confidence,
                byteCount: data.count
            )
            return result(
                data: data,
                isDerived: true,
                plan: plan,
                asset: asset,
                fallbackReason: nil
            )
        } catch {
            return result(
                data: referenceData,
                isDerived: false,
                plan: plan,
                fallbackReason: TelephotoPanoramaExpansionRejectionReason.renderFailed.diagnosticMessage
            )
        }
    }

    private func measure(
        reference: Raster,
        candidate: Raster,
        policy: TelephotoPanoramaExpansionPolicy
    ) -> TelephotoPanoramaExpansionEvidence.Values? {
        guard reference.width == candidate.width,
              reference.height == candidate.height else { return nil }
        let search = policy.maximumRegistrationSearchPixels
        var best: (registration: Registration, offsetX: Int, offsetY: Int)?
        for offsetY in -search ... search {
            for offsetX in -search ... search {
                guard let registration = registration(
                    reference: reference,
                    candidate: candidate,
                    offsetX: offsetX,
                    offsetY: offsetY
                ) else { continue }
                if best == nil || registration.residual < best!.registration.residual {
                    best = (registration, offsetX, offsetY)
                }
            }
        }
        guard let best else { return nil }
        let zero = registration(
            reference: reference,
            candidate: candidate,
            offsetX: 0,
            offsetY: 0
        ) ?? best.registration
        let offset = max(abs(best.offsetX), abs(best.offsetY))
        let offsetFraction = Double(offset) / Double(max(reference.width, reference.height))
        let alignment = clamp(
            1
                - best.registration.residual * 2.5
                - Double(best.registration.highResidualFraction) * 0.45
                - offsetFraction * 0.45
        )
        let detail = clamp(
            min(1, candidate.gradientEnergy / 0.035) * 0.55
                + min(1, candidate.gradientEnergy / max(reference.gradientEnergy * 0.30, 0.006)) * 0.45
        )
        let motion = clamp(
            max(0, zero.residual - best.registration.residual) * 2.5
                + best.registration.highResidualFraction * 0.35
        )
        return TelephotoPanoramaExpansionEvidence.Values(
            alignmentConfidence: alignment,
            detailConfidence: detail,
            seamResidual: best.registration.seamResidual,
            occlusionScore: min(1, best.registration.highResidualFraction * 1.8),
            motionScore: motion,
            highlightFraction: candidate.highlightFraction,
            registrationOffsetPixels: offset,
            registrationOffsetX: Double(best.offsetX) / Double(max(reference.width, 1)),
            registrationOffsetY: Double(best.offsetY) / Double(max(reference.height, 1))
        )
    }

    private func registration(
        reference: Raster,
        candidate: Raster,
        offsetX: Int,
        offsetY: Int
    ) -> Registration? {
        var referenceTotal = 0.0
        var candidateTotal = 0.0
        var sampleCount = 0
        for y in 0 ..< reference.height {
            let candidateY = y + offsetY
            guard candidateY >= 0, candidateY < candidate.height else { continue }
            for x in 0 ..< reference.width {
                let candidateX = x + offsetX
                guard candidateX >= 0, candidateX < candidate.width else { continue }
                let referenceIndex = y * reference.width + x
                let candidateIndex = candidateY * candidate.width + candidateX
                guard reference.alpha[referenceIndex] > 0.15,
                      candidate.alpha[candidateIndex] > 0.15 else { continue }
                referenceTotal += reference.luminance[referenceIndex]
                candidateTotal += candidate.luminance[candidateIndex]
                sampleCount += 1
            }
        }
        let minimumSamples = max(24, reference.width * reference.height / 20)
        guard sampleCount >= minimumSamples else { return nil }
        let referenceMean = referenceTotal / Double(sampleCount)
        let candidateMean = candidateTotal / Double(sampleCount)
        let gain = min(max(referenceMean / max(candidateMean, 0.04), 0.55), 1.8)
        var residualTotal = 0.0
        var highResidualCount = 0
        var seamResidualTotal = 0.0
        var seamSampleCount = 0
        for y in 0 ..< reference.height {
            let candidateY = y + offsetY
            guard candidateY >= 0, candidateY < candidate.height else { continue }
            for x in 0 ..< reference.width {
                let candidateX = x + offsetX
                guard candidateX >= 0, candidateX < candidate.width else { continue }
                let referenceIndex = y * reference.width + x
                let candidateIndex = candidateY * candidate.width + candidateX
                guard reference.alpha[referenceIndex] > 0.15,
                      candidate.alpha[candidateIndex] > 0.15 else { continue }
                let adjustedCandidate = min(1, candidate.luminance[candidateIndex] * gain)
                let residual = abs(reference.luminance[referenceIndex] - adjustedCandidate)
                residualTotal += residual
                if residual > 0.18 { highResidualCount += 1 }
                let normalizedX = Double(x) / Double(max(reference.width - 1, 1))
                if abs(normalizedX - 0.28) < 0.06 || abs(normalizedX - 0.72) < 0.06 {
                    seamResidualTotal += residual
                    seamSampleCount += 1
                }
            }
        }
        return Registration(
            residual: residualTotal / Double(sampleCount),
            highResidualFraction: Double(highResidualCount) / Double(sampleCount),
            seamResidual: seamSampleCount == 0 ? 1 : seamResidualTotal / Double(seamSampleCount),
            sampleCount: sampleCount
        )
    }

    private func measurementRaster(
        data: Data,
        calibration: MultiPhotoLensCalibration,
        role: MultiCameraRole,
        targetZoomFactor: Double,
        outputScale: Double,
        canvas: CGRect
    ) -> Raster? {
        guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]) else {
            return nil
        }
        let extent = image.extent
        guard extent.width > 0, extent.height > 0 else { return nil }
        let transformed = project(
            undistorted(image, calibration: calibration),
            calibration: calibration,
            role: role,
            targetZoomFactor: targetZoomFactor,
            outputScale: outputScale,
            canvas: canvas
        )
        var bitmap = [UInt8](repeating: 0, count: Self.measurementWidth * Self.measurementHeight * 4)
        context.render(
            transformed,
            toBitmap: &bitmap,
            rowBytes: Self.measurementWidth * 4,
            bounds: canvas,
            format: .RGBA8,
            colorSpace: Self.measurementColorSpace
        )
        var luminance = [Double](repeating: 0, count: Self.measurementWidth * Self.measurementHeight)
        var alpha = [Double](repeating: 0, count: Self.measurementWidth * Self.measurementHeight)
        var highlightCount = 0
        var supportedCount = 0
        for index in 0 ..< luminance.count {
            let byteIndex = index * 4
            let red = Double(bitmap[byteIndex]) / 255
            let green = Double(bitmap[byteIndex + 1]) / 255
            let blue = Double(bitmap[byteIndex + 2]) / 255
            let pixelAlpha = Double(bitmap[byteIndex + 3]) / 255
            luminance[index] = 0.2126 * red + 0.7152 * green + 0.0722 * blue
            alpha[index] = pixelAlpha
            if pixelAlpha > 0.15 {
                supportedCount += 1
                if red >= 0.98 || green >= 0.98 || blue >= 0.98 { highlightCount += 1 }
            }
        }
        var gradientTotal = 0.0
        var gradientSamples = 0
        if Self.measurementWidth >= 3, Self.measurementHeight >= 3 {
            for y in 1 ..< Self.measurementHeight - 1 {
                for x in 1 ..< Self.measurementWidth - 1 {
                    let index = y * Self.measurementWidth + x
                    guard alpha[index] > 0.15 else { continue }
                    gradientTotal += (
                        abs(luminance[index + 1] - luminance[index - 1])
                            + abs(luminance[index + Self.measurementWidth] - luminance[index - Self.measurementWidth])
                    ) * 0.5
                    gradientSamples += 1
                }
            }
        }
        return Raster(
            width: Self.measurementWidth,
            height: Self.measurementHeight,
            luminance: luminance,
            alpha: alpha,
            highlightFraction: supportedCount == 0 ? 1 : Double(highlightCount) / Double(supportedCount),
            gradientEnergy: gradientSamples == 0 ? 0 : gradientTotal / Double(gradientSamples)
        )
    }

    private func decodedDimensions(data: Data) -> MultiPhotoDimensions? {
        guard let image = CIImage(data: data), image.extent.width > 0, image.extent.height > 0 else {
            return nil
        }
        return MultiPhotoDimensions(
            width: max(1, Int(image.extent.width.rounded())),
            height: max(1, Int(image.extent.height.rounded()))
        )
    }

    private func referenceReason(
        reference: TelephotoPanoramaExpansionFrame,
        grouped: [MultiCameraRole: [TelephotoPanoramaExpansionFrame]],
        calibration: MultiPhotoCalibrationProfile?,
        inputBytes: Int,
        request: TelephotoPanoramaExpansionRequest
    ) -> TelephotoPanoramaExpansionRejectionReason? {
        if request.frames.count > request.policy.maximumStagedFrames { return .memoryLimitExceeded }
        if inputBytes > request.policy.maximumInputBytes { return .invalidInputBytes }
        if grouped[.backTelephoto, default: []].count != 1 { return .duplicateRole }
        if !reference.hasOriginalData { return .missingOriginal }
        if reference.originalByteCount > request.policy.maximumInputBytes { return .invalidInputBytes }
        if reference.dimensions.width <= 0 || reference.dimensions.height <= 0 { return .invalidDimensions }
        if reference.presentationTimestamp.nanoseconds < 0 || reference.hostTimestamp.nanoseconds < 0 {
            return .invalidTimestamp
        }
        guard reference.orientationResolution != nil else { return .missingOrientation }
        guard let calibration else { return .missingCalibration }
        guard validCalibrationVersion(calibration.version) else { return .invalidCalibrationVersion }
        guard let telephotoCalibration = calibration.calibration(for: .backTelephoto),
              validCalibration(telephotoCalibration) else { return .invalidCalibrationGeometry }
        return nil
    }

    private func auxiliaryReason(
        frame: TelephotoPanoramaExpansionFrame,
        candidates: [TelephotoPanoramaExpansionFrame],
        reference: TelephotoPanoramaExpansionFrame,
        calibration: MultiPhotoCalibrationProfile?,
        request: TelephotoPanoramaExpansionRequest
    ) -> TelephotoPanoramaExpansionRejectionReason? {
        if candidates.count > 1 { return .duplicateRole }
        if !frame.hasOriginalData { return .missingOriginal }
        if frame.originalByteCount > request.policy.maximumInputBytes { return .invalidInputBytes }
        if frame.dimensions.width <= 0 || frame.dimensions.height <= 0 { return .invalidDimensions }
        if frame.presentationTimestamp.nanoseconds < 0 || frame.hostTimestamp.nanoseconds < 0 {
            return .invalidTimestamp
        }
        if distance(frame.presentationTimestamp.nanoseconds, reference.presentationTimestamp.nanoseconds)
            > request.policy.maximumPresentationSkewNanoseconds
            || distance(frame.hostTimestamp.nanoseconds, reference.hostTimestamp.nanoseconds)
            > request.policy.maximumPresentationSkewNanoseconds {
            return .timestampSkew
        }
        guard let orientation = frame.orientationResolution,
              let referenceOrientation = reference.orientationResolution else {
            return .missingOrientation
        }
        if orientation.orientationEpoch != referenceOrientation.orientationEpoch
            || orientation.canvas != referenceOrientation.canvas
            || orientation.mirror != referenceOrientation.mirror
            || orientation.physicalOrientation != referenceOrientation.physicalOrientation
            || abs(orientation.captureRotationDegrees - referenceOrientation.captureRotationDegrees) > 0.01 {
            return .orientationMismatch
        }
        guard let calibration,
              validCalibrationVersion(calibration.version),
              let lensCalibration = calibration.calibration(for: frame.role),
              validCalibration(lensCalibration) else {
            return .missingCalibration
        }
        guard let telephotoCalibration = calibration.calibration(for: .backTelephoto),
              lensCalibration.zoomFactor < telephotoCalibration.zoomFactor else {
            return .invalidCalibrationGeometry
        }
        let edgeDistortion = lensCalibration.intrinsic.distortionCoefficients
            .map { abs($0) }
            .max() ?? 0
        if edgeDistortion > request.policy.maximumEdgeDistortion {
            return .excessiveEdgeDistortion
        }
        if frame.role == .backUltraWide,
           let wideCalibration = calibration.calibration(for: .backWide),
           lensCalibration.zoomFactor >= wideCalibration.zoomFactor {
            return .invalidCalibrationGeometry
        }
        guard let evidence = frame.evidence else { return .missingMeasurement }
        return evidence.rejectionReason(using: request.policy)
    }

    private func validCalibrationVersion(_ version: String) -> Bool {
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed != "baseline-v1"
    }

    private func validCalibration(_ calibration: MultiPhotoLensCalibration) -> Bool {
        guard calibration.zoomFactor.isFinite, calibration.zoomFactor > 0,
              calibration.scale.isFinite, calibration.scale > 0,
              calibration.intrinsic.focalLengthX.isFinite, calibration.intrinsic.focalLengthX > 0,
              calibration.intrinsic.focalLengthY.isFinite, calibration.intrinsic.focalLengthY > 0,
              calibration.intrinsic.principalPointX.isFinite,
              calibration.intrinsic.principalPointY.isFinite,
              calibration.intrinsic.principalPointX >= 0,
              calibration.intrinsic.principalPointX <= 1,
              calibration.intrinsic.principalPointY >= 0,
              calibration.intrinsic.principalPointY <= 1,
              calibration.extrinsicTransform.matrix.count == 16,
              calibration.extrinsicTransform.matrix.allSatisfy(\.isFinite) else {
            return false
        }
        return calibration.intrinsic.distortionCoefficients.allSatisfy(\.isFinite)
    }

    private func requestedOutputScale(
        request: TelephotoPanoramaExpansionRequest,
        reference: TelephotoPanoramaExpansionFrame?,
        inputBytes: Int
    ) -> Double {
        guard let reference,
              reference.dimensions.width > 0,
              reference.dimensions.height > 0 else {
            return request.policy.requestedExpansionScale
        }
        let telephotoZoom = request.calibration?.calibration(for: .backTelephoto)?.zoomFactor ?? 1
        let auxiliaryZooms = Self.auxiliaryRoles.compactMap {
            request.calibration?.calibration(for: $0)?.zoomFactor
        }
        let lensScale = auxiliaryZooms.map { telephotoZoom / max($0, 0.001) }.max() ?? 1
        let requested = min(request.policy.requestedExpansionScale, max(1, lensScale))
        let pixels = Double(reference.dimensions.pixelCount)
        let pixelScale = sqrt(Double(request.policy.maximumOutputPixels) / max(pixels, 1))
        let remainingWorkingBytes = inputBytes >= request.policy.maximumWorkingBytes
            ? 1
            : request.policy.maximumWorkingBytes - inputBytes
        let memoryScale = sqrt(
            Double(remainingWorkingBytes) / max(pixels * 4, 1)
        )
        return min(
            request.policy.maximumExpansionScale,
            max(0.1, min(requested, pixelScale, memoryScale))
        )
    }

    private func makeCropRect(policy: TelephotoPanoramaExpansionPolicy) -> MultiPhotoNormalizedRect {
        let edge = policy.edgeCropFraction
        return MultiPhotoNormalizedRect(
            x: edge,
            y: edge,
            width: 1 - edge * 2,
            height: 1 - edge * 2
        )
    }

    private func outputDimensions(
        reference: MultiPhotoDimensions?,
        scale: Double,
        cropRect: MultiPhotoNormalizedRect
    ) -> MultiPhotoDimensions? {
        guard let reference, reference.width > 0, reference.height > 0 else { return reference }
        let width = Double(reference.width) * max(scale, 0.1) * cropRect.width
        let height = Double(reference.height) * max(scale, 0.1) * cropRect.height
        guard width.isFinite, height.isFinite else { return nil }
        return MultiPhotoDimensions(width: max(1, Int(width.rounded())), height: max(1, Int(height.rounded())))
    }

    private func estimatedBitmapBytes(for dimensions: MultiPhotoDimensions?) -> Int {
        guard let dimensions else { return 0 }
        let pixels = dimensions.pixelCount
        guard pixels <= Int64(Int.max / 4) else { return Int.max }
        return Int(pixels) * 4
    }

    private func safeAdding(_ lhs: Int, _ rhs: Int) -> Int {
        let result = lhs.addingReportingOverflow(rhs)
        return result.overflow ? Int.max : result.partialValue
    }

    private func distance(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let subtraction = lhs.subtractingReportingOverflow(rhs)
        if subtraction.overflow { return Int64.max }
        let value = subtraction.partialValue
        if value == Int64.min { return Int64.max }
        return abs(value)
    }

    private func plan(
        outcome: TelephotoPanoramaExpansionOutcome,
        reference: TelephotoPanoramaExpansionFrame?,
        sourceAssetIDs: [String],
        transfers: [TelephotoPanoramaExpansionTransfer],
        outputDimensions: MultiPhotoDimensions?,
        cropRect: MultiPhotoNormalizedRect,
        calibration: MultiPhotoCalibrationProfile?,
        fallbackReason: String?,
        outputScale: Double,
        estimatedPeakBytes: Int,
        originalAssetsPreserved: Bool,
        unsupportedRoles: [MultiCameraRole]
    ) -> TelephotoPanoramaExpansionPlan {
        TelephotoPanoramaExpansionPlan(
            outcome: outcome,
            referenceAssetID: reference?.assetID,
            sourceAssetIDs: sourceAssetIDs,
            transfers: transfers,
            referenceDimensions: reference?.dimensions,
            outputDimensions: outputDimensions,
            cropRect: cropRect,
            calibrationVersion: calibration?.version,
            fallbackReason: fallbackReason,
            outputScale: outputScale,
            estimatedPeakBytes: estimatedPeakBytes,
            originalAssetsPreserved: originalAssetsPreserved,
            unsupportedRoles: unsupportedRoles
        )
    }

    private func transfer(
        role: MultiCameraRole,
        sourceAssetID: String?,
        ring: TelephotoPanoramaExpansionRing,
        disposition: TelephotoPanoramaExpansionDisposition,
        confidence: Double,
        transferWeight: Double,
        rejectionReason: TelephotoPanoramaExpansionRejectionReason?,
        measuredOffsetPixels: Int = 0,
        measuredOffsetX: Double = 0,
        measuredOffsetY: Double = 0
    ) -> TelephotoPanoramaExpansionTransfer {
        TelephotoPanoramaExpansionTransfer(
            role: role,
            sourceAssetID: sourceAssetID,
            ring: ring,
            disposition: disposition,
            confidence: confidence,
            transferWeight: transferWeight,
            sourceRegion: ring.rawValue,
            rejectionReason: rejectionReason,
            measuredOffsetPixels: measuredOffsetPixels,
            measuredOffsetX: measuredOffsetX,
            measuredOffsetY: measuredOffsetY
        )
    }

    private func ring(for role: MultiCameraRole) -> TelephotoPanoramaExpansionRing {
        role == .backWide ? .wideMiddleRing : .ultraWideOuterRing
    }

    private func transferWeight(for role: MultiCameraRole, confidence: Double) -> Double {
        let maximum = role == .backWide ? 0.52 : 0.36
        return min(maximum, max(0, confidence) * maximum)
    }

    private func result(
        data: Data,
        isDerived: Bool,
        plan: TelephotoPanoramaExpansionPlan,
        asset: MultiPhotoCompositionAsset? = nil,
        fallbackReason: String?
    ) -> TelephotoPanoramaExpansionResult {
        TelephotoPanoramaExpansionResult(
            data: data,
            isDerived: isDerived,
            plan: plan,
            asset: asset,
            fallbackReason: fallbackReason
        )
    }

    private func render(
        plan: TelephotoPanoramaExpansionPlan,
        calibration: MultiPhotoCalibrationProfile,
        dataByAssetID: [String: Data],
        outputDimensions: MultiPhotoDimensions,
        outputFormat: MultiPhotoOutputFormat
    ) throws -> Data {
        guard let referenceAssetID = plan.referenceAssetID,
              let referenceData = dataByAssetID[referenceAssetID],
              let referenceImage = CIImage(data: referenceData, options: [.applyOrientationProperty: true]),
              let telephotoCalibration = calibration.calibration(for: .backTelephoto) else {
            throw TelephotoPanoramaExpansionError.referenceUnavailable
        }
        let fullCanvasWidth = CGFloat(outputDimensions.width) / CGFloat(max(plan.cropRect.width, 0.1))
        let fullCanvasHeight = CGFloat(outputDimensions.height) / CGFloat(max(plan.cropRect.height, 0.1))
        let canvas = CGRect(x: 0, y: 0, width: fullCanvasWidth, height: fullCanvasHeight)
        guard !canvas.isEmpty else { throw TelephotoPanoramaExpansionError.invalidOutputDimensions }
        let outputScale = max(plan.outputScale, 1)
        let transferredRoles = plan.transfers
            .filter { $0.disposition == .transferred }
            .map(\.role)
        guard !transferredRoles.isEmpty else { throw TelephotoPanoramaExpansionError.noAuxiliarySource }

        var composite: CIImage?
        if let ultraWide = plan.transfers.first(where: {
            $0.role == .backUltraWide && $0.disposition == .transferred
        }),
           let assetID = ultraWide.sourceAssetID,
           let data = dataByAssetID[assetID],
           let image = CIImage(data: data, options: [.applyOrientationProperty: true]),
           let lensCalibration = calibration.calibration(for: .backUltraWide) {
            composite = project(
                undistorted(image, calibration: lensCalibration),
                calibration: lensCalibration,
                role: .backUltraWide,
                targetZoomFactor: telephotoCalibration.zoomFactor,
                outputScale: outputScale,
                canvas: canvas,
                correctionX: -ultraWide.measuredOffsetX,
                correctionY: -ultraWide.measuredOffsetY
            )
        }
        if let wide = plan.transfers.first(where: {
            $0.role == .backWide && $0.disposition == .transferred
        }),
           let assetID = wide.sourceAssetID,
           let data = dataByAssetID[assetID],
           let image = CIImage(data: data, options: [.applyOrientationProperty: true]),
           let lensCalibration = calibration.calibration(for: .backWide) {
            let projected = project(
                undistorted(image, calibration: lensCalibration),
                calibration: lensCalibration,
                role: .backWide,
                targetZoomFactor: telephotoCalibration.zoomFactor,
                outputScale: outputScale,
                canvas: canvas,
                correctionX: -wide.measuredOffsetX,
                correctionY: -wide.measuredOffsetY
            )
            let mask = ringMask(
                canvas: canvas,
                innerRadius: transferredRoles.contains(.backUltraWide) ? 0.34 : 0.18,
                outerRadius: transferredRoles.contains(.backUltraWide) ? 0.78 : 1,
                confidence: wide.confidence
            )
            composite = try blend(
                foreground: projected,
                background: composite ?? CIImage(color: .black).cropped(to: canvas),
                mask: mask,
                canvas: canvas
            )
        }
        let projectedTelephoto = project(
            undistorted(referenceImage, calibration: telephotoCalibration),
            calibration: telephotoCalibration,
            role: .backTelephoto,
            targetZoomFactor: telephotoCalibration.zoomFactor,
            outputScale: outputScale,
            canvas: canvas,
            correctionX: 0,
            correctionY: 0
        )
        let telephotoMask = centralMask(for: projectedTelephoto, canvas: canvas)
        composite = try blend(
            foreground: projectedTelephoto,
            background: composite ?? CIImage(color: .black).cropped(to: canvas),
            mask: telephotoMask,
            canvas: canvas
        )

        let crop = CGRect(
            x: canvas.width * CGFloat(plan.cropRect.x),
            y: canvas.height * CGFloat(plan.cropRect.y),
            width: canvas.width * CGFloat(plan.cropRect.width),
            height: canvas.height * CGFloat(plan.cropRect.height)
        ).intersection(canvas)
        guard !crop.isNull, !crop.isEmpty,
              let composite else { throw TelephotoPanoramaExpansionError.renderFailed }
        let output = composite
            .cropped(to: crop)
            .transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
        guard let rendered = context.createCGImage(output, from: CGRect(origin: .zero, size: crop.size)) else {
            throw TelephotoPanoramaExpansionError.renderFailed
        }
        return try encode(rendered, format: outputFormat)
    }

    private func blend(
        foreground: CIImage,
        background: CIImage,
        mask: CIImage,
        canvas: CGRect
    ) throws -> CIImage {
        guard let filter = CIFilter(name: "CIBlendWithMask") else {
            throw TelephotoPanoramaExpansionError.renderFailed
        }
        filter.setValue(foreground, forKey: kCIInputImageKey)
        filter.setValue(background, forKey: kCIInputBackgroundImageKey)
        filter.setValue(mask, forKey: "inputMaskImage")
        guard let output = filter.outputImage else {
            throw TelephotoPanoramaExpansionError.renderFailed
        }
        return output.cropped(to: canvas)
    }

    private func project(
        _ image: CIImage,
        calibration: MultiPhotoLensCalibration,
        role: MultiCameraRole,
        targetZoomFactor: Double,
        outputScale: Double,
        canvas: CGRect,
        correctionX: Double = 0,
        correctionY: Double = 0
    ) -> CIImage {
        let extent = image.extent
        let coverage = CGFloat(min(
            1,
            max(0.1, targetZoomFactor / max(calibration.zoomFactor, 0.001))
                / max(outputScale, 1)
        ))
        let scale = min(
            canvas.width * coverage / max(extent.width, 1),
            canvas.height * coverage / max(extent.height, 1)
        ) * CGFloat(calibration.scale)
        var projected = image.transformed(by: CGAffineTransform(
            translationX: -extent.midX,
            y: -extent.midY
        ))
        projected = projected.transformed(by: CGAffineTransform(
            rotationAngle: CGFloat((calibration.rotationDegrees + calibration.orientationDegrees) * .pi / 180)
        ))
        projected = projected.transformed(by: CGAffineTransform(
            scaleX: calibration.isMirrored ? -scale : scale,
            y: scale
        ))
        let matrix = calibration.extrinsicTransform.matrix
        if matrix.count == 16 {
            projected = projected.transformed(by: CGAffineTransform(
                a: CGFloat(matrix[0]),
                b: CGFloat(matrix[1]),
                c: CGFloat(matrix[4]),
                d: CGFloat(matrix[5]),
                tx: canvas.width * CGFloat(matrix[12]),
                ty: canvas.height * CGFloat(matrix[13])
            ))
        }
        projected = projected.transformed(by: CGAffineTransform(
            translationX: canvas.midX + canvas.width * CGFloat(
                calibration.offsetX + calibration.intrinsic.principalPointX - 0.5
            ),
            y: canvas.midY + canvas.height * CGFloat(
                calibration.offsetY + calibration.intrinsic.principalPointY - 0.5
            )
        ))
        guard correctionX != 0 || correctionY != 0 else { return projected }
        // Registration samples candidate[x + offset]; render applies the inverse
        // signed offset in the final common-canvas coordinate system.
        return projected.transformed(by: CGAffineTransform(
            translationX: canvas.width * CGFloat(correctionX),
            y: canvas.height * CGFloat(correctionY)
        ))
    }

    private func undistorted(_ image: CIImage, calibration: MultiPhotoLensCalibration) -> CIImage {
        let coefficients = calibration.intrinsic.distortionCoefficients
        guard let kernel = Self.radialUndistortionKernel,
              coefficients.contains(where: { abs($0) > 0.000001 }) else {
            return image
        }
        let extent = image.extent
        let center = CIVector(
            x: extent.minX + extent.width * CGFloat(calibration.intrinsic.principalPointX),
            y: extent.minY + extent.height * CGFloat(calibration.intrinsic.principalPointY)
        )
        let radius = max(1, max(extent.width, extent.height))
        let coefficient = { (index: Int) -> CGFloat in
            coefficients.indices.contains(index) ? CGFloat(coefficients[index]) : 0
        }
        return kernel.apply(
            extent: extent,
            roiCallback: { _, rect in rect },
            arguments: [
                image,
                center,
                NSNumber(value: Double(radius)),
                CIVector(x: coefficient(0), y: coefficient(1), z: coefficient(2), w: 0)
            ]
        ) ?? image
    }

    private func centralMask(for image: CIImage, canvas: CGRect) -> CIImage {
        let valid = image.extent.intersection(canvas)
        guard !valid.isNull, !valid.isEmpty else {
            return CIImage(color: .black).cropped(to: canvas)
        }
        let core = valid.insetBy(dx: valid.width * 0.02, dy: valid.height * 0.02)
        let black = CIImage(color: .black).cropped(to: canvas)
        return CIImage(color: .white).cropped(to: core).composited(over: black).cropped(to: canvas)
    }

    private func ringMask(
        canvas: CGRect,
        innerRadius: Double,
        outerRadius: Double,
        confidence: Double
    ) -> CIImage {
        let radius = max(canvas.width, canvas.height)
        let innerFade = min(0.10, max(0.03, (outerRadius - innerRadius) * 0.25))
        let innerGradient = CIFilter(name: "CIRadialGradient")
        innerGradient?.setValue(CIVector(x: canvas.midX, y: canvas.midY), forKey: "inputCenter")
        innerGradient?.setValue(CGFloat(radius * innerRadius), forKey: "inputRadius0")
        innerGradient?.setValue(CGFloat(radius * (innerRadius + innerFade)), forKey: "inputRadius1")
        innerGradient?.setValue(CIColor.black, forKey: "inputColor0")
        innerGradient?.setValue(CIColor.white, forKey: "inputColor1")
        let innerMask = (innerGradient?.outputImage ?? CIImage(color: .white)).cropped(to: canvas)

        let outerMask: CIImage
        if outerRadius >= 0.99 {
            outerMask = CIImage(color: .white).cropped(to: canvas)
        } else {
            let outerGradient = CIFilter(name: "CIRadialGradient")
            outerGradient?.setValue(CIVector(x: canvas.midX, y: canvas.midY), forKey: "inputCenter")
            outerGradient?.setValue(
                CGFloat(radius * max(innerRadius + innerFade, outerRadius - innerFade)),
                forKey: "inputRadius0"
            )
            outerGradient?.setValue(CGFloat(radius * outerRadius), forKey: "inputRadius1")
            outerGradient?.setValue(CIColor.white, forKey: "inputColor0")
            outerGradient?.setValue(CIColor.black, forKey: "inputColor1")
            outerMask = (outerGradient?.outputImage ?? CIImage(color: .black)).cropped(to: canvas)
        }
        let multiply = CIFilter(name: "CIMultiplyCompositing")
        multiply?.setValue(innerMask, forKey: kCIInputImageKey)
        multiply?.setValue(outerMask, forKey: kCIInputBackgroundImageKey)
        let mask = (multiply?.outputImage ?? innerMask).cropped(to: canvas)
        let scalar = CGFloat(min(max(confidence, 0.05), 0.78))
        return mask.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: scalar, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: scalar, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: scalar, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: scalar)
        ])
    }

    private func encode(_ image: CGImage, format: MultiPhotoOutputFormat) throws -> Data {
        let output = NSMutableData()
        let type = format == .heif ? UTType.heic : UTType.jpeg
        guard let destination = CGImageDestinationCreateWithData(
            output,
            type.identifier as CFString,
            1,
            nil
        ) else {
            throw TelephotoPanoramaExpansionError.encodingFailed
        }
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: 1,
            kCGImagePropertyHasAlpha: false,
            kCGImageDestinationLossyCompressionQuality: 0.97
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw TelephotoPanoramaExpansionError.encodingFailed
        }
        return output as Data
    }

    private func clamp(_ value: Double) -> Double {
        value.isFinite ? min(max(value, 0), 1) : 0
    }
}

public enum TelephotoPanoramaExpansionError: Error, LocalizedError, Equatable, Sendable {
    case referenceUnavailable
    case invalidOutputDimensions
    case noAuxiliarySource
    case renderFailed
    case encodingFailed

    public var errorDescription: String? {
        switch self {
        case .referenceUnavailable: "There is no telephoto reference original."
        case .invalidOutputDimensions: "The telephoto expansion output canvas size is not valid."
        case .noAuxiliarySource: "There is no wide or ultra-wide original to use for the expansion."
        case .renderFailed: "Telephoto-based expansion rendering failed."
        case .encodingFailed: "Telephoto-based expansion encoding failed."
        }
    }
}
