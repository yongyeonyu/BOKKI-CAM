import CameraContracts

public enum CaptureStabilization: String, CaseIterable, Hashable, Sendable {
    case off
    case standard
    case cinematic
    case auto
}

public enum ShakeStabilizationStrength: String, CaseIterable, Codable, Sendable {
    case off
    case low
    case medium
    case high

    public var isEnabled: Bool { self != .off }

    public func next() -> Self {
        switch self {
        case .off: .low
        case .low: .medium
        case .medium: .high
        case .high: .off
        }
    }

    public var displayName: String {
        switch self {
        case .off: "Off"
        case .low: "5%"
        case .medium: "10%"
        case .high: "15%"
        }
    }
}

public enum VideoConnectionStabilizationPreference: String, Sendable {
    case off
    case standard
    case cinematic
    case cinematicExtended
    case automatic
}

public enum VideoModeStabilizationPolicy {
    public static func movieOutputPreference(
        for mode: CameraMode,
        horizonLockEnabled: Bool,
        shakeStrength: ShakeStabilizationStrength,
        fallback: CaptureStabilization
    ) -> VideoConnectionStabilizationPreference {
        if mode == .cinematic || mode == .spatialVideo {
            return .cinematicExtended
        }
        return modeOverride(
            for: mode,
            horizonLockEnabled: horizonLockEnabled,
            shakeStrength: shakeStrength
        ) ?? configuredPreference(fallback)
    }

    public static func videoDataOutputPreference(
        for mode: CameraMode,
        horizonLockEnabled: Bool,
        shakeStrength: ShakeStabilizationStrength,
        configured: CaptureStabilization?
    ) -> VideoConnectionStabilizationPreference? {
        if let override = modeOverride(
            for: mode,
            horizonLockEnabled: horizonLockEnabled,
            shakeStrength: shakeStrength
        ) {
            return override
        }
        return configured.map(configuredPreference)
    }

    private static func modeOverride(
        for mode: CameraMode,
        horizonLockEnabled: Bool,
        shakeStrength: ShakeStabilizationStrength
    ) -> VideoConnectionStabilizationPreference? {
        if mode == .video, horizonLockEnabled { return .off }
        guard mode == .video, shakeStrength.isEnabled else { return nil }
        switch shakeStrength {
        case .off: return .off
        case .low: return .standard
        case .medium: return .cinematic
        case .high: return .cinematicExtended
        }
    }

    private static func configuredPreference(
        _ configured: CaptureStabilization
    ) -> VideoConnectionStabilizationPreference {
        switch configured {
        case .off: return .off
        case .standard: return .standard
        case .cinematic: return .cinematic
        case .auto: return .automatic
        }
    }
}
