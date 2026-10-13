/// RFTOP1013A: photo and video queues share the retry contract, while each
/// queue owns its counters. Reserving an attempt happens before suspension.
public struct CaptureProcessingRetryState<Key: Hashable & Sendable>: Sendable {
    public struct Attempt: Equatable, Sendable {
        public let number: Int
        public var delaySeconds: Int { 2 * number }
    }

    public static var maximumAttempts: Int { 3 }
    private var attempts: [Key: Int] = [:]

    public init() {}

    public func count(for key: Key) -> Int { attempts[key, default: 0] }

    public func canRetry(_ key: Key) -> Bool { count(for: key) < Self.maximumAttempts }

    public mutating func reserveAttempt(for key: Key) -> Attempt? {
        guard canRetry(key) else { return nil }
        let number = count(for: key) + 1
        attempts[key] = number
        return Attempt(number: number)
    }

    public mutating func reset(_ key: Key) { attempts[key] = nil }

    public static func failureStage(after attempts: Int) -> String {
        attempts < maximumAttempts ? "Retrying (\(attempts)/\(maximumAttempts))" : "Failed"
    }
}
