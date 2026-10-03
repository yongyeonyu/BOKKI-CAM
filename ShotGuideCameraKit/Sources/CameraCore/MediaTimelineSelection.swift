import Foundation

/// PIPBG1003A: step-wise capture settings on a sorted media clock, without a
/// linear scan or allocating a timestamp array for every encoded frame.
public enum MediaTimelineSelection {
    public static func latestIndex(sampleCount: Int, at seconds: Double, timestamp: (Int) -> Double) -> Int? {
        guard sampleCount > 0, seconds.isFinite else { return nil }
        var lower = 0
        var upper = sampleCount
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if timestamp(middle) <= seconds { lower = middle + 1 } else { upper = middle }
        }
        return lower > 0 ? lower - 1 : nil
    }
}
