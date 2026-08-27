import AVFoundation
import AVKit
import enum CameraCore.MultiCameraRole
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
    @State private var showingCaptureFolderPicker = false
    @AppStorage("shotguide.creator.script") private var creatorScript = ""
    @AppStorage("shotguide.creator.fontSize") private var creatorFontSize = 30.0
    @AppStorage("shotguide.creator.speed") private var creatorSpeed = 38.0
    @AppStorage("shotguide.creator.opacity") private var creatorOpacity = 0.82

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
                            previewPlan: camera.multiPhotoPreviewPlan,
                            isFrontPreviewRefreshing: camera.isMultiPhotoFrontPreviewRefreshing,
                            onPreviewError: camera.reportMultiPhotoPreviewError
                        )
                        .id(camera.multiPhotoPreviewGeneration)
                        .padding(.top, multiPhotoPreviewTop)
                        .padding(.bottom, multiPhotoPreviewBottom)
                    } else if camera.activeCaptureGraph == .dualAspect {
                        DualAspectPreview(
                            sensorDriver: camera.dualAspectPreviewSensorDriver,
                            secondarySensorDriver: camera.dualAspectPreviewSecondarySensorDriver,
                            gridEnabled: camera.settings.gridEnabled,
                            configuration: camera.dualAspectPreviewConfiguration,
                            onConfigurationChanged: camera.updateDualAspectPreviewConfiguration
                        )
                        .overlay(alignment: .top) {
                            if !camera.dualAspectLensOptions.isEmpty {
                                DualAspectLensPickerBar(
                                    options: camera.dualAspectLensOptions,
                                    configuration: camera.dualAspectPreviewConfiguration.lensConfiguration,
                                    onSelect: camera.setDualAspectLens
                                )
                                .padding(.top, 86)
                            }
                        }
                    } else if camera.activeCaptureGraph == .multiCam {
                        MultiCamPreview(
                            session: camera.dualPreviewSession,
                            graphGeneration: camera.dualPreviewGeneration,
                            rotationAngle: camera.videoRotationAngle,
                            configuration: camera.dualPreviewConfiguration,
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
                                intensity: camera.lutIntensity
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

                if camera.settings.frontScreenLightEnabled,
                   camera.settings.position == .front || camera.settings.mode.usesMultiCamSession {
                    Rectangle()
                        .strokeBorder(.white.opacity(0.94), lineWidth: 24)
                        .ignoresSafeArea()
                        .blendMode(.screen)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }

                CameraLevelFramingOverlay(
                    gridEnabled: camera.settings.mode.usesMultiCamSession
                        || camera.settings.mode == .dualAspect
                        || camera.settings.mode == .multiPhoto
                        ? false : camera.settings.gridEnabled,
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
                        onToggleMask: camera.toggleDualPreviewMask
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, 156)
                    .padding(.horizontal, 18)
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
                        script: creatorScript,
                        fontSize: creatorFontSize,
                        speed: creatorSpeed,
                        opacity: creatorOpacity,
                        isRecording: camera.isRecording,
                        onEdit: { showingCreatorSettings = true }
                    )
                    .padding(.horizontal, 32)
                    .padding(.vertical, 230)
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
                    recentThumbnail: camera.recentThumbnail.map(Image.init(uiImage:)),
                    recentResult: camera.recentResult,
                    isCaptureDisabled: (camera.settings.mode == .dualAspect
                        && !camera.dualAspectLensCaptureEnabled)
                        || (camera.settings.mode == .multiPhoto
                            && !camera.multiPhotoCaptureEnabled),
                    onCapture: camera.capture,
                    onFlipCamera: camera.flipCamera,
                    onRecentCapture: openPhotoLibrary,
                    onPauseRecording: camera.toggleRecordingPause,
                    onPhotoDuringRecording: camera.capturePhotoDuringRecording,
                    onBurst: { camera.captureBurst() },
                    onQuickTake: camera.startQuickTake,
                    onDiagnostics: camera.exportDiagnostics,
                    onLUT: { showingLUTPicker = true },
                    captureStorageLabel: camera.captureTakeStorageSelection.displayName,
                    captureStorageIsExternal: camera.captureTakeStorageSelection.isExternal,
                    onChooseCaptureStorage: { showingCaptureFolderPicker = true },
                    onResetCaptureStorage: camera.resetCaptureTakeFolder,
                    // ShotGuide guides/editing/quality surfaces stay available in
                    // the data model, but are intentionally hidden in camera parity.
                    onAdvancedSettings: {},
                    onGuides: {},
                    onEdit: {},
                    orientationLock: camera.orientationLock,
                    onOrientationLockChanged: camera.setOrientationLock
                )
                .frame(width: proxy.size.width, height: proxy.size.height)
                .ignoresSafeArea(edges: .bottom)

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
                camera.stop()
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
            if camera.settings.mode == .multiPhoto {
                MultiPhotoRoleLUTPickerView(
                    items: camera.availableLUTs,
                    selection: camera.multiPhotoLUTIdentifier,
                    onSelect: camera.selectMultiPhotoLUT,
                    intensity: $camera.lutIntensity,
                    onImport: camera.importLUT
                )
            } else {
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
        }
        .alert("ShotGuide", isPresented: errorPresented) {
            Button(cameraUIString("camera.alert.saveDiagnostics")) { camera.exportDiagnostics() }
            Button(cameraUIString("camera.alert.ok"), role: .cancel) { camera.lastError = nil }
        } message: {
            Text(camera.lastError ?? "")
        }
        .fileImporter(
            isPresented: $showingCaptureFolderPicker,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            camera.selectCaptureTakeFolder(url)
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
        await MainActor.run { camera.capture() }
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
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(items) { item in
                            Button {
                                selectedIdentifier = item.id
                            } label: {
                                VStack(spacing: 9) {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(previewGradient(for: item))
                                        .frame(width: 112, height: 112)
                                        .overlay {
                                            if selectedIdentifier == item.id {
                                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                    .stroke(.yellow, lineWidth: 3)
                                            }
                                        }
                                    Text(item.name)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                }
                            }
                            .accessibilityLabel("\(item.name) \(cameraUIString("camera.lut.label"))")
                            .accessibilityValue(selectedIdentifier == item.id ? cameraUIString("camera.value.selected") : "")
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

    private func previewGradient(for item: CameraLUTItem) -> LinearGradient {
        switch item.id {
        case "shotguide-warm":
            LinearGradient(colors: [.orange, .pink, .brown], startPoint: .topLeading, endPoint: .bottomTrailing)
        case "shotguide-cool":
            LinearGradient(colors: [.cyan, .blue, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
        case "shotguide-contrast":
            LinearGradient(colors: [.white, .gray, .black], startPoint: .topLeading, endPoint: .bottomTrailing)
        default:
            LinearGradient(colors: [.red, .green, .blue], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

private struct MultiPhotoRoleLUTPickerView: View {
    @Environment(\.dismiss) private var dismiss
    let items: [CameraLUTItem]
    let selection: (MultiCameraRole) -> String
    let onSelect: (String, MultiCameraRole) -> Void
    @Binding var intensity: Double
    let onImport: (URL) -> Void
    @State private var importing = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(MultiCameraRole.allCases, id: \.self) { role in
                        HStack {
                            Text(roleTitle(role))
                            Spacer()
                            Menu(lutName(selection(role))) {
                                ForEach(items) { item in
                                    Button(item.name) { onSelect(item.id, role) }
                                }
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityValue(lutName(selection(role)))
                    }
                } header: {
                    Text(cameraUIString("camera.multiPhoto.lutByCamera"))
                } footer: {
                    Text(cameraUIString("camera.multiPhoto.lutOriginalNotice"))
                }

                Section(cameraUIString("camera.lut.intensity")) {
                    HStack {
                        Slider(value: $intensity, in: 0...1, step: 0.05)
                            .tint(.yellow)
                        Text("\(Int(intensity * 100))%")
                            .monospacedDigit()
                    }
                }
            }
            .navigationTitle(cameraUIString("camera.lut.title"))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(cameraUIString("camera.action.import")) { importing = true }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(cameraUIString("camera.action.done")) { dismiss() }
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

    private func lutName(_ identifier: String) -> String {
        items.first(where: { $0.id == identifier })?.name ?? identifier
    }

    private func roleTitle(_ role: MultiCameraRole) -> String {
        switch role {
        case .backUltraWide: cameraUIString("camera.multiPhoto.role.ultraWide")
        case .backWide: cameraUIString("camera.multiPhoto.role.wide")
        case .backTelephoto: cameraUIString("camera.multiPhoto.role.telephoto")
        case .front: cameraUIString("camera.multiPhoto.role.front")
        }
    }
}

private struct DualPreviewLayoutBar: View {
    let selected: MultiCamPreviewLayoutMode
    let mask: MultiCamPreviewMask
    let onSelect: (MultiCamPreviewLayoutMode) -> Void
    let onSwap: () -> Void
    let onToggleMask: () -> Void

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
    let script: String
    let fontSize: Double
    let speed: Double
    let opacity: Double
    let isRecording: Bool
    let onEdit: () -> Void
    @State private var startedAt = Date()

    var body: some View {
        GeometryReader { proxy in
            TimelineView(.animation(minimumInterval: 1 / 30)) { timeline in
                let elapsed = max(0, timeline.date.timeIntervalSince(startedAt))
                let travel = isRecording ? elapsed * speed : 0
                ZStack(alignment: .topTrailing) {
                    Color.black.opacity(opacity * 0.58)
                    Text(script.isEmpty ? cameraUIString("camera.creator.prompt") : script)
                        .font(.system(size: fontSize, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(24)
                        .offset(y: isRecording ? proxy.size.height - travel : 0)
                    if !isRecording {
                        Button(action: onEdit) {
                            Image(systemName: "text.badge.plus")
                                .padding(12)
                        }
                        .accessibilityLabel(cameraUIString("camera.creator.settings"))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
        .allowsHitTesting(!isRecording)
        .onChange(of: isRecording) { _, recording in
            if recording { startedAt = Date() }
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
                ToolbarItem(placement: .confirmationAction) {
                    Button(cameraUIString("camera.action.done")) { dismiss() }
                }
            }
        }
    }
}

private struct CameraLevelFramingOverlay: View {
    let gridEnabled: Bool
    let levelEnabled: Bool
    @ObservedObject var monitor: CameraLevelMonitor

    var body: some View {
        CameraFramingOverlay(
            gridEnabled: gridEnabled,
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
    let configuration: DualAspectLensConfiguration
    let onSelect: (String, DualAspectPreviewPane) -> Void

    var body: some View {
        HStack(spacing: 10) {
            picker(
                title: cameraUIString("camera.dualAspect.vertical"),
                selectedID: configuration.verticalLensID,
                pane: .vertical
            )
            picker(
                title: cameraUIString("camera.dualAspect.horizontal"),
                selectedID: configuration.horizontalLensID,
                pane: .horizontal
            )
        }
        .padding(8)
        .background(.black.opacity(0.62), in: Capsule())
    }

    private func picker(
        title: String,
        selectedID: String?,
        pane: DualAspectPreviewPane
    ) -> some View {
        Menu {
            ForEach(options) { lens in
                Button {
                    onSelect(lens.id, pane)
                } label: {
                    Label(lens.localizedName, systemImage: lens.id == selectedID ? "checkmark" : "camera")
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(title)
                Text(options.first(where: { $0.id == selectedID })?.title
                    ?? cameraUIString("camera.value.select"))
                    .fontWeight(.semibold)
            }
            .font(.caption)
            .foregroundStyle(.white)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(.white.opacity(0.16), in: Capsule())
        }
        .accessibilityLabel("\(title) \(cameraUIString("camera.dualAspect.rearLens"))")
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

    override func didMoveToWindow() {
        super.didMoveToWindow()
        reportOrientation()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        reportOrientation()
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
