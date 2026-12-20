import CameraMediaProcessing
import SwiftUI
import CameraUI
import CameraMediaProcessing
import BackgroundTasks
import AVFoundation
import CameraCore
import LUTKit

/// ALBLAND1101 (user): the app is portrait; the album asks for landscape while it is on screen.
@MainActor
enum AppOrientationGate {
    fileprivate(set) static var mask: UIInterfaceOrientationMask = .portrait
    /// IPADMAC1206: the camera screen is portrait on every device the app runs on (iPhone, full-screen iPad,
    /// the Mac window), so its preview canvas never turns with the UI. This replaced
    /// `userInterfaceIdiom == .phone`, which read false once the app ran natively on iPad and Mac.
    nonisolated static let fixesPortraitCanvas = true
    private static var animationPause = 0

    /// True when the phone is already held sideways, so the album should not open upright first.
    static var opensInLandscape: Bool { UIDevice.current.orientation.isLandscape }

    /// `animated: false` turns the scene at once; UIKit animates the turn after this call returns,
    /// so animations stay off for about the length of that transition.
    static func set(_ newMask: UIInterfaceOrientationMask, animated: Bool = true) {
        guard mask != newMask else { return }
        mask = newMask
        if !animated {
            UIView.setAnimationsEnabled(false)
            animationPause += 1
            let pause = animationPause
            // Only the latest pause turns animations back on, so a quick second turn stays hidden too.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                if pause == animationPause { UIView.setAnimationsEnabled(true) }
            }
        }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            var controller = scene.keyWindow?.rootViewController
            while let current = controller {
                current.setNeedsUpdateOfSupportedInterfaceOrientations()
                controller = current.presentedViewController
            }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: newMask))
        }
    }
}

final class ShotGuideAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        AppOrientationGate.mask
    }
}

@main
struct ShotGuideApp: App {
    @UIApplicationDelegateAdaptor(ShotGuideAppDelegate.self) private var appDelegate
    private let lockedCaptureImporter = LockedCaptureImporter()
    @Environment(\.scenePhase) private var scenePhase
    @State private var presentsCamera = false
    // STARTIO1019: GuideEditorView.init loads guide, overlay and HUD files on the main thread.
    // body re-runs on every scene-phase change, so build the view once on first activation.
    @State private var guideEditor: GuideEditorView?
    /// PSTART1025V #1: the active event is recorded once per launch, not on every activation.
    @State private var recordedFirstActive = false

    init() {
        ProductDiagnostics.start()   // POSTHOG1116 / PHG1208A01: errors and usage events, before anything can fail
        CameraLUTRecipeStore.installSaved()   // LUTRECIPE1102: before a queued take can render
        // LUTPIXEL1111 / LUTTONE1111: the high-performance looks, before any look renders (previews, photos, queued takes).
        CameraLUTHighPerformance.setEnabled(LiveLUTPolicy.gradesFormulaPerPixel)
        CompositedExportPause.install { CameraProcessingActivity.shared.isRecording }   // QUEUEHOLD1102
        // STORCLR1105 (user): what an earlier run could not remove goes shortly after launch. Unsaved takes stay.
        // STORCLR1106: a launch that starts recording before the sweep tries again each minute until the camera rests.
        Task.detached(priority: .utility) {
            try? await Task.sleep(for: .seconds(20))
            // AUDIT1113 A5: development builds only. Documents is open in the Files app, and the sweep goes by the
            // shape of a name (capitals and digits), so in a customer's hands it could remove their own `TRIP2025`
            // or `GH6-sunset.mov`. A release build writes no reports (the launch flags are compiled out).
            // RELFIX1123: `DEBUG` is defined in no build of this app, so this never ran. Test reports
            // exist only in acceptance builds.
            #if SHOTGUIDE_RECORDING_ACCEPTANCE
            if !LaunchArguments.hasAnyUITestArgument { CaptureStorageCleanupPolicy.removeTestReports() }
            #endif
            for _ in 0..<30 {
                if !CameraProcessingActivity.shared.isCaptureActive {
                    _ = await DeferredCaptureProcessing.shared.cleanUpStorage(includingUnsaved: false)
                    break
                }
                try? await Task.sleep(for: .seconds(60))
            }
        }
        if CameraPerformanceProbe.enabled {
            CameraPerformanceProbe.shared.markAppStart()
            CameraPerformanceProbe.shared.startRuntimeSampling()
            // PSTART1025V #1: `markAppStart` only kept a timestamp in memory, so the log had no
            // row saying "this is app start" and the ~700 ms before `camera_start_requested`
            // could not be attributed. `record` stamps `log_host_seconds` on the serial writer,
            // which makes this row the anchor.
            CameraDiagnostics.shared.record("app_launch", fields: [
                "launch_uptime": String(CameraPerformanceProbe.shared.appStartUptime)
            ])
        }
        CaptureIdleScheduler.register()
        BackgroundCompositionCoordinator.register()
        // BUBHAP2801: the capture audio session holds the mic in Video/Multi, which
        // silences haptics (level centre feedback) unless explicitly allowed.
        try? AVAudioSession.sharedInstance().setAllowHapticsAndSystemSoundsDuringRecording(true)
    }

    #if SHOTGUIDE_RECORDING_ACCEPTANCE
    @State private var triedCreatorLink = false
    private var creatorReopenOnly: Bool {
        LaunchArguments.creatorFilterProbe && LaunchArguments.current.contains("-ShotGuideUITestCreatorReopen")
    }
    #endif

    var body: some Scene {
        WindowGroup {
            Group {
                if presentsCamera, let guideEditor {
                    guideEditor
                } else {
                    Color.clear
                }
            }
            // RELQA1121: on the whole screen, not the camera view only, so Lock Screen captures reach Photos.
            .task {
                #if SHOTGUIDE_RECORDING_ACCEPTANCE
                if creatorReopenOnly { return }
                #endif
                await lockedCaptureImporter.start()
            }
            .onOpenURL { url in
                _ = CameraBYOANavigation.accept(url)
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .active {
                    #if SHOTGUIDE_RECORDING_ACCEPTANCE
                    if creatorReopenOnly {
                        guard !triedCreatorLink else { return }
                        triedCreatorLink = true
                        Task {
                            let status = URL.documentsDirectory.appendingPathComponent("CreatorReopenStatus.txt")
                            try? Data("starting".utf8).write(to: status, options: .atomic)
                            let opened = (try? await BokkiCreatorStore.reopenFilterProbe()) == true
                            try? Data((opened ? "opened" : "not-opened").utf8).write(to: status, options: .atomic)
                        }
                        return
                    }
                    #endif
                    BokkiCreatorStore.shared.refresh()
                    CaptureIdleScheduler.cancelCurrentWork()
                    CaptureIdleScheduler.resumePriorityWhenActive()
                    BackgroundCompositionCoordinator.resumeForegroundOnlyWork()
                    if guideEditor == nil { guideEditor = GuideEditorView() }
                    presentsCamera = true
                    ProductUsage.appOpened()   // PHG1208A01: once per launch
                    // LOCKSAVE1116: Lock Screen captures that could not reach Photos yet are retried on every return.
                    Task { await lockedCaptureImporter.savePending() }
                    // PSTART1025V #1: separates process start from the point SwiftUI starts
                    // building the camera view. `environment()` carries the same two anchors.
                    if CameraPerformanceProbe.enabled, !recordedFirstActive {
                        recordedFirstActive = true
                        let active = CameraPerformanceProbe.shared.markFirstActive()
                        let launch = CameraPerformanceProbe.shared.appStartUptime
                        CameraDiagnostics.shared.record("app_did_become_active", fields: [
                            "launch_to_active_ms": String(format: "%.1f", (active - launch) * 1_000)
                        ])
                    }
                } else if phase == .background {
                    // REVCOD2901: drain queued diagnostics before a possible suspension/kill.
                    CameraDiagnostics.shared.flush()
                    BackgroundCompositionCoordinator.cancelPendingPreflights()
                    BackgroundCompositionCoordinator.cancelForegroundOnlyWork()
                    // REALTIME1116 (user: keep processing after leaving the app): the pass in flight
                    // finishes in the app's background time instead of being cancelled.
                    CaptureIdleScheduler.finishInBackgroundTime()
                    CaptureIdleScheduler.cancelAutoRetry()
                    CaptureIdleScheduler.schedule()
                } else if phase == .inactive {
                    // REALTIME1116: Control Center or a notification is not a reason to stop a save.
                    CaptureIdleScheduler.cancelAutoRetry()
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
    private static var foregroundWakeState = CaptureProcessingWakeState()

    // REC11T1004: keep pre-existing user jobs intact and out of the explicitly
    // enabled recording benchmark. Newly recorded PiP jobs still use their
    // normal continued-processing coordinator.
    private static var isControlledRecordingTest: Bool {
        CameraPerformanceProbe.isolatesPendingWork
    }

    static func register() {
        // LITE1103: work held back by critical heat starts again once the device cools, without leaving the app.
        NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main
        ) { _ in
            guard ProcessInfo.processInfo.thermalState != .critical else { return }
            Task { @MainActor in resumePriorityWhenActive() }
        }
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
                processingTask = Task(priority: .background) {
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
        // PHAPQ01010: normal queued work also needs a foreground wakeup.
        // Automatic retry alone only selects failures and leaves new jobs waiting.
        foregroundWakeState.request()
        guard priorityRecoveryTask == nil else { return }
        let interruptedWork = processingTask
        priorityRecoveryTask = Task(priority: .userInitiated) {   // NOBG1101: only runs while on screen
            defer {
                priorityRecoveryTask = nil
                // A new active/enqueue event may arrive while an old pass is cancelling.
                if Task.isCancelled, foregroundWakeState.hasPendingRequest,
                   UIApplication.shared.applicationState == .active {
                    resumePriorityWhenActive()
                }
            }
            await interruptedWork?.value
            while !Task.isCancelled,
                  foregroundWakeState.takeRequest(
                    isActive: UIApplication.shared.applicationState == .active,
                    isRecording: CameraProcessingActivity.shared.isCaptureActive,
                    isCritical: ProcessInfo.processInfo.thermalState == .critical
                        || CameraDiagnostics.currentMemoryPressure == .critical
                  ) {
                _ = await CaptureProcessingQueue.shared.runPending(mode: .priorityRecovery)
                guard !Task.isCancelled, UIApplication.shared.applicationState == .active else { return }
                // Complete requested compositions too, through the same serial worker/checkpoints.
                _ = await CaptureProcessingQueue.shared.runPending(mode: .background)
            }
            guard !Task.isCancelled, UIApplication.shared.applicationState == .active,
                  !CameraProcessingActivity.shared.isCaptureActive,
                  ProcessInfo.processInfo.thermalState != .critical,
                  CameraDiagnostics.currentMemoryPressure != .critical else { return }
            startAutoRetry()
            scheduleBackgroundTask()
        }
    }

    /// QRETRY2801: retry failed queue jobs (up to 3 times each) in the foreground.
    private static var autoRetryTask: Task<Void, Never>?

    static func startAutoRetry() {
        guard !isControlledRecordingTest else { return }
        guard UIApplication.shared.applicationState == .active else { return }
        guard autoRetryTask == nil else { return }
        autoRetryTask = Task(priority: .background) {
            for _ in 0..<DeferredCaptureProcessing.maximumAutoRetryAttempts {
                guard !Task.isCancelled, UIApplication.shared.applicationState == .active else { break }
                _ = await CaptureProcessingQueue.shared.runPending(mode: .automaticRetry)
            }
            autoRetryTask = nil
            // RVWAP1015A: an active event may arrive while the canceled worker
            // is unwinding. Re-enter the ordinary serialized foreground pass.
            if Task.isCancelled, UIApplication.shared.applicationState == .active {
                resumePriorityWhenActive()
            }
        }
    }

    static func cancelAutoRetry() {
        autoRetryTask?.cancel()
    }

    static func cancelPriorityRecovery() {
        priorityRecoveryTask?.cancel()
    }

    private static var backgroundTimeID: UIBackgroundTaskIdentifier = .invalid

    /// REALTIME1116: keeps the foreground pass that is already running (photo looks, video priority
    /// stage) alive in the app's background time. Jobs it reaches after leaving use the CPU renderer
    /// (`usesSoftwareRendererForPriority`); the loop itself stops after this pass. Expiry cancels it,
    /// and the journal keeps the job for the next pass, as before.
    static func finishInBackgroundTime() {
        guard let running = priorityRecoveryTask else { return }
        guard backgroundTimeID == .invalid else { return }
        backgroundTimeID = UIApplication.shared.beginBackgroundTask(withName: "BOKKI CAM processing") {
            MainActor.assumeIsolated {
                CameraDiagnostics.shared.record("capture_processing_background_time_expired")
                cancelPriorityRecovery()
                endBackgroundTime()
            }
        }
        CameraDiagnostics.shared.record("capture_processing_background_time_started")
        Task { @MainActor in
            await running.value
            endBackgroundTime()
        }
    }

    private static func endBackgroundTime() {
        guard backgroundTimeID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTimeID)
        backgroundTimeID = .invalid
    }

    static func schedule() {
        guard !isControlledRecordingTest else { return }
        if UIApplication.shared.applicationState == .active { resumePriorityWhenActive() }
        scheduleBackgroundTask()
    }

    private static func scheduleBackgroundTask() {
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
