/// RFTOP1013A: distinguishes timestamp-rate drift, bursty delivery, and source
/// gaps using separate clocks. The recorder supplies host time under its lock.
/// Only ten numeric sample pairs are retained; text formatting belongs at finish.
public struct VideoArrivalCadence: Sendable {
    public struct Steps: Sendable {
        public private(set) var count = 0
        public private(set) var totalSeconds = 0.0
        public private(set) var minimumSeconds: Double?
        public private(set) var maximumSeconds: Double?

        public var averageSeconds: Double? { count > 0 ? totalSeconds / Double(count) : nil }

        fileprivate mutating func record(_ step: Double) {
            count += 1
            totalSeconds += step
            minimumSeconds = min(minimumSeconds ?? step, step)
            maximumSeconds = max(maximumSeconds ?? step, step)
        }
    }

    public struct Sample: Equatable, Sendable {
        public let hostSeconds: Double
        public let sourceSeconds: Double
    }

    public private(set) var host = Steps()
    public private(set) var source = Steps()
    public private(set) var sourceSlowCount = 0
    public private(set) var sourceFastCount = 0
    public private(set) var samples: [Sample] = []
    private var previousHostSeconds: Double?
    private var previousSourceSeconds: Double?

    public init() {}

    public mutating func record(sourceSeconds: Double, hostSeconds: Double) {
        defer { previousHostSeconds = hostSeconds }

        var hostStep: Double?
        if let previousHostSeconds {
            let step = hostSeconds - previousHostSeconds
            guard step >= 0 else { return }
            hostStep = step
            host.record(step)
        }
        var sourceStep: Double?
        if let previousSourceSeconds {
            let step = sourceSeconds - previousSourceSeconds
            guard step >= 0 else { return }
            sourceStep = step
            source.record(step)
            // Preserve the recorder's diagnostic 50/66 FPS thresholds.
            if step > 0.020 { sourceSlowCount += 1 }
            if step < 0.015 { sourceFastCount += 1 }
        }
        previousSourceSeconds = sourceSeconds
        if samples.count < 10, let hostStep, let sourceStep {
            samples.append(Sample(hostSeconds: hostStep, sourceSeconds: sourceStep))
        }
    }
}
