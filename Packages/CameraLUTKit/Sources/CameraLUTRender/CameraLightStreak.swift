import CoreGraphics
import CoreImage
import Foundation

/// GLOW1114 (user: light trails drawn out of lamps, signs and tail lights, with angle, length and
/// intensity set by hand; photos only): bright parts of the picture are dragged one way and laid back
/// over it. Independent of the look: it runs after the cube and its finish, or on an ungraded picture.
///
/// The trail fades exponentially and reaches about 5 % of its start at `length`. It is built on a copy
/// of the picture no more than `workingShortSide` across, in a few passes of four samples whose spacing
/// quadruples (Kawase's streak filter), so a trail half the picture long costs the same as a short one.
/// LIGHTVID1114: one effect's trails as numbers, shared by the photo render (Core Image) and the video render (Metal).
public struct CameraLightTrailPlan: Equatable, Sendable {
    /// Directions the trails run, degrees, 0 = right, 90 = up, as the picture is seen.
    public var anglesDegrees: [Double]
    /// Reach as a fraction of the picture's short side; a trail is at `endLevel` of its start there.
    public var length: Double
    /// Brightest-channel level where a pixel starts to count as a light (it counts fully at 1).
    public var threshold: Double
    /// Brightness for a light `thicknessFraction` of the short side wide.
    public var gain: Double
    /// LIGHTTUNE1114: how much of the light around a pixel (the lights blurred over `surroundSigmaFraction` of the
    /// short side) is taken off it before it throws a trail. At 12 a lamp up to about 2 % of the short side keeps
    /// its rays, and a large light, its rim and a thin lit line lose them (Starlight). 0 takes nothing off.
    public var surroundCut: Double
    /// LIGHTTUNE1114: a pixel's light is divided by 1 + this x the light around it, so a ceiling light or a bright
    /// wall throws a trail that fades like a small lamp's instead of a solid white bar (Glow). 0 divides by 1.
    public var surroundEase: Double
    /// LIGHT2_1120: 0 = the trail keeps the light's own colour, 1 = it is painted in `hue`. 0 draws exactly as before.
    public var tint: Double
    /// LIGHT2_1120: colour the trail is painted in when `tint` > 0, 0…1 round the colour wheel (0 = blue).
    public var hue: Double

    public init(anglesDegrees: [Double], length: Double, threshold: Double, gain: Double,
                surroundCut: Double = 0, surroundEase: Double = 0, tint: Double = 0, hue: Double = 0) {
        self.anglesDegrees = anglesDegrees
        self.length = length
        self.threshold = threshold
        self.gain = gain
        self.surroundCut = surroundCut
        self.surroundEase = surroundEase
        self.tint = tint
        self.hue = hue
    }

    /// The colour of a `hue` (0…1, 0 = blue, once round the wheel) at full saturation, its brightest channel 1.
    public static func tintColor(hue: Double) -> (r: Double, g: Double, b: Double) {
        let unit = hue.isFinite ? hue - hue.rounded(.down) : 0
        let h = ((240 + unit * 360).truncatingRemainder(dividingBy: 360)) / 60
        let x = 1 - abs(h.truncatingRemainder(dividingBy: 2) - 1)
        switch Int(h) {
        case 0: return (1, x, 0)
        case 1: return (x, 1, 0)
        case 2: return (0, 1, x)
        case 3: return (0, x, 1)
        case 4: return (x, 0, 1)
        default: return (1, 0, x)
        }
    }

    public static let endLevel = 0.05
    public static let thicknessFraction = 0.012
    public static let surroundSigmaFraction = 0.06

    /// Weight lost per pixel along a trail `lengthPixels` long.
    public static func attenuationPerPixel(lengthPixels: Double) -> Double { pow(endLevel, 1 / max(lengthPixels, 1)) }

    /// Sample spacings, nearest first, for passes of `taps` samples that together cover the trail once.
    public static func passSpacings(lengthPixels: Double, taps: Int = 4) -> [Double] {
        guard lengthPixels >= 1 else { return [] }
        let reach = lengthPixels * 1.5
        var result: [Double] = []
        var spacing = 1.0
        while result.isEmpty || spacing < reach {
            result.append(spacing)
            spacing *= Double(taps)
        }
        return result
    }
}

public struct CameraLightStreak: Equatable, Sendable, Codable {
    /// Direction the trails run from each light, in degrees, 0 = right, 90 = up, as the picture is seen.
    public var angleDegrees: Double
    /// How far a trail reaches, as a fraction of the picture's short side, 0…`maximumLength`.
    public var length: Double
    /// Brightness of the trails, 0…1.
    public var intensity: Double
    /// LIGHT2_1120: 0 = the trail keeps the light's own colour, 1 = it is painted in `hue`. Missing in stored values = 0.
    public var tint: Double
    /// LIGHT2_1120: colour of the paint, 0…1 round the colour wheel (0 = blue, the anamorphic streak). Missing = 0.
    public var hue: Double

    public static let maximumLength = 1.5
    public static let ranges: [String: ClosedRange<Double>] = [
        "angleDegrees": 0...360, "length": 0...maximumLength, "intensity": 0...1, "tint": 0...1, "hue": 0...1
    ]
    public static let `default` = CameraLightStreak(angleDegrees: 0, length: 0.5, intensity: 0.6)

    public init(angleDegrees: Double, length: Double, intensity: Double, tint: Double = 0, hue: Double = 0) {
        self.angleDegrees = angleDegrees
        self.length = length
        self.intensity = intensity
        self.tint = tint
        self.hue = hue
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Self.default
        angleDegrees = try c.decodeIfPresent(Double.self, forKey: .angleDegrees) ?? d.angleDegrees
        length = try c.decodeIfPresent(Double.self, forKey: .length) ?? d.length
        intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? d.intensity
        tint = try c.decodeIfPresent(Double.self, forKey: .tint) ?? 0
        hue = try c.decodeIfPresent(Double.self, forKey: .hue) ?? 0
    }

    /// Values brought into range: the angle wrapped to 0..<360, the others held to their limits.
    public var normalized: CameraLightStreak {
        var angle = angleDegrees.truncatingRemainder(dividingBy: 360)
        if angle < 0 { angle += 360 }
        return CameraLightStreak(angleDegrees: angle.isFinite ? angle : 0,
                                 length: length.isFinite ? min(max(length, 0), Self.maximumLength) : 0,
                                 intensity: intensity.isFinite ? min(max(intensity, 0), 1) : 0,
                                 tint: tint.isFinite ? min(max(tint, 0), 1) : 0,
                                 hue: hue.isFinite ? min(max(hue, 0), 1) : 0)
    }

    public var isEmpty: Bool { normalized.length <= 0.001 || normalized.intensity <= 0.001 }

    /// Short side of the copy the trails are built on. A lamp a few pixels wide there still leaves a trail.
    static let workingShortSide = 1080.0
    /// A trail is at this fraction of its start when it has run `length`.
    static let endLevel = 0.05
    /// Samples per pass; the spacing between them grows by this factor each pass.
    static let taps = 4

    /// What one pass samples: spacing in working pixels and the weight lost per sample.
    struct Pass: Equatable { let spacing: Double; let attenuation: Double }

    /// Passes that together cover every pixel along `lengthPixels` once, nearest first.
    static func passes(lengthPixels: Double) -> [Pass] {
        guard lengthPixels >= 1 else { return [] }
        let perPixel = pow(endLevel, 1 / lengthPixels)
        // The trail is followed to 1.5 lengths (about 1 % of its start); beyond that nothing is visible.
        let reach = lengthPixels * 1.5
        var result: [Pass] = []
        var spacing = 1.0
        while result.isEmpty || spacing < reach {
            result.append(Pass(spacing: spacing, attenuation: pow(perPixel, spacing)))
            spacing *= Double(taps)
        }
        return result
    }

    // Lights only: the brightest channel decides, so a saturated red tail light counts as much as a white lamp.
    private static let lightsKernel = try? CIColorKernel(source: """
    kernel vec4 bokkiStreakLights(__sample s, float low, float high) {
      float m = max(s.r, max(s.g, s.b));
      float k = smoothstep(low, high, m);
      return vec4(s.rgb * k * k, 1.0);
    }
    """)

    private static let pointsKernel = try? CIColorKernel(source: """
    kernel vec4 bokkiStreakPoints(__sample s, __sample around, float cut, float ease) {
      float m = max(s.r, max(s.g, s.b));
      float b = max(around.r, max(around.g, around.b));
      float keep = m > 0.0001 ? clamp((m - b * cut) / m, 0.0, 1.0) / (1.0 + ease * b) : 0.0;
      return vec4(s.rgb * keep, 1.0);
    }
    """)

    private static let passKernel = try? CIKernel(source: """
    kernel vec4 bokkiStreakPass(sampler src, vec2 step, float attenuation) {
      vec2 d = destCoord();
      vec4 sum = vec4(0.0);
      float w = 1.0;
      for (int i = 0; i < 4; i++) {
        sum += sample(src, samplerTransform(src, d - step * float(i))) * w;
        w *= attenuation;
      }
      return vec4(sum.rgb, 1.0);
    }
    """)

    // The trail is compressed by its brightest channel (x / (1 + x)), so a wide sign's trail still fades along its
    // length instead of sitting at white, and keeps its colour. Screen lays it on without passing white.
    private static let layKernel = try? CIColorKernel(source: """
    kernel vec4 bokkiStreakLay(__sample s, __sample t, float gain) {
      vec3 light = max(t.rgb, 0.0) * gain;
      float m = max(light.r, max(light.g, light.b));
      light = light / (1.0 + m);
      vec3 base = clamp(s.rgb, 0.0, 1.0);
      return vec4(1.0 - (1.0 - base) * (1.0 - light), s.a);
    }
    """)

    /// The picture with its trails. `canvas` is the picture's frame; an unbounded one returns the picture as it is.
    public func apply(to image: CIImage, canvas: CGRect) -> CIImage {
        guard let plan = trailPlan else { return image }
        return Self.render(image, canvas: canvas, anglesDegrees: plan.anglesDegrees, length: plan.length,
                           threshold: plan.threshold, gain: plan.gain, surroundCut: plan.surroundCut,
                           surroundEase: plan.surroundEase, tint: plan.tint, hue: plan.hue)
    }

    /// What is drawn, as numbers; nil when nothing is. The video renderer draws from the same plan.
    public var trailPlan: CameraLightTrailPlan? {
        let value = normalized
        guard !value.isEmpty else { return nil }
        // A lamp is clipped white in the file, far below its real brightness; the gain makes up for it. It grows
        // with the square root of the length so a long trail from a small lamp stays visible without a large sign
        // flooding the picture.
        return CameraLightTrailPlan(anglesDegrees: [value.angleDegrees], length: value.length, threshold: 0.55,
                                    gain: value.intensity * 2.4 * sqrt(max(value.length, 0.02) / 0.4),
                                    surroundEase: 16, tint: value.tint, hue: value.hue)
    }

    /// Trails of `length` (fraction of the short side) from lights above `threshold`, one set per angle, laid over
    /// the picture. `gain` is for a light 1.2 % of the short side wide. Shared with `CameraStarlight`.
    static func render(_ image: CIImage, canvas: CGRect, anglesDegrees: [Double], length: Double,
                       threshold: Double, gain: Double, surroundCut: Double = 0, surroundEase: Double = 0,
                       tint: Double = 0, hue: Double = 0) -> CIImage {
        guard !anglesDegrees.isEmpty, !canvas.isInfinite, !canvas.isNull, canvas.width > 1, canvas.height > 1,
              let lightsKernel, let passKernel, let layKernel else { return image }
        let short = Double(min(canvas.width, canvas.height))
        let scale = min(1, workingShortSide / short)
        let picture = image.cropped(to: canvas)
        // Working copy with its corner at the origin, so the passes' sample steps are plain pixel offsets.
        let toWorking = CGAffineTransform(translationX: -canvas.minX, y: -canvas.minY)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
        let small = scale < 1
            ? picture.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale])
                .transformed(by: CGAffineTransform(translationX: -canvas.minX * scale, y: -canvas.minY * scale))
            : picture.transformed(by: toWorking)
        let frame = CGRect(x: 0, y: 0, width: (Double(canvas.width) * scale).rounded(.down),
                           height: (Double(canvas.height) * scale).rounded(.down))
        guard var lights = lightsKernel.apply(extent: frame, arguments: [small.cropped(to: frame), threshold, 1.0])
        else { return image }
        if surroundCut > 0 || surroundEase > 0, let pointsKernel {
            // A light against the light around it: a lamp stays, a large bright area is cut or eased.
            let around = lights.clampedToExtent()
                .applyingGaussianBlur(sigma: short * scale * CameraLightTrailPlan.surroundSigmaFraction).cropped(to: frame)
            lights = pointsKernel.apply(extent: frame, arguments: [lights, around, surroundCut, surroundEase]) ?? lights
        }
        // Outside the picture there is no light: black, not the edge repeated.
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: frame.insetBy(dx: -4096, dy: -4096))
        let passes = passes(lengthPixels: length * short * scale)
        var sum: CIImage?
        for angle in anglesDegrees {
            let radians = angle * .pi / 180
            let direction = CGPoint(x: cos(radians), y: sin(radians))
            var trail = lights
            for pass in passes {
                let step = CIVector(x: direction.x * pass.spacing, y: direction.y * pass.spacing)
                let reach = pass.spacing * Double(taps - 1) + 1
                guard let next = passKernel.apply(extent: frame, roiCallback: { _, rect in
                    // A pixel reads back along the trail: the source lies opposite the direction.
                    rect.union(rect.offsetBy(dx: -direction.x * reach, dy: -direction.y * reach)).insetBy(dx: -1, dy: -1)
                }, arguments: [trail.composited(over: black), step, pass.attenuation]) else { return image }
                trail = next
            }
            sum = sum.map { trail.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: $0]) } ?? trail
        }
        guard let sum else { return image }
        let thickness = max(1, short * scale * 0.012)
        // Softened a little across the trail: light spilling from a lamp has no hard edge.
        let full = sum.cropped(to: frame)
            .clampedToExtent()
            .applyingGaussianBlur(sigma: max(1, short * scale * 0.0025))
            .transformed(by: toWorking.inverted())
            .cropped(to: canvas)
        if tint > 0.0001, let tintKernel {
            let paint = CameraLightTrailPlan.tintColor(hue: hue)
            return tintKernel.apply(extent: canvas, arguments: [picture, full, gain / thickness, min(tint, 1),
                                                                CIVector(x: paint.r, y: paint.g, z: paint.b)]) ?? image
        }
        return layKernel.apply(extent: canvas, arguments: [picture, full, gain / thickness]) ?? image
    }

    // As `layKernel`, with the trail's colour moved towards `paint` (same brightness, by the brightest channel).
    private static let tintKernel = try? CIColorKernel(source: """
    kernel vec4 bokkiStreakLayTint(__sample s, __sample t, float gain, float tint, vec3 paint) {
      vec3 light = max(t.rgb, 0.0) * gain;
      float m = max(light.r, max(light.g, light.b));
      light = light / (1.0 + m);
      float k = m / (1.0 + m);
      light = mix(light, paint * k, tint);
      vec3 base = clamp(s.rgb, 0.0, 1.0);
      return vec4(1.0 - (1.0 - base) * (1.0 - light), s.a);
    }
    """)
}
