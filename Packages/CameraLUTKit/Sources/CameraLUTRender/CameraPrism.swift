import CoreGraphics
import CoreImage
import Foundation

/// LIGHT2_1120 (request from BOKKI Filter, 5): prism and RGB split. The red and blue channels are pushed in opposite
/// directions (green stays), and towards the corners they drift apart radially like the rainbow edge of a cheap lens.
/// Distances are fractions of the short side, so 48 MP and a preview show the same picture. One pass at full
/// resolution, no working copy. A channel moved out and its twin moved in keep the average brightness. Photos only.
///
/// Order: after the look; independent of the other light effects.
public struct CameraPrism: Equatable, Sendable, Codable {
    /// Distance red and blue are pushed apart, as a fraction of the short side.
    public var split: Double
    /// Direction of the push, degrees (0 = red moves right, 90 = up).
    public var angle: Double
    /// Radial colour fringe towards the edges, 0…1 (0 = none).
    public var fringe: Double
    /// How much of the effect is mixed with the original, 0…1.
    public var intensity: Double

    public static let ranges: [String: ClosedRange<Double>] = [
        "split": 0...0.02, "angle": 0...360, "fringe": 0...1, "intensity": 0...1
    ]
    public static let `default` = CameraPrism(split: 0.004, angle: 0, fringe: 0.3, intensity: 1)
    /// The fringe at 1 moves red and blue this far (short-side fraction) at the corners.
    static let fringeReach = 0.008

    public init(split: Double = 0.004, angle: Double = 0, fringe: Double = 0.3, intensity: Double = 1) {
        self.split = split
        self.angle = angle
        self.fringe = fringe
        self.intensity = intensity
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Self.default
        split = try c.decodeIfPresent(Double.self, forKey: .split) ?? d.split
        angle = try c.decodeIfPresent(Double.self, forKey: .angle) ?? d.angle
        fringe = try c.decodeIfPresent(Double.self, forKey: .fringe) ?? d.fringe
        intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? d.intensity
    }

    public var isPhotoOnly: Bool { true }

    /// Values held to `ranges`; NaN or infinite becomes the default's. The angle is wrapped into 0..<360.
    public var normalized: CameraPrism {
        let d = Self.default
        func hold(_ v: Double, _ key: String, _ fallback: Double) -> Double {
            CameraLightHold.clamp(v, Self.ranges[key]!, fallback: fallback)
        }
        var turn = angle.isFinite ? angle.truncatingRemainder(dividingBy: 360) : d.angle
        if turn < 0 { turn += 360 }
        return CameraPrism(split: hold(split, "split", d.split), angle: turn, fringe: hold(fringe, "fringe", d.fringe),
                           intensity: hold(intensity, "intensity", d.intensity))
    }

    public var isEmpty: Bool {
        let v = normalized
        return v.intensity <= 0.001 || (v.split <= 0.00005 && v.fringe <= 0.001)
    }

    private static let kernel = try? CIKernel(source: """
    kernel vec4 bokkiPrism(sampler src, vec2 center, vec2 shift, float radial, float invReach, float intensity) {
      vec2 d = destCoord();
      vec2 off = shift + (d - center) * invReach * radial;
      vec4 s = sample(src, samplerTransform(src, d));
      vec4 r = sample(src, samplerTransform(src, d + off));
      vec4 b = sample(src, samplerTransform(src, d - off));
      return vec4(mix(s.rgb, vec3(r.r, s.g, b.b), intensity), s.a);
    }
    """)

    /// The picture with its colours split. `canvas` is the picture's frame; an unbounded one returns it as it is.
    public func apply(to image: CIImage, canvas: CGRect) -> CIImage {
        guard !isEmpty, let kernel = Self.kernel, !canvas.isInfinite, !canvas.isNull, canvas.width > 1, canvas.height > 1
        else { return image }
        let value = normalized
        let short = Double(min(canvas.width, canvas.height))
        let radians = value.angle * .pi / 180
        let push = value.split * short / 2   // each of red and blue moves half of `split`
        let shift = CIVector(x: cos(radians) * push, y: sin(radians) * push)
        let radial = value.fringe * Self.fringeReach * short
        let halfDiagonal = 0.5 * Double(hypot(canvas.width, canvas.height))
        let reach = push + radial + 2
        let source = image.clampedToExtent()
        guard let out = kernel.apply(extent: canvas, roiCallback: { _, rect in rect.insetBy(dx: -reach, dy: -reach) },
                                     arguments: [source, CIVector(x: canvas.midX, y: canvas.midY), shift, radial,
                                                 1 / halfDiagonal, value.intensity]) else { return image }
        return out.cropped(to: canvas)
    }
}
