/// The app-facing processing quality ladder without any AVFoundation or UI
/// types. The ShotGuide target adapts its persisted enum to this value type.
public enum CameraProcessingQualityLevel: String, CaseIterable, Codable, Hashable, Sendable {
    case economy
    case balanced
    case enhanced
    case maximum
}

public struct CameraProcessingQualityDecision: Codable, Equatable, Sendable {
    public let requested: CameraProcessingQualityLevel
    public let effective: CameraProcessingQualityLevel
    public let thermalState: String
    public let lowPowerMode: Bool
    public let memoryPressure: Bool
    public let requiresNativeFallback: Bool

    public var shouldUseExpensiveFilters: Bool {
        effective == .enhanced || effective == .maximum
    }

    public var shouldUsePortraitDepth: Bool {
        effective != .economy
    }

    public init(
        requested: CameraProcessingQualityLevel,
        effective: CameraProcessingQualityLevel,
        thermalState: String,
        lowPowerMode: Bool,
        memoryPressure: Bool = false,
        requiresNativeFallback: Bool = false
    ) {
        self.requested = requested
        self.effective = effective
        self.thermalState = thermalState
        self.lowPowerMode = lowPowerMode
        self.memoryPressure = memoryPressure
        self.requiresNativeFallback = requiresNativeFallback
    }
}

/// Resolves the quality budget from immutable device conditions. Keeping this
/// policy value-only lets capture and processing adapters share one clamp
/// without importing AVFoundation or duplicating the thermal ladder.
public struct CameraProcessingQualityPolicy: Sendable {
    public init() {}

    public func decision(
        requested: CameraProcessingQualityLevel,
        thermalState: ThermalState,
        lowPowerMode: Bool,
        memoryPressure: Bool = false
    ) -> CameraProcessingQualityDecision {
        let thermalName: String

        switch thermalState {
        case .nominal:
            thermalName = "nominal"
        case .fair:
            thermalName = "fair"
        case .serious:
            thermalName = "serious"
        case .critical:
            thermalName = "critical"
        }

        // CRITFL1005: honor the requested quality in every noncritical state;
        // Only critical thermal state or critical memory pressure activates fallback.
        let finalQuality: CameraProcessingQualityLevel =
            thermalState == .critical || memoryPressure ? .economy : requested

        return CameraProcessingQualityDecision(
            requested: requested,
            effective: finalQuality,
            thermalState: thermalName,
            lowPowerMode: lowPowerMode,
            memoryPressure: memoryPressure,
            requiresNativeFallback: memoryPressure || thermalState == .critical
        )
    }
}
