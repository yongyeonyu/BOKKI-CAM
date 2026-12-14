import CoreImage
import Foundation
import os
import simd

/// LUTRECIPE1102 (user: go past what a lookup table can do): a look's colour decisions as a formula,
/// computed per pixel in OKLab, before the look's cube. No table sits between the pixel and the formula,
/// so a narrow colour range keeps a clean edge and colours outside the cube's sRGB domain are still seen
/// as what they are. Bundled looks are tuned here and shipped; only `custom` and imported looks can be
/// changed on the device.
/// How a frame reads a look's formula. `.required` bakes on the caller's thread; `.whenReady` computes per pixel
/// until a background bake lands, so a viewfinder frame never waits.
public enum CameraLUTRecipeTable: Sendable { case off, whenReady, required }

public struct CameraLUTRecipe: Codable, Hashable, Sendable {
    /// One colour range and what happens to it. Hues are OKLCh degrees.
    public struct Band: Codable, Hashable, Sendable {
        public var hue: Double
        /// Half width of the fully selected range, in degrees.
        public var full: Double
        /// Half width where the selection has faded out, in degrees.
        public var fade: Double
        /// Chroma where the selection starts and where it is complete; near-greys have no reliable hue.
        public var chromaLow: Double = 0.02
        public var chromaHigh: Double = 0.05
        /// OKLab lightness range, with a soft edge of ±0.08.
        public var lightnessLow: Double = -1
        public var lightnessHigh: Double = 2
        /// Degrees added to the hue.
        public var hueShift: Double = 0
        /// Chroma multiplier: 0 removes the colour, above 1 emphasizes it.
        public var chroma: Double = 1
        /// Added to OKLab lightness.
        public var lightness: Double = 0
        /// Chroma where the selection starts to fade out again, over 0.03.
        public var chromaCeiling: Double = 10

        private enum CodingKeys: String, CodingKey {
            case hue, full, fade, chromaLow, chromaHigh, lightnessLow, lightnessHigh, hueShift, chroma, lightness, chromaCeiling
        }

        /// A field a later version adds must not make saved recipes unreadable.
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            hue = try c.decode(Double.self, forKey: .hue)
            full = try c.decode(Double.self, forKey: .full)
            fade = try c.decode(Double.self, forKey: .fade)
            chromaLow = try c.decodeIfPresent(Double.self, forKey: .chromaLow) ?? 0.02
            chromaHigh = try c.decodeIfPresent(Double.self, forKey: .chromaHigh) ?? 0.05
            lightnessLow = try c.decodeIfPresent(Double.self, forKey: .lightnessLow) ?? -1
            lightnessHigh = try c.decodeIfPresent(Double.self, forKey: .lightnessHigh) ?? 2
            hueShift = try c.decodeIfPresent(Double.self, forKey: .hueShift) ?? 0
            chroma = try c.decodeIfPresent(Double.self, forKey: .chroma) ?? 1
            lightness = try c.decodeIfPresent(Double.self, forKey: .lightness) ?? 0
            chromaCeiling = try c.decodeIfPresent(Double.self, forKey: .chromaCeiling) ?? 10
        }

        public init(hue: Double, full: Double, fade: Double, chromaLow: Double = 0.02, chromaHigh: Double = 0.05,
                    lightnessLow: Double = -1, lightnessHigh: Double = 2, hueShift: Double = 0, chroma: Double = 1,
                    lightness: Double = 0, chromaCeiling: Double = 10) {
            self.hue = hue
            self.full = full
            self.fade = fade
            self.chromaLow = chromaLow
            self.chromaHigh = chromaHigh
            self.lightnessLow = lightnessLow
            self.lightnessHigh = lightnessHigh
            self.hueShift = hueShift
            self.chroma = chroma
            self.lightness = lightness
            self.chromaCeiling = chromaCeiling
        }
    }

    public static let maximumBands = 6

    public var bands: [Band] = []
    /// Chroma multiplier for everything no band selects: 0 keeps only the bands' colours.
    public var baseChroma: Double = 1
    /// Added to OKLab a (green to red) and b (blue to yellow).
    public var tint: Double = 0
    public var warmth: Double = 0
    /// More warmth (+) or coolness (−) by brightness, so shadows and highlights can split.
    public var shadowWarmth: Double = 0
    public var highlightWarmth: Double = 0
    /// S-curve around mid lightness, −0.5…0.5.
    public var contrast: Double = 0
    /// Lifts (+) or sinks (−) the dark and the light end.
    public var shadows: Double = 0
    public var highlights: Double = 0
    /// FORMULA1102: more green (−) or red (+) by brightness; with the warmths above, shadows and highlights
    /// can take any hue, which makes a gradient map out of a grey picture.
    public var shadowTint: Double = 0
    public var highlightTint: Double = 0
    /// Degrees of hue turn at the dark end, the opposite at the light end, so one colour changes with its light.
    public var lightnessTwist: Double = 0
    /// Degrees of hue turn per unit of chroma: muted colours stay, vivid ones leave.
    public var chromaTwist: Double = 0
    /// Hues gather at this many equally spaced points, the first at `attractorHue`. Strength 1 collapses
    /// the hues next to each point onto it, and no hue ever jumps past its neighbour.
    public var attractors: Double = 0
    public var attractorHue: Double = 0
    public var attractorStrength: Double = 0
    /// Darkens a colour by its chroma, as dyes do in film: the more colour, the less light.
    public var chromaDensity: Double = 0
    /// Turns the picture's lightness over, leaving its colours where they are and sparing what the bands select.
    /// The tone at 1 − flip becomes white and black stays black below it, so a partial flip is not a mix toward grey.
    public var lightnessFlip: Double = 0
    /// LUTSTEP1111 (user: colours a table cannot make — a few hue steps kept, the rest taken out, tones pushed to white
    /// and black, a part of the spectrum turned over or folded onto itself). These run on high-performance phones only.
    /// Hues rounded to this many equal steps, the first centred at `hueStepOffset` degrees. 0 is off.
    public var hueSteps: Double = 0
    public var hueStepOffset: Double = 0
    /// Which steps keep their colour, one bit per step from `hueStepOffset` on. 0 keeps all.
    public var hueStepMask: Int = 0
    /// Chroma multiplier for a step the mask leaves out: 0 is grey.
    public var droppedChroma: Double = 1
    /// How hard a rounding is, 0…1: 1 jumps between steps, 0 blends across the whole step.
    public var stepSharpness: Double = 0.7
    /// Lightness rounded to this many levels from black to white (2: only black and white). 0 is off.
    public var toneSteps: Double = 0
    /// Where a level in between rounds, −1…1: positive sends it up toward white, negative down toward black.
    public var toneBias: Double = 0
    /// How far lightness moves to its rounded level, 0…1.
    public var toneStepStrength: Double = 0
    /// The levels in between round toward mid grey instead (by `abs(toneBias)`), so grey is what grows.
    public var toneTowardMiddle = false
    /// The part of the spectrum within `foldWidth` degrees of `foldHue` is turned over: mirrored about `foldHue`, or,
    /// with `foldOverlaps`, folded so both halves land on the lower one and overlap. 0 width is off.
    public var foldHue: Double = 0
    public var foldWidth: Double = 0
    public var foldOverlaps = false
    /// How far skin keeps its own colour against everything above, 0…1.
    public var skinProtection: Double = 0
    /// NIGHT1111: exposure in stops, applied to the light before everything else: −1 halves it. The tone terms above
    /// add to lightness and cannot bring the middle of the picture down far; a day turned to night needs this.
    public var exposure: Double = 0
    /// The look is this formula alone: its cube file only names it, and is not applied.
    public var replacesCube = false
    /// CURVE1120 (BOKKI Filter, user): a lightness curve drawn by hand. Up to `curvePoints` values added to OKLab lightness
    /// at 1/8, 2/8 … 7/8 of the way from black to white (each within ±`curveLimit`); black and white stay put, and between
    /// two points the move eases across. Empty or all zero is off. The live per-pixel shader (`shaderParameters`) does not
    /// carry it: a look with a curve is drawn by the Core Image kernel or its table.
    public var toneCurve: [Double] = []
    /// CINEMA1122 (user): the seven cinema techniques saved with the look, non-destructively (nil = none). Not part of the
    /// look's formula: `isIdentity`, the formula's table and its shader ignore it, and it is drawn by
    /// `CameraCinemaStack`/`CameraCinemaProcessor` after the look. Omitted from the JSON when nil, so a recipe
    /// saved before this field reads and writes the same bytes.
    public var cinema: CameraCinemaStack?
    public static let curvePoints = 7
    public static let curveLimit = 0.5

    public init(bands: [Band] = [], baseChroma: Double = 1, tint: Double = 0, warmth: Double = 0,
                shadowWarmth: Double = 0, highlightWarmth: Double = 0, contrast: Double = 0,
                shadows: Double = 0, highlights: Double = 0, shadowTint: Double = 0, highlightTint: Double = 0,
                lightnessTwist: Double = 0, chromaTwist: Double = 0, attractors: Double = 0, attractorHue: Double = 0,
                attractorStrength: Double = 0, chromaDensity: Double = 0,
                lightnessFlip: Double = 0, skinProtection: Double = 0, replacesCube: Bool = false, exposure: Double = 0) {
        self.bands = bands
        self.baseChroma = baseChroma
        self.tint = tint
        self.warmth = warmth
        self.shadowWarmth = shadowWarmth
        self.highlightWarmth = highlightWarmth
        self.contrast = contrast
        self.shadows = shadows
        self.highlights = highlights
        self.shadowTint = shadowTint
        self.highlightTint = highlightTint
        self.lightnessTwist = lightnessTwist
        self.chromaTwist = chromaTwist
        self.attractors = attractors
        self.attractorHue = attractorHue
        self.attractorStrength = attractorStrength
        self.chromaDensity = chromaDensity
        self.lightnessFlip = lightnessFlip
        self.skinProtection = skinProtection
        self.replacesCube = replacesCube
        self.exposure = exposure
    }

    /// LUTSTEP1111: a look built on the step and fold terms.
    public init(stepped base: CameraLUTRecipe, hueSteps: Double = 0, hueStepOffset: Double = 0, hueStepMask: Int = 0,
                droppedChroma: Double = 1, stepSharpness: Double = 0.7, toneSteps: Double = 0, toneBias: Double = 0,
                toneStepStrength: Double = 0, toneTowardMiddle: Bool = false, foldHue: Double = 0, foldWidth: Double = 0,
                foldOverlaps: Bool = false) {
        self = base
        self.hueSteps = hueSteps
        self.hueStepOffset = hueStepOffset
        self.hueStepMask = hueStepMask
        self.droppedChroma = droppedChroma
        self.stepSharpness = stepSharpness
        self.toneSteps = toneSteps
        self.toneBias = toneBias
        self.toneStepStrength = toneStepStrength
        self.toneTowardMiddle = toneTowardMiddle
        self.foldHue = foldHue
        self.foldWidth = foldWidth
        self.foldOverlaps = foldOverlaps
    }

    private enum CodingKeys: String, CodingKey {
        case bands, baseChroma, tint, warmth, shadowWarmth, highlightWarmth, contrast, shadows, highlights, skinProtection, replacesCube
        case shadowTint, highlightTint, lightnessTwist, chromaTwist, attractors, attractorHue, attractorStrength, chromaDensity, lightnessFlip
        case hueSteps, hueStepOffset, hueStepMask, droppedChroma, stepSharpness, toneSteps, toneBias, toneStepStrength
        case toneTowardMiddle, foldHue, foldWidth, foldOverlaps, exposure, toneCurve, cinema
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bands = try c.decodeIfPresent([Band].self, forKey: .bands) ?? []
        baseChroma = try c.decodeIfPresent(Double.self, forKey: .baseChroma) ?? 1
        tint = try c.decodeIfPresent(Double.self, forKey: .tint) ?? 0
        warmth = try c.decodeIfPresent(Double.self, forKey: .warmth) ?? 0
        shadowWarmth = try c.decodeIfPresent(Double.self, forKey: .shadowWarmth) ?? 0
        highlightWarmth = try c.decodeIfPresent(Double.self, forKey: .highlightWarmth) ?? 0
        contrast = try c.decodeIfPresent(Double.self, forKey: .contrast) ?? 0
        shadows = try c.decodeIfPresent(Double.self, forKey: .shadows) ?? 0
        highlights = try c.decodeIfPresent(Double.self, forKey: .highlights) ?? 0
        shadowTint = try c.decodeIfPresent(Double.self, forKey: .shadowTint) ?? 0
        highlightTint = try c.decodeIfPresent(Double.self, forKey: .highlightTint) ?? 0
        lightnessTwist = try c.decodeIfPresent(Double.self, forKey: .lightnessTwist) ?? 0
        chromaTwist = try c.decodeIfPresent(Double.self, forKey: .chromaTwist) ?? 0
        attractors = try c.decodeIfPresent(Double.self, forKey: .attractors) ?? 0
        attractorHue = try c.decodeIfPresent(Double.self, forKey: .attractorHue) ?? 0
        attractorStrength = try c.decodeIfPresent(Double.self, forKey: .attractorStrength) ?? 0
        chromaDensity = try c.decodeIfPresent(Double.self, forKey: .chromaDensity) ?? 0
        lightnessFlip = try c.decodeIfPresent(Double.self, forKey: .lightnessFlip) ?? 0
        skinProtection = try c.decodeIfPresent(Double.self, forKey: .skinProtection) ?? 0
        replacesCube = try c.decodeIfPresent(Bool.self, forKey: .replacesCube) ?? false
        hueSteps = try c.decodeIfPresent(Double.self, forKey: .hueSteps) ?? 0
        hueStepOffset = try c.decodeIfPresent(Double.self, forKey: .hueStepOffset) ?? 0
        hueStepMask = try c.decodeIfPresent(Int.self, forKey: .hueStepMask) ?? 0
        droppedChroma = try c.decodeIfPresent(Double.self, forKey: .droppedChroma) ?? 1
        stepSharpness = try c.decodeIfPresent(Double.self, forKey: .stepSharpness) ?? 0.7
        toneSteps = try c.decodeIfPresent(Double.self, forKey: .toneSteps) ?? 0
        toneBias = try c.decodeIfPresent(Double.self, forKey: .toneBias) ?? 0
        toneStepStrength = try c.decodeIfPresent(Double.self, forKey: .toneStepStrength) ?? 0
        toneTowardMiddle = try c.decodeIfPresent(Bool.self, forKey: .toneTowardMiddle) ?? false
        foldHue = try c.decodeIfPresent(Double.self, forKey: .foldHue) ?? 0
        foldWidth = try c.decodeIfPresent(Double.self, forKey: .foldWidth) ?? 0
        foldOverlaps = try c.decodeIfPresent(Bool.self, forKey: .foldOverlaps) ?? false
        exposure = try c.decodeIfPresent(Double.self, forKey: .exposure) ?? 0
        toneCurve = try c.decodeIfPresent([Double].self, forKey: .toneCurve) ?? []
        cinema = (try? c.decodeIfPresent(CameraCinemaStack.self, forKey: .cinema)).flatMap { $0 }
    }

    /// CURVE1120: the curve as the formula reads it: `curvePoints` finite values within ±`curveLimit`.
    public var curveValues: [Double] {
        (0..<Self.curvePoints).map { i in
            guard i < toneCurve.count, toneCurve[i].isFinite else { return 0 }
            return min(max(toneCurve[i], -Self.curveLimit), Self.curveLimit)
        }
    }

    /// CURVE1120: what the curve adds to lightness `t` (0…1), before intensity. The eased steps between neighbouring points
    /// add up to one, so the curve passes through every point.
    public static func curveMove(_ t: Double, values: [Double]) -> Double {
        var move = 0.0
        for (i, value) in values.enumerated() where value != 0 {
            let d = min(abs(t - Double(i + 1) / 8) * 8, 1)
            move += value * (1 - d * d * (3 - 2 * d))
        }
        return move
    }

    /// LUTSTEP1111: the formula rounds or folds, which a table cannot hold; such a look runs on high-performance phones.
    public var isStepped: Bool { hueSteps >= 1 || (toneSteps >= 2 && toneStepStrength > 0) || foldWidth > 0 }

    public var isIdentity: Bool {
        var plain = self
        plain.replacesCube = false
        if plain.toneCurve.allSatisfy({ $0 == 0 }) { plain.toneCurve = [] }
        plain.cinema = nil   // CINEMA1122: drawn after the look, not part of the formula
        return plain == CameraLUTRecipe()
    }

    // MARK: Looks

    /// Skin in OKLCh, from the Monk Skin Tone scale and the chart's skin patches: hue 44…85°, chroma up to ~0.07.
    static let skinHue = 62.0, skinFull = 26.0, skinFade = 46.0

    /// The custom slot's cube identifier.
    public static let customIdentifier = "recipe-custom"

    /// Shipped recipes, keyed like `CameraLUTFinish.table`. Not changeable on the device.
    static let table: [String: CameraLUTRecipe] = [
        // MARK: Clean
        // Santorini (FORMULA1102): the chart showed skin washed nearly grey under the cube. Skin and the Aegean
        // get their colour back before the cube pales everything else.
        "shotguide-santorini_airy": CameraLUTRecipe(
            bands: [
                Band(hue: 62, full: 24, fade: 44, chromaHigh: 0.04, chroma: 1.9),
                Band(hue: 245, full: 30, fade: 55, hueShift: 8, chroma: 1.5)
            ]),
        // Copenhagen (FORMULA1102): spring with no green in it. Leaves go pale mint, skies lilac, reds cherry pink.
        "shotguide-copenhagen_blossom": CameraLUTRecipe(
            bands: [
                Band(hue: 135, full: 30, fade: 55, hueShift: 30, chroma: 0.5, lightness: 0.07),
                Band(hue: 255, full: 30, fade: 55, hueShift: 48, chroma: 0.62, lightness: 0.08),
                Band(hue: 25, full: 22, fade: 42, hueShift: -30, chroma: 0.8, lightness: 0.08)
            ],
            baseChroma: 0.8, contrast: -0.1, shadows: 0.07, highlights: 0.02, highlightTint: 0.012, skinProtection: 0.8, replacesCube: true),
        // Jeju (LUTJEJU1111, from photos the user supplied): roses on a white wall in summer light. Blacks lifted to a
        // matte grey, whites a little cool, greens deep and leaning to emerald, reds clean vermilion, skies pale.
        "shotguide-jeju_camellia": CameraLUTRecipe(
            bands: [
                Band(hue: 132, full: 28, fade: 52, hueShift: 28, chroma: 0.9, lightness: -0.03),
                Band(hue: 25, full: 18, fade: 34, chromaLow: 0.07, chromaHigh: 0.13, chroma: 1.3, lightness: 0.05),
                Band(hue: 245, full: 28, fade: 52, hueShift: 10, chroma: 0.65, lightness: 0.04),
                Band(hue: 60, full: 18, fade: 36, chromaHigh: 0.04, hueShift: -14, lightness: 0.08, chromaCeiling: 0.12)
            ],
            baseChroma: 0.95, highlightWarmth: -0.017, contrast: -0.1, shadows: 0.11, highlights: 0.02, shadowTint: -0.008,
            highlightTint: 0.003, skinProtection: 0.7, replacesCube: true),
        // Sapporo (LUTSAPPORO1111, from a before/after pair the user supplied): a green-cast room turned to cream. Measured
        // per pixel: the cast (hue 113…120, chroma 0.045…0.07) went to hue 90…96 at half its chroma at every brightness,
        // so greens and yellow-greens turn to cream. The pair's +0.2 lightness was the source's exposure; the look keeps
        // a matte black and a light lift and leaves exposure to the camera.
        "shotguide-sapporo_cream": CameraLUTRecipe(
            bands: [Band(hue: 120, full: 30, fade: 55, hueShift: -26, chroma: 0.42, lightness: 0.02)],
            baseChroma: 0.85, warmth: 0.004, contrast: -0.1, shadows: 0.12,
            skinProtection: 0.8, replacesCube: true),
        // Otaru (LOOKMATCH1114, user: fitted to three before/after pairs of snow scenes the user supplied): a bright,
        // clean winter day. Nearly an exposure change: the picture goes up 0.86 stops, the dark end is lifted, and the
        // light end leans a little cool, so snow turns white-blue while blues and yellows keep their own hue. No colour
        // is turned, which is what set it apart from Santorini (5.97 from the reference; this formula 1.71, mean OKLab
        // distance x 100). Not checked on scenes without snow or on faces; a bright scene may clip.
        "shotguide-otaru_snow": CameraLUTRecipe(
            warmth: 0.002, shadowWarmth: 0.012, highlightWarmth: -0.029, contrast: 0.055, shadows: 0.253, highlights: -0.034,
            highlightTint: 0.011, replacesCube: true, exposure: 0.862),
        // Maldives (FORMULA1102): every blue and green meets at one lagoon turquoise, over warm sand.
        "shotguide-maldives_vivid": CameraLUTRecipe(
            bands: [
                Band(hue: 255, full: 32, fade: 60, hueShift: -52, chroma: 1.35, lightness: 0.02),
                Band(hue: 145, full: 32, fade: 58, hueShift: 45, chroma: 1.3, lightness: 0.03),
                Band(hue: 195, full: 18, fade: 34, chroma: 1.5, lightness: 0.02),
                Band(hue: 88, full: 16, fade: 32, chroma: 1.12, lightness: 0.02)
            ],
            contrast: 0.1, highlights: 0.015, skinProtection: 0.85, replacesCube: true),
        // MARK: Warm
        // Rome and Paris (FORMULA1102): the chart's skin patches came out 15…30° too yellow; turned back
        // before the cube, which keeps its gold everywhere else.
        "shotguide-golden_years_film": CameraLUTRecipe(
            bands: [Band(hue: 55, full: 18, fade: 36, chromaHigh: 0.04, hueShift: -18)]),
        "shotguide-pirate_gold": CameraLUTRecipe(
            bands: [Band(hue: 55, full: 18, fade: 36, chromaHigh: 0.04, hueShift: -26)]),
        // Havana (FORMULA1102): painted walls in old sun. Blues turn chalk turquoise, reds salmon.
        "shotguide-faded_memories": CameraLUTRecipe(
            bands: [
                Band(hue: 255, full: 30, fade: 55, hueShift: -48, chroma: 1.5),
                Band(hue: 200, full: 16, fade: 32, chroma: 1.6),
                Band(hue: 25, full: 18, fade: 36, hueShift: 14, chroma: 1.3)
            ]),
        // Marrakech (FORMULA1102): one earth. Every hue leans toward terracotta, dust over it, shadows of red clay.
        "shotguide-marrakech_desert": CameraLUTRecipe(
            baseChroma: 0.82, tint: 0.006, warmth: 0.016, shadowWarmth: 0.02, contrast: 0.08, shadows: 0.02, highlights: -0.03,
            shadowTint: 0.028, attractors: 1, attractorHue: 42, attractorStrength: 0.65,
            skinProtection: 0.85, replacesCube: true),
        // MARK: Cinematic
        // Los Angeles (FORMULA1102): the blockbuster reduced to its formula. Every hue goes to orange or its
        // opposite teal, with teal blacks and hard contrast.
        "shotguide-hero_cinema": CameraLUTRecipe(
            baseChroma: 0.8, shadowWarmth: -0.03, highlightWarmth: 0.035, contrast: 0.3, shadows: 0.005, shadowTint: -0.035,
            attractors: 2, attractorHue: 38, attractorStrength: 0.9, skinProtection: 0.8, replacesCube: true),
        // Miami (FORMULA1102, user: dramatic neon at night): the dark sinks, and only lit colour turns to
        // magenta, cyan or amber, so a day scene's midtones are left alone. The glow is in its finish.
        "shotguide-miami_neon": CameraLUTRecipe(
            bands: [
                Band(hue: 15, full: 28, fade: 46, chromaLow: 0.05, chromaHigh: 0.11, lightnessLow: 0.42, hueShift: -38, chroma: 1.6, lightness: 0.05),
                Band(hue: 335, full: 20, fade: 36, chromaLow: 0.05, chromaHigh: 0.11, lightnessLow: 0.42, chroma: 1.6, lightness: 0.05),
                Band(hue: 150, full: 30, fade: 50, chromaLow: 0.05, chromaHigh: 0.11, lightnessLow: 0.42, hueShift: 48, chroma: 1.5, lightness: 0.04),
                Band(hue: 245, full: 30, fade: 50, chromaLow: 0.05, chromaHigh: 0.11, lightnessLow: 0.42, hueShift: -40, chroma: 1.5, lightness: 0.04),
                Band(hue: 85, full: 26, fade: 44, chromaLow: 0.05, chromaHigh: 0.11, lightnessLow: 0.42, hueShift: -12, chroma: 1.45, lightness: 0.03)
            ],
            baseChroma: 0.92, contrast: 0.3, shadows: -0.06, shadowTint: 0.004, skinProtection: 0.85, replacesCube: true),
        // Prague (FORMULA1102): an hour that does not exist. Violet shadows under peach light, greens fallen to
        // teal, so cold and warm never meet on one hue line.
        "shotguide-prague_dusk": CameraLUTRecipe(
            bands: [
                Band(hue: 135, full: 30, fade: 60, hueShift: 58, chroma: 0.8, lightness: -0.05),
                Band(hue: 250, full: 34, fade: 60, hueShift: 50, chroma: 1.3, lightness: -0.06),
                Band(hue: 60, full: 22, fade: 45, hueShift: -14, chroma: 1.12, lightness: 0.015)
            ],
            shadowWarmth: -0.05, highlightWarmth: 0.03, contrast: 0.18, shadows: -0.01, highlights: -0.03,
            shadowTint: 0.036, highlightTint: 0.012, skinProtection: 0.8, replacesCube: true),
        // Singapore (FORMULA1102): three neon inks. All hues gather at magenta, cyan and acid yellow.
        "shotguide-singapore_neon": CameraLUTRecipe(
            baseChroma: 1.6, contrast: 0.22, shadows: -0.015, attractors: 3, attractorHue: 340, attractorStrength: 1,
            skinProtection: 0.85, replacesCube: true),
        // Amsterdam (FORMULA1102): cross-processed slide film, where a colour's hue depends on its brightness.
        "shotguide-amsterdam_cross": CameraLUTRecipe(
            baseChroma: 1.2, shadowWarmth: -0.02, highlightWarmth: 0.035, contrast: 0.22, shadows: -0.01,
            shadowTint: -0.02, lightnessTwist: 70, skinProtection: 0.7, replacesCube: true),
        // Dubai (FORMULA1102): muted things stay as they are, vivid ones turn the further the more vivid they
        // are, under magenta light and blue shade.
        "shotguide-dubai_cyber": CameraLUTRecipe(
            baseChroma: 1.25, shadowWarmth: -0.03, contrast: 0.18, highlightTint: 0.024, chromaTwist: 260,
            skinProtection: 0.85, replacesCube: true),
        // Kyoto (FORMULA1102): autumn on dye film. Colour costs light, so cobalt and teal skies go deep and
        // maple goes amber, while greys stay clean. Golden halation around backlight is in its finish.
        "shotguide-kyoto_film": CameraLUTRecipe(
            bands: [
                Band(hue: 255, full: 28, fade: 52, hueShift: -6, chroma: 1.35, lightness: -0.06),
                Band(hue: 205, full: 16, fade: 34, hueShift: 8, chroma: 1.3, lightness: -0.05),
                Band(hue: 60, full: 22, fade: 42, hueShift: 8, chroma: 1.3, lightness: -0.01),
                Band(hue: 125, full: 26, fade: 46, hueShift: -42, chroma: 0.95, lightness: -0.02)
            ],
            contrast: 0.26, shadows: -0.035, chromaDensity: 0.45, skinProtection: 0.8, replacesCube: true),
        // MARK: Cool
        // Zurich (LUTZURICH1102, from photos the user supplied): gold and blue with little else. Greens lean
        // to gold, cyans to blue, cool shadows under warm highlights, soft top end, skin mostly kept.
        "shotguide-zurich_gold": CameraLUTRecipe(
            bands: [
                Band(hue: 140, full: 22, fade: 42, hueShift: -26, chroma: 0.85),
                Band(hue: 112, full: 12, fade: 28, hueShift: -12, chroma: 1.12),
                Band(hue: 72, full: 20, fade: 38, chroma: 1.22),
                Band(hue: 35, full: 10, fade: 26, hueShift: 5, chroma: 1.08),
                Band(hue: 205, full: 18, fade: 38, hueShift: 28, chroma: 1.0),
                Band(hue: 255, full: 22, fade: 42, chroma: 1.18)
            ],
            shadowWarmth: -0.012, highlightWarmth: 0.012, contrast: 0.14, shadows: 0.015, highlights: -0.04,
            attractors: 2, attractorHue: 75, attractorStrength: 0.75, skinProtection: 0.6, replacesCube: true),
        // Oslo (FORMULA1102): under the surface of a fjord. Hues sink toward deep green-blue, and it stays dark.
        "shotguide-oslo_fjord": CameraLUTRecipe(
            baseChroma: 0.72, warmth: -0.01, shadowWarmth: -0.016, contrast: 0.2, shadows: -0.05, highlights: -0.12,
            shadowTint: -0.03, attractors: 1, attractorHue: 205, attractorStrength: 0.6,
            skinProtection: 0.7, replacesCube: true),
        // Nice (CLOUDY1111, from 24 edits of one overcast photo the user supplied): an overcast day turned clear. The
        // faint blue left in a grey sky, sea and haze is found at a chroma no other look selects (0.004) and multiplied;
        // grey-green water turns to blue; clouds and whites lean cool; skin is lifted and warmed against it; blacks go down.
        "shotguide-nice_azure": CameraLUTRecipe(
            bands: [
                Band(hue: 235, full: 40, fade: 75, chromaLow: 0.004, chromaHigh: 0.015, hueShift: 8, chroma: 2.6, lightness: -0.02),
                Band(hue: 170, full: 22, fade: 40, chromaLow: 0.004, chromaHigh: 0.015, hueShift: 45, chroma: 2.6, chromaCeiling: 0.05),
                Band(hue: 59, full: 16, fade: 32, chromaLow: 0.02, chromaHigh: 0.04, hueShift: -2, chroma: 1.75, lightness: 0.09,
                     chromaCeiling: 0.12)
            ],
            warmth: -0.006, highlightWarmth: -0.03, contrast: 0.26, shadows: -0.13, skinProtection: 0.3, replacesCube: true),
        // Tromso (NIGHT1111, user: a photo taken by day turned into night): day for night. The light comes down about two
        // stops, the dark faster than the light, colour thins as it does to the eye in the dark, and what is left leans
        // blue. Skin is brought part of the way back with its colour (user: the face went too dark), as a face
        // catches what light a night has. The band reads skin at the chroma it has after the exposure.
        "shotguide-tromso_night": CameraLUTRecipe(
            // Dark hair with a warm cast is not skin: the band starts above it in lightness.
            bands: [Band(hue: 55, full: 22, fade: 50, chromaLow: 0.004, chromaHigh: 0.022, lightnessLow: 0.33, chroma: 1.9,
                         lightness: 0.19)],
            baseChroma: 0.62, tint: -0.002, warmth: -0.02, shadowWarmth: -0.012, contrast: 0.4, shadows: -0.02, highlights: 0.03,
            skinProtection: 0.15, replacesCube: true, exposure: -2.1),
        // Helsinki (LUTBLU1031C): cold, the blue family emphasized, warm colours quieted, skin mostly kept.
        "shotguide-helsinki_blue": CameraLUTRecipe(
            bands: [
                Band(hue: 262, full: 24, fade: 55, hueShift: -3, chroma: 1.8, lightness: -0.02),
                Band(hue: 215, full: 15, fade: 35, hueShift: 25, chroma: 1.6),
                Band(hue: 55, full: 30, fade: 60, hueShift: 6, chroma: 0.42),
                Band(hue: 140, full: 25, fade: 45, chroma: 0.55)
            ],
            // CLOUDY1111: every edit of the user's overcast photo that went blue kept skin warm; here it went grey.
            tint: -0.002, warmth: -0.02, contrast: 0.12, highlights: 0.02, skinProtection: 0.75, replacesCube: true),
        // Stockholm (FORMULA1102): the chart showed the cube turning skin blue-grey (−112°). More warmth and
        // chroma go in, so a face survives the night the cube makes.
        "shotguide-stockholm_night": CameraLUTRecipe(
            bands: [Band(hue: 62, full: 24, fade: 44, chromaHigh: 0.04, hueShift: -14, chroma: 2.1)]),
        // MARK: Selective
        // Berlin (LUTGRAY1031, BERLINGRAY1102 user: the grey was weak): only clean red, yellow, green and blue and
        // skin keep their colour; everything else goes fully grey. Skin is chosen by colour, so arms, necks and
        // faces the detector misses all keep it, with the face guard on top when it finds a face.
        "shotguide-berlin_gray": CameraLUTRecipe(
            bands: [
                Band(hue: 29, full: 8, fade: 18, chromaLow: 0.07, chromaHigh: 0.12, chroma: 1.2),
                Band(hue: 102, full: 9, fade: 20, chromaLow: 0.07, chromaHigh: 0.12, chroma: 1.2),
                Band(hue: 142, full: 10, fade: 22, chromaLow: 0.07, chromaHigh: 0.12, chroma: 1.2),
                Band(hue: 262, full: 10, fade: 24, chromaLow: 0.07, chromaHigh: 0.12, chroma: 1.2),
                // User: my skin went grey, and everything else must stay grey. Measured skin sits at hue 31…38 with
                // chroma 0.025…0.09, under the gate of the red band and outside any face box on a small or turned
                // face. The ceiling keeps orange out; only pale wood in skin's own colours stays coloured.
                Band(hue: 40, full: 16, fade: 32, chromaLow: 0.016, chromaHigh: 0.032, lightnessLow: 0.22, lightnessHigh: 0.92, chroma: 1.25,
                     chromaCeiling: 0.1)
            ],
            baseChroma: 0, contrast: 0.16, shadows: 0.02, highlights: -0.03, replacesCube: true),
        // Dublin (LUTWORLD1031): only greens, on a moss grey. DUBLIN1111 (user: too little character): the band left out
        // leaf green (hue 110…130) and the grey was flat, so most frames read as plain grey. Yellow-green now joins and
        // turns to emerald, every green goes deeper and more vivid, and the grey has contrast.
        "shotguide-dublin_green": CameraLUTRecipe(
            bands: [
                Band(hue: 120, full: 14, fade: 28, chromaLow: 0.025, chromaHigh: 0.06, hueShift: 22, chroma: 1.9, lightness: -0.03),
                Band(hue: 152, full: 20, fade: 34, chromaLow: 0.025, chromaHigh: 0.06, chroma: 1.8, lightness: -0.03)
            ],
            baseChroma: 0, tint: -0.008, warmth: 0.01, contrast: 0.2, shadows: -0.01, highlights: 0.01, replacesCube: true),
        // Budapest (FORMULA1102): bleach bypass. Silver left in the print: hard contrast, thin colour, steel shade.
        "shotguide-budapest_bleach": CameraLUTRecipe(
            baseChroma: 0.42, shadowWarmth: -0.012, contrast: 0.38, shadows: -0.03, highlights: 0.03, shadowTint: -0.006,
            replacesCube: true),
        // Vienna (FORMULA1102): a gradient map from Klimt, deep violet through grey to gold.
        "shotguide-vienna_duotone": CameraLUTRecipe(
            baseChroma: 0, shadowWarmth: -0.12, highlightWarmth: 0.09, contrast: 0.14, shadowTint: 0.11, highlightTint: 0.008,
            replacesCube: true),
        // Reykjavik (FORMULA1102): hard black lava and white snow before the mono cube.
        "shotguide-reykjavik_mono": CameraLUTRecipe(contrast: 0.3, shadows: -0.02),
        // MARK: Art
        // FORMULA1102 (user: colour turned right around): no skin protection; not meant to be believed.
        // Las Vegas (user: inverted, with red, green, blue and yellow in their own colour): the bands pick clean
        // primaries as Berlin does and hold them out of the flip. Every strength from 1 to 10 is a full-range picture.
        "shotguide-las_vegas_flip": CameraLUTRecipe(
            bands: [
                Band(hue: 29, full: 8, fade: 18, chromaLow: 0.07, chromaHigh: 0.12),
                Band(hue: 102, full: 9, fade: 20, chromaLow: 0.07, chromaHigh: 0.12),
                Band(hue: 142, full: 10, fade: 22, chromaLow: 0.07, chromaHigh: 0.12),
                Band(hue: 262, full: 10, fade: 24, chromaLow: 0.07, chromaHigh: 0.12)
            ],
            baseChroma: 1.15, shadowWarmth: -0.05, shadowTint: 0.022, lightnessFlip: 1, replacesCube: true),
        // STYLIZE1102: the colour half of the styles; their finishes do the drawing.
        "shotguide-cape_town_steps": CameraLUTRecipe(contrast: 0.06, skinProtection: 0.7, replacesCube: true),
        "shotguide-new_york_pop": CameraLUTRecipe(contrast: 0.3, shadows: -0.03, replacesCube: true),
        "shotguide-brussels_comic": CameraLUTRecipe(contrast: 0.2, shadows: -0.02, replacesCube: true),
        "shotguide-rio_animation": CameraLUTRecipe(contrast: -0.04, shadows: 0.03, highlights: 0.03, skinProtection: 0.8, replacesCube: true),
        "shotguide-mexico_city_oil": CameraLUTRecipe(warmth: 0.006, highlightWarmth: 0.012, contrast: 0.16, skinProtection: 0.6, replacesCube: true),
        "shotguide-montreal_game": CameraLUTRecipe(shadowWarmth: -0.02, highlightWarmth: 0.014, contrast: 0.28, skinProtection: 0.7, replacesCube: true),
        // Naples (PRINT1111, from an edit of the user's overcast photo): a colour print gone yellow in an album. Faded
        // blacks, a green-yellow cast, thinner colour. The frame, stains and scratches are in its finish. Photos only.
        "shotguide-naples_print": CameraLUTRecipe(
            baseChroma: 0.85, tint: -0.003, warmth: 0.024, highlightWarmth: 0.012, contrast: -0.08, shadows: 0.09, highlights: 0.01,
            shadowTint: -0.004, skinProtection: 0.3, replacesCube: true),
        // Porto: film. A soft shoulder, faded blacks with teal in them, warm lights, olive greens and orange reds.
        "shotguide-porto_film": CameraLUTRecipe(
            bands: [
                Band(hue: 140, full: 30, fade: 55, hueShift: -20, chroma: 0.8),
                Band(hue: 28, full: 16, fade: 34, hueShift: 10, chroma: 1.05),
                Band(hue: 255, full: 26, fade: 50, hueShift: -14, chroma: 0.85)
            ],
            baseChroma: 0.88, warmth: 0.006, shadowWarmth: -0.03, highlightWarmth: 0.03, contrast: 0.1, shadows: 0.1, highlights: -0.11,
            shadowTint: -0.02, highlightTint: 0.006, skinProtection: 0.7, replacesCube: true),
        // Manila: a small camera from the 2000s. Loud colour, a cold green white balance, highlights that go early.
        "shotguide-manila_digicam": CameraLUTRecipe(
            bands: [
                Band(hue: 250, full: 30, fade: 55, hueShift: -16, chroma: 1.3),
                Band(hue: 135, full: 28, fade: 50, hueShift: 8, chroma: 1.35),
                Band(hue: 28, full: 16, fade: 34, hueShift: -6, chroma: 1.35)
            ],
            baseChroma: 1.45, tint: -0.014, warmth: -0.018, contrast: 0.24, highlights: 0.14, skinProtection: 0.75, replacesCube: true),
        "shotguide-florence_sketch": CameraLUTRecipe(highlightWarmth: 0.01, replacesCube: true),
        "shotguide-mumbai_watercolor": CameraLUTRecipe(contrast: -0.06, shadows: 0.02, replacesCube: true),
        // Bali (FORMULA1102 user: colours no LUT filter shows): colour infrared film. Foliage turns magenta-red,
        // the sky falls to deep teal, and skin stays itself, which a global colour swap cannot do.
        // MARK: High performance (LUTSTEP1111, user: kinds of look no filter here had — rounded, stepped, cut, folded —
        // with the feel of a hand edit). iPhone 18 Pro and Pro Max only; elsewhere they are not listed.
        // Athens: black and white where the tones in between round up, so whites spread and the frame reads high-key.
        "shotguide-athens_white": CameraLUTRecipe(stepped: CameraLUTRecipe(
            baseChroma: 0, contrast: 0.1, shadows: 0.04, highlights: 0.03, replacesCube: true),
            stepSharpness: 0.55, toneSteps: 2, toneBias: 0.6, toneStepStrength: 0.45),
        // Edinburgh: black and white where they round down, so blacks spread under hard light.
        "shotguide-edinburgh_black": CameraLUTRecipe(stepped: CameraLUTRecipe(
            baseChroma: 0, contrast: 0.18, shadows: -0.04, replacesCube: true),
            stepSharpness: 0.55, toneSteps: 2, toneBias: -0.6, toneStepStrength: 0.45),
        // London: black and white where both ends round toward mid grey, matte and flat like an overcast print.
        "shotguide-london_grey": CameraLUTRecipe(stepped: CameraLUTRecipe(
            baseChroma: 0, contrast: -0.05, shadows: 0.03, replacesCube: true),
            stepSharpness: 0.5, toneSteps: 3, toneBias: 0.6, toneStepStrength: 0.5, toneTowardMiddle: true),
        // Seville: hues rounded to twelve steps; only red, orange, yellow and two blues keep their colour, so the
        // spectrum has gaps, like tiles in a few glazes.
        "shotguide-seville_tiles": CameraLUTRecipe(stepped: CameraLUTRecipe(
            baseChroma: 1.3, contrast: 0.12, skinProtection: 0.85, replacesCube: true),
            hueSteps: 12, hueStepOffset: 25, hueStepMask: 0b1_1000_0111, droppedChroma: 0.12, stepSharpness: 0.75),
        // Marseille: the blue half of the sea and sky folded onto its green half, so both overlap in one teal family.
        "shotguide-marseille_fold": CameraLUTRecipe(stepped: CameraLUTRecipe(
            baseChroma: 1.15, contrast: 0.1, skinProtection: 0.85, replacesCube: true),
            foldHue: 200, foldWidth: 75, foldOverlaps: true),
        "shotguide-bali_infrared": CameraLUTRecipe(
            bands: [
                Band(hue: 128, full: 30, fade: 50, hueShift: -150, chroma: 1.35, lightness: 0.05),
                Band(hue: 250, full: 26, fade: 50, hueShift: -50, chroma: 1.25, lightness: -0.09),
                Band(hue: 90, full: 10, fade: 26, hueShift: -40, chroma: 1.1)
            ],
            highlightWarmth: 0.012, contrast: 0.12, skinProtection: 0.9, replacesCube: true),
        // MARK: Korean 10 (KR10-2114, 비야 브리지 20261208-2114)
        // Clean
        "shotguide-jeonju_table": CameraLUTRecipe(
            bands: [
                Band(hue: 25, full: 18, fade: 34, chromaLow: 0.05, chroma: 1.18, lightness: 0.01, chromaCeiling: 0.24),
                Band(hue: 45, full: 16, fade: 32, chromaLow: 0.05, chroma: 1.12, chromaCeiling: 0.24),
                Band(hue: 100, full: 22, fade: 42, hueShift: 4, chroma: 1.16),
                Band(hue: 62, full: 22, fade: 42, chromaHigh: 0.05, chroma: 1.02),
                Band(hue: 245, full: 30, fade: 54, chroma: 1.24, lightness: -0.02)
            ],
            baseChroma: 1.02, warmth: 0.002, highlightWarmth: 0.004,
            contrast: 0.10, shadows: 0.04, highlights: -0.03,
            skinProtection: 0.92, replacesCube: true),
        "shotguide-gangneung_airy": CameraLUTRecipe(
            bands: [
                Band(hue: 62, full: 24, fade: 44, chroma: 1.06, lightness: 0.03),
                Band(hue: 245, full: 28, fade: 52, chroma: 0.80, lightness: 0.04),
                Band(hue: 135, full: 24, fade: 46, chroma: 0.90, lightness: 0.02)
            ],
            baseChroma: 0.94, warmth: 0.004, shadowWarmth: 0.006, highlightWarmth: -0.014,
            contrast: -0.04, shadows: 0.10, highlights: 0.05,
            skinProtection: 0.85, replacesCube: true, exposure: 0.18),
        // Warm
        "shotguide-geoje_warmth": CameraLUTRecipe(
            bands: [
                Band(hue: 40, full: 20, fade: 40, hueShift: -9, chroma: 1.20),
                Band(hue: 100, full: 26, fade: 48, hueShift: -28, chroma: 0.96, lightness: 0.02),
                Band(hue: 62, full: 24, fade: 44, chroma: 1.06, lightness: 0.02),
                Band(hue: 245, full: 26, fade: 50, chroma: 0.84, lightness: 0.02)
            ],
            baseChroma: 1.02, warmth: 0.017, shadowWarmth: 0.011, highlightWarmth: 0.018,
            contrast: 0.05, shadows: 0.08, highlights: -0.02, highlightTint: 0.009,
            skinProtection: 0.97, replacesCube: true),
        "shotguide-suncheon_sunset": CameraLUTRecipe(
            bands: [
                Band(hue: 35, full: 22, fade: 42, hueShift: -8, chroma: 1.22),
                Band(hue: 62, full: 24, fade: 44, chroma: 1.06, lightness: 0.01),
                Band(hue: 145, full: 28, fade: 50, hueShift: -18, chroma: 0.76, lightness: -0.02),
                Band(hue: 250, full: 28, fade: 52, chroma: 0.68, lightness: -0.06)
            ],
            baseChroma: 1.0, warmth: 0.014, shadowWarmth: 0.006, highlightWarmth: 0.020,
            contrast: 0.16, shadows: -0.01, highlights: -0.09, highlightTint: 0.012,
            skinProtection: 0.95, replacesCube: true, exposure: -0.03),
        // Cinematic
        "shotguide-mokpo_moonlit": CameraLUTRecipe(
            bands: [
                Band(hue: 35, full: 26, fade: 48, chromaLow: 0.05, chroma: 1.22, lightness: 0.02),
                Band(hue: 62, full: 24, fade: 44, chromaHigh: 0.04, chroma: 1.45, lightness: 0.04),
                Band(hue: 245, full: 30, fade: 56, chroma: 0.72, lightness: -0.03)
            ],
            baseChroma: 0.82, warmth: -0.006, shadowWarmth: -0.018, highlightWarmth: 0.004,
            contrast: 0.22, shadows: -0.02, highlights: -0.08, shadowTint: 0.016,
            skinProtection: 0.7, replacesCube: true),
        "shotguide-gyeongju_film": CameraLUTRecipe(
            bands: [
                Band(hue: 60, full: 22, fade: 44, chroma: 1.05, lightness: 0.02),
                Band(hue: 145, full: 28, fade: 52, hueShift: 12, chroma: 0.82),
                Band(hue: 250, full: 28, fade: 52, chroma: 0.88, lightness: 0.03),
                Band(hue: 25, full: 18, fade: 36, hueShift: 8, chroma: 0.88, lightness: 0.03)
            ],
            baseChroma: 0.82, warmth: 0.008, shadowWarmth: 0.014, highlightWarmth: 0.008,
            contrast: -0.18, shadows: 0.16, highlights: -0.08, shadowTint: 0.014, highlightTint: 0.008,
            skinProtection: 0.88, replacesCube: true),
        "shotguide-yeosu_youth": CameraLUTRecipe(
            bands: [
                Band(hue: 190, full: 30, fade: 58, hueShift: 24, chroma: 1.58, lightness: 0.05),
                Band(hue: 250, full: 28, fade: 52, chroma: 1.24, lightness: -0.03),
                Band(hue: 135, full: 28, fade: 50, hueShift: 34, chroma: 0.80),
                Band(hue: 62, full: 24, fade: 44, chroma: 1.08, lightness: 0.02),
                Band(hue: 25, full: 16, fade: 32, chroma: 1.06)
            ],
            baseChroma: 0.98, shadowWarmth: -0.036, highlightWarmth: 0.010,
            contrast: 0.18, shadows: 0.06, highlights: -0.06, shadowTint: -0.038,
            skinProtection: 0.92, replacesCube: true),
        "shotguide-gunsan_vintage": CameraLUTRecipe(
            bands: [
                Band(hue: 35, full: 20, fade: 40, hueShift: 5, chroma: 0.85, lightness: 0.03),
                Band(hue: 100, full: 24, fade: 46, hueShift: -16, chroma: 0.70),
                Band(hue: 245, full: 26, fade: 50, chroma: 0.75, lightness: -0.02),
                Band(hue: 62, full: 22, fade: 42, chroma: 0.90, lightness: 0.02)
            ],
            baseChroma: 0.8, warmth: 0.008, shadowWarmth: -0.008, highlightWarmth: 0.016,
            contrast: -0.02, shadows: 0.10, highlights: -0.10, shadowTint: -0.012, chromaDensity: 0.3,
            skinProtection: 0.55, replacesCube: true, exposure: -0.04),
        // Cool
        "shotguide-chuncheon_calm": CameraLUTRecipe(
            bands: [
                Band(hue: 200, full: 26, fade: 52, chroma: 1.08, lightness: -0.01),
                Band(hue: 250, full: 24, fade: 50, chroma: 0.90, lightness: -0.02),
                Band(hue: 135, full: 26, fade: 48, hueShift: 6, chroma: 0.82, lightness: 0.01),
                Band(hue: 55, full: 22, fade: 42, hueShift: 3, chroma: 0.92)
            ],
            baseChroma: 0.9, warmth: -0.012, shadowWarmth: -0.010, highlightWarmth: -0.006,
            contrast: 0.06, shadows: 0.03, highlights: -0.03, shadowTint: -0.008,
            skinProtection: 0.8, replacesCube: true),
        "shotguide-pohang_dawn": CameraLUTRecipe(
            bands: [
                Band(hue: 240, full: 30, fade: 56, chroma: 1.15, lightness: -0.02),
                Band(hue: 200, full: 22, fade: 46, chroma: 1.0),
                Band(hue: 62, full: 22, fade: 42, chroma: 0.95, lightness: 0.02),
                Band(hue: 135, full: 26, fade: 48, chroma: 0.80)
            ],
            baseChroma: 0.82, warmth: -0.014, shadowWarmth: -0.020, highlightWarmth: -0.008,
            contrast: -0.06, shadows: 0.12, highlights: -0.08, shadowTint: -0.020, highlightTint: -0.008,
            skinProtection: 0.6, replacesCube: true),
    ]

    private static let lock = NSLock()
    nonisolated(unsafe) private static var userRecipes: [String: CameraLUTRecipe] = [:]

    /// Whether the device may change this look's recipe: the custom slot and imported looks, never a city.
    public static func isUserEditable(_ identifier: String) -> Bool {
        let base = baseIdentifier(identifier)
        return base == customIdentifier || base.hasPrefix("user-")
    }

    public static func recipe(forIdentifier identifier: String) -> CameraLUTRecipe? {
        if let user = lock.withLock({ userRecipes[identifier] }) { return user }
        let base = baseIdentifier(identifier)
        if base != identifier { return recipe(forIdentifier: base) }
        return identifier == customIdentifier ? CameraLUTRecipe(replacesCube: true) : table[identifier]
    }

    // MARK: Frozen values

    /// A take keeps the values it was shot with: tuning afterwards must not change a queued render, so a
    /// capture uses this identifier, which names one set of values for good.
    public static func frozenIdentifier(base: String, recipe: CameraLUTRecipe) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in (try? encoder.encode(recipe)) ?? Data() {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return base + "@" + String(format: "%016llx", hash)
    }

    /// The look a frozen identifier came from; any other identifier as it is.
    public static func baseIdentifier(_ identifier: String) -> String {
        let parts = identifier.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count >= 2, let last = parts.last, last.count == 16, last.allSatisfy(\.isHexDigit) else { return identifier }
        return parts.dropLast().joined(separator: "@")
    }

    /// Installs what the device stored. A bundled look is left alone.
    public static func setUserRecipe(_ recipe: CameraLUTRecipe?, forIdentifier identifier: String) {
        guard isUserEditable(identifier) else { return }
        var installed = recipe
        // The custom slot has no look of its own; an imported look always keeps its cube.
        installed?.replacesCube = baseIdentifier(identifier) == customIdentifier
        lock.withLock { userRecipes[identifier] = installed }
    }

    // MARK: Formula

    /// The recipe's numbers at a look's intensity, in the form both evaluators read.
    struct Resolved {
        struct Band {
            var hue: SIMD4<Double>   // cos, sin, cos(full), cos(fade)
            var gate: SIMD4<Double>  // chroma low, high, lightness low, high
            var change: SIMD4<Double> // hue shift in radians, chroma, lightness, chroma ceiling
        }
        var bands: [Band]
        var base: SIMD4<Double>   // base chroma, tint, warmth, highlight warmth
        var tone: SIMD4<Double>   // contrast, shadows, highlights, shadow warmth
        var skin: SIMD4<Double>   // cos, sin of the hue, cos(full), cos(fade)
        var protection: Double
        var turn: SIMD4<Double>   // lightness twist and chroma twist in radians, attractor count, hue in radians
        var pull: SIMD4<Double>   // attractor strength, shadow tint, highlight tint, chroma density
        var flip: Double
        /// LUTSTEP1111: hue steps, offset in radians, kept-step mask, chroma of a left-out step.
        var steps = SIMD4<Double>.zero
        /// Tone levels, bias, sharpness, strength.
        var tones = SIMD4<Double>.zero
        /// Fold centre and half width in radians, overlap (1) or mirror (0), and the amount the hue moves.
        var fold = SIMD4<Double>.zero
        /// x: tones round toward mid grey (1).
        var toneMode = SIMD4<Double>.zero
        /// NIGHT1111: what linear light is multiplied by first.
        var gain = 1.0
        /// CURVE1120: the curve's seven values at this intensity, in two vectors (the last place unused).
        var curveLow = SIMD4<Double>.zero
        var curveHigh = SIMD4<Double>.zero
        var curved: Bool { curveLow != .zero || curveHigh != .zero }
        var curveValues: [Double] { [curveLow.x, curveLow.y, curveLow.z, curveLow.w, curveHigh.x, curveHigh.y, curveHigh.z] }
        /// Whether the longer kernel is needed; a look without these terms does not pay for them.
        var shaped: Bool { turn != .zero || pull != .zero || flip != 0 }
        var stepped: Bool { steps.x >= 1 || tones.x >= 2 || fold.y > 0 }
    }

    func resolved(amount: Double) -> Resolved {
        let k = min(max(amount, 0), 1)
        func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }
        let curve = curveValues
        func hue(_ center: Double, _ full: Double, _ fade: Double) -> SIMD4<Double> {
            SIMD4(cos(radians(center)), sin(radians(center)), cos(radians(min(full, 179))),
                  cos(radians(min(max(fade, full + 0.5), 180))))
        }
        // Intensity scales what the recipe does, so 50 % is half the move, not a mix with the source.
        return Resolved(
            bands: bands.prefix(Self.maximumBands).map { band in
                .init(hue: hue(band.hue, band.full, band.fade),
                      gate: SIMD4(band.chromaLow, max(band.chromaHigh, band.chromaLow + 1e-3), band.lightnessLow, band.lightnessHigh),
                      change: SIMD4(radians(band.hueShift) * k, 1 + (band.chroma - 1) * k, band.lightness * k, band.chromaCeiling))
            },
            base: SIMD4(1 + (baseChroma - 1) * k, tint * k, warmth * k, highlightWarmth * k),
            tone: SIMD4(contrast * k, shadows * k, highlights * k, shadowWarmth * k),
            skin: hue(Self.skinHue, Self.skinFull, Self.skinFade),
            protection: min(max(skinProtection, 0), 1),
            turn: SIMD4(radians(lightnessTwist) * k, radians(chromaTwist) * k, attractorStrength > 0 ? attractors : 0,
                        attractorStrength > 0 ? radians(attractorHue) : 0),
            pull: SIMD4(attractors > 0 ? min(max(attractorStrength, 0), 1) * k : 0, shadowTint * k, highlightTint * k, chromaDensity * k),
            flip: min(max(lightnessFlip, 0), 1) * k,
            steps: SIMD4(hueSteps >= 1 ? hueSteps.rounded() : 0, radians(hueStepOffset),
                         Double(hueStepMask != 0 ? hueStepMask : (1 << min(max(Int(hueSteps.rounded()), 0), 30)) - 1),
                         1 + (droppedChroma - 1) * k),
            tones: SIMD4(toneSteps >= 2 && toneStepStrength > 0 ? toneSteps.rounded() : 0, min(max(toneBias, -1), 1),
                         min(max(stepSharpness, 0), 1), min(max(toneStepStrength, 0), 1) * k),
            fold: SIMD4(radians(foldHue), radians(min(max(foldWidth, 0), 180)), foldOverlaps ? 1 : 0, k),
            toneMode: SIMD4(toneTowardMiddle ? 1 : 0, 0, 0, 0),
            gain: pow(2, exposure * k),
            curveLow: SIMD4(curve[0], curve[1], curve[2], curve[3]) * k,
            curveHigh: SIMD4(curve[4], curve[5], curve[6], 0) * k
        )
    }

    /// LUTSTEP1111: the same arithmetic as the kernels. A smooth step across `0.5 ± w`, never narrower than 0.02.
    static func stepWidth(_ sharpness: Double) -> Double { 0.5 * (1 - sharpness) + 0.02 }

    static func wrapped(_ x: Double) -> Double { x - 2 * .pi * ((x + .pi) / (2 * .pi)).rounded(.down) }

    /// Rounds lightness `t` (0…1) to its level and returns the move, before strength.
    static func toneStepMove(_ t: Double, _ tones: SIMD4<Double>, middle: Double) -> Double {
        let n = tones.x - 1
        let r = t * n
        let i = r.rounded(.down)
        let w = stepWidth(tones.z)
        // Toward mid grey: a level below the middle rounds up, one above it rounds down.
        let bias = middle > 0.5 ? abs(tones.y) * ((i + 0.5) / n < 0.5 ? 1 : -1) : tones.y
        let centre = 0.5 - bias * 0.4
        let s = smooth(centre - w, centre + w, r - i)
        return (i + s) / n - t
    }

    /// The new hue and a chroma factor, from the hue `h` in radians.
    static func steppedHue(_ h: Double, _ steps: SIMD4<Double>, _ fold: SIMD4<Double>, sharpness: Double) -> (Double, Double) {
        var hue = h
        if fold.y > 0 {
            let d = wrapped(hue - fold.x)
            if abs(d) < fold.y { hue = fold.z > 0.5 ? fold.x - abs(d) : fold.x - d }
        }
        var factor = 1.0
        if steps.x >= 1 {
            let segment = 2 * .pi / steps.x
            let r = wrapped(hue - steps.y) / segment
            let i = r.rounded(.down)
            let w = stepWidth(sharpness)
            let s = smooth(0.5 - w, 0.5 + w, r - i)
            hue = steps.y + (i + s) * segment
            func kept(_ index: Double) -> Double {
                let k = (index.truncatingRemainder(dividingBy: steps.x) + steps.x).truncatingRemainder(dividingBy: steps.x)
                return (steps.z / pow(2, k)).rounded(.down).truncatingRemainder(dividingBy: 2)
            }
            // A step's index counts from its centre: step i is centred at offset + i·segment.
            let lower = kept(i), upper = kept(i + 1)
            factor = 1 + (steps.w - 1) * (1 - (lower + (upper - lower) * s))
        }
        return (h + wrapped(hue - h) * fold.w, factor)
    }

    private static func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double {
        CameraLUTSensorAdaptation.smooth(x, a, b)
    }

    /// The same formula as the kernel, for tuning and tests. Linear sRGB in and out; values may leave 0…1.
    public func evaluate(linear rgb: SIMD3<Double>, amount: Double = 1) -> SIMD3<Double> {
        Self.evaluate(resolved(amount: amount), linear: rgb)
    }

    /// The formula on sRGB-encoded colours, the form a cube's input and output take.
    public func evaluate(sRGB rgb: SIMD3<Double>, amount: Double = 1) -> SIMD3<Double> {
        Self.encoded(evaluate(linear: Self.decoded(rgb), amount: amount))
    }

    private static func decoded(_ c: SIMD3<Double>) -> SIMD3<Double> {
        func f(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return SIMD3(f(c.x), f(c.y), f(c.z))
    }

    private static func encoded(_ c: SIMD3<Double>) -> SIMD3<Double> {
        func f(_ v: Double) -> Double {
            let v = min(max(v, 0), 1)
            return v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055
        }
        return SIMD3(f(c.x), f(c.y), f(c.z))
    }

    private static func evaluate(_ r: Resolved, linear source: SIMD3<Double>) -> SIMD3<Double> {
        let rgb = source * r.gain
        func root(_ x: Double) -> Double { x < 0 ? -pow(-x, 1.0 / 3) : pow(x, 1.0 / 3) }
        let l = root(0.4122214708 * rgb.x + 0.5363325363 * rgb.y + 0.0514459929 * rgb.z)
        let m = root(0.2119034982 * rgb.x + 0.6806995451 * rgb.y + 0.1073969566 * rgb.z)
        let s = root(0.0883024619 * rgb.x + 0.2817188376 * rgb.y + 0.6299787005 * rgb.z)
        var lightness = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let b = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        let chroma = (a * a + b * b).squareRoot() + 1e-6
        let (ux, uy) = (a / chroma, b / chroma)

        var (sum, shift, scale, move) = (0.0, 0.0, 0.0, 0.0)
        for band in r.bands {
            let w = Self.smooth(band.hue.w, band.hue.z, ux * band.hue.x + uy * band.hue.y)
                * Self.smooth(band.gate.x, band.gate.y, chroma) * (1 - Self.smooth(band.change.w, band.change.w + 0.03, chroma))
                * Self.smooth(band.gate.z - 0.08, band.gate.z + 0.08, lightness)
                * (1 - Self.smooth(band.gate.w - 0.08, band.gate.w + 0.08, lightness))
            sum += w
            shift += w * band.change.x
            scale += w * band.change.y
            move += w * band.change.z
        }
        let n = max(sum, 1)
        // Skin: the same selection shape, limited to the chroma real skin has.
        let keep = r.protection * Self.smooth(r.skin.w, r.skin.z, ux * r.skin.x + uy * r.skin.y)
            * Self.smooth(0.012, 0.03, chroma) * (1 - Self.smooth(0.13, 0.19, chroma))
        let finalScale = 1 + (r.base.x * (1 - min(sum, 1)) + scale / n - 1) * (1 - keep)
        // The tone curves are shaped for 0…1. Above that (HDR) they hold still, or highlights would invert.
        let t = min(max(lightness, 0), 1)
        var turned = r.turn.x * (1 - 2 * t) + r.turn.y * chroma
        if r.turn.z > 0 {
            turned -= r.pull.x * sin(r.turn.z * (atan2(uy, ux) - r.turn.w)) / r.turn.z * Self.smooth(0.015, 0.05, chroma)
        }
        let angle = (shift / n + turned) * (1 - keep)
        lightness += (move / n + r.tone.x * (t - 0.5) * 4 * t * (1 - t)
            + r.tone.y * (1 - t) * (1 - t) + r.tone.z * t * t) * (1 - keep)
        if r.curved { lightness += Self.curveMove(t, values: r.curveValues) * (1 - keep) }
        lightness -= r.pull.w * chroma * (1 - keep)
        if r.flip > 0 {
            let soft = 0.02 * r.flip   // pure black must flip with its neighbours when the whole picture does
            let up = (t + soft) / (1 - r.flip + soft), down = (1 - t) / max(r.flip, 1e-4)
            let blend = min(max(0.5 + (down - up) / 0.12, 0), 1)
            var flipped = min(max(down + (up - down) * blend - 0.06 * blend * (1 - blend), 0), 1)
            // Pushed away from the middle, where a dark scene would otherwise land as flat grey.
            flipped += (flipped * flipped * (3 - 2 * flipped) - flipped) * Self.smooth(0, 0.5, r.flip)
            lightness += (flipped - lightness) * (1 - keep) * (1 - min(sum, 1))
        }
        if r.tones.x >= 2 {
            lightness += Self.toneStepMove(min(max(lightness, 0), 1), r.tones, middle: r.toneMode.x) * r.tones.w * (1 - keep)
        }
        let (c, d) = (cos(angle), sin(angle))
        var outA = (a * c - b * d) * finalScale + (r.base.y + r.pull.y * (1 - t) * (1 - t) + r.pull.z * t * t) * (1 - keep)
        var outB = (a * d + b * c) * finalScale
            + (r.base.z + r.tone.w * (1 - t) * (1 - t) + r.base.w * t * t) * (1 - keep)
        if r.steps.x >= 1 || r.fold.y > 0 {
            // CORRUPT1105: the offset keeps the angle defined at pure grey.
            let h = atan2(outB, outA + 0.000001)
            let (hue, factor) = Self.steppedHue(h, r.steps, r.fold, sharpness: r.tones.z)
            let length = (outA * outA + outB * outB).squareRoot()
            let moved = SIMD2(cos(hue), sin(hue)) * length * factor
            outA += (moved.x - outA) * (1 - keep)
            outB += (moved.y - outB) * (1 - keep)
        }
        func cube(_ x: Double) -> Double { x * x * x }
        let ol = cube(lightness + 0.3963377774 * outA + 0.2158037573 * outB)
        let om = cube(lightness - 0.1055613458 * outA - 0.0638541728 * outB)
        let os = cube(lightness - 0.0894841775 * outA - 1.2914855480 * outB)
        return SIMD3(4.0767416621 * ol - 3.3077115913 * om + 0.2309699292 * os,
                     -1.2684380046 * ol + 2.6097574011 * om - 0.3413193965 * os,
                     -0.0041960863 * ol - 0.7034186147 * om + 1.7076147010 * os)
    }

    // MARK: Kernel

    private struct KernelKey: Hashable { let bandCount: Int; let shaped: Bool; let stepped: Bool; let curved: Bool }
    nonisolated(unsafe) private static var kernels: [KernelKey: CIColorKernel] = [:]

    /// One kernel per band count, so a recipe pays only for the bands it uses. Core Image Kernel Language
    /// because a look also renders on the software contexts, which cannot run Metal kernels.
    static func kernel(bandCount: Int, shaped: Bool = false, stepped: Bool = false, curved: Bool = false) -> CIColorKernel? {
        let key = KernelKey(bandCount: bandCount, shaped: shaped, stepped: stepped, curved: curved)
        if let cached = lock.withLock({ kernels[key] }) { return cached }
        let arguments = (0..<bandCount).map { "vec4 h\($0), vec4 g\($0), vec4 c\($0)" }.joined(separator: ", ")
        let bandLines = (0..<bandCount).map { i in
            """
              w = smoothstep(h\(i).w, h\(i).z, dot(u, h\(i).xy)) * smoothstep(g\(i).x, g\(i).y, C) * (1.0 - smoothstep(c\(i).w, c\(i).w + 0.03, C))
                * smoothstep(g\(i).z - 0.08, g\(i).z + 0.08, L) * (1.0 - smoothstep(g\(i).w - 0.08, g\(i).w + 0.08, L));
              sum += w; acc += w * c\(i).xyz;
            """
        }.joined(separator: "\n")
        // CORRUPT1105: atan(0, 0) is NaN on the iPhone GPU, and pure black asks for it. The offset keeps it defined.
        let turning = """
          angle += turn.x * (1.0 - 2.0 * T) + turn.y * C;
          float points = max(turn.z, 1.0);
          angle -= pull.x * sin(points * (atan(u.y, u.x + 0.000001) - turn.w)) / points * smoothstep(0.015, 0.05, C);
        """
        let lifting = """
          L -= pull.w * C * (1.0 - keep);
          float soft = 0.02 * flip;
          float up = (T + soft) / (1.0 - flip + soft), down = (1.0 - T) / max(flip, 0.0001);
          float blend = clamp(0.5 + (down - up) / 0.12, 0.0, 1.0);
          float flipped = clamp(mix(down, up, blend) - 0.06 * blend * (1.0 - blend), 0.0, 1.0);
          flipped = mix(flipped, flipped * flipped * (3.0 - 2.0 * flipped), smoothstep(0.0, 0.5, flip));
          L += (flipped - L) * step(0.00001, flip) * (1.0 - keep) * (1.0 - min(sum, 1.0));
        """
        // LUTSTEP1111: tone levels, then the hue's fold and steps, as `toneStepMove` and `steppedHue` in Swift.
        let toneStepping = """
          float TT = clamp(L, 0.0, 1.0);
          float nn = max(tones.x - 1.0, 1.0);
          float rr = TT * nn;
          float ii = floor(rr);
          float ww = 0.5 * (1.0 - tones.z) + 0.02;
          float bb = mix(tones.y, abs(tones.y) * (1.0 - 2.0 * step(0.5, (ii + 0.5) / nn)), step(0.5, toneMode.x));
          float cc = 0.5 - bb * 0.4;
          float ss = smoothstep(cc - ww, cc + ww, rr - ii);
          L += ((ii + ss) / nn - TT) * tones.w * (1.0 - keep) * step(2.0, tones.x);
        """
        let hueStepping = """
          float twoPi = 6.28318530718;
          float hh = atan(o.y, o.x + 0.000001);
          float dd = hh - fold.x;
          dd = dd - twoPi * floor((dd + 3.14159265359) / twoPi);
          float foldOn = step(0.000001, fold.y);
          float inside = step(abs(dd), fold.y) * foldOn;
          float HH = mix(hh, mix(fold.x - dd, fold.x - abs(dd), fold.z), inside);
          float on = step(1.0, steps.x);
          float nS = max(steps.x, 1.0);
          float seg = twoPi / nS;
          float rel = HH - steps.y;
          rel = rel - twoPi * floor((rel + 3.14159265359) / twoPi);
          float rS = rel / seg;
          float iS = floor(rS);
          float wS = 0.5 * (1.0 - tones.z) + 0.02;
          float sS = smoothstep(0.5 - wS, 0.5 + wS, rS - iS);
          float kLo = floor(mod(steps.z / pow(2.0, mod(iS, nS)), 2.0));
          float kHi = floor(mod(steps.z / pow(2.0, mod(iS + 1.0, nS)), 2.0));
          float factor = mix(1.0, 1.0 + (steps.w - 1.0) * (1.0 - mix(kLo, kHi, sS)), on);
          HH = mix(HH, steps.y + (iS + sS) * seg, on);
          float mv = HH - hh;
          mv = mv - twoPi * floor((mv + 3.14159265359) / twoPi);
          float HF = hh + mv * fold.w;
          o = mix(o, vec2(cos(HF), sin(HF)) * length(o) * factor, (1.0 - keep) * max(on, foldOn));
        """
        // CURVE1120: as `curveMove` in Swift.
        let curving = """
          float cv = 0.0, cd;
          cd = min(abs(T - 0.125) * 8.0, 1.0); cv += curveLow.x * (1.0 - cd * cd * (3.0 - 2.0 * cd));
          cd = min(abs(T - 0.25) * 8.0, 1.0); cv += curveLow.y * (1.0 - cd * cd * (3.0 - 2.0 * cd));
          cd = min(abs(T - 0.375) * 8.0, 1.0); cv += curveLow.z * (1.0 - cd * cd * (3.0 - 2.0 * cd));
          cd = min(abs(T - 0.5) * 8.0, 1.0); cv += curveLow.w * (1.0 - cd * cd * (3.0 - 2.0 * cd));
          cd = min(abs(T - 0.625) * 8.0, 1.0); cv += curveHigh.x * (1.0 - cd * cd * (3.0 - 2.0 * cd));
          cd = min(abs(T - 0.75) * 8.0, 1.0); cv += curveHigh.y * (1.0 - cd * cd * (3.0 - 2.0 * cd));
          cd = min(abs(T - 0.875) * 8.0, 1.0); cv += curveHigh.z * (1.0 - cd * cd * (3.0 - 2.0 * cd));
          L += cv * (1.0 - keep);
        """
        let source = """
        float bokkiRoot(float x) { return sign(x) * pow(abs(x), 1.0 / 3.0); }
        kernel vec4 bokkiRecipe(__sample s, vec4 base, vec4 tone, vec4 skin, float protection\(shaped ? ", vec4 turn, vec4 pull, float flip" : "")\(stepped ? ", vec4 steps, vec4 tones, vec4 fold, vec4 toneMode" : "")\(curved ? ", vec4 curveLow, vec4 curveHigh" : "")\(bandCount > 0 ? ", " + arguments : "")) {
          float l = bokkiRoot(0.4122214708 * s.r + 0.5363325363 * s.g + 0.0514459929 * s.b);
          float m = bokkiRoot(0.2119034982 * s.r + 0.6806995451 * s.g + 0.1073969566 * s.b);
          float t = bokkiRoot(0.0883024619 * s.r + 0.2817188376 * s.g + 0.6299787005 * s.b);
          float L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * t;
          vec2 ab = vec2(1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * t,
                         0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * t);
          float C = length(ab) + 0.000001;
          vec2 u = ab / C;
          float sum = 0.0, w = 0.0;
          vec3 acc = vec3(0.0);
        \(bandLines)
          float n = max(sum, 1.0);
          float keep = protection * smoothstep(skin.w, skin.z, dot(u, skin.xy))
            * smoothstep(0.012, 0.03, C) * (1.0 - smoothstep(0.13, 0.19, C));
          float scale = 1.0 + (base.x * (1.0 - min(sum, 1.0)) + acc.y / n - 1.0) * (1.0 - keep);
          float T = clamp(L, 0.0, 1.0);
          float angle = acc.x / n;
        \(shaped ? turning : "")
          angle *= 1.0 - keep;
          L += (acc.z / n + tone.x * (T - 0.5) * 4.0 * T * (1.0 - T)
            + tone.y * (1.0 - T) * (1.0 - T) + tone.z * T * T) * (1.0 - keep);
        \(curved ? curving : "")
          float co = cos(angle), si = sin(angle);
        \(shaped ? lifting : "")
        \(stepped ? toneStepping : "")
          vec2 o = vec2(ab.x * co - ab.y * si, ab.x * si + ab.y * co) * scale
            + vec2(base.y\(shaped ? " + pull.y * (1.0 - T) * (1.0 - T) + pull.z * T * T" : ""), base.z + tone.w * (1.0 - T) * (1.0 - T) + base.w * T * T) * (1.0 - keep);
        \(stepped ? hueStepping : "")
          float ol = L + 0.3963377774 * o.x + 0.2158037573 * o.y;
          float om = L - 0.1055613458 * o.x - 0.0638541728 * o.y;
          float ot = L - 0.0894841775 * o.x - 1.2914855480 * o.y;
          ol = ol * ol * ol; om = om * om * om; ot = ot * ot * ot;
          return vec4(4.0767416621 * ol - 3.3077115913 * om + 0.2309699292 * ot,
                      -1.2684380046 * ol + 2.6097574011 * om - 0.3413193965 * ot,
                      -0.0041960863 * ol - 0.7034186147 * om + 1.7076147010 * ot, s.a);
        }
        """
        guard let kernel = try? CIColorKernel(source: source) else { return nil }
        lock.withLock { kernels[key] = kernel }
        return kernel
    }

    /// Applies the formula. The image stays in Core Image's working space (linear sRGB, extended).
    public func apply(to image: CIImage, amount: Double) -> CIImage {
        guard amount > 0, !isIdentity else { return image }
        let r = resolved(amount: amount)
        guard let kernel = Self.kernel(bandCount: r.bands.count, shaped: r.shaped, stepped: r.stepped, curved: r.curved) else {
            return applyBaked(to: image, amount: amount)
        }
        func vector(_ v: SIMD4<Double>) -> CIVector { CIVector(x: v.x, y: v.y, z: v.z, w: v.w) }
        // NIGHT1111: exposure first, on linear light, as `evaluate` does.
        let exposed = r.gain == 1 ? image : image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: r.gain, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: r.gain, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: r.gain, w: 0)])
        var arguments: [Any] = [exposed, vector(r.base), vector(r.tone), vector(r.skin), r.protection]
        if r.shaped { arguments += [vector(r.turn), vector(r.pull), r.flip] }
        if r.stepped { arguments += [vector(r.steps), vector(r.tones), vector(r.fold), vector(r.toneMode)] }
        if r.curved { arguments += [vector(r.curveLow), vector(r.curveHigh)] }
        for band in r.bands { arguments += [vector(band.hue), vector(band.gate), vector(band.change)] }
        return kernel.apply(extent: image.extent, arguments: arguments) ?? applyBaked(to: image, amount: amount)
    }

    /// LUTPIXEL1111: the formula at this amount as 24 vectors, for a GPU shader that evaluates it per pixel, laid out as
    /// base, tone, skin, turn, pull, (skin protection, flip, band count, exposure gain), then hue, gate and change for each of 6 bands,
    /// then LUTSTEP1111's steps, tones, fold and tone mode. Unused bands are zero. The order and meaning are those of the
    /// Core Image kernel above.
    public func shaderParameters(amount: Double) -> [SIMD4<Float>] {
        let r = resolved(amount: amount)
        func f(_ v: SIMD4<Double>) -> SIMD4<Float> { SIMD4<Float>(v) }
        var out = [f(r.base), f(r.tone), f(r.skin), f(r.turn), f(r.pull),
                   SIMD4<Float>(Float(r.protection), Float(r.flip), Float(r.bands.count), Float(r.gain))]
        for index in 0..<Self.maximumBands {
            if index < r.bands.count {
                let band = r.bands[index]
                out += [f(band.hue), f(band.gate), f(band.change)]
            } else {
                out += [.zero, .zero, .zero]
            }
        }
        return out + [f(r.steps), f(r.tones), f(r.fold), f(r.toneMode)]
    }

    /// Compiles what the shipped looks and these recipes need, off the frame path.
    public static func warmUpKernels(for recipes: [CameraLUTRecipe] = []) {
        CameraLUTStylize.warmUp()
        for recipe in Array(table.values) + recipes {
            let r = recipe.resolved(amount: 1)
            _ = kernel(bandCount: r.bands.count, shaped: r.shaped, stepped: r.stepped, curved: r.curved)
        }
    }

    /// Every band count, for when the user is about to change which colours a recipe touches.
    public static func warmUpAllKernels() {
        for count in 0...maximumBands {
            _ = kernel(bandCount: count)
            _ = kernel(bandCount: count, shaped: true)
            _ = kernel(bandCount: count, curved: true)
        }
    }

    // MARK: Table

    /// LITE1103 (user): the formula read from a table, for frames. A table costs one lookup a pixel whatever the
    /// formula holds, but it interpolates between its points, so saved photos keep the per-pixel formula.
    func applyTable(to image: CIImage, amount: Double, mode: CameraLUTRecipeTable) -> CIImage {
        guard mode != .off, amount > 0, !isIdentity else { return apply(to: image, amount: amount) }
        let key = BakeKey(recipe: self, amount: amount)
        if let data = Self.lock.withLock({ Self.bakes[key] }) { return Self.cube(image, data) }
        if mode == .required { return Self.cube(image, bake(amount: amount)) }
        let starts = Self.lock.withLock { Self.baking.insert(key).inserted }
        if starts {
            DispatchQueue.global(qos: .userInitiated).async {
                _ = bake(amount: amount)
                _ = Self.lock.withLock { Self.baking.remove(key) }
            }
        }
        return apply(to: image, amount: amount)
    }

    // MARK: Fallback

    private struct BakeKey: Hashable { let recipe: CameraLUTRecipe; let amount: Double }
    nonisolated(unsafe) private static var bakes: [BakeKey: Data] = [:]
    nonisolated(unsafe) private static var baking: Set<BakeKey> = []
    nonisolated(unsafe) private static var warnedAboutKernel = false
    static let bakeDimension = 65

    /// Core Image Kernel Language is deprecated. If it ever stops compiling, a look must not silently turn
    /// into an uncorrected picture saved under its name: the same formula, baked into a cube.
    func applyBaked(to image: CIImage, amount: Double) -> CIImage {
        if Self.lock.withLock({ defer { Self.warnedAboutKernel = true }; return !Self.warnedAboutKernel }) {
            Logger(subsystem: "CameraLUTRender", category: "Recipe").error("recipe_kernel_unavailable: using a baked cube")
        }
        return Self.cube(image, bake(amount: amount))
    }

    /// Display P3, so a camera's wide colours and a look's saturated ones are not cut at sRGB.
    private static let tableColorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CameraLUTRenderer.cubeInputColorSpace

    /// HDRCUBE1116: past 1 and outside P3 the formula's value is kept as a ratio (`CameraLUTCubeRange`).
    private static func cube(_ image: CIImage, _ data: Data) -> CIImage {
        CameraLUTCubeRange.apply(image, domain: .displayP3) {
            $0.applyingFilter("CIColorCubeWithColorSpace", parameters: [
                "inputCubeDimension": bakeDimension, "inputCubeData": data, "inputColorSpace": tableColorSpace
            ])
        } ?? image
    }

    private static func linearSRGB(fromLinearP3 c: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(1.2249401763 * c.x - 0.2249401763 * c.y,
              -0.0420569547 * c.x + 1.0420569547 * c.y,
              -0.0196375546 * c.x - 0.0786360455 * c.y + 1.0982736001 * c.z)
    }

    private static func linearP3(fromLinearSRGB c: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(0.8224619687 * c.x + 0.1775380313 * c.y,
              0.0331941989 * c.x + 0.9668058011 * c.y,
              0.0170826307 * c.x + 0.0723974407 * c.y + 0.9105199286 * c.z)
    }

    private func bake(amount: Double) -> Data {
        let n = Self.bakeDimension
        let key = BakeKey(recipe: self, amount: amount)
        let data: Data
        if let cached = Self.lock.withLock({ Self.bakes[key] }) {
            data = cached
        } else {
            let r = resolved(amount: amount)
            var floats = [Float](repeating: 1, count: n * n * n * 4)
            floats.withUnsafeMutableBufferPointer { buffer in
                nonisolated(unsafe) let out = buffer
                DispatchQueue.concurrentPerform(iterations: n) { b in
                    for g in 0..<n {
                        for red in 0..<n {
                            let grid = SIMD3(Double(red), Double(g), Double(b)) / Double(n - 1)
                            let linear = Self.linearSRGB(fromLinearP3: Self.decoded(grid))
                            let value = Self.encoded(Self.linearP3(fromLinearSRGB: Self.evaluate(r, linear: linear)))
                            let i = (red + g * n + b * n * n) * 4
                            (out[i], out[i + 1], out[i + 2]) = (Float(value.x), Float(value.y), Float(value.z))
                        }
                    }
                }
            }
            data = floats.withUnsafeBytes { Data($0) }
            Self.lock.withLock {
                if Self.bakes.count >= 4 { Self.bakes.removeAll() }
                Self.bakes[key] = data
            }
        }
        return data
    }
}
