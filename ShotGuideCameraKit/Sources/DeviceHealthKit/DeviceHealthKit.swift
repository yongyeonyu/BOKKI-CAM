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
    private static let minimumStorageBytes = UInt64(512 * 1_024 * 1_024)
    private static let slowStorageBytesPerSecond = 8.0 * 1_024 * 1_024

    public init() {}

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

        switch snapshot.thermalState {
        case .nominal:
            break
        case .fair:
            applyCaptureCap(.enhanced, reason: "thermal_fair")
            allocationTier = .balanced
        case .serious:
            applyCaptureCap(.balanced, reason: "thermal_serious")
            allocationTier = .resolutionPriority
        case .critical:
            applyCaptureCap(.survival, reason: "thermal_critical")
            allocationTier = .survival
        }

        if snapshot.lowPowerMode {
            applyCaptureCap(.enhanced, reason: "low_power_mode")
            if allocationTier == .maximum { allocationTier = .balanced }
        }
        applyCapForLoad(
            snapshot.hardwareCost,
            reasonPrefix: "hardware_cost",
            applyCap: applyCaptureCap
        )
        applyCapForLoad(
            snapshot.systemPressureCost,
            reasonPrefix: "system_pressure",
            applyCap: applyCaptureCap
        )
        applyCapForRate(
            snapshot.droppedFrameRate,
            reasonPrefix: "dropped_frames",
            applyCap: applyCaptureCap
        )
        applyCapForRate(
            snapshot.encoderBackPressure,
            reasonPrefix: "encoder_back_pressure",
            applyCap: applyCaptureCap
        )

        if snapshot.memoryWarning {
            applyCaptureCap(.survival, reason: "memory_warning")
        }
        switch snapshot.memoryPressure {
        case .normal, .unknown:
            break
        case .warning:
            if allocationTier != .survival { allocationTier = .resolutionPriority }
            appendReason("memory_warning")
        case .critical:
            allocationTier = .survival
            appendReason("memory_critical")
        }

        let storageConstrained = snapshot.availableStorageBytes.map {
            $0 > 0 && $0 < Self.minimumStorageBytes
        } ?? false
        let storageSlow = snapshot.storageWriteBytesPerSecond.map {
            !$0.isFinite || $0 < Self.slowStorageBytesPerSecond
        } ?? false
        if storageSlow, allocationTier != .survival {
            allocationTier = .resolutionPriority
            appendReason("storage_write_slow")
        }
        if storageConstrained {
            allocationTier = .survival
            appendReason("storage_low")
        }

        var allowed = Set(DeviceResourceFeature.allCases)
        switch allocationTier {
        case .maximum:
            break
        case .balanced:
            allowed.subtract([.highFrameRate, .expensiveProcessing, .previewAnalysis])
        case .resolutionPriority:
            allowed.subtract([
                .highFrameRate,
                .expensiveProcessing,
                .previewAnalysis,
                .lutProcessing
            ])
        case .survival:
            allowed.removeAll()
        }

        let workers: Int
        switch captureTier {
        case .maximum: workers = max(1, snapshot.activeProcessorCount - 1)
        case .enhanced: workers = max(1, snapshot.activeProcessorCount - 2)
        case .balanced: workers = min(2, snapshot.activeProcessorCount)
        case .survival: workers = 1
        }
        let availableMemory = snapshot.availableMemoryBytes > 0
            ? snapshot.availableMemoryBytes
            : snapshot.physicalMemoryBytes
        let cacheLimit = UInt64(Double(availableMemory) * snapshot.cacheMemoryFraction)
        let encoderLimit = allocationTier == .survival
            ? 1
            : min(2, snapshot.hardwareEncoderCount)

        return ResourceDecision(
            tier: captureTier,
            maxConcurrentWorkers: workers,
            usesHighCostPreview: captureTier.rank >= CaptureResourceTier.enhanced.rank,
            usesMachineLearning: captureTier.rank >= CaptureResourceTier.enhanced.rank,
            shouldReduceFrameRate: captureTier.rank <= CaptureResourceTier.balanced.rank,
            shouldReduceResolution: captureTier == .survival,
            shouldSafelyFinishRecording: snapshot.thermalState == .critical
                || snapshot.memoryWarning
                || snapshot.memoryPressure == .critical,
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

    private func applyCapForLoad(
        _ value: Float?,
        reasonPrefix: String,
        applyCap: (CaptureResourceTier, String) -> Void
    ) {
        guard let value else { return }
        let load = value.isFinite ? max(value, 0) : 1.01
        if load > 1 {
            applyCap(.survival, "\(reasonPrefix)_over_budget")
        } else if load >= 0.85 {
            applyCap(.balanced, "\(reasonPrefix)_high")
        } else if load >= 0.70 {
            applyCap(.enhanced, "\(reasonPrefix)_elevated")
        }
    }

    private func applyCapForRate(
        _ value: Double,
        reasonPrefix: String,
        applyCap: (CaptureResourceTier, String) -> Void
    ) {
        let rate = value.isFinite ? min(max(value, 0), 1) : 1
        if rate >= 0.20 {
            applyCap(.survival, "\(reasonPrefix)_critical")
        } else if rate >= 0.12 {
            applyCap(.balanced, "\(reasonPrefix)_high")
        } else if rate >= 0.08 {
            applyCap(.enhanced, "\(reasonPrefix)_elevated")
        }
    }
}
