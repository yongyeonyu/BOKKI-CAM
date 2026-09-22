import CameraContracts

public enum StillModeSelectionPolicy {
    public static func applySelectionDefaults(
        for mode: CameraMode,
        to settings: inout CaptureSettings
    ) {
        if mode == .portrait {
            settings.aspectRatio = .fourByThree
        }
    }
}
