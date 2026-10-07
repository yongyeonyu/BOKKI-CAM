import CoreLocation
import Foundation
import Photos

// RFC0061006: Immutable save payloads and injected Photos transaction/readback boundary.
struct DeferredPhotoSaveItem {
    let key: String
    let data: Data
    let filename: String
    let capturedAt: Date
    let location: CLLocation?
    let pairedVideoData: Data?
    let pairedVideoFilename: String?
    var isDeferredProxy = false
}

struct DeferredPhotoLibraryWriter {
    typealias PhotoSaveItem = DeferredPhotoSaveItem
    private let authorization: () -> Bool
    private let createAssets: ([PhotoSaveItem]) async throws -> [String: String]
    private let readback: (String, [String], String?) -> Bool
    private let lookup: (String, Date, String?) -> String?
    private let saved: ([String]) -> Void

    init(
        authorization: @escaping () -> Bool,
        createAssets: @escaping ([PhotoSaveItem]) async throws -> [String: String],
        readback: @escaping (String, [String], String?) -> Bool,
        lookup: @escaping (String, Date, String?) -> String?,
        saved: @escaping ([String]) -> Void
    ) {
        self.authorization = authorization
        self.createAssets = createAssets
        self.readback = readback
        self.lookup = lookup
        self.saved = saved
    }

    static var live: Self {
        Self(authorization: liveAuthorizationIsGranted, createAssets: createPhotoAssets,
            readback: liveValidPhotoIdentifier, lookup: liveExistingPhotoIdentifier,
            saved: { CameraPerformanceProbe.shared.saved($0) })
    }

    func photosAuthorizationIsGranted() -> Bool { authorization() }

    func validPhotoIdentifier(_ identifier: String, filename: String, pairedFilename: String? = nil) -> Bool {
        validPhotoIdentifier(identifier, filenames: [filename], pairedFilename: pairedFilename)
    }

    func validPhotoIdentifier(_ identifier: String, filenames: [String], pairedFilename: String? = nil) -> Bool {
        readback(identifier, filenames, pairedFilename)
    }

    func existingPhotoIdentifier(filename: String, capturedAt: Date, pairedFilename: String? = nil) -> String? {
        lookup(filename, capturedAt, pairedFilename)
    }

    func savePhoto(_ item: PhotoSaveItem) async throws -> String {
        if let existing = existingPhotoIdentifier(
            filename: item.filename,
            capturedAt: item.capturedAt,
            pairedFilename: item.pairedVideoFilename
        ), validPhotoIdentifier(
            existing,
            filename: item.filename,
            pairedFilename: item.pairedVideoFilename
        ) {
            return existing
        }
        let identifiers = try await savePhotosBatch([item])
        guard let identifier = identifiers[item.key] else {
            throw DeferredPhotoProcessingError.photoLibraryReadbackFailed(item.filename)
        }
        return identifier
    }

    func savePhotosBatch(_ items: [PhotoSaveItem]) async throws -> [String: String] {
        guard !items.isEmpty else { return [:] }
        let placeholders = try await createAssets(items)
        var identifiers: [String: String] = [:]
        for item in items {
            guard let identifier = placeholders[item.key],
                  validPhotoIdentifier(
                    identifier,
                    filename: item.filename,
                    pairedFilename: item.pairedVideoFilename
                  ) else { continue }
            identifiers[item.key] = identifier
        }
        saved(Array(identifiers.values))
        return identifiers
    }

    func savePhoto(
        data: Data,
        filename: String,
        capturedAt: Date,
        location: CLLocation?,
        pairedVideoData: Data? = nil,
        pairedVideoFilename: String? = nil
    ) async throws -> String {
        return try await savePhoto(PhotoSaveItem(
            key: "photo",
            data: data,
            filename: filename,
            capturedAt: capturedAt,
            location: location,
            pairedVideoData: pairedVideoData,
            pairedVideoFilename: pairedVideoFilename
        ))
    }

    private static func createPhotoAssets(_ items: [PhotoSaveItem]) async throws -> [String: String] {
        var placeholders: [String: String] = [:]
        try await PHPhotoLibrary.shared().performChanges {
            for item in items {
                let request = PHAssetCreationRequest.forAsset()
                request.creationDate = item.capturedAt
                request.location = item.location
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = item.filename
                request.addResource(with: item.isDeferredProxy ? .photoProxy : .photo, data: item.data, options: options)
                if let pairedVideoData = item.pairedVideoData,
                   let pairedVideoFilename = item.pairedVideoFilename {
                    let pairedOptions = PHAssetResourceCreationOptions()
                    pairedOptions.originalFilename = pairedVideoFilename
                    request.addResource(
                        with: .pairedVideo,
                        data: pairedVideoData,
                        options: pairedOptions
                    )
                }
                if let identifier = request.placeholderForCreatedAsset?.localIdentifier {
                    placeholders[item.key] = identifier
                }
            }
        }
        return placeholders
    }

    private static func liveAuthorizationIsGranted() -> Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        return status == .authorized || status == .limited
    }

    private static func liveValidPhotoIdentifier(
        _ identifier: String,
        filename: String,
        pairedFilename: String? = nil
    ) -> Bool {
        liveValidPhotoIdentifier(
            identifier,
            filenames: [filename],
            pairedFilename: pairedFilename
        )
    }

    private static func liveValidPhotoIdentifier(
        _ identifier: String,
        filenames: [String],
        pairedFilename: String? = nil
    ) -> Bool {
        guard let asset = PHAsset.fetchAssets(
            withLocalIdentifiers: [identifier],
            options: nil
        ).firstObject else { return false }
        let resources = PHAssetResource.assetResources(for: asset)
        guard resources.contains(where: {
            filenames.contains($0.originalFilename)
        }) else { return false }
        guard let pairedFilename else { return true }
        return resources.contains { $0.originalFilename == pairedFilename }
    }

    private static func liveExistingPhotoIdentifier(
        filename: String,
        capturedAt: Date,
        pairedFilename: String? = nil
    ) -> String? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(
            format: "creationDate >= %@ AND creationDate <= %@",
            capturedAt.addingTimeInterval(-2) as NSDate,
            capturedAt.addingTimeInterval(2) as NSDate
        )
        let assets = PHAsset.fetchAssets(with: .image, options: options)
        var identifier: String?
        assets.enumerateObjects { asset, _, stop in
            if liveValidPhotoIdentifier(
                asset.localIdentifier,
                filename: filename,
                pairedFilename: pairedFilename
            ) {
                identifier = asset.localIdentifier
                stop.pointee = true
            }
        }
        return identifier
    }

}
