import CameraContracts
import CameraMediaProcessing
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum RearUltraWideFusionOutcome: String, Codable, Equatable, Sendable {
    case fused
    case referenceOnly
    case unavailable
}

public enum RearUltraWideFusionDisposition: String, Codable, Equatable, Sendable {
    case transferred
    case rejected
}

public enum RearUltraWideFusionRejectionReason: String, Codable, Equatable, Sendable {
    case missingRole
    case unsupportedRole
    case duplicateRole
    case missingOriginal
    case invalidDimensions
    case missingPresentationTimestamp
    case presentationSkew
    case missingOrientation
    case orientationMismatch
    case missingCalibration
    case missingEvidence
    case stagingLimitExceeded
    case lowAlignmentConfidence
    case excessiveMotion
    case excessiveParallax
    case excessiveOcclusion
    case lowDetailConfidence
    case photometricResidual
    case edgeScale
    case blurred
    case saturated

    public var diagnosticMessage: String {
        switch self {
        case .missingRole: "rear_role_missing"
        case .unsupportedRole: "role_not_supported_by_rear_fusion"
        case .duplicateRole: "duplicate_rear_role"
        case .missingOriginal: "original_data_missing"
        case .invalidDimensions: "invalid_reference_dimensions"
        case .missingPresentationTimestamp: "presentation_timestamp_invalid"
        case .presentationSkew: "presentation_timestamp_skew"
        case .missingOrientation: "orientation_snapshot_missing"
        case .orientationMismatch: "orientation_epoch_mismatch"
        case .missingCalibration: "lens_calibration_missing"
        case .missingEvidence: "registration_evidence_missing"
        case .stagingLimitExceeded: "staging_frame_limit_exceeded"
        case .lowAlignmentConfidence: "alignment_confidence_low"
        case .excessiveMotion: "motion_rejected"
        case .excessiveParallax: "parallax_rejected"
        case .excessiveOcclusion: "occlusion_rejected"
        case .lowDetailConfidence: "detail_confidence_low"
        case .photometricResidual: "photometric_residual_high"
        case .edgeScale: "edge_scale_out_of_bounds"
        case .blurred: "blur_rejected"
        case .saturated: "saturation_rejected"
        }
    }
}

/// Evidence collected by a registration pass. The core only transfers detail
/// when all of the geometric and scene-safety gates pass.
public struct RearUltraWideDetailEvidence: Codable, Equatable, Sendable {
    public let alignmentConfidence: Double
    public let detailConfidence: Double
    public let motionScore: Double
    public let parallaxScore: Double
    public let occlusionScore: Double
    public let photometricResidual: Double
    public let edgeScale: Double
    public let isBlurred: Bool
    public let isSaturated: Bool
    public let registrationOffsetX: Double
    public let registrationOffsetY: Double

    private enum CodingKeys: String, CodingKey {
        case alignmentConfidence, detailConfidence, motionScore, parallaxScore
        case occlusionScore, photometricResidual, edgeScale, isBlurred, isSaturated
        case registrationOffsetX, registrationOffsetY
    }

    public init(
        alignmentConfidence: Double = 0.92,
        detailConfidence: Double = 0.90,
        motionScore: Double = 0,
        parallaxScore: Double = 0,
        occlusionScore: Double = 0,
        photometricResidual: Double = 0.05,
        edgeScale: Double = 1,
        isBlurred: Bool = false,
        isSaturated: Bool = false,
        registrationOffsetX: Double = 0,
        registrationOffsetY: Double = 0
    ) {
        self.alignmentConfidence = Self.clamp(alignmentConfidence)
        self.detailConfidence = Self.clamp(detailConfidence)
        self.motionScore = Self.clamp(motionScore)
        self.parallaxScore = Self.clamp(parallaxScore)
        self.occlusionScore = Self.clamp(occlusionScore)
        self.photometricResidual = Self.clamp(photometricResidual)
        self.edgeScale = edgeScale.isFinite ? min(max(edgeScale, 0), 4) : 0
        self.isBlurred = isBlurred
        self.isSaturated = isSaturated
        self.registrationOffsetX = Self.clampOffset(registrationOffsetX)
        self.registrationOffsetY = Self.clampOffset(registrationOffsetY)
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            alignmentConfidence: try values.decodeIfPresent(Double.self, forKey: .alignmentConfidence) ?? 0,
            detailConfidence: try values.decodeIfPresent(Double.self, forKey: .detailConfidence) ?? 0,
            motionScore: try values.decodeIfPresent(Double.self, forKey: .motionScore) ?? 0,
            parallaxScore: try values.decodeIfPresent(Double.self, forKey: .parallaxScore) ?? 0,
            occlusionScore: try values.decodeIfPresent(Double.self, forKey: .occlusionScore) ?? 0,
            photometricResidual: try values.decodeIfPresent(Double.self, forKey: .photometricResidual) ?? 1,
            edgeScale: try values.decodeIfPresent(Double.self, forKey: .edgeScale) ?? 1,
            isBlurred: try values.decodeIfPresent(Bool.self, forKey: .isBlurred) ?? false,
            isSaturated: try values.decodeIfPresent(Bool.self, forKey: .isSaturated) ?? false,
            registrationOffsetX: try values.decodeIfPresent(Double.self, forKey: .registrationOffsetX) ?? 0,
            registrationOffsetY: try values.decodeIfPresent(Double.self, forKey: .registrationOffsetY) ?? 0
        )
    }

    public var confidence: Double {
        [
            alignmentConfidence,
            detailConfidence,
            1 - motionScore,
            1 - parallaxScore,
            1 - occlusionScore,
            1 - photometricResidual
        ].min() ?? 0
    }

    fileprivate func rejectionReason(using policy: RearUltraWideFusionPolicy) -> RearUltraWideFusionRejectionReason? {
        if alignmentConfidence < policy.minimumAlignmentConfidence { return .lowAlignmentConfidence }
        if motionScore > policy.maximumMotionScore { return .excessiveMotion }
        if parallaxScore > policy.maximumParallaxScore { return .excessiveParallax }
        if occlusionScore > policy.maximumOcclusionScore { return .excessiveOcclusion }
        if detailConfidence < policy.minimumDetailConfidence { return .lowDetailConfidence }
        if photometricResidual > policy.maximumPhotometricResidual { return .photometricResidual }
        if edgeScale < policy.minimumEdgeScale || edgeScale > policy.maximumEdgeScale {
            return .edgeScale
        }
        if isBlurred { return .blurred }
        if isSaturated { return .saturated }
        if confidence < policy.minimumTransferConfidence { return .lowAlignmentConfidence }
        return nil
    }

    private static func clamp(_ value: Double) -> Double {
        value.isFinite ? min(max(value, 0), 1) : 0
    }

    private static func clampOffset(_ value: Double) -> Double {
        value.isFinite ? min(max(value, -1), 1) : 0
    }
}

public struct RearUltraWideFusionPolicy: Codable, Equatable, Sendable {
    public let maximumStagedFrames: Int
    public let maximumPresentationSkewNanoseconds: Int64
    public let minimumAlignmentConfidence: Double
    public let minimumDetailConfidence: Double
    public let minimumTransferConfidence: Double
    public let maximumMotionScore: Double
    public let maximumParallaxScore: Double
    public let maximumOcclusionScore: Double
    public let maximumPhotometricResidual: Double
    public let minimumEdgeScale: Double
    public let maximumEdgeScale: Double
    public let outputScale: Double

    public init(
        maximumStagedFrames: Int = 3,
        maximumPresentationSkewNanoseconds: Int64 = 50_000_000,
        minimumAlignmentConfidence: Double = 0.68,
        minimumDetailConfidence: Double = 0.55,
        minimumTransferConfidence: Double = 0.62,
        maximumMotionScore: Double = 0.28,
        maximumParallaxScore: Double = 0.30,
        maximumOcclusionScore: Double = 0.30,
        maximumPhotometricResidual: Double = 0.35,
        minimumEdgeScale: Double = 0.78,
        maximumEdgeScale: Double = 1.28,
        outputScale: Double = 1
    ) {
        self.maximumStagedFrames = min(max(maximumStagedFrames, 1), 3)
        self.maximumPresentationSkewNanoseconds = max(0, maximumPresentationSkewNanoseconds)
        self.minimumAlignmentConfidence = Self.clamp(minimumAlignmentConfidence)
        self.minimumDetailConfidence = Self.clamp(minimumDetailConfidence)
        self.minimumTransferConfidence = Self.clamp(minimumTransferConfidence)
        self.maximumMotionScore = Self.clamp(maximumMotionScore)
        self.maximumParallaxScore = Self.clamp(maximumParallaxScore)
        self.maximumOcclusionScore = Self.clamp(maximumOcclusionScore)
        self.maximumPhotometricResidual = Self.clamp(maximumPhotometricResidual)
        self.minimumEdgeScale = min(max(minimumEdgeScale.isFinite ? minimumEdgeScale : 0, 0), 4)
        self.maximumEdgeScale = min(
            max(maximumEdgeScale.isFinite ? maximumEdgeScale : 0, self.minimumEdgeScale),
            4
        )
        self.outputScale = outputScale.isFinite ? min(max(outputScale, 0.1), 1) : 1
    }

    public static let `default` = RearUltraWideFusionPolicy()

    private static func clamp(_ value: Double) -> Double {
        value.isFinite ? min(max(value, 0), 1) : 0
    }
}

public struct RearUltraWideFusionFrame: Codable, Equatable, Sendable {
    public let assetID: String
    public let role: MultiCameraRole
    public let presentationTimestamp: CaptureClock
    public let hostTimestamp: CaptureClock
    public let dimensions: MultiPhotoDimensions
    public let orientationResolution: CameraOrientationResolution?
    public let hasOriginalData: Bool
    public let evidence: RearUltraWideDetailEvidence?

    public init(
        assetID: String,
        role: MultiCameraRole,
        presentationTimestamp: CaptureClock,
        hostTimestamp: CaptureClock,
        dimensions: MultiPhotoDimensions,
        orientationResolution: CameraOrientationResolution?,
        hasOriginalData: Bool,
        evidence: RearUltraWideDetailEvidence? = nil
    ) {
        self.assetID = assetID
        self.role = role
        self.presentationTimestamp = presentationTimestamp
        self.hostTimestamp = hostTimestamp
        self.dimensions = dimensions
        self.orientationResolution = orientationResolution
        self.hasOriginalData = hasOriginalData
        self.evidence = evidence
    }
}

public struct RearUltraWideFusionRequest: Codable, Equatable, Sendable {
    public let frames: [RearUltraWideFusionFrame]
    public let calibration: MultiPhotoCalibrationProfile?
    public let policy: RearUltraWideFusionPolicy

    public init(
        frames: [RearUltraWideFusionFrame],
        calibration: MultiPhotoCalibrationProfile?,
        policy: RearUltraWideFusionPolicy = .default
    ) {
        self.frames = frames
        self.calibration = calibration
        self.policy = policy
    }
}

public struct RearUltraWideDetailTransfer: Codable, Equatable, Sendable {
    public let role: MultiCameraRole
    public let sourceAssetID: String?
    public let disposition: RearUltraWideFusionDisposition
    public let confidence: Double
    public let transferWeight: Double
    public let sourceRegion: String
    public let rejectionReason: RearUltraWideFusionRejectionReason?
    public let registrationOffsetX: Double
    public let registrationOffsetY: Double

    private enum CodingKeys: String, CodingKey {
        case role, sourceAssetID, disposition, confidence, transferWeight
        case sourceRegion, rejectionReason, registrationOffsetX, registrationOffsetY
    }

    fileprivate init(
        role: MultiCameraRole,
        sourceAssetID: String?,
        disposition: RearUltraWideFusionDisposition,
        confidence: Double,
        transferWeight: Double,
        sourceRegion: String,
        rejectionReason: RearUltraWideFusionRejectionReason? = nil,
        registrationOffsetX: Double = 0,
        registrationOffsetY: Double = 0
    ) {
        self.role = role
        self.sourceAssetID = sourceAssetID
        self.disposition = disposition
        self.confidence = min(max(confidence.isFinite ? confidence : 0, 0), 1)
        self.transferWeight = min(max(transferWeight.isFinite ? transferWeight : 0, 0), 0.78)
        self.sourceRegion = sourceRegion
        self.rejectionReason = rejectionReason
        self.registrationOffsetX = registrationOffsetX.isFinite
            ? min(max(registrationOffsetX, -1), 1)
            : 0
        self.registrationOffsetY = registrationOffsetY.isFinite
            ? min(max(registrationOffsetY, -1), 1)
            : 0
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            role: try values.decode(MultiCameraRole.self, forKey: .role),
            sourceAssetID: try values.decodeIfPresent(String.self, forKey: .sourceAssetID),
            disposition: try values.decode(RearUltraWideFusionDisposition.self, forKey: .disposition),
            confidence: try values.decodeIfPresent(Double.self, forKey: .confidence) ?? 0,
            transferWeight: try values.decodeIfPresent(Double.self, forKey: .transferWeight) ?? 0,
            sourceRegion: try values.decodeIfPresent(String.self, forKey: .sourceRegion) ?? "unknown",
            rejectionReason: try values.decodeIfPresent(
                RearUltraWideFusionRejectionReason.self,
                forKey: .rejectionReason
            ),
            registrationOffsetX: try values.decodeIfPresent(Double.self, forKey: .registrationOffsetX) ?? 0,
            registrationOffsetY: try values.decodeIfPresent(Double.self, forKey: .registrationOffsetY) ?? 0
        )
    }
}

public struct RearUltraWideFusionProvenance: Codable, Equatable, Sendable {
    public let algorithmVersion: String
    public let appliedOutcome: RearUltraWideFusionOutcome
    public let fallbackReason: String?
    public let targetFOV: MultiPhotoCompositionFOV
    public let referenceRole: MultiCameraRole
    public let sourceAssetIDs: [String]
    public let transferredRoles: [MultiCameraRole]
    public let rejectedRoles: [MultiCameraRole]
    public let unsupportedRoles: [MultiCameraRole]
    public let transfers: [RearUltraWideDetailTransfer]
    public let calibrationVersion: String?
    public let referenceDimensions: MultiPhotoDimensions?
    public let outputDimensions: MultiPhotoDimensions?
    public let outputScale: Double
    public let originalAssetsPreserved: Bool
    public let generatedPixelRatio: Double
    public let sourceMaskPolicy: String

    fileprivate init(
        plan: RearUltraWideFusionPlan,
        appliedOutcome: RearUltraWideFusionOutcome = .fused,
        fallbackReason: String? = nil
    ) {
        self.algorithmVersion = RearUltraWideDetailFusionCore.algorithmVersion
        self.appliedOutcome = appliedOutcome
        self.fallbackReason = fallbackReason
        self.targetFOV = .ultraWide
        self.referenceRole = .backUltraWide
        self.sourceAssetIDs = plan.sourceAssetIDs
        self.transferredRoles = plan.transfers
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
        self.outputScale = plan.outputScale
        self.originalAssetsPreserved = plan.originalAssetsPreserved
        self.generatedPixelRatio = 0
        self.sourceMaskPolicy = "ultraWide:full-canvas;wide:central-detail;telephoto:central-high-frequency"
    }

    public var manifestRecord: MultiPhotoFusionProvenance {
        MultiPhotoFusionProvenance(
            algorithmVersion: algorithmVersion,
            appliedOutcome: appliedOutcome.rawValue,
            fallbackReason: fallbackReason,
            targetFOV: targetFOV,
            referenceRole: referenceRole,
            sourceAssetIDs: sourceAssetIDs,
            transferredRoles: transferredRoles,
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
                    rejectionReason: $0.rejectionReason?.rawValue,
                    registrationOffsetX: $0.registrationOffsetX,
                    registrationOffsetY: $0.registrationOffsetY
                )
            },
            calibrationVersion: calibrationVersion,
            referenceDimensions: referenceDimensions,
            outputDimensions: outputDimensions,
            outputScale: outputScale,
            originalAssetsPreserved: originalAssetsPreserved,
            generatedPixelRatio: generatedPixelRatio,
            sourceMaskPolicy: sourceMaskPolicy
        )
    }
}

public struct RearUltraWideFusionPlan: Codable, Equatable, Sendable {
    public let outcome: RearUltraWideFusionOutcome
    public let referenceRole: MultiCameraRole
    public let targetFOV: MultiPhotoCompositionFOV
    public let referenceAssetID: String?
    public let sourceAssetIDs: [String]
    public let transfers: [RearUltraWideDetailTransfer]
    public let referenceDimensions: MultiPhotoDimensions?
    public let outputDimensions: MultiPhotoDimensions?
    public let calibrationVersion: String?
    public let fallbackReason: String?
    public let outputScale: Double
    public let originalAssetsPreserved: Bool
    public let unsupportedRoles: [MultiCameraRole]

    public var canProduceDerivedImage: Bool {
        outcome == .fused && transfers.contains { $0.disposition == .transferred }
    }
    public var provenance: RearUltraWideFusionProvenance {
        RearUltraWideFusionProvenance(
            plan: self,
            appliedOutcome: outcome,
            fallbackReason: fallbackReason
        )
    }

    fileprivate init(
        outcome: RearUltraWideFusionOutcome,
        referenceAssetID: String?,
        sourceAssetIDs: [String],
        transfers: [RearUltraWideDetailTransfer],
        referenceDimensions: MultiPhotoDimensions?,
        outputDimensions: MultiPhotoDimensions?,
        calibrationVersion: String?,
        fallbackReason: String?,
        outputScale: Double,
        originalAssetsPreserved: Bool,
        unsupportedRoles: [MultiCameraRole]
    ) {
        self.outcome = outcome
        self.referenceRole = .backUltraWide
        self.targetFOV = .ultraWide
        self.referenceAssetID = referenceAssetID
        self.sourceAssetIDs = sourceAssetIDs
        self.transfers = transfers
        self.referenceDimensions = referenceDimensions
        self.outputDimensions = outputDimensions
        self.calibrationVersion = calibrationVersion
        self.fallbackReason = fallbackReason
        self.outputScale = outputScale
        self.originalAssetsPreserved = originalAssetsPreserved
        self.unsupportedRoles = unsupportedRoles
    }
}

public struct RearUltraWideFusionResult: Sendable {
    public let data: Data
    public let isDerived: Bool
    public let plan: RearUltraWideFusionPlan
    public let provenance: RearUltraWideFusionProvenance
    public let asset: MultiPhotoCompositionAsset?
    public let fallbackReason: String?

    fileprivate init(
        data: Data,
        isDerived: Bool,
        plan: RearUltraWideFusionPlan,
        asset: MultiPhotoCompositionAsset?,
        fallbackReason: String?
    ) {
        self.data = data
        self.isDerived = isDerived
        self.plan = plan
        self.provenance = RearUltraWideFusionProvenance(
            plan: plan,
            appliedOutcome: isDerived ? .fused : .referenceOnly,
            fallbackReason: fallbackReason
        )
        self.asset = asset
        self.fallbackReason = fallbackReason
    }
}

public final class RearUltraWideDetailFusionCore: @unchecked Sendable {
    public static let algorithmVersion = "shotguide.rear3.ultrawide-detail.v1"

    private static let rearRoles: [MultiCameraRole] = [
        .backUltraWide,
        .backWide,
        .backTelephoto
    ]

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

    // Registration is deliberately bounded to a small decoded raster; the
    // full-resolution originals remain untouched for the final render.
    private static let measurementDimensions = MultiPhotoDimensions(width: 96, height: 72)

    private struct MeasurementRaster {
        let width: Int
        let height: Int
        let luminance: [Double]
        let alpha: [Double]
        let saturationFraction: Double

        init(bitmap: [UInt8], width: Int, height: Int) {
            self.width = width
            self.height = height
            var luminance = [Double](repeating: 0, count: width * height)
            var alpha = [Double](repeating: 0, count: width * height)
            var saturatedCount = 0
            var supportedCount = 0
            for index in 0 ..< width * height {
                let offset = index * 4
                let red = Double(bitmap[offset]) / 255
                let green = Double(bitmap[offset + 1]) / 255
                let blue = Double(bitmap[offset + 2]) / 255
                let pixelAlpha = Double(bitmap[offset + 3]) / 255
                luminance[index] = 0.2126 * red + 0.7152 * green + 0.0722 * blue
                alpha[index] = pixelAlpha
                if pixelAlpha > 0.15 {
                    supportedCount += 1
                    if red >= 0.98 || green >= 0.98 || blue >= 0.98 {
                        saturatedCount += 1
                    }
                }
            }
            self.luminance = luminance
            self.alpha = alpha
            self.saturationFraction = supportedCount == 0
                ? 0
                : Double(saturatedCount) / Double(supportedCount)
        }
    }

    private struct RegistrationStatistics {
        let residual: Double
        let highResidualFraction: Double
    }

    private let context: CIContext
    private let colorSpace: CGColorSpace
    private let measurementColorSpace: CGColorSpace

    public init(context: CIContext? = nil) {
        self.context = context ?? CIContext(options: [.cacheIntermediates: false])
        self.colorSpace = CGColorSpace(name: CGColorSpace.displayP3)
            ?? CGColorSpace(name: CGColorSpace.sRGB)!
        self.measurementColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    }

    private func measureEvidenceByAssetID(
        take: MultiPhotoTake,
        dataByAssetID: [String: Data],
        calibration: MultiPhotoCalibrationProfile?
    ) -> [String: RearUltraWideDetailEvidence] {
        guard let calibration,
              calibration.version != "baseline-v1",
              let referenceAsset = take.assets.first(where: { $0.role == .backUltraWide }),
              let referenceData = dataByAssetID[referenceAsset.id],
              let referenceCalibration = calibration.calibration(for: .backUltraWide),
              let referenceRaster = measurementRaster(
                  data: referenceData,
                  calibration: referenceCalibration
              ) else {
            return [:]
        }

        var measuredByAssetID: [String: RearUltraWideDetailEvidence] = [:]
        for asset in take.assets where asset.role == .backWide || asset.role == .backTelephoto {
            guard let data = dataByAssetID[asset.id],
                  let lensCalibration = calibration.calibration(for: asset.role),
                  let candidateRaster = measurementRaster(
                      data: data,
                      calibration: lensCalibration
                  ),
                  let evidence = measureEvidence(
                      reference: referenceRaster,
                      candidate: candidateRaster,
                      calibration: lensCalibration
                  ) else {
                continue
            }
            measuredByAssetID[asset.id] = evidence
        }
        return measuredByAssetID
    }

    private func measurementRaster(
        data: Data,
        calibration: MultiPhotoLensCalibration
    ) -> MeasurementRaster? {
        guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]) else {
            return nil
        }
        let canvas = CGRect(
            x: 0,
            y: 0,
            width: Self.measurementDimensions.width,
            height: Self.measurementDimensions.height
        )
        let warped = warp(
            undistorted(image, calibration: calibration),
            calibration: calibration,
            targetZoomFactor: MultiPhotoCompositionFOV.ultraWide.zoomFactor,
            canvas: canvas
        )
        let width = Self.measurementDimensions.width
        let height = Self.measurementDimensions.height
        var bitmap = [UInt8](repeating: 0, count: width * height * 4)
        context.render(
            warped,
            toBitmap: &bitmap,
            rowBytes: width * 4,
            bounds: canvas,
            format: .RGBA8,
            colorSpace: measurementColorSpace
        )
        return MeasurementRaster(bitmap: bitmap, width: width, height: height)
    }

    private func measureEvidence(
        reference: MeasurementRaster,
        candidate: MeasurementRaster,
        calibration: MultiPhotoLensCalibration
    ) -> RearUltraWideDetailEvidence? {
        guard reference.width == candidate.width, reference.height == candidate.height else {
            return nil
        }
        var best: (statistics: RegistrationStatistics, offsetX: Int, offsetY: Int)?
        for offsetY in -4 ... 4 {
            for offsetX in -4 ... 4 {
                guard let statistics = registrationStatistics(
                    reference: reference,
                    candidate: candidate,
                    offsetX: offsetX,
                    offsetY: offsetY
                ) else {
                    continue
                }
                guard let currentBest = best else {
                    best = (statistics, offsetX, offsetY)
                    continue
                }
                if statistics.residual < currentBest.statistics.residual {
                    best = (statistics, offsetX, offsetY)
                }
            }
        }
        guard let best else { return nil }
        let zeroStatistics = registrationStatistics(
            reference: reference,
            candidate: candidate,
            offsetX: 0,
            offsetY: 0
        ) ?? best.statistics
        let referenceGradient = gradientEnergy(reference)
        let candidateGradient = gradientEnergy(candidate)
        let textureScore = min(1, candidateGradient / 0.04)
        let relativeTextureScore = min(
            1,
            candidateGradient / max(referenceGradient * 0.35, 0.008)
        )
        let detailConfidence = clamp(
            textureScore * 0.6 + relativeTextureScore * 0.4
        )
        let parallaxScore = min(
            1,
            Double(max(abs(best.offsetX), abs(best.offsetY))) / 4
        )
        let occlusionScore = min(1, best.statistics.highResidualFraction * 1.8)
        let motionScore = min(
            1,
            max(0, zeroStatistics.residual - best.statistics.residual) * 3
                + best.statistics.highResidualFraction * 0.4
        )
        let alignmentConfidence = clamp(
            1
                - best.statistics.residual * 2.3
                - parallaxScore * 0.2
                - occlusionScore * 0.25
        )
        return RearUltraWideDetailEvidence(
            alignmentConfidence: alignmentConfidence,
            detailConfidence: detailConfidence,
            motionScore: motionScore,
            parallaxScore: parallaxScore,
            occlusionScore: occlusionScore,
            photometricResidual: best.statistics.residual,
            edgeScale: calibration.scale,
            isBlurred: candidateGradient < 0.012,
            isSaturated: candidate.saturationFraction > 0.16,
            registrationOffsetX: Double(best.offsetX) / Double(reference.width),
            registrationOffsetY: Double(best.offsetY) / Double(reference.height)
        )
    }

    private func registrationStatistics(
        reference: MeasurementRaster,
        candidate: MeasurementRaster,
        offsetX: Int,
        offsetY: Int
    ) -> RegistrationStatistics? {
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
                      candidate.alpha[candidateIndex] > 0.15 else {
                    continue
                }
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
        for y in 0 ..< reference.height {
            let candidateY = y + offsetY
            guard candidateY >= 0, candidateY < candidate.height else { continue }
            for x in 0 ..< reference.width {
                let candidateX = x + offsetX
                guard candidateX >= 0, candidateX < candidate.width else { continue }
                let referenceIndex = y * reference.width + x
                let candidateIndex = candidateY * candidate.width + candidateX
                guard reference.alpha[referenceIndex] > 0.15,
                      candidate.alpha[candidateIndex] > 0.15 else {
                    continue
                }
                let adjustedCandidate = min(
                    1,
                    candidate.luminance[candidateIndex] * gain
                )
                let residual = abs(reference.luminance[referenceIndex] - adjustedCandidate)
                residualTotal += residual
                if residual > 0.18 {
                    highResidualCount += 1
                }
            }
        }
        return RegistrationStatistics(
            residual: residualTotal / Double(sampleCount),
            highResidualFraction: Double(highResidualCount) / Double(sampleCount)
        )
    }

    private func gradientEnergy(_ raster: MeasurementRaster) -> Double {
        guard raster.width >= 3, raster.height >= 3 else { return 0 }
        var total = 0.0
        var sampleCount = 0
        for y in 1 ..< raster.height - 1 {
            for x in 1 ..< raster.width - 1 {
                let index = y * raster.width + x
                guard raster.alpha[index] > 0.15 else { continue }
                let left = raster.luminance[index - 1]
                let right = raster.luminance[index + 1]
                let top = raster.luminance[index - raster.width]
                let bottom = raster.luminance[index + raster.width]
                total += (abs(right - left) + abs(bottom - top)) * 0.5
                sampleCount += 1
            }
        }
        return sampleCount == 0 ? 0 : total / Double(sampleCount)
    }

    private func clamp(_ value: Double) -> Double {
        value.isFinite ? min(max(value, 0), 1) : 0
    }

    public func makeRequest(
        take: MultiPhotoTake,
        dataByAssetID: [String: Data],
        calibration: MultiPhotoCalibrationProfile?,
        policy: RearUltraWideFusionPolicy = .default
    ) -> RearUltraWideFusionRequest {
        let dimensionsByRole = take.plan.resolution?.appliedByRole ?? [:]
        let measuredEvidenceByAssetID = measureEvidenceByAssetID(
            take: take,
            dataByAssetID: dataByAssetID,
            calibration: calibration
        )
        let frames = take.assets.map { asset in
            RearUltraWideFusionFrame(
                assetID: asset.id,
                role: asset.role,
                presentationTimestamp: asset.captureTimestamp,
                hostTimestamp: asset.hostTimestamp,
                dimensions: dimensionsByRole[asset.role] ?? .init(width: 0, height: 0),
                orientationResolution: asset.orientationResolution,
                hasOriginalData: dataByAssetID[asset.id] != nil,
                evidence: measuredEvidenceByAssetID[asset.id]
            )
        }
        return RearUltraWideFusionRequest(
            frames: frames,
            calibration: calibration,
            policy: policy
        )
    }

    public func makePlan(_ request: RearUltraWideFusionRequest) -> RearUltraWideFusionPlan {
        let grouped = Dictionary(grouping: request.frames, by: \.role)
        let sourceAssetIDs = request.frames.map(\.assetID)
        let unsupportedRoles = request.frames
            .map(\.role)
            .filter { !Self.rearRoles.contains($0) }
        let duplicateRoles = Self.rearRoles.filter { grouped[$0, default: []].count > 1 }
        let outputScale = Self.boundedOutputScale(request.policy.outputScale)
        let referenceCandidate = grouped[.backUltraWide]?.first
        let fallbackReferenceID = referenceCandidate?.assetID
        let fallbackReferenceDimensions = referenceCandidate?.dimensions
        let allOriginalsPreserved = Self.rearRoles.allSatisfy {
            grouped[$0]?.count == 1 && grouped[$0]?.first?.hasOriginalData == true
        }

        if request.frames.count > request.policy.maximumStagedFrames {
            return RearUltraWideFusionPlan(
                outcome: .unavailable,
                referenceAssetID: fallbackReferenceID,
                sourceAssetIDs: sourceAssetIDs,
                transfers: [],
                referenceDimensions: fallbackReferenceDimensions,
                outputDimensions: scaledDimensions(
                    fallbackReferenceDimensions,
                    scale: outputScale
                ),
                calibrationVersion: request.calibration?.version,
                fallbackReason: RearUltraWideFusionRejectionReason.stagingLimitExceeded.diagnosticMessage,
                outputScale: outputScale,
                originalAssetsPreserved: allOriginalsPreserved,
                unsupportedRoles: unsupportedRoles
            )
        }

        let referenceIsUsable = referenceCandidate.map {
            (grouped[.backUltraWide]?.count ?? 0) == 1
                && $0.hasOriginalData
                && $0.dimensions.width > 0
                && $0.dimensions.height > 0
                && $0.presentationTimestamp.nanoseconds >= 0
                && $0.hostTimestamp.nanoseconds >= 0
                && $0.orientationResolution != nil
                && request.calibration?.calibration(for: .backUltraWide) != nil
        } ?? false

        guard referenceIsUsable, let reference = referenceCandidate else {
            let reason: String
            if let candidate = referenceCandidate {
                if grouped[.backUltraWide]?.count ?? 0 > 1 {
                    reason = RearUltraWideFusionRejectionReason.duplicateRole.diagnosticMessage
                } else if !candidate.hasOriginalData {
                    reason = RearUltraWideFusionRejectionReason.missingOriginal.diagnosticMessage
                } else if candidate.dimensions.width <= 0 || candidate.dimensions.height <= 0 {
                    reason = RearUltraWideFusionRejectionReason.invalidDimensions.diagnosticMessage
                } else if candidate.orientationResolution == nil {
                    reason = RearUltraWideFusionRejectionReason.missingOrientation.diagnosticMessage
                } else {
                    reason = RearUltraWideFusionRejectionReason.missingCalibration.diagnosticMessage
                }
            } else {
                reason = RearUltraWideFusionRejectionReason.missingRole.diagnosticMessage
            }
            return RearUltraWideFusionPlan(
                outcome: .unavailable,
                referenceAssetID: fallbackReferenceID,
                sourceAssetIDs: sourceAssetIDs,
                transfers: [],
                referenceDimensions: fallbackReferenceDimensions,
                outputDimensions: scaledDimensions(
                    fallbackReferenceDimensions,
                    scale: outputScale
                ),
                calibrationVersion: request.calibration?.version,
                fallbackReason: reason,
                outputScale: outputScale,
                originalAssetsPreserved: allOriginalsPreserved,
                unsupportedRoles: unsupportedRoles
            )
        }

        var transfers: [RearUltraWideDetailTransfer] = []
        for role in [MultiCameraRole.backWide, .backTelephoto] {
            let candidates = grouped[role, default: []]
            guard let frame = candidates.first else {
                transfers.append(RearUltraWideDetailTransfer(
                    role: role,
                    sourceAssetID: nil,
                    disposition: .rejected,
                    confidence: 0,
                    transferWeight: 0,
                    sourceRegion: sourceRegion(for: role),
                    rejectionReason: .missingRole
                ))
                continue
            }
            let reason: RearUltraWideFusionRejectionReason?
            if candidates.count > 1 {
                reason = .duplicateRole
            } else if !frame.hasOriginalData {
                reason = .missingOriginal
            } else if frame.dimensions.width <= 0 || frame.dimensions.height <= 0 {
                reason = .invalidDimensions
            } else if frame.presentationTimestamp.nanoseconds < 0 || frame.hostTimestamp.nanoseconds < 0 {
                reason = .missingPresentationTimestamp
            } else if abs(frame.presentationTimestamp.nanoseconds - reference.presentationTimestamp.nanoseconds)
                > request.policy.maximumPresentationSkewNanoseconds {
                reason = .presentationSkew
            } else if frame.orientationResolution == nil {
                reason = .missingOrientation
            } else if frame.orientationResolution?.orientationEpoch != reference.orientationResolution?.orientationEpoch {
                reason = .orientationMismatch
            } else if request.calibration?.calibration(for: role) == nil {
                reason = .missingCalibration
            } else if frame.evidence == nil {
                reason = .missingEvidence
            } else {
                reason = frame.evidence?.rejectionReason(using: request.policy)
            }

            if let reason {
                transfers.append(RearUltraWideDetailTransfer(
                    role: role,
                    sourceAssetID: frame.assetID,
                    disposition: .rejected,
                    confidence: frame.evidence?.confidence ?? 0,
                    transferWeight: 0,
                    sourceRegion: sourceRegion(for: role),
                    rejectionReason: reason,
                    registrationOffsetX: frame.evidence?.registrationOffsetX ?? 0,
                    registrationOffsetY: frame.evidence?.registrationOffsetY ?? 0
                ))
            } else {
                let confidence = frame.evidence?.confidence ?? 0
                transfers.append(RearUltraWideDetailTransfer(
                    role: role,
                    sourceAssetID: frame.assetID,
                    disposition: .transferred,
                    confidence: confidence,
                    transferWeight: transferWeight(for: role, confidence: confidence),
                    sourceRegion: sourceRegion(for: role),
                    registrationOffsetX: frame.evidence?.registrationOffsetX ?? 0,
                    registrationOffsetY: frame.evidence?.registrationOffsetY ?? 0
                ))
            }
        }

        let transferred = transfers.contains { $0.disposition == .transferred }
        let rejectedReason = transfers.first(where: { $0.disposition == .rejected })?.rejectionReason
            .map(\.diagnosticMessage)
        let fallbackReason: String?
        if duplicateRoles.isEmpty, unsupportedRoles.isEmpty {
            fallbackReason = transferred ? nil : (rejectedReason ?? "no_detail_transfer")
        } else if !unsupportedRoles.isEmpty {
            fallbackReason = RearUltraWideFusionRejectionReason.unsupportedRole.diagnosticMessage
        } else {
            fallbackReason = RearUltraWideFusionRejectionReason.duplicateRole.diagnosticMessage
        }
        return RearUltraWideFusionPlan(
            outcome: transferred ? .fused : .referenceOnly,
            referenceAssetID: reference.assetID,
            sourceAssetIDs: sourceAssetIDs,
            transfers: transfers,
            referenceDimensions: reference.dimensions,
            outputDimensions: scaledDimensions(
                reference.dimensions,
                scale: outputScale
            ),
            calibrationVersion: request.calibration?.version,
            fallbackReason: fallbackReason,
            outputScale: outputScale,
            originalAssetsPreserved: allOriginalsPreserved,
            unsupportedRoles: unsupportedRoles
        )
    }

    public func process(
        take: MultiPhotoTake,
        dataByAssetID: [String: Data],
        calibration: MultiPhotoCalibrationProfile?,
        policy: RearUltraWideFusionPolicy = .default,
        outputFormat: MultiPhotoOutputFormat = .heif
    ) throws -> RearUltraWideFusionResult {
        let request = makeRequest(
            take: take,
            dataByAssetID: dataByAssetID,
            calibration: calibration,
            policy: policy
        )
        let plan = makePlan(request)
        guard let referenceAssetID = plan.referenceAssetID,
              let referenceData = dataByAssetID[referenceAssetID] else {
            throw RearUltraWideFusionError.referenceUnavailable
        }
        guard plan.canProduceDerivedImage,
              let calibration,
              let outputDimensions = plan.outputDimensions else {
            return RearUltraWideFusionResult(
                data: referenceData,
                isDerived: false,
                plan: plan,
                asset: nil,
                fallbackReason: plan.fallbackReason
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
            let transferConfidence = plan.transfers
                .filter { $0.disposition == .transferred }
                .map(\.confidence)
            let asset = MultiPhotoCompositionAsset(
                id: "rear3-ultrawide-detail-\(take.takeID)",
                sourceAssetIDs: plan.sourceAssetIDs,
                targetFOV: .ultraWide,
                referenceRole: .backUltraWide,
                calibrationVersion: calibration.version,
                dimensions: outputDimensions,
                registrationResidualPixels: (1 - (transferConfidence.min() ?? 0)) * 2,
                confidence: transferConfidence.min() ?? 0,
                byteCount: data.count
            )
            return RearUltraWideFusionResult(
                data: data,
                isDerived: true,
                plan: plan,
                asset: asset,
                fallbackReason: plan.fallbackReason
            )
        } catch {
            return RearUltraWideFusionResult(
                data: referenceData,
                isDerived: false,
                plan: plan,
                asset: nil,
                fallbackReason: "render_fallback_reference_only"
            )
        }
    }

    private func render(
        plan: RearUltraWideFusionPlan,
        calibration: MultiPhotoCalibrationProfile,
        dataByAssetID: [String: Data],
        outputDimensions: MultiPhotoDimensions,
        outputFormat: MultiPhotoOutputFormat
    ) throws -> Data {
        guard let referenceAssetID = plan.referenceAssetID,
              let referenceData = dataByAssetID[referenceAssetID],
              let referenceImage = CIImage(data: referenceData, options: [.applyOrientationProperty: true]) else {
            throw RearUltraWideFusionError.referenceUnavailable
        }
        let canvas = CGRect(
            x: 0,
            y: 0,
            width: outputDimensions.width,
            height: outputDimensions.height
        )
        guard !canvas.isEmpty else { throw RearUltraWideFusionError.invalidOutputDimensions }
        var composite = referenceImage.cropped(to: referenceImage.extent)
        composite = fit(composite, to: canvas)
        for transfer in plan.transfers where transfer.disposition == .transferred {
            guard let assetID = plan.sourceAssetID(for: transfer.role),
                  let data = dataByAssetID[assetID],
                  let image = CIImage(data: data, options: [.applyOrientationProperty: true]),
                  let lensCalibration = calibration.calibration(for: transfer.role) else {
                throw RearUltraWideFusionError.invalidAuxiliaryImage(transfer.role)
            }
            let corrected = undistorted(image, calibration: lensCalibration)
            let warped = warp(
                corrected,
                calibration: lensCalibration,
                targetZoomFactor: MultiPhotoCompositionFOV.ultraWide.zoomFactor,
                canvas: canvas
            )
            let aligned = applyingRegistrationOffset(
                warped,
                offsetX: transfer.registrationOffsetX,
                offsetY: transfer.registrationOffsetY,
                canvas: canvas
            )
            let mask = confidenceMask(
                candidate: aligned,
                canvas: canvas,
                role: transfer.role,
                confidence: transfer.confidence,
                weight: transfer.transferWeight
            )
            guard let blend = CIFilter(name: "CIBlendWithMask") else {
                throw RearUltraWideFusionError.renderFailed
            }
            blend.setValue(aligned, forKey: kCIInputImageKey)
            blend.setValue(composite, forKey: kCIInputBackgroundImageKey)
            blend.setValue(mask, forKey: "inputMaskImage")
            guard let output = blend.outputImage else {
                throw RearUltraWideFusionError.renderFailed
            }
            composite = output.cropped(to: canvas)
        }
        guard let rendered = context.createCGImage(composite, from: canvas) else {
            throw RearUltraWideFusionError.renderFailed
        }
        return try encode(rendered, format: outputFormat)
    }

    private func fit(_ image: CIImage, to canvas: CGRect) -> CIImage {
        let extent = image.extent
        let scale = min(
            canvas.width / max(extent.width, 1),
            canvas.height / max(extent.height, 1)
        )
        let transform = CGAffineTransform(
            translationX: -extent.midX,
            y: -extent.midY
        )
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: canvas.midX, y: canvas.midY)
        return image.transformed(by: transform).cropped(to: canvas)
    }

    private func warp(
        _ image: CIImage,
        calibration: MultiPhotoLensCalibration,
        targetZoomFactor: Double,
        canvas: CGRect
    ) -> CIImage {
        let extent = image.extent
        let coverage = CGFloat(targetZoomFactor / calibration.zoomFactor * calibration.scale)
        let scale = min(
            canvas.width * coverage / max(extent.width, 1),
            canvas.height * coverage / max(extent.height, 1)
        )
        var transform = CGAffineTransform(
            translationX: -extent.midX,
            y: -extent.midY
        )
        transform = transform.rotated(
            by: CGFloat((calibration.rotationDegrees + calibration.orientationDegrees) * .pi / 180)
        )
        transform = transform.scaledBy(
            x: calibration.isMirrored ? -scale : scale,
            y: scale
        )
        transform = transform.translatedBy(
            x: canvas.midX + canvas.width * CGFloat(
                calibration.offsetX + calibration.intrinsic.principalPointX - 0.5
            ),
            y: canvas.midY + canvas.height * CGFloat(
                calibration.offsetY + calibration.intrinsic.principalPointY - 0.5
            )
        )
        let matrix = calibration.extrinsicTransform.matrix
        if matrix.count == 16 {
            transform = transform.concatenating(CGAffineTransform(
                a: CGFloat(matrix[0]),
                b: CGFloat(matrix[1]),
                c: CGFloat(matrix[4]),
                d: CGFloat(matrix[5]),
                tx: canvas.width * CGFloat(matrix[12]),
                ty: canvas.height * CGFloat(matrix[13])
            ))
        }
        return image.transformed(by: transform)
    }

    private func undistorted(
        _ image: CIImage,
        calibration: MultiPhotoLensCalibration
    ) -> CIImage {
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

    private func confidenceMask(
        candidate: CIImage,
        canvas: CGRect,
        role: MultiCameraRole,
        confidence: Double,
        weight: Double
    ) -> CIImage {
        let valid = candidate.extent.intersection(canvas)
        guard !valid.isNull, !valid.isEmpty,
              let gradient = CIFilter(name: "CIRadialGradient") else {
            return CIImage(color: .black).cropped(to: canvas)
        }
        let radiusFactor: CGFloat = role == .backTelephoto ? 0.20 : 0.28
        let radius0 = max(1, min(valid.width, valid.height) * radiusFactor)
        gradient.setValue(CIVector(x: valid.midX, y: valid.midY), forKey: "inputCenter")
        gradient.setValue(radius0, forKey: "inputRadius0")
        gradient.setValue(
            max(radius0 + 1, max(valid.width, valid.height) * 0.58),
            forKey: "inputRadius1"
        )
        gradient.setValue(CIColor.white, forKey: "inputColor0")
        gradient.setValue(CIColor.clear, forKey: "inputColor1")
        let mask = (gradient.outputImage ?? CIImage(color: .white)).cropped(to: canvas)
        let scalar = CGFloat(min(max(confidence * weight, 0.02), 0.78))
        return mask.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: scalar, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: scalar, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: scalar, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: scalar)
        ])
    }

    private func applyingRegistrationOffset(
        _ image: CIImage,
        offsetX: Double,
        offsetY: Double,
        canvas: CGRect
    ) -> CIImage {
        let translation = CGAffineTransform(
            translationX: -canvas.width * CGFloat(offsetX),
            y: -canvas.height * CGFloat(offsetY)
        )
        return image.transformed(by: translation)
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
            throw RearUltraWideFusionError.encodingFailed
        }
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: 1,
            kCGImagePropertyHasAlpha: false,
            kCGImageDestinationLossyCompressionQuality: 0.97
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw RearUltraWideFusionError.encodingFailed
        }
        return output as Data
    }

    private func sourceRegion(for role: MultiCameraRole) -> String {
        role == .backTelephoto ? "central-high-frequency" : "central-detail"
    }

    private func transferWeight(for role: MultiCameraRole, confidence: Double) -> Double {
        let maximum = role == .backTelephoto ? 0.68 : 0.36
        return min(maximum, max(0, confidence) * maximum)
    }

    private func scaledDimensions(
        _ dimensions: MultiPhotoDimensions?,
        scale: Double
    ) -> MultiPhotoDimensions? {
        guard let dimensions,
              dimensions.width > 0,
              dimensions.height > 0 else {
            return dimensions
        }
        let boundedScale = Self.boundedOutputScale(scale)
        return MultiPhotoDimensions(
            width: max(1, Int((Double(dimensions.width) * boundedScale).rounded())),
            height: max(1, Int((Double(dimensions.height) * boundedScale).rounded()))
        )
    }

    private static func boundedOutputScale(_ scale: Double) -> Double {
        scale.isFinite ? min(max(scale, 0.1), 1) : 1
    }
}

public enum RearUltraWideFusionError: Error, LocalizedError, Equatable, Sendable {
    case referenceUnavailable
    case invalidOutputDimensions
    case invalidAuxiliaryImage(MultiCameraRole)
    case renderFailed
    case encodingFailed

    public var errorDescription: String? {
        switch self {
        case .referenceUnavailable: "There is no ultra-wide reference original."
        case .invalidOutputDimensions: "The ultra-wide reference canvas size is not valid."
        case .invalidAuxiliaryImage(let role): "The auxiliary lens original could not be interpreted: \(role.rawValue)"
        case .renderFailed: "Ultra-wide detail fusion rendering failed."
        case .encodingFailed: "Ultra-wide detail fusion encoding failed."
        }
    }
}

private extension RearUltraWideFusionPlan {
    func sourceAssetID(for role: MultiCameraRole) -> String? {
        transfers.first(where: { $0.role == role })?.sourceAssetID
    }
}
