import CoreGraphics
import CoreImage
import Foundation

/// LUTFORM1101 (user: "add formulas to the LUTs where needed"): the parts of a look a 3D cube cannot
/// carry because they depend on where a pixel sits — vignetting, highlight bloom, film halation and
/// a printed-paper texture. Applied right after the cube in `CameraLUTRenderer.filteredImage`, so
/// preview, photo, video and menu thumbnails share them. Sizes are fractions of the picture's short
/// side, so a 1080-pixel preview and a 4K file look the same. No grain: a fixed noise pattern reads
/// as dirt on the lens in video.
public struct CameraLUTFinish: Equatable, Sendable, Codable {
    /// Darkening toward the corners, 0…1.
    public var vignette: Double = 0
    /// Soft glow spread from bright areas, 0…1.
    public var bloom: Double = 0
    /// Warm red-orange glow around strong highlights (film halation), 0…1.
    public var halation: Double = 0
    /// Printed-paper fibre texture in light areas, 0…1.
    public var paper: Double = 0
    /// STYLIZE1102: the picture redrawn as a comic or a sketch.
    public var stylize: CameraLUTStylize?
    /// LUTTONE1111: local tone, 0…1. Each pixel is set against the blurred brightness around it: large dark areas open,
    /// large bright ones hold, and the edges between them gain depth. Only on phones that grade per pixel.
    public var localTone: Double = 0

    public init(vignette: Double = 0, bloom: Double = 0, halation: Double = 0, paper: Double = 0, stylize: CameraLUTStylize? = nil,
                localTone: Double = 0) {
        self.vignette = vignette
        self.bloom = bloom
        self.halation = halation
        self.paper = paper
        self.stylize = stylize
        self.localTone = localTone
    }

    private enum CodingKeys: String, CodingKey { case vignette, bloom, halation, paper, stylize, localTone }

    /// A key that is missing reads as its default, so older files stay readable as fields grow.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        vignette = try c.decodeIfPresent(Double.self, forKey: .vignette) ?? 0
        bloom = try c.decodeIfPresent(Double.self, forKey: .bloom) ?? 0
        halation = try c.decodeIfPresent(Double.self, forKey: .halation) ?? 0
        paper = try c.decodeIfPresent(Double.self, forKey: .paper) ?? 0
        stylize = try c.decodeIfPresent(CameraLUTStylize.self, forKey: .stylize)
        localTone = try c.decodeIfPresent(Double.self, forKey: .localTone) ?? 0
    }

    /// CINEMA1122: the finish with its halation scaled by `factor` (0…1), for a picture that also carries
    /// `CameraHalation` so the two do not add up (`CameraHalation.finishHalationFactor`).
    public func softened(halationBy factor: Double) -> CameraLUTFinish {
        var copy = self
        copy.halation = halation * min(max(factor.isFinite ? factor : 1, 0), 1)
        return copy
    }

    public var isEmpty: Bool { vignette <= 0 && bloom <= 0 && halation <= 0 && paper <= 0 && stylize == nil && localTone <= 0 }

    /// The finish of a bundled look, keyed by its cube identifier (`shotguide-<file>`). LUTTONE1111: with high
    /// performance on, a high-performance look (LUTSTEP1111) also gets local tone.
    public static func finish(forIdentifier identifier: String) -> CameraLUTFinish? {
        let base = lock.withLock({ userFinishes[identifier] }) ?? table[identifier]
        guard CameraLUTHighPerformance.isEnabled, base?.stylize == nil,
              CameraLUTRecipe.recipe(forIdentifier: identifier)?.isStepped == true else { return base }
        var toned = base ?? CameraLUTFinish()
        toned.localTone = CameraLUTHighPerformance.localTone
        return toned
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var userFinishes: [String: CameraLUTFinish] = [:]

    /// Installs the finish the device stored for a custom or imported look (the same looks `CameraLUTRecipe.setUserRecipe`
    /// takes); nil removes it. A bundled look is left alone. It follows the same paths as a bundled finish, local tone
    /// and high performance included. Its style is cut to the safe ranges.
    public static func setUserFinish(_ finish: CameraLUTFinish?, forIdentifier identifier: String) {
        guard CameraLUTRecipe.isUserEditable(identifier) else { return }
        var installed = finish
        installed?.stylize = finish?.stylize?.sanitized
        lock.withLock { userFinishes[identifier] = installed }
    }

    static let table: [String: CameraLUTFinish] = [
        // Warm, golden and film
        "shotguide-golden_years_film": CameraLUTFinish(vignette: 0.30, halation: 0.30),       // Rome
        "shotguide-pirate_gold": CameraLUTFinish(vignette: 0.25, halation: 0.15),             // Paris
        "shotguide-faded_memories": CameraLUTFinish(vignette: 0.30, bloom: 0.10),             // Havana
        "shotguide-barcelona_kodachrome": CameraLUTFinish(vignette: 0.25),                    // Barcelona
        // Cinematic and night
        "shotguide-hero_cinema": CameraLUTFinish(vignette: 0.25, bloom: 0.10),                // Los Angeles
        "shotguide-miami_neon": CameraLUTFinish(vignette: 0.25, bloom: 0.8, halation: 0.5),   // Miami
        "shotguide-prague_dusk": CameraLUTFinish(vignette: 0.30, bloom: 0.10),                // Prague
        "shotguide-singapore_neon": CameraLUTFinish(vignette: 0.20, bloom: 0.30),             // Singapore
        "shotguide-tokyo_street": CameraLUTFinish(bloom: 0.25),                           // Tokyo
        "shotguide-hanoi_90s": CameraLUTFinish(vignette: 0.20, bloom: 0.15, halation: 0.30), // Hanoi
        "shotguide-dubai_cyber": CameraLUTFinish(vignette: 0.20, bloom: 0.35),                // Dubai
        // Clean and bright
        "shotguide-santorini_airy": CameraLUTFinish(bloom: 0.25),                             // Santorini
        // Cool
        "shotguide-stockholm_night": CameraLUTFinish(vignette: 0.25, bloom: 0.15),            // Stockholm
        // Monochrome
        "shotguide-istanbul_sepia": CameraLUTFinish(vignette: 0.40),                          // Istanbul
        "shotguide-reykjavik_mono": CameraLUTFinish(vignette: 0.30),                          // Reykjavik
        // Art
        "shotguide-sydney_print": CameraLUTFinish(paper: 0.60),                               // Sydney
        "shotguide-brussels_comic": CameraLUTFinish(stylize: .comic),                         // Brussels
        "shotguide-florence_sketch": CameraLUTFinish(paper: 0.45, stylize: .sketch),          // Florence
        "shotguide-mumbai_watercolor": CameraLUTFinish(paper: 0.35, stylize: .watercolor),    // Mumbai
        "shotguide-rio_animation": CameraLUTFinish(stylize: .animation),                      // Rio
        "shotguide-mexico_city_oil": CameraLUTFinish(stylize: .oil),                          // Mexico City
        "shotguide-montreal_game": CameraLUTFinish(vignette: 0.15, stylize: .game),           // Montreal
        "shotguide-porto_film": CameraLUTFinish(vignette: 0.25, bloom: 0.15, halation: 0.85, stylize: .film), // Porto
        "shotguide-manila_digicam": CameraLUTFinish(stylize: .digicam),                       // Manila
        "shotguide-naples_print": CameraLUTFinish(vignette: 0.20, stylize: .oldPrint),        // Naples (PRINT1111)
        "shotguide-cape_town_steps": CameraLUTFinish(stylize: .colourSteps),                  // Cape Town
        "shotguide-new_york_pop": CameraLUTFinish(stylize: .pop),                             // New York
        // Cinematic
        "shotguide-kyoto_film": CameraLUTFinish(halation: 0.35),                              // Kyoto
        // Korean 10 (비야 브리지 20261208-2114): 위치에 따라 달라지는 부분만. 그레인은 넣지 않는다(영상에서 얼룩으로 읽힘).
        "shotguide-mokpo_moonlit": CameraLUTFinish(vignette: 0.28, bloom: 0.18),              // Mokpo — 밤, 가로등 번짐
        "shotguide-chuncheon_calm": CameraLUTFinish(bloom: 0.08),                             // Chuncheon — 맑은 공기
        "shotguide-gyeongju_film": CameraLUTFinish(vignette: 0.06, bloom: 0.10, halation: 0.40), // Gyeongju — 필름
        "shotguide-jeonju_table": CameraLUTFinish(bloom: 0.05),                               // Jeonju — 접시 광택만
        "shotguide-gangneung_airy": CameraLUTFinish(bloom: 0.12),                             // Gangneung — 화사함
        "shotguide-geoje_warmth": CameraLUTFinish(bloom: 0.10),                               // Geoje — 여행 낮
        "shotguide-yeosu_youth": CameraLUTFinish(bloom: 0.08, halation: 0.25),                // Yeosu — 청춘영화
        "shotguide-suncheon_sunset": CameraLUTFinish(bloom: 0.15, halation: 0.15),            // Suncheon — 낮은 해
        "shotguide-pohang_dawn": CameraLUTFinish(vignette: 0.10, bloom: 0.12),                // Pohang — 안개
        "shotguide-gunsan_vintage": CameraLUTFinish(vignette: 0.30, halation: 0.15),          // Gunsan — 오래된 골목
    ]

    /// Applies the finish scaled by the look's intensity. `canvas` is the picture's frame; an
    /// unbounded canvas (clamped source) skips the finish rather than guessing a centre.
    public func apply(to image: CIImage, canvas: CGRect, amount: Double) -> CIImage {
        guard !isEmpty, amount > 0, !canvas.isInfinite, !canvas.isNull,
              canvas.width > 1, canvas.height > 1 else { return image }
        let short = Double(min(canvas.width, canvas.height))
        var output = stylize?.apply(to: image, canvas: canvas, amount: amount) ?? image
        // LUTTONE1111: the glows are taken from the picture before local tone, as the live shader takes them.
        var glowBase = output
        if localTone > 0 { output = Self.localTone(output, canvas: canvas, short: short, strength: localTone * amount) }
        if halation > 0 {
            // Linear dodge adds the light and keeps the picture's alpha at 1 (plain addition doubled it).
            let glow = Self.halationGlow(glowBase, canvas: canvas, short: short, strength: halation * amount)
            output = Self.addGlow(glow, over: output)
            glowBase = glow.applyingFilter("CILinearDodgeBlendMode", parameters: [kCIInputBackgroundImageKey: glowBase])
        }
        if bloom > 0 {
            let glow = Self.bloomGlow(glowBase, canvas: canvas, short: short, strength: bloom * amount)
            output = Self.screenGlow(glow, over: output)
        }
        if paper > 0 { output = Self.paper(output, canvas: canvas, short: short, strength: paper * amount) }
        if vignette > 0 { output = Self.vignette(output, canvas: canvas, strength: vignette * amount) }
        return output.cropped(to: canvas)
    }

    /// HDRGLOW1117: the glows meet an HDR picture without clipping it. Core Image's blend modes cut the picture at 1;
    /// these two keep what is above 1. Inside 0...1 they are the same sums (add, and screen a + b - ab).
    /// Negatives stay below the glow (LIVECOLOR1105). The live shader's `liveLUTLight` does the same sums.
    private static let addGlowKernel = try? CIColorKernel(source: """
    kernel vec4 bokkiAddGlow(__sample s, __sample g) {
      return vec4(max(s.rgb, 0.0) + g.rgb, s.a);
    }
    """)

    private static let screenGlowKernel = try? CIColorKernel(source: """
    kernel vec4 bokkiScreenGlow(__sample s, __sample g) {
      vec3 low = clamp(s.rgb, 0.0, 1.0);
      return vec4(low + g.rgb - low * g.rgb + max(s.rgb - 1.0, 0.0), s.a);
    }
    """)

    private static func addGlow(_ glow: CIImage, over image: CIImage) -> CIImage {
        guard let kernel = addGlowKernel,
              let out = kernel.apply(extent: image.extent, arguments: [image, glow]) else {
            return glow.applyingFilter("CILinearDodgeBlendMode", parameters: [kCIInputBackgroundImageKey: image])
        }
        return out
    }

    private static func screenGlow(_ glow: CIImage, over image: CIImage) -> CIImage {
        guard let kernel = screenGlowKernel,
              let out = kernel.apply(extent: image.extent, arguments: [image, glow]) else {
            return glow.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: image])
        }
        return out
    }

    /// LUTTONE1111: the brightness around each pixel, blurred at 3 % of the short side, sets the pixel's gain: the local
    /// mean is pulled toward mid grey (compression) and the pixel's distance from it is widened (detail). The gain is
    /// held to 0.6…2 so a lamp in a dark room cannot blow out.
    public static let localToneSigmaFraction = 0.03

    private static let localToneKernel = try? CIColorKernel(source: """
    kernel vec4 bokkiLocalTone(__sample s, __sample b, float strength) {
      vec3 w = vec3(0.2126, 0.7152, 0.0722);
      float y = max(dot(s.rgb, w), 0.0001);
      float yb = max(dot(b.rgb, w), 0.0001);
      float target = 0.18 * pow(yb / 0.18, 1.0 - 0.25 * strength) * pow(y / yb, 1.0 + 0.4 * strength);
      return vec4(s.rgb * clamp(target / y, 0.6, 2.0), s.a);
    }
    """)

    private static func localTone(_ image: CIImage, canvas: CGRect, short: Double, strength: Double) -> CIImage {
        guard let kernel = localToneKernel else { return image }
        let blurred = image.cropped(to: canvas).clampedToExtent()
            .applyingGaussianBlur(sigma: short * localToneSigmaFraction)
            .cropped(to: canvas)
        return kernel.apply(extent: canvas, arguments: [image.cropped(to: canvas), blurred, strength]) ?? image
    }

    /// Highlights above ~0.75 blurred and tinted red-orange (film halation), added back by the caller.
    private static func halationGlow(_ image: CIImage, canvas: CGRect, short: Double, strength: Double) -> CIImage {
        let highlights = image.cropped(to: canvas).applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 1.6, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 0.55, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0.25, w: 0),
            "inputBiasVector": CIVector(x: -0.95, y: -0.33, z: -0.15, w: 0)
        ]).applyingFilter("CIColorClamp")
        let glow = highlights.clampedToExtent()
            .applyingGaussianBlur(sigma: short * 0.008)
            .cropped(to: canvas)
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: strength, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: strength, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: strength, w: 0)
            ])
        return glow
    }

    /// A soft glow from bright areas: blurred highlights, screened over the picture by the caller.
    private static func bloomGlow(_ image: CIImage, canvas: CGRect, short: Double, strength: Double) -> CIImage {
        let bright = image.cropped(to: canvas).applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 1.8, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 1.8, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 1.8, w: 0),
            "inputBiasVector": CIVector(x: -1.0, y: -1.0, z: -1.0, w: 0)
        ]).applyingFilter("CIColorClamp")
        let glow = bright.clampedToExtent()
            .applyingGaussianBlur(sigma: short * 0.02)
            .cropped(to: canvas)
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: strength, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: strength, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: strength, w: 0)
            ])
        return glow
    }

    /// Fibre texture: fixed noise (a sheet of paper does not move), softened, scaled to the picture,
    /// darkening light areas a little more than dark ink.
    private static func paper(_ image: CIImage, canvas: CGRect, short: Double, strength: Double) -> CIImage {
        let scale = max(1.0, short / 900)
        let noise = CIFilter(name: "CIRandomGenerator")?.outputImage ?? CIImage(color: .gray)
        // The generator's output is premultiplied by a random alpha; its alpha is itself uniform
        // noise, so that channel is used (colour matrices unpremultiply and would blow up RGB).
        let fibre = noise
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)
            ])
            .applyingGaussianBlur(sigma: 0.6)
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale)
                .concatenating(CGAffineTransform(translationX: canvas.minX, y: canvas.minY)))
            .cropped(to: canvas)
        // Multiply by (1 − strength·0.07·noise): up to ~4% darker specks on the paper.
        let multiplier = fibre.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: -0.07 * strength, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: -0.07 * strength, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: -0.07 * strength, w: 0),
            "inputBiasVector": CIVector(x: 1, y: 1, z: 1, w: 0)
        ])
        return image.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: multiplier])
    }

    private static func vignette(_ image: CIImage, canvas: CGRect, strength: Double) -> CIImage {
        let radius = Double(hypot(canvas.width, canvas.height)) * 0.5
        return image.applyingFilter("CIVignetteEffect", parameters: [
            kCIInputCenterKey: CIVector(x: canvas.midX, y: canvas.midY),
            kCIInputRadiusKey: radius * 0.95,
            kCIInputIntensityKey: strength * 0.9,
            "inputFalloff": 0.6
        ])
    }
}
