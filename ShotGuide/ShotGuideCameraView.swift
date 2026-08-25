import AVFoundation
import AVKit
import SwiftUI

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
            ZStack {
                Color.black.ignoresSafeArea()

                CameraPreview(
                    session: camera.previewSession,
                    mirrored: camera.settings.position == .front && camera.settings.mirrorFrontCamera
                )
                    .ignoresSafeArea()
                    .onCameraCaptureEvent(
                        isEnabled: camera.accessState == .ready && !camera.isBusy,
                        defaultSoundDisabled: false
                    ) { event in
                        await cameraCaptureEvent(event)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        let normalized = CGPoint(
                            x: min(max(location.x / max(proxy.size.width, 1), 0), 1),
                            y: min(max(location.y / max(proxy.size.height, 1), 0), 1)
                        )
                        focusPoint = location
                        camera.focusAndExpose(at: normalized)
                        Task {
                            try? await Task.sleep(for: .seconds(1))
                            await MainActor.run { focusPoint = nil }
                        }
                    }

                CameraLevelFramingOverlay(
                    gridEnabled: camera.settings.gridEnabled,
                    levelEnabled: camera.settings.levelEnabled,
                    monitor: camera.levelMonitor
                )
                .ignoresSafeArea()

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
                    recentThumbnail: camera.recentThumbnail.map(Image.init(uiImage:)),
                    onCapture: camera.capture,
                    onFlipCamera: camera.flipCamera,
                    onRecentCapture: { showingRecentCapture = true },
                    onPauseRecording: camera.toggleRecordingPause,
                    onPhotoDuringRecording: camera.capturePhotoDuringRecording,
                    onBurst: { camera.captureBurst() },
                    onQuickTake: camera.startQuickTake,
                    // ShotGuide guides/editing/quality surfaces stay available in
                    // the data model, but are intentionally hidden in camera parity.
                    onAdvancedSettings: {},
                    onGuides: {},
                    onEdit: {}
                )
                .frame(width: proxy.size.width, height: proxy.size.height)
                .ignoresSafeArea(edges: .bottom)

                captureStatusOverlay
                cameraAccessOverlay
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
        .sheet(isPresented: $showingRecentCapture, onDismiss: camera.resumePreview) {
            RecentCaptureView(result: camera.recentResult, thumbnail: camera.recentThumbnail)
        }
        .alert("ShotGuide", isPresented: errorPresented) {
            Button("확인", role: .cancel) { camera.lastError = nil }
        } message: {
            Text(camera.lastError ?? "")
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

    @ViewBuilder
    private var captureStatusOverlay: some View {
        if let countdown = camera.countdown {
            Text("\(countdown)")
                .font(.system(size: 76, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.6), radius: 8)
                .accessibilityLabel("\(countdown) seconds")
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

    @ViewBuilder
    private var cameraAccessOverlay: some View {
        switch camera.accessState {
        case .ready:
            EmptyView()
        case .checking:
            cameraStatusView(
                symbol: "camera",
                title: "카메라 확인 중",
                detail: "카메라 접근 상태를 확인하고 있습니다."
            )
        case .restricted:
            cameraStatusView(
                symbol: "lock.shield",
                title: "관리 정책으로 카메라가 제한됨",
                detail: "MDM 관리자에게 com.taption.shotguide를 allowedCameraRestrictionBundleIDs에 추가하도록 요청하세요."
            )
        case .denied:
            cameraStatusView(
                symbol: "camera.fill.badge.xmark",
                title: "카메라 권한이 꺼져 있음",
                detail: "설정의 개인정보 보호 및 보안 > 카메라에서 ShotGuide를 허용하세요."
            )
        case .unavailable:
            cameraStatusView(
                symbol: "camera.fill.badge.xmark",
                title: "카메라를 사용할 수 없음",
                detail: "기기 카메라와 관리 정책 상태를 확인하세요."
            )
        }
    }

    private func cameraStatusView(symbol: String, title: String, detail: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 42, weight: .semibold))
            Text(title)
                .font(.headline)
            Text(detail)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.8))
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

    var body: some View {
        VStack(spacing: 12) {
            Spacer()
            HStack(spacing: 10) {
                Image(systemName: progress.direction < 0 ? "arrow.left" : "arrow.right")
                Text(isCapturing ? "Move iPhone continuously" : "Tap the shutter, then move iPhone continuously")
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
}

private struct RecentCaptureView: View {
    @Environment(\.dismiss) private var dismiss

    let result: CaptureResult?
    let thumbnail: UIImage?

    var body: some View {
        NavigationStack {
            Group {
                if result?.kind == .video, let url = result?.fileURL {
                    VideoPlayer(player: AVPlayer(url: url))
                } else if let thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFit()
                } else {
                    ContentUnavailableView("최근 촬영 없음", systemImage: "photo.on.rectangle")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black)
            .navigationTitle("최근 촬영")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("완료") { dismiss() }
                }
            }
        }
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

#Preview {
    GuideEditorView()
}
