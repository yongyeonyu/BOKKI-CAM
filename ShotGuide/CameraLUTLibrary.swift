import Foundation
import LUTKit

// RFC0041006: Keep bundled/user LUT loading and durable import paths together.
struct CameraLUTItem: Identifiable, Equatable, Sendable {
    let cube: CubeLUT

    var id: String { cube.descriptor.identifier }
    var name: String { cube.descriptor.name }
    var isIdentity: Bool { id == "identity" }
    var isUserImported: Bool { cube.descriptor.source == .userImported }
    /// LUTFORM1101: the look also carries a position-dependent finish (vignette, bloom, …).
    var hasRuntimeFinish: Bool { CameraLUTFinish.finish(forIdentifier: id) != nil }
    /// LUTRECIPE1102: Apple default, or the Custom look nobody has tuned yet.
    var hasNoEffect: Bool {
        isIdentity || (id == CameraLUTRecipe.customIdentifier && CameraLUTRecipe.recipe(forIdentifier: id)?.isIdentity != false)
    }
}

/// LUTFACE1101: whether a look softens itself on faces (bundled colour looks; not mono/print).
enum CameraFaceGuardEnabled {
    static func `for`(_ item: CameraLUTItem) -> Bool {
        CameraLUTFaceGuard.strength(forIdentifier: item.id) != nil
    }
}

struct CameraLUTImportResult: Sendable {
    let items: [CameraLUTItem]
    let importedIdentifier: String
}

actor CameraLUTLibrary {
    private var cached: [CameraLUTItem]?

    func load() throws -> [CameraLUTItem] {
        if let cached { return cached }
        CameraLUTRecipeStore.installSaved()
        var items = try Self.builtIns()
        let directory = try libraryDirectory()
        let urls = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ).filter { $0.pathExtension.lowercased() == "cube" }
        for url in urls.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard let text = try? String(contentsOf: url, encoding: .utf8),
                  let cube = try? CubeLUTParser().parse(
                    text,
                    identifier: "user-\(url.deletingPathExtension().lastPathComponent)",
                    name: url.deletingPathExtension().lastPathComponent,
                    source: .userImported
                  ) else { continue }
            items.append(CameraLUTItem(cube: cube))
        }
        cached = items
        return items
    }

    func importCube(from sourceURL: URL) throws -> CameraLUTImportResult {
        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer { if didAccess { sourceURL.stopAccessingSecurityScopedResource() } }
        guard sourceURL.pathExtension.lowercased() == "cube" else {
            throw CubeLUTError.unsupportedDirective("file_extension")
        }
        let text = try String(contentsOf: sourceURL, encoding: .utf8)
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        _ = try CubeLUTParser().parse(
            text,
            identifier: "user-\(baseName)",
            name: baseName,
            source: .userImported
        )
        let directory = try libraryDirectory()
        var destination = directory.appendingPathComponent("\(baseName).cube")
        var suffix = 2
        while FileManager.default.fileExists(atPath: destination.path) {
            destination = directory.appendingPathComponent("\(baseName)-\(suffix).cube")
            suffix += 1
        }
        guard let data = text.data(using: .utf8) else {
            throw CaptureError.captureFailed("The LUT file could not be saved as UTF-8.")
        }
        try data.write(to: destination, options: .atomic)
        cached = nil
        let items = try load()
        let importedIdentifier = "user-\(destination.deletingPathExtension().lastPathComponent)"
        guard items.contains(where: { $0.id == importedIdentifier }) else {
            throw CaptureError.captureFailed("The imported LUT could not be found in the library.")
        }
        return CameraLUTImportResult(
            items: items,
            importedIdentifier: importedIdentifier
        )
    }

    private func libraryDirectory() throws -> URL {
        let root = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("ShotGuide/LUTs", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    /// LUTFLAG1031: the flag shown on the top-bar LUT icon for each built-in city look.
    private static let flags: [String: String] = [
        "maldives_vivid": "🇲🇻", "golden_years_film": "🇮🇹", "faded_memories": "🇨🇺", "night_glow": "🇹🇭",
        "vienna_duotone": "🇦🇹", "summer_platform": "🇰🇷", "hong_kong_90s": "🇻🇳", "hong_kong_street": "🇯🇵",
        "hero_cinema": "🇺🇸", "pirate_gold": "🇫🇷", "oslo_fjord": "🇳🇴",
        "copenhagen_blossom": "🇩🇰", "berlin_gray": "🇩🇪", "prague_dusk": "🇨🇿", "singapore_neon": "🇸🇬", "quebec_autumn": "🇨🇦", "helsinki_blue": "🇫🇮",
        "reykjavik_mono": "🇮🇸", "istanbul_sepia": "🇹🇷", "budapest_bleach": "🇭🇺", "dublin_green": "🇮🇪", "santorini_airy": "🇬🇷", "stockholm_night": "🇸🇪", "amsterdam_cross": "🇳🇱", "bali_infrared": "🇮🇩", "dubai_cyber": "🇦🇪", "marrakech_desert": "🇲🇦", "lisbon_polaroid": "🇵🇹", "barcelona_kodachrome": "🇪🇸", "sydney_print": "🇦🇺", "zurich_gold": "🇨🇭"
    ]

    static func flag(forIdentifier identifier: String) -> String? {
        guard identifier.hasPrefix("shotguide-") else { return nil }
        return flags[String(identifier.dropFirst("shotguide-".count))]
    }

    private static func builtIns() throws -> [CameraLUTItem] {
        // LUTCITY1031 (user): the app's LUT concept is cities — famous cities and capitals, plus resort
        // destinations (Maldives, Guam, Cebu…) — every built-in look is named after one.
        // File names stay as they were, so a saved selection survives the rename.
        // LUTORDER1031 (user): Seoul first, right after the Apple default.
        let presets = [
            // LUTGROUP1101 (user): looks grouped by feel, Seoul first. Each look's generator is named in
            // ShotGuide/LUTs/ATTRIBUTION.md; file names stay fixed so a saved selection survives.
            // Clean and bright
            ("summer_platform", "Seoul"),
            ("santorini_airy", "Santorini"),
            ("copenhagen_blossom", "Copenhagen"),
            ("maldives_vivid", "Maldives"),
            ("night_glow", "Bangkok"),
            // Warm, golden and film
            ("golden_years_film", "Rome"),
            ("pirate_gold", "Paris"),
            ("faded_memories", "Havana"),
            ("lisbon_polaroid", "Lisbon"),
            ("quebec_autumn", "Quebec"),
            ("marrakech_desert", "Marrakech"),
            ("barcelona_kodachrome", "Barcelona"),
            // Cinematic and night
            ("hero_cinema", "Los Angeles"),
            ("prague_dusk", "Prague"),
            ("singapore_neon", "Singapore"),
            ("hong_kong_street", "Tokyo"),
            ("hong_kong_90s", "Hanoi"),   // LUTNOCN1031: no Chinese cities; file name kept
            ("amsterdam_cross", "Amsterdam"),
            ("dubai_cyber", "Dubai"),
            // Cool and blue
            ("oslo_fjord", "Oslo"),
            ("helsinki_blue", "Helsinki"),
            ("stockholm_night", "Stockholm"),
            // Grey, selective colour and monochrome
            ("berlin_gray", "Berlin"),
            ("dublin_green", "Dublin"),
            ("budapest_bleach", "Budapest"),
            ("vienna_duotone", "Vienna"),
            ("istanbul_sepia", "Istanbul"),
            ("reykjavik_mono", "Reykjavik"),
            // Art
            ("bali_infrared", "Bali"),
            ("sydney_print", "Sydney")   // LUTPRINT1101: screen-print poster inks
        ]
        // LUTRECIPE1102 (user): one look the user tunes, after the cities.
        let custom = CameraLUTItem(cube: LUTCatalog.identity3D(
            size: 2, identifier: CameraLUTRecipe.customIdentifier, name: "Custom"))
        // LUTZURICH1102 (user): a formula with no cube file, with the cool looks.
        let zurich = CameraLUTItem(cube: LUTCatalog.identity3D(size: 2, identifier: "shotguide-zurich_gold", name: "Zurich"))
        var cities = try presets.map { file, name in
            guard let url = Bundle.main.url(forResource: file, withExtension: "cube", subdirectory: "LUTs") else {
                throw CaptureError.captureFailed("Missing built-in LUT: \(name)")
            }
            return CameraLUTItem(cube: try CubeLUTParser().parse(
                String(contentsOf: url, encoding: .utf8),
                identifier: "shotguide-\(file)",
                name: name,
                source: .builtIn
            ))
        }
        cities.insert(zurich, at: cities.firstIndex { $0.id == "shotguide-oslo_fjord" } ?? cities.endIndex)
        return [CameraLUTItem(cube: LUTCatalog.identity3D(size: 17))] + cities + [custom]
    }

}
