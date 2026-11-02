import CoreImage
import Foundation
import os
import simd

/// LUTRECIPE1102 (user: go past what a lookup table can do): a look's colour decisions as a formula,
/// computed per pixel in OKLab, before the look's cube. No table sits between the pixel and the formula,
/// so a narrow colour range keeps a clean edge and colours outside the cube's sRGB domain are still seen
/// as what they are. Bundled looks are tuned here and shipped; only `custom` and imported looks can be
/// changed on the device.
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

        private enum CodingKeys: String, CodingKey {
            case hue, full, fade, chromaLow, chromaHigh, lightnessLow, lightnessHigh, hueShift, chroma, lightness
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
        }

        public init(hue: Double, full: Double, fade: Double, chromaLow: Double = 0.02, chromaHigh: Double = 0.05,
                    lightnessLow: Double = -1, lightnessHigh: Double = 2, hueShift: Double = 0, chroma: Double = 1,
                    lightness: Double = 0) {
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
    /// How far skin keeps its own colour against everything above, 0…1.
    public var skinProtection: Double = 0
    /// The look is this formula alone: its cube file only names it, and is not applied.
    public var replacesCube = false

    public init(bands: [Band] = [], baseChroma: Double = 1, tint: Double = 0, warmth: Double = 0,
                shadowWarmth: Double = 0, highlightWarmth: Double = 0, contrast: Double = 0,
                shadows: Double = 0, highlights: Double = 0, skinProtection: Double = 0, replacesCube: Bool = false) {
        self.bands = bands
        self.baseChroma = baseChroma
        self.tint = tint
        self.warmth = warmth
        self.shadowWarmth = shadowWarmth
        self.highlightWarmth = highlightWarmth
        self.contrast = contrast
        self.shadows = shadows
        self.highlights = highlights
        self.skinProtection = skinProtection
        self.replacesCube = replacesCube
    }

    private enum CodingKeys: String, CodingKey {
        case bands, baseChroma, tint, warmth, shadowWarmth, highlightWarmth, contrast, shadows, highlights, skinProtection, replacesCube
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
        skinProtection = try c.decodeIfPresent(Double.self, forKey: .skinProtection) ?? 0
        replacesCube = try c.decodeIfPresent(Bool.self, forKey: .replacesCube) ?? false
    }

    public var isIdentity: Bool {
        var plain = self
        plain.replacesCube = false
        return plain == CameraLUTRecipe()
    }

    // MARK: Looks

    /// Skin in OKLCh, from the Monk Skin Tone scale and the chart's skin patches: hue 44…85°, chroma up to ~0.07.
    static let skinHue = 62.0, skinFull = 26.0, skinFade = 46.0

    /// The custom slot's cube identifier.
    public static let customIdentifier = "recipe-custom"

    /// Shipped recipes, keyed like `CameraLUTFinish.table`. Not changeable on the device.
    static let table: [String: CameraLUTRecipe] = [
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
            skinProtection: 0.6, replacesCube: true),
        // Berlin (LUTGRAY1031): red, yellow, green and blue keep their colour, all else is grey; skin half.
        "shotguide-berlin_gray": CameraLUTRecipe(
            bands: [
                Band(hue: 29, full: 9, fade: 28, chromaLow: 0.03, chromaHigh: 0.07, chroma: 1.12),
                Band(hue: 102, full: 13, fade: 36, chromaLow: 0.03, chromaHigh: 0.07, chroma: 1.12),
                Band(hue: 136, full: 12, fade: 30, chromaLow: 0.03, chromaHigh: 0.07, chroma: 1.12),
                Band(hue: 261, full: 13, fade: 48, chromaLow: 0.03, chromaHigh: 0.07, chroma: 1.12)
            ],
            baseChroma: 0, contrast: 0.12, shadows: 0.03, highlights: -0.03, skinProtection: 0.5, replacesCube: true),
        // Dublin (LUTWORLD1031): only greens, on an olive grey.
        "shotguide-dublin_green": CameraLUTRecipe(
            bands: [Band(hue: 142, full: 20, fade: 45, chromaLow: 0.03, chromaHigh: 0.07, chroma: 1.1)],
            baseChroma: 0, tint: -0.003, warmth: 0.006, contrast: 0.1, replacesCube: true),
        // Helsinki (LUTBLU1031C): cold, the blue family emphasized, warm colours quieted, skin mostly kept.
        "shotguide-helsinki_blue": CameraLUTRecipe(
            bands: [
                Band(hue: 262, full: 20, fade: 50, hueShift: -3, chroma: 1.5, lightness: -0.02),
                Band(hue: 215, full: 15, fade: 35, chroma: 1.35),
                Band(hue: 55, full: 30, fade: 60, hueShift: 6, chroma: 0.6),
                Band(hue: 140, full: 25, fade: 45, chroma: 0.8)
            ],
            tint: -0.002, warmth: -0.012, contrast: 0.1, skinProtection: 0.4, replacesCube: true)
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
            var change: SIMD4<Double> // hue shift in radians, chroma, lightness
        }
        var bands: [Band]
        var base: SIMD4<Double>   // base chroma, tint, warmth, highlight warmth
        var tone: SIMD4<Double>   // contrast, shadows, highlights, shadow warmth
        var skin: SIMD4<Double>   // cos, sin of the hue, cos(full), cos(fade)
        var protection: Double
    }

    func resolved(amount: Double) -> Resolved {
        let k = min(max(amount, 0), 1)
        func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }
        func hue(_ center: Double, _ full: Double, _ fade: Double) -> SIMD4<Double> {
            SIMD4(cos(radians(center)), sin(radians(center)), cos(radians(min(full, 179))),
                  cos(radians(min(max(fade, full + 0.5), 180))))
        }
        // Intensity scales what the recipe does, so 50 % is half the move, not a mix with the source.
        return Resolved(
            bands: bands.prefix(Self.maximumBands).map { band in
                .init(hue: hue(band.hue, band.full, band.fade),
                      gate: SIMD4(band.chromaLow, max(band.chromaHigh, band.chromaLow + 1e-3), band.lightnessLow, band.lightnessHigh),
                      change: SIMD4(radians(band.hueShift) * k, 1 + (band.chroma - 1) * k, band.lightness * k, 0))
            },
            base: SIMD4(1 + (baseChroma - 1) * k, tint * k, warmth * k, highlightWarmth * k),
            tone: SIMD4(contrast * k, shadows * k, highlights * k, shadowWarmth * k),
            skin: hue(Self.skinHue, Self.skinFull, Self.skinFade),
            protection: min(max(skinProtection, 0), 1)
        )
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

    private static func evaluate(_ r: Resolved, linear rgb: SIMD3<Double>) -> SIMD3<Double> {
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
                * Self.smooth(band.gate.x, band.gate.y, chroma)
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
        let angle = shift / n * (1 - keep)
        // The tone curves are shaped for 0…1. Above that (HDR) they hold still, or highlights would invert.
        let t = min(max(lightness, 0), 1)
        lightness += (move / n + r.tone.x * (t - 0.5) * 4 * t * (1 - t)
            + r.tone.y * (1 - t) * (1 - t) + r.tone.z * t * t) * (1 - keep)
        let (c, d) = (cos(angle), sin(angle))
        let outA = (a * c - b * d) * finalScale + r.base.y * (1 - keep)
        let outB = (a * d + b * c) * finalScale
            + (r.base.z + r.tone.w * (1 - t) * (1 - t) + r.base.w * t * t) * (1 - keep)
        func cube(_ x: Double) -> Double { x * x * x }
        let ol = cube(lightness + 0.3963377774 * outA + 0.2158037573 * outB)
        let om = cube(lightness - 0.1055613458 * outA - 0.0638541728 * outB)
        let os = cube(lightness - 0.0894841775 * outA - 1.2914855480 * outB)
        return SIMD3(4.0767416621 * ol - 3.3077115913 * om + 0.2309699292 * os,
                     -1.2684380046 * ol + 2.6097574011 * om - 0.3413193965 * os,
                     -0.0041960863 * ol - 0.7034186147 * om + 1.7076147010 * os)
    }

    // MARK: Kernel

    nonisolated(unsafe) private static var kernels: [Int: CIColorKernel] = [:]

    /// One kernel per band count, so a recipe pays only for the bands it uses. Core Image Kernel Language
    /// because a look also renders on the software contexts, which cannot run Metal kernels.
    static func kernel(bandCount: Int) -> CIColorKernel? {
        if let cached = lock.withLock({ kernels[bandCount] }) { return cached }
        let arguments = (0..<bandCount).map { "vec4 h\($0), vec4 g\($0), vec4 c\($0)" }.joined(separator: ", ")
        let bandLines = (0..<bandCount).map { i in
            """
              w = smoothstep(h\(i).w, h\(i).z, dot(u, h\(i).xy)) * smoothstep(g\(i).x, g\(i).y, C)
                * smoothstep(g\(i).z - 0.08, g\(i).z + 0.08, L) * (1.0 - smoothstep(g\(i).w - 0.08, g\(i).w + 0.08, L));
              sum += w; acc += w * c\(i).xyz;
            """
        }.joined(separator: "\n")
        let source = """
        float bokkiRoot(float x) { return sign(x) * pow(abs(x), 1.0 / 3.0); }
        kernel vec4 bokkiRecipe(__sample s, vec4 base, vec4 tone, vec4 skin, float protection\(bandCount > 0 ? ", " + arguments : "")) {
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
          float angle = acc.x / n * (1.0 - keep);
          float T = clamp(L, 0.0, 1.0);
          L += (acc.z / n + tone.x * (T - 0.5) * 4.0 * T * (1.0 - T)
            + tone.y * (1.0 - T) * (1.0 - T) + tone.z * T * T) * (1.0 - keep);
          float co = cos(angle), si = sin(angle);
          vec2 o = vec2(ab.x * co - ab.y * si, ab.x * si + ab.y * co) * scale
            + vec2(base.y, base.z + tone.w * (1.0 - T) * (1.0 - T) + base.w * T * T) * (1.0 - keep);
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
        lock.withLock { kernels[bandCount] = kernel }
        return kernel
    }

    /// Applies the formula. The image stays in Core Image's working space (linear sRGB, extended).
    public func apply(to image: CIImage, amount: Double) -> CIImage {
        guard amount > 0, !isIdentity else { return image }
        let r = resolved(amount: amount)
        guard let kernel = Self.kernel(bandCount: r.bands.count) else { return applyBaked(to: image, amount: amount) }
        func vector(_ v: SIMD4<Double>) -> CIVector { CIVector(x: v.x, y: v.y, z: v.z, w: v.w) }
        var arguments: [Any] = [image, vector(r.base), vector(r.tone), vector(r.skin), r.protection]
        for band in r.bands { arguments += [vector(band.hue), vector(band.gate), vector(band.change)] }
        return kernel.apply(extent: image.extent, arguments: arguments) ?? applyBaked(to: image, amount: amount)
    }

    /// Compiles what the shipped looks and these recipes need, off the frame path.
    public static func warmUpKernels(for recipes: [CameraLUTRecipe] = []) {
        for count in Set((Array(table.values) + recipes).map { min($0.bands.count, maximumBands) }) {
            _ = kernel(bandCount: count)
        }
    }

    /// Every band count, for when the user is about to change which colours a recipe touches.
    public static func warmUpAllKernels() {
        for count in 0...maximumBands { _ = kernel(bandCount: count) }
    }

    // MARK: Fallback

    private struct BakeKey: Hashable { let recipe: CameraLUTRecipe; let amount: Double }
    nonisolated(unsafe) private static var bakes: [BakeKey: Data] = [:]
    nonisolated(unsafe) private static var warnedAboutKernel = false
    static let bakeDimension = 65

    /// Core Image Kernel Language is deprecated. If it ever stops compiling, a look must not silently turn
    /// into an uncorrected picture saved under its name: the same formula, baked into a cube.
    func applyBaked(to image: CIImage, amount: Double) -> CIImage {
        if Self.lock.withLock({ defer { Self.warnedAboutKernel = true }; return !Self.warnedAboutKernel }) {
            Logger(subsystem: "CameraLUTRender", category: "Recipe").error("recipe_kernel_unavailable: using a baked cube")
        }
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
                            let value = Self.encoded(Self.evaluate(r, linear: Self.decoded(grid)))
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
        return image.applyingFilter("CIColorCubeWithColorSpace", parameters: [
            "inputCubeDimension": n, "inputCubeData": data, "inputColorSpace": CameraLUTRenderer.cubeInputColorSpace
        ])
    }
}
