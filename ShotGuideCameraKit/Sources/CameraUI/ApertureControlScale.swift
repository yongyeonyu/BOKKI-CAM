import Foundation

/// APRDET1006: precise f-number editing and the inverse relationship between
/// f-number and iris diameter share the camera's reported range.
public struct ApertureControlScale: Equatable, Sendable {
    public static let fineStep = 0.01
    public let range: ClosedRange<Double>

    public init(range: ClosedRange<Double>) {
        self.range = range.lowerBound.isFinite && range.upperBound.isFinite && range.lowerBound > 0
            ? range : 1.4...16
    }

    public func clamped(_ value: Double) -> Double {
        value.isFinite ? min(range.upperBound, max(range.lowerBound, value)) : range.lowerBound
    }

    public func rounded(_ value: Double) -> Double {
        // APRFIX1015: SDK endpoints need not be hundredths (including Float
        // conversion noise). The slider's extreme must select the exact limit.
        let bounded = clamped(value)
        if bounded == range.lowerBound || bounded == range.upperBound { return bounded }
        return clamped((bounded / Self.fineStep).rounded() * Self.fineStep)
    }

    public func stepped(_ value: Double, by steps: Int) -> Double {
        rounded(clamped(value) + Double(steps) * Self.fineStep)
    }

    public func canStep(_ value: Double, by steps: Int) -> Bool {
        abs(stepped(value, by: steps) - clamped(value)) > 0.000001
    }

    /// Radius relative to the outer lens, leaving the blades visible at both ends.
    public func openingFraction(_ value: Double) -> Double {
        // APRPOR1017C: log scale, so each stop moves the blades by the same amount.
        let low = log(range.lowerBound), high = log(range.upperBound)
        guard high > low else { return 0.47 }
        let normalized = (high - log(clamped(value))) / (high - low)
        return 0.16 + 0.62 * normalized
    }

    public static func title(_ value: Double) -> String {
        String(format: "f/%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
}
