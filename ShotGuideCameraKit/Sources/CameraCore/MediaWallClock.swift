import Foundation

/// GPSHUD1004: persist a wall-clock anchor independently of optional sensor
/// samples, so capture time follows the same monotonic clock as media frames.
public struct MediaWallClock: Codable, Equatable, Sendable {
    public let hostTimeSeconds: Double
    // Keep fractional capture seconds even in journals using ISO-8601 Date encoding.
    private let timestampReferenceSeconds: Double
    public var timestamp: Date { Date(timeIntervalSinceReferenceDate: timestampReferenceSeconds) }

    public init?(hostTimeSeconds: Double, timestamp: Date) {
        guard hostTimeSeconds.isFinite, timestamp.timeIntervalSinceReferenceDate.isFinite else { return nil }
        self.hostTimeSeconds = hostTimeSeconds
        timestampReferenceSeconds = timestamp.timeIntervalSinceReferenceDate
    }

    public func timestamp(atHostSeconds seconds: Double) -> Date? {
        let value = timestampReferenceSeconds + (seconds - hostTimeSeconds)
        guard seconds.isFinite, hostTimeSeconds.isFinite, value.isFinite else { return nil }
        return Date(timeIntervalSinceReferenceDate: value)
    }
}
