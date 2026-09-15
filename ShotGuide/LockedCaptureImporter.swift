import Foundation
import LockedCameraCapture

actor LockedCaptureImporter {
    private var observationTask: Task<Void, Never>?

    deinit {
        observationTask?.cancel()
    }

    func start() {
        guard observationTask == nil else { return }
        observationTask = Task { [weak self] in
            for await update in LockedCameraCaptureManager.shared.sessionContentUpdates {
                guard !Task.isCancelled else { return }
                switch update {
                case .initial(let urls):
                    for url in urls { await self?.importSession(at: url) }
                case .added(let url):
                    await self?.importSession(at: url)
                case .removed:
                    break
                @unknown default:
                    break
                }
            }
        }
    }

    private func importSession(at sourceURL: URL) async {
        do {
            let root = try destinationDirectory(fileManager: .default)
            guard try Self.copySessionMedia(from: sourceURL, to: root) else { return }
            try await LockedCameraCaptureManager.shared.invalidateSessionContent(at: sourceURL)
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "locked_capture_import_failed")
        }
    }

    // A session is acknowledged only after every discovered media file is safely copied.
    nonisolated static func copySessionMedia(from sourceURL: URL, to destinationRoot: URL) throws -> Bool {
        let fileManager = FileManager.default
        let sourceRoot = sourceURL.standardizedFileURL
        let values = try sourceRoot.resourceValues(forKeys: [.isDirectoryKey])
        guard values.isDirectory == true else { throw CocoaError(.fileReadCorruptFile) }
        var enumerationError: Error?
        guard let enumerator = fileManager.enumerator(
            at: sourceRoot,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles],
            errorHandler: { _, error in enumerationError = error; return false }
        ) else { throw CocoaError(.fileReadUnknown) }
        var files: [URL] = []
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isSymbolicLink != true else { throw CocoaError(.fileReadUnsupportedScheme) }
            if values.isRegularFile == true, supportedExtensions.contains(url.pathExtension.lowercased()) {
                files.append(url)
            }
        }
        if let enumerationError { throw enumerationError }
        guard !files.isEmpty else { return false }
        let sessionDestination = destinationRoot.appendingPathComponent(sourceRoot.lastPathComponent, isDirectory: true)
        for source in files {
            let relativePath = try Self.relativePath(of: source, within: sourceRoot)
            let destination = sessionDestination.appendingPathComponent(relativePath)
            try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fileManager.fileExists(atPath: destination.path) {
                guard fileManager.contentsEqual(atPath: source.path, andPath: destination.path) else {
                    throw CocoaError(.fileWriteFileExists)
                }
                continue
            }
            let staging = destination.deletingLastPathComponent().appendingPathComponent(".import-\(UUID().uuidString)")
            do {
                try fileManager.copyItem(at: source, to: staging)
                try fileManager.moveItem(at: staging, to: destination)
            } catch {
                try? fileManager.removeItem(at: staging)
                throw error
            }
        }
        return true
    }

    private static func relativePath(of sourceURL: URL, within sourceRoot: URL) throws -> String {
        let rootComponents = comparisonPathComponents(for: sourceRoot)
        let sourceComponents = comparisonPathComponents(for: sourceURL)
        guard sourceComponents.count > rootComponents.count,
              sourceComponents.starts(with: rootComponents) else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }

        let relativeComponents = sourceComponents.dropFirst(rootComponents.count)
        guard !relativeComponents.contains(where: { $0 == "." || $0 == ".." }) else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        return relativeComponents.joined(separator: "/")
    }

    private static func comparisonPathComponents(for url: URL) -> [String] {
        var path = url.standardizedFileURL.path
        for alias in ["/var", "/tmp"] where path == alias || path.hasPrefix(alias + "/") {
            path = "/private" + path
            break
        }
        return path.split(separator: "/").map(String.init)
    }

    private func destinationDirectory(fileManager: FileManager) throws -> URL {
        let applicationSupport = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? fileManager.temporaryDirectory
        let destination = applicationSupport
            .appendingPathComponent("ShotGuide", isDirectory: true)
            .appendingPathComponent("LockedCaptures", isDirectory: true)
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        return destination
    }

    nonisolated private static let supportedExtensions: Set<String> = [
        "heic", "heif", "jpg", "jpeg", "dng", "mov", "mp4"
    ]
}
