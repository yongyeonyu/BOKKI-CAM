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
    private var requestID: PHImageRequestID?
    private var assetID: String?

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
                player.play()
            }
        }
    }

    func stop() {
        if let requestID {
            imageManager.cancelImageRequest(requestID)
            self.requestID = nil
        }
        player?.pause()
        player = nil
        assetID = nil
    }

    deinit {
        if let requestID {
            imageManager.cancelImageRequest(requestID)
        }
    }
}

struct PhotoLibraryView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var store = PhotoLibraryMediaStore()
    @State private var selection = 0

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
        TabView(selection: $selection) {
            ForEach(Array(store.assets.enumerated()), id: \.element.id) { index, asset in
                PhotoLibraryAssetPage(asset: asset)
                    .tag(index)
                    .ignoresSafeArea()
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .automatic))
        .overlay(alignment: .top) {
            HStack {
                Button("완료") { dismiss() }
                    .font(.body.weight(.semibold))
                Spacer()
                Text("\(selection + 1) / \(store.assets.count)")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.85))
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
        }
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

private struct PhotoLibraryAssetPage: View {
    let asset: PhotoLibraryAsset

    var body: some View {
        switch asset.kind {
        case .photo:
            PhotoLibraryImagePage(asset: asset.asset)
        case .video:
            PhotoLibraryVideoPage(asset: asset.asset)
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
    @StateObject private var loader = PhotoLibraryVideoLoader()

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
        .task(id: asset.localIdentifier) { loader.load(asset) }
        .accessibilityLabel("비디오")
    }
}
