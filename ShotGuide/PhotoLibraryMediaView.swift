import AVKit
import CameraContracts
import CameraCore
import Photos
import PhotosUI
import SwiftUI
import UIKit

struct PhotoLibraryView: View {
    let recentCapture: CaptureResult?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var store = PhotoLibraryMediaStore()
    @StateObject private var playbackCoordinator = PhotoLibraryPlaybackCoordinator()
    @State private var selection = 0
    @State private var selectedAssetID: String?
    @State private var followsRecentCapture = true
    @State private var gestureAxis: AlbumGestureAxis?
    @State private var horizontalDrag: CGFloat = 0
    @State private var dismissTranslation: CGFloat = 0
    @State private var isDismissing = false
    @State private var showsGrid = false
    @State private var showsInfo = false
    @State private var depthReview: PortraitDepthReview?
    @State private var depthLoading = false
    @State private var depthUnavailable = false
    @State private var showsChrome = true
    @State private var systemPickerItem: PhotosPickerItem?
    @StateObject private var systemPickerSelection = PhotoLibraryPickerSelection()

    init(recentCapture: CaptureResult? = nil) {
        self.recentCapture = recentCapture
    }

    private var preferredAssetID: String? {
        guard let recentCapture, recentCapture.mode == .cinematic else { return nil }
        return PhotoLibraryPaging.preferredCaptureAssetID(
            processedIdentifiers: recentCapture.metadata["photoLibraryVideoIdentifiers"],
            originalIdentifiers: recentCapture.metadata["originalPhotoLibraryIdentifiers"]
        )
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            content
        }
        .task { await store.start() }
        .onChange(of: store.revision) { _, _ in
            reconcileSelection(reason: "library_refresh")
        }
        .onChange(of: preferredAssetID) { _, _ in
            guard followsRecentCapture else { return }
            reconcileSelection(reason: "capture_output_ready")
            store.refresh()
        }
        .onChange(of: systemPickerItem) { _, item in
            if item != nil { followsRecentCapture = false }
            systemPickerSelection.load(item)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                store.refresh()
            }
        }
        .onDisappear {
            systemPickerSelection.clear()
        }
        .preferredColorScheme(.dark)
    }

    private func reconcileSelection(reason: String) {
        let preferredIndex = followsRecentCapture ? preferredAssetID.flatMap { id in
            store.assets.firstIndex(where: { $0.id == id })
        } : nil
        let preservedIndex = selectedAssetID.flatMap { id in
            store.assets.firstIndex(where: { $0.id == id })
        }
        selection = PhotoLibraryPaging.selection(
            preferredIndex: preferredIndex, preservedIndex: preservedIndex,
            currentIndex: selection, count: store.assets.count,
            followsRecentCapture: followsRecentCapture
        )
        let nextAssetID = store.assets[safe: selection]?.id
        if nextAssetID != selectedAssetID, let nextAssetID {
            CameraDiagnostics.shared.record("photo_library_selection_changed", fields: [
                "asset_identifier": nextAssetID, "reason": reason,
                "preferred_asset_selected": String(preferredIndex == selection),
                "follows_recent_capture": String(followsRecentCapture)
            ])
        }
        selectedAssetID = nextAssetID
    }

    @ViewBuilder
    private var content: some View {
        // RVWFIX1006: picker file access is independent of library authorization.
        if let systemPickedImage = systemPickerSelection.image {
            systemPickedViewer(image: systemPickedImage)
        } else if let systemPickedPlayer = systemPickerSelection.player {
            systemPickedViewer(player: systemPickedPlayer)
        } else {
            libraryContent
        }
    }

    @ViewBuilder
    private var libraryContent: some View {
        switch store.accessState {
        case .checking:
            ProgressView("Checking Photos library")
                .tint(.white)
                .foregroundStyle(.white)
        case .denied:
            accessMessage(
                title: "Photos access is off",
                detail: "Allow BOKKI CAM to access Photos in Settings. Captured items stay in BOKKI CAM until access is restored.",
                showsSettingsButton: true
            )
        case .restricted:
            accessMessage(title: "Photos access is restricted", detail: "Device management policy must allow Photos access.")
        case .authorized, .limited:
            if !store.hasLoadedAssets {
                ProgressView("Loading Photos library").tint(.white).foregroundStyle(.white)
            } else if store.assets.isEmpty {
                accessMessage(title: "No photos or videos", detail: "Items saved in the Photos app on this device appear here.")
            } else {
                viewer
            }
        }
    }

    // ALBUI1014A: keep media aspect-fit and controls in distinct safe-area rows.
    private var viewer: some View {
        VStack(spacing: 0) {
            albumHeader.opacity(showsChrome ? 1 : 0).allowsHitTesting(showsChrome).accessibilityHidden(!showsChrome)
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
                .gesture(albumGesture(width: proxy.size.width, height: proxy.size.height))
                .onTapGesture {
                    guard store.assets[safe: selection]?.kind == .photo else { return }
                    withAnimation(.easeInOut(duration: 0.18)) { showsChrome.toggle() }
                }
            }

            PhotoLibraryFilmstrip(assets: store.assets,
                                 selectedID: store.assets[safe: selection]?.id,
                                 select: selectAsset)
                .opacity(showsChrome ? 1 : 0).allowsHitTesting(showsChrome).accessibilityHidden(!showsChrome)
            albumToolbar.opacity(showsChrome ? 1 : 0).allowsHitTesting(showsChrome).accessibilityHidden(!showsChrome)
        }
        .sheet(isPresented: $showsGrid) {
            PhotoLibraryGrid(assets: store.assets, selectedID: selectedAssetID, select: selectAsset)
        }
        .sheet(isPresented: $showsInfo) {
            if let asset = store.assets[safe: selection] { PhotoLibraryAssetInfo(asset: asset) }
        }
        .fullScreenCover(item: $depthReview) { review in
            PortraitDepthReviewView(review: review, onDone: { depthReview = nil })
        }
        .alert("No depth data", isPresented: $depthUnavailable) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("This photo has no depth information to adjust.")
        }
    }

    private var albumHeader: some View {
        HStack(spacing: 16) {
            Button { close() } label: {
                Image(systemName: "chevron.left").font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .accessibilityLabel("Done")
            .accessibilityHint("Closes the Photos library")
            .accessibilityIdentifier("shotguide.photo.library.close")
            Spacer(minLength: 0)
            VStack(spacing: 2) {
                if systemPickerSelection.image == nil, systemPickerSelection.player == nil,
                   let date = store.assets[safe: selection]?.asset.creationDate {
                    Text(date, format: .dateTime.month(.wide).day().year())
                        .font(.subheadline.weight(.semibold))
                    Text(date, format: .dateTime.hour().minute())
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Photos").font(.headline)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            PhotosPicker(selection: $systemPickerItem,
                         matching: .any(of: [.images, .videos]), photoLibrary: .shared()) {
                Image(systemName: "photo.on.rectangle")
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .accessibilityLabel("Choose from Photos")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16).padding(.vertical, 6)
    }

    private var albumToolbar: some View {
        HStack {
            Button {
                followsRecentCapture = false
                playbackCoordinator.pauseAll()
                showsGrid = true
            } label: {
                Image(systemName: "square.grid.3x3.fill").frame(width: 48, height: 44)
            }
            .accessibilityLabel("All Photos")
            .accessibilityIdentifier("shotguide.photo.library.showGrid")
            Spacer()
            Text("\(selection + 1) / \(store.assets.count)")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .accessibilityIdentifier("shotguide.photo.library.position")
            Spacer()
            Button {
                playbackCoordinator.pauseAll()
                openDepthAdjustment()
            } label: {
                Image(systemName: "camera.aperture").frame(width: 48, height: 44)
            }
            .disabled(store.assets[safe: selection]?.kind != .photo || depthLoading)
            .accessibilityLabel("Adjust depth of field")
            .accessibilityIdentifier("shotguide.photo.library.depth")
            Button {
                playbackCoordinator.pauseAll()
                showsInfo = true
            } label: {
                Image(systemName: "info.circle").frame(width: 48, height: 44)
            }
            .accessibilityLabel("Info")
            .accessibilityIdentifier("shotguide.photo.library.info")
            Button {
                playbackCoordinator.pauseAll()
                deleteCurrentAsset()
            } label: {
                Image(systemName: "trash").frame(width: 48, height: 44)
            }
            .disabled(store.assets[safe: selection] == nil)
            .accessibilityLabel("Delete")
            .accessibilityIdentifier("shotguide.photo.library.delete")
        }
        .foregroundStyle(.white).padding(.horizontal, 12)
    }

    /// ADJ1030: reopens the depth-of-field screen for a photo whose file carries depth.
    private func openDepthAdjustment() {
        guard let item = store.assets[safe: selection], item.kind == .photo, !depthLoading else { return }
        depthLoading = true
        let asset = item.asset
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.version = .original
        PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
            let review = data.flatMap {
                PortraitDepthReview.fromAlbumData($0, creationDate: asset.creationDate, location: asset.location)
            }
            DispatchQueue.main.async {
                depthLoading = false
                if let review { depthReview = review } else { depthUnavailable = true }
            }
        }
    }

    /// FIX26-1028 (#25): Delete like the Photos app — the system shows its own
    /// confirmation sheet, and the library change observer refreshes the album.
    private func deleteCurrentAsset() {
        guard let asset = store.assets[safe: selection] else { return }
        PhotoLibraryDeletion.delete([asset.asset])
    }

    private func selectAsset(_ asset: PhotoLibraryAsset) {
        guard let index = store.assets.firstIndex(where: { $0.id == asset.id }) else { return }
        followsRecentCapture = false
        playbackCoordinator.pauseAll()
        horizontalDrag = 0
        dismissTranslation = 0
        selection = index
        selectedAssetID = asset.id
        showsChrome = true
    }

    private func assetPage(
        asset: PhotoLibraryAsset,
        viewport: CGSize,
        targetSize: CGSize
    ) -> some View {
        PhotoLibraryAssetPage(
            asset: asset,
            isActive: asset.id == store.assets[safe: selection]?.id && !showsGrid && !showsInfo,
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
                    // CINALB1006: respect browsing even if the graded movie
                    // becomes available in the middle of a swipe.
                    followsRecentCapture = false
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

    private func systemPickedViewer(image: UIImage) -> some View {
        VStack(spacing: 0) {
            albumHeader
            Image(uiImage: image).resizable().scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            returnToLibraryButton
        }
    }

    private func systemPickedViewer(player: AVPlayer) -> some View {
        VStack(spacing: 0) {
            albumHeader
            VideoPlayer(player: player)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onAppear { player.play() }
            returnToLibraryButton
        }
    }

    private var returnToLibraryButton: some View {
        Button {
            systemPickerSelection.clear()
            systemPickerItem = nil
        } label: {
            Label("All Photos", systemImage: "square.grid.3x3.fill")
                .font(.subheadline).frame(maxWidth: .infinity, minHeight: 44)
        }
        .foregroundStyle(.white)
        .accessibilityIdentifier("shotguide.photo.library.returnToLibrary")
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
                // QRLIVE1018A: QR codes are read in the camera preview, not in the album.
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if case .requiresDownload = loader.state {
                PhotoLibraryRetryView(message: "Download this photo from iCloud to view it.", isCloudOnly: true) {
                    loader.load(asset, targetSize: targetSize, allowNetwork: true)
                }
            } else if case .failed(let message) = loader.state {
                PhotoLibraryRetryView(message: message) {
                    loader.load(asset, targetSize: targetSize)
                }
            } else if shouldLoad && loader.image == nil {
                // PHOTOLOAD1017A: once the opportunistic first delivery is on screen, keep showing it
                // while the final-size render finishes instead of covering it with "Loading photo".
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

enum PhotoLibraryDeletion {
    /// FIX26-1028 (#25): the only delete path in the album. `PHPhotoLibrary` asks the user
    /// to confirm, so the app adds no dialog of its own.
    static func delete(_ assets: [PHAsset]) {
        guard !assets.isEmpty else { return }
        Task {
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.deleteAssets(assets as NSArray)
                }
                CameraDiagnostics.shared.record("photo_library_assets_deleted", fields: [
                    "count": String(assets.count)
                ])
            } catch {
                CameraDiagnostics.shared.record(error: error, event: "photo_library_delete_failed")
            }
        }
    }
}
