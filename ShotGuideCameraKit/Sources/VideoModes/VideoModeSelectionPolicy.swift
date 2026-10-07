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
        preparesRecording: Bool,
        mode: CameraMode? = nil
    ) -> Double {
        let captureFrameRate = requestedFrameRate > 0 ? requestedFrameRate : 30
        // FPSSEL1007: the live capture device must apply a selected 60 FPS
        // before recording too; still/high-speed preview remains separate.
        let matchesCapture = mode == .video || mode == .cinematic
            || mode == .creator || mode == .dualAspect
        return preparesRecording || matchesCapture ? captureFrameRate : min(captureFrameRate, 30)
    }

    public static func frameRateOptions(
        for mode: CameraMode, candidates: [Double],
        minimum: Double, maximum: Double,
        cinematicMinimum: Double? = nil, cinematicMaximum: Double? = nil
    ) -> [Double] {
        let lower: Double
        let upper: Double
        if mode == .cinematic {
            guard let cinematicMinimum, let cinematicMaximum else { return [] }
            lower = max(minimum, cinematicMinimum)
            upper = min(maximum, cinematicMaximum)
        } else {
            lower = minimum
            upper = maximum
        }
        return candidates.filter { $0.isFinite && $0 > 0 && lower <= $0 && $0 <= upper }
    }

    public static func sameRaster(_ width: Int, _ height: Int, as otherWidth: Int, _ otherHeight: Int) -> Bool {
        max(width, height) == max(otherWidth, otherHeight)
            && min(width, height) == min(otherWidth, otherHeight)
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
