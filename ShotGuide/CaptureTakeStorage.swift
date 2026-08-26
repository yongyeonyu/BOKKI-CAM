import Foundation

struct CaptureTakeStorageSelection: Equatable, Sendable {
    let isExternal: Bool
    let displayName: String
}

enum CaptureTakeStorage {
    private static let bookmarkKey = "camera.capture.externalFolderBookmark"

    static func selection(defaults: UserDefaults = .standard) -> CaptureTakeStorageSelection {
        guard let url = try? resolveExternalFolder(defaults: defaults) else {
            return CaptureTakeStorageSelection(isExternal: false, displayName: "App")
        }
        return CaptureTakeStorageSelection(isExternal: true, displayName: url.lastPathComponent)
    }

    static func selectExternalFolder(
        _ url: URL,
        defaults: UserDefaults = .standard
    ) throws -> CaptureTakeStorageSelection {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        let bookmark = try url.bookmarkData(
            options: .minimalBookmark,
            includingResourceValuesForKeys: [.isDirectoryKey, .nameKey],
            relativeTo: nil
        )
        defaults.set(bookmark, forKey: bookmarkKey)
        return CaptureTakeStorageSelection(isExternal: true, displayName: url.lastPathComponent)
    }

    static func reset(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: bookmarkKey)
    }

    /// Recording always finishes in Application Support so AVAssetWriter is
    /// never blocked by a cloud file provider. A completed take is copied to
    /// the selected Files folder afterward while the app-owned original stays
    /// available for recovery.
    static func exportCompletedTake(
        containing sourceFileURL: URL,
        additionalFiles: [URL] = [],
        defaults: UserDefaults = .standard
    ) throws -> URL {
        guard let externalFolder = try resolveExternalFolder(defaults: defaults) else {
            return sourceFileURL.deletingLastPathComponent()
        }

        let accessed = externalFolder.startAccessingSecurityScopedResource()
        guard accessed else {
            throw CocoaError(.fileReadNoPermission)
        }
        defer { externalFolder.stopAccessingSecurityScopedResource() }

        let sourceDirectory = sourceFileURL.deletingLastPathComponent()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(
            atPath: sourceDirectory.path,
            isDirectory: &isDirectory
        ), isDirectory.boolValue else {
            throw CocoaError(.fileNoSuchFile)
        }

        let root = externalFolder.appendingPathComponent("ShotGuide Dual Captures", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let destination = uniqueDestination(
            in: root,
            preferredName: sourceDirectory.lastPathComponent
        )
        let staging = root.appendingPathComponent(".partial-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.copyItem(at: sourceDirectory, to: staging)
            for source in additionalFiles {
                let standardizedSource = source.standardizedFileURL
                guard standardizedSource.deletingLastPathComponent() != sourceDirectory.standardizedFileURL,
                      FileManager.default.fileExists(atPath: standardizedSource.path) else { continue }
                let destination = uniqueFileDestination(
                    in: staging,
                    preferredName: standardizedSource.lastPathComponent
                )
                try FileManager.default.copyItem(at: standardizedSource, to: destination)
            }
            try FileManager.default.moveItem(at: staging, to: destination)
            return destination
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }

    private static func resolveExternalFolder(
        defaults: UserDefaults
    ) throws -> URL? {
        guard let data = defaults.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        let url = try URL(
            resolvingBookmarkData: data,
            options: [.withoutUI],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        )
        if stale {
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
            }
            let refreshed = try url.bookmarkData(
                options: .minimalBookmark,
                includingResourceValuesForKeys: [.isDirectoryKey, .nameKey],
                relativeTo: nil
            )
            defaults.set(refreshed, forKey: bookmarkKey)
        }
        return url
    }

    private static func uniqueDestination(in root: URL, preferredName: String) -> URL {
        let preferred = root.appendingPathComponent(preferredName, isDirectory: true)
        guard FileManager.default.fileExists(atPath: preferred.path) else { return preferred }
        return root.appendingPathComponent(
            "\(preferredName)-\(UUID().uuidString.prefix(8))",
            isDirectory: true
        )
    }

    private static func uniqueFileDestination(in root: URL, preferredName: String) -> URL {
        let preferred = root.appendingPathComponent(preferredName)
        guard FileManager.default.fileExists(atPath: preferred.path) else { return preferred }
        let stem = preferred.deletingPathExtension().lastPathComponent
        let suffix = preferred.pathExtension
        let name = suffix.isEmpty
            ? "\(stem)-\(UUID().uuidString.prefix(8))"
            : "\(stem)-\(UUID().uuidString.prefix(8)).\(suffix)"
        return root.appendingPathComponent(name)
    }
}
