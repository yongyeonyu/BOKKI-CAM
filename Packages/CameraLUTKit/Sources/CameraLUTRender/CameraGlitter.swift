import CoreGraphics
import CoreImage
import Foundation

/// LIGHT2_1120 (request from BOKKI Filter, 9-2): glitter. A few of the picture's bright points (water, gems, snow,
/// lamps) get a small sparkle with 4 or 6 rays. Unlike `CameraStarlight`, which gives every bright point rays, this
/// picks only some of them (`density`, `seed`), so the picture twinkles in places. Sparkles take the colour of the
/// light they sit on. Drawn by formula on a copy no more than 1080 across and added to the picture (HDR is not
/// clipped). The same picture and values give the same sparkles. Photos only.
///
/// Order: with the other light effects, after `CameraStarlight`.
public struct CameraGlitter: Equatable, Sendable, Codable {
    /// How many of the bright points sparkle, 0…1.
    public var density: Double
    /// Sparkle size, a fraction of the short side.
    public var size: Double
    /// Brightness a point needs to sparkle.
    public var threshold: Double
    /// Rays per sparkle: 4 or 6.
    public var points: Int
    /// Strength, 0…1.
    public var intensity: Double
    /// Which points are picked. Any integer.
    public var seed: Int

    public static let ranges: [String: ClosedRange<Double>] = [
        "density": 0...1, "size": 0.003...0.03, "threshold": 0.5...1, "intensity": 0...1
    ]
    public static let allowedPoints = [4, 6]
    public static let `default` = CameraGlitter(density: 0.4, size: 0.01, threshold: 0.8, points: 4, intensity: 0.6, seed: 1)
    /// Brightest points looked at, and sparkles at most at density 1 (fewer below it).
    static let maximumCandidates = 600
    static let maximumSparkles = 90

    public init(density: Double = 0.4, size: Double = 0.01, threshold: Double = 0.8, points: Int = 4,
                intensity: Double = 0.6, seed: Int = 1) {
        self.density = density
        self.size = size
        self.threshold = threshold
        self.points = points
        self.intensity = intensity
        self.seed = seed
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Self.default
        density = try c.decodeIfPresent(Double.self, forKey: .density) ?? d.density
        size = try c.decodeIfPresent(Double.self, forKey: .size) ?? d.size
        threshold = try c.decodeIfPresent(Double.self, forKey: .threshold) ?? d.threshold
        points = try c.decodeIfPresent(Int.self, forKey: .points) ?? d.points
        intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? d.intensity
        seed = try c.decodeIfPresent(Int.self, forKey: .seed) ?? d.seed
    }

    public var isPhotoOnly: Bool { true }

    public var normalized: CameraGlitter {
        let d = Self.default
        func hold(_ v: Double, _ key: String, _ fallback: Double) -> Double {
            CameraLightHold.clamp(v, Self.ranges[key]!, fallback: fallback)
        }
        let count = Self.allowedPoints.min { abs($0 - points) < abs($1 - points) } ?? 4
        return CameraGlitter(density: hold(density, "density", d.density), size: hold(size, "size", d.size),
                             threshold: hold(threshold, "threshold", d.threshold), points: count,
                             intensity: hold(intensity, "intensity", d.intensity), seed: seed)
    }

    public var isEmpty: Bool { normalized.density <= 0.001 || normalized.intensity <= 0.001 }

    struct Sparkle: Equatable {
        var x: Double, y: Double      // working-copy pixels, origin bottom left
        var r: Double, g: Double, b: Double
        var scale: Double
    }

    /// Bright points of the working copy: at most one per cell, brightest first, only where the point stands out
    /// from its cell (a lit wall gives none).
    static func candidates(pixels: [Float], width: Int, height: Int, threshold: Double) -> [(x: Int, y: Int, level: Float, color: (Float, Float, Float))] {
        let cell = max(3, Int((0.02 * Double(min(width, height))).rounded()))
        var found: [(x: Int, y: Int, level: Float, color: (Float, Float, Float))] = []
        var cy = 0
        while cy < height {
            var cx = 0
            while cx < width {
                var best: Float = 0, bestX = cx, bestY = cy, total: Float = 0, count: Float = 0
                for y in cy..<min(cy + cell, height) {
                    for x in cx..<min(cx + cell, width) {
                        let i = (y * width + x) * 4
                        let level = max(pixels[i], pixels[i + 1], pixels[i + 2])
                        total += level.isFinite ? level : 0
                        count += 1
                        if level.isFinite, level > best { best = level; bestX = x; bestY = y }
                    }
                }
                if Double(best) >= threshold, count > 0, total / count <= best * 0.8 {
                    let i = (bestY * width + bestX) * 4
                    // The middle of the light: the weighted centre of the pixels near the peak within a cell's reach, so a
                    // lamp split by a cell edge is still hit in its centre.
                    var sumX = 0.0, sumY = 0.0, sumW = 0.0
                    for y in max(0, bestY - cell)...min(height - 1, bestY + cell) {
                        for x in max(0, bestX - cell)...min(width - 1, bestX + cell) {
                            let j = (y * width + x) * 4
                            let level = max(pixels[j], pixels[j + 1], pixels[j + 2])
                            if level.isFinite, level >= best * 0.9 {
                                sumX += Double(x) * Double(level); sumY += Double(y) * Double(level); sumW += Double(level)
                            }
                        }
                    }
                    let centreX = sumW > 0 ? Int((sumX / sumW).rounded()) : bestX
                    let centreY = sumW > 0 ? Int((sumY / sumW).rounded()) : bestY
                    found.append((centreX, centreY, best, (max(pixels[i], 0), max(pixels[i + 1], 0), max(pixels[i + 2], 0))))
                }
                cx += cell
            }
            cy += cell
        }
        // Brightest first; ties by position, so the order never depends on the scan. A light that spans cells counts
        // once: a candidate near a brighter one is dropped.
        found.sort { $0.level != $1.level ? $0.level > $1.level : ($0.y != $1.y ? $0.y < $1.y : $0.x < $1.x) }
        let apart = Double(cell) * 1.5
        var kept: [(x: Int, y: Int, level: Float, color: (Float, Float, Float))] = []
        for candidate in found {
            if kept.contains(where: { hypot(Double($0.x - candidate.x), Double($0.y - candidate.y)) < apart }) { continue }
            kept.append(candidate)
            if kept.count >= CameraGlitter.maximumCandidates { break }
        }
        return kept
    }

    /// The sparkles chosen from the working copy's pixels (`width` x `height`, row 0 = top).
    func sparkles(pixels: [Float], width: Int, height: Int) -> [Sparkle] {
        let value = normalized
        var random = CameraLightRandom(seed: value.seed)
        let limit = max(1, Int((Double(Self.maximumSparkles) * value.density).rounded(.up)))
        var result: [Sparkle] = []
        for candidate in Self.candidates(pixels: pixels, width: width, height: height, threshold: value.threshold) {
            // Every candidate draws its numbers, picked or not, so a change in one place does not shift the others.
            let pick = random.unit(), scale = random.range(0.6, 1.4)
            guard pick < value.density, result.count < limit else { continue }
            let top = Double(max(candidate.color.0, candidate.color.1, candidate.color.2))
            let k = top > 0 ? 1 / top : 1
            // A little towards white: a glint is brighter than the colour it sits on.
            func lift(_ v: Float) -> Double { 0.65 * Double(v) * k + 0.35 }
            result.append(Sparkle(x: Double(candidate.x) + 0.5, y: Double(height - 1 - candidate.y) + 0.5,
                                  r: lift(candidate.color.0), g: lift(candidate.color.1), b: lift(candidate.color.2), scale: scale))
        }
        return result
    }

    private func draw(_ sparkle: Sparkle, in context: CGContext, short: Double) {
        let value = normalized
        let reach = max(3, value.size * short * sparkle.scale * 2.5)
        let centre = CGPoint(x: sparkle.x, y: sparkle.y)
        let strength = value.intensity
        func color(_ alpha: Double) -> CGColor {
            CameraLightBitmap.color(sparkle.r, sparkle.g, sparkle.b, min(max(alpha * strength, 0), 1))
        }
        context.saveGState()
        context.setBlendMode(.plusLighter)
        // The small round core.
        let gradient = CGGradient(colorsSpace: CameraLightBitmap.rgb, colors: [color(0.9), color(0)] as CFArray, locations: [0, 1])!
        context.drawRadialGradient(gradient, startCenter: centre, startRadius: 0, endCenter: centre, endRadius: reach * 0.28, options: [])
        // The rays: thin diamonds that fade out from the middle.
        let thin = max(0.7, reach * 0.045)
        for i in 0..<value.points {
            let a = Double(i) * 2 * .pi / Double(value.points)
            let tip = CGPoint(x: centre.x + cos(a) * reach, y: centre.y + sin(a) * reach)
            let nx = -sin(a) * thin, ny = cos(a) * thin
            context.saveGState()
            context.beginPath()
            context.move(to: centre)
            context.addLine(to: CGPoint(x: centre.x + cos(a) * reach * 0.12 + nx, y: centre.y + sin(a) * reach * 0.12 + ny))
            context.addLine(to: tip)
            context.addLine(to: CGPoint(x: centre.x + cos(a) * reach * 0.12 - nx, y: centre.y + sin(a) * reach * 0.12 - ny))
            context.closePath()
            context.clip()
            let ray = CGGradient(colorsSpace: CameraLightBitmap.rgb, colors: [color(0.85), color(0)] as CFArray, locations: [0, 1])!
            context.drawLinearGradient(ray, start: centre, end: tip, options: [])
            context.restoreGState()
        }
        context.restoreGState()
    }

    public func apply(to image: CIImage, canvas: CGRect) -> CIImage {
        guard !isEmpty, let work = CameraLightWorkspace(image, canvas: canvas) else { return image }
        let width = Int(work.frame.width), height = Int(work.frame.height)
        let pixels = CameraLightBitmap.read(work.picture, work.frame)
        let sparkles = sparkles(pixels: pixels, width: width, height: height)
        guard !sparkles.isEmpty,
              let layer = CameraLightBitmap.layer(width: width, height: height, draw: { context in
                  for sparkle in sparkles { draw(sparkle, in: context, short: work.short) }
              }) else { return image }
        return CameraLightKernels.over(canvas, base: image.cropped(to: canvas), light: work.toCanvas(layer), gain: 1)
    }
}
