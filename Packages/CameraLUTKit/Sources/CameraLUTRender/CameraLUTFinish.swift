import CoreGraphics
import CoreImage
import Foundation

/// LUTFORM1101 (user: "add formulas to the LUTs where needed"): the parts of a look a 3D cube cannot
/// carry because they depend on where a pixel sits — vignetting, highlight bloom, film halation and
/// a printed-paper texture. Applied right after the cube in `CameraLUTRenderer.filteredImage`, so
/// preview, photo, video and menu thumbnails share them. Sizes are fractions of the picture's short
/// side, so a 1080-pixel preview and a 4K file look the same. No grain: a fixed noise pattern reads
/// as dirt on the lens in video.
public struct CameraLUTFinish: Equatable, Sendable {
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

    public init(vignette: Double = 0, bloom: Double = 0, halation: Double = 0, paper: Double = 0, stylize: CameraLUTStylize? = nil) {
        self.vignette = vignette
        self.bloom = bloom
        self.halation = halation
        self.paper = paper
        self.stylize = stylize
    }

    public var isEmpty: Bool { vignette <= 0 && bloom <= 0 && halation <= 0 && paper <= 0 && stylize == nil }

    /// The finish of a bundled look, keyed by its cube identifier (`shotguide-<file>`).
    public static func finish(forIdentifier identifier: String) -> CameraLUTFinish? {
        table[identifier]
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
        "shotguide-hong_kong_street": CameraLUTFinish(bloom: 0.25),                           // Tokyo
        "shotguide-hong_kong_90s": CameraLUTFinish(vignette: 0.20, bloom: 0.15, halation: 0.30), // Hanoi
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
        "shotguide-cape_town_steps": CameraLUTFinish(stylize: .colourSteps),                  // Cape Town
        "shotguide-new_york_pop": CameraLUTFinish(stylize: .pop),                             // New York
        // Cinematic
        "shotguide-kyoto_film": CameraLUTFinish(halation: 0.35),                              // Kyoto
    ]

    /// Applies the finish scaled by the look's intensity. `canvas` is the picture's frame; an
    /// unbounded canvas (clamped source) skips the finish rather than guessing a centre.
    public func apply(to image: CIImage, canvas: CGRect, amount: Double) -> CIImage {
        guard !isEmpty, amount > 0, !canvas.isInfinite, !canvas.isNull,
              canvas.width > 1, canvas.height > 1 else { return image }
        let short = Double(min(canvas.width, canvas.height))
        var output = stylize?.apply(to: image, canvas: canvas, amount: amount) ?? image
        if halation > 0 { output = Self.halation(output, canvas: canvas, short: short, strength: halation * amount) }
        if bloom > 0 { output = Self.bloom(output, canvas: canvas, short: short, strength: bloom * amount) }
        if paper > 0 { output = Self.paper(output, canvas: canvas, short: short, strength: paper * amount) }
        if vignette > 0 { output = Self.vignette(output, canvas: canvas, strength: vignette * amount) }
        return output.cropped(to: canvas)
    }

    /// Highlights above ~0.75 blurred and tinted red-orange, added back (film halation).
    private static func halation(_ image: CIImage, canvas: CGRect, short: Double, strength: Double) -> CIImage {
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
        // Linear dodge adds the light and keeps the picture's alpha at 1 (plain addition doubled it).
        return glow.applyingFilter("CILinearDodgeBlendMode", parameters: [kCIInputBackgroundImageKey: image])
    }

    /// A soft glow from bright areas: blurred highlights screened over the picture.
    private static func bloom(_ image: CIImage, canvas: CGRect, short: Double, strength: Double) -> CIImage {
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
        return glow.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: image])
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
