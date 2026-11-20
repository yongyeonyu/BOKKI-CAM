import CoreGraphics
import CoreImage
import Foundation

/// How `CameraGlow` spreads light.
public enum CameraGlowMode: String, Equatable, Sendable, Codable, CaseIterable {
    /// A blurred copy of the whole picture laid over the sharp one: sharp and dreamy at once.
    case orton
    /// Pro-mist: only the bright parts spread, wide and soft.
    case diffusion
}

/// LIGHT2_1120 (request from BOKKI Filter, 7): glow and diffusion. Independent of the look (it is a user effect, so it
/// stays when the look changes). The blur is built on a copy no more than 1080 across and its radius is a fraction
/// of the short side. The blurred layer is laid on like screen below 1 and adds nothing above it, so HDR highlights
/// are not clipped; the strength is capped so skin does not blow out and `orton` does not gain contrast. Photos only.
///
/// Order: after the look and before `CameraBokeh`/`CameraSunRays`/flare/Trails/Stars.
public struct CameraGlow: Equatable, Sendable, Codable {
    public var mode: CameraGlowMode
    /// Blur radius, a fraction of the short side.
    public var radius: Double
    /// Brightness where spreading starts (`diffusion` only), 0…1.
    public var threshold: Double
    /// Colour of the spread light, 0 = as it is, 1 = warm.
    public var warmth: Double
    /// Strength, 0…1.
    public var intensity: Double

    public static let ranges: [String: ClosedRange<Double>] = [
        "radius": 0.005...0.08, "threshold": 0...1, "warmth": 0...1, "intensity": 0...1
    ]
    public static let `default` = CameraGlow(mode: .diffusion, radius: 0.02, threshold: 0.6, warmth: 0.2, intensity: 0.5)

    public init(mode: CameraGlowMode = .diffusion, radius: Double = 0.02, threshold: Double = 0.6,
                warmth: Double = 0.2, intensity: Double = 0.5) {
        self.mode = mode
        self.radius = radius
        self.threshold = threshold
        self.warmth = warmth
        self.intensity = intensity
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Self.default
        mode = (try? c.decodeIfPresent(CameraGlowMode.self, forKey: .mode)).flatMap { $0 } ?? d.mode
        radius = try c.decodeIfPresent(Double.self, forKey: .radius) ?? d.radius
        threshold = try c.decodeIfPresent(Double.self, forKey: .threshold) ?? d.threshold
        warmth = try c.decodeIfPresent(Double.self, forKey: .warmth) ?? d.warmth
        intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? d.intensity
    }

    public var isPhotoOnly: Bool { true }

    public var normalized: CameraGlow {
        let d = Self.default
        func hold(_ v: Double, _ key: String, _ fallback: Double) -> Double {
            CameraLightHold.clamp(v, Self.ranges[key]!, fallback: fallback)
        }
        return CameraGlow(mode: mode, radius: hold(radius, "radius", d.radius), threshold: hold(threshold, "threshold", d.threshold),
                          warmth: hold(warmth, "warmth", d.warmth), intensity: hold(intensity, "intensity", d.intensity))
    }

    public var isEmpty: Bool { normalized.intensity <= 0.001 }

    /// Strongest layer weight per mode at intensity 1: the caps that keep skin and contrast in check.
    static let ortonCap = 0.7
    static let diffusionCap = 2.2

    // The bright parts of the picture, with their colour: smoothstep(threshold, threshold + 0.25, brightest channel).
    private static let brightKernel = try? CIColorKernel(source: """
    kernel vec4 bokkiGlowBright(__sample s, float low) {
      float m = max(s.r, max(s.g, s.b));
      float k = smoothstep(low, low + 0.25, m);
      return vec4(max(s.rgb, 0.0) * k, 1.0);
    }
    """)

    public func apply(to image: CIImage, canvas: CGRect) -> CIImage {
        guard !isEmpty, let bright = Self.brightKernel, let lay = CameraLightKernels.screenLay,
              let work = CameraLightWorkspace(image, canvas: canvas) else { return image }
        let value = normalized
        let sigma = max(0.5, value.radius * work.short)
        var source = work.picture
        if value.mode == .diffusion {
            guard let lights = bright.apply(extent: work.frame, arguments: [work.picture, value.threshold]) else { return image }
            source = lights
        }
        func blurred(_ sigma: Double) -> CIImage {
            source.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: work.frame)
        }
        let spread: CIImage
        if value.mode == .diffusion {
            // A wide halo and a tighter one under it, like a mist filter's.
            let wide = blurred(sigma), tight = blurred(sigma * 0.4)
            let mixed = wide.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0.65, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0.65, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0.65, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
            let under = tight.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0.35, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0.35, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0.35, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
            spread = under.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: mixed])
        } else {
            spread = blurred(sigma)
        }
        // Warm: the spread light loses blue first.
        let warm = value.warmth
        let tinted = spread.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 1 + 0.08 * warm, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 1 - 0.06 * warm, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 1 - 0.42 * warm, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
        let gain = value.intensity * (value.mode == .orton ? Self.ortonCap : Self.diffusionCap)
        return lay.apply(extent: canvas, arguments: [image.cropped(to: canvas), work.toCanvas(tinted), gain]) ?? image
    }
}
