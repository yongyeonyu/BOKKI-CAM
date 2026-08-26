import AVKit
import Photos
import SwiftUI
import UIKit

private let photoLibraryImageManager = PHCachingImageManager()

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

@MainActor
final class PhotoLibraryMediaStore: NSObject, ObservableObject, PHPhotoLibraryChangeObserver {
    @Published private(set) var assets: [PhotoLibraryAsset] = []
    @Published private(set) var accessState: PhotoLibraryAccessState = .checking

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
        guard accessState == .authorized || accessState == .limited else {
            assets = []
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
        var loaded: [PhotoLibraryAsset] = []
        loaded.reserveCapacity(fetched.count)
        fetched.enumerateObjects { asset, _, _ in
            let kind: PhotoLibraryAsset.Kind = asset.mediaType == .video ? .video : .photo
            loaded.append(PhotoLibraryAsset(id: asset.localIdentifier, asset: asset, kind: kind))
        }
        assets = loaded
        CameraDiagnostics.shared.record("photo_library_refresh", fields: [
            "asset_count": String(loaded.count),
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

private enum PhotoLibraryPaging {
    static func prefetchIndices(selection: Int, count: Int) -> Set<Int> {
        guard count > 0 else { return [] }
        let lowerBound = max(0, selection - 1)
        let upperBound = min(count - 1, selection + 1)
        return Set(lowerBound...upperBound)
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

    static func updatePrefetch(
        assets: [PhotoLibraryAsset],
        selection: Int,
        targetSize: CGSize
    ) {
        let options = PHImageRequestOptions()
        options.deliveryMode = .fastFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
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

    func load(_ asset: PHAsset, targetSize: CGSize) {
        guard assetID != asset.localIdentifier || self.targetSize != targetSize || state != .loaded else { return }
        if let requestID {
            photoLibraryImageManager.cancelImageRequest(requestID)
        }
        assetID = asset.localIdentifier
        self.targetSize = targetSize
        image = nil
        state = .loading(progress: nil)

        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .exact
        options.isNetworkAccessAllowed = true
        options.isSynchronous = false
        options.progressHandler = { [weak self] progress, _, _, _ in
            Task { @MainActor [weak self] in
                guard let self, self.assetID == asset.localIdentifier else { return }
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
                guard let self, self.assetID == asset.localIdentifier else { return }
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
                    self.state = .failed("사진을 불러오지 못했습니다.")
                    CameraDiagnostics.shared.record("photo_library_image_failed", fields: [
                        "reason": "empty_result"
                    ])
                }
            }
        }
    }

    func cancel() {
        if let requestID {
            photoLibraryImageManager.cancelImageRequest(requestID)
            self.requestID = nil
        }
        if state != .loaded {
            assetID = nil
            state = .cancelled
            CameraDiagnostics.shared.record("photo_library_image_cancelled")
        }
    }

    deinit {
        if let requestID {
            photoLibraryImageManager.cancelImageRequest(requestID)
        }
    }
}

@MainActor
private final class PhotoLibraryVideoLoader: ObservableObject {
    @Published private(set) var player: AVPlayer?
    @Published private(set) var state: PhotoLibraryLoadState = .idle
    private let imageManager = PHCachingImageManager()
    private let playbackCoordinator: PhotoLibraryPlaybackCoordinator
    private var requestID: PHImageRequestID?
    private var assetID: String?

    init(playbackCoordinator: PhotoLibraryPlaybackCoordinator) {
        self.playbackCoordinator = playbackCoordinator
    }

    func load(_ asset: PHAsset) {
        guard assetID != asset.localIdentifier || state != .loaded else { return }
        stop()
        assetID = asset.localIdentifier
        state = .loading(progress: nil)

        let options = PHVideoRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        options.progressHandler = { [weak self] progress, _, _, _ in
            Task { @MainActor [weak self] in
                guard let self, self.assetID == asset.localIdentifier else { return }
                self.state = .loading(progress: max(0, min(1, progress)))
            }
        }
        requestID = imageManager.requestAVAsset(forVideo: asset, options: options) { [weak self] avAsset, _, info in
            let cancelled = (info?[PHImageCancelledKey] as? Bool) == true
            let error = info?[PHImageErrorKey] as? Error
            Task { @MainActor [weak self] in
                guard let self, self.assetID == asset.localIdentifier else { return }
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
                    self.state = .failed("비디오를 불러오지 못했습니다.")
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
        if let requestID {
            imageManager.cancelImageRequest(requestID)
            self.requestID = nil
        }
        if let player {
            player.pause()
            playbackCoordinator.unregister(player)
        }
        player = nil
        assetID = nil
        state = .cancelled
    }

    deinit {
        if let requestID {
            imageManager.cancelImageRequest(requestID)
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
    @StateObject private var store = PhotoLibraryMediaStore()
    @StateObject private var playbackCoordinator = PhotoLibraryPlaybackCoordinator()
    @State private var selection = 0
    @State private var selectedAssetID: String?
    @State private var gestureAxis: AlbumGestureAxis?
    @State private var horizontalDrag: CGFloat = 0
    @State private var dismissTranslation: CGFloat = 0
    @State private var isDismissing = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            content
        }
        .task { await store.start() }
        .onChange(of: store.assets) { oldAssets, newAssets in
            let previousID = selectedAssetID ?? oldAssets[safe: selection]?.id
            if let previousID, let newSelection = newAssets.firstIndex(where: { $0.id == previousID }) {
                selection = newSelection
            } else {
                selection = min(selection, max(newAssets.count - 1, 0))
            }
            selectedAssetID = newAssets[safe: selection]?.id
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var content: some View {
        switch store.accessState {
        case .checking:
            ProgressView("사진 보관함 확인 중")
                .tint(.white)
                .foregroundStyle(.white)
        case .denied:
            accessMessage(title: "사진 접근이 꺼져 있음", detail: "설정에서 ShotGuide의 사진 접근을 허용하세요.")
        case .restricted:
            accessMessage(title: "사진 접근이 제한됨", detail: "기기 관리 정책에서 사진 접근을 허용해야 합니다.")
        case .authorized, .limited:
            if store.assets.isEmpty {
                accessMessage(title: "사진과 비디오가 없음", detail: "기기 사진 앱에 저장된 항목이 여기에 표시됩니다.")
            } else {
                viewer
            }
        }
    }

    private var viewer: some View {
        GeometryReader { proxy in
            let viewport = proxy.size
            let targetSize = PhotoLibraryPaging.targetSize(viewport: viewport, scale: displayScale)
            ZStack(alignment: .topLeading) {
                LazyHStack(spacing: 0) {
                    ForEach(store.assets.indices, id: \.self) { index in
                        assetPage(at: index, viewport: viewport, targetSize: targetSize)
                    }
                }
                .frame(
                    width: viewport.width * CGFloat(store.assets.count),
                    height: viewport.height,
                    alignment: .leading
                )
                .offset(x: -CGFloat(selection) * viewport.width + horizontalDrag)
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
                    Button("완료") { close() }
                        .font(.body.weight(.semibold))
                        .accessibilityHint("사진 보관함을 닫습니다")
                    Spacer()
                    Text("\(selection + 1) / \(store.assets.count)")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.85))
                        .accessibilityLabel("\(selection + 1) / \(store.assets.count)")
                }
                .padding(.horizontal, 20)
                .padding(.top, proxy.safeAreaInsets.top + 8)
            }
            .frame(width: viewport.width, height: viewport.height)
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

    private func accessMessage(title: String, detail: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 44, weight: .semibold))
            Text(title).font(.headline)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.72))
                .multilineTextAlignment(.center)
            Button("닫기") { dismiss() }
                .buttonStyle(.borderedProminent)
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
        Group {
            if let image = loader.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else if case .failed(let message) = loader.state {
                PhotoLibraryRetryView(message: message) {
                    loader.load(asset, targetSize: targetSize)
                }
            } else if case .cancelled = loader.state, shouldLoad {
                ProgressView().tint(.white)
            } else if case .loading(let progress) = loader.state {
                PhotoLibraryLoadProgressView(progress: progress)
            } else {
                ProgressView().tint(.white)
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
        .accessibilityLabel("사진")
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
            } else if case .failed(let message) = loader.state {
                PhotoLibraryRetryView(message: message) {
                    loader.load(asset)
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
        .accessibilityLabel("비디오")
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
            Button("다시 시도", action: retry)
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
                Text("iCloud에서 불러오는 중 \(Int(progress * 100))%")
            } else {
                ProgressView().tint(.white)
                Text("iCloud에서 불러오는 중")
            }
        }
        .font(.footnote)
        .foregroundStyle(.white.opacity(0.9))
        .padding(24)
    }
}
