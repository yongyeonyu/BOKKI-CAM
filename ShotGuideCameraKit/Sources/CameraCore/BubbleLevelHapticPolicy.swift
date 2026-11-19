import Foundation

/// Stateful haptic policy for the bubble level in every camera mode.
/// BUBCTR1003: emits feedback only on center arrival and latches sensor jitter.
public struct BubbleLevelHapticPolicy: Sendable {
    public enum Action: Equatable, Sendable {
        case centered(duration: TimeInterval)
        case stop
    }

    public static let centeredDuration: TimeInterval = 0.5
    public static let engageDistance: Double = sin(0.5 * .pi / 180) / BubbleLevelProjection.fullScaleGravity
    public static let releaseDistance: Double = sin(0.9 * .pi / 180) / BubbleLevelProjection.fullScaleGravity

    private var isFeedbackActive = false
    private var isCenterLatched = false
    private var centeredUntil: TimeInterval?
    private var lastUpdateAt: TimeInterval?

    public init() {}

    /// Returns feedback once on center arrival, or stops interrupted feedback.
    /// Coordinates are normalized screen-space values; both axes use the same
    /// max-axis distance as the bubble's blue center bands.
    public mutating func update(
        x: Double,
        y: Double,
        at time: TimeInterval,
        enabled: Bool
    ) -> Action? {
        guard enabled, x.isFinite, y.isFinite, time.isFinite else {
            return interrupt()
        }

        if let lastUpdateAt, time < lastUpdateAt {
            return interrupt()
        }
        lastUpdateAt = time

        let distance = Self.distance(x: x, y: y)

        if isCenterLatched {
            if let centeredUntil, time < centeredUntil {
                return nil
            }
            if distance <= Self.releaseDistance {
                return nil
            }
            isCenterLatched = false
            centeredUntil = nil
        }

        if distance <= Self.engageDistance {
            isCenterLatched = true
            centeredUntil = time + Self.centeredDuration
            isFeedbackActive = true
            return .centered(duration: Self.centeredDuration)
        }

        return interrupt()
    }

    private static func distance(x: Double, y: Double) -> Double {
        max(abs(min(1, max(-1, x))), abs(min(1, max(-1, y))))
    }

    private mutating func interrupt() -> Action? {
        lastUpdateAt = nil
        guard isFeedbackActive else { return nil }
        isFeedbackActive = false
        return .stop
    }
}
