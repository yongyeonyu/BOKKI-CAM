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
    // ACTMODE1024: Action is a user-visible third state again.
    public static let userChoices: [Self] = [.off, .auto, .action]
    public var unified: Self { self == .off ? .off : .auto }
}

/// EISDEF1024 / ACTMODE1024: the user's explicit intent. `nil` in a decoded
/// settings document means "written before this choice existed" and resolves to
/// `.on`; only an explicit `.off` turns hardware stabilization off.
public enum VideoStabilizationIntent: String, Codable, CaseIterable, Hashable, Sendable {
    case off
    case on
    case action

    public var isEnabled: Bool { self != .off }

    public var displayName: String {
        switch self {
        case .off: "Off"
        case .on: "On"
        case .action: "Action"
        }
    }

    /// ACTMODE1024: one control cycles Off → On → Action → Off.
    public var next: Self {
        switch self {
        case .off: .on
        case .on: .action
        case .action: .off
        }
    }

    /// ACTMODE1024: `videoStabilizationChoice` stays the only persisted value.
    public var persistedChoice: VideoStabilizationChoice {
        switch self {
        case .off: .off
        case .on: .auto
        case .action: .action
        }
    }
}

/// EISDEF1024: why the resolved preference is not the strongest candidate.
/// A request is not proof of stabilization, so every downgrade is named.
public enum VideoStabilizationResolutionReason: String, Equatable, Sendable {
    case requestedOff
    case horizonRollConflict
    case cinematicMode
    case formatUnsupported
    case connectionUnsupported
    case activeModeStayedOff
    /// ACTMODE1024: the thermal guard removed the strongest rung on purpose.
    case thermalGuard
}

/// ACTMODE1024: a coarse device heat band. `VideoModes` cannot import
/// `DeviceHealthKit`, so the app maps `ProcessInfo.thermalState` into this.
public enum VideoStabilizationThermalBand: String, Equatable, Sendable {
    case nominal
    case hot
}

/// EISDEF1024: the ordered ladder and its outcome. `candidates` is strongest
/// first and never contains `.automatic` (which can select a lookahead path of
/// unpredictable latency) or preview-only modes.
public struct VideoStabilizationResolution: Equatable, Sendable {
    public let requested: VideoStabilizationIntent
    public let candidates: [VideoConnectionStabilizationPreference]
    public let resolved: VideoConnectionStabilizationPreference
    public let reason: VideoStabilizationResolutionReason?

    public init(requested: VideoStabilizationIntent,
                candidates: [VideoConnectionStabilizationPreference],
                resolved: VideoConnectionStabilizationPreference,
                reason: VideoStabilizationResolutionReason?) {
        self.requested = requested
        self.candidates = candidates
        self.resolved = resolved
        self.reason = reason
    }

    /// True when the strongest candidate was not available.
    public var isDegraded: Bool {
        requested.isEnabled && resolved != .off && candidates.first != resolved
    }

    /// True when the user asked for stabilization but nothing is applied.
    public var isTerminalOff: Bool { requested.isEnabled && resolved == .off }

    /// ACTMODE1024: the strongest rung was removed because the device is hot.
    public var isThermallyDegraded: Bool { reason == .thermalGuard }

    /// Candidates at or below the resolved rung, strongest first. A settle
    /// failure walks this list instead of retrying the same unsupported mode.
    public var remainingCandidates: [VideoConnectionStabilizationPreference] {
        guard resolved != .off, let index = candidates.firstIndex(of: resolved) else {
            return resolved == .off ? [] : candidates
        }
        return Array(candidates[index...])
    }
}

/// ACTMODE1024: what the Action state actually delivers right now. The UI shows
/// this instead of pretending that requesting mode 5 is the same as getting it.
public enum VideoActionStabilizationState: Equatable, Sendable {
    /// The enhanced extended algorithm is applied.
    case active
    /// A weaker rung was applied instead.
    case reduced(VideoConnectionStabilizationPreference)
    /// The request cannot run in this configuration (for example Horizon Lock).
    case blocked(VideoStabilizationResolutionReason)
    /// Nothing is applied and no rung exists for this sensor/format.
    case unavailable

    /// ACTMODE1024: one stable string for diagnostics and device probes, so a
    /// test can assert what the control shows without parsing descriptions.
    public var diagnosticValue: String {
        switch self {
        case .active: "active"
        case .reduced(let preference): "reduced:\(preference.rawValue)"
        case .blocked(let reason): "blocked:\(reason.rawValue)"
        case .unavailable: "unavailable"
        }
    }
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

    /// LAT6025: the extended algorithms buffer future frames before they emit one, so a
    /// connection that requests them delivers roughly a second late. `.automatic` is
    /// excluded on purpose: STBAUT1011 resolves it to lowLatency/standard before it
    /// reaches a connection, so it never selects a lookahead path by itself.
    public var usesLookahead: Bool {
        switch self {
        case .cinematicExtended, .cinematicExtendedEnhanced: true
        case .off, .standard, .cinematic, .previewOptimized, .lowLatency, .automatic: false
        }
    }

    /// ACTMODE1024: reverse lookup for a connection readback. Returns nil for a
    /// raw value this build does not know.
    public init?(modeRawValue: Int) {
        switch modeRawValue {
        case 0: self = .off
        case 1: self = .standard
        case 2: self = .cinematic
        case 3: self = .cinematicExtended
        case 4: self = .previewOptimized
        case 5: self = .cinematicExtendedEnhanced
        case 6: self = .lowLatency
        case -1: self = .automatic
        default: return nil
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
    /// ACTMODE1024: normal On. Mode 5 is reserved for Action so the third state
    /// is a real hardware difference, not a label (UIMIN1017A).
    public static let hardwareStabilizationLadder: [VideoConnectionStabilizationPreference] = [
        .cinematicExtended, .standard
    ]

    /// ACTMODE1024: Action requests Apple's enhanced extended algorithm first and
    /// reports the rung it actually landed on.
    public static let actionStabilizationLadder: [VideoConnectionStabilizationPreference] = [
        .cinematicExtendedEnhanced, .cinematicExtended, .standard
    ]

    /// ACTMODE1024: the ladder for an intent. Never `.automatic`, never a
    /// preview-only mode.
    public static func ladder(for intent: VideoStabilizationIntent)
        -> [VideoConnectionStabilizationPreference] {
        switch intent {
        case .off: []
        case .on: hardwareStabilizationLadder
        case .action: actionStabilizationLadder
        }
    }

    /// EISDEF1024 / ACTMODE1024: resolve the user's intent against the device's
    /// actual support. `supports` must answer for the already-selected format so
    /// this function cannot relax a resolution/frame-rate/HDR constraint.
    public static func resolution(
        intent: VideoStabilizationIntent,
        mode: CameraMode,
        horizonLockEnabled: Bool,
        thermalBand: VideoStabilizationThermalBand = .nominal,
        avoidsLookahead: Bool = false,
        supports: (VideoConnectionStabilizationPreference) -> Bool
    ) -> VideoStabilizationResolution {
        guard intent.isEnabled else {
            return VideoStabilizationResolution(
                requested: .off, candidates: [], resolved: .off, reason: .requestedOff)
        }
        if horizonLockEnabled, supportsUserChoice(for: mode) || mode == .cinematic {
            // Hardware EIS warps roll as well, which fights the gravity-based
            // Horizon renderer. HZSEIS1024 supplies shake reduction instead.
            return VideoStabilizationResolution(
                requested: intent, candidates: [], resolved: .off, reason: .horizonRollConflict)
        }
        if mode == .cinematic || mode == .spatialVideo {
            // Cinematic keeps its own extended algorithm; the ladder describes
            // the general Video camera only.
            return VideoStabilizationResolution(
                requested: intent, candidates: [.cinematicExtended],
                resolved: .cinematicExtended, reason: .cinematicMode)
        }
        var ladder = ladder(for: intent)
        // VIDLIVE1112 (user: a LUT video is always graded live): a take graded on the GPU keeps stabilization on
        // without the extended algorithms, whose frames come about a second late.
        if avoidsLookahead { ladder = ladder.filter { !$0.usesLookahead } }
        // ACTMODE1024: heat removes the strongest rung only when it was the rung
        // this format could actually run; otherwise the format reason stands.
        var thermalTrimmed = false
        if thermalBand == .hot, intent == .action, ladder.count > 1, supports(ladder[0]) {
            ladder.removeFirst()
            thermalTrimmed = true
        }
        if let resolved = ladder.first(where: supports) {
            return VideoStabilizationResolution(
                requested: intent, candidates: ladder, resolved: resolved,
                reason: thermalTrimmed ? .thermalGuard
                    : resolved == ladder[0] ? nil : .formatUnsupported)
        }
        return VideoStabilizationResolution(
            requested: intent, candidates: ladder, resolved: .off,
            reason: thermalTrimmed ? .thermalGuard : .connectionUnsupported)
    }

    /// ACTMODE1024: map a resolution to what the Action control should show.
    public static func actionState(_ resolution: VideoStabilizationResolution)
        -> VideoActionStabilizationState? {
        guard resolution.requested == .action else { return nil }
        switch resolution.resolved {
        case .cinematicExtendedEnhanced: return .active
        case .cinematicExtended, .standard, .cinematic, .previewOptimized, .lowLatency:
            return .reduced(resolution.resolved)
        case .off:
            if let reason = resolution.reason, reason != .requestedOff { return .blocked(reason) }
            return .unavailable
        case .automatic: return .reduced(.automatic)
        }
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

    /// SPDOPT1021: true for a source whose centre crop to `landscapeRatio` (width / height of the landscape
    /// raster) removes pixels, so the shared writer crops while encoding instead of re-exporting after Stop.
    /// IP11NIGHT1101: this also covers sources below 4K. The export they were left with costs about 15% of the
    /// take's length on iPhone 11 Pro: a 10-minute FHD 4:3 take waited 88 s after Stop.
    public static func needsWriterAspectCrop(width: Int, height: Int, landscapeRatio: Double?) -> Bool {
        guard let landscapeRatio, landscapeRatio.isFinite, landscapeRatio > 0,
              width > 0, height > 0 else { return false }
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
        // ACTLAT1025: Action records through the enhanced ladder, but its viewfinder stays on
        // the native layer. Tapping the data output as well put a second preview-sized stream
        // and a per-frame Metal warp on top of the recording algorithm; at 16:9 the extra
        // crop made the preview visibly lag. The take keeps Action stabilization — only the
        // preview tap stops, so the control still reads as active while recording.
        guard choice != .action else { return false }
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

    /// LAT6025: does the viewfinder end up on a lookahead algorithm?
    ///
    /// When the video data output is also the recording source,
    /// `previewDataPreference` has to hand the preview the recording rung unchanged. If
    /// that rung looks ahead, the viewfinder inherits its buffer. Measured on an 18 Pro Max
    /// on 2026-10-25 inside one session: staleness was −34ms at 30fps (mode 0) and
    /// −1051ms at 60fps (mode 3), with `raw_staleness_ms` agreeing to under 1ms. A
    /// lookahead *take* is worth the delay; a lookahead *viewfinder* is not — the frame tap
    /// stops and the native preview layer draws instead, while the recording request is
    /// left untouched.
    ///
    /// The gate is `sharesHighRateMovieData`, not the frame rate. `LAT6025` first keyed
    /// this on `requestedFPS >= 60` and that was wrong twice over:
    ///
    /// - 60fps is only one of three routes into the shared writer. A 4K take that needs a
    ///   writer aspect crop shares it at *any* rate, and 4:3 is the default aspect — so a
    ///   4K 4:3 take at 30fps put the viewfinder on the recording lookahead and kept the
    ///   ~1s delay this rule exists to remove.
    /// - `frameRate == 0` is the "device maximum" sentinel that `applyLaunchDefaults`
    ///   installs, so a rate test read the sentinel as "not 60" and left the tap on for a
    ///   take that really was running at 60.
    ///
    /// `sharesHighRateMovieData` is the same predicate that makes the output carry
    /// recording samples (`configureVideoConnections`), so it cannot drift from the thing
    /// it is standing in for.
    ///
    /// `recordingPreference` is the rung the format actually resolved. Pass it whenever the
    /// caller can see connection support: a route that fell back to `.standard` or `.off`
    /// has no lookahead to inherit and keeps its tap, and only the resolved rung can say so.
    ///
    /// A caller that cannot see support passes nil and gets the ladder's strongest rung —
    /// the answer for a format that *does* support it. That is deliberately conservative:
    /// a format which would have fallen back to `.standard` is then treated as if it looked
    /// ahead, so the tap stops and the preview loses its software-stabilized frames even
    /// though there was no delay to remove. The error is one-sided — it never pays the
    /// ~1 s delay — and `stabilizedSingleCameraPreviewEnabled` is such a caller, because a
    /// value type cannot ask a connection what it supports. Do not read nil as "exact".
    public static func previewInheritsRecordingLookahead(
        sharesHighRateMovieData: Bool,
        intent: VideoStabilizationIntent,
        recordingPreference: VideoConnectionStabilizationPreference? = nil
    ) -> Bool {
        guard sharesHighRateMovieData, intent.isEnabled else { return false }
        let candidate = recordingPreference ?? ladder(for: intent).first
        return candidate?.usesLookahead == true
    }

    /// LUTSTYLE1026: a LUT is a styling pass, so it must not re-open the preview tap that
    /// the lookahead rule just closed.
    ///
    /// `previewInheritsRecordingLookahead` stops the frame tap so the viewfinder is not
    /// held a second behind by the recording algorithm. `lutRequiresFrames` asks for that
    /// same tap back for an unrelated reason: the LUT is applied to delivered frames. When
    /// both are true the LUT used to win, which silently restored the delay the lookahead
    /// rule exists to remove — the two requirements were never compared.
    ///
    /// The decision is that the viewfinder wins, because the two losses are not equal:
    /// a lookahead viewfinder is roughly a second late (measured −1051 ms at 60fps,
    /// LAT6025) and cannot be framed through, while an unstyled viewfinder is merely
    /// unstyled — the LUT is still applied to the recorded file, so nothing is lost in the
    /// output. Callers record the trade-off as `lut_preview_deferred` so a run can tell
    /// "LUT requested but preview deferred" from "LUT off".
    ///
    /// Action mode is the common way to reach this: ACTLAT1025 already keeps its viewfinder
    /// on the native layer, but a non-identity LUT would have put it back on the data output.
    public static func lutPreviewFramesRequired(
        lutRequiresFrames: Bool,
        sharesHighRateMovieData: Bool,
        intent: VideoStabilizationIntent,
        recordingPreference: VideoConnectionStabilizationPreference? = nil
    ) -> Bool {
        guard lutRequiresFrames else { return false }
        return !previewInheritsRecordingLookahead(
            sharesHighRateMovieData: sharesHighRateMovieData,
            intent: intent,
            recordingPreference: recordingPreference)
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
        // ACTMODE1024: this is a *format-selection* hint, not the recording
        // request. Returning mode 5 here would let format selection drop a
        // resolution the sensor cannot stabilize at (CRITFL1005). Action's real
        // request is the ladder in `resolution(intent:...)`, which degrades at
        // runtime instead of silently changing the user's raster.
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
