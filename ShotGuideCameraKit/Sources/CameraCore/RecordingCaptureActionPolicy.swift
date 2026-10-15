/// RECSP1015A: Recording controls take priority over unrelated capture work.
public enum RecordingControlPhase: String, Sendable {
    case idle, starting, recording, finishing
}

public enum RecordingCaptureAction: Equatable, Sendable {
    case normalCapture, cancelStart, stop, queueRestart, ignore
}

public enum RecordingCaptureActionPolicy {
    public static func action(phase: RecordingControlPhase, isVideoMode: Bool,
                              lifecycleActive: Bool, restartAlreadyQueued: Bool) -> RecordingCaptureAction {
        // Remote/lifecycle stop remains valid even when the UI is inactive.
        if phase == .recording { return .stop }
        if phase == .starting { return .cancelStart }
        guard lifecycleActive else { return .ignore }
        switch phase {
        case .idle: return .normalCapture
        case .starting: return .cancelStart
        case .recording: return .stop
        case .finishing: return isVideoMode && !restartAlreadyQueued ? .queueRestart : .ignore
        }
    }

    public static func enablesQuickTakeGesture(isPhotoMode: Bool, supported: Bool,
                                               phase: RecordingControlPhase,
                                               gestureAlreadyActive: Bool = false) -> Bool {
        isPhotoMode && supported && (phase == .idle || gestureAlreadyActive)
    }
}
