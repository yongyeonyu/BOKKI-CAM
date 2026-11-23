import Foundation

/// CRLAYT1006: preview controls stay in the camera area left clear by the prompt.
public enum CameraPreviewMenuPlacement {
    public static let controlSize: CGFloat = 44
    public static let edgeInset: CGFloat = 4

    public static func center(
        in preview: CGRect,
        availableFrame: CGRect? = nil,
        atTop: Bool = false
    ) -> CGPoint {
        let visible = availableFrame.map { preview.intersection($0) } ?? preview
        guard !visible.isNull, !visible.isEmpty else { return preview.center }
        let cornerInset = controlSize / 2 + edgeInset
        // Small panes retain the full touch target centered on that axis.
        let x = visible.width >= cornerInset * 2 ? visible.maxX - cornerInset : visible.midX
        let y = visible.height >= cornerInset * 2
            ? (atTop ? visible.minY + cornerInset : visible.maxY - cornerInset)
            : visible.midY
        return CGPoint(x: x, y: y)
    }

    /// NIGHT1123 (menu sweep, iPhone 18 Pro Max, Creator single sensor + overlay with an empty script):
    /// the reader (zIndex 6) began 16 pt above the bottom of the clear camera pane, so the pane's
    /// sensor-settings button (zIndex 3) sat under it and real taps opened the script editor instead.
    /// Trims the pane to the room above a reader that overlaps its bottom, when a whole button still
    /// fits there; otherwise the pane is kept.
    public static func area(_ available: CGRect, clearOf obstacle: CGRect) -> CGRect {
        // RELREVIEW1123: any reader over the button's bottom-trailing spot counts, not only one that reaches the bottom.
        let button = CGRect(x: available.maxX - controlSize - edgeInset, y: available.maxY - controlSize - edgeInset,
                            width: controlSize, height: controlSize)
        guard !obstacle.isEmpty, button.intersects(obstacle),
              obstacle.minY > available.minY else { return available }
        let trimmed = CGRect(x: available.minX, y: available.minY,
                             width: available.width, height: obstacle.minY - available.minY)
        return trimmed.height >= controlSize + edgeInset * 2 ? trimmed : available
    }
}

private extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}
