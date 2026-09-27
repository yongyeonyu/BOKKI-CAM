@preconcurrency import AVFoundation
import CameraContracts
import CameraCore
import CoreGraphics
import CoreMedia
import Foundation
import MultiCameraModes
import MultiCameraRuntime

public struct MultiCameraSessionResourceCostSnapshot: Equatable, Sendable {
    public let hardwareCost: Float
    public let systemPressureCost: Float

    public init(hardwareCost: Float, systemPressureCost: Float) {
        self.hardwareCost = hardwareCost
        self.systemPressureCost = systemPressureCost
    }
}

public struct MultiCameraCaptureResolution: RawRepresentable, Codable, Hashable, Sendable {
    public let width: Int
    public let height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    public init?(rawValue: String) {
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

    public init(from decoder: Decoder) throws {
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

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public static let automatic = Self(width: 0, height: 0)
    public static let hd720 = Self(width: 1_280, height: 720)
    public static let hd1080 = Self(width: 1_920, height: 1_080)
    public static let uhd4K = Self(width: 3_840, height: 2_160)

    public var rawValue: String {
        isAutomatic ? "automatic" : "\(width)x\(height)"
    }

    public var isAutomatic: Bool { width == 0 || height == 0 }
    public var pixelCount: Int { width * height }
    public var atLeastHD1080: Bool {
        isAutomatic || (max(width, height) >= 1_920 && min(width, height) >= 1_080)
    }

    public static func sortedUnique<S: Sequence>(_ resolutions: S) -> [Self]
    where S.Element == Self {
        Set(resolutions.filter { !$0.isAutomatic }).sorted {
            if $0.pixelCount != $1.pixelCount { return $0.pixelCount < $1.pixelCount }
            if $0.width != $1.width { return $0.width < $1.width }
            return $0.height < $1.height
        }
    }
}

public enum MultiCameraCaptureCodec: String, Codable, CaseIterable, Hashable, Sendable {
    case h264
    case hevc
    case proRes422
    case av1Experimental

    public var avCodec: AVVideoCodecType {
        switch self {
        case .h264: .h264
        case .hevc, .av1Experimental: .hevc
        case .proRes422: .proRes422
        }
    }
}

public enum MultiCameraPreviewProcessingMode: String, Codable, CaseIterable, Hashable, Sendable {
    case hardwareOnly
    case softwareAndHardware
}

public struct MultiCameraCaptureConfiguration: Codable, Hashable, Sendable {
    public let resolution: MultiCameraCaptureResolution
    public let frameRate: Double
    public let mainPane: DualCaptureCameraSide
    public let frontResolution: MultiCameraCaptureResolution?
    public let frontFrameRate: Double?
    public let backResolution: MultiCameraCaptureResolution?
    public let backFrameRate: Double?
    public let codec: MultiCameraCaptureCodec
    public let hdrEnabled: Bool
    public let performancePolicy: VideoPerformancePolicy
    public let encodingQuality: VideoEncodingQualityFloor
    public let encoderTopology: DualEncoderTopology
    public let processingMode: MultiCameraPreviewProcessingMode

    private enum CodingKeys: String, CodingKey {
        case resolution, frameRate, mainPane, frontResolution, frontFrameRate
        case backResolution, backFrameRate, codec, hdrEnabled, performancePolicy
        case encodingQuality, encoderTopology, processingMode
    }

    public init(
        resolution: MultiCameraCaptureResolution,
        frameRate: Double,
        frontResolution: MultiCameraCaptureResolution? = nil,
        frontFrameRate: Double? = nil,
        backResolution: MultiCameraCaptureResolution? = nil,
        backFrameRate: Double? = nil,
        codec: MultiCameraCaptureCodec,
        hdrEnabled: Bool = false,
        performancePolicy: VideoPerformancePolicy = .automatic,
        encodingQuality: VideoEncodingQualityFloor = .high,
        encoderTopology: DualEncoderTopology = .automatic,
        processingMode: MultiCameraPreviewProcessingMode = .hardwareOnly,
        mainPane: DualCaptureCameraSide = .back
    ) {
        self.resolution = resolution
        self.frameRate = frameRate
        self.mainPane = mainPane
        self.frontResolution = frontResolution
        self.frontFrameRate = frontFrameRate
        self.backResolution = backResolution
        self.backFrameRate = backFrameRate
        self.codec = codec
        self.hdrEnabled = hdrEnabled
        self.performancePolicy = performancePolicy
        self.encodingQuality = encodingQuality
        self.encoderTopology = encoderTopology
        self.processingMode = processingMode
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            resolution: try values.decode(MultiCameraCaptureResolution.self, forKey: .resolution),
            frameRate: try values.decode(Double.self, forKey: .frameRate),
            frontResolution: try values.decodeIfPresent(MultiCameraCaptureResolution.self, forKey: .frontResolution),
            frontFrameRate: try values.decodeIfPresent(Double.self, forKey: .frontFrameRate),
            backResolution: try values.decodeIfPresent(MultiCameraCaptureResolution.self, forKey: .backResolution),
            backFrameRate: try values.decodeIfPresent(Double.self, forKey: .backFrameRate),
            codec: try values.decode(MultiCameraCaptureCodec.self, forKey: .codec),
            hdrEnabled: try values.decode(Bool.self, forKey: .hdrEnabled),
            performancePolicy: try values.decode(VideoPerformancePolicy.self, forKey: .performancePolicy),
            encodingQuality: try values.decode(VideoEncodingQualityFloor.self, forKey: .encodingQuality),
            encoderTopology: try values.decode(DualEncoderTopology.self, forKey: .encoderTopology),
            processingMode: try values.decodeIfPresent(
                MultiCameraPreviewProcessingMode.self,
                forKey: .processingMode
            ) ?? .hardwareOnly,
            mainPane: try values.decodeIfPresent(DualCaptureCameraSide.self, forKey: .mainPane) ?? .back
        )
    }

    public func resolution(for side: DualCaptureCameraSide) -> MultiCameraCaptureResolution {
        switch side {
        case .front: frontResolution ?? resolution
        case .back: backResolution ?? resolution
        }
    }

    public func frameRate(for side: DualCaptureCameraSide) -> Double {
        switch side {
        case .front: frontFrameRate ?? frameRate
        case .back: backFrameRate ?? frameRate
        }
    }

    public static let default1080p30 = Self(
        resolution: .hd1080,
        frameRate: 30,
        codec: .hevc
    )
}

public struct MultiCameraVideoOption: Hashable, Sendable {
    public let resolution: MultiCameraCaptureResolution
    public let frameRate: Double
    public let width: Int
    public let height: Int

    public init(resolution: MultiCameraCaptureResolution, frameRate: Double, width: Int, height: Int) {
        self.resolution = resolution
        self.frameRate = frameRate
        self.width = width
        self.height = height
    }
}

public struct MultiCameraVideoOptionsSnapshot: Equatable, Sendable {
    public let common: [MultiCameraVideoOption]
    public let front: [MultiCameraVideoOption]
    public let back: [MultiCameraVideoOption]

    init(
        common: [MultiCameraVideoOption],
        front: [MultiCameraVideoOption],
        back: [MultiCameraVideoOption]
    ) {
        self.common = common
        self.front = front
        self.back = back
    }
}

public struct MultiCameraAppliedConfiguration: Codable, Equatable, Sendable {
    public let requested: MultiCameraCaptureConfiguration
    public let applied: MultiCameraCaptureConfiguration
    public let frontWidth: Int
    public let frontHeight: Int
    public let backWidth: Int
    public let backHeight: Int
    public let didFallback: Bool
    public let frontFormatID: String?
    public let backFormatID: String?
    public let frontFrameRate: Double?
    public let backFrameRate: Double?
    public let fallbackReasons: [String]

    public var fallbackReason: String? { fallbackReasons.first }

    public var hasRequestedFormatMismatch: Bool {
        [DualCaptureCameraSide.front, .back].contains { side in
            let resolution = requested.resolution(for: side)
            return (!resolution.isAutomatic && resolution != applied.resolution(for: side))
                || abs(requested.frameRate(for: side) - applied.frameRate(for: side)) > 0.1
        }
    }

    public init(
        requested: MultiCameraCaptureConfiguration,
        applied: MultiCameraCaptureConfiguration,
        frontWidth: Int,
        frontHeight: Int,
        backWidth: Int,
        backHeight: Int,
        didFallback: Bool,
        frontFormatID: String? = nil,
        backFormatID: String? = nil,
        frontFrameRate: Double? = nil,
        backFrameRate: Double? = nil,
        fallbackReasons: [String] = []
    ) {
        self.requested = requested
        self.applied = applied
        self.frontWidth = frontWidth
        self.frontHeight = frontHeight
        self.backWidth = backWidth
        self.backHeight = backHeight
        self.didFallback = didFallback
        self.frontFormatID = frontFormatID
        self.backFormatID = backFormatID
        self.frontFrameRate = frontFrameRate
        self.backFrameRate = backFrameRate
        self.fallbackReasons = fallbackReasons
    }

    public func captureContract(
        assignedAudioRouteIDs: [String],
        finalMixRouteIDs: [String] = [],
        savesPerRouteWAV: Bool,
        storagePolicy: CaptureOutputStoragePolicy
    ) -> DualRecordingConfiguration {
        let colorSpace = applied.hdrEnabled ? "ITU-R BT.2020 HLG" : nil
        return DualRecordingConfiguration(
            front: CaptureFormatDescriptor(
                width: frontWidth,
                height: frontHeight,
                frameRate: frontFrameRate ?? applied.frameRate(for: .front),
                codec: applied.codec.rawValue,
                colorSpace: colorSpace
            ),
            back: CaptureFormatDescriptor(
                width: backWidth,
                height: backHeight,
                frameRate: backFrameRate ?? applied.frameRate(for: .back),
                codec: applied.codec.rawValue,
                colorSpace: colorSpace
            ),
            audio: AudioMixProfile(
                assignedRouteIDs: assignedAudioRouteIDs,
                finalMixRouteIDs: finalMixRouteIDs,
                savePerRouteWAV: savesPerRouteWAV,
                preserveAllSpeech: true
            ),
            storagePolicy: storagePolicy
        )
    }
}

public struct MultiCameraStreamCapability: Codable, Equatable, Sendable {
    public let deviceID: String
    public let deviceName: String
    public let position: DualCaptureCameraSide
    public let formats: [SensorVideoFormat]
    public let activeFormatID: String?
    public let activeWidth: Int?
    public let activeHeight: Int?
    public let activeMinimumFrameRate: Double?
    public let activeMaximumFrameRate: Double?

    public var supportsMultiCam: Bool { formats.contains { $0.supportsMultiCam } }

    public init(
        deviceID: String,
        deviceName: String,
        position: DualCaptureCameraSide,
        formats: [SensorVideoFormat],
        activeFormatID: String?,
        activeWidth: Int?,
        activeHeight: Int?,
        activeMinimumFrameRate: Double?,
        activeMaximumFrameRate: Double?
    ) {
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.position = position
        self.formats = formats
        self.activeFormatID = activeFormatID
        self.activeWidth = activeWidth
        self.activeHeight = activeHeight
        self.activeMinimumFrameRate = activeMinimumFrameRate
        self.activeMaximumFrameRate = activeMaximumFrameRate
    }
}

public struct MultiCameraCapabilityReport: Codable, Equatable, Sendable {
    public let isSupported: Bool
    public let frontCameraID: String?
    public let backCameraID: String?
    public let frontCameraName: String?
    public let backCameraName: String?
    public let supportsAudio: Bool
    public let supportsIndependentVideoOutputs: Bool
    public let hardwareCost: Float?
    public let systemPressureCost: Float?
    public let reason: String?
    public let frontVideoCapability: MultiCameraStreamCapability?
    public let backVideoCapability: MultiCameraStreamCapability?
    public let appliedVideoConfiguration: MultiCameraAppliedConfiguration?
    public let fallbackReasons: [String]

    public init(
        isSupported: Bool,
        frontCameraID: String? = nil,
        backCameraID: String? = nil,
        frontCameraName: String? = nil,
        backCameraName: String? = nil,
        supportsAudio: Bool = false,
        supportsIndependentVideoOutputs: Bool = false,
        hardwareCost: Float? = nil,
        systemPressureCost: Float? = nil,
        reason: String? = nil,
        frontVideoCapability: MultiCameraStreamCapability? = nil,
        backVideoCapability: MultiCameraStreamCapability? = nil,
        appliedVideoConfiguration: MultiCameraAppliedConfiguration? = nil,
        fallbackReasons: [String] = []
    ) {
        self.isSupported = isSupported
        self.frontCameraID = frontCameraID
        self.backCameraID = backCameraID
        self.frontCameraName = frontCameraName
        self.backCameraName = backCameraName
        self.supportsAudio = supportsAudio
        self.supportsIndependentVideoOutputs = supportsIndependentVideoOutputs
        self.hardwareCost = hardwareCost
        self.systemPressureCost = systemPressureCost
        self.reason = reason
        self.frontVideoCapability = frontVideoCapability
        self.backVideoCapability = backVideoCapability
        self.appliedVideoConfiguration = appliedVideoConfiguration
        self.fallbackReasons = fallbackReasons
    }

    public static func unavailable(_ reason: String) -> Self {
        Self(isSupported: false, reason: reason)
    }
}

public enum MultiCameraModeRuntimeError: Error, Sendable {
    case unsupported(String)
    case configurationFailed(String)
    case alreadyRecording
    case cameraDenied
    case cameraRestricted
    case captureFailed(String)
    case notConfigured
    case notRecording
}

public protocol MultiCameraPreviewFrameSink: AnyObject, Sendable {
    var orientationResolutionSnapshot: CameraOrientationResolution? { get }
    func setOrientationResolution(_ resolution: CameraOrientationResolution?)
    func setPreviewOrientationTarget(_ resolution: CameraOrientationResolution)
    func setFrameDeliveryEnabled(_ enabled: Bool)
    func discardBufferedFrames()
    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    )
}

/// A successful result means the returned buffer was actually rendered by the
/// software processor. Passthrough frames must be reported as a failure so a
/// downstream writer can never label an original frame as leveled.
public enum MultiCameraHorizonFrameResult: @unchecked Sendable {
    case corrected(CMSampleBuffer)
    case pending(String)
    case failed(String)
}

public enum MultiCameraHorizonRenderDisposition: Equatable, Sendable {
    case corrected
    case pending
    case failed

    /// Processor passthrough is never accepted as a corrected frame. Only an
    /// observed render-counter advance proves that the output was leveled.
    public static func resolve(didRender: Bool, motionIsStarting: Bool) -> Self {
        if didRender { return .corrected }
        return motionIsStarting ? .pending : .failed
    }
}

public typealias MultiCameraHorizonFrameProcessor = @Sendable (
    CMSampleBuffer,
    DualCaptureCameraSide,
    UInt64
) -> MultiCameraHorizonFrameResult

public typealias MultiCameraHorizonFrameSink = @Sendable (
    CMSampleBuffer,
    DualCaptureCameraSide,
    UInt64
) -> Void

public typealias MultiCameraHorizonFrameStatusHandler = @Sendable (
    DualCaptureCameraSide,
    UInt64,
    Bool,
    String?
) -> Void

public typealias MultiCameraHorizonAudioSampleHandler = @Sendable (
    CMSampleBuffer,
    String
) -> Void

public struct MultiCameraModeDiagnostics: @unchecked Sendable {
    private let recordEvent: @Sendable (String, [String: String]) -> Void
    private let recordError: @Sendable (Error, String, [String: String]) -> Void
    public let measuredStorageWriteBytesPerSecond: @Sendable () -> Double?

    public init(
        record: @escaping @Sendable (String, [String: String]) -> Void,
        recordError: @escaping @Sendable (Error, String, [String: String]) -> Void,
        measuredStorageWriteBytesPerSecond: @escaping @Sendable () -> Double?
    ) {
        recordEvent = record
        self.recordError = recordError
        self.measuredStorageWriteBytesPerSecond = measuredStorageWriteBytesPerSecond
    }

    public func record(_ event: String, fields: [String: String] = [:]) {
        recordEvent(event, fields)
    }

    public func record(error: Error, event: String, fields: [String: String] = [:]) {
        recordError(error, event, fields)
    }
}

public typealias MultiCameraOperationCheckpoint = @Sendable () async throws -> Void
public typealias MultiCameraWaveformSampleHandler = @Sendable (
    CMSampleBuffer,
    String,
    String,
    Bool,
    UInt64
) -> Void
public typealias MultiCameraWaveformGenerationProvider = @Sendable () -> UInt64
public typealias MultiCameraMetadataItemsProvider = @Sendable (
    AVCaptureDevice?,
    String
) -> ([String: String]) -> [AVMetadataItem]

public struct MultiCameraRecordingEndResult: Sendable {
    public let recording: DualCaptureRecordingResult
    public let stagingAudioFilesByRouteID: [String: URL]
    public let deliveredFrames: Int
    public let droppedFrames: Int
    public let droppedFrameReasons: [String: Int]
    public let droppedFrameRate: Double
    public let encoderBackPressure: Double
    public let audioWriterBackPressure: Double

    public init(
        recording: DualCaptureRecordingResult,
        stagingAudioFilesByRouteID: [String: URL],
        deliveredFrames: Int,
        droppedFrames: Int,
        droppedFrameReasons: [String: Int],
        droppedFrameRate: Double,
        encoderBackPressure: Double,
        audioWriterBackPressure: Double
    ) {
        self.recording = recording
        self.stagingAudioFilesByRouteID = stagingAudioFilesByRouteID
        self.deliveredFrames = deliveredFrames
        self.droppedFrames = droppedFrames
        self.droppedFrameReasons = droppedFrameReasons
        self.droppedFrameRate = droppedFrameRate
        self.encoderBackPressure = encoderBackPressure
        self.audioWriterBackPressure = audioWriterBackPressure
    }
}
