/// ACTMODE1024: debounce `ProcessInfo.thermalState` into a stabilization band.
///
/// A single hot sample must not change the recording graph: the app degrades the
/// Action rung only after `hotSamplesToDegrade` consecutive hot observations and
/// restores it only after `nominalSecondsToRestore` seconds of continuous nominal
/// heat. Pure value type so the hysteresis is testable without a device.
public struct VideoStabilizationThermalGuard: Sendable {
    public static let hotSamplesToDegrade = 3
    public static let nominalSecondsToRestore: Double = 10

    public private(set) var band: VideoStabilizationThermalBand = .nominal
    private var consecutiveHotSamples = 0
    private var nominalSince: Double?

    public init() {}

    /// Feeds one observation. `timestamp` is a monotonic clock in seconds.
    /// Returns true only when `band` actually changed.
    @discardableResult
    public mutating func observe(
        _ observed: VideoStabilizationThermalBand, at timestamp: Double
    ) -> Bool {
        switch observed {
        case .hot:
            nominalSince = nil
            consecutiveHotSamples += 1
            guard band == .nominal, consecutiveHotSamples >= Self.hotSamplesToDegrade else {
                return false
            }
            band = .hot
            return true
        case .nominal:
            consecutiveHotSamples = 0
            guard band == .hot else { return false }
            guard let since = nominalSince else {
                nominalSince = timestamp
                return false
            }
            guard timestamp - since >= Self.nominalSecondsToRestore else { return false }
            band = .nominal
            nominalSince = nil
            return true
        }
    }

    /// Forgets the history, e.g. after a full capture reconfiguration.
    public mutating func reset() {
        band = .nominal
        consecutiveHotSamples = 0
        nominalSince = nil
    }
}
