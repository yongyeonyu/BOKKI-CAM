import Foundation

// OMNNS1010A: A linked-stereo, causal filter bank suppresses a measured
// stationary background across the spectrum. It preserves periodic detail
// and attacks, adds no sample delay, and never learns the speech onset.
final class ClearSceneStationaryNoiseReducer {
    private let sampleRate: Float = 48_000
    private let coefficients: [Float] = [80, 250, 700, 1_800, 4_200, 9_000].map {
        1 - exp(-2 * Float.pi * $0 / 48_000)
    }
    private var lowPass = [SIMD2<Float>](repeating: .zero, count: 6)
    private var noisePower = [Float](repeating: 0, count: 7)
    private var candidatePower = [Float](repeating: 0, count: 7)
    private var gains = [Float](repeating: 1, count: 7)
    private var bandSamples: [SIMD2<Float>] = []
    private var stableFrames = 0
    private var protectedFrames = 0
    private var previousPower: Float = 0
    private var hasNoiseProfile = false

    func resetNoiseProfile() {
        hasNoiseProfile = false
        stableFrames = 0
        protectedFrames = 0
        previousPower = 0
    }

    @discardableResult
    func process(_ samples: inout [Float], amount: Float) -> Bool {
        let frames = samples.count / 2
        guard frames > 0 else { return false }
        let bandCount = noisePower.count
        if bandSamples.count < frames * bandCount {
            bandSamples = [SIMD2<Float>](repeating: .zero, count: frames * bandCount)
        }
        var powers = [Float](repeating: 0, count: bandCount)
        var channelPower = SIMD2<Float>.zero
        for frame in 0..<frames {
            let input = SIMD2<Float>(samples[frame * 2], samples[frame * 2 + 1])
            channelPower += input * input
            var previousBand = SIMD2<Float>.zero
            for band in coefficients.indices {
                lowPass[band] += (input - lowPass[band]) * coefficients[band]
                let value = lowPass[band] - previousBand
                bandSamples[frame * bandCount + band] = value
                powers[band] += (value.x * value.x + value.y * value.y) * 0.5
                previousBand = lowPass[band]
            }
            let residual = input - previousBand
            bandSamples[frame * bandCount + bandCount - 1] = residual
            powers[bandCount - 1] += (residual.x * residual.x + residual.y * residual.y) * 0.5
        }
        for band in powers.indices { powers[band] /= Float(frames) }
        let power = (channelPower.x + channelPower.y) / Float(frames * 2)
        let channel = channelPower.x >= channelPower.y ? 0 : 1
        let periodic = periodicity(samples, frames: frames, channel: channel) >= 0.72
        let attack = previousPower > 0.000_000_01 && power > previousPower * 2.5
        previousPower = power
        if periodic || attack {
            protectedFrames = Int(sampleRate * 0.16)
        } else {
            protectedFrames = max(0, protectedFrames - frames)
        }

        if !periodic && !attack && protectedFrames == 0 && power > 0.000_000_01 {
            if stableFrames == 0 {
                candidatePower = powers
            } else {
                for band in powers.indices {
                    candidatePower[band] += (powers[band] - candidatePower[band]) * 0.1
                }
            }
            stableFrames += frames
            if stableFrames >= Int(sampleRate * 0.25) {
                if !hasNoiseProfile {
                    noisePower = candidatePower
                    hasNoiseProfile = true
                } else {
                    for band in powers.indices {
                        let alpha: Float = powers[band] < noisePower[band] ? 0.2 : 0.02
                        noisePower[band] += (powers[band] - noisePower[band]) * alpha
                    }
                }
            }
        } else {
            stableFrames = 0
        }

        let strength = amount.isFinite ? max(0, min(1, amount)) : 0
        var targets = [Float](repeating: 1, count: bandCount)
        if hasNoiseProfile && strength > 0 {
            for band in targets.indices {
                let cleanFraction = max(0, 1 - 1.2 * noisePower[band] / max(powers[band], 0.000_000_000_1))
                var target = max(0.2, sqrt(cleanFraction))
                // Fast, unvoiced consonants cannot be reliably distinguished
                // from a new noise. Retain their attack rather than gating it.
                if attack { target = max(target, 0.9) }
                targets[band] = 1 - strength * (1 - target)
            }
        }

        let openAlpha = 1 - exp(-1 / (sampleRate * 0.002))
        let closeAlpha = 1 - exp(-1 / (sampleRate * 0.08))
        var attenuated = false
        for frame in 0..<frames {
            var output = SIMD2<Float>.zero
            for band in targets.indices {
                let alpha = targets[band] > gains[band] ? openAlpha : closeAlpha
                gains[band] += (targets[band] - gains[band]) * alpha
                output += bandSamples[frame * bandCount + band] * gains[band]
                attenuated = attenuated || gains[band] < 0.8
            }
            samples[frame * 2] = output.x
            samples[frame * 2 + 1] = output.y
        }
        return hasNoiseProfile && strength > 0 && attenuated
    }

    private func periodicity(_ samples: [Float], frames: Int, channel: Int) -> Float {
        guard frames >= 240 else { return 0 }
        var best: Float = 0
        for lag in [48, 60, 80, 96, 120, 160, 192, 240, 320, 400] where lag < frames / 2 {
            var dot: Float = 0
            var firstPower: Float = 0
            var secondPower: Float = 0
            for frame in lag..<frames {
                let first = samples[frame * 2 + channel]
                let second = samples[(frame - lag) * 2 + channel]
                dot += first * second
                firstPower += first * first
                secondPower += second * second
            }
            let correlation = dot / sqrt(max(firstPower * secondPower, 0.000_000_000_000_000_1))
            best = max(best, correlation)
        }
        return best
    }
}
