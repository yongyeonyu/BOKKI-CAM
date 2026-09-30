import Foundation

// HKDEL3001A: merge HealthKit deltas without losing an unexpired Watch sample.
public enum RideHeartRateSamplePolicy {
    public static let maximumAge: TimeInterval = 10

    public static func acceptedBPM(bpm: Double, timestamp: Date, productType: String?, now: Date) -> Double? {
        guard bpm.isFinite, (20...260).contains(bpm),
              abs(now.timeIntervalSince(timestamp)) <= maximumAge,
              productType?.lowercased().hasPrefix("watch") == true else { return nil }
        return bpm
    }
}

public struct RideHeartRateSamples: Sendable {
    public struct Sample: Equatable, Sendable {
        public let id: UUID
        public let bpm: Double
        public let timestamp: Date
        public let productType: String?

        public init(id: UUID, bpm: Double, timestamp: Date, productType: String?) {
            self.id = id
            self.bpm = bpm
            self.timestamp = timestamp
            self.productType = productType
        }
    }

    private var samples: [UUID: Sample] = [:]
    public init() {}

    public mutating func merge(added: [Sample], deleted: Set<UUID>, now: Date) -> Sample? {
        for id in deleted { samples.removeValue(forKey: id) }
        for sample in added where !deleted.contains(sample.id) {
            if RideHeartRateSamplePolicy.acceptedBPM(
                bpm: sample.bpm, timestamp: sample.timestamp, productType: sample.productType, now: now
            ) != nil { samples[sample.id] = sample }
        }
        // At the deadline the provider must expire even if the clock lands exactly on it.
        samples = samples.filter {
            now.timeIntervalSince($0.value.timestamp) < RideHeartRateSamplePolicy.maximumAge
                && RideHeartRateSamplePolicy.acceptedBPM(bpm: $0.value.bpm, timestamp: $0.value.timestamp,
                                                       productType: $0.value.productType, now: now) != nil
        }
        return samples.values.max {
            if $0.timestamp != $1.timestamp { return $0.timestamp < $1.timestamp }
            return $0.id.uuidString < $1.id.uuidString
        }
    }
}
