import AVFoundation
import AVKit
import SwiftUI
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
            ZStack {
                Color.black.ignoresSafeArea()

                Group {
                    if camera.settings.mode == .dualAspect {
                        DualAspectPreview(
                            sensorDriver: camera.sensorDriver,
                            gridEnabled: camera.settings.gridEnabled,
                            configuration: camera.dualAspectPreviewConfiguration,
                            onConfigurationChanged: camera.updateDualAspectPreviewConfiguration
                        )
                    } else if camera.settings.mode.usesMultiCamSession {
                        MultiCamPreview(
                            session: camera.dualPreviewSession,
                            graphGeneration: camera.dualPreviewGeneration,
                            rotationAngle: camera.videoRotationAngle,
                            configuration: camera.dualPreviewConfiguration,
                            onActivePaneChanged: camera.setDualActivePane,
                            onConfigurationChanged: camera.updateDualPreviewConfiguration,
                            onFocusRequested: { pane, point in
                                camera.focusAndExpose(at: point, pane: pane)
                            }
                        )
                    } else if let lut = camera.activePreviewLUT {
                        LUTCameraPreview(
                            sensorDriver: camera.sensorDriver,
                            item: lut,
                            intensity: camera.lutIntensity
                        )
                    } else {
                        CameraPreview(
                            session: camera.previewSession,
                            mirrored: camera.settings.position == .front && camera.settings.mirrorFrontCamera,
                            rotationAngle: camera.videoRotationAngle
                        )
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
                        guard !camera.settings.mode.usesMultiCamSession else { return }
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
                    gridEnabled: camera.settings.mode.usesMultiCamSession || camera.settings.mode == .dualAspect
                        ? false : camera.settings.gridEnabled,
                    levelEnabled: camera.settings.mode.usesMultiCamSession || camera.settings.mode == .dualAspect
                        ? false : camera.settings.levelEnabled,
                    monitor: camera.levelMonitor
                )
                .ignoresSafeArea()

                if !camera.settings.mode.usesMultiCamSession,
                   camera.settings.histogramEnabled
                    || camera.settings.zebraEnabled
                    || camera.settings.focusPeakingEnabled {
                    CameraAnalysisOverlay(
                        sensorDriver: camera.sensorDriver,
                        histogramEnabled: camera.settings.histogramEnabled,
                        zebraEnabled: camera.settings.zebraEnabled,
                        focusPeakingEnabled: camera.settings.focusPeakingEnabled
                    )
                    .ignoresSafeArea()
                }

                if camera.settings.mode == .cinematic {
                    CinematicSubjectOverlay(
                        subjects: camera.cinematicSubjects,
                        onSelect: camera.focusCinematicSubject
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
                    recentThumbnail: camera.recentThumbnail.map(Image.init(uiImage:)),
                    onCapture: camera.capture,
                    onFlipCamera: camera.flipCamera,
                    onRecentCapture: { showingRecentCapture = true },
                    onPauseRecording: camera.toggleRecordingPause,
                    onPhotoDuringRecording: camera.capturePhotoDuringRecording,
                    onBurst: { camera.captureBurst() },
                    onQuickTake: camera.startQuickTake,
                    onDiagnostics: camera.exportDiagnostics,
                    onLUT: { showingLUTPicker = true },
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
                diagnosticsStatusOverlay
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
        .alert("ShotGuide", isPresented: errorPresented) {
            Button("진단 로그 저장") { camera.exportDiagnostics() }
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

    private var diagnosticsSharePresented: Binding<Bool> {
        Binding(
            get: { camera.diagnosticsShareURL != nil },
            set: { if !$0 { camera.dismissDiagnosticsShare() } }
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
                detail: "기기 카메라와 관리 정책 상태를 확인하세요.",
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
                        Button("사진으로 돌아가기", action: onReturnToPhoto)
                            .buttonStyle(.borderedProminent)
                    }
                    if let onRetry {
                        Button("다시 시도", action: onRetry)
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
    let onSelect: (Int) -> Void

    var body: some View {
        GeometryReader { proxy in
            ForEach(subjects) { subject in
                let rect = CGRect(
                    x: subject.bounds.minX * proxy.size.width,
                    y: subject.bounds.minY * proxy.size.height,
                    width: subject.bounds.width * proxy.size.width,
                    height: subject.bounds.height * proxy.size.height
                )
                Button {
                    onSelect(subject.objectID)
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
                .accessibilityLabel("시네마틱 피사체")
                .accessibilityValue(subject.isFixedFocus ? "고정 초점" : subject.focusMode)
                .accessibilityHint("이 피사체를 강하게 추적합니다")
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
                            .accessibilityLabel("\(item.name) LUT")
                            .accessibilityValue(selectedIdentifier == item.id ? "선택됨" : "")
                        }
                    }
                    .padding(.horizontal, 18)
                }

                VStack(spacing: 8) {
                    HStack {
                        Text("강도")
                        Spacer()
                        Text("\(Int(intensity * 100))%")
                            .monospacedDigit()
                    }
                    Slider(value: $intensity, in: 0...1, step: 0.05)
                        .tint(.yellow)
                }
                .padding(.horizontal, 20)

                Text("원본은 항상 보존되고 사진에는 LUT 파생본이 별도로 저장됩니다. Apple Log 공식 LUT은 재배포하지 않으며 보유한 .cube 파일을 가져올 수 있습니다.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 20)

                Spacer()
            }
            .padding(.top, 20)
            .navigationTitle("LUT")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("가져오기") { importing = true }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") { dismiss() }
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
            .accessibilityLabel("전면과 후면 화면 교환")
            Button(action: onToggleMask) {
                Image(systemName: mask == .circle ? "circle.fill" : "rectangle.roundedtop.fill")
                    .frame(width: 32, height: 30)
            }
            .disabled(selected != .pictureInPicture)
            .accessibilityLabel(mask == .circle ? "PiP 둥근 사각형" : "PiP 원형")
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
        case .pictureInPicture: "화면 속 화면"
        case .speaker: "메인과 보조 화면"
        case .equalSplit: "동일 비율 분할"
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
                    Text(script.isEmpty ? "탭하여 텔레프롬프터 대본을 입력하세요." : script)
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
                        .accessibilityLabel("텔레프롬프터 설정")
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
                Section("대본") {
                    TextEditor(text: $script)
                        .frame(minHeight: 220)
                }
                Section("표시") {
                    LabeledContent("글자 크기", value: "\(Int(fontSize))")
                    Slider(value: $fontSize, in: 20...60, step: 1)
                    LabeledContent("스크롤 속도", value: "\(Int(speed))")
                    Slider(value: $speed, in: 12...100, step: 1)
                    LabeledContent("배경 투명도", value: "\(Int(opacity * 100))%")
                    Slider(value: $opacity, in: 0.35...1, step: 0.05)
                }
            }
            .navigationTitle("Creator")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") { dismiss() }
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

private struct DiagnosticsShareFallbackView: View {
    let url: URL
    let onDismiss: () -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 44))
                Text("iCloud Drive 직접 업로드를 사용할 수 없습니다.")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text("아래 버튼으로 진단 로그를 iCloud Drive 또는 원하는 위치에 저장할 수 있습니다.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                ShareLink(item: url) {
                    Label("진단 로그 공유", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                Spacer()
            }
            .padding(24)
            .navigationTitle("진단 로그")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("닫기", action: onDismiss)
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

#Preview {
    GuideEditorView()
}
