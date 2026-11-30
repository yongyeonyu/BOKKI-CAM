import CameraMediaProcessing
import CoreImage
import Foundation
import ImageIO
import LUTKit
import UniformTypeIdentifiers
import Vision

// RFTOP1013A: rendering responsibility extracted without changing the pipeline.
enum CinematicBackgroundLUTRenderer {
    private static let hardwareRenderContext = CIContext(options: [.cacheIntermediates: false])
    private static let softwareRenderContext = CIContext(options: [
        .cacheIntermediates: false,
        .useSoftwareRenderer: true
    ])

    private static func renderContext(usesSoftwareRenderer: Bool) -> CIContext {
        usesSoftwareRenderer ? softwareRenderContext : hardwareRenderContext
    }
    static func apply(
        _ item: CameraLUTItem,
        intensity: Double,
        to imageData: Data,
        depthData: Data?,
        depthIsDisparity: Bool,
        portraitEffectsMatte: Data?,
        codec: CapturePhotoCodec,
        qualityContext: CameraProcessingQualityContext? = nil,
        usesSoftwareRenderer: Bool = false,
        regionalLUT: RegionLUTSnapshot? = nil
    ) throws -> (data: Data, maskSource: String) {
        guard codec != .raw,
              let source = orientedSourceImage(from: imageData) else {
            throw CaptureError.captureFailed("The background LUT photo could not be opened.")
        }
        if let regionalLUT {
            guard regionalLUT.hasEffect else {
                return (
                    data: try encodedData(
                        source,
                        codec: codec,
                        sourceData: imageData,
                        usesSoftwareRenderer: usesSoftwareRenderer
                    ),
                    maskSource: "identity"
                )
            }
            guard let resolvedMask = backgroundMask(
                for: source,
                depthData: depthData,
                depthIsDisparity: depthIsDisparity,
                portraitEffectsMatte: portraitEffectsMatte,
                usesSoftwareRenderer: usesSoftwareRenderer
            ) else {
                throw CaptureError.captureFailed("The regional LUT depth mask could not be created.")
            }
            let personMask = CameraMaskCompositor.normalizedMask(resolvedMask.mask, to: source.extent)
                .applyingFilter("CIColorInvert")
            guard let blended = CameraRegionalLUTRenderer.render(
                source: source,
                snapshot: regionalLUT,
                personMask: personMask,
                colorContract: .displayP3SDR
            ) else {
                throw CaptureError.captureFailed("The regional LUT could not be applied.")
            }
            return (
                data: try encodedData(
                    blended,
                    codec: codec,
                    sourceData: imageData,
                    usesSoftwareRenderer: usesSoftwareRenderer
                ),
                maskSource: resolvedMask.source
            )
        }
        guard let filtered = CameraLUTRenderer.filteredImage(
            source,
            item: item,
            intensity: intensity,
            colorContract: .displayP3SDR,
            qualityContext: qualityContext,
            division: .off   // LUTSOKCHO1130: the background mask below divides the picture
        ) else {
            throw CaptureError.captureFailed("The background LUT could not be applied.")
        }

        guard let resolvedMask = backgroundMask(
            for: source,
            depthData: depthData,
            depthIsDisparity: depthIsDisparity,
            portraitEffectsMatte: portraitEffectsMatte,
            usesSoftwareRenderer: usesSoftwareRenderer
        ),
              let blended = CameraMaskCompositor.blendedImage(
                source: source,
                filtered: filtered,
                backgroundMask: resolvedMask.mask
              ) else {
            throw CaptureError.captureFailed("The background depth mask could not be created.")
        }

        let context = renderContext(usesSoftwareRenderer: usesSoftwareRenderer)
        guard let outputImage = context.createCGImage(blended, from: blended.extent) else {
            throw CaptureError.captureFailed("The background LUT photo could not be rendered.")
        }
        let output = NSMutableData()
        let type = codec == .heif ? UTType.heic : UTType.jpeg
        guard let destination = CGImageDestinationCreateWithData(
            output,
            type.identifier as CFString,
            1,
            nil
        ) else { throw CaptureError.captureFailed("The background LUT photo encoder could not be created.") }
        CGImageDestinationAddImage(destination, outputImage, [
            kCGImageDestinationLossyCompressionQuality: 1.0  // PHOTOQ1101 (user: no compression, at least Apple's size)
        ] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw CaptureError.captureFailed("The background LUT photo could not be saved.")
        }
        return (output as Data, resolvedMask.source)
    }

    static func orientedSourceImage(from imageData: Data) -> CIImage? {
        CIImage(
            data: imageData,
            options: [.applyOrientationProperty: true]
        )
    }

    static func backgroundMask(
        for source: CIImage,
        depthData: Data?,
        depthIsDisparity: Bool,
        portraitEffectsMatte: Data?,
        usesSoftwareRenderer: Bool
    ) -> (mask: CIImage, source: String)? {
        let auxiliary = auxiliaryBackgroundMasks(for: source, depthData: depthData,
            depthIsDisparity: depthIsDisparity, portraitEffectsMatte: portraitEffectsMatte)
        return CameraMaskCompositor.selectBackgroundMask(
            depthMask: auxiliary.depth,
            portraitEffectsMatteMask: auxiliary.matte,
            visionMask: visionBackgroundMask(for: source,
                quality: CameraPersonMaskQualityPolicy.quality(for: .stillPhoto),
                usesCPUOnly: usesSoftwareRenderer)
        )
    }

    // PHAPQ01010: reject empty depth/matte maps and segment objects as well as people.
    static func softwareApertureBackgroundMask(
        for source: CIImage,
        depthData: Data?,
        depthIsDisparity: Bool,
        portraitEffectsMatte: Data?,
        usesSoftwareRenderer: Bool
    ) throws -> (mask: CIImage, source: String)? {
        let auxiliary = auxiliaryBackgroundMasks(for: source, depthData: depthData,
            depthIsDisparity: depthIsDisparity, portraitEffectsMatte: portraitEffectsMatte)
        if let depth = auxiliary.depth.flatMap(CameraSubjectMaskRenderer.validatedBackgroundMask) {
            return (depth, "avdepthdata")
        }
        if let matte = auxiliary.matte.flatMap(CameraSubjectMaskRenderer.validatedBackgroundMask) {
            return (matte, "portrait_effects_matte")
        }
        guard let mask = try CameraSubjectMaskRenderer.backgroundMask(
            for: source, usesCPUOnly: usesSoftwareRenderer
        ) else { return nil }
        return (mask, "vision_foreground_instances")
    }

    private static func auxiliaryBackgroundMasks(
        for source: CIImage,
        depthData: Data?,
        depthIsDisparity: Bool,
        portraitEffectsMatte: Data?
    ) -> (depth: CIImage?, matte: CIImage?) {
        let depthMask = depthData.flatMap { data -> CIImage? in
            guard let container = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(container, 0, nil) else { return nil }
            return CameraMaskCompositor.depthBackgroundMask(
                CIImage(cgImage: image),
                threshold: 0.5,
                isDisparity: depthIsDisparity,
                to: source.extent
            )
        }
        let portraitMask = portraitEffectsMatte.flatMap { data -> CIImage? in
            guard let container = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(container, 0, nil) else { return nil }
            return CameraMaskCompositor.normalizedMask(CIImage(cgImage: image), to: source.extent)
                .applyingFilter("CIColorInvert")
        }
        return (depthMask, portraitMask)
    }

    /// APRALL2801: apply the software depth-of-field blur to already-encoded
    /// photo data with a validated depth/matte or foreground-instance mask. Returns the input
    /// unchanged when the aperture produces no visible blur. Used for the Photo,
    /// Portrait and multiPhoto still save paths (never Cinematic).
    static func applySoftwareAperture(
        to imageData: Data,
        fNumber: Double,
        depthData: Data?,
        depthIsDisparity: Bool,
        portraitEffectsMatte: Data?,
        codec: CapturePhotoCodec,
        usesSoftwareRenderer: Bool = false
    ) throws -> (data: Data, maskSource: String) {
        guard codec != .raw, SoftwareApertureRenderer.hasEffect(fNumber: fNumber),
              let source = orientedSourceImage(from: imageData) else {
            return (imageData, "software_aperture_off")
        }
        guard let resolvedMask = try softwareApertureBackgroundMask(
            for: source,
            depthData: depthData,
            depthIsDisparity: depthIsDisparity,
            portraitEffectsMatte: portraitEffectsMatte,
            usesSoftwareRenderer: usesSoftwareRenderer
        ) else {
            // A subject-free scene is a terminal no-effect result, not an endless queue retry.
            return (imageData, "subject_unavailable")
        }
        guard let blurred = SoftwareApertureRenderer.blurredBackground(
            source: source,
            backgroundMask: resolvedMask.mask,
            fNumber: fNumber
        ) else {
            throw CaptureError.captureFailed("The software aperture background rendering did not complete.")
        }
        return (
            data: try encodedData(
                blurred,
                codec: codec,
                sourceData: imageData,
                usesSoftwareRenderer: usesSoftwareRenderer
            ),
            maskSource: resolvedMask.source
        )
    }

    private static func encodedData(
        _ image: CIImage,
        codec: CapturePhotoCodec,
        sourceData: Data,
        usesSoftwareRenderer: Bool
    ) throws -> Data {
        let context = renderContext(usesSoftwareRenderer: usesSoftwareRenderer)
        guard let outputImage = context.createCGImage(image, from: image.extent) else {
            throw CaptureError.captureFailed("The regional LUT photo could not be rendered.")
        }
        let output = NSMutableData()
        let type = codec == .heif ? UTType.heic : UTType.jpeg
        guard let destination = CGImageDestinationCreateWithData(
            output,
            type.identifier as CFString,
            1,
            nil
        ) else { throw CaptureError.captureFailed("The regional LUT photo encoder could not be created.") }
        var properties: [CFString: Any] = [:]
        if let container = CGImageSourceCreateWithData(sourceData as CFData, nil),
           let sourceProperties = CGImageSourceCopyPropertiesAtIndex(container, 0, nil)
            as? [CFString: Any] {
            properties = sourceProperties
            properties[kCGImagePropertyOrientation] = 1
        }
        properties[kCGImageDestinationLossyCompressionQuality] = 1.0  // PHOTOQ1101 (user: no compression, at least Apple's size)
        CGImageDestinationAddImage(destination, outputImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw CaptureError.captureFailed("The regional LUT photo could not be saved.")
        }
        return output as Data
    }

    static func visionBackgroundMask(
        for source: CIImage,
        quality: VNGeneratePersonSegmentationRequest.QualityLevel,
        usesCPUOnly: Bool = false,
        maximumDimension: CGFloat = 0
    ) -> CIImage? {
        do {
            return try CameraPersonMaskRenderer.backgroundMask(
                for: source,
                quality: quality,
                usesCPUOnly: usesCPUOnly,
                maximumDimension: maximumDimension
            )
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "cinematic_vision_mask_failed")
            return nil
        }
    }


}

