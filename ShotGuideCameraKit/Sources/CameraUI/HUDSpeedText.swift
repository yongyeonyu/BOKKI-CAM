import Foundation

/// HUDSPD1009: shared preview/export presentation after the existing unit conversion.
public enum HUDSpeedText {
    public static func format(_ speed: Double?) -> String {
        guard let speed, speed.isFinite, speed >= 0 else { return "--" }
        return String(format: speed >= 100 ? "%.0f" : "%.1f", speed)
    }
}
