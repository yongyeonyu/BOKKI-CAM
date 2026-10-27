import Foundation

// NIGHTAUTO1027: decides when a single-camera scene is "night" and what the automatic
// night adjustments are. Only sensor settings change (no LUT, no per-frame pass), so the
// preview, video and photo all get the same improvement on the hardware path.
//
// Scene brightness comes from the camera's own auto-exposure result. The APEX relation
// gives the exposure value the camera chose,
//
//     EV100 = log2(N² / t) − log2(ISO / 100)
//
// where N is the f-number, t the exposure time in seconds and ISO the analog gain. A
// positive exposure target bias makes the camera expose *more* than the scene needs, so
// the bias is added back to recover the scene's value. Illuminance follows the incident
// meter calibration of ISO 2720 (C = 250): lux ≈ 2.5 × 2^EV100.
//
// Thresholds: entering below ~10 lux (EV100 ≤ 2) is dim street or candle-lit room level;
// leaving above ~20 lux (EV100 ≥ 3). The gap and the consecutive-sample requirement stop
// the mode flickering under a street lamp or while panning. For reference, Google's Night
// Sight targets scenes down to 0.3 lux (Liba et al., ACM TOG 38(6), 2019).

public struct NightSceneMeasurement: Equatable, Sendable {
    public let iso: Double
    public let exposureDurationSeconds: Double
    public let lensAperture: Double
    /// The exposure target bias the device is currently applying, in EV.
    public let appliedExposureBias: Double

    public init(iso: Double, exposureDurationSeconds: Double, lensAperture: Double, appliedExposureBias: Double) {
        self.iso = iso
        self.exposureDurationSeconds = exposureDurationSeconds
        self.lensAperture = lensAperture
        self.appliedExposureBias = appliedExposureBias
    }
}

public enum NightScenePolicy {
    public static let enterEV100 = 2.0
    public static let exitEV100 = 3.0
    /// Consecutive samples on the other side of a threshold before the mode changes.
    public static let requiredConsecutiveSamples = 3
    public static let sampleInterval: Duration = .milliseconds(500)
    /// Extra brightness while night is active, added on top of the user's own bias.
    public static let nightExposureBias = 0.3

    public struct State: Equatable, Sendable {
        public private(set) var isNight: Bool
        public private(set) var pendingSamples: Int

        public init(isNight: Bool = false, pendingSamples: Int = 0) {
            self.isNight = isNight
            self.pendingSamples = pendingSamples
        }
    }

    /// The scene's EV100, or nil when the measurement cannot describe a scene (no exposure yet).
    public static func sceneEV100(_ measurement: NightSceneMeasurement) -> Double? {
        let n = measurement.lensAperture
        let t = measurement.exposureDurationSeconds
        let iso = measurement.iso
        guard n.isFinite, t.isFinite, iso.isFinite, n > 0, t > 0, iso > 0 else { return nil }
        return log2(n * n / t) - log2(iso / 100) + measurement.appliedExposureBias
    }

    public static func approximateLux(ev100: Double) -> Double {
        2.5 * pow(2, ev100)
    }

    /// Advances the hysteresis state by one sample. A nil sample leaves the state unchanged.
    public static func update(_ state: State, ev100: Double?) -> State {
        guard let ev100 else { return state }
        let crossing = state.isNight ? ev100 >= exitEV100 : ev100 <= enterEV100
        guard crossing else { return State(isNight: state.isNight, pendingSamples: 0) }
        let pending = state.pendingSamples + 1
        guard pending >= requiredConsecutiveSamples else {
            return State(isNight: state.isNight, pendingSamples: pending)
        }
        return State(isNight: !state.isNight, pendingSamples: 0)
    }

    /// The bias to apply: the user's bias, plus the night lift when night is active, clamped
    /// to what the device supports.
    public static func exposureBias(
        userBias: Double,
        isNight: Bool,
        minimum: Double,
        maximum: Double
    ) -> Double {
        let requested = userBias + (isNight ? nightExposureBias : 0)
        return min(max(requested, minimum), maximum)
    }

    /// The auto-exposure duration ceiling while night is active, or nil to keep the baseline.
    ///
    /// Night lets auto exposure use the whole frame interval, never more: the selected frame
    /// rate is kept (CRITFL1005). It only ever lengthens the ceiling — a baseline that is
    /// already at or above the frame interval is left alone.
    public static func maximumExposureDuration(
        isNight: Bool,
        frameDurationSeconds: Double,
        baselineSeconds: Double,
        formatMinimumSeconds: Double,
        formatMaximumSeconds: Double
    ) -> Double? {
        guard isNight, frameDurationSeconds.isFinite, frameDurationSeconds > 0 else { return nil }
        let ceiling = min(max(frameDurationSeconds, formatMinimumSeconds), formatMaximumSeconds)
        guard ceiling > baselineSeconds else { return nil }
        return ceiling
    }
}
