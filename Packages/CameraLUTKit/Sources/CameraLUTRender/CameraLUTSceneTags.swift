import Foundation

/// SCENETAGS1214 (비야 브리지 20261208-2128, 대표 승인 A안):
/// Canonical scene-tag table for every bundled look (3 shooting situations per look,
/// 1-3 words each, <= 18 characters, sentence-cased, no mood or colour group names).
/// Adding a new city look requires adding 3 scene tags here (`CameraLUTSceneTagsTests`).
public extension CameraLUTPresets {
    static let sceneTags: [String: [String]] = [
        // Clean (10)
        "summer_platform": ["City", "Street", "Everyday"],
        "jeju_camellia": ["Nature", "Garden", "Daylight"],
        "sokcho_backlight": ["Backlight", "Portrait", "Window light"],
        "sapporo_cream": ["Cafe", "Portrait", "Soft daylight"],
        "otaru_snow": ["Snow", "Winter", "Bright daylight"],
        "santorini_airy": ["Coast", "Architecture", "Sunny day"],
        "copenhagen_blossom": ["Spring", "Blossoms", "Portrait"],
        "night_glow": ["Night", "City lights", "Night street"],
        "jeonju_table": ["Food", "Cafe", "Everyday"],
        "gangneung_airy": ["Daylight", "Portrait", "Outdoor"],
        // Warm (6)
        "golden_years_film": ["Golden hour", "Travel", "Street"],
        "pirate_gold": ["Sunset", "Architecture", "Travel"],
        "faded_memories": ["Old town", "Afternoon", "Travel"],
        "marrakech_desert": ["Desert", "Sunlight", "Travel"],
        "geoje_warmth": ["Daylight", "Travel", "Outdoor"],
        "suncheon_sunset": ["Sunset", "Portrait", "Vlog"],
        // Cinematic (15)
        "hero_cinema": ["Street", "Urban", "Action"],
        "miami_neon": ["Night", "Neon signs", "City street"],
        "prague_dusk": ["Dusk", "Old town", "Evening"],
        "tokyo_street": ["Night", "City street", "Rainy night"],
        "hanoi_90s": ["Alley", "Night market", "Street"],
        "kyoto_film": ["Autumn", "Shrine", "Walk"],
        "zurich_gold": ["Evening", "Cityscape", "Lakeside"],
        "barcelona_kodachrome": ["Daylight", "Plaza", "Travel"],
        "budapest_bleach": ["Architecture", "Overcast", "Street"],
        "bali_infrared": ["Foliage", "Park", "Landscape"],
        "sydney_print": ["Poster", "Architecture", "Daylight"],
        "mokpo_moonlit": ["Night", "Night walk", "Streetlights"],
        "gyeongju_film": ["Memory", "Quiet street", "Afternoon"],
        "yeosu_youth": ["Summer", "Seaside", "Day trip"],
        "gunsan_vintage": ["Alley", "Old town", "Walk"],
        // Cool (8)
        "maldives_vivid": ["Beach", "Ocean", "Sunny day"],
        "nice_azure": ["Coast", "Cloudy day", "Seaside"],
        "oslo_fjord": ["Landscape", "Waterfront", "Overcast"],
        "helsinki_blue": ["Winter", "Twilight", "Cityscape"],
        "stockholm_night": ["Night", "Waterfront", "Evening"],
        "tromso_night": ["Night", "Winter", "Aurora"],
        "chuncheon_calm": ["City", "Overcast", "Quiet street"],
        "pohang_dawn": ["Dawn", "Morning fog", "Coast"],
        // Mono (8)
        "berlin_gray": ["Street", "Urban", "Portrait"],
        "dublin_green": ["Park", "Forest", "Rainy day"],
        "vienna_duotone": ["Architecture", "Museum", "Indoor"],
        "istanbul_sepia": ["Old town", "Market", "Heritage"],
        "reykjavik_mono": ["Landscape", "Street", "Portrait"],
        "athens_white": ["Minimal", "Bright daylight", "Architecture"],
        "edinburgh_black": ["Shadow", "Architecture", "Overcast"],
        "london_grey": ["Cloudy day", "Street", "Rainy day"],
        // Art (6)
        "singapore_neon": ["Night", "Neon signs", "Skyline"],
        "amsterdam_cross": ["Canal", "Festival", "Street"],
        "dubai_cyber": ["Night", "Skyline", "Modern building"],
        "las_vegas_flip": ["Night", "Stage", "Signage"],
        "seville_tiles": ["Pattern", "Plaza", "Architecture"],
        "marseille_fold": ["Harbor", "Seaside", "Sunny day"],
        // Styles (11)
        "brussels_comic": ["Street", "Portrait", "Everyday"],
        "rio_animation": ["Outdoor", "Daylight", "Travel"],
        "florence_sketch": ["Architecture", "Still life", "Cafe"],
        "mumbai_watercolor": ["Landscape", "Garden", "Travel"],
        "mexico_city_oil": ["Still life", "Landscape", "Portrait"],
        "montreal_game": ["City", "Architecture", "Street"],
        "porto_film": ["Daylight", "Travel", "Street"],
        "manila_digicam": ["Snapshot", "Night", "Friends"],
        "naples_print": ["Album", "Travel", "Still life"],
        "cape_town_steps": ["Landscape", "Coast", "Poster"],
        "new_york_pop": ["Street", "Signage", "Portrait"]
    ]

    /// Returns the 3 canonical scene tags for a bundled look identifier (`shotguide-<file>` or `<file>`).
    /// Resolves merged/renamed identifiers automatically; returns `[]` for unknown/user looks.
    static func sceneTags(for identifier: String) -> [String] {
        let resolved = currentIdentifier(identifier)
        let key = resolved.hasPrefix("shotguide-")
            ? String(resolved.dropFirst("shotguide-".count))
            : resolved
        return sceneTags[key] ?? []
    }
}
