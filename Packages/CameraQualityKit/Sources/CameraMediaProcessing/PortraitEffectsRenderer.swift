import CameraQualityRender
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
    // REVTOP1027: the three CIKL colour kernels were replaced. Mask endpoint
    // snapping and the normalisation divide run as Metal compute kernels
    // (CameraMetalImageKernels); the background weighting is exact with
    // built-in Porter-Duff filters (see `weightedBackground`).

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
        maskSource: PortraitLightingMaskSource = .personSegmentation,
        builtInNormalization: Bool = false
    ) -> PortraitEffectsRenderResult {
        let amount = lightingIntensity.isFinite ? min(max(lightingIntensity, 0), 1) : 0
        if apertureFNumber == nil, lighting == .natural || amount == 0 {
            return PortraitEffectsRenderResult(image: image, backgroundBlurApplied: false,
                lightingStatus: PortraitLightingStatus(effect: lighting, intensity: amount,
                    maskSource: maskSource, applied: false, fallbackReason: nil, unavailableReason: nil))
        }
        // PRVBLR1028B: a colour clamp or a biased colour matrix turns the transparent surround
        // into opaque pixels, which gives the image an infinite extent; `clampedToExtent()`
        // then does nothing and every blur below reads zeros outside the frame. The crop keeps
        // the mask's extent at the image so the edge pixels are replicated instead.
        let mask = CameraMaskCompositor.normalizedMask(backgroundMask, to: image.extent)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
            .applyingFilter("CIColorClamp", parameters: [
                "inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)
            ])
            .cropped(to: image.extent)
        // PORMAT1003: a small image-relative feather removes hard cutout steps
        // without expanding the subject into a wide, sharp background halo.
        let edgeRadius = min(3, max(0.5, max(image.extent.width, image.extent.height) / 1920 * 1.25))
        let featheredMask = mask.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: edgeRadius])
            .cropped(to: image.extent)
        // PORQLT1004: Gaussian tails below the matte's quantization floor
        // must not recolor opaque subject pixels well away from the edge.
        let blendMask = CameraMetalImageKernels.portraitMaskEndpoints(featheredMask, extent: image.extent)
            ?? featheredMask
        var background = image
        var blurred = false
        if let apertureFNumber {
            let radius = blurRadius(fNumber: apertureFNumber, extent: image.extent)
            if radius > 0, !image.extent.isEmpty {
                guard let blurredBackground = blurredBackground(image: image, mask: mask, radius: radius,
                                                                builtInNormalization: builtInNormalization) else {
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

    private static func blurredBackground(image: CIImage, mask: CIImage, radius: Double,
                                          builtInNormalization: Bool) -> CIImage? {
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
        ]).cropped(to: image.extent)   // PRVBLR1028B: finite extent before clampedToExtent()
        let weighted = weightedBackground(image: image, samplingMask: samplingMask)
        let blurredColor = weighted.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .cropped(to: image.extent)
        let blurredCoverage = samplingMask.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .cropped(to: image.extent)
        if builtInNormalization {
            return builtInBackgroundNormalize(weighted: blurredColor, coverage: blurredCoverage, original: image)
        }
        return CameraMetalImageKernels.portraitBackgroundNormalize(
            weighted: blurredColor, coverage: blurredCoverage, original: image, extent: image.extent)
    }

    /// PRVBLR1028: the live preview's normalization with built-in filters only. On iPhone 18 Pro
    /// Max the Metal processor kernel drew the blurred background shifted by half a frame in the
    /// preview (Natural, Studio, Contour show it; Stage replaces the background, so it hid the
    /// error) while full-resolution stills came out right. Same math: `weighted / coverage`
    /// where coverage is non-zero, the original pixel elsewhere.
    static func builtInBackgroundNormalize(weighted: CIImage, coverage: CIImage, original: CIImage) -> CIImage {
        let extent = original.extent
        let divided = coverage.applyingFilter("CIDivideBlendMode", parameters: [
            kCIInputBackgroundImageKey: weighted
        ]).cropped(to: extent)
        // coverage > 0.0001 -> 1, else 0 (the Metal kernel's cut-off).
        let hasCoverage = coverage.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 10_000, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 10_000, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 10_000, y: 0, z: 0, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: -1, y: -1, z: -1, w: 1)
        ]).applyingFilter("CIColorClamp", parameters: [
            "inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)
        ]).cropped(to: extent)
        return divided.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: original,
            kCIInputMaskImageKey: hasCoverage
        ]).cropped(to: extent)
    }

    // PORMAT1003: normalized convolution uses only background RGB samples.
    // A whole-frame blur spreads skin/hair/shirt colors outside the person.
    /// `vec4(image.rgb * mask.r, 1)` on premultiplied pixels.
    /// REVTOP1027: compositing over opaque black keeps premultiplied RGB and
    /// sets alpha to 1; multiply compositing with the opaque grey mask
    /// (`s*d + s*(1-da) + d*(1-sa)` with sa = da = 1) then yields
    /// `mask * rgb` with alpha 1, exactly what the CIKL kernel returned.
    static func weightedBackground(image: CIImage, samplingMask: CIImage) -> CIImage {
        let opaque = image.composited(over: CIImage(color: .black).cropped(to: image.extent))
        return samplingMask
            .applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: opaque])
            .cropped(to: image.extent)
    }
}
