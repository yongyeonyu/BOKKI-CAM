import CameraCore

/// A format discovered from one physical sensor.  The discovery layer maps
/// AVFoundation formats into this value so policy decisions stay testable and
/// free of capture-session side effects.
public struct SensorVideoFormat: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let width: Int
    public let height: Int
    public let minimumFrameRate: Double
    public let maximumFrameRate: Double
    public let supportsHDR: Bool
    public let supportsMultiCam: Bool
    public let bitDepth: Int
    public let supportsStabilization: Bool

    public init(
        id: String,
        width: Int,
        height: Int,
        minimumFrameRate: Double,
        maximumFrameRate: Double,
        supportsHDR: Bool = false,
        supportsMultiCam: Bool = false,
        bitDepth: Int = 8,
        supportsStabilization: Bool = false
    ) {
        self.id = id
        self.width = max(1, width)
        self.height = max(1, height)
        self.minimumFrameRate = max(0, minimumFrameRate)
        self.maximumFrameRate = max(self.minimumFrameRate, maximumFrameRate)
        self.supportsHDR = supportsHDR
        self.supportsMultiCam = supportsMultiCam
        self.bitDepth = max(8, bitDepth)
        self.supportsStabilization = supportsStabilization
    }

    public var pixelArea: Int64 { Int64(width) * Int64(height) }

    public func supports(frameRate: Double) -> Bool {
        frameRate.isFinite && frameRate >= minimumFrameRate && frameRate <= maximumFrameRate
    }
}

public struct SensorVideoMode: Codable, Equatable, Hashable, Sendable {
    public let formatID: String
    public let width: Int
    public let height: Int
    public let frameRate: Double
    public let supportsHDR: Bool
    public let bitDepth: Int

    public init(
        formatID: String,
        width: Int,
        height: Int,
        frameRate: Double,
        supportsHDR: Bool = false,
        bitDepth: Int = 8
    ) {
        self.formatID = formatID
        self.width = width
        self.height = height
        self.frameRate = frameRate
        self.supportsHDR = supportsHDR
        self.bitDepth = bitDepth
    }

    public var pixelArea: Int64 { Int64(width) * Int64(height) }
}

public enum SensorVideoSelectionPolicy: String, Codable, CaseIterable, Sendable {
    case maximumResolution
    case maximumFrameRate
    case balanced
    case manual
}

/// Runtime capability for one physical camera.  Virtual-device constituents
/// must be flattened by the discovery layer before creating this value.
public struct SensorVideoCapability: Codable, Equatable, Sendable {
    public let deviceID: String
    public let position: CameraPosition
    public let lensKind: CameraLensKind
    public let formats: [SensorVideoFormat]

    public init(
        deviceID: String,
        position: CameraPosition,
        lensKind: CameraLensKind,
        formats: [SensorVideoFormat]
    ) {
        self.deviceID = deviceID
        self.position = position
        self.lensKind = lensKind
        self.formats = formats.filter { $0.maximumFrameRate > 0 }
    }

    public func formats(requiringMultiCam: Bool) -> [SensorVideoFormat] {
        requiringMultiCam ? formats.filter(\.supportsMultiCam) : formats
    }

    /// Maximum resolution means the largest pixel area and, for that format,
    /// the highest supported frame rate.  It is intentionally distinct from
    /// the maximum-FPS mode because a sensor commonly has different maxima.
    public func maximumResolutionMode(requiringMultiCam: Bool = false) -> SensorVideoMode? {
        bestFormat(from: formats(requiringMultiCam: requiringMultiCam), by: { lhs, rhs in
            lhs.pixelArea != rhs.pixelArea
                ? lhs.pixelArea > rhs.pixelArea
                : lhs.maximumFrameRate > rhs.maximumFrameRate
        }).map { mode(for: $0, frameRate: $0.maximumFrameRate) }
    }

    /// Maximum FPS means the highest supported rate and, for that rate, the
    /// largest format that can actually sustain it.
    public func maximumFrameRateMode(requiringMultiCam: Bool = false) -> SensorVideoMode? {
        bestFormat(from: formats(requiringMultiCam: requiringMultiCam), by: { lhs, rhs in
            lhs.maximumFrameRate != rhs.maximumFrameRate
                ? lhs.maximumFrameRate > rhs.maximumFrameRate
                : lhs.pixelArea > rhs.pixelArea
        }).map { mode(for: $0, frameRate: $0.maximumFrameRate) }
    }

    /// Returns non-dominated format/rate choices.  A candidate is dominated
    /// when another format has at least as many pixels and at least as much
    /// frame rate, with one strictly greater.
    public func paretoFrontier(requiringMultiCam: Bool = false) -> [SensorVideoMode] {
        let candidates = formats(requiringMultiCam: requiringMultiCam).map {
            mode(for: $0, frameRate: $0.maximumFrameRate)
        }
        return candidates
            .filter { candidate in
                !candidates.contains { other in
                    let noWorse = other.pixelArea >= candidate.pixelArea
                        && other.frameRate >= candidate.frameRate
                    let strictlyBetter = other.pixelArea > candidate.pixelArea
                        || other.frameRate > candidate.frameRate
                    return other != candidate && noWorse && strictlyBetter
                }
            }
            .sorted {
                if $0.pixelArea == $1.pixelArea { return $0.frameRate > $1.frameRate }
                return $0.pixelArea > $1.pixelArea
            }
    }

    public func select(
        policy: SensorVideoSelectionPolicy,
        requestedWidth: Int? = nil,
        requestedHeight: Int? = nil,
        requestedFrameRate: Double? = nil,
        requiringMultiCam: Bool = false
    ) -> SensorVideoMode? {
        let candidates = formats(requiringMultiCam: requiringMultiCam)
        guard !candidates.isEmpty else { return nil }

        switch policy {
        case .maximumResolution:
            return maximumResolutionMode(requiringMultiCam: requiringMultiCam)
        case .maximumFrameRate:
            return maximumFrameRateMode(requiringMultiCam: requiringMultiCam)
        case .balanced:
            return paretoFrontier(requiringMultiCam: requiringMultiCam).first
        case .manual:
            let width = requestedWidth ?? 0
            let height = requestedHeight ?? 0
            let rate = requestedFrameRate ?? 0
            return candidates
                .filter { format in
                    (width == 0 || format.width == width)
                        && (height == 0 || format.height == height)
                        && (rate == 0 || format.supports(frameRate: rate))
                }
                .sorted {
                    if $0.pixelArea == $1.pixelArea { return $0.maximumFrameRate > $1.maximumFrameRate }
                    return $0.pixelArea > $1.pixelArea
                }
                .first
                .map { mode(for: $0, frameRate: rate > 0 ? rate : $0.maximumFrameRate) }
        }
    }

    private func bestFormat(
        from formats: [SensorVideoFormat],
        by areInIncreasingOrder: (SensorVideoFormat, SensorVideoFormat) -> Bool
    ) -> SensorVideoFormat? {
        formats.max(by: { !areInIncreasingOrder($0, $1) })
    }

    private func mode(for format: SensorVideoFormat, frameRate: Double) -> SensorVideoMode {
        SensorVideoMode(
            formatID: format.id,
            width: format.width,
            height: format.height,
            frameRate: min(max(frameRate, format.minimumFrameRate), format.maximumFrameRate),
            supportsHDR: format.supportsHDR,
            bitDepth: format.bitDepth
        )
    }
}

public enum VideoPerformancePolicy: String, Codable, CaseIterable, Hashable, Sendable {
    case automatic
    case resolutionAndFrameRatePriority
    case qualityPriority
    case manual
}

public enum VideoEncodingQualityFloor: String, Codable, CaseIterable, Hashable, Sendable {
    case high
    case balanced
    case economy

    public var bitrateMultiplier: Double {
        switch self {
        case .high: 1
        case .balanced: 0.82
        case .economy: 0.65
        }
    }
}

public enum DualVideoCodec: String, Codable, CaseIterable, Sendable {
    case h264
    case hevc
    case av1
}

public struct PerStreamEncodingProfile: Codable, Equatable, Sendable {
    public let streamID: String
    public let deviceID: String
    public let formatID: String
    public let width: Int
    public let height: Int
    public let frameRate: Double
    public let codec: DualVideoCodec
    public let bitDepth: Int
    public let hdrEnabled: Bool
    public let targetBitrateMbps: Double
    public let minimumQuality: VideoEncodingQualityFloor

    public init(
        streamID: String,
        deviceID: String,
        formatID: String,
        width: Int,
        height: Int,
        frameRate: Double,
        codec: DualVideoCodec = .hevc,
        bitDepth: Int = 8,
        hdrEnabled: Bool = false,
        targetBitrateMbps: Double,
        minimumQuality: VideoEncodingQualityFloor = .high
    ) {
        self.streamID = streamID
        self.deviceID = deviceID
        self.formatID = formatID
        self.width = max(1, width)
        self.height = max(1, height)
        self.frameRate = max(1, frameRate)
        self.codec = codec
        self.bitDepth = max(8, bitDepth)
        self.hdrEnabled = hdrEnabled
        self.targetBitrateMbps = max(0, targetBitrateMbps)
        self.minimumQuality = minimumQuality
    }

    public func applying(quality: VideoEncodingQualityFloor) -> Self {
        Self(
            streamID: streamID,
            deviceID: deviceID,
            formatID: formatID,
            width: width,
            height: height,
            frameRate: frameRate,
            codec: codec,
            bitDepth: bitDepth,
            hdrEnabled: hdrEnabled,
            targetBitrateMbps: targetBitrateMbps * quality.bitrateMultiplier,
            minimumQuality: quality
        )
    }
}

public struct VideoQualityPolicyDecision: Codable, Equatable, Sendable {
    public let requested: VideoPerformancePolicy
    public let appliedQuality: VideoEncodingQualityFloor
    public let front: PerStreamEncodingProfile
    public let back: PerStreamEncodingProfile
    public let keepsResolutionAndFrameRate: Bool
    public let shouldSafelyFinish: Bool
    public let reasons: [String]

    public init(
        requested: VideoPerformancePolicy,
        appliedQuality: VideoEncodingQualityFloor,
        front: PerStreamEncodingProfile,
        back: PerStreamEncodingProfile,
        keepsResolutionAndFrameRate: Bool,
        shouldSafelyFinish: Bool,
        reasons: [String] = []
    ) {
        self.requested = requested
        self.appliedQuality = appliedQuality
        self.front = front
        self.back = back
        self.keepsResolutionAndFrameRate = keepsResolutionAndFrameRate
        self.shouldSafelyFinish = shouldSafelyFinish
        self.reasons = reasons
    }
}

/// Adjusts only the encoding quality first.  Capture format/FPS changes are
/// deliberately outside this pure policy and can only happen before a clip.
public struct DualVideoQualityPolicy: Sendable {
    public init() {}

    public func decide(
        policy: VideoPerformancePolicy,
        requestedFloor: VideoEncodingQualityFloor = .high,
        resource: DualCaptureResourceSnapshot,
        front: PerStreamEncodingProfile,
        back: PerStreamEncodingProfile
    ) -> VideoQualityPolicyDecision {
        var quality = requestedFloor
        var reasons: [String] = []

        if policy == .qualityPriority {
            quality = .high
        } else {
            switch resource.thermalState {
            case .nominal: break
            case .fair:
                quality = minQuality(quality, .balanced)
                reasons.append("thermal_fair")
            case .serious:
                quality = minQuality(quality, .economy)
                reasons.append("thermal_serious")
            case .critical:
                quality = .economy
                reasons.append("thermal_critical")
            }
            if resource.memoryWarning {
                quality = .economy
                reasons.append("memory_warning")
            }
            if resource.encoderBackPressure >= 0.12 || resource.droppedFrameRate >= 0.12 {
                quality = minQuality(quality, .economy)
                reasons.append("encoder_or_frame_pressure")
            }
        }

        let safeFinish = resource.thermalState == .critical || resource.memoryWarning
        let keepsFormat = policy == .resolutionAndFrameRatePriority && !safeFinish
        return VideoQualityPolicyDecision(
            requested: policy,
            appliedQuality: quality,
            front: front.applying(quality: quality),
            back: back.applying(quality: quality),
            keepsResolutionAndFrameRate: keepsFormat,
            shouldSafelyFinish: safeFinish,
            reasons: reasons
        )
    }

    private func minQuality(_ lhs: VideoEncodingQualityFloor, _ rhs: VideoEncodingQualityFloor) -> VideoEncodingQualityFloor {
        let rank: [VideoEncodingQualityFloor: Int] = [.economy: 0, .balanced: 1, .high: 2]
        return rank[lhs, default: 0] < rank[rhs, default: 0] ? lhs : rhs
    }
}

public enum DualEncoderKind: String, Codable, Sendable {
    case hardware
    case software
}

public struct VideoEncoderCapability: Codable, Equatable, Sendable {
    public let codec: DualVideoCodec
    public let supportsHardware: Bool
    public let supportsSoftware: Bool
    public let realtime: Bool
    public let containerSupported: Bool
    public let av1LicenseGatePassed: Bool
    public let av1PerformanceGatePassed: Bool

    public init(
        codec: DualVideoCodec,
        supportsHardware: Bool,
        supportsSoftware: Bool,
        realtime: Bool = true,
        containerSupported: Bool = true,
        av1LicenseGatePassed: Bool = false,
        av1PerformanceGatePassed: Bool = false
    ) {
        self.codec = codec
        self.supportsHardware = supportsHardware
        self.supportsSoftware = supportsSoftware
        self.realtime = realtime
        self.containerSupported = containerSupported
        self.av1LicenseGatePassed = av1LicenseGatePassed
        self.av1PerformanceGatePassed = av1PerformanceGatePassed
    }

    public var isUsable: Bool {
        guard realtime && containerSupported else { return false }
        if codec == .av1 {
            return supportsHardware
                && av1LicenseGatePassed
                && av1PerformanceGatePassed
        }
        return supportsHardware || supportsSoftware
    }

    public func supports(_ kind: DualEncoderKind) -> Bool {
        switch kind {
        case .hardware: return supportsHardware
        case .software: return supportsSoftware
        }
    }
}

public enum DualEncoderTopology: String, Codable, CaseIterable, Hashable, Sendable {
    case automatic
    case hardwareHardware
    case hardwareSoftware
    case softwareHardware
}

public struct DualEncoderTopologyDecision: Codable, Equatable, Sendable {
    public let topology: DualEncoderTopology
    public let frontKind: DualEncoderKind
    public let backKind: DualEncoderKind
    public let frontCodec: DualVideoCodec
    public let backCodec: DualVideoCodec
    public let isSupported: Bool
    public let reason: String?

    public init(
        topology: DualEncoderTopology,
        frontKind: DualEncoderKind,
        backKind: DualEncoderKind,
        frontCodec: DualVideoCodec,
        backCodec: DualVideoCodec,
        isSupported: Bool,
        reason: String? = nil
    ) {
        self.topology = topology
        self.frontKind = frontKind
        self.backKind = backKind
        self.frontCodec = frontCodec
        self.backCodec = backCodec
        self.isSupported = isSupported
        self.reason = reason
    }
}

public struct DualEncoderTopologyPlanner: Sendable {
    public init() {}

    public func choose(
        requested: DualEncoderTopology = .automatic,
        front: [VideoEncoderCapability],
        back: [VideoEncoderCapability]
    ) -> DualEncoderTopologyDecision {
        let frontHardware = usable(front, kind: .hardware)
        let backHardware = usable(back, kind: .hardware)
        let frontSoftware = usable(front, kind: .software)
        let backSoftware = usable(back, kind: .software)

        switch requested {
        case .automatic, .hardwareHardware:
            if let pair = firstPair(frontHardware, backHardware) {
                return decision(.hardwareHardware, .hardware, .hardware, pair.0.codec, pair.1.codec)
            }
            if requested == .automatic, let pair = firstPair(frontHardware, backSoftware) {
                return decision(.hardwareSoftware, .hardware, .software, pair.0.codec, pair.1.codec)
            }
            if requested == .automatic, let pair = firstPair(frontSoftware, backHardware) {
                return decision(.softwareHardware, .software, .hardware, pair.0.codec, pair.1.codec)
            }
            return unavailable(requested, reason: "no_supported_encoder_topology")
        case .hardwareSoftware:
            guard let pair = firstPair(frontHardware, backSoftware) else {
                return unavailable(requested, reason: "hardware_software_pair_unavailable")
            }
            return decision(.hardwareSoftware, .hardware, .software, pair.0.codec, pair.1.codec)
        case .softwareHardware:
            guard let pair = firstPair(frontSoftware, backHardware) else {
                return unavailable(requested, reason: "software_hardware_pair_unavailable")
            }
            return decision(.softwareHardware, .software, .hardware, pair.0.codec, pair.1.codec)
        }
    }

    private func usable(_ capabilities: [VideoEncoderCapability], kind: DualEncoderKind) -> [VideoEncoderCapability] {
        capabilities.filter { $0.isUsable && $0.supports(kind) }
    }

    private func firstPair(
        _ front: [VideoEncoderCapability],
        _ back: [VideoEncoderCapability]
    ) -> (VideoEncoderCapability, VideoEncoderCapability)? {
        guard let front = front.first, let back = back.first else { return nil }
        return (front, back)
    }

    private func decision(
        _ topology: DualEncoderTopology,
        _ frontKind: DualEncoderKind,
        _ backKind: DualEncoderKind,
        _ frontCodec: DualVideoCodec,
        _ backCodec: DualVideoCodec
    ) -> DualEncoderTopologyDecision {
        DualEncoderTopologyDecision(
            topology: topology,
            frontKind: frontKind,
            backKind: backKind,
            frontCodec: frontCodec,
            backCodec: backCodec,
            isSupported: true
        )
    }

    private func unavailable(_ topology: DualEncoderTopology, reason: String) -> DualEncoderTopologyDecision {
        DualEncoderTopologyDecision(
            topology: topology,
            frontKind: .hardware,
            backKind: .hardware,
            frontCodec: .hevc,
            backCodec: .hevc,
            isSupported: false,
            reason: reason
        )
    }
}
