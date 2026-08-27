@preconcurrency import AVFoundation
import CameraCore
import DualCameraEngine
import SwiftUI
import UIKit

/// The supported arrangements for a multi-photo camera surface.
enum MultiPhotoPreviewLayout: String, CaseIterable, Sendable {
    case grid2x2
    case heroPlusThree
    case verticalFilmstrip
    case horizontalFilmstrip
    case carousel
}

/// A preview-only multi-camera surface.  AVFoundation owns the live pixels;
/// thumbnails are only a fallback for roles that do not have a live layer.
/// No guide or analysis overlay is drawn into captured media by this view.
struct MultiPhotoPreview: View {
    let service: MultiPhotoCaptureService
    let roles: [MultiCameraRole]
    let layout: MultiPhotoPreviewLayout
    let thumbnails: [MultiCameraRole: UIImage]
    let previewPlan: MultiPhotoPreviewPlan?
    let isFrontPreviewRefreshing: Bool
    let selectedRoles: Set<MultiCameraRole>
    let onToggleSelection: (MultiCameraRole) -> Void
    let onPreviewError: ((Error) -> Void)?

    @StateObject private var registry = MultiPhotoPreviewLayerRegistry()

    init(
        service: MultiPhotoCaptureService,
        roles: [MultiCameraRole] = MultiCameraRole.allCases,
        layout: MultiPhotoPreviewLayout = .grid2x2,
        thumbnails: [MultiCameraRole: UIImage] = [:],
        previewPlan: MultiPhotoPreviewPlan? = nil,
        isFrontPreviewRefreshing: Bool = false,
        selectedRoles: Set<MultiCameraRole> = Set(MultiCameraRole.allCases),
        onToggleSelection: @escaping (MultiCameraRole) -> Void = { _ in },
        onPreviewError: ((Error) -> Void)? = nil
    ) {
        self.service = service
        self.roles = Self.orderedUnique(roles)
        self.layout = layout
        self.thumbnails = thumbnails
        self.previewPlan = previewPlan
        self.isFrontPreviewRefreshing = isFrontPreviewRefreshing
        self.selectedRoles = selectedRoles
        self.onToggleSelection = onToggleSelection
        self.onPreviewError = onPreviewError
    }

    var body: some View {
        Group {
            switch layout {
            case .grid2x2:
                grid2x2
            case .heroPlusThree:
                heroPlusThree
            case .verticalFilmstrip:
                verticalFilmstrip
            case .horizontalFilmstrip:
                horizontalFilmstrip
            case .carousel:
                carousel
            }
        }
        .background(Color.black)
        .task(id: registry.revision) {
            do {
                try await Task.sleep(for: .milliseconds(40))
                try Task.checkCancellation()
                try await service.attachPreviewLayers(registry.layers)
            } catch is CancellationError {
                return
            } catch {
                onPreviewError?(error)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.multi-photo.preview")
    }

    private var grid2x2: some View {
        LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 2), GridItem(.flexible(), spacing: 2)],
            spacing: 2
        ) {
            ForEach(Array(roles.prefix(4)), id: \.self) { role in
                tile(for: role)
                    .aspectRatio(1, contentMode: .fit)
            }
        }
        .padding(2)
    }

    private var heroPlusThree: some View {
        VStack(spacing: 2) {
            if let hero = roles.first {
                tile(for: hero)
                    .aspectRatio(16 / 9, contentMode: .fit)
            }
            if roles.count > 1 {
                HStack(spacing: 2) {
                    ForEach(Array(roles.dropFirst().prefix(3)), id: \.self) { role in
                        tile(for: role)
                            .aspectRatio(1, contentMode: .fit)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(2)
    }

    private var verticalFilmstrip: some View {
        HStack(spacing: 2) {
            if let hero = roles.first {
                tile(for: hero)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if roles.count > 1 {
                VStack(spacing: 2) {
                    ForEach(Array(roles.dropFirst().prefix(3)), id: \.self) { role in
                        tile(for: role)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(width: 112)
            }
        }
        .padding(2)
    }

    private var horizontalFilmstrip: some View {
        VStack(spacing: 2) {
            if let hero = roles.first {
                tile(for: hero)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if roles.count > 1 {
                HStack(spacing: 2) {
                    ForEach(Array(roles.dropFirst().prefix(3)), id: \.self) { role in
                        tile(for: role)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(height: 94)
            }
        }
        .padding(2)
    }

    private var carousel: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 12) {
                ForEach(Array(roles.prefix(4)), id: \.self) { role in
                    tile(for: role)
                        .containerRelativeFrame(.horizontal, count: 1, span: 1, spacing: 12)
                        .aspectRatio(3 / 4, contentMode: .fit)
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 12)
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
    }

    @ViewBuilder
    private func tile(for role: MultiCameraRole) -> some View {
        let availability = previewAvailability(for: role)

        ZStack(alignment: .topLeading) {
            if availability.usesPreviewLayer {
                MultiPhotoPreviewLayerView(
                    session: service.session,
                    service: service,
                    role: role,
                    registry: registry
                )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                fallbackContent(for: role, availability: availability)
            }

            Text(role.displayName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(.black.opacity(0.62), in: Capsule())
                .padding(8)

            if availability.showsStatus {
                Text(availability.localizedValue)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.62), in: Capsule())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(8)
            }
        }
        .background(Color(white: 0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(
                    selectedRoles.contains(role) ? Color.yellow : .white.opacity(0.12),
                    lineWidth: selectedRoles.contains(role) ? 3 : 1
                )
        }
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onTapGesture { onToggleSelection(role) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(role.displayName)
        .accessibilityValue(
            "\(availability.localizedValue), \(selectedRoles.contains(role) ? "선택됨" : "선택 안 됨")"
        )
        .accessibilityAddTraits(selectedRoles.contains(role) ? .isSelected : [])
    }

    @ViewBuilder
    private func fallbackContent(
        for role: MultiCameraRole,
        availability: PreviewAvailability
    ) -> some View {
        if let image = thumbnails[role] {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(.black.opacity(0.32))
        }

        VStack(spacing: 7) {
            Image(systemName: "camera.slash")
                .font(.title2)
            Text(availability.localizedValue)
                .font(.caption.weight(.medium))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.9))
                .padding(.horizontal, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white.opacity(0.75))
    }

    private func previewAvailability(for role: MultiCameraRole) -> PreviewAvailability {
        guard let feed = previewPlan?.feeds.first(where: { $0.role == role }) else {
            return .unavailable
        }
        if isFrontPreviewRefreshing,
           previewPlan?.isRearPinned == true,
           role == .front {
            return .refreshing
        }
        if isFrontPreviewRefreshing,
           previewPlan?.isRearPinned == true,
           previewPlan?.pinnedRoles.contains(role) == true {
            return .cached
        }
        if feed.mode == .cached {
            return .cached
        }
        return feed.mode == .live ? .live : .rotating
    }

    private static func orderedUnique(_ roles: [MultiCameraRole]) -> [MultiCameraRole] {
        var seen = Set<MultiCameraRole>()
        return roles.filter { seen.insert($0).inserted }
    }
}

private enum PreviewAvailability: Equatable {
    case live
    case cached
    case rotating
    case refreshing
    case unavailable

    var usesPreviewLayer: Bool {
        switch self {
        case .live, .rotating, .refreshing: true
        case .cached: true
        case .unavailable: false
        }
    }

    var showsStatus: Bool {
        self != .live && self != .unavailable
    }

    var localizedValue: String {
        switch self {
        case .live: cameraUIString("camera.multiPhoto.previewLive")
        case .cached: cameraUIString("camera.multiPhoto.previewCached")
        case .rotating: cameraUIString("camera.multiPhoto.previewRotating")
        case .refreshing: cameraUIString("camera.multiPhoto.previewRefreshing")
        case .unavailable: cameraUIString("camera.multiPhoto.previewUnavailable")
        }
    }
}

struct MultiPhotoPreviewLayoutBar: View {
    let selected: MultiPhotoPreviewLayout
    let onSelect: (MultiPhotoPreviewLayout) -> Void
    let canRefreshFrontPreview: Bool
    let isFrontPreviewRefreshing: Bool
    let sensorCyclingEnabled: Bool
    let selectedCameraCount: Int
    let onSensorCyclingChanged: (Bool) -> Void
    let onRefreshFrontPreview: () -> Void

    init(
        selected: MultiPhotoPreviewLayout,
        onSelect: @escaping (MultiPhotoPreviewLayout) -> Void,
        canRefreshFrontPreview: Bool = false,
        isFrontPreviewRefreshing: Bool = false,
        sensorCyclingEnabled: Bool = true,
        selectedCameraCount: Int = MultiCameraRole.allCases.count,
        onSensorCyclingChanged: @escaping (Bool) -> Void = { _ in },
        onRefreshFrontPreview: @escaping () -> Void = {}
    ) {
        self.selected = selected
        self.onSelect = onSelect
        self.canRefreshFrontPreview = canRefreshFrontPreview
        self.isFrontPreviewRefreshing = isFrontPreviewRefreshing
        self.sensorCyclingEnabled = sensorCyclingEnabled
        self.selectedCameraCount = selectedCameraCount
        self.onSensorCyclingChanged = onSensorCyclingChanged
        self.onRefreshFrontPreview = onRefreshFrontPreview
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(MultiPhotoPreviewLayout.allCases, id: \.self) { layout in
                Button {
                    onSelect(layout)
                } label: {
                    Image(systemName: layout.symbol)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(layout == selected ? Color.yellow : Color.white)
                        .frame(width: 42, height: 38)
                        .background(
                            layout == selected ? Color.white.opacity(0.14) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(layout.localizedTitle)
                .accessibilityAddTraits(layout == selected ? .isSelected : [])
            }
            Button {
                onSensorCyclingChanged(!sensorCyclingEnabled)
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: sensorCyclingEnabled ? "arrow.triangle.2.circlepath.camera.fill" : "pause.circle")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(sensorCyclingEnabled ? Color.yellow : Color.white)
                        .frame(width: 42, height: 38)
                    Text("\(selectedCameraCount)")
                        .font(.system(size: 9, weight: .bold).monospacedDigit())
                        .foregroundStyle(.black)
                        .frame(width: 15, height: 15)
                        .background(Color.yellow, in: Circle())
                }
            }
            .accessibilityLabel("센서 순환")
            .accessibilityValue(sensorCyclingEnabled ? "켜짐, \(selectedCameraCount)개 촬영 선택" : "꺼짐, \(selectedCameraCount)개 촬영 선택")
            if canRefreshFrontPreview {
                Button {
                    onRefreshFrontPreview()
                } label: {
                    Image(systemName: isFrontPreviewRefreshing ? "arrow.trianglehead.2.clockwise.rotate.90" : "arrow.clockwise")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(isFrontPreviewRefreshing ? Color.gray : Color.white)
                        .frame(width: 42, height: 38)
                }
                .disabled(isFrontPreviewRefreshing)
                .accessibilityLabel(cameraUIString("camera.multiPhoto.refreshFront"))
                .accessibilityValue(
                    isFrontPreviewRefreshing
                        ? cameraUIString("camera.multiPhoto.previewRefreshing")
                        : cameraUIString("camera.multiPhoto.previewCached")
                )
            }
        }
        .padding(5)
        .background(.black.opacity(0.62), in: Capsule())
        .accessibilityElement(children: .contain)
    }
}

@MainActor
private final class MultiPhotoPreviewLayerRegistry: ObservableObject {
    @Published private(set) var layers: [MultiCameraRole: AVCaptureVideoPreviewLayer] = [:]
    @Published private(set) var revision = 0

    func register(_ layer: AVCaptureVideoPreviewLayer, for role: MultiCameraRole) {
        guard layers[role] !== layer else { return }
        layers[role] = layer
        revision += 1
    }

    func unregister(_ layer: AVCaptureVideoPreviewLayer, for role: MultiCameraRole) {
        guard layers[role] === layer else { return }
        layers.removeValue(forKey: role)
        revision += 1
    }
}

private struct MultiPhotoPreviewLayerView: UIViewRepresentable {
    let session: AVCaptureSession
    let service: MultiPhotoCaptureService
    let role: MultiCameraRole
    let registry: MultiPhotoPreviewLayerRegistry

    func makeUIView(context: Context) -> MultiPhotoPreviewContainer {
        let view = MultiPhotoPreviewContainer()
        // MultiCam graphs own every connection explicitly. Using the regular
        // session initializer asks AVFoundation to create an implicit preview
        // connection and raises an Objective-C exception when this session is
        // already wired with no-connection inputs/outputs.
        let layer = AVCaptureVideoPreviewLayer(sessionWithNoConnection: session)
        view.videoLayer = layer
        view.role = role
        view.registry = registry
        view.service = service
        registry.register(layer, for: role)
        return view
    }

    func updateUIView(_ view: MultiPhotoPreviewContainer, context: Context) {
        if let layer = view.videoLayer {
            registry.register(layer, for: role)
        }
    }

    static func dismantleUIView(_ view: MultiPhotoPreviewContainer, coordinator: ()) {
        if let layer = view.videoLayer, let role = view.role {
            view.registry?.unregister(layer, for: role)
            Task {
                await view.service?.detachPreviewLayers([layer])
                await MainActor.run {
                    view.releaseVideoLayer(layer)
                }
            }
            return
        }
        view.videoLayer = nil
    }
}

private final class MultiPhotoPreviewContainer: UIView {
    weak var registry: MultiPhotoPreviewLayerRegistry?
    weak var service: MultiPhotoCaptureService?
    var role: MultiCameraRole?
    var videoLayer: AVCaptureVideoPreviewLayer? {
        didSet {
            oldValue?.removeFromSuperlayer()
            guard let videoLayer else { return }
            videoLayer.videoGravity = .resizeAspect
            layer.addSublayer(videoLayer)
            setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        videoLayer?.frame = bounds
    }

    func releaseVideoLayer(_ layer: AVCaptureVideoPreviewLayer) {
        guard videoLayer === layer else { return }
        videoLayer = nil
    }
}

private extension MultiCameraRole {
    var displayName: String {
        switch self {
        case .backUltraWide: cameraUIString("camera.multiPhoto.role.ultraWide")
        case .backWide: cameraUIString("camera.multiPhoto.role.wide")
        case .backTelephoto: cameraUIString("camera.multiPhoto.role.telephoto")
        case .front: cameraUIString("camera.multiPhoto.role.front")
        }
    }
}

private extension MultiPhotoPreviewLayout {
    var symbol: String {
        switch self {
        case .grid2x2: "square.grid.2x2"
        case .heroPlusThree: "rectangle.3.group"
        case .verticalFilmstrip: "rectangle.split.2x1"
        case .horizontalFilmstrip: "rectangle.split.1x2"
        case .carousel: "rectangle.on.rectangle.angled"
        }
    }

    var localizedTitle: String {
        switch self {
        case .grid2x2: cameraUIString("camera.multiPhoto.layout.grid")
        case .heroPlusThree: cameraUIString("camera.multiPhoto.layout.hero")
        case .verticalFilmstrip: cameraUIString("camera.multiPhoto.layout.vertical")
        case .horizontalFilmstrip: cameraUIString("camera.multiPhoto.layout.horizontal")
        case .carousel: cameraUIString("camera.multiPhoto.layout.carousel")
        }
    }
}
