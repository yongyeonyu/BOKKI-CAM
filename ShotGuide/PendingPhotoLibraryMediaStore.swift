import Foundation
import ImageIO
import UniformTypeIdentifiers

// RFC1231006: Preserve the pending journal schema and durable payload paths.
struct PendingPhotoLibraryMedia: Codable, Sendable {
    enum Kind: String, Codable, Sendable {
        case photo
        case video
    }

    let id: String
    let kind: Kind
    let payloadFilename: String
    let pairedVideoFilename: String?
    let originalFilename: String
    let isDeferredProxy: Bool
    let metadataSnapshot: CaptureMetadataSnapshot?
}

enum PendingPhotoLibraryMediaStore {
    private static let rootPath = "ShotGuide/Photos/Pending"

    static func root() throws -> URL {
        try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent(rootPath, isDirectory: true)
    }

    static func journalURL(in directory: URL) -> URL {
        directory.appendingPathComponent("pending.json")
    }

    static func pendingDirectories() -> [URL] {
        guard let root = try? root() else { return [] }
        return ((try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey]
        )) ?? []).filter { directory in
            (try? directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }.sorted { $0.path < $1.path }
    }

    static func load(_ directory: URL) -> PendingPhotoLibraryMedia? {
        guard let data = try? Data(contentsOf: journalURL(in: directory)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(PendingPhotoLibraryMedia.self, from: data)
    }

    static func write(_ job: PendingPhotoLibraryMedia, to directory: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(job).write(to: journalURL(in: directory), options: .atomic)
    }

    static func photoFileExtension(for data: Data) -> String {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let identifier = CGImageSourceGetType(source),
              let type = UTType(identifier as String) else {
            return "heic"
        }
        if type.conforms(to: .jpeg) { return "jpg" }
        if type.conforms(to: .rawImage) { return "dng" }
        return type.preferredFilenameExtension ?? "heic"
    }

    static func remove(_ directory: URL) {
        try? FileManager.default.removeItem(at: directory)
    }
}
