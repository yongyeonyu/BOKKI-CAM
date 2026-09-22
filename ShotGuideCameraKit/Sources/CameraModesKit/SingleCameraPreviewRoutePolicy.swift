import CameraContracts

public enum SingleCameraPreviewRoute: String, Equatable, Sendable {
    case nativePreview
    case processedFrames
}

public struct SingleCameraPreviewRouteDecision: Equatable, Sendable {
    public let route: SingleCameraPreviewRoute
    public let hasPreviewLUT: Bool
    public let hasRegionalLUT: Bool
    public let horizonLockEnabled: Bool
    public let portraitLightingEnabled: Bool

    public init(
        route: SingleCameraPreviewRoute,
        hasPreviewLUT: Bool,
        hasRegionalLUT: Bool,
        horizonLockEnabled: Bool,
        portraitLightingEnabled: Bool
    ) {
        self.route = route
        self.hasPreviewLUT = hasPreviewLUT
        self.hasRegionalLUT = hasRegionalLUT
        self.horizonLockEnabled = horizonLockEnabled
        self.portraitLightingEnabled = portraitLightingEnabled
    }
}

public enum SingleCameraPreviewRoutePolicy {
    public static func resolve(
        mode: CameraMode,
        hasPreviewLUT: Bool,
        hasRegionalLUT: Bool,
        horizonLockEnabled: Bool,
        portraitLightingEnabled: Bool
    ) -> SingleCameraPreviewRouteDecision {
        let usesProcessedFrames = hasPreviewLUT
            || hasRegionalLUT
            || ((mode == .video || mode.isPhotoMode) && horizonLockEnabled)
            || (mode == .portrait && portraitLightingEnabled)
        return SingleCameraPreviewRouteDecision(
            route: usesProcessedFrames ? .processedFrames : .nativePreview,
            hasPreviewLUT: hasPreviewLUT,
            hasRegionalLUT: hasRegionalLUT,
            horizonLockEnabled: horizonLockEnabled,
            portraitLightingEnabled: portraitLightingEnabled
        )
    }
}
