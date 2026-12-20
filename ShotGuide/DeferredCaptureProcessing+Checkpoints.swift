import CameraUI
@preconcurrency import AVFoundation
import CameraContracts
import CameraCore
import CameraMediaProcessing
import CameraQualityCore
import DeviceHealthKit
import Darwin
import Metal
import CoreGraphics
import Foundation
import LUTKit
import Photos
import UIKit

// REFSPLIT2-1112: members of DeferredCaptureProcessing, moved out of DeferredCaptureProcessing.swift unchanged.

extension DeferredCaptureProcessing {
    func saveInputStage(
        _ sourceURL: URL,
        key: String,
        kind: MediaKind,
        job initialJob: DeferredCaptureJob
    ) async throws -> DeferredCaptureJob {
        guard fileManager.fileExists(atPath: sourceURL.path) else {
            throw ProcessingError.missingInput(sourceURL)
        }
        let updates = try await saveArtifacts([sourceURL], kind: kind, job: initialJob)
        // REVIEW1130 S5: merged into the journal as it is after the save, not the snapshot from before it.
        return try checkpointPhotoSave(updates, into: initialJob) { $0.completedOutputs[key] = sourceURL }
    }

    func checkpointInputStage(
        _ sourceURL: URL,
        key: String,
        kind: MediaKind,
        job initialJob: DeferredCaptureJob
    ) throws -> DeferredCaptureJob {
        guard fileManager.fileExists(atPath: sourceURL.path) else {
            throw ProcessingError.missingInput(sourceURL)
        }
        let fileExtension: String = switch kind {
        case .video: "mov"
        case .audio: "wav"
        }
        return try checkpointGeneratedStage(
            sourceURL,
            key: key,
            expectedURL: stageURL(
                job: initialJob,
                key: key,
                fileExtension: fileExtension
            ),
            job: initialJob
        ).job
    }

    func reusableOrSaveGenerated(
        _ sourceURL: URL,
        key: String,
        expectedURL: URL,
        job: DeferredCaptureJob
    ) async throws -> (job: DeferredCaptureJob, url: URL) {
        try checkpointGeneratedStage(
            sourceURL,
            key: key,
            expectedURL: expectedURL,
            job: job
        )
    }

    func reusableCheckpoint(
        job initialJob: DeferredCaptureJob,
        key: String,
        expectedURL: URL
    ) async throws -> (job: DeferredCaptureJob, url: URL)? {
        let candidates = [initialJob.completedOutputs[key], expectedURL].compactMap { $0 }
        var seen = Set<URL>()
        for candidate in candidates where seen.insert(candidate).inserted {
            guard fileManager.fileExists(atPath: candidate.path) else { continue }
            guard await usableVideo(at: candidate) else {
                if candidate == expectedURL {
                    try? fileManager.removeItem(at: candidate)
                }
                continue
            }
            if candidate != expectedURL,
               fileManager.fileExists(atPath: expectedURL.path) {
                let expectedIsUsable = await usableVideo(at: expectedURL)
                if !expectedIsUsable {
                    try? fileManager.removeItem(at: expectedURL)
                }
            }
            let stableURL = try copyGenerated(from: candidate, to: expectedURL)
            var job = initialJob
            if job.completedOutputs[key] != stableURL {
                job.completedOutputs[key] = stableURL
                try writeJournal(job)
            }
            return (job, stableURL)
        }
        return nil
    }

    func checkpointGeneratedStage(
        _ generatedURL: URL,
        key: String,
        expectedURL: URL,
        job initialJob: DeferredCaptureJob
    ) throws -> (job: DeferredCaptureJob, url: URL) {
        let stableURL = try copyGenerated(from: generatedURL, to: expectedURL)
        var job = initialJob
        job.completedOutputs[key] = stableURL
        job.lastError = nil
        try writeJournal(job)
        return (job, stableURL)
    }

    func reusableVideoOutput(
        job: DeferredCaptureJob,
        key: String,
        expectedURL: URL
    ) async throws -> (job: DeferredCaptureJob, url: URL)? {
        let candidates = [job.completedOutputs[key], expectedURL].compactMap { $0 }
        var seen = Set<URL>()
        for candidate in candidates where seen.insert(candidate).inserted {
            guard fileManager.fileExists(atPath: candidate.path) else { continue }
            guard await usableVideo(at: candidate) else {
                if candidate == expectedURL {
                    try? fileManager.removeItem(at: candidate)
                }
                continue
            }
            if candidate != expectedURL,
               fileManager.fileExists(atPath: expectedURL.path) {
                let expectedIsUsable = await usableVideo(at: expectedURL)
                if !expectedIsUsable {
                    try? fileManager.removeItem(at: expectedURL)
                }
            }
            return try checkpointGeneratedStage(
                candidate,
                key: key,
                expectedURL: expectedURL,
                job: job
            )
        }
        return nil
    }

    func saveArtifacts(
        _ urls: [URL],
        kind: MediaKind,
        job: DeferredCaptureJob,
        originalIdentities: [String: URL] = [:],
        naming: LibraryNaming = .processed(index: 0)
    ) async throws -> [String: String] {
        var updates: [String: String] = [:]
        var pending: [(url: URL, identity: URL, date: Date, filename: String)] = []
        var seenPaths = Set<String>()
        for url in urls {
            let identity = originalIdentities[url.path] ?? url
            guard seenPaths.insert(identity.path).inserted else { continue }
            try Task.checkCancellation()
            guard fileManager.fileExists(atPath: url.path) else {
                throw ProcessingError.missingInput(url)
            }
            if let identifier = job.photoIdentifiers[identity.path] {
                // REVIEW1117-SAVE Q3 (user, as PHOTODEL1116 for photos): an identifier this job recorded was saved;
                // if Photos no longer has it the user deleted it there, so it is done and not saved again.
                updates[identity.path] = identifier
                continue
            }
            let filename = readableLibraryFilename(
                for: identity, job: job, naming: naming, position: seenPaths.count - 1
            )
            // FILENAME1031: a take saved before the readable names keeps its old (hash) name in Photos.
            if let identifier = existingPhotoIdentifier(
                filename: filename,
                date: stableCreationDate(for: identity, job: job)
            ) ?? existingPhotoIdentifier(
                filename: photoLibraryFilename(for: identity),
                date: stableCreationDate(for: identity, job: job)
            ) {
                updates[identity.path] = identifier
                continue
            }
            pending.append((
                url: url,
                identity: identity,
                date: stableCreationDate(for: identity, job: job),
                filename: filename
            ))
        }
        func registerVideoOutputs(_ updates: [String: String]) async {
            if kind == .video {
                let role: String
                switch naming {
                case .original: role = job.lutBakedLive == true && job.correctedVideoURLs == nil ? "primary" : "original"
                case .processed, .gradedSide: role = "processed"
                }
                let fresh = updates.compactMap { path, identifier in
                    job.photoIdentifiers[path] == nil ? identifier : nil
                }
                await BokkiCreatorStore.saved(fresh, role: role, capturedAt: job.creatorCapturedAt)
            }
        }
        let requestedPaths = Set(seenPaths)
        if pending.isEmpty {
            guard requestedPaths.isSubset(of: Set(updates.keys)) else {
                persistPhotoUpdates(updates, into: job)
                throw ProcessingError.photoLibrarySaveIncomplete
            }
            await registerVideoOutputs(updates)
            return updates
        }
        let status = await requestPhotoLibraryAuthorizationIfNeeded()
        guard status == .authorized || status == .limited else {
            throw ProcessingError.photoLibraryPermissionRequired
        }

        var placeholders: [String: String] = [:]
        var transactionError: Error?
        // SAVEFMT1030: re-wrap finished movies as MP4 when selected; the journal keeps the .mov identity.
        var converted: [String: URL] = [:]
        if kind == .video {
            for item in pending {
                let output = await SaveFormatConverter.videoForSaving(item.url, format: job.metadataSnapshot?.saveFormat)
                if output != item.url { converted[item.identity.path] = output }
            }
        }
        defer { for url in converted.values { try? fileManager.removeItem(at: url) } }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for item in pending {
                    let request = PHAssetCreationRequest.forAsset()
                    request.creationDate = item.date
                    request.location = job.metadataSnapshot?.photoLibraryLocation
                    let options = PHAssetResourceCreationOptions()
                    let convertedURL = converted[item.identity.path]
                    options.originalFilename = convertedURL == nil
                        ? item.filename
                        : (item.filename as NSString).deletingPathExtension + ".mp4"
                    options.shouldMoveFile = false
                    request.addResource(
                        with: kind == .video ? .video : .audio,
                        fileURL: convertedURL ?? item.url,
                        options: options
                    )
                    if let identifier = request.placeholderForCreatedAsset?.localIdentifier {
                        placeholders[item.identity.path] = identifier
                    }
                }
            }
        } catch {
            transactionError = error
        }

        for item in pending {
            if let placeholder = placeholders[item.identity.path],
               photoAssetExists(placeholder) {
                updates[item.identity.path] = placeholder
            } else if let duplicate = existingPhotoIdentifier(
                filename: item.filename,
                date: item.date
            ) {
                updates[item.identity.path] = duplicate
            }
        }
        await registerVideoOutputs(updates)
        persistPhotoUpdates(updates, into: job)
        guard requestedPaths.isSubset(of: Set(updates.keys)) else {
            if let transactionError { throw transactionError }
            throw ProcessingError.photoLibrarySaveIncomplete
        }
        return updates
    }

    func existingPhotoIdentifier(
        filename: String,
        date: Date
    ) -> String? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(
            format: "creationDate >= %@ AND creationDate <= %@",
            date.addingTimeInterval(-0.5) as NSDate,
            date.addingTimeInterval(0.5) as NSDate
        )
        // SAVEFMT1030: a take saved earlier as MP4 keeps the .mov identity in the journal.
        let candidates = Set([filename, (filename as NSString).deletingPathExtension + ".mp4"])
        let assets = PHAsset.fetchAssets(with: options)
        var result: String?
        assets.enumerateObjects { asset, _, stop in
            guard result == nil else { return }
            guard PHAssetResource.assetResources(for: asset).contains(where: {
                candidates.contains($0.originalFilename)
            }) else { return }
            result = asset.localIdentifier
            stop.pointee = true
        }
        return result
    }

    func photoAssetExists(_ identifier: String) -> Bool {
        if let assetExistsOverride { return assetExistsOverride(identifier) }
        return PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).count == 1
    }

    /// SPEED11130 S5: `job` was read before the Photos transaction was awaited; another stage of the same take
    /// (for example the original save beside a render) may have checkpointed meanwhile. Only the new Photos
    /// identifiers are merged into the journal as it is now, so that progress is not written back to the old state.
    func persistPhotoUpdates(
        _ updates: [String: String],
        into job: DeferredCaptureJob
    ) {
        guard !updates.isEmpty else { return }
        _ = try? checkpointPhotoSave(updates, into: job)
    }

    /// REVIEW1130 S5: the checkpoint a stage writes after its Photos save. The caller's `job` was read before the
    /// save was awaited, and the stages run one at a time per take (processing slot, coalesced original save), but
    /// the map preparation task, a Retry's failure record or a concurrent original save of the same take still
    /// write the journal meanwhile. So the journal as it is now is the base: the caller's identifiers (identifiers
    /// are only ever added) and the new ones are merged into it, and `apply` sets only the fields this stage owns.
    /// The merged job is returned so the caller carries on from what is on disk.
    @discardableResult
    func checkpointPhotoSave(
        _ updates: [String: String],
        into job: DeferredCaptureJob,
        apply: (inout DeferredCaptureJob) -> Void = { _ in }
    ) throws -> DeferredCaptureJob {
        var checkpoint = job
        if let latest = try? loadJob(at: journalURL(for: job)), latest.id == job.id {
            checkpoint = latest
            checkpoint.photoIdentifiers.merge(job.photoIdentifiers) { current, _ in current }
        }
        checkpoint.photoIdentifiers.merge(updates) { _, new in new }
        apply(&checkpoint)
        try writeJournal(checkpoint)
        return checkpoint
    }

    private func photoLibraryFilename(for url: URL) -> String {
        CameraCaptureController.photoLibraryOriginalFilename(for: url)
    }

    /// FILENAME1031: `20261031_142715_Horizon_LUT_VoiceClear.mov` — capture date and time, then what was
    /// applied, joined by underscores; an unprocessed copy is `_Original`. The name stays deterministic for
    /// a take (capture time + job settings) so a retry finds the asset it already saved; a second sensor of
    /// the same take gets `_2`.
    private func readableLibraryFilename(
        for identity: URL,
        job: DeferredCaptureJob,
        naming: LibraryNaming,
        position: Int
    ) -> String {
        let stamp = Self.libraryStampFormatter.string(from: stableCreationDate(for: identity, job: job))
        var tags: [String]
        let index: Int
        switch naming {
        case .original:
            // A single-camera Horizon take is levelled while it records; its only file is not an untouched
            // original, so it is named for what it is. "Original" marks a copy kept beside a processed one.
            let leveledLive = job.correctedVideoURLs == nil && job.metadataSnapshot?.mediaFields["horizon"] == "1"
            // SAVEHW1101: the same for a take graded while it recorded.
            // MULTILUT1103: a PiP take grades its composite; the cameras' files are originals.
            let gradedLive = job.correctedVideoURLs == nil && job.lutBakedLive && job.pipConfiguration == nil
            let processedFollows = job.correctedVideoURLs?.isEmpty == false || (job.lutCube != nil && !job.lutBakedLive)
                || job.regionalLUT != nil || job.softwareApertureFNumber != nil || job.denoise
                || job.voiceIsolation || job.hud != nil || job.slowMotion || job.timeLapse
                || job.airPodsAudioPlan != nil || job.audioPlan != nil
                || job.pipConfiguration != nil || job.dualAspectPlan != nil
                || job.independentDualAspectConfiguration != nil
            tags = (leveledLive ? ["Horizon"] : []) + (gradedLive ? ["LUT"] : []) + (processedFollows ? ["Original"] : [])
            if tags.isEmpty { tags = ["Video"] }
            index = position
        case .gradedSide(let base):
            // A composite must not share this name either (NAMECLASH1031): tagged like one, the side kept
            // the composite out of Photos. Only the steps applied to this one file are named.
            tags = job.lutCube != nil || job.regionalLUT != nil ? ["LUT"] : ["Edited"]
            index = base + position
        case .processed(let base):
            tags = []
            // NAMECLASH1031: a composite must never share an original's name — the save step reuses an asset
            // with the same name and capture time, so a PiP composite named `_Video` was matched to its
            // own back-camera original and never reached Photos.
            if job.pipConfiguration != nil { tags.append("PiP") }
            if job.dualAspectPlan != nil || job.independentDualAspectConfiguration != nil { tags.append("DualAspect") }
            if job.correctedVideoURLs?.isEmpty == false
                || (job.correctedVideoURLs == nil && job.metadataSnapshot?.mediaFields["horizon"] == "1") {
                tags.append("Horizon")
            }
            if job.lutCube != nil || job.regionalLUT != nil { tags.append("LUT") }
            if job.softwareApertureFNumber != nil { tags.append("Aperture") }
            if job.denoise { tags.append("Denoise") }
            if job.voiceIsolation { tags.append("VoiceClear") }
            if job.hud != nil { tags.append("HUD") }
            if job.airPodsAudioPlan != nil { tags.append("AirPods") }
            if job.audioPlan != nil { tags.append("AudioMix") }
            if job.slowMotion { tags.append("SlowMo") }
            if job.timeLapse { tags.append("TimeLapse") }
            if tags.isEmpty { tags = ["Edited"] }
            index = base + position
        }
        let suffix = identity.pathExtension.isEmpty ? "" : ".\(identity.pathExtension)"
        return ([stamp] + tags).joined(separator: "_") + (index > 0 ? "_\(index + 1)" : "") + suffix
    }

    func stableCreationDate(for url: URL, job: DeferredCaptureJob) -> Date {
        if let capturedAt = job.metadataSnapshot?.capturedAt {
            return capturedAt
        }
        for originalURL in job.originalVideoURLs {
            if let date = fileDate(originalURL) { return date }
        }
        return fileDate(url) ?? Date(timeIntervalSince1970: 0)
    }

    private func fileDate(_ url: URL) -> Date? {
        guard let values = try? url.resourceValues(forKeys: [
            .creationDateKey,
            .contentModificationDateKey
        ]) else { return nil }
        return values.creationDate ?? values.contentModificationDate
    }

    func checkPriorityResources() throws {
        // CRITFL1005: continue full-quality work below critical, including Low Power Mode.
        // Capture still has scheduling priority; unfinished jobs remain journaled.
        try Task.checkCancellation()
        let thermal = ProcessInfo.processInfo.thermalState
        guard !CameraProcessingActivity.shared.isCaptureActive,
              thermal != .critical,
              CameraDiagnostics.currentMemoryPressure != .critical else {
            throw ProcessingError.resourceConstrained
        }
    }

    /// OUTDEF1103: Processed has no graded camera files to fall back on, so a composite that fails
    /// leaves the originals in Photos rather than a take with no file there at all.
    func saveOriginalsAfterCompositeFailure(_ job: DeferredCaptureJob, error: Error) async {
        guard job.compositesLUTInPiP, !job.publishesOriginalsToPhotos, !Task.isCancelled,
              !(error is CancellationError), await !usesSoftwareRendererForPriority() else { return }
        if case ProcessingError.resourceConstrained? = error as? ProcessingError { return }
        guard var latest = loadNewJob(withID: job.id) else { return }
        latest.publishOriginalToPhotos = true
        do {
            try writeJournal(latest)
            _ = try await saveOriginals(jobID: job.id)
            CameraDiagnostics.shared.record("deferred_composite_failed_saving_original", fields: ["job_id": job.id.uuidString])
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "deferred_composite_failed_original_save_failed")
        }
    }

    func checkIdleResources() throws {
        try checkPriorityResources()
    }

    /// QPAUSE1031: a long export stops as soon as capture starts; its stage reruns from the last checkpoint.
    nonisolated static func yieldingToCapture<T: Sendable>(
        _ operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T?.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                while true {
                    try await Task.sleep(for: .milliseconds(200))
                    // QUEUEHOLD1102: only an export that cannot hold still has to give way and start over.
                    if CameraProcessingActivity.shared.isCaptureActive, !CompositedExportPause.hasPausableExport {
                        throw ProcessingError.resourceConstrained
                    }
                }
            }
            defer { group.cancelAll() }
            while let value = try await group.next() {
                if let value { return value }
            }
            throw CancellationError()
        }
    }

    func ensurePhotoLibraryAccess() async throws {
        let status = await requestPhotoLibraryAuthorizationIfNeeded()
        guard status == .authorized || status == .limited else {
            throw ProcessingError.photoLibraryPermissionRequired
        }
    }

    func requestPhotoLibraryAuthorizationIfNeeded() async -> PHAuthorizationStatus {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard current == .notDetermined else { return current }
        return await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                continuation.resume(returning: status)
            }
        }
    }

    func usableVideo(at url: URL) async -> Bool {
        do {
            return try await !AVURLAsset(url: url)
                .loadTracks(withMediaType: .video)
                .isEmpty
        } catch {
            return false
        }
    }

    func makeScratchDirectory(job: DeferredCaptureJob, label: String) throws -> URL {
        let directory = job.directory
            .appendingPathComponent(".scratch", isDirectory: true)
            .appendingPathComponent("\(safeComponent(label))-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// REVTOP1027: where a voice-isolated take keeps its untouched source audio. Outside the
    /// job directory, so it survives the job's cleanup.
    static func originalAudioArchiveURL(job: DeferredCaptureJob, key: String) throws -> URL {
        try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        .appendingPathComponent("ShotGuide/OriginalAudio", isDirectory: true)
        .appendingPathComponent("\(job.id.uuidString)-\(key).m4a")
    }

    func copyInput(_ sourceURL: URL, to destinationURL: URL) throws -> URL {
        guard fileManager.fileExists(atPath: sourceURL.path) else {
            throw ProcessingError.missingInput(sourceURL)
        }
        try fileManager.createDirectory(
            at: destinationURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try applyFileProtection(to: destinationURL.deletingLastPathComponent())
        try? fileManager.removeItem(at: destinationURL)
        try fileManager.copyItem(at: sourceURL, to: destinationURL)
        try applyFileProtection(to: destinationURL)
        return destinationURL
    }

    func copyGenerated(from sourceURL: URL, to destinationURL: URL) throws -> URL {
        guard fileManager.fileExists(atPath: sourceURL.path) else {
            throw ProcessingError.missingInput(sourceURL)
        }
        try fileManager.createDirectory(
            at: destinationURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try applyFileProtection(to: destinationURL.deletingLastPathComponent())
        if sourceURL.standardizedFileURL == destinationURL.standardizedFileURL {
            try applyFileProtection(to: destinationURL)
            return destinationURL
        }
        if fileManager.fileExists(atPath: destinationURL.path) {
            try applyFileProtection(to: destinationURL)
            return destinationURL
        }
        let partialURL = destinationURL.deletingLastPathComponent()
            .appendingPathComponent(".\(destinationURL.lastPathComponent).partial-\(UUID().uuidString)")
        defer { try? fileManager.removeItem(at: partialURL) }
        try fileManager.copyItem(at: sourceURL, to: partialURL)
        try applyFileProtection(to: partialURL)
        try fileManager.moveItem(at: partialURL, to: destinationURL)
        try applyFileProtection(to: destinationURL)
        return destinationURL
    }

    func applyFileProtection(to url: URL) throws {
        try journalStore.applyFileProtection(to: url)
    }

    func stageURL(job: DeferredCaptureJob, key: String, fileExtension: String) -> URL {
        job.directory
            .appendingPathComponent("DeferredOutputs", isDirectory: true)
            .appendingPathComponent("\(safeComponent(key)).\(fileExtension)")
    }

    func queueSnapshot() -> [CaptureProcessingQueueItem] {
        // LITE1103: this actor also saves originals; a queue read must not decode unchanged journals again.
        var cache: [URL: QueueJournalEntry] = [:]
        let jobs = journalURLs(named: "deferred-processing.json").compactMap { url -> DeferredCaptureJob? in
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let modified = values?.contentModificationDate, size = values?.fileSize
            if let entry = queueJournalCache[url], modified != nil, entry.modified == modified, entry.size == size {
                cache[url] = entry
                return entry.job
            }
            guard let job = try? loadJob(at: url) else { return nil }
            cache[url] = QueueJournalEntry(modified: modified, size: size, job: job)
            return job
        }
        queueJournalCache = cache
        return jobs.filter { !$0.idleCompleted }.map { queueItem(for: $0) }
    }

    func prepareQueueInventory() -> Bool {
        var succeeded = true
        for url in journalURLs(named: "photo-library-pending.json") where existingNewJournal(forLegacyURL: url) == nil {
            do { _ = try migrateLegacyJournal(at: url) }
            catch {
                succeeded = false
                CameraDiagnostics.shared.record(error: error, event: "processing_queue_migration_failed")
            }
        }
        return succeeded
    }

    func queueItem(for job: DeferredCaptureJob) -> CaptureProcessingQueueItem {
        let originalsSaved = job.originalVideoURLs.allSatisfy { job.photoIdentifiers[$0.path] != nil }
        let active = activeQueueJob == job.id || originalSaveTasks[job.id] != nil || priorityQueueJobs.contains(job.id) || compositionJobs.contains(job.id) || scheduledCompositionJobs.contains(job.id) || mapPreparationTasks[job.id] != nil
        let reason = active ? nil : (job.blockedReason ?? job.lastError)
        let waiting = reason?.contains("resourceConstrained") == true || reason?.contains("thermal") == true
        let stage = job.awaitsFinishApproval && !active ? "Waiting for Approval"
            : scheduledCompositionJobs.contains(job.id) && job.hud?.requiresMapSnapshots == true && job.mapCacheState != .ready ? "Preparing Map"
            : originalSaveTasks[job.id] != nil ? "Saving Original"
            : activeQueueJob == job.id ? activeQueueStage
            : mapPreparationTasks[job.id] != nil ? "Preparing Map"
            : scheduledCompositionJobs.contains(job.id) ? "Waiting for Background Processing"
            : reason != nil ? (waiting ? "Waiting" : Self.failureStage(job.blockedReason == Self.interruptedJobReason
                ? CaptureProcessingRetryState<UUID>.maximumAttempts   // AUDIT1113 B1: parked, no automatic retry follows
                : autoRetryAttempts.count(for: job.id))) : "Queued"
        return CaptureProcessingQueueItem(id: "video:" + job.id.uuidString, kind: "Video",
            capturedAt: job.metadataSnapshot?.capturedAt ?? job.originalVideoURLs.first.flatMap(fileDate) ?? .distantPast,
            originalsSaved: originalsSaved, stage: stage, reason: reason,
            canRetry: !active && reason != nil && !waiting, completed: false,
            progressFraction: compositionProgress[job.id],
            processingDetail: job.pipConfiguration == nil ? nil : (job.hud == nil ? "PIP composition" : "PIP + HUD composition"),
            isProcessing: activeQueueJob == job.id || originalSaveTasks[job.id] != nil || compositionJobs.contains(job.id) || mapPreparationTasks[job.id] != nil,
            canStart: !active, canDelete: !active,
            sourceCount: job.originalVideoURLs.count,
            outputFormat: job.metadataSnapshot?.mediaFields["videoCodec"]?.uppercased(),
            operations: queueOperations(for: job), storagePolicy: job.storagePolicy,
            publishesOriginalsToPhotos: job.publishesOriginalsToPhotos,
            processingStartedAt: activeQueueJob == job.id ? activeQueueStartedAt : nil)
    }

    func queueOperations(for job: DeferredCaptureJob) -> [CaptureProcessingOperation] {
        var result: [CaptureProcessingOperation] = []
        if job.pipConfiguration != nil { result.append(.init(kind: .pip)) }
        if job.hud != nil { result.append(.init(kind: .hud)) }
        if job.audioPlan != nil || job.airPodsAudioPlan != nil { result.append(.init(kind: .audioMix)) }
        if job.dualAspectPlan != nil || job.independentDualAspectConfiguration != nil { result.append(.init(kind: .dualAspect)) }
        if job.lutCube != nil && job.lutIntensity > 0 || job.regionalLUT?.hasEffect == true {
            result.append(.init(kind: .colorGrading, value: job.regionalLUT?.hasEffect == true ? nil : "\(Int((job.lutIntensity * 100).rounded()))%"))
        }
        if let fNumber = job.softwareApertureFNumber { result.append(.init(kind: .aperture, value: String(format: "f/%.1f", fNumber))) }
        if job.denoise { result.append(.init(kind: .denoise)) }
        if job.voiceIsolation { result.append(.init(kind: .voiceIsolation)) }
        if job.slowMotion { result.append(.init(kind: .slowMotion)) }
        if job.timeLapse { result.append(.init(kind: .timeLapse)) }
        return result
    }

    // QUECTL1003: dispatch one durable job; never clear Photos identifiers or render checkpoints.
    func runQueueJob(_ id: UUID, mode: CaptureProcessingQueue.RunMode) async throws -> Bool {
        guard let initial = loadNewJob(withID: id) else { return validCompletedReadback(for: id) != nil }
        guard queueItem(for: initial).canStart else { return false }
        // FINISH1105: starting it by hand from the queue is the same yes as the prompt's.
        if mode == .manual, initial.awaitsFinishApproval { _ = approveFinish(jobID: id) }
        // AUDIT1113 B1: the user's Retry/Start is the one way out of parking; an automatic retry never unparks.
        if mode == .manual { resetProcessingAttempts(initial) }
        if mode == .automaticRetry, processingIsParked(initial) {
            // RELREVIEW1124: parked jobs never render automatically, but the original save at parking may have
            // failed. `saveOriginals` returns at once when every original is already in Photos.
            if initial.publishesOriginalsToPhotos { _ = try? await saveOriginals(jobID: id) }
            return false
        }
        if mode == .automaticRetry {
            guard queueItem(for: initial).canRetry,
                  let attempt = autoRetryAttempts.reserveAttempt(for: id) else { return false }
            try await Task.sleep(for: .seconds(attempt.delaySeconds))
            try Task.checkCancellation()
        }
        if mode == .manual, initial.pipConfiguration != nil {
            scheduledCompositionJobs.insert(id)
            return await BackgroundCompositionCoordinator.startAndWait(jobID: id, enabled: initial.backgroundCompositionEnabled)
        }
        if mode == .background && !initial.backgroundCompositionEnabled { return true }
        if mode != .manual && mode != .automaticRetry && initial.blockedReason != nil { return false }
        guard priorityQueueJobs.insert(id).inserted else { return false }
        defer { priorityQueueJobs.remove(id) }
        try await acquireProcessingSlot(priority: mode != .background)
        defer { releaseProcessingSlot() }
        if validCompletedReadback(for: id) != nil { return true }
        guard let job = loadNewJob(withID: id) else { return false }
        if mode == .automaticRetry {
            guard await MainActor.run(body: { UIApplication.shared.applicationState == .active }) else { return false }
            try Task.checkCancellation()
        }
        do {
            if mode == .background || mode == .manual || mode == .automaticRetry {
                try await process(job: job)
            } else {
                let result = try await runForegroundStage(job)
                if result.job.idleCompleted { try retireCompletedJob(result.job, targets: result.targets) }
                else { startMapPreparationIfNeeded(for: result.job, sourceURLs: result.targets.map(\.url)) }
            }
            return true
        } catch {
            if !Task.isCancelled {
                persistFailure(at: journalURL(for: job), error: error)
                await publishOriginalsIfProcessingGaveUp(jobID: job.id, error: error)   // RELFIX1123
            }
            throw error
        }
    }

    nonisolated static func failureStage(_ attempts: Int) -> String {
        CaptureProcessingRetryState<UUID>.failureStage(after: attempts)
    }

    /// STORCLR1104 (user): finished and failed takes keep their working files after Photos has its copy.
    func storageCleanupSummary() async -> CaptureStorageCleanupSummary {
        var summary = CaptureStorageCleanupSummary()
        for entry in await storageCleanupEntries(adopting: false) {
            switch entry.kind {
            case .removable: summary.removableBytes += entry.bytes
            case .unsaved:
                summary.unsavedBytes += entry.bytes
                summary.unsavedCount += 1
            case .keep: break
            }
        }
        return summary
    }

    /// Removes what the summary counted. Photos is untouched. Nothing runs while the camera records.
    func cleanUpStorage(includingUnsaved: Bool) async -> Int64 {
        guard !CameraProcessingActivity.shared.isCaptureActive else { return 0 }
        // APPOPT1116: the sweep's phases are timed so its launch cost shows in the log (iPhone 11 Pro: ~2 min of one
        // core per launch). `adoptOrphanedTakesOnce` runs once per launch; the scan below reuses its result.
        let clock = ContinuousClock()
        let began = clock.now
        var removed: Int64 = await DeferredPhotoProcessing.shared.removeFinishedJobs()
        let photoJobsDone = clock.now
        _ = await adoptOrphanedTakesOnce()
        let adoptionDone = clock.now
        let entries = await storageCleanupEntries(adopting: true)
        let scanDone = clock.now
        for entry in entries
        where entry.kind == .removable || (includingUnsaved && entry.kind == .unsaved) {
            // Off the actor: a take can be several GB. A job or take that started meanwhile is left alone.
            guard !CameraProcessingActivity.shared.isCaptureActive,
                  entry.jobID.map({ !isQueueJobBusy($0) }) ?? true else { continue }
            let url = entry.url
            let deleted = await Task.detached(priority: .utility) {
                (try? FileManager.default.removeItem(at: url)) != nil
            }.value
            if deleted { removed += entry.bytes }
            // AUDIT1113 A2: nothing without a journal goes unrecorded (it could not be opened as media, or it is
            // scratch / a copy made for one save, by the age rule).
            if deleted, entry.jobID == nil {
                CameraDiagnostics.shared.record("AUDIT1113_unjournaled_item_removed", fields: [
                    "name": entry.url.lastPathComponent, "bytes": String(entry.bytes),
                    "parent": entry.url.deletingLastPathComponent().lastPathComponent,
                    "kind": entry.kind == .unsaved ? "unsaved" : "removable"])
            }
            if let id = entry.jobID, deleted {
                autoRetryAttempts.reset(id)
                journalURLsByJobID[id] = nil
            }
        }
        func milliseconds(_ duration: Duration) -> String {
            String(format: "%.0f", Double(duration.components.seconds) * 1_000
                + Double(duration.components.attoseconds) / 1e15)
        }
        CameraDiagnostics.shared.record("storage_cleanup_finished", fields: [
            "removed_bytes": String(removed), "including_unsaved": String(includingUnsaved),
            "photo_jobs_ms": milliseconds(photoJobsDone - began), "adoption_ms": milliseconds(adoptionDone - photoJobsDone),
            "scan_ms": milliseconds(scanDone - adoptionDone), "remove_ms": milliseconds(clock.now - scanDone),
            "entries": String(entries.count), "removable": String(entries.filter { $0.kind == .removable }.count),
            "unsaved": String(entries.filter { $0.kind == .unsaved }.count)
        ])
        return removed
    }

    /// STORCLR1105 (user): a take's working files go as soon as Photos has it. The short wait lets the queue and
    /// its readback finish with the journal. A take missed here, for example while recording, goes at the next launch.
    func scheduleFinishedTakeRemoval(_ job: DeferredCaptureJob) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            await self?.removeFinishedTake(job)
        }
    }

    /// Takes the job as it finished: by now the queue has retired its journal.
    private func removeFinishedTake(_ job: DeferredCaptureJob) async {
        let id = job.id
        // RELFIX1123: recording or a busy job only postpones the removal; it used to wait for the next launch.
        if job.idleCompleted, CameraProcessingActivity.shared.isCaptureActive || isQueueJobBusy(id) {
            scheduleFinishedTakeRemoval(job)
            return
        }
        guard job.idleCompleted, !job.photoIdentifiers.isEmpty,
              let root = try? appSupportShotGuideRoot(),
              job.directory.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/") else { return }
        let directory = job.directory
        let bytes = Self.storageBytes(at: directory, fileManager: fileManager)
        let deleted = await Task.detached(priority: .utility) {
            (try? FileManager.default.removeItem(at: directory)) != nil
        }.value
        guard deleted else { return }
        autoRetryAttempts.reset(id)
        journalURLsByJobID[id] = nil
        CameraDiagnostics.shared.record("finished_take_removed", fields: ["bytes": String(bytes)])
    }

    func isQueueJobBusy(_ id: UUID) -> Bool {
        activeQueueJob == id || originalSaveTasks[id] != nil || priorityQueueJobs.contains(id)
            || compositionJobs.contains(id) || scheduledCompositionJobs.contains(id) || mapPreparationTasks[id] != nil
    }

    /// DASLOW1107 (iPhone 18: a Dual Aspect + Berlin take waited 46-54 s after its crops were done):
    /// the launch sweep (STORCLR1106) runs when the camera comes to rest, which is right after Stop.
    /// It read every take's journal and summed every file's size on this actor, 53 s on that phone,
    /// and the take's own save could not get back onto the actor until it ended. The scan now runs
    /// off the actor; only the busy-job set is read here, and removal still rechecks each job.
    /// AUDIT1113 A2: only the sweep (`cleanUpStorage`, started when capture is idle) adopts. The storage panel's
    /// summary never waits for adoption; until it has run, anything it would consider counts as kept.
    private func storageCleanupEntries(adopting: Bool) async -> [CaptureStorageCleanupEntry] {
        let retained = adopting ? await adoptOrphanedTakesOnce() : []
        let assumeAdoptable = !adopting && orphanAdoption == nil
        let busy = busyQueueJobIDs()
        let store = journalStore
        return await Task.detached(priority: .utility) {
            Self.scanStorageCleanupEntries(store: store, busy: busy, retained: retained, assumeAdoptable: assumeAdoptable)
        }.value
    }

    private func busyQueueJobIDs() -> Set<UUID> {
        var ids = priorityQueueJobs.union(compositionJobs).union(scheduledCompositionJobs)
            .union(originalSaveTasks.keys).union(mapPreparationTasks.keys)
        if let activeQueueJob { ids.insert(activeQueueJob) }
        return ids
    }

    private nonisolated static func scanStorageCleanupEntries(
        store: DeferredCaptureJournalStore, busy: Set<UUID>, retained: Set<String> = [], assumeAdoptable: Bool = false
    ) -> [CaptureStorageCleanupEntry] {
        let fileManager = FileManager.default
        func loadJob(at url: URL) throws -> DeferredCaptureJob {
            let loaded = try store.readJob(at: url)
            return loaded.relocated ?? loaded.stored
        }
        guard let root = try? store.appSupportShotGuideRoot() else { return [] }
        var entries: [CaptureStorageCleanupEntry] = []
        let now = Date()
        let timer = ContinuousClock()   // APPOPT1116: where the scan spends its time (one line per scan)
        let scanBegan = timer.now
        func children(_ directory: URL) -> [URL] {
            (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        }
        func age(_ url: URL) -> TimeInterval {
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                .flatMap { $0 }.map { now.timeIntervalSince($0) } ?? 0
        }
        for take in children(root.appendingPathComponent("DualCaptures", isDirectory: true)) {
            let journal = take.appendingPathComponent("deferred-processing.json")
            let hasJournal = fileManager.fileExists(atPath: journal.path)
            let job = hasJournal ? try? loadJob(at: journal) : nil
            // AUDIT1113 A2: a marker written by this launch belongs to a Stop still in progress.
            let marker = hasJournal ? nil : Self.readTakeMarker(in: take)
            // RELFIX1123: a retired take (Photos has it) whose 30 s removal never ran goes at this sweep.
            let retired = hasJournal ? nil : Self.readRetiredTake(in: take)
            if let retired {
                let settled = now.timeIntervalSince(retired.retiredAt) >= retiredTakeRemovalDelaySeconds
                entries.append(.init(url: take, kind: settled && !busy.contains(retired.jobID) ? .removable : .keep,
                                     jobID: retired.jobID, bytes: Self.storageBytes(at: take, fileManager: fileManager)))
                continue
            }
            let kind = CaptureStorageCleanupPolicy.classify(
                hasJournal: hasJournal, journalReadable: job != nil,
                isBusy: job.map { busy.contains($0.id) } ?? (marker?.launchID == CaptureProcessingCrashGuard.currentLaunchID),
                finished: job?.idleCompleted ?? false,
                failed: job.map { $0.blockedReason != nil || $0.lastError != nil } ?? false,
                originalsInPhotos: job.map { job in job.originalVideoURLs.allSatisfy { job.photoIdentifiers[$0.path] != nil } } ?? false,
                hasPendingManifest: fileManager.fileExists(atPath: take.appendingPathComponent("photo-library-pending.json").path),
                ageSeconds: age(take), awaitsApproval: job?.awaitsFinishApproval ?? false,
                takeMarked: marker != nil, holdsCompleteMovie: retained.contains(canonicalPath(take))
                    || !hasJournal && assumeAdoptable && children(take).contains(where: isMovieFile))
            entries.append(.init(url: take, kind: kind, jobID: job?.id, bytes: Self.storageBytes(at: take, fileManager: fileManager)))
        }
        let takeCount = entries.count
        let takesDone = timer.now
        // STORCLR1106 (user: nothing should stay behind): render outputs, Dual Aspect pairs, AirPods and isolated-voice
        // audio, interrupted recordings and log uploads are copies of what a job or Photos holds. They go an hour after
        // their last write, unless a journal that has not finished still names them.
        let live = liveJournalText(root: root, store: store, loadJob: loadJob)
        let liveIndex = JournalTextIndex(live)
        let liveDone = timer.now
        // AUDIT1113 A2: what a failed Stop kept is registered by relative key ("tmp/<name>", "LUTVideos/<name>").
        let preserved = preservedRegistry()
        let looseByKey = looseRoots.flatMap { base in
            children(root.appendingPathComponent(base, isDirectory: true)).map { (base + "/" + $0.lastPathComponent, $0) }
        } + children(fileManager.temporaryDirectory).filter { !$0.lastPathComponent.hasPrefix(".") }
            .map { ("tmp/" + $0.lastPathComponent, $0) }
        for (key, url) in looseByKey {
            let named = liveIndex.contains(url.lastPathComponent)
                || url.lastPathComponent.split(separator: "-").count >= 5 && liveIndex.contains(url.lastPathComponent.prefix(36))
            let kind = CaptureStorageCleanupPolicy.classifyLoose(
                namedByLiveJournal: named, preservedAfterFailure: preserved.contains(key),
                // A recording output written by this launch is adopted (or found to be a copy) at the next one.
                holdsCompleteMovie: retained.contains(canonicalPath(url))
                    || key.hasPrefix("tmp/") && tmpRecordingStem(url.lastPathComponent) != nil
                        && (assumeAdoptable || latestModification(of: url) >= processStartDate),
                ageSeconds: age(url))
            entries.append(.init(url: url, kind: kind, jobID: nil, bytes: Self.storageBytes(at: url, fileManager: fileManager)))
        }
        let looseDone = timer.now
        // Log packages older than a day: they were made to be shared, and the share has its own copy.
        for url in children(root.appendingPathComponent("Diagnostics/Exports", isDirectory: true))
        where url.pathExtension == "jsonl" && age(url) >= 86_400 {
            entries.append(.init(url: url, kind: .removable, jobID: nil, bytes: Self.storageBytes(at: url, fileManager: fileManager)))
        }
        func milliseconds(_ duration: Duration) -> String {
            String(format: "%.0f", Double(duration.components.seconds) * 1_000
                + Double(duration.components.attoseconds) / 1e15)
        }
        CameraDiagnostics.shared.record("storage_cleanup_scan_timing", fields: [
            "takes": String(takeCount), "takes_ms": milliseconds(takesDone - scanBegan),
            "live_journals": String(live.count), "live_journal_chars": String(live.reduce(0) { $0 + $1.utf8.count }),
            "live_ms": milliseconds(liveDone - takesDone),
            "loose": String(looseByKey.count), "loose_ms": milliseconds(looseDone - liveDone),
            "total_ms": milliseconds(timer.now - scanBegan)])
        return entries
    }

    /// The journals of takes that have not finished, as text, to see whether a loose file is still one of their inputs.
    private nonisolated static func liveJournalText(
        root: URL, store: DeferredCaptureJournalStore, loadJob: (URL) throws -> DeferredCaptureJob
    ) -> [String] {
        let fileManager = FileManager.default
        var texts: [String] = []
        for url in store.journalURLs(named: "deferred-processing.json") {
            guard let job = try? loadJob(url) else {
                texts.append((try? String(contentsOf: url, encoding: .utf8)) ?? "")
                continue
            }
            if !job.idleCompleted { texts.append((try? String(contentsOf: url, encoding: .utf8)) ?? "") }
        }
        for url in store.journalURLs(named: "photo-library-pending.json") {
            texts.append((try? String(contentsOf: url, encoding: .utf8)) ?? "")
        }
        let photos = root.appendingPathComponent("DeferredPhotos", isDirectory: true)
        for job in (try? fileManager.contentsOfDirectory(at: photos, includingPropertiesForKeys: nil)) ?? [] {
            if let text = try? String(contentsOf: job.appendingPathComponent("manifest.json"), encoding: .utf8),
               !text.contains("\"stage\" : \"completed\""), !text.contains("\"stage\":\"completed\"") {
                texts.append(text)
            }
        }
        return texts
    }

    private static func storageBytes(at url: URL, fileManager: FileManager) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        func size(_ file: URL) -> Int64 {
            guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true else { return 0 }
            return Int64(values.totalFileAllocatedSize ?? 0)
        }
        guard let files = fileManager.enumerator(at: url, includingPropertiesForKeys: Array(keys)) else { return size(url) }
        return files.reduce(size(url)) { total, item in total + ((item as? URL).map(size) ?? 0) }
    }

    /// QRETRY2801: removes a queued job and its working files. Active jobs are kept.
    @discardableResult
    func deleteQueueJob(_ id: UUID) -> Bool {
        guard let job = loadNewJob(withID: id),
              activeQueueJob != id, originalSaveTasks[id] == nil, !priorityQueueJobs.contains(id), !compositionJobs.contains(id), !scheduledCompositionJobs.contains(id), mapPreparationTasks[id] == nil,
              let root = try? appSupportShotGuideRoot(),
              job.directory.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/") else { return false }
        do {
            try fileManager.removeItem(at: job.directory)
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "processing_queue_delete_failed")
            return false
        }
        autoRetryAttempts.reset(id)
        CameraDiagnostics.shared.record("processing_queue_job_deleted", fields: [
            "kind": "video", "job": id.uuidString,
            "originals_saved": String(job.originalVideoURLs.allSatisfy { job.photoIdentifiers[$0.path] != nil })
        ])
        return true
    }

    func retryQueueJob(_ id: UUID, isUserInitiated: Bool = true) async throws {
        guard let job = loadNewJob(withID: id), queueItem(for: job).canRetry else { return }
        if isUserInitiated { resetProcessingAttempts(job) }   // AUDIT1113 B1
        // processPriority reloads and checkpoints under the existing render slot.
        if job.pipConfiguration != nil && isUserInitiated {
            scheduledCompositionJobs.insert(id)
            await BackgroundCompositionCoordinator.start(jobID: id, enabled: job.backgroundCompositionEnabled)
        } else if job.pipConfiguration != nil {
            _ = await processComposition(jobID: id, progress: { _ in })
        } else {
            _ = try await processPriority(jobID: id)
            await CaptureIdleScheduler.schedule()
        }
    }

    func safeComponent(_ value: String) -> String {
        DeferredCaptureJournalPathPolicy.stageComponent(value)
    }

    func appSupportShotGuideRoot() throws -> URL {
        try journalStore.appSupportShotGuideRoot()
    }

    func journalURLs(named name: String) -> [URL] {
        journalStore.journalURLs(named: name)
    }

    func journalURL(for job: DeferredCaptureJob) -> URL {
        journalStore.journalURL(for: job)
    }

    // HKDEL1002A: protect all HUD journals, including legacy jobs with retired fields.
    nonisolated static func excludeHUDDataFromBackup(directory: URL, hud: DeferredCaptureHUD?) throws {
        try DeferredCaptureJournalStore.excludeHUDDataFromBackup(directory: directory, hud: hud)
    }

    func writeJournal(_ job: DeferredCaptureJob) throws {
        try journalStore.writeJournal(job)
        journalURLsByJobID[job.id] = journalURL(for: job)
    }

    func loadJob(at url: URL) throws -> DeferredCaptureJob {
        let loaded = try journalStore.readJob(at: url)
        guard var relocated = loaded.relocated else { return loaded.stored }
        let stored = loaded.stored
        // A Photos transaction may have completed just before the old process
        // lost its identifier checkpoint. Its filename hashes the OLD path.
        // Resolve that name before persisting the relocated journal, otherwise
        // retrying with the new path could create a duplicate original.
        for (oldURL, currentURL) in zip(stored.originalVideoURLs, relocated.originalVideoURLs)
            where relocated.photoIdentifiers[currentURL.path] == nil {
            if let identifier = existingPhotoIdentifier(filename: photoLibraryFilename(for: oldURL),
                date: stableCreationDate(for: currentURL, job: relocated)) {
                relocated.photoIdentifiers[currentURL.path] = identifier
            }
        }
        return relocated
    }

    nonisolated static func rebasedJournalData(_ data: Data, storedDirectory: URL,
                                               actualDirectory: URL) throws -> Data {
        try DeferredCaptureJournalPathPolicy.rebasedJournalData(data, storedDirectory: storedDirectory,
            actualDirectory: actualDirectory)
    }

    func loadNewJob(withID id: UUID) -> DeferredCaptureJob? {
        // LITE1103: Stop to saved waited on decoding every journal; a known job reads only its own.
        if let url = journalURLsByJobID[id], let job = try? loadJob(at: url), job.id == id { return job }
        for url in journalURLs(named: "deferred-processing.json") {
            guard let job = try? loadJob(at: url) else { continue }
            journalURLsByJobID[job.id] = url
            if job.id == id { return job }
        }
        return nil
    }

    func persistFailure(at url: URL, error: Error) {
        // QUELOG1031: keep the failure itself in the log, not only in the queue journal.
        CameraDiagnostics.shared.record(error: error, event: "deferred_job_failed", fields: [
            "journal": url.lastPathComponent,
            "error_description": String(describing: error)
        ])
        guard var job = try? loadJob(at: url) else { return }
        job.lastError = String(describing: error)
        if let processingError = error as? ProcessingError {
            switch processingError {
            case .permanent(let reason):
                job.blockedReason = reason
            default:
                break
            }
        }
        try? writeJournal(job)
    }

    /// RELFIX1123: a final-only take ("Processed only") whose render keeps failing had its original only in app
    /// storage once the automatic retries (`CaptureProcessingRetryState.maximumAttempts`) were used up or the
    /// failure was permanent. The untouched originals then go to Photos once, as a parked job's do
    /// (`saveUntouchedOriginalsBeforeParking`) and a still's do (`publishOriginalIfRetriesExhausted`). A manual
    /// Retry still renders the processed file afterwards. Call after `persistFailure`.
    func publishOriginalsIfProcessingGaveUp(jobID: UUID, error: Error) async {
        guard !Task.isCancelled, !(error is CancellationError) else { return }
        var permanent = false
        if let processingError = error as? ProcessingError {
            switch processingError {
            // A pause for capture or resources is not a failure; without Photos access the save cannot succeed.
            case .resourceConstrained, .photoLibraryPermissionRequired: return
            case .permanent: permanent = true
            default: break
            }
        }
        guard permanent || !autoRetryAttempts.canRetry(jobID),
              var job = loadNewJob(withID: jobID), !job.publishesOriginalsToPhotos,
              !job.idleCompleted, !job.awaitsFinishApproval else { return }
        var fields = ["job_id": jobID.uuidString, "permanent": String(permanent),
                      "attempts": String(autoRetryAttempts.count(for: jobID))]
        job.publishOriginalToPhotos = true
        do {
            try writeJournal(job)
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "RELFIX1123_failed_job_original_flag_write_failed",
                                            fields: fields)
            return
        }
        do {
            fields["originals_saved"] = String(try await saveOriginals(jobID: jobID).count)
        } catch {
            fields["original_save_error"] = String(describing: error)
            // STABOPT1214 (CINEMACOLOR1123 P3): roll back publishOriginalToPhotos if Photos save
            // failed so the next recovery pass retries publishing originals instead of giving up.
            if var rolledBack = loadNewJob(withID: jobID),
               rolledBack.originalVideoURLs.contains(where: { rolledBack.photoIdentifiers[$0.path] == nil }) {
                rolledBack.publishOriginalToPhotos = false
                try? writeJournal(rolledBack)
            }
        }
        CameraDiagnostics.shared.record("RELFIX1123_failed_job_original_published", fields: fields)
    }

    func existingNewJournal(forLegacyURL url: URL) -> URL? {
        journalStore.existingNewJournal(forLegacyURL: url)
    }

    func migrateLegacyJournal(at url: URL) throws -> DeferredCaptureJob {
        try journalStore.migrateLegacyJournal(at: url)
    }

    func retireLegacyJournal(at url: URL) throws {
        try journalStore.retireLegacyJournal(at: url)
    }
}
