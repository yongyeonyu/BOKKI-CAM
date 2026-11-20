import CoreGraphics
import CoreImage
import Foundation

/// LIGHT1120 (request from BOKKI Filter): shafts of light. The bright parts of the picture are smeared outward
/// from one point (`center`, or the brightest spot of the picture when nil), so light coming through leaves or a
/// window frame draws its shafts along those gaps. A picture with nothing bright gets almost nothing: no false
/// sun is drawn into an empty sky. Formulas only. Photos only for now (`isPhotoOnly`).
///
/// Order: after `CameraBokeh`, before `CameraLensFlare`, Trails, Stars and the leak (see `CameraLightPlacement`).
/// HDR: the light is added; values above 1 are not clipped. Built on a copy no more than 1080 across.
public struct CameraSunRays: Equatable, Sendable, Codable {
    /// Where the light comes from, 0…1 with the origin at the top left; nil finds the brightest spot.
    public var center: CGPoint?
    /// Length of the shafts, as a fraction of the picture's short side.
    public var length: Double
    /// Grain of the shafts, 0 = a smooth glow, 1 = thin, broken shafts.
    public var rays: Double
    /// Colour, 0 = the colour of the light itself, 1 = sunset.
    public var warmth: Double
    /// Strength, 0…1.
    public var intensity: Double

    /// `center` applies to both x and y.
    public static let ranges: [String: ClosedRange<Double>] = [
        "center": 0...1, "length": 0...1.5, "rays": 0...1, "warmth": 0...1, "intensity": 0...1
    ]
    public static let `default` = CameraSunRays(center: nil, length: 0.6, rays: 0.5, warmth: 0.3, intensity: 0.6)

    public init(center: CGPoint? = nil, length: Double = 0.6, rays: Double = 0.5, warmth: Double = 0.3, intensity: Double = 0.6) {
        self.center = center
        self.length = length
        self.rays = rays
        self.warmth = warmth
        self.intensity = intensity
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Self.default
        center = try c.decodeIfPresent(CGPoint.self, forKey: .center)
        length = try c.decodeIfPresent(Double.self, forKey: .length) ?? d.length
        rays = try c.decodeIfPresent(Double.self, forKey: .rays) ?? d.rays
        warmth = try c.decodeIfPresent(Double.self, forKey: .warmth) ?? d.warmth
        intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? d.intensity
    }

    public var isPhotoOnly: Bool { true }

    public var normalized: CameraSunRays {
        let d = Self.default
        func hold(_ v: Double, _ key: String, _ fallback: Double) -> Double {
            let r = Self.ranges[key]!
            return v.isFinite ? min(max(v, r.lowerBound), r.upperBound) : fallback
        }
        return CameraSunRays(center: center.flatMap { Self.heldPoint($0) }, length: hold(length, "length", d.length),
                             rays: hold(rays, "rays", d.rays), warmth: hold(warmth, "warmth", d.warmth),
                             intensity: hold(intensity, "intensity", d.intensity))
    }

    static func heldPoint(_ p: CGPoint) -> CGPoint? {
        guard p.x.isFinite, p.y.isFinite else { return nil }
        return CGPoint(x: min(max(p.x, 0), 1), y: min(max(p.y, 0), 1))
    }

    public var isEmpty: Bool { normalized.length <= 0.001 || normalized.intensity <= 0.001 }

    /// The brightest spot of the picture (0…1, origin top left), or nil when nothing is bright.
    public static func brightestPoint(in image: CIImage, canvas: CGRect) -> CGPoint? {
        CameraLightPlacement.brightestPoint(in: image, canvas: canvas)
    }

    static let samples = 64
    /// A shaft is at this fraction of its start when it has run `length`.
    static let endLevel = 0.05

    private static let rayKernel = try? CIKernel(source: """
    kernel vec4 bokkiSunRays(sampler src, vec2 center, float stepPx, float decay, float rays, float gain) {
      vec2 d = destCoord();
      vec2 v = center - d;
      float r = length(v);
      vec2 dir = v / max(r, 1.0);
      vec3 sum = vec3(0.0);
      float w = 1.0;
      for (int i = 0; i < 64; i++) {
        float t = stepPx * float(i);
        if (t <= r + stepPx) {
          sum += sample(src, samplerTransform(src, d + dir * t)).rgb * (w * (1.0 - smoothstep(0.55, 1.0, float(i) / 64.0)));
        }
        w *= decay;
      }
      float a = atan(v.y, v.x);
      float pat = 0.5 + 0.5 * sin(a * 37.0 + 1.3) * sin(a * 13.0 + 0.4) + 0.25 * sin(a * 71.0);
      pat = clamp(pat, 0.0, 1.0);
      float m = 1.0 - rays * (1.0 - pat * pat);
      return vec4(sum * (stepPx * gain * m), 1.0);
    }
    """)

    private static let tintKernel = try? CIColorKernel(source: """
    kernel vec4 bokkiSunTint(__sample s, float warmth) {
      vec3 l = max(s.rgb, 0.0);
      float m = max(l.r, max(l.g, l.b));
      vec3 warm = vec3(1.0, 0.6, 0.25) * m;
      vec3 rgb = mix(l, warm, warmth);
      float k = max(rgb.r, max(rgb.g, rgb.b));
      return vec4(rgb / (1.0 + k), 1.0);
    }
    """)

    /// The picture with its shafts. `canvas` is the picture's frame; an unbounded one returns the picture as it is.
    public func apply(to image: CIImage, canvas: CGRect) -> CIImage {
        guard !isEmpty, let rayKernel = Self.rayKernel, let tintKernel = Self.tintKernel,
              let work = CameraLightWorkspace(image, canvas: canvas) else { return image }
        let value = normalized
        guard let origin = value.center ?? Self.brightestPoint(in: image, canvas: canvas) else { return image }
        let center = work.point(origin)
        guard var lights = work.lights(low: 0.6, high: 1.0) else { return image }
        let lengthPixels = value.length * work.short
        let step = max(1, lengthPixels / Double(Self.samples))
        if let ease = CameraLightKernels.ease {
            let around = lights.clampedToExtent().applyingGaussianBlur(sigma: work.short * 0.06).cropped(to: work.frame)
            lights = ease.apply(extent: work.frame, arguments: [lights, around, 0.0, 6.0]) ?? lights
        }
        // Rays are sampled every `step` pixels; the lights are softened to that so a small lamp is not skipped.
        let soft = lights.clampedToExtent().applyingGaussianBlur(sigma: max(1, step * 0.35)).cropped(to: work.frame)
        let thickness = max(1, work.short * 0.012)
        let decay = pow(Self.endLevel, 1 / Double(Self.samples))
        let reach = lengthPixels + 2
        guard let shafts = rayKernel.apply(extent: work.frame, roiCallback: { _, rect in
            rect.insetBy(dx: -reach, dy: -reach)
        }, arguments: [soft.composited(over: work.black(work.frame.insetBy(dx: -4096, dy: -4096))),
                       CIVector(x: center.x, y: center.y), step, decay, value.rays, value.intensity * 2.4 / thickness])
        else { return image }
        let toned = tintKernel.apply(extent: work.frame, arguments: [shafts, value.warmth]) ?? shafts
        return CameraLightKernels.over(canvas, base: image.cropped(to: canvas), light: work.toCanvas(toned), gain: 1)
    }
}
