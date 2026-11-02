import Accelerate
import Foundation

// RFC0041006: Platform-independent stereo fusion; one engine per serial producer.
public struct ClearSceneAudioRouteBlock: Equatable, Sendable {
    public let routeID: String
    /// Interleaved stereo Float32 samples at 48 kHz.
    public let samples: [Float]

    public init(routeID: String, samples: [Float]) {
        self.routeID = routeID
        self.samples = samples
    }
}

public struct ClearSceneFusionControls: Equatable, Sendable {
    /// 0 keeps stationary nuisance at its measured level; 1 applies the
    /// maximum conservative reduction of measured stationary background,
    /// preserving clean speech and stereo detail.
    public let noiseReduction: Float
    public let bypass: Bool

    public init(noiseReduction: Float = 1, bypass: Bool = false) {
        self.noiseReduction = max(0, min(1, noiseReduction))
        self.bypass = bypass
    }

    public static let `default` = ClearSceneFusionControls()
    public static let bypass = ClearSceneFusionControls(noiseReduction: 0, bypass: true)
}

public enum ClearSceneFractionalDelay {
    /// Linear interpolation is the smallest safe correction for a residual
    /// sub-sample PTS offset; longer drift needs a clock-aware resampler.
    public static func apply(
        _ samples: [Float],
        fraction: Double,
        previousFrame: (left: Float, right: Float)? = nil
    ) -> [Float] {
        guard samples.count >= 2 else { return samples }
        let fraction = max(0, min(0.999_999, fraction))
        guard fraction > 0.000_001 else { return samples }
        var aligned = samples
        var weight = Float(fraction)
        var remainder = 1 - weight
        aligned[0] = (previousFrame?.left ?? 0) * weight + samples[0] * remainder
        aligned[1] = (previousFrame?.right ?? 0) * weight + samples[1] * remainder
        // MULTILUT1103: interleaved stereo, so one frame back is two samples back.
        let frames = samples.count / 2
        if frames > 1 {
            samples.withUnsafeBufferPointer { source in
                aligned.withUnsafeMutableBufferPointer { output in
                    vDSP_vsmsma(source.baseAddress!, 1, &weight, source.baseAddress! + 2, 1, &remainder,
                                output.baseAddress! + 2, 1, vDSP_Length((frames - 1) * 2))
                }
            }
        }
        return aligned
    }
}

public struct ClearSceneFusionDecision: Equatable, Sendable {
    /// Number of valid, unique route blocks received before duplicate/cap filtering.
    public let rawInputRouteCount: Int
    /// Number of routes retained for this block after duplicate/cap filtering.
    public let inputRouteCount: Int
    public let voiceRouteID: String?
    public let ambientRouteID: String?
    public let duplicateRouteIDs: [String]
    public let droppedRouteIDs: [String]
    public let routeWeights: [String: Float]
    public let highConfidenceNoiseAttenuation: Bool
    public let usedSingleReferenceFallback: Bool
    public let fallbackReason: String?
    public let bypassed: Bool
}

public struct ClearSceneFusionOutput: Equatable, Sendable {
    public let samples: [Float]
    public let decision: ClearSceneFusionDecision
}

/// Conservative 48 kHz / 10 ms selective fusion for the final companion render.
/// It never invents a route, never combines more than three public inputs, and
/// keeps uncertain ambience in the mix.
public final class ClearSceneSelectiveFusionEngine {
    private struct RouteMetrics {
        let rms: Float
        let voice: Float
        let ambience: Float
        let nuisance: Float
        let clipping: Float
    }

    private struct RouteState {
        var noiseFloor: Float = 0.000_1
        var hasNoiseEstimate = false
        var voiceTotal: Float = 0
        var ambienceTotal: Float = 0
        var nuisanceTotal: Float = 0
        var metricCount = 0
    }

    private let sampleRate: Float = 48_000
    private let maximumRouteCount = 3
    private let decisionBlockCount = 20
    private let winnerMargin: Float = 0.08
    private let switchConfirmationWindows = 2
    private var routeStates: [String: RouteState] = [:]
    private var currentVoiceRouteID: String?
    private var currentAmbientRouteID: String?
    private var voiceChallenger: (routeID: String, windows: Int)?
    private var ambientChallenger: (routeID: String, windows: Int)?
    private var currentWeights: [String: Float] = [:]
    private var blocksInDecisionWindow = 0
    private var previousInput = SIMD2<Float>(repeating: 0)
    private var previousDCOutput = SIMD2<Float>(repeating: 0)
    private var previousNoiseEstimate = SIMD2<Float>(repeating: 0)
    private var noiseReductionGain: Float = 0
    private var limiterGain: Float = 1
    private let stationaryNoiseReducer = ClearSceneStationaryNoiseReducer()
    private var previousNoiseRouteIDs: Set<String> = []

    public init() {}

    public func process(
        _ routeBlocks: [ClearSceneAudioRouteBlock],
        controls: ClearSceneFusionControls = .default
    ) -> ClearSceneFusionOutput {
        let routes = uniqueRoutes(routeBlocks)
        guard let frameCount = routes.map({ $0.samples.count / 2 }).min(), frameCount > 0 else {
            return ClearSceneFusionOutput(
                samples: [],
                decision: ClearSceneFusionDecision(
                    rawInputRouteCount: 0,
                    inputRouteCount: 0,
                    voiceRouteID: nil,
                    ambientRouteID: nil,
                    duplicateRouteIDs: [],
                    droppedRouteIDs: [],
                    routeWeights: [:],
                    highConfidenceNoiseAttenuation: false,
                    usedSingleReferenceFallback: true,
                    fallbackReason: "no_valid_route",
                    bypassed: controls.bypass
                )
            )
        }
        let sampleCount = frameCount * 2
        let clippedRoutes = routes.allSatisfy { $0.samples.count == sampleCount }
            ? routes
            : routes.map {
                ClearSceneAudioRouteBlock(
                    routeID: $0.routeID,
                    samples: Array($0.samples.prefix(sampleCount))
                )
            }
        let metrics = Dictionary(uniqueKeysWithValues: clippedRoutes.map { route in
            (route.routeID, measure(route))
        })
        let duplicateRouteIDs = duplicateRoutes(clippedRoutes, metrics: metrics)
        let deduplicatedRoutes = clippedRoutes.filter { !duplicateRouteIDs.contains($0.routeID) }
        let selectedRoutes = selectMaximumRoutes(deduplicatedRoutes, metrics: metrics)
        let selectedRouteIDs = Set(selectedRoutes.map(\.routeID))
        let droppedRouteIDs = clippedRoutes
            .map(\.routeID)
            .filter { !selectedRouteIDs.contains($0) }
        accumulate(metrics: metrics, activeRouteIDs: selectedRoutes.map(\.routeID))
        selectInitialRoutes(metrics: metrics, activeRoutes: selectedRoutes)
        if blocksInDecisionWindow >= decisionBlockCount {
            updateRouteSelection(activeRouteIDs: selectedRoutes.map(\.routeID))
            resetDecisionWindow()
        }

        let fallbackReason: String? = if selectedRoutes.isEmpty {
            "no_valid_route"
        } else if !droppedRouteIDs.isEmpty, deduplicatedRoutes.count > maximumRouteCount {
            "route_cap_3_dropped"
        } else if selectedRoutes.count < maximumRouteCount {
            duplicateRouteIDs.isEmpty
                ? "\(selectedRoutes.count)_route_fallback"
                : "duplicate_beam_removed_\(selectedRoutes.count)"
        } else {
            nil
        }

        if controls.bypass {
            let reference = selectedRoutes.first
            return ClearSceneFusionOutput(
                samples: reference?.samples.map { finiteSample($0) } ?? [],
                decision: ClearSceneFusionDecision(
                    rawInputRouteCount: routes.count,
                    inputRouteCount: selectedRoutes.count,
                    voiceRouteID: reference?.routeID,
                    ambientRouteID: reference?.routeID,
                    duplicateRouteIDs: duplicateRouteIDs.sorted(),
                    droppedRouteIDs: droppedRouteIDs.sorted(),
                    routeWeights: reference.map { [$0.routeID: Float(1)] } ?? [:],
                    highConfidenceNoiseAttenuation: false,
                    usedSingleReferenceFallback: selectedRoutes.count <= 1,
                    fallbackReason: fallbackReason,
                    bypassed: true
                )
            )
        }

        let targetWeights = targetWeights(
            activeRoutes: selectedRoutes,
            metrics: metrics,
            noiseReduction: controls.noiseReduction
        )
        let previousWeights = currentWeights
        smoothWeights(toward: targetWeights, frameCount: frameCount)
        let selectedNuisance = currentWeights.reduce(Float.zero) { partial, item in
            partial + (metrics[item.key]?.nuisance ?? 0) * item.value
        }
        let shouldAttenuateNoise = selectedNuisance >= 0.82
        var mixed = mix(
            activeRoutes: selectedRoutes,
            weights: currentWeights,
            previousWeights: previousWeights.isEmpty ? currentWeights : previousWeights,
            frameCount: frameCount
        )
        applyDCBlockerAndNoiseReduction(
            to: &mixed,
            noiseReduction: controls.noiseReduction,
            suppressStationaryNoise: shouldAttenuateNoise
        )
        // OMNNS1010A: Do not reuse one microphone's background profile after
        // switching to a different public input, including an external route.
        if previousNoiseRouteIDs != selectedRouteIDs {
            stationaryNoiseReducer.resetNoiseProfile()
            previousNoiseRouteIDs = selectedRouteIDs
        }
        let broadbandNoiseAttenuated = stationaryNoiseReducer.process(
            &mixed, amount: controls.noiseReduction
        )
        applyLimiter(to: &mixed)
        let usedSingleReference = currentWeights.values.filter { $0 > 0.01 }.count <= 1
        return ClearSceneFusionOutput(
            samples: mixed,
            decision: ClearSceneFusionDecision(
                rawInputRouteCount: routes.count,
                inputRouteCount: selectedRoutes.count,
                voiceRouteID: currentVoiceRouteID,
                ambientRouteID: currentAmbientRouteID,
                duplicateRouteIDs: duplicateRouteIDs.sorted(),
                droppedRouteIDs: droppedRouteIDs.sorted(),
                routeWeights: currentWeights,
                highConfidenceNoiseAttenuation: shouldAttenuateNoise || broadbandNoiseAttenuated,
                usedSingleReferenceFallback: usedSingleReference,
                fallbackReason: fallbackReason,
                bypassed: false
            )
        )
    }

    private func uniqueRoutes(_ routeBlocks: [ClearSceneAudioRouteBlock]) -> [ClearSceneAudioRouteBlock] {
        var seen = Set<String>()
        return routeBlocks.filter {
            !$0.routeID.isEmpty
                && $0.samples.count >= 2
                && seen.insert($0.routeID).inserted
        }
    }

    private func selectMaximumRoutes(
        _ routes: [ClearSceneAudioRouteBlock],
        metrics: [String: RouteMetrics]
    ) -> [ClearSceneAudioRouteBlock] {
        routes.enumerated()
            .sorted { left, right in
                let leftQuality = quality(metrics[left.element.routeID])
                let rightQuality = quality(metrics[right.element.routeID])
                if leftQuality != rightQuality { return leftQuality > rightQuality }
                return left.offset < right.offset
            }
            .prefix(maximumRouteCount)
            .map(\.element)
    }

    private func measure(_ route: ClearSceneAudioRouteBlock) -> RouteMetrics {
        let frameCount = route.samples.count / 2
        guard frameCount > 0 else {
            return RouteMetrics(rms: 0, voice: 0, ambience: 0, nuisance: 0, clipping: 0)
        }
        var energy: Float = 0
        var lowEnergy: Float = 0
        var differenceEnergy: Float = 0
        var zeroCrossings = 0
        var clipped = 0
        var previous: Float = 0
        var lowPass: Float = 0
        let lowPassAlpha = 1 - exp(-2 * Float.pi * 160 / sampleRate)
        for frame in 0..<frameCount {
            let left = finiteSample(route.samples[frame * 2])
            let right = finiteSample(route.samples[frame * 2 + 1])
            let mono = (left + right) * 0.5
            energy += mono * mono
            let delta = mono - previous
            differenceEnergy += delta * delta
            if frame > 0, (mono >= 0) != (previous >= 0) { zeroCrossings += 1 }
            lowPass += lowPassAlpha * (mono - lowPass)
            lowEnergy += lowPass * lowPass
            if max(abs(left), abs(right)) >= 0.98 { clipped += 1 }
            previous = mono
        }
        let inverseCount = 1 / Float(frameCount)
        let rms = sqrt(max(energy * inverseCount, 0))
        let differenceRMS = sqrt(max(differenceEnergy * inverseCount, 0))
        let lowRatio = min(1, lowEnergy / max(energy, 0.000_000_1))
        let zeroCrossingRate = Float(zeroCrossings) * inverseCount
        let clipping = Float(clipped) * inverseCount
        var state = routeStates[route.routeID] ?? RouteState()
        if !state.hasNoiseEstimate {
            state.noiseFloor = max(rms, 0.000_01)
            state.hasNoiseEstimate = true
        } else if rms < state.noiseFloor {
            state.noiseFloor = max(0.000_01, state.noiseFloor * 0.8 + rms * 0.2)
        } else if rms < state.noiseFloor * 1.8 {
            state.noiseFloor = state.noiseFloor * 0.995 + rms * 0.005
        }
        routeStates[route.routeID] = state
        let snrDecibels = 20 * log10(max(rms, 0.000_01) / max(state.noiseFloor, 0.000_01))
        let speechPresence = clamp((snrDecibels - 3) / 15)
        let speechBandRatio = sqrt(max(0, 1 - lowRatio))
        let transientRatio = clamp(differenceRMS / max(rms * 2.4, 0.000_01))
        let windLikelihood = clamp((lowRatio - 0.58) / 0.32)
        let hissLikelihood = clamp((zeroCrossingRate - 0.28) / 0.30)
        let stationarity = 1 - transientRatio
        let nuisance = clamp(
            max(windLikelihood, hissLikelihood) * stationarity * (1 - speechPresence * 0.8)
                + clipping * 2
        )
        let voice = clamp(
            speechPresence * 0.62 + speechBandRatio * 0.38
                - nuisance * 0.45 - clipping
        )
        // Transients and broad-band detail are desirable ambience. A low score
        // never means deletion; it only prevents that route from becoming anchor.
        let ambience = clamp(
            transientRatio * 0.48 + speechBandRatio * 0.32 + min(rms * 8, 0.2)
                - nuisance * 0.3 - clipping
        )
        return RouteMetrics(
            rms: rms,
            voice: voice,
            ambience: ambience,
            nuisance: nuisance,
            clipping: clipping
        )
    }

    private func duplicateRoutes(
        _ routes: [ClearSceneAudioRouteBlock],
        metrics: [String: RouteMetrics]
    ) -> Set<String> {
        guard routes.count > 1 else { return [] }
        var duplicates = Set<String>()
        for leftIndex in routes.indices {
            guard !duplicates.contains(routes[leftIndex].routeID) else { continue }
            for rightIndex in routes.indices where rightIndex > leftIndex {
                let left = routes[leftIndex]
                let right = routes[rightIndex]
                guard !duplicates.contains(right.routeID), abs(correlation(left, right)) >= 0.985 else {
                    continue
                }
                let leftQuality = quality(metrics[left.routeID])
                let rightQuality = quality(metrics[right.routeID])
                duplicates.insert(leftQuality >= rightQuality ? right.routeID : left.routeID)
            }
        }
        return duplicates
    }

    private func correlation(
        _ left: ClearSceneAudioRouteBlock,
        _ right: ClearSceneAudioRouteBlock
    ) -> Float {
        let frameCount = min(left.samples.count, right.samples.count) / 2
        guard frameCount > 1 else { return 1 }
        var dot: Float = 0
        var leftEnergy: Float = 0
        var rightEnergy: Float = 0
        for frame in 0..<frameCount {
            let leftSample = (finiteSample(left.samples[frame * 2])
                + finiteSample(left.samples[frame * 2 + 1])) * 0.5
            let rightSample = (finiteSample(right.samples[frame * 2])
                + finiteSample(right.samples[frame * 2 + 1])) * 0.5
            dot += leftSample * rightSample
            leftEnergy += leftSample * leftSample
            rightEnergy += rightSample * rightSample
        }
        return dot / sqrt(max(leftEnergy * rightEnergy, 0.000_000_1))
    }

    private func accumulate(metrics: [String: RouteMetrics], activeRouteIDs: [String]) {
        for routeID in activeRouteIDs {
            guard let metric = metrics[routeID] else { continue }
            var state = routeStates[routeID] ?? RouteState()
            state.voiceTotal += metric.voice
            state.ambienceTotal += metric.ambience
            state.nuisanceTotal += metric.nuisance
            state.metricCount += 1
            routeStates[routeID] = state
        }
        blocksInDecisionWindow += 1
    }

    private func selectInitialRoutes(
        metrics: [String: RouteMetrics],
        activeRoutes: [ClearSceneAudioRouteBlock]
    ) {
        guard !activeRoutes.isEmpty else {
            currentVoiceRouteID = nil
            currentAmbientRouteID = nil
            return
        }
        if currentVoiceRouteID == nil || !activeRoutes.contains(where: { $0.routeID == currentVoiceRouteID }) {
            currentVoiceRouteID = activeRoutes.max {
                (metrics[$0.routeID]?.voice ?? 0) < (metrics[$1.routeID]?.voice ?? 0)
            }?.routeID
        }
        if currentAmbientRouteID == nil || !activeRoutes.contains(where: { $0.routeID == currentAmbientRouteID }) {
            currentAmbientRouteID = activeRoutes.max {
                (metrics[$0.routeID]?.ambience ?? 0) < (metrics[$1.routeID]?.ambience ?? 0)
            }?.routeID
        }
    }

    private func updateRouteSelection(activeRouteIDs: [String]) {
        let voiceScores = Dictionary(uniqueKeysWithValues: activeRouteIDs.map { routeID in
            let state = routeStates[routeID] ?? RouteState()
            return (routeID, state.voiceTotal / Float(max(state.metricCount, 1)))
        })
        let ambienceScores = Dictionary(uniqueKeysWithValues: activeRouteIDs.map { routeID in
            let state = routeStates[routeID] ?? RouteState()
            return (routeID, state.ambienceTotal / Float(max(state.metricCount, 1)))
        })
        currentVoiceRouteID = confirmedWinner(
            current: currentVoiceRouteID,
            scores: voiceScores,
            challenger: &voiceChallenger
        )
        currentAmbientRouteID = confirmedWinner(
            current: currentAmbientRouteID,
            scores: ambienceScores,
            challenger: &ambientChallenger
        )
    }

    private func confirmedWinner(
        current: String?,
        scores: [String: Float],
        challenger: inout (routeID: String, windows: Int)?
    ) -> String? {
        guard let winner = scores.max(by: { $0.value < $1.value }) else { return nil }
        guard let current, let currentScore = scores[current] else {
            challenger = nil
            return winner.key
        }
        guard winner.key != current, winner.value >= currentScore + winnerMargin else {
            challenger = nil
            return current
        }
        if challenger?.routeID == winner.key {
            challenger?.windows += 1
        } else {
            challenger = (winner.key, 1)
        }
        guard challenger?.windows ?? 0 >= switchConfirmationWindows else { return current }
        challenger = nil
        return winner.key
    }

    private func resetDecisionWindow() {
        blocksInDecisionWindow = 0
        for routeID in Array(routeStates.keys) {
            routeStates[routeID]?.voiceTotal = 0
            routeStates[routeID]?.ambienceTotal = 0
            routeStates[routeID]?.nuisanceTotal = 0
            routeStates[routeID]?.metricCount = 0
        }
    }

    private func targetWeights(
        activeRoutes: [ClearSceneAudioRouteBlock],
        metrics: [String: RouteMetrics],
        noiseReduction: Float
    ) -> [String: Float] {
        guard let first = activeRoutes.first else { return [:] }
        let voiceRouteID = currentVoiceRouteID ?? first.routeID
        let ambientRouteID = currentAmbientRouteID ?? voiceRouteID
        guard let voiceRoute = activeRoutes.first(where: { $0.routeID == voiceRouteID }) else {
            return [voiceRouteID: 1]
        }
        guard voiceRouteID != ambientRouteID else {
            let alternateRoute = activeRoutes
                .filter { $0.routeID != voiceRouteID }
                .filter { (metrics[$0.routeID]?.nuisance ?? 1) < 0.82 }
                .max { quality(metrics[$0.routeID]) < quality(metrics[$1.routeID]) }
            guard let alternateRoute,
                  abs(correlation(voiceRoute, alternateRoute)) < 0.92 else {
                return [voiceRouteID: 1]
            }
            if noiseReduction > 0,
               (metrics[voiceRouteID]?.voice ?? 0) >= 0.6,
               (metrics[alternateRoute.routeID]?.voice ?? 0) < (metrics[voiceRouteID]?.voice ?? 0) - 0.25 {
                return [voiceRouteID: 0.95, alternateRoute.routeID: 0.05]
            }
            return [voiceRouteID: 0.85, alternateRoute.routeID: 0.15]
        }
        guard let ambientRoute = activeRoutes.first(where: { $0.routeID == ambientRouteID }) else {
            return [voiceRouteID: 1]
        }
        let voiceScore = metrics[voiceRouteID]?.voice ?? 0
        let ambienceScore = metrics[ambientRouteID]?.ambience ?? 0
        if abs(correlation(voiceRoute, ambientRoute)) >= 0.92 {
            return quality(metrics[voiceRouteID]) >= quality(metrics[ambientRouteID])
                ? [voiceRouteID: 1]
                : [ambientRouteID: 1]
        }
        if voiceScore < 0.25 {
            return [ambientRouteID: 0.85, voiceRouteID: 0.15]
        }
        if ambienceScore < 0.2 {
            return [voiceRouteID: 0.85, ambientRouteID: 0.15]
        }
        // OMNNS1010A: A confident voice anchor should not receive a fixed 28%
        // background feed from a route with substantially less speech.
        if noiseReduction > 0,
           voiceScore >= 0.6,
           (metrics[ambientRouteID]?.voice ?? 0) < voiceScore - 0.25 {
            return [voiceRouteID: 0.95, ambientRouteID: 0.05]
        }
        return [voiceRouteID: 0.72, ambientRouteID: 0.28]
    }

    private func smoothWeights(toward target: [String: Float], frameCount: Int) {
        if currentWeights.isEmpty {
            currentWeights = target
            return
        }
        let alpha = min(1, Float(frameCount) / (sampleRate * 0.05))
        let routeIDs = Set(currentWeights.keys).union(target.keys)
        for routeID in routeIDs {
            let current = currentWeights[routeID, default: 0]
            let next = current + (target[routeID, default: 0] - current) * alpha
            if next < 0.000_1 {
                currentWeights.removeValue(forKey: routeID)
            } else {
                currentWeights[routeID] = next
            }
        }
        let total = currentWeights.values.reduce(0, +)
        guard total > 0 else {
            currentWeights = target
            return
        }
        for routeID in Array(currentWeights.keys) {
            currentWeights[routeID] = currentWeights[routeID, default: 0] / total
        }
    }

    private func mix(
        activeRoutes: [ClearSceneAudioRouteBlock],
        weights: [String: Float],
        previousWeights: [String: Float],
        frameCount: Int
    ) -> [Float] {
        var output = [Float](repeating: 0, count: frameCount * 2)
        let capacity = frameCount * 2
        for route in activeRoutes {
            let weight = weights[route.routeID, default: 0]
            let previousWeight = previousWeights[route.routeID, default: 0]
            guard weight > 0 || previousWeight > 0 else { continue }
            // A selected route can be shorter than the mix block (routes are
            // clipped with prefix() but never zero-padded). Clamp to the
            // route's actual sample count so a short anchor never indexes past
            // its buffer; the missing tail stays silent (0) in the output.
            let usable = min(capacity, route.samples.count)
            // OMNASP1009: moving the gain once per 10ms block produces clicks.
            // Complete the existing 50ms weight transition sample by sample.
            for frame in 0..<(usable / 2) {
                let progress = Float(frame + 1) / Float(frameCount)
                let sampleWeight = previousWeight + (weight - previousWeight) * progress
                output[frame * 2] += finiteSample(route.samples[frame * 2]) * sampleWeight
                output[frame * 2 + 1] += finiteSample(route.samples[frame * 2 + 1]) * sampleWeight
            }
        }
        return output
    }

    private func applyDCBlockerAndNoiseReduction(
        to samples: inout [Float],
        noiseReduction: Float,
        suppressStationaryNoise: Bool
    ) {
        let lowPassAlpha = 1 - exp(-2 * Float.pi * 160 / sampleRate)
        let reduction = suppressStationaryNoise ? max(0, min(1, noiseReduction)) * 0.35 : 0
        let gainAlpha = 1 - exp(-1 / (sampleRate * 0.02))
        for frame in 0..<(samples.count / 2) {
            let input = SIMD2<Float>(
                finiteSample(samples[frame * 2]),
                finiteSample(samples[frame * 2 + 1])
            )
            let output = input - previousInput + previousDCOutput * 0.995
            previousInput = input
            previousDCOutput = output
            previousNoiseEstimate += (output - previousNoiseEstimate) * lowPassAlpha
            // OMNASP1009: nuisance confidence may cross its threshold between
            // blocks; ramp suppression instead of cutting the waveform there.
            noiseReductionGain += (reduction - noiseReductionGain) * gainAlpha
            let reduced = output - previousNoiseEstimate * noiseReductionGain
            samples[frame * 2] = reduced.x
            samples[frame * 2 + 1] = reduced.y
        }
    }

    private func applyLimiter(to samples: inout [Float]) {
        let peak = samples.reduce(Float.zero) { max($0, abs($1)) }
        let requiredGain = peak > 0.98 ? 0.98 / peak : 1
        limiterGain = requiredGain < limiterGain
            ? requiredGain
            : min(1, limiterGain + 0.002)
        for index in samples.indices {
            samples[index] = max(-0.98, min(0.98, samples[index] * limiterGain))
        }
    }

    private func quality(_ metrics: RouteMetrics?) -> Float {
        guard let metrics else { return 0 }
        return max(metrics.voice, metrics.ambience) - metrics.nuisance * 0.4 - metrics.clipping
    }

    private func clamp(_ value: Float) -> Float {
        max(0, min(1, value))
    }

    private func finiteSample(_ value: Float) -> Float {
        value.isFinite ? value : 0
    }
}
