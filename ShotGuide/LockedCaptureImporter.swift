import CameraUI
import Foundation
#if !targetEnvironment(macCatalyst)
import LockedCameraCapture
#endif
import Photos

/// Lock Screen / Control Center captures (written by ShotGuideCaptureExtension into the locked session's
/// content folder) reach Photos through here.
///
/// LOCKSAVE1116 (review #1): the importer used to copy a session into `Application Support/ShotGuide/
/// LockedCaptures`, release the system copy and stop, so nothing ever reached Photos and the captures were lost
/// to the user. Now every copied file is saved to Photos like a normal capture (no album), the save is read back,
/// and only then is the local copy removed. A file that cannot be saved (no Photos access, a failed save) stays
/// in `LockedCaptures` and is retried on the next foreground; files left there by an earlier build are adopted
/// the same way. The system session is released once every file in it is copied, and the copy is not made again
/// for a file already saved, so a session the system still lists does not save twice.
actor LockedCaptureImporter {
    enum MediaKind: Equatable, Sendable {
        case photo
        case video
    }

    enum SaveOutcome: Equatable, Sendable {
        case saved(String)
        /// Photos add access is missing; keep the file and stop this pass.
        case accessUnavailable
    }

    struct DrainResult: Equatable, Sendable {
        var saved = 0
        var failed = 0
        var deferredForAccess = 0
        var remaining = 0
    }

    typealias Saver = @Sendable (URL, MediaKind) async throws -> SaveOutcome

    private var observationTask: Task<Void, Never>?
    private var isDraining = false
    private var drainRequested = false
    private let saver: Saver
    private let rootProvider: @Sendable () throws -> URL

    init(
        saver: @escaping Saver = { try await LockedCaptureImporter.savePhotoLibraryAsset($0, kind: $1) },
        rootProvider: @escaping @Sendable () throws -> URL = { try LockedCaptureImporter.destinationDirectory() }
    ) {
        self.saver = saver
        self.rootProvider = rootProvider
    }

    deinit {
        observationTask?.cancel()
    }

    func start() {
        guard observationTask == nil else { return }
        // Captures an earlier launch copied but could not save.
        Task { await self.savePending() }
        #if !targetEnvironment(macCatalyst)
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
        #endif
    }

    /// Saves every file waiting in `LockedCaptures`. Called on launch and on every return to the foreground.
    func savePending() async {
        if isDraining {
            drainRequested = true
            return
        }
        isDraining = true
        defer { isDraining = false }
        repeat {
            drainRequested = false
            do {
                let result = try await Self.drainPending(root: rootProvider(), saver: saver)
                if result != DrainResult() {
                    CameraDiagnostics.shared.record("locked_capture_save_pass", fields: [
                        "saved": String(result.saved),
                        "failed": String(result.failed),
                        "deferred_for_access": String(result.deferredForAccess),
                        "remaining": String(result.remaining)
                    ])
                }
            } catch {
                CameraDiagnostics.shared.record(error: error, event: "locked_capture_save_failed")
            }
        } while drainRequested
    }

    private func importSession(at sourceURL: URL) async {
        do {
            let root = try rootProvider()
            guard let copied = try Self.copySessionMediaCount(from: sourceURL, to: root) else {
                // CODEREV1107 G5-16: release empty locked capture sessions so iOS does not re-deliver them every launch.
                #if !targetEnvironment(macCatalyst)
                try await LockedCameraCaptureManager.shared.invalidateSessionContent(at: sourceURL)
                #endif
                CameraDiagnostics.shared.record("locked_capture_empty_session_released")
                return
            }
            CameraDiagnostics.shared.record("locked_capture_imported", fields: ["file_count": String(copied)])
            // Every file is durably copied (or already saved), so the system copy can go.
#if !targetEnvironment(macCatalyst)
            try await LockedCameraCaptureManager.shared.invalidateSessionContent(at: sourceURL)
            #endif
            Self.markSessionReleased(root: root, session: sourceURL.standardizedFileURL.lastPathComponent)
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "locked_capture_import_failed")
        }
        await savePending()
    }

    // MARK: - Pending files

    /// Markers are hidden files; the enumerations below skip them.
    /// `LockedCaptures/.awaiting-release-<session>`: the session's system copy has not been released yet.
    nonisolated static func awaitingReleaseMarker(root: URL, session: String) -> URL {
        root.appendingPathComponent(".awaiting-release-\(session)")
    }
    nonisolated static func savedMarkerName(for filename: String) -> String { ".saved-\(filename)" }

    nonisolated static func mediaKind(for url: URL) -> MediaKind? {
        let ext = url.pathExtension.lowercased()
        if photoExtensions.contains(ext) { return .photo }
        if videoExtensions.contains(ext) { return .video }
        return nil
    }

    /// Saves each pending file through `saver`; a file is removed only after `saver` confirms it was saved.
    /// A session folder is removed once it holds no media and its system session has been released.
    nonisolated static func drainPending(root: URL, saver: Saver) async throws -> DrainResult {
        let fileManager = FileManager.default
        var result = DrainResult()
        guard fileManager.fileExists(atPath: root.path) else { return result }
        let sessions = try fileManager.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        ).filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var accessMissing = false
        for session in sessions {
            for file in try pendingMedia(in: session) {
                guard !accessMissing, let kind = mediaKind(for: file) else {
                    result.remaining += 1
                    if accessMissing { result.deferredForAccess += 1 }
                    continue
                }
                do {
                    switch try await saver(file, kind) {
                    case .saved(let identifier):
                        // The marker keeps a session the system still lists from being copied and saved again.
                        try? Data(identifier.utf8).write(
                            to: file.deletingLastPathComponent().appendingPathComponent(
                                savedMarkerName(for: file.lastPathComponent)
                            ),
                            options: .atomic
                        )
                        try fileManager.removeItem(at: file)
                        result.saved += 1
                        CameraDiagnostics.shared.record("locked_capture_saved", fields: [
                            "kind": kind == .photo ? "photo" : "video"
                        ])
                    case .accessUnavailable:
                        accessMissing = true
                        result.deferredForAccess += 1
                        result.remaining += 1
                    }
                } catch {
                    result.failed += 1
                    result.remaining += 1
                    CameraDiagnostics.shared.record(error: error, event: "locked_capture_save_failed", fields: [
                        "kind": kind == .photo ? "photo" : "video"
                    ])
                }
            }
            if try pendingMedia(in: session).isEmpty,
               !fileManager.fileExists(atPath: awaitingReleaseMarker(root: root, session: session.lastPathComponent).path) {
                try? fileManager.removeItem(at: session)
            }
        }
        if accessMissing {
            CameraDiagnostics.shared.record("locked_capture_save_deferred", fields: [
                "reason": "photos_access_unavailable",
                "remaining": String(result.remaining)
            ])
        }
        return result
    }

    nonisolated static func pendingMedia(in session: URL) throws -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: session,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var files: [URL] = []
        for case let url as URL in enumerator
        where (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            && supportedExtensions.contains(url.pathExtension.lowercased()) {
            files.append(url)
        }
        return files.sorted { $0.path < $1.path }
    }

    nonisolated static func markSessionReleased(root: URL, session: String) {
        try? FileManager.default.removeItem(at: awaitingReleaseMarker(root: root, session: session))
    }

    // MARK: - Photos

    /// Saves one file the way normal captures are saved (`CameraPhotoLibraryImporter`): a new asset from the file,
    /// kept in place until the asset is read back.
    nonisolated static func savePhotoLibraryAsset(_ url: URL, kind: MediaKind) async throws -> SaveOutcome {
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined {
            status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        guard status == .authorized || status == .limited else { return .accessUnavailable }
        let values = try? url.resourceValues(forKeys: [.creationDateKey])
        var placeholder: String?
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.creationDate = values?.creationDate
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = url.lastPathComponent
            options.shouldMoveFile = false
            request.addResource(with: kind == .video ? .video : .photo, fileURL: url, options: options)
            placeholder = request.placeholderForCreatedAsset?.localIdentifier
        }
        guard let placeholder,
              PHAsset.fetchAssets(withLocalIdentifiers: [placeholder], options: nil).firstObject != nil else {
            throw CocoaError(.fileWriteUnknown)
        }
        await BokkiCreatorStore.saved([placeholder])
        return .saved(placeholder)
    }

    // A session is acknowledged only after every discovered media file is safely copied.
    /// Returns the number of files the session holds, or nil when it holds no media. A file already saved to
    /// Photos from an earlier copy (its saved marker is present) is not copied again.
    nonisolated static func copySessionMedia(from sourceURL: URL, to destinationRoot: URL) throws -> Bool {
        try copySessionMediaCount(from: sourceURL, to: destinationRoot) != nil
    }

    nonisolated static func copySessionMediaCount(from sourceURL: URL, to destinationRoot: URL) throws -> Int? {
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
        guard !files.isEmpty else { return nil }
        let sessionDestination = destinationRoot.appendingPathComponent(sourceRoot.lastPathComponent, isDirectory: true)
        try fileManager.createDirectory(at: sessionDestination, withIntermediateDirectories: true)
        // Written before any copy: the folder is kept until the system session is released.
        let marker = awaitingReleaseMarker(root: destinationRoot, session: sourceRoot.lastPathComponent)
        if !fileManager.fileExists(atPath: marker.path) {
            try Data().write(to: marker, options: .atomic)
        }
        for source in files {
            let relativePath = try Self.relativePath(of: source, within: sourceRoot)
            let destination = sessionDestination.appendingPathComponent(relativePath)
            let savedMarker = destination.deletingLastPathComponent()
                .appendingPathComponent(savedMarkerName(for: destination.lastPathComponent))
            if fileManager.fileExists(atPath: savedMarker.path) { continue }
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
        return files.count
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

    nonisolated static func destinationDirectory(fileManager: FileManager = .default) throws -> URL {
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

    nonisolated private static let photoExtensions: Set<String> = ["heic", "heif", "jpg", "jpeg", "dng"]
    nonisolated private static let videoExtensions: Set<String> = ["mov", "mp4"]
    nonisolated private static let supportedExtensions = photoExtensions.union(videoExtensions)
}
