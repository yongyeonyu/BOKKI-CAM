import CameraContracts

public enum PanoramaModeSelectionPolicy {
    public static func applySelectionDefaults(to settings: inout CaptureSettings) {
        settings.position = .back
        settings.aspectRatio = .fourByThree
    }
}
