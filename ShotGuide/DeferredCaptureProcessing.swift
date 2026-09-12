@preconcurrency import AVFoundation
import CoreGraphics
import Foundation
import LUTKit
import Photos

struct DeferredCaptureHUD: Codable, Sendable {
    let style: RideHUDStyle
    let measurementSystem: RideMeasurementSystem
    let timeline: RideTelemetryTimeline
    let commonStartSeconds: Double
    let layout: RideHUDVideoLayout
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
    let metadataSnapshot: CaptureMetadataSnapshot?
    let audioPlan: DualCaptureAudioRenderPlan?
    let lutCube: CubeLUT?
    let lutIntensity: Double
    let pipConfiguration: MultiCamPreviewConfiguration?
    let hud: DeferredCaptureHUD?
    let denoise: Bool
    let dualAspectPlan: PendingDualAspectProcessingPlan?
    let lutBackgroundOnly: Bool
    let independentDualAspectConfiguration: DualAspectPreviewConfiguration?
    let slowMotion: Bool
    var completedOutputs: [String: URL]
    var photoIdentifiers: [String: String]

    // Optional journal state keeps the public integration surface small while
    // allowing a migrated journal to save old derived artifacts once.
    fileprivate var legacyState: DeferredCaptureLegacyState?
    fileprivate var blockedReason: String?
    fileprivate var lastError: String?

    init(
        directory: URL,
        originalVideoURLs: [URL],
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        audioPlan: DualCaptureAudioRenderPlan? = nil,
        lutCube: CubeLUT? = nil,
        lutIntensity: Double = 1,
        pipConfiguration: MultiCamPreviewConfiguration? = nil,
        hud: DeferredCaptureHUD? = nil,
        denoise: Bool = false,
        dualAspectPlan: PendingDualAspectProcessingPlan? = nil,
        lutBackgroundOnly: Bool = false,
        independentDualAspectConfiguration: DualAspectPreviewConfiguration? = nil,
        slowMotion: Bool = false,
        completedOutputs: [String: URL] = [:],
        photoIdentifiers: [String: String] = [:],
        id: UUID = UUID()
    ) {
        self.id = id
        self.directory = directory
        self.originalVideoURLs = Self.unique(originalVideoURLs)
        self.metadataSnapshot = metadataSnapshot
        self.audioPlan = audioPlan
        self.lutCube = lutCube
        self.lutIntensity = min(max(lutIntensity.isFinite ? lutIntensity : 0, 0), 1)
        self.pipConfiguration = pipConfiguration
        self.hud = hud
        self.denoise = denoise
        self.dualAspectPlan = dualAspectPlan
        self.lutBackgroundOnly = lutBackgroundOnly
        self.independentDualAspectConfiguration = independentDualAspectConfiguration
        self.slowMotion = slowMotion
        self.completedOutputs = completedOutputs
        self.photoIdentifiers = photoIdentifiers
        self.legacyState = nil
        self.blockedReason = nil
        self.lastError = nil
    }

    private static func unique(_ urls: [URL]) -> [URL] {
        var seen = Set<URL>()
        return urls.filter { seen.insert($0).inserted }
    }
}

actor DeferredCaptureProcessing {
    static let shared = DeferredCaptureProcessing()

    private enum MediaKind: Sendable {
        case video
        case audio
    }

    private enum ProcessingError: Error, LocalizedError, Sendable {
        case busy
        case jobNotFound(UUID)
        case invalidJob(String)
        case missingInput(URL)
        case photoLibraryPermissionRequired
        case photoLibrarySaveIncomplete
        case resourceConstrained
        case permanent(String)

        var errorDescription: String? {
            switch self {
            case .busy: "deferred processing is already running"
            case .jobNotFound(let id): "deferred capture job not found: \(id.uuidString)"
            case .invalidJob(let reason): "invalid deferred capture job: \(reason)"
            case .missingInput(let url): "deferred capture input is missing: \(url.path)"
            case .photoLibraryPermissionRequired: "Photo Library permission is not granted"
            case .photoLibrarySaveIncomplete: "Photo Library save readback is incomplete"
            case .resourceConstrained: "low power mode or serious thermal state"
            case .permanent(let reason): reason
            }
        }
    }

    private struct VideoTarget: Sendable {
        let key: String
        let url: URL
    }

    private let fileManager = FileManager.default
    private let dualAspectProcessor = DualAspectVideoProcessor(usesSoftwareRenderer: true)
    private let pipProcessor = DualCapturePiPVideoProcessor(usesSoftwareRenderer: true)
    private let denoisedProcessor = CameraDenoisedVideoProcessor(usesSoftwareRenderer: true)
    private let lutVideoProcessor = CameraLUTVideoProcessor(usesSoftwareRenderer: true)
    private let hudVideoProcessor = RideHUDVideoProcessor(usesSoftwareRenderer: true)
    private let audioProcessor = AudioCompanionMovieProcessor()
    private var isBusy = false

    private init() {}

    func enqueue(_ job: DeferredCaptureJob) throws {
        guard !job.originalVideoURLs.isEmpty else {
            throw ProcessingError.invalidJob("originalVideoURLs is empty")
        }
        try fileManager.createDirectory(
            at: job.directory,
            withIntermediateDirectories: true
        )
        for url in job.originalVideoURLs where fileManager.fileExists(atPath: url.path) {
            try applyFileProtection(to: url)
        }
        try writeJournal(job)
    }

    func saveOriginals(jobID: UUID) async throws -> [String] {
        guard !isBusy else { throw ProcessingError.busy }
        guard let job = loadNewJob(withID: jobID) else {
            throw ProcessingError.jobNotFound(jobID)
        }
        isBusy = true
        defer { isBusy = false }

        let updated = try await saveOriginalAssets(job)
        let identifiers = updated.originalVideoURLs.compactMap {
            updated.photoIdentifiers[$0.path]
        }
        guard identifiers.count == updated.originalVideoURLs.count else {
            throw ProcessingError.photoLibrarySaveIncomplete
        }
        return identifiers
    }

    /// Foreground recovery intentionally performs only the original-media save
    /// and journal migration. It never invokes a video/audio renderer.
    func savePendingOriginals() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }

        let newURLs = journalURLs(named: "deferred-processing.json")
        let newDirectories = Set(newURLs.map { $0.deletingLastPathComponent().path })
        for url in newURLs {
            guard !Task.isCancelled else { return }
            guard let job = try? loadJob(at: url) else { continue }
            do {
                _ = try await saveOriginalAssets(job)
            } catch {
                persistFailure(at: url, error: error)
            }
        }

        for url in journalURLs(named: "photo-library-pending.json") {
            guard !Task.isCancelled else { return }
            guard !newDirectories.contains(url.deletingLastPathComponent().path),
                  existingNewJournal(forLegacyURL: url) == nil else {
                continue
            }
            do {
                let job = try migrateLegacyJournal(at: url)
                _ = try await saveOriginalAssets(job)
            } catch {
                if let migrated = try? loadJob(
                    at: url.deletingLastPathComponent()
                        .appendingPathComponent("deferred-processing.json")
                ) {
                    persistFailure(at: journalURL(for: migrated), error: error)
                }
            }
        }
    }

    /// Returns true when no retryable work failed during this pass. A
    /// permanently blocked job remains journaled for foreground recovery.
    func processPending() async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        defer { isBusy = false }

        var succeeded = true
        let newURLs = journalURLs(named: "deferred-processing.json")
        for url in newURLs {
            guard !Task.isCancelled else { return false }
            guard let job = try? loadJob(at: url) else {
                succeeded = false
                continue
            }
            if job.blockedReason != nil {
                succeeded = false
                continue
            }
            do {
                try await process(job: job)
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
                try await process(job: job)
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
            return job.blockedReason == nil
        }) {
            return true
        }
        return !journalURLs(named: "photo-library-pending.json").isEmpty
    }

    private func process(job initialJob: DeferredCaptureJob) async throws {
        var job = initialJob
        try Task.checkCancellation()
        job = try await saveOriginalAssets(job)
        job = try await saveLegacyDerivedAssets(job)
        job = try await processAudio(job)
        let baseResult = try await processBaseVideos(job)
        let stagedResult = try await processVideoStages(
            baseResult.job,
            targets: baseResult.targets,
            applyRetime: baseResult.job.pipConfiguration == nil,
            applyDenoise: baseResult.job.pipConfiguration == nil,
            applyLUT: baseResult.job.pipConfiguration == nil,
            applyHUD: true
        )
        job = try await saveFinalTargets(stagedResult.targets, job: stagedResult.job)
        job.lastError = nil
        job.blockedReason = nil
        try writeJournal(job)
        let legacyURL = job.directory.appendingPathComponent("photo-library-pending.json")
        if fileManager.fileExists(atPath: legacyURL.path) {
            try retireLegacyJournal(at: legacyURL)
        }
        try fileManager.removeItem(at: journalURL(for: job))
    }

    private func saveOriginalAssets(_ initialJob: DeferredCaptureJob) async throws -> DeferredCaptureJob {
        var job = initialJob
        try Task.checkCancellation()
        for url in job.originalVideoURLs where fileManager.fileExists(atPath: url.path) {
            try applyFileProtection(to: url)
        }
        let updates = try await saveArtifacts(
            job.originalVideoURLs,
            kind: .video,
            job: job
        )
        job.photoIdentifiers.merge(updates) { _, new in new }
        try writeJournal(job)
        return job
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
            job = try await saveInputStage(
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
            try checkStageResources()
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
            let saved = try await saveGeneratedStage(
                result.movieURL,
                key: key,
                expectedURL: expectedURL,
                kind: .video,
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
        if let reusable = try await reusableVideoOutput(
            job: job,
            key: finalKey,
            expectedURL: finalExpectedURL
        ) {
            return reusable.job
        }
        try checkStageResources()
        let finalURL = try await audioProcessor.processFinalMix(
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
        return try await saveGeneratedStage(
            finalURL,
            key: finalKey,
            expectedURL: finalExpectedURL,
            kind: .video,
            job: job
        ).job
    }

    private func processBaseVideos(
        _ initialJob: DeferredCaptureJob
    ) async throws -> (job: DeferredCaptureJob, targets: [VideoTarget]) {
        var job = initialJob
        var targets: [VideoTarget] = []

        if let plan = job.dualAspectPlan {
            let result = try await processSharedDualAspect(plan, job: job)
            job = result.job
            targets.append(contentsOf: result.targets)
        }
        if let configuration = job.independentDualAspectConfiguration {
            let result = try await processIndependentDualAspect(configuration, job: job)
            job = result.job
            targets.append(contentsOf: result.targets)
        }
        if targets.isEmpty {
            targets = job.originalVideoURLs.enumerated().map {
                VideoTarget(key: "video.\($0.offset)", url: $0.element)
            }
        }
        if let configuration = job.pipConfiguration {
            let sourceResult = try await processVideoStages(
                job,
                targets: targets,
                applyRetime: true,
                applyDenoise: true,
                applyLUT: true,
                applyHUD: false
            )
            let pipResult = try await processPiP(
                configuration,
                sourceTargets: sourceResult.targets,
                job: sourceResult.job
            )
            return (pipResult.job, [pipResult.target])
        }
        return (job, targets)
    }

    private func processSharedDualAspect(
        _ plan: PendingDualAspectProcessingPlan,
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
            try checkStageResources()
            let scratch = try makeScratchDirectory(job: job, label: "dual.shared")
            defer { try? fileManager.removeItem(at: scratch) }
            let sourceCopy = try copyInput(
                plan.sourceURL,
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
        job initialJob: DeferredCaptureJob
    ) async throws -> (job: DeferredCaptureJob, targets: [VideoTarget]) {
        guard initialJob.originalVideoURLs.count >= 2 else {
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
            try checkStageResources()
            let scratch = try makeScratchDirectory(job: job, label: "dual.independent")
            defer { try? fileManager.removeItem(at: scratch) }
            // originalVideoURLs is always [back, front]; the processor's
            // vertical pane is front and its horizontal pane is back.
            let frontCopy = try copyInput(
                job.originalVideoURLs[1],
                to: scratch.appendingPathComponent("front.mov")
            )
            let backCopy = try copyInput(
                job.originalVideoURLs[0],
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
        job initialJob: DeferredCaptureJob
    ) async throws -> (job: DeferredCaptureJob, target: VideoTarget) {
        guard sourceTargets.count >= 2 else {
            throw ProcessingError.permanent("PiP requires [back, front] originals")
        }
        let key = "pip"
        let expectedURL = stageURL(job: initialJob, key: key, fileExtension: "mov")
        if let reusable = try await reusableVideoOutput(
            job: initialJob,
            key: key,
            expectedURL: expectedURL
        ) {
            return (reusable.job, VideoTarget(key: key, url: reusable.url))
        }
        try checkStageResources()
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
        let output = try await pipProcessor.process(
            frontURL: frontCopy,
            backURL: backCopy,
            configuration: configuration,
            finalMixAudioURL: finalMixURL,
            metadataSnapshot: job.metadataSnapshot
        )
        try Task.checkCancellation()
        let saved = try await saveGeneratedStage(
            output,
            key: key,
            expectedURL: expectedURL,
            kind: .video,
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
        applyHUD: Bool
    ) async throws -> (job: DeferredCaptureJob, targets: [VideoTarget]) {
        var job = initialJob
        let lutItem = applyLUT ? try await resolveLUT(for: job) : nil
        if let lutItem, lutItem.cube.descriptor.dimension == .oneD {
            throw ProcessingError.permanent("1D LUT video processing is unsupported")
        }
        var resultTargets: [VideoTarget] = []

        for target in targets {
            try Task.checkCancellation()
            var currentURL = target.url
            var didProcess = false

            if applyRetime, job.slowMotion {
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
                    try checkStageResources()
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
                didProcess = true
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
                    try checkStageResources()
                    let scratch = try makeScratchDirectory(job: job, label: key)
                    defer { try? fileManager.removeItem(at: scratch) }
                    let sourceCopy = try copyInput(
                        currentURL,
                        to: scratch.appendingPathComponent("source.mov")
                    )
                    let renderedURL = try await denoisedProcessor.process(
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
                }
                didProcess = true
            }

            if applyLUT, let lutItem, job.lutIntensity > 0,
               lutItem.id != "identity" {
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
                    try checkStageResources()
                    let scratch = try makeScratchDirectory(job: job, label: key)
                    defer { try? fileManager.removeItem(at: scratch) }
                    let sourceCopy = try copyInput(
                        currentURL,
                        to: scratch.appendingPathComponent("source.mov")
                    )
                    let rendered = try await lutVideoProcessor.process(
                        sourceURL: sourceCopy,
                        item: lutItem,
                        intensity: job.lutIntensity,
                        metadataSnapshot: job.metadataSnapshot,
                        backgroundOnly: job.lutBackgroundOnly
                    )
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
                didProcess = true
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
                    try checkStageResources()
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
                        commonStartSeconds: hud.commonStartSeconds,
                        layout: hud.layout,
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
                didProcess = true
            }

            if didProcess {
                let finalKey = "\(target.key).final"
                let saved = try await saveGeneratedStage(
                    currentURL,
                    key: finalKey,
                    expectedURL: currentURL,
                    kind: .video,
                    job: job
                )
                job = saved.job
                currentURL = saved.url
            }
            resultTargets.append(VideoTarget(key: target.key, url: currentURL))
        }
        return (job, resultTargets)
    }

    private func resolveLUT(for job: DeferredCaptureJob) async throws -> CameraLUTItem? {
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
        return try await saveGeneratedStage(
            sourceURL,
            key: key,
            expectedURL: sourceURL,
            kind: kind,
            job: initialJob
        ).job
    }

    private func reusableOrSaveGenerated(
        _ sourceURL: URL,
        key: String,
        expectedURL: URL,
        job: DeferredCaptureJob
    ) async throws -> (job: DeferredCaptureJob, url: URL) {
        try await saveGeneratedStage(
            sourceURL,
            key: key,
            expectedURL: expectedURL,
            kind: .video,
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
            return try await saveGeneratedStage(
                candidate,
                key: key,
                expectedURL: expectedURL,
                kind: .video,
                job: job
            )
        }
        return nil
    }

    private func saveGeneratedStage(
        _ generatedURL: URL,
        key: String,
        expectedURL: URL,
        kind: MediaKind,
        job initialJob: DeferredCaptureJob
    ) async throws -> (job: DeferredCaptureJob, url: URL) {
        guard fileManager.fileExists(atPath: generatedURL.path) else {
            throw ProcessingError.missingInput(generatedURL)
        }
        var job = initialJob
        let stableURL = try copyGenerated(
            from: generatedURL,
            to: expectedURL
        )
        let updates = try await saveArtifacts([stableURL], kind: kind, job: job)
        job.photoIdentifiers.merge(updates) { _, new in new }
        job.completedOutputs[key] = stableURL
        job.lastError = nil
        try writeJournal(job)
        return (job, stableURL)
    }

    private func saveArtifacts(
        _ urls: [URL],
        kind: MediaKind,
        job: DeferredCaptureJob
    ) async throws -> [String: String] {
        var updates: [String: String] = [:]
        var pending: [(url: URL, date: Date, filename: String)] = []
        var seenPaths = Set<String>()
        for url in urls where seenPaths.insert(url.path).inserted {
            try Task.checkCancellation()
            guard fileManager.fileExists(atPath: url.path) else {
                throw ProcessingError.missingInput(url)
            }
            if let identifier = job.photoIdentifiers[url.path],
               photoAssetExists(identifier) {
                updates[url.path] = identifier
                continue
            }
            let filename = photoLibraryFilename(for: url)
            if let identifier = existingPhotoIdentifier(
                filename: filename,
                date: stableCreationDate(for: url, job: job)
            ) {
                updates[url.path] = identifier
                continue
            }
            pending.append((
                url: url,
                date: stableCreationDate(for: url, job: job),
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
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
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
                        placeholders[item.url.path] = identifier
                    }
                }
            }
        } catch {
            transactionError = error
        }

        for item in pending {
            if let placeholder = placeholders[item.url.path],
               photoAssetExists(placeholder) {
                updates[item.url.path] = placeholder
            } else if let duplicate = existingPhotoIdentifier(
                filename: item.filename,
                date: item.date
            ) {
                updates[item.url.path] = duplicate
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

    private func checkStageResources() throws {
        try Task.checkCancellation()
        let thermal = ProcessInfo.processInfo.thermalState
        guard !ProcessInfo.processInfo.isLowPowerModeEnabled,
              thermal != .serious,
              thermal != .critical else {
            throw ProcessingError.resourceConstrained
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

    private func writeJournal(_ job: DeferredCaptureJob) throws {
        try fileManager.createDirectory(at: job.directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let journal = journalURL(for: job)
        try encoder.encode(job).write(to: journal, options: .atomic)
        // lutCube is embedded in this journal; protecting the journal protects
        // the snapshot and lets the idle worker resume after first unlock.
        try applyFileProtection(to: journal.deletingLastPathComponent())
        try applyFileProtection(to: journal)
    }

    private func loadJob(at url: URL) throws -> DeferredCaptureJob {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(DeferredCaptureJob.self, from: Data(contentsOf: url))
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
        let legacy = try decoder.decode(
            PendingDualCapturePhotoSave.self,
            from: Data(contentsOf: url)
        )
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
