import CameraContracts

public enum VideoModeSelectionPolicy {
    public static func resolvedFrameRate(for mode: CameraMode, requestedFrameRate: Double) -> Double {
        switch mode {
        case .slowMotion:
            max(requestedFrameRate, 120)
        case .spatialVideo, .timeLapse:
            30
        default:
            requestedFrameRate
        }
    }

    public static func captureFrameRate(
        forRequestedCaptureFrameRate requestedFrameRate: Double,
        preparesRecording: Bool
    ) -> Double {
        let captureFrameRate = requestedFrameRate > 0 ? requestedFrameRate : 30
        return preparesRecording ? captureFrameRate : min(captureFrameRate, 30)
    }

    public static func applySelectionDefaults(
        for mode: CameraMode,
        to settings: inout CaptureSettings
    ) {
        settings.frameRate = resolvedFrameRate(for: mode, requestedFrameRate: settings.frameRate)
        switch mode {
        case .slowMotion:
            settings.width = 1_920
            settings.height = 1_080
        case .spatialVideo:
            settings.width = 1_920
            settings.height = 1_080
            settings.stabilizationEnabled = true
        case .cinematic:
            settings.frameRate = 30
            settings.stabilizationEnabled = true
        case .timeLapse:
            settings.videoCodec = .hevc
        case .video:
            if settings.frameRate > 60 { settings.frameRate = 30 }
        default:
            break
        }
    }
}
