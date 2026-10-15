import CoreGraphics
import Foundation

// PRVZM1015A: use the measured zoom rail, without cropping or stretching the source.
public enum CameraSinglePreviewLayout {
    public static let controlClearance: CGFloat = 8

    public static func viewport(
        in canvas: CGRect,
        aspectRatio: CGFloat,
        controlsTop: CGFloat? = nil
    ) -> CGRect {
        guard canvas.width > 0, canvas.height > 0,
              canvas.width.isFinite, canvas.height.isFinite else { return .zero }
        let ratio = aspectRatio.isFinite && aspectRatio > 0 ? aspectRatio : 0.75
        func fit(in bounds: CGRect) -> CGRect {
            let width = min(bounds.width, bounds.height * ratio)
            let height = width / ratio
            return CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2,
                          width: width, height: height)
        }
        let original = fit(in: canvas)
        guard let controlsTop, controlsTop.isFinite,
              controlsTop - controlClearance > canvas.minY else { return original }
        let bottom = min(canvas.maxY, controlsTop - controlClearance)
        let availableHeight = bottom - canvas.minY
        if original.height <= availableHeight {
            // Keep the full-width fit; translate only the overlapping portion.
            return original.offsetBy(dx: 0, dy: min(0, bottom - original.maxY))
        }
        return fit(in: CGRect(x: canvas.minX, y: canvas.minY,
                              width: canvas.width, height: availableHeight))
    }
}
