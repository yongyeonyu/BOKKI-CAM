import Foundation

// MPFAST1005: cancellation before submission must not leave an unstarted
// delegate behind. Submission of a prepared group is one short critical section.
final class MultiPhotoCaptureSubmissionGate: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.withLock { cancelled = true }
    }

    func submitIfActive(_ submission: () -> Void) -> Bool {
        lock.withLock {
            guard !cancelled else { return false }
            submission()
            return true
        }
    }
}

