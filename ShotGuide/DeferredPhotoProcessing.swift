import AVFoundation
import CameraContracts
import CameraCore
import CameraLUTRender
import CameraMediaProcessing
import CameraQualityRender
import CoreLocation
import CoreImage
import struct MultiPhotoModeRuntime.MultiPhotoStagedResult
import enum CameraCore.CaptureOutputStoragePolicy
import Foundation
import ImageIO
import ImagePipeline
import LUTKit
import Photos
import UniformTypeIdentifiers
import UIKit

enum DeferredPhotoProcessingError: Error, LocalizedError, Sendable {
    case invalidTakeID
    case missingJob(String)
    case missingOriginalData
    case invalidJob(String)
    case photosAuthorizationRequired
    case photoLibrarySaveFailed(String)
    case photoLibraryReadbackFailed(String)
    case missingLUT(String)
    case unsupportedRawLUT
    case compositionUnavailable(String)
    case livePhotoPairUnavailable(String)
    case unsupportedSchemaVersion(Int)

    var errorDescription: String? {
        switch self {
        case .invalidTakeID:
            return "사진 처리 작업 식별자가 유효하지 않습니다."
        case .missingJob(let takeID):
            return "사진 처리 작업을 찾을 수 없습니다: \(takeID)"
        case .missingOriginalData:
            return "사진 원본 데이터가 없습니다."
        case .invalidJob(let detail):
            return "사진 처리 작업이 유효하지 않습니다: \(detail)"
        case .photosAuthorizationRequired:
            return "Photos 접근 권한이 필요합니다."
        case .photoLibrarySaveFailed(let detail):
            return "Photos 원본 저장에 실패했습니다: \(detail)"
        case .photoLibraryReadbackFailed(let detail):
            return "Photos 저장 결과를 확인할 수 없습니다: \(detail)"
        case .missingLUT(let identifier):
            return "LUT 스냅샷을 찾을 수 없습니다: \(identifier)"
        case .unsupportedRawLUT:
            return "RAW 원본에는 LUT 파생 이미지를 만들 수 없습니다."
        case .compositionUnavailable(let detail):
            return "멀티사진 합성 결과를 만들 수 없습니다: \(detail)"
        case .livePhotoPairUnavailable(let detail):
            return "Live Photo 쌍을 보존할 수 없습니다: \(detail)"
        case .unsupportedSchemaVersion(let version):
            return "지원하지 않는 사진 처리 작업 버전입니다: \(version)"
        }
    }
}

private final class DeferredPhotoExportCancellation: @unchecked Sendable {
    private let exporter: AVAssetExportSession

    init(_ exporter: AVAssetExportSession) {
        self.exporter = exporter
    }

    func cancel() {
        exporter.cancelExport()
    }
}

actor DeferredPhotoProcessing {
    static let shared: DeferredPhotoProcessing = {
        let context = CIContext(options: [
            .cacheIntermediates: false,
            .useSoftwareRenderer: false
        ])
        let lutRenderer = CameraLUTRender.CameraLUTRenderer(context: context)
        let qualityRenderer = CameraQualityRenderer(lutRenderer: lutRenderer)
        let backgroundContext = CIContext(options: [
            .cacheIntermediates: false,
            .useSoftwareRenderer: true
        ])
        let backgroundLUTRenderer = CameraLUTRender.CameraLUTRenderer(context: backgroundContext)
        let backgroundQualityRenderer = CameraQualityRenderer(lutRenderer: backgroundLUTRenderer)
        return DeferredPhotoProcessing(
            imageProcessor: CameraEncodedImageProcessor(
                qualityRenderer: qualityRenderer,
                lutRenderer: lutRenderer
            ),
            compositionProcessor: MultiPhotoCompositionProcessor(context: context),
            processingContext: context,
            lutVideoProcessor: CameraLUTVideoProcessor(usesSoftwareRenderer: false),
            backgroundImageProcessor: CameraEncodedImageProcessor(
                qualityRenderer: backgroundQualityRenderer,
                lutRenderer: backgroundLUTRenderer
            ),
            backgroundCompositionProcessor: MultiPhotoCompositionProcessor(context: backgroundContext),
            backgroundProcessingContext: backgroundContext,
            backgroundLUTVideoProcessor: CameraLUTVideoProcessor(usesSoftwareRenderer: true)
        )
    }()

    private let renderer: PhotoRenderer
    private let lutVideoProcessor: CameraLUTVideoProcessor
    private let backgroundLUTVideoProcessor: CameraLUTVideoProcessor
    private var activeTakeIDs: Set<String> = []
    private var autoRetryAttempts: [String: Int] = [:]
    private var waitingTakeIDs: [String: [CheckedContinuation<Void, Never>]] = [:]

    private enum JobKind: String, Codable, Sendable {
        case multiPhoto
        case singlePhoto
    }

    private enum JobStage: String, Codable, Sendable {
        case originalsPersisted
        case originalsSaved
        case processing
        case outputsPersisted
        case completed
        case blocked
    }

    private struct DeferredPhotoJob: Codable, Sendable {
        static let currentSchemaVersion = 3

        let schemaVersion: Int
        let kind: JobKind
        let takeID: String
        let multiPhotoTake: MultiPhotoTake?
        let phaseTimings: [MultiPhotoPhaseTiming]
        let lutConfiguration: MultiPhotoLUTConfiguration?
        let outputFormat: MultiPhotoOutputFormat?
        let compositionRequest: MultiPhotoCompositionRequest?
        let photoCodec: PhotoCodec?
        let lutIdentifier: String?
        let backgroundOnly: Bool
        let standardIntensity: Double?
        let metadataSnapshot: CaptureMetadataSnapshot?
        let nativeMetadata: [String: String]
        let originalFiles: [String: String]
        let auxiliaryFiles: [String: String]
        var lutFile: String?
        let saveToPhotos: Bool
        let createdAt: Date
        var storagePolicy: CaptureOutputStoragePolicy
        let regionalLUT: RegionLUTSnapshot?
        /// APRALL2801: requested software depth-of-field f-number, nil when the
        /// effect is off. Applied as a masked background blur during processing.
        let softwareApertureFNumber: Double?
        /// PORTRA1003: portrait-only controls, independent from the generic
        /// photo software-aperture path.
        let portraitEffects: PortraitEffectsConfiguration?
        let portraitLightingEffect: PortraitLightingEffect?
        let portraitLightingIntensity: Double?
        let legacyOutputStoragePolicy: String?

        var derivativeFiles: [String: String]
        var derivativePairedVideoFiles: [String: String]
        var compositionFiles: [String: String]
        var originalPhotoLibraryIdentifiers: [String: String]
        var derivativePhotoLibraryIdentifiers: [String: String]
        var compositionPhotoLibraryIdentifiers: [String: String]
        var failures: [String: String]
        var stage: JobStage
        var missingLUTIdentifier: String?

        var isRunnable: Bool {
            stage != .completed && (stage != .blocked || missingLUTIdentifier != nil)
        }

        var originalKeys: [String] {
            originalFiles.keys.sorted()
        }

        init(
            kind: JobKind,
            takeID: String,
            multiPhotoTake: MultiPhotoTake? = nil,
            phaseTimings: [MultiPhotoPhaseTiming] = [],
            lutConfiguration: MultiPhotoLUTConfiguration? = nil,
            outputFormat: MultiPhotoOutputFormat? = nil,
            compositionRequest: MultiPhotoCompositionRequest? = nil,
            photoCodec: PhotoCodec? = nil,
            lutIdentifier: String? = nil,
            backgroundOnly: Bool = false,
            standardIntensity: Double? = nil,
            metadataSnapshot: CaptureMetadataSnapshot?,
            nativeMetadata: [String: String] = [:],
            originalFiles: [String: String],
            auxiliaryFiles: [String: String] = [:],
            lutFile: String?,
            saveToPhotos: Bool,
            createdAt: Date,
            storagePolicy: CaptureOutputStoragePolicy = .processedOnly,
            regionalLUT: RegionLUTSnapshot? = nil,
            softwareApertureFNumber: Double? = nil,
            portraitEffects: PortraitEffectsConfiguration? = nil,
            portraitLightingEffect: PortraitLightingEffect? = nil,
            portraitLightingIntensity: Double? = nil,
            legacyOutputStoragePolicy: String? = nil,
            derivativeFiles: [String: String] = [:],
            derivativePairedVideoFiles: [String: String] = [:],
            compositionFiles: [String: String] = [:],
            originalPhotoLibraryIdentifiers: [String: String] = [:],
            derivativePhotoLibraryIdentifiers: [String: String] = [:],
            compositionPhotoLibraryIdentifiers: [String: String] = [:],
            failures: [String: String] = [:],
            stage: JobStage = .originalsPersisted,
            missingLUTIdentifier: String? = nil
        ) {
            self.schemaVersion = Self.currentSchemaVersion
            self.kind = kind
            self.takeID = takeID
            self.multiPhotoTake = multiPhotoTake
            self.phaseTimings = phaseTimings
            self.lutConfiguration = lutConfiguration
            self.outputFormat = outputFormat
            self.compositionRequest = compositionRequest
            self.photoCodec = photoCodec
            self.lutIdentifier = lutIdentifier
            self.backgroundOnly = backgroundOnly
            self.standardIntensity = standardIntensity.map { min(max($0.isFinite ? $0 : 0, 0), 1) }
            self.metadataSnapshot = metadataSnapshot
            self.nativeMetadata = nativeMetadata
            self.originalFiles = originalFiles
            self.auxiliaryFiles = auxiliaryFiles
            self.lutFile = lutFile
            self.saveToPhotos = saveToPhotos
            self.createdAt = createdAt
            self.storagePolicy = storagePolicy
            self.regionalLUT = regionalLUT
            self.softwareApertureFNumber = softwareApertureFNumber
            self.portraitEffects = portraitEffects
            self.portraitLightingEffect = portraitLightingEffect
            self.portraitLightingIntensity = portraitLightingIntensity.map {
                min(max($0.isFinite ? $0 : 0, 0), 1)
            }
            self.legacyOutputStoragePolicy = legacyOutputStoragePolicy
            self.derivativeFiles = derivativeFiles
            self.derivativePairedVideoFiles = derivativePairedVideoFiles
            self.compositionFiles = compositionFiles
            self.originalPhotoLibraryIdentifiers = originalPhotoLibraryIdentifiers
            self.derivativePhotoLibraryIdentifiers = derivativePhotoLibraryIdentifiers
            self.compositionPhotoLibraryIdentifiers = compositionPhotoLibraryIdentifiers
            self.failures = failures
            self.stage = stage
            self.missingLUTIdentifier = missingLUTIdentifier
        }

        private enum CodingKeys: String, CodingKey {
            case schemaVersion, kind, takeID, multiPhotoTake, phaseTimings
            case lutConfiguration, outputFormat, compositionRequest, photoCodec
            case lutIdentifier, backgroundOnly, standardIntensity, metadataSnapshot, nativeMetadata
            case originalFiles, auxiliaryFiles, lutFile, saveToPhotos, createdAt
            case storagePolicy, regionalLUT, legacyOutputStoragePolicy
            case softwareApertureFNumber, portraitEffects, portraitLightingEffect
            case portraitLightingIntensity
            case derivativeFiles, derivativePairedVideoFiles, compositionFiles
            case originalPhotoLibraryIdentifiers, derivativePhotoLibraryIdentifiers
            case compositionPhotoLibraryIdentifiers, failures, stage, missingLUTIdentifier
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            schemaVersion = try values.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
            guard schemaVersion <= Self.currentSchemaVersion else {
                throw DeferredPhotoProcessingError.unsupportedSchemaVersion(schemaVersion)
            }
            kind = try values.decode(JobKind.self, forKey: .kind)
            takeID = try values.decode(String.self, forKey: .takeID)
            multiPhotoTake = try values.decodeIfPresent(MultiPhotoTake.self, forKey: .multiPhotoTake)
            phaseTimings = try values.decodeIfPresent([MultiPhotoPhaseTiming].self, forKey: .phaseTimings) ?? []
            lutConfiguration = try values.decodeIfPresent(MultiPhotoLUTConfiguration.self, forKey: .lutConfiguration)
            outputFormat = try values.decodeIfPresent(MultiPhotoOutputFormat.self, forKey: .outputFormat)
            compositionRequest = try values.decodeIfPresent(MultiPhotoCompositionRequest.self, forKey: .compositionRequest)
            photoCodec = try values.decodeIfPresent(PhotoCodec.self, forKey: .photoCodec)
            lutIdentifier = try values.decodeIfPresent(String.self, forKey: .lutIdentifier)
            backgroundOnly = try values.decodeIfPresent(Bool.self, forKey: .backgroundOnly) ?? false
            standardIntensity = try values.decodeIfPresent(Double.self, forKey: .standardIntensity)
            metadataSnapshot = try values.decodeIfPresent(CaptureMetadataSnapshot.self, forKey: .metadataSnapshot)
            nativeMetadata = try values.decodeIfPresent([String: String].self, forKey: .nativeMetadata) ?? [:]
            originalFiles = try values.decodeIfPresent([String: String].self, forKey: .originalFiles) ?? [:]
            auxiliaryFiles = try values.decodeIfPresent([String: String].self, forKey: .auxiliaryFiles) ?? [:]
            lutFile = try values.decodeIfPresent(String.self, forKey: .lutFile)
            saveToPhotos = try values.decodeIfPresent(Bool.self, forKey: .saveToPhotos) ?? true
            createdAt = try values.decodeIfPresent(Date.self, forKey: .createdAt) ?? .distantPast
            let decodedSchema = schemaVersion
            storagePolicy = try values.decodeIfPresent(
                CaptureOutputStoragePolicy.self,
                forKey: .storagePolicy
            ) ?? Self.legacyDefaultStoragePolicy(for: decodedSchema)
            regionalLUT = try values.decodeIfPresent(RegionLUTSnapshot.self, forKey: .regionalLUT)
            softwareApertureFNumber = try values.decodeIfPresent(Double.self, forKey: .softwareApertureFNumber)
            portraitEffects = try values.decodeIfPresent(
                PortraitEffectsConfiguration.self,
                forKey: .portraitEffects
            )
            portraitLightingEffect = try values.decodeIfPresent(
                PortraitLightingEffect.self,
                forKey: .portraitLightingEffect
            )
            portraitLightingIntensity = try values.decodeIfPresent(
                Double.self,
                forKey: .portraitLightingIntensity
            ).map { min(max($0.isFinite ? $0 : 0, 0), 1) }
            legacyOutputStoragePolicy = try values.decodeIfPresent(
                String.self,
                forKey: .legacyOutputStoragePolicy
            )
            derivativeFiles = try values.decodeIfPresent([String: String].self, forKey: .derivativeFiles) ?? [:]
            derivativePairedVideoFiles = try values.decodeIfPresent(
                [String: String].self,
                forKey: .derivativePairedVideoFiles
            ) ?? [:]
            compositionFiles = try values.decodeIfPresent([String: String].self, forKey: .compositionFiles) ?? [:]
            originalPhotoLibraryIdentifiers = try values.decodeIfPresent(
                [String: String].self,
                forKey: .originalPhotoLibraryIdentifiers
            ) ?? [:]
            derivativePhotoLibraryIdentifiers = try values.decodeIfPresent(
                [String: String].self,
                forKey: .derivativePhotoLibraryIdentifiers
            ) ?? [:]
            compositionPhotoLibraryIdentifiers = try values.decodeIfPresent(
                [String: String].self,
                forKey: .compositionPhotoLibraryIdentifiers
            ) ?? [:]
            failures = try values.decodeIfPresent([String: String].self, forKey: .failures) ?? [:]
            stage = try values.decodeIfPresent(JobStage.self, forKey: .stage) ?? .originalsPersisted
            missingLUTIdentifier = try values.decodeIfPresent(String.self, forKey: .missingLUTIdentifier)
        }

        static func legacyDefaultStoragePolicy(for schemaVersion: Int) -> CaptureOutputStoragePolicy {
            schemaVersion >= currentSchemaVersion ? .processedOnly : .originalAndProcessed
        }

        var expectedDerivativeKeys: [String] {
            switch kind {
            case .multiPhoto:
                guard let configuration = lutConfiguration else { return [] }
                return storagePolicy == .processedOnly || DeferredPhotoProcessing.requestsLUT(configuration)
                    ? originalKeys
                    : []
            case .singlePhoto:
                guard let intensity = standardIntensity else {
                    return storagePolicy == .processedOnly ? ["processed"] : []
                }
                let requestsLUT = (lutIdentifier.map {
                    DeferredPhotoProcessing.requestsLUT(
                        intensity: intensity,
                        identifier: $0
                    )
                } ?? (intensity.isFinite && intensity > 0))
                    || regionalLUT?.hasEffect == true
                let requestsAperture = softwareApertureFNumber.map {
                    SoftwareApertureRenderer.hasEffect(fNumber: $0)
                } ?? false
                return storagePolicy == .processedOnly || requestsLUT || requiresPortraitRender || requestsAperture
                    ? ["processed"] : []
            }
        }

        var expectedCompositionKeys: [String] {
            compositionRequest.map { [$0.targetFOV.rawValue] } ?? []
        }

        var hasPortraitEffectsConfiguration: Bool {
            portraitEffects != nil || portraitLightingEffect != nil
        }

        var requiresPortraitRender: Bool {
            if let portraitEffects {
                return portraitEffects.requiresRendering(
                    lighting: portraitLightingEffect ?? .natural,
                    intensity: portraitLightingIntensity ?? 1
                )
            }
            guard let portraitLightingEffect else { return false }
            let intensity = portraitLightingIntensity ?? 1
            return portraitLightingEffect != .natural && intensity.isFinite && intensity > 0
        }
    }

    private struct PhotoLibraryItem: Sendable {
        let key: String
        let relativePath: String
        let identifier: String?
        let pairedVideoRelativePath: String?
    }

    private struct LivePhotoStillImageTime: Equatable, Sendable {
        let seconds: Double
        let value: String
    }

    private struct LivePhotoPairContract: Equatable, Sendable {
        let assetIdentifier: String
        let stillImageTime: LivePhotoStillImageTime
    }

    private struct PhotoSaveItem {
        let key: String
        let data: Data
        let filename: String
        let capturedAt: Date
        let location: CLLocation?
        let pairedVideoData: Data?
        let pairedVideoFilename: String?
        var isDeferredProxy = false
    }

    init(
        imageProcessor: CameraEncodedImageProcessor = CameraEncodedImageProcessor(),
        compositionProcessor: MultiPhotoCompositionProcessor = MultiPhotoCompositionProcessor(),
        processingContext: CIContext? = nil,
        lutVideoProcessor: CameraLUTVideoProcessor = CameraLUTVideoProcessor(),
        backgroundImageProcessor: CameraEncodedImageProcessor? = nil,
        backgroundCompositionProcessor: MultiPhotoCompositionProcessor? = nil,
        backgroundProcessingContext: CIContext? = nil,
        backgroundLUTVideoProcessor: CameraLUTVideoProcessor? = nil
    ) {
        let foregroundContext = processingContext ?? CIContext(options: [.cacheIntermediates: false])
        let softwareContext = backgroundProcessingContext ?? CIContext(options: [
            .cacheIntermediates: false,
            .useSoftwareRenderer: true
        ])
        self.renderer = PhotoRenderer(
            imageProcessor: imageProcessor,
            backgroundImageProcessor: backgroundImageProcessor ?? Self.makeImageProcessor(context: softwareContext),
            compositionProcessor: compositionProcessor,
            backgroundCompositionProcessor: backgroundCompositionProcessor ?? MultiPhotoCompositionProcessor(context: softwareContext),
            processingContext: foregroundContext, backgroundProcessingContext: softwareContext
        )
        self.lutVideoProcessor = lutVideoProcessor
        self.backgroundLUTVideoProcessor = backgroundLUTVideoProcessor
            ?? CameraLUTVideoProcessor(usesSoftwareRenderer: true)
    }

    // QUEUE27001: synchronous image rendering must not occupy the actor
    // that journals and saves originals from the next capture.
    private actor PhotoRenderer {
        let imageProcessor: CameraEncodedImageProcessor
        let backgroundImageProcessor: CameraEncodedImageProcessor
        let compositionProcessor: MultiPhotoCompositionProcessor
        let backgroundCompositionProcessor: MultiPhotoCompositionProcessor
        let processingContext: CIContext
        let backgroundProcessingContext: CIContext

        init(imageProcessor: CameraEncodedImageProcessor,
             backgroundImageProcessor: CameraEncodedImageProcessor,
             compositionProcessor: MultiPhotoCompositionProcessor,
             backgroundCompositionProcessor: MultiPhotoCompositionProcessor,
             processingContext: CIContext, backgroundProcessingContext: CIContext) {
            self.imageProcessor = imageProcessor
            self.backgroundImageProcessor = backgroundImageProcessor
            self.compositionProcessor = compositionProcessor
            self.backgroundCompositionProcessor = backgroundCompositionProcessor
            self.processingContext = processingContext
            self.backgroundProcessingContext = backgroundProcessingContext
        }

        func processSinglePhoto(original: Data, cube: CubeLUT, intensity: Double, codec: PhotoCodec,
                                backgroundOnly: Bool, regionalLUT: RegionLUTSnapshot?,
                                depthData: Data?, depthIsDisparity: Bool, matteData: Data?,
                                usesSoftwareRenderer: Bool) throws -> Data {
            try Task.checkCancellation()
            if backgroundOnly || regionalLUT?.hasEffect == true {
                return try CinematicBackgroundLUTRenderer.apply(
                    CameraLUTItem(cube: cube), intensity: intensity, to: original,
                    depthData: depthData, depthIsDisparity: depthIsDisparity,
                    portraitEffectsMatte: matteData,
                    codec: DeferredPhotoProcessing.captureCodec(for: codec),
                    usesSoftwareRenderer: usesSoftwareRenderer, regionalLUT: regionalLUT
                ).data
            }
            let processor = usesSoftwareRenderer ? backgroundImageProcessor : imageProcessor
            return try processor.process(originalData: original, lut: cube, intensity: intensity,
                outputFormat: DeferredPhotoProcessing.imageOutputFormat(for: codec)).data
        }

        /// APRALL2801: apply the software depth-of-field blur to processed still
        /// data via the shared renderer. Reuses the LUT paths' mask selection.
        func applySoftwareAperture(imageData: Data, fNumber: Double, codec: PhotoCodec,
                                   depthData: Data?, depthIsDisparity: Bool, matteData: Data?,
                                   usesSoftwareRenderer: Bool) throws -> (data: Data, maskSource: String) {
            try Task.checkCancellation()
            return try CinematicBackgroundLUTRenderer.applySoftwareAperture(
                to: imageData, fNumber: fNumber,
                depthData: depthData, depthIsDisparity: depthIsDisparity,
                portraitEffectsMatte: matteData,
                codec: DeferredPhotoProcessing.captureCodec(for: codec),
                usesSoftwareRenderer: usesSoftwareRenderer
            )
        }

        func processMultiPhoto(originalData: Data, selection: MultiPhotoLUTSelection,
                               library: LUTLibrary, outputFormat: MultiPhotoOutputFormat,
                               usesSoftwareRenderer: Bool) throws -> (data: Data, lutIdentifier: String, lutIntensity: Double) {
            try Task.checkCancellation()
            let processor = MultiPhotoImageProcessor(
                processor: usesSoftwareRenderer ? backgroundImageProcessor : imageProcessor)
            let result = try processor.process(originalData: originalData, selection: selection,
                                               library: library, outputFormat: outputFormat)
            return (result.data, result.lutIdentifier, result.lutIntensity)
        }

        func processComposition(
            take: MultiPhotoTake,
            dataByAssetID: [String: Data],
            request: MultiPhotoCompositionRequest,
            outputFormat: MultiPhotoOutputFormat,
            usesSoftwareRenderer: Bool
        ) throws -> (data: Data, asset: MultiPhotoCompositionAsset) {
            guard Set(take.assets.map(\.role)) == DeferredPhotoProcessing.requiredCompositionRoles else {
                throw DeferredPhotoProcessingError.invalidJob("composition requires rear three roles")
            }
            let dataByRole = Dictionary(uniqueKeysWithValues: take.assets.compactMap { asset in
                dataByAssetID[asset.id].map { data in (asset.role, data) }
            })
            let assetIDsByRole = Dictionary(uniqueKeysWithValues: take.assets.map { ($0.role, $0.id) })

            if request.targetFOV == .telephoto,
               request.calibration.version != "baseline-v1" {
                let result = try TelephotoPanoramaExpansionCore(
                    context: usesSoftwareRenderer ? backgroundProcessingContext : processingContext
                ).process(
                    take: take,
                    dataByAssetID: dataByAssetID,
                    calibration: request.calibration,
                    outputFormat: outputFormat
                )
                guard result.isDerived, let asset = result.asset else {
                    throw DeferredPhotoProcessingError.compositionUnavailable(
                        result.fallbackReason ?? "telephoto_reference_only"
                    )
                }
                return (result.data, asset)
            }

            if request.targetFOV == .ultraWide,
               request.calibration.version != "baseline-v1" {
                let result = try RearUltraWideDetailFusionCore(
                    context: usesSoftwareRenderer ? backgroundProcessingContext : processingContext
                ).process(
                    take: take,
                    dataByAssetID: dataByAssetID,
                    calibration: request.calibration,
                    outputFormat: outputFormat
                )
                guard result.isDerived, let asset = result.asset else {
                    throw DeferredPhotoProcessingError.compositionUnavailable(
                        result.fallbackReason ?? "ultrawide_reference_only"
                    )
                }
                return (result.data, asset)
            }

            let processor = usesSoftwareRenderer
                ? backgroundCompositionProcessor
                : compositionProcessor
            let result = try processor.process(
                originalDataByRole: dataByRole,
                assetIDsByRole: assetIDsByRole,
                request: request,
                outputFormat: outputFormat
            )
            return (result.data, result.asset)
        }
    }

    private static func makeImageProcessor(context: CIContext) -> CameraEncodedImageProcessor {
        let lutRenderer = CameraLUTRender.CameraLUTRenderer(context: context)
        return CameraEncodedImageProcessor(
            qualityRenderer: CameraQualityRenderer(lutRenderer: lutRenderer),
            lutRenderer: lutRenderer
        )
    }

    func enqueue(
        staged: MultiPhotoStagedResult,
        lutConfiguration: MultiPhotoLUTConfiguration,
        lutLibrary: LUTLibrary,
        outputFormat: MultiPhotoOutputFormat,
        compositionRequest: MultiPhotoCompositionRequest?,
        metadataSnapshot: CaptureMetadataSnapshot?,
        storagePolicy: CaptureOutputStoragePolicy = .processedOnly
    ) async throws -> String {
        let takeID = try validatedTakeID(staged.take.takeID)
        await acquireTakeLock(takeID)
        defer { releaseTakeLock(takeID) }
        // A delivered capture must reach durable storage even if its UI task was cancelled.
        let directory = try jobDirectory(for: takeID, create: true)
        let originalsDirectory = directory.appendingPathComponent("originals", isDirectory: true)
        try FileManager.default.createDirectory(at: originalsDirectory, withIntermediateDirectories: true)

        var originalFiles: [String: String] = [:]
        for asset in staged.take.assets {
            guard let data = staged.dataByAssetID[asset.id], !data.isEmpty else {
                throw DeferredPhotoProcessingError.missingOriginalData
            }
            let filename = Self.multiPhotoResourceFilename(assetID: asset.id, data: data)
            let relativePath = "originals/\(filename)"
            try Self.write(data, to: directory.appendingPathComponent(relativePath))
            originalFiles[asset.id] = relativePath
        }

        var lutFile: String?
        var missingLUTIdentifier: String?
        if Self.requestsLUT(lutConfiguration) {
            guard let identifier = lutConfiguration.identifier else {
                throw DeferredPhotoProcessingError.invalidJob("LUT identifier")
            }
            if let cube = lutLibrary.lut(for: identifier) {
                lutFile = try Self.persistLUT(cube, in: directory)
            } else {
                // Keep the requested identifier. Never replace a removed LUT with identity.
                missingLUTIdentifier = identifier
            }
        }

        let job = DeferredPhotoJob(
            kind: .multiPhoto,
            takeID: takeID,
            multiPhotoTake: staged.take,
            phaseTimings: staged.phaseTimings,
            lutConfiguration: lutConfiguration,
            outputFormat: outputFormat,
            compositionRequest: compositionRequest,
            lutIdentifier: lutConfiguration.identifier,
            metadataSnapshot: metadataSnapshot,
            originalFiles: originalFiles,
            lutFile: lutFile,
            saveToPhotos: true,
            createdAt: metadataSnapshot?.capturedAt ?? Date(),
            storagePolicy: storagePolicy,
            missingLUTIdentifier: missingLUTIdentifier
        )
        try Self.persist(job, at: directory)
        return takeID
    }

    func enqueueSinglePhoto(
        nativeResult: CaptureResult,
        lutCube: CubeLUT,
        intensity: Double,
        codec: CapturePhotoCodec,
        backgroundOnly: Bool,
        metadataSnapshot: CaptureMetadataSnapshot?,
        regionalLUT: RegionLUTSnapshot? = nil,
        storagePolicy: CaptureOutputStoragePolicy = .processedOnly,
        saveToPhotos: Bool = true,
        softwareApertureFNumber: Double? = nil,
        portraitEffects: PortraitEffectsConfiguration? = nil,
        portraitLightingEffect: PortraitLightingEffect? = nil,
        portraitLightingIntensity: Double? = nil
    ) async throws -> String {
        guard nativeResult.kind == .photo else {
            throw DeferredPhotoProcessingError.invalidJob("photo result required")
        }
        let data = nativeResult.photoPayload?.imageData ?? nativeResult.data
        guard let data, !data.isEmpty else {
            throw DeferredPhotoProcessingError.missingOriginalData
        }
        let takeID = try validatedTakeID(UUID().uuidString)
        await acquireTakeLock(takeID)
        defer { releaseTakeLock(takeID) }
        let directory = try jobDirectory(for: takeID, create: true)
        let originalsDirectory = directory.appendingPathComponent("originals", isDirectory: true)
        try FileManager.default.createDirectory(at: originalsDirectory, withIntermediateDirectories: true)
        let filename = "ShotGuide-\(safeFilename(takeID))-original.\(Self.fileExtension(for: data))"
        let originalPath = "originals/\(filename)"
        try Self.write(data, to: directory.appendingPathComponent(originalPath))

        var auxiliaryFiles: [String: String] = [:]
        if let nativeData = nativeResult.data, !nativeData.isEmpty {
            let path = "auxiliary/native-input.\(Self.fileExtension(for: nativeData))"
            try Self.write(nativeData, to: directory.appendingPathComponent(path))
            auxiliaryFiles["nativeInput"] = path
        }
        if let depthData = nativeResult.photoPayload?.depthData, !depthData.isEmpty {
            let path = "auxiliary/depth.png"
            try Self.write(depthData, to: directory.appendingPathComponent(path))
            auxiliaryFiles["depth"] = path
        }
        if let matte = nativeResult.photoPayload?.portraitEffectsMatte, !matte.isEmpty {
            let path = "auxiliary/portrait-effects-matte.png"
            try Self.write(matte, to: directory.appendingPathComponent(path))
            auxiliaryFiles["matte"] = path
        }
        if let calibrationData = nativeResult.photoPayload?.calibrationData, !calibrationData.isEmpty {
            let path = "auxiliary/calibration.data"
            try Self.write(calibrationData, to: directory.appendingPathComponent(path))
            auxiliaryFiles["calibration"] = path
        }
        if let pairedVideoURL = nativeResult.pairedVideoURL {
            guard pairedVideoURL.isFileURL,
                  FileManager.default.fileExists(atPath: pairedVideoURL.path) else {
                throw DeferredPhotoProcessingError.invalidJob("paired video")
            }
            let extensionName = pairedVideoURL.pathExtension.isEmpty
                ? "mov"
                : safeFilename(pairedVideoURL.pathExtension.lowercased())
            let path = "auxiliary/paired-video.\(extensionName)"
            let pairedData = try Data(contentsOf: pairedVideoURL, options: .mappedIfSafe)
            guard !pairedData.isEmpty else {
                throw DeferredPhotoProcessingError.invalidJob("paired video")
            }
            try Self.write(pairedData, to: directory.appendingPathComponent(path))
            auxiliaryFiles["pairedVideo"] = path
        }

        let journalCodec = PhotoCodec(rawValue: codec.rawValue) ?? .heif
        let unsupportedRawLUT = journalCodec == .raw
            && (
                Self.requestsLUT(intensity: intensity, identifier: lutCube.descriptor.identifier)
                    || regionalLUT?.hasEffect == true
            )
        let job = DeferredPhotoJob(
            kind: .singlePhoto,
            takeID: takeID,
            photoCodec: journalCodec,
            lutIdentifier: lutCube.descriptor.identifier,
            backgroundOnly: backgroundOnly,
            standardIntensity: intensity,
            metadataSnapshot: metadataSnapshot,
            nativeMetadata: nativeResult.metadata,
            originalFiles: ["original": originalPath],
            auxiliaryFiles: auxiliaryFiles,
            lutFile: try Self.persistLUT(lutCube, in: directory),
            saveToPhotos: saveToPhotos,
            createdAt: metadataSnapshot?.capturedAt ?? nativeResult.capturedAt,
            storagePolicy: storagePolicy,
            regionalLUT: regionalLUT,
            softwareApertureFNumber: softwareApertureFNumber,
            portraitEffects: nativeResult.pairedVideoURL == nil ? portraitEffects : nil,
            portraitLightingEffect: nativeResult.pairedVideoURL == nil
                ? portraitLightingEffect : nil,
            portraitLightingIntensity: nativeResult.pairedVideoURL == nil
                ? portraitLightingIntensity : nil,
            stage: unsupportedRawLUT ? .blocked : .originalsPersisted,
            missingLUTIdentifier: nil
        )
        try Self.persist(job, at: directory)
        return takeID
    }

    func saveOriginals(takeID: String) async throws -> [String] {
        migrateLegacyJobsIfNeeded()
        let validatedID = try validatedTakeID(takeID)
        await acquireTakeLock(validatedID)
        defer { releaseTakeLock(validatedID) }
        try Task.checkCancellation()
        let directory = try jobDirectory(for: validatedID, create: false)
        var job = try Self.loadJob(at: directory)
        do {
            let identifiers = try await saveOriginals(&job, at: directory)
            job.failures.removeValue(forKey: "originalSave")
            try Self.persist(job, at: directory)
            try Task.checkCancellation()
            return job.originalKeys.compactMap { identifiers[$0] }
        } catch {
            if !(error is CancellationError) {
                job.failures["originalSave"] = String(describing: error)
            }
            try? Self.persist(job, at: directory)
            throw error
        }
    }

    @discardableResult
    func savePendingOriginals() async -> Bool {
        migrateLegacyJobsIfNeeded()
        guard let directories = jobDirectories() else { return true }
        var complete = true
        for directory in directories {
            let job: DeferredPhotoJob
            do {
                job = try Self.loadJob(at: directory)
            } catch DeferredPhotoProcessingError.unsupportedSchemaVersion(_) {
                complete = false
                continue
            } catch {
                continue
            }
            guard job.stage != .completed else { continue }
            if !(await savePendingOriginals(for: job.takeID, at: directory)) {
                complete = false
            }
            if Task.isCancelled { return false }
        }
        return complete
    }

    func hasPendingJobs() -> Bool {
        migrateLegacyJobsIfNeeded()
        return jobDirectories()?.contains { directory in
            guard let job = try? Self.loadJob(at: directory) else { return true }
            if job.stage == .completed {
                return !Self.pendingOutputsAreComplete(
                    for: job,
                    at: directory,
                    includeComposition: true
                )
            }
            return job.isRunnable
        } ?? false
    }

    func processPending() async -> Bool {
        migrateLegacyJobsIfNeeded()
        guard let directories = jobDirectories() else { return true }

        var allComplete = true
        for directory in directories {
            guard var job = try? Self.loadJob(at: directory) else {
                allComplete = false
                continue
            }
            if job.stage == .completed {
                guard !Self.pendingOutputsAreComplete(
                    for: job,
                    at: directory,
                    includeComposition: true
                ) else { continue }
                job.stage = .outputsPersisted
                try? Self.persist(job, at: directory)
            }
            guard job.isRunnable else {
                allComplete = false
                continue
            }
            let finished = await processPendingJob(
                jobID: job.takeID,
                at: directory,
                includeComposition: true
            )
            if Task.isCancelled { return false }
            if !finished { allComplete = false }
        }
        return allComplete
    }

    /// Processes photo derivatives at caller priority. Composition remains
    /// gated by the device-idle check inside `processMultiPhoto`.
    @discardableResult
    func processPendingPriority() async -> Bool {
        _ = await savePendingOriginals()
        migrateLegacyJobsIfNeeded()
        guard let directories = jobDirectories() else { return true }

        var allComplete = true
        for directory in directories {
            guard var job = try? Self.loadJob(at: directory) else {
                allComplete = false
                continue
            }
            if job.stage == .completed {
                guard !Self.pendingOutputsAreComplete(
                    for: job,
                    at: directory,
                    includeComposition: false
                ) else { continue }
                job.stage = .outputsPersisted
                try? Self.persist(job, at: directory)
            }
            guard job.isRunnable else {
                allComplete = false
                continue
            }
            let finished = await processPendingJob(
                jobID: job.takeID,
                at: directory,
                includeComposition: false
            )
            if Task.isCancelled { return false }
            if !finished { allComplete = false }
        }
        return allComplete
    }

    /// Runs one persisted photo job immediately and returns the identifiers of
    /// the final Photos resources produced by the photo stage. A pending
    /// composition is intentionally excluded from the completion contract and
    /// remains for the idle-only pass.
    func processPriority(takeID: String) async throws -> [String] {
        migrateLegacyJobsIfNeeded()
        let validatedID = try validatedTakeID(takeID)
        await acquireTakeLock(validatedID)
        defer { releaseTakeLock(validatedID) }
        try Task.checkCancellation()
        let directory = try jobDirectory(for: validatedID, create: false)
        var job = try Self.loadJob(at: directory)
        guard job.stage != .completed else {
            guard Self.priorityOutputsAreComplete(for: job, at: directory) else {
                throw DeferredPhotoProcessingError.photoLibraryReadbackFailed(
                    job.takeID
                )
            }
            return Self.finalPhotoLibraryIdentifiers(for: job)
        }
        guard job.isRunnable else {
            throw DeferredPhotoProcessingError.invalidJob(
                job.failures.values.first ?? "photo job is blocked"
            )
        }
        do {
            if job.saveToPhotos {
                _ = try await saveOriginals(&job, at: directory)
                try Task.checkCancellation()
            }
            let usesSoftwareRenderer = await Self.usesSoftwareRendererForPriority()
            try Task.checkCancellation()
            try await process(
                job: &job,
                at: directory,
                includeComposition: false,
                usesSoftwareRenderer: usesSoftwareRenderer
            )
            try Task.checkCancellation()
            try Self.persist(job, at: directory)
        } catch {
            try? Self.persist(job, at: directory)
            throw error
        }
        if job.stage == .blocked {
            throw DeferredPhotoProcessingError.invalidJob(
                job.failures.values.first ?? "photo job is blocked"
            )
        }
        let identifiers = Self.finalPhotoLibraryIdentifiers(for: job)
        guard Self.priorityOutputsAreComplete(for: job, at: directory) else {
            if !Self.photosAuthorizationIsGranted() {
                throw DeferredPhotoProcessingError.photosAuthorizationRequired
            }
            throw DeferredPhotoProcessingError.photoLibraryReadbackFailed(
                job.takeID
            )
        }
        return identifiers
    }

    private func process(
        job: inout DeferredPhotoJob,
        at directory: URL,
        includeComposition: Bool,
        usesSoftwareRenderer: Bool
    ) async throws {
        if job.lutFile == nil, job.missingLUTIdentifier != nil {
            guard await resolveMissingLUT(&job, at: directory) else { return }
        }
        switch job.kind {
        case .multiPhoto:
            try await processMultiPhoto(
                &job,
                at: directory,
                includeComposition: includeComposition,
                usesSoftwareRenderer: usesSoftwareRenderer
            )
        case .singlePhoto:
            try await processSinglePhoto(
                &job,
                at: directory,
                usesSoftwareRenderer: usesSoftwareRenderer
            )
        }
    }

    private func resolveMissingLUT(
        _ job: inout DeferredPhotoJob,
        at directory: URL
    ) async -> Bool {
        guard let identifier = job.missingLUTIdentifier else { return true }
        do {
            let items = try await CameraLUTLibrary().load()
            guard let item = items.first(where: { $0.id == identifier }) else {
                job.stage = .blocked
                job.failures["lut"] = DeferredPhotoProcessingError.missingLUT(
                    identifier
                ).localizedDescription
                try? Self.persist(job, at: directory)
                return false
            }
            job.lutFile = try Self.persistLUT(item.cube, in: directory)
            job.missingLUTIdentifier = nil
            job.failures.removeValue(forKey: "lut")
            try Self.persist(job, at: directory)
            return true
        } catch is CancellationError {
            return false
        } catch {
            job.stage = .blocked
            job.failures["lut"] = DeferredPhotoProcessingError.missingLUT(
                identifier
            ).localizedDescription
            try? Self.persist(job, at: directory)
            return false
        }
    }

    private func processMultiPhoto(
        _ job: inout DeferredPhotoJob,
        at directory: URL,
        includeComposition: Bool,
        usesSoftwareRenderer: Bool
    ) async throws {
        guard let take = job.multiPhotoTake,
              let configuration = job.lutConfiguration,
              let outputFormat = job.outputFormat else {
            throw DeferredPhotoProcessingError.invalidJob("multi-photo settings")
        }
        if includeComposition, job.compositionRequest != nil,
           (!Self.supportsExactComposition(take.plan)
                || Set(take.assets.map(\.role)) != Self.requiredCompositionRoles) {
            job.stage = .blocked
            job.failures["composition"] = Self.compositionBlockReason(for: take.plan)
            try Self.persist(job, at: directory)
            return
        }
        let wantsLUT = Self.requestsLUT(configuration)
        let cube = wantsLUT ? try loadLUT(for: job, at: directory) : nil
        let originalData = try Self.loadFiles(job.originalFiles, from: directory)
        let requiresDerivatives = job.storagePolicy == .processedOnly || wantsLUT

        if requiresDerivatives {
            let library = cube.map { LUTLibrary([$0]) }
            for asset in take.assets.sorted(by: { $0.id < $1.id }) {
                try Task.checkCancellation()
                if let existing = job.derivativeFiles[asset.id],
                   Self.fileExists(existing, in: directory) {
                    continue
                }
                guard let original = originalData[asset.id] else {
                    throw DeferredPhotoProcessingError.missingOriginalData
                }
                job.stage = .processing
                try Self.persist(job, at: directory)
                let outputData: Data
                let metadataFields: [String: String]
                if wantsLUT, let library {
                    let selection = MultiPhotoLUTSelection(
                        role: asset.role,
                        identifier: configuration.identifier,
                        intensity: configuration.intensity
                    )
                    let result = try await renderer.processMultiPhoto(
                        originalData: original, selection: selection, library: library,
                        outputFormat: outputFormat, usesSoftwareRenderer: usesSoftwareRenderer
                    )
                    outputData = result.data
                    metadataFields = [
                        "outputRole": "processed",
                        "lutIdentifier": result.lutIdentifier,
                        "lutIntensity": String(result.lutIntensity),
                        "pipeline": "shotguide_deferred_multiphoto_lut"
                    ]
                } else {
                    outputData = original
                    metadataFields = [
                        "outputRole": "processed",
                        "lutIdentifier": "identity",
                        "lutIntensity": "0",
                        "pipeline": "shotguide_deferred_multiphoto_identity"
                    ]
                }
                try Task.checkCancellation()
                let processed = Self.embedMetadata(
                    outputData,
                    snapshot: job.metadataSnapshot,
                    codec: outputFormat == .jpeg ? .jpeg : .heif,
                    fields: metadataFields
                )
                let suffix = wantsLUT ? "lut" : "processed"
                let relativePath = "derivatives/ShotGuide-\(safeFilename(asset.id))-\(suffix).\(Self.fileExtension(for: processed))"
                try Self.write(processed, to: directory.appendingPathComponent(relativePath))
                job.derivativeFiles[asset.id] = relativePath
                job.stage = .processing
                try Self.persist(job, at: directory)
                try Task.checkCancellation()
            }
        }

        if includeComposition, let request = job.compositionRequest {
            try Task.checkCancellation()
            guard !Self.heavyWorkIsDeferred() else {
                try await saveOutputs(&job, at: directory)
                return
            }
            let compositionKey = request.targetFOV.rawValue
            if job.compositionFiles[compositionKey] == nil
                || !Self.fileExists(job.compositionFiles[compositionKey] ?? "", in: directory) {
                job.stage = .processing
                try Self.persist(job, at: directory)
                let compositionDataByAssetID = try Self.compositionDataByAssetID(
                    take: take,
                    originalData: originalData,
                    derivativeFiles: job.derivativeFiles,
                    directory: directory,
                    requiresDerivatives: requiresDerivatives
                )
                let result: (data: Data, asset: MultiPhotoCompositionAsset)
                do {
                    result = try await renderer.processComposition(
                        take: take,
                        dataByAssetID: compositionDataByAssetID,
                        request: request,
                        outputFormat: outputFormat,
                        usesSoftwareRenderer: usesSoftwareRenderer
                    )
                } catch let error as DeferredPhotoProcessingError {
                    if case .compositionUnavailable = error {
                        job.stage = .blocked
                        job.failures["composition"] = error.localizedDescription
                        try Self.persist(job, at: directory)
                        return
                    }
                    throw error
                }
                try Task.checkCancellation()
                let outputData = Self.embedMetadata(
                    result.data,
                    snapshot: job.metadataSnapshot,
                    codec: outputFormat == .jpeg ? .jpeg : .heif,
                    fields: [
                        "outputRole": "composition",
                        "compositionFOV": result.asset.targetFOV.rawValue,
                        "compositionAssetID": result.asset.id,
                        "pipeline": "shotguide_deferred_multiphoto_composition"
                    ]
                )
                let relativePath = "composition/ShotGuide-\(safeFilename(job.takeID))-\(safeFilename(result.asset.id)).\(Self.fileExtension(for: outputData))"
                try Self.write(outputData, to: directory.appendingPathComponent(relativePath))
                job.compositionFiles[compositionKey] = relativePath
                job.stage = .processing
                try Self.persist(job, at: directory)
                try Task.checkCancellation()
            }
        }

        try await saveOutputs(&job, at: directory)
    }

    private func processSinglePhoto(
        _ job: inout DeferredPhotoJob,
        at directory: URL,
        usesSoftwareRenderer: Bool
    ) async throws {
        guard let codec = job.photoCodec,
              let intensity = job.standardIntensity,
              let lutURL = job.lutFile else {
            throw DeferredPhotoProcessingError.invalidJob("single-photo settings")
        }
        let cube = try Self.loadLUT(at: lutURL, directory: directory)
        let wantsLUT = Self.requestsLUT(intensity: intensity, identifier: cube.descriptor.identifier)
            || job.regionalLUT?.hasEffect == true
        // APRALL2801: software depth-of-field also needs a processed derivative.
        let wantsSoftwareAperture = codec != .raw
            && !job.hasPortraitEffectsConfiguration
            && (job.softwareApertureFNumber.map { SoftwareApertureRenderer.hasEffect(fNumber: $0) } ?? false)
        let requiresDerivative = job.storagePolicy == .processedOnly || wantsLUT
            || wantsSoftwareAperture || job.requiresPortraitRender
        if codec == .raw && wantsLUT {
            job.stage = .blocked
            job.failures["lut"] = DeferredPhotoProcessingError.unsupportedRawLUT.localizedDescription
            try Self.persist(job, at: directory)
            return
        }
        let originalURL = try Self.fileURL(for: "original", files: job.originalFiles, directory: directory)
        let original = try Data(contentsOf: originalURL, options: .mappedIfSafe)
        guard !original.isEmpty else {
            throw DeferredPhotoProcessingError.missingOriginalData
        }
        let processingInput = if let nativeInputPath = job.auxiliaryFiles["nativeInput"] {
            try Data(
                contentsOf: directory.appendingPathComponent(
                    try Self.validatedRelativePath(nativeInputPath)
                ),
                options: .mappedIfSafe
            )
        } else {
            original
        }
        let pairedVideoURL: URL?
        if let pairedVideoPath = job.auxiliaryFiles["pairedVideo"] {
            pairedVideoURL = directory.appendingPathComponent(
                try Self.validatedRelativePath(pairedVideoPath)
            )
            guard Self.fileExists(pairedVideoPath, in: directory) else {
                throw DeferredPhotoProcessingError.livePhotoPairUnavailable(
                    "paired video data"
                )
            }
        } else {
            pairedVideoURL = nil
        }
        let hasPairedDerivative = pairedVideoURL == nil || (
            job.derivativePairedVideoFiles["processed"].map {
                Self.fileExists($0, in: directory)
            } == true
        )
        let hasDerivative = job.derivativeFiles["processed"].map {
            Self.fileExists($0, in: directory)
        } == true && hasPairedDerivative
        if requiresDerivative && !hasDerivative {
            let depthData = job.auxiliaryFiles["depth"].flatMap {
                Self.optionalData(at: $0, in: directory)
            }
            let matteData = job.auxiliaryFiles["matte"].flatMap {
                Self.optionalData(at: $0, in: directory)
            }
            job.stage = .processing
            try Self.persist(job, at: directory)
            let depthPixelFormat = job.nativeMetadata["depthDataPixelFormat"].flatMap(UInt32.init)
            let disparityFormats: Set<OSType> = [
                kCVPixelFormatType_DisparityFloat16,
                kCVPixelFormatType_DisparityFloat32
            ]
            let depthIsDisparity = depthPixelFormat.map(disparityFormats.contains) ?? false
            // PORTRA1003: both mask-based LUT and Portrait effects need maps
            // matching the transformed image, otherwise segment that image again.
            let auxiliaryGeometryMatches = job.nativeMetadata["shotguideHorizonLevelledDegrees"] == nil
            let output: Data
            if !wantsLUT {
                // PORTRA1003: keep horizon leveling and other native transforms
                // while leaving the journal's original bytes/checkpoint intact.
                output = job.hasPortraitEffectsConfiguration ? processingInput : original
            } else {
                output = try await renderer.processSinglePhoto(
                    original: processingInput, cube: cube, intensity: intensity, codec: codec,
                    backgroundOnly: job.backgroundOnly, regionalLUT: job.regionalLUT,
                    depthData: auxiliaryGeometryMatches ? depthData : nil, depthIsDisparity: depthIsDisparity,
                    matteData: auxiliaryGeometryMatches ? matteData : nil, usesSoftwareRenderer: usesSoftwareRenderer
                )
            }
            try Task.checkCancellation()
            // APRALL2801: apply the software depth-of-field blur after LUT so the
            // saved still matches the preview. No-op when the aperture is off.
            var blurMaskSource: String?
            var apertureOutput = output
            var portraitMetadata: [String: String] = [:]
            if job.hasPortraitEffectsConfiguration {
                // Depth/matte were captured in the original sensor geometry.
                // Horizon leveling can crop/rotate `processingInput`, so avoid
                // applying a misregistered auxiliary map in that case.
                let rendered = PortraitLightingRenderer.renderPortraitPhoto(
                    imageData: output,
                    apertureFNumber: job.portraitEffects?.effectiveApertureFNumber,
                    effect: job.portraitLightingEffect ?? .natural,
                    intensity: job.portraitLightingIntensity ?? 1,
                    depthData: auxiliaryGeometryMatches ? depthData : nil,
                    depthIsDisparity: depthIsDisparity,
                    portraitEffectsMatteData: auxiliaryGeometryMatches ? matteData : nil,
                    codec: Self.captureCodec(for: codec)
                )
                apertureOutput = rendered.data
                blurMaskSource = rendered.maskSource
                portraitMetadata = [
                    "portraitEffectsApertureFNumber": job.portraitEffects?.effectiveApertureFNumber
                        .map { String(format: "%.1f", $0) } ?? "off",
                    "portraitEffectsBackgroundBlurApplied": String(rendered.backgroundBlurApplied),
                    "portraitEffectsMaskSource": rendered.maskSource,
                    "portraitLightingEffect": (job.portraitLightingEffect ?? .natural).rawValue,
                    "portraitLightingIntensity": String(job.portraitLightingIntensity ?? 1),
                    "portraitLightingApplied": String(rendered.status.applied),
                    "portraitLightingMaskSource": rendered.status.maskSource.rawValue,
                    "portraitLightingFallbackReason": rendered.status.fallbackReason?.rawValue ?? "none",
                    "portraitLightingUnavailableReason": rendered.status.unavailableReason?.rawValue ?? "none",
                    "portraitLightingStatus": rendered.status.readbackValue
                ]
            } else if wantsSoftwareAperture, let fNumber = job.softwareApertureFNumber {
                let blurred = try await renderer.applySoftwareAperture(
                    imageData: output, fNumber: fNumber, codec: codec,
                    depthData: depthData, depthIsDisparity: depthIsDisparity,
                    matteData: matteData, usesSoftwareRenderer: usesSoftwareRenderer
                )
                apertureOutput = blurred.data
                blurMaskSource = blurred.maskSource
            }
            try Task.checkCancellation()
            var derivativeMetadata = [
                "outputRole": "processed",
                "lutIdentifier": job.regionalLUT?.metadataIdentifier
                    ?? cube.descriptor.identifier,
                "lutIntensity": String(
                    job.regionalLUT?.maximumIntensity ?? intensity
                ),
                "lutScope": job.regionalLUT?.hasEffect == true
                    ? "regional"
                    : (job.backgroundOnly ? "depth_background" : "full_frame"),
                "softwareAperture": job.softwareApertureFNumber.map {
                    String(format: "f/%.1f", $0)
                } ?? "off",
                "softwareApertureMaskSource": blurMaskSource ?? "none",
                "pipeline": job.backgroundOnly
                    ? "shotguide_deferred_cinematic_background_lut"
                    : (wantsLUT ? "shotguide_deferred_lut"
                        : (job.hasPortraitEffectsConfiguration ? "shotguide_deferred_portrait"
                            : (wantsSoftwareAperture ? "shotguide_deferred_software_aperture"
                                : "shotguide_deferred_identity")))
            ]
            derivativeMetadata.merge(portraitMetadata) { _, new in new }
            var processed = Self.embedMetadata(
                apertureOutput,
                snapshot: job.metadataSnapshot,
                codec: codec,
                fields: derivativeMetadata
            )
            if pairedVideoURL != nil {
                let pairPath = "derivatives/ShotGuide-\(safeFilename(job.takeID))-processed-paired.mov"
                let pairContract = try await processPairedVideo(
                    sourceURL: pairedVideoURL!,
                    destinationPath: pairPath,
                    directory: directory,
                    cube: cube,
                    intensity: intensity,
                    backgroundOnly: job.backgroundOnly,
                    wantsLUT: wantsLUT,
                    photoData: original,
                    metadataSnapshot: job.metadataSnapshot,
                    regionalLUT: job.regionalLUT,
                    usesSoftwareRenderer: usesSoftwareRenderer
                )
                processed = try Self.preserveLivePhotoImageMetadata(
                    sourceData: original,
                    processedData: processed,
                    assetIdentifier: pairContract.assetIdentifier
                )
                job.derivativePairedVideoFiles["processed"] = pairPath
            }
            let relativePath = "derivatives/ShotGuide-\(safeFilename(job.takeID))-processed.\(Self.fileExtension(for: processed))"
            try Self.write(processed, to: directory.appendingPathComponent(relativePath))
            job.derivativeFiles["processed"] = relativePath
            job.stage = .processing
            try Self.persist(job, at: directory)
            try Task.checkCancellation()
        }
        try await saveOutputs(&job, at: directory)
    }

    private func processPairedVideo(
        sourceURL: URL,
        destinationPath: String,
        directory: URL,
        cube: CubeLUT,
        intensity: Double,
        backgroundOnly: Bool,
        wantsLUT: Bool,
        photoData: Data,
        metadataSnapshot: CaptureMetadataSnapshot?,
        regionalLUT: RegionLUTSnapshot?,
        usesSoftwareRenderer: Bool
    ) async throws -> LivePhotoPairContract {
        let contract = try await Self.livePhotoPairMetadata(
            photoData: photoData,
            videoURL: sourceURL
        )
        let outputURL: URL
        if wantsLUT {
            let processor = usesSoftwareRenderer
                ? backgroundLUTVideoProcessor
                : lutVideoProcessor
            let result = try await processor.process(
                sourceURL: sourceURL,
                item: CameraLUTItem(cube: cube),
                intensity: intensity,
                metadataSnapshot: metadataSnapshot,
                backgroundOnly: backgroundOnly,
                regionalLUT: regionalLUT
            )
            outputURL = result.derivativeURL
        } else {
            outputURL = sourceURL
        }

        let destinationURL = directory.appendingPathComponent(
            try Self.validatedRelativePath(destinationPath)
        )
        let candidateURL: URL
        if try await Self.livePhotoVideoMetadata(
            in: outputURL,
            matches: contract
        ) {
            candidateURL = outputURL
        } else {
            guard outputURL != sourceURL else {
                throw DeferredPhotoProcessingError.livePhotoPairUnavailable(
                    "paired video assetIdentifier/still-image-time"
                )
            }
            let remuxPath = "derivatives/ShotGuide-\(safeFilename(directory.lastPathComponent))-live-photo-remux.mov"
            let remuxURL = directory.appendingPathComponent(
                try Self.validatedRelativePath(remuxPath)
            )
            try await Self.remuxLivePhotoMetadata(
                from: sourceURL,
                onto: outputURL,
                destinationURL: remuxURL
            )
            guard try await Self.livePhotoVideoMetadata(
                in: remuxURL,
                matches: contract
            ) else {
                throw DeferredPhotoProcessingError.livePhotoPairUnavailable(
                    "processed paired video lost assetIdentifier/still-image-time"
                )
            }
            candidateURL = remuxURL
        }
        let pairedData = try Data(contentsOf: candidateURL, options: .mappedIfSafe)
        guard !pairedData.isEmpty else {
            throw DeferredPhotoProcessingError.livePhotoPairUnavailable(
                "processed paired video is empty"
            )
        }
        try Self.write(pairedData, to: destinationURL)
        if candidateURL != sourceURL {
            try? FileManager.default.removeItem(at: candidateURL)
        }
        return contract
    }

    private func saveOriginals(
        _ job: inout DeferredPhotoJob,
        at directory: URL
    ) async throws -> [String: String] {
        guard job.stage != .completed else {
            return job.originalPhotoLibraryIdentifiers
        }
        job.storagePolicy = .originalAndProcessed
        try Self.persist(job, at: directory)
        guard job.saveToPhotos else {
            return job.originalPhotoLibraryIdentifiers
        }
        var identifiers = job.originalPhotoLibraryIdentifiers
        let unresolved = job.originalKeys.filter { key in
            guard let identifier = identifiers[key],
                  let relativePath = job.originalFiles[key],
                  let safePath = try? Self.validatedRelativePath(relativePath) else { return true }
            return !Self.validPhotoIdentifier(
                identifier,
                filename: URL(fileURLWithPath: safePath).lastPathComponent,
                pairedFilename: Self.pairedVideoFilename(for: job)
            )
        }
        if unresolved.isEmpty {
            if job.stage == .originalsPersisted {
                job.stage = .originalsSaved
            }
            return identifiers
        }
        guard Self.photosAuthorizationIsGranted() else {
            throw DeferredPhotoProcessingError.photosAuthorizationRequired
        }
        var firstError: Error?
        var pending: [PhotoSaveItem] = []
        for key in unresolved {
            try Task.checkCancellation()
            guard let relativePath = job.originalFiles[key] else {
                firstError = DeferredPhotoProcessingError.missingOriginalData
                continue
            }
            let safePath = try Self.validatedRelativePath(relativePath)
            let data = try Data(
                contentsOf: directory.appendingPathComponent(safePath),
                options: .mappedIfSafe
            )
            guard !data.isEmpty else {
                throw DeferredPhotoProcessingError.missingOriginalData
            }
            let filename = URL(fileURLWithPath: safePath).lastPathComponent
            let pairedVideoData: Data?
            let pairedVideoFilename: String?
            if key == "original", let pairedPath = job.auxiliaryFiles["pairedVideo"] {
                let safePairedPath = try Self.validatedRelativePath(pairedPath)
                pairedVideoData = try Data(
                    contentsOf: directory.appendingPathComponent(safePairedPath),
                    options: .mappedIfSafe
                )
                guard let pairedVideoData, !pairedVideoData.isEmpty else {
                    throw DeferredPhotoProcessingError.livePhotoPairUnavailable(
                        "empty original paired video"
                    )
                }
                pairedVideoFilename = URL(fileURLWithPath: safePairedPath).lastPathComponent
            } else {
                pairedVideoData = nil
                pairedVideoFilename = nil
            }
            if let existing = Self.existingPhotoIdentifier(
                filename: filename,
                capturedAt: job.createdAt,
                pairedFilename: pairedVideoFilename
            ), Self.validPhotoIdentifier(
                existing,
                filename: filename,
                pairedFilename: pairedVideoFilename
            ) {
                identifiers[key] = existing
                continue
            }
            pending.append(PhotoSaveItem(
                key: key,
                data: data,
                filename: filename,
                capturedAt: job.createdAt,
                location: job.metadataSnapshot?.photoLibraryLocation,
                pairedVideoData: pairedVideoData,
                pairedVideoFilename: pairedVideoFilename,
                isDeferredProxy: job.nativeMetadata["resourceType"] == "photoProxy"
            ))
        }

        if !pending.isEmpty {
            let batchIdentifiers: [String: String]
            do {
                batchIdentifiers = try await Self.savePhotosBatch(pending)
            } catch {
                batchIdentifiers = [:]
            }
            identifiers.merge(batchIdentifiers) { _, new in new }
            job.originalPhotoLibraryIdentifiers = identifiers
            for item in pending where batchIdentifiers[item.key] != nil {
                job.failures.removeValue(forKey: "original:\(item.key)")
            }
            if !batchIdentifiers.isEmpty {
                try Self.persist(job, at: directory)
                try Task.checkCancellation()
            }
            for item in pending where batchIdentifiers[item.key] == nil {
                do {
                    try Task.checkCancellation()
                    let identifier = try await Self.savePhoto(item)
                    identifiers[item.key] = identifier
                    job.originalPhotoLibraryIdentifiers = identifiers
                    job.failures.removeValue(forKey: "original:\(item.key)")
                    try Self.persist(job, at: directory)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    job.failures["original:\(item.key)"] = String(describing: error)
                    firstError = firstError ?? error
                    try? Self.persist(job, at: directory)
                }
            }
        }
        job.originalPhotoLibraryIdentifiers = identifiers
        if identifiers.count == job.originalFiles.count,
           job.stage == .originalsPersisted {
            job.stage = .originalsSaved
        }
        try Self.persist(job, at: directory)
        if let firstError { throw firstError }
        return identifiers
    }

    private func savePendingOriginals(for takeID: String, at directory: URL) async -> Bool {
        guard let validatedID = try? validatedTakeID(takeID) else { return false }
        await acquireTakeLock(validatedID)
        defer { releaseTakeLock(validatedID) }
        guard var job = try? Self.loadJob(at: directory) else { return false }
        do {
            _ = try await saveOriginals(&job, at: directory)
            job.failures.removeValue(forKey: "originalSave")
            try Self.persist(job, at: directory)
            return true
        } catch is CancellationError {
            try? Self.persist(job, at: directory)
            return false
        } catch {
            job.failures["originalSave"] = String(describing: error)
            try? Self.persist(job, at: directory)
            return false
        }
    }

    private func processPendingJob(
        jobID: String,
        at directory: URL,
        includeComposition: Bool,
        retryFailures: Bool = false,
        usesSoftwareRenderer: Bool = true
    ) async -> Bool {
        guard let validatedID = try? validatedTakeID(jobID) else { return false }
        await acquireTakeLock(validatedID)
        defer { releaseTakeLock(validatedID) }
        guard var job = try? Self.loadJob(at: directory) else { return false }
        if retryFailures, job.stage != .completed {
            job.stage = .originalsPersisted
            job.failures.removeAll()
            try? Self.persist(job, at: directory)
        }
        guard job.isRunnable else { return true }
        do {
            try Task.checkCancellation()
            if job.saveToPhotos {
                _ = try await saveOriginals(&job, at: directory)
                try Task.checkCancellation()
            }
            try Self.persist(job, at: directory)
            try await process(
                job: &job,
                at: directory,
                includeComposition: includeComposition,
                usesSoftwareRenderer: usesSoftwareRenderer
            )
            try Task.checkCancellation()
            try Self.persist(job, at: directory)
        } catch is CancellationError {
            try? Self.persist(job, at: directory)
            return false
        } catch {
            if job.stage == .processing {
                job.stage = .blocked
            }
            job.failures["processing"] = String(describing: error)
            try? Self.persist(job, at: directory)
        }
        if includeComposition {
            return job.stage == .completed
        }
        return job.stage != .blocked
            && Self.priorityOutputsAreComplete(for: job, at: directory)
    }

    private func queueItem(for job: DeferredPhotoJob) -> CaptureProcessingQueueItem {
        let saved = !job.originalKeys.isEmpty && job.originalKeys.allSatisfy { job.originalPhotoLibraryIdentifiers[$0] != nil }
        let active = activeTakeIDs.contains(job.takeID)
        let reason = active ? nil : job.failures.values.sorted().first
        let savingOriginals = !saved && job.saveToPhotos && job.storagePolicy == .originalAndProcessed
        let stage = job.stage == .completed ? "Completed" : active ? (savingOriginals ? "Saving Original" : "Processing Photo")
            : job.stage == .blocked || reason != nil
                ? DeferredCaptureProcessing.failureStage(autoRetryAttempts[job.takeID, default: 0]) : "Queued"
        return CaptureProcessingQueueItem(id: "photo:" + job.takeID, kind: "Photo", capturedAt: job.createdAt,
            originalsSaved: saved, stage: stage, reason: reason,
            canRetry: !active && job.stage != .completed && (job.stage == .blocked || reason != nil), completed: job.stage == .completed,
            isProcessing: active, canStart: !active && job.stage != .completed, canDelete: !active,
            sourceCount: job.originalKeys.count,
            outputFormat: (job.photoCodec?.rawValue ?? job.outputFormat?.rawValue)?.uppercased(),
            operations: queueOperations(for: job), storagePolicy: job.storagePolicy, savesToPhotos: job.saveToPhotos)
    }

    private func queueOperations(for job: DeferredPhotoJob) -> [CaptureProcessingOperation] {
        var result: [CaptureProcessingOperation] = [.init(kind: .encodePhoto)]
        if let request = job.compositionRequest {
            let dimensions = request.outputDimensions.map { "\($0.width) × \($0.height)" }
            result.append(.init(kind: .photoComposition, value: dimensions))
        }
        if job.lutIdentifier != "identity" && (job.standardIntensity ?? 0) > 0
            || job.lutConfiguration.map(Self.requestsLUT) == true || job.regionalLUT?.hasEffect == true {
            result.append(.init(kind: .colorGrading))
        }
        if job.hasPortraitEffectsConfiguration {
            let fNumber = job.portraitEffects?.effectiveApertureFNumber
            let effect = job.portraitLightingEffect ?? .natural
            let intensity = job.portraitLightingIntensity ?? 1
            if let fNumber {
                result.append(.init(
                    kind: .aperture,
                    value: "Portrait f/\(String(format: "%.1f", fNumber))"
                ))
            }
            if effect != .natural && intensity > 0 {
                result.append(.init(
                    kind: .portraitLighting,
                    value: "\(effect.rawValue) \(Int((intensity * 100).rounded()))%"
                ))
            }
        } else if let fNumber = job.softwareApertureFNumber {
            result.append(.init(kind: .aperture, value: String(format: "f/%.1f", fNumber)))
        }
        if job.auxiliaryFiles["pairedVideo"] != nil { result.append(.init(kind: .livePhoto)) }
        return result
    }

    // QUECTL1003: queued and failed photos share the existing per-take lock and checkpoints.
    func runQueueJob(_ takeID: String, mode: CaptureProcessingQueue.RunMode) async throws -> Bool {
        let id = try validatedTakeID(takeID)
        guard !activeTakeIDs.contains(id) else { return false }
        let directory = try jobDirectory(for: id, create: false)
        let job = try Self.loadJob(at: directory)
        if job.stage == .completed { return true }
        if mode == .automaticRetry {
            guard queueItem(for: job).canRetry,
                  autoRetryAttempts[id, default: 0] < DeferredCaptureProcessing.maximumAutoRetryAttempts else { return false }
            autoRetryAttempts[id, default: 0] += 1
            try await Task.sleep(for: .seconds(2 * autoRetryAttempts[id, default: 1]))
            try Task.checkCancellation()
        }
        let software = mode == .manual ? await Self.usesSoftwareRendererForPriority() : true
        return await processPendingJob(jobID: id, at: directory, includeComposition: mode != .priorityRecovery,
                                       retryFailures: mode == .manual || mode == .automaticRetry,
                                       usesSoftwareRenderer: software)
    }

#if SHOTGUIDE_RECORDING_ACCEPTANCE
    struct LongRunPhotoReadback: Sendable {
        let identifiers: [String]
        let originals: [String]
        let derivatives: [String]
        let capturedAt: Date
        let fullContractCompleted: Bool
        let unavailableCompositionReason: String?
    }

    // SOAK301005: a hardware fallback that captured sensors at different times
    // is a failed exact-composition case, not a lost-original case. Read its
    // owned, validated originals without changing or retrying the durable job.
    func longRunPhotoReadback(takeID: String) throws -> LongRunPhotoReadback? {
        let id = try validatedTakeID(takeID)
        let directory = try jobDirectory(for: id, create: false)
        let job = try Self.loadJob(at: directory)
        guard Self.originalsAreComplete(for: job),
              Self.priorityOutputsAreComplete(for: job, at: directory) else { return nil }
        let complete = job.stage == .completed
            && Self.pendingOutputsAreComplete(for: job, at: directory, includeComposition: true)
        let unsupportedReason: String?
        if complete {
            unsupportedReason = nil
        } else if job.kind == .multiPhoto, job.stage == .blocked,
                  job.compositionRequest != nil, let take = job.multiPhotoTake,
                  Set(take.assets.map(\.role)) == Self.requiredCompositionRoles,
                  !Self.supportsExactComposition(take.plan),
                  let reason = job.failures["composition"], reason.hasPrefix("composition_blocked:") {
            unsupportedReason = reason
        } else {
            return nil
        }
        let originals = Array(job.originalPhotoLibraryIdentifiers.values).sorted()
        let derivatives = Array(job.derivativePhotoLibraryIdentifiers.values)
            + Array(job.compositionPhotoLibraryIdentifiers.values)
        return LongRunPhotoReadback(
            identifiers: Array(Set(originals + derivatives)).sorted(), originals: originals,
            derivatives: derivatives.sorted(), capturedAt: job.createdAt,
            fullContractCompleted: complete, unavailableCompositionReason: unsupportedReason
        )
    }

    // SOAK301005: retain test failure files while preventing the test's blocked
    // jobs from recreating Photos assets after the user-requested album cleanup.
    func archiveLongRunUnavailableComposition(takeID: String, expectedIdentifiers: [String]) async throws -> String {
        let id = try validatedTakeID(takeID)
        await acquireTakeLock(id)
        defer { releaseTakeLock(id) }
        let root = try jobRoot(create: false)
        let source = root.appendingPathComponent(id, isDirectory: true)
        let archive = root.appendingPathComponent(".SOAK301005-\(id)", isDirectory: true)
        let alreadyArchived = !FileManager.default.fileExists(atPath: source.path)
        let job = try Self.loadJob(at: alreadyArchived ? archive : source)
        let owned = Set(Array(job.originalPhotoLibraryIdentifiers.values)
            + Array(job.derivativePhotoLibraryIdentifiers.values)
            + Array(job.compositionPhotoLibraryIdentifiers.values))
        guard job.takeID == id, job.kind == .multiPhoto, job.stage == .blocked,
              job.compositionRequest != nil, let take = job.multiPhotoTake,
              Set(take.assets.map(\.role)) == Self.requiredCompositionRoles,
              !Self.supportsExactComposition(take.plan),
              job.failures["composition"]?.hasPrefix("composition_blocked:") == true,
              !owned.isEmpty, owned == Set(expectedIdentifiers),
              owned.count == expectedIdentifiers.count else {
            throw DeferredPhotoProcessingError.invalidJob("unowned SOAK301005 failure archive")
        }
        if !alreadyArchived { try FileManager.default.moveItem(at: source, to: archive) }
        autoRetryAttempts[id] = nil
        return archive.lastPathComponent
    }

    // SOAK301005: read back every requested original, derivative and composition
    // from this exact durable job; never infer ownership from album timestamps.
    func longRunCompletedPhotoIdentifiers(takeID: String) throws -> [String]? {
        let id = try validatedTakeID(takeID)
        let directory = try jobDirectory(for: id, create: false)
        let job = try Self.loadJob(at: directory)
        guard job.stage == .completed,
              Self.pendingOutputsAreComplete(for: job, at: directory, includeComposition: true) else { return nil }
        return Array(Set(Array(job.originalPhotoLibraryIdentifiers.values)
            + Array(job.derivativePhotoLibraryIdentifiers.values)
            + Array(job.compositionPhotoLibraryIdentifiers.values))).sorted()
    }
#endif

    func queueSnapshot() -> [CaptureProcessingQueueItem] {
        (jobDirectories() ?? []).flatMap { directory -> [CaptureProcessingQueueItem] in
            do {
                let job = try Self.loadJob(at: directory)
                return job.stage == .completed ? [] : [queueItem(for: job)]
            } catch DeferredPhotoProcessingError.unsupportedSchemaVersion(let version) {
                return [CaptureProcessingQueueItem(
                    id: "photo:" + directory.lastPathComponent,
                    kind: "Photo",
                    capturedAt: .distantPast,
                    originalsSaved: false,
                    stage: "Unsupported Version",
                    reason: DeferredPhotoProcessingError.unsupportedSchemaVersion(version).localizedDescription,
                    canRetry: false,
                    completed: false
                )]
            } catch {
                return []
            }
        }
    }

    func prepareQueueInventory() -> Bool { migrateLegacyJobsIfNeeded() }

    func autoRetryFailedJobs() async {
        for directory in jobDirectories() ?? [] {
            let takeID = directory.lastPathComponent
            while !Task.isCancelled,
                  autoRetryAttempts[takeID, default: 0] < DeferredCaptureProcessing.maximumAutoRetryAttempts,
                  let job = try? Self.loadJob(at: directory), queueItem(for: job).canRetry {
                let attempt = autoRetryAttempts[takeID, default: 0] + 1
                autoRetryAttempts[takeID] = attempt
                try? await Task.sleep(for: .seconds(2 * attempt))
                CameraDiagnostics.shared.record("processing_queue_auto_retry", fields: [
                    "kind": "photo", "job": takeID, "attempt": String(attempt)
                ])
                try? await retryQueueJob(takeID)
            }
        }
    }

    /// QRETRY2801: removes a queued photo job and its working files. Active jobs are kept.
    @discardableResult
    func deleteQueueJob(_ takeID: String) -> Bool {
        guard let id = try? validatedTakeID(takeID), !activeTakeIDs.contains(id),
              let directory = try? jobDirectory(for: id, create: false) else { return false }
        let saved = (try? Self.loadJob(at: directory)).map { job in
            !job.originalKeys.isEmpty && job.originalKeys.allSatisfy { job.originalPhotoLibraryIdentifiers[$0] != nil }
        } ?? false
        do {
            try FileManager.default.removeItem(at: directory)
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "processing_queue_delete_failed")
            return false
        }
        autoRetryAttempts[id] = nil
        CameraDiagnostics.shared.record("processing_queue_job_deleted", fields: [
            "kind": "photo", "job": id, "originals_saved": String(saved)
        ])
        return true
    }

    func retryQueueJob(_ takeID: String) async throws {
        let id = try validatedTakeID(takeID)
        guard !activeTakeIDs.contains(id) else { return }
        let directory = try jobDirectory(for: id, create: false)
        var job = try Self.loadJob(at: directory)
        guard job.stage != .completed, job.stage == .blocked || !job.failures.isEmpty else { return }
        job.stage = .originalsPersisted
        job.failures.removeAll()
        try Self.persist(job, at: directory)
        _ = try await processPriority(takeID: id)
        await CaptureIdleScheduler.schedule()
    }

    private func acquireTakeLock(_ takeID: String) async {
        if activeTakeIDs.insert(takeID).inserted { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waitingTakeIDs[takeID, default: []].append(continuation)
        }
    }

    private func releaseTakeLock(_ takeID: String) {
        guard var waiters = waitingTakeIDs[takeID], !waiters.isEmpty else {
            activeTakeIDs.remove(takeID)
            return
        }
        let next = waiters.removeFirst()
        if waiters.isEmpty {
            waitingTakeIDs.removeValue(forKey: takeID)
        } else {
            waitingTakeIDs[takeID] = waiters
        }
        next.resume()
    }

    private func saveOutputs(
        _ job: inout DeferredPhotoJob,
        at directory: URL
    ) async throws {
        guard job.saveToPhotos else {
            job.stage = Self.localArtifactsAreComplete(for: job, at: directory)
                ? .completed
                : .outputsPersisted
            try Self.persist(job, at: directory)
            return
        }
        guard Self.photosAuthorizationIsGranted() else {
            job.stage = .outputsPersisted
            try Self.persist(job, at: directory)
            return
        }
        var firstError: Error?
        let expectedDerivativeKeys = Set(job.expectedDerivativeKeys)
        let expectedCompositionKeys = Set(job.expectedCompositionKeys)
        let items = job.derivativeFiles.filter { expectedDerivativeKeys.contains($0.key) }.map { key, relativePath in
            PhotoLibraryItem(
                key: "derivative:\(key)",
                relativePath: relativePath,
                identifier: job.derivativePhotoLibraryIdentifiers[key],
                pairedVideoRelativePath: job.derivativePairedVideoFiles[key]
            )
        } + job.compositionFiles.filter { expectedCompositionKeys.contains($0.key) }.map { key, relativePath in
            PhotoLibraryItem(
                key: "composition:\(key)",
                relativePath: relativePath,
                identifier: job.compositionPhotoLibraryIdentifiers[key],
                pairedVideoRelativePath: nil
            )
        }
        for item in items.sorted(by: { $0.key < $1.key }) {
            try Task.checkCancellation()
            do {
                let safePath = try Self.validatedRelativePath(item.relativePath)
                let filename = URL(fileURLWithPath: safePath).lastPathComponent
                let pairedPath = try item.pairedVideoRelativePath.map(Self.validatedRelativePath)
                let pairedFilename = pairedPath.map { URL(fileURLWithPath: $0).lastPathComponent }
                if let identifier = item.identifier,
                   Self.validPhotoIdentifier(
                       identifier,
                       filenames: [filename] + Self.legacyOutputFilenames(for: item, job: job),
                       pairedFilename: pairedFilename
                   ) {
                    continue
                }
                let data = try Data(
                    contentsOf: directory.appendingPathComponent(safePath),
                    options: .mappedIfSafe
                )
                guard !data.isEmpty else {
                    throw DeferredPhotoProcessingError.photoLibraryReadbackFailed(
                        "empty output: \(item.key)"
                    )
                }
                let pairedVideoData: Data?
                if let pairedPath {
                    let data = try Data(
                        contentsOf: directory.appendingPathComponent(pairedPath),
                        options: .mappedIfSafe
                    )
                    guard !data.isEmpty else {
                        throw DeferredPhotoProcessingError.livePhotoPairUnavailable(
                            "empty paired output: \(item.key)"
                        )
                    }
                    pairedVideoData = data
                } else {
                    pairedVideoData = nil
                }
                let identifier = try await Self.savePhoto(
                    data: data,
                    filename: filename,
                    capturedAt: job.createdAt,
                    location: job.metadataSnapshot?.photoLibraryLocation,
                    pairedVideoData: pairedVideoData,
                    pairedVideoFilename: pairedFilename
                )
                if item.key.hasPrefix("derivative:") {
                    job.derivativePhotoLibraryIdentifiers[item.key.dropFirst("derivative:".count).description] = identifier
                } else {
                    job.compositionPhotoLibraryIdentifiers[item.key.dropFirst("composition:".count).description] = identifier
                }
                job.failures.removeValue(forKey: "output:\(item.key)")
                try Self.persist(job, at: directory)
                try Task.checkCancellation()
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                job.failures["output:\(item.key)"] = String(describing: error)
                firstError = firstError ?? error
                try? Self.persist(job, at: directory)
            }
        }
        let localArtifactsComplete = Self.localArtifactsAreComplete(
            for: job,
            at: directory
        )
        let outputsComplete = Self.photoLibraryOutputsAreComplete(for: job)
        let originalsComplete = Self.originalsAreComplete(for: job)
        if localArtifactsComplete && outputsComplete && originalsComplete {
            job.stage = .completed
        } else {
            job.stage = .outputsPersisted
        }
        try Self.persist(job, at: directory)
        if let firstError { throw firstError }
    }

    private static func localArtifactsAreComplete(
        for job: DeferredPhotoJob,
        at directory: URL
    ) -> Bool {
        let derivativesComplete = derivativeArtifactsAreComplete(for: job, at: directory)
        let compositionsComplete = job.expectedCompositionKeys.allSatisfy { key in
            guard let path = job.compositionFiles[key] else { return false }
            return fileExists(path, in: directory)
        }
        return derivativesComplete && compositionsComplete
    }

    private static func derivativeArtifactsAreComplete(
        for job: DeferredPhotoJob,
        at directory: URL
    ) -> Bool {
        job.expectedDerivativeKeys.allSatisfy { key in
            guard let path = job.derivativeFiles[key],
                  fileExists(path, in: directory) else { return false }
            guard let pairedPath = job.derivativePairedVideoFiles[key] else { return true }
            return fileExists(pairedPath, in: directory)
        }
    }

    private static func priorityOutputsAreComplete(
        for job: DeferredPhotoJob,
        at directory: URL
    ) -> Bool {
        guard derivativeArtifactsAreComplete(for: job, at: directory) else {
            return false
        }
        guard job.saveToPhotos else { return true }
        return job.expectedDerivativeKeys.allSatisfy { key in
            guard let identifier = job.derivativePhotoLibraryIdentifiers[key],
                  let path = job.derivativeFiles[key],
                  let safePath = try? validatedRelativePath(path) else { return false }
            let pairedFilename = job.derivativePairedVideoFiles[key].flatMap {
                try? validatedRelativePath($0)
            }.map { URL(fileURLWithPath: $0).lastPathComponent }
            return validPhotoIdentifier(
                identifier,
                filename: URL(fileURLWithPath: safePath).lastPathComponent,
                pairedFilename: pairedFilename
            )
        }
    }

    private static func pendingOutputsAreComplete(
        for job: DeferredPhotoJob,
        at directory: URL,
        includeComposition: Bool
    ) -> Bool {
        guard priorityOutputsAreComplete(for: job, at: directory) else { return false }
        guard includeComposition else { return true }
        return localArtifactsAreComplete(for: job, at: directory)
            && photoLibraryOutputsAreComplete(for: job)
            && originalsAreComplete(for: job)
    }

    private static func photoLibraryOutputsAreComplete(
        for job: DeferredPhotoJob
    ) -> Bool {
        let derivativesComplete = job.expectedDerivativeKeys.allSatisfy { key in
            guard let identifier = job.derivativePhotoLibraryIdentifiers[key],
                  let path = job.derivativeFiles[key],
                  let safePath = try? validatedRelativePath(path) else { return false }
            let pairedFilename = job.derivativePairedVideoFiles[key].flatMap {
                try? validatedRelativePath($0)
            }.map { URL(fileURLWithPath: $0).lastPathComponent }
            return validPhotoIdentifier(
                identifier,
                filename: URL(fileURLWithPath: safePath).lastPathComponent,
                pairedFilename: pairedFilename
            )
        }
        let compositionsComplete = job.expectedCompositionKeys.allSatisfy { key in
            guard let identifier = job.compositionPhotoLibraryIdentifiers[key],
                  let path = job.compositionFiles[key],
                  let safePath = try? validatedRelativePath(path) else { return false }
            let item = PhotoLibraryItem(
                key: "composition:\(key)",
                relativePath: path,
                identifier: identifier,
                pairedVideoRelativePath: nil
            )
            return validPhotoIdentifier(
                identifier,
                filenames: [URL(fileURLWithPath: safePath).lastPathComponent]
                    + legacyOutputFilenames(for: item, job: job)
            )
        }
        return derivativesComplete && compositionsComplete
    }

    private static func originalsAreComplete(for job: DeferredPhotoJob) -> Bool {
        guard job.storagePolicy == .originalAndProcessed else { return true }
        guard job.saveToPhotos else { return true }
        return job.originalKeys.allSatisfy { key in
            guard let identifier = job.originalPhotoLibraryIdentifiers[key],
                  let path = job.originalFiles[key],
                  let safePath = try? validatedRelativePath(path) else { return false }
            let pairedFilename = key == "original" ? pairedVideoFilename(for: job) : nil
            return validPhotoIdentifier(
                identifier,
                filename: URL(fileURLWithPath: safePath).lastPathComponent,
                pairedFilename: pairedFilename
            )
        }
    }

    private static func finalPhotoLibraryIdentifiers(
        for job: DeferredPhotoJob
    ) -> [String] {
        let derivativeIdentifiers = job.expectedDerivativeKeys.compactMap {
            job.derivativePhotoLibraryIdentifiers[$0]
        }
        if !derivativeIdentifiers.isEmpty || job.storagePolicy == .processedOnly {
            return derivativeIdentifiers
        }
        return job.originalKeys.compactMap { job.originalPhotoLibraryIdentifiers[$0] }
    }

    private func loadLUT(for job: DeferredPhotoJob, at directory: URL) throws -> CubeLUT {
        guard let identifier = job.lutConfiguration?.identifier,
              let relativePath = job.lutFile else {
            throw DeferredPhotoProcessingError.missingLUT(
                job.missingLUTIdentifier ?? "unknown"
            )
        }
        let cube = try Self.loadLUT(at: relativePath, directory: directory)
        guard cube.descriptor.identifier == identifier else {
            throw DeferredPhotoProcessingError.missingLUT(identifier)
        }
        return cube
    }

    @discardableResult
    private func migrateLegacyJobsIfNeeded() -> Bool {
        guard let legacyRoot = try? legacyPendingRoot() else { return false }
        guard FileManager.default.fileExists(atPath: legacyRoot.path) else { return true }
        guard let directories = try? FileManager.default.contentsOfDirectory(
                  at: legacyRoot,
                  includingPropertiesForKeys: [.isDirectoryKey],
                  options: [.skipsHiddenFiles]
              ) else { return false }
        var succeeded = true
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for legacyDirectory in directories {
            guard (try? legacyDirectory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
                continue
            }
            let journalURL = legacyDirectory.appendingPathComponent("staging.json")
            guard FileManager.default.fileExists(atPath: journalURL.path) else { continue }
            guard let data = try? Data(contentsOf: journalURL),
                  let legacy = try? decoder.decode(StoredMultiPhotoStagingManifest.self, from: data),
                  let takeID = try? validatedTakeID(legacy.take.takeID) else {
                succeeded = false
                continue
            }
            guard let destination = try? jobDirectory(for: takeID, create: true) else {
                succeeded = false
                continue
            }
            if FileManager.default.fileExists(atPath: destination.appendingPathComponent("manifest.json").path) {
                moveLegacyDirectoryAside(legacyDirectory, takeID: takeID)
                continue
            }
            do {
                var originalFiles: [String: String] = [:]
                for asset in legacy.take.assets {
                    guard let legacyFilename = legacy.assetFiles[asset.id],
                          let safeLegacyFilename = try? Self.validatedRelativePath(legacyFilename),
                          URL(fileURLWithPath: safeLegacyFilename).lastPathComponent == safeLegacyFilename else {
                        throw DeferredPhotoProcessingError.invalidJob("legacy filename")
                    }
                    let data = try Data(
                        contentsOf: legacyDirectory.appendingPathComponent(safeLegacyFilename),
                        options: .mappedIfSafe
                    )
                    let relativePath = "originals/\(Self.multiPhotoResourceFilename(assetID: asset.id, data: data))"
                    try Self.write(data, to: destination.appendingPathComponent(relativePath))
                    originalFiles[asset.id] = relativePath
                }
                let requestedLUT = Self.requestsLUT(legacy.lutConfiguration)
                    ? legacy.lutConfiguration.identifier
                    : nil
                let migratedLUTFile = try Self.persistLegacyLUTSnapshot(
                    requestedIdentifier: requestedLUT,
                    from: legacyDirectory,
                    to: destination
                )
                var originalPhotoLibraryIdentifiers: [String: String] = [:]
                var derivativePhotoLibraryIdentifiers: [String: String] = [:]
                var compositionPhotoLibraryIdentifiers: [String: String] = [:]
                for asset in legacy.take.assets {
                    if let identifier = legacy.photoLibraryIdentifiers[asset.id] {
                        originalPhotoLibraryIdentifiers[asset.id] = identifier
                    }
                    let derivativeID = "\(asset.id)-lut"
                    if let identifier = legacy.photoLibraryIdentifiers[derivativeID] {
                        derivativePhotoLibraryIdentifiers[asset.id] = identifier
                    }
                }
                for fov in MultiPhotoCompositionFOV.allCases {
                    let compositionKey = fov.rawValue
                    for legacyKey in Self.legacyCompositionIdentifierKeys(
                        takeID: takeID,
                        fov: fov
                    ) {
                        if let identifier = legacy.photoLibraryIdentifiers[legacyKey] {
                            compositionPhotoLibraryIdentifiers[compositionKey] = identifier
                            break
                        }
                    }
                }
                var migratedFailures: [String: String] = [:]
                for (key, message) in legacy.photoLibraryFailures {
                    if let asset = legacy.take.assets.first(where: { $0.id == key }) {
                        migratedFailures["original:\(asset.id)"] = message
                    } else if let asset = legacy.take.assets.first(where: {
                        "\($0.id)-lut" == key
                    }) {
                        migratedFailures["output:derivative:\(asset.id)"] = message
                    } else if let fov = MultiPhotoCompositionFOV.allCases.first(where: {
                        Self.legacyCompositionIdentifierKeys(takeID: takeID, fov: $0).contains(key)
                    }) {
                        migratedFailures["output:composition:\(fov.rawValue)"] = message
                    }
                }
                var job = DeferredPhotoJob(
                    kind: .multiPhoto,
                    takeID: takeID,
                    multiPhotoTake: legacy.take,
                    phaseTimings: legacy.phaseTimings,
                    lutConfiguration: legacy.lutConfiguration,
                    outputFormat: legacy.outputFormat,
                    compositionRequest: legacy.compositionRequest,
                    lutIdentifier: legacy.lutConfiguration.identifier,
                    metadataSnapshot: legacy.metadataSnapshot,
                    originalFiles: originalFiles,
                    lutFile: migratedLUTFile,
                    saveToPhotos: legacy.saveToPhotos,
                    createdAt: legacy.capturedAt,
                    storagePolicy: legacy.outputStoragePolicy,
                    legacyOutputStoragePolicy: legacy.outputStoragePolicy.rawValue,
                    originalPhotoLibraryIdentifiers: originalPhotoLibraryIdentifiers,
                    derivativePhotoLibraryIdentifiers: derivativePhotoLibraryIdentifiers,
                    compositionPhotoLibraryIdentifiers: compositionPhotoLibraryIdentifiers,
                    failures: migratedFailures,
                    missingLUTIdentifier: migratedLUTFile == nil ? requestedLUT : nil
                )
                job.stage = .originalsPersisted
                try Self.persist(job, at: destination)
                moveLegacyDirectoryAside(legacyDirectory, takeID: takeID)
            } catch {
                succeeded = false
                CameraDiagnostics.shared.record(error: error, event: "processing_queue_migration_failed")
                if !FileManager.default.fileExists(
                    atPath: destination.appendingPathComponent("manifest.json").path
                ) {
                    try? FileManager.default.removeItem(at: destination)
                }
                continue
            }
        }
        return succeeded
    }

    private static func persistLegacyLUTSnapshot(
        requestedIdentifier: String?,
        from legacyDirectory: URL,
        to destination: URL
    ) throws -> String? {
        guard let requestedIdentifier else { return nil }
        let snapshotURL = legacyDirectory.appendingPathComponent("lut-snapshot.json")
        guard FileManager.default.fileExists(atPath: snapshotURL.path) else { return nil }
        let snapshotData = try Data(contentsOf: snapshotURL, options: .mappedIfSafe)
        let cube = try JSONDecoder().decode(CubeLUT.self, from: snapshotData)
        guard cube.descriptor.identifier == requestedIdentifier else {
            throw DeferredPhotoProcessingError.missingLUT(requestedIdentifier)
        }
        return try persistLUT(cube, in: destination)
    }

    private func moveLegacyDirectoryAside(_ directory: URL, takeID: String) {
        let destination = directory.deletingLastPathComponent()
            .appendingPathComponent(".migrated-\(safeFilename(takeID))", isDirectory: true)
        guard !FileManager.default.fileExists(atPath: destination.path) else { return }
        try? FileManager.default.moveItem(at: directory, to: destination)
    }

    private static func legacyCompositionIdentifierKeys(
        takeID: String,
        fov: MultiPhotoCompositionFOV
    ) -> [String] {
        var keys = ["composition-\(fov.rawValue)"]
        switch fov {
        case .telephoto:
            keys.append("rear3-telephoto-panorama-expansion-\(safeStaticFilename(takeID))")
        case .ultraWide:
            keys.append("rear3-ultrawide-detail-\(safeStaticFilename(takeID))")
        case .wide:
            break
        }
        return keys
    }

    private func jobDirectories() -> [URL]? {
        guard let root = try? jobRoot(create: false),
              let directories = try? FileManager.default.contentsOfDirectory(
                  at: root,
                  includingPropertiesForKeys: [.isDirectoryKey],
                  options: [.skipsHiddenFiles]
              ) else { return nil }
        return directories.filter {
            (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func jobDirectory(for takeID: String, create: Bool) throws -> URL {
        let root = try jobRoot(create: create)
        let directory = root.appendingPathComponent(try validatedTakeID(takeID), isDirectory: true)
        if create {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Self.protect(directory)
        }
        guard create || FileManager.default.fileExists(atPath: directory.path) else {
            throw DeferredPhotoProcessingError.missingJob(takeID)
        }
        return directory
    }

    private func jobRoot(create: Bool) throws -> URL {
        let applicationSupport = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: create
        )
        let root = applicationSupport
            .appendingPathComponent("ShotGuide", isDirectory: true)
            .appendingPathComponent("DeferredPhotos", isDirectory: true)
        if create {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try Self.protect(root)
        }
        return root
    }

    private func legacyPendingRoot() throws -> URL {
        let applicationSupport = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: false
        )
        return applicationSupport
            .appendingPathComponent("ShotGuide", isDirectory: true)
            .appendingPathComponent("MultiPhoto", isDirectory: true)
            .appendingPathComponent("Pending", isDirectory: true)
    }

    private func validatedTakeID(_ takeID: String) throws -> String {
        guard !takeID.isEmpty,
              takeID.unicodeScalars.allSatisfy(Self.isSafeFilenameScalar) else {
            throw DeferredPhotoProcessingError.invalidTakeID
        }
        return takeID
    }

    private func safeFilename(_ value: String) -> String {
        value.unicodeScalars.map { Self.isSafeFilenameScalar($0) ? String($0) : "_" }.joined()
    }

    private static func isSafeFilenameScalar(_ scalar: Unicode.Scalar) -> Bool {
        scalar.isASCII && (
            CharacterSet.alphanumerics.contains(scalar)
                || scalar == "-"
                || scalar == "_"
                || scalar == "."
        )
    }

    private static func validatedRelativePath(_ path: String) throws -> String {
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.isEmpty,
              !path.hasPrefix("/"),
              !path.hasPrefix("~"),
              !path.contains("\\"),
              !components.isEmpty,
              components.allSatisfy({ component in
                  !component.isEmpty && component != "." && component != ".."
              }) else {
            throw DeferredPhotoProcessingError.invalidJob("path")
        }
        return path
    }

    private static func persist(_ job: DeferredPhotoJob, at directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(job)
        try write(data, to: directory.appendingPathComponent("manifest.json"))
        try protect(directory)
    }

    private static func loadJob(at directory: URL) throws -> DeferredPhotoJob {
        let url = directory.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: url) else {
            throw DeferredPhotoProcessingError.invalidJob(directory.lastPathComponent)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(DeferredPhotoJob.self, from: data)
    }

    private static func persistLUT(_ cube: CubeLUT, in directory: URL) throws -> String {
        let relativePath = "lut/\(safeStaticFilename(cube.descriptor.identifier)).cube.json"
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try write(
            encoder.encode(cube),
            to: directory.appendingPathComponent(relativePath)
        )
        return relativePath
    }

    private static func loadLUT(at relativePath: String, directory: URL) throws -> CubeLUT {
        let safePath = try validatedRelativePath(relativePath)
        let data = try Data(contentsOf: directory.appendingPathComponent(safePath), options: .mappedIfSafe)
        return try JSONDecoder().decode(CubeLUT.self, from: data)
    }

    private static func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        try protect(url.deletingLastPathComponent())
        try protect(url)
    }

    private static func protect(_ url: URL) throws {
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
    }

    private static func loadFiles(_ files: [String: String], from directory: URL) throws -> [String: Data] {
        var result: [String: Data] = [:]
        for (key, relativePath) in files {
            let safePath = try validatedRelativePath(relativePath)
            let data = try Data(
                contentsOf: directory.appendingPathComponent(safePath),
                options: .mappedIfSafe
            )
            guard !data.isEmpty else {
                throw DeferredPhotoProcessingError.missingOriginalData
            }
            result[key] = data
        }
        return result
    }

    private static func optionalData(at relativePath: String, in directory: URL) -> Data? {
        guard let safePath = try? validatedRelativePath(relativePath) else { return nil }
        guard let data = try? Data(
            contentsOf: directory.appendingPathComponent(safePath),
            options: .mappedIfSafe
        ), !data.isEmpty else { return nil }
        return data
    }

    private static func fileExists(_ relativePath: String, in directory: URL) -> Bool {
        guard let safePath = try? validatedRelativePath(relativePath) else { return false }
        let url = directory.appendingPathComponent(safePath)
        guard FileManager.default.fileExists(atPath: url.path),
              let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize else { return false }
        return size > 0
    }

    private static let requiredCompositionRoles: Set<MultiCameraRole> = [
        .backUltraWide,
        .backWide,
        .backTelephoto
    ]

    private static func supportsExactComposition(_ plan: MultiPhotoCapturePlan) -> Bool {
        guard plan.kind == .simultaneous, plan.isExactSimultaneous else { return false }
        switch plan.strategy {
        case nil, .fourSimultaneous, .threeSimultaneous:
            return true
        case .threePlusOne, .twoPlusTwo, .twoPlusOnePlusOne, .twoPlusOne, .sequential, .unavailable:
            return false
        }
    }

    private static func compositionBlockReason(for plan: MultiPhotoCapturePlan) -> String {
        let strategy = plan.strategy?.rawValue ?? "unspecified"
        let reason = plan.reason ?? "not_exact_simultaneous"
        return "composition_blocked: strategy=\(strategy), reason=\(reason)"
    }

    private static func compositionDataByAssetID(
        take: MultiPhotoTake,
        originalData: [String: Data],
        derivativeFiles: [String: String],
        directory: URL,
        requiresDerivatives: Bool
    ) throws -> [String: Data] {
        guard Set(take.assets.map(\.role)) == requiredCompositionRoles else {
            throw DeferredPhotoProcessingError.invalidJob("composition requires rear three roles")
        }
        guard requiresDerivatives else { return originalData }
        var result: [String: Data] = [:]
        for asset in take.assets {
            guard let relativePath = derivativeFiles[asset.id] else {
                throw DeferredPhotoProcessingError.missingLUT("derivative:\(asset.id)")
            }
            let safePath = try validatedRelativePath(relativePath)
            result[asset.id] = try Data(
                contentsOf: directory.appendingPathComponent(safePath),
                options: .mappedIfSafe
            )
        }
        return result
    }

    private static func fileURL(for key: String, files: [String: String], directory: URL) throws -> URL {
        guard let path = files[key] else { throw DeferredPhotoProcessingError.missingOriginalData }
        return directory.appendingPathComponent(try validatedRelativePath(path))
    }

    private static func embedMetadata(
        _ data: Data,
        snapshot: CaptureMetadataSnapshot?,
        codec: PhotoCodec,
        fields: [String: String]
    ) -> Data {
        guard let snapshot else { return data }
        let updated = snapshot.addingMediaFields(fields)
        return updated.embeddingImageMetadata(
            in: data,
            codec: captureCodec(for: codec)
        ) ?? data
    }

    private static func livePhotoPairMetadata(
        photoData: Data,
        videoURL: URL
    ) async throws -> LivePhotoPairContract {
        guard let assetIdentifier = imageAssetIdentifier(from: photoData) else {
            throw DeferredPhotoProcessingError.livePhotoPairUnavailable(
                "still image assetIdentifier"
            )
        }
        let asset = AVURLAsset(url: videoURL)
        guard let videoIdentifier = try? await livePhotoAssetIdentifier(in: asset),
              videoIdentifier == assetIdentifier else {
            throw DeferredPhotoProcessingError.livePhotoPairUnavailable(
                "assetIdentifier mismatch"
            )
        }
        let stillImageTime = try await livePhotoStillImageTime(in: asset)
        return LivePhotoPairContract(
            assetIdentifier: assetIdentifier,
            stillImageTime: stillImageTime
        )
    }

    private static func livePhotoVideoMetadata(
        in url: URL,
        matches contract: LivePhotoPairContract
    ) async throws -> Bool {
        let asset = AVURLAsset(url: url)
        guard let identifier = try? await livePhotoAssetIdentifier(in: asset),
              identifier == contract.assetIdentifier,
              let stillImageTime = try? await livePhotoStillImageTime(in: asset) else {
            return false
        }
        return abs(stillImageTime.seconds - contract.stillImageTime.seconds) <= 0.001
            && stillImageTime.value == contract.stillImageTime.value
    }

    private static func livePhotoAssetIdentifier(in asset: AVAsset) async throws -> String? {
        let metadata = try await asset.load(.metadata)
        guard let item = metadata.first(where: {
            metadataIdentifierMatches($0, containing: "content.identifier")
        }) else { return nil }
        return await metadataStringValue(item)
    }

    private static func livePhotoStillImageTime(
        in asset: AVAsset
    ) async throws -> LivePhotoStillImageTime {
        let metadataTracks = try await asset.loadTracks(withMediaType: .metadata)
        for track in metadataTracks {
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            let adaptor = AVAssetReaderOutputMetadataAdaptor(
                assetReaderTrackOutput: output
            )
            let reader = try AVAssetReader(asset: asset)
            guard reader.canAdd(output) else { continue }
            reader.add(output)
            guard reader.startReading() else { continue }
            while let group = adaptor.nextTimedMetadataGroup() {
                for item in group.items where metadataIdentifierMatches(
                    item,
                    containing: "still-image-time"
                ) {
                    let seconds = CMTimeGetSeconds(group.timeRange.start)
                    guard seconds.isFinite else { continue }
                    return LivePhotoStillImageTime(
                        seconds: seconds,
                        value: await metadataStringValue(item) ?? ""
                    )
                }
            }
        }
        throw DeferredPhotoProcessingError.livePhotoPairUnavailable(
            "still-image-time metadata"
        )
    }

    private static func metadataIdentifierMatches(
        _ item: AVMetadataItem,
        containing value: String
    ) -> Bool {
        item.identifier?.rawValue.localizedCaseInsensitiveContains(value) == true
    }

    private static func metadataStringValue(_ item: AVMetadataItem) async -> String? {
        if let value = try? await item.load(.stringValue), !value.isEmpty {
            return value
        }
        if let value = try? await item.load(.numberValue) {
            return value.stringValue
        }
        if let value = try? await item.load(.dataValue),
           let string = String(data: value, encoding: .utf8) {
            return string
        }
        return nil
    }

    private static func imageAssetIdentifier(from data: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil),
              let makerApple = (properties as NSDictionary)[kCGImagePropertyMakerAppleDictionary]
                as? NSDictionary else {
            return nil
        }
        for (key, value) in makerApple {
            guard String(describing: key) == "17" else { continue }
            if let value = value as? String, !value.isEmpty { return value }
            if let value = value as? NSData,
               let string = String(data: value as Data, encoding: .utf8),
               !string.isEmpty {
                return string
            }
        }
        return nil
    }

    private static func preserveLivePhotoImageMetadata(
        sourceData: Data,
        processedData: Data,
        assetIdentifier: String
    ) throws -> Data {
        guard let source = CGImageSourceCreateWithData(sourceData as CFData, nil),
              let processedSource = CGImageSourceCreateWithData(processedData as CFData, nil),
              let type = CGImageSourceGetType(processedSource) else {
            throw DeferredPhotoProcessingError.livePhotoPairUnavailable(
                "still image metadata source"
            )
        }
        guard imageAssetIdentifier(from: sourceData) == assetIdentifier else {
            throw DeferredPhotoProcessingError.livePhotoPairUnavailable(
                "still image assetIdentifier changed"
            )
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            type,
            1,
            nil
        ) else {
            throw DeferredPhotoProcessingError.livePhotoPairUnavailable(
                "still image metadata encoder"
            )
        }
        var properties = CGImageSourceCopyPropertiesAtIndex(processedSource, 0, nil)
            as? [CFString: Any] ?? [:]
        if let sourceProperties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
            as? [CFString: Any],
           let makerApple = sourceProperties[kCGImagePropertyMakerAppleDictionary] {
            properties[kCGImagePropertyMakerAppleDictionary] = makerApple
        }
        properties[kCGImagePropertyOrientation] = 1
        CGImageDestinationAddImageFromSource(
            destination,
            processedSource,
            0,
            properties as CFDictionary
        )
        guard CGImageDestinationFinalize(destination) else {
            throw DeferredPhotoProcessingError.livePhotoPairUnavailable(
                "still image metadata finalization"
            )
        }
        let result = output as Data
        guard imageAssetIdentifier(from: result) == assetIdentifier else {
            throw DeferredPhotoProcessingError.livePhotoPairUnavailable(
                "still image assetIdentifier preservation"
            )
        }
        return result
    }

    private static func remuxLivePhotoMetadata(
        from sourceURL: URL,
        onto processedURL: URL,
        destinationURL: URL
    ) async throws {
        let source = AVURLAsset(url: sourceURL)
        let processed = AVURLAsset(url: processedURL)
        let processedDuration = try await processed.load(.duration)
        let sourceDuration = try await source.load(.duration)
        guard processedDuration.isNumeric, sourceDuration.isNumeric,
              processedDuration.seconds > 0, sourceDuration.seconds > 0 else {
            throw DeferredPhotoProcessingError.livePhotoPairUnavailable(
                "Live Photo duration"
            )
        }
        let composition = AVMutableComposition()
        for mediaType in [AVMediaType.video, .audio] {
            guard let sourceTrack = try await processed.loadTracks(withMediaType: mediaType).first,
                  let targetTrack = composition.addMutableTrack(
                      withMediaType: mediaType,
                      preferredTrackID: kCMPersistentTrackID_Invalid
                  ) else { continue }
            try targetTrack.insertTimeRange(
                CMTimeRange(start: .zero, duration: processedDuration),
                of: sourceTrack,
                at: .zero
            )
            if mediaType == .video {
                targetTrack.preferredTransform = try await sourceTrack.load(.preferredTransform)
            }
        }
        let metadataDuration = min(sourceDuration.seconds, processedDuration.seconds)
        let metadataRange = CMTimeRange(
            start: .zero,
            duration: CMTime(seconds: metadataDuration, preferredTimescale: 600)
        )
        for sourceTrack in try await source.loadTracks(withMediaType: .metadata) {
            guard let targetTrack = composition.addMutableTrack(
                withMediaType: .metadata,
                preferredTrackID: kCMPersistentTrackID_Invalid
            ) else { continue }
            try targetTrack.insertTimeRange(metadataRange, of: sourceTrack, at: .zero)
        }
        try? FileManager.default.removeItem(at: destinationURL)
        guard let exporter = AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetPassthrough
        ) else {
            throw DeferredPhotoProcessingError.livePhotoPairUnavailable(
                "Live Photo remux exporter"
            )
        }
        exporter.metadata = try await source.load(.metadata)
        let cancellation = DeferredPhotoExportCancellation(exporter)
        do {
            try Task.checkCancellation()
            try await withTaskCancellationHandler {
                try await exporter.export(to: destinationURL, as: .mov)
            } onCancel: {
                cancellation.cancel()
            }
            try Task.checkCancellation()
        } catch {
            exporter.cancelExport()
            try? FileManager.default.removeItem(at: destinationURL)
            if Task.isCancelled {
                throw CancellationError()
            }
            throw error
        }
    }

    private static func photosAuthorizationIsGranted() -> Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        return status == .authorized || status == .limited
    }

    private static func pairedVideoFilename(for job: DeferredPhotoJob) -> String? {
        guard let path = job.auxiliaryFiles["pairedVideo"],
              let safePath = try? validatedRelativePath(path) else { return nil }
        return URL(fileURLWithPath: safePath).lastPathComponent
    }

    private static func savePhoto(_ item: PhotoSaveItem) async throws -> String {
        if let existing = existingPhotoIdentifier(
            filename: item.filename,
            capturedAt: item.capturedAt,
            pairedFilename: item.pairedVideoFilename
        ), validPhotoIdentifier(
            existing,
            filename: item.filename,
            pairedFilename: item.pairedVideoFilename
        ) {
            return existing
        }
        let identifiers = try await savePhotosBatch([item])
        guard let identifier = identifiers[item.key] else {
            throw DeferredPhotoProcessingError.photoLibraryReadbackFailed(item.filename)
        }
        return identifier
    }

    private static func savePhotosBatch(_ items: [PhotoSaveItem]) async throws -> [String: String] {
        guard !items.isEmpty else { return [:] }
        var placeholders: [String: String] = [:]
        try await PHPhotoLibrary.shared().performChanges {
            for item in items {
                let request = PHAssetCreationRequest.forAsset()
                request.creationDate = item.capturedAt
                request.location = item.location
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = item.filename
                request.addResource(with: item.isDeferredProxy ? .photoProxy : .photo, data: item.data, options: options)
                if let pairedVideoData = item.pairedVideoData,
                   let pairedVideoFilename = item.pairedVideoFilename {
                    let pairedOptions = PHAssetResourceCreationOptions()
                    pairedOptions.originalFilename = pairedVideoFilename
                    request.addResource(
                        with: .pairedVideo,
                        data: pairedVideoData,
                        options: pairedOptions
                    )
                }
                if let identifier = request.placeholderForCreatedAsset?.localIdentifier {
                    placeholders[item.key] = identifier
                }
            }
        }
        var identifiers: [String: String] = [:]
        for item in items {
            guard let identifier = placeholders[item.key],
                  validPhotoIdentifier(
                    identifier,
                    filename: item.filename,
                    pairedFilename: item.pairedVideoFilename
                  ) else { continue }
            identifiers[item.key] = identifier
        }
        CameraPerformanceProbe.shared.saved(Array(identifiers.values))
        return identifiers
    }

    private static func savePhoto(
        data: Data,
        filename: String,
        capturedAt: Date,
        location: CLLocation?,
        pairedVideoData: Data? = nil,
        pairedVideoFilename: String? = nil
    ) async throws -> String {
        return try await savePhoto(PhotoSaveItem(
            key: "photo",
            data: data,
            filename: filename,
            capturedAt: capturedAt,
            location: location,
            pairedVideoData: pairedVideoData,
            pairedVideoFilename: pairedVideoFilename
        ))
    }

    private static func validPhotoIdentifier(
        _ identifier: String,
        filename: String,
        pairedFilename: String? = nil
    ) -> Bool {
        validPhotoIdentifier(
            identifier,
            filenames: [filename],
            pairedFilename: pairedFilename
        )
    }

    private static func validPhotoIdentifier(
        _ identifier: String,
        filenames: [String],
        pairedFilename: String? = nil
    ) -> Bool {
        guard let asset = PHAsset.fetchAssets(
            withLocalIdentifiers: [identifier],
            options: nil
        ).firstObject else { return false }
        let resources = PHAssetResource.assetResources(for: asset)
        guard resources.contains(where: {
            filenames.contains($0.originalFilename)
        }) else { return false }
        guard let pairedFilename else { return true }
        return resources.contains { $0.originalFilename == pairedFilename }
    }

    private static func legacyOutputFilenames(
        for item: PhotoLibraryItem,
        job: DeferredPhotoJob
    ) -> [String] {
        guard job.legacyOutputStoragePolicy != nil,
              item.key.hasPrefix("composition:") else { return [] }
        let fov = String(item.key.dropFirst("composition:".count))
        guard let targetFOV = MultiPhotoCompositionFOV(rawValue: fov) else { return [] }
        return legacyCompositionIdentifierKeys(takeID: job.takeID, fov: targetFOV)
            .flatMap { stem in
                [
                    "ShotGuide-\(safeStaticFilename(stem)).heic",
                    "ShotGuide-\(safeStaticFilename(stem)).jpg"
                ]
            }
    }

    private static func existingPhotoIdentifier(
        filename: String,
        capturedAt: Date,
        pairedFilename: String? = nil
    ) -> String? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(
            format: "creationDate >= %@ AND creationDate <= %@",
            capturedAt.addingTimeInterval(-2) as NSDate,
            capturedAt.addingTimeInterval(2) as NSDate
        )
        let assets = PHAsset.fetchAssets(with: .image, options: options)
        var identifier: String?
        assets.enumerateObjects { asset, _, stop in
            if validPhotoIdentifier(
                asset.localIdentifier,
                filename: filename,
                pairedFilename: pairedFilename
            ) {
                identifier = asset.localIdentifier
                stop.pointee = true
            }
        }
        return identifier
    }

    private static func heavyWorkIsDeferred() -> Bool {
        let processInfo = ProcessInfo.processInfo
        return processInfo.isLowPowerModeEnabled
            || processInfo.thermalState == .serious
            || processInfo.thermalState == .critical
    }

    private static func usesSoftwareRendererForPriority() async -> Bool {
        await MainActor.run {
            UIApplication.shared.applicationState != .active
        }
    }

    private static func requestsLUT(_ configuration: MultiPhotoLUTConfiguration) -> Bool {
        requestsLUT(intensity: configuration.intensity, identifier: configuration.identifier)
    }

    private static func requestsLUT(intensity: Double, identifier: String?) -> Bool {
        guard let identifier, !identifier.isEmpty, identifier != "identity" else { return false }
        return intensity.isFinite && intensity > 0
    }

    private static func captureCodec(for codec: PhotoCodec) -> CapturePhotoCodec {
        CapturePhotoCodec(rawValue: codec.rawValue) ?? .heif
    }

    private static func imageOutputFormat(for codec: PhotoCodec) -> CameraImageOutputFormat {
        codec == .jpeg ? .jpeg : .heif
    }

    private static func fileExtension(for data: Data) -> String {
        if data.count >= 2,
           data[data.startIndex] == 0xFF,
           data[data.index(after: data.startIndex)] == 0xD8 {
            return "jpg"
        }
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let type = CGImageSourceGetType(source) as String? {
            if type == UTType.heic.identifier || type == UTType.heif.identifier { return "heic" }
            if type == UTType.png.identifier { return "png" }
            if type.localizedCaseInsensitiveContains("dng")
                || type.localizedCaseInsensitiveContains("raw") { return "dng" }
        }
        return "photo"
    }

    private static func safeStaticFilename(_ value: String) -> String {
        value.unicodeScalars.map { isSafeFilenameScalar($0) ? String($0) : "_" }.joined()
    }

    private static func multiPhotoResourceFilename(assetID: String, data: Data) -> String {
        let isJPEG = data.count >= 2
            && data[data.startIndex] == 0xFF
            && data[data.index(after: data.startIndex)] == 0xD8
        return "ShotGuide-\(safeStaticFilename(assetID)).\(isJPEG ? "jpg" : "heic")"
    }
}
