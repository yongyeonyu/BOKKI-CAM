import AVFoundation
import CameraCore
import CameraHardwareKit
import CameraInteractionKit
import CameraModesKit
import CameraUI
import CoreGraphics
import enum DualCameraEngine.DualEncoderTopology
import enum DualCameraEngine.VideoEncodingQualityFloor
import enum DualCameraEngine.VideoPerformancePolicy
import Foundation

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
}
import ImageIO

/// Product layout selection; legacy engine identifiers remain persisted for compatibility.
enum MultiCameraLayout: String, CaseIterable, Codable, Sendable {
    case pictureInPicture, speaker, equalSplit, portraitOnTop, landscapeOnTop

    var engineMode: CameraMode {
        switch self {
        case .portraitOnTop, .landscapeOnTop: .dualAspect
        default: .dualCapture
        }
    }

    var title: String {
        switch self {
        case .pictureInPicture: "Picture in Picture"
        case .speaker: "Speaker"
        case .equalSplit: "Equal Split"
        case .portraitOnTop: "Portrait on Top"
        case .landscapeOnTop: "Landscape on Top"
        }
    }

    var symbol: String {
        switch self {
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

/// Describes the outputs that must be present for a capture mode.  A movie
/// output is intentionally absent from still-photo graphs: AVFoundation
/// disables Live Photo support when AVCaptureMovieFileOutput is attached.
/// Video-data delivery is demand-driven by the active frame consumer, so it is
/// not an unconditional part of any single-camera graph.
struct CaptureGraphDescriptor: Equatable, Sendable {
    let mode: CameraMode
    let photoOutput: Bool
    let movieOutput: Bool
    let videoDataOutput: Bool
    let metadataOutput: Bool
    let audioInput: Bool

    static func forSettings(_ settings: ShotGuideCaptureSettings) -> CaptureGraphDescriptor {
        let settings = settings.enforcingAudioPolicy()
        let recordsVideo = settings.mode.requiresVideoRecording
        let usesDirectTimeLapseWriter = settings.mode == .timeLapse
        let usesEnhancedAudioWriter = settings.mode == .video
            && (settings.enhancedMicrophoneEnabled || settings.horizonLockMode.isEnabled)
        // PHZLOCK919E preview: a photo mode with Horizon Lock on needs live
        // frames flowing to the sensor driver so the MTKView preview can be
        // levelled in real time (the hardware AVCaptureVideoPreviewLayer cannot
        // be rotated). Photo capture still uses photoOutput; this only adds the
        // video-data tap that feeds the preview.
        let photoHorizonPreview = settings.mode.isPhotoMode && settings.horizonLockMode.isEnabled
        return CaptureGraphDescriptor(
            mode: settings.mode,
            photoOutput: settings.mode != .cinematic,
            movieOutput: recordsVideo && !usesDirectTimeLapseWriter && !usesEnhancedAudioWriter,
            videoDataOutput: usesEnhancedAudioWriter || photoHorizonPreview,
            metadataOutput: settings.mode == .cinematic,
            audioInput: recordsVideo && !usesDirectTimeLapseWriter
                ? settings.includeAudio
                : settings.mode.isPhotoMode && settings.livePhotoEnabled
        )
    }
}

extension CaptureGraphSignature {
    static func forSettings(
        _ settings: ShotGuideCaptureSettings,
        dualAspectUsesIndependentLenses: Bool
    ) -> CaptureGraphSignature {
        CameraModePolicyRegistry.standard.graphPlan(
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

enum CameraLensPosition: String, CaseIterable, Sendable {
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
enum CameraOrientationLock: String, CaseIterable, Identifiable, Sendable {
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
        self == .automatic && ![.video, .cinematic, .slowMotion, .timeLapse, .multiPhoto, .pano].contains(mode)
    }
}

enum CameraInterfaceOrientation: String, CaseIterable, Sendable {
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

    var dimensions: CGSize {
        CGSize(width: width, height: height)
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
}

enum CameraZoomSource: String, Equatable, Sendable {
    case physical
    case digital
    case clamped
    case unavailable
}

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

    static func source(
        requestedDisplayFactor: Double,
        appliedDisplayFactor: Double,
        activeLensNativeFactor: Double?
    ) -> CameraZoomSource {
        let tolerance = max(0.06, abs(requestedDisplayFactor) * 0.03)
        if abs(requestedDisplayFactor - appliedDisplayFactor) > tolerance {
            return .clamped
        }
        guard let activeLensNativeFactor else { return .unavailable }
        return abs(appliedDisplayFactor - activeLensNativeFactor) <= tolerance
            ? .physical
            : .digital
    }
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

enum CaptureFlashMode: String, CaseIterable, Hashable, Sendable {
    case off
    case auto
    case on
}

enum CapturePhotoCodec: String, CaseIterable, Hashable, Sendable {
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

enum CameraAspectRatio: String, CaseIterable, Identifiable, Sendable {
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

/// Select a supported rate when a format exposes disjoint frame-rate ranges.
/// Prefer the highest supported rate at or below the request, then the lowest
/// available rate when the request is below every range.
func nearestSupportedVideoFrameRate(
    requested: Double,
    ranges: [(minimum: Double, maximum: Double)]
) -> Double? {
    guard requested.isFinite, requested > 0 else { return nil }
    let validRanges = ranges.filter {
        $0.minimum.isFinite && $0.maximum.isFinite
            && $0.minimum >= 0
            && $0.maximum >= $0.minimum
            && $0.maximum > 0
    }
    guard !validRanges.isEmpty else { return nil }
    if validRanges.contains(where: {
        $0.minimum <= requested && requested <= $0.maximum
    }) {
        return requested
    }
    let lowerRates = validRanges
        .filter { $0.minimum <= requested }
        .map { min(requested, $0.maximum) }
    return lowerRates.max() ?? validRanges.map(\.minimum).min()
}

enum CaptureStabilization: String, CaseIterable, Hashable, Sendable {
    case off
    case standard
    case cinematic
    case auto
}

enum CaptureCinematicFocusBehavior: String, CaseIterable, Hashable, Sendable {
    case automatic
    case tracking
    case fixed
}

/// Portrait Lighting is an app-owned approximation backed by public depth,
/// portrait-matte, or Vision person-segmentation data. It does not claim to
/// reproduce Apple's private Portrait Lighting renderer.
enum PortraitLightingEffect: String, Codable, CaseIterable, Hashable, Sendable {
    case natural
    case studio
    case contour
    case stage
    case stageMono
    case highKeyMono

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

enum PortraitLightingMaskSource: String, Codable, Hashable, Sendable {
    case depth = "avdepthdata"
    case portraitEffectsMatte = "portrait_effects_matte"
    case personSegmentation = "vision_person_segmentation"
    case unavailable
}

enum PortraitLightingUnavailableReason: String, Codable, Hashable, Sendable {
    case depthUnavailable = "depth_unavailable"
    case personMaskUnavailable = "person_mask_unavailable"
    case invalidSource = "invalid_source"
    case renderFailed = "render_failed"
    case unsupportedCodec = "unsupported_codec"
}

/// Readback shared by preview and saved-photo processing. `fallbackReason`
/// records why the preferred depth source was bypassed even when a Vision or
/// portrait-matte fallback made the effect usable.
struct PortraitLightingStatus: Codable, Equatable, Sendable {
    let effect: PortraitLightingEffect
    let intensity: Double
    let maskSource: PortraitLightingMaskSource
    let applied: Bool
    let fallbackReason: PortraitLightingUnavailableReason?
    let unavailableReason: PortraitLightingUnavailableReason?

    static func unavailable(
        effect: PortraitLightingEffect,
        intensity: Double,
        reason: PortraitLightingUnavailableReason
    ) -> Self {
        Self(
            effect: effect,
            intensity: min(max(intensity, 0), 1),
            maskSource: .unavailable,
            applied: false,
            fallbackReason: nil,
            unavailableReason: reason
        )
    }

    var readbackValue: String {
        [
            "effect=\(effect.rawValue)",
            "intensity=\(String(format: "%.3f", intensity))",
            "mask=\(maskSource.rawValue)",
            "applied=\(applied)",
            "fallback=\(fallbackReason?.rawValue ?? "none")",
            "unavailable=\(unavailableReason?.rawValue ?? "none")"
        ].joined(separator: ";")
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

enum CaptureExposureControlMode: String, CaseIterable, Hashable, Sendable {
    case automatic
    case manual
}

enum CaptureFocusControlMode: String, CaseIterable, Hashable, Sendable {
    case automatic
    case manual
}

enum CaptureWhiteBalanceControlMode: String, CaseIterable, Hashable, Sendable {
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
            "빈 오버레이는 저장할 수 없습니다."
        case .unsupportedVersion(let version):
            "지원하지 않는 오버레이 저장 형식입니다. (버전 \(version))"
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
            "선택한 항목을 사진으로 읽을 수 없습니다."
        case .unsupportedVersion(let version):
            "지원하지 않는 오버레이 사진 저장 형식입니다. (버전 \(version))"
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
            guard decoded.fileName(for: slot) == expectedName,
                  isDecodableImage(at: url) else {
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

enum RideHUDDerivedOutputPolicy: String, CaseIterable, Codable, Equatable, Sendable {
    case originalsOnly
    case synchronizedHUD
}

enum RideHeartRateSamplePolicy {
    static let maximumAge: TimeInterval = 10

    static func acceptedBPM(
        bpm: Double,
        timestamp: Date,
        productType: String?,
        now: Date
    ) -> Double? {
        guard bpm.isFinite,
              (20...260).contains(bpm),
              abs(now.timeIntervalSince(timestamp)) <= maximumAge,
              productType?.lowercased().hasPrefix("watch") == true else { return nil }
        return bpm
    }
}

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
    let distanceMeters: Double
    let gradePercent: Double?
    let elapsedSeconds: Double
    let heartRateBPM: Double?
    var accelerationG: Double? = nil

    var paceSecondsPerKilometer: Double? {
        guard let speedMetersPerSecond, speedMetersPerSecond >= 0.5 else { return nil }
        return 1_000 / speedMetersPerSecond
    }

    func withHeartRate(_ bpm: Double?) -> RideTelemetryState {
        RideTelemetryState(
            timestamp: timestamp,
            latitude: latitude,
            longitude: longitude,
            speedMetersPerSecond: speedMetersPerSecond,
            altitudeMeters: altitudeMeters,
            horizontalAccuracy: horizontalAccuracy,
            courseDegrees: courseDegrees,
            distanceMeters: distanceMeters,
            gradePercent: gradePercent,
            elapsedSeconds: elapsedSeconds,
            heartRateBPM: bpm,
            accelerationG: accelerationG
        )
    }
}

struct RideTelemetryTimelineSample: Codable, Equatable, Sendable {
    let hostTimeSeconds: Double
    let state: RideTelemetryState
}

struct RideTelemetryTimeline: Codable, Equatable, Sendable {
    private(set) var samples: [RideTelemetryTimelineSample] = []
    static let maximumSampleCount = 21_600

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

    func state(atMediaSeconds mediaSeconds: Double, commonStartSeconds: Double) -> RideTelemetryState? {
        guard mediaSeconds.isFinite, commonStartSeconds.isFinite, !samples.isEmpty else { return nil }
        let target = commonStartSeconds + max(0, mediaSeconds)
        guard target >= samples[0].hostTimeSeconds - 2 else { return nil }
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
        let duration = rhs.hostTimeSeconds - lhs.hostTimeSeconds
        guard duration > 0, duration <= 10 else { return lhs.state }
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
            heartRateBPM: optional(lhs.heartRateBPM, rhs.heartRateBPM),
            accelerationG: optional(lhs.accelerationG, rhs.accelerationG)
        )
    }
}

struct RideTelemetryReducer: Sendable {
    private(set) var state: RideTelemetryState?
    private var startedAt: Date?
    private var previousInput: RideTelemetryInput?

    mutating func reset() {
        state = nil
        startedAt = nil
        previousInput = nil
    }

    @discardableResult
    mutating func consume(
        _ input: RideTelemetryInput,
        now: Date? = nil,
        heartRateBPM: Double? = nil
    ) -> RideTelemetryState? {
        guard input.latitude.isFinite,
              input.longitude.isFinite,
              (-90...90).contains(input.latitude),
              (-180...180).contains(input.longitude),
              input.horizontalAccuracy.isFinite,
              input.horizontalAccuracy >= 0,
              input.horizontalAccuracy <= 65 else { return state }
        if let now, abs(now.timeIntervalSince(input.timestamp)) > 5 { return state }

        let sessionStart = startedAt ?? input.timestamp
        startedAt = sessionStart
        let rawSpeed = input.speedMetersPerSecond.flatMap {
            $0.isFinite && $0 >= 0 ? ($0 < 0.35 ? 0 : $0) : nil
        }
        let speed: Double? = if let rawSpeed,
                                let previous = state?.speedMetersPerSecond {
            previous + (rawSpeed - previous) * 0.35
        } else {
            rawSpeed
        }

        var distance = state?.distanceMeters ?? 0
        var grade = state?.gradePercent
        if let previousInput {
            let elapsed = input.timestamp.timeIntervalSince(previousInput.timestamp)
            let segment = Self.distanceMeters(from: previousInput, to: input)
            let maximumPlausible = max(80, elapsed * 70)
            if elapsed > 0, elapsed <= 30, segment >= 1, segment <= maximumPlausible {
                distance += segment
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
        let validHeartRate = heartRateBPM.flatMap { bpm in
            bpm.isFinite && (20...260).contains(bpm) ? bpm : nil
        }
        let next = RideTelemetryState(
            timestamp: input.timestamp,
            latitude: input.latitude,
            longitude: input.longitude,
            speedMetersPerSecond: speed,
            altitudeMeters: validAltitude,
            horizontalAccuracy: input.horizontalAccuracy,
            courseDegrees: validCourse,
            distanceMeters: distance,
            gradePercent: grade,
            elapsedSeconds: max(0, input.timestamp.timeIntervalSince(sessionStart)),
            heartRateBPM: validHeartRate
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

struct ShotGuideCaptureSettings: Equatable, Sendable {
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
    var stabilization: CaptureStabilization
    var simulatedAperture: Float
    var portraitLightingEffect: PortraitLightingEffect = .natural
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
    var horizonLockMode: HorizonLockMode = .off
    /// Independent from `horizonLockMode` (roll levelling): drives the
    /// translation (up/down/left/right) shake stabilizer. The strength also
    /// selects how much the frame is cropped in (5% / 10% / 15%) to create the
    /// shift headroom the correction needs. Either feature enabling turns on the
    /// Horizon Lock frame pipeline; each applies its own correction.
    var shakeStabilizationStrength: ShakeStabilizationStrength = .off
    /// Compatibility accessor: true whenever any stabilization strength is
    /// selected. Existing call sites (pipeline gate, capture service) read this.
    var shakeStabilizationEnabled: Bool {
        get { shakeStabilizationStrength != .off }
        set { shakeStabilizationStrength = newValue ? .medium : .off }
    }
    /// Horizon-lock correction responsiveness (fast ~ slow). Drives the
    /// stabilizer's output smoothing and slew limit.
    var horizonLockResponsiveness: HorizonLockResponsiveness = .medium
    var mirrorFrontCamera: Bool
    var focusExposureLocked: Bool
    var autoMacroEnabled: Bool
    var locationTaggingEnabled: Bool
    var rideHUDEnabled: Bool
    var rideHUDStyle: RideHUDStyle
    var rideHUDDerivedOutput: RideHUDDerivedOutputPolicy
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
        timeLapseIntervalSeconds: 0.5,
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
        rideHUDDerivedOutput: .originalsOnly,
        saveToPhotos: true,
        outputStoragePolicy: .processedOnly,
        savePerRouteWAV: false
    )
}

extension ShotGuideCaptureSettings {
    mutating func enforcePortraitColorAdaptation() {
        guard mode == .portrait else { return }
        exposureControlMode = .automatic
        whiteBalanceControlMode = .automatic
        focusExposureLocked = false
    }

    mutating func enforceAudioPolicy() {
        if mode == .timeLapse {
            includeAudio = false
        } else if mode.requiresVideoRecording {
            includeAudio = true
        }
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


    /// Whether the Horizon Lock frame pipeline must run. Runs when EITHER
    /// feature is on — roll levelling (horizonLockMode) OR shake stabilization
    /// (shakeStabilizationEnabled) — because both share the per-frame crop/
    /// render path. The two are independent toggles: roll-only, shake-only,
    /// both, or neither. When both are off, no correction runs at all.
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
            lensID: mode.usesMultiCamSession ? dualFrontLensID : lensID,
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
            saveToPhotos: saveToPhotos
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
        switch settings.mode {
        case .slowMotion:
            updated.frameRate = max(frameRate, 120)
        case .spatialVideo, .timeLapse:
            updated.frameRate = 30
        default:
            updated.frameRate = frameRate
        }
        if settings.mode.usesMultiCamSession {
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

/// Adaptive focus-stack decision. A single native frame is selected whenever
/// the scene is not sufficiently stable or the system is thermally limited.
struct FocusStackPlan: Codable, Equatable, Sendable {
    let frameCount: Int
    let focusOffsets: [Float]
    let maximumDuration: TimeInterval
    let requiresStableScene: Bool
    let usesNativeSingleFrame: Bool

    static let nativeSingleFrame = FocusStackPlan(
        frameCount: 1,
        focusOffsets: [0],
        maximumDuration: 0,
        requiresStableScene: false,
        usesNativeSingleFrame: true
    )

    init(
        frameCount: Int,
        focusOffsets: [Float],
        maximumDuration: TimeInterval,
        requiresStableScene: Bool,
        usesNativeSingleFrame: Bool = false
    ) {
        let allowedCount: Int
        switch frameCount {
        case 3, 5, 7: allowedCount = frameCount
        default: allowedCount = 1
        }
        self.frameCount = allowedCount
        self.focusOffsets = allowedCount == 1 ? [0] : Array(focusOffsets.prefix(allowedCount))
        self.maximumDuration = max(0, maximumDuration)
        self.requiresStableScene = requiresStableScene
        self.usesNativeSingleFrame = usesNativeSingleFrame || allowedCount == 1
    }
}

/// Chooses a bounded stack size using only public scene/device observations.
/// The planner never forces a multi-frame capture when motion or thermal
/// pressure makes a native single frame safer.
enum AdaptiveFocusStackPlanner {
    static func plan(
        nearSubject: Bool,
        lowLight: Bool = false,
        motionScore: Double = 0,
        focusConfidence: Double = 1,
        thermalState: ProcessInfo.ThermalState = .nominal
    ) -> FocusStackPlan {
        let motion = min(max(motionScore, 0), 1)
        let confidence = min(max(focusConfidence, 0), 1)
        guard nearSubject, motion < 0.35, thermalState != .serious, thermalState != .critical else {
            return .nativeSingleFrame
        }

        let count: Int
        if lowLight && confidence < 0.35 {
            count = 7
        } else if confidence < 0.65 {
            count = 5
        } else {
            count = 3
        }
        let span: Float = count == 7 ? 0.12 : count == 5 ? 0.10 : 0.08
        let step = span / Float(max(count - 1, 1))
        let offsets = (0..<count).map { Float($0) * step - span / 2 }
        return FocusStackPlan(
            frameCount: count,
            focusOffsets: offsets,
            maximumDuration: count == 7 ? 0.35 : count == 5 ? 0.29 : 0.24,
            requiresStableScene: true
        )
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
