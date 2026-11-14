import Foundation

// OISAU1014A: retain the selected movie cadence across short sensor gaps
// (for example a native still shutter) without shortening its audio timeline.
public struct RegularVideoFramePacing: Sendable {
    public enum Plan: Equatable, Sendable {
        case emit(repeatedStart: Double, repeatedCount: Int, current: Double)
        /// AUDIT1113 (A4): the source paused for longer than `maximumGapSeconds`. The frame is
        /// written at its own time with no held copies, so the movie keeps a gap (the player holds
        /// the last frame) and stays aligned with the uninterrupted audio. Not a failure.
        case resume(gapSeconds: Double, current: Double)
        case skip
        case invalid
    }
    public let frameDuration: Double
    private let maximumGapSeconds: Double
    private var next: Double?

    public init?(frameRate: Double, maximumGapSeconds: Double = 1) {
        guard frameRate.isFinite, frameRate > 0, maximumGapSeconds.isFinite, maximumGapSeconds > 0 else { return nil }
        frameDuration = 1 / frameRate
        guard frameDuration.isFinite, frameDuration > 0 else { return nil }
        self.maximumGapSeconds = maximumGapSeconds
    }

    public mutating func plan(sourceSeconds: Double) -> Plan {
        guard sourceSeconds.isFinite else { return .invalid }
        guard let next else {
            let following = sourceSeconds + frameDuration
            guard following.isFinite, following > sourceSeconds else { return .invalid }
            self.next = following
            return .emit(repeatedStart: sourceSeconds, repeatedCount: 0, current: sourceSeconds)
        }
        let gap = sourceSeconds - next
        if gap < -frameDuration * 0.5 { return .skip }
        if gap > maximumGapSeconds {
            let following = sourceSeconds + frameDuration
            guard following.isFinite, following > sourceSeconds else { return .invalid }
            self.next = following
            return .resume(gapSeconds: gap, current: sourceSeconds)
        }
        let rounded = (gap / frameDuration).rounded()
        guard rounded.isFinite, rounded < Double(Int.max) else { return .invalid }
        let count = max(0, Int(rounded))
        let current = next + Double(count) * frameDuration
        self.next = current + frameDuration
        return .emit(repeatedStart: next, repeatedCount: count, current: current)
    }

    public mutating func reset() { next = nil }
}
