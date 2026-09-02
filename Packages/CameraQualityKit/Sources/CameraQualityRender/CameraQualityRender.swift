import CameraContracts
import CameraQualityCore
import CameraLUTCore
import CameraLUTRender
import CoreImage
import Foundation

public enum CameraRenderStyle: String, Codable, CaseIterable, Sendable {
    case natural
    case warm
    case cool
    case highContrast
    case monochrome
}

public enum CameraRenderQuality: String, Codable, CaseIterable, Sendable {
    case economy
    case balanced
    case enhanced
    case maximum
}

public struct CameraQualityRenderOptions: Codable, Equatable, Sendable {
    public let quality: CameraRenderQuality
    public let style: CameraRenderStyle
    public let automaticAdjustment: Bool
    public let hdrLikeTone: Bool
    public let lowLightRecovery: Bool

    public init(
        quality: CameraRenderQuality = .balanced,
        style: CameraRenderStyle = .natural,
        automaticAdjustment: Bool = false,
        hdrLikeTone: Bool = false,
        lowLightRecovery: Bool = false
    ) {
        self.quality = quality
        self.style = style
        self.automaticAdjustment = automaticAdjustment
        self.hdrLikeTone = hdrLikeTone
        self.lowLightRecovery = lowLightRecovery
    }
}

public struct CameraQualityRenderResult: Sendable {
    public let image: CIImage
    public let appliedFeatures: [String]
    public let colorContract: CameraImageColorContract
    public let decision: QualityDecisionReadback

    public init(
        image: CIImage,
        appliedFeatures: [String],
        colorContract: CameraImageColorContract,
        decision: QualityDecisionReadback? = nil
    ) {
        self.image = image
        self.appliedFeatures = appliedFeatures
        self.colorContract = colorContract
        self.decision = decision ?? .native(outputColor: colorContract.output)
    }
}

public final class CameraQualityRenderer: @unchecked Sendable {
    public static let shared = CameraQualityRenderer()

    private static let spatialKernel = CIKernel(source: """
        kernel vec4 edgeAwareSpatial(
            sampler image,
            vec2 pixelStep,
            float strength,
            float edgeThreshold
        ) {
            vec2 coordinate = samplerCoord(image);
            vec4 center = sample(image, coordinate);
            vec4 n0 = sample(image, coordinate + pixelStep * vec2(-1.0, -1.0));
            vec4 n1 = sample(image, coordinate + pixelStep * vec2(0.0, -1.0));
            vec4 n2 = sample(image, coordinate + pixelStep * vec2(1.0, -1.0));
            vec4 n3 = sample(image, coordinate + pixelStep * vec2(-1.0, 0.0));
            vec4 n4 = sample(image, coordinate + pixelStep * vec2(1.0, 0.0));
            vec4 n5 = sample(image, coordinate + pixelStep * vec2(-1.0, 1.0));
            vec4 n6 = sample(image, coordinate + pixelStep * vec2(0.0, 1.0));
            vec4 n7 = sample(image, coordinate + pixelStep * vec2(1.0, 1.0));
            float centerLuma = dot(center.rgb, vec3(0.2126, 0.7152, 0.0722));
            float edgeScale = max(edgeThreshold, 0.001);
            float w0 = 1.0 / (1.0 + abs(dot(n0.rgb, vec3(0.2126, 0.7152, 0.0722)) - centerLuma) / edgeScale);
            float w1 = 1.0 / (1.0 + abs(dot(n1.rgb, vec3(0.2126, 0.7152, 0.0722)) - centerLuma) / edgeScale);
            float w2 = 1.0 / (1.0 + abs(dot(n2.rgb, vec3(0.2126, 0.7152, 0.0722)) - centerLuma) / edgeScale);
            float w3 = 1.0 / (1.0 + abs(dot(n3.rgb, vec3(0.2126, 0.7152, 0.0722)) - centerLuma) / edgeScale);
            float w4 = 1.0 / (1.0 + abs(dot(n4.rgb, vec3(0.2126, 0.7152, 0.0722)) - centerLuma) / edgeScale);
            float w5 = 1.0 / (1.0 + abs(dot(n5.rgb, vec3(0.2126, 0.7152, 0.0722)) - centerLuma) / edgeScale);
            float w6 = 1.0 / (1.0 + abs(dot(n6.rgb, vec3(0.2126, 0.7152, 0.0722)) - centerLuma) / edgeScale);
            float w7 = 1.0 / (1.0 + abs(dot(n7.rgb, vec3(0.2126, 0.7152, 0.0722)) - centerLuma) / edgeScale);
            vec3 sum = center.rgb + n0.rgb * w0 + n1.rgb * w1 + n2.rgb * w2
                + n3.rgb * w3 + n4.rgb * w4 + n5.rgb * w5 + n6.rgb * w6 + n7.rgb * w7;
            float total = 1.0 + w0 + w1 + w2 + w3 + w4 + w5 + w6 + w7;
            vec3 average = sum / total;
            return vec4(mix(center.rgb, average, min(max(strength, 0.0), 1.0)), center.a);
        }
        """)

    private static let temporalKernel = CIKernel(source: """
        kernel vec4 confidenceTemporal(
            sampler current,
            sampler candidate,
            float strength,
            float confidence,
            float ghostThreshold
        ) {
            vec4 currentPixel = sample(current, samplerCoord(current));
            vec4 candidatePixel = sample(candidate, samplerCoord(candidate));
            float residual = dot(abs(candidatePixel.rgb - currentPixel.rgb), vec3(0.2126, 0.7152, 0.0722));
            float agreement = 1.0 - min(1.0, residual / max(ghostThreshold, 0.001));
            float weight = min(max(strength * confidence * agreement, 0.0), 0.5);
            return vec4(mix(currentPixel.rgb, candidatePixel.rgb, weight), currentPixel.a);
        }
        """)

    private let lutRenderer: CameraLUTRenderer
    private let decisionResolver: QualityDecisionResolver

    public init(
        lutRenderer: CameraLUTRenderer = .shared,
        decisionResolver: QualityDecisionResolver = QualityDecisionResolver()
    ) {
        self.lutRenderer = lutRenderer
        self.decisionResolver = decisionResolver
    }

    public func process(
        _ source: CIImage,
        options: CameraQualityRenderOptions = CameraQualityRenderOptions(),
        lut: CubeLUT? = nil,
        lutIntensity: Double = 0,
        preparedCube: CameraPreparedLUTCube? = nil,
        colorContract: CameraImageColorContract = .displayP3SDR,
        noiseProfile: NoiseProfileSnapshot? = nil,
        qualityPlan: QualityProcessingPlan? = nil,
        thermal: ThermalState = .nominal,
        motionScore: Double? = nil,
        frameWindow: [CIImage] = [],
        ghostConfidence: Double? = nil,
        occlusionConfidence: Double? = nil
    ) throws -> CameraQualityRenderResult {
        var image = source
        var appliedFeatures: [String] = []
        let resolvedProfile = qualityPlan?.noiseProfile ?? noiseProfile
        let resolvedPlan = qualityPlan ?? resolvedProfile.map {
            QualityPlanBuilder().makePlan(
                settings: .default,
                snapshot: $0,
                thermal: thermal,
                motionScore: motionScore
            )
        }
        let boundedFrames: [CIImage]
        if let resolvedPlan {
            boundedFrames = frameWindow.isEmpty
                ? [source]
                : Array(frameWindow.prefix(resolvedPlan.maximumFrameCount))
        } else {
            boundedFrames = [source]
        }
        let measuredGhostConfidence = ghostConfidence ?? 0
        let measuredOcclusionConfidence = occlusionConfidence ?? 0
        var decision = if let resolvedPlan {
            decisionResolver.resolve(
                plan: resolvedPlan,
                thermal: thermal,
                motionScore: motionScore ?? resolvedProfile?.motionScore ?? 0,
                ghostConfidence: ghostConfidence,
                occlusionConfidence: occlusionConfidence,
                availableFrameCount: boundedFrames.count,
                outputColor: colorContract.output,
                processingPassAvailable: resolvedProfile != nil || resolvedPlan.qualityLevel == .q0
            )
        } else {
            QualityDecisionReadback.native(outputColor: colorContract.output)
        }
        if let resolvedPlan,
           resolvedProfile == nil,
           resolvedPlan.qualityLevel != .q0 {
            decision = decisionResolver.makeReadback(
                plan: resolvedPlan,
                appliedLevel: .q0,
                reason: "noise_snapshot_missing",
                selectedFrameCount: 1,
                ghostConfidence: measuredGhostConfidence,
                occlusionConfidence: measuredOcclusionConfidence,
                outputColor: colorContract.output,
                appliedStages: resolvedPlan.stages(for: .q0)
            )
        }
        var qualityStagesApplied: [ProcessingStage] = []

        let allowsQualityPasses = resolvedPlan == nil || decision.appliedLevel != .q0
        if options.automaticAdjustment, allowsQualityPasses {
            image = applyAutomaticAdjustment(to: image, quality: options.quality)
            appliedFeatures.append("shotguide_auto_adjustment")
        }
        if options.hdrLikeTone,
           options.quality != .economy,
           allowsQualityPasses,
           resolvedPlan == nil || decision.appliedStages.contains(.hdrToneMap) {
            image = applyHDRLikeTone(to: image, quality: options.quality)
            appliedFeatures.append("shotguide_hdr_like_tone")
            qualityStagesApplied.append(.hdrToneMap)
        }
        if options.lowLightRecovery, usesExpensiveFilters(options.quality), allowsQualityPasses {
            image = applyLowLightRecovery(to: image, quality: options.quality)
            appliedFeatures.append("shotguide_low_light_recovery")
        }

        if let resolvedPlan,
           let profile = resolvedProfile,
           profile.resolvedStrength > 0.001,
           decision.appliedLevel != .q0 {
            let requestedDenoiseStages = decision.appliedStages.filter {
                $0 == .spatialDenoise || $0 == .temporalDenoise
            }
            var spatialApplied = false
            if requestedDenoiseStages.contains(.spatialDenoise) {
                if let spatial = applySpatialDenoise(
                    to: image,
                    amount: profile.resolvedStrength
                ) {
                    image = spatial
                    spatialApplied = true
                    qualityStagesApplied.append(.spatialDenoise)
                    appliedFeatures.append("shotguide_spatial_denoise")
                } else if decision.appliedLevel == .q2 {
                    decision = decisionResolver.makeReadback(
                        plan: resolvedPlan,
                        appliedLevel: .q1,
                        reason: "spatial_unavailable",
                        selectedFrameCount: boundedFrames.count,
                        ghostConfidence: measuredGhostConfidence,
                        occlusionConfidence: measuredOcclusionConfidence,
                        outputColor: colorContract.output,
                        appliedStages: resolvedPlan.stages(for: .q1).filter { $0 != .spatialDenoise }
                    )
                } else {
                    image = source
                    qualityStagesApplied.removeAll()
                    appliedFeatures.removeAll {
                        $0 == "shotguide_auto_adjustment"
                            || $0 == "shotguide_hdr_like_tone"
                            || $0 == "shotguide_low_light_recovery"
                    }
                    decision = decisionResolver.makeReadback(
                        plan: resolvedPlan,
                        appliedLevel: .q0,
                        reason: "spatial_unavailable",
                        selectedFrameCount: 1,
                        ghostConfidence: measuredGhostConfidence,
                        occlusionConfidence: measuredOcclusionConfidence,
                        outputColor: colorContract.output,
                        appliedStages: resolvedPlan.stages(for: .q0)
                    )
                }
            }

            if decision.appliedLevel != .q0,
               decision.appliedStages.contains(.temporalDenoise),
               boundedFrames.count > 1,
               let temporal = applyTemporalDenoise(
                   current: image,
                   candidates: boundedFrames.dropFirst(),
                   amount: profile.resolvedStrength,
                   confidence: min(measuredGhostConfidence, measuredOcclusionConfidence)
               ) {
                image = temporal
                qualityStagesApplied.append(.temporalDenoise)
                appliedFeatures.append("shotguide_temporal_denoise")
            } else if decision.appliedLevel != .q0,
                      decision.appliedStages.contains(.temporalDenoise),
                      boundedFrames.count <= 1 {
                decision = decisionResolver.makeReadback(
                    plan: resolvedPlan,
                    appliedLevel: decision.appliedLevel,
                    reason: "temporal_window_unavailable",
                    selectedFrameCount: boundedFrames.count,
                    ghostConfidence: measuredGhostConfidence,
                    occlusionConfidence: measuredOcclusionConfidence,
                    outputColor: colorContract.output,
                    appliedStages: decision.appliedStages.filter { $0 != .temporalDenoise }
                )
            } else if decision.appliedLevel != .q0,
                      decision.appliedStages.contains(.temporalDenoise),
                      boundedFrames.count > 1 {
                let fallbackLevel: QualityLevel = decision.appliedLevel == .q2 ? .q1 : .q0
                let fallbackStages = resolvedPlan.stages(for: fallbackLevel).filter {
                    $0 != .temporalDenoise
                }
                decision = decisionResolver.makeReadback(
                    plan: resolvedPlan,
                    appliedLevel: fallbackLevel,
                    reason: "temporal_unavailable",
                    selectedFrameCount: spatialApplied ? boundedFrames.count : 1,
                    ghostConfidence: measuredGhostConfidence,
                    occlusionConfidence: measuredOcclusionConfidence,
                    outputColor: colorContract.output,
                    appliedStages: fallbackStages
                )
                if fallbackLevel == .q0 {
                    image = source
                    qualityStagesApplied.removeAll()
                    appliedFeatures.removeAll {
                        $0 == "shotguide_auto_adjustment"
                            || $0 == "shotguide_hdr_like_tone"
                            || $0 == "shotguide_low_light_recovery"
                    }
                }
            }

            if !spatialApplied,
               decision.appliedLevel == .q1,
               decision.appliedStages.contains(.spatialDenoise),
               let spatial = applySpatialDenoise(to: source, amount: profile.resolvedStrength) {
                image = spatial
                qualityStagesApplied.append(.spatialDenoise)
                appliedFeatures.append("shotguide_spatial_denoise")
            }
        }

        image = applyStyle(options.style, to: image, quality: options.quality)
        if options.style != .natural {
            appliedFeatures.append("shotguide_style_\(options.style.rawValue)")
        }
        if let lut, lutIntensity > 0 {
            image = try lutRenderer.filteredImage(
                image,
                lut: lut,
                intensity: lutIntensity,
                colorContract: colorContract,
                preparedCube: preparedCube
            )
            appliedFeatures.append("shotguide_lut_\(lut.descriptor.identifier)")
        }
        if resolvedPlan != nil {
            let actualStages = decision.appliedStages.filter {
                qualityStagesApplied.contains($0) || $0 == .colorManagement || $0 == .outputEncode
            }
            decision = decisionResolver.makeReadback(
                plan: resolvedPlan!,
                appliedLevel: decision.appliedLevel,
                reason: decision.reason,
                selectedFrameCount: decision.selectedFrameCount,
                ghostConfidence: decision.ghostConfidence,
                occlusionConfidence: decision.occlusionConfidence,
                outputColor: colorContract.output,
                appliedStages: actualStages
            )
        }
        return CameraQualityRenderResult(
            image: image,
            appliedFeatures: appliedFeatures,
            colorContract: colorContract,
            decision: decision
        )
    }

    private func applySpatialDenoise(to image: CIImage, amount: Double) -> CIImage? {
        guard let kernel = Self.spatialKernel else { return nil }
        let extent = image.extent
        guard !extent.isEmpty else { return nil }
        let threshold = max(0.025, min(0.18, amount * 0.35))
        let output = kernel.apply(
            extent: extent,
            roiCallback: { _, rect in rect.insetBy(dx: -1, dy: -1) },
            arguments: [
                image.clampedToExtent(),
                CIVector(x: 1, y: 1),
                NSNumber(value: min(max(amount, 0), 1)),
                NSNumber(value: threshold)
            ]
        )
        return output?.cropped(to: extent)
    }

    private func applyTemporalDenoise(
        current: CIImage,
        candidates: ArraySlice<CIImage>,
        amount: Double,
        confidence: Double
    ) -> CIImage? {
        guard let kernel = Self.temporalKernel, !current.extent.isEmpty else { return nil }
        var output = current
        let temporalWeight = min(max(amount * 0.65, 0), 0.35)
        let safeConfidence = min(max(confidence.isFinite ? confidence : 0, 0), 1)
        for candidate in candidates {
            guard !candidate.extent.isEmpty else { return nil }
            let fused = kernel.apply(
                extent: current.extent,
                roiCallback: { _, rect in rect },
                arguments: [
                    output.clampedToExtent(),
                    candidate.clampedToExtent(),
                    NSNumber(value: temporalWeight),
                    NSNumber(value: safeConfidence),
                    NSNumber(value: 0.08)
                ]
            )
            guard let fused else { return nil }
            output = fused.cropped(to: current.extent)
        }
        return output
    }

    private func usesExpensiveFilters(_ quality: CameraRenderQuality) -> Bool {
        quality == .enhanced || quality == .maximum
    }

    private func applyAutomaticAdjustment(
        to image: CIImage,
        quality: CameraRenderQuality
    ) -> CIImage {
        let filter = CIFilter(name: "CIColorControls")
        filter?.setValue(image, forKey: kCIInputImageKey)
        filter?.setValue(quality == .economy ? 1.01 : 1.03, forKey: kCIInputContrastKey)
        filter?.setValue(quality == .maximum ? 1.04 : 1.02, forKey: kCIInputSaturationKey)
        return filter?.outputImage ?? image
    }

    private func applyHDRLikeTone(
        to image: CIImage,
        quality: CameraRenderQuality
    ) -> CIImage {
        let filter = CIFilter(name: "CIHighlightShadowAdjust")
        filter?.setValue(image, forKey: kCIInputImageKey)
        filter?.setValue(quality == .maximum ? 0.65 : 0.45, forKey: "inputHighlightAmount")
        filter?.setValue(quality == .maximum ? 0.55 : 0.35, forKey: "inputShadowAmount")
        return filter?.outputImage ?? image
    }

    private func applyLowLightRecovery(
        to image: CIImage,
        quality: CameraRenderQuality
    ) -> CIImage {
        let exposure = CIFilter(name: "CIExposureAdjust")
        exposure?.setValue(image, forKey: kCIInputImageKey)
        exposure?.setValue(quality == .maximum ? 0.55 : 0.35, forKey: kCIInputEVKey)
        let exposed = exposure?.outputImage ?? image

        let noise = CIFilter(name: "CINoiseReduction")
        noise?.setValue(exposed, forKey: kCIInputImageKey)
        noise?.setValue(quality == .maximum ? 0.03 : 0.02, forKey: "inputNoiseLevel")
        noise?.setValue(quality == .maximum ? 0.45 : 0.25, forKey: "inputSharpness")
        return noise?.outputImage ?? exposed
    }

    private func applyStyle(
        _ style: CameraRenderStyle,
        to image: CIImage,
        quality: CameraRenderQuality
    ) -> CIImage {
        guard style != .natural else { return image }
        let filter = CIFilter(name: "CIColorControls")
        filter?.setValue(image, forKey: kCIInputImageKey)
        switch style {
        case .natural:
            return image
        case .warm:
            filter?.setValue(1.08, forKey: kCIInputSaturationKey)
            filter?.setValue(0.03, forKey: kCIInputBrightnessKey)
        case .cool:
            filter?.setValue(0.94, forKey: kCIInputSaturationKey)
            filter?.setValue(-0.02, forKey: kCIInputBrightnessKey)
        case .highContrast:
            filter?.setValue(1.22, forKey: kCIInputContrastKey)
            filter?.setValue(quality == .maximum ? 1.05 : 1, forKey: kCIInputSaturationKey)
        case .monochrome:
            filter?.setValue(0, forKey: kCIInputSaturationKey)
            filter?.setValue(1.08, forKey: kCIInputContrastKey)
        }
        return filter?.outputImage ?? image
    }
}
