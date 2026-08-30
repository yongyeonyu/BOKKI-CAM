import CameraCore
import DeviceHealthKit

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

public struct AudioInputPort: Codable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let position: CameraPosition?
    public let channelCount: Int

    public init(id: String, label: String, position: CameraPosition? = nil, channelCount: Int = 1) {
        self.id = id
        self.label = label
        self.position = position
        self.channelCount = max(1, channelCount)
    }
}

public struct AudioRoutingDecision: Codable, Equatable, Sendable {
    public let frontPortID: String?
    public let backPortID: String?
    public let unusedPortIDs: [String]
    public let usesAggregateInput: Bool
    public let reason: String?

    public init(frontPortID: String?, backPortID: String?, unusedPortIDs: [String], usesAggregateInput: Bool, reason: String? = nil) {
        self.frontPortID = frontPortID
        self.backPortID = backPortID
        self.unusedPortIDs = unusedPortIDs
        self.usesAggregateInput = usesAggregateInput
        self.reason = reason
    }

    public var stemRoles: [AudioStemRole] {
        var roles: [AudioStemRole] = []
        if frontPortID != nil { roles.append(.frontCamera) }
        if backPortID != nil { roles.append(.backCamera) }
        roles.append(contentsOf: unusedPortIDs.map { _ in .unused })
        if usesAggregateInput { roles.append(.aggregate) }
        return roles
    }
}

public struct AudioRoutingPlanner: Sendable {
    public init() {}

    public func plan(ports: [AudioInputPort]) -> AudioRoutingDecision {
        let front = ports.first(where: { $0.position == .front })
        let back = ports.first(where: { $0.position == .back && $0.id != front?.id })
        let used = Set([front?.id, back?.id].compactMap { $0 })
        let unused = ports.map(\.id).filter { !used.contains($0) }
        if front != nil || back != nil {
            return AudioRoutingDecision(frontPortID: front?.id, backPortID: back?.id, unusedPortIDs: unused, usesAggregateInput: false)
        }
        return AudioRoutingDecision(frontPortID: nil, backPortID: nil, unusedPortIDs: ports.map(\.id), usesAggregateInput: !ports.isEmpty, reason: ports.isEmpty ? "no_audio_ports" : "directional_ports_unavailable")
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
