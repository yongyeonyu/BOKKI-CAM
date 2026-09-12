import SwiftUI
import BackgroundTasks

@main
struct ShotGuideApp: App {
    private let lockedCaptureImporter = LockedCaptureImporter()
    @Environment(\.scenePhase) private var scenePhase
    @State private var presentsCamera = false

    init() {
        CaptureIdleScheduler.register()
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
                    CaptureIdleScheduler.savePendingOriginalsWhenActive()
                    presentsCamera = true
                } else if phase == .background {
                    CaptureIdleScheduler.schedule()
                }
            }
        }
    }
}

@MainActor
enum CaptureIdleScheduler {
    static let identifier = "com.taption.shotguide.media-processing"
    private static var processingTask: Task<Void, Never>?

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

    static func savePendingOriginalsWhenActive() {
        let interruptedWork = processingTask
        Task {
            await interruptedWork?.value
            guard UIApplication.shared.applicationState == .active else { return }
            await DeferredCaptureProcessing.shared.savePendingOriginals()
            guard UIApplication.shared.applicationState == .active else { return }
            await DeferredPhotoProcessing.shared.savePendingOriginals()
            schedule()
        }
    }

    static func schedule() {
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
