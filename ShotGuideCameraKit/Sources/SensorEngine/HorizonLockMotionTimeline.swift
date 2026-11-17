import Foundation

/// Thread-safe timestamped motion history used by Horizon Lock frame routing.
/// Samples are unwrapped before interpolation, so a crossing from +π to -π
/// remains a small motion.
public final class HorizonLockMotionTimeline: @unchecked Sendable {
    private struct Entry {
        let timestamp: Double
        let rawRoll: Double
        let unwrappedRoll: Double
        let rotationRate: SIMD3<Double>?
    }

    private let lock = NSLock()
    private var entries: [Entry] = []

    public init() {}

    public func reset() {
        lock.withLock { entries.removeAll(keepingCapacity: true) }
    }

    /// The most recent sample's unwrapped roll and its timestamp, or nil when
    /// empty. Used as a clock-offset-immune fallback: aligning the capture PTS
    /// to Core Motion's timebase can carry a fixed offset (measured ~1.5 s on
    /// device between the converted PTS and the motion timestamp), which makes
    /// timestamped interpolation read a stale point every frame and the horizon
    /// correction jitter against the real device attitude. At preview/record
    /// rates the newest 120 Hz sample is within ~16 ms of the frame, so using
    /// it directly is accurate and does not depend on the two clocks agreeing.
    public var latestUnwrappedRoll: (timestamp: Double, roll: Double)? {
        lock.withLock {
            entries.last.map { ($0.timestamp, $0.unwrappedRoll) }
        }
    }

    /// Drops history older than a coordinate-reference boundary. A rebase only
    /// invalidates samples taken before the new reference; entries after the
    /// boundary stay usable so the correction does not stall while waiting for
    /// fresh samples. Interpolation never straddles two references.
    public func trim(before timestamp: Double) {
        guard timestamp.isFinite else { return }
        lock.withLock {
            entries.removeAll { $0.timestamp < timestamp }
        }
    }

    public func append(_ sample: HorizonLockMotionSample) {
        guard sample.hostTimestamp.isFinite, sample.rollRadians.isFinite else { return }
        lock.lock()
        defer { lock.unlock() }
        if let last = entries.last, sample.hostTimestamp <= last.timestamp {
            return
        }
        let unwrapped = entries.last.map {
            $0.unwrappedRoll + Self.shortestAngle(sample.rollRadians - $0.rawRoll)
        } ?? sample.rollRadians
        entries.append(Entry(
            timestamp: sample.hostTimestamp,
            rawRoll: sample.rollRadians,
            unwrappedRoll: unwrapped,
            rotationRate: sample.rotationRate.flatMap {
                $0.x.isFinite && $0.y.isFinite && $0.z.isFinite ? $0 : nil
            }
        ))
        if entries.count > Self.capacity {
            entries.removeFirst(entries.count - Self.capacity)
        }
    }

    /// STBAUT1011: gyro correction must use the captured frame's time, not
    /// the newest delivered motion sample (which may already be in the future
    /// relative to that frame). Shares the existing bounded motion history.
    public func rotationRate(at timestamp: Double, maximumExtrapolationSeconds: Double = 0.25)
        -> SIMD3<Double>? {
        guard timestamp.isFinite, maximumExtrapolationSeconds >= 0 else { return nil }
        return lock.withLock {
            guard let first = entries.first, let last = entries.last else { return nil }
            if timestamp <= first.timestamp {
                return first.timestamp - timestamp <= maximumExtrapolationSeconds ? first.rotationRate : nil
            }
            if timestamp >= last.timestamp {
                return timestamp - last.timestamp <= maximumExtrapolationSeconds ? last.rotationRate : nil
            }
            var low = 1, high = entries.count - 1
            while low < high {
                let mid = (low + high) / 2
                if entries[mid].timestamp < timestamp { low = mid + 1 } else { high = mid }
            }
            let upper = entries[low], lower = entries[low - 1]
            if timestamp == upper.timestamp { return upper.rotationRate }
            guard upper.timestamp - lower.timestamp <= maximumExtrapolationSeconds,
                  let a = lower.rotationRate, let b = upper.rotationRate else { return nil }
            let fraction = (timestamp - lower.timestamp) / (upper.timestamp - lower.timestamp)
            return a + (b - a) * fraction
        }
    }

    public func rollRadians(
        at timestamp: Double,
        maximumExtrapolationSeconds: Double = .infinity
    ) -> Double? {
        guard timestamp.isFinite else { return nil }
        guard maximumExtrapolationSeconds >= 0 else { return nil }
        lock.lock()
        defer { lock.unlock() }
        guard let first = entries.first else { return nil }
        if timestamp <= first.timestamp {
            return first.timestamp - timestamp <= maximumExtrapolationSeconds
                ? first.unwrappedRoll
                : nil
        }
        guard let last = entries.last else { return nil }
        guard timestamp < last.timestamp else {
            return timestamp - last.timestamp <= maximumExtrapolationSeconds
                ? last.unwrappedRoll
                : nil
        }
        var lowerBound = 0
        var upperBound = entries.count
        while lowerBound < upperBound {
            let midpoint = lowerBound + (upperBound - lowerBound) / 2
            if entries[midpoint].timestamp < timestamp {
                lowerBound = midpoint + 1
            } else {
                upperBound = midpoint
            }
        }
        guard lowerBound < entries.count else { return last.unwrappedRoll }
        let upperIndex = lowerBound
        let upper = entries[upperIndex]
        let lower = entries[max(0, upperIndex - 1)]
        let duration = upper.timestamp - lower.timestamp
        guard duration > 0 else { return upper.unwrappedRoll }
        let fraction = min(1, max(0, (timestamp - lower.timestamp) / duration))
        return lower.unwrappedRoll + (upper.unwrappedRoll - lower.unwrappedRoll) * fraction
    }

    /// HZSYNC1117: the roll at a frame's capture time. Inside the history it interpolates; past the newest
    /// sample (the sample for that instant has not been delivered yet) it continues the newest two samples'
    /// slope for at most `forwardExtrapolationSeconds` instead of holding the newest value, so a fast turn is
    /// not corrected late by one sample interval. Before the oldest sample it returns nil.
    public func capturedRoll(
        at timestamp: Double,
        forwardExtrapolationSeconds: Double
    ) -> (roll: Double, extrapolatedSeconds: Double)? {
        guard timestamp.isFinite, forwardExtrapolationSeconds >= 0 else { return nil }
        let tail: (previous: Entry?, last: Entry)? = lock.withLock {
            guard let last = entries.last else { return nil }
            return (entries.count > 1 ? entries[entries.count - 2] : nil, last)
        }
        guard let tail else { return nil }
        guard timestamp > tail.last.timestamp else {
            return rollRadians(at: timestamp, maximumExtrapolationSeconds: 0).map { ($0, 0) }
        }
        let ahead = timestamp - tail.last.timestamp
        guard ahead <= forwardExtrapolationSeconds else { return nil }
        guard let previous = tail.previous else { return (tail.last.unwrappedRoll, ahead) }
        let interval = tail.last.timestamp - previous.timestamp
        // A gap longer than a few sample intervals is not a slope; hold the newest value.
        guard interval > 0, interval <= Self.maximumSlopeIntervalSeconds else {
            return (tail.last.unwrappedRoll, ahead)
        }
        let slope = (tail.last.unwrappedRoll - previous.unwrappedRoll) / interval
        return (tail.last.unwrappedRoll + slope * ahead, ahead)
    }

    static let maximumSlopeIntervalSeconds = 0.05
    /// HZSYNC1117: about 5 s at 120 Hz, so the sync estimator can search ±80 ms around a 3 s window.
    static let capacity = 640

    private static func shortestAngle(_ radians: Double) -> Double {
        var value = radians.truncatingRemainder(dividingBy: 2 * .pi)
        if value > .pi { value -= 2 * .pi }
        if value < -.pi { value += 2 * .pi }
        return value
    }
}
