import CameraUI
import AVFoundation
import CameraMediaProcessing
import CameraQualityRender
import Foundation
import ImageIO
import Photos
import UniformTypeIdentifiers

// RFC1231006: A single owner for staging, Photos transactions and recovery.
// Capture-session mutations remain in CameraCaptureService.

/// PHSAVE1025: a durably staged payload whose Photos transaction has not run
/// yet. Staging already wrote the encoded file atomically and its journal, so
/// this handle survives app termination and can be committed later — or picked
/// up by `retryPendingPhotoLibraryMedia` if the commit never happens.
///
/// The shutter no longer waits for `performChanges`: it waits only until the
/// handle exists. That is the difference between this app and the stock camera.
struct PhotoSaveHandle: Sendable, Equatable {
    let id: String
    let directory: URL
    let isDeferredProxy: Bool
}

actor CameraPhotoLibraryImporter {
    private var isRetryingPendingPhotoLibraryMedia = false
    // PHFAST1006: Serialize Photos imports across actor re-entry so foreground
    // saves and activation recovery cannot submit the same durable job twice.
    private var photoLibraryImportInProgress = false
    private var photoLibraryImportWaiters: [CheckedContinuation<Void, Never>] = []
    private var recentPhotoLibraryImports: [String: String] = [:]
    private var recentPhotoLibraryImportOrder: [String] = []

    func savePhotoToLibrary(
        _ data: Data,
        pairedVideoURL: URL?,
        isDeferredProxy: Bool,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws -> Bool {
        let result = try await savePhotoToLibraryWithIdentifier(
            data,
            pairedVideoURL: pairedVideoURL,
            isDeferredProxy: isDeferredProxy,
            metadataSnapshot: metadataSnapshot
        )
        return result.saved
    }

    /// PHSAVE1025: stage only. The caller releases the shutter as soon as this
    /// returns and commits the handle afterwards, off the capture path.
    func stagePhotoToLibrary(
        _ data: Data,
        pairedVideoURL: URL?,
        isDeferredProxy: Bool,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) throws -> PhotoSaveHandle {
        let pending = try stagePendingPhoto(
            data: data,
            pairedVideoURL: pairedVideoURL,
            isDeferredProxy: isDeferredProxy,
            metadataSnapshot: metadataSnapshot
        )
        return PhotoSaveHandle(
            id: pending.job.id,
            directory: pending.directory,
            isDeferredProxy: isDeferredProxy
        )
    }

    /// STAMPBG1101: draws the shutter-time stamp into the staged payload, after the shutter is free
    /// and before `commitPhotoSave`. The file is replaced atomically; if this fails or the app ends
    /// first, the photo is still saved, without the stamp.
    func stampStagedPhoto(_ handle: PhotoSaveHandle, fields: [String: String]) {
        guard !handle.isDeferredProxy, let job = PendingPhotoLibraryMediaStore.load(handle.directory) else { return }
        let url = handle.directory.appendingPathComponent(job.payloadFilename)
        let started = ProcessInfo.processInfo.systemUptime
        guard let data = try? Data(contentsOf: url),
              let stamped = CameraFilmStampEncoder.stamped(data, fields: fields,
                                                           context: CameraGPUResources.context(.background)),
              (try? stamped.write(to: url, options: .atomic)) != nil else {
            CameraDiagnostics.shared.record("photo_stamp_skipped", fields: ["id": job.id])
            return
        }
        CameraDiagnostics.shared.record("photo_stamp_drawn", fields: [
            "where": "before_commit", "id": job.id,
            "milliseconds": String(Int((ProcessInfo.processInfo.systemUptime - started) * 1_000))])
    }

    /// Commit a handle produced by `stagePhotoToLibrary`.
    ///
    /// Failure is not data loss: the staged payload and its journal stay on
    /// disk and `retryPendingPhotoLibraryMedia` will pick them up. The thrown
    /// error only tells the caller that the asset is not in Photos *yet*.
    func commitPhotoSave(_ handle: PhotoSaveHandle) async throws -> String {
        guard let job = PendingPhotoLibraryMediaStore.load(handle.directory) else {
            throw CaptureError.saveFailed("The staged photo payload could not be read.")
        }
        let staged = StagedPhotoLibraryMedia(job: job, directory: handle.directory)
        let status = await requestPhotoLibraryAuthorizationIfNeeded()
        try Task.checkCancellation()
        guard status == .authorized || status == .limited else {
            recordPendingPhotoLibraryMedia(staged, reason: "authorization_\(status.rawValue)")
            throw CaptureError.saveFailed("Photo library access is required to finish saving.")
        }
        let commitStarted = ProcessInfo.processInfo.systemUptime
        do {
            let identifier = try await savePendingPhotoLibraryMedia(job, directory: handle.directory)
            let payloadBytes = (try? FileManager.default.attributesOfItem(
                atPath: handle.directory.appendingPathComponent(job.payloadFilename).path
            )[.size] as? Int) ?? 0
            PendingPhotoLibraryMediaStore.remove(handle.directory)
            ProductUsage.saved("save_photo", seconds: ProcessInfo.processInfo.systemUptime - commitStarted,
                               bytes: Int64(payloadBytes))   // PHG1208A01
            CameraDiagnostics.shared.record("photo_library_save_completed", fields: [
                "id": job.id, "asset_identifier": identifier,
                "payload_bytes": String(payloadBytes),
                "commit_milliseconds": String((ProcessInfo.processInfo.systemUptime - commitStarted) * 1_000),
                "deferred": "true"
            ])
            return identifier
        } catch {
            recordPendingPhotoLibraryMedia(staged, reason: "deferred_commit_failed")
            throw error
        }
    }

    func savePhotoToLibraryWithIdentifier(
        _ data: Data,
        pairedVideoURL: URL?,
        isDeferredProxy: Bool,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws -> (saved: Bool, identifier: String?) {
        let savingStarted = ProcessInfo.processInfo.systemUptime
        let pending = try stagePendingPhoto(
            data: data,
            pairedVideoURL: pairedVideoURL,
            isDeferredProxy: isDeferredProxy,
            metadataSnapshot: metadataSnapshot
        )
        let stagingMilliseconds = (ProcessInfo.processInfo.systemUptime - savingStarted) * 1_000
        let status = await requestPhotoLibraryAuthorizationIfNeeded()
        try Task.checkCancellation()
        guard status == .authorized || status == .limited else {
            recordPendingPhotoLibraryMedia(pending, reason: "authorization_\(status.rawValue)")
            return (false, nil)
        }
        let identifier: String
        // PHSAVE1025: staging and the Photos transaction are separate costs.
        // `total_milliseconds` alone cannot tell a slow disk write from a slow
        // `performChanges`, so the commit window is measured on its own.
        let commitStarted = ProcessInfo.processInfo.systemUptime
        do {
            identifier = try await savePendingPhotoLibraryMedia(
                pending.job,
                directory: pending.directory
            )
            PendingPhotoLibraryMediaStore.remove(pending.directory)
        } catch {
            recordPendingPhotoLibraryMedia(pending, reason: "save_failed")
            throw error
        }
        let commitMilliseconds = (ProcessInfo.processInfo.systemUptime - commitStarted) * 1_000
        ProductUsage.saved("save_photo", seconds: ProcessInfo.processInfo.systemUptime - savingStarted,
                           bytes: Int64(data.count))   // PHG1208A01
        CameraDiagnostics.shared.record("photo_library_save_completed", fields: [
            "id": pending.job.id, "asset_identifier": identifier,
            "payload_bytes": String(data.count), "staging_milliseconds": String(stagingMilliseconds),
            "commit_milliseconds": String(commitMilliseconds),
            "total_milliseconds": String((ProcessInfo.processInfo.systemUptime - savingStarted) * 1_000)
        ])
        return (true, identifier)
    }

    func saveVideoToLibrary(
        _ url: URL,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws -> Bool {
        let savedURL = await SaveFormatConverter.videoForSaving(url, format: metadataSnapshot?.saveFormat)
        defer { if savedURL != url { try? FileManager.default.removeItem(at: savedURL) } }
        let pending = try stagePendingVideo(url: savedURL, metadataSnapshot: metadataSnapshot)
        let status = await requestPhotoLibraryAuthorizationIfNeeded()
        guard status == .authorized || status == .limited else {
            recordPendingPhotoLibraryMedia(pending, reason: "authorization_\(status.rawValue)")
            return false
        }
        do {
            _ = try await savePendingPhotoLibraryMedia(
                pending.job,
                directory: pending.directory
            )
            PendingPhotoLibraryMediaStore.remove(pending.directory)
        } catch {
            recordPendingPhotoLibraryMedia(pending, reason: "save_failed")
            throw error
        }
        return true
    }

    private struct StagedPhotoLibraryMedia: Sendable {
        let job: PendingPhotoLibraryMedia
        let directory: URL
    }

    /// Import the native original and its derivative in one Photos transaction.
    /// Each keeps its own durable payload, filename and recovery journal.
    func savePhotoPairToLibrary(
        original: Data, processed: Data, pairedVideoURL: URL?,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws -> [(saved: Bool, identifier: String?)] {
        let started = ProcessInfo.processInfo.systemUptime
        var pending: [StagedPhotoLibraryMedia] = []
        do {
            pending.append(try stagePendingPhoto(data: original, pairedVideoURL: nil,
                isDeferredProxy: false, metadataSnapshot: metadataSnapshot))
            pending.append(try stagePendingPhoto(data: processed, pairedVideoURL: pairedVideoURL,
                isDeferredProxy: false, metadataSnapshot: metadataSnapshot))
        } catch {
            for item in pending { recordPendingPhotoLibraryMedia(item, reason: "pair_staging_failed") }
            throw error
        }
        let status = await requestPhotoLibraryAuthorizationIfNeeded()
        try Task.checkCancellation()
        guard status == .authorized || status == .limited else {
            for item in pending { recordPendingPhotoLibraryMedia(item, reason: "authorization_\(status.rawValue)") }
            return pending.map { _ in (false, nil) }
        }
        var identifiers: [String: String]
        do {
            identifiers = try await savePendingPhotoLibraryMediaBatch(pending)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // A rejected batch must not prevent a valid native original from
            // being saved. Retry the same journal identities individually.
            identifiers = [:]
            var firstError: Error?
            for item in pending {
                do {
                    identifiers[item.job.id] = try await savePendingPhotoLibraryMedia(item.job, directory: item.directory)
                    PendingPhotoLibraryMediaStore.remove(item.directory)
                } catch {
                    recordPendingPhotoLibraryMedia(item, reason: "save_failed")
                    firstError = firstError ?? error
                }
            }
            // Report per-item results when at least one item was saved.
            if let firstError, identifiers.isEmpty { throw firstError }
        }
        let results = pending.map { item -> (saved: Bool, identifier: String?) in
            let identifier = identifiers[item.job.id]
            if identifier != nil { PendingPhotoLibraryMediaStore.remove(item.directory) }
            return (identifier != nil, identifier)
        }
        CameraDiagnostics.shared.record("photo_library_pair_save_completed", fields: [
            "asset_count": String(identifiers.count),
            "total_milliseconds": String((ProcessInfo.processInfo.systemUptime - started) * 1_000)
        ])
        return results
    }

    /// Opt-in physical Photos failure/replay fixture. It touches only its two
    /// new journals and assets, without starting a camera or draining old jobs.
    func photoPairRecoveryAcceptance(original: Data) async throws -> [String: String] {
        #if SHOTGUIDE_RECORDING_ACCEPTANCE
        guard LaunchArguments.has(.uiTestNoPreferencePersistence),
              ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_PHOTO_BATCH_RECOVERY"] == "1",
              [.authorized, .limited].contains(PHPhotoLibrary.authorizationStatus(for: .readWrite)) else {
            throw CaptureError.unsupported("Explicit photo-pair recovery acceptance is required")
        }
        let snapshot = CaptureMetadataSnapshot.current(location: nil,
            mediaFields: ["request_id": "PHFAST1006-recovery"])
        let invalid = Data("PHFAST1006-invalid-photo-fixture".utf8)
        let first = try stagePendingPhoto(data: original, pairedVideoURL: nil,
            isDeferredProxy: false, metadataSnapshot: snapshot)
        let second = try stagePendingPhoto(data: invalid, pairedVideoURL: nil,
            isDeferredProxy: false, metadataSnapshot: snapshot)
        var batchWasRejected = false
        do {
            _ = try await savePendingPhotoLibraryMediaBatch([first, second])
        } catch { batchWasRejected = true }
        guard batchWasRejected,
              FileManager.default.fileExists(atPath: first.directory.appendingPathComponent(first.job.payloadFilename).path),
              FileManager.default.fileExists(atPath: second.directory.appendingPathComponent(second.job.payloadFilename).path) else {
            throw CaptureError.saveFailed("Invalid batch was accepted or lost a durable original")
        }
        let firstID = try await savePendingPhotoLibraryMedia(first.job, directory: first.directory)
        var invalidWasRejected = false
        do { _ = try await savePendingPhotoLibraryMedia(second.job, directory: second.directory) }
        catch { invalidWasRejected = true }
        guard invalidWasRejected else { throw CaptureError.saveFailed("Invalid fixture was not rejected") }
        try original.write(to: second.directory.appendingPathComponent(second.job.payloadFilename), options: .atomic)
        async let resumeImport = savePendingPhotoLibraryMediaBatch([first, second])
        async let concurrentReplay = savePendingPhotoLibraryMediaBatch([first, second])
        let (resumed, replayed) = try await (resumeImport, concurrentReplay)
        guard resumed == replayed, resumed[first.job.id] == firstID,
              let secondID = resumed[second.job.id], secondID != firstID else {
            throw CaptureError.saveFailed("Checkpoint replay duplicated a photo")
        }
        PendingPhotoLibraryMediaStore.remove(first.directory)
        PendingPhotoLibraryMediaStore.remove(second.directory)
        return ["batch_rejected": "true", "durable_files_after_failure": "true",
            "individual_invalid_rejected": "true", "checkpoint_replay_same_identifiers": "true",
            "concurrent_replay_same_identifiers": "true",
            "original_identifier": firstID, "processed_identifier": secondID, "photos_deleted": "false"]
        #else
        throw CaptureError.unsupported("Photo-pair recovery acceptance is unavailable")
        #endif
    }

    private func stagePendingPhoto(
        data: Data,
        pairedVideoURL: URL?,
        isDeferredProxy: Bool,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) throws -> StagedPhotoLibraryMedia {
        let id = UUID().uuidString
        let directory = try PendingPhotoLibraryMediaStore.root()
            .appendingPathComponent(id, isDirectory: true)
        let data = isDeferredProxy || pairedVideoURL != nil
            ? data : SaveFormatConverter.photoForSaving(data, format: metadataSnapshot?.saveFormat)
        let fileExtension = PendingPhotoLibraryMediaStore.photoFileExtension(for: data)
        let payloadFilename = "media.\(fileExtension)"
        let pairedFilename = pairedVideoURL == nil ? nil : "paired.mov"
        let job = PendingPhotoLibraryMedia(
            id: id,
            kind: .photo,
            payloadFilename: payloadFilename,
            pairedVideoFilename: pairedFilename,
            originalFilename: PendingLibraryName.make(
                metadataSnapshot, kind: pairedVideoURL == nil ? "Photo" : "LivePhoto", ext: fileExtension, unique: id
            ),
            isDeferredProxy: isDeferredProxy,
            metadataSnapshot: metadataSnapshot
        )
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            try data.write(
                to: directory.appendingPathComponent(payloadFilename),
                options: .atomic
            )
            if let pairedVideoURL, let pairedFilename {
                try FileManager.default.copyItem(
                    at: pairedVideoURL,
                    to: directory.appendingPathComponent(pairedFilename)
                )
            }
            try PendingPhotoLibraryMediaStore.write(job, to: directory)
            return StagedPhotoLibraryMedia(job: job, directory: directory)
        } catch {
            PendingPhotoLibraryMediaStore.remove(directory)
            throw error
        }
    }

    private func stagePendingVideo(
        url: URL,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) throws -> StagedPhotoLibraryMedia {
        let id = UUID().uuidString
        let directory = try PendingPhotoLibraryMediaStore.root()
            .appendingPathComponent(id, isDirectory: true)
        let extensionName = url.pathExtension.isEmpty ? "mov" : url.pathExtension
        let payloadFilename = "media.\(extensionName)"
        let job = PendingPhotoLibraryMedia(
            id: id,
            kind: .video,
            payloadFilename: payloadFilename,
            pairedVideoFilename: nil,
            originalFilename: PendingLibraryName.make(metadataSnapshot, kind: "Video", ext: extensionName, unique: id),
            isDeferredProxy: false,
            metadataSnapshot: metadataSnapshot
        )
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            try FileManager.default.copyItem(
                at: url,
                to: directory.appendingPathComponent(payloadFilename)
            )
            try PendingPhotoLibraryMediaStore.write(job, to: directory)
            return StagedPhotoLibraryMedia(job: job, directory: directory)
        } catch {
            PendingPhotoLibraryMediaStore.remove(directory)
            throw error
        }
    }

    private func savePendingPhotoLibraryMedia(
        _ job: PendingPhotoLibraryMedia,
        directory: URL
    ) async throws -> String {
        let identifiers = try await savePendingPhotoLibraryMediaBatch([
            StagedPhotoLibraryMedia(job: job, directory: directory)
        ])
        guard let identifier = identifiers[job.id] else {
            throw CaptureError.saveFailed("The Photos save result for the media could not be verified.")
        }
        return identifier
    }

    private func savePendingPhotoLibraryMediaBatch(
        _ items: [StagedPhotoLibraryMedia]
    ) async throws -> [String: String] {
        while photoLibraryImportInProgress {
            await withCheckedContinuation { photoLibraryImportWaiters.append($0) }
            try Task.checkCancellation()
        }
        photoLibraryImportInProgress = true
        defer {
            photoLibraryImportInProgress = false
            let waiters = photoLibraryImportWaiters
            photoLibraryImportWaiters.removeAll(keepingCapacity: true)
            for waiter in waiters { waiter.resume() }
        }
        try Task.checkCancellation()
        var identifiers: [String: String] = [:]
        var unresolved: [StagedPhotoLibraryMedia] = []
        for item in items {
            // Newly committed Photos assets can be fetched by ID before the
            // creation-date/filename query catches up. Reuse the exact readback
            // result for concurrent retries; bound it to the last 256 jobs.
            if let recent = recentPhotoLibraryImports[item.job.id],
               PHAsset.fetchAssets(withLocalIdentifiers: [recent], options: nil).firstObject != nil {
                identifiers[item.job.id] = recent
            } else if let existing = existingPhotoLibraryIdentifier(
                originalFilename: item.job.originalFilename, capturedAt: item.job.metadataSnapshot?.capturedAt
            ) {
                identifiers[item.job.id] = existing
            } else {
                guard FileManager.default.fileExists(atPath: item.directory.appendingPathComponent(item.job.payloadFilename).path) else {
                    throw CaptureError.saveFailed("The pending media original could not be read.")
                }
                unresolved.append(item)
            }
        }
        guard !unresolved.isEmpty else {
            await BokkiCreatorStore.saved(Array(identifiers.values))
            return identifiers
        }
        var mutationError: Error?
        try await PHPhotoLibrary.shared().performChanges {
            for item in unresolved {
                let job = item.job
                let directory = item.directory
                let payloadURL = directory.appendingPathComponent(job.payloadFilename)
                let request = PHAssetCreationRequest.forAsset()
                request.creationDate = job.metadataSnapshot?.capturedAt
                request.location = job.metadataSnapshot?.photoLibraryLocation
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = job.originalFilename
                if job.kind == .video {
                    options.shouldMoveFile = false
                    request.addResource(with: .video, fileURL: payloadURL, options: options)
                } else {
                    // The immutable encoded file is already durably staged. Let
                    // Photos import it directly without another full-size heap copy.
                    // Keep it until success so pending-media recovery remains valid.
                    options.shouldMoveFile = false
                    request.addResource(
                        with: job.isDeferredProxy ? .photoProxy : .photo,
                        fileURL: payloadURL,
                        options: options
                    )
                }
                if let pairedVideoFilename = job.pairedVideoFilename {
                    let pairedURL = directory.appendingPathComponent(pairedVideoFilename)
                    let pairedOptions = PHAssetResourceCreationOptions()
                    pairedOptions.originalFilename = pairedVideoFilename
                    pairedOptions.shouldMoveFile = false
                    request.addResource(with: .pairedVideo, fileURL: pairedURL, options: pairedOptions)
                }
                guard let placeholder = request.placeholderForCreatedAsset else {
                    mutationError = CaptureError.saveFailed("The media asset identifier could not be created.")
                    return
                }
                identifiers[job.id] = placeholder.localIdentifier
            }
        }
        if let mutationError { throw mutationError }
        for item in unresolved {
            guard let identifier = identifiers[item.job.id],
                  PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject != nil else {
                throw CaptureError.saveFailed("The Photos save result for the media could not be verified.")
            }
            if recentPhotoLibraryImports[item.job.id] == nil {
                recentPhotoLibraryImportOrder.append(item.job.id)
            }
            recentPhotoLibraryImports[item.job.id] = identifier
        }
        while recentPhotoLibraryImportOrder.count > 256 {
            recentPhotoLibraryImports.removeValue(forKey: recentPhotoLibraryImportOrder.removeFirst())
        }
        await BokkiCreatorStore.saved(Array(identifiers.values))
        CameraPerformanceProbe.shared.saved(Array(identifiers.values))
        return identifiers
    }

    private func requestPhotoLibraryAuthorizationIfNeeded() async -> PHAuthorizationStatus {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard current == .notDetermined else { return current }
        return await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                continuation.resume(returning: status)
            }
        }
    }

    func resumeAuthorizedPhotoLibraryRecovery() async {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return }
        await retryPendingPhotoLibraryMedia()
    }

    private func retryPendingPhotoLibraryMedia() async {
        guard !isRetryingPendingPhotoLibraryMedia else { return }
        isRetryingPendingPhotoLibraryMedia = true
        defer { isRetryingPendingPhotoLibraryMedia = false }
        let status = await requestPhotoLibraryAuthorizationIfNeeded()
        guard status == .authorized || status == .limited else { return }
        for directory in PendingPhotoLibraryMediaStore.pendingDirectories() {
            guard let job = PendingPhotoLibraryMediaStore.load(directory) else {
                CameraDiagnostics.shared.record("photo_library_pending_invalid", fields: [
                    "directory": directory.lastPathComponent
                ])
                continue
            }
            do {
                _ = try await savePendingPhotoLibraryMedia(
                    job,
                    directory: directory
                )
                PendingPhotoLibraryMediaStore.remove(directory)
                CameraDiagnostics.shared.record("photo_library_pending_completed", fields: [
                    "kind": job.kind.rawValue,
                    "id": job.id
                ])
            } catch {
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "photo_library_pending_retry_failed",
                    fields: ["kind": job.kind.rawValue, "id": job.id]
                )
            }
        }
    }

    private func existingPhotoLibraryIdentifier(
        originalFilename: String,
        capturedAt: Date?
    ) -> String? {
        if LaunchArguments.creatorFilterProbe { return nil }
        let options = PHFetchOptions()
        if let capturedAt {
            options.predicate = NSPredicate(
                format: "creationDate >= %@ AND creationDate <= %@",
                capturedAt.addingTimeInterval(-1) as NSDate,
                capturedAt.addingTimeInterval(1) as NSDate
            )
        } else {
            // Without a capture time, only the newest assets can be the one just saved.
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.fetchLimit = 200
        }
        let assets = PHAsset.fetchAssets(with: options)
        var identifier: String?
        assets.enumerateObjects { asset, _, stop in
            guard PHAssetResource.assetResources(for: asset).contains(where: {
                $0.originalFilename == originalFilename
            }) else { return }
            identifier = asset.localIdentifier
            stop.pointee = true
        }
        return identifier
    }

    private func recordPendingPhotoLibraryMedia(
        _ staged: StagedPhotoLibraryMedia,
        reason: String
    ) {
        CameraDiagnostics.shared.record("photo_library_media_pending", fields: [
            "kind": staged.job.kind.rawValue,
            "id": staged.job.id,
            "directory": staged.directory.path,
            "reason": reason
        ])
    }

}


struct CaptureSaveFormat: Codable, Equatable, Sendable {
    var container: CaptureVideoContainer = .mov
    var photoAsPNG = false
}

/// SAVEFMT1030: save-time file format. Capture and the processing pipeline stay HEIC/JPEG and
/// QuickTime; the finished file is converted just before it is staged for Photos. Any failure
/// keeps the original file so a conversion problem can never lose a take.
enum SaveFormatConverter {
    private static let choice = NSLock()
    nonisolated(unsafe) private static var current = CaptureSaveFormat()

    static func update(from settings: ShotGuideCaptureSettings) {
        choice.lock(); defer { choice.unlock() }
        // ProRes cannot live in MP4.
        let container: CaptureVideoContainer = settings.videoCodec == .proRes422 ? .mov : settings.videoContainer
        current = CaptureSaveFormat(container: container, photoAsPNG: settings.savesPhotoAsPNG)
    }

    /// The format chosen now; a capture keeps it in its metadata snapshot (SAVEFMT1126).
    static var currentFormat: CaptureSaveFormat {
        choice.lock(); defer { choice.unlock() }
        return current
    }

    /// Returns an MP4 copy of a finished movie when MP4 is selected, otherwise `url` unchanged.
    static func videoForSaving(_ url: URL, format: CaptureSaveFormat? = nil) async -> URL {
        guard (format ?? currentFormat).container == .mp4, url.pathExtension.lowercased() == "mov" else { return url }
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent(url.deletingPathExtension().lastPathComponent + "-" + UUID().uuidString)
            .appendingPathExtension("mp4")
        do {
            guard let exporter = AVAssetExportSession(
                asset: AVURLAsset(url: url), presetName: AVAssetExportPresetPassthrough
            ) else { throw CaptureError.saveFailed("MP4 export could not start.") }
            try await exporter.export(to: output, as: .mp4)
            CameraDiagnostics.shared.record("save_format_video_converted", fields: ["container": "mp4"])
            return output
        } catch {
            try? FileManager.default.removeItem(at: output)
            CameraDiagnostics.shared.record("save_format_video_kept_mov", fields: [
                "reason": error.localizedDescription
            ])
            return url
        }
    }

    /// Returns PNG data for a processed still when PNG is selected, otherwise `data` unchanged.
    static func photoForSaving(_ data: Data, format: CaptureSaveFormat? = nil) -> Data {
        guard (format ?? currentFormat).photoAsPNG,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let identifier = CGImageSourceGetType(source),
              let type = UTType(identifier as String),
              type.conforms(to: .heic) || type.conforms(to: .jpeg),
              CGImageSourceGetCount(source) == 1 else { return data }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output, UTType.png.identifier as CFString, 1, nil
        ) else { return data }
        CGImageDestinationAddImageFromSource(destination, source, 0, nil)
        guard CGImageDestinationFinalize(destination), output.length > 0 else {
            CameraDiagnostics.shared.record("save_format_photo_kept_original", fields: [:])
            return data
        }
        CameraDiagnostics.shared.record("save_format_photo_converted", fields: ["format": "png"])
        return output as Data
    }
}


/// FILENAME1031: names for media saved through the pending-import path — capture date, time and milliseconds,
/// then what it is (`Photo`, `LivePhoto`, `Video`, plus `Horizon` when levelled). The name is stored in the
/// pending job, so a retry reuses it.
enum PendingLibraryName {
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd_HHmmss_SSS"
        return formatter
    }()

    /// AUDIT1113 A3: `unique` is the pending job's own ID. Two files of one shot (original and processed photo,
    /// the two clips of a Multi Camera take) share the capture time and the kind, so they had the same name; a
    /// retry then found the first one in Photos by name, took the second for saved and removed its only copy.
    static func make(_ snapshot: CaptureMetadataSnapshot?, kind: String, ext: String, unique: String? = nil) -> String {
        var parts = [formatter.string(from: snapshot?.capturedAt ?? Date()), kind]
        if snapshot?.mediaFields["horizon"] == "1", kind != "Video" { parts.append("Horizon") }
        if let unique {
            // PHOTOLOSS1118: 8 characters, not 4 — a plain burst's frames share the snapshot's capture
            // time, and 4 hex characters (65,536 values) let two frames of one burst collide.
            let tag = unique.filter { $0.isLetter || $0.isNumber }.prefix(8)
            if !tag.isEmpty { parts.append(String(tag)) }
        }
        return parts.joined(separator: "_") + ".\(ext)"
    }
}
