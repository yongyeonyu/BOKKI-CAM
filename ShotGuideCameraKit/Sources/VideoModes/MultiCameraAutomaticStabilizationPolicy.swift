// IP11MD1010: Auto chooses a supported algorithm within the hardware limit;
// explicit choices and the selected sensors, raster and cadence stay intact.
public enum MultiCameraAutomaticStabilizationPolicy {
    public static func resolve(
        requested: VideoConnectionStabilizationPreference,
        maximumHardwareCost: Float,
        hardwareCost: () -> Float,
        supports: (VideoConnectionStabilizationPreference) -> Bool,
        apply: (VideoConnectionStabilizationPreference) -> Void
    ) -> VideoConnectionStabilizationPreference {
        func withinHardwareLimit() -> Bool {
            let cost = hardwareCost()
            return cost.isFinite && maximumHardwareCost.isFinite && cost <= maximumHardwareCost
        }
        guard requested == .automatic, !withinHardwareLimit() else { return requested }
        for candidate in [VideoConnectionStabilizationPreference.cinematicExtended, .cinematic, .standard]
            where supports(candidate) {
            apply(candidate)
            if withinHardwareLimit() { return candidate }
        }
        // Leave an unsupported combination explicitly unsupported. Do not
        // turn stabilization Off or change an explicit choice to make it run.
        apply(requested)
        return requested
    }
}
