import CameraUI
// STRUCT1101 (R6): Photos writes that need no controller state live here. The controller keeps thin
// forwarders so call sites, PHSAVE1025 ordering and the verification tests are unchanged.
import AVFoundation
import CameraContracts
import CryptoKit
import Foundation
import Photos

struct DualCapturePhotoLibraryArtifact: Sendable {
    let url: URL
    let kind: DualCapturePhotoArtifactKind
}

@MainActor
enum CapturePhotoLibraryWriter {
    static func saveMediaArtifacts(
        _ artifacts: [DualCapturePhotoLibraryArtifact],
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws -> [String: String] {
        guard !artifacts.isEmpty else { return [:] }
        var identifiers: [String: String] = [:]
        try await PHPhotoLibrary.shared().performChanges {
            for artifact in artifacts {
                let request = PHAssetCreationRequest.forAsset()
                request.creationDate = metadataSnapshot?.capturedAt
                request.location = metadataSnapshot?.photoLibraryLocation
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = originalFilename(for: artifact.url)
                options.shouldMoveFile = false
                request.addResource(
                    with: artifact.kind == .video ? .video : .audio,
                    fileURL: artifact.url,
                    options: options
                )
                if let placeholder = request.placeholderForCreatedAsset {
                    identifiers[artifact.url.path] = placeholder.localIdentifier
                }
            }
        }
        let readback = PHAsset.fetchAssets(
            withLocalIdentifiers: Array(identifiers.values),
            options: nil
        )
        var confirmedIdentifiers = Set<String>()
        readback.enumerateObjects { asset, _, _ in
            confirmedIdentifiers.insert(asset.localIdentifier)
        }
        let confirmed = identifiers.filter { confirmedIdentifiers.contains($0.value) }
        await BokkiCreatorStore.saved(artifacts.filter { $0.kind == .video }.compactMap { confirmed[$0.url.path] }, capturedAt: metadataSnapshot?.capturedAt)
        CameraPerformanceProbe.shared.saved(Array(confirmed.values))
        return confirmed
    }

    nonisolated static func originalFilename(for url: URL) -> String {
        let canonicalPath = url.standardizedFileURL.path
        let digest = SHA256.hash(data: Data(canonicalPath.utf8))
            .prefix(10)
            .map { String(format: "%02x", $0) }
            .joined()
        let stem = String(url.deletingPathExtension().lastPathComponent.prefix(80))
        let suffix = url.pathExtension.isEmpty ? "" : ".\(url.pathExtension)"
        return "ShotGuide-\(digest)-\(stem)\(suffix)"
    }

    static func existingIdentifiers(
        for artifacts: [DualCapturePhotoLibraryArtifact],
        capturedAt: Date?
    ) -> [String: String] {
        guard let capturedAt else { return [:] }
        let pathByFilename = Dictionary(uniqueKeysWithValues: artifacts.map {
            (originalFilename(for: $0.url), $0.url.path)
        })
        let options = PHFetchOptions()
        options.predicate = NSPredicate(
            format: "creationDate >= %@ AND creationDate <= %@",
            capturedAt.addingTimeInterval(-0.5) as NSDate,
            capturedAt.addingTimeInterval(0.5) as NSDate
        )
        let assets = PHAsset.fetchAssets(with: options)
        var identifiers: [String: String] = [:]
        assets.enumerateObjects { asset, _, _ in
            for resource in PHAssetResource.assetResources(for: asset) {
                guard let path = pathByFilename[resource.originalFilename] else { continue }
                identifiers[path] = asset.localIdentifier
            }
        }
        return identifiers
    }

    @discardableResult
    static func saveVideos(
        _ urls: [URL],
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws -> [String] {
        guard !urls.isEmpty else { return [] }
        let status = await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                continuation.resume(returning: status)
            }
        }
        guard status == .authorized || status == .limited else {
            throw CaptureError.saveFailed("There is no Photos permission.")
        }
        var identifiers: [String] = []
        var mutationError: Error?
        var savedURLs: [URL] = []
        for url in urls {
            savedURLs.append(await SaveFormatConverter.videoForSaving(url, format: metadataSnapshot?.saveFormat))
        }
        defer {
            for (saved, original) in zip(savedURLs, urls) where saved != original {
                try? FileManager.default.removeItem(at: saved)
            }
        }
        try await PHPhotoLibrary.shared().performChanges {
            for url in savedURLs {
                let request = PHAssetCreationRequest.forAsset()
                request.creationDate = metadataSnapshot?.capturedAt
                request.location = metadataSnapshot?.photoLibraryLocation
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = url.lastPathComponent
                options.shouldMoveFile = false
                request.addResource(with: .video, fileURL: url, options: options)
                guard let placeholder = request.placeholderForCreatedAsset else {
                    mutationError = CaptureError.saveFailed("The video asset identifier could not be created.")
                    return
                }
                identifiers.append(placeholder.localIdentifier)
            }
        }
        if let mutationError { throw mutationError }
        let readback = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
        guard readback.count == identifiers.count else {
            throw CaptureError.saveFailed("The Photos save result for the video could not be verified.")
        }
        await BokkiCreatorStore.saved(identifiers, capturedAt: metadataSnapshot?.capturedAt)
        CameraPerformanceProbe.shared.saved(identifiers)
        return identifiers
    }
}
