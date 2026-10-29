import CoreImage
import Foundation

public enum CameraMaskCompositor {
    // PORMAT1003: normalized depth is a relative plane, not a person silhouette.
    // In particular, missing depth becomes zero/near and can keep background
    // islands sharp. Portrait therefore requires a matte or semantic person mask.
    public static func selectPortraitBackgroundMask(
        portraitEffectsMatteMask: CIImage?,
        visionMask: @autoclosure () -> CIImage?
    ) -> (mask: CIImage, source: PortraitLightingMaskSource)? {
        if let portraitEffectsMatteMask { return (portraitEffectsMatteMask, .portraitEffectsMatte) }
        guard let visionMask = visionMask() else { return nil }
        return (visionMask, .personSegmentation)
    }

    public static func selectBackgroundMask(
        depthMask: CIImage?,
        portraitEffectsMatteMask: CIImage?,
        visionMask: @autoclosure () -> CIImage?
    ) -> (mask: CIImage, source: String)? {
        if let depthMask { return (mask: depthMask, source: "avdepthdata") }
        if let portraitEffectsMatteMask {
            return (mask: portraitEffectsMatteMask, source: "portrait_effects_matte")
        }
        guard let visionMask = visionMask() else { return nil }
        return (mask: visionMask, source: "vision_person_segmentation")
    }

    public static func blendedImage(
        source: CIImage,
        filtered: CIImage,
        backgroundMask: CIImage
    ) -> CIImage? {
        guard !source.extent.isEmpty else { return nil }
        return filtered.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: source,
            kCIInputMaskImageKey: backgroundMask.extent == source.extent
                ? backgroundMask
                : normalizedMask(backgroundMask, to: source.extent)
        ]).cropped(to: source.extent)
    }

    public static func depthBackgroundMask(
        _ depth: CIImage,
        threshold: Float,
        isDisparity: Bool,
        to extent: CGRect
    ) -> CIImage? {
        guard threshold.isFinite, threshold > 0, !depth.extent.isEmpty else { return nil }
        let width = max(Double(threshold) * 0.18, 0.01)
        let magnitude = 1 / width
        let slope = isDisparity ? -magnitude : magnitude
        let bias = 0.5 - slope * Double(threshold)
        let geometry = normalizedMask(depth, to: extent)
        return geometry.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: slope, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: slope, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: slope, y: 0, z: 0, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: bias, y: bias, z: bias, w: 1)
        ])
        .applyingFilter("CIColorClamp", parameters: [
            "inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)
        ])
        // PRVBLR1028B: the biased matrix made the extent infinite; crop and clamp so the
        // edge blur replicates the frame's own depth instead of reading zeros outside it.
        .cropped(to: extent)
        .clampedToExtent()
        .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 2])
        .cropped(to: extent)
    }

    public static func normalizedMask(_ mask: CIImage, to extent: CGRect) -> CIImage {
        let scaleX = extent.width / max(mask.extent.width, 1)
        let scaleY = extent.height / max(mask.extent.height, 1)
        let scaled = mask.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
        return scaled.transformed(by: CGAffineTransform(
            translationX: extent.minX - scaled.extent.minX,
            y: extent.minY - scaled.extent.minY
        )).cropped(to: extent)
    }
}
