/// ENGV2BUS02: preview cadence as the engine reports it — median and p95 of the gaps
/// between consecutive presentation timestamps. Summaries go out at most once a second
/// (engineering rules §4: per-frame facts are sampled).
public struct FrameIntervalSummary: Equatable, Sendable {
    public let count: Int
    public let medianMilliseconds: Double
    public let p95Milliseconds: Double
    public let maxMilliseconds: Double

    /// Nil for fewer than two timestamps. Timestamps that do not increase (a restarted
    /// session) are skipped, not counted as gaps.
    public static func of(timestamps: [Double]) -> FrameIntervalSummary? {
        let gaps = zip(timestamps, timestamps.dropFirst()).compactMap { pair -> Double? in
            let gap = pair.1 - pair.0
            return gap > 0 && gap.isFinite ? gap * 1_000 : nil
        }
        return of(gapsMilliseconds: gaps)
    }

    public static func of(gapsMilliseconds gaps: [Double]) -> FrameIntervalSummary? {
        guard !gaps.isEmpty else { return nil }
        let sorted = gaps.sorted()
        return FrameIntervalSummary(
            count: sorted.count,
            medianMilliseconds: percentile(sorted, 0.5),
            p95Milliseconds: percentile(sorted, 0.95),
            maxMilliseconds: sorted[sorted.count - 1]
        )
    }

    /// Nearest-rank percentile of an ascending array.
    static func percentile(_ sorted: [Double], _ p: Double) -> Double {
        let rank = Int((p * Double(sorted.count)).rounded(.up))
        return sorted[min(max(rank, 1), sorted.count) - 1]
    }
}

public struct FrameIntervalWindow: Sendable {
    public let windowSeconds: Double
    private var start: Double?
    private var timestamps: [Double] = []

    public init(windowSeconds: Double = 1) {
        self.windowSeconds = windowSeconds
    }

    /// Adds one timestamp; returns a summary when the window is full and starts the next.
    public mutating func add(_ seconds: Double) -> FrameIntervalSummary? {
        guard seconds.isFinite else { return nil }
        if let last = timestamps.last, seconds < last { timestamps.removeAll(); start = nil }
        if start == nil { start = seconds }
        timestamps.append(seconds)
        guard let start, seconds - start >= windowSeconds else { return nil }
        let summary = FrameIntervalSummary.of(timestamps: timestamps)
        self.start = seconds
        timestamps = [seconds]
        return summary
    }
}
