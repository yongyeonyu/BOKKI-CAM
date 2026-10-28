import CameraContracts

// SNSMNU1028A: which lenses the sensor menu lists and which one it shows as selected.
//
// Cinematic runs only on a lens that has cinematic formats. iPhone 18 Pro Max (diagnostics
// `cinematic_device_inventory`, builds 107-111) reports them on the back 1x Wide and the front
// Ultra Wide only; every other lens has none, so picking it could never record Cinematic.
// The menu also must never read "—": its selection always names a listed lens.

public enum SensorMenuPolicy {
    /// The lenses Cinematic can run on, in the given order. When no lens reports cinematic
    /// formats (a device without Cinematic), the list is unchanged so the menu is not empty.
    public static func cinematicLensIDs(_ lensIDs: [String], cinematicCapable: Set<String>) -> [String] {
        let capable = lensIDs.filter(cinematicCapable.contains)
        return capable.isEmpty ? lensIDs : capable
    }

    /// Whether a pinned Cinematic lens has to be replaced by one that can run Cinematic.
    public static func cinematicLensNeedsReplacement(
        lensID: String?,
        sideLensIDs: [String],
        cinematicCapable: Set<String>
    ) -> Bool {
        guard let lensID else { return false }
        let capable = sideLensIDs.filter(cinematicCapable.contains)
        return !capable.isEmpty && !capable.contains(lensID)
    }

    /// The selected menu entry: the first preferred id that is listed, else the first listed
    /// lens. Nil only when nothing is listed.
    public static func selectedID(preferred: [String?], listed: [String]) -> String? {
        preferred.lazy.compactMap { $0 }.first(where: listed.contains) ?? listed.first
    }
}
