import CoreGraphics
import CoreImage
import Foundation

/// LIGHT1120 (request from BOKKI Filter): lens bokeh. Bright points become large soft balls in the chosen shape
/// (circle, hexagon, heart, star) with a slightly brighter rim. With a mask (white = stays sharp, such as the
/// app's cut-out subject) the rest can also be blurred like a lens: the same shape spreads every point of light,
/// which is what separates it from a plain Gaussian blur. Formulas only. Photos only for now (`isPhotoOnly`).
///
/// Order: the first of the light effects (bokeh, sun rays, flare, Trails, Stars, leak last; see
/// `CameraLightPlacement`). HDR: balls are added and the blur keeps values above 1. Built on a copy no more than
/// 1080 across; a mask of any size is stretched to the picture.
public struct CameraBokeh: Equatable, Sendable, Codable {
    public enum Shape: String, Equatable, Sendable, Codable, CaseIterable {
        case circle, hexagon, heart, star
        var index: Double { Double(Self.allCases.firstIndex(of: self) ?? 0) }
    }

    /// Radius of a ball as a fraction of the picture's short side.
    public var size: Double
    public var shape: Shape
    /// Brightness (brightest channel) from which a point becomes a ball.
    public var threshold: Double
    /// Strength of the balls, 0…1.
    public var intensity: Double
    /// How strongly the part outside the mask is blurred, 0…1; ignored when no mask is given.
    public var backgroundBlur: Double

    /// `shape` is an enumeration (`circle`, `hexagon`, `heart`, `star`) and has no range.
    public static let ranges: [String: ClosedRange<Double>] = [
        "size": 0...0.08, "threshold": 0.5...1, "intensity": 0...1, "backgroundBlur": 0...1
    ]
    public static let `default` = CameraBokeh(size: 0.03, shape: .circle, threshold: 0.8, intensity: 0.6, backgroundBlur: 0)

    public init(size: Double = 0.03, shape: Shape = .circle, threshold: Double = 0.8, intensity: Double = 0.6, backgroundBlur: Double = 0) {
        self.size = size
        self.shape = shape
        self.threshold = threshold
        self.intensity = intensity
        self.backgroundBlur = backgroundBlur
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Self.default
        size = try c.decodeIfPresent(Double.self, forKey: .size) ?? d.size
        shape = (try? c.decodeIfPresent(Shape.self, forKey: .shape)) ?? d.shape
        threshold = try c.decodeIfPresent(Double.self, forKey: .threshold) ?? d.threshold
        intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? d.intensity
        backgroundBlur = try c.decodeIfPresent(Double.self, forKey: .backgroundBlur) ?? d.backgroundBlur
    }

    public var isPhotoOnly: Bool { true }

    public var normalized: CameraBokeh {
        let d = Self.default
        func hold(_ v: Double, _ key: String, _ fallback: Double) -> Double {
            let r = Self.ranges[key]!
            return v.isFinite ? min(max(v, r.lowerBound), r.upperBound) : fallback
        }
        return CameraBokeh(size: hold(size, "size", d.size), shape: shape, threshold: hold(threshold, "threshold", d.threshold),
                           intensity: hold(intensity, "intensity", d.intensity), backgroundBlur: hold(backgroundBlur, "backgroundBlur", d.backgroundBlur))
    }

    /// True when nothing is drawn: no balls and no background blur.
    public var isEmpty: Bool {
        let value = normalized
        return (value.size <= 0.0005 || value.intensity <= 0.001) && value.backgroundBlur <= 0.001
    }

    static let samples = 256

    // Shape test shared by both kernels: 1 inside the shape, with p in -1...1 on both axes.
    private static let shapeSource = """
    float bokkiInside(vec2 p, float shape) {
      float r = length(p);
      if (shape < 0.5) { return r <= 1.0 ? 1.0 : 0.0; }
      if (shape < 1.5) {
        vec2 a = abs(p) * 0.93;
        return max(a.x * 0.866 + a.y * 0.5, a.y) <= 0.93 ? 1.0 : 0.0;
      }
      if (shape < 2.5) {
        vec2 h = vec2(p.x * 1.25, p.y * 1.25 + 0.1);
        float a = h.x * h.x + h.y * h.y - 1.0;
        return (a * a * a - h.x * h.x * h.y * h.y * h.y) <= 0.0 ? 1.0 : 0.0;
      }
      float ang = atan(p.y, p.x) - 1.5708;
      float edge = 0.4 + 0.6 * abs(cos(2.5 * ang));
      return r <= edge ? 1.0 : 0.0;
    }
    """

    // Each ball: the lights seen through the shape, rim a little brighter, normalised by the shape's area.
    private static let ballKernel = try? CIKernel(source: shapeSource + """

    kernel vec4 bokkiBokehBalls(sampler src, float radius, float shape, float gain) {
      vec2 d = destCoord();
      vec3 sum = vec3(0.0);
      float norm = 0.0;
      for (int i = 0; i < 256; i++) {
        float fi = float(i) + 1.0;
        vec2 p = fract(vec2(0.5 + fi * 0.7548776662, 0.5 + fi * 0.5698402910)) * 2.0 - 1.0;
        // A tap outside the shape weighs nothing: it is not read (ENGFILTER1202). The test depends on i alone.
        if (bokkiInside(p, shape) > 0.5) {
          float w = 1.0 + 0.6 * smoothstep(0.75, 1.0, length(p));
          sum += sample(src, samplerTransform(src, d + p * radius)).rgb * w;
          norm += w;
        }
      }
      return vec4(sum * (gain / max(norm, 1.0)), 1.0);
    }
    """)

    // The whole picture through the shape; points of light weigh more, so they stay balls.
    private static let blurKernel = try? CIKernel(source: shapeSource + """

    kernel vec4 bokkiBokehBlur(sampler src, float radius, float shape, float boost) {
      vec2 d = destCoord();
      vec3 sum = vec3(0.0);
      float norm = 0.0;
      for (int i = 0; i < 256; i++) {
        float fi = float(i) + 1.0;
        vec2 p = fract(vec2(0.5 + fi * 0.7548776662, 0.5 + fi * 0.5698402910)) * 2.0 - 1.0;
        if (bokkiInside(p, shape) > 0.5) {
          vec3 s = sample(src, samplerTransform(src, d + p * radius)).rgb;
          float m = max(s.r, max(s.g, s.b));
          float w = 1.0 + boost * smoothstep(0.7, 1.0, m);
          sum += s * w;
          norm += w;
        }
      }
      return vec4(sum / max(norm, 1.0), 1.0);
    }
    """)

    // ENGFILTER1202: the blur's weights for a half-size copy. Each pixel carries its colour times its weight and the
    // weight (both over 8, so alpha stays below 1); the copy averages them, and the half-size blur divides the sums, so
    // a small lamp keeps the extra weight it has at full size instead of being averaged dim first.
    private static let weightKernel = try? CIColorKernel(source: """
    kernel vec4 bokkiBokehWeight(__sample s, float boost) {
      float m = max(s.r, max(s.g, s.b));
      float w = (1.0 + boost * smoothstep(0.7, 1.0, m)) / 8.0;
      return vec4(s.rgb * w, w);
    }
    """)

    private static let weightedBlurKernel = try? CIKernel(source: shapeSource + """

    kernel vec4 bokkiBokehBlurWeighted(sampler src, float radius, float shape) {
      vec2 d = destCoord();
      vec3 sum = vec3(0.0);
      float norm = 0.0;
      for (int i = 0; i < 256; i++) {
        float fi = float(i) + 1.0;
        vec2 p = fract(vec2(0.5 + fi * 0.7548776662, 0.5 + fi * 0.5698402910)) * 2.0 - 1.0;
        if (bokkiInside(p, shape) > 0.5) {
          vec4 t = sample(src, samplerTransform(src, d + p * radius));
          sum += t.rgb;
          norm += t.a;
        }
      }
      return vec4(sum / max(norm, 0.000001), 1.0);
    }
    """)

    private static let mixKernel = try? CIColorKernel(source: """
    kernel vec4 bokkiBokehMix(__sample sharp, __sample blurred, __sample mask, float amount) {
      float keep = clamp(mask.r, 0.0, 1.0);
      float use = (1.0 - keep) * amount;
      return vec4(mix(sharp.rgb, blurred.rgb, use), sharp.a);
    }
    """)

    public func apply(to image: CIImage, canvas: CGRect) -> CIImage {
        apply(to: image, canvas: canvas, keep: nil)
    }

    /// The picture with its bokeh. `keep` is white where the picture stays sharp and black where it may be blurred,
    /// grey in between; it may have any size and is stretched over `canvas`. Without it `backgroundBlur` is ignored.
    public func apply(to image: CIImage, canvas: CGRect, keep mask: CIImage?) -> CIImage {
        render(image, canvas: canvas, keep: mask, halving: true)
    }

    /// ENGFILTER1202 (BOKKI Filter: a slider step of bokeh cost about 30 ms in the simulator): the two 256-tap kernels
    /// cost by the pixels they write. A spread at least this many working pixels wide is drawn on a copy at half the
    /// size (a quarter of the pixels) and stretched back; at that width a ball or the blur has no detail a full-size
    /// copy would keep (`CameraBokehTests` compares the two).
    static let halfSizeRadius = 24.0

    /// `kernel` (source, radius, then `rest`) over `frame`; at half size when `halving` and `radius` is wide enough.
    private static func spread(_ kernel: CIKernel, source: CIImage, frame: CGRect, radius: Double, rest: [Any], halving: Bool) -> CIImage? {
        guard halving, radius >= halfSizeRadius else {
            return kernel.apply(extent: frame, roiCallback: { _, rect in rect.insetBy(dx: -radius - 1, dy: -radius - 1) },
                                arguments: [source, radius] + rest)
        }
        // Half of a pixel centre falls between four source pixels: the copy is their average.
        let small = source.transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5))
        let half = radius / 2
        let extent = CGRect(x: 0, y: 0, width: (frame.width / 2).rounded(.up), height: (frame.height / 2).rounded(.up))
        return kernel.apply(extent: extent, roiCallback: { _, rect in rect.insetBy(dx: -half - 2, dy: -half - 2) },
                            arguments: [small, half] + rest)?
            .clampedToExtent().transformed(by: CGAffineTransform(scaleX: 2, y: 2)).cropped(to: frame)
    }

    func render(_ image: CIImage, canvas: CGRect, keep mask: CIImage?, halving: Bool) -> CIImage {
        let value = normalized
        let blurring = mask != nil && value.backgroundBlur > 0.001
        let balls = value.size > 0.0005 && value.intensity > 0.001
        guard blurring || balls, let ballKernel = Self.ballKernel, let blurKernel = Self.blurKernel, let mixKernel = Self.mixKernel,
              let work = CameraLightWorkspace(image, canvas: canvas) else { return image }
        var result = image.cropped(to: canvas)
        if blurring, let mask, !mask.extent.isInfinite, !mask.extent.isNull, mask.extent.width >= 1, mask.extent.height >= 1 {
            let radius = max(1, value.backgroundBlur * 0.05 * work.short)
            let source = work.picture.clampedToExtent()
            let blurred: CIImage?
            if halving, radius >= Self.halfSizeRadius, let weightKernel = Self.weightKernel, let weightedBlurKernel = Self.weightedBlurKernel,
               let weighted = weightKernel.apply(extent: .infinite, arguments: [source, 6.0]) {
                blurred = Self.spread(weightedBlurKernel, source: weighted, frame: work.frame, radius: radius,
                                      rest: [value.shape.index], halving: true)
            } else {
                blurred = Self.spread(blurKernel, source: source, frame: work.frame, radius: radius,
                                      rest: [value.shape.index, 6.0], halving: false)
            }
            if let blurred {
                let stretched = mask.cropped(to: mask.extent)
                    .transformed(by: CGAffineTransform(translationX: -mask.extent.minX, y: -mask.extent.minY)
                        .concatenating(CGAffineTransform(scaleX: canvas.width / mask.extent.width, y: canvas.height / mask.extent.height))
                        .concatenating(CGAffineTransform(translationX: canvas.minX, y: canvas.minY)))
                    .clampedToExtent().cropped(to: canvas)
                result = mixKernel.apply(extent: canvas, arguments: [result, work.toCanvas(blurred), stretched, 1.0]) ?? result
            }
        }
        if balls {
            let ballRadius = max(1, value.size * work.short)
            if var lights = work.lights(low: value.threshold, high: min(value.threshold + 0.12, 1.0)) {
                if let ease = CameraLightKernels.ease {
                    let around = lights.clampedToExtent().applyingGaussianBlur(sigma: work.short * 0.06).cropped(to: work.frame)
                    lights = ease.apply(extent: work.frame, arguments: [lights, around, 0.0, 16.0]) ?? lights
                }
                // A point only a few pixels wide would be skipped by the sampling: it is softened first.
                let soft = lights.clampedToExtent().applyingGaussianBlur(sigma: max(1, ballRadius * 0.12)).cropped(to: work.frame)
                let thickness = max(1, work.short * 0.012)
                // A ball is as bright as a point of 1.2 % of the short side spread over its area, tone-compressed.
                let gain = value.intensity * Double.pi * ballRadius * ballRadius / (thickness * thickness) * 0.6
                if let drawn = Self.spread(ballKernel, source: soft.composited(over: work.black(work.frame.insetBy(dx: -4096, dy: -4096))),
                                           frame: work.frame, radius: ballRadius, rest: [value.shape.index, min(gain, 40)], halving: halving),
                   let toned = CameraLightKernels.soften?.apply(extent: work.frame, arguments: [drawn]) {
                    result = CameraLightKernels.over(canvas, base: result, light: work.toCanvas(toned), gain: 1)
                }
            }
        }
        return result
    }
}
