import AVFoundation
import AVKit
import enum CameraCore.MultiCameraRole
import CoreImage
import CoreLocation
import MapKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// ShotGuide's camera surface. Framing guides and camera aids are preview-only;
/// captured photo and movie resources come directly from AVFoundation.
struct GuideEditorView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var camera = CameraCaptureController()
    private let store: GuideStore

    @State private var document: GuideDocument
    @State private var showingEditor = false
    @State private var showingGuides = false
    @State private var showingRecentCapture = false
    @State private var showingAdvancedSettings = false
    @State private var controlsExpanded = false
    @State private var focusPoint: CGPoint?
    @State private var showingCreatorSettings = false
    @State private var showingLUTPicker = false
    @State private var showingResourceStatus = false
    @State private var isRideHUDEditing = false
    @State private var rideHUDDragOrigin: CGPoint?
    @State private var rideHUDScaleOrigin: Double?
    @State private var isWaveformEditing = false
    @AppStorage("shotguide.creator.script") private var creatorScript = ""
    @AppStorage("shotguide.creator.fontSize") private var creatorFontSize = 30.0
    @AppStorage("shotguide.creator.speed") private var creatorSpeed = 38.0
    @AppStorage("shotguide.creator.opacity") private var creatorOpacity = 0.82
    @AppStorage("camera.rideHUD.normalizedX") private var rideHUDNormalizedX = 0.70
    @AppStorage("camera.rideHUD.normalizedY") private var rideHUDNormalizedY = 0.40
    @AppStorage("camera.rideHUD.scale") private var rideHUDScale = 1.0
    @AppStorage("camera.rideHUD.opacity") private var rideHUDOpacity = 1.0
    @AppStorage("camera.waveform.normalizedX") private var waveformNormalizedX = 0.5
    @AppStorage("camera.waveform.normalizedY") private var waveformNormalizedY = 0.72
    @AppStorage("camera.waveform.scale") private var waveformScale = 1.0

    init() {
        let store = UserDefaultsGuideStore()
        self.store = store
        _document = State(initialValue: (try? store.load().first) ?? GuideDocument(name: "Guide 01"))
        _controlsExpanded = State(
            initialValue: ProcessInfo.processInfo.arguments.contains("-ShotGuideControlsExpanded")
        )
    }

    var body: some View {
        GeometryReader { proxy in
            let portraitLayout = proxy.size.height >= proxy.size.width
            let multiPhotoPreviewTop = proxy.safeAreaInsets.top + (portraitLayout ? 126 : 82)
            let multiPhotoPreviewBottom = proxy.safeAreaInsets.bottom + (portraitLayout ? 138 : 104)
            let multiPhotoLayoutBarTop = proxy.safeAreaInsets.top + (portraitLayout ? 74 : 32)
            ZStack {
                Color.black.ignoresSafeArea()

                SceneOrientationReader { orientation in
                    camera.updateInterfaceOrientation(orientation)
                }
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

                Group {
                    if camera.activeCaptureGraph == .multiPhoto {
                        MultiPhotoPreview(
                            service: camera.multiPhotoCaptureService,
                            roles: camera.multiPhotoRoles,
                            layout: camera.multiPhotoPreviewLayout,
                            thumbnails: camera.multiPhotoThumbnails,
                            appliedPhotoDimensions: camera.multiPhotoAppliedPhotoDimensions,
                            previewPlan: camera.multiPhotoPreviewPlan,
                            isFrontPreviewRefreshing: camera.isMultiPhotoFrontPreviewRefreshing,
                            selectedRoles: camera.selectedMultiPhotoRoles,
                            focusStates: camera.multiPhotoFocusStates,
                            gridPreset: camera.settings.gridPreset,
                            videoRotationAngle: camera.videoRotationAngle,
                            onToggleSelection: camera.toggleMultiPhotoRole,
                            onFocus: camera.focusMultiPhotoRole,
                            onToggleFocusExposureLock: camera.toggleMultiPhotoFocusExposureLock,
                            onPreviewError: camera.reportMultiPhotoPreviewError
                        )
                        .padding(.top, multiPhotoPreviewTop)
                        .padding(.bottom, multiPhotoPreviewBottom)
                    } else if camera.activeCaptureGraph == .dualAspect {
                        DualAspectPreview(
                            sensorDriver: camera.dualAspectPreviewSensorDriver,
                            secondarySensorDriver: camera.dualAspectPreviewSecondarySensorDriver,
                            gridPreset: camera.settings.gridPreset,
                            rotationAngle: camera.videoRotationAngle,
                            configuration: camera.dualAspectPreviewConfiguration,
                            onConfigurationChanged: camera.updateDualAspectPreviewConfiguration
                        )
                        .overlay(alignment: .top) {
                            if !camera.dualAspectLensOptions.isEmpty {
                                DualAspectLensPickerBar(
                                    options: camera.dualAspectLensOptions,
                                    verticalVideoOptions: camera.dualAspectVideoOptions(for: .vertical),
                                    horizontalVideoOptions: camera.dualAspectVideoOptions(for: .horizontal),
                                    configuration: camera.dualAspectPreviewConfiguration.lensConfiguration,
                                    previewConfiguration: camera.dualAspectPreviewConfiguration,
                                    onSelect: camera.setDualAspectLens,
                                    onSelectResolution: camera.setDualAspectResolution,
                                    onSelectFrameRate: camera.setDualAspectFrameRate
                                )
                                .padding(.top, 86)
                            }
                        }
                    } else if camera.activeCaptureGraph == .multiCam {
                        MultiCamPreview(
                            session: camera.dualPreviewSession,
                            graphGeneration: camera.dualPreviewGeneration,
                            rotationAngle: camera.videoRotationAngle,
                            configuration: camera.dualPreviewConfiguration.applyingGridPreset(camera.settings.gridPreset),
                            frontSensorDriver: camera.dualFrontSensorDriver,
                            backSensorDriver: camera.dualBackSensorDriver,
                            lutItem: camera.activeDualPreviewLUT,
                            lutIntensity: camera.lutIntensity,
                            onActivePaneChanged: camera.setDualActivePane,
                            onConfigurationChanged: camera.updateDualPreviewConfiguration,
                            onFocusRequested: { pane, point in
                                camera.focusAndExpose(at: point, pane: pane)
                            }
                        )
                    } else if camera.activeCaptureGraph == .single {
                        if let lut = camera.activePreviewLUT {
                            LUTCameraPreview(
                                sensorDriver: camera.sensorDriver,
                                item: lut,
                                intensity: camera.lutIntensity,
                                onRendererFailure: { camera.selectLUT("identity") }
                            )
                        } else {
                            CameraPreview(
                                session: camera.previewSession,
                                mirrored: camera.settings.position == .front && camera.settings.mirrorFrontCamera,
                                rotationAngle: camera.videoRotationAngle,
                                coordinateConverter: camera.previewCoordinateConverter
                            )
                        }
                    } else {
                        Color.black
                    }
                }
                    .ignoresSafeArea()
                    .onCameraCaptureEvent(
                        isEnabled: camera.accessState == .ready && !camera.isBusy,
                        defaultSoundDisabled: false
                    ) { event in
                        await cameraCaptureEvent(event)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        guard !camera.settings.mode.usesMultiCamSession,
                              camera.settings.mode != .multiPhoto else { return }
                        guard let devicePoint = camera.previewCoordinateConverter
                            .captureDevicePoint(fromLayerPoint: location) else { return }
                        focusPoint = location
                        camera.focusAndExpose(atDevicePoint: devicePoint)
                        Task {
                            try? await Task.sleep(for: .seconds(1))
                            await MainActor.run { focusPoint = nil }
                        }
                    }

                if camera.settings.frontScreenLightEnabled
                    && (camera.settings.position == .front || camera.settings.mode.usesMultiCamSession) {
                    Rectangle()
                        .strokeBorder(.white.opacity(0.94), lineWidth: 24)
                        .ignoresSafeArea()
                        .blendMode(.screen)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }

                CameraLevelFramingOverlay(
                    gridPreset: camera.settings.mode.usesMultiCamSession
                        || camera.settings.mode == .dualAspect
                        || camera.settings.mode == .multiPhoto
                        ? .off : camera.settings.gridPreset,
                    levelEnabled: camera.settings.mode.usesMultiCamSession
                        || camera.settings.mode == .dualAspect
                        || camera.settings.mode == .multiPhoto
                        ? false : camera.settings.levelEnabled,
                    monitor: camera.levelMonitor
                )
                .ignoresSafeArea()

                if !camera.settings.mode.usesMultiCamSession,
                   camera.settings.mode != .multiPhoto,
                   camera.settings.histogramEnabled
                    || camera.settings.zebraEnabled
                    || camera.settings.focusPeakingEnabled
                    || camera.settings.waveformEnabled
                    || camera.settings.rgbParadeEnabled
                    || camera.settings.vectorscopeEnabled {
                    CameraAnalysisOverlay(
                        sensorDriver: camera.sensorDriver,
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
                        subjects: camera.cinematicSubjects,
                        coordinateConverter: camera.previewCoordinateConverter,
                        onSelect: camera.focusCinematicSubject
                    )
                    .ignoresSafeArea()
                }

                if camera.settings.mode == .pano {
                    PanoramaGuideOverlay(
                        isCapturing: camera.isPanoramaCapturing,
                        progress: camera.panoramaProgress,
                        onToggleDirection: camera.togglePanoramaDirection
                    )
                    .ignoresSafeArea()
                }

                if camera.settings.mode.usesMultiCamSession {
                    DualPreviewLayoutBar(
                        selected: camera.dualPreviewConfiguration.mode,
                        mask: camera.dualPreviewConfiguration.pipMask ?? .roundedRectangle,
                        onSelect: camera.setDualPreviewMode,
                        onSwap: camera.flipCamera,
                        onToggleMask: camera.toggleDualPreviewMask,
                        rideHUDEnabled: camera.settings.rideHUDEnabled,
                        isRideHUDEditing: isRideHUDEditing,
                        onToggleRideHUD: { setRideHUDEnabled(!camera.settings.rideHUDEnabled) },
                        onToggleRideHUDEditing: {
                            guard camera.settings.rideHUDEnabled else { return }
                            isRideHUDEditing.toggle()
                        },
                        onSetRideHUDOpacity: setRideHUDOpacity
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, 156)
                    .padding(.horizontal, 18)
                }

                if camera.settings.mode == .dualCapture,
                   camera.settings.rideHUDEnabled {
                    GeometryReader { hudProxy in
                        let width = rideHUDWidth(in: hudProxy.size)
                        RideTelemetryHUD(
                            location: camera.rideLocation,
                            track: camera.rideTrack,
                            authorization: camera.rideLocationAuthorization,
                            motionMonitor: camera.levelMonitor,
                            width: width,
                            opacity: rideHUDOpacity
                        )
                        .position(rideHUDCenter(in: hudProxy.size, width: width))
                        .overlay {
                            if isRideHUDEditing {
                                RoundedRectangle(cornerRadius: 15, style: .continuous)
                                    .stroke(.yellow, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                                    .frame(width: width)
                                    .overlay(alignment: .topLeading) {
                                        Label("HUD 조정", systemImage: "hand.draw")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.black)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 4)
                                            .background(.yellow, in: Capsule())
                                            .offset(x: 8, y: -14)
                                    }
                            }
                        }
                        .simultaneousGesture(rideHUDDragGesture(in: hudProxy.size))
                        .simultaneousGesture(rideHUDMagnificationGesture(in: hudProxy.size))
                        .allowsHitTesting(isRideHUDEditing)
                        .accessibilityHint(isRideHUDEditing ? "드래그로 이동하고 두 손가락으로 크기를 조절합니다." : "GPS HUD 메뉴에서 조정을 시작할 수 있습니다.")
                    }
                    .ignoresSafeArea()
                }

                if camera.settings.mode == .multiPhoto {
                    MultiPhotoPreviewLayoutBar(
                        selected: camera.multiPhotoPreviewLayout,
                        onSelect: camera.setMultiPhotoPreviewLayout,
                        canRefreshFrontPreview: camera.multiPhotoPreviewPlan?.canRefreshFrontPreview == true,
                        isFrontPreviewRefreshing: camera.isMultiPhotoFrontPreviewRefreshing,
                        onRefreshFrontPreview: camera.refreshMultiPhotoFrontPreview
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, multiPhotoLayoutBarTop)
                    .padding(.horizontal, 18)
                }

                if camera.settings.mode == .creator {
                    CreatorTeleprompterOverlay(
                        script: $creatorScript,
                        fontSize: creatorFontSize,
                        speed: creatorSpeed,
                        opacity: creatorOpacity,
                        isRecording: camera.isRecording
                    )
                    .padding(.horizontal, 32)
                    .padding(.vertical, 230)
                }

                if camera.settings.mode.requiresVideoRecording,
                   camera.settings.mode != .timeLapse,
                   camera.settings.includeAudio {
                    AudioWaveformPlacement(
                        normalizedX: $waveformNormalizedX,
                        normalizedY: $waveformNormalizedY,
                        scale: $waveformScale,
                        isEditing: isWaveformEditing
                    ) {
                        if camera.audioWaveforms.isEmpty {
                            CameraAudioWaveformOverlay(snapshots: [])
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        } else if camera.activeCaptureGraph == .multiCam {
                            MultiCamAudioWaveformOverlay(
                                snapshots: camera.audioWaveforms,
                                configuration: camera.dualPreviewConfiguration
                            )
                        } else if camera.activeCaptureGraph == .dualAspect {
                            DualAspectAudioWaveformOverlay(snapshots: camera.audioWaveforms)
                        } else {
                            CameraAudioWaveformOverlay(snapshots: camera.audioWaveforms)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        }
                    }
                }

                if let focusPoint {
                    FocusReticle()
                        .position(focusPoint)
                        .allowsHitTesting(false)
                }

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
                    outputIsPortrait: !camera.cameraOrientationState.interfaceOrientation.isLandscape,
                    recentThumbnail: camera.recentThumbnail.map(Image.init(uiImage:)),
                    recentResult: camera.recentResult,
                    isCaptureDisabled: camera.isBusy
                        || camera.isModeTransitioning
                        || (camera.settings.mode == .dualAspect
                        && !camera.dualAspectLensCaptureEnabled)
                        || (camera.settings.mode == .multiPhoto
                            && !camera.multiPhotoCaptureEnabled),
                    isCaptureReady: camera.accessState == .ready,
                    onCapture: camera.capture,
                    onFlipCamera: camera.flipCamera,
                    onRecentCapture: openPhotoLibrary,
                    onPauseRecording: camera.toggleRecordingPause,
                    onPhotoDuringRecording: camera.capturePhotoDuringRecording,
                    onBurst: { camera.captureBurst() },
                    onQuickTake: camera.startQuickTake,
                    onDiagnostics: camera.exportDiagnostics,
                    onLUT: { showingLUTPicker = true },
                    // ShotGuide guides/editing/quality surfaces stay available in
                    // the data model, but are intentionally hidden in camera parity.
                    onAdvancedSettings: { showingAdvancedSettings = true },
                    onGuides: {},
                    onEdit: { isWaveformEditing.toggle() },
                    orientationLock: camera.orientationLock,
                    onOrientationLockChanged: camera.setOrientationLock
                )
                .frame(width: proxy.size.width, height: proxy.size.height)
                .ignoresSafeArea(edges: .bottom)

                CameraResourceStatusOverlay(
                    health: camera.resourceHealth,
                    onTap: { showingResourceStatus = true }
                )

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
                    }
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
                        .accessibilityValue(camera.resourceAllocationPlanReadbackValue)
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

                captureStatusOverlay
                if camera.settings.mode == .dualAspect,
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
        }
        .background(.black)
        .onAppear(perform: camera.start)
        .onDisappear(perform: camera.stop)
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                camera.resumePreview()
            case .background:
                camera.suspendForBackground()
            default:
                break
            }
        }
        .fullScreenCover(isPresented: $showingRecentCapture, onDismiss: camera.resumePreview) {
            PhotoLibraryView()
        }
        .sheet(isPresented: diagnosticsSharePresented) {
            if let url = camera.diagnosticsShareURL {
                DiagnosticsShareFallbackView(url: url) {
                    camera.dismissDiagnosticsShare()
                }
            }
        }
        .sheet(isPresented: $showingCreatorSettings) {
            CreatorTeleprompterSettingsView(
                script: $creatorScript,
                fontSize: $creatorFontSize,
                speed: $creatorSpeed,
                opacity: $creatorOpacity
            )
        }
        .sheet(isPresented: $showingLUTPicker) {
            CameraLUTPickerView(
                items: camera.availableLUTs,
                selectedIdentifier: Binding(
                    get: { camera.selectedLUTIdentifier },
                    set: { camera.selectLUT($0) }
                ),
                intensity: $camera.lutIntensity,
                onImport: camera.importLUT
            )
        }
        .sheet(isPresented: $showingAdvancedSettings) {
            CameraAdvancedSettingsView(camera: camera)
        }
        .alert("ShotGuide", isPresented: errorPresented) {
            Button(cameraUIString("camera.alert.saveDiagnostics")) { camera.exportDiagnostics() }
            Button(cameraUIString("camera.alert.ok"), role: .cancel) { camera.lastError = nil }
        } message: {
            Text(camera.lastError ?? "")
        }
        .alert("스로틀링 경고", isPresented: thermalWarningPresented) {
            Button("확인", role: .cancel) { camera.dismissThermalWarning() }
        } message: {
            Text(camera.thermalWarningMessage ?? "")
        }
    }

    private var modeBinding: Binding<CameraMode> {
        Binding(
            get: { camera.settings.mode },
            set: { camera.setMode($0) }
        )
    }

    private var settingsBinding: Binding<CaptureSettings> {
        Binding(
            get: { camera.settings },
            set: { camera.applySettings($0) }
        )
    }

    private func setRideHUDEnabled(_ enabled: Bool) {
        var updated = camera.settings
        updated.rideHUDEnabled = enabled
        camera.applySettings(updated)
        if !enabled {
            isRideHUDEditing = false
        }
    }

    private func setRideHUDOpacity(_ opacity: Double) {
        rideHUDOpacity = min(max(opacity, 0.35), 1)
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
            Text(Self.durationFormatter.string(from: camera.recordingDuration) ?? "00:00")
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
        case .restricted:
            cameraStatusView(
                symbol: "lock.shield",
                title: cameraUIString("camera.access.state.restricted"),
                detail: cameraUIString("camera.access.detail.restricted")
            )
        case .denied:
            cameraStatusView(
                symbol: "camera.fill.badge.xmark",
                title: cameraUIString("camera.access.state.denied"),
                detail: cameraUIString("camera.access.detail.denied")
            )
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
        onRetry: (() -> Void)? = nil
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
            if onReturnToPhoto != nil || onRetry != nil {
                HStack(spacing: 10) {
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

private struct CinematicSubjectOverlay: View {
    let subjects: [CinematicSubject]
    let coordinateConverter: CameraPreviewCoordinateConverter
    let onSelect: (CinematicSubject) -> Void

    var body: some View {
        GeometryReader { proxy in
            ForEach(subjects) { subject in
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
    @Environment(\.dismiss) private var dismiss
    let items: [CameraLUTItem]
    @Binding var selectedIdentifier: String
    @Binding var intensity: Double
    let onImport: (URL) -> Void
    @State private var importing = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 10) {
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
                                            if selectedIdentifier == item.id {
                                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                    .stroke(.yellow, lineWidth: 3)
                                            }
                                        }
                                    Text(displayName(for: item))
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    if selectedIdentifier == item.id {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.yellow)
                                    }
                                }
                                .padding(10)
                                .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(displayName(for: item)) \(cameraUIString("camera.lut.label"))")
                            .accessibilityValue(selectedIdentifier == item.id ? cameraUIString("camera.value.selected") : "")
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
                }
                .padding(.horizontal, 20)

                Text(cameraUIString("camera.lut.disclaimer"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 20)

                Spacer()
            }
            .padding(.top, 20)
            .navigationTitle(cameraUIString("camera.lut.title"))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(cameraUIString("camera.action.import")) { importing = true }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(cameraUIString("camera.action.done")) { dismiss() }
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

private struct DualPreviewLayoutBar: View {
    let selected: MultiCamPreviewLayoutMode
    let mask: MultiCamPreviewMask
    let onSelect: (MultiCamPreviewLayoutMode) -> Void
    let onSwap: () -> Void
    let onToggleMask: () -> Void
    let rideHUDEnabled: Bool
    let isRideHUDEditing: Bool
    let onToggleRideHUD: () -> Void
    let onToggleRideHUDEditing: () -> Void
    let onSetRideHUDOpacity: (Double) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(MultiCamPreviewLayoutMode.allCases, id: \.self) { mode in
                Button {
                    onSelect(mode)
                } label: {
                    Image(systemName: symbol(for: mode))
                        .frame(width: 32, height: 30)
                        .background(selected == mode ? .white.opacity(0.28) : .clear, in: Capsule())
                }
                .accessibilityLabel(label(for: mode))
            }
            Divider()
                .frame(height: 20)
                .overlay(.white.opacity(0.35))
            Button(action: onSwap) {
                Image(systemName: "arrow.triangle.2.circlepath.camera")
                    .frame(width: 32, height: 30)
            }
            .accessibilityLabel(cameraUIString("camera.dual.swap"))
            Button(action: onToggleMask) {
                Image(systemName: mask == .circle ? "circle.fill" : "rectangle.roundedtop.fill")
                    .frame(width: 32, height: 30)
            }
            .disabled(selected != .pictureInPicture)
            .accessibilityLabel(mask == .circle
                ? cameraUIString("camera.dual.maskCircle")
                : cameraUIString("camera.dual.maskRounded"))
            Menu {
                Button(action: onToggleRideHUD) {
                    Label(
                        rideHUDEnabled ? "GPS HUD 끄기" : "GPS HUD 켜기",
                        systemImage: rideHUDEnabled ? "map.fill" : "map"
                    )
                }
                Button(action: onToggleRideHUDEditing) {
                    Label(
                        isRideHUDEditing ? "HUD 조정 완료" : "HUD 조정",
                        systemImage: isRideHUDEditing ? "checkmark" : "arrow.up.left.and.arrow.down.right"
                    )
                }
                .disabled(!rideHUDEnabled)
                if rideHUDEnabled {
                    Section("투명도") {
                        ForEach([0.45, 0.65, 0.8, 1.0], id: \.self) { opacity in
                            Button {
                                onSetRideHUDOpacity(opacity)
                            } label: {
                                Label(
                                    "\(Int(opacity * 100))%",
                                    systemImage: abs(opacity - 1) < 0.01 ? "circle.fill" : "circle"
                                )
                            }
                        }
                    }
                }
            } label: {
                Image(systemName: rideHUDEnabled ? "map.fill" : "map")
                    .frame(width: 32, height: 30)
            }
            .accessibilityLabel("GPS HUD")
            .accessibilityValue(rideHUDEnabled ? "켜짐" : "꺼짐")
            .accessibilityIdentifier("shotguide.ride.hud.menu")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .foregroundStyle(.white)
        .background(.black.opacity(0.52), in: Capsule())
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func symbol(for mode: MultiCamPreviewLayoutMode) -> String {
        switch mode {
        case .pictureInPicture: "pip"
        case .speaker: "rectangle.split.2x1"
        case .equalSplit: "rectangle.split.1x2"
        }
    }

    private func label(for mode: MultiCamPreviewLayoutMode) -> String {
        switch mode {
        case .pictureInPicture: cameraUIString("camera.dual.layout.pictureInPicture")
        case .speaker: cameraUIString("camera.dual.layout.speaker")
        case .equalSplit: cameraUIString("camera.dual.layout.equalSplit")
        }
    }
}

private struct CreatorTeleprompterOverlay: View {
    @Binding var script: String
    let fontSize: Double
    let speed: Double
    let opacity: Double
    let isRecording: Bool
    @State private var startedAt = Date()
    @FocusState private var editorFocused: Bool

    var body: some View {
        GeometryReader { proxy in
            TimelineView(.animation(minimumInterval: 1 / 30)) { timeline in
                let elapsed = max(0, timeline.date.timeIntervalSince(startedAt))
                let travel = isRecording ? elapsed * speed : 0
                ZStack(alignment: .topTrailing) {
                    Color.black.opacity(opacity * 0.58)
                    if isRecording {
                        Text(script.isEmpty ? cameraUIString("camera.creator.prompt") : script)
                            .font(.system(size: fontSize, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .padding(24)
                            .offset(y: proxy.size.height - travel)
                    } else {
                        ZStack(alignment: .topLeading) {
                            if script.isEmpty {
                                Text(cameraUIString("camera.creator.prompt"))
                                    .font(.system(size: fontSize, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.68))
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 24)
                                    .allowsHitTesting(false)
                            }
                            TextEditor(text: $script)
                                .font(.system(size: fontSize, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white)
                                .scrollContentBackground(.hidden)
                                .padding(16)
                                .focused($editorFocused)
                                .accessibilityLabel(cameraUIString("camera.creator.script"))
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { editorFocused = true }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
        .allowsHitTesting(!isRecording)
        .onChange(of: isRecording) { _, recording in
            if recording {
                editorFocused = false
                startedAt = Date()
            }
        }
        .accessibilityElement(children: .contain)
    }
}

private struct CreatorTeleprompterSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var script: String
    @Binding var fontSize: Double
    @Binding var speed: Double
    @Binding var opacity: Double
    @State private var importingPrompt = false
    @State private var promptImportError: String?

    var body: some View {
        NavigationStack {
            Form {
                Section(cameraUIString("camera.creator.script")) {
                    TextEditor(text: $script)
                        .frame(minHeight: 220)
                }
                Section(cameraUIString("camera.creator.display")) {
                    LabeledContent(cameraUIString("camera.creator.fontSize"), value: "\(Int(fontSize))")
                    Slider(value: $fontSize, in: 20...60, step: 1)
                    LabeledContent(cameraUIString("camera.creator.scrollSpeed"), value: "\(Int(speed))")
                    Slider(value: $speed, in: 12...100, step: 1)
                    LabeledContent(cameraUIString("camera.creator.backgroundOpacity"), value: "\(Int(opacity * 100))%")
                    Slider(value: $opacity, in: 0.35...1, step: 0.05)
                }
            }
            .navigationTitle(cameraUIString("camera.mode.creator"))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(cameraUIString("camera.action.import")) {
                        importingPrompt = true
                    }
                    .accessibilityIdentifier("shotguide.creator.prompt.import")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(cameraUIString("camera.action.done")) { dismiss() }
                }
            }
        }
        .fileImporter(
            isPresented: $importingPrompt,
            allowedContentTypes: [
                .plainText,
                UTType(filenameExtension: "md") ?? .plainText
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
            let text: String?
            if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
                text = String(data: data, encoding: .utf16)
            } else {
                text = String(data: data, encoding: .utf8)
                    ?? String(data: data, encoding: .utf16)
            }
            guard let text else { throw PromptImportError.invalidEncoding }
            script = text
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
        } catch let error as PromptImportError {
            promptImportError = error.localizedDescription
        } catch {
            promptImportError = error.localizedDescription
        }
    }

    private enum PromptImportError: LocalizedError {
        case tooLarge
        case invalidEncoding

        var errorDescription: String? {
            switch self {
            case .tooLarge: return "프롬프트 파일은 1MiB 이하만 가져올 수 있습니다."
            case .invalidEncoding: return "UTF-8 또는 UTF-16 텍스트 파일만 가져올 수 있습니다."
            }
        }
    }
}

private struct CameraLevelFramingOverlay: View {
    let gridPreset: CameraGridPreset
    let levelEnabled: Bool
    @ObservedObject var monitor: CameraLevelMonitor

    var body: some View {
        CameraFramingOverlay(
            gridPreset: gridPreset,
            levelEnabled: levelEnabled && monitor.isAvailable,
            levelAngle: monitor.angle
        )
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

private struct PanoramaGuideOverlay: View {
    let isCapturing: Bool
    let progress: PanoramaCaptureProgress
    let onToggleDirection: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Spacer()
            HStack(spacing: 10) {
                Button(action: onToggleDirection) {
                    Image(systemName: progress.direction < 0 ? "arrow.left" : "arrow.right")
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .disabled(isCapturing)
                Text(statusText)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            ProgressView(value: progress.fraction)
                .tint(.yellow)
                .frame(width: 230)
            Spacer()
        }
        .padding(.bottom, 170)
        .shadow(color: .black.opacity(0.8), radius: 3)
        .accessibilityElement(children: .combine)
    }

    private var statusText: String {
        guard isCapturing else { return cameraUIString("camera.pano.startHint") }
        if progress.isMovingWrongDirection { return cameraUIString("camera.pano.wrongDirection") }
        if progress.isMovingTooFast { return cameraUIString("camera.pano.tooFast") }
        if progress.isOffLevel { return cameraUIString("camera.pano.keepLevel") }
        return cameraUIString("camera.pano.move")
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

private struct CameraAdvancedSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var camera: CameraCaptureController
    @State private var showingDeleteConfirmation = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Capture") {
                    Toggle("Save to Photos", isOn: settingBinding(\.saveToPhotos))
                    Toggle("Mirror Front Camera", isOn: settingBinding(\.mirrorFrontCamera))
                    Toggle("Automatic Macro", isOn: settingBinding(\.autoMacroEnabled))
                        .disabled(!camera.capability.supportsAutoMacro)
                    Toggle("Record Audio", isOn: settingBinding(\.includeAudio))
                        .disabled(!camera.capability.supportsAudio)
                    Toggle("위치 태그", isOn: settingBinding(\.locationTaggingEnabled))
                    Text(camera.locationTaggingStatus)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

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
                    Toggle("Automatic Adjustment", isOn: processingBinding(\.automaticAdjustment))
                    Toggle("HDR-like Tone", isOn: processingBinding(\.hdrLikeTone))
                    Toggle("Low-light Recovery", isOn: processingBinding(\.lowLightRecovery))
                    Toggle("Portrait Depth", isOn: processingBinding(\.portraitDepth))
                } header: {
                    Text("ShotGuide Processing")
                } footer: {
                    Text("ShotGuide processing uses public on-device APIs and does not claim Apple Camera algorithm parity.")
                }

                Section {
                    Toggle("Collect Local Test Samples", isOn: qualityLabBinding)
                    if let exportURL = camera.qualityLabExportURL() {
                        ShareLink(item: exportURL) {
                            Label("Export Test Samples", systemImage: "square.and.arrow.up")
                        }
                        Button("Delete All Test Samples", role: .destructive) {
                            showingDeleteConfirmation = true
                        }
                    }
                } header: {
                    Text("Quality Lab")
                } footer: {
                    Text("Off by default. When enabled, original and processed test frames plus metadata stay on this iPhone until you export or delete them.")
                }

                Section {
                    LabeledContent("RAW", value: supported(camera.capability.supportsRAW))
                    LabeledContent("ProRes", value: supported(camera.capability.supportsProRes))
                    LabeledContent("Cinematic", value: supported(camera.capability.supportsCinematic))
                    LabeledContent("Spatial Video", value: supported(camera.capability.supportsSpatialVideo))
                    LabeledContent("Camera Control", value: supported(camera.capability.supportsCameraControls))
                } header: {
                    Text("Capability")
                } footer: {
                    Text("Unsupported modes are hidden. Framing guides appear only in the preview and are never composited into saved media.")
                }
            }
            .navigationTitle("Camera Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog(
                "Delete all local quality samples?",
                isPresented: $showingDeleteConfirmation,
                titleVisibility: .visible
            ) {
                Button("Delete All", role: .destructive) { camera.deleteAllQualitySamples() }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private var qualityLabBinding: Binding<Bool> {
        Binding(
            get: { camera.qualityLabEnabled },
            set: { camera.setQualityLabEnabled($0) }
        )
    }

    private func settingBinding<Value>(_ keyPath: WritableKeyPath<CaptureSettings, Value>) -> Binding<Value> {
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

private struct DualAspectLensPickerBar: View {
    let options: [CameraLens]
    let verticalVideoOptions: [DualCaptureVideoOption]
    let horizontalVideoOptions: [DualCaptureVideoOption]
    let configuration: DualAspectLensConfiguration
    let previewConfiguration: DualAspectPreviewConfiguration
    let onSelect: (String, DualAspectPreviewPane) -> Void
    let onSelectResolution: (CaptureVideoResolution, DualAspectPreviewPane) -> Void
    let onSelectFrameRate: (Double, DualAspectPreviewPane) -> Void

    var body: some View {
        HStack(spacing: 10) {
            picker(
                title: cameraUIString("camera.dualAspect.vertical"),
                selectedID: configuration.verticalLensID,
                pane: .vertical,
                videoOptions: verticalVideoOptions
            )
            picker(
                title: cameraUIString("camera.dualAspect.horizontal"),
                selectedID: configuration.horizontalLensID,
                pane: .horizontal,
                videoOptions: horizontalVideoOptions
            )
        }
        .padding(8)
        .background(.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func picker(
        title: String,
        selectedID: String?,
        pane: DualAspectPreviewPane,
        videoOptions: [DualCaptureVideoOption]
    ) -> some View {
        VStack(spacing: 5) {
            Menu {
                ForEach(options) { lens in
                    Button {
                        onSelect(lens.id, pane)
                    } label: {
                        Label(lens.localizedName, systemImage: lens.id == selectedID ? "checkmark" : "camera")
                    }
                }
            } label: {
                menuLabel(
                    title: title,
                    value: options.first(where: { $0.id == selectedID })?.title
                        ?? cameraUIString("camera.value.select")
                )
            }

            Menu {
                ForEach(
                    CaptureVideoResolution.sortedUnique(videoOptions.map(\.resolution)),
                    id: \.self
                ) { resolution in
                    Button(resolution.displayLabel(portrait: pane == .vertical)) {
                        onSelectResolution(resolution, pane)
                    }
                }
            } label: {
                menuLabel(
                    title: "해상도",
                    value: previewConfiguration.resolution(for: pane)
                        .displayLabel(portrait: pane == .vertical)
                )
            }

            Menu {
                ForEach(frameRates(for: pane, options: videoOptions), id: \.self) { frameRate in
                    Button("\(Int(frameRate)) fps") {
                        onSelectFrameRate(frameRate, pane)
                    }
                }
            } label: {
                menuLabel(
                    title: "FPS",
                    value: "\(Int(previewConfiguration.frameRate(for: pane)))"
                )
            }
        }
        .accessibilityLabel("\(title) \(cameraUIString("camera.dualAspect.rearLens"))")
    }

    private func menuLabel(title: String, value: String) -> some View {
        HStack(spacing: 4) {
            Text(title)
            Text(value).fontWeight(.semibold)
        }
        .font(.caption2)
        .foregroundStyle(.white)
        .lineLimit(1)
        .minimumScaleFactor(0.65)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity)
        .background(.white.opacity(0.16), in: Capsule())
    }

    private func frameRates(
        for pane: DualAspectPreviewPane,
        options: [DualCaptureVideoOption]
    ) -> [Double] {
        let resolution = previewConfiguration.resolution(for: pane)
        return Array(Set(options.filter { $0.resolution == resolution }.map(\.frameRate))).sorted()
    }
}

private struct RideTelemetryHUD: View {
    let location: RideLocationSnapshot?
    let track: [RideCoordinate]
    let authorization: CLAuthorizationStatus
    @ObservedObject var motionMonitor: CameraLevelMonitor
    let width: CGFloat
    let opacity: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            RideMapCard(location: location, track: track, width: width - 18)

            HStack(spacing: 8) {
                RideTelemetryMetric(title: "속도", value: speedValue, unit: "km/h")
                RideTelemetryMetric(title: "고도", value: altitudeValue, unit: "m")
                RideTelemetryMetric(title: "가속도", value: accelerationValue, unit: "G")
            }

            Text(locationStatus)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.white.opacity(0.76))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(9)
        .frame(width: width)
        .background(.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .stroke(.white.opacity(0.18), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("shotguide.ride.hud")
        .accessibilityLabel("자전거 GPS HUD, (locationStatus)")
        .opacity(opacity)
    }

    private var speedValue: String {
        guard let speed = location?.speedKilometersPerHour else { return "--" }
        return String(format: "%.1f", speed)
    }

    private var altitudeValue: String {
        guard let altitude = location?.altitude else { return "--" }
        return String(format: "%.0f", altitude)
    }

    private var accelerationValue: String {
        guard motionMonitor.isAvailable else { return "--" }
        return String(format: "%.2f", motionMonitor.userAccelerationG)
    }

    private var locationStatus: String {
        switch authorization {
        case .notDetermined:
            return "GPS 권한 요청 대기"
        case .denied, .restricted:
            return "GPS 권한 필요"
        case .authorizedAlways, .authorizedWhenInUse:
            guard let location else { return "GPS 대기" }
            let accuracy = String(format: "%.0f", max(0, location.horizontalAccuracy))
            return location.isFullAccuracy ? "GPS ±\(accuracy)m" : "근사 GPS ±\(accuracy)m"
        @unknown default:
            return "GPS 상태 확인 불가"
        }
    }
}

private struct AudioWaveformPlacement<Content: View>: View {
    @Binding var normalizedX: Double
    @Binding var normalizedY: Double
    @Binding var scale: Double
    let isEditing: Bool
    let content: () -> Content

    @State private var dragOrigin: CGPoint?
    @State private var scaleOrigin: Double?

    init(
        normalizedX: Binding<Double>,
        normalizedY: Binding<Double>,
        scale: Binding<Double>,
        isEditing: Bool,
        @ViewBuilder content: @escaping () -> Content
    ) {
        _normalizedX = normalizedX
        _normalizedY = normalizedY
        _scale = scale
        self.isEditing = isEditing
        self.content = content
    }

    var body: some View {
        GeometryReader { proxy in
            let baseWidth = min(max(240, proxy.size.width - 36), 360)
            let baseHeight = min(max(150, proxy.size.height * 0.30), 260)
            let effectiveWidth = baseWidth * scale
            let effectiveHeight = baseHeight * scale
            let centerX = min(
                max(normalizedX * proxy.size.width, effectiveWidth / 2 + 18),
                proxy.size.width - effectiveWidth / 2 - 18
            )
            let centerY = min(
                max(normalizedY * proxy.size.height, effectiveHeight / 2 + 18),
                proxy.size.height - effectiveHeight / 2 - 18
            )

            ZStack {
                content()
                    .frame(width: baseWidth, height: baseHeight)
                    .scaleEffect(scale)

                if isEditing {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(.yellow, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                        .frame(width: effectiveWidth, height: effectiveHeight)
                        .overlay(alignment: .topLeading) {
                            Label("웨이브폼 조정", systemImage: "waveform")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(.yellow, in: Capsule())
                                .offset(y: -30)
                        }
                }
            }
            .position(x: centerX, y: centerY)
            .simultaneousGesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        guard isEditing, proxy.size.width > 0, proxy.size.height > 0 else { return }
                        if dragOrigin == nil {
                            dragOrigin = CGPoint(x: normalizedX, y: normalizedY)
                        }
                        guard let origin = dragOrigin else { return }
                        normalizedX = min(
                            max(origin.x + value.translation.width / proxy.size.width, 0.08),
                            0.92
                        )
                        normalizedY = min(
                            max(origin.y + value.translation.height / proxy.size.height, 0.08),
                            0.92
                        )
                    }
                    .onEnded { _ in
                        dragOrigin = nil
                        recordLayout()
                    }
            )
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { value in
                        guard isEditing else { return }
                        if scaleOrigin == nil {
                            scaleOrigin = scale
                        }
                        guard let origin = scaleOrigin else { return }
                        scale = min(max(origin * Double(value), 0.65), 1.6)
                    }
                    .onEnded { _ in
                        scaleOrigin = nil
                        recordLayout()
                    }
            )
            .allowsHitTesting(isEditing)
        }
        .ignoresSafeArea()
    }

    private func recordLayout() {
        CameraDiagnostics.shared.record("audio_waveform_layout_changed", fields: [
            "orientation": UIDevice.current.orientation.rawValue.description,
            "normalized_x": normalizedX.formatted(.number.precision(.fractionLength(3))),
            "normalized_y": normalizedY.formatted(.number.precision(.fractionLength(3))),
            "scale": scale.formatted(.number.precision(.fractionLength(2)))
        ])
    }
}

private struct RideTelemetryMetric: View {
    let title: String
    let value: String
    let unit: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.68))
            HStack(alignment: .lastTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(unit)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.68))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct RideMapCard: View {
    let location: RideLocationSnapshot?
    let track: [RideCoordinate]
    let width: CGFloat

    @State private var position: MapCameraPosition = .automatic

    var body: some View {
        ZStack {
            Map(position: $position, interactionModes: []) {
                if track.count > 1 {
                    MapPolyline(coordinates: track.map { $0.coordinate })
                        .stroke(.yellow, lineWidth: 3)
                }
                if let location {
                    Annotation("현재 위치", coordinate: location.coordinate) {
                        Circle()
                            .fill(.red)
                            .frame(width: 13, height: 13)
                            .overlay {
                                Circle().stroke(.white, lineWidth: 2)
                            }
                    }
                }
            }
            .mapStyle(.standard(elevation: .flat))

            if location == nil {
                Text("GPS 대기")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(.black.opacity(0.62), in: Capsule())
            }
        }
        .frame(maxWidth: .infinity, minHeight: 90, maxHeight: 200)
        .frame(height: max(90, min(200, width * 0.5)))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onAppear { updateCamera(for: location) }
        .onChange(of: location) { _, newLocation in
            updateCamera(for: newLocation)
        }
    }

    private func updateCamera(for location: RideLocationSnapshot?) {
        guard let location else { return }
        position = .region(
            MKCoordinateRegion(
                center: location.coordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.004, longitudeDelta: 0.004)
            )
        )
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

private struct CameraResourceStatusOverlay: View {
    let health: CameraResourceHealth
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            Label(health.statusTitle, systemImage: health.statusSymbolName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(.black.opacity(0.72), in: Capsule())
                .overlay {
                    Capsule()
                        .stroke(statusColor.opacity(0.9), lineWidth: 1.5)
                }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("shotguide.resource.status")
        .accessibilityLabel("기기 상태")
        .accessibilityValue(health.accessibilityValue)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .padding(.top, 12)
        .padding(.trailing, 16)
    }

    private var statusColor: Color {
        switch health.level {
        case .stable: .green
        case .attention: .yellow
        case .highLoad: .orange
        case .limiting, .critical: .red
        }
    }
}

private struct CameraResourceStatusPanel: View {
    let health: CameraResourceHealth
    let history: [CameraResourceHistorySample]
    let onDismiss: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section("현재 상태") {
                    LabeledContent("상태", value: health.statusTitle)
                    LabeledContent("열", value: health.thermalState)
                    LabeledContent("메모리", value: health.memoryPressure)
                    LabeledContent("적용 tier", value: health.tier)
                    LabeledContent("프레임 drop", value: String(health.droppedFrameCount))
                    LabeledContent("writer back-pressure", value: String(health.writerBackPressureCount))
                }

                Section("최근 5분") {
                    CameraResourceHistoryGraph(samples: history)
                        .frame(height: 110)
                        .accessibilityLabel("최근 5분 기기 상태 추세")
                        .accessibilityValue(
                            history.isEmpty ? "측정 대기" : "상태 샘플 (history.count)개"
                        )
                }
            }
            .navigationTitle("기기 상태")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("닫기", action: onDismiss)
                }
            }
        }
    }
}

private struct CameraResourceHistoryGraph: View {
    let samples: [CameraResourceHistorySample]

    var body: some View {
        GeometryReader { proxy in
            let points = samples.enumerated().map { index, sample in
                CGPoint(
                    x: samples.count <= 1
                        ? proxy.size.width / 2
                        : proxy.size.width * CGFloat(index) / CGFloat(samples.count - 1),
                    y: proxy.size.height * (1 - CGFloat(levelValue(sample.health.level)) / 4)
                )
            }
            ZStack {
                VStack(spacing: 0) {
                    ForEach(0..<5, id: \.self) { index in
                        Rectangle()
                            .fill(.secondary.opacity(0.18))
                            .frame(height: 1)
                        if index < 4 { Spacer() }
                    }
                }
                Path { path in
                    guard let first = points.first else { return }
                    path.move(to: first)
                    for point in points.dropFirst() { path.addLine(to: point) }
                }
                .stroke(.yellow, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
            }
        }
    }

    private func levelValue(_ level: CameraResourceHealthLevel) -> Int {
        switch level {
        case .stable: 0
        case .attention: 1
        case .highLoad: 2
        case .limiting: 3
        case .critical: 4
        }
    }
}

#Preview {
    GuideEditorView()
}
