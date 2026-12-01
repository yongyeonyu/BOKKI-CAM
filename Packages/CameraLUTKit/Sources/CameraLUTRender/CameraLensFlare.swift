import CoreGraphics
import CoreImage
import Foundation

/// LIGHT1120 (request from BOKKI Filter): the reflections a strong light makes inside a lens. Ghosts (discs or
/// aperture hexagons with a brighter rim) line up from the light through the middle of the picture to the far side,
/// with a rainbow halo ring and a soft glow round the light. Ghosts take the light's own colour and brightness, so
/// a weak light draws weak ghosts and a picture with no strong light gets nothing. Formulas only, positions from
/// fixed tables (no randomness). Photos only for now (`isPhotoOnly`).
///
/// Order: after `CameraSunRays`, before Trails, Stars and the leak (see `CameraLightPlacement`). HDR: the light is
/// added; values above 1 are not clipped. Built on a copy no more than 1080 across.
public struct CameraLensFlare: Equatable, Sendable, Codable {
    /// The light's place, 0…1 with the origin at the top left; nil finds the brightest spot.
    public var center: CGPoint?
    /// Number of ghosts, 0…8.
    public var ghosts: Int
    /// How far the ghosts reach: 1 = from the light through the middle to the opposite side.
    public var spread: Double
    /// Ghost shape, 0 = round, 1 = hexagon (aperture).
    public var shape: Double
    /// Strength of the rainbow ring and glow round the light, 0…1.
    public var halo: Double
    /// Colour: -1 cold blue, 0 the light's own colour, 1 warm.
    public var tint: Double
    /// Strength, 0…1.
    public var intensity: Double

    /// `center` applies to both x and y; `ghosts` is an integer (0…8).
    public static let ranges: [String: ClosedRange<Double>] = [
        "center": 0...1, "ghosts": 0...8, "spread": 0...1.5, "shape": 0...1, "halo": 0...1, "tint": -1...1, "intensity": 0...1
    ]
    public static let `default` = CameraLensFlare(center: nil, ghosts: 4, spread: 1, shape: 0.5, halo: 0.4, tint: 0, intensity: 0.5)

    public init(center: CGPoint? = nil, ghosts: Int = 4, spread: Double = 1, shape: Double = 0.5, halo: Double = 0.4,
                tint: Double = 0, intensity: Double = 0.5) {
        self.center = center
        self.ghosts = ghosts
        self.spread = spread
        self.shape = shape
        self.halo = halo
        self.tint = tint
        self.intensity = intensity
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Self.default
        center = try c.decodeIfPresent(CGPoint.self, forKey: .center)
        ghosts = try c.decodeIfPresent(Int.self, forKey: .ghosts) ?? d.ghosts
        spread = try c.decodeIfPresent(Double.self, forKey: .spread) ?? d.spread
        shape = try c.decodeIfPresent(Double.self, forKey: .shape) ?? d.shape
        halo = try c.decodeIfPresent(Double.self, forKey: .halo) ?? d.halo
        tint = try c.decodeIfPresent(Double.self, forKey: .tint) ?? d.tint
        intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? d.intensity
    }

    public var isPhotoOnly: Bool { true }

    public var normalized: CameraLensFlare {
        let d = Self.default
        func hold(_ v: Double, _ key: String, _ fallback: Double) -> Double {
            let r = Self.ranges[key]!
            return v.isFinite ? min(max(v, r.lowerBound), r.upperBound) : fallback
        }
        return CameraLensFlare(center: center.flatMap { CameraSunRays.heldPoint($0) }, ghosts: min(max(ghosts, 0), 8),
                               spread: hold(spread, "spread", d.spread), shape: hold(shape, "shape", d.shape),
                               halo: hold(halo, "halo", d.halo), tint: hold(tint, "tint", d.tint),
                               intensity: hold(intensity, "intensity", d.intensity))
    }

    public var isEmpty: Bool {
        let value = normalized
        return value.intensity <= 0.001 || (value.ghosts == 0 && value.halo <= 0.001)
    }

    /// The brightest spot of the picture (0…1, origin top left), or nil when nothing is bright.
    public static func brightestPoint(in image: CIImage, canvas: CGRect) -> CGPoint? {
        CameraLightPlacement.brightestPoint(in: image, canvas: canvas)
    }

    // Fixed tables for up to 8 ghosts: radius (short side), strength and a colour cast. No randomness.
    static let ghostRadius: [Double] = [0.045, 0.03, 0.07, 0.025, 0.055, 0.04, 0.065, 0.035]
    static let ghostStrength: [Double] = [0.55, 0.4, 0.6, 0.35, 0.5, 0.35, 0.45, 0.3]
    static let ghostCast: [(Double, Double, Double)] = [
        (1, 0.85, 0.65), (0.7, 0.9, 1), (1, 0.7, 0.85), (0.8, 1, 0.75), (1, 0.9, 0.6), (0.75, 0.8, 1), (1, 0.75, 0.7), (0.85, 1, 0.9)
    ]

    private static let ghostKernel = try? CIKernel(source: """
    kernel vec4 bokkiFlareGhost(vec2 center, float radius, vec3 color, float shape) {
      vec2 q = (destCoord() - center) / radius;
      float dc = length(q);
      float dh = max(abs(q.x) * 0.866 + abs(q.y) * 0.5, abs(q.y));
      float d = mix(dc, dh, shape);
      float body = (1.0 - smoothstep(0.9, 1.0, d)) * 0.5;
      float rim = smoothstep(0.75, 0.95, d) * (1.0 - smoothstep(0.97, 1.06, d)) * 0.7;
      return vec4(color * (body + rim), 1.0);
    }
    """)

    private static let haloKernel = try? CIKernel(source: """
    kernel vec4 bokkiFlareHalo(vec2 center, float ringRadius, float ring, vec3 glowColor, float glow, float glowRadius) {
      float d = length(destCoord() - center);
      float u = (d - ringRadius) / (0.16 * ringRadius);
      float band = exp(-0.5 * u * u);
      float t = clamp(u * 0.4 + 0.5, 0.0, 1.0);
      vec3 rainbow = 0.5 + 0.5 * cos(6.28318 * (t * 0.8 + vec3(0.0, 0.33, 0.67)));
      float g = exp(-(d * d) / (glowRadius * glowRadius));
      return vec4(rainbow * band * ring + glowColor * g * glow, 1.0);
    }
    """)

    /// ENGFILTER1202: what the flare reads from the picture: where its light is (0…1, origin top left) and that light's
    /// colour and brightness (above 1 kept). Reading it waits for the GPU twice (the brightest spot, then its colour), most
    /// of a flare's cost; it depends only on the picture and `center`, not on the other settings, so a caller drawing the
    /// same picture again while a flare slider moves can read it once (`light(in:canvas:)`) and pass it to
    /// `apply(to:canvas:light:)`, which then draws exactly what `apply(to:canvas:)` draws.
    public struct Light: Equatable, Sendable {
        public var center: CGPoint
        public var red: Double
        public var green: Double
        public var blue: Double

        public init(center: CGPoint, red: Double, green: Double, blue: Double) {
            self.center = center
            self.red = red
            self.green = green
            self.blue = blue
        }
    }

    /// The light this flare takes from the picture: at `center`, or at the brightest spot when `center` is nil. nil when
    /// there is none (no bright spot, or an unbounded canvas).
    public func light(in image: CIImage, canvas: CGRect) -> Light? {
        guard !canvas.isInfinite, !canvas.isNull, canvas.width > 1, canvas.height > 1,
              let origin = normalized.center ?? Self.brightestPoint(in: image, canvas: canvas) else { return nil }
        let colour = CameraLightPlacement.lightColor(in: image, canvas: canvas, at: origin)
        return Light(center: origin, red: colour.r, green: colour.g, blue: colour.b)
    }

    /// The picture with its flare. `canvas` is the picture's frame; an unbounded one returns the picture as it is.
    public func apply(to image: CIImage, canvas: CGRect) -> CIImage {
        guard !isEmpty, Self.ghostKernel != nil, Self.haloKernel != nil else { return image }
        return apply(to: image, canvas: canvas, light: light(in: image, canvas: canvas))
    }

    /// The picture with its flare from a light read before (`light(in:canvas:)` of this picture); nil draws nothing.
    public func apply(to image: CIImage, canvas: CGRect, light measured: Light?) -> CIImage {
        guard !isEmpty, let measured, let ghostKernel = Self.ghostKernel, let haloKernel = Self.haloKernel,
              let work = CameraLightWorkspace(image, canvas: canvas) else { return image }
        let value = normalized
        let origin = measured.center
        func clean(_ v: Double) -> Double { v.isFinite ? max(v, 0) : 0 }
        let light = (r: clean(measured.red), g: clean(measured.green), b: clean(measured.blue))
        let peak = max(light.r, light.g, light.b)
        // A weak light draws weak ghosts; below about half brightness, none. Above 1 (HDR) a little more.
        let ramp = min(max((peak - 0.5) / 0.5, 0), 1)
        let gate = ramp * ramp * (3 - 2 * ramp) * (1 + 0.5 * min(max(peak - 1, 0), 2))
        guard gate > 0.001 else { return image }
        let own = (light.r / peak, light.g / peak, light.b / peak)
        func lightColor(cast: (Double, Double, Double)?, mixing: Double, strength: Double = 1) -> CIVector {
            var c = own
            if let cast { c = (c.0 * (1 - mixing) + cast.0 * mixing, c.1 * (1 - mixing) + cast.1 * mixing, c.2 * (1 - mixing) + cast.2 * mixing) }
            let target: (Double, Double, Double) = value.tint < 0 ? (0.5, 0.7, 1.0) : (1.0, 0.72, 0.4)
            let k = abs(value.tint) * 0.8
            return CIVector(x: (c.0 * (1 - k) + target.0 * k) * strength, y: (c.1 * (1 - k) + target.1 * k) * strength, z: (c.2 * (1 - k) + target.2 * k) * strength)
        }
        let start = work.point(origin)
        let middle = CGPoint(x: work.frame.width / 2, y: work.frame.height / 2)
        var axis = CGPoint(x: middle.x - start.x, y: middle.y - start.y)
        let axisLength = hypot(axis.x, axis.y)
        if axisLength < work.short * 0.02 { axis = CGPoint(x: work.short * 0.02, y: 0) }
        var layer = work.black()
        let scaleGain = value.intensity * gate
        for i in 0..<value.ghosts {
            let q = Double(i + 1) / Double(value.ghosts + 1)
            let at = CGPoint(x: start.x + axis.x * 2 * value.spread * q, y: start.y + axis.y * 2 * value.spread * q)
            let radius = Self.ghostRadius[i] * work.short
            let box = CGRect(x: at.x - radius * 1.3, y: at.y - radius * 1.3, width: radius * 2.6, height: radius * 2.6)
                .intersection(work.frame)
            guard !box.isNull, box.width >= 1, box.height >= 1,
                  let drawn = ghostKernel.apply(extent: box, roiCallback: { _, rect in rect },
                                                arguments: [CIVector(x: at.x, y: at.y), radius,
                                                            lightColor(cast: Self.ghostCast[i], mixing: 0.35, strength: Self.ghostStrength[i] * scaleGain * 1.2), value.shape])
            else { continue }
            layer = drawn.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: layer])
        }
        if value.halo > 0.001 {
            let glowColor = lightColor(cast: nil, mixing: 0)
            if let drawn = haloKernel.apply(extent: work.frame, roiCallback: { _, rect in rect },
                                            arguments: [CIVector(x: start.x, y: start.y), 0.13 * work.short, value.halo * scaleGain * 0.5,
                                                        glowColor, value.halo * scaleGain * 0.6 + scaleGain * 0.15, 0.035 * work.short]) {
                layer = drawn.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: layer])
            }
        }
        let softened = CameraLightKernels.soften?.apply(extent: work.frame, arguments: [layer.cropped(to: work.frame)]) ?? layer
        return CameraLightKernels.over(canvas, base: image.cropped(to: canvas), light: work.toCanvas(softened), gain: 1)
    }
}
