import Foundation
import enum CameraLUTRender.CameraAdaptiveLook
import LUTKit

// RFC0041006: Keep bundled/user LUT loading and durable import paths together.
struct CameraLUTItem: Identifiable, Equatable, Sendable {
    let cube: CubeLUT

    var id: String { cube.descriptor.identifier }
    var name: String { cube.descriptor.name }
    var supportsAdaptiveLook: Bool { CameraAdaptiveLook.supports(cube) }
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
    /// FACEGLOW1102: measuring the face path with no face in front of the camera (`-ShotGuideUITestFakeFace`).
    static let measuredFaces: [CGRect] = CameraPerformanceProbe.enabled && LaunchArguments.has(.uiTestFakeFace)
        ? [CGRect(x: 0.4, y: 0.33, width: 0.2, height: 0.33)] : []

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
        var items = try LiteSignposts.lutLoad { try Self.builtIns() }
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

    static func flag(forIdentifier identifier: String) -> String? {
        CameraLUTPresets.flag(forIdentifier: identifier)
    }

    /// ENGSHARE1102: the list and the cube files are shared with the other BOKKI apps.
    private static func builtIns() throws -> [CameraLUTItem] {
        let directory = (Bundle.main.resourceURL ?? Bundle.main.bundleURL).appendingPathComponent("LUTs", isDirectory: true)
        do {
            return try CameraLUTPresets.load(cubesIn: directory).map { CameraLUTItem(cube: $0) }
        } catch let error as CameraLUTPresetError {
            throw CaptureError.captureFailed(error.localizedDescription)
        }
    }

}
