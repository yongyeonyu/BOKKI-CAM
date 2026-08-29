import CameraCore

public enum DualCaptureThermalState: String, Codable, Sendable {
    case nominal
    case fair
    case serious
    case critical
}

public enum DualCaptureQualityTier: String, Codable, CaseIterable, Sendable {
    case maximum
    case enhanced
    case balanced
    case survival

    fileprivate var rank: Int {
        switch self {
        case .survival: 0
        case .balanced: 1
        case .enhanced: 2
        case .maximum: 3
        }
    }

    fileprivate static func lower(_ lhs: Self, _ rhs: Self) -> Self {
        lhs.rank < rhs.rank ? lhs : rhs
    }
}

public struct DualCaptureResourceSnapshot: Codable, Equatable, Sendable {
    public let activeProcessorCount: Int
    public let thermalState: DualCaptureThermalState
    public let lowPowerMode: Bool
    public let hardwareCost: Float?
    public let systemPressureCost: Float?
    public let droppedFrameRate: Double
    public let encoderBackPressure: Double
    public let memoryWarning: Bool

    public init(
        activeProcessorCount: Int = 1,
        thermalState: DualCaptureThermalState = .nominal,
        lowPowerMode: Bool = false,
        hardwareCost: Float? = nil,
        systemPressureCost: Float? = nil,
        droppedFrameRate: Double = 0,
        encoderBackPressure: Double = 0,
        memoryWarning: Bool = false
    ) {
        self.activeProcessorCount = max(1, activeProcessorCount)
        self.thermalState = thermalState
        self.lowPowerMode = lowPowerMode
        self.hardwareCost = hardwareCost
        self.systemPressureCost = systemPressureCost
        self.droppedFrameRate = droppedFrameRate
        self.encoderBackPressure = encoderBackPressure
        self.memoryWarning = memoryWarning
    }
}

public struct DualCaptureResourceDecision: Codable, Equatable, Sendable {
    public let tier: DualCaptureQualityTier
    public let maxConcurrentWorkers: Int
    public let usesHighCostPreview: Bool
    public let usesMachineLearning: Bool
    public let shouldReduceFrameRate: Bool
    public let shouldReduceResolution: Bool
    public let shouldSafelyFinishRecording: Bool
    public let reasons: [String]

    public init(
        tier: DualCaptureQualityTier,
        maxConcurrentWorkers: Int,
        usesHighCostPreview: Bool,
        usesMachineLearning: Bool,
        shouldReduceFrameRate: Bool,
        shouldReduceResolution: Bool,
        shouldSafelyFinishRecording: Bool,
        reasons: [String] = []
    ) {
        self.tier = tier
        self.maxConcurrentWorkers = max(1, maxConcurrentWorkers)
        self.usesHighCostPreview = usesHighCostPreview
        self.usesMachineLearning = usesMachineLearning
        self.shouldReduceFrameRate = shouldReduceFrameRate
        self.shouldReduceResolution = shouldReduceResolution
        self.shouldSafelyFinishRecording = shouldSafelyFinishRecording
        self.reasons = reasons
    }
}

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

/// Pure policy for selecting a sustainable quality level before the capture
/// graph is changed. It has no AVFoundation or device side effects.
public struct DualCaptureResourceGovernor: Sendable {
    public init() {}

    public func decide(
        requested: DualCaptureQualityTier = .maximum,
        snapshot: DualCaptureResourceSnapshot
    ) -> DualCaptureResourceDecision {
        var cap = requested
        var reasons: [String] = []

        func applyCap(_ candidate: DualCaptureQualityTier, reason: String) {
            let next = DualCaptureQualityTier.lower(cap, candidate)
            if next != cap {
                cap = next
            }
            if !reasons.contains(reason) { reasons.append(reason) }
        }

        switch snapshot.thermalState {
        case .nominal:
            break
        case .fair:
            applyCap(.enhanced, reason: "thermal_fair")
        case .serious:
            applyCap(.balanced, reason: "thermal_serious")
        case .critical:
            applyCap(.survival, reason: "thermal_critical")
        }

        if snapshot.lowPowerMode {
            applyCap(.enhanced, reason: "low_power_mode")
        }
        applyCapForLoad(snapshot.hardwareCost, enhancedAt: 0.70, balancedAt: 0.85, reasonPrefix: "hardware_cost", applyCap: applyCap)
        applyCapForLoad(snapshot.systemPressureCost, enhancedAt: 0.70, balancedAt: 0.85, reasonPrefix: "system_pressure", applyCap: applyCap)

        let droppedFrames = normalized(snapshot.droppedFrameRate)
        if droppedFrames >= 0.20 {
            applyCap(.survival, reason: "dropped_frames_critical")
        } else if droppedFrames >= 0.12 {
            applyCap(.balanced, reason: "dropped_frames_high")
        } else if droppedFrames >= 0.08 {
            applyCap(.enhanced, reason: "dropped_frames_elevated")
        }

        let backPressure = normalized(snapshot.encoderBackPressure)
        if backPressure >= 0.20 {
            applyCap(.survival, reason: "encoder_back_pressure_critical")
        } else if backPressure >= 0.12 {
            applyCap(.balanced, reason: "encoder_back_pressure_high")
        } else if backPressure >= 0.08 {
            applyCap(.enhanced, reason: "encoder_back_pressure_elevated")
        }

        if snapshot.memoryWarning {
            applyCap(.survival, reason: "memory_warning")
        }

        let workers: Int
        switch cap {
        case .maximum:
            workers = max(1, snapshot.activeProcessorCount - 1)
        case .enhanced:
            workers = max(1, snapshot.activeProcessorCount - 2)
        case .balanced:
            workers = min(2, snapshot.activeProcessorCount)
        case .survival:
            workers = 1
        }

        return DualCaptureResourceDecision(
            tier: cap,
            maxConcurrentWorkers: workers,
            usesHighCostPreview: cap.rank >= DualCaptureQualityTier.balanced.rank + 1,
            usesMachineLearning: cap.rank >= DualCaptureQualityTier.balanced.rank + 1,
            shouldReduceFrameRate: cap.rank <= DualCaptureQualityTier.balanced.rank,
            shouldReduceResolution: cap == .survival,
            shouldSafelyFinishRecording: snapshot.thermalState == .serious
                || snapshot.thermalState == .critical
                || snapshot.memoryWarning,
            reasons: reasons
        )
    }

    private func normalized(_ value: Double) -> Double {
        guard value.isFinite else { return 1 }
        return min(max(value, 0), 1)
    }

    private func applyCapForLoad(
        _ value: Float?,
        enhancedAt: Float,
        balancedAt: Float,
        reasonPrefix: String,
        applyCap: (DualCaptureQualityTier, String) -> Void
    ) {
        guard let value else { return }
        let load = value.isFinite ? max(value, 0) : 1
        if load > 1 {
            applyCap(.survival, "\(reasonPrefix)_over_budget")
        } else if load >= balancedAt {
            applyCap(.balanced, "\(reasonPrefix)_high")
        } else if load >= enhancedAt {
            applyCap(.enhanced, "\(reasonPrefix)_elevated")
        }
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
