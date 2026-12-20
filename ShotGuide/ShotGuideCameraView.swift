import AVFoundation
import AVKit
import CameraCore
import enum CameraCore.HorizonLeveling
import enum CameraCore.CameraMode
import enum CameraCore.CameraPhysicalOrientation
import struct CameraCore.CameraSourceToDisplayTransform
import enum CameraCore.MultiCameraRole
import enum CameraCore.HorizonLockMode
import struct CameraCore.OverlayNormalizedPoint
import struct CameraCore.OverlayVectorColor
import struct CameraCore.OverlayVectorDocument
import struct CameraCore.OverlayVectorPath
import enum CameraCore.OverlayVectorPathKind
import CameraOverlayKit
import CameraModesKit
import VideoModes
import MultiCameraModes
import enum MultiPhotoModeRuntime.MultiPhotoProductionResultPolicy
import CameraUI
import CoreImage
import CoreLocation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

func preferredSensorVideoFrameRate(
    selectedResolution: CaptureVideoResolution,
    currentResolution: CaptureVideoResolution,
    currentFrameRate: Double,
    options: [DualCaptureVideoOption]
) -> Double {
    let rates = options
        .filter { VideoModeSelectionPolicy.sameRaster($0.width, $0.height,
            as: selectedResolution.width, selectedResolution.height) }
        .map(\.frameRate)
    guard let maximumRate = rates.max() else { return currentFrameRate }
    return VideoModeSelectionPolicy.sameRaster(selectedResolution.width, selectedResolution.height,
        as: currentResolution.width, currentResolution.height) && rates.contains(currentFrameRate)
        ? currentFrameRate
        : maximumRate
}

/// Keeps the controller's one-per-screen lifetime (`@StateObject` evaluates its
/// initializer once) while SwiftUI observes the @Observable controller per
/// property instead of invalidating the whole screen on any change.
@MainActor
final class CameraControllerOwner: ObservableObject {
    let camera = CameraCaptureController()
}

/// ShotGuide's camera surface. Framing guides and camera aids are preview-only;
/// captured photo and movie resources come directly from AVFoundation.
struct GuideEditorView: View, RideHUDLayoutExportProviding {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var cameraOwner = CameraControllerOwner()
    var camera: CameraCaptureController { cameraOwner.camera }
    @ObservedObject private var actionCaptureRequest = ActionCaptureRequest.shared
    let store: GuideStore
    let overlayGridStore: OverlayGridStore
    let overlayGridPhotoStore: OverlayGridPhotoStore

    @State var document: GuideDocument
    @State var overlayGridLibrary: OverlayGridLibrary
    @State var overlayGridPhotoLibrary: OverlayGridPhotoLibrary
    @State var activeOverlayPhoto: CGImage?
    @State var editingOverlayPhoto: CGImage?
    @State var overlayGridPhotoImportTask: Task<Void, Never>?
    @State var editingOverlayGridSlot: CameraOverlayGridSlot?
    /// GRIDINVIEW1112: the grid menu's open state; this view never reads it, `CameraGridMenuLift` does.
    @State var gridMenu = CameraGridMenuState()
    /// OVLSHOW1029: the editor's Show checkbox; mirrors whether the edited slot is active.
    @State var editingOverlayShown = true
    /// OVLTAPOUT1112: the editor was opened by touching a grid line on the preview.
    @State var overlayEditorOpenedFromPreview = false
    @State var overlayGridLoadError: String?
    @State var overlayGridPhotoLoadError: String?
    @State var showingRecentCapture = false
    @State var albumCameraRelease: Task<Void, Never>?
    @State var controlsExpanded = false
    @State var focusPoint: CGPoint?
    @State var focusClearTask: Task<Void, Never>?
    @StateObject var previewCustomization = CameraPreviewCustomization()
    @State var showingCreatorSettings = false
    @State var showingLUTPicker = false
    // CALIB1101: the BOKKI Chart calibration card over the live preview.
    @State var showingCalibration = false
    @StateObject private var calibrationRunner = CameraCalibrationRunner()
    @State var showingResourceStatus = false
    @State var isRideHUDEditing = false
    @State var rideHUDSelectedWidget: RideHUDWidgetID?
    @State var rideHUDDragOrigin: CGPoint?
    @State var rideHUDSize: CGSize = .zero
    @State var rideHUDScaleOrigin: Double?
    @State var isWaveformEditing = false
    @State var dockedAudioWidgetWidth: CGFloat = CameraUIControlMetrics.dockedPortraitAudioWidgetWidth
    @State var creatorPromptEditing = false
    @State var creatorEditorFocused = false
    @State var creatorPromptPresentationOverride: CreatorPromptPresentation?
    @State private var creatorPromptDimmingOverride: Double?
    @State var creatorPromptImporting = false
    @State var keyboardVisibleTop: CGFloat?
    @State var rideHUDLayout: RideHUDLayoutSnapshot
    @State var keyboardHeight: CGFloat = 0
    @State var uiScreenInstanceID = UUID()
    @State var sceneInterfaceOrientation = CameraInterfaceOrientation.portrait
    @State var dualAspectMenuLayout: DualAspectPreviewLayout?
    @State var dualMenuFrames: [MultiCamPreviewPane: CGRect] = [:]
    @State var dualHUDVideoFrames: [MultiCamPreviewPane: CGRect] = [:]
    @State var singleMenuFrame: CGRect = .zero
    @State var singleLensStripFrame: CGRect = .zero
    @State private var levelRollTick: UInt64 = 0
    // TOPCLR1025: measured top chrome; the single preview is laid out below it.
    @State var singleTopBarFrame: CGRect = .zero
    @State var multiPreviewOrigin: CGPoint = .zero
    @State var multiPhotoRoleOrder = MultiPhotoProductionResultPolicy.allowedRoles
    @State var showingMultiPhotoCustomMenu = false
    @State var presentedSensorMenuID: String?
    @State var sensorMenuPages: [String: SensorPreviewMenuPage] = [:]
    /// LEVVIEW1031: shared by every mode; true shows the saved crop magnified, false the whole tilted frame.
    @AppStorage(HorizonLevelView.storageKey) var horizonLevelViewCropped = false
    @AppStorage("shotguide.creator.script") var creatorScript = ""
    @AppStorage("shotguide.creator.fontSize") var creatorFontSize = 30.0
    // PRMKAR1003: Studio's Korean TXT default is 6 characters/second. Keep the old points/sec preference untouched.
    @AppStorage("shotguide.creator.secondsPerCharacter") var creatorSecondsPerCharacter = TeleprompterCadence.defaultSecondsPerCharacter
    @AppStorage("shotguide.creator.opacity") var creatorOpacity = 0.82
    // VOICEFOLLOW1116: while recording, the prompter follows the speaker (on-device, iPhone language).
    @AppStorage("shotguide.creator.followsVoice") var creatorFollowsVoice = true
    @AppStorage("shotguide.creator.prompt.presentation") var creatorPromptPresentationRawValue = ""
    @AppStorage("shotguide.creator.prompt.dimming") private var creatorPromptDimming = 0.5
    // Overlay prompt frame: press and hold the prompt to move/resize it (replaces the old layout menu).
    @AppStorage("shotguide.creator.prompt.overlayFrame") var creatorOverlayFrameRawValue = ""
    @State var creatorOverlayFrameOverride: CameraOverlayKit.NormalizedRect?
    @State var creatorPromptFrameEditing = false
    @AppStorage("camera.subWidget.offsetX") private var subWidgetOffsetX = 0.0
    @AppStorage("camera.subWidget.offsetY") private var subWidgetOffsetY = 0.0
    /// WGPOS1101 (user): landscape keeps its own last position; the keys above stay portrait's. The
    /// offset is in screen space and the widget docks to the phone's top edge, which is on opposite
    /// sides in the two landscape directions, so each direction has its own pair.
    @AppStorage("camera.subWidget.landscapeLeft.offsetX") private var subWidgetLandscapeLeftOffsetX = 0.0
    @AppStorage("camera.subWidget.landscapeLeft.offsetY") private var subWidgetLandscapeLeftOffsetY = 0.0
    @AppStorage("camera.subWidget.landscapeRight.offsetX") private var subWidgetLandscapeRightOffsetX = 0.0
    @AppStorage("camera.subWidget.landscapeRight.offsetY") private var subWidgetLandscapeRightOffsetY = 0.0
    @GestureState private var subWidgetDrag: CGSize = .zero
    @State var subWidgetMoved = false
    @State var showingVideoPrompterMenu = false
    @State var subWidgetBaseFrame: CGRect = .zero
    /// IPADMAC1206: the camera screen's full size (safe areas included), measured by the camera surface.
    @State var cameraSurfaceSize: CGSize = .zero
    @AppStorage("camera.rideHUD.normalizedX") var rideHUDNormalizedX = 0.70
    @AppStorage("camera.rideHUD.normalizedY") var rideHUDNormalizedY = 0.40
    @AppStorage("camera.rideHUD.scale") var rideHUDScale = 1.0
    @AppStorage("camera.rideHUD.opacity") var rideHUDOpacity = 1.0
    @AppStorage("camera.rideHUD.map.normalizedX") var rideHUDMapNormalizedX = 0.5
    @AppStorage("camera.rideHUD.map.normalizedY") var rideHUDMapNormalizedY = 0.65
    @AppStorage("camera.rideHUD.map.scale") var rideHUDMapScale = 1.0
    @AppStorage("camera.rideHUD.map.customized") var rideHUDMapCustomized = false

    init() {
        let arguments = ProcessInfo.processInfo.arguments
        if LaunchArguments.contains(arguments, .uiTestResetRideHUDLayout),
           CameraCaptureController.shouldPersistCapturePreferences(arguments: arguments) {
            let defaults = UserDefaults.standard
            defaults.removeObject(forKey: RideHUDLayoutSnapshot.persistenceKey)
            defaults.removeObject(forKey: "camera.rideHUD.map.normalizedX")
            defaults.removeObject(forKey: "camera.rideHUD.map.normalizedY")
            defaults.removeObject(forKey: "camera.rideHUD.map.scale")
            defaults.removeObject(forKey: "camera.rideHUD.map.customized")
        }
        let store = UserDefaultsGuideStore()
        let overlayGridStore = OverlayGridStore()
        let overlayGridPhotoStore = OverlayGridPhotoStore()
        var overlayGridLibrary = OverlayGridLibrary.empty
        var overlayGridPhotoLibrary = OverlayGridPhotoLibrary.empty
        var overlayGridLoadError: String?
        var overlayGridPhotoLoadError: String?
        do {
            if LaunchArguments.contains(arguments, .uiTestResetOverlayGrid) {
                try overlayGridStore.reset()
            }
            overlayGridLibrary = try overlayGridStore.load()
        } catch {
            overlayGridLoadError = error.localizedDescription
        }
        do {
            if LaunchArguments.contains(arguments, .uiTestResetOverlayGrid) {
                try overlayGridPhotoStore.reset()
            }
            overlayGridPhotoLibrary = try overlayGridPhotoStore.load()
            if let slot = Self.overlayPhotoFixtureSlot(arguments: arguments) {
                overlayGridPhotoLibrary = try overlayGridPhotoStore.replace(
                    Self.overlayPhotoFixtureData(),
                    in: slot,
                    library: overlayGridPhotoLibrary
                )
            }
        } catch {
            overlayGridPhotoLoadError = error.localizedDescription
        }
        self.store = store
        self.overlayGridStore = overlayGridStore
        self.overlayGridPhotoStore = overlayGridPhotoStore
        _document = State(initialValue: (try? store.load().first) ?? GuideDocument(name: "Guide 01"))
        _overlayGridLibrary = State(initialValue: overlayGridLibrary)
        _overlayGridPhotoLibrary = State(initialValue: overlayGridPhotoLibrary)
        _activeOverlayPhoto = State(initialValue: nil)
        _overlayGridPhotoImportTask = State(initialValue: nil)
        let testOverlayGridSlot = LaunchArguments.index(in: arguments, .uiTestOpenOverlayGridSlot).flatMap {
            arguments.indices.contains($0 + 1) ? Int(arguments[$0 + 1]) : nil
        }.flatMap(CameraOverlayGridSlot.init(rawValue:))
        _editingOverlayGridSlot = State(initialValue: testOverlayGridSlot)
        _editingOverlayPhoto = State(initialValue: testOverlayGridSlot.flatMap { slot in
            overlayGridPhotoStore.previewImage(for: slot, library: overlayGridPhotoLibrary)
        })
        _overlayGridLoadError = State(initialValue: overlayGridLoadError)
        _overlayGridPhotoLoadError = State(initialValue: overlayGridPhotoLoadError)
        // MAPNEO1002: preview fixtures reset only their in-memory layout.
        let hudFixture = LaunchArguments.index(in: arguments, .uiTestRideHUDLayoutJSON).flatMap { index in
            arguments.indices.contains(index + 1)
                ? try? JSONDecoder().decode(RideHUDLayoutSnapshot.self, from: Data(arguments[index + 1].utf8)) : nil
        }
        _rideHUDLayout = State(initialValue: hudFixture ?? (LaunchArguments.contains(arguments, .uiTestResetRideHUDLayout)
            ? .dashboardDefault : RideHUDLayoutSnapshot.load()))
        _controlsExpanded = State(
            initialValue: LaunchArguments.contains(arguments, .controlsExpanded)
        )
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        // GLOW1114: the look picker opens with the Light panel for a screenshot without a tap.
        _showingLUTPicker = State(initialValue: LaunchArguments.contains(arguments, .uiTestLightPanel))
        // UIPOL1016A: lets a device screenshot verify the status panel without UI automation.
        _showingResourceStatus = State(
            initialValue: LaunchArguments.contains(arguments, .uiTestShowResourceStatus)
        )
        // CREPRM1017A: open the overlay prompt frame editor for a screenshot without a long press.
        _creatorPromptFrameEditing = State(
            initialValue: LaunchArguments.contains(arguments, .uiTestCreatorPromptFrameEditing)
        )
        #endif
    }

    var body: some View {
        let _ = camera.orientationApplicationRevision
        let _ = levelRollTick
        cameraSurface
            // PRMKBD1121 (user: leaving the prompt editor re-lays out the screen slowly): SwiftUI shrank the
            // whole camera surface for the keyboard (height 734 > 440 > 384, then 712 > 734 on the way back,
            // four full relayouts of the preview per edit) while the layout already places the editor above
            // the keyboard itself (`keyboardHeight`, `keyboardVisibleTop`). The surface keeps its size.
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .onSweepCloseAll { handleSweepCloseAll() }   // MENUSWEEP1121, development builds only
            .cameraInViewMenuHost()   // POPINVIEW1112
            .background(.black)
            // HZFIX1029: re-render the leveled-output readouts as the roll changes (0.5° steps)
            // while Horizon is on in a still mode; the monitor's roll is not otherwise observed.
            .onReceive(camera.levelMonitor.$quantizedRollRadians) { _ in
                guard camera.settings.horizonLockMode.isEnabled, camera.settings.mode.isPhotoMode else { return }
                levelRollTick &+= 1
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { notification in
                updateKeyboardHeight(from: notification)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                keyboardHeight = 0
                keyboardVisibleTop = nil
                creatorPromptEditing = false
                creatorEditorFocused = false
                controlsExpanded = false
            }
            .task(id: actionCaptureRequest.id) {
                guard let request = actionCaptureRequest.id else { return }
                showingRecentCapture = false
                showingCreatorSettings = false
                controlsExpanded = false
                await camera.captureFromActionIntent(request)
            }
            .onAppear(perform: handleCameraAppear)
            .onDisappear(perform: handleCameraDisappear)
            .onChange(of: camera.settings.mode) { oldMode, newMode in
                handleCameraModeChange(oldMode, newMode)
            }
            .onChange(of: camera.activeCaptureGraph) { oldGraph, newGraph in
                recordCameraScreenEvent("camera_ui_graph_changed", fields: [
                    "old_graph": oldGraph.rawValue,
                    "new_graph": newGraph.rawValue
                ])
            }
            .onChange(of: controlsExpanded) { _, isPresented in
                recordCameraPresentation("controls", isPresented: isPresented)
            }
            .onChange(of: showingLUTPicker) { _, isPresented in
                recordCameraPresentation("lut_picker", isPresented: isPresented)
                if !isPresented { camera.setLightPanelOpen(false) }   // GLOW1114
            }
            .onChange(of: camera.isRecording) { _, recording in
                if recording { camera.setLightPanelOpen(false) }   // GLOW1114: nothing of the panel runs while recording
            }
            .onChange(of: showingCreatorSettings) { _, isPresented in
                recordCameraPresentation("creator_settings", isPresented: isPresented)
            }
            .onChange(of: showingRecentCapture) { _, isPresented in
                recordCameraPresentation("recent_capture", isPresented: isPresented)
            }
            .onChange(of: showingCalibration) { _, isPresented in
                recordCameraPresentation("calibration", isPresented: isPresented)
            }
            .onChange(of: showingResourceStatus) { _, isPresented in
                recordCameraPresentation("resource_status", isPresented: isPresented)
            }
            .onChange(of: camera.settings.mode) { _, _ in
                previewCustomization.reload()
                restoreMultiPhotoRoleOrder()
            }
            .onChange(of: multiPhotoRoleOrder) { _, roles in
                guard CameraCaptureController.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) else { return }
                UserDefaults.standard.set(roles.map(\.rawValue), forKey: "camera.multiPhoto.roleOrder")
            }
            .onChange(of: camera.lastError) { _, error in
                guard let error else { return }
                recordCameraScreenEvent("camera_ui_error_presented", fields: [
                    "error": error
                ])
            }
            .onChange(of: scenePhase) { _, phase in
                recordCameraScreenEvent("camera_ui_scene_phase_changed", fields: [
                    "phase": String(describing: phase)
                ])
                // UXOPT04: 화면이 비활성이면 편집 모드를 유지하지 않는다.
                if phase != .active { endWaveformEditing(reason: "scene_inactive") }
                switch phase {
                case .active:
                    // REVIEW1117-UI: the album and the full-screen reviews released the camera on
                    // purpose; their onDismiss resumes it. Returning to the app must not restart it behind them.
                    if !showingRecentCapture, camera.sensorRAWReview == nil, camera.portraitDepthReview == nil {
                        camera.resumePreview()
                    }
                case .background:
                    actionCaptureRequest.cancel()
                    camera.suspendForBackground()
                case .inactive:
                    camera.cancelPriorityProcessing()
                default:
                    break
                }
            }
            // UXOPT04: 편집 모드의 전제가 사라지면 자동 종료한다.
            // 남아 있으면 종료 버튼이 사라진 채 오버레이가 녹화 중 드래그된다.
            .onChange(of: supportsAudioWaveform) { _, supported in
                if !supported { endWaveformEditing(reason: "waveform_unsupported") }
            }
            .onChange(of: camera.settings.waveformEnabled) { _, enabled in
                if !enabled { endWaveformEditing(reason: "waveform_disabled") }
            }
            .onChange(of: camera.isRecording) { _, recording in
                if recording { endWaveformEditing(reason: "recording_started") }
            }
            .onChange(of: camera.settings.horizonLockMode.isEnabled, initial: true) { _, enabled in
                camera.levelMonitor.setViewfinderLeveling(enabled)   // BGMIN1101
            }
            .onChange(of: camera.expectedPhotoBakesEffects, initial: true) { _, _ in
                camera.syncPhotoBakesEffects()   // PHOTO48FIRST1126
            }
            .onChange(of: camera.levelMonitorNeeded) { _, _ in
                if camera.hasActiveCaptureSession { camera.syncLevelMonitor() }   // LITE1103
            }
            .fullScreenCover(isPresented: $showingRecentCapture, onDismiss: {
                albumCameraRelease?.cancel()
                albumCameraRelease = nil
                camera.resumePreview()
            }) {
                PhotoLibraryView(recentCapture: camera.recentResult, onVideoShown: releaseCameraForAlbum)
            }
            .fullScreenCover(isPresented: Binding(
                get: { camera.presentsScreenRecordingRecovery },
                set: { if !$0 { camera.dismissScreenRecordingRecovery() } }
            ), onDismiss: {
                camera.presentPendingScreenRecordingRecovery()
                camera.resumePreview()
            }) {
                if let recovery = camera.screenRecordingRecovery {
                    MultiCameraScreenRecoveryView(recovery: recovery,
                        onDone: { camera.dismissScreenRecordingRecovery(id: recovery.id) })
                        .id(recovery.id)
                        .onAppear(perform: camera.stop)
                }
            }
            #if SHOTGUIDE_RECORDING_ACCEPTANCE
            .task { await runDebugLaunchActions() }
            #endif
            .fullScreenCover(isPresented: sensorRAWReviewPresented, onDismiss: camera.resumePreview) {
                if let review = camera.sensorRAWReview {
                    SensorRAWReviewView(review: review, onDone: camera.dismissSensorRAWReview)
                        .onAppear(perform: camera.stop)
                }
            }
            .fullScreenCover(isPresented: Binding(
                get: { camera.portraitDepthReview != nil },
                set: { if !$0 { camera.dismissPortraitDepthReview() } }
            ), onDismiss: camera.resumePreview) {
                if let review = camera.portraitDepthReview {
                    PortraitDepthReviewView(review: review, onDone: camera.dismissPortraitDepthReview)
                        .id(review.id)
                        .onAppear(perform: camera.stop)
                }
            }
            .overlay { settingsPanelOverlay }
            .onAppear {
                if CameraBYOANavigation.pending { controlsExpanded = true }
            }
            .onReceive(NotificationCenter.default.publisher(for: CameraBYOANavigation.notification)) { _ in
                controlsExpanded = true
            }
            // CALIB1101: the card sits under the top bar so the shutter and modes stay free and
            // the middle of the preview stays visible for aiming at the Checker.
            .overlay(alignment: .top) {
                if showingCalibration {
                    CameraCalibrationPanel(camera: camera, runner: calibrationRunner) {
                        showingCalibration = false
                    }
                    .padding(.top, 120)
                }
            }
            .onChange(of: camera.calibrationQRToken) { _, token in
                guard let token else { return }
                camera.calibrationQRToken = nil
                // A QR still in view after a run must not start another one by itself.
                guard !showingCalibration || calibrationRunner.phase == .idle else { return }
                controlsExpanded = false
                closeSettingsPanels()
                showingCalibration = true
                calibrationRunner.start(camera: camera, token: token)
            }
            .alert("BOKKI CAM", isPresented: errorPresented) {
                Button(cameraUIString("camera.alert.ok"), role: .cancel) { camera.lastError = nil }
            } message: {
                Text(camera.lastError ?? "")
            }
            .alert("Device Status Warning", isPresented: thermalWarningPresented) {
                Button("OK", role: .cancel) { camera.dismissThermalWarning() }
            } message: {
                Text(camera.thermalWarningMessage ?? "")
            }
            // FINISH1105 (user): originals are saved; the finish runs only on a yes, with capture off.
            .alert("Finish This Video?", isPresented: Binding(
                get: { camera.takeFinishPrompt != nil },
                set: { _ in }
            )) {
                Button("Finish Now") { camera.finishTakeNow() }
                Button("Keep Originals", role: .cancel) { camera.keepOriginalsOnly() }
            } message: {
                Text("The originals are saved. Finishing applies your effects and uses the phone's full power, so the camera stays off until it's done. Connect a charger.")
            }
            .overlay {
                if camera.isFinishingTake {
                    ZStack {
                        Color.black.opacity(0.9).ignoresSafeArea()
                        VStack(spacing: 14) {
                            if let progress = camera.takeFinishProgress {
                                ProgressView(value: progress).frame(maxWidth: 240)
                            } else {
                                ProgressView()
                            }
                            Text("Finishing video").font(.headline)
                            Text("The camera is off until this is done. Connect a charger.")
                                .font(.footnote).multilineTextAlignment(.center)
                        }
                        .foregroundStyle(.white)
                        .padding(24)
                    }
                }
            }
    }

    var previewSurface: CameraPreviewSurface {
        CameraPreviewSurface.resolve(mode: camera.settings.mode,
                                     usesMultiCamSession: camera.settings.usesMultiCamSession,
                                     usesDegradedMultiPhotoPreview: camera.usesDegradedMultiPhotoPreview)
    }

    var nativePreviewReady: Bool {
        camera.hasActiveCaptureSession && !camera.isModeTransitioning
            && camera.activeCaptureGraph.rawValue == previewSurface.rawValue
    }

    var singleCameraPreviewRouteDecision: SingleCameraPreviewRouteDecision {
        let decision = SingleCameraPreviewRoutePolicy.resolve(
            mode: camera.settings.singleCameraMode,
            hasPreviewLUT: camera.activePreviewLUT != nil || camera.viewfinderLightEffect != nil,   // LIGHTVID1114
            hasRegionalLUT: camera.activeRegionalLUT != nil,
            horizonLockEnabled: camera.settings.horizonLockMode.isEnabled,
            portraitLightingEnabled: camera.settings.mode == .portrait
                && camera.settings.photoCodec != .raw && !camera.settings.livePhotoEnabled
                && camera.settings.portraitLightingEffect != .natural
                && camera.settings.portraitLightingIntensity > 0,
            stabilizedVideoPreviewEnabled: camera.settings.stabilizedSingleCameraPreviewEnabled
        )
        // If the processed renderer has failed, fall back to the native preview
        // layer so the surface is not a permanent black screen (HZBLK92301).
        if camera.lutPreviewRendererFailed, decision.route == .processedFrames {
            return decision.overriding(route: .nativePreview)
        }
        // APRALL2801: software depth-of-field needs the processed (Metal) preview
        // path to composite the background blur, so route through it whenever the
        // effect is active and the renderer is healthy.
        if !camera.lutPreviewRendererFailed,
           camera.activeSoftwareApertureFNumber != nil,
           decision.route != .processedFrames {
            return decision.overriding(route: .processedFrames)
        }
        return decision
    }

    // Automatic phone photo preview uses a fixed canvas: physical rotation of
    // the handset already turns that canvas. Do not counter-rotate both pixels
    // and the view. Explicit orientation locks retain their display mapping.
    var singlePreviewDisplayRotation: Double {
        if camera.settings.mode.isPhotoMode {
            return AppOrientationGate.fixesPortraitCanvas && camera.orientationLock == .automatic
                ? 0 : cameraContentRotationDegrees
        }
        guard (camera.settings.singleCameraMode == .video || camera.settings.mode == .cinematic),
              camera.settings.horizonLockMode.isEnabled,
              singleCameraPreviewRouteDecision.route == .processedFrames else {
            return 0
        }
        // HZLAND1101 (user: turning Horizon on in landscape spun the preview): since HZPREV1031 the
        // viewfinder gets the sensor frames, already on the portrait canvas like Photo's. The turn
        // below was for the old upright processed raster and rotated them a second time.
        if AppOrientationGate.fixesPortraitCanvas, camera.orientationLock == .automatic {
            return 0
        }
        if let locked = camera.horizonLockActivationOrientation {
            switch locked {
            case .portrait: return 0
            case .portraitUpsideDown: return 180
            case .landscapeLeft: return -90
            case .landscapeRight: return 90
            }
        }
        return cameraContentRotationDegrees
    }

    /// FILLW1027 follow-up: a frame that runs under the zoom rail (16:9 video, cinematic) put the
    /// settings button on top of the flip button. Keep the button inside the part of the preview
    /// that sits above the lens strip. Both frames are measured in the surface coordinate space.
    /// GRIDPLACE1112: the grid, its tap band and the editor follow the drawn single preview, which sits below the
    /// top bar rather than centred in the screen. Other surfaces keep the centred fit.
    var singlePreviewPlacement: CameraPreviewPlacement? {
        guard previewSurface == .single, !singleMenuFrame.isEmpty else { return nil }
        return CameraPreviewPlacement(frame: singleMenuFrame, coordinateSpace: SensorPreviewMenuLayout.coordinateSpace)
    }

    var singleMenuFrameAboveLensStrip: CGRect? {
        guard !singleLensStripFrame.isEmpty else { return nil }
        let maxY = singleLensStripFrame.minY - CameraSinglePreviewLayout.controlClearance
        guard maxY > singleMenuFrame.minY + CameraPreviewMenuPlacement.controlSize else { return nil }
        return CGRect(
            x: singleMenuFrame.minX, y: singleMenuFrame.minY,
            width: singleMenuFrame.width, height: min(singleMenuFrame.maxY, maxY) - singleMenuFrame.minY
        )
    }

    var singleSensorRole: MultiCameraRole {
        camera.activeSensorRole
    }

    var customPreviewKey: String {
        camera.settings.mode == .multiPhoto ? "photo" : (previewSurface == .dualAspect ? "aspect" : "multi")
    }

    var customPreviewFrames: [String: CGRect] {
        if previewSurface == .dualAspect, let layout = dualAspectMenuLayout {
            return ["vertical": layout.verticalFrame, "horizontal": layout.horizontalFrame]
        }
        return Dictionary(uniqueKeysWithValues: dualMenuFrames.map { ($0.key.rawValue, dualMenuFrame($0.value, pane: $0.key)) })
    }

    var supportsCustomPreviewLayout: Bool {
        camera.settings.mode != .creator && (camera.settings.usesMultiCamSession
            || camera.settings.mode == .dualAspect || camera.settings.mode == .multiPhoto)
    }

    var singleSensorPreviewRotation: CGFloat {
        camera.previewRotationAngle(for: singleSensorRole)
    }

    var videoSensorAppliedStatus: String? {
        guard camera.settings.mode == .video else { return nil }
        var notices: [String] = []
        if camera.settings.horizonLockMode.isEnabled,
           camera.settings.effectiveVideoStabilizationChoice != .off {
            // ACTMODE1024: Action cannot run with Horizon Lock; say what runs instead.
            if camera.settings.effectiveVideoStabilizationIntent == .action {
                notices.append("Action unavailable with Horizon Lock · Gyro stabilization active")
            } else {
                notices.append("Horizon Lock active · Hardware shake stabilization off")
            }
        } else if camera.settings.effectiveVideoStabilizationIntent == .action {
            notices.append("Action stabilization · Cropped field of view")
        }
        if camera.settings.videoCaptureFraming == .landscape {
            notices.append("Landscape crop · No upscale · Overrides sensor rotation")
        } else if camera.settings.usesUprightHorizonVideoRaster {
            notices.append("Upright Horizon preview · Overrides sensor rotation")
        }
        if let size = videoCaptureCropSize {
            notices.append("Saved: \(Int(size.width)) × \(Int(size.height))")
        }
        return notices.isEmpty ? nil : notices.joined(separator: "\n")
    }

    var cinematicCapableLensIDs: Set<String> {
        Set(camera.capability.formats.filter(\.supportsCinematicVideo).map(\.deviceID))
    }

    var analysisScopeKinds: [AnalysisScopeKind] {
        var kinds: [AnalysisScopeKind] = []
        if camera.settings.histogramEnabled { kinds.append(.histogram) }
        if camera.settings.waveformEnabled { kinds.append(.waveform) }
        if camera.settings.rgbParadeEnabled { kinds.append(.parade) }
        if camera.settings.vectorscopeEnabled { kinds.append(.vectorscope) }
        return kinds
    }

    #if SHOTGUIDE_RECORDING_ACCEPTANCE
    /// ZEBFIT1030: analysis overlays reset on every mode change, so a devicectl check turns them on
    /// (and sets the zoom) once the camera has settled.
    private func runDebugLaunchActions() async {
        // GRIDNIGHT1112: `-ShotGuideUITestMultiCameraLayout <layout>` picks a Multi Camera layout once the camera has
        // settled, the same call as the layout menu, so each layout's preview can be checked without a finger.
        let arguments = ProcessInfo.processInfo.arguments
        if let index = LaunchArguments.index(in: arguments, .uiTestMultiCameraLayout),
           arguments.indices.contains(index + 1),
           let layout = MultiCameraLayout(rawValue: arguments[index + 1]) {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(4))
                camera.setMultiCameraLayout(layout)
                CameraDiagnostics.shared.record("ui_test_multicam_layout_set", fields: [
                    "requested": layout.rawValue, "applied": camera.multiCameraLayout.rawValue,
                    "mode": camera.settings.mode.rawValue
                ])
            }
        }
        // ZEBFIT1030: analysis overlays reset on every mode change, so a devicectl check
        // turns the zebra on once the camera has settled.
        if LaunchArguments.has(.debugPNGSelfTest) {
            // SAVEFMT1030: HEIC in, PNG out, through the same converter the Photos save uses.
            let image = CIImage(color: CIColor(red: 0.2, green: 0.5, blue: 0.8))
                .cropped(to: CGRect(x: 0, y: 0, width: 640, height: 480))
            var report = "no heic"
            if let heic = CIContext().heifRepresentation(
                of: image, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) {
                var updated = camera.settings
                updated.photoCodec = .heif
                updated.photoPNGChoice = true
                SaveFormatConverter.update(from: updated)
                let png = SaveFormatConverter.photoForSaving(heic)
                report = "heic=\(heic.count)B(\(PendingPhotoLibraryMediaStore.photoFileExtension(for: heic))) "
                    + "out=\(png.count)B(\(PendingPhotoLibraryMediaStore.photoFileExtension(for: png)))"
                updated.photoCodec = .jpeg
                report += " raw-kept=\(SaveFormatConverter.photoForSaving(Data([1, 2, 3])).count)B"
            }
            let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("PNGTEST.txt")
            try? report.write(to: url, atomically: true, encoding: .utf8)
        }
        let wantsZebra = LaunchArguments.has(.debugZebra)
        let wantsPeaking = LaunchArguments.has(.debugPeaking)
        let wantsScopes = LaunchArguments.has(.debugScopes)
        if let resIndex = LaunchArguments.index(in: ProcessInfo.processInfo.arguments, .debugMultiRes),
           ProcessInfo.processInfo.arguments.indices.contains(resIndex + 1) {
            // Multi Photo crop rectangle vs resolution: select the largest or smallest size per sensor.
            let wantsMax = ProcessInfo.processInfo.arguments[resIndex + 1] == "max"
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            camera.setMode(.multiPhoto)
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            var updated = camera.settings
            updated.horizonLockMode = .lock360
            camera.applySettings(updated)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            for role in camera.multiPhotoRoles {
                let options = camera.supportedMultiPhotoResolutions(for: role)
                let pick = wantsMax
                    ? options.max { $0.width * $0.height < $1.width * $1.height }
                    : options.min { $0.width * $0.height < $1.width * $1.height }
                if let pick { camera.setMultiPhotoResolution(pick, for: role) }
            }
            return
        }
        if LaunchArguments.has(.debugAlbum) {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            showingRecentCapture = true
            return
        }
        if LaunchArguments.has(.debugCarryTest) {
            // MODEGLOBAL1031: turn the shared tools on in Photo, hop through other modes, report each.
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            var updated = camera.settings
            updated.histogramEnabled = true
            updated.zebraEnabled = true
            updated.timerDuration = 3
            updated.exposureBias = 0.7
            updated.flashMode = .on
            camera.applySettings(updated)
            if let lut = camera.availableLUTs.first(where: { $0.id != "identity" }) { camera.selectLUT(lut.id) }
            var report = "lut=\(camera.selectedLUTIdentifier)\n"
            if LaunchArguments.has(.debugTimerTrace) {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                report += "before mode=\(camera.settings.mode.rawValue) timer=\(Int(camera.settings.timerDuration))\n"
                camera.setMode(.multiPhoto)
                for tick in 0..<20 {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    report += "t=\(Double(tick + 1) / 2) mode=\(camera.settings.mode.rawValue) timer=\(Int(camera.settings.timerDuration))\n"
                }
            }
            for mode in [CameraMode.video, .multiPhoto, .dualCapture, .photo, .creator, .photo] {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                camera.setMode(mode)
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                let current = camera.settings
                report += "\(mode.rawValue)->\(current.mode.rawValue) hist=\(current.histogramEnabled) zebra=\(current.zebraEnabled) timer=\(Int(current.timerDuration)) zoom=\(current.zoomFactor) ev=\(current.exposureBias) flash=\(current.flashMode) lut=\(camera.selectedLUTIdentifier)\n"
            }
            let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("CARRYTEST.txt")
            try? report.write(to: url, atomically: true, encoding: .utf8)
            return
        }
        if let modeIndex = LaunchArguments.index(in: ProcessInfo.processInfo.arguments, .debugMode),
           ProcessInfo.processInfo.arguments.indices.contains(modeIndex + 1),
           let debugMode = CameraMode(rawValue: ProcessInfo.processInfo.arguments[modeIndex + 1]) {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            camera.setMode(debugMode)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            var updated = camera.settings
            updated.horizonLockMode = .lock360
            camera.applySettings(updated)
            if LaunchArguments.has(.debugFront) {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                camera.flipCamera()
            }
            return
        }
        if LaunchArguments.has(.debugPortraitEffects) {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            camera.setPortraitEffects(true)
            return
        }
        let debugZoom = LaunchArguments.index(in: ProcessInfo.processInfo.arguments, .debugZoom)
            .flatMap { index -> Double? in
                let arguments = ProcessInfo.processInfo.arguments
                return arguments.indices.contains(index + 1) ? Double(arguments[index + 1]) : nil
            }
        guard wantsZebra || wantsPeaking || wantsScopes || debugZoom != nil else { return }
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        var updated = camera.settings
        updated.zebraEnabled = wantsZebra
        updated.focusPeakingEnabled = wantsPeaking
        if let debugZoom { updated.zoomFactor = debugZoom }
        if wantsScopes {
            updated.histogramEnabled = true
            updated.waveformEnabled = true
            updated.rgbParadeEnabled = true
            updated.vectorscopeEnabled = true
        }
        camera.applySettings(updated)
            }
    #endif

    // DPTMOV1018A: depth monitor placement (normalized centre + scale), persisted per device.
    @AppStorage("camera.depthMonitor.x") var depthMonitorNormalizedX: Double = 0.17
    @AppStorage("camera.depthMonitor.y") var depthMonitorNormalizedY: Double = 0.30
    @AppStorage("camera.depthMonitor.scale") var depthMonitorScale: Double = 1
    @State var depthMonitorDragOrigin: CGPoint?
    @State var depthMonitorSize: CGSize = .zero
    @State var depthMonitorScaleOrigin: Double?

    /// OVLFIX1018A: the manual focus / white-balance slider rows sit under the top strip;
    /// secondary menus move down by their height so they do not overlap.
    var manualSliderRowsHeight: CGFloat {
        var rows = 0
        if camera.settings.focusControlMode == .manual, camera.capability.supportsManualFocus { rows += 1 }
        if camera.settings.whiteBalanceControlMode == .manual, camera.capability.supportsManualWhiteBalance { rows += 1 }
        return CGFloat(rows) * 44
    }

    /// DPTMON1018A: which sensor supplies depth right now.
    var depthSourceTitle: String {
        if camera.settings.position == .front { return "TrueDepth · front" }
        if camera.capability.zoomReadback.activeLensKind == .wide || camera.capability.hardwareApertureStatus.isSupported {
            return "LiDAR · wide lens"
        }
        switch camera.capability.zoomReadback.activeLensKind {
        case .dual, .dualWide, .triple: return "Stereo · dual camera"
        case .ultraWide: return "Ultra Wide · depth format"
        case .some(let kind): return "\(kind.rawValue) · depth"
        case .none: return "Depth"
        }
    }

    var supportsAudioWaveform: Bool {
        let mode = camera.settings.mode
        let hidesForDashboard = showsRideHUDOverlay && camera.settings.rideHUDStyle == .dashboard
        return mode.requiresVideoRecording && mode != .timeLapse && !hidesForDashboard
    }

    var reservesDockedAudioWaveform: Bool {
        // Reserve before the first audio sample so the mode row does not jump
        // sideways when the microphone becomes ready.
        supportsAudioWaveform && !isWaveformEditing
    }

    /// REALTIME1116: the live HUD overlay shows where a take records it (Multi Camera, Dual Aspect, Video).
    var showsRideHUDOverlay: Bool {
        let settings = camera.settings
        if settings.mode == .dualCapture || settings.mode == .dualAspect { return settings.rideHUDEnabled }
        return settings.recordsRideHUD
    }

    var multiCameraLandscapePresentation: Bool {
        camera.settings.mode == .dualCapture && HUDLandscapeLayout.isQuarterTurn(cameraContentRotationDegrees)
    }

    /// SUBDRG1031: the sub widget under the top bar (Multi Camera layout bar, Video's Cinematic) can
    /// be dragged like the floating widgets; the offset is shared and kept between launches.
    var subWidgetOffset: CGSize { subWidgetOffset(translation: subWidgetDrag) }

    var subWidgetDragGesture: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .updating($subWidgetDrag) { value, state, _ in state = value.translation }
            .onChanged { _ in subWidgetMoved = true }
            .onEnded { value in
                storedSubWidgetOffset = subWidgetOffset(translation: value.translation)
                // The button's touch-up may come before or after this, so clear the mark a beat later.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { subWidgetMoved = false }
            }
    }

    var storedSubWidgetOffset: CGSize {
        get {
            guard HUDLandscapeLayout.isQuarterTurn(cameraContentRotationDegrees) else {
                return CGSize(width: subWidgetOffsetX, height: subWidgetOffsetY)
            }
            return cameraContentRotationDegrees > 0
                ? CGSize(width: subWidgetLandscapeRightOffsetX, height: subWidgetLandscapeRightOffsetY)
                : CGSize(width: subWidgetLandscapeLeftOffsetX, height: subWidgetLandscapeLeftOffsetY)
        }
        nonmutating set {
            if !HUDLandscapeLayout.isQuarterTurn(cameraContentRotationDegrees) {
                subWidgetOffsetX = newValue.width
                subWidgetOffsetY = newValue.height
            } else if cameraContentRotationDegrees > 0 {
                subWidgetLandscapeRightOffsetX = newValue.width
                subWidgetLandscapeRightOffsetY = newValue.height
            } else {
                subWidgetLandscapeLeftOffsetX = newValue.width
                subWidgetLandscapeLeftOffsetY = newValue.height
            }
        }
    }

    /// GRIDROT1112 (user): the preset grid laid out in the frame as the phone is held.
    var orientedPreviewGridLayers: [CameraGridLayer] {
        let degrees = cameraContentRotationDegrees
        return camera.settings.previewGridLayers.map { $0.upright(forContentRotationDegrees: degrees) }
    }

    var cameraContentRotationDegrees: Double {
        sceneInterfaceOrientation.contentRotationDegrees(
            for: camera.physicalDeviceOrientation
        )
    }

    static var visualAuditStep: String {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = LaunchArguments.index(in: arguments, .uiTestVisualAuditStep),
              arguments.indices.contains(index + 1) else { return "manual" }
        return arguments[index + 1]
    }

    var modeBinding: Binding<CameraMode> {
        Binding(
            // PORMRG1030: the rail has no Portrait tab; an internal Portrait shows as Photo.
            get: {
                switch camera.selectedMode {
                case .dualAspect: .dualCapture
                case .portrait: .photo
                default: camera.selectedMode
                }
            },
            set: { selectCameraMode($0) }
        )
    }

    var settingsBinding: Binding<ShotGuideCaptureSettings> {
        Binding(
            get: { camera.settings },
            set: { updated in
                let previousSlot = camera.settings.overlayGridSlot
                ProductUsage.settingsChanged(from: camera.settings, to: updated)   // PHG1208A01
                camera.applySettings(updated)
                if updated.overlayGridSlot != previousSlot {
                    refreshActiveOverlayPhoto(for: updated.overlayGridSlot)
                }
            }
        )
    }

    var activeOverlayDocument: OverlayVectorDocument? {
        guard editingOverlayGridSlot == nil,
              camera.settings.overlayShowsGrid,
              let slot = camera.settings.overlayGridSlot else { return nil }
        return overlayGridLibrary.document(for: slot)
    }

    var photoCaptureSourceRaster: CGSize? {
        guard camera.settings.mode == .photo || camera.settings.mode == .portrait,
              nativePreviewReady,
              let resolution = camera.capability.activePhotoResolution else { return nil }
        return CGSize(width: resolution.width, height: resolution.height)
    }

    /// Matches the shutter-time leveling first, then the rendered-photo
    /// aspect crop. RAW keeps its native mosaic and skips both transforms.
    var photoCaptureCropSize: CGSize? {
        guard var raster = photoCaptureSourceRaster else { return nil }
        guard camera.settings.photoCodec != .raw,
              !camera.settings.livePhotoEnabled else { return raster }
        if camera.settings.horizonLockMode.isEnabled {
            // HZFIX1029: a fixed crop applies at every tilt; Auto follows the live roll.
            let fixed = camera.settings.photoFixedCropRadians
            let roll = HorizonLeveling.clampedRoll(
                camera.levelMonitor.gravityRollRadians.flatMap { $0.isFinite ? $0 : nil } ?? 0,
                fixedCropRadians: camera.settings.photoFixedCropRadians)
            // LEVEL100: Auto follows the tilt and is the full raster within 0.5 degrees. A fixed
            // crop is the same size for every photo, level or not, so it is always shown cropped.
            if fixed != nil || abs(roll) > 0.5 * .pi / 180 {
                raster = HorizonLeveling.outputDimensions(
                    width: Int(raster.width), height: Int(raster.height), rollRadians: roll, fixedCropRadians: fixed
                )
            }
        }
        if camera.settings.mode == .portrait {
            // APRPOR1018E: Portrait frames and saves the selected sensor-menu resolution's ratio.
            let ratio = CameraCaptureService.portraitTargetLongShortRatio(camera.settings.photoResolution)
            guard CameraCaptureService.portraitNeedsAspectCrop(raster, targetRatio: ratio) else { return raster }
            let orientedRatio: CGFloat = raster.width >= raster.height ? ratio : 1 / ratio
            return VideoFramingGeometry.photoAspectCropRect(source: raster, ratio: orientedRatio).size
        }
        guard camera.settings.mode == .photo,
              camera.settings.photoAspectRatio != .fourByThree else { return raster }
        let ratio: CGFloat = switch camera.settings.photoAspectRatio {
        case .fourByThree: 4.0 / 3.0
        case .sixteenByNine: 16.0 / 9.0
        case .oneByOne: 1
        case .nineBySixteen: 9.0 / 16.0
        }
        let orientedRatio = raster.width >= raster.height ? ratio : 1 / ratio
        return VideoFramingGeometry.photoAspectCropRect(source: raster, ratio: orientedRatio).size
    }

    /// LEVEL100: how much of the full sensor raster survives the leveling crop, as a whole percent.
    /// 100 when the phone is level (the save path skips the crop within 0.5 degrees).
    var photoLevelingPercent: Int? {
        guard camera.settings.mode == .photo,
              camera.settings.horizonLockMode.isEnabled,
              camera.settings.photoCodec != .raw,
              !camera.settings.livePhotoEnabled,
              let raster = photoCaptureSourceRaster, raster.width > 0, raster.height > 0 else { return nil }
        let roll = HorizonLeveling.clampedRoll(
                camera.levelMonitor.gravityRollRadians.flatMap { $0.isFinite ? $0 : nil } ?? 0,
                fixedCropRadians: camera.settings.photoFixedCropRadians)
        guard camera.settings.photoFixedCropRadians != nil || abs(roll) > 0.5 * .pi / 180 else { return 100 }
        let cropped = HorizonLeveling.outputDimensions(
            width: Int(raster.width), height: Int(raster.height),
            rollRadians: roll, fixedCropRadians: camera.settings.photoFixedCropRadians
        )
        return Int((cropped.width * cropped.height / (raster.width * raster.height) * 100).rounded())
    }

    /// `photoCaptureCropSize` stays in the encoded source-raster coordinate
    /// system because that is the geometry used by the save path and crop
    /// overlay. Still-photo files retain the capture connection's EXIF
    /// orientation, including after HorizonLeveling, so user-facing output
    /// dimensions must use the resolved capture rotation to report upright
    /// pixels. Never infer this from the preview/interface orientation.
    var uprightPhotoCaptureOutputSize: CGSize? {
        guard let size = photoCaptureCropSize,
              let resolution = camera.sensorDriver.previewOrientationTargetSnapshot,
              resolution.sensor.source != .unavailable,
              resolution.captureRotationDegrees.isFinite else { return nil }
        return PhotoRasterGeometry.uprightEstimatedOutputSize(
            source: size,
            requested: nil,
            horizonRollRadians: nil,
            captureRotationDegrees: resolution.sensor.photoRasterRotationDegrees(
                forSensorAngle: resolution.captureRotationDegrees
            )
        )
    }

    var showsPhotoCaptureCropBox: Bool {
        (camera.settings.mode == .photo || camera.settings.mode == .portrait)
            && camera.settings.photoCodec != .raw
            && ((camera.settings.mode == .photo && camera.settings.photoAspectRatio != .fourByThree)
                || camera.settings.horizonLockMode.isEnabled)
    }

    var nativeCaptureCropBoundaryPending: Bool {
        [.spatialPhoto, .spatialVideo].contains(camera.settings.mode)
    }

    @ViewBuilder
    /// HZPREV1031: Video and Cinematic with Horizon on preview like Photo: the whole sensor frame, levelled,
    /// with the saved crop drawn on it.
    var showsVideoHorizonSensorPreview: Bool {
        (camera.settings.singleCameraMode == .video || camera.settings.mode == .cinematic)
            && camera.settings.horizonLockMode.isEnabled
            && nativePreviewReady
            && camera.processedPreviewRaster.width > 0
    }

    /// nil = Auto fit: the crop follows the tilt, as Photo's Auto does.
    var videoHorizonFixedCropRadians: Double? {
        camera.settings.videoFixedCropDegrees > 0 ? camera.settings.videoFixedCropDegrees * .pi / 180 : nil
    }

    var showsPhotoHorizonCrop: Bool {
        (camera.settings.mode == .photo || camera.settings.mode == .portrait)
            && camera.settings.photoCodec != .raw
            && !camera.settings.livePhotoEnabled
            && camera.settings.horizonLockMode.isEnabled
            && photoCaptureSourceRaster != nil
    }

    var showsVideoCaptureCropBox: Bool {
        guard [.video, .cinematic, .slowMotion, .timeLapse].contains(camera.settings.singleCameraMode) else { return false }
        let forceLandscape = camera.settings.singleCameraMode == .video
            && camera.settings.videoCaptureFraming == .landscape
        return forceLandscape
            || camera.settings.aspectRatio == .fourByThree
            || camera.settings.aspectRatio == .oneByOne
    }

    private var videoCaptureIsPortrait: Bool {
        !(camera.horizonLockActivationOrientation ?? camera.cameraOrientationState.interfaceOrientation).isLandscape
    }

    // Horizon preview and the writer receive the very same reduced raster.
    // Native previews may be small proxies, so use the applied capture format
    // for that route rather than mistaking the proxy for the saved resolution.
    var videoCaptureSourceSize: CGSize? {
        guard [.video, .cinematic, .slowMotion, .timeLapse].contains(camera.settings.singleCameraMode) else { return nil }
        let raster: CGSize
        if !nativePreviewReady {
            let requested = camera.settings.videoResolution
            guard !requested.isAutomatic, requested.width > 0, requested.height > 0 else { return nil }
            raster = CGSize(width: requested.width, height: requested.height)
        } else if camera.settings.horizonLockMode.isEnabled {
            raster = camera.processedPreviewRaster
        } else if let applied = camera.capability.activeVideoResolution {
            raster = CGSize(width: applied.width, height: applied.height)
        } else {
            return nil
        }
        guard raster.width > 0, raster.height > 0 else { return nil }
        let sourceIsPortrait = camera.settings.usesUprightHorizonVideoRaster || videoCaptureIsPortrait
        return CGSize(width: sourceIsPortrait ? min(raster.width, raster.height) : max(raster.width, raster.height),
                      height: sourceIsPortrait ? max(raster.width, raster.height) : min(raster.width, raster.height))
    }

    var videoCaptureCropRatio: CGFloat {
        let forceLandscape = camera.settings.singleCameraMode == .video
            && camera.settings.videoCaptureFraming == .landscape
        let ratio = VideoFramingGeometry.landscapeRatio(camera.settings.aspectRatio)
        return videoCaptureIsPortrait && !forceLandscape
            ? 1 / ratio : ratio
    }

    var videoCaptureCropSize: CGSize? {
        guard showsVideoCaptureCropBox || ([.video, .cinematic, .slowMotion, .timeLapse].contains(camera.settings.singleCameraMode)
                                          && camera.settings.horizonLockMode.isEnabled),
              let source = videoCaptureSourceSize else { return nil }
        if !showsVideoCaptureCropBox,
           camera.settings.aspectRatio == .sixteenByNine || camera.settings.aspectRatio == .nineBySixteen {
            return source // The automatic 16:9 exporter preserves the native raster.
        }
        return VideoFramingGeometry.cropRect(source: source, ratio: videoCaptureCropRatio).size
    }

    var landscapeCapturePreviewIsQuarterTurn: Bool {
        // The preview stays in the portrait phone canvas; Horizon Lock can
        // rotate that canvas to retain its activation-time orientation.
        let previewIsPortrait = Int(abs(singlePreviewDisplayRotation.rounded())) % 180 != 90
        // HZLAND1101: the saved crop follows the pose Horizon started in, while the unturned viewfinder
        // stays on the portrait canvas.
        let unturnedHorizonPreview = camera.settings.usesUprightHorizonVideoRaster && previewIsPortrait
        let sourceIsPortrait = unturnedHorizonPreview
            ? videoCaptureIsPortrait : camera.settings.usesUprightHorizonVideoRaster || videoCaptureIsPortrait
        return sourceIsPortrait != previewIsPortrait
    }

    var fitsLandscapeVideoCapture: Bool {
        guard camera.settings.singleCameraMode == .video, let crop = videoCaptureCropSize else { return false }
        return crop.width > crop.height
    }

    var activeSinglePreviewAspectRatio: CGFloat? {
        // Fit the saved landscape area into the phone canvas, then let the
        // renderer's existing aspect-fill mapping remove only the excluded
        // source margins. The full saved composition remains visible.
        if fitsLandscapeVideoCapture, let crop = videoCaptureCropSize {
            let ratio = crop.width / crop.height
            return landscapeCapturePreviewIsQuarterTurn ? 1 / ratio : ratio
        }
        if showsVideoCaptureCropBox, let source = videoCaptureSourceSize {
            let ratio = source.width / source.height
            return landscapeCapturePreviewIsQuarterTurn ? 1 / ratio : ratio
        }
        let sourceRatio: CGFloat
        // RESFIT1028: a sensor-menu resolution change sizes the viewport from the requested
        // raster at once. The applied raster arrives only after the session reconfigures, so the
        // preview used to fill the screen first and then shrink to 4:3.
        let photoViewportRaster = (camera.settings.mode == .photo || camera.settings.mode == .portrait)
            ? CGSize(width: camera.settings.photoResolution.width, height: camera.settings.photoResolution.height)
            : photoCaptureSourceRaster
        if camera.settings.mode == .portrait, let source = photoViewportRaster,
           CameraCaptureService.portraitNeedsAspectCrop(
               source, targetRatio: CameraCaptureService.portraitTargetLongShortRatio(camera.settings.photoResolution)) {
            // APRPOR1018E: the preview viewport is the selected-resolution crop; the layer fills it.
            let ratio = CameraCaptureService.portraitTargetLongShortRatio(camera.settings.photoResolution)
            sourceRatio = source.width >= source.height ? ratio : 1 / ratio
        } else if (camera.settings.mode == .photo || camera.settings.mode == .portrait),
           let source = photoViewportRaster {
            sourceRatio = source.width / source.height
        } else if camera.settings.mode.isPhotoMode {
            sourceRatio = switch camera.settings.aspectRatio {
            case .fourByThree: 4.0 / 3.0
            case .sixteenByNine: 16.0 / 9.0
            case .oneByOne: 1
            case .nineBySixteen: 9.0 / 16.0
            }
        } else if camera.settings.videoResolution.isAutomatic {
            sourceRatio = 16.0 / 9.0
        } else {
            sourceRatio = CGFloat(camera.settings.videoResolution.width)
                / CGFloat(camera.settings.videoResolution.height)
        }
        guard sourceRatio > 0 else { return nil }
        if camera.settings.mode.isPhotoMode {
            // A landscape image is rotated into a portrait-locked app canvas.
            // Swap the viewport axes too, so it is landscape to the person
            // holding the phone rather than merely landscape in a screenshot.
            let sourceIsLandscape = Int(singleSensorPreviewRotation.rounded()) % 180 == 0
            let imageRatio = sourceIsLandscape ? max(sourceRatio, 1 / sourceRatio) : min(sourceRatio, 1 / sourceRatio)
            let quarterTurn = Int(abs(singlePreviewDisplayRotation.rounded())) % 180 == 90
            return quarterTurn ? 1 / imageRatio : imageRatio
        }
        return sceneInterfaceOrientation.isLandscape
            ? max(sourceRatio, 1 / sourceRatio)
            : min(sourceRatio, 1 / sourceRatio)
    }

    var orientationReadbackValue: String {
        "\(camera.physicalDeviceOrientation.rawValue)|"
            + "\(Int(camera.physicalDeviceOrientation.modeTextRotationAngle))|"
            + camera.cameraOrientationState.interfaceOrientation.rawValue
            + "|\(sceneInterfaceOrientation.rawValue)"
            + "|\(Int(cameraContentRotationDegrees))"
    }

    /// Independent reader sits below the camera pane. Overlay position/size is set by press-and-hold.
    var creatorPromptLayout: CreatorPromptLayout { .bottom }

    var creatorStoredOverlayFrame: CameraOverlayKit.NormalizedRect? {
        creatorOverlayFrameOverride ?? CreatorPromptOverlayFrame.parse(creatorOverlayFrameRawValue)
    }

    var creatorPromptPresentation: CreatorPromptPresentation {
        creatorPromptPresentationOverride ?? CreatorPromptPresentation.resolve(
            storedValue: creatorPromptPresentationRawValue,
            isSingleSensor: camera.settings.isSingleSensorCreator
        )
    }

    var creatorPromptDimmingValue: Double {
        creatorPromptDimmingOverride ?? creatorPromptDimming
    }

    var creatorPromptDimmingBinding: Binding<Double> {
        Binding(get: { creatorPromptDimmingValue }, set: { value in
            if CameraCaptureController.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) {
                creatorPromptDimming = value
            } else {
                creatorPromptDimmingOverride = value
            }
        })
    }

    var rideHUDExportLayout: RideHUDExportLayout {
        let output = multiVideoOutputPixelSize(for: camera.dualPreviewConfiguration.mainPane)
        return rideHUDLayout.exportLayout(style: camera.settings.rideHUDStyle, opacity: rideHUDOpacity,
            landscapePresentation: multiCameraLandscapePresentation && (output.map { $0.width > $0.height } ?? false))
    }

    /// ALBSTALL1101 (user: the preview stalls after the album): a quick look at the album keeps the
    /// session running, because restarting it is what stalls the preview on return. A longer visit
    /// or a video (its sound must not share the capture audio session) gives the camera up.
    static let albumCameraGraceSeconds = 15

    var recordingBinding: Binding<Bool> {
        Binding(get: { camera.isRecording }, set: { _ in })
    }

    var recordingPausedBinding: Binding<Bool> {
        Binding(get: { camera.isRecordingPaused }, set: { _ in })
    }

    private var errorPresented: Binding<Bool> {
        Binding(
            get: {
                // UXSTA1024K: the full-screen start-failure surface owns the message and the retry;
                // a modal on top of it blocks that button.
                frontAlert == .error
                    && camera.screenRecordingRecovery == nil
                    && !camera.isStartFailureSurfaced
            },
            // ALERT1126: an alert that only stepped aside for a more urgent one keeps its message.
            set: { if !$0, frontAlert == .error { camera.lastError = nil } }
        )
    }

    private var thermalWarningPresented: Binding<Bool> {
        Binding(
            get: { frontAlert == .thermal },
            set: { if !$0, frontAlert == .thermal { camera.dismissThermalWarning() } }
        )
    }

    private var frontAlert: CameraAlert? {
        CameraAlert.front(takeFinishPending: camera.takeFinishPrompt != nil,
                          thermalPending: camera.thermalWarningMessage != nil,
                          errorPending: camera.lastError != nil)
    }

    private var sensorRAWReviewPresented: Binding<Bool> {
        Binding(
            get: { camera.sensorRAWReview != nil },
            set: { if !$0 { camera.dismissSensorRAWReview() } }
        )
    }

    /// UXSTA1024K: the start-failure surface owns the screen while a start is failing, so it has to
    /// out-rank the expanded settings panel (10) or the retry button is unreachable.
    var cameraAccessOverlayZIndex: Double {
        switch camera.startStatus {
        case .preparing, .failed: 11
        case .idle: 0
        }
    }

    static let durationFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.minute, .second]
        formatter.zeroFormattingBehavior = [.pad]
        return formatter
    }()
}

/// ALERT1126: SwiftUI shows one alert at a time and drops the rest, so only the most urgent pending
/// one is presented; the others follow once it is answered.
enum CameraAlert: Equatable {
    case finishTake, thermal, error

    static func front(takeFinishPending: Bool, thermalPending: Bool, errorPending: Bool) -> CameraAlert? {
        if takeFinishPending { return .finishTake }
        if thermalPending { return .thermal }
        return errorPending ? .error : nil
    }
}
