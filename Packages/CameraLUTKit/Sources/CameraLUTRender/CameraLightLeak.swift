import CoreGraphics
import CoreImage
import Foundation

/// LIGHT1120 (request from BOKKI Filter): light leaking into the film. Two to four soft blobs of warm colour start
/// at the edge of the picture and fade inward, burning almost white at the core and deeper in colour towards the
/// rim. Drawn by formula only (no overlay images); the blobs' places and sizes come from `seed`, so the same
/// values draw the same picture on every device. Photos only for now (`isPhotoOnly`).
///
/// Order: the last of the light effects (bokeh, sun rays, flare, Trails, Stars, then the leak); see
/// `CameraLightPlacement`. HDR: it is laid on like screen below 1 and adds nothing to values already above 1, so
/// highlights are never clipped.
public struct CameraLightLeak: Equatable, Sendable, Codable {
    /// Where the light comes in, once around the edge, 0…1 (0 = top left corner, clockwise).
    public var edge: Double
    /// How far it spreads, as a fraction of the picture's short side.
    public var size: Double
    /// Colour, -1…1. 0 is film orange; towards -1 red and pink, towards 1 amber and yellow.
    public var hue: Double
    /// Strength, 0…1.
    public var intensity: Double
    /// Shape: places and sizes of the blobs. Any integer.
    public var seed: Int

    public static let ranges: [String: ClosedRange<Double>] = [
        "edge": 0...1, "size": 0.1...1.2, "hue": -1...1, "intensity": 0...1
    ]
    public static let `default` = CameraLightLeak(edge: 0.85, size: 0.6, hue: 0, intensity: 0.6, seed: 1)

    public init(edge: Double = 0.85, size: Double = 0.6, hue: Double = 0, intensity: Double = 0.6, seed: Int = 1) {
        self.edge = edge
        self.size = size
        self.hue = hue
        self.intensity = intensity
        self.seed = seed
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Self.default
        edge = try c.decodeIfPresent(Double.self, forKey: .edge) ?? d.edge
        size = try c.decodeIfPresent(Double.self, forKey: .size) ?? d.size
        hue = try c.decodeIfPresent(Double.self, forKey: .hue) ?? d.hue
        intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? d.intensity
        seed = try c.decodeIfPresent(Int.self, forKey: .seed) ?? d.seed
    }

    /// Photos only for now; video comes later (it needs a Metal path).
    public var isPhotoOnly: Bool { true }

    /// Values held to `ranges`; a NaN or infinite value becomes the default's.
    public var normalized: CameraLightLeak {
        let d = Self.default
        func hold(_ v: Double, _ key: String, _ fallback: Double) -> Double {
            let r = Self.ranges[key]!
            return v.isFinite ? min(max(v, r.lowerBound), r.upperBound) : fallback
        }
        return CameraLightLeak(edge: hold(edge, "edge", d.edge), size: hold(size, "size", d.size),
                               hue: hold(hue, "hue", d.hue), intensity: hold(intensity, "intensity", d.intensity), seed: seed)
    }

    public var isEmpty: Bool { normalized.intensity <= 0.001 }

    struct Blob: Equatable {
        var x: Double, y: Double       // 0…1, origin top left
        var radius: Double             // fraction of the short side
        var strength: Double
        var hue: Double                // degrees
    }

    /// Point on the picture's rim, `t` once around from the top left corner, clockwise, as 0…1 (origin top left).
    static func rimPoint(_ t: Double, aspect: Double) -> (x: Double, y: Double) {
        // aspect = width / height: the rim is 2 (aspect + 1) long in units of the height.
        let wrapped = t - t.rounded(.down)
        var d = wrapped * 2 * (aspect + 1)
        if d <= aspect { return (d / aspect, 0) }
        d -= aspect
        if d <= 1 { return (1, d) }
        d -= 1
        if d <= aspect { return (1 - d / aspect, 1) }
        d -= aspect
        return (0, 1 - min(d, 1))
    }

    /// The two to four blobs for these values on a picture with this aspect; same input, same blobs.
    func blobs(aspect: Double) -> [Blob] {
        let value = normalized
        var random = CameraLightRandom(seed: value.seed)
        let baseHue = 28 + value.hue * 34   // degrees: orange; -1 gives pinkish red, 1 gives yellow
        var result: [(Blob)] = []
        let start = Self.rimPoint(value.edge, aspect: aspect)
        result.append(Blob(x: start.x, y: start.y, radius: value.size, strength: 1, hue: baseHue))
        let extra = 1 + Int(random.next() % 3)
        for _ in 0..<extra {
            let sign = random.unit() < 0.5 ? -1.0 : 1.0
            let t = value.edge + sign * random.range(0.05, 0.3)
            let p = Self.rimPoint(t, aspect: aspect)
            result.append(Blob(x: p.x, y: p.y, radius: value.size * random.range(0.45, 0.9),
                               strength: random.range(0.5, 0.85), hue: baseHue + random.range(-18, 18)))
        }
        return result
    }

    private static let blobKernel = try? CIKernel(source: """
    kernel vec4 bokkiLeakBlob(vec2 center, float radius, vec3 color, float strength) {
      vec2 d = destCoord() - center;
      float q = length(d) / radius;
      float f = exp(-2.2 * q * q);
      float white = pow(f, 4.0) * 0.85;
      vec3 deep = pow(color, vec3(1.0 + 1.2 * (1.0 - f)));
      vec3 rgb = mix(deep, vec3(1.0), white) * f * strength;
      return vec4(rgb, 1.0);
    }
    """)

    // Screen below 1, nothing added above it.
    private static let layKernel = try? CIColorKernel(source: """
    kernel vec4 bokkiLeakLay(__sample s, __sample t, float gain) {
      vec3 light = max(t.rgb, 0.0) * gain;
      vec3 room = 1.0 - clamp(s.rgb, 0.0, 1.0);
      return vec4(s.rgb + light * room, s.a);
    }
    """)

    static func color(hueDegrees: Double) -> CIVector {
        let h = (hueDegrees.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        let x = 1 - abs(h.truncatingRemainder(dividingBy: 2) - 1)
        let (r, g, b): (Double, Double, Double)
        switch Int(h) {
        case 0: (r, g, b) = (1, x, 0)
        case 1: (r, g, b) = (x, 1, 0)
        case 2: (r, g, b) = (0, 1, x)
        case 3: (r, g, b) = (0, x, 1)
        case 4: (r, g, b) = (x, 0, 1)
        default: (r, g, b) = (1, 0, x)
        }
        // Film light is never fully saturated.
        return CIVector(x: 0.1 + 0.9 * r, y: 0.04 + 0.96 * g, z: 0.02 + 0.98 * b)
    }

    /// The picture with the leak. `canvas` is the picture's frame; an unbounded one returns the picture as it is.
    public func apply(to image: CIImage, canvas: CGRect) -> CIImage {
        guard !isEmpty, let blobKernel = Self.blobKernel, let layKernel = Self.layKernel,
              let work = CameraLightWorkspace(image, canvas: canvas) else { return image }
        let value = normalized
        let aspect = Double(work.frame.width / work.frame.height)
        var layer = work.black()
        for blob in blobs(aspect: aspect) {
            let at = work.point(CGPoint(x: blob.x, y: blob.y))
            guard let drawn = blobKernel.apply(extent: work.frame, roiCallback: { _, rect in rect },
                                               arguments: [CIVector(x: at.x, y: at.y), blob.radius * work.short,
                                                           Self.color(hueDegrees: blob.hue), blob.strength]) else { continue }
            layer = drawn.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: layer])
        }
        let full = work.toCanvas(layer)
        return layKernel.apply(extent: canvas, arguments: [image.cropped(to: canvas), full, value.intensity * 1.3]) ?? image
    }
}
