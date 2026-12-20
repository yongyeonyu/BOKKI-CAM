import AVFoundation
import CameraContracts
import CameraCore
import CameraLUTRender
import CameraMediaProcessing
import CameraQualityRender
import CoreLocation
import CoreImage
import struct MultiPhotoModeRuntime.MultiPhotoStagedResult
import enum MultiPhotoModeKit.MultiPhotoTakeResultPolicy
import enum CameraCore.CaptureOutputStoragePolicy
import Foundation
import ImageIO
import ImagePipeline
import LUTKit
import Photos
import UniformTypeIdentifiers
import UIKit

// REFSPLIT2-1112: members of DeferredPhotoProcessing, moved out of DeferredPhotoProcessing.swift unchanged.

extension DeferredPhotoProcessing {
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
        autoRetryAttempts.reset(id)
        return archive.lastPathComponent
    }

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

    /// STORCLR1106 (user: nothing should stay behind): a photo job's folder goes once Photos has the take.
    /// Kept: jobs still running or queued, jobs not saved to Photos, and failed jobs whose originals Photos lacks.
    func removeFinishedJobs() -> Int64 {
        var removed: Int64 = 0
        for directory in jobDirectories() ?? [] {
            guard let job = try? Self.loadJob(at: directory), !activeTakeIDs.contains(job.takeID), job.saveToPhotos else { continue }
            let originalsInPhotos = !job.originalKeys.isEmpty
                && job.originalKeys.allSatisfy { job.originalPhotoLibraryIdentifiers[$0] != nil }
            let inPhotos = originalsInPhotos || !job.derivativePhotoLibraryIdentifiers.isEmpty
                || !job.compositionPhotoLibraryIdentifiers.isEmpty
            let finished = job.stage == .completed && inPhotos
            // REVIEW1117-SAVE S1: a failed job's folder holds the only copy unless Photos reads its originals back
            // (or the user deleted them there, PHOTODEL1116). A recorded identifier alone is not enough.
            let failedButSaved = job.stage == .blocked && originalsInPhotos
                && job.originalKeys.allSatisfy { originalIsInPhotos(job, key: $0, deletedCounts: true) }
            guard finished || failedButSaved else { continue }
            let bytes = Self.allocatedBytes(at: directory)
            if (try? FileManager.default.removeItem(at: directory)) != nil {
                removed += bytes
                autoRetryAttempts.reset(job.takeID)
            }
        }
        return removed
    }

    private static func allocatedBytes(at url: URL) -> Int64 {
        guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in walker {
            total += Int64((try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
        }
        return total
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
        autoRetryAttempts.reset(id)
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
        guard !job.requiresNewCapture else { return }
        resetPhotoProcessingAttempts(at: directory, takeID: id)   // AUDIT1113 B1
        job.stage = .originalsPersisted
        job.failures.removeAll()
        try Self.persist(job, at: directory)
        _ = try await processPriority(takeID: id)
        await CaptureIdleScheduler.schedule()
    }

    func acquireTakeLock(_ takeID: String) async {
        if activeTakeIDs.insert(takeID).inserted {
            activeTakeStartedAt[takeID] = Date()
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waitingTakeIDs[takeID, default: []].append(continuation)
        }
    }

    func releaseTakeLock(_ takeID: String) {
        guard var waiters = waitingTakeIDs[takeID], !waiters.isEmpty else {
            activeTakeIDs.remove(takeID)
            activeTakeStartedAt.removeValue(forKey: takeID)
            takeProgress.removeValue(forKey: takeID)
            return
        }
        let next = waiters.removeFirst()
        if waiters.isEmpty {
            waitingTakeIDs.removeValue(forKey: takeID)
        } else {
            waitingTakeIDs[takeID] = waiters
        }
        activeTakeStartedAt[takeID] = Date()
        takeProgress.removeValue(forKey: takeID)
        next.resume()
    }

    func reportProgress(_ takeID: String, _ fraction: Double) {
        guard fraction.isFinite else { return }
        takeProgress[takeID] = max(takeProgress[takeID] ?? 0, min(1, max(0, fraction)))
    }

    func saveOutputs(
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
        guard photosAuthorizationIsGranted() else {
            job.stage = .outputsPersisted
            try Self.persist(job, at: directory)
            return
        }
        try await CameraProcessingActivity.shared.waitUntilCaptureIdle()
        var firstError: Error?
        let expectedDerivativeKeys = Set(job.publishedDerivativeKeys)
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
                let diskName = URL(fileURLWithPath: safePath).lastPathComponent
                let filename = Self.libraryFilename(diskName: diskName, job: job, key: item.key, original: false)
                let pairedPath = try item.pairedVideoRelativePath.map(Self.validatedRelativePath)
                let pairedFilename = pairedPath.map { URL(fileURLWithPath: $0).lastPathComponent }
                if let identifier = item.identifier,
                   validPhotoIdentifier(
                       identifier,
                       filenames: [filename, diskName,
                                   Self.libraryFilename(diskName: diskName, job: job, key: item.key, original: false, legacy: true)]
                           + Self.legacyOutputFilenames(for: item, job: job),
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
                let identifier = try await savePhoto(PhotoSaveItem(
                    key: item.key,
                    data: data,
                    filename: filename,
                    capturedAt: job.creatorCapturedAt,
                    location: job.metadataSnapshot?.photoLibraryLocation,
                    pairedVideoData: pairedVideoData,
                    pairedVideoFilename: pairedFilename,
                    saveFormat: job.metadataSnapshot?.saveFormat
                ))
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
        let outputsComplete = photoLibraryOutputsAreComplete(for: job)
        let originalsComplete = originalsAreComplete(for: job)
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

    func priorityOutputsAreComplete(
        for job: DeferredPhotoJob,
        at directory: URL,
        deletedCounts: Bool = false
    ) -> Bool {
        guard Self.derivativeArtifactsAreComplete(for: job, at: directory) else {
            return false
        }
        guard job.saveToPhotos else { return true }
        return job.publishedDerivativeKeys.allSatisfy { key in
            guard let identifier = job.derivativePhotoLibraryIdentifiers[key],
                  let path = job.derivativeFiles[key],
                  let safePath = try? Self.validatedRelativePath(path) else { return false }
            let pairedFilename = job.derivativePairedVideoFiles[key].flatMap {
                try? Self.validatedRelativePath($0)
            }.map { URL(fileURLWithPath: $0).lastPathComponent }
            let diskName = URL(fileURLWithPath: safePath).lastPathComponent
            return validPhotoIdentifier(
                identifier,
                filenames: [Self.libraryFilename(diskName: diskName, job: job, key: "derivative:\(key)", original: false),
                           Self.libraryFilename(diskName: diskName, job: job, key: "derivative:\(key)", original: false, legacy: true),
                            diskName],
                pairedFilename: pairedFilename, deletedCounts: deletedCounts
            )
        }
    }

    func pendingOutputsAreComplete(
        for job: DeferredPhotoJob,
        at directory: URL,
        includeComposition: Bool,
        deletedCounts: Bool = false
    ) -> Bool {
        guard priorityOutputsAreComplete(for: job, at: directory, deletedCounts: deletedCounts) else { return false }
        guard includeComposition else { return true }
        return Self.localArtifactsAreComplete(for: job, at: directory)
            && photoLibraryOutputsAreComplete(for: job, deletedCounts: deletedCounts)
            && originalsAreComplete(for: job, deletedCounts: deletedCounts)
    }

    private func photoLibraryOutputsAreComplete(
        for job: DeferredPhotoJob,
        deletedCounts: Bool = false
    ) -> Bool {
        let derivativesComplete = job.publishedDerivativeKeys.allSatisfy { key in
            guard let identifier = job.derivativePhotoLibraryIdentifiers[key],
                  let path = job.derivativeFiles[key],
                  let safePath = try? Self.validatedRelativePath(path) else { return false }
            let pairedFilename = job.derivativePairedVideoFiles[key].flatMap {
                try? Self.validatedRelativePath($0)
            }.map { URL(fileURLWithPath: $0).lastPathComponent }
            let diskName = URL(fileURLWithPath: safePath).lastPathComponent
            return validPhotoIdentifier(
                identifier,
                filenames: [Self.libraryFilename(diskName: diskName, job: job, key: "derivative:\(key)", original: false),
                           Self.libraryFilename(diskName: diskName, job: job, key: "derivative:\(key)", original: false, legacy: true),
                            diskName],
                pairedFilename: pairedFilename, deletedCounts: deletedCounts
            )
        }
        let compositionsComplete = job.expectedCompositionKeys.allSatisfy { key in
            guard let identifier = job.compositionPhotoLibraryIdentifiers[key],
                  let path = job.compositionFiles[key],
                  let safePath = try? Self.validatedRelativePath(path) else { return false }
            let item = PhotoLibraryItem(
                key: "composition:\(key)",
                relativePath: path,
                identifier: identifier,
                pairedVideoRelativePath: nil
            )
            let diskName = URL(fileURLWithPath: safePath).lastPathComponent
            return validPhotoIdentifier(
                identifier,
                filenames: [Self.libraryFilename(diskName: diskName, job: job, key: item.key, original: false),
                           Self.libraryFilename(diskName: diskName, job: job, key: item.key, original: false, legacy: true), diskName]
                    + Self.legacyOutputFilenames(for: item, job: job),
                deletedCounts: deletedCounts
            )
        }
        return derivativesComplete && compositionsComplete
    }

    func originalsAreComplete(for job: DeferredPhotoJob, deletedCounts: Bool = false) -> Bool {
        guard job.publishesOriginalsToPhotos else { return true }
        guard job.storagePolicy == .originalAndProcessed else { return true }
        guard job.saveToPhotos else { return true }
        return job.originalKeys.allSatisfy { originalIsInPhotos(job, key: $0, deletedCounts: deletedCounts) }
    }

    func originalIsInPhotos(_ job: DeferredPhotoJob, key: String, deletedCounts: Bool = false) -> Bool {
        guard let identifier = job.originalPhotoLibraryIdentifiers[key],
              let path = job.originalFiles[key],
              let safePath = try? Self.validatedRelativePath(path) else { return false }
        let pairedFilename = key == "original" ? Self.pairedVideoFilename(for: job) : nil
        let diskName = URL(fileURLWithPath: safePath).lastPathComponent
        return validPhotoIdentifier(
            identifier,
            filenames: [Self.libraryFilename(diskName: diskName, job: job, key: key, original: true),
                       Self.libraryFilename(diskName: diskName, job: job, key: key, original: true, legacy: true), diskName],
            pairedFilename: pairedFilename, deletedCounts: deletedCounts
        )
    }

    static func finalPhotoLibraryIdentifiers(
        for job: DeferredPhotoJob
    ) -> [String] {
        // POLICYPKG1112: the rule (MPOUT1112, OUTDEF1102) is `MultiPhotoTakeResultPolicy` in MultiPhotoModeKit.
        MultiPhotoTakeResultPolicy.finalPhotoLibraryIdentifiers(
            publishesOriginalsToPhotos: job.publishesOriginalsToPhotos,
            isProcessedOnly: job.storagePolicy == .processedOnly,
            originalKeys: job.originalKeys, originalIdentifiers: job.originalPhotoLibraryIdentifiers,
            expectedDerivativeKeys: job.expectedDerivativeKeys,
            derivativeIdentifiers: job.derivativePhotoLibraryIdentifiers,
            expectedCompositionKeys: job.expectedCompositionKeys,
            compositionIdentifiers: job.compositionPhotoLibraryIdentifiers)
    }

    func loadLUT(for job: DeferredPhotoJob, at directory: URL) throws -> CubeLUT {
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
    func migrateLegacyJobsIfNeeded() -> Bool {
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
                // CODEREV1107 G8-8: record unreadable legacy staging manifests instead of silently skipping.
                CameraDiagnostics.shared.record("legacy_multi_photo_staging_unreadable", fields: [
                    "directory": legacyDirectory.lastPathComponent
                ])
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

    static func persistLegacyLUTSnapshot(
        requestedIdentifier: String?,
        from legacyDirectory: URL,
        to destination: URL
    ) throws -> String? {
        try DeferredPhotoJobStore.persistLegacyLUTSnapshot(requestedIdentifier: requestedIdentifier, from: legacyDirectory, to: destination)
    }

    func moveLegacyDirectoryAside(_ directory: URL, takeID: String) {
        jobStore.moveLegacyDirectoryAside(directory, takeID: takeID)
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
        case .wide, .wideExtended:
            break
        }
        return keys
    }

    func jobDirectories() -> [URL]? {
        jobStore.jobDirectories()
    }

    func jobDirectory(for takeID: String, create: Bool) throws -> URL {
        try jobStore.jobDirectory(for: takeID, create: create)
    }

    func jobRoot(create: Bool) throws -> URL {
        try jobStore.jobRoot(create: create)
    }

    func legacyPendingRoot() throws -> URL {
        try jobStore.legacyPendingRoot()
    }

    func validatedTakeID(_ takeID: String) throws -> String {
        try jobStore.validatedTakeID(takeID)
    }

    func safeFilename(_ value: String) -> String {
        DeferredPhotoFilePolicy.safeFilename(value)
    }

    static func isSafeFilenameScalar(_ scalar: Unicode.Scalar) -> Bool {
        DeferredPhotoFilePolicy.isSafeFilenameScalar(scalar)
    }

    static func validatedRelativePath(_ path: String) throws -> String {
        try DeferredPhotoJobStore.validatedRelativePath(path)
    }

    static func persist(_ job: DeferredPhotoJob, at directory: URL) throws {
        try DeferredPhotoJobStore.persist(job, at: directory)
    }

    static func loadJob(at directory: URL) throws -> DeferredPhotoJob {
        try DeferredPhotoJobStore.loadJob(at: directory)
    }

    static func persistLUT(_ cube: CubeLUT, in directory: URL) throws -> String {
        try DeferredPhotoJobStore.persistLUT(cube, in: directory)
    }

    static func loadLUT(at relativePath: String, directory: URL) throws -> CubeLUT {
        try DeferredPhotoJobStore.loadLUT(at: relativePath, directory: directory)
    }

    static func write(_ data: Data, to url: URL) throws {
        try DeferredPhotoJobStore.write(data, to: url)
    }

    static func protect(_ url: URL) throws {
        try DeferredPhotoJobStore.protect(url)
    }

    static func loadFiles(_ files: [String: String], from directory: URL) throws -> [String: Data] {
        try DeferredPhotoJobStore.loadFiles(files, from: directory)
    }

    static func optionalData(at relativePath: String, in directory: URL) -> Data? {
        DeferredPhotoJobStore.optionalData(at: relativePath, in: directory)
    }

    static func fileExists(_ relativePath: String, in directory: URL) -> Bool {
        DeferredPhotoJobStore.fileExists(relativePath, in: directory)
    }

    static func supportsExactComposition(_ plan: MultiPhotoCapturePlan) -> Bool {
        guard plan.kind == .simultaneous, plan.isExactSimultaneous else { return false }
        switch plan.strategy {
        case nil, .fourSimultaneous, .threeSimultaneous:
            return true
        case .threePlusOne, .twoPlusTwo, .twoPlusOnePlusOne, .twoPlusOne, .sequential, .unavailable:
            return false
        }
    }

    static func compositionBlockReason(for plan: MultiPhotoCapturePlan) -> String {
        let strategy = plan.strategy?.rawValue ?? "unspecified"
        let reason = plan.reason ?? "not_exact_simultaneous"
        return "composition_blocked: strategy=\(strategy), reason=\(reason)"
    }

    static func compositionDataByAssetID(
        take: MultiPhotoTake,
        originalData: [String: Data],
        derivativeFiles: [String: String],
        directory: URL,
        requiresDerivatives: Bool,
        requiredRoles: Set<MultiCameraRole>
    ) throws -> [String: Data] {
        let roles = Set(take.assets.map(\.role))
        // WIDEBIG1112: the wide + ultra-wide merge may ride along with other roles in the take.
        if requiredRoles == requiredCompositionRoles {
            guard roles == requiredRoles else {
                throw DeferredPhotoProcessingError.invalidJob("composition requires rear three roles")
            }
        } else if !roles.isSuperset(of: requiredRoles) {
            throw DeferredPhotoProcessingError.invalidJob("composition requires wide and ultra-wide roles")
        }
        guard requiresDerivatives else { return originalData }
        var result: [String: Data] = [:]
        for asset in take.assets where requiredRoles.contains(asset.role) {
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

    static func fileURL(for key: String, files: [String: String], directory: URL) throws -> URL {
        guard let path = files[key] else { throw DeferredPhotoProcessingError.missingOriginalData }
        return directory.appendingPathComponent(try validatedRelativePath(path))
    }

    static func embedMetadata(
        _ data: Data,
        snapshot: CaptureMetadataSnapshot?,
        codec: PhotoCodec,
        fields: [String: String],
        keepsColorReference: Bool = true
    ) -> Data {
        guard let snapshot else { return data }
        // COLORREF1118: an output whose fields say a full-frame look ran carries the correction its
        // render recorded in the file; `keepsColorReference` false writes none at all.
        guard keepsColorReference else {
            return snapshot.addingMediaFields(fields).settingColorReference(nil)
                .embeddingImageMetadata(in: data, codec: captureCodec(for: codec)) ?? data
        }
        return snapshot.embeddingProcessedImageMetadata(
            in: data, fields: fields, codec: captureCodec(for: codec)
        ) ?? data
    }

    /// COLORREF1118: whether a capture's reference (made for the camera that was active, see
    /// `CameraCaptureService.calibrationCameraID`) describes the still of `role`.
    static func colorReference(_ reference: CameraColorReference?, belongsTo role: MultiCameraRole) -> Bool {
        guard let reference else { return true }
        let expected: String
        switch role {
        case .backWide: expected = "WideAngleCamera-back"
        case .backUltraWide: expected = "UltraWideCamera-back"
        case .backTelephoto: expected = "TelephotoCamera-back"
        case .front: return reference.cameraID.hasSuffix("-front")
        }
        return reference.cameraID == expected
    }

    static func livePhotoPairMetadata(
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

    static func livePhotoVideoMetadata(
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
            defer { reader.cancelReading() }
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

    static func preserveLivePhotoImageMetadata(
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
        properties[kCGImageDestinationLossyCompressionQuality] = 1.0  // PHOTOQ1101 (user: no compression)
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

    static func remuxLivePhotoMetadata(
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

    func photosAuthorizationIsGranted() -> Bool {
        photoLibraryWriter.photosAuthorizationIsGranted()
    }

    static func pairedVideoFilename(for job: DeferredPhotoJob) -> String? {
        guard let path = job.auxiliaryFiles["pairedVideo"],
              let safePath = try? validatedRelativePath(path) else { return nil }
        return URL(fileURLWithPath: safePath).lastPathComponent
    }

    func savePhoto(_ item: PhotoSaveItem) async throws -> String {
        try await photoLibraryWriter.savePhoto(item)
    }

    func savePhotosBatch(_ items: [PhotoSaveItem]) async throws -> [String: String] {
        try await photoLibraryWriter.savePhotosBatch(items)
    }

    func savePhotosBatchResult(_ items: [PhotoSaveItem]) async throws -> DeferredPhotoBatchResult {
        try await photoLibraryWriter.savePhotosBatchResult(items)
    }

    func photoAssetExists(_ identifier: String) -> Bool { photoLibraryWriter.photoAssetExists(identifier) }

    func savePhoto(
        data: Data,
        filename: String,
        capturedAt: Date,
        location: CLLocation?,
        pairedVideoData: Data? = nil,
        pairedVideoFilename: String? = nil
    ) async throws -> String {
        try await photoLibraryWriter.savePhoto(data: data, filename: filename, capturedAt: capturedAt, location: location, pairedVideoData: pairedVideoData, pairedVideoFilename: pairedVideoFilename)
    }

    func validPhotoIdentifier(
        _ identifier: String,
        filename: String,
        pairedFilename: String? = nil
    ) -> Bool {
        photoLibraryWriter.validPhotoIdentifier(identifier, filename: filename, pairedFilename: pairedFilename)
    }

    /// PHOTODEL1116: `deletedCounts` is for jobs already marked completed. Their outputs were read back
    /// once; an identifier Photos no longer has means the user deleted it there, so it counts as done
    /// instead of being saved again (and keeping the background task scheduled). An asset that exists
    /// under another name (an older build's wrong mapping) still fails, so that rescue stays.
    func validPhotoIdentifier(
        _ identifier: String,
        filenames: [String],
        pairedFilename: String? = nil,
        deletedCounts: Bool = false
    ) -> Bool {
        if photoLibraryWriter.validPhotoIdentifier(identifier, filenames: filenames, pairedFilename: pairedFilename) {
            return true
        }
        return deletedCounts && !photoLibraryWriter.photoAssetExists(identifier)
    }

    /// FILENAME1031: the Photos name — capture date, time and milliseconds (bursts stay distinct), then what the
    /// file is: `_Original` for the untouched copy saved beside a processed one, otherwise the applied
    /// processing (`Horizon`, `LUT`, `Aperture`, `Portrait`, or `Photo`/`MultiPhoto`), and the output's own key
    /// when a take has several. Deterministic per job and key, so a retry finds what it saved.
    /// PHOTOLOSS1118: the name ends with a tag of the job's own take ID. The frames of a graded burst
    /// shared one capture time and so one name; the duplicate lookup (name, ±2 s) then took frame 1 for
    /// frames 2…N, which were marked saved and deleted. `legacy` is the name before the tag, for the
    /// readback of jobs saved by an earlier build only — never for the duplicate lookup.
    static func libraryFilename(
        diskName: String,
        job: DeferredPhotoJob,
        key: String,
        original: Bool,
        legacy: Bool = false
    ) -> String {
        let ext = (diskName as NSString).pathExtension
        var parts = [libraryStampFormatter.string(from: job.createdAt)]
        if original && !job.publishedDerivativeKeys.isEmpty {
            parts.append("Original")
        } else {
            var tags: [String] = []
            if job.kind == .multiPhoto { tags.append("MultiPhoto") }
            if job.metadataSnapshot?.mediaFields["horizon"] == "1" { tags.append("Horizon") }
            if let lut = job.lutIdentifier, lut != "identity" { tags.append("LUT") }
            if job.regionalLUT != nil, !tags.contains("LUT") { tags.append("LUT") }
            if job.softwareApertureFNumber != nil { tags.append("Aperture") }
            if job.portraitEffects != nil || job.portraitLightingEffect != nil { tags.append("Portrait") }
            parts += tags.isEmpty ? ["Photo"] : tags
        }
        let name = key.split(separator: ":").last.map(String.init) ?? key
        if name != "original", name != "standard", !name.isEmpty {
            parts.append(name.filter { $0.isLetter || $0.isNumber || $0 == "-" })
        }
        if !legacy { parts.append(libraryTag(takeID: job.takeID)) }
        return parts.joined(separator: "_") + (ext.isEmpty ? "" : ".\(ext)")
    }

    /// 8 hex characters of a stable FNV-1a hash of the take ID (the same on every launch).
    static func libraryTag(takeID: String) -> String {
        var hash: UInt32 = 2_166_136_261
        for byte in takeID.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 16_777_619
        }
        return String(format: "%08x", hash)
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

    func existingPhotoIdentifier(
        filename: String,
        capturedAt: Date,
        pairedFilename: String? = nil
    ) -> String? {
        photoLibraryWriter.existingPhotoIdentifier(filename: filename, capturedAt: capturedAt, pairedFilename: pairedFilename)
    }

    static func heavyWorkIsDeferred() -> Bool {
        // RVWFIX1006: finish the requested composition below critical without
        // dropping it in Low Power Mode or at serious thermal pressure.
        ProcessInfo.processInfo.thermalState == .critical
            || CameraDiagnostics.currentMemoryPressure == .critical
    }

    static func usesSoftwareRendererForPriority() async -> Bool {
        await MainActor.run {
            UIApplication.shared.applicationState != .active
        }
    }

    static func requestsLUT(_ configuration: MultiPhotoLUTConfiguration) -> Bool {
        DeferredPhotoFilePolicy.requestsLUT(configuration)
    }

    static func requestsLUT(intensity: Double, identifier: String?) -> Bool {
        DeferredPhotoFilePolicy.requestsLUT(intensity: intensity, identifier: identifier)
    }

    static func captureCodec(for codec: PhotoCodec) -> CapturePhotoCodec {
        CapturePhotoCodec(rawValue: codec.rawValue) ?? .heif
    }

    static func imageOutputFormat(for codec: PhotoCodec) -> CameraImageOutputFormat {
        codec == .jpeg ? .jpeg : .heif
    }

    static func fileExtension(for data: Data) -> String {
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

    static func safeStaticFilename(_ value: String) -> String {
        DeferredPhotoFilePolicy.safeFilename(value)
    }

    static func multiPhotoResourceFilename(assetID: String, data: Data) -> String {
        let isJPEG = data.count >= 2
            && data[data.startIndex] == 0xFF
            && data[data.index(after: data.startIndex)] == 0xD8
        return "ShotGuide-\(safeStaticFilename(assetID)).\(isJPEG ? "jpg" : "heic")"
    }
}

// MARK: - AUDIT1113 B1: a photo job that kills the process is parked, not re-run at every launch

/// AUDIT1113 B1: thrown by the priority pass for a parked job; its text is what the queue shows as the reason.
struct PhotoProcessingParkedError: Error, LocalizedError, CustomStringConvertible {
    var description: String { DeferredPhotoProcessing.interruptedJobReason }
    var errorDescription: String? { description }
}

extension DeferredPhotoProcessing {
    /// AUDIT1113 B1: shown as the failed job's reason (the queue's existing failed + Retry state).
    static let interruptedJobReason =
        "Processing stopped because the app closed during it twice. The original is kept. Tap Retry to try again."

    nonisolated static func isParkedForInterruptions(_ job: DeferredPhotoJob) -> Bool {
        job.stage == .blocked && job.failures["processing"] == interruptedJobReason
    }

    func photoJobIsParked(at directory: URL) -> Bool {
        CaptureProcessingCrashGuard.evaluate(CaptureProcessingAttemptStore.read(in: directory)).decision == .park
    }

    /// AUDIT1113 B1: call right before the render (Multi Photo composition/merge, LUT, aperture, portrait).
    /// Returns false when the job is parked: it is then `.blocked` with `interruptedJobReason`, its originals are
    /// kept, and the untouched original has been offered to Photos even if the job was final-only.
    func admitPhotoProcessingAttempt(_ job: inout DeferredPhotoJob, at directory: URL) async -> Bool {
        let evaluation = CaptureProcessingCrashGuard.evaluate(CaptureProcessingAttemptStore.read(in: directory))
        var fields = ["kind": "photo", "job": job.takeID, "attempts": String(evaluation.record.attempts),
                      "interruptions": String(evaluation.record.interruptions)]
        if evaluation.interruptedNow {
            CameraDiagnostics.shared.record("AUDIT1113_processing_interrupted_by_process_death", fields: fields)
        }
        guard evaluation.decision == .park else {
            do {
                try CaptureProcessingAttemptStore.write(CaptureProcessingCrashGuard.begin(evaluation.record), in: directory)
            } catch {
                // Without the marker a crash here would not be counted; the job still runs (a full disk
                // fails it in a way the code catches).
                CameraDiagnostics.shared.record(error: error, event: "AUDIT1113_processing_marker_write_failed", fields: fields)
            }
            return true
        }
        var record = evaluation.record
        if record.parkedAt == nil { record.parkedAt = Date() }
        try? CaptureProcessingAttemptStore.write(record, in: directory)
        // The user's only copy must not stay behind a job that will not run: a final-only job saves its original now.
        if !job.publishesOriginalsToPhotos {
            job.publishOriginalToPhotos = true
            fields["original_publication_enabled"] = "true"
        }
        if job.saveToPhotos {
            do {
                _ = try await saveOriginals(&job, at: directory)
                job.failures.removeValue(forKey: "originalSave")
            } catch {
                if !(error is CancellationError) { job.failures["originalSave"] = String(describing: error) }
                fields["original_save_error"] = String(describing: error)
            }
        }
        job.stage = .blocked
        job.failures["processing"] = Self.interruptedJobReason
        try? Self.persist(job, at: directory)
        fields["originals_saved"] = String(!job.originalKeys.isEmpty
            && job.originalKeys.allSatisfy { job.originalPhotoLibraryIdentifiers[$0] != nil })
        CameraDiagnostics.shared.record("AUDIT1113_processing_job_parked", fields: fields)
        return false
    }

    /// AUDIT1113 B1: the render ended in a way the code caught (success, error, cancellation).
    func finishPhotoProcessingAttempt(at directory: URL) {
        let record = CaptureProcessingAttemptStore.read(in: directory)
        guard record.inFlightLaunchID != nil else { return }
        try? CaptureProcessingAttemptStore.write(CaptureProcessingCrashGuard.finish(record), in: directory)
    }

    /// AUDIT1113 B1: a manual Retry/Start resets the counter.
    func resetPhotoProcessingAttempts(at directory: URL, takeID: String) {
        let url = CaptureProcessingAttemptStore.url(in: directory)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let record = CaptureProcessingAttemptStore.read(in: directory)
        CaptureProcessingAttemptStore.remove(in: directory)
        CameraDiagnostics.shared.record("AUDIT1113_processing_attempts_reset", fields: [
            "kind": "photo", "job": takeID, "interruptions": String(record.interruptions)])
    }
}
