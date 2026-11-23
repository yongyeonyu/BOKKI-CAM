@preconcurrency import AVFoundation
import CameraCore
import Darwin
import Foundation
import Photos

// AUDIT1113: what survives a process death in the video queue.
// B1 — a job that killed the process twice is parked (failed, kept, Retry by hand) instead of running at every launch.
// A2 — a take is recognisable on disk from Stop onwards, files kept after a failure are never age-swept, and a
//      complete movie left without a journal is adopted into the queue that saves originals to Photos.

extension DeferredCaptureProcessing {
    // MARK: - B1 crash guard

    /// AUDIT1113 B1: shown as the failed job's reason (`blockedReason`, the queue's existing failed + Retry state).
    static let interruptedJobReason =
        "Processing stopped because the app closed during it twice. The original is kept. Tap Retry to try again."

    /// AUDIT1113 B1: whether the job has any render pass for the crash guard to bracket. Saving originals is not one.
    nonisolated static func rendersSomething(_ job: DeferredCaptureJob) -> Bool {
        job.correctedVideoURLs != nil || (job.lutCube != nil && !job.lutBakedLive) || job.regionalLUT != nil
            || job.softwareApertureFNumber != nil || job.hud != nil || job.pipConfiguration != nil || job.denoise
            || job.voiceIsolation || job.dualAspectPlan != nil || job.independentDualAspectConfiguration != nil
            || job.airPodsAudioPlan != nil || job.audioPlan != nil || job.realtimeCompositionURL != nil
            || job.slowMotion || job.timeLapse || job.legacyState != nil
    }

    /// REALTIME1116 (user: keep processing after leaving the app): a single-camera take that still renders after
    /// Stop runs under the system "Finishing video" task, as a PiP composition does. Not for Creator (finishes on
    /// screen), a take waiting for Finish, or one composed while recording; a Horizon copy or a live-graded look
    /// is already final and only needs its Photos save.
    nonisolated static func continuesAfterLeaving(_ job: DeferredCaptureJob) -> Bool {
        guard job.pipConfiguration == nil, !job.awaitsFinishApproval, !job.completesCompositionInForeground,
              job.realtimeCompositionURL == nil else { return false }
        return job.hud != nil || job.voiceIsolation || job.denoise || job.dualAspectPlan != nil
            || job.independentDualAspectConfiguration != nil || job.airPodsAudioPlan != nil || job.audioPlan != nil
            || (job.lutCube != nil && !job.lutBakedLive) || job.regionalLUT != nil
            || job.softwareApertureFNumber != nil || job.slowMotion || job.timeLapse
    }

    func processingIsParked(_ job: DeferredCaptureJob) -> Bool {
        CaptureProcessingCrashGuard.evaluate(CaptureProcessingAttemptStore.read(in: job.directory)).decision == .park
    }

    /// AUDIT1113 B1: call right before a render pass. Sets the on-disk "started, not finished" marker, or, when
    /// earlier launches died twice while this job was rendering, saves the untouched originals and throws
    /// `.permanent(interruptedJobReason)` so every caller records the existing failed state.
    func admitProcessingAttempt(_ job: DeferredCaptureJob) async throws {
        let directory = job.directory
        let evaluation = CaptureProcessingCrashGuard.evaluate(CaptureProcessingAttemptStore.read(in: directory))
        var fields = ["kind": "video", "job": job.id.uuidString, "attempts": String(evaluation.record.attempts),
                      "interruptions": String(evaluation.record.interruptions)]
        if evaluation.interruptedNow {
            CameraDiagnostics.shared.record("AUDIT1113_processing_interrupted_by_process_death", fields: fields)
        }
        guard evaluation.decision == .park else {
            do {
                try CaptureProcessingAttemptStore.write(CaptureProcessingCrashGuard.begin(evaluation.record), in: directory)
            } catch {
                // Without the marker a crash here would not be counted; the job still runs.
                CameraDiagnostics.shared.record(error: error, event: "AUDIT1113_processing_marker_write_failed", fields: fields)
            }
            return
        }
        var record = evaluation.record
        if record.parkedAt == nil { record.parkedAt = Date() }
        try? CaptureProcessingAttemptStore.write(record, in: directory)
        fields.merge(await saveUntouchedOriginalsBeforeParking(job.id)) { _, new in new }
        CameraDiagnostics.shared.record("AUDIT1113_processing_job_parked", fields: fields)
        throw ProcessingError.permanent(Self.interruptedJobReason)
    }

    /// AUDIT1113 B1: the render pass ended in a way the code caught (success, error, cancellation).
    func finishProcessingAttempt(in directory: URL) {
        let record = CaptureProcessingAttemptStore.read(in: directory)
        guard record.inFlightLaunchID != nil else { return }
        try? CaptureProcessingAttemptStore.write(CaptureProcessingCrashGuard.finish(record), in: directory)
    }

    /// AUDIT1113 B1: a manual Retry/Start/Finish resets the counter.
    func resetProcessingAttempts(_ job: DeferredCaptureJob) {
        let url = CaptureProcessingAttemptStore.url(in: job.directory)
        guard fileManager.fileExists(atPath: url.path) else { return }
        let record = CaptureProcessingAttemptStore.read(in: job.directory)
        CaptureProcessingAttemptStore.remove(in: job.directory)
        CameraDiagnostics.shared.record("AUDIT1113_processing_attempts_reset", fields: [
            "kind": "video", "job": job.id.uuidString, "interruptions": String(record.interruptions)])
    }

    /// A parked job never leaves the user's only copy behind: a final-only take publishes its original now.
    /// Without Photos access the save fails here and the take stays as an unsaved (kept) failed job.
    private func saveUntouchedOriginalsBeforeParking(_ jobID: UUID) async -> [String: String] {
        var fields: [String: String] = [:]
        guard var job = loadNewJob(withID: jobID) else { return fields }
        if !job.publishesOriginalsToPhotos {
            job.publishOriginalToPhotos = true
            do { try writeJournal(job); fields["original_publication_enabled"] = "true" }
            catch { fields["original_publication_error"] = String(describing: error) }
        }
        do {
            let identifiers = try await saveOriginals(jobID: jobID)
            fields["originals_saved"] = String(identifiers.count)
        } catch {
            fields["original_save_error"] = String(describing: error)
        }
        return fields
    }

    // MARK: - A2 take markers

    /// AUDIT1113 A2: a take's minimal journal, written before its media is moved into staging (or right after the
    /// recorder hands over a take folder) and removed by `enqueue` once `deferred-processing.json` exists.
    static let takeMarkerName = "take-pending.json"
    /// Loose files (tmp, LUTVideos, …) that a failed Stop kept: relative keys, see `preservedKey(for:)`.
    static let preservedRegistryName = "preserved-after-failure.json"

    struct TakeMarker: Codable, Sendable {
        var version = 1
        var createdAt = Date()
        var launchID = CaptureProcessingCrashGuard.currentLaunchID
        /// "stopping" (Stop to enqueue), "preserved_after_failure", "adopted_from_tmp".
        var reason: String
        var files: [String]
    }

    nonisolated static func writeTakeMarker(in directory: URL, reason: String, files: [String]) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(TakeMarker(reason: reason, files: files))
            .write(to: directory.appendingPathComponent(takeMarkerName), options: .atomic)
    }

    nonisolated static func readTakeMarker(in directory: URL) -> TakeMarker? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(takeMarkerName)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // An unreadable marker still means "a take was here".
        return (try? decoder.decode(TakeMarker.self, from: data))
            ?? TakeMarker(launchID: "", reason: "unreadable", files: [])
    }

    nonisolated static func removeTakeMarker(in directory: URL) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(takeMarkerName))
    }

    // MARK: - RELFIX1123 retired takes

    /// RELFIX1123: left in a take folder when its job is retired (the journal is removed, Photos has the take).
    /// The working files went only through an in-memory 30 s wait (`scheduleFinishedTakeRemoval`); a suspension or
    /// kill before it left a folder with no journal and no marker, which the next launch adopted and saved to
    /// Photos again. Adoption skips a folder with this file, and the storage sweep removes it.
    static let retiredTakeName = "take-retired.json"
    /// The sweep leaves a retired folder this long, as `scheduleFinishedTakeRemoval` does: the controller may
    /// still read the returned URLs for the recent result.
    static let retiredTakeRemovalDelaySeconds: TimeInterval = 30

    struct RetiredTake: Codable, Sendable {
        var version = 1
        var retiredAt = Date()
        var jobID: UUID
    }

    nonisolated static func writeRetiredTake(in directory: URL, jobID: UUID) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(RetiredTake(jobID: jobID))
            .write(to: directory.appendingPathComponent(retiredTakeName), options: .atomic)
    }

    /// nil when the folder has no retired marker. An unreadable one still means "retired"; its age then counts
    /// from the file's own modification date.
    nonisolated static func readRetiredTake(in directory: URL) -> RetiredTake? {
        let url = directory.appendingPathComponent(retiredTakeName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let retired = try? decoder.decode(RetiredTake.self, from: data) { return retired }
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            .flatMap { $0 } ?? .distantPast
        return RetiredTake(retiredAt: modified, jobID: UUID())
    }

    nonisolated static func stagingRoot() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil,
                                    create: true).appendingPathComponent("ShotGuide/DualCaptures", isDirectory: true)
    }

    /// AUDIT1113 A2: replaces the bare move of `stageSingleVideoForDeferredSave(_:moveSource: true)`. The marker is on
    /// disk before the movie leaves tmp, so a kill after the move leaves a folder the next launch adopts, and a kill
    /// before it leaves the movie in tmp, which the next launch adopts too. The move is a rename on one volume.
    nonisolated static func stageSingleVideoBehindMarker(_ sourceURL: URL) throws -> (url: URL, directory: URL) {
        let directory = try stagingRoot().appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stableURL = directory.appendingPathComponent(sourceURL.lastPathComponent)
        try writeTakeMarker(in: directory, reason: "stopping", files: [sourceURL.lastPathComponent])
        try FileManager.default.moveItem(at: sourceURL, to: stableURL)
        return (stableURL, directory)
    }

    /// AUDIT1113 A2: a take folder the recorder created (Multi Camera, two-lens Dual Aspect) is marked as soon as
    /// Stop hands it over. A folder that already has its journal is left alone.
    nonisolated static func markStoppedTake(in directory: URL, files: [URL]) {
        guard !FileManager.default.fileExists(atPath: directory.appendingPathComponent("deferred-processing.json").path)
        else { return }
        do {
            try writeTakeMarker(in: directory, reason: "stopping",
                                files: files.filter { canonicalPath($0.deletingLastPathComponent())
                                    == canonicalPath(directory) }.map(\.lastPathComponent))
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "AUDIT1113_take_marker_write_failed")
        }
    }

    /// AUDIT1113 A2: what `recording_staging_preserved_after_failure` keeps is marked so the sweep classifies it as
    /// unsaved (kept until the user deletes it from "Delete Failed Files"), never as age-removable.
    nonisolated static func markPreservedAfterFailure(files: Set<URL>, directories: Set<URL>) {
        guard let staging = try? stagingRoot() else { return }
        var keys = Set<String>()
        var takeDirectories = Set<URL>()
        for url in directories.union(files) {
            if let take = topLevelChild(of: staging, containing: url) {
                takeDirectories.insert(take)
            } else if let key = preservedKey(for: url) {
                keys.insert(key)
            }
        }
        for take in takeDirectories
        where !FileManager.default.fileExists(atPath: take.appendingPathComponent("deferred-processing.json").path) {
            let names = files.filter { topLevelChild(of: take, containing: $0) != nil }.map(\.lastPathComponent)
            try? writeTakeMarker(in: take, reason: "preserved_after_failure", files: names.sorted())
        }
        if !keys.isEmpty { updatePreservedRegistry { $0.formUnion(keys) } }
        CameraDiagnostics.shared.record("AUDIT1113_preserved_after_failure_marked", fields: [
            "take_folders": String(takeDirectories.count), "loose_items": String(keys.count)])
    }

    /// The swept item that holds `url`: a direct child of tmp or of one of the sweep's loose roots.
    /// Keys are relative ("tmp/<name>", "LUTVideos/<name>") because the container path changes across installs.
    nonisolated static func preservedKey(for url: URL) -> String? {
        let fileManager = FileManager.default
        let tmp = fileManager.temporaryDirectory
        if let child = topLevelChild(of: tmp, containing: url) { return "tmp/" + child.lastPathComponent }
        guard let root = try? fileManager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                              appropriateFor: nil, create: false)
            .appendingPathComponent("ShotGuide", isDirectory: true) else { return nil }
        for loose in looseRoots {
            let base = root.appendingPathComponent(loose, isDirectory: true)
            if let child = topLevelChild(of: base, containing: url) { return loose + "/" + child.lastPathComponent }
        }
        return nil
    }

    /// The loose roots the launch sweep walks (STORCLR1106), relative to Application Support/ShotGuide.
    static let looseRoots = ["LUTVideos", "DualAspect", "AirPodsTakes", "OriginalAudio",
                                         "Diagnostics/Exports/PendingUploads"]

    /// AUDIT1113 A2 (device fix): one spelling for a container path. On iOS the same file is reached as
    /// `/private/var/mobile/Containers/…` (what `FileManager.temporaryDirectory` returns) and `/var/mobile/…` (what
    /// `resolvingSymlinksInPath` returns for an existing path, which strips `/private`; a path that does not exist yet
    /// keeps it). Comparing either form directly made every tmp item look outside tmp on a phone. This standardises the
    /// path (`.`/`..`, trailing slash) and drops a leading `/private`, which is only ever the `/var`, `/tmp`, `/etc`
    /// firmlink on Apple platforms. Pure string work, so it also holds for files that do not exist.
    nonisolated static func canonicalPath(_ url: URL) -> String {
        var path = url.standardizedFileURL.path
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        for prefix in ["/private/var/", "/private/tmp/", "/private/etc/"] where path.hasPrefix(prefix) {
            path.removeFirst("/private".count)
            break
        }
        if ["/private/var", "/private/tmp", "/private/etc"].contains(path) { path.removeFirst("/private".count) }
        return path
    }

    nonisolated static func topLevelChild(of base: URL, containing url: URL) -> URL? {
        let basePath = canonicalPath(base)
        let path = canonicalPath(url)
        guard path.hasPrefix(basePath + "/") else { return nil }
        guard let first = path.dropFirst(basePath.count + 1).split(separator: "/").first else { return nil }
        return base.appendingPathComponent(String(first))
    }

    nonisolated static func preservedRegistryURL() -> URL? {
        try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil,
                                     create: true).appendingPathComponent("ShotGuide/" + preservedRegistryName)
    }

    nonisolated static func preservedRegistry() -> Set<String> {
        guard let url = preservedRegistryURL(), let data = try? Data(contentsOf: url),
              let keys = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Set(keys)
    }

    nonisolated static func updatePreservedRegistry(_ change: (inout Set<String>) -> Void) {
        guard let url = preservedRegistryURL() else { return }
        var keys = preservedRegistry()
        change(&keys)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(keys.sorted()).write(to: url, options: .atomic)
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "AUDIT1113_preserved_registry_write_failed")
        }
    }

    // MARK: - A2 names of what the recorders leave in tmp

    /// AUDIT1113 A2: the take a tmp file belongs to when the file is a recording output, else nil. Identified by the
    /// code that creates them:
    /// - `ShotGuide-<UUID>.mov`: the single-camera recording (`CameraCaptureService+HorizonAndRecordingStart`, start).
    /// - `ShotGuide-<UUID>.horizon.mov` / `.original.mov`: the Horizon / Cinematic companion writers (same file).
    /// - `ShotGuide-<mode>-<UUID>.mov`: the slow-motion / time-lapse retime export, which replaces its source
    ///   (`CameraCaptureService+RecordingStop`).
    /// - any of these with `.unfinished-<UUID>` before the extension: the hard link an abandoned writer leaves
    ///   (`CaptureCallbackDeadline.isIncompleteOutputRecovery`).
    /// Not recordings (left to the age rule): `ShotGuide-Live-<UUID>.mov` (Live Photo companion, copied into its photo
    /// job), `<stem>-<UUID>.mp4` (MP4 copy made for one Photos save), `shotguide-picker-*` (copy of a Photos item),
    /// `RideHUDMap-*` (map scratch), `engv2-*` (debug probe) and files other frameworks put in tmp.
    nonisolated static func tmpRecordingStem(_ name: String) -> String? {
        let url = URL(fileURLWithPath: name)
        guard url.pathExtension.lowercased() == "mov" else { return nil }
        var base = recoveryStripped(url).deletingPathExtension()
        if ["horizon", "original"].contains(base.pathExtension) { base = base.deletingPathExtension() }
        let stem = base.lastPathComponent
        let prefix = "ShotGuide-"
        guard stem.hasPrefix(prefix) else { return nil }
        let rest = String(stem.dropFirst(prefix.count))
        if UUID(uuidString: rest) != nil { return stem }
        guard let dash = rest.firstIndex(of: "-") else { return nil }
        let mode = rest[..<dash]
        let identifier = rest[rest.index(after: dash)...]
        guard !mode.isEmpty, mode != "Live", mode.allSatisfy({ $0.isLetter }),
              UUID(uuidString: String(identifier)) != nil else { return nil }
        return stem
    }

    /// The writer's own name of a recovery link (`front.segment-0000.unfinished-<UUID>.mov` → `front.segment-0000.mov`);
    /// any other URL unchanged. Recognised only by the writer contract, `CaptureCallbackDeadline`.
    nonisolated static func recoveryStripped(_ url: URL) -> URL {
        guard CaptureCallbackDeadline.isIncompleteOutputRecovery(url) else { return url }
        let stripped = url.deletingPathExtension().deletingPathExtension()
        return url.pathExtension.isEmpty ? stripped : stripped.appendingPathExtension(url.pathExtension)
    }

    nonisolated static func isMovieFile(_ url: URL) -> Bool {
        ["mov", "mp4", "m4v"].contains(url.pathExtension.lowercased()) && !url.lastPathComponent.hasPrefix(".")
    }

    /// Recorder segments (`front.segment-0003.mov`) are pieces of `front.mov`; with a whole file present they are copies.
    nonisolated static func segmentSide(_ url: URL) -> String? {
        let base = recoveryStripped(url).deletingPathExtension()
        guard base.pathExtension.hasPrefix("segment-") else { return nil }
        return base.deletingPathExtension().lastPathComponent
    }

    // MARK: - A2 adoption at launch

    /// When this process started. Anything last written before it cannot belong to a Stop still running here.
    static let processStartDate: Date = {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        // Unknown start: nothing counts as older than this launch, so only marked takes are adopted.
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0 else { return .distantPast }
        let start = info.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: TimeInterval(start.tv_sec) + TimeInterval(start.tv_usec) / 1_000_000)
    }()

    /// AUDIT1113 A2: the take folders and tmp recordings to adopt, prepared OFF the actor (device regression:
    /// listing, AVFoundation inspection, PhotoKit lookups, moves and remuxes ran on `DeferredCaptureProcessing` and
    /// every caller of the actor — `queueSnapshot()`, enqueue after Stop — waited behind them).
    struct OrphanAdoptionPlan: Sendable {
        struct Take: Sendable {
            let directory: URL
            let originals: [URL]
            let source: String
        }
        var takes: [Take] = []
        /// Complete movies that could not be staged; the sweep keeps them.
        var retained: Set<String> = []
    }

    /// Where a kill can stop a tmp adoption; tests stop there to check the next launch still finds the take.
    enum OrphanAdoptionStep: Sendable { case folderCreated, markerWritten, moved, remuxed }

    struct OrphanAdoptionEnvironment: Sendable {
        var staging: URL
        var tmp: URL
        var launchedAt: Date
        var launchID = CaptureProcessingCrashGuard.currentLaunchID
        var liveJournalTexts: [String] = []
        var savedSizes: Set<Int64> = []
        var isComplete: @Sendable (URL) async -> Bool = { await DeferredCaptureProcessing.isCompleteMovie($0) }
        var isInPhotos: @Sendable (URL) async -> Bool = { await DeferredCaptureProcessing.isAlreadyInPhotos($0) }
        var makeSelfContained: @Sendable (URL) async -> URL = { await DeferredCaptureProcessing.selfContainedMovie(for: $0) }
        /// False once capture starts: the rest waits for the next sweep.
        var shouldContinue: @Sendable () -> Bool = { true }
        var stopAfter: OrphanAdoptionStep?
    }

    /// AUDIT1113 A2: once per launch, from the storage sweep only (which `ShotGuideApp` starts when capture is idle),
    /// never from the queue's inventory or the storage panel, so nothing on the capture path waits for it. Skipped
    /// while a benchmark isolates pending work (REC11T1004: pre-existing files stay untouched).
    func adoptOrphanedTakesOnce() async -> Set<String> {
        if let orphanAdoption { return await orphanAdoption.value }
        guard !CameraPerformanceProbe.isolatesPendingWork, !CameraProcessingActivity.shared.isCaptureActive,
              let root = try? appSupportShotGuideRoot() else { return [] }
        let store = journalStore
        let task = Task<Set<String>, Never> {
            let plan = await Task.detached(priority: .utility) { () -> OrphanAdoptionPlan in
                let staging = root.appendingPathComponent("DualCaptures", isDirectory: true)
                let environment = OrphanAdoptionEnvironment(
                    staging: staging, tmp: FileManager.default.temporaryDirectory, launchedAt: Self.processStartDate,
                    liveJournalTexts: Self.liveJournalNames(root: root, store: store),
                    savedSizes: Self.savedCopySizes(staging: staging),
                    shouldContinue: { !CameraProcessingActivity.shared.isCaptureActive })
                let plan = await Self.prepareOrphanAdoption(environment)
                Self.prunePreservedRegistry(root: root)
                return plan
            }.value
            return await self.commitOrphanAdoption(plan)
        }
        orphanAdoption = task
        return await task.value
    }

    /// The only part on the actor: one journal write per take (`enqueue`).
    private func commitOrphanAdoption(_ plan: OrphanAdoptionPlan) async -> Set<String> {
        var retained = plan.retained
        var adopted = 0
        for take in plan.takes {
            let job = DeferredCaptureJob(directory: take.directory, originalVideoURLs: take.originals,
                                         storagePolicy: .originalAndProcessed, publishOriginalToPhotos: true)
            do {
                try enqueue(job)
                adopted += 1
                CameraDiagnostics.shared.record("AUDIT1113_orphan_take_adopted", fields: [
                    "job_id": job.id.uuidString, "source": take.source, "file_count": String(take.originals.count),
                    "names": take.originals.map(\.lastPathComponent).joined(separator: ","),
                    "folder": take.directory.lastPathComponent,
                    "bytes": String(take.originals.compactMap(Self.fileSize).reduce(0, +))])
            } catch {
                // The folder keeps its marker and media, so the next launch tries again.
                retained.formUnion(take.originals.map(Self.canonicalPath))
                retained.insert(Self.canonicalPath(take.directory))
                CameraDiagnostics.shared.record(error: error, event: "AUDIT1113_orphan_take_adoption_failed",
                                                fields: ["folder": take.directory.lastPathComponent])
            }
        }
        if adopted > 0 { await CaptureIdleScheduler.schedule() }
        return retained
    }

    /// AUDIT1113 A2: finds and stages what to adopt. Pure file and AV work with every root injected, so it runs on a
    /// detached task and in tests. Crash consistency, step by step (a kill anywhere leaves something this finds):
    /// - tmp file → new folder: create folder, write the marker naming the files, move, remux. Before the move the
    ///   movie is still in tmp (found again; an empty marked folder is removed); after it the folder has marker and
    ///   media (found as a marked take folder); a half-written `.recovered` copy is discarded and made again.
    /// - The journal is written last, by `enqueue`, and only names files already in the folder.
    nonisolated static func prepareOrphanAdoption(_ environment: OrphanAdoptionEnvironment) async -> OrphanAdoptionPlan {
        let fileManager = FileManager.default
        var plan = OrphanAdoptionPlan()
        // APPOPT1116: one line per launch with the counts and time of each part.
        let timer = ContinuousClock()
        let began = timer.now
        var takeFolders = 0, tmpCandidates = 0, completeChecks = 0, photosChecks = 0
        var completeTime = Duration.zero, photosTime = Duration.zero
        let isComplete: @Sendable (URL) async -> Bool = environment.isComplete
        defer {
            func milliseconds(_ duration: Duration) -> String {
                String(format: "%.0f", Double(duration.components.seconds) * 1_000
                    + Double(duration.components.attoseconds) / 1e15)
            }
            CameraDiagnostics.shared.record("orphan_adoption_timing", fields: [
                "take_folders": String(takeFolders), "tmp_candidates": String(tmpCandidates),
                "complete_checks": String(completeChecks), "complete_ms": milliseconds(completeTime),
                "photos_checks": String(photosChecks), "photos_ms": milliseconds(photosTime),
                "adopted": String(plan.takes.count), "total_ms": milliseconds(timer.now - began)])
        }
        // 1. Take folders without a journal: Stop to enqueue (single, Multi Camera, two-lens Dual Aspect), a kill
        //    during recording, failed Horizon / Multi Camera takes, a tmp adoption a kill interrupted.
        let takes = (try? fileManager.contentsOfDirectory(at: environment.staging, includingPropertiesForKeys: nil)) ?? []
        for take in takes.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        where !take.lastPathComponent.hasPrefix(".") {
            guard environment.shouldContinue() else { return plan }
            guard !fileManager.fileExists(atPath: take.appendingPathComponent("deferred-processing.json").path),
                  !fileManager.fileExists(atPath: take.appendingPathComponent("photo-library-pending.json").path)
            else { continue }
            // RELFIX1123: a finished take whose folder outlived its removal is in Photos already; the sweep removes it.
            if readRetiredTake(in: take) != nil { continue }
            let marker = readTakeMarker(in: take)
            if marker?.launchID == environment.launchID { continue }                        // this launch's Stop
            if marker == nil, latestModification(of: take) >= environment.launchedAt { continue } // recording now
            let contents = (try? fileManager.contentsOfDirectory(atPath: take.path)) ?? []
            if marker != nil, contents.allSatisfy({ $0 == takeMarkerName }) {
                // Killed (or the move failed) before the move: the movie is still in tmp and is found below.
                // REVIEW1117-SAVE S3: also for a Stop's "stopping" marker; an empty folder is not an unsaved take.
                try? fileManager.removeItem(at: take)
                continue
            }
            takeFolders += 1
            let checkBegan = timer.now
            let movies = await completeMovies(in: take, isComplete: isComplete)
            completeTime += timer.now - checkBegan
            guard !movies.isEmpty else { continue }   // marker → unsaved; nothing → age rule (logged on removal)
            var originals: [URL] = []
            for movie in movies { originals.append(await environment.makeSelfContained(movie)) }
            plan.takes.append(.init(directory: take, originals: originals, source: marker?.reason ?? "journal_less_take"))
        }
        // 2. Recording outputs left in tmp: a kill before the staging move, a system-ended movie, a crash mid-take.
        var groups: [String: [URL]] = [:]
        let liveIndex = JournalTextIndex(environment.liveJournalTexts)
        let tmpChildren = (try? fileManager.contentsOfDirectory(at: environment.tmp, includingPropertiesForKeys: nil)) ?? []
        for url in tmpChildren.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard environment.shouldContinue() else { return plan }
            // Any journal (running or finished) naming this take means it is already queued or saved: a recovered
            // Horizon companion of a take that was otherwise saved must not come back as a duplicate.
            guard let stem = tmpRecordingStem(url.lastPathComponent),
                  latestModification(of: url) < environment.launchedAt,
                  !liveIndex.contains(stem) else { continue }
            tmpCandidates += 1
            completeChecks += 1
            let checkBegan = timer.now
            let complete = await environment.isComplete(url)
            completeTime += timer.now - checkBegan
            guard complete else { continue }
            if let size = fileSize(url), environment.savedSizes.contains(size) {
                CameraDiagnostics.shared.record("AUDIT1113_tmp_take_already_staged", fields: [
                    "name": url.lastPathComponent, "bytes": String(size)])
                continue
            }
            photosChecks += 1
            let photosBegan = timer.now
            let inPhotos = await environment.isInPhotos(url)
            photosTime += timer.now - photosBegan
            if inPhotos {
                CameraDiagnostics.shared.record("AUDIT1113_tmp_take_already_in_photos", fields: [
                    "name": url.lastPathComponent, "bytes": String(fileSize(url) ?? 0)])
                continue
            }
            groups[stem, default: []].append(url)
        }
        for stem in groups.keys.sorted() {
            guard environment.shouldContinue(), let files = groups[stem] else { return plan }
            // Every name moves (a recovery link and its twin are one inode: no space, and no second name left in
            // tmp); only one name per recording becomes an original. The move also takes the file out of tmp,
            // which iOS may purge when storage runs low.
            let sources = files.sorted { $0.lastPathComponent < $1.lastPathComponent }
            let directory = environment.staging.appendingPathComponent(UUID().uuidString, isDirectory: true)
            do {
                try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
                if environment.stopAfter == .folderCreated { return plan }
                try writeTakeMarker(in: directory, reason: "adopted_from_tmp", files: sources.map(\.lastPathComponent))
                if environment.stopAfter == .markerWritten { return plan }
                var moved: [URL] = []
                for source in sources {
                    let destination = directory.appendingPathComponent(source.lastPathComponent)
                    try fileManager.moveItem(at: source, to: destination)
                    moved.append(destination)
                }
                if environment.stopAfter == .moved { return plan }
                var originals: [URL] = []
                for movie in uniqueByInode(preferringWriterNames(moved)) {
                    originals.append(await environment.makeSelfContained(movie))
                }
                if environment.stopAfter == .remuxed { return plan }
                plan.takes.append(.init(directory: directory, originals: originals, source: "tmp"))
            } catch {
                plan.retained.formUnion(sources.map(canonicalPath))
                CameraDiagnostics.shared.record(error: error, event: "AUDIT1113_orphan_take_adoption_failed",
                                                fields: ["names": sources.map(\.lastPathComponent).joined(separator: ",")])
            }
        }
        return plan
    }

    /// Registry entries whose item is gone (adopted, or deleted by the user) are dropped.
    nonisolated static func prunePreservedRegistry(root: URL) {
        let registry = preservedRegistry()
        guard !registry.isEmpty else { return }
        let stale = registry.filter { preservedItemURL(forKey: $0, root: root).map {
            !FileManager.default.fileExists(atPath: $0.path) } ?? true }
        if !stale.isEmpty { updatePreservedRegistry { $0.subtract(stale) } }
    }

    /// Top-level movies of a take folder that open as complete media, one per file (hard links counted once),
    /// without segments that a whole movie of the same camera already covers.
    /// Covers a kill mid-recording (fragment-truncated movie under the writer's own name, no recovery link), a
    /// recovery link with or without its twin, and finished segments of a failed Multi Camera take.
    nonisolated static func completeMovies(in take: URL,
                                           isComplete: (URL) async -> Bool = isCompleteMovie) async -> [URL] {
        let fileManager = FileManager.default
        let candidates = ((try? fileManager.contentsOfDirectory(at: take, includingPropertiesForKeys: [.isRegularFileKey])) ?? [])
            .filter { isMovieFile($0) && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            // A clean copy made by an adoption that a kill interrupted is made again from its source.
            .filter { url in
                guard isRecoveredCopy(url) else { return true }
                try? fileManager.removeItem(at: url)
                return false
            }
        var playable: [URL] = []
        for url in uniqueByInode(preferringWriterNames(candidates)) where await isComplete(url) { playable.append(url) }
        let wholeSides = Set(playable.filter { segmentSide($0) == nil }
            .map { recoveryStripped($0).deletingPathExtension().lastPathComponent })
        return playable.filter { url in segmentSide(url).map { !wholeSides.contains($0) } ?? true }
    }

    /// The writer's own name first, then recovery links, so a de-duplicated pair keeps the readable name.
    nonisolated static func preferringWriterNames(_ urls: [URL]) -> [URL] {
        urls.sorted { lhs, rhs in
            let left = CaptureCallbackDeadline.isIncompleteOutputRecovery(lhs)
            let right = CaptureCallbackDeadline.isIncompleteOutputRecovery(rhs)
            return left != right ? !left : lhs.lastPathComponent < rhs.lastPathComponent
        }
    }

    /// Opens as a movie with a video track and a positive duration. A writer that never finished (no `moov`) fails.
    /// AUDIT1113 A2 (device fix): a recording counts when its video can actually be read — a video track, a positive
    /// duration, and `AVAssetReader` delivers a first sample. `isPlayable` is not required: it describes whether
    /// AVPlayer would play the file as it is, which is not the question for a fragment-truncated take (and the
    /// adoption hands Photos a clean copy anyway, see `selfContainedMovie`). A writer output that never got a movie
    /// header (no fragments flushed) or a finished movie cut before its trailing `moov` fails here.
    nonisolated static func isCompleteMovie(_ url: URL) async -> Bool {
        let asset = AVURLAsset(url: url)
        do {
            let duration = try await asset.load(.duration)
            guard duration.isNumeric, duration.seconds > 0,
                  let track = try await asset.loadTracks(withMediaType: .video).first else { return false }
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { return false }
            reader.add(output)
            guard reader.startReading() else { return false }
            defer { reader.cancelReading() }
            return output.copyNextSampleBuffer() != nil
        } catch {
            return false
        }
    }

    static let recoveredCopyComponent = "recovered"

    nonisolated static func isRecoveredCopy(_ url: URL) -> Bool {
        url.deletingPathExtension().pathExtension == recoveredCopyComponent
    }

    /// AUDIT1113 A2: a movie that still carries fragments (a recording a kill cut short; `movieFragmentInterval`
    /// writers) or that AVPlayer would not play as is gets a passthrough copy, `<stem>.recovered.mov`, of its readable
    /// part, with the source's dates. The untouched file stays in the take folder; when the copy cannot be made or
    /// read back, the untouched file is what goes to Photos.
    nonisolated static func selfContainedMovie(for url: URL) async -> URL {
        let asset = AVURLAsset(url: url)
        let fragmented = (try? await asset.load(.containsFragments)) ?? false
        let playable = (try? await asset.load(.isPlayable)) ?? false
        guard fragmented || !playable else { return url }
        let copy = recoveryStripped(url).deletingPathExtension()
            .appendingPathExtension(recoveredCopyComponent).appendingPathExtension("mov")
        let fields = ["name": url.lastPathComponent, "fragmented": String(fragmented), "playable": String(playable)]
        try? FileManager.default.removeItem(at: copy)
        do {
            guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
                throw CocoaError(.featureUnsupported)
            }
            try await export.export(to: copy, as: .mov)
            guard await isCompleteMovie(copy) else { throw CocoaError(.fileReadCorruptFile) }
            if let dates = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey]) {
                var attributes: [FileAttributeKey: Any] = [:]
                attributes[.creationDate] = dates.creationDate
                attributes[.modificationDate] = dates.contentModificationDate
                try? FileManager.default.setAttributes(attributes, ofItemAtPath: copy.path)
            }
            CameraDiagnostics.shared.record("AUDIT1113_recovered_movie_remuxed", fields: fields.merging([
                "copy": copy.lastPathComponent, "bytes": String(fileSize(copy) ?? 0)]) { _, new in new })
            return copy
        } catch {
            try? FileManager.default.removeItem(at: copy)
            CameraDiagnostics.shared.record(error: error, event: "AUDIT1113_recovered_movie_remux_failed", fields: fields)
            return url
        }
    }

    /// Byte sizes of movies that a journal already holds: a tmp movie of the same size is the source of a copy
    /// (`saveVideoToLibrary` copies into Photos/Pending; the legacy non-deferred paths copy into a take folder).
    nonisolated static func savedCopySizes(staging: URL) -> Set<Int64> {
        let fileManager = FileManager.default
        var sizes = Set<Int64>()
        var folders = PendingPhotoLibraryMediaStore.pendingDirectories()
        for take in (try? fileManager.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil)) ?? []
        where fileManager.fileExists(atPath: take.appendingPathComponent("deferred-processing.json").path)
            || fileManager.fileExists(atPath: take.appendingPathComponent("photo-library-pending.json").path) {
            folders.append(take)
        }
        for folder in folders {
            for file in (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            where isMovieFile(file) {
                if let size = fileSize(file) { sizes.insert(size) }
            }
        }
        return sizes
    }

    /// A system-ended movie (UNSOL1019) is copied to Photos and its tmp file stays. A video in Photos with the same
    /// start (±3 s) and length (±1 s) is that copy; without Photos access this cannot be checked and the movie is
    /// adopted (it then stays unsaved until access is granted).
    nonisolated static func isAlreadyInPhotos(_ url: URL) async -> Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return false }
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration).seconds, duration.isFinite else { return false }
        var dates: [Date] = []
        if let item = try? await asset.load(.creationDate), let date = try? await item.load(.dateValue) { dates.append(date) }
        if let values = try? url.resourceValues(forKeys: [.creationDateKey]), let date = values.creationDate { dates.append(date) }
        for date in dates {
            let options = PHFetchOptions()
            options.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate <= %@",
                                            date.addingTimeInterval(-3) as NSDate, date.addingTimeInterval(3) as NSDate)
            let assets = PHAsset.fetchAssets(with: .video, options: options)
            var match = false
            assets.enumerateObjects { candidate, _, stop in
                if abs(candidate.duration - duration) <= 1 { match = true; stop.pointee = true }
            }
            if match { return true }
        }
        return false
    }

    /// APPOPT1116: "does any journal's text name this file?" as a byte search. `String.contains` compares by Unicode
    /// canonical equivalence; over 3.4 MB of unfinished journals and 27 loose files that was 107 s of one core on
    /// iPhone 11 Pro at every launch (`storage_cleanup_scan_timing.loose_ms`). The names the sweep asks about are
    /// ASCII (UUIDs, writer names), for which a byte match is the same answer, found by `memmem`. A name with any
    /// other character keeps the Unicode search.
    struct JournalTextIndex: Sendable {
        private let texts: [String]
        private let bytes: [[UInt8]]

        init(_ texts: [String]) {
            self.texts = texts
            bytes = texts.map { Array($0.utf8) }
        }

        func contains(_ name: some StringProtocol) -> Bool {
            guard !texts.isEmpty else { return false }
            let needle = Array(name.utf8)
            guard !needle.isEmpty, needle.allSatisfy({ $0 < 0x80 }) else {
                return texts.contains { $0.contains(name) }
            }
            return bytes.contains { haystack in
                haystack.count >= needle.count && haystack.withUnsafeBytes { text in
                    needle.withUnsafeBytes { memmem(text.baseAddress, text.count, $0.baseAddress, $0.count) != nil }
                }
            }
        }
    }

    nonisolated static func liveJournalNames(root: URL, store: DeferredCaptureJournalStore) -> [String] {
        var texts: [String] = []
        for name in ["deferred-processing.json", "photo-library-pending.json"] {
            for url in store.journalURLs(named: name) {
                texts.append((try? String(contentsOf: url, encoding: .utf8)) ?? "")
            }
        }
        return texts
    }

    nonisolated static func preservedItemURL(forKey key: String, root: URL) -> URL? {
        if key.hasPrefix("tmp/") { return FileManager.default.temporaryDirectory.appendingPathComponent(String(key.dropFirst(4))) }
        guard looseRoots.contains(where: { key.hasPrefix($0 + "/") }) else { return nil }
        return root.appendingPathComponent(key)
    }

    nonisolated static func latestModification(of url: URL) -> Date {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        var latest = (try? url.resourceValues(forKeys: keys).contentModificationDate) ?? .distantFuture
        if let children = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys)) {
            for child in children {
                if let date = try? child.resourceValues(forKeys: keys).contentModificationDate, date > latest { latest = date }
            }
        }
        return latest
    }

    nonisolated static func fileSize(_ url: URL) -> Int64? {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 }.map(Int64.init)
    }

    /// A recovery hard link and the writer's own name can be the same file.
    nonisolated static func uniqueByInode(_ urls: [URL]) -> [URL] {
        var seen: [any NSObjectProtocol] = []
        return urls.filter { url in
            guard let identifier = (try? url.resourceValues(forKeys: [.fileResourceIdentifierKey]))?
                .fileResourceIdentifier else { return true }
            if seen.contains(where: { $0.isEqual(identifier) }) { return false }
            seen.append(identifier)
            return true
        }
    }
}
