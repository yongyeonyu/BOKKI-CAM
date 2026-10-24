// SENSINIT1021: readiness and retry policy for the single-camera session start. A session
// that is interrupted the moment `startRunning` is called (the app is not yet foreground
// active, or another client still holds the camera) normally becomes usable within a second
// or two, so startup waits for it instead of failing at once and then retries with the same
// settings before anything falls back to Photo or shows "No camera is available."

public enum SingleCameraSessionStartState: String, Equatable, Sendable {
    /// Running and not interrupted: the session is delivering.
    case running
    /// Interrupted by the system (background, another client, a call): wait for it to end.
    case interrupted
    /// `startRunning` has not taken effect yet.
    case notRunning = "not_running"
}

public enum SingleCameraStartReadinessPolicy {
    /// How long startup keeps waiting for an interrupted or not-yet-running session.
    public static let interruptionGrace: Duration = .seconds(3)
    /// How often the session state is re-read while waiting.
    public static let pollInterval: Duration = .milliseconds(50)

    public static func classify(
        sessionRunning: Bool,
        sessionInterrupted: Bool
    ) -> SingleCameraSessionStartState {
        if sessionInterrupted { return .interrupted }
        return sessionRunning ? .running : .notRunning
    }
}

public enum CaptureStartRetryPolicy {
    /// Retries of the requested settings after a transient start failure, before the Photo fallback.
    public static let maximumAttempts = 3

    /// UXSTA1024K: total time the app may spend retrying before it stops and falls back.
    ///
    /// The attempt count alone is not a bound: each attempt can wait up to
    /// `SingleCameraStartReadinessPolicy.interruptionGrace` (3s) and then back off for up to
    /// 2s, so three attempts stretch the silent window past 15s. The plan's budget is 6s
    /// from the first failure to the final state, so the grace of every attempt counts
    /// against this limit as well as the backoff.
    public static let totalLimit: Duration = .seconds(6)

    /// Backoff before the given retry (1-based), or nil once the attempts are used up.
    public static func delay(forAttempt attempt: Int) -> Duration? {
        guard attempt >= 1, attempt <= maximumAttempts else { return nil }
        return .milliseconds(500 << (attempt - 1))
    }

    /// Backoff that still fits in the remaining budget, or nil when the budget is spent.
    public static func delay(forAttempt attempt: Int, spent: Duration) -> Duration? {
        guard let delay = delay(forAttempt: attempt) else { return nil }
        guard spent > .zero else { return delay }
        return spent + delay <= totalLimit ? delay : nil
    }

    /// Budget left after `spent`, never negative.
    public static func remaining(spent: Duration) -> Duration {
        spent >= totalLimit ? .zero : totalLimit - spent
    }

    /// How long an attempt may wait for the session, capped by the remaining budget.
    public static func grace(remaining: Duration) -> Duration {
        guard remaining > .zero else { return .zero }
        return min(SingleCameraStartReadinessPolicy.interruptionGrace, remaining)
    }
}
