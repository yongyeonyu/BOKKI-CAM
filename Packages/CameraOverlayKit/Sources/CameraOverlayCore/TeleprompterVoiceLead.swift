import Foundation

/// VOICELEAD1120: speech recognition reports a word a moment after it is said, so a prompter that
/// shows the recognized position is a beat behind the speaker. This keeps the reading position a little
/// ahead by the speaker's own pace: recognized offset + speaking rate x (latency + time since the last
/// move), and never past the passage after the recognized one.
/// VOICESYNC1123: with volatile and fast results the recognized offset already matches the spoken
/// position within about half a second (iPhone 18 Pro Max, Korean TTS at 6.4 characters a second over
/// 23 s), while the old 0.8 s + 1 s lead and two passages ahead put the shown line 1.3-2.6 s early.
/// The lead now only covers the gap between result bursts.
/// Pure and bounded (a fixed number of rate samples); the reader feeds it every recognition result.
public struct TeleprompterVoiceLead: Sendable {
    /// Delay between a spoken word and its volatile result (VOICESYNC1123: about 0-0.5 s).
    public static let latency: TimeInterval = 0.3
    /// After this long without a recognized move the speaker has paused: the lead stops growing.
    public static let extrapolationLimit: TimeInterval = 0.6
    /// The rate needs at least this much speech before the lead turns on.
    static let minimumRateSpan: TimeInterval = 0.6
    /// The shown line is at most the one after the line being spoken.
    static let passagesAhead = 1
    /// The rate looks back this far, so a change of pace shows within a few seconds.
    static let rateWindow: TimeInterval = 4.0
    static let sampleLimit = 32
    /// Faster than any speaker (characters per second): anything above is a recognition jump, not speech.
    static let maximumRate = 30.0

    private var samples: [(time: TimeInterval, offset: Int)] = []
    /// Last recognized source offset (just after the last matched character).
    public private(set) var recognizedOffset = 0

    public init() {}

    public mutating func reset(to offset: Int) {
        samples.removeAll(keepingCapacity: true)
        recognizedOffset = offset
    }

    /// A step back this small is recognition settling a word ("camera app" read as "camera ad"), not
    /// the speaker going back: it must not pull the shown line back by the whole lead.
    public static let jitterCharacters = 8

    /// Records a recognized move and returns true when it is a re-read the reader should follow back.
    /// A small step back is ignored; a real re-read restarts the rate.
    @discardableResult
    public mutating func observe(offset: Int, at time: TimeInterval) -> Bool {
        if offset < recognizedOffset, offset >= recognizedOffset - Self.jitterCharacters { return false }
        let reread = offset < recognizedOffset
        if reread { samples.removeAll(keepingCapacity: true) }
        recognizedOffset = offset
        samples.append((time, offset))
        if samples.count > Self.sampleLimit { samples.removeFirst(samples.count - Self.sampleLimit) }
        while let first = samples.first, samples.count > 2, time - first.time > Self.rateWindow {
            samples.removeFirst()
        }
        return reread
    }

    /// Characters per second over the recent window, nil until there is enough speech to tell.
    public var rate: Double? {
        guard let first = samples.first, let last = samples.last else { return nil }
        let span = last.time - first.time
        guard span >= Self.minimumRateSpan, last.offset > first.offset else { return nil }
        return min(Self.maximumRate, Double(last.offset - first.offset) / span)
    }

    /// Source offset the reader should show at `time`: ahead of the recognized offset, but never past
    /// the end of the passage after the one being spoken.
    public func displayOffset(at time: TimeInterval, in passages: [TeleprompterPassage]) -> Int {
        guard let rate, let last = samples.last, !passages.isEmpty else { return recognizedOffset }
        let since = min(Self.extrapolationLimit, max(0, time - last.time))
        let lead = Int((rate * (Self.latency + since)).rounded())
        let spoken = Self.passageIndex(containing: max(0, recognizedOffset - 1), in: passages)
        let limit = passages[min(passages.count - 1, spoken + Self.passagesAhead)].sourceRange.upperBound
        return min(limit, recognizedOffset + max(0, lead))
    }

    static func passageIndex(containing offset: Int, in passages: [TeleprompterPassage]) -> Int {
        var low = 0
        var high = passages.count
        while low < high {
            let middle = low + (high - low) / 2
            if passages[middle].sourceRange.upperBound <= offset { low = middle + 1 } else { high = middle }
        }
        return min(low, passages.count - 1)
    }
}
