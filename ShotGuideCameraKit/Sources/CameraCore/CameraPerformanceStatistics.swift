import Foundation

// PERF1011A1: fixed storage, including samples arriving after an hour. Percentiles
// are upper bounds at the declared resolution; the last bin retains overflow.
public struct CameraLatencyDistribution: Sendable {
    public static let resolutionMilliseconds = 0.125
    public static let maximumBucketMilliseconds = 1_024.0
    private var buckets = [UInt64](repeating: 0, count: 8_194)
    public private(set) var count: UInt64 = 0
    public private(set) var maximumMilliseconds = 0.0
    public private(set) var totalMilliseconds = 0.0
    public private(set) var overflowCount: UInt64 = 0

    public init() {}

    public mutating func record(milliseconds: Double) {
        guard milliseconds.isFinite, milliseconds >= 0 else { return }
        let index: Int
        if milliseconds > Self.maximumBucketMilliseconds {
            index = buckets.count - 1
            overflowCount += 1
        } else {
            index = min(buckets.count - 2, Int(ceil(milliseconds / Self.resolutionMilliseconds)))
        }
        buckets[index] += 1
        count += 1
        totalMilliseconds += milliseconds
        maximumMilliseconds = max(maximumMilliseconds, milliseconds)
    }

    public func percentile(_ fraction: Double) -> Double? {
        guard count > 0, fraction.isFinite, fraction > 0, fraction <= 1 else { return nil }
        let rank = UInt64(ceil(Double(count) * fraction))
        var accumulated: UInt64 = 0
        for (index, value) in buckets.enumerated() {
            accumulated += value
            if accumulated >= rank {
                return index == buckets.count - 1 ? maximumMilliseconds
                    : min(maximumMilliseconds, Double(index) * Self.resolutionMilliseconds)
            }
        }
        return nil
    }
}

public struct CameraFrameTimingStatistics: Sendable {
    public let expectedFPS: Double?
    public private(set) var deliveredFrames: UInt64 = 0
    public private(set) var ptsRegressions: UInt64 = 0
    public private(set) var estimatedMissingFrames: UInt64 = 0
    public private(set) var gaps = CameraLatencyDistribution()
    private var lastPTS: Double?

    public init(expectedFPS: Double? = nil) {
        self.expectedFPS = expectedFPS.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }

    public mutating func record(presentationSeconds: Double) {
        guard presentationSeconds.isFinite else { return }
        deliveredFrames += 1
        defer { lastPTS = presentationSeconds }
        guard let previous = lastPTS else { return }
        let gap = presentationSeconds - previous
        if gap <= 0 { ptsRegressions += 1 }
        gaps.record(milliseconds: max(0, gap) * 1_000)
        if let expectedFPS, gap > 0 {
            let missing = (gap * expectedFPS).rounded() - 1
            if missing > 0, missing < Double(UInt64.max) {
                estimatedMissingFrames += UInt64(missing)
            }
        }
    }
}
