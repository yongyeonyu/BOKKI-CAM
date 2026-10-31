import Foundation

/// WGSNAP1031: a weak magnet for every floating widget and menu. While a frame is dragged its
/// edges and centre are pulled onto the nearest layout-grid line (screen columns/rows and the edge
/// margins) once they come within `threshold`; further away the frame follows the finger freely.
public enum FloatingWidgetSnap {
    public static let columns = 6
    public static let rows = 12
    public static let edgeMargin: CGFloat = 12
    public static let threshold: CGFloat = 10

    /// The frame moved onto the grid where a line is close enough, then kept inside `canvas`.
    public static func snapped(_ frame: CGRect, in canvas: CGRect, threshold: CGFloat = threshold) -> CGRect {
        guard valid(frame), valid(canvas) else { return frame }
        let dx = delta(low: frame.minX, mid: frame.midX, high: frame.maxX,
                       lines: lines(from: canvas.minX, length: canvas.width, divisions: columns), threshold: threshold)
        let dy = delta(low: frame.minY, mid: frame.midY, high: frame.maxY,
                       lines: lines(from: canvas.minY, length: canvas.height, divisions: rows), threshold: threshold)
        return frame.offsetBy(dx: dx, dy: dy)
    }

    /// The centre of a `size` frame at `center`, pulled onto the grid of a canvas at the origin.
    public static func snappedCenter(_ center: CGPoint, size: CGSize, in canvas: CGSize,
                                     threshold: CGFloat = threshold) -> CGPoint {
        let frame = snapped(CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                                   width: size.width, height: size.height),
                            in: CGRect(origin: .zero, size: canvas), threshold: threshold)
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    /// The translation that lands `frame` (at zero translation) on the grid, for offset-driven drags.
    public static func snappedTranslation(_ translation: CGSize, frame: CGRect, in canvas: CGRect,
                                          threshold: CGFloat = threshold) -> CGSize {
        let moved = frame.offsetBy(dx: translation.width, dy: translation.height)
        let target = snapped(moved, in: canvas, threshold: threshold)
        return CGSize(width: translation.width + target.minX - moved.minX,
                      height: translation.height + target.minY - moved.minY)
    }

    static func lines(from origin: CGFloat, length: CGFloat, divisions: Int) -> [CGFloat] {
        let steps = (0...max(divisions, 1)).map { origin + length * CGFloat($0) / CGFloat(max(divisions, 1)) }
        return steps + [origin + edgeMargin, origin + length - edgeMargin]
    }

    private static func delta(low: CGFloat, mid: CGFloat, high: CGFloat, lines: [CGFloat],
                              threshold: CGFloat) -> CGFloat {
        var best: CGFloat = 0
        var distance = max(threshold, 0)
        for anchor in [low, mid, high] {
            for line in lines where abs(line - anchor) <= distance {
                distance = abs(line - anchor)
                best = line - anchor
            }
        }
        return best
    }

    private static func valid(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite && rect.width.isFinite && rect.height.isFinite
            && rect.width >= 0 && rect.height >= 0
    }
}
