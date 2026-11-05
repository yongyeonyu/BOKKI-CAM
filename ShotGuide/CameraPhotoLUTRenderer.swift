import CameraContracts
import CameraMediaProcessing
import CameraQualityCore
import CameraQualityRender
import CoreImage
import Foundation
import ImageIO
import LUTKit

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

