import Foundation

public enum CameraMode: String, CaseIterable, Codable, Sendable {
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
    case dualAspect
    case creator

    public var recordsVideo: Bool {
        switch self {
        case .video, .cinematic, .slowMotion, .timeLapse, .spatialVideo, .dualCapture, .dualAspect, .creator:
            return true
        case .photo, .portrait, .pano, .spatialPhoto:
            return false
        }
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
    public var supportsDualAspect: Bool
    public var supportsCreator: Bool
    public var supportsPano: Bool
    public var supportsSpatialPhoto: Bool
    public var supportsSpatialVideo: Bool
    public var supportsAudio: Bool
    public var supportsVideoStabilization: Bool

    public init(lenses: [CameraLens] = [], formats: [VideoFormat] = [], hasFrontCamera: Bool = false, hasBackCamera: Bool = false, supportsDepth: Bool = false, supportsRAW: Bool = false, supportsLivePhoto: Bool = false, supportsProRes: Bool = false, supportsHDR: Bool = false, supportsCinematic: Bool = false, supportsSlowMotion: Bool = false, supportsDualCapture: Bool = false, supportsDualAspect: Bool = false, supportsCreator: Bool = false, supportsPano: Bool = false, supportsSpatialPhoto: Bool = false, supportsSpatialVideo: Bool = false, supportsAudio: Bool = false, supportsVideoStabilization: Bool = false) {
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
        var result: [CameraMode] = [.timeLapse]
        if supportsSlowMotion { result.append(.slowMotion) }
        if supportsCinematic { result.append(.cinematic) }
        result.append(.video)
        if supportsDualCapture { result.append(.dualCapture) }
        if supportsDualAspect { result.append(.dualAspect) }
        if supportsCreator { result.append(.creator) }
        result.append(.photo)
        if supportsDepth { result.append(.portrait) }
        if supportsSpatialPhoto { result.append(.spatialPhoto) }
        if supportsSpatialVideo { result.append(.spatialVideo) }
        if supportsPano { result.append(.pano) }
        return result
    }

    public func supports(_ mode: CameraMode) -> Bool {
        switch mode {
        case .photo, .video, .timeLapse: return hasFrontCamera || hasBackCamera
        case .portrait: return supportsDepth
        case .pano: return supportsPano
        case .spatialPhoto: return supportsSpatialPhoto
        case .cinematic: return supportsCinematic
        case .slowMotion: return supportsSlowMotion
        case .spatialVideo: return supportsSpatialVideo
        case .dualCapture: return supportsDualCapture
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

    public init(mode: CameraMode = .photo, position: CameraPosition = .back, lensID: String? = nil, zoomFactor: Double = 1, exposureEV: Double = 0, focusPosition: Double? = nil, frameRate: Double = 30, width: Int = 1920, height: Int = 1080, photoCodec: PhotoCodec = .heif, videoCodec: VideoCodec = .hevc, aspectRatio: AspectRatio = .fourByThree, hdrEnabled: Bool = true, stabilizationEnabled: Bool = true, includeAudio: Bool = true, saveToPhotos: Bool = true) {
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
    }

    public static let `default` = CaptureSettings()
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
