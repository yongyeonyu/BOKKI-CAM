import CameraCore

public struct SensorFrameRateRange: Codable, Equatable, Hashable, Sendable {
    public let minimum: Double
    public let maximum: Double

    public init(minimum: Double, maximum: Double) {
        self.minimum = max(0, minimum)
        self.maximum = max(self.minimum, maximum)
    }

    public func contains(_ frameRate: Double) -> Bool {
        frameRate.isFinite && frameRate >= minimum && frameRate <= maximum
    }
}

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
    public let frameRateRanges: [SensorFrameRateRange]

    public init(
        id: String,
        width: Int,
        height: Int,
        minimumFrameRate: Double,
        maximumFrameRate: Double,
        supportsHDR: Bool = false,
        supportsMultiCam: Bool = false,
        bitDepth: Int = 8,
        supportsStabilization: Bool = false,
        frameRateRanges: [SensorFrameRateRange] = []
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
        self.frameRateRanges = frameRateRanges.filter { $0.maximum > 0 }
    }

    private enum CodingKeys: String, CodingKey {
        case id, width, height, minimumFrameRate, maximumFrameRate, supportsHDR
        case supportsMultiCam, bitDepth, supportsStabilization, frameRateRanges
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try values.decode(String.self, forKey: .id),
            width: try values.decode(Int.self, forKey: .width),
            height: try values.decode(Int.self, forKey: .height),
            minimumFrameRate: try values.decode(Double.self, forKey: .minimumFrameRate),
            maximumFrameRate: try values.decode(Double.self, forKey: .maximumFrameRate),
            supportsHDR: try values.decodeIfPresent(Bool.self, forKey: .supportsHDR) ?? false,
            supportsMultiCam: try values.decodeIfPresent(Bool.self, forKey: .supportsMultiCam) ?? false,
            bitDepth: try values.decodeIfPresent(Int.self, forKey: .bitDepth) ?? 8,
            supportsStabilization: try values.decodeIfPresent(Bool.self, forKey: .supportsStabilization) ?? false,
            frameRateRanges: try values.decodeIfPresent([SensorFrameRateRange].self, forKey: .frameRateRanges) ?? []
        )
    }

    public var pixelArea: Int64 { Int64(width) * Int64(height) }

    public func supports(frameRate: Double) -> Bool {
        guard frameRate.isFinite else { return false }
        if !frameRateRanges.isEmpty { return frameRateRanges.contains { $0.contains(frameRate) } }
        return frameRate >= minimumFrameRate && frameRate <= maximumFrameRate
    }

    public func nearestSupportedFrameRate(to requested: Double) -> Double? {
        guard requested.isFinite, maximumFrameRate > 0 else { return nil }
        if frameRateRanges.isEmpty {
            return min(max(requested, minimumFrameRate), maximumFrameRate)
        }
        return frameRateRanges
            .map { min(max(requested, $0.minimum), $0.maximum) }
            .min { abs($0 - requested) < abs($1 - requested) }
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

/// The requested format for one stream. Front and back requests are negotiated
/// independently because MultiCam devices do not guarantee matching formats or
/// frame-rate ranges across their sensors.
public struct SensorVideoRequest: Codable, Equatable, Sendable {
    public let width: Int?
    public let height: Int?
    public let frameRate: Double

    public init(width: Int? = nil, height: Int? = nil, frameRate: Double) {
        self.width = width.map { max(1, $0) }
        self.height = height.map { max(1, $0) }
        self.frameRate = frameRate
    }
}

public struct DualSensorVideoSelection: Codable, Equatable, Sendable {
    public let front: SensorVideoMode
    public let back: SensorVideoMode
    public let requestedFrameRate: Double
    public let requestedBackFrameRate: Double
    public let fallbackReasons: [String]

    public init(
        front: SensorVideoMode,
        back: SensorVideoMode,
        requestedFrameRate: Double,
        requestedBackFrameRate: Double? = nil,
        fallbackReasons: [String] = []
    ) {
        self.front = front
        self.back = back
        self.requestedFrameRate = requestedFrameRate
        self.requestedBackFrameRate = requestedBackFrameRate ?? requestedFrameRate
        self.fallbackReasons = fallbackReasons
    }

    private enum CodingKeys: String, CodingKey {
        case front, back, requestedFrameRate, requestedBackFrameRate, fallbackReasons
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let requestedFrameRate = try values.decode(Double.self, forKey: .requestedFrameRate)
        self.init(
            front: try values.decode(SensorVideoMode.self, forKey: .front),
            back: try values.decode(SensorVideoMode.self, forKey: .back),
            requestedFrameRate: requestedFrameRate,
            requestedBackFrameRate: try values.decodeIfPresent(
                Double.self,
                forKey: .requestedBackFrameRate
            ) ?? requestedFrameRate,
            fallbackReasons: try values.decodeIfPresent([String].self, forKey: .fallbackReasons) ?? []
        )
    }

    public var didFallback: Bool { !fallbackReasons.isEmpty }
}

/// Negotiates independently selectable modes without touching AVCaptureDevice.
/// The capture layer applies each returned format and frame duration. A shared
/// request overload remains for callers that intentionally want one request on
/// both streams.
public struct DualSensorVideoNegotiator: Sendable {
    public init() {}

    public func negotiate(
        front: SensorVideoCapability,
        back: SensorVideoCapability,
        frontRequest: SensorVideoRequest,
        backRequest: SensorVideoRequest,
        requiringMultiCam: Bool = true
    ) -> DualSensorVideoSelection? {
        guard frontRequest.frameRate.isFinite, frontRequest.frameRate > 0,
              backRequest.frameRate.isFinite, backRequest.frameRate > 0,
              let frontSelection = select(
                  capability: front,
                  request: frontRequest,
                  requiringMultiCam: requiringMultiCam
              ),
              let backSelection = select(
                  capability: back,
                  request: backRequest,
                  requiringMultiCam: requiringMultiCam
              ) else { return nil }

        var fallbackReasons: [String] = []
        if frontSelection.didFallbackResolution {
            fallbackReasons.append("front_resolution_fallback")
        }
        if frontSelection.didFallbackFrameRate {
            fallbackReasons.append("front_frame_rate_fallback")
        }
        if backSelection.didFallbackResolution {
            fallbackReasons.append("back_resolution_fallback")
        }
        if backSelection.didFallbackFrameRate {
            fallbackReasons.append("back_frame_rate_fallback")
        }
        return DualSensorVideoSelection(
            front: frontSelection.mode,
            back: backSelection.mode,
            requestedFrameRate: frontRequest.frameRate,
            requestedBackFrameRate: backRequest.frameRate,
            fallbackReasons: fallbackReasons
        )
    }

    public func negotiate(
        front: SensorVideoCapability,
        back: SensorVideoCapability,
        requestedWidth: Int?,
        requestedHeight: Int?,
        requestedFrameRate: Double,
        requiringMultiCam: Bool = true
    ) -> DualSensorVideoSelection? {
        let request = SensorVideoRequest(
            width: requestedWidth,
            height: requestedHeight,
            frameRate: requestedFrameRate
        )
        return negotiate(
            front: front,
            back: back,
            frontRequest: request,
            backRequest: request,
            requiringMultiCam: requiringMultiCam
        )
    }

    private struct Candidate {
        let mode: SensorVideoMode
        let exactResolution: Bool
        let exactFrameRate: Bool
        let requestedResolutionDistance: Int64
    }

    private func select(
        capability: SensorVideoCapability,
        request: SensorVideoRequest,
        requiringMultiCam: Bool
    ) -> (mode: SensorVideoMode, didFallbackResolution: Bool, didFallbackFrameRate: Bool)? {
        let requestedWidth = request.width
        let requestedHeight = request.height
        let formats = capability.formats(requiringMultiCam: requiringMultiCam)
        let candidates = formats.compactMap { format -> Candidate? in
            let exactResolution =
                (requestedWidth.map { format.width == $0 } ?? true)
                && (requestedHeight.map { format.height == $0 } ?? true)
            let withinRequestedResolution: Bool
            if let requestedWidth, let requestedHeight {
                withinRequestedResolution = format.width <= requestedWidth && format.height <= requestedHeight
            } else {
                withinRequestedResolution = true
            }
            guard withinRequestedResolution,
                  let frameRate = selectedFrameRate(for: format, requested: request.frameRate) else {
                return nil
            }
            let requestedPixels = Int64(requestedWidth ?? format.width) * Int64(requestedHeight ?? format.height)
            let distance = max(0, requestedPixels - format.pixelArea)
            return Candidate(
                mode: SensorVideoMode(
                    formatID: format.id,
                    width: format.width,
                    height: format.height,
                    frameRate: frameRate,
                    supportsHDR: format.supportsHDR,
                    bitDepth: format.bitDepth
                ),
                exactResolution: exactResolution,
                exactFrameRate: format.supports(frameRate: request.frameRate),
                requestedResolutionDistance: distance
            )
        }
        guard let selected = candidates.sorted(by: candidatePrecedes).first else { return nil }
        return (
            selected.mode,
            !selected.exactResolution,
            !selected.exactFrameRate || selected.mode.frameRate != request.frameRate
        )
    }

    private func candidatePrecedes(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
        if lhs.exactResolution != rhs.exactResolution { return lhs.exactResolution }
        if lhs.mode.pixelArea != rhs.mode.pixelArea {
            return lhs.mode.pixelArea > rhs.mode.pixelArea
        }
        if lhs.requestedResolutionDistance != rhs.requestedResolutionDistance {
            return lhs.requestedResolutionDistance < rhs.requestedResolutionDistance
        }
        if lhs.exactFrameRate != rhs.exactFrameRate { return lhs.exactFrameRate }
        return lhs.mode.frameRate > rhs.mode.frameRate
    }

    private func selectedFrameRate(for format: SensorVideoFormat, requested: Double) -> Double? {
        guard requested.isFinite, requested > 0 else { return nil }
        if format.supports(frameRate: requested) { return requested }
        if format.frameRateRanges.isEmpty {
            return min(max(requested, format.minimumFrameRate), format.maximumFrameRate)
        }
        let lowerRates = format.frameRateRanges
            .filter { $0.minimum <= requested }
            .map { min(requested, $0.maximum) }
        if let lower = lowerRates.max() { return lower }
        return format.frameRateRanges.map(\.minimum).min()
    }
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
