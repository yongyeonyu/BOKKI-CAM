import CoreImage
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

struct PortraitLightingRenderResult {
    let image: CIImage
    let status: PortraitLightingStatus
}

/// Public-API approximation of Portrait Lighting. The renderer only changes
/// pixels inside a documented depth, portrait-matte, or Vision person mask.
/// A missing mask leaves the native image untouched and reports why.
enum PortraitLightingRenderer {
    static func render(
        image: CIImage,
        effect: PortraitLightingEffect,
        intensity: Double,
        depthPixelBuffer: CVPixelBuffer? = nil,
        portraitEffectsMattePixelBuffer: CVPixelBuffer? = nil,
        segmentationQuality: VNGeneratePersonSegmentationRequest.QualityLevel = .fast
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
    static func render(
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
            segmentationQuality: .fast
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

        guard let effected = apply(effect, to: image, mask: maskImage),
              let blended = blend(effected, with: image, mask: maskImage, amount: amount) else {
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

    static func render(
        imageData: Data,
        effect: PortraitLightingEffect,
        intensity: Double,
        depthData: Data? = nil,
        portraitEffectsMatteData: Data? = nil,
        codec: CapturePhotoCodec,
        segmentationQuality: VNGeneratePersonSegmentationRequest.QualityLevel = .accurate
    ) -> (data: Data, status: PortraitLightingStatus) {
        let amount = min(max(intensity, 0), 1)
        guard codec != .raw || effect == .natural || amount == 0 else {
            return (
                imageData,
                .unavailable(
                    effect: effect,
                    intensity: amount,
                    reason: .unsupportedCodec
                )
            )
        }
        guard let source = CIImage(data: imageData, options: [.applyOrientationProperty: true]) else {
            return (
                imageData,
                .unavailable(
                    effect: effect,
                    intensity: amount,
                    reason: .invalidSource
                )
            )
        }
        let depth = depthData.flatMap(pixelBuffer(from:))
        let matte = portraitEffectsMatteData.flatMap(pixelBuffer(from:))
        let result = render(
            image: source,
            effect: effect,
            intensity: amount,
            depthPixelBuffer: depth,
            portraitEffectsMattePixelBuffer: matte,
            segmentationQuality: segmentationQuality
        )
        guard result.status.applied else { return (imageData, result.status) }
        guard let encoded = encode(result.image, codec: codec, sourceData: imageData) else {
            return (imageData, .unavailable(effect: effect, intensity: amount, reason: .renderFailed))
        }
        return (encoded, result.status)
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

    private static func apply(
        _ effect: PortraitLightingEffect,
        to source: CIImage,
        mask: CIImage
    ) -> CIImage? {
        let subject: CIImage
        let background: CIImage
        switch effect {
        case .natural:
            return source
        case .studio:
            subject = controls(source, brightness: 0.08, contrast: 1.06, saturation: 1.04)
            return subject.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: source,
                kCIInputMaskImageKey: mask
            ]).cropped(to: source.extent)
        case .contour:
            subject = controls(source, brightness: -0.02, contrast: 1.24, saturation: 0.92)
            return subject.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: source,
                kCIInputMaskImageKey: mask
            ]).cropped(to: source.extent)
        case .stage:
            subject = controls(source, brightness: 0.16, contrast: 1.08, saturation: 1.02)
            background = controls(source, brightness: -0.34, contrast: 1.02, saturation: 0.78)
            return subject.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: background,
                kCIInputMaskImageKey: mask
            ]).cropped(to: source.extent)
        case .stageMono:
            subject = controls(source, brightness: 0.10, contrast: 1.10, saturation: 0)
            background = controls(source, brightness: -0.42, contrast: 1.04, saturation: 0)
            return subject.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: background,
                kCIInputMaskImageKey: mask
            ]).cropped(to: source.extent)
        case .highKeyMono:
            subject = controls(source, brightness: 0.10, contrast: 1.12, saturation: 0)
            background = controls(source, brightness: 0.42, contrast: 0.88, saturation: 0)
            return subject.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: background,
                kCIInputMaskImageKey: mask
            ]).cropped(to: source.extent)
        }
    }

    private static func controls(
        _ image: CIImage,
        brightness: Double,
        contrast: Double,
        saturation: Double
    ) -> CIImage {
        image.applyingFilter("CIColorControls", parameters: [
            kCIInputBrightnessKey: brightness,
            kCIInputContrastKey: contrast,
            kCIInputSaturationKey: saturation
        ]).cropped(to: image.extent)
    }

    private static func blend(
        _ effected: CIImage,
        with source: CIImage,
        mask: CIImage,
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
        guard let background = CinematicBackgroundLUTRenderer.depthBackgroundMask(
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
                kCIInputSaturationKey: 0,
                kCIInputContrastKey: 1.2
            ])
            .cropped(to: extent)
    }

    private static func personSegmentationMask(
        for image: CIImage,
        quality: VNGeneratePersonSegmentationRequest.QualityLevel
    ) -> CIImage? {
        guard let background = CinematicBackgroundLUTRenderer.visionBackgroundMask(for: image, quality: quality),
              let person = normalizedMask(background.applyingFilter("CIColorInvert"), to: image.extent) else { return nil }
        return person.applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 1.5]).cropped(to: image.extent)
    }

    private static func pixelBuffer(from data: Data) -> CVPixelBuffer? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            image.width,
            image.height,
            kCVPixelFormatType_OneComponent8,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
            &buffer
        )
        guard status == kCVReturnSuccess, let buffer else { return nil }
        let context = CIContext(options: [.cacheIntermediates: false])
        context.render(
            CIImage(cgImage: image),
            to: buffer,
            bounds: CGRect(x: 0, y: 0, width: image.width, height: image.height),
            colorSpace: CGColorSpaceCreateDeviceGray()
        )
        return buffer
    }

    private static func encode(_ image: CIImage, codec: CapturePhotoCodec, sourceData: Data) -> Data? {
        let context = CIContext(options: [.cacheIntermediates: false])
        guard let outputImage = context.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.displayP3)!) else { return nil }
        let output = NSMutableData()
        let type = codec == .heif ? UTType.heic : UTType.jpeg
        guard let destination = CGImageDestinationCreateWithData(
            output,
            type.identifier as CFString,
            1,
            nil
        ) else { return nil }
        var properties = CGImageSourceCreateWithData(sourceData as CFData, nil).flatMap {
            CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [String: Any]
        } ?? [:]
        properties[kCGImagePropertyOrientation as String] = 1
        properties[kCGImagePropertyPixelWidth as String] = outputImage.width
        properties[kCGImagePropertyPixelHeight as String] = outputImage.height
        properties[kCGImageDestinationLossyCompressionQuality as String] = 0.95
        CGImageDestinationAddImage(destination, outputImage, properties as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}
