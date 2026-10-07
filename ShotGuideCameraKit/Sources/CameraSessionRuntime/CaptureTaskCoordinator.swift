import Observation
import Synchronization

/// RFC0141006: owns the photo/multi-photo/burst task slot and its observable generation.
@MainActor
@Observable
public final class CaptureTaskCoordinator {
    public private(set) var generation: UInt64 = 0

    // Cancellation from controller deinit may run outside the main actor.
    @ObservationIgnored nonisolated private let taskSlot = Mutex<Task<Void, Never>?>(nil)

    public init() {}

    public nonisolated var hasTask: Bool {
        taskSlot.withLock { $0 != nil }
    }

    /// Installation preserves the controller's existing direct-assignment semantics.
    public func install(_ task: Task<Void, Never>) {
        taskSlot.withLock { $0 = task }
    }

    public func invalidate() {
        generation &+= 1
        cancel()
        taskSlot.withLock { $0 = nil }
    }

    /// A late completion cannot clear a replacement task; current repeated cleanup stays valid.
    @discardableResult
    public func finish(if generation: UInt64) -> Bool {
        guard self.generation == generation else { return false }
        taskSlot.withLock { $0 = nil }
        return true
    }

    public nonisolated func cancel() {
        // Task cancellation handlers may inspect the slot synchronously.
        let task = taskSlot.withLock { $0 }
        task?.cancel()
    }

    deinit {
        cancel()
    }
}
