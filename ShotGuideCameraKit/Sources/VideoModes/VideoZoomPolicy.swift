public struct VideoZoomRange: Equatable, Sendable {
    public let minimum: Double
    public let maximum: Double

    public init(minimum: Double, maximum: Double) {
        self.minimum = minimum
        self.maximum = maximum
    }
}

public struct VideoZoomPresetInput: Equatable, Sendable {
    public let hardwareRange: VideoZoomRange
    public let displayMultiplier: Double
    public let switchOverHardwareFactors: [Double]

    public init(
        hardwareRange: VideoZoomRange,
        displayMultiplier: Double,
        switchOverHardwareFactors: [Double]
    ) {
        self.hardwareRange = hardwareRange
        self.displayMultiplier = displayMultiplier
        self.switchOverHardwareFactors = switchOverHardwareFactors
    }
}

public enum VideoZoomReadbackSource: String, Equatable, Sendable {
    case physical
    case digital
    case clamped
    case unavailable
}

public enum VideoZoomPolicy {
    public static func normalizedDisplayMultiplier(_ multiplier: Double) -> Double {
        max(multiplier, 0.001)
    }

    public static func hardwareFactor(
        forDisplayFactor displayFactor: Double,
        displayMultiplier: Double,
        within hardwareRange: VideoZoomRange
    ) -> Double {
        let factor = displayFactor / normalizedDisplayMultiplier(displayMultiplier)
        return min(max(factor, hardwareRange.minimum), hardwareRange.maximum)
    }

    public static func clampedHardwareFactor(
        forDisplayFactor displayFactor: Double,
        displayMultiplier: Double,
        within hardwareRange: VideoZoomRange,
        cinematicRange: VideoZoomRange?
    ) -> Double {
        let generic = hardwareFactor(
            forDisplayFactor: displayFactor,
            displayMultiplier: displayMultiplier,
            within: hardwareRange
        )
        guard let cinematicRange,
              let effectiveRange = effectiveCinematicRange(
                within: hardwareRange,
                and: cinematicRange
              ) else { return generic }
        return min(max(generic, effectiveRange.minimum), effectiveRange.maximum)
    }

    public static func displayFactor(
        forHardwareFactor hardwareFactor: Double,
        displayMultiplier: Double
    ) -> Double {
        hardwareFactor * normalizedDisplayMultiplier(displayMultiplier)
    }

    public static func effectiveCinematicRange(
        within hardwareRange: VideoZoomRange,
        and cinematicRange: VideoZoomRange
    ) -> VideoZoomRange? {
        let minimum = max(hardwareRange.minimum, cinematicRange.minimum)
        let maximum = min(hardwareRange.maximum, cinematicRange.maximum)
        guard minimum <= maximum else { return nil }
        return VideoZoomRange(minimum: minimum, maximum: maximum)
    }

    public static func displayRange(
        for hardwareRange: VideoZoomRange,
        displayMultiplier: Double
    ) -> VideoZoomRange {
        let multiplier = normalizedDisplayMultiplier(displayMultiplier)
        return VideoZoomRange(
            minimum: hardwareRange.minimum * multiplier,
            maximum: hardwareRange.maximum * multiplier
        )
    }

    public static func activePresets(
        for input: VideoZoomPresetInput,
        cinematicRange: VideoZoomRange? = nil
    ) -> [Double] {
        let multiplier = normalizedDisplayMultiplier(input.displayMultiplier)
        let range = cinematicRange.map {
            VideoZoomRange(
                minimum: max(input.hardwareRange.minimum, $0.minimum),
                maximum: min(input.hardwareRange.maximum, $0.maximum)
            )
        } ?? input.hardwareRange
        let minimum = range.minimum * multiplier
        let maximum = range.maximum * multiplier
        let switchOvers = input.switchOverHardwareFactors.map { $0 * multiplier }
        var candidates = [minimum, 1, 2] + switchOvers
        if maximum >= 7.95 { candidates += [4, 8] }
        return roundedPresets(candidates, minimum: minimum, maximum: maximum)
    }

    public static func cinematicPresets(for inputs: [VideoZoomPresetInput]) -> [Double] {
        let candidates = inputs.flatMap { input -> [Double] in
            let multiplier = normalizedDisplayMultiplier(input.displayMultiplier)
            let minimum = input.hardwareRange.minimum * multiplier
            let maximum = input.hardwareRange.maximum * multiplier
            let switchOvers = input.switchOverHardwareFactors.map { $0 * multiplier }
            return ([minimum, maximum, 1, 2, 3, 4, 8] + switchOvers).filter {
                $0 >= minimum - 0.01 && $0 <= maximum + 0.01
            }
        }
        return roundedUniquePresets(candidates)
    }

    public static func classifyReadback(
        requestedDisplayFactor: Double,
        appliedDisplayFactor: Double,
        activeLensNativeFactor: Double?,
        physicalNativeDisplayFactors: [Double],
        usesCinematicRange: Bool
    ) -> (source: VideoZoomReadbackSource, fallbackReason: String) {
        let tolerance = max(0.06, abs(requestedDisplayFactor) * 0.03)
        let source: VideoZoomReadbackSource
        if abs(requestedDisplayFactor - appliedDisplayFactor) > tolerance {
            source = .clamped
        } else if let activeLensNativeFactor {
            source = abs(appliedDisplayFactor - activeLensNativeFactor) <= tolerance
                ? .physical
                : .digital
        } else {
            source = .unavailable
        }
        let hasPhysicalLensAtRequestedFactor = physicalNativeDisplayFactors.contains {
            abs($0 - requestedDisplayFactor) <= tolerance
        }
        let fallbackReason: String = switch source {
        case .physical: "none"
        case .digital: hasPhysicalLensAtRequestedFactor
            ? "physical_constituent_not_active"
            : "physical_lens_unavailable_at_requested_factor"
        case .clamped: usesCinematicRange
            ? "cinematic_zoom_range_clamp"
            : "device_zoom_range_clamp"
        case .unavailable: "primary_constituent_unavailable"
        }
        return (source, fallbackReason)
    }

    public static func distance(_ factor: Double, from range: VideoZoomRange) -> Double {
        if factor < range.minimum { return range.minimum - factor }
        if factor > range.maximum { return factor - range.maximum }
        return 0
    }

    private static func roundedPresets(
        _ values: [Double],
        minimum: Double,
        maximum: Double
    ) -> [Double] {
        roundedUniquePresets(values.filter { $0 >= minimum - 0.01 && $0 <= maximum + 0.01 })
    }

    private static func roundedUniquePresets(_ values: [Double]) -> [Double] {
        var seen = Set<Int>()
        return values.sorted().compactMap { value in
            let key = Int((value * 100).rounded())
            guard seen.insert(key).inserted else { return nil }
            return Double(key) / 100
        }
    }
}
