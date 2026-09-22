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
        let thermalLimit: CameraProcessingQualityLevel

        switch thermalState {
        case .nominal:
            thermalName = "nominal"
            thermalLimit = .maximum
        case .fair:
            thermalName = "fair"
            thermalLimit = .enhanced
        case .serious:
            thermalName = "serious"
            thermalLimit = .balanced
        case .critical:
            thermalName = "critical"
            thermalLimit = .economy
        }

        let effective = minimum(requested, thermalLimit)
        let powerLimited = lowPowerMode && effective != .economy
        let finalQuality = powerLimited ? minimum(effective, .balanced) : effective

        return CameraProcessingQualityDecision(
            requested: requested,
            effective: finalQuality,
            thermalState: thermalName,
            lowPowerMode: lowPowerMode,
            memoryPressure: memoryPressure,
            requiresNativeFallback: memoryPressure || thermalState == .critical
        )
    }

    private func minimum(
        _ lhs: CameraProcessingQualityLevel,
        _ rhs: CameraProcessingQualityLevel
    ) -> CameraProcessingQualityLevel {
        let order: [CameraProcessingQualityLevel] = [.economy, .balanced, .enhanced, .maximum]
        let index = min(order.firstIndex(of: lhs) ?? 1, order.firstIndex(of: rhs) ?? 1)
        return order[index]
    }
}
