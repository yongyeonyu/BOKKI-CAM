import CameraUI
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
    /// SAVEFMT1126: the format chosen at capture time.
    var saveFormat: CaptureSaveFormat? = nil
}

/// RELREVIEW1124: what one batch transaction produced. `createdUnverified` holds assets the transaction made
/// whose readback never matched, so a retry adopts them instead of creating a second copy.
struct DeferredPhotoBatchResult: Equatable {
    var saved: [String: String] = [:]
    var createdUnverified: [String: String] = [:]
}

struct DeferredPhotoLibraryWriter {
    typealias PhotoSaveItem = DeferredPhotoSaveItem
    static let readbackRetryAttempts = 3
    private let readbackRetryDelay: Duration
    private let authorization: () -> Bool
    private let createAssets: ([PhotoSaveItem]) async throws -> [String: String]
    private let readback: (String, [String], String?) -> Bool
    private let lookup: (String, Date, String?) -> String?
    private let saved: ([String]) -> Void
    private let exists: (String) -> Bool

    init(
        authorization: @escaping () -> Bool,
        createAssets: @escaping ([PhotoSaveItem]) async throws -> [String: String],
        readback: @escaping (String, [String], String?) -> Bool,
        lookup: @escaping (String, Date, String?) -> String?,
        saved: @escaping ([String]) -> Void,
        exists: @escaping (String) -> Bool = liveAssetExists,
        readbackRetryDelay: Duration = .milliseconds(150)
    ) {
        self.readbackRetryDelay = readbackRetryDelay
        self.authorization = authorization
        self.createAssets = createAssets
        self.readback = readback
        self.lookup = lookup
        self.saved = saved
        self.exists = exists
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

    /// PHOTODEL1116: true while Photos still has an asset under this identifier, whatever its name.
    func photoAssetExists(_ identifier: String) -> Bool { exists(identifier) }

    func existingPhotoIdentifier(filename: String, capturedAt: Date, pairedFilename: String? = nil) -> String? {
        lookup(filename, capturedAt, pairedFilename)
    }

    static func creatorRole(for key: String) -> String {
        if key == "original" { return "original" }
        if key == "processed" || (key.hasPrefix("derivative:") && key.count > "derivative:".count) {
            return "processed"
        }
        return "primary"
    }

    static func registerProjectPhoto(_ identifier: String, key: String, capturedAt: Date) async {
        await BokkiCreatorStore.saved([identifier], role: creatorRole(for: key), capturedAt: capturedAt)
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
            await Self.registerProjectPhoto(existing, key: item.key, capturedAt: item.capturedAt)
            return existing
        }
        let batch = try await savePhotosBatchResult([item])
        // RELREVIEW1124: an asset this transaction made but could not read back is still ours; keep it
        // rather than failing and letting the next retry create a second copy.
        if let unverified = batch.createdUnverified[item.key], photoAssetExists(unverified) {
            await Self.registerProjectPhoto(unverified, key: item.key, capturedAt: item.capturedAt)
            return unverified
        }
        guard let identifier = batch.saved[item.key] else {
            throw DeferredPhotoProcessingError.photoLibraryReadbackFailed(item.filename)
        }
        return identifier
    }

    func savePhotosBatch(_ requested: [PhotoSaveItem]) async throws -> [String: String] {
        try await savePhotosBatchResult(requested).saved
    }

    func savePhotosBatchResult(_ requested: [PhotoSaveItem]) async throws -> DeferredPhotoBatchResult {
        guard !requested.isEmpty else { return DeferredPhotoBatchResult() }
        // SAVEFMT1030: PNG is chosen in the top-right format menu and applied here, where every
        // processed still passes on its way to Photos. The file name follows, so the readback matches.
        let items = requested.map { item -> PhotoSaveItem in
            guard !item.isDeferredProxy, item.pairedVideoData == nil else { return item }
            let converted = SaveFormatConverter.photoForSaving(item.data, format: item.saveFormat)
            guard converted.starts(with: [0x89, 0x50, 0x4E, 0x47]) else { return item }
            return PhotoSaveItem(
                key: item.key, data: converted,
                filename: (item.filename as NSString).deletingPathExtension + ".png",
                capturedAt: item.capturedAt, location: item.location,
                pairedVideoData: nil, pairedVideoFilename: nil, isDeferredProxy: false
            )
        }
        let placeholders = try await createAssets(items)
        var result = DeferredPhotoBatchResult()
        for item in items {
            guard let identifier = placeholders[item.key] else { continue }
            if let verified = try await verifiedIdentifier(for: item, created: identifier) {
                result.saved[item.key] = verified
                await Self.registerProjectPhoto(verified, key: item.key, capturedAt: item.capturedAt)
            } else {
                result.createdUnverified[item.key] = identifier
            }
        }
        saved(Array(result.saved.values))
        // RELREVIEW1124: say "saved" only when every requested photo was confirmed.
        if result.saved.count == items.count {
            CameraUserNotice.post("Photo saved")
        } else if !result.saved.isEmpty {
            CameraUserNotice.post("Photo saved · \(result.saved.count) of \(items.count)")
        }
        return result
    }

    /// RELREVIEW1124: the asset exists the moment the transaction ends, but the library can lag before its
    /// resources read back. Look again a few times, then by capture time, before calling it unverified.
    private func verifiedIdentifier(for item: PhotoSaveItem, created identifier: String) async throws -> String? {
        for attempt in 0...Self.readbackRetryAttempts {
            if validPhotoIdentifier(identifier, filename: item.filename, pairedFilename: item.pairedVideoFilename) {
                return identifier
            }
            if attempt < Self.readbackRetryAttempts { try await Task.sleep(for: readbackRetryDelay) }
        }
        if let found = existingPhotoIdentifier(
            filename: item.filename, capturedAt: item.capturedAt, pairedFilename: item.pairedVideoFilename
        ), validPhotoIdentifier(found, filename: item.filename, pairedFilename: item.pairedVideoFilename) {
            return found
        }
        return nil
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
        return matchesResources(of: asset, filenames: filenames, pairedFilename: pairedFilename)
    }

    private static func matchesResources(of asset: PHAsset, filenames: [String], pairedFilename: String?) -> Bool {
        let resources = PHAssetResource.assetResources(for: asset)
        // SAVEFMT1030: a still saved as PNG keeps its name with a `.png` extension.
        let accepted = Set(filenames + filenames.map { ($0 as NSString).deletingPathExtension + ".png" })
        guard resources.contains(where: {
            accepted.contains($0.originalFilename)
        }) else { return false }
        guard let pairedFilename else { return true }
        return resources.contains { $0.originalFilename == pairedFilename }
    }

    static func liveAssetExists(_ identifier: String) -> Bool {
        PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).count > 0
    }

    private static func liveExistingPhotoIdentifier(
        filename: String,
        capturedAt: Date,
        pairedFilename: String? = nil
    ) -> String? {
        if LaunchArguments.creatorFilterProbe { return nil }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(
            format: "creationDate >= %@ AND creationDate <= %@",
            capturedAt.addingTimeInterval(-2) as NSDate,
            capturedAt.addingTimeInterval(2) as NSDate
        )
        let assets = PHAsset.fetchAssets(with: .image, options: options)
        var identifier: String?
        assets.enumerateObjects { asset, _, stop in
            if matchesResources(
                of: asset,
                filenames: [filename],
                pairedFilename: pairedFilename
            ) {
                identifier = asset.localIdentifier
                stop.pointee = true
            }
        }
        return identifier
    }

}
