import Foundation

/// RAWRECIPE1122: how one RAW was developed, small enough to travel inside the result file. BOKKI CAM
/// writes it when it develops a Natural shot; BOKKI Filter reads it to open the DNG with the same
/// values and writes its own when it exports. Names of engines, stack modes and LUTs are plain
/// strings here (this package knows nothing of the render engine): `RawDevelopEngine.rawValue`,
/// `RawBurstStackMode.rawValue` and the LUT descriptor's identifier.
public struct RawDevelopRecipe: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public enum Author: String, Codable, Sendable {
        case cam, filter
    }

    public var version: Int
    public var author: Author
    /// Pairs the result with its DNG (`RawDevelopHandover.captureKey`). Empty when unknown.
    public var captureKey: String
    public var engine: String
    public var exposureEV: Double
    /// Film highlight shoulder, 0...1.
    public var highlightRolloff: Double
    /// Film grain, 0...1.
    public var grain: Double
    public var stackMode: String
    /// Frames that went into the result; 1 for a single frame.
    public var stackedFrameCount: Int
    /// Nil or empty: no LUT.
    public var lutIdentifier: String?
    public var lutIntensity: Double

    public init(
        author: Author, captureKey: String = "", engine: String, exposureEV: Double = 0, highlightRolloff: Double = 0.5,
        grain: Double = 0, stackMode: String = "off", stackedFrameCount: Int = 1, lutIdentifier: String? = nil,
        lutIntensity: Double = 1
    ) {
        version = Self.currentVersion
        self.author = author
        self.captureKey = captureKey
        self.engine = engine
        self.exposureEV = Self.clamped(exposureEV, -8...8, fallback: 0)
        self.highlightRolloff = Self.clamped(highlightRolloff, 0...1, fallback: 0.5)
        self.grain = Self.clamped(grain, 0...1, fallback: 0)
        self.stackMode = stackMode.isEmpty ? "off" : stackMode
        self.stackedFrameCount = min(max(stackedFrameCount, 1), 16)
        self.lutIdentifier = lutIdentifier.flatMap { $0.isEmpty ? nil : $0 }
        self.lutIntensity = Self.clamped(lutIntensity, 0...1, fallback: 1)
    }

    private enum CodingKeys: String, CodingKey {
        case version = "v", author = "by", captureKey = "key", engine, exposureEV = "ev", highlightRolloff = "rolloff"
        case grain, stackMode = "stack", stackedFrameCount = "frames", lutIdentifier = "lut", lutIntensity = "lutAmount"
    }

    /// A recipe from a newer app still opens: unknown keys are skipped and missing ones take the
    /// defaults. Only the engine is required.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            author: (try? c.decode(Author.self, forKey: .author)) ?? .cam,
            captureKey: (try? c.decode(String.self, forKey: .captureKey)) ?? "",
            engine: try c.decode(String.self, forKey: .engine),
            exposureEV: (try? c.decode(Double.self, forKey: .exposureEV)) ?? 0,
            highlightRolloff: (try? c.decode(Double.self, forKey: .highlightRolloff)) ?? 0.5,
            grain: (try? c.decode(Double.self, forKey: .grain)) ?? 0,
            stackMode: (try? c.decode(String.self, forKey: .stackMode)) ?? "off",
            stackedFrameCount: (try? c.decode(Int.self, forKey: .stackedFrameCount)) ?? 1,
            lutIdentifier: try? c.decode(String.self, forKey: .lutIdentifier),
            lutIntensity: (try? c.decode(Double.self, forKey: .lutIntensity)) ?? 1)
        version = (try? c.decode(Int.self, forKey: .version)) ?? Self.currentVersion
    }

    private static func clamped(_ value: Double, _ range: ClosedRange<Double>, fallback: Double) -> Double {
        value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : fallback
    }
}

/// RAWRECIPE1122: how the DNG, the developed picture and the recipe find each other between the two
/// apps without being mistaken for one another in the photo library.
///
/// - The DNG and the result are separate library items. The result is HEIC or JPEG and carries the
///   recipe in its Exif user comment (`comment(for:)`); the DNG carries none.
/// - Both keep the capture time of the same exposure, so `captureKey` is equal for the pair and for
///   nothing else taken by that camera.
/// - `kind(uniformTypeIdentifier:filename:)` tells the two apart before any file is downloaded.
public enum RawDevelopHandover {
    public static let commentPrefix = "bokki-recipe:"
    /// The side file's extension where files, not library items, are handed over (`IMG_0001.bokki.json`).
    public static let sidecarSuffix = ".bokki.json"

    public enum Kind: String, Sendable {
        /// A RAW original: develop it, never offer it as a finished picture.
        case original
        /// A developed picture: open it as it is, or follow its recipe back to the original.
        case result
        case recipe
        case other
    }

    public static func kind(uniformTypeIdentifier: String?, filename: String) -> Kind {
        let name = filename.lowercased()
        if name.hasSuffix(sidecarSuffix) { return .recipe }
        let type = uniformTypeIdentifier?.lowercased() ?? ""
        if type == "com.adobe.raw-image" || name.hasSuffix(".dng") { return .original }
        let resultTypes = ["public.heic", "public.heif", "public.jpeg"]
        if resultTypes.contains(type) || [".heic", ".heif", ".jpg", ".jpeg"].contains(where: name.hasSuffix) { return .result }
        return .other
    }

    /// Exif `DateTimeOriginal` ("2026:11:22 10:15:30") and `SubsecTimeOriginal` of the exposure, joined.
    /// Empty when there is no capture time, which pairs with nothing.
    public static func captureKey(dateTimeOriginal: String?, subsecond: String?) -> String {
        let digits = (dateTimeOriginal ?? "").filter(\.isNumber)
        guard digits.count == 14 else { return "" }
        let fraction = (subsecond ?? "").filter(\.isNumber)
        return fraction.isEmpty ? digits : "\(digits).\(fraction)"
    }

    /// The original a result came from, among the keys of the RAW files at hand.
    public static func original<ID>(for recipe: RawDevelopRecipe, among originals: [(id: ID, captureKey: String)]) -> ID? {
        guard !recipe.captureKey.isEmpty else { return nil }
        let matches = originals.filter { $0.captureKey == recipe.captureKey }
        return matches.count == 1 ? matches[0].id : nil
    }

    public static func encoded(_ recipe: RawDevelopRecipe) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(recipe)
    }

    public static func decoded(_ data: Data) -> RawDevelopRecipe? {
        guard data.count <= 16_384 else { return nil }
        return try? JSONDecoder().decode(RawDevelopRecipe.self, from: data)
    }

    /// The text for the result's Exif user comment.
    public static func comment(for recipe: RawDevelopRecipe) -> String? {
        encoded(recipe).flatMap { String(data: $0, encoding: .utf8) }.map { commentPrefix + $0 }
    }

    /// Nil for any comment that is not a recipe, so a picture from another camera reads as "no recipe".
    public static func recipe(fromComment comment: String?) -> RawDevelopRecipe? {
        guard let comment, comment.hasPrefix(commentPrefix),
              let data = comment.dropFirst(commentPrefix.count).data(using: .utf8) else { return nil }
        return decoded(data)
    }

    public static func sidecarFilename(forOriginal filename: String) -> String {
        let stem = (filename as NSString).deletingPathExtension
        return (stem.isEmpty ? "recipe" : stem) + sidecarSuffix
    }
}
