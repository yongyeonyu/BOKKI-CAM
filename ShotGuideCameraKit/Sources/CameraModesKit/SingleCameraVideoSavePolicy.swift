import CameraContracts

/// CRTSAV1005: a teleprompter is a display aid, not a video effect. Creator
/// Single Sensor saves the native ISP movie without an unsolicited temporal
/// video/audio re-render. Selected LUT, aperture, HUD and audio stages keep
/// their own processing plans; persisted jobs retain their original plan.
public enum SingleCameraVideoSavePolicy {
    public static func permitsAutomaticDenoiseCopy(
        mode: CameraMode,
        isSingleSensorCreator: Bool
    ) -> Bool {
        !(mode == .creator && isSingleSensorCreator)
    }
}
