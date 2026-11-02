import Accelerate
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
        var clipped = [Float](repeating: 0, count: sampleCount)
        var bottom: Float = -1, top: Float = 1, routeWeight = weight
        for route in routes {
            // MULTILUT1103: a whole block at once; a non-finite sample (rare) makes its sum non-finite.
            var sum: Float = 0
            vDSP_sve(route.samples, 1, &sum, vDSP_Length(sampleCount))
            let source = sum.isFinite ? route.samples : route.samples.map { $0.isFinite ? $0 : 0 }
            // Normalized PCM averaging provides headroom without a noise gate.
            vDSP_vclip(source, 1, &bottom, &top, &clipped, 1, vDSP_Length(sampleCount))
            mixed.withUnsafeMutableBufferPointer { output in
                vDSP_vsma(clipped, 1, &routeWeight, output.baseAddress!, 1, output.baseAddress!, 1, vDSP_Length(sampleCount))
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
