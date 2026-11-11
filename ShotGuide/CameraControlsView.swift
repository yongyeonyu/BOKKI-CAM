import enum CameraCore.CameraMode
import enum CameraCore.HorizonLockResponsiveness
import CameraCore
import enum CameraCore.CaptureOutputStoragePolicy
import enum CameraCore.MultiPhotoCompositionFOV
import CameraInteractionKit
import CameraMediaProcessing
import CameraModesKit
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

extension View {
    /// UIPOL1016A: shared settings row surface (same radius and size as before,
    /// with a hairline edge so rows read as system-style grouped cells).
    func cameraSettingsRowSurface() -> some View {
        background(
            .white.opacity(0.09),
            in: RoundedRectangle(cornerRadius: CameraSettingsUIStyle.cornerRadius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: CameraSettingsUIStyle.cornerRadius, style: .continuous)
                .strokeBorder(.white.opacity(0.07), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
    }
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
    @GestureState private var modePickerDragInProgress = false
    @State private var modePickerDragging = false
    @State private var modePickerInteraction = ModePickerInteractionReducer()
    @State private var modePickerCenteredID: String?
    @State private var modePickerHorizontalDrag: CGFloat = 0
    @State private var modePickerLastTranslation: CGSize = .zero
    @State private var modePickerLastPredictedEndTranslation: CGSize = .zero
    @State private var modePickerCommitScheduled = false
    @State private var modePickerDragOccurred = false
    @State private var isAperturePopoverPresented = false
    @State private var isVideoFormatPopoverPresented = false
    @State private var showLowPhotoResolutions = false
    @AppStorage("camera.calibration.enabled") private var calibrationEnabled = true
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
    /// UXOPT09: a mode change is still reconfiguring the capture session. The mode label already
    /// shows the destination, so without this the rail looks settled while the preview is not.
    var isModeTransitioning: Bool = false
    /// SAVEFMT1030: RAW is chosen from the top-right format menu; it needs the controller's RAW setup.
    var sensorRAWAvailable: Bool = false
    var onSelectSensorRAW: () -> Void = {}
    let resourceHealth: CameraResourceHealth
    let configuredOverlayGridSlots: Set<CameraOverlayGridSlot>
    let configuredOverlayPhotoSlots: Set<CameraOverlayGridSlot>
    let multiPhotoCompositionFOV: MultiPhotoCompositionFOV
    let modeSwitchOnly: Bool
    let onCapture: () -> Void
    let onFlipCamera: () -> Void
    let onRecentCapture: () -> Void
    let onPauseRecording: () -> Void
    let onPhotoDuringRecording: () -> Void
    let onBurst: () -> Void
    let onQuickTake: () -> Void
    let onDiagnostics: () -> Void
    /// CALIB1101: opens the BOKKI Chart calibration card.
    let onCalibrate: () -> Void
    let onLUT: () -> Void
    /// True when a non-default LUT is selected (selectedLUTIdentifier is not
    /// "identity"). Drives the LUT icon colour: white on the Apple default,
    /// yellow when a colour LUT is active.
    var lutIsActive: Bool = false
    /// LUTICON1031: red, green and blue swatches as the active LUT renders them; nil keeps plain RGB.
    var lutIconColors: [Color]? = nil
    /// LUTFLAG1031: city flag badge at the icon's lower right; nil shows none.
    var lutIconFlag: String? = nil
    /// ACTIONNATIVE1027: hidden in action mode, where the LUT preview is not delivered.
    /// The selected LUT is kept and applies again when action mode is left.
    var showsLUTButton: Bool = true
    @Binding var processingOptions: CameraProcessingOptions
    let onDualRecordingSettings: () -> Void
    let onCreatorSettings: () -> Void
    let onGuides: () -> Void
    let onEdit: () -> Void
    let onResourceStatus: () -> Void
    let onOverlayGridSlot: (CameraOverlayGridSlot) -> Void
    let onOverlayGridPhotoSelected: (CameraOverlayGridSlot, PhotosPickerItem) -> Void
    let onOverlayGridPhotoRemoved: (CameraOverlayGridSlot) -> Void
    let onOverlaySlotToggle: (CameraOverlayGridSlot) -> Void
    let onOverlayGridLayerToggle: (CameraOverlayGridSlot) -> Void
    let onOverlayPhotoLayerToggle: (CameraOverlayGridSlot) -> Void
    let onSettingsChanged: (ShotGuideCaptureSettings) -> Void
    let onMultiPhotoCompositionFOVChanged: (MultiPhotoCompositionFOV) -> Void
    let videoCaptureCropSize: CGSize?
    let photoCaptureCropSize: CGSize?
    /// LEVEL100: share of the full raster kept by the leveling crop, shown beside the resolution.
    var photoOutputPercent: Int? = nil
    let multiVideoCapturePixelSizes: [MultiCamPreviewPane: CGSize]
    let orientationLock: CameraOrientationLock
    let onOrientationLockChanged: (CameraOrientationLock) -> Void
    /// GRIDINVIEW1112: whether the grid menu is open. The camera view keeps it, so it can lift the controls above its
    /// status layers while the menu is open without re-evaluating itself.
    let gridMenu: CameraGridMenuState

    let onLensStripFrameChanged: ((CGRect) -> Void)?
    /// OVLTOOL1029: the overlay editor puts its tool rows where the lens strip and the
    /// status line sit; both stay laid out (so their frame is still measured) but invisible.
    let hidesLensStrip: Bool
    // TOPCLR1025: the viewfinder needs the action bar's measured bottom edge so
    // the live image can sit below it instead of being cut by the top chrome.
    let onTopBarFrameChanged: ((CGRect) -> Void)?

    private var visibleModes: [CameraMode] {
        let modes = availableModes.isEmpty ? [mode] : availableModes
        let visible: [CameraMode] = modes.reduce(into: []) { result, candidate in
            // CINTOP1031 / CRTMRG1031: Cinematic and Creator are toggles in the Video and
            // Multi Camera sub widgets, not picker items.
            guard candidate != .cinematic, candidate != .creator else { return }
            let visible: CameraMode = candidate == .dualAspect ? .dualCapture : candidate
            if !result.contains(visible) { result.append(visible) }
        }
        // MODORD1031: Photo · Video · Multi Photo · Multi Camera first; any other mode keeps its order after them.
        let leading: [CameraMode] = [.photo, .video, .multiPhoto, .dualCapture]
        return leading.filter(visible.contains) + visible.filter { !leading.contains($0) }
    }

    /// The current mode as it appears in `visibleModes`. `.dualAspect` is shown
    /// as `.dualCapture`, so a raw `firstIndex(of: mode)` would return nil for
    /// it — which collapsed every mode item to the viewport center (all behind
    /// the shutter, so none tappable). Mapping first keeps the picker indexable
    /// and the buttons hit-testable after any mode switch.
    private var pickerCurrentMode: CameraMode {
        let mapped: CameraMode = switch mode {
        case .dualAspect: .dualCapture
        case .cinematic: .video
        case .creator: .dualCapture
        default: mode
        }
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
        isModeTransitioning: Bool = false,
        sensorRAWAvailable: Bool = false,
        onSelectSensorRAW: @escaping () -> Void = {},
        resourceHealth: CameraResourceHealth = .unavailable,
        configuredOverlayGridSlots: Set<CameraOverlayGridSlot> = [],
        configuredOverlayPhotoSlots: Set<CameraOverlayGridSlot> = [],
        multiPhotoCompositionFOV: MultiPhotoCompositionFOV = .ultraWide,
        modeSwitchOnly: Bool = false,
        onCapture: @escaping () -> Void = {},
        onFlipCamera: @escaping () -> Void = {},
        onRecentCapture: @escaping () -> Void = {},
        onPauseRecording: @escaping () -> Void = {},
        onPhotoDuringRecording: @escaping () -> Void = {},
        onBurst: @escaping () -> Void = {},
        onQuickTake: @escaping () -> Void = {},
        onDiagnostics: @escaping () -> Void = {},
        onCalibrate: @escaping () -> Void = {},
        onLUT: @escaping () -> Void = {},
        lutIsActive: Bool = false,
        lutIconColors: [Color]? = nil,
        lutIconFlag: String? = nil,
        showsLUTButton: Bool = true,
        processingOptions: Binding<CameraProcessingOptions> = .constant(CameraProcessingOptions()),
        onDualRecordingSettings: @escaping () -> Void = {},
        onCreatorSettings: @escaping () -> Void = {},
        onGuides: @escaping () -> Void = {},
        onEdit: @escaping () -> Void = {},
        onResourceStatus: @escaping () -> Void = {},
        onOverlayGridSlot: @escaping (CameraOverlayGridSlot) -> Void = { _ in },
        onOverlayGridPhotoSelected: @escaping (CameraOverlayGridSlot, PhotosPickerItem) -> Void = { _, _ in },
        onOverlayGridPhotoRemoved: @escaping (CameraOverlayGridSlot) -> Void = { _ in },
        onOverlaySlotToggle: @escaping (CameraOverlayGridSlot) -> Void = { _ in },
        onOverlayGridLayerToggle: @escaping (CameraOverlayGridSlot) -> Void = { _ in },
        onOverlayPhotoLayerToggle: @escaping (CameraOverlayGridSlot) -> Void = { _ in },
        onSettingsChanged: @escaping (ShotGuideCaptureSettings) -> Void = { _ in },
        onMultiPhotoCompositionFOVChanged: @escaping (MultiPhotoCompositionFOV) -> Void = { _ in },
        orientationLock: CameraOrientationLock = .automatic,
        onOrientationLockChanged: @escaping (CameraOrientationLock) -> Void = { _ in },
        gridMenu: CameraGridMenuState? = nil,
        videoCaptureCropSize: CGSize? = nil,
        photoCaptureCropSize: CGSize? = nil,
        photoOutputPercent: Int? = nil,
        multiVideoCapturePixelSizes: [MultiCamPreviewPane: CGSize] = [:],
        onLensStripFrameChanged: ((CGRect) -> Void)? = nil,
        onTopBarFrameChanged: ((CGRect) -> Void)? = nil,
        hidesLensStrip: Bool = false
    ) {
        self.hidesLensStrip = hidesLensStrip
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
        self.isModeTransitioning = isModeTransitioning
        self.sensorRAWAvailable = sensorRAWAvailable
        self.onSelectSensorRAW = onSelectSensorRAW
        self.resourceHealth = resourceHealth
        self.configuredOverlayGridSlots = configuredOverlayGridSlots
        self.configuredOverlayPhotoSlots = configuredOverlayPhotoSlots
        self.multiPhotoCompositionFOV = multiPhotoCompositionFOV
        self.modeSwitchOnly = modeSwitchOnly
        self.onCapture = onCapture
        self.onFlipCamera = onFlipCamera
        self.onRecentCapture = onRecentCapture
        self.onPauseRecording = onPauseRecording
        self.onPhotoDuringRecording = onPhotoDuringRecording
        self.onBurst = onBurst
        self.onQuickTake = onQuickTake
        self.onDiagnostics = onDiagnostics
        self.onCalibrate = onCalibrate
        self.onLUT = onLUT
        self.lutIsActive = lutIsActive
        self.lutIconColors = lutIconColors
        self.lutIconFlag = lutIconFlag
        self.showsLUTButton = showsLUTButton
        self._processingOptions = processingOptions
        self.onDualRecordingSettings = onDualRecordingSettings
        self.onCreatorSettings = onCreatorSettings
        self.onGuides = onGuides
        self.onEdit = onEdit
        self.onResourceStatus = onResourceStatus
        self.onOverlayGridSlot = onOverlayGridSlot
        self.onOverlayGridPhotoSelected = onOverlayGridPhotoSelected
        self.onOverlayGridPhotoRemoved = onOverlayGridPhotoRemoved
        self.onOverlaySlotToggle = onOverlaySlotToggle
        self.onOverlayGridLayerToggle = onOverlayGridLayerToggle
        self.onOverlayPhotoLayerToggle = onOverlayPhotoLayerToggle
        self.onSettingsChanged = onSettingsChanged
        self.onMultiPhotoCompositionFOVChanged = onMultiPhotoCompositionFOVChanged
        self.videoCaptureCropSize = videoCaptureCropSize
        self.photoCaptureCropSize = photoCaptureCropSize
        self.photoOutputPercent = photoOutputPercent
        self.multiVideoCapturePixelSizes = multiVideoCapturePixelSizes
        self.onLensStripFrameChanged = onLensStripFrameChanged
        self.onTopBarFrameChanged = onTopBarFrameChanged
        self.orientationLock = orientationLock
        self.onOrientationLockChanged = onOrientationLockChanged
        self.gridMenu = gridMenu ?? CameraGridMenuState()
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
                    // TOPCLR1025: report the measured top chrome so the single
                    // preview can be laid out below it.
                    .onGeometryChange(for: CGRect.self) { geometry in
                        geometry.frame(in: .named(SensorPreviewMenuLayout.coordinateSpace))
                    } action: { frame in
                        onTopBarFrameChanged?(frame)
                    }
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
            // GRIDINVIEW1112 (user): the grid menu is drawn here under its button instead of in a system popover, which
            // alone took about 70 ms to show on iPhone 11.
            .overlayPreferenceValue(CameraGridMenuAnchorKey.self) { anchor in
                CameraGridMenuLayer(state: gridMenu, anchor: anchor, maxHeight: boundedPopoverHeight) { presented in
                    gridSelectionMenuItems(presented: presented)
                }
            }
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
            // FMTLEFT1101 (user): on notched iPhones the right band was too narrow and clipped the
            // format, so the save format is its own capsule on the left of the notch/Island.
            // FMTTAP1101 (user: "PNG / MOV·MP4 only switch the first time"): placed 46 pt up by layout
            // (overlay + alignment guide), not by `.offset`. A Menu takes touches through a UIKit view
            // at its layout frame, so an offset left that frame under the action row and taps on the
            // drawn capsule went missing.
            .overlay(alignment: .topLeading) {
                topFormatLeadingCapsule
                    .alignmentGuide(.top) { $0[.top] + 46 }
            }

            // Device status + settings: pinned top-trailing, lifted into the Dynamic Island band.
            // CRLAYT1006: equal slots, equal gaps and symmetric capsule insets.

            // FMTLEFT1101 (user): smaller and against the right edge, clear of the iPhone 11 notch.
            HStack(alignment: .center, spacing: 2) {
                resourceStatusButton
                // Settings gear: rightmost item of the trailing Island widget.
                Button {
                    withAnimation(.snappy(duration: 0.2)) { isExpanded.toggle() }
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .rotationEffect(.degrees(contentRotationDegrees))
                        .frame(width: Self.compactStatusItemSize, height: Self.compactStatusItemSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isExpanded ? cameraUIString("camera.controls.hide") : cameraUIString("camera.controls.show"))
                .accessibilityIdentifier("shotguide.camera.settings")
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 4)
            .background(.black.opacity(0.42), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.16), lineWidth: 1))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("shotguide.camera.trailingStatusGroup")
            .offset(x: CameraUIControlMetrics.topBarOuterMargin - 2, y: -46)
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
            if isCaptureReady {
                captureReadyIndicator
            }
        }
        .frame(height: 38)
        .fixedSize(horizontal: true, vertical: false)
    }

    /// FMTLEFT1101: status and settings buttons in the notch band (28 pt; still a comfortable target).
    static let compactStatusItemSize: CGFloat = 28

    private var resourceStatusButton: some View {
        Button(action: onResourceStatus) {
            Image(systemName: resourceHealth.statusSymbolName)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(resourceStatusColor)
                .rotationEffect(.degrees(contentRotationDegrees))
                .frame(width: Self.compactStatusItemSize, height: Self.compactStatusItemSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(width: Self.compactStatusItemSize, height: Self.compactStatusItemSize)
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
        let base: String = isVideo
            ? "\(currentVideoResolutionTitle) · \(currentVideoFrameRateTitle)"
            : photoResolutionTitle
        // ACTMODE1024: Action narrows the field of view; say so on the readback.
        let label = base + (isVideo ? stabilizationChipSuffix : "")
        return Text(label)
            .font(.caption2.weight(.semibold).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.72)
            .allowsTightening(true)
            .foregroundStyle(.white.opacity(0.82))
            .accessibilityIdentifier("shotguide.camera.resolutionChip")
            .accessibilityLabel("\(cameraUIString("camera.menu.resolution")), \(label)")
    }

    /// Save format, its own capsule left of the notch/Island (FMTLEFT1101). Video picks the movie container (MP4/MOV);
    /// photo picks HEIC/PNG/JPG/RAW. The codec (HEVC/H.264) stays in the settings menu.
    @ViewBuilder
    private var topFormatTrailingControl: some View {
        if mode.requiresVideoRecording {
            // All video-recording modes (video, creator, multi-camera) share the container choice.
            let container: CaptureVideoContainer = settings.videoCodec == .proRes422 ? .mov : settings.videoContainer
            saveFormatMenu(title: container.title) {
                ForEach(CaptureVideoContainer.allCases, id: \.self) { choice in
                    Button(choice.title) {
                        settings.videoContainerChoice = choice
                        notifySettingsChanged()
                    }
                    .disabled(choice == .mp4 && settings.videoCodec == .proRes422)
                }
            }
        } else if mode.isPhotoMode {
            saveFormatMenu(title: photoSaveFormatTitle) {
                Button("HEIC") { selectPhotoSaveFormat(codec: .heif, png: false) }
                    .disabled(!capability.photoQuality.supportsHEIF)
                Button("PNG") { selectPhotoSaveFormat(codec: capability.photoQuality.supportsHEIF ? .heif : .jpeg, png: true) }
                Button("JPG") { selectPhotoSaveFormat(codec: .jpeg, png: false) }
                if mode == .photo {
                    Button("RAW") { onSelectSensorRAW() }
                        .disabled(!sensorRAWAvailable)
                }
            }
        }
    }

    private var photoSaveFormatTitle: String {
        switch settings.photoCodec {
        case .raw: "RAW"
        case .jpeg: "JPG"
        case .heif: settings.savesPhotoAsPNG ? "PNG" : "HEIC"
        }
    }

    private func selectPhotoSaveFormat(codec: CapturePhotoCodec, png: Bool) {
        settings.photoCodec = codec
        settings.photoPNGChoice = png
        notifySettingsChanged()
    }

    @ViewBuilder
    private var topFormatLeadingCapsule: some View {
        if mode.requiresVideoRecording || mode.isPhotoMode {
            topFormatTrailingControl
                .padding(.horizontal, CameraUIControlMetrics.trailingStatusHorizontalPadding)
                .background(.black.opacity(0.42), in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.16), lineWidth: 1))
                .fixedSize()
        }
    }

    private func saveFormatMenu<Items: View>(title: String, @ViewBuilder items: () -> Items) -> some View {
        Menu {
            items()
        } label: {
            // FMTLEFT1101 (user: the format menu was hard to hit): the whole capsule is the target —
            // a bare 9 pt label only answered on its glyphs.
            Text(title)
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .foregroundStyle(.white)
                .rotationEffect(.degrees(contentRotationDegrees))
                .frame(minWidth: 44, minHeight: CameraUIControlMetrics.trailingStatusItemSize)
                .contentShape(Rectangle())
        }
        .disabled(isRecording)
        .accessibilityLabel("Save format \(title)")
        .accessibilityIdentifier("shotguide.camera.formatTrailing")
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
            title: settings.exposureControlMode == .manual
                ? "ISO \(Int(settings.manualISO.rounded()))"
                : "\(cameraUIString("camera.status.ev")) \(exposureText)",
            accessibilityValue: "\(cameraUIString("camera.accessibility.exposureValue")) \(exposureText)",
            binding: exposureBinding,
            resetAction: { settings.exposureBias = 0; notifySettingsChanged() },
            supportsManual: capability.supportsManualExposure,
            mode: Binding(get: { settings.exposureControlMode },
                          set: { settings.exposureControlMode = $0; notifySettingsChanged() }),
            isoBinding: manualISOBinding,
            isoRange: manualISORange,
            isoReset: {
                settings.manualISO = min(max(100, capability.minimumISO), capability.maximumISO)
                notifySettingsChanged()
            },
            rotationDegrees: contentRotationDegrees
        )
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

    /// GRIDSLOW1111 / GRIDINVIEW1112: the open state lives in `CameraGridMenuState`, read only by the button and the menu
    /// layer, so opening the menu does not re-evaluate this whole controls view.
    private var gridSelectionPopoverButton: some View {
        CameraGridMenuButton(
            state: gridMenu,
            symbolName: gridSelectionSymbolName,
            contentRotationDegrees: contentRotationDegrees,
            accessibilityLabel: cameraUIString("camera.grid.title"),
            accessibilityValue: gridSelectionTitle
        )
    }

    private var aperturePopoverButton: some View {
        CameraLiveApertureButton(settings: $settings, isPresented: $isAperturePopoverPresented,
            isRecording: isRecording, capability: capability,
            editingBinding: mode == .cinematic ? cinematicApertureBinding : softwareApertureBinding,
            editingRange: mode == .cinematic ? cinematicApertureRange : softwareApertureRange,
            cinematicDefault: cinematicDefaultAperture, rotationDegrees: contentRotationDegrees,
            source: apertureReadbackSource, graph: apertureReadbackGraph,
            alignLens: alignLensForHardwareAperture, notifySettingsChanged: notifySettingsChanged,
            portraitEffectsAvailable: capability.availableModes.contains(.portrait),
            onTogglePortraitEffects: { mode = $0 ? .portrait : .photo })
            // CINAPR1028: Cinematic's aperture is the device's simulated aperture. When the
            // active format reports no adjustable range (no Cinematic, or a fixed value), the
            // control is shown disabled instead of offering values that do nothing.
            .disabled(mode == .cinematic && !cinematicApertureAdjustable)
    }

    private var cinematicApertureAdjustable: Bool {
        let minimum = cinematicApertureMinimum
        let maximum = cinematicApertureMaximum
        return capability.supportsCinematic && minimum.isFinite && maximum.isFinite
            && minimum > 0 && maximum > minimum + 0.05
    }

    /// Enhanced microphone is offered in the recording modes that route audio
    /// through the capture pipeline: standard video, cinematic, and the
    /// multi-cam modes (creator, dual capture).
    private var enhancedMicrophoneModeSupported: Bool {
        // MICROUTE1026C: the route applies to the single-camera Video graph and
        // to Cinematic (which allows a single aux or AirPods input but never the
        // enhanced pair). The Multi-camera graph owns its audio input elsewhere.
        settings.singleCameraMode == .video || settings.mode == .cinematic
    }

    /// APRALL2801: the aperture control is offered in every capture mode. In
    /// Cinematic it drives the hardware simulated aperture; in Photo, Portrait,
    /// Video and the multi-camera modes it drives a software background blur.
    private var apertureControlSupported: Bool {
        if mode == .cinematic { return capability.supportsCinematic }
        // SPTVID2801: spatial (stereo pair) capture must keep
        // system exposure; a custom lens-aperture exposure reset media services.
        if mode == .spatialVideo { return false }
        // APRPOR1017B: Portrait edits its aperture from the mode row; no second entry.
        if mode == .portrait { return false }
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

    // MARK: - ACTMODE1024 stabilization control

    /// What the Action state currently delivers, from the live connection
    /// readback. `nil` means the intent is Off/On, or the readback has not
    /// settled yet.
    private var actionStabilizationState: VideoActionStabilizationState? {
        guard settings.effectiveVideoStabilizationIntent == .action else { return nil }
        if case .unsupported = VideoModeStabilizationPolicy.actionHorizonLockStatus(
            horizonLockEnabled: settings.horizonLockMode.isEnabled) {
            return .blocked(.horizonRollConflict)
        }
        guard let raw = capability.activeVideoStabilizationModeRawValue,
              let applied = VideoConnectionStabilizationPreference(modeRawValue: raw) else {
            return nil
        }
        switch applied {
        case .cinematicExtendedEnhanced: return .active
        case .off: return .unavailable
        default: return .reduced(applied)
        }
    }

    private var stabilizationSymbol: String {
        switch settings.effectiveVideoStabilizationIntent {
        case .off: "figure.walk"
        case .on: "figure.walk.motion"
        case .action: "figure.run"
        }
    }

    private var stabilizationTint: Color {
        switch actionStabilizationState {
        case .blocked, .reduced: return .orange
        case .unavailable: return BokkiColors.textDisabled.color
        default: break
        }
        return settings.effectiveVideoStabilizationIntent.isEnabled ? .yellow : .white
    }

    private var stabilizationAccessibilityValue: String {
        switch actionStabilizationState {
        case .active: return "action"
        case .reduced: return "action, reduced"
        case .blocked: return "action, unavailable with Horizon Lock"
        case .unavailable: return "action unavailable on this format"
        case nil:
            // ACTMODE1024: before the connection readback settles, report the
            // intent, not a generic "on" — VoiceOver must not hide Action.
            switch settings.effectiveVideoStabilizationIntent {
            case .off: return "off"
            case .on: return "on"
            case .action: return "action"
            }
        }
    }

    /// ACTMODE1024: shows the narrowed field of view on the existing resolution
    /// chip. No crop factor is printed — AVFoundation exposes none, and parity
    /// with Apple's Action mode is not claimed.
    private var stabilizationChipSuffix: String {
        guard settings.effectiveVideoStabilizationIntent == .action else { return "" }
        switch actionStabilizationState {
        case .blocked, .unavailable, .reduced: return " · ACT↓"
        default: return " · ACT"
        }
    }

    // MARK: - UXOPT1024S 컨트롤 상태

    // 상단 행은 컨트롤마다 `.disabled(조건)` + `.opacity(조건 ? 1 : 0.3)`을 반복했고,
    // 그 결과 같은 "안 됨"이 0.3 / 0.45 / 0.5 / 0.6으로 갈렸으며 **사유를 말하는 곳이
    // 없었다**. 상태와 사유를 한 값으로 모아 `BokkiControlStatus`가 불투명도·입력 차단·
    // 접근성 값을 정한다(MCOPT82901).

    // 지원 조건은 함수 안의 지역값이 아니라 프로퍼티여야 상태 계산과 화면이 같은
    // 판단을 공유한다. 두 곳에 적으면 반드시 어긋난다.
    private var livePhotoSupported: Bool {
        capability.supportsLivePhoto && mode.isPhotoMode && settings.photoCodec != .raw
    }

    // MODEGLOBAL1031: the timer delays photos and recording starts alike.
    private var timerSupported: Bool {
        mode.isPhotoMode || mode.requiresVideoRecording
    }

    // PHZLOCK91E: Horizon Lock is now offered in photo modes too. Video
    // uses the per-frame pipeline; photo modes level the still post-capture
    // (rotate + crop by the shutter-time roll). Shake stabilization stays
    // video-only (it needs the live capture connection).
    private var horizonSupported: Bool {
        settings.singleCameraMode == .video || mode == .cinematic
            || (settings.usesMultiCamSession && LiveLUTPolicy.allowsMultiCamHorizon) || mode.isPhotoMode
    }

    // EISDEF1024: the intent drives live video connections. Stills keep the
    // system's still-image stabilization, so the control is video-only.
    private var stabilizationSupported: Bool {
        settings.singleCameraMode == .video || settings.usesMultiCamSession
    }

    /// 플래시(사진)·토치(영상). 전면 카메라나 일부 포맷에는 장치 자체가 없다.
    private var lightStatus: BokkiControlStatus {
        .whenSupported(currentLightSupported, reason: mode.requiresVideoRecording
            ? "No torch for this camera"
            : "No flash for this camera")
    }

    private var livePhotoStatus: BokkiControlStatus {
        if isRecording { return .disabled("Unavailable while recording") }
        return .whenSupported(livePhotoSupported, reason: settings.photoCodec == .raw
            ? "Live Photo is off for RAW"
            : "Live Photo needs a photo mode")
    }

    private var timerStatus: BokkiControlStatus {
        if isRecording { return .disabled("Unavailable while recording") }
        return .whenSupported(timerSupported, reason: "Timer is not available in this mode")
    }

    private var horizonLockStatus: BokkiControlStatus {
        if isRecording { return .disabled("Unavailable while recording") }
        return .whenSupported(horizonSupported, reason: "Horizon Lock is not available in this mode")
    }

    private var stabilizationStatus: BokkiControlStatus {
        if isRecording { return .disabled("Unavailable while recording") }
        return .whenSupported(stabilizationSupported, reason: "Stabilization applies to video only")
    }

    /// LIDAR1025: 깊이는 기기 단위 사실이다. 후면은 LiDAR 깊이 카메라로 대체 기기를 쓰므로 넓은/가상
    /// 렌즈에서 모니터가 돌고, 전면은 대체가 없어 선택된 렌즈만 본다(전면 TrueDepth는 되고 전면
    /// 울트라와이드는 안 된다). 토글 상태·표시등·프리뷰가 같은 술어를 써야 서로 어긋나지 않는다.
    /// LIDAR1025A: 후면이라도 대체가 거부되는 렌즈(초광각/망원, 1.95x 이상)는 프레임이 오지 않으므로
    /// 같은 술어가 토글까지 닫는다.
    private var depthMonitorStatus: BokkiControlStatus {
        if settings.usesMultiCamSession {
            return .unsupported("Depth monitor is unavailable in a multi-camera session")
        }
        // CINDPT1028: Cinematic runs only on the back 1x Wide and the front Ultra Wide, and
        // neither offers a depth format (iPhone 18 Pro Max: "Back Camera has no depth sensor",
        // "No depth in the 3840×2160 format"). The LiDAR camera has no Cinematic formats.
        if mode == .cinematic {
            return .unsupported("Depth monitor is unavailable in Cinematic")
        }
        // LIDAR1024T: 토글은 그래프를 다시 만든다(깊이 카메라로 기기를 바꾼다). 녹화 중에는
        // 기기를 바꿀 수 없으므로 다른 상단 컨트롤과 같은 규칙을 적용한다.
        if isRecording { return .disabled("Unavailable while recording") }
        guard DepthMonitorAvailability.isSupported(hasDepthDevice: depthMonitorDeviceAvailable) else {
            return .unsupported(DepthMonitorAvailability.reason(
                isRearCamera: settings.position == .back,
                hasRearLiDAR: capability.hasRearLiDARDepthDevice))
        }
        return .enabled
    }

    /// LIDAR1025: what the monitor is *doing*, not what was stored. The toggle reads
    /// off on a lens that cannot deliver depth even when the saved preference is on.
    private var depthMonitorActive: Bool {
        DepthMonitorAvailability.isActive(
            enabled: settings.depthMonitorEnabled,
            hasDepthDevice: depthMonitorDeviceAvailable
        )
    }

    private var depthMonitorDeviceAvailable: Bool {
        mode != .cinematic && capability.hasDepthMonitorDevice(
            at: settings.position,
            lensID: settings.lensID,
            zoomFactor: settings.zoomFactor
        )
    }

    private var microphoneStatus: BokkiControlStatus {
        if isRecording { return .disabled("Unavailable while recording") }
        return .whenSupported(enhancedMicrophoneModeSupported, reason: "Microphone modes apply to video only")
    }

    /// The microphone glyph names the active route, so the button says which
    /// microphone is live without opening the menu.
    private var microphoneSymbol: String {
        switch settings.effectiveMicrophoneMode {
        case .auto: return "mic"
        case .front: return "mic.fill"
        case .back: return "mic.fill"
        case .system: return "iphone.gen3"
        case .airPods: return "airpods"
        case .aux: return "cable.connector"
        case .all: return "mic.and.signal.meter.fill"
        }
    }

    private var focusStatus: BokkiControlStatus {
        .whenSupported(capability.supportsManualFocus,
                       reason: "Manual focus is not available on this lens")
    }

    private var whiteBalanceStatus: BokkiControlStatus {
        .whenSupported(capability.supportsManualWhiteBalance,
                       reason: "Manual white balance is not available on this lens")
    }

    /// 셔터는 상태가 둘뿐이다 — 누를 수 있거나, 시작/전환 처리 중이거나.
    private var captureStatus: BokkiControlStatus {
        isCaptureDisabled ? .busy : .enabled
    }

    private var photoDuringRecordingStatus: BokkiControlStatus {
        if !mode.supportsPhotoDuringRecording {
            return .unsupported(cameraUIString("camera.capture.photoDuringVideoUnsupported"))
        }
        return isCaptureDisabled ? .busy : .enabled
    }

    private var flipCameraStatus: BokkiControlStatus {
        isRecording ? .disabled("Unavailable while recording") : .enabled
    }

    private var topActionCapsule: some View {
        // Keep the same top-bar slots across modes. Cinematic uses the inactive
        // Live Photo slot for aperture, so adding it does not crowd other controls.
        return EvenlySpacedFittingRow {
            // EXPICN1031: exposure first, with LUT, focus and white balance to its right.
            exposureStatus

            // EXPSHT1031: shutter speed is its own control. A speed switches exposure to
            // Manual (the ISO stays in the exposure popover); Auto returns to automatic.
            if capability.supportsManualExposure {
                CameraTopSelectionMenu(
                    title: "Shutter",
                    selected: settings.exposureControlMode == .manual ? settings.manualExposureDurationSeconds : 0,
                    options: [0] + availableShutterDurations,
                    optionTitle: shutterTitle,
                    onSelect: { duration in
                        if duration > 0 {
                            settings.manualExposureDurationSeconds = duration
                            settings.exposureControlMode = .manual
                        } else {
                            settings.exposureControlMode = .automatic
                        }
                        notifySettingsChanged()
                    }
                ) {
                    Image(systemName: "camera.shutter.button")
                        .foregroundStyle(settings.exposureControlMode == .manual ? .yellow : .white)
                        .rotationEffect(.degrees(contentRotationDegrees))
                }
                .accessibilityLabel("Shutter")
                .accessibilityIdentifier("shotguide.camera.exposure.shutter")
                .accessibilityValue(settings.exposureControlMode == .manual
                    ? shutterTitle(settings.manualExposureDurationSeconds) : shutterTitle(0))
            }

            // 7. LUT / color filter (hidden in action mode)
            if showsLUTButton {
                Button(action: onLUT) {
                    LUTRGBIcon(isActive: lutIsActive, tint: lutIconColors, flag: lutIconFlag,
                               isRAW: mode.isPhotoMode && settings.photoCodec == .raw)
                        .rotationEffect(.degrees(contentRotationDegrees))
                }
                .accessibilityLabel(cameraUIString("camera.accessibility.colorFilter"))
                .accessibilityIdentifier("shotguide.camera.lut")
            }

            // 7b. Focus — CINFOC1031: in Cinematic the menu holds the Cinematic focus behavior
            // (Auto / Tracking / Fixed), which used to sit in the settings panel.
            if mode == .cinematic {
                CameraTopSelectionMenu(
                    title: "Focus",
                    selected: settings.cinematicFocusBehavior,
                    options: CaptureCinematicFocusBehavior.allCases,
                    optionTitle: cinematicFocusTitle,
                    onSelect: { behavior in
                        settings.cinematicFocusBehavior = behavior
                        notifySettingsChanged()
                    }
                ) {
                    Image(systemName: settings.cinematicFocusBehavior == .tracking ? "scope"
                        : settings.cinematicFocusBehavior == .fixed ? "camera.metering.spot" : "viewfinder")
                        .foregroundStyle(settings.cinematicFocusBehavior == .automatic ? .white : .yellow)
                        .rotationEffect(.degrees(contentRotationDegrees))
                }
                .accessibilityLabel("Focus")
                .accessibilityIdentifier("shotguide.camera.focus")
                .accessibilityValue(cinematicFocusTitle(settings.cinematicFocusBehavior))
            } else {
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
            .accessibilityIdentifier("shotguide.camera.focus")
            .bokkiControlStatus(focusStatus,
                                value: settings.focusControlMode == .manual ? "manual" : "automatic")
            }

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
            .accessibilityIdentifier("shotguide.camera.whiteBalance")
            .bokkiControlStatus(whiteBalanceStatus, value: whiteBalanceModeTitle(settings.whiteBalanceControlMode))

            // 1. Flash / torch
            Button(action: cycleLightMode) {
                // FLASHICON1108 (user set "On" but the shot was Auto): Auto and On drew the same bolt.
                Image(systemName: !lightEnabled ? "bolt.slash"
                    : (!mode.requiresVideoRecording && settings.flashMode == .auto) ? "bolt.badge.automatic.fill" : "bolt.fill")
                    .rotationEffect(.degrees(contentRotationDegrees))
            }
            .accessibilityLabel(lightAccessibilityLabel)
            .bokkiControlStatus(lightStatus)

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
                .bokkiControlStatus(livePhotoStatus)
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
            .accessibilityIdentifier("shotguide.camera.timer")
            .bokkiControlStatus(timerStatus, value: settings.timerDuration == 0
                ? cameraUIString("camera.value.off")
                : "\(Int(settings.timerDuration))\(cameraUIString("camera.value.seconds"))")

            // 4. Horizon Lock
            Button {
                settings.horizonLockMode = settings.horizonLockMode.isEnabled ? .off : .lock360
                // PHHZLV2801: a Live Photo still cannot be levelled (its paired
                // movie would no longer match), so photo Horizon Lock turns it off.
                if settings.horizonLockMode.isEnabled, mode.isPhotoMode { settings.livePhotoEnabled = false }
                // EXCL1031: Action stabilization and Horizon Lock cannot run together; the one just
                // chosen wins and the other is switched off with a notice.
                if settings.horizonLockMode.isEnabled, settings.effectiveVideoStabilizationIntent == .action {
                    settings.videoStabilizationChoice = VideoStabilizationIntent.on.persistedChoice
                    CameraUserNotice.post("Action mode turned off for Horizon Lock")
                }
                notifySettingsChanged()
            } label: {
                Image(systemName: settings.horizonLockMode.isEnabled ? "level.fill" : "level")
                    .foregroundStyle(settings.horizonLockMode.isEnabled ? .yellow : .white)
                    .rotationEffect(.degrees(contentRotationDegrees))
            }
            .accessibilityLabel("Horizon Lock")
            .accessibilityIdentifier("shotguide.camera.horizonLock")
            .bokkiControlStatus(horizonLockStatus,
                                value: settings.horizonLockMode.isEnabled ? "on" : "off")

            // 4b. ACTMODE1024: Off → On → Action → Off in one control. The row
            // has no room for a second child, so Action is the third state.
            Button {
                settings.videoStabilizationChoice =
                    settings.effectiveVideoStabilizationIntent.next.persistedChoice
                if settings.effectiveVideoStabilizationIntent == .action, settings.horizonLockMode.isEnabled {
                    settings.horizonLockMode = .off
                    CameraUserNotice.post("Horizon Lock turned off for Action mode")
                }
                notifySettingsChanged()
            } label: {
                Image(systemName: stabilizationSymbol)
                    .foregroundStyle(stabilizationTint)
                    .rotationEffect(.degrees(contentRotationDegrees))
            }
            .accessibilityLabel("Stabilization")
            .accessibilityIdentifier("shotguide.camera.stabilization")
            .bokkiControlStatus(stabilizationStatus, value: stabilizationAccessibilityValue)

            // 5. Depth monitor (LiDAR / TrueDepth readback) — DPTMON1018A
            Button {
                settings.depthMonitorEnabled.toggle()
                notifySettingsChanged()
            } label: {
                Image(systemName: depthMonitorActive ? "cube.transparent.fill" : "cube.transparent")
                    .foregroundStyle(depthMonitorActive ? .yellow : .white)
                    .rotationEffect(.degrees(contentRotationDegrees))
            }
            .accessibilityLabel("Depth monitor")
            .accessibilityIdentifier("shotguide.camera.depthMonitor")
            // LIDAR1025: read back what is running, not what is stored.
            .bokkiControlStatus(depthMonitorStatus, value: depthMonitorActive ? "on" : "off")

            // ACTMODE1024: stabilization occupies the slot EISON1015A had freed,
            // so EvenlySpacedFittingRow still distributes the same child count.
            // 6. MICROUTE1026C: the microphone route is a real choice now — Auto,
            // Front, Rear, System, AirPods, AUX — instead of an Auto/All toggle.
            // Auto follows the stated priority: AirPods, external microphone,
            // the built-in source on the camera's side, then the system default.
            CameraTopSelectionMenu(
                title: "Microphone",
                selected: settings.effectiveMicrophoneMode,
                options: CaptureMicrophoneMode.selectable,
                optionTitle: { $0.title },
                onSelect: { choice in
                    settings.microphoneMode = choice
                    notifySettingsChanged()
                },
                // VOICEOFF1108 (user): Voice Clear runs only with a chosen microphone; this turns it off there too.
                footer: AnyView(
                    Toggle("Voice Clear", isOn: Binding(
                        get: { settings.voiceClearEnabled },
                        set: { settings.voiceClearEnabled = $0; notifySettingsChanged() }
                    ))
                    .disabled(settings.effectiveMicrophoneMode == .auto || isRecording)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .accessibilityIdentifier("shotguide.camera.voiceClear")
                )
            ) {
                Image(systemName: microphoneSymbol)
                    .foregroundStyle(settings.effectiveMicrophoneMode == .auto ? .white : .yellow)
                    .rotationEffect(.degrees(contentRotationDegrees))
            }
            .accessibilityLabel("Microphone")
            .accessibilityIdentifier("shotguide.camera.microphoneMode")
            .bokkiControlStatus(microphoneStatus, value: settings.effectiveMicrophoneMode.title)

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
                // UIPAN1020A: every mode's settings live in one panel. Sections that do not apply to
                // the current mode stay visible but dimmed and disabled.
                panelSection("General", enabled: true, reason: "") {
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
                    CaptureStorageCleanupRow(isRecording: isRecording)
                }
                // STAMP1101 (user): film date-back stamp, each line on its own switch.
                panelSection("Photo Stamp", enabled: mode.isPhotoMode,
                            reason: "The stamp applies to photos only") {
                    HStack(spacing: 8) {
                        compactToggle(title: "Date", symbol: "calendar", isOn: stampBinding(\.photoStampDate))
                            .accessibilityIdentifier("shotguide.camera.stamp.date")
                        compactToggle(title: "Camera", symbol: "camera.aperture", isOn: stampBinding(\.photoStampCamera))
                            .accessibilityIdentifier("shotguide.camera.stamp.camera")
                        compactToggle(title: "Place", symbol: "mappin.and.ellipse", isOn: stampBinding(\.photoStampPlace))
                            .accessibilityIdentifier("shotguide.camera.stamp.place")
                    }
                    .disabled(isRecording)
                }
                // CALIB1101 (user): measure this camera against BOKKI Chart; the result is applied
                // before every look while "Use Calibration" is on.
                panelSection("Calibration", enabled: true, reason: "") {
                    actionButton(title: "Calibrate with BOKKI Chart", symbol: "checkerboard.rectangle",
                                 action: onCalibrate)
                        .disabled(isRecording)
                        .accessibilityIdentifier("shotguide.camera.calibration.start")
                    compactToggle(title: "Use Calibration", symbol: "eyedropper.halffull", isOn: Binding(
                        get: { calibrationEnabled },
                        set: { calibrationEnabled = $0; CameraCalibrationStore.shared.isEnabled = $0 }))
                        .accessibilityIdentifier("shotguide.camera.calibration.enabled")
                }
                panelSection("Video", enabled: mode.requiresVideoRecording,
                            reason: "Video settings apply to video modes only") {
                    videoFormatControls
                }
                panelSection("Multi-Camera", enabled: settings.usesMultiCamSession,
                            reason: "Multi-camera settings need a multi-camera mode") {
                    multiCamOptionControls
                }
                panelSection("Analysis", enabled: showsProControls,
                            reason: "Analysis controls are not available for this output") {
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
        // UIPOL1016A: scrolled rows must follow the rounded panel edge and fade out at the
        // bottom instead of leaving a cut-off sliver of the next row on the glass border.
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .mask {
            VStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 12)
            }
        }
        // UIPOL1016A: iOS 26 glass instead of a flat material; frame/radius unchanged.
        .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.26), .white.opacity(0.05)],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: 0.75
                )
                .allowsHitTesting(false)
        }
        .accessibilityIdentifier(CameraUIAccessibilityID.expandedPanel)
        .accessibilityAction(.escape) { isExpanded = false }
        .anchorPreference(key: CameraExpandedPanelBoundsKey.self, value: .bounds) { $0 }
        .padding(.horizontal, 12)
        .padding(.bottom, CameraUIControlMetrics.expandedPanelBottomSpacing)
    }



    // LIBDEV1028B: the strip rules are `LensStripPolicy` (CameraModesKit, host tested).
    private var sideStripLenses: [LensStripLens] {
        availableLenses.filter { $0.position == settings.position }.map(\.lensStripLens)
    }

    private var lensStripPresets: [CameraZoomPreset] {
        LensStripPolicy.presets(
            mode: mode,
            isFront: settings.position == .front,
            zoomFactor: settings.zoomFactor,
            activePresets: capability.zoomPresets.map(\.factor),
            sideLenses: capability.lenses.filter { $0.position == settings.position }.map(\.lensStripLens),
            fallbackLenses: sideStripLenses
        ).map(CameraZoomPreset.init(factor:))
    }

    private var lensStrip: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach(lensStripPresets) { preset in
                    Button {
                        var updated = settings
                        if let lensID = LensStripPolicy.lensID(
                            forPreset: preset.factor, mode: mode,
                            isFront: settings.position == .front, lenses: sideStripLenses
                        ) {
                            updated.lensID = lensID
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
                    .disabled(isRecording && LensStripPolicy.presetIsLockedWhileRecording(
                        preset.factor, mode: mode, currentLensID: settings.lensID, lenses: sideStripLenses))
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
                // UIMIN1018A: time-lapse interval is set from the sensor menu only.
            }
        }
        .disabled(isRecording)
    }

    private var multiCamOptionControls: some View {
        VStack(spacing: 10) {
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
            VStack(spacing: 10) {
                // UIPAN1018A: one full-width row per setting; three side-by-side tiles truncated.
                VStack(spacing: 10) {
                    VStack(spacing: 10) {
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
                    VStack(spacing: 10) {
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
    }

    /// UIPAN1020A: every mode's settings live in one panel. Sections that do not apply
    /// to the current mode stay visible but dimmed and disabled.
    ///
    /// UXOPT1024S: 흐리게만 두면 "고장"으로 읽힌다. 적용되지 않는 이유를 한 줄로 적는다
    /// (MCOPT82901). 사유는 섹션마다 다르므로 호출부가 넘긴다 — 기본값을 두면
    /// 엉뚱한 사유가 조용히 붙는다.
    private func panelSection<Content: View>(
        _ title: String, enabled: Bool, reason: String, @ViewBuilder content: () -> Content
    ) -> some View {
        let status = enabled ? BokkiControlStatus.enabled : .unsupported(reason)
        return VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.6))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            if !enabled, !reason.isEmpty {
                Text(reason)
                    .font(.caption2)
                    .foregroundStyle(BokkiColors.textTertiary.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            content()
                .bokkiControlStatus(status)
        }
        .accessibilityElement(children: .contain)
    }

    private var proControls: some View {
        VStack(spacing: 10) {
            VStack(spacing: 8) {
                // UIMIN1018A: exposure mode lives in the top-bar EV control.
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
                    .accessibilityAddTraits(pickerCurrentMode == candidate ? .isSelected : [])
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
            modePickerCenteredID = pickerCurrentMode.rawValue
        }
        .onChange(of: mode) { _, _ in
            if !modePickerDragging {
                modePickerCenteredID = pickerCurrentMode.rawValue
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
            currentMode: pickerCurrentMode,
            horizontalTranslation: Double(modePickerDragging ? displayedModePickerDrag : 0),
            itemStride: Double(CameraUIControlMetrics.modeItemStride)
        )
    }

    private func modePickerSelectionProgress(_ candidate: CameraMode) -> CGFloat {
        guard let index = visibleModes.firstIndex(of: candidate),
              let visualState = modePickerTransitionVisualState else {
            return candidate == pickerCurrentMode ? 1 : 0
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
        guard let currentIndex = visibleModes.firstIndex(of: pickerCurrentMode), !visibleModes.isEmpty else {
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
                currentMode: pickerCurrentMode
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
            currentMode: pickerCurrentMode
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
        guard let currentIndex = visibleModes.firstIndex(of: pickerCurrentMode),
              let targetIndex = ModePickerSwipeResolver.targetIndex(
                  currentIndex: currentIndex,
                  count: visibleModes.count,
                  translation: Double(translation),
                  predictedEndTranslation: Double(predictedEndTranslation),
                  itemStride: Double(CameraUIControlMetrics.modeItemStride)
              ) else {
            modePickerInteraction.reduce(
                .cancelDrag(gestureID: gestureID),
                currentMode: pickerCurrentMode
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
            currentMode: pickerCurrentMode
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
            currentMode: pickerCurrentMode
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
            currentMode: pickerCurrentMode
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
                        guard !isCaptureDisabled else { return }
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
        .accessibilityIdentifier(CameraUIAccessibilityID.capture)
        // UXOPT1024S: 처리 중에는 값이 "busy"이고 상태가 "in progress"라 둘을 합치면
        // 같은 말을 두 번 한다. 상태가 이미 말하는 경우 값은 비운다.
        .bokkiControlStatus(captureStatus, value: recordingRestartQueued ? "restart_queued"
            : (recordingControlPhase == .idle
                ? (isCaptureDisabled ? nil : "idle")
                : recordingControlPhase.rawValue))
    }

    private var bottomControls: some View {
        VStack(spacing: 16) {
            if !settings.usesMultiCamSession && mode != .multiPhoto {
                lensStrip
                    .opacity(hidesLensStrip ? 0 : 1)
                    .allowsHitTesting(!modeSwitchOnly && !hidesLensStrip)
                    .accessibilityHidden(modeSwitchOnly || hidesLensStrip)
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
                    .opacity(hidesLensStrip ? 0 : 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(modeSwitchOnly || hidesLensStrip)
            }
            // OVLMENU1029B: while an overlay grid is edited the editor's rows take this band.
            .opacity(hidesLensStrip ? 0 : 1)
            .allowsHitTesting(!hidesLensStrip)
            .accessibilityHidden(hidesLensStrip)
            .background(alignment: .center) {
                RoundedRectangle(
                    cornerRadius: CameraUIControlMetrics.bottomControlsCornerRadius,
                    style: .continuous
                )
                    .fill(.black.opacity(hidesLensStrip ? 0 : 0.42))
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
                    .accessibilityIdentifier(CameraUIAccessibilityID.photoDuringRecording)
                    // UXOPT1024S: 사유를 값·힌트에 두 번 적던 자리. 이제 상태가 한 번 말한다.
                    .bokkiControlStatus(photoDuringRecordingStatus)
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
                    .accessibilityIdentifier("shotguide.camera.flip")
                    .bokkiControlStatus(flipCameraStatus,
                                        value: settings.position == .front ? "front" : "back")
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
        switch recordingControlPhase {
        case .starting: return "Starting"
        case .finishing: return recordingRestartQueued ? "Restart queued" : "Restart"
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
                .cameraSettingsRowSurface()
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
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    // UIPAN1018A: long values wrap to a second line instead of being cut.
                    Text(value)
                        .lineLimit(2)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                        .minimumScaleFactor(0.85)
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
            .cameraSettingsRowSurface()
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

    private func stampBinding(_ keyPath: WritableKeyPath<ShotGuideCaptureSettings, Bool>) -> Binding<Bool> {
        Binding(
            get: { settings[keyPath: keyPath] },
            set: { settings[keyPath: keyPath] = $0; notifySettingsChanged() }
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
        LensStripPolicy.isSelected(factor, zoomFactor: settings.zoomFactor)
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

    // MPFLASH1110 (review 11/9 (5)): Multi Photo lights its LED only for flash On (MPTORCH1108) and never fires
    // a flash, so Auto has nothing to show there: it draws as off and a tap goes straight to On.
    private var multiPhotoFlashAutoIsOff: Bool { mode == .multiPhoto && settings.flashMode == .auto }

    private var lightEnabled: Bool {
        if mode.requiresVideoRecording { return settings.torchLevel > 0 }
        return multiPhotoFlashAutoIsOff ? false : settings.flashMode != .off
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
        case .auto: return cameraUIString(multiPhotoFlashAutoIsOff ? "camera.flash.off" : "camera.flash.auto")
        case .on: return cameraUIString("camera.flash.on")
        }
    }

    private func cycleLightMode() {
        guard currentLightSupported else { return }
        if mode.requiresVideoRecording {
            settings.torchLevel = lightEnabled ? 0 : 1
        } else if mode == .multiPhoto {
            settings.flashMode = settings.flashMode == .on ? .off : .on
        } else {
            switch settings.flashMode {
            case .off: settings.flashMode = .auto
            case .auto: settings.flashMode = .on
            case .on: settings.flashMode = .off
            }
        }
        notifySettingsChanged()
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




    private var photoResolutionTitle: String {
        if mode == .multiPhoto { return "Per Sensor" }
        if mode == .photo || mode == .portrait {
            guard let size = photoCaptureCropSize else { return "Pending" }
            return "\(Int(size.width)) × \(Int(size.height))" + (photoOutputPercent.map { " · \($0)%" } ?? "")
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
    private func gridSelectionMenuItems(presented: Binding<Bool>) -> some View {
        // A choice closes the menu, then acts.
        let close = { presented.wrappedValue = false }
        CameraGridSettingsPanel(
            settings: $settings,
            isGridSelectionPopoverPresented: presented,
            configuredOverlayGridSlots: configuredOverlayGridSlots,
            configuredOverlayPhotoSlots: configuredOverlayPhotoSlots,
            isGridSelectionEmpty: isGridSelectionEmpty,
            isBuiltInGridSelectionEmpty: isBuiltInGridSelectionEmpty,
            nByNGridTitle: nByNGridTitle,
            clearGridSelection: { close(); clearGridSelection() },
            clearOverlayGridSelection: { close(); clearOverlayGridSelection() },
            setGridPreset: { close(); setGridPreset($0) },
            setGridDimension: { close(); setGridDimension($0) },
            onOverlayGridSlot: onOverlayGridSlot,
            onOverlayGridPhotoSelected: onOverlayGridPhotoSelected,
            onOverlayGridPhotoRemoved: onOverlayGridPhotoRemoved,
            onOverlaySlotToggle: onOverlaySlotToggle,
            onOverlayGridLayerToggle: onOverlayGridLayerToggle,
            onOverlayPhotoLayerToggle: onOverlayPhotoLayerToggle,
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
        settings.nByNGridDimension = min(
            max(dimension, CameraGridLayerKind.minimumDimension),
            CameraGridLayerKind.maximumDimension
        )
        settings.gridPreset = .off
        notifySettingsChanged()
    }

    private func clearOverlayGridSelection() {
        settings.overlayGridSlot = nil
        notifySettingsChanged()
    }

    private func clearGridSelection() {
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

/// LUTRGB1028: the color filter icon's three rings read red, green, blue clockwise from the top.
/// The active state fills them lightly instead of turning the icon yellow.
private struct LUTRGBIcon: View {
    let isActive: Bool
    var tint: [Color]? = nil
    var flag: String? = nil
    /// RAWICON1031: RAW is the sensor's own colour, so the icon shows the additive RGB diagram —
    /// filled red, green and blue circles that mix to white in the middle.
    var isRAW = false

    var body: some View {
        let colors: [Color] = tint.flatMap { $0.count == 3 ? $0 : nil } ?? [.red, .green, .blue]
        if isRAW {
            ZStack {
                ForEach(0..<3, id: \.self) { index in
                    let angle = -Double.pi / 2 + Double(index) * 2 * Double.pi / 3
                    Circle()
                        .fill([Color(red: 1, green: 0, blue: 0), Color(red: 0, green: 1, blue: 0),
                               Color(red: 0, green: 0, blue: 1)][index])
                        .frame(width: 12, height: 12)
                        .offset(x: cos(angle) * 4.5, y: sin(angle) * 4.5)
                        .blendMode(.plusLighter)
                }
            }
            .compositingGroup()
            .frame(width: 24, height: 24)
            .accessibilityHidden(true)
        } else {
        ZStack {
            ForEach(0..<3, id: \.self) { index in
                // Clockwise from 12 o'clock: top, lower right, lower left.
                let angle = -Double.pi / 2 + Double(index) * 2 * Double.pi / 3
                Circle()
                    .fill(colors[index].opacity(isActive ? 0.35 : 0))
                    // LUTGRAY1031: grey while no LUT is selected, RGB once a filter is chosen.
                    // LUTICON1031: the RGB circles take the colours the selected LUT turns red, green and blue into.
                    .overlay(Circle().stroke(isActive ? colors[index] : Color.white.opacity(0.45), lineWidth: 1.6))
                    .frame(width: 12, height: 12)
                    .offset(x: cos(angle) * 4.5, y: sin(angle) * 4.5)
            }
        }
        .frame(width: 24, height: 24)
        .overlay(alignment: .bottomTrailing) {
            if isActive, let flag {
                Text(flag)
                    .font(.system(size: 10))
                    .offset(x: 4, y: 4)
            }
        }
        .accessibilityHidden(true)
        }
    }
}

/// STORCLR1104 (user): removes the working files of finished and failed takes. Photos is untouched.
private struct CaptureStorageCleanupRow: View {
    let isRecording: Bool
    @State private var summary = CaptureStorageCleanupSummary()
    @State private var confirming = false
    @State private var cleaning = false
    @State private var lastRemoved: Int64?

    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private var detail: String {
        if cleaning { return "Deleting" }
        if let lastRemoved { return "Freed \(size(lastRemoved))" }
        return size(summary.removableBytes + summary.unsavedBytes)
    }

    var body: some View {
        Button { confirming = true } label: {
            HStack {
                Text("Delete Failed Files")
                Spacer()
                Text(detail).foregroundStyle(.white.opacity(0.6))
            }
            .font(.subheadline)
            .foregroundStyle(.white)
        }
        .accessibilityIdentifier("shotguide.camera.storage.cleanup")
        .disabled(isRecording || cleaning || summary.removableBytes + summary.unsavedBytes == 0)
        .task { await refresh() }
        .confirmationDialog("Delete Failed Files?", isPresented: $confirming, titleVisibility: .visible) {
            if summary.removableBytes > 0 {
                Button("Delete \(size(summary.removableBytes))", role: .destructive) { clean(includingUnsaved: false) }
            }
            if summary.unsavedCount > 0 {
                Button("Also Delete \(summary.unsavedCount) Unsaved (\(size(summary.unsavedBytes)))", role: .destructive) {
                    clean(includingUnsaved: true)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(summary.unsavedCount > 0
                ? "Removes app files of finished and failed videos. Photos is not changed. Unsaved videos are not in Photos and cannot be recovered."
                : "Removes app files of finished and failed videos. Photos is not changed.")
        }
    }

    private func refresh() async { summary = await DeferredCaptureProcessing.shared.storageCleanupSummary() }

    private func clean(includingUnsaved: Bool) {
        cleaning = true
        Task {
            lastRemoved = await DeferredCaptureProcessing.shared.cleanUpStorage(includingUnsaved: includingUnsaved)
            await refresh()
            cleaning = false
        }
    }
}

/// GRIDINVIEW1112: the grid menu's open state, shared by its button and the layer that draws it.
@Observable
@MainActor
final class CameraGridMenuState {
    var presented = false
}

/// GRIDINVIEW1112: lifts the controls above the camera view's status layers while the grid menu is open, so the menu
/// is never under a banner. Only this small view reads the state, so opening the menu does not re-evaluate the camera view.
struct CameraGridMenuLift<Content: View>: View {
    let state: CameraGridMenuState
    let zIndex: Double
    @ViewBuilder let content: () -> Content

    var body: some View {
        content().zIndex(state.presented ? max(zIndex, 11) : zIndex)
    }
}

/// Where the grid button is, for the layer that draws its menu.
private struct CameraGridMenuAnchorKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

/// GRIDSLOW1111 / GRIDINVIEW1112: the grid button. It reports where it is; the menu is drawn by `CameraGridMenuLayer`.
private struct CameraGridMenuButton: View {
    let state: CameraGridMenuState
    let symbolName: String
    let contentRotationDegrees: Double
    let accessibilityLabel: String
    let accessibilityValue: String

    var body: some View {
        Button {
            if !state.presented { GridMenuTiming.requested(source: "tap") }
            state.presented.toggle()
        } label: {
            Image(systemName: symbolName)
                .rotationEffect(.degrees(contentRotationDegrees))
                // TOPPOS1001: anchor the menu to the full menu row, not the icon.
                .frame(height: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .anchorPreference(key: CameraGridMenuAnchorKey.self, value: .bounds) { $0 }
        .task {
            // GRIDSLOW1111: `-ShotGuideUITestGridMenuProbe` opens and closes the grid menu 12 times, after the camera
            // has started, so its opening time is measured without a finger.
            guard LaunchArguments.has(.uiTestGridMenuProbe) else { return }
            try? await Task.sleep(for: .seconds(6))
            for _ in 0..<12 {
                GridMenuTiming.requested(source: "probe")
                state.presented = true
                try? await Task.sleep(for: .milliseconds(1500))
                state.presented = false
                try? await Task.sleep(for: .milliseconds(1200))
            }
            CameraDiagnostics.shared.record("grid_menu_probe_finished")
        }
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(accessibilityValue)
        .accessibilityIdentifier("shotguide.camera.grid")
    }
}

/// GRIDINVIEW1112: the grid menu, drawn just under its button in the camera view. A touch anywhere outside it closes
/// it, as the popover did.
private struct CameraGridMenuLayer<MenuContent: View>: View {
    let state: CameraGridMenuState
    let anchor: Anchor<CGRect>?
    let maxHeight: CGFloat
    @ViewBuilder let menu: (Binding<Bool>) -> MenuContent
    private static var width: CGFloat { 330 }   // OVLSEP1030: two columns of checkboxes

    var body: some View {
        if state.presented, let anchor {
            GeometryReader { proxy in
                let source = proxy[anchor]
                let width = min(Self.width, proxy.size.width - 12)
                let x = min(max(source.midX - width / 2, 6), proxy.size.width - width - 6)
                let top = source.maxY + 6
                ZStack(alignment: .topLeading) {
                    Color.black.opacity(0.001)
                        .contentShape(Rectangle())
                        .onTapGesture { state.presented = false }
                        .accessibilityHidden(true)
                    CameraBoundedScrollContent(maxHeight: max(120, min(maxHeight, proxy.size.height - top - 12)),
                                               singlePass: true) {
                        menu(Binding(get: { state.presented }, set: { state.presented = $0 }))
                    }
                    .cameraTopMenuSurface(width: width)
                    .offset(x: x, y: top)
                    .onAppear { GridMenuTiming.appeared() }
                }
            }
        }
    }
}

/// GRIDSLOW1111 (user: the grid menu opens slowly): from the tap to the menu's content in the view tree, and to the main
/// thread's next free turn after it, which is about when the first frame with the menu can be drawn. Every open is logged.
@MainActor
enum GridMenuTiming {
    private static var requestedAt: Double?
    private static var source = "tap"
    private static var count = 0

    static func requested(source: String) {
        requestedAt = ProcessInfo.processInfo.systemUptime
        self.source = source
    }

    static func appeared() {
        guard let start = requestedAt else { return }
        requestedAt = nil
        let appeared = ProcessInfo.processInfo.systemUptime
        count += 1
        let index = count, from = source
        DispatchQueue.main.async {
            let idle = ProcessInfo.processInfo.systemUptime
            CameraDiagnostics.shared.record("grid_menu_opened", fields: [
                "source": from, "index": String(index),
                "appear_ms": String(format: "%.1f", (appeared - start) * 1000),
                "main_free_ms": String(format: "%.1f", (idle - start) * 1000)
            ])
        }
    }
}
