import Foundation
import LUTKit

// RFC0041006: Keep bundled/user LUT loading and durable import paths together.
struct CameraLUTItem: Identifiable, Equatable, Sendable {
    let cube: CubeLUT

    var id: String { cube.descriptor.identifier }
    var name: String { cube.descriptor.name }
    var isIdentity: Bool { id == "identity" }
    var isUserImported: Bool { cube.descriptor.source == .userImported }
}

struct CameraLUTImportResult: Sendable {
    let items: [CameraLUTItem]
    let importedIdentifier: String
}

actor CameraLUTLibrary {
    private var cached: [CameraLUTItem]?

    func load() throws -> [CameraLUTItem] {
        if let cached { return cached }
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
        "reykjavik_mono": "🇮🇸", "istanbul_sepia": "🇹🇷", "budapest_bleach": "🇭🇺", "dublin_green": "🇮🇪", "santorini_airy": "🇬🇷", "stockholm_night": "🇸🇪", "amsterdam_cross": "🇳🇱", "bali_infrared": "🇮🇩", "dubai_cyber": "🇦🇪", "marrakech_desert": "🇲🇦", "lisbon_polaroid": "🇵🇹", "barcelona_kodachrome": "🇪🇸"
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
            ("summer_platform", "Seoul"),
            ("maldives_vivid", "Maldives"),
            ("golden_years_film", "Rome"),
            ("faded_memories", "Havana"),
            ("night_glow", "Bangkok"),
            ("vienna_duotone", "Vienna"),
            // In-house looks (Seoul included): Scripts/generate_summer_platform_lut.py,
            // generate_hong_kong_90s_lut.py, generate_blockbuster_luts.py, generate_oslo_lut.py, generate_copenhagen_lut.py.
            // LUTNOCN1031 (user): no Chinese cities — the 90s green-film look is named Hanoi; file name kept so a
            // saved selection survives.
            ("hong_kong_90s", "Hanoi"),
            ("hong_kong_street", "Tokyo"),
            ("hero_cinema", "Los Angeles"),
            ("pirate_gold", "Paris"),
            ("oslo_fjord", "Oslo"),
            ("copenhagen_blossom", "Copenhagen"),
            // LUTGRAY1031: only red, yellow, green and blue kept, the rest grey — Scripts/generate_berlin_lut.py.
            ("berlin_gray", "Berlin"),
            // LUTPRG1031 / LUTSGP1031: from the user's reference stills — Scripts/generate_prague_lut.py
            // (low-key romantic teal/coral), generate_singapore_lut.py (night neon, amber + magenta).
            ("prague_dusk", "Prague"),
            ("singapore_neon", "Singapore"),
            // LUTQBC1031: peak autumn foliage from the user's reference stills — Scripts/generate_quebec_lut.py.
            ("quebec_autumn", "Quebec"),
            // LUTBLU1031: cold look with the blue family emphasised — Scripts/generate_helsinki_lut.py.
            ("helsinki_blue", "Helsinki"),
            // LUTWORLD1031: twelve looks that fill the remaining gaps — Scripts/generate_world_luts.py.
            ("reykjavik_mono", "Reykjavik"),
            ("istanbul_sepia", "Istanbul"),
            ("budapest_bleach", "Budapest"),
            ("dublin_green", "Dublin"),
            ("santorini_airy", "Santorini"),
            ("stockholm_night", "Stockholm"),
            ("amsterdam_cross", "Amsterdam"),
            ("bali_infrared", "Bali"),
            ("dubai_cyber", "Dubai"),
            ("marrakech_desert", "Marrakech"),
            ("lisbon_polaroid", "Lisbon"),
            ("barcelona_kodachrome", "Barcelona")
        ]
        return [CameraLUTItem(cube: LUTCatalog.identity3D(size: 17))] + (try presets.map { file, name in
            guard let url = Bundle.main.url(forResource: file, withExtension: "cube", subdirectory: "LUTs") else {
                throw CaptureError.captureFailed("Missing built-in LUT: \(name)")
            }
            return CameraLUTItem(cube: try CubeLUTParser().parse(
                String(contentsOf: url, encoding: .utf8),
                identifier: "shotguide-\(file)",
                name: name,
                source: .builtIn
            ))
        })
    }

}
