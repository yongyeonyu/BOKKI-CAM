import AVFoundation
import CoreGraphics
import enum CameraCore.AspectRatio
import enum CameraCore.CameraMode
import enum CameraCore.CameraPosition
import enum CameraCore.CaptureGraphFamily
import enum CameraCore.CaptureOutputStoragePolicy
import struct CameraCore.CaptureGraphSignature
import struct CameraCore.CaptureSettings
import struct CameraCore.OverlayVectorDocument
import enum CameraCore.PhotoCodec
import enum CameraCore.VideoCodec
import enum DualCameraEngine.DualEncoderTopology
import enum DualCameraEngine.VideoEncodingQualityFloor
import enum DualCameraEngine.VideoPerformancePolicy
import Foundation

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
        return CaptureGraphDescriptor(
            mode: settings.mode,
            photoOutput: true,
            movieOutput: recordsVideo && !usesDirectTimeLapseWriter,
            videoDataOutput: false,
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
        let family: CaptureGraphFamily
        if settings.mode == .multiPhoto {
            family = .multiPhoto
        } else if settings.mode == .dualAspect && dualAspectUsesIndependentLenses {
            family = .dualAspect
        } else if settings.mode.usesMultiCamSession {
            family = .multiCam
        } else {
            family = .single
        }
        return CaptureGraphSignature(
            family: family,
            primaryPosition: settings.position.contractPosition,
            primaryLensID: settings.lensID,
            secondaryLensID: family == .multiCam ? settings.dualBackLensID : nil
        )
    }
}

struct CaptureTransitionOperation: Equatable, Sendable {
    let id: UInt64
    let expectedStartupGeneration: Int
    let source: CaptureGraphSignature?
    let target: CaptureGraphSignature
}

struct CaptureTransitionCoordinator: Sendable {
    private(set) var latestOperationID: UInt64 = 0

    mutating func begin(
        source: CaptureGraphSignature?,
        target: CaptureGraphSignature,
        currentLifecycleGeneration: Int
    ) -> CaptureTransitionOperation {
        latestOperationID &+= 1
        return CaptureTransitionOperation(
            id: latestOperationID,
            expectedStartupGeneration: currentLifecycleGeneration &+ 1,
            source: source,
            target: target
        )
    }

    func isCurrent(_ operation: CaptureTransitionOperation) -> Bool {
        operation.id == latestOperationID
    }
}

enum MicrophoneAuthorizationReadiness: String, Equatable, Sendable {
    case authorized
    case notDetermined
    case denied
    case restricted
    case unavailable
}

enum MicrophoneRouteRole: String, CaseIterable, Equatable, Sendable {
    case front
    case back
    case omnidirectional
}

enum MicrophoneRouteReadiness: String, Equatable, Sendable {
    case ready
    case degraded
    case unavailable
}

struct MicrophoneRouteStatus: Equatable, Sendable {
    let role: MicrophoneRouteRole
    let readiness: MicrophoneRouteReadiness
    let portCount: Int
}

struct MicrophoneReadinessReport: Equatable, Sendable {
    let authorization: MicrophoneAuthorizationReadiness
    let inputPrepared: Bool
    let routes: [MicrophoneRouteStatus]

    static let unavailable = make(
        authorization: .unavailable,
        inputPrepared: false,
        portCounts: [:]
    )

    static func make(
        authorization: MicrophoneAuthorizationReadiness,
        inputPrepared: Bool,
        portCounts: [MicrophoneRouteRole: Int]
    ) -> MicrophoneReadinessReport {
        let routes = MicrophoneRouteRole.allCases.map { role in
            let count = max(0, portCounts[role, default: 0])
            let readiness: MicrophoneRouteReadiness
            if authorization != .authorized || !inputPrepared {
                readiness = .unavailable
            } else if count > 0 {
                readiness = .ready
            } else {
                readiness = .unavailable
            }
            return MicrophoneRouteStatus(
                role: role,
                readiness: readiness,
                portCount: count
            )
        }
        return MicrophoneReadinessReport(
            authorization: authorization,
            inputPrepared: inputPrepared,
            routes: routes
        )
    }

    var overallReadiness: MicrophoneRouteReadiness {
        guard authorization == .authorized, inputPrepared else { return .unavailable }
        return routes.contains(where: { $0.readiness == .ready }) ? .ready : .degraded
    }

    var readbackValue: String {
        let routeValues = routes.map {
            "\($0.role.rawValue)=\($0.readiness.rawValue):\($0.portCount)"
        }
        return ([
            "state=\(overallReadiness.rawValue)",
            "authorization=\(authorization.rawValue)",
            "input_prepared=\(inputPrepared)"
        ] + routeValues).joined(separator: ";")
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
}

struct CameraOrientationState: Equatable, Sendable {
    let interfaceOrientation: CameraInterfaceOrientation
    let epoch: UInt64
    let isLocked: Bool

    var videoRotationAngle: Double {
        interfaceOrientation.videoRotationAngle
    }
}

enum CameraLensKind: String, Sendable {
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

struct CaptureCapability: Equatable, Sendable {
    var lenses: [CameraLens] = []
    var formats: [CameraFormat] = []
    var activeVideoDeviceID: String?
    var activeVideoResolution: CaptureVideoResolution?
    var activeVideoFrameRate: Double? = nil
    var hasFrontCamera = false
    var hasBackCamera = false
    var supportsDepth = false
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

    static let unavailable = CaptureCapability()

    var availableModes: [CameraMode] {
        guard hasBackCamera || hasFrontCamera else { return [] }
        var modes: [CameraMode] = [.timeLapse]
        if supportsSlowMotion { modes.append(.slowMotion) }
        if supportsCinematic { modes.append(.cinematic) }
        modes.append(.video)
        if supportsDualCapture { modes.append(.dualCapture) }
        if supportsMultiPhoto { modes.append(.multiPhoto) }
        if supportsDualAspect { modes.append(.dualAspect) }
        if supportsCreator { modes.append(.creator) }
        modes.append(.photo)
        if supportsDepth { modes.append(.portrait) }
        if supportsSpatialPhoto { modes.append(.spatialPhoto) }
        if supportsSpatialVideo { modes.append(.spatialVideo) }
        if supportsPano { modes.append(.pano) }
        return modes
    }

    func supports(_ mode: CameraMode) -> Bool {
        switch mode {
        case .photo: return hasBackCamera || hasFrontCamera
        case .portrait: return supportsDepth
        case .pano: return supportsPano
        case .spatialPhoto: return supportsSpatialPhoto
        case .video: return hasBackCamera || hasFrontCamera
        case .cinematic: return supportsCinematic
        case .slowMotion: return supportsSlowMotion
        case .timeLapse: return hasBackCamera || hasFrontCamera
        case .spatialVideo: return supportsSpatialVideo
        case .dualCapture: return supportsDualCapture
        case .multiPhoto: return supportsMultiPhoto
        case .dualAspect: return supportsDualAspect
        case .creator: return supportsCreator
        }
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
        case .hardwareOnly: "하드웨어 전용"
        case .softwareAndHardware: "소프트웨어 + 하드웨어"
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

enum CameraGridPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case off
    case thirds
    case fourByFour
    case centerCross
    case square
    case goldenRatio

    var id: String { rawValue }

    var localizationKey: String {
        switch self {
        case .off: "camera.grid.off"
        case .thirds: "camera.grid.thirds"
        case .fourByFour: "camera.grid.fourByFour"
        case .centerCross: "camera.grid.centerCross"
        case .square: "camera.grid.square"
        case .goldenRatio: "camera.grid.goldenRatio"
        }
    }

    var symbolName: String {
        switch self {
        case .off: "square"
        case .thirds: "square.grid.3x3"
        case .fourByFour: "square.grid.4x3.fill"
        case .centerCross: "plus"
        case .square: "viewfinder"
        case .goldenRatio: "rectangle.split.3x1"
        }
    }

    var isVisible: Bool { self != .off }

    var normalizedSegments: [(CGPoint, CGPoint)] {
        switch self {
        case .off:
            return []
        case .thirds:
            return lineSegments(fractions: [1.0 / 3.0, 2.0 / 3.0])
        case .fourByFour:
            return lineSegments(fractions: [0.25, 0.5, 0.75])
        case .centerCross:
            return lineSegments(fractions: [0.5])
        case .square:
            return [
                (CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0)),
                (CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1)),
                (CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)),
                (CGPoint(x: 0, y: 1), CGPoint(x: 0, y: 0))
            ]
        case .goldenRatio:
            let phi = 0.6180339887
            return lineSegments(fractions: [1 - phi, phi])
        }
    }

    private func lineSegments(fractions: [CGFloat]) -> [(CGPoint, CGPoint)] {
        fractions.flatMap { fraction in
            [
                (CGPoint(x: fraction, y: 0), CGPoint(x: fraction, y: 1)),
                (CGPoint(x: 0, y: fraction), CGPoint(x: 1, y: fraction))
            ]
        }
    }

    func segments(in size: CGSize) -> [(CGPoint, CGPoint)] {
        guard self != .square else {
            let side = min(size.width, size.height)
            let origin = CGPoint(
                x: (size.width - side) / 2,
                y: (size.height - side) / 2
            )
            return [
                (CGPoint(x: origin.x, y: origin.y), CGPoint(x: origin.x + side, y: origin.y)),
                (CGPoint(x: origin.x + side, y: origin.y), CGPoint(x: origin.x + side, y: origin.y + side)),
                (CGPoint(x: origin.x + side, y: origin.y + side), CGPoint(x: origin.x, y: origin.y + side)),
                (CGPoint(x: origin.x, y: origin.y + side), CGPoint(x: origin.x, y: origin.y))
            ]
        }
        return normalizedSegments.map { start, end in
            (
                CGPoint(x: start.x * size.width, y: start.y * size.height),
                CGPoint(x: end.x * size.width, y: end.y * size.height)
            )
        }
    }
}

enum CameraOverlayGridSlot: Int, CaseIterable, Identifiable, Codable, Sendable {
    case one = 1
    case two
    case three
    case four
    case five

    var id: Int { rawValue }
    var title: String { "오버레이 그리드 \(rawValue)" }
}

struct CameraGridSelectionState: Equatable, Sendable {
    let preset: CameraGridPreset
    let overlaySlot: CameraOverlayGridSlot?
}

enum CameraGridSelectionMigration {
    static func resolve(
        overlaySlotRawValue: Int?,
        presetRawValue: String?,
        legacyEnabled: Bool?
    ) -> CameraGridSelectionState {
        if let overlaySlotRawValue,
           let slot = CameraOverlayGridSlot(rawValue: overlaySlotRawValue) {
            return CameraGridSelectionState(preset: .off, overlaySlot: slot)
        }
        if let presetRawValue,
           let preset = CameraGridPreset(rawValue: presetRawValue) {
            return CameraGridSelectionState(preset: preset, overlaySlot: nil)
        }
        return CameraGridSelectionState(
            preset: legacyEnabled == true ? .thirds : .off,
            overlaySlot: nil
        )
    }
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
    var gridEnabled: Bool {
        get { gridPreset.isVisible || overlayGridSlot != nil }
        set {
            if newValue {
                if gridPreset == .off, overlayGridSlot == nil { gridPreset = .thirds }
            } else {
                gridPreset = .off
                overlayGridSlot = nil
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
    var dualBackLensID: String?
    var videoCodec: CaptureVideoCodec
    var hdrEnabled: Bool
    var videoPerformancePolicy: VideoPerformancePolicy
    var videoEncodingQuality: VideoEncodingQualityFloor
    var dualEncoderTopology: DualEncoderTopology
    var multiCamProcessingMode: MultiCamProcessingMode
    var stabilization: CaptureStabilization
    var simulatedAperture: Float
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
    var mirrorFrontCamera: Bool
    var focusExposureLocked: Bool
    var autoMacroEnabled: Bool
    var locationTaggingEnabled: Bool
    var rideHUDEnabled: Bool
    var saveToPhotos: Bool
    var outputStoragePolicy: CaptureOutputStoragePolicy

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
        levelEnabled: true,
        videoResolution: .hd1080,
        frameRate: 30,
        timeLapseIntervalSeconds: 0.5,
        dualFrontVideoResolution: .hd1080,
        dualFrontFrameRate: 30,
        dualBackVideoResolution: .hd1080,
        dualBackFrameRate: 30,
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
        mirrorFrontCamera: true,
        focusExposureLocked: false,
        autoMacroEnabled: true,
        locationTaggingEnabled: false,
        rideHUDEnabled: false,
        saveToPhotos: true,
        outputStoragePolicy: .processedOnly
    )
}

extension ShotGuideCaptureSettings {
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
            lensID: lensID,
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
        case .cameraRestricted: return "카메라가 관리 정책으로 제한되어 있습니다."
        case .cameraDenied: return "카메라 권한이 허용되지 않았습니다."
        case .cameraUnavailable: return "사용 가능한 카메라가 없습니다."
        case .microphoneDenied: return "마이크 권한이 허용되지 않았습니다."
        case .notConfigured: return "카메라 세션이 구성되지 않았습니다."
        case .alreadyRecording: return "이미 동영상 녹화 중입니다."
        case .notRecording: return "현재 동영상 녹화 중이 아닙니다."
        case .unsupported(let feature): return "지원되지 않는 기능입니다: \(feature)"
        case .configurationFailed(let message): return "카메라 구성에 실패했습니다: \(message)"
        case .captureFailed(let message): return "촬영에 실패했습니다: \(message)"
        case .saveFailed(let message): return "저장에 실패했습니다: \(message)"
        case .cancelled: return "촬영이 취소되었습니다."
        }
    }
}
