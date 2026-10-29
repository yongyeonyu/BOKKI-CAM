import CameraContracts
import Foundation

/// OVLDRAW1027: geometry for the overlay editor's shapes (decided 2026-10-27: rectangle and
/// circle are 4 points, triangle is 3; holding a Draw stroke still turns it into a shape).
public enum OverlaySmoothCurve {
    /// Samples the closed smooth curve through `anchors`.
    ///
    /// Each anchor gets a tangent parallel to the chord between its neighbours, scaled so that
    /// anchors evenly spaced on a circle produce that circle (the standard 4/3·tan(π/2n) cubic
    /// arc constant). Moving or adding anchors keeps the curve smooth and through every anchor.
    public static func sampled(
        _ anchors: [OverlayNormalizedPoint],
        samplesPerSegment: Int = 16
    ) -> [OverlayNormalizedPoint] {
        let count = anchors.count
        guard count >= 3 else { return anchors }
        let steps = max(2, samplesPerSegment)
        let arc = 4.0 / 3.0 * tan(.pi / (2 * Double(count)))
        let chordScale = arc / (2 * sin(2 * .pi / Double(count)))
        var result: [OverlayNormalizedPoint] = []
        result.reserveCapacity(count * steps)
        for index in 0..<count {
            let previous = anchors[(index + count - 1) % count]
            let start = anchors[index]
            let end = anchors[(index + 1) % count]
            let following = anchors[(index + 2) % count]
            let control1 = (x: start.x + (end.x - previous.x) * chordScale,
                            y: start.y + (end.y - previous.y) * chordScale)
            let control2 = (x: end.x - (following.x - start.x) * chordScale,
                            y: end.y - (following.y - start.y) * chordScale)
            for step in 0..<steps {
                let t = Double(step) / Double(steps)
                let u = 1 - t
                let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
                result.append(OverlayNormalizedPoint(
                    x: a * start.x + b * control1.x + c * control2.x + d * end.x,
                    y: a * start.y + b * control1.y + c * control2.y + d * end.y
                ))
            }
        }
        return result
    }
}

/// A shape recognised from a held Draw stroke, in the same coordinate space as its input.
public enum OverlayRecognizedShape: Equatable, Sendable {
    case line(OverlayProjectedPoint, OverlayProjectedPoint)
    /// The circle's four anchors: top, right, bottom, left of the fitted ellipse.
    case ellipse([OverlayProjectedPoint])
    /// Axis-aligned corners, clockwise from top-left.
    case rectangle([OverlayProjectedPoint])
    case triangle([OverlayProjectedPoint])
}

/// Recognises a line, ellipse, rectangle or triangle from a hand-drawn stroke.
///
/// Work in screen points (not normalized coordinates) so the aspect of the canvas does not skew
/// the decision. A stroke that matches nothing returns nil and stays freehand.
public struct OverlayShapeRecognizer: Sendable {
    public init() {}

    public func recognize(_ stroke: [OverlayProjectedPoint]) -> OverlayRecognizedShape? {
        guard stroke.count >= 2 else { return nil }
        let length = zip(stroke, stroke.dropFirst()).reduce(0) { $0 + distance($1.0, $1.1) }
        guard length >= 24, let first = stroke.first, let last = stroke.last else { return nil }
        let endGap = distance(first, last)
        // A nearly straight stroke: its end-to-end distance is almost its whole length.
        if endGap >= length * 0.9 {
            return .line(first, last)
        }
        // Everything else must come back near where it started. OVLCIR1029: a hand-drawn loop
        // often stops short of, or overshoots, its start; a third of the length is still "closed".
        guard endGap <= length * 0.4 else { return nil }

        let minX = stroke.map(\.x).min()!, maxX = stroke.map(\.x).max()!
        let minY = stroke.map(\.y).min()!, maxY = stroke.map(\.y).max()!
        let width = maxX - minX, height = maxY - minY
        guard width >= 12, height >= 12 else { return nil }

        // OVLCIR1029B: sharp corners decide a rectangle or triangle first, so the ellipse
        // test can be generous without turning a square into a circle.
        let corners = closedCorners(stroke, tolerance: max(width, height) * 0.08)
        let sharp = corners.count >= 3 && corners.indices.allSatisfy { index in
            let previous = corners[(index + corners.count - 1) % corners.count]
            let next = corners[(index + 1) % corners.count]
            return turnDegrees(previous, corners[index], next) >= 55
        }
        if sharp, corners.count == 3 { return .triangle(corners) }
        if sharp, corners.count == 4 {
            return .rectangle([
                OverlayProjectedPoint(x: minX, y: minY),
                OverlayProjectedPoint(x: maxX, y: minY),
                OverlayProjectedPoint(x: maxX, y: maxY),
                OverlayProjectedPoint(x: minX, y: maxY)
            ])
        }
        if isEllipse(stroke, minX: minX, maxX: maxX, minY: minY, maxY: maxY) {
            let centerX = (minX + maxX) / 2, centerY = (minY + maxY) / 2
            return .ellipse([
                OverlayProjectedPoint(x: centerX, y: minY),
                OverlayProjectedPoint(x: maxX, y: centerY),
                OverlayProjectedPoint(x: centerX, y: maxY),
                OverlayProjectedPoint(x: minX, y: centerY)
            ])
        }
        return nil
    }

    /// True when every point sits close to the ellipse inscribed in the stroke's bounding box.
    /// A rectangle's corners sit at √2 times the radius, so they fail this test.
    private func isEllipse(
        _ stroke: [OverlayProjectedPoint],
        minX: Double, maxX: Double, minY: Double, maxY: Double
    ) -> Bool {
        let centerX = (minX + maxX) / 2, centerY = (minY + maxY) / 2
        let radiusX = (maxX - minX) / 2, radiusY = (maxY - minY) / 2
        let radii = stroke.map { point in
            hypot((point.x - centerX) / radiusX, (point.y - centerY) / radiusY)
        }
        let mean = radii.reduce(0, +) / Double(radii.count)
        let variance = radii.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(radii.count)
        // OVLCIR1029: a square's corners sit at 1.41 × its edge midpoints (spread ≈ 0.11 of the
        // mean), so 0.10 still rejects rectangles while accepting a wobblier hand-drawn circle.
        // OVLCIR1029B: squares and triangles were caught by the corner test above, so a
        // wobbly hand-drawn loop only needs to be roughly round.
        return sqrt(variance) / mean < 0.18 && radii.allSatisfy { abs($0 - mean) < 0.42 }
    }

    /// Corner points of a closed stroke: Ramer–Douglas–Peucker simplification, then vertices
    /// whose direction barely changes (including the stroke's own start point) are dropped.
    private func closedCorners(_ stroke: [OverlayProjectedPoint], tolerance: Double) -> [OverlayProjectedPoint] {
        var simplified = simplify(stroke, tolerance: tolerance)
        if simplified.count >= 2, distance(simplified[0], simplified[simplified.count - 1]) <= tolerance * 2 {
            simplified.removeLast()
        }
        var changed = true
        while changed, simplified.count >= 3 {
            changed = false
            for index in simplified.indices {
                let previous = simplified[(index + simplified.count - 1) % simplified.count]
                let next = simplified[(index + 1) % simplified.count]
                if turnDegrees(previous, simplified[index], next) < 30 {
                    simplified.remove(at: index)
                    changed = true
                    break
                }
            }
        }
        return simplified
    }

    private func simplify(_ points: [OverlayProjectedPoint], tolerance: Double) -> [OverlayProjectedPoint] {
        guard points.count > 2, let first = points.first, let last = points.last else { return points }
        var farthest = 0
        var farthestDistance = -1.0
        for index in 1..<(points.count - 1) {
            let candidate = distanceFromLine(points[index], first, last)
            if candidate > farthestDistance {
                farthestDistance = candidate
                farthest = index
            }
        }
        guard farthestDistance > tolerance else { return [first, last] }
        let left = simplify(Array(points[...farthest]), tolerance: tolerance)
        let right = simplify(Array(points[farthest...]), tolerance: tolerance)
        return left.dropLast() + right
    }

    private func turnDegrees(_ a: OverlayProjectedPoint, _ b: OverlayProjectedPoint, _ c: OverlayProjectedPoint) -> Double {
        let first = atan2(b.y - a.y, b.x - a.x)
        let second = atan2(c.y - b.y, c.x - b.x)
        var turn = abs(second - first) * 180 / .pi
        if turn > 180 { turn = 360 - turn }
        return turn
    }

    private func distanceFromLine(_ point: OverlayProjectedPoint, _ a: OverlayProjectedPoint, _ b: OverlayProjectedPoint) -> Double {
        let length = distance(a, b)
        guard length > 0 else { return distance(point, a) }
        return abs((b.x - a.x) * (a.y - point.y) - (a.x - point.x) * (b.y - a.y)) / length
    }

    private func distance(_ a: OverlayProjectedPoint, _ b: OverlayProjectedPoint) -> Double {
        hypot(a.x - b.x, a.y - b.y)
    }
}
