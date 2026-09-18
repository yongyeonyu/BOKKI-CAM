import enum CameraCore.CameraMode
import enum CameraCore.CaptureOutputStoragePolicy
import enum CameraCore.MultiPhotoCompositionFOV
import CameraUI
import enum DualCameraEngine.DualEncoderTopology
import enum DualCameraEngine.VideoEncodingQualityFloor
import enum DualCameraEngine.VideoPerformancePolicy
import Foundation
import PhotosUI
import SwiftUI

private let cameraEnglishBundle: Bundle = {
    guard let path = Bundle.main.path(forResource: "en", ofType: "lproj"),
          let bundle = Bundle(path: path) else { return .main }
    return bundle
}()

func cameraUIString(_ key: String) -> String {
    cameraEnglishBundle.localizedString(forKey: key, value: key, table: nil)
}

extension CameraMode {
    var title: String {
        switch self {
        case .photo: cameraUIString("camera.mode.photo")
        case .portrait: cameraUIString("camera.mode.portrait")
        case .pano: cameraUIString("camera.mode.pano")
        case .spatialPhoto: cameraUIString("camera.mode.spatialPhoto")
        case .video: cameraUIString("camera.mode.video")
        case .cinematic: cameraUIString("camera.mode.cinematic")
        case .slowMotion: cameraUIString("camera.mode.slowMotion")
        case .timeLapse: cameraUIString("camera.mode.timeLapse")
        case .spatialVideo: cameraUIString("camera.mode.spatialVideo")
        case .dualCapture: "Multi Camera"
        case .multiPhoto: cameraUIString("camera.mode.multiPhoto")
        case .dualAspect: "Multi Camera"
        case .creator: cameraUIString("camera.mode.creator")
        }
    }

    var symbolName: String {
        switch self {
        case .photo, .portrait, .spatialPhoto: "camera"
        case .pano: "pano"
        case .video, .cinematic, .spatialVideo: "video"
        case .slowMotion: "slowmo"
        case .timeLapse: "timelapse"
        case .dualCapture: "rectangle.on.rectangle"
        case .multiPhoto: "square.grid.2x2"
        case .dualAspect: "rectangle.split.2x1"
        case .creator: "text.bubble"
        }
    }

    var usesVideoShutter: Bool {
        requiresVideoRecording
    }

    var controlTitle: String {
        switch self {
        case .photo: "Photo"
        case .portrait: "Portrait"
        case .pano: "Pano"
        case .spatialPhoto: "Spatial Photo"
        case .video: "Video"
        case .cinematic: "Cinematic"
        case .slowMotion: "Slo-mo"
        case .timeLapse: "Time-lapse"
        case .spatialVideo: "Spatial Video"
        case .dualCapture: "Multi Camera"
        case .multiPhoto: "Multi Photo"
        case .dualAspect: "Multi Camera"
        case .creator: "Creator"
        }
    }
}

extension CameraLens {
    var title: String {
        if isVirtualDevice { return cameraUIString("camera.lens.auto") }
        return "\(nativeZoomFactor.formatted(.number.precision(.fractionLength(nativeZoomFactor < 1 ? 1 : 0))))x"
    }

    var accessibilityTitle: String {
        switch kind {
        case .ultraWide: cameraUIString("camera.lens.ultraWide")
        case .telephoto: cameraUIString("camera.lens.telephoto")
        default: localizedName
        }
    }
}

extension ShotGuideCaptureSettings {
    var clampedZoom: Double { min(max(zoomFactor, 0.5), 10) }
    var clampedExposure: Double { min(max(Double(exposureBias), -2), 2) }

    var formatTitle: String {
        if mode.isPhotoMode {
            return switch photoCodec {
            case .heif: "HEIF"
            case .jpeg: "JPEG"
            case .raw: "RAW"
            }
        } else {
            let resolution = videoResolution.displayLabel(portrait: false)
            return "\(resolution) \(Int(frameRate))"
        }
    }
}

// MARK: - Camera controls

private struct ModePickerCenterPreferenceKey: PreferenceKey {
    static var defaultValue: [String: CGFloat] = [:]

    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

enum CameraSettingsUIStyle {
    static let sectionSpacing: CGFloat = 10
    static let rowSpacing: CGFloat = 6
    static let rowHorizontalPadding: CGFloat = 12
    static let rowVerticalPadding: CGFloat = 10
    static let rowMinimumHeight: CGFloat = 44
    static let cornerRadius: CGFloat = 12
    static let rowFont: Font = .caption.weight(.semibold)
    static let boundedPopoverMinimumHeight: CGFloat = 160
    static let boundedPopoverMaximumHeight: CGFloat = 420
}

enum ShotGuideCameraControlMetrics {
    static let multiCameraBottomControlsHeight: CGFloat = 152
}

private struct CameraPopoverButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.65 : 1)
    }
}

/// A menu body that stays inside the available camera surface and scrolls when
/// a device exposes more choices than can fit in the popover.
struct CameraBoundedScrollContent<Content: View>: View {
    let maxHeight: CGFloat
    let content: () -> Content

    init(
        maxHeight: CGFloat = CameraSettingsUIStyle.boundedPopoverMaximumHeight,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.maxHeight = maxHeight
        self.content = content
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 4) {
                content()
            }
            .buttonStyle(CameraPopoverButtonStyle())
            .padding(8)
        }
        .frame(maxHeight: maxHeight)
    }
}

/// Shared top layout menu for multi-input preview surfaces.
/// Callers provide the layout type and apply the resulting selection to their
/// preview controller, keeping the capture settings model unchanged.
struct CameraTopLayoutMenu<Layout: Hashable>: View {
    let title: String
    let selected: Layout
    let options: [Layout]
    let optionTitle: (Layout) -> String
    let optionSymbol: (Layout) -> String
    let optionIdentifier: (Layout) -> String
    let onSelect: (Layout) -> Void
    let accessibilityIdentifier: String
    let maxHeight: CGFloat
    let presetSelectionEnabled: Bool
    @State private var isPresented = false
    let customLayoutMenu: ((@escaping () -> Void) -> AnyView)?
    let additionalMenuContent: ((@escaping () -> Void) -> AnyView)?

    init(
        title: String,
        selected: Layout,
        options: [Layout],
        optionTitle: @escaping (Layout) -> String,
        optionSymbol: @escaping (Layout) -> String,
        optionIdentifier: @escaping (Layout) -> String = { String(describing: $0) },
        onSelect: @escaping (Layout) -> Void,
        accessibilityIdentifier: String,
        maxHeight: CGFloat = CameraSettingsUIStyle.boundedPopoverMaximumHeight,
        presetSelectionEnabled: Bool = true,
        customLayoutMenu: ((@escaping () -> Void) -> AnyView)? = nil,
        additionalMenuContent: ((@escaping () -> Void) -> AnyView)? = nil
    ) {
        self.title = title
        self.selected = selected
        self.options = options
        self.optionTitle = optionTitle
        self.optionSymbol = optionSymbol
        self.optionIdentifier = optionIdentifier
        self.onSelect = onSelect
        self.accessibilityIdentifier = accessibilityIdentifier
        self.maxHeight = maxHeight
        self.presetSelectionEnabled = presetSelectionEnabled
        self.customLayoutMenu = customLayoutMenu
        self.additionalMenuContent = additionalMenuContent
    }

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Label(optionTitle(selected), systemImage: optionSymbol(selected))
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .padding(.horizontal, 10)
                .frame(minHeight: CameraSettingsUIStyle.rowMinimumHeight)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .popover(
            isPresented: $isPresented,
            attachmentAnchor: .rect(.bounds),
            arrowEdge: .top
        ) {
            CameraBoundedScrollContent(maxHeight: maxHeight) {
                if let customLayoutMenu {
                    Text("Custom Layout")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.68))
                    customLayoutMenu { isPresented = false }
                    Divider()
                }
                ForEach(options, id: \.self) { option in
                    Button {
                        onSelect(option)
                        isPresented = false
                    } label: {
                        Label(
                            optionTitle(option),
                            systemImage: option == selected ? "checkmark" : optionSymbol(option)
                        )
                    }
                    .accessibilityAddTraits(option == selected ? .isSelected : [])
                    .accessibilityIdentifier(
                        "\(accessibilityIdentifier).option.\(optionIdentifier(option))"
                    )
                    .disabled(!presetSelectionEnabled)
                }
                if let additionalMenuContent {
                    additionalMenuContent { isPresented = false }
                        .disabled(!presetSelectionEnabled)
                }
            }
            .frame(minWidth: 220, maxWidth: 340)
            .foregroundStyle(.white)
            .background(
                Color.black.opacity(0.92),
                in: RoundedRectangle(cornerRadius: CameraSettingsUIStyle.cornerRadius, style: .continuous)
            )
            .presentationCompactAdaptation(.popover)
        }
        .accessibilityLabel(title)
        .accessibilityValue(optionTitle(selected))
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

/// iOS 26-inspired controls for the live ShotGuide camera surface.
///
/// The view only mutates bindings and calls closures. It does not own an
/// AVCaptureSession, so a capture service can serialize session changes on its
/// own queue and remain independent of this UI.
struct CameraControlsView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var quickTakeGestureStarted = false
    @State private var recordingIndicatorPulse = false
    @GestureState private var modePickerDragInProgress = false
    @State private var modePickerDragging = false
    @State private var modePickerInteraction = ModePickerInteractionReducer()
    @State private var modePickerCenteredID: String?
    @State private var modePickerHorizontalDrag: CGFloat = 0
    @State private var modePickerLastTranslation: CGSize = .zero
    @State private var modePickerLastPredictedEndTranslation: CGSize = .zero
    @State private var modePickerCommitScheduled = false
    @State private var modePickerDragOccurred = false
    @State private var isGridSelectionPopoverPresented = false
    @Binding var mode: CameraMode
    @Binding var settings: ShotGuideCaptureSettings
    @Binding var isRecording: Bool
    @Binding var isRecordingPaused: Bool
    @Binding var isExpanded: Bool

    let capability: CaptureCapability
    let availableModes: [CameraMode]
    let availableLenses: [CameraLens]
    let dualVideoOptions: [DualCaptureVideoOption]
    let dualFrontVideoOptions: [DualCaptureVideoOption]
    let dualBackVideoOptions: [DualCaptureVideoOption]
    let appliedDualVideoConfiguration: DualCaptureAppliedVideoConfiguration?
    let outputIsPortrait: Bool
    let layoutSize: CGSize?
    let contentRotationDegrees: Double
    let recentThumbnail: Image?
    let recentResult: CaptureResult?
    let isCaptureDisabled: Bool
    let isCaptureReady: Bool
    let resourceHealth: CameraResourceHealth
    let configuredOverlayGridSlots: Set<CameraOverlayGridSlot>
    let configuredOverlayPhotoSlots: Set<CameraOverlayGridSlot>
    let multiPhotoCompositionFOV: MultiPhotoCompositionFOV
    let enhancedMicrophoneStatus: String
    let modeSwitchOnly: Bool
    let onCapture: () -> Void
    let onFlipCamera: () -> Void
    let onRecentCapture: () -> Void
    let onPauseRecording: () -> Void
    let onPhotoDuringRecording: () -> Void
    let onBurst: () -> Void
    let onQuickTake: () -> Void
    let onDiagnostics: () -> Void
    let onLUT: () -> Void
    let onAdvancedSettings: () -> Void
    let onDualRecordingSettings: () -> Void
    let onCreatorSettings: () -> Void
    let onGuides: () -> Void
    let onEdit: () -> Void
    let onResourceStatus: () -> Void
    let onOverlayGridSlot: (CameraOverlayGridSlot) -> Void
    let onOverlayGridPhotoSelected: (CameraOverlayGridSlot, PhotosPickerItem) -> Void
    let onOverlayGridPhotoRemoved: (CameraOverlayGridSlot) -> Void
    let onSettingsChanged: (ShotGuideCaptureSettings) -> Void
    let onMultiPhotoCompositionFOVChanged: (MultiPhotoCompositionFOV) -> Void
    let orientationLock: CameraOrientationLock
    let onOrientationLockChanged: (CameraOrientationLock) -> Void

    private var visibleModes: [CameraMode] {
        let modes = availableModes.isEmpty ? [mode] : availableModes
        return modes.reduce(into: []) { result, candidate in
            let visible: CameraMode = candidate == .dualAspect ? .dualCapture : candidate
            if !result.contains(visible) { result.append(visible) }
        }
    }

    private var boundedPopoverHeight: CGFloat {
        let availableHeight = layoutSize?.height ?? 844
        return min(
            max(availableHeight * 0.52, CameraSettingsUIStyle.boundedPopoverMinimumHeight),
            CameraSettingsUIStyle.boundedPopoverMaximumHeight
        )
    }

    private var inlinePopoverHeight: CGFloat {
        min(boundedPopoverHeight, 240)
    }

    init(
        mode: Binding<CameraMode>,
        settings: Binding<ShotGuideCaptureSettings>,
        isRecording: Binding<Bool>,
        isRecordingPaused: Binding<Bool> = .constant(false),
        isExpanded: Binding<Bool>,
        capability: CaptureCapability = .unavailable,
        availableModes: [CameraMode] = CameraMode.allCases,
        availableLenses: [CameraLens] = [],
        dualVideoOptions: [DualCaptureVideoOption] = [],
        dualFrontVideoOptions: [DualCaptureVideoOption] = [],
        dualBackVideoOptions: [DualCaptureVideoOption] = [],
        appliedDualVideoConfiguration: DualCaptureAppliedVideoConfiguration? = nil,
        outputIsPortrait: Bool = false,
        layoutSize: CGSize? = nil,
        contentRotationDegrees: Double = 0,
        recentThumbnail: Image? = nil,
        recentResult: CaptureResult? = nil,
        isCaptureDisabled: Bool = false,
        isCaptureReady: Bool = false,
        resourceHealth: CameraResourceHealth = .unavailable,
        configuredOverlayGridSlots: Set<CameraOverlayGridSlot> = [],
        configuredOverlayPhotoSlots: Set<CameraOverlayGridSlot> = [],
        multiPhotoCompositionFOV: MultiPhotoCompositionFOV = .ultraWide,
        enhancedMicrophoneStatus: String = "",
        modeSwitchOnly: Bool = false,
        onCapture: @escaping () -> Void = {},
        onFlipCamera: @escaping () -> Void = {},
        onRecentCapture: @escaping () -> Void = {},
        onPauseRecording: @escaping () -> Void = {},
        onPhotoDuringRecording: @escaping () -> Void = {},
        onBurst: @escaping () -> Void = {},
        onQuickTake: @escaping () -> Void = {},
        onDiagnostics: @escaping () -> Void = {},
        onLUT: @escaping () -> Void = {},
        onAdvancedSettings: @escaping () -> Void = {},
        onDualRecordingSettings: @escaping () -> Void = {},
        onCreatorSettings: @escaping () -> Void = {},
        onGuides: @escaping () -> Void = {},
        onEdit: @escaping () -> Void = {},
        onResourceStatus: @escaping () -> Void = {},
        onOverlayGridSlot: @escaping (CameraOverlayGridSlot) -> Void = { _ in },
        onOverlayGridPhotoSelected: @escaping (CameraOverlayGridSlot, PhotosPickerItem) -> Void = { _, _ in },
        onOverlayGridPhotoRemoved: @escaping (CameraOverlayGridSlot) -> Void = { _ in },
        onSettingsChanged: @escaping (ShotGuideCaptureSettings) -> Void = { _ in },
        onMultiPhotoCompositionFOVChanged: @escaping (MultiPhotoCompositionFOV) -> Void = { _ in },
        orientationLock: CameraOrientationLock = .automatic,
        onOrientationLockChanged: @escaping (CameraOrientationLock) -> Void = { _ in }
    ) {
        _mode = mode
        _settings = settings
        _isRecording = isRecording
        _isRecordingPaused = isRecordingPaused
        _isExpanded = isExpanded
        self.capability = capability
        self.availableModes = availableModes
        self.availableLenses = availableLenses
        self.dualVideoOptions = dualVideoOptions
        self.dualFrontVideoOptions = dualFrontVideoOptions
        self.dualBackVideoOptions = dualBackVideoOptions
        self.appliedDualVideoConfiguration = appliedDualVideoConfiguration
        self.outputIsPortrait = outputIsPortrait
        self.layoutSize = layoutSize
        self.contentRotationDegrees = contentRotationDegrees
        self.recentThumbnail = recentThumbnail
        self.recentResult = recentResult
        self.isCaptureDisabled = isCaptureDisabled
        self.isCaptureReady = isCaptureReady
        self.resourceHealth = resourceHealth
        self.configuredOverlayGridSlots = configuredOverlayGridSlots
        self.configuredOverlayPhotoSlots = configuredOverlayPhotoSlots
        self.multiPhotoCompositionFOV = multiPhotoCompositionFOV
        self.enhancedMicrophoneStatus = enhancedMicrophoneStatus
        self.modeSwitchOnly = modeSwitchOnly
        self.onCapture = onCapture
        self.onFlipCamera = onFlipCamera
        self.onRecentCapture = onRecentCapture
        self.onPauseRecording = onPauseRecording
        self.onPhotoDuringRecording = onPhotoDuringRecording
        self.onBurst = onBurst
        self.onQuickTake = onQuickTake
        self.onDiagnostics = onDiagnostics
        self.onLUT = onLUT
        self.onAdvancedSettings = onAdvancedSettings
        self.onDualRecordingSettings = onDualRecordingSettings
        self.onCreatorSettings = onCreatorSettings
        self.onGuides = onGuides
        self.onEdit = onEdit
        self.onResourceStatus = onResourceStatus
        self.onOverlayGridSlot = onOverlayGridSlot
        self.onOverlayGridPhotoSelected = onOverlayGridPhotoSelected
        self.onOverlayGridPhotoRemoved = onOverlayGridPhotoRemoved
        self.onSettingsChanged = onSettingsChanged
        self.onMultiPhotoCompositionFOVChanged = onMultiPhotoCompositionFOVChanged
        self.orientationLock = orientationLock
        self.onOrientationLockChanged = onOrientationLockChanged
    }

    var body: some View {
        GeometryReader { proxy in
            let width = layoutSize?.width ?? proxy.size.width
            let height = layoutSize?.height ?? proxy.size.height
            let expandedHeight = CameraUIControlMetrics.expandedPanelHeight(
                availableWidth: width,
                availableHeight: height
            )
            VStack(spacing: 0) {
                topBar
                    .allowsHitTesting(!modeSwitchOnly)
                    .accessibilityHidden(modeSwitchOnly)
                Spacer(minLength: 0)
                if isExpanded, expandedHeight > 0 {
                    expandedPanel(maxHeight: expandedHeight)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .allowsHitTesting(!modeSwitchOnly)
                        .accessibilityHidden(modeSwitchOnly)
                }
                bottomControls
            }
            .frame(width: width, height: height)
        }
        .foregroundStyle(.white)
        .safeAreaPadding(.top, 0)
        .dynamicTypeSize(.xSmall ... .xxxLarge)
        .animation(.snappy(duration: 0.24), value: isExpanded)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(CameraUIAccessibilityID.controls)
    }

    private var topBar: some View {
        HStack(alignment: .center, spacing: 2) {
            topLeadingStatusGroup
            Spacer(minLength: 2)
            topFormatControl
            topActionCapsule
        }
        .frame(height: 38)
        .padding(.horizontal, CameraUIControlMetrics.topBarContentHorizontalPadding)
        .background(.black.opacity(0.42), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.16), lineWidth: 1))
        .padding(.top, 0)
        .padding(.horizontal, CameraUIControlMetrics.topBarOuterMargin)
        .padding(.bottom, 22)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.camera.topBar")
    }

    private var topLeadingStatusGroup: some View {
        HStack(alignment: .center, spacing: 4) {
            resourceStatusButton
            exposureStatus
            if isCaptureReady {
                captureReadyIndicator
            }
            if mode == .portrait {
                portraitDepthBadge
            }
        }
        .frame(height: 38)
        .fixedSize(horizontal: true, vertical: false)
    }

    private var topFormatControlWidth: CGFloat {
        mode == .portrait ? 124 : 144
    }

    private var resourceStatusButton: some View {
        Button(action: onResourceStatus) {
            Image(systemName: resourceHealth.statusSymbolName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(resourceStatusColor)
                .frame(width: 38, height: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(width: 38, height: 38)
        .accessibilityIdentifier("shotguide.resource.status")
        .accessibilityLabel("Device status")
        .accessibilityValue(resourceHealth.accessibilityValue)
    }

    private var resourceStatusColor: Color {
        if resourceHealth.thermalState == "unknown", resourceHealth.level != .critical {
            return .white.opacity(0.7)
        }
        switch resourceHealth.level {
        case .stable: return .green
        case .attention: return .yellow
        case .highLoad, .limiting: return .orange
        case .critical: return .red
        }
    }

    private var captureReadyIndicator: some View {
        Circle()
            .fill(Color.green)
            .frame(width: 8, height: 8)
            .overlay(Circle().stroke(.black.opacity(0.35), lineWidth: 1))
            .frame(width: 8, height: 38)
            .accessibilityLabel("Camera ready")
            .accessibilityIdentifier("shotguide.camera.captureReady")
    }

    @ViewBuilder
    private var topFormatControl: some View {
        if mode.requiresVideoRecording {
            if mode.usesMultiCamSession {
                dualVideoSummaryControl
            } else {
                videoFormatControl
            }
        } else {
            photoFormatControl
        }
    }

    private var dualVideoSummaryControl: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(dualVideoSummaryLine(for: .front))
            Text(dualVideoSummaryLine(for: .back))
        }
        .font(.caption2.weight(.semibold).monospacedDigit())
        .lineLimit(1)
        .minimumScaleFactor(0.72)
        .padding(.horizontal, 8)
        .frame(width: topFormatControlWidth, height: 38, alignment: .leading)
        .accessibilityIdentifier("camera.dual.video.format.summary")
        .accessibilityLabel(
            "\(cameraUIString("camera.accessibility.videoFormat")), "
                + "\(dualVideoSummaryLine(for: .front)), "
                + "\(dualVideoSummaryLine(for: .back))"
        )
    }

    private func dualVideoSummaryLine(for side: DualCaptureCameraSide) -> String {
        let title = side == .front ? "Front" : "Rear"
        return "\(title) \(dualResolutionTitle(for: side)) · \(dualFrameRateTitle(for: side))"
    }

    private var exposureStatus: some View {
        Text("\(cameraUIString("camera.status.ev")) \(exposureText)")
            .font(.system(size: 12, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white.opacity(0.88))
            .lineLimit(1)
            .frame(height: 38)
            .accessibilityLabel("\(cameraUIString("camera.accessibility.exposureValue")) \(exposureText)")
            .accessibilityIdentifier("shotguide.camera.exposureStatus")
    }

    private var portraitDepthBadge: some View {
        let key: String
        let symbol: String
        let isWarning: Bool
        if !capability.supportsDepth {
            key = "camera.portrait.depthUnsupported"
            symbol = "person.crop.circle.badge.xmark"
            isWarning = true
        } else if recentResult?.mode == .portrait {
            let captured = recentResult?.metadata["depthDataAvailable"] == "true"
            key = captured ? "camera.portrait.depthCaptured" : "camera.portrait.depthMissing"
            symbol = captured ? "person.crop.circle.fill" : "person.crop.circle.badge.exclamationmark"
            isWarning = !captured
        } else {
            key = "camera.portrait.depthSupported"
            symbol = "person.crop.circle"
            isWarning = false
        }
        return Image(systemName: symbol)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(isWarning ? .orange : .white.opacity(0.88))
            .frame(width: 16, height: 38)
            .accessibilityLabel(cameraUIString(key))
            .accessibilityIdentifier("shotguide.camera.portraitDepth")
    }

    private var photoFormatControl: some View {
        Menu {
            Section(cameraUIString("camera.menu.format")) {
                ForEach(availablePhotoCodecs, id: \.self) { codec in
                    Button {
                        setPhotoCodec(codec)
                    } label: {
                        Label(codec.rawValue.uppercased(), systemImage: settings.photoCodec == codec ? "checkmark" : "")
                    }
                    .accessibilityIdentifier("shotguide.camera.photoFormat.codec.\(codec.rawValue)")
                }
            }
        } label: {
            (
                Text(photoCodecTitle)
                + Text(" \(photoResolutionTitle)")
                    .foregroundStyle(.white.opacity(0.76))
            )
                .font(.system(size: 14, weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .allowsTightening(true)
                .padding(.horizontal, 8)
                .frame(width: topFormatControlWidth, height: 38)
        }
        .disabled(availablePhotoCodecs.isEmpty)
        .accessibilityLabel("\(cameraUIString("camera.accessibility.photoFormat")), \(photoFormatTitle)")
    }

    private var videoFormatControl: some View {
        Text("\(currentVideoResolutionTitle) · \(currentVideoFrameRateTitle)")
            .font(.system(size: 14, weight: .semibold).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.72)
            .allowsTightening(true)
            .padding(.horizontal, 8)
            .frame(width: topFormatControlWidth, height: 38)
        .accessibilityIdentifier("shotguide.camera.videoFormatControl")
        .accessibilityLabel("\(cameraUIString("camera.accessibility.videoFormat")), \(currentVideoResolutionTitle), \(currentVideoFrameRateTitle) FPS")
    }

    private var availablePhotoCodecs: [CapturePhotoCodec] {
        guard capability.hasFrontCamera || capability.hasBackCamera else { return [] }
        var codecs: [CapturePhotoCodec] = [.jpeg]
        if capability.photoQuality.supportsHEIF { codecs.insert(.heif, at: 0) }
        if capability.supportsRAW { codecs.append(.raw) }
        return codecs
    }

    private var videoCodecChoices: [CaptureVideoCodec] {
        mode == .timeLapse ? [.hevc] : capability.supportedVideoCodecs
    }
    private func dualResolution(for side: DualCaptureCameraSide) -> CaptureVideoResolution {
        side == .front ? settings.dualFrontVideoResolution : settings.dualBackVideoResolution
    }

    private func dualFrameRate(for side: DualCaptureCameraSide) -> Double {
        side == .front ? settings.dualFrontFrameRate : settings.dualBackFrameRate
    }

    private func appliedDualResolution(for side: DualCaptureCameraSide) -> CaptureVideoResolution? {
        appliedDualVideoConfiguration?.applied.resolution(for: side)
    }

    private func appliedDualFrameRate(for side: DualCaptureCameraSide) -> Double? {
        appliedDualVideoConfiguration?.applied.frameRate(for: side)
    }

    private func dualResolutionTitle(for side: DualCaptureCameraSide) -> String {
        let requested = videoResolutionLabel(dualResolution(for: side))
        guard let applied = appliedDualResolution(for: side), applied != dualResolution(for: side) else {
            return requested
        }
        return "\(requested) → \(videoResolutionLabel(applied))"
    }

    private func dualFrameRateTitle(for side: DualCaptureCameraSide) -> String {
        let requested = Int(dualFrameRate(for: side))
        guard let applied = appliedDualFrameRate(for: side), abs(applied - dualFrameRate(for: side)) > 0.1 else {
            return "\(requested)"
        }
        return "\(requested) → \(Int(applied))"
    }

    private var gridSelectionPopoverButton: some View {
        Button {
            isGridSelectionPopoverPresented.toggle()
        } label: {
            Image(systemName: gridSelectionSymbolName)
        }
        .buttonStyle(.plain)
        .popover(
            isPresented: $isGridSelectionPopoverPresented,
            attachmentAnchor: .rect(.bounds),
            arrowEdge: .top
        ) {
            CameraBoundedScrollContent(maxHeight: boundedPopoverHeight) {
                gridSelectionMenuItems
            }
            .frame(minWidth: 240, idealWidth: 280, maxWidth: 340)
            .foregroundStyle(.white)
            .background(
                Color.black.opacity(0.92),
                in: RoundedRectangle(cornerRadius: CameraSettingsUIStyle.cornerRadius, style: .continuous)
            )
            .presentationCompactAdaptation(.popover)
        }
        .accessibilityLabel(cameraUIString("camera.grid.title"))
        .accessibilityValue(gridSelectionTitle)
        .accessibilityIdentifier("shotguide.camera.grid")
    }

    private var topActionCapsule: some View {
        HStack(spacing: 12) {
            if currentLightSupported {
                Button(action: cycleLightMode) {
                    Image(systemName: lightEnabled ? "bolt.fill" : "bolt.slash")
                }
                .accessibilityLabel(lightAccessibilityLabel)
            }
            if capability.supportsLivePhoto && mode.isPhotoMode && settings.photoCodec != .raw {
            Button {
                settings.livePhotoEnabled.toggle()
                notifySettingsChanged()
            } label: {
                Image(systemName: settings.livePhotoEnabled ? "livephoto" : "livephoto.slash")
                }
                .accessibilityLabel(settings.livePhotoEnabled ? cameraUIString("camera.livePhoto.on") : cameraUIString("camera.livePhoto.off"))
            }
            Button(action: onLUT) {
                Image(systemName: "camera.filters")
            }
            .accessibilityLabel(cameraUIString("camera.accessibility.colorFilter"))
            .accessibilityIdentifier("shotguide.camera.lut")
            gridSelectionPopoverButton
            Button {
                withAnimation(.snappy(duration: 0.2)) { isExpanded.toggle() }
            } label: {
                Image(systemName: "gearshape.fill")
            }
            .accessibilityLabel(isExpanded ? cameraUIString("camera.controls.hide") : cameraUIString("camera.controls.show"))
            .accessibilityIdentifier("shotguide.camera.settings")
        }
        .font(.system(size: 16, weight: .semibold))
        .foregroundStyle(.white)
        .frame(width: 136, height: 38)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(cameraUIString("camera.accessibility.controls"))
        .accessibilityIdentifier("shotguide.camera.topActions")
    }

    private var statusPill: some View {
        HStack(spacing: 6) {
            if isRecording && mode != .dualCapture {
                Circle()
                    .fill(.red)
                    .frame(width: 7, height: 7)
                    .opacity(recordingIndicatorPulse ? 0.25 : 1)
                    .animation(
                        .easeInOut(duration: 0.65).repeatForever(autoreverses: true),
                        value: recordingIndicatorPulse
                    )
                    .onAppear { recordingIndicatorPulse = true }
                    .onDisappear { recordingIndicatorPulse = false }
                    .accessibilityHidden(true)
            }
            if dynamicTypeSize.isAccessibilitySize {
                Image(systemName: mode.symbolName)
                    .accessibilityHidden(true)
            } else {
                Text(isRecording ? cameraUIString("camera.status.recording") : mode.title)
                    .font(.caption.weight(.semibold))
            }
            Text("·")
                .foregroundStyle(.white.opacity(0.5))
            Text(settings.formatTitle)
                .font(.caption.monospacedDigit())
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 30)
        .background(.black.opacity(0.38), in: Capsule())
        .lineLimit(1)
        .minimumScaleFactor(0.72)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(isRecording ? "\(cameraUIString("camera.status.recording")), \(settings.formatTitle)" : "\(mode.title), \(settings.formatTitle)")
    }

    private func expandedPanel(maxHeight: CGFloat) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: CameraSettingsUIStyle.sectionSpacing) {
                settingMenu(
                    title: cameraUIString("camera.output.storagePolicy"),
                    value: outputStoragePolicyTitle
                ) {
                    ForEach(CaptureOutputStoragePolicy.allCases, id: \.self) { policy in
                        Button(outputStoragePolicyTitle(policy)) {
                            settings.outputStoragePolicy = policy
                            notifySettingsChanged()
                        }
                    }
                }
                .disabled(isRecording)
                if settings.mode == .dualAspect {
                    actionButton(
                        title: "Dual Recording",
                        symbol: "rectangle.split.2x1",
                        action: onDualRecordingSettings
                    )
                    .accessibilityIdentifier("shotguide.camera.dualRecording.settings")
                    .disabled(isRecording)
                }
                if mode == .creator {
                    actionButton(
                        title: "Creator Prompter",
                        symbol: "text.bubble",
                        action: onCreatorSettings
                    )
                    .accessibilityIdentifier("shotguide.camera.creatorPrompt.settings")
                    .disabled(isRecording)
                }
                if mode == .multiPhoto {
                    settingMenu(
                        title: "Composition FOV",
                        value: multiPhotoCompositionFOVTitle(multiPhotoCompositionFOV)
                    ) {
                        ForEach(MultiPhotoCompositionFOV.allCases, id: \.self) { fov in
                            Button(multiPhotoCompositionFOVTitle(fov)) {
                                onMultiPhotoCompositionFOVChanged(fov)
                            }
                        }
                    }
                    .accessibilityIdentifier("shotguide.camera.multiPhotoCompositionFOV")
                    .disabled(isRecording)
                }
                if mode.usesMultiCamSession {
                    settingMenu(
                        title: cameraUIString("camera.output.audioFiles"),
                        value: audioFileStorageTitle
                    ) {
                        Button(cameraUIString("camera.output.movOnly")) {
                            settings.savePerRouteWAV = false
                            notifySettingsChanged()
                        }
                        Button(cameraUIString("camera.output.movAndWAV")) {
                            settings.savePerRouteWAV = true
                            notifySettingsChanged()
                        }
                    }
                    .disabled(isRecording)
                }
                if mode == .video {
                    settingMenu(title: "Horizon Lock", value: settings.horizonLockMode.displayName) {
                        ForEach(HorizonLockMode.allCases, id: \.self) { lockMode in
                            Button(lockMode.displayName) {
                                settings.horizonLockMode = lockMode
                                notifySettingsChanged()
                            }
                        }
                    }
                    .accessibilityIdentifier("shotguide.camera.horizonLock")
                    .disabled(isRecording)
                    if settings.horizonLockMode.isEnabled {
                        Text("Fixed crop · \(currentVideoResolutionTitle) · \(currentVideoFrameRateTitle) FPS · No upscale")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.72))
                    }
                    VStack(alignment: .leading, spacing: CameraSettingsUIStyle.rowSpacing) {
                        compactToggle(
                            title: "Enhanced Microphone Mode",
                            symbol: "mic.fill",
                            isOn: enhancedMicrophoneBinding
                        )
                        .accessibilityIdentifier("shotguide.camera.enhancedMicrophone")
                        if !enhancedMicrophoneStatus.isEmpty {
                            Text(enhancedMicrophoneStatus)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.72))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityLabel("Enhanced Microphone Status")
                                .accessibilityValue(enhancedMicrophoneStatus)
                                .accessibilityIdentifier("shotguide.camera.enhancedMicrophone.status")
                        }
                    }
                    .disabled(isRecording)
                }
                if mode.isPhotoMode {
                    photoCameraControls
                } else {
                    HStack(spacing: CameraSettingsUIStyle.sectionSpacing) {
                        adjustmentTile(
                            title: cameraUIString("camera.control.exposure"),
                            value: exposureText,
                            symbol: "sun.max",
                            action: { settings.exposureBias = 0; notifySettingsChanged() }
                        ) {
                            Slider(value: exposureBinding, in: -2...2, step: 0.1)
                                .tint(.white)
                                .accessibilityLabel(cameraUIString("camera.control.exposure"))
                        }
                        .disabled(settings.exposureControlMode == .manual)
                        adjustmentTile(
                            title: cameraUIString("camera.control.zoom"),
                            value: "\(settings.clampedZoom.formatted(.number.precision(.fractionLength(1))))x",
                            symbol: "plus.magnifyingglass",
                            action: { settings.zoomFactor = 1; notifySettingsChanged() }
                        ) {
                            Slider(value: zoomBinding, in: zoomRange, step: 0.1)
                                .tint(.white)
                                .accessibilityLabel(cameraUIString("camera.control.zoom"))
                        }
                        .disabled(isRecording && mode == .timeLapse)
                    }
                    videoFormatControls
                    if mode == .cinematic {
                        cinematicControls
                    }
                }
                if showsProControls {
                    proControls
                }
                settingMenu(
                    title: cameraUIString("camera.grid.title"),
                    value: gridSelectionTitle
                ) {
                    gridSelectionMenuItems
                }
                ViewfinderBrightnessTile()
                actionButton(title: "Advanced Settings", symbol: "gearshape", action: onAdvancedSettings)
                actionButton(
                    title: cameraUIString("camera.diagnostics.save"),
                    symbol: "icloud.and.arrow.up",
                    action: onDiagnostics
                )
                .accessibilityIdentifier("button.camera.export_diagnostics")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
        .frame(height: maxHeight)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .accessibilityIdentifier(CameraUIAccessibilityID.expandedPanel)
        .padding(.horizontal, 12)
        .padding(.bottom, CameraUIControlMetrics.expandedPanelBottomSpacing)
    }

    private var photoCameraControls: some View {
        VStack(spacing: CameraSettingsUIStyle.sectionSpacing) {
            HStack(spacing: CameraSettingsUIStyle.sectionSpacing) {
                if currentLightSupported {
                    Button(action: cycleLightMode) {
                        Label(cameraUIString("camera.control.flash"), systemImage: lightEnabled ? "bolt.fill" : "bolt.slash")
                    }
                    .buttonStyle(.bordered)
                }
                if capability.supportsLivePhoto && settings.photoCodec != .raw {
                    compactToggle(title: cameraUIString("camera.control.livePhoto"), symbol: "livephoto", isOn: livePhotoBinding)
                }
                settingMenu(title: cameraUIString("camera.control.timer"), value: settings.timerDuration == 0 ? cameraUIString("camera.value.off") : "\(Int(settings.timerDuration))\(cameraUIString("camera.value.seconds"))") {
                    ForEach([0, 3, 10], id: \.self) { seconds in
                        Button(seconds == 0 ? cameraUIString("camera.value.off") : "\(seconds)\(cameraUIString("camera.value.seconds"))") {
                            settings.timerDuration = TimeInterval(seconds)
                            notifySettingsChanged()
                        }
                    }
                }
            }

            adjustmentTile(
                title: cameraUIString("camera.control.exposure"),
                value: exposureText,
                symbol: "sun.max",
                action: { settings.exposureBias = 0; notifySettingsChanged() }
            ) {
                Slider(value: exposureBinding, in: -2...2, step: 0.1)
                    .tint(.white)
                    .accessibilityLabel(cameraUIString("camera.control.exposure"))
            }
            .disabled(settings.exposureControlMode == .manual)

            if mode == .portrait {
                portraitLightingControls
            }
        }
    }

    private var portraitLightingControls: some View {
        VStack(spacing: CameraSettingsUIStyle.sectionSpacing) {
            settingMenu(
                title: "Portrait Lighting",
                value: settings.portraitLightingEffect.title
            ) {
                ForEach(PortraitLightingEffect.allCases, id: \.self) { effect in
                    Button {
                        settings.portraitLightingEffect = effect
                        notifySettingsChanged()
                    } label: {
                        Label(
                            effect.title,
                            systemImage: settings.portraitLightingEffect == effect
                                ? "checkmark"
                                : "lightbulb"
                        )
                    }
                    .accessibilityIdentifier(
                        "shotguide.camera.portraitLighting.effect.\(effect.rawValue)"
                    )
                    .accessibilityAddTraits(
                        settings.portraitLightingEffect == effect ? .isSelected : []
                    )
                }
            }
            .accessibilityIdentifier("shotguide.camera.portraitLighting.effect")

            adjustmentTile(
                title: "Lighting Intensity",
                value: portraitLightingIntensityTitle,
                symbol: "sun.max",
                action: {
                    settings.portraitLightingIntensity = 1
                    notifySettingsChanged()
                }
            ) {
                Slider(value: portraitLightingIntensityBinding, in: 0...1, step: 0.05)
                    .tint(.white)
                    .accessibilityLabel("Portrait lighting intensity")
                    .accessibilityIdentifier("shotguide.camera.portraitLighting.intensity")
            }

            Text(portraitLightingStatusTitle)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.72))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel("Portrait lighting status")
                .accessibilityValue(portraitLightingStatusTitle)
                .accessibilityIdentifier("shotguide.camera.portraitLighting.status")
        }
        .accessibilityIdentifier("shotguide.camera.portraitLighting")
    }

    private var lensStrip: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach(capability.zoomPresets.isEmpty ? [CameraZoomPreset(factor: settings.zoomFactor)] : capability.zoomPresets) { preset in
                    Button {
                        settings.zoomFactor = preset.factor
                        notifySettingsChanged()
                    } label: {
                        Text(zoomPresetTitle(preset.factor, selected: isSelectedZoom(preset.factor)))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(isSelectedZoom(preset.factor) ? .yellow : .white.opacity(0.9))
                            .frame(width: 42, height: 42)
                    }
                    .accessibilityLabel("\(preset.factor.formatted(.number.precision(.fractionLength(1))))\(cameraUIString("camera.accessibility.zoom"))")
                    .accessibilityIdentifier(
                        "shotguide.camera.zoom.\(String(format: "%.1f", preset.factor))"
                    )
                    .accessibilityAddTraits(isSelectedZoom(preset.factor) ? .isSelected : [])
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 4)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(cameraUIString("camera.accessibility.lenses"))
            .accessibilityIdentifier("shotguide.camera.lensStrip")
        }
        .frame(height: 50)
        .overlay(alignment: .bottom) {
            if mode == .cinematic {
                Text(cinematicZoomReadbackTitle)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(1)
                    .accessibilityLabel(cameraUIString("camera.cinematic.zoomReadback"))
                    .accessibilityValue(cinematicZoomReadbackAccessibilityValue)
                    .accessibilityIdentifier("shotguide.camera.cinematic.zoomReadback")
                    .offset(y: 18)
            }
        }
        .frame(maxWidth: .infinity)
        .offset(y: 6)
        .disabled(isRecording)
    }

    private var videoFormatControls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                settingMenu(title: cameraUIString("camera.menu.codec"), value: currentVideoCodecTitle) {
                    ForEach(videoCodecChoices, id: \.self) { codec in
                        Button(videoCodecLabel(codec)) {
                            settings.videoCodec = codec
                            notifySettingsChanged()
                        }
                        .disabled(mode.usesMultiCamSession && codec == .proRes422)
                    }
                }
                if mode == .timeLapse {
                    settingMenu(title: "Interval", value: timeLapseIntervalTitle) {
                        ForEach([0.5, 1, 2, 5, 10], id: \.self) { interval in
                            Button(timeLapseIntervalTitle(interval)) {
                                settings.timeLapseIntervalSeconds = interval
                                notifySettingsChanged()
                            }
                        }
                    }
                }
            }
            if mode.usesMultiCamSession {
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        settingMenu(
                            title: cameraUIString("camera.menu.performancePolicy"),
                            value: videoPerformancePolicyTitle(settings.videoPerformancePolicy)
                        ) {
                            ForEach(VideoPerformancePolicy.allCases, id: \.self) { policy in
                                Button(videoPerformancePolicyTitle(policy)) {
                                    settings.videoPerformancePolicy = policy
                                    notifySettingsChanged()
                                }
                            }
                        }
                        settingMenu(
                            title: cameraUIString("camera.menu.encodingQuality"),
                            value: videoEncodingQualityTitle(settings.videoEncodingQuality)
                        ) {
                            ForEach(VideoEncodingQualityFloor.allCases, id: \.self) { quality in
                                Button(videoEncodingQualityTitle(quality)) {
                                    settings.videoEncodingQuality = quality
                                    notifySettingsChanged()
                                }
                            }
                        }
                        settingMenu(
                            title: cameraUIString("camera.menu.encoderTopology"),
                            value: encoderTopologyTitle(settings.dualEncoderTopology)
                        ) {
                            ForEach(DualEncoderTopology.allCases, id: \.self) { topology in
                                Button(encoderTopologyTitle(topology)) {
                                    settings.dualEncoderTopology = topology
                                    notifySettingsChanged()
                                }
                                .disabled(topology == .hardwareSoftware || topology == .softwareHardware)
                            }
                        }
                    }
                    HStack(spacing: 10) {
                        settingMenu(
                            title: cameraUIString("camera.menu.multiCamProcessing"),
                            value: multiCamProcessingModeTitle(settings.multiCamProcessingMode)
                        ) {
                            ForEach(MultiCamProcessingMode.allCases, id: \.self) { processingMode in
                                Button(multiCamProcessingModeTitle(processingMode)) {
                                    settings.multiCamProcessingMode = processingMode
                                    notifySettingsChanged()
                                }
                            }
                        }
                        .accessibilityIdentifier("shotguide.camera.multiCamProcessingMode")
                    }
                }
            }
        }
        .disabled(isRecording)
    }

    private var cinematicControls: some View {
        VStack(spacing: 10) {
            adjustmentTile(
                title: cameraUIString("camera.control.aperture"),
                value: cinematicApertureTitle,
                symbol: "camera.aperture",
                action: {
                    settings.simulatedAperture = cinematicDefaultAperture
                    notifySettingsChanged()
                }
            ) {
                Slider(value: cinematicApertureBinding, in: cinematicApertureRange, step: 0.1)
                    .tint(.white)
                    .accessibilityLabel(cameraUIString("camera.accessibility.cinematicAperture"))
            }
            .disabled(isRecording)

            Text(cinematicCapabilityReadbackTitle)
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.72))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel("Cinematic capability status")
                .accessibilityValue(capability.cinematicStatus.readbackValue)
                .accessibilityIdentifier("shotguide.camera.cinematic.capabilityStatus")

            settingMenu(
                title: cameraUIString("camera.control.focus"),
                value: cinematicFocusTitle(settings.cinematicFocusBehavior)
            ) {
                ForEach(CaptureCinematicFocusBehavior.allCases, id: \.self) { behavior in
                    Button(cinematicFocusTitle(behavior)) {
                        settings.cinematicFocusBehavior = behavior
                        notifySettingsChanged()
                    }
                }
            }
        }
    }

    private var proControls: some View {
        VStack(spacing: 10) {
            VStack(spacing: 8) {
                if capability.supportsManualExposure {
                    settingMenu(
                        title: "Exposure",
                        value: settings.exposureControlMode == .automatic ? cameraUIString("camera.value.automatic") : cameraUIString("camera.value.manual")
                    ) {
                        Button(cameraUIString("camera.value.automatic")) {
                            settings.exposureControlMode = .automatic
                            notifySettingsChanged()
                        }
                        Button(cameraUIString("camera.value.manual")) {
                            settings.exposureControlMode = .manual
                            notifySettingsChanged()
                        }
                    }
                }
                if capability.supportsManualFocus {
                    settingMenu(
                        title: "Focus",
                        value: settings.focusControlMode == .automatic ? cameraUIString("camera.value.automatic") : cameraUIString("camera.value.manual")
                    ) {
                        Button(cameraUIString("camera.value.automatic")) {
                            settings.focusControlMode = .automatic
                            notifySettingsChanged()
                        }
                        Button(cameraUIString("camera.value.manual")) {
                            settings.focusControlMode = .manual
                            notifySettingsChanged()
                        }
                    }
                }
                if capability.supportsManualWhiteBalance {
                    settingMenu(
                        title: "WB",
                        value: whiteBalanceModeTitle(settings.whiteBalanceControlMode)
                    ) {
                        ForEach(CaptureWhiteBalanceControlMode.allCases, id: \.self) { whiteBalanceMode in
                            Button(whiteBalanceModeTitle(whiteBalanceMode)) {
                                settings.whiteBalanceControlMode = whiteBalanceMode
                                notifySettingsChanged()
                            }
                        }
                    }
                }
            }

            LazyVGrid(
                columns: [
                    GridItem(.adaptive(minimum: 100, maximum: 160), spacing: 10)
                ],
                spacing: 10
            ) {
                compactToggle(title: cameraUIString("camera.analysis.histogram"), symbol: "chart.bar", isOn: histogramBinding)
                    .accessibilityIdentifier("shotguide.camera.analysis.histogram")
                compactToggle(title: cameraUIString("camera.analysis.zebra"), symbol: "lines.measurement.horizontal", isOn: zebraBinding)
                    .accessibilityIdentifier("shotguide.camera.analysis.zebra")
                compactToggle(title: cameraUIString("camera.analysis.focusPeaking"), symbol: "scope", isOn: focusPeakingBinding)
                    .accessibilityIdentifier("shotguide.camera.analysis.focusPeaking")
                compactToggle(title: cameraUIString("camera.analysis.waveform"), symbol: "waveform.path.ecg", isOn: waveformBinding)
                    .accessibilityIdentifier("shotguide.camera.analysis.waveform")
                compactToggle(title: cameraUIString("camera.analysis.rgbParade"), symbol: "chart.line.uptrend.xyaxis", isOn: rgbParadeBinding)
                    .accessibilityIdentifier("shotguide.camera.analysis.rgbParade")
                compactToggle(title: cameraUIString("camera.analysis.vectorscope"), symbol: "circle.hexagongrid", isOn: vectorscopeBinding)
                    .accessibilityIdentifier("shotguide.camera.analysis.vectorscope")
            }

            if settings.waveformEnabled {
                Button(action: onEdit) {
                            Label("Adjust microphone widget", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("shotguide.audio.microphone.edit")
            }

            if settings.position == .front || mode.usesMultiCamSession {
                HStack(spacing: 10) {
                    compactToggle(
                        title: cameraUIString("camera.control.frontScreenLight"),
                        symbol: "sun.max.fill",
                        isOn: frontScreenLightBinding
                    )
                    Spacer(minLength: 0)
                }
            }

            if settings.exposureControlMode == .manual && capability.supportsManualExposure {
                HStack(spacing: 10) {
                    adjustmentTile(
                        title: "ISO",
                        value: String(Int(settings.manualISO.rounded())),
                        symbol: "camera.metering.center.weighted",
                        action: {
                            settings.manualISO = min(max(100, capability.minimumISO), capability.maximumISO)
                            notifySettingsChanged()
                        }
                    ) {
                        Slider(value: manualISOBinding, in: manualISORange, step: 1)
                            .tint(.white)
                            .accessibilityLabel(cameraUIString("camera.accessibility.manualISO"))
                    }
                    settingMenu(title: cameraUIString("camera.control.shutter"), value: shutterTitle(settings.manualExposureDurationSeconds)) {
                        ForEach(availableShutterDurations, id: \.self) { duration in
                            Button(shutterTitle(duration)) {
                                settings.manualExposureDurationSeconds = duration
                                notifySettingsChanged()
                            }
                        }
                    }
                }
            }

            if settings.focusControlMode == .manual && capability.supportsManualFocus {
                adjustmentTile(
                    title: cameraUIString("camera.control.focus"),
                    value: "\(Int(settings.manualFocusPosition * 100))%",
                    symbol: "viewfinder",
                    action: { settings.manualFocusPosition = 0.5; notifySettingsChanged() }
                ) {
                    Slider(value: manualFocusBinding, in: 0...1, step: 0.005)
                        .tint(.white)
                        .accessibilityLabel(cameraUIString("camera.accessibility.manualFocus"))
                }
            }

            if settings.whiteBalanceControlMode == .manual && capability.supportsManualWhiteBalance {
                HStack(spacing: 10) {
                    adjustmentTile(
                        title: cameraUIString("camera.control.temperature"),
                        value: "\(Int(settings.whiteBalanceTemperature))K",
                        symbol: "thermometer.medium",
                        action: { settings.whiteBalanceTemperature = 5_000; notifySettingsChanged() }
                    ) {
                        Slider(value: whiteBalanceTemperatureBinding, in: 2_000...10_000, step: 50)
                            .tint(.white)
                            .accessibilityLabel(cameraUIString("camera.accessibility.whiteBalanceTemperature"))
                    }
                    adjustmentTile(
                        title: cameraUIString("camera.control.tint"),
                        value: String(Int(settings.whiteBalanceTint)),
                        symbol: "slider.horizontal.3",
                        action: { settings.whiteBalanceTint = 0; notifySettingsChanged() }
                    ) {
                        Slider(value: whiteBalanceTintBinding, in: -150...150, step: 1)
                            .tint(.white)
                            .accessibilityLabel(cameraUIString("camera.accessibility.whiteBalanceTint"))
                    }
                }
            }
        }
    }

    private var lensPicker: some View {
        HStack(spacing: 8) {
            Image(systemName: "camera.aperture")
                .font(.subheadline.weight(.semibold))
                .accessibilityHidden(true)

            ForEach(availableLenses) { lens in
                Button {
                    if mode.usesMultiCamSession {
                        settings.dualBackLensID = lens.id
                        settings.zoomFactor = lens.nativeZoomFactor
                    } else {
                        settings.position = lens.position
                        settings.lensID = lens.id
                        settings.zoomFactor = 1
                    }
                    notifySettingsChanged()
                } label: {
                    Text(lens.title)
                        .font(.caption.weight(.bold).monospacedDigit())
                        .frame(minWidth: 44, minHeight: 32)
                        .background(
                            (mode.usesMultiCamSession ? settings.dualBackLensID : settings.lensID) == lens.id
                                ? .white.opacity(0.24)
                                : .clear,
                            in: Capsule()
                        )
                }
                .accessibilityLabel(lens.accessibilityTitle)
                .accessibilityAddTraits(
                    (mode.usesMultiCamSession ? settings.dualBackLensID : settings.lensID) == lens.id
                        ? .isSelected
                        : []
                )
            }
            Spacer(minLength: 0)
        }
    }

    private var modePicker: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black.opacity(0.001)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)

                ForEach(visibleModes) { candidate in
                    let selectionProgress = modePickerSelectionProgress(candidate)
                    let itemCenter = modePickerItemCenter(
                        candidate,
                        viewportWidth: proxy.size.width
                    )
                    let isBehindShutter = abs(itemCenter - proxy.size.width / 2)
                        < (CameraUIControlMetrics.photoShutterOuterDiameter + CameraUIControlMetrics.modeItemWidth) / 2
                    let isFullyVisible = modePickerItemIsFullyVisible(
                        itemCenter,
                        viewportWidth: proxy.size.width
                    )
                    Button {
                        handleModePickerTap(candidate)
                    } label: {
                        modePickerItem(
                            candidate,
                            selectionProgress: selectionProgress
                        )
                        .opacity(isBehindShutter ? 0 : 1)
                    }
                    .buttonStyle(.plain)
                    .opacity(isFullyVisible ? 1 : 0)
                    .allowsHitTesting(!isBehindShutter && selectionProgress < 0.9 && isFullyVisible)
                    .position(
                        x: itemCenter,
                        y: proxy.size.height / 2
                    )
                    .zIndex(selectionProgress)
                    .accessibilityLabel("\(candidate.title) \(cameraUIString("camera.accessibility.mode"))")
                    .accessibilityIdentifier(
                        CameraUIAccessibilityID.modeButton(modeID: candidate.rawValue)
                    )
                    .accessibilityAddTraits(mode == candidate ? .isSelected : [])
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        }
        .frame(maxWidth: .infinity)
        .frame(height: CameraUIControlMetrics.modePickerHeight)
        .coordinateSpace(name: "modePickerViewport")
        .disabled(isRecording)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(CameraUIAccessibilityID.modePicker)
        .accessibilityLabel(cameraUIString("camera.accessibility.modes"))
        .accessibilityValue(mode.rawValue)
        .contentShape(Rectangle())
        .simultaneousGesture(bottomModeDragGesture, including: .all)
        .onAppear {
            modePickerCenteredID = mode.rawValue
        }
        .onChange(of: mode) { _, newMode in
            if !modePickerDragging {
                modePickerCenteredID = newMode.rawValue
            }
        }
    }

    private func modePickerItemIsFullyVisible(
        _ center: CGFloat,
        viewportWidth: CGFloat
    ) -> Bool {
        let halfWidth = CameraUIControlMetrics.modeItemWidth / 2
        return center >= halfWidth && center <= viewportWidth - halfWidth
    }

    private func modePickerItemCenter(
        _ candidate: CameraMode,
        viewportWidth: CGFloat
    ) -> CGFloat {
        guard let currentIndex = visibleModes.firstIndex(of: mode),
              let candidateIndex = visibleModes.firstIndex(of: candidate) else {
            return viewportWidth / 2
        }
        let restingOffset = CGFloat(candidateIndex - currentIndex)
            * CameraUIControlMetrics.modeItemStride
        return viewportWidth / 2
            + restingOffset
            + (modePickerDragging ? displayedModePickerDrag : 0)
    }

    private var displayedModePickerDrag: CGFloat {
        guard let currentIndex = visibleModes.firstIndex(of: mode) else {
            return modePickerHorizontalDrag
        }
        let minimum = -CGFloat(max(0, visibleModes.count - currentIndex - 1))
            * CameraUIControlMetrics.modeItemStride
        let maximum = CGFloat(currentIndex) * CameraUIControlMetrics.modeItemStride
        if modePickerHorizontalDrag < minimum {
            return minimum + (modePickerHorizontalDrag - minimum) * 0.18
        }
        if modePickerHorizontalDrag > maximum {
            return maximum + (modePickerHorizontalDrag - maximum) * 0.18
        }
        return modePickerHorizontalDrag
    }

    private var bottomModeDragGesture: some Gesture {
        modeDragGesture(minimumDistance: 4)
    }

    private var bottomButtonModeDragGesture: some Gesture {
        modeDragGesture(minimumDistance: 24)
    }

    private func modeDragGesture(minimumDistance: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: minimumDistance, coordinateSpace: .global)
            .updating($modePickerDragInProgress) { value, state, _ in
                let horizontalDistance = abs(value.translation.width)
                let verticalDistance = abs(value.translation.height)
                if modePickerDragging
                    || (horizontalDistance > 2 && horizontalDistance >= verticalDistance * 0.7) {
                    state = true
                }
            }
            .onChanged { value in
                guard !isRecording else { return }
                if modePickerCommitScheduled {
                    cancelModePickerSnapForNewDrag()
                }
                if !modePickerDragging {
                    let horizontalDistance = abs(value.translation.width)
                    let verticalDistance = abs(value.translation.height)
                    guard horizontalDistance > 2,
                          horizontalDistance >= verticalDistance * 0.7 else { return }
                    beginModePickerDragIfNeeded(value)
                }
                modePickerLastTranslation = value.translation
                modePickerLastPredictedEndTranslation = value.predictedEndTranslation
                modePickerHorizontalDrag = value.translation.width
                updateCenteredModeForDrag(value.translation.width)
            }
            .onEnded { value in
                guard modePickerDragging else { return }
                modePickerLastTranslation = value.translation
                modePickerLastPredictedEndTranslation = value.predictedEndTranslation
                modePickerHorizontalDrag = value.translation.width
                updateCenteredModeForDrag(value.translation.width)
                let gestureID = modePickerInteraction.gestureID ?? UUID()
                recordModePickerEvent(
                    "mode_gesture_release",
                    gestureID: gestureID,
                    source: "bottom_controls_drag",
                    pendingMode: modePickerInteraction.state.pendingMode,
                    translation: value.translation,
                    predictedEndTranslation: value.predictedEndTranslation
                )
                finishModePickerSwipe(
                    translation: value.translation.width,
                    predictedEndTranslation: value.predictedEndTranslation.width,
                    gestureID: gestureID
                )
            }
    }

    private var modePickerTransitionVisualState: ModePickerTransitionVisualState? {
        ModePickerTransitionVisualState.resolve(
            modes: visibleModes,
            currentMode: mode,
            horizontalTranslation: Double(modePickerDragging ? displayedModePickerDrag : 0),
            itemStride: Double(CameraUIControlMetrics.modeItemStride)
        )
    }

    private func modePickerSelectionProgress(_ candidate: CameraMode) -> CGFloat {
        guard let index = visibleModes.firstIndex(of: candidate),
              let visualState = modePickerTransitionVisualState else {
            return candidate == mode ? 1 : 0
        }
        return CGFloat(visualState.selectionProgress(at: index))
    }

    private func modePickerItem(
        _ candidate: CameraMode,
        selectionProgress: CGFloat
    ) -> some View {
        CameraModePill(
            title: modeDisplayTitle(candidate),
            selectionProgress: selectionProgress,
            selectedUsesLightText: candidate.usesVideoShutter,
            contentRotationDegrees: 0
        )
    }

    private func updateCenteredModeForDrag(_ translation: CGFloat) {
        guard let currentIndex = visibleModes.firstIndex(of: mode), !visibleModes.isEmpty else {
            modePickerCenteredID = nil
            return
        }
        let rawIndex = CGFloat(currentIndex)
            - translation / CameraUIControlMetrics.modeItemStride
        let centeredIndex = min(
            max(Int(rawIndex.rounded()), 0),
            visibleModes.count - 1
        )
        let centeredMode = visibleModes[centeredIndex]
        modePickerCenteredID = centeredMode.rawValue
        if let gestureID = modePickerInteraction.gestureID {
            modePickerInteraction.reduce(
                .updateDrag(gestureID: gestureID, pendingMode: centeredMode),
                currentMode: mode
            )
        }
    }

    private func beginModePickerDragIfNeeded(_ value: DragGesture.Value) {
        guard !modePickerDragging else { return }
        let gestureID = UUID()
        modePickerDragOccurred = true
        modePickerDragging = true
        modePickerCommitScheduled = false
        modePickerLastTranslation = value.translation
        modePickerLastPredictedEndTranslation = value.predictedEndTranslation
        modePickerInteraction.reduce(
            .beginDrag(gestureID: gestureID),
            currentMode: mode
        )
        recordModePickerEvent(
            "mode_gesture_begin",
            gestureID: gestureID,
            source: "drag",
            translation: value.translation,
            predictedEndTranslation: value.predictedEndTranslation
        )
    }

    private func finishModePickerSwipe(
        translation: CGFloat,
        predictedEndTranslation: CGFloat,
        gestureID: UUID
    ) {
        guard !modePickerCommitScheduled else { return }
        guard let currentIndex = visibleModes.firstIndex(of: mode),
              let targetIndex = ModePickerSwipeResolver.targetIndex(
                  currentIndex: currentIndex,
                  count: visibleModes.count,
                  translation: Double(translation),
                  predictedEndTranslation: Double(predictedEndTranslation),
                  itemStride: Double(CameraUIControlMetrics.modeItemStride)
              ) else {
            modePickerInteraction.reduce(
                .cancelDrag(gestureID: gestureID),
                currentMode: mode
            )
            modePickerDragging = false
            modePickerHorizontalDrag = 0
            modePickerLastTranslation = .zero
            modePickerLastPredictedEndTranslation = .zero
            clearModePickerDragOccurrence()
            return
        }
        let targetMode = visibleModes[targetIndex]
        modePickerCommitScheduled = true
        withAnimation(.interactiveSpring(response: 0.12, dampingFraction: 1)) {
            modePickerHorizontalDrag = -CGFloat(targetIndex - currentIndex)
                * CameraUIControlMetrics.modeItemStride
            modePickerCenteredID = targetMode.rawValue
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            guard self.modePickerDragging,
                  self.modePickerInteraction.gestureID == gestureID else { return }
            self.commitModePickerSnap(targetMode, gestureID: gestureID)
        }
        recordModePickerEvent(
            "mode_gesture_snap_scheduled",
            gestureID: gestureID,
            source: "drag",
            pendingMode: targetMode,
            translation: CGSize(width: translation, height: 0),
            predictedEndTranslation: CGSize(width: predictedEndTranslation, height: 0)
        )
    }

    private func commitModePickerSnap(_ finalMode: CameraMode, gestureID: UUID) {
        recordModePickerEvent(
            "mode_gesture_centered",
            gestureID: gestureID,
            source: "drag",
            pendingMode: finalMode,
            finalMode: finalMode
        )
        let effect = modePickerInteraction.reduce(
            .snap(gestureID: gestureID, finalMode: finalMode),
            currentMode: mode
        )
        if case .selectMode(let committedMode)? = effect {
            mode = committedMode
            modePickerCenteredID = committedMode.rawValue
            recordModePickerEvent(
                "mode_gesture_commit",
                gestureID: gestureID,
                source: "drag",
                finalMode: committedMode,
                commitCount: modePickerInteraction.commitCount
            )
        }
        modePickerDragging = false
        modePickerCommitScheduled = false
        modePickerHorizontalDrag = 0
        modePickerLastTranslation = .zero
        modePickerLastPredictedEndTranslation = .zero
        clearModePickerDragOccurrence()
    }

    private func clearModePickerDragOccurrence() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            guard !self.modePickerDragging else { return }
            modePickerDragOccurred = false
        }
    }

    private func cancelModePickerSnapForNewDrag() {
        guard let gestureID = modePickerInteraction.gestureID else {
            modePickerCommitScheduled = false
            modePickerDragging = false
            return
        }
        recordModePickerEvent(
            "mode_gesture_cancel",
            gestureID: gestureID,
            source: "new_drag_during_snap",
            pendingMode: modePickerInteraction.state.pendingMode
        )
        modePickerInteraction.reduce(
            .cancelDrag(gestureID: gestureID),
            currentMode: mode
        )
        modePickerCommitScheduled = false
        modePickerDragging = false
        modePickerHorizontalDrag = 0
        modePickerLastTranslation = .zero
        modePickerLastPredictedEndTranslation = .zero
    }

    private func handleModePickerTap(_ candidate: CameraMode) {
        guard !modePickerDragInProgress, !modePickerDragging else { return }
        let gestureID = UUID()
        recordModePickerEvent(
            "mode_gesture_begin",
            gestureID: gestureID,
            source: "tap",
            pendingMode: candidate
        )
        commitCenteredMode(candidate, gestureID: gestureID, source: "tap")
    }

    private func commitCenteredMode(_ candidate: CameraMode, gestureID: UUID, source: String) {
        let effect = modePickerInteraction.reduce(
            .tap(candidate),
            currentMode: mode
        )
        if case .selectMode(let committedMode)? = effect {
            withAnimation(.interactiveSpring(response: 0.2, dampingFraction: 0.9)) {
                mode = committedMode
                modePickerCenteredID = committedMode.rawValue
            }
        }
        recordModePickerEvent(
            "mode_gesture_commit",
            gestureID: gestureID,
            source: source,
            finalMode: candidate,
            commitCount: modePickerInteraction.commitCount
        )
    }

    private func recordModePickerEvent(
        _ event: String,
        gestureID: UUID,
        source: String,
        pendingMode: CameraMode? = nil,
        finalMode: CameraMode? = nil,
        translation: CGSize? = nil,
        predictedEndTranslation: CGSize? = nil,
        commitCount: Int? = nil
    ) {
        var fields: [String: String] = [
            "operation_id": gestureID.uuidString,
            "source": source,
            "source_mode": mode.rawValue,
            "pending_mode": pendingMode?.rawValue ?? "none",
            "final_mode": finalMode?.rawValue ?? "none",
            "interaction_phase": modePickerInteraction.phase.rawValue
        ]
        if let translation {
            fields["translation"] = String(describing: translation)
        }
        if let predictedEndTranslation {
            fields["predicted_end_translation"] = String(describing: predictedEndTranslation)
            fields["velocity_estimate"] = String(
                describing: CGSize(
                    width: predictedEndTranslation.width - (translation?.width ?? 0),
                    height: predictedEndTranslation.height - (translation?.height ?? 0)
                )
            )
        }
        if let commitCount {
            fields["commit_count"] = String(commitCount)
        }
        CameraDiagnostics.shared.record(event, fields: fields)
    }

    private var shutterBar: some View {
        return VStack(spacing: 0) {
            ZStack {
                if isRecording && mode != .timeLapse {
                    HStack {
                        Button(action: onPauseRecording) {
                            Image(systemName: isRecordingPaused ? "play.fill" : "pause.fill")
                                .font(.title2.weight(.semibold))
                                .frame(width: 52, height: 52)
                                .background(.black.opacity(0.42), in: Circle())
                        }
                        .accessibilityLabel(isRecordingPaused ? cameraUIString("camera.recording.resume") : cameraUIString("camera.recording.pause"))

                        Spacer(minLength: 0)

                        Button(action: onPhotoDuringRecording) {
                            Image(systemName: "camera.fill")
                                .font(.title2.weight(.semibold))
                                .frame(width: 52, height: 52)
                                .background(.black.opacity(0.42), in: Circle())
                        }
                        .accessibilityLabel(cameraUIString("camera.capture.photoDuringVideo"))
                        .accessibilityValue(
                            mode.supportsPhotoDuringRecording
                                ? ""
                                : cameraUIString("camera.capture.photoDuringVideoUnsupported")
                        )
                        .accessibilityHint(
                            mode.supportsPhotoDuringRecording
                                ? ""
                                : cameraUIString("camera.capture.photoDuringVideoUnsupported")
                        )
                        .accessibilityIdentifier(CameraUIAccessibilityID.photoDuringRecording)
                        .disabled(isCaptureDisabled || !mode.supportsPhotoDuringRecording)
                        .opacity(
                            isCaptureDisabled || !mode.supportsPhotoDuringRecording
                                ? 0.45
                                : 1
                        )
                    }
                    .frame(maxWidth: .infinity)
                }

                ZStack {
                    captureButton
                    shutterModeTitle
                        .frame(
                            width: CameraUIControlMetrics.modeItemWidth,
                            height: CameraUIControlMetrics.modeItemHeight
                        )
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 82)
        }
        .padding(.horizontal, 28)
        .frame(height: 110)
    }

    private var captureButton: some View {
        Button {
            guard !modePickerDragging, !modePickerDragOccurred else { return }
            recordControlAction(
                "capture_pressed",
                surface: "shutter",
                fields: ["capture_state": isRecording ? "recording" : (isCaptureDisabled ? "busy" : "idle")]
            )
            onCapture()
        } label: {
            CameraCaptureVisual(
                style: mode.usesVideoShutter || isRecording
                    ? .video(isRecording: isRecording)
                    : .photo
            )
        }
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.35)
                .sequenced(before: DragGesture(minimumDistance: 0))
                .onChanged { value in
                    guard !isCaptureDisabled, mode.isPhotoMode, capability.supportsQuickTake else { return }
                    if case .second(true, _) = value, !quickTakeGestureStarted {
                        quickTakeGestureStarted = true
                        onQuickTake()
                    }
                }
                .onEnded { value in
                    if quickTakeGestureStarted {
                        quickTakeGestureStarted = false
                        onCapture()
                    } else if case .second(true, _) = value {
                        quickTakeGestureStarted = false
                    }
                }
        )
        .simultaneousGesture(bottomButtonModeDragGesture, including: .all)
        .disabled(isCaptureDisabled)
        .opacity(isCaptureDisabled ? 0.5 : 1)
        .accessibilityLabel(
            (mode.usesVideoShutter || isRecording)
                ? (isRecording ? cameraUIString("camera.recording.stop") : cameraUIString("camera.recording.start"))
                : cameraUIString("camera.capture.photo")
        )
        .accessibilityHint(
            (mode.usesVideoShutter || isRecording)
                ? cameraUIString("camera.capture.videoHint")
                : cameraUIString("camera.capture.photoHint")
        )
        .accessibilityValue(isRecording ? "recording" : (isCaptureDisabled ? "busy" : "idle"))
        .accessibilityIdentifier(CameraUIAccessibilityID.capture)
    }

    private var bottomControls: some View {
        VStack(spacing: 16) {
            if !mode.usesMultiCamSession && mode != .multiPhoto {
                lensStrip
                    .allowsHitTesting(!modeSwitchOnly)
                    .accessibilityHidden(modeSwitchOnly)
            }

            ZStack(alignment: .bottom) {
                modePicker
                    .offset(y: CameraUIControlMetrics.modePickerVerticalOffset)

                bottomBar
                    .frame(height: 72)
                    .offset(y: CameraUIControlMetrics.sideControlVerticalOffset)
                    .allowsHitTesting(!modeSwitchOnly)
                    .accessibilityHidden(modeSwitchOnly)

                shutterBar
                    .offset(y: CameraUIControlMetrics.shutterVerticalOffset)
                    .allowsHitTesting(!modeSwitchOnly)
                    .accessibilityHidden(modeSwitchOnly)
            }
            .frame(height: 160)
            .background(alignment: .center) {
                RoundedRectangle(
                    cornerRadius: CameraUIControlMetrics.bottomControlsCornerRadius,
                    style: .continuous
                )
                    .fill(.black.opacity(0.42))
                    .frame(height: 112)
                    .padding(.horizontal, 8)
                    .offset(y: 3)
            }
            .contentShape(Rectangle())
            .onChange(of: modePickerDragInProgress) { wasInProgress, isInProgress in
                guard wasInProgress,
                      !isInProgress,
                      modePickerDragging,
                      !modePickerCommitScheduled else { return }
                let gestureID = modePickerInteraction.gestureID ?? UUID()
                recordModePickerEvent(
                    "mode_gesture_release",
                    gestureID: gestureID,
                    source: "bottom_controls_cancelled_outside",
                    pendingMode: modePickerInteraction.state.pendingMode,
                    translation: modePickerLastTranslation,
                    predictedEndTranslation: modePickerLastPredictedEndTranslation
                )
                finishModePickerSwipe(
                    translation: modePickerLastTranslation.width,
                    predictedEndTranslation: modePickerLastPredictedEndTranslation.width,
                    gestureID: gestureID
                )
            }
        }
        .frame(
            height: mode.usesMultiCamSession || mode == .multiPhoto
                ? ShotGuideCameraControlMetrics.multiCameraBottomControlsHeight
                : CameraUIControlMetrics.bottomControlsHeight
        )
        .offset(y: bottomControlsVerticalOffset)
        .contentShape(Rectangle())
    }

    private var bottomControlsVerticalOffset: CGFloat {
        CameraUIControlMetrics.bottomControlsVerticalOffset + 14
    }

    private var bottomBar: some View {
        ZStack {
            HStack(spacing: 0) {
                recentButton
                Spacer(minLength: 0)
                Button {
                    guard !modePickerDragging, !modePickerDragOccurred else { return }
                    onFlipCamera()
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath.camera")
                        .font(.system(size: 23, weight: .semibold))
                        .frame(width: 52, height: 52)
                        .background(.black.opacity(0.42), in: Circle())
                }
                .simultaneousGesture(bottomButtonModeDragGesture, including: .all)
                .accessibilityLabel(cameraUIString("camera.capture.flip"))
                .accessibilityValue(settings.position == .front ? "front" : "back")
                .accessibilityIdentifier("shotguide.camera.flip")
                .disabled(isRecording)
            }
            .padding(.horizontal, 22)
        }
        .padding(.top, 0)
        .padding(.bottom, 0)
        .frame(maxWidth: .infinity)
        .frame(height: 72)
    }

    private var recentButton: some View {
        Button {
            guard !modePickerDragging, !modePickerDragOccurred else { return }
            onRecentCapture()
        } label: {
            recentButtonLabel
        }
        .simultaneousGesture(bottomButtonModeDragGesture, including: .all)
        .accessibilityLabel(recentThumbnail == nil ? cameraUIString("camera.capture.photos") : cameraUIString("camera.capture.recent"))
        .accessibilityHint(cameraUIString("camera.capture.recentHint"))
        .accessibilityIdentifier("shotguide.camera.recent")
    }

    private var recentButtonLabel: some View {
        Group {
            if let recentThumbnail {
                recentThumbnail
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "photo.on.rectangle")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.82))
            }
        }
        .frame(width: 52, height: 52)
        .background(.black.opacity(0.44), in: Circle())
        .clipShape(Circle())
        .overlay {
            Circle().stroke(.white.opacity(0.34), lineWidth: 1)
        }
    }

    private var shutterModeTitle: some View {
        Text(displayedShutterMode.controlTitle)
            .font(.system(size: shutterModeTitleFontSize(for: displayedShutterMode), weight: .semibold))
            .foregroundStyle(
                displayedShutterMode.usesVideoShutter || isRecording
                    ? Color.white
                    : Color.black.opacity(0.78)
            )
            .lineLimit(2)
            .minimumScaleFactor(0.65)
            .allowsTightening(true)
            .multilineTextAlignment(.center)
            .frame(width: CameraUIControlMetrics.modeTextWidth)
            .rotationEffect(.degrees(contentRotationDegrees))
            .allowsHitTesting(false)
            .accessibilityIdentifier(CameraUIAccessibilityID.captureModeLabel)
            .accessibilityValue(mode.rawValue)
    }

    private var displayedShutterMode: CameraMode {
        guard modePickerDragging,
              let centeredID = modePickerCenteredID,
              let centeredMode = CameraMode(rawValue: centeredID) else {
            return mode
        }
        return centeredMode
    }

    private func shutterModeTitleFontSize(for mode: CameraMode) -> CGFloat {
        switch mode {
        case .dualCapture, .creator, .dualAspect:
            10
        case .video, .cinematic, .slowMotion, .timeLapse, .spatialVideo, .multiPhoto:
            11
        default:
            13
        }
    }

    private func controlButton(title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
        }
        .accessibilityLabel(title)
    }

    private func iconButton(title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.headline.weight(.semibold))
                .frame(width: 38, height: 38)
        }
        .accessibilityLabel(title)
    }

    private func adjustmentTile<Content: View>(
        title: String,
        value: String,
        symbol: String,
        action: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: CameraSettingsUIStyle.rowSpacing) {
            Button(action: action) {
                Label {
                    Text("\(title)  \(value)")
                        .font(CameraSettingsUIStyle.rowFont)
                } icon: {
                    Image(systemName: symbol)
                }
            }
            content()
        }
        .padding(.horizontal, CameraSettingsUIStyle.rowHorizontalPadding)
        .padding(.vertical, CameraSettingsUIStyle.rowVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            .white.opacity(0.1),
            in: RoundedRectangle(cornerRadius: CameraSettingsUIStyle.cornerRadius, style: .continuous)
        )
    }

    private func compactToggle(title: String, symbol: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Label(title, systemImage: symbol)
                .labelStyle(.titleAndIcon)
                .font(CameraSettingsUIStyle.rowFont)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
        }
        .toggleStyle(.button)
        .tint(.yellow)
        .frame(maxWidth: .infinity, minHeight: CameraSettingsUIStyle.rowMinimumHeight)
        .accessibilityLabel(title)
    }

    private var timeLapseIntervalTitle: String {
        timeLapseIntervalTitle(settings.timeLapseIntervalSeconds)
    }

    private func timeLapseIntervalTitle(_ interval: Double) -> String {
        interval == 0.5 ? "0.5s" : "\(Int(interval))s"
    }

    private func actionButton(title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(CameraSettingsUIStyle.rowFont)
                .frame(maxWidth: .infinity, minHeight: CameraSettingsUIStyle.rowMinimumHeight)
                .background(
                    .white.opacity(0.1),
                    in: RoundedRectangle(cornerRadius: CameraSettingsUIStyle.cornerRadius, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func settingMenu<Content: View>(
        title: String,
        value: String,
        dismissOnContentTap: Bool = true,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        DropdownSettingMenu(
            title: title,
            value: value,
            maxHeight: inlinePopoverHeight,
            dismissOnContentTap: dismissOnContentTap,
            content: content
        )
    }

    private struct DropdownSettingMenu<Content: View>: View {
        let title: String
        let value: String
        let maxHeight: CGFloat
        let dismissOnContentTap: Bool
        let content: () -> Content
        @State private var isPresented = false

        init(
            title: String,
            value: String,
            maxHeight: CGFloat,
            dismissOnContentTap: Bool = true,
            @ViewBuilder content: @escaping () -> Content
        ) {
            self.title = title
            self.value = value
            self.maxHeight = maxHeight
            self.dismissOnContentTap = dismissOnContentTap
            self.content = content
        }

        var body: some View {
            Button {
                isPresented.toggle()
            } label: {
                HStack(spacing: CameraSettingsUIStyle.rowSpacing) {
                    Text(title)
                        .foregroundStyle(.white.opacity(0.66))
                    Spacer(minLength: 0)
                    Text(value)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Image(systemName: isPresented ? "chevron.up" : "chevron.down")
                        .foregroundStyle(.white.opacity(0.72))
                }
                .font(CameraSettingsUIStyle.rowFont)
                .padding(.horizontal, CameraSettingsUIStyle.rowHorizontalPadding)
                .frame(maxWidth: .infinity, minHeight: CameraSettingsUIStyle.rowMinimumHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .background(
                .white.opacity(0.1),
                in: RoundedRectangle(cornerRadius: CameraSettingsUIStyle.cornerRadius, style: .continuous)
            )
            .popover(
                isPresented: $isPresented,
                attachmentAnchor: .rect(.bounds),
                arrowEdge: .bottom
            ) {
                CameraBoundedScrollContent(maxHeight: maxHeight) {
                    content()
                }
                .font(CameraSettingsUIStyle.rowFont)
                .frame(minWidth: 220, maxWidth: 340)
                .background(
                    Color.black.opacity(0.72),
                    in: RoundedRectangle(cornerRadius: CameraSettingsUIStyle.cornerRadius, style: .continuous)
                )
                .simultaneousGesture(
                    TapGesture().onEnded {
                        if dismissOnContentTap { isPresented = false }
                    }
                )
                .presentationCompactAdaptation(.popover)
            }
            .accessibilityElement(children: .contain)
            .onChange(of: value) { _, _ in isPresented = false }
            .accessibilityLabel("\(title), \(value)")
        }
    }

    private var zoomRange: ClosedRange<Double> {
        if mode == .cinematic,
           capability.cinematicMinimumZoomFactor.isFinite,
           capability.cinematicMaximumZoomFactor.isFinite,
           capability.cinematicMinimumZoomFactor > 0,
           capability.cinematicMaximumZoomFactor >= capability.cinematicMinimumZoomFactor,
           capability.cinematicMinimumZoomFactor <= 15 {
            let minimum = min(14.9, max(0.1, capability.cinematicMinimumZoomFactor))
            let maximum = min(15, max(minimum + 0.1, capability.cinematicMaximumZoomFactor))
            return minimum...maximum
        }
        let minimum = min(
            14.9,
            max(
                0.1,
                availableLenses
                    .map(\.minimumZoomFactor)
                    .filter { $0.isFinite }
                    .min() ?? 0.5
            )
        )
        let maximum = min(
            15,
            max(
                minimum + 0.1,
                availableLenses
                    .map(\.maximumZoomFactor)
                    .filter { $0.isFinite }
                    .max() ?? 10
            )
        )
        return minimum...maximum
    }

    private var showsProControls: Bool {
        mode != .cinematic
            && !mode.usesMultiCamSession
            && (capability.supportsManualExposure
                || capability.supportsManualFocus
                || capability.supportsManualWhiteBalance)
    }

    private var manualISORange: ClosedRange<Double> {
        let minimum = Double(capability.minimumISO)
        let maximum = Double(capability.maximumISO)
        return minimum.isFinite && maximum.isFinite && minimum > 0 && maximum >= minimum
            ? minimum...max(minimum + 1, maximum)
            : 25...3_200
    }

    private var manualISOBinding: Binding<Double> {
        Binding(
            get: { min(max(Double(settings.manualISO), manualISORange.lowerBound), manualISORange.upperBound) },
            set: {
                settings.manualISO = Float($0)
                notifySettingsChanged()
            }
        )
    }

    private var manualFocusBinding: Binding<Double> {
        Binding(
            get: { Double(min(max(settings.manualFocusPosition, 0), 1)) },
            set: {
                settings.manualFocusPosition = Float($0)
                notifySettingsChanged()
            }
        )
    }

    private var whiteBalanceTemperatureBinding: Binding<Double> {
        Binding(
            get: { Double(settings.whiteBalanceTemperature) },
            set: {
                settings.whiteBalanceTemperature = Float($0)
                notifySettingsChanged()
            }
        )
    }

    private var whiteBalanceTintBinding: Binding<Double> {
        Binding(
            get: { Double(settings.whiteBalanceTint) },
            set: {
                settings.whiteBalanceTint = Float($0)
                notifySettingsChanged()
            }
        )
    }

    private var histogramBinding: Binding<Bool> {
        Binding(
            get: { settings.histogramEnabled },
            set: { settings.histogramEnabled = $0; notifySettingsChanged() }
        )
    }

    private var zebraBinding: Binding<Bool> {
        Binding(
            get: { settings.zebraEnabled },
            set: { settings.zebraEnabled = $0; notifySettingsChanged() }
        )
    }

    private var focusPeakingBinding: Binding<Bool> {
        Binding(
            get: { settings.focusPeakingEnabled },
            set: { settings.focusPeakingEnabled = $0; notifySettingsChanged() }
        )
    }

    private var waveformBinding: Binding<Bool> {
        Binding(
            get: { settings.waveformEnabled },
            set: { settings.waveformEnabled = $0; notifySettingsChanged() }
        )
    }

    private var rgbParadeBinding: Binding<Bool> {
        Binding(
            get: { settings.rgbParadeEnabled },
            set: { settings.rgbParadeEnabled = $0; notifySettingsChanged() }
        )
    }

    private var vectorscopeBinding: Binding<Bool> {
        Binding(
            get: { settings.vectorscopeEnabled },
            set: { settings.vectorscopeEnabled = $0; notifySettingsChanged() }
        )
    }

    private var frontScreenLightBinding: Binding<Bool> {
        Binding(
            get: { settings.frontScreenLightEnabled },
            set: { settings.frontScreenLightEnabled = $0; notifySettingsChanged() }
        )
    }

    private var availableShutterDurations: [Double] {
        let minimum = capability.minimumExposureDurationSeconds > 0
            ? capability.minimumExposureDurationSeconds
            : 1.0 / 12_000.0
        let hardwareMaximum = capability.maximumExposureDurationSeconds > 0
            ? capability.maximumExposureDurationSeconds
            : 1
        let frameMaximum = mode.requiresVideoRecording && settings.frameRate > 0
            ? 1.0 / settings.frameRate
            : hardwareMaximum
        let maximum = min(hardwareMaximum, frameMaximum)
        let presets: [Double] = [
            1.0 / 8_000, 1.0 / 4_000, 1.0 / 2_000, 1.0 / 1_000,
            1.0 / 500, 1.0 / 250, 1.0 / 120, 1.0 / 100,
            1.0 / 60, 1.0 / 50, 1.0 / 48, 1.0 / 30, 1.0 / 25, 1.0 / 24,
            1.0 / 15, 1.0 / 8, 1.0 / 4, 1.0 / 2, 1
        ]
        let supported = presets.filter { $0 >= minimum && $0 <= maximum }
        return supported.isEmpty ? [min(max(settings.manualExposureDurationSeconds, minimum), maximum)] : supported
    }

    private func shutterTitle(_ duration: Double) -> String {
        guard duration > 0 else { return cameraUIString("camera.value.automatic") }
        if duration >= 1 { return "\(duration.formatted(.number.precision(.fractionLength(1))))s" }
        return "1/\(Int((1 / duration).rounded()))"
    }

    private func whiteBalanceModeTitle(_ mode: CaptureWhiteBalanceControlMode) -> String {
        switch mode {
        case .automatic: return cameraUIString("camera.value.automatic")
        case .locked: return cameraUIString("camera.value.locked")
        case .manual: return cameraUIString("camera.value.manual")
        }
    }

    private var cinematicApertureRange: ClosedRange<Double> {
        let minimum = cinematicApertureMinimum
        let maximum = cinematicApertureMaximum
        return minimum.isFinite && maximum.isFinite && minimum > 0 && maximum >= minimum
            ? minimum...max(minimum + 0.1, maximum)
            : 1.4...16
    }

    private var cinematicApertureMinimum: Double {
        let statusMinimum = Double(capability.cinematicStatus.minimumAperture)
        return statusMinimum.isFinite && statusMinimum > 0
            ? statusMinimum
            : Double(capability.cinematicMinimumAperture)
    }

    private var cinematicApertureMaximum: Double {
        let statusMaximum = Double(capability.cinematicStatus.maximumAperture)
        return statusMaximum.isFinite && statusMaximum > 0
            ? statusMaximum
            : Double(capability.cinematicMaximumAperture)
    }

    private var cinematicDefaultAperture: Float {
        let statusDefault = capability.cinematicStatus.defaultAperture
        return statusDefault.isFinite && statusDefault > 0
            ? statusDefault
            : (capability.cinematicDefaultAperture > 0 ? capability.cinematicDefaultAperture : 4.5)
    }

    private var cinematicApertureTitle: String {
        let requested = cinematicRequestedAperture
        let applied = cinematicAppliedAperture
        let requestedTitle = Double(requested).formatted(.number.precision(.fractionLength(1)))
        guard applied > 0, abs(Double(applied) - Double(requested)) > 0.05 else {
            return "f/\(requestedTitle)"
        }
        let appliedTitle = Double(applied).formatted(.number.precision(.fractionLength(1)))
        return "f/\(requestedTitle) → f/\(appliedTitle)"
    }

    private var cinematicRequestedAperture: Float {
        let requested = capability.cinematicStatus.requestedAperture
        return requested.isFinite && requested > 0 ? requested : settings.simulatedAperture
    }

    private var cinematicAppliedAperture: Float {
        let applied = capability.cinematicStatus.appliedAperture
        return applied.isFinite && applied > 0 ? applied : settings.simulatedAperture
    }

    private var cinematicCapabilityReadbackTitle: String {
        let status = capability.cinematicStatus
        guard capability.supportsCinematic || status.isSupported else {
            return "Cinematic unavailable"
        }
        let aperture = cinematicAppliedAperture.formatted(.number.precision(.fractionLength(1)))
        let minimumFPS = status.minimumFrameRate > 0
            ? status.minimumFrameRate
            : capability.cinematicMinimumFrameRate
        let maximumFPS = status.maximumFrameRate > 0
            ? status.maximumFrameRate
            : capability.cinematicMaximumFrameRate
        guard status.isActive else {
            return "Cinematic ready · f/\(aperture)"
        }
        if minimumFPS > 0, maximumFPS >= minimumFPS {
            return "Cinematic active · f/\(aperture) · \(Int(minimumFPS.rounded()))–\(Int(maximumFPS.rounded())) FPS"
        }
        return "Cinematic active · f/\(aperture)"
    }

    private var cinematicApertureBinding: Binding<Double> {
        Binding(
            get: {
                min(
                    max(Double(settings.simulatedAperture), cinematicApertureRange.lowerBound),
                    cinematicApertureRange.upperBound
                )
            },
            set: {
                settings.simulatedAperture = Float(
                    min(max($0, cinematicApertureRange.lowerBound), cinematicApertureRange.upperBound)
                )
                notifySettingsChanged()
            }
        )
    }

    private func cinematicFocusTitle(_ behavior: CaptureCinematicFocusBehavior) -> String {
        switch behavior {
        case .automatic: return cameraUIString("camera.value.automatic")
        case .tracking: return cameraUIString("camera.value.tracking")
        case .fixed: return cameraUIString("camera.value.fixed")
        }
    }

    private func isSelectedZoom(_ factor: Double) -> Bool {
        abs(settings.zoomFactor - factor) < 0.06
    }

    private func zoomPresetTitle(_ factor: Double, selected: Bool) -> String {
        let number: String
        if factor < 1 {
            number = factor.formatted(.number.precision(.fractionLength(1))).replacingOccurrences(of: "0", with: "")
        } else if factor.rounded() == factor {
            number = String(Int(factor))
        } else {
            number = factor.formatted(.number.precision(.fractionLength(1)))
        }
        return selected ? "\(number)x" : number
    }

    private var cinematicZoomReadbackTitle: String {
        let readback = capability.zoomReadback
        let lens = switch readback.activeLensKind {
        case .ultraWide: cameraUIString("camera.lens.ultraWide.short")
        case .wide: cameraUIString("camera.lens.wide.short")
        case .telephoto: cameraUIString("camera.lens.telephoto.short")
        case .trueDepth: cameraUIString("camera.lens.trueDepth.short")
        case .dual, .dualWide, .triple: readback.activeLensName ?? cameraUIString("camera.lens.auto")
        case .unknown, nil: cameraUIString("camera.lens.auto")
        }
        let factor = readback.appliedDisplayFactor.formatted(
            .number.precision(.fractionLength(0...1))
        )
        let source = switch readback.source {
        case .physical: cameraUIString("camera.zoom.source.physical")
        case .digital: cameraUIString("camera.zoom.source.digital")
        case .clamped: cameraUIString("camera.zoom.source.clamped")
        case .unavailable: cameraUIString("camera.zoom.source.unavailable")
        }
        return "\(lens) · \(factor)x · \(source)"
    }

    private var cinematicZoomReadbackAccessibilityValue: String {
        cinematicZoomReadbackTitle
    }

    private var lightEnabled: Bool {
        mode.requiresVideoRecording ? settings.torchLevel > 0 : settings.flashMode != .off
    }

    private var currentLightSupported: Bool {
        if mode.requiresVideoRecording {
            return capability.supportsTorch && availableLenses.contains(where: \.supportsTorch)
        }
        return capability.supportsFlash && availableLenses.contains(where: \.supportsFlash)
    }

    private var lightAccessibilityLabel: String {
        if mode.requiresVideoRecording {
            return lightEnabled ? cameraUIString("camera.torch.on") : cameraUIString("camera.torch.off")
        }
        switch settings.flashMode {
        case .off: return cameraUIString("camera.flash.off")
        case .auto: return cameraUIString("camera.flash.auto")
        case .on: return cameraUIString("camera.flash.on")
        }
    }

    private func cycleLightMode() {
        guard currentLightSupported else { return }
        if mode.requiresVideoRecording {
            settings.torchLevel = lightEnabled ? 0 : 1
        } else {
            switch settings.flashMode {
            case .off: settings.flashMode = .auto
            case .auto: settings.flashMode = .on
            case .on: settings.flashMode = .off
            }
        }
        notifySettingsChanged()
    }

    private var photoFormatTitle: String {
        "\(photoCodecTitle) \(photoResolutionTitle)"
    }

    private var outputStoragePolicyTitle: String {
        outputStoragePolicyTitle(settings.outputStoragePolicy)
    }

    private func outputStoragePolicyTitle(_ policy: CaptureOutputStoragePolicy) -> String {
        switch policy {
        case .processedOnly:
            return cameraUIString("camera.output.processedOnly")
        case .originalAndProcessed:
            return cameraUIString("camera.output.originalAndProcessed")
        }
    }

    private var audioFileStorageTitle: String {
        cameraUIString(
            settings.savePerRouteWAV
                ? "camera.output.movAndWAV"
                : "camera.output.movOnly"
        )
    }

    private var portraitLightingIntensityValue: Double {
        min(max(Double(settings.portraitLightingIntensity), 0), 1)
    }

    private var portraitLightingIntensityTitle: String {
        "\(Int((portraitLightingIntensityValue * 100).rounded()))%"
    }

    private var portraitLightingIntensityBinding: Binding<Double> {
        Binding(
            get: { portraitLightingIntensityValue },
            set: {
                settings.portraitLightingIntensity = Float(min(max($0, 0), 1))
                notifySettingsChanged()
            }
        )
    }

    private var portraitLightingStatusTitle: String {
        let effect = settings.portraitLightingEffect
        guard effect != .natural else { return "Natural · native capture" }
        guard capability.supportsPortraitLighting else {
            return "Unavailable · person mask unavailable"
        }
        if let recentResult, recentResult.mode == .portrait {
            let resultEffect = recentResult.metadata["portraitLightingEffect"]
                .flatMap(PortraitLightingEffect.init(rawValue:)) ?? effect
            if recentResult.metadata["portraitLightingApplied"] == "true" {
                let source = portraitLightingMaskTitle(
                    recentResult.metadata["portraitLightingMaskSource"]
                )
                return "\(resultEffect.title) · \(source)"
            }
            if let reason = recentResult.metadata["portraitLightingUnavailableReason"],
               reason != "none" {
                return "\(resultEffect.title) · \(portraitLightingReasonTitle(reason))"
            }
        }
        return capability.supportsDepth
            ? "Depth preferred · person mask fallback"
            : "Person mask fallback"
    }

    private func portraitLightingMaskTitle(_ rawValue: String?) -> String {
        switch rawValue {
        case PortraitLightingMaskSource.depth.rawValue:
            return "Depth"
        case PortraitLightingMaskSource.portraitEffectsMatte.rawValue:
            return "Portrait matte"
        case PortraitLightingMaskSource.personSegmentation.rawValue:
            return "Person mask"
        default:
            return "Unavailable"
        }
    }

    private func portraitLightingReasonTitle(_ rawValue: String) -> String {
        switch rawValue {
        case PortraitLightingUnavailableReason.depthUnavailable.rawValue:
            return "Depth unavailable"
        case PortraitLightingUnavailableReason.personMaskUnavailable.rawValue:
            return "Person mask unavailable"
        case PortraitLightingUnavailableReason.invalidSource.rawValue:
            return "Invalid source"
        case PortraitLightingUnavailableReason.unsupportedCodec.rawValue:
            return "Unsupported codec"
        default:
            return rawValue.replacingOccurrences(of: "_", with: " ")
        }
    }

    private var photoCodecTitle: String {
        settings.photoCodec.rawValue.uppercased()
    }

    private var photoResolutionTitle: String {
        mode == .multiPhoto ? "Per Sensor" : settings.photoResolution.displayLabel(portrait: outputIsPortrait)
    }

    private func modeDisplayTitle(_ mode: CameraMode) -> String {
        mode.controlTitle
    }

    private var currentVideoResolutionTitle: String {
        if mode == .video, settings.horizonLockMode.isEnabled,
           let source = (capability.activeVideoResolution ?? settings.videoResolution).dimensions {
            let output = HorizonLockGeometry.outputDimensions(
                width: Int(source.width), height: Int(source.height),
                maximumCorrectionDegrees: settings.horizonLockMode.fixedCropMaximumDegrees
            )
            let width = outputIsPortrait ? min(output.width, output.height) : max(output.width, output.height)
            let height = outputIsPortrait ? max(output.width, output.height) : min(output.width, output.height)
            return "\(width) × \(height) · Crop"
        }
        let requested = videoResolutionLabel(settings.videoResolution)
        guard !mode.usesMultiCamSession,
              let applied = capability.activeVideoResolution,
              !settings.videoResolution.isAutomatic,
              applied != settings.videoResolution else { return requested }
        return "\(requested) → \(videoResolutionLabel(applied))"
    }

    private var currentVideoFrameRateTitle: String {
        let requested = Int(settings.frameRate)
        guard mode.requiresVideoRecording,
              !mode.usesMultiCamSession,
              let applied = capability.activeVideoFrameRate,
              abs(applied - settings.frameRate) > 0.1 else {
            return "\(requested)"
        }
        return "\(requested) → \(Int(applied.rounded()))"
    }

    private func videoResolutionLabel(_ resolution: CaptureVideoResolution) -> String {
        resolution.displayLabel(portrait: outputIsPortrait)
    }

    private var currentVideoCodecTitle: String {
        videoCodecLabel(settings.videoCodec)
    }

    private func videoCodecLabel(_ codec: CaptureVideoCodec) -> String {
        switch codec {
        case .h264: return "H.264"
        case .hevc: return "HEVC"
        case .proRes422: return "ProRes"
        case .av1Experimental: return "AV1 Experimental"
        }
    }

    private func videoPerformancePolicyTitle(_ policy: VideoPerformancePolicy) -> String {
        switch policy {
        case .automatic: cameraUIString("camera.videoPolicy.automatic")
        case .resolutionAndFrameRatePriority: cameraUIString("camera.videoPolicy.resolutionFrameRate")
        case .qualityPriority: cameraUIString("camera.videoPolicy.quality")
        case .manual: cameraUIString("camera.videoPolicy.manual")
        }
    }

    private func videoEncodingQualityTitle(_ quality: VideoEncodingQualityFloor) -> String {
        switch quality {
        case .high: cameraUIString("camera.encodingQuality.high")
        case .balanced: cameraUIString("camera.encodingQuality.balanced")
        case .economy: cameraUIString("camera.encodingQuality.economy")
        }
    }

    private func encoderTopologyTitle(_ topology: DualEncoderTopology) -> String {
        switch topology {
        case .automatic: cameraUIString("camera.encoderTopology.automatic")
        case .hardwareHardware: cameraUIString("camera.encoderTopology.hardware")
        case .hardwareSoftware, .softwareHardware:
            cameraUIString("camera.encoderTopology.unavailableMixed")
        }
    }

    private func multiCamProcessingModeTitle(_ mode: MultiCamProcessingMode) -> String {
        switch mode {
        case .hardwareOnly: cameraUIString("camera.multiCamProcessing.hardwareOnly")
        case .softwareAndHardware: cameraUIString("camera.multiCamProcessing.softwareAndHardware")
        }
    }

    private func multiPhotoCompositionFOVTitle(_ fov: MultiPhotoCompositionFOV) -> String {
        switch fov {
        case .ultraWide: "0.5x Ultra Wide"
        case .wide: "1x Standard"
        case .telephoto: "3x Telephoto"
        }
    }

    private func setPhotoCodec(_ codec: CapturePhotoCodec) {
        settings.photoCodec = codec
        if codec == .raw {
            settings.livePhotoEnabled = false
            settings.aspectRatio = .fourByThree
        }
        notifySettingsChanged()
    }

    private var exposureText: String {
        let value = settings.clampedExposure
        if value == 0 { return "0" }
        return value > 0 ? "+\(value.formatted(.number.precision(.fractionLength(1))))" : value.formatted(.number.precision(.fractionLength(1)))
    }

    private var exposureBinding: Binding<Double> {
        Binding(
            get: { settings.clampedExposure },
            set: {
                settings.exposureBias = Float($0)
                notifySettingsChanged()
            }
        )
    }

    private var zoomBinding: Binding<Double> {
        Binding(
            get: { settings.clampedZoom },
            set: {
                settings.zoomFactor = $0
                notifySettingsChanged()
            }
        )
    }

    private var livePhotoBinding: Binding<Bool> {
        Binding(
            get: { settings.livePhotoEnabled },
            set: {
                settings.livePhotoEnabled = $0
                if $0 {
                    settings.aspectRatio = .fourByThree
                    if settings.photoCodec == .raw { settings.photoCodec = .heif }
                }
                notifySettingsChanged()
            }
        )
    }

    private var enhancedMicrophoneBinding: Binding<Bool> {
        Binding(
            get: { settings.enhancedMicrophoneEnabled },
            set: {
                settings.enhancedMicrophoneEnabled = $0
                notifySettingsChanged()
            }
        )
    }

    private func notifySettingsChanged() {
        CameraDiagnostics.shared.record("camera_ui_settings_applied", fields: [
            "mode": settings.mode.rawValue,
            "position": settings.position.rawValue,
            "lens_id": settings.lensID ?? "automatic",
            "zoom": String(format: "%.3f", settings.zoomFactor),
            "exposure_bias": String(format: "%.3f", settings.exposureBias),
            "photo_codec": settings.photoCodec.rawValue,
            "photo_resolution": settings.photoResolution.rawValue,
            "video_resolution": settings.videoResolution.rawValue,
            "frame_rate": String(format: "%.3f", settings.frameRate),
            "video_codec": settings.videoCodec.rawValue,
            "hdr": String(settings.hdrEnabled),
            "multicam_processing_mode": settings.multiCamProcessingMode.rawValue,
            "stabilization": settings.stabilization.rawValue,
            "include_audio": String(settings.includeAudio),
            "portrait_lighting_effect": settings.portraitLightingEffect.rawValue,
            "portrait_lighting_intensity": String(format: "%.3f", portraitLightingIntensityValue),
            "cinematic_status": capability.cinematicStatus.readbackValue
        ])
        onSettingsChanged(settings)
    }

    private func recordControlAction(
        _ action: String,
        surface: String,
        fields: [String: String] = [:]
    ) {
        var details = fields
        details["action"] = action
        details["surface"] = surface
        details["interaction_id"] = UUID().uuidString
        details["mode"] = mode.rawValue
        details["expanded"] = String(isExpanded)
        details["recording"] = String(isRecording)
        details["capture_ready"] = String(isCaptureReady)
        CameraDiagnostics.shared.record("camera_ui_control_action", fields: details)
    }

    @ViewBuilder
    private var gridSelectionMenuItems: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                clearGridSelection()
            } label: {
                Label(cameraUIString("camera.grid.off"), systemImage: isGridSelectionEmpty
                    ? "checkmark.square.fill" : CameraGridPreset.off.symbolName)
            }
            .accessibilityIdentifier("shotguide.camera.grid.off")

            Text("Overlay")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.68))
                .padding(.top, 4)

            ForEach(CameraOverlayGridSlot.allCases) { slot in
                VStack(alignment: .leading, spacing: 2) {
                    Button {
                        isGridSelectionPopoverPresented = false
                        onOverlayGridSlot(slot)
                    } label: {
                        Label("Overlay \(slot.rawValue)", systemImage: overlayGridSlotSymbolName(slot))
                    }
                    .accessibilityIdentifier("shotguide.camera.overlayGrid.slot.\(slot.rawValue)")
                    .accessibilityValue(overlayGridSlotAccessibilityValue(slot))

                    if configuredOverlayPhotoSlots.contains(slot) {
                        Button {
                            isGridSelectionPopoverPresented = false
                            onOverlayGridPhotoRemoved(slot)
                        } label: {
                            Label("Remove Photo", systemImage: "checkmark.square.fill")
                        }
                        .accessibilityIdentifier("shotguide.camera.overlayGrid.photo.toggle.\(slot.rawValue)")
                        .accessibilityLabel("Remove Photo from Overlay \(slot.rawValue)")
                        .accessibilityValue("Imported · 50% opacity")
                    } else {
                        PhotosPicker(
                            selection: Binding<PhotosPickerItem?>(
                                get: { nil },
                                set: { item in
                                    guard let item else { return }
                                    isGridSelectionPopoverPresented = false
                                    onOverlayGridPhotoSelected(slot, item)
                                }
                            ),
                            matching: .images,
                            preferredItemEncoding: .current,
                            photoLibrary: .shared()
                        ) {
                            Label("Add Photo", systemImage: "photo.on.rectangle")
                        }
                        .accessibilityIdentifier("shotguide.camera.overlayGrid.photo.import.\(slot.rawValue)")
                        .accessibilityLabel("Add Photo to Overlay \(slot.rawValue)")
                        .accessibilityValue("None")
                    }
                }
                .padding(.vertical, 2)
            }

            Button {
                clearOverlayGridSelection()
            } label: {
                Label("Overlay Off", systemImage: settings.overlayGridSlot == nil
                    ? "checkmark.square.fill" : "square")
            }
            .accessibilityIdentifier("shotguide.camera.overlayGrid.off")

            Divider()

            Text("Grid")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.68))
                .padding(.top, 4)

            Button {
                setGridPreset(.off)
            } label: {
                Label("Turn built-in grid off", systemImage: isBuiltInGridSelectionEmpty
                    ? "checkmark.square.fill" : "square")
            }
            .accessibilityIdentifier("shotguide.camera.grid.preset.off")

            ForEach(CameraGridPreset.allCases.filter { $0 != .off }) { preset in
                Button {
                    setGridPreset(preset)
                } label: {
                    Label(
                        gridPresetTitle(preset),
                        systemImage: settings.nByNGridDimension == nil && settings.gridPreset == preset
                            ? "checkmark.square.fill" : preset.symbolName
                    )
                }
                .accessibilityIdentifier("shotguide.camera.grid.preset.\(preset.rawValue)")
            }

            Menu {
                ForEach(CameraGridLayerKind.minimumDimension...CameraGridLayerKind.maximumDimension, id: \.self) { dimension in
                    Button {
                        setGridDimension(dimension)
                    } label: {
                        Label(
                            "\(dimension)×\(dimension)",
                            systemImage: settings.resolvedNByNGridDimension == dimension
                                ? "checkmark.square.fill" : "square"
                        )
                    }
                    .accessibilityIdentifier("shotguide.camera.grid.dimension.\(dimension)")
                }
            } label: {
                Label(
                    nByNGridTitle,
                    systemImage: settings.resolvedNByNGridDimension != nil
                        ? "checkmark.square.fill" : "square.grid.3x3"
                )
            }
            .accessibilityIdentifier("shotguide.camera.grid.nByN")
        }
    }

    private var gridSelectionTitle: String {
        var selections: [String] = []
        if let dimension = settings.resolvedNByNGridDimension {
            selections.append("\(dimension)×\(dimension)")
        } else if settings.gridPreset.isVisible {
            selections.append(gridPresetTitle(settings.gridPreset))
        }
        if let overlayGridSlot = settings.overlayGridSlot {
            selections.append(overlayGridSlot.title)
        }
        return selections.isEmpty ? cameraUIString("camera.grid.off") : selections.joined(separator: " + ")
    }

    private var gridSelectionSymbolName: String {
        isGridSelectionEmpty ? CameraGridPreset.off.symbolName : "square.grid.3x3.fill"
    }

    private func overlayGridSlotSymbolName(_ slot: CameraOverlayGridSlot) -> String {
        if settings.overlayGridSlot == slot { return "checkmark.square.fill" }
        return configuredOverlayGridSlots.contains(slot) ? "square.grid.3x3.fill" : "square.dashed"
    }

    private func overlayGridSlotAccessibilityValue(_ slot: CameraOverlayGridSlot) -> String {
        let shape = configuredOverlayGridSlots.contains(slot) ? "Shape saved" : "Shape empty"
        let photo = configuredOverlayPhotoSlots.contains(slot) ? "Album photo selected" : "No album photo"
        return "\(shape), \(photo)"
    }

    private func setGridPreset(_ preset: CameraGridPreset) {
        isGridSelectionPopoverPresented = false
        settings.gridPreset = preset
        settings.nByNGridDimension = nil
        CameraDiagnostics.shared.record("grid_preset_changed", fields: [
            "preset": preset.rawValue,
            "mode": mode.rawValue
        ])
        notifySettingsChanged()
    }

    private var isBuiltInGridSelectionEmpty: Bool {
        !settings.gridPreset.isVisible && settings.resolvedNByNGridDimension == nil
    }

    private var isGridSelectionEmpty: Bool {
        isBuiltInGridSelectionEmpty && settings.overlayGridSlot == nil
    }

    private var nByNGridTitle: String {
        if let dimension = settings.resolvedNByNGridDimension {
            return "N×N grid (\(dimension)×\(dimension))"
        }
        return "N×N grid"
    }

    private func setGridDimension(_ dimension: Int) {
        isGridSelectionPopoverPresented = false
        settings.nByNGridDimension = min(
            max(dimension, CameraGridLayerKind.minimumDimension),
            CameraGridLayerKind.maximumDimension
        )
        settings.gridPreset = .off
        notifySettingsChanged()
    }

    private func clearOverlayGridSelection() {
        isGridSelectionPopoverPresented = false
        settings.overlayGridSlot = nil
        notifySettingsChanged()
    }

    private func clearGridSelection() {
        isGridSelectionPopoverPresented = false
        settings.gridPreset = .off
        settings.nByNGridDimension = nil
        settings.overlayGridSlot = nil
        notifySettingsChanged()
    }

    private func gridPresetTitle(_ preset: CameraGridPreset) -> String {
        cameraUIString(preset.localizationKey)
    }
}

#Preview("Camera controls") {
    CameraControlsPreview()
        .background {
            LinearGradient(
                colors: [.gray.opacity(0.8), .black],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        }
}

/// Viewfinder brightness.
///
/// Screen brightness is the only thing that actually helps when the
/// viewfinder is unreadable outdoors. Exposure compensation - already in this
/// panel - changes the captured image instead, which does not make the screen
/// easier to see. This is scoped to the panel: the system level is captured
/// when the tile appears and restored when it disappears, so dismissing the
/// panel never leaves the device dimmed.
private struct ViewfinderBrightnessTile: View {
    @State private var brightness: CGFloat = -1
    @State private var systemBrightness: CGFloat?

    var body: some View {
        VStack(alignment: .leading, spacing: CameraSettingsUIStyle.rowSpacing) {
            Label {
                Text("Brightness  \(Int(round(resolved * 100)))%")
                    .font(CameraSettingsUIStyle.rowFont)
            } icon: {
                Image(systemName: "sun.max.fill")
            }
            Slider(
                value: Binding(
                    get: { resolved },
                    set: { setBrightness($0) }
                ),
                in: 0...1
            )
            .tint(.white)
            .accessibilityLabel("Viewfinder Brightness")
            .accessibilityIdentifier("shotguide.camera.viewfinderBrightness")
        }
        .padding(.horizontal, CameraSettingsUIStyle.rowHorizontalPadding)
        .padding(.vertical, CameraSettingsUIStyle.rowVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            .white.opacity(0.1),
            in: RoundedRectangle(cornerRadius: CameraSettingsUIStyle.cornerRadius, style: .continuous)
        )
        .onAppear {
            if systemBrightness == nil {
                systemBrightness = UIScreen.main.brightness
            }
            if brightness < 0 {
                brightness = UIScreen.main.brightness
            }
        }
        .onDisappear {
            if let systemBrightness {
                UIScreen.main.brightness = systemBrightness
            }
        }
    }

    private var resolved: CGFloat {
        brightness < 0 ? UIScreen.main.brightness : brightness
    }

    private func setBrightness(_ value: CGFloat) {
        brightness = value
        UIScreen.main.brightness = value
    }
}

private struct CameraControlsPreview: View {
    @State private var mode: CameraMode = .photo
    @State private var settings = ShotGuideCaptureSettings.default
    @State private var isRecording = false
    @State private var isExpanded = true

    var body: some View {
        CameraControlsView(
            mode: $mode,
            settings: $settings,
            isRecording: $isRecording,
            isExpanded: $isExpanded,
            onCapture: {},
            onFlipCamera: {},
            onGuides: {},
            onEdit: {}
        )
        .frame(maxHeight: .infinity)
    }
}
