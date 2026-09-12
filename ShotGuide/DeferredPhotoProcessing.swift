import AVFoundation
import CameraContracts
import CameraCore
import CameraLUTRender
import CameraMediaProcessing
import CameraQualityRender
import CoreLocation
import CoreImage
import struct DualCameraEngine.MultiPhotoStagedResult
import Foundation
import ImageIO
import ImagePipeline
import LUTKit
import Photos
import UniformTypeIdentifiers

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
        }
    }
}

actor DeferredPhotoProcessing {
    static let shared: DeferredPhotoProcessing = {
        let context = CIContext(options: [
            .cacheIntermediates: false,
            .useSoftwareRenderer: true
        ])
        let lutRenderer = CameraLUTRender.CameraLUTRenderer(context: context)
        let qualityRenderer = CameraQualityRenderer(lutRenderer: lutRenderer)
        return DeferredPhotoProcessing(
            imageProcessor: CameraEncodedImageProcessor(
                qualityRenderer: qualityRenderer,
                lutRenderer: lutRenderer
            ),
            compositionProcessor: MultiPhotoCompositionProcessor(context: context),
            processingContext: context
        )
    }()

    private let imageProcessor: CameraEncodedImageProcessor
    private let compositionProcessor: MultiPhotoCompositionProcessor
    private let processingContext: CIContext
    private var activeTakeIDs: Set<String> = []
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
        static let currentSchemaVersion = 1

        let schemaVersion: Int
        let kind: JobKind
        let takeID: String
        let multiPhotoTake: MultiPhotoTake?
        let phaseTimings: [MultiPhotoPhaseTiming]
        let lutConfiguration: MultiPhotoLUTConfiguration?
        let outputFormat: MultiPhotoOutputFormat?
        let compositionRequest: MultiPhotoCompositionRequest?
        let photoCodec: PhotoCodec?
        let backgroundOnly: Bool
        let standardIntensity: Double?
        let metadataSnapshot: CaptureMetadataSnapshot?
        let nativeMetadata: [String: String]
        let originalFiles: [String: String]
        let auxiliaryFiles: [String: String]
        var lutFile: String?
        let saveToPhotos: Bool
        let createdAt: Date
        let legacyOutputStoragePolicy: String?

        var derivativeFiles: [String: String]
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
            backgroundOnly: Bool = false,
            standardIntensity: Double? = nil,
            metadataSnapshot: CaptureMetadataSnapshot?,
            nativeMetadata: [String: String] = [:],
            originalFiles: [String: String],
            auxiliaryFiles: [String: String] = [:],
            lutFile: String?,
            saveToPhotos: Bool,
            createdAt: Date,
            legacyOutputStoragePolicy: String? = nil,
            derivativeFiles: [String: String] = [:],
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
            self.backgroundOnly = backgroundOnly
            self.standardIntensity = standardIntensity.map { min(max($0.isFinite ? $0 : 0, 0), 1) }
            self.metadataSnapshot = metadataSnapshot
            self.nativeMetadata = nativeMetadata
            self.originalFiles = originalFiles
            self.auxiliaryFiles = auxiliaryFiles
            self.lutFile = lutFile
            self.saveToPhotos = saveToPhotos
            self.createdAt = createdAt
            self.legacyOutputStoragePolicy = legacyOutputStoragePolicy
            self.derivativeFiles = derivativeFiles
            self.compositionFiles = compositionFiles
            self.originalPhotoLibraryIdentifiers = originalPhotoLibraryIdentifiers
            self.derivativePhotoLibraryIdentifiers = derivativePhotoLibraryIdentifiers
            self.compositionPhotoLibraryIdentifiers = compositionPhotoLibraryIdentifiers
            self.failures = failures
            self.stage = stage
            self.missingLUTIdentifier = missingLUTIdentifier
        }
    }

    private struct PhotoLibraryItem: Sendable {
        let key: String
        let relativePath: String
        let identifier: String?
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
        processingContext: CIContext? = nil
    ) {
        self.imageProcessor = imageProcessor
        self.compositionProcessor = compositionProcessor
        self.processingContext = processingContext ?? CIContext(options: [.cacheIntermediates: false])
    }

    func enqueue(
        staged: MultiPhotoStagedResult,
        lutConfiguration: MultiPhotoLUTConfiguration,
        lutLibrary: LUTLibrary,
        outputFormat: MultiPhotoOutputFormat,
        compositionRequest: MultiPhotoCompositionRequest?,
        metadataSnapshot: CaptureMetadataSnapshot?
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
            metadataSnapshot: metadataSnapshot,
            originalFiles: originalFiles,
            lutFile: lutFile,
            saveToPhotos: true,
            createdAt: metadataSnapshot?.capturedAt ?? Date(),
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
        metadataSnapshot: CaptureMetadataSnapshot?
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
            && Self.requestsLUT(intensity: intensity, identifier: lutCube.descriptor.identifier)
        let job = DeferredPhotoJob(
            kind: .singlePhoto,
            takeID: takeID,
            photoCodec: journalCodec,
            backgroundOnly: backgroundOnly,
            standardIntensity: intensity,
            metadataSnapshot: metadataSnapshot,
            nativeMetadata: nativeResult.metadata,
            originalFiles: ["original": originalPath],
            auxiliaryFiles: auxiliaryFiles,
            lutFile: try Self.persistLUT(lutCube, in: directory),
            saveToPhotos: true,
            createdAt: metadataSnapshot?.capturedAt ?? nativeResult.capturedAt,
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
        let identifiers = try await saveOriginals(&job, at: directory)
        try Task.checkCancellation()
        try Self.persist(job, at: directory)
        return job.originalKeys.compactMap { identifiers[$0] }
    }

    @discardableResult
    func savePendingOriginals() async -> Bool {
        migrateLegacyJobsIfNeeded()
        guard let directories = jobDirectories() else { return true }
        var complete = true
        for directory in directories {
            guard let job = try? Self.loadJob(at: directory) else { continue }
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
            (try? Self.loadJob(at: directory))?.isRunnable == true
        } ?? false
    }

    func processPending() async -> Bool {
        migrateLegacyJobsIfNeeded()
        guard !Self.heavyWorkIsDeferred() else { return false }
        guard let directories = jobDirectories() else { return true }

        var allComplete = true
        for directory in directories {
            guard let job = try? Self.loadJob(at: directory), job.isRunnable else { continue }
            let finished = await processPendingJob(jobID: job.takeID, at: directory)
            if Task.isCancelled { return false }
            if !finished { allComplete = false }
            guard !Self.heavyWorkIsDeferred() else { return false }
        }
        return allComplete
    }

    private func process(job: inout DeferredPhotoJob, at directory: URL) async throws {
        if job.lutFile == nil, job.missingLUTIdentifier != nil {
            guard await resolveMissingLUT(&job, at: directory) else { return }
        }
        switch job.kind {
        case .multiPhoto:
            try await processMultiPhoto(&job, at: directory)
        case .singlePhoto:
            try await processSinglePhoto(&job, at: directory)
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
        at directory: URL
    ) async throws {
        guard let take = job.multiPhotoTake,
              let configuration = job.lutConfiguration,
              let outputFormat = job.outputFormat else {
            throw DeferredPhotoProcessingError.invalidJob("multi-photo settings")
        }
        if job.compositionRequest != nil,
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

        if wantsLUT, let cube {
            let library = LUTLibrary([cube])
            let processor = MultiPhotoImageProcessor(processor: imageProcessor)
            for asset in take.assets.sorted(by: { $0.id < $1.id }) {
                try Task.checkCancellation()
                guard !Self.heavyWorkIsDeferred() else { return }
                if let existing = job.derivativeFiles[asset.id],
                   Self.fileExists(existing, in: directory) {
                    continue
                }
                guard let original = originalData[asset.id] else {
                    throw DeferredPhotoProcessingError.missingOriginalData
                }
                let selection = MultiPhotoLUTSelection(
                    role: asset.role,
                    identifier: configuration.identifier,
                    intensity: configuration.intensity
                )
                job.stage = .processing
                try Self.persist(job, at: directory)
                let result = try processor.process(
                    originalData: original,
                    selection: selection,
                    library: library,
                    outputFormat: outputFormat
                )
                try Task.checkCancellation()
                guard !Self.heavyWorkIsDeferred() else { return }
                let outputData = Self.embedMetadata(
                    result.data,
                    snapshot: job.metadataSnapshot,
                    codec: outputFormat == .jpeg ? .jpeg : .heif,
                    fields: [
                        "outputRole": "processed",
                        "lutIdentifier": result.lutIdentifier,
                        "lutIntensity": String(result.lutIntensity),
                        "pipeline": "shotguide_deferred_multiphoto_lut"
                    ]
                )
                let relativePath = "derivatives/ShotGuide-\(safeFilename(asset.id))-lut.\(Self.fileExtension(for: outputData))"
                try Self.write(outputData, to: directory.appendingPathComponent(relativePath))
                job.derivativeFiles[asset.id] = relativePath
                job.stage = .processing
                try Self.persist(job, at: directory)
                try Task.checkCancellation()
            }
        }

        if let request = job.compositionRequest {
            try Task.checkCancellation()
            guard !Self.heavyWorkIsDeferred() else { return }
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
                    requiresDerivatives: wantsLUT
                )
                let result: (data: Data, asset: MultiPhotoCompositionAsset)
                do {
                    result = try processComposition(
                        take: take,
                        dataByAssetID: compositionDataByAssetID,
                        request: request,
                        outputFormat: outputFormat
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
                guard !Self.heavyWorkIsDeferred() else { return }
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
        at directory: URL
    ) async throws {
        guard let codec = job.photoCodec,
              let intensity = job.standardIntensity,
              let lutURL = job.lutFile else {
            throw DeferredPhotoProcessingError.invalidJob("single-photo settings")
        }
        let cube = try Self.loadLUT(at: lutURL, directory: directory)
        let wantsLUT = Self.requestsLUT(intensity: intensity, identifier: cube.descriptor.identifier)
        if codec == .raw && wantsLUT {
            job.stage = .blocked
            job.failures["lut"] = DeferredPhotoProcessingError.unsupportedRawLUT.localizedDescription
            try Self.persist(job, at: directory)
            return
        }
        let originalURL = try Self.fileURL(for: "original", files: job.originalFiles, directory: directory)
        let original = try Data(contentsOf: originalURL, options: .mappedIfSafe)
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
        if wantsLUT && job.derivativeFiles["processed"] == nil {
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
            let output: Data
            if job.backgroundOnly {
                let item = CameraLUTItem(cube: cube)
                output = try CinematicBackgroundLUTRenderer.apply(
                    item,
                    intensity: intensity,
                    to: processingInput,
                    depthData: depthData,
                    depthIsDisparity: depthIsDisparity,
                    portraitEffectsMatte: matteData,
                    codec: Self.captureCodec(for: codec)
                ).data
            } else {
                output = try imageProcessor.process(
                    originalData: processingInput,
                    lut: cube,
                    intensity: intensity,
                    outputFormat: Self.imageOutputFormat(for: codec)
                ).data
            }
            try Task.checkCancellation()
            guard !Self.heavyWorkIsDeferred() else { return }
            let processed = Self.embedMetadata(
                output,
                snapshot: job.metadataSnapshot,
                codec: codec,
                fields: [
                    "outputRole": "processed",
                    "lutIdentifier": cube.descriptor.identifier,
                    "lutIntensity": String(intensity),
                    "lutScope": job.backgroundOnly ? "depth_background" : "full_frame",
                    "pipeline": job.backgroundOnly
                        ? "shotguide_deferred_cinematic_background_lut"
                        : "shotguide_deferred_lut"
                ]
            )
            let relativePath = "derivatives/ShotGuide-\(safeFilename(job.takeID))-processed.\(Self.fileExtension(for: processed))"
            try Self.write(processed, to: directory.appendingPathComponent(relativePath))
            job.derivativeFiles["processed"] = relativePath
            job.stage = .processing
            try Self.persist(job, at: directory)
            try Task.checkCancellation()
        }
        try await saveOutputs(&job, at: directory)
    }

    private func saveOriginals(
        _ job: inout DeferredPhotoJob,
        at directory: URL
    ) async throws -> [String: String] {
        guard job.stage != .completed else {
            return job.originalPhotoLibraryIdentifiers
        }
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
            let filename = URL(fileURLWithPath: safePath).lastPathComponent
            let pairedVideoData: Data?
            let pairedVideoFilename: String?
            if key == "original", let pairedPath = job.auxiliaryFiles["pairedVideo"] {
                let safePairedPath = try Self.validatedRelativePath(pairedPath)
                pairedVideoData = try Data(
                    contentsOf: directory.appendingPathComponent(safePairedPath),
                    options: .mappedIfSafe
                )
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
            try Self.persist(job, at: directory)
            return true
        } catch is CancellationError {
            try? Self.persist(job, at: directory)
            return false
        } catch {
            try? Self.persist(job, at: directory)
            return false
        }
    }

    private func processPendingJob(jobID: String, at directory: URL) async -> Bool {
        guard let validatedID = try? validatedTakeID(jobID) else { return false }
        await acquireTakeLock(validatedID)
        defer { releaseTakeLock(validatedID) }
        guard var job = try? Self.loadJob(at: directory), job.isRunnable else { return true }
        do {
            try Task.checkCancellation()
            guard !Self.heavyWorkIsDeferred() else { return false }
            if job.saveToPhotos {
                _ = try await saveOriginals(&job, at: directory)
                try Task.checkCancellation()
            }
            try Self.persist(job, at: directory)
            try await process(job: &job, at: directory)
            try Task.checkCancellation()
            try Self.persist(job, at: directory)
        } catch is CancellationError {
            try? Self.persist(job, at: directory)
            return false
        } catch {
            job.failures["processing"] = String(describing: error)
            try? Self.persist(job, at: directory)
        }
        return !job.isRunnable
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
            job.stage = .completed
            try Self.persist(job, at: directory)
            return
        }
        guard Self.photosAuthorizationIsGranted() else {
            job.stage = .outputsPersisted
            try Self.persist(job, at: directory)
            return
        }
        var firstError: Error?
        let items = job.derivativeFiles.map { key, relativePath in
            PhotoLibraryItem(
                key: "derivative:\(key)",
                relativePath: relativePath,
                identifier: job.derivativePhotoLibraryIdentifiers[key]
            )
        } + job.compositionFiles.map { key, relativePath in
            PhotoLibraryItem(
                key: "composition:\(key)",
                relativePath: relativePath,
                identifier: job.compositionPhotoLibraryIdentifiers[key]
            )
        }
        for item in items.sorted(by: { $0.key < $1.key }) {
            try Task.checkCancellation()
            let safePath = try Self.validatedRelativePath(item.relativePath)
            let filename = URL(fileURLWithPath: safePath).lastPathComponent
            if let identifier = item.identifier,
               Self.validPhotoIdentifier(
                   identifier,
                   filenames: [filename] + Self.legacyOutputFilenames(for: item, job: job)
               ) {
                continue
            }
            do {
                let data = try Data(
                    contentsOf: directory.appendingPathComponent(safePath),
                    options: .mappedIfSafe
                )
                let identifier = try await Self.savePhoto(
                    data: data,
                    filename: filename,
                    capturedAt: job.createdAt,
                    location: job.metadataSnapshot?.photoLibraryLocation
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
        let derivativeComplete = job.derivativeFiles.keys.allSatisfy {
            guard let identifier = job.derivativePhotoLibraryIdentifiers[$0],
                  let path = job.derivativeFiles[$0],
                  let safePath = try? Self.validatedRelativePath(path) else { return false }
            return Self.validPhotoIdentifier(
                identifier,
                filename: URL(fileURLWithPath: safePath).lastPathComponent
            )
        }
        let compositionComplete = job.compositionFiles.keys.allSatisfy {
            guard let identifier = job.compositionPhotoLibraryIdentifiers[$0],
                  let path = job.compositionFiles[$0],
                  let safePath = try? Self.validatedRelativePath(path) else { return false }
            let item = PhotoLibraryItem(
                key: "composition:\($0)",
                relativePath: path,
                identifier: identifier
            )
            return Self.validPhotoIdentifier(
                identifier,
                filenames: [URL(fileURLWithPath: safePath).lastPathComponent]
                    + Self.legacyOutputFilenames(for: item, job: job)
            )
        }
        if derivativeComplete && compositionComplete {
            job.stage = .completed
        } else {
            job.stage = .outputsPersisted
        }
        try Self.persist(job, at: directory)
        if let firstError { throw firstError }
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

    private func migrateLegacyJobsIfNeeded() {
        guard let legacyRoot = try? legacyPendingRoot(),
              let directories = try? FileManager.default.contentsOfDirectory(
                  at: legacyRoot,
                  includingPropertiesForKeys: [.isDirectoryKey],
                  options: [.skipsHiddenFiles]
              ) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for legacyDirectory in directories {
            guard (try? legacyDirectory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
                continue
            }
            let journalURL = legacyDirectory.appendingPathComponent("staging.json")
            guard let data = try? Data(contentsOf: journalURL),
                  let legacy = try? decoder.decode(StoredMultiPhotoStagingManifest.self, from: data),
                  let takeID = try? validatedTakeID(legacy.take.takeID) else {
                continue
            }
            guard let destination = try? jobDirectory(for: takeID, create: true),
                  !FileManager.default.fileExists(atPath: destination.appendingPathComponent("manifest.json").path)
            else {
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
                    metadataSnapshot: legacy.metadataSnapshot,
                    originalFiles: originalFiles,
                    lutFile: nil,
                    saveToPhotos: legacy.saveToPhotos,
                    createdAt: legacy.capturedAt,
                    legacyOutputStoragePolicy: legacy.outputStoragePolicy.rawValue,
                    originalPhotoLibraryIdentifiers: originalPhotoLibraryIdentifiers,
                    derivativePhotoLibraryIdentifiers: derivativePhotoLibraryIdentifiers,
                    compositionPhotoLibraryIdentifiers: compositionPhotoLibraryIdentifiers,
                    failures: migratedFailures,
                    missingLUTIdentifier: requestedLUT
                )
                job.stage = .originalsPersisted
                try Self.persist(job, at: destination)
                moveLegacyDirectoryAside(legacyDirectory, takeID: takeID)
            } catch {
                continue
            }
        }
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
            result[key] = try Data(
                contentsOf: directory.appendingPathComponent(safePath),
                options: .mappedIfSafe
            )
        }
        return result
    }

    private static func optionalData(at relativePath: String, in directory: URL) -> Data? {
        guard let safePath = try? validatedRelativePath(relativePath) else { return nil }
        return try? Data(
            contentsOf: directory.appendingPathComponent(safePath),
            options: .mappedIfSafe
        )
    }

    private static func fileExists(_ relativePath: String, in directory: URL) -> Bool {
        guard let safePath = try? validatedRelativePath(relativePath) else { return false }
        return FileManager.default.fileExists(atPath: directory.appendingPathComponent(safePath).path)
    }

    private static let requiredCompositionRoles: Set<MultiCameraRole> = [
        .backUltraWide,
        .backWide,
        .backTelephoto
    ]

    private static func supportsExactComposition(_ plan: MultiPhotoCapturePlan) -> Bool {
        guard plan.kind == .simultaneous, plan.isExactSimultaneous else { return false }
        switch plan.strategy {
        case nil, .fourSimultaneous:
            return true
        case .threePlusOne, .twoPlusTwo, .twoPlusOnePlusOne, .sequential, .unavailable:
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

    private func processComposition(
        take: MultiPhotoTake,
        dataByAssetID: [String: Data],
        request: MultiPhotoCompositionRequest,
        outputFormat: MultiPhotoOutputFormat
    ) throws -> (data: Data, asset: MultiPhotoCompositionAsset) {
        guard Set(take.assets.map(\.role)) == Self.requiredCompositionRoles else {
            throw DeferredPhotoProcessingError.invalidJob("composition requires rear three roles")
        }
        let dataByRole = Dictionary(uniqueKeysWithValues: take.assets.compactMap { asset in
            dataByAssetID[asset.id].map { data in (asset.role, data) }
        })
        let assetIDsByRole = Dictionary(uniqueKeysWithValues: take.assets.map { ($0.role, $0.id) })

        if request.targetFOV == .telephoto,
           request.calibration.version != "baseline-v1" {
            let result = try TelephotoPanoramaExpansionCore(context: processingContext).process(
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
            let result = try RearUltraWideDetailFusionCore(context: processingContext).process(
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

        let result = try compositionProcessor.process(
            originalDataByRole: dataByRole,
            assetIDsByRole: assetIDsByRole,
            request: request,
            outputFormat: outputFormat
        )
        return (result.data, result.asset)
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
