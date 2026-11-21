import CameraContracts
import CameraMediaProcessing
import CameraQualityCore
import CameraQualityRender
import CoreImage
import Foundation
import ImageIO
import LUTKit
import StillModes
import UniformTypeIdentifiers

// RFTOP1013A: rendering responsibility extracted without changing the pipeline.
struct CameraLUTProcessingResult {
    let data: Data
    let qualityDecision: QualityDecisionReadback
}

struct SensorRAWReviewRender: Sendable {
    let imageData: Data
    let nativeWidth: Int
    let nativeHeight: Int
}

enum SensorRAWReviewRenderer {
    static func shouldRender(codec: CapturePhotoCodec, metadata: [String: String]) -> Bool {
        codec == .raw && metadata["appleProRAW"] == "true"
    }

    static func render(_ data: Data, maximumDimension: CGFloat = 2_048) -> SensorRAWReviewRender? {
        guard let filter = CIRAWFilter(imageData: data, identifierHint: nil) else { return nil }
        let nativeSize = filter.nativeSize
        let longestEdge = max(nativeSize.width, nativeSize.height)
        filter.scaleFactor = Float(longestEdge > 0 ? min(1, maximumDimension / longestEdge) : 1)
        guard let outputImage = filter.outputImage else { return nil }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        // HWPATH-H3: shared context instead of one per photo.
        let context = CameraGPUResources.context(.realtime)
        guard let imageData = context.pngRepresentation(
            of: outputImage,
            format: .RGBA8,
            colorSpace: colorSpace,
            options: [:]
        ) else { return nil }
        return SensorRAWReviewRender(
            imageData: imageData,
            nativeWidth: Int(nativeSize.width.rounded()),
            nativeHeight: Int(nativeSize.height.rounded())
        )
    }
}

/// NATRAW1121: develops one Bayer RAW (DNG) into the photo the rest of the pipeline works on.
/// The DNG's orientation is applied to the pixels, so the result is upright with orientation 1.
enum NaturalRAWDeveloper {
    struct Output: Sendable {
        let data: Data
        let width: Int
        let height: Int
        /// What the file's decoder accepted, for the capture log.
        let readback: [String: String]
    }

    /// Sets each value only where this file's decoder supports it; returns what was set.
    @discardableResult
    static func configure(_ filter: CIRAWFilter, with settings: NaturalRAWDevelopSettings) -> [String: String] {
        var readback: [String: String] = [:]
        if filter.isSharpnessSupported {
            filter.sharpnessAmount = settings.sharpnessAmount
            readback["naturalSharpness"] = String(filter.sharpnessAmount)
        }
        if filter.isLuminanceNoiseReductionSupported {
            filter.luminanceNoiseReductionAmount = settings.luminanceNoiseReductionAmount
            readback["naturalLuminanceNR"] = String(filter.luminanceNoiseReductionAmount)
        }
        if filter.isColorNoiseReductionSupported {
            filter.colorNoiseReductionAmount = settings.colorNoiseReductionAmount
            readback["naturalColorNR"] = String(filter.colorNoiseReductionAmount)
        }
        if filter.isLocalToneMapSupported {
            filter.localToneMapAmount = settings.localToneMapAmount
            readback["naturalLocalToneMap"] = String(filter.localToneMapAmount)
        }
        if filter.isLensCorrectionSupported {
            filter.isLensCorrectionEnabled = settings.isLensCorrectionEnabled
            readback["naturalLensCorrection"] = String(filter.isLensCorrectionEnabled)
        }
        filter.boostAmount = settings.boostAmount
        readback["naturalBoost"] = String(filter.boostAmount)
        return readback
    }

    static func develop(
        _ dng: Data,
        codec: CapturePhotoCodec,
        settings: NaturalRAWDevelopSettings = .standard
    ) -> Output? {
        guard let filter = CIRAWFilter(imageData: dng, identifierHint: UTType.dng.identifier) else { return nil }
        var readback = configure(filter, with: settings)
        let context = CameraGPUResources.context(.realtime)
        readback.merge(matchBrightness(of: filter, context: context)) { _, new in new }
        guard let developed = filter.outputImage, !developed.extent.isEmpty, !developed.extent.isInfinite else {
            return nil
        }
        let image = developed.settingProperties(uprightProperties(filter.properties))
        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        let quality = [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 1.0]
        let encoded: Data?
        switch codec {
        case .jpeg:
            encoded = context.jpegRepresentation(of: image, colorSpace: colorSpace, options: quality)
        case .heif, .raw:
            encoded = context.heifRepresentation(of: image, format: .RGBA8, colorSpace: colorSpace, options: quality)
        }
        guard let encoded else { return nil }
        readback["naturalDeveloped"] = "true"
        readback["naturalDecoderVersion"] = filter.decoderVersion.rawValue
        return Output(
            data: encoded,
            width: Int(developed.extent.width.rounded()),
            height: Int(developed.extent.height.rounded()),
            readback: readback
        )
    }

    /// NATBRIGHT1121: moves the develop exposure until the mid-tone level matches the Apple-rendered
    /// thumbnail inside the RAW, so Natural is as bright as a standard photo. Without a thumbnail the
    /// exposure is left alone. Measured on a small draft of the frame; two passes because the tone
    /// curve after the exposure is not linear.
    static func matchBrightness(of filter: CIRAWFilter, context: CIContext) -> [String: String] {
        guard let preview = filter.previewImage,
              let reference = NaturalBrightnessMatch.logAverage(luminanceSamples(preview, context: context)) else {
            return ["naturalBrightnessReference": "none"]
        }
        let baseExposure = filter.exposure
        let fullScale = filter.scaleFactor
        filter.scaleFactor = 0.125
        defer { filter.scaleFactor = fullScale }
        var offset: Float = 0
        var before: Float?
        for _ in 0..<2 {
            guard let draft = filter.outputImage,
                  let level = NaturalBrightnessMatch.logAverage(luminanceSamples(draft, context: context)) else { break }
            if before == nil { before = level }
            let step = NaturalBrightnessMatch.exposureOffset(developed: level, reference: reference)
            offset = NaturalBrightnessMatch.clamped(offset + step)
            filter.exposure = baseExposure + offset
            if abs(step) < 0.05 { break }
        }
        return [
            "naturalBrightnessReference": String(format: "%.4f", reference),
            "naturalBrightnessBefore": before.map { String(format: "%.4f", $0) } ?? "unmeasured",
            "naturalExposureOffset": String(format: "%.2f", offset)
        ]
    }

    /// Linear luminance of the image shrunk to about 48 pixels on its long side.
    private static func luminanceSamples(_ image: CIImage, context: CIContext) -> [Float] {
        let extent = image.extent
        guard !extent.isEmpty, !extent.isInfinite,
              let linear = CGColorSpace(name: CGColorSpace.linearSRGB) else { return [] }
        let scale = min(1, 48 / max(extent.width, extent.height))
        let small = image.applyingFilter("CILanczosScaleTransform", parameters: [
            kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1
        ])
        let bounds = small.extent.integral
        let width = Int(bounds.width), height = Int(bounds.height)
        guard width > 0, height > 0, width <= 64, height <= 64 else { return [] }
        var pixels = [Float](repeating: 0, count: width * height * 4)
        context.render(
            small, toBitmap: &pixels, rowBytes: width * 4 * MemoryLayout<Float>.size,
            bounds: bounds, format: .RGBAf, colorSpace: linear)
        return stride(from: 0, to: pixels.count, by: 4).map {
            0.2126 * pixels[$0] + 0.7152 * pixels[$0 + 1] + 0.0722 * pixels[$0 + 2]
        }
    }

    /// The DNG's EXIF/TIFF/GPS, without its DNG block and with the orientation and size the
    /// developed pixels now have (the encoder writes the size itself).
    static func uprightProperties(_ source: [AnyHashable: Any]) -> [String: Any] {
        var properties: [String: Any] = [:]
        for (key, value) in source {
            if let key = key as? String { properties[key] = value }
        }
        properties[kCGImagePropertyDNGDictionary as String] = nil
        properties[kCGImagePropertyPixelWidth as String] = nil
        properties[kCGImagePropertyPixelHeight as String] = nil
        properties[kCGImagePropertyOrientation as String] = 1
        if var tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            tiff[kCGImagePropertyTIFFOrientation as String] = 1
            properties[kCGImagePropertyTIFFDictionary as String] = tiff
        }
        if var exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            exif[kCGImagePropertyExifPixelXDimension as String] = nil
            exif[kCGImagePropertyExifPixelYDimension as String] = nil
            properties[kCGImagePropertyExifDictionary as String] = exif
        }
        return properties
    }
}

enum CameraLUTRenderer {
    static func apply(
        _ item: CameraLUTItem,
        intensity: Double,
        to imageData: Data,
        codec: CapturePhotoCodec,
        qualityContext: CameraProcessingQualityContext? = nil
    ) throws -> Data {
        try applyWithReadback(
            item,
            intensity: intensity,
            to: imageData,
            codec: codec,
            qualityContext: qualityContext
        ).data
    }

    static func applyWithReadback(
        _ item: CameraLUTItem,
        intensity: Double,
        to imageData: Data,
        codec: CapturePhotoCodec,
        qualityContext: CameraProcessingQualityContext? = nil
    ) throws -> CameraLUTProcessingResult {
        guard item.cube.descriptor.dimension == .threeD else {
            throw CaptureError.unsupported("A 1D LUT cannot be used for photo saving yet.")
        }
        let resolvedQuality: CameraResolvedQualityContext? = qualityContext.flatMap { context in
            guard let source = CIImage(
                data: imageData,
                options: [.applyOrientationProperty: true]
            ) else { return nil }
            return CameraQualityProcessingBridge.resolve(source: source, context: context)
        }
        let processed: CameraEncodedImageProcessingResult
        switch codec {
        case .jpeg:
            processed = try CameraEncodedImageProcessor().process(
                originalData: imageData,
                lut: item.cube,
                intensity: intensity,
                outputFormat: .jpeg,
                colorContract: .displayP3SDR,
                noiseProfile: resolvedQuality?.noiseProfile,
                qualityPlan: resolvedQuality?.qualityPlan,
                thermal: resolvedQuality?.thermal ?? .nominal,
                motionScore: resolvedQuality?.motionScore,
                frameWindow: resolvedQuality?.frameWindow ?? [],
                ghostConfidence: resolvedQuality?.ghostConfidence ?? 1,
                occlusionConfidence: resolvedQuality?.occlusionConfidence ?? 1
            )
        case .heif:
            processed = try CameraEncodedImageProcessor().process(
                originalData: imageData,
                lut: item.cube,
                intensity: intensity,
                outputFormat: .heif,
                colorContract: .displayP3SDR,
                noiseProfile: resolvedQuality?.noiseProfile,
                qualityPlan: resolvedQuality?.qualityPlan,
                thermal: resolvedQuality?.thermal ?? .nominal,
                motionScore: resolvedQuality?.motionScore,
                frameWindow: resolvedQuality?.frameWindow ?? [],
                ghostConfidence: resolvedQuality?.ghostConfidence ?? 1,
                occlusionConfidence: resolvedQuality?.occlusionConfidence ?? 1
            )
        case .raw:
            throw CaptureError.unsupported("LUTs are not applied directly to RAW originals.")
        }
        return CameraLUTProcessingResult(
            data: processed.data,
            qualityDecision: resolvedQuality.map {
                CameraQualityProcessingBridge.correctedDecision(processed.qualityDecision, for: $0)
            } ?? processed.qualityDecision
        )
    }

    static func filteredImage(
        _ source: CIImage,
        item: CameraLUTItem,
        intensity: Double,
        colorContract: CameraImageColorContract,
        preparedCubeData: CameraPreparedLUTCube? = nil,
        qualityContext: CameraProcessingQualityContext? = nil,
        canvas: CGRect? = nil,
        faces: [CGRect] = [],
        faceColors: CameraLUTFaceColors? = nil,
        sensor: CameraLUTSensorContext? = nil,
        recipeTable: CameraLUTRecipeTable = .off
    ) -> CIImage? {
        if let qualityContext,
           let resolvedQuality = CameraQualityProcessingBridge.resolve(
               source: source,
               context: qualityContext
           ) {
            guard let rendered = try? CameraQualityRenderer.shared.process(
                source,
                options: CameraQualityRenderOptions(),
                lut: item.cube,
                lutIntensity: intensity,
                preparedCube: preparedCubeData,
                colorContract: colorContract,
                noiseProfile: resolvedQuality.noiseProfile,
                qualityPlan: resolvedQuality.qualityPlan,
                thermal: resolvedQuality.thermal,
                motionScore: resolvedQuality.motionScore,
                frameWindow: resolvedQuality.frameWindow,
                ghostConfidence: resolvedQuality.ghostConfidence,
                occlusionConfidence: resolvedQuality.occlusionConfidence,
                faces: faces,
                faceColors: faceColors,
                sensor: sensor
            ) else { return nil }
            return rendered.image
        }
        return try? SharedCameraLUTRenderer.shared.filteredImage(
            source,
            lut: item.cube,
            intensity: intensity,
            colorContract: colorContract,
            preparedCube: preparedCubeData,
            canvas: canvas,
            faces: faces,   // LUTFACE1101
            faceColors: faceColors,
            sensor: sensor,  // SENSLUT1101
            recipeTable: recipeTable
        )
    }

    static func filteredImage(
        _ source: CIImage,
        item: CameraLUTItem,
        intensity: Double,
        colorSpace: CGColorSpace? = nil,
        preparedCubeData: CameraPreparedLUTCube? = nil,
        qualityContext: CameraProcessingQualityContext? = nil
    ) -> CIImage? {
        let descriptor = colorDescriptor(for: colorSpace)
        let contract = CameraImageColorContract(
            input: descriptor,
            working: descriptor,
            output: descriptor
        )
        return filteredImage(
            source,
            item: item,
            intensity: intensity,
            colorContract: contract,
            preparedCubeData: preparedCubeData,
            qualityContext: qualityContext
        )
    }

    static func prepareCubeData(for item: CameraLUTItem) -> CameraPreparedLUTCube? {
        try? SharedCameraLUTRenderer.shared.prepare(item.cube)
    }

    private static func colorDescriptor(
        for colorSpace: CGColorSpace?
    ) -> CameraColorDescriptor {
        guard let name = colorSpace?.name else { return .displayP3SDR8Full }
        if name == CGColorSpace.sRGB || name == CGColorSpace.extendedSRGB {
            return .sRGBSDR8Full
        }
        if name == CGColorSpace.itur_709 {
            return .rec709SDR8Video
        }
        if name == CGColorSpace.itur_2100_HLG {
            return .rec2020HLG10Video
        }
        if name == CGColorSpace.itur_2100_PQ {
            return .rec2020HDR10Video
        }
        if name == CGColorSpace.displayP3_HLG {
            return .displayP3HLG10Video
        }
        if name == CGColorSpace.displayP3_PQ {
            return .displayP3HDR10Video
        }
        return .displayP3SDR8Full
    }
}

