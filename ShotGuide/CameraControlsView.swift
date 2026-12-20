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

/// iOS 26-inspired controls for the live ShotGuide camera surface.
///
/// The view only mutates bindings and calls closures. It does not own an
/// AVCaptureSession, so a capture service can serialize session changes on its
/// own queue and remain independent of this UI.
struct CameraControlsView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State var quickTakeGestureStarted = false
    @GestureState var modePickerDragInProgress = false
    @State var modePickerDragging = false
    @State var modePickerInteraction = ModePickerInteractionReducer()
    @State var modePickerCenteredID: String?
    @State var modePickerHorizontalDrag: CGFloat = 0
    @State var modePickerLastTranslation: CGSize = .zero
    @State var modePickerLastPredictedEndTranslation: CGSize = .zero
    @State var modePickerCommitScheduled = false
    @State var modePickerDragOccurred = false
    @State var isAperturePopoverPresented = false
    @State private var isVideoFormatPopoverPresented = false
    @State private var showLowPhotoResolutions = false
    @AppStorage("camera.calibration.enabled") var calibrationEnabled = true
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
    /// AUDIT1113 (C2): lifted into the notch/Island ear, or a row of its own when the screen has none.
    let topChromePlacement: CameraTopChromePlacement
    /// AUDIT1113 (C2): points the bottom group is drawn higher; 0 with a home indicator (`CameraBottomControlsLift`).
    let bottomControlsLift: CGFloat
    let contentRotationDegrees: Double
    let recentThumbnail: Image?
    let recentResult: CaptureResult?
    let isCaptureDisabled: Bool
    /// INTERVAL1120: while interval photos run the shutter looks like a recording one: red ring and a stop square.
    let isPhotoIntervalRunning: Bool
    /// INTRING1123: start of the running interval; the shutter ring turns once per interval from here.
    let photoIntervalStartedUptime: TimeInterval?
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
    let onQuickTake: () -> Void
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
    let onEdit: () -> Void
    let onResourceStatus: () -> Void
    let onOverlayGridSlot: (CameraOverlayGridSlot) -> Void
    let onOverlayGridPhotoSelected: (CameraOverlayGridSlot, PhotosPickerItem) -> Void
    let onOverlayGridPhotoRemoved: (CameraOverlayGridSlot) -> Void
    let onOverlaySlotToggle: (CameraOverlayGridSlot) -> Void
    let onOverlayGridLayerToggle: (CameraOverlayGridSlot) -> Void
    let onOverlayPhotoLayerToggle: (CameraOverlayGridSlot) -> Void
    let onSettingsChanged: (ShotGuideCaptureSettings) -> Void
    let videoCaptureCropSize: CGSize?
    let photoCaptureCropSize: CGSize?
    /// LEVEL100: share of the full raster kept by the leveling crop, shown beside the resolution.
    var photoOutputPercent: Int? = nil
    let multiVideoCapturePixelSizes: [MultiCamPreviewPane: CGSize]
    let orientationLock: CameraOrientationLock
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

    var visibleModes: [CameraMode] {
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
    var pickerCurrentMode: CameraMode {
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

    var inlinePopoverHeight: CGFloat {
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
        topChromePlacement: CameraTopChromePlacement = .standardLift,
        bottomControlsLift: CGFloat = 0,
        contentRotationDegrees: Double = 0,
        recentThumbnail: Image? = nil,
        recentResult: CaptureResult? = nil,
        isCaptureDisabled: Bool = false,
        isPhotoIntervalRunning: Bool = false,
        photoIntervalStartedUptime: TimeInterval? = nil,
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
        onQuickTake: @escaping () -> Void = {},
        onCalibrate: @escaping () -> Void = {},
        onLUT: @escaping () -> Void = {},
        lutIsActive: Bool = false,
        lutIconColors: [Color]? = nil,
        lutIconFlag: String? = nil,
        showsLUTButton: Bool = true,
        processingOptions: Binding<CameraProcessingOptions> = .constant(CameraProcessingOptions()),
        onEdit: @escaping () -> Void = {},
        onResourceStatus: @escaping () -> Void = {},
        onOverlayGridSlot: @escaping (CameraOverlayGridSlot) -> Void = { _ in },
        onOverlayGridPhotoSelected: @escaping (CameraOverlayGridSlot, PhotosPickerItem) -> Void = { _, _ in },
        onOverlayGridPhotoRemoved: @escaping (CameraOverlayGridSlot) -> Void = { _ in },
        onOverlaySlotToggle: @escaping (CameraOverlayGridSlot) -> Void = { _ in },
        onOverlayGridLayerToggle: @escaping (CameraOverlayGridSlot) -> Void = { _ in },
        onOverlayPhotoLayerToggle: @escaping (CameraOverlayGridSlot) -> Void = { _ in },
        onSettingsChanged: @escaping (ShotGuideCaptureSettings) -> Void = { _ in },
        orientationLock: CameraOrientationLock = .automatic,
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
        self.topChromePlacement = topChromePlacement
        self.bottomControlsLift = bottomControlsLift
        self.contentRotationDegrees = contentRotationDegrees
        self.recentThumbnail = recentThumbnail
        self.recentResult = recentResult
        self.isCaptureDisabled = isCaptureDisabled
        self.isPhotoIntervalRunning = isPhotoIntervalRunning
        self.photoIntervalStartedUptime = photoIntervalStartedUptime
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
        self.onQuickTake = onQuickTake
        self.onCalibrate = onCalibrate
        self.onLUT = onLUT
        self.lutIsActive = lutIsActive
        self.lutIconColors = lutIconColors
        self.lutIconFlag = lutIconFlag
        self.showsLUTButton = showsLUTButton
        self._processingOptions = processingOptions
        self.onEdit = onEdit
        self.onResourceStatus = onResourceStatus
        self.onOverlayGridSlot = onOverlayGridSlot
        self.onOverlayGridPhotoSelected = onOverlayGridPhotoSelected
        self.onOverlayGridPhotoRemoved = onOverlayGridPhotoRemoved
        self.onOverlaySlotToggle = onOverlaySlotToggle
        self.onOverlayGridLayerToggle = onOverlayGridLayerToggle
        self.onOverlayPhotoLayerToggle = onOverlayPhotoLayerToggle
        self.onSettingsChanged = onSettingsChanged
        self.videoCaptureCropSize = videoCaptureCropSize
        self.photoCaptureCropSize = photoCaptureCropSize
        self.photoOutputPercent = photoOutputPercent
        self.multiVideoCapturePixelSizes = multiVideoCapturePixelSizes
        self.onLensStripFrameChanged = onLensStripFrameChanged
        self.onTopBarFrameChanged = onTopBarFrameChanged
        self.orientationLock = orientationLock
        self.gridMenu = gridMenu ?? CameraGridMenuState()
    }

    var body: some View {
        GeometryReader { proxy in
            let fullWidth = layoutSize?.width ?? proxy.size.width
            // IPADMAC1206 (user): on iPad and Mac the bars keep a phone's width, centred, instead of spreading
            // 14 buttons across the window. No iPhone is wider than this, so phones lay out as before.
            let width = min(fullWidth, Self.maxControlsWidth)
            let height = layoutSize?.height ?? proxy.size.height
            // AUDIT1113 (C2): an own capsule row takes its height from the panel's budget (0 on notch/Island phones).
            let expandedHeight = CameraUIControlMetrics.expandedPanelHeight(
                availableWidth: width,
                availableHeight: height - topChromePlacement.addedChromeHeight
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
            .frame(width: fullWidth, height: height)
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
        .modifier(BokkiProjectsHost(enabled: !modeSwitchOnly && !isRecording))
    }

    /// IPADMAC1206: widest the controls get (iPhone Pro Max is 440 pt wide).
    static let maxControlsWidth: CGFloat = 480

    /// FMTLEFT1101: status and settings buttons in the notch band (28 pt; still a comfortable target).
    static let compactStatusItemSize: CGFloat = 28

    var resourceStatusColor: Color {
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

    var photoSaveFormatTitle: String {
        let format = switch settings.photoCodec {
        case .raw: "RAW"
        case .jpeg: "JPG"
        case .heif: settings.savesPhotoAsPNG ? "PNG" : "HEIC"
        }
        // NATRAW1121: the capsule says when the shot is developed by the app.
        return settings.wantsNaturalPhoto ? "\(format) N" : format
    }

    var videoCodecChoices: [CaptureVideoCodec] {
        mode == .timeLapse ? [.hevc] : capability.supportedVideoCodecs
    }

    var cinematicApertureAdjustable: Bool {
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
    var apertureControlSupported: Bool {
        if mode == .cinematic { return capability.supportsCinematic }
        // SPTVID2801: spatial (stereo pair) capture must keep
        // system exposure; a custom lens-aperture exposure reset media services.
        if mode == .spatialVideo { return false }
        // APRPOR1017B: Portrait edits its aperture from the mode row; no second entry.
        if mode == .portrait { return false }
        return true
    }

    /// Software aperture range and default for non-Cinematic modes.
    var softwareApertureRange: ClosedRange<Double> {
        // APRALL2801: on hardware with a physical variable aperture, the slider
        // spans the real lens range; otherwise the software blur f-stop range.
        let hardware = capability.hardwareApertureStatus
        if hardware.isSupported, hardware.minimumAperture.isFinite, hardware.maximumAperture.isFinite,
           hardware.minimumAperture > 0, hardware.maximumAperture >= hardware.minimumAperture {
            return Double(hardware.minimumAperture)...Double(hardware.maximumAperture)
        }
        return SoftwareApertureRenderer.minimumFNumber...SoftwareApertureRenderer.maximumFNumber
    }
    /// RELQA1121: `mode` is the rail's mode, where Portrait shows as Photo (PORMRG1030), so Portrait is read
    /// from the settings. With `mode` the slider wrote the software blur value while Portrait drew its own.
    var softwareApertureBinding: Binding<Double> {
        Binding(
            get: {
                min(max(settings.mode == .portrait && !capability.hardwareApertureStatus.isSupported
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
                   !(updated.mode == .portrait && !hardware.isSupported) {
                    alignLensForHardwareAperture(&updated)
                }
                updated.simulatedAperture = Float(resolved)
                updated.softwareApertureEnabled = true
                if updated.mode == .portrait && !hardware.isSupported {
                    updated.portraitEffects.apertureFNumber = resolved
                    updated.portraitEffects.backgroundBlurEnabled = true
                }
                settings = updated
                notifySettingsChanged()
            }
        )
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

    var stabilizationSymbol: String {
        switch settings.effectiveVideoStabilizationIntent {
        case .off: "figure.walk"
        case .on: "figure.walk.motion"
        case .action: "figure.run"
        }
    }

    var stabilizationTint: Color {
        switch actionStabilizationState {
        case .blocked, .reduced: return .orange
        case .unavailable: return BokkiColors.textDisabled.color
        default: break
        }
        return settings.effectiveVideoStabilizationIntent.isEnabled ? .yellow : .white
    }

    var stabilizationAccessibilityValue: String {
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
    var stabilizationChipSuffix: String {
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
    var lightStatus: BokkiControlStatus {
        .whenSupported(currentLightSupported, reason: mode.requiresVideoRecording
            ? "No torch for this camera"
            : "No flash for this camera")
    }

    var livePhotoStatus: BokkiControlStatus {
        if isRecording { return .disabled("Unavailable while recording") }
        return .whenSupported(livePhotoSupported, reason: settings.photoCodec == .raw
            ? "Live Photo is off for RAW"
            : "Live Photo needs a photo mode")
    }

    var timerStatus: BokkiControlStatus {
        if isRecording { return .disabled("Unavailable while recording") }
        return .whenSupported(timerSupported, reason: "Timer is not available in this mode")
    }

    var horizonLockStatus: BokkiControlStatus {
        if isRecording { return .disabled("Unavailable while recording") }
        return .whenSupported(horizonSupported, reason: "Horizon Lock is not available in this mode")
    }

    var stabilizationStatus: BokkiControlStatus {
        if isRecording { return .disabled("Unavailable while recording") }
        return .whenSupported(stabilizationSupported, reason: "Stabilization applies to video only")
    }

    /// LIDAR1025: 깊이는 기기 단위 사실이다. 후면은 LiDAR 깊이 카메라로 대체 기기를 쓰므로 넓은/가상
    /// 렌즈에서 모니터가 돌고, 전면은 대체가 없어 선택된 렌즈만 본다(전면 TrueDepth는 되고 전면
    /// 울트라와이드는 안 된다). 토글 상태·표시등·프리뷰가 같은 술어를 써야 서로 어긋나지 않는다.
    /// LIDAR1025A: 후면이라도 대체가 거부되는 렌즈(초광각/망원, 1.95x 이상)는 프레임이 오지 않으므로
    /// 같은 술어가 토글까지 닫는다.
    var depthMonitorStatus: BokkiControlStatus {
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
    var depthMonitorActive: Bool {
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

    var microphoneStatus: BokkiControlStatus {
        if isRecording { return .disabled("Unavailable while recording") }
        return .whenSupported(enhancedMicrophoneModeSupported, reason: "Microphone modes apply to video only")
    }

    /// The microphone glyph names the active route, so the button says which
    /// microphone is live without opening the menu.
    var microphoneSymbol: String {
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

    var focusStatus: BokkiControlStatus {
        .whenSupported(capability.supportsManualFocus,
                       reason: "Manual focus is not available on this lens")
    }

    var whiteBalanceStatus: BokkiControlStatus {
        .whenSupported(capability.supportsManualWhiteBalance,
                       reason: "Manual white balance is not available on this lens")
    }

    /// 셔터는 상태가 둘뿐이다 — 누를 수 있거나, 시작/전환 처리 중이거나.
    var captureStatus: BokkiControlStatus {
        isCaptureDisabled ? .busy : .enabled
    }

    var photoDuringRecordingStatus: BokkiControlStatus {
        if !mode.supportsPhotoDuringRecording {
            return .unsupported(cameraUIString("camera.capture.photoDuringVideoUnsupported"))
        }
        return isCaptureDisabled ? .busy : .enabled
    }

    var flipCameraStatus: BokkiControlStatus {
        // RELQA1121: Multi Photo shoots the back lenses together; the button looked live and did nothing.
        if mode == .multiPhoto { return .unsupported("Multi Photo uses the back cameras") }
        return isRecording ? .disabled("Unavailable while recording") : .enabled
    }

    // LIBDEV1028B: the strip rules are `LensStripPolicy` (CameraModesKit, host tested).
    var sideStripLenses: [LensStripLens] {
        availableLenses.filter { $0.position == settings.position }.map(\.lensStripLens)
    }

    var lensStripPresets: [CameraZoomPreset] {
        LensStripPolicy.presets(
            mode: mode,
            isFront: settings.position == .front,
            zoomFactor: settings.zoomFactor,
            activePresets: capability.zoomPresets.map(\.factor),
            sideLenses: capability.lenses.filter { $0.position == settings.position }.map(\.lensStripLens),
            fallbackLenses: sideStripLenses
        ).map(CameraZoomPreset.init(factor:))
    }

    var displayedModePickerDrag: CGFloat {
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

    var bottomModeDragGesture: some Gesture {
        modeDragGesture(minimumDistance: 4)
    }

    var bottomButtonModeDragGesture: some Gesture {
        modeDragGesture(minimumDistance: 24)
    }

    var modePickerTransitionVisualState: ModePickerTransitionVisualState? {
        ModePickerTransitionVisualState.resolve(
            modes: visibleModes,
            currentMode: pickerCurrentMode,
            horizontalTranslation: Double(modePickerDragging ? displayedModePickerDrag : 0),
            itemStride: Double(CameraUIControlMetrics.modeItemStride)
        )
    }

    var bottomControlsVerticalOffset: CGFloat {
        // AUDIT1113 (C2): without a home indicator the group is drawn higher so the shutter ends on screen.
        CameraUIControlMetrics.bottomControlsVerticalOffset + 14 - bottomControlsLift
    }

    var recordingControlTitle: String? {
        switch recordingControlPhase {
        case .starting: return "Starting"
        case .finishing: return recordingRestartQueued ? "Restart queued" : "Restart"
        default: return nil
        }
    }

    var displayedShutterMode: CameraMode {
        guard modePickerDragging,
              let centeredID = modePickerCenteredID,
              let centeredMode = CameraMode(rawValue: centeredID) else {
            return mode
        }
        return centeredMode
    }

    var timeLapseIntervalTitle: String {
        timeLapseIntervalTitle(settings.timeLapseIntervalSeconds)
    }

    struct DropdownSettingMenu<Content: View>: View {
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
                        .foregroundStyle(BokkiColors.textSecondary.color)
                }
                .font(CameraSettingsUIStyle.rowFont)
                .padding(.horizontal, CameraSettingsUIStyle.rowHorizontalPadding)
                .frame(maxWidth: .infinity, minHeight: CameraSettingsUIStyle.rowMinimumHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .cameraSettingsRowSurface()
            .cameraInViewMenu(isPresented: $isPresented, arrowEdge: .bottom) {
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

    var showsProControls: Bool {
        mode != .cinematic
            && !settings.usesMultiCamSession
            && (capability.supportsManualExposure
                || capability.supportsManualFocus
                || capability.supportsManualWhiteBalance)
    }

    var manualISORange: ClosedRange<Double> {
        let minimum = Double(capability.minimumISO)
        let maximum = Double(capability.maximumISO)
        return minimum.isFinite && maximum.isFinite && minimum > 0 && maximum >= minimum
            ? minimum...max(minimum + 1, maximum)
            : 25...3_200
    }

    var manualISOBinding: Binding<Double> {
        Binding(
            get: { min(max(Double(settings.manualISO), manualISORange.lowerBound), manualISORange.upperBound) },
            set: {
                settings.manualISO = Float($0)
                notifySettingsChanged()
            }
        )
    }

    var manualFocusBinding: Binding<Double> {
        Binding(
            get: { Double(min(max(settings.manualFocusPosition, 0), 1)) },
            set: {
                settings.manualFocusPosition = Float($0)
                notifySettingsChanged()
            }
        )
    }

    var whiteBalanceTemperatureBinding: Binding<Double> {
        Binding(
            get: { Double(settings.whiteBalanceTemperature) },
            set: {
                settings.whiteBalanceTemperature = Float($0)
                notifySettingsChanged()
            }
        )
    }

    var whiteBalanceTintBinding: Binding<Double> {
        Binding(
            get: { Double(settings.whiteBalanceTint) },
            set: {
                settings.whiteBalanceTint = Float($0)
                notifySettingsChanged()
            }
        )
    }

    var histogramBinding: Binding<Bool> {
        Binding(
            get: { settings.histogramEnabled },
            set: { settings.histogramEnabled = $0; notifySettingsChanged() }
        )
    }

    var zebraBinding: Binding<Bool> {
        Binding(
            get: { settings.zebraEnabled },
            set: { settings.zebraEnabled = $0; notifySettingsChanged() }
        )
    }

    var focusPeakingBinding: Binding<Bool> {
        Binding(
            get: { settings.focusPeakingEnabled },
            set: { settings.focusPeakingEnabled = $0; notifySettingsChanged() }
        )
    }

    var waveformBinding: Binding<Bool> {
        Binding(
            get: { settings.waveformEnabled },
            set: { settings.waveformEnabled = $0; notifySettingsChanged() }
        )
    }

    var rgbParadeBinding: Binding<Bool> {
        Binding(
            get: { settings.rgbParadeEnabled },
            set: { settings.rgbParadeEnabled = $0; notifySettingsChanged() }
        )
    }

    var vectorscopeBinding: Binding<Bool> {
        Binding(
            get: { settings.vectorscopeEnabled },
            set: { settings.vectorscopeEnabled = $0; notifySettingsChanged() }
        )
    }

    var frontScreenLightBinding: Binding<Bool> {
        Binding(
            get: { settings.frontScreenLightEnabled },
            set: { settings.frontScreenLightEnabled = $0; notifySettingsChanged() }
        )
    }

    var availableShutterDurations: [Double] {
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

    var cinematicApertureRange: ClosedRange<Double> {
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

    var cinematicDefaultAperture: Float {
        let statusDefault = capability.cinematicStatus.defaultAperture
        return statusDefault.isFinite && statusDefault > 0
            ? statusDefault
            : (capability.cinematicDefaultAperture > 0 ? capability.cinematicDefaultAperture : 4.5)
    }

    var cinematicApertureBinding: Binding<Double> {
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

    var cinematicZoomReadbackTitle: String {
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

    var cinematicZoomReadbackAccessibilityValue: String {
        cinematicZoomReadbackTitle
    }

    // MPFLASH1110 (review 11/9 (5)): Multi Photo lights its LED only for flash On (MPTORCH1108) and never fires
    // a flash, so Auto has nothing to show there: it draws as off and a tap goes straight to On.
    private var multiPhotoFlashAutoIsOff: Bool { mode == .multiPhoto && settings.flashMode == .auto }

    var lightEnabled: Bool {
        if mode.requiresVideoRecording { return settings.torchLevel > 0 }
        return multiPhotoFlashAutoIsOff ? false : settings.flashMode != .off
    }

    var currentLightSupported: Bool {
        if mode.requiresVideoRecording {
            return capability.supportsTorch && availableLenses.contains(where: \.supportsTorch)
        }
        return capability.supportsFlash && availableLenses.contains(where: \.supportsFlash)
    }

    var lightAccessibilityLabel: String {
        if mode.requiresVideoRecording {
            return lightEnabled ? cameraUIString("camera.torch.on") : cameraUIString("camera.torch.off")
        }
        switch settings.flashMode {
        case .off: return cameraUIString("camera.flash.off")
        case .auto: return cameraUIString(multiPhotoFlashAutoIsOff ? "camera.flash.off" : "camera.flash.auto")
        case .on: return cameraUIString("camera.flash.on")
        }
    }

    var outputStoragePolicyTitle: String {
        outputStoragePolicyTitle(settings.outputStoragePolicy)
    }

    var audioFileStorageTitle: String {
        cameraUIString(
            settings.savePerRouteWAV
                ? "camera.output.movAndWAV"
                : "camera.output.movOnly"
        )
    }

    var portraitLightingIntensityValue: Double {
        min(max(Double(settings.portraitLightingIntensity), 0), 1)
    }

    var photoResolutionTitle: String {
        if mode == .multiPhoto { return "Per Sensor" }
        if mode == .photo || mode == .portrait {
            guard let size = photoCaptureCropSize else { return "Pending" }
            return "\(Int(size.width)) × \(Int(size.height))" + (photoOutputPercent.map { " · \($0)%" } ?? "")
        }
        if mode.isPhotoMode { return "Pending" }
        return Self.resolutionOnly(settings.photoResolution.displayLabel(portrait: outputIsPortrait))
    }

    var currentVideoResolutionTitle: String {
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

    var currentVideoFrameRateTitle: String {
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

    var currentVideoCodecTitle: String {
        videoCodecLabel(settings.videoCodec)
    }

    var exposureText: String {
        let value = settings.clampedExposure
        if value == 0 { return "0" }
        return value > 0 ? "+\(value.formatted(.number.precision(.fractionLength(1))))" : value.formatted(.number.precision(.fractionLength(1)))
    }

    var exposureBinding: Binding<Double> {
        Binding(
            get: { settings.clampedExposure },
            set: {
                settings.exposureBias = Float($0)
                notifySettingsChanged()
            }
        )
    }

    var gridSelectionTitle: String {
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

    var gridSelectionSymbolName: String {
        isGridSelectionEmpty ? CameraGridPreset.off.symbolName : "square.grid.3x3.fill"
    }

    var isBuiltInGridSelectionEmpty: Bool {
        !settings.gridPreset.isVisible && settings.resolvedNByNGridDimension == nil
    }

    var isGridSelectionEmpty: Bool {
        isBuiltInGridSelectionEmpty && settings.overlayGridSlot == nil
    }

    var nByNGridTitle: String {
        if let dimension = settings.resolvedNByNGridDimension {
            return "N×N grid (\(dimension)×\(dimension))"
        }
        return "N×N grid"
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
struct LUTRGBIcon: View {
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
struct CaptureStorageCleanupRow: View {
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
