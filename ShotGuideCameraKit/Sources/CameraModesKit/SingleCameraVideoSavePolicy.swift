import CameraContracts

/// CRTSAV1005: a teleprompter is a display aid, not a video effect. Creator
/// Single Sensor saves the native ISP movie without an unsolicited temporal
/// video/audio re-render. Selected LUT, aperture, HUD and audio stages keep
/// their own processing plans; persisted jobs retain their original plan.
public enum SingleCameraVideoSavePolicy {
    /// DNOFF1018A: the automatic temporal denoise copy is retired. Measured on an app
    /// low-light clip it removed ~8% of flat-region noise while softening edges, and it
    /// doubled storage with a second file. Every mode now saves the native movie only.
    public static func permitsAutomaticDenoiseCopy(
        mode: CameraMode,
        isSingleSensorCreator: Bool
    ) -> Bool {
        false
    }
}
