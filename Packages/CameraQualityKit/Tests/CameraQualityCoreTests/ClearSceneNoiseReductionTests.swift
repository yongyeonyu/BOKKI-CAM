import Foundation
import XCTest
import CameraQualityCore

// OMNNS1010A: Compare the same deterministic signal rather than recordings
// captured at different times, which cannot establish noise suppression.
final class ClearSceneNoiseReductionTests: XCTestCase {
    func testStationaryBroadbandNoiseIsReducedWithoutChangingSampleCount() {
        let samples = noise(frames: 48_000 * 3, amplitude: 0.12)
        let output = process(samples)
        XCTAssertEqual(output.count, samples.count)
        XCTAssertTrue(output.allSatisfy(\.isFinite))
        let inputRMS = rms(Array(samples.suffix(48_000 * 2)))
        let outputRMS = rms(Array(output.suffix(48_000 * 2)))
        let ratio = outputRMS / inputRMS
        print("OMNNS1010A broadband noise ratio=\(ratio), dB=\(20 * log10(ratio))")
        XCTAssertLessThan(ratio, 0.5, "Stationary broadband noise was retained almost unchanged")
    }

    func testCleanPeriodicSignalAndQuietVoiceAreNotLearnedAsNoise() {
        for amplitude: Float in [0.2, 0.001] {
            let input = tone(frames: 48_000 * 2, frequency: 880, amplitude: amplitude)
            let reference = process(input, controls: .init(noiseReduction: 0))
            let reduced = process(input)
            XCTAssertEqual(reference.count, reduced.count)
            XCTAssertLessThan(rms(zip(reference, reduced).map { $0.0 - $0.1 }), amplitude * 0.02)
        }
    }

    func testVoiceEmergingFromNoiseKeepsItsLevelWhileBackgroundFalls() {
        var input = noise(frames: 48_000 * 3, amplitude: 0.08)
        let voice = tone(frames: 48_000 * 2, frequency: 1_200, amplitude: 0.2)
        for i in voice.indices { input[48_000 * 2 + i] += voice[i] }
        let reference = process(input, controls: .init(noiseReduction: 0))
        let reduced = process(input)
        let referenceVoice = toneAmplitude(Array(reference.suffix(48_000 * 2)), frequency: 1_200)
        let reducedVoice = toneAmplitude(Array(reduced.suffix(48_000 * 2)), frequency: 1_200)
        print("OMNNS1010A voice level ratio=\(reducedVoice / referenceVoice)")
        XCTAssertGreaterThan(reducedVoice / referenceVoice, 0.85)
        let referenceBackground = rms(Array(reference[(24_000 * 2)..<(48_000 * 2)]))
        let reducedBackground = rms(Array(reduced[(24_000 * 2)..<(48_000 * 2)]))
        XCTAssertLessThan(reducedBackground / referenceBackground, 0.5)
    }

    func testOppositePhaseStereoKeepsVoiceAndChannelRelationship() {
        let input = tone(frames: 48_000, frequency: 880, amplitude: 0.2, oppositePhase: true)
        let output = process(input)
        XCTAssertEqual(output.count, input.count)
        XCTAssertGreaterThan(rms(output), 0.1)
        for frame in 0..<(output.count / 2) {
            XCTAssertEqual(output[frame * 2], -output[frame * 2 + 1], accuracy: 0.000_01)
        }
    }

    func testBypassPreservesNoiseExactly() {
        let input = noise(frames: 48_000, amplitude: 0.12)
        XCTAssertEqual(process(input, controls: .bypass), input)
    }

    func testConfidentVoiceDoesNotReceiveFixedLoudAmbientMix() {
        let frames = 48_000 * 3
        var front = noise(frames: frames, amplitude: 0.006)
        let back = noise(frames: frames, amplitude: 0.12, seed: 1011)
        let omni = noise(frames: frames, amplitude: 0.08, seed: 1012)
        let voice = tone(frames: 48_000 * 2, frequency: 1_200, amplitude: 0.25)
        for i in voice.indices { front[48_000 * 2 + i] += voice[i] }
        let engine = ClearSceneSelectiveFusionEngine()
        var result: ClearSceneFusionOutput?
        for start in stride(from: 0, to: front.count, by: 960) {
            let end = min(start + 960, front.count)
            result = engine.process([
                .init(routeID: "front", samples: Array(front[start..<end])),
                .init(routeID: "back", samples: Array(back[start..<end])),
                .init(routeID: "omni", samples: Array(omni[start..<end]))
            ])
        }
        XCTAssertEqual(result?.decision.voiceRouteID, "front")
        XCTAssertGreaterThan(result?.decision.routeWeights["front"] ?? 0, 0.94)
        XCTAssertEqual(result?.decision.inputRouteCount, 3)
    }

    func testShortUnvoicedAttackIsProtectedAfterNoiseCalibration() {
        var input = noise(frames: 48_000 + 480, amplitude: 0.08)
        let burst = noise(frames: 480, amplitude: 0.4, seed: 1013)
        input.replaceSubrange(96_000..<input.count, with: burst)
        let reference = process(input, controls: .init(noiseReduction: 0))
        let reduced = process(input)
        XCTAssertGreaterThan(rms(Array(reduced.suffix(240))) / rms(Array(reference.suffix(240))), 0.75)
    }

    private func process(
        _ samples: [Float],
        controls: ClearSceneFusionControls = .default
    ) -> [Float] {
        let engine = ClearSceneSelectiveFusionEngine()
        var output: [Float] = []
        output.reserveCapacity(samples.count)
        for start in stride(from: 0, to: samples.count, by: 960) {
            let block = Array(samples[start..<min(start + 960, samples.count)])
            output += engine.process([
                .init(routeID: "omni", samples: block)
            ], controls: controls).samples
        }
        return output
    }

    private func noise(frames: Int, amplitude: Float, seed: UInt64 = 0x4f4d4e4e53313010) -> [Float] {
        var state = seed
        return (0..<(frames * 2)).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1
            return (Float(state >> 40) / Float(1 << 24) * 2 - 1) * amplitude
        }
    }

    private func tone(
        frames: Int,
        frequency: Double,
        amplitude: Float,
        oppositePhase: Bool = false
    ) -> [Float] {
        var result = [Float](repeating: 0, count: frames * 2)
        for frame in 0..<frames {
            let value = amplitude * Float(sin(2 * Double.pi * frequency * Double(frame) / 48_000))
            result[frame * 2] = value
            result[frame * 2 + 1] = oppositePhase ? -value : value
        }
        return result
    }

    private func rms(_ samples: [Float]) -> Float {
        sqrt(samples.reduce(0) { $0 + $1 * $1 } / Float(max(samples.count, 1)))
    }

    private func toneAmplitude(_ samples: [Float], frequency: Double) -> Float {
        var sine: Double = 0
        var cosine: Double = 0
        let frames = samples.count / 2
        for frame in 0..<frames {
            let phase = 2 * Double.pi * frequency * Double(frame) / 48_000
            let value = Double(samples[frame * 2])
            sine += value * sin(phase)
            cosine += value * cos(phase)
        }
        return Float(2 * hypot(sine, cosine) / Double(max(frames, 1)))
    }
}
