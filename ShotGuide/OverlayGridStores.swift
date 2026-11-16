import AVFoundation
import CameraCore
import CameraContracts
import CameraHardwareKit
import CameraInteractionKit
import CameraMediaProcessing
import CameraModesKit
import CameraUI
import CoreGraphics
import enum DualCameraEngine.DualEncoderTopology
import enum DualCameraEngine.VideoEncodingQualityFloor
import enum DualCameraEngine.VideoPerformancePolicy
import Foundation
import StillModes
import VideoModes

// REFACTOR1116: overlay grid libraries and stores moved out of CameraFeatureModels.swift unchanged.
struct OverlayGridLibrary: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        let slot: CameraOverlayGridSlot
        let document: OverlayVectorDocument
    }

    static let currentVersion = 1
    static let empty = OverlayGridLibrary()

    private(set) var version: Int
    private(set) var entries: [Entry]

    init(version: Int = currentVersion, entries: [Entry] = []) {
        self.version = max(1, version)
        var documents: [CameraOverlayGridSlot: OverlayVectorDocument] = [:]
        for entry in entries where !entry.document.isEmpty {
            documents[entry.slot] = entry.document
        }
        self.entries = CameraOverlayGridSlot.allCases.compactMap { slot in
            documents[slot].map { Entry(slot: slot, document: $0) }
        }
    }

    var configuredSlots: Set<CameraOverlayGridSlot> {
        Set(entries.map(\.slot))
    }

    func document(for slot: CameraOverlayGridSlot) -> OverlayVectorDocument? {
        entries.first(where: { $0.slot == slot })?.document
    }

    func replacing(
        _ document: OverlayVectorDocument,
        in slot: CameraOverlayGridSlot
    ) throws -> OverlayGridLibrary {
        guard !document.isEmpty else { throw OverlayGridStoreError.emptyDocument }
        var updated = Dictionary(uniqueKeysWithValues: entries.map { ($0.slot, $0.document) })
        updated[slot] = document
        return OverlayGridLibrary(entries: CameraOverlayGridSlot.allCases.compactMap { candidate in
            updated[candidate].map { Entry(slot: candidate, document: $0) }
        })
    }
}

enum OverlayGridStoreError: LocalizedError {
    case emptyDocument
    case unsupportedVersion(Int)

    var errorDescription: String? {
        switch self {
        case .emptyDocument:
            "An empty overlay cannot be saved."
        case .unsupportedVersion(let version):
            "Unsupported overlay storage format (version \(version))."
        }
    }
}

struct OverlayGridStore {
    let fileURL: URL
    private let fileManager: FileManager

    init(fileURL: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        let baseURL = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? fileManager.temporaryDirectory
        self.fileURL = fileURL ?? baseURL
            .appendingPathComponent("ShotGuide", isDirectory: true)
            .appendingPathComponent("CameraOverlays.json", isDirectory: false)
    }

    func load() throws -> OverlayGridLibrary {
        guard fileManager.fileExists(atPath: fileURL.path) else { return .empty }
        let library = try JSONDecoder().decode(
            OverlayGridLibrary.self,
            from: Data(contentsOf: fileURL)
        )
        guard library.version <= OverlayGridLibrary.currentVersion else {
            throw OverlayGridStoreError.unsupportedVersion(library.version)
        }
        return OverlayGridLibrary(version: library.version, entries: library.entries)
    }

    func replace(
        _ document: OverlayVectorDocument,
        in slot: CameraOverlayGridSlot,
        library: OverlayGridLibrary
    ) throws -> OverlayGridLibrary {
        let updated = try library.replacing(document, in: slot)
        try fileManager.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(updated).write(to: fileURL, options: .atomic)
        return updated
    }

    func reset() throws {
        guard fileManager.fileExists(atPath: fileURL.path) else { return }
        try fileManager.removeItem(at: fileURL)
    }
}

struct OverlayGridPhotoLibrary: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        let slot: CameraOverlayGridSlot
        let fileName: String
    }

    static let currentVersion = 1
    static let empty = OverlayGridPhotoLibrary()

    private(set) var version: Int
    private(set) var entries: [Entry]

    init(version: Int = currentVersion, entries: [Entry] = []) {
        self.version = max(1, version)
        var fileNames: [CameraOverlayGridSlot: String] = [:]
        for entry in entries {
            fileNames[entry.slot] = entry.fileName
        }
        self.entries = CameraOverlayGridSlot.allCases.compactMap { slot in
            fileNames[slot].map { Entry(slot: slot, fileName: $0) }
        }
    }

    var configuredSlots: Set<CameraOverlayGridSlot> {
        Set(entries.map(\.slot))
    }

    func fileName(for slot: CameraOverlayGridSlot) -> String? {
        entries.first(where: { $0.slot == slot })?.fileName
    }

    func replacingPhoto(in slot: CameraOverlayGridSlot, fileName: String) -> Self {
        var updated = Dictionary(uniqueKeysWithValues: entries.map { ($0.slot, $0.fileName) })
        updated[slot] = fileName
        return Self(entries: CameraOverlayGridSlot.allCases.compactMap { candidate in
            updated[candidate].map { Entry(slot: candidate, fileName: $0) }
        })
    }

    func removingPhoto(in slot: CameraOverlayGridSlot) -> Self {
        Self(entries: entries.filter { $0.slot != slot })
    }
}

enum OverlayGridPhotoStoreError: LocalizedError {
    case invalidImage
    case unsupportedVersion(Int)

    var errorDescription: String? {
        switch self {
        case .invalidImage:
            "The selected item could not be read as a photo."
        case .unsupportedVersion(let version):
            "Unsupported overlay photo storage format (version \(version))."
        }
    }
}

struct OverlayGridPhotoStore {
    let manifestURL: URL
    private let fileManager: FileManager

    init(manifestURL: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        let baseURL = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? fileManager.temporaryDirectory
        self.manifestURL = manifestURL ?? baseURL
            .appendingPathComponent("ShotGuide", isDirectory: true)
            .appendingPathComponent("CameraOverlayPhotos", isDirectory: true)
            .appendingPathComponent("manifest.json", isDirectory: false)
    }

    func load() throws -> OverlayGridPhotoLibrary {
        guard fileManager.fileExists(atPath: manifestURL.path) else {
            for slot in CameraOverlayGridSlot.allCases {
                try? fileManager.removeItem(at: photoFileURL(for: slot))
            }
            return .empty
        }
        let decoded = try JSONDecoder().decode(
            OverlayGridPhotoLibrary.self,
            from: Data(contentsOf: manifestURL)
        )
        guard decoded.version <= OverlayGridPhotoLibrary.currentVersion else {
            throw OverlayGridPhotoStoreError.unsupportedVersion(decoded.version)
        }

        var validEntries: [OverlayGridPhotoLibrary.Entry] = []
        for slot in CameraOverlayGridSlot.allCases {
            let expectedName = photoFileName(for: slot)
            let url = photoFileURL(for: slot)
            guard decoded.fileName(for: slot) != nil else {
                try? fileManager.removeItem(at: url)
                continue
            }
            guard decoded.fileName(for: slot) == expectedName else {
                try? fileManager.removeItem(at: url)
                continue
            }
            if !isDecodableImage(at: url) {
                // PHOTOJOB1019: an existing file whose bytes cannot be read right now (for
                // example data protection while the device is locked) is not corrupt. Keep
                // the file and its manifest entry; only unreadable-as-image content is removed.
                if fileManager.fileExists(atPath: url.path),
                   (try? Data(contentsOf: url, options: .mappedIfSafe)) == nil {
                    validEntries.append(.init(slot: slot, fileName: expectedName))
                    continue
                }
                try? fileManager.removeItem(at: url)
                continue
            }
            validEntries.append(.init(slot: slot, fileName: expectedName))
        }
        let recovered = OverlayGridPhotoLibrary(version: decoded.version, entries: validEntries)
        if recovered != decoded {
            try? persist(recovered)
        }
        return recovered
    }

    func replace(
        _ data: Data,
        in slot: CameraOverlayGridSlot,
        library: OverlayGridPhotoLibrary
    ) throws -> OverlayGridPhotoLibrary {
        guard isDecodableImage(data) else { throw OverlayGridPhotoStoreError.invalidImage }
        try fileManager.createDirectory(
            at: manifestURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let fileName = photoFileName(for: slot)
        try data.write(to: photoFileURL(for: slot), options: .atomic)
        let updated = library.replacingPhoto(in: slot, fileName: fileName)
        try persist(updated)
        return updated
    }

    func remove(
        from slot: CameraOverlayGridSlot,
        library: OverlayGridPhotoLibrary
    ) throws -> OverlayGridPhotoLibrary {
        let updated = library.removingPhoto(in: slot)
        try persist(updated)
        let url = photoFileURL(for: slot)
        if fileManager.fileExists(atPath: url.path) {
            try? fileManager.removeItem(at: url)
        }
        return updated
    }

    func data(
        for slot: CameraOverlayGridSlot,
        library: OverlayGridPhotoLibrary
    ) throws -> Data? {
        guard library.fileName(for: slot) == photoFileName(for: slot) else { return nil }
        return try Data(contentsOf: photoFileURL(for: slot))
    }

    func previewImage(
        for slot: CameraOverlayGridSlot,
        library: OverlayGridPhotoLibrary,
        maximumPixelSize: Int = 2_048
    ) -> CGImage? {
        guard library.fileName(for: slot) == photoFileName(for: slot),
              let source = CGImageSourceCreateWithURL(photoFileURL(for: slot) as CFURL, nil) else {
            return nil
        }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maximumPixelSize),
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }

    func photoFileURL(for slot: CameraOverlayGridSlot) -> URL {
        manifestURL.deletingLastPathComponent()
            .appendingPathComponent(photoFileName(for: slot), isDirectory: false)
    }

    func reset() throws {
        for slot in CameraOverlayGridSlot.allCases {
            let url = photoFileURL(for: slot)
            if fileManager.fileExists(atPath: url.path) {
                try fileManager.removeItem(at: url)
            }
        }
        if fileManager.fileExists(atPath: manifestURL.path) {
            try fileManager.removeItem(at: manifestURL)
        }
    }

    private func photoFileName(for slot: CameraOverlayGridSlot) -> String {
        "slot-\(slot.rawValue).image"
    }

    private func persist(_ library: OverlayGridPhotoLibrary) throws {
        try fileManager.createDirectory(
            at: manifestURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(library).write(to: manifestURL, options: .atomic)
    }

    private func isDecodableImage(at url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 16
        ] as CFDictionary) != nil
    }

    private func isDecodableImage(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 16
        ] as CFDictionary) != nil
    }
}
