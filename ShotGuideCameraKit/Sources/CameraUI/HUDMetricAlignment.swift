import Foundation

// MAPNEO1002: the widget center chooses the same edge in live HUD and export.
public enum HUDMetricAlignment: Equatable, Sendable {
    case leading
    case trailing

    public init(normalizedCenterX: Double) {
        self = normalizedCenterX.isFinite && normalizedCenterX > 0.5 ? .trailing : .leading
    }
}
