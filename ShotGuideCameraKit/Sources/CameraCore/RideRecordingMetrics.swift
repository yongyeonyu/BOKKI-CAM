import Foundation

/// HUDREC1009: distance and pace belong to a recording, not its preview session.
public struct RideRecordingMetrics: Sendable {
    public struct Measurement: Codable, Equatable, Sendable {
        public let distanceMeters: Double
        public let elapsedSeconds: Double

        public init(distanceMeters: Double = 0, elapsedSeconds: Double = 0) {
            self.distanceMeters = distanceMeters
            self.elapsedSeconds = elapsedSeconds
        }

        public var paceSecondsPerKilometer: Double? {
            guard distanceMeters.isFinite, distanceMeters > 0,
                  elapsedSeconds.isFinite, elapsedSeconds > 0 else { return nil }
            let pace = elapsedSeconds / distanceMeters * 1_000
            return pace.isFinite ? pace : nil
        }
    }

    public private(set) var measurement = Measurement()
    private var startedAt: Double?
    private var lastSegmentEnd: Double?

    public init() {}

    public mutating func begin(atSeconds seconds: Double) {
        reset()
        guard seconds.isFinite else { return }
        startedAt = seconds
        lastSegmentEnd = seconds
    }

    public mutating func reset() {
        measurement = Measurement()
        startedAt = nil
        lastSegmentEnd = nil
    }

    /// The location reducer supplies only segments that passed its GPS checks.
    /// A segment crossing the record tap contributes only its recorded fraction.
    public mutating func consume(segmentDistanceMeters: Double, fromSeconds: Double, toSeconds: Double) {
        guard let startedAt, fromSeconds.isFinite, toSeconds.isFinite,
              segmentDistanceMeters.isFinite, segmentDistanceMeters >= 0,
              toSeconds > fromSeconds, toSeconds > startedAt,
              toSeconds > (lastSegmentEnd ?? startedAt) else { return }
        let recordedStart = max(fromSeconds, startedAt, lastSegmentEnd ?? startedAt)
        let duration = toSeconds - fromSeconds, elapsed = toSeconds - startedAt
        guard duration.isFinite, elapsed.isFinite else { return }
        let fraction = max(0, toSeconds - recordedStart) / duration
        let distance = measurement.distanceMeters + segmentDistanceMeters * fraction
        guard distance.isFinite else { return }
        measurement = Measurement(distanceMeters: distance,
            elapsedSeconds: max(measurement.elapsedSeconds, elapsed))
        lastSegmentEnd = toSeconds
    }

    public mutating func observe(atSeconds seconds: Double) {
        guard let startedAt, seconds.isFinite else { return }
        let elapsed = seconds - startedAt
        guard elapsed.isFinite else { return }
        measurement = Measurement(distanceMeters: measurement.distanceMeters,
            elapsedSeconds: max(measurement.elapsedSeconds, elapsed))
    }

    public mutating func finish(atSeconds seconds: Double) {
        observe(atSeconds: seconds)
        startedAt = nil
        lastSegmentEnd = nil
    }
}
