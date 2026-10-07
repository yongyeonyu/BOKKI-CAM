import Foundation
import Synchronization

/// RFC0151006: owns the pending recording start independently of graph generation.
@MainActor
public final class RecordingStartTaskCoordinator {
    private var ownership = CaptureTaskOwnership()
    nonisolated private let taskSlot = Mutex<Task<Void, Never>?>(nil)

    public init() {}

    public nonisolated var pendingTask: Task<Void, Never>? {
        taskSlot.withLock { $0 }
    }

    @discardableResult
    public func begin() -> UUID {
        ownership.begin()
    }

    public func owns(_ identity: UUID) -> Bool {
        ownership.owns(identity)
    }

    /// Direct assignment does not cancel the previous task or issue a new identity.
    public func install(_ task: Task<Void, Never>?) {
        taskSlot.withLock { $0 = task }
        if task == nil { ownership.invalidate() }
    }

    /// Only the current start may release the slot, even after graph recovery.
    @discardableResult
    public func finish(_ identity: UUID) -> Bool {
        guard ownership.finish(identity) else { return false }
        install(nil)
        return true
    }

    public nonisolated func cancel() {
        // Cancellation handlers may synchronously read the pending task.
        pendingTask?.cancel()
    }

    deinit {
        cancel()
    }
}
