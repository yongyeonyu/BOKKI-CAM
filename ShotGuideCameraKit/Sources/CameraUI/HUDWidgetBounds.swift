import Foundation

/// GPSHUD1004: keep text widgets inside the same bounds in preview and export.
public enum HUDWidgetBounds {
    public enum Canvas: Sendable { case preview, media }

    public static func center(normalizedCenter: CGPoint, widgetSize: CGSize, canvasSize: CGSize,
                              canvas: Canvas = .preview) -> CGPoint {
        let halfWidth = widgetSize.width / 2
        let halfHeight = widgetSize.height / 2
        let minX = max(canvas == .preview ? 18 : 0, halfWidth + 6)
        let maxX = max(minX, canvasSize.width - minX)
        // Media has no toolbar or shutter area. Their fixed point reserves
        // would collapse a small landscape raster's metric centers together.
        let minY = max(canvas == .preview ? 72 : 0, halfHeight + 6)
        let maxY = max(minY, canvasSize.height - max(canvas == .preview ? 170 : 0, halfHeight + 6))
        return CGPoint(x: min(max(normalizedCenter.x * canvasSize.width, minX), maxX),
                       y: min(max(normalizedCenter.y * canvasSize.height, minY), maxY))
    }
}
