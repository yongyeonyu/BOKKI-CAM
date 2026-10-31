import CameraCore
import Foundation
import UIKit

struct CaptureProcessingOperation: Identifiable, Sendable {
    enum Kind: String, Sendable, Equatable {
        case encodePhoto, colorGrading, aperture, portraitLighting, photoComposition, livePhoto
        case pip, hud, audioMix, dualAspect, denoise, voiceIsolation, slowMotion, timeLapse
        var localizationKey: String { "camera.processing.operation." + rawValue }
    }
    let kind: Kind
    var value: String? = nil
    var id: String { kind.rawValue }
}

struct CaptureProcessingQueueItem: Identifiable, Sendable {
    let id: String
    let kind: String
    let capturedAt: Date
    let originalsSaved: Bool
    var stage: String
    let reason: String?
    let canRetry: Bool
    let completed: Bool
    var progressFraction: Double? = nil
    var processingDetail: String? = nil
    var isProcessing: Bool = false
    var canStart: Bool = false
    var canDelete: Bool = true
    var sourceCount: Int = 1
    var outputFormat: String? = nil
    var operations: [CaptureProcessingOperation] = []
    var storagePolicy: CaptureOutputStoragePolicy? = nil
    var savesToPhotos: Bool = true
    var publishesOriginalsToPhotos: Bool = true
    var processingStartedAt: Date? = nil
}

/// QUECTL1003: journals own payload/checkpoints; this actor only orders and dispatches pending work.
actor CaptureProcessingQueue {
    enum RunMode: Sendable, Equatable { case priorityRecovery, background, manual, automaticRetry }
    typealias Inventory = @Sendable () async -> [CaptureProcessingQueueItem]
    typealias Runner = @Sendable (CaptureProcessingQueueItem, RunMode) async throws -> Bool
    static let shared = CaptureProcessingQueue()

    private let inventory: Inventory
    private let runner: Runner
    private let customOrderURL: URL?
    private let usesSystemInventory: Bool
    private var inventoryPrepared = false
    private var inventoryPreparationSucceeded = true
    private var inventoryPreparationTask: Task<Bool, Never>?
    private var order = CaptureProcessingQueueOrder()
    private var loaded = false
    private var orderLoadError: Error?
    private var busy = false
    private var activeID: String?
    private var requestedIDs: [String] = []

    init(orderURL: URL? = nil, inventory: Inventory? = nil, runner: Runner? = nil) {
        customOrderURL = orderURL
        usesSystemInventory = inventory == nil
        self.inventory = inventory ?? {
            let videos = await DeferredCaptureProcessing.shared.queueSnapshot()
            let photos = await DeferredPhotoProcessing.shared.queueSnapshot()
            return videos + photos
        }
        self.runner = runner ?? { item, mode in
            if item.id.hasPrefix("video:"), let id = UUID(uuidString: String(item.id.dropFirst(6))) {
                return try await DeferredCaptureProcessing.shared.runQueueJob(id, mode: mode)
            }
            if item.id.hasPrefix("photo:") {
                return try await DeferredPhotoProcessing.shared.runQueueJob(String(item.id.dropFirst(6)), mode: mode)
            }
            return false
        }
    }

    func snapshot() async -> [CaptureProcessingQueueItem] {
        let isForeground = await MainActor.run { UIApplication.shared.applicationState == .active }
        let captureActive = CameraProcessingActivity.shared.isCaptureActive
        return await orderedInventory().map { item in
            var result = item
            if activeID == item.id || requestedIDs.contains(item.id) {
                result.canStart = false
                result.canDelete = false
                if !item.isProcessing { result.stage = activeID == item.id ? "Preparing" : "Waiting for Current Job" }
                if activeID == item.id { result.isProcessing = true }
            }
            // QPAUSE1031: running or resource-waiting work is held while the camera captures.
            if captureActive, result.isProcessing || result.stage == "Waiting" { result.stage = "Paused for Capture" }
            return result
        }.filter { item in
            !FinalOnlyQueueVisibilityPolicy.shouldDeferFromRetryInventory(
                publishesOriginalsToPhotos: item.publishesOriginalsToPhotos,
                isForeground: isForeground,
                isProcessing: item.isProcessing,
                hasFailure: item.reason != nil || item.canRetry,
                isWaiting: item.stage.localizedCaseInsensitiveContains("waiting"),
                processingStartedAt: item.processingStartedAt
            )
        }
    }

    func reorder(_ requestedOrder: [String]) async throws {
        // Keep hidden in-flight entries in the durable order calculation.
        let items = await orderedInventory()
        if let orderLoadError { throw orderLoadError }
        var updated = order
        // RVWAP1015A: inventory snapshots may lag runner admission. Keep the
        // actor-owned active/manual reservations fixed even before its stage updates.
        var lockedIDs = Set(items.filter { !$0.canDelete }.map(\.id))
        lockedIDs.formUnion(requestedIDs)
        if let activeID { lockedIDs.insert(activeID) }
        guard updated.setOrder(requestedOrder, chronologicalIDs: chronologicalIDs(items),
                               lockedIDs: lockedIDs) else { return }
        let url = try orderURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(updated).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
        order = updated
    }

    /// Selected jobs run next after the current job; repeated taps never create a second worker.
    func start(_ id: String) async throws {
        guard !requestedIDs.contains(id), activeID != id else { return }
        requestedIDs.append(id)
        defer { requestedIDs.removeAll { $0 == id } }
        _ = await prepareInventory(force: false)
        try await acquire(manualID: id)
        defer { release() }
        guard let item = await inventory().first(where: { $0.id == id && !$0.completed }) else { return }
        guard item.canStart else { throw actionError("camera.processing.unavailable") }
        activeID = id
        guard !CameraProcessingActivity.shared.isRecording else { throw actionError("camera.processing.waitForRecording") }
        let finished = try await runner(item, .manual)
        if !finished {
            let remaining = await inventory().first { $0.id == id }
            throw NSError(domain: "CaptureProcessingQueue", code: 1, userInfo: [NSLocalizedDescriptionKey:
                remaining?.reason ?? localized("camera.processing.deferred")])
        }
    }

    /// Refresh before each dispatch so edits made during an encode affect the very next pending job.
    func runPending(mode: RunMode) async -> Bool {
        // REC11T1004: skip bulk recovery only in the explicit device benchmark;
        // leave every existing journal and PhotoKit asset untouched.
        if usesSystemInventory && CameraPerformanceProbe.isolatesPendingWork { return false }
        #if targetEnvironment(simulator)
        // Simulator queue fixtures retain real journals until the test presses Start.
        let arguments = ProcessInfo.processInfo.arguments
        if usesSystemInventory, mode != .manual, LaunchArguments.contains(arguments, "-ShotGuideUITestManualProcessingQueue"),
           LaunchArguments.contains(arguments, "-ShotGuideUITestNoPreferencePersistence") { return true }
        #endif
        let prepared = await prepareInventory(force: true)
        var attempted = Set<String>()
        var succeeded = prepared
        while !Task.isCancelled {
            do { try await acquire() } catch { return false }
            let items = await orderedInventory()
            guard !Task.isCancelled, !CameraProcessingActivity.shared.isCaptureActive else { release(); return false }
            if mode == .automaticRetry, usesSystemInventory {
                let active = await MainActor.run { UIApplication.shared.applicationState == .active }
                guard active, !Task.isCancelled else { release(); return false }
            }
            // PHAPQ01010: a preserved, unrepairable failure must not be reported as a completed queue.
            if items.contains(where: { !$0.completed && ($0.stage == "Unsupported Version" || $0.canRetry || !$0.canStart) }) {
                succeeded = false
            }
            let item = items.first {
                !attempted.contains($0.id) && $0.canStart
                    && (mode == .automaticRetry ? $0.canRetry : !$0.canRetry)
            }
            guard let item else { release(); return succeeded }
            attempted.insert(item.id)
            activeID = item.id
            do {
                if !(try await runner(item, mode)) { succeeded = false }
            } catch { succeeded = false }
            release()
        }
        return false
    }

    func delete(_ id: String) async -> Bool {
        _ = await prepareInventory(force: false)
        guard activeID != id, !requestedIDs.contains(id) else { return false }
        if id.hasPrefix("video:"), let uuid = UUID(uuidString: String(id.dropFirst(6))) {
            return await DeferredCaptureProcessing.shared.deleteQueueJob(uuid)
        }
        if id.hasPrefix("photo:") { return await DeferredPhotoProcessing.shared.deleteQueueJob(String(id.dropFirst(6))) }
        return false
    }

    private func acquire(manualID: String? = nil) async throws {
        while busy || (manualID == nil ? !requestedIDs.isEmpty : requestedIDs.first != manualID) {
            try await Task.sleep(for: .milliseconds(50))
        }
        try Task.checkCancellation()
        busy = true
    }

    private func release() { activeID = nil; busy = false }

    private func orderedInventory() async -> [CaptureProcessingQueueItem] {
        _ = await prepareInventory(force: false)
        if !loaded {
            loaded = true
            do {
                let url = try orderURL()
                if FileManager.default.fileExists(atPath: url.path) {
                    order = try JSONDecoder().decode(CaptureProcessingQueueOrder.self, from: Data(contentsOf: url))
                }
            } catch {
                orderLoadError = error
                CameraDiagnostics.shared.record(error: error, event: "processing_queue_order_load_failed")
            }
        }
        let items = await inventory().filter { !$0.completed }
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return order.resolve(chronologicalIDs: chronologicalIDs(items)).compactMap { byID[$0] }
    }

    private func prepareInventory(force: Bool) async -> Bool {
        if let inventoryPreparationTask { return await inventoryPreparationTask.value }
        guard usesSystemInventory, force || !inventoryPrepared else { return inventoryPreparationSucceeded }
        let preparation = Task {
            await BackgroundCompositionCoordinator.waitForRestoration()
            let videos = await DeferredCaptureProcessing.shared.prepareQueueInventory()
            let photos = await DeferredPhotoProcessing.shared.prepareQueueInventory()
            return videos && photos
        }
        inventoryPreparationTask = preparation
        inventoryPreparationSucceeded = await preparation.value
        inventoryPreparationTask = nil
        inventoryPrepared = true
        return inventoryPreparationSucceeded
    }

    private func chronologicalIDs(_ items: [CaptureProcessingQueueItem]) -> [String] {
        items.sorted { $0.capturedAt == $1.capturedAt ? $0.id < $1.id : $0.capturedAt < $1.capturedAt }.map(\.id)
    }

    private func orderURL() throws -> URL {
        if let customOrderURL { return customOrderURL }
        return try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("ShotGuide/processing-queue-order.json")
    }

    private func localized(_ key: String) -> String { Bundle.main.localizedString(forKey: key, value: key, table: nil) }
    private func actionError(_ key: String) -> NSError {
        NSError(domain: "CaptureProcessingQueue", code: 1, userInfo: [NSLocalizedDescriptionKey: localized(key)])
    }
}
