import Photos
import SwiftUI

struct PhotoLibraryThumbnail: View {
    let asset: PhotoLibraryAsset
    let side: CGFloat
    var showsDuration = false
    @Environment(\.displayScale) private var scale
    @StateObject private var loader = PhotoLibraryThumbnailLoader()

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Rectangle().fill(.white.opacity(0.10))
            if let image = loader.image {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: side, height: side).clipped()
            } else {
                Image(systemName: loader.isCloudOnly ? "icloud" : "photo")
                    .font(.caption).foregroundStyle(.white.opacity(0.6))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if asset.kind == .video {
                HStack(spacing: 3) {
                    Image(systemName: "video.fill")
                    if showsDuration {
                        Text(Duration.seconds(asset.asset.duration).formatted(.time(pattern: .minuteSecond)))
                    }
                }
                .font(.caption2.weight(.semibold)).foregroundStyle(.white)
                .padding(4).background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 3))
                .padding(3)
            }
        }
        .frame(width: side, height: side).clipped()
        .task(id: "\(asset.id)-\(Int(side * scale))") {
            loader.load(asset.asset, pixelSize: side * scale)
        }
        .onDisappear { loader.cancel() }
    }
}

struct PhotoLibraryFilmstrip: View {
    let assets: PhotoLibraryAssetCollection
    let selectedID: String?
    /// Swipe progress of the photo pager, as a fraction of the viewport width. The strip moves
    /// with it so the selected thumbnail stays under the center marker while the photo slides.
    var dragFraction: CGFloat = 0
    let select: (PhotoLibraryAsset) -> Void

    /// One thumbnail cell: 46 pt side + 2 pt padding on each side + 4 pt spacing.
    private static let cellStride: CGFloat = 54

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 4) {
                    ForEach(assets) { asset in
                        Button { select(asset) } label: {
                            PhotoLibraryThumbnail(asset: asset, side: 46)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 4)
                                        .stroke(asset.id == selectedID ? .white : .clear, lineWidth: 2)
                                }
                                .opacity(asset.id == selectedID ? 1 : 0.65)
                                .padding(2)
                        }
                        .buttonStyle(.plain)
                        .id(asset.id)
                        .accessibilityLabel(asset.kind == .video ? "Video thumbnail" : "Photo thumbnail")
                        .accessibilityAddTraits(asset.id == selectedID ? .isSelected : [])
                        .accessibilityIdentifier("shotguide.photo.library.thumbnail.\(asset.id)")
                    }
                }
                .padding(.horizontal, 18)
                .offset(x: dragFraction * Self.cellStride)
            }
            .scrollIndicators(.hidden)
            .frame(height: 58)
            .onAppear {
                if let selectedID { reader.scrollTo(selectedID, anchor: .center) }
            }
            .onChange(of: selectedID) { _, id in
                // No animation: the drag offset already moved the strip to the new cell.
                if let id { reader.scrollTo(id, anchor: .center) }
            }
        }
        .accessibilityIdentifier("shotguide.photo.library.filmstrip")
    }
}

struct PhotoLibraryGrid: View {
    let assets: PhotoLibraryAssetCollection
    let selectedID: String?
    let select: (PhotoLibraryAsset) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let columns = proxy.size.width > proxy.size.height ? 5 : 3
                let side = max(1, (proxy.size.width - CGFloat(columns - 1) * 2) / CGFloat(columns))
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: columns), spacing: 2) {
                            ForEach(assets) { asset in
                                Button {
                                    select(asset)
                                    dismiss()
                                } label: {
                                    PhotoLibraryThumbnail(asset: asset, side: side, showsDuration: true)
                                        .overlay(alignment: .topTrailing) {
                                            if asset.id == selectedID {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .symbolRenderingMode(.palette)
                                                    .foregroundStyle(.white, .blue)
                                                    .font(.title3).padding(6)
                                            }
                                        }
                                }
                                .buttonStyle(.plain).id(asset.id)
                                .contextMenu {
                                    // FIX26-1028 (#25): long-press delete, as in the Photos grid.
                                    Button(role: .destructive) {
                                        PhotoLibraryDeletion.delete([asset.asset])
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                                .accessibilityLabel(asset.kind == .video ? "View video" : "View photo")
                                .accessibilityIdentifier("shotguide.photo.library.gridAsset.\(asset.id)")
                            }
                        }
                    }
                    .onAppear {
                        if let selectedID { reader.scrollTo(selectedID, anchor: .center) }
                    }
                }
            }
            .background(.black)
            .navigationTitle("All Photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
        .accessibilityIdentifier("shotguide.photo.library.grid")
    }
}

struct PhotoLibraryAssetInfo: View {
    let asset: PhotoLibraryAsset
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let date = asset.asset.creationDate {
                        LabeledContent("Date") { Text(date, format: .dateTime.year().month().day()) }
                        LabeledContent("Time") { Text(date, format: .dateTime.hour().minute().second()) }
                    }
                    LabeledContent("Type", value: asset.kind == .video ? "Video" : "Photo")
                    LabeledContent("Dimensions", value: "\(asset.asset.pixelWidth) × \(asset.asset.pixelHeight)")
                    if asset.kind == .video {
                        LabeledContent("Duration", value: Duration.seconds(asset.asset.duration).formatted(.time(pattern: .minuteSecond)))
                    }
                }
            }
            .navigationTitle("Info").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.medium, .large])
    }
}
