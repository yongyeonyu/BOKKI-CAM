#if os(iOS)
import Foundation
import Darwin
import Observation
@preconcurrency import Photos
import UIKit

actor CreatorDisk {
    static let shared = CreatorDisk()
    static let root = URL.applicationSupportDirectory.appendingPathComponent("BOKKI Creator", isDirectory: true)
    static let state = root.appendingPathComponent("Library.json")
    static let documents = URL.documentsDirectory.appendingPathComponent("BOKKI Creator", isDirectory: true)
    private let storage: URL
    private let localParent: URL

    init(storage: URL = CreatorDisk.root, localParent: URL = URL.documentsDirectory) {
        self.storage = storage
        self.localParent = localParent
    }

    private var revision = 0
    private var published: [UUID: Double] = [:]
    private var lastBookmark: Data?

    static func connect(_ folder: URL) throws -> Data {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let values = try folder.resourceValues(forKeys: [.isDirectoryKey, .isUbiquitousItemKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isUbiquitousItem != true, values.isSymbolicLink != true else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let destination = try creatorFolder(in: folder)
        guard FileManager.default.isWritableFile(atPath: destination.path) else { throw CocoaError(.fileWriteNoPermission) }
        return try folder.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    private static func creatorFolder(in parent: URL) throws -> URL {
        let folder = parent.lastPathComponent == "BOKKI Creator"
            ? parent : parent.appendingPathComponent("BOKKI Creator", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard try folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw CocoaError(.fileWriteNoPermission)
        }
        return folder
    }

    private static let manifestByteLimit = 16 * 1024 * 1024

    private static func shouldWrite(_ project: CreatorManifest, to file: URL) throws -> Bool {
        guard FileManager.default.fileExists(atPath: file.path) else { return true }
        let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true,
              let size = info.fileSize, size <= manifestByteLimit,
              let prior = try? JSONDecoder().decode(CreatorManifest.self, from: Data(contentsOf: file)),
              prior.id == project.id, prior.version == 1,
              prior.updatedAt < project.updatedAt || prior == project
        else { throw CocoaError(.fileWriteFileExists) }
        return prior != project
    }

    // Stage a complete snapshot before replacing the private library. If promotion fails,
    // the next launch must resume from that snapshot, not the older project list.
    private static func pendingState(in storage: URL) -> URL {
        storage.appendingPathComponent("Library.pending.json")
    }

    static func restore(from storage: URL) throws -> CreatorLibrary {
        let pending = pendingState(in: storage)
        let source = FileManager.default.fileExists(atPath: pending.path)
            ? pending : storage.appendingPathComponent("Library.json")
        guard FileManager.default.fileExists(atPath: source.path) else { return CreatorLibrary() }
        return try JSONDecoder().decode(CreatorLibrary.self, from: Data(contentsOf: source))
    }

    private func commitLibrary(_ data: Data) throws {
        let pending = Self.pendingState(in: storage)
        let destination = storage.appendingPathComponent("Library.json")
        try data.write(to: pending, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        guard rename(pending.path, destination.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    @discardableResult
    func save(_ library: CreatorLibrary, bookmark: Data?, generation: Int, recheck: UUID? = nil) throws -> Set<UUID> {
        guard generation > revision else { return [] }
        revision = generation
        let encoder = JSONEncoder()
        try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
        try commitLibrary(encoder.encode(library))
        if bookmark != lastBookmark { published.removeAll(); lastBookmark = bookmark }
        var parent: URL?
        var scoped = false
        defer { if scoped { parent?.stopAccessingSecurityScopedResource() } }
        if let bookmark {
            var stale = false
            let url = try URL(resolvingBookmarkData: bookmark, options: .withoutUI, relativeTo: nil,
                              bookmarkDataIsStale: &stale)
            guard !stale else { throw CocoaError(.fileReadNoPermission) }
            parent = url
            scoped = url.startAccessingSecurityScopedResource()
        }
        let folder = try Self.creatorFolder(in: parent ?? localParent)
        // Files can change outside CAM while our in-memory revision stays the same.
        if let recheck { published.removeValue(forKey: recheck) }
        var failures = Set<UUID>()
        for project in library.projects where published[project.id] != project.updatedAt {
            do {
                let data = try encoder.encode(project)
                guard project.assets.count <= 50_000, data.count <= Self.manifestByteLimit else { throw CocoaError(.fileWriteOutOfSpace) }
                let file = folder.appendingPathComponent(project.filename)
                if try Self.shouldWrite(project, to: file) {
                    try data.write(to: file, options: .atomic)
                }
                if parent != nil {
                    let copy = storage.appendingPathComponent(project.filename)
                    if (try? Data(contentsOf: copy)) != data { try data.write(to: copy, options: .atomic) }
                }
                published[project.id] = project.updatedAt
            } catch {
                // A conflict in an old project must not stop the active trip from syncing.
                failures.insert(project.id)
            }
        }
        return failures
    }
}

@MainActor @Observable
public final class BokkiCreatorStore {
    public static let shared = BokkiCreatorStore()
    private static let bookmarkKey = "bokki.creator.folder.v1"
    private(set) var library = CreatorLibrary()
    private(set) var connected = false
    private(set) var apps: Set<String> = []
    private(set) var saving = false
    private var failedProjects = Set<UUID>()
    private var visibleProject: UUID?
    private(set) var openFailure: UUID?
    var message: String?

    func canShare(_ id: UUID) -> Bool {
        canEdit && !saving && !failedProjects.contains(id)
    }

    var presented = false
    private var generation = 0
    private var canEdit = true
    var editingAllowed: Bool { canEdit }

    private init() {
        if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestNoPreferencePersistence") {
            canEdit = false
            return
        }
        connected = UserDefaults.standard.data(forKey: Self.bookmarkKey) != nil
        do { library = try CreatorDisk.restore(from: CreatorDisk.root) }
        catch {
            canEdit = false
            message = "The project library could not be read. Your files have been kept."
        }
    }

    func showProject(_ id: UUID?) {
        visibleProject = id
        openFailure = nil
        if id != nil && canEdit { persist(recheck: id) }
    }

    public func refresh() {
        apps = Set(["Editor", "Filter", "Encoder"].filter { name in
            guard let url = URL(string: "bokki" + name.lowercased() + "://creator") else { return false }
            return UIApplication.shared.canOpenURL(url)
        })
        if !saving && canEdit && !ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestNoPreferencePersistence") {
            persist(recheck: visibleProject)
        }
    }

    func edit(_ change: (inout CreatorLibrary) -> Void) {
        guard canEdit else { return }
        change(&library)
        persist()
    }

    @discardableResult private func persist(recheck: UUID? = nil) -> Task<Void, Never> {
        generation += 1
        let ticket = generation
        let snapshot = library
        let bookmark = UserDefaults.standard.data(forKey: Self.bookmarkKey)
        saving = true
        return Task {
            do {
                let failures = try await CreatorDisk.shared.save(snapshot, bookmark: bookmark, generation: ticket, recheck: recheck)
                if generation == ticket {
                    failedProjects = failures
                    message = failures.isEmpty ? nil : "Some projects couldn't sync. Check free space and conflicting files, then reopen the project to retry."
                }
            } catch {
                if generation == ticket {
                    failedProjects = Set(snapshot.projects.map(\.id))
                    message = "Could not save all project files. Check storage or reconnect the folder."
                }
            }
            if generation == ticket { saving = false }
        }
    }

    func connect(_ folder: URL?) {
        do {
            let bookmark = try folder.map { try CreatorDisk.connect($0) }
            UserDefaults.standard.set(bookmark, forKey: Self.bookmarkKey)
            connected = bookmark != nil
            persist()
        } catch { message = "Choose a writable folder under On My iPhone or On My iPad." }
    }

    func file(_ project: CreatorManifest) -> URL {
        (connected ? CreatorDisk.root : CreatorDisk.documents).appendingPathComponent(project.filename)
    }

    func open(_ app: String, project id: UUID) {
        guard apps.contains(app), canShare(id),
              let url = URL(string: "bokki" + app.lowercased() + "://creator/" + id.uuidString) else { return }
        openFailure = nil
        UIApplication.shared.open(url) { success in
            if !success && self.visibleProject == id { self.openFailure = id }
        }
    }

    /// Receive only IDs from a successful CAM save. Do not enumerate the Photos library.
    public static func saved(_ identifiers: [String], role: String? = nil, capturedAt: Date? = nil) async {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestCreatorFilter"),
           !shared.canEdit, let role {
            for identifier in identifiers { probeReceipts[identifier] = (role, capturedAt) }
            return
        }
        #endif
        guard !identifiers.isEmpty, shared.canEdit, !shared.library.rules.isEmpty else { return }
        let items = await readAssets(identifiers, role: role, capturedAt: capturedAt)
        let sorted = items.sorted { $0.capturedAt < $1.capturedAt }
        var changed = false
        for item in sorted {
            if shared.library.receive(item) { changed = true }
        }
        if changed {
            // Finish the project write before the caller clears its capture checkpoint.
            await shared.persist().value
        }
        if Set(identifiers).count > items.count && shared.library.mode != .off {
            shared.message = "Some captures are unavailable. Check Photos access."
        }
    }

    private static func readAssets(_ identifiers: [String], role: String?, capturedAt: Date?) async -> [CreatorAsset] {
        await Task.detached(priority: .utility) {
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
            var result: [CreatorAsset] = []
            for index in 0..<assets.count {
                let asset = assets.object(at: index)
                // PhotoKit can report a different time for two encodings of one shutter event.
                // Route both by the capture job's timestamp when the writer supplied it.
                guard let date = capturedAt ?? asset.creationDate, asset.mediaType == .image || asset.mediaType == .video else { continue }
                let resolved: CreatorAsset.Role
                if let role, let known = CreatorAsset.Role(rawValue: role) {
                    resolved = known
                } else {
                    let filename = PHAssetResource.assetResources(for: asset).first?.originalFilename ?? ""
                    let parts = (filename as NSString).deletingPathExtension.split(separator: "_")
                    resolved = parts.contains("Original") ? .original : parts.contains("Processed") ? .processed : .primary
                }
                result.append(CreatorAsset(localIdentifier: asset.localIdentifier,
                    kind: asset.mediaType == .video ? .video : .photo, capturedAt: date.timeIntervalSince1970,
                    duration: asset.duration, role: resolved))
            }
            return result
        }.value
    }

    #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
    private static var probeReceipts: [String: (role: String, date: Date?)] = [:]

    public static func beginFilterProbe() {
        probeReceipts.removeAll()
    }

    /// Reopen only the one isolated probe manifest. Do not launch a camera or fetch any Photos assets.
    public static func reopenFilterProbe() async throws -> Bool {
        let parent = URL.documentsDirectory.appendingPathComponent("Creator Test", isDirectory: true)
        let folder = parent.appendingPathComponent("BOKKI Creator", isDirectory: true)
        for directory in [parent, folder] {
            let info = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard info.isDirectory == true, info.isSymbolicLink != true else { return false }
        }
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        guard files.count == 1, let file = files.first, file.pathExtension == "bokkicreator" else { return false }
        let info = try file.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize, size <= 16384 else { return false }
        let item = try JSONDecoder().decode(CreatorManifest.self, from: Data(contentsOf: file))
        guard item.version == 1, item.filename == file.lastPathComponent, item.name == "CAM Filter Test",
              item.assets.count == 2, item.assets[0].id != item.assets[1].id,
              item.assets.allSatisfy({ $0.kind == .photo && $0.capturedAt > 0 && $0.capturedAt < 253_402_300_800 }),
              item.assets[0].group == item.assets[1].group,
              item.assets.contains(where: { $0.role == .original }),
              item.assets.contains(where: { $0.role == .processed }),
              let link = URL(string: "bokkifilter://creator/" + item.id.uuidString),
              UIApplication.shared.canOpenURL(link) else { return false }
        return await UIApplication.shared.open(link)
    }

    /// A one-shot developer check. Never read production library state or publish to a linked folder.
    public static func probeFilterHandoff(since start: Date) async throws -> String {
        let identifiers = Array(probeReceipts.keys)
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("-ShotGuideUITestIsolatePendingWork"),
              args.contains("-ShotGuideUITestNoPreferencePersistence"),
              args.contains("-ShotGuideUITestCreatorFilter"),
              identifiers.count == 2 else { return "receipt-count" }
        defer { probeReceipts.removeAll() }
        var items: [CreatorAsset] = []
        for identifier in identifiers {
            guard let receipt = probeReceipts[identifier], let date = receipt.date else { return "missing-role" }
            items += await readAssets([identifier], role: receipt.role, capturedAt: date)
        }
        guard items.count == 2, items.allSatisfy({ $0.kind == .photo }) else { return "photo-readback" }
        guard items.allSatisfy({ $0.capturedAt >= start.timeIntervalSince1970 }) else { return "date-before-shot" }
        guard items[0].group == items[1].group else { return "different-group" }
        guard items.contains(where: { $0.role == .original }) else { return "missing-original" }
        guard items.contains(where: { $0.role == .processed }) else { return "missing-processed" }
        var isolated = CreatorLibrary()
        guard let id = isolated.create("CAM Filter Test", now: start),
              let link = URL(string: "bokkifilter://creator/" + id.uuidString),
              UIApplication.shared.canOpenURL(link) else { return "no-handler" }
        isolated.configure(.selected, project: id, now: start)
        for item in items { isolated.receive(item) }
        let parent = URL.documentsDirectory.appendingPathComponent("Creator Test", isDirectory: true)
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let disk = CreatorDisk(storage: scratch, localParent: parent)
        let failures = try await disk.save(isolated, bookmark: nil, generation: 1)
        let file = parent.appendingPathComponent("BOKKI Creator").appendingPathComponent(isolated.projects[0].filename)
        guard failures.isEmpty, isolated.projects[0].assets.count == 2,
              try JSONDecoder().decode(CreatorManifest.self, from: Data(contentsOf: file)) == isolated.projects[0]
        else { return "file-readback" }
        return await UIApplication.shared.open(link) ? "verified-and-opened" : "verified-not-opened"
    }
    #endif
}
#endif
