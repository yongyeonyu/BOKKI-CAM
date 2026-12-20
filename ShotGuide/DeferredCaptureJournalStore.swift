import CameraContracts
import CameraMediaProcessing
import Foundation
import LUTKit

// RFC0051006: Keep the durable job schema and storage operations together.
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

struct DeferredCaptureLegacyState: Codable, Sendable {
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
    private let creatorTime: Double?
    var creatorCapturedAt: Date? {
        guard let date = metadataSnapshot?.capturedAt else { return nil }
        guard let creatorTime, abs(creatorTime - date.timeIntervalSince1970) < 1 else { return date }
        return Date(timeIntervalSince1970: creatorTime)
    }
    var airPodsAudioPlan: AirPodsMovieAudioPlan?
    let audioPlan: DualCaptureAudioRenderPlan?
    let lutCube: CubeLUT?
    let lutIntensity: Double
    /// LUTLIVE1101: the corrected (leveled) movie was graded live while recording, so the
    /// priority pass must not grade it again. The untouched original stays ungraded.
    let lutBakedLive: Bool
    /// OUTDEF1103: a Multi Camera PiP take grades its composite in one encode, so no graded camera files are made.
    /// Missing in older journals, which finish on the path they started.
    let compositesLUTInPiP: Bool
    /// APRALL2801: software depth-of-field f-number for Video/Multi recordings,
    /// applied as a masked background blur in the deferred post-processing stage
    /// (the same stage the LUT is baked). nil when the effect is off.
    let softwareApertureFNumber: Double?
    var storagePolicy: CaptureOutputStoragePolicy
    /// nil retains the legacy original-first Photos publication contract.
    /// New LUT captures may keep their source local and publish only the final.
    var publishOriginalToPhotos: Bool?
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
    /// REVTOP1027: run Apple voice isolation on the take's audio (enhanced built-in microphone).
    let voiceIsolation: Bool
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
    /// FINISH1105 (user): the originals save at Stop; the look, PiP and HUD wait for the user to say yes.
    var awaitsFinishApproval: Bool
    var mapCacheState: DeferredCaptureMapCacheState
    var mapCacheError: String?

    // Optional journal state keeps the public integration surface small while
    // allowing a migrated journal to save old derived artifacts once.
    var legacyState: DeferredCaptureLegacyState?
    var blockedReason: String?
    var lastError: String?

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
        lutBakedLive: Bool = false,
        compositesLUTInPiP: Bool = false,
        softwareApertureFNumber: Double? = nil,
        storagePolicy: CaptureOutputStoragePolicy = .processedOnly,
        publishOriginalToPhotos: Bool? = nil,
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
        voiceIsolation: Bool = false,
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
        awaitsFinishApproval: Bool = false,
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
        self.creatorTime = metadataSnapshot?.capturedAt.timeIntervalSince1970
        self.airPodsAudioPlan = airPodsAudioPlan
        self.audioPlan = audioPlan
        self.lutCube = lutCube
        self.lutIntensity = min(max(lutIntensity.isFinite ? lutIntensity : 0, 0), 1)
        self.lutBakedLive = lutBakedLive
        self.compositesLUTInPiP = compositesLUTInPiP
        self.softwareApertureFNumber = softwareApertureFNumber
        self.storagePolicy = storagePolicy
        self.publishOriginalToPhotos = publishOriginalToPhotos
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
        self.voiceIsolation = voiceIsolation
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
        self.awaitsFinishApproval = awaitsFinishApproval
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
    var publishesOriginalsToPhotos: Bool { publishOriginalToPhotos ?? true }
    var processingVideoURLs: [URL] { correctedVideoURLs ?? originalVideoURLs }
    var priorityRetimeRequired: Bool {
        DeferredCaptureStagePlan.priorityRetimeRequired(slowMotion: slowMotion, timeLapse: timeLapse)
    }
    var priorityDenoiseRequired: Bool { denoise }
    var idleCompositionRequired: Bool {
        DeferredCaptureStagePlan.idleCompositionRequired(
            hasPiP: pipConfiguration != nil,
            hasHUD: hud != nil,
            hasAudioPlan: audioPlan != nil,
            hasDualAspectPlan: dualAspectPlan != nil,
            hasIndependentDualAspect: independentDualAspectConfiguration != nil,
            independentPriorityOutputsAreComplete: independentDualAspectPriorityOutputsAreComplete
        )
    }

    var independentDualAspectPriorityOutputsAreComplete: Bool {
        DeferredCaptureStagePlan.independentPriorityOutputsAreComplete(
            vertical: completedOutputs["dual.independent.vertical.final"] != nil,
            horizontal: completedOutputs["dual.independent.horizontal.final"] != nil
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id, directory, originalVideoURLs, correctedVideoURLs
        case correctedVideoOffsetsFromCommonStart, correctedPiPCommonStartOffsetSeconds
        case correctionFailureReason
        case metadataSnapshot, creatorTime, audioPlan, airPodsAudioPlan, lutCube
        case lutIntensity, storagePolicy, publishOriginalToPhotos, regionalLUT, pipConfiguration, hud, denoise, voiceIsolation
        case compositesLUTInPiP
        case completesCompositionInForeground, backgroundCompositionEnabled, pipLayoutTimeline, realtimeCompositionURL, compositionVideoBitRate, realtimeCompositionHostStartSeconds, finalMixHostStartSeconds
        case softwareApertureFNumber, lutBakedLive
        case dualAspectPlan, lutBackgroundOnly, lutScope, independentDualAspectConfiguration
        case independentDualAspectSourcesAreNative
        case slowMotion, timeLapse, completedOutputs, photoIdentifiers, priorityCompleted
        case idleCompleted, awaitsFinishApproval, mapCacheState, mapCacheError, legacyState, blockedReason, lastError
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
        creatorTime = try values.decodeIfPresent(Double.self, forKey: .creatorTime)
        metadataSnapshot = try values.decodeIfPresent(
            CaptureMetadataSnapshot.self,
            forKey: .metadataSnapshot
        )
        airPodsAudioPlan = try values.decodeIfPresent(AirPodsMovieAudioPlan.self, forKey: .airPodsAudioPlan)
        audioPlan = try values.decodeIfPresent(
            DualCaptureAudioRenderPlan.self,
            forKey: .audioPlan
        )
        lutCube = try values.decodeIfPresent(CompactCubeLUT.self, forKey: .lutCube)?.cube   // SPEED11130: both layouts
        let decodedIntensity = try values.decodeIfPresent(Double.self, forKey: .lutIntensity) ?? 1
        lutIntensity = min(max(decodedIntensity.isFinite ? decodedIntensity : 0, 0), 1)
        lutBakedLive = try values.decodeIfPresent(Bool.self, forKey: .lutBakedLive) ?? false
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
        publishOriginalToPhotos = try values.decodeIfPresent(Bool.self, forKey: .publishOriginalToPhotos)
        regionalLUT = try values.decodeIfPresent(RegionLUTSnapshot.self, forKey: .regionalLUT)
        completesCompositionInForeground = try values.decodeIfPresent(Bool.self, forKey: .completesCompositionInForeground) ?? false
        backgroundCompositionEnabled = try values.decodeIfPresent(Bool.self, forKey: .backgroundCompositionEnabled) ?? true
        pipLayoutTimeline = (try values.decodeIfPresent([PiPVideoLayoutSample].self, forKey: .pipLayoutTimeline) ?? []).filter { $0.mediaSeconds.isFinite && $0.mediaSeconds >= 0 }.sorted { $0.mediaSeconds < $1.mediaSeconds }
        realtimeCompositionURL = try values.decodeIfPresent(URL.self, forKey: .realtimeCompositionURL)
        compositesLUTInPiP = try values.decodeIfPresent(Bool.self, forKey: .compositesLUTInPiP) ?? false
        compositionVideoBitRate = try values.decodeIfPresent(Int.self, forKey: .compositionVideoBitRate).flatMap { $0 > 0 ? $0 : nil }
        realtimeCompositionHostStartSeconds = try values.decodeIfPresent(Double.self, forKey: .realtimeCompositionHostStartSeconds)
        finalMixHostStartSeconds = try values.decodeIfPresent(Double.self, forKey: .finalMixHostStartSeconds)
        pipConfiguration = try values.decodeIfPresent(
            MultiCamPreviewConfiguration.self,
            forKey: .pipConfiguration
        )
        hud = try values.decodeIfPresent(DeferredCaptureHUD.self, forKey: .hud)
        denoise = try values.decodeIfPresent(Bool.self, forKey: .denoise) ?? false
        voiceIsolation = try values.decodeIfPresent(Bool.self, forKey: .voiceIsolation) ?? false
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
        awaitsFinishApproval = try values.decodeIfPresent(Bool.self, forKey: .awaitsFinishApproval) ?? false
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
        try values.encodeIfPresent(creatorTime, forKey: .creatorTime)
        try values.encodeIfPresent(audioPlan, forKey: .audioPlan)
        try values.encodeIfPresent(lutCube.map(CompactCubeLUT.init), forKey: .lutCube)   // SPEED11130
        try values.encode(lutIntensity, forKey: .lutIntensity)
        if lutBakedLive { try values.encode(lutBakedLive, forKey: .lutBakedLive) }
        try values.encodeIfPresent(softwareApertureFNumber, forKey: .softwareApertureFNumber)
        try values.encode(storagePolicy, forKey: .storagePolicy)
        try values.encodeIfPresent(publishOriginalToPhotos, forKey: .publishOriginalToPhotos)
        try values.encodeIfPresent(regionalLUT, forKey: .regionalLUT)
        try values.encode(completesCompositionInForeground, forKey: .completesCompositionInForeground)
        try values.encode(backgroundCompositionEnabled, forKey: .backgroundCompositionEnabled)
        try values.encode(pipLayoutTimeline, forKey: .pipLayoutTimeline)
        try values.encodeIfPresent(realtimeCompositionURL, forKey: .realtimeCompositionURL)
        try values.encode(compositesLUTInPiP, forKey: .compositesLUTInPiP)
        try values.encodeIfPresent(compositionVideoBitRate, forKey: .compositionVideoBitRate)
        try values.encodeIfPresent(realtimeCompositionHostStartSeconds, forKey: .realtimeCompositionHostStartSeconds)
        try values.encodeIfPresent(finalMixHostStartSeconds, forKey: .finalMixHostStartSeconds)
        try values.encodeIfPresent(pipConfiguration, forKey: .pipConfiguration)
        try values.encodeIfPresent(hud, forKey: .hud)
        try values.encode(denoise, forKey: .denoise)
        try values.encode(voiceIsolation, forKey: .voiceIsolation)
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
        if awaitsFinishApproval { try values.encode(awaitsFinishApproval, forKey: .awaitsFinishApproval) }
        try values.encode(mapCacheState, forKey: .mapCacheState)
        try values.encodeIfPresent(mapCacheError, forKey: .mapCacheError)
        try values.encodeIfPresent(legacyState, forKey: .legacyState)
        try values.encodeIfPresent(blockedReason, forKey: .blockedReason)
        try values.encodeIfPresent(lastError, forKey: .lastError)
    }
}

// RFC0051006: Synchronous journal IO runs inside the existing processing actor.
// The optional root is an isolated filesystem boundary; production keeps the default.
struct DeferredCaptureJournalStore {
    private typealias ProcessingError = DeferredCaptureProcessing.ProcessingError
    private let fileManager = FileManager.default
    private let rootDirectory: URL?

    init(rootDirectory: URL? = nil) {
        self.rootDirectory = rootDirectory
    }

    func appSupportShotGuideRoot() throws -> URL {
        if let rootDirectory { return rootDirectory }
        return try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("ShotGuide", isDirectory: true)
    }

    func journalURLs(named name: String) -> [URL] {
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

    func journalURL(for job: DeferredCaptureJob) -> URL {
        job.directory.appendingPathComponent("deferred-processing.json")
    }

    static func excludeHUDDataFromBackup(directory: URL, hud: DeferredCaptureHUD?,
                                         includingJournal: Bool = true) throws {
        guard hud != nil else { return }
        let journal = directory.appendingPathComponent("deferred-processing.json")
        let urls = includingJournal ? [directory, journal] : [directory]
        for var url in urls where FileManager.default.fileExists(atPath: url.path) {
            guard try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup != true else { continue }
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
        }
    }

    func writeJournal(_ job: DeferredCaptureJob) throws {
        try fileManager.createDirectory(at: job.directory, withIntermediateDirectories: true)
        // REVIEW1130 (HKDEL1002A): a new HUD take folder is excluded from backup before its first journal byte is
        // written. The journal file itself is excluded after the atomic write, which replaces the file.
        try Self.excludeHUDDataFromBackup(directory: job.directory, hud: job.hud, includingJournal: false)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        // SPEED11130: not pretty-printed (rewritten at every checkpoint).
        encoder.outputFormatting = [.sortedKeys]
        let journal = journalURL(for: job)
        try encoder.encode(job).write(to: journal, options: .atomic)
        try Self.excludeHUDDataFromBackup(directory: job.directory, hud: job.hud)
        // lutCube is embedded in this journal; protecting the journal protects
        // the snapshot and lets the idle worker resume after first unlock.
        try applyFileProtection(to: journal.deletingLastPathComponent())
        try applyFileProtection(to: journal)
    }

    func existingNewJournal(forLegacyURL url: URL) -> URL? {
        let candidate = url.deletingLastPathComponent()
            .appendingPathComponent("deferred-processing.json")
        return fileManager.fileExists(atPath: candidate.path) ? candidate : nil
    }

    func migrateLegacyJournal(at url: URL) throws -> DeferredCaptureJob {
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

    func retireLegacyJournal(at url: URL) throws {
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

    func applyFileProtection(to url: URL) throws {
        #if os(iOS)
        try fileManager.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
        #endif
    }

    /// JOBCACHE1101 (user: the phone ran hot): the queue re-reads a job at every stage and every
    /// progress check, and a journal carries its whole LUT cube (≈3.4 MB), so each read was a full
    /// decode plus a path rebase. A journal that has not changed on disk is answered from memory.
    private static let readCache = DeferredCaptureJournalReadCache()

    func readJob(at url: URL) throws -> (stored: DeferredCaptureJob, relocated: DeferredCaptureJob?) {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let stamp = (attributes?[.modificationDate] as? Date).map { ($0, attributes?[.size] as? Int ?? -1) }
        if let stamp, let cached = Self.readCache.value(for: url, modified: stamp.0, size: stamp.1) { return cached }
        let result = try readJobFromDisk(at: url)
        if let stamp { Self.readCache.store(result, for: url, modified: stamp.0, size: stamp.1) }
        return result
    }

    private func readJobFromDisk(at url: URL) throws -> (stored: DeferredCaptureJob, relocated: DeferredCaptureJob?) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let data = try Data(contentsOf: url)
        let stored = try decoder.decode(DeferredCaptureJob.self, from: data)
        try Self.excludeHUDDataFromBackup(directory: url.deletingLastPathComponent(), hud: stored.hud)
        // iOS may relocate the data container during an app update. The
        // journal's location anchors the same take; keep its schema and IDs.
        let restored = try Self.rebasedJournalData(data, storedDirectory: stored.directory,
                                                   actualDirectory: url.deletingLastPathComponent())
        guard restored != data else { return (stored, nil) }
        let relocated = try decoder.decode(DeferredCaptureJob.self, from: restored)
        return (stored, relocated)
    }

    private func safeComponent(_ value: String) -> String {
        DeferredCaptureJournalPathPolicy.stageComponent(value)
    }

    private static func rebasedJournalData(_ data: Data, storedDirectory: URL,
                                          actualDirectory: URL) throws -> Data {
        try DeferredCaptureJournalPathPolicy.rebasedJournalData(data, storedDirectory: storedDirectory,
            actualDirectory: actualDirectory)
    }
}

/// JOBCACHE1101: decoded journals keyed by path, valid while the file's modification date and size
/// are unchanged (every write replaces the file atomically, so both move).
final class DeferredCaptureJournalReadCache: @unchecked Sendable {
    private struct Entry {
        let modified: Date
        let size: Int
        let value: (stored: DeferredCaptureJob, relocated: DeferredCaptureJob?)
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    func value(for url: URL, modified: Date, size: Int) -> (stored: DeferredCaptureJob, relocated: DeferredCaptureJob?)? {
        lock.withLock {
            guard let entry = entries[url.path], entry.modified == modified, entry.size == size else { return nil }
            return entry.value
        }
    }

    func store(_ value: (stored: DeferredCaptureJob, relocated: DeferredCaptureJob?), for url: URL, modified: Date, size: Int) {
        lock.withLock {
            // A journal holds its whole cube (up to about 6 MB decoded); only the jobs in play are worth keeping.
            if entries[url.path] == nil, entries.count >= 4 { entries.removeAll() }
            entries[url.path] = Entry(modified: modified, size: size, value: value)
        }
    }
}
