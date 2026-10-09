import Foundation
import CoreGraphics

/// HUDOVL1009: preserve valid placements and move colliding cards to the nearest free space.
public enum HUDWidgetCollisionLayout {
    public static func resolve(_ frames: [CGRect], in bounds: CGRect, spacing: CGFloat) -> [CGRect]? {
        guard valid(bounds), frames.allSatisfy(valid), spacing.isFinite, spacing >= 0 else { return nil }
        let clamped = frames.compactMap { nearest($0, avoiding: [], in: bounds, spacing: spacing) }
        guard clamped.count == frames.count else { return nil }
        let fixed = clamped.indices.filter { index in
            !clamped.indices.contains { $0 != index && overlaps(clamped[index], clamped[$0], spacing: spacing) }
        }
        var occupied = fixed.map { clamped[$0] }
        var result = clamped
        let order = clamped.indices.sorted {
            clamped[$0].midY == clamped[$1].midY ? $0 < $1 : clamped[$0].midY < clamped[$1].midY
        }
        for index in order where !fixed.contains(index) {
            guard let placed = nearest(clamped[index], avoiding: occupied, in: bounds, spacing: spacing) else {
                return verticalStack(frames, in: bounds, spacing: spacing)
            }
            result[index] = placed
            occupied.append(placed)
        }
        return result
    }

    /// Used during a drag/resize: the other cards remain fixed.
    public static func nearest(_ frame: CGRect, avoiding obstacles: [CGRect],
                               in bounds: CGRect, spacing: CGFloat) -> CGRect? {
        guard valid(bounds), valid(frame), obstacles.allSatisfy(valid),
              spacing.isFinite, spacing >= 0,
              frame.width <= bounds.width, frame.height <= bounds.height else { return nil }
        // HUDLAN1009: subtracting a full-width card can round below the lower edge.
        let xRange = bounds.minX...max(bounds.minX, bounds.maxX - frame.width)
        let yRange = bounds.minY...max(bounds.minY, bounds.maxY - frame.height)
        let x = min(max(frame.minX, xRange.lowerBound), xRange.upperBound)
        let y = min(max(frame.minY, yRange.lowerBound), yRange.upperBound)
        var xs = [x, xRange.lowerBound, xRange.upperBound]
        var ys = [y, yRange.lowerBound, yRange.upperBound]
        for obstacle in obstacles {
            xs += [obstacle.minX - spacing - frame.width, obstacle.maxX + spacing]
            ys += [obstacle.minY - spacing - frame.height, obstacle.maxY + spacing]
        }
        xs = Array(Set(xs.map { min(max($0, xRange.lowerBound), xRange.upperBound) })).sorted()
        ys = Array(Set(ys.map { min(max($0, yRange.lowerBound), yRange.upperBound) })).sorted()
        var best: CGRect?
        var bestDistance = CGFloat.infinity
        for candidateY in ys {
            for candidateX in xs {
                let candidate = CGRect(origin: CGPoint(x: candidateX, y: candidateY), size: frame.size)
                guard !obstacles.contains(where: { overlaps(candidate, $0, spacing: spacing) }) else { continue }
                let distance = pow(candidateX - x, 2) + pow(candidateY - y, 2)
                if distance < bestDistance {
                    best = candidate
                    bestDistance = distance
                }
            }
        }
        return best
    }

    private static func verticalStack(_ frames: [CGRect], in bounds: CGRect, spacing: CGFloat) -> [CGRect]? {
        let height = frames.reduce(0) { $0 + $1.height } + CGFloat(max(0, frames.count - 1)) * spacing
        guard height <= bounds.height, frames.allSatisfy({ $0.width <= bounds.width }) else { return nil }
        let order = frames.indices.sorted {
            frames[$0].midY == frames[$1].midY ? $0 < $1 : frames[$0].midY < frames[$1].midY
        }
        let preferredTop = order.first.map { frames[$0].minY } ?? bounds.minY
        var y = min(max(preferredTop, bounds.minY), bounds.maxY - height)
        var result = frames
        for index in order {
            result[index].origin = CGPoint(
                x: min(max(frames[index].minX, bounds.minX), bounds.maxX - frames[index].width), y: y)
            y += frames[index].height + spacing
        }
        return result
    }

    private static func overlaps(_ a: CGRect, _ b: CGRect, spacing: CGFloat) -> Bool {
        // Strict comparisons permit touching the requested clearance exactly.
        let epsilon: CGFloat = 0.000_001
        return a.minX < b.maxX + spacing - epsilon && a.maxX > b.minX - spacing + epsilon
            && a.minY < b.maxY + spacing - epsilon && a.maxY > b.minY - spacing + epsilon
    }

    private static func valid(_ frame: CGRect) -> Bool {
        frame.minX.isFinite && frame.minY.isFinite && frame.maxX.isFinite && frame.maxY.isFinite
            && frame.width > 0 && frame.height > 0
    }
}
