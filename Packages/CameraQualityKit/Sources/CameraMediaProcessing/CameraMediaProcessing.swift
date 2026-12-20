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

    /// SENSLUT1101: `sensorISO/sensorCCT` from the EXIF user comment, else the EXIF ISO/exposure.
    private static func sensorContext(properties: [CFString: Any]) -> CameraLUTSensorContext? {
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        if let comment = exif[kCGImagePropertyExifUserComment] as? String,
           let context = CameraLUTSensorContext(userComment: comment) {
            return context
        }
        let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [Double])?.first
        let exposure = exif[kCGImagePropertyExifExposureTime] as? Double
        return iso == nil && exposure == nil ? nil : CameraLUTSensorContext(iso: iso, exposureSeconds: exposure)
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
        occlusionConfidence: Double? = nil,
        faces: [CGRect]? = nil,
        sensor: CameraLUTSensorContext? = nil,
        stampFields: [String: String] = [:],
        lightEffect: CameraLightEffect? = nil,
        adaptiveLook: Bool = false
    ) throws -> CameraEncodedImageProcessingResult {
        guard colorContract.output.bitDepth == .eight else {
            throw CameraEncodedImageProcessingError.unsupportedTenBitDataEncoding
        }
        guard let source = CGImageSourceCreateWithData(originalData as CFData, nil),
              let input = CIImage(
                  data: originalData,
                  options: adaptiveLook ? [.applyOrientationProperty: true, .expandToHDR: false] : [.applyOrientationProperty: true]
              ) else {
            throw CameraEncodedImageProcessingError.invalidImageData
        }
        let sourceProperties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        // Grade the SDR rendition only. The relative HDR gain data stays in its own plane,
        // aligned by the same orientation transform as the base. Never expand HDR into 8 bits.
        let hasGainMap = adaptiveLook && [kCGImageAuxiliaryDataTypeHDRGainMap, kCGImageAuxiliaryDataTypeISOGainMap].contains {
            CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, $0) != nil
        }
        // LUTFACE1101: a still is detected once here unless the caller already knows the faces.
        let knownFaces = faces ?? (CameraLUTFaceGuard.strength(forIdentifier: lut.descriptor.identifier) == nil
            ? [] : CameraFaceRegionDetector.detect(in: input))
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
            occlusionConfidence: occlusionConfidence,
            faces: knownFaces,
            faceColors: CameraFaceRegionDetector.colors(in: input, faces: knownFaces),
            // SENSLUT1101: the still's own sensor state, from its EXIF user comment.
            sensor: sensor ?? Self.sensorContext(properties: sourceProperties),
            adaptiveLook: adaptiveLook
        )
        // SINGLE1101: the stamp joins the look's render, so a stamped LUT photo decodes and encodes once.
        // STAMPWHITE1101: drawn over the finished look, so the letters keep their colour.
        // GLOW1114: the light effect goes right after the look and its finish, before the stamp. `input` is
        // already upright (orientation applied), so its angle is the one the person sees.
        let looked: CIImage
        if let lightEffect, !lightEffect.isEmpty {
            let canvas = rendered.image.extent.isInfinite ? input.extent : rendered.image.extent
            looked = lightEffect.apply(to: rendered.image, canvas: canvas)
        } else {
            looked = rendered.image
        }
        let finished = CameraFilmStampEncoder.stamp(fields: stampFields, properties: sourceProperties)
            .map { CameraFilmStampRenderer.apply($0, to: looked) } ?? looked
        let cgImage = try lutRenderer.createCGImage(
            finished,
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
        var properties = sourceProperties
        let preservedMetadata = !properties.isEmpty
        let storedOrientation = (properties[kCGImagePropertyOrientation] as? NSNumber)
            .flatMap { CGImagePropertyOrientation(rawValue: $0.uint32Value) } ?? .up
        properties[kCGImagePropertyOrientation] = 1
        // RELREVIEW1122: the TIFF copy of the orientation must agree, or a reader that trusts it turns the picture twice.
        if var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            properties[kCGImagePropertyTIFFDictionary] = tiff
        }
        properties[kCGImagePropertyHasAlpha] = false
        properties[kCGImageDestinationLossyCompressionQuality] = 1.0  // PHOTOQ1101 (user: no compression)
        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        // HDRKEEP1101: the look moves no pixel, so the gain map, depth and mattes still line up once they are turned
        // upright with the picture (RELREVIEW1122: `input` was decoded with its orientation applied).
        let copied = CameraAuxiliaryImageData.copy(from: source, to: destination, uprighting: storedOrientation)
        if hasGainMap && !copied.contains(where: { $0 == kCGImageAuxiliaryDataTypeHDRGainMap as String || $0 == kCGImageAuxiliaryDataTypeISOGainMap as String }) {
            throw CameraEncodedImageProcessingError.encodingFailed
        }
        guard CGImageDestinationFinalize(destination) else {
            throw CameraEncodedImageProcessingError.encodingFailed
        }
        // COLORREF1118: the re-encode drops the XMP colour reference. A look that ran the colour
        // correction writes the one it applied (appliedToPixels true); otherwise the source's own stays.
        var encoded = output as Data
        let lutID = CameraLUTRecipe.baseIdentifier(lut.descriptor.identifier)
        let applied = LUTIntensity.clamped(intensity) > 0 && lut.descriptor.identifier != "identity"
            ? CameraLUTInputCorrection.appliedReference(forLUTID: lutID) : nil
        if let reference = applied ?? CameraColorReference.reference(in: source) {
            encoded = reference.embedding(inImageData: encoded) ?? encoded
        }
        return CameraEncodedImageProcessingResult(
            data: encoded,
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
        occlusionConfidence: Double? = nil,
        lightEffect: CameraLightEffect? = nil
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
                occlusionConfidence: occlusionConfidence,
                lightEffect: lightEffect   // GLOW1114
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
