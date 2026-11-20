import CoreGraphics
import CoreImage
import Foundation

/// LIGHT2_1120 (request from BOKKI Filter, 8): fog and haze. Blacks rise, contrast falls and the picture softens,
/// more towards the top (the far side) when `gradient` is up. A `keep` mask (white = lay less fog, grey in between)
/// lets the app keep a person sharp and put the fog behind. Only the top-to-bottom gradient is used for now; a depth
/// map comes later. The softening is built on a copy no more than 1080 across. Photos only.
///
/// Fog is `s x (1 - a) + fog colour x a` with `a` at most 0.8, so an HDR highlight is lowered, never clipped.
public struct CameraHaze: Equatable, Sendable, Codable {
    /// Amount of fog, 0…1.
    public var amount: Double
    /// -1 = blue dawn, 0 = white fog, 1 = warm dust.
    public var colour: Double
    /// 0 = even, 1 = thicker the higher up in the picture.
    public var gradient: Double
    /// Softening inside the fog, 0…1.
    public var softness: Double

    public static let ranges: [String: ClosedRange<Double>] = [
        "amount": 0...1, "colour": -1...1, "gradient": 0...1, "softness": 0...1
    ]
    public static let `default` = CameraHaze(amount: 0.4, colour: 0, gradient: 0.5, softness: 0.3)
    /// Fog weight at amount 1 and full density.
    static let strength = 0.6

    public init(amount: Double = 0.4, colour: Double = 0, gradient: Double = 0.5, softness: Double = 0.3) {
        self.amount = amount
        self.colour = colour
        self.gradient = gradient
        self.softness = softness
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Self.default
        amount = try c.decodeIfPresent(Double.self, forKey: .amount) ?? d.amount
        colour = try c.decodeIfPresent(Double.self, forKey: .colour) ?? d.colour
        gradient = try c.decodeIfPresent(Double.self, forKey: .gradient) ?? d.gradient
        softness = try c.decodeIfPresent(Double.self, forKey: .softness) ?? d.softness
    }

    public var isPhotoOnly: Bool { true }

    public var normalized: CameraHaze {
        let d = Self.default
        func hold(_ v: Double, _ key: String, _ fallback: Double) -> Double {
            CameraLightHold.clamp(v, Self.ranges[key]!, fallback: fallback)
        }
        return CameraHaze(amount: hold(amount, "amount", d.amount), colour: hold(colour, "colour", d.colour),
                          gradient: hold(gradient, "gradient", d.gradient), softness: hold(softness, "softness", d.softness))
    }

    public var isEmpty: Bool { normalized.amount <= 0.001 }

    /// The fog's colour for a `colour` of -1…1.
    static func fogColor(_ colour: Double) -> (r: Double, g: Double, b: Double) {
        let blue = (0.62, 0.74, 0.95), white = (0.90, 0.91, 0.92), warm = (0.96, 0.82, 0.64)
        let t = abs(colour)
        let end = colour < 0 ? blue : warm
        return (white.0 + (end.0 - white.0) * t, white.1 + (end.1 - white.1) * t, white.2 + (end.2 - white.2) * t)
    }

    private static let kernel = try? CIKernel(source: """
    kernel vec4 bokkiHaze(sampler src, sampler soft, sampler keep, vec3 fog, float amount, float gradient,
                          float softness, float bottom, float height) {
      vec2 d = destCoord();
      vec4 s = sample(src, samplerTransform(src, d));
      vec4 b = sample(soft, samplerTransform(soft, d));
      float k = clamp(sample(keep, samplerTransform(keep, d)).r, 0.0, 1.0);
      float v = clamp((d.y - bottom) / height, 0.0, 1.0);
      float density = mix(1.0, 0.15 + 1.7 * v * v, gradient);
      float a = clamp(amount * density, 0.0, 0.8) * (1.0 - k);
      vec3 base = mix(s.rgb, b.rgb, clamp(softness * a * 1.4, 0.0, 0.9));
      return vec4(base * (1.0 - a) + fog * a, s.a);
    }
    """)

    /// The picture with fog. `keep` (same coordinates as the picture; white = less fog) is optional.
    public func apply(to image: CIImage, canvas: CGRect, keep mask: CIImage? = nil) -> CIImage {
        guard !isEmpty, let kernel = Self.kernel, let work = CameraLightWorkspace(image, canvas: canvas) else { return image }
        let value = normalized
        let source = image.cropped(to: canvas)
        let soft: CIImage
        if value.softness > 0.001 {
            let sigma = max(1, work.short * 0.012 * value.softness)
            soft = work.toCanvas(work.picture.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: work.frame))
        } else {
            soft = source
        }
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: canvas)
        let keepImage = mask.map { $0.cropped(to: canvas).composited(over: black).cropped(to: canvas) } ?? black
        let fog = Self.fogColor(value.colour)
        let amount = value.amount * Self.strength
        guard let out = kernel.apply(extent: canvas, roiCallback: { _, rect in rect },
                                     arguments: [source, soft, keepImage, CIVector(x: fog.r, y: fog.g, z: fog.b), amount,
                                                 value.gradient, value.softness, canvas.minY, canvas.height]) else { return image }
        return out.cropped(to: canvas)
    }
}
