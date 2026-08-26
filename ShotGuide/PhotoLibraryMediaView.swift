import AVKit
import Photos
import SwiftUI
import UIKit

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
private final class PhotoLibraryImageLoader: ObservableObject {
    @Published private(set) var image: UIImage?
    private let imageManager = PHCachingImageManager()
    private var requestID: PHImageRequestID?
    private var assetID: String?

    func load(_ asset: PHAsset) {
        guard assetID != asset.localIdentifier else { return }
        if let requestID {
            imageManager.cancelImageRequest(requestID)
        }
        assetID = asset.localIdentifier
        image = nil

        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .none
        options.isNetworkAccessAllowed = true
        options.isSynchronous = false
        requestID = imageManager.requestImage(
            for: asset,
            targetSize: PHImageManagerMaximumSize,
            contentMode: .aspectFit,
            options: options
        ) { [weak self] image, _ in
            guard let image else { return }
            Task { @MainActor [weak self] in
                guard let self, self.assetID == asset.localIdentifier else { return }
                self.image = image
            }
        }
    }

    deinit {
        if let requestID {
            imageManager.cancelImageRequest(requestID)
        }
    }
}

@MainActor
private final class PhotoLibraryVideoLoader: ObservableObject {
    @Published private(set) var player: AVPlayer?
    private let imageManager = PHCachingImageManager()
    private let playbackCoordinator: PhotoLibraryPlaybackCoordinator
    private var requestID: PHImageRequestID?
    private var assetID: String?

    init(playbackCoordinator: PhotoLibraryPlaybackCoordinator) {
        self.playbackCoordinator = playbackCoordinator
    }

    func load(_ asset: PHAsset) {
        guard assetID != asset.localIdentifier else { return }
        stop()
        assetID = asset.localIdentifier

        let options = PHVideoRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        requestID = imageManager.requestAVAsset(forVideo: asset, options: options) { [weak self] avAsset, _, _ in
            guard let avAsset else { return }
            Task { @MainActor [weak self] in
                guard let self, self.assetID == asset.localIdentifier else { return }
                let player = AVPlayer(playerItem: AVPlayerItem(asset: avAsset))
                self.player = player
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
    @StateObject private var store = PhotoLibraryMediaStore()
    @StateObject private var playbackCoordinator = PhotoLibraryPlaybackCoordinator()
    @State private var selection = 0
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
        .onChange(of: store.assets.count) { _, count in
            selection = min(selection, max(count - 1, 0))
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
            ZStack(alignment: .top) {
                HStack(spacing: 0) {
                    ForEach(Array(store.assets.enumerated()), id: \.element.id) { index, asset in
                        PhotoLibraryAssetPage(
                            asset: asset,
                            isActive: index == selection,
                            playbackCoordinator: playbackCoordinator
                        )
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                    }
                }
                .offset(x: -CGFloat(selection) * proxy.size.width + horizontalDrag)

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
                .padding(.top, 12)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .contentShape(Rectangle())
            .offset(y: dismissTranslation)
            .opacity(max(0.2, 1 - dismissTranslation / max(proxy.size.height, 1) * 0.45))
            .gesture(albumGesture(width: proxy.size.width, height: proxy.size.height))
        }
        .ignoresSafeArea()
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
                defer {
                    gestureAxis = nil
                    horizontalDrag = 0
                }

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
                    }
                case .vertical:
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
                    break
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

private struct PhotoLibraryAssetPage: View {
    let asset: PhotoLibraryAsset
    let isActive: Bool
    let playbackCoordinator: PhotoLibraryPlaybackCoordinator

    var body: some View {
        switch asset.kind {
        case .photo:
            PhotoLibraryImagePage(asset: asset.asset)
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
    @StateObject private var loader = PhotoLibraryImageLoader()

    var body: some View {
        Group {
            if let image = loader.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: asset.localIdentifier) { loader.load(asset) }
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
        .accessibilityLabel("비디오")
    }
}
