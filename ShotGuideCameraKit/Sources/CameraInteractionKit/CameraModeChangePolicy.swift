import CameraContracts

public enum CameraModeChangeDecision: Equatable, Sendable {
    case deferUntilIdle
    case reject
    case unchanged
    case change
}

public enum CameraModeChangePolicy {
    public static func decision(
        requestedMode: CameraMode,
        currentMode: CameraMode,
        isRequestedModeAvailable: Bool,
        isBusy: Bool,
        isModeTransitioning: Bool,
        isRecording: Bool,
        isPanoramaCapturing: Bool
    ) -> CameraModeChangeDecision {
        if (isBusy || isModeTransitioning),
           !isRecording,
           !isPanoramaCapturing,
           isRequestedModeAvailable {
            return .deferUntilIdle
        }

        guard !isRecording, !isPanoramaCapturing, isRequestedModeAvailable else {
            return .reject
        }
        guard requestedMode != currentMode else { return .unchanged }
        return .change
    }
}
