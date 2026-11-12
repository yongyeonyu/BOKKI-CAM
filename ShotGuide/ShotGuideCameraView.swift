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
private final class CameraControllerOwner: ObservableObject {
    let camera = CameraCaptureController()
}

/// ShotGuide's camera surface. Framing guides and camera aids are preview-only;
/// captured photo and movie resources come directly from AVFoundation.
struct GuideEditorView: View, RideHUDLayoutExportProviding {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var cameraOwner = CameraControllerOwner()
    private var camera: CameraCaptureController { cameraOwner.camera }
    @ObservedObject private var actionCaptureRequest = ActionCaptureRequest.shared
    private let store: GuideStore
    private let overlayGridStore: OverlayGridStore
    private let overlayGridPhotoStore: OverlayGridPhotoStore

    @State private var document: GuideDocument
    @State private var overlayGridLibrary: OverlayGridLibrary
    @State private var overlayGridPhotoLibrary: OverlayGridPhotoLibrary
    @State private var activeOverlayPhoto: CGImage?
    @State private var editingOverlayPhoto: CGImage?
    @State private var overlayGridPhotoImportTask: Task<Void, Never>?
    @State private var editingOverlayGridSlot: CameraOverlayGridSlot?
    /// GRIDINVIEW1112: the grid menu's open state; this view never reads it, `CameraGridMenuLift` does.
    @State private var gridMenu = CameraGridMenuState()
    /// OVLSHOW1029: the editor's Show checkbox; mirrors whether the edited slot is active.
    @State private var editingOverlayShown = true
    /// OVLTAPOUT1112: the editor was opened by touching a grid line on the preview.
    @State private var overlayEditorOpenedFromPreview = false
    @State private var overlayGridLoadError: String?
    @State private var overlayGridPhotoLoadError: String?
    @State private var showingRecentCapture = false
    @State private var albumCameraRelease: Task<Void, Never>?
    @State private var showingAdvancedSettings = false
    @State private var showingDualRecordingSettings = false
    @State private var controlsExpanded = false
    @State private var focusPoint: CGPoint?
    @State private var focusClearTask: Task<Void, Never>?
    @StateObject private var previewCustomization = CameraPreviewCustomization()
    @State private var showingCreatorSettings = false
    @State private var showingLUTPicker = false
    // CALIB1101: the BOKKI Chart calibration card over the live preview.
    @State private var showingCalibration = false
    @StateObject private var calibrationRunner = CameraCalibrationRunner()
    @State private var showingResourceStatus = false
    @State private var isRideHUDEditing = false
    @State private var rideHUDSelectedWidget: RideHUDWidgetID?
    @State private var rideHUDDragOrigin: CGPoint?
    @State private var rideHUDSize: CGSize = .zero
    @State private var rideHUDScaleOrigin: Double?
    @State private var isWaveformEditing = false
    @State private var dockedAudioWidgetWidth: CGFloat = CameraUIControlMetrics.dockedPortraitAudioWidgetWidth
    @State private var creatorPromptEditing = false
    @State private var creatorEditorFocused = false
    @State private var creatorPromptPresentationOverride: CreatorPromptPresentation?
    @State private var creatorPromptDimmingOverride: Double?
    @State private var creatorPromptImporting = false
    @State private var keyboardVisibleTop: CGFloat?
    @State private var rideHUDLayout: RideHUDLayoutSnapshot
    @State private var keyboardHeight: CGFloat = 0
    @State private var uiScreenInstanceID = UUID()
    @State private var sceneInterfaceOrientation = CameraInterfaceOrientation.portrait
    @State private var dualAspectMenuLayout: DualAspectPreviewLayout?
    @State private var dualMenuFrames: [MultiCamPreviewPane: CGRect] = [:]
    @State private var dualHUDVideoFrames: [MultiCamPreviewPane: CGRect] = [:]
    @State private var singleMenuFrame: CGRect = .zero
    @State private var singleLensStripFrame: CGRect = .zero
    @State private var levelRollTick: UInt64 = 0
    // TOPCLR1025: measured top chrome; the single preview is laid out below it.
    @State private var singleTopBarFrame: CGRect = .zero
    @State private var multiPreviewOrigin: CGPoint = .zero
    @State private var multiPhotoRoleOrder = MultiPhotoProductionResultPolicy.allowedRoles
    @State private var showingMultiPhotoCustomMenu = false
    @State private var presentedSensorMenuID: String?
    @State private var sensorMenuPages: [String: SensorPreviewMenuPage] = [:]
    /// LEVVIEW1031: shared by every mode; true shows the saved crop magnified, false the whole tilted frame.
    @AppStorage(HorizonLevelView.storageKey) private var horizonLevelViewCropped = false
    @AppStorage("shotguide.creator.script") private var creatorScript = ""
    @AppStorage("shotguide.creator.fontSize") private var creatorFontSize = 30.0
    // PRMKAR1003: Studio's Korean TXT default is 6 characters/second. Keep the old points/sec preference untouched.
    @AppStorage("shotguide.creator.secondsPerCharacter") private var creatorSecondsPerCharacter = TeleprompterCadence.defaultSecondsPerCharacter
    @AppStorage("shotguide.creator.opacity") private var creatorOpacity = 0.82
    @AppStorage("shotguide.creator.prompt.presentation") private var creatorPromptPresentationRawValue = ""
    @AppStorage("shotguide.creator.prompt.dimming") private var creatorPromptDimming = 0.5
    // Overlay prompt frame: press and hold the prompt to move/resize it (replaces the old layout menu).
    @AppStorage("shotguide.creator.prompt.overlayFrame") private var creatorOverlayFrameRawValue = ""
    @State private var creatorOverlayFrameOverride: CameraOverlayKit.NormalizedRect?
    @State private var creatorPromptFrameEditing = false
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
    @State private var subWidgetMoved = false
    @State private var subWidgetBaseFrame: CGRect = .zero
    @AppStorage("camera.rideHUD.normalizedX") private var rideHUDNormalizedX = 0.70
    @AppStorage("camera.rideHUD.normalizedY") private var rideHUDNormalizedY = 0.40
    @AppStorage("camera.rideHUD.scale") private var rideHUDScale = 1.0
    @AppStorage("camera.rideHUD.opacity") private var rideHUDOpacity = 1.0
    @AppStorage("camera.rideHUD.map.normalizedX") private var rideHUDMapNormalizedX = 0.5
    @AppStorage("camera.rideHUD.map.normalizedY") private var rideHUDMapNormalizedY = 0.65
    @AppStorage("camera.rideHUD.map.scale") private var rideHUDMapScale = 1.0
    @AppStorage("camera.rideHUD.map.customized") private var rideHUDMapCustomized = false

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
                showingAdvancedSettings = false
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
            }
            .onChange(of: showingCreatorSettings) { _, isPresented in
                recordCameraPresentation("creator_settings", isPresented: isPresented)
            }
            .onChange(of: showingRecentCapture) { _, isPresented in
                recordCameraPresentation("recent_capture", isPresented: isPresented)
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
                    camera.resumePreview()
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
            .sheet(isPresented: diagnosticsSharePresented) {
                if let url = camera.diagnosticsShareURL {
                    DiagnosticsShareFallbackView(url: url) {
                        camera.dismissDiagnosticsShare()
                    }
                }
            }
            .overlay { settingsPanelOverlay }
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
                Button(cameraUIString("camera.alert.saveDiagnostics")) { camera.exportDiagnostics() }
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

    @ViewBuilder
    private var cameraSurface: some View {
        GeometryReader { proxy in
            let portraitLayout = proxy.size.height >= proxy.size.width
            let controlsCanvasSize = proxy.size
            let safeTop = proxy.safeAreaInsets.top
            let safeLeading = proxy.safeAreaInsets.leading
            let safeWidth = max(1, proxy.size.width - proxy.safeAreaInsets.leading - proxy.safeAreaInsets.trailing)
            let activeBottomControlsHeight = if camera.settings.mode == .creator {
                ShotGuideCameraControlMetrics.multiCameraBottomControlsHeight
                    - CameraUIControlMetrics.modePickerHeight
            } else if camera.settings.usesMultiCamSession || camera.settings.mode == .multiPhoto {
                ShotGuideCameraControlMetrics.multiCameraBottomControlsHeight
            } else {
                CameraUIControlMetrics.bottomControlsHeight
            }
            let cameraLayout = CameraUILayoutSnapshot(
                size: controlsCanvasSize,
                safeTop: safeTop,
                safeBottom: proxy.safeAreaInsets.bottom,
                keyboardHeight: camera.settings.mode == .creator && creatorPromptEditing
                    ? keyboardHeight
                    : 0,
                bottomControlsHeight: activeBottomControlsHeight
            )
            let multiPhotoPreviewTop = max(0, cameraLayout.previewTop - safeTop)
            let multiPhotoPreviewBottom = min(proxy.size.height,
                cameraLayout.bottomControlsTop + CameraUIControlMetrics.bottomControlsVerticalOffset + 14)
            let isCreatorPromptEditing = camera.settings.mode == .creator
                && creatorPromptEditing
            let surfaceGlobalFrame = proxy.frame(in: .global)
            let keyboardSafeBottom = keyboardVisibleTop.map {
                min(proxy.size.height, $0 - surfaceGlobalFrame.minY)
            } ?? (proxy.size.height - proxy.safeAreaInsets.bottom)
            let creatorPromptAvailableBottom = isCreatorPromptEditing
                ? keyboardSafeBottom
                : min(cameraLayout.bottomControlsTop, keyboardSafeBottom)
            // PRMEDT1028: the script editor uses the whole screen from the top safe edge down to
            // the keyboard; reading keeps the area below the top controls.
            let creatorPromptAvailableTop = isCreatorPromptEditing ? safeTop : cameraLayout.previewTop
            let creatorPromptAvailable = CameraOverlayKit.NormalizedRect(
                x: Double(safeLeading / max(proxy.size.width, 1)),
                y: Double(creatorPromptAvailableTop / max(proxy.size.height, 1)),
                width: Double(safeWidth / max(proxy.size.width, 1)),
                height: Double(max(1, creatorPromptAvailableBottom - creatorPromptAvailableTop)
                    / max(proxy.size.height, 1))
            )
            let creatorBaseGeometry = CreatorPromptLayoutEngine().geometry(
                for: creatorPromptLayout,
                in: creatorPromptAvailable,
                physicalOrientation: camera.physicalDeviceOrientation,
                contentRotationDegrees: cameraContentRotationDegrees,
                // PRMBEN1002: reserve enough space for five readable rows and 44pt controls.
                promptFraction: creatorScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.35 : 0.55
            )
            // Overlay only: a user-placed frame replaces the default prompt rectangle.
            let creatorPromptGeometry: CreatorPromptLayoutGeometry = {
                guard creatorPromptPresentation == .overlay,
                      let stored = creatorStoredOverlayFrame else { return creatorBaseGeometry }
                return CreatorPromptLayoutGeometry(
                    prompt: CreatorPromptOverlayFrame.clamped(stored, in: creatorPromptAvailable),
                    camera: creatorBaseGeometry.camera
                )
            }()
            // CRTPOS1006: only an overlay shares the reader's camera backdrop.
            // Independent reader and camera regions remain complementary while editing.
            let expandsCreatorPrompt = creatorPromptPresentation.expandsEditor(
                isEditing: isCreatorPromptEditing,
                isSingleSensor: camera.settings.isSingleSensorCreator
            )
            let creatorCameraRect = creatorPromptPresentation.cameraRect(
                available: creatorPromptAvailable, separated: creatorPromptGeometry
            )
            let creatorCameraPane = CGRect(
                x: CGFloat(creatorCameraRect.x) * proxy.size.width,
                y: CGFloat(creatorCameraRect.y) * proxy.size.height,
                width: CGFloat(creatorCameraRect.width) * proxy.size.width,
                height: CGFloat(creatorCameraRect.height) * proxy.size.height
            )
            // CRTPVW1005: expand the upper single-sensor pane behind its
            // context bar without moving the reader's existing boundary.
            // An independent pane fits the whole frame: use the room below the context bar
            // (secondary menu row, 48pt) instead of the smaller area under the sensor menu.
            let creatorCameraTop = camera.settings.isSingleSensorCreator
                && !isCreatorPromptEditing
                && creatorPromptGeometry.camera.y <= creatorPromptAvailable.y
                ? min(creatorCameraPane.minY, creatorPromptPresentation == .overlay
                    ? CameraUIControlMetrics.topActionRowHeight + 4
                    : CameraUIControlMetrics.secondaryMenuTopPadding + 54)
                : creatorCameraPane.minY
            let creatorFramingFrame = CGRect(
                x: creatorCameraPane.minX, y: creatorCameraTop,
                width: creatorCameraPane.width,
                height: creatorCameraPane.maxY - creatorCameraTop
            )
            // CRTOVR1005: single Creator fills the screen behind its controls
            // and prompt. The reading/keyboard geometry and PIP pane stay independent.
            let creatorCameraFrame = camera.settings.isSingleSensorCreator
                && creatorPromptPresentation == .overlay
                ? CGRect(
                    x: -proxy.safeAreaInsets.leading,
                    y: -safeTop,
                    width: proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing,
                    height: proxy.size.height + safeTop + proxy.safeAreaInsets.bottom
                )
                : creatorFramingFrame
            // CRTPIP1028: Creator's PiP may leave the camera box like Multi Camera's PiP. The
            // preview then spans the screen, keeps the main camera in its box, and lets the PiP
            // move anywhere in the prompt band; the recording places it at the nearest edge.
            let creatorFreePiP: MultiCamFreePiPLayout? = {
                guard camera.settings.mode == .creator, !camera.settings.isSingleSensorCreator,
                      previewSurface == .multiCam, camera.dualPreviewConfiguration.mode == .pictureInPicture,
                      !isCreatorPromptEditing else { return nil }
                let global = proxy.frame(in: .global).origin
                let band = CGRect(x: CGFloat(creatorPromptAvailable.x) * proxy.size.width,
                                  y: CGFloat(creatorPromptAvailable.y) * proxy.size.height,
                                  width: CGFloat(creatorPromptAvailable.width) * proxy.size.width,
                                  height: CGFloat(creatorPromptAvailable.height) * proxy.size.height)
                    .union(creatorCameraFrame)
                return MultiCamFreePiPLayout(main: creatorCameraFrame.offsetBy(dx: global.x, dy: global.y),
                                             canvas: band.offsetBy(dx: global.x, dy: global.y))
            }()
            // MCPIP1031: Multi Camera's PiP may also leave the main image (e.g. into the bars around a
            // landscape picture) anywhere on the screen, top bar and bottom controls included. It
            // stays stored relative to the main image, so the recording places it at the nearest edge.
            let multiFreePiP: MultiCamFreePiPLayout? = {
                guard camera.settings.mode == .dualCapture, previewSurface == .multiCam,
                      camera.dualPreviewConfiguration.mode == .pictureInPicture,
                      !previewCustomization.enabled.contains("multi") else { return nil }
                let mainPane = camera.dualPreviewConfiguration.mainPane
                let raster = camera.dualPaneOutputSize(for: mainPane)
                guard raster.width > 0, raster.height > 0 else { return nil }
                // MCPIPLAND1101 / MCPIPROT1107: the box follows the shape the preview actually draws,
                // including a take turned mid-recording (its recording angle stays frozen).
                let upright = MultiCamFreePiPLayout.mainImageAspect(
                    raster: raster,
                    paneOverrideAngle: camera.dualPaneRotation(for: mainPane).videoRotationAngle,
                    recordingAngle: Double(camera.videoRotationAngle),
                    fixedCanvasAngle: camera.orientationLock == .automatic
                        && !camera.settings.horizonLockMode.isEnabled
                        ? CameraCaptureService.portraitCanvasVideoPreviewAngle : nil,
                    contentRotationDegrees: cameraContentRotationDegrees
                )
                let global = proxy.frame(in: .global)
                let screen = CGRect(x: global.minX - proxy.safeAreaInsets.leading, y: global.minY - safeTop,
                                    width: proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing,
                                    height: proxy.size.height + safeTop + proxy.safeAreaInsets.bottom)
                return MultiCamFreePiPLayout(main: AVMakeRect(aspectRatio: upright, insideRect: screen), canvas: screen)
            }()
            let freePiP = creatorFreePiP ?? multiFreePiP
            ZStack {
                Color.black.ignoresSafeArea()

                SceneOrientationReader { orientation in
                    // ALBLAND1101 (user): only the album turns the scene. Taking that turn in here
                    // zeroed the widgets' rotation, and they visibly turned back after the album closed.
                    guard !showingRecentCapture else { return }
                    camera.updateInterfaceOrientation(orientation)
                    updateSceneInterfaceOrientation(orientation)
                }
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

                Group {
                    if camera.isCameraUIOnly {
                        CameraUIOnlyPreviewView(
                            accessState: camera.accessState,
                            readback: camera.cameraUIOnlyReadbackValue,
                            onRetry: camera.retryCameraStart
                        )
                        .frame(width: safeWidth, height: max(1, multiPhotoPreviewBottom - multiPhotoPreviewTop))
                        .position(x: safeLeading + safeWidth / 2,
                                  y: (multiPhotoPreviewTop + multiPhotoPreviewBottom) / 2)
                    } else if previewSurface == .multiPhoto {
                        MultiPhotoPreview(
                            service: camera.multiPhotoCaptureService,
                            levelMonitor: camera.levelMonitor,
                            horizonLockEnabled: camera.settings.horizonLockMode.isEnabled,
                            roles: camera.multiPhotoRoles,
                            roleOrder: $multiPhotoRoleOrder,
                            layout: camera.multiPhotoPreviewLayout,
                            thumbnails: camera.multiPhotoThumbnails,
                            compositionPreviewImage: camera.multiPhotoCompositionPreviewImage,
                            compositionPreviewState: camera.multiPhotoCompositionPreviewState,
                            compositionFOV: camera.multiPhotoCompositionFOV,
                            zoomLabels: Dictionary(uniqueKeysWithValues: camera.multiPhotoRoles.map { role in
                                (role, camera.capability.lenses.first {
                                    !$0.isVirtualDevice && multiPhotoRole(for: $0) == role
                                }?.title ?? "—")
                            }),
                            photoResolutionLabels: Dictionary(uniqueKeysWithValues: camera.multiPhotoRoles.map { role in
                                (role, camera.multiPhotoResolution(for: role).displayLabel(
                                    portrait: Int(camera.previewRotationAngle(for: role).rounded()) % 180 != 0
                                ))
                            }),
                            photoResolutions: Dictionary(uniqueKeysWithValues: camera.multiPhotoRoles.map {
                                ($0, camera.multiPhotoResolution(for: $0))
                            }),
                            appliedCaptureResolutions: camera.multiPhotoPreviewCaptureResolutions,
                            allowsRenderedDownsize: camera.settings.photoCodec != .raw,
                            previewPlan: camera.multiPhotoPreviewPlan,
                            selectedRoles: camera.selectedMultiPhotoRoles,
                            focusStates: camera.multiPhotoFocusStates,
                            gridLayers: orientedPreviewGridLayers,
                            overlayDocument: activeOverlayDocument,
                            overlayPhoto: editingOverlayGridSlot == nil ? activeOverlayPhoto : nil,
                            videoRotationAngle: camera.videoRotationAngle,
                            lutItem: camera.activePreviewLUT,
                            lutIntensity: camera.lutIntensity,
                            onToggleSelection: camera.toggleMultiPhotoRole,
                            onFocus: camera.focusMultiPhotoRole,
                            onToggleFocusExposureLock: camera.toggleMultiPhotoFocusExposureLock,
                            onPreviewError: camera.reportMultiPhotoPreviewError,
                            sensorMenus: Dictionary(uniqueKeysWithValues: camera.multiPhotoRoles.map {
                                ($0, AnyView(sensorMenu(for: $0)))
                            })
                        )
                        .horizonFixedCrop(camera.settings.horizonLockMode.isEnabled && camera.settings.photoCodec != .raw
                            ? camera.settings.horizonFixedCropAngle.radians : nil)
                        .frame(
                            width: safeWidth,
                            height: max(1, multiPhotoPreviewBottom - multiPhotoPreviewTop)
                        )
                        .clipped()
                        .position(
                            x: safeLeading + safeWidth / 2,
                            y: (multiPhotoPreviewTop + multiPhotoPreviewBottom) / 2
                        )
                    } else if previewSurface == .dualAspect {
                        DualAspectPreview(
                            sensorDriver: camera.dualAspectPreviewSensorDriver,
                            secondarySensorDriver: camera.dualAspectPreviewSecondarySensorDriver,
                            gridLayers: orientedPreviewGridLayers,
                            overlayDocument: activeOverlayDocument,
                            overlayPhoto: editingOverlayGridSlot == nil ? activeOverlayPhoto : nil,
                            lutItem: camera.activeDualPreviewLUT,
                            lutIntensity: camera.lutIntensity,
                            rotationAngle: camera.videoRotationAngle,
                            recordingRotationDegrees: camera.dualAspectRecordingRotationDegrees.map { CGFloat($0) },
                            configuration: camera.dualAspectPreviewConfiguration,
                            isInteractionEnabled: !camera.isRecording && !camera.isBusy,
                            onConfigurationChanged: camera.updateDualAspectPreviewConfiguration,
                            onLayoutChanged: { layout in
                                DispatchQueue.main.async {
                                    if dualAspectMenuLayout != layout { dualAspectMenuLayout = layout }
                                }
                            },
                            onFocusRequested: { pane, point in camera.focusAndExpose(at: point, pane: pane) },
                            landscapeCanvas: camera.orientationLock == .automatic
                                && camera.cameraOrientationState.interfaceOrientation.isLandscape
                        )
                        .accessibilityIdentifier("shotguide.dualAspect.previewRegion")
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .position(
                            x: proxy.size.width / 2,
                            y: proxy.size.height / 2
                        )
                    } else if previewSurface == .multiCam {
                        MultiCamPreview(
                            session: camera.dualPreviewSession,
                            captureSessionCoordinator: camera.captureSessionCoordinator,
                            captureGeneration: camera.dualPreviewCaptureGeneration,
                            allowsCustomization: camera.settings.mode != .creator,
                            fillsPreviewBounds: camera.settings.mode == .creator,
                            // FIX26-1028 (#17): Creator shows the real PiP layout again.
                            automaticallyTilesPanes: false,
                            graphGeneration: camera.dualPreviewGeneration,
                            attachesPreviewConnections: camera.multiCamPreviewAttachAllowed
                                && nativePreviewReady,
                            rotationAngle: camera.videoRotationAngle,
                            fixedCanvasPreviewRotation: camera.orientationLock == .automatic
                                && !camera.settings.horizonLockMode.isEnabled
                                ? CGFloat(CameraCaptureService.portraitCanvasVideoPreviewAngle) : nil,
                            usesHorizonLevelRotation: camera.orientationLock == .automatic,
                            horizonLockMode: camera.settings.horizonLockMode,
                            processingMode: camera.dualPreviewProcessingMode,
                            previewService: camera.dualPreviewService,
                            configuration: camera.dualPreviewConfiguration.applyingGridPreset(camera.settings.gridPreset),
                            gridLayers: orientedPreviewGridLayers,
                            overlayDocument: activeOverlayDocument,
                            overlayPhoto: editingOverlayGridSlot == nil ? activeOverlayPhoto : nil,
                            frontSensorDriver: camera.dualFrontSensorDriver,
                            backSensorDriver: camera.dualBackSensorDriver,
                            frontOutputSize: camera.settings.horizonLockMode.isEnabled
                                && camera.appliedDualVideoConfiguration == nil
                                ? nil : camera.dualPaneOutputSize(for: .front),
                            backOutputSize: camera.settings.horizonLockMode.isEnabled
                                && camera.appliedDualVideoConfiguration == nil
                                ? nil : camera.dualPaneOutputSize(for: .back),
                            frontOutputRotation: camera.dualPaneRotation(for: .front).videoRotationAngle.map {
                                CGFloat($0)
                            },
                            backOutputRotation: camera.dualPaneRotation(for: .back).videoRotationAngle.map {
                                CGFloat($0)
                            },
                            lutItem: camera.activeDualPreviewLUT,
                            lutIntensity: camera.lutIntensity,
                            onActivePaneChanged: camera.setDualActivePane,
                            onConfigurationChanged: camera.updateDualPreviewConfiguration,
                            onFocusRequested: { pane, point in
                                camera.focusAndExpose(at: point, pane: pane)
                            },
                            onPaneFramesChanged: { frames in
                                DispatchQueue.main.async {
                                    if dualMenuFrames != frames { dualMenuFrames = frames }
                                }
                            },
                            onVideoFramesChanged: { frames in
                                DispatchQueue.main.async {
                                    if dualHUDVideoFrames != frames { dualHUDVideoFrames = frames }
                                }
                            },
                            freePiPLayout: freePiP
                        )
                        // HZPREV1031: like Photo and Video, each pane shows the whole sensor frame, levelled,
                        // with the saved crop drawn on it.
                        .levelingPreview(monitor: camera.levelMonitor.previewRoll, fixedCropRadians: videoHorizonFixedCropRadians,
                                         cropped: horizonLevelViewCropped)
                        .overlay {
                            if camera.settings.horizonLockMode.isEnabled, !horizonLevelViewCropped {
                                ForEach([MultiCamPreviewPane.front, .back], id: \.self) { pane in
                                    if let bounds = dualMenuFrames[pane], !bounds.isEmpty,
                                       let output = multiVideoOutputPixelSize(for: pane) {
                                        let raster = camera.dualPaneOutputSize(for: pane)
                                        let quarterTurn = Int(camera.dualPaneRotationAngle(for: pane).rounded()) % 180 == 90
                                        let upright = quarterTurn
                                            ? CGSize(width: raster.height, height: raster.width) : raster
                                        let image = camera.settings.mode == .creator || upright.width <= 0
                                            ? bounds : AVMakeRect(aspectRatio: upright, insideRect: bounds)
                                        if raster.width > 0, raster.height > 0 {
                                            PhotoHorizonCropOverlay(
                                                monitor: camera.levelMonitor.previewRoll,
                                                source: raster,
                                                fixedCropRadians: videoHorizonFixedCropRadians,
                                                preview: image,
                                                quarterTurn: quarterTurn,
                                                captureRotationDegrees: Double(camera.dualPaneRotationAngle(for: pane)),
                                                accessibilityID: "shotguide.multicam.crop.\(pane.rawValue)"
                                            )
                                            .allowsHitTesting(false)
                                        } else {
                                            Color.clear.accessibilityValue("\(Int(output.width)) × \(Int(output.height))")
                                        }
                                    }
                                }
                            }
                        }
                        // FLTCRN1001: native pane frames are local to this view.
                        // Creator positions this canvas above its script area.
                        .onGeometryChange(for: CGPoint.self) { geometry in
                            geometry.frame(in: .named(SensorPreviewMenuLayout.coordinateSpace)).origin
                        } action: { origin in
                            multiPreviewOrigin = origin
                        }
                    } else if previewSurface == .single {
                        singleCameraPreview()
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("shotguide.camera.single.preview")
                    } else {
                        Color.black
                    }
                }
                    .ignoresSafeArea(
                        edges: previewSurface == .multiPhoto
                            || previewSurface == .dualAspect
                            ? Edge.Set() : .all
                    )
                    .onCameraCaptureEvent(
                        isEnabled: camera.accessState == .ready && !camera.isBusy && !showingRecentCapture,
                        defaultSoundDisabled: false
                    ) { event in
                        await cameraCaptureEvent(event)
                    }
                    // CRTHIT1031: with a free PiP over an independent prompt the preview sits above the
                    // controls (zIndex 6.5); a full-canvas shape swallowed every tap on the top bar and
                    // mode picker, so it only takes touches inside the PiP band.
                    // The preview ignores the safe area here, so its local space is the screen's.
                    .contentShape(Path(creatorFreePiP?.canvas ?? CGRect(
                        x: previewSurface == .multiPhoto ? safeLeading : 0,
                        y: previewSurface == .multiPhoto ? multiPhotoPreviewTop : 0,
                        width: previewSurface == .multiPhoto ? safeWidth : proxy.size.width,
                        height: previewSurface == .multiPhoto
                            ? max(1, multiPhotoPreviewBottom - multiPhotoPreviewTop) : proxy.size.height
                    )))
                    .frame(
                        width: camera.settings.mode == .creator && creatorFreePiP == nil
                            ? creatorCameraFrame.width : proxy.size.width,
                        height: camera.settings.mode == .creator && creatorFreePiP == nil
                            ? creatorCameraFrame.height : proxy.size.height
                    )
                    .clipped()
                    .modifier(CreatorSinglePreviewAccessibility(
                        isEnabled: camera.settings.mode == .creator && previewSurface == .single
                    ))
                    .position(
                        x: camera.settings.mode == .creator && creatorFreePiP == nil
                            ? creatorCameraFrame.midX : proxy.size.width / 2,
                        y: camera.settings.mode == .creator && creatorFreePiP == nil
                            ? creatorCameraFrame.midY : proxy.size.height / 2
                    )
                    // FLTCRN1001: the image-corner menus must stay above the
                    // controls' full-canvas touch surface, even with HUD enabled.
                    // Expanded settings retain their overlay priority.
                    // CRTPIP1028: an independent prompt sits beside the camera box, so the free
                    // PiP is drawn above it (touches outside the two panes pass through).
                    .zIndex(previewSurface == .multiPhoto ? (controlsExpanded ? 1 : 3)
                        : (creatorFreePiP != nil && creatorPromptPresentation != .overlay ? 6.5 : 0))
                    // Do not inherit the mode rail's animation for viewport geometry.
                    .transaction { transaction in
                        transaction.animation = nil
                    }


                // Keep the camera controls' full-canvas gesture surface below
                // multi-photo interactions, restricted to the visible preview.
                if camera.settings.frontScreenLightEnabled
                    && (camera.settings.position == .front || camera.settings.usesMultiCamSession) {
                    Rectangle()
                        .strokeBorder(.white.opacity(0.94), lineWidth: 24)
                        .ignoresSafeArea()
                        .blendMode(.screen)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }

                CameraLevelFramingOverlay(
                    gridLayers: camera.settings.usesMultiCamSession
                        || camera.settings.mode == .dualAspect
                        || camera.settings.mode == .multiPhoto
                        ? [] : orientedPreviewGridLayers,
                    overlayDocument: camera.settings.usesMultiCamSession
                        || camera.settings.mode == .dualAspect
                        || camera.settings.mode == .multiPhoto
                        ? nil : activeOverlayDocument,
                    overlayPhoto: camera.settings.usesMultiCamSession
                        || camera.settings.mode == .dualAspect
                        || camera.settings.mode == .multiPhoto
                        ? nil : (editingOverlayGridSlot == nil ? activeOverlayPhoto : nil),
                    // BUBCTR1003: the same bubble and center feedback in every mode.
                    levelEnabled: camera.settings.levelEnabled,
                    monitor: camera.levelMonitor,
                    hapticsEnabled: camera.levelHapticsAllowed,
                    visibleAspectRatio: activeSinglePreviewAspectRatio,
                    horizonLockMode: camera.settings.mode == .video
                        && !camera.settings.usesMultiCamSession
                        && camera.settings.mode != .dualAspect
                        && camera.settings.mode != .multiPhoto
                        ? camera.settings.horizonLockMode : .off,
                    contentRotationDegrees: cameraContentRotationDegrees,
                    photoPhysicalOrientation: camera.settings.mode.isPhotoMode
                        ? camera.physicalDeviceOrientation : nil,
                    previewPlacement: singlePreviewPlacement
                )
                .ignoresSafeArea()

                // PRMBEN1002: the larger reader must not show the level/grid through its background.
                .frame(width: camera.settings.mode == .creator ? creatorFramingFrame.width : proxy.size.width,
                       height: camera.settings.mode == .creator ? creatorFramingFrame.height : proxy.size.height)
                .clipped()
                .position(x: camera.settings.mode == .creator ? creatorFramingFrame.midX : proxy.size.width / 2,
                          y: camera.settings.mode == .creator ? creatorFramingFrame.midY : proxy.size.height / 2)
                // BUBHAP1003: MultiPhoto's preview is raised above the controls;
                // keep the noninteractive level above its images and below later menus.
                .zIndex(previewSurface == .multiPhoto ? (controlsExpanded ? 1 : 3) : 0)
                .allowsHitTesting(false)

                // OVLTAP1111 (user): touching a line of the shown custom grid opens its editor; the rest of the preview
                // keeps its focus tap. Same frame as the grid above, so the band lies on the drawn lines. Not while
                // recording or busy.
                if !camera.settings.usesMultiCamSession, camera.settings.mode != .dualAspect,
                   camera.settings.mode != .multiPhoto, !camera.isRecording, !camera.isBusy,
                   let document = activeOverlayDocument, !document.isEmpty,
                   let slot = camera.settings.overlayGridSlot {
                    CameraOverlayTapTarget(document: document, visibleAspectRatio: activeSinglePreviewAspectRatio,
                                           placement: singlePreviewPlacement) {
                        CameraDiagnostics.shared.record("overlay_grid_preview_tapped", fields: ["slot": String(slot.rawValue)])
                        selectOverlayGridSlot(slot, fromPreview: true)
                    }
                    .ignoresSafeArea()
                    .frame(width: camera.settings.mode == .creator ? creatorFramingFrame.width : proxy.size.width,
                           height: camera.settings.mode == .creator ? creatorFramingFrame.height : proxy.size.height)
                    .position(x: camera.settings.mode == .creator ? creatorFramingFrame.midX : proxy.size.width / 2,
                              y: camera.settings.mode == .creator ? creatorFramingFrame.midY : proxy.size.height / 2)
                }

                if camera.settings.mode == .cinematic {
                    CinematicSubjectOverlay(
                        store: camera.cinematicSubjectStore,
                        coordinateConverter: camera.previewCoordinateConverter,
                        onSelect: camera.focusCinematicSubject
                    )
                    .ignoresSafeArea()
                }

                if camera.settings.usesMultiCamSession || camera.settings.mode == .dualAspect || camera.settings.mode == .creator {
                    DualPreviewLayoutBar(
                        isCreator: camera.settings.mode == .creator,
                        isRecording: camera.isRecording || camera.countdown != nil,
                        selected: camera.settings.mode == .creator
                            ? (camera.settings.isSingleSensorCreator ? .singleSensor : (MultiCameraLayout(rawValue: camera.dualPreviewConfiguration.mode.rawValue) ?? .pictureInPicture))
                            : camera.multiCameraLayout,
                        includesAspectLayouts: camera.settings.mode != .creator,
                        lutStatus: camera.activePreviewLUT == nil ? nil
                            : (camera.activeDualPreviewLUT == nil ? "LUT paused" : "LUT preview on"),
                        mask: camera.dualPreviewConfiguration.pipMask ?? .roundedRectangle,
                        onSelect: { layout in
                            previewCustomization.select("multi", custom: false)
                            previewCustomization.select("aspect", custom: false)
                            camera.setMultiCameraLayout(layout)
                        },
                        customLayoutMenu: supportsCustomPreviewLayout
                            ? { close in AnyView(customPreviewLayoutMenu(close: close).disabled(camera.isRecording)) } : nil,
                        onToggleMask: camera.toggleDualPreviewMask,
                        rideHUDEnabled: camera.settings.rideHUDEnabled,
                        rideHUDStyle: camera.settings.rideHUDStyle,
                        rideHUDDerivedOutput: camera.settings.rideHUDDerivedOutput,
                        rideHUDMapBackgroundEnabled: rideHUDLayout.mapBackgroundEnabled,
                        isRideHUDEditing: isRideHUDEditing,
                        isCustomLayoutEditing: previewCustomization.editing,
                        onToggleRideHUD: { setRideHUDEnabled(!camera.settings.rideHUDEnabled) },
                        onSelectRideHUDStyle: setRideHUDStyle,
                        onToggleRideHUDDerivedOutput: toggleRideHUDDerivedOutput,
                        onSetRideHUDOpacity: setRideHUDOpacity,
                        onSetRideHUDMapBackgroundEnabled: setRideHUDMapBackgroundEnabled,
                        creatorPromptPresentation: creatorPromptPresentation,
                        onSelectCreatorPromptPresentation: setCreatorPromptPresentation,
                        prompterAvailable: camera.availableModes.contains(.creator),
                        onTogglePrompter: {
                            camera.setMode(camera.settings.mode == .creator ? .dualCapture : .creator)
                        }
                    )
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { recordSubWidgetFrame($0) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, (multiCameraLandscapePresentation ? 8 : CameraUIControlMetrics.secondaryMenuTopPadding) + manualSliderRowsHeight)
                    // CRLAYT1006: a narrow phone must leave room for the meter
                    // now sharing this row, rather than centering beneath it.
                    .padding(.leading, !multiCameraLandscapePresentation && portraitLayout && reservesDockedAudioWaveform
                        ? CameraUIControlMetrics.audioWidgetVisualMargin
                            + max(CameraUIControlMetrics.dockedPortraitAudioWidgetWidth, dockedAudioWidgetWidth)
                            + CameraUIControlMetrics.topBarOuterMargin
                        : CameraUIControlMetrics.topBarOuterMargin)
                    .padding(.trailing, CameraUIControlMetrics.topBarOuterMargin)
                    .simultaneousGesture(subWidgetDragGesture)
                    // ROTWID1031: the sub widget turns with the device in every orientation.
                    .modifier(CameraLandscapeOverlayModifier(bounds: { rideHUDVideoBounds(in: $0) },
                        rotationDegrees: cameraContentRotationDegrees))
                    .offset(subWidgetOffset)
                    .zIndex(5)
                    .allowsHitTesting(!isRideHUDEditing)
                }

                // CINTOP1031B: Video's mode-specific controls sit in a sub widget under the top bar
                // (shared controls stay in the top bar), like Multi Camera's layout widget.
                if [.video, .cinematic].contains(camera.settings.mode),
                   camera.availableModes.contains(.cinematic), !isCreatorPromptEditing {
                    let cinematicOn = camera.settings.mode == .cinematic
                    Button {
                        // SUBDRG1101 (user): releasing a drag only moves the button; it takes a tap to toggle.
                        guard !subWidgetMoved else {
                            subWidgetMoved = false
                            return
                        }
                        camera.setMode(cinematicOn ? .video : .cinematic)
                    } label: {
                        Label("Cinematic", systemImage: cinematicOn ? "film.fill" : "film")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(cinematicOn ? Color.yellow : Color.white)
                            .padding(.horizontal, 16)
                            .frame(height: 44)
                            .background(.black.opacity(0.52), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(camera.isRecording || camera.countdown != nil)
                    .accessibilityLabel("Cinematic")
                    .accessibilityValue(cinematicOn ? "on" : "off")
                    .accessibilityIdentifier("shotguide.camera.cinematicToggle")
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { recordSubWidgetFrame($0) }
                    .simultaneousGesture(subWidgetDragGesture)
                    .rotationEffect(.degrees(cameraContentRotationDegrees))
                    .animation(.easeInOut(duration: 0.2), value: cameraContentRotationDegrees)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, CameraUIControlMetrics.secondaryMenuTopPadding + manualSliderRowsHeight)
                    .offset(subWidgetOffset)
                    .zIndex(5)
                    .allowsHitTesting(!isRideHUDEditing)
                }

                // QRLIVE1018B: the QR chip sits on the controls layer, above the preview's
                // tap-to-focus gesture, just above the lens strip.
                if camera.settings.mode.isPhotoMode, !camera.liveQRCodes.isEmpty {
                    GeometryReader { proxy in
                        let surface = proxy.frame(in: .named(SensorPreviewMenuLayout.coordinateSpace))
                        let stripTop = singleLensStripFrame.isEmpty ? nil : singleLensStripFrame.minY - surface.minY
                        LiveQRCodeChip(codes: camera.liveQRCodes)
                            .frame(maxWidth: .infinity)
                            .position(x: proxy.size.width / 2,
                                      y: (stripTop ?? proxy.size.height - 180) - 36)
                    }
                    .zIndex(6)
                }
                if camera.settings.mode == .portrait {
                    PortraitModeBar(
                        settings: settingsBinding,
                        hardwareAperture: camera.capability.hardwareApertureStatus,
                        onSettingsChanged: {
                            CameraDiagnostics.shared.record("portrait_controls_changed", fields: [
                                "blur": String(camera.settings.portraitEffects.backgroundBlurEnabled),
                                "aperture": String(camera.settings.portraitEffects.sanitizedApertureFNumber),
                                "lighting": camera.settings.portraitLightingEffect.rawValue,
                                "face_priority": String(camera.settings.portraitEffects.facePriorityEnabled),
                                "composition_guide": String(camera.settings.portraitEffects.compositionGuideEnabled)
                            ])
                        }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, CameraUIControlMetrics.secondaryMenuTopPadding + manualSliderRowsHeight)
                    .padding(.horizontal, 12)
                    .zIndex(5)
                    .disabled(camera.isBusy || camera.isModeTransitioning)
                }

                if isRideHUDEditing {
                    // HUDLNG1003: a touch outside widgets commits their layout
                    // and exits without forwarding the touch to camera controls.
                    Color.clear
                        .contentShape(Rectangle())
                        .ignoresSafeArea()
                        .onTapGesture {
                            endRideHUDEditing()
                        }
                        .accessibilityIdentifier("shotguide.ride.hud.deselect")
                        .accessibilityLabel("Finish Editing HUD")
                        .zIndex(3)
                }

                if camera.settings.mode == .dualCapture || camera.settings.mode == .dualAspect,
                   camera.settings.rideHUDEnabled {
                    GeometryReader { hudProxy in
                        if camera.settings.rideHUDStyle == .dashboard {
                            // HUDREC1009: all widgets share the same video canvas as the map/export.
                            let videoBounds = rideHUDVideoBounds(in: hudProxy.size)
                            CameraOrientedOverlay(bounds: videoBounds,
                                rotationDegrees: multiCameraLandscapePresentation ? cameraContentRotationDegrees : 0) { hudSize in
                            RideDashboardHUD(
                                telemetry: camera.rideTelemetry,
                                location: camera.rideLocation,
                                track: camera.rideTrack,
                                authorization: camera.rideLocationAuthorization,
                                measurementSystem: .resolved(),
                                levelMonitor: camera.levelMonitor,
                                forceMapRadar: camera.resourceHealth.thermalState == "serious"
                                    || camera.resourceHealth.thermalState == "critical"
                                    || camera.resourceHealth.memoryPressure == "critical",
                                opacity: rideHUDOpacity,
                                isEditing: isRideHUDEditing,
                                videoBounds: CGRect(origin: .zero, size: hudSize),
                                landscapePresentation: multiCameraLandscapePresentation,
                                layout: $rideHUDLayout,
                                selectedWidget: $rideHUDSelectedWidget,
                                onBeginEditing: { beginRideHUDEditing(selecting: $0) },
                                onSelectionChanged: setRideHUDSelection,
                                onLayoutChanged: saveRideHUDLayout
                            )
                            }
                        } else {
                            let width = rideHUDWidth(in: hudProxy.size)
                            RideSpeedometerHUD(
                                telemetry: camera.rideTelemetry,
                                location: camera.rideLocation,
                                authorization: camera.rideLocationAuthorization,
                                measurementSystem: .resolved(),
                                width: width,
                                opacity: rideHUDOpacity
                            )
                            .overlay {
                                if isRideHUDEditing {
                                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                                        .stroke(.yellow, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                                        .frame(width: width)
                                        .allowsHitTesting(false)
                                }
                            }
                            .onGeometryChange(for: CGSize.self) { $0.size } action: { rideHUDSize = $0 }
                            .simultaneousGesture(rideHUDDragGesture(in: hudProxy.size))
                            .simultaneousGesture(rideHUDMagnificationGesture(in: hudProxy.size))
                            .contentShape(Rectangle())
                            .onLongPressGesture(minimumDuration: 0.45) { beginRideHUDEditing() }
                            .onTapGesture { }
                            .accessibilityHint(isRideHUDEditing
                                ? Text("Drag to move. Pinch to resize.")
                                : Text("Touch and hold to edit the HUD."))
                            .accessibilityAction(named: Text("Edit Widget")) { beginRideHUDEditing() }
                            .position(rideHUDCenter(in: hudProxy.size, width: width))
                        }
                    }
                    .ignoresSafeArea()
                    // HUDLNG1003: widgets keep their editing gestures below the camera controls.
                    .zIndex(isRideHUDEditing ? 4 : 2.5)
                    .allowsHitTesting(!previewCustomization.editing)
                    .accessibilityAction(.escape, endRideHUDEditing)
                }

                multiPhotoLayoutMenu(safeTop: safeTop, cameraLayout: cameraLayout, isCreatorPromptEditing: isCreatorPromptEditing)
                    .zIndex(5)

                if camera.settings.mode == .creator {
                    CreatorTeleprompterOverlay(
                        script: $creatorScript,
                        fontSize: creatorFontSize,
                        secondsPerCharacter: creatorSecondsPerCharacter,
                        opacity: creatorOpacity,
                        // PRMCLR1031: the recording is always white text on black, so the reader is too.
                        textColor: .white,
                        backgroundColor: .black,
                        recordingBackgroundColor: .black,
                        isRecording: camera.isRecording,
                        isPreparingRecording: camera.countdown != nil,
                        presentation: creatorPromptPresentation,
                        dimming: creatorPromptDimmingValue,
                        isEditing: $creatorPromptEditing,
                        editorFocused: $creatorEditorFocused,
                        onOpenSettings: {
                            guard !camera.isRecording else { return }
                            showingCreatorSettings = true
                        },
                        onOpenFile: {
                            guard !camera.isRecording else { return }
                            creatorPromptImporting = true
                        }
                    )
                    .modifier(CreatorPromptFileImporter(isPresented: $creatorPromptImporting, script: $creatorScript))
                    .simultaneousGesture(
                        LongPressGesture(minimumDuration: 0.6).onEnded { _ in
                            guard creatorPromptPresentation == .overlay, !camera.isRecording,
                                  camera.countdown == nil, !isCreatorPromptEditing else { return }
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            creatorPromptFrameEditing = true
                        },
                        including: creatorPromptPresentation == .overlay && !isCreatorPromptEditing ? .all : .subviews
                    )
                    .modifier(
                        CreatorPromptLayoutModifier(
                            isEditing: expandsCreatorPrompt,
                            available: creatorPromptAvailable,
                            geometry: creatorPromptGeometry,
                            rotationDegrees: cameraContentRotationDegrees
                        )
                    )
                    // PRMCEN1002: the bounded prompt owns its reading controls
                    // above full-canvas preview/menu positioning layers. PRMEDT1028: the
                    // full-screen editor also sits above the top control rows.
                    .zIndex(isCreatorPromptEditing ? 7.5 : 6)
                }

                if creatorPromptFrameEditing, camera.settings.mode == .creator,
                   creatorPromptPresentation == .overlay, !camera.isRecording {
                    CreatorPromptFrameEditorOverlay(
                        canvas: proxy.size,
                        available: CGRect(
                            x: CGFloat(creatorPromptAvailable.x) * proxy.size.width,
                            y: CGFloat(creatorPromptAvailable.y) * proxy.size.height,
                            width: CGFloat(creatorPromptAvailable.width) * proxy.size.width,
                            height: CGFloat(creatorPromptAvailable.height) * proxy.size.height
                        ),
                        frame: Binding(
                            get: {
                                let r = creatorPromptGeometry.prompt
                                return CGRect(x: CGFloat(r.x) * proxy.size.width, y: CGFloat(r.y) * proxy.size.height,
                                              width: CGFloat(r.width) * proxy.size.width,
                                              height: CGFloat(r.height) * proxy.size.height)
                            },
                            set: { rect in
                                creatorOverlayFrameOverride = CameraOverlayKit.NormalizedRect(
                                    x: Double(rect.minX / max(proxy.size.width, 1)),
                                    y: Double(rect.minY / max(proxy.size.height, 1)),
                                    width: Double(rect.width / max(proxy.size.width, 1)),
                                    height: Double(rect.height / max(proxy.size.height, 1))
                                )
                            }
                        ),
                        onDone: {
                            if let rect = creatorOverlayFrameOverride { commitCreatorOverlayFrame(rect) }
                            creatorPromptFrameEditing = false
                        }
                    )
                    .zIndex(8)
                }

                // DPTMON1018A: live depth-sensor monitor (LiDAR back / TrueDepth front) in every
                // single-camera mode, toggled from the top strip.
                // LIDAR1025: the monitor runs on whichever device can deliver depth. The stored
                // preference survives a camera-side switch, so the overlay is gated on the same
                // per-device predicate as the toggle instead of the preference alone — otherwise a
                // monitor enabled on the back kept drawing over a front image that had no depth.
                if DepthMonitorAvailability.isActive(
                    enabled: camera.settings.depthMonitorEnabled,
                    hasDepthDevice: camera.capability.hasDepthMonitorDevice(
                        at: camera.settings.position, lensID: camera.settings.lensID,
                        zoomFactor: camera.settings.zoomFactor)
                ), !camera.settings.usesMultiCamSession, !isCreatorPromptEditing,
                   camera.settings.mode != .cinematic {  // CINDPT1028: no depth in Cinematic.
                    // DPTMOV1018A: drag to move, pinch to resize (like the HUD widget); placement is kept.
                    GeometryReader { monitorProxy in
                        PortraitDepthMonitorView(store: camera.sensorDriver.depthMonitor, sourceTitle: depthSourceTitle,
                                                 imageScale: depthMonitorScale)
                            // ROTWID1031: turns with the device like the other floating widgets.
                            .rotationEffect(.degrees(cameraContentRotationDegrees))
                            .animation(.easeInOut(duration: 0.2), value: cameraContentRotationDegrees)
                            .onGeometryChange(for: CGSize.self) { $0.size } action: { depthMonitorSize = $0 }
                            .position(x: depthMonitorNormalizedX * monitorProxy.size.width,
                                      y: depthMonitorNormalizedY * monitorProxy.size.height)
                            .simultaneousGesture(depthMonitorDragGesture(in: monitorProxy.size))
                            .simultaneousGesture(depthMonitorMagnificationGesture())
                            .accessibilityHint(Text("Drag to move. Pinch to resize."))
                    }
                    .zIndex(6)
                }
                depthMonitorUnavailableLayer(isCreatorPromptEditing: isCreatorPromptEditing)
                analysisScopesLayer(isCreatorPromptEditing: isCreatorPromptEditing)
                levelingResolutionNoticeLayer
                rawLevelingNoticeLayer
                audioWaveformOverlay(
                    safeTop: safeTop,
                    safeLeading: safeLeading,
                    isCreatorPromptEditing: isCreatorPromptEditing
                )
                .onPreferenceChange(DockedAudioWidgetWidthPreferenceKey.self) { width in
                    if dockedAudioWidgetWidth != width { dockedAudioWidgetWidth = width }
                }
                .zIndex(isWaveformEditing ? 7 : 0)

                if !isCreatorPromptEditing {
                    // OVLZ1029: the overlay editor (zIndex 9) covers the expanded panel while a
                    // grid is edited; the panel comes back when the editor closes. GRIDINVIEW1112: above every
                    // status layer while the grid menu is open.
                    CameraGridMenuLift(
                        state: gridMenu,
                        zIndex: controlsExpanded && editingOverlayGridSlot == nil
                            ? 10
                            : isRideHUDEditing || previewCustomization.editing
                            ? 6
                            : (camera.settings.rideHUDEnabled ? 3 : 0)
                    ) {
                        cameraControlsSurface(
                            isPortrait: portraitLayout,
                            canvasSize: controlsCanvasSize
                        )
                        // Keep toolbar rendering above the HUD, but let outside
                        // touches reach the save-and-finish surface during editing.
                        .allowsHitTesting(!isRideHUDEditing)
                    }
                }

                if previewSurface == .single,
                   !isCreatorPromptEditing,
                   editingOverlayGridSlot == nil,
                   !singleMenuFrame.isEmpty {
                    SensorPreviewFrameMenuOverlay(
                        frame: singleMenuFrame,
                        menu: AnyView(sensorMenu(for: singleSensorRole)),
                        // CRLAYT1006: full-screen Creator preview continues behind
                        // the reader; its settings button belongs to the clear pane.
                        availableFrame: camera.settings.isSingleSensorCreator
                            ? CGRect(
                                x: CGFloat(creatorPromptGeometry.camera.x) * proxy.size.width,
                                y: CGFloat(creatorPromptGeometry.camera.y) * proxy.size.height,
                                width: CGFloat(creatorPromptGeometry.camera.width) * proxy.size.width,
                                height: CGFloat(creatorPromptGeometry.camera.height) * proxy.size.height
                            ) : singleMenuFrameAboveLensStrip
                    )
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                    .zIndex(3)
                    .allowsHitTesting(!isRideHUDEditing && !previewCustomization.editing)
                    .accessibilityHidden(isRideHUDEditing || previewCustomization.editing)
                }

                if camera.settings.usesMultiCamSession, !isCreatorPromptEditing,
                   editingOverlayGridSlot == nil {
                    ZStack {
                        ForEach([MultiCamPreviewPane.front, .back], id: \.self) { pane in
                            if let frame = dualMenuFrames[pane] {
                                SensorPreviewFrameMenuOverlay(frame: dualMenuFrame(frame, pane: pane),
                                    menu: AnyView(sensorMenu(for: camera.dualSensorRole(for: pane), multiPane: pane)),
                                    // FIX26-1028: Creator's reader overlay covers the lower pane; keep its button above it.
                                    availableFrame: creatorOverlayMenuLimit(proxy.size, promptY: Double(creatorPromptGeometry.prompt.y)),
                                    // PIPMENU1018A: in PiP the inset (small) pane's menu moves to its top-right corner
                                    // so it no longer overlaps the main pane's bottom-right menu.
                                    atTop: camera.dualPreviewConfiguration.mode == .pictureInPicture
                                        ? camera.dualPreviewConfiguration.mainPane != pane
                                        : dualMenuFrames.values.contains { $0.maxY <= frame.minY + 1 })
                            }
                        }
                    }
                    // FLTCRN1001: Creator's measured origin uses this surface's
                    // safe-area coordinates; expanding this canvas would shift
                    // its menus upward by the top safe-area inset.
                    .ignoresSafeArea(edges: camera.settings.mode == .creator ? Edge.Set() : .all)
                    .zIndex(3)
                    .allowsHitTesting(!isRideHUDEditing && !previewCustomization.editing)
                    .accessibilityHidden(isRideHUDEditing || previewCustomization.editing)
                }

                if previewSurface == .dualAspect,
                   !isCreatorPromptEditing,
                   let layout = dualAspectMenuLayout {
                    let horizontalCenter = SensorPreviewMenuLayout.center(in: layout.horizontalFrame)
                    let verticalCenter = SensorPreviewMenuLayout.center(in: layout.verticalFrame)
                    let menusOverlap = abs(horizontalCenter.x - verticalCenter.x) < 48
                        && abs(horizontalCenter.y - verticalCenter.y) < 48
                        && layout.verticalFrame.intersects(layout.horizontalFrame)
                    ZStack {
                        SensorPreviewFrameMenuOverlay(frame: layout.verticalFrame,
                            menu: AnyView(sensorMenu(for: camera.dualAspectSensorRole(for: .vertical), pane: .vertical)),
                            atTop: menusOverlap || layout.verticalFrame.minY >= layout.horizontalFrame.maxY - 1)
                        SensorPreviewFrameMenuOverlay(frame: layout.horizontalFrame,
                            menu: AnyView(sensorMenu(for: camera.dualAspectSensorRole(for: .horizontal), pane: .horizontal)),
                            atTop: layout.horizontalFrame.minY >= layout.verticalFrame.maxY - 1)
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                    .zIndex(3)
                    .allowsHitTesting(!isRideHUDEditing && !previewCustomization.editing)
                    .accessibilityHidden(isRideHUDEditing || previewCustomization.editing)
                }

                if supportsCustomPreviewLayout {
                    if previewCustomization.editing && camera.settings.mode != .multiPhoto {
                        let frames = customPreviewFrames
                        ZStack {
                            ForEach(frames.keys.sorted(), id: \.self) { pane in
                                if let frame = frames[pane] {
                                    CameraPreviewPaneEditor(customization: previewCustomization, key: customPreviewKey,
                                        pane: pane, frame: frame, bounds: CGRect(origin: .zero, size: proxy.size))
                                        .zIndex(previewCustomization.zIndex(pane, key: customPreviewKey))
                                }
                            }
                        }
                        .ignoresSafeArea(edges: camera.activeCaptureGraph == .multiCam ? .all : [])
                        .zIndex(4)
                    }
                }

                if let editingOverlayGridSlot {
                    OverlayGridEditorView(
                        slot: editingOverlayGridSlot,
                        initialDocument: overlayGridLibrary.document(for: editingOverlayGridSlot),
                        overlayPhoto: editingOverlayPhoto,
                        controlsBand: singleLensStripFrame,
                        // OVLFIT1029: same aspect-fit rectangle as CameraLevelFramingOverlay below.
                        visibleAspectRatio: previewSurface == .single ? activeSinglePreviewAspectRatio : nil,
                        previewPlacement: singlePreviewPlacement,
                        showsOverlay: Binding(
                            get: { editingOverlayShown },
                            set: { shown in
                                editingOverlayShown = shown
                                // Applies at once, so Cancel also leaves the overlay off/on as chosen.
                                var updated = camera.settings
                                if shown {
                                    updated.overlayGridSlot = editingOverlayGridSlot
                                    updated.overlayShowsGrid = true
                                } else if updated.overlayGridSlot == editingOverlayGridSlot {
                                    updated.overlayShowsGrid = false
                                }
                                camera.applySettings(updated)
                            }
                        ),
                        closesOnEmptyTap: overlayEditorOpenedFromPreview,
                        onCancel: {
                            self.editingOverlayGridSlot = nil
                            self.editingOverlayPhoto = nil
                        },
                        onSave: { document in
                            try saveOverlayGrid(document, in: editingOverlayGridSlot)
                        }
                    )
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .ignoresSafeArea()
                    .zIndex(9)
                }

                ForEach(CameraOverlayGridSlot.allCases) { slot in
                    Text("overlay photo state")
                        .font(.system(size: 1))
                        .foregroundStyle(.clear)
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("shotguide.camera.overlayGrid.photo.state.\(slot.rawValue)")
                        .accessibilityValue(
                            overlayGridPhotoLibrary.configuredSlots.contains(slot)
                                ? "Imported · 50% Opacity" : "None"
                        )
                }

                if LaunchArguments.has(.uiTestModeTransitionDelay) {
                    Text(verbatim: "preview presentation")
                        .font(.system(size: 1))
                        .foregroundStyle(.clear)
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("shotguide.camera.presentation.readback")
                        .accessibilityValue("mode=\(camera.settings.mode.rawValue);surface=\(previewSurface.rawValue);hardware=\(camera.activeCaptureGraph.rawValue);transitioning=\(camera.isModeTransitioning)" as String)
                }

                if LaunchArguments.has(.uiTestSoak) {
                    VStack(spacing: 0) {
                        Text("soak profile")
                            .accessibilityIdentifier("shotguide.soak.appliedProfile")
                            .accessibilityValue(camera.reliabilitySoakAppliedProfileValue)
                        Text("soak result")
                            .accessibilityIdentifier("shotguide.soak.finalResult")
                            .accessibilityValue(camera.reliabilitySoakFinalResultValue)
                        Text("soak waveform")
                            .accessibilityIdentifier("shotguide.soak.waveform")
                            .accessibilityValue(camera.reliabilitySoakWaveformValue)
                    }
                    .font(.system(size: 1))
                    .foregroundStyle(.clear)
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)
                }

                if CameraPerformanceProbe.enabled {
                    if LaunchArguments.has(.uiTestPerformanceManualStart) {
                        Button("Start capture probe") { camera.startPerformanceProbeIfRequested() }
                            .accessibilityIdentifier("shotguide.performance.start")
                            .padding(12)
                            .background(.black)
                    }
                    Text(verbatim: "performance readback")
                        .accessibilityIdentifier("shotguide.performance.readback")
                        .accessibilityValue(camera.performanceReadbackValue)
                        .font(.system(size: 1)).foregroundStyle(.clear)
                        .frame(width: 1, height: 1).allowsHitTesting(false)
                }

                if LaunchArguments.has(.uiTestSessionChurn) {
                    VStack(spacing: 0) {
                        Text("session churn readback")
                            .accessibilityIdentifier("shotguide.sessionChurn.readback")
                            .accessibilityValue(camera.sessionChurnReadbackValue)
                    }
                    .font(.system(size: 1))
                    .foregroundStyle(.clear)
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)
                }

                if LaunchArguments.has(.uiTestMultiPhotoReliability) {
                    VStack(spacing: 0) {
                        Text("multi-photo capability readback")
                            .accessibilityIdentifier("shotguide.multi-photo.capabilityReadback")
                            .accessibilityValue(camera.multiPhotoCapabilityReadbackValue)
                        Text("multi-photo transition readback")
                            .accessibilityIdentifier("shotguide.multi-photo.transitionReadback")
                            .accessibilityValue(camera.multiPhotoTransitionReadbackValue)
                        Text("multi-photo capture readback")
                            .accessibilityIdentifier("shotguide.multi-photo.captureReadback")
                            .accessibilityValue(camera.multiPhotoCaptureReadbackValue)
                        Text("multi-photo Horizon angle readback")
                            .accessibilityIdentifier("shotguide.multi-photo.horizonAngleReadback")
                            .accessibilityValue(camera.multiPhotoHorizonAngleReadbackValue)
                    }
                    .font(.system(size: 1))
                    .foregroundStyle(.clear)
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)
                }

                #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
                // ALLPD1015A: UI runner permissions do not represent the app's TCC state.
                if LaunchArguments.has(.uiTestAppPermissionReadback) {
                    Text("app permission readback")
                        .accessibilityIdentifier("shotguide.camera.permissionReadback")
                        .accessibilityValue("cameraAuthorized=\(AVCaptureDevice.authorizationStatus(for: .video) == .authorized);microphoneGranted=\(AVAudioApplication.shared.recordPermission == .granted)" as String)
                        .font(.system(size: 1))
                        .foregroundStyle(.clear)
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                }
                #endif

                if LaunchArguments.has(.uiTestCaptureReliability) {
                    Text("capture reliability readback")
                        .accessibilityIdentifier("shotguide.capture.reliabilityReadback")
                        .accessibilityValue(camera.captureReliabilityAccessibilityValue)
                        .font(.system(size: 1))
                        .foregroundStyle(.clear)
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                }

                if LaunchArguments.has(.uiTestCameraCapabilityProbe) {
                    Text("camera capability readback")
                        .accessibilityIdentifier("shotguide.camera.capabilityReadback")
                        .accessibilityValue(camera.cameraCapabilityReadbackValue)
                        .font(.system(size: 1))
                        .foregroundStyle(.clear)
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                }

                if LaunchArguments.has(.uiTestResourceCapability) {
                    Text("resource capability readback")
                        .accessibilityIdentifier("shotguide.resource.capabilityReadback")
                        // FLTCRN1001: include the capability order; offscreen rail
                        // buttons can be hidden from accessibility behind the album.
                        .accessibilityValue(camera.resourceAllocationPlanReadbackValue
                            + ";modes=" + camera.availableModes.map(\.rawValue).joined(separator: ","))
                        .font(.system(size: 1))
                        .foregroundStyle(.clear)
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                }

                if LaunchArguments.has(.uiTestSensorBootstrap) {
                    VStack(spacing: 0) {
                        Text("sensor registry readback")
                            .accessibilityIdentifier("shotguide.sensor.registryReadback")
                            .accessibilityValue(camera.sensorRegistryReadbackValue)
                        Text("sensor buffer pool readback")
                            .accessibilityIdentifier("shotguide.sensor.bufferPoolReadback")
                            .accessibilityValue(camera.sensorBufferPoolReadbackValue)
                    }
                    .font(.system(size: 1))
                    .foregroundStyle(.clear)
                    .frame(width: 1, height: 1)
                    .allowsHitTesting(false)
                }

                if LaunchArguments.has(.uiTestOrientation) {
                    Text("camera orientation readback")
                        .accessibilityIdentifier("shotguide.camera.orientationReadback")
                        .accessibilityValue(orientationReadbackValue)
                        .font(.system(size: 1))
                        .foregroundStyle(.clear)
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                }

                captureStatusOverlay
                    .zIndex(camera.countdown != nil ? 7 : 0)
                if camera.settings.mode == .dualAspect,
                   !camera.isCameraUIOnly,
                   !camera.dualAspectLensCaptureEnabled,
                   let reason = camera.dualAspectLensSupport.reason {
                    Text(reason)
                        .font(.footnote.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.black.opacity(0.72), in: Capsule())
                        .padding(.horizontal, 24)
                        .padding(.bottom, 150)
                }
                // UXSTA1024K: a start that is still failing must stay above the expanded settings
                // panel (zIndex 10). While the camera cannot start the panel is unusable, and its
                // full-screen surface would otherwise swallow the retry tap.
                cameraAccessOverlay
                    .zIndex(cameraAccessOverlayZIndex)
                diagnosticsStatusOverlay
                launchRecoveryOverlay
                if showingResourceStatus {
                    CameraResourceStatusPanel(
                        health: camera.resourceHealth,
                        history: camera.resourceHistory,
                        onDismiss: { showingResourceStatus = false }
                    )
                    .frame(maxWidth: 620, maxHeight: 680)
                    .background(.black, in: RoundedRectangle(cornerRadius: 24))
                    .clipShape(RoundedRectangle(cornerRadius: 24))
                    .shadow(color: .black.opacity(0.45), radius: 24)
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .zIndex(10)
                }
            }
            .environmentObject(previewCustomization)
            .coordinateSpace(name: SensorPreviewMenuLayout.coordinateSpace)
            .onAppear {
                recordCameraViewport(proxy, reason: "appear")
            }
            .onChange(of: proxy.size) { _, _ in
                recordCameraViewport(proxy, reason: "size_changed")
            }
            .onChange(of: camera.videoRotationAngle) { _, _ in
                recordCameraViewport(proxy, reason: "rotation_changed")
            }
        }
    }

    private var previewSurface: CameraPreviewSurface {
        CameraPreviewSurface.resolve(mode: camera.settings.mode,
                                     usesMultiCamSession: camera.settings.usesMultiCamSession,
                                     usesDegradedMultiPhotoPreview: camera.usesDegradedMultiPhotoPreview)
    }

    private var nativePreviewReady: Bool {
        camera.hasActiveCaptureSession && !camera.isModeTransitioning
            && camera.activeCaptureGraph.rawValue == previewSurface.rawValue
    }

    private func singleCameraPreview() -> some View {
        GeometryReader { proxy in
            let viewport = singlePreviewViewport(in: proxy)
            let routeDecision = singleCameraPreviewRouteDecision
            let previewBounds = CGRect(origin: .zero, size: viewport.size)
            let isCreatorSingle = camera.settings.mode == .creator && camera.settings.isSingleSensorCreator
            // FIX26-1028 (#17): the single Creator pane fills its width in both reader layouts.
            let fillsCreatorPane = isCreatorSingle
            // The regular crop guide projects onto a source-fit canvas. Creator
            // now fills its pane, so that guide would misstate the saved frame.
            let captureBox = fillsCreatorPane ? nil
                : videoCaptureBox(in: previewBounds) ?? photoCaptureBox(in: previewBounds)
            // FILLW1027: the viewport already has the saved frame's aspect and the screen's width.
            // Aspect-fitting the feed inside it letterboxed whenever the delivered frames had a
            // different aspect (0.5x photo with the software aperture showed a 9:16 image with side
            // bars inside the 4:3 box). Every single preview fills its viewport.
            let displayRotation = singlePreviewDisplayRotation
            let isQuarterTurn = Int(abs(displayRotation.rounded())) % 180 == 90
            let sourceSize = isQuarterTurn
                ? CGSize(width: viewport.height, height: viewport.width)
                : viewport.size
            ZStack {
                if routeDecision.route == .processedFrames {
                    LUTCameraPreview(
                        sensorDriver: camera.sensorDriver,
                        item: camera.activePreviewLUT,
                        portraitLighting: camera.settings.mode == .portrait && camera.settings.photoCodec != .raw
                            && !camera.settings.livePhotoEnabled ? camera.settings.portraitLightingEffect : .natural,
                        portraitLightingIntensity: Double(camera.settings.portraitLightingIntensity),
                        portraitMode: camera.settings.mode == .portrait,
                        intensity: camera.previewLUTIntensity,
                        usesVideoColorProfile: !camera.settings.mode.isPhotoMode,
                        rotationAngle: singleSensorPreviewRotation,
                        usesHorizonLevelRotation: camera.settings.singleCameraMode != .video && camera.settings.mode != .cinematic
                            && camera.sensorRotation(for: singleSensorRole) == .automatic && camera.orientationLock
                            .usesHorizonLevelPreviewRotation(for: camera.settings.mode),
                        mirrored: false,
                        backgroundOnly: false,
                        regionalLUT: camera.activeRegionalLUT,
                        softwareApertureFNumber: camera.activeSoftwareApertureFNumber,
                        fillsBounds: true,
                        coordinateConverter: camera.previewCoordinateConverter,
                        onRendererFailure: camera.reportLUTPreviewFailure
                    )
                } else {
                    CameraPreview(
                        session: camera.previewSession,
                        sensorDriver: camera.sensorDriver,
                        connectionGeneration: camera.singlePreviewGeneration,
                        allowsSessionBinding: nativePreviewReady,
                        onBindingRequest: camera.updateSinglePreviewBinding,
                        fillsBounds: true,
                        mirrored: camera.settings.position == .front && camera.settings.mirrorFrontCamera,
                        rotationAngle: singleSensorPreviewRotation,
                        usesHorizonLevelRotation: camera.settings.singleCameraMode != .video && camera.settings.mode != .cinematic && camera.sensorRotation(for: singleSensorRole) == .automatic && camera.orientationLock
                            .usesHorizonLevelPreviewRotation(for: camera.settings.mode),
                        coordinateConverter: camera.previewCoordinateConverter,
                        videoDeviceID: camera.capability.activeVideoDeviceID
                    )
                }
                // ZEBFIT1030: the analysis layer lives in the preview's own stack, so it gets the same
                // frame, display rotation and Level transform as the picture by construction. It was
                // laid out in the outer reader before, whose safe-area canvas differs from this one.
                if camera.settings.histogramEnabled
                    || camera.settings.zebraEnabled
                    || camera.settings.focusPeakingEnabled
                    || camera.settings.waveformEnabled
                    || camera.settings.rgbParadeEnabled
                    || camera.settings.vectorscopeEnabled {
                    CameraAnalysisOverlay(
                        sensorDriver: camera.sensorDriver,
                        visibleAspectRatio: sourceSize.width / max(sourceSize.height, 1),
                        rotationAngle: singleSensorPreviewRotation,
                        histogramEnabled: camera.settings.histogramEnabled,
                        zebraEnabled: camera.settings.zebraEnabled,
                        focusPeakingEnabled: camera.settings.focusPeakingEnabled,
                        waveformEnabled: camera.settings.waveformEnabled,
                        rgbParadeEnabled: camera.settings.rgbParadeEnabled,
                        vectorscopeEnabled: camera.settings.vectorscopeEnabled
                    )
                    .allowsHitTesting(false)
                }
            }
            // PHZLOCK91E preview: in a photo mode with Horizon Lock on, level
            // the LIVE preview by the same shutter-time roll convention used for
            // the saved still, so what you see matches what you get. Applied as
            // a view transform (rotate about centre at the native fit)
            // BEFORE .clipped(), so it works on either preview
            // path (hardware layer or MTKView) without rerouting. Video keeps
            // its per-frame pipeline and is excluded here.
            .modifier(
                PhotoHorizonPreviewLevel(
                    monitor: camera.levelMonitor.previewRoll,
                    active: (camera.settings.mode.isPhotoMode
                        && camera.settings.horizonLockMode.isEnabled
                        && camera.settings.photoCodec != .raw
                        && !camera.settings.livePhotoEnabled)
                        || showsVideoHorizonSensorPreview,
                    fixedCropRadians: showsVideoHorizonSensorPreview
                        ? videoHorizonFixedCropRadians : camera.settings.photoFixedCropRadians
                )
            )
            // LEVVIEW1031: "Cropped view" magnifies the leveled frame to the saved crop.
            .modifier(
                HorizonZoomToRaster(
                    monitor: camera.levelMonitor.previewRoll,
                    active: horizonLevelViewCropped && (showsVideoHorizonSensorPreview || showsPhotoHorizonCrop),
                    raster: showsVideoHorizonSensorPreview
                        ? camera.processedPreviewRaster : photoCaptureSourceRaster,
                    fixedCropRadians: showsVideoHorizonSensorPreview
                        ? videoHorizonFixedCropRadians : camera.settings.photoFixedCropRadians
                )
            )
            // The save path rotates the source first, then crops an aligned
            // rectangle. Keep that rectangle out of the leveling transform.
            .overlay {
                photoHorizonCropOverlay(in: CGRect(origin: .zero, size: sourceSize))
            }
            .frame(width: sourceSize.width, height: sourceSize.height)
            .rotationEffect(.degrees(displayRotation))
            .frame(width: viewport.width, height: viewport.height)
            .overlay {
                if camera.settings.mode == .portrait, camera.settings.portraitEffects.compositionGuideEnabled {
                    PortraitCompositionGuide(contentRotationDegrees: cameraContentRotationDegrees)
                }
            }
            // APRPOR1017B: exposes the fitted viewport size to UI tests; not hit-testable.
            .overlay {
                Color.clear
                    .frame(width: viewport.width, height: viewport.height)
                    .allowsHitTesting(false)
                    .accessibilityElement(children: .ignore)
                    .accessibilityIdentifier("shotguide.camera.singlePreviewViewport")
                    .accessibilityHidden(false)
            }
            .onAppear {
                recordSingleCameraPreviewRoute(routeDecision)
                recordSinglePreviewDisplayRotation(displayRotation, sourceSize: sourceSize, viewport: viewport)
            }
            .onChange(of: routeDecision) { _, decision in
                recordSingleCameraPreviewRoute(decision)
            }
            .onChange(of: displayRotation) { _, angle in
                recordSinglePreviewDisplayRotation(angle, sourceSize: sourceSize, viewport: viewport)
            }
            .clipped()
            .contentShape(Rectangle())
            .overlay {
                ZStack {
                    if let captureBox {
                        Path { path in
                            path.addRect(CGRect(origin: .zero, size: viewport.size))
                            path.addRect(captureBox)
                        }
                        .fill(.black.opacity(0.6), style: FillStyle(eoFill: true))
                        .allowsHitTesting(false)
                        Rectangle()
                            .fill(.clear) // PRVZM1015A: retain saved-frame bounds without a yellow outline.
                            .frame(width: captureBox.width, height: captureBox.height)
                            .position(x: captureBox.midX, y: captureBox.midY)
                            .allowsHitTesting(false)
                            .accessibilityIdentifier("shotguide.camera.capture.crop")
                            .accessibilityLabel("Saved capture area")
                            .accessibilityValue((videoCaptureCropSize ?? uprightPhotoCaptureOutputSize).map { "\(Int($0.width)) × \(Int($0.height))" } ?? "")
                    }
                    if camera.settings.mode == .portrait {
                        if let size = uprightPhotoCaptureOutputSize {
                            let portraitOutputTitle = camera.settings.horizonLockMode.isEnabled
                                && camera.settings.photoCodec != .raw
                                && !camera.settings.livePhotoEnabled
                                ? "Leveled output · \(Int(size.width)) × \(Int(size.height))" + (photoLevelingPercent.map { " · \($0)%" } ?? "")
                                : "Native output · \(Int(size.width)) × \(Int(size.height)) · crop loss unknown"
                            Rectangle()
                                .fill(.clear) // PRVZM1015A: retain saved-frame bounds without a yellow outline.
                                .allowsHitTesting(false)
                                .accessibilityLabel("Native portrait output boundary")
                                .accessibilityValue("\(Int(size.width)) × \(Int(size.height))")
                            Text(portraitOutputTitle)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(.black.opacity(0.72), in: Capsule())
                                // PHRES2801: top of the preview, clear of the grid centre.
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                                .padding(.top, 12)
                                .allowsHitTesting(false)
                                .accessibilityIdentifier("shotguide.camera.crop.nativePortrait")
                        } else {
                            nativeCropPendingLabel
                        }
                    // NOTICE1030: the leveled size is read in the bottom resolution row; this top
                    // slot is only for short alerts, so no "Leveled output" pill here.
                    } else if camera.settings.mode == .photo,
                              camera.settings.photoCodec == .raw || camera.settings.livePhotoEnabled {
                        Rectangle()
                            .fill(.clear) // PRVZM1015A: retain saved-frame bounds without a yellow outline.
                            .allowsHitTesting(false)
                        // NOTICE1031: the top slot is only for short alerts, so no RAW / Live Photo pill.
                    } else if nativeCaptureCropBoundaryPending {
                        nativeCropPendingLabel
                    }
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
                        .accessibilityElement(children: .ignore)
                        .accessibilityIdentifier("shotguide.camera.single.viewport")
                        .accessibilityValue(LaunchArguments.has(.uiTestOrientation)
                            ? "displayRotation=\(Int(displayRotation))" : "")
                        .accessibilityLabel("Camera preview")
                    if let focusPoint {
                        FocusReticle()
                            .position(focusPoint)
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { location in
                    guard captureBox?.contains(location) != false else { return }
                    let sourcePoint = singlePreviewSourcePoint(
                        from: location,
                        viewport: viewport,
                        sourceSize: sourceSize,
                        rotation: displayRotation
                    )
                    guard let devicePoint = camera.previewCoordinateConverter
                        .captureDevicePoint(fromLayerPoint: sourcePoint) else { return }
                    focusPoint = location
                    camera.focusAndExpose(atDevicePoint: devicePoint)
                    focusClearTask?.cancel()
                    focusClearTask = Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1))
                        guard !Task.isCancelled else { return }
                        focusPoint = nil
                    }
                }
            }
            // FLTCRN1001: read the rendered viewport in the controls' space;
            // its safe-area/Creator canvas can differ from the outer reader.
            .onGeometryChange(for: CGRect.self) { geometry in
                let rendered = geometry.frame(in: .named(SensorPreviewMenuLayout.coordinateSpace))
                // The dimmed margins outside a saved-area guide are not part
                // of the active preview surface.
                return captureBox?.offsetBy(dx: rendered.minX, dy: rendered.minY) ?? rendered
            } action: { frame in
                singleMenuFrame = frame
            }
            .position(x: viewport.midX, y: viewport.midY)
        }
    }

    private var singleCameraPreviewRouteDecision: SingleCameraPreviewRouteDecision {
        let decision = SingleCameraPreviewRoutePolicy.resolve(
            mode: camera.settings.singleCameraMode,
            hasPreviewLUT: camera.activePreviewLUT != nil,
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
    private var singlePreviewDisplayRotation: Double {
        if camera.settings.mode.isPhotoMode {
            return UIDevice.current.userInterfaceIdiom == .phone && camera.orientationLock == .automatic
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
        if UIDevice.current.userInterfaceIdiom == .phone, camera.orientationLock == .automatic {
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

    private func singlePreviewSourcePoint(
        from displayPoint: CGPoint,
        viewport: CGRect,
        sourceSize: CGSize,
        rotation: Double
    ) -> CGPoint {
        let normalizedDisplay = CGPoint(
            x: displayPoint.x / max(viewport.width, 1),
            y: displayPoint.y / max(viewport.height, 1)
        )
        let normalizedSource = CameraSourceToDisplayTransform(
            rotationDegrees: rotation,
            mirrorsHorizontally: false
        ).sourcePoint(fromDisplayPoint: normalizedDisplay)
        return CGPoint(
            x: normalizedSource.x * sourceSize.width,
            y: normalizedSource.y * sourceSize.height
        )
    }

    private func recordSinglePreviewDisplayRotation(
        _ angle: Double,
        sourceSize: CGSize,
        viewport: CGRect
    ) {
        CameraDiagnostics.shared.record("single_preview_display_rotation", fields: [
            "angle": String(angle),
            "source_size": "\(Int(sourceSize.width))x\(Int(sourceSize.height))",
            "viewport_size": "\(Int(viewport.width))x\(Int(viewport.height))",
            "physical_orientation": camera.physicalDeviceOrientation.rawValue
        ])
    }

    private func recordSingleCameraPreviewRoute(_ decision: SingleCameraPreviewRouteDecision) {
        CameraDiagnostics.shared.record("single_preview_route_decision", fields: [
            "route": decision.route.rawValue,
            "mode": camera.settings.mode.rawValue,
            "has_preview_lut": String(decision.hasPreviewLUT),
            "has_regional_lut": String(decision.hasRegionalLUT),
            "horizon_lock_enabled": String(decision.horizonLockEnabled),
            "portrait_lighting_enabled": String(decision.portraitLightingEnabled),
            "renderer_failed": String(camera.lutPreviewRendererFailed)
        ])
    }

    /// FILLW1027 follow-up: a frame that runs under the zoom rail (16:9 video, cinematic) put the
    /// settings button on top of the flip button. Keep the button inside the part of the preview
    /// that sits above the lens strip. Both frames are measured in the surface coordinate space.
    /// GRIDPLACE1112: the grid, its tap band and the editor follow the drawn single preview, which sits below the
    /// top bar rather than centred in the screen. Other surfaces keep the centred fit.
    private var singlePreviewPlacement: CameraPreviewPlacement? {
        guard previewSurface == .single, !singleMenuFrame.isEmpty else { return nil }
        return CameraPreviewPlacement(frame: singleMenuFrame, coordinateSpace: SensorPreviewMenuLayout.coordinateSpace)
    }

    private var singleMenuFrameAboveLensStrip: CGRect? {
        guard !singleLensStripFrame.isEmpty else { return nil }
        let maxY = singleLensStripFrame.minY - CameraSinglePreviewLayout.controlClearance
        guard maxY > singleMenuFrame.minY + CameraPreviewMenuPlacement.controlSize else { return nil }
        return CGRect(
            x: singleMenuFrame.minX, y: singleMenuFrame.minY,
            width: singleMenuFrame.width, height: min(singleMenuFrame.maxY, maxY) - singleMenuFrame.minY
        )
    }

    private func singlePreviewViewport(in proxy: GeometryProxy) -> CGRect {
        let size = proxy.size
        if camera.settings.mode == .creator && camera.settings.isSingleSensorCreator {
            // CRTOVR1005: single Creator's canvas spans the whole screen,
            // including the area behind the prompt. Use that full viewport;
            // CameraPreview's existing fill mapping crops the live image to it.
            return CGRect(origin: .zero, size: size)
        }
        let rendered = proxy.frame(in: .named(SensorPreviewMenuLayout.coordinateSpace))
        let controlsTop = singleLensStripFrame.isEmpty ? nil
            : singleLensStripFrame.minY - rendered.minY
        // TOPCLR1025: a 16:9 frame is tall enough to ride up behind the action
        // bar. Keep the image inside the band below the measured top chrome.
        let controlsBottom = singleTopBarFrame.isEmpty ? nil
            : singleTopBarFrame.maxY - rendered.minY
        return CameraSinglePreviewLayout.viewport(
            in: CGRect(origin: .zero, size: size),
            aspectRatio: activeSinglePreviewAspectRatio ?? 0.75,
            controlsTop: controlsTop,
            controlsBottom: controlsBottom
        )
    }

    private var singleSensorRole: MultiCameraRole {
        camera.activeSensorRole
    }

    private var customPreviewKey: String {
        camera.settings.mode == .multiPhoto ? "photo" : (previewSurface == .dualAspect ? "aspect" : "multi")
    }

    private var customPreviewFrames: [String: CGRect] {
        if previewSurface == .dualAspect, let layout = dualAspectMenuLayout {
            return ["vertical": layout.verticalFrame, "horizontal": layout.horizontalFrame]
        }
        return Dictionary(uniqueKeysWithValues: dualMenuFrames.map { ($0.key.rawValue, dualMenuFrame($0.value, pane: $0.key)) })
    }

    private var supportsCustomPreviewLayout: Bool {
        camera.settings.mode != .creator && (camera.settings.usesMultiCamSession
            || camera.settings.mode == .dualAspect || camera.settings.mode == .multiPhoto)
    }

    @ViewBuilder
    private func customPreviewLayoutMenu(close: @escaping () -> Void) -> some View {
        if previewCustomization.editing {
            Button("Done") {
                previewCustomization.finish()
                close()
            }
        } else {
            Button("Custom") {
                previewCustomization.select(customPreviewKey, custom: true)
                close()
            }
            Button("Edit Layout") {
                previewCustomization.select(customPreviewKey, custom: true)
                previewCustomization.editing = true
                close()
            }
            Button("Reset Layout") {
                previewCustomization.reset(customPreviewKey)
                close()
            }
            Button("Use Preset") {
                previewCustomization.select(customPreviewKey, custom: false)
                close()
            }
        }
    }

    private func creatorOverlayMenuLimit(_ size: CGSize, promptY: Double) -> CGRect? {
        guard camera.settings.mode == .creator, !camera.settings.isSingleSensorCreator,
              creatorPromptPresentation == .overlay else { return nil }
        return CGRect(x: 0, y: 0, width: size.width,
                      height: CGFloat(promptY) * size.height)
    }

    private func dualMenuFrame(_ frame: CGRect, pane: MultiCamPreviewPane) -> CGRect {
        let configuration = camera.dualPreviewConfiguration
        // FLTCRN1001: Creator fills its pane and positions the whole canvas
        // separately from the screen's controls. Convert the native local rect.
        if camera.settings.mode == .creator {
            return frame.offsetBy(dx: multiPreviewOrigin.x, dy: multiPreviewOrigin.y)
        }
        if configuration.mode == .pictureInPicture && configuration.mainPane != pane { return frame }
        let resolution = pane == .front ? camera.settings.dualFrontVideoResolution : camera.settings.dualBackVideoResolution
        let driver = pane == .front ? camera.dualFrontSensorDriver : camera.dualBackSensorDriver
        let angle = camera.dualPaneRotation(for: pane).videoRotationAngle
            ?? driver.orientationResolutionSnapshot?.previewRotationDegrees
            ?? Double(camera.videoRotationAngle)
        let portrait = Int(angle.rounded()) % 180 != 0
        let applied = camera.appliedDualVideoConfiguration
        let width = pane == .front ? applied?.frontWidth : applied?.backWidth
        let height = pane == .front ? applied?.frontHeight : applied?.backHeight
        let ratio = if let width, let height, width > 0, height > 0 {
            CGFloat(width) / CGFloat(height)
        } else {
            resolution.isAutomatic ? 16.0 / 9.0 : CGFloat(resolution.width) / CGFloat(resolution.height)
        }
        return AVMakeRect(aspectRatio: CGSize(width: portrait ? min(ratio, 1 / ratio) : max(ratio, 1 / ratio), height: 1), insideRect: frame)
    }

    private func rideHUDVideoBounds(in size: CGSize) -> CGRect {
        // HUDVPT1009: the map belongs to the image, not the full-screen controls.
        let canvas = CGRect(origin: .zero, size: size)
        let image: CGRect
        if previewSurface == .dualAspect, let layout = dualAspectMenuLayout {
            image = layout.verticalFrame.union(layout.horizontalFrame)
        } else if camera.dualPreviewConfiguration.mode == .pictureInPicture {
            let pane = camera.dualPreviewConfiguration.mainPane
            image = dualHUDVideoFrames[pane]
                ?? dualMenuFrame(dualMenuFrames[pane] ?? canvas, pane: pane)
        } else {
            image = dualHUDVideoFrames.values.reduce(CGRect.null) { bounds, frame in
                bounds.union(frame)
            }
        }
        let clipped = image.intersection(canvas)
        return clipped.isNull || clipped.isEmpty ? canvas : clipped
    }

    private func multiVideoOutputPixelSize(for pane: MultiCamPreviewPane) -> CGSize? {
        guard camera.appliedDualVideoConfiguration != nil else { return nil }
        let source = camera.dualPaneOutputSize(for: pane)
        guard source.width > 0, source.height > 0 else { return nil }
        let output: CGSize
        if camera.settings.horizonLockMode.isEnabled {
            let dimensions = HorizonLockGeometry.outputDimensions(
                width: Int(source.width),
                height: Int(source.height),
                maximumCorrectionDegrees: camera.settings.videoFixedCropDegrees
            )
            output = CGSize(width: dimensions.width, height: dimensions.height)
        } else {
            output = source
        }
        let angle = camera.dualPaneRotationAngle(for: pane)
        return Int(angle.rounded()) % 180 == 90
            ? CGSize(width: output.height, height: output.width) : output
    }

    private var singleSensorPreviewRotation: CGFloat {
        camera.previewRotationAngle(for: singleSensorRole)
    }

    private func sensorVideoOptions(for role: MultiCameraRole, pane: DualAspectPreviewPane?) -> [DualCaptureVideoOption] {
        if let pane { return camera.dualAspectVideoOptions(for: pane) }
        if camera.settings.usesMultiCamSession {
            return role == .front ? camera.availableDualFrontVideoOptions : camera.availableDualBackVideoOptions
        }
        let settings = camera.settings
        if settings.mode == .video {
            return VideoCombinationFormatPolicy.options(settings: settings, capability: camera.capability)
        }
        let deviceID = settings.lensID ?? camera.capability.activeVideoDeviceID
        // FIX26-1028 (#1, #3, #4): cinematic formats live on the virtual (auto-switching)
        // device, not on the physical lens the menu lists, and the capture side picks the
        // device from the zoom. List every cinematic format on this side instead.
        let cinematic = settings.mode == .cinematic
        guard cinematic || deviceID != nil else { return [] }
        let automaticVideo = settings.mode == .video && settings.lensID == nil
        let rates: [Double] = switch settings.mode {
        case .slowMotion: [120, 240]
        case .spatialVideo, .timeLapse: [30]
        case .cinematic: [24, 25, 30, 60]
        default: [24, 25, 30, 48, 50, 60, 120, 240]
        }
        return Array(Set(camera.capability.formats.filter {
            $0.position == settings.position
                && (cinematic ? $0.supportsCinematicVideo : (automaticVideo || $0.deviceID == deviceID))
                && $0.supportsStandardVideoColor(hdrEnabled: settings.hdrEnabled)
                && (settings.mode != .spatialVideo || $0.supportsSpatialVideo)
        }.flatMap { format in
            VideoModeSelectionPolicy.frameRateOptions(for: settings.mode, candidates: rates,
                minimum: format.minimumFrameRate, maximum: format.maximumFrameRate,
                cinematicMinimum: format.cinematicMinimumFrameRate,
                cinematicMaximum: format.cinematicMaximumFrameRate).map {
                DualCaptureVideoOption(
                    resolution: CaptureVideoResolution(width: format.width, height: format.height),
                    frameRate: $0,
                    width: format.width,
                    height: format.height
                )
            }
        }))
    }

    private var videoSensorAppliedStatus: String? {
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

    private func sensorMenu(for role: MultiCameraRole, pane: DualAspectPreviewPane? = nil, multiPane: MultiCamPreviewPane? = nil) -> some View {
        let menuID = multiPane.map { $0.rawValue } ?? pane.map { "dualAspect.\($0.rawValue)" } ?? role.rawValue
        let photo = camera.settings.mode.isPhotoMode
        let multiPhoto = camera.settings.mode == .multiPhoto
        // UIMIN1017A: aspect applies to the single-sensor still modes only.
        let dual = camera.settings.usesMultiCamSession
        // ACTFMT1027: Video uses the same Aspect Ratio row, so 16:9 can be chosen again.
        let offersVideoAspectChoice = camera.settings.mode == .video && !dual
        let offersAspectChoice = (!multiPhoto
            && (camera.settings.mode == .photo || camera.settings.mode == .portrait))
            || offersVideoAspectChoice
        let showsRotationMenu: Bool
        switch camera.settings.mode {
        // FIX26-1028 (#12, #18): Multi Photo and Creator are fixed to Auto.
        case .video, .slowMotion, .timeLapse, .cinematic, .multiPhoto, .creator:
            showsRotationMenu = false
        default:
            showsRotationMenu = true
        }
        let sensors = previewSensorLenses(for: role, pane: pane)
        // SNSMNU1028A: the menu never reads "—"; an unlisted or missing id falls back to a listed lens.
        let selectedSensorID = SensorMenuPolicy.selectedID(
            preferred: [multiPane.map { $0 == .front ? camera.settings.dualFrontLensID : camera.settings.dualBackLensID }
                ?? selectedPreviewSensorID(for: role, pane: pane, sensors: sensors),
                        camera.capability.zoomReadback.activeLensID],
            listed: sensors.map(\.id))
        let portrait = pane.map { $0 == .vertical } ?? (Int((multiPane.map { camera.dualPaneRotationAngle(for: $0) } ?? camera.previewRotationAngle(for: role)).rounded()) % 180 != 0)
        let options = multiPane.map { $0 == .front ? camera.availableDualFrontVideoOptions : camera.availableDualBackVideoOptions } ?? sensorVideoOptions(for: role, pane: pane)
        let videoResolution = pane.map { camera.dualAspectPreviewConfiguration.resolution(for: $0) }
            ?? (dual
                ? (multiPane == .front
                    ? camera.settings.dualFrontVideoResolution
                    : camera.settings.dualBackVideoResolution)
                : camera.settings.videoResolution)
        let frameRate = pane.map { camera.dualAspectPreviewConfiguration.frameRate(for: $0) }
            ?? (dual
                ? (multiPane == .front
                    ? camera.settings.dualFrontFrameRate
                    : camera.settings.dualBackFrameRate)
                : camera.settings.frameRate)
        let photoResolution = multiPhoto ? camera.multiPhotoResolution(for: role) : camera.settings.photoResolution
        let photoResolutions = multiPhoto ? camera.supportedMultiPhotoResolutions(for: role) : camera.capability.supportedPhotoResolutions
        let captureGeometryStatus: String? = {
            if multiPhoto {
                if let size = camera.multiPhotoPreviewCaptureResolutions[role], size.width > 0, size.height > 0 {
                    let requestedSize = camera.settings.photoCodec == .raw
                        ? nil : CGSize(width: photoResolution.width, height: photoResolution.height)
                    let resized = PhotoRasterGeometry.resizedSize(source: size, requested: requestedSize)
                    if camera.settings.horizonLockMode.isEnabled, camera.settings.photoCodec != .raw {
                        guard let roll = camera.levelMonitor.gravityRollRadians, roll.isFinite else {
                            return "Output size · Pending shutter roll\nCrop boundary · Centered Horizon crop"
                        }
                        let output = abs(roll) > 0.5 * .pi / 180
                            ? HorizonLeveling.outputDimensions(
                                width: Int(resized.width), height: Int(resized.height), rollRadians: roll
                            ) : resized
                        return "Estimated leveled output · \(Int(output.width)) × \(Int(output.height))"
                    }
                    return "Estimated output · \(Int(resized.width)) × \(Int(resized.height))\nCrop boundary · Pending native output geometry"
                }
                return "Applied capture size · Pending\nRequested · \(photoResolution.displayLabel(portrait: portrait))"
            }
            if camera.settings.mode == .photo {
                if let size = uprightPhotoCaptureOutputSize {
                    if camera.settings.photoCodec == .raw {
                        return "Original RAW · \(Int(size.width)) × \(Int(size.height))\nCrop boundary · Unknown"
                    }
                    if camera.settings.livePhotoEnabled {
                        return "Live Photo native output · \(Int(size.width)) × \(Int(size.height))\nCrop boundary · Unknown"
                    }
                    return "Prepared output · \(Int(size.width)) × \(Int(size.height))"
                }
                return "Current output · Pending photo dimensions"
            }
            if camera.settings.mode == .spatialPhoto {
                return "Output dimensions · Pending native capture geometry"
            }
            if let multiPane {
                let label = multiPane == .front ? "Front" : "Back"
                guard let size = multiVideoOutputPixelSize(for: multiPane) else {
                    return "\(label) output · Pending applied format"
                }
                return camera.settings.horizonLockMode.isEnabled
                    ? "\(label) corrected output · \(Int(size.width)) × \(Int(size.height))"
                    : "\(label) applied output · \(Int(size.width)) × \(Int(size.height))"
            }
            if camera.settings.mode == .spatialVideo {
                return "Spatial video output · Pending native crop boundary"
            }
            if camera.settings.mode == .portrait {
                if let size = uprightPhotoCaptureOutputSize {
                    if camera.settings.horizonLockMode.isEnabled,
                       camera.settings.photoCodec != .raw,
                       !camera.settings.livePhotoEnabled {
                        return "Portrait leveled output · \(Int(size.width)) × \(Int(size.height))"
                    }
                    return "Portrait native output · \(Int(size.width)) × \(Int(size.height))\nCrop loss · Unknown"
                }
                return "Portrait output · Pending native capture dimensions"
            }
            return nil
        }()
        let combinedAppliedStatus = [
            pane.flatMap { camera.dualAspectAppliedStatus(for: $0) },
            multiPane.flatMap { camera.dualAppliedStatus(for: $0) },
            videoSensorAppliedStatus,
            captureGeometryStatus
        ].compactMap { $0 }.joined(separator: "\n")
        let resolutionGroups = Dictionary(grouping: options) { option in
            "\(max(option.resolution.width, option.resolution.height))x\(min(option.resolution.width, option.resolution.height))"
        }
        let menuVideoResolutions = resolutionGroups.values.compactMap { group in
            group.max { $0.frameRate < $1.frameRate }?.resolution
        }
        // Video's combination policy owns its minimum resolution and Action
        // exceptions. Preserve the existing 1080p floor for other video modes
        // and Multi Photo.
        // HZFIX1029: with Horizon on, every row shows the size it actually saves: photos at an
        // explicit resolution and videos are cropped for the fixed leveling angle.
        let horizonOn = camera.settings.horizonLockMode.isEnabled && !multiPhoto
        let fixedAngle = camera.settings.horizonFixedCropAngle
        let videoAuto = !photo && camera.settings.videoHorizonAutoFit
        let singlePhoto = camera.settings.mode == .photo
        // Photo rows show only the fixed size (user: no "original → cropped" arrow); video rows
        // keep the arrow so the FPS suffix still reads as the sensor format.
        func leveledLabel(_ label: String, width: Int, height: Int, degrees: Double, sizeOnly: Bool = false) -> String {
            let out = HorizonLockGeometry.outputDimensions(width: width, height: height,
                                                           maximumCorrectionDegrees: degrees)
            guard out.width > 0, out.height > 0 else { return label }
            let (w, h) = portrait ? (min(out.width, out.height), max(out.width, out.height))
                : (max(out.width, out.height), min(out.width, out.height))
            return sizeOnly ? "\(w) × \(h)" : "\(label) → \(w) × \(h)"
        }
        // LEVELMENU1030 / LEVELVID1031: the Leveling page (Auto fit and the fixed angles) exists in Photo,
        // Multi Photo and every video-type mode (Video, Creator, Cinematic, Multi Camera), because the
        // saved crop of a video depends on the same fixed angle.
        let horizonAny = camera.settings.horizonLockMode.isEnabled
        let angleRows: [SensorPreviewMenuOption] = horizonAny && (singlePhoto || multiPhoto || !photo)
            ? (multiPhoto ? [] : [SensorPreviewMenuOption(id: "horizonAngle.auto", title: "Auto fit")])
                + HorizonFixedCropAngle.allCases.map { angle in
                    .init(id: "horizonAngle.\(angle.rawValue)",
                          title: angle.title)
                }
            : []
        let resolutions: [SensorPreviewMenuOption] = (photo
            ? photoResolutions
                .filter { !multiPhoto || $0.atLeastHD1080 }
                .map { resolution in
                    // MORE1026A: photo and portrait fold the intermediate rasters
                    // (and 24MP on the back sensor) behind "More…"; Multi Photo
                    // keeps the size rule only.
                    let group: SensorPreviewMenuOption.Group = resolution.belongsBehindMoreResolutionPage(
                        mode: camera.settings.mode,
                        position: camera.settings.position
                    ) ? .low : .standard
                    let label = resolution.displayLabel(portrait: portrait)
                    return .init(
                        id: resolution.rawValue,
                        title: horizonAny && (singlePhoto || multiPhoto)
                            ? leveledLabel(label, width: resolution.width, height: resolution.height,
                                           degrees: Double(fixedAngle.rawValue), sizeOnly: true)
                            : label,
                        group: group
                    )
                }
            : CaptureVideoResolution.sortedUnique(menuVideoResolutions)
                .filter { camera.settings.mode == .video || $0.atLeastHD1080 }
                .map { resolution in
                let maximumFPS = options.filter { max($0.resolution.width, $0.resolution.height) == max(resolution.width, resolution.height) && min($0.resolution.width, $0.resolution.height) == min(resolution.width, resolution.height) }.map(\.frameRate).max() ?? 0
                let label = horizonAny
                    ? leveledLabel(resolution.displayLabel(portrait: portrait), width: resolution.width,
                                   height: resolution.height, degrees: camera.settings.videoFixedCropDegrees, sizeOnly: true)
                    : resolution.displayLabel(portrait: portrait)
                return .init(
                    id: resolution.rawValue,
                    title: "\(label) · Up to \(Int(maximumFPS)) FPS",
                    // FIX26-1028 (#5, #7): the video More page is an explicit list per side.
                    group: resolution.belongsBehindMoreResolutionPage(
                        position: multiPane == .front ? .front : camera.settings.position
                    ) ? .low : .standard
                )
            })
        // FIX26-1028: the sensor advertises both orientations of a raster, so the front photo list
        // showed "1080 × 1920" and "2160 × 3840" twice. One entry per label, keeping the selected one.
        var seenResolutionTitles = Set<String>()
        let selectedResolutionKey = photo ? photoResolution.rawValue : nil
        let uniqueResolutions = resolutions
            .sorted { ($0.id == selectedResolutionKey ? 0 : 1) < ($1.id == selectedResolutionKey ? 0 : 1) }
            .filter { seenResolutionTitles.insert($0.title).inserted }
        let orderedResolutions = resolutions.filter { option in uniqueResolutions.contains { $0.id == option.id } }
        return SensorPreviewMenuView(
            sensorID: menuID,
            sensorOptions: sensors.map { .init(id: $0.id, title: sensorTitle($0)) },
            selectedSensorID: selectedSensorID,
            resolutionOptions: orderedResolutions,
            selectedResolutionID: photo ? photoResolution.rawValue : (menuVideoResolutions.first { max($0.width, $0.height) == max(videoResolution.width, videoResolution.height) && min($0.width, $0.height) == min(videoResolution.width, videoResolution.height) }
                ?? menuVideoResolutions.max { Int64($0.width) * Int64($0.height) < Int64($1.width) * Int64($1.height) }
                ?? videoResolution).rawValue,
            frameRateOptions: Array(Set(options.filter { camera.settings.mode == .video || videoResolution.isAutomatic || VideoModeSelectionPolicy.sameRaster($0.width, $0.height, as: videoResolution.width, videoResolution.height) }.map(\.frameRate))).sorted().map {
                .init(id: String($0), title: "\(Int($0)) FPS")
            },
            selectedFrameRateID: String(frameRate),
            rotationOptions: CameraSensorRotation.allCases.map { .init(id: $0.rawValue, title: $0.title) },
            selectedRotationID: (multiPane.map { camera.dualPaneRotation(for: $0) } ?? pane.map { camera.dualAspectPaneRotation(for: $0) } ?? camera.sensorRotation(for: role)).rawValue,
            appliedStatus: combinedAppliedStatus.isEmpty ? nil : combinedAppliedStatus,
            showsFrameRate: !photo,
            showsRotation: showsRotationMenu,
            onSensorSelected: { id in
                guard let lens = sensors.first(where: { $0.id == id }) else { return }
                if let pane {
                    camera.setDualAspectLens(lens.id, pane: pane)
                } else if multiPhoto, let targetRole = multiPhotoRole(for: lens) {
                    var order = multiPhotoRoleOrder.filter(camera.multiPhotoRoles.contains)
                    order.append(contentsOf: camera.multiPhotoRoles.filter { !order.contains($0) })
                    guard let sourceIndex = order.firstIndex(of: role),
                          let targetIndex = order.firstIndex(of: targetRole) else { return }
                    order.swapAt(sourceIndex, targetIndex)
                    multiPhotoRoleOrder = order
                    // MPSWAP1028: in a custom layout the slots are stored per sensor; trade them
                    // so the chosen sensor appears in this slot and the old one moves away.
                    previewCustomization.swapPanes(role.rawValue, targetRole.rawValue, key: "photo")
                    camera.preferMultiPhotoCaptureRole(targetRole)
                } else if dual {
                    camera.setDualSensor(lens.id, pane: multiPane ?? .back)
                } else {
                    var updated = camera.settings
                    updated.position = lens.position
                    updated.lensID = lens.id
                    // SNSMNU1028A: every mode lands on the lens's own strip number (0.5, 1, 4),
                    // so the zoom strip and the readback name the lens the menu shows.
                    updated.zoomFactor = LensStripPolicy.zoom(forLens: lens.lensStripLens)
                    camera.applySettings(updated)
                }
            },
            onResolutionSelected: { id in
                if photo, id == "automatic" {
                    var updated = camera.settings
                    updated.photoResolutionAutomatic = true
                    camera.applySettings(updated)
                    return
                }
                if photo {
                    guard let resolution = CapturePhotoResolution(rawValue: id) else { return }
                    if multiPhoto { camera.setMultiPhotoResolution(resolution, for: role) }
                    else {
                        var updated = camera.settings
                        updated.photoResolution = resolution
                        updated.photoResolutionAutomatic = false
                        camera.applySettings(updated)
                    }
                } else {
                    guard let resolution = CaptureVideoResolution(rawValue: id) else { return }
                    if let pane { camera.setDualAspectResolution(resolution, pane: pane) }
                    else {
                        var updated = camera.settings
                        let selectedRate = preferredSensorVideoFrameRate(
                            selectedResolution: resolution,
                            currentResolution: videoResolution,
                            currentFrameRate: frameRate,
                            options: options
                        )
                        if dual && multiPane == .front {
                            updated.dualFrontVideoResolution = resolution
                            updated.dualFrontFrameRate = selectedRate
                        } else if dual {
                            updated.dualBackVideoResolution = resolution
                            updated.dualBackFrameRate = selectedRate
                        } else {
                            updated.videoResolution = resolution
                            updated.frameRate = selectedRate
                        }
                        if dual {
                            updated.videoPerformancePolicy = .resolutionAndFrameRatePriority
                        }
                        camera.applySettings(updated, retryMultiCamFormat: dual)
                    }
                }
            },
            onFrameRateSelected: { id in
                guard let rate = Double(id) else { return }
                if let pane { camera.setDualAspectFrameRate(rate, pane: pane) }
                else {
                    var updated = camera.settings
                    if dual && multiPane == .front { updated.dualFrontFrameRate = rate }
                    else if dual { updated.dualBackFrameRate = rate }
                    else {
                        updated.frameRate = rate
                        if updated.mode == .video,
                           rate == 240 || !options.contains(where: {
                               $0.frameRate == rate && VideoModeSelectionPolicy.sameRaster(
                                   $0.width, $0.height,
                                   as: updated.videoResolution.width, updated.videoResolution.height
                               )
                           }),
                           let maximum = options.filter({ $0.frameRate == rate }).max(by: {
                               Int64($0.width) * Int64($0.height) < Int64($1.width) * Int64($1.height)
                           }) {
                            updated.videoResolution = maximum.resolution
                        }
                    }
                    if dual {
                        updated.videoPerformancePolicy = .resolutionAndFrameRatePriority
                    }
                    camera.applySettings(updated, retryMultiCamFormat: dual)
                }
            },
            onRotationSelected: { id in
                guard let rotation = CameraSensorRotation(rawValue: id) else { return }
                if let multiPane { camera.setDualPaneRotation(rotation, pane: multiPane) }
                else if let pane { camera.setDualAspectPaneRotation(rotation, pane: pane) }
                else { camera.setSensorRotation(rotation, for: role) }
            },
            sourceFraming: pane != nil && camera.dualAspectPreviewConfiguration.lensConfiguration.sourcePolicy == .sharedSensorCrop ? camera.dualAspectPreviewConfiguration.sourceFraming : nil,
            onSourceFramingSelected: { value in
                var configuration = camera.dualAspectPreviewConfiguration
                configuration.sourceFraming = value
                camera.updateDualAspectPreviewConfiguration(configuration)
            },
            captureFraming: camera.settings.mode == .video ? camera.settings.videoCaptureFraming : nil,
            onCaptureFramingSelected: { value in
                camera.setVideoCaptureFraming(value)
            },
            // INTERVAL1031: interval capture lives in Photo only (a still every N seconds).
            // INTERVAL1031: Video makes a time-lapse movie from the interval; Photo takes a still every
            // N seconds. Each keeps its own interval.
            interval: camera.settings.mode == .photo ? camera.settings.photoIntervalSeconds
                : ((camera.settings.mode == .video || camera.settings.mode == .timeLapse) ? camera.settings.timeLapseIntervalSeconds : nil),
            onIntervalSelected: { interval in
                var updated = camera.settings
                if updated.mode == .photo {
                    updated.photoIntervalChoice = interval > 0 ? interval : nil
                } else {
                    updated.timeLapseIntervalSeconds = interval
                }
                camera.applySettings(updated)
            },
            // UIMIN1017A: the still aspect is selectable again, and the value now
            // survives a relaunch. Multi-photo composes per sensor and pano/spatial
            // stitch their own frame, so the row only appears where it applies.
            aspectOptions: offersAspectChoice
                ? (camera.settings.horizonLockMode.isEnabled
                    ? [CameraAspectRatio.fourByThree, .oneByOne]
                    : offersVideoAspectChoice ? [.sixteenByNine, .fourByThree] : CameraAspectRatio.allCases)
                    .map { .init(id: $0.rawValue, title: $0.rawValue) }
                : [],
            selectedAspectID: offersAspectChoice
                ? (offersVideoAspectChoice ? camera.settings.aspectRatio : camera.settings.photoAspectRatio).rawValue
                : nil,
            onAspectSelected: { id in
                guard let ratio = CameraAspectRatio(rawValue: id) else { return }
                if offersVideoAspectChoice {
                    camera.setVideoAspectRatio(ratio)
                    return
                }
                var updated = camera.settings
                updated.photoAspectRatio = ratio
                camera.applySettings(updated)
            },
            levelingOptions: angleRows,
            selectedLevelingID: (videoAuto || (singlePhoto && camera.settings.photoResolutionAutomatic)) ? "horizonAngle.auto" : "horizonAngle.\(fixedAngle.rawValue)",
            onLevelingSelected: { id in
                var updated = camera.settings
                if id == "horizonAngle.auto" {
                    if singlePhoto { updated.photoResolutionAutomatic = true } else { updated.videoHorizonAutoFit = true }
                    camera.applySettings(updated)
                    return
                }
                guard let angle = Int(id.dropFirst("horizonAngle.".count)).flatMap(HorizonFixedCropAngle.init(rawValue:)) else { return }
                updated.horizonFixedCropAngle = angle
                if singlePhoto { updated.photoResolutionAutomatic = false } else if !photo { updated.videoHorizonAutoFit = false }
                camera.applySettings(updated)
            },
            levelViewOptions: horizonAny
                ? [SensorPreviewMenuOption(id: "full", title: "Full frame + crop"),
                   SensorPreviewMenuOption(id: "cropped", title: "Cropped view")]
                : [],
            selectedLevelViewID: horizonLevelViewCropped ? "cropped" : "full",
            onLevelViewSelected: { id in horizonLevelViewCropped = id == "cropped" },
            mirrorOptions: multiPane == nil && pane == nil && !camera.settings.usesMultiCamSession
                && camera.settings.position == .front
                ? [SensorPreviewMenuOption(id: "on", title: "On"), SensorPreviewMenuOption(id: "off", title: "Off")]
                : [],
            selectedMirrorID: camera.settings.mirrorFrontCamera ? "on" : "off",
            onMirrorSelected: { id in
                var updated = camera.settings
                updated.mirrorFrontCamera = id == "on"
                camera.applySettings(updated)
            },
            isPresented: Binding(
                get: { presentedSensorMenuID == menuID },
                set: { presentedSensorMenuID = $0 ? menuID : nil }
            ),
            page: Binding(
                get: { sensorMenuPages[menuID] ?? .root },
                set: { sensorMenuPages[menuID] = $0 }
            )
        )
        .disabled(camera.isRecording || camera.isBusy)
    }

    private func previewSensorLenses(
        for role: MultiCameraRole,
        pane: DualAspectPreviewPane?
    ) -> [CameraLens] {
        if pane != nil || camera.settings.usesMultiCamSession || camera.settings.isSingleSensorCreator {
            let physical = camera.capability.lenses.filter { !$0.isVirtualDevice }
            // FIX26-1028: a multi-camera pane keeps its own camera position, so list only
            // lenses on the same side as that pane's current role.
            if pane == nil, camera.settings.usesMultiCamSession, !camera.settings.isSingleSensorCreator {
                let side: CameraLensPosition = role == .front ? .front : .back
                let sameSide = physical.filter { $0.position == side }
                if !sameSide.isEmpty { return sameSide }
            }
            return physical
        }
        if camera.settings.mode == .multiPhoto {
            let lenses = camera.capability.lenses.filter { !$0.isVirtualDevice }
            return camera.multiPhotoRoles.compactMap { sensorRole in
                lenses.first { multiPhotoRole(for: $0) == sensorRole }
            }
        }
        if camera.settings.usesMultiCamSession, role == .front {
            let front = camera.capability.lenses.filter {
                $0.position == .front && !$0.isVirtualDevice
            }
            return [front.first(where: { $0.kind == .wide }) ?? front.first].compactMap { $0 }
        }
        // Exclude "Auto ..." virtual devices (auto lens-switching) from the
        // sensor picker in single modes too — only physical lenses are listed.
        let lenses = camera.availableLenses.filter { !$0.isVirtualDevice }
        // FIX26-1028: front Portrait runs on TrueDepth (built on the front wide lens) only.
        if camera.settings.mode == .portrait, camera.settings.position == .front {
            let wide = lenses.filter { $0.position == .front && $0.kind == .wide }
            if !wide.isEmpty { return wide }
        }
        // SNSMNU1028A: Cinematic lists only lenses with cinematic formats, on both sides
        // (iPhone 18 Pro Max: back 1x Wide, front Ultra Wide). The others could never record it.
        if camera.settings.mode == .cinematic {
            let ids = SensorMenuPolicy.cinematicLensIDs(lenses.map(\.id), cinematicCapable: cinematicCapableLensIDs)
            return lenses.filter { ids.contains($0.id) }
        }
        return lenses
    }

    private var cinematicCapableLensIDs: Set<String> {
        Set(camera.capability.formats.filter(\.supportsCinematicVideo).map(\.deviceID))
    }

    private func selectedPreviewSensorID(
        for role: MultiCameraRole,
        pane: DualAspectPreviewPane?,
        sensors: [CameraLens]
    ) -> String? {
        if let pane {
            return pane == .vertical
                ? camera.dualAspectPreviewConfiguration.lensConfiguration.verticalLensID
                : camera.dualAspectPreviewConfiguration.lensConfiguration.horizontalLensID
        }
        if camera.settings.mode == .multiPhoto {
            return sensors.first(where: { multiPhotoRole(for: $0) == role })?.id
        }
        if camera.settings.usesMultiCamSession {
            return role == .front ? sensors.first?.id : camera.settings.dualBackLensID
        }
        if let selected = VideoCombinationFormatPolicy.selectedPhysicalSensorID(
            settings: camera.settings, capability: camera.capability
        ) { return selected }
        // FIX26-1028 (#21): portrait on the front runs on the virtual TrueDepth device, which
        // the menu never lists; show the front wide lens it is built on.
        if camera.settings.mode == .portrait, camera.settings.position == .front {
            return (sensors.first { $0.kind == .wide } ?? sensors.first)?.id
        }
        return nil
    }

    private func multiPhotoRole(for lens: CameraLens) -> MultiCameraRole? {
        guard lens.position == .back else { return nil }
        return switch lens.kind {
        case .ultraWide: .backUltraWide
        case .wide: .backWide
        case .telephoto: .backTelephoto
        default: nil
        }
    }

    private func sensorTitle(_ lens: CameraLens) -> String {
        let kind = switch lens.kind {
        case .wide: "Wide"
        case .ultraWide: "Ultra Wide"
        case .telephoto: "Telephoto"
        case .trueDepth: "TrueDepth"
        case .dual: "Dual Camera"
        case .dualWide: "Dual Wide"
        case .triple: "Back Cameras"
        case .unknown: "Camera"
        }
        if lens.position == .front { return "Front \(kind)" }
        if lens.isVirtualDevice { return "Auto \(kind)" }
        return "\(lens.title) \(kind)"
    }


    @ViewBuilder
    private var settingsPanelOverlay: some View {
        if showingCreatorSettings || showingLUTPicker || showingDualRecordingSettings {
            ZStack {
                Color.black.opacity(0.42)
                    .ignoresSafeArea()
                    .onTapGesture { closeSettingsPanels() }

                Group {
                    if showingCreatorSettings {
                        CreatorTeleprompterSettingsView(
                            script: $creatorScript,
                            fontSize: $creatorFontSize,
                            secondsPerCharacter: $creatorSecondsPerCharacter,
                            opacity: $creatorOpacity,
                            presentation: Binding(get: { creatorPromptPresentation }, set: setCreatorPromptPresentation),
                            dimming: creatorPromptDimmingBinding,
                            isRecording: camera.isRecording || camera.countdown != nil,
                            onDone: closeSettingsPanels
                        )
                    } else if showingDualRecordingSettings {
                        DualAspectRecordingSettingsView(
                            camera: camera,
                            onDone: closeSettingsPanels
                        )
                    } else if showingLUTPicker {
                        VStack(spacing: 0) {
                            CameraLUTPickerView(
                                items: camera.availableLUTs,
                                selectedIdentifier: Binding(
                                    get: { camera.editingLUTIdentifier },
                                    set: { camera.selectEditingLUT($0) }
                                ),
                                intensity: Binding(
                                    get: { camera.editingLUTIntensity },
                                    set: { camera.setEditingLUTIntensity($0) }
                                ),
                                sensorRAWSelected: camera.sensorRAWCaptureSelected,
                                sensorRAWAvailable: camera.sensorRAWCaptureAvailable,
                                isRecording: camera.isRecording,
                                onSelectSensorRAW: camera.selectSensorRAW,
                                onImport: camera.importLUT,
                                onDone: closeSettingsPanels,
                                isUsable: camera.lookAppliesInCurrentMode,   // VIDLIVE1112
                                isVideoCapable: camera.lookWorksInVideo   // VIDSTYLE1112
                            )
                        }
                    }
                    // Advanced Settings merged into the main settings panel;
                    // its dedicated sheet was removed.
                }
                .frame(maxWidth: 620, maxHeight: 720)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .padding(20)
            }
            .zIndex(30)
            .accessibilityIdentifier("shotguide.camera.settingsPanel")
        }
    }

    private func closeSettingsPanels() {
        showingCreatorSettings = false
        showingDualRecordingSettings = false
        showingLUTPicker = false
        showingAdvancedSettings = false
    }

    @ViewBuilder
    private func audioWaveformOverlay(
        safeTop: CGFloat,
        safeLeading: CGFloat,
        isCreatorPromptEditing: Bool
    ) -> some View {
        let mode = camera.settings.mode
        let orientation = camera.cameraOrientationState.interfaceOrientation
        if supportsAudioWaveform, !isCreatorPromptEditing {
            adjustableAudioWaveformOverlay(
                mode: mode,
                orientation: orientation,
                safeTop: safeTop,
                safeLeading: safeLeading
            )
        }
    }


    // DPTMON1030: with the monitor on but a lens that cannot reach the LiDAR sensor (ultra wide,
    // telephoto), say so in place instead of silently showing nothing.
    @ViewBuilder
    private func depthMonitorUnavailableLayer(isCreatorPromptEditing: Bool) -> some View {
        if camera.settings.depthMonitorEnabled,
           camera.settings.position == .back,
           camera.capability.hasRearLiDARDepthDevice,
           !camera.capability.hasDepthMonitorDevice(
               at: camera.settings.position, lensID: camera.settings.lensID,
               zoomFactor: camera.settings.zoomFactor),
           !camera.settings.usesMultiCamSession, !isCreatorPromptEditing,
           camera.settings.mode != .cinematic {
            Color.clear.frame(width: 0, height: 0)
                .onChange(of: "\(camera.settings.lensID ?? "auto")-\(Int((camera.settings.zoomFactor * 10).rounded()))",
                          initial: true) { _, _ in
                    camera.publishDiagnosticsStatus("LiDAR depth works at 1x only")
                }
            .zIndex(6)
        }
    }

    // SCOPES1030: histogram, waveform, RGB parade and vectorscope are separate widgets that drag,
    // pinch and overlap like the depth monitor; the last one touched is on top.
    @ViewBuilder
    private func analysisScopesLayer(isCreatorPromptEditing: Bool) -> some View {
        if !camera.settings.usesMultiCamSession,
           camera.settings.mode != .dualAspect,
           camera.settings.mode != .multiPhoto,
           !isCreatorPromptEditing {
            let kinds = analysisScopeKinds
            if !kinds.isEmpty {
                AnalysisScopeWidgets(kinds: kinds, rotationDegrees: cameraContentRotationDegrees).zIndex(6)
            }
        }
    }

    /// NOTICE1030: say once, in the shared top pill, what the leveling crop will do to the photo size.
    @ViewBuilder
    private var levelingResolutionNoticeLayer: some View {
        if camera.settings.mode == .photo, camera.settings.horizonLockMode.isEnabled,
           camera.settings.photoCodec != .raw, !camera.settings.livePhotoEnabled {
            Color.clear.frame(width: 0, height: 0)
                .onChange(of: camera.settings.photoResolutionAutomatic, initial: true) { _, automatic in
                    if automatic {
                        camera.publishDiagnosticsStatus("Auto: resolution changes with tilt")
                    } else if let size = uprightPhotoCaptureOutputSize {
                        camera.publishDiagnosticsStatus(
                            "Fixed: every photo is \(Int(size.width)) × \(Int(size.height))")
                    }
                }
        }
    }

    /// NOTICE1031: RAW is saved as the sensor delivered it, so Horizon Lock cannot level it.
    @ViewBuilder
    private var rawLevelingNoticeLayer: some View {
        if camera.settings.mode == .photo, camera.settings.photoCodec == .raw,
           camera.settings.horizonLockMode.isEnabled {
            Color.clear.frame(width: 0, height: 0)
                .onAppear { camera.publishDiagnosticsStatus("RAW is saved unleveled. Horizon Lock does not apply.") }
        }
    }

    private var analysisScopeKinds: [AnalysisScopeKind] {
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
    @AppStorage("camera.depthMonitor.x") private var depthMonitorNormalizedX: Double = 0.17
    @AppStorage("camera.depthMonitor.y") private var depthMonitorNormalizedY: Double = 0.30
    @AppStorage("camera.depthMonitor.scale") private var depthMonitorScale: Double = 1
    @State private var depthMonitorDragOrigin: CGPoint?
    @State private var depthMonitorSize: CGSize = .zero
    @State private var depthMonitorScaleOrigin: Double?

    private func depthMonitorDragGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                guard size.width > 0, size.height > 0 else { return }
                if depthMonitorDragOrigin == nil {
                    depthMonitorDragOrigin = CGPoint(x: depthMonitorNormalizedX, y: depthMonitorNormalizedY)
                }
                guard let origin = depthMonitorDragOrigin else { return }
                // WGSNAP1031: weak magnet onto the layout grid.
                let center = FloatingWidgetSnap.snappedCenter(
                    CGPoint(x: origin.x * size.width + value.translation.width,
                            y: origin.y * size.height + value.translation.height),
                    size: depthMonitorSize, in: size)
                depthMonitorNormalizedX = min(max(center.x / size.width, 0.08), 0.92)
                depthMonitorNormalizedY = min(max(center.y / size.height, 0.08), 0.92)
            }
            .onEnded { _ in depthMonitorDragOrigin = nil }
    }

    private func depthMonitorMagnificationGesture() -> some Gesture {
        MagnificationGesture()
            .onChanged { value in
                if depthMonitorScaleOrigin == nil { depthMonitorScaleOrigin = depthMonitorScale }
                guard let origin = depthMonitorScaleOrigin else { return }
                depthMonitorScale = min(max(origin * Double(value), 0.7), 3.0)
            }
            .onEnded { _ in depthMonitorScaleOrigin = nil }
    }

    /// OVLFIX1018A: the manual focus / white-balance slider rows sit under the top strip;
    /// secondary menus move down by their height so they do not overlap.
    private var manualSliderRowsHeight: CGFloat {
        var rows = 0
        if camera.settings.focusControlMode == .manual, camera.capability.supportsManualFocus { rows += 1 }
        if camera.settings.whiteBalanceControlMode == .manual, camera.capability.supportsManualWhiteBalance { rows += 1 }
        return CGFloat(rows) * 44
    }

    /// DPTMON1018A: which sensor supplies depth right now.
    private var depthSourceTitle: String {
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

    private var supportsAudioWaveform: Bool {
        let mode = camera.settings.mode
        let hidesForDashboard = (mode == .dualCapture || mode == .dualAspect)
            && camera.settings.rideHUDEnabled && camera.settings.rideHUDStyle == .dashboard
        return mode.requiresVideoRecording && mode != .timeLapse && !hidesForDashboard
    }

    private var reservesDockedAudioWaveform: Bool {
        // Reserve before the first audio sample so the mode row does not jump
        // sideways when the microphone becomes ready.
        supportsAudioWaveform && !isWaveformEditing
    }

    private func adjustableAudioWaveformOverlay(
        mode: CameraMode,
        orientation: CameraInterfaceOrientation,
        safeTop: CGFloat,
        safeLeading: CGFloat
    ) -> some View {
        LiveAudioWaveformOverlay(
            camera: camera,
            isGlobalEditing: isWaveformEditing,
            minimumTop: mode == .dualAspect ? safeTop + 220 : 0,
            safeTop: safeTop,
            safeLeading: safeLeading,
            orientation: orientation,
            rotationDegrees: cameraContentRotationDegrees
        )
        // MICLAND1101: held sideways, the mic set lives in an upright landscape canvas like the HUD.
        .modifier(CameraLandscapeOverlayModifier(bounds: { CGRect(origin: .zero, size: $0) },
                                                 rotationDegrees: cameraContentRotationDegrees))
    }

    private func recordCameraViewport(_ proxy: GeometryProxy, reason: String) {
        recordCameraScreenEvent("camera_ui_viewport_snapshot", fields: [
            "reason": reason,
            "width": String(format: "%.1f", proxy.size.width),
            "height": String(format: "%.1f", proxy.size.height),
            "safe_top": String(format: "%.1f", proxy.safeAreaInsets.top),
            "safe_leading": String(format: "%.1f", proxy.safeAreaInsets.leading),
            "safe_bottom": String(format: "%.1f", proxy.safeAreaInsets.bottom),
            "safe_trailing": String(format: "%.1f", proxy.safeAreaInsets.trailing),
            "layout": proxy.size.height >= proxy.size.width ? "portrait" : "landscape",
            "video_rotation": String(format: "%.1f", camera.videoRotationAngle),
            "interface_orientation": String(camera.cameraOrientationState.interfaceOrientation.rawValue)
        ])
    }

    private func updateKeyboardHeight(from notification: Notification) {
        guard let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else {
            return
        }
        let window = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.windows.first(where: \.isKeyWindow) }
            .first
        let bottom = window?.bounds.maxY ?? frame.maxY
        keyboardVisibleTop = frame.minY
        keyboardHeight = max(0, bottom - frame.minY)
        if keyboardHeight <= 0 {
            creatorPromptEditing = false
            creatorEditorFocused = false
            controlsExpanded = false
        }
    }

    private func restoreMultiPhotoRoleOrder() {
        let allowed = MultiPhotoProductionResultPolicy.allowedRoles
        let saved = UserDefaults.standard.stringArray(forKey: "camera.multiPhoto.roleOrder")?
            .compactMap(MultiCameraRole.init(rawValue:)) ?? []
        var restored: [MultiCameraRole] = []
        for role in saved + allowed where allowed.contains(role) && !restored.contains(role) { restored.append(role) }
        multiPhotoRoleOrder = restored
        camera.preferMultiPhotoCaptureRole(restored.first)
    }

    private func handleCameraAppear() {
        previewCustomization.reload()
        restoreMultiPhotoRoleOrder()

        uiScreenInstanceID = UUID()
        recordCameraScreenEvent("camera_ui_screen_appeared")
        reconcileOverlayGridSelection()
        if let slot = Self.overlayPhotoFixtureSlot(arguments: ProcessInfo.processInfo.arguments) {
            var updated = camera.settings
            updated.overlayGridSlot = slot
            camera.applySettings(updated)
        }
        refreshActiveOverlayPhoto()
        camera.updateRideHUDMapOrientation(rideHUDLayout.mapOrientation)
        camera.start()
        camera.startSessionChurnStressIfRequested()
        if !LaunchArguments.has(.uiTestPerformanceManualStart) {
            camera.startPerformanceProbeIfRequested()
        }
    }

    private func handleCameraDisappear() {
        overlayGridPhotoImportTask?.cancel()
        saveRideHUDLayout()
        recordCameraScreenEvent("camera_ui_screen_disappeared")
        camera.stop()
    }

    private func cameraControlsSurface(isPortrait: Bool, canvasSize: CGSize) -> some View {
        CameraControlsView(
            mode: modeBinding,
            settings: settingsBinding,
            isRecording: recordingBinding,
            isRecordingPaused: recordingPausedBinding,
            isExpanded: $controlsExpanded,
            capability: camera.capability,
            apertureReadbackSource: camera.apertureReadbackSource,
            apertureReadbackGraph: camera.activeCaptureGraph,
            availableModes: camera.availableModes,
            availableLenses: camera.availableLenses,
            dualVideoOptions: camera.availableDualVideoOptions,
            dualFrontVideoOptions: camera.availableDualFrontVideoOptions,
            dualBackVideoOptions: camera.availableDualBackVideoOptions,
            appliedDualVideoConfiguration: camera.appliedDualVideoConfiguration,
            outputIsPortrait: camera.settings.mode == .video
                ? !(camera.horizonLockActivationOrientation ?? camera.cameraOrientationState.interfaceOrientation).isLandscape
                : isPortrait,
            layoutSize: canvasSize,
            contentRotationDegrees: cameraContentRotationDegrees,
            recentThumbnail: camera.recentThumbnail.map(Image.init(uiImage:)),
            recentResult: camera.recentResult,
            // The shutter stays live during interval photos so it can stop them.
            isCaptureDisabled: !camera.isPhotoIntervalRunning && (camera.accessState != .ready
                || camera.activeCaptureGraph == .none
                || (camera.isBusy && !camera.acceptsRecordingControl)
                || camera.isModeTransitioning
                || (camera.settings.mode == .dualAspect
                && !camera.dualAspectLensCaptureEnabled)
                || (camera.settings.mode == .multiPhoto
                    && !camera.multiPhotoCaptureEnabled)),
            recordingControlPhase: camera.recordingControlPhase,
            recordingRestartQueued: camera.recordingRestartQueued,
            isCaptureReady: camera.accessState == .ready,
            isModeTransitioning: camera.isModeTransitioning,
            sensorRAWAvailable: camera.sensorRAWCaptureAvailable,
            onSelectSensorRAW: camera.selectSensorRAW,
            resourceHealth: camera.resourceHealth,
            configuredOverlayGridSlots: overlayGridLibrary.configuredSlots,
            configuredOverlayPhotoSlots: overlayGridPhotoLibrary.configuredSlots,
            multiPhotoCompositionFOV: camera.multiPhotoCompositionFOV,
            modeSwitchOnly: isRideHUDEditing || previewCustomization.editing,
            onCapture: camera.capture,
            onFlipCamera: camera.flipCamera,
            onRecentCapture: openPhotoLibrary,
            onPauseRecording: camera.toggleRecordingPause,
            onPhotoDuringRecording: camera.capturePhotoDuringRecording,
            onBurst: { camera.captureBurst() },
            onQuickTake: camera.startQuickTake,
            onDiagnostics: camera.exportDiagnostics,
            onCalibrate: {
                controlsExpanded = false
                closeSettingsPanels()
                // CALIBMODE1101 (user: iPhone 11 in Video never read the Checker QR): the QR is only
                // read in Photo mode, so the card brings the camera there.
                if camera.settings.mode != .photo, !camera.isRecording { camera.setMode(.photo) }
                showingCalibration = true
            },
            onLUT: { showingLUTPicker = true },
            // LUTGRAY1031b: Cinematic applies the LUT per region (person / background) and Photo/Video
            // whole-frame, so the icon follows whichever LUT the current mode actually uses.
            lutIsActive: camera.activePreviewLUT != nil || camera.activeRegionalLUT?.hasEffect == true,
            lutIconColors: camera.lutIconSwatches?.map { Color(red: $0.red, green: $0.green, blue: $0.blue) },
            lutIconFlag: camera.lutIconFlag,
            showsLUTButton: camera.settings.effectiveVideoStabilizationIntent != .action,
            processingOptions: Bindable(camera).processingOptions,
            onDualRecordingSettings: { showingDualRecordingSettings = true },
            onCreatorSettings: { showingCreatorSettings = true },
            onGuides: {},
            onEdit: { isWaveformEditing.toggle() },
            onResourceStatus: { showingResourceStatus = true },
            onOverlayGridSlot: { selectOverlayGridSlot($0) },
            onOverlayGridPhotoSelected: importOverlayGridPhoto,
            onOverlayGridPhotoRemoved: removeOverlayGridPhoto,
            onOverlaySlotToggle: toggleOverlaySlot,
            onOverlayGridLayerToggle: toggleOverlayGridLayer,
            onOverlayPhotoLayerToggle: toggleOverlayPhotoLayer,
            onMultiPhotoCompositionFOVChanged: camera.setMultiPhotoCompositionFOV,
            orientationLock: camera.orientationLock,
            onOrientationLockChanged: camera.setOrientationLock,
            gridMenu: gridMenu,
            videoCaptureCropSize: videoCaptureCropSize,
            photoCaptureCropSize: uprightPhotoCaptureOutputSize,
            photoOutputPercent: photoLevelingPercent,
            multiVideoCapturePixelSizes: [
                .front: multiVideoOutputPixelSize(for: .front) ?? .zero,
                .back: multiVideoOutputPixelSize(for: .back) ?? .zero
            ],
            onLensStripFrameChanged: { frame in
                guard singleLensStripFrame != frame else { return }
                singleLensStripFrame = frame
            },
            onTopBarFrameChanged: { frame in
                guard singleTopBarFrame != frame else { return }
                singleTopBarFrame = frame
            },
            hidesLensStrip: editingOverlayGridSlot != nil
        )
        .frame(width: canvasSize.width, height: canvasSize.height, alignment: .topLeading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var multiCameraLandscapePresentation: Bool {
        camera.settings.mode == .dualCapture && HUDLandscapeLayout.isQuarterTurn(cameraContentRotationDegrees)
    }

    /// SUBDRG1031: the sub widget under the top bar (Multi Camera layout bar, Video's Cinematic) can
    /// be dragged like the floating widgets; the offset is shared and kept between launches.
    private var subWidgetOffset: CGSize { subWidgetOffset(translation: subWidgetDrag) }

    private var subWidgetDragGesture: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .updating($subWidgetDrag) { value, state, _ in state = value.translation }
            .onChanged { _ in subWidgetMoved = true }
            .onEnded { value in
                storedSubWidgetOffset = subWidgetOffset(translation: value.translation)
                // The button's touch-up may come before or after this, so clear the mark a beat later.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { subWidgetMoved = false }
            }
    }

    private var storedSubWidgetOffset: CGSize {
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

    /// WGSNAP1031: the stored offset plus the live drag, clamped as before and pulled weakly onto
    /// the layout grid by the widget's own frame.
    private func subWidgetOffset(translation: CGSize) -> CGSize {
        let bounds = UIScreen.main.bounds.size
        let stored = storedSubWidgetOffset
        var offset = CGSize(width: stored.width + translation.width, height: stored.height + translation.height)
        if translation != .zero, !subWidgetBaseFrame.isEmpty {
            offset = FloatingWidgetSnap.snappedTranslation(offset, frame: subWidgetBaseFrame,
                                                           in: CGRect(origin: .zero, size: bounds))
        }
        return CGSize(width: min(max(offset.width, -bounds.width / 2), bounds.width / 2),
                      height: min(max(offset.height, -40), bounds.height * 0.7))
    }

    /// The sub widget's frame at zero offset; it is measured where the offset is already applied.
    private func recordSubWidgetFrame(_ frame: CGRect) {
        let base = frame.offsetBy(dx: -subWidgetOffset.width, dy: -subWidgetOffset.height)
        if base != subWidgetBaseFrame { subWidgetBaseFrame = base }
    }

    /// GRIDROT1112 (user): the preset grid laid out in the frame as the phone is held.
    private var orientedPreviewGridLayers: [CameraGridLayer] {
        let degrees = cameraContentRotationDegrees
        return camera.settings.previewGridLayers.map { $0.upright(forContentRotationDegrees: degrees) }
    }

    private var cameraContentRotationDegrees: Double {
        sceneInterfaceOrientation.contentRotationDegrees(
            for: camera.physicalDeviceOrientation
        )
    }

    private func updateSceneInterfaceOrientation(_ orientation: UIInterfaceOrientation) {
        let mapped: CameraInterfaceOrientation
        switch orientation {
        case .portrait: mapped = .portrait
        case .portraitUpsideDown: mapped = .portraitUpsideDown
        case .landscapeLeft: mapped = .landscapeLeft
        case .landscapeRight: mapped = .landscapeRight
        default: return
        }
        guard mapped != sceneInterfaceOrientation else { return }
        DispatchQueue.main.async {
            sceneInterfaceOrientation = mapped
        }
    }

    private func handleCameraModeChange(_ oldMode: CameraMode, _ newMode: CameraMode) {
        finishLayoutEditingBeforeModeChange(to: newMode, reason: "mode_observer")
        if newMode != .creator {
            creatorPromptEditing = false
            creatorEditorFocused = false
        }
        recordCameraScreenEvent("camera_ui_mode_changed", fields: [
            "old_mode": oldMode.rawValue,
            "new_mode": newMode.rawValue
        ])
    }

    private func finishLayoutEditingBeforeModeChange(
        to mode: CameraMode,
        reason: String
    ) {
        var finishedEditors: [String] = []
        if previewCustomization.editing {
            previewCustomization.finish()
            finishedEditors.append("preview_layout")
        }
        if isRideHUDEditing {
            endRideHUDEditing()
            finishedEditors.append("ride_hud")
        }
        guard !finishedEditors.isEmpty else { return }
        recordCameraScreenEvent("camera_ui_editing_finished_for_mode_change", fields: [
            "editors": finishedEditors.joined(separator: ","),
            "reason": reason,
            "target_mode": mode.rawValue
        ])
    }

    private func recordCameraPresentation(_ surface: String, isPresented: Bool) {
        recordCameraScreenEvent("camera_ui_presentation_changed", fields: [
            "surface": surface,
            "presented": String(isPresented)
        ])
    }

    /// UXOPT04: 편집 모드 종료를 한 곳에서 처리한다.
    /// 사유를 진단 로그에 남겨, UI 자동화가 막힌 기기에서도 로그로 해제를 확인할 수 있게 한다.
    private func endWaveformEditing(reason: String) {
        guard isWaveformEditing else { return }
        isWaveformEditing = false
        recordCameraScreenEvent("camera_ui_waveform_editing_ended", fields: ["reason": reason])
    }

    private func recordCameraScreenEvent(
        _ event: String,
        fields: [String: String] = [:]
    ) {
        var details = fields
        details["screen_instance_id"] = uiScreenInstanceID.uuidString
        details["audit_step"] = Self.visualAuditStep
        details["mode"] = camera.settings.mode.rawValue
        details["graph"] = camera.activeCaptureGraph.rawValue
        details["access_state"] = String(describing: camera.accessState)
        details["recording"] = String(camera.isRecording)
        details["busy"] = String(camera.isBusy)
        details["controls_expanded"] = String(controlsExpanded)
        CameraDiagnostics.shared.record(event, fields: details)
    }

    private static var visualAuditStep: String {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = LaunchArguments.index(in: arguments, .uiTestVisualAuditStep),
              arguments.indices.contains(index + 1) else { return "manual" }
        return arguments[index + 1]
    }

    private static func overlayPhotoFixtureSlot(arguments: [String]) -> CameraOverlayGridSlot? {
        guard let index = LaunchArguments.index(in: arguments, .uiTestOverlayGridPhotoFixture),
              arguments.indices.contains(index + 1),
              let rawValue = Int(arguments[index + 1]) else { return nil }
        return CameraOverlayGridSlot(rawValue: rawValue)
    }

    private static func overlayPhotoFixtureData() -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1_200, height: 800))
        return renderer.jpegData(withCompressionQuality: 0.95) { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 600, height: 800))
            UIColor.systemOrange.setFill()
            context.fill(CGRect(x: 600, y: 0, width: 600, height: 800))
            UIColor.white.setStroke()
            context.cgContext.setLineWidth(24)
            context.cgContext.move(to: CGPoint(x: 80, y: 80))
            context.cgContext.addLine(to: CGPoint(x: 1_120, y: 720))
            context.cgContext.strokePath()
        }
    }

    private var modeBinding: Binding<CameraMode> {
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

    private func selectCameraMode(_ mode: CameraMode) {
        let selected = camera.selectedMode == .dualAspect ? CameraMode.dualCapture : camera.selectedMode
        guard mode != selected else { return }
        finishLayoutEditingBeforeModeChange(to: mode, reason: "mode_binding")
        camera.selectVisibleMode(mode)
    }

    private var settingsBinding: Binding<ShotGuideCaptureSettings> {
        Binding(
            get: { camera.settings },
            set: { updated in
                let previousSlot = camera.settings.overlayGridSlot
                camera.applySettings(updated)
                if updated.overlayGridSlot != previousSlot {
                    refreshActiveOverlayPhoto(for: updated.overlayGridSlot)
                }
            }
        )
    }

    private var activeOverlayDocument: OverlayVectorDocument? {
        guard editingOverlayGridSlot == nil,
              camera.settings.overlayShowsGrid,
              let slot = camera.settings.overlayGridSlot else { return nil }
        return overlayGridLibrary.document(for: slot)
    }

    private var photoCaptureSourceRaster: CGSize? {
        guard camera.settings.mode == .photo || camera.settings.mode == .portrait,
              nativePreviewReady,
              let resolution = camera.capability.activePhotoResolution else { return nil }
        return CGSize(width: resolution.width, height: resolution.height)
    }

    /// Matches the shutter-time leveling first, then the rendered-photo
    /// aspect crop. RAW keeps its native mosaic and skips both transforms.
    private var photoCaptureCropSize: CGSize? {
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
    private var photoLevelingPercent: Int? {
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
    private var uprightPhotoCaptureOutputSize: CGSize? {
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

    private func photoCaptureBox(in preview: CGRect) -> CGRect? {
        guard camera.settings.mode == .photo,
              camera.settings.photoCodec != .raw,
              !camera.settings.livePhotoEnabled,
              let raster = photoCaptureSourceRaster else { return nil }
        if camera.settings.photoAspectRatio == .fourByThree {
            // Horizon's exact crop outline is drawn in source-raster space by
            // photoHorizonCropOverlay; do not cover it with a full-frame box.
            guard !camera.settings.horizonLockMode.isEnabled else { return nil }
            return preview
        }
        guard showsPhotoCaptureCropBox else { return nil }
        var leveledRaster = raster
        if camera.settings.horizonLockMode.isEnabled {
            let fixed = camera.settings.photoFixedCropRadians
            let roll = HorizonLeveling.clampedRoll(
                camera.levelMonitor.gravityRollRadians.flatMap { $0.isFinite ? $0 : nil } ?? 0,
                fixedCropRadians: camera.settings.photoFixedCropRadians)
            if fixed != nil || abs(roll) > 0.5 * .pi / 180 {
                leveledRaster = HorizonLeveling.outputDimensions(
                    width: Int(raster.width), height: Int(raster.height), rollRadians: roll, fixedCropRadians: fixed
                )
            }
        }
        let ratio: CGFloat = switch camera.settings.photoAspectRatio {
        case .fourByThree: 4.0 / 3.0
        case .sixteenByNine: 16.0 / 9.0
        case .oneByOne: 1
        case .nineBySixteen: 9.0 / 16.0
        }
        let orientedRatio = leveledRaster.width >= leveledRaster.height ? ratio : 1 / ratio
        let crop = VideoFramingGeometry.photoAspectCropRect(source: leveledRaster, ratio: orientedRatio)
        let quarterTurn = Int(abs(singlePreviewDisplayRotation.rounded())) % 180 == 90
        return VideoFramingGeometry.previewCropRect(
            source: leveledRaster, crop: crop, preview: preview, quarterTurn: quarterTurn
        )
    }

    private var showsPhotoCaptureCropBox: Bool {
        (camera.settings.mode == .photo || camera.settings.mode == .portrait)
            && camera.settings.photoCodec != .raw
            && ((camera.settings.mode == .photo && camera.settings.photoAspectRatio != .fourByThree)
                || camera.settings.horizonLockMode.isEnabled)
    }

    private var nativeCropPendingLabel: some View {
        Text("Output crop boundary · Pending native capture geometry")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(.black.opacity(0.72), in: Capsule())
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .allowsHitTesting(false)
            .accessibilityIdentifier("shotguide.camera.crop.pending")
    }

    private var nativeCaptureCropBoundaryPending: Bool {
        [.spatialPhoto, .spatialVideo].contains(camera.settings.mode)
    }

    @ViewBuilder
    /// HZPREV1031: Video and Cinematic with Horizon on preview like Photo: the whole sensor frame, levelled,
    /// with the saved crop drawn on it.
    private var showsVideoHorizonSensorPreview: Bool {
        (camera.settings.singleCameraMode == .video || camera.settings.mode == .cinematic)
            && camera.settings.horizonLockMode.isEnabled
            && nativePreviewReady
            && camera.processedPreviewRaster.width > 0
    }

    /// nil = Auto fit: the crop follows the tilt, as Photo's Auto does.
    private var videoHorizonFixedCropRadians: Double? {
        camera.settings.videoFixedCropDegrees > 0 ? camera.settings.videoFixedCropDegrees * .pi / 180 : nil
    }

    private var showsPhotoHorizonCrop: Bool {
        (camera.settings.mode == .photo || camera.settings.mode == .portrait)
            && camera.settings.photoCodec != .raw
            && !camera.settings.livePhotoEnabled
            && camera.settings.horizonLockMode.isEnabled
            && photoCaptureSourceRaster != nil
    }

    @ViewBuilder
    private func photoHorizonCropOverlay(in preview: CGRect) -> some View {
        if horizonLevelViewCropped {
            EmptyView()
        } else if showsVideoHorizonSensorPreview {
            PhotoHorizonCropOverlay(
                monitor: camera.levelMonitor.previewRoll,
                source: camera.processedPreviewRaster,
                fixedCropRadians: videoHorizonFixedCropRadians,
                preview: preview,
                quarterTurn: Int(singleSensorPreviewRotation.rounded()) % 180 != 0,
                captureRotationDegrees: nil,
                accessibilityID: "shotguide.camera.horizon.crop"
            )
        } else {
            photoModeHorizonCropOverlay(in: preview)
        }
    }

    @ViewBuilder
    private func photoModeHorizonCropOverlay(in preview: CGRect) -> some View {
        if camera.settings.mode == .photo || camera.settings.mode == .portrait,
           camera.settings.photoCodec != .raw,
           !camera.settings.livePhotoEnabled,
           camera.settings.horizonLockMode.isEnabled,
           let source = photoCaptureSourceRaster {
            PhotoHorizonCropOverlay(
                monitor: camera.levelMonitor.previewRoll,
                source: source,
                fixedCropRadians: camera.settings.photoFixedCropRadians,
                preview: preview,
                quarterTurn: Int(singleSensorPreviewRotation.rounded()) % 180 != 0,
                captureRotationDegrees: camera.sensorDriver.previewOrientationTargetSnapshot.map {
                    $0.sensor.photoRasterRotationDegrees(forSensorAngle: $0.captureRotationDegrees)
                },
                accessibilityID: "shotguide.camera.horizon.crop"
            )
        }
    }

    private var showsVideoCaptureCropBox: Bool {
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
    private var videoCaptureSourceSize: CGSize? {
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

    private var videoCaptureCropRatio: CGFloat {
        let forceLandscape = camera.settings.singleCameraMode == .video
            && camera.settings.videoCaptureFraming == .landscape
        let ratio = VideoFramingGeometry.landscapeRatio(camera.settings.aspectRatio)
        return videoCaptureIsPortrait && !forceLandscape
            ? 1 / ratio : ratio
    }

    private var videoCaptureCropSize: CGSize? {
        guard showsVideoCaptureCropBox || ([.video, .cinematic, .slowMotion, .timeLapse].contains(camera.settings.singleCameraMode)
                                          && camera.settings.horizonLockMode.isEnabled),
              let source = videoCaptureSourceSize else { return nil }
        if !showsVideoCaptureCropBox,
           camera.settings.aspectRatio == .sixteenByNine || camera.settings.aspectRatio == .nineBySixteen {
            return source // The automatic 16:9 exporter preserves the native raster.
        }
        return VideoFramingGeometry.cropRect(source: source, ratio: videoCaptureCropRatio).size
    }

    private var landscapeCapturePreviewIsQuarterTurn: Bool {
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

    private func videoCaptureBox(in preview: CGRect) -> CGRect? {
        guard showsVideoCaptureCropBox, let source = videoCaptureSourceSize else { return nil }
        if fitsLandscapeVideoCapture { return preview }
        return VideoFramingGeometry.previewCropRect(
            source: source, ratio: videoCaptureCropRatio, preview: preview,
            quarterTurn: landscapeCapturePreviewIsQuarterTurn
        )
    }

    private var fitsLandscapeVideoCapture: Bool {
        guard camera.settings.singleCameraMode == .video, let crop = videoCaptureCropSize else { return false }
        return crop.width > crop.height
    }

    private var activeSinglePreviewAspectRatio: CGFloat? {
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

    private func selectOverlayGridSlot(_ slot: CameraOverlayGridSlot, fromPreview: Bool = false) {
        overlayEditorOpenedFromPreview = fromPreview   // OVLTAPOUT1112
        guard overlayGridLibrary.document(for: slot) != nil else {
            controlsExpanded = false
            editingOverlayShown = true
            editingOverlayGridSlot = slot
            editingOverlayPhoto = overlayGridPhotoStore.previewImage(
                for: slot,
                library: overlayGridPhotoLibrary
            )
            CameraDiagnostics.shared.record("overlay_grid_editor_opened", fields: [
                "slot": String(slot.rawValue),
                "source": "empty_slot"
            ])
            return
        }
        if camera.settings.overlayGridSlot == slot {
            controlsExpanded = false
            editingOverlayShown = camera.settings.overlayShowsGrid
            editingOverlayGridSlot = slot
            editingOverlayPhoto = overlayGridPhotoStore.previewImage(
                for: slot,
                library: overlayGridPhotoLibrary
            )
            CameraDiagnostics.shared.record("overlay_grid_editor_opened", fields: [
                "slot": String(slot.rawValue),
                "source": "selected_slot"
            ])
            return
        }
        var updated = camera.settings
        updated.overlayGridSlot = slot
        camera.applySettings(updated)
        refreshActiveOverlayPhoto(for: slot)
        CameraDiagnostics.shared.record("overlay_grid_selected", fields: [
            "slot": String(slot.rawValue),
            "mode": camera.settings.mode.rawValue,
            "graph": camera.activeCaptureGraph.rawValue
        ])
    }

    private func saveOverlayGrid(
        _ document: OverlayVectorDocument,
        in slot: CameraOverlayGridSlot
    ) throws {
        let updatedLibrary = try overlayGridStore.replace(
            document,
            in: slot,
            library: overlayGridLibrary
        )
        overlayGridLibrary = updatedLibrary
        var updatedSettings = camera.settings
        // OVLSHOW1029/OVLSEP1030: Save activates the slot and its grid only while the Show
        // checkbox is on; off hides the grid (the slot stays for its photo).
        if editingOverlayShown {
            updatedSettings.overlayGridSlot = slot
            updatedSettings.overlayShowsGrid = true
        } else if updatedSettings.overlayGridSlot == slot {
            updatedSettings.overlayShowsGrid = false
        }
        camera.applySettings(updatedSettings)
        refreshActiveOverlayPhoto(for: slot)
        editingOverlayGridSlot = nil
        editingOverlayPhoto = nil
        CameraDiagnostics.shared.record("overlay_grid_saved", fields: [
            "slot": String(slot.rawValue),
            "path_count": String(document.paths.count),
            "mode": camera.settings.mode.rawValue,
            "graph": camera.activeCaptureGraph.rawValue
        ])
    }

    private func reconcileOverlayGridSelection() {
        if let overlayGridLoadError {
            CameraDiagnostics.shared.record("overlay_grid_load_failed", fields: [
                "error": overlayGridLoadError
            ])
            self.overlayGridLoadError = nil
        }
        if let overlayGridPhotoLoadError {
            CameraDiagnostics.shared.record("overlay_grid_photo_load_failed", fields: [
                "error": overlayGridPhotoLoadError
            ])
            self.overlayGridPhotoLoadError = nil
        }
        guard let slot = camera.settings.overlayGridSlot,
              overlayGridLibrary.document(for: slot) == nil,
              !overlayGridPhotoLibrary.configuredSlots.contains(slot) else { return }
        var updated = camera.settings
        updated.overlayGridSlot = nil
        camera.applySettings(updated)
        CameraDiagnostics.shared.record("overlay_grid_missing_selection_recovered", fields: [
            "slot": String(slot.rawValue)
        ])
    }

    private func importOverlayGridPhoto(
        _ slot: CameraOverlayGridSlot,
        _ item: PhotosPickerItem
    ) {
        overlayGridPhotoImportTask?.cancel()
        overlayGridPhotoImportTask = Task { @MainActor in
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    throw OverlayGridPhotoStoreError.invalidImage
                }
                try Task.checkCancellation()
                overlayGridPhotoLibrary = try overlayGridPhotoStore.replace(
                    data,
                    in: slot,
                    library: overlayGridPhotoLibrary
                )
                var updated = camera.settings
                // OVLSEP1030: a photo switches the slot on and shows the photo; whether the
                // slot's grid is shown is the Grid checkbox's business.
                updated.overlayGridSlot = slot
                updated.overlayShowsPhoto = true
                camera.applySettings(updated)
                refreshActiveOverlayPhoto(for: slot)
                controlsExpanded = false
                CameraDiagnostics.shared.record("overlay_grid_photo_imported", fields: [
                    "slot": String(slot.rawValue),
                    "byte_count": String(data.count)
                ])
            } catch is CancellationError {
                return
            } catch {
                camera.lastError = error.localizedDescription
                CameraDiagnostics.shared.record("overlay_grid_photo_import_failed", fields: [
                    "slot": String(slot.rawValue),
                    "error": error.localizedDescription
                ])
            }
        }
    }

    // OVLSEP1030: grid popup checkboxes. The slot row shows/hides the whole slot; the Grid and
    // Photo rows show/hide each layer and switch the active slot when they belong to another.
    private func toggleOverlaySlot(_ slot: CameraOverlayGridSlot) {
        var updated = camera.settings
        updated.overlayGridSlot = updated.overlayGridSlot == slot ? nil : slot
        camera.applySettings(updated)
        refreshActiveOverlayPhoto()
    }

    private func toggleOverlayGridLayer(_ slot: CameraOverlayGridSlot) {
        var updated = camera.settings
        if updated.overlayGridSlot == slot {
            updated.overlayShowsGrid.toggle()
        } else {
            updated.overlayGridSlot = slot
            updated.overlayShowsGrid = true
        }
        camera.applySettings(updated)
        refreshActiveOverlayPhoto()
    }

    private func toggleOverlayPhotoLayer(_ slot: CameraOverlayGridSlot) {
        var updated = camera.settings
        if updated.overlayGridSlot == slot {
            updated.overlayShowsPhoto.toggle()
        } else {
            updated.overlayGridSlot = slot
            updated.overlayShowsPhoto = true
        }
        camera.applySettings(updated)
        refreshActiveOverlayPhoto()
    }

    private func removeOverlayGridPhoto(_ slot: CameraOverlayGridSlot) {
        do {
            overlayGridPhotoLibrary = try overlayGridPhotoStore.remove(
                from: slot,
                library: overlayGridPhotoLibrary
            )
            if camera.settings.overlayGridSlot == slot,
               overlayGridLibrary.document(for: slot) == nil {
                var updated = camera.settings
                updated.overlayGridSlot = nil
                camera.applySettings(updated)
            }
            refreshActiveOverlayPhoto()
            CameraDiagnostics.shared.record("overlay_grid_photo_removed", fields: [
                "slot": String(slot.rawValue)
            ])
        } catch {
            camera.lastError = error.localizedDescription
            CameraDiagnostics.shared.record("overlay_grid_photo_remove_failed", fields: [
                "slot": String(slot.rawValue),
                "error": error.localizedDescription
            ])
        }
    }

    private func refreshActiveOverlayPhoto(for slot: CameraOverlayGridSlot? = nil) {
        guard camera.settings.overlayShowsPhoto,
              let selectedSlot = slot ?? camera.settings.overlayGridSlot else {
            activeOverlayPhoto = nil
            return
        }
        activeOverlayPhoto = overlayGridPhotoStore.previewImage(
            for: selectedSlot,
            library: overlayGridPhotoLibrary
        )
    }

    private var orientationReadbackValue: String {
        "\(camera.physicalDeviceOrientation.rawValue)|"
            + "\(Int(camera.physicalDeviceOrientation.modeTextRotationAngle))|"
            + camera.cameraOrientationState.interfaceOrientation.rawValue
            + "|\(sceneInterfaceOrientation.rawValue)"
            + "|\(Int(cameraContentRotationDegrees))"
    }

    @ViewBuilder
    private func multiPhotoLayoutMenu(
        safeTop: CGFloat,
        cameraLayout: CameraUILayoutSnapshot,
        isCreatorPromptEditing: Bool
    ) -> some View {
        if camera.settings.mode == .multiPhoto && !isCreatorPromptEditing {
            HStack(spacing: 8) {
                CameraTopLayoutMenu(
                    title: "Preview Layout",
                    selected: camera.multiPhotoPreviewLayout,
                    options: MultiPhotoPreviewLayout.allCases,
                    optionTitle: { $0.localizedTitle },
                    optionSymbol: { $0.symbol },
                    optionIdentifier: { $0.rawValue },
                    onSelect: { layout in
                        previewCustomization.select("photo", custom: false)
                        camera.setMultiPhotoPreviewLayout(layout)
                    },
                    accessibilityIdentifier: "shotguide.camera.multiPhotoLayout",
                    presetSelectionEnabled: !previewCustomization.editing
                )
                Button {
                    showingMultiPhotoCustomMenu.toggle()
                } label: {
                    Label("Custom", systemImage: "slider.horizontal.3")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(minHeight: CameraSettingsUIStyle.rowMinimumHeight)
                }
                .buttonStyle(.plain)
                .foregroundStyle(previewCustomization.enabled.contains("photo") ? .yellow : .white)
                .accessibilityIdentifier("shotguide.camera.multiPhotoCustom")
                .cameraInViewMenu(isPresented: $showingMultiPhotoCustomMenu, arrowEdge: .top) {
                    CameraBoundedScrollContent(maxHeight: CameraSettingsUIStyle.boundedPopoverMaximumHeight) {
                        customPreviewLayoutMenu { showingMultiPhotoCustomMenu = false }
                    }
                    .cameraTopPopoverSurface()
                }
                // WIDEBIG1112: one big photo from the wide and ultra-wide shots.
                CameraTopSelectionMenu(
                    title: "Merge",
                    selected: camera.multiPhotoMergeMode,
                    options: MultiPhotoMergeMode.allCases,
                    optionTitle: { $0 == .wideExtended ? "Wide + Ultra Wide (big)" : "Off" },
                    onSelect: camera.setMultiPhotoMergeMode,
                    optionIdentifier: { "shotguide.camera.multiPhotoMerge.\($0.rawValue)" }
                ) {
                    Label("Merge", systemImage: "square.on.square")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(minHeight: CameraSettingsUIStyle.rowMinimumHeight)
                        .foregroundStyle(camera.multiPhotoMergeMode == .off ? .white : .yellow)
                }
                .accessibilityIdentifier("shotguide.camera.multiPhotoMerge")
            }
            // SUBDRG1031 / ROTWID1031: like the other sub widgets, drag to move and turn with the device.
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { recordSubWidgetFrame($0) }
            .simultaneousGesture(subWidgetDragGesture)
            .rotationEffect(.degrees(cameraContentRotationDegrees))
            .animation(.easeInOut(duration: 0.2), value: cameraContentRotationDegrees)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.top, max(0, cameraLayout.contextBarTop - safeTop))
            .padding(.horizontal, 18)
            .offset(subWidgetOffset)
        }
    }

    private func setRideHUDEnabled(_ enabled: Bool) {
        var updated = camera.settings
        updated.setRideHUDEnabledForRecording(enabled)
        camera.applySettings(updated)
        if !enabled {
            endRideHUDEditing()
        }
    }

    private func beginRideHUDEditing(selecting widget: RideHUDWidgetID? = nil) {
        guard !camera.isRecording,
              !previewCustomization.editing,
              camera.settings.rideHUDEnabled,
              camera.settings.mode == .dualCapture || camera.settings.mode == .dualAspect else { return }
        if !isRideHUDEditing {
            isRideHUDEditing = true
            CameraDiagnostics.shared.record("ride_hud_editing_changed", fields: [
                "state": "entered"
            ])
        }
        setRideHUDSelection(widget)
    }

    /// Independent reader sits below the camera pane. Overlay position/size is set by press-and-hold.
    private var creatorPromptLayout: CreatorPromptLayout { .bottom }

    private var creatorStoredOverlayFrame: CameraOverlayKit.NormalizedRect? {
        creatorOverlayFrameOverride ?? CreatorPromptOverlayFrame.parse(creatorOverlayFrameRawValue)
    }

    private func commitCreatorOverlayFrame(_ rect: CameraOverlayKit.NormalizedRect) {
        creatorOverlayFrameOverride = rect
        if CameraCaptureController.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) {
            creatorOverlayFrameRawValue = CreatorPromptOverlayFrame.format(rect)
        }
    }

    private var creatorPromptPresentation: CreatorPromptPresentation {
        creatorPromptPresentationOverride ?? CreatorPromptPresentation.resolve(
            storedValue: creatorPromptPresentationRawValue,
            isSingleSensor: camera.settings.isSingleSensorCreator
        )
    }

    private var creatorPromptDimmingValue: Double {
        creatorPromptDimmingOverride ?? creatorPromptDimming
    }

    private var creatorPromptDimmingBinding: Binding<Double> {
        Binding(get: { creatorPromptDimmingValue }, set: { value in
            if CameraCaptureController.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) {
                creatorPromptDimming = value
            } else {
                creatorPromptDimmingOverride = value
            }
        })
    }

    private func setCreatorPromptPresentation(_ presentation: CreatorPromptPresentation) {
        guard camera.settings.mode == .creator, !camera.isRecording, camera.countdown == nil else { return }
        if CameraCaptureController.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) {
            creatorPromptPresentationRawValue = presentation.rawValue
        } else {
            creatorPromptPresentationOverride = presentation
        }
        CameraDiagnostics.shared.record("creator_prompt_presentation_changed", fields: [
            "presentation": presentation.rawValue,
            "single_sensor": String(camera.settings.isSingleSensorCreator),
            "dimming_enabled": String(presentation.permitsDimming)
        ])
    }

    private func endRideHUDEditing() {
        let wasEditing = isRideHUDEditing
        if wasEditing {
            saveRideHUDLayout()
        }
        isRideHUDEditing = false
        setRideHUDSelection(nil)
        rideHUDDragOrigin = nil
        rideHUDScaleOrigin = nil
        if wasEditing {
            CameraDiagnostics.shared.record("ride_hud_editing_changed", fields: [
                "state": "exited"
            ])
        }
    }

    private func setRideHUDSelection(_ widget: RideHUDWidgetID?) {
        guard rideHUDSelectedWidget != widget else { return }
        rideHUDSelectedWidget = widget
        CameraDiagnostics.shared.record("ride_hud_widget_selection_changed", fields: [
            "widget_id": widget?.rawValue ?? "none"
        ])
    }

    private func setRideHUDStyle(_ style: RideHUDStyle) {
        var updated = camera.settings
        updated.rideHUDStyle = style
        camera.applySettings(updated)
    }

    private func toggleRideHUDDerivedOutput() {
        var updated = camera.settings
        updated.rideHUDDerivedOutput = updated.rideHUDDerivedOutput == .synchronizedHUD
            ? .originalsOnly
            : .synchronizedHUD
        RideHUDRecordingOutputPreferences.recordExplicitSelection(for: updated.mode,
            persists: CameraCaptureController.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments))
        camera.applySettings(updated)
    }

    private func setRideHUDOpacity(_ opacity: Double) {
        rideHUDOpacity = min(max(opacity, 0.35), 1)
    }

    private func setRideHUDMapBackgroundEnabled(_ enabled: Bool) {
        guard !camera.isRecording, camera.countdown == nil, !isRideHUDEditing else { return }
        rideHUDLayout.mapBackgroundEnabled = enabled
        saveRideHUDLayout()
    }

    var rideHUDExportLayout: RideHUDExportLayout {
        let output = multiVideoOutputPixelSize(for: camera.dualPreviewConfiguration.mainPane)
        return rideHUDLayout.exportLayout(style: camera.settings.rideHUDStyle, opacity: rideHUDOpacity,
            landscapePresentation: multiCameraLandscapePresentation && (output.map { $0.width > $0.height } ?? false))
    }

    private func saveRideHUDLayout() {
        camera.updateRideHUDMapOrientation(rideHUDLayout.mapOrientation)
        guard CameraCaptureController.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) else {
            recordRideHUDLayoutChange()
            return
        }
        rideHUDLayout.save()
        let map = rideHUDLayout.layout(for: .map)
        rideHUDMapNormalizedX = map.normalizedX
        rideHUDMapNormalizedY = map.normalizedY
        rideHUDMapScale = map.scale
        rideHUDMapCustomized = true
        recordRideHUDLayoutChange()
    }

    private func recordRideHUDLayoutChange() {
        CameraDiagnostics.shared.record("hud_layout_changed", fields: [
            "mode": camera.settings.mode.rawValue,
            "orientation": camera.cameraOrientationState.interfaceOrientation.rawValue,
            "layout": rideHUDLayout.diagnosticValue,
            "opacity": rideHUDOpacity.formatted(.number.precision(.fractionLength(2)))
        ])
    }

    private func rideHUDWidth(in size: CGSize) -> CGFloat {
        let base = min(320, max(180, size.width * 0.57))
        return min(max(180, size.width - 36), base * rideHUDScale)
    }

    private func rideHUDCenter(in size: CGSize, width: CGFloat) -> CGPoint {
        let horizontalInset = width / 2 + 18
        let x = min(max(rideHUDNormalizedX * size.width, horizontalInset), size.width - horizontalInset)
        let yInset = min(max(132, size.height * 0.16), 220)
        let y = min(max(rideHUDNormalizedY * size.height, yInset), size.height - yInset)
        return CGPoint(x: x, y: y)
    }

    private func rideHUDDragGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                guard isRideHUDEditing, size.width > 0, size.height > 0 else { return }
                if rideHUDDragOrigin == nil {
                    rideHUDDragOrigin = CGPoint(x: rideHUDNormalizedX, y: rideHUDNormalizedY)
                }
                guard let origin = rideHUDDragOrigin else { return }
                // WGSNAP1031: weak magnet onto the layout grid.
                let center = FloatingWidgetSnap.snappedCenter(
                    CGPoint(x: origin.x * size.width + value.translation.width,
                            y: origin.y * size.height + value.translation.height),
                    size: rideHUDSize, in: size)
                rideHUDNormalizedX = min(max(center.x / size.width, 0.08), 0.92)
                rideHUDNormalizedY = min(max(center.y / size.height, 0.16), 0.84)
            }
            .onEnded { _ in
                rideHUDDragOrigin = nil
                CameraDiagnostics.shared.record("hud_layout_changed", fields: [
                    "mode": CameraMode.dualCapture.rawValue,
                    "orientation": camera.cameraOrientationState.interfaceOrientation.rawValue,
                    "normalized_x": rideHUDNormalizedX.formatted(.number.precision(.fractionLength(3))),
                    "normalized_y": rideHUDNormalizedY.formatted(.number.precision(.fractionLength(3))),
                    "scale": rideHUDScale.formatted(.number.precision(.fractionLength(2))),
                    "opacity": rideHUDOpacity.formatted(.number.precision(.fractionLength(2)))
                ])
            }
    }

    private func rideHUDMagnificationGesture(in size: CGSize) -> some Gesture {
        MagnificationGesture()
            .onChanged { value in
                guard isRideHUDEditing, size.width > 0 else { return }
                if rideHUDScaleOrigin == nil {
                    rideHUDScaleOrigin = rideHUDScale
                }
                guard let origin = rideHUDScaleOrigin else { return }
                rideHUDScale = min(max(origin * Double(value), 0.75), 1.45)
            }
            .onEnded { _ in
                rideHUDScaleOrigin = nil
                CameraDiagnostics.shared.record("hud_layout_changed", fields: [
                    "mode": CameraMode.dualCapture.rawValue,
                    "orientation": camera.cameraOrientationState.interfaceOrientation.rawValue,
                    "normalized_x": rideHUDNormalizedX.formatted(.number.precision(.fractionLength(3))),
                    "normalized_y": rideHUDNormalizedY.formatted(.number.precision(.fractionLength(3))),
                    "scale": rideHUDScale.formatted(.number.precision(.fractionLength(2))),
                    "opacity": rideHUDOpacity.formatted(.number.precision(.fractionLength(2)))
                ])
            }
    }

    /// ALBSTALL1101 (user: the preview stalls after the album): a quick look at the album keeps the
    /// session running, because restarting it is what stalls the preview on return. A longer visit
    /// or a video (its sound must not share the capture audio session) gives the camera up.
    private static let albumCameraGraceSeconds = 15

    private func releaseCameraForAlbum() {
        guard showingRecentCapture, albumCameraRelease != nil else { return }
        albumCameraRelease?.cancel()
        albumCameraRelease = nil
        camera.stop()
    }

    private func openPhotoLibrary() {
        camera.lastError = nil
        albumCameraRelease?.cancel()
        albumCameraRelease = nil
        if camera.isRecording {
            camera.stop()
        } else {
            albumCameraRelease = Task { @MainActor in
                try? await Task.sleep(for: .seconds(Self.albumCameraGraceSeconds))
                guard !Task.isCancelled else { return }
                releaseCameraForAlbum()
            }
        }
        Task { @MainActor in
            await Task.yield()
            // ALBLAND1101: held sideways, the album appears without the upright slide-up.
            var transaction = Transaction()
            transaction.disablesAnimations = AppOrientationGate.opensInLandscape
            withTransaction(transaction) { showingRecentCapture = true }
        }
    }

    private var recordingBinding: Binding<Bool> {
        Binding(get: { camera.isRecording }, set: { _ in })
    }

    private var recordingPausedBinding: Binding<Bool> {
        Binding(get: { camera.isRecordingPaused }, set: { _ in })
    }

    private var errorPresented: Binding<Bool> {
        Binding(
            get: {
                // UXSTA1024K: the full-screen start-failure surface owns the message and the retry;
                // a modal on top of it blocks that button.
                camera.lastError != nil
                    && camera.screenRecordingRecovery == nil
                    && !camera.isStartFailureSurfaced
            },
            set: { if !$0 { camera.lastError = nil } }
        )
    }

    private var thermalWarningPresented: Binding<Bool> {
        Binding(
            get: { camera.thermalWarningMessage != nil },
            set: { if !$0 { camera.dismissThermalWarning() } }
        )
    }

    private var sensorRAWReviewPresented: Binding<Bool> {
        Binding(
            get: { camera.sensorRAWReview != nil },
            set: { if !$0 { camera.dismissSensorRAWReview() } }
        )
    }

    private var diagnosticsSharePresented: Binding<Bool> {
        Binding(
            get: { camera.diagnosticsShareURL != nil },
            set: { if !$0 { camera.dismissDiagnosticsShare() } }
        )
    }

    @ViewBuilder
    private var launchRecoveryOverlay: some View {
        if let mode = camera.recoveryModeAvailable, camera.accessState == .ready {
            Button {
                camera.retryRecoveredMode()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.clockwise.circle.fill")
                    Text("\(cameraUIString("camera.recovery.retry")) · \(mode.title)")
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.black.opacity(0.78), in: Capsule())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.top, 58)
            .accessibilityHint(cameraUIString("camera.recovery.hint"))
        }
    }

    @ViewBuilder
    private var captureStatusOverlay: some View {
        if let countdown = camera.countdown {
            Text("\(countdown)")
                .font(.system(size: 76, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.6), radius: 8)
                .accessibilityLabel("\(countdown) \(cameraUIString("camera.value.seconds"))")
                .accessibilityIdentifier("shotguide.capture.countdown")
                .accessibilityValue(String(countdown))
                .rotationEffect(.degrees(cameraContentRotationDegrees))
                .allowsHitTesting(false)
        } else if let progress = camera.multiPhotoProgress {
            VStack(spacing: 8) {
                Text(multiPhotoProgressTitle(progress.stage))
                    .font(.footnote.weight(.semibold))
                ProgressView(value: progress.fraction)
                    .tint(.yellow)
                    .frame(width: 180)
                Text("\(progress.completed) / \(progress.total)")
                    .font(.caption.monospacedDigit())
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 14))
            .accessibilityElement(children: .combine)
        } else if camera.isRecording {
            VStack(spacing: 4) {
                // REVIEW1111: read in its own view, so the 4 Hz clock does not re-evaluate the whole surface.
                RecordingDurationLabel(camera: camera, formatter: Self.durationFormatter)
                if let audioStatus = camera.airPodsRecordingStatus {
                    Text(audioStatus).font(.caption).multilineTextAlignment(.center)
                        .accessibilityIdentifier("shotguide.camera.airpodsAudioStatus")
                }
            }
                .font(.headline.monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(.red.opacity(0.86), in: Capsule())
                .padding(.top, 70)
                .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private func multiPhotoProgressTitle(_ stage: MultiPhotoWorkStage) -> String {
        switch stage {
        case .capturing: cameraUIString("camera.multiPhoto.progress.capturing")
        case .processing: cameraUIString("camera.multiPhoto.progress.processing")
        case .saving: cameraUIString("camera.multiPhoto.progress.saving")
        }
    }

    @ViewBuilder
    private var diagnosticsStatusOverlay: some View {
        // NOTICE1030: one pill for every short status. It stays 2 s (set by the controller), then
        // fades out over a second instead of vanishing.
        ZStack {
            if let status = camera.diagnosticsExportStatus {
                Text(status)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.78), in: Capsule())
                    .padding(.top, 54)
                    .padding(.horizontal, 24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .transition(.opacity)
                    .accessibilityLabel(status)
                    .accessibilityValue(status)
                    .accessibilityIdentifier("shotguide.camera.diagnosticsStatus")
            }
        }
        .animation(.easeOut(duration: 1.0), value: camera.diagnosticsExportStatus)
        .allowsHitTesting(false)
    }

    /// UXSTA1024K: the start-failure surface owns the screen while a start is failing, so it has to
    /// out-rank the expanded settings panel (10) or the retry button is unreachable.
    private var cameraAccessOverlayZIndex: Double {
        switch camera.startStatus {
        case .preparing, .failed: 11
        case .idle: 0
        }
    }

    @ViewBuilder
    private var cameraAccessOverlay: some View {
        switch camera.accessState {
        case .ready:
            EmptyView()
        case .restricted, .denied:
            // MDMUIX1001: the preview carries the notice; controls remain exposed.
            EmptyView()
        case .checking, .unavailable:
            // UXSTA1024K: while a start is failing, this surface carries the reason and, once the
            // 6s budget is spent, a retry. It is used for both `.checking` and `.unavailable` so the
            // copy does not change under the user when the Photo fallback also fails.
            if case .preparing(let reason) = camera.startStatus {
                cameraStatusView(
                    symbol: "camera",
                    title: cameraUIString("camera.start.preparing"),
                    detail: cameraUIString(reason.messageKey),
                    titleIdentifier: "shotguide.camera.start.preparing"
                )
            } else if case .failed(let reason) = camera.startStatus {
                cameraStatusView(
                    symbol: "camera.fill",
                    title: cameraUIString("camera.start.failed.title"),
                    detail: cameraUIString(reason.messageKey),
                    titleIdentifier: "shotguide.camera.start.failed",
                    onRetry: camera.retryCameraStart
                )
            } else if camera.accessState == .checking {
                cameraStatusView(
                    symbol: "camera",
                    title: cameraUIString("camera.access.state.checking"),
                    detail: cameraUIString("camera.access.detail.checking")
                )
            } else {
                cameraStatusView(
                    symbol: "camera.fill",
                    title: cameraUIString("camera.access.state.unavailable"),
                    detail: cameraUIString("camera.access.detail.unavailable"),
                    onReturnToPhoto: camera.returnToPhotoMode,
                    onRetry: camera.retryCameraStart
                )
            }
        }
    }

    private func cameraStatusView(
        symbol: String,
        title: String,
        detail: String,
        titleIdentifier: String? = nil,
        onReturnToPhoto: (() -> Void)? = nil,
        onRetry: (() -> Void)? = nil,
        onOpenSettings: (() -> Void)? = nil
    ) -> some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 42, weight: .semibold))
            // The identifier sits on the title, not on the container: an identifier plus a value on
            // a container turns it into one element and hides the buttons inside it.
            Text(title)
                .font(.headline)
                .accessibilityIdentifier(titleIdentifier ?? "shotguide.camera.access.title")
            Text(detail)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.8))
            if onReturnToPhoto != nil || onRetry != nil || onOpenSettings != nil {
                HStack(spacing: 10) {
                    if let onOpenSettings {
                        Button("Open Settings", action: onOpenSettings)
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("shotguide.camera.access.openSettings")
                    }
                    if let onReturnToPhoto {
                        Button(cameraUIString("camera.action.returnToPhoto"), action: onReturnToPhoto)
                            .buttonStyle(.borderedProminent)
                    }
                    if let onRetry {
                        Button(cameraUIString("camera.action.retry"), action: onRetry)
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("shotguide.camera.start.retry")
                    }
                }
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
        .background(.black.opacity(0.88))
    }

    private func cameraCaptureEvent(_ event: AVCaptureEvent) async {
        guard event.phase == .ended else { return }
        await MainActor.run { camera.captureFromCameraEvent() }
    }

    private static let durationFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.minute, .second]
        formatter.zeroFormattingBehavior = [.pad]
        return formatter
    }()
}



private struct RecordingDurationLabel: View {
    let camera: CameraCaptureController
    let formatter: DateComponentsFormatter

    var body: some View {
        Text(formatter.string(from: camera.recordingDuration) ?? "00:00")
            // UXOPT03: 표시 경과 시간을 계측할 수 있도록 식별자만 노출한다(시각 변화 없음).
            .accessibilityIdentifier("shotguide.camera.recordingDuration")
    }
}

/// Observes the same motion source as the leveling transform without
/// invalidating the full camera screen on every sensor update.
struct PhotoHorizonCropOverlay: View {
    @ObservedObject var monitor: HorizonPreviewRoll
    let source: CGSize
    /// HZFIX1029: the fixed leveling crop for an explicit photo resolution; nil follows the roll.
    var fixedCropRadians: Double? = nil
    /// Multi Photo draws the saved area as an outlined rectangle; Photo leaves it as a dimmed margin.
    var showsOutline = false
    let preview: CGRect
    let quarterTurn: Bool
    let captureRotationDegrees: Double?
    let accessibilityID: String

    #if SHOTGUIDE_RECORDING_ACCEPTANCE
    private static func logRect(_ enabled: Bool, _ line: String) {
        guard enabled else { return }
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("MPRECT.txt")
        if let handle = try? FileHandle(forWritingTo: url) { handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close() }
        else { try? line.write(to: url, atomically: true, encoding: .utf8) }
    }
    #endif

    var body: some View {
        let roll = HorizonLeveling.clampedRoll(monitor.radians ?? 0, fixedCropRadians: fixedCropRadians)
        if roll.isFinite {
            let crop = fixedCropRadians != nil || abs(roll) > 0.5 * .pi / 180
                ? HorizonLeveling.outputCropRect(
                    width: Int(source.width), height: Int(source.height), rollRadians: roll,
                    fixedCropRadians: fixedCropRadians
                ) : CGRect(origin: .zero, size: source)
            let box = VideoFramingGeometry.previewCropRect(
                source: source, crop: crop, preview: preview, quarterTurn: quarterTurn
            )
            #if SHOTGUIDE_RECORDING_ACCEPTANCE
            let _ = Self.logRect(showsOutline, "\(accessibilityID) source=\(source) crop=\(crop) preview=\(preview) quarterTurn=\(quarterTurn) box=\(box) fixed=\(String(describing: fixedCropRadians))\n")
            #endif
            let cropAccessibilityValue = captureRotationDegrees.flatMap { rotation in
                PhotoRasterGeometry.uprightEstimatedOutputSize(
                    source: crop.size,
                    requested: nil,
                    horizonRollRadians: nil,
                    captureRotationDegrees: rotation
                )
            }.map { "\(Int($0.width)) × \(Int($0.height))" }
                ?? "Output Pending · Capture orientation readback"
            ZStack {
                Path { path in
                    path.addRect(preview)
                    path.addRect(box)
                }
                .fill(.black.opacity(0.6), style: FillStyle(eoFill: true))
                Rectangle()
                    .fill(.clear) // PRVZM1015A: retain saved-frame bounds without a yellow outline.
                    .overlay { if showsOutline { Rectangle().stroke(.yellow.opacity(0.9), lineWidth: 1.5) } }
                    .frame(width: box.width, height: box.height)
                    .position(x: box.midX, y: box.midY)
                    .accessibilityIdentifier(accessibilityID)
                    .accessibilityLabel("Saved Horizon Lock crop")
                    .accessibilityValue(cropAccessibilityValue)
            }
            .allowsHitTesting(false)
        }
    }
}

struct PhotoHorizonPreviewLevel: ViewModifier {
    @ObservedObject var monitor: HorizonPreviewRoll
    let active: Bool
    /// LEVELFIX1030: a fixed-size crop corrects the tilt only up to its angle.
    var fixedCropRadians: Double? = nil

    func body(content: Content) -> some View {
        // Keep the full camera raster at native fit. The crop is shown as an
        // overlay from the same pixel geometry used by the saved image.
        let roll = active ? HorizonLeveling.clampedRoll(
            PhotoHorizonPreviewPolicy.correctionRadians(residual: monitor.radians ?? 0),
            fixedCropRadians: fixedCropRadians
        ) : 0
        content
            .rotationEffect(.radians(-roll))
            .transaction { transaction in
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
    }
}

private struct SceneOrientationReader: UIViewRepresentable {
    let onChange: (UIInterfaceOrientation) -> Void

    func makeUIView(context: Context) -> SceneOrientationReaderView {
        let view = SceneOrientationReaderView()
        view.onChange = onChange
        return view
    }

    func updateUIView(_ uiView: SceneOrientationReaderView, context: Context) {
        uiView.onChange = onChange
        uiView.reportOrientation()
    }
}

private final class SceneOrientationReaderView: UIView {
    var onChange: ((UIInterfaceOrientation) -> Void)?
    private var lastOrientation: UIInterfaceOrientation?
    private var hasScheduledOrientationReport = false

    override func didMoveToWindow() {
        super.didMoveToWindow()
        reportOrientation()
        scheduleOrientationReport()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        reportOrientation()
        scheduleOrientationReport()
    }

    private func scheduleOrientationReport() {
        guard !hasScheduledOrientationReport else { return }
        hasScheduledOrientationReport = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.hasScheduledOrientationReport = false
            self.reportOrientation()
        }
    }

    func reportOrientation() {
        guard let orientation = window?.windowScene?.effectiveGeometry.interfaceOrientation,
              orientation != .unknown,
              orientation != lastOrientation else { return }
        lastOrientation = orientation
        onChange?(orientation)
    }
}

#Preview {
    GuideEditorView()
}

/// LITE1103: the meter changes 10 times a second. Only this view reads it, so the camera screen
/// around it is not evaluated again with every level.
private struct LiveAudioWaveformOverlay: View {
    let camera: CameraCaptureController
    let isGlobalEditing: Bool
    let minimumTop: CGFloat
    let safeTop: CGFloat
    let safeLeading: CGFloat
    let orientation: CameraInterfaceOrientation
    let rotationDegrees: Double

    var body: some View {
        AdjustableAudioWaveformOverlay(
            snapshots: camera.displayedAudioWaveforms,
            readiness: camera.audioWaveformInputReadiness,
            isGlobalEditing: isGlobalEditing,
            minimumTop: minimumTop,
            safeTop: safeTop,
            safeLeading: safeLeading,
            orientation: orientation,
            rotationDegrees: rotationDegrees
        )
    }
}
