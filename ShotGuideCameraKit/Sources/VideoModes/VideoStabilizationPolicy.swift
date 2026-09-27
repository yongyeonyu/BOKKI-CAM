import CameraContracts

public enum CaptureStabilization: String, Codable, CaseIterable, Hashable, Sendable {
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
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        }
    }
}

/// User-facing stabilization choice for the general Video camera mode.
/// `nil` is intentionally represented by the settings model for migration of
/// documents written before this choice existed.
public enum VideoStabilizationChoice: String, Codable, CaseIterable, Hashable, Sendable {
    case off
    case auto
    case low
    case medium
    case high
    case action
}

public enum VideoConnectionStabilizationPreference: String, Sendable {
    case off
    case standard
    case cinematic
    case cinematicExtended
    case cinematicExtendedEnhanced
    case automatic
}

public enum ActionHorizonLockStatus: Equatable, Sendable {
    case available
    case unsupported(reason: String)
}

public enum VideoModeStabilizationPolicy {
    public static func actionHorizonLockStatus(horizonLockEnabled: Bool) -> ActionHorizonLockStatus {
        guard horizonLockEnabled else { return .available }
        return .unsupported(reason: "Action stabilization with Horizon Lock has not been validated; existing settings must be preserved.")
    }

    public static func movieOutputPreference(
        for mode: CameraMode,
        horizonLockEnabled: Bool,
        shakeStrength: ShakeStabilizationStrength,
        fallback: CaptureStabilization,
        choice: VideoStabilizationChoice? = nil
    ) -> VideoConnectionStabilizationPreference {
        if mode == .cinematic || mode == .spatialVideo {
            return .cinematicExtended
        }
        if mode == .video, horizonLockEnabled { return .off }
        if mode == .video, let choice {
            return preference(for: choice)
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
        configured: CaptureStabilization?,
        choice: VideoStabilizationChoice? = nil
    ) -> VideoConnectionStabilizationPreference? {
        if mode == .video, horizonLockEnabled { return .off }
        if mode == .video, let choice { return preference(for: choice) }
        if let override = modeOverride(
            for: mode,
            horizonLockEnabled: horizonLockEnabled,
            shakeStrength: shakeStrength
        ) {
            return override
        }
        return configured.map(configuredPreference)
    }

    public static func preference(for choice: VideoStabilizationChoice) -> VideoConnectionStabilizationPreference {
        switch choice {
        case .off: .off
        case .auto: .automatic
        case .low: .standard
        case .medium: .cinematic
        case .high: .cinematicExtended
        case .action: .cinematicExtendedEnhanced
        }
    }

    private static func modeOverride(
        for mode: CameraMode,
        horizonLockEnabled: Bool,
        shakeStrength: ShakeStabilizationStrength
    ) -> VideoConnectionStabilizationPreference? {
        if (mode == .video || mode == .cinematic), horizonLockEnabled { return .off }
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
