import AVKit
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

    private var hasStarted = false

    override init() {
        super.init()
        accessState = Self.accessState(for: PHPhotoLibrary.authorizationStatus(for: .readWrite))
        PHPhotoLibrary.shared().register(self)
    }

    deinit {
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
        accessState = Self.accessState(for: PHPhotoLibrary.authorizationStatus(for: .readWrite))
        guard accessState == .authorized || accessState == .limited else {
            assets = .empty
            revision &+= 1
            return
        }

        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(
            format: "mediaType == %d OR mediaType == %d",
            PHAssetMediaType.image.rawValue,
            PHAssetMediaType.video.rawValue
        )

        let fetched = PHAsset.fetchAssets(with: options)
        assets = PhotoLibraryAssetCollection(fetchResult: fetched)
        revision &+= 1
        CameraDiagnostics.shared.record("photo_library_refresh", fields: [
            "asset_count": String(fetched.count),
            "access": accessState == .limited ? "limited" : "authorized"
        ])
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

@MainActor
private enum PhotoLibraryLoadState: Equatable {
    case idle
    case loading(progress: Double?)
    case loaded
    case failed(String)
    case cancelled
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
    @Published private(set) var state: PhotoLibraryLoadState = .idle
    private var requestID: PHImageRequestID?
    private var assetID: String?
    private var targetSize: CGSize = .zero
    private var timeoutTask: Task<Void, Never>?
    private var generation = 0

    static func updatePrefetch(
        assets: PhotoLibraryAssetCollection,
        selection: Int,
        targetSize: CGSize
    ) {
        let options = PHImageRequestOptions()
        options.deliveryMode = .fastFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false
        let indices = PhotoLibraryPaging.prefetchIndices(selection: selection, count: assets.count)
        let prefetchAssets: [PHAsset] = indices.compactMap { index -> PHAsset? in
            guard assets.indices.contains(index), assets[index].kind == .photo else { return nil }
            return assets[index].asset
        }
        photoLibraryImageManager.stopCachingImagesForAllAssets()
        guard !prefetchAssets.isEmpty else { return }
        photoLibraryImageManager.startCachingImages(
            for: prefetchAssets,
            targetSize: targetSize,
            contentMode: .aspectFit,
            options: options
        )
    }

    func load(_ asset: PHAsset, targetSize: CGSize, allowNetwork: Bool = false) {
        guard assetID != asset.localIdentifier || self.targetSize != targetSize || state != .loaded else { return }
        if let requestID {
            photoLibraryImageManager.cancelImageRequest(requestID)
            self.requestID = nil
        }
        generation &+= 1
        let requestGeneration = generation
        assetID = asset.localIdentifier
        self.targetSize = targetSize
        image = nil
        state = .loading(progress: nil)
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
        options.deliveryMode = .opportunistic
        options.resizeMode = .exact
        options.isNetworkAccessAllowed = allowNetwork
        options.isSynchronous = false
        options.progressHandler = { [weak self] progress, _, _, _ in
            Task { @MainActor [weak self] in
                guard let self,
                      self.generation == requestGeneration,
                      self.assetID == asset.localIdentifier else { return }
                self.state = .loading(progress: max(0, min(1, progress)))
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
                } else if let error {
                    self.state = .failed(error.localizedDescription)
                    CameraDiagnostics.shared.record("photo_library_image_failed", fields: [
                        "reason": "photo_request_error"
                    ])
                } else if let image {
                    self.image = image
                    self.state = degraded ? .loading(progress: nil) : .loaded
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
private final class PhotoLibraryVideoLoader: ObservableObject {
    @Published private(set) var player: AVPlayer?
    @Published private(set) var poster: UIImage?
    @Published private(set) var state: PhotoLibraryLoadState = .idle
    private let imageManager = PHCachingImageManager()
    private let playbackCoordinator: PhotoLibraryPlaybackCoordinator
    private var requestID: PHImageRequestID?
    private var posterRequestID: PHImageRequestID?
    private var assetID: String?
    private var timeoutTask: Task<Void, Never>?
    private var generation = 0

    init(playbackCoordinator: PhotoLibraryPlaybackCoordinator) {
        self.playbackCoordinator = playbackCoordinator
    }

    func load(_ asset: PHAsset, allowNetwork: Bool = false) {
        guard assetID != asset.localIdentifier || state != .loaded else { return }
        stop()
        generation &+= 1
        let requestGeneration = generation
        assetID = asset.localIdentifier
        poster = nil
        state = .loading(progress: nil)
        timeoutTask?.cancel()
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled, let self,
                  self.generation == requestGeneration,
                  self.assetID == asset.localIdentifier,
                  self.state != .loaded else { return }
            if let requestID = self.requestID {
                self.imageManager.cancelImageRequest(requestID)
                self.requestID = nil
            }
            self.generation &+= 1
            self.state = .failed("Timed out while loading the video.")
            CameraDiagnostics.shared.record("photo_library_video_timeout")
        }

        let posterOptions = PHImageRequestOptions()
        posterOptions.deliveryMode = .fastFormat
        posterOptions.resizeMode = .fast
        posterOptions.isNetworkAccessAllowed = allowNetwork
        posterRequestID = imageManager.requestImage(
            for: asset,
            targetSize: CGSize(width: 1_024, height: 1_024),
            contentMode: .aspectFit,
            options: posterOptions
        ) { [weak self] image, info in
            let cancelled = (info?[PHImageCancelledKey] as? Bool) == true
            Task { @MainActor [weak self] in
                guard let self,
                      self.generation == requestGeneration,
                      self.assetID == asset.localIdentifier,
                      !cancelled else { return }
                if let image {
                    self.poster = image
                }
            }
        }

        let options = PHVideoRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = allowNetwork
        options.progressHandler = { [weak self] progress, _, _, _ in
            Task { @MainActor [weak self] in
                guard let self,
                      self.generation == requestGeneration,
                      self.assetID == asset.localIdentifier else { return }
                self.state = .loading(progress: max(0, min(1, progress)))
            }
        }
        requestID = imageManager.requestAVAsset(forVideo: asset, options: options) { [weak self] avAsset, _, info in
            let cancelled = (info?[PHImageCancelledKey] as? Bool) == true
            let error = info?[PHImageErrorKey] as? Error
            Task { @MainActor [weak self] in
                guard let self,
                      self.generation == requestGeneration,
                      self.assetID == asset.localIdentifier else { return }
                self.timeoutTask?.cancel()
                self.timeoutTask = nil
                self.requestID = nil
                if cancelled {
                    self.state = .cancelled
                    CameraDiagnostics.shared.record("photo_library_video_cancelled")
                    return
                }
                if let error {
                    self.state = .failed(error.localizedDescription)
                    CameraDiagnostics.shared.record("photo_library_video_failed", fields: [
                        "reason": "video_request_error"
                    ])
                    return
                }
                guard let avAsset else {
                    self.state = .failed("Could not load the video.")
                    CameraDiagnostics.shared.record("photo_library_video_failed", fields: [
                        "reason": "empty_result"
                    ])
                    return
                }
                let player = AVPlayer(playerItem: AVPlayerItem(asset: avAsset))
                self.player = player
                self.state = .loaded
                self.playbackCoordinator.register(player)
                player.play()
            }
        }
    }

    func stop() {
        timeoutTask?.cancel()
        timeoutTask = nil
        generation &+= 1
        let hadRequest = requestID != nil
        let hadPoster = posterRequestID != nil
        let hadPlayer = player != nil
        if let requestID {
            imageManager.cancelImageRequest(requestID)
            self.requestID = nil
        }
        if let posterRequestID {
            imageManager.cancelImageRequest(posterRequestID)
            self.posterRequestID = nil
        }
        if let player {
            player.pause()
            playbackCoordinator.unregister(player)
        }
        player = nil
        poster = nil
        assetID = nil
        if hadRequest || hadPoster || hadPlayer {
            state = .cancelled
        } else if case .loading = state {
            state = .cancelled
        }
    }

    deinit {
        timeoutTask?.cancel()
        if let requestID {
            imageManager.cancelImageRequest(requestID)
        }
        if let posterRequestID {
            imageManager.cancelImageRequest(posterRequestID)
        }
    }
}

@MainActor
private final class PhotoLibraryPlaybackCoordinator: ObservableObject {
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
                    ForEach(pageIndices, id: \.self) { index in
                        assetPage(at: index, viewport: viewport, targetSize: targetSize)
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
        at index: Int,
        viewport: CGSize,
        targetSize: CGSize
    ) -> some View {
        let asset = store.assets[index]
        return PhotoLibraryAssetPage(
            asset: asset,
            isActive: index == selection,
            isPrefetchTarget: abs(index - selection) <= 1,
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
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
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
    let shouldLoad: Bool
    let targetSize: CGSize
    @StateObject private var loader = PhotoLibraryImageLoader()

    var body: some View {
        ZStack {
            if let image = loader.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                switch loader.state {
                case .failed(let message):
                    PhotoLibraryRetryView(message: message) {
                        loader.load(asset, targetSize: targetSize, allowNetwork: true)
                    }
                case .loading, .idle:
                    PhotoLibraryLoadProgressView(progress: nil)
                case .cancelled:
                    if shouldLoad {
                        PhotoLibraryLoadProgressView(progress: nil)
                    } else {
                        Color.clear
                    }
                case .loaded:
                    Color.clear
                }
            }

            if case .loading(let progress) = loader.state, loader.image != nil {
                PhotoLibraryLoadProgressView(progress: progress)
            }
            if case .failed(let message) = loader.state, loader.image != nil {
                PhotoLibraryRetryView(message: message) {
                    loader.load(asset, targetSize: targetSize, allowNetwork: true)
                }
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
        Group {
            if let player = loader.player {
                VideoPlayer(player: player)
                    .onDisappear { loader.stop() }
            } else if let poster = loader.poster {
                ZStack {
                    Image(uiImage: poster)
                        .resizable()
                        .scaledToFit()
                    if case .loading(let progress) = loader.state {
                        PhotoLibraryLoadProgressView(progress: progress)
                    } else if case .failed(let message) = loader.state {
                        PhotoLibraryRetryView(message: message) {
                            loader.load(asset, allowNetwork: true)
                        }
                    }
                }
            } else if case .failed(let message) = loader.state {
                PhotoLibraryRetryView(message: message) {
                    loader.load(asset, allowNetwork: true)
                }
            } else if case .loading(let progress) = loader.state {
                PhotoLibraryLoadProgressView(progress: progress)
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: asset.localIdentifier) {
            if isActive {
                loader.load(asset)
            }
        }
        .onChange(of: isActive) { _, active in
            if active {
                loader.load(asset)
            } else {
                loader.stop()
            }
        }
        .onDisappear { loader.stop() }
        .accessibilityLabel("Video")
    }
}

private struct PhotoLibraryRetryView: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "icloud.slash")
                .font(.title2)
            Text(message)
                .font(.footnote)
                .multilineTextAlignment(.center)
            Button("Try Again", action: retry)
                .buttonStyle(.bordered)
        }
        .foregroundStyle(.white.opacity(0.9))
        .padding(24)
    }
}

private struct PhotoLibraryLoadProgressView: View {
    let progress: Double?

    var body: some View {
        VStack(spacing: 10) {
            if let progress {
                ProgressView(value: progress)
                    .tint(.white)
                    .frame(width: 160)
                Text("Loading from iCloud \(Int(progress * 100))%")
            } else {
                ProgressView().tint(.white)
                Text("Loading from iCloud")
            }
        }
        .font(.footnote)
        .foregroundStyle(.white.opacity(0.9))
        .padding(24)
    }
}
