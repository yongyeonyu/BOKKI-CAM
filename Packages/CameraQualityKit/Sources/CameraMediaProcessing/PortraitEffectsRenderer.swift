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
        var output = image
        var blurred = false
        if let apertureFNumber {
            let radius = blurRadius(fNumber: apertureFNumber, extent: image.extent)
            if radius > 0, !image.extent.isEmpty {
                let background = image.clampedToExtent()
                    .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
                    .cropped(to: image.extent)
                output = background.applyingFilter("CIBlendWithMask", parameters: [
                    kCIInputBackgroundImageKey: image,
                    kCIInputMaskImageKey: mask
                ]).cropped(to: image.extent)
                blurred = true
            }
        }
        let lightingResult = PortraitLightingRenderer.render(
            image: output,
            effect: lighting,
            intensity: lightingIntensity,
            personMask: mask.applyingFilter("CIColorInvert").cropped(to: image.extent)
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
}
