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
                    presentsCamera = true
                } else if phase == .background {
                    // REVCOD2901: drain queued diagnostics before a possible suspension/kill.
                    CameraDiagnostics.shared.flush()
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
                    await DeferredCaptureProcessing.shared.savePendingOriginals()
                    _ = await DeferredPhotoProcessing.shared.savePendingOriginals()
                    let videosComplete = await DeferredCaptureProcessing.shared.processPending()
                    let photosComplete = !Task.isCancelled
                        ? await DeferredPhotoProcessing.shared.processPending()
                        : false
                    task.setTaskCompleted(success: videosComplete && photosComplete && !Task.isCancelled)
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
        priorityRecoveryTask?.cancel()
        let interruptedWork = processingTask
        priorityRecoveryTask = Task {
            await interruptedWork?.value
            guard !Task.isCancelled, UIApplication.shared.applicationState == .active else { return }
            await DeferredCaptureProcessing.shared.savePendingOriginals()
            _ = await DeferredPhotoProcessing.shared.savePendingOriginals()
            await DeferredCaptureProcessing.shared.processPendingPriority()
            guard !Task.isCancelled, UIApplication.shared.applicationState == .active else { return }
            await DeferredPhotoProcessing.shared.processPendingPriority()
            startAutoRetry()
            schedule()
        }
    }

    /// QRETRY2801: retry failed queue jobs (up to 3 times each) in the foreground.
    private static var autoRetryTask: Task<Void, Never>?

    static func startAutoRetry() {
        guard autoRetryTask == nil else { return }
        autoRetryTask = Task(priority: .utility) {
            await DeferredCaptureProcessing.shared.autoRetryFailedJobs()
            await DeferredPhotoProcessing.shared.autoRetryFailedJobs()
            autoRetryTask = nil
        }
    }

    static func cancelPriorityRecovery() {
        priorityRecoveryTask?.cancel()
    }

    static func schedule() {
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
