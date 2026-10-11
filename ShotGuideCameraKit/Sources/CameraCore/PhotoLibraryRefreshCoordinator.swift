// PERF1011A1: one database operation at a time, plus one trailing refresh.
// Invalidating permission does not release a running synchronous Photos call;
// its result is discarded before the next operation may start.
public struct PhotoLibraryRefreshCoordinator: Sendable {
    public struct Ticket: Equatable, Sendable {
        fileprivate let identifier: UInt64
        fileprivate let epoch: UInt64
    }

    public struct Completion: Sendable {
        public let publish: Bool
        public let next: Ticket?
    }

    private var epoch: UInt64 = 0
    private var identifier: UInt64 = 0
    private var active: Ticket?
    private var pending = false
    public var isRunning: Bool { active != nil }

    public init() {}

    public mutating func request() -> Ticket? {
        pending = true
        guard active == nil else { return nil }
        pending = false
        identifier &+= 1
        let ticket = Ticket(identifier: identifier, epoch: epoch)
        active = ticket
        return ticket
    }

    public mutating func invalidate() {
        epoch &+= 1
        pending = false
    }

    public mutating func complete(_ ticket: Ticket) -> Completion {
        guard active == ticket else { return Completion(publish: false, next: nil) }
        active = nil
        return Completion(publish: ticket.epoch == epoch, next: pending ? request() : nil)
    }
}
