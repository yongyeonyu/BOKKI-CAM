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

/// STORCLR1104: what Free Up Storage may remove.
struct CaptureStorageCleanupSummary: Sendable, Equatable {
    var removableBytes: Int64 = 0
    var unsavedBytes: Int64 = 0
    var unsavedCount = 0
}

enum CaptureStorageCleanupKind: Sendable, Equatable {
    /// Finished, or failed after its originals reached Photos.
    case removable
    /// A failed take whose originals never reached Photos: this is the only copy.
    case unsaved
    case keep
}

struct CaptureStorageCleanupEntry: Sendable {
    let url: URL
    let kind: CaptureStorageCleanupKind
    let jobID: UUID?
    let bytes: Int64
}

enum CaptureStorageCleanupPolicy {
    /// A take without a journal may still be between Stop and its queue entry, or back a recent thumbnail.
    static let minimumAgeSeconds: TimeInterval = 3_600

    static func classify(hasJournal: Bool, journalReadable: Bool, isBusy: Bool, finished: Bool, failed: Bool,
                         originalsInPhotos: Bool, hasPendingManifest: Bool, ageSeconds: TimeInterval,
                         awaitsApproval: Bool = false) -> CaptureStorageCleanupKind {
        // FINISH1105: the user has not answered yet; its working copy is what Finish would render from.
        if isBusy || awaitsApproval { return .keep }
        if hasPendingManifest { return .unsaved }
        guard hasJournal else { return ageSeconds >= minimumAgeSeconds ? .removable : .keep }
        guard journalReadable else { return .unsaved }
        if finished { return .removable }
        guard failed else { return .keep }
        return originalsInPhotos ? .removable : .unsaved
    }
}

extension CaptureStorageCleanupPolicy {
    /// STORCLR1106 (user): measurement runs write reports into Documents, which the Files app shows. A launch the user
    /// opened removes them; a measurement launch has already had its report copied off. `AirPods Audio` is a feature's output.
    static func removeTestReports() {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              let entries = try? FileManager.default.contentsOfDirectory(at: documents, includingPropertiesForKeys: nil) else { return }
        var removed = 0
        for url in entries where isTestReport(url.lastPathComponent) {
            if (try? FileManager.default.removeItem(at: url)) != nil { removed += 1 }
        }
        if removed > 0 { CameraDiagnostics.shared.record("test_reports_removed", fields: ["count": String(removed)]) }
    }

    /// Report folders are named by request ID (capitals and digits, e.g. PERF1011A1); the rest are known debug dumps.
    static func isTestReport(_ name: String) -> Bool {
        let known: Set<String> = ["PortraitDebug", "CARRYTEST.txt", "HITTEST.txt", "MPRECT.txt", "ZEBDBG.txt", "PNGTEST.txt",
                                  "fix26-diag-tail.jsonl"]
        if known.contains(name) { return true }
        let stem = name.split(separator: "-").first.map(String.init) ?? name
        // REVIEW1111: Documents is open in Files. A request ID has letters and digits, so a file the user put there
        // (`2025-06-trip.mov`) is not one; CALIB1101 holds the calibration shots the app keeps on purpose.
        guard stem != "CALIB1101" else { return false }
        return stem.count >= 4 && stem.allSatisfy { ("A"..."Z").contains($0) || ("0"..."9").contains($0) }
            && stem.contains(where: { ("0"..."9").contains($0) }) && stem.contains(where: { ("A"..."Z").contains($0) })
    }
}

actor DeferredCaptureProcessing {
    static let shared = DeferredCaptureProcessing()

    private enum MediaKind: Sendable {
        case video
        case audio
    }

    enum ProcessingError: Error, LocalizedError, Sendable {
        case jobNotFound(UUID)
        case invalidJob(String)
        case missingInput(URL)
        case photoLibraryPermissionRequired
        case photoLibrarySaveIncomplete
        case resourceConstrained
        case mapCacheUnavailable(String)
        case mapCacheCorrupted(String)
        case permanent(String)

        var errorDescription: String? {
            switch self {
            case .jobNotFound(let id): "deferred capture job not found: \(id.uuidString)"
            case .invalidJob(let reason): "invalid deferred capture job: \(reason)"
            case .missingInput(let url): "deferred capture input is missing: \(url.path)"
            case .photoLibraryPermissionRequired: "Photo Library permission is not granted"
            case .photoLibrarySaveIncomplete: "Photo Library save readback is incomplete"
            case .resourceConstrained: "processing waits for recording, app activity, memory, power, or thermal resources"
            case .mapCacheUnavailable(let reason):
                reason.isEmpty ? "Ride HUD map snapshots are not ready" : reason
            case .mapCacheCorrupted(let reason):
                reason.isEmpty ? "Ride HUD map snapshot cache is corrupted" : reason
            case .permanent(let reason): reason
            }
        }

        var isMapCacheCorruption: Bool {
            if case .mapCacheCorrupted = self { return true }
            return false
        }
    }

    private struct VideoTarget: Sendable {
        let key: String
        let url: URL
    }

    private struct PriorityRunResult: Sendable {
        let job: DeferredCaptureJob
        let targets: [VideoTarget]
        let savedURLs: [URL]
    }

    private let fileManager = FileManager.default
    private let journalStore = DeferredCaptureJournalStore()
    private let dualAspectProcessor = DualAspectVideoProcessor(usesSoftwareRenderer: true)
    private let foregroundDualAspectProcessor = DualAspectVideoProcessor(usesSoftwareRenderer: false)
    private let pipProcessor = DualCapturePiPVideoProcessor(usesSoftwareRenderer: true)
    private let foregroundPiPProcessor = DualCapturePiPVideoProcessor(usesSoftwareRenderer: false)
    private let denoisedProcessor = CameraDenoisedVideoProcessor(usesSoftwareRenderer: false)
    private let backgroundDenoisedProcessor = CameraDenoisedVideoProcessor(usesSoftwareRenderer: true)
    // The priority LUT pass is user-visible and benefits from the GPU. The
    // idle composition processors remain software-rendered to avoid competing
    // with the capture session while the device is busy.
    private let lutVideoProcessor = CameraLUTVideoProcessor(usesSoftwareRenderer: false)
    private let backgroundLUTVideoProcessor = CameraLUTVideoProcessor(usesSoftwareRenderer: true)
    private let hudVideoProcessor = RideHUDVideoProcessor(usesSoftwareRenderer: true)
    private let foregroundHUDVideoProcessor = RideHUDVideoProcessor(usesSoftwareRenderer: false)
    private let audioProcessor = AudioCompanionMovieProcessor()
    // RESOPT1002: A recovery pass can finish between enqueue and the foreground request.
    // Retain only small completion readbacks so that request does not render/save twice.
    private struct CompletedReadback: Sendable {
        let urls: [URL]
        let photoIdentifiers: [String]
        let originalIdentifiers: [String]
    }
    private var completedReadbacks = CaptureCompletionCache<UUID, CompletedReadback>(capacity: 32)
    private var isBusy = false
    private var originalSaveTasks: [UUID: Task<[String], Error>] = [:]
    private var priorityQueueJobs: Set<UUID> = []
    private var activeQueueJob: UUID?
    private var activeQueueStartedAt: Date?
    private var autoRetryAttempts = CaptureProcessingRetryState<UUID>()
    private var activeQueueStage = "Waiting"
    private var compositionProgress: [UUID: Double] = [:]
    private var compositionProgressCallbacks: [UUID: @Sendable (Double) -> Void] = [:]
    private var compositionGPUJobs = Set<UUID>()
    private var journalURLsByJobID: [UUID: URL] = [:]
    private struct QueueJournalEntry {
        let modified: Date?
        let size: Int?
        let job: DeferredCaptureJob
    }
    private var queueJournalCache: [URL: QueueJournalEntry] = [:]
    /// SAVEHW1101: composition jobs that started rendering on the GPU because the app was on screen.
    /// iOS takes the GPU away when the app leaves, so such a job restarts on the CPU renderer.
    private var foregroundGPUCompositionJobs = Set<UUID>()
    private var interruptedForegroundGPUJobs = Set<UUID>()
    private var compositionJobs = Set<UUID>()
    private var scheduledCompositionJobs = Set<UUID>()
    private var priorityWaiterCount = 0
    private var mapPreparationTasks: [UUID: Task<Void, Never>] = [:]
    private var lifecycleObservers: [NSObjectProtocol] = []

    private init() {
        Task { [weak self] in
            await self?.installLifecycleObservers()
        }
    }

    private func installLifecycleObservers() {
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

    deinit {
        lifecycleObservers.forEach(NotificationCenter.default.removeObserver)
    }

    nonisolated static func usesSoftwareRendererForPriority(applicationState: UIApplication.State) -> Bool {
        applicationState != .active
    }

    private func usesSoftwareRendererForPriority() async -> Bool {
        await MainActor.run {
            Self.usesSoftwareRendererForPriority(
                applicationState: UIApplication.shared.applicationState
            )
        }
    }

    nonisolated static func mapCacheDirectory(for job: DeferredCaptureJob) -> URL {
        job.directory.appendingPathComponent("RideHUDMapSnapshots", isDirectory: true)
    }

    private var removedAbandonedScratch = false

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

    private func acquireProcessingSlot(priority: Bool) async throws {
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

    private func releaseProcessingSlot() {
        isBusy = false
    }

    private func cancelMapPreparationTasks() {
        mapPreparationTasks.values.forEach { $0.cancel() }
    }

    func enqueue(_ initialJob: DeferredCaptureJob) throws {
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
        if job.pipConfiguration != nil, !job.awaitsFinishApproval { scheduledCompositionJobs.insert(job.id) }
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

    #if SHOTGUIDE_RECORDING_ACCEPTANCE
    // Restored takes retain their original Photos creationDate. A physical
    // recovery probe therefore uses the durable identifiers, not launch time.
    func recordingAcceptanceCompletedPhotoIdentifiers(for jobID: UUID) -> [String]? {
        let arguments = ProcessInfo.processInfo.arguments
        guard LaunchArguments.contains(arguments, .uiTestRecordingRepeat),
              LaunchArguments.contains(arguments, .uiTestNoPreferencePersistence) else { return nil }
        if let completed = validCompletedReadback(for: jobID),
           let originals = try? verifiedOriginalIdentifiers(in: completed) {
            return Array(Set(completed.photoIdentifiers + originals)).sorted()
        }
        guard let job = loadNewJob(withID: jobID), job.idleCompleted else { return nil }
        let identifiers = Array(Set(job.photoIdentifiers.values)).sorted()
        guard !identifiers.isEmpty, identifiers.allSatisfy(photoAssetExists) else { return nil }
        return identifiers
    }
    #endif

    /// One worker owns the journal through every stage. OS expiration cancels
    /// rendering, but cannot discard raw movies or the recorded layout/HUD data.
    func processComposition(jobID: UUID, allowsGPU: Bool = false, progress: @escaping @Sendable (Double) -> Void) async -> Bool {
        let finished = await runComposition(jobID: jobID, allowsGPU: allowsGPU, progress: progress)
        guard !finished, interruptedForegroundGPUJobs.remove(jobID) != nil, !Task.isCancelled else { return finished }
        CameraDiagnostics.shared.record("deferred_gpu_interrupted_restarting_on_cpu", fields: ["job_id": jobID.uuidString])
        return await runComposition(jobID: jobID, allowsGPU: allowsGPU, progress: progress)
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
            _ = try await saveOriginals(jobID: jobID)
            try Task.checkCancellation()
            try await acquireProcessingSlot(priority: true)
            defer { releaseProcessingSlot() }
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
    private func dualAspectRenderer(for job: DeferredCaptureJob) async -> DualAspectVideoProcessor {
        if compositionGPUJobs.contains(job.id) { return foregroundDualAspectProcessor }
        if await usesSoftwareRendererForPriority() { return dualAspectProcessor }
        if compositionJobs.contains(job.id) { foregroundGPUCompositionJobs.insert(job.id) }
        return foregroundDualAspectProcessor
    }

    private func reportCompositionProgress(_ jobID: UUID, _ fraction: Double) {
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
            guard let job = try? loadJob(at: url) else { return true }
            return job.blockedReason == nil && job.backgroundCompositionEnabled && !job.awaitsFinishApproval
        }) {
            return true
        }
        return !journalURLs(named: "photo-library-pending.json").isEmpty
    }

    private func process(job initialJob: DeferredCaptureJob) async throws {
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
    private func runForegroundStage(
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

    private func startMapPreparationIfNeeded(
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

    private func videoDuration(for sourceURL: URL) async throws -> Double {
        let duration = try await AVURLAsset(url: sourceURL).load(.duration)
        guard duration.isNumeric, duration.seconds > 0 else {
            throw ProcessingError.mapCacheUnavailable(
                "Ride HUD map source video duration is invalid"
            )
        }
        return duration.seconds
    }

    private func hudCommonStartSeconds(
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

    private func hasRenderableLUT(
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

    private func validCompletedReadback(for id: UUID) -> CompletedReadback? {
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

    private func verifiedOriginalIdentifiers(in completed: CompletedReadback) throws -> [String] {
        // RESOPT1002: A user may delete an original while retaining the final composite.
        guard completed.originalIdentifiers.allSatisfy(photoAssetExists) else {
            throw ProcessingError.photoLibrarySaveIncomplete
        }
        return completed.originalIdentifiers
    }

    private func retireCompletedJob(_ job: DeferredCaptureJob, targets: [VideoTarget]) throws {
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

    private func saveOriginalAssets(_ initialJob: DeferredCaptureJob) async throws -> DeferredCaptureJob {
        var job = initialJob
        try Task.checkCancellation()
        for url in job.originalVideoURLs where fileManager.fileExists(atPath: url.path) {
            try applyFileProtection(to: url)
        }
        guard job.storagePolicy == .originalAndProcessed else {
            try writeJournal(job)
            return job
        }
        // A18MIC1005: dualRoute can suspend AVCapture directional audio while
        // AVAudioEngine captures the chosen AirPods/iPhone tracks independently.
        // Retain the raw movies; restore only missing audio in the Photos copy.
        var sources = job.originalVideoURLs
        var originalIdentities: [String: URL] = [:]
        if let plan = job.airPodsAudioPlan, plan.take.failure == nil {
            for (index, raw) in job.originalVideoURLs.enumerated() {
                try Task.checkCancellation()
                guard try await AVURLAsset(url: raw).loadTracks(withMediaType: .audio).isEmpty else { continue }
                let key = "original.\(index).independent-audio"
                let destination = stageURL(job: job, key: key, fileExtension: "mov")
                let prepared: URL
                let reusable = try await reusableVideoOutput(job: job, key: key, expectedURL: destination)
                if let reusable,
                   !(try await AVURLAsset(url: reusable.url).loadTracks(withMediaType: .audio).isEmpty) {
                    job = reusable.job
                    prepared = reusable.url
                } else {
                    // A video-only checkpoint is not a completed audio recovery.
                    // Remove this derived stage so copyGenerated can publish the
                    // replacement; the raw movie and Photos identity stay intact.
                    job.completedOutputs.removeValue(forKey: key)
                    if fileManager.fileExists(atPath: destination.path) {
                        try fileManager.removeItem(at: destination)
                    }
                    try writeJournal(job)
                    let scratch = try makeScratchDirectory(job: job, label: key)
                    defer { try? fileManager.removeItem(at: scratch) }
                    let rendered = try await AirPodsMovieAudio.render(source: raw,
                        destination: scratch.appendingPathComponent("microphones.mov"), plan: plan)
                    let saved = try checkpointGeneratedStage(rendered, key: key,
                                                             expectedURL: destination, job: job)
                    job = saved.job
                    prepared = saved.url
                }
                sources[index] = prepared
                originalIdentities[prepared.path] = raw
                CameraDiagnostics.shared.record("original_independent_audio_attached", fields: [
                    "sensor_index": String(index), "video_reencoded": "false", "raw_source_preserved": "true",
                    "sources": plan.take.tracks.map { $0.role.rawValue }.joined(separator: ",")
                ])
            }
        }
        let updates = try await saveArtifacts(
            sources,
            kind: .video,
            job: job,
            originalIdentities: originalIdentities,
            naming: .original
        )
        job.photoIdentifiers.merge(updates) { _, new in new }
        try writeJournal(job)
        return job
    }

    private func attachAirPodsAudio(_ targets: [VideoTarget], job initial: DeferredCaptureJob)
        async throws -> (job: DeferredCaptureJob, targets: [VideoTarget]) {
        guard let plan = initial.airPodsAudioPlan else { return (initial, targets) }
        if let failure = plan.take.failure {
            // AIRDROP1018A: a failed independent AirPods recording (for example no frames while the
            // Bluetooth route re-negotiated) must not turn a good video into an error. The movie
            // keeps its own captured audio; only the extra AirPods version is skipped.
            CameraDiagnostics.shared.record("airpods_audio_skipped", fields: ["reason": failure])
            return (initial, targets)
        }
        var job = initial
        var outputs: [VideoTarget] = []
        for target in targets {
            try Task.checkCancellation()
            let key = target.key + ".airpods"
            let destination = stageURL(job: job, key: key, fileExtension: "mov")
            if target.url == destination {
                outputs.append(target)
                continue
            }
            if let reusable = try await reusableVideoOutput(job: job, key: key, expectedURL: destination) {
                job = reusable.job
                outputs.append(VideoTarget(key: target.key, url: destination))
                continue
            }
            var offset = 0.0
            if target.key.contains("pip") {
                offset = job.correctedPiPCommonStartOffsetSeconds ?? 0
            } else if let offsets = job.correctedVideoOffsetsFromCommonStart {
                let index = target.key.hasPrefix("video.1") ? 1 : 0
                if offsets.indices.contains(index) { offset = offsets[index] }
            }
            var multiplier = 1.0
            if job.slowMotion, !job.timeLapse, let original = job.originalVideoURLs.first {
                let sourceAsset = AVURLAsset(url: original)
                if let video = try await sourceAsset.loadTracks(withMediaType: .video).first {
                    let fps = Double(try await video.load(.nominalFrameRate))
                    multiplier = max((fps > 0 ? fps : 120) / 30, 2)
                }
            }
            let scratch = try makeScratchDirectory(job: job, label: key)
            defer { try? fileManager.removeItem(at: scratch) }
            let rendered = try await AirPodsMovieAudio.render(source: target.url,
                destination: scratch.appendingPathComponent("microphones.mov"), plan: plan, outputStartOffset: offset, durationMultiplier: multiplier)
            let saved = try checkpointGeneratedStage(rendered, key: key, expectedURL: destination, job: job)
            job = saved.job
            outputs.append(VideoTarget(key: target.key, url: destination))
        }
        return (job, outputs)
    }

    private func saveFinalTargets(
        _ targets: [VideoTarget],
        job initialJob: DeferredCaptureJob,
        gradedSides: Bool = false
    ) async throws -> DeferredCaptureJob {
        var job = initialJob
        for (index, target) in targets.enumerated() {
            try Task.checkCancellation()
            let updates = try await saveArtifacts([target.url], kind: .video, job: job,
                                                  naming: gradedSides ? .gradedSide(index: index) : .processed(index: index))
            job.photoIdentifiers.merge(updates) { _, new in new }
            job.completedOutputs["\(target.key).final"] = target.url
            try writeJournal(job)
        }
        // AIRWAV1019: with AirPods, also keep the AirPods microphone as its own WAV in the
        // Files app, named like the saved movie. A WAV failure never fails the video.
        // Single-sensor takes only: dual/PiP takes carry corrected start offsets that the WAV
        // does not apply, so it would drift from the movie's embedded AirPods audio.
        if let plan = job.airPodsAudioPlan, plan.take.failure == nil,
           !job.slowMotion, !job.timeLapse, targets.count == 1, let first = targets.first,
           job.correctedPiPCommonStartOffsetSeconds == nil, job.correctedVideoOffsetsFromCommonStart == nil {
            await exportAirPodsWAV(video: first.url, plan: plan,
                                   capturedAt: stableCreationDate(for: first.url, job: job))
        }
        return job
    }

    /// Documents is visible in the Files app (UIFileSharingEnabled / LSSupportsOpeningDocumentsInPlace).
    private static let airPodsWAVStampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()

    private func exportAirPodsWAV(video: URL, plan: AirPodsMovieAudioPlan, capturedAt: Date) async {
        do {
            let documents = try fileManager.url(for: .documentDirectory, in: .userDomainMask,
                                                appropriateFor: nil, create: true)
            let folder = documents.appendingPathComponent("AirPods Audio", isDirectory: true)
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            // AIRWAV1019: a readable name from the take's capture time. Photos shows the movie
            // with its date and time, and the internal Photos filename (ShotGuide-<hash>-...) is
            // not visible to the user. The same capture time gives the same name on a retry.
            let stamp = Self.airPodsWAVStampFormatter.string(from: capturedAt)
            let destination = folder.appendingPathComponent("BOKKI-\(stamp).wav")
            guard !fileManager.fileExists(atPath: destination.path) else { return }
            let scratch = folder.appendingPathComponent(".\(UUID().uuidString).wav")
            defer { try? fileManager.removeItem(at: scratch) }
            _ = try await AirPodsMovieAudio.renderAirPodsWAV(video: video, destination: scratch, plan: plan)
            try fileManager.moveItem(at: scratch, to: destination)
            CameraDiagnostics.shared.record("airpods_wav_saved", fields: [
                "filename": destination.lastPathComponent
            ])
        } catch is CancellationError {
            // Leave the WAV for the next run of this job; the AirPods tracks are still staged.
            CameraDiagnostics.shared.record("airpods_wav_cancelled")
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "airpods_wav_failed")
        }
    }

    private func saveLegacyDerivedAssets(_ initialJob: DeferredCaptureJob) async throws -> DeferredCaptureJob {
        var job = initialJob
        guard let legacyState = job.legacyState else { return job }
        for (index, url) in legacyState.derivedVideoURLs.enumerated() {
            try Task.checkCancellation()
            job = try await saveInputStage(
                url,
                key: "legacy.video.\(index)",
                kind: .video,
                job: job
            )
        }
        for (index, url) in legacyState.derivedAudioURLs.enumerated() {
            try Task.checkCancellation()
            job = try await saveInputStage(
                url,
                key: "legacy.audio.\(index)",
                kind: .audio,
                job: job
            )
        }
        job.legacyState = nil
        try writeJournal(job)
        return job
    }

    private func processAudio(_ initialJob: DeferredCaptureJob) async throws -> DeferredCaptureJob {
        guard let plan = initialJob.audioPlan else { return initialJob }
        var job = initialJob
        let fileLines = [
            CameraCaptureController.photoLibraryOriginalFilename(
                for: plan.baseManifest.backVideoURL
            ),
            CameraCaptureController.photoLibraryOriginalFilename(
                for: plan.baseManifest.frontVideoURL
            )
        ]

        for (routeID, url) in plan.exportedWAVURLs.sorted(by: { $0.key < $1.key }) {
            try Task.checkCancellation()
            job = try checkpointInputStage(
                url,
                key: "audio.wav.\(safeComponent(routeID))",
                kind: .audio,
                job: job
            )
        }

        for source in plan.unusedRouteSources.sorted(by: { $0.routeID < $1.routeID }) {
            let key = "audio.companion.\(safeComponent(source.routeID))"
            let expectedURL = stageURL(job: job, key: key, fileExtension: "mov")
            if let reusable = try await reusableVideoOutput(
                job: job,
                key: key,
                expectedURL: expectedURL
            ) {
                job = reusable.job
                continue
            }
            try checkIdleResources()
            let scratch = try makeScratchDirectory(job: job, label: key)
            defer { try? fileManager.removeItem(at: scratch) }
            let wavCopy = try copyInput(
                source.sourceURL,
                to: scratch.appendingPathComponent("microphone.wav")
            )
            let position = plan.baseManifest.audioStems.first {
                $0.routeID == source.routeID
            }?.sourcePosition
            let microphoneName: String = switch position {
            case "front": "Front Microphone"
            case "back": "Back Microphone"
            case "bottom": "Bottom Microphone"
            default: "Microphone (\(source.routeID))"
            }
            let result = try await audioProcessor.process(
                wavURL: wavCopy,
                displayLines: fileLines + ["Microphone: \(microphoneName)"],
                metadataSnapshot: job.metadataSnapshot?.addingMediaFields([
                    "outputRole": "unusedAudioCompanion",
                    "audioRouteID": source.routeID
                ])
            )
            try Task.checkCancellation()
            let saved = try checkpointGeneratedStage(
                result.movieURL,
                key: key,
                expectedURL: expectedURL,
                job: job
            )
            job = saved.job
        }

        guard !plan.deliveredRouteIDs.isEmpty else { return job }
        let expectedRoutes = Set(plan.deliveredRouteIDs)
        let actualRoutes = Set(plan.finalMixSources.map(\.routeID))
        guard expectedRoutes == actualRoutes, !plan.finalMixSources.isEmpty else {
            throw ProcessingError.permanent("final mix audio sources do not match the recorded routes")
        }
        let finalKey = "audio.finalMix"
        let finalExpectedURL = stageURL(job: job, key: finalKey, fileExtension: "mov")
        if job.finalMixHostStartSeconds == nil {
            job.finalMixHostStartSeconds = plan.baseManifest.commonStartSeconds
                + (try await audioProcessor.finalMixCommonOriginSeconds(sources: plan.finalMixSources))
            try writeJournal(job)
        }
        if let reusable = try await reusableVideoOutput(
            job: job,
            key: finalKey,
            expectedURL: finalExpectedURL
        ) {
            return reusable.job
        }
        try checkIdleResources()
        let finalMix = try await audioProcessor.processFinalMixWithReport(
            sources: plan.finalMixSources,
            outputURL: finalExpectedURL,
            metadataSnapshot: job.metadataSnapshot?.addingMediaFields([
                "outputRole": "finalMix",
                "audioRouteIDs": plan.finalMixSources.map(\.routeID).joined(separator: ","),
                "audioSynthesis": ClearSceneSynchronizedMixer.algorithm
            ]),
            displayLines: fileLines + [
                "Synthesis: \(ClearSceneSynchronizedMixer.algorithm)"
            ]
        )
        try Task.checkCancellation()
        job.finalMixHostStartSeconds = plan.baseManifest.commonStartSeconds + finalMix.commonOriginSeconds
        return try checkpointGeneratedStage(
            finalMix.movieURL,
            key: finalKey,
            expectedURL: finalExpectedURL,
            job: job
        ).job
    }

    /// DASLOW1107: the LUT a native two-lens Dual Aspect bakes into its crops, when it is a plain full-frame
    /// grade. Regional, background-only, aperture, live-graded and PiP-composited takes keep their own stage.
    private func independentDualAspectCropGrade(for job: DeferredCaptureJob) async throws -> DualAspectLUTGrade? {
        guard job.independentDualAspectSourcesAreNative, job.independentDualAspectConfiguration != nil,
              !job.lutBakedLive, !job.compositesLUTInPiP, job.regionalLUT == nil, job.lutScope == .fullFrame,
              !(job.softwareApertureFNumber.map { SoftwareApertureRenderer.hasEffect(fNumber: $0) } ?? false),
              let item = try await resolveLUT(for: job), hasRenderableLUT(in: job, item: item) else { return nil }
        return DualAspectLUTGrade(item: item, intensity: job.lutIntensity, sensor: job.metadataSnapshot?.sensorContext)
    }

    private func processBaseVideos(
        _ initialJob: DeferredCaptureJob,
        sourceTargets: [VideoTarget]? = nil,
        cropGrade: DualAspectLUTGrade? = nil
    ) async throws -> (job: DeferredCaptureJob, targets: [VideoTarget]) {
        var job = initialJob
        var targets: [VideoTarget] = []
        let sensors = sourceTargets ?? job.originalVideoURLs.enumerated().map {
            VideoTarget(key: "video.\($0.offset)", url: $0.element)
        }

        if let plan = job.dualAspectPlan {
            let result = try await processSharedDualAspect(
                plan,
                sourceURL: sensors.first?.url ?? plan.sourceURL,
                job: job
            )
            job = result.job
            targets.append(contentsOf: result.targets)
        }
        if job.independentDualAspectSourcesAreNative,
           job.independentDualAspectPriorityOutputsAreComplete,
           sourceTargets?.allSatisfy({ $0.key.hasPrefix("dual.independent.") }) == true {
            targets = sourceTargets ?? []
            return (job, targets)
        }
        if let configuration = job.independentDualAspectConfiguration {
            let result = try await processIndependentDualAspect(
                configuration,
                sourceTargets: sensors,
                job: job,
                grade: cropGrade
            )
            job = result.job
            targets.append(contentsOf: result.targets)
        }
        if targets.isEmpty {
            targets = sensors
        }
        return (job, targets)
    }

    private func processSharedDualAspect(
        _ plan: PendingDualAspectProcessingPlan,
        sourceURL: URL,
        job initialJob: DeferredCaptureJob
    ) async throws -> (job: DeferredCaptureJob, targets: [VideoTarget]) {
        var job = initialJob
        let verticalKey = "dual.shared.vertical"
        let horizontalKey = "dual.shared.horizontal"
        let verticalURL = stageURL(job: job, key: verticalKey, fileExtension: "mov")
        let horizontalURL = stageURL(job: job, key: horizontalKey, fileExtension: "mov")
        var vertical = try await reusableVideoOutput(
            job: job,
            key: verticalKey,
            expectedURL: verticalURL
        )
        job = vertical?.job ?? job
        var horizontal = try await reusableVideoOutput(
            job: job,
            key: horizontalKey,
            expectedURL: horizontalURL
        )
        job = horizontal?.job ?? job
        if vertical == nil || horizontal == nil {
            try checkIdleResources()
            let scratch = try makeScratchDirectory(job: job, label: "dual.shared")
            defer { try? fileManager.removeItem(at: scratch) }
            let sourceCopy = try copyInput(
                sourceURL,
                to: scratch.appendingPathComponent("shared-source.mov")
            )
            let configuration = plan.configuration
            let set = try await (await dualAspectRenderer(for: job)).process(
                sourceURL: sourceCopy,
                verticalResolution: plan.appliedConfiguration?.appliedVerticalResolution
                    ?? configuration.verticalResolution,
                horizontalResolution: plan.appliedConfiguration?.appliedHorizontalResolution
                    ?? configuration.horizontalResolution,
                verticalFrameRate: plan.appliedConfiguration?.appliedVerticalFrameRate
                    ?? configuration.verticalFrameRate,
                horizontalFrameRate: plan.appliedConfiguration?.appliedHorizontalFrameRate
                    ?? configuration.horizontalFrameRate,
                verticalCenter: configuration.verticalCenter.point,
                horizontalCenter: configuration.appliedHorizontalCenter.point,
                sourceFraming: configuration.sourceFraming,
                verticalMirrored: configuration.verticalMirror,
                horizontalMirrored: configuration.horizontalMirror,
                verticalOrientation: configuration.verticalOrientation,
                horizontalOrientation: configuration.horizontalOrientation,
                metadataSnapshot: job.metadataSnapshot,
                rotationTimeline: plan.rotationTimeline
            )
            try Task.checkCancellation()
            if vertical == nil {
                vertical = try await reusableOrSaveGenerated(
                    set.vertical.fileURL,
                    key: verticalKey,
                    expectedURL: verticalURL,
                    job: job
                )
                job = vertical!.job
            }
            if horizontal == nil {
                horizontal = try await reusableOrSaveGenerated(
                    set.horizontal.fileURL,
                    key: horizontalKey,
                    expectedURL: horizontalURL,
                    job: job
                )
                job = horizontal!.job
            }
        }
        guard let vertical, let horizontal else {
            throw ProcessingError.invalidJob("shared Dual Aspect outputs are incomplete")
        }
        return (
            job,
            [
                VideoTarget(key: verticalKey, url: vertical.url),
                VideoTarget(key: horizontalKey, url: horizontal.url)
            ]
        )
    }

    private func processIndependentDualAspect(
        _ configuration: DualAspectPreviewConfiguration,
        sourceTargets: [VideoTarget],
        job initialJob: DeferredCaptureJob,
        grade: DualAspectLUTGrade? = nil
    ) async throws -> (job: DeferredCaptureJob, targets: [VideoTarget]) {
        guard sourceTargets.count >= 2 else {
            throw ProcessingError.permanent("independent Dual Aspect requires [back, front] originals")
        }
        var job = initialJob
        let verticalKey = "dual.independent.vertical"
        let horizontalKey = "dual.independent.horizontal"
        let verticalURL = stageURL(job: job, key: verticalKey, fileExtension: "mov")
        let horizontalURL = stageURL(job: job, key: horizontalKey, fileExtension: "mov")
        var vertical = try await reusableVideoOutput(
            job: job,
            key: verticalKey,
            expectedURL: verticalURL
        )
        job = vertical?.job ?? job
        var horizontal = try await reusableVideoOutput(
            job: job,
            key: horizontalKey,
            expectedURL: horizontalURL
        )
        job = horizontal?.job ?? job
        if vertical == nil || horizontal == nil {
            if job.independentDualAspectSourcesAreNative {
                try checkPriorityResources()
            } else {
                try checkIdleResources()
            }
            let scratch = try makeScratchDirectory(job: job, label: "dual.independent")
            defer { try? fileManager.removeItem(at: scratch) }
            // originalVideoURLs is always [back, front]; the processor's
            // vertical pane is front and its horizontal pane is back.
            let frontCopy = try copyInput(
                sourceTargets[1].url,
                to: scratch.appendingPathComponent("front.mov")
            )
            let backCopy = try copyInput(
                sourceTargets[0].url,
                to: scratch.appendingPathComponent("back.mov")
            )
            let derivatives = try await (await dualAspectRenderer(for: job)).process(
                verticalSourceURL: frontCopy,
                horizontalSourceURL: backCopy,
                verticalResolution: configuration.verticalResolution,
                horizontalResolution: configuration.horizontalResolution,
                verticalCenter: configuration.verticalCenter.point,
                horizontalCenter: configuration.appliedHorizontalCenter.point,
                metadataSnapshot: job.metadataSnapshot,
                grade: grade
            )
            if let grade {
                CameraDiagnostics.shared.record("dual_aspect_lut_graded_in_crop", fields: [
                    "lut": grade.item.id, "intensity": String(grade.intensity)
                ])
            }
            try Task.checkCancellation()
            if vertical == nil {
                vertical = try await reusableOrSaveGenerated(
                    derivatives.vertical.fileURL,
                    key: verticalKey,
                    expectedURL: verticalURL,
                    job: job
                )
                job = vertical!.job
            }
            if horizontal == nil {
                horizontal = try await reusableOrSaveGenerated(
                    derivatives.horizontal.fileURL,
                    key: horizontalKey,
                    expectedURL: horizontalURL,
                    job: job
                )
                job = horizontal!.job
            }
        }
        guard let vertical, let horizontal else {
            throw ProcessingError.invalidJob("independent Dual Aspect outputs are incomplete")
        }
        return (
            job,
            [
                VideoTarget(key: verticalKey, url: vertical.url),
                VideoTarget(key: horizontalKey, url: horizontal.url)
            ]
        )
    }

    private func processPiP(
        _ configuration: MultiCamPreviewConfiguration,
        sourceTargets: [VideoTarget],
        job initialJob: DeferredCaptureJob,
        hudContext: RideHUDVideoCompositingContext? = nil
    ) async throws -> (job: DeferredCaptureJob, target: VideoTarget) {
        guard sourceTargets.count >= 2 else {
            throw ProcessingError.permanent("PiP requires [back, front] originals")
        }
        let key = hudContext == nil ? "pip" : "pip.hud"
        let expectedURL = stageURL(job: initialJob, key: key, fileExtension: "mov")
        if let reusable = try await reusableVideoOutput(
            job: initialJob,
            key: key,
            expectedURL: expectedURL
        ) {
            return (reusable.job, VideoTarget(key: key, url: reusable.url))
        }
        try checkIdleResources()
        var job = initialJob
        let scratch = try makeScratchDirectory(job: job, label: key)
        defer { try? fileManager.removeItem(at: scratch) }
        let frontCopy = try copyInput(
            sourceTargets[1].url,
            to: scratch.appendingPathComponent("front.mov")
        )
        let backCopy = try copyInput(
            sourceTargets[0].url,
            to: scratch.appendingPathComponent("back.mov")
        )
        let finalMixURL = job.completedOutputs["audio.finalMix"]
            .flatMap { fileManager.fileExists(atPath: $0.path) ? $0 : nil }
        let finalMixOffset = job.finalMixHostStartSeconds.flatMap { origin in
            job.audioPlan.map { origin - $0.baseManifest.commonStartSeconds }
        }
        let correctedOffsets: [Double]?
        if job.correctedVideoURLs != nil {
            guard let offsets = job.correctedVideoOffsetsFromCommonStart,
                  offsets.count == 2, offsets.allSatisfy(\.isFinite) else {
                throw ProcessingError.permanent(
                    "Corrected PiP timeline offsets are unavailable; original and per-sensor outputs were preserved."
                )
            }
            correctedOffsets = offsets
        } else {
            correctedOffsets = nil
        }
        if let correctedOffsets {
            guard let window = try await DualCapturePiPVideoProcessor.correctedTimelineWindow(
                frontURL: frontCopy,
                backURL: backCopy,
                finalMixAudioURL: finalMixURL,
                configuration: configuration,
                offsetsFromCommonStart: correctedOffsets,
                finalMixAudioOffsetFromCommonStart: finalMixOffset
            ) else {
                throw ProcessingError.permanent(
                    "Corrected PiP media has no shared synchronized window; original and per-sensor outputs were preserved."
                )
            }
            job.correctedPiPCommonStartOffsetSeconds = window.commonStartSeconds
        }
        let resourcePlan = await videoResourcePlan(targets: sourceTargets, composition: true)
        // SAVEHW1101 (user: use the hardware): on screen the GPU renders, background composition or not.
        let useGPU = compositionGPUJobs.contains(job.id) || resourcePlan.usesGPU
        if useGPU, !compositionGPUJobs.contains(job.id) { foregroundGPUCompositionJobs.insert(job.id) }
        let processor = useGPU
            ? foregroundPiPProcessor : pipProcessor
        CameraDiagnostics.shared.record("video_processing_resources_selected", fields: [
            "job_id": job.id.uuidString, "stage": "pip",
            "renderer": useGPU ? "gpu" : "cpu",
            "export_workers": "1"
        ])
        // OUTDEF1103: the one encode of this take carries the look.
        let lookItem = job.compositesLUTInPiP ? try await resolveLUT(for: job) : nil
        let look = hasRenderableLUT(in: job, item: lookItem) ? lookItem : nil
        let output: URL
        do { output = try await Self.yieldingToCapture { [job] in
            try await processor.process(
                frontURL: frontCopy,
                backURL: backCopy,
                configuration: configuration,
                finalMixAudioURL: finalMixURL,
                metadataSnapshot: job.metadataSnapshot,
                correctedOffsetsFromCommonStart: correctedOffsets,
                finalMixAudioOffsetFromCommonStart: finalMixOffset,
                hudContext: hudContext,
                configurationTimeline: job.pipLayoutTimeline,
                requestedBitRate: job.compositionVideoBitRate,
                look: look,
                lookIntensity: job.lutIntensity,
                onProgress: { fraction in
                    Task { await self.reportCompositionProgress(initialJob.id, 0.20 + 0.75 * fraction) }
                }
            )
        } } catch {
            await saveOriginalsAfterCompositeFailure(job, error: error)
            throw error
        }
        try Task.checkCancellation()
        let saved = try checkpointGeneratedStage(
            output,
            key: key,
            expectedURL: expectedURL,
            job: job
        )
        job = saved.job
        return (job, VideoTarget(key: key, url: saved.url))
    }

    private func processVideoStages(
        _ initialJob: DeferredCaptureJob,
        targets: [VideoTarget],
        applyRetime: Bool,
        applyDenoise: Bool,
        applyLUT: Bool,
        applyHUD: Bool,
        applyVoiceIsolation: Bool = false,
        mapSnapshots: RideHUDMapSnapshotProvider.Snapshots? = nil
    ) async throws -> (job: DeferredCaptureJob, targets: [VideoTarget]) {
        var job = initialJob
        // LUTLIVE1101: a take graded live while recording is not graded a second time.
        let applyLUT = applyLUT && !initialJob.lutBakedLive
        // APRALL2801: the software-aperture blur is baked in the same LUT export
        // pass. When there is no LUT but blur is requested, run the pass with an
        // identity LUT so only the masked background blur is applied.
        let wantsSoftwareAperture = job.softwareApertureFNumber
            .map { SoftwareApertureRenderer.hasEffect(fNumber: $0) } ?? false
        let resolvedLUTItem = applyLUT ? try await resolveLUT(for: job) : nil
        let lutItem = resolvedLUTItem
            ?? ((applyLUT && wantsSoftwareAperture) ? CameraLUTItem(cube: LUTCatalog.identity3D()) : nil)
        let isBackgroundRenderer = await usesSoftwareRendererForPriority()
        // SAVEHW1101 (user: use the hardware): only an app off screen renders on the CPU.
        let useSoftwarePriorityRenderer = !compositionGPUJobs.contains(job.id) && isBackgroundRenderer
        if !useSoftwarePriorityRenderer, compositionJobs.contains(job.id), !compositionGPUJobs.contains(job.id) {
            foregroundGPUCompositionJobs.insert(job.id)
        }
        let denoiseProcessor = useSoftwarePriorityRenderer
            ? backgroundDenoisedProcessor
            : denoisedProcessor
        let lutProcessor = useSoftwarePriorityRenderer
            ? backgroundLUTVideoProcessor
            : lutVideoProcessor
        if let lutItem, lutItem.cube.descriptor.dimension == .oneD {
            throw ProcessingError.permanent("1D LUT video processing is unsupported")
        }
        // RESOPT1002: Only independent, stateless LUT exports share a task group, one export at a time (DAHANG1105).
        // Journals and Photos remain owned by this actor; source order is restored after rendering.
        if targets.count > 1, !applyRetime, !applyDenoise, !applyHUD, !applyVoiceIsolation,
           applyLUT, let lutItem, hasRenderableLUT(in: job, item: lutItem),
           !wantsSoftwareAperture, !useSoftwarePriorityRenderer, job.regionalLUT == nil, job.lutScope == .fullFrame {
            let plan = await videoResourcePlan(targets: targets)
            if plan.maximumConcurrentVideoExports > 1 {
                return try await processIndependentLUTTargets(job, targets: targets, item: lutItem)
            }
        }
        var resultTargets: [VideoTarget] = []
        // QPAUSE1031: queue progress counts each enabled stage as it starts, so the bar moves on the queue row.
        let stagesPerTarget = (applyRetime && job.slowMotion && !job.timeLapse ? 1 : 0)
            + (applyDenoise && job.denoise ? 1 : 0) + (applyVoiceIsolation && job.voiceIsolation ? 1 : 0)
            + (applyLUT && lutItem != nil ? 1 : 0) + (applyHUD && job.hud != nil ? 1 : 0)
        let stageTotal = Double(max(1, targets.count * stagesPerTarget))
        let progressJobID = job.id
        var stagesStarted = 0.0
        compositionProgress[progressJobID] = 0
        func stageStarted() {
            stagesStarted += 1
            reportCompositionProgress(progressJobID, 0.95 * (stagesStarted - 1) / stageTotal)
        }

        for target in targets {
            try Task.checkCancellation()
            var currentURL = target.url

            if applyRetime, job.slowMotion, !job.timeLapse {
                stageStarted()
                let key = "\(target.key).retime"
                let expectedURL = stageURL(job: job, key: key, fileExtension: "mov")
                if let reusable = try await reusableCheckpoint(
                    job: job,
                    key: key,
                    expectedURL: expectedURL
                ) {
                    job = reusable.job
                    currentURL = reusable.url
                } else {
                    activeQueueStage = key.hasSuffix(".denoise") ? "Noise Reduction" : (key.hasSuffix(".lut") ? "Color Grading" : "Retiming")
                    try checkPriorityResources()
                    let scratch = try makeScratchDirectory(job: job, label: key)
                    defer { try? fileManager.removeItem(at: scratch) }
                    let sourceCopy = try copyInput(
                        currentURL,
                        to: scratch.appendingPathComponent("source.mov")
                    )
                    let renderedURL = scratch.appendingPathComponent("retimed.mov")
                    try await retimeSlowMotion(
                        sourceURL: sourceCopy,
                        outputURL: renderedURL,
                        metadataSnapshot: job.metadataSnapshot
                    )
                    try Task.checkCancellation()
                    let saved = try checkpointGeneratedStage(
                        renderedURL,
                        key: key,
                        expectedURL: expectedURL,
                        job: job
                    )
                    job = saved.job
                    currentURL = saved.url
                }
            }

            if applyDenoise, job.denoise {
                stageStarted()
                let key = "\(target.key).denoise"
                let expectedURL = stageURL(job: job, key: key, fileExtension: "mov")
                if let reusable = try await reusableCheckpoint(
                    job: job,
                    key: key,
                    expectedURL: expectedURL
                ) {
                    job = reusable.job
                    currentURL = reusable.url
                } else {
                    activeQueueStage = key.hasSuffix(".denoise") ? "Noise Reduction" : (key.hasSuffix(".lut") ? "Color Grading" : "Retiming")
                    try checkPriorityResources()
                    let scratch = try makeScratchDirectory(job: job, label: key)
                    defer { try? fileManager.removeItem(at: scratch) }
                    let sourceCopy = try copyInput(
                        currentURL,
                        to: scratch.appendingPathComponent("source.mov")
                    )
                    do {
                        let metadataSnapshot = job.metadataSnapshot
                        let renderedURL = try await Self.yieldingToCapture {
                            try await denoiseProcessor.process(sourceURL: sourceCopy, metadataSnapshot: metadataSnapshot)
                        }
                        try Task.checkCancellation()
                        let saved = try checkpointGeneratedStage(
                            renderedURL,
                            key: key,
                            expectedURL: expectedURL,
                            job: job
                        )
                        job = saved.job
                        currentURL = saved.url
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        // SAVE270001: the original is already durable in Photos.
                        // Retain the failed correction for retry; do not label
                        // the uncorrected original as a completed derivative.
                        CameraDiagnostics.shared.record(
                            error: error,
                            event: "video_denoise_failed_original_preserved"
                        )
                        throw error
                    }
                }
            }

            // REVTOP1027: Apple voice isolation on the audio track; the video packets are copied.
            // The untouched source audio is kept in app storage ("original preserved").
            if applyVoiceIsolation, job.voiceIsolation {
                stageStarted()
                let key = "\(target.key).voice"
                let expectedURL = stageURL(job: job, key: key, fileExtension: "mov")
                if let reusable = try await reusableCheckpoint(
                    job: job,
                    key: key,
                    expectedURL: expectedURL
                ) {
                    job = reusable.job
                    currentURL = reusable.url
                } else if try await AVURLAsset(url: currentURL).loadTracks(withMediaType: .audio).isEmpty {
                    // VISKIP1029: a take with no audio track (a silent time-lapse, or a take whose
                    // audio never existed) has nothing to isolate. Throwing here kept the job in
                    // the queue forever and showed "The recording has no audio track" after every
                    // launch and after every later take; the original is already saved.
                    CameraDiagnostics.shared.record("voice_isolation_skipped_no_audio", fields: ["key": key])
                } else {
                    activeQueueStage = "Voice Isolation"
                    try checkPriorityResources()
                    let scratch = try makeScratchDirectory(job: job, label: key)
                    defer { try? fileManager.removeItem(at: scratch) }
                    let sourceCopy = try copyInput(
                        currentURL,
                        to: scratch.appendingPathComponent("source.mov")
                    )
                    do {
                        let renderedURL = try await VoiceIsolationProcessor.process(
                            movieURL: sourceCopy,
                            outputURL: scratch.appendingPathComponent("voice.mov"),
                            workingDirectory: scratch.appendingPathComponent("work", isDirectory: true),
                            originalAudioURL: try Self.originalAudioArchiveURL(job: job, key: target.key)
                        )
                        try Task.checkCancellation()
                        let saved = try checkpointGeneratedStage(
                            renderedURL,
                            key: key,
                            expectedURL: expectedURL,
                            job: job
                        )
                        job = saved.job
                        currentURL = saved.url
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        // Same rule as denoise: keep the job for retry, never label the
                        // unprocessed take as the voice-isolated derivative.
                        CameraDiagnostics.shared.record(
                            error: error,
                            event: "voice_isolation_failed_original_preserved"
                        )
                        throw error
                    }
                }
            }

            let shouldApplyLUT = applyLUT
                && (hasRenderableLUT(in: job, item: lutItem) || wantsSoftwareAperture)
            if shouldApplyLUT, let lutItem {
                stageStarted()
                let key = "\(target.key).lut"
                let expectedURL = stageURL(job: job, key: key, fileExtension: "mov")
                if let reusable = try await reusableCheckpoint(
                    job: job,
                    key: key,
                    expectedURL: expectedURL
                ) {
                    job = reusable.job
                    currentURL = reusable.url
                } else {
                    activeQueueStage = key.hasSuffix(".denoise") ? "Noise Reduction" : (key.hasSuffix(".lut") ? "Color Grading" : "Retiming")
                    try checkPriorityResources()
                    let scratch = try makeScratchDirectory(job: job, label: key)
                    defer { try? fileManager.removeItem(at: scratch) }
                    let sourceCopy = try copyInput(
                        currentURL,
                        to: scratch.appendingPathComponent("source.mov")
                    )
                    let rendered = try await Self.yieldingToCapture { [job] in
                        try await lutProcessor.process(
                            sourceURL: sourceCopy,
                            item: lutItem,
                            intensity: job.lutIntensity,
                            metadataSnapshot: job.metadataSnapshot,
                            backgroundOnly: job.lutScope == .background,
                            regionalLUT: job.regionalLUT,
                            softwareApertureFNumber: wantsSoftwareAperture
                                ? job.softwareApertureFNumber : nil
                        )
                    }
                    guard rendered.derivativeURL.standardizedFileURL
                        != sourceCopy.standardizedFileURL else {
                        throw ProcessingError.permanent(
                            "LUT renderer returned the ungraded source"
                        )
                    }
                    try Task.checkCancellation()
                    let saved = try checkpointGeneratedStage(
                        rendered.derivativeURL,
                        key: key,
                        expectedURL: expectedURL,
                        job: job
                    )
                    job = saved.job
                    currentURL = saved.url
                }
            }

            if applyHUD, let hud = job.hud {
                stageStarted()
                let key = "\(target.key).hud"
                let expectedURL = stageURL(job: job, key: key, fileExtension: "mov")
                if let reusable = try await reusableCheckpoint(
                    job: job,
                    key: key,
                    expectedURL: expectedURL
                ) {
                    job = reusable.job
                    currentURL = reusable.url
                } else {
                    try checkIdleResources()
                    let scratch = try makeScratchDirectory(job: job, label: key)
                    defer { try? fileManager.removeItem(at: scratch) }
                    let sourceCopy = try copyInput(
                        currentURL,
                        to: scratch.appendingPathComponent("source.mov")
                    )
                    let commonStartSeconds = hudCommonStartSeconds(for: target.key, job: job, hud: hud)
                    let hudProcessor = useSoftwarePriorityRenderer ? hudVideoProcessor : foregroundHUDVideoProcessor
                    let rendered = try await Self.yieldingToCapture { [job] in
                        try await hudProcessor.process(
                            sourceURL: sourceCopy,
                            style: hud.style,
                            measurementSystem: hud.measurementSystem,
                            timeline: hud.timeline,
                            commonStartSeconds: commonStartSeconds,
                            layout: hud.layout,
                            mapSnapshots: mapSnapshots,
                            metadataSnapshot: job.metadataSnapshot
                        )
                    }
                    try Task.checkCancellation()
                    let saved = try checkpointGeneratedStage(
                        rendered.fileURL,
                        key: key,
                        expectedURL: expectedURL,
                        job: job
                    )
                    job = saved.job
                    currentURL = saved.url
                }
            }

            resultTargets.append(VideoTarget(key: target.key, url: currentURL))
        }
        return (job, resultTargets)
    }

    private func videoResourcePlan(targets: [VideoTarget], composition: Bool = false) async -> MediaProcessingResourcePlan {
        var pixels: UInt64 = 0
        for target in targets {
            guard let tracks = try? await AVURLAsset(url: target.url).loadTracks(withMediaType: .video),
                  let track = tracks.first, let size = try? await track.load(.naturalSize),
                  size.width.isFinite, size.height.isFinite,
                  abs(size.width) <= 32_768, abs(size.height) <= 32_768 else {
                return .resolve(snapshot: ResourceSnapshot(), inputCount: 1, estimatedMemoryPerExport: 1,
                                isForeground: false, isRecording: true, hasGPU: false)
            }
            let count = UInt64(abs(size.width) * abs(size.height))
            pixels = composition ? pixels + count : max(pixels, count)
        }
        // Working estimate includes render buffers and framework overhead; retain half of
        // the process headroom for preview, encoders and the next capture.
        let memoryPerExport = 128 * UInt64(1_024 * 1_024) + pixels * 64
        let runtime = await MainActor.run {
            CameraDiagnostics.shared.refreshRuntimeResourceState()
            return (UIApplication.shared.applicationState == .active, CameraDiagnostics.shared.runtimeResourceSnapshot)
        }
        let info = ProcessInfo.processInfo
        let memory = UInt64(os_proc_available_memory())
        let thermal: DeviceThermalState = switch info.thermalState {
        case .nominal: .nominal
        case .fair: .fair
        case .serious: .serious
        case .critical: .critical
        @unknown default: .critical
        }
        let snapshot = ResourceSnapshot(activeProcessorCount: info.activeProcessorCount,
            thermalState: thermal, lowPowerMode: info.isLowPowerModeEnabled,
            hardwareCost: runtime.1?.cameraHardwareCost.map(Float.init),
            systemPressureCost: runtime.1?.cameraSystemPressureCost.map(Float.init),
            memoryPressure: DeviceHealthPolicy.memoryPressure(availableMemoryBytes: memory,
                                                              physicalMemoryBytes: info.physicalMemory),
            physicalMemoryBytes: info.physicalMemory, availableMemoryBytes: memory,
            hardwareEncoderCount: runtime.1?.codecs.filter(\.hardwareEncode).count ?? 1)
        let plan = MediaProcessingResourcePlan.resolve(snapshot: snapshot,
            inputCount: composition ? 1 : targets.count, estimatedMemoryPerExport: memoryPerExport,
            isForeground: runtime.0, isRecording: CameraProcessingActivity.shared.isCaptureActive,
            hasGPU: MTLCreateSystemDefaultDevice() != nil)
        CameraDiagnostics.shared.record("video_processing_resource_plan", fields: [
            "active_processor_count": String(info.activeProcessorCount), "available_memory_bytes": String(memory),
            "estimated_memory_per_export": String(memoryPerExport), "thermal_state": thermal.rawValue,
            "export_workers": String(plan.maximumConcurrentVideoExports), "gpu": String(plan.usesGPU)
        ])
        return plan
    }

    private struct LUTExportWork: Sendable {
        let index: Int
        let target: VideoTarget
        let expectedURL: URL
        let scratch: URL
        let input: URL
    }

    private func processIndependentLUTTargets(
        _ initialJob: DeferredCaptureJob, targets: [VideoTarget], item: CameraLUTItem
    ) async throws -> (job: DeferredCaptureJob, targets: [VideoTarget]) {
        var job = initialJob
        var results = targets
        var finishedExports = 0
        var work: [LUTExportWork] = []
        defer { work.forEach { try? fileManager.removeItem(at: $0.scratch) } }
        for (index, target) in targets.enumerated() {
            try Task.checkCancellation()
            let key = "\(target.key).lut"
            let expected = stageURL(job: job, key: key, fileExtension: "mov")
            if let reusable = try await reusableCheckpoint(job: job, key: key, expectedURL: expected) {
                job = reusable.job
                results[index] = VideoTarget(key: target.key, url: reusable.url)
            } else {
                let scratch = try makeScratchDirectory(job: job, label: key)
                do {
                    let input = try copyInput(target.url, to: scratch.appendingPathComponent("source.mov"))
                    work.append(LUTExportWork(index: index, target: target, expectedURL: expected, scratch: scratch, input: input))
                } catch {
                    try? fileManager.removeItem(at: scratch)
                    throw error
                }
            }
        }
        activeQueueStage = "Color Grading"
        let intensity = job.lutIntensity
        let metadata = job.metadataSnapshot
        let inputs = work
        try await withThrowingTaskGroup(of: (LUTExportWork, URL).self) { group in
            var next = 0
            func submit(_ input: LUTExportWork) {
                group.addTask {
                    try Task.checkCancellation()
                    let output = try await withThrowingTaskGroup(of: URL.self) { renderGroup in
                        renderGroup.addTask {
                            // Fresh actor/context isolates per-export mutable renderer state.
                            let renderer = CameraLUTVideoProcessor(usesSoftwareRenderer: false)
                            let rendered = try await renderer.process(sourceURL: input.input, item: item,
                                intensity: intensity, metadataSnapshot: metadata)
                            guard rendered.derivativeURL.standardizedFileURL != input.input.standardizedFileURL else {
                                throw ProcessingError.permanent("LUT renderer returned the ungraded source")
                            }
                            defer { try? FileManager.default.removeItem(at: rendered.derivativeURL) }
                            try Task.checkCancellation()
                            let staged = input.scratch.appendingPathComponent("lut-rendered.mov")
                            try FileManager.default.moveItem(at: rendered.derivativeURL, to: staged)
                            return staged
                        }
                        renderGroup.addTask {
                            while true {
                                try await Task.sleep(for: .milliseconds(200))
                                let info = ProcessInfo.processInfo
                                let active = await MainActor.run { UIApplication.shared.applicationState == .active }
                                let captureBlocks = CameraProcessingActivity.shared.isCaptureActive
                                    && !CompositedExportPause.hasPausableExport   // QUEUEHOLD1102
                                guard active, !captureBlocks,
                                      info.thermalState != .critical,
                                      CameraDiagnostics.currentMemoryPressure != .critical else {
                                    throw ProcessingError.resourceConstrained
                                }
                            }
                        }
                        defer { renderGroup.cancelAll() }
                        return try await renderGroup.next()!
                    }
                    try Task.checkCancellation()
                    return (input, output)
                }
            }
            // DAHANG1105: two of these at once stopped within the first frames on iPhone 18 and never finished
            // (4 of 4 runs, longest 15 minutes). One at a time wrote both in 38 s. Cause not traced.
            if let first = inputs.first {
                try checkPriorityResources()
                submit(first)
                next = 1
            }
            while let (input, output) = try await group.next() {
                try Task.checkCancellation()
                let saved = try checkpointGeneratedStage(output, key: "\(input.target.key).lut",
                    expectedURL: input.expectedURL, job: job)
                job = saved.job
                results[input.index] = VideoTarget(key: input.target.key, url: saved.url)
                finishedExports += 1
                reportCompositionProgress(job.id, 0.95 * Double(finishedExports) / Double(max(1, inputs.count)))
                if next < inputs.count {
                    try checkPriorityResources()
                    submit(inputs[next])
                    next += 1
                }
            }
        }
        return (job, results)
    }

    private func resolveLUT(for job: DeferredCaptureJob) async throws -> CameraLUTItem? {
        if let regional = job.regionalLUT, regional.hasEffect {
            if let cube = [regional.person, regional.background]
                .compactMap({ $0 })
                .first(where: { $0.descriptor.identifier != "identity" }) {
                return CameraLUTItem(cube: cube)
            }
        }
        if let cube = job.lutCube {
            return CameraLUTItem(cube: cube)
        }
        guard let identifier = job.dualAspectPlan?.lutIdentifier.map(CameraLUTPresets.currentIdentifier),   // LUTMERGE1103
              identifier != "identity",
              job.lutIntensity > 0 else {
            return nil
        }
        do {
            let items = try await CameraLUTLibrary().load()
            guard let item = items.first(where: { $0.id == identifier }) else {
                throw ProcessingError.permanent("migrated LUT is unavailable: \(identifier)")
            }
            return item
        } catch let error as ProcessingError {
            throw error
        } catch {
            throw ProcessingError.permanent("migrated LUT could not be loaded: \(identifier)")
        }
    }

    private func retimeSlowMotion(
        sourceURL: URL,
        outputURL: URL,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws {
        let asset = AVURLAsset(url: sourceURL)
        let duration = try await asset.load(.duration)
        guard duration.isNumeric, duration.seconds > 0 else {
            throw ProcessingError.invalidJob("slow-motion source duration is invalid")
        }

        let composition = AVMutableComposition()
        var sourceVideoTrack: AVAssetTrack?
        for mediaType in [AVMediaType.video, .audio] {
            guard let sourceTrack = try await asset.loadTracks(withMediaType: mediaType).first,
                  let targetTrack = composition.addMutableTrack(
                      withMediaType: mediaType,
                      preferredTrackID: kCMPersistentTrackID_Invalid
                  ) else { continue }
            if mediaType == .video { sourceVideoTrack = sourceTrack }
            try targetTrack.insertTimeRange(
                CMTimeRange(start: .zero, duration: duration),
                of: sourceTrack,
                at: .zero
            )
            if mediaType == .video {
                targetTrack.preferredTransform = try await sourceTrack.load(.preferredTransform)
            }
        }
        guard let sourceVideoTrack else {
            throw ProcessingError.invalidJob("slow-motion source has no video track")
        }
        let nominalFrameRate = Double(try await sourceVideoTrack.load(.nominalFrameRate))
        let capturedFrameRate = nominalFrameRate > 0 ? nominalFrameRate : 120
        let multiplier = max(capturedFrameRate / 30, 2)
        composition.scaleTimeRange(
            CMTimeRange(start: .zero, duration: duration),
            toDuration: CMTimeMultiplyByFloat64(duration, multiplier: multiplier)
        )
        try? fileManager.removeItem(at: outputURL)
        guard let exporter = AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetHighestQuality
        ) else {
            throw ProcessingError.invalidJob("slow-motion exporter could not be created")
        }
        let snapshot = metadataSnapshot?.addingMediaFields([
            "shotguideCapturedFrameRate": String(capturedFrameRate),
            "shotguideTimeScale": String(multiplier)
        ])
        if let snapshot {
            exporter.metadata = snapshot.quickTimeMetadataItems
        } else {
            exporter.metadata = try await asset.load(.metadata)
        }
        try await exporter.export(to: outputURL, as: .mov)
    }

    private func saveInputStage(
        _ sourceURL: URL,
        key: String,
        kind: MediaKind,
        job initialJob: DeferredCaptureJob
    ) async throws -> DeferredCaptureJob {
        guard fileManager.fileExists(atPath: sourceURL.path) else {
            throw ProcessingError.missingInput(sourceURL)
        }
        var job = initialJob
        let updates = try await saveArtifacts([sourceURL], kind: kind, job: job)
        job.photoIdentifiers.merge(updates) { _, new in new }
        job.completedOutputs[key] = sourceURL
        try writeJournal(job)
        return job
    }

    private func checkpointInputStage(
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

    private func reusableOrSaveGenerated(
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

    private func reusableCheckpoint(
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

    private func checkpointGeneratedStage(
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

    private func reusableVideoOutput(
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

    private func saveArtifacts(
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
            if let identifier = job.photoIdentifiers[identity.path],
               photoAssetExists(identifier) {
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
        let requestedPaths = Set(seenPaths)
        if pending.isEmpty {
            guard requestedPaths.isSubset(of: Set(updates.keys)) else {
                persistPhotoUpdates(updates, into: job)
                throw ProcessingError.photoLibrarySaveIncomplete
            }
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
                let output = await SaveFormatConverter.videoForSaving(item.url)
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
        persistPhotoUpdates(updates, into: job)
        guard requestedPaths.isSubset(of: Set(updates.keys)) else {
            if let transactionError { throw transactionError }
            throw ProcessingError.photoLibrarySaveIncomplete
        }
        return updates
    }

    private func existingPhotoIdentifier(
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

    private func photoAssetExists(_ identifier: String) -> Bool {
        PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).count == 1
    }

    private func persistPhotoUpdates(
        _ updates: [String: String],
        into job: DeferredCaptureJob
    ) {
        guard !updates.isEmpty else { return }
        var checkpoint = job
        checkpoint.photoIdentifiers.merge(updates) { _, new in new }
        try? writeJournal(checkpoint)
    }

    private func photoLibraryFilename(for url: URL) -> String {
        CameraCaptureController.photoLibraryOriginalFilename(for: url)
    }

    /// FILENAME1031: what a saved file is, for its readable Photos name.
    enum LibraryNaming {
        case original
        case processed(index: Int)
        /// OUTDEF1102: one camera's graded file in a take that also makes a composite.
        case gradedSide(index: Int)
    }

    private static let libraryStampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        return formatter
    }()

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

    private func stableCreationDate(for url: URL, job: DeferredCaptureJob) -> Date {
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

    private func checkPriorityResources() throws {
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
    private func saveOriginalsAfterCompositeFailure(_ job: DeferredCaptureJob, error: Error) async {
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

    private func checkIdleResources() throws {
        try checkPriorityResources()
    }

    /// QPAUSE1031: a long export stops as soon as capture starts; its stage reruns from the last checkpoint.
    nonisolated private static func yieldingToCapture<T: Sendable>(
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

    private func ensurePhotoLibraryAccess() async throws {
        let status = await requestPhotoLibraryAuthorizationIfNeeded()
        guard status == .authorized || status == .limited else {
            throw ProcessingError.photoLibraryPermissionRequired
        }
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

    private func usableVideo(at url: URL) async -> Bool {
        do {
            return try await !AVURLAsset(url: url)
                .loadTracks(withMediaType: .video)
                .isEmpty
        } catch {
            return false
        }
    }

    private func makeScratchDirectory(job: DeferredCaptureJob, label: String) throws -> URL {
        let directory = job.directory
            .appendingPathComponent(".scratch", isDirectory: true)
            .appendingPathComponent("\(safeComponent(label))-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// REVTOP1027: where a voice-isolated take keeps its untouched source audio. Outside the
    /// job directory, so it survives the job's cleanup.
    private static func originalAudioArchiveURL(job: DeferredCaptureJob, key: String) throws -> URL {
        try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        .appendingPathComponent("ShotGuide/OriginalAudio", isDirectory: true)
        .appendingPathComponent("\(job.id.uuidString)-\(key).m4a")
    }

    private func copyInput(_ sourceURL: URL, to destinationURL: URL) throws -> URL {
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

    private func copyGenerated(from sourceURL: URL, to destinationURL: URL) throws -> URL {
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

    private func applyFileProtection(to url: URL) throws {
        try journalStore.applyFileProtection(to: url)
    }

    private func stageURL(job: DeferredCaptureJob, key: String, fileExtension: String) -> URL {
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

    private func queueItem(for job: DeferredCaptureJob) -> CaptureProcessingQueueItem {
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
            : reason != nil ? (waiting ? "Waiting" : Self.failureStage(autoRetryAttempts.count(for: job.id))) : "Queued"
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

    private func queueOperations(for job: DeferredCaptureJob) -> [CaptureProcessingOperation] {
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
            if !Task.isCancelled { persistFailure(at: journalURL(for: job), error: error) }
            throw error
        }
    }

    /// QRETRY2801: a failed job is retried automatically up to this many times
    /// before it is shown as Failed. Counts are per app process.
    nonisolated static var maximumAutoRetryAttempts: Int { CaptureProcessingRetryState<UUID>.maximumAttempts }

    nonisolated static func failureStage(_ attempts: Int) -> String {
        CaptureProcessingRetryState<UUID>.failureStage(after: attempts)
    }

    /// STORCLR1104 (user): finished and failed takes keep their working files after Photos has its copy.
    func storageCleanupSummary() async -> CaptureStorageCleanupSummary {
        var summary = CaptureStorageCleanupSummary()
        for entry in await storageCleanupEntries() {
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
        var removed: Int64 = await DeferredPhotoProcessing.shared.removeFinishedJobs()
        for entry in await storageCleanupEntries()
        where entry.kind == .removable || (includingUnsaved && entry.kind == .unsaved) {
            // Off the actor: a take can be several GB. A job or take that started meanwhile is left alone.
            guard !CameraProcessingActivity.shared.isCaptureActive,
                  entry.jobID.map({ !isQueueJobBusy($0) }) ?? true else { continue }
            let url = entry.url
            let deleted = await Task.detached(priority: .utility) {
                (try? FileManager.default.removeItem(at: url)) != nil
            }.value
            if deleted { removed += entry.bytes }
            if let id = entry.jobID, deleted {
                autoRetryAttempts.reset(id)
                journalURLsByJobID[id] = nil
            }
        }
        CameraDiagnostics.shared.record("storage_cleanup_finished", fields: [
            "removed_bytes": String(removed), "including_unsaved": String(includingUnsaved)
        ])
        return removed
    }

    /// STORCLR1105 (user): a take's working files go as soon as Photos has it. The short wait lets the queue and
    /// its readback finish with the journal. A take missed here, for example while recording, goes at the next launch.
    private func scheduleFinishedTakeRemoval(_ job: DeferredCaptureJob) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            await self?.removeFinishedTake(job)
        }
    }

    /// Takes the job as it finished: by now the queue has retired its journal.
    private func removeFinishedTake(_ job: DeferredCaptureJob) async {
        let id = job.id
        guard !CameraProcessingActivity.shared.isCaptureActive, !isQueueJobBusy(id),
              job.idleCompleted, !job.photoIdentifiers.isEmpty,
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

    private func isQueueJobBusy(_ id: UUID) -> Bool {
        activeQueueJob == id || originalSaveTasks[id] != nil || priorityQueueJobs.contains(id)
            || compositionJobs.contains(id) || scheduledCompositionJobs.contains(id) || mapPreparationTasks[id] != nil
    }

    /// DASLOW1107 (iPhone 18: a Dual Aspect + Berlin take waited 46-54 s after its crops were done):
    /// the launch sweep (STORCLR1106) runs when the camera comes to rest, which is right after Stop.
    /// It read every take's journal and summed every file's size on this actor, 53 s on that phone,
    /// and the take's own save could not get back onto the actor until it ended. The scan now runs
    /// off the actor; only the busy-job set is read here, and removal still rechecks each job.
    private func storageCleanupEntries() async -> [CaptureStorageCleanupEntry] {
        let busy = busyQueueJobIDs()
        let store = journalStore
        return await Task.detached(priority: .utility) {
            Self.scanStorageCleanupEntries(store: store, busy: busy)
        }.value
    }

    private func busyQueueJobIDs() -> Set<UUID> {
        var ids = priorityQueueJobs.union(compositionJobs).union(scheduledCompositionJobs)
            .union(originalSaveTasks.keys).union(mapPreparationTasks.keys)
        if let activeQueueJob { ids.insert(activeQueueJob) }
        return ids
    }

    nonisolated private static func scanStorageCleanupEntries(
        store: DeferredCaptureJournalStore, busy: Set<UUID>
    ) -> [CaptureStorageCleanupEntry] {
        let fileManager = FileManager.default
        func loadJob(at url: URL) throws -> DeferredCaptureJob {
            let loaded = try store.readJob(at: url)
            return loaded.relocated ?? loaded.stored
        }
        guard let root = try? store.appSupportShotGuideRoot() else { return [] }
        var entries: [CaptureStorageCleanupEntry] = []
        let now = Date()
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
            let kind = CaptureStorageCleanupPolicy.classify(
                hasJournal: hasJournal, journalReadable: job != nil,
                isBusy: job.map { busy.contains($0.id) } ?? false,
                finished: job?.idleCompleted ?? false,
                failed: job.map { $0.blockedReason != nil || $0.lastError != nil } ?? false,
                originalsInPhotos: job.map { job in job.originalVideoURLs.allSatisfy { job.photoIdentifiers[$0.path] != nil } } ?? false,
                hasPendingManifest: fileManager.fileExists(atPath: take.appendingPathComponent("photo-library-pending.json").path),
                ageSeconds: age(take), awaitsApproval: job?.awaitsFinishApproval ?? false)
            entries.append(.init(url: take, kind: kind, jobID: job?.id, bytes: Self.storageBytes(at: take, fileManager: fileManager)))
        }
        // STORCLR1106 (user: nothing should stay behind): render outputs, Dual Aspect pairs, AirPods and isolated-voice
        // audio, interrupted recordings and log uploads are copies of what a job or Photos holds. They go an hour after
        // their last write, unless a journal that has not finished still names them.
        let live = liveJournalText(root: root, store: store, loadJob: loadJob)
        let loose = ["LUTVideos", "DualAspect", "AirPodsTakes", "OriginalAudio", "Diagnostics/Exports/PendingUploads"]
            .flatMap { children(root.appendingPathComponent($0, isDirectory: true)) }
            + children(fileManager.temporaryDirectory).filter { !$0.lastPathComponent.hasPrefix(".") }
        for url in loose {
            let named = live.contains { $0.contains(url.lastPathComponent) }
                || url.lastPathComponent.split(separator: "-").count >= 5 && live.contains { $0.contains(url.lastPathComponent.prefix(36)) }
            let kind: CaptureStorageCleanupKind = !named && age(url) >= CaptureStorageCleanupPolicy.minimumAgeSeconds ? .removable : .keep
            entries.append(.init(url: url, kind: kind, jobID: nil, bytes: Self.storageBytes(at: url, fileManager: fileManager)))
        }
        // Log packages older than a day: they were made to be shared, and the share has its own copy.
        for url in children(root.appendingPathComponent("Diagnostics/Exports", isDirectory: true))
        where url.pathExtension == "jsonl" && age(url) >= 86_400 {
            entries.append(.init(url: url, kind: .removable, jobID: nil, bytes: Self.storageBytes(at: url, fileManager: fileManager)))
        }
        return entries
    }

    /// The journals of takes that have not finished, as text, to see whether a loose file is still one of their inputs.
    nonisolated private static func liveJournalText(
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

    private func safeComponent(_ value: String) -> String {
        DeferredCaptureJournalPathPolicy.stageComponent(value)
    }

    private func appSupportShotGuideRoot() throws -> URL {
        try journalStore.appSupportShotGuideRoot()
    }

    private func journalURLs(named name: String) -> [URL] {
        journalStore.journalURLs(named: name)
    }

    private func journalURL(for job: DeferredCaptureJob) -> URL {
        journalStore.journalURL(for: job)
    }

    // HKDEL1002A: protect all HUD journals, including legacy jobs with retired fields.
    nonisolated static func excludeHUDDataFromBackup(directory: URL, hud: DeferredCaptureHUD?) throws {
        try DeferredCaptureJournalStore.excludeHUDDataFromBackup(directory: directory, hud: hud)
    }

    private func writeJournal(_ job: DeferredCaptureJob) throws {
        try journalStore.writeJournal(job)
        journalURLsByJobID[job.id] = journalURL(for: job)
    }

    private func loadJob(at url: URL) throws -> DeferredCaptureJob {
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

    private func loadNewJob(withID id: UUID) -> DeferredCaptureJob? {
        // LITE1103: Stop to saved waited on decoding every journal; a known job reads only its own.
        if let url = journalURLsByJobID[id], let job = try? loadJob(at: url), job.id == id { return job }
        for url in journalURLs(named: "deferred-processing.json") {
            guard let job = try? loadJob(at: url) else { continue }
            journalURLsByJobID[job.id] = url
            if job.id == id { return job }
        }
        return nil
    }

    private func persistFailure(at url: URL, error: Error) {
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

    private func existingNewJournal(forLegacyURL url: URL) -> URL? {
        journalStore.existingNewJournal(forLegacyURL: url)
    }

    private func migrateLegacyJournal(at url: URL) throws -> DeferredCaptureJob {
        try journalStore.migrateLegacyJournal(at: url)
    }


    private func retireLegacyJournal(at url: URL) throws {
        try journalStore.retireLegacyJournal(at: url)
    }
}
