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
    func installLifecycleObservers() {
        guard lifecycleObservers.isEmpty else { return }
        // HKBKP3001A: protect journals left by earlier builds, including completed jobs.
        for url in journalURLs(named: "deferred-processing.json") {
            do { _ = try loadJob(at: url) }
            catch { CameraDiagnostics.shared.record(error: error, event: "health_journal_backup_migration_failed") }
        }
        let center = NotificationCenter.default
        lifecycleObservers = [
            center.addObserver(forName: CameraProcessingActivity.captureDidBecomeIdle, object: nil, queue: nil) { _ in
                // RESOPT1002/QPAUSE1031: resume work that yielded to a newer take without a user action,
                // including idle compositions, through the serialized foreground pass.
                Task { @MainActor in CaptureIdleScheduler.resumePriorityWhenActive() }
            },
            center.addObserver(
                forName: UIApplication.willResignActiveNotification,
                object: nil,
                queue: nil
            ) { [weak self] _ in
                Task { await self?.cancelMapPreparationTasks() }
            },
            center.addObserver(
                forName: UIApplication.didEnterBackgroundNotification,
                object: nil,
                queue: nil
            ) { [weak self] _ in
                Task { await self?.cancelMapPreparationTasks() }
            }
        ]
    }

    nonisolated static func usesSoftwareRendererForPriority(applicationState: UIApplication.State) -> Bool {
        applicationState != .active
    }

    func usesSoftwareRendererForPriority() async -> Bool {
        await MainActor.run {
            Self.usesSoftwareRendererForPriority(
                applicationState: UIApplication.shared.applicationState
            )
        }
    }

    nonisolated static func mapCacheDirectory(for job: DeferredCaptureJob) -> URL {
        job.directory.appendingPathComponent("RideHUDMapSnapshots", isDirectory: true)
    }

    /// IP11NIGHT1101: an export's scratch copies are removed when it ends, so a process killed mid-export
    /// leaves them behind for good: 5.3 GB across old takes on iPhone 11 Pro. Nothing resumes from them,
    /// and before the first job of a launch nothing can be using them.
    private func removeAbandonedScratchOnce() {
        guard !removedAbandonedScratch else { return }
        removedAbandonedScratch = true
        guard let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("ShotGuide/DualCaptures", isDirectory: true),
              let takes = try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        // Moved aside here and deleted off the actor: several GB would hold up the first save of the launch,
        // and a job starting meanwhile makes a new `.scratch`.
        var abandoned: [URL] = []
        for take in takes {
            let scratch = take.appendingPathComponent(".scratch", isDirectory: true)
            let aside = take.appendingPathComponent(".scratch-abandoned-\(UUID().uuidString)", isDirectory: true)
            if (try? fileManager.moveItem(at: scratch, to: aside)) != nil { abandoned.append(aside) }
            let contents = (try? fileManager.contentsOfDirectory(at: take, includingPropertiesForKeys: nil)) ?? []
            abandoned += contents.filter { $0.lastPathComponent.hasPrefix(".scratch-abandoned-") && $0 != aside }
        }
        guard !abandoned.isEmpty else { return }
        Task.detached(priority: .utility) {
            for url in abandoned { try? FileManager.default.removeItem(at: url) }
        }
    }

    func acquireProcessingSlot(priority: Bool) async throws {
        removeAbandonedScratchOnce()
        if priority { priorityWaiterCount += 1 }
        defer {
            if priority { priorityWaiterCount -= 1 }
        }

        // BGMIN1101: a slot frees after a whole export, so waking 40 times a second bought nothing.
        while isBusy || (!priority && priorityWaiterCount > 0) {
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        isBusy = true
    }

    func releaseProcessingSlot() {
        isBusy = false
    }

    private func cancelMapPreparationTasks() {
        mapPreparationTasks.values.forEach { $0.cancel() }
    }

    /// REALTIME1116: `continuesAfterLeaving` reserves the job for `BackgroundCompositionCoordinator`, which the
    /// caller starts right after; the ordinary queue then leaves it alone, as it does for a PiP composition.
    func enqueue(_ initialJob: DeferredCaptureJob, continuesAfterLeaving: Bool = false) throws {
        var job = initialJob
        guard !job.originalVideoURLs.isEmpty else {
            throw ProcessingError.invalidJob("originalVideoURLs is empty")
        }
        try fileManager.createDirectory(
            at: job.directory,
            withIntermediateDirectories: true
        )
        if let plan = job.airPodsAudioPlan {
            job.airPodsAudioPlan = try plan.staged(in: job.directory)
        }
        for url in job.originalVideoURLs {
            guard fileManager.fileExists(atPath: url.path) else {
                throw ProcessingError.missingInput(url)
            }
            try applyFileProtection(to: url)
        }
        try writeJournal(job)
        // AUDIT1113 A2: the journal now owns the take; the pre-journal marker has done its job.
        Self.removeTakeMarker(in: job.directory)
        if (job.pipConfiguration != nil || continuesAfterLeaving), !job.awaitsFinishApproval {
            scheduledCompositionJobs.insert(job.id)
        }
    }

    func prepareCompositionForBackground(jobID: UUID) async -> Bool {
        guard let job = loadNewJob(withID: jobID) else { return validCompletedReadback(for: jobID) != nil }
        guard job.hud?.requiresMapSnapshots == true, job.realtimeCompositionURL == nil else { return true }
        activeQueueStage = "Preparing Map"
        reportCompositionProgress(jobID, 0.01)
        startMapPreparationIfNeeded(for: job, sourceURLs: job.processingVideoURLs)
        do { try await waitForMapPreparation(jobID: jobID); try Task.checkCancellation() } catch { return false }
        guard let current = loadNewJob(withID: jobID),
              (try? await loadMapSnapshots(for: current, sourceURLs: current.processingVideoURLs)) != nil else { return false }
        return true
    }

    func releaseScheduledComposition(jobID: UUID) {
        scheduledCompositionJobs.remove(jobID)
    }

    func restoreScheduledComposition(jobID: UUID) { scheduledCompositionJobs.insert(jobID) }

    func queueJobIsComplete(_ jobID: UUID) -> Bool {
        validCompletedReadback(for: jobID) != nil || loadNewJob(withID: jobID)?.idleCompleted == true
    }

    /// One worker owns the journal through every stage. OS expiration cancels
    /// rendering, but cannot discard raw movies or the recorded layout/HUD data.
    func processComposition(jobID: UUID, allowsGPU: Bool = false, progress: @escaping @Sendable (Double) -> Void) async -> Bool {
        let finished = await runComposition(jobID: jobID, allowsGPU: allowsGPU, progress: progress)
        guard !finished, interruptedForegroundGPUJobs.remove(jobID) != nil, !Task.isCancelled else { return finished }
        CameraDiagnostics.shared.record("deferred_gpu_interrupted_restarting_on_cpu", fields: ["job_id": jobID.uuidString])
        return await runComposition(jobID: jobID, allowsGPU: allowsGPU, progress: progress)
    }

    // Only a fresh, immutable, single-camera original can be read concurrently by
    // PhotoKit and the grade. Recovery, alternate audio and geometric edits stay serial.
    private func canOverlapGrade(_ job: DeferredCaptureJob) -> Bool {
        guard !isBusy, priorityWaiterCount == 0, !job.priorityCompleted, !job.awaitsFinishApproval,
              job.publishesOriginalsToPhotos, job.originalVideoURLs.count == 1,
              job.photoIdentifiers.isEmpty, job.completedOutputs.isEmpty, job.correctedVideoURLs == nil,
              !job.slowMotion, !job.timeLapse, !job.voiceIsolation, !job.denoise,
              job.airPodsAudioPlan == nil, job.audioPlan == nil, job.hud == nil,
              job.pipConfiguration == nil, job.realtimeCompositionURL == nil,
              job.independentDualAspectConfiguration == nil, job.dualAspectPlan == nil,
              job.regionalLUT == nil, job.lutScope == .fullFrame, !job.lutBakedLive,
              job.softwareApertureFNumber == nil, !job.compositesLUTInPiP,
              let cube = job.lutCube, job.metadataSnapshot?.adaptiveLookID == cube.descriptor.identifier,
              hasRenderableLUT(in: job, item: CameraLUTItem(cube: cube)),
              !fileManager.fileExists(atPath: stageURL(job: job, key: "video.0.lut", fileExtension: "mov").path)
        else { return false }
        return true
    }

    private func prepareSingleGrade(_ job: DeferredCaptureJob) async throws -> CameraLUTVideoResult? {
        guard let cube = job.lutCube, let source = job.originalVideoURLs.first else { return nil }
        if !compositionGPUJobs.contains(job.id), await usesSoftwareRendererForPriority() { return nil }
        try checkPriorityResources()
        try await admitProcessingAttempt(job)
        defer { finishProcessingAttempt(in: job.directory) }
        let processor = lutVideoProcessor
        return try await Self.yieldingToCapture {
            try await processor.process(sourceURL: source, item: CameraLUTItem(cube: cube),
                                        intensity: job.lutIntensity, metadataSnapshot: job.metadataSnapshot)
        }
    }

    // Keep a single GPU slot. Only the original save owns the journal until it has
    // committed. A failed early render leaves the ordinary checkpoint path available.
    private func saveWhileGrading(_ job: DeferredCaptureJob) async throws {
        async let render = try? prepareSingleGrade(job)
        do {
            _ = try await saveOriginals(jobID: job.id)
        } catch {
            if let result = await render, result.derivativeURL != result.sourceURL {
                try? fileManager.removeItem(at: result.derivativeURL)
            }
            throw error
        }
        guard let result = await render, result.derivativeURL != result.sourceURL else { return }
        defer { try? fileManager.removeItem(at: result.derivativeURL) }
        try Task.checkCancellation()
        guard let latest = loadNewJob(withID: job.id), latest.photoIdentifiers[result.sourceURL.path] != nil,
              latest.processingVideoURLs == [result.sourceURL], latest.completedOutputs.isEmpty,
              latest.metadataSnapshot?.adaptiveLookID == result.lutIdentifier,
              latest.lutIntensity == result.intensity else { return }
        let key = "video.0.lut"
        let url = stageURL(job: latest, key: key, fileExtension: "mov")
        guard !fileManager.fileExists(atPath: url.path) else { return }
        _ = try checkpointGeneratedStage(result.derivativeURL, key: key, expectedURL: url, job: latest)
    }

    private func runComposition(jobID: UUID, allowsGPU: Bool, progress: @escaping @Sendable (Double) -> Void) async -> Bool {
        if validCompletedReadback(for: jobID) != nil { progress(1); return true }
        if loadNewJob(withID: jobID)?.awaitsFinishApproval == true { return false }
        guard compositionJobs.insert(jobID).inserted else { return false }
        scheduledCompositionJobs.remove(jobID)
        if allowsGPU { compositionGPUJobs.insert(jobID) }
        compositionProgress[jobID] = 0
        compositionProgressCallbacks[jobID] = progress
        defer {
            compositionJobs.remove(jobID)
            compositionGPUJobs.remove(jobID)
            foregroundGPUCompositionJobs.remove(jobID)
            compositionProgressCallbacks[jobID] = nil
        }
        guard let initial = loadNewJob(withID: jobID) else { return false }
        do {
            // REC11T1004: another take's expensive composition must not delay
            // this take's durable original Photos transaction.
            let overlap = canOverlapGrade(initial)
            if !overlap { _ = try await saveOriginals(jobID: jobID) }
            try Task.checkCancellation()
            try await acquireProcessingSlot(priority: true)
            defer { releaseProcessingSlot() }
            if overlap { try await saveWhileGrading(initial) }
            if validCompletedReadback(for: jobID) != nil { reportCompositionProgress(jobID, 1); return true }
            guard let job = loadNewJob(withID: jobID) else { return false }
            reportCompositionProgress(jobID, 0.01)
            CameraUserNotice.post("Processing video in the background")
            let priority = try await runPriorityStage(job)
            reportCompositionProgress(jobID, 0.10)
            if priority.job.realtimeCompositionURL == nil {
                startMapPreparationIfNeeded(for: priority.job, sourceURLs: priority.targets.map(\.url))
            }
            let final = try await runIdleStage(priority)
            try Task.checkCancellation()
            try retireCompletedJob(final.job, targets: final.targets)
            reportCompositionProgress(jobID, 1)
            CameraUserNotice.post("Processed video saved")
            return true
        } catch {
            // SAVEHW1101: lost the GPU by leaving the app; not a failure of the job.
            if !Task.isCancelled, foregroundGPUCompositionJobs.contains(jobID), await usesSoftwareRendererForPriority() {
                interruptedForegroundGPUJobs.insert(jobID)
                return false
            }
            if !Task.isCancelled {
                persistFailure(at: journalURL(for: initial), error: error)
                await publishOriginalsIfProcessingGaveUp(jobID: jobID, error: error)   // RELFIX1123
                // QPAUSE1031: yielding to capture is a pause, not a failure.
                if case ProcessingError.resourceConstrained? = error as? ProcessingError {} else {
                    CameraUserNotice.post("Video processing failed")
                }
            }
            CameraDiagnostics.shared.record(error: error, event: "video_composition_interrupted", fields: [
                "job_id": jobID.uuidString, "cancelled": String(Task.isCancelled), "journal_preserved": "true"
            ])
            return false
        }
    }

    /// SAVEHW1101: the GPU renderer unless the app is off screen.
    func dualAspectRenderer(for job: DeferredCaptureJob) async -> DualAspectVideoProcessor {
        if compositionGPUJobs.contains(job.id) { return foregroundDualAspectProcessor }
        if await usesSoftwareRendererForPriority() { return dualAspectProcessor }
        if compositionJobs.contains(job.id) { foregroundGPUCompositionJobs.insert(job.id) }
        return foregroundDualAspectProcessor
    }

    func reportCompositionProgress(_ jobID: UUID, _ fraction: Double) {
        guard fraction.isFinite else { return }
        let value = max(compositionProgress[jobID] ?? 0, min(1, max(0, fraction)))
        compositionProgress[jobID] = value
        compositionProgressCallbacks[jobID]?(value)
    }

    /// Produces and saves one complete final file per captured sensor. Retime,
    /// denoise, and LUT are all part of this priority pass; only composition
    /// derivatives remain for the idle pass, except Creator takes which also
    /// finish and save their composition in this foreground pass.
    func processPriority(
        jobID: UUID,
        originalsSaved: (@Sendable ([String]) async -> Void)? = nil
    ) async throws -> (urls: [URL], photoLibraryIdentifiers: [String]) {
        if let completed = validCompletedReadback(for: jobID) {
            // PIPJSON1029B: a queued PiP composite finishes before this pass runs, so the
            // readback must still learn the originals' Photos identifiers from the retired job.
            if !completed.originalIdentifiers.isEmpty { await originalsSaved?(completed.originalIdentifiers) }
            return (completed.urls, completed.photoIdentifiers)
        }
        guard priorityQueueJobs.insert(jobID).inserted else { throw ProcessingError.invalidJob("Already processing") }
        defer { priorityQueueJobs.remove(jobID) }
        guard let job = loadNewJob(withID: jobID) else {
            throw ProcessingError.jobNotFound(jobID)
        }
        // Save this take independently of another take's expensive render.
        let identifiers = try await saveOriginals(jobID: jobID)
        if job.publishesOriginalsToPhotos { await originalsSaved?(identifiers) }
        try await acquireProcessingSlot(priority: true)
        defer { releaseProcessingSlot() }
        if let completed = validCompletedReadback(for: jobID) {
            return (completed.urls, completed.photoIdentifiers)
        }

        do {
            let result: PriorityRunResult
            do {
                result = try await runForegroundStage(
                    loadNewJob(withID: jobID) ?? job, originalsSaved: originalsSaved
                )
            } catch {
                // SAVEHW1101: leaving the app took the GPU away; the stages resume on the CPU renderer.
                guard !Task.isCancelled, await usesSoftwareRendererForPriority() else { throw error }
                CameraDiagnostics.shared.record("deferred_gpu_interrupted_restarting_on_cpu", fields: ["job_id": jobID.uuidString])
                result = try await runForegroundStage(
                    loadNewJob(withID: jobID) ?? job, originalsSaved: originalsSaved
                )
            }
            if !Task.isCancelled, !result.job.idleCompleted {
                startMapPreparationIfNeeded(
                    for: result.job,
                    sourceURLs: result.targets.map(\.url)
                )
            }
            if result.job.idleCompleted {
                try retireCompletedJob(result.job, targets: result.targets)
            }
            return (
                urls: result.savedURLs,
                photoLibraryIdentifiers: result.targets.compactMap { result.job.photoIdentifiers[$0.url.path] }
            )
        } catch {
            if Task.isCancelled { throw error }
            persistFailure(at: journalURL(for: job), error: error)
            await publishOriginalsIfProcessingGaveUp(jobID: jobID, error: error)   // RELFIX1123
            throw error
        }
    }

    /// Completes audio, Dual Aspect, PIP and HUD work from the already graded
    /// sensor files, then saves only the composition output(s) to Photos.
    func processIdle(jobID: UUID) async throws -> [URL] {
        guard let job = loadNewJob(withID: jobID) else {
            throw ProcessingError.jobNotFound(jobID)
        }
        if job.awaitsFinishApproval {
            _ = try await saveOriginals(jobID: jobID)
            return []
        }
        try await acquireProcessingSlot(priority: false)
        defer { releaseProcessingSlot() }

        do {
            let priority = try await runPriorityStage(loadNewJob(withID: jobID) ?? job)
            let outputs = try await runIdleStage(priority)
            try retireCompletedJob(outputs.job, targets: outputs.targets)
            return outputs.targets.map(\.url)
        } catch {
            if Task.isCancelled { throw error }
            persistFailure(at: journalURL(for: job), error: error)
            await publishOriginalsIfProcessingGaveUp(jobID: jobID, error: error)   // RELFIX1123
            throw error
        }
    }

    func saveOriginals(jobID: UUID) async throws -> [String] {
        if let completed = validCompletedReadback(for: jobID) {
            let identifiers = try verifiedOriginalIdentifiers(in: completed)
            CameraPerformanceProbe.shared.videoOriginalsCompleted(jobID, identifiers: identifiers)
            return identifiers
        }
        if let task = originalSaveTasks[jobID] {
            let identifiers = try await task.value
            CameraPerformanceProbe.shared.videoOriginalsCompleted(jobID, identifiers: identifiers)
            return identifiers
        }
        let task = Task { try await self.saveOriginalJob(jobID) }
        originalSaveTasks[jobID] = task
        defer { originalSaveTasks.removeValue(forKey: jobID) }
        let identifiers = try await task.value
        // REC11T1004: the composition worker also saves originals, without
        // passing through the controller's priority-only callback. Timing is
        // observational and the probe is inert during ordinary app execution.
        CameraPerformanceProbe.shared.videoOriginalsCompleted(jobID, identifiers: identifiers)
        return identifiers
    }

    private func saveOriginalJob(_ jobID: UUID) async throws -> [String] {
        if let completed = validCompletedReadback(for: jobID) {
            return try verifiedOriginalIdentifiers(in: completed)
        }
        guard var job = loadNewJob(withID: jobID) else { throw ProcessingError.jobNotFound(jobID) }
        guard job.publishesOriginalsToPhotos else { return [] }
        // Once originals are durable, read-only repeated requests must not
        // overwrite checkpoints while this same take is rendering.
        if activeQueueJob == jobID {
            return job.originalVideoURLs.compactMap { job.photoIdentifiers[$0.path] }
        }
        job.storagePolicy = .originalAndProcessed
        if job.originalVideoURLs.allSatisfy({ url in
            job.photoIdentifiers[url.path].map(photoAssetExists) == true
        }) {
            // Includes identifiers recovered from an old container's filename.
            // No suspension occurs between loading and checkpointing this job.
            try writeJournal(job)
            return job.originalVideoURLs.compactMap { job.photoIdentifiers[$0.path] }
        }
        try writeJournal(job)
        do {
            try await ensurePhotoLibraryAccess()
            let started = ProcessInfo.processInfo.systemUptime
            let saved = try await saveOriginalAssets(job)
            let identifiers = saved.originalVideoURLs.compactMap { saved.photoIdentifiers[$0.path] }
            CameraPerformanceProbe.shared.saved(identifiers)
            CameraUserNotice.post("Video saved to Photos")
            ProductUsage.saved("save_video", seconds: ProcessInfo.processInfo.systemUptime - started,
                               bytes: saved.originalVideoURLs.reduce(Int64(0)) { total, url in
                                   total + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                               })   // PHG1208A01
            CameraDiagnostics.shared.record("video_originals_saved", fields: [
                "job_id": jobID.uuidString, "asset_count": String(identifiers.count),
                "duration_ms": String((ProcessInfo.processInfo.systemUptime - started) * 1000)
            ])
            return identifiers
        } catch {
            persistFailure(at: journalURL(for: job), error: error)
            throw error
        }
    }

    /// Foreground recovery saves the sensor-LUT results and Creator compositions.
    /// Other compositions remain journaled
    /// for the idle scheduler.
    func processPendingPriority() async {
        await savePendingOriginals()
        guard !CameraProcessingActivity.shared.isCaptureActive else { return }
        guard (try? await acquireProcessingSlot(priority: true)) != nil else { return }
        defer { releaseProcessingSlot() }
        // RESOPT1002: A finish notification or slot wait may outlive the previous take.
        guard !CameraProcessingActivity.shared.isCaptureActive else { return }

        let newURLs = journalURLs(named: "deferred-processing.json")
        let newDirectories = Set(newURLs.map { $0.deletingLastPathComponent().path })
        for url in newURLs {
            guard !Task.isCancelled, !CameraProcessingActivity.shared.isCaptureActive else { return }
            guard let job = try? loadJob(at: url) else { continue }
            guard job.blockedReason == nil, !priorityQueueJobs.contains(job.id), !compositionJobs.contains(job.id), !scheduledCompositionJobs.contains(job.id) else { continue }
            do {
                let result = try await runForegroundStage(job)
                if !Task.isCancelled, !result.job.idleCompleted {
                    startMapPreparationIfNeeded(
                        for: result.job,
                        sourceURLs: result.targets.map(\.url)
                    )
                }
                if result.job.idleCompleted {
                    try retireCompletedJob(result.job, targets: result.targets)
                }
            } catch {
                if Task.isCancelled { return }
                persistFailure(at: url, error: error)
                await publishOriginalsIfProcessingGaveUp(jobID: job.id, error: error)   // RELFIX1123
            }
        }

        for url in journalURLs(named: "photo-library-pending.json") {
            guard !Task.isCancelled, !CameraProcessingActivity.shared.isCaptureActive else { return }
            guard !newDirectories.contains(url.deletingLastPathComponent().path),
                  existingNewJournal(forLegacyURL: url) == nil else {
                continue
            }
            do {
                let job = try migrateLegacyJournal(at: url)
                let result = try await runForegroundStage(job)
                if !Task.isCancelled, !result.job.idleCompleted {
                    startMapPreparationIfNeeded(
                        for: result.job,
                        sourceURLs: result.targets.map(\.url)
                    )
                }
                if result.job.idleCompleted {
                    try retireCompletedJob(result.job, targets: result.targets)
                }
            } catch {
                if Task.isCancelled { return }
                if let migrated = try? loadJob(
                    at: url.deletingLastPathComponent()
                        .appendingPathComponent("deferred-processing.json")
                ) {
                    persistFailure(at: journalURL(for: migrated), error: error)
                    await publishOriginalsIfProcessingGaveUp(jobID: migrated.id, error: error)   // RELFIX1123
                }
            }
        }
    }

    /// Compatibility entry point for callers that have not yet moved to the
    /// explicit priority/idle API.
    func savePendingOriginals() async {
        for url in journalURLs(named: "photo-library-pending.json") where existingNewJournal(forLegacyURL: url) == nil {
            _ = try? migrateLegacyJournal(at: url)
        }
        for url in journalURLs(named: "deferred-processing.json") {
            guard !Task.isCancelled else { return }
            guard let job = try? loadJob(at: url), !job.idleCompleted else { continue }
            _ = try? await saveOriginals(jobID: job.id)
        }
    }

    /// FINISH1105: the next take whose originals are in Photos and whose finish has no answer yet.
    func nextTakeAwaitingFinish() -> UUID? {
        for url in journalURLs(named: "deferred-processing.json") {
            guard let job = try? loadJob(at: url), job.awaitsFinishApproval, !isQueueJobBusy(job.id),
                  job.originalVideoURLs.allSatisfy({ job.photoIdentifiers[$0.path] != nil }) else { continue }
            return job.id
        }
        return nil
    }

    /// FINISH1105: yes. The job is an ordinary queue entry from here, and a crash resumes it as one.
    @discardableResult
    func approveFinish(jobID: UUID) -> Bool {
        guard var job = loadNewJob(withID: jobID), job.awaitsFinishApproval else { return false }
        job.awaitsFinishApproval = false
        guard (try? writeJournal(job)) != nil else { return false }
        CameraDiagnostics.shared.record("take_finish_approved", fields: ["job_id": jobID.uuidString])
        return true
    }

    /// FINISH1105: no. The originals are the take; the working copy goes.
    func declineFinish(jobID: UUID) {
        guard var job = loadNewJob(withID: jobID), job.awaitsFinishApproval,
              job.originalVideoURLs.allSatisfy({ job.photoIdentifiers[$0.path] != nil }) else { return }
        job.awaitsFinishApproval = false
        job.priorityCompleted = true
        job.idleCompleted = true
        let originals = job.originalVideoURLs.enumerated().map { VideoTarget(key: "video.\($0.offset)", url: $0.element) }
        guard (try? writeJournal(job)) != nil, (try? retireCompletedJob(job, targets: originals)) != nil else { return }
        CameraDiagnostics.shared.record("take_finish_declined", fields: ["job_id": jobID.uuidString])
        CameraPerformanceProbe.shared.videoJobIdleCompleted(jobID,
            identifiers: originals.compactMap { job.photoIdentifiers[$0.url.path] })
        scheduleFinishedTakeRemoval(job)
    }

    func hasPendingJobs() -> Bool {
        let journals = journalURLs(named: "deferred-processing.json")
        if journals.contains(where: { url in
            // STABOPT1214 (G7-7): a permanently corrupt journal must not trigger endless re-scheduling
            // on every app activation; loadJob failure means no runnable work can be read from it.
            guard let job = try? loadJob(at: url) else {
                CameraDiagnostics.shared.record(
                    "corrupt_deferred_journal_ignored",
                    fields: ["take": url.deletingLastPathComponent().lastPathComponent]
                )
                return false
            }
            return job.blockedReason == nil && job.backgroundCompositionEnabled && !job.awaitsFinishApproval
        }) {
            return true
        }
        return !journalURLs(named: "photo-library-pending.json").isEmpty
    }

    func process(job initialJob: DeferredCaptureJob) async throws {
        let priority = try await runPriorityStage(initialJob)
        if priority.job.awaitsFinishApproval { return }
        guard !priority.job.idleCompleted else {
            try retireCompletedJob(priority.job, targets: priority.targets)
            return
        }
        let idle = try await runIdleStage(priority)
        try retireCompletedJob(idle.job, targets: idle.targets)
        reportCompositionProgress(idle.job.id, 1)
        CameraUserNotice.post("Processed video saved")
    }

    private func runPriorityStage(
        _ initialJob: DeferredCaptureJob,
        originalsSaved: (@Sendable ([String]) async -> Void)? = nil
    ) async throws -> PriorityRunResult {
        // OUTDEF1102: Processed leaves the original out only when a processed file can come of the take.
        // Otherwise the original is what is saved, or the take would reach Photos as nothing at all.
        if var unfinishable = loadNewJob(withID: initialJob.id), !unfinishable.publishesOriginalsToPhotos {
            var lutUsable = true
            if unfinishable.lutCube != nil || unfinishable.regionalLUT != nil {
                lutUsable = hasRenderableLUT(in: unfinishable, item: try await resolveLUT(for: unfinishable))
            }
            let correctionFailure = await correctionInputFailureReason(for: unfinishable)
            if !lutUsable || correctionFailure != nil {
                unfinishable.publishOriginalToPhotos = true
                try writeJournal(unfinishable)
                CameraDiagnostics.shared.record("deferred_processed_unavailable_saving_original", fields: [
                    "job_id": unfinishable.id.uuidString
                ])
            }
        }
        _ = try await saveOriginals(jobID: initialJob.id)
        var job = loadNewJob(withID: initialJob.id) ?? initialJob
        // FINISH1105: the take is safe in Photos. Everything else waits for the user's answer.
        if job.awaitsFinishApproval {
            let originals = job.originalVideoURLs.enumerated().map { VideoTarget(key: "video.\($0.offset)", url: $0.element) }
            CameraPerformanceProbe.shared.videoJobCompleted(job.id,
                identifiers: originals.compactMap { job.photoIdentifiers[$0.url.path] })
            return PriorityRunResult(job: job, targets: originals, savedURLs: originals.map(\.url))
        }
        // AUDIT1113 B1: the originals are in Photos (or were offered); the render carries the crash marker.
        // A take with nothing to render (an adopted take, a plain take) is never guarded: a kill there is not a
        // crash the job caused, and parking it would stop the only retry its originals get.
        if Self.rendersSomething(job) { try await admitProcessingAttempt(job) }
        let attemptDirectory = job.directory
        defer { finishProcessingAttempt(in: attemptDirectory) }
        activeQueueJob = job.id
        activeQueueStartedAt = Date()
        activeQueueStage = "Preparing"
        defer {
            activeQueueJob = nil
            activeQueueStartedAt = nil
        }
        // OUTDEF1102: a Horizon or Dual Aspect take with no look also leaves out its original.
        if !job.publishesOriginalsToPhotos, job.lutCube != nil || job.regionalLUT != nil {
            let item = try await resolveLUT(for: job)
            guard hasRenderableLUT(in: job, item: item) else {
                throw ProcessingError.permanent(
                    "Final-only publication requires the selected LUT to render; source publication is disabled."
                )
            }
        }
        try checkPriorityResources()

        if let reason = await correctionInputFailureReason(for: job) {
            job.lastError = reason
            job.blockedReason = reason
            try writeJournal(job)
            throw ProcessingError.permanent(reason)
        }

        if job.priorityCompleted {
            let targets = completedPriorityTargets(for: job)
            if targets.count == job.originalVideoURLs.count,
               targets.allSatisfy({ fileManager.fileExists(atPath: $0.url.path) }) {
                CameraPerformanceProbe.shared.videoJobCompleted(job.id,
                    identifiers: targets.compactMap { job.photoIdentifiers[$0.url.path] })
                return PriorityRunResult(
                    job: job,
                    targets: targets,
                    savedURLs: targets.map(\.url)
                )
            }
        }

        // Original Photos persistence has already completed in the coalesced
        // original stage, including restored jobs from the legacy default.
        try await ensurePhotoLibraryAccess()
        // The coalesced original stage above owns all original journal writes.
        if job.publishesOriginalsToPhotos && job.storagePolicy == .originalAndProcessed {
            // Publish durable originals while retaining the processing slot,
            // so a background retry cannot retire the job between phases.
            await originalsSaved?(job.originalVideoURLs.compactMap { job.photoIdentifiers[$0.path] })
        }
        job = try await saveLegacyDerivedAssets(job)

        // The default path publishes graded sensor files first; composition
        // work stays in the idle pass. Native independent Dual Aspect is the
        // exception: preserve both sensor originals, then create and publish
        // its two role crops in this priority pass.
        let sensorTargets = job.processingVideoURLs.enumerated().map {
            VideoTarget(key: "video.\($0.offset)", url: $0.element)
        }
        // DASLOW1107: a two-lens Dual Aspect with a plain full-frame LUT is graded inside its crop pass.
        let cropGrade = try await independentDualAspectCropGrade(for: job)
        let gradedResult = try await processVideoStages(
            job,
            targets: sensorTargets,
            applyRetime: job.priorityRetimeRequired,
            applyDenoise: job.priorityDenoiseRequired,
            applyLUT: !job.compositesLUTInPiP && cropGrade == nil,
            applyHUD: false,
            applyVoiceIsolation: job.voiceIsolation
        )
        job = gradedResult.job

        var priorityTargets: [VideoTarget]
        if job.independentDualAspectSourcesAreNative,
           job.independentDualAspectConfiguration != nil {
            let result = try await processBaseVideos(
                job,
                sourceTargets: gradedResult.targets,
                cropGrade: cropGrade
            )
            job = result.job
            priorityTargets = result.targets
        } else {
            priorityTargets = gradedResult.targets
        }

        // Save distinct corrected outputs after the originals. If no stage
        // changed a sensor file, the existing Photos identifier is reused.
        let microphoneOutputs = try await attachAirPodsAudio(priorityTargets, job: job)
        job = microphoneOutputs.job
        priorityTargets = microphoneOutputs.targets
        activeQueueStage = "Saving Processed Video"
        // OUTDEF1102 (user): the graded sensor files are saved first, then the composite.
        // OUTDEF1103 (user): a Multi Camera PiP take with a LUT has no graded sensor files, only the composite.
        if job.compositesLUTInPiP || (job.dualAspectPlan != nil && !job.publishesOriginalsToPhotos) {
            // Processed keeps the two crops; the whole frame they come from is not one of the outputs.
            for target in priorityTargets { job.completedOutputs["\(target.key).final"] = target.url }
            CameraPerformanceProbe.shared.videoJobCompletedWithoutFiles(job.id)
        } else {
            // A two-lens Dual Aspect's targets here are already its crops, not graded sides.
            job = try await saveFinalTargets(priorityTargets, job: job,
                                             gradedSides: needsIdleCompletion(job) && job.independentDualAspectConfiguration == nil)
        }

        job.priorityCompleted = true
        let idleRequired = needsIdleCompletion(job)
        if !idleRequired {
            job.idleCompleted = true
        }
        job.lastError = nil
        job.blockedReason = nil
        try writeJournal(job)
        if job.idleCompleted { scheduleFinishedTakeRemoval(job) }
        CameraPerformanceProbe.shared.videoJobCompleted(job.id,
            identifiers: priorityTargets.compactMap { job.photoIdentifiers[$0.url.path] })
        return PriorityRunResult(
            job: job,
            targets: priorityTargets,
            savedURLs: priorityTargets.map(\.url)
        )
    }

    private func correctionInputFailureReason(for job: DeferredCaptureJob) async -> String? {
        if let reason = job.correctionFailureReason?.trimmingCharacters(in: .whitespacesAndNewlines),
           !reason.isEmpty {
            return reason
        }
        guard let corrected = job.correctedVideoURLs else { return nil }
        guard !corrected.isEmpty, corrected.count == job.originalVideoURLs.count else {
            return "Corrected video inputs are incomplete; original videos were preserved."
        }
        if job.hud != nil {
            guard let offsets = job.correctedVideoOffsetsFromCommonStart,
                  offsets.count == corrected.count,
                  offsets.allSatisfy(\.isFinite) else {
                return "Corrected Ride HUD timeline offsets are missing or invalid; original videos were preserved."
            }
        }
        let originalPaths = Set(job.originalVideoURLs.map { $0.standardizedFileURL })
        for input in corrected {
            guard !originalPaths.contains(input.standardizedFileURL) else {
                return "Corrected video input points to an original; original videos were preserved."
            }
            guard fileManager.fileExists(atPath: input.path), await usableVideo(at: input) else {
                return "Corrected video input is missing or invalid: \(input.lastPathComponent); original videos were preserved."
            }
        }
        return nil
    }

    // CRAUTO1002: Creator composition is part of the automatic foreground save.
    // Reuse the same processing slot and journal checkpoints on recovery/retry.
    func runForegroundStage(
        _ job: DeferredCaptureJob,
        originalsSaved: (@Sendable ([String]) async -> Void)? = nil
    ) async throws -> PriorityRunResult {
        let priority = try await runPriorityStage(job, originalsSaved: originalsSaved)
        guard (priority.job.completesCompositionInForeground || priority.job.pipConfiguration != nil), !priority.job.idleCompleted,
              !priority.job.awaitsFinishApproval else { return priority }
        if priority.job.realtimeCompositionURL == nil {
            startMapPreparationIfNeeded(for: priority.job, sourceURLs: priority.targets.map(\.url))
        }
        let final = try await runIdleStage(priority)
        return PriorityRunResult(job: final.job, targets: final.targets, savedURLs: final.targets.map(\.url))
    }

    private func runIdleStage(
        _ priority: PriorityRunResult
    ) async throws -> (job: DeferredCaptureJob, targets: [VideoTarget]) {
        var job = priority.job
        // AUDIT1113 B1: composition (PiP, HUD, Dual Aspect, audio) is the other heavy pass.
        if !job.idleCompleted, Self.rendersSomething(job) { try await admitProcessingAttempt(job) }
        let attemptDirectory = job.directory
        defer { finishProcessingAttempt(in: attemptDirectory) }
        activeQueueJob = job.id
        activeQueueStartedAt = Date()
        activeQueueStage = "Composing"
        defer {
            activeQueueJob = nil
            activeQueueStartedAt = nil
        }
        if job.idleCompleted {
            return (job, completedFinalTargets(for: job))
        }

        try Task.checkCancellation()
        job = try await processAudio(job)

        // Priority already produced the complete per-sensor final. Do not
        // retime, denoise, or LUT those files again before making a derivative.
        let baseResult = try await processBaseVideos(
            job,
            sourceTargets: priority.targets
        )
        job = baseResult.job
        var finalTargets = baseResult.targets

        let realtimeURL: URL?
        if let candidate = job.realtimeCompositionURL, await usableVideo(at: candidate) { realtimeURL = candidate } else { realtimeURL = nil }
        var mapSnapshots: RideHUDMapSnapshotProvider.Snapshots?
        if let hud = job.hud, hud.requiresMapSnapshots, realtimeURL == nil {
            try await waitForMapPreparation(jobID: job.id)
            job = loadNewJob(withID: job.id) ?? job
            do {
                mapSnapshots = try await loadMapSnapshots(
                    for: job,
                    sourceURLs: priority.targets.map(\.url)
                )
                job.mapCacheState = .ready
                job.mapCacheError = nil
                try writeJournal(job)
            } catch let error as ProcessingError {
                job.mapCacheState = error.isMapCacheCorruption ? .failed : .pending
                job.mapCacheError = error.localizedDescription
                try? writeJournal(job)
                throw error
            }
        }

        reportCompositionProgress(job.id, 0.20)
        var compositionIncludesHUD = false
        if let configuration = job.pipConfiguration {
            if let realtime = realtimeURL {
                var finalURL = realtime
                if let mixURL = job.completedOutputs["audio.finalMix"] {
                    guard let origin = job.realtimeCompositionHostStartSeconds, origin.isFinite,
                          let mixOrigin = job.finalMixHostStartSeconds, mixOrigin.isFinite else {
                        throw ProcessingError.permanent("Realtime composition audio clock is unavailable; raw videos retained")
                    }
                    let key = "pip.realtime.mix"
                    let expected = stageURL(job: job, key: key, fileExtension: "mov")
                    if let reused = try await reusableVideoOutput(job: job, key: key, expectedURL: expected) {
                        job = reused.job; finalURL = reused.url
                    } else {
                        let temporary = try makeScratchDirectory(job: job, label: key)
                        defer { try? fileManager.removeItem(at: temporary) }
                        let muxed = try await VideoAudioPassthroughMuxer.replaceAudio(videoURL: realtime,
                            audioURL: mixURL, destination: temporary.appendingPathComponent("mixed.mov"),
                            audioStartSeconds: max(0, origin - mixOrigin), audioOffsetSeconds: max(0, mixOrigin - origin))
                        let saved = try checkpointGeneratedStage(muxed, key: key, expectedURL: expected, job: job)
                        job = saved.job; finalURL = saved.url
                    }
                    finalTargets = [VideoTarget(key: key, url: finalURL)]
                } else { finalTargets = [VideoTarget(key: "pip.realtime", url: finalURL)] }
                job.completedOutputs["pip.realtime"] = realtime
                compositionIncludesHUD = true
                try writeJournal(job)
                reportCompositionProgress(job.id, 0.95)
            } else {
                let context = job.hud.map { hud in
                    RideHUDVideoCompositingContext(style: hud.style, measurementSystem: hud.measurementSystem,
                        timeline: hud.timeline, commonStartSeconds: hud.commonStartSeconds, layout: hud.layout,
                        mapSnapshots: mapSnapshots)
                }
                let pipResult = try await processPiP(configuration, sourceTargets: finalTargets, job: job, hudContext: context)
                job = pipResult.job
                finalTargets = [pipResult.target]
                compositionIncludesHUD = job.hud != nil
            }
        }

        if job.hud != nil && !compositionIncludesHUD {
            let hudResult: (job: DeferredCaptureJob, targets: [VideoTarget])
            do {
                hudResult = try await processVideoStages(
                    job,
                    targets: finalTargets,
                    applyRetime: false,
                    applyDenoise: false,
                    applyLUT: false,
                    applyHUD: true,
                    mapSnapshots: mapSnapshots
                )
            } catch {
                if mapSnapshots?.hasReadbackFailure == true {
                    job.mapCacheState = .failed
                    job.mapCacheError = mapSnapshots?.readbackFailure?.localizedDescription
                        ?? "Ride HUD map snapshot readback failed"
                    try? fileManager.removeItem(at: Self.mapCacheDirectory(for: job))
                    try? writeJournal(job)
                }
                throw error
            }
            job = hudResult.job
            finalTargets = hudResult.targets
        }

        reportCompositionProgress(job.id, 0.96)
        let microphoneOutputs = try await attachAirPodsAudio(finalTargets, job: job)
        job = microphoneOutputs.job
        finalTargets = microphoneOutputs.targets
        job = try await saveFinalTargets(finalTargets, job: job)
        job.priorityCompleted = true
        job.idleCompleted = true
        job.lastError = nil
        job.blockedReason = nil
        try writeJournal(job)
        scheduleFinishedTakeRemoval(job)
        CameraPerformanceProbe.shared.videoJobIdleCompleted(
            job.id,
            identifiers: finalTargets.compactMap { job.photoIdentifiers[$0.url.path] }
        )
        return (job, finalTargets)
    }

    func startMapPreparationIfNeeded(
        for initialJob: DeferredCaptureJob,
        sourceURLs: [URL]
    ) {
        guard let hud = initialJob.hud,
              hud.requiresMapSnapshots,
              !initialJob.idleCompleted,
              !initialJob.awaitsFinishApproval,
              !sourceURLs.isEmpty else { return }
        guard mapPreparationTasks[initialJob.id] == nil else { return }

        var job = loadNewJob(withID: initialJob.id) ?? initialJob
        guard !job.idleCompleted else { return }
        job.mapCacheState = .pending
        job.mapCacheError = nil
        try? writeJournal(job)

        let jobID = job.id
        let task = Task { [weak self] in
            guard let self else { return }
            await self.prepareMapSnapshots(jobID: jobID, sourceURLs: sourceURLs)
        }
        mapPreparationTasks[jobID] = task
    }

    private func prepareMapSnapshots(jobID: UUID, sourceURLs: [URL]) async {
        defer { mapPreparationTasks.removeValue(forKey: jobID) }
        guard let job = loadNewJob(withID: jobID),
              let hud = job.hud,
              hud.requiresMapSnapshots,
              !job.idleCompleted,
              let sourceURL = sourceURLs.first else { return }

        do {
            try Task.checkCancellation()
            if let existing = try await loadMapSnapshotsIfPresent(
                for: job,
                sourceURLs: sourceURLs
            ) {
                _ = existing
                guard var latestJob = loadNewJob(withID: jobID),
                      !latestJob.idleCompleted else { return }
                latestJob.mapCacheState = .ready
                latestJob.mapCacheError = nil
                try writeJournal(latestJob)
                return
            }

            guard await isForegroundForMapPreparation() else {
                return
            }
            try Task.checkCancellation()
            guard let size = try await RideHUDVideoProcessor.mapSnapshotSize(
                sourceURL: sourceURL,
                layout: hud.layout
            ) else {
                throw ProcessingError.mapCacheUnavailable(
                    "Ride HUD dashboard map size is unavailable"
                )
            }
            let duration = try await videoDuration(for: sourceURL)
            let mapTimeline = try await hudMapTimeline(
                for: job,
                sourceURLs: sourceURLs,
                fallbackDuration: duration
            )
            let cacheDirectory = Self.mapCacheDirectory(for: job)
            // A missing or mismatched manifest may leave stale PNGs behind
            // after an interrupted build. This directory is job-owned, so a
            // new foreground build can safely start from an empty cache.
            try? fileManager.removeItem(at: cacheDirectory)
            _ = try await RideHUDMapSnapshotProvider.build(
                timeline: hud.timeline,
                commonStartSeconds: mapTimeline.commonStartSeconds,
                duration: mapTimeline.duration,
                size: size,
                cacheDirectory: cacheDirectory,
                placement: hud.layout.dashboardLayout?.mapPlacement(snapshotSize: size) ?? .bottom,
                orientation: hud.layout.dashboardLayout?.mapOrientation ?? .northUp,
                backgroundEnabled: hud.layout.dashboardLayout?.mapBackgroundEnabled ?? true
            )
            try Task.checkCancellation()
            guard try RideHUDMapSnapshotProvider.loadValidated(
                cacheDirectory: cacheDirectory,
                timeline: hud.timeline,
                commonStartSeconds: mapTimeline.commonStartSeconds,
                duration: mapTimeline.duration,
                size: size,
                placement: hud.layout.dashboardLayout?.mapPlacement(snapshotSize: size) ?? .bottom,
                orientation: hud.layout.dashboardLayout?.mapOrientation ?? .northUp,
                backgroundEnabled: hud.layout.dashboardLayout?.mapBackgroundEnabled ?? true
            ) != nil else {
                throw ProcessingError.mapCacheUnavailable(
                    "Ride HUD map snapshot cache was not published"
                )
            }
            guard !Task.isCancelled,
                  var latestJob = loadNewJob(withID: jobID),
                  !latestJob.idleCompleted else { return }
            latestJob.mapCacheState = .ready
            latestJob.mapCacheError = nil
            try writeJournal(latestJob)
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled,
                  var latestJob = loadNewJob(withID: jobID),
                  !latestJob.idleCompleted else { return }
            latestJob.mapCacheState = .failed
            latestJob.mapCacheError = error.localizedDescription
            try? fileManager.removeItem(at: Self.mapCacheDirectory(for: latestJob))
            try? writeJournal(latestJob)
        }
    }

    private func loadMapSnapshots(
        for job: DeferredCaptureJob,
        sourceURLs: [URL]
    ) async throws -> RideHUDMapSnapshotProvider.Snapshots {
        guard !sourceURLs.isEmpty else {
            throw ProcessingError.mapCacheUnavailable(
                "Ride HUD map source video is unavailable"
            )
        }
        do {
            guard let snapshots = try await loadMapSnapshotsIfPresent(
                for: job,
                sourceURLs: sourceURLs
            ) else {
                throw ProcessingError.mapCacheUnavailable(
                    "Ride HUD map snapshots are not ready; retry in the foreground"
                )
            }
            return snapshots
        } catch let error as ProcessingError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ProcessingError.mapCacheCorrupted(error.localizedDescription)
        }
    }

    private func waitForMapPreparation(jobID: UUID) async throws {
        guard let task = mapPreparationTasks[jobID] else { return }
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            await task.value
            try Task.checkCancellation()
        } onCancel: {
            task.cancel()
        }
    }

    private func loadMapSnapshotsIfPresent(
        for job: DeferredCaptureJob,
        sourceURLs: [URL]
    ) async throws -> RideHUDMapSnapshotProvider.Snapshots? {
        guard let hud = job.hud, hud.requiresMapSnapshots else { return nil }
        guard let sourceURL = sourceURLs.first else { return nil }
        guard let size = try await RideHUDVideoProcessor.mapSnapshotSize(
            sourceURL: sourceURL,
            layout: hud.layout
        ) else { return nil }
        let duration = try await videoDuration(for: sourceURL)
        let mapTimeline = try await hudMapTimeline(
            for: job,
            sourceURLs: sourceURLs,
            fallbackDuration: duration
        )
        return try RideHUDMapSnapshotProvider.loadValidated(
            cacheDirectory: Self.mapCacheDirectory(for: job),
            timeline: hud.timeline,
            commonStartSeconds: mapTimeline.commonStartSeconds,
            duration: mapTimeline.duration,
            size: size,
            placement: hud.layout.dashboardLayout?.mapPlacement(snapshotSize: size) ?? .bottom,
            orientation: hud.layout.dashboardLayout?.mapOrientation ?? .northUp,
            backgroundEnabled: hud.layout.dashboardLayout?.mapBackgroundEnabled ?? true
        )
    }

    func videoDuration(for sourceURL: URL) async throws -> Double {
        let duration = try await AVURLAsset(url: sourceURL).load(.duration)
        guard duration.isNumeric, duration.seconds > 0 else {
            throw ProcessingError.mapCacheUnavailable(
                "Ride HUD map source video duration is invalid"
            )
        }
        return duration.seconds
    }

    func hudCommonStartSeconds(
        for targetKey: String,
        job: DeferredCaptureJob,
        hud: DeferredCaptureHUD
    ) -> Double {
        guard job.correctedVideoURLs != nil else { return hud.commonStartSeconds }
        let offset: Double?
        if targetKey == "pip" {
            offset = job.correctedPiPCommonStartOffsetSeconds
        } else {
            if let index = correctedRoleIndex(in: targetKey),
               let offsets = job.correctedVideoOffsetsFromCommonStart,
               offsets.indices.contains(index) {
                offset = offsets[index]
            } else {
                offset = nil
            }
        }
        guard let offset, offset.isFinite else { return hud.commonStartSeconds }
        return hud.commonStartSeconds + offset
    }

    private func hudMapTimeline(
        for job: DeferredCaptureJob,
        sourceURLs: [URL],
        fallbackDuration: Double
    ) async throws -> (commonStartSeconds: Double, duration: Double) {
        guard let hud = job.hud, !sourceURLs.isEmpty else {
            throw ProcessingError.mapCacheUnavailable("Ride HUD map source videos are unavailable")
        }
        guard job.correctedVideoURLs != nil else {
            return (hud.commonStartSeconds, fallbackDuration)
        }
        guard let offsets = job.correctedVideoOffsetsFromCommonStart,
              offsets.count == sourceURLs.count,
              offsets.allSatisfy(\.isFinite) else {
            throw ProcessingError.mapCacheUnavailable(
                "Corrected Ride HUD timeline offsets are missing or invalid"
            )
        }

        var commonStart = Double.infinity
        var commonEnd = -Double.infinity
        for (sourceURL, offset) in zip(sourceURLs, offsets) {
            let asset = AVURLAsset(url: sourceURL)
            guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                throw ProcessingError.mapCacheUnavailable(
                    "Corrected Ride HUD map source has no video track: \(sourceURL.lastPathComponent)"
                )
            }
            let range = try await track.load(.timeRange)
            let trackStart = range.start.seconds
            let trackDuration = range.duration.seconds
            guard trackStart.isFinite, trackDuration.isFinite, trackDuration > 0 else {
                throw ProcessingError.mapCacheUnavailable(
                    "Corrected Ride HUD map source has an invalid timeline"
                )
            }
            let start = offset + trackStart
            let end = start + trackDuration
            guard start.isFinite, end.isFinite, end > start else {
                throw ProcessingError.mapCacheUnavailable(
                    "Corrected Ride HUD map source timeline is invalid"
                )
            }
            commonStart = min(commonStart, start)
            commonEnd = max(commonEnd, end)
        }
        let duration = commonEnd - commonStart
        guard commonStart.isFinite, duration.isFinite, duration > 0 else {
            throw ProcessingError.mapCacheUnavailable(
                "Corrected Ride HUD map sources have no valid common timeline"
            )
        }
        return (hud.commonStartSeconds + commonStart, duration)
    }

    private func correctedRoleIndex(in key: String) -> Int? {
        let parts = key.split(separator: ".")
        guard parts.count >= 2, parts[0] == "video" else { return nil }
        return Int(parts[1])
    }

    private func isForegroundForMapPreparation() async -> Bool {
        await MainActor.run {
            UIApplication.shared.applicationState == .active
        }
    }

    private func needsIdleCompletion(_ job: DeferredCaptureJob) -> Bool {
        job.idleCompositionRequired
    }

    func hasRenderableLUT(
        in job: DeferredCaptureJob,
        item: CameraLUTItem?
    ) -> Bool {
        if let regional = job.regionalLUT {
            return regional.hasEffect
        }
        guard job.lutIntensity > 0, let item else { return false }
        return !item.isIdentity && item.cube.descriptor.dimension == .threeD
    }

    private func completedFinalTargets(for job: DeferredCaptureJob) -> [VideoTarget] {
        var finals = job.completedOutputs.filter { $0.key.hasSuffix(".final") }
        if job.pipConfiguration != nil {
            let compositions = finals.filter { $0.key.hasPrefix("pip.") }
            if let mostComplete = compositions.keys.max(by: { $0.count < $1.count }), let url = compositions[mostComplete] {
                finals = [mostComplete: url]
            }
        }
        return finals.sorted { $0.key < $1.key }.map { key, url in
            VideoTarget(key: String(key.dropLast(".final".count)), url: url)
        }
    }

    private func completedPriorityTargets(for job: DeferredCaptureJob) -> [VideoTarget] {
        if job.independentDualAspectSourcesAreNative,
           job.independentDualAspectConfiguration != nil {
            let dualAspectTargets = job.completedOutputs
                .filter { key, _ in
                    key.hasPrefix("dual.independent.") && key.hasSuffix(".final")
                }
                .sorted { $0.key < $1.key }
                .map { key, url in
                    VideoTarget(key: String(key.dropLast(".final".count)), url: url)
                }
            // A partial pair must not fall back to sensor finals: they are
            // originals, not completed role crops. Returning the partial set
            // makes the caller reject the checkpoint and rerun/reuse crop stages.
            return dualAspectTargets
        }
        return job.completedOutputs
            .filter { key, _ in
                key.hasPrefix("video.") && key.hasSuffix(".final")
            }
            .sorted { $0.key < $1.key }
            .map { key, url in
                VideoTarget(
                    key: String(key.dropLast(".final".count)),
                    url: url
                )
            }
    }

    func validCompletedReadback(for id: UUID) -> CompletedReadback? {
        guard let completed = completedReadbacks[id] else { return nil }
        guard completed.urls.count == completed.photoIdentifiers.count,
              !completed.urls.isEmpty,
              completed.urls.allSatisfy({ fileManager.fileExists(atPath: $0.path) }),
              completed.photoIdentifiers.allSatisfy(photoAssetExists) else {
            completedReadbacks[id] = nil
            return nil
        }
        return completed
    }

    func verifiedOriginalIdentifiers(in completed: CompletedReadback) throws -> [String] {
        // RESOPT1002: A user may delete an original while retaining the final composite.
        guard completed.originalIdentifiers.allSatisfy(photoAssetExists) else {
            throw ProcessingError.photoLibrarySaveIncomplete
        }
        return completed.originalIdentifiers
    }

    func retireCompletedJob(_ job: DeferredCaptureJob, targets: [VideoTarget]) throws {
        guard job.idleCompleted else { return }
        scheduledCompositionJobs.remove(job.id)
        completedReadbacks[job.id] = CompletedReadback(urls: targets.map(\.url),
            photoIdentifiers: targets.compactMap { job.photoIdentifiers[$0.url.path] },
            originalIdentifiers: job.originalVideoURLs.compactMap { job.photoIdentifiers[$0.path] })
        let legacyURL = job.directory.appendingPathComponent("photo-library-pending.json")
        if fileManager.fileExists(atPath: legacyURL.path) {
            try retireLegacyJournal(at: legacyURL)
        }
        let journal = journalURL(for: job)
        // RELFIX1123: written before the journal goes, so a kill or suspension before the 30 s removal never
        // leaves a journal-less folder that the next launch adopts and saves to Photos a second time.
        if !job.photoIdentifiers.isEmpty {
            do {
                try Self.writeRetiredTake(in: job.directory, jobID: job.id)
            } catch {
                CameraDiagnostics.shared.record(error: error, event: "RELFIX1123_retired_marker_write_failed",
                                                fields: ["job_id": job.id.uuidString])
            }
        }
        if fileManager.fileExists(atPath: journal.path) {
            try fileManager.removeItem(at: journal)
        }
        let mapCache = Self.mapCacheDirectory(for: job)
        if fileManager.fileExists(atPath: mapCache.path) {
            try fileManager.removeItem(at: mapCache)
        }
        // Keep DeferredOutputs and the staged final sensor files. The
        // controller may still use returned URLs for recentResult/thumbnail;
        // Photos assets are never deleted here.
        if job.pipConfiguration != nil {
            NotificationCenter.default.post(name: .shotGuideCompositionCompleted, object: job.id)
        }
    }
}
