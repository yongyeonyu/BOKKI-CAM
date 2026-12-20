import CameraLUTCore
import CoreImage
import Foundation

/// Scene measurements stay in the CI graph. Never bake scene statistics into a reusable cube.
public enum CameraAdaptiveLook {
    /// Only newly captured camera frames opt into input matching. External looks keep their original recipe.
    public enum Capture: Sendable { case photo, video }

    // Matched wide-camera stills and movies differed by about six code values in the midtones.
    // Scale linear RGB together, anchoring black and white and leaving extended highlights alone.
    private static let movieMatch = try? CIColorKernel(source: """
        kernel vec4 cameraMovie(__sample s, float amount) {
            float y = dot(s.rgb, vec3(0.2126, 0.7152, 0.0722));
            float shoulder = 1.0 - smoothstep(0.65, 1.0, y);
            float w = smoothstep(0.015, 0.22, y) * shoulder;
            return vec4(s.rgb * (1.0 - 0.103 * amount * w), s.a);
        }
        """)

    static func matchMovie(_ image: CIImage, amount: Double) -> CIImage {
        movieMatch?.apply(extent: image.extent, arguments: [image, amount]) ?? image
    }

    public static func supports(_ cube: CubeLUT) -> Bool {
        cube.descriptor.source == .builtIn && ["shotguide-summer_platform", "shotguide-otaru_snow", "shotguide-jeonju_table", "shotguide-golden_years_film", "shotguide-tokyo_street"].contains(cube.descriptor.identifier)
    }

    private static let seoul = try? CIColorKernel(source: """
        kernel vec4 street(__sample pixel, __sample scene, float amount) {
            vec3 weights = vec3(0.2126, 0.7152, 0.0722);
            float light = dot(scene.rgb, weights);
            float y = dot(pixel.rgb, weights);
            float indoor = 1.0 - smoothstep(0.045, 0.32, light);
            float shade = (1.0 - smoothstep(0.04, 0.42, y)) * smoothstep(0.0, 0.025, y);
            float sun = smoothstep(0.4, 0.96, y) * (1.0 - indoor);
            vec3 rgb = pixel.rgb + amount * (0.14 * indoor * shade * pixel.rgb
                - 0.075 * sun * pixel.rgb * (1.0 - pixel.rgb));
            return vec4(rgb, pixel.a);
        }
        """)

    // Keep a slope in bright neutral snow using only detail still present before grading.
    private static let otaru = try? CIColorKernel(source: """
        kernel vec4 snow(__sample pixel, __sample base, float amount) {
            float lo = min(base.r, min(base.g, base.b));
            float hi = max(base.r, max(base.g, base.b));
            float white = smoothstep(0.28, 0.72, lo) * (1.0 - smoothstep(0.07, 0.26, hi - lo));
            vec3 detail = mix(base.rgb, vec3(dot(base.rgb, vec3(0.2126, 0.7152, 0.0722))), 0.4);
            vec3 target = min(pixel.rgb, 0.78 + 0.22 * detail);
            return vec4(mix(pixel.rgb, target, white * amount), pixel.a);
        }
        """)

    // Enhance local detail on warm food, keeping neutral plates and highlights unchanged.
    private static let jeonju = try? CIColorKernel(source: """
        kernel vec4 tableDetail(__sample pixel, __sample base, __sample local, float amount) {
            vec3 weights = vec3(0.2126, 0.7152, 0.0722);
            float y = dot(base.rgb, weights);
            float warm = smoothstep(0.015, 0.18, base.r - base.b) * smoothstep(-0.02, 0.08, base.r - base.g);
            float detail = clamp(y - dot(local.rgb, weights), -0.05, 0.05);
            float scale = warm * amount * (1.0 - smoothstep(0.52, 0.9, y));
            vec3 lift = pixel.rgb * (1.0 - pixel.rgb) * (vec3(0.055, 0.018, 0.0) + 1.4 * detail);
            return vec4(pixel.rgb + scale * lift, pixel.a);
        }
        """)

    // Fixed film grain anchored to pixel coordinates, never reseeded between frames.
    private static let rome = try? CIColorKernel(source: """
        kernel vec4 warmFilm(__sample pixel, float amount) {
            float y = dot(pixel.rgb, vec3(0.2126, 0.7152, 0.0722));
            float grain = fract(52.982 * fract(dot(destCoord(), vec2(0.06711056, 0.00583715)))) - 0.5;
            vec3 layers = mix(vec3(0.015, 0.0, 0.022), vec3(0.075, 0.025, -0.04), smoothstep(0.04, 0.7, y));
            vec3 response = pixel.rgb * (1.0 - pixel.rgb);
            return vec4(pixel.rgb + amount * response * (layers + 0.026 * grain), pixel.a);
        }
        """)

    // Let nearby neon tint dark surfaces without lifting solid black or neutral daylight.
    private static let tokyo = try? CIColorKernel(source: """
        kernel vec4 neon(__sample pixel, __sample base, __sample glow, float amount) {
            float y = dot(base.rgb, vec3(0.2126, 0.7152, 0.0722));
            float dark = smoothstep(0.0, 0.02, y) * (1.0 - smoothstep(0.045, 0.24, y));
            vec3 reflected = max(glow.rgb - min(glow.r, min(glow.g, glow.b)), vec3(0.0));
            vec3 lift = 0.12 * pixel.rgb + 0.08 * reflected;
            return vec4(pixel.rgb + amount * dark * lift * (1.0 - pixel.rgb), pixel.a);
        }
        """)

    // A soft shoulder retains the slope of the original snow, without a flat per-channel cut.
    private static let winter = try? CIColorKernel(source: """
        kernel vec4 winterLight(__sample p, __sample base, float amount) {
            float lo = min(base.r, min(base.g, base.b));
            float hi = max(base.r, max(base.g, base.b));
            float snow = smoothstep(0.26, 0.67, lo) * (1.0 - smoothstep(0.045, 0.23, hi - lo));
            float y = dot(base.rgb, vec3(0.2126, 0.7152, 0.0722));
            vec3 limit = 0.74 + 0.26 * mix(base.rgb, vec3(y), 0.55);
            vec3 excess = max(p.rgb - limit + 0.06, vec3(0.0));
            vec3 roll = excess * (excess / (excess + 0.06));
            return vec4(p.rgb - roll * snow * amount, p.a);
        }
        """)

    // Nearby coloured lights supply the reflections. Keep the neutral pavement and black point stable.
    private static let night = try? CIColorKernel(source: """
        kernel vec4 nightStreet(__sample p, __sample base, __sample glow, float amount) {
            float y = dot(base.rgb, vec3(0.2126, 0.7152, 0.0722));
            float dark = smoothstep(0.002, 0.035, y) * (1.0 - smoothstep(0.06, 0.22, y));
            float low = min(glow.r, min(glow.g, glow.b));
            float high = max(glow.r, max(glow.g, glow.b));
            vec3 tint = max(glow.rgb - low, vec3(0.0)) * smoothstep(0.03, 0.22, high - low);
            vec3 lift = 0.07 * p.rgb + 0.075 * tint;
            return vec4(p.rgb + amount * dark * lift * max(vec3(0.0), 1.0 - p.rgb), p.a);
        }
        """)

    static func apply(_ image: CIImage, source: CIImage, id: String, amount: Double, capture: Capture? = nil) -> CIImage {
        let bounds = source.extent
        guard !bounds.isInfinite, !bounds.isEmpty, amount > 0 else { return image }
        switch id {
        case "shotguide-summer_platform":
            let scene = source.applyingFilter("CIAreaAverage", parameters: [
                kCIInputExtentKey: CIVector(cgRect: bounds)
            ]).clampedToExtent()
            return seoul?.apply(extent: bounds, arguments: [image, scene, amount]) ?? image
        case "shotguide-otaru_snow":
            return (capture == nil ? otaru : winter)?.apply(extent: bounds, arguments: [image, source, amount]) ?? image
        case "shotguide-jeonju_table":
            let local = source.clampedToExtent().applyingGaussianBlur(sigma: max(1, min(bounds.width, bounds.height) / 900))
            return jeonju?.apply(extent: bounds, arguments: [image, source, local, amount]) ?? image
        case "shotguide-golden_years_film":
            return rome?.apply(extent: bounds, arguments: [image, amount]) ?? image
        case "shotguide-tokyo_street":
            let glow = source.clampedToExtent().applyingGaussianBlur(sigma: max(2, min(bounds.width, bounds.height) / 160))
            return (capture == nil ? tokyo : night)?.apply(extent: bounds, arguments: [image, source, glow, amount]) ?? image
        default:
            return image
        }
    }
}
