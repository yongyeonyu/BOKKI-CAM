import AVFoundation
import CameraCore
import CameraContracts
import CameraHardwareKit
import CameraInteractionKit
import CameraMediaProcessing
import CameraModesKit
import CameraUI
import CoreGraphics
import enum DualCameraEngine.DualEncoderTopology
import enum DualCameraEngine.VideoEncodingQualityFloor
import enum DualCameraEngine.VideoPerformancePolicy
import Foundation
import StillModes
import VideoModes

/// BUBROT2701: use the photo preview's physical orientation for bubble axes.
enum PhotoLevelBubbleProjection {
    static func offset(gravity: SIMD3<Double>, orientation: CameraPhysicalOrientation,
                       contentRotationDegrees: Double) -> CGPoint {
        BubbleLevelProjection.offset(bubbleX: 0, bubbleY: 0, gravity: gravity,
            physicalOrientation: orientation, contentRotationDegrees: contentRotationDegrees)
    }
}

enum LUTEditingTarget: String, CaseIterable, Identifiable {
    case all, person, background
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: "All"
        case .person: "Person"
        case .background: "Background"
        }
    }
}

struct RegionalLUTPreference: Codable {
    var usesRegions = true
    var personIdentifier = "identity"
    var personIntensity = 1.0
    var backgroundIdentifier = "identity"
    var backgroundIntensity = 1.0
    var allIdentifier = "identity"
    var allIntensity = 1.0

    // ICDBG1001A: frame demand must not change when LUT assets finish loading.
    var requiresPreviewFrames: Bool {
        if usesRegions {
            return (personIdentifier != "identity" && personIntensity > 0)
                || (backgroundIdentifier != "identity" && backgroundIntensity > 0)
        }
        return allIdentifier != "identity" && allIntensity > 0
    }
}
import ImageIO

/// Product layout selection; legacy engine identifiers remain persisted for compatibility.
enum MultiCameraLayout: String, CaseIterable, Codable, Sendable {
    case pictureInPicture, speaker, equalSplit, portraitOnTop, landscapeOnTop, singleSensor

    var engineMode: CameraMode {
        switch self {
        case .portraitOnTop, .landscapeOnTop: .dualAspect
        default: .dualCapture
        }
    }

    var title: String {
        switch self {
        case .singleSensor: "Single Sensor + Script"
        case .pictureInPicture: "Picture in Picture"
        case .speaker: "Speaker"
        case .equalSplit: "Equal Split"
        case .portraitOnTop: "Portrait on Top"
        case .landscapeOnTop: "Landscape on Top"
        }
    }

    var symbol: String {
        switch self {
        case .singleSensor: "camera"
        case .pictureInPicture: "pip"
        case .speaker: "rectangle.split.2x1"
        case .equalSplit: "rectangle.split.1x2"
        case .portraitOnTop: "arrow.up"
        case .landscapeOnTop: "arrow.down"
        }
    }

    static func restored(rawValue: String?, legacyMode: CameraMode,
                         previewMode: MultiCamPreviewLayoutMode, verticalFirst: Bool) -> Self {
        if let rawValue, let layout = Self(rawValue: rawValue) { return layout }
        if legacyMode == .dualAspect { return verticalFirst ? .portraitOnTop : .landscapeOnTop }
        return Self(rawValue: previewMode.rawValue) ?? .pictureInPicture
    }
}

typealias ModePickerInteractionReducer = CameraInteractionKit.ModePickerInteractionReducer
typealias ModePickerCenterResolver = CameraInteractionKit.ModePickerCenterResolver
typealias ModePickerSwipeResolver = CameraInteractionKit.ModePickerSwipeResolver
typealias ModePickerTransitionVisualState = CameraInteractionKit.ModePickerTransitionVisualState
typealias CaptureTransitionOperation = CameraInteractionKit.CaptureTransitionOperation
typealias CaptureTransitionCoordinator = CameraInteractionKit.CaptureTransitionCoordinator
typealias CameraModePolicyRegistry = CameraModesKit.CameraModePolicyRegistry

typealias MicrophoneAuthorizationReadiness = CameraHardwareKit.MicrophoneAuthorizationReadiness
typealias MicrophoneRouteRole = CameraHardwareKit.MicrophoneRouteRole
typealias MicrophoneRouteReadiness = CameraHardwareKit.MicrophoneRouteReadiness
typealias MicrophoneRouteStatus = CameraHardwareKit.MicrophoneRouteStatus
typealias MicrophoneReadinessReport = CameraHardwareKit.MicrophoneReadinessReport

/// The state of the serialized capture graph.  Keeping this separate from
/// SwiftUI state makes interruptions and mode changes observable to callers
/// without exposing AVCaptureSession implementation details.
enum CaptureLifecycle: String, Sendable {
    case idle
    case configuring
    case ready
    case countdown
    case capturingPhoto
    case recording
    case paused
    case processing
    case interrupted
    case failed
}

typealias CaptureGraphDescriptor = CameraModesKit.SingleCameraGraphDescriptor

extension SingleCameraGraphDescriptor {
    static func forSettings(_ settings: ShotGuideCaptureSettings, sharesMovieData: Bool = false) -> CaptureGraphDescriptor {
        let normalized = settings.enforcingAudioPolicy()
        var contract = normalized.contractSettings
        contract.mode = normalized.singleCameraMode
        return SingleCameraGraphPolicy.descriptor(
            for: contract,
            livePhotoEnabled: normalized.livePhotoEnabled,
            enhancedMicrophoneEnabled: normalized.enhancedMicrophoneEnabled,
            horizonLockEnabled: normalized.horizonLockMode.isEnabled,
            sharesMovieData: sharesMovieData
        )
    }
}

extension CaptureGraphSignature {
    static func forSettings(
        _ settings: ShotGuideCaptureSettings,
        dualAspectUsesIndependentLenses: Bool
    ) -> CaptureGraphSignature {
        if settings.isSingleSensorCreator {
            return CaptureGraphSignature(family: .single, primaryPosition: settings.contractSettings.position,
                                         primaryLensID: settings.lensID, secondaryLensID: nil)
        }
        return CameraModePolicyRegistry.standard.graphPlan(
            settings: settings.contractSettings,
            generation: .initial,
            secondaryLensID: settings.dualBackLensID,
            dualAspectUsesIndependentLenses: dualAspectUsesIndependentLenses
        ).signature
    }
}

/// Product-level switches for the native-camera parity surface.  Existing
/// guide data remains intact, but the camera surface does not expose it.
struct CameraFeaturePolicy: Equatable, Sendable {
    var showsGuideOverlay: Bool
    var showsGuideControls: Bool
    var allowsGuideEditing: Bool
    var showsQualityLab: Bool
    var allowsDualCapture: Bool

    static let nativeCameraParity = CameraFeaturePolicy(
        showsGuideOverlay: false,
        showsGuideControls: false,
        allowsGuideEditing: false,
        showsQualityLab: false,
        allowsDualCapture: false
    )
}

enum CameraLensPosition: String, Codable, CaseIterable, Sendable {
    case front
    case back
}

enum CameraSensorRotation: String, CaseIterable, Codable, Identifiable, Sendable {
    case automatic = "auto"
    case zero = "0"
    case ninety = "90"
    case oneEighty = "180"
    case twoSeventy = "270"

    var id: String { rawValue }

    /// User-facing rotation relative to an upright portrait sensor. `nil`
    /// keeps the RotationCoordinator result for the selected sensor.
    var uprightRotationDegrees: Double? {
        switch self {
        case .automatic: nil
        case .zero: 0
        case .ninety: 90
        case .oneEighty: 180
        case .twoSeventy: 270
        }
    }

    /// AVCapture uses 90° for the upright portrait output. Keep that raw
    /// connection angle separate from the user-facing upright value.
    var videoRotationAngle: Double? {
        uprightRotationDegrees.map { ($0 + 90).truncatingRemainder(dividingBy: 360) }
    }

    var title: String {
        switch self {
        case .automatic: "Auto"
        case .zero: "0°"
        case .ninety: "90°"
        case .oneEighty: "180°"
        case .twoSeventy: "270°"
        }
    }
}

/// Controls whether the saved media follows the device or stays in a fixed
/// capture orientation. The capture controller maps this value to the same
/// rotation used by its preview connections.
enum VideoCaptureFraming: String, Codable, CaseIterable, Sendable {
    case automatic
    case landscape

    var title: String { self == .automatic ? "Automatic" : "Landscape" }
}

extension VideoFramingGeometry {
    static func landscapeRatio(_ aspect: CameraAspectRatio) -> CGFloat {
        switch aspect {
        case .fourByThree: 4 / 3
        case .oneByOne: 1
        case .sixteenByNine, .nineBySixteen: 16 / 9
        }
    }
}

enum CameraOrientationLock: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic
    case portrait
    case landscape

    var id: String { rawValue }

    var localizationKey: String {
        switch self {
        case .automatic: return "camera.orientation.automatic"
        case .portrait: return "camera.orientation.portrait"
        case .landscape: return "camera.orientation.landscape"
        }
    }

    func usesHorizonLevelPreviewRotation(for mode: CameraMode) -> Bool {
        self == .automatic
    }
}

enum CameraInterfaceOrientation: String, Codable, CaseIterable, Sendable {
    case portrait
    case portraitUpsideDown
    case landscapeLeft
    case landscapeRight

    var videoRotationAngle: Double {
        switch self {
        case .portrait: 90
        case .portraitUpsideDown: 270
        case .landscapeLeft: 180
        case .landscapeRight: 0
        }
    }

    var isLandscape: Bool {
        self == .landscapeLeft || self == .landscapeRight
    }

    func contentRotationDegrees(
        for physicalOrientation: CameraPhysicalOrientation
    ) -> Double {
        let expectedPhysicalAngle: Double
        switch self {
        case .portrait: expectedPhysicalAngle = 0
        case .portraitUpsideDown: expectedPhysicalAngle = 180
        case .landscapeLeft: expectedPhysicalAngle = -90
        case .landscapeRight: expectedPhysicalAngle = 90
        }
        let difference = (physicalOrientation.modeTextRotationAngle - expectedPhysicalAngle)
            .truncatingRemainder(dividingBy: 360)
        if difference > 180 { return difference - 360 }
        if difference <= -180 { return difference + 360 }
        return difference
    }
}

struct CameraOrientationState: Equatable, Sendable {
    let interfaceOrientation: CameraInterfaceOrientation
    let epoch: UInt64
    let isLocked: Bool

    var videoRotationAngle: Double {
        interfaceOrientation.videoRotationAngle
    }
}

enum CameraLensKind: String, Equatable, Sendable {
    case wide
    case ultraWide
    case telephoto
    case trueDepth
    case dual
    case dualWide
    case triple
    case unknown
}

struct CameraLens: Identifiable, Hashable, Sendable {
    let id: String
    let position: CameraLensPosition
    let kind: CameraLensKind
    let localizedName: String
    let minimumZoomFactor: Double
    let maximumZoomFactor: Double
    let supportsFlash: Bool
    let supportsTorch: Bool
    let supportsDepth: Bool
    let nativeZoomFactor: Double
    let isVirtualDevice: Bool
    let minimumFocusDistanceMillimeters: Int
    /// APRLNS2801: the lens has a physical variable aperture (iOS 27 lensAperture range).
    var supportsVariableAperture = false

    init(
        id: String,
        position: CameraLensPosition,
        kind: CameraLensKind,
        localizedName: String,
        minimumZoomFactor: Double = 1,
        maximumZoomFactor: Double = 1,
        supportsFlash: Bool = false,
        supportsTorch: Bool = false,
        supportsDepth: Bool = false,
        nativeZoomFactor: Double = 1,
        isVirtualDevice: Bool = false,
        minimumFocusDistanceMillimeters: Int = -1
    ) {
        self.id = id
        self.position = position
        self.kind = kind
        self.localizedName = localizedName
        self.minimumZoomFactor = minimumZoomFactor
        self.maximumZoomFactor = maximumZoomFactor
        self.supportsFlash = supportsFlash
        self.supportsTorch = supportsTorch
        self.supportsDepth = supportsDepth
        self.nativeZoomFactor = nativeZoomFactor
        self.isVirtualDevice = isVirtualDevice
        self.minimumFocusDistanceMillimeters = minimumFocusDistanceMillimeters
    }
}

struct CameraFormat: Identifiable, Hashable, Sendable {
    let id: String
    let deviceID: String
    let position: CameraLensPosition
    let width: Int
    let height: Int
    let minimumFrameRate: Double
    let maximumFrameRate: Double
    let pixelFormatType: UInt32
    let supportsHDR: Bool
    let supportsMultiCam: Bool
    let supportsCinematicVideo: Bool
    let supportsSpatialVideo: Bool
    var supportedColorSpaceRawValues: [Int] = [AVCaptureColorSpace.sRGB.rawValue]

    var supportedStabilizationModes: [Int] = []
    // FPSSEL1007: generic video ranges may exceed native Cinematic support.
    var cinematicMinimumFrameRate: Double? = nil
    var cinematicMaximumFrameRate: Double? = nil

    func supportsStandardVideoColor(hdrEnabled: Bool) -> Bool {
        CameraCaptureColorSpacePolicy.preferred(
            supported: supportedColorSpaceRawValues.compactMap(AVCaptureColorSpace.init(rawValue:)),
            hdrEnabled: hdrEnabled && supportsHDR
        ) != nil
    }

    var dimensions: CGSize {
        CGSize(width: width, height: height)
    }
}

/// One capability contract for the Video picker and combination defaults.
enum VideoCombinationFormatPolicy {
    static func actionHorizonLockStatus(for settings: ShotGuideCaptureSettings) -> ActionHorizonLockStatus {
        guard VideoModeStabilizationPolicy.supportsUserChoice(for: settings.mode),
              settings.effectiveVideoStabilizationChoice == .action else { return .available }
        return VideoModeStabilizationPolicy.actionHorizonLockStatus(
            horizonLockEnabled: settings.horizonLockMode.isEnabled
        )
    }

    static func stabilizationMode(for settings: ShotGuideCaptureSettings) -> AVCaptureVideoStabilizationMode? {
        switch VideoModeStabilizationPolicy.movieOutputPreference(
            for: settings.singleCameraMode, horizonLockEnabled: settings.horizonLockMode.isEnabled,
            shakeStrength: settings.shakeStabilizationStrength, fallback: settings.stabilization,
            choice: settings.effectiveVideoStabilizationChoice
        ) {
        case .off: return nil
        case .automatic: return nil
        case .standard: return .standard
        case .cinematic: return .cinematic
        case .cinematicExtended: return .cinematicExtended
        case .cinematicExtendedEnhanced:
            if #available(iOS 18.0, *) { return .cinematicExtendedEnhanced }
            return nil
        case .previewOptimized, .lowLatency:
            return nil // ACTLAT1006: preview modes must not select recording formats.
        }
    }

    static func shouldSelectMaximum(previous: ShotGuideCaptureSettings, updated: ShotGuideCaptureSettings) -> Bool {
        updated.mode == .video && (previous.mode != .video
            || previous.position != updated.position || previous.lensID != updated.lensID
            || previous.horizonLockMode != updated.horizonLockMode
            || previous.enhancedMicrophoneEnabled != updated.enhancedMicrophoneEnabled
            // STBAUT1011: toggling unified EIS resolves against the selected
            // format; it must not reset the user's resolution or frame rate.
            || previous.hdrEnabled != updated.hdrEnabled)
    }

    static func options(settings: ShotGuideCaptureSettings, capability: CaptureCapability) -> [DualCaptureVideoOption] {
        guard actionHorizonLockStatus(for: settings) == .available else { return [] }
        if settings.singleCameraMode == .video, settings.effectiveVideoStabilizationChoice == .action,
           #unavailable(iOS 18.0) { return [] }
        guard let deviceID = settings.lensID ?? capability.activeVideoDeviceID else { return [] }
        let stabilization = stabilizationMode(for: settings)
        let isAction = settings.singleCameraMode == .video && settings.effectiveVideoStabilizationChoice == .action
        var result = Set<DualCaptureVideoOption>()
        var nativeAspectResult = Set<DualCaptureVideoOption>()
        for format in capability.formats where format.deviceID == deviceID && format.position == settings.position {
            guard format.supportsStandardVideoColor(hdrEnabled: settings.hdrEnabled),
                  !settings.enhancedMicrophoneEnabled || format.supportsMultiCam,
                  stabilization.map({ format.supportedStabilizationModes.contains($0.rawValue) }) ?? true else { continue }
            let resolution = CaptureVideoResolution(width: format.width, height: format.height)
            guard isAction || resolution.atLeastHD720 else { continue }
            let rates = [24.0, 25, 30, 48, 50, 60, 120, 240, format.maximumFrameRate]
            for fps in rates where fps.isFinite && fps > 0 && (isAction || fps <= 240.01)
                && fps >= format.minimumFrameRate - 0.01 && fps <= format.maximumFrameRate + 0.01 {
                if settings.horizonLockMode.isEnabled,
                   CameraCaptureService.exceedsObservedHorizonLockHardwareBudget(
                    width: format.width, height: format.height, frameRate: fps) { continue }
                let option = DualCaptureVideoOption(resolution: resolution, frameRate: fps,
                                                    width: format.width, height: format.height)
                result.insert(option)
                if isNativeAspect(width: format.width, height: format.height, aspect: settings.aspectRatio) {
                    nativeAspectResult.insert(option)
                }
            }
        }
        // NATIVE43 (MODSW1015A): a 4:3 take must come from a native 4:3 sensor format, so no
        // post-record HEVC crop export is ever needed (≈3 s on 4K, plus a second encode).
        // Other aspect ratios keep the full format list (16:9 never crops; 1:1 is unchanged).
        if settings.singleCameraMode == .video, settings.aspectRatio == .fourByThree {
            result = nativeAspectResult
        }
        return result.sorted {
            let lhs = Int64($0.width) * Int64($0.height)
            let rhs = Int64($1.width) * Int64($1.height)
            if lhs != rhs { return lhs > rhs }
            if $0.frameRate != $1.frameRate { return $0.frameRate > $1.frameRate }
            return $0.width > $1.width
        }
    }

    /// True when the sensor format already has the aspect (orientation-independent, 1% tolerance).
    static func isNativeAspect(width: Int, height: Int, aspect: CameraAspectRatio) -> Bool {
        guard width > 0, height > 0 else { return false }
        let target: Double
        switch aspect {
        case .fourByThree: target = 4.0 / 3.0
        case .sixteenByNine, .nineBySixteen: target = 16.0 / 9.0
        case .oneByOne: return false
        }
        let ratio = Double(max(width, height)) / Double(min(width, height))
        return abs(ratio - target) < 0.01 * target
    }

    /// True when the active lens has at least one native 4:3 video format.
    static func supportsNativeFourByThree(settings: ShotGuideCaptureSettings, capability: CaptureCapability) -> Bool {
        guard let deviceID = settings.lensID ?? capability.activeVideoDeviceID else { return false }
        return capability.formats.contains {
            $0.deviceID == deviceID && $0.position == settings.position
                && $0.supportsStandardVideoColor(hdrEnabled: settings.hdrEnabled)
                && isNativeAspect(width: $0.width, height: $0.height, aspect: .fourByThree)
        }
    }

    /// NATIVE43: when 4:3 is selected for single-camera Video, a stored 16:9 raster is replaced by
    /// the best native 4:3 combination (most pixels, then the highest rate not above the request).
    /// Returns nil when nothing needs to change or no native 4:3 combination exists.
    static func nativeFourByThreeReplacement(
        for settings: ShotGuideCaptureSettings,
        capability: CaptureCapability
    ) -> (resolution: CaptureVideoResolution, frameRate: Double)? {
        guard settings.singleCameraMode == .video, !settings.usesMultiCamSession,
              settings.aspectRatio == .fourByThree, !settings.videoResolution.isAutomatic,
              !settings.horizonLockMode.isEnabled else { return nil }
        let options = options(settings: settings, capability: capability)
        guard !options.isEmpty else { return nil }
        let current = options.contains {
            max($0.width, $0.height) == max(settings.videoResolution.width, settings.videoResolution.height)
                && min($0.width, $0.height) == min(settings.videoResolution.width, settings.videoResolution.height)
                && Int($0.frameRate.rounded()) == Int(settings.frameRate.rounded())
        }
        if current { return nil }
        let best = options.max {
            let l = Int64($0.width) * Int64($0.height), r = Int64($1.width) * Int64($1.height)
            return l == r ? $0.frameRate < $1.frameRate : l < r
        }
        guard let best else { return nil }
        let sameRaster = options.filter { $0.width == best.width && $0.height == best.height }
        let rate = sameRaster.map(\.frameRate).filter { $0 <= settings.frameRate + 0.01 }.max()
            ?? sameRaster.map(\.frameRate).max() ?? best.frameRate
        return (best.resolution, rate)
    }

    static func selectedPhysicalSensorID(settings: ShotGuideCaptureSettings, capability: CaptureCapability) -> String? {
        let physical = capability.lenses.filter { !$0.isVirtualDevice && $0.position == settings.position }
        if let requested = settings.lensID, physical.contains(where: { $0.id == requested }) { return requested }
        if let observed = capability.zoomReadback.activeLensID,
           physical.contains(where: { $0.id == observed }) { return observed }
        if let observedName = capability.zoomReadback.activeLensName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !observedName.isEmpty,
           let observed = physical.first(where: {
               $0.localizedName.localizedCaseInsensitiveCompare(observedName) == .orderedSame
           }) {
            return observed.id
        }
        if let observedKind = capability.zoomReadback.activeLensKind {
            let matches = physical.filter { $0.kind == observedKind }
            if matches.count == 1, let observed = matches.first { return observed.id }
        }
        return physical.first(where: { $0.id == capability.activeVideoDeviceID })?.id
    }
}

enum CameraCaptureColorSpacePolicy {
    static func preferred(supported: [AVCaptureColorSpace], hdrEnabled: Bool) -> AVCaptureColorSpace? {
        let preference: [AVCaptureColorSpace] = hdrEnabled
            ? [.HLG_BT2020, .P3_D65, .sRGB]
            : [.P3_D65, .sRGB]
        return preference.first(where: supported.contains)
    }
}

/// Public AVFoundation photo-pipeline capabilities. These are observations of
/// the active device/output only; they do not imply access to Apple's private
/// ISP algorithms.
struct CapturePhotoQualityCapabilities: Equatable, Sendable {
    var supportsHEIF = false
    var supportsZeroShutterLag = false
    var supportsResponsiveCapture = false
    var supportsDeferredDelivery = false
    var supportsVirtualDeviceFusion = false
    var supportsContentAwareDistortionCorrection = false
    var supportsStillImageStabilization = false
    var maximumPhotoWidth = 0
    var maximumPhotoHeight = 0
}

struct CameraZoomPreset: Identifiable, Hashable, Sendable {
    let factor: Double

    var id: String { String(format: "%.3f", factor) }

    static func mergingPhysicalLenses(_ presets: [CameraZoomPreset], lenses: [CameraLens]) -> [CameraZoomPreset] {
        // minimumZoomFactor comes from the device's system zoom range and
        // display multiplier; nativeZoomFactor is an optical FOV estimate.
        let physical = lenses.filter { !$0.isVirtualDevice }
        let ultraWide = physical.first { $0.kind == .ultraWide }
        let base = presets.map(\.factor).filter { ultraWide == nil || $0 >= 1 }
        let systemFactors = physical.filter { $0.kind != .ultraWide }.map(\.minimumZoomFactor)
            + (ultraWide.map { [$0.minimumZoomFactor] } ?? [])
        return Set((base + systemFactors).map { ($0 * 10).rounded() / 10 })
            .sorted().map(CameraZoomPreset.init(factor:))
    }
}

typealias CameraZoomSource = VideoZoomReadbackSource

struct CameraZoomReadback: Equatable, Sendable {
    var requestedDisplayFactor = 1.0
    var appliedDisplayFactor = 1.0
    var appliedHardwareFactor = 1.0
    var displayMultiplier = 1.0
    var activeLensID: String?
    var activeLensKind: CameraLensKind?
    var activeLensName: String?
    var activeLensNativeFactor: Double?
    var source = CameraZoomSource.unavailable
    var fallbackReason = "unavailable"
    var switchOverDisplayFactors: [Double] = []
    var cinematicMinimumDisplayFactor: Double?
    var cinematicMaximumDisplayFactor: Double?

    static let unavailable = CameraZoomReadback()
}

struct CaptureCapability: Equatable, Sendable {
    var lenses: [CameraLens] = []
    var formats: [CameraFormat] = []
    var activeVideoDeviceID: String?
    var activeVideoResolution: CaptureVideoResolution?
    var activePhotoResolution: CapturePhotoResolution?
    var activeVideoFrameRate: Double? = nil
    var hasFrontCamera = false
    var hasBackCamera = false
    var supportsDepth = false
    /// Depth is per sensor: iPhone 11 has TrueDepth on the front only, so a rear
    /// depth monitor must not be offered there. Falls back to the device-wide flag
    /// when lens facts are not known yet.
    func supportsDepth(at position: CameraLensPosition) -> Bool {
        lenses.isEmpty ? supportsDepth : lenses.contains { $0.position == position && $0.supportsDepth }
    }
    var supportsPortraitLighting = false
    var supportsRAW = false
    var supportsLivePhoto = false
    var supportsProRes = false
    var supportsHDR = false
    var supportsCinematic = false
    var supportsSlowMotion = false
    var supportsDualCapture = false
    var supportsMultiPhoto = false
    var supportsDualAspect = false
    var supportsCreator = false
    var supportsPano = false
    var supportsSpatialPhoto = false
    var supportsSpatialVideo = false
    var supportsCameraControls = false
    var supportsTorch = false
    var supportsFlash = false
    var supportsVideoStabilization = false
    /// Last connection preference requested by AVFoundation, when observed.
    var preferredVideoStabilizationModeRawValue: Int? = nil
    /// Actual connection mode currently active; it can differ from preference.
    var activeVideoStabilizationModeRawValue: Int? = nil
    var multiCameraStabilization: [String: VideoStabilizationStatus] = [:]
    var supportsAudio = false
    var supportsPauseResume = false
    var supportsPhotoDuringRecording = false
    var supportsBurst = false
    var supportsQuickTake = false
    var supportsAEAFLock = false
    var supportsAutoMacro = false
    var cinematicMinimumAperture: Float = 0
    var cinematicMaximumAperture: Float = 0
    var cinematicDefaultAperture: Float = 0
    var cinematicMinimumZoomFactor: Double = 0
    var cinematicMaximumZoomFactor: Double = 0
    var cinematicMinimumFrameRate: Double = 0
    var cinematicMaximumFrameRate: Double = 0
    var cinematicStatus = CinematicCapabilityStatus.unavailable
    /// APRALL2801: physical lens-aperture readback for non-Cinematic modes.
    var hardwareApertureStatus = HardwareApertureCapabilityStatus.unavailable
    var minimumISO: Float = 0
    var maximumISO: Float = 0
    var minimumExposureDurationSeconds: Double = 0
    var maximumExposureDurationSeconds: Double = 0
    var maximumWhiteBalanceGain: Float = 0
    var supportsManualExposure = false
    var supportsManualFocus = false
    var supportsManualWhiteBalance = false
    var supportedPhotoResolutions: [CapturePhotoResolution] = []
    var photoQuality = CapturePhotoQualityCapabilities()
    var supportedVideoCodecs: [CaptureVideoCodec] = []
    var zoomPresets: [CameraZoomPreset] = []
    var zoomReadback = CameraZoomReadback.unavailable

    static let unavailable = CaptureCapability()

    /// A single-sensor readback does not rediscover the other capture graphs.
    /// Preserve their last authoritative support report while replacing the
    /// active sensor's formats, zoom and cinematic controls with fresh values.
    func preservingCoordinatedModeSupport(from previous: CaptureCapability) -> CaptureCapability {
        var result = self
        result.supportsDualCapture = previous.supportsDualCapture
        result.supportsCreator = previous.supportsCreator
        result.supportsMultiPhoto = previous.supportsMultiPhoto
        return result
    }

    var availableModes: [CameraMode] {
        CameraModePolicyRegistry.standard.availableModes(for: modePolicyCapability)
    }

    func supports(_ mode: CameraMode) -> Bool {
        CameraModePolicyRegistry.standard.supports(mode, capability: modePolicyCapability)
    }

    private var modePolicyCapability: CameraCore.CaptureCapability {
        CameraCore.CaptureCapability(
            formats: formats.map {
                CameraCore.VideoFormat(
                    id: $0.id,
                    width: $0.width,
                    height: $0.height,
                    minimumFrameRate: $0.minimumFrameRate,
                    maximumFrameRate: $0.maximumFrameRate,
                    supportsHDR: $0.supportsHDR
                )
            },
            hasFrontCamera: hasFrontCamera,
            hasBackCamera: hasBackCamera,
            supportsDepth: supportsDepth,
            supportsRAW: supportsRAW,
            supportsLivePhoto: supportsLivePhoto,
            supportsProRes: supportsProRes,
            supportsHDR: supportsHDR,
            supportsCinematic: supportsCinematic,
            supportsSlowMotion: supportsSlowMotion,
            supportsDualCapture: supportsDualCapture,
            supportsMultiPhoto: supportsMultiPhoto,
            supportsDualAspect: supportsDualAspect,
            supportsCreator: supportsCreator,
            supportsPano: supportsPano,
            supportsSpatialPhoto: supportsSpatialPhoto,
            supportsSpatialVideo: supportsSpatialVideo,
            supportsAudio: supportsAudio,
            supportsVideoStabilization: supportsVideoStabilization
        )
    }
}

enum CaptureFlashMode: String, Codable, CaseIterable, Hashable, Sendable {
    case off
    case auto
    case on
}

enum CapturePhotoCodec: String, Codable, CaseIterable, Hashable, Sendable {
    case heif
    case jpeg
    case raw

    var avCodec: AVVideoCodecType? {
        switch self {
        case .heif: return .hevc
        case .jpeg, .raw: return nil
        }
    }
}

struct CapturePhotoResolution: RawRepresentable, Codable, Hashable, Sendable {
    let width: Int
    let height: Int

    init(width: Int, height: Int) {
        precondition(width > 0 && height > 0)
        self.width = width
        self.height = height
    }

    init?(rawValue: String) {
        switch rawValue {
        case "automatic":
            self = .megapixels48
        case "megapixels12":
            self = .megapixels12
        case "megapixels24":
            self = .megapixels24
        case "megapixels48":
            self = .megapixels48
        default:
            let parts = rawValue.lowercased().split(separator: "x", omittingEmptySubsequences: false)
            guard parts.count == 2,
                  let width = Int(parts[0]),
                  let height = Int(parts[1]),
                  width > 0,
                  height > 0 else { return nil }
            self.init(width: width, height: height)
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawValue = try container.decode(String.self)
        guard let resolution = Self(rawValue: rawValue) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported photo resolution: \(rawValue)"
            )
        }
        self = resolution
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    static let megapixels12 = CapturePhotoResolution(width: 4_032, height: 3_024)
    static let megapixels24 = CapturePhotoResolution(width: 5_712, height: 4_284)
    static let megapixels48 = CapturePhotoResolution(width: 8_064, height: 6_048)

    var rawValue: String { "\(width)x\(height)" }
    var pixelCount: Int { width * height }
    /// True for rasters at or above 1920x1080. Modes that drop sub-1080 options
    /// use this (1080p stays; smaller drops out).
    var atLeastHD1080: Bool { max(width, height) >= 1_920 && min(width, height) >= 1_080 }
    var dimensions: CMVideoDimensions {
        CMVideoDimensions(width: Int32(width), height: Int32(height))
    }

    func displayLabel(portrait: Bool) -> String {
        let displayWidth = portrait ? min(width, height) : max(width, height)
        let displayHeight = portrait ? max(width, height) : min(width, height)
        let divisor = Self.greatestCommonDivisor(displayWidth, displayHeight)
        return "\(displayWidth) × \(displayHeight) · \(displayWidth / divisor):\(displayHeight / divisor)"
    }

    static func sortedUnique<S: Sequence>(_ resolutions: S) -> [CapturePhotoResolution]
    where S.Element == CapturePhotoResolution {
        Set(resolutions).sorted {
            if $0.pixelCount != $1.pixelCount { return $0.pixelCount < $1.pixelCount }
            if $0.width != $1.width { return $0.width < $1.width }
            return $0.height < $1.height
        }
    }

    private static func greatestCommonDivisor(_ lhs: Int, _ rhs: Int) -> Int {
        var a = abs(lhs)
        var b = abs(rhs)
        while b != 0 {
            (a, b) = (b, a % b)
        }
        return max(a, 1)
    }
}

enum CaptureVideoCodec: String, Codable, CaseIterable, Hashable, Sendable {
    case h264
    case hevc
    case proRes422
    case av1Experimental

    var avCodec: AVVideoCodecType {
        switch self {
        case .h264: return .h264
        case .hevc: return .hevc
        case .proRes422: return .proRes422
        case .av1Experimental: return .hevc
        }
    }
}

enum CameraAspectRatio: String, Codable, CaseIterable, Identifiable, Sendable {
    case fourByThree = "4:3"
    case sixteenByNine = "16:9"
    case oneByOne = "1:1"
    case nineBySixteen = "9:16"

    var id: String { rawValue }
}

struct CaptureVideoResolution: RawRepresentable, Codable, Hashable, Sendable {
    let width: Int
    let height: Int

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    init?(rawValue: String) {
        switch rawValue {
        case "automatic": self = .automatic
        case "hd720": self = .hd720
        case "hd1080": self = .hd1080
        case "uhd4K": self = .uhd4K
        default:
            let parts = rawValue.lowercased().split(separator: "x", omittingEmptySubsequences: false)
            guard parts.count == 2,
                  let width = Int(parts[0]),
                  let height = Int(parts[1]),
                  width > 0,
                  height > 0 else { return nil }
            self.init(width: width, height: height)
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawValue = try container.decode(String.self)
        guard let resolution = Self(rawValue: rawValue) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported video resolution: \(rawValue)"
            )
        }
        self = resolution
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    static let automatic = CaptureVideoResolution(width: 0, height: 0)
    static let hd720 = CaptureVideoResolution(width: 1_280, height: 720)
    static let hd1080 = CaptureVideoResolution(width: 1_920, height: 1_080)
    static let uhd4K = CaptureVideoResolution(width: 3_840, height: 2_160)

    var rawValue: String {
        isAutomatic ? "automatic" : "\(width)x\(height)"
    }

    var isAutomatic: Bool {
        width == 0 || height == 0
    }

    var pixelCount: Int {
        width * height
    }

    /// Sub-HD rasters are never offered as a selectable video option.
    ///
    /// A raster counts as below HD when it is narrower *and* shorter than
    /// 1280x720 on the corresponding edge, so 1280x720 itself stays available
    /// while 960x540, 1024x768 and 640x480 drop out. Orientation does not
    /// matter: the comparison uses the long and short edge.
    var meetsMinimumVideoResolution: Bool {
        guard !isAutomatic else { return true }
        return max(width, height) >= 1_280 && min(width, height) >= 720
    }

    /// True for rasters at or above 1920x1080. Multi-camera, multi-photo and
    /// single video modes do not offer anything BELOW 1920x1080 (1080p itself
    /// stays available; 720p and smaller drop out).
    var atLeastHD1080: Bool {
        guard !isAutomatic else { return true }
        return max(width, height) >= 1_920 && min(width, height) >= 1_080
    }

    /// 720p-inclusive gate for the video resolution picker (4K·1080p·720p).
    var atLeastHD720: Bool {
        guard !isAutomatic else { return true }
        return max(width, height) >= 1_280 && min(width, height) >= 720
    }

    var dimensions: CMVideoDimensions? {
        guard !isAutomatic else { return nil }
        return CMVideoDimensions(width: Int32(width), height: Int32(height))
    }

    var sessionPreset: AVCaptureSession.Preset {
        switch (width, height) {
        case (1_280, 720): return .hd1280x720
        case (1_920, 1_080): return .hd1920x1080
        case (3_840, 2_160): return .hd4K3840x2160
        default: return isAutomatic ? .high : .inputPriority
        }
    }

    func maximumAspectCrop(
        portrait: Bool,
        deviceOrientation: CameraPhysicalOrientation
    ) -> CaptureVideoResolution {
        guard !isAutomatic else { return self }
        let deviceIsPortrait = deviceOrientation == .portrait
            || deviceOrientation == .portraitUpsideDown
        let canvasWidth = deviceIsPortrait ? min(width, height) : max(width, height)
        let canvasHeight = deviceIsPortrait ? max(width, height) : min(width, height)
        let targetRatio = portrait ? 9.0 / 16.0 : 16.0 / 9.0
        let canvasRatio = Double(canvasWidth) / Double(max(canvasHeight, 1))
        let even: (Double, Int) -> Int = { value, maximum in
            min(maximum, max(2, Int((value / 2).rounded()) * 2))
        }
        if canvasRatio > targetRatio {
            return CaptureVideoResolution(
                width: even(Double(canvasHeight) * targetRatio, canvasWidth),
                height: canvasHeight
            )
        }
        return CaptureVideoResolution(
            width: canvasWidth,
            height: even(Double(canvasWidth) / targetRatio, canvasHeight)
        )
    }

    func displayLabel(portrait: Bool) -> String {
        guard !isAutomatic else { return cameraUIString("camera.value.automatic") }
        let displayWidth = portrait ? min(width, height) : max(width, height)
        let displayHeight = portrait ? max(width, height) : min(width, height)
        let divisor = Self.greatestCommonDivisor(displayWidth, displayHeight)
        return "\(displayWidth) × \(displayHeight) · \(displayWidth / divisor):\(displayHeight / divisor)"
    }

    static func sortedUnique<S: Sequence>(_ resolutions: S) -> [CaptureVideoResolution]
    where S.Element == CaptureVideoResolution {
        Set(resolutions.filter { !$0.isAutomatic }).sorted {
            if $0.pixelCount != $1.pixelCount { return $0.pixelCount < $1.pixelCount }
            if $0.width != $1.width { return $0.width < $1.width }
            return $0.height < $1.height
        }
    }

    private static func greatestCommonDivisor(_ lhs: Int, _ rhs: Int) -> Int {
        var a = abs(lhs)
        var b = abs(rhs)
        while b != 0 {
            (a, b) = (b, a % b)
        }
        return max(a, 1)
    }
}

enum CaptureCinematicFocusBehavior: String, Codable, CaseIterable, Hashable, Sendable {
    case automatic
    case tracking
    case fixed
}

extension PortraitLightingEffect {
    var title: String {
        switch self {
        case .natural: "Natural"
        case .studio: "Studio"
        case .contour: "Contour"
        case .stage: "Stage"
        case .stageMono: "Stage Mono"
        case .highKeyMono: "High-Key Mono"
        }
    }
}

/// Public AVFoundation cinematic capability/readback. The values are
/// observations of documented format/input properties only.
struct CinematicCapabilityStatus: Codable, Equatable, Sendable {
    var isSupported = false
    var isActive = false
    var minimumAperture: Float = 0
    var maximumAperture: Float = 0
    var defaultAperture: Float = 0
    var requestedAperture: Float = 0
    var appliedAperture: Float = 0
    var minimumFrameRate: Double = 0
    var maximumFrameRate: Double = 0

    static let unavailable = Self()

    var readbackValue: String {
        [
            "supported=\(isSupported)",
            "active=\(isActive)",
            "aperture=\(String(format: "%.2f", appliedAperture))",
            "range=\(String(format: "%.2f", minimumAperture))-\(String(format: "%.2f", maximumAperture))",
            "fps=\(String(format: "%.2f", minimumFrameRate))-\(String(format: "%.2f", maximumFrameRate))"
        ].joined(separator: ";")
    }
}

/// APRALL2801: physical variable-aperture readback for the non-Cinematic modes.
/// Populated only on hardware whose active format reports a real lens-aperture
/// range (iPhone 18 Pro Max class). When `isSupported` is false the aperture
/// control falls back to the software depth-of-field blur. All values are
/// observations of documented iOS 27 `AVCaptureDeviceFormat`/`AVCaptureDevice`
/// properties. Cinematic keeps its separate `CinematicCapabilityStatus`.
struct HardwareApertureCapabilityStatus: Codable, Equatable, Sendable {
    var isSupported = false
    var isActive = false
    var minimumAperture: Float = 0
    var maximumAperture: Float = 0
    var defaultAperture: Float = 0
    var requestedAperture: Float = 0
    var appliedAperture: Float = 0
    /// Sorted recommended f-stops the slider snaps to (empty when unknown).
    var recommendedStops: [Float] = []

    static let unavailable = Self()

    /// APRFIN2801: the aperture is continuous across the full lens range; the
    /// recommended stops are kept for readback only.
    func snapped(_ fNumber: Float) -> Float {
        min(max(fNumber, minimumAperture), maximumAperture)
    }

    /// APRPOR1017B: slider range for a supported lens (never empty).
    var editingRange: ClosedRange<Double> {
        Double(minimumAperture)...Double(max(maximumAperture, minimumAperture + 0.01))
    }

    var readbackValue: String {
        [
            "supported=\(isSupported)",
            "active=\(isActive)",
            "aperture=\(String(format: "%.2f", appliedAperture))",
            "range=\(String(format: "%.2f", minimumAperture))-\(String(format: "%.2f", maximumAperture))",
            "stops=\(recommendedStops.count)"
        ].joined(separator: ";")
    }
}

enum CaptureExposureControlMode: String, Codable, CaseIterable, Hashable, Sendable {
    case automatic
    case manual
}

enum CaptureFocusControlMode: String, Codable, CaseIterable, Hashable, Sendable {
    case automatic
    case manual
}

enum CaptureWhiteBalanceControlMode: String, Codable, CaseIterable, Hashable, Sendable {
    case automatic
    case locked
    case manual
}

enum MultiCamProcessingMode: String, Codable, CaseIterable, Hashable, Sendable {
    case hardwareOnly
    case softwareAndHardware

    var title: String {
        switch self {
        case .hardwareOnly: "HW only"
        case .softwareAndHardware: "SW + HW"
        }
    }

    var accessibilityTitle: String {
        switch self {
        case .hardwareOnly: "Hardware only"
        case .softwareAndHardware: "Software + hardware"
        }
    }
}

struct CinematicSubject: Identifiable, Equatable, Sendable {
    let objectID: Int
    let groupID: Int
    let bounds: CGRect
    let type: String
    let focusMode: String
    let isFixedFocus: Bool

    var id: Int { objectID }
}

@MainActor
final class CinematicSubjectStore: ObservableObject {
    @Published var subjects: [CinematicSubject] = []
}

struct CinematicFocusCommand: Equatable, Sendable {
    let objectID: Int?
    let normalizedPoint: CGPoint
    let behavior: CaptureCinematicFocusBehavior
}

enum CinematicFocusResult: Equatable, Sendable {
    case trackedObject(Int, strong: Bool)
    case trackedPoint(CGPoint, weak: Bool)
    case fixedPoint(CGPoint)
}

struct OverlayGridLibrary: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        let slot: CameraOverlayGridSlot
        let document: OverlayVectorDocument
    }

    static let currentVersion = 1
    static let empty = OverlayGridLibrary()

    private(set) var version: Int
    private(set) var entries: [Entry]

    init(version: Int = currentVersion, entries: [Entry] = []) {
        self.version = max(1, version)
        var documents: [CameraOverlayGridSlot: OverlayVectorDocument] = [:]
        for entry in entries where !entry.document.isEmpty {
            documents[entry.slot] = entry.document
        }
        self.entries = CameraOverlayGridSlot.allCases.compactMap { slot in
            documents[slot].map { Entry(slot: slot, document: $0) }
        }
    }

    var configuredSlots: Set<CameraOverlayGridSlot> {
        Set(entries.map(\.slot))
    }

    func document(for slot: CameraOverlayGridSlot) -> OverlayVectorDocument? {
        entries.first(where: { $0.slot == slot })?.document
    }

    func replacing(
        _ document: OverlayVectorDocument,
        in slot: CameraOverlayGridSlot
    ) throws -> OverlayGridLibrary {
        guard !document.isEmpty else { throw OverlayGridStoreError.emptyDocument }
        var updated = Dictionary(uniqueKeysWithValues: entries.map { ($0.slot, $0.document) })
        updated[slot] = document
        return OverlayGridLibrary(entries: CameraOverlayGridSlot.allCases.compactMap { candidate in
            updated[candidate].map { Entry(slot: candidate, document: $0) }
        })
    }
}

enum OverlayGridStoreError: LocalizedError {
    case emptyDocument
    case unsupportedVersion(Int)

    var errorDescription: String? {
        switch self {
        case .emptyDocument:
            "An empty overlay cannot be saved."
        case .unsupportedVersion(let version):
            "Unsupported overlay storage format (version \(version))."
        }
    }
}

struct OverlayGridStore {
    let fileURL: URL
    private let fileManager: FileManager

    init(fileURL: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        let baseURL = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? fileManager.temporaryDirectory
        self.fileURL = fileURL ?? baseURL
            .appendingPathComponent("ShotGuide", isDirectory: true)
            .appendingPathComponent("CameraOverlays.json", isDirectory: false)
    }

    func load() throws -> OverlayGridLibrary {
        guard fileManager.fileExists(atPath: fileURL.path) else { return .empty }
        let library = try JSONDecoder().decode(
            OverlayGridLibrary.self,
            from: Data(contentsOf: fileURL)
        )
        guard library.version <= OverlayGridLibrary.currentVersion else {
            throw OverlayGridStoreError.unsupportedVersion(library.version)
        }
        return OverlayGridLibrary(version: library.version, entries: library.entries)
    }

    func replace(
        _ document: OverlayVectorDocument,
        in slot: CameraOverlayGridSlot,
        library: OverlayGridLibrary
    ) throws -> OverlayGridLibrary {
        let updated = try library.replacing(document, in: slot)
        try fileManager.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(updated).write(to: fileURL, options: .atomic)
        return updated
    }

    func reset() throws {
        guard fileManager.fileExists(atPath: fileURL.path) else { return }
        try fileManager.removeItem(at: fileURL)
    }
}

struct OverlayGridPhotoLibrary: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        let slot: CameraOverlayGridSlot
        let fileName: String
    }

    static let currentVersion = 1
    static let empty = OverlayGridPhotoLibrary()

    private(set) var version: Int
    private(set) var entries: [Entry]

    init(version: Int = currentVersion, entries: [Entry] = []) {
        self.version = max(1, version)
        var fileNames: [CameraOverlayGridSlot: String] = [:]
        for entry in entries {
            fileNames[entry.slot] = entry.fileName
        }
        self.entries = CameraOverlayGridSlot.allCases.compactMap { slot in
            fileNames[slot].map { Entry(slot: slot, fileName: $0) }
        }
    }

    var configuredSlots: Set<CameraOverlayGridSlot> {
        Set(entries.map(\.slot))
    }

    func fileName(for slot: CameraOverlayGridSlot) -> String? {
        entries.first(where: { $0.slot == slot })?.fileName
    }

    func replacingPhoto(in slot: CameraOverlayGridSlot, fileName: String) -> Self {
        var updated = Dictionary(uniqueKeysWithValues: entries.map { ($0.slot, $0.fileName) })
        updated[slot] = fileName
        return Self(entries: CameraOverlayGridSlot.allCases.compactMap { candidate in
            updated[candidate].map { Entry(slot: candidate, fileName: $0) }
        })
    }

    func removingPhoto(in slot: CameraOverlayGridSlot) -> Self {
        Self(entries: entries.filter { $0.slot != slot })
    }
}

enum OverlayGridPhotoStoreError: LocalizedError {
    case invalidImage
    case unsupportedVersion(Int)

    var errorDescription: String? {
        switch self {
        case .invalidImage:
            "The selected item could not be read as a photo."
        case .unsupportedVersion(let version):
            "Unsupported overlay photo storage format (version \(version))."
        }
    }
}

struct OverlayGridPhotoStore {
    let manifestURL: URL
    private let fileManager: FileManager

    init(manifestURL: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        let baseURL = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? fileManager.temporaryDirectory
        self.manifestURL = manifestURL ?? baseURL
            .appendingPathComponent("ShotGuide", isDirectory: true)
            .appendingPathComponent("CameraOverlayPhotos", isDirectory: true)
            .appendingPathComponent("manifest.json", isDirectory: false)
    }

    func load() throws -> OverlayGridPhotoLibrary {
        guard fileManager.fileExists(atPath: manifestURL.path) else {
            for slot in CameraOverlayGridSlot.allCases {
                try? fileManager.removeItem(at: photoFileURL(for: slot))
            }
            return .empty
        }
        let decoded = try JSONDecoder().decode(
            OverlayGridPhotoLibrary.self,
            from: Data(contentsOf: manifestURL)
        )
        guard decoded.version <= OverlayGridPhotoLibrary.currentVersion else {
            throw OverlayGridPhotoStoreError.unsupportedVersion(decoded.version)
        }

        var validEntries: [OverlayGridPhotoLibrary.Entry] = []
        for slot in CameraOverlayGridSlot.allCases {
            let expectedName = photoFileName(for: slot)
            let url = photoFileURL(for: slot)
            guard decoded.fileName(for: slot) != nil else {
                try? fileManager.removeItem(at: url)
                continue
            }
            guard decoded.fileName(for: slot) == expectedName else {
                try? fileManager.removeItem(at: url)
                continue
            }
            if !isDecodableImage(at: url) {
                // PHOTOJOB1019: an existing file whose bytes cannot be read right now (for
                // example data protection while the device is locked) is not corrupt. Keep
                // the file and its manifest entry; only unreadable-as-image content is removed.
                if fileManager.fileExists(atPath: url.path),
                   (try? Data(contentsOf: url, options: .mappedIfSafe)) == nil {
                    validEntries.append(.init(slot: slot, fileName: expectedName))
                    continue
                }
                try? fileManager.removeItem(at: url)
                continue
            }
            validEntries.append(.init(slot: slot, fileName: expectedName))
        }
        let recovered = OverlayGridPhotoLibrary(version: decoded.version, entries: validEntries)
        if recovered != decoded {
            try? persist(recovered)
        }
        return recovered
    }

    func replace(
        _ data: Data,
        in slot: CameraOverlayGridSlot,
        library: OverlayGridPhotoLibrary
    ) throws -> OverlayGridPhotoLibrary {
        guard isDecodableImage(data) else { throw OverlayGridPhotoStoreError.invalidImage }
        try fileManager.createDirectory(
            at: manifestURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let fileName = photoFileName(for: slot)
        try data.write(to: photoFileURL(for: slot), options: .atomic)
        let updated = library.replacingPhoto(in: slot, fileName: fileName)
        try persist(updated)
        return updated
    }

    func remove(
        from slot: CameraOverlayGridSlot,
        library: OverlayGridPhotoLibrary
    ) throws -> OverlayGridPhotoLibrary {
        let updated = library.removingPhoto(in: slot)
        try persist(updated)
        let url = photoFileURL(for: slot)
        if fileManager.fileExists(atPath: url.path) {
            try? fileManager.removeItem(at: url)
        }
        return updated
    }

    func data(
        for slot: CameraOverlayGridSlot,
        library: OverlayGridPhotoLibrary
    ) throws -> Data? {
        guard library.fileName(for: slot) == photoFileName(for: slot) else { return nil }
        return try Data(contentsOf: photoFileURL(for: slot))
    }

    func previewImage(
        for slot: CameraOverlayGridSlot,
        library: OverlayGridPhotoLibrary,
        maximumPixelSize: Int = 2_048
    ) -> CGImage? {
        guard library.fileName(for: slot) == photoFileName(for: slot),
              let source = CGImageSourceCreateWithURL(photoFileURL(for: slot) as CFURL, nil) else {
            return nil
        }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maximumPixelSize),
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }

    func photoFileURL(for slot: CameraOverlayGridSlot) -> URL {
        manifestURL.deletingLastPathComponent()
            .appendingPathComponent(photoFileName(for: slot), isDirectory: false)
    }

    func reset() throws {
        for slot in CameraOverlayGridSlot.allCases {
            let url = photoFileURL(for: slot)
            if fileManager.fileExists(atPath: url.path) {
                try fileManager.removeItem(at: url)
            }
        }
        if fileManager.fileExists(atPath: manifestURL.path) {
            try fileManager.removeItem(at: manifestURL)
        }
    }

    private func photoFileName(for slot: CameraOverlayGridSlot) -> String {
        "slot-\(slot.rawValue).image"
    }

    private func persist(_ library: OverlayGridPhotoLibrary) throws {
        try fileManager.createDirectory(
            at: manifestURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(library).write(to: manifestURL, options: .atomic)
    }

    private func isDecodableImage(at url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 16
        ] as CFDictionary) != nil
    }

    private func isDecodableImage(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 16
        ] as CFDictionary) != nil
    }
}

enum RideHUDStyle: String, CaseIterable, Codable, Equatable, Sendable {
    case speedometer
    case dashboard

    var title: String {
        switch self {
        case .speedometer: "Speedometer"
        case .dashboard: "Dashboard"
        }
    }
}

// HUDSAV1005: share the legacy saved-output contract and activation policy.
typealias RideHUDDerivedOutputPolicy = RideHUDRecordingOutputPolicy

enum RideMeasurementSystem: String, Codable, Equatable, Sendable {
    case metric
    case imperial

    static func resolved(locale: Locale = .current) -> RideMeasurementSystem {
        switch locale.measurementSystem {
        case .metric:
            .metric
        case .uk, .us:
            .imperial
        default:
            .metric
        }
    }

    var speedUnit: String { self == .metric ? "km/h" : "mph" }
    var altitudeUnit: String { self == .metric ? "m" : "ft" }
    var distanceUnit: String { self == .metric ? "km" : "mi" }

    func speed(fromMetersPerSecond value: Double) -> Double {
        value * (self == .metric ? 3.6 : 2.236_936_292_1)
    }

    func altitude(fromMeters value: Double) -> Double {
        value * (self == .metric ? 1 : 3.280_839_895)
    }

    func distance(fromMeters value: Double) -> Double {
        value / (self == .metric ? 1_000 : 1_609.344)
    }

    func paceSecondsPerUnit(fromMetersPerSecond value: Double) -> Double? {
        guard value >= 0.5 else { return nil }
        return (self == .metric ? 1_000 : 1_609.344) / value
    }

    func paceSecondsPerUnit(for state: RideTelemetryState) -> Double? {
        state.paceSecondsPerKilometer.map { $0 * (self == .metric ? 1 : 1.609344) }
    }
}

struct RideTelemetryInput: Equatable, Sendable {
    let timestamp: Date
    let latitude: Double
    let longitude: Double
    let speedMetersPerSecond: Double?
    let altitudeMeters: Double?
    let horizontalAccuracy: Double
    let verticalAccuracy: Double?
    let courseDegrees: Double?
    let isFullAccuracy: Bool
}

struct RideTelemetryState: Codable, Equatable, Sendable {
    let timestamp: Date
    let latitude: Double
    let longitude: Double
    let speedMetersPerSecond: Double?
    let altitudeMeters: Double?
    let horizontalAccuracy: Double
    let courseDegrees: Double?
    var distanceMeters: Double
    let gradePercent: Double?
    var elapsedSeconds: Double
    var accelerationG: Double? = nil
    // MAPDIR1005: optional fields keep existing capture journals readable.
    var headingDegrees: Double? = nil
    var mapOrientation: RideHUDMapOrientation? = nil
    // HUDREC1009: absent in old journals, which retain their instantaneous pace.
    var recordingMetrics: RideRecordingMetrics.Measurement? = nil

    var paceSecondsPerKilometer: Double? {
        if let recordingMetrics { return recordingMetrics.paceSecondsPerKilometer }
        guard let speedMetersPerSecond, speedMetersPerSecond >= 0.5 else { return nil }
        return 1_000 / speedMetersPerSecond
    }

    func applyingRecordingMetrics(_ metrics: RideRecordingMetrics.Measurement) -> Self {
        var updated = self
        updated.distanceMeters = metrics.distanceMeters
        updated.elapsedSeconds = metrics.elapsedSeconds
        updated.recordingMetrics = metrics
        return updated
    }
}

struct RideTelemetryTimelineSample: Codable, Equatable, Sendable {
    let hostTimeSeconds: Double
    let state: RideTelemetryState
}

struct RideTelemetryTimeline: Codable, Equatable, Sendable {
    private(set) var samples: [RideTelemetryTimelineSample] = []
    // GPSHUD1004: optional for older journals; no synthetic GPS sample is added.
    private(set) var presentationClock: MediaWallClock?
    // HUDSPD1003: optional for compatibility with existing capture journals.
    private var locationAvailability: RideHUDMapCameraPolicy.LocationAvailability?
    // MAPDIR1005: heading/mode updates must not refresh the GPS presence clock.
    private var mapDirections: RideHUDMapDirectionTimeline?
    static let maximumSampleCount = 21_600

    init() {}

    mutating func beginPresentation(atHostSeconds seconds: Double, timestamp: Date) {
        presentationClock = MediaWallClock(hostTimeSeconds: seconds, timestamp: timestamp)
    }

    var hasPresentation: Bool { presentationClock != nil || !samples.isEmpty }

    func presentationTimestamp(atMediaSeconds seconds: Double, commonStartSeconds: Double) -> Date? {
        guard seconds.isFinite, commonStartSeconds.isFinite else { return nil }
        let anchor = presentationClock ?? samples.first.flatMap {
            MediaWallClock(hostTimeSeconds: $0.hostTimeSeconds, timestamp: $0.state.timestamp)
        }
        return anchor?.timestamp(atHostSeconds: commonStartSeconds + max(0, seconds))
    }

    mutating func markLocationUnavailable(atHostSeconds seconds: Double) {
        var availability = locationAvailability ?? .init()
        availability.markUnavailable(at: seconds, latestFixHostTime: samples.last?.hostTimeSeconds)
        locationAvailability = availability
    }

    mutating func append(_ sample: RideTelemetryTimelineSample) {
        guard sample.hostTimeSeconds.isFinite else { return }
        if let last = samples.last, sample.hostTimeSeconds < last.hostTimeSeconds { return }
        if samples.last?.hostTimeSeconds == sample.hostTimeSeconds {
            samples[samples.count - 1] = sample
        } else {
            samples.append(sample)
        }
        if samples.count > Self.maximumSampleCount {
            samples.removeFirst(samples.count - Self.maximumSampleCount)
        }
    }

    mutating func appendMapDirection(atHostSeconds seconds: Double, headingDegrees: Double?,
                                    orientation: RideHUDMapOrientation) {
        var directions = mapDirections ?? .init()
        directions.append(atHostSeconds: seconds, headingDegrees: headingDegrees, orientation: orientation)
        mapDirections = directions
    }

    var mapDirectionSampleCount: Int { mapDirections?.samples.count ?? 0 }

    func mapOrientationChangeHostTimes(fallback: RideHUDMapOrientation) -> [Double] {
        mapDirections?.orientationChangeHostTimes(fallback: fallback) ?? []
    }

    func state(atMediaSeconds mediaSeconds: Double, commonStartSeconds: Double) -> RideTelemetryState? {
        guard var state = locationState(atMediaSeconds: mediaSeconds, commonStartSeconds: commonStartSeconds) else { return nil }
        if let direction = mapDirections?.latest(atHostSeconds: commonStartSeconds + max(0, mediaSeconds)) {
            state.headingDegrees = direction.headingDegrees
            state.mapOrientation = direction.orientation
        }
        return state
    }

    private func locationState(atMediaSeconds mediaSeconds: Double, commonStartSeconds: Double) -> RideTelemetryState? {
        guard mediaSeconds.isFinite, commonStartSeconds.isFinite, !samples.isEmpty else { return nil }
        let target = commonStartSeconds + max(0, mediaSeconds)
        guard target >= samples[0].hostTimeSeconds - 2 else { return nil }
        if let availability = locationAvailability {
            let fixIndex = MediaTimelineSelection.latestIndex(sampleCount: samples.count, at: target,
                timestamp: { samples[$0].hostTimeSeconds })
            guard !availability.isUnavailable(at: target,
                latestFixHostTime: fixIndex.map { samples[$0].hostTimeSeconds }) else { return nil }
        }
        if target >= samples[samples.count - 1].hostTimeSeconds {
            let last = samples[samples.count - 1]
            return target - last.hostTimeSeconds <= 10 ? last.state : nil
        }

        var lower = 0
        var upper = samples.count - 1
        while lower + 1 < upper {
            let middle = (lower + upper) / 2
            if samples[middle].hostTimeSeconds <= target {
                lower = middle
            } else {
                upper = middle
            }
        }
        let lhs = samples[lower]
        let rhs = samples[upper]
        if locationAvailability?.interruptsSegment(from: lhs.hostTimeSeconds, to: rhs.hostTimeSeconds) == true {
            return lhs.state // Never interpolate future movement backwards across a GPS outage.
        }
        let duration = rhs.hostTimeSeconds - lhs.hostTimeSeconds
        guard duration > 0 else { return lhs.state }
        if duration > 10 {
            return target - lhs.hostTimeSeconds <= 10 ? lhs.state : nil
        }
        let progress = min(max((target - lhs.hostTimeSeconds) / duration, 0), 1)
        return Self.interpolate(lhs.state, rhs.state, progress: progress)
    }

    private static func interpolate(
        _ lhs: RideTelemetryState,
        _ rhs: RideTelemetryState,
        progress: Double
    ) -> RideTelemetryState {
        func scalar(_ a: Double, _ b: Double) -> Double { a + (b - a) * progress }
        func optional(_ a: Double?, _ b: Double?) -> Double? {
            switch (a, b) {
            case let (.some(a), .some(b)): scalar(a, b)
            case let (.some(a), .none): a
            case let (.none, .some(b)): b
            case (.none, .none): nil
            }
        }
        return RideTelemetryState(
            timestamp: progress < 0.5 ? lhs.timestamp : rhs.timestamp,
            latitude: scalar(lhs.latitude, rhs.latitude),
            longitude: scalar(lhs.longitude, rhs.longitude),
            speedMetersPerSecond: optional(lhs.speedMetersPerSecond, rhs.speedMetersPerSecond),
            altitudeMeters: optional(lhs.altitudeMeters, rhs.altitudeMeters),
            horizontalAccuracy: scalar(lhs.horizontalAccuracy, rhs.horizontalAccuracy),
            courseDegrees: progress < 0.5 ? lhs.courseDegrees : rhs.courseDegrees,
            distanceMeters: scalar(lhs.distanceMeters, rhs.distanceMeters),
            gradePercent: optional(lhs.gradePercent, rhs.gradePercent),
            elapsedSeconds: scalar(lhs.elapsedSeconds, rhs.elapsedSeconds),
            accelerationG: optional(lhs.accelerationG, rhs.accelerationG),
            headingDegrees: progress < 1 ? lhs.headingDegrees : rhs.headingDegrees,
            // A button tap changes mode at its timestamp, never halfway before it.
            mapOrientation: progress < 1 ? lhs.mapOrientation : rhs.mapOrientation,
            recordingMetrics: lhs.recordingMetrics != nil && rhs.recordingMetrics != nil
                ? .init(distanceMeters: scalar(lhs.distanceMeters, rhs.distanceMeters),
                        elapsedSeconds: scalar(lhs.elapsedSeconds, rhs.elapsedSeconds)) : nil
        )
    }
}

struct RideTelemetryReducer: Sendable {
    private(set) var state: RideTelemetryState?
    private var previousInput: RideTelemetryInput?
    private var recordingMetrics = RideRecordingMetrics()

    mutating func beginRecording(at timestamp: Date) -> RideRecordingMetrics.Measurement {
        recordingMetrics.begin(atSeconds: timestamp.timeIntervalSince1970)
        state = state?.applyingRecordingMetrics(recordingMetrics.measurement)
        return recordingMetrics.measurement
    }

    mutating func finishRecording(at timestamp: Date) -> RideRecordingMetrics.Measurement {
        recordingMetrics.finish(atSeconds: timestamp.timeIntervalSince1970)
        state = state?.applyingRecordingMetrics(recordingMetrics.measurement)
        return recordingMetrics.measurement
    }

    mutating func cancelRecording() -> RideRecordingMetrics.Measurement {
        recordingMetrics.reset()
        state = state?.applyingRecordingMetrics(recordingMetrics.measurement)
        return recordingMetrics.measurement
    }

    mutating func markLocationUnavailable() {
        previousInput = nil
    }

    mutating func clearLocation() {
        previousInput = nil
        state = nil
    }

    mutating func reset() {
        state = nil
        recordingMetrics.reset()
        previousInput = nil
    }

    @discardableResult
    mutating func consume(
        _ input: RideTelemetryInput,
        now: Date? = nil
    ) -> RideTelemetryState? {
        guard input.latitude.isFinite,
              input.longitude.isFinite,
              (-90...90).contains(input.latitude),
              (-180...180).contains(input.longitude),
              input.horizontalAccuracy.isFinite,
              input.horizontalAccuracy >= 0,
              input.horizontalAccuracy <= 65 else { return state }
        if let now, abs(now.timeIntervalSince(input.timestamp)) > 5 { return state }

        if let previousInput, input.timestamp <= previousInput.timestamp { return state }
        let rawSpeed = input.speedMetersPerSecond.flatMap {
            $0.isFinite && $0 >= 0 ? ($0 < 0.35 ? 0 : $0) : nil
        }
        let speed: Double? = if let rawSpeed,
                                let previous = state?.speedMetersPerSecond {
            previous + (rawSpeed - previous) * 0.35
        } else {
            rawSpeed
        }

        var grade = state?.gradePercent
        if let previousInput {
            let elapsed = input.timestamp.timeIntervalSince(previousInput.timestamp)
            let segment = Self.distanceMeters(from: previousInput, to: input)
            let maximumPlausible = max(80, elapsed * 70)
            if elapsed > 0, elapsed <= 30, segment >= 1, segment <= maximumPlausible {
                recordingMetrics.consume(segmentDistanceMeters: segment,
                    fromSeconds: previousInput.timestamp.timeIntervalSince1970,
                    toSeconds: input.timestamp.timeIntervalSince1970)
                if segment >= 5,
                   let previousAltitude = previousInput.altitudeMeters,
                   let altitude = input.altitudeMeters,
                   previousInput.verticalAccuracy.map({ $0 <= 50 }) ?? false,
                   input.verticalAccuracy.map({ $0 <= 50 }) ?? false {
                    let rawGrade = min(max((altitude - previousAltitude) / segment * 100, -30), 30)
                    grade = grade.map { $0 + (rawGrade - $0) * 0.25 } ?? rawGrade
                }
            }
        }

        let validCourse = input.courseDegrees.flatMap {
            $0.isFinite && $0 >= 0 ? $0.truncatingRemainder(dividingBy: 360) : nil
        }
        let validAltitude: Double? = input.altitudeMeters.flatMap { altitude -> Double? in
            guard altitude.isFinite,
                  input.verticalAccuracy.map({ $0 >= 0 && $0 <= 50 }) ?? false else { return nil }
            return altitude
        }
        recordingMetrics.observe(atSeconds: input.timestamp.timeIntervalSince1970)
        let metrics = recordingMetrics.measurement
        let next = RideTelemetryState(
            timestamp: input.timestamp,
            latitude: input.latitude,
            longitude: input.longitude,
            speedMetersPerSecond: speed,
            altitudeMeters: validAltitude,
            horizontalAccuracy: input.horizontalAccuracy,
            courseDegrees: validCourse,
            distanceMeters: metrics.distanceMeters,
            gradePercent: grade,
            elapsedSeconds: metrics.elapsedSeconds,
            recordingMetrics: metrics
        )
        previousInput = input
        state = next
        return next
    }

    private static func distanceMeters(
        from lhs: RideTelemetryInput,
        to rhs: RideTelemetryInput
    ) -> Double {
        let radius = 6_371_000.0
        let latitude1 = lhs.latitude * .pi / 180
        let latitude2 = rhs.latitude * .pi / 180
        let deltaLatitude = (rhs.latitude - lhs.latitude) * .pi / 180
        let deltaLongitude = (rhs.longitude - lhs.longitude) * .pi / 180
        let a = sin(deltaLatitude / 2) * sin(deltaLatitude / 2)
            + cos(latitude1) * cos(latitude2)
            * sin(deltaLongitude / 2) * sin(deltaLongitude / 2)
        return radius * 2 * atan2(sqrt(a), sqrt(max(0, 1 - a)))
    }
}

/// MICAUTO1019: `.auto` uses the built-in microphone on the side the active camera faces
/// (back camera -> back mic, front camera -> front mic). `.all` combines the built-in
/// microphones (stereo where supported) with wind noise removal and audio zoom when the
/// device supports them. Both keep the normal single-camera session, so resolution is unchanged.
enum CaptureMicrophoneMode: String, Codable, CaseIterable, Sendable {
    case auto
    case all

    var title: String { self == .auto ? "Auto" : "All" }
}

struct ShotGuideCaptureSettings: Codable, Equatable, Sendable {
    // Optional for compatibility with previously saved settings documents.
    var creatorSingleSensor: Bool? = nil
    var isSingleSensorCreator: Bool { mode == .creator && creatorSingleSensor == true }
    var singleCameraMode: CameraMode { isSingleSensorCreator ? .video : mode }
    var usesMultiCamSession: Bool { mode.usesMultiCamSession && !isSingleSensorCreator }

    var stabilizedSingleCameraPreviewEnabled: Bool {
        !usesMultiCamSession && VideoModeStabilizationPolicy.requiresStabilizedSingleCameraPreview(
            for: singleCameraMode, horizonLockEnabled: horizonLockMode.isEnabled,
            shakeStrength: shakeStabilizationStrength, fallback: stabilization,
            choice: effectiveVideoStabilizationChoice
        )
    }

    var multiCameraStabilizationPreference: VideoConnectionStabilizationPreference {
        VideoModeStabilizationPolicy.videoDataOutputPreference(
            for: mode, horizonLockEnabled: horizonLockMode.isEnabled,
            shakeStrength: shakeStabilizationStrength, configured: stabilization,
            choice: effectiveVideoStabilizationChoice
        ) ?? .off
    }

    var mode: CameraMode
    var position: CameraLensPosition
    var lensID: String?
    var zoomFactor: Double
    var focusPoint: CGPoint?
    var exposurePoint: CGPoint?
    var exposureBias: Float
    var flashMode: CaptureFlashMode
    var torchLevel: Float
    var timerDuration: TimeInterval
    var photoCodec: CapturePhotoCodec
    var photoResolution: CapturePhotoResolution
    var livePhotoEnabled: Bool
    var aspectRatio: CameraAspectRatio
    var gridPreset: CameraGridPreset
    var overlayGridSlot: CameraOverlayGridSlot?
    var nByNGridDimension: Int?
    var gridEnabled: Bool {
        get { gridPreset.isVisible || overlayGridSlot != nil || nByNGridDimension != nil }
        set {
            if newValue {
                if gridPreset == .off, overlayGridSlot == nil, nByNGridDimension == nil {
                    gridPreset = .thirds
                }
            } else {
                gridPreset = .off
                overlayGridSlot = nil
                nByNGridDimension = nil
            }
        }
    }
    var levelEnabled: Bool
    var videoResolution: CaptureVideoResolution
    var frameRate: Double
    var timeLapseIntervalSeconds: Double
    var videoCaptureFraming: VideoCaptureFraming = .automatic
    var horizonLockCaptureOrientation: CameraInterfaceOrientation? = nil

    // The leveling processor delivers an upright portrait-canvas raster.
    // A landscape lock selects a crop shape, not a second pixel rotation.
    var usesUprightHorizonVideoRaster: Bool {
        (singleCameraMode == .video || mode == .cinematic) && horizonLockMode.isEnabled
    }
    var uprightHorizonVideoRotationDegrees: Double? { usesUprightHorizonVideoRaster ? 90 : nil }
    var forcesLandscapeVideoOutput: Bool {
        (singleCameraMode == .video && videoCaptureFraming == .landscape)
            || (usesUprightHorizonVideoRaster && horizonLockCaptureOrientation?.isLandscape == true)
    }
    var dualFrontVideoResolution: CaptureVideoResolution
    var dualFrontFrameRate: Double
    var dualBackVideoResolution: CaptureVideoResolution
    var dualBackFrameRate: Double
    var dualFrontLensID: String? = nil
    var dualBackLensID: String?
    var videoCodec: CaptureVideoCodec
    var hdrEnabled: Bool
    var videoPerformancePolicy: VideoPerformancePolicy
    var videoEncodingQuality: VideoEncodingQualityFloor
    var dualEncoderTopology: DualEncoderTopology
    var multiCamProcessingMode: MultiCamProcessingMode
    /// The user's pre-Horizon processing choice when Horizon temporarily forces SW + HW.
    var multiCamProcessingModeBeforeHorizon: MultiCamProcessingMode? = nil
    var stabilization: CaptureStabilization
    var simulatedAperture: Float
    /// APRALL2801: outside Cinematic the lens aperture is fixed, so the aperture
    /// control drives a software depth-of-field (background blur) effect that is
    /// OFF until the user moves the slider. `simulatedAperture` keeps its meaning
    /// (Cinematic hardware simulated aperture); this per-mode flag gates whether
    /// the software blur is applied in non-Cinematic modes. Cinematic ignores it.
    var softwareApertureEnabled: Bool = false
    /// DPTMON1018A: show the live depth-sensor monitor (LiDAR / TrueDepth) in supported modes.
    var depthMonitorEnabled: Bool = false
    var portraitLightingEffect: PortraitLightingEffect = .natural
    var portraitEffects: PortraitEffectsConfiguration = .init()
    var portraitLightingIntensity: Float = 1
    var cinematicFocusBehavior: CaptureCinematicFocusBehavior
    var exposureControlMode: CaptureExposureControlMode
    var manualISO: Float
    var manualExposureDurationSeconds: Double
    var focusControlMode: CaptureFocusControlMode
    var manualFocusPosition: Float
    var whiteBalanceControlMode: CaptureWhiteBalanceControlMode
    var whiteBalanceTemperature: Float
    var whiteBalanceTint: Float
    var histogramEnabled: Bool
    var zebraEnabled: Bool
    var focusPeakingEnabled: Bool
    var waveformEnabled: Bool
    var rgbParadeEnabled: Bool
    var vectorscopeEnabled: Bool
    var frontScreenLightEnabled: Bool
    var includeAudio: Bool
    var enhancedMicrophoneEnabled: Bool
    /// MICAUTO1019: built-in microphone selection for the movie's own audio track.
    /// `nil` (older saved settings) means `.auto`.
    var microphoneMode: CaptureMicrophoneMode? = nil
    var effectiveMicrophoneMode: CaptureMicrophoneMode { microphoneMode ?? .auto }
    var horizonLockMode: HorizonLockMode = .off
    /// Independent from `horizonLockMode` (roll levelling). Selects the
    /// AVFoundation hardware-stabilization mode; Horizon Lock takes precedence
    /// and disables connection stabilization while the roll renderer runs.
    var shakeStabilizationStrength: ShakeStabilizationStrength = .off
    /// Canonical user choice. `nil` means decode the pre-choice settings below.
    var videoStabilizationChoice: VideoStabilizationChoice? = nil
    var effectiveVideoStabilizationChoice: VideoStabilizationChoice {
        // EISON1015A: always request low-latency hardware EIS. Preserve stored
        // preferences for compatibility; no settings rewrite or gyro activation.
        .auto
    }
    /// Compatibility accessor for persisted settings and existing controls.
    var shakeStabilizationEnabled: Bool {
        get { shakeStabilizationStrength != .off }
        set { shakeStabilizationStrength = newValue ? .medium : .off }
    }
    /// Horizon-lock correction responsiveness (fast ~ slow). Drives the
    /// stabilizer's output smoothing and slew limit.
    var horizonLockResponsiveness: HorizonLockResponsiveness = .medium
    var mirrorFrontCamera: Bool
    var focusExposureLocked: Bool
    // MACAUT1008: legacy Codable field retained for existing settings/queued jobs; live capture ignores it.
    var autoMacroEnabled: Bool
    var locationTaggingEnabled: Bool
    var rideHUDEnabled: Bool
    var rideHUDStyle: RideHUDStyle
    var rideHUDDerivedOutput: RideHUDDerivedOutputPolicy
    var backgroundCompositionEnabled: Bool = true
    var saveToPhotos: Bool
    var outputStoragePolicy: CaptureOutputStoragePolicy
    var savePerRouteWAV: Bool

    /// Launch defaults for the shipping app.
    ///
    /// Every launch starts at the best quality the device can actually deliver,
    /// the Apple default look, and multi-camera video. Persisted preferences
    /// for those three are deliberately ignored.
    ///
    /// `videoResolution` stays `.automatic` and `frameRate` stays `0` on
    /// purpose: those are the sentinels `CameraCaptureService` expands to the
    /// highest pixel-count format and the highest rate that format exposes,
    /// which is the device maximum. `loadSettings` collapses `.automatic` to
    /// 1080p, so the sentinels have to be re-applied after it has run.
    mutating func applyLaunchDefaults(
        preferredMode: CameraMode = .dualCapture,
        isModeSupported: (CameraMode) -> Bool = { _ in true }
    ) {
        if isModeSupported(preferredMode) {
            mode = preferredMode
        }
        videoResolution = .automatic
        frameRate = 0
        dualFrontVideoResolution = .automatic
        dualFrontFrameRate = 0
        dualBackVideoResolution = .automatic
        dualBackFrameRate = 0
        videoPerformancePolicy = .resolutionAndFrameRatePriority
        videoEncodingQuality = .high
        enforceAudioPolicy()
    }

    static let `default` = ShotGuideCaptureSettings(
        mode: .photo,
        position: .back,
        lensID: nil,
        zoomFactor: 1,
        focusPoint: nil,
        exposurePoint: nil,
        exposureBias: 0,
        flashMode: .off,
        torchLevel: 0,
        timerDuration: 0,
        photoCodec: .heif,
        photoResolution: .megapixels48,
        livePhotoEnabled: true,
        aspectRatio: .fourByThree,
        gridPreset: .off,
        overlayGridSlot: nil,
        nByNGridDimension: nil,
        levelEnabled: true,
        videoResolution: .hd1080,
        frameRate: 30,
        timeLapseIntervalSeconds: 0,
        dualFrontVideoResolution: .automatic,
        dualFrontFrameRate: 0,
        dualBackVideoResolution: .automatic,
        dualBackFrameRate: 0,
        dualBackLensID: nil,
        videoCodec: .hevc,
        hdrEnabled: true,
        videoPerformancePolicy: .automatic,
        videoEncodingQuality: .high,
        dualEncoderTopology: .automatic,
        multiCamProcessingMode: .hardwareOnly,
        stabilization: .auto,
        simulatedAperture: 4.5,
        cinematicFocusBehavior: .automatic,
        exposureControlMode: .automatic,
        manualISO: 100,
        manualExposureDurationSeconds: 1.0 / 60.0,
        focusControlMode: .automatic,
        manualFocusPosition: 0.5,
        whiteBalanceControlMode: .automatic,
        whiteBalanceTemperature: 5_000,
        whiteBalanceTint: 0,
        histogramEnabled: false,
        zebraEnabled: false,
        focusPeakingEnabled: false,
        waveformEnabled: false,
        rgbParadeEnabled: false,
        vectorscopeEnabled: false,
        frontScreenLightEnabled: false,
        includeAudio: true,
        enhancedMicrophoneEnabled: false,
        mirrorFrontCamera: true,
        focusExposureLocked: false,
        autoMacroEnabled: true,
        locationTaggingEnabled: true,
        rideHUDEnabled: false,
        rideHUDStyle: .dashboard,
        rideHUDDerivedOutput: .synchronizedHUD,
        backgroundCompositionEnabled: true,
        saveToPhotos: true,
        outputStoragePolicy: .processedOnly,
        savePerRouteWAV: false
    )
}

extension ShotGuideCaptureSettings {
    mutating func resetHorizonForLaunch() {
        if horizonLockMode.isEnabled,
           mode.usesMultiCamSession,
           multiCamProcessingMode == .softwareAndHardware,
           let previous = multiCamProcessingModeBeforeHorizon {
            multiCamProcessingMode = previous
        }
        multiCamProcessingModeBeforeHorizon = nil
        horizonLockMode = .off
        horizonLockCaptureOrientation = nil
    }

    mutating func enforcePortraitColorAdaptation() {
        guard mode == .portrait else { return }
        exposureControlMode = .automatic
        whiteBalanceControlMode = .automatic
        focusExposureLocked = false
    }

    mutating func enforceAudioPolicy() {
        includeAudio = mode.resolvedAudioInclusion(requested: includeAudio)
        // MICAUTO1019: Enhanced Microphone is removed. It forced a multi-camera session
        // (and multi-cam-only formats, lowering resolution) just to get per-mic routes.
        enhancedMicrophoneEnabled = false
    }

    func enforcingAudioPolicy() -> ShotGuideCaptureSettings {
        var result = self
        result.enforceAudioPolicy()
        return result
    }

    var resolvedNByNGridDimension: Int? {
        guard let nByNGridDimension,
              nByNGridDimension >= CameraGridLayerKind.minimumDimension else { return nil }
        return min(nByNGridDimension, CameraGridLayerKind.maximumDimension)
    }


    /// Whether video stabilization is selected. Roll uses the per-frame
    /// renderer; shake uses AVFoundation connection stabilization. The flag
    /// also controls video capture cadence and the responsiveness setting menu.
    var horizonPipelineEnabled: Bool {
        horizonLockMode.isEnabled || shakeStabilizationEnabled
    }
    var previewGridLayers: [CameraGridLayer] {
        if let dimension = resolvedNByNGridDimension {
            return [CameraGridLayer.nByN(dimension, id: "camera-n-by-n-grid")]
        }
        guard gridPreset.isVisible else { return [] }
        return [CameraGridLayer(id: "camera-preset-grid", preset: gridPreset)]
    }

    var contractSettings: CaptureSettings {
        let dimensions = mode.isPhotoMode
            ? (photoResolution.width, photoResolution.height)
            : (videoResolution.width, videoResolution.height)
        let contractVideoCodec: VideoCodec
        switch videoCodec {
        case .h264: contractVideoCodec = .h264
        case .hevc, .av1Experimental: contractVideoCodec = .hevc
        case .proRes422: contractVideoCodec = .proRes422
        }
        return CaptureSettings(
            mode: mode,
            position: position.contractPosition,
            lensID: usesMultiCamSession ? dualFrontLensID : lensID,
            zoomFactor: zoomFactor,
            exposureEV: Double(exposureBias),
            focusPosition: focusControlMode == .manual ? Double(manualFocusPosition) : nil,
            frameRate: frameRate,
            width: dimensions.0,
            height: dimensions.1,
            photoCodec: PhotoCodec(rawValue: photoCodec.rawValue) ?? .heif,
            videoCodec: contractVideoCodec,
            aspectRatio: AspectRatio(rawValue: aspectRatio.rawValue) ?? .fourByThree,
            hdrEnabled: hdrEnabled,
            stabilizationEnabled: stabilization != .off,
            includeAudio: includeAudio,
            saveToPhotos: saveToPhotos,
            backgroundCompositionEnabled: backgroundCompositionEnabled
        )
    }

    mutating func applyModeSelection(_ selection: CaptureSettings) {
        mode = selection.mode
        position = switch selection.position {
        case .front: .front
        case .back: .back
        }
        frameRate = selection.frameRate
        if selection.mode.requiresVideoRecording {
            videoResolution = CaptureVideoResolution(
                width: selection.width,
                height: selection.height
            )
        }
        videoCodec = switch selection.videoCodec {
        case .h264: .h264
        case .hevc: .hevc
        case .proRes422: .proRes422
        }
        aspectRatio = CameraAspectRatio(rawValue: selection.aspectRatio.rawValue) ?? .fourByThree
        hdrEnabled = selection.hdrEnabled
        includeAudio = selection.includeAudio
        backgroundCompositionEnabled = selection.backgroundCompositionEnabled
        enforcePortraitColorAdaptation()
        if selection.mode == .cinematic || selection.mode == .spatialVideo {
            stabilization = .cinematic
        } else if !selection.stabilizationEnabled {
            stabilization = .off
        }
    }
}

struct CameraModeVideoFormatMemory: Codable, Equatable, Sendable {
    let resolution: CaptureVideoResolution
    let frameRate: Double
    let dualFrontResolution: CaptureVideoResolution
    let dualFrontFrameRate: Double
    let dualBackResolution: CaptureVideoResolution
    let dualBackFrameRate: Double
    // Extended per-(mode,camera) settings. Optional so blobs saved before this
    // field set decode without loss (nil = leave the incoming value untouched).
    var photoResolution: CapturePhotoResolution?
    var photoCodec: String?
    var videoCodec: CaptureVideoCodec?
    var whiteBalanceControlMode: String?
    var whiteBalanceTemperature: Float?
    var whiteBalanceTint: Float?
    var focusControlMode: String?
    var manualFocusPosition: Float?

    init(settings: ShotGuideCaptureSettings) {
        resolution = settings.videoResolution
        frameRate = settings.frameRate
        dualFrontResolution = settings.dualFrontVideoResolution
        dualFrontFrameRate = settings.dualFrontFrameRate
        dualBackResolution = settings.dualBackVideoResolution
        dualBackFrameRate = settings.dualBackFrameRate
        photoResolution = settings.photoResolution
        photoCodec = settings.photoCodec.rawValue
        videoCodec = settings.videoCodec
        whiteBalanceControlMode = settings.whiteBalanceControlMode.rawValue
        whiteBalanceTemperature = settings.whiteBalanceTemperature
        whiteBalanceTint = settings.whiteBalanceTint
        focusControlMode = settings.focusControlMode.rawValue
        manualFocusPosition = settings.manualFocusPosition
    }

    func applying(to settings: ShotGuideCaptureSettings) -> ShotGuideCaptureSettings {
        var updated = settings
        // Photo / codec / WB / focus apply in ALL modes.
        if let photoResolution { updated.photoResolution = photoResolution }
        if let photoCodec, let codec = CapturePhotoCodec(rawValue: photoCodec) { updated.photoCodec = codec }
        if let videoCodec { updated.videoCodec = videoCodec }
        if let whiteBalanceControlMode, let wb = CaptureWhiteBalanceControlMode(rawValue: whiteBalanceControlMode) {
            updated.whiteBalanceControlMode = wb
        }
        if let whiteBalanceTemperature { updated.whiteBalanceTemperature = whiteBalanceTemperature }
        if let whiteBalanceTint { updated.whiteBalanceTint = whiteBalanceTint }
        if let focusControlMode, let focus = CaptureFocusControlMode(rawValue: focusControlMode) {
            updated.focusControlMode = focus
        }
        if let manualFocusPosition { updated.manualFocusPosition = manualFocusPosition }
        // Video-format fields only apply to video-recording modes.
        guard updated.mode.requiresVideoRecording else { return updated }
        updated.videoResolution = resolution
        updated.frameRate = VideoModeSelectionPolicy.resolvedFrameRate(
            for: settings.mode,
            requestedFrameRate: frameRate
        )
        if settings.usesMultiCamSession {
            updated.dualFrontVideoResolution = dualFrontResolution
            updated.dualFrontFrameRate = dualFrontFrameRate
            updated.dualBackVideoResolution = dualBackResolution
            updated.dualBackFrameRate = dualBackFrameRate
        }
        return updated
    }
}

private extension CameraLensPosition {
    var contractPosition: CameraPosition {
        switch self {
        case .front: .front
        case .back: .back
        }
    }
}

enum CaptureResultKind: String, Sendable {
    case photo
    case video
}

struct CaptureResult: Sendable {
    let kind: CaptureResultKind
    let data: Data?
    let fileURL: URL?
    let pairedVideoURL: URL?
    let mode: CameraMode
    let capturedAt: Date
    let metadata: [String: String]
    /// Native photo plus the public auxiliary capture values used by the
    /// optional on-device portrait/focus pipeline. The native encoded image
    /// remains the source of truth when processing cannot be adopted.
    let photoPayload: PhotoCapturePayload?
    var savedToPhotos: Bool

    init(
        kind: CaptureResultKind,
        data: Data? = nil,
        fileURL: URL? = nil,
        pairedVideoURL: URL? = nil,
        mode: CameraMode,
        capturedAt: Date = Date(),
        metadata: [String: String] = [:],
        photoPayload: PhotoCapturePayload? = nil,
        savedToPhotos: Bool = false
    ) {
        self.kind = kind
        self.data = data
        self.fileURL = fileURL
        self.pairedVideoURL = pairedVideoURL
        self.mode = mode
        self.capturedAt = capturedAt
        self.metadata = metadata
        self.photoPayload = photoPayload
        self.savedToPhotos = savedToPhotos
    }
}

/// A serializable snapshot of the public auxiliary data delivered with a
/// still capture. Auxiliary maps are kept as data so this value can cross the
/// capture actor without exposing AVFoundation reference types.
struct PhotoCapturePayload: Codable, Equatable, Sendable {
    let imageData: Data
    let depthData: Data?
    let portraitEffectsMatte: Data?
    let calibrationData: Data?
    let timestampSeconds: Double
    let capturedAt: Date
    let lensPosition: Float?
    let focusStackPlan: FocusStackPlan
    let nativeOriginalPreserved: Bool

    init(
        imageData: Data,
        depthData: Data? = nil,
        portraitEffectsMatte: Data? = nil,
        calibrationData: Data? = nil,
        timestampSeconds: Double = 0,
        capturedAt: Date = Date(),
        lensPosition: Float? = nil,
        focusStackPlan: FocusStackPlan = .nativeSingleFrame,
        nativeOriginalPreserved: Bool = true
    ) {
        self.imageData = imageData
        self.depthData = depthData
        self.portraitEffectsMatte = portraitEffectsMatte
        self.calibrationData = calibrationData
        self.timestampSeconds = timestampSeconds
        self.capturedAt = capturedAt
        self.lensPosition = lensPosition
        self.focusStackPlan = focusStackPlan
        self.nativeOriginalPreserved = nativeOriginalPreserved
    }
}

enum CameraAuthorizationState: String, Sendable {
    case checking
    case authorized
    case restricted
    case denied
    case unavailable
}

enum CaptureError: Error, LocalizedError, Sendable {
    case cameraRestricted
    case cameraDenied
    case cameraUnavailable
    case microphoneDenied
    case notConfigured
    case alreadyRecording
    case notRecording
    case unsupported(String)
    case configurationFailed(String)
    case captureFailed(String)
    case saveFailed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .cameraRestricted: return "Camera access is restricted by device policy."
        case .cameraDenied: return "Allow camera access in Settings to take photos and videos."
        case .cameraUnavailable: return "No camera is available."
        case .microphoneDenied: return "Allow microphone access in Settings to record audio."
        case .notConfigured: return "The camera is not ready. Try again."
        case .alreadyRecording: return "A recording is already in progress."
        case .notRecording: return "No recording is in progress."
        case .unsupported(let feature): return "This feature is unavailable: \(feature)"
        case .configurationFailed(let message): return "Could not prepare the camera: \(message)"
        case .captureFailed(let message): return "Capture failed: \(message)"
        case .saveFailed(let message): return "Could not save: \(message)"
        case .cancelled: return "Capture cancelled."
        }
    }
}
