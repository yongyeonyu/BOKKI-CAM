import AVKit
import CameraCore
import CoreTransferable
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import UIKit

private let photoLibraryImageManager = PHCachingImageManager()

private struct PhotoLibraryPickedFile: Transferable, Sendable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .item) { received in
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("shotguide-picker-\(UUID().uuidString)")
            try FileManager.default.copyItem(at: received.file, to: destination)
            return PhotoLibraryPickedFile(url: destination)
        }
    }
}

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

enum PhotoLibraryPaging {
    static func prefetchIndices(selection: Int, count: Int) -> Set<Int> {
        guard count > 0 else { return [] }
        let selected = min(max(selection, 0), count - 1)
        let lowerBound = max(0, selected - 1)
        let upperBound = min(count - 1, selected + 1)
        return Set(lowerBound...upperBound)
    }

    static func pageIndices(selection: Int, count: Int) -> [Int] {
        guard count > 0 else { return [] }
        let selected = min(max(selection, 0), count - 1)
        let lowerBound = max(0, selected - 1)
        let upperBound = min(count - 1, selected + 1)
        return Array(lowerBound...upperBound)
    }

    static func targetSize(viewport: CGSize, scale: CGFloat) -> CGSize {
        CGSize(
            width: max(1, ceil(viewport.width * scale)),
            height: max(1, ceil(viewport.height * scale))
        )
    }
}

@MainActor
private final class PhotoLibraryImageLoader: ObservableObject {
    @Published private(set) var image: UIImage?
    @Published private(set) var state: PhotoLibraryLoadPhase = .idle
    private var requestID: PHImageRequestID?
    private var assetID: String?
    private var targetSize: CGSize = .zero
    private var timeoutTask: Task<Void, Never>?
    private var generation = 0
    private var lastProgressUpdate = Date.distantPast
    private static var prefetchedAssets: [String: PHAsset] = [:]
    private static var prefetchedSize: CGSize = .zero

    static func updatePrefetch(
        assets: PhotoLibraryAssetCollection,
        selection: Int,
        targetSize: CGSize
    ) {
        let options = PHImageRequestOptions()
        options.version = .current
        options.deliveryMode = .opportunistic
        options.resizeMode = .exact
        options.isNetworkAccessAllowed = false
        let indices = PhotoLibraryPaging.prefetchIndices(selection: selection, count: assets.count)
        let prefetchAssets: [PHAsset] = indices.compactMap { index -> PHAsset? in
            guard assets.indices.contains(index), assets[index].kind == .photo else { return nil }
            return assets[index].asset
        }
        // CINALB1006: preserve overlapping neighbours and match load options.
        // Clearing the entire cache on every swipe throws away the next image.
        let next = Dictionary(uniqueKeysWithValues: prefetchAssets.map { ($0.localIdentifier, $0) })
        let sizeChanged = prefetchedSize != targetSize
        let removed = prefetchedAssets.values.filter { sizeChanged || next[$0.localIdentifier] == nil }
        let added = prefetchAssets.filter { sizeChanged || prefetchedAssets[$0.localIdentifier] == nil }
        if !removed.isEmpty {
            photoLibraryImageManager.stopCachingImages(
                for: Array(removed), targetSize: prefetchedSize, contentMode: .aspectFit, options: options
            )
        }
        if !added.isEmpty {
            photoLibraryImageManager.startCachingImages(
                for: added, targetSize: targetSize, contentMode: .aspectFit, options: options
            )
        }
        prefetchedAssets = next
        prefetchedSize = targetSize
    }

    func load(_ asset: PHAsset, targetSize: CGSize, allowNetwork: Bool = false) {
        guard assetID != asset.localIdentifier || self.targetSize != targetSize || !state.canReuseRequest else { return }
        if let requestID {
            photoLibraryImageManager.cancelImageRequest(requestID)
            self.requestID = nil
        }
        generation &+= 1
        let requestGeneration = generation
        assetID = asset.localIdentifier
        self.targetSize = targetSize
        image = nil
        state = .preparing
        lastProgressUpdate = .distantPast
        timeoutTask?.cancel()
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, let self,
                  self.generation == requestGeneration,
                  self.assetID == asset.localIdentifier,
                  self.state != .loaded else { return }
            if let requestID = self.requestID {
                photoLibraryImageManager.cancelImageRequest(requestID)
                self.requestID = nil
            }
            self.generation &+= 1
            self.state = .failed("Timed out while loading the photo.")
            CameraDiagnostics.shared.record("photo_library_image_timeout")
        }

        let options = PHImageRequestOptions()
        options.version = .current
        options.deliveryMode = .opportunistic
        options.resizeMode = .exact
        options.isNetworkAccessAllowed = allowNetwork
        options.isSynchronous = false
        options.progressHandler = { [weak self] progress, _, _, _ in
            Task { @MainActor [weak self] in
                guard let self,
                      self.generation == requestGeneration,
                      self.assetID == asset.localIdentifier, self.state.isLoading else { return }
                let now = Date()
                guard now.timeIntervalSince(self.lastProgressUpdate) >= 0.1 || progress >= 1 else { return }
                self.lastProgressUpdate = now
                self.state = .downloadProgress(progress)
            }
        }
        requestID = photoLibraryImageManager.requestImage(
            for: asset,
            targetSize: targetSize,
            contentMode: .aspectFit,
            options: options
        ) { [weak self] image, info in
            let cancelled = (info?[PHImageCancelledKey] as? Bool) == true
            let error = info?[PHImageErrorKey] as? Error
            let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) == true
            let inCloud = (info?[PHImageResultIsInCloudKey] as? Bool) == true
            Task { @MainActor [weak self] in
                guard let self,
                      self.generation == requestGeneration,
                      self.assetID == asset.localIdentifier else { return }
                let isTerminal = cancelled || error != nil || !degraded
                if isTerminal {
                    self.timeoutTask?.cancel()
                    self.requestID = nil
                    self.timeoutTask = nil
                }
                if cancelled {
                    self.state = .cancelled
                    CameraDiagnostics.shared.record("photo_library_image_cancelled")
                } else if image == nil, inCloud, !allowNetwork {
                    self.state = .requiresDownload
                } else if let error {
                    self.state = .failed(error.localizedDescription)
                    CameraDiagnostics.shared.record("photo_library_image_failed", fields: [
                        "reason": "photo_request_error"
                    ])
                } else if let image {
                    self.image = image
                    if !degraded { self.state = .loaded }
                } else if !degraded {
                    self.state = .failed("Could not load the photo.")
                    CameraDiagnostics.shared.record("photo_library_image_failed", fields: [
                        "reason": "empty_result"
                    ])
                }
            }
        }
    }

    func cancel() {
        timeoutTask?.cancel()
        timeoutTask = nil
        generation &+= 1
        let hadRequest = requestID != nil
        if let requestID {
            photoLibraryImageManager.cancelImageRequest(requestID)
            self.requestID = nil
        }
        if hadRequest && state != .loaded {
            assetID = nil
            state = .cancelled
            CameraDiagnostics.shared.record("photo_library_image_cancelled")
        }
    }

    deinit {
        timeoutTask?.cancel()
        if let requestID {
            photoLibraryImageManager.cancelImageRequest(requestID)
        }
    }
}

@MainActor
final class PhotoLibraryVideoLoader: ObservableObject {
    @Published private(set) var player: AVPlayer?
    @Published private(set) var poster: UIImage?
    @Published private(set) var state: PhotoLibraryLoadPhase = .idle
    private let imageManager: PHImageManager
    private let playbackCoordinator: PhotoLibraryPlaybackCoordinator
    private var requestID: PHImageRequestID?
    private var posterRequestID: PHImageRequestID?
    private var assetID: String?
    private var timeoutTask: Task<Void, Never>?
    private var itemObservation: NSKeyValueObservation?
    private var generation = 0
    private var requestStarted = 0.0
    private var lastActivity = 0.0
    private var lastProgressUpdate = 0.0

    init(
        playbackCoordinator: PhotoLibraryPlaybackCoordinator,
        imageManager: PHImageManager = PHCachingImageManager()
    ) {
        self.playbackCoordinator = playbackCoordinator
        self.imageManager = imageManager
    }

    func load(_ asset: PHAsset, allowNetwork: Bool = false) {
        // CINALB1006: a page's task and activation can arrive together. Reuse
        // both ready and in-flight requests instead of cancelling local preparation.
        guard assetID != asset.localIdentifier || !state.canReuseRequest else { return }
        stop()
        let requestGeneration = generation
        assetID = asset.localIdentifier
        state = .preparing
        requestStarted = ProcessInfo.processInfo.systemUptime
        lastActivity = requestStarted
        lastProgressUpdate = 0
        CameraDiagnostics.shared.record("photo_library_video_requested", fields: [
            "request_kind": "player_item", "version": "current", "quality": "high",
            "network_allowed": String(allowNetwork)
        ])
        timeoutTask = Task { [weak self] in
            // A large iCloud transfer may take longer than twenty seconds. Time
            // out only stalled requests, not a download that is making progress.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                guard !Task.isCancelled, let self,
                      self.generation == requestGeneration,
                      self.assetID == asset.localIdentifier,
                      self.state.isLoading else { return }
                if ProcessInfo.processInfo.systemUptime - self.lastActivity < 20 { continue }
                self.fail("Timed out while loading the video.", reason: "timeout")
                return
            }
        }

        let posterOptions = PHImageRequestOptions()
        posterOptions.version = .current
        posterOptions.deliveryMode = .fastFormat
        posterOptions.resizeMode = .fast
        // A locally cached poster is enough; never start a second cloud transfer.
        posterOptions.isNetworkAccessAllowed = false
        posterRequestID = imageManager.requestImage(
            for: asset, targetSize: CGSize(width: 1_024, height: 1_024),
            contentMode: .aspectFit, options: posterOptions
        ) { [weak self] image, info in
            let cancelled = (info?[PHImageCancelledKey] as? Bool) == true
            Task { @MainActor [weak self] in
                guard let self, self.generation == requestGeneration,
                      self.assetID == asset.localIdentifier, !cancelled else { return }
                self.posterRequestID = nil
                if let image { self.poster = image }
            }
        }

        let options = PHVideoRequestOptions()
        options.version = .current
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = allowNetwork
        options.progressHandler = { [weak self] progress, _, _, _ in
            Task { @MainActor [weak self] in
                guard let self, self.generation == requestGeneration,
                      self.assetID == asset.localIdentifier, self.state.isLoading else { return }
                let now = ProcessInfo.processInfo.systemUptime
                self.lastActivity = now
                if case .downloading(let previous) = self.state,
                   let previous, progress <= previous { return }
                guard now - self.lastProgressUpdate >= 0.1 || progress >= 1 else { return }
                self.lastProgressUpdate = now
                // Photos calls this only when retrieving unavailable local data
                // from iCloud (PHImageManager.h), not for local video decoding.
                self.state = .downloadProgress(progress)
            }
        }
        // CINALB1006: Photos supplies its playback item with current edits and
        // audio mix intact. No export, file copy, transcode or original-only path.
        requestID = imageManager.requestPlayerItem(forVideo: asset, options: options) { [weak self] item, info in
            let cancelled = (info?[PHImageCancelledKey] as? Bool) == true
            let error = info?[PHImageErrorKey] as? Error
            let inCloud = (info?[PHImageResultIsInCloudKey] as? Bool) == true
            Task { @MainActor [weak self] in
                guard let self, self.generation == requestGeneration,
                      self.assetID == asset.localIdentifier else { return }
                self.requestID = nil
                if cancelled {
                    self.timeoutTask?.cancel()
                    self.timeoutTask = nil
                    self.state = .cancelled
                    return
                }
                guard let item else {
                    self.timeoutTask?.cancel()
                    self.timeoutTask = nil
                    if inCloud && !allowNetwork {
                        self.state = .requiresDownload
                        CameraDiagnostics.shared.record("photo_library_video_cloud_only")
                    } else {
                        self.fail(error?.localizedDescription ?? "Could not load the video.", reason: "player_item_request")
                    }
                    return
                }
                let requestSeconds = ProcessInfo.processInfo.systemUptime - self.requestStarted
                let player = AVPlayer(playerItem: item)
                self.player = player
                self.playbackCoordinator.register(player)
                self.itemObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
                    let status = item.status
                    let message = item.error?.localizedDescription
                    Task { @MainActor [weak self] in
                        guard let self, self.generation == requestGeneration,
                              self.assetID == asset.localIdentifier,
                              self.player?.currentItem === item else { return }
                        switch status {
                        case .readyToPlay:
                            self.timeoutTask?.cancel()
                            self.timeoutTask = nil
                            self.itemObservation?.invalidate()
                            self.itemObservation = nil
                            self.state = .loaded
                            player.play()
                            CameraDiagnostics.shared.record("photo_library_video_ready", fields: [
                                "request_seconds": String(format: "%.4f", requestSeconds),
                                "ready_seconds": String(format: "%.4f", ProcessInfo.processInfo.systemUptime - self.requestStarted),
                                "network_allowed": String(allowNetwork), "request_kind": "player_item"
                            ])
                        case .failed:
                            self.fail(message ?? "Could not play the video.", reason: "player_item_failed")
                        case .unknown: break
                        @unknown default: break
                        }
                    }
                }
            }
        }
    }

    private func fail(_ message: String, reason: String) {
        // Invalidate first so cancelled Photos/KVO callbacks cannot revive playback.
        stop()
        state = .failed(message)
        CameraDiagnostics.shared.record("photo_library_video_failed", fields: ["reason": reason])
    }

    func stop() {
        timeoutTask?.cancel()
        timeoutTask = nil
        generation &+= 1
        itemObservation?.invalidate()
        itemObservation = nil
        if let requestID { imageManager.cancelImageRequest(requestID) }
        if let posterRequestID { imageManager.cancelImageRequest(posterRequestID) }
        requestID = nil
        posterRequestID = nil
        if let player {
            player.pause()
            playbackCoordinator.unregister(player)
        }
        player = nil
        poster = nil
        assetID = nil
        state = .cancelled
    }

    deinit {
        timeoutTask?.cancel()
        itemObservation?.invalidate()
        if let requestID { imageManager.cancelImageRequest(requestID) }
        if let posterRequestID { imageManager.cancelImageRequest(posterRequestID) }
    }
}

@MainActor
final class PhotoLibraryPlaybackCoordinator: ObservableObject {
    private var players: [ObjectIdentifier: AVPlayer] = [:]

    func register(_ player: AVPlayer) {
        players[ObjectIdentifier(player)] = player
    }

    func unregister(_ player: AVPlayer) {
        players.removeValue(forKey: ObjectIdentifier(player))
    }

    func pauseAll() {
        players.values.forEach { $0.pause() }
    }
}

struct PhotoLibraryView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var store = PhotoLibraryMediaStore()
    @StateObject private var playbackCoordinator = PhotoLibraryPlaybackCoordinator()
    @State private var selection = 0
    @State private var selectedAssetID: String?
    @State private var gestureAxis: AlbumGestureAxis?
    @State private var horizontalDrag: CGFloat = 0
    @State private var dismissTranslation: CGFloat = 0
    @State private var isDismissing = false
    @State private var systemPickerItem: PhotosPickerItem?
    @State private var systemPickedImage: UIImage?
    @State private var systemPickedPlayer: AVPlayer?
    @State private var systemPickedFileURL: URL?
    @State private var systemPickerTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            content
        }
        .task { await store.start() }
        .onChange(of: store.revision) { _, _ in
            if let selectedAssetID,
               let preservedSelection = store.assets.firstIndex(where: { $0.id == selectedAssetID }) {
                selection = preservedSelection
            } else {
                selection = min(selection, max(store.assets.count - 1, 0))
            }
            selectedAssetID = store.assets[safe: selection]?.id
        }
        .onChange(of: systemPickerItem) { _, item in
            loadSystemPickerItem(item)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                store.refresh()
            }
        }
        .onDisappear {
            clearSystemPickedMedia()
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var content: some View {
        switch store.accessState {
        case .checking:
            ProgressView("Checking Photos library")
                .tint(.white)
                .foregroundStyle(.white)
        case .denied:
            accessMessage(
                title: "Photos access is off",
                detail: "Allow ShotGuide to access Photos in Settings. Captured items stay in ShotGuide Pending until access is restored.",
                showsSettingsButton: true
            )
        case .restricted:
            accessMessage(title: "Photos access is restricted", detail: "Device management policy must allow Photos access.")
        case .authorized, .limited:
            if let systemPickedImage {
                systemPickedViewer(image: systemPickedImage)
            } else if let systemPickedPlayer {
                systemPickedViewer(player: systemPickedPlayer)
            } else if !store.hasLoadedAssets {
                ProgressView("Loading Photos library").tint(.white).foregroundStyle(.white)
            } else if store.assets.isEmpty {
                accessMessage(title: "No photos or videos", detail: "Items saved in the Photos app on this device appear here.")
            } else {
                viewer
            }
        }
    }

    private var viewer: some View {
        GeometryReader { proxy in
            let viewport = proxy.size
            let targetSize = PhotoLibraryPaging.targetSize(viewport: viewport, scale: displayScale)
            let pageIndices = PhotoLibraryPaging.pageIndices(
                selection: selection,
                count: store.assets.count
            )
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    // CINALB1006: an inserted asset must not retarget a live
                    // loader by its old numeric index and restart playback.
                    ForEach(pageIndices.map { store.assets[$0] }) { asset in
                        assetPage(asset: asset, viewport: viewport, targetSize: targetSize)
                    }
                }
                .frame(
                    width: viewport.width * CGFloat(pageIndices.count),
                    height: viewport.height,
                    alignment: .leading
                )
                .offset(
                    x: -CGFloat(selection - (pageIndices.first ?? selection)) * viewport.width
                        + horizontalDrag
                )
                .onAppear {
                    PhotoLibraryImageLoader.updatePrefetch(
                        assets: store.assets,
                        selection: selection,
                        targetSize: targetSize
                    )
                }
                .onChange(of: selection) { _, newSelection in
                    selectedAssetID = store.assets[safe: newSelection]?.id
                    PhotoLibraryImageLoader.updatePrefetch(
                        assets: store.assets,
                        selection: newSelection,
                        targetSize: targetSize
                    )
                }
                .onChange(of: targetSize) { _, size in
                    PhotoLibraryImageLoader.updatePrefetch(
                        assets: store.assets, selection: selection, targetSize: size
                    )
                }
                .onDisappear {
                    PhotoLibraryImageLoader.updatePrefetch(
                        assets: .empty, selection: 0, targetSize: targetSize
                    )
                }

                HStack {
                    Button("Done") { close() }
                        .font(.body.weight(.semibold))
                        .accessibilityHint("Closes the Photos library")
                        .accessibilityIdentifier("shotguide.photo.library.close")
                    Spacer()
                    PhotosPicker(
                        selection: $systemPickerItem,
                        matching: .any(of: [.images, .videos]),
                        photoLibrary: .shared()
                    ) {
                        Image(systemName: "photo.on.rectangle")
                    }
                    .accessibilityLabel("Choose from Photos")
                    .accessibilityHint("Opens a photo or video from the Photos library")
                    Text("\(selection + 1) / \(store.assets.count)")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.85))
                        .accessibilityLabel("\(selection + 1) / \(store.assets.count)")
                }
                .padding(.horizontal, 20)
                .padding(.top, proxy.safeAreaInsets.top + 8)
                .frame(width: viewport.width, alignment: .leading)
            }
            .frame(
                width: viewport.width,
                height: viewport.height,
                alignment: .topLeading
            )
            .clipped()
            .contentShape(Rectangle())
            .offset(y: dismissTranslation)
            .opacity(max(0.2, 1 - dismissTranslation / max(proxy.size.height, 1) * 0.45))
            .highPriorityGesture(albumGesture(width: proxy.size.width, height: proxy.size.height))
        }
        .ignoresSafeArea()
    }

    private func assetPage(
        asset: PhotoLibraryAsset,
        viewport: CGSize,
        targetSize: CGSize
    ) -> some View {
        PhotoLibraryAssetPage(
            asset: asset,
            isActive: asset.id == store.assets[safe: selection]?.id,
            isPrefetchTarget: true,
            targetSize: targetSize,
            playbackCoordinator: playbackCoordinator
        )
        .frame(width: viewport.width, height: viewport.height)
        .clipped()
    }

    private func albumGesture(width: CGFloat, height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .local)
            .onChanged { value in
                guard !isDismissing else { return }
                if gestureAxis == nil {
                    let dx = abs(value.translation.width)
                    let dy = abs(value.translation.height)
                    guard max(dx, dy) > 6 else { return }
                    gestureAxis = dx >= dy ? .horizontal : .vertical
                }

                switch gestureAxis {
                case .horizontal:
                    let isAtLeadingEdge = selection == 0 && value.translation.width > 0
                    let isAtTrailingEdge = selection == store.assets.count - 1 && value.translation.width < 0
                    horizontalDrag = (isAtLeadingEdge || isAtTrailingEdge)
                        ? value.translation.width * 0.25
                        : value.translation.width
                case .vertical:
                    dismissTranslation = max(0, value.translation.height) * 0.72
                case .none:
                    break
                }
            }
            .onEnded { value in
                defer { gestureAxis = nil }

                switch gestureAxis {
                case .horizontal:
                    let projected = value.predictedEndTranslation.width
                    let threshold = max(width * 0.2, 50)
                    let shouldAdvance = value.translation.width < -threshold || projected < -width * 0.35
                    let shouldRewind = value.translation.width > threshold || projected > width * 0.35
                    let nextSelection: Int
                    if shouldAdvance {
                        nextSelection = min(selection + 1, store.assets.count - 1)
                    } else if shouldRewind {
                        nextSelection = max(selection - 1, 0)
                    } else {
                        nextSelection = selection
                    }
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        selection = nextSelection
                        horizontalDrag = 0
                    }
                case .vertical:
                    horizontalDrag = 0
                    let projected = value.predictedEndTranslation.height
                    let shouldDismiss = value.translation.height > max(height * 0.2, 120) || projected > height * 0.35
                    if shouldDismiss {
                        isDismissing = true
                        playbackCoordinator.pauseAll()
                        withAnimation(.easeOut(duration: 0.18)) {
                            dismissTranslation = height
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                            dismiss()
                        }
                    } else {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                            dismissTranslation = 0
                        }
                    }
                case .none:
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.9)) {
                        horizontalDrag = 0
                    }
                }
            }
    }

    private func close() {
        playbackCoordinator.pauseAll()
        dismiss()
    }

    @ViewBuilder
    private func systemPickedViewer(image: UIImage) -> some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            PhotoQRCodeImageView(image: image, originalFileURL: systemPickedFileURL)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Button("Done") { close() }
                .font(.body.weight(.semibold))
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .accessibilityIdentifier("shotguide.photo.library.close")
        }
    }

    @ViewBuilder
    private func systemPickedViewer(player: AVPlayer) -> some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            VideoPlayer(player: player)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onAppear { player.play() }
            Button("Done") { close() }
                .font(.body.weight(.semibold))
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .accessibilityIdentifier("shotguide.photo.library.close")
        }
    }

    private func loadSystemPickerItem(_ item: PhotosPickerItem?) {
        clearSystemPickedMedia()
        guard let item else { return }

        systemPickerTask = Task { @MainActor in
            do {
                let pickedFile = try await item.loadTransferable(type: PhotoLibraryPickedFile.self)
                guard let pickedFile else {
                    CameraDiagnostics.shared.record("photo_library_picker_failed", fields: [
                        "reason": "empty_result"
                    ])
                    return
                }
                var keepFile = false
                defer {
                    if !keepFile {
                        try? FileManager.default.removeItem(at: pickedFile.url)
                    }
                }
                try Task.checkCancellation()
                if item.supportedContentTypes.contains(where: { $0.conforms(to: .image) }),
                   let image = UIImage(contentsOfFile: pickedFile.url.path) {
                    systemPickedFileURL = pickedFile.url
                    systemPickedImage = image
                    keepFile = true
                    CameraDiagnostics.shared.record("photo_library_picker_loaded", fields: [
                        "kind": "photo"
                    ])
                    return
                }

                let player = AVPlayer(url: pickedFile.url)
                systemPickedFileURL = pickedFile.url
                systemPickedPlayer = player
                keepFile = true
                CameraDiagnostics.shared.record("photo_library_picker_loaded", fields: [
                    "kind": "video"
                ])
            } catch is CancellationError {
                return
            } catch {
                CameraDiagnostics.shared.record(error: error, event: "photo_library_picker_failed")
            }
        }
    }

    private func clearSystemPickedMedia() {
        systemPickerTask?.cancel()
        systemPickerTask = nil
        systemPickedPlayer?.pause()
        systemPickedPlayer = nil
        systemPickedImage = nil
        if let url = systemPickedFileURL {
            try? FileManager.default.removeItem(at: url)
            systemPickedFileURL = nil
        }
    }

    private func accessMessage(
        title: String,
        detail: String,
        showsSettingsButton: Bool = false
    ) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 44, weight: .semibold))
            Text(title).font(.headline)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.72))
                .multilineTextAlignment(.center)
            Button("Close") { dismiss() }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("shotguide.photo.library.close")
            if showsSettingsButton {
                Button("Open Settings") {
                    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                    UIApplication.shared.open(url)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("shotguide.photo.library.openSettings")
            }
            PhotosPicker(
                selection: $systemPickerItem,
                matching: .any(of: [.images, .videos]),
                photoLibrary: .shared()
            ) {
                Label("Choose from Photos", systemImage: "photo.badge.plus")
            }
            .buttonStyle(.bordered)
        }
        .foregroundStyle(.white)
        .padding(28)
    }
}

private enum AlbumGestureAxis {
    case horizontal
    case vertical
}

private extension Collection {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

private struct PhotoLibraryAssetPage: View {
    let asset: PhotoLibraryAsset
    let isActive: Bool
    let isPrefetchTarget: Bool
    let targetSize: CGSize
    let playbackCoordinator: PhotoLibraryPlaybackCoordinator

    var body: some View {
        switch asset.kind {
        case .photo:
            PhotoLibraryImagePage(
                asset: asset.asset,
                isActive: isActive,
                shouldLoad: isPrefetchTarget,
                targetSize: targetSize
            )
        case .video:
            PhotoLibraryVideoPage(
                asset: asset.asset,
                isActive: isActive,
                playbackCoordinator: playbackCoordinator
            )
        }
    }
}

private struct PhotoLibraryImagePage: View {
    let asset: PHAsset
    let isActive: Bool
    let shouldLoad: Bool
    let targetSize: CGSize
    @StateObject private var loader = PhotoLibraryImageLoader()

    var body: some View {
        ZStack {
            if let image = loader.image {
                // QRPHOTO106: only the settled, selected photo is analyzed;
                // adjacent-page prefetch and local-first Photos loading stay intact.
                PhotoQRCodeImageView(image: image, isActive: isActive,
                                     isReady: loader.state == .loaded, asset: asset)
            }
            if case .requiresDownload = loader.state {
                PhotoLibraryRetryView(message: "Download this photo from iCloud to view it.", isCloudOnly: true) {
                    loader.load(asset, targetSize: targetSize, allowNetwork: true)
                }
            } else if case .failed(let message) = loader.state {
                PhotoLibraryRetryView(message: message) {
                    loader.load(asset, targetSize: targetSize)
                }
            } else if shouldLoad && (loader.state.isLoading || loader.image == nil) {
                PhotoLibraryLoadProgressView(phase: loader.state, isVideo: false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: "\(asset.localIdentifier)-\(Int(targetSize.width))-\(Int(targetSize.height))-\(shouldLoad)") {
            if shouldLoad {
                loader.load(asset, targetSize: targetSize)
            } else {
                loader.cancel()
            }
        }
        .onDisappear { loader.cancel() }
        .accessibilityLabel("Photo")
    }
}

private struct PhotoLibraryVideoPage: View {
    let asset: PHAsset
    let isActive: Bool
    @StateObject private var loader: PhotoLibraryVideoLoader

    init(
        asset: PHAsset,
        isActive: Bool,
        playbackCoordinator: PhotoLibraryPlaybackCoordinator
    ) {
        self.asset = asset
        self.isActive = isActive
        _loader = StateObject(wrappedValue: PhotoLibraryVideoLoader(playbackCoordinator: playbackCoordinator))
    }

    var body: some View {
        ZStack {
            if let poster = loader.poster {
                Image(uiImage: poster).resizable().scaledToFit()
            }
            if let player = loader.player {
                VideoPlayer(player: player).opacity(loader.state == .loaded ? 1 : 0)
            }
            if case .requiresDownload = loader.state {
                PhotoLibraryRetryView(message: "Download this video from iCloud to play it.", isCloudOnly: true) {
                    loader.load(asset, allowNetwork: true)
                }
            } else if case .failed(let message) = loader.state {
                PhotoLibraryRetryView(message: message) { loader.load(asset) }
            } else if isActive && (loader.state.isLoading || loader.player == nil) {
                PhotoLibraryLoadProgressView(phase: loader.state, isVideo: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: "\(asset.localIdentifier)-\(isActive)") {
            if isActive { loader.load(asset) } else { loader.stop() }
        }
        // Only the page owns the playback lifetime, not a replaced child view.
        .onDisappear { loader.stop() }
        .accessibilityLabel("Video")
    }
}

private struct PhotoLibraryRetryView: View {
    let message: String
    var isCloudOnly = false
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: isCloudOnly ? "icloud.and.arrow.down" : "exclamationmark.circle")
                .font(.title2)
            Text(message).font(.footnote).multilineTextAlignment(.center)
            if isCloudOnly {
                Button("Download from iCloud", action: retry).buttonStyle(.bordered)
            } else {
                Button("Try Again", action: retry).buttonStyle(.bordered)
            }
        }
        .foregroundStyle(.white.opacity(0.9))
        .padding(24)
    }
}

struct PhotoLibraryLoadProgressView: View {
    let phase: PhotoLibraryLoadPhase
    let isVideo: Bool

    var body: some View {
        VStack(spacing: 10) {
            if case .downloading(let progress) = phase {
                if let progress {
                    ProgressView(value: progress).tint(.white).frame(width: 160)
                    Text("Loading from iCloud \(Int(progress * 100))%")
                } else {
                    ProgressView().tint(.white)
                    Text("Loading from iCloud")
                }
            } else {
                ProgressView().tint(.white)
                if isVideo { Text("Preparing video") } else { Text("Loading photo") }
            }
        }
        .font(.footnote)
        .foregroundStyle(.white.opacity(0.9))
        .padding(24)
        .accessibilityIdentifier(phase.isLoading && phase != .preparing
            ? "shotguide.photo.library.cloudDownload" : "shotguide.photo.library.localPreparation")
    }
}
