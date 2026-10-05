import CameraContracts
import Foundation

public enum DeviceThermalState: String, Codable, CaseIterable, Sendable {
    case nominal
    case fair
    case serious
    case critical
}

public enum CaptureResourceTier: String, Codable, CaseIterable, Sendable {
    case maximum
    case enhanced
    case balanced
    case survival

    var rank: Int {
        switch self {
        case .survival: 0
        case .balanced: 1
        case .enhanced: 2
        case .maximum: 3
        }
    }

    static func lower(_ lhs: Self, _ rhs: Self) -> Self {
        lhs.rank < rhs.rank ? lhs : rhs
    }
}

public enum DeviceMemoryPressureState: String, Codable, CaseIterable, Sendable {
    case normal
    case warning
    case critical
    case unknown
}

public enum DeviceResourceAllocationTier: String, Codable, CaseIterable, Sendable {
    case maximum
    case balanced
    case resolutionPriority
    case survival
}

public enum DeviceResourceFeature: String, Codable, CaseIterable, Sendable {
    case multiCameraCapture
    case multiPhotoCapture
    case dualEncoding
    case fourKVideo
    case highFrameRate
    case expensiveProcessing
    case previewAnalysis
    case lutProcessing
}

/// Runtime camera facts used to present the resource status without coupling
/// the status model to a capture framework or an app-owned diagnostics type.
public struct CameraResourceHealthSnapshot: Equatable, Sendable {
    public let thermalState: String
    public let memoryPressure: String
    public let cameraHardwareCost: Double?
    public let cameraSystemPressureCost: Double?
    public let droppedFrameCount: UInt64
    public let writerBackPressureCount: UInt64

    public init(
        thermalState: String,
        memoryPressure: String,
        cameraHardwareCost: Double? = nil,
        cameraSystemPressureCost: Double? = nil,
        droppedFrameCount: UInt64 = 0,
        writerBackPressureCount: UInt64 = 0
    ) {
        self.thermalState = thermalState
        self.memoryPressure = memoryPressure
        self.cameraHardwareCost = cameraHardwareCost
        self.cameraSystemPressureCost = cameraSystemPressureCost
        self.droppedFrameCount = droppedFrameCount
        self.writerBackPressureCount = writerBackPressureCount
    }
}

public struct CameraResourceHealthPlan: Equatable, Sendable {
    public let tier: DeviceResourceAllocationTier

    public init(tier: DeviceResourceAllocationTier) {
        self.tier = tier
    }
}

public enum CameraResourceHealthLevel: String, CaseIterable, Sendable {
    case stable
    case attention
    case highLoad
    case limiting
    case critical

    public var title: String {
        switch self {
        case .stable: "Ready"
        case .attention: "Attention"
        case .highLoad: "High load"
        case .limiting: "Limited"
        case .critical: "Critical"
        }
    }

    public var symbolName: String {
        switch self {
        case .stable: "checkmark.circle.fill"
        case .attention: "gauge.with.dots.needle.33percent"
        case .highLoad: "gauge.with.dots.needle.67percent"
        case .limiting: "arrow.down.right.circle.fill"
        case .critical: "exclamationmark.triangle.fill"
        }
    }
}

public struct CameraResourceHealth: Equatable, Sendable {
    private static let nearThermalLimitCameraCost = 0.90

    public let level: CameraResourceHealthLevel
    public let thermalState: String
    public let memoryPressure: String
    public let tier: String
    public let droppedFrameCount: UInt64
    public let writerBackPressureCount: UInt64

    public static let unavailable = CameraResourceHealth(
        level: .attention,
        thermalState: "unknown",
        memoryPressure: "unknown",
        tier: "unknown",
        droppedFrameCount: 0,
        writerBackPressureCount: 0
    )

    public init(
        level: CameraResourceHealthLevel,
        thermalState: String,
        memoryPressure: String,
        tier: String,
        droppedFrameCount: UInt64,
        writerBackPressureCount: UInt64
    ) {
        self.level = level
        self.thermalState = thermalState
        self.memoryPressure = memoryPressure
        self.tier = tier
        self.droppedFrameCount = droppedFrameCount
        self.writerBackPressureCount = writerBackPressureCount
    }

    public static func evaluate(
        snapshot: CameraResourceHealthSnapshot?,
        plan: CameraResourceHealthPlan?,
        thermalStateOverride: String? = nil
    ) -> Self {
        guard let snapshot else { return .unavailable }
        let thermal = (thermalStateOverride ?? snapshot.thermalState).lowercased()
        let memory = snapshot.memoryPressure.lowercased()
        let cameraLoadNearThermalLimit = [
            snapshot.cameraHardwareCost,
            snapshot.cameraSystemPressureCost
        ].contains { cost in
            guard let cost else { return false }
            return cost.isFinite && cost >= Self.nearThermalLimitCameraCost
        }
        let level: CameraResourceHealthLevel
        if thermal == "critical" || memory == "critical" {
            level = .critical
        } else if plan?.tier == .survival {
            level = .limiting
        } else if thermal == "serious" || memory == "warning" {
            // CRITFL1005: high load is observable; functions remain available.
            level = .highLoad
        } else if snapshot.droppedFrameCount > 0 || snapshot.writerBackPressureCount > 0 {
            level = .highLoad
        } else if thermal == "fair" || cameraLoadNearThermalLimit {
            level = .attention
        } else {
            level = .stable
        }
        return Self(
            level: level,
            thermalState: thermal,
            memoryPressure: snapshot.memoryPressure,
            tier: plan?.tier.rawValue ?? "unknown",
            droppedFrameCount: snapshot.droppedFrameCount,
            writerBackPressureCount: snapshot.writerBackPressureCount
        )
    }

    public var shouldPresentWarning: Bool {
        thermalState == "critical" || memoryPressure.lowercased() == "critical"
    }

    public var statusTitle: String {
        if thermalState == "unknown", level != .critical { return "Checking" }
        return level.title
    }

    public var statusSymbolName: String {
        if thermalState == "unknown", level != .critical { return "questionmark.circle.fill" }
        return level.symbolName
    }

    public var accessibilityValue: String {
        "Status \(statusTitle), temperature \(thermalState), memory \(memoryPressure), resources \(tier)"
    }
}

/// Immutable runtime facts consumed by the device policy. The package never
/// owns or changes a capture session.
public struct ResourceSnapshot: Codable, Equatable, Sendable {
    public let activeProcessorCount: Int
    public let thermalState: DeviceThermalState
    public let lowPowerMode: Bool
    public let hardwareCost: Float?
    public let systemPressureCost: Float?
    public let droppedFrameRate: Double
    public let encoderBackPressure: Double
    public let memoryWarning: Bool
    public let memoryPressure: DeviceMemoryPressureState
    public let physicalMemoryBytes: UInt64
    public let availableMemoryBytes: UInt64
    public let availableStorageBytes: UInt64?
    public let storageWriteBytesPerSecond: Double?
    public let hardwareEncoderCount: Int
    public let preferredBufferedFrames: Int
    public let cacheMemoryFraction: Double
    public let profileReason: String?

    public init(
        activeProcessorCount: Int = 1,
        thermalState: DeviceThermalState = .nominal,
        lowPowerMode: Bool = false,
        hardwareCost: Float? = nil,
        systemPressureCost: Float? = nil,
        droppedFrameRate: Double = 0,
        encoderBackPressure: Double = 0,
        memoryWarning: Bool = false,
        memoryPressure: DeviceMemoryPressureState = .normal,
        physicalMemoryBytes: UInt64 = 0,
        availableMemoryBytes: UInt64 = 0,
        availableStorageBytes: UInt64? = nil,
        storageWriteBytesPerSecond: Double? = nil,
        hardwareEncoderCount: Int = 1,
        preferredBufferedFrames: Int = 2,
        cacheMemoryFraction: Double = 0.08,
        profileReason: String? = nil
    ) {
        self.activeProcessorCount = max(1, activeProcessorCount)
        self.thermalState = thermalState
        self.lowPowerMode = lowPowerMode
        self.hardwareCost = hardwareCost
        self.systemPressureCost = systemPressureCost
        self.droppedFrameRate = droppedFrameRate
        self.encoderBackPressure = encoderBackPressure
        self.memoryWarning = memoryWarning
        self.memoryPressure = memoryPressure
        self.physicalMemoryBytes = physicalMemoryBytes
        self.availableMemoryBytes = availableMemoryBytes
        self.availableStorageBytes = availableStorageBytes
        self.storageWriteBytesPerSecond = storageWriteBytesPerSecond
        self.hardwareEncoderCount = max(1, hardwareEncoderCount)
        self.preferredBufferedFrames = max(2, preferredBufferedFrames)
        self.cacheMemoryFraction = min(max(cacheMemoryFraction, 0.02), 0.25)
        self.profileReason = profileReason
    }
}

public struct ResourceDecision: Codable, Equatable, Sendable {
    public let tier: CaptureResourceTier
    public let maxConcurrentWorkers: Int
    public let usesHighCostPreview: Bool
    public let usesMachineLearning: Bool
    public let shouldReduceFrameRate: Bool
    public let shouldReduceResolution: Bool
    public let shouldSafelyFinishRecording: Bool
    public let reasons: [String]
    public let allocationTier: DeviceResourceAllocationTier
    public let allowedFeatures: Set<DeviceResourceFeature>
    public let preferredBufferedFrames: Int
    public let cacheMemoryLimitBytes: UInt64
    public let maximumConcurrentEncoders: Int

    public init(
        tier: CaptureResourceTier,
        maxConcurrentWorkers: Int,
        usesHighCostPreview: Bool,
        usesMachineLearning: Bool,
        shouldReduceFrameRate: Bool,
        shouldReduceResolution: Bool,
        shouldSafelyFinishRecording: Bool,
        reasons: [String] = [],
        allocationTier: DeviceResourceAllocationTier = .maximum,
        allowedFeatures: Set<DeviceResourceFeature> = Set(DeviceResourceFeature.allCases),
        preferredBufferedFrames: Int = 2,
        cacheMemoryLimitBytes: UInt64 = 4 * 1_024 * 1_024,
        maximumConcurrentEncoders: Int = 1
    ) {
        self.tier = tier
        self.maxConcurrentWorkers = max(1, maxConcurrentWorkers)
        self.usesHighCostPreview = usesHighCostPreview
        self.usesMachineLearning = usesMachineLearning
        self.shouldReduceFrameRate = shouldReduceFrameRate
        self.shouldReduceResolution = shouldReduceResolution
        self.shouldSafelyFinishRecording = shouldSafelyFinishRecording
        self.reasons = reasons
        self.allocationTier = allocationTier
        self.allowedFeatures = allowedFeatures
        self.preferredBufferedFrames = max(2, preferredBufferedFrames)
        self.cacheMemoryLimitBytes = cacheMemoryLimitBytes
        self.maximumConcurrentEncoders = max(1, maximumConcurrentEncoders)
    }

    public func allows(_ feature: DeviceResourceFeature) -> Bool {
        allowedFeatures.contains(feature)
    }
}

/// Deterministic capture and device-allocation policy. It returns a decision;
/// the caller remains the sole authority for any session mutation.
public struct DeviceHealthPolicy: Sendable {
    public init() {}

    // CRITFL1005: one process-headroom classification for capture and processing.
    public static func memoryPressure(availableMemoryBytes: UInt64,
                                      physicalMemoryBytes: UInt64) -> DeviceMemoryPressureState {
        guard physicalMemoryBytes > 0 else { return .unknown }
        let ratio = Double(availableMemoryBytes) / Double(physicalMemoryBytes)
        if ratio < 0.05 { return .critical }
        if ratio < 0.15 { return .warning }
        return .normal
    }

    public func decide(
        requested: CaptureResourceTier = .maximum,
        snapshot: ResourceSnapshot
    ) -> ResourceDecision {
        var captureTier = requested
        var allocationTier: DeviceResourceAllocationTier = .maximum
        var reasons = snapshot.profileReason.map { ["profile=\($0)"] } ?? []

        func appendReason(_ reason: String) {
            if !reasons.contains(reason) { reasons.append(reason) }
        }
        func applyCaptureCap(_ candidate: CaptureResourceTier, reason: String) {
            captureTier = CaptureResourceTier.lower(captureTier, candidate)
            appendReason(reason)
        }

        // CRITFL1005: warning bands tune scheduling, never drop selected functions
        // or capture quality. Real unsupported graphs are rejected by capability checks.
        let isCritical = snapshot.thermalState == .critical || snapshot.memoryPressure == .critical
        if snapshot.thermalState == .critical {
            applyCaptureCap(.survival, reason: "thermal_critical")
        }
        if snapshot.memoryPressure == .critical {
            applyCaptureCap(.survival, reason: "memory_critical")
        }
        if isCritical { allocationTier = .survival }
        let allowed = isCritical ? Set<DeviceResourceFeature>() : Set(DeviceResourceFeature.allCases)

        let workers: Int
        switch captureTier {
        case .maximum: workers = max(1, snapshot.activeProcessorCount - 1)
        case .enhanced: workers = max(1, snapshot.activeProcessorCount - 2)
        case .balanced: workers = min(2, snapshot.activeProcessorCount)
        case .survival: workers = 1
        }
        let scheduledWorkers = snapshot.memoryWarning || snapshot.memoryPressure == .warning
            ? 1 : workers
        let availableMemory = snapshot.availableMemoryBytes > 0
            ? snapshot.availableMemoryBytes
            : snapshot.physicalMemoryBytes
        let cacheLimit = UInt64(Double(availableMemory) * snapshot.cacheMemoryFraction)
        let encoderLimit = allocationTier == .survival
            ? 1
            : min(2, snapshot.hardwareEncoderCount)

        return ResourceDecision(
            tier: captureTier,
            maxConcurrentWorkers: scheduledWorkers,
            usesHighCostPreview: captureTier.rank >= CaptureResourceTier.enhanced.rank,
            usesMachineLearning: captureTier.rank >= CaptureResourceTier.enhanced.rank,
            shouldReduceFrameRate: captureTier.rank <= CaptureResourceTier.balanced.rank,
            shouldReduceResolution: captureTier == .survival,
            shouldSafelyFinishRecording: isCritical,
            reasons: reasons,
            allocationTier: allocationTier,
            allowedFeatures: allowed,
            preferredBufferedFrames: min(
                snapshot.preferredBufferedFrames,
                max(2, snapshot.activeProcessorCount * 2)
            ),
            cacheMemoryLimitBytes: max(4 * 1_024 * 1_024, cacheLimit),
            maximumConcurrentEncoders: encoderLimit
        )
    }

}
