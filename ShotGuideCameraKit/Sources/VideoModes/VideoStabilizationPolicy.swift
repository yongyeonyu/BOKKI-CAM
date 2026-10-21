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

    // STBAUT1011: keep persisted cases decodable, expose one enabled behavior.
    public static let userChoices: [Self] = [.off, .auto]
    public var unified: Self { self == .off ? .off : .auto }
}

public enum VideoConnectionStabilizationPreference: String, Sendable {
    case off
    case standard
    case cinematic
    case cinematicExtended
    case cinematicExtendedEnhanced
    case previewOptimized
    case lowLatency
    case automatic

    public var modeRawValue: Int {
        switch self {
        case .off: 0
        case .standard: 1
        case .cinematic: 2
        case .cinematicExtended: 3
        case .cinematicExtendedEnhanced: 5
        case .previewOptimized: 4
        case .lowLatency: 6
        case .automatic: -1
        }
    }
}

/// A request is not proof of stabilization. Capture UI and diagnostics use the
/// active connection value, including a separately reported unsupported mode.
public struct VideoStabilizationStatus: Equatable, Sendable {
    public let requested: VideoConnectionStabilizationPreference
    public let connectionSupported: Bool
    public let formatSupported: Bool
    public let preferredModeRawValue: Int?
    public let activeModeRawValue: Int?

    public init(requested: VideoConnectionStabilizationPreference,
                connectionSupported: Bool, formatSupported: Bool,
                preferredModeRawValue: Int?, activeModeRawValue: Int?) {
        self.requested = requested
        self.connectionSupported = connectionSupported
        self.formatSupported = formatSupported
        self.preferredModeRawValue = preferredModeRawValue
        self.activeModeRawValue = activeModeRawValue
    }

    public var isSupported: Bool {
        requested == .off || (connectionSupported && formatSupported)
    }

    public var isApplied: Bool {
        guard isSupported, let activeModeRawValue else { return false }
        return requested == .automatic ? activeModeRawValue > 0
            : activeModeRawValue == requested.modeRawValue
    }
}

public enum ActionHorizonLockStatus: Equatable, Sendable {
    case available
    case unsupported(reason: String)
}

public enum VideoModeStabilizationPolicy {
    /// Resolve Auto from the unchanged active format. Never select a lookahead
    /// algorithm, change cadence, or pretend an unsupported format is stabilized.
    public static func automaticPreference(
        supportsLowLatency: Bool, supportsStandard: Bool
    ) -> VideoConnectionStabilizationPreference? {
        if supportsLowLatency { return .lowLatency }
        if supportsStandard { return .standard }
        return nil
    }
    /// These recording families share the explicit user selection. Creator
    /// uses either a single movie connection or two data connections.
    public static func supportsUserChoice(for mode: CameraMode) -> Bool {
        mode == .video || mode == .creator || mode == .dualCapture
    }

    // IP11V1013A: reserve one high-rate source even before a preview consumer
    // attaches, so late LUT loading or removing the consumer cannot break the
    // recording graph or attach a second full-size stream.
    // Audio enhancement, Horizon and time-lapse retain their existing writers.
    public static func requiresSharedHighRateMovieData(
        mode: CameraMode,
        horizonLockEnabled: Bool, timeLapseIntervalSeconds: Double, requestedFPS: Double,
        requestedWidth: Int = 0, requestedHeight: Int = 0,
        requestedLandscapeCropRatio: Double? = nil
    ) -> Bool {
        mode == .video
            && !horizonLockEnabled && timeLapseIntervalSeconds == 0
            && requestedFPS.isFinite && requestedFPS >= 0
            && (requestedFPS == 0 || requestedFPS >= 60
                // OISAU1014A: a full-sensor 12MP/30 stream also loses cadence
                // when MovieFileOutput and the preview tap encode separate inputs.
                || (requestedWidth > 0 && requestedHeight > 0
                    && Double(requestedWidth) * Double(requestedHeight) > 3840 * 2160)
                // SPDOPT1021: a 4K take that needs an aspect crop was re-exported in full after
                // Stop (1.3-2.0 s on A13). The shared writer crops while encoding, so Stop finishes at once.
                || needsWriterAspectCrop(
                    width: requestedWidth, height: requestedHeight, landscapeRatio: requestedLandscapeCropRatio))
    }

    /// SPDOPT1021: true for a 4K-or-larger source whose centre crop to `landscapeRatio` (width / height of the
    /// landscape raster) removes pixels. Below 4K the post-Stop export is under 0.2 s, so it stays on MovieFileOutput.
    public static func needsWriterAspectCrop(width: Int, height: Int, landscapeRatio: Double?) -> Bool {
        guard let landscapeRatio, landscapeRatio.isFinite, landscapeRatio > 0,
              width > 0, height > 0,
              Double(width) * Double(height) >= 3840 * 2160 else { return false }
        let croppedWidth = min(Double(width), Double(height) * landscapeRatio)
        let croppedHeight = min(Double(height), Double(width) / landscapeRatio)
        func even(_ value: Double) -> Int { Int(value / 2) * 2 }
        return even(croppedWidth) < width || even(croppedHeight) < height
    }

    /// ACTPER1005: native preview connections may accept a stabilization
    /// request but remain Off. Display the stabilized data-output frames for
    /// single Video (including a Creator single sensor normalized to Video).
    public static func requiresStabilizedSingleCameraPreview(
        for mode: CameraMode,
        horizonLockEnabled: Bool,
        shakeStrength: ShakeStabilizationStrength,
        fallback: CaptureStabilization,
        choice: VideoStabilizationChoice? = nil
    ) -> Bool {
        guard mode == .video, !horizonLockEnabled else { return false }
        return movieOutputPreference(
            for: mode, horizonLockEnabled: false, shakeStrength: shakeStrength,
            fallback: fallback, choice: choice
        ) != .off
    }

    /// Preview layers have their own supported modes. Auto allows the system
    /// to choose its preview-optimized mode instead of accepting cinematic
    /// capture modes that subsequently stay Off on a preview connection.
    public static func nativePreviewPreference(
        for capturePreference: VideoConnectionStabilizationPreference
    ) -> VideoConnectionStabilizationPreference {
        switch capturePreference {
        case .off: .off
        // ACTLAT1006: preview connections must not inherit cinematic lookahead.
        case .automatic, .lowLatency, .cinematicExtended, .cinematicExtendedEnhanced: .previewOptimized
        default: .automatic
        }
    }

    /// ACTLAT1006: only independent preview samples may use faster hardware EIS.
    /// A recording data output keeps the selected cinematic/Action algorithm.
    public static func previewDataPreference(
        recordingPreference: VideoConnectionStabilizationPreference,
        carriesRecordingSamples: Bool,
        previewSized: Bool,
        supportsPreviewOptimized: Bool,
        supportsLowLatency: Bool,
        supportsStandard: Bool = false
    ) -> VideoConnectionStabilizationPreference {
        guard !carriesRecordingSamples,
              recordingPreference == .cinematicExtendedEnhanced
                || recordingPreference == .cinematicExtended else { return recordingPreference }
        return fastPreviewPreference(previewSized: previewSized,
            supportsPreviewOptimized: supportsPreviewOptimized,
            supportsLowLatency: supportsLowLatency, supportsStandard: supportsStandard) ?? recordingPreference
    }

    /// Legacy sensors lack modes 4/6; standard EIS on the preview remains
    /// independent of the stronger recording algorithm.
    public static func fastPreviewPreference(previewSized: Bool, supportsPreviewOptimized: Bool,
                                             supportsLowLatency: Bool, supportsStandard: Bool)
        -> VideoConnectionStabilizationPreference? {
        if previewSized && supportsPreviewOptimized { return .previewOptimized }
        if supportsLowLatency { return .lowLatency }
        if supportsStandard { return .standard }
        return nil
    }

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
        if supportsUserChoice(for: mode), horizonLockEnabled { return .off }
        if supportsUserChoice(for: mode), let choice {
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
        // CINLAT1006: nil leaves the previous Video connection's Auto/High
        // lookahead in place. Cine's independent preview resolves this explicit
        // request through previewDataPreference; its native movie stays extended.
        if mode == .cinematic {
            return horizonLockEnabled ? .off : .cinematicExtended
        }
        if supportsUserChoice(for: mode), horizonLockEnabled { return .off }
        if supportsUserChoice(for: mode), let choice { return preference(for: choice) }
        if let override = modeOverride(
            for: mode,
            horizonLockEnabled: horizonLockEnabled,
            shakeStrength: shakeStrength
        ) {
            return override
        }
        return configured.map(configuredPreference)
    }

    // CINLAT1006: dormant Video settings do not make Cine's display output a
    // recording source. Match the actual single-camera writer routes.
    public static func videoDataOutputCarriesRecordingSamples(
        for mode: CameraMode,
        horizonLockEnabled: Bool,
        timeLapseIntervalSeconds: Double
    ) -> Bool {
        if mode == .timeLapse { return true }
        if mode == .video {
            return horizonLockEnabled || timeLapseIntervalSeconds > 0
        }
        return mode == .cinematic && horizonLockEnabled
    }

    public static func preference(for choice: VideoStabilizationChoice) -> VideoConnectionStabilizationPreference {
        switch choice {
        case .off: .off
        case .auto: .automatic
        case .low: .standard
        case .medium: .cinematic
        case .high: .cinematicExtended
        // EISON1015A: retain the Action algorithm selection for future work,
        // but never enter its lookahead path in this release.
        // case .action: .cinematicExtendedEnhanced
        case .action: .automatic
        }
    }

    private static func modeOverride(
        for mode: CameraMode,
        horizonLockEnabled: Bool,
        shakeStrength: ShakeStabilizationStrength
    ) -> VideoConnectionStabilizationPreference? {
        if (supportsUserChoice(for: mode) || mode == .cinematic), horizonLockEnabled { return .off }
        guard supportsUserChoice(for: mode), shakeStrength.isEnabled else { return nil }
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
