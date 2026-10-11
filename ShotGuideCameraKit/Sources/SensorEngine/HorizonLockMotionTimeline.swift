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
        if entries.count > 256 {
            entries.removeFirst(entries.count - 256)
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

    private static func shortestAngle(_ radians: Double) -> Double {
        var value = radians.truncatingRemainder(dividingBy: 2 * .pi)
        if value > .pi { value -= 2 * .pi }
        if value < -.pi { value += 2 * .pi }
        return value
    }
}
