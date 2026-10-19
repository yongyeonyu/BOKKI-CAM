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

    private static func builtIns() throws -> [CameraLUTItem] {
        let presets = [
            ("teal_punch", "Teal Punch"),
            ("golden_years_film", "Golden Years"),
            ("faded_memories", "Faded Memories"),
            ("night_glow", "Night Glow"),
            ("emerald_film", "Emerald Film")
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
