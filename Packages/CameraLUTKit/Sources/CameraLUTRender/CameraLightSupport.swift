import CoreGraphics
import CoreImage
import Foundation

/// LIGHT1120: shared pieces of the four light effects (`CameraLightLeak`, `CameraSunRays`, `CameraLensFlare`,
/// `CameraBokeh`). Photos only for now (`isPhotoOnly`); each effect adds light without clipping above 1, so an HDR
/// picture keeps its highlights.
///
/// Recommended order after the look (cube and Finish): `CameraBokeh`, `CameraSunRays`, `CameraLensFlare`,
/// `CameraLightStreak` (Trails), `CameraStarlight` (Stars), and `CameraLightLeak` last, because a leak is light
/// falling on the film itself and must not be turned into rays or balls by the effects before it.
public enum CameraLightPlacement {
    /// The brightest spot of the picture as a point in 0…1 with the origin at the top left (the app's tap
    /// coordinates), or nil when nothing in it is bright. Lights a few pixels across are found; the point is the
    /// weighted centre of the brightest area, so a lamp is hit rather than its edge.
    public static func brightestPoint(in image: CIImage, canvas: CGRect) -> CGPoint? {
        guard !canvas.isInfinite, !canvas.isNull, canvas.width >= 1, canvas.height >= 1 else { return nil }
        let longSide = Double(max(canvas.width, canvas.height))
        // First to at most 1024 across (cheap even for 48 MP), then the cell maximum down to at most 256 across,
        // so one bright pixel is not averaged away.
        let first = min(1.0, 1024.0 / longSide)
        var small = image.cropped(to: canvas)
        if first < 1 { small = small.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: first]) }
        small = small.transformed(by: CGAffineTransform(translationX: -canvas.minX * first, y: -canvas.minY * first))
        let midWidth = Double(canvas.width) * first, midHeight = Double(canvas.height) * first
        let reduced = min(1.0, 256.0 / max(midWidth, midHeight))
        let width = max(1, Int((midWidth * reduced).rounded()))
        let height = max(1, Int((midHeight * reduced).rounded()))
        let cell = Int((1 / reduced).rounded(.up))
        if cell > 1 {
            small = small.clampedToExtent().applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: Double(cell) / 2])
        }
        small = small.transformed(by: CGAffineTransform(scaleX: Double(width) / midWidth, y: Double(height) / midHeight))
            .cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
        var pixels = [Float](repeating: 0, count: width * height * 4)
        context.render(small, toBitmap: &pixels, rowBytes: width * 16, bounds: CGRect(x: 0, y: 0, width: width, height: height),
                       format: .RGBAf, colorSpace: nil)
        var best: Float = 0
        for i in 0..<(width * height) {
            best = max(best, pixels[i * 4], pixels[i * 4 + 1], pixels[i * 4 + 2])
        }
        guard best >= 0.5, best.isFinite else { return nil }
        // The centre of the one brightest light: pixels near the single brightest pixel, so two lamps are not averaged.
        var peakIndex = 0
        for i in 0..<(width * height) where max(pixels[i * 4], pixels[i * 4 + 1], pixels[i * 4 + 2]) >= best { peakIndex = i; break }
        let peakX = peakIndex % width, peakY = peakIndex / width
        let reach = max(3, Int((0.04 * Double(max(width, height))).rounded()))
        var sumX = 0.0, sumY = 0.0, sumW = 0.0
        for y in max(0, peakY - reach)...min(height - 1, peakY + reach) {
            for x in max(0, peakX - reach)...min(width - 1, peakX + reach) {
                let i = (y * width + x) * 4
                let level = max(pixels[i], pixels[i + 1], pixels[i + 2])
                if level >= best * 0.9 {
                    sumX += (Double(x) + 0.5) * Double(level)
                    sumY += (Double(y) + 0.5) * Double(level)
                    sumW += Double(level)
                }
            }
        }
        guard sumW > 0 else { return nil }
        // Row 0 of the bitmap is the top of the picture.
        return CGPoint(x: min(max(sumX / sumW / Double(width), 0), 1), y: min(max(sumY / sumW / Double(height), 0), 1))
    }

    /// The strongest colour of a small patch (about 3 % of the short side across) round a point in 0…1, origin top
    /// left: the light's own colour and brightness. Values above 1 (HDR) are kept.
    static func lightColor(in image: CIImage, canvas: CGRect, at unit: CGPoint) -> (r: Double, g: Double, b: Double) {
        let short = Double(min(canvas.width, canvas.height))
        let radius = max(1.5, short * 0.015)
        let x = Double(canvas.minX) + Double(unit.x) * Double(canvas.width)
        let y = Double(canvas.maxY) - Double(unit.y) * Double(canvas.height)
        let patch = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2).intersection(canvas)
        guard !patch.isNull, patch.width >= 1, patch.height >= 1 else { return (0, 0, 0) }
        let maximum = image.cropped(to: patch).applyingFilter("CIAreaMaximum", parameters: [kCIInputExtentKey: CIVector(cgRect: patch)])
        var pixel = [Float](repeating: 0, count: 4)
        context.render(maximum, toBitmap: &pixel, rowBytes: 16, bounds: maximum.extent.integral,
                       format: .RGBAf, colorSpace: nil)
        func clean(_ v: Float) -> Double { v.isFinite ? Double(max(v, 0)) : 0 }
        return (clean(pixel[0]), clean(pixel[1]), clean(pixel[2]))
    }

    private static let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
}

/// Deterministic random numbers (SplitMix64): the same seed gives the same sequence on every device and build.
struct CameraLightRandom {
    private var state: UInt64
    init(seed: Int) { state = UInt64(bitPattern: Int64(seed)) }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// 0..<1
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    mutating func range(_ low: Double, _ high: Double) -> Double { low + (high - low) * unit() }
}

/// The picture reduced to a working copy (short side at most `workingShortSide`), with its corner at the origin,
/// and the way back to the canvas.
struct CameraLightWorkspace {
    static let workingShortSide = CameraLightStreak.workingShortSide

    let canvas: CGRect
    let scale: Double
    let frame: CGRect
    let picture: CIImage
    var short: Double { Double(min(frame.width, frame.height)) }

    init?(_ image: CIImage, canvas: CGRect) {
        guard !canvas.isInfinite, !canvas.isNull, canvas.width > 1, canvas.height > 1 else { return nil }
        self.canvas = canvas
        let shortSide = Double(min(canvas.width, canvas.height))
        scale = min(1, Self.workingShortSide / shortSide)
        let cropped = image.cropped(to: canvas)
        let small = scale < 1
            ? cropped.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale])
                .transformed(by: CGAffineTransform(translationX: -canvas.minX * scale, y: -canvas.minY * scale))
            : cropped.transformed(by: CGAffineTransform(translationX: -canvas.minX, y: -canvas.minY))
        frame = CGRect(x: 0, y: 0, width: (Double(canvas.width) * scale).rounded(.down),
                       height: (Double(canvas.height) * scale).rounded(.down))
        guard frame.width >= 1, frame.height >= 1 else { return nil }
        picture = small.cropped(to: frame)
    }

    /// A point in 0…1 (origin top left) as a position in the working copy (origin bottom left, pixels).
    func point(_ unit: CGPoint) -> CGPoint {
        CGPoint(x: Double(unit.x) * Double(frame.width), y: (1 - Double(unit.y)) * Double(frame.height))
    }

    /// A layer built on the working frame, brought back over the canvas.
    func toCanvas(_ layer: CIImage) -> CIImage {
        layer.cropped(to: frame)
            .transformed(by: CGAffineTransform(scaleX: 1 / scale, y: 1 / scale).concatenating(CGAffineTransform(translationX: canvas.minX, y: canvas.minY)))
            .cropped(to: canvas)
    }

    func black(_ rect: CGRect? = nil) -> CIImage {
        CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: rect ?? frame)
    }

    /// The brightest channel's lights of the working copy: `smoothstep(low, high, max)` squared, colour kept.
    func lights(low: Double, high: Double) -> CIImage? {
        CameraLightKernels.lights?.apply(extent: frame, arguments: [picture, low, high])
    }
}

enum CameraLightKernels {
    static let lights = try? CIColorKernel(source: """
    kernel vec4 bokkiLightLights(__sample s, float low, float high) {
      float m = max(s.r, max(s.g, s.b));
      float k = smoothstep(low, high, m);
      return vec4(max(s.rgb, 0.0) * k * k, 1.0);
    }
    """)

    /// base + light x gain, nothing clipped: HDR highlights of the base stay as they are.
    static let add = try? CIColorKernel(source: """
    kernel vec4 bokkiLightAdd(__sample s, __sample t, float gain) {
      return vec4(s.rgb + max(t.rgb, 0.0) * gain, s.a);
    }
    """)

    /// A light made smaller where much light surrounds it (a lamp stays, a lit wall is eased).
    static let ease = try? CIColorKernel(source: """
    kernel vec4 bokkiLightEase(__sample s, __sample around, float cut, float ease) {
      float m = max(s.r, max(s.g, s.b));
      float b = max(around.r, max(around.g, around.b));
      float keep = m > 0.0001 ? clamp((m - b * cut) / m, 0.0, 1.0) / (1.0 + ease * b) : 0.0;
      return vec4(s.rgb * keep, 1.0);
    }
    """)

    static func over(_ canvas: CGRect, base: CIImage, light: CIImage, gain: Double) -> CIImage {
        add?.apply(extent: canvas, arguments: [base, light, gain]) ?? base
    }

    /// Smooth, tone-compressed light (x / (1 + x) by the brightest channel) so a sum of lights stays finite.
    static let soften = try? CIColorKernel(source: """
    kernel vec4 bokkiLightSoften(__sample s) {
      vec3 l = max(s.rgb, 0.0);
      float m = max(l.r, max(l.g, l.b));
      return vec4(l / (1.0 + m), 1.0);
    }
    """)
}
