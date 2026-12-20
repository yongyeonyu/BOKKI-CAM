import Combine
import CameraCore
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

    fileprivate let fetchResult: PHFetchResult<PHAsset>?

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
    private var refreshCoordinator = PhotoLibraryRefreshCoordinator()
    var isRefreshing: Bool { refreshCoordinator.isRunning }

    private enum RefreshWork: @unchecked Sendable {
        case full
        case changes(PHChange, PHFetchResult<PHAsset>)
    }

    private var hasStarted = false

    override init() {
        super.init()
        accessState = Self.accessState(for: PHPhotoLibrary.authorizationStatus(for: .readWrite))
        if !LaunchArguments.creatorFilterProbe { PHPhotoLibrary.shared().register(self) }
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
        guard !LaunchArguments.creatorFilterProbe, updateAccess(), let ticket = refreshCoordinator.request() else { return }
        fetch(ticket, work: .full)
    }

    private func fetch(_ ticket: PhotoLibraryRefreshCoordinator.Ticket, work: RefreshWork) {
        // PERF1011A1: cancelling an outer Task cannot stop a synchronous Photos
        // query. Keep it single-flight and perform one fresh trailing fetch.
        refreshTask = Task { @MainActor [weak self] in
            let fetched = await Task.detached(priority: .userInitiated) {
                let start = ProcessInfo.processInfo.systemUptime
                defer {
                    let stage: CameraPerformanceProbe.LatencyStage
                    switch work { case .full: stage = .albumFetch; case .changes: stage = .albumChangeDetails }
                    CameraPerformanceProbe.shared.recordLatency(stage,
                        milliseconds: (ProcessInfo.processInfo.systemUptime - start) * 1_000)
                }
                if case let .changes(change, previous) = work {
                    // nil means the observed result was unaffected, including
                    // unrelated albums. Photos supplies a full result even for
                    // nonincremental changes; no additional fetch is needed.
                    return change.changeDetails(for: previous)?.fetchResultAfterChanges
                }
                let options = PHFetchOptions()
                options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
                options.predicate = NSPredicate(
                    format: "mediaType == %d OR mediaType == %d",
                    PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue
                )
                return PHAsset.fetchAssets(with: options)
            }.value
            guard !Task.isCancelled, let self else { return }
            let previousAccess = self.accessState
            let canRead = self.updateAccess()
            if canRead, previousAccess != self.accessState { _ = self.refreshCoordinator.request() }
            let completion = self.refreshCoordinator.complete(ticket)
            self.refreshTask = nil
            if completion.publish, canRead, let fetched {
                self.assets = PhotoLibraryAssetCollection(fetchResult: fetched)
                self.hasLoadedAssets = true
                self.revision &+= 1
                CameraDiagnostics.shared.record("photo_library_refresh", fields: [
                    "asset_count": String(fetched.count),
                    "access": self.accessState == .limited ? "limited" : "authorized"
                ])
            }
            if let next = completion.next { self.fetch(next, work: .full) }
        }
    }

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let previousAccess = self.accessState
            guard self.updateAccess(), let ticket = self.refreshCoordinator.request() else { return }
            if previousAccess == self.accessState, let previous = self.assets.fetchResult {
                self.fetch(ticket, work: .changes(changeInstance, previous))
            } else {
                self.fetch(ticket, work: .full)
            }
        }
    }

    private func updateAccess() -> Bool {
        let current = Self.accessState(for: PHPhotoLibrary.authorizationStatus(for: .readWrite))
        if current != accessState {
            refreshCoordinator.invalidate()
            accessState = current
        }
        let canRead = current == .authorized || current == .limited
        if !canRead, hasLoadedAssets || !assets.isEmpty {
            assets = .empty
            hasLoadedAssets = false
            revision &+= 1
        }
        return canRead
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
