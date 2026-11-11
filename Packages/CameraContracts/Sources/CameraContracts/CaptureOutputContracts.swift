import Foundation

public enum CaptureOutputStoragePolicy: String, Codable, CaseIterable, Sendable {
    case processedOnly
    case originalAndProcessed
}

public enum CaptureDerivedOutputKind: String, Codable, CaseIterable, Sendable {
    case pip
    case hud
    case titledVideo
    case gpsHUD
}

public struct CaptureFormatDescriptor: Codable, Equatable, Sendable {
    public let width: Int
    public let height: Int
    public let frameRate: Double
    public let codec: String
    public let colorSpace: String?

    public init(
        width: Int,
        height: Int,
        frameRate: Double,
        codec: String,
        colorSpace: String? = nil
    ) {
        self.width = max(0, width)
        self.height = max(0, height)
        self.frameRate = frameRate.isFinite ? max(0, frameRate) : 0
        self.codec = codec
        self.colorSpace = colorSpace
    }
}

public struct DualRecordingConfiguration: Codable, Equatable, Sendable {
    public let front: CaptureFormatDescriptor?
    public let back: CaptureFormatDescriptor?
    public let audio: AudioMixProfile
    public let storagePolicy: CaptureOutputStoragePolicy

    public init(
        front: CaptureFormatDescriptor? = nil,
        back: CaptureFormatDescriptor? = nil,
        audio: AudioMixProfile = .default,
        storagePolicy: CaptureOutputStoragePolicy = .processedOnly
    ) {
        self.front = front
        self.back = back
        self.audio = audio
        self.storagePolicy = storagePolicy
    }
}

public struct CaptureDerivedOutputRequest: Codable, Equatable, Sendable {
    public let sourceCaptureID: String
    public let kind: CaptureDerivedOutputKind
    public let mainRole: MultiCameraRole?
    public let subRole: MultiCameraRole?
    public let frame: MultiPhotoNormalizedRect?
    public let mask: MultiPhotoFrameMask?
    public let lutIdentifier: String?
    public let lutIntensity: Double

    public init(
        sourceCaptureID: String,
        kind: CaptureDerivedOutputKind,
        mainRole: MultiCameraRole? = nil,
        subRole: MultiCameraRole? = nil,
        frame: MultiPhotoNormalizedRect? = nil,
        mask: MultiPhotoFrameMask? = nil,
        lutIdentifier: String? = nil,
        lutIntensity: Double = 1
    ) {
        self.sourceCaptureID = sourceCaptureID
        self.kind = kind
        self.mainRole = mainRole
        self.subRole = subRole
        self.frame = frame
        self.mask = mask
        self.lutIdentifier = lutIdentifier
        self.lutIntensity = min(max(lutIntensity.isFinite ? lutIntensity : 0, 0), 1)
    }
}

public struct AudioMixProfile: Codable, Equatable, Sendable {
    public let assignedRouteIDs: [String]
    public let finalMixRouteIDs: [String]
    public let savePerRouteWAV: Bool
    public let preserveAllSpeech: Bool

    public static let `default` = AudioMixProfile()

    public init(
        assignedRouteIDs: [String] = [],
        finalMixRouteIDs: [String] = [],
        savePerRouteWAV: Bool = false,
        preserveAllSpeech: Bool = true
    ) {
        self.assignedRouteIDs = Self.uniqueNonEmpty(assignedRouteIDs)
        self.finalMixRouteIDs = Self.uniqueNonEmpty(finalMixRouteIDs)
        self.savePerRouteWAV = savePerRouteWAV
        self.preserveAllSpeech = preserveAllSpeech
    }

    private static func uniqueNonEmpty(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

public struct AudioSyncSnapshot: Codable, Equatable, Sendable {
    public let epochID: String
    public let sampleRate: Double
    public let channelCount: Int
    public let firstSamplePTS: CaptureClock
    public let firstHostTime: CaptureClock
    public let offsetNanoseconds: Int64
    public let generation: UInt64

    public init(
        epochID: String,
        sampleRate: Double,
        channelCount: Int,
        firstSamplePTS: CaptureClock,
        firstHostTime: CaptureClock,
        offsetNanoseconds: Int64 = 0,
        generation: UInt64 = 0
    ) {
        self.epochID = epochID
        self.sampleRate = sampleRate.isFinite ? max(0, sampleRate) : 0
        self.channelCount = max(0, channelCount)
        self.firstSamplePTS = firstSamplePTS
        self.firstHostTime = firstHostTime
        self.offsetNanoseconds = offsetNanoseconds
        self.generation = generation
    }
}

public enum HUDWidgetMediaKind: String, Codable, CaseIterable, Sendable {
    case image
    case gif
    case loopingVideo
}

public struct HUDWidgetAsset: Codable, Equatable, Sendable {
    public let id: String
    public let mediaKind: HUDWidgetMediaKind
    public let assetReference: String
    public let previewOnly: Bool
    public let frameRate: Double?
    public let frame: MultiPhotoNormalizedRect
    public let opacity: Double
    public let zIndex: Int

    public init(
        id: String,
        mediaKind: HUDWidgetMediaKind,
        assetReference: String,
        previewOnly: Bool = true,
        frameRate: Double? = nil,
        frame: MultiPhotoNormalizedRect = .init(x: 0, y: 0, width: 1, height: 1),
        opacity: Double = 1,
        zIndex: Int = 0
    ) {
        self.id = id
        self.mediaKind = mediaKind
        self.assetReference = assetReference
        self.previewOnly = previewOnly
        if let frameRate, frameRate.isFinite, frameRate >= 0 {
            self.frameRate = frameRate
        } else {
            self.frameRate = nil
        }
        self.frame = frame
        self.opacity = min(max(opacity.isFinite ? opacity : 0, 0), 1)
        self.zIndex = zIndex
    }
}

public enum ActionCameraStabilization: String, Codable, CaseIterable, Sendable {
    case off
    case standard
    case cinematic
    case auto
}

public struct ActionCameraProfile: Codable, Equatable, Sendable {
    public let stabilization: ActionCameraStabilization
    public let horizonLock: Bool
    public let fixedFocus: Bool
    public let exposureLock: Bool
    public let fieldOfViewCrop: Double

    public init(
        stabilization: ActionCameraStabilization = .auto,
        horizonLock: Bool = false,
        fixedFocus: Bool = false,
        exposureLock: Bool = false,
        fieldOfViewCrop: Double = 1
    ) {
        self.stabilization = stabilization
        self.horizonLock = horizonLock
        self.fixedFocus = fixedFocus
        self.exposureLock = exposureLock
        self.fieldOfViewCrop = min(max(fieldOfViewCrop.isFinite ? fieldOfViewCrop : 1, 0.1), 1)
    }
}

public enum PromptTextEncoding: String, Codable, CaseIterable, Sendable {
    case utf8
    case utf16
}

public struct PromptDocument: Codable, Equatable, Sendable {
    public static let maximumByteCount = 1_048_576

    public let fileName: String
    public let text: String
    public let encoding: PromptTextEncoding
    public let byteCount: Int

    public init(
        fileName: String,
        text: String,
        encoding: PromptTextEncoding = .utf8
    ) {
        self.fileName = fileName
        self.text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        self.encoding = encoding
        self.byteCount = switch encoding {
        case .utf8: self.text.data(using: .utf8)?.count ?? 0
        case .utf16: self.text.data(using: .utf16)?.count ?? 0
        }
    }

    public var isWithinLimit: Bool { byteCount <= Self.maximumByteCount }
}

public struct OverlayNormalizedPoint: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = min(max(x.isFinite ? x : 0, 0), 1)
        self.y = min(max(y.isFinite ? y : 0, 0), 1)
    }
}

public enum OverlayVectorPathKind: String, Codable, CaseIterable, Sendable {
    case freehand
    case line
    case cubicBezier
    /// OVLDRAW1027: a closed smooth curve through its points. Four points evenly spaced on a
    /// circle render an exact circle, so a circle is stored and edited as four points.
    case smoothClosed
}

public struct OverlayVectorColor: Codable, Equatable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = Self.clamp(red)
        self.green = Self.clamp(green)
        self.blue = Self.clamp(blue)
        self.alpha = Self.clamp(alpha)
    }

    public static let pathYellow = OverlayVectorColor(red: 1, green: 1, blue: 0, alpha: 0.88)
    public static let white = OverlayVectorColor(red: 1, green: 1, blue: 1)
    public static let red = OverlayVectorColor(red: 1, green: 0.18, blue: 0.14)
    public static let green = OverlayVectorColor(red: 0.20, green: 0.92, blue: 0.35)
    public static let cyan = OverlayVectorColor(red: 0.16, green: 0.86, blue: 1)
    public static let blue = OverlayVectorColor(red: 0.18, green: 0.45, blue: 1)

    private static func clamp(_ value: Double) -> Double {
        min(max(value.isFinite ? value : 0, 0), 1)
    }
}

public struct OverlayVectorPath: Codable, Equatable, Sendable {
    public let points: [OverlayNormalizedPoint]
    public let closed: Bool
    public let lineWidth: Double
    public let kind: OverlayVectorPathKind
    public let strokeColor: OverlayVectorColor
    public let dashPattern: [Double]

    public init(
        points: [OverlayNormalizedPoint],
        closed: Bool = false,
        lineWidth: Double = 1,
        kind: OverlayVectorPathKind = .freehand,
        strokeColor: OverlayVectorColor = .pathYellow,
        dashPattern: [Double] = []
    ) {
        self.points = points
        self.closed = closed
        self.lineWidth = min(max(lineWidth.isFinite ? lineWidth : 1, 0), 100)
        self.kind = kind
        self.strokeColor = strokeColor
        self.dashPattern = dashPattern.compactMap { value in
            guard value.isFinite, value > 0 else { return nil }
            return min(value, 100)
        }
    }

    public var isRenderable: Bool {
        switch kind {
        case .freehand, .line:
            points.count >= 2
        case .cubicBezier:
            points.count >= 4
        case .smoothClosed:
            points.count >= 3
        }
    }

    private enum CodingKeys: String, CodingKey {
        case points
        case closed
        case lineWidth
        case kind
        case strokeColor
        case dashPattern
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            points: try container.decode([OverlayNormalizedPoint].self, forKey: .points),
            closed: try container.decodeIfPresent(Bool.self, forKey: .closed) ?? false,
            lineWidth: try container.decodeIfPresent(Double.self, forKey: .lineWidth) ?? 1,
            kind: try container.decodeIfPresent(OverlayVectorPathKind.self, forKey: .kind) ?? .freehand,
            strokeColor: try container.decodeIfPresent(OverlayVectorColor.self, forKey: .strokeColor) ?? .pathYellow,
            dashPattern: try container.decodeIfPresent([Double].self, forKey: .dashPattern) ?? []
        )
    }
}

public struct OverlayVectorDocument: Codable, Equatable, Sendable {
    public let paths: [OverlayVectorPath]
    public let version: Int
    /// OVLPROP1112: width over height of the frame the paths were drawn in. Nil for overlays saved before it was
    /// recorded.
    public let aspectRatio: Double?

    public init(paths: [OverlayVectorPath] = [], version: Int = 1, aspectRatio: Double? = nil) {
        self.paths = paths
        self.version = max(1, version)
        self.aspectRatio = aspectRatio.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }

    public var isEmpty: Bool {
        !paths.contains(where: \.isRenderable)
    }
}

public struct CaptureMetadataSnapshot: Codable, Equatable, Sendable {
    public let capturedAt: Date
    public let manufacturer: String
    public let publicModel: String
    public let operatingSystem: String
    public let lensRole: MultiCameraRole?
    public let width: Int?
    public let height: Int?
    public let frameRate: Double?
    public let codec: String?
    public let colorSpace: String?
    public let orientation: CameraOutputOrientation
    public let locationAvailable: Bool
    public let locationAccuracyMeters: Double?

    public init(
        capturedAt: Date = Date(),
        manufacturer: String,
        publicModel: String,
        operatingSystem: String,
        lensRole: MultiCameraRole? = nil,
        width: Int? = nil,
        height: Int? = nil,
        frameRate: Double? = nil,
        codec: String? = nil,
        colorSpace: String? = nil,
        orientation: CameraOutputOrientation = .automatic,
        locationAvailable: Bool = false,
        locationAccuracyMeters: Double? = nil
    ) {
        self.capturedAt = capturedAt
        self.manufacturer = manufacturer
        self.publicModel = publicModel
        self.operatingSystem = operatingSystem
        self.lensRole = lensRole
        self.width = width.map { max(0, $0) }
        self.height = height.map { max(0, $0) }
        if let frameRate, frameRate.isFinite, frameRate >= 0 {
            self.frameRate = frameRate
        } else {
            self.frameRate = nil
        }
        self.codec = codec
        self.colorSpace = colorSpace
        self.orientation = orientation
        self.locationAvailable = locationAvailable
        if let locationAccuracyMeters,
           locationAccuracyMeters.isFinite,
           locationAccuracyMeters >= 0 {
            self.locationAccuracyMeters = locationAccuracyMeters
        } else {
            self.locationAccuracyMeters = nil
        }
    }
}

public enum PIPTransitionEasing: String, Codable, CaseIterable, Sendable {
    case linear
    case easeInOut
}

public struct PIPTransitionProfile: Codable, Equatable, Sendable {
    public let featherRadius: Double
    public let dissolveDurationSeconds: Double
    public let easing: PIPTransitionEasing
    public let mask: MultiPhotoFrameMask

    public init(
        featherRadius: Double = 0,
        dissolveDurationSeconds: Double = 0.2,
        easing: PIPTransitionEasing = .easeInOut,
        mask: MultiPhotoFrameMask = .rounded
    ) {
        self.featherRadius = min(max(featherRadius.isFinite ? featherRadius : 0, 0), 1)
        self.dissolveDurationSeconds = min(max(dissolveDurationSeconds.isFinite ? dissolveDurationSeconds : 0, 0), 10)
        self.easing = easing
        self.mask = mask
    }
}

public struct LUTCatalogEntry: Codable, Equatable, Sendable {
    public let identifier: String
    public let name: String
    public let source: String
    public let license: String?
    public let colorSpace: String?
    public let sha256: String?

    public init(
        identifier: String,
        name: String,
        source: String,
        license: String? = nil,
        colorSpace: String? = nil,
        sha256: String? = nil
    ) {
        self.identifier = identifier
        self.name = name
        self.source = source
        self.license = license
        self.colorSpace = colorSpace
        self.sha256 = sha256
    }
}

public struct LUTCatalog: Codable, Equatable, Sendable {
    public let version: String
    public let entries: [LUTCatalogEntry]

    public init(version: String = "1", entries: [LUTCatalogEntry] = []) {
        self.version = version
        var seen = Set<String>()
        self.entries = entries.filter { !$0.identifier.isEmpty && seen.insert($0.identifier).inserted }
    }

    public func entry(for identifier: String) -> LUTCatalogEntry? {
        entries.first { $0.identifier == identifier }
    }
}
