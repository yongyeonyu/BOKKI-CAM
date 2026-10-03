import CameraContracts

/// MODLAY1003: layout follows the selected mode, independently of graph readiness.
/// Shared-lens Dual Aspect still has two panes even when its hardware graph is single.
public enum CameraPreviewSurface: String, Equatable, Sendable {
    case single
    case multiCam
    case dualAspect
    case multiPhoto

    /// Resource pressure can throttle an already-running Multi-photo preview
    /// without replacing its graph. Only preflight or a settled single fallback
    /// should choose the single surface.
    public static func requiresSingleMultiPhotoPreview(
        hasActiveMultiPhotoPreview: Bool,
        hasSettledSingleFallback: Bool,
        multiPhotoAllowed: Bool
    ) -> Bool {
        !hasActiveMultiPhotoPreview && (hasSettledSingleFallback || !multiPhotoAllowed)
    }

    public static func resolve(
        mode: CameraMode,
        usesMultiCamSession: Bool,
        usesDegradedMultiPhotoPreview: Bool = false
    ) -> Self {
        if mode == .multiPhoto { return usesDegradedMultiPhotoPreview ? .single : .multiPhoto }
        if mode == .dualAspect { return .dualAspect }
        return usesMultiCamSession ? .multiCam : .single
    }
}
