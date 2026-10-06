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
}

private extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}
