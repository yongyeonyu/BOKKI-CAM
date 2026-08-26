@preconcurrency import AVFoundation
import AVKit
import Combine
import CoreMotion
import Photos
import SwiftUI
import UIKit

enum CameraAccessState: Equatable {
    case checking
    case ready
    case restricted
    case denied
    case unavailable
}

/// Main-actor presentation model around the actor-isolated capture service.
/// Guide layers live only in SwiftUI and never enter this media pipeline.
@MainActor
final class CameraCaptureController: ObservableObject {
    let sensorDriver = CameraSensorDriver()
    let levelMonitor = CameraLevelMonitor()

    /// The session is exposed only for the hardware-backed preview layer.
    /// Session mutations remain serialized inside `CameraCaptureService`.
    var previewSession: AVCaptureSession { captureService.session }
    var dualPreviewSession: AVCaptureMultiCamSession { multiCamService.session }

    @Published private(set) var accessState: CameraAccessState = .checking
    @Published private(set) var capability = CaptureCapability.unavailable
    @Published var settings: CaptureSettings
    @Published private(set) var isRecording = false
    @Published private(set) var isRecordingPaused = false
    @Published private(set) var isQuickTake = false
    @Published private(set) var isPanoramaCapturing = false
    @Published private(set) var panoramaProgress = PanoramaCaptureProgress.zero
    @Published private(set) var recordingDuration: TimeInterval = 0
    @Published private(set) var isBusy = false
    @Published private(set) var countdown: Int?
    @Published private(set) var recentThumbnail: UIImage?
    @Published private(set) var recentResult: CaptureResult?
    @Published var lastError: String?
    @Published private(set) var diagnosticsExportStatus: String?
    @Published private(set) var diagnosticsShareURL: URL?
    @Published var processingOptions = CameraProcessingOptions()
    @Published private(set) var qualityLabEnabled = false
    @Published private(set) var availableLUTs: [CameraLUTItem] = []
    @Published var selectedLUTIdentifier: String = "identity" {
        didSet { UserDefaults.standard.set(selectedLUTIdentifier, forKey: "camera.lut.identifier") }
    }
    @Published var lutIntensity: Double = 1 {
        didSet { UserDefaults.standard.set(lutIntensity, forKey: "camera.lut.intensity") }
    }
    @Published var dualPreviewConfiguration = MultiCamPreviewConfiguration.backMain {
        didSet { Self.saveDualPreviewConfiguration(dualPreviewConfiguration) }
    }
    @Published var dualAspectPreviewConfiguration = DualAspectPreviewConfiguration() {
        didSet { Self.saveDualAspectPreviewConfiguration(dualAspectPreviewConfiguration) }
    }
    @Published private(set) var activeDualPane: MultiCamPreviewPane = .back
    @Published private(set) var dualPreviewGeneration = 0
    @Published private(set) var availableDualVideoOptions: [DualCaptureVideoOption] = []
    @Published private(set) var videoRotationAngle: CGFloat = 90
    @Published private(set) var cinematicSubjects: [CinematicSubject] = []

    private let captureService = CameraCaptureService()
    private let multiCamService = MultiCamCaptureService()
    private let frameProcessor = CameraFrameProcessor()
    private let burstMerger = CameraBurstMerger()
    private let qualityLab = CameraQualityLab()
    private let panoramaEngine = PanoramaCaptureEngine()
    private let dualAspectProcessor = DualAspectVideoProcessor()
    private let lutLibrary = CameraLUTLibrary()
    private let lutVideoProcessor = CameraLUTVideoProcessor()
    private let photoLibrarySync = RecentPhotoLibrarySync()
    private var startupTask: Task<Void, Never>?
    private var shutdownTask: Task<Void, Never>?
    private var captureTask: Task<Void, Never>?
    private var exposureTask: Task<Void, Never>?
    private var cinematicSubjectTask: Task<Void, Never>?
    private var recordingTimer: Timer?
    private var panoramaTimer: Timer?
    private var sessionObservers: [NSObjectProtocol] = []
    private var remoteCoordinator: CameraRemoteCoordinator?
    private var isLifecycleActive = false
    private var hasActiveCaptureSession = false
    private var lifecycleGeneration = 0
    private var lastValidDeviceOrientation: UIDeviceOrientation = .portrait

    init() {
        settings = Self.loadSettings()
        dualPreviewConfiguration = Self.loadDualPreviewConfiguration()
        dualAspectPreviewConfiguration = Self.loadDualAspectPreviewConfiguration()
        selectedLUTIdentifier = UserDefaults.standard.string(forKey: "camera.lut.identifier") ?? "identity"
        lutIntensity = UserDefaults.standard.object(forKey: "camera.lut.intensity") as? Double ?? 1
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        observeSessionNotifications()
        remoteCoordinator = CameraRemoteCoordinator(camera: self)
        updateSystemCameraContext()
        photoLibrarySync.onThumbnail = { [weak self] thumbnail in
            guard let thumbnail else { return }
            self?.recentThumbnail = thumbnail
        }
        photoLibrarySync.start()
        cinematicSubjectTask = Task { [weak self, stream = captureService.cinematicSubjects] in
            for await subjects in stream {
                guard let self, !Task.isCancelled else { return }
                cinematicSubjects = settings.mode == .cinematic ? subjects : []
            }
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                self.availableLUTs = try await self.lutLibrary.load()
                if !self.availableLUTs.contains(where: { $0.id == self.selectedLUTIdentifier }) {
                    self.selectedLUTIdentifier = "identity"
                }
            } catch {
                CameraDiagnostics.shared.record(error: error, event: "lut_library_load_failed")
            }
        }
        CameraDiagnostics.shared.record("camera_controller_initialized", fields: [
            "initial_mode": settings.mode.rawValue,
            "camera_authorization": Self.authorizationName(
                AVCaptureDevice.authorizationStatus(for: .video)
            ),
            "microphone_authorization": Self.authorizationName(
                AVCaptureDevice.authorizationStatus(for: .audio)
            )
        ])
    }

    deinit {
        startupTask?.cancel()
        shutdownTask?.cancel()
        captureTask?.cancel()
        exposureTask?.cancel()
        cinematicSubjectTask?.cancel()
        recordingTimer?.invalidate()
        panoramaTimer?.invalidate()
        photoLibrarySync.stop()
        sessionObservers.forEach(NotificationCenter.default.removeObserver)
        Task { @MainActor in
            UIDevice.current.endGeneratingDeviceOrientationNotifications()
        }
    }

    var availableModes: [CameraMode] {
        capability.availableModes
    }

    var availableLenses: [CameraLens] {
        capability.lenses.filter { $0.position == settings.position }
    }

    var activePreviewLUT: CameraLUTItem? {
        guard selectedLUTIdentifier != "identity", lutIntensity > 0 else { return nil }
        return availableLUTs.first { $0.id == selectedLUTIdentifier }
    }

    func start() {
        isLifecycleActive = true
        startCapture()
    }

    func resumePreview() {
        isLifecycleActive = true
        startCapture()
    }

    func stop() {
        isLifecycleActive = false
        hasActiveCaptureSession = false
        lifecycleGeneration &+= 1
        startupTask?.cancel()
        startupTask = nil
        cancelPanorama()
        levelMonitor.stop()
        CameraDiagnostics.shared.record("camera_controller_stop", fields: [
            "mode": settings.mode.rawValue,
            "is_recording": String(isRecording)
        ])
        let previousShutdown = shutdownTask
        let captureService = captureService
        let multiCamService = multiCamService
        shutdownTask = Task {
            await previousShutdown?.value
            await captureService.stop()
            try? await multiCamService.stop()
        }
    }

    func exportDiagnostics() {
        diagnosticsExportStatus = "진단 로그를 준비하고 있습니다."
        CameraDiagnostics.shared.record("diagnostics_export_requested", fields: [
            "mode": settings.mode.rawValue,
            "access_state": String(describing: accessState)
        ])
        Task { [weak self] in
            guard let self else { return }
            do {
                let packageURL = try CameraDiagnostics.shared.makePackage()
                do {
                    let result = try await Task.detached(priority: .utility) {
                        try ShotGuideDiagnosticsICloudExporter.export(packageURL: packageURL)
                    }.value
                    diagnosticsShareURL = nil
                    publishDiagnosticsStatus("iCloud Drive/ShotGuide/ShotGuideLogs에 업로드를 요청했습니다.")
                    CameraDiagnostics.shared.record("diagnostics_icloud_export_queued", fields: [
                        "filename": result.destinationURL.lastPathComponent,
                        "folder": ShotGuideDiagnosticsICloudExporter.folderName,
                        "container": ShotGuideDiagnosticsICloudExporter.containerIdentifier
                    ])
                    monitorDiagnosticsUpload(at: result.destinationURL)
                } catch {
                    diagnosticsShareURL = packageURL
                    publishDiagnosticsStatus("iCloud Drive를 사용할 수 없어 로컬 공유 화면을 열었습니다.")
                    CameraDiagnostics.shared.record(
                        error: error,
                        event: "diagnostics_icloud_export_failed",
                        fields: ["local_package": packageURL.lastPathComponent]
                    )
                }
            } catch {
                diagnosticsExportStatus = nil
                publishError(error)
            }
        }
    }

    func dismissDiagnosticsShare() {
        diagnosticsShareURL = nil
    }

    func setMode(_ mode: CameraMode) {
        guard !isRecording, !isPanoramaCapturing, availableModes.contains(mode) else { return }
        var updated = settings
        updated.mode = mode
        if mode != .cinematic { cinematicSubjects = [] }
        switch mode {
        case .slowMotion:
            updated.videoResolution = .hd1080
            updated.frameRate = max(updated.frameRate, 120)
        case .spatialVideo:
            updated.videoResolution = .hd1080
            updated.frameRate = 30
            updated.stabilization = .cinematic
        case .cinematic:
            updated.frameRate = 30
            updated.stabilization = .cinematic
        case .timeLapse, .video, .dualCapture, .dualAspect, .creator:
            if updated.frameRate > 60 { updated.frameRate = 30 }
        case .portrait:
            updated.aspectRatio = .fourByThree
        case .pano:
            updated.position = .back
            updated.aspectRatio = .fourByThree
            updated.livePhotoEnabled = false
        default:
            break
        }
        applySettings(updated, requiresReconfiguration: true)
    }

    func applySettings(_ updated: CaptureSettings) {
        let previous = settings
        let manualControlsChanged = previous.exposureControlMode != updated.exposureControlMode
            || previous.manualISO != updated.manualISO
            || previous.manualExposureDurationSeconds != updated.manualExposureDurationSeconds
            || previous.focusControlMode != updated.focusControlMode
            || previous.manualFocusPosition != updated.manualFocusPosition
            || previous.whiteBalanceControlMode != updated.whiteBalanceControlMode
            || previous.whiteBalanceTemperature != updated.whiteBalanceTemperature
            || previous.whiteBalanceTint != updated.whiteBalanceTint
        let needsReconfiguration = previous.mode != updated.mode
            || previous.position != updated.position
            || previous.lensID != updated.lensID
            || previous.videoResolution != updated.videoResolution
            || previous.frameRate != updated.frameRate
            || previous.hdrEnabled != updated.hdrEnabled
            || previous.livePhotoEnabled != updated.livePhotoEnabled
            || previous.photoResolution != updated.photoResolution
            || previous.photoCodec != updated.photoCodec
            || previous.videoCodec != updated.videoCodec
            || previous.stabilization != updated.stabilization
            || previous.simulatedAperture != updated.simulatedAperture
            || previous.includeAudio != updated.includeAudio
            || previous.mirrorFrontCamera != updated.mirrorFrontCamera
            || previous.autoMacroEnabled != updated.autoMacroEnabled
        applySettings(updated, requiresReconfiguration: needsReconfiguration)

        if previous.zoomFactor != updated.zoomFactor {
            Task { try? await captureService.setZoomFactor(updated.zoomFactor) }
        }
        if previous.exposureBias != updated.exposureBias, !needsReconfiguration {
            scheduleExposureBias(updated.exposureBias)
        }
        if previous.torchLevel != updated.torchLevel {
            Task { [weak self] in
                guard let self else { return }
                if updated.mode.usesMultiCamSession {
                    try? await multiCamService.setTorchLevel(updated.torchLevel, side: .back)
                } else {
                    try? await captureService.setTorchLevel(updated.torchLevel)
                }
            }
        }
        if previous.focusExposureLocked != updated.focusExposureLocked {
            Task { [weak self] in
                do {
                    try await self?.captureService.setFocusExposureLocked(updated.focusExposureLocked)
                } catch {
                    self?.publishError(error)
                }
            }
        }
        if previous.cinematicFocusBehavior != updated.cinematicFocusBehavior,
           updated.mode == .cinematic,
           !needsReconfiguration {
            Task { [weak self] in
                do {
                    try await self?.captureService.setCinematicFocusBehavior(
                        updated.cinematicFocusBehavior
                    )
                } catch {
                    self?.publishError(error)
                }
            }
        }
        if manualControlsChanged, !needsReconfiguration, !updated.mode.usesMultiCamSession {
            Task { [weak self] in
                do {
                    try await self?.captureService.applyManualControls(updated)
                } catch {
                    self?.publishError(error)
                }
            }
        }
    }

    func focusCinematicSubject(_ objectID: Int) {
        guard settings.mode == .cinematic else { return }
        settings.cinematicFocusBehavior = .tracking
        Self.saveSettings(settings)
        Task { [weak self] in
            do {
                try await self?.captureService.focusCinematicSubject(objectID: objectID)
            } catch {
                self?.publishError(error)
            }
        }
    }

    func flipCamera() {
        if settings.mode.usesMultiCamSession {
            var updated = dualPreviewConfiguration
            updated.mainPane = updated.mainPane.opposite
            dualPreviewConfiguration = updated
            return
        }
        guard !isRecording else { return }
        var updated = settings
        updated.position = settings.position == .back ? .front : .back
        updated.lensID = nil
        updated.zoomFactor = 1
        applySettings(updated, requiresReconfiguration: true)
    }

    func setDualPreviewMode(_ mode: MultiCamPreviewLayoutMode) {
        var updated = dualPreviewConfiguration
        updated.mode = mode
        dualPreviewConfiguration = updated
    }

    func toggleDualPreviewMask() {
        var updated = dualPreviewConfiguration
        updated.pipMask = updated.pipMask == .circle ? .roundedRectangle : .circle
        dualPreviewConfiguration = updated
    }

    func updateDualPreviewConfiguration(_ configuration: MultiCamPreviewConfiguration) {
        dualPreviewConfiguration = configuration
    }

    func updateDualAspectPreviewConfiguration(_ configuration: DualAspectPreviewConfiguration) {
        dualAspectPreviewConfiguration = configuration
    }

    func setDualActivePane(_ pane: MultiCamPreviewPane) {
        activeDualPane = pane
    }

    func focusAndExpose(at devicePoint: CGPoint, pane: MultiCamPreviewPane) {
        Task { [weak self] in
            do {
                try await self?.multiCamService.focusAndExpose(
                    at: devicePoint,
                    side: pane == .front ? .front : .back
                )
            } catch {
                self?.publishError(error)
            }
        }
    }

    func focusAndExpose(at normalizedPoint: CGPoint) {
        let devicePoint = captureDevicePoint(from: normalizedPoint)
        Task {
            do {
                try await captureService.focus(at: devicePoint)
                try await captureService.expose(at: devicePoint)
            } catch {
                publishError(error)
            }
        }
    }

    private func reconcileExposureBias(_ applied: Float) {
        guard applied.isFinite, settings.exposureBias != applied else { return }
        settings.exposureBias = applied
        Self.saveSettings(settings)
    }

    private func scheduleExposureBias(_ requested: Float) {
        exposureTask?.cancel()
        exposureTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await Task.sleep(for: .milliseconds(35))
                try Task.checkCancellation()
                let applied = try await captureService.setExposureBias(requested)
                try Task.checkCancellation()
                reconcileExposureBias(applied)
            } catch is CancellationError {
                return
            } catch {
                let applied = await captureService.currentCaptureSettings().exposureBias
                reconcileExposureBias(applied)
                CameraDiagnostics.shared.record(error: error, event: "exposure_bias_failed")
            }
        }
    }

    private func captureDevicePoint(from point: CGPoint) -> CGPoint {
        let transformed: CGPoint
        switch effectiveDeviceOrientation() {
        case .landscapeLeft:
            transformed = point
        case .landscapeRight:
            transformed = CGPoint(x: 1 - point.x, y: 1 - point.y)
        case .portraitUpsideDown:
            transformed = CGPoint(x: 1 - point.y, y: point.x)
        default:
            transformed = CGPoint(x: point.y, y: 1 - point.x)
        }
        if settings.position == .front && settings.mirrorFrontCamera {
            return CGPoint(x: 1 - transformed.x, y: transformed.y)
        }
        return transformed
    }

    func capture() {
        if settings.mode == .pano {
            isPanoramaCapturing ? finishPanorama() : startPanorama()
            return
        }
        if isRecording {
            stopRecording(restorePreviewSettings: isQuickTake)
        } else if settings.mode.requiresVideoRecording {
            startRecording()
        } else {
            capturePhoto()
        }
    }

    func capturePhoto() {
        guard accessState == .ready, !isBusy else { return }
        captureTask?.cancel()
        captureTask = Task { [weak self] in
            guard let self else { return }
            isBusy = true
            defer {
                isBusy = false
                countdown = nil
            }
            do {
                var request = settings
                if request.timerDuration > 0 {
                    for remaining in stride(from: Int(request.timerDuration), through: 1, by: -1) {
                        try Task.checkCancellation()
                        countdown = remaining
                        try await Task.sleep(for: .seconds(1))
                    }
                    request.timerDuration = 0
                }
                let nativeResult = try await captureService.capturePhoto(settings: request)
                var result = nativeResult
                if let data = nativeResult.data,
                   request.photoCodec != .raw,
                   selectedLUTIdentifier != "identity",
                   let item = availableLUTs.first(where: { $0.id == self.selectedLUTIdentifier }) {
                    do {
                        let intensity = lutIntensity
                        let derivative = try await Task.detached(priority: .userInitiated) {
                            try CameraLUTRenderer.apply(
                                item,
                                intensity: intensity,
                                to: data,
                                codec: request.photoCodec
                            )
                        }.value
                        result = try await captureService.saveProcessedPhoto(
                            derivative,
                            mode: request.mode,
                            metadata: nativeResult.metadata.merging([
                                "lutIdentifier": item.id,
                                "lutIntensity": String(intensity),
                                "nativeOriginalPreserved": "true",
                                "pipeline": "shotguide_lut_derivative"
                            ]) { _, new in new }
                        )
                    } catch {
                        CameraDiagnostics.shared.record(error: error, event: "lut_photo_derivative_failed")
                        publishError(error)
                    }
                }
                recentResult = result
                if let data = result.data {
                    recentThumbnail = UIImage(data: data)
                }
                photoLibrarySync.refresh()
                recordQualitySampleIfEnabled()
            } catch is CancellationError {
                return
            } catch {
                publishError(error)
            }
        }
    }

    func toggleRecording() {
        guard accessState == .ready, !isBusy else { return }
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    func toggleRecordingPause() {
        guard isRecording, !isBusy, !settings.mode.usesMultiCamSession else { return }
        Task { [weak self] in
            guard let self else { return }
            do {
                if isRecordingPaused {
                    try await captureService.resumeRecording()
                    isRecordingPaused = false
                    startRecordingTimer()
                } else {
                    try await captureService.pauseRecording()
                    isRecordingPaused = true
                    stopRecordingTimer()
                }
            } catch {
                publishError(error)
            }
        }
    }

    func capturePhotoDuringRecording() {
        guard isRecording, !isBusy, !settings.mode.usesMultiCamSession else { return }
        Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await captureService.capturePhotoWhileRecording()
                recentResult = result
                if let data = result.data { recentThumbnail = UIImage(data: data) }
                photoLibrarySync.refresh()
            } catch {
                publishError(error)
            }
        }
    }

    func captureBurst(count: Int = 10) {
        guard accessState == .ready, settings.mode.isPhotoMode, !isBusy else { return }
        captureTask?.cancel()
        captureTask = Task { [weak self] in
            guard let self else { return }
            isBusy = true
            defer { isBusy = false }
            do {
                let results = try await captureService.captureBurst(settings: settings, count: count)
                if let result = results.last {
                    recentResult = result
                    if let data = result.data { recentThumbnail = UIImage(data: data) }
                    photoLibrarySync.refresh()
                }
            } catch is CancellationError {
                return
            } catch {
                publishError(error)
            }
        }
    }

    func startQuickTake() {
        guard accessState == .ready, settings.mode.isPhotoMode, !isRecording, !isBusy else { return }
        var quickSettings = settings
        quickSettings.mode = .video
        quickSettings.livePhotoEnabled = false
        quickSettings.frameRate = 30
        quickSettings.videoResolution = .hd1080
        isQuickTake = true
        startRecording(settings: quickSettings)
    }

    func stopQuickTake() {
        guard isQuickTake, isRecording else { return }
        stopRecording(restorePreviewSettings: true)
    }

    func setQualityLabEnabled(_ enabled: Bool) {
        qualityLab.setOptIn(enabled)
        qualityLabEnabled = enabled
    }

    func qualityLabExportURL() -> URL? {
        qualityLab.exportURL()
    }

    func deleteAllQualitySamples() {
        do {
            try qualityLab.deleteAll()
        } catch {
            publishError(error)
        }
    }

    func selectLUT(_ identifier: String) {
        guard availableLUTs.contains(where: { $0.id == identifier }) else { return }
        selectedLUTIdentifier = identifier
    }

    func importLUT(from url: URL) {
        Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await lutLibrary.importCube(from: url)
                availableLUTs = result.items
                selectedLUTIdentifier = result.importedIdentifier
            } catch {
                publishError(error)
            }
        }
    }

    private func startCapture() {
        guard isLifecycleActive else { return }
        guard startupTask == nil, !hasActiveCaptureSession else { return }
        lifecycleGeneration &+= 1
        let generation = lifecycleGeneration
        CameraDiagnostics.shared.record("camera_start_requested", fields: [
            "mode": settings.mode.rawValue,
            "position": settings.position.rawValue
        ])
#if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-ShotGuideCameraDemo") {
            capability = Self.simulatorDemoCapability
            accessState = .ready
            hasActiveCaptureSession = true
            levelMonitor.start()
            if !availableModes.contains(settings.mode) { settings.mode = .photo }
            return
        }
#endif
        accessState = .checking
        startupTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if lifecycleGeneration == generation {
                    startupTask = nil
                }
            }
            await shutdownTask?.value
            guard !Task.isCancelled else { return }
            await captureService.setVideoFrameSink(sensorDriver)
            do {
                guard isLifecycleActive, lifecycleGeneration == generation else { return }
                let requestedDualCapture = settings.mode.usesMultiCamSession
                var startupSettings = settings
                if startupSettings.mode.usesMultiCamSession { startupSettings.mode = .video }
                var discovered = try await captureService.start(settings: startupSettings)
                if !requestedDualCapture { await reconcileSingleCaptureSettings() }
                guard isLifecycleActive, lifecycleGeneration == generation else {
                    await captureService.stop()
                    return
                }
                let dualReport = await multiCamService.capabilityReport()
                discovered.supportsDualCapture = dualReport.isSupported
                discovered.supportsCreator = dualReport.isSupported
                capability = discovered
                if requestedDualCapture {
                    guard dualReport.isSupported else {
                        settings = startupSettings
                        Self.saveSettings(startupSettings)
                        publishError(CaptureError.unsupported(
                            dualReport.reason ?? "이 기기의 전·후면 카메라 조합은 MultiCam을 지원하지 않습니다."
                        ))
                        accessState = .ready
                        hasActiveCaptureSession = true
                        levelMonitor.start()
                        updateVideoRotation()
                        return
                    }
                    await captureService.stop()
                    do {
                        _ = try await multiCamService.start(
                            configuration: dualVideoConfiguration(for: settings)
                        )
                        await reconcileDualVideoConfiguration()
                        dualPreviewGeneration += 1
                    } catch {
                        await recoverSingleCameraAfterDualFailure(error)
                        return
                    }
                }
                hasActiveCaptureSession = true
                accessState = .ready
                levelMonitor.start()
                updateVideoRotation()
                if !availableModes.contains(settings.mode) {
                    setMode(.photo)
                }
            } catch {
                guard isLifecycleActive, lifecycleGeneration == generation else { return }
                await recoverFromStartFailure(error, generation: generation)
            }
        }
    }

    /// A mode/format failure must not turn a usable camera into an access
    /// error. Keep the camera surface alive in Photo mode and let the caller
    /// explicitly retry the originally selected mode after a transient device
    /// or interruption change.
    private func recoverFromStartFailure(_ error: Error, generation: Int) async {
        switch error {
        case CaptureError.cameraRestricted, CaptureError.cameraDenied:
            updateAccessState(from: error)
            return
        default:
            break
        }

        CameraDiagnostics.shared.record(error: error, event: "camera_start_fallback_to_photo")
        var fallback = settings
        fallback.mode = .photo
        fallback.lensID = nil
        fallback.livePhotoEnabled = false
        do {
            let discovered = try await captureService.start(settings: fallback)
            guard isLifecycleActive, lifecycleGeneration == generation else {
                await captureService.stop()
                return
            }
            settings = fallback
            Self.saveSettings(fallback)
            capability = discovered
            hasActiveCaptureSession = true
            accessState = .ready
            levelMonitor.start()
            updateVideoRotation()
            publishError(error)
            CameraDiagnostics.shared.record("camera_start_fallback_to_photo_succeeded")
        } catch {
            guard isLifecycleActive, lifecycleGeneration == generation else { return }
            switch error {
            case CaptureError.cameraRestricted, CaptureError.cameraDenied, CaptureError.cameraUnavailable:
                updateAccessState(from: error)
            default:
                accessState = .ready
            }
            publishError(error)
            CameraDiagnostics.shared.record(error: error, event: "camera_start_fallback_to_photo_failed")
        }
    }

    func retryCameraStart() {
        stop()
        isLifecycleActive = true
        startCapture()
    }

    func returnToPhotoMode() {
        var fallback = settings
        fallback.mode = .photo
        fallback.position = .back
        fallback.lensID = nil
        fallback.frameRate = 30
        fallback.livePhotoEnabled = false
        settings = fallback
        Self.saveSettings(fallback)
        retryCameraStart()
    }

    private func applySettings(_ updated: CaptureSettings, requiresReconfiguration: Bool) {
        settings = updated
        Self.saveSettings(updated)
        updateSystemCameraContext()
        guard requiresReconfiguration, accessState == .ready, !isRecording else { return }
        lifecycleGeneration &+= 1
        let generation = lifecycleGeneration
        let previousTask = startupTask
        previousTask?.cancel()
        startupTask = Task { [weak self] in
            guard let self else { return }
            await previousTask?.value
            defer {
                if lifecycleGeneration == generation {
                    startupTask = nil
                }
            }
            guard isLifecycleActive, lifecycleGeneration == generation, !Task.isCancelled else { return }
            do {
                if updated.mode.usesMultiCamSession {
                    await captureService.stop()
                    try Task.checkCancellation()
                    guard isLifecycleActive, lifecycleGeneration == generation else { return }
                    let report = try await multiCamService.start(
                        configuration: dualVideoConfiguration(for: updated)
                    )
                    await reconcileDualVideoConfiguration()
                    dualPreviewGeneration += 1
                    capability.supportsDualCapture = report.isSupported
                    capability.supportsCreator = report.isSupported
                } else {
                    try? await multiCamService.stop()
                    try Task.checkCancellation()
                    guard isLifecycleActive, lifecycleGeneration == generation else { return }
                    var discovered = try await captureService.start(settings: updated)
                    await reconcileSingleCaptureSettings()
                    let dualSupported = (await multiCamService.capabilityReport()).isSupported
                    discovered.supportsDualCapture = dualSupported
                    discovered.supportsCreator = dualSupported
                    capability = discovered
                    availableDualVideoOptions = []
                }
                hasActiveCaptureSession = true
            } catch is CancellationError {
                return
            } catch {
                if updated.mode.usesMultiCamSession {
                    await recoverSingleCameraAfterDualFailure(error)
                } else {
                    publishError(error)
                }
            }
        }
    }

    private func dualVideoConfiguration(
        for captureSettings: CaptureSettings
    ) -> DualCaptureVideoConfiguration {
        DualCaptureVideoConfiguration(
            resolution: captureSettings.videoResolution,
            frameRate: captureSettings.frameRate,
            codec: captureSettings.videoCodec
        )
    }

    private func reconcileSingleCaptureSettings() async {
        guard settings.mode == .slowMotion else { return }
        let applied = await captureService.currentCaptureSettings()
        guard applied.frameRate != settings.frameRate else { return }
        settings.frameRate = applied.frameRate
        Self.saveSettings(settings)
        CameraDiagnostics.shared.record("slow_motion_controls_reconciled", fields: [
            "applied_fps": String(applied.frameRate)
        ])
    }

    private func reconcileDualVideoConfiguration() async {
        availableDualVideoOptions = await multiCamService.supportedVideoOptions()
        guard let applied = await multiCamService.currentVideoConfiguration() else { return }
        var reconciled = settings
        reconciled.videoResolution = applied.applied.resolution
        reconciled.frameRate = applied.applied.frameRate
        reconciled.videoCodec = applied.applied.codec
        guard reconciled != settings else { return }
        settings = reconciled
        Self.saveSettings(reconciled)
        CameraDiagnostics.shared.record("multicam_controls_reconciled", fields: [
            "resolution": reconciled.videoResolution.rawValue,
            "frame_rate": String(reconciled.frameRate),
            "codec": reconciled.videoCodec.rawValue,
            "fallback": String(applied.didFallback)
        ])
    }

    private func recoverSingleCameraAfterDualFailure(_ dualError: Error) async {
        CameraDiagnostics.shared.record(
            error: dualError,
            event: "multicam_fallback_started"
        )
        try? await multiCamService.stop()
        var fallback = settings
        fallback.mode = .video
        do {
            var discovered = try await captureService.start(settings: fallback)
            discovered.supportsDualCapture = false
            discovered.supportsCreator = false
            settings = fallback
            Self.saveSettings(fallback)
            capability = discovered
            availableDualVideoOptions = []
            hasActiveCaptureSession = true
            accessState = .ready
            levelMonitor.start()
            updateVideoRotation()
            CameraDiagnostics.shared.record("multicam_fallback_succeeded")
            publishError(dualError)
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "multicam_fallback_failed")
            updateAccessState(from: error)
        }
    }

    private func startRecording(settings requestedSettings: CaptureSettings? = nil) {
        isBusy = true
        var captureSettings = requestedSettings ?? settings
        if captureSettings.mode == .timeLapse { captureSettings.includeAudio = false }
        if captureSettings.mode == .slowMotion || captureSettings.mode == .timeLapse {
            captureSettings.videoCodec = .hevc
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                if captureSettings.mode.usesMultiCamSession {
                    _ = try await multiCamService.startRecording()
                } else {
                    try await captureService.startRecording(settings: captureSettings)
                }
                isRecording = true
                isRecordingPaused = false
                isBusy = false
                recordingDuration = 0
                startRecordingTimer()
            } catch {
                isBusy = false
                if requestedSettings != nil { isQuickTake = false }
                publishError(error)
            }
        }
    }

    private func stopRecording(restorePreviewSettings: Bool = false) {
        isBusy = true
        stopRecordingTimer()
        Task { [weak self] in
            guard let self else { return }
            do {
                var result: CaptureResult
                if settings.mode.usesMultiCamSession {
                    let take = try await multiCamService.stopRecording()
                    if settings.saveToPhotos {
                        try await saveDualVideosToPhotoLibrary(take)
                    }
                    var preferredURL = take.backVideoURL
                    var metadata = [
                        "frontVideoURL": take.frontVideoURL.path,
                        "audioURL": take.audioURL?.path ?? "",
                        "audioStemURLs": take.audioStemURLs.map(\.path).joined(separator: ";"),
                        "syncManifestURL": take.frontVideoURL.deletingLastPathComponent()
                            .appendingPathComponent("sync.json").path,
                        "guideComposited": "false"
                    ]
                    if let item = selectedVideoLUT {
                        do {
                            async let front = lutVideoProcessor.process(
                                sourceURL: take.frontVideoURL,
                                item: item,
                                intensity: lutIntensity
                            )
                            async let back = lutVideoProcessor.process(
                                sourceURL: take.backVideoURL,
                                item: item,
                                intensity: lutIntensity
                            )
                            let derivatives = try await (front, back)
                            if settings.saveToPhotos {
                                try await saveVideosToPhotoLibrary([
                                    derivatives.0.derivativeURL,
                                    derivatives.1.derivativeURL
                                ])
                            }
                            preferredURL = derivatives.1.derivativeURL
                            metadata["frontLUTVideoURL"] = derivatives.0.derivativeURL.path
                            metadata["backLUTVideoURL"] = derivatives.1.derivativeURL.path
                            metadata["lutIdentifier"] = item.id
                            metadata["lutIntensity"] = String(lutIntensity)
                            metadata["nativeOriginalPreserved"] = "true"
                        } catch {
                            CameraDiagnostics.shared.record(
                                error: error,
                                event: "multicam_lut_derivative_failed"
                            )
                        }
                    }
                    result = CaptureResult(
                        kind: .video,
                        fileURL: preferredURL,
                        mode: settings.mode,
                        metadata: metadata,
                        savedToPhotos: settings.saveToPhotos
                    )
                } else {
                    result = try await captureService.stopRecording()
                    if settings.mode == .dualAspect, let sourceURL = result.fileURL {
                        do {
                            let cropConfiguration = dualAspectPreviewConfiguration
                            let set = try await dualAspectProcessor.process(
                                sourceURL: sourceURL,
                                verticalCenter: cropConfiguration.verticalCenter.point,
                                horizontalCenter: cropConfiguration.horizontalCenter.point
                            )
                            if settings.saveToPhotos {
                                try await saveDualAspectVideosToPhotoLibrary(set)
                            }
                            var metadata = result.metadata
                            metadata["masterURL"] = set.masterURL.path
                            metadata["vertical9x16URL"] = set.vertical.fileURL.path
                            metadata["horizontal16x9URL"] = set.horizontal.fileURL.path
                            metadata["dualAspectManifestURL"] = set.manifestURL.path
                            metadata["guideComposited"] = "false"
                            result = CaptureResult(
                                kind: .video,
                                fileURL: set.masterURL,
                                mode: .dualAspect,
                                capturedAt: result.capturedAt,
                                metadata: metadata,
                                savedToPhotos: settings.saveToPhotos
                            )
                        } catch {
                            CameraDiagnostics.shared.record(
                                error: error,
                                event: "dual_aspect_derivative_failed",
                                fields: ["master_url": sourceURL.path]
                            )
                            publishError(error)
                        }
                    }
                    if let item = selectedVideoLUT,
                       let sourceURL = result.fileURL {
                        do {
                            let derivative = try await lutVideoProcessor.process(
                                sourceURL: sourceURL,
                                item: item,
                                intensity: lutIntensity
                            )
                            if settings.saveToPhotos {
                                try await saveVideosToPhotoLibrary([derivative.derivativeURL])
                            }
                            var metadata = result.metadata
                            metadata["nativeVideoURL"] = sourceURL.path
                            metadata["lutVideoURL"] = derivative.derivativeURL.path
                            metadata["lutIdentifier"] = item.id
                            metadata["lutIntensity"] = String(lutIntensity)
                            metadata["nativeOriginalPreserved"] = "true"
                            result = CaptureResult(
                                kind: .video,
                                fileURL: derivative.derivativeURL,
                                mode: result.mode,
                                capturedAt: result.capturedAt,
                                metadata: metadata,
                                savedToPhotos: settings.saveToPhotos
                            )
                        } catch {
                            CameraDiagnostics.shared.record(
                                error: error,
                                event: "video_lut_derivative_failed",
                                fields: ["source_url": sourceURL.path]
                            )
                        }
                    }
                }
                recentResult = result
                if let url = result.fileURL {
                    recentThumbnail = await Self.videoThumbnail(at: url)
                }
                photoLibrarySync.refresh()
                if restorePreviewSettings {
                    capability = try await captureService.start(settings: settings)
                }
            } catch {
                publishError(error)
            }
            isRecording = false
            isRecordingPaused = false
            isQuickTake = false
            isBusy = false
            recordingDuration = 0
        }
    }

    private func startRecordingTimer() {
        recordingTimer?.invalidate()
        recordingTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.recordingDuration += 0.25
            }
        }
    }

    private func stopRecordingTimer() {
        recordingTimer?.invalidate()
        recordingTimer = nil
    }

    private func saveDualVideosToPhotoLibrary(_ take: DualCaptureTake) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: take.frontVideoURL)
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: take.backVideoURL)
        }
    }

    private func saveDualAspectVideosToPhotoLibrary(
        _ set: DualAspectCaptureSet
    ) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: set.vertical.fileURL)
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: set.horizontal.fileURL)
        }
    }

    private var selectedVideoLUT: CameraLUTItem? {
        guard selectedLUTIdentifier != "identity" else { return nil }
        return availableLUTs.first { $0.id == selectedLUTIdentifier }
    }

    private func saveVideosToPhotoLibrary(_ urls: [URL]) async throws {
        guard !urls.isEmpty else { return }
        try await PHPhotoLibrary.shared().performChanges {
            for url in urls {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }
        }
    }

    private func startPanorama() {
        guard accessState == .ready, !isBusy, !isPanoramaCapturing else { return }
        panoramaEngine.start(yaw: levelMonitor.yaw)
        panoramaProgress = .zero
        isPanoramaCapturing = true
        panoramaTimer?.invalidate()
        panoramaTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let buffer = sensorDriver.currentPixelBuffer() else { return }
                panoramaProgress = panoramaEngine.append(pixelBuffer: buffer, yaw: levelMonitor.yaw)
                if panoramaProgress.fraction >= 1 { finishPanorama() }
            }
        }
    }

    private func finishPanorama() {
        guard isPanoramaCapturing else { return }
        panoramaTimer?.invalidate()
        panoramaTimer = nil
        isPanoramaCapturing = false
        isBusy = true
        Task { [weak self] in
            guard let self else { return }
            do {
                let data = try panoramaEngine.finish()
                let result = try await captureService.saveProcessedPhoto(
                    data,
                    mode: .pano,
                    metadata: [
                        "pipeline": "shotguide_panorama_v1",
                        "guideComposited": "false"
                    ]
                )
                recentResult = result
                recentThumbnail = UIImage(data: data)
                photoLibrarySync.refresh()
            } catch {
                publishError(error)
            }
            panoramaProgress = .zero
            isBusy = false
        }
    }

    private func cancelPanorama() {
        panoramaTimer?.invalidate()
        panoramaTimer = nil
        panoramaEngine.cancel()
        isPanoramaCapturing = false
        panoramaProgress = .zero
    }

    private func recordQualitySampleIfEnabled() {
        guard qualityLabEnabled, let pixelBuffer = sensorDriver.currentPixelBuffer() else { return }
        let frames = sensorDriver.recentPixelBuffers()
        Task { [weak self] in
            guard let self else { return }
            do {
                let options = processingOptions
                if let burst = await burstMerger.merge(pixelBuffers: frames), burst.decision.accepted {
                    let decision = CameraQualityPolicy.decision(requested: options.quality)
                    let metadata = FrameProcessingMetadata(
                        inputWidth: CVPixelBufferGetWidth(pixelBuffer),
                        inputHeight: CVPixelBufferGetHeight(pixelBuffer),
                        decision: decision,
                        appliedFeatures: ["shotguide_multiframe_registration", "shotguide_multiframe_average"],
                        portraitDepthApplied: false,
                        pipeline: .shotGuideBurst
                    )
                    let mergedResult = FrameProcessingResult(image: burst.image, metadata: metadata)
                    try qualityLab.record(original: pixelBuffer, processed: mergedResult)
                } else {
                    let result = try frameProcessor.process(
                        pixelBuffer: pixelBuffer,
                        options: options
                    )
                    try qualityLab.record(original: pixelBuffer, processed: result)
                }
            } catch {
                publishError(error)
            }
        }
    }

    private func updateAccessState(from error: Error) {
        hasActiveCaptureSession = false
        switch error {
        case CaptureError.cameraRestricted:
            accessState = .restricted
        case CaptureError.cameraDenied:
            accessState = .denied
        default:
            accessState = .unavailable
            publishError(error)
        }
    }

    private func publishError(_ error: Error) {
        let description = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        CameraDiagnostics.shared.record(error: error, event: "camera_error_presented", fields: [
            "mode": settings.mode.rawValue,
            "position": settings.position.rawValue,
            "access_state": String(describing: accessState)
        ])
        let diagnosticID = String(CameraDiagnostics.shared.sessionIdentifier.prefix(8))
        lastError = "\(description)\n진단 ID: \(diagnosticID)"
    }

    private func publishDiagnosticsStatus(_ message: String) {
        diagnosticsExportStatus = message
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard let self, diagnosticsExportStatus == message else { return }
            diagnosticsExportStatus = nil
        }
    }

    private func monitorDiagnosticsUpload(at url: URL) {
        Task.detached(priority: .utility) {
            for delay in [1, 6, 13] {
                try? await Task.sleep(for: .seconds(delay))
                let status = ShotGuideDiagnosticsICloudExporter.uploadStatus(at: url)
                CameraDiagnostics.shared.record("diagnostics_icloud_upload_status", fields: [
                    "filename": url.lastPathComponent,
                    "is_ubiquitous": String(status.isUbiquitousItem),
                    "is_uploading": String(status.isUploading),
                    "is_uploaded": String(status.isUploaded),
                    "error": status.errorDescription ?? "none"
                ])
            }
        }
    }

    private func updateSystemCameraContext() {
        let context = ShotGuideCameraContext(
            cameraPosition: settings.position.rawValue,
            mode: settings.mode.rawValue
        )
        Task {
            try? await ShotGuideCameraCaptureIntent.updateAppContext(context)
        }
    }

    private func observeSessionNotifications() {
        let notifications = NotificationCenter.default
        sessionObservers = [
            notifications.addObserver(
                forName: AVCaptureSession.wasInterruptedNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                Task { @MainActor [weak self] in
                    let reason = (notification.userInfo?[AVCaptureSessionInterruptionReasonKey] as? NSNumber)?
                        .stringValue ?? "unknown"
                    CameraDiagnostics.shared.record("capture_session_interrupted", fields: [
                        "session": self?.sessionName(for: notification.object) ?? "unknown",
                        "reason": reason
                    ])
                }
            },
            notifications.addObserver(
                forName: AVCaptureSession.interruptionEndedNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                Task { @MainActor [weak self] in
                    CameraDiagnostics.shared.record("capture_session_interruption_ended", fields: [
                        "session": self?.sessionName(for: notification.object) ?? "unknown"
                    ])
                }
            },
            notifications.addObserver(
                forName: AVCaptureSession.runtimeErrorNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                Task { @MainActor [weak self] in
                    var fields = [
                        "session": self?.sessionName(for: notification.object) ?? "unknown"
                    ]
                    if let error = notification.userInfo?[AVCaptureSessionErrorKey] as? Error {
                        fields["error"] = error.localizedDescription
                        self?.publishError(error)
                    }
                    CameraDiagnostics.shared.record("capture_session_runtime_error", fields: fields)
                    guard let self,
                          self.isLifecycleActive,
                          !self.isRecording,
                          self.isCurrentSession(notification.object) else { return }
                    self.hasActiveCaptureSession = false
                    self.accessState = .checking
                    self.startCapture()
                }
            },
            notifications.addObserver(
                forName: UIDevice.orientationDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.updateVideoRotation() }
            }
        ]
    }

    private func sessionName(for object: Any?) -> String {
        if let session = object as? AVCaptureSession {
            if session === dualPreviewSession { return "multicam" }
            if session === previewSession { return "single" }
        }
        return "unknown"
    }

    private func isCurrentSession(_ object: Any?) -> Bool {
        guard let session = object as? AVCaptureSession else { return false }
        return settings.mode.usesMultiCamSession
            ? session === dualPreviewSession
            : session === previewSession
    }

    private func updateVideoRotation() {
        let orientation = effectiveDeviceOrientation()
        let angle: CGFloat
        switch orientation {
        case .landscapeLeft: angle = 0
        case .landscapeRight: angle = 180
        case .portraitUpsideDown: angle = 270
        default: angle = 90
        }
        videoRotationAngle = angle
        CameraDiagnostics.shared.record("camera_orientation_applied", fields: [
            "orientation": String(orientation.rawValue),
            "rotation_angle": String(describing: angle)
        ])
        Task {
            await captureService.setVideoRotationAngle(angle)
            await multiCamService.setRecordingRotationAngle(angle)
        }
    }

    private func effectiveDeviceOrientation() -> UIDeviceOrientation {
        let orientation = UIDevice.current.orientation
        switch orientation {
        case .portrait, .portraitUpsideDown, .landscapeLeft, .landscapeRight:
            lastValidDeviceOrientation = orientation
        default:
            break
        }
        return lastValidDeviceOrientation
    }

    private static func authorizationName(_ status: AVAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: return "not_determined"
        case .restricted: return "restricted"
        case .denied: return "denied"
        case .authorized: return "authorized"
        @unknown default: return "unknown"
        }
    }

    private static func videoThumbnail(at url: URL) async -> UIImage? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let asset = AVURLAsset(url: url)
        guard let videoTrack = try? await asset.loadTracks(withMediaType: .video),
              !videoTrack.isEmpty else { return nil }
        let duration = try? await asset.load(.duration)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 512, height: 512)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero

        // The first sample of a just-finalized movie can have no decodable
        // image yet. Request a frame shortly after the start, then fall back
        // to the first frame for very short clips.
        let previewSeconds = duration.flatMap { $0.isNumeric ? min(max($0.seconds * 0.1, 0.05), 0.5) : nil } ?? 0
        let previewTime = CMTime(seconds: previewSeconds, preferredTimescale: 600)
        var result = try? await generator.image(at: previewTime)
        if result == nil {
            result = try? await generator.image(at: .zero)
        }
        guard let result else { return nil }
        return UIImage(cgImage: result.image)
    }

    private static func loadSettings(defaults: UserDefaults = .standard) -> CaptureSettings {
        var settings = CaptureSettings.default
        if let mode = defaults.string(forKey: "camera.mode").flatMap(CameraMode.init(rawValue:)) {
            settings.mode = mode
        }
        if let position = defaults.string(forKey: "camera.position").flatMap(CameraLensPosition.init(rawValue:)) {
            settings.position = position
        }
        settings.gridEnabled = defaults.object(forKey: "camera.grid") as? Bool ?? settings.gridEnabled
        settings.levelEnabled = defaults.object(forKey: "camera.level") as? Bool ?? settings.levelEnabled
        settings.hdrEnabled = defaults.object(forKey: "camera.hdr") as? Bool ?? settings.hdrEnabled
        settings.livePhotoEnabled = defaults.object(forKey: "camera.livePhoto") as? Bool ?? settings.livePhotoEnabled
        settings.mirrorFrontCamera = defaults.object(forKey: "camera.mirrorFront") as? Bool ?? settings.mirrorFrontCamera
        settings.focusExposureLocked = defaults.object(forKey: "camera.focusExposureLocked") as? Bool ?? settings.focusExposureLocked
        settings.autoMacroEnabled = defaults.object(forKey: "camera.autoMacro") as? Bool ?? settings.autoMacroEnabled
        settings.simulatedAperture = (defaults.object(forKey: "camera.cinematic.aperture") as? NSNumber)?.floatValue
            ?? settings.simulatedAperture
        if let focusBehavior = defaults.string(forKey: "camera.cinematic.focusBehavior")
            .flatMap(CaptureCinematicFocusBehavior.init(rawValue:)) {
            settings.cinematicFocusBehavior = focusBehavior
        }
        if let exposureMode = defaults.string(forKey: "camera.pro.exposureMode")
            .flatMap(CaptureExposureControlMode.init(rawValue:)) {
            settings.exposureControlMode = exposureMode
        }
        settings.manualISO = (defaults.object(forKey: "camera.pro.iso") as? NSNumber)?.floatValue
            ?? settings.manualISO
        settings.manualExposureDurationSeconds = (defaults.object(forKey: "camera.pro.shutter") as? NSNumber)?.doubleValue
            ?? settings.manualExposureDurationSeconds
        if let focusMode = defaults.string(forKey: "camera.pro.focusMode")
            .flatMap(CaptureFocusControlMode.init(rawValue:)) {
            settings.focusControlMode = focusMode
        }
        settings.manualFocusPosition = (defaults.object(forKey: "camera.pro.focusPosition") as? NSNumber)?.floatValue
            ?? settings.manualFocusPosition
        if let whiteBalanceMode = defaults.string(forKey: "camera.pro.whiteBalanceMode")
            .flatMap(CaptureWhiteBalanceControlMode.init(rawValue:)) {
            settings.whiteBalanceControlMode = whiteBalanceMode
        }
        settings.whiteBalanceTemperature = (defaults.object(forKey: "camera.pro.temperature") as? NSNumber)?.floatValue
            ?? settings.whiteBalanceTemperature
        settings.whiteBalanceTint = (defaults.object(forKey: "camera.pro.tint") as? NSNumber)?.floatValue
            ?? settings.whiteBalanceTint
        settings.histogramEnabled = defaults.object(forKey: "camera.pro.histogram") as? Bool
            ?? settings.histogramEnabled
        settings.zebraEnabled = defaults.object(forKey: "camera.pro.zebra") as? Bool
            ?? settings.zebraEnabled
        settings.focusPeakingEnabled = defaults.object(forKey: "camera.pro.focusPeaking") as? Bool
            ?? settings.focusPeakingEnabled
        return settings
    }

    private static func saveSettings(_ settings: CaptureSettings, defaults: UserDefaults = .standard) {
        defaults.set(settings.mode.rawValue, forKey: "camera.mode")
        defaults.set(settings.position.rawValue, forKey: "camera.position")
        defaults.set(settings.gridEnabled, forKey: "camera.grid")
        defaults.set(settings.levelEnabled, forKey: "camera.level")
        defaults.set(settings.hdrEnabled, forKey: "camera.hdr")
        defaults.set(settings.livePhotoEnabled, forKey: "camera.livePhoto")
        defaults.set(settings.mirrorFrontCamera, forKey: "camera.mirrorFront")
        defaults.set(settings.focusExposureLocked, forKey: "camera.focusExposureLocked")
        defaults.set(settings.autoMacroEnabled, forKey: "camera.autoMacro")
        defaults.set(settings.simulatedAperture, forKey: "camera.cinematic.aperture")
        defaults.set(settings.cinematicFocusBehavior.rawValue, forKey: "camera.cinematic.focusBehavior")
        defaults.set(settings.exposureControlMode.rawValue, forKey: "camera.pro.exposureMode")
        defaults.set(settings.manualISO, forKey: "camera.pro.iso")
        defaults.set(settings.manualExposureDurationSeconds, forKey: "camera.pro.shutter")
        defaults.set(settings.focusControlMode.rawValue, forKey: "camera.pro.focusMode")
        defaults.set(settings.manualFocusPosition, forKey: "camera.pro.focusPosition")
        defaults.set(settings.whiteBalanceControlMode.rawValue, forKey: "camera.pro.whiteBalanceMode")
        defaults.set(settings.whiteBalanceTemperature, forKey: "camera.pro.temperature")
        defaults.set(settings.whiteBalanceTint, forKey: "camera.pro.tint")
        defaults.set(settings.histogramEnabled, forKey: "camera.pro.histogram")
        defaults.set(settings.zebraEnabled, forKey: "camera.pro.zebra")
        defaults.set(settings.focusPeakingEnabled, forKey: "camera.pro.focusPeaking")
    }

    private static func loadDualPreviewConfiguration(
        defaults: UserDefaults = .standard
    ) -> MultiCamPreviewConfiguration {
        guard let data = defaults.data(forKey: "camera.multicam.previewConfiguration"),
              let configuration = try? JSONDecoder().decode(
                MultiCamPreviewConfiguration.self,
                from: data
              ) else { return .backMain }
        return configuration
    }

    private static func saveDualPreviewConfiguration(
        _ configuration: MultiCamPreviewConfiguration,
        defaults: UserDefaults = .standard
    ) {
        guard let data = try? JSONEncoder().encode(configuration) else { return }
        defaults.set(data, forKey: "camera.multicam.previewConfiguration")
    }

    private static func loadDualAspectPreviewConfiguration(
        defaults: UserDefaults = .standard
    ) -> DualAspectPreviewConfiguration {
        guard let data = defaults.data(forKey: "camera.dualAspect.previewConfiguration"),
              let configuration = try? JSONDecoder().decode(
                DualAspectPreviewConfiguration.self,
                from: data
              ) else { return DualAspectPreviewConfiguration() }
        return configuration
    }

    private static func saveDualAspectPreviewConfiguration(
        _ configuration: DualAspectPreviewConfiguration,
        defaults: UserDefaults = .standard
    ) {
        guard let data = try? JSONEncoder().encode(configuration) else { return }
        defaults.set(data, forKey: "camera.dualAspect.previewConfiguration")
    }

#if targetEnvironment(simulator)
    private static var simulatorDemoCapability: CaptureCapability {
        var capability = CaptureCapability()
        capability.lenses = [
            CameraLens(
                id: "demo-back",
                position: .back,
                kind: .triple,
                localizedName: "Back Camera",
                minimumZoomFactor: 0.5,
                maximumZoomFactor: 10,
                supportsFlash: true,
                supportsTorch: true,
                supportsDepth: true,
                isVirtualDevice: true
            ),
            CameraLens(
                id: "demo-front",
                position: .front,
                kind: .trueDepth,
                localizedName: "Front Camera",
                supportsDepth: true
            )
        ]
        capability.hasBackCamera = true
        capability.hasFrontCamera = true
        capability.supportsDepth = true
        capability.supportsRAW = true
        capability.supportsLivePhoto = true
        capability.supportsHDR = true
        capability.supportsSlowMotion = true
        capability.supportsCinematic = true
        capability.cinematicMinimumAperture = 1.4
        capability.cinematicMaximumAperture = 16
        capability.cinematicDefaultAperture = 4.5
        capability.cinematicMinimumZoomFactor = 1
        capability.cinematicMaximumZoomFactor = 3
        capability.cinematicMinimumFrameRate = 24
        capability.cinematicMaximumFrameRate = 30
        capability.minimumISO = 25
        capability.maximumISO = 3_200
        capability.minimumExposureDurationSeconds = 1.0 / 12_000.0
        capability.maximumExposureDurationSeconds = 1
        capability.maximumWhiteBalanceGain = 8
        capability.supportsManualExposure = true
        capability.supportsManualFocus = true
        capability.supportsManualWhiteBalance = true
        capability.supportsDualCapture = true
        capability.supportsDualAspect = true
        capability.supportsCreator = true
        capability.supportsPano = true
        capability.supportsCameraControls = true
        capability.supportsTorch = true
        capability.supportsFlash = true
        capability.supportsVideoStabilization = true
        capability.supportsAudio = true
        capability.supportsPauseResume = true
        capability.supportsPhotoDuringRecording = true
        capability.supportsBurst = true
        capability.supportsQuickTake = true
        capability.supportsAEAFLock = true
        capability.supportsAutoMacro = true
        capability.zoomPresets = [0.5, 1, 2, 3].map(CameraZoomPreset.init(factor:))
        capability.supportedPhotoResolutions = CapturePhotoResolution.allCases
        capability.supportedVideoCodecs = [.h264, .hevc]
        return capability
    }
#endif
}

private extension Array where Element == CameraMode {
    mutating func insert(_ element: CameraMode, after anchor: CameraMode) {
        guard let index = firstIndex(of: anchor) else {
            append(element)
            return
        }
        insert(element, at: index + 1)
    }
}

/// Keeps the camera's recent thumbnail synchronized with the device Photos
/// library without changing the capture service's save path.
private final class RecentPhotoLibrarySync: NSObject, PHPhotoLibraryChangeObserver {
    private let imageManager = PHCachingImageManager()
    private let thumbnailCache = NSCache<NSString, UIImage>()
    private var refreshTask: Task<Void, Never>?
    private var latestAssetIdentifier: String?

    var onThumbnail: (@MainActor (UIImage?) -> Void)?

    func start() {
        PHPhotoLibrary.shared().register(self)
        refresh()
    }

    func stop() {
        refreshTask?.cancel()
        refreshTask = nil
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
    }

    func refresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            guard let self, await requestReadAuthorization() else { return }
            await loadLatestThumbnail()
        }
    }

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor [weak self] in
            self?.refresh()
        }
    }

    private func requestReadAuthorization() async -> Bool {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if current == .authorized || current == .limited { return true }
        guard current == .notDetermined else { return false }
        let status = await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                continuation.resume(returning: status)
            }
        }
        return status == .authorized || status == .limited
    }

    private func loadLatestThumbnail() async {
        let options = PHFetchOptions()
        options.fetchLimit = 1
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(
            format: "mediaType == %d OR mediaType == %d",
            PHAssetMediaType.image.rawValue,
            PHAssetMediaType.video.rawValue
        )

        let assets = PHAsset.fetchAssets(with: options)
        guard let asset = assets.firstObject else { return }
        if latestAssetIdentifier == asset.localIdentifier { return }

        if let cached = thumbnailCache.object(forKey: asset.localIdentifier as NSString) {
            publish(cached, for: asset.localIdentifier)
            return
        }

        let requestOptions = PHImageRequestOptions()
        requestOptions.deliveryMode = .highQualityFormat
        requestOptions.resizeMode = .fast
        requestOptions.isNetworkAccessAllowed = true
        requestOptions.isSynchronous = false
        imageManager.requestImage(
            for: asset,
            targetSize: CGSize(width: 144, height: 144),
            contentMode: .aspectFill,
            options: requestOptions
        ) { [weak self] image, info in
            guard let image,
                  (info?[PHImageCancelledKey] as? Bool) != true,
                  info?[PHImageErrorKey] == nil else { return }
            Task { @MainActor [weak self] in
                self?.publish(image, for: asset.localIdentifier)
            }
        }
    }

    private func publish(_ image: UIImage, for identifier: String) {
        latestAssetIdentifier = identifier
        thumbnailCache.setObject(image, forKey: identifier as NSString)
        let callback = onThumbnail
        Task { @MainActor in
            callback?(image)
        }
    }

}

@MainActor
final class CameraLevelMonitor: ObservableObject {
    @Published private(set) var angle: Angle = .zero
    @Published private(set) var yaw: Double = 0
    @Published private(set) var isAvailable = false

    private let motionManager = CMMotionManager()

    func start() {
        guard motionManager.isDeviceMotionAvailable, !motionManager.isDeviceMotionActive else { return }
        isAvailable = true
        motionManager.deviceMotionUpdateInterval = 1.0 / 30.0
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let gravity = motion?.gravity else { return }
            self?.angle = .radians(atan2(gravity.x, -gravity.y))
            self?.yaw = motion?.attitude.yaw ?? 0
        }
    }

    func stop() {
        motionManager.stopDeviceMotionUpdates()
        isAvailable = false
    }
}
