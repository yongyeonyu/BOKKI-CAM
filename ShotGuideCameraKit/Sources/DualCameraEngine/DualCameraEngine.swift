import CameraCore
import CameraContracts
import DeviceHealthKit
import MultiCameraModes

public typealias SensorFrameRateRange = CameraContracts.SensorFrameRateRange
public typealias SensorVideoFormat = CameraContracts.SensorVideoFormat
public typealias VideoPerformancePolicy = CameraContracts.VideoPerformancePolicy
public typealias VideoEncodingQualityFloor = CameraContracts.VideoEncodingQualityFloor
public typealias DualEncoderTopology = CameraContracts.DualEncoderTopology
public typealias AudioInputPort = MultiCameraModes.AudioInputPort
public typealias AudioRoutingDecision = MultiCameraModes.AudioRoutingDecision
public typealias AudioRoutingPlanner = MultiCameraModes.AudioRoutingPlanner

public typealias DualCaptureThermalState = DeviceThermalState
public typealias DualCaptureQualityTier = CaptureResourceTier
public typealias DualCaptureResourceSnapshot = ResourceSnapshot
public typealias DualCaptureResourceDecision = ResourceDecision
public typealias DualCaptureResourceGovernor = DeviceHealthPolicy

/// Decides whether a resource-limited format may be retried without changing
/// the user's requested format.  Recovery is intentionally restricted to an
/// idle automatic-policy graph after the device returns to the maximum tier.
public struct DualCaptureFormatRecoveryPolicy: Sendable {
    public init() {}

    public func shouldRestoreRequestedFormat(
        performancePolicy: VideoPerformancePolicy,
        wasResourceLimited: Bool,
        tier: DualCaptureQualityTier,
        isRecording: Bool,
        memoryWarning: Bool
    ) -> Bool {
        performancePolicy == .automatic
            && wasResourceLimited
            && tier == .maximum
            && !isRecording
            && !memoryWarning
    }
}

public struct DualCameraPair: Codable, Equatable, Sendable {
    public let frontCameraID: String
    public let backCameraID: String

    public init(frontCameraID: String, backCameraID: String) {
        self.frontCameraID = frontCameraID
        self.backCameraID = backCameraID
    }
}

public enum DualCameraAvailability: String, Codable, Sendable {
    case available
    case unavailable
}

public struct DualCameraRoutingDecision: Codable, Equatable, Sendable {
    public let availability: DualCameraAvailability
    public let pair: DualCameraPair?
    public let reason: String?

    public init(availability: DualCameraAvailability, pair: DualCameraPair? = nil, reason: String? = nil) {
        self.availability = availability
        self.pair = pair
        self.reason = reason
    }
}

public struct SyncPlanner: Sendable {
    public init() {}

    public func manifest(captureID: String, commonStart: CaptureClock, streamStarts: [(id: String, kind: CaptureStreamKind, first: CaptureClock, samples: Int)]) -> SyncManifest {
        let streams = streamStarts.map {
            StreamTiming(streamID: $0.id, kind: $0.kind, firstPresentationTimestamp: $0.first, sampleCount: max(0, $0.samples))
        }
        return SyncManifest(captureID: captureID, commonStart: commonStart, streams: streams)
    }

    public func firstFrameAligned(_ manifest: SyncManifest, toleranceNanoseconds: Int64 = 1_000_000) -> Bool {
        manifest.streams.allSatisfy { abs($0.firstPresentationTimestamp.nanoseconds - manifest.commonStart.nanoseconds) <= toleranceNanoseconds }
    }
}
