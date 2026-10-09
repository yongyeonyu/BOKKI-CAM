import Foundation
import XCTest
import CameraQualityCore

// RFC0041006: Existing ClearScene behavioral regressions exercise the public package boundary.
final class ClearSceneSelectiveFusionEngineTests: XCTestCase {
    func testOMNASP1009NoiseAttenuationChangesDoNotClickAtTenMillisecondBoundaries() throws {
        let engine = ClearSceneSelectiveFusionEngine()
        let route = ClearSceneAudioRouteBlock(routeID: "omni", samples: [Float](repeating: 0.1, count: 960))
        let first = engine.process([route], controls: .init(noiseReduction: 0))
        let second = engine.process([route], controls: .init(noiseReduction: 1))
        XCTAssertTrue(second.decision.highConfidenceNoiseAttenuation)
        let jump = abs(try XCTUnwrap(first.samples.last) - XCTUnwrap(second.samples.first))
        XCTAssertLessThan(jump, 0.000_2, "Blockwise gain changes created a digital click: \(jump)")
        print("OMNASP1009 10ms boundary jump=\(jump)")
    }

    func testClearSceneUsesAtMostThreeUniqueRoutesAndRejectsDuplicateBeam() {
        let engine = ClearSceneSelectiveFusionEngine()
        let front = makeStereoAudioBlock(routeID: "front", frequency: 880, amplitude: 0.25)
        let duplicatedBack = ClearSceneAudioRouteBlock(routeID: "back", samples: front.samples)
        let omni = makeStereoAudioBlock(routeID: "omni", frequency: 311, amplitude: 0.18)
        let ignoredFourth = makeStereoAudioBlock(routeID: "external", frequency: 173, amplitude: 0.1)

        let result = engine.process([front, duplicatedBack, omni, ignoredFourth])

        XCTAssertEqual(result.decision.rawInputRouteCount, 4)
        XCTAssertEqual(result.decision.inputRouteCount, 3)
        XCTAssertEqual(result.decision.duplicateRouteIDs, ["back"])
        XCTAssertEqual(result.decision.droppedRouteIDs, ["back"])
        XCTAssertNil(result.decision.fallbackReason)
        XCTAssertEqual(result.samples.count, 960)
        XCTAssertEqual(
            result.decision.routeWeights.values.reduce(0, +),
            1,
            accuracy: 0.001
        )
    }

    func testClearSceneFallsBackFromThreeToTwoToOneActualRoutes() {
        let front = makeStereoAudioBlock(routeID: "front", frequency: 880, amplitude: 0.25)
        let back = makeStereoAudioBlock(routeID: "back", frequency: 440, amplitude: 0.2)
        let omni = makeStereoAudioBlock(routeID: "omni", frequency: 233, amplitude: 0.15)

        let three = ClearSceneSelectiveFusionEngine().process([front, back, omni])
        let two = ClearSceneSelectiveFusionEngine().process([front, back])
        let one = ClearSceneSelectiveFusionEngine().process([front])

        XCTAssertEqual(three.decision.inputRouteCount, 3)
        XCTAssertEqual(three.decision.rawInputRouteCount, 3)
        XCTAssertEqual(two.decision.inputRouteCount, 2)
        XCTAssertEqual(two.decision.rawInputRouteCount, 2)
        XCTAssertEqual(one.decision.inputRouteCount, 1)
        XCTAssertEqual(one.decision.rawInputRouteCount, 1)
        XCTAssertNil(three.decision.fallbackReason)
        XCTAssertEqual(two.decision.fallbackReason, "2_route_fallback")
        XCTAssertEqual(one.decision.fallbackReason, "1_route_fallback")
        XCTAssertTrue(one.decision.usedSingleReferenceFallback)
        XCTAssertEqual(one.decision.routeWeights, ["front": 1])
    }

    func testClearSceneReportsRouteCapAndDroppedRoute() {
        let routes = [
            makeStereoAudioBlock(routeID: "front", frequency: 1_200, amplitude: 0.25),
            makeStereoAudioBlock(routeID: "back", frequency: 2_400, amplitude: 0.2),
            makeStereoAudioBlock(routeID: "omni", frequency: 3_600, amplitude: 0.15),
            makeStereoAudioBlock(routeID: "external", frequency: 4_800, amplitude: 0.1)
        ]

        let result = ClearSceneSelectiveFusionEngine().process(routes)

        XCTAssertEqual(result.decision.rawInputRouteCount, 4)
        XCTAssertEqual(result.decision.inputRouteCount, 3)
        XCTAssertEqual(result.decision.droppedRouteIDs.count, 1)
        XCTAssertEqual(result.decision.fallbackReason, "route_cap_3_dropped")
        XCTAssertFalse(result.decision.routeWeights.isEmpty)
        XCTAssertLessThanOrEqual(result.decision.routeWeights.count, 3)
    }

    func testClearSceneBypassPreservesSamplesExactly() {
        let route = makeStereoAudioBlock(routeID: "front", frequency: 880, amplitude: 0.25)

        let result = ClearSceneSelectiveFusionEngine().process(
            [route],
            controls: .bypass
        )

        XCTAssertEqual(result.samples, route.samples)
        XCTAssertTrue(result.decision.bypassed)
        XCTAssertEqual(result.decision.fallbackReason, "1_route_fallback")
        XCTAssertFalse(result.decision.highConfidenceNoiseAttenuation)
    }

    func testClearSceneNoiseReductionOnlyChangesStationaryNuisance() {
        let clean = makeStereoAudioBlock(routeID: "clean", frequency: 880, amplitude: 0.25)
        let noReduction = ClearSceneSelectiveFusionEngine().process(
            [clean],
            controls: ClearSceneFusionControls(noiseReduction: 0)
        )
        let fullReduction = ClearSceneSelectiveFusionEngine().process(
            [clean],
            controls: ClearSceneFusionControls(noiseReduction: 1)
        )

        XCTAssertEqual(noReduction.samples.count, fullReduction.samples.count)
        for (left, right) in zip(noReduction.samples, fullReduction.samples) {
            XCTAssertEqual(left, right, accuracy: 0.000_001)
        }
        XCTAssertFalse(fullReduction.decision.highConfidenceNoiseAttenuation)

        let hum = makeStereoAudioBlock(routeID: "hum", frequency: 60, amplitude: 0.3)
        let untouchedHum = ClearSceneSelectiveFusionEngine().process(
            [hum],
            controls: ClearSceneFusionControls(noiseReduction: 0)
        )
        var reducedHum = untouchedHum
        let engine = ClearSceneSelectiveFusionEngine()
        for _ in 0..<40 {
            reducedHum = engine.process(
                [hum],
                controls: ClearSceneFusionControls(noiseReduction: 1)
            )
        }

        XCTAssertTrue(reducedHum.decision.highConfidenceNoiseAttenuation)
        XCTAssertLessThan(audioRMS(reducedHum.samples), audioRMS(untouchedHum.samples))
    }

    func testClearSceneFractionalDelayInterpolatesWithoutBypassMutation() {
        let samples: [Float] = [1, 1, 0, 0, 0, 0]

        let aligned = ClearSceneFractionalDelay.apply(samples, fraction: 0.5)

        XCTAssertEqual(aligned[0], 0.5, accuracy: 0.000_001)
        XCTAssertEqual(aligned[1], 0.5, accuracy: 0.000_001)
        XCTAssertEqual(aligned[2], 0.5, accuracy: 0.000_001)
        XCTAssertEqual(aligned[3], 0.5, accuracy: 0.000_001)
        XCTAssertEqual(ClearSceneFractionalDelay.apply(samples, fraction: 0), samples)
    }

    func testClearSceneAttenuatesOnlyHighConfidenceStationaryNuisance() {
        let engine = ClearSceneSelectiveFusionEngine()
        let hum = makeStereoAudioBlock(routeID: "omni", frequency: 60, amplitude: 0.3)
        var result = engine.process([hum])
        for _ in 0..<39 {
            result = engine.process([hum])
        }

        XCTAssertTrue(result.decision.highConfidenceNoiseAttenuation)
        XCTAssertLessThan(audioRMS(result.samples), audioRMS(hum.samples) * 0.8)
    }

    func testClearScenePreservesUncertainAmbienceAndSanitizesInvalidSamples() {
        let ambience = makeStereoAudioBlock(routeID: "ambient", frequency: 440, amplitude: 0.2)
        let preserved = ClearSceneSelectiveFusionEngine().process([ambience])
        XCTAssertFalse(preserved.decision.highConfidenceNoiseAttenuation)
        XCTAssertGreaterThan(audioRMS(preserved.samples), 0.05)

        let quietUncertain = makeStereoAudioBlock(
            routeID: "uncertain",
            frequency: 213,
            amplitude: 0.001
        )
        let twoRouteResult = ClearSceneSelectiveFusionEngine().process([ambience, quietUncertain])
        XCTAssertEqual(
            twoRouteResult.decision.routeWeights["uncertain"] ?? -1,
            0.15,
            accuracy: 0.001
        )

        var invalidSamples = ambience.samples
        invalidSamples[0] = .nan
        invalidSamples[1] = .infinity
        let sanitized = ClearSceneSelectiveFusionEngine().process([
            ClearSceneAudioRouteBlock(routeID: "invalid", samples: invalidSamples)
        ])
        XCTAssertTrue(sanitized.samples.allSatisfy(\.isFinite))
        XCTAssertTrue(sanitized.samples.allSatisfy { abs($0) <= 0.98 })
    }

    private func makeStereoAudioBlock(
        routeID: String,
        frequency: Double,
        amplitude: Float,
        frameCount: Int = 480
    ) -> ClearSceneAudioRouteBlock {
        var samples = [Float](repeating: 0, count: frameCount * 2)
        for frame in 0..<frameCount {
            let sample = amplitude * Float(sin(2 * Double.pi * frequency * Double(frame) / 48_000))
            samples[frame * 2] = sample
            samples[frame * 2 + 1] = sample
        }
        return ClearSceneAudioRouteBlock(routeID: routeID, samples: samples)
    }

    private func audioRMS(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let energy = samples.reduce(Float.zero) { $0 + $1 * $1 }
        return sqrt(energy / Float(samples.count))
    }

}
