import Foundation

/// OMNMX1015A: The caller aligns/resamples PCM to a common 48 kHz timeline.
/// Keep every distinct input, including quiet or acoustically identical ports.
/// No noise profiling, speech selection, DC filtering or spectral processing.
public enum ClearSceneSynchronizedMixer {
    public static let algorithm = "SynchronizedAllInputMix.v1"

    public static func process(_ blocks: [ClearSceneAudioRouteBlock]) -> ClearSceneFusionOutput {
        var seen = Set<String>()
        let routes = blocks.filter {
            !$0.routeID.isEmpty && $0.samples.count >= 2 && seen.insert($0.routeID).inserted
        }
        let sampleCount = (routes.map { $0.samples.count / 2 }.min() ?? 0) * 2
        let weight: Float = routes.isEmpty ? 0 : 1 / Float(routes.count)
        var mixed = [Float](repeating: 0, count: sampleCount)
        for route in routes {
            for index in 0..<sampleCount {
                let sample = route.samples[index]
                // Normalized PCM averaging provides headroom without a noise gate.
                mixed[index] += (sample.isFinite ? max(-1, min(1, sample)) : 0) * weight
            }
        }
        return ClearSceneFusionOutput(samples: mixed, decision: ClearSceneFusionDecision(
            rawInputRouteCount: routes.count, inputRouteCount: routes.count,
            voiceRouteID: nil, ambientRouteID: nil, duplicateRouteIDs: [], droppedRouteIDs: [],
            routeWeights: Dictionary(uniqueKeysWithValues: routes.map { ($0.routeID, weight) }),
            highConfidenceNoiseAttenuation: false, usedSingleReferenceFallback: routes.count == 1,
            fallbackReason: routes.isEmpty ? "no_valid_route" : nil, bypassed: false
        ))
    }
}
