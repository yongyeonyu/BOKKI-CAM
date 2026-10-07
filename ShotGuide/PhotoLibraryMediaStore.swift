import Combine
import Foundation
import Photos

enum PhotoLibraryAccessState: Equatable {
    case checking
    case authorized
    case limited
    case denied
    case restricted
}

struct PhotoLibraryAsset: Identifiable, Hashable {
    enum Kind: Hashable {
        case photo
        case video
    }

    let id: String
    let asset: PHAsset
    let kind: Kind

    static func == (lhs: PhotoLibraryAsset, rhs: PhotoLibraryAsset) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

struct PhotoLibraryAssetCollection: RandomAccessCollection {
    typealias Index = Int

    private let fetchResult: PHFetchResult<PHAsset>?

    static let empty = PhotoLibraryAssetCollection(fetchResult: nil)

    init(fetchResult: PHFetchResult<PHAsset>?) {
        self.fetchResult = fetchResult
    }

    var startIndex: Int { 0 }
    var endIndex: Int { fetchResult?.count ?? 0 }

    subscript(position: Int) -> PhotoLibraryAsset {
        precondition(indices.contains(position), "Photo library asset index out of range")
        let asset = fetchResult!.object(at: position)
        return PhotoLibraryAsset(
            id: asset.localIdentifier,
            asset: asset,
            kind: asset.mediaType == .video ? .video : .photo
        )
    }
}

@MainActor
final class PhotoLibraryMediaStore: NSObject, ObservableObject, PHPhotoLibraryChangeObserver {
    @Published private(set) var assets: PhotoLibraryAssetCollection = .empty
    @Published private(set) var accessState: PhotoLibraryAccessState = .checking
    @Published private(set) var revision = 0
    @Published private(set) var hasLoadedAssets = false
    private var refreshTask: Task<Void, Never>?

    private var hasStarted = false

    override init() {
        super.init()
        accessState = Self.accessState(for: PHPhotoLibrary.authorizationStatus(for: .readWrite))
        PHPhotoLibrary.shared().register(self)
    }

    deinit {
        refreshTask?.cancel()
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
    }

    func start() async {
        guard !hasStarted else { return }
        hasStarted = true

        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined {
            status = await withCheckedContinuation { continuation in
                PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                    continuation.resume(returning: status)
                }
            }
        }

        accessState = Self.accessState(for: status)
        refresh()
    }

    func refresh() {
        refreshTask?.cancel()
        accessState = Self.accessState(for: PHPhotoLibrary.authorizationStatus(for: .readWrite))
        guard accessState == .authorized || accessState == .limited else {
            assets = .empty
            revision &+= 1
            return
        }

        // CINALB1006: warming the Photos database must not block the first
        // album frame or the camera UI. Publish only the finished fetch result.
        refreshTask = Task { @MainActor [weak self] in
            let fetched = await Task.detached(priority: .userInitiated) {
                let options = PHFetchOptions()
                options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
                options.predicate = NSPredicate(
                    format: "mediaType == %d OR mediaType == %d",
                    PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue
                )
                return PHAsset.fetchAssets(with: options)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.assets = PhotoLibraryAssetCollection(fetchResult: fetched)
            self.hasLoadedAssets = true
            self.revision &+= 1
            CameraDiagnostics.shared.record("photo_library_refresh", fields: [
                "asset_count": String(fetched.count),
                "access": self.accessState == .limited ? "limited" : "authorized"
            ])
        }
    }

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor [weak self] in
            self?.refresh()
        }
    }

    private static func accessState(for status: PHAuthorizationStatus) -> PhotoLibraryAccessState {
        switch status {
        case .authorized: .authorized
        case .limited: .limited
        case .restricted: .restricted
        case .denied: .denied
        case .notDetermined: .checking
        @unknown default: .denied
        }
    }
}
