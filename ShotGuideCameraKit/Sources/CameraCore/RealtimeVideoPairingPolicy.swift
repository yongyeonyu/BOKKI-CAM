import Foundation

/// FINREV1003: select the newest sub-camera sample at or before the main clock.
/// Sample storage, startup audio and writer backpressure remain in the capture adapter.
public enum RealtimeVideoPairingPolicy {
    public enum Failure: String, Equatable, Sendable {
        case invalidClock = "invalid_pairing_clock"
        case futureSubframe = "future_subframe_timestamp"
        case staleSubframe = "stale_subframe_timestamp"
    }

    public enum Decision: Equatable, Sendable {
        case waitForSubframe
        case pair(subIndex: Int, skewSeconds: Double)
        case failure(Failure)
    }

    public static func select(mainSeconds: Double, mainFrameRate: Double, subFrameRate: Double,
                              subSampleCount: Int, requiresLookahead: Bool = true,
                              timestamp: (Int) -> Double) -> Decision {
        guard mainSeconds.isFinite, mainFrameRate.isFinite, subFrameRate.isFinite,
              mainFrameRate > 0, subFrameRate > 0 else { return .failure(.invalidClock) }
        guard subSampleCount > 0 else { return .waitForSubframe }
        guard let index = MediaTimelineSelection.latestIndex(sampleCount: subSampleCount,
                                                             at: mainSeconds, timestamp: timestamp) else {
            return .failure(.futureSubframe)
        }
        let selectedSeconds = timestamp(index)
        let newestSeconds = timestamp(subSampleCount - 1)
        guard selectedSeconds.isFinite, newestSeconds.isFinite else { return .failure(.invalidClock) }
        // MULTILUT1103: two sensors run on separate clocks, so the newest past frame reaches one full period
        // old on any long take. One dropped sub frame repeats the frame before it, as the player would.
        let tolerance = 2.5 * max(1 / mainFrameRate, 1 / subFrameRate)
        let skew = mainSeconds - selectedSeconds
        guard skew <= tolerance else { return .failure(.staleSubframe) }
        // Lookahead proves that no newer sub sample belongs to this main frame.
        // RTPIPH1006: after both source FIFOs have drained, there is no later
        // sample to wait for. The same past-frame/cadence tolerance still applies.
        guard !requiresLookahead || newestSeconds >= mainSeconds else { return .waitForSubframe }
        return .pair(subIndex: index, skewSeconds: skew)
    }
}
