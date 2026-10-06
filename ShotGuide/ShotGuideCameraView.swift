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
        .filter { $0.resolution == selectedResolution }
        .map(\.frameRate)
    guard let maximumRate = rates.max() else { return currentFrameRate }
    return selectedResolution == currentResolution && rates.contains(currentFrameRate)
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
    @State private var overlayGridLoadError: String?
    @State private var overlayGridPhotoLoadError: String?
    @State private var showingEditor = false
    @State private var showingGuides = false
    @State private var showingRecentCapture = false
    @State private var showingAdvancedSettings = false
    @State private var showingDualRecordingSettings = false
    @State private var controlsExpanded = false
    @State private var focusPoint: CGPoint?
    @StateObject private var previewCustomization = CameraPreviewCustomization()
    @State private var showingCreatorSettings = false
    @State private var showingLUTPicker = false
    @State private var showingResourceStatus = false
    @State private var isRideHUDEditing = false
    @State private var rideHUDSelectedWidget: RideHUDWidgetID?
    @State private var rideHUDDragOrigin: CGPoint?
    @State private var rideHUDScaleOrigin: Double?
    @State private var isWaveformEditing = false
    @State private var creatorPromptEditing = false
    @State private var creatorEditorFocused = false
    @State private var creatorPromptPresentationOverride: CreatorPromptPresentation?
    @State private var creatorPromptDimmingOverride: Double?
    @State private var creatorPromptOpenFileRequest = 0
    @State private var keyboardVisibleTop: CGFloat?
    @State private var rideHUDLayout: RideHUDLayoutSnapshot
    @State private var keyboardHeight: CGFloat = 0
    @State private var uiScreenInstanceID = UUID()
    @State private var sceneInterfaceOrientation = CameraInterfaceOrientation.portrait
    @State private var dualAspectMenuLayout: DualAspectPreviewLayout?
    @State private var dualMenuFrames: [MultiCamPreviewPane: CGRect] = [:]
    @State private var singleMenuFrame: CGRect = .zero
    @State private var multiPreviewOrigin: CGPoint = .zero
    @State private var multiPhotoRoleOrder = MultiPhotoProductionResultPolicy.allowedRoles
    @State private var showingMultiPhotoCustomMenu = false
    @State private var presentedSensorMenuID: String?
    @State private var sensorMenuPages: [String: SensorPreviewMenuPage] = [:]
    @AppStorage("shotguide.creator.script") private var creatorScript = ""
    @AppStorage("shotguide.creator.fontSize") private var creatorFontSize = 30.0
    // PRMKAR1003: Studio's Korean TXT default is 6 characters/second. Keep the old points/sec preference untouched.
    @AppStorage("shotguide.creator.secondsPerCharacter") private var creatorSecondsPerCharacter = TeleprompterCadence.defaultSecondsPerCharacter
    @AppStorage("shotguide.creator.opacity") private var creatorOpacity = 0.82
    @AppStorage("shotguide.creator.prompt.presentation") private var creatorPromptPresentationRawValue = ""
    @AppStorage("shotguide.creator.prompt.dimming") private var creatorPromptDimming = 0.5
    @AppStorage("shotguide.creator.textColor") private var creatorTextColor = "#FFFFFF"
    @AppStorage("shotguide.creator.backgroundColor") private var creatorBackgroundColor = ""
    @AppStorage("shotguide.creator.prompt.layout") private var creatorPromptLayoutRawValue = CreatorPromptLayout.top.rawValue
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
        if arguments.contains("-ShotGuideUITestResetRideHUDLayout"),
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
            if arguments.contains("-ShotGuideUITestResetOverlayGrid") {
                try overlayGridStore.reset()
            }
            overlayGridLibrary = try overlayGridStore.load()
        } catch {
            overlayGridLoadError = error.localizedDescription
        }
        do {
            if arguments.contains("-ShotGuideUITestResetOverlayGrid") {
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
        let testOverlayGridSlot = arguments.firstIndex(of: "-ShotGuideUITestOpenOverlayGridSlot").flatMap {
            arguments.indices.contains($0 + 1) ? Int(arguments[$0 + 1]) : nil
        }.flatMap(CameraOverlayGridSlot.init(rawValue:))
        _editingOverlayGridSlot = State(initialValue: testOverlayGridSlot)
        _editingOverlayPhoto = State(initialValue: testOverlayGridSlot.flatMap { slot in
            overlayGridPhotoStore.previewImage(for: slot, library: overlayGridPhotoLibrary)
        })
        _overlayGridLoadError = State(initialValue: overlayGridLoadError)
        _overlayGridPhotoLoadError = State(initialValue: overlayGridPhotoLoadError)
        // MAPNEO1002: preview fixtures reset only their in-memory layout.
        _rideHUDLayout = State(initialValue: arguments.contains("-ShotGuideUITestResetRideHUDLayout")
            ? .dashboardDefault : RideHUDLayoutSnapshot.load())
        _controlsExpanded = State(
            initialValue: arguments.contains("-ShotGuideControlsExpanded")
        )
    }

    var body: some View {
        let _ = camera.orientationApplicationRevision
        cameraSurface
            .background(.black)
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
            .fullScreenCover(isPresented: $showingRecentCapture, onDismiss: camera.resumePreview) {
                PhotoLibraryView()
            }
            .fullScreenCover(isPresented: sensorRAWReviewPresented, onDismiss: camera.resumePreview) {
                if let review = camera.sensorRAWReview {
                    SensorRAWReviewView(review: review, onDone: camera.dismissSensorRAWReview)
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
            .alert("ShotGuide", isPresented: errorPresented) {
                Button(cameraUIString("camera.alert.saveDiagnostics")) { camera.exportDiagnostics() }
                Button(cameraUIString("camera.alert.ok"), role: .cancel) { camera.lastError = nil }
            } message: {
                Text(camera.lastError ?? "")
            }
            .confirmationDialog("Microphone / Format", isPresented: Binding(
                get: { camera.microphoneFormatConflict != nil },
                set: { if !$0 { camera.resolveMicrophoneFormatConflict(useEnhanced: nil) } }
            ), titleVisibility: .visible) {
                Button("Keep Format · Standard Microphone") { camera.resolveMicrophoneFormatConflict(useEnhanced: false) }
                if camera.hasSupportedMicrophoneAlternative {
                    Button("Use Supported Format · Enhanced Microphone") { camera.resolveMicrophoneFormatConflict(useEnhanced: true) }
                }
                Button("Cancel", role: .cancel) { camera.resolveMicrophoneFormatConflict(useEnhanced: nil) }
            } message: {
                Text(camera.microphoneFormatConflict ?? "")
            }
            .alert("Device Status Warning", isPresented: thermalWarningPresented) {
                Button("OK", role: .cancel) { camera.dismissThermalWarning() }
            } message: {
                Text(camera.thermalWarningMessage ?? "")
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
            let creatorPromptAvailable = CameraOverlayKit.NormalizedRect(
                x: Double(safeLeading / max(proxy.size.width, 1)),
                y: Double(cameraLayout.previewTop / max(proxy.size.height, 1)),
                width: Double(safeWidth / max(proxy.size.width, 1)),
                height: Double(max(1, creatorPromptAvailableBottom - cameraLayout.previewTop)
                    / max(proxy.size.height, 1))
            )
            let creatorPromptGeometry = CreatorPromptLayoutEngine().geometry(
                for: creatorPromptLayout,
                in: creatorPromptAvailable,
                physicalOrientation: camera.physicalDeviceOrientation,
                contentRotationDegrees: cameraContentRotationDegrees,
                // PRMBEN1002: reserve enough space for five readable rows and 44pt controls.
                promptFraction: creatorScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.35 : 0.55
            )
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
            let creatorCameraTop = camera.settings.isSingleSensorCreator
                && !isCreatorPromptEditing
                && creatorPromptGeometry.camera.y <= creatorPromptAvailable.y
                ? min(creatorCameraPane.minY, CameraUIControlMetrics.topActionRowHeight + 4)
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
            ZStack {
                Color.black.ignoresSafeArea()

                SceneOrientationReader { orientation in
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
                            gridLayers: camera.settings.previewGridLayers,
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
                            gridLayers: camera.settings.previewGridLayers,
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
                            onFocusRequested: { pane, point in camera.focusAndExpose(at: point, pane: pane) }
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
                            automaticallyTilesPanes: camera.settings.mode == .creator,
                            graphGeneration: camera.dualPreviewGeneration,
                            attachesPreviewConnections: camera.multiCamPreviewAttachAllowed
                                && nativePreviewReady,
                            rotationAngle: camera.videoRotationAngle,
                            usesHorizonLevelRotation: camera.orientationLock == .automatic,
                            horizonLockMode: camera.settings.horizonLockMode,
                            processingMode: camera.settings.multiCamProcessingMode,
                            previewService: camera.dualPreviewService,
                            configuration: camera.dualPreviewConfiguration.applyingGridPreset(camera.settings.gridPreset),
                            gridLayers: camera.settings.previewGridLayers,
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
                            }
                        )
                        .overlay {
                            if camera.settings.horizonLockMode.isEnabled {
                                ForEach([MultiCamPreviewPane.front, .back], id: \.self) { pane in
                                    if let bounds = dualMenuFrames[pane], !bounds.isEmpty,
                                       let output = multiVideoOutputPixelSize(for: pane) {
                                        let box = camera.settings.mode == .creator
                                            ? bounds : AVMakeRect(aspectRatio: output, insideRect: bounds)
                                        Rectangle()
                                            .strokeBorder(.yellow, lineWidth: 1)
                                            .frame(width: box.width, height: box.height)
                                            .position(x: box.midX, y: box.midY)
                                            .allowsHitTesting(false)
                                            .accessibilityIdentifier("shotguide.multicam.crop.\(pane.rawValue)")
                                            .accessibilityLabel("Saved Horizon Lock crop")
                                            .accessibilityValue("\(Int(output.width)) × \(Int(output.height))")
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
                        isEnabled: camera.accessState == .ready && !camera.isBusy,
                        defaultSoundDisabled: false
                    ) { event in
                        await cameraCaptureEvent(event)
                    }
                    .contentShape(Path(CGRect(
                        x: previewSurface == .multiPhoto ? safeLeading : 0,
                        y: previewSurface == .multiPhoto ? multiPhotoPreviewTop : 0,
                        width: previewSurface == .multiPhoto ? safeWidth : proxy.size.width,
                        height: previewSurface == .multiPhoto
                            ? max(1, multiPhotoPreviewBottom - multiPhotoPreviewTop) : proxy.size.height
                    )))
                    .frame(
                        width: camera.settings.mode == .creator
                            ? creatorCameraFrame.width : proxy.size.width,
                        height: camera.settings.mode == .creator
                            ? creatorCameraFrame.height : proxy.size.height
                    )
                    .clipped()
                    .modifier(CreatorSinglePreviewAccessibility(
                        isEnabled: camera.settings.mode == .creator && previewSurface == .single
                    ))
                    .position(
                        x: camera.settings.mode == .creator
                            ? creatorCameraFrame.midX : proxy.size.width / 2,
                        y: camera.settings.mode == .creator
                            ? creatorCameraFrame.midY : proxy.size.height / 2
                    )
                    // FLTCRN1001: the image-corner menus must stay above the
                    // controls' full-canvas touch surface, even with HUD enabled.
                    // Expanded settings retain their overlay priority.
                    .zIndex(previewSurface == .multiPhoto ? (controlsExpanded ? 1 : 3) : 0)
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
                        ? [] : camera.settings.previewGridLayers,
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
                        ? camera.physicalDeviceOrientation : nil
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

                if !camera.settings.usesMultiCamSession,
                   camera.settings.mode != .dualAspect,
                   camera.settings.mode != .multiPhoto,
                   camera.settings.histogramEnabled
                    || camera.settings.zebraEnabled
                    || camera.settings.focusPeakingEnabled
                    || camera.settings.waveformEnabled
                    || camera.settings.rgbParadeEnabled
                    || camera.settings.vectorscopeEnabled {
                    CameraAnalysisOverlay(
                        sensorDriver: camera.sensorDriver,
                        visibleAspectRatio: activeSinglePreviewAspectRatio ?? 0.75,
                        rotationAngle: singleSensorPreviewRotation,
                        histogramEnabled: camera.settings.histogramEnabled,
                        zebraEnabled: camera.settings.zebraEnabled,
                        focusPeakingEnabled: camera.settings.focusPeakingEnabled,
                        waveformEnabled: camera.settings.waveformEnabled,
                        rgbParadeEnabled: camera.settings.rgbParadeEnabled,
                        vectorscopeEnabled: camera.settings.vectorscopeEnabled
                    )
                    .ignoresSafeArea()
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
                        isRideHUDEditing: isRideHUDEditing,
                        isCustomLayoutEditing: previewCustomization.editing,
                        onToggleRideHUD: { setRideHUDEnabled(!camera.settings.rideHUDEnabled) },
                        onSelectRideHUDStyle: setRideHUDStyle,
                        onToggleRideHUDDerivedOutput: toggleRideHUDDerivedOutput,
                        onSetRideHUDOpacity: setRideHUDOpacity,
                        onPromptEdit: {
                            guard camera.settings.mode == .creator, !camera.isRecording else { return }
                            creatorPromptEditing = true
                        },
                        onPromptOpenTextFile: {
                            guard camera.settings.mode == .creator, !camera.isRecording else { return }
                            creatorPromptOpenFileRequest &+= 1
                            showingCreatorSettings = true
                        },
                        onPromptSettings: {
                            guard camera.settings.mode == .creator, !camera.isRecording else { return }
                            showingCreatorSettings = true
                        },
                        creatorPromptLayout: creatorPromptLayout,
                        onSelectCreatorPromptLayout: setCreatorPromptLayout,
                        creatorPromptPresentation: creatorPromptPresentation,
                        onSelectCreatorPromptPresentation: setCreatorPromptPresentation
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, CameraUIControlMetrics.secondaryMenuTopPadding)
                    // CRLAYT1006: a narrow phone must leave room for the meter
                    // now sharing this row, rather than centering beneath it.
                    .padding(.leading, portraitLayout && reservesDockedAudioWaveform
                        ? CameraUIControlMetrics.secondaryMenuAudioLeadingInset
                        : CameraUIControlMetrics.topBarOuterMargin)
                    .padding(.trailing, CameraUIControlMetrics.topBarOuterMargin)
                    .zIndex(5)
                    .allowsHitTesting(!isRideHUDEditing)
                }

                if camera.settings.mode == .portrait {
                    PortraitModeBar(
                        settings: settingsBinding,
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
                    .padding(.top, CameraUIControlMetrics.secondaryMenuTopPadding)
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
                                layout: $rideHUDLayout,
                                selectedWidget: $rideHUDSelectedWidget,
                                onBeginEditing: { beginRideHUDEditing(selecting: $0) },
                                onSelectionChanged: setRideHUDSelection,
                                onLayoutChanged: saveRideHUDLayout
                            )
                            .frame(width: hudProxy.size.width, height: hudProxy.size.height)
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
                    // HUDLNG1003: clear bottom-control bounds must not intercept
                    // widget holds. Preview-corner menus keep priority at zIndex 3.
                    .zIndex(isRideHUDEditing ? 4 : 2.5)
                    .allowsHitTesting(!previewCustomization.editing)
                    .accessibilityAction(.escape, endRideHUDEditing)
                }

                multiPhotoLayoutMenu(safeTop: safeTop, cameraLayout: cameraLayout, isCreatorPromptEditing: isCreatorPromptEditing)
                    .zIndex(5)
                dualAspectLayoutOrderMenu(safeTop: safeTop, cameraLayout: cameraLayout)

                if camera.settings.mode == .creator {
                    CreatorTeleprompterOverlay(
                        script: $creatorScript,
                        fontSize: creatorFontSize,
                        secondsPerCharacter: creatorSecondsPerCharacter,
                        opacity: creatorOpacity,
                        textColor: Color(storedHex: creatorTextColor),
                        backgroundColor: Color(storedHex: creatorBackgroundColor, fallback: .blue),
                        recordingBackgroundColor: creatorBackgroundColor.isEmpty
                            ? .black
                            : Color(storedHex: creatorBackgroundColor, fallback: .black),
                        isRecording: camera.isRecording,
                        isPreparingRecording: camera.countdown != nil,
                        presentation: creatorPromptPresentation,
                        dimming: creatorPromptDimmingValue,
                        isEditing: $creatorPromptEditing,
                        editorFocused: $creatorEditorFocused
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
                    // above full-canvas preview/menu positioning layers.
                    .zIndex(6)
                }

                audioWaveformOverlay(
                    safeTop: safeTop,
                    safeLeading: safeLeading,
                    isCreatorPromptEditing: isCreatorPromptEditing
                )

                if !isCreatorPromptEditing {
                    cameraControlsSurface(
                        isPortrait: portraitLayout,
                        canvasSize: controlsCanvasSize
                    )
                    .zIndex(
                        controlsExpanded
                            ? 10
                            : isRideHUDEditing || previewCustomization.editing
                            ? 6
                            : (camera.settings.rideHUDEnabled ? 2 : 0)
                    )
                    // Keep toolbar rendering above the HUD, but let outside
                    // touches reach the save-and-finish surface during editing.
                    .allowsHitTesting(!isRideHUDEditing)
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
                            ) : nil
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
                                    atTop: camera.dualPreviewConfiguration.mode != .pictureInPicture
                                        && dualMenuFrames.values.contains { $0.maxY <= frame.minY + 1 })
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

                if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestModeTransitionDelay") {
                    Text(verbatim: "preview presentation")
                        .font(.system(size: 1))
                        .foregroundStyle(.clear)
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("shotguide.camera.presentation.readback")
                        .accessibilityValue("mode=\(camera.settings.mode.rawValue);surface=\(previewSurface.rawValue);hardware=\(camera.activeCaptureGraph.rawValue);transitioning=\(camera.isModeTransitioning)")
                }

                if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestSoak") {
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
                    if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestPerformanceManualStart") {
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

                if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestSessionChurn") {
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

                if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestMultiPhotoReliability") {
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

                if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestCaptureReliability") {
                    Text("capture reliability readback")
                        .accessibilityIdentifier("shotguide.capture.reliabilityReadback")
                        .accessibilityValue(camera.captureReliabilityAccessibilityValue)
                        .font(.system(size: 1))
                        .foregroundStyle(.clear)
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                }

                if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestCameraCapabilityProbe") {
                    Text("camera capability readback")
                        .accessibilityIdentifier("shotguide.camera.capabilityReadback")
                        .accessibilityValue(camera.cameraCapabilityReadbackValue)
                        .font(.system(size: 1))
                        .foregroundStyle(.clear)
                        .frame(width: 1, height: 1)
                        .allowsHitTesting(false)
                }

                if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestResourceCapability") {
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

                if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestSensorBootstrap") {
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

                if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestOrientation") {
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
                cameraAccessOverlay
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
            let viewport = singlePreviewViewport(in: proxy.size)
            let routeDecision = singleCameraPreviewRouteDecision
            let previewBounds = CGRect(origin: .zero, size: viewport.size)
            let fillsCreatorPane = camera.settings.mode == .creator && camera.settings.isSingleSensorCreator
            // The regular crop guide projects onto a source-fit canvas. Creator
            // now fills its pane, so that guide would misstate the saved frame.
            let captureBox = fillsCreatorPane ? nil
                : videoCaptureBox(in: previewBounds) ?? photoCaptureBox(in: previewBounds)
            let preservesSourceBounds = showsVideoCaptureCropBox
                || ((camera.settings.mode == .photo || camera.settings.mode == .portrait)
                    && photoCaptureSourceRaster != nil)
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
                        fillsBounds: fillsCreatorPane || fitsLandscapeVideoCapture || !preservesSourceBounds,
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
                        fillsBounds: fillsCreatorPane || fitsLandscapeVideoCapture || !preservesSourceBounds,
                        mirrored: camera.settings.position == .front && camera.settings.mirrorFrontCamera,
                        rotationAngle: singleSensorPreviewRotation,
                        usesHorizonLevelRotation: camera.settings.singleCameraMode != .video && camera.settings.mode != .cinematic && camera.sensorRotation(for: singleSensorRole) == .automatic && camera.orientationLock
                            .usesHorizonLevelPreviewRotation(for: camera.settings.mode),
                        coordinateConverter: camera.previewCoordinateConverter
                    )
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
                    monitor: camera.levelMonitor,
                    active: camera.settings.mode.isPhotoMode
                        && camera.settings.horizonLockMode.isEnabled
                        && camera.settings.photoCodec != .raw
                        && !camera.settings.livePhotoEnabled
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
                            .strokeBorder(.yellow, lineWidth: 1)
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
                                ? "Leveled output · \(Int(size.width)) × \(Int(size.height))"
                                : "Native output · \(Int(size.width)) × \(Int(size.height)) · crop loss unknown"
                            Rectangle()
                                .strokeBorder(.yellow, lineWidth: 1)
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
                    } else if camera.settings.mode == .photo,
                              camera.settings.horizonLockMode.isEnabled,
                              camera.settings.photoCodec != .raw,
                              !camera.settings.livePhotoEnabled,
                              let size = uprightPhotoCaptureOutputSize {
                        // PHRES2801: show the resolution the leveling crop leaves.
                        Text("Leveled output · \(Int(size.width)) × \(Int(size.height))")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(.black.opacity(0.72), in: Capsule())
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                            .padding(.top, 12)
                            .allowsHitTesting(false)
                            .accessibilityIdentifier("shotguide.camera.crop.leveledPhoto")
                    } else if camera.settings.mode == .photo,
                              camera.settings.photoCodec == .raw || camera.settings.livePhotoEnabled {
                        Rectangle()
                            .strokeBorder(.yellow, lineWidth: 1)
                            .allowsHitTesting(false)
                        Text(camera.settings.photoCodec == .raw
                            ? "Original RAW · \(Int(camera.capability.activePhotoResolution?.width ?? 0)) × \(Int(camera.capability.activePhotoResolution?.height ?? 0)) · crop unknown"
                            : "Live Photo · native output boundary · crop unknown")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(.black.opacity(0.72), in: Capsule())
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                            .padding(.top, 12)
                            .allowsHitTesting(false)
                            .accessibilityIdentifier("shotguide.camera.crop.original")
                    } else if nativeCaptureCropBoundaryPending {
                        nativeCropPendingLabel
                    }
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
                        .accessibilityElement(children: .ignore)
                        .accessibilityIdentifier("shotguide.camera.single.viewport")
                        .accessibilityValue(ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestOrientation")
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
                    Task {
                        try? await Task.sleep(for: .seconds(1))
                        await MainActor.run { focusPoint = nil }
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

    private func singlePreviewViewport(in size: CGSize) -> CGRect {
        if camera.settings.mode == .creator && camera.settings.isSingleSensorCreator {
            // CRTOVR1005: single Creator's canvas spans the whole screen,
            // including the area behind the prompt. Use that full viewport;
            // CameraPreview's existing fill mapping crops the live image to it.
            return CGRect(origin: .zero, size: size)
        }
        return AVMakeRect(
            aspectRatio: CGSize(width: activeSinglePreviewAspectRatio ?? 0.75, height: 1),
            insideRect: CGRect(origin: .zero, size: size)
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

    private func multiVideoOutputPixelSize(for pane: MultiCamPreviewPane) -> CGSize? {
        guard camera.appliedDualVideoConfiguration != nil else { return nil }
        let source = camera.dualPaneOutputSize(for: pane)
        guard source.width > 0, source.height > 0 else { return nil }
        let output: CGSize
        if camera.settings.horizonLockMode.isEnabled {
            let dimensions = HorizonLockGeometry.outputDimensions(
                width: Int(source.width),
                height: Int(source.height),
                maximumCorrectionDegrees: camera.settings.horizonLockMode.fixedCropMaximumDegrees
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
        guard let deviceID else { return [] }
        let automaticVideo = settings.mode == .video && settings.lensID == nil
        let rates: [Double] = switch settings.mode {
        case .slowMotion: [120, 240]
        case .spatialVideo, .timeLapse: [30]
        case .cinematic: [24, 25, 30, 60]
        default: [24, 25, 30, 48, 50, 60, 120, 240]
        }
        return Array(Set(camera.capability.formats.filter {
            $0.position == settings.position && (automaticVideo || $0.deviceID == deviceID)
                && $0.supportsStandardVideoColor(hdrEnabled: settings.hdrEnabled)
                && (settings.mode != .cinematic || $0.supportsCinematicVideo)
                && (settings.mode != .spatialVideo || $0.supportsSpatialVideo)
        }.flatMap { format in
            rates.filter { format.minimumFrameRate <= $0 && $0 <= format.maximumFrameRate }.map {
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
            notices.append("Horizon Lock active · Hardware shake stabilization off")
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
        let dual = camera.settings.usesMultiCamSession
        let showsRotationMenu: Bool
        switch camera.settings.mode {
        case .video, .slowMotion, .timeLapse, .cinematic:
            showsRotationMenu = false
        default:
            showsRotationMenu = true
        }
        let sensors = previewSensorLenses(for: role, pane: pane)
        let selectedSensorID = multiPane.map { $0 == .front ? camera.settings.dualFrontLensID : camera.settings.dualBackLensID } ?? selectedPreviewSensorID(for: role, pane: pane, sensors: sensors)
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
        let resolutions: [SensorPreviewMenuOption] = photo
            ? photoResolutions
                .filter { !multiPhoto || $0.atLeastHD1080 }
                .map { .init(id: $0.rawValue, title: $0.displayLabel(portrait: portrait),
                group: max($0.width, $0.height) <= 1280 && min($0.width, $0.height) <= 720 ? .low : .standard) }
            : CaptureVideoResolution.sortedUnique(menuVideoResolutions)
                .filter { camera.settings.mode == .video || $0.atLeastHD1080 }
                .map { resolution in
                let maximumFPS = options.filter { max($0.resolution.width, $0.resolution.height) == max(resolution.width, resolution.height) && min($0.resolution.width, $0.resolution.height) == min(resolution.width, resolution.height) }.map(\.frameRate).max() ?? 0
                return .init(
                    id: resolution.rawValue,
                    title: "\(resolution.displayLabel(portrait: portrait)) · Up to \(Int(maximumFPS)) FPS",
                    group: max(resolution.width, resolution.height) <= 1280 && min(resolution.width, resolution.height) <= 720 ? .low : .standard
                )
            }
        return SensorPreviewMenuView(
            sensorID: menuID,
            sensorOptions: sensors.map { .init(id: $0.id, title: sensorTitle($0)) },
            selectedSensorID: selectedSensorID,
            resolutionOptions: resolutions,
            selectedResolutionID: photo ? photoResolution.rawValue : (menuVideoResolutions.first { max($0.width, $0.height) == max(videoResolution.width, videoResolution.height) && min($0.width, $0.height) == min(videoResolution.width, videoResolution.height) } ?? videoResolution).rawValue,
            frameRateOptions: Array(Set(options.filter { camera.settings.mode == .video || videoResolution.isAutomatic || $0.resolution == videoResolution }.map(\.frameRate))).sorted().map {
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
                } else if dual {
                    camera.setDualSensor(lens.id, pane: multiPane ?? .back)
                } else {
                    var updated = camera.settings
                    updated.position = lens.position
                    updated.lensID = lens.id
                    updated.zoomFactor = 1
                    camera.applySettings(updated)
                }
            },
            onResolutionSelected: { id in
                if photo {
                    guard let resolution = CapturePhotoResolution(rawValue: id) else { return }
                    if multiPhoto { camera.setMultiPhotoResolution(resolution, for: role) }
                    else {
                        var updated = camera.settings
                        updated.photoResolution = resolution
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
                           rate == 240 || !options.contains(where: { $0.frameRate == rate && $0.resolution == updated.videoResolution }),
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
            interval: (camera.settings.mode == .video || camera.settings.mode == .timeLapse) ? camera.settings.timeLapseIntervalSeconds : nil,
            onIntervalSelected: { interval in
                var updated = camera.settings
                updated.timeLapseIntervalSeconds = interval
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
            return camera.capability.lenses.filter { !$0.isVirtualDevice }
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
        return camera.availableLenses.filter { !$0.isVirtualDevice }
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
        return VideoCombinationFormatPolicy.selectedPhysicalSensorID(settings: camera.settings, capability: camera.capability)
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
                            textColor: $creatorTextColor,
                            backgroundColor: $creatorBackgroundColor,
                            openFileRequest: $creatorPromptOpenFileRequest,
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
                            if camera.supportsRegionalLUT {
                                Picker(
                                    "LUT Target",
                                    selection: Binding(
                                        get: { camera.lutEditingTarget },
                                        set: { camera.setLUTEditingTarget($0) }
                                    )
                                ) {
                                    ForEach(LUTEditingTarget.allCases) { target in
                                        Text(target.title).tag(target)
                                    }
                                }
                                .pickerStyle(.segmented)
                                .padding(.horizontal, 20)
                                .padding(.top, 16)
                                .padding(.bottom, 8)
                                .disabled(camera.isRecording)
                                .accessibilityIdentifier("shotguide.lut.target")
                            }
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
                                onDone: closeSettingsPanels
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
        AdjustableAudioWaveformOverlay(
            snapshots: camera.displayedAudioWaveforms,
            readiness: camera.audioWaveformInputReadiness,
            isGlobalEditing: isWaveformEditing,
            minimumTop: mode == .dualAspect ? safeTop + 220 : 0,
            safeTop: safeTop,
            safeLeading: safeLeading,
            orientation: orientation
        )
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
        if !ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestPerformanceManualStart") {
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
            isCaptureDisabled: camera.accessState != .ready
                || camera.activeCaptureGraph == .none
                || camera.isBusy
                || camera.isModeTransitioning
                || (camera.settings.mode == .dualAspect
                && !camera.dualAspectLensCaptureEnabled)
                || (camera.settings.mode == .multiPhoto
                    && !camera.multiPhotoCaptureEnabled),
            isCaptureReady: camera.accessState == .ready,
            resourceHealth: camera.resourceHealth,
            configuredOverlayGridSlots: overlayGridLibrary.configuredSlots,
            configuredOverlayPhotoSlots: overlayGridPhotoLibrary.configuredSlots,
            multiPhotoCompositionFOV: camera.multiPhotoCompositionFOV,
            enhancedMicrophoneStatus: camera.settings.enhancedMicrophoneEnabled
                ? camera.enhancedMicrophoneStatus : "Off",
            modeSwitchOnly: isRideHUDEditing || previewCustomization.editing,
            onCapture: camera.capture,
            onFlipCamera: camera.flipCamera,
            onRecentCapture: openPhotoLibrary,
            onPauseRecording: camera.toggleRecordingPause,
            onPhotoDuringRecording: camera.capturePhotoDuringRecording,
            onBurst: { camera.captureBurst() },
            onQuickTake: camera.startQuickTake,
            onDiagnostics: camera.exportDiagnostics,
            onLUT: { showingLUTPicker = true },
            lutIsActive: camera.selectedLUTIdentifier != "identity",
            processingOptions: Bindable(camera).processingOptions,
            onDualRecordingSettings: { showingDualRecordingSettings = true },
            onCreatorSettings: { showingCreatorSettings = true },
            onGuides: {},
            onEdit: { isWaveformEditing.toggle() },
            onResourceStatus: { showingResourceStatus = true },
            onOverlayGridSlot: selectOverlayGridSlot,
            onOverlayGridPhotoSelected: importOverlayGridPhoto,
            onOverlayGridPhotoRemoved: removeOverlayGridPhoto,
            onMultiPhotoCompositionFOVChanged: camera.setMultiPhotoCompositionFOV,
            orientationLock: camera.orientationLock,
            onOrientationLockChanged: camera.setOrientationLock,
            videoCaptureCropSize: videoCaptureCropSize,
            photoCaptureCropSize: uprightPhotoCaptureOutputSize,
            multiVideoCapturePixelSizes: [
                .front: multiVideoOutputPixelSize(for: .front) ?? .zero,
                .back: multiVideoOutputPixelSize(for: .back) ?? .zero
            ]
        )
        .frame(width: canvasSize.width, height: canvasSize.height, alignment: .topLeading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
        guard let index = arguments.firstIndex(of: "-ShotGuideUITestVisualAuditStep"),
              arguments.indices.contains(index + 1) else { return "manual" }
        return arguments[index + 1]
    }

    private static func overlayPhotoFixtureSlot(arguments: [String]) -> CameraOverlayGridSlot? {
        guard let index = arguments.firstIndex(of: "-ShotGuideUITestOverlayGridPhotoFixture"),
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
            get: { camera.selectedMode == .dualAspect ? .dualCapture : camera.selectedMode },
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
        if camera.settings.horizonLockMode.isEnabled,
           let roll = camera.levelMonitor.gravityRollRadians, roll.isFinite,
           abs(roll) > 0.5 * .pi / 180 {
            raster = HorizonLeveling.outputDimensions(
                width: Int(raster.width), height: Int(raster.height), rollRadians: roll
            )
        }
        guard camera.settings.mode == .photo,
              camera.settings.aspectRatio != .fourByThree else { return raster }
        let ratio: CGFloat = switch camera.settings.aspectRatio {
        case .fourByThree: 4.0 / 3.0
        case .sixteenByNine: 16.0 / 9.0
        case .oneByOne: 1
        case .nineBySixteen: 9.0 / 16.0
        }
        let orientedRatio = raster.width >= raster.height ? ratio : 1 / ratio
        return VideoFramingGeometry.photoAspectCropRect(source: raster, ratio: orientedRatio).size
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
        if camera.settings.aspectRatio == .fourByThree {
            // Horizon's exact crop outline is drawn in source-raster space by
            // photoHorizonCropOverlay; do not cover it with a full-frame box.
            guard !camera.settings.horizonLockMode.isEnabled else { return nil }
            return preview
        }
        guard showsPhotoCaptureCropBox else { return nil }
        var leveledRaster = raster
        if camera.settings.horizonLockMode.isEnabled,
           let roll = camera.levelMonitor.gravityRollRadians, roll.isFinite,
           abs(roll) > 0.5 * .pi / 180 {
            leveledRaster = HorizonLeveling.outputDimensions(
                width: Int(raster.width), height: Int(raster.height), rollRadians: roll
            )
        }
        let ratio: CGFloat = switch camera.settings.aspectRatio {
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
            && ((camera.settings.mode == .photo && camera.settings.aspectRatio != .fourByThree)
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
    private func photoHorizonCropOverlay(in preview: CGRect) -> some View {
        if camera.settings.mode == .photo || camera.settings.mode == .portrait,
           camera.settings.photoCodec != .raw,
           !camera.settings.livePhotoEnabled,
           camera.settings.horizonLockMode.isEnabled,
           let source = photoCaptureSourceRaster {
            PhotoHorizonCropOverlay(
                monitor: camera.levelMonitor,
                source: source,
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
        let sourceIsPortrait = camera.settings.usesUprightHorizonVideoRaster || videoCaptureIsPortrait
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
        if (camera.settings.mode == .photo || camera.settings.mode == .portrait),
           let source = photoCaptureSourceRaster {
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

    private func selectOverlayGridSlot(_ slot: CameraOverlayGridSlot) {
        guard overlayGridLibrary.document(for: slot) != nil else {
            controlsExpanded = false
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
        updatedSettings.overlayGridSlot = slot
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
                updated.overlayGridSlot = slot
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
        guard let selectedSlot = slot ?? camera.settings.overlayGridSlot else {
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
                .popover(isPresented: $showingMultiPhotoCustomMenu, arrowEdge: .top) {
                    CameraBoundedScrollContent(maxHeight: CameraSettingsUIStyle.boundedPopoverMaximumHeight) {
                        customPreviewLayoutMenu { showingMultiPhotoCustomMenu = false }
                    }
                    .cameraTopPopoverSurface()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.top, max(0, cameraLayout.contextBarTop - safeTop))
            .padding(.horizontal, 18)
        }
    }

    @ViewBuilder
    private func dualAspectLayoutOrderMenu(
        safeTop: CGFloat,
        cameraLayout: CameraUILayoutSnapshot
    ) -> some View {
        EmptyView()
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

    private var creatorPromptLayout: CreatorPromptLayout {
        CreatorPromptLayout(rawValue: creatorPromptLayoutRawValue) ?? .top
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

    private func setCreatorPromptLayout(_ layout: CreatorPromptLayout) {
        guard camera.settings.mode == .creator, !camera.isRecording else { return }
        creatorPromptLayoutRawValue = layout.rawValue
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

    var rideHUDExportLayout: RideHUDExportLayout {
        rideHUDLayout.exportLayout(style: camera.settings.rideHUDStyle, opacity: rideHUDOpacity)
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
                rideHUDNormalizedX = min(
                    max(origin.x + value.translation.width / size.width, 0.08),
                    0.92
                )
                rideHUDNormalizedY = min(
                    max(origin.y + value.translation.height / size.height, 0.16),
                    0.84
                )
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

    private func openPhotoLibrary() {
        camera.lastError = nil
        camera.stop()
        Task { @MainActor in
            await Task.yield()
            showingRecentCapture = true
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
            get: { camera.lastError != nil },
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
                Text(Self.durationFormatter.string(from: camera.recordingDuration) ?? "00:00")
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
                .allowsHitTesting(false)
                .accessibilityLabel(status)
                .accessibilityValue(status)
                .accessibilityIdentifier("shotguide.camera.diagnosticsStatus")
        }
    }

    @ViewBuilder
    private var cameraAccessOverlay: some View {
        switch camera.accessState {
        case .ready:
            EmptyView()
        case .checking:
            cameraStatusView(
                symbol: "camera",
                title: cameraUIString("camera.access.state.checking"),
                detail: cameraUIString("camera.access.detail.checking")
            )
        case .restricted, .denied:
            // MDMUIX1001: the preview carries the notice; controls remain exposed.
            EmptyView()
        case .unavailable:
            cameraStatusView(
                symbol: "camera.fill.badge.xmark",
                title: cameraUIString("camera.access.state.unavailable"),
                detail: cameraUIString("camera.access.detail.unavailable"),
                onReturnToPhoto: camera.returnToPhotoMode,
                onRetry: camera.retryCameraStart
            )
        }
    }

    private func cameraStatusView(
        symbol: String,
        title: String,
        detail: String,
        onReturnToPhoto: (() -> Void)? = nil,
        onRetry: (() -> Void)? = nil,
        onOpenSettings: (() -> Void)? = nil
    ) -> some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 42, weight: .semibold))
            Text(title)
                .font(.headline)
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

private struct SensorRAWReviewView: View {
    let review: SensorRAWReview
    let onDone: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            Image(uiImage: review.image)
                .resizable()
                .scaledToFit()
                .accessibilityLabel("Apple ProRAW DNG Review")
                .accessibilityIdentifier("shotguide.sensorRAW.review.image")
        }
        .safeAreaInset(edge: .top) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Apple ProRAW · DNG")
                        .font(.headline)
                    Text("\(review.nativeWidth) × \(review.nativeHeight) · Original RAW Review")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button(action: onDone) {
                    Image(systemName: "xmark")
                        .font(.headline.weight(.semibold))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Close RAW Review")
                .accessibilityIdentifier("shotguide.sensorRAW.review.done")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .foregroundStyle(.white)
            .background(.black.opacity(0.82))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.sensorRAW.review")
    }
}

private struct CinematicSubjectOverlay: View {
    @ObservedObject var store: CinematicSubjectStore
    let coordinateConverter: CameraPreviewCoordinateConverter
    let onSelect: (CinematicSubject) -> Void

    var body: some View {
        GeometryReader { proxy in
            ForEach(store.subjects) { subject in
                let rect = coordinateConverter.layerRect(
                    fromMetadataRect: subject.bounds,
                    fallbackSize: proxy.size
                )
                Button {
                    onSelect(subject)
                } label: {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(
                            subject.isFixedFocus ? Color.cyan
                                : subject.focusMode == "strong" ? Color.yellow : Color.white,
                            lineWidth: subject.focusMode == "strong" || subject.isFixedFocus ? 2 : 1
                        )
                        .background(Color.clear)
                }
                .buttonStyle(.plain)
                .frame(width: max(36, rect.width), height: max(36, rect.height))
                .position(x: rect.midX, y: rect.midY)
                .accessibilityLabel(cameraUIString("camera.cinematic.subject"))
                .accessibilityValue(subject.isFixedFocus ? cameraUIString("camera.value.fixedFocus") : subject.focusMode)
                .accessibilityHint(cameraUIString("camera.cinematic.subjectHint"))
            }
        }
    }
}

private struct CameraLUTPickerView: View {
    let items: [CameraLUTItem]
    @Binding var selectedIdentifier: String
    @Binding var intensity: Double
    let sensorRAWSelected: Bool
    let sensorRAWAvailable: Bool
    let isRecording: Bool
    let onSelectSensorRAW: () -> Void
    let onImport: (URL) -> Void
    let onDone: () -> Void
    @State private var importing = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 10) {
                        Button(action: onSelectSensorRAW) {
                            HStack(spacing: 14) {
                                Image(systemName: "camera.aperture")
                                    .font(.system(size: 30, weight: .medium))
                                    .frame(width: 112, height: 72)
                                    .background(.black, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay {
                                        if sensorRAWSelected {
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .stroke(.yellow, lineWidth: 3)
                                        }
                                    }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Apple ProRAW")
                                        .font(.body.weight(.semibold))
                                    Text(
                                        sensorRAWAvailable
                                            ? "Apple image processing + editable RAW (DNG)"
                                            : "Available on supported iPhone Pro models"
                                    )
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                if sensorRAWSelected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.yellow)
                                }
                            }
                            .padding(10)
                            .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                        }
                        .buttonStyle(.plain)
                        .disabled(!sensorRAWAvailable || isRecording)
                        .accessibilityLabel("Apple ProRAW")
                        .accessibilityValue(sensorRAWSelected ? cameraUIString("camera.value.selected") : "")
                        .accessibilityIdentifier("shotguide.lut.sensorRAW")

                        ForEach(items) { item in
                            Button {
                                selectedIdentifier = item.id
                            } label: {
                                HStack(spacing: 14) {
                                    CameraLUTReferenceThumbnailView(
                                        item: item,
                                        intensity: intensity
                                    )
                                        .frame(width: 112, height: 72)
                                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                        .overlay {
                                            if !sensorRAWSelected && selectedIdentifier == item.id {
                                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                    .stroke(.yellow, lineWidth: 3)
                                            }
                                        }
                                    Text(displayName(for: item))
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    if !sensorRAWSelected && selectedIdentifier == item.id {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.yellow)
                                    }
                                }
                                .padding(10)
                                .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                            }
                            .buttonStyle(.plain)
                            .disabled(isRecording)
                            .accessibilityLabel("\(displayName(for: item)) \(cameraUIString("camera.lut.label"))")
                            .accessibilityValue(
                                !sensorRAWSelected && selectedIdentifier == item.id
                                    ? cameraUIString("camera.value.selected") : ""
                            )
                            .accessibilityIdentifier("shotguide.lut.option.\(item.id)")
                        }
                    }
                    .padding(.horizontal, 18)
                }

                VStack(spacing: 8) {
                    HStack {
                        Text(cameraUIString("camera.lut.intensity"))
                        Spacer()
                        Text("\(Int(intensity * 100))%")
                            .monospacedDigit()
                    }
                    Slider(value: $intensity, in: 0...1, step: 0.05)
                        .tint(.yellow)
                        .disabled(sensorRAWSelected || isRecording)
                }
                .padding(.horizontal, 20)
                .opacity(sensorRAWSelected ? 0.45 : 1)

                Text(cameraUIString("camera.lut.disclaimer"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 20)

                Spacer()
            }
            .padding(.top, 20)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(cameraUIString("camera.action.import")) { importing = true }
                        .disabled(isRecording)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(cameraUIString("camera.action.done")) { onDone() }
                        .accessibilityIdentifier("shotguide.lut.done")
                }
            }
        }
        .fileImporter(
            isPresented: $importing,
            allowedContentTypes: [UTType(filenameExtension: "cube") ?? .data],
            allowsMultipleSelection: false
        ) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            onImport(url)
        }
    }

    private func displayName(for item: CameraLUTItem) -> String {
        item.isIdentity ? cameraUIString("camera.lut.appleDefault") : item.name
    }
}

private struct CameraLUTReferenceThumbnailView: View {
    let item: CameraLUTItem
    let intensity: Double
    @State private var renderedImage: UIImage?

    private var renderKey: String {
        "\(item.id)-\(Int((intensity * 20).rounded()))"
    }

    var body: some View {
        ZStack {
            Color.black
            if let renderedImage {
                Image(uiImage: renderedImage)
                    .resizable()
                    .scaledToFill()
            } else {
                Image("LUTReference")
                    .resizable()
                    .scaledToFill()
            }
        }
        .clipped()
        .accessibilityHidden(true)
        .task(id: renderKey) {
            guard let referenceData = UIImage(named: "LUTReference")?.pngData(),
                  let renderedData = await CameraLUTReferenceThumbnailRenderer.shared.render(
                    item: item,
                    intensity: intensity,
                    referenceData: referenceData
                  ),
                  !Task.isCancelled else { return }
            renderedImage = UIImage(data: renderedData)
        }
    }
}

private actor CameraLUTReferenceThumbnailRenderer {
    static let shared = CameraLUTReferenceThumbnailRenderer()

    private struct CacheKey: Hashable {
        let identifier: String
        let intensityStep: Int
    }

    private let context = CIContext(options: [.cacheIntermediates: false])
    private let colorSpace = CGColorSpace(name: CGColorSpace.displayP3)
        ?? CGColorSpaceCreateDeviceRGB()
    private var sourceImage: CIImage?
    private var cache: [CacheKey: Data] = [:]

    func render(
        item: CameraLUTItem,
        intensity: Double,
        referenceData: Data
    ) -> Data? {
        let intensityStep = item.isIdentity ? 0 : Int((min(max(intensity, 0), 1) * 20).rounded())
        let key = CacheKey(identifier: item.id, intensityStep: intensityStep)
        if let cached = cache[key] { return cached }

        let source: CIImage
        if let sourceImage {
            source = sourceImage
        } else if let decoded = CIImage(
            data: referenceData,
            options: [.applyOrientationProperty: true]
        ) {
            sourceImage = decoded
            source = decoded
        } else {
            return nil
        }

        let filtered = item.isIdentity ? source : CameraLUTRenderer.filteredImage(
            source,
            item: item,
            intensity: Double(intensityStep) / 20,
            colorSpace: colorSpace
        ) ?? source
        let scale = min(1, 336 / max(filtered.extent.width, 1))
        let thumbnail = filtered.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let data = context.jpegRepresentation(
            of: thumbnail,
            colorSpace: colorSpace,
            options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.9]
        ) else { return nil }

        if cache.count >= 48, let oldest = cache.keys.first {
            cache.removeValue(forKey: oldest)
        }
        cache[key] = data
        return data
    }
}

struct DualPreviewLayoutBar: View {
    let isCreator: Bool
    let isRecording: Bool
    let selected: MultiCameraLayout
    let includesAspectLayouts: Bool
    let lutStatus: String?
    let mask: MultiCamPreviewMask
    let onSelect: (MultiCameraLayout) -> Void
    let customLayoutMenu: ((@escaping () -> Void) -> AnyView)?
    let onToggleMask: () -> Void
    let rideHUDEnabled: Bool
    let rideHUDStyle: RideHUDStyle
    let rideHUDDerivedOutput: RideHUDDerivedOutputPolicy
    let isRideHUDEditing: Bool
    let isCustomLayoutEditing: Bool
    let onToggleRideHUD: () -> Void
    let onSelectRideHUDStyle: (RideHUDStyle) -> Void
    let onToggleRideHUDDerivedOutput: () -> Void
    let onSetRideHUDOpacity: (Double) -> Void
    let onPromptEdit: () -> Void
    let onPromptOpenTextFile: () -> Void
    let onPromptSettings: () -> Void
    let creatorPromptLayout: CreatorPromptLayout
    let onSelectCreatorPromptLayout: (CreatorPromptLayout) -> Void
    let creatorPromptPresentation: CreatorPromptPresentation
    let onSelectCreatorPromptPresentation: (CreatorPromptPresentation) -> Void
    @State private var isRideHUDMenuPresented = false
    @State private var isPromptMenuPresented = false

    var body: some View {
        HStack(spacing: 4) {
            CameraTopLayoutMenu(
                title: "Layout",
                selected: selected,
                options: MultiCameraLayout.allCases.filter {
                    ($0 != .singleSensor || isCreator) && (includesAspectLayouts || $0.engineMode != .dualAspect)
                },
                optionTitle: { $0.title },
                optionSymbol: { $0.symbol },
                optionIdentifier: { $0.rawValue },
                onSelect: onSelect,
                accessibilityIdentifier: "shotguide.camera.dual.layout",
                presetSelectionEnabled: !isCustomLayoutEditing,
                customLayoutMenu: customLayoutMenu,
                additionalMenuContent: isCreator ? { close in
                    AnyView(
                        CreatorPromptLayoutMenuItems(
                            selected: creatorPromptLayout,
                            onSelect: { layout in
                                onSelectCreatorPromptLayout(layout)
                                close()
                            }
                        )
                    )
                } : nil
            )
            .disabled(isRideHUDEditing)
            .accessibilityHidden(isRideHUDEditing)
            if let lutStatus {
                Image(systemName: lutStatus == "LUT paused" ? "pause.circle.fill" : "camera.filters")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(lutStatus == "LUT paused" ? Color.orange : Color.yellow)
                    .accessibilityLabel(lutStatus)
                    .accessibilityIdentifier("shotguide.camera.dual.lutStatus")
            }
            Divider()
                .frame(height: 20)
                .overlay(.white.opacity(0.35))
            if selected == .pictureInPicture {
                Button(action: onToggleMask) {
                    Image(systemName: mask == .circle ? "circle.fill" : "rectangle.roundedtop.fill")
                        .frame(width: 44, height: 44)
                }
                .disabled(isRideHUDEditing || isCustomLayoutEditing)
                .accessibilityHidden(isRideHUDEditing || isCustomLayoutEditing)
                .accessibilityLabel(mask == .circle
                    ? cameraUIString("camera.dual.maskCircle")
                    : cameraUIString("camera.dual.maskRounded"))
                .accessibilityIdentifier("shotguide.camera.dual.mask")
            }
            if isCreator {
                Button {
                    onSelectCreatorPromptPresentation(creatorPromptPresentation.toggled)
                } label: {
                    Image(systemName: creatorPromptPresentation == .overlay
                        ? "square.3.layers.3d" : "rectangle.split.1x2")
                        .foregroundStyle(creatorPromptPresentation == .overlay ? Color.yellow : Color.white)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isRecording || isCustomLayoutEditing)
                .accessibilityLabel(cameraUIString("camera.creator.presentation"))
                .accessibilityValue(creatorPromptPresentation.localizedTitle)
                .accessibilityHint(creatorPromptPresentation.toggled.localizedTitle)
                .accessibilityIdentifier("shotguide.creator.prompt.presentation")
                Button {
                    isPromptMenuPresented.toggle()
                } label: {
                    Label("Prompt", systemImage: "text.bubble")
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .popover(
                    isPresented: $isPromptMenuPresented,
                    attachmentAnchor: .rect(.bounds),
                    arrowEdge: .top
                ) {
                    CameraBoundedScrollContent(maxHeight: 260) {
                        Button {
                            onPromptEdit()
                            isPromptMenuPresented = false
                        } label: {
                            Label("Edit Prompt", systemImage: "pencil")
                        }
                        .disabled(isRecording || isRideHUDEditing)
                        Button {
                            onPromptOpenTextFile()
                            isPromptMenuPresented = false
                        } label: {
                            Label("Open Text File", systemImage: "doc.text")
                        }
                        .disabled(isRecording)
                        Button {
                            onPromptSettings()
                            isPromptMenuPresented = false
                        } label: {
                            Label("Display Settings", systemImage: "slider.horizontal.3")
                        }
                        .disabled(isRecording)
                    }
                    .font(.caption.weight(.semibold))
                    .cameraTopPopoverSurface()
                }
                .accessibilityLabel("Prompt")
                .accessibilityValue(creatorPromptLayout.title)
                .accessibilityIdentifier("shotguide.creator.prompt.menu")
            } else {
                Button {
                    isRideHUDMenuPresented.toggle()
                } label: {
                    Image(systemName: rideHUDEnabled ? "map.fill" : "map")
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .popover(
                    isPresented: $isRideHUDMenuPresented,
                    attachmentAnchor: .rect(.bounds),
                    arrowEdge: .top
                ) {
                    rideHUDMenu
                }
                .accessibilityLabel("GPS HUD")
                .accessibilityValue(
                    rideHUDEnabled
                        ? "On, \(rideHUDStyle.title), \(rideHUDDerivedOutput == .synchronizedHUD ? "Save HUD Video" : "Save Originals Only")"
                        : "Off"
                )
                .accessibilityIdentifier("shotguide.ride.hud.menu")
                .disabled(isCustomLayoutEditing)
                .accessibilityHidden(isCustomLayoutEditing)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .foregroundStyle(.white)
        .dynamicTypeSize(.xSmall ... .large)
        .background(.black.opacity(0.52), in: Capsule())
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private func symbol(for mode: MultiCamPreviewLayoutMode) -> String {
        switch mode {
        case .pictureInPicture: "pip"
        case .speaker: "rectangle.split.2x1"
        case .equalSplit: "rectangle.split.1x2"
        }
    }

    private var rideHUDMenu: some View {
        CameraBoundedScrollContent(maxHeight: 420) {
            Button(action: toggleRideHUDAndDismiss) {
                Label(
                    rideHUDEnabled ? "Turn GPS HUD Off" : "Turn GPS HUD On",
                    systemImage: rideHUDEnabled ? "map.fill" : "map"
                )
            }
            .disabled(isRecording || isRideHUDEditing)
            if rideHUDEnabled {
                Section("HUD Style") {
                    ForEach(RideHUDStyle.allCases, id: \.self) { style in
                        Button {
                            onSelectRideHUDStyle(style)
                            isRideHUDMenuPresented = false
                        } label: {
                            Label(
                                style.title,
                                systemImage: style == rideHUDStyle
                                    ? "checkmark.circle.fill"
                                    : symbol(for: style)
                            )
                        }
                        .disabled(isRecording || isRideHUDEditing)
                        .accessibilityValue(style == rideHUDStyle ? "Selected" : "Not Selected")
                    }
                }
                Button(action: toggleRideHUDDerivedOutputAndDismiss) {
                    Label(
                        rideHUDDerivedOutput == .synchronizedHUD
                            ? "Two Originals + HUD Video"
                            : "Save Two Originals",
                        systemImage: rideHUDDerivedOutput == .synchronizedHUD
                            ? "checkmark.circle.fill"
                            : "circle"
                    )
                }
                .disabled(isRecording || isRideHUDEditing)
                Section("Opacity") {
                    ForEach([0.45, 0.65, 0.8, 1.0], id: \.self) { opacity in
                        Button {
                            onSetRideHUDOpacity(opacity)
                            isRideHUDMenuPresented = false
                        } label: {
                            Label(
                                "\(Int(opacity * 100))%",
                                systemImage: abs(opacity - 1) < 0.01 ? "circle.fill" : "circle"
                            )
                        }
                        .disabled(isRecording || isRideHUDEditing)
                    }
                }
            }
        }
        .font(.caption.weight(.semibold))
        .cameraTopPopoverSurface()
    }

    private func symbol(for style: RideHUDStyle) -> String {
        switch style {
        case .speedometer: "gauge.with.dots.needle.67percent"
        case .dashboard: "rectangle.grid.1x2"
        }
    }

    private func label(for mode: MultiCamPreviewLayoutMode) -> String {
        switch mode {
        case .pictureInPicture: cameraUIString("camera.dual.layout.pictureInPicture")
        case .speaker: cameraUIString("camera.dual.layout.speaker")
        case .equalSplit: cameraUIString("camera.dual.layout.equalSplit")
        }
    }

    private func toggleRideHUDAndDismiss() {
        onToggleRideHUD()
        isRideHUDMenuPresented = false
    }

    private func toggleRideHUDDerivedOutputAndDismiss() {
        onToggleRideHUDDerivedOutput()
        isRideHUDMenuPresented = false
    }
}

private struct CreatorPromptLayoutMenuItems: View {
    let selected: CreatorPromptLayout
    let onSelect: (CreatorPromptLayout) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider()
            Text("Prompt Layout")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.68))
            ForEach(CreatorPromptLayout.allCases) { layout in
                Button {
                    onSelect(layout)
                } label: {
                    Label(
                        layout.title,
                        systemImage: layout == selected ? "checkmark" : "circle"
                    )
                }
                .accessibilityAddTraits(layout == selected ? .isSelected : [])
                .accessibilityIdentifier("shotguide.camera.dual.layout.prompt.\(layout.rawValue)")
                .accessibilityValue(layout == selected ? "Selected" : "Not Selected")
            }
        }
    }
}

private struct CreatorScriptTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var isFirstResponder: Bool
    @Binding var isEditing: Bool
    let font: UIFont
    let accessibilityLabel: String

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.textColor = .white
        view.tintColor = .white
        view.font = font
        view.textContainerInset = UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        view.accessibilityLabel = accessibilityLabel
        view.accessibilityIdentifier = "shotguide.creator.editor"
        view.inputAccessoryView = context.coordinator.makeInputAccessoryView(for: view)
        context.coordinator.textView = view
        return view
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        context.coordinator.parent = self
        if uiView.text != text {
            uiView.text = text
        }
        if uiView.font != font {
            uiView.font = font
        }
        if isFirstResponder && !uiView.isFirstResponder {
            DispatchQueue.main.async { [weak uiView] in
                guard let uiView, self.isFirstResponder else { return }
                uiView.becomeFirstResponder()
            }
        } else if !isFirstResponder && uiView.isFirstResponder {
            uiView.resignFirstResponder()
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: CreatorScriptTextView
        weak var textView: UITextView?

        init(_ parent: CreatorScriptTextView) {
            self.parent = parent
        }

        func makeInputAccessoryView(for textView: UITextView) -> UIView {
            let accessory = UIView(frame: CGRect(x: 0, y: 0, width: 0, height: 56))
            let dismiss = UIButton(type: .system)
            dismiss.setImage(UIImage(systemName: "keyboard.chevron.compact.down"), for: .normal)
            dismiss.tintColor = .white
            dismiss.backgroundColor = .secondaryLabel
            dismiss.layer.cornerRadius = 24
            dismiss.accessibilityLabel = "Hide Keyboard"
            dismiss.accessibilityIdentifier = "shotguide.creator.keyboardDismiss.accessory"
            dismiss.addTarget(self, action: #selector(dismissKeyboard), for: .touchUpInside)
            dismiss.translatesAutoresizingMaskIntoConstraints = false
            accessory.addSubview(dismiss)
            NSLayoutConstraint.activate([
                dismiss.widthAnchor.constraint(equalToConstant: 48),
                dismiss.heightAnchor.constraint(equalToConstant: 48),
                dismiss.trailingAnchor.constraint(equalTo: accessory.trailingAnchor, constant: -12),
                dismiss.centerYAnchor.constraint(equalTo: accessory.centerYAnchor)
            ])
            return accessory
        }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            parent.isEditing = true
            parent.isFirstResponder = true
        }

        @objc func dismissKeyboard() {
            parent.isEditing = false
            parent.isFirstResponder = false
            textView?.resignFirstResponder()
        }
    }
}

private extension CreatorPromptPresentation {
    var localizedTitle: String {
        cameraUIString(self == .overlay
            ? "camera.creator.presentation.overlay" : "camera.creator.presentation.independent")
    }
}

private struct CreatorTeleprompterOverlay: View {
    @Binding var script: String
    let fontSize: Double
    let secondsPerCharacter: Double
    let opacity: Double
    let textColor: Color
    let backgroundColor: Color
    let recordingBackgroundColor: Color
    let isRecording: Bool
    let isPreparingRecording: Bool
    let presentation: CreatorPromptPresentation
    let dimming: Double
    @Binding var isEditing: Bool
    @Binding var editorFocused: Bool
    var body: some View {
        creatorContent()
        .onChange(of: isRecording) { _, recording in
            if recording {
                editorFocused = false
                isEditing = false
            }
        }
        .onChange(of: isPreparingRecording) { _, preparing in
            if preparing { editorFocused = false; isEditing = false }
        }
        .onChange(of: editorFocused) { _, focused in
            isEditing = focused
        }
        .onChange(of: isEditing) { _, editing in
            if editing {
                DispatchQueue.main.async {
                    editorFocused = true
                }
            } else {
                editorFocused = false
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.creator.prompt.surface")
    }

    private func creatorContent() -> some View {
        ZStack(alignment: .topTrailing) {
            if isRecording {
                recordingBackgroundColor.opacity(presentation.tintOpacity(opacity, editorFocused: false))
                    .allowsHitTesting(false)
            } else {
                backgroundColor.opacity(presentation.tintOpacity(opacity, editorFocused: editorFocused))
                    .allowsHitTesting(false)
                Color.clear
                    .accessibilityElement()
                    .accessibilityIdentifier("shotguide.creator.editor.surface")
                    .accessibilityLabel("Prompter Editor")
                    .allowsHitTesting(false)
            }
            // CRTPOS1006: apply selected dimming only to the preview behind the
            // reader, leaving text/controls bright and independent panels undimmed.
            if presentation.permitsDimming {
                Color.black.opacity(presentation.dimmingOpacity(dimming))
                    .allowsHitTesting(false)
            }
            if isRecording || isPreparingRecording || (!isEditing && !editorFocused && !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                CreatorTeleprompterReader(
                    script: script.isEmpty ? cameraUIString("camera.creator.prompt") : script,
                    fontSize: fontSize, secondsPerCharacter: secondsPerCharacter, textColor: textColor,
                    isRecording: isRecording,
                    isPreparingRecording: isPreparingRecording,
                    onEdit: { isEditing = true; editorFocused = true }
                )
            } else {
                ZStack(alignment: .topLeading) {
                    if script.isEmpty {
                        Text(cameraUIString("camera.creator.prompt"))
                            .font(.system(size: fontSize, weight: .semibold, design: .rounded))
                            .foregroundStyle(textColor.opacity(0.68))
                            .padding(.horizontal, 20)
                            .padding(.vertical, 24)
                            .allowsHitTesting(false)
                    }
                    CreatorScriptTextView(
                        text: $script,
                        isFirstResponder: $editorFocused,
                        isEditing: $isEditing,
                        font: .systemFont(ofSize: fontSize, weight: .semibold),
                        accessibilityLabel: cameraUIString("camera.creator.script")
                    )
                    .simultaneousGesture(TapGesture(count: 2).onEnded {
                        isEditing = true
                        editorFocused = true
                    })
                }
            }
            // KBDBTN1002: keyboard dismissal lives only in the UITextView accessory bar.
        }
        .clipShape(Rectangle())
    }
}

private struct CreatorSinglePreviewAccessibility: ViewModifier {
    let isEnabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            // Expose the clipped container rather than the native layer's canvas.
            content.contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(cameraUIString("camera.preview.accessibility"))
                .accessibilityIdentifier("shotguide.camera.single.preview")
        } else { content }
    }
}

private struct CreatorPromptLayoutModifier: ViewModifier {
    let isEditing: Bool
    let available: CameraOverlayKit.NormalizedRect
    let geometry: CreatorPromptLayoutGeometry
    let rotationDegrees: Double

    func body(content: Content) -> some View {
        GeometryReader { proxy in
            let canvasWidth = max(proxy.size.width, 1)
            let canvasHeight = max(proxy.size.height, 1)
            let prompt = isEditing ? available : geometry.prompt
            let promptFrame = CGRect(
                x: CGFloat(prompt.x) * canvasWidth,
                y: CGFloat(prompt.y) * canvasHeight,
                width: CGFloat(prompt.width) * canvasWidth,
                height: CGFloat(prompt.height) * canvasHeight
            )
            let rotatesQuarterTurn = abs(rotationDegrees).truncatingRemainder(dividingBy: 180) == 90
            let contentSize = rotatesQuarterTurn
                ? CGSize(width: promptFrame.height, height: promptFrame.width)
                : promptFrame.size
            ZStack {
                content
                    .frame(width: max(1, contentSize.width), height: max(1, contentSize.height))
                    .contentShape(Rectangle())
                    .rotationEffect(.degrees(rotationDegrees))
                    .position(x: promptFrame.midX, y: promptFrame.midY)
            }
            .frame(width: canvasWidth, height: canvasHeight)
            .contentShape(Path(promptFrame))
        }
    }
}

private extension Color {
    init(storedHex: String, fallback: Color = .white) {
        let value = storedHex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        guard (value.count == 6 || value.count == 8),
              let rgb = UInt64(value, radix: 16) else {
            self = fallback
            return
        }
        let red = Double((rgb >> (value.count == 8 ? 24 : 16)) & 0xFF) / 255
        let green = Double((rgb >> (value.count == 8 ? 16 : 8)) & 0xFF) / 255
        let blue = Double((rgb >> (value.count == 8 ? 8 : 0)) & 0xFF) / 255
        self.init(red: red, green: green, blue: blue)
    }

    var storedHex: String {
        var red = CGFloat.zero
        var green = CGFloat.zero
        var blue = CGFloat.zero
        guard UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: nil) else {
            return "#FFFFFF"
        }
        return String(
            format: "#%02X%02X%02X",
            Int((red * 255).rounded()),
            Int((green * 255).rounded()),
            Int((blue * 255).rounded())
        )
    }
}

private struct CreatorTeleprompterSettingsView: View {
    @Binding var script: String
    @Binding var fontSize: Double
    @Binding var secondsPerCharacter: Double
    @Binding var opacity: Double
    @Binding var presentation: CreatorPromptPresentation
    @Binding var dimming: Double
    @Binding var textColor: String
    @Binding var backgroundColor: String
    @Binding var openFileRequest: Int
    let isRecording: Bool
    let onDone: () -> Void
    @State private var importingPrompt = false
    @State private var lastHandledOpenFileRequest = 0
    @State private var promptImportError: String?
    @State private var pendingImportedScript: String?
    @State private var pendingImportedFilename = ""
    @State private var scriptStatistics: TeleprompterScriptStatistics?
    @State private var statisticsDocument: StatisticsDocument?

    private struct StatisticsDocument: Sendable {
        let script: String
        let document: TeleprompterDocument
    }

    private struct StatisticsKey: Equatable {
        let script: String
        let secondsPerCharacter: Double
    }

    private var cadenceValue: String {
        String(format: cameraUIString("camera.creator.characterTime.value"),
               String(format: "%.3f", TeleprompterCadence(secondsPerCharacter: secondsPerCharacter).secondsPerCharacter))
    }

    private func storedColorBinding(
        for storage: Binding<String>,
        fallback: Color = .white
    ) -> Binding<Color> {
        Binding(
            get: { Color(storedHex: storage.wrappedValue, fallback: fallback) },
            set: { storage.wrappedValue = $0.storedHex }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(cameraUIString("camera.creator.display")) {
                    Picker(cameraUIString("camera.creator.presentation"), selection: $presentation) {
                        ForEach(CreatorPromptPresentation.allCases) { value in
                            Text(value.localizedTitle).tag(value)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("shotguide.creator.prompt.presentation.picker")
                    Text(cameraUIString(presentation.permitsDimming
                        ? "camera.creator.dimming.overlayHelp" : "camera.creator.dimming.independentHelp"))
                        .font(.caption).foregroundStyle(.secondary)
                    VStack {
                        LabeledContent(cameraUIString("camera.creator.dimming"), value: "\(Int(CreatorPromptPresentation.overlay.dimmingOpacity(dimming) * 100))%")
                        Slider(value: $dimming, in: 0...1, step: 0.05)
                            .accessibilityLabel(cameraUIString("camera.creator.dimming"))
                            .accessibilityIdentifier("shotguide.creator.prompt.dimming")
                    }
                    .disabled(!presentation.permitsDimming)
                    .opacity(presentation.permitsDimming ? 1 : 0.45)
                    LabeledContent(cameraUIString("camera.creator.fontSize"), value: "\(Int(fontSize))")
                    Slider(value: $fontSize, in: 20...60, step: 1)
                    LabeledContent(cameraUIString("camera.creator.characterTime"), value: cadenceValue)
                    Slider(value: $secondsPerCharacter,
                           in: TeleprompterCadence.minimumSecondsPerCharacter...TeleprompterCadence.maximumSecondsPerCharacter,
                           step: 0.01)
                        .accessibilityLabel(cameraUIString("camera.creator.characterTime"))
                        .accessibilityValue(cadenceValue)
                        .accessibilityIdentifier("shotguide.creator.characterTime")
                    Text(cameraUIString("camera.creator.characterTime.help"))
                        .font(.caption).foregroundStyle(.secondary)
                    LabeledContent(cameraUIString("camera.creator.characterRate"),
                                   value: String(format: cameraUIString("camera.creator.characterRate.value"),
                                                 String(format: "%.1f", 1 / TeleprompterCadence(secondsPerCharacter: secondsPerCharacter).secondsPerCharacter)))
                        .accessibilityIdentifier("shotguide.creator.characterRate")
                    if let statistics = scriptStatistics {
                        LabeledContent(cameraUIString("camera.creator.characterCount"), value: String(statistics.characterCount))
                            .accessibilityIdentifier("shotguide.creator.characterCount")
                        LabeledContent(cameraUIString("camera.creator.readingDuration"),
                                       value: String(format: cameraUIString("camera.creator.readingDuration.value"),
                                                     String(format: "%.1f", statistics.duration)))
                            .accessibilityIdentifier("shotguide.creator.readingDuration")
                    }
                    LabeledContent(cameraUIString("camera.creator.backgroundOpacity"), value: "\(Int(opacity * 100))%")
                    Slider(value: $opacity, in: 0.35...1, step: 0.05)
                        .disabled(!presentation.permitsDimming)
                        .accessibilityLabel(cameraUIString("camera.creator.backgroundOpacity"))
                        .accessibilityIdentifier("shotguide.creator.backgroundOpacity")
                    ColorPicker("Text Color", selection: storedColorBinding(for: $textColor), supportsOpacity: false)
                        .accessibilityIdentifier("shotguide.creator.textColor")
                ColorPicker(
                    "Background Color",
                    selection: storedColorBinding(for: $backgroundColor, fallback: .blue),
                    supportsOpacity: false
                )
                        .accessibilityIdentifier("shotguide.creator.backgroundColor")
                }
            }
            .disabled(isRecording)
            .task(id: StatisticsKey(script: script, secondsPerCharacter: secondsPerCharacter)) {
                let value = script
                let cadence = secondsPerCharacter
                let cached = statisticsDocument?.script == value ? statisticsDocument : nil
                let result = await Task.detached(priority: .userInitiated) {
                    let document = cached ?? StatisticsDocument(script: value, document: TeleprompterDocument(script: value))
                    return (document, TeleprompterScriptStatistics(document: document.document, secondsPerCharacter: cadence))
                }.value
                guard !Task.isCancelled else { return }
                statisticsDocument = result.0
                scriptStatistics = result.1
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(cameraUIString("camera.action.import")) {
                        importingPrompt = true
                    }
                    .accessibilityIdentifier("shotguide.creator.prompt.import")
                    .disabled(isRecording)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(cameraUIString("camera.action.done")) { onDone() }
                }
            }
        }
        .fileImporter(
            isPresented: $importingPrompt,
            allowedContentTypes: [
                .text,
                .plainText,
                UTType(filenameExtension: "md") ?? .text
            ],
            allowsMultipleSelection: false
        ) { result in
            importPrompt(result)
        }
        .alert(
            cameraUIString("camera.creator.prompt"),
            isPresented: Binding(
                get: { promptImportError != nil },
                set: { if !$0 { promptImportError = nil } }
            )
        ) {
            Button(cameraUIString("camera.alert.ok"), role: .cancel) { promptImportError = nil }
        } message: {
            Text(promptImportError ?? "")
        }
        .confirmationDialog(
            "Replace Script",
            isPresented: Binding(
                get: { pendingImportedScript != nil },
                set: { if !$0 { pendingImportedScript = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Replace", role: .destructive) {
                if let pendingImportedScript {
                    script = pendingImportedScript
                }
                self.pendingImportedScript = nil
            }
            Button("Cancel", role: .cancel) {
                pendingImportedScript = nil
            }
        } message: {
            Text("Replace the current script with \(pendingImportedFilename)?")
        }
        .onAppear {
            openRequestedFileIfNeeded()
        }
        .onChange(of: openFileRequest) { _, _ in
            openRequestedFileIfNeeded()
        }
    }

    private func importPrompt(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else {
            if case .failure(let error) = result {
                promptImportError = error.localizedDescription
            }
            return
        }

        let didStartAccessing = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing { url.stopAccessingSecurityScopedResource() }
        }

        do {
            let values = try url.resourceValues(forKeys: [.fileSizeKey])
            if let fileSize = values.fileSize, fileSize > 1_048_576 {
                throw PromptImportError.tooLarge
            }
            let data = try Data(contentsOf: url, options: [.mappedIfSafe])
            guard data.count <= 1_048_576 else { throw PromptImportError.tooLarge }
            let text = Self.decodeText(data)
            guard let text else { throw PromptImportError.invalidEncoding }
            let importedScript = text
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
            guard !script.isEmpty, script != importedScript else {
                script = importedScript
                return
            }
            pendingImportedScript = importedScript
            pendingImportedFilename = url.lastPathComponent
        } catch let error as PromptImportError {
            promptImportError = error.localizedDescription
        } catch {
            promptImportError = error.localizedDescription
        }
    }

    private func openRequestedFileIfNeeded() {
        guard openFileRequest != lastHandledOpenFileRequest else { return }
        lastHandledOpenFileRequest = openFileRequest
        guard !isRecording else { return }
        importingPrompt = true
    }

    private static func decodeText(_ data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) {
            return String(data: data.dropFirst(2), encoding: .utf16LittleEndian)
        }
        if data.starts(with: [0xFE, 0xFF]) {
            return String(data: data.dropFirst(2), encoding: .utf16BigEndian)
        }
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8.hasPrefix("\u{FEFF}") ? String(utf8.dropFirst()) : utf8
        }
        return String(data: data, encoding: .utf16LittleEndian)
            ?? String(data: data, encoding: .utf16BigEndian)
    }

    private enum PromptImportError: LocalizedError {
        case tooLarge
        case invalidEncoding

        var errorDescription: String? {
            switch self {
            case .tooLarge: return "Choose a script file no larger than 1 MiB."
            case .invalidEncoding: return "Choose a UTF-8 or UTF-16 text file."
            }
        }
    }
}

private enum OverlayGridEditorTool: String, CaseIterable, Identifiable {
    case select
    case move
    case freehand
    case line
    case rectangle
    case ellipse

    var id: String { rawValue }

    var title: String {
        switch self {
        case .select: "Point"
        case .move: "Move"
        case .freehand: "Draw"
        case .line: "Line"
        case .rectangle: "Rectangle"
        case .ellipse: "Ellipse"
        }
    }

    var symbolName: String {
        switch self {
        case .select: "point.topleft.down.to.point.bottomright.curvepath"
        case .move: "hand.draw"
        case .freehand: "pencil.tip"
        case .line: "line.diagonal"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        }
    }
}

private struct OverlayPathPointHandle: Equatable {
    let pathIndex: Int
    let pointIndex: Int
}

private struct OverlayGridEditorState {
    let paths: [OverlayVectorPath]
    let selectedPathIndex: Int?
}

private struct OverlayGridEditorView: View {
    let slot: CameraOverlayGridSlot
    let overlayPhoto: CGImage?
    let onCancel: () -> Void
    let onSave: (OverlayVectorDocument) throws -> Void

    @State private var tool = OverlayGridEditorTool.freehand
    @State private var paths: [OverlayVectorPath]
    @State private var undoHistory: [OverlayGridEditorState] = []
    @State private var redoHistory: [OverlayGridEditorState] = []
    @State private var gestureStart: OverlayNormalizedPoint?
    @State private var livePoints: [OverlayNormalizedPoint] = []
    @State private var movingPathPoint: OverlayPathPointHandle?
    @State private var selectedPointHandle: OverlayPathPointHandle?
    @State private var moveDragLast: OverlayNormalizedPoint?
    @State private var selectedPathIndex: Int?
    @State private var errorMessage: String?

    init(
        slot: CameraOverlayGridSlot,
        initialDocument: OverlayVectorDocument?,
        overlayPhoto: CGImage? = nil,
        onCancel: @escaping () -> Void,
        onSave: @escaping (OverlayVectorDocument) throws -> Void
    ) {
        self.slot = slot
        self.overlayPhoto = overlayPhoto
        self.onCancel = onCancel
        self.onSave = onSave
        let initialPaths = initialDocument?.paths.filter(\.isRenderable) ?? []
        _paths = State(initialValue: initialPaths)
        _selectedPathIndex = State(
            initialValue: initialPaths.indices.last
        )
    }

    var body: some View {
        GeometryReader { proxy in
            let portrait = proxy.size.height >= proxy.size.width
            ZStack {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(drawingGesture(in: proxy.size))
                    .accessibilityElement()
                    .accessibilityLabel("Overlay Drawing Area")
                    .accessibilityValue("\(paths.count) paths")
                    .accessibilityIdentifier("shotguide.camera.overlayGrid.canvas")

                CameraFramingOverlay(
                    gridLayers: [],
                    overlayDocument: displayDocument,
                    overlayPhoto: overlayPhoto,
                    levelEnabled: false,
                    pathStrokeStyles: selectedPathStrokeStyles
                )
                .accessibilityHidden(true)

                pathPointHandles(in: proxy.size)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)

                VStack {
                    editorTopBar
                        .padding(.top, proxy.safeAreaInsets.top + (portrait ? 104 : 10))
                        .padding(.horizontal, portrait ? 20 : 84)
                    Spacer(minLength: 0)
                }

                editorControls(portrait: portrait)

                Text("overlay paths")
                    .font(.system(size: 1))
                    .foregroundStyle(.clear)
                    .frame(width: 1, height: 1)
                    .accessibilityIdentifier("shotguide.camera.overlayGrid.editor.pathCount")
                    .accessibilityValue(String(paths.count))

                Text("selected overlay path")
                    .font(.system(size: 1))
                    .foregroundStyle(.clear)
                    .frame(width: 1, height: 1)
                    .accessibilityIdentifier("shotguide.camera.overlayGrid.editor.selectedPath")
                    .accessibilityValue(selectedPathIndex.map { String($0 + 1) } ?? "none")

                Text("overlay path style")
                    .font(.system(size: 1))
                    .foregroundStyle(.clear)
                    .frame(width: 1, height: 1)
                    .accessibilityIdentifier("shotguide.camera.overlayGrid.editor.style")
                    .accessibilityValue(selectedPathStyleReadback)

                Text("selected path first anchor")
                    .font(.system(size: 1))
                    .foregroundStyle(.clear)
                    .frame(width: 1, height: 1)
                    .accessibilityIdentifier("shotguide.camera.overlayGrid.editor.anchor0")
                    .accessibilityValue(selectedPathFirstAnchorReadback)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.camera.overlayGrid.editor")
        .alert(
            "Could Not Save Overlay",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "Unknown Error")
        }
    }

    private var editorTopBar: some View {
        HStack {
            Button("Cancel", action: onCancel)
                .accessibilityIdentifier("shotguide.camera.overlayGrid.cancel")
            Spacer()
            Text(slot.title)
                .font(.headline)
                .accessibilityIdentifier("shotguide.camera.overlayGrid.header")
            Spacer()
            Button("Save", action: save)
                .foregroundStyle(.yellow)
                .disabled(displayDocument.isEmpty)
                .accessibilityIdentifier("shotguide.camera.overlayGrid.save")
        }
        .font(.body.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .frame(height: 52)
        .background(.black.opacity(0.72), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.14), lineWidth: 1))
    }

    @ViewBuilder
    private func editorControls(portrait: Bool) -> some View {
        if portrait {
            VStack(spacing: 8) {
                Spacer()
                if let measurementText {
                    Text(measurementText)
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.yellow)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.black.opacity(0.72), in: Capsule())
                }
                strokeControls
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(OverlayGridEditorTool.allCases) { candidate in
                            toolButton(candidate)
                        }
                        actionButton("arrow.uturn.backward", identifier: "undo", enabled: !undoHistory.isEmpty, action: undo)
                        actionButton("arrow.uturn.forward", identifier: "redo", enabled: !redoHistory.isEmpty, action: redo)
                        actionButton(
                            "trash",
                            identifier: "delete",
                            enabled: selectedPathIndex != nil,
                            action: deleteSelectedPath
                        )
                        actionButton(
                            "plus.circle",
                            identifier: "addPoint",
                            enabled: selectedPathIndex != nil,
                            action: insertPointInSelectedPath
                        )
                        actionButton(
                            "minus.circle",
                            identifier: "deletePoint",
                            enabled: selectedPointHandle != nil,
                            action: deleteSelectedPoint
                        )
                    }
                    .padding(.horizontal, 2)
                }
                .accessibilityIdentifier("shotguide.camera.overlayGrid.toolbar")
                .padding(7)
                .background(.black.opacity(0.72), in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.14), lineWidth: 1))
                .padding(.horizontal, 14)
                .padding(.bottom, 184)
            }
        } else {
            HStack {
                Spacer()
                VStack(spacing: 8) {
                    if let measurementText {
                        Text(measurementText)
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.yellow)
                    }
                    strokeControls
                    ForEach(OverlayGridEditorTool.allCases) { candidate in
                        toolButton(candidate)
                    }
                    Divider().overlay(.white.opacity(0.22))
                    actionButton("arrow.uturn.backward", identifier: "undo", enabled: !undoHistory.isEmpty, action: undo)
                    actionButton("arrow.uturn.forward", identifier: "redo", enabled: !redoHistory.isEmpty, action: redo)
                    actionButton(
                        "trash",
                        identifier: "delete",
                        enabled: selectedPathIndex != nil,
                        action: deleteSelectedPath
                    )
                    actionButton(
                        "plus.circle",
                        identifier: "addPoint",
                        enabled: selectedPathIndex != nil,
                        action: insertPointInSelectedPath
                    )
                    actionButton(
                        "minus.circle",
                        identifier: "deletePoint",
                        enabled: selectedPointHandle != nil,
                        action: deleteSelectedPoint
                    )
                }
                .padding(8)
                .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22).stroke(.white.opacity(0.14), lineWidth: 1))
                .padding(.trailing, 16)
            }
        }
    }

    private func toolButton(_ candidate: OverlayGridEditorTool) -> some View {
        Button {
            tool = candidate
            livePoints.removeAll(keepingCapacity: false)
            gestureStart = nil
        } label: {
            VStack(spacing: 3) {
                Image(systemName: candidate.symbolName)
                    .font(.system(size: 17, weight: .semibold))
                Text(candidate.title)
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(tool == candidate ? .yellow : .white)
            .frame(minWidth: 48, minHeight: 42)
            .background(tool == candidate ? .white.opacity(0.1) : .clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("shotguide.camera.overlayGrid.tool.\(candidate.rawValue)")
        .accessibilityAddTraits(tool == candidate ? .isSelected : [])
    }

    private func actionButton(
        _ symbol: String,
        identifier: String,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 42)
                .background(.white.opacity(0.08), in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityIdentifier("shotguide.camera.overlayGrid.\(identifier)")
    }

    private var strokeControls: some View {
        HStack(spacing: 5) {
            ColorPicker(
                "Line Color",
                selection: selectedPathColorBinding,
                supportsOpacity: true
            )
            .labelsHidden()
            .frame(width: 36, height: 40)
            .disabled(selectedPathIndex == nil)
            .accessibilityIdentifier("shotguide.camera.overlayGrid.style.colorPicker")

            Button(action: cycleSelectedPathColor) {
                Circle()
                    .fill(swiftUIColor(activeStrokeColor))
                    .frame(width: 24, height: 24)
                    .overlay(Circle().stroke(.white.opacity(0.8), lineWidth: 1))
                    .frame(width: 36, height: 40)
            }
            .buttonStyle(.plain)
            .disabled(selectedPathIndex == nil)
            .accessibilityLabel("Quick Line Colors")
            .accessibilityValue(activeStrokeColorName)
            .accessibilityIdentifier("shotguide.camera.overlayGrid.style.colorPreset")

            Button(action: decreaseSelectedPathWidth) {
                Image(systemName: "minus")
                    .frame(width: 30, height: 40)
            }
            .buttonStyle(.plain)
            .disabled(selectedPathIndex == nil || activeLineWidth <= 0.5)
            .accessibilityIdentifier("shotguide.camera.overlayGrid.style.width.decrease")

            Text(String(format: "%.1f", activeLineWidth))
                .font(.caption.monospacedDigit().weight(.semibold))
                .frame(width: 38)
                .accessibilityLabel("Line Width")
                .accessibilityValue(String(format: "%.1f", activeLineWidth))

            Button(action: increaseSelectedPathWidth) {
                Image(systemName: "plus")
                    .frame(width: 30, height: 40)
            }
            .buttonStyle(.plain)
            .disabled(selectedPathIndex == nil || activeLineWidth >= 12)
            .accessibilityIdentifier("shotguide.camera.overlayGrid.style.width.increase")

            Button(action: cycleSelectedPathDash) {
                Image(systemName: activeDashPattern.isEmpty ? "line.diagonal" : "ellipsis")
                    .frame(width: 36, height: 40)
            }
            .buttonStyle(.plain)
            .disabled(selectedPathIndex == nil)
            .accessibilityLabel("Line Style")
            .accessibilityValue(activeDashName)
            .accessibilityIdentifier("shotguide.camera.overlayGrid.style.dash")

            Button(action: toggleSelectedPathClosed) {
                Image(systemName: selectedPathIsClosed ? "link.circle.fill" : "link.circle")
                    .frame(width: 36, height: 40)
            }
            .buttonStyle(.plain)
            .disabled(!selectedPathCanClose)
            .accessibilityLabel("Close Path")
            .accessibilityValue(selectedPathIsClosed ? "Closed" : "Open")
            .accessibilityIdentifier("shotguide.camera.overlayGrid.style.closed")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .background(.black.opacity(0.72), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.14), lineWidth: 1))
        .opacity(selectedPathIndex == nil ? 0.35 : 1)
    }

    private var displayDocument: OverlayVectorDocument {
        var displayed = paths
        if let livePath { displayed.append(livePath) }
        return OverlayVectorDocument(paths: displayed, version: 3)
    }

    private var selectedPathStrokeStyles: CameraOverlayPathStrokeOverrides {
        guard let selectedPathIndex, paths.indices.contains(selectedPathIndex) else { return [:] }
        return [
            selectedPathIndex: CameraOverlayStrokeStyle(
                color: .white,
                lineWidth: max(4, paths[selectedPathIndex].lineWidth + 2.5),
                dash: paths[selectedPathIndex].dashPattern
            )
        ]
    }

    private var activeStrokeColor: OverlayVectorColor {
        guard let selectedPathIndex, paths.indices.contains(selectedPathIndex) else { return .pathYellow }
        return paths[selectedPathIndex].strokeColor
    }

    private var activeLineWidth: Double {
        guard let selectedPathIndex, paths.indices.contains(selectedPathIndex) else { return 1.5 }
        return paths[selectedPathIndex].lineWidth
    }

    private var activeDashPattern: [Double] {
        guard let selectedPathIndex, paths.indices.contains(selectedPathIndex) else { return [] }
        return paths[selectedPathIndex].dashPattern
    }

    private var quickStrokeColors: [(name: String, color: OverlayVectorColor)] {
        [
            ("Yellow", .pathYellow),
            ("White", .white),
            ("Red", .red),
            ("Green", .green),
            ("Cyan", .cyan),
            ("Blue", .blue)
        ]
    }

    private var activeStrokeColorName: String {
        quickStrokeColors.first(where: { $0.color == activeStrokeColor })?.name ?? "Custom Color"
    }

    private var activeDashName: String {
        switch activeDashPattern {
        case []: "Solid"
        case [8, 5]: "Dashed"
        case [2, 4]: "Dotted"
        default: "Custom Pattern"
        }
    }

    private var selectedPathIsClosed: Bool {
        guard let selectedPathIndex, paths.indices.contains(selectedPathIndex) else { return false }
        return paths[selectedPathIndex].closed
    }

    private var selectedPathCanClose: Bool {
        guard let selectedPathIndex, paths.indices.contains(selectedPathIndex) else { return false }
        return paths[selectedPathIndex].points.count >= 3
    }

    private var selectedPathStyleReadback: String {
        guard selectedPathIndex != nil else { return "none" }
        return "\(activeStrokeColorName)|\(String(format: "%.1f", activeLineWidth))|\(activeDashName)|\(selectedPathIsClosed ? "Closed" : "Open")"
    }

    private var selectedPathFirstAnchorReadback: String {
        guard let selectedPathIndex,
              paths.indices.contains(selectedPathIndex),
              let point = paths[selectedPathIndex].points.first else { return "none" }
        return String(format: "%.3f,%.3f", point.x, point.y)
    }

    private var selectedPathColorBinding: Binding<Color> {
        Binding(
            get: { swiftUIColor(activeStrokeColor) },
            set: { setSelectedPathColor($0) }
        )
    }

    private func swiftUIColor(_ color: OverlayVectorColor) -> Color {
        Color(
            red: color.red,
            green: color.green,
            blue: color.blue,
            opacity: color.alpha
        )
    }

    private func setSelectedPathColor(_ color: Color) {
        let resolved = UIColor(color)
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard resolved.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return }
        updateSelectedPath { path in
            replacing(
                path,
                strokeColor: OverlayVectorColor(
                    red: red,
                    green: green,
                    blue: blue,
                    alpha: alpha
                )
            )
        }
    }

    private func cycleSelectedPathColor() {
        let nextColor: OverlayVectorColor
        if let index = quickStrokeColors.firstIndex(where: { $0.color == activeStrokeColor }) {
            nextColor = quickStrokeColors[(index + 1) % quickStrokeColors.count].color
        } else {
            nextColor = quickStrokeColors[0].color
        }
        updateSelectedPath { replacing($0, strokeColor: nextColor) }
    }

    private func decreaseSelectedPathWidth() {
        updateSelectedPath {
            replacing($0, lineWidth: max(0.5, ($0.lineWidth * 2).rounded() / 2 - 0.5))
        }
    }

    private func increaseSelectedPathWidth() {
        updateSelectedPath {
            replacing($0, lineWidth: min(12, ($0.lineWidth * 2).rounded() / 2 + 0.5))
        }
    }

    private func cycleSelectedPathDash() {
        let nextPattern: [Double]
        switch activeDashPattern {
        case []: nextPattern = [8, 5]
        case [8, 5]: nextPattern = [2, 4]
        default: nextPattern = []
        }
        updateSelectedPath { replacing($0, dashPattern: nextPattern) }
    }

    private func toggleSelectedPathClosed() {
        guard selectedPathCanClose else { return }
        updateSelectedPath { replacing($0, closed: !$0.closed) }
    }

    private var livePath: OverlayVectorPath? {
        switch tool {
        case .select, .move:
            return nil
        case .freehand:
            guard livePoints.count >= 2 else { return nil }
            return OverlayVectorPath(
                points: livePoints,
                lineWidth: activeLineWidth,
                kind: .freehand,
                strokeColor: activeStrokeColor,
                dashPattern: activeDashPattern
            )
        case .line:
            guard livePoints.count == 2 else { return nil }
            return OverlayVectorPath(
                points: livePoints,
                lineWidth: activeLineWidth,
                kind: .line,
                strokeColor: activeStrokeColor,
                dashPattern: activeDashPattern
            )
        case .rectangle:
            guard livePoints.count == 2 else { return nil }
            return OverlayVectorPath(
                points: rectanglePoints(from: livePoints[0], to: livePoints[1]),
                closed: true,
                lineWidth: activeLineWidth,
                kind: .freehand,
                strokeColor: activeStrokeColor,
                dashPattern: activeDashPattern
            )
        case .ellipse:
            guard livePoints.count == 2 else { return nil }
            return OverlayVectorPath(
                points: ellipsePoints(from: livePoints[0], to: livePoints[1]),
                closed: true,
                lineWidth: activeLineWidth,
                kind: .freehand,
                strokeColor: activeStrokeColor,
                dashPattern: activeDashPattern
            )
        }
    }

    private func drawingGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                let point = normalized(value.location, in: size)
                if tool == .select {
                    if gestureStart == nil {
                        gestureStart = point
                        // Prefer grabbing a point handle (of the selected path,
                        // else any path) so points are the primary target.
                        let searchIndices = selectedPathIndex.map { [$0] } ?? Array(paths.indices)
                        if let handle = nearestPathPointHandle(
                            to: value.location,
                            in: size,
                            pathIndices: searchIndices
                        ) ?? nearestPathPointHandle(
                            to: value.location,
                            in: size,
                            pathIndices: Array(paths.indices)
                        ) {
                            movingPathPoint = handle
                            selectedPointHandle = handle
                            selectedPathIndex = handle.pathIndex
                            pushUndoState()
                        } else {
                            selectedPointHandle = nil
                            selectedPathIndex = OverlayVectorHitTester().topmostPathIndex(
                                in: OverlayVectorDocument(paths: paths, version: 3),
                                at: OverlayProjectedPoint(
                                    x: value.location.x,
                                    y: value.location.y
                                ),
                                projectionRect: OverlayProjectionRect(
                                    x: 0,
                                    y: 0,
                                    width: size.width,
                                    height: size.height
                                )
                            )
                        }
                    }
                    if let movingPathPoint {
                        replacePathPoint(
                            movingPathPoint,
                            with: snapped(point, relativeTo: nil)
                        )
                    }
                    return
                }
                if tool == .move {
                    // Grab the whole shape and translate all its points.
                    if gestureStart == nil {
                        gestureStart = point
                        moveDragLast = point
                        let hit = OverlayVectorHitTester().topmostPathIndex(
                            in: OverlayVectorDocument(paths: paths, version: 3),
                            at: OverlayProjectedPoint(x: value.location.x, y: value.location.y),
                            projectionRect: OverlayProjectionRect(x: 0, y: 0, width: size.width, height: size.height)
                        )
                        if let hit { selectedPathIndex = hit; pushUndoState() }
                    }
                    if let last = moveDragLast, let index = selectedPathIndex, paths.indices.contains(index) {
                        let dx = point.x - last.x
                        let dy = point.y - last.y
                        translatePath(at: index, dx: dx, dy: dy)
                        moveDragLast = point
                    }
                    return
                }
                if gestureStart == nil, movingPathPoint == nil {
                    let snapped = snapped(point, relativeTo: nil)
                    gestureStart = snapped
                    livePoints = [snapped]
                }
                if let movingPathPoint {
                    replacePathPoint(
                        movingPathPoint,
                        with: snapped(point, relativeTo: nil)
                    )
                    return
                }
                guard let gestureStart else { return }
                let current = snapped(point, relativeTo: gestureStart)
                switch tool {
                case .select, .move:
                    return
                case .freehand:
                    if let last = livePoints.last,
                       normalizedDistance(last, current) < 0.0025 { return }
                    livePoints.append(current)
                case .line, .rectangle, .ellipse:
                    livePoints = [gestureStart, current]
                }
            }
            .onEnded { _ in
                if tool == .select {
                    movingPathPoint = nil
                    gestureStart = nil
                    livePoints.removeAll(keepingCapacity: false)
                    return
                }
                if tool == .move {
                    gestureStart = nil
                    moveDragLast = nil
                    return
                }
                if movingPathPoint != nil {
                    movingPathPoint = nil
                    gestureStart = nil
                    livePoints.removeAll(keepingCapacity: false)
                    return
                }
                commitLivePath()
            }
    }

    private func commitLivePath() {
        defer {
            gestureStart = nil
            livePoints.removeAll(keepingCapacity: false)
        }
        guard let livePath, livePath.isRenderable else { return }
        pushUndoState()
        paths.append(livePath)
        selectedPathIndex = paths.indices.last
    }

    private func pushUndoState() {
        undoHistory.append(
            OverlayGridEditorState(paths: paths, selectedPathIndex: selectedPathIndex)
        )
        if undoHistory.count > 50 { undoHistory.removeFirst() }
        redoHistory.removeAll(keepingCapacity: false)
    }

    private func undo() {
        guard let previous = undoHistory.popLast() else { return }
        redoHistory.append(
            OverlayGridEditorState(paths: paths, selectedPathIndex: selectedPathIndex)
        )
        paths = previous.paths
        selectedPathIndex = previous.selectedPathIndex
    }

    private func redo() {
        guard let next = redoHistory.popLast() else { return }
        undoHistory.append(
            OverlayGridEditorState(paths: paths, selectedPathIndex: selectedPathIndex)
        )
        paths = next.paths
        selectedPathIndex = next.selectedPathIndex
    }

    private func deleteSelectedPath() {
        guard let selectedPathIndex, paths.indices.contains(selectedPathIndex) else { return }
        pushUndoState()
        paths.remove(at: selectedPathIndex)
        self.selectedPathIndex = paths.isEmpty ? nil : min(selectedPathIndex, paths.count - 1)
    }

    private func updateSelectedPath(
        _ transform: (OverlayVectorPath) -> OverlayVectorPath
    ) {
        guard let selectedPathIndex, paths.indices.contains(selectedPathIndex) else { return }
        let updated = transform(paths[selectedPathIndex])
        guard updated != paths[selectedPathIndex] else { return }
        pushUndoState()
        paths[selectedPathIndex] = updated
    }

    private func replacing(
        _ path: OverlayVectorPath,
        points: [OverlayNormalizedPoint]? = nil,
        closed: Bool? = nil,
        lineWidth: Double? = nil,
        strokeColor: OverlayVectorColor? = nil,
        dashPattern: [Double]? = nil
    ) -> OverlayVectorPath {
        OverlayVectorPath(
            points: points ?? path.points,
            closed: closed ?? path.closed,
            lineWidth: lineWidth ?? path.lineWidth,
            kind: path.kind,
            strokeColor: strokeColor ?? path.strokeColor,
            dashPattern: dashPattern ?? path.dashPattern
        )
    }

    private func save() {
        let document = OverlayVectorDocument(paths: paths, version: 3)
        guard !document.isEmpty else { return }
        do {
            try onSave(document)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func bezierPoints(
        from start: OverlayNormalizedPoint,
        to end: OverlayNormalizedPoint
    ) -> [OverlayNormalizedPoint] {
        let deltaX = end.x - start.x
        return [
            start,
            OverlayNormalizedPoint(x: start.x + deltaX / 3, y: start.y),
            OverlayNormalizedPoint(x: start.x + deltaX * 2 / 3, y: end.y),
            end
        ]
    }

    private func rectanglePoints(
        from start: OverlayNormalizedPoint,
        to end: OverlayNormalizedPoint
    ) -> [OverlayNormalizedPoint] {
        let minX = min(start.x, end.x)
        let maxX = max(start.x, end.x)
        let minY = min(start.y, end.y)
        let maxY = max(start.y, end.y)
        return [
            OverlayNormalizedPoint(x: minX, y: minY),
            OverlayNormalizedPoint(x: maxX, y: minY),
            OverlayNormalizedPoint(x: maxX, y: maxY),
            OverlayNormalizedPoint(x: minX, y: maxY)
        ]
    }

    private func ellipsePoints(
        from start: OverlayNormalizedPoint,
        to end: OverlayNormalizedPoint
    ) -> [OverlayNormalizedPoint] {
        let minX = min(start.x, end.x)
        let maxX = max(start.x, end.x)
        let minY = min(start.y, end.y)
        let maxY = max(start.y, end.y)
        let centerX = (minX + maxX) / 2
        let centerY = (minY + maxY) / 2
        let radiusX = (maxX - minX) / 2
        let radiusY = (maxY - minY) / 2
        return (0..<32).map { index in
            let angle = Double(index) * 2 * .pi / 32
            return OverlayNormalizedPoint(
                x: centerX + radiusX * cos(angle),
                y: centerY + radiusY * sin(angle)
            )
        }
    }

    @ViewBuilder
    private func pathPointHandles(in size: CGSize) -> some View {
        if let index = selectedPathIndex,
           paths.indices.contains(index),
           !paths[index].points.isEmpty {
            let sourcePath = paths[index]
            let points = sourcePath.points.map { displayPoint($0, in: size) }
            let handlePoints = editablePointIndices(for: sourcePath).map {
                (index: $0, point: points[$0])
            }
            if sourcePath.kind == .cubicBezier, points.count >= 4 {
                Path { path in
                    path.move(to: points[0])
                    path.addLine(to: points[1])
                    path.move(to: points[2])
                    path.addLine(to: points[3])
                }
                .stroke(.yellow.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
            ForEach(handlePoints, id: \.index) { item in
                let pointIndex = item.index
                let point = item.point
                let isBezierControl = sourcePath.kind == .cubicBezier && (pointIndex == 1 || pointIndex == 2)
                let isSelected = selectedPointHandle?.pathIndex == index
                    && selectedPointHandle?.pointIndex == pointIndex
                if isSelected {
                    // Selected point: larger cyan dot with a bright ring.
                    Circle()
                        .fill(Color.cyan)
                        .frame(width: 16, height: 16)
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                        .shadow(color: .cyan.opacity(0.8), radius: 4)
                        .position(point)
                } else {
                    Circle()
                        .fill(isBezierControl ? .yellow : .white)
                        .frame(width: isBezierControl ? 10 : 7, height: isBezierControl ? 10 : 7)
                        .overlay(Circle().stroke(.black, lineWidth: 1))
                        .position(point)
                }
            }
        }
    }

    private func nearestPathPointHandle(
        to location: CGPoint,
        in size: CGSize,
        pathIndices: [Int]
    ) -> OverlayPathPointHandle? {
        var nearest: (handle: OverlayPathPointHandle, distance: CGFloat)?
        for pathIndex in pathIndices where paths.indices.contains(pathIndex) {
            for pointIndex in editablePointIndices(for: paths[pathIndex]) {
                let point = displayPoint(paths[pathIndex].points[pointIndex], in: size)
                let distance = hypot(point.x - location.x, point.y - location.y)
                if distance <= 28, distance < (nearest?.distance ?? .greatestFiniteMagnitude) {
                    nearest = (OverlayPathPointHandle(pathIndex: pathIndex, pointIndex: pointIndex), distance)
                }
            }
        }
        return nearest?.handle
    }

    private func editablePointIndices(for path: OverlayVectorPath) -> [Int] {
        guard path.kind == .freehand, path.points.count > 12 else {
            return Array(path.points.indices)
        }
        let lastIndex = path.points.count - 1
        let stride = max(1, Int(ceil(Double(lastIndex) / 11)))
        var indices = Array(Swift.stride(from: 0, through: lastIndex, by: stride))
        if indices.last != lastIndex { indices.append(lastIndex) }
        return indices
    }

    private func replacePathPoint(
        _ handle: OverlayPathPointHandle,
        with point: OverlayNormalizedPoint
    ) {
        guard paths.indices.contains(handle.pathIndex),
              paths[handle.pathIndex].points.indices.contains(handle.pointIndex) else { return }
        let original = paths[handle.pathIndex]
        var points = original.points
        points[handle.pointIndex] = point
        paths[handle.pathIndex] = replacing(original, points: points)
    }

    /// Translate every point of a path by a normalized delta (Move tool).
    private func translatePath(at index: Int, dx: Double, dy: Double) {
        guard paths.indices.contains(index) else { return }
        let original = paths[index]
        let moved = original.points.map { p in
            OverlayNormalizedPoint(
                x: min(max(p.x + dx, 0), 1),
                y: min(max(p.y + dy, 0), 1)
            )
        }
        paths[index] = replacing(original, points: moved)
    }

    /// Delete the currently-selected point handle (Point tool). Removes the
    /// whole path if it would drop below its minimum renderable point count.
    private func deleteSelectedPoint() {
        guard let handle = selectedPointHandle,
              paths.indices.contains(handle.pathIndex) else { return }
        let path = paths[handle.pathIndex]
        guard path.points.indices.contains(handle.pointIndex) else { return }
        pushUndoState()
        var points = path.points
        points.remove(at: handle.pointIndex)
        let minimumPoints = 2
        if points.count < minimumPoints {
            paths.remove(at: handle.pathIndex)
            selectedPathIndex = paths.isEmpty ? nil : min(handle.pathIndex, paths.count - 1)
        } else {
            paths[handle.pathIndex] = replacing(path, points: points)
        }
        selectedPointHandle = nil
    }

    /// Insert a point into the selected path at the midpoint of its longest
    /// segment (Point tool add action).
    private func insertPointInSelectedPath() {
        guard let index = selectedPathIndex, paths.indices.contains(index) else { return }
        let path = paths[index]
        guard path.points.count >= 2 else { return }
        var bestSegment = 0
        var bestLength = -1.0
        for i in 0..<(path.points.count - 1) {
            let d = Double(normalizedDistance(path.points[i], path.points[i + 1]))
            if d > bestLength { bestLength = d; bestSegment = i }
        }
        pushUndoState()
        var points = path.points
        let a = points[bestSegment]
        let b = points[bestSegment + 1]
        points.insert(OverlayNormalizedPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), at: bestSegment + 1)
        paths[index] = replacing(path, points: points)
    }

    private var measurementText: String? {
        let points: [OverlayNormalizedPoint]
        if let livePath {
            points = livePath.points
        } else if let index = selectedPathIndex,
                  paths.indices.contains(index) {
            points = paths[index].points
        } else {
            return nil
        }
        guard let start = points.first, let end = points.last else { return nil }
        let deltaX = end.x - start.x
        let deltaY = end.y - start.y
        let length = hypot(deltaX, deltaY) * 100
        let angle = atan2(deltaY, deltaX) * 180 / .pi
        return String(format: "Length %.0f%% · Angle %.0f°", length, angle)
    }

    private func normalized(_ point: CGPoint, in size: CGSize) -> OverlayNormalizedPoint {
        OverlayNormalizedPoint(
            x: point.x / max(size.width, 1),
            y: point.y / max(size.height, 1)
        )
    }

    private func displayPoint(_ point: OverlayNormalizedPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: point.x * size.width, y: point.y * size.height)
    }

    private func snapped(
        _ point: OverlayNormalizedPoint,
        relativeTo start: OverlayNormalizedPoint?
    ) -> OverlayNormalizedPoint {
        let anchors = [0.0, 0.25, 1.0 / 3.0, 0.5, 2.0 / 3.0, 0.75, 1.0]
        var x = point.x
        var y = point.y
        if let anchor = anchors.min(by: { abs($0 - x) < abs($1 - x) }),
           abs(anchor - x) < 0.018 { x = anchor }
        if let anchor = anchors.min(by: { abs($0 - y) < abs($1 - y) }),
           abs(anchor - y) < 0.018 { y = anchor }
        if let start {
            if abs(x - start.x) < 0.018 { x = start.x }
            if abs(y - start.y) < 0.018 { y = start.y }
            let deltaX = x - start.x
            let deltaY = y - start.y
            if abs(abs(deltaX) - abs(deltaY)) < 0.018 {
                let magnitude = max(abs(deltaX), abs(deltaY))
                x = start.x + (deltaX < 0 ? -magnitude : magnitude)
                y = start.y + (deltaY < 0 ? -magnitude : magnitude)
            }
        }
        return OverlayNormalizedPoint(x: x, y: y)
    }

    private func normalizedDistance(
        _ lhs: OverlayNormalizedPoint,
        _ rhs: OverlayNormalizedPoint
    ) -> Double {
        hypot(lhs.x - rhs.x, lhs.y - rhs.y)
    }
}

private struct CameraLevelFramingOverlay: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var levelHaptics = BubbleLevelHapticDriver()
    let gridLayers: [CameraGridLayer]
    let overlayDocument: OverlayVectorDocument?
    let overlayPhoto: CGImage?
    let levelEnabled: Bool
    @ObservedObject var monitor: CameraLevelMonitor
    var hapticsEnabled: Bool = true
    let visibleAspectRatio: CGFloat?
    var horizonLockMode: HorizonLockMode = .off
    /// Device/interface content rotation in degrees (0 portrait, ±90 landscape,
    /// 180 upside down). The bubble offset is rotated by this so the ball moves
    /// in the PHYSICALLY-HELD frame (x=left/right, y=up/down) in every
    /// orientation, matching what portrait feels like.
    var contentRotationDegrees: Double = 0
    var photoPhysicalOrientation: CameraPhysicalOrientation?

    private var bubbleOffset: CGPoint {
        BubbleLevelProjection.offset(bubbleX: monitor.bubbleX, bubbleY: monitor.bubbleY,
            gravity: monitor.levelGravity, physicalOrientation: photoPhysicalOrientation,
            contentRotationDegrees: contentRotationDegrees)
    }

    private var hapticGuidanceActive: Bool {
        levelEnabled && hapticsEnabled && monitor.isAvailable && scenePhase == .active
            && levelHaptics.supportsHaptics
    }

    private var hapticGuidanceContext: BubbleLevelHapticContext {
        .init(active: hapticGuidanceActive, physicalOrientation: photoPhysicalOrientation,
              rotationDegrees: contentRotationDegrees)
    }

    var body: some View {
        ZStack {
            CameraFramingOverlay(
                gridLayers: gridLayers,
                overlayDocument: overlayDocument,
                overlayPhoto: overlayPhoto,
                // Bubble level (below) replaces the old rotating level bar, so
                // the framing overlay renders grid/overlay only.
                levelEnabled: false,
                levelAngle: monitor.angle,
                levelStage: 0,
                visibleAspectRatio: visibleAspectRatio
            )
            if horizonLockMode.isEnabled {
                HorizonLockSafeZoneOverlay(
                    mode: horizonLockMode,
                    deviceAngle: monitor.isAvailable ? monitor.angle : .zero
                )
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            if levelEnabled && monitor.isAvailable && monitor.hasDeviceMotionSample
                && bubbleOffset.x.isFinite && bubbleOffset.y.isFinite {
                GeometryReader { proxy in
                    // 1:1 square level frame centred in the preview.
                    let side = min(proxy.size.width, proxy.size.height) * 0.34
                    let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
                    // Full-scale tilt: the bubble reaches the frame edge at this
                    // angle. 15° chosen because a shooting level needs fine
                    // sensitivity for the small corrections that matter — 15°
                    // full-scale gives readable travel per degree near centre
                    // (a wider range would make the bubble barely move for a
                    // 1–2° tilt, which is exactly the range users correct).
                    let fullScaleG = BubbleLevelProjection.fullScaleGravity
                    let half = side / 2
                    // BUBHAP1003: draw the exact coordinates passed to haptic guidance.
                    let rnx = Double(bubbleOffset.x)
                    let rny = Double(bubbleOffset.y)
                    let bubbleColor = levelAlignmentColor(monitor.alignment)
                    let arm = side / 2 // crosshair arm length = half the (former) box side
                    // Per-axis colour: an axis is BLUE only when its own offset
                    // is essentially at the origin (≈0.5° → normalized ~0.033,
                    // matching the precise band), GREEN when close (~2° → ~0.13),
                    // else YELLOW. The horizontal arm tracks the left/right (rnx)
                    // axis, the vertical arm the up/down (rny) axis. Both blue
                    // ⇒ the bubble is exactly at the centre origin.
                    let preciseN = sin(0.5 * .pi / 180) / fullScaleG   // ~0.033
                    let alignedN = sin(2.0 * .pi / 180) / fullScaleG   // ~0.13
                    let horizontalColor: Color = abs(rnx) <= preciseN
                        ? .blue : (abs(rnx) <= alignedN ? .green : .yellow)
                    let verticalColor: Color = abs(rny) <= preciseN
                        ? .blue : (abs(rny) <= alignedN ? .green : .yellow)
                    ZStack {
                        // Horizontal arm — coloured by the left/right axis.
                        Rectangle()
                            .fill(horizontalColor.opacity(0.9))
                            .frame(width: arm * 2, height: 1.5)
                            .animation(.easeInOut(duration: 0.15), value: horizontalColor)
                        // Vertical arm — coloured by the up/down axis.
                        Rectangle()
                            .fill(verticalColor.opacity(0.9))
                            .frame(width: 1.5, height: arm * 2)
                            .animation(.easeInOut(duration: 0.15), value: verticalColor)
                        Circle()
                            .stroke(.white.opacity(0.5), lineWidth: 1)
                            .frame(width: 10, height: 10)
                        // Small bubble.
                        Circle()
                            .fill(bubbleColor)
                            .frame(width: 12, height: 12)
                            .overlay(Circle().stroke(.black.opacity(0.5), lineWidth: 1))
                            .offset(x: rnx * half, y: rny * half)
                            .animation(.easeOut(duration: 0.08), value: rnx)
                            .animation(.easeOut(duration: 0.08), value: rny)
                            .animation(.easeInOut(duration: 0.15), value: monitor.alignment)
                    }
                    .position(center)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .task(id: hapticGuidanceContext) {
            guard hapticGuidanceActive else { return }
            let token = levelHaptics.beginSession()
            defer { levelHaptics.endSession(token) }
            // BUBCTR1003: check fresh stored coordinates at 10 Hz for center
            // arrival; off-center positions never request haptic playback.
            while !Task.isCancelled && levelHaptics.isCurrentSession(token) {
                let offset = bubbleOffset
                let now = ProcessInfo.processInfo.systemUptime
                let hasFreshSample = monitor.lastSampleUptime.map { now - $0 < 0.5 } ?? false
                await levelHaptics.update(x: Double(offset.x), y: Double(offset.y),
                    at: now, enabled: monitor.hasDeviceMotionSample && hasFreshSample && hapticGuidanceActive)
                do { try await Task.sleep(for: .milliseconds(100)) }
                catch { return }
            }
        }
        .onChange(of: hapticGuidanceContext) { _, context in
            if !context.active { levelHaptics.pause() }
        }
        .onDisappear { levelHaptics.pause() }
    }
}

/// PHZLOCK91E: 3-stage level indicator colour.
/// off = yellow (tilted), aligned = green (≤2°), precise = blue (≤0.5°).
private func levelAlignmentColor(_ alignment: CameraLevelMonitor.LevelAlignment) -> Color {
    switch alignment {
    case .off: return .yellow
    case .aligned: return .green
    case .precise: return .blue
    }
}

/// Visualises the Horizon Lock correction envelope over the preview centre.
///
/// A centre crosshair marks the locked horizon. For a level mode the wedge of
/// device tilt the lock can still correct (±clamp) is left bright while the
/// area beyond it is dimmed, so the shooter sees exactly how far they may tilt
/// before the horizon can no longer be held level. 360 lock is unbounded, so
/// nothing is dimmed — a full ring and a rotating tick show the continuous
/// roll being tracked instead.
private struct HorizonLockSafeZoneOverlay: View {
    let mode: HorizonLockMode
    let deviceAngle: Angle

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let radius = side * 0.34
            let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
            ZStack {
                if let clampDegrees = mode.levelClampDegrees {
                    // Dim everything outside the ±clamp correction wedge.
                    SafeZoneDimShape(clampDegrees: clampDegrees, radius: radius)
                        .fill(.black.opacity(0.42), style: FillStyle(eoFill: true))
                    // Bright arc marking the safe correction span, on both sides
                    // of the horizon (the horizon is level every half turn).
                    ForEach([0.0, 180.0], id: \.self) { base in
                        SafeZoneArc(
                            centerDegrees: base,
                            spanDegrees: clampDegrees,
                            radius: radius
                        )
                        .stroke(.yellow.opacity(0.9), lineWidth: 2)
                    }
                } else {
                    // 360 lock: full ring, nothing dimmed.
                    Circle()
                        .stroke(.yellow.opacity(0.55), lineWidth: 1.5)
                        .frame(width: radius * 2, height: radius * 2)
                        .position(center)
                    // Rotating tick following the tracked roll.
                    Rectangle()
                        .fill(.yellow)
                        .frame(width: 2, height: radius * 0.28)
                        .position(x: center.x, y: center.y - radius + radius * 0.14)
                        .rotationEffect(deviceAngle, anchor: .center)
                }
                // Centre crosshair.
                Path { path in
                    let arm = side * 0.03
                    path.move(to: CGPoint(x: center.x - arm, y: center.y))
                    path.addLine(to: CGPoint(x: center.x + arm, y: center.y))
                    path.move(to: CGPoint(x: center.x, y: center.y - arm))
                    path.addLine(to: CGPoint(x: center.x, y: center.y + arm))
                }
                .stroke(.white.opacity(0.9), lineWidth: 1.5)
            }
        }
    }
}

/// Even-odd fill: the full preview minus the two ±clamp wedges, so filling it
/// dims only the area the lock cannot reach.
private struct SafeZoneDimShape: Shape {
    let clampDegrees: Double
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(rect)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        for base in [0.0, 180.0] {
            path.move(to: center)
            path.addArc(
                center: center,
                radius: radius,
                startAngle: .degrees(base - clampDegrees - 90),
                endAngle: .degrees(base + clampDegrees - 90),
                clockwise: false
            )
            path.closeSubpath()
        }
        return path
    }
}

/// Bright arc spanning ±span around a horizon reference, drawn at the wedge
/// radius. Angles are screen-space (−90° so 0° points up).
private struct SafeZoneArc: Shape {
    let centerDegrees: Double
    let spanDegrees: Double
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        path.addArc(
            center: center,
            radius: radius,
            startAngle: .degrees(centerDegrees - spanDegrees - 90),
            endAngle: .degrees(centerDegrees + spanDegrees - 90),
            clockwise: false
        )
        return path
    }
}

private struct FocusReticle: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 4)
            .stroke(.yellow, lineWidth: 1.5)
            .frame(width: 72, height: 72)
            .transition(.scale.combined(with: .opacity))
            .accessibilityHidden(true)
    }
}

private struct DiagnosticsShareFallbackView: View {
    let url: URL
    let onDismiss: () -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 44))
                Text(cameraUIString("camera.diagnostics.fallbackTitle"))
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text(cameraUIString("camera.diagnostics.fallbackMessage"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                ShareLink(item: url) {
                    Label(cameraUIString("camera.diagnostics.share"), systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                Spacer()
            }
            .padding(24)
            .navigationTitle(cameraUIString("camera.diagnostics.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(cameraUIString("camera.action.close"), action: onDismiss)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

private struct DualAspectRecordingSettingsView: View {
    let camera: CameraCaptureController
    let onDone: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                if !camera.dualAspectLensOptions.isEmpty {
                    DualAspectLensPickerBar(
                        configuration: camera.dualAspectPreviewConfiguration.lensConfiguration,
                        previewConfiguration: camera.dualAspectPreviewConfiguration,
                        onSelectSourcePolicy: camera.setDualAspectSourcePolicy,
                        onSetMirror: camera.setDualAspectMirror
                    )
                    .disabled(camera.isRecording || camera.isBusy)
                } else {
                    Text("Dual Recording Is Unavailable.")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Dual Recording")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: onDone)
                }
            }
        }
    }
}

private struct CameraAdvancedSettingsView: View {
    let camera: CameraCaptureController
    let onDone: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Quality", selection: processingBinding(\.quality)) {
                        ForEach(CameraProcessingQuality.allCases, id: \.self) { quality in
                            Text(quality.title).tag(quality)
                        }
                    }
                    Picker("Color Style", selection: processingBinding(\.style)) {
                        ForEach(CameraProcessingStyle.allCases, id: \.self) { style in
                            Text(style.title).tag(style)
                        }
                    }
                } header: {
                    Text("ShotGuide Processing")
                } footer: {
                    Text("ShotGuide processing uses public on-device APIs and does not claim Apple Camera algorithm parity. Automatic adjustment, HDR-like tone, low-light recovery and portrait depth are applied automatically whenever the capture supports them.")
                }

                Section {
                    LabeledContent("Version", value: AppVersionInfo.current.version)
                    LabeledContent("Build", value: AppVersionInfo.current.build)
                    LabeledContent("RAW", value: supported(camera.capability.supportsRAW))
                    LabeledContent("ProRes", value: supported(camera.capability.supportsProRes))
                    LabeledContent("Cinematic", value: supported(camera.capability.supportsCinematic))
                    LabeledContent("Camera Control", value: supported(camera.capability.supportsCameraControls))
                } header: {
                    Text("About")
                } footer: {
                    Text("Unsupported modes are hidden. Framing guides appear only in the preview and are never composited into saved media.")
                }
            }
            .font(CameraSettingsUIStyle.rowFont)
            .environment(\.defaultMinListRowHeight, CameraSettingsUIStyle.rowMinimumHeight)
            .navigationTitle("Camera Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { onDone() }
                }
            }
        }
    }

    private func settingBinding<Value>(_ keyPath: WritableKeyPath<ShotGuideCaptureSettings, Value>) -> Binding<Value> {
        Binding(
            get: { camera.settings[keyPath: keyPath] },
            set: { value in
                var settings = camera.settings
                settings[keyPath: keyPath] = value
                camera.applySettings(settings)
            }
        )
    }

    private func processingBinding<Value>(_ keyPath: WritableKeyPath<CameraProcessingOptions, Value>) -> Binding<Value> {
        Binding(
            get: { camera.processingOptions[keyPath: keyPath] },
            set: { camera.processingOptions[keyPath: keyPath] = $0 }
        )
    }

    private func supported(_ value: Bool) -> String {
        value ? "Supported" : "Unavailable"
    }
}

private extension CameraProcessingQuality {
    var title: String {
        switch self {
        case .economy: return "Economy"
        case .balanced: return "Balanced"
        case .enhanced: return "Enhanced"
        case .maximum: return "Maximum"
        }
    }
}

private extension CameraProcessingStyle {
    var title: String {
        switch self {
        case .natural: return "Natural"
        case .warm: return "Warm"
        case .cool: return "Cool"
        case .highContrast: return "High Contrast"
        case .monochrome: return "Monochrome"
        }
    }
}

private struct CameraBoundedPopoverButton<Label: View, Content: View>: View {
    let label: () -> Label
    let content: (@escaping () -> Void) -> Content
    @State private var isPresented = false

    init(
        @ViewBuilder label: @escaping () -> Label,
        @ViewBuilder content: @escaping (@escaping () -> Void) -> Content
    ) {
        self.label = label
        self.content = content
    }

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            label()
        }
        .buttonStyle(.plain)
        .popover(
            isPresented: $isPresented,
            attachmentAnchor: .rect(.bounds),
            arrowEdge: .bottom
        ) {
            CameraBoundedScrollContent(maxHeight: CameraSettingsUIStyle.boundedPopoverMaximumHeight) {
                content { isPresented = false }
            }
            .font(CameraSettingsUIStyle.rowFont)
            .cameraTopPopoverSurface(opensBelow: false)
        }
    }
}

private struct DualAspectLensPickerBar: View {
    let configuration: DualAspectLensConfiguration
    let previewConfiguration: DualAspectPreviewConfiguration
    let onSelectSourcePolicy: (DualAspectSourcePolicy) -> Void
    let onSetMirror: (Bool, DualAspectPreviewPane) -> Void


    var body: some View {
        VStack(spacing: CameraSettingsUIStyle.rowSpacing) {
            CameraBoundedPopoverButton {
                menuLabel(
                    title: dualAspectUIString(
                        "camera.dualAspect.source",
                        fallback: "Source"
                    ),
                    value: configuration.sourcePolicy.displayLabel
                )
            } content: { close in
                ForEach(DualAspectSourcePolicy.allCases, id: \.rawValue) { policy in
                    Button {
                        onSelectSourcePolicy(policy)
                        close()
                    } label: {
                        Label(policy.displayLabel, systemImage: policy == configuration.sourcePolicy ? "checkmark" : "camera.metering.center.weighted")
                            .frame(maxWidth: .infinity, minHeight: CameraSettingsUIStyle.rowMinimumHeight, alignment: .leading)
                    }
                    .accessibilityLabel(policy.displayLabel)
                    .accessibilityIdentifier("shotguide.dualAspect.source.\(policy.rawValue)")
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityLabel(dualAspectUIString("camera.dualAspect.source", fallback: "Source"))
            .accessibilityIdentifier("shotguide.dualAspect.sourcePolicy")
            .accessibilityValue(configuration.sourcePolicy.rawValue)
            HStack(spacing: CameraSettingsUIStyle.sectionSpacing) {
                mirrorControl(
                    title: cameraUIString("camera.dualAspect.vertical"),
                    pane: .vertical
                )
                mirrorControl(
                    title: cameraUIString("camera.dualAspect.horizontal"),
                    pane: .horizontal
                )
            }
        }
        .padding(CameraSettingsUIStyle.rowVerticalPadding)
        .background(
            .black.opacity(0.68),
            in: RoundedRectangle(cornerRadius: CameraSettingsUIStyle.cornerRadius, style: .continuous)
        )
    }

    private func mirrorControl(
        title: String,
        pane: DualAspectPreviewPane
    ) -> some View {
        CameraTopSelectionMenu(
            title: dualAspectUIString("camera.dualAspect.mirror", fallback: "Mirror"),
            selected: previewConfiguration.mirror(for: pane),
            options: [false, true],
            optionTitle: { $0 ? dualAspectUIString("camera.dualAspect.mirror.on", fallback: "On") : cameraUIString("camera.value.off") },
            onSelect: { onSetMirror($0, pane) }
        ) {
            menuLabel(
                title: dualAspectUIString(
                    "camera.dualAspect.mirror",
                    fallback: "Mirror"
                ),
                value: previewConfiguration.mirror(for: pane)
                    ? dualAspectUIString("camera.dualAspect.mirror.on", fallback: "On")
                    : cameraUIString("camera.value.off")
            )
        }
        .accessibilityLabel("\(title) \(dualAspectUIString("camera.dualAspect.mirror", fallback: "Mirror"))")
        .accessibilityIdentifier("shotguide.dualAspect.\(pane.rawValue).mirror")
        .accessibilityValue(previewConfiguration.mirror(for: pane) ? "on" : "off")
    }

    private func menuLabel(title: String, value: String) -> some View {
        HStack(spacing: CameraSettingsUIStyle.rowSpacing) {
            Text(title)
            Text(value).fontWeight(.semibold)
        }
        .font(CameraSettingsUIStyle.rowFont)
        .foregroundStyle(.white)
        .lineLimit(1)
        .minimumScaleFactor(0.65)
        .padding(.horizontal, CameraSettingsUIStyle.rowHorizontalPadding)
        .frame(maxWidth: .infinity, minHeight: CameraSettingsUIStyle.rowMinimumHeight)
        .background(
            .white.opacity(0.16),
            in: RoundedRectangle(cornerRadius: CameraSettingsUIStyle.cornerRadius, style: .continuous)
        )
    }

    private func dualAspectUIString(_ key: String, fallback: String) -> String {
        let localized = cameraUIString(key)
        return localized == key ? fallback : localized
    }
}

private struct RideSpeedometerHUD: View {
    let telemetry: RideTelemetryState?
    let location: RideLocationSnapshot?
    let authorization: CLAuthorizationStatus
    let measurementSystem: RideMeasurementSystem
    let width: CGFloat
    let opacity: Double

    var body: some View {
        ZStack {
            Circle()
                .fill(.black.opacity(0.58))
            Circle()
                .trim(from: 0.14, to: 0.86)
                .stroke(.white, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(90))
                .padding(13)
            ForEach(0..<17, id: \.self) { index in
                Capsule()
                    .fill(.white.opacity(index.isMultiple(of: 4) ? 0.98 : 0.76))
                    .frame(width: index.isMultiple(of: 4) ? 3 : 2, height: index.isMultiple(of: 4) ? 15 : 9)
                    .offset(y: -width * 0.32)
                    .rotationEffect(.degrees(-130 + Double(index) * 260 / 16))
            }
            VStack(spacing: 0) {
                Text(speedValue)
                    .font(.system(size: width * 0.23, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Color(red: 0.04, green: 0.93, blue: 0.94))
                    .minimumScaleFactor(0.55)
                    .lineLimit(1)
                Text(measurementSystem.speedUnit.uppercased())
                    .font(.system(size: max(11, width * 0.055), weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .offset(y: 8)
        }
        .frame(width: width, height: width)
        .shadow(color: .black.opacity(0.75), radius: 5)
        .opacity(opacity)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("shotguide.ride.hud")
        .accessibilityLabel("Speed HUD")
        .accessibilityValue("\(speedValue) \(measurementSystem.speedUnit), \(locationStatus)")
    }

    private var speedValue: String {
        guard let speed = telemetry?.speedMetersPerSecond.map(
            measurementSystem.speed(fromMetersPerSecond:)
        ) else { return "--" }
        return String(format: speed >= 100 ? "%.0f" : "%.1f", speed)
    }

    private var locationStatus: String {
        RideHUDLocationStatus.text(
            authorization: authorization,
            horizontalAccuracy: telemetry?.horizontalAccuracy,
            isFullAccuracy: location?.isFullAccuracy
        )
    }
}

/// Observes the same motion source as the leveling transform without
/// invalidating the full camera screen on every sensor update.
struct PhotoHorizonCropOverlay: View {
    @ObservedObject var monitor: CameraLevelMonitor
    let source: CGSize
    let preview: CGRect
    let quarterTurn: Bool
    let captureRotationDegrees: Double?
    let accessibilityID: String

    var body: some View {
        let roll = monitor.gravityRollRadians ?? 0
        if roll.isFinite {
            let crop = abs(roll) > 0.5 * .pi / 180
                ? HorizonLeveling.outputCropRect(
                    width: Int(source.width), height: Int(source.height), rollRadians: roll
                ) : CGRect(origin: .zero, size: source)
            let box = VideoFramingGeometry.previewCropRect(
                source: source, crop: crop, preview: preview, quarterTurn: quarterTurn
            )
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
                    .strokeBorder(.yellow, lineWidth: 1)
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
    @ObservedObject var monitor: CameraLevelMonitor
    let active: Bool

    func body(content: Content) -> some View {
        // Keep the full camera raster at native fit. The crop is shown as an
        // overlay from the same pixel geometry used by the saved image.
        let roll = active ? PhotoHorizonPreviewPolicy.correctionRadians(
            residual: monitor.gravityRollRadians ?? 0
        ) : 0
        content
            .rotationEffect(.radians(-roll))
            .transaction { transaction in
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
    }
}

private struct RideDashboardHUD: View {
    private static let canvasCoordinateSpace = "shotguide.ride.hud.canvas"

    let telemetry: RideTelemetryState?
    let location: RideLocationSnapshot?
    let track: [RideCoordinate]
    let authorization: CLAuthorizationStatus
    let measurementSystem: RideMeasurementSystem
    @ObservedObject var levelMonitor: CameraLevelMonitor
    let forceMapRadar: Bool
    let opacity: Double
    let isEditing: Bool
    @Binding var layout: RideHUDLayoutSnapshot
    @Binding var selectedWidget: RideHUDWidgetID?
    let onBeginEditing: (RideHUDWidgetID) -> Void
    let onSelectionChanged: (RideHUDWidgetID?) -> Void
    let onLayoutChanged: () -> Void

    @State private var dragOrigins: [RideHUDWidgetID: CGPoint] = [:]
    @State private var scaleOrigins: [RideHUDWidgetID: Double] = [:]
    @State private var activeResizeHandleWidget: RideHUDWidgetID?

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                editableWidget(
                    .date,
                    in: proxy.size,
                    baseSize: RideHUDDashboardLayoutMetrics.baseSize(for: .date, in: proxy.size)
                ) {
                    // HUDFADE03A: align the full-width date text to its canvas-center side.
                    let dateEdge = HUDMetricAlignment(
                        normalizedCenterX: layout.layout(for: .date).normalizedX
                    )
                    let dateAlignment: Alignment = dateEdge == .leading ? .leading : .trailing
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(Self.dateFormatter.string(from: context.date))
                            .font(.system(
                                size: RideHUDDashboardLayoutMetrics.fontSize(for: .date, in: proxy.size),
                                weight: .bold,
                                design: .rounded
                            ).italic())
                            .monospacedDigit()
                            .multilineTextAlignment(dateEdge == .leading ? .leading : .trailing)
                            .accessibilityIdentifier("shotguide.ride.hud.date.text")
                            .frame(maxWidth: .infinity, alignment: dateAlignment)
                    }
                }
                editableWidget(
                    .altitude,
                    in: proxy.size,
                    baseSize: RideHUDDashboardLayoutMetrics.baseSize(for: .altitude, in: proxy.size)
                ) {
                    dashboardMetric("Altitude", value: altitudeValue, unit: measurementSystem.altitudeUnit, widget: .altitude, canvasSize: proxy.size)
                }
                editableWidget(
                    .grade,
                    in: proxy.size,
                    baseSize: RideHUDDashboardLayoutMetrics.baseSize(for: .grade, in: proxy.size)
                ) {
                    dashboardMetric("Grade", value: gradeValue, unit: "%", widget: .grade, canvasSize: proxy.size)
                }
                editableWidget(
                    .acceleration,
                    in: proxy.size,
                    baseSize: RideHUDDashboardLayoutMetrics.baseSize(for: .acceleration, in: proxy.size)
                ) {
                    dashboardMetric(
                        "Acceleration",
                        value: String(format: "%.2f", levelMonitor.userAccelerationG),
                        unit: "G",
                        widget: .acceleration,
                        canvasSize: proxy.size
                    )
                }
                editableWidget(
                    .distance,
                    in: proxy.size,
                    baseSize: RideHUDDashboardLayoutMetrics.baseSize(for: .distance, in: proxy.size)
                ) {
                    dashboardMetric("Total Distance", value: distanceValue, unit: measurementSystem.distanceUnit, widget: .distance, canvasSize: proxy.size)
                }
                editableWidget(
                    .pace,
                    in: proxy.size,
                    baseSize: RideHUDDashboardLayoutMetrics.baseSize(for: .pace, in: proxy.size)
                ) {
                    dashboardMetric("Pace", value: paceValue, unit: "/\(measurementSystem.distanceUnit)", widget: .pace, canvasSize: proxy.size)
                }
                editableWidget(
                    .map,
                    in: proxy.size,
                    baseSize: RideHUDDashboardLayoutMetrics.baseSize(for: .map, in: proxy.size)
                ) {
                    RideMapCard(
                        location: RacingHUDMapStyle.mapLocation(location, telemetry: telemetry),
                        track: track,
                        forceRadar: forceMapRadar,
                        placement: RideHUDDashboardLayoutMetrics.mapPlacement(
                            layout: layout.exportLayout(style: .dashboard, opacity: opacity), in: proxy.size),
                        layoutAccessibilityValue: isEditing ? dashboardMapPositionAccessibilityValue : nil,
                        orientation: layout.mapOrientation
                    )
                }
                RideHUDMapCompassButton(orientation: layout.mapOrientation) {
                    layout.mapOrientation = layout.mapOrientation == .northUp ? .courseUp : .northUp
                    onLayoutChanged()
                }
                .position(mapCompassCenter(in: proxy.size))
                .zIndex(2)
            }
            .coordinateSpace(name: Self.canvasCoordinateSpace)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.85), radius: 4)
        .opacity(opacity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.ride.hud")
        .accessibilityLabel("Dashboard HUD")
        .accessibilityValue(locationStatus)
    }

    @ViewBuilder
    private func editableWidget<Content: View>(
        _ widget: RideHUDWidgetID,
        in size: CGSize,
        baseSize: CGSize,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let widgetLayout = layout.layout(for: widget)
        let scale = widgetLayout.scale
        ZStack {
            content()
                .frame(width: baseSize.width, height: baseSize.height)
                .allowsHitTesting(false)
            Color.clear
                .contentShape(Rectangle())
                .onLongPressGesture(minimumDuration: 0.45) {
                    onBeginEditing(widget)
                }
                .onTapGesture {
                    if isEditing { onSelectionChanged(widget) }
                }
                .simultaneousGesture(widgetDragGesture(for: widget, in: size, baseSize: baseSize))
                .simultaneousGesture(widgetMagnificationGesture(for: widget))
                .accessibilityHidden(true)
            if isEditing && selectedWidget == widget {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(.yellow, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                    .allowsHitTesting(false)
                Circle()
                    .fill(.yellow)
                    .frame(width: 24, height: 24)
                    .overlay(Circle().stroke(.black.opacity(0.65), lineWidth: 1))
                    .contentShape(Circle())
                    .gesture(widgetResizeHandleGesture(for: widget, baseSize: baseSize))
                    .accessibilityIdentifier("shotguide.ride.hud.widget.\(widget.rawValue).resizeHandle")
                    .accessibilityLabel("Resize \(widget.title)")
                    .accessibilityHint("Drag to resize")
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(4)
            }
        }
        .frame(width: baseSize.width, height: baseSize.height)
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.ride.hud.widget.\(widget.rawValue)")
        .accessibilityLabel(widget.title)
        .accessibilityValue(widgetAccessibilityValue(for: widget))
        .accessibilityHint(isEditing
            ? Text("Drag to move. Pinch to resize.")
            : Text("Touch and hold to edit the HUD."))
        .accessibilityAction(named: Text("Edit Widget")) {
            onBeginEditing(widget)
        }
        .accessibilityAction(named: Text("Move Left")) {
            moveWidget(widget, byX: -0.04, y: 0, in: size, baseSize: baseSize)
        }
        .accessibilityAction(named: Text("Move Right")) {
            moveWidget(widget, byX: 0.04, y: 0, in: size, baseSize: baseSize)
        }
        .accessibilityAction(named: Text("Move Up")) {
            moveWidget(widget, byX: 0, y: -0.04, in: size, baseSize: baseSize)
        }
        .accessibilityAction(named: Text("Move Down")) {
            moveWidget(widget, byX: 0, y: 0.04, in: size, baseSize: baseSize)
        }
        .accessibilityAdjustableAction { direction in
            resizeWidget(widget, direction: direction, in: size, baseSize: baseSize)
        }
        .scaleEffect(scale)
        // MAPHUD1001: the wider map must not cover telemetry text.
        .zIndex(isEditing && selectedWidget == widget ? 1 : (widget == .map ? -1 : 0))
        .position(widgetCenter(for: widget, in: size, baseSize: baseSize))
    }

    private func mapCompassCenter(in size: CGSize) -> CGPoint {
        let baseSize = RideHUDDashboardLayoutMetrics.baseSize(for: .map, in: size)
        let map = layout.layout(for: .map)
        let center = widgetCenter(for: .map, in: size, baseSize: baseSize)
        let width = baseSize.width * CGFloat(map.scale)
        let height = baseSize.height * CGFloat(map.scale)
        // The edit resize handle keeps its own upper corner.
        let inset: CGFloat = isEditing && selectedWidget == .map ? 60 : 28
        return CGPoint(x: center.x + width / 2 - min(inset, width / 2),
                       y: center.y - height / 2 + min(28, height / 2))
    }

    private func widgetAccessibilityValue(for widget: RideHUDWidgetID) -> String {
        let value = layout.layout(for: widget)
        return "Position \(value.normalizedX.formatted(.number.precision(.fractionLength(3)))), \(value.normalizedY.formatted(.number.precision(.fractionLength(3)))); Scale \(value.scale.formatted(.number.precision(.fractionLength(2))))"
    }

    private func moveWidget(
        _ widget: RideHUDWidgetID,
        byX deltaX: Double,
        y deltaY: Double,
        in size: CGSize,
        baseSize: CGSize
    ) {
        guard isEditing else { return }
        onSelectionChanged(widget)
        let limits = normalizedLimits(for: widget, in: size, baseSize: baseSize)
        var updated = layout.layout(for: widget)
        updated.normalizedX = min(
            max(updated.normalizedX + deltaX, limits.x.lowerBound),
            limits.x.upperBound
        )
        updated.normalizedY = min(
            max(updated.normalizedY + deltaY, limits.y.lowerBound),
            limits.y.upperBound
        )
        layout.set(updated, for: widget)
        recordCommittedInteraction(for: widget, action: "accessibility_move")
        onLayoutChanged()
    }

    private func resizeWidget(
        _ widget: RideHUDWidgetID,
        direction: AccessibilityAdjustmentDirection,
        in size: CGSize,
        baseSize: CGSize
    ) {
        guard isEditing else { return }
        let delta: Double
        switch direction {
        case .increment: delta = 0.1
        case .decrement: delta = -0.1
        @unknown default: return
        }
        onSelectionChanged(widget)
        var updated = layout.layout(for: widget)
        updated.scale = min(max(updated.scale + delta, 0.55), 1.6)
        layout.set(updated, for: widget)
        let limits = normalizedLimits(for: widget, in: size, baseSize: baseSize)
        updated.normalizedX = min(
            max(updated.normalizedX, limits.x.lowerBound),
            limits.x.upperBound
        )
        updated.normalizedY = min(
            max(updated.normalizedY, limits.y.lowerBound),
            limits.y.upperBound
        )
        layout.set(updated, for: widget)
        recordCommittedInteraction(for: widget, action: "accessibility_resize")
        onLayoutChanged()
    }

    private func widgetCenter(
        for widget: RideHUDWidgetID,
        in size: CGSize,
        baseSize: CGSize
    ) -> CGPoint {
        let value = layout.layout(for: widget)
        let halfWidth = baseSize.width * CGFloat(value.scale) / 2
        let halfHeight = baseSize.height * CGFloat(value.scale) / 2
        let textCenter = HUDWidgetBounds.center(
            normalizedCenter: CGPoint(x: value.normalizedX, y: value.normalizedY),
            widgetSize: CGSize(width: halfWidth * 2, height: halfHeight * 2), canvasSize: size)
        return CGPoint(
            x: widget == .map
                ? RideHUDDashboardLayoutMetrics.mapCenterX(
                    normalizedX: value.normalizedX,
                    mapWidth: halfWidth * 2, canvasWidth: size.width
                )
                : textCenter.x,
            y: widget == .map
                ? RideHUDDashboardLayoutMetrics.mapCenterY(normalizedY: value.normalizedY,
                    mapHeight: halfHeight * 2, canvasSize: size)
                : textCenter.y
        )
    }

    private func widgetDragGesture(
        for widget: RideHUDWidgetID,
        in size: CGSize,
        baseSize: CGSize
    ) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.canvasCoordinateSpace))
            .onChanged { value in
                guard isEditing,
                      activeResizeHandleWidget == nil,
                      size.width > 0,
                      size.height > 0 else { return }
                // MAPNEO1002: classify the initial grab once. A moving resize
                // handle can cross the start point without owning this drag.
                if dragOrigins[widget] == nil,
                   isResizeHandleStart(value.startLocation, for: widget, in: size, baseSize: baseSize) {
                    return
                }
                // A drag cancels the tap that would otherwise select this
                // widget, so requiring a prior selection made the natural
                // grab-and-move gesture do nothing. Claim the selection on
                // the first move instead; whichever gesture moves first owns
                // it, which keeps only one widget dragging at a time.
                if selectedWidget != widget {
                    onSelectionChanged(widget)
                }
                if dragOrigins[widget] == nil {
                    let current = layout.layout(for: widget)
                    dragOrigins[widget] = CGPoint(x: current.normalizedX, y: current.normalizedY)
                }
                guard let origin = dragOrigins[widget] else { return }
                let limits = normalizedLimits(for: widget, in: size, baseSize: baseSize)
                var updated = layout.layout(for: widget)
                updated.normalizedX = min(
                    max(origin.x + value.translation.width / size.width, limits.x.lowerBound),
                    limits.x.upperBound
                )
                updated.normalizedY = min(
                    max(origin.y + value.translation.height / size.height, limits.y.lowerBound),
                    limits.y.upperBound
                )
                layout.set(updated, for: widget)
            }
            .onEnded { _ in
                guard dragOrigins.removeValue(forKey: widget) != nil else { return }
                recordCommittedInteraction(for: widget, action: "drag")
                onLayoutChanged()
            }
    }

    private func widgetMagnificationGesture(for widget: RideHUDWidgetID) -> some Gesture {
        MagnificationGesture()
            .onChanged { value in
                guard isEditing,
                      activeResizeHandleWidget == nil else { return }
                // Same as the drag: a pinch never fires the tap that would
                // select the widget, so select it here instead of bailing.
                if selectedWidget != widget {
                    onSelectionChanged(widget)
                }
                if scaleOrigins[widget] == nil {
                    scaleOrigins[widget] = layout.layout(for: widget).scale
                }
                guard let origin = scaleOrigins[widget] else { return }
                var updated = layout.layout(for: widget)
                updated.scale = min(max(origin * Double(value), 0.55), 1.6)
                layout.set(updated, for: widget)
            }
            .onEnded { _ in
                guard scaleOrigins.removeValue(forKey: widget) != nil else { return }
                recordCommittedInteraction(for: widget, action: "pinch")
                onLayoutChanged()
            }
    }

    private func widgetResizeHandleGesture(
        for widget: RideHUDWidgetID,
        baseSize: CGSize
    ) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.canvasCoordinateSpace))
            .onChanged { value in
                guard isEditing, selectedWidget == widget else { return }
                activeResizeHandleWidget = widget
                if scaleOrigins[widget] == nil {
                    scaleOrigins[widget] = layout.layout(for: widget).scale
                }
                guard let origin = scaleOrigins[widget] else { return }
                let outwardDrag = max(value.translation.width, -value.translation.height)
                let denominator = max(baseSize.width, baseSize.height)
                var updated = layout.layout(for: widget)
                updated.scale = min(
                    max(origin + Double(outwardDrag / max(denominator, 1)), 0.55),
                    1.6
                )
                layout.set(updated, for: widget)
            }
            .onEnded { _ in
                guard scaleOrigins.removeValue(forKey: widget) != nil else {
                    activeResizeHandleWidget = nil
                    return
                }
                recordCommittedInteraction(for: widget, action: "resize_handle")
                activeResizeHandleWidget = nil
                onLayoutChanged()
            }
    }

    private func isResizeHandleStart(
        _ location: CGPoint,
        for widget: RideHUDWidgetID,
        in size: CGSize,
        baseSize: CGSize
    ) -> Bool {
        let value = layout.layout(for: widget)
        let scale = CGFloat(value.scale)
        let center = widgetCenter(for: widget, in: size, baseSize: baseSize)
        let handleCenter = CGPoint(
            x: center.x + (baseSize.width / 2 - 16) * scale,
            y: center.y - (baseSize.height / 2 - 16) * scale
        )
        let hitSize = max(44, 32 * scale)
        return CGRect(
            x: handleCenter.x - hitSize / 2,
            y: handleCenter.y - hitSize / 2,
            width: hitSize,
            height: hitSize
        ).contains(location)
    }

    private func recordCommittedInteraction(
        for widget: RideHUDWidgetID,
        action: String
    ) {
        let value = layout.layout(for: widget)
        CameraDiagnostics.shared.record("ride_hud_widget_changed", fields: [
            "action": action,
            "widget_id": widget.rawValue,
            "normalized_x": value.normalizedX.formatted(.number.precision(.fractionLength(4))),
            "normalized_y": value.normalizedY.formatted(.number.precision(.fractionLength(4))),
            "scale": value.scale.formatted(.number.precision(.fractionLength(4)))
        ])
    }

    private func normalizedLimits(
        for widget: RideHUDWidgetID,
        in size: CGSize,
        baseSize: CGSize
    ) -> (x: ClosedRange<Double>, y: ClosedRange<Double>) {
        let value = layout.layout(for: widget)
        let halfWidth = baseSize.width * CGFloat(value.scale) / 2
        let halfHeight = baseSize.height * CGFloat(value.scale) / 2
        let horizontalInset = widget == .map ? min(halfWidth, size.width / 2) : max(18, halfWidth + 6)
        let xLower = min(0.5, max(0, Double(horizontalInset / max(size.width, 1))))
        let xUpper = max(xLower, min(1, Double(size.width - horizontalInset) / Double(max(size.width, 1))))
        let yLower = min(0.5, max(0, Double(max(72, halfHeight + 6) / max(size.height, 1))))
        let yUpper = max(yLower, min(1, Double((size.height - max(170, halfHeight + 6)) / max(size.height, 1))))
        return (xLower...xUpper, widget == .map
            ? HUDMapFadeLayout.verticalCenterLimits(cardHeight: halfHeight * 2, canvasSize: size)
            : yLower...yUpper)
    }

    private var dashboardMapPositionAccessibilityValue: String {
        let map = layout.layout(for: .map)
        return "Position \(map.normalizedX.formatted(.number.precision(.fractionLength(3)))), \(map.normalizedY.formatted(.number.precision(.fractionLength(3))))"
    }

    @ViewBuilder
    private func dashboardMetric(
        _ title: String,
        value: String,
        unit: String,
        widget: RideHUDWidgetID,
        canvasSize: CGSize
    ) -> some View {
        let edge = HUDMetricAlignment(normalizedCenterX: layout.layout(for: widget).normalizedX)
        let alignment: HorizontalAlignment = edge == .leading ? .leading : .trailing
        VStack(alignment: alignment, spacing: 2) {
            Rectangle()
                .fill(Color(red: 0.04, green: 0.90, blue: 0.92))
                .frame(
                    width: canvasSize.width * 0.0923,
                    height: canvasSize.height * 0.00237
                )
                .accessibilityIdentifier("shotguide.ride.hud.\(widget.rawValue).accent")
                .accessibilityLabel("\(title) accent")
            Text(title)
                .font(.system(
                    size: RideHUDDashboardLayoutMetrics.fontSize(for: .title, in: canvasSize),
                    weight: .medium
                ))
                .foregroundStyle(.white.opacity(0.82))
                .accessibilityIdentifier("shotguide.ride.hud.\(widget.rawValue).title")
            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(
                        size: RideHUDDashboardLayoutMetrics.fontSize(for: .value, in: canvasSize),
                        weight: .bold,
                        design: .rounded
                    ).italic())
                    .monospacedDigit()
                    .minimumScaleFactor(0.55)
                    .lineLimit(1)
                Text(unit.uppercased())
                    .font(.system(
                        size: RideHUDDashboardLayoutMetrics.fontSize(for: .unit, in: canvasSize),
                        weight: .bold
                    ))
            }
        }
        .frame(maxWidth: .infinity, alignment: edge == .leading ? .leading : .trailing)
    }

    private var altitudeValue: String {
        telemetry?.altitudeMeters
            .map(measurementSystem.altitude(fromMeters:))
            .map { String(format: "%.0f", $0) } ?? "--"
    }

    private var gradeValue: String {
        telemetry?.gradePercent.map { String(format: "%.0f", $0) } ?? "--"
    }

    private var distanceValue: String {
        String(format: "%.2f", measurementSystem.distance(fromMeters: telemetry?.distanceMeters ?? 0))
    }

    private var paceValue: String {
        guard let speed = telemetry?.speedMetersPerSecond,
              let pace = measurementSystem.paceSecondsPerUnit(fromMetersPerSecond: speed) else { return "--" }
        let seconds = Int(pace.rounded())
        return String(format: "%d'%02d\"", seconds / 60, seconds % 60)
    }

    private var locationStatus: String {
        RideHUDLocationStatus.text(
            authorization: authorization,
            horizontalAccuracy: telemetry?.horizontalAccuracy,
            isFullAccuracy: location?.isFullAccuracy
        )
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "yyyy/MM/dd\nHH:mm:ss"
        return formatter
    }()
}

private enum RideHUDLocationStatus {
    static func text(
        authorization: CLAuthorizationStatus,
        horizontalAccuracy: Double?,
        isFullAccuracy: Bool?
    ) -> String {
        switch authorization {
        case .notDetermined:
            return "Waiting for Location Permission"
        case .denied, .restricted:
            return "Location Permission Required"
        case .authorizedAlways, .authorizedWhenInUse:
            guard let horizontalAccuracy else { return "Waiting for GPS" }
            let accuracy = String(format: "%.0f", max(0, horizontalAccuracy))
            return isFullAccuracy == true ? "GPS ±\(accuracy)m" : "Approximate GPS ±\(accuracy)m"
        @unknown default:
            return "GPS Status Unavailable"
        }
    }
}

private struct RideMapCard: View {
    let location: RideLocationSnapshot?
    let track: [RideCoordinate]
    let forceRadar: Bool
    let placement: HUDMapFadeLayout.Placement
    let layoutAccessibilityValue: String?
    let orientation: RideHUDMapOrientation

    var body: some View {
        RacingHUDMapSurface(
            location: location,
            track: track,
            forceRadar: forceRadar,
            layoutAccessibilityValue: layoutAccessibilityValue,
            placement: placement,
            orientation: orientation
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
