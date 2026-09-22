import CameraContracts

public enum MultiPhotoModeSelectionPolicy {
    public static func applySelectionDefaults(to settings: inout CaptureSettings) {
        settings.position = .back
        settings.aspectRatio = .fourByThree
    }
}
