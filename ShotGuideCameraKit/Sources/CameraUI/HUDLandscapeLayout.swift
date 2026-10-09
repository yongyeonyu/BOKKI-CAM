import CoreGraphics
import Foundation

/// HUDLAN1009: landscape overlays use their own upright canvas, without changing saved positions.
public enum HUDLandscapeLayout {
    public static func canvasSize(in size: CGSize, rotationDegrees: Double) -> CGSize {
        isQuarterTurn(rotationDegrees) ? CGSize(width: size.height, height: size.width) : size
    }

    public static func isQuarterTurn(_ degrees: Double) -> Bool {
        guard degrees.isFinite else { return false }
        let turn = degrees.truncatingRemainder(dividingBy: 180)
        return abs(abs(turn) - 90) < 0.001
    }

    /// The display is portrait-fixed; XCTest and touch bounds can be read back in the upright canvas.
    public static func uprightRect(_ rect: CGRect, displaySize: CGSize, rotationDegrees: Double) -> CGRect {
        guard isQuarterTurn(rotationDegrees) else { return rect }
        let turn = rotationDegrees.truncatingRemainder(dividingBy: 360)
        if (turn > 0 && turn < 180) || turn < -180 {
            return CGRect(x: rect.minY, y: displaySize.width - rect.maxX, width: rect.height, height: rect.width)
        }
        return CGRect(x: displaySize.height - rect.maxY, y: rect.minX, width: rect.height, height: rect.width)
    }

    public static func sidebar(in size: CGSize) -> CGRect {
        CGRect(x: size.width * 0.01, y: size.height * 0.006,
               width: max(1, min(size.width * 0.35, size.height * 0.7) - size.width * 0.01),
               height: max(1, size.height * 0.988))
    }

    public static func mapRegion(in size: CGSize) -> CGRect {
        let width = min(size.width * 0.25, size.height * 0.5)
        return CGRect(x: size.width - width, y: 0, width: width, height: size.height)
    }

    public static func mapFrame(in size: CGSize, normalizedX: Double, normalizedY: Double, scale: Double) -> CGRect {
        let region = mapRegion(in: size)
        let scale = CGFloat(HUDWidgetSizeSteps.displayScale(scale, isMap: true))
        let width = region.width * scale, height = region.height * scale
        let x = min(max(CGFloat(normalizedX.isFinite ? normalizedX : 0.5) * region.width,
                        width / 2), region.width - width / 2)
        let y = min(max(CGFloat(normalizedY.isFinite ? normalizedY : 1) * region.height,
                        height / 2), region.height - height / 2)
        return CGRect(x: region.minX + x - width / 2, y: y - height / 2, width: width, height: height)
    }
}
