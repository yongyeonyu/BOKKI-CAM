import CameraContracts

/// POLICYPKG1112: which output a single-camera take is written from. Moved unchanged from the app's
/// `ShotGuideCaptureSettings.sharesHighRateMovieData` and `CameraCaptureService.recordingOutput(for:)`.
public enum VideoRecordingOutputPolicy {
    /// SAVEHW1101: a take the GPU grades live is written from the data output, whatever its format.
    /// DALIVE1107: a one-lens Dual Aspect grades live too. `mode` is the single-camera mode (a Creator single
    /// sensor counts as Video).
    public static func liveGradeWritesFromDataOutput(
        liveLUTRecording: Bool, mode: CameraMode, horizonLockEnabled: Bool, timeLapseIntervalSeconds: Double
    ) -> Bool {
        liveLUTRecording && (mode == .video || mode == .dualAspect)
            && !horizonLockEnabled && timeLapseIntervalSeconds == 0
    }

    /// LAT6025: true when the take is written from the video data output rather than MovieFileOutput, so that
    /// output cannot also serve as a cheap preview tap. The capture graph and the preview policy both read this one
    /// rule, so they cannot disagree about which route the take uses.
    public static func sharesHighRateMovieData(
        liveLUTRecording: Bool, mode: CameraMode,
        horizonLockEnabled: Bool, timeLapseIntervalSeconds: Double, requestedFPS: Double,
        requestedWidth: Int, requestedHeight: Int, requestedLandscapeCropRatio: Double?
    ) -> Bool {
        liveGradeWritesFromDataOutput(
            liveLUTRecording: liveLUTRecording, mode: mode, horizonLockEnabled: horizonLockEnabled,
            timeLapseIntervalSeconds: timeLapseIntervalSeconds)
            || VideoModeStabilizationPolicy.requiresSharedHighRateMovieData(
                mode: mode, horizonLockEnabled: horizonLockEnabled,
                timeLapseIntervalSeconds: timeLapseIntervalSeconds, requestedFPS: requestedFPS,
                requestedWidth: requestedWidth, requestedHeight: requestedHeight,
                requestedLandscapeCropRatio: requestedLandscapeCropRatio)
    }

    /// The take is written from the video data output, and so that output's connection carries its stabilization.
    /// GRIDNIGHT1112: a take written from the data output (4:3 crop, live grade: `sharesHighRateMovieData`) has no
    /// movie output; reading that one gave no mode (-99) and an empty Action readback.
    public static func recordsFromVideoDataOutput(
        mode: CameraMode, singleCameraMode: CameraMode, horizonLockEnabled: Bool,
        timeLapseIntervalSeconds: Double, sharesHighRateMovieData: Bool
    ) -> Bool {
        mode == .timeLapse || timeLapseIntervalSeconds > 0
            || (singleCameraMode == .video && horizonLockEnabled)
            || sharesHighRateMovieData
    }
}
