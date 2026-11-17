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

actor DeferredCaptureProcessing {
    static let shared = DeferredCaptureProcessing()

    enum MediaKind: Sendable {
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

    struct VideoTarget: Sendable {
        let key: String
        let url: URL
    }

    struct PriorityRunResult: Sendable {
        let job: DeferredCaptureJob
        let targets: [VideoTarget]
        let savedURLs: [URL]
    }

    let fileManager = FileManager.default
    let journalStore = DeferredCaptureJournalStore()
    let dualAspectProcessor = DualAspectVideoProcessor(usesSoftwareRenderer: true)
    let foregroundDualAspectProcessor = DualAspectVideoProcessor(usesSoftwareRenderer: false)
    let pipProcessor = DualCapturePiPVideoProcessor(usesSoftwareRenderer: true)
    let foregroundPiPProcessor = DualCapturePiPVideoProcessor(usesSoftwareRenderer: false)
    let denoisedProcessor = CameraDenoisedVideoProcessor(usesSoftwareRenderer: false)
    let backgroundDenoisedProcessor = CameraDenoisedVideoProcessor(usesSoftwareRenderer: true)
    // The priority LUT pass is user-visible and benefits from the GPU. The
    // idle composition processors remain software-rendered to avoid competing
    // with the capture session while the device is busy.
    let lutVideoProcessor = CameraLUTVideoProcessor(usesSoftwareRenderer: false)
    let backgroundLUTVideoProcessor = CameraLUTVideoProcessor(usesSoftwareRenderer: true)
    let hudVideoProcessor = RideHUDVideoProcessor(usesSoftwareRenderer: true)
    let foregroundHUDVideoProcessor = RideHUDVideoProcessor(usesSoftwareRenderer: false)
    let audioProcessor = AudioCompanionMovieProcessor()
    // RESOPT1002: A recovery pass can finish between enqueue and the foreground request.
    // Retain only small completion readbacks so that request does not render/save twice.
    struct CompletedReadback: Sendable {
        let urls: [URL]
        let photoIdentifiers: [String]
        let originalIdentifiers: [String]
    }
    var completedReadbacks = CaptureCompletionCache<UUID, CompletedReadback>(capacity: 32)
    var isBusy = false
    /// Tests only: answers "does Photos still have this identifier" without a library.
    var assetExistsOverride: (@Sendable (String) -> Bool)?
    func setAssetExistsOverride(_ probe: (@Sendable (String) -> Bool)?) { assetExistsOverride = probe }
    var originalSaveTasks: [UUID: Task<[String], Error>] = [:]
    var priorityQueueJobs: Set<UUID> = []
    var activeQueueJob: UUID?
    var activeQueueStartedAt: Date?
    var autoRetryAttempts = CaptureProcessingRetryState<UUID>()
    var activeQueueStage = "Waiting"
    var compositionProgress: [UUID: Double] = [:]
    var compositionProgressCallbacks: [UUID: @Sendable (Double) -> Void] = [:]
    var compositionGPUJobs = Set<UUID>()
    var journalURLsByJobID: [UUID: URL] = [:]
    struct QueueJournalEntry {
        let modified: Date?
        let size: Int?
        let job: DeferredCaptureJob
    }
    var queueJournalCache: [URL: QueueJournalEntry] = [:]
    /// SAVEHW1101: composition jobs that started rendering on the GPU because the app was on screen.
    /// iOS takes the GPU away when the app leaves, so such a job restarts on the CPU renderer.
    var foregroundGPUCompositionJobs = Set<UUID>()
    var interruptedForegroundGPUJobs = Set<UUID>()
    var compositionJobs = Set<UUID>()
    var scheduledCompositionJobs = Set<UUID>()
    var priorityWaiterCount = 0
    var mapPreparationTasks: [UUID: Task<Void, Never>] = [:]
    var lifecycleObservers: [NSObjectProtocol] = []

    private init() {
        Task { [weak self] in
            await self?.installLifecycleObservers()
        }
    }

    deinit {
        lifecycleObservers.forEach(NotificationCenter.default.removeObserver)
    }

    var removedAbandonedScratch = false
    /// AUDIT1113 A2: the once-per-launch adoption of takes left without a journal.
    var orphanAdoption: Task<Set<String>, Never>?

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

    /// Documents is visible in the Files app (UIFileSharingEnabled / LSSupportsOpeningDocumentsInPlace).
    static let airPodsWAVStampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()

    struct LUTExportWork: Sendable {
        let index: Int
        let target: VideoTarget
        let expectedURL: URL
        let scratch: URL
        let input: URL
    }

    /// FILENAME1031: what a saved file is, for its readable Photos name.
    enum LibraryNaming {
        case original
        case processed(index: Int)
        /// OUTDEF1102: one camera's graded file in a take that also makes a composite.
        case gradedSide(index: Int)
    }

    static let libraryStampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        return formatter
    }()

    /// QRETRY2801: a failed job is retried automatically up to this many times
    /// before it is shown as Failed. Counts are per app process.
    nonisolated static var maximumAutoRetryAttempts: Int { CaptureProcessingRetryState<UUID>.maximumAttempts }

}
