import CameraContracts

public enum SingleCameraPreviewFrameDeliveryPolicy {
    public static func requiresSoftwarePreviewFrames(
        mode: CameraMode,
        dualAspectUsesIndependentLenses: Bool,
        horizonLockEnabled: Bool,
        lutRequiresFrames: Bool,
        qualityLabEnabled: Bool,
        analysisOverlaysEnabled: Bool,
        portraitLightingEnabled: Bool
    ) -> Bool {
        guard !mode.usesMultiCamSession, mode != .multiPhoto, mode != .pano else { return false }

        if mode == .dualAspect {
            return !dualAspectUsesIndependentLenses
        }

        if horizonLockEnabled && (mode == .video || mode == .cinematic || mode.isPhotoMode) {
            return true
        }

        return lutRequiresFrames
            || qualityLabEnabled
            || analysisOverlaysEnabled
            || (mode == .portrait && portraitLightingEnabled)
    }
}
