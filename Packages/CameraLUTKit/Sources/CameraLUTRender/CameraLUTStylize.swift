import CoreImage
import Foundation

/// STYLIZE1102 (user: comic, animation, sketch, watercolour, oil, 3D game, film and old digital camera): looks
/// where neighbouring pixels decide a pixel's colour, which neither a cube nor a recipe can do. One path: the
/// picture is smoothed at no more than `workingShortSide` pixels, edges are found in the smooth picture, then a
/// paint kernel, assembled from only the steps a style uses, draws at full resolution. Film and the old camera
/// skip the smoothing and only develop. Runs as part of `CameraLUTFinish`, so preview, photo, video and
/// thumbnails share it and the live grade's lattice does not see it. Sizes are fractions of the short side.
public struct CameraLUTStylize: Hashable, Sendable, Codable {
    // Smoothing. Reach as a fraction of the short side; 0 skips smoothing, paint and edges.
    public var radius: Double = 0
    public var sharpness: Double = 20
    /// Generalized Kuwahara with strokes along the picture's contours, instead of the edge-keeping blur.
    public var strokes = false
    // Paint. 0 steps or points leaves that property continuous.
    public var lightnessSteps: Double = 0
    public var chromaStep: Double = 0
    public var huePoints: Double = 0
    /// Half width of the step between two levels, as a fraction of a level; 0.5 is no visible step.
    public var softness: Double = 0.1
    public var chroma: Double = 1
    /// How far the dark end lifts toward paper white, 0…1.
    public var lift: Double = 0
    // Edges.
    public var ink: Double = 0
    public var inkDarkness: Double = 0.92
    public var inkWidth: Double = 0.0012
    public var inkLow: Double = 0.1
    public var inkHigh: Double = 0.2
    /// Pencil hatching in the dark tones, 0…1, and its period.
    public var hatch: Double = 0
    public var hatchPeriod: Double = 0.006
    /// A dark band beside edges, pigment or shade, 0…1, and its width.
    public var pooling: Double = 0
    public var poolingWidth: Double = 0.003
    /// Light along edges, 0…1.
    public var rim: Double = 0
    /// Lightness above which the picture fades to bare paper.
    public var paperWhite: Double = 0
    /// Relief lit from the top left, 0…1.
    public var impasto: Double = 0
    /// Noise fixed to the picture's position, so it holds still between frames: pigment or bristles, 0…1, and how
    /// far colour wanders from its place.
    public var granulation: Double = 0
    public var bleed: Double = 0
    /// Keeps skin tones and open sky continuous, 0…1, so a face does not blotch and a sky stays a gradient.
    public var skinKeep: Double = 0
    public var skyKeep: Double = 0
    /// Clean red, green, blue and yellow keep only a few bright levels, at their pure hue, and lift this far in chroma.
    public var primaries: Double = 0
    /// Printed dots in the mid and dark tones, 0…1, and their spacing.
    public var halftone: Double = 0
    public var halftonePeriod: Double = 0.008
    // Develop. Noise that changes on every frame.
    public var grain: Double = 0
    public var colourNoise: Double = 0
    public var sharpen: Double = 0
    /// PRINT1111 (user: an old print): a worn paper frame, yellowing from the edges in, stains, a light leak, dust and
    /// scratches, 0…1. The pattern is fixed to the picture, so it is for stills (`CameraLUTPresets.isPhotoOnly`).
    public var print: Double = 0

    /// Every field with its default. A public init takes any of them by name, so the defaults live in one place.
    public init(radius: Double = 0, sharpness: Double = 20, strokes: Bool = false, lightnessSteps: Double = 0, chromaStep: Double = 0,
                huePoints: Double = 0, softness: Double = 0.1, chroma: Double = 1, lift: Double = 0, ink: Double = 0,
                inkDarkness: Double = 0.92, inkWidth: Double = 0.0012, inkLow: Double = 0.1, inkHigh: Double = 0.2, hatch: Double = 0,
                hatchPeriod: Double = 0.006, pooling: Double = 0, poolingWidth: Double = 0.003, rim: Double = 0, paperWhite: Double = 0,
                impasto: Double = 0, granulation: Double = 0, bleed: Double = 0, skinKeep: Double = 0, skyKeep: Double = 0,
                primaries: Double = 0, halftone: Double = 0, halftonePeriod: Double = 0.008, grain: Double = 0, colourNoise: Double = 0,
                sharpen: Double = 0, print: Double = 0) {
        self.radius = radius; self.sharpness = sharpness; self.strokes = strokes
        self.lightnessSteps = lightnessSteps; self.chromaStep = chromaStep; self.huePoints = huePoints
        self.softness = softness; self.chroma = chroma; self.lift = lift
        self.ink = ink; self.inkDarkness = inkDarkness; self.inkWidth = inkWidth; self.inkLow = inkLow; self.inkHigh = inkHigh
        self.hatch = hatch; self.hatchPeriod = hatchPeriod; self.pooling = pooling; self.poolingWidth = poolingWidth; self.rim = rim
        self.paperWhite = paperWhite; self.impasto = impasto; self.granulation = granulation; self.bleed = bleed
        self.skinKeep = skinKeep; self.skyKeep = skyKeep; self.primaries = primaries
        self.halftone = halftone; self.halftonePeriod = halftonePeriod
        self.grain = grain; self.colourNoise = colourNoise; self.sharpen = sharpen; self.print = print
    }

    // MARK: Safe ranges (STYLEDETAIL1120)

    /// The numeric fields by name with the range the engine accepts. Each range holds every preset and keeps a 4K frame
    /// and a 48 MP photo cheap: smoothing runs at no more than 1080 short-side pixels, so `radius`, `poolingWidth`
    /// and `inkWidth` only widen a bounded blur; `bleed` and `inkWidth` grow the region a pixel reads by at most
    /// 0.01 and 0.005 of the short side; the periods cannot fall under 0.002 of it (cost does not depend on them).
    /// `strokes` is a switch and has no range. `inkHigh` must stay above `inkLow`, which `sanitized` enforces.
    nonisolated(unsafe) static let fields: [(name: String, keyPath: WritableKeyPath<CameraLUTStylize, Double>, range: ClosedRange<Double>)] = [
        ("radius", \.radius, 0...0.02), ("sharpness", \.sharpness, 1...60),
        ("lightnessSteps", \.lightnessSteps, 0...12), ("chromaStep", \.chromaStep, 0...0.2), ("huePoints", \.huePoints, 0...24),
        ("softness", \.softness, 0...0.5), ("chroma", \.chroma, 0...2.5), ("lift", \.lift, 0...1),
        ("ink", \.ink, 0...1), ("inkDarkness", \.inkDarkness, 0...1), ("inkWidth", \.inkWidth, 0.0003...0.005),
        ("inkLow", \.inkLow, 0...0.5), ("inkHigh", \.inkHigh, 0.02...1),
        ("hatch", \.hatch, 0...1), ("hatchPeriod", \.hatchPeriod, 0.002...0.02),
        ("pooling", \.pooling, 0...1), ("poolingWidth", \.poolingWidth, 0.001...0.01), ("rim", \.rim, 0...1),
        ("paperWhite", \.paperWhite, 0...1), ("impasto", \.impasto, 0...2), ("granulation", \.granulation, 0...0.3),
        ("bleed", \.bleed, 0...0.01), ("skinKeep", \.skinKeep, 0...1), ("skyKeep", \.skyKeep, 0...1), ("primaries", \.primaries, 0...1),
        ("halftone", \.halftone, 0...1), ("halftonePeriod", \.halftonePeriod, 0.002...0.02),
        ("grain", \.grain, 0...1.5), ("colourNoise", \.colourNoise, 0...0.05), ("sharpen", \.sharpen, 0...3), ("print", \.print, 0...1)
    ]

    /// `fields` keyed by field name, for apps and servers that copy the ranges.
    public static let ranges: [String: ClosedRange<Double>] = Dictionary(uniqueKeysWithValues: fields.map { ($0.name, $0.range) })

    /// The same style with every value inside its range: out of range values are cut to the nearest bound, NaN becomes the
    /// field's default, and `inkHigh` is kept above `inkLow`. A style from a file or a market must pass through this.
    public var sanitized: CameraLUTStylize {
        var result = self
        let defaults = CameraLUTStylize()
        for field in Self.fields {
            let value = result[keyPath: field.keyPath]
            result[keyPath: field.keyPath] = value.isNaN
                ? defaults[keyPath: field.keyPath] : min(max(value, field.range.lowerBound), field.range.upperBound)
        }
        if result.inkHigh < result.inkLow + 0.01 { result.inkHigh = min(result.inkLow + 0.01, 1) }
        return result
    }

    public var isSane: Bool { self == sanitized }

    /// Whether the style's picture is fixed to the picture's position (the print frame), so it is for stills only.
    public var isPhotoOnly: Bool { print > 0 }

    // MARK: Codable

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ name: String) { stringValue = name }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    /// A key that is missing, or holds the wrong type, reads as its default, so older files stay readable as fields grow.
    public init(from decoder: Decoder) throws {
        self.init()
        let container = try decoder.container(keyedBy: Key.self)
        for field in Self.fields {
            if let value = try? container.decodeIfPresent(Double.self, forKey: Key(field.name)) { self[keyPath: field.keyPath] = value }
        }
        if let value = try? container.decodeIfPresent(Bool.self, forKey: Key("strokes")) { strokes = value }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        for field in Self.fields { try container.encode(self[keyPath: field.keyPath], forKey: Key(field.name)) }
        try container.encode(strokes, forKey: Key("strokes"))
    }

    static let workingShortSide = 1080.0

    /// VIDGRAIN1112 (user: more looks in video): a style of grain and colour noise alone works on one pixel at a time,
    /// so a recording can be graded with it live. Smoothing, ink and the print frame cannot. Sharpening (Manila) needs
    /// neighbouring pixels too; a live grade leaves it out and keeps the noise.
    public var gradesLive: Bool { radius <= 0 && print <= 0 }
    /// The live grade's share of this style: `bokkiStyleDevelop`'s grain and colour noise strengths.
    public var liveGrain: Double { gradesLive ? Self.clamped(grain, "grain") : 0 }
    public var liveColourNoise: Double { gradesLive ? Self.clamped(colourNoise, "colourNoise") : 0 }
    private static func clamped(_ value: Double, _ name: String) -> Double {
        guard let range = ranges[name], !value.isNaN else { return 0 }
        return min(max(value, range.lowerBound), range.upperBound)
    }

    /// Printed comic: heavy ink, rough clumps of colour.
    public static let comic = CameraLUTStylize(radius: 0.0055, sharpness: 26, lightnessSteps: 4, chromaStep: 0.07, huePoints: 8, softness: 0.05,
                                               chroma: 1.35, ink: 1, inkDarkness: 0.95, inkWidth: 0.0022, inkLow: 0.11, inkHigh: 0.24, bleed: 0.0015)
    /// Cel animation: thin clean lines, two or three soft shades, clear colour, smooth skies and skin.
    public static let animation = CameraLUTStylize(radius: 0.007, sharpness: 40, lightnessSteps: 3, chromaStep: 0.03, softness: 0.2, chroma: 1.32,
                                                   lift: 0.16, ink: 0.85, inkDarkness: 0.7, inkWidth: 0.0009, inkLow: 0.14, inkHigh: 0.3,
                                                   skinKeep: 0.85, skyKeep: 1)
    /// Pencil: lines and hatching on paper, with hardly any colour.
    public static let sketch = CameraLUTStylize(radius: 0.006, sharpness: 16, lightnessSteps: 4, softness: 0.45, chroma: 0.14, lift: 0.45, ink: 1,
                                                inkDarkness: 0.85, inkLow: 0.05, inkHigh: 0.16, hatch: 0.5, granulation: 0.05, bleed: 0.001)
    /// Colour bleeding and gathering at its edges on paper, with no ink and bare paper for highlights.
    public static let watercolor = CameraLUTStylize(radius: 0.012, sharpness: 9, lightnessSteps: 6, chromaStep: 0.025, huePoints: 12, softness: 0.42,
                                                    chroma: 1.05, lift: 0.12, inkLow: 0.03, inkHigh: 0.14, pooling: 0.42, paperWhite: 0.8,
                                                    granulation: 0.09, bleed: 0.006)
    /// Thick paint in visible strokes, lit from one side.
    public static let oil = CameraLUTStylize(radius: 0.017, sharpness: 30, strokes: true, chroma: 1.35, impasto: 1.5, granulation: 0.05)
    /// A rendered game frame, from the photo alone: clean surfaces, clear shade steps, shade and light along edges.
    public static let game = CameraLUTStylize(radius: 0.008, sharpness: 18, lightnessSteps: 7, chromaStep: 0.04, softness: 0.14, chroma: 1.55,
                                              inkWidth: 0.001, inkLow: 0.06, inkHigh: 0.2, pooling: 0.42, poolingWidth: 0.004, rim: 0.75)
    /// Colour clumped in six steps, with red, green, blue and yellow reduced to their few loudest.
    public static let colourSteps = CameraLUTStylize(radius: 0.006, sharpness: 22, lightnessSteps: 6, chromaStep: 0.035, softness: 0.26, skinKeep: 0.6,
                                                     skyKeep: 0.5, primaries: 1)
    /// A printed poster: flat fields of near-primary colour, deep darks, dots in the shade.
    public static let pop = CameraLUTStylize(radius: 0.007, sharpness: 34, lightnessSteps: 4, chromaStep: 0.09, huePoints: 6, softness: 0.05, chroma: 1.9,
                                             halftone: 0.75)
    /// Even, fine film grain.
    public static let film = CameraLUTStylize(grain: 0.6)
    /// A small CCD: oversharpened, with colour noise in the dark.
    public static let digicam = CameraLUTStylize(colourNoise: 0.014, sharpen: 1.4)
    /// A print from an album: grain under a worn, stained paper frame.
    public static let oldPrint = CameraLUTStylize(grain: 0.5, print: 1)

    /// The presets by name, in the order the apps list them.
    public static let named: [(id: String, preset: CameraLUTStylize)] = [
        ("comic", .comic), ("animation", .animation), ("sketch", .sketch), ("watercolor", .watercolor), ("oil", .oil), ("game", .game),
        ("colourSteps", .colourSteps), ("pop", .pop), ("film", .film), ("digicam", .digicam), ("oldPrint", .oldPrint)
    ]

    private static var all: [CameraLUTStylize] { named.map(\.preset) }

    /// PRINT1111: everything is placed in short sides from the canvas origin, so a preview and a full photo match.
    private static let printKernel = try? CIColorKernel(source: """
    \(noise)
    kernel vec4 bokkiPrint(__sample s, vec2 origin, vec2 size, float amount) {
      float shortSide = min(size.x, size.y);
      vec2 u = (destCoord() - origin) / shortSide;
      vec2 hs = size / shortSide * 0.5;
      float wob = (bokkiStyleNoise(u * 9.0) - 0.5) * 0.012 + (bokkiStyleNoise(u * 60.0) - 0.5) * 0.004;
      vec2 q = abs(u - hs) - (hs - vec2(0.06));
      float dist = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - 0.03 + wob;
      float edge = smoothstep(-0.002, 0.002, dist);
      float near = smoothstep(-0.25, 0.0, dist);
      vec3 c = s.rgb;
      float stain = bokkiStyleNoise(u * 3.0 + 7.0) * 0.6 + bokkiStyleNoise(u * 11.0 + 3.0) * 0.4;
      float blot = smoothstep(0.55, 0.8, stain);
      c *= mix(vec3(1.0), vec3(0.93, 0.86, 0.70), 0.25 * blot + 0.35 * near * near);
      c += vec3(0.05, 0.035, 0.012) * near;
      float leak = 1.0 - smoothstep(0.0, 0.75, length(u));
      c += vec3(0.60, 0.26, 0.04) * leak * leak * 0.9;
      float speck = step(0.9975, bokkiStyleHash(floor(u * 420.0)));
      c += vec3(0.5) * speck * bokkiStyleNoise(u * 50.0);
      float col = floor(u.x * 300.0);
      float line = step(0.992, bokkiStyleHash(vec2(col, 3.0))) * smoothstep(0.55, 0.75, bokkiStyleNoise(vec2(col * 0.37, u.y * 2.5)));
      c += vec3(0.22) * line;
      vec3 paper = vec3(0.86, 0.75, 0.50) * (0.9 + 0.2 * bokkiStyleNoise(u * 25.0)) * (1.0 - 0.25 * blot);
      vec2 qo = abs(u - hs) - hs;
      paper *= 1.0 - 0.35 * smoothstep(-0.02, 0.0, max(qo.x, qo.y) + wob);
      c = mix(c, paper, edge);
      return vec4(mix(s.rgb, c, amount), s.a);
    }
    """)
    private static let tapsPerSide = 4

    private static let lock = NSLock()
    nonisolated(unsafe) private static var paints: [UInt32: CIKernel] = [:]
    nonisolated(unsafe) private static var develops: [Bool: CIKernel] = [:]
    nonisolated(unsafe) private static var frame: UInt32 = 0

    private static let noise = """
    float bokkiStyleHash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
    float bokkiStyleNoise(vec2 p) {
      vec2 i = floor(p), f = fract(p);
      f = f * f * (3.0 - 2.0 * f);
      return mix(mix(bokkiStyleHash(i), bokkiStyleHash(i + vec2(1.0, 0.0)), f.x),
                 mix(bokkiStyleHash(i + vec2(0.0, 1.0)), bokkiStyleHash(i + vec2(1.0, 1.0)), f.x), f.y);
    }
    """

    private static let encode = try? CIColorKernel(source: """
    kernel vec4 bokkiStyleEncode(__sample s) { return vec4(pow(clamp(s.rgb, 0.0, 1.0), vec3(1.0 / 2.2)), s.a); }
    """)

    private static let flatten: CIKernel? = {
        let taps = (1...tapsPerSide).flatMap { [$0, -$0] }.map { i in
            """
              t = sample(s, samplerTransform(s, d + step * \(Double(i)))).rgb;
              w = exp(-dot(t - c.rgb, t - c.rgb) * sharpness);
              sum += t * w; total += w;
            """
        }.joined(separator: "\n")
        return try? CIKernel(source: """
        kernel vec4 bokkiStyleFlatten(sampler s, vec2 step, float sharpness) {
          vec2 d = destCoord();
          vec4 c = sample(s, samplerTransform(s, d));
          vec3 sum = c.rgb, t;
          float total = 1.0, w;
        \(taps)
          return vec4(sum / total, c.a);
        }
        """)
    }()

    /// Four overlapping sectors; the calmest sector counts most, so the result keeps edges without blocks.
    private static let kuwahara: CIKernel? = {
        let sectors = [(-1.0, -1.0), (1.0, -1.0), (-1.0, 1.0), (1.0, 1.0)].enumerated().map { index, sign in
            let offsets = [(0.35, 0.35), (1.0, 0.35), (0.35, 1.0), (0.85, 0.85)]
            let reads = offsets.map { x, y in
                """
                  t = sample(s, samplerTransform(s, d + vec2(\(x * sign.0), \(y * sign.1)) * r)).rgb;
                  m += t; q += dot(t, t);
                """
            }.joined(separator: "\n")
            return """
              m = c.rgb; q = dot(c.rgb, c.rgb);
            \(reads)
              m /= 5.0;
              w = q / 5.0 - dot(m, m);
              w = 1.0 / (1.0 + pow(max(w, 0.0) * 180.0, 4.0));
              sum += m * w; total += w; // sector \(index)
            """
        }.joined(separator: "\n")
        return try? CIKernel(source: """
        kernel vec4 bokkiStyleKuwahara(sampler s, float r) {
          vec2 d = destCoord();
          vec4 c = sample(s, samplerTransform(s, d));
          vec3 sum = vec3(0.0), m, t;
          float total = 0.0, q, w;
        \(sectors)
          return vec4(sum / max(total, 0.0001), c.a);
        }
        """)
    }()

    /// Smears along the contour through each pixel, which is what makes a brush stroke's direction visible.
    private static let stroke = try? CIKernel(source: """
    float bokkiStyleLuma(sampler s, vec2 p) { return dot(sample(s, samplerTransform(s, p)).rgb, vec3(0.2126, 0.7152, 0.0722)); }
    kernel vec4 bokkiStyleStroke(sampler s, float r) {
      vec2 d = destCoord();
      vec2 g = vec2(bokkiStyleLuma(s, d + vec2(r, 0.0)) - bokkiStyleLuma(s, d - vec2(r, 0.0)),
                    bokkiStyleLuma(s, d + vec2(0.0, r)) - bokkiStyleLuma(s, d - vec2(0.0, r)));
      vec2 along = normalize(vec2(-g.y, g.x) + vec2(0.0005, 0.0003));
      vec4 c = sample(s, samplerTransform(s, d));
      vec3 sum = c.rgb;
      sum += sample(s, samplerTransform(s, d + along * r)).rgb + sample(s, samplerTransform(s, d - along * r)).rgb;
      sum += sample(s, samplerTransform(s, d + along * r * 2.0)).rgb + sample(s, samplerTransform(s, d - along * r * 2.0)).rgb;
      sum += sample(s, samplerTransform(s, d + along * r * 3.0)).rgb + sample(s, samplerTransform(s, d - along * r * 3.0)).rgb;
      return vec4(sum / 7.0, c.a);
    }
    """)

    private static let edges = try? CIKernel(source: """
    float bokkiStyleLuma(sampler s, vec2 p) { return dot(sample(s, samplerTransform(s, p)).rgb, vec3(0.2126, 0.7152, 0.0722)); }
    kernel vec4 bokkiStyleEdges(sampler s, float r, float low, float high) {
      vec2 d = destCoord();
      float tl = bokkiStyleLuma(s, d + vec2(-r, r)), tc = bokkiStyleLuma(s, d + vec2(0.0, r)), tr = bokkiStyleLuma(s, d + vec2(r, r));
      float ml = bokkiStyleLuma(s, d + vec2(-r, 0.0)), mr = bokkiStyleLuma(s, d + vec2(r, 0.0));
      float bl = bokkiStyleLuma(s, d + vec2(-r, -r)), bc = bokkiStyleLuma(s, d + vec2(0.0, -r)), br = bokkiStyleLuma(s, d + vec2(r, -r));
      float gx = tr + 2.0 * mr + br - tl - 2.0 * ml - bl;
      float gy = tl + 2.0 * tc + tr - bl - 2.0 * bc - br;
      return vec4(vec3(smoothstep(low, high, length(vec2(gx, gy)))), 1.0);
    }
    """)

    private var paintSource: String {
        let usesNoise = bleed > 0 || granulation > 0
        let wander = bleed > 0
            ? "vec2 w = d + vec2(bokkiStyleNoise(u * 9.0) - 0.5, bokkiStyleNoise(u * 9.0 + 37.0) - 0.5) * inking.w;"
            : "vec2 w = d;"
        func stepped(_ value: String, _ scale: String) -> String {
            """
            x = \(value) \(scale);
              \(value) = (floor(x) + smoothstep(0.5 - shape.w, 0.5 + shape.w, fract(x)));
            """
        }
        var body = ""
        if huePoints > 0 {
            body += """
              h -= sin(shape.z * h) / shape.z;
              h -= sin(shape.z * h) / shape.z;   // twice: once only gathers hues right next to each point

            """
        }
        if lightnessSteps > 0 { body += "  \(stepped("Q", "* shape.x"))\n  Q /= shape.x;\n" }
        if chromaStep > 0 { body += "  \(stepped("R", "/ shape.y"))\n  R *= shape.y;\n" }
        if primaries > 0 {
            body += """
              vec2 v = vec2(a, b) / (C0 + 0.000001);
              float wr = smoothstep(0.87, 0.97, dot(v, vec2(0.875, 0.485)));
              float wy = smoothstep(0.87, 0.97, dot(v, vec2(-0.208, 0.978)));
              float wg = smoothstep(0.87, 0.97, dot(v, vec2(-0.743, 0.669)));
              float wb = smoothstep(0.87, 0.97, dot(v, vec2(-0.139, -0.990)));
              float pure = min(wr + wy + wg + wb, 1.0) * smoothstep(0.075, 0.125, C0);
              vec2 toward = wr * vec2(0.875, 0.485) + wy * vec2(-0.208, 0.978) + wg * vec2(-0.743, 0.669) + wb * vec2(-0.139, -0.990);
              h += sin(atan(toward.y, toward.x + 0.000001) - h) * pure * 1.0;
              x = L0 * 2.5;
              float bright = (floor(x) + smoothstep(0.34, 0.66, fract(x)) + 0.35) / 2.5;
              Q = mix(Q, bright, pure);
              R = mix(R, max(R, 0.13) * 1.45, pure);

            """
        }
        if skinKeep > 0 {
            body += """
              float keep = keeps.x * smoothstep(0.57, 0.85, cos(h0 - 1.08)) * (1.0 - smoothstep(0.13, 0.19, C0));
              Q = mix(Q, mix(Q, L0, 0.7), keep); R = mix(R, C0 * tone.x, keep); h = mix(h, h0, keep);

            """
        }
        if skyKeep > 0 {
            body += """
              float open = keeps.y * smoothstep(0.64, 0.9, cos(h0 - 4.28)) * smoothstep(0.42, 0.6, L0);
              Q = mix(Q, L0, open); R = mix(R, C0 * tone.x, open);

            """
        }
        if lift > 0 { body += "  Q = mix(Q, 1.0, tone.y * (1.0 - Q));\n" }
        if impasto > 0 {
            body += """
              float reach = 1.6 / wash.w * 0.0009;
              Q += keeps.z * (dot(sample(base, samplerTransform(base, w + vec2(-reach, reach))).rgb, vec3(0.3))
                - dot(sample(base, samplerTransform(base, w + vec2(reach, -reach))).rgb, vec3(0.3)));

            """
        }
        if halftone > 0 {
            body += """
              vec2 cell = vec2((d.x - origin.x) + (d.y - origin.y), (d.x - origin.x) - (d.y - origin.y)) * inking.z * 0.1125;
              float spot = length(fract(cell) - vec2(0.5));
              Q *= 1.0 - inking.y * (1.0 - smoothstep(-0.06, 0.06, spot - 0.72 * (1.0 - smoothstep(0.25, 0.8, Q))));

            """
        }
        if hatch > 0 {
            body += """
              float pencil = smoothstep(0.0, 0.6, sin((d.x + d.y) * inking.z)) * (1.0 - smoothstep(0.45, 0.85, Q))
                + 0.8 * smoothstep(0.0, 0.6, sin((d.x - d.y) * inking.z * 0.9)) * (1.0 - smoothstep(0.25, 0.55, Q));
              Q *= 1.0 - inking.y * pencil;

            """
        }
        let needsEdge = ink > 0 || pooling > 0 || rim > 0
        if needsEdge { body += "  float edge = sample(lines, samplerTransform(lines, w)).r;\n" }
        if pooling > 0 {
            body += "  float band = sample(shade, samplerTransform(shade, w)).r;\n  Q *= 1.0 - wash.x * band; R *= 1.0 + wash.x * band;\n"
        }
        if rim > 0 { body += "  Q += keeps.w * edge * (1.0 - Q);\n" }
        if paperWhite > 0 { body += "  Q = mix(Q, 1.0, smoothstep(wash.y - 0.14, wash.y, Q));\n" }
        if granulation > 0 {
            body += "  Q += wash.z * (bokkiStyleNoise(u * 420.0) * 0.6 + bokkiStyleNoise(u * 150.0) * 0.4 - 0.5) * (1.0 - Q * 0.6);\n"
        }
        if ink > 0 { body += "  float dark = edge * inking.x;\n  Q *= 1.0 - dark * tone.z;\n  R *= 1.0 - dark;\n" }
        return """
        float bokkiStyleRoot(float x) { return pow(max(x, 0.0), 1.0 / 3.0); }
        \(usesNoise ? Self.noise : "")
        kernel vec4 bokkiStylePaint(sampler base, sampler lines, sampler shade, vec4 shape, vec4 tone, vec4 inking, vec4 wash, vec4 keeps, vec2 origin) {
          vec2 d = destCoord();
          vec2 u = (d - origin) * wash.w;
          \(wander)
          vec4 p = sample(base, samplerTransform(base, w));
          vec3 s = pow(clamp(p.rgb, 0.0, 1.0), vec3(2.2));
          float l = bokkiStyleRoot(0.4122214708 * s.r + 0.5363325363 * s.g + 0.0514459929 * s.b);
          float m = bokkiStyleRoot(0.2119034982 * s.r + 0.6806995451 * s.g + 0.1073969566 * s.b);
          float t = bokkiStyleRoot(0.0883024619 * s.r + 0.2817188376 * s.g + 0.6299787005 * s.b);
          float L0 = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * t;
          float a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * t;
          float b = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * t;
          float C0 = length(vec2(a, b));
          float h0 = atan(b, a + 0.000001);
          float h = h0, Q = L0, R = C0 * tone.x, x;
        \(body)
          a = R * cos(h); b = R * sin(h);
          float ol = Q + 0.3963377774 * a + 0.2158037573 * b;
          float om = Q - 0.1055613458 * a - 0.0638541728 * b;
          float ot = Q - 0.0894841775 * a - 1.2914855480 * b;
          ol = ol * ol * ol; om = om * om * om; ot = ot * ot * ot;
          return vec4(4.0767416621 * ol - 3.3077115913 * om + 0.2309699292 * ot,
                      -1.2684380046 * ol + 2.6097574011 * om - 0.3413193965 * ot,
                      -0.0041960863 * ol - 0.7034186147 * om + 1.7076147010 * ot, p.a);
        }
        """
    }

    private var paint: CIKernel? {
        // The source depends only on which steps are on, not on their values, so sliding a value never recompiles.
        let steps = [huePoints, lightnessSteps, chromaStep, primaries, skinKeep, skyKeep, lift, impasto, halftone, hatch, ink, pooling, rim,
                     paperWhite, granulation, bleed]
        let signature = steps.enumerated().reduce(UInt32(0)) { $0 | (($1.element > 0 ? 1 : 0) << UInt32($1.offset)) }
        if let known = Self.lock.withLock({ Self.paints[signature] }) { return known }
        guard let kernel = try? CIKernel(source: paintSource) else { return nil }
        Self.lock.withLock { Self.paints[signature] = kernel }
        return kernel
    }

    private static func develop(colour: Bool) -> CIKernel? {
        if let known = lock.withLock({ develops[colour] }) { return known }
        let body = colour
            ? "vec3 n = vec3(bokkiStyleNoise(u * 240.0 + seed), bokkiStyleNoise(u * 240.0 + seed + 41.0), bokkiStyleNoise(u * 240.0 + seed + 83.0)) - 0.5;\n"
                + "  float luma = dot(p.rgb, vec3(0.2126, 0.7152, 0.0722));\n"
                + "  p.rgb += amount * n * (1.0 - smoothstep(0.0, 0.35, luma));"
            : "float n = bokkiStyleNoise(u * 520.0 + seed) * 0.6 + bokkiStyleNoise(u * 240.0 + seed) * 0.4 - 0.5;\n"
                + "  float luma = dot(p.rgb, vec3(0.2126, 0.7152, 0.0722));\n"
                + "  p.rgb *= 1.0 + amount * n * (1.2 - smoothstep(0.1, 1.0, sqrt(max(luma, 0.0))));"
        guard let kernel = try? CIKernel(source: """
        \(noise)
        kernel vec4 bokkiStyleDevelop(sampler s, vec2 origin, float scale, vec2 seed, float amount) {
          vec2 d = destCoord();
          vec2 u = (d - origin) * scale;
          vec4 p = sample(s, samplerTransform(s, d));
          \(body)
          return p;
        }
        """) else { return nil }
        lock.withLock { develops[colour] = kernel }
        return kernel
    }

    /// Compiles the kernels off the frame path.
    public static func warmUp() {
        _ = (encode, flatten, kuwahara, stroke, edges)
        for style in all where style.radius > 0 { _ = style.paint }
        _ = develop(colour: true)
        _ = develop(colour: false)
        _ = printKernel
    }

    public func apply(to image: CIImage, canvas: CGRect, amount: Double) -> CIImage {
        guard amount > 0 else { return image }
        let safe = sanitized
        guard safe == self else { return safe.apply(to: image, canvas: canvas, amount: amount) }
        let drawn = radius > 0 ? painted(image, canvas: canvas) : developed(image, canvas: canvas, amount: amount)
        guard let drawn else { return image }
        guard radius > 0, amount < 1 else { return drawn }
        // Intensity mixes with the picture: half a staircase is not half a comic.
        return drawn.applyingFilter("CIDissolveTransition", parameters: [
            kCIInputTargetImageKey: drawn, kCIInputImageKey: image, kCIInputTimeKey: amount
        ]).cropped(to: canvas)
    }

    /// Grain moves on every frame, so it reads as film and not as dirt on the lens. A photo takes one frame of it.
    private func developed(_ image: CIImage, canvas: CGRect, amount: Double) -> CIImage? {
        let short = Double(min(canvas.width, canvas.height))
        let count = Self.lock.withLock { () -> UInt32 in Self.frame &+= 1; return Self.frame }
        let seed = CIVector(x: CGFloat(count % 251) * 7.31, y: CGFloat(count % 241) * 3.17)
        var output = image
        if sharpen > 0 {
            output = output.clampedToExtent()
                .applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: max(0.8, short * 0.0024), kCIInputIntensityKey: sharpen * amount])
                .cropped(to: canvas)
        }
        let origin = CIVector(x: canvas.minX, y: canvas.minY)
        for (strength, colour) in [(grain, false), (colourNoise, true)] where strength > 0 {
            guard let next = Self.develop(colour: colour)?.apply(
                extent: canvas, roiCallback: { _, rect in rect },
                arguments: [output, origin, 1 / short, seed, strength * amount]) else { return nil }
            output = next
        }
        if print > 0, let kernel = Self.printKernel {
            output = kernel.apply(extent: canvas, arguments: [output.cropped(to: canvas), origin,
                                                             CIVector(x: canvas.width, y: canvas.height), print * amount]) ?? output
        }
        return output
    }

    private func painted(_ image: CIImage, canvas: CGRect) -> CIImage? {
        let short = Double(min(canvas.width, canvas.height))
        let scale = min(1, Self.workingShortSide / short)
        let workingShort = short * scale
        let shrink = CGAffineTransform(translationX: -canvas.minX, y: -canvas.minY).scaledBy(x: scale, y: scale)
        let working = CGRect(x: 0, y: 0, width: canvas.width * scale, height: canvas.height * scale)
        guard var flat = Self.encode?.apply(extent: canvas, arguments: [image.cropped(to: canvas)])?
            .transformed(by: shrink).clampedToExtent() else { return nil }
        let reach = radius * workingShort
        func outward(_ margin: Double) -> @Sendable (Int32, CGRect) -> CGRect { { _, r in r.insetBy(dx: -margin, dy: -margin) } }
        if strokes {
            // Sensor noise first: the sectors below would otherwise flip between frames.
            for step in [CIVector(x: 1, y: 0), CIVector(x: 0, y: 1)] {
                guard let next = Self.flatten?.apply(extent: working.insetBy(dx: -8, dy: -8), roiCallback: outward(5),
                                                     arguments: [flat, step, sharpness]) else { return nil }
                flat = next
            }
            guard let calm = Self.kuwahara?.apply(extent: working.insetBy(dx: -reach - 1, dy: -reach - 1), roiCallback: outward(reach + 1),
                                                  arguments: [flat, reach]) else { return nil }
            let along = reach * 0.5
            guard let smeared = Self.stroke?.apply(extent: working, roiCallback: outward(along * 3 + 1),
                                                   arguments: [calm.clampedToExtent(), along]) else { return nil }
            flat = smeared.clampedToExtent()
        } else {
            let tap = reach / Double(Self.tapsPerSide)
            // Two rounds of a separable edge-keeping blur; the second finishes what the first one started.
            for step in [CIVector(x: tap, y: 0), CIVector(x: 0, y: tap), CIVector(x: tap, y: 0), CIVector(x: 0, y: tap)] {
                guard let next = Self.flatten?.apply(extent: working.insetBy(dx: -reach - 1, dy: -reach - 1), roiCallback: outward(reach + 1),
                                                     arguments: [flat, step, sharpness]) else { return nil }
                flat = next
            }
        }
        let grow = shrink.inverted()
        var lines = CIImage.black.cropped(to: working)
        if ink > 0 || pooling > 0 || rim > 0 {
            let r = max(1, workingShort * inkWidth)
            guard let found = Self.edges?.apply(extent: working, roiCallback: outward(r + 1), arguments: [flat, r, inkLow, inkHigh]) else { return nil }
            lines = found
        }
        lines = lines.clampedToExtent()
        // Pigment and shade gather in a band beside the edge, not on a line.
        let band = pooling > 0 ? lines.applyingGaussianBlur(sigma: poolingWidth * workingShort) : lines
        let period = max(3, (halftone > 0 ? halftonePeriod : hatchPeriod) * short)
        let wandering = bleed * short
        let arguments: [Any] = [
            flat.transformed(by: grow), lines.transformed(by: grow), band.transformed(by: grow),
            CIVector(x: lightnessSteps, y: chromaStep, z: huePoints, w: softness),
            CIVector(x: chroma, y: lift, z: inkDarkness, w: 0),
            CIVector(x: ink, y: max(hatch, halftone), z: 2 * .pi / period, w: wandering),
            CIVector(x: pooling, y: paperWhite, z: granulation, w: 1 / short),
            CIVector(x: skinKeep, y: skyKeep, z: impasto, w: rim),
            CIVector(x: canvas.minX, y: canvas.minY)
        ]
        let margin = 3 / scale + wandering + 0.002 * short
        return paint?.apply(extent: canvas, roiCallback: outward(margin), arguments: arguments)
    }
}
