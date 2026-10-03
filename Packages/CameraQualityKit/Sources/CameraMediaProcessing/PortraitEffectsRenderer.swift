import CoreImage
import Foundation

public struct PortraitEffectsRenderResult {
    public let image: CIImage
    public let backgroundBlurApplied: Bool
    public let lightingStatus: PortraitLightingStatus
}

/// PORTRA1003: the same mask and image-relative blur are used in preview and
/// full-resolution stills. The original subject stays sharp. No Vision work
/// occurs here; callers own mask generation, cadence, and codec encoding.
public enum PortraitEffectsRenderer {
    // PORMAT1003: normalized convolution uses only background RGB samples.
    // A whole-frame blur spreads skin/hair/shirt colors outside the person.
    private static let weightedBackgroundKernel = CIColorKernel(source: """
        kernel vec4 portraitBackgroundWeight(__sample image, __sample mask) {
            return vec4(image.rgb * mask.r, 1.0);
        }
        """)
    private static let normalizedBackgroundKernel = CIColorKernel(source: """
        kernel vec4 portraitBackgroundNormalize(__sample weighted, __sample coverage, __sample original) {
            if (coverage.r <= 0.0001) { return original; }
            return vec4(weighted.rgb / coverage.r, original.a);
        }
        """)

    public static func blurRadius(fNumber: Double, extent: CGRect) -> Double {
        guard fNumber.isFinite, !extent.isEmpty else { return 0 }
        let aperture = min(max(fNumber, 1.4), 16)
        let strength = (1 / aperture - 1 / 16.0) / (1 / 1.4 - 1 / 16.0)
        return min(96, max(extent.width, extent.height) / 1920 * 48 * strength)
    }

    public static func render(
        image: CIImage,
        backgroundMask: CIImage,
        apertureFNumber: Double?,
        lighting: PortraitLightingEffect,
        lightingIntensity: Double,
        maskSource: PortraitLightingMaskSource = .personSegmentation
    ) -> PortraitEffectsRenderResult {
        let mask = CameraMaskCompositor.normalizedMask(backgroundMask, to: image.extent)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
            .applyingFilter("CIColorClamp", parameters: [
                "inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)
            ])
        // PORMAT1003: a small image-relative feather removes hard cutout steps
        // without expanding the subject into a wide, sharp background halo.
        let edgeRadius = min(3, max(0.5, max(image.extent.width, image.extent.height) / 1920 * 1.25))
        let blendMask = mask.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: edgeRadius])
            .cropped(to: image.extent)
        var output = image
        var blurred = false
        if let apertureFNumber {
            let radius = blurRadius(fNumber: apertureFNumber, extent: image.extent)
            if radius > 0, !image.extent.isEmpty {
                guard let background = blurredBackground(image: image, mask: mask, radius: radius) else {
                    return PortraitEffectsRenderResult(image: image, backgroundBlurApplied: false,
                        lightingStatus: .unavailable(effect: lighting, intensity: lightingIntensity, reason: .renderFailed))
                }
                output = background.applyingFilter("CIBlendWithMask", parameters: [
                    kCIInputBackgroundImageKey: image,
                    kCIInputMaskImageKey: blendMask
                ]).cropped(to: image.extent)
                blurred = true
            }
        }
        let lightingResult = PortraitLightingRenderer.render(
            image: output,
            effect: lighting,
            intensity: lightingIntensity,
            personMask: blendMask.applyingFilter("CIColorInvert").cropped(to: image.extent)
        )
        return PortraitEffectsRenderResult(
            image: lightingResult.image,
            backgroundBlurApplied: blurred,
            lightingStatus: PortraitLightingStatus(
                effect: lightingResult.status.effect,
                intensity: lightingResult.status.intensity,
                maskSource: maskSource,
                applied: lightingResult.status.applied,
                fallbackReason: maskSource == .depth ? nil : .depthUnavailable,
                unavailableReason: lightingResult.status.unavailableReason
            )
        )
    }

    private static func blurredBackground(image: CIImage, mask: CIImage, radius: Double) -> CIImage? {
        guard let weighted = weightedBackgroundKernel?.apply(extent: image.extent, arguments: [image, mask]) else {
            return nil
        }
        let blurredColor = weighted.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .cropped(to: image.extent)
        let blurredCoverage = mask.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .cropped(to: image.extent)
        return normalizedBackgroundKernel?.apply(extent: image.extent,
            arguments: [blurredColor, blurredCoverage, image])
    }
}
