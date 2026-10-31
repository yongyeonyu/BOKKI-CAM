/// ARCHHW1031 / H8: the app never observed `AVCaptureDevice.systemPressureState`, and its
/// health decision only switched everything off at critical. The governor turns heat,
/// camera pressure, low power and memory warnings into plans for buffers, analysis cadence
/// and background work.
///
/// CRITFL1005: a plan has no field for resolution, frame rate, HDR or bitrate, so the
/// governor cannot lower what the user chose. Only critical heat or pressure stops a
/// recording, and it does so safely.
public enum EngineHeatLevel: Int, Comparable, Sendable, CaseIterable {
    case nominal, fair, serious, critical

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Mirrors `AVCaptureDevice.SystemPressureState.Level` without importing AVFoundation.
public enum EngineCameraPressure: Int, Comparable, Sendable, CaseIterable {
    case nominal, fair, serious, critical, shutdown

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

public struct EngineResourceInputs: Equatable, Sendable {
    public var heat: EngineHeatLevel
    public var cameraPressure: EngineCameraPressure
    public var lowPowerMode: Bool
    public var memoryWarning: Bool

    public init(heat: EngineHeatLevel, cameraPressure: EngineCameraPressure, lowPowerMode: Bool, memoryWarning: Bool) {
        self.heat = heat
        self.cameraPressure = cameraPressure
        self.lowPowerMode = lowPowerMode
        self.memoryWarning = memoryWarning
    }
}

public struct EngineResourcePlan: Equatable, Sendable {
    /// Frames a retaining consumer may hold before the oldest is dropped from the preview
    /// side (never from the recording).
    public let retainedPreviewFrames: Int
    /// Minimum gap between scope frames (histogram, waveform, vectorscope). Nominal keeps
    /// today's 8 Hz. The live portrait mask is not governed here: its rate is part of the
    /// Portrait preview the user chose.
    public let analysisIntervalSeconds: Double
    /// Deferred processing (LUT, denoise, HUD exports) waits while this is true.
    public let pausesBackgroundProcessing: Bool
    /// Critical only: finish the current recording safely and refuse a new one.
    public let stopsRecordingSafely: Bool
}

public enum ResourceGovernor {
    public static func plan(_ inputs: EngineResourceInputs) -> EngineResourcePlan {
        let critical = inputs.heat == .critical || inputs.cameraPressure >= .critical
        let strained = inputs.heat >= .serious || inputs.cameraPressure >= .serious
        let constrained = strained || inputs.lowPowerMode || inputs.memoryWarning
        return EngineResourcePlan(
            retainedPreviewFrames: critical ? 2 : (constrained ? 3 : 6),
            analysisIntervalSeconds: critical ? 0.5 : (strained ? 0.25 : 1.0 / 8),
            pausesBackgroundProcessing: strained || critical,
            stopsRecordingSafely: critical
        )
    }
}
