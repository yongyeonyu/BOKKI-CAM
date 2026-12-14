import CameraLUTCore
import Foundation
import os

public enum CameraLUTPresetError: Error, Equatable, LocalizedError {
    case missingCube(String)

    public var errorDescription: String? {
        switch self {
        case .missingCube(let name): "Missing built-in LUT: \(name)"
        }
    }
}

/// ENGSHARE1102 (user): the looks every BOKKI app shares. They are tuned in BOKKI CAM and the other apps
/// only read them, so the list, the flags and the cube files have one home.
public enum CameraLUTPresets {
    // LUTCITY1031 (user): the LUT concept is cities — famous cities and capitals, plus resort destinations.
    // LUTNOCN1031 (user): no Chinese cities, Hong Kong and Macau included, in names, files and identifiers alike.
    // RELLUT1123: a renamed file keeps saved selections through `renamed` below.
    // LUTORDER1031 (user): Seoul first, right after the Apple default.
    // LUTGROUP1101 (user): grouped by feel. Each look's generator is named in ShotGuide/LUTs-ATTRIBUTION.md.
    static let cities: [(file: String, name: String)] = [
        // Clean and bright
        ("summer_platform", "Seoul"),
        ("jeju_camellia", "Jeju"),   // LUTJEJU1111: a formula with no cube file
        ("sokcho_backlight", "Sokcho"),   // LUTSOKCHO1130 (user): two tables, photos only (`CameraLUTSplit`)
        ("sapporo_cream", "Sapporo"),   // LUTSAPPORO1111: a formula with no cube file
        ("otaru_snow", "Otaru"),   // LOOKMATCH1114: a formula with no cube file
        ("santorini_airy", "Santorini"),
        ("copenhagen_blossom", "Copenhagen"),
        ("night_glow", "Bangkok"),
        ("jeonju_table", "Jeonju"),   // KR10-2114: a formula with no cube file
        ("gangneung_airy", "Gangneung"),
        // Warm, golden and film
        ("golden_years_film", "Rome"),
        ("pirate_gold", "Paris"),
        ("faded_memories", "Havana"),
        ("marrakech_desert", "Marrakech"),
        ("geoje_warmth", "Geoje"),
        ("suncheon_sunset", "Suncheon"),
        // Cinematic: contrast, two-tone grades and deep colour
        ("hero_cinema", "Los Angeles"),
        ("miami_neon", "Miami"),   // FORMULA1102 (user: dramatic neon at night): a formula with no cube file
        ("prague_dusk", "Prague"),
        ("tokyo_street", "Tokyo"),
        ("hanoi_90s", "Hanoi"),
        ("kyoto_film", "Kyoto"),   // FORMULA1102: a formula with no cube file
        ("zurich_gold", "Zurich"),   // LUTZURICH1102: a formula with no cube file
        ("barcelona_kodachrome", "Barcelona"),
        ("budapest_bleach", "Budapest"),
        ("bali_infrared", "Bali"),   // user: Cinematic
        ("sydney_print", "Sydney"),   // user: Cinematic. LUTPRINT1101: screen-print poster inks
        ("mokpo_moonlit", "Mokpo"),
        ("gyeongju_film", "Gyeongju"),
        ("yeosu_youth", "Yeosu"),
        ("gunsan_vintage", "Gunsan"),
        // Cool and blue
        ("maldives_vivid", "Maldives"),
        ("nice_azure", "Nice"),   // CLOUDY1111: a formula with no cube file
        ("oslo_fjord", "Oslo"),
        ("helsinki_blue", "Helsinki"),
        ("stockholm_night", "Stockholm"),
        ("tromso_night", "Tromso"),   // NIGHT1111: a formula with no cube file
        ("chuncheon_calm", "Chuncheon"),
        ("pohang_dawn", "Pohang"),
        // Grey, selective colour and monochrome
        ("berlin_gray", "Berlin"),
        ("dublin_green", "Dublin"),
        ("vienna_duotone", "Vienna"),
        ("istanbul_sepia", "Istanbul"),
        ("reykjavik_mono", "Reykjavik"),
        ("athens_white", "Athens"),   // LUTSTEP1111: high performance, formulas with no cube file
        ("edinburgh_black", "Edinburgh"),
        ("london_grey", "London"),
        // Art: colour moved by a rule of its own
        ("singapore_neon", "Singapore"),
        ("amsterdam_cross", "Amsterdam"),
        ("dubai_cyber", "Dubai"),
        ("las_vegas_flip", "Las Vegas"),   // FORMULA1102 (user: colour turned right around): a formula with no cube file
        ("seville_tiles", "Seville"),   // LUTSTEP1111
        ("marseille_fold", "Marseille"),
        // Styles. STYLIZE1102 (user: comic, animation, sketch, watercolour, oil, 3D game, film, old digital camera)
        ("brussels_comic", "Brussels"),
        ("rio_animation", "Rio"),
        ("florence_sketch", "Florence"),
        ("mumbai_watercolor", "Mumbai"),
        ("mexico_city_oil", "Mexico City"),
        ("montreal_game", "Montreal"),
        ("porto_film", "Porto"),
        ("manila_digicam", "Manila"),
        ("naples_print", "Naples"),   // PRINT1111: photos only
        ("cape_town_steps", "Cape Town"),
        ("new_york_pop", "New York")
    ]

    /// LUTFLAG1031: the flag shown for each city look.
    static let flags: [String: String] = [
        "maldives_vivid": "🇲🇻", "golden_years_film": "🇮🇹", "faded_memories": "🇨🇺", "night_glow": "🇹🇭",
        "vienna_duotone": "🇦🇹", "summer_platform": "🇰🇷", "jeju_camellia": "🇰🇷", "sokcho_backlight": "🇰🇷", "sapporo_cream": "🇯🇵", "otaru_snow": "🇯🇵", "hanoi_90s": "🇻🇳", "tokyo_street": "🇯🇵",
        "hero_cinema": "🇺🇸", "pirate_gold": "🇫🇷", "oslo_fjord": "🇳🇴",
        "copenhagen_blossom": "🇩🇰", "berlin_gray": "🇩🇪", "prague_dusk": "🇨🇿", "singapore_neon": "🇸🇬",
        "helsinki_blue": "🇫🇮", "reykjavik_mono": "🇮🇸", "istanbul_sepia": "🇹🇷",
        "budapest_bleach": "🇭🇺", "dublin_green": "🇮🇪", "santorini_airy": "🇬🇷", "stockholm_night": "🇸🇪",
        "amsterdam_cross": "🇳🇱", "bali_infrared": "🇮🇩", "dubai_cyber": "🇦🇪", "marrakech_desert": "🇲🇦",
        "barcelona_kodachrome": "🇪🇸", "sydney_print": "🇦🇺", "zurich_gold": "🇨🇭",
        "kyoto_film": "🇯🇵", "miami_neon": "🇺🇸", "las_vegas_flip": "🇺🇸", "cape_town_steps": "🇿🇦", "new_york_pop": "🇺🇸", "brussels_comic": "🇧🇪", "rio_animation": "🇧🇷", "florence_sketch": "🇮🇹",
        "nice_azure": "🇫🇷", "tromso_night": "🇳🇴", "naples_print": "🇮🇹", "athens_white": "🇬🇷", "edinburgh_black": "🇬🇧", "london_grey": "🇬🇧", "seville_tiles": "🇪🇸", "marseille_fold": "🇫🇷",
        "mumbai_watercolor": "🇮🇳", "mexico_city_oil": "🇲🇽", "montreal_game": "🇨🇦", "porto_film": "🇵🇹", "manila_digicam": "🇵🇭",
        "jeonju_table": "🇰🇷", "gangneung_airy": "🇰🇷", "geoje_warmth": "🇰🇷", "suncheon_sunset": "🇰🇷",
        "mokpo_moonlit": "🇰🇷", "gyeongju_film": "🇰🇷", "yeosu_youth": "🇰🇷", "gunsan_vintage": "🇰🇷",
        "chuncheon_calm": "🇰🇷", "pohang_dawn": "🇰🇷"
    ]

    /// LUTGROUP1101: the groups in order, as files; the short names the apps show.
    static let groups: [(name: String, files: [String])] = [
        ("Clean", ["summer_platform", "jeju_camellia", "sokcho_backlight", "sapporo_cream", "otaru_snow", "santorini_airy", "copenhagen_blossom", "night_glow", "jeonju_table", "gangneung_airy"]),
        ("Warm", ["golden_years_film", "pirate_gold", "faded_memories", "marrakech_desert", "geoje_warmth", "suncheon_sunset"]),
        ("Cinematic", ["hero_cinema", "miami_neon", "prague_dusk", "tokyo_street", "hanoi_90s", "kyoto_film", "zurich_gold",
                       "barcelona_kodachrome", "budapest_bleach", "bali_infrared", "sydney_print",
                       "mokpo_moonlit", "gyeongju_film", "yeosu_youth", "gunsan_vintage"]),
        ("Cool", ["maldives_vivid", "nice_azure", "oslo_fjord", "helsinki_blue", "stockholm_night", "tromso_night", "chuncheon_calm", "pohang_dawn"]),
        ("Mono", ["berlin_gray", "dublin_green", "vienna_duotone", "istanbul_sepia", "reykjavik_mono",
                  "athens_white", "edinburgh_black", "london_grey"]),
        ("Art", ["singapore_neon", "amsterdam_cross", "dubai_cyber", "las_vegas_flip", "seville_tiles", "marseille_fold"]),
        ("Styles", ["brussels_comic", "rio_animation", "florence_sketch", "mumbai_watercolor", "mexico_city_oil", "montreal_game",
                    "porto_film", "manila_digicam", "naples_print", "cape_town_steps", "new_york_pop"])
    ]

    public static var groupNames: [String] { groups.map(\.name) }

    /// PHOTOONLY1111 (user): looks that are not applied to video. Their finish is fixed to the picture: a print's frame
    /// and dust would sit still over moving video. LUTSOKCHO1130: a two-table look divides each picture on its own, so
    /// the edge between its two parts would move from frame to frame.
    static let photoOnly: Set<String> = ["shotguide-naples_print", "shotguide-sokcho_backlight"]

    public static func isPhotoOnly(_ identifier: String) -> Bool {
        photoOnly.contains(CameraLUTRecipe.baseIdentifier(identifier))
    }

    /// LUTMERGE1103 (user): looks merged into a close neighbour. A saved selection or a queued take that names one
    /// gets the look it became, not the plain picture.
    static let merged = ["shotguide-lisbon_polaroid": "shotguide-porto_film", "shotguide-quebec_autumn": "shotguide-kyoto_film"]

    /// RELLUT1123 (user, LUTNOCN1031): looks whose file was renamed so no identifier names a Chinese city. The look
    /// itself is unchanged; a saved selection, profile, region or queued take that names the old identifier gets it.
    static let renamed = ["shotguide-hong_kong_street": "shotguide-tokyo_street", "shotguide-hong_kong_90s": "shotguide-hanoi_90s"]

    /// The identifier a stored one stands for today: merged and renamed looks lead to the look they became.
    public static func currentIdentifier(_ identifier: String) -> String { merged[identifier] ?? renamed[identifier] ?? identifier }

    public static func group(forIdentifier identifier: String) -> String? {
        guard identifier.hasPrefix("shotguide-") else { return nil }
        let file = String(identifier.dropFirst("shotguide-".count))
        return groups.first { $0.files.contains(file) }?.name
    }

    public static func flag(forIdentifier identifier: String) -> String? {
        guard identifier.hasPrefix("shotguide-") else { return nil }
        return flags[String(identifier.dropFirst("shotguide-".count))]
    }

    /// Identity, the cities in order, then the look the user tunes. `directory` holds the `.cube` files.
    /// A look that is a formula with no cube file gets a cube that only names it.
    /// One missing or unreadable cube is left out (logged, and kept in `lastSkippedCubes`) instead of
    /// failing the whole library. Kept `throws` for existing callers; it no longer throws.
    public static func load(cubesIn directory: URL) throws -> [CubeLUT] {
        load(cubesIn: directory, onSkipped: nil)
    }

    /// The bundled looks left out by the last `load`, as look name → reason. Empty when all loaded.
    public static var lastSkippedCubes: [String: String] { skippedLock.withLock { skipped } }
    private static let skippedLock = NSLock()
    nonisolated(unsafe) private static var skipped: [String: String] = [:]
    private static let logger = Logger(subsystem: "com.bokki.cameralutkit", category: "presets")

    /// `load(cubesIn:)`, telling `onSkipped` (look name, error) about each bundled cube left out.
    public static func load(cubesIn directory: URL, onSkipped: ((String, Error) -> Void)?) -> [CubeLUT] {
        // LITE1103: every core parses, one file each. LUTSTEP1111: high-performance looks are listed only where they run.
        let cities = Self.cities.filter { city in
            CameraLUTHighPerformance.isEnabled || CameraLUTRecipe.recipe(forIdentifier: "shotguide-" + city.file)?.isStepped != true
        }
        var parsed = [Result<CubeLUT, Error>?](repeating: nil, count: cities.count)
        parsed.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let out = buffer
            DispatchQueue.concurrentPerform(iterations: cities.count) { index in
                let (file, name) = cities[index]
                out[index] = Result { () throws -> CubeLUT in
                    let identifier = "shotguide-\(file)"
                    let url = directory.appendingPathComponent(file).appendingPathExtension("cube")
                    if !FileManager.default.fileExists(atPath: url.path), !FileManager.default.fileExists(atPath: url.deletingPathExtension().appendingPathExtension(CubeLUTBinary.fileExtension).path), CameraLUTRecipe.recipe(forIdentifier: identifier)?.replacesCube == true {
                        return LUTCatalog.identity3D(size: 2, identifier: identifier, name: name)
                    }
                    // PERF1117: the packed file first; the text cube remains the fallback and the user-import format.
                    let packed = url.deletingPathExtension().appendingPathExtension(CubeLUTBinary.fileExtension)
                    if let data = try? Data(contentsOf: packed, options: .mappedIfSafe) {
                        return try CubeLUTBinary.decode(data, identifier: identifier, name: name, source: .builtIn)
                    }
                    guard let text = try? String(contentsOf: url, encoding: .utf8) else { throw CameraLUTPresetError.missingCube(name) }
                    return try CubeLUTParser().parse(text, identifier: identifier, name: name, source: .builtIn)
                }
            }
        }
        var loaded: [CubeLUT] = []
        var left: [String: String] = [:]
        for (index, result) in parsed.enumerated() {
            switch result! {
            case .success(let cube): loaded.append(cube)
            case .failure(let error):
                let name = cities[index].name
                left[name] = String(describing: error)
                logger.error("Bundled LUT \(name, privacy: .public) left out: \(String(describing: error), privacy: .public)")
                onSkipped?(name, error)
            }
        }
        // LUTSOKCHO1130: the second table of a two-table look. Without it the look is an ordinary one.
        for file in CameraLUTSplit.loadBacks(from: directory) {
            left[file] = "second table missing"
            logger.error("Bundled LUT table \(file, privacy: .public) left out")
        }
        skippedLock.withLock { skipped = left }
        return [LUTCatalog.identity3D(size: 17)] + loaded   // LUTRECIPE1102: one look the user tunes, after the cities
            + [LUTCatalog.identity3D(size: 2, identifier: CameraLUTRecipe.customIdentifier, name: "Custom")]
    }
}
