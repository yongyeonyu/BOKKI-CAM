import CameraLUTCore
import Foundation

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
    // LUTNOCN1031 (user): no Chinese cities, Hong Kong and Macau included. File names stay fixed so a saved
    // selection survives a rename, which is why `hong_kong_*` files are shown as Hanoi and Tokyo.
    // LUTORDER1031 (user): Seoul first, right after the Apple default.
    // LUTGROUP1101 (user): grouped by feel. Each look's generator is named in ShotGuide/LUTs/ATTRIBUTION.md.
    static let cities: [(file: String, name: String)] = [
        // Clean and bright
        ("summer_platform", "Seoul"),
        ("santorini_airy", "Santorini"),
        ("copenhagen_blossom", "Copenhagen"),
        ("night_glow", "Bangkok"),
        // Warm, golden and film
        ("golden_years_film", "Rome"),
        ("pirate_gold", "Paris"),
        ("faded_memories", "Havana"),
        ("marrakech_desert", "Marrakech"),
        // Cinematic: contrast, two-tone grades and deep colour
        ("hero_cinema", "Los Angeles"),
        ("miami_neon", "Miami"),   // FORMULA1102 (user: dramatic neon at night): a formula with no cube file
        ("prague_dusk", "Prague"),
        ("hong_kong_street", "Tokyo"),
        ("hong_kong_90s", "Hanoi"),
        ("kyoto_film", "Kyoto"),   // FORMULA1102: a formula with no cube file
        ("zurich_gold", "Zurich"),   // LUTZURICH1102: a formula with no cube file
        ("barcelona_kodachrome", "Barcelona"),
        ("budapest_bleach", "Budapest"),
        ("bali_infrared", "Bali"),   // user: Cinematic
        ("sydney_print", "Sydney"),   // user: Cinematic. LUTPRINT1101: screen-print poster inks
        // Cool and blue
        ("maldives_vivid", "Maldives"),
        ("oslo_fjord", "Oslo"),
        ("helsinki_blue", "Helsinki"),
        ("stockholm_night", "Stockholm"),
        // Grey, selective colour and monochrome
        ("berlin_gray", "Berlin"),
        ("dublin_green", "Dublin"),
        ("vienna_duotone", "Vienna"),
        ("istanbul_sepia", "Istanbul"),
        ("reykjavik_mono", "Reykjavik"),
        // Art: colour moved by a rule of its own
        ("singapore_neon", "Singapore"),
        ("amsterdam_cross", "Amsterdam"),
        ("dubai_cyber", "Dubai"),
        ("las_vegas_flip", "Las Vegas"),   // FORMULA1102 (user: colour turned right around): a formula with no cube file
        // Styles. STYLIZE1102 (user: comic, animation, sketch, watercolour, oil, 3D game, film, old digital camera)
        ("brussels_comic", "Brussels"),
        ("rio_animation", "Rio"),
        ("florence_sketch", "Florence"),
        ("mumbai_watercolor", "Mumbai"),
        ("mexico_city_oil", "Mexico City"),
        ("montreal_game", "Montreal"),
        ("porto_film", "Porto"),
        ("manila_digicam", "Manila"),
        ("cape_town_steps", "Cape Town"),
        ("new_york_pop", "New York")
    ]

    /// LUTFLAG1031: the flag shown for each city look.
    static let flags: [String: String] = [
        "maldives_vivid": "🇲🇻", "golden_years_film": "🇮🇹", "faded_memories": "🇨🇺", "night_glow": "🇹🇭",
        "vienna_duotone": "🇦🇹", "summer_platform": "🇰🇷", "hong_kong_90s": "🇻🇳", "hong_kong_street": "🇯🇵",
        "hero_cinema": "🇺🇸", "pirate_gold": "🇫🇷", "oslo_fjord": "🇳🇴",
        "copenhagen_blossom": "🇩🇰", "berlin_gray": "🇩🇪", "prague_dusk": "🇨🇿", "singapore_neon": "🇸🇬",
        "helsinki_blue": "🇫🇮", "reykjavik_mono": "🇮🇸", "istanbul_sepia": "🇹🇷",
        "budapest_bleach": "🇭🇺", "dublin_green": "🇮🇪", "santorini_airy": "🇬🇷", "stockholm_night": "🇸🇪",
        "amsterdam_cross": "🇳🇱", "bali_infrared": "🇮🇩", "dubai_cyber": "🇦🇪", "marrakech_desert": "🇲🇦",
        "barcelona_kodachrome": "🇪🇸", "sydney_print": "🇦🇺", "zurich_gold": "🇨🇭",
        "kyoto_film": "🇯🇵", "miami_neon": "🇺🇸", "las_vegas_flip": "🇺🇸", "cape_town_steps": "🇿🇦", "new_york_pop": "🇺🇸", "brussels_comic": "🇧🇪", "rio_animation": "🇧🇷", "florence_sketch": "🇮🇹",
        "mumbai_watercolor": "🇮🇳", "mexico_city_oil": "🇲🇽", "montreal_game": "🇨🇦", "porto_film": "🇵🇹", "manila_digicam": "🇵🇭"
    ]

    /// LUTGROUP1101: the groups in order, as files; the short names the apps show.
    static let groups: [(name: String, files: [String])] = [
        ("Clean", ["summer_platform", "santorini_airy", "copenhagen_blossom", "night_glow"]),
        ("Warm", ["golden_years_film", "pirate_gold", "faded_memories", "marrakech_desert"]),
        ("Cinematic", ["hero_cinema", "miami_neon", "prague_dusk", "hong_kong_street", "hong_kong_90s", "kyoto_film", "zurich_gold",
                       "barcelona_kodachrome", "budapest_bleach", "bali_infrared", "sydney_print"]),
        ("Cool", ["maldives_vivid", "oslo_fjord", "helsinki_blue", "stockholm_night"]),
        ("Mono", ["berlin_gray", "dublin_green", "vienna_duotone", "istanbul_sepia", "reykjavik_mono"]),
        ("Art", ["singapore_neon", "amsterdam_cross", "dubai_cyber", "las_vegas_flip"]),
        ("Styles", ["brussels_comic", "rio_animation", "florence_sketch", "mumbai_watercolor", "mexico_city_oil", "montreal_game",
                    "porto_film", "manila_digicam", "cape_town_steps", "new_york_pop"])
    ]

    public static var groupNames: [String] { groups.map(\.name) }

    /// LUTMERGE1103 (user): looks merged into a close neighbour. A saved selection or a queued take that names one
    /// gets the look it became, not the plain picture.
    static let merged = ["shotguide-lisbon_polaroid": "shotguide-porto_film", "shotguide-quebec_autumn": "shotguide-kyoto_film"]

    public static func currentIdentifier(_ identifier: String) -> String { merged[identifier] ?? identifier }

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
    public static func load(cubesIn directory: URL) throws -> [CubeLUT] {
        // LITE1103: every core parses, one file each.
        let cities = Self.cities
        var parsed = [Result<CubeLUT, Error>?](repeating: nil, count: cities.count)
        parsed.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let out = buffer
            DispatchQueue.concurrentPerform(iterations: cities.count) { index in
                let (file, name) = cities[index]
                out[index] = Result { () throws -> CubeLUT in
                    let identifier = "shotguide-\(file)"
                    let url = directory.appendingPathComponent(file).appendingPathExtension("cube")
                    if !FileManager.default.fileExists(atPath: url.path), CameraLUTRecipe.recipe(forIdentifier: identifier)?.replacesCube == true {
                        return LUTCatalog.identity3D(size: 2, identifier: identifier, name: name)
                    }
                    guard let text = try? String(contentsOf: url, encoding: .utf8) else { throw CameraLUTPresetError.missingCube(name) }
                    return try CubeLUTParser().parse(text, identifier: identifier, name: name, source: .builtIn)
                }
            }
        }
        return [LUTCatalog.identity3D(size: 17)] + (try parsed.map { try $0!.get() })   // LUTRECIPE1102: one look the user tunes, after the cities
            + [LUTCatalog.identity3D(size: 2, identifier: CameraLUTRecipe.customIdentifier, name: "Custom")]
    }
}
