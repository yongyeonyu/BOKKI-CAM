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
        let fileManager = FileManager.default
        guard let destinationRoot = try? destinationDirectory(fileManager: fileManager) else { return }

        var copiedAllMedia = true
        for source in mediaFiles(at: sourceURL, fileManager: fileManager) {
            let destination = destinationRoot.appendingPathComponent(
                "\(UUID().uuidString).\(source.pathExtension.lowercased())"
            )
            do {
                try fileManager.copyItem(at: source, to: destination)
            } catch {
                copiedAllMedia = false
            }
        }

        guard copiedAllMedia else { return }
        try? await LockedCameraCaptureManager.shared.invalidateSessionContent(at: sourceURL)
    }

    private func mediaFiles(at sourceURL: URL, fileManager: FileManager) -> [URL] {
        guard let enumerator = fileManager.enumerator(
            at: sourceURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return enumerator.compactMap { item in
            guard let url = item as? URL,
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  Self.supportedExtensions.contains(url.pathExtension.lowercased()) else { return nil }
            return url
        }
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

    private static let supportedExtensions: Set<String> = [
        "heic", "heif", "jpg", "jpeg", "dng", "mov", "mp4"
    ]
}
