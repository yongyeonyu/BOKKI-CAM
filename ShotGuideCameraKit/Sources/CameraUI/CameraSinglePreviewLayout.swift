import CoreGraphics
import Foundation

// PRVZM1015A: use the measured zoom rail, without cropping or stretching the source.
// TOPCLR1025: the same rule now applies to the top action bar. The viewfinder is
// laid out inside the band that is actually free between the top chrome and the
// zoom rail, so the live image is no longer cut by the action bar.
public enum CameraSinglePreviewLayout {
    public static let controlClearance: CGFloat = 8

    public static func viewport(
        in canvas: CGRect,
        aspectRatio: CGFloat,
        controlsTop: CGFloat? = nil,
        controlsBottom: CGFloat? = nil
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

        // TOPCLR1025: usable band = below the measured top chrome, above the
        // measured zoom rail. Unmeasured or stale values fall back to the canvas
        // edge, which keeps the pre-TOPCLR1025 result byte for byte.
        var bandMinY = canvas.minY
        var bandMaxY = canvas.maxY
        if let controlsBottom, controlsBottom.isFinite {
            let candidate = controlsBottom + controlClearance
            if candidate > bandMinY, candidate < bandMaxY { bandMinY = candidate }
        }
        if let controlsTop, controlsTop.isFinite, controlsTop - controlClearance > bandMinY {
            bandMaxY = min(bandMaxY, controlsTop - controlClearance)
        }
        if bandMinY == canvas.minY, bandMaxY == canvas.maxY { return original }

        let availableHeight = bandMaxY - bandMinY
        guard availableHeight > 0 else { return original }

        if original.height <= availableHeight {
            // Keep the full-width fit; translate only the overlapping portion.
            // PRVZM1015A clamps against the zoom rail first, then TOPCLR1025
            // pushes the result back down if the top chrome would cut it.
            let clamped = original.offsetBy(dx: 0, dy: min(0, bandMaxY - original.maxY))
            if clamped.minY < bandMinY {
                return clamped.offsetBy(dx: 0, dy: bandMinY - clamped.minY)
            }
            return clamped
        }

        // TOPCLR1025: the frame is taller than the band. Narrowing it would put
        // black bars on both sides of a 16:9 image, so keep the full width and
        // let the bottom run under the floating zoom rail instead. That is only
        // taken when the frame still ends inside the canvas; otherwise the
        // pre-TOPCLR1025 refit is the only way to keep it on screen.
        if bandMinY > canvas.minY {
            let anchored = original.offsetBy(dx: 0, dy: bandMinY - original.minY)
            if anchored.maxY <= canvas.maxY { return anchored }
        }
        return fit(in: CGRect(x: canvas.minX, y: bandMinY,
                              width: canvas.width, height: availableHeight))
    }
}
