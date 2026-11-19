import Foundation

/// PAIDQA1120: whether a running Multi Camera take is still writing anything.
///
/// A recorder that never started (late microphone, writer setup error, one camera without frames) or
/// lost both sides used to be noticed only at Stop, after the timer had run for the whole take.
public enum DualCaptureRecorderHealth: Equatable, Sendable {
    case writing
    /// The first frames have not arrived yet; a problem only once the take has run for a while.
    case waitingForFirstFrames
    case failed(String)

    /// How long a take may wait for its first frames before it counts as failed.
    public static let startGraceSeconds: TimeInterval = 5

    /// The message to stop the take with, or nil while it is healthy.
    public func failureMessage(elapsedSeconds: TimeInterval) -> String? {
        switch self {
        case .writing: nil
        case .waitingForFirstFrames:
            elapsedSeconds >= Self.startGraceSeconds
                ? "The first frames from both multi-camera sides were not received." : nil
        case let .failed(message): message
        }
    }
}

extension DualCaptureRecordingCoordinator {
    public var health: DualCaptureRecorderHealth {
        lock.lock()
        defer { lock.unlock() }
        guard !didFinish else { return .writing }
        if let startupError, !didStart { return .failed(startupError.localizedDescription) }
        guard didStart else { return .waitingForFirstFrames }
        if sideFailures[.front] != nil, sideFailures[.back] != nil {
            return .failed("Both multi-camera video writers failed.")
        }
        return .writing
    }
}
