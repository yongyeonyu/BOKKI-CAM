import Foundation

/// GPSHUD1004: preserve readable landscape text within the portrait HUD's pixel budget.
public enum HUDRasterSize {
    public static func dashboard(for source: CGSize) -> CGSize {
        let fallback = CGSize(width: 540, height: 960)
        let pixels = source.width * source.height
        guard source.width.isFinite, source.height.isFinite, pixels.isFinite,
              source.width > 0, source.height > 0, pixels > 0 else { return fallback }
        let scale = min(sqrt(540 * 960 / pixels), 1280 / max(source.width, source.height))
        return CGSize(width: source.width * scale, height: source.height * scale)
    }
}
