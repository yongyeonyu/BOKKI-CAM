/// RVWAP1015A: one physical analysis worker plus one replaceable latest input.
/// Configuration invalidation discards pending input without releasing work
/// that is already running. The caller owns synchronization and generation checks.
public struct LatestPendingAnalysisWork<Frame> {
    public private(set) var isScheduled = false
    private var pending: Frame?

    public init() {}

    public mutating func offer(_ frame: Frame) -> Frame? {
        if isScheduled {
            pending = frame
            return nil
        }
        isScheduled = true
        return frame
    }

    public mutating func discardPending() { pending = nil }

    public mutating func complete() -> Frame? {
        let next = pending
        pending = nil
        isScheduled = next != nil
        return next
    }
}
