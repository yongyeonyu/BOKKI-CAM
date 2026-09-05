import Foundation

public struct RuntimeCodecCapability: Codable, Equatable, Sendable {
    public let codec: String
    public let hardwareEncode: Bool
    public let hardwareDecode: Bool

    public init(codec: String, hardwareEncode: Bool, hardwareDecode: Bool) {
        self.codec = codec
        self.hardwareEncode = hardwareEncode
        self.hardwareDecode = hardwareDecode
    }
}

public struct RuntimeResourceSnapshot: Codable, Equatable, Sendable {
    public let machineIdentifier: String
    public let processorCount: Int
    public let activeProcessorCount: Int
    public let physicalMemoryBytes: UInt64
    public let availableMemoryBytes: UInt64
    public let residentMemoryBytes: UInt64
    public let gpuName: String
    public let gpuRecommendedWorkingSetBytes: UInt64
    public let availableStorageBytes: UInt64
    public let measuredStorageWriteBytesPerSecond: Double?
    public let thermalState: String
    public let lowPowerMode: Bool
    public let memoryPressure: String
    public let cameraHardwareCost: Double?
    public let cameraSystemPressureCost: Double?
    public let droppedFrameCount: UInt64
    public let writerBackPressureCount: UInt64
    public let codecs: [RuntimeCodecCapability]

    public init(
        machineIdentifier: String,
        processorCount: Int,
        activeProcessorCount: Int,
        physicalMemoryBytes: UInt64,
        availableMemoryBytes: UInt64,
        residentMemoryBytes: UInt64,
        gpuName: String = "unknown",
        gpuRecommendedWorkingSetBytes: UInt64 = 0,
        availableStorageBytes: UInt64,
        measuredStorageWriteBytesPerSecond: Double? = nil,
        thermalState: String = "unknown",
        lowPowerMode: Bool = false,
        memoryPressure: String = "normal",
        cameraHardwareCost: Double? = nil,
        cameraSystemPressureCost: Double? = nil,
        droppedFrameCount: UInt64 = 0,
        writerBackPressureCount: UInt64 = 0,
        codecs: [RuntimeCodecCapability] = []
    ) {
        self.machineIdentifier = machineIdentifier
        self.processorCount = max(1, processorCount)
        self.activeProcessorCount = max(1, activeProcessorCount)
        self.physicalMemoryBytes = physicalMemoryBytes
        self.availableMemoryBytes = availableMemoryBytes
        self.residentMemoryBytes = residentMemoryBytes
        self.gpuName = gpuName
        self.gpuRecommendedWorkingSetBytes = gpuRecommendedWorkingSetBytes
        self.availableStorageBytes = availableStorageBytes
        self.measuredStorageWriteBytesPerSecond = measuredStorageWriteBytesPerSecond
        self.thermalState = thermalState
        self.lowPowerMode = lowPowerMode
        self.memoryPressure = memoryPressure
        self.cameraHardwareCost = cameraHardwareCost
        self.cameraSystemPressureCost = cameraSystemPressureCost
        self.droppedFrameCount = droppedFrameCount
        self.writerBackPressureCount = writerBackPressureCount
        self.codecs = codecs
    }

    public var diagnosticFields: [String: String] {
        [
            "machine_identifier": machineIdentifier,
            "processor_count": String(processorCount),
            "active_processor_count": String(activeProcessorCount),
            "physical_memory_bytes": String(physicalMemoryBytes),
            "available_memory_bytes": String(availableMemoryBytes),
            "resident_memory_bytes": String(residentMemoryBytes),
            "gpu_name": gpuName,
            "gpu_recommended_working_set_bytes": String(gpuRecommendedWorkingSetBytes),
            "available_storage_bytes": String(availableStorageBytes),
            "measured_storage_write_bytes_per_second": measuredStorageWriteBytesPerSecond.map {
                String(format: "%.1f", $0)
            } ?? "unknown",
            "thermal_state": thermalState,
            "low_power_mode": String(lowPowerMode),
            "memory_pressure": memoryPressure,
            "camera_hardware_cost": cameraHardwareCost.map { String(format: "%.4f", $0) } ?? "unknown",
            "camera_system_pressure_cost": cameraSystemPressureCost.map { String(format: "%.4f", $0) } ?? "unknown",
            "dropped_frame_count": String(droppedFrameCount),
            "writer_back_pressure_count": String(writerBackPressureCount),
            "codec_capabilities": codecs.map {
                "\($0.codec):encode=\($0.hardwareEncode),decode=\($0.hardwareDecode)"
            }.joined(separator: "|")
        ]
    }

    public func withCaptureMetrics(
        cameraHardwareCost: Double?,
        cameraSystemPressureCost: Double?,
        droppedFrameCount: UInt64,
        writerBackPressureCount: UInt64
    ) -> Self {
        Self(
            machineIdentifier: machineIdentifier,
            processorCount: processorCount,
            activeProcessorCount: activeProcessorCount,
            physicalMemoryBytes: physicalMemoryBytes,
            availableMemoryBytes: availableMemoryBytes,
            residentMemoryBytes: residentMemoryBytes,
            gpuName: gpuName,
            gpuRecommendedWorkingSetBytes: gpuRecommendedWorkingSetBytes,
            availableStorageBytes: availableStorageBytes,
            measuredStorageWriteBytesPerSecond: measuredStorageWriteBytesPerSecond,
            thermalState: thermalState,
            lowPowerMode: lowPowerMode,
            memoryPressure: memoryPressure,
            cameraHardwareCost: cameraHardwareCost,
            cameraSystemPressureCost: cameraSystemPressureCost,
            droppedFrameCount: droppedFrameCount,
            writerBackPressureCount: writerBackPressureCount,
            codecs: codecs
        )
    }

    public func withRuntimeState(
        availableMemoryBytes: UInt64,
        residentMemoryBytes: UInt64,
        thermalState: String,
        lowPowerMode: Bool,
        memoryPressure: String
    ) -> Self {
        Self(
            machineIdentifier: machineIdentifier,
            processorCount: processorCount,
            activeProcessorCount: activeProcessorCount,
            physicalMemoryBytes: physicalMemoryBytes,
            availableMemoryBytes: availableMemoryBytes,
            residentMemoryBytes: residentMemoryBytes,
            gpuName: gpuName,
            gpuRecommendedWorkingSetBytes: gpuRecommendedWorkingSetBytes,
            availableStorageBytes: availableStorageBytes,
            measuredStorageWriteBytesPerSecond: measuredStorageWriteBytesPerSecond,
            thermalState: thermalState,
            lowPowerMode: lowPowerMode,
            memoryPressure: memoryPressure,
            cameraHardwareCost: cameraHardwareCost,
            cameraSystemPressureCost: cameraSystemPressureCost,
            droppedFrameCount: droppedFrameCount,
            writerBackPressureCount: writerBackPressureCount,
            codecs: codecs
        )
    }
}

public enum ResourceFeature: String, Codable, CaseIterable, Sendable {
    case multiCameraCapture
    case multiPhotoCapture
    case dualEncoding
    case fourKVideo
    case highFrameRate
    case expensiveProcessing
    case previewAnalysis
    case lutProcessing
}

public enum ResourceTier: String, Codable, Sendable {
    case maximum
    case balanced
    case resolutionPriority
    case survival
}

public struct ResourceAllocationPlan: Codable, Equatable, Sendable {
    public let tier: ResourceTier
    public let allowedFeatures: Set<ResourceFeature>
    public let preferredBufferedFrames: Int
    public let cacheMemoryLimitBytes: UInt64
    public let maximumConcurrentEncoders: Int
    public let reasons: [String]

    public init(
        tier: ResourceTier,
        allowedFeatures: Set<ResourceFeature>,
        preferredBufferedFrames: Int,
        cacheMemoryLimitBytes: UInt64,
        maximumConcurrentEncoders: Int,
        reasons: [String]
    ) {
        self.tier = tier
        self.allowedFeatures = allowedFeatures
        self.preferredBufferedFrames = max(2, preferredBufferedFrames)
        self.cacheMemoryLimitBytes = cacheMemoryLimitBytes
        self.maximumConcurrentEncoders = max(1, maximumConcurrentEncoders)
        self.reasons = reasons
    }

    public func allows(_ feature: ResourceFeature) -> Bool {
        allowedFeatures.contains(feature)
    }

    public var diagnosticFields: [String: String] {
        [
            "tier": tier.rawValue,
            "allowed_features": ResourceFeature.allCases
                .filter(allows)
                .map(\.rawValue)
                .joined(separator: ","),
            "preferred_buffered_frames": String(preferredBufferedFrames),
            "cache_memory_limit_bytes": String(cacheMemoryLimitBytes),
            "maximum_concurrent_encoders": String(maximumConcurrentEncoders),
            "reasons": reasons.joined(separator: "|")
        ]
    }

    public var readbackValue: String {
        [
            "tier=\(tier.rawValue)",
            "bufferedFrames=\(preferredBufferedFrames)",
            "cacheBytes=\(cacheMemoryLimitBytes)",
            "encoders=\(maximumConcurrentEncoders)",
            "allowed=\(ResourceFeature.allCases.filter(allows).map(\.rawValue).joined(separator: ","))",
            "reason=\(reasons.joined(separator: ",").replacingOccurrences(of: ";", with: ","))"
        ].joined(separator: ";")
    }
}

public enum ResourceFeatureGate {
    private static let minimumStorageBytes = UInt64(512 * 1_024 * 1_024)
    private static let slowStorageBytesPerSecond = 8.0 * 1_024 * 1_024

    public static func plan(
        snapshot: RuntimeResourceSnapshot,
        profile: DeviceResourceProfile
    ) -> ResourceAllocationPlan {
        var tier: ResourceTier = .maximum
        var allowed = Set(ResourceFeature.allCases)
        var reasons: [String] = ["profile=\(profile.resourceClass)"]

        let thermal = snapshot.thermalState.lowercased()
        let memoryPressure = snapshot.memoryPressure.lowercased()
        let storageConstrained = snapshot.availableStorageBytes > 0
            && snapshot.availableStorageBytes < minimumStorageBytes
        let storageSlow = snapshot.measuredStorageWriteBytesPerSecond.map {
            $0 < slowStorageBytesPerSecond
        } ?? false

        if snapshot.lowPowerMode || thermal == "fair" {
            tier = .balanced
            reasons.append(snapshot.lowPowerMode ? "low_power_mode" : "thermal_fair")
        }
        if thermal == "serious" || memoryPressure == "warning" || storageSlow {
            tier = .resolutionPriority
            reasons.append(
                thermal == "serious" ? "thermal_serious" : memoryPressure == "warning"
                    ? "memory_warning" : "storage_write_slow"
            )
        }
        if thermal == "critical" || memoryPressure == "critical" || storageConstrained {
            tier = .survival
            reasons.append(
                thermal == "critical" ? "thermal_critical" : memoryPressure == "critical"
                    ? "memory_critical" : "storage_low"
            )
        }

        switch tier {
        case .maximum:
            break
        case .balanced:
            allowed.subtract([
                .highFrameRate,
                .expensiveProcessing,
                .previewAnalysis
            ])
        case .resolutionPriority:
            allowed.subtract([
                .highFrameRate,
                .expensiveProcessing,
                .previewAnalysis,
                .lutProcessing
            ])
        case .survival:
            allowed.subtract([
                .multiCameraCapture,
                .multiPhotoCapture,
                .dualEncoding,
                .fourKVideo,
                .highFrameRate,
                .expensiveProcessing,
                .previewAnalysis,
                .lutProcessing
            ])
        }

        let availableMemory = snapshot.availableMemoryBytes > 0
            ? snapshot.availableMemoryBytes
            : snapshot.physicalMemoryBytes
        let cacheFraction = min(max(profile.cacheMemoryFraction, 0.02), 0.25)
        let cacheLimit = UInt64(Double(availableMemory) * cacheFraction)
        let hardwareEncoderCount = snapshot.codecs.filter(\.hardwareEncode).count
        let encoderLimit = tier == .survival
            ? 1
            : min(2, max(1, hardwareEncoderCount))

        return ResourceAllocationPlan(
            tier: tier,
            allowedFeatures: allowed,
            preferredBufferedFrames: min(
                max(2, profile.preferredBufferedFrames),
                max(2, snapshot.activeProcessorCount * 2)
            ),
            cacheMemoryLimitBytes: max(4 * 1_024 * 1_024, cacheLimit),
            maximumConcurrentEncoders: encoderLimit,
            reasons: reasons
        )
    }
}
