import CameraContracts
import Foundation
import CameraLUTCore

#if canImport(CoreImage) && canImport(ImageIO) && canImport(UniformTypeIdentifiers)
import CoreImage
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
#endif

public enum ThermalState: String, Codable, CaseIterable, Sendable {
    case nominal
    case fair
    case serious
    case critical
}

public enum QualityTier: String, Codable, CaseIterable, Sendable {
    case nativeMax
    case enhanced
    case reduced
    case realtimeSafe
}

public enum ProcessingStage: String, Codable, CaseIterable, Sendable {
    case rawDecode
    case frameAlignment
    case temporalDenoise
    case exposureFusion
    case hdrToneMap
    case focusStack
    case depthMatting
    case bokeh
    case superResolution
    case colorManagement
    case outputEncode
}

public struct QualityProcessingPlan: Codable, Equatable, Sendable {
    public let tier: QualityTier
    public let stages: [ProcessingStage]
    public let maximumFrameCount: Int
    public let preservesNativeISPResult: Bool
    public let reason: String

    public init(tier: QualityTier, stages: [ProcessingStage], maximumFrameCount: Int, preservesNativeISPResult: Bool, reason: String) {
        self.tier = tier
        self.stages = stages
        self.maximumFrameCount = max(1, maximumFrameCount)
        self.preservesNativeISPResult = preservesNativeISPResult
        self.reason = reason
    }
}

public struct QualityPlanBuilder: Sendable {
    public init() {}

    public func makePlan(settings: CaptureSettings, thermal: ThermalState = .nominal, motionScore: Double = 0, lowLight: Bool = false, macro: Bool = false, hasDepth: Bool = false, inputIsRaw: Bool = false) -> QualityProcessingPlan {
        if thermal == .critical || motionScore >= 0.8 {
            return QualityProcessingPlan(tier: .realtimeSafe, stages: [.colorManagement, .outputEncode], maximumFrameCount: 1, preservesNativeISPResult: true, reason: thermal == .critical ? "thermal_limit" : "motion_limit")
        }
        if thermal == .serious {
            return QualityProcessingPlan(tier: .reduced, stages: [.temporalDenoise, .colorManagement, .outputEncode], maximumFrameCount: 2, preservesNativeISPResult: !inputIsRaw, reason: "thermal_reduction")
        }

        var stages: [ProcessingStage] = []
        if inputIsRaw { stages.append(.rawDecode) }
        if lowLight || settings.hdrEnabled { stages.append(contentsOf: [.frameAlignment, .temporalDenoise, .exposureFusion, .hdrToneMap]) }
        if macro { stages.append(.focusStack) }
        if hasDepth { stages.append(contentsOf: [.depthMatting, .bokeh]) }
        if inputIsRaw && settings.width >= 3000 { stages.append(.superResolution) }
        stages.append(contentsOf: [.colorManagement, .outputEncode])
        let frameCount = macro ? 5 : (lowLight || settings.hdrEnabled ? 3 : 1)
        return QualityProcessingPlan(tier: inputIsRaw || macro || lowLight ? .enhanced : .nativeMax, stages: stages, maximumFrameCount: frameCount, preservesNativeISPResult: !inputIsRaw, reason: inputIsRaw ? "raw_pipeline" : "native_max_pipeline")
    }
}

public enum MultiPhotoOutputFormat: String, Codable, Sendable {
    case heif
    case jpeg
}

public struct MultiPhotoImageProcessingResult: Sendable {
    public let data: Data
    public let lutIdentifier: String
    public let lutIntensity: Double

    public init(data: Data, lutIdentifier: String, lutIntensity: Double) {
        self.data = data
        self.lutIdentifier = lutIdentifier
        self.lutIntensity = min(max(lutIntensity, 0), 1)
    }
}

public enum MultiPhotoImageProcessingError: Error, LocalizedError, Equatable, Sendable {
    case missingLUTIdentifier
    case unknownLUT(String)
    case invalidImageData
    case encodingFailed
    case unsupportedPlatform

    public var errorDescription: String? {
        switch self {
        case .missingLUTIdentifier: return "LUT 식별자가 없습니다."
        case .unknownLUT(let identifier): return "LUT를 찾을 수 없습니다: \(identifier)"
        case .invalidImageData: return "이미지 데이터를 해석할 수 없습니다."
        case .encodingFailed: return "파생 이미지 인코딩에 실패했습니다."
        case .unsupportedPlatform: return "이 플랫폼에서는 이미지 파생 처리를 사용할 수 없습니다."
        }
    }
}

/// Produces one role-specific derivative from an encoded original. Processing
/// is intentionally explicit: the caller supplies both the LUT identifier and
/// its library, so no Apple/system LUT bundle is ever loaded implicitly.
public struct MultiPhotoImageProcessor: Sendable {
    private let context: ImageContext

    public init() { context = ImageContext() }

    public func process(
        originalData: Data,
        selection: MultiPhotoLUTSelection,
        library: LUTLibrary,
        outputFormat: MultiPhotoOutputFormat = .heif
    ) throws -> MultiPhotoImageProcessingResult {
        guard let identifier = selection.identifier, !identifier.isEmpty else {
            throw MultiPhotoImageProcessingError.missingLUTIdentifier
        }
        guard let lut = library.lut(for: identifier) else {
            throw MultiPhotoImageProcessingError.unknownLUT(identifier)
        }
        let derived = try context.apply(
            originalData: originalData,
            lut: lut,
            intensity: selection.intensity,
            outputFormat: outputFormat
        )
        return MultiPhotoImageProcessingResult(
            data: derived,
            lutIdentifier: identifier,
            lutIntensity: selection.intensity
        )
    }
}

private struct ImageContext: Sendable {
    #if canImport(CoreImage) && canImport(ImageIO) && canImport(UniformTypeIdentifiers)
    private let ciContext: CIContext

    init() { ciContext = CIContext(options: [.cacheIntermediates: false]) }

    func apply(
        originalData: Data,
        lut: CubeLUT,
        intensity: Double,
        outputFormat: MultiPhotoOutputFormat
    ) throws -> Data {
        guard let input = CIImage(data: originalData) else {
            throw MultiPhotoImageProcessingError.invalidImageData
        }
        let dimension = max(2, lut.descriptor.size)
        var cube = [Float]()
        cube.reserveCapacity(dimension * dimension * dimension * 4)
        for blue in 0..<dimension {
            for green in 0..<dimension {
                for red in 0..<dimension {
                    let source = SIMD3<Double>(
                        Double(red) / Double(dimension - 1),
                        Double(green) / Double(dimension - 1),
                        Double(blue) / Double(dimension - 1)
                    )
                    let mapped = lut.sample(red: source.x, green: source.y, blue: source.z)
                    let amount = Float(min(max(intensity, 0), 1))
                    cube.append(Float(source.x) * (1 - amount) + Float(mapped.red) * amount)
                    cube.append(Float(source.y) * (1 - amount) + Float(mapped.green) * amount)
                    cube.append(Float(source.z) * (1 - amount) + Float(mapped.blue) * amount)
                    cube.append(1)
                }
            }
        }
        let cubeData = cube.withUnsafeBufferPointer { Data(buffer: $0) }
        guard let filter = CIFilter(name: "CIColorCubeWithColorSpace") else {
            throw MultiPhotoImageProcessingError.encodingFailed
        }
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(dimension, forKey: "inputCubeDimension")
        filter.setValue(cubeData, forKey: "inputCubeData")
        filter.setValue(CGColorSpace(name: CGColorSpace.sRGB)!, forKey: "inputColorSpace")
        guard let output = filter.outputImage,
              let cgImage = ciContext.createCGImage(output, from: output.extent) else {
            throw MultiPhotoImageProcessingError.encodingFailed
        }
        let data = NSMutableData()
        let type: CFString = outputFormat == .heif ? UTType.heic.identifier as CFString : UTType.jpeg.identifier as CFString
        guard let destination = CGImageDestinationCreateWithData(data, type, 1, nil) else {
            throw MultiPhotoImageProcessingError.encodingFailed
        }
        let properties: [CFString: Any] = [kCGImagePropertyHasAlpha: false]
        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw MultiPhotoImageProcessingError.encodingFailed
        }
        return data as Data
    }
    #else
    init() {}

    func apply(
        originalData: Data,
        lut: CubeLUT,
        intensity: Double,
        outputFormat: MultiPhotoOutputFormat
    ) throws -> Data {
        throw MultiPhotoImageProcessingError.unsupportedPlatform
    }
    #endif
}

public typealias RoleLUTImagePipeline = MultiPhotoImageProcessor
