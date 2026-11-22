import CoreImage
import CoreVideo
import Foundation

/// LOGFILM1122: the Apple Log curve (Apple Log Profile White Paper, 2023), as numbers and as a Core
/// Image step. Code values are the file's 0...1 after the video range is removed; linear values are
/// scene light with 18% grey at 0.18, in Rec. 2020 primaries.
public enum CameraAppleLog {
    static let r0 = -0.05641088
    static let rt = 0.01
    static let c = 47.28711236
    static let beta = 0.00964052
    static let gamma = 0.08550479
    static let delta = 0.69336945
    /// The code value where the square-root toe meets the log segment.
    static let pt = c * (rt - r0) * (rt - r0)

    /// Scene light of a code value. Never below 0: the curve's small negative toe is sensor noise.
    public static func linear(fromEncoded p: Double) -> Double {
        guard p.isFinite else { return 0 }
        if p >= pt { return max(pow(2, (p - delta) / gamma) - beta, 0) }
        if p >= 0 { return max((p / c).squareRoot() + r0, 0) }
        return 0
    }

    public static func encoded(fromLinear r: Double) -> Double {
        guard r.isFinite else { return 0 }
        if r >= rt { return gamma * log2(r + beta) + delta }
        if r >= r0 { return c * (r - r0) * (r - r0) }
        return 0
    }

    private static let decodeKernel = try? CIColorKernel(source: """
    kernel vec4 appleLogToLinear(__sample s) {
        vec3 p = s.rgb;
        vec3 toe = sqrt(max(p, vec3(0.0)) / 47.28711236) - vec3(0.05641088);
        vec3 log = exp2((p - vec3(0.69336945)) / 0.08550479) - vec3(0.00964052);
        vec3 r = vec3(p.r >= 0.20859 ? log.r : toe.r, p.g >= 0.20859 ? log.g : toe.g, p.b >= 0.20859 ? log.b : toe.b);
        return vec4(max(r, vec3(0.0)), s.a);
    }
    """)

    /// `image` holds Apple Log code values with no colour management (see `codeValues(of:)`). The
    /// result is the same picture as scene light, colour-managed from Rec. 2020 from here on. Nil when
    /// the kernel or the colour space is not available.
    public static func linearImage(fromCodeValues image: CIImage) -> CIImage? {
        guard let decodeKernel, let space = CGColorSpace(name: CGColorSpace.extendedLinearITUR_2020),
              let decoded = decodeKernel.apply(extent: image.extent, arguments: [image]) else { return nil }
        return decoded.matchedToWorkingSpace(from: space)
    }

    /// A frame's code values, read without the buffer's colour tags: Core Image has no Apple Log space,
    /// so a tagged read would take the codes for another curve.
    public static func codeValues(of pixelBuffer: CVPixelBuffer) -> CIImage {
        CIImage(cvPixelBuffer: pixelBuffer, options: [.colorSpace: NSNull()])
    }
}

/// LOGFILM1122: what the film look adds around a LUT on wide-range video.
public struct CameraFilmLookOptions: Equatable, Sendable {
    /// Exposure in stops, applied to scene light before the shoulder.
    public var exposureEV: Float
    /// Highlight shoulder, 0...1 (`CameraFilmRolloff`).
    public var rolloff: Float
    /// Red-orange glow around highlights, 0...1 (`CameraLUTFinish.halation`).
    public var halation: Double
    /// Film grain, 0...1.
    public var grain: Double

    public init(exposureEV: Float = 0, rolloff: Float = 0.5, halation: Double = 0, grain: Double = 0) {
        self.exposureEV = exposureEV.isFinite ? min(max(exposureEV, -8), 8) : 0
        self.rolloff = CameraFilmRolloff.clampedStrength(rolloff)
        self.halation = halation.isFinite ? min(max(halation, 0), 1) : 0
        self.grain = grain.isFinite ? min(max(grain, 0), 1) : 0
    }

    public static let standard = CameraFilmLookOptions()

    /// The same look with the parts that read neighbouring pixels or add noise removed, for a
    /// viewfinder under load. The shoulder and the exposure stay: they decide how bright the picture is.
    public func reduced(keepsHalation: Bool, keepsGrain: Bool) -> CameraFilmLookOptions {
        CameraFilmLookOptions(
            exposureEV: exposureEV, rolloff: rolloff, halation: keepsHalation ? halation : 0, grain: keepsGrain ? grain : 0)
    }
}

/// Where a developed frame is going.
public enum CameraFilmLookOutput: String, CaseIterable, Codable, Sendable {
    case rec709, displayP3

    public var colorSpace: CGColorSpace {
        switch self {
        case .rec709: CGColorSpace(name: CGColorSpace.itur_709) ?? CGColorSpaceCreateDeviceRGB()
        case .displayP3: CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        }
    }
}

/// LOGFILM1122: Apple Log → scene light → shoulder → look → halation and grain. Every step works on
/// Core Image's extended linear values, so nothing is quantised or clipped before the frame is
/// written out in `CameraFilmLookOutput.colorSpace`.
public enum CameraLogFilmLook {
    /// The part before the LUT: scene light with the exposure and the highlight shoulder.
    public static func sceneImage(fromAppleLogCodeValues image: CIImage, options: CameraFilmLookOptions = .standard) -> CIImage? {
        guard let linear = CameraAppleLog.linearImage(fromCodeValues: image) else { return nil }
        let exposed = options.exposureEV == 0
            ? linear : linear.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: options.exposureEV])
        return CameraFilmRolloff.apply(to: exposed, strength: options.rolloff)
    }

    /// The part after the LUT. `frameIndex` moves the grain from frame to frame.
    public static func finished(_ image: CIImage, canvas: CGRect, options: CameraFilmLookOptions, frameIndex: Int = 0) -> CIImage {
        var output = image
        if options.halation > 0 {
            output = CameraLUTFinish(halation: options.halation).apply(to: output, canvas: canvas, amount: 1)
        }
        if options.grain > 0 { output = grain(over: output, canvas: canvas, strength: options.grain, frameIndex: frameIndex) }
        return output
    }

    /// The whole chain. `look` is the LUT step (for example `CameraLUTRenderer.filteredImage`); the
    /// default leaves the developed picture as it is.
    public static func developed(
        fromAppleLogCodeValues image: CIImage, options: CameraFilmLookOptions = .standard, frameIndex: Int = 0,
        look: (CIImage) -> CIImage = { $0 }
    ) -> CIImage? {
        guard let scene = sceneImage(fromAppleLogCodeValues: image, options: options) else { return nil }
        return finished(look(scene), canvas: image.extent, options: options, frameIndex: frameIndex)
    }

    private static let grainKernel = try? CIColorKernel(source: """
    kernel vec4 filmGrain(__sample s, __sample n, float strength) {
        // Strongest in the mid-tones, none in black or at white, as silver grain is.
        float luma = clamp(dot(s.rgb, vec3(0.2126, 0.7152, 0.0722)), 0.0, 1.0);
        float weight = 4.0 * luma * (1.0 - luma);
        return vec4(s.rgb + vec3((n.r - 0.5) * strength * weight), s.a);
    }
    """)

    /// Monochrome noise about a 900th of the short side wide, so a preview and a 4K frame look alike.
    private static func grain(over image: CIImage, canvas: CGRect, strength: Double, frameIndex: Int) -> CIImage {
        guard let grainKernel, let noise = CIFilter(name: "CIRandomGenerator")?.outputImage,
              !canvas.isInfinite, canvas.width > 1, canvas.height > 1 else { return image }
        let size = max(1, Double(min(canvas.width, canvas.height)) / 900)
        let shift = CGFloat((frameIndex &* 7919) % 4096)
        let field = noise
            .transformed(by: CGAffineTransform(translationX: shift, y: shift * 0.37))
            .transformed(by: CGAffineTransform(scaleX: size, y: size))
            .cropped(to: canvas)
        return grainKernel.apply(extent: image.extent, arguments: [image, field, Float(strength * 0.12)]) ?? image
    }
}
