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
    public let stabilizedVideoPreviewEnabled: Bool

    public init(
        route: SingleCameraPreviewRoute,
        hasPreviewLUT: Bool,
        hasRegionalLUT: Bool,
        horizonLockEnabled: Bool,
        portraitLightingEnabled: Bool,
        stabilizedVideoPreviewEnabled: Bool = false
    ) {
        self.route = route
        self.hasPreviewLUT = hasPreviewLUT
        self.hasRegionalLUT = hasRegionalLUT
        self.horizonLockEnabled = horizonLockEnabled
        self.portraitLightingEnabled = portraitLightingEnabled
        self.stabilizedVideoPreviewEnabled = stabilizedVideoPreviewEnabled
    }

    /// Returns a copy with a different render route, preserving the resolved
    /// flags. Used to fall back to the native preview when the processed
    /// renderer fails (HZBLK92301).
    public func overriding(route: SingleCameraPreviewRoute) -> SingleCameraPreviewRouteDecision {
        SingleCameraPreviewRouteDecision(
            route: route,
            hasPreviewLUT: hasPreviewLUT,
            hasRegionalLUT: hasRegionalLUT,
            horizonLockEnabled: horizonLockEnabled,
            portraitLightingEnabled: portraitLightingEnabled,
            stabilizedVideoPreviewEnabled: stabilizedVideoPreviewEnabled
        )
    }
}

public enum SingleCameraPreviewRoutePolicy {
    public static func resolve(
        mode: CameraMode,
        hasPreviewLUT: Bool,
        hasRegionalLUT: Bool,
        horizonLockEnabled: Bool,
        portraitLightingEnabled: Bool,
        stabilizedVideoPreviewEnabled: Bool = false
    ) -> SingleCameraPreviewRouteDecision {
        let usesProcessedFrames = hasPreviewLUT
            || hasRegionalLUT
            || ((mode == .video || mode == .cinematic || mode.isPhotoMode) && horizonLockEnabled)
            || (mode == .portrait && portraitLightingEnabled)
            || (mode == .video && stabilizedVideoPreviewEnabled)
        return SingleCameraPreviewRouteDecision(
            route: usesProcessedFrames ? .processedFrames : .nativePreview,
            hasPreviewLUT: hasPreviewLUT,
            hasRegionalLUT: hasRegionalLUT,
            horizonLockEnabled: horizonLockEnabled,
            portraitLightingEnabled: portraitLightingEnabled,
            stabilizedVideoPreviewEnabled: stabilizedVideoPreviewEnabled
        )
    }
}
