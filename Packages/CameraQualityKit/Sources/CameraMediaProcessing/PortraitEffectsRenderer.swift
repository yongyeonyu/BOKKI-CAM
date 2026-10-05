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
    private static let cleanMaskKernel = CIColorKernel(source: """
        kernel vec4 portraitMaskEndpoints(__sample mask) {
            float value = clamp(mask.r, 0.0, 1.0);
            if (value < 0.001) { value = 0.0; }
            if (value > 0.999) { value = 1.0; }
            return vec4(value, value, value, 1.0);
        }
        """)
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
        let amount = lightingIntensity.isFinite ? min(max(lightingIntensity, 0), 1) : 0
        if apertureFNumber == nil, lighting == .natural || amount == 0 {
            return PortraitEffectsRenderResult(image: image, backgroundBlurApplied: false,
                lightingStatus: PortraitLightingStatus(effect: lighting, intensity: amount,
                    maskSource: maskSource, applied: false, fallbackReason: nil, unavailableReason: nil))
        }
        let mask = CameraMaskCompositor.normalizedMask(backgroundMask, to: image.extent)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
            .applyingFilter("CIColorClamp", parameters: [
                "inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)
            ])
        // PORMAT1003: a small image-relative feather removes hard cutout steps
        // without expanding the subject into a wide, sharp background halo.
        let edgeRadius = min(3, max(0.5, max(image.extent.width, image.extent.height) / 1920 * 1.25))
        let featheredMask = mask.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: edgeRadius])
            .cropped(to: image.extent)
        // PORQLT1004: Gaussian tails below the matte's quantization floor
        // must not recolor opaque subject pixels well away from the edge.
        let blendMask = cleanMaskKernel?.apply(extent: image.extent, arguments: [featheredMask]) ?? featheredMask
        var background = image
        var blurred = false
        if let apertureFNumber {
            let radius = blurRadius(fNumber: apertureFNumber, extent: image.extent)
            if radius > 0, !image.extent.isEmpty {
                guard let blurredBackground = blurredBackground(image: image, mask: mask, radius: radius) else {
                    return PortraitEffectsRenderResult(image: image, backgroundBlurApplied: false,
                        lightingStatus: .unavailable(effect: lighting, intensity: lightingIntensity, reason: .renderFailed))
                }
                background = blurredBackground
                blurred = true
            }
        }
        guard let output = PortraitLightingRenderer.composite(
            image: image, background: background,
            personMask: blendMask.applyingFilter("CIColorInvert").cropped(to: image.extent),
            effect: lighting, amount: amount
        ) else {
            return PortraitEffectsRenderResult(image: image, backgroundBlurApplied: false,
                lightingStatus: .unavailable(effect: lighting, intensity: amount, reason: .renderFailed))
        }
        return PortraitEffectsRenderResult(
            image: output,
            backgroundBlurApplied: blurred,
            lightingStatus: PortraitLightingStatus(
                effect: lighting,
                intensity: amount,
                maskSource: maskSource,
                applied: lighting != .natural && amount > 0,
                fallbackReason: maskSource == .depth ? nil : .depthUnavailable,
                unavailableReason: nil
            )
        )
    }

    private static func blurredBackground(image: CIImage, mask: CIImage, radius: Double) -> CIImage? {
        // PORQLT1004: ambiguous edge RGB already contains the person. It may
        // blend at the silhouette, but must not seed the background blur.
        let samplingMask = mask.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 10, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 10, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 10, y: 0, z: 0, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: -9, y: -9, z: -9, w: 1)
        ]).applyingFilter("CIColorClamp", parameters: [
            "inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)
        ])
        guard let weighted = weightedBackgroundKernel?.apply(extent: image.extent, arguments: [image, samplingMask]) else {
            return nil
        }
        let blurredColor = weighted.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .cropped(to: image.extent)
        let blurredCoverage = samplingMask.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .cropped(to: image.extent)
        return normalizedBackgroundKernel?.apply(extent: image.extent,
            arguments: [blurredColor, blurredCoverage, image])
    }
}
