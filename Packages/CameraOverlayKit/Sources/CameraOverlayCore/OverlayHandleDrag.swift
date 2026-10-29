import CameraContracts
import Foundation

/// OVLDRG1029: dragging one handle of a dense freehand path.
///
/// A freehand stroke keeps every sampled point but exposes only about a dozen handles. Moving
/// just the handle's own point left a spike, because its dense neighbours stayed put. The
/// drag now also carries the points between the handle and the handles either side of it,
/// with a cosine falloff that reaches zero at those neighbours: the bulge stays smooth and the
/// stretch is confined to the two adjacent spans, like pulling a curve between two anchors.
public enum OverlayHandleDrag {
    /// OVLHND1029: a drawn stroke keeps this many handles (user choice: six).
    public static let freehandHandleCount = 6
    /// OVLADD1029B: a freehand path with more points than this is a dense, unstraightened
    /// stroke (pre-OVLSTR1029 document) and exposes decimated handles; anything sparser is an
    /// edited path whose every point is a handle, so added points stay editable.
    public static let densePointThreshold = 24

    /// The handle indices a freehand path exposes: every point, or (dense stroke) the first,
    /// every stride and the last.
    public static func handleIndices(pointCount: Int, kind: OverlayVectorPathKind) -> [Int] {
        guard kind == .freehand, pointCount > densePointThreshold else { return Array(0..<max(pointCount, 0)) }
        return decimatedIndices(pointCount: pointCount)
    }

    /// The six-handle decimation a finished stroke is straightened to.
    public static func decimatedIndices(pointCount: Int) -> [Int] {
        guard pointCount > freehandHandleCount else { return Array(0..<max(pointCount, 0)) }
        let lastIndex = pointCount - 1
        let stride = max(1, Int(ceil(Double(lastIndex) / Double(freehandHandleCount - 1))))
        var indices = Array(Swift.stride(from: 0, through: lastIndex, by: stride))
        if indices.last != lastIndex { indices.append(lastIndex) }
        return indices
    }

    /// OVLSTR1029: a finished freehand stroke keeps only its handle points, so the segments
    /// between handles are straight lines and every visible point is a vertex of its own.
    public static func straightened(_ points: [OverlayNormalizedPoint], kind: OverlayVectorPathKind) -> [OverlayNormalizedPoint] {
        guard kind == .freehand, points.count > freehandHandleCount else { return points }
        return decimatedIndices(pointCount: points.count).map { points[$0] }
    }

    /// The path's points after moving the handle at `index` to `target`.
    public static func points(
        _ points: [OverlayNormalizedPoint],
        movingHandleAt index: Int,
        to target: OverlayNormalizedPoint,
        kind: OverlayVectorPathKind,
        closed: Bool
    ) -> [OverlayNormalizedPoint] {
        guard points.indices.contains(index) else { return points }
        var result = points
        let dx = target.x - points[index].x
        let dy = target.y - points[index].y
        result[index] = target
        let handles = handleIndices(pointCount: points.count, kind: kind)
        guard handles.count > 1, let position = handles.firstIndex(of: index), kind == .freehand,
              points.count > densePointThreshold else { return result }
        let count = points.count
        // A closed path wraps around its ends. When the first and last points are the same
        // spot they form one seam and the wrapped neighbour is the handle beyond it; a stroke
        // closed by the editor keeps distinct ends, so the wrapped neighbour is the end itself.
        let seam = closed && abs(points[0].x - points[count - 1].x) < 1e-6
            && abs(points[0].y - points[count - 1].y) < 1e-6
        let previous: Int? = position > 0 ? handles[position - 1]
            : (closed ? handles[seam ? handles.count - 2 : handles.count - 1] : nil)
        let next: Int? = position < handles.count - 1 ? handles[position + 1]
            : (closed ? handles[seam ? 1 : 0] : nil)
        func move(from start: Int, toward end: Int, forward: Bool) {
            // Walk from the dragged handle to the neighbouring handle, wrapping when closed.
            var span = forward ? end - start : start - end
            if span <= 0 { span += count }
            guard span > 1 else { return }
            for step in 1..<span {
                let weight = 0.5 * (1 + cos(Double(step) / Double(span) * .pi))
                let pointIndex = ((forward ? start + step : start - step) % count + count) % count
                result[pointIndex] = OverlayNormalizedPoint(
                    x: min(max(points[pointIndex].x + dx * weight, 0), 1),
                    y: min(max(points[pointIndex].y + dy * weight, 0), 1)
                )
            }
        }
        if let next { move(from: index, toward: next, forward: true) }
        if let previous { move(from: index, toward: previous, forward: false) }
        if seam, index == 0 || index == count - 1 {
            // The seam points are the same spot on a closed path; keep them together.
            result[0] = result[index]; result[count - 1] = result[index]
        }
        return result
    }
}
