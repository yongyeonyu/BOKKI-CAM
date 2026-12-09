import BackgroundTasks
import Foundation
import UIKit

/// PIPBG1003A: owns the OS lifetime for user-requested video composition.
@MainActor
enum BackgroundCompositionCoordinator {
    private static let taskPrefix = "com.taption.shotguide.continued-composition."
    private static let gpuJobIDsDefaultsKey = "BackgroundCompositionCoordinator.pendingGPUJobIDs"
    private static let pendingJobIDsDefaultsKey = "BackgroundCompositionCoordinator.pendingJobIDs"

    private static var workByJobID: [UUID: Task<Void, Never>] = [:]
    private static var pendingJobIDs: Set<UUID> = []
    private static var preflightTasks: [UUID: Task<Void, Never>] = [:]
    private static var workAllowsGPUByJobID: [UUID: Bool] = [:]
    private static var foregroundOnlyJobIDs: Set<UUID> = []
    private static var registeredJobIDs: Set<UUID> = []
    private static var restorationTask: Task<Void, Never>?

    static func register() {
        // REC11T1004: preserve persisted registrations for the next ordinary
        // launch; the benchmark registers only its newly recorded jobs.
        guard !CameraPerformanceProbe.isolatesPendingWork else { return }
        // Continued-processing handlers may be registered for their exact IDs
        // when the app launches; persist IDs before submitting requests so a
        // relaunch can restore these registrations before the OS delivers them.
        let restored = persistedPendingJobIDs()
        var registered = Set<UUID>()
        for jobID in restored.sorted(by: { $0.uuidString < $1.uuidString }) {
            if registerHandler(for: jobID) { registered.insert(jobID) }
        }
        guard !restored.isEmpty else { return }
        restorationTask = Task {
            let requestIDs: Set<String> = await withCheckedContinuation { continuation in
                BGTaskScheduler.shared.getPendingTaskRequests { requests in
                    continuation.resume(returning: Set(requests.map(\.identifier)))
                }
            }
            for jobID in restored {
                if workByJobID[jobID] != nil { continue }
                if registered.contains(jobID), requestIDs.contains(taskIdentifier(for: jobID)) {
                    pendingJobIDs.insert(jobID)
                    await DeferredCaptureProcessing.shared.restoreScheduledComposition(jobID: jobID)
                } else {
                    // A force-quit/OS cancellation may remove a request; retain the journal for recovery.
                    if !registered.contains(jobID) {
                        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskIdentifier(for: jobID))
                    }
                    pendingJobIDs.remove(jobID)
                    clearPersistedPendingJobID(jobID)
                    clearGPUSelection(for: jobID)
                    await DeferredCaptureProcessing.shared.releaseScheduledComposition(jobID: jobID)
                }
            }
        }
    }

    static func waitForRestoration() async { await restorationTask?.value }

    private static func registerHandler(for jobID: UUID) -> Bool {
        guard registeredJobIDs.insert(jobID).inserted else { return true }
        let didRegister = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: taskIdentifier(for: jobID),
            using: .main
        ) { task in
            #if !targetEnvironment(macCatalyst)
            guard let task = task as? BGContinuedProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            MainActor.assumeIsolated {
                handle(task)
            }
            #else
            task.setTaskCompleted(success: false)
            #endif
        }
        guard didRegister else {
            registeredJobIDs.remove(jobID)
            CameraDiagnostics.shared.record(
                error: NSError(domain: "BackgroundCompositionCoordinator", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "Failed to register continued-processing handler for \(jobID.uuidString)"
                ]),
                event: "composition_continued_task_registration_failed",
                fields: ["job_id": jobID.uuidString, "task_id": taskIdentifier(for: jobID)]
            )
            return false
        }
        return didRegister
    }

    /// Called directly from the foreground stop/retry action after the durable job is committed.
    static func start(jobID: UUID, enabled: Bool) {
        guard workByJobID[jobID] == nil else { return }

        guard enabled else {
            pendingJobIDs.remove(jobID)
            clearPersistedPendingJobID(jobID)
            clearGPUSelection(for: jobID)
            preflightTasks[jobID]?.cancel()
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskIdentifier(for: jobID))
            runInForeground(jobID: jobID, allowIdleRecovery: false)
            return
        }

        #if targetEnvironment(macCatalyst)
        // FIRSTGAP1209: Mac Catalyst has no continued processing task, and registering a task handler after launch
        // can raise there; the window stays open, so the job runs here without registering.
        pendingJobIDs.remove(jobID)
        clearPersistedPendingJobID(jobID)
        clearGPUSelection(for: jobID)
        runInForeground(jobID: jobID, allowIdleRecovery: true)
        return
        #else
        guard UIApplication.shared.applicationState == .active else {
            releaseAndSchedule(jobID: jobID, reason: "app_not_foreground")
            return
        }

        guard pendingJobIDs.insert(jobID).inserted else { return }
        // This list is the restart-time registration registry. It is written
        // before calling BGTaskScheduler.register/submit, and cleared if the
        // request is abandoned or its worker completes.
        persistPendingJobID(jobID)
        guard registerHandler(for: jobID) else {
            pendingJobIDs.remove(jobID)
            clearPersistedPendingJobID(jobID)
            clearGPUSelection(for: jobID)
            CameraDiagnostics.shared.record("composition_continued_task_deferred", fields: [
                "job_id": jobID.uuidString, "reason": "registration_unavailable"
            ])
            runInForeground(jobID: jobID, allowIdleRecovery: true)
            return
        }

        CameraDiagnostics.shared.record("composition_continued_preflight_started", fields: [
            "job_id": jobID.uuidString
        ])
        preflightTasks[jobID] = Task { await prepareAndSubmit(jobID: jobID) }
        #endif
    }

    private static func prepareAndSubmit(jobID: UUID) async {
        defer { preflightTasks[jobID] = nil }
        let ready = await DeferredCaptureProcessing.shared.prepareCompositionForBackground(jobID: jobID)
        guard pendingJobIDs.contains(jobID) else { return }
        guard !Task.isCancelled else {
            await deferRequest(jobID: jobID, reason: "preflight_cancelled")
            return
        }
        guard ready else {
            CameraDiagnostics.shared.record("composition_continued_preflight_failed", fields: [
                "job_id": jobID.uuidString
            ])
            await deferRequest(jobID: jobID, reason: "preflight_not_ready")
            return
        }
        CameraDiagnostics.shared.record("composition_continued_preflight_ready", fields: [
            "job_id": jobID.uuidString
        ])

        guard UIApplication.shared.applicationState == .active else {
            await deferRequest(jobID: jobID, reason: "app_backgrounded_before_submit")
            return
        }

        #if targetEnvironment(macCatalyst)
        // MACCAT1206: Mac Catalyst has no continued processing task; the window stays open, so the job runs here.
        pendingJobIDs.remove(jobID)
        clearPersistedPendingJobID(jobID)
        clearGPUSelection(for: jobID)
        runInForeground(jobID: jobID, allowIdleRecovery: true)
        #else
        if BGTaskScheduler.supportedResources.contains(.gpu) {
            // BGContinuedProcessingTask may be delivered after process relaunch.
            // Store the resource choice before submitting so the handler can
            // restore it even when no in-memory coordinator state survives.
            persistGPUSelection(for: jobID)
            let gpuRequest = makeRequest(jobID: jobID, allowsGPU: true)
            CameraDiagnostics.shared.record("composition_continued_resources_requested", fields: [
                "job_id": jobID.uuidString, "resource": "gpu"
            ])
            do {
                try BGTaskScheduler.shared.submit(gpuRequest)
                CameraDiagnostics.shared.record("composition_continued_task_accepted", fields: [
                    "job_id": jobID.uuidString, "task_id": gpuRequest.identifier, "resource": "gpu"
                ])
                return
            } catch {
                clearGPUSelection(for: jobID)
                CameraDiagnostics.shared.record(error: error, event: "composition_continued_task_submit_failed", fields: [
                    "job_id": jobID.uuidString, "task_id": gpuRequest.identifier,
                    "resource": "gpu", "fallback": "cpu"
                ])
            }
        }

        // CPU requests must not inherit a stale GPU choice from a previous
        // submission that was cancelled or interrupted.
        clearGPUSelection(for: jobID)
        let cpuRequest = makeRequest(jobID: jobID, allowsGPU: false)
        CameraDiagnostics.shared.record("composition_continued_resources_requested", fields: [
            "job_id": jobID.uuidString, "resource": "cpu"
        ])
        do {
            try BGTaskScheduler.shared.submit(cpuRequest)
            CameraDiagnostics.shared.record("composition_continued_task_accepted", fields: [
                "job_id": jobID.uuidString, "task_id": cpuRequest.identifier, "resource": "cpu"
            ])
        } catch {
            pendingJobIDs.remove(jobID)
            clearPersistedPendingJobID(jobID)
            clearGPUSelection(for: jobID)
            CameraDiagnostics.shared.record(error: error, event: "composition_continued_task_submit_failed", fields: [
                "job_id": jobID.uuidString, "task_id": cpuRequest.identifier, "resource": "cpu"
            ])
            if UIApplication.shared.applicationState == .active {
                runInForeground(jobID: jobID, allowIdleRecovery: true)
            } else {
                await deferRequest(jobID: jobID, reason: "submit_failed_after_backgrounding")
            }
        }
        #endif
    }

    // QUECTL1003: keep the manual queue reservation until the existing continued worker finishes.
    static func startAndWait(jobID: UUID, enabled: Bool) async -> Bool {
        start(jobID: jobID, enabled: enabled)
        while !Task.isCancelled {
            let item = await DeferredCaptureProcessing.shared.queueSnapshot().first { $0.id == "video:" + jobID.uuidString }
            if item == nil { return await DeferredCaptureProcessing.shared.queueJobIsComplete(jobID) }
            if workByJobID[jobID] == nil && !pendingJobIDs.contains(jobID) && preflightTasks[jobID] == nil { return false }
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return false }
        }
        return false
    }

    #if !targetEnvironment(macCatalyst)
    private static func makeRequest(jobID: UUID, allowsGPU: Bool) -> BGContinuedProcessingTaskRequest {
        let request = BGContinuedProcessingTaskRequest(
            identifier: taskIdentifier(for: jobID),
            title: String(localized: "Finishing video"),
            subtitle: String(localized: "Applying effects and saving to Photos")  // REALTIME1116: every take, not only PiP
        )
        request.strategy = .queue
        request.requiredResources = allowsGPU ? .gpu : []
        return request
    }
    #endif

    private static func taskIdentifier(for jobID: UUID) -> String {
        taskPrefix + jobID.uuidString
    }

    private static func persistedPendingJobIDs() -> Set<UUID> {
        Set((UserDefaults.standard.stringArray(forKey: pendingJobIDsDefaultsKey) ?? []).compactMap { UUID(uuidString: $0) })
    }

    private static func persistPendingJobID(_ jobID: UUID) {
        var jobIDs = persistedPendingJobIDs()
        jobIDs.insert(jobID)
        UserDefaults.standard.set(jobIDs.map(\.uuidString).sorted(), forKey: pendingJobIDsDefaultsKey)
    }

    private static func clearPersistedPendingJobID(_ jobID: UUID) {
        var jobIDs = persistedPendingJobIDs()
        jobIDs.remove(jobID)
        UserDefaults.standard.set(jobIDs.map(\.uuidString).sorted(), forKey: pendingJobIDsDefaultsKey)
    }

    private static func persistGPUSelection(for jobID: UUID) {
        var jobIDs = Set(UserDefaults.standard.stringArray(forKey: gpuJobIDsDefaultsKey) ?? [])
        jobIDs.insert(jobID.uuidString)
        UserDefaults.standard.set(jobIDs.sorted(), forKey: gpuJobIDsDefaultsKey)
    }

    private static func clearGPUSelection(for jobID: UUID) {
        var jobIDs = Set(UserDefaults.standard.stringArray(forKey: gpuJobIDsDefaultsKey) ?? [])
        jobIDs.remove(jobID.uuidString)
        UserDefaults.standard.set(jobIDs.sorted(), forKey: gpuJobIDsDefaultsKey)
    }

    private static func consumeGPUSelection(for jobID: UUID) -> Bool {
        let jobIDs = Set(UserDefaults.standard.stringArray(forKey: gpuJobIDsDefaultsKey) ?? [])
        clearGPUSelection(for: jobID)
        return jobIDs.contains(jobID.uuidString)
    }

    private static func deferRequest(jobID: UUID, reason: String) async {
        pendingJobIDs.remove(jobID)
        clearPersistedPendingJobID(jobID)
        clearGPUSelection(for: jobID)
        CameraDiagnostics.shared.record("composition_continued_task_deferred", fields: [
            "job_id": jobID.uuidString, "reason": reason
        ])
        await DeferredCaptureProcessing.shared.releaseScheduledComposition(jobID: jobID)
        CaptureIdleScheduler.schedule()
    }

    private static func releaseAndSchedule(jobID: UUID, reason: String) {
        pendingJobIDs.remove(jobID)
        clearPersistedPendingJobID(jobID)
        clearGPUSelection(for: jobID)
        CameraDiagnostics.shared.record("composition_continued_task_deferred", fields: [
            "job_id": jobID.uuidString, "reason": reason
        ])
        Task {
            await DeferredCaptureProcessing.shared.releaseScheduledComposition(jobID: jobID)
            CaptureIdleScheduler.schedule()
        }
    }

    static func cancelForegroundOnlyWork() {
        for jobID in foregroundOnlyJobIDs {
            workByJobID[jobID]?.cancel()
        }
    }

    static func cancelPendingPreflights() {
        for task in preflightTasks.values {
            task.cancel()
        }
    }

    static func resumeForegroundOnlyWork() {
        guard UIApplication.shared.applicationState == .active else { return }
        for jobID in foregroundOnlyJobIDs {
            let previousWorker = workByJobID[jobID]
            Task {
                await previousWorker?.value
                guard UIApplication.shared.applicationState == .active,
                      foregroundOnlyJobIDs.contains(jobID),
                      workByJobID[jobID] == nil else { return }
                runInForeground(jobID: jobID, allowIdleRecovery: false)
            }
        }
    }

    #if !targetEnvironment(macCatalyst)
    private static func handle(_ task: BGContinuedProcessingTask) {
        guard let jobID = jobID(for: task.identifier) else {
            task.setTaskCompleted(success: false)
            return
        }
        pendingJobIDs.remove(jobID)
        let allowsGPU = consumeGPUSelection(for: jobID)
        guard workByJobID[jobID] == nil else {
            clearPersistedPendingJobID(jobID)
            clearGPUSelection(for: jobID)
            task.setTaskCompleted(success: false)
            return
        }

        let progress = task.progress
        progress.totalUnitCount = 1_000
        progress.completedUnitCount = 0
        CameraDiagnostics.shared.record("composition_continued_task_started", fields: [
            "job_id": jobID.uuidString, "task_id": task.identifier,
            "resource": allowsGPU ? "gpu" : "cpu"
        ])

        // LITE1103: the user asked for this file; background priority took 16 minutes on 76 s of audio.
        let worker = Task(priority: .userInitiated) {
            let succeeded = await DeferredCaptureProcessing.shared.processComposition(
                jobID: jobID,
                allowsGPU: allowsGPU,
                progress: { fraction in
                    guard fraction.isFinite else { return }
                    let bounded = min(1, max(0, fraction))
                    progress.completedUnitCount = Int64(bounded * Double(progress.totalUnitCount))
                }
            )
            if succeeded {
                progress.completedUnitCount = progress.totalUnitCount
            }
            task.setTaskCompleted(success: succeeded && !Task.isCancelled)
            CameraDiagnostics.shared.record(
                succeeded && !Task.isCancelled
                    ? "composition_continued_task_completed"
                    : "composition_continued_task_failed",
                fields: [
                    "job_id": jobID.uuidString,
                    "task_id": task.identifier,
                    "resource": allowsGPU ? "gpu" : "cpu",
                    "cancelled": String(Task.isCancelled)
                ]
            )
            workByJobID[jobID] = nil
            workAllowsGPUByJobID[jobID] = nil
            clearPersistedPendingJobID(jobID)
            clearGPUSelection(for: jobID)
            if succeeded { foregroundOnlyJobIDs.remove(jobID) }
            if !succeeded {
                CaptureIdleScheduler.schedule()
            }
        }
        workByJobID[jobID] = worker
        workAllowsGPUByJobID[jobID] = allowsGPU
        // The worker's durable journal remains authoritative if the OS expires this task.
        task.expirationHandler = { worker.cancel() }
    }
    #endif

    private static func jobID(for taskIdentifier: String) -> UUID? {
        guard taskIdentifier.hasPrefix(taskPrefix) else { return nil }
        return UUID(uuidString: String(taskIdentifier.dropFirst(taskPrefix.count)))
    }

    private static func runInForeground(jobID: UUID, allowIdleRecovery: Bool) {
        guard workByJobID[jobID] == nil else { return }
        if !allowIdleRecovery { foregroundOnlyJobIDs.insert(jobID) }
        let worker = Task(priority: .userInitiated) {
            let succeeded = await DeferredCaptureProcessing.shared.processComposition(
                jobID: jobID,
                allowsGPU: false,
                progress: { _ in }
            )
            workByJobID[jobID] = nil
            if succeeded { foregroundOnlyJobIDs.remove(jobID) }
            if allowIdleRecovery && !succeeded {
                CaptureIdleScheduler.schedule()
            }
        }
        workByJobID[jobID] = worker
    }
}
