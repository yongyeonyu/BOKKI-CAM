import Observation
import Synchronization

/// RFC0161006: owns lifecycle generation and startup/shutdown task slots.
@MainActor
@Observable
public final class CaptureLifecycleTaskCoordinator {
    public var generation = 0
    public var shutdownTask: Task<Void, Never>?
    // SENSINIT1021: bounded retries of a start that failed while the session was interrupted.
    public var startupRetryAttempts = 0
    public var startupRetryTask: Task<Void, Never>?

    @ObservationIgnored nonisolated private let startupSlot = Mutex<Task<Void, Never>?>(nil)

    public init() {}

    public nonisolated var pendingStartupTask: Task<Void, Never>? {
        startupSlot.withLock { $0 }
    }

    /// Preserve direct assignment: generation and cancellation remain caller decisions.
    public func installStartup(_ task: Task<Void, Never>?) {
        startupSlot.withLock { $0 = task }
    }

    public func cancelStartupRetry() {
        startupRetryTask?.cancel()
        startupRetryTask = nil
    }

    public nonisolated func cancelStartup() {
        // Cancellation handlers may synchronously inspect the slot.
        let task = pendingStartupTask
        task?.cancel()
    }

    deinit {
        // Shutdown work keeps its existing completion/drain lifetime.
        cancelStartup()
    }
}
