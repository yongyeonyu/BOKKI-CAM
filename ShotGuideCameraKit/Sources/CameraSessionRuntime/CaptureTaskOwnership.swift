import Foundation

/// A task owns its pending slot independently of the capture graph generation.
/// RECICL1005: graph recovery must not strand a completed recording start.
public struct CaptureTaskOwnership: Sendable {
    public private(set) var identity: UUID?

    public init() {}

    @discardableResult
    public mutating func begin() -> UUID {
        let identity = UUID()
        self.identity = identity
        return identity
    }

    public func owns(_ identity: UUID) -> Bool {
        self.identity == identity
    }

    @discardableResult
    public mutating func finish(_ identity: UUID) -> Bool {
        guard owns(identity) else { return false }
        self.identity = nil
        return true
    }

    public mutating func invalidate() {
        identity = nil
    }
}
