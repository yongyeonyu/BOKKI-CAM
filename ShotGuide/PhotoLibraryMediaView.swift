import CameraUI
import AVKit
import CameraContracts
import CameraCore
import CoreLocation
import ImageIO
import Photos
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct PhotoLibraryView: View {
    let recentCapture: CaptureResult?
    /// ALBSTALL1101: a video is about to play, so the camera must give up the audio session.
    let onVideoShown: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var awaitingLandscape = AppOrientationGate.opensInLandscape
    @State private var closingFromLandscape = false
    @StateObject private var store = PhotoLibraryMediaStore()
    @StateObject private var playbackCoordinator = PhotoLibraryPlaybackCoordinator()
    @State private var selection = 0
    @State private var selectedAssetID: String?
    @State private var followsRecentCapture = true
    @State private var gestureAxis: AlbumGestureAxis?
    @State private var horizontalDrag: CGFloat = 0
    @State private var viewportWidth: CGFloat = 1
    @State private var infoDetailLines: [String: [String]] = [:]
    @AppStorage("shotguide.album.showsPhotoInfoOverlay") private var showsPhotoInfoOverlay = false
    @State private var dismissTranslation: CGFloat = 0
    @State private var isDismissing = false
    @State private var showsGrid = false
    @State private var showsInfo = false
    @State private var depthReview: PortraitDepthReview?
    @State private var depthLoading = false
    @State private var depthUnavailable = false
    @State private var showsChrome = true
    // ALBZOOM1101 (user): pinch / double-tap zoom on the current photo; drags pan while zoomed.
    @State private var zoomScale: CGFloat = 1
    @State private var zoomScaleBase: CGFloat = 1
    @State private var zoomOffset: CGSize = .zero
    @State private var zoomOffsetBase: CGSize = .zero
    @State private var systemPickerItem: PhotosPickerItem?
    @StateObject private var systemPickerSelection = PhotoLibraryPickerSelection()

    init(recentCapture: CaptureResult? = nil, onVideoShown: (() -> Void)? = nil) {
        self.recentCapture = recentCapture
        self.onVideoShown = onVideoShown
    }

    private var isLandscape: Bool { verticalSizeClass == .compact }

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
            content.opacity(awaitingLandscape || closingFromLandscape ? 0 : 1)
        }
        .task { await store.start() }
        .onChange(of: store.assets[safe: selection]?.kind == .video
                  || systemPickerSelection.player != nil, initial: true) { _, isVideo in
            if isVideo { onVideoShown?() }
        }
        // ALBLAND1101: only the album rotates; the camera stays portrait.
        .onAppear { AppOrientationGate.set(.allButUpsideDown, animated: !awaitingLandscape) }
        // ALBLAND1101 (user): opened sideways, nothing shows until the scene has turned. The time
        // limit covers a device whose size class does not change with rotation (iPad).
        .onChange(of: verticalSizeClass) { _, _ in
            awaitingLandscape = false
            guard closingFromLandscape else { return }
            // One beat for the camera underneath to lay itself out upright.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { finishLandscapeClose() }
        }
        .task {
            guard awaitingLandscape else { return }
            try? await Task.sleep(for: .milliseconds(600))
            awaitingLandscape = false
        }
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
            AppOrientationGate.set(.portrait)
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
        // ALBLAND1101 (user): on a landscape phone the controls move to side rails, so the picture
        // keeps the full height and a video's own transport stays uncovered. One layout value keeps
        // the page's identity through a rotation, so a playing video is not restarted.
        let layout = isLandscape ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        return layout {
            Group {
                if isLandscape { leadingRail } else { albumHeader }
            }
            .opacity(showsChrome ? 1 : 0).allowsHitTesting(showsChrome).accessibilityHidden(!showsChrome)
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
                        resetZoom()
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
                .onChange(of: proxy.size.width, initial: true) { _, width in viewportWidth = width }
                .onChange(of: viewport) { _, _ in resetZoom() }
                .task(id: "\(showsPhotoInfoOverlay)-\(store.assets[safe: selection]?.id ?? "")") { await loadInfoDetails() }
                .overlay(alignment: .bottomLeading) {
                    if showsPhotoInfoOverlay, let asset = store.assets[safe: selection] {
                        photoInfoOverlay(for: asset)
                            .opacity(showsChrome ? 1 : 0)
                    }
                }
                .contentShape(Rectangle())
                .offset(y: dismissTranslation)
                .opacity(max(0.2, 1 - dismissTranslation / max(proxy.size.height, 1) * 0.45))
                .gesture(albumGesture(width: proxy.size.width, height: proxy.size.height))
                .simultaneousGesture(zoomGesture(viewport: viewport))
                .onTapGesture(count: 2) { location in
                    toggleZoom(at: location, viewport: viewport)
                }
                .onTapGesture {
                    guard store.assets[safe: selection]?.kind == .photo else { return }
                    withAnimation(.easeInOut(duration: 0.18)) { showsChrome.toggle() }
                }
            }

            Group {
                if isLandscape {
                    trailingRail
                } else {
                    VStack(spacing: 0) {
                        PhotoLibraryFilmstrip(assets: store.assets,
                                             selectedID: store.assets[safe: selection]?.id,
                                             dragFraction: horizontalDrag / max(viewportWidth, 1),
                                             select: selectAsset)
                        albumToolbar
                    }
                }
            }
            .opacity(showsChrome ? 1 : 0).allowsHitTesting(showsChrome).accessibilityHidden(!showsChrome)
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
            Text("This photo has no depth information to adjust. Turn on Portrait effects in the aperture panel before shooting.")
        }
    }

    private var leadingRail: some View {
        VStack(spacing: 8) {
            closeButton
            Spacer(minLength: 0)
            positionText
            infoButton
        }
        .foregroundStyle(.white)
        .frame(width: 60).padding(.vertical, 8)
    }

    private var trailingRail: some View {
        VStack(spacing: 8) {
            pickerButton
            Spacer(minLength: 0)
            depthButton
            deleteButton
        }
        .foregroundStyle(.white)
        .frame(width: 60).padding(.vertical, 8)
    }

    private var closeButton: some View {
        Button { close() } label: {
            Image(systemName: "chevron.left").font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .background(.ultraThinMaterial, in: Circle())
        }
        .accessibilityLabel("Done")
        .accessibilityHint("Closes the Photos library")
        .accessibilityIdentifier("shotguide.photo.library.close")
    }

    private var pickerButton: some View {
        PhotosPicker(selection: $systemPickerItem,
                     matching: .any(of: [.images, .videos]), photoLibrary: .shared()) {
            Image(systemName: "photo.on.rectangle")
                .frame(width: 44, height: 44)
                .background(.ultraThinMaterial, in: Circle())
        }
        .accessibilityLabel("Choose from Photos")
    }

    private var infoButton: some View {
        // ALBUMVIEW1030: view mode switch. The thumbnail strip already covers browsing.
        Button {
            showsPhotoInfoOverlay.toggle()
        } label: {
            Image(systemName: showsPhotoInfoOverlay ? "info.circle.fill" : "info.circle")
                .frame(width: 48, height: 44)
        }
        .accessibilityLabel(showsPhotoInfoOverlay ? "Hide photo info" : "Show photo info")
        .accessibilityIdentifier("shotguide.photo.library.viewMode")
    }

    private var positionText: some View {
        Text("\(selection + 1) / \(store.assets.count)")
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            .lineLimit(1).minimumScaleFactor(0.6)
            .accessibilityIdentifier("shotguide.photo.library.position")
    }

    private var depthButton: some View {
        Button {
            playbackCoordinator.pauseAll()
            openDepthAdjustment()
        } label: {
            Image(systemName: "camera.aperture").frame(width: 48, height: 44)
        }
        .disabled(store.assets[safe: selection]?.kind != .photo || depthLoading)
        .accessibilityLabel("Adjust depth of field")
        .accessibilityIdentifier("shotguide.photo.library.depth")
    }

    private var deleteButton: some View {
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

    private var albumHeader: some View {
        HStack(spacing: 16) {
            closeButton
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
            pickerButton
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16).padding(.vertical, 6)
    }

    private var albumToolbar: some View {
        HStack {
            infoButton
            Spacer()
            positionText
            Spacer()
            depthButton
            deleteButton
        }
        .foregroundStyle(.white).padding(.horizontal, 12)
    }

    /// ALBUMVIEW1030: small, bottom-left detail lines at 80% white. Everything Photos and the file
    /// itself can tell: file, size, date, place, camera and exposure, and for movies the tracks.
    private func photoInfoOverlay(for item: PhotoLibraryAsset) -> some View {
        let lines = PhotoLibraryInfoReader.basicLines(for: item) + (infoDetailLines[item.id] ?? [])
        return VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in Text(line) }
        }
        .font(.system(size: 10, weight: .regular).monospacedDigit())
        .foregroundStyle(.white.opacity(0.8))
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        // ALBUMINFO1031: 50% black behind the lines so they read on any photo.
        .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .padding(.leading, 12)
        .padding(.bottom, 8)
        .allowsHitTesting(false)
        .accessibilityIdentifier("shotguide.photo.library.infoOverlay")
    }

    private func loadInfoDetails() async {
        guard showsPhotoInfoOverlay, let item = store.assets[safe: selection],
              infoDetailLines[item.id] == nil else { return }
        let lines = await PhotoLibraryInfoReader.detailLines(for: item)
        guard !Task.isCancelled else { return }
        infoDetailLines[item.id] = lines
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
        resetZoom()
        selection = index
        selectedAssetID = asset.id
        showsChrome = true
    }

    private func assetPage(
        asset: PhotoLibraryAsset,
        viewport: CGSize,
        targetSize: CGSize
    ) -> some View {
        let isCurrent = asset.id == store.assets[safe: selection]?.id
        return PhotoLibraryAssetPage(
            asset: asset,
            isActive: isCurrent && !showsGrid && !showsInfo,
            isPrefetchTarget: true,
            targetSize: targetSize,
            zoomScale: isCurrent ? zoomScale : 1,
            zoomOffset: isCurrent ? zoomOffset : .zero,
            playbackCoordinator: playbackCoordinator
        )
        .frame(width: viewport.width, height: viewport.height)
        .clipped()
    }

    private func albumGesture(width: CGFloat, height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .local)
            .onChanged { value in
                guard !isDismissing else { return }
                if zoomScale > 1 {
                    zoomOffset = clampedZoomOffset(
                        CGSize(width: zoomOffsetBase.width + value.translation.width,
                               height: zoomOffsetBase.height + value.translation.height),
                        scale: zoomScale, viewport: CGSize(width: width, height: height))
                    return
                }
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
                if zoomScale > 1 {
                    zoomOffsetBase = zoomOffset
                    return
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
                            close()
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

    private var currentAssetIsPhoto: Bool { store.assets[safe: selection]?.kind == .photo }

    private func zoomGesture(viewport: CGSize) -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                guard currentAssetIsPhoto, !isDismissing else { return }
                horizontalDrag = 0
                dismissTranslation = 0
                zoomScale = min(max(zoomScaleBase * value.magnification, 1), 6)
                zoomOffset = clampedZoomOffset(zoomOffset, scale: zoomScale, viewport: viewport)
            }
            .onEnded { _ in
                guard currentAssetIsPhoto else { return }
                if zoomScale < 1.05 {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { resetZoom() }
                } else {
                    zoomScaleBase = zoomScale
                    zoomOffsetBase = zoomOffset
                }
            }
    }

    /// Double tap: zoom 2.5× keeping the tapped point under the finger, or back to fit.
    private func toggleZoom(at location: CGPoint, viewport: CGSize) {
        guard currentAssetIsPhoto else { return }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
            if zoomScale > 1 {
                resetZoom()
            } else {
                let scale: CGFloat = 2.5
                let fromCentre = CGSize(width: location.x - viewport.width / 2, height: location.y - viewport.height / 2)
                zoomScale = scale
                zoomScaleBase = scale
                zoomOffset = clampedZoomOffset(
                    CGSize(width: -fromCentre.width * (scale - 1), height: -fromCentre.height * (scale - 1)),
                    scale: scale, viewport: viewport)
                zoomOffsetBase = zoomOffset
            }
        }
    }

    private func clampedZoomOffset(_ offset: CGSize, scale: CGFloat, viewport: CGSize) -> CGSize {
        let maxX = viewport.width * (scale - 1) / 2
        let maxY = viewport.height * (scale - 1) / 2
        return CGSize(width: min(max(offset.width, -maxX), maxX), height: min(max(offset.height, -maxY), maxY))
    }

    private func resetZoom() {
        zoomScale = 1
        zoomScaleBase = 1
        zoomOffset = .zero
        zoomOffsetBase = .zero
    }

    private func close() {
        playbackCoordinator.pauseAll()
        guard isLandscape else {
            AppOrientationGate.set(.portrait)
            dismiss()
            return
        }
        // ALBLAND1101 (user): the camera has no landscape layout, so it must not be seen turning.
        // The scene goes back to portrait behind a black album, and only then does the album leave.
        guard !closingFromLandscape else { return }
        closingFromLandscape = true
        AppOrientationGate.set(.portrait, animated: false)
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            finishLandscapeClose()   // a rotation that never arrived must not trap the user here
        }
    }

    private func finishLandscapeClose() {
        guard closingFromLandscape else { return }
        closingFromLandscape = false
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { dismiss() }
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
                .foregroundStyle(BokkiColors.textSecondary.color)
                .multilineTextAlignment(.center)
            Button("Close") { close() }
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
    var zoomScale: CGFloat = 1
    var zoomOffset: CGSize = .zero
    let playbackCoordinator: PhotoLibraryPlaybackCoordinator

    var body: some View {
        switch asset.kind {
        case .photo:
            PhotoLibraryImagePage(
                asset: asset.asset,
                isActive: isActive,
                shouldLoad: isPrefetchTarget,
                targetSize: targetSize,
                zoomScale: zoomScale,
                zoomOffset: zoomOffset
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
    var zoomScale: CGFloat = 1
    var zoomOffset: CGSize = .zero
    @StateObject private var loader = PhotoLibraryImageLoader()
    /// ALBZOOM1101: a sharper copy requested once the photo is zoomed, shown over the screen-size one.
    @StateObject private var detailLoader = PhotoLibraryImageLoader()

    private var wantsDetail: Bool { isActive && zoomScale > 1.2 }

    private var detailSize: CGSize {
        let pixels = CGSize(width: asset.pixelWidth, height: asset.pixelHeight)
        let factor = min(3, max(1, min(pixels.width / max(targetSize.width, 1), pixels.height / max(targetSize.height, 1))))
        return CGSize(width: (targetSize.width * factor).rounded(), height: (targetSize.height * factor).rounded())
    }

    var body: some View {
        ZStack {
            if let image = (wantsDetail && detailLoader.state == .loaded ? detailLoader.image : nil) ?? loader.image {
                // QRLIVE1018A: QR codes are read in the camera preview, not in the album.
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .scaleEffect(zoomScale)
                    .offset(zoomOffset)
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
        .task(id: "\(asset.localIdentifier)-\(wantsDetail)") {
            if wantsDetail {
                detailLoader.load(asset, targetSize: detailSize)
            } else {
                detailLoader.cancel()
            }
        }
        .onDisappear {
            loader.cancel()
            detailLoader.cancel()
        }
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


/// ALBUMVIEW1030: reads every detail available for the album's current item. Basic lines come from
/// Photos synchronously; the file's own metadata (EXIF, tracks) is read off the main thread.
enum PhotoLibraryInfoReader {
    static func basicLines(for item: PhotoLibraryAsset) -> [String] {
        let asset = item.asset
        var lines: [String] = []
        let resources = PHAssetResource.assetResources(for: asset)
        let wanted: PHAssetResourceType = item.kind == .video ? .video : .photo
        if let primary = resources.first(where: { $0.type == wanted }) ?? resources.first {
            var file = primary.originalFilename
            if let type = UTType(primary.uniformTypeIdentifier) {
                file += " · " + (type.preferredFilenameExtension ?? type.identifier).uppercased()
            }
            lines.append(file)
            if resources.count > 1 {
                lines.append("Files " + resources.map { typeName($0.type) }.joined(separator: ", "))
            }
        }
        let megapixels = Double(asset.pixelWidth * asset.pixelHeight) / 1_000_000
        lines.append("\(asset.pixelWidth) × \(asset.pixelHeight) · " + String(format: "%.1f MP", megapixels))
        if item.kind == .video {
            lines.append("Length " + Duration.seconds(asset.duration).formatted(.time(pattern: .minuteSecond)))
        }
        if let created = asset.creationDate {
            lines.append("Taken " + created.formatted(.dateTime.year().month().day().hour().minute().second()))
        }
        if let modified = asset.modificationDate, modified != asset.creationDate {
            lines.append("Edited " + modified.formatted(.dateTime.year().month().day().hour().minute()))
        }
        if let location = asset.location {
            var place = String(format: "%.5f, %.5f", location.coordinate.latitude, location.coordinate.longitude)
            if location.verticalAccuracy >= 0 { place += String(format: " · %.0f m", location.altitude) }
            if location.horizontalAccuracy >= 0 { place += String(format: " · ±%.0f m", location.horizontalAccuracy) }
            lines.append(place)
        }
        let flags = subtypeNames(asset.mediaSubtypes) + (asset.isFavorite ? ["Favorite"] : [])
            + (asset.hasAdjustments ? ["Adjusted"] : [])
        if !flags.isEmpty { lines.append(flags.joined(separator: " · ")) }
        return lines
    }

    /// KVCSIZE1107: the size comes from the local file Photos hands back (public API) instead of the
    /// private `fileSize` key on `PHAssetResource`. A file that is only in iCloud shows no size.
    private static func sizeLine(_ url: URL) -> [String] {
        guard let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, bytes > 0 else { return [] }
        return ["Size " + ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)]
    }

    static func detailLines(for item: PhotoLibraryAsset) async -> [String] {
        item.kind == .video ? await videoLines(item.asset) : await photoLines(item.asset)
    }

    private static func photoLines(_ asset: PHAsset) async -> [String] {
        let url: URL? = await withCheckedContinuation { continuation in
            let options = PHContentEditingInputRequestOptions()
            options.isNetworkAccessAllowed = false
            var resumed = false
            asset.requestContentEditingInput(with: options) { input, _ in
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: input?.fullSizeImageURL)
            }
        }
        guard let url, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return [] }
        var lines: [String] = sizeLine(url)
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let camera = [tiff[kCGImagePropertyTIFFMake] as? String, tiff[kCGImagePropertyTIFFModel] as? String]
            .compactMap { $0 }.joined(separator: " ")
        if !camera.isEmpty { lines.append(camera) }
        if let lens = exif[kCGImagePropertyExifLensModel] as? String { lines.append(lens) }
        var exposure: [String] = []
        if let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first { exposure.append("ISO \(iso)") }
        if let time = exif[kCGImagePropertyExifExposureTime] as? Double, time > 0 {
            exposure.append(time < 1 ? "1/\(Int((1 / time).rounded())) s" : String(format: "%.1f s", time))
        }
        if let f = exif[kCGImagePropertyExifFNumber] as? Double { exposure.append(String(format: "f/%.1f", f)) }
        if let focal = exif[kCGImagePropertyExifFocalLength] as? Double { exposure.append(String(format: "%.1f mm", focal)) }
        if let focal35 = exif[kCGImagePropertyExifFocalLenIn35mmFilm] as? Int { exposure.append("\(focal35) mm eq") }
        if !exposure.isEmpty { lines.append(exposure.joined(separator: " · ")) }
        if let bias = exif[kCGImagePropertyExifExposureBiasValue] as? Double, bias != 0 {
            lines.append(String(format: "EV %+.1f", bias))
        }
        var format: [String] = []
        if let profile = properties[kCGImagePropertyProfileName] as? String { format.append(profile) }
        if let depth = properties[kCGImagePropertyDepth] as? Int { format.append("\(depth)-bit") }
        if let model = properties[kCGImagePropertyColorModel] as? String { format.append(model) }
        if let dpi = properties[kCGImagePropertyDPIWidth] as? Double { format.append("\(Int(dpi)) dpi") }
        if !format.isEmpty { lines.append(format.joined(separator: " · ")) }
        var extras: [String] = []
        if let flash = exif[kCGImagePropertyExifFlash] as? Int, flash & 1 == 1 { extras.append("Flash") }
        if CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeDisparity) != nil
            || CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeDepth) != nil {
            extras.append("Depth data")
        }
        if CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypePortraitEffectsMatte) != nil {
            extras.append("Portrait matte")
        }
        if let orientation = properties[kCGImagePropertyOrientation] as? Int, orientation != 1 {
            extras.append("Orientation \(orientation)")
        }
        if !extras.isEmpty { lines.append(extras.joined(separator: " · ")) }
        return lines
    }

    private static func videoLines(_ asset: PHAsset) async -> [String] {
        let avAsset: AVAsset? = await withCheckedContinuation { continuation in
            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = false
            var resumed = false
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { avAsset, _, _ in
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: avAsset)
            }
        }
        guard let avAsset else { return [] }
        var lines: [String] = (avAsset as? AVURLAsset).map { sizeLine($0.url) } ?? []
        if let track = try? await avAsset.loadTracks(withMediaType: .video).first {
            var video: [String] = []
            if let formats = try? await track.load(.formatDescriptions), let format = formats.first {
                video.append(codecName(CMFormatDescriptionGetMediaSubType(format)))
                if let extensions = CMFormatDescriptionGetExtensions(format) as? [String: Any] {
                    video.append(dynamicRange(extensions))
                    if let primaries = extensions[kCMFormatDescriptionExtension_ColorPrimaries as String] as? String {
                        video.append(primaries.replacingOccurrences(of: "ITU_R_", with: "BT."))
                    }
                }
            }
            if let fps = try? await track.load(.nominalFrameRate), fps > 0 { video.append(String(format: "%.2f fps", fps)) }
            if let rate = try? await track.load(.estimatedDataRate), rate > 0 {
                video.append(String(format: "%.1f Mbps", rate / 1_000_000))
            }
            lines.append(video.joined(separator: " · "))
            if let transform = try? await track.load(.preferredTransform) {
                let angle = Int((atan2(transform.b, transform.a) * 180 / .pi).rounded())
                if angle != 0 { lines.append("Rotation \(angle)°") }
            }
        }
        if let audio = try? await avAsset.loadTracks(withMediaType: .audio) {
            if let track = audio.first, let formats = try? await track.load(.formatDescriptions),
               let format = formats.first {
                var line = "Audio " + codecName(CMFormatDescriptionGetMediaSubType(format))
                if let basic = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee {
                    line += String(format: " · %.1f kHz · %d ch", basic.mSampleRate / 1000, Int(basic.mChannelsPerFrame))
                }
                if let rate = try? await track.load(.estimatedDataRate), rate > 0 {
                    line += String(format: " · %.0f kbps", rate / 1000)
                }
                if audio.count > 1 { line += " · \(audio.count) tracks" }
                lines.append(line)
            } else {
                lines.append("No audio")
            }
        }
        return lines
    }

    private static func dynamicRange(_ extensions: [String: Any]) -> String {
        switch extensions[kCMFormatDescriptionExtension_TransferFunction as String] as? String {
        case "ITU_R_2100_HLG": return "HLG HDR"
        case "SMPTE_ST_2084_PQ": return "PQ HDR"
        default: return "SDR"
        }
    }

    private static func codecName(_ code: FourCharCode) -> String {
        let text = String(format: "%c%c%c%c", (code >> 24) & 255, (code >> 16) & 255, (code >> 8) & 255, code & 255)
        switch text {
        case "hvc1", "hev1": return "HEVC"
        case "avc1": return "H.264"
        case "av01": return "AV1"
        case "mp4a": return "AAC"
        case "lpcm": return "PCM"
        case "apch", "apcn", "apcs", "apco", "ap4h", "ap4x": return "ProRes"
        default: return text.trimmingCharacters(in: .whitespaces)
        }
    }

    private static func typeName(_ type: PHAssetResourceType) -> String {
        switch type {
        case .photo: "photo"
        case .video: "video"
        case .audio: "audio"
        case .alternatePhoto: "alt photo"
        case .fullSizePhoto: "edited photo"
        case .fullSizeVideo: "edited video"
        case .adjustmentData: "adjustments"
        case .adjustmentBasePhoto: "base photo"
        case .pairedVideo: "live video"
        case .fullSizePairedVideo: "edited live video"
        case .adjustmentBasePairedVideo: "base live video"
        case .adjustmentBaseVideo: "base video"
        case .photoProxy: "proxy"
        @unknown default: "other"
        }
    }

    private static func subtypeNames(_ subtypes: PHAssetMediaSubtype) -> [String] {
        var names: [String] = []
        if subtypes.contains(.photoHDR) { names.append("HDR") }
        if subtypes.contains(.photoLive) { names.append("Live Photo") }
        if subtypes.contains(.photoPanorama) { names.append("Panorama") }
        if subtypes.contains(.photoScreenshot) { names.append("Screenshot") }
        if subtypes.contains(.photoDepthEffect) { names.append("Depth effect") }
        if subtypes.contains(.videoHighFrameRate) { names.append("Slo-mo") }
        if subtypes.contains(.videoTimelapse) { names.append("Time-lapse") }
        if subtypes.contains(.videoCinematic) { names.append("Cinematic") }
        return names
    }
}
