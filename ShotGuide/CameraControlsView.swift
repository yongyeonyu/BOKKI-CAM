import enum CameraCore.CameraMode
import enum CameraCore.HorizonLockResponsiveness
import CameraCore
import enum CameraCore.CaptureOutputStoragePolicy
import enum CameraCore.MultiPhotoCompositionFOV
import CameraInteractionKit
import CameraMediaProcessing
import CameraUI
import MultiCameraModes
import enum DualCameraEngine.DualEncoderTopology
import enum DualCameraEngine.VideoEncodingQualityFloor
import enum DualCameraEngine.VideoPerformancePolicy
import VideoModes
import Foundation
import PhotosUI
import SwiftUI
import UIKit

private let cameraEnglishBundle: Bundle = {
    guard let path = Bundle.main.path(forResource: "en", ofType: "lproj"),
          let bundle = Bundle(path: path) else { return .main }
    return bundle
}()

func cameraUIString(_ key: String) -> String {
    cameraEnglishBundle.localizedString(forKey: key, value: key, table: nil)
}

/// TOPBAR2801: lays the top-bar icons out in one row with equal gaps. When the
/// ideal widths do not fit (e.g. iPhone 11-class 375pt screens) every item is
/// offered an equal share of the width instead of overflowing.
struct EvenlySpacedFittingRow: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
        let height = ideal.map(\.height).max() ?? 0
        let idealWidth = ideal.reduce(0) { $0 + $1.width }
        return CGSize(width: proposal.width ?? idealWidth, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
        let total = ideal.reduce(0) { $0 + $1.width }
        if total > bounds.width {
            let share = bounds.width / CGFloat(subviews.count)
            for (index, subview) in subviews.enumerated() {
                subview.place(at: CGPoint(x: bounds.minX + share * (CGFloat(index) + 0.5), y: bounds.midY),
                              anchor: .center, proposal: ProposedViewSize(width: share, height: bounds.height))
            }
            return
        }
        let gap = subviews.count > 1 ? (bounds.width - total) / CGFloat(subviews.count - 1) : 0
        var x = subviews.count > 1 ? bounds.minX : bounds.midX - total / 2
        for (index, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading,
                          proposal: ProposedViewSize(width: ideal[index].width, height: bounds.height))
            x += ideal[index].width + gap
        }
    }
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
        let factor = (minimumZoomFactor * 10).rounded() / 10
        guard factor.isFinite, factor > 0 else { return "—" }
        return "\(factor.formatted(.number.precision(.fractionLength(factor.rounded() == factor ? 0 : 1))))x"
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
    @State private var isStabilizationPopoverPresented = false
    @State private var isAperturePopoverPresented = false
    @State private var isGridSelectionPopoverPresented = false
    @State private var isVideoFormatPopoverPresented = false
    @State private var showLowPhotoResolutions = false
    @State private var timeLapseManualInterval = false
    @Binding var mode: CameraMode
    @Binding var settings: ShotGuideCaptureSettings
    @Binding var isRecording: Bool
    @Binding var isRecordingPaused: Bool
    @Binding var isExpanded: Bool

    let capability: CaptureCapability
    var apertureReadbackSource: CameraApertureReadbackSource? = nil
    var apertureReadbackGraph: ActiveCaptureGraph = .none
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
    let recordingControlPhase: RecordingControlPhase
    let recordingRestartQueued: Bool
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
    /// True when a non-default LUT is selected (selectedLUTIdentifier is not
    /// "identity"). Drives the LUT icon colour: white on the Apple default,
    /// yellow when a colour LUT is active.
    var lutIsActive: Bool = false
    @Binding var processingOptions: CameraProcessingOptions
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
    let videoCaptureCropSize: CGSize?
    let photoCaptureCropSize: CGSize?
    let multiVideoCapturePixelSizes: [MultiCamPreviewPane: CGSize]
    let orientationLock: CameraOrientationLock
    let onOrientationLockChanged: (CameraOrientationLock) -> Void

    let onLensStripFrameChanged: ((CGRect) -> Void)?

    private var visibleModes: [CameraMode] {
        let modes = availableModes.isEmpty ? [mode] : availableModes
        return modes.reduce(into: []) { result, candidate in
            let visible: CameraMode = candidate == .dualAspect ? .dualCapture : candidate
            if !result.contains(visible) { result.append(visible) }
        }
    }

    /// The current mode as it appears in `visibleModes`. `.dualAspect` is shown
    /// as `.dualCapture`, so a raw `firstIndex(of: mode)` would return nil for
    /// it — which collapsed every mode item to the viewport center (all behind
    /// the shutter, so none tappable). Mapping first keeps the picker indexable
    /// and the buttons hit-testable after any mode switch.
    private var pickerCurrentMode: CameraMode {
        let mapped: CameraMode = mode == .dualAspect ? .dualCapture : mode
        return visibleModes.contains(mapped) ? mapped : (visibleModes.first ?? mapped)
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
        apertureReadbackSource: CameraApertureReadbackSource? = nil,
        apertureReadbackGraph: ActiveCaptureGraph = .none,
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
        recordingControlPhase: RecordingControlPhase = .idle,
        recordingRestartQueued: Bool = false,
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
        lutIsActive: Bool = false,
        processingOptions: Binding<CameraProcessingOptions> = .constant(CameraProcessingOptions()),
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
        onOrientationLockChanged: @escaping (CameraOrientationLock) -> Void = { _ in },
        videoCaptureCropSize: CGSize? = nil,
        photoCaptureCropSize: CGSize? = nil,
        multiVideoCapturePixelSizes: [MultiCamPreviewPane: CGSize] = [:],
        onLensStripFrameChanged: ((CGRect) -> Void)? = nil
    ) {
        _mode = mode
        _settings = settings
        _isRecording = isRecording
        _isRecordingPaused = isRecordingPaused
        _isExpanded = isExpanded
        self.capability = capability
        self.apertureReadbackSource = apertureReadbackSource
        self.apertureReadbackGraph = apertureReadbackGraph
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
        self.recordingControlPhase = recordingControlPhase
        self.recordingRestartQueued = recordingRestartQueued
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
        self.lutIsActive = lutIsActive
        self._processingOptions = processingOptions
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
        self.videoCaptureCropSize = videoCaptureCropSize
        self.photoCaptureCropSize = photoCaptureCropSize
        self.multiVideoCapturePixelSizes = multiVideoCapturePixelSizes
        self.onLensStripFrameChanged = onLensStripFrameChanged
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
                if !modeSwitchOnly,
                   settings.whiteBalanceControlMode == .manual,
                   capability.supportsManualWhiteBalance {
                    topWhiteBalanceSlider
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                if !modeSwitchOnly,
                   settings.focusControlMode == .manual,
                   capability.supportsManualFocus {
                    topManualFocusSlider
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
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
            .overlayPreferenceValue(CameraExpandedPanelBoundsKey.self) { panelAnchor in
                if isExpanded, !modeSwitchOnly, let panelAnchor {
                    GeometryReader { dismissProxy in
                        Color.clear
                            .contentShape(
                                CameraSettingsOutsideShape(panelBounds: dismissProxy[panelAnchor]),
                                eoFill: true
                            )
                            .onTapGesture { isExpanded = false }
                            .accessibilityHidden(true)
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .safeAreaPadding(.top, 0)
        .dynamicTypeSize(.xSmall ... .xxxLarge)
        .animation(.snappy(duration: 0.24), value: isExpanded)
        .animation(.snappy(duration: 0.24), value: settings.whiteBalanceControlMode)
        .animation(.snappy(duration: 0.24), value: settings.focusControlMode)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(CameraUIAccessibilityID.controls)
    }

    private var topBar: some View {
        // RESROW1003: resolution lives beside the bottom lens readback. The
        // action bar and trailing codec/status/settings retain their positions.
        ZStack(alignment: .topLeading) {
            // Full-width action/menu bar.
            HStack(alignment: .center, spacing: 10) {
                topStatusGroup
                topActionCapsule
            }
            .frame(maxWidth: .infinity)
            .frame(height: CameraUIControlMetrics.topActionRowHeight)
            .padding(.horizontal, CameraUIControlMetrics.topBarContentHorizontalPadding)
            .background(.black.opacity(0.42), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.16), lineWidth: 1))

            // Format + frame chip + device status: pinned top-trailing, lifted
            // into the Dynamic Island band, to the RIGHT of the Island. Shows
            // codec (HEIF/JPEG/ProRAW or video codec), frame rate, and the
            // device-status icon on its right edge.
            // CRLAYT1006: equal slots, equal gaps and symmetric capsule insets.
            HStack(alignment: .center, spacing: CameraUIControlMetrics.trailingStatusSpacing) {
                topFormatTrailingControl
                resourceStatusButton
                // Settings gear: rightmost item of the trailing Island widget.
                Button {
                    withAnimation(.snappy(duration: 0.2)) { isExpanded.toggle() }
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .rotationEffect(.degrees(contentRotationDegrees))
                        .frame(width: CameraUIControlMetrics.trailingStatusItemSize,
                               height: CameraUIControlMetrics.trailingStatusItemSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isExpanded ? cameraUIString("camera.controls.hide") : cameraUIString("camera.controls.show"))
                .accessibilityIdentifier("shotguide.camera.settings")
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, CameraUIControlMetrics.trailingStatusHorizontalPadding)
            .background(.black.opacity(0.42), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.16), lineWidth: 1))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("shotguide.camera.trailingStatusGroup")
            .offset(y: -46)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.top, 0)
        .padding(.horizontal, CameraUIControlMetrics.topBarOuterMargin)
        .padding(.bottom, CameraUIControlMetrics.topBarBottomSpacing)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.camera.topBar")
    }

    // Manual white-balance sliders shown directly under the top bar when the
    // top-bar WB menu is set to Manual. Reuses the same bindings as the
    // (removed) settings-panel sliders so state and behavior are unchanged.
    private var topWhiteBalanceSlider: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "thermometer.medium")
                Text("\(Int(settings.whiteBalanceTemperature))K")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .frame(width: 44, alignment: .leading)
                Slider(value: whiteBalanceTemperatureBinding, in: 2_000...10_000, step: 50)
                    .tint(.white)
                    .accessibilityLabel(cameraUIString("camera.accessibility.whiteBalanceTemperature"))
            }
            HStack(spacing: 6) {
                Image(systemName: "slider.horizontal.3")
                Text(String(Int(settings.whiteBalanceTint)))
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .frame(width: 32, alignment: .leading)
                Slider(value: whiteBalanceTintBinding, in: -150...150, step: 1)
                    .tint(.white)
                    .accessibilityLabel(cameraUIString("camera.accessibility.whiteBalanceTint"))
            }
            Button {
                settings.whiteBalanceControlMode = .automatic
                notifySettingsChanged()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
            }
            .accessibilityLabel("Close white balance")
            .accessibilityIdentifier("shotguide.camera.whiteBalance.manualSlider.close")
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.black.opacity(0.42), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.16), lineWidth: 1))
        .padding(.horizontal, CameraUIControlMetrics.topBarOuterMargin)
        .padding(.bottom, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.camera.whiteBalance.manualSlider")
    }

    // Manual focus slider shown directly under the top bar when the top-bar
    // Focus menu is set to Manual. Reuses the same binding as the (removed)
    // settings-panel slider so state and behavior are unchanged.
    private var topManualFocusSlider: some View {
        HStack(spacing: 8) {
            Image(systemName: "viewfinder")
            Text("\(Int(settings.manualFocusPosition * 100))%")
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .frame(width: 40, alignment: .leading)
            Slider(value: manualFocusBinding, in: 0...1, step: 0.005)
                .tint(.white)
                .accessibilityLabel(cameraUIString("camera.accessibility.manualFocus"))
            Button {
                settings.focusControlMode = .automatic
                notifySettingsChanged()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
            }
            .accessibilityLabel("Close focus")
            .accessibilityIdentifier("shotguide.camera.focus.manualSlider.close")
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.black.opacity(0.42), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.16), lineWidth: 1))
        .padding(.horizontal, CameraUIControlMetrics.topBarOuterMargin)
        .padding(.bottom, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.camera.focus.manualSlider")
    }

    // Status items that stay in the action-menu capsule.
    private var topStatusGroup: some View {
        HStack(alignment: .center, spacing: 4) {
            exposureStatus
            if isCaptureReady {
                captureReadyIndicator
            }
        }
        .frame(height: 38)
        .fixedSize(horizontal: true, vertical: false)
    }

    private var resourceStatusButton: some View {
        Button(action: onResourceStatus) {
            Image(systemName: resourceHealth.statusSymbolName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(resourceStatusColor)
                .rotationEffect(.degrees(contentRotationDegrees))
                .frame(width: CameraUIControlMetrics.trailingStatusItemSize,
                       height: CameraUIControlMetrics.trailingStatusItemSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(width: CameraUIControlMetrics.trailingStatusItemSize,
               height: CameraUIControlMetrics.trailingStatusItemSize)
        .accessibilityIdentifier("shotguide.resource.status")
        .accessibilityLabel("Device status")
        .accessibilityValue(resourceHealth.accessibilityValue)
    }

    private func stabilizationChoiceTitle(_ choice: VideoStabilizationChoice) -> String {
        switch choice {
        case .off: "EIS Off"
        case .auto: "EIS On"
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        case .action: settings.horizonLockMode.isEnabled ? "Action · Unavailable with Horizon Lock" : "Action"
        }
    }

    private func stabilizationModeTitle(_ rawValue: Int) -> String {
        switch rawValue {
        case -1: "Auto"
        case 0: "Off"
        case 1: "Standard"
        case 2: "Cinematic"
        case 3: "Cinematic Extended"
        case 4: "Preview Optimized"
        case 5: "Cinematic Extended Enhanced"
        case 6: "Low Latency"
        default: "Unknown"
        }
    }

    private func stabilizationStatusText(_ status: VideoStabilizationStatus?) -> String {
        guard let status else { return "Pending" }
        let active = status.activeModeRawValue.map(stabilizationModeTitle) ?? "Pending"
        if !status.isSupported { return "Unavailable for this sensor and format · \(active)" }
        return status.isApplied ? active : "\(active) · Pending"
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
    private var captureFormatReadback: some View {
        if mode.requiresVideoRecording && settings.usesMultiCamSession {
            dualVideoSummaryControl
        } else {
            singleCameraFormatChip
        }
    }

    // RESROW1003: compact bottom readback of resolution (video adds FPS).
    // Values are still changed from the settings panel.
    private var singleCameraFormatChip: some View {
        let isVideo = mode.requiresVideoRecording && !settings.usesMultiCamSession
        let label: String = isVideo
            ? "\(currentVideoResolutionTitle) · \(currentVideoFrameRateTitle)"
            : photoResolutionTitle
        return Text(label)
            .font(.caption2.weight(.semibold).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.72)
            .allowsTightening(true)
            .foregroundStyle(.white.opacity(0.82))
            .accessibilityIdentifier("shotguide.camera.resolutionChip")
            .accessibilityLabel("\(cameraUIString("camera.menu.resolution")), \(label)")
    }

    /// Right-of-Dynamic-Island chip: capture format (codec) — read-only display.
    @ViewBuilder
    private var topFormatTrailingControl: some View {
        let text: String = {
            if mode.requiresVideoRecording {
                // All video-recording modes (video, creator, multi-camera)
                // share settings.videoCodec — show it in the trailing widget.
                return settings.videoCodec.rawValue.uppercased()
            }
            if mode.isPhotoMode {
                return photoCodecTitle
            }
            return ""
        }()
        if !text.isEmpty {
            Text(text)
                .font(.system(size: 9, weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .foregroundStyle(.white)
                .frame(width: CameraUIControlMetrics.trailingStatusItemSize,
                       height: CameraUIControlMetrics.trailingStatusItemSize)
                .accessibilityLabel("Format \(text)")
                .accessibilityIdentifier("shotguide.camera.formatTrailing")
        }
    }

    @ViewBuilder
    private var topFormatTrailingControl_OLD_UNUSED: some View {
        EmptyView()
    }

    private var dualVideoSummaryControl: some View {
        VStack(alignment: .center, spacing: 1) {
            Text(dualVideoSummaryLine(for: .front))
            Text(dualVideoSummaryLine(for: .back))
        }
        .font(.caption2.weight(.semibold).monospacedDigit())
        .lineLimit(1)
        .minimumScaleFactor(0.72)
        .foregroundStyle(.white.opacity(0.82))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("camera.dual.video.format.summary")
        .accessibilityLabel(
            "\(cameraUIString("camera.accessibility.videoFormat")), "
                + "\(dualVideoSummaryLine(for: .front)), "
                + "\(dualVideoSummaryLine(for: .back))"
        )
    }

    private func dualVideoSummaryLine(for side: DualCaptureCameraSide) -> String {
        // Short F / R labels distinguish both streams in the bottom readback.
        let title = side == .front ? "F" : "R"
        let pane: MultiCamPreviewPane = side == .front ? .front : .back
        if settings.usesMultiCamSession {
            guard let size = multiVideoCapturePixelSizes[pane], size.width > 0, size.height > 0 else {
                return "\(title) Pending · \(dualFrameRateTitle(for: side))"
            }
            return "\(title) \(Int(size.width)) × \(Int(size.height)) · \(dualFrameRateTitle(for: side))"
        }
        return "\(title) \(dualResolutionTitle(for: side)) · \(dualFrameRateTitle(for: side))"
    }

    private var exposureStatus: some View {
        ExposureStatusControl(
            title: "\(cameraUIString("camera.status.ev")) \(exposureText)",
            accessibilityValue: "\(cameraUIString("camera.accessibility.exposureValue")) \(exposureText)",
            binding: exposureBinding,
            resetAction: { settings.exposureBias = 0; notifySettingsChanged() },
            disabled: settings.exposureControlMode == .manual
        )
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
                .rotationEffect(.degrees(contentRotationDegrees))
                // TOPPOS1001: anchor the popup to the full menu row, not the icon.
                .frame(height: 38)
                .contentShape(Rectangle())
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
            .cameraTopPopoverSurface()
        }
        .accessibilityLabel(cameraUIString("camera.grid.title"))
        .accessibilityValue(gridSelectionTitle)
        .accessibilityIdentifier("shotguide.camera.grid")
    }

    private var aperturePopoverButton: some View {
        CameraLiveApertureButton(settings: $settings, isPresented: $isAperturePopoverPresented,
            isRecording: isRecording, capability: capability,
            editingBinding: mode == .cinematic ? cinematicApertureBinding : softwareApertureBinding,
            editingRange: mode == .cinematic ? cinematicApertureRange : softwareApertureRange,
            cinematicDefault: cinematicDefaultAperture, rotationDegrees: contentRotationDegrees,
            source: apertureReadbackSource, graph: apertureReadbackGraph,
            alignLens: alignLensForHardwareAperture, notifySettingsChanged: notifySettingsChanged)
    }

    private var stabilizationPopoverButton: some View {
        Button {
            isStabilizationPopoverPresented.toggle()
        } label: {
            Image(systemName: settings.effectiveVideoStabilizationChoice == .off
                ? "hand.raised" : "hand.raised.fill")
                .foregroundStyle(settings.effectiveVideoStabilizationChoice == .off ? .white : .yellow)
                .rotationEffect(.degrees(contentRotationDegrees))
                .frame(width: 32, height: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Use the surrounding icon spacing without moving the adjacent controls.
        .padding(.horizontal, -6)
        .popover(isPresented: $isStabilizationPopoverPresented,
                 attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
            CameraBoundedScrollContent(maxHeight: boundedPopoverHeight) {
                CameraStabilizationSettingsPanel(
                    settings: $settings,
                    isRecording: $isRecording,
                    isStabilizationPopoverPresented: $isStabilizationPopoverPresented,
                    capability: capability,
                    stabilizationChoiceTitle: stabilizationChoiceTitle,
                    stabilizationModeTitle: stabilizationModeTitle,
                    stabilizationStatusText: stabilizationStatusText,
                    notifySettingsChanged: notifySettingsChanged
                )
            }
            .cameraTopPopoverSurface()
        }
        .accessibilityLabel("EIS")
        .accessibilityValue(settings.effectiveVideoStabilizationChoice == .off ? "Off" : "On")
        .accessibilityIdentifier("shotguide.camera.shakeStabilization")
    }

    /// Enhanced microphone is offered in the recording modes that route audio
    /// through the capture pipeline: standard video, cinematic, and the
    /// multi-cam modes (creator, dual capture).
    private var enhancedMicrophoneModeSupported: Bool {
        mode == .video || mode == .cinematic || mode == .creator || mode == .dualCapture
    }

    /// APRALL2801: the aperture control is offered in every capture mode. In
    /// Cinematic it drives the hardware simulated aperture; in Photo, Portrait,
    /// Video and the multi-camera modes it drives a software background blur.
    private var apertureControlSupported: Bool {
        if mode == .cinematic { return capability.supportsCinematic }
        // SPTVID2801: spatial (stereo pair) capture must keep
        // system exposure; a custom lens-aperture exposure reset media services.
        if mode == .spatialVideo { return false }
        return true
    }

    /// Software aperture range and default for non-Cinematic modes.
    private var softwareApertureRange: ClosedRange<Double> {
        // APRALL2801: on hardware with a physical variable aperture, the slider
        // spans the real lens range; otherwise the software blur f-stop range.
        let hardware = capability.hardwareApertureStatus
        if hardware.isSupported, hardware.minimumAperture.isFinite, hardware.maximumAperture.isFinite,
           hardware.minimumAperture > 0, hardware.maximumAperture >= hardware.minimumAperture {
            return Double(hardware.minimumAperture)...Double(hardware.maximumAperture)
        }
        return SoftwareApertureRenderer.minimumFNumber...SoftwareApertureRenderer.maximumFNumber
    }
    private var softwareApertureBinding: Binding<Double> {
        Binding(
            get: {
                min(max(mode == .portrait && !capability.hardwareApertureStatus.isSupported
                    ? settings.portraitEffects.sanitizedApertureFNumber
                    : Double(settings.simulatedAperture), softwareApertureRange.lowerBound),
                    softwareApertureRange.upperBound)
            },
            set: {
                let clamped = min(max($0, softwareApertureRange.lowerBound), softwareApertureRange.upperBound)
                // APRDET1006: both paths accept continuous values; clamp to the
                // reported lens range without reducing fine edits to f-stops.
                let hardware = capability.hardwareApertureStatus
                let resolved = hardware.isSupported
                    ? Double(hardware.snapped(Float(clamped)))
                    : clamped
                // APRFIX1015: one binding write submits one complete edit. Separate
                // writes can race an asynchronous format preflight using old settings.
                var updated = settings
                if !updated.softwareApertureEnabled,
                   !(mode == .portrait && !hardware.isSupported) {
                    alignLensForHardwareAperture(&updated)
                }
                updated.simulatedAperture = Float(resolved)
                updated.softwareApertureEnabled = true
                if mode == .portrait && !hardware.isSupported {
                    updated.portraitEffects.apertureFNumber = resolved
                    updated.portraitEffects.backgroundBlurEnabled = true
                }
                settings = updated
                notifySettingsChanged()
            }
        )
    }

    /// APRLNS2801: turning the aperture on moves to the sensor with a physical
    /// variable aperture (and its zoom) when the current one has none. A virtual
    /// multi-lens device keeps its lens and zooms to that sensor's native factor;
    /// a fixed-aperture physical lens switches to the supporting physical lens.
    private func alignLensForHardwareAperture() {
        var updated = settings
        alignLensForHardwareAperture(&updated)
        settings = updated
    }

    private func alignLensForHardwareAperture(_ candidate: inout ShotGuideCaptureSettings) {
        guard mode != .cinematic,
              let target = availableLenses.first(where: {
                  $0.supportsVariableAperture && !$0.isVirtualDevice && $0.position == candidate.position
              }) else { return }
        let current = availableLenses.first { $0.id == candidate.lensID && $0.position == candidate.position }
        if let current, !current.isVirtualDevice {
            guard !current.supportsVariableAperture else { return }
            candidate.lensID = target.id
        }
        candidate.zoomFactor = target.minimumZoomFactor
    }

    private var topActionCapsule: some View {
        // Keep the same top-bar slots across modes. Cinematic uses the inactive
        // Live Photo slot for aperture, so adding it does not crowd other controls.
        let livePhotoSupported = capability.supportsLivePhoto && mode.isPhotoMode && settings.photoCodec != .raw
        let timerSupported = mode.isPhotoMode
        // PHZLOCK91E: Horizon Lock is now offered in photo modes too. Video
        // uses the per-frame pipeline; photo modes level the still post-capture
        // (rotate + crop by the shutter-time roll). Shake stabilization stays
        // video-only (it needs the live capture connection).
        let horizonSupported = settings.singleCameraMode == .video || mode == .cinematic
            || settings.usesMultiCamSession || mode.isPhotoMode
        let shakeSupported = VideoModeStabilizationPolicy.supportsUserChoice(for: mode)
        let micSupported = enhancedMicrophoneModeSupported

        return EvenlySpacedFittingRow {
            // 1. Flash / torch
            Button(action: cycleLightMode) {
                Image(systemName: lightEnabled ? "bolt.fill" : "bolt.slash")
                    .rotationEffect(.degrees(contentRotationDegrees))
            }
            .accessibilityLabel(lightAccessibilityLabel)
            .disabled(!currentLightSupported)
            .opacity(currentLightSupported ? 1 : 0.3)

            // 2. Aperture (Cinematic = hardware simulated aperture; other modes =
            // APRALL2801 software depth-of-field) + Live Photo where supported.
            if apertureControlSupported {
                aperturePopoverButton
            }
            if mode != .cinematic {
                Button {
                    settings.livePhotoEnabled.toggle()
                    if settings.livePhotoEnabled, mode.isPhotoMode, settings.horizonLockMode.isEnabled {
                        settings.horizonLockMode = .off
                    }
                    notifySettingsChanged()
                } label: {
                    Image(systemName: settings.livePhotoEnabled ? "livephoto" : "livephoto.slash")
                        .rotationEffect(.degrees(contentRotationDegrees))
                }
                .accessibilityLabel(settings.livePhotoEnabled ? cameraUIString("camera.livePhoto.on") : cameraUIString("camera.livePhoto.off"))
                .disabled(!livePhotoSupported || isRecording)
                .opacity(livePhotoSupported ? 1 : 0.3)
            }

            // 3. Timer
            CameraTopSelectionMenu(
                title: cameraUIString("camera.control.timer"),
                selected: Int(settings.timerDuration),
                options: [0, 3, 10],
                optionTitle: { seconds in
                    seconds == 0 ? cameraUIString("camera.value.off")
                        : "\(seconds)\(cameraUIString("camera.value.seconds"))"
                },
                onSelect: { seconds in
                    settings.timerDuration = TimeInterval(seconds)
                    notifySettingsChanged()
                }
            ) {
                Image(systemName: "timer")
                    .foregroundStyle(settings.timerDuration > 0 ? .yellow : .white)
                    .rotationEffect(.degrees(contentRotationDegrees))
            }
            .accessibilityLabel(cameraUIString("camera.control.timer"))
            .accessibilityValue(settings.timerDuration == 0
                ? cameraUIString("camera.value.off")
                : "\(Int(settings.timerDuration))\(cameraUIString("camera.value.seconds"))")
            .accessibilityIdentifier("shotguide.camera.timer")
            .disabled(!timerSupported || isRecording)
            .opacity(timerSupported ? 1 : 0.3)

            // 4. Horizon Lock
            Button {
                settings.horizonLockMode = settings.horizonLockMode.isEnabled ? .off : .lock360
                // PHHZLV2801: a Live Photo still cannot be levelled (its paired
                // movie would no longer match), so photo Horizon Lock turns it off.
                if settings.horizonLockMode.isEnabled, mode.isPhotoMode { settings.livePhotoEnabled = false }
                notifySettingsChanged()
            } label: {
                Image(systemName: settings.horizonLockMode.isEnabled ? "level.fill" : "level")
                    .foregroundStyle(settings.horizonLockMode.isEnabled ? .yellow : .white)
                    .rotationEffect(.degrees(contentRotationDegrees))
            }
            .accessibilityLabel("Horizon Lock")
            .accessibilityValue(settings.horizonLockMode.isEnabled ? "on" : "off")
            .accessibilityIdentifier("shotguide.camera.horizonLock")
            .disabled(!horizonSupported || isRecording)
            .opacity(horizonSupported ? 1 : 0.3)

            // 5. Stabilization has full-row choices and a separate status footer.
            stabilizationPopoverButton
                .disabled(!shakeSupported || isRecording)
                .opacity(shakeSupported ? 1 : 0.3)

            // 6. Enhanced Microphone
            Button {
                settings.enhancedMicrophoneEnabled.toggle()
                notifySettingsChanged()
            } label: {
                Image(systemName: settings.enhancedMicrophoneEnabled ? "mic.badge.plus" : "mic")
                    .foregroundStyle(settings.enhancedMicrophoneEnabled ? .yellow : .white)
                    .rotationEffect(.degrees(contentRotationDegrees))
            }
            .accessibilityLabel("Enhanced Microphone")
            .accessibilityValue(settings.enhancedMicrophoneEnabled ? "on" : "off")
            .accessibilityIdentifier("shotguide.camera.enhancedMic")
            .disabled(!micSupported || isRecording)
            .opacity(micSupported ? 1 : 0.3)

            // 7. LUT / color filter (always available)
            Button(action: onLUT) {
                Image(systemName: "camera.filters")
                    .foregroundStyle(lutIsActive ? .yellow : .white)
                    .rotationEffect(.degrees(contentRotationDegrees))
            }
            .accessibilityLabel(cameraUIString("camera.accessibility.colorFilter"))
            .accessibilityIdentifier("shotguide.camera.lut")

            // 7b. Focus
            CameraTopSelectionMenu(
                title: "Focus",
                selected: settings.focusControlMode,
                options: CaptureFocusControlMode.allCases,
                optionTitle: { $0 == .automatic ? cameraUIString("camera.value.automatic") : cameraUIString("camera.value.manual") },
                onSelect: { choice in
                    settings.focusControlMode = choice
                    notifySettingsChanged()
                }
            ) {
                Image(systemName: settings.focusControlMode == .manual ? "camera.metering.spot" : "viewfinder")
                    .foregroundStyle(settings.focusControlMode == .manual ? .yellow : .white)
                    .rotationEffect(.degrees(contentRotationDegrees))
            }
            .accessibilityLabel("Focus")
            .accessibilityValue(settings.focusControlMode == .manual ? "manual" : "automatic")
            .accessibilityIdentifier("shotguide.camera.focus")
            .disabled(!capability.supportsManualFocus)
            .opacity(capability.supportsManualFocus ? 1 : 0.3)

            // 7c. White balance
            CameraTopSelectionMenu(
                title: "White Balance",
                selected: settings.whiteBalanceControlMode,
                options: CaptureWhiteBalanceControlMode.allCases,
                optionTitle: whiteBalanceModeTitle,
                onSelect: { choice in
                    settings.whiteBalanceControlMode = choice
                    notifySettingsChanged()
                }
            ) {
                Image(systemName: "circle.lefthalf.filled")
                    .foregroundStyle(settings.whiteBalanceControlMode != .automatic ? .yellow : .white)
                    .rotationEffect(.degrees(contentRotationDegrees))
            }
            .accessibilityLabel("White Balance")
            .accessibilityValue(whiteBalanceModeTitle(settings.whiteBalanceControlMode))
            .accessibilityIdentifier("shotguide.camera.whiteBalance")
            .disabled(!capability.supportsManualWhiteBalance)
            .opacity(capability.supportsManualWhiteBalance ? 1 : 0.3)

            // 8. Grid overlay (always available)
            gridSelectionPopoverButton

            // Settings gear moved to the top-trailing Dynamic Island widget
            // (see topBar trailing chip). Removed from the action capsule.
        }
        .font(.system(size: 16, weight: .semibold))
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .frame(height: 38)
        .animation(.easeInOut(duration: 0.2), value: contentRotationDegrees)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(cameraUIString("camera.accessibility.controls"))
        .accessibilityIdentifier("shotguide.camera.topActions")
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
                .accessibilityIdentifier("shotguide.camera.output.storagePolicy")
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
                if settings.usesMultiCamSession {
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

                    VStack(alignment: .leading, spacing: 6) {
                        Toggle(
                            LocalizedStringKey("camera.processing.backgroundComposition"),
                            isOn: Binding(
                                get: { CameraModeSettingsStore.backgroundCompositionEnabled },
                                set: { enabled in
                                    CameraModeSettingsStore.backgroundCompositionEnabled = enabled
                                    settings.backgroundCompositionEnabled = enabled
                                    notifySettingsChanged()
                                }
                            )
                        )
                        .accessibilityIdentifier("shotguide.camera.backgroundComposition")
                        Text(LocalizedStringKey("camera.processing.backgroundComposition.detail"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .disabled(isRecording)
                }
                if mode.isPhotoMode {
                    photoCameraControls
                } else {
                    // Exposure is controlled from the top-bar EV control; the
                    // duplicate settings-menu tile was removed.
                    videoFormatControls
                    if mode == .cinematic {
                        cinematicControls
                    }
                }
                if showsProControls {
                    proControls
                }
                // Advanced Settings merged into this panel (button removed).
                // Processing Quality and Color Style were the merged extras but
                // are removed at the user's request (Color Style also crashed on
                // tap and the color-tint feature is non-essential).

                actionButton(
                    title: cameraUIString("camera.diagnostics.save"),
                    symbol: "icloud.and.arrow.up",
                    action: onDiagnostics
                )
                .accessibilityIdentifier("button.camera.export_diagnostics")

                HStack {
                    Text("Version")
                    Spacer()
                    Text("\(AppVersionInfo.current.version) (\(AppVersionInfo.current.build))")
                        .foregroundStyle(.white.opacity(0.6))
                }
                .font(CameraSettingsUIStyle.rowFont)
                .accessibilityIdentifier("shotguide.camera.about.version")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
        .frame(height: maxHeight)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .accessibilityIdentifier(CameraUIAccessibilityID.expandedPanel)
        .accessibilityAction(.escape) { isExpanded = false }
        .anchorPreference(key: CameraExpandedPanelBoundsKey.self, value: .bounds) { $0 }
        .padding(.horizontal, 12)
        .padding(.bottom, CameraUIControlMetrics.expandedPanelBottomSpacing)
    }

    private var photoCameraControls: some View {
        VStack(spacing: CameraSettingsUIStyle.sectionSpacing) {
            // Flash, Timer and Live Photo live in the top bar; removed here to
            // avoid duplicating those controls in the settings menu.
            if mode == .portrait {
                PortraitBackgroundControls(settings: $settings, onSettingsChanged: notifySettingsChanged)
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

    private var lensStripPresets: [CameraZoomPreset] {
        let existing = capability.zoomPresets.isEmpty
            ? [CameraZoomPreset(factor: settings.zoomFactor)] : capability.zoomPresets
        guard mode == .video || mode.isPhotoMode else { return existing }
        let physical = availableLenses.filter { !$0.isVirtualDevice && $0.position == settings.position }
        return CameraZoomPreset.mergingPhysicalLenses(existing, lenses: physical)
    }

    private var lensStrip: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach(lensStripPresets) { preset in
                    Button {
                        var updated = settings
                        if mode == .photo,
                           let lens = availableLenses.filter({
                               !$0.isVirtualDevice && $0.position == settings.position
                                   && $0.minimumZoomFactor <= preset.factor + 0.01
                           }).max(by: { $0.minimumZoomFactor < $1.minimumZoomFactor }) {
                            updated.lensID = lens.id
                        } else if mode == .video || mode.isPhotoMode,
                           let lens = availableLenses.first(where: {
                               !$0.isVirtualDevice && $0.position == settings.position
                                   && ($0.minimumZoomFactor * 10).rounded() / 10 == preset.factor
                           }) {
                            updated.lensID = lens.id
                        }
                        updated.zoomFactor = preset.factor
                        settings = updated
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
                    .disabled(isRecording && (mode == .video || mode.isPhotoMode)
                        && availableLenses.contains {
                            !$0.isVirtualDevice && $0.position == settings.position
                                && $0.id != settings.lensID
                                && ($0.minimumZoomFactor * 10).rounded() / 10 == preset.factor
                        })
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
        .frame(maxWidth: .infinity)
        // PRVZM1015A: separate zoom labels from the preview edge.
        .offset(y: 12)
        .onGeometryChange(for: CGRect.self) { geometry in
            geometry.frame(in: .named(SensorPreviewMenuLayout.coordinateSpace))
        } action: { frame in
            onLensStripFrameChanged?(frame)
        }
        .disabled(isRecording)
    }

    // RESROW1003: center the combined content, with resolution to the right of
    // the existing lens description. This also reserves room for two streams.
    private var captureInfoRow: some View {
        HStack(alignment: .center, spacing: 10) {
            if !settings.usesMultiCamSession,
               [.cinematic, .video, .photo, .portrait, .spatialVideo, .pano].contains(mode) {
                Text(cinematicZoomReadbackTitle)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .allowsTightening(true)
                    .accessibilityLabel(cameraUIString("camera.cinematic.zoomReadback"))
                    .accessibilityValue(cinematicZoomReadbackAccessibilityValue)
                    .accessibilityIdentifier("shotguide.camera.cinematic.zoomReadback")
            }
            captureFormatReadback
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .frame(minHeight: 28)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.camera.captureInfoRow")
    }

    private var topLeftFormatPopover: some View {
        CameraFormatSettingsPanel(
            mode: $mode,
            settings: $settings,
            isRecording: $isRecording,
            isVideoFormatPopoverPresented: $isVideoFormatPopoverPresented,
            showLowPhotoResolutions: $showLowPhotoResolutions,
            capability: capability,
            outputIsPortrait: outputIsPortrait,
            videoResolutionLabel: videoResolutionLabel,
            resolutionOnly: Self.resolutionOnly,
            notifySettingsChanged: notifySettingsChanged
        )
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
                        .disabled(settings.usesMultiCamSession && codec == .proRes422)
                    }
                }
                if mode == .video || mode == .timeLapse {
                    settingMenu(title: "Interval", value: settings.timeLapseIntervalSeconds <= 0 ? (mode == .video ? "Off" : "Auto") : "\(timeLapseIntervalTitle(settings.timeLapseIntervalSeconds))") {
                        Button(mode == .video ? "Off" : "Auto") {
                            timeLapseManualInterval = false
                            settings.timeLapseIntervalSeconds = 0
                            notifySettingsChanged()
                        }
                        ForEach([1.0, 2, 5, 10, 30], id: \.self) { interval in
                            Button(timeLapseIntervalTitle(interval)) {
                                timeLapseManualInterval = false
                                settings.timeLapseIntervalSeconds = interval
                                notifySettingsChanged()
                            }
                        }
                    }
                }
            }
            if settings.usesMultiCamSession {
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
                // Focus and White Balance moved to the top action bar
                // (shotguide.camera.focus / .whiteBalance). Removed from here.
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

            if settings.position == .front || settings.usesMultiCamSession {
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

            // Manual focus slider moved under the top bar
            // (shotguide.camera.focus.manualSlider). Removed from here.

            // Manual white-balance sliders moved under the top bar
            // (shotguide.camera.whiteBalance.manualSlider). Removed from here.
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
                    let flipButtonWidth: CGFloat = 52
                    let flipButtonCenter = proxy.size.width - 22 - flipButtonWidth / 2
                    let adjacentCenter = proxy.size.width / 2 + CameraUIControlMetrics.modeItemStride
                    let availableTextWidth = max(0, 2 * (flipButtonCenter - adjacentCenter - flipButtonWidth / 2 - 2))
                    let textScale = min(1, max(0.7, availableTextWidth / CameraUIControlMetrics.modeTextWidth))
                    let isBehindFlip = abs(itemCenter - flipButtonCenter)
                        < (CameraUIControlMetrics.modeTextWidth * textScale + flipButtonWidth) / 2
                    let albumButtonCenter: CGFloat = 22 + 52 / 2
                    let isBehindAlbum = abs(itemCenter - albumButtonCenter)
                        < (CameraUIControlMetrics.modeTextWidth * textScale + 52) / 2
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
                        .scaleEffect(x: textScale, y: 1)
                        .opacity(isBehindShutter || isBehindFlip || isBehindAlbum ? 0 : 1)
                    }
                    .buttonStyle(.plain)
                    .opacity(isFullyVisible ? 1 : 0)
                    .allowsHitTesting(!isBehindShutter && !isBehindFlip && !isBehindAlbum && selectionProgress < 0.9 && isFullyVisible)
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
                    .accessibilityHidden(isBehindAlbum)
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
        guard let currentIndex = visibleModes.firstIndex(of: pickerCurrentMode),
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
        guard let currentIndex = visibleModes.firstIndex(of: pickerCurrentMode) else {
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
            contentRotationDegrees: contentRotationDegrees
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
                    ? .video(isRecording: recordingControlPhase == .starting
                        || (isRecording && recordingControlPhase != .finishing))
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
                },
            including: RecordingCaptureActionPolicy.enablesQuickTakeGesture(
                isPhotoMode: mode.isPhotoMode, supported: capability.supportsQuickTake,
                phase: recordingControlPhase, gestureAlreadyActive: quickTakeGestureStarted) ? .all : .none
        )
        .simultaneousGesture(bottomButtonModeDragGesture, including: .all)
        .disabled(isCaptureDisabled)
        .opacity(isCaptureDisabled ? 0.5 : 1)
        .accessibilityLabel(
            recordingControlPhase == .starting ? "Cancel recording start"
                : recordingControlPhase == .finishing ? "Restart recording"
                : (mode.usesVideoShutter || isRecording)
                ? (isRecording ? cameraUIString("camera.recording.stop") : cameraUIString("camera.recording.start"))
                : cameraUIString("camera.capture.photo")
        )
        .accessibilityHint(
            (mode.usesVideoShutter || isRecording)
                ? cameraUIString("camera.capture.videoHint")
                : cameraUIString("camera.capture.photoHint")
        )
        .accessibilityValue(recordingRestartQueued ? "restart_queued"
            : (recordingControlPhase == .idle ? (isCaptureDisabled ? "busy" : "idle") : recordingControlPhase.rawValue))
        .accessibilityIdentifier(CameraUIAccessibilityID.capture)
    }

    private var bottomControls: some View {
        VStack(spacing: 16) {
            if !settings.usesMultiCamSession && mode != .multiPhoto {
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
            .overlay(alignment: .top) {
                captureInfoRow
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(height: 28, alignment: .bottom)
                    .offset(y: -12)
                    .allowsHitTesting(false)
                    .accessibilityHidden(modeSwitchOnly)
            }
            .background(alignment: .center) {
                RoundedRectangle(
                    cornerRadius: CameraUIControlMetrics.bottomControlsCornerRadius,
                    style: .continuous
                )
                    .fill(.black.opacity(0.42))
                    .frame(height: 112)
                    .padding(.horizontal, 8)
                    .offset(y: 3)
                    .allowsHitTesting(false)
            }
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
            height: settings.usesMultiCamSession || mode == .multiPhoto
                ? ShotGuideCameraControlMetrics.multiCameraBottomControlsHeight
                : CameraUIControlMetrics.bottomControlsHeight
        )
        .offset(y: bottomControlsVerticalOffset)
        // HUDREC1009: empty control space lets through HUD widget editing.
    }

    private var bottomControlsVerticalOffset: CGFloat {
        CameraUIControlMetrics.bottomControlsVerticalOffset + 14
    }

    private var bottomBar: some View {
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
                .padding(.horizontal, 22)
            } else {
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
        Text(recordingControlTitle ?? displayedShutterMode.controlTitle)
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

    private var recordingControlTitle: String? {
        let korean = Locale.preferredLanguages.first?.hasPrefix("ko") == true
        switch recordingControlPhase {
        case .starting: return korean ? "시작 중" : "Starting"
        case .finishing: return recordingRestartQueued
            ? (korean ? "재촬영 대기" : "Restart queued")
            : (korean ? "재촬영" : "Restart")
        default: return nil
        }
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
        if interval >= 60 {
            let minutes = interval / 60
            return minutes == minutes.rounded() ? "\(Int(minutes))m" : String(format: "%.1fm", minutes)
        }
        return interval == interval.rounded() ? "\(Int(interval))s" : String(format: "%.1fs", interval)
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
                .cameraTopPopoverSurface(opensBelow: false)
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

    private var showsProControls: Bool {
        mode != .cinematic
            && !settings.usesMultiCamSession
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

    private func processingQualityTitle(_ quality: CameraProcessingQuality) -> String {
        switch quality {
        case .economy: return "Economy"
        case .balanced: return "Balanced"
        case .enhanced: return "Enhanced"
        case .maximum: return "Maximum"
        }
    }

    private func processingStyleTitle(_ style: CameraProcessingStyle) -> String {
        switch style {
        case .natural: return "Natural"
        case .warm: return "Warm"
        case .cool: return "Cool"
        case .highContrast: return "High Contrast"
        case .monochrome: return "Monochrome"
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
        let requested = cinematicApertureBinding.wrappedValue
        let applied = cinematicAppliedAperture
        let requestedTitle = ApertureControlScale.title(requested)
        guard applied > 0, abs(Double(applied) - requested) >= 0.005 else {
            return requestedTitle
        }
        return "\(requestedTitle) → \(ApertureControlScale.title(Double(applied)))"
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
        if settings.photoCodec == .raw || settings.livePhotoEnabled {
            return String(localized: "Portrait effects require HEIF or JPEG with Live Photo off.")
        }
        guard effect != .natural else {
            return settings.portraitEffects.effectiveApertureFNumber.map {
                String(localized: "Background blur") + " · " + String(format: "f/%.1f", $0)
            } ?? String(localized: "Blur off")
        }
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
        if mode == .multiPhoto { return "Per Sensor" }
        if mode == .photo || mode == .portrait {
            guard let size = photoCaptureCropSize else { return "Pending" }
            return "\(Int(size.width)) × \(Int(size.height))"
        }
        if mode.isPhotoMode { return "Pending" }
        return Self.resolutionOnly(settings.photoResolution.displayLabel(portrait: outputIsPortrait))
    }

    /// Drops the " · A:B" aspect suffix that displayLabel appends, so the
    /// resolution readback shows the pixel dimensions only.
    private static func resolutionOnly(_ label: String) -> String {
        if let range = label.range(of: " · ") {
            return String(label[..<range.lowerBound])
        }
        return label
    }

    private func modeDisplayTitle(_ mode: CameraMode) -> String {
        mode.controlTitle
    }

    private var currentVideoResolutionTitle: String {
        if mode == .spatialVideo { return "Pending" }
        let isFramedSingleVideo = ([.video, .cinematic, .slowMotion, .timeLapse].contains(mode))
            && (settings.horizonLockMode.isEnabled
                || settings.aspectRatio == .fourByThree
                || settings.aspectRatio == .oneByOne
                || (mode == .video && settings.videoCaptureFraming == .landscape))
        if isFramedSingleVideo {
            guard let size = videoCaptureCropSize else { return "—" }
            return "\(Int(size.width)) × \(Int(size.height))"
        }
        let requested = videoResolutionLabel(settings.videoResolution)
        guard !settings.usesMultiCamSession,
              let applied = capability.activeVideoResolution,
              !settings.videoResolution.isAutomatic,
              applied != settings.videoResolution else { return requested }
        return "\(requested) → \(videoResolutionLabel(applied))"
    }

    private var currentVideoFrameRateTitle: String {
        // Show the frame rate actually in effect. When the hardware applied a
        // rate different from the requested one, display the applied value
        // alone (previously "60 → 30", which read as if 60 were active).
        if mode.requiresVideoRecording,
           !settings.usesMultiCamSession,
           let applied = capability.activeVideoFrameRate,
           applied > 0 {
            return "\(Int(applied.rounded()))"
        }
        return "\(Int(settings.frameRate))"
    }

    private func videoResolutionLabel(_ resolution: CaptureVideoResolution) -> String {
        Self.resolutionOnly(resolution.displayLabel(portrait: outputIsPortrait))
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
            "cinematic_status": capability.cinematicStatus.readbackValue,
            // APRFIX1015: distinguish UI request and native readback during verification.
            "aperture_requested": String(settings.simulatedAperture),
            "aperture_manual": String(settings.softwareApertureEnabled),
            "portrait_aperture_requested": String(settings.portraitEffects.sanitizedApertureFNumber),
            "hardware_aperture_status": capability.hardwareApertureStatus.readbackValue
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
        CameraGridSettingsPanel(
            settings: $settings,
            isGridSelectionPopoverPresented: $isGridSelectionPopoverPresented,
            configuredOverlayGridSlots: configuredOverlayGridSlots,
            configuredOverlayPhotoSlots: configuredOverlayPhotoSlots,
            isGridSelectionEmpty: isGridSelectionEmpty,
            isBuiltInGridSelectionEmpty: isBuiltInGridSelectionEmpty,
            nByNGridTitle: nByNGridTitle,
            clearGridSelection: clearGridSelection,
            clearOverlayGridSelection: clearOverlayGridSelection,
            setGridPreset: setGridPreset,
            setGridDimension: setGridDimension,
            onOverlayGridSlot: onOverlayGridSlot,
            onOverlayGridPhotoSelected: onOverlayGridPhotoSelected,
            onOverlayGridPhotoRemoved: onOverlayGridPhotoRemoved,
            gridPresetTitle: gridPresetTitle
        )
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


/// Tappable EV readout in the top bar. Tapping opens an exposure-compensation
/// slider popover; previously the "EV 0" text did nothing when tapped.
private struct ExposureStatusControl: View {
    let title: String
    let accessibilityValue: String
    let binding: Binding<Double>
    let resetAction: () -> Void
    let disabled: Bool
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Text(title)
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(disabled ? 0.4 : 0.88))
                .lineLimit(1)
                .frame(height: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .popover(isPresented: $isPresented, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Exposure")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Button("Reset", action: resetAction)
                        .font(.caption)
                }
                Slider(value: binding, in: -2...2, step: 0.1)
                    .tint(.yellow)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Exposure compensation")
            }
            .padding(16)
            .cameraTopPopoverSurface()
        }
        .accessibilityLabel(accessibilityValue)
        .accessibilityIdentifier("shotguide.camera.exposureStatus")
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
