import Foundation

/// HZSYNC1117 (user, 11/17: "the sensor reading and the moment the frame is rotated must be in exact sync;
/// find a way to test it, build it into the algorithm per frame, and change the model if needed").
///
/// The picture itself says when it was taken. Between two frames the image turns by some angle, measured
/// from the pixels; the motion history says how far the phone turned between any two instants. The offset
/// at which the two agree is the real delay between a frame's presentation time and the motion clock.
///
/// Model: `offset = base + exposure / 2`. `base` holds everything that does not change frame to frame
/// (rolling-shutter readout to the middle row, clock conversion, sensor latency) and is measured; the
/// exposure term follows each frame's own exposure.
public struct HorizonLockSyncEstimator: Sendable {
    /// One measured image turn between two frames.
    public struct Observation: Equatable, Sendable {
        public let startHostTime: Double
        public let endHostTime: Double
        public let startExposureSeconds: Double
        public let endExposureSeconds: Double
        /// Image-plane turn from the start frame to the end frame, in radians, sign as measured.
        public let imageTurnRadians: Double
        /// The roll the pipeline actually used to level each frame (radians, unwrapped motion roll).
        public let appliedStartRoll: Double?
        public let appliedEndRoll: Double?

        public init(
            startHostTime: Double, endHostTime: Double,
            startExposureSeconds: Double, endExposureSeconds: Double,
            imageTurnRadians: Double,
            appliedStartRoll: Double? = nil, appliedEndRoll: Double? = nil
        ) {
            self.startHostTime = startHostTime
            self.endHostTime = endHostTime
            self.startExposureSeconds = startExposureSeconds
            self.endExposureSeconds = endExposureSeconds
            self.imageTurnRadians = imageTurnRadians
            self.appliedStartRoll = appliedStartRoll
            self.appliedEndRoll = appliedEndRoll
        }
    }

    public struct Estimate: Equatable, Sendable {
        /// The measured constant part of the offset, in seconds.
        public let baseOffsetSeconds: Double
        /// Image turn per motion turn at the best offset (sign depends on the buffer orientation).
        public let gain: Double
        public let correlation: Double
        public let pairCount: Int
        /// How much the phone turned per pair (RMS, radians): too little and the offset cannot be seen.
        public let excitationRMSRadians: Double
        /// Leftover per-pair turn of the leveled picture (RMS, radians):
        /// with the roll the pipeline applied, with the roll read at the presentation time, and at the best offset.
        public let residualAppliedRMSRadians: Double?
        public let residualAtPresentationRMSRadians: Double
        public let residualAtBestRMSRadians: Double
        /// True when the data is strong enough to steer the pipeline.
        public let isConfident: Bool
    }

    public static let searchRangeSeconds: ClosedRange<Double> = -0.08...0.08
    public static let searchStepSeconds = 0.001
    public static let windowSeconds = 3.0
    public static let minimumPairs = 24
    public static let minimumExcitationRadians = 0.4 * .pi / 180
    public static let minimumCorrelation = 0.85
    public static let gainMagnitudeRange: ClosedRange<Double> = 0.6...1.6

    private(set) var observations: [Observation] = []

    public init() {}

    public var count: Int { observations.count }

    public mutating func reset() { observations.removeAll(keepingCapacity: true) }

    public mutating func add(_ observation: Observation) {
        guard observation.endHostTime > observation.startHostTime,
              observation.imageTurnRadians.isFinite,
              abs(observation.imageTurnRadians) < .pi / 4 else { return }
        observations.append(observation)
        let oldest = observation.endHostTime - Self.windowSeconds
        if let first = observations.first, first.startHostTime < oldest {
            observations.removeAll { $0.startHostTime < oldest }
        }
    }

    /// `roll(t)` is the motion roll (radians, unwrapped) at host time `t`, or nil outside the history.
    public func estimate(roll: (Double) -> Double?) -> Estimate? {
        guard observations.count >= Self.minimumPairs else { return nil }
        let steps = Int(((Self.searchRangeSeconds.upperBound - Self.searchRangeSeconds.lowerBound)
            / Self.searchStepSeconds).rounded())
        var best: (base: Double, fit: Fit)?
        var costs: [Double?] = []
        costs.reserveCapacity(steps + 1)
        for index in 0...steps {
            let base = Self.searchRangeSeconds.lowerBound + Double(index) * Self.searchStepSeconds
            let fit = Self.fit(observations, roll: roll) { time, exposure in time + base + exposure / 2 }
            costs.append(fit?.normalizedCost)
            if let fit, fit.pairs >= Self.minimumPairs, best == nil || fit.normalizedCost < best!.fit.normalizedCost {
                best = (base, fit)
            }
        }
        guard let best else { return nil }
        // Sub-millisecond refinement: fit a parabola through the best step and its neighbours.
        var refinedBase = best.base
        let bestIndex = Int(((best.base - Self.searchRangeSeconds.lowerBound) / Self.searchStepSeconds).rounded())
        if bestIndex > 0, bestIndex < costs.count - 1,
           let left = costs[bestIndex - 1], let centre = costs[bestIndex], let right = costs[bestIndex + 1] {
            let denominator = left - 2 * centre + right
            if denominator > 0 {
                refinedBase += 0.5 * (left - right) / denominator * Self.searchStepSeconds
            }
        }
        let refined = Self.fit(observations, roll: roll) { time, exposure in time + refinedBase + exposure / 2 }
            ?? best.fit
        let atPresentation = Self.fit(observations, roll: roll) { time, _ in time }
        let applied = Self.appliedResidual(observations, gain: refined.gain)
        let confident = refined.pairs >= Self.minimumPairs
            && refined.excitationRMS >= Self.minimumExcitationRadians
            && abs(refined.correlation) >= Self.minimumCorrelation
            && Self.gainMagnitudeRange.contains(abs(refined.gain))
            && refinedBase > Self.searchRangeSeconds.lowerBound + Self.searchStepSeconds
            && refinedBase < Self.searchRangeSeconds.upperBound - Self.searchStepSeconds
        return Estimate(
            baseOffsetSeconds: refinedBase,
            gain: refined.gain,
            correlation: refined.correlation,
            pairCount: refined.pairs,
            excitationRMSRadians: refined.excitationRMS,
            residualAppliedRMSRadians: applied,
            residualAtPresentationRMSRadians: atPresentation?.residualRMS(gain: refined.gain) ?? .nan,
            residualAtBestRMSRadians: refined.residualRMSAtOwnGain,
            isConfident: confident
        )
    }

    // MARK: - Fitting

    struct Fit {
        var pairs = 0
        var sumImageMotion = 0.0
        var sumMotionSquared = 0.0
        var sumImageSquared = 0.0
        var images: [Double] = []
        var motions: [Double] = []

        var gain: Double { sumMotionSquared > 0 ? sumImageMotion / sumMotionSquared : 0 }
        var correlation: Double {
            let denominator = (sumMotionSquared * sumImageSquared).squareRoot()
            return denominator > 0 ? sumImageMotion / denominator : 0
        }
        /// 1 − ρ²: the share of the image turn the motion does not explain, independent of the gain sign.
        var normalizedCost: Double { 1 - correlation * correlation }
        var excitationRMS: Double { pairs > 0 ? (sumMotionSquared / Double(pairs)).squareRoot() : 0 }
        var residualRMSAtOwnGain: Double { residualRMS(gain: gain) }

        func residualRMS(gain: Double) -> Double {
            guard pairs > 0 else { return .nan }
            var sum = 0.0
            for index in 0..<pairs {
                let residual = images[index] - gain * motions[index]
                sum += residual * residual
            }
            return (sum / Double(pairs)).squareRoot()
        }
    }

    static func fit(
        _ observations: [Observation],
        roll: (Double) -> Double?,
        sampleTime: (Double, Double) -> Double
    ) -> Fit? {
        var fit = Fit()
        fit.images.reserveCapacity(observations.count)
        fit.motions.reserveCapacity(observations.count)
        for observation in observations {
            guard let start = roll(sampleTime(observation.startHostTime, observation.startExposureSeconds)),
                  let end = roll(sampleTime(observation.endHostTime, observation.endExposureSeconds)) else { continue }
            let motion = end - start
            let image = observation.imageTurnRadians
            fit.pairs += 1
            fit.sumImageMotion += image * motion
            fit.sumMotionSquared += motion * motion
            fit.sumImageSquared += image * image
            fit.images.append(image)
            fit.motions.append(motion)
        }
        return fit.pairs > 0 ? fit : nil
    }

    static func appliedResidual(_ observations: [Observation], gain: Double) -> Double? {
        var sum = 0.0
        var count = 0
        for observation in observations {
            guard let start = observation.appliedStartRoll, let end = observation.appliedEndRoll else { continue }
            let residual = observation.imageTurnRadians - gain * (end - start)
            sum += residual * residual
            count += 1
        }
        return count > 0 ? (sum / Double(count)).squareRoot() : nil
    }
}
