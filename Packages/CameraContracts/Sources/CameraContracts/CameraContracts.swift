import CoreGraphics
import Foundation

public enum CameraMode: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case photo
    case portrait
    case pano
    case spatialPhoto
    case video
    case cinematic
    case slowMotion
    case timeLapse
    case spatialVideo
    case dualCapture
    case multiPhoto
    case dualAspect
    case creator

    public var id: String { rawValue }

    public var requiresVideoRecording: Bool {
        switch self {
        case .video, .cinematic, .slowMotion, .timeLapse, .spatialVideo, .dualCapture, .dualAspect, .creator:
            return true
        case .photo, .portrait, .pano, .spatialPhoto, .multiPhoto:
            return false
        }
    }

    public var recordsVideo: Bool { requiresVideoRecording }

    public var isPhotoMode: Bool { !requiresVideoRecording }

    public func resolvedAudioInclusion(requested: Bool) -> Bool {
        if self == .timeLapse { return false }
        return requiresVideoRecording || requested
    }

    public var usesMultiCamSession: Bool {
        self == .dualCapture || self == .creator
    }

    public var supportsPhotoDuringRecording: Bool {
        switch self {
        case .video, .cinematic, .slowMotion, .spatialVideo:
            true
        case .photo, .portrait, .pano, .spatialPhoto, .timeLapse,
             .dualCapture, .multiPhoto, .dualAspect, .creator:
            false
        }
    }
}

public enum CameraEngineLifecycle: String, Codable, Sendable {
    case idle
    case preparing
    case ready
    case capturing
    case stopping
    case interrupted
    case failed
}

public enum CameraOutputOrientation: String, Codable, CaseIterable, Sendable {
    case automatic
    case portrait
    case portraitUpsideDown
    case landscapeLeft
    case landscapeRight
}

public enum CameraSensorOrientationSource: String, Codable, CaseIterable, Sendable {
    case rotationCoordinator
    case validatedLastSnapshot
    case unavailable
}

/// The immutable orientation facts read from one physical camera at graph
/// configuration time.  Sensor direction is kept separate from the mode's
/// output canvas so a portrait UI cannot silently rotate a landscape result.
public struct SensorUprightSnapshot: Codable, Equatable, Sendable {
    public let role: MultiCameraRole?
    public let position: CameraPosition
    public let deviceType: String
    public let previewAngle: Double
    public let captureAngle: Double
    /// Static mounting angle for an upright portrait capture; independent of gravity.
    public let portraitCaptureAngle: Double?
    public let supportsMirroring: Bool
    public let mirrorsByDefault: Bool
    public let sourceWidth: Int?
    public let sourceHeight: Int?
    public let orientationEpoch: UInt64
    public let revision: UInt64
    public let source: CameraSensorOrientationSource

    public init(
        role: MultiCameraRole? = nil,
        position: CameraPosition,
        deviceType: String,
        previewAngle: Double,
        captureAngle: Double,
        portraitCaptureAngle: Double? = nil,
        supportsMirroring: Bool = false,
        mirrorsByDefault: Bool = false,
        sourceWidth: Int? = nil,
        sourceHeight: Int? = nil,
        orientationEpoch: UInt64 = 0,
        revision: UInt64 = 0,
        source: CameraSensorOrientationSource = .rotationCoordinator
    ) {
        self.role = role
        self.position = position
        self.deviceType = deviceType
        self.previewAngle = Self.normalizedAngle(previewAngle)
        self.captureAngle = Self.normalizedAngle(captureAngle)
        self.portraitCaptureAngle = portraitCaptureAngle.map(Self.normalizedAngle)
        self.supportsMirroring = supportsMirroring
        self.mirrorsByDefault = mirrorsByDefault
        self.sourceWidth = sourceWidth.map { max(0, $0) }
        self.sourceHeight = sourceHeight.map { max(0, $0) }
        self.orientationEpoch = orientationEpoch
        self.revision = revision
        self.source = source
    }

    /// Still-photo dimensions describe a landscape encoded raster. Its EXIF
    /// axes differ from the connection angle on a natively portrait sensor.
    public func photoRasterRotationDegrees(forSensorAngle angle: Double) -> Double {
        Self.normalizedAngle(angle + 90 - (portraitCaptureAngle ?? 90))
    }

    private static func normalizedAngle(_ angle: Double) -> Double {
        guard angle.isFinite else { return 0 }
        let normalized = angle.truncatingRemainder(dividingBy: 360)
        return normalized >= 0 ? normalized : normalized + 360
    }
}

public enum CameraModeOutputCanvas: String, Codable, CaseIterable, Sendable {
    case followDevice
    case portrait
    case landscape
}

public enum CameraPhysicalOrientation: String, Codable, CaseIterable, Sendable {
    case portrait
    case portraitUpsideDown
    case landscapeLeft
    case landscapeRight

    public var modeTextRotationAngle: Double {
        switch self {
        case .portrait: 0
        case .portraitUpsideDown: 180
        case .landscapeLeft: 90
        case .landscapeRight: -90
        }
    }
}

/// A normalized source-to-display transform. Rotation and front-camera
/// mirroring stay independent so focus coordinates can apply the exact inverse
/// of the transform used by the preview.
public struct CameraSourceToDisplayTransform: Codable, Equatable, Sendable {
    public let rotationDegrees: Double
    public let mirrorsHorizontally: Bool

    public init(rotationDegrees: Double, mirrorsHorizontally: Bool) {
        self.rotationDegrees = Self.normalizedAngle(rotationDegrees)
        self.mirrorsHorizontally = mirrorsHorizontally
    }

    public func sourcePoint(fromDisplayPoint point: CGPoint) -> CGPoint {
        var x = min(max(point.x, 0), 1)
        let y = min(max(point.y, 0), 1)
        if mirrorsHorizontally { x = 1 - x }
        if isQuarterTurn {
            switch quarterTurns {
            case 1: return CGPoint(x: y, y: 1 - x)
            case 2: return CGPoint(x: 1 - x, y: 1 - y)
            case 3: return CGPoint(x: 1 - y, y: x)
            default: return CGPoint(x: x, y: y)
            }
        }
        let radians = CGFloat(rotationDegrees * .pi / 180)
        let cosine = cos(radians)
        let sine = sin(radians)
        let translatedX = x - 0.5
        let translatedY = y - 0.5
        return CGPoint(
            x: min(max(cosine * translatedX + sine * translatedY + 0.5, 0), 1),
            y: min(max(-sine * translatedX + cosine * translatedY + 0.5, 0), 1)
        )
    }

    public func displayAspectRatio(sourceWidth: Int, sourceHeight: Int) -> CGFloat {
        let sourceBounds = CGRect(
            x: 0,
            y: 0,
            width: CGFloat(max(sourceWidth, 1)),
            height: CGFloat(max(sourceHeight, 1))
        )
        let displayBounds = sourceBounds.applying(CGAffineTransform(
            rotationAngle: CGFloat(rotationDegrees * .pi / 180)
        ))
        return abs(displayBounds.width) / max(abs(displayBounds.height), 1)
    }

    private var quarterTurns: Int {
        ((Int((rotationDegrees / 90).rounded()) % 4) + 4) % 4
    }

    private var isQuarterTurn: Bool {
        abs(rotationDegrees - Double(quarterTurns) * 90) < 0.0001
    }

    private static func normalizedAngle(_ angle: Double) -> Double {
        guard angle.isFinite else { return 0 }
        let normalized = angle.truncatingRemainder(dividingBy: 360)
        return normalized >= 0 ? normalized : normalized + 360
    }
}

/// Resolves a sensor snapshot for a mode without conflating the physical
/// sensor's upright direction with the final portrait/landscape raster.
public struct CameraOrientationResolution: Codable, Equatable, Sendable {
    public let sensor: SensorUprightSnapshot
    public let canvas: CameraModeOutputCanvas
    public let mirror: Bool
    public let physicalOrientation: CameraPhysicalOrientation
    /// Rotation still required from the delivered preview pixels to the display.
    public let previewRotationDegrees: Double
    public let captureRotationDegrees: Double
    public let orientationEpoch: UInt64

    public init(
        sensor: SensorUprightSnapshot,
        canvas: CameraModeOutputCanvas,
        mirror: Bool,
        physicalOrientation: CameraPhysicalOrientation = .portrait,
        previewRotationDegrees: Double? = nil,
        captureRotationDegrees: Double? = nil,
        orientationEpoch: UInt64? = nil
    ) {
        self.sensor = sensor
        self.canvas = canvas
        self.mirror = mirror
        self.physicalOrientation = physicalOrientation
        self.previewRotationDegrees = CameraSourceToDisplayTransform(
            rotationDegrees: previewRotationDegrees ?? sensor.previewAngle,
            mirrorsHorizontally: false
        ).rotationDegrees
        self.captureRotationDegrees = CameraSourceToDisplayTransform(
            rotationDegrees: captureRotationDegrees ?? sensor.captureAngle,
            mirrorsHorizontally: false
        ).rotationDegrees
        self.orientationEpoch = orientationEpoch ?? sensor.orientationEpoch
    }

    public var previewTransform: CameraSourceToDisplayTransform {
        CameraSourceToDisplayTransform(
            rotationDegrees: previewRotationDegrees,
            mirrorsHorizontally: mirror
        )
    }

    public var captureTransform: CameraSourceToDisplayTransform {
        CameraSourceToDisplayTransform(
            rotationDegrees: captureRotationDegrees,
            mirrorsHorizontally: false
        )
    }

    public var modeTextRotationAngle: Double {
        physicalOrientation.modeTextRotationAngle
    }

    private enum CodingKeys: String, CodingKey {
        case sensor
        case canvas
        case mirror
        case physicalOrientation
        case previewRotationDegrees
        case captureRotationDegrees
        case orientationEpoch
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        sensor = try values.decode(SensorUprightSnapshot.self, forKey: .sensor)
        canvas = try values.decode(CameraModeOutputCanvas.self, forKey: .canvas)
        mirror = try values.decode(Bool.self, forKey: .mirror)
        physicalOrientation = try values.decodeIfPresent(
            CameraPhysicalOrientation.self,
            forKey: .physicalOrientation
        ) ?? .portrait
        previewRotationDegrees = CameraSourceToDisplayTransform(
            rotationDegrees: try values.decodeIfPresent(
                Double.self,
                forKey: .previewRotationDegrees
            ) ?? sensor.previewAngle,
            mirrorsHorizontally: false
        ).rotationDegrees
        captureRotationDegrees = CameraSourceToDisplayTransform(
            rotationDegrees: try values.decodeIfPresent(
                Double.self,
                forKey: .captureRotationDegrees
            ) ?? sensor.captureAngle,
            mirrorsHorizontally: false
        ).rotationDegrees
        orientationEpoch = try values.decodeIfPresent(
            UInt64.self,
            forKey: .orientationEpoch
        ) ?? sensor.orientationEpoch
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(sensor, forKey: .sensor)
        try values.encode(canvas, forKey: .canvas)
        try values.encode(mirror, forKey: .mirror)
        try values.encode(physicalOrientation, forKey: .physicalOrientation)
        try values.encode(previewRotationDegrees, forKey: .previewRotationDegrees)
        try values.encode(captureRotationDegrees, forKey: .captureRotationDegrees)
        try values.encode(orientationEpoch, forKey: .orientationEpoch)
    }
}

public struct CameraResourceBudget: Codable, Equatable, Sendable {
    public let maximumResidentBytes: UInt64
    public let maximumBufferedFrames: Int
    public let thermalLevel: Int

    public init(
        maximumResidentBytes: UInt64,
        maximumBufferedFrames: Int,
        thermalLevel: Int
    ) {
        self.maximumResidentBytes = maximumResidentBytes
        self.maximumBufferedFrames = max(1, maximumBufferedFrames)
        self.thermalLevel = min(max(thermalLevel, 0), 3)
    }
}

public struct CameraEngineEvent: Codable, Equatable, Sendable {
    public let name: String
    public let generation: UInt64
    public let fields: [String: String]

    public init(name: String, generation: UInt64, fields: [String: String] = [:]) {
        self.name = name
        self.generation = generation
        self.fields = fields
    }
}

public protocol CameraModeDriver: Sendable {
    var mode: CameraMode { get }
    var events: AsyncStream<CameraEngineEvent> { get }
    func prepare(settings: CaptureSettings) async throws -> CaptureCapability
    func startPreview() async throws
    func capture(settings: CaptureSettings) async throws -> CaptureResult
    func stop() async
}

public enum CinematicFocusStrength: String, Codable, Sendable {
    case weak
    case strong
    case fixed
}

public struct CinematicFocusCommand: Codable, Equatable, Sendable {
    public let subjectID: Int?
    public let normalizedX: Double
    public let normalizedY: Double
    public let strength: CinematicFocusStrength

    public init(subjectID: Int?, normalizedX: Double, normalizedY: Double, strength: CinematicFocusStrength) {
        self.subjectID = subjectID
        self.normalizedX = min(max(normalizedX, 0), 1)
        self.normalizedY = min(max(normalizedY, 0), 1)
        self.strength = strength
    }
}

public enum PanoramaDirection: String, Codable, Sendable {
    case left
    case right
    case up
    case down
}

public enum PanoramaCompletion: String, Codable, Sendable {
    case capturing
    case completed
    case cancelledNoMovement
    case failed
}

public struct PanoramaCaptureState: Codable, Equatable, Sendable {
    public let direction: PanoramaDirection
    public let accumulatedTranslation: Double
    public let alignmentConfidence: Double
    public let progress: Double
    public let speed: Double
    public let levelError: Double
    public let completion: PanoramaCompletion

    public init(direction: PanoramaDirection, accumulatedTranslation: Double, alignmentConfidence: Double, progress: Double, speed: Double, levelError: Double, completion: PanoramaCompletion) {
        self.direction = direction
        self.accumulatedTranslation = max(0, accumulatedTranslation)
        self.alignmentConfidence = min(max(alignmentConfidence, 0), 1)
        self.progress = min(max(progress, 0), 1)
        self.speed = max(0, speed)
        self.levelError = levelError
        self.completion = completion
    }
}

public enum CameraPosition: String, CaseIterable, Codable, Sendable {
    case front
    case back
}

public enum CameraLensKind: String, Codable, Sendable {
    case wide
    case ultraWide
    case telephoto
    case trueDepth
    case unknown
}

public struct CameraLens: Codable, Hashable, Sendable {
    public let id: String
    public let position: CameraPosition
    public let kind: CameraLensKind
    public let minimumZoom: Double
    public let maximumZoom: Double
    public let nativeZoom: Double
    public let minimumFocusDistanceMillimeters: Int

    public init(id: String, position: CameraPosition, kind: CameraLensKind, minimumZoom: Double = 1, maximumZoom: Double = 1, nativeZoom: Double = 1, minimumFocusDistanceMillimeters: Int = -1) {
        self.id = id
        self.position = position
        self.kind = kind
        self.minimumZoom = minimumZoom
        self.maximumZoom = maximumZoom
        self.nativeZoom = nativeZoom
        self.minimumFocusDistanceMillimeters = minimumFocusDistanceMillimeters
    }
}

/// A physical camera role that can participate in a multi-photo capture.
public enum MultiCameraRole: String, CaseIterable, Codable, Hashable, Sendable {
    case backUltraWide
    case backWide
    case backTelephoto
    case front
}

/// A discovered camera used when evaluating the device's multi-camera contract.
/// Virtual triple/dual devices are retained for diagnostics but never count as
/// constituent sensors in a supported simultaneous set.
public struct MultiCameraDevice: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let role: MultiCameraRole
    public let isVirtualDevice: Bool

    public init(id: String, role: MultiCameraRole, isVirtualDevice: Bool = false) {
        self.id = id
        self.role = role
        self.isVirtualDevice = isVirtualDevice
    }
}

/// Capability data supplied by the AVFoundation discovery layer.  This model
/// deliberately uses opaque device IDs so CameraCore stays independent of
/// AVFoundation and remains straightforward to persist and test.
public struct MultiCameraCapability: Codable, Equatable, Sendable {
    public let devices: [MultiCameraDevice]
    public let supportedSimultaneousDeviceSets: [[String]]

    public init(devices: [MultiCameraDevice] = [], supportedSimultaneousDeviceSets: [[String]] = []) {
        self.devices = devices
        self.supportedSimultaneousDeviceSets = Self.normalizedSets(supportedSimultaneousDeviceSets)
    }

    public var physicalDevices: [MultiCameraDevice] {
        devices.filter { !$0.isVirtualDevice }
    }

    public func deviceID(for role: MultiCameraRole) -> String? {
        physicalDevices.first(where: { $0.role == role })?.id
    }

    /// Returns the exact physical device set that can provide the requested
    /// roles, or nil when the requested roles are not simultaneously supported.
    public func deviceIDs(for roles: [MultiCameraRole]) -> [String]? {
        guard !roles.isEmpty, Set(roles).count == roles.count else { return nil }
        let requestedRoles = Set(roles)
        return supportedSimultaneousDeviceSets.first { ids in
            guard ids.count == roles.count, Set(ids).count == ids.count else { return false }
            let setDevices = ids.compactMap { id in physicalDevices.first(where: { $0.id == id }) }
            return setDevices.count == ids.count && Set(setDevices.map(\.role)) == requestedRoles
        }.flatMap { ids in
            let setDevices = ids.compactMap { id in physicalDevices.first(where: { $0.id == id }) }
            let resolved = roles.compactMap { role in setDevices.first(where: { $0.role == role })?.id }
            return resolved.count == roles.count ? resolved : nil
        }
    }

    public func supportsSimultaneous(roles: [MultiCameraRole]) -> Bool {
        deviceIDs(for: roles) != nil
    }

    private static func normalizedSets(_ sets: [[String]]) -> [[String]] {
        var seen = Set<[String]>()
        return sets
            .map { $0.sorted() }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
            .sorted { $0.lexicographicallyPrecedes($1) }
    }
}

public enum MultiPhotoCapturePlanKind: String, Codable, Sendable {
    case simultaneous
    case sequential
    case unavailable
}

public struct MultiPhotoCapturePhase: Codable, Equatable, Sendable {
    public let roles: [MultiCameraRole]
    public let deviceIDs: [String]
    public let hardwareCost: Double?
    public let systemPressureCost: Double?

    public init(
        roles: [MultiCameraRole],
        deviceIDs: [String],
        hardwareCost: Double? = nil,
        systemPressureCost: Double? = nil
    ) {
        self.roles = roles
        self.deviceIDs = deviceIDs
        self.hardwareCost = hardwareCost
        self.systemPressureCost = systemPressureCost
    }
}

public struct MultiPhotoDimensions: Codable, Equatable, Hashable, Sendable {
    public let width: Int
    public let height: Int

    public init(width: Int, height: Int) {
        self.width = max(0, width)
        self.height = max(0, height)
    }

    public var pixelCount: Int64 { Int64(width) * Int64(height) }
}

public struct MultiPhotoResolutionConfiguration: Codable, Equatable, Sendable {
    public let requested: MultiPhotoDimensions?
    public let appliedByRole: [MultiCameraRole: MultiPhotoDimensions]
    public let adjustmentReasons: [MultiCameraRole: String]

    public init(
        requested: MultiPhotoDimensions?,
        appliedByRole: [MultiCameraRole: MultiPhotoDimensions] = [:],
        adjustmentReasons: [MultiCameraRole: String] = [:]
    ) {
        self.requested = requested
        self.appliedByRole = appliedByRole
        self.adjustmentReasons = adjustmentReasons
    }

    public func appliedDimensions(for role: MultiCameraRole) -> MultiPhotoDimensions? {
        appliedByRole[role]
    }

    public func adjustmentReason(for role: MultiCameraRole) -> String? {
        adjustmentReasons[role]
    }
}

public struct MultiPhotoCapturePlan: Codable, Equatable, Sendable {
    public let kind: MultiPhotoCapturePlanKind
    public let phases: [MultiPhotoCapturePhase]
    public let isExactSimultaneous: Bool
    public let reason: String?
    public let strategy: MultiPhotoCaptureStrategy?
    public let resolution: MultiPhotoResolutionConfiguration?

    public init(
        kind: MultiPhotoCapturePlanKind,
        phases: [MultiPhotoCapturePhase] = [],
        isExactSimultaneous: Bool,
        reason: String? = nil,
        strategy: MultiPhotoCaptureStrategy? = nil,
        resolution: MultiPhotoResolutionConfiguration? = nil
    ) {
        self.kind = kind
        self.phases = phases
        self.isExactSimultaneous = isExactSimultaneous
        self.reason = reason
        self.strategy = strategy
        self.resolution = resolution
    }
}

public enum MultiPhotoFallback: String, Codable, Sendable {
    case rearThreeThenFront
}

/// Produces a capability-qualified capture plan without opening an
/// AVCapture session.  On an iPhone 14 Pro capability snapshot, the requested
/// four roles resolve to rear ultra-wide/wide/telephoto followed by front.
public struct MultiPhotoCapturePlanner: Sendable {
    private let capability: MultiCameraCapability

    public init(capability: MultiCameraCapability) {
        self.capability = capability
    }

    public func plan(for roles: [MultiCameraRole], fallback: MultiPhotoFallback = .rearThreeThenFront) -> MultiPhotoCapturePlan {
        let requested = orderedUnique(roles)
        guard requested.count == roles.count, !requested.isEmpty else {
            return MultiPhotoCapturePlan(kind: .unavailable, isExactSimultaneous: false, reason: "invalid_requested_roles")
        }

        if let ids = capability.deviceIDs(for: requested) {
            return MultiPhotoCapturePlan(
                kind: .simultaneous,
                phases: [MultiPhotoCapturePhase(roles: requested, deviceIDs: ids)],
                isExactSimultaneous: true,
                strategy: requested.count == 4 ? .fourSimultaneous : nil
            )
        }

        guard fallback == .rearThreeThenFront,
              Set(requested) == Set(MultiCameraRole.allCases),
              let rearIDs = capability.deviceIDs(for: [.backUltraWide, .backWide, .backTelephoto]),
              let frontID = capability.deviceID(for: .front) else {
            return MultiPhotoCapturePlan(kind: .unavailable, isExactSimultaneous: false, reason: "requested_roles_not_supported")
        }

        return MultiPhotoCapturePlan(
            kind: .sequential,
            phases: [
                MultiPhotoCapturePhase(roles: [.backUltraWide, .backWide, .backTelephoto], deviceIDs: rearIDs),
                MultiPhotoCapturePhase(roles: [.front], deviceIDs: [frontID])
            ],
            isExactSimultaneous: false,
            reason: "four_camera_simultaneous_set_unavailable",
            strategy: .threePlusOne
        )
    }

    private func orderedUnique(_ roles: [MultiCameraRole]) -> [MultiCameraRole] {
        MultiCameraRole.allCases.filter { roles.contains($0) }
    }
}

public struct VideoFormat: Codable, Hashable, Sendable {
    public let id: String
    public let width: Int
    public let height: Int
    public let minimumFrameRate: Double
    public let maximumFrameRate: Double
    public let supportsHDR: Bool

    public init(id: String, width: Int, height: Int, minimumFrameRate: Double, maximumFrameRate: Double, supportsHDR: Bool) {
        self.id = id
        self.width = width
        self.height = height
        self.minimumFrameRate = minimumFrameRate
        self.maximumFrameRate = maximumFrameRate
        self.supportsHDR = supportsHDR
    }
}

public struct CaptureCapability: Codable, Equatable, Sendable {
    public var lenses: [CameraLens]
    public var formats: [VideoFormat]
    public var hasFrontCamera: Bool
    public var hasBackCamera: Bool
    public var supportsDepth: Bool
    public var supportsRAW: Bool
    public var supportsLivePhoto: Bool
    public var supportsProRes: Bool
    public var supportsHDR: Bool
    public var supportsCinematic: Bool
    public var supportsSlowMotion: Bool
    public var supportsDualCapture: Bool
    public var supportsMultiPhoto: Bool
    public var supportsDualAspect: Bool
    public var supportsCreator: Bool
    public var supportsPano: Bool
    public var supportsSpatialPhoto: Bool
    public var supportsSpatialVideo: Bool
    public var supportsAudio: Bool
    public var supportsVideoStabilization: Bool

    public init(lenses: [CameraLens] = [], formats: [VideoFormat] = [], hasFrontCamera: Bool = false, hasBackCamera: Bool = false, supportsDepth: Bool = false, supportsRAW: Bool = false, supportsLivePhoto: Bool = false, supportsProRes: Bool = false, supportsHDR: Bool = false, supportsCinematic: Bool = false, supportsSlowMotion: Bool = false, supportsDualCapture: Bool = false, supportsMultiPhoto: Bool = false, supportsDualAspect: Bool = false, supportsCreator: Bool = false, supportsPano: Bool = false, supportsSpatialPhoto: Bool = false, supportsSpatialVideo: Bool = false, supportsAudio: Bool = false, supportsVideoStabilization: Bool = false) {
        self.lenses = lenses
        self.formats = formats
        self.hasFrontCamera = hasFrontCamera
        self.hasBackCamera = hasBackCamera
        self.supportsDepth = supportsDepth
        self.supportsRAW = supportsRAW
        self.supportsLivePhoto = supportsLivePhoto
        self.supportsProRes = supportsProRes
        self.supportsHDR = supportsHDR
        self.supportsCinematic = supportsCinematic
        self.supportsSlowMotion = supportsSlowMotion
        self.supportsDualCapture = supportsDualCapture
        self.supportsMultiPhoto = supportsMultiPhoto
        self.supportsDualAspect = supportsDualAspect
        self.supportsCreator = supportsCreator
        self.supportsPano = supportsPano
        self.supportsSpatialPhoto = supportsSpatialPhoto
        self.supportsSpatialVideo = supportsSpatialVideo
        self.supportsAudio = supportsAudio
        self.supportsVideoStabilization = supportsVideoStabilization
    }

    public var availableModes: [CameraMode] {
        guard hasFrontCamera || hasBackCamera else { return [] }
        // timeLapse/slowMotion are no longer selectable modes (VIDTLAP924/
        // VIDSLOW924): interval capture and 240fps are folded into video mode.
        // The enum cases and supports()/pipelines are retained for reuse.
        var result: [CameraMode] = []
        if supportsCinematic { result.append(.cinematic) }
        result.append(.video)
        // MODEORDER1031: Creator follows Video in the bottom rail.
        if supportsCreator { result.append(.creator) }
        if supportsDualCapture { result.append(.dualCapture) }
        if supportsMultiPhoto { result.append(.multiPhoto) }
        if supportsDualAspect { result.append(.dualAspect) }
        result.append(.photo)
        if supportsDepth { result.append(.portrait) }
        if supportsSpatialPhoto { result.append(.spatialPhoto) }
        // PANDEL1001: legacy pano values remain decodable but are not selectable.
        return result
    }

    public func supports(_ mode: CameraMode) -> Bool {
        switch mode {
        case .photo, .video, .timeLapse: return hasFrontCamera || hasBackCamera
        case .portrait: return supportsDepth
        case .pano: return false // PANDEL1001: removed product feature.
        case .spatialPhoto: return supportsSpatialPhoto
        case .cinematic: return supportsCinematic
        case .slowMotion: return supportsSlowMotion
        case .spatialVideo: return supportsSpatialVideo
        case .dualCapture: return supportsDualCapture
        case .multiPhoto: return supportsMultiPhoto
        case .dualAspect: return supportsDualAspect
        case .creator: return supportsCreator
        }
    }
}

public enum AspectRatio: String, Codable, CaseIterable, Sendable {
    case fourByThree = "4:3"
    case sixteenByNine = "16:9"
    case nineBySixteen = "9:16"
    case oneByOne = "1:1"
}

public enum PhotoCodec: String, Codable, CaseIterable, Sendable {
    case heif
    case jpeg
    case raw
}

public enum VideoCodec: String, Codable, CaseIterable, Sendable {
    case hevc
    case h264
    case proRes422
}

public struct CaptureSettings: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public var mode: CameraMode
    public var position: CameraPosition
    public var lensID: String?
    public var zoomFactor: Double
    public var exposureEV: Double
    public var focusPosition: Double?
    public var frameRate: Double
    public var width: Int
    public var height: Int
    public var photoCodec: PhotoCodec
    public var videoCodec: VideoCodec
    public var aspectRatio: AspectRatio
    public var hdrEnabled: Bool
    public var stabilizationEnabled: Bool
    public var includeAudio: Bool
    public var saveToPhotos: Bool
    public var backgroundCompositionEnabled: Bool

    public init(mode: CameraMode = .photo, position: CameraPosition = .back, lensID: String? = nil, zoomFactor: Double = 1, exposureEV: Double = 0, focusPosition: Double? = nil, frameRate: Double = 30, width: Int = 1920, height: Int = 1080, photoCodec: PhotoCodec = .heif, videoCodec: VideoCodec = .hevc, aspectRatio: AspectRatio = .fourByThree, hdrEnabled: Bool = true, stabilizationEnabled: Bool = true, includeAudio: Bool = true, saveToPhotos: Bool = true, backgroundCompositionEnabled: Bool = true) {
        self.schemaVersion = Self.currentSchemaVersion
        self.mode = mode
        self.position = position
        self.lensID = lensID
        self.zoomFactor = zoomFactor
        self.exposureEV = exposureEV
        self.focusPosition = focusPosition
        self.frameRate = frameRate
        self.width = width
        self.height = height
        self.photoCodec = photoCodec
        self.videoCodec = videoCodec
        self.aspectRatio = aspectRatio
        self.hdrEnabled = hdrEnabled
        self.stabilizationEnabled = stabilizationEnabled
        self.includeAudio = includeAudio
        self.saveToPhotos = saveToPhotos
        self.backgroundCompositionEnabled = backgroundCompositionEnabled
        enforceAudioPolicy()
    }

    public static let `default` = CaptureSettings()

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case mode
        case position
        case lensID
        case zoomFactor
        case exposureEV
        case focusPosition
        case frameRate
        case width
        case height
        case photoCodec
        case videoCodec
        case aspectRatio
        case hdrEnabled
        case stabilizationEnabled
        case includeAudio
        case saveToPhotos
        case backgroundCompositionEnabled
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let storedVersion = try values.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 0
        guard storedVersion <= Self.currentSchemaVersion else {
            throw CaptureSettingsMigrationError.unsupportedSchemaVersion(
                storedVersion,
                latestSupported: Self.currentSchemaVersion
            )
        }

        let defaults = Self.default
        schemaVersion = Self.currentSchemaVersion
        mode = try values.decodeIfPresent(CameraMode.self, forKey: .mode) ?? defaults.mode
        position = try values.decodeIfPresent(CameraPosition.self, forKey: .position) ?? defaults.position
        lensID = try values.decodeIfPresent(String.self, forKey: .lensID)
        zoomFactor = try values.decodeIfPresent(Double.self, forKey: .zoomFactor) ?? defaults.zoomFactor
        exposureEV = try values.decodeIfPresent(Double.self, forKey: .exposureEV) ?? defaults.exposureEV
        focusPosition = try values.decodeIfPresent(Double.self, forKey: .focusPosition)
        frameRate = try values.decodeIfPresent(Double.self, forKey: .frameRate) ?? defaults.frameRate
        width = try values.decodeIfPresent(Int.self, forKey: .width) ?? defaults.width
        height = try values.decodeIfPresent(Int.self, forKey: .height) ?? defaults.height
        photoCodec = try values.decodeIfPresent(PhotoCodec.self, forKey: .photoCodec) ?? defaults.photoCodec
        videoCodec = try values.decodeIfPresent(VideoCodec.self, forKey: .videoCodec) ?? defaults.videoCodec
        aspectRatio = try values.decodeIfPresent(AspectRatio.self, forKey: .aspectRatio) ?? defaults.aspectRatio
        hdrEnabled = try values.decodeIfPresent(Bool.self, forKey: .hdrEnabled) ?? defaults.hdrEnabled
        stabilizationEnabled = try values.decodeIfPresent(Bool.self, forKey: .stabilizationEnabled)
            ?? defaults.stabilizationEnabled
        includeAudio = try values.decodeIfPresent(Bool.self, forKey: .includeAudio) ?? defaults.includeAudio
        saveToPhotos = try values.decodeIfPresent(Bool.self, forKey: .saveToPhotos) ?? defaults.saveToPhotos
        backgroundCompositionEnabled = try values.decodeIfPresent(Bool.self, forKey: .backgroundCompositionEnabled)
            ?? defaults.backgroundCompositionEnabled
        enforceAudioPolicy()
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(Self.currentSchemaVersion, forKey: .schemaVersion)
        try values.encode(mode, forKey: .mode)
        try values.encode(position, forKey: .position)
        try values.encodeIfPresent(lensID, forKey: .lensID)
        try values.encode(zoomFactor, forKey: .zoomFactor)
        try values.encode(exposureEV, forKey: .exposureEV)
        try values.encodeIfPresent(focusPosition, forKey: .focusPosition)
        try values.encode(frameRate, forKey: .frameRate)
        try values.encode(width, forKey: .width)
        try values.encode(height, forKey: .height)
        try values.encode(photoCodec, forKey: .photoCodec)
        try values.encode(videoCodec, forKey: .videoCodec)
        try values.encode(aspectRatio, forKey: .aspectRatio)
        try values.encode(hdrEnabled, forKey: .hdrEnabled)
        try values.encode(stabilizationEnabled, forKey: .stabilizationEnabled)
        try values.encode(includeAudio, forKey: .includeAudio)
        try values.encode(saveToPhotos, forKey: .saveToPhotos)
        try values.encode(backgroundCompositionEnabled, forKey: .backgroundCompositionEnabled)
    }

    private mutating func enforceAudioPolicy() {
        includeAudio = mode.resolvedAudioInclusion(requested: includeAudio)
    }
}

public enum CaptureSettingsMigrationError: Error, Equatable, Sendable {
    case unsupportedSchemaVersion(Int, latestSupported: Int)
}

public struct CaptureClock: Codable, Equatable, Sendable {
    public let nanoseconds: Int64

    public init(nanoseconds: Int64) { self.nanoseconds = nanoseconds }
    public init(seconds: Double) { self.nanoseconds = Int64((seconds * 1_000_000_000).rounded()) }
    public var seconds: Double { Double(nanoseconds) / 1_000_000_000 }
    public func offset(to other: CaptureClock) -> Int64 { other.nanoseconds - nanoseconds }
}

public enum CaptureMediaKind: String, Codable, Sendable {
    case photo
    case video
    case audio
    case manifest
}

public struct CaptureAsset: Codable, Equatable, Sendable {
    public let id: String
    public let kind: CaptureMediaKind
    public let url: URL
    public let firstPresentationTimestamp: CaptureClock?

    public init(id: String, kind: CaptureMediaKind, url: URL, firstPresentationTimestamp: CaptureClock? = nil) {
        self.id = id
        self.kind = kind
        self.url = url
        self.firstPresentationTimestamp = firstPresentationTimestamp
    }
}

/// A photo captured for one physical role in a multi-photo take.  The
/// timestamp delta is persisted rather than inferred later so sequential
/// fallbacks remain distinguishable from a truly simultaneous shutter epoch.
public struct MultiPhotoAsset: Codable, Equatable, Sendable {
    public let id: String
    public let role: MultiCameraRole
    public let deviceID: String
    public let url: URL
    public let captureTimestamp: CaptureClock
    public let hostTimestamp: CaptureClock
    public let presentationTimestampDeltaNanoseconds: Int64
    public let hostTimestampDeltaNanoseconds: Int64
    public let orientationResolution: CameraOrientationResolution?
    /// MERGEHZ1113: what Horizon did to this picture before it was stored; `nil` (and absent from
    /// stored takes) when it was left as captured.
    public let horizonLeveling: MultiPhotoHorizonLeveling?

    /// Kept for manifests created before the two clock domains were split.
    public var timestampDeltaNanoseconds: Int64 { hostTimestampDeltaNanoseconds }

    private enum CodingKeys: String, CodingKey {
        case id, role, deviceID, url, captureTimestamp, hostTimestamp
        case presentationTimestampDeltaNanoseconds
        case hostTimestampDeltaNanoseconds
        case timestampDeltaNanoseconds
        case orientationResolution
        case horizonLeveling
    }

    public init(
        id: String,
        role: MultiCameraRole,
        deviceID: String,
        url: URL,
        captureTimestamp: CaptureClock,
        hostTimestamp: CaptureClock? = nil,
        presentationTimestampDeltaNanoseconds: Int64,
        hostTimestampDeltaNanoseconds: Int64,
        orientationResolution: CameraOrientationResolution? = nil,
        horizonLeveling: MultiPhotoHorizonLeveling? = nil
    ) {
        self.id = id
        self.role = role
        self.deviceID = deviceID
        self.url = url
        self.captureTimestamp = captureTimestamp
        self.hostTimestamp = hostTimestamp ?? captureTimestamp
        self.presentationTimestampDeltaNanoseconds = presentationTimestampDeltaNanoseconds
        self.hostTimestampDeltaNanoseconds = hostTimestampDeltaNanoseconds
        self.orientationResolution = orientationResolution
        self.horizonLeveling = horizonLeveling
    }

    /// MERGEHZ1113: the same asset with what Horizon did to its picture.
    public func withHorizonLeveling(_ leveling: MultiPhotoHorizonLeveling?) -> MultiPhotoAsset {
        MultiPhotoAsset(
            id: id, role: role, deviceID: deviceID, url: url,
            captureTimestamp: captureTimestamp, hostTimestamp: hostTimestamp,
            presentationTimestampDeltaNanoseconds: presentationTimestampDeltaNanoseconds,
            hostTimestampDeltaNanoseconds: hostTimestampDeltaNanoseconds,
            orientationResolution: orientationResolution,
            horizonLeveling: leveling
        )
    }

    public init(
        id: String,
        role: MultiCameraRole,
        deviceID: String,
        url: URL,
        captureTimestamp: CaptureClock,
        hostTimestamp: CaptureClock? = nil,
        timestampDeltaNanoseconds: Int64,
        orientationResolution: CameraOrientationResolution? = nil
    ) {
        self.init(
            id: id,
            role: role,
            deviceID: deviceID,
            url: url,
            captureTimestamp: captureTimestamp,
            hostTimestamp: hostTimestamp,
            presentationTimestampDeltaNanoseconds: timestampDeltaNanoseconds,
            hostTimestampDeltaNanoseconds: timestampDeltaNanoseconds,
            orientationResolution: orientationResolution
        )
    }

    public init(
        id: String,
        role: MultiCameraRole,
        deviceID: String,
        url: URL,
        captureTimestamp: CaptureClock,
        hostTimestamp: CaptureClock? = nil,
        commonStart: CaptureClock,
        orientationResolution: CameraOrientationResolution? = nil
    ) {
        let resolvedHostTimestamp = hostTimestamp ?? captureTimestamp
        self.init(
            id: id,
            role: role,
            deviceID: deviceID,
            url: url,
            captureTimestamp: captureTimestamp,
            hostTimestamp: resolvedHostTimestamp,
            presentationTimestampDeltaNanoseconds: commonStart.offset(to: captureTimestamp),
            hostTimestampDeltaNanoseconds: commonStart.offset(to: resolvedHostTimestamp),
            orientationResolution: orientationResolution
        )
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        role = try values.decode(MultiCameraRole.self, forKey: .role)
        deviceID = try values.decode(String.self, forKey: .deviceID)
        url = try values.decode(URL.self, forKey: .url)
        captureTimestamp = try values.decode(CaptureClock.self, forKey: .captureTimestamp)
        hostTimestamp = try values.decodeIfPresent(CaptureClock.self, forKey: .hostTimestamp)
            ?? captureTimestamp
        let legacyDelta = try values.decodeIfPresent(Int64.self, forKey: .timestampDeltaNanoseconds)
        presentationTimestampDeltaNanoseconds = try values.decodeIfPresent(
            Int64.self,
            forKey: .presentationTimestampDeltaNanoseconds
        ) ?? legacyDelta ?? 0
        hostTimestampDeltaNanoseconds = try values.decodeIfPresent(
            Int64.self,
            forKey: .hostTimestampDeltaNanoseconds
        ) ?? legacyDelta ?? 0
        orientationResolution = try values.decodeIfPresent(
            CameraOrientationResolution.self,
            forKey: .orientationResolution
        )
        horizonLeveling = try values.decodeIfPresent(MultiPhotoHorizonLeveling.self, forKey: .horizonLeveling)
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(role, forKey: .role)
        try values.encode(deviceID, forKey: .deviceID)
        try values.encode(url, forKey: .url)
        try values.encode(captureTimestamp, forKey: .captureTimestamp)
        try values.encode(hostTimestamp, forKey: .hostTimestamp)
        try values.encode(
            presentationTimestampDeltaNanoseconds,
            forKey: .presentationTimestampDeltaNanoseconds
        )
        try values.encode(hostTimestampDeltaNanoseconds, forKey: .hostTimestampDeltaNanoseconds)
        try values.encode(hostTimestampDeltaNanoseconds, forKey: .timestampDeltaNanoseconds)
        try values.encodeIfPresent(orientationResolution, forKey: .orientationResolution)
        try values.encodeIfPresent(horizonLeveling, forKey: .horizonLeveling)
    }
}

/// Codable manifest for a multi-camera photo take.  A sequential 3+1 plan is
/// represented by one take ID with per-asset timestamps and deltas.
public struct MultiPhotoTake: Codable, Equatable, Sendable {
    public let takeID: String
    public let plan: MultiPhotoCapturePlan
    public let commonStart: CaptureClock
    public let assets: [MultiPhotoAsset]
    /// AUDIT1113 (A4): lenses that were requested but delivered no photo (stage "capture"), with the
    /// reason. The take is saved with the lenses in `assets`. Empty (and absent from stored takes
    /// written before AUDIT1113) when every lens was captured.
    public let captureFailures: [MultiPhotoManifestError]

    private enum CodingKeys: String, CodingKey {
        case takeID, plan, commonStart, assets, captureFailures
    }

    public init(
        takeID: String,
        plan: MultiPhotoCapturePlan,
        commonStart: CaptureClock,
        assets: [MultiPhotoAsset] = [],
        captureFailures: [MultiPhotoManifestError] = []
    ) {
        self.takeID = takeID
        self.plan = plan
        self.commonStart = commonStart
        self.assets = assets
        self.captureFailures = captureFailures
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        takeID = try container.decode(String.self, forKey: .takeID)
        plan = try container.decode(MultiPhotoCapturePlan.self, forKey: .plan)
        commonStart = try container.decode(CaptureClock.self, forKey: .commonStart)
        assets = try container.decode([MultiPhotoAsset].self, forKey: .assets)
        captureFailures = try container.decodeIfPresent([MultiPhotoManifestError].self, forKey: .captureFailures) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(takeID, forKey: .takeID)
        try container.encode(plan, forKey: .plan)
        try container.encode(commonStart, forKey: .commonStart)
        try container.encode(assets, forKey: .assets)
        if !captureFailures.isEmpty { try container.encode(captureFailures, forKey: .captureFailures) }
    }

    /// AUDIT1113: the requested lenses with no photo in this take.
    public var missingRoles: [MultiCameraRole] { captureFailures.map(\.role) }

    public func asset(withID id: String) -> MultiPhotoAsset? {
        assets.first(where: { $0.id == id })
    }
}

public typealias MultiPhotoManifest = MultiPhotoTake

public enum AudioStemRole: String, Codable, Sendable {
    case frontCamera
    case backCamera
    case unused
    case aggregate
}

public struct AudioStemDescriptor: Codable, Equatable, Sendable {
    public let id: String
    public let role: AudioStemRole
    public let inputPortID: String?
    public let assetID: String

    public init(id: String, role: AudioStemRole, inputPortID: String? = nil, assetID: String) {
        self.id = id
        self.role = role
        self.inputPortID = inputPortID
        self.assetID = assetID
    }
}

public enum CaptureStreamKind: String, Codable, Sendable {
    case video
    case audio
}

public struct StreamTiming: Codable, Equatable, Sendable {
    public let streamID: String
    public let kind: CaptureStreamKind
    public let firstPresentationTimestamp: CaptureClock
    public let sampleCount: Int

    public init(streamID: String, kind: CaptureStreamKind, firstPresentationTimestamp: CaptureClock, sampleCount: Int) {
        self.streamID = streamID
        self.kind = kind
        self.firstPresentationTimestamp = firstPresentationTimestamp
        self.sampleCount = sampleCount
    }
}

public struct SyncManifest: Codable, Equatable, Sendable {
    public let captureID: String
    public let commonStart: CaptureClock
    public let streams: [StreamTiming]

    public init(captureID: String, commonStart: CaptureClock, streams: [StreamTiming]) {
        self.captureID = captureID
        self.commonStart = commonStart
        self.streams = streams
    }

    public func offset(of streamID: String) -> Int64? {
        guard let stream = streams.first(where: { $0.streamID == streamID }) else { return nil }
        return stream.firstPresentationTimestamp.offset(to: commonStart)
    }
}

public struct CaptureSetManifest: Codable, Equatable, Sendable {
    public let captureID: String
    public let assets: [CaptureAsset]
    public let audioStems: [AudioStemDescriptor]
    public let synchronization: SyncManifest

    public init(captureID: String, assets: [CaptureAsset], audioStems: [AudioStemDescriptor], synchronization: SyncManifest) {
        self.captureID = captureID
        self.assets = assets
        self.audioStems = audioStems
        self.synchronization = synchronization
    }
}

public enum DiagnosticSeverity: String, Codable, Sendable {
    case debug
    case info
    case warning
    case error
}

public struct DiagnosticEvent: Codable, Equatable, Sendable {
    public let id: String
    public let timestamp: CaptureClock
    public let severity: DiagnosticSeverity
    public let name: String
    public let fields: [String: String]

    public init(id: String = UUID().uuidString, timestamp: CaptureClock, severity: DiagnosticSeverity, name: String, fields: [String: String] = [:]) {
        self.id = id
        self.timestamp = timestamp
        self.severity = severity
        self.name = name
        self.fields = fields
    }
}

public struct CaptureResult: Codable, Equatable, Sendable {
    public let id: String
    public let mode: CameraMode
    public let assets: [CaptureAsset]
    public let metadata: [String: String]
    public let setManifest: CaptureSetManifest?

    public init(id: String = UUID().uuidString, mode: CameraMode, assets: [CaptureAsset], metadata: [String: String] = [:], setManifest: CaptureSetManifest? = nil) {
        self.id = id
        self.mode = mode
        self.assets = assets
        self.metadata = metadata
        self.setManifest = setManifest
    }
}
