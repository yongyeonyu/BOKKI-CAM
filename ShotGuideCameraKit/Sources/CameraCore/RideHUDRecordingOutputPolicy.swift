/// HUDSAV1005: resolves the saved-output choice without performing preference I/O.
public enum RideHUDRecordingOutputPolicy: String, CaseIterable, Codable, Equatable, Sendable {
    case originalsOnly
    case synchronizedHUD

    /// Missing values and a newly enabled HUD choose the synchronized output.
    /// A prior originals-only choice is preserved only after explicit selection.
    public static func restored(
        _ persisted: Self?,
        hudEnabled: Bool,
        explicitlySelected: Bool
    ) -> Self {
        guard let persisted else { return .synchronizedHUD }
        if hudEnabled && !explicitlySelected { return .synchronizedHUD }
        return persisted
    }

    /// Turning the HUD on opts into its saved video; turning it off leaves the
    /// user's current output choice intact for a later re-enable.
    public func settingHUDEnabled(_ enabled: Bool) -> Self {
        enabled ? .synchronizedHUD : self
    }
}
