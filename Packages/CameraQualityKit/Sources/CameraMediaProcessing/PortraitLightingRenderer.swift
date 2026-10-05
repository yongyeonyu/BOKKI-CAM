import CoreImage
import CoreVideo
import Foundation
import Vision

public struct PortraitLightingRenderResult {
    public let image: CIImage
    public let status: PortraitLightingStatus
}

/// Public-API approximation of Portrait Lighting. The renderer only changes
/// pixels inside a documented depth, portrait-matte, or Vision person mask.
/// A missing mask leaves the native image untouched and reports why.
public enum PortraitLightingRenderer {
    public static func render(
        image: CIImage,
        effect: PortraitLightingEffect,
        intensity: Double,
        depthPixelBuffer: CVPixelBuffer? = nil,
        portraitEffectsMattePixelBuffer: CVPixelBuffer? = nil,
        segmentationQuality: VNGeneratePersonSegmentationRequest.QualityLevel =
            CameraPersonMaskQualityPolicy.quality(for: .stillPhoto)
    ) -> PortraitLightingRenderResult {
        render(
            image: image,
            effect: effect,
            intensity: intensity,
            depthPixelBuffer: depthPixelBuffer,
            portraitEffectsMattePixelBuffer: portraitEffectsMattePixelBuffer,
            personMask: nil,
            allowVisionFallback: true,
            segmentationQuality: segmentationQuality
        )
    }

    /// Renders a live preview from an already computed person mask. The
    /// caller owns mask cadence, so this overload never runs Vision per frame.
    public static func render(
        image: CIImage,
        effect: PortraitLightingEffect,
        intensity: Double,
        personMask: CIImage
    ) -> PortraitLightingRenderResult {
        render(
            image: image,
            effect: effect,
            intensity: intensity,
            depthPixelBuffer: nil,
            portraitEffectsMattePixelBuffer: nil,
            personMask: personMask,
            allowVisionFallback: false,
            segmentationQuality: CameraPersonMaskQualityPolicy.quality(for: .livePreview)
        )
    }

    private static func render(
        image: CIImage,
        effect: PortraitLightingEffect,
        intensity: Double,
        depthPixelBuffer: CVPixelBuffer?,
        portraitEffectsMattePixelBuffer: CVPixelBuffer?,
        personMask: CIImage?,
        allowVisionFallback: Bool,
        segmentationQuality: VNGeneratePersonSegmentationRequest.QualityLevel
    ) -> PortraitLightingRenderResult {
        let amount = min(max(intensity, 0), 1)
        guard !image.extent.isEmpty else {
            return PortraitLightingRenderResult(
                image: image,
                status: .unavailable(
                    effect: effect,
                    intensity: amount,
                    reason: .invalidSource
                )
            )
        }
        guard effect != .natural, amount > 0 else {
            return PortraitLightingRenderResult(
                image: image,
                status: PortraitLightingStatus(
                    effect: effect,
                    intensity: amount,
                    maskSource: .unavailable,
                    applied: false,
                    fallbackReason: nil,
                    unavailableReason: nil
                )
            )
        }

        let mask = resolveMask(
            image: image,
            depthPixelBuffer: depthPixelBuffer,
            portraitEffectsMattePixelBuffer: portraitEffectsMattePixelBuffer,
            personMask: personMask,
            allowVisionFallback: allowVisionFallback,
            segmentationQuality: segmentationQuality
        )
        guard let maskImage = mask.image else {
            return PortraitLightingRenderResult(
                image: image,
                status: PortraitLightingStatus(
                    effect: effect,
                    intensity: amount,
                    maskSource: .unavailable,
                    applied: false,
                    fallbackReason: mask.fallbackReason,
                    unavailableReason: .personMaskUnavailable
                )
            )
        }

        guard let blended = composite(image: image, background: image,
                                      personMask: maskImage, effect: effect, amount: amount) else {
            return PortraitLightingRenderResult(
                image: image,
                status: .unavailable(
                    effect: effect,
                    intensity: amount,
                    reason: .renderFailed
                )
            )
        }
        return PortraitLightingRenderResult(
            image: blended,
            status: PortraitLightingStatus(
                effect: effect,
                intensity: amount,
                maskSource: mask.source,
                applied: true,
                fallbackReason: mask.fallbackReason,
                unavailableReason: nil
            )
        )
    }

    private struct MaskResolution {
        let image: CIImage?
        let source: PortraitLightingMaskSource
        let fallbackReason: PortraitLightingUnavailableReason?
    }

    private static func resolveMask(
        image: CIImage,
        depthPixelBuffer: CVPixelBuffer?,
        portraitEffectsMattePixelBuffer: CVPixelBuffer?,
        personMask: CIImage?,
        allowVisionFallback: Bool,
        segmentationQuality: VNGeneratePersonSegmentationRequest.QualityLevel
    ) -> MaskResolution {
        if let depthPixelBuffer,
           let depth = normalizedDepthMask(
               CIImage(cvPixelBuffer: depthPixelBuffer),
               to: image.extent
           ) {
            return MaskResolution(
                image: depth,
                source: .depth,
                fallbackReason: nil
            )
        }

        if let portraitEffectsMattePixelBuffer,
           let matte = normalizedMask(
               CIImage(cvPixelBuffer: portraitEffectsMattePixelBuffer),
               to: image.extent
           ) {
            return MaskResolution(
                image: matte,
                source: .portraitEffectsMatte,
                fallbackReason: .depthUnavailable
            )
        }

        if let personMask {
            if let normalized = normalizedMask(personMask, to: image.extent) {
                return MaskResolution(
                    image: normalized
                        .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 1.5])
                        .cropped(to: image.extent),
                    source: .personSegmentation,
                    fallbackReason: .depthUnavailable
                )
            }
            return MaskResolution(
                image: nil,
                source: .unavailable,
                fallbackReason: .depthUnavailable
            )
        }

        if allowVisionFallback,
           let visionMask = personSegmentationMask(
               for: image,
               quality: segmentationQuality
           ) {
            return MaskResolution(
                image: visionMask,
                source: .personSegmentation,
                fallbackReason: .depthUnavailable
            )
        }
        return MaskResolution(
            image: nil,
            source: .unavailable,
            fallbackReason: .depthUnavailable
        )
    }

    // PORQLT1004: grade the untouched subject and mix the selected background
    // once. A pre-blended blur used as the subject made hair/shoulder edges
    // inherit blurred wall RGB and then applied the person mask a second time.
    static func composite(
        image source: CIImage,
        background originalBackground: CIImage,
        personMask mask: CIImage,
        effect: PortraitLightingEffect,
        amount: Double
    ) -> CIImage? {
        let subject: CIImage
        let background: CIImage
        switch effect {
        case .natural:
            subject = source
            background = originalBackground
        case .studio:
            subject = controls(source, brightness: 0.08, contrast: 1.06, saturation: 1.04)
            background = originalBackground
        case .contour:
            subject = controls(source, brightness: 0, contrast: 1.12, saturation: 0.92)
            background = originalBackground
        case .stage:
            subject = controls(source, brightness: 0.16, contrast: 1.08, saturation: 1.02)
            background = CIImage(color: .black).cropped(to: source.extent)
        case .stageMono:
            subject = controls(source, brightness: 0.10, contrast: 1.10, saturation: 0)
            background = CIImage(color: .black).cropped(to: source.extent)
        case .highKeyMono:
            subject = controls(source, brightness: 0.18, contrast: 1.12, saturation: 0)
            background = CIImage(color: .white).cropped(to: source.extent)
        }
        guard let foreground = blend(subject, with: source, amount: amount),
              let background = blend(background, with: originalBackground, amount: amount) else { return nil }
        return foreground.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: background,
            kCIInputMaskImageKey: mask
        ]).cropped(to: source.extent)
    }

    private static func controls(
        _ image: CIImage,
        brightness: Double,
        contrast: Double,
        saturation: Double
    ) -> CIImage {
        // PORALB1004: lighting controls are perceptual adjustments. Applying
        // contrast around 0.5 in linear RGB crushed skin shadows to black.
        // Keep compositing linear, but apply these controls in display tone.
        image.applyingFilter("CILinearToSRGBToneCurve")
            .applyingFilter("CIColorControls", parameters: [
            kCIInputBrightnessKey: brightness,
            kCIInputContrastKey: contrast,
            kCIInputSaturationKey: saturation
        ])
            .applyingFilter("CISRGBToneCurveToLinear")
            .cropped(to: image.extent)
    }

    private static func blend(
        _ effected: CIImage,
        with source: CIImage,
        amount: Double
    ) -> CIImage? {
        guard amount < 1 else { return effected.cropped(to: source.extent) }
        let intensityMask = CIImage(
            color: CIColor(red: amount, green: amount, blue: amount)
        ).cropped(to: source.extent)
        return effected.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: source,
            kCIInputMaskImageKey: intensityMask
        ]).cropped(to: source.extent)
    }

    private static func normalizedDepthMask(_ image: CIImage, to extent: CGRect) -> CIImage? {
        guard let background = CameraMaskCompositor.depthBackgroundMask(
            image, threshold: 0.5, isDisparity: false, to: extent),
            let person = normalizedMask(background.applyingFilter("CIColorInvert"), to: extent) else { return nil }
        return person.applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 1.5]).cropped(to: extent)
    }

    private static func normalizedMask(_ image: CIImage, to extent: CGRect) -> CIImage? {
        guard !image.extent.isEmpty else { return nil }
        let scale = max(extent.width / max(image.extent.width, 1), extent.height / max(image.extent.height, 1))
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let aligned = scaled.transformed(by: CGAffineTransform(
            translationX: extent.midX - scaled.extent.midX,
            y: extent.midY - scaled.extent.midY
        ))
        return aligned
            .applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 0
            ])
            // PORFIX1003: confidence is a blend weight, not image contrast.
            // Contrast 1.2 changed opaque/empty masks to 1.1/-0.1, making
            // high-key backgrounds subtract from dark faces and clip to black.
            .applyingFilter("CIColorClamp", parameters: [
                "inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)
            ])
            .cropped(to: extent)
    }

    private static func personSegmentationMask(
        for image: CIImage,
        quality: VNGeneratePersonSegmentationRequest.QualityLevel
    ) -> CIImage? {
        let background: CIImage?
        do {
            background = try CameraPersonMaskRenderer.backgroundMask(for: image, quality: quality)
        } catch {
            return nil
        }
        guard let background,
              let person = normalizedMask(background.applyingFilter("CIColorInvert"), to: image.extent) else { return nil }
        return person.applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 1.5]).cropped(to: image.extent)
    }
}
