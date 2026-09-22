@preconcurrency import AVFoundation
import CameraContracts
import Foundation
import MultiCameraModes
import MultiCameraRuntime

public struct DualAspectCaptureResolution: RawRepresentable, Codable, Hashable, Sendable {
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
        guard let value = Self(rawValue: rawValue) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported video resolution: \(rawValue)"
            )
        }
        self = value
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

    public func maximumAspectCrop(
        portrait: Bool,
        deviceOrientation: CameraPhysicalOrientation
    ) -> Self {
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
            return Self(
                width: even(Double(canvasHeight) * targetRatio, canvasWidth),
                height: canvasHeight
            )
        }
        return Self(
            width: canvasWidth,
            height: even(Double(canvasWidth) / targetRatio, canvasHeight)
        )
    }
}

public enum DualAspectCapturePane: String, Codable, Sendable {
    case vertical
    case horizontal
}

public struct DualAspectCaptureRequest: Sendable {
    public let verticalLensID: String?
    public let horizontalLensID: String?
    public let verticalResolution: DualAspectCaptureResolution
    public let horizontalResolution: DualAspectCaptureResolution
    public let verticalFrameRate: Double
    public let horizontalFrameRate: Double
    public let verticalCropCenter: CGPoint
    public let horizontalCropCenter: CGPoint
    public let rotationAngle: CGFloat
    public let physicalOrientation: CameraPhysicalOrientation
    public let sourcePolicy: DualAspectSourcePolicy
    public let verticalMirror: Bool
    public let horizontalMirror: Bool
    public let verticalOrientation: CameraPhysicalOrientation
    public let horizontalOrientation: CameraPhysicalOrientation
    public let usesHorizonLevelRotation: Bool
    public let sensorRotationOverrides: [MultiCameraRole: Double]

    public init(
        verticalLensID: String?,
        horizontalLensID: String?,
        verticalResolution: DualAspectCaptureResolution,
        horizontalResolution: DualAspectCaptureResolution,
        verticalFrameRate: Double,
        horizontalFrameRate: Double,
        verticalCropCenter: CGPoint,
        horizontalCropCenter: CGPoint,
        rotationAngle: CGFloat,
        physicalOrientation: CameraPhysicalOrientation,
        sourcePolicy: DualAspectSourcePolicy,
        verticalMirror: Bool,
        horizontalMirror: Bool,
        verticalOrientation: CameraPhysicalOrientation,
        horizontalOrientation: CameraPhysicalOrientation,
        usesHorizonLevelRotation: Bool = true,
        sensorRotationOverrides: [MultiCameraRole: Double] = [:]
    ) {
        self.verticalLensID = verticalLensID
        self.horizontalLensID = horizontalLensID
        self.verticalResolution = verticalResolution
        self.horizontalResolution = horizontalResolution
        self.verticalFrameRate = verticalFrameRate
        self.horizontalFrameRate = horizontalFrameRate
        self.verticalCropCenter = verticalCropCenter
        self.horizontalCropCenter = horizontalCropCenter
        self.rotationAngle = rotationAngle
        self.physicalOrientation = physicalOrientation
        self.sourcePolicy = sourcePolicy
        self.verticalMirror = verticalMirror
        self.horizontalMirror = horizontalMirror
        self.verticalOrientation = verticalOrientation
        self.horizontalOrientation = horizontalOrientation
        self.usesHorizonLevelRotation = usesHorizonLevelRotation
        self.sensorRotationOverrides = sensorRotationOverrides
    }
}

public struct DualAspectRuntimeReadback: Codable, Equatable, Sendable {
    public let sourcePolicy: DualAspectSourcePolicy
    public let verticalLensID: String?
    public let horizontalLensID: String?
    public let requestedVerticalResolution: DualAspectCaptureResolution
    public let requestedHorizontalResolution: DualAspectCaptureResolution
    public let appliedVerticalResolution: DualAspectCaptureResolution?
    public let appliedHorizontalResolution: DualAspectCaptureResolution?
    public let requestedVerticalFrameRate: Double
    public let requestedHorizontalFrameRate: Double
    public let appliedVerticalFrameRate: Double?
    public let appliedHorizontalFrameRate: Double?
    public let verticalFormatID: String?
    public let horizontalFormatID: String?
    public let verticalMirror: Bool
    public let horizontalMirror: Bool
    public let verticalOrientation: CameraPhysicalOrientation
    public let horizontalOrientation: CameraPhysicalOrientation
    public let commonEpoch: UInt64?
    public let fallbackReasons: [String]

    public init(
        sourcePolicy: DualAspectSourcePolicy,
        verticalLensID: String?,
        horizontalLensID: String?,
        requestedVerticalResolution: DualAspectCaptureResolution,
        requestedHorizontalResolution: DualAspectCaptureResolution,
        appliedVerticalResolution: DualAspectCaptureResolution?,
        appliedHorizontalResolution: DualAspectCaptureResolution?,
        requestedVerticalFrameRate: Double,
        requestedHorizontalFrameRate: Double,
        appliedVerticalFrameRate: Double?,
        appliedHorizontalFrameRate: Double?,
        verticalFormatID: String?,
        horizontalFormatID: String?,
        verticalMirror: Bool,
        horizontalMirror: Bool,
        verticalOrientation: CameraPhysicalOrientation,
        horizontalOrientation: CameraPhysicalOrientation,
        commonEpoch: UInt64?,
        fallbackReasons: [String]
    ) {
        self.sourcePolicy = sourcePolicy
        self.verticalLensID = verticalLensID
        self.horizontalLensID = horizontalLensID
        self.requestedVerticalResolution = requestedVerticalResolution
        self.requestedHorizontalResolution = requestedHorizontalResolution
        self.appliedVerticalResolution = appliedVerticalResolution
        self.appliedHorizontalResolution = appliedHorizontalResolution
        self.requestedVerticalFrameRate = requestedVerticalFrameRate
        self.requestedHorizontalFrameRate = requestedHorizontalFrameRate
        self.appliedVerticalFrameRate = appliedVerticalFrameRate
        self.appliedHorizontalFrameRate = appliedHorizontalFrameRate
        self.verticalFormatID = verticalFormatID
        self.horizontalFormatID = horizontalFormatID
        self.verticalMirror = verticalMirror
        self.horizontalMirror = horizontalMirror
        self.verticalOrientation = verticalOrientation
        self.horizontalOrientation = horizontalOrientation
        self.commonEpoch = commonEpoch
        self.fallbackReasons = fallbackReasons
    }

    public var didFallback: Bool { !fallbackReasons.isEmpty }

    public func applyingPresentation(
        verticalMirror: Bool,
        horizontalMirror: Bool,
        verticalOrientation: CameraPhysicalOrientation,
        horizontalOrientation: CameraPhysicalOrientation,
        commonEpoch: UInt64?
    ) -> Self {
        Self(
            sourcePolicy: sourcePolicy,
            verticalLensID: verticalLensID,
            horizontalLensID: horizontalLensID,
            requestedVerticalResolution: requestedVerticalResolution,
            requestedHorizontalResolution: requestedHorizontalResolution,
            appliedVerticalResolution: appliedVerticalResolution,
            appliedHorizontalResolution: appliedHorizontalResolution,
            requestedVerticalFrameRate: requestedVerticalFrameRate,
            requestedHorizontalFrameRate: requestedHorizontalFrameRate,
            appliedVerticalFrameRate: appliedVerticalFrameRate,
            appliedHorizontalFrameRate: appliedHorizontalFrameRate,
            verticalFormatID: verticalFormatID,
            horizontalFormatID: horizontalFormatID,
            verticalMirror: verticalMirror,
            horizontalMirror: horizontalMirror,
            verticalOrientation: verticalOrientation,
            horizontalOrientation: horizontalOrientation,
            commonEpoch: commonEpoch,
            fallbackReasons: fallbackReasons
        )
    }

    public func applyingCommonEpoch(_ commonEpoch: UInt64?) -> Self {
        applyingPresentation(
            verticalMirror: verticalMirror,
            horizontalMirror: horizontalMirror,
            verticalOrientation: verticalOrientation,
            horizontalOrientation: horizontalOrientation,
            commonEpoch: commonEpoch
        )
    }
}

public enum DualAspectRuntimeSupportIssue: String, Codable, Sendable {
    case lensesRequired
    case deviceNotFound
    case sharedSourceMismatch
    case duplicateIndependentSource
    case multiCamUnavailable
    case noMultiCamFormats
    case unsupportedDeviceSet
    case costExceeded
}

public struct DualAspectRuntimeSupportReport: Sendable {
    public let isSupported: Bool
    public let verticalLensID: String?
    public let horizontalLensID: String?
    public let hardwareCost: Float?
    public let systemPressureCost: Float?
    public let issue: DualAspectRuntimeSupportIssue?
    public let sourcePolicy: DualAspectSourcePolicy
    public let appliedConfiguration: DualAspectRuntimeReadback?

    public init(
        isSupported: Bool,
        verticalLensID: String? = nil,
        horizontalLensID: String? = nil,
        hardwareCost: Float? = nil,
        systemPressureCost: Float? = nil,
        issue: DualAspectRuntimeSupportIssue? = nil,
        sourcePolicy: DualAspectSourcePolicy,
        appliedConfiguration: DualAspectRuntimeReadback? = nil
    ) {
        self.isSupported = isSupported
        self.verticalLensID = verticalLensID
        self.horizontalLensID = horizontalLensID
        self.hardwareCost = hardwareCost
        self.systemPressureCost = systemPressureCost
        self.issue = issue
        self.sourcePolicy = sourcePolicy
        self.appliedConfiguration = appliedConfiguration
    }
}

public enum DualAspectRuntimeError: Error, Sendable {
    case unsupported(String)
    case configurationFailed(String)
    case notConfigured
    case alreadyRecording
    case notRecording
    case recordingMustStopFirst
    case captureFailed(String)
}

public protocol DualAspectPreviewFrameSink: AnyObject, Sendable {
    var orientationResolutionSnapshot: CameraOrientationResolution? { get }
    func setOrientationResolution(_ resolution: CameraOrientationResolution?)
    func receive(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    )
}

public typealias DualAspectWaveformSampleHandler = @Sendable (
    CMSampleBuffer,
    String,
    String,
    Bool,
    UInt64
) -> Void

public typealias DualAspectOperationCheckpoint = @Sendable () async throws -> Void

public struct DualAspectRecordingRequest: Sendable {
    public let verticalURL: URL
    public let horizontalURL: URL
    public let savePerRouteWAV: Bool
    public let storagePolicy: CaptureOutputStoragePolicy
    public let commonEpoch: UInt64?

    public init(
        verticalURL: URL,
        horizontalURL: URL,
        savePerRouteWAV: Bool,
        storagePolicy: CaptureOutputStoragePolicy,
        commonEpoch: UInt64?
    ) {
        self.verticalURL = verticalURL
        self.horizontalURL = horizontalURL
        self.savePerRouteWAV = savePerRouteWAV
        self.storagePolicy = storagePolicy
        self.commonEpoch = commonEpoch
    }
}

public struct DualAspectRuntimeTake: Sendable {
    public let recording: DualCaptureRecordingResult
    public let audioRoutingPlan: DualAspectAudioRoutingPlan
    public let commonEpoch: UInt64?
    public let sourcePolicy: DualAspectSourcePolicy
    public let appliedConfiguration: DualAspectRuntimeReadback?
    public let stagingAudioFilesByRouteID: [String: URL]

    public init(
        recording: DualCaptureRecordingResult,
        audioRoutingPlan: DualAspectAudioRoutingPlan,
        commonEpoch: UInt64?,
        sourcePolicy: DualAspectSourcePolicy,
        appliedConfiguration: DualAspectRuntimeReadback?,
        stagingAudioFilesByRouteID: [String: URL]
    ) {
        self.recording = recording
        self.audioRoutingPlan = audioRoutingPlan
        self.commonEpoch = commonEpoch
        self.sourcePolicy = sourcePolicy
        self.appliedConfiguration = appliedConfiguration
        self.stagingAudioFilesByRouteID = stagingAudioFilesByRouteID
    }
}

public typealias DualAspectMetadataItemsProvider = @Sendable (
    AVCaptureDevice?,
    String
) -> ([String: String]) -> [AVMetadataItem]

public struct DualAspectRecordingAdapters: @unchecked Sendable {
    public let metadataItems: DualAspectMetadataItemsProvider
    public let recordDiagnostic: @Sendable (String, [String: String]) -> Void
    public let recordDiagnosticError: @Sendable (Error, String, [String: String]) -> Void
    public let captureError: @Sendable (String) -> Error
    public let waveformSample: DualAspectWaveformSampleHandler?
    public let waveformGeneration: UInt64

    public init(
        metadataItems: @escaping DualAspectMetadataItemsProvider,
        recordDiagnostic: @escaping @Sendable (String, [String: String]) -> Void,
        recordDiagnosticError: @escaping @Sendable (Error, String, [String: String]) -> Void,
        captureError: @escaping @Sendable (String) -> Error,
        waveformSample: DualAspectWaveformSampleHandler?,
        waveformGeneration: UInt64 = 0
    ) {
        self.metadataItems = metadataItems
        self.recordDiagnostic = recordDiagnostic
        self.recordDiagnosticError = recordDiagnosticError
        self.captureError = captureError
        self.waveformSample = waveformSample
        self.waveformGeneration = waveformGeneration
    }
}
