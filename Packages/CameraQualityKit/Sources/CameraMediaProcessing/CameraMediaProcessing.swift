import CameraContracts
import CameraQualityCore
import CameraLUTCore
import CameraLUTRender
import CameraQualityRender
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum CameraImageOutputFormat: String, Codable, Sendable {
    case heif
    case jpeg
}

public struct CameraEncodedImageProcessingResult: Sendable {
    public let data: Data
    public let lutIdentifier: String
    public let lutIntensity: Double
    public let colorContract: CameraImageColorContract
    public let sourceMetadataPreserved: Bool
    public let qualityDecision: QualityDecisionReadback

    public init(
        data: Data,
        lutIdentifier: String,
        lutIntensity: Double,
        colorContract: CameraImageColorContract,
        sourceMetadataPreserved: Bool,
        qualityDecision: QualityDecisionReadback? = nil
    ) {
        self.data = data
        self.lutIdentifier = lutIdentifier
        self.lutIntensity = min(max(lutIntensity, 0), 1)
        self.colorContract = colorContract
        self.sourceMetadataPreserved = sourceMetadataPreserved
        self.qualityDecision = qualityDecision ?? .native(outputColor: colorContract.output)
    }
}

public enum CameraEncodedImageProcessingError: Error, Equatable, LocalizedError, Sendable {
    case invalidImageData
    case encodingFailed
    case unsupportedTenBitDataEncoding

    public var errorDescription: String? {
        switch self {
        case .invalidImageData: "The image data could not be interpreted."
        case .encodingFailed: "Encoding the derived image failed."
        case .unsupportedTenBitDataEncoding: "10-bit HEIF must use the file output path."
        }
    }
}

public struct CameraEncodedImageProcessor: Sendable {
    private let qualityRenderer: CameraQualityRenderer
    private let lutRenderer: CameraLUTRenderer

    public init(
        qualityRenderer: CameraQualityRenderer = .shared,
        lutRenderer: CameraLUTRenderer = .shared
    ) {
        self.qualityRenderer = qualityRenderer
        self.lutRenderer = lutRenderer
    }

    public func process(
        originalData: Data,
        lut: CubeLUT,
        intensity: Double,
        outputFormat: CameraImageOutputFormat,
        colorContract: CameraImageColorContract = .displayP3SDR,
        qualityOptions: CameraQualityRenderOptions = CameraQualityRenderOptions(),
        noiseProfile: NoiseProfileSnapshot? = nil,
        qualityPlan: QualityProcessingPlan? = nil,
        thermal: ThermalState = .nominal,
        motionScore: Double? = nil,
        frameWindow: [CIImage] = [],
        ghostConfidence: Double? = nil,
        occlusionConfidence: Double? = nil
    ) throws -> CameraEncodedImageProcessingResult {
        guard colorContract.output.bitDepth == .eight else {
            throw CameraEncodedImageProcessingError.unsupportedTenBitDataEncoding
        }
        guard let source = CGImageSourceCreateWithData(originalData as CFData, nil),
              let input = CIImage(
                  data: originalData,
                  options: [.applyOrientationProperty: true]
              ) else {
            throw CameraEncodedImageProcessingError.invalidImageData
        }
        let rendered = try qualityRenderer.process(
            input,
            options: qualityOptions,
            lut: lut,
            lutIntensity: intensity,
            colorContract: colorContract,
            noiseProfile: noiseProfile,
            qualityPlan: qualityPlan,
            thermal: thermal,
            motionScore: motionScore,
            frameWindow: frameWindow,
            ghostConfidence: ghostConfidence,
            occlusionConfidence: occlusionConfidence
        )
        let cgImage = try lutRenderer.createCGImage(
            rendered.image,
            colorContract: colorContract
        )
        let output = NSMutableData()
        let type = outputFormat == .heif ? UTType.heic : UTType.jpeg
        guard let destination = CGImageDestinationCreateWithData(
            output,
            type.identifier as CFString,
            1,
            nil
        ) else {
            throw CameraEncodedImageProcessingError.encodingFailed
        }
        var properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
            as? [CFString: Any] ?? [:]
        let preservedMetadata = !properties.isEmpty
        properties[kCGImagePropertyOrientation] = 1
        properties[kCGImagePropertyHasAlpha] = false
        properties[kCGImageDestinationLossyCompressionQuality] = 0.97
        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw CameraEncodedImageProcessingError.encodingFailed
        }
        return CameraEncodedImageProcessingResult(
            data: output as Data,
            lutIdentifier: lut.descriptor.identifier,
            lutIntensity: intensity,
            colorContract: colorContract,
            sourceMetadataPreserved: preservedMetadata,
            qualityDecision: rendered.decision
        )
    }
}

public typealias MultiPhotoOutputFormat = CameraImageOutputFormat

public struct MultiPhotoImageProcessingResult: Sendable {
    public let data: Data
    public let lutIdentifier: String
    public let lutIntensity: Double
    public let colorContract: CameraImageColorContract
    public let sourceMetadataPreserved: Bool
    public let qualityDecision: QualityDecisionReadback

    public init(
        data: Data,
        lutIdentifier: String,
        lutIntensity: Double,
        colorContract: CameraImageColorContract,
        sourceMetadataPreserved: Bool,
        qualityDecision: QualityDecisionReadback? = nil
    ) {
        self.data = data
        self.lutIdentifier = lutIdentifier
        self.lutIntensity = min(max(lutIntensity, 0), 1)
        self.colorContract = colorContract
        self.sourceMetadataPreserved = sourceMetadataPreserved
        self.qualityDecision = qualityDecision ?? .native(outputColor: colorContract.output)
    }
}

public enum MultiPhotoImageProcessingError: Error, LocalizedError, Equatable, Sendable {
    case missingLUTIdentifier
    case unknownLUT(String)
    case invalidImageData
    case encodingFailed
    case unsupportedColorContract

    public var errorDescription: String? {
        switch self {
        case .missingLUTIdentifier: "There is no LUT identifier."
        case .unknownLUT(let identifier): "The LUT could not be found: \(identifier)"
        case .invalidImageData: "The image data could not be interpreted."
        case .encodingFailed: "Encoding the derived image failed."
        case .unsupportedColorContract: "The requested combination of color space and bit depth is not supported."
        }
    }
}

/// Produces one role-specific derivative from an encoded original. Every role
/// receives the same immutable LUT and color contract supplied by the caller.
public struct MultiPhotoImageProcessor: Sendable {
    private let processor: CameraEncodedImageProcessor

    public init(processor: CameraEncodedImageProcessor = CameraEncodedImageProcessor()) {
        self.processor = processor
    }

    public func process(
        originalData: Data,
        selection: MultiPhotoLUTSelection,
        library: LUTLibrary,
        outputFormat: MultiPhotoOutputFormat = .heif,
        colorContract: CameraImageColorContract = .displayP3SDR,
        qualityOptions: CameraQualityRenderOptions = CameraQualityRenderOptions(),
        noiseProfile: NoiseProfileSnapshot? = nil,
        qualityPlan: QualityProcessingPlan? = nil,
        thermal: ThermalState = .nominal,
        motionScore: Double? = nil,
        ghostConfidence: Double? = nil,
        occlusionConfidence: Double? = nil
    ) throws -> MultiPhotoImageProcessingResult {
        guard let identifier = selection.identifier, !identifier.isEmpty else {
            throw MultiPhotoImageProcessingError.missingLUTIdentifier
        }
        guard let lut = library.lut(for: identifier) else {
            throw MultiPhotoImageProcessingError.unknownLUT(identifier)
        }
        do {
            let result = try processor.process(
                originalData: originalData,
                lut: lut,
                intensity: selection.intensity,
                outputFormat: outputFormat,
                colorContract: colorContract,
                qualityOptions: qualityOptions,
                noiseProfile: noiseProfile,
                qualityPlan: qualityPlan,
                thermal: thermal,
                motionScore: motionScore,
                ghostConfidence: ghostConfidence,
                occlusionConfidence: occlusionConfidence
            )
            return MultiPhotoImageProcessingResult(
                data: result.data,
                lutIdentifier: result.lutIdentifier,
                lutIntensity: result.lutIntensity,
                colorContract: result.colorContract,
                sourceMetadataPreserved: result.sourceMetadataPreserved,
                qualityDecision: result.qualityDecision
            )
        } catch CameraEncodedImageProcessingError.invalidImageData {
            throw MultiPhotoImageProcessingError.invalidImageData
        } catch CameraEncodedImageProcessingError.unsupportedTenBitDataEncoding {
            throw MultiPhotoImageProcessingError.unsupportedColorContract
        } catch {
            throw MultiPhotoImageProcessingError.encodingFailed
        }
    }
}

public typealias RoleLUTImagePipeline = MultiPhotoImageProcessor
