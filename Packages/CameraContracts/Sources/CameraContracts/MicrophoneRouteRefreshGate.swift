import Foundation

/// VIDLOG1015: audio preference writes themselves generate route notifications.
/// Consume a request once, only after capture has a usable audio route.
public struct MicrophoneRouteRefreshGate: Sendable {
    private var pending = false
    public init() {}

    public mutating func shouldApplyPreferences(
        requested: Bool, sessionRunning: Bool, sessionInterrupted: Bool,
        hasInput: Bool, inputChannels: Int, sampleRate: Double
    ) -> Bool {
        pending = pending || requested
        guard pending, sessionRunning, !sessionInterrupted, hasInput,
              inputChannels > 0, sampleRate.isFinite, sampleRate > 0 else { return false }
        // Consume before the platform setter: its notification must not re-arm us.
        pending = false
        return true
    }
}
