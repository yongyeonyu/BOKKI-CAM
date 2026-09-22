public enum SingleCameraPreviewReadbackState: String, Equatable, Sendable {
    case previewing
    case sessionInterrupted = "session_interrupted"
    case sessionNotRunning = "session_not_running"
    case connectionUnavailable = "connection_unavailable"
    case connectionDisabled = "connection_disabled"
    case waitingForFrames = "waiting_for_frames"
}

public enum SingleCameraPreviewReadbackPolicy {
    public static let delayMilliseconds = [250, 1_000, 3_000]

    public static func classify(
        sessionRunning: Bool,
        sessionInterrupted: Bool,
        isPreviewing: Bool,
        connectionAvailable: Bool,
        connectionEnabled: Bool
    ) -> SingleCameraPreviewReadbackState {
        if isPreviewing { return .previewing }
        if sessionInterrupted { return .sessionInterrupted }
        if !sessionRunning { return .sessionNotRunning }
        if !connectionAvailable { return .connectionUnavailable }
        if !connectionEnabled { return .connectionDisabled }
        return .waitingForFrames
    }
}
