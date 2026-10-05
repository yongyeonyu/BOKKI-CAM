import SwiftUI
import BackgroundTasks
import AVFoundation

@main
struct ShotGuideApp: App {
    private let lockedCaptureImporter = LockedCaptureImporter()
    @Environment(\.scenePhase) private var scenePhase
    @State private var presentsCamera = false

    init() {
        if CameraPerformanceProbe.enabled { CameraPerformanceProbe.shared.markAppStart() }
        CaptureIdleScheduler.register()
        BackgroundCompositionCoordinator.register()
        // BUBHAP2801: the capture audio session holds the mic in Video/Multi, which
        // silences haptics (level centre feedback) unless explicitly allowed.
        try? AVAudioSession.sharedInstance().setAllowHapticsAndSystemSoundsDuringRecording(true)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if presentsCamera {
                    GuideEditorView()
                        .task { await lockedCaptureImporter.start() }
                } else {
                    Color.clear
                }
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .active {
                    CaptureIdleScheduler.cancelCurrentWork()
                    CaptureIdleScheduler.resumePriorityWhenActive()
                    BackgroundCompositionCoordinator.resumeForegroundOnlyWork()
                    presentsCamera = true
                } else if phase == .background {
                    // REVCOD2901: drain queued diagnostics before a possible suspension/kill.
                    CameraDiagnostics.shared.flush()
                    BackgroundCompositionCoordinator.cancelPendingPreflights()
                    BackgroundCompositionCoordinator.cancelForegroundOnlyWork()
                    CaptureIdleScheduler.cancelPriorityRecovery()
                    CaptureIdleScheduler.schedule()
                } else if phase == .inactive {
                    CaptureIdleScheduler.cancelPriorityRecovery()
                }
            }
            // Hide the system status bar (the clock shown left of the Dynamic
            // Island) so the camera surface is full-bleed and the moved
            // resolution readout owns that top-left area.
            .statusBarHidden(true)
            .persistentSystemOverlays(.hidden)
        }
    }
}

@MainActor
enum CaptureIdleScheduler {
    static let identifier = "com.taption.shotguide.media-processing"
    private static var processingTask: Task<Void, Never>?
    private static var priorityRecoveryTask: Task<Void, Never>?

    // REC11T1004: keep pre-existing user jobs intact and out of the explicitly
    // enabled recording benchmark. Newly recorded PiP jobs still use their
    // normal continued-processing coordinator.
    private static var isControlledRecordingTest: Bool {
        CameraPerformanceProbe.isolatesPendingWork
    }

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            guard let task = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            MainActor.assumeIsolated {
                guard processingTask == nil,
                      UIApplication.shared.applicationState == .background else {
                    task.setTaskCompleted(success: false)
                    schedule()
                    return
                }
                task.expirationHandler = {
                    Task { @MainActor in cancelCurrentWork() }
                }
                processingTask = Task(priority: .utility) {
                    let complete = await CaptureProcessingQueue.shared.runPending(mode: .background)
                    task.setTaskCompleted(success: complete && !Task.isCancelled)
                    processingTask = nil
                    schedule()
                }
            }
        }
    }

    static func cancelCurrentWork() {
        processingTask?.cancel()
    }

    static func resumePriorityWhenActive() {
        guard !isControlledRecordingTest else { return }
        priorityRecoveryTask?.cancel()
        let interruptedWork = processingTask
        priorityRecoveryTask = Task {
            await interruptedWork?.value
            guard !Task.isCancelled, UIApplication.shared.applicationState == .active else { return }
            _ = await CaptureProcessingQueue.shared.runPending(mode: .priorityRecovery)
            startAutoRetry()
            schedule()
        }
    }

    /// QRETRY2801: retry failed queue jobs (up to 3 times each) in the foreground.
    private static var autoRetryTask: Task<Void, Never>?

    static func startAutoRetry() {
        guard !isControlledRecordingTest else { return }
        guard autoRetryTask == nil else { return }
        autoRetryTask = Task(priority: .utility) {
            for _ in 0..<DeferredCaptureProcessing.maximumAutoRetryAttempts {
                guard !Task.isCancelled else { break }
                _ = await CaptureProcessingQueue.shared.runPending(mode: .automaticRetry)
            }
            autoRetryTask = nil
        }
    }

    static func cancelPriorityRecovery() {
        priorityRecoveryTask?.cancel()
    }

    static func schedule() {
        guard !isControlledRecordingTest else { return }
        Task { @MainActor in
            if UIApplication.shared.applicationState == .active { startAutoRetry() }
        }
        Task {
            let videosPending = await DeferredCaptureProcessing.shared.hasPendingJobs()
            let photosPending = await DeferredPhotoProcessing.shared.hasPendingJobs()
            guard videosPending || photosPending else { return }
            let request = BGProcessingTaskRequest(identifier: identifier)
            request.requiresExternalPower = false
            request.requiresNetworkConnectivity = false
            do {
                try BGTaskScheduler.shared.submit(request)
            } catch {
                CameraDiagnostics.shared.record(error: error, event: "capture_idle_schedule_failed")
            }
        }
    }
}
