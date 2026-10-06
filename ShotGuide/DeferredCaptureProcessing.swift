@preconcurrency import AVFoundation
import CameraContracts
import CameraMediaProcessing
import DeviceHealthKit
import Darwin
import Metal
import CoreGraphics
import Foundation
import LUTKit
import Photos
import UIKit

enum DeferredCaptureLUTScope: String, Codable, Sendable {
    case fullFrame
    case person
    case background
}

enum DeferredCaptureMapCacheState: String, Codable, Sendable {
    case notRequired
    case pending
    case ready
    case failed
}

struct DeferredCaptureHUD: Codable, Sendable {
    let style: RideHUDStyle
    let measurementSystem: RideMeasurementSystem
    let timeline: RideTelemetryTimeline
    let commonStartSeconds: Double
    let layout: RideHUDVideoLayout

    var requiresMapSnapshots: Bool {
        // GPSHUD1004: a date/unavailable HUD has no recorded coordinate to map.
        style == .dashboard && layout.dashboardLayout != nil && !timeline.samples.isEmpty
    }
}

fileprivate struct DeferredCaptureLegacyState: Codable, Sendable {
    let derivedVideoURLs: [URL]
    let derivedAudioURLs: [URL]

    init(derivedVideoURLs: [URL] = [], derivedAudioURLs: [URL] = []) {
        self.derivedVideoURLs = derivedVideoURLs
        self.derivedAudioURLs = derivedAudioURLs
    }
}

struct DeferredCaptureJob: Codable, Sendable {
    let id: UUID
    let directory: URL
    let originalVideoURLs: [URL]
    /// Optional per-sensor corrected inputs in the same stable order as the
    /// originals (for multicamera captures: back, then front).
    let correctedVideoURLs: [URL]?
    /// Each corrected movie's time-zero offset on the raw common timeline,
    /// in the same [back, front] order as `correctedVideoURLs`.
    let correctedVideoOffsetsFromCommonStart: [Double]?
    /// Time origin of the corrected PiP derivative on the raw HUD timeline.
    var correctedPiPCommonStartOffsetSeconds: Double?
    /// Populated when correction was requested but did not produce a complete
    /// corrected input set. The original capture remains available for retry.
    let correctionFailureReason: String?
    let metadataSnapshot: CaptureMetadataSnapshot?
    var airPodsAudioPlan: AirPodsMovieAudioPlan?
    let audioPlan: DualCaptureAudioRenderPlan?
    let lutCube: CubeLUT?
    let lutIntensity: Double
    /// APRALL2801: software depth-of-field f-number for Video/Multi recordings,
    /// applied as a masked background blur in the deferred post-processing stage
    /// (the same stage the LUT is baked). nil when the effect is off.
    let softwareApertureFNumber: Double?
    var storagePolicy: CaptureOutputStoragePolicy
    let regionalLUT: RegionLUTSnapshot?
    let completesCompositionInForeground: Bool
    let backgroundCompositionEnabled: Bool
    let pipLayoutTimeline: [PiPVideoLayoutSample]
    let realtimeCompositionURL: URL?
    let compositionVideoBitRate: Int?
    let realtimeCompositionHostStartSeconds: Double?
    var finalMixHostStartSeconds: Double?
    let pipConfiguration: MultiCamPreviewConfiguration?
    let hud: DeferredCaptureHUD?
    let denoise: Bool
    let dualAspectPlan: PendingDualAspectProcessingPlan?
    let lutScope: DeferredCaptureLUTScope
    let independentDualAspectConfiguration: DualAspectPreviewConfiguration?
    /// New journals can identify the sources as native sensor movies. Missing
    /// this key means a legacy job whose source URLs were already cropped.
    let independentDualAspectSourcesAreNative: Bool
    let slowMotion: Bool
    let timeLapse: Bool
    var completedOutputs: [String: URL]
    var photoIdentifiers: [String: String]
    var priorityCompleted: Bool
    var idleCompleted: Bool
    var mapCacheState: DeferredCaptureMapCacheState
    var mapCacheError: String?

    // Optional journal state keeps the public integration surface small while
    // allowing a migrated journal to save old derived artifacts once.
    fileprivate var legacyState: DeferredCaptureLegacyState?
    fileprivate var blockedReason: String?
    fileprivate var lastError: String?

    init(
        directory: URL,
        originalVideoURLs: [URL],
        correctedVideoURLs: [URL]? = nil,
        correctedVideoOffsetsFromCommonStart: [Double]? = nil,
        correctedPiPCommonStartOffsetSeconds: Double? = nil,
        correctionFailureReason: String? = nil,
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        airPodsAudioPlan: AirPodsMovieAudioPlan? = nil,
        audioPlan: DualCaptureAudioRenderPlan? = nil,
        lutCube: CubeLUT? = nil,
        lutIntensity: Double = 1,
        softwareApertureFNumber: Double? = nil,
        storagePolicy: CaptureOutputStoragePolicy = .processedOnly,
        regionalLUT: RegionLUTSnapshot? = nil,
        completesCompositionInForeground: Bool = false,
        backgroundCompositionEnabled: Bool = true,
        pipLayoutTimeline: [PiPVideoLayoutSample] = [],
        realtimeCompositionURL: URL? = nil,
        compositionVideoBitRate: Int? = nil,
        realtimeCompositionHostStartSeconds: Double? = nil,
        finalMixHostStartSeconds: Double? = nil,
        pipConfiguration: MultiCamPreviewConfiguration? = nil,
        hud: DeferredCaptureHUD? = nil,
        denoise: Bool = false,
        dualAspectPlan: PendingDualAspectProcessingPlan? = nil,
        lutBackgroundOnly: Bool = false,
        lutScope: DeferredCaptureLUTScope? = nil,
        independentDualAspectConfiguration: DualAspectPreviewConfiguration? = nil,
        independentDualAspectSourcesAreNative: Bool = false,
        slowMotion: Bool = false,
        timeLapse: Bool = false,
        completedOutputs: [String: URL] = [:],
        photoIdentifiers: [String: String] = [:],
        priorityCompleted: Bool = false,
        idleCompleted: Bool = false,
        mapCacheState: DeferredCaptureMapCacheState? = nil,
        id: UUID = UUID()
    ) {
        self.id = id
        self.directory = directory
        self.originalVideoURLs = Self.unique(originalVideoURLs)
        self.correctedVideoURLs = correctedVideoURLs.map(Self.unique)
        self.correctedVideoOffsetsFromCommonStart = correctedVideoOffsetsFromCommonStart
        self.correctedPiPCommonStartOffsetSeconds = correctedPiPCommonStartOffsetSeconds
        self.correctionFailureReason = correctionFailureReason
        self.metadataSnapshot = metadataSnapshot
        self.airPodsAudioPlan = airPodsAudioPlan
        self.audioPlan = audioPlan
        self.lutCube = lutCube
        self.lutIntensity = min(max(lutIntensity.isFinite ? lutIntensity : 0, 0), 1)
        self.softwareApertureFNumber = softwareApertureFNumber
        self.storagePolicy = storagePolicy
        self.regionalLUT = regionalLUT
        self.completesCompositionInForeground = completesCompositionInForeground
        self.backgroundCompositionEnabled = backgroundCompositionEnabled
        self.pipLayoutTimeline = pipLayoutTimeline.filter { $0.mediaSeconds.isFinite && $0.mediaSeconds >= 0 }.sorted { $0.mediaSeconds < $1.mediaSeconds }
        self.realtimeCompositionURL = realtimeCompositionURL
        self.compositionVideoBitRate = compositionVideoBitRate.flatMap { $0 > 0 ? $0 : nil }
        self.realtimeCompositionHostStartSeconds = realtimeCompositionHostStartSeconds
        self.finalMixHostStartSeconds = finalMixHostStartSeconds
        self.pipConfiguration = pipConfiguration
        self.hud = hud
        self.denoise = denoise
        self.dualAspectPlan = dualAspectPlan
        self.lutScope = lutScope ?? (lutBackgroundOnly ? .background : .fullFrame)
        self.independentDualAspectConfiguration = independentDualAspectConfiguration
        self.independentDualAspectSourcesAreNative = independentDualAspectSourcesAreNative
        self.slowMotion = slowMotion
        self.timeLapse = timeLapse
        self.completedOutputs = completedOutputs
        self.photoIdentifiers = photoIdentifiers
        self.priorityCompleted = priorityCompleted
        self.idleCompleted = idleCompleted
        self.mapCacheState = mapCacheState
            ?? (hud?.requiresMapSnapshots == true ? .pending : .notRequired)
        self.mapCacheError = nil
        self.legacyState = nil
        self.blockedReason = nil
        self.lastError = nil
    }

    private static func unique(_ urls: [URL]) -> [URL] {
        var seen = Set<URL>()
        return urls.filter { seen.insert($0).inserted }
    }

    var lutBackgroundOnly: Bool { lutScope == .background }
    var processingVideoURLs: [URL] { correctedVideoURLs ?? originalVideoURLs }
    var priorityRetimeRequired: Bool { slowMotion && !timeLapse }
    var priorityDenoiseRequired: Bool { denoise }
    var idleCompositionRequired: Bool {
        pipConfiguration != nil
            || hud != nil
            || audioPlan != nil
            || dualAspectPlan != nil
            || (independentDualAspectConfiguration != nil
                && !independentDualAspectPriorityOutputsAreComplete)
    }

    var independentDualAspectPriorityOutputsAreComplete: Bool {
        completedOutputs["dual.independent.vertical.final"] != nil
            && completedOutputs["dual.independent.horizontal.final"] != nil
    }

    private enum CodingKeys: String, CodingKey {
        case id, directory, originalVideoURLs, correctedVideoURLs
        case correctedVideoOffsetsFromCommonStart, correctedPiPCommonStartOffsetSeconds
        case correctionFailureReason
        case metadataSnapshot, audioPlan, airPodsAudioPlan, lutCube
        case lutIntensity, storagePolicy, regionalLUT, pipConfiguration, hud, denoise
        case completesCompositionInForeground, backgroundCompositionEnabled, pipLayoutTimeline, realtimeCompositionURL, compositionVideoBitRate, realtimeCompositionHostStartSeconds, finalMixHostStartSeconds
        case softwareApertureFNumber
        case dualAspectPlan, lutBackgroundOnly, lutScope, independentDualAspectConfiguration
        case independentDualAspectSourcesAreNative
        case slowMotion, timeLapse, completedOutputs, photoIdentifiers, priorityCompleted
        case idleCompleted, mapCacheState, mapCacheError, legacyState, blockedReason, lastError
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        directory = try values.decode(URL.self, forKey: .directory)
        originalVideoURLs = Self.unique(try values.decode([URL].self, forKey: .originalVideoURLs))
        correctedVideoURLs = try values.decodeIfPresent([URL].self, forKey: .correctedVideoURLs)
            .map(Self.unique)
        correctedVideoOffsetsFromCommonStart = try values.decodeIfPresent(
            [Double].self, forKey: .correctedVideoOffsetsFromCommonStart
        )
        correctedPiPCommonStartOffsetSeconds = try values.decodeIfPresent(
            Double.self, forKey: .correctedPiPCommonStartOffsetSeconds
        )
        correctionFailureReason = try values.decodeIfPresent(String.self, forKey: .correctionFailureReason)
        metadataSnapshot = try values.decodeIfPresent(
            CaptureMetadataSnapshot.self,
            forKey: .metadataSnapshot
        )
        airPodsAudioPlan = try values.decodeIfPresent(AirPodsMovieAudioPlan.self, forKey: .airPodsAudioPlan)
        audioPlan = try values.decodeIfPresent(
            DualCaptureAudioRenderPlan.self,
            forKey: .audioPlan
        )
        lutCube = try values.decodeIfPresent(CubeLUT.self, forKey: .lutCube)
        let decodedIntensity = try values.decodeIfPresent(Double.self, forKey: .lutIntensity) ?? 1
        lutIntensity = min(max(decodedIntensity.isFinite ? decodedIntensity : 0, 0), 1)
        softwareApertureFNumber = try values.decodeIfPresent(
            Double.self,
            forKey: .softwareApertureFNumber
        )
        // Journals written before storagePolicy were introduced had already
        // exposed their originals to Photos. Preserve that contract on read.
        storagePolicy = try values.decodeIfPresent(
            CaptureOutputStoragePolicy.self,
            forKey: .storagePolicy
        ) ?? .originalAndProcessed
        regionalLUT = try values.decodeIfPresent(RegionLUTSnapshot.self, forKey: .regionalLUT)
        completesCompositionInForeground = try values.decodeIfPresent(Bool.self, forKey: .completesCompositionInForeground) ?? false
        backgroundCompositionEnabled = try values.decodeIfPresent(Bool.self, forKey: .backgroundCompositionEnabled) ?? true
        pipLayoutTimeline = (try values.decodeIfPresent([PiPVideoLayoutSample].self, forKey: .pipLayoutTimeline) ?? []).filter { $0.mediaSeconds.isFinite && $0.mediaSeconds >= 0 }.sorted { $0.mediaSeconds < $1.mediaSeconds }
        realtimeCompositionURL = try values.decodeIfPresent(URL.self, forKey: .realtimeCompositionURL)
        compositionVideoBitRate = try values.decodeIfPresent(Int.self, forKey: .compositionVideoBitRate).flatMap { $0 > 0 ? $0 : nil }
        realtimeCompositionHostStartSeconds = try values.decodeIfPresent(Double.self, forKey: .realtimeCompositionHostStartSeconds)
        finalMixHostStartSeconds = try values.decodeIfPresent(Double.self, forKey: .finalMixHostStartSeconds)
        pipConfiguration = try values.decodeIfPresent(
            MultiCamPreviewConfiguration.self,
            forKey: .pipConfiguration
        )
        hud = try values.decodeIfPresent(DeferredCaptureHUD.self, forKey: .hud)
        denoise = try values.decodeIfPresent(Bool.self, forKey: .denoise) ?? false
        dualAspectPlan = try values.decodeIfPresent(
            PendingDualAspectProcessingPlan.self,
            forKey: .dualAspectPlan
        )
        let legacyBackgroundOnly = try values.decodeIfPresent(
            Bool.self,
            forKey: .lutBackgroundOnly
        ) ?? false
        lutScope = try values.decodeIfPresent(
            DeferredCaptureLUTScope.self,
            forKey: .lutScope
        ) ?? (legacyBackgroundOnly ? .background : .fullFrame)
        independentDualAspectConfiguration = try values.decodeIfPresent(
            DualAspectPreviewConfiguration.self,
            forKey: .independentDualAspectConfiguration
        )
        independentDualAspectSourcesAreNative = try values.decodeIfPresent(
            Bool.self,
            forKey: .independentDualAspectSourcesAreNative
        ) ?? false
        slowMotion = try values.decodeIfPresent(Bool.self, forKey: .slowMotion) ?? false
        timeLapse = try values.decodeIfPresent(Bool.self, forKey: .timeLapse) ?? false
        completedOutputs = try values.decodeIfPresent(
            [String: URL].self,
            forKey: .completedOutputs
        ) ?? [:]
        photoIdentifiers = try values.decodeIfPresent(
            [String: String].self,
            forKey: .photoIdentifiers
        ) ?? [:]
        priorityCompleted = try values.decodeIfPresent(
            Bool.self,
            forKey: .priorityCompleted
        ) ?? false
        idleCompleted = try values.decodeIfPresent(Bool.self, forKey: .idleCompleted) ?? false
        mapCacheState = try values.decodeIfPresent(
            DeferredCaptureMapCacheState.self,
            forKey: .mapCacheState
        ) ?? (hud?.requiresMapSnapshots == true ? .pending : .notRequired)
        mapCacheError = try values.decodeIfPresent(String.self, forKey: .mapCacheError)
        legacyState = try values.decodeIfPresent(
            DeferredCaptureLegacyState.self,
            forKey: .legacyState
        )
        blockedReason = try values.decodeIfPresent(String.self, forKey: .blockedReason)
        lastError = try values.decodeIfPresent(String.self, forKey: .lastError)
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encodeIfPresent(airPodsAudioPlan, forKey: .airPodsAudioPlan)
        try values.encode(id, forKey: .id)
        try values.encode(directory, forKey: .directory)
        try values.encode(originalVideoURLs, forKey: .originalVideoURLs)
        try values.encodeIfPresent(correctedVideoURLs, forKey: .correctedVideoURLs)
        try values.encodeIfPresent(
            correctedVideoOffsetsFromCommonStart, forKey: .correctedVideoOffsetsFromCommonStart
        )
        try values.encodeIfPresent(
            correctedPiPCommonStartOffsetSeconds, forKey: .correctedPiPCommonStartOffsetSeconds
        )
        try values.encodeIfPresent(correctionFailureReason, forKey: .correctionFailureReason)
        try values.encodeIfPresent(metadataSnapshot, forKey: .metadataSnapshot)
        try values.encodeIfPresent(audioPlan, forKey: .audioPlan)
        try values.encodeIfPresent(lutCube, forKey: .lutCube)
        try values.encode(lutIntensity, forKey: .lutIntensity)
        try values.encodeIfPresent(softwareApertureFNumber, forKey: .softwareApertureFNumber)
        try values.encode(storagePolicy, forKey: .storagePolicy)
        try values.encodeIfPresent(regionalLUT, forKey: .regionalLUT)
        try values.encode(completesCompositionInForeground, forKey: .completesCompositionInForeground)
        try values.encode(backgroundCompositionEnabled, forKey: .backgroundCompositionEnabled)
        try values.encode(pipLayoutTimeline, forKey: .pipLayoutTimeline)
        try values.encodeIfPresent(realtimeCompositionURL, forKey: .realtimeCompositionURL)
        try values.encodeIfPresent(compositionVideoBitRate, forKey: .compositionVideoBitRate)
        try values.encodeIfPresent(realtimeCompositionHostStartSeconds, forKey: .realtimeCompositionHostStartSeconds)
        try values.encodeIfPresent(finalMixHostStartSeconds, forKey: .finalMixHostStartSeconds)
        try values.encodeIfPresent(pipConfiguration, forKey: .pipConfiguration)
        try values.encodeIfPresent(hud, forKey: .hud)
        try values.encode(denoise, forKey: .denoise)
        try values.encodeIfPresent(dualAspectPlan, forKey: .dualAspectPlan)
        try values.encode(lutBackgroundOnly, forKey: .lutBackgroundOnly)
        try values.encode(lutScope, forKey: .lutScope)
        try values.encodeIfPresent(
            independentDualAspectConfiguration,
            forKey: .independentDualAspectConfiguration
        )
        try values.encode(
            independentDualAspectSourcesAreNative,
            forKey: .independentDualAspectSourcesAreNative
        )
        try values.encode(slowMotion, forKey: .slowMotion)
        try values.encode(timeLapse, forKey: .timeLapse)
        try values.encode(completedOutputs, forKey: .completedOutputs)
        try values.encode(photoIdentifiers, forKey: .photoIdentifiers)
        try values.encode(priorityCompleted, forKey: .priorityCompleted)
        try values.encode(idleCompleted, forKey: .idleCompleted)
        try values.encode(mapCacheState, forKey: .mapCacheState)
        try values.encodeIfPresent(mapCacheError, forKey: .mapCacheError)
        try values.encodeIfPresent(legacyState, forKey: .legacyState)
        try values.encodeIfPresent(blockedReason, forKey: .blockedReason)
        try values.encodeIfPresent(lastError, forKey: .lastError)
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
    private let dualAspectProcessor = DualAspectVideoProcessor(usesSoftwareRenderer: true)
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
    private let audioProcessor = AudioCompanionMovieProcessor()
    // RESOPT1002: A recovery pass can finish between enqueue and the foreground request.
    // Retain only small completion readbacks so that request does not render/save twice.
    private struct CompletedReadback: Sendable {
        let urls: [URL]
        let photoIdentifiers: [String]
        let originalIdentifiers: [String]
    }
    private var completedReadbacks: [UUID: CompletedReadback] = [:]
    private var completedReadbackOrder: [UUID] = []
    private var isBusy = false
    private var originalSaveTasks: [UUID: Task<[String], Error>] = [:]
    private var priorityQueueJobs: Set<UUID> = []
    private var activeQueueJob: UUID?
    private var autoRetryAttempts: [UUID: Int] = [:]
    private var activeQueueStage = "Waiting"
    private var compositionProgress: [UUID: Double] = [:]
    private var compositionProgressCallbacks: [UUID: @Sendable (Double) -> Void] = [:]
    private var compositionGPUJobs = Set<UUID>()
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
            center.addObserver(forName: CameraProcessingActivity.recordingDidFinish, object: nil, queue: nil) { _ in
                // RESOPT1002: resume work that yielded to a newer take without a user action.
                Task { _ = await CaptureProcessingQueue.shared.runPending(mode: .priorityRecovery) }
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

    private func acquireProcessingSlot(priority: Bool) async throws {
        if priority { priorityWaiterCount += 1 }
        defer {
            if priority { priorityWaiterCount -= 1 }
        }

        while isBusy || (!priority && priorityWaiterCount > 0) {
            try await Task.sleep(nanoseconds: 25_000_000)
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
        if job.pipConfiguration != nil { scheduledCompositionJobs.insert(job.id) }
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
        guard arguments.contains("-ShotGuideUITestRecordingRepeat"),
              arguments.contains("-ShotGuideUITestNoPreferencePersistence") else { return nil }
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
        if validCompletedReadback(for: jobID) != nil { progress(1); return true }
        guard compositionJobs.insert(jobID).inserted else { return false }
        scheduledCompositionJobs.remove(jobID)
        if allowsGPU { compositionGPUJobs.insert(jobID) }
        compositionProgress[jobID] = 0
        compositionProgressCallbacks[jobID] = progress
        defer {
            compositionJobs.remove(jobID)
            compositionGPUJobs.remove(jobID)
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
            let priority = try await runPriorityStage(job)
            reportCompositionProgress(jobID, 0.10)
            if priority.job.realtimeCompositionURL == nil {
                startMapPreparationIfNeeded(for: priority.job, sourceURLs: priority.targets.map(\.url))
            }
            let final = try await runIdleStage(priority)
            try Task.checkCancellation()
            try retireCompletedJob(final.job, targets: final.targets)
            reportCompositionProgress(jobID, 1)
            return true
        } catch {
            if !Task.isCancelled { persistFailure(at: journalURL(for: initial), error: error) }
            CameraDiagnostics.shared.record(error: error, event: "video_composition_interrupted", fields: [
                "job_id": jobID.uuidString, "cancelled": String(Task.isCancelled), "journal_preserved": "true"
            ])
            return false
        }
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
            return (completed.urls, completed.photoIdentifiers)
        }
        guard priorityQueueJobs.insert(jobID).inserted else { throw ProcessingError.invalidJob("Already processing") }
        defer { priorityQueueJobs.remove(jobID) }
        guard let job = loadNewJob(withID: jobID) else {
            throw ProcessingError.jobNotFound(jobID)
        }
        // Save this take independently of another take's expensive render.
        let identifiers = try await saveOriginals(jobID: jobID)
        await originalsSaved?(identifiers)
        try await acquireProcessingSlot(priority: true)
        defer { releaseProcessingSlot() }
        if let completed = validCompletedReadback(for: jobID) {
            return (completed.urls, completed.photoIdentifiers)
        }

        do {
            let result = try await runForegroundStage(
                loadNewJob(withID: jobID) ?? job, originalsSaved: originalsSaved
            )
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
        guard !CameraProcessingActivity.shared.isRecording else { return }
        guard (try? await acquireProcessingSlot(priority: true)) != nil else { return }
        defer { releaseProcessingSlot() }
        // RESOPT1002: A finish notification or slot wait may outlive the previous take.
        guard !CameraProcessingActivity.shared.isRecording else { return }

        let newURLs = journalURLs(named: "deferred-processing.json")
        let newDirectories = Set(newURLs.map { $0.deletingLastPathComponent().path })
        for url in newURLs {
            guard !Task.isCancelled, !CameraProcessingActivity.shared.isRecording else { return }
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
            guard !Task.isCancelled, !CameraProcessingActivity.shared.isRecording else { return }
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

    /// Returns true when no retryable work failed during this pass. A
    /// permanently blocked job remains journaled for foreground recovery.
    func processPending() async -> Bool {
        var succeeded = true
        let newURLs = journalURLs(named: "deferred-processing.json")
        for url in newURLs {
            guard !Task.isCancelled else { return false }
            guard let job = try? loadJob(at: url) else {
                succeeded = false
                continue
            }
            let isForeground = await MainActor.run { UIApplication.shared.applicationState == .active }
            if !isForeground && !job.backgroundCompositionEnabled { continue }
            if compositionJobs.contains(job.id) { continue }
            if job.blockedReason != nil {
                succeeded = false
                continue
            }
            do {
                try await acquireProcessingSlot(priority: false)
                defer { releaseProcessingSlot() }
                // Reload after waiting: foreground work may have advanced or
                // retired this journal while the render slot was occupied.
                guard !priorityQueueJobs.contains(job.id), !compositionJobs.contains(job.id), !scheduledCompositionJobs.contains(job.id),
                      let current = loadNewJob(withID: job.id) else { continue }
                try await process(job: current)
            } catch {
                if Task.isCancelled { return false }
                persistFailure(at: url, error: error)
                succeeded = false
            }
        }

        let newDirectories = Set(newURLs.map { $0.deletingLastPathComponent().path })
        for url in journalURLs(named: "photo-library-pending.json") {
            guard !Task.isCancelled else { return false }
            guard !newDirectories.contains(url.deletingLastPathComponent().path),
                  existingNewJournal(forLegacyURL: url) == nil else {
                continue
            }
            do {
                let job = try migrateLegacyJournal(at: url)
                try await acquireProcessingSlot(priority: false)
                defer { releaseProcessingSlot() }
                // Reload after waiting: foreground work may have advanced or
                // retired this journal while the render slot was occupied.
                guard !priorityQueueJobs.contains(job.id), !compositionJobs.contains(job.id), !scheduledCompositionJobs.contains(job.id),
                      let current = loadNewJob(withID: job.id) else { continue }
                try await process(job: current)
            } catch {
                if Task.isCancelled { return false }
                if let newURL = existingNewJournal(forLegacyURL: url) {
                    persistFailure(at: newURL, error: error)
                }
                succeeded = false
            }
        }
        return succeeded
    }

    func hasPendingJobs() -> Bool {
        let journals = journalURLs(named: "deferred-processing.json")
        if journals.contains(where: { url in
            guard let job = try? loadJob(at: url) else { return true }
            return job.blockedReason == nil && job.backgroundCompositionEnabled
        }) {
            return true
        }
        return !journalURLs(named: "photo-library-pending.json").isEmpty
    }

    private func process(job initialJob: DeferredCaptureJob) async throws {
        let priority = try await runPriorityStage(initialJob)
        guard !priority.job.idleCompleted else {
            try retireCompletedJob(priority.job, targets: priority.targets)
            return
        }
        let idle = try await runIdleStage(priority)
        try retireCompletedJob(idle.job, targets: idle.targets)
    }

    private func runPriorityStage(
        _ initialJob: DeferredCaptureJob,
        originalsSaved: (@Sendable ([String]) async -> Void)? = nil
    ) async throws -> PriorityRunResult {
        _ = try await saveOriginals(jobID: initialJob.id)
        var job = loadNewJob(withID: initialJob.id) ?? initialJob
        activeQueueJob = job.id
        activeQueueStage = "Preparing"
        defer { activeQueueJob = nil }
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
        if job.storagePolicy == .originalAndProcessed {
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
        let gradedResult = try await processVideoStages(
            job,
            targets: sensorTargets,
            applyRetime: job.priorityRetimeRequired,
            applyDenoise: job.priorityDenoiseRequired,
            applyLUT: true,
            applyHUD: false
        )
        job = gradedResult.job

        var priorityTargets: [VideoTarget]
        if job.independentDualAspectSourcesAreNative,
           job.independentDualAspectConfiguration != nil {
            let result = try await processBaseVideos(
                job,
                sourceTargets: gradedResult.targets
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
        job = try await saveFinalTargets(priorityTargets, job: job)

        job.priorityCompleted = true
        let idleRequired = needsIdleCompletion(job)
        if !idleRequired {
            job.idleCompleted = true
        }
        job.lastError = nil
        job.blockedReason = nil
        try writeJournal(job)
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
        guard (priority.job.completesCompositionInForeground || priority.job.pipConfiguration != nil), !priority.job.idleCompleted else { return priority }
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
        activeQueueStage = "Composing"
        defer { activeQueueJob = nil }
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
                orientation: hud.layout.dashboardLayout?.mapOrientation ?? .northUp
            )
            try Task.checkCancellation()
            guard try RideHUDMapSnapshotProvider.loadValidated(
                cacheDirectory: cacheDirectory,
                timeline: hud.timeline,
                commonStartSeconds: mapTimeline.commonStartSeconds,
                duration: mapTimeline.duration,
                size: size,
                placement: hud.layout.dashboardLayout?.mapPlacement(snapshotSize: size) ?? .bottom,
                orientation: hud.layout.dashboardLayout?.mapOrientation ?? .northUp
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
            orientation: hud.layout.dashboardLayout?.mapOrientation ?? .northUp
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
            completedReadbackOrder.removeAll { $0 == id }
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
        if completedReadbacks[job.id] == nil { completedReadbackOrder.append(job.id) }
        completedReadbacks[job.id] = CompletedReadback(urls: targets.map(\.url),
            photoIdentifiers: targets.compactMap { job.photoIdentifiers[$0.url.path] },
            originalIdentifiers: job.originalVideoURLs.compactMap { job.photoIdentifiers[$0.path] })
        while completedReadbackOrder.count > 32 {
            completedReadbacks.removeValue(forKey: completedReadbackOrder.removeFirst())
        }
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
            originalIdentities: originalIdentities
        )
        job.photoIdentifiers.merge(updates) { _, new in new }
        try writeJournal(job)
        return job
    }

    private func attachAirPodsAudio(_ targets: [VideoTarget], job initial: DeferredCaptureJob)
        async throws -> (job: DeferredCaptureJob, targets: [VideoTarget]) {
        guard let plan = initial.airPodsAudioPlan else { return (initial, targets) }
        if let failure = plan.take.failure {
            throw ProcessingError.permanent("Independent microphone recording failed: " + failure)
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
        job initialJob: DeferredCaptureJob
    ) async throws -> DeferredCaptureJob {
        var job = initialJob
        for target in targets {
            try Task.checkCancellation()
            let updates = try await saveArtifacts([target.url], kind: .video, job: job)
            job.photoIdentifiers.merge(updates) { _, new in new }
            job.completedOutputs["\(target.key).final"] = target.url
            try writeJournal(job)
        }
        return job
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
                "audioSynthesis": "ClearSceneSelectiveFusion.v1"
            ]),
            displayLines: fileLines + [
                "Synthesis: ClearSceneSelectiveFusion.v1"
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

    private func processBaseVideos(
        _ initialJob: DeferredCaptureJob,
        sourceTargets: [VideoTarget]? = nil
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
                job: job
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
            let set = try await dualAspectProcessor.process(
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
        job initialJob: DeferredCaptureJob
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
            let derivatives = try await dualAspectProcessor.process(
                verticalSourceURL: frontCopy,
                horizontalSourceURL: backCopy,
                verticalResolution: configuration.verticalResolution,
                horizontalResolution: configuration.horizontalResolution,
                verticalCenter: configuration.verticalCenter.point,
                horizontalCenter: configuration.appliedHorizontalCenter.point,
                metadataSnapshot: job.metadataSnapshot
            )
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
        let useGPU = compositionGPUJobs.contains(job.id) || (resourcePlan.usesGPU && !job.backgroundCompositionEnabled)
        let processor = useGPU
            ? foregroundPiPProcessor : pipProcessor
        CameraDiagnostics.shared.record("video_processing_resources_selected", fields: [
            "job_id": job.id.uuidString, "stage": "pip",
            "renderer": useGPU ? "gpu" : "cpu",
            "export_workers": "1"
        ])
        let output = try await processor.process(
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
            onProgress: { [weak self] fraction in
                Task { await self?.reportCompositionProgress(initialJob.id, 0.20 + 0.75 * fraction) }
            }
        )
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
        mapSnapshots: RideHUDMapSnapshotProvider.Snapshots? = nil
    ) async throws -> (job: DeferredCaptureJob, targets: [VideoTarget]) {
        var job = initialJob
        // APRALL2801: the software-aperture blur is baked in the same LUT export
        // pass. When there is no LUT but blur is requested, run the pass with an
        // identity LUT so only the masked background blur is applied.
        let wantsSoftwareAperture = job.softwareApertureFNumber
            .map { SoftwareApertureRenderer.hasEffect(fNumber: $0) } ?? false
        let resolvedLUTItem = applyLUT ? try await resolveLUT(for: job) : nil
        let lutItem = resolvedLUTItem
            ?? ((applyLUT && wantsSoftwareAperture) ? CameraLUTItem(cube: LUTCatalog.identity3D()) : nil)
        let isBackgroundRenderer = await usesSoftwareRendererForPriority()
        let useSoftwarePriorityRenderer = !compositionGPUJobs.contains(job.id) && (isBackgroundRenderer || (compositionJobs.contains(job.id) && job.backgroundCompositionEnabled))
        let denoiseProcessor = useSoftwarePriorityRenderer
            ? backgroundDenoisedProcessor
            : denoisedProcessor
        let lutProcessor = useSoftwarePriorityRenderer
            ? backgroundLUTVideoProcessor
            : lutVideoProcessor
        if let lutItem, lutItem.cube.descriptor.dimension == .oneD {
            throw ProcessingError.permanent("1D LUT video processing is unsupported")
        }
        // RESOPT1002: Only independent, stateless LUT exports share a task group.
        // Journals and Photos remain owned by this actor; source order is restored after rendering.
        if targets.count > 1, !applyRetime, !applyDenoise, !applyHUD,
           applyLUT, let lutItem, hasRenderableLUT(in: job, item: lutItem),
           !wantsSoftwareAperture, !useSoftwarePriorityRenderer, job.regionalLUT == nil, job.lutScope == .fullFrame {
            let plan = await videoResourcePlan(targets: targets)
            if plan.maximumConcurrentVideoExports > 1 {
                return try await processIndependentLUTTargets(job, targets: targets, item: lutItem, plan: plan)
            }
        }
        var resultTargets: [VideoTarget] = []

        for target in targets {
            try Task.checkCancellation()
            var currentURL = target.url

            if applyRetime, job.slowMotion, !job.timeLapse {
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
                        let renderedURL = try await denoiseProcessor.process(
                            sourceURL: sourceCopy,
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

            let shouldApplyLUT = applyLUT
                && (hasRenderableLUT(in: job, item: lutItem) || wantsSoftwareAperture)
            if shouldApplyLUT, let lutItem {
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
                    let rendered = try await lutProcessor.process(
                        sourceURL: sourceCopy,
                        item: lutItem,
                        intensity: job.lutIntensity,
                        metadataSnapshot: job.metadataSnapshot,
                        backgroundOnly: job.lutScope == .background,
                        regionalLUT: job.regionalLUT,
                        softwareApertureFNumber: wantsSoftwareAperture
                            ? job.softwareApertureFNumber : nil
                    )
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
                    let rendered = try await hudVideoProcessor.process(
                        sourceURL: sourceCopy,
                        style: hud.style,
                        measurementSystem: hud.measurementSystem,
                        timeline: hud.timeline,
                        commonStartSeconds: hudCommonStartSeconds(
                            for: target.key,
                            job: job,
                            hud: hud
                        ),
                        layout: hud.layout,
                        mapSnapshots: mapSnapshots,
                        metadataSnapshot: job.metadataSnapshot
                    )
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
            isForeground: runtime.0, isRecording: CameraProcessingActivity.shared.isRecording,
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
        _ initialJob: DeferredCaptureJob, targets: [VideoTarget], item: CameraLUTItem,
        plan: MediaProcessingResourcePlan
    ) async throws -> (job: DeferredCaptureJob, targets: [VideoTarget]) {
        var job = initialJob
        var results = targets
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
                                guard active, !CameraProcessingActivity.shared.isRecording,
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
            while next < min(inputs.count, plan.maximumConcurrentVideoExports) {
                try checkPriorityResources()
                if next > 0 {
                    let current = await videoResourcePlan(targets: targets)
                    if current.maximumConcurrentVideoExports < plan.maximumConcurrentVideoExports { break }
                }
                submit(inputs[next])
                next += 1
            }
            while let (input, output) = try await group.next() {
                try Task.checkCancellation()
                let saved = try checkpointGeneratedStage(output, key: "\(input.target.key).lut",
                    expectedURL: input.expectedURL, job: job)
                job = saved.job
                results[input.index] = VideoTarget(key: input.target.key, url: saved.url)
                if next < inputs.count {
                    // Re-evaluate between batches; a new recording or reduced headroom
                    // drains current workers before admitting another export.
                    let current = await videoResourcePlan(targets: targets)
                    if current.maximumConcurrentVideoExports < plan.maximumConcurrentVideoExports {
                        while let (pending, rendered) = try await group.next() {
                            try Task.checkCancellation()
                            let saved = try checkpointGeneratedStage(rendered, key: "\(pending.target.key).lut",
                                expectedURL: pending.expectedURL, job: job)
                            job = saved.job
                            results[pending.index] = VideoTarget(key: pending.target.key, url: saved.url)
                        }
                    }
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
        guard let identifier = job.dualAspectPlan?.lutIdentifier,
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
        originalIdentities: [String: URL] = [:]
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
            let filename = photoLibraryFilename(for: identity)
            if let identifier = existingPhotoIdentifier(
                filename: filename,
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
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for item in pending {
                    let request = PHAssetCreationRequest.forAsset()
                    request.creationDate = item.date
                    request.location = job.metadataSnapshot?.photoLibraryLocation
                    let options = PHAssetResourceCreationOptions()
                    options.originalFilename = item.filename
                    options.shouldMoveFile = false
                    request.addResource(
                        with: kind == .video ? .video : .audio,
                        fileURL: item.url,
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
        let candidates = Set([filename])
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
        guard !CameraProcessingActivity.shared.isRecording,
              thermal != .critical,
              CameraDiagnostics.currentMemoryPressure != .critical else {
            throw ProcessingError.resourceConstrained
        }
    }

    private func checkIdleResources() throws {
        try checkPriorityResources()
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
        try fileManager.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
    }

    private func stageURL(job: DeferredCaptureJob, key: String, fileExtension: String) -> URL {
        job.directory
            .appendingPathComponent("DeferredOutputs", isDirectory: true)
            .appendingPathComponent("\(safeComponent(key)).\(fileExtension)")
    }

    func queueSnapshot() -> [CaptureProcessingQueueItem] {
        journalURLs(named: "deferred-processing.json").compactMap { try? loadJob(at: $0) }
            .filter { !$0.idleCompleted }.map { queueItem(for: $0) }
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
        let stage = scheduledCompositionJobs.contains(job.id) && job.hud?.requiresMapSnapshots == true && job.mapCacheState != .ready ? "Preparing Map"
            : originalSaveTasks[job.id] != nil ? "Saving Original"
            : activeQueueJob == job.id ? activeQueueStage
            : mapPreparationTasks[job.id] != nil ? "Preparing Map"
            : scheduledCompositionJobs.contains(job.id) ? "Waiting for Background Processing"
            : reason != nil ? (waiting ? "Waiting" : Self.failureStage(autoRetryAttempts[job.id, default: 0])) : "Queued"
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
            operations: queueOperations(for: job), storagePolicy: job.storagePolicy)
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
        if job.slowMotion { result.append(.init(kind: .slowMotion)) }
        if job.timeLapse { result.append(.init(kind: .timeLapse)) }
        return result
    }

    // QUECTL1003: dispatch one durable job; never clear Photos identifiers or render checkpoints.
    func runQueueJob(_ id: UUID, mode: CaptureProcessingQueue.RunMode) async throws -> Bool {
        guard let initial = loadNewJob(withID: id) else { return validCompletedReadback(for: id) != nil }
        guard queueItem(for: initial).canStart else { return false }
        if mode == .automaticRetry {
            guard queueItem(for: initial).canRetry,
                  autoRetryAttempts[id, default: 0] < Self.maximumAutoRetryAttempts else { return false }
            autoRetryAttempts[id, default: 0] += 1
            try await Task.sleep(for: .seconds(2 * autoRetryAttempts[id, default: 1]))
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
    nonisolated static let maximumAutoRetryAttempts = 3

    nonisolated static func failureStage(_ attempts: Int) -> String {
        attempts < maximumAutoRetryAttempts ? "Retrying (\(attempts)/\(maximumAutoRetryAttempts))" : "Failed"
    }

    func autoRetryFailedJobs() async {
        let jobs = journalURLs(named: "deferred-processing.json").compactMap { try? loadJob(at: $0) }
            .filter { !$0.idleCompleted }
        for job in jobs {
            let foreground = await MainActor.run { UIApplication.shared.applicationState == .active }
            if !foreground && !job.backgroundCompositionEnabled { continue }
            while !Task.isCancelled,
                  autoRetryAttempts[job.id, default: 0] < Self.maximumAutoRetryAttempts,
                  let current = loadNewJob(withID: job.id), queueItem(for: current).canRetry {
                let attempt = autoRetryAttempts[job.id, default: 0] + 1
                autoRetryAttempts[job.id] = attempt
                try? await Task.sleep(for: .seconds(2 * attempt))
                CameraDiagnostics.shared.record("processing_queue_auto_retry", fields: [
                    "kind": "video", "job": job.id.uuidString, "attempt": String(attempt)
                ])
                try? await retryQueueJob(job.id, isUserInitiated: false)
            }
        }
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
        autoRetryAttempts[id] = nil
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
        let result = String(value.map { character in
            character.isLetter || character.isNumber || character == "-" || character == "_"
                ? character
                : "-"
        })
        return result.isEmpty ? "stage" : result
    }

    private func appSupportShotGuideRoot() throws -> URL {
        try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("ShotGuide", isDirectory: true)
    }

    private func journalURLs(named name: String) -> [URL] {
        guard let root = try? appSupportShotGuideRoot() else { return [] }
        var directories: [URL] = [root]
        let firstLevel = (try? fileManager.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey]
        )) ?? []
        for entry in firstLevel {
            directories.append(entry)
            guard (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
                continue
            }
            let secondLevel = (try? fileManager.contentsOfDirectory(
                at: entry,
                includingPropertiesForKeys: [.isDirectoryKey]
            )) ?? []
            directories.append(contentsOf: secondLevel)
        }
        return directories
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map { $0.appendingPathComponent(name) }
            .filter { fileManager.fileExists(atPath: $0.path) }
            .sorted { $0.path < $1.path }
    }

    private func journalURL(for job: DeferredCaptureJob) -> URL {
        job.directory.appendingPathComponent("deferred-processing.json")
    }

    // HKDEL1002A: protect all HUD journals, including legacy jobs with retired fields.
    nonisolated static func excludeHUDDataFromBackup(directory: URL, hud: DeferredCaptureHUD?) throws {
        guard hud != nil else { return }
        let journal = directory.appendingPathComponent("deferred-processing.json")
        for var url in [directory, journal] where FileManager.default.fileExists(atPath: url.path) {
            guard try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup != true else { continue }
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
        }
    }

    private func writeJournal(_ job: DeferredCaptureJob) throws {
        try fileManager.createDirectory(at: job.directory, withIntermediateDirectories: true)
        try Self.excludeHUDDataFromBackup(directory: job.directory, hud: job.hud)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let journal = journalURL(for: job)
        try encoder.encode(job).write(to: journal, options: .atomic)
        try Self.excludeHUDDataFromBackup(directory: job.directory, hud: job.hud)
        // lutCube is embedded in this journal; protecting the journal protects
        // the snapshot and lets the idle worker resume after first unlock.
        try applyFileProtection(to: journal.deletingLastPathComponent())
        try applyFileProtection(to: journal)
    }

    private func loadJob(at url: URL) throws -> DeferredCaptureJob {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let data = try Data(contentsOf: url)
        let stored = try decoder.decode(DeferredCaptureJob.self, from: data)
        try Self.excludeHUDDataFromBackup(directory: url.deletingLastPathComponent(), hud: stored.hud)
        // iOS may relocate the data container during an app update. The
        // journal's location anchors the same take; keep its schema and IDs.
        let restored = try Self.rebasedJournalData(data, storedDirectory: stored.directory,
                                                   actualDirectory: url.deletingLastPathComponent())
        guard restored != data else { return stored }
        var relocated = try decoder.decode(DeferredCaptureJob.self, from: restored)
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
        let marker = "/Library/Application Support/ShotGuide/"
        let oldPath = storedDirectory.standardizedFileURL.path
        let newPath = actualDirectory.standardizedFileURL.path
        guard oldPath != newPath,
              let oldMarker = oldPath.range(of: marker), let newMarker = newPath.range(of: marker),
              oldPath[oldMarker.lowerBound...] == newPath[newMarker.lowerBound...] else { return data }
        let oldRoot = String(oldPath[..<oldMarker.lowerBound])
        let newRoot = String(newPath[..<newMarker.lowerBound])
        func path(_ text: String) -> String {
            if text.hasPrefix(oldRoot + "/") { return newRoot + text.dropFirst(oldRoot.count) }
            if let url = URL(string: text), url.isFileURL, url.path.hasPrefix(oldRoot + "/") {
                return URL(fileURLWithPath: newRoot + url.path.dropFirst(oldRoot.count),
                           isDirectory: url.hasDirectoryPath).absoluteString
            }
            return text
        }
        func relocate(_ value: Any) -> Any {
            if let text = value as? String { return path(text) }
            if let array = value as? [Any] { return array.map(relocate) }
            if let object = value as? [String: Any] {
                var result: [String: Any] = [:]
                for (key, value) in object where path(key) == key { result[key] = relocate(value) }
                for (key, value) in object where result[path(key)] == nil { result[path(key)] = relocate(value) }
                return result
            }
            return value
        }
        return try JSONSerialization.data(withJSONObject: relocate(JSONSerialization.jsonObject(with: data)),
                                          options: [.sortedKeys])
    }

    private func loadNewJob(withID id: UUID) -> DeferredCaptureJob? {
        journalURLs(named: "deferred-processing.json").compactMap { try? loadJob(at: $0) }
            .first { $0.id == id }
    }

    private func persistFailure(at url: URL, error: Error) {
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
        let candidate = url.deletingLastPathComponent()
            .appendingPathComponent("deferred-processing.json")
        return fileManager.fileExists(atPath: candidate.path) ? candidate : nil
    }

    private func migrateLegacyJournal(at url: URL) throws -> DeferredCaptureJob {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let data = try Data(contentsOf: url)
        let stored = try decoder.decode(PendingDualCapturePhotoSave.self, from: data)
        let restored = try stored.videoURLs.first.map {
            try Self.rebasedJournalData(data, storedDirectory: $0.deletingLastPathComponent(),
                                        actualDirectory: url.deletingLastPathComponent())
        } ?? data
        let legacy = try decoder.decode(PendingDualCapturePhotoSave.self, from: restored)
        guard !legacy.videoURLs.isEmpty else {
            throw ProcessingError.invalidJob("legacy videoURLs is empty")
        }

        let originalPaths = legacyOriginalPaths(legacy)
        let originalVideoURLs = legacy.videoURLs.filter {
            originalPaths.contains($0.path)
        }
        let originals = originalVideoURLs.isEmpty ? legacy.videoURLs : originalVideoURLs
        var completedOutputs: [String: URL] = [:]
        let legacyDerivedVideoURLs = legacy.videoURLs.filter {
            !originalPaths.contains($0.path)
        }
        for (index, url) in legacyDerivedVideoURLs.enumerated() {
            completedOutputs["legacy.video.\(index)"] = url
        }
        for (index, url) in legacy.audioURLs.enumerated() {
            completedOutputs["legacy.audio.\(index)"] = url
        }
        if let plan = legacy.audioRenderPlan {
            for source in plan.unusedRouteSources {
                let companion = source.sourceURL.deletingPathExtension()
                    .appendingPathExtension("audio.mov")
                if legacy.videoURLs.contains(where: { $0.path == companion.path }) {
                    completedOutputs["audio.companion.\(safeComponent(source.routeID))"] = companion
                }
            }
            if legacy.videoURLs.contains(where: { $0.path == plan.finalMixMovieURL.path }) {
                completedOutputs["audio.finalMix"] = plan.finalMixMovieURL
            }
        }
        var job = DeferredCaptureJob(
            directory: url.deletingLastPathComponent(),
            originalVideoURLs: originals,
            metadataSnapshot: legacy.metadataSnapshot,
            audioPlan: legacy.audioRenderPlan,
            lutCube: nil,
            lutIntensity: legacy.dualAspectProcessingPlan?.lutIntensity ?? 0,
            storagePolicy: legacy.dualAspectProcessingPlan?.outputStoragePolicy
                ?? .originalAndProcessed,
            pipConfiguration: nil,
            hud: nil,
            denoise: false,
            dualAspectPlan: legacy.dualAspectProcessingPlan,
            lutBackgroundOnly: false,
            independentDualAspectConfiguration: nil,
            slowMotion: false,
            completedOutputs: completedOutputs,
            photoIdentifiers: legacy.videoIdentifiers.merging(legacy.audioIdentifiers) {
                old, _ in old
            }
        )
        job.legacyState = DeferredCaptureLegacyState(
            derivedVideoURLs: legacyDerivedVideoURLs,
            derivedAudioURLs: legacy.audioURLs
        )
        try writeJournal(job)
        try retireLegacyJournal(at: url)
        return job
    }

    private func legacyOriginalPaths(_ legacy: PendingDualCapturePhotoSave) -> Set<String> {
        let videoPaths = Set(legacy.videoURLs.map(\.path))
        var paths = Set<String>()
        if let sourceURL = legacy.dualAspectProcessingPlan?.sourceURL,
           videoPaths.contains(sourceURL.path) {
            paths.insert(sourceURL.path)
        }
        if let manifest = legacy.audioRenderPlan?.baseManifest {
            for url in [manifest.backVideoURL, manifest.frontVideoURL]
                where videoPaths.contains(url.path) {
                paths.insert(url.path)
            }
        }
        return paths.isEmpty ? videoPaths : paths
    }

    private func retireLegacyJournal(at url: URL) throws {
        let base = url.appendingPathExtension("migrated")
        var destination = base
        var index = 1
        while fileManager.fileExists(atPath: destination.path) {
            destination = url.appendingPathExtension("migrated-\(index)")
            index += 1
        }
        // The new journal was durably written before this rename. Keeping a
        // recoverable retired copy also prevents the old foreground loader
        // from seeing the same job again.
        try fileManager.moveItem(at: url, to: destination)
    }
}
