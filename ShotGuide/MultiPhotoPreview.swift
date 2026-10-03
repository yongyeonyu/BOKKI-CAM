@preconcurrency import AVFoundation
import CameraCore
import CameraPreviewKit
import CameraUI
import CoreImage
import MultiPhotoModeRuntime
import LUTKit
import MetalKit
import QuartzCore
import SwiftUI
import UIKit

/// The supported arrangements for a multi-photo camera surface.
enum MultiPhotoPreviewLayout: String, CaseIterable, Hashable, Sendable {
    case grid2x2
    case rearThree
    // Kept for decoding existing preferences. New selections use rearThree.
    case heroPlusThree
    case verticalFilmstrip
    case horizontalFilmstrip
    case carousel

    static var allCases: [MultiPhotoPreviewLayout] {
        [.rearThree, .verticalFilmstrip, .horizontalFilmstrip, .carousel]
    }
}

/// A preview-only multi-camera surface. Each role keeps its last complete GPU
/// surface while the AVFoundation graph rolls through three-sensor windows.
/// JPEG thumbnails remain a final fallback and are never the normal swap path.
struct MultiPhotoPreview: View {
    @EnvironmentObject private var customization: CameraPreviewCustomization
    @Environment(\.scenePhase) private var scenePhase

    let service: MultiPhotoCaptureService
    let levelMonitor: CameraLevelMonitor
    let horizonLockEnabled: Bool
    let roles: [MultiCameraRole]
    @Binding var roleOrder: [MultiCameraRole]
    let layout: MultiPhotoPreviewLayout
    let thumbnails: [MultiCameraRole: UIImage]
    let compositionPreviewImage: UIImage?
    let compositionPreviewState: String
    let compositionFOV: MultiPhotoCompositionFOV
    let zoomLabels: [MultiCameraRole: String]
    let photoResolutionLabels: [MultiCameraRole: String]
    let photoResolutions: [MultiCameraRole: CapturePhotoResolution]
    let appliedCaptureResolutions: [MultiCameraRole: CGSize]
    let allowsRenderedDownsize: Bool
    let previewPlan: MultiPhotoPreviewPlan?
    let selectedRoles: Set<MultiCameraRole>
    let focusStates: [MultiCameraRole: MultiPhotoFocusState]
    let gridLayers: [CameraGridLayer]
    let overlayDocument: OverlayVectorDocument?
    let overlayPhoto: CGImage?
    let videoRotationAngle: CGFloat
    let lutItem: CameraLUTItem?
    let lutIntensity: Double
    let onToggleSelection: (MultiCameraRole) -> Void
    let onFocus: (MultiCameraRole, CGPoint) -> Void
    let onToggleFocusExposureLock: (MultiCameraRole, CGPoint) -> Void
    let onPreviewError: ((Error) -> Void)?
    let sensorMenus: [MultiCameraRole: AnyView]

    @StateObject private var surfaces = MultiPhotoPreviewSurfaceCoordinator()
    @State private var previewInstanceID = UUID()
    @State private var repositioningRole: MultiCameraRole?

    init(
        service: MultiPhotoCaptureService,
        levelMonitor: CameraLevelMonitor,
        horizonLockEnabled: Bool,
        roles: [MultiCameraRole] = MultiCameraRole.allCases,
        roleOrder: Binding<[MultiCameraRole]>,
        layout: MultiPhotoPreviewLayout = .rearThree,
        thumbnails: [MultiCameraRole: UIImage] = [:],
        compositionPreviewImage: UIImage? = nil,
        compositionPreviewState: String = "disabled",
        compositionFOV: MultiPhotoCompositionFOV = .ultraWide,
        zoomLabels: [MultiCameraRole: String] = [:],
        photoResolutionLabels: [MultiCameraRole: String] = [:],
        photoResolutions: [MultiCameraRole: CapturePhotoResolution] = [:],
        appliedCaptureResolutions: [MultiCameraRole: CGSize] = [:],
        allowsRenderedDownsize: Bool = true,
        previewPlan: MultiPhotoPreviewPlan? = nil,
        selectedRoles: Set<MultiCameraRole> = Set(MultiPhotoProductionResultPolicy.allowedRoles),
        focusStates: [MultiCameraRole: MultiPhotoFocusState] = [:],
        gridLayers: [CameraGridLayer] = [],
        overlayDocument: OverlayVectorDocument? = nil,
        overlayPhoto: CGImage? = nil,
        videoRotationAngle: CGFloat = 90,
        lutItem: CameraLUTItem? = nil,
        lutIntensity: Double = 0,
        onToggleSelection: @escaping (MultiCameraRole) -> Void = { _ in },
        onFocus: @escaping (MultiCameraRole, CGPoint) -> Void = { _, _ in },
        onToggleFocusExposureLock: @escaping (MultiCameraRole, CGPoint) -> Void = { _, _ in },
        onPreviewError: ((Error) -> Void)? = nil,
        sensorMenus: [MultiCameraRole: AnyView] = [:]
    ) {
        self.service = service
        self.levelMonitor = levelMonitor
        self.horizonLockEnabled = horizonLockEnabled
        self.roles = Self.orderedUnique(roles).filter {
            MultiPhotoProductionResultPolicy.allowedRoles.contains($0)
        }
        self._roleOrder = roleOrder
        self.layout = layout
        self.thumbnails = thumbnails
        self.compositionPreviewImage = compositionPreviewImage
        self.compositionPreviewState = compositionPreviewState
        self.compositionFOV = compositionFOV
        self.zoomLabels = zoomLabels
        self.photoResolutionLabels = photoResolutionLabels
        self.photoResolutions = photoResolutions
        self.appliedCaptureResolutions = appliedCaptureResolutions
        self.allowsRenderedDownsize = allowsRenderedDownsize
        self.previewPlan = previewPlan
        self.selectedRoles = selectedRoles.intersection(
            Set(MultiPhotoProductionResultPolicy.allowedRoles)
        )
        self.focusStates = focusStates
        self.gridLayers = gridLayers
        self.overlayDocument = overlayDocument
        self.overlayPhoto = overlayPhoto
        self.videoRotationAngle = videoRotationAngle
        self.lutItem = lutItem
        self.lutIntensity = lutIntensity
        self.onToggleSelection = onToggleSelection
        self.onFocus = onFocus
        self.onToggleFocusExposureLock = onToggleFocusExposureLock
        self.onPreviewError = onPreviewError
        self.sensorMenus = sensorMenus
    }

    var body: some View {
        lifecyclePreview
        .confirmationDialog("Preview position", isPresented: Binding(
            get: { repositioningRole != nil },
            set: { if !$0 { repositioningRole = nil } }
        ), titleVisibility: .visible) {
            if let source = repositioningRole {
                ForEach(Array(displayedRoles.enumerated()), id: \.element) { index, destination in
                    if destination != source {
                        Button("Slot \(index + 1) · \(zoomLabels[destination] ?? "—") \(destination.displayName)") {
                            var order = displayedRoles
                            if let sourceIndex = order.firstIndex(of: source) {
                                order.swapAt(sourceIndex, index)
                                roleOrder = order
                                recordPreviewEvent("multi_photo_position_swapped", fields: [
                                    "source_role": source.rawValue,
                                    "destination_role": destination.rawValue
                                ])
                            }
                            repositioningRole = nil
                        }
                        .accessibilityIdentifier("shotguide.multi-photo.position.destination.\(destination.rawValue)")
                    }
                }
            }
            Button("Cancel", role: .cancel) { repositioningRole = nil }
        }
        .onChange(of: roles) { _, _ in
            roleOrder = displayedRoles
            repositioningRole = nil
        }
        .onChange(of: layout) { oldLayout, newLayout in
            recordPreviewEvent("multi_photo_ui_layout_changed", fields: [
                "old_layout": oldLayout.rawValue,
                "new_layout": newLayout.rawValue
            ])
        }
        .onChange(of: videoRotationAngle) { oldAngle, newAngle in
            recordPreviewEvent("multi_photo_ui_rotation_changed", fields: [
                "old_rotation": String(format: "%.1f", oldAngle),
                "new_rotation": String(format: "%.1f", newAngle)
            ])
        }
        .onChange(of: lutItem) { _, newItem in
            surfaces.setLUT(item: newItem, intensity: lutIntensity)
        }
        .onChange(of: lutIntensity) { _, newIntensity in
            surfaces.setLUT(item: lutItem, intensity: newIntensity)
        }
        .onChange(of: selectedRoles) { oldRoles, newRoles in
            recordPreviewEvent("multi_photo_ui_selection_changed", fields: [
                "old_roles": roleList(oldRoles),
                "new_roles": roleList(newRoles)
            ])
        }
        .onChange(of: surfaces.availableRoles) { oldRoles, newRoles in
            recordPreviewEvent("multi_photo_ui_surfaces_changed", fields: [
                "old_surfaces": roleList(oldRoles),
                "new_surfaces": roleList(newRoles),
                "reliability": surfaces.reliabilityValue
            ])
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.multi-photo.preview")
        .accessibilityValue(previewAccessibilityValue)
    }

    private var lifecyclePreview: some View {
        Group {
            if customization.enabled.contains("photo") {
                customPreview
            } else {
            switch layout {
            case .grid2x2:
                rearThree
            case .rearThree:
                rearThree
            case .heroPlusThree:
                rearThree
            case .verticalFilmstrip:
                verticalFilmstrip
            case .horizontalFilmstrip:
                horizontalFilmstrip
            case .carousel:
                carousel
            }
            }
        }
        .background(Color.black)
        .onAppear {
            previewInstanceID = UUID()
            recordPreviewEvent("multi_photo_ui_preview_appeared")
            surfaces.connect(to: service, lutItem: lutItem, intensity: lutIntensity)
            surfaces.setDisplayActive(scenePhase == .active)
        }
        .onDisappear {
            recordPreviewEvent("multi_photo_ui_preview_disappeared")
            surfaces.disconnect(from: service)
        }
        .onChange(of: scenePhase) { _, newPhase in
            surfaces.setDisplayActive(newPhase == .active)
        }
    }

    private var previewAccessibilityValue: String {
        let policy = previewPlan?.policy.rawValue ?? "unavailable"
        let live = previewPlan?.liveRoles.map(\.rawValue).joined(separator: ",") ?? ""
        let cached = previewPlan?.cachedRoles.map(\.rawValue).joined(separator: ",") ?? ""
        let rotating = previewPlan?.rotatingRoles.map(\.rawValue).joined(separator: ",") ?? ""
        let refreshing = previewPlan?.refreshingRoles.map(\.rawValue).joined(separator: ",") ?? ""
        let persistent = MultiCameraRole.allCases
            .filter(surfaces.availableRoles.contains)
            .map(\.rawValue)
            .joined(separator: ",")
        return "\(policy);live=\(live);cached=\(cached);rotating=\(rotating);refreshing=\(refreshing);composition=\(compositionPreviewState);surfaces=\(persistent);\(surfaces.reliabilityValue)"
    }

    private var displayedRoles: [MultiCameraRole] {
        Array(Self.orderedUnique(roleOrder + roles).filter(roles.contains).prefix(3))
    }

    private var rearThree: some View {
        GeometryReader { proxy in
            let visibleRoles = displayedRoles
            let spacing: CGFloat = 2
            let tileWidth = max(1, (proxy.size.width - spacing) / 2)
            let tileHeight = max(1, (proxy.size.height - spacing) / 2)
            let isPortrait = proxy.size.height >= proxy.size.width

            if isPortrait, visibleRoles.count == 3 {
                VStack(spacing: spacing) {
                    HStack(spacing: spacing) {
                        tile(for: visibleRoles[0], controlPlacement: .bottomLeading)
                            .frame(width: tileWidth, height: tileHeight)
                        tile(for: visibleRoles[1], controlPlacement: .bottomLeading)
                            .frame(width: tileWidth, height: tileHeight)
                    }
                    tile(for: visibleRoles[2], controlPlacement: .topLeading)
                        .frame(maxWidth: .infinity, maxHeight: tileHeight)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                HStack(spacing: spacing) {
                    ForEach(visibleRoles, id: \.self) { role in
                        tile(for: role)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(2)
        .background(
            Color(white: 0.18),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(.white.opacity(0.08), lineWidth: 1)
        }
    }

    private var customPreview: some View {
        GeometryReader { proxy in
            let bounds = CGRect(origin: .zero, size: proxy.size)
            ZStack(alignment: .topLeading) {
                ForEach(Array(displayedRoles.enumerated()), id: \.element) { index, role in
                    let fallback = CGRect(x: proxy.size.width * CGFloat(index) * 0.16,
                                          y: proxy.size.height * CGFloat(index) * 0.22,
                                          width: proxy.size.width * 0.65,
                                          height: proxy.size.height * 0.5)
                    let frame = customization.frame(
                        role.rawValue,
                        key: "photo",
                        fallback: fallback,
                        bounds: bounds,
                        aspect: photoAspectRatio(
                            for: role,
                            orientation: surfaces.orientationResolutions[role]
                        )
                            ?? surfaces.sourceAspectRatios[role]
                            ?? 0.75
                    )
                    ZStack {
                        tile(for: role)
                            .frame(width: frame.width, height: frame.height)
                            .position(x: frame.midX, y: frame.midY)
                            .allowsHitTesting(!customization.editing)
                        if customization.editing {
                            CameraPreviewPaneEditor(customization: customization, key: "photo", pane: role.rawValue,
                                                    frame: frame, bounds: bounds)
                        }
                    }
                    .zIndex(customization.zIndex(role.rawValue, key: "photo"))
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
    }

    private var verticalFilmstrip: some View {
        GeometryReader { proxy in
            let spacing: CGFloat = 2
            let sideWidth = max(1, proxy.size.width * 0.30)
            HStack(spacing: spacing) {
                if let hero = displayedRoles.first {
                    tile(for: hero)
                        .frame(width: max(1, proxy.size.width - sideWidth - spacing), height: proxy.size.height)
                }
                if displayedRoles.count > 1 {
                    VStack(spacing: spacing) {
                        ForEach(Array(displayedRoles.dropFirst()), id: \.self) { role in
                            tile(for: role)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .frame(width: sideWidth)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .padding(2)
    }

    private var horizontalFilmstrip: some View {
        GeometryReader { proxy in
            let spacing: CGFloat = 2
            let stripHeight = max(1, proxy.size.height * 0.30)
            VStack(spacing: spacing) {
                if let hero = displayedRoles.first {
                    tile(for: hero)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if displayedRoles.count > 1 {
                    HStack(spacing: spacing) {
                        ForEach(Array(displayedRoles.dropFirst()), id: \.self) { role in
                            tile(for: role)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: stripHeight)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(2)
    }

    private var carousel: some View {
        GeometryReader { proxy in
            let spacing: CGFloat = 2
            let tileWidth = max(1, (proxy.size.width - spacing * 2) / 3)
            HStack(spacing: spacing) {
                ForEach(displayedRoles, id: \.self) { role in
                    tile(for: role)
                        .frame(width: tileWidth, height: proxy.size.height)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(2)
    }

    @ViewBuilder
    private func tile(
        for role: MultiCameraRole,
        controlPlacement: TileControlPlacement = .bottomLeading
    ) -> some View {
        let availability = previewAvailability(for: role)
        let hasSurface = surfaces.availableRoles.contains(role)
        let sourceAspectRatio = surfaces.sourceAspectRatios[role]
            ?? thumbnails[role].flatMap { image in
                guard image.size.height > 0 else { return nil }
                return image.size.width / image.size.height
            }
        let surfaceOrientation = surfaces.orientationResolutions[role]
        let targetAspectRatio = photoAspectRatio(for: role, orientation: surfaceOrientation)
        let contentAspectRatio = targetAspectRatio ?? sourceAspectRatio
        let isSelected = selectedRoles.contains(role)
        let selectionFill = isSelected ? Color.yellow : Color.black.opacity(0.62)
        let selectionStroke = isSelected ? Color.yellow : Color.white.opacity(0.74)

        GeometryReader { tileProxy in
            VStack(spacing: 0) {
            GeometryReader { mediaProxy in
            ZStack(alignment: controlPlacement.alignment) {
            ZStack {
                MultiPhotoTextureView(
                    role: role,
                    coordinator: surfaces,
                    targetAspectRatio: targetAspectRatio
                )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .opacity(hasSurface ? 1 : 0)

                fallbackContent(for: role, availability: availability)
                    .opacity(hasSurface ? 0 : 1)
                    .allowsHitTesting(false)

                MultiPhotoInteractionView(
                    sourceAspectRatio: sourceAspectRatio,
                    targetAspectRatio: targetAspectRatio,
                    onTap: { point in
                        recordRoleInteraction("focus_tap", role: role, point: point)
                        onFocus(role, point)
                    },
                    onLongPress: { point in
                        recordRoleInteraction("focus_lock_long_press", role: role, point: point)
                        onToggleFocusExposureLock(role, point)
                    }
                )

                if let focusState = focusStates[role], focusState.phase != .idle {
                    MultiPhotoFocusReticleOverlay(
                        state: focusState,
                        sourceAspectRatio: sourceAspectRatio,
                        targetAspectRatio: targetAspectRatio
                    )
                    .allowsHitTesting(false)
                }

            }
            .modifier(PhotoHorizonPreviewLevel(
                monitor: levelMonitor,
                active: horizonLockEnabled
            ))
            // Only the source is leveled; the saved output crop remains
            // aligned to the corrected image's canvas.
            .overlay {
                horizonCropOverlay(
                    for: role,
                    sourceAspectRatio: sourceAspectRatio,
                    targetAspectRatio: targetAspectRatio,
                    in: CGRect(origin: .zero, size: mediaProxy.size)
                )
            }
            .mask {
                let content = multiPhotoContentRect(
                    sourceAspectRatio: sourceAspectRatio,
                    targetAspectRatio: targetAspectRatio,
                    in: CGRect(origin: .zero, size: mediaProxy.size)
                )
                Rectangle()
                    .frame(width: content.width, height: content.height)
                    .position(x: content.midX, y: content.midY)
            }

            GeometryReader { proxy in
                let content = multiPhotoContentRect(
                    sourceAspectRatio: sourceAspectRatio,
                    targetAspectRatio: targetAspectRatio,
                    in: CGRect(origin: .zero, size: proxy.size)
                )
                CameraFramingOverlay(
                    gridLayers: gridLayers,
                    overlayDocument: overlayDocument,
                    overlayPhoto: overlayPhoto,
                    levelEnabled: false
                )
                .frame(width: content.width, height: content.height)
                .position(x: content.midX, y: content.midY)
            }
            .allowsHitTesting(false)

            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityIdentifier("shotguide.multi-photo.tile.\(role.rawValue)")
                .accessibilityLabel(role.displayName)
                .accessibilityValue(tileAccessibilityValue(
                    for: role,
                    availability: availability,
                    sourceAspectRatio: contentAspectRatio,
                    surfaceOrientation: surfaceOrientation
                ))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityAction(named: "Focus") {
                    onFocus(role, CGPoint(x: 0.5, y: 0.5))
                }
                .accessibilityAction(named: "AE/AF LOCK") {
                    onToggleFocusExposureLock(role, CGPoint(x: 0.5, y: 0.5))
                }
                .zIndex(1)

            if availability.showsStatus {
                Text(availability.localizedValue)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.62), in: Capsule())
                    .frame(
                        maxWidth: .infinity,
                        maxHeight: .infinity,
                        alignment: controlPlacement.statusAlignment
                    )
                    .padding(8)
                    .allowsHitTesting(false)
            }
            }
            .clipped()
            .overlay {
                // MFLTBT1002: keep the media viewport accessible while sensor settings
                // live beside the selection control below the preview.
                GeometryReader { proxy in
                    let content = multiPhotoContentRect(
                        sourceAspectRatio: sourceAspectRatio,
                        targetAspectRatio: targetAspectRatio,
                        in: CGRect(origin: .zero, size: proxy.size)
                    )
                    Color.clear
                        .frame(width: content.width, height: content.height)
                        .position(x: content.midX, y: content.midY)
                        .allowsHitTesting(false)
                        .accessibilityElement(children: .ignore)
                        .accessibilityIdentifier("shotguide.multi-photo.viewport.\(role.rawValue)")
                        .accessibilityLabel("\(role.displayName) camera preview")
                }
            }
            }
            tileControlRow(
                for: role,
                isSelected: isSelected,
                selectionFill: selectionFill,
                selectionStroke: selectionStroke,
                resolutionLabel: savedPhotoResolutionTitle(for: role),
                sensorMenu: sensorMenus[role],
                compact: tileProxy.size.width < 164
            )
            .padding(.horizontal, 4)
            .padding(.vertical, 2)

            .background(Color.black)
            }
            .background(Color(white: 0.08))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(
                        selectedRoles.contains(role) ? Color.yellow : Color.white.opacity(0.84),
                        lineWidth: selectedRoles.contains(role) ? 3 : 1
                    )
                    .allowsHitTesting(false)
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("shotguide.multi-photo.tileContainer.\(role.rawValue)")
            .animation(.easeOut(duration: 0.12), value: availability)
        }
    }

    private func photoAspectRatio(
        for role: MultiCameraRole,
        orientation: CameraOrientationResolution? = nil
    ) -> CGFloat? {
        guard let resolution = photoResolutions[role] else { return nil }
        let rotation = orientation.map {
            $0.sensor.photoRasterRotationDegrees(forSensorAngle: $0.previewRotationDegrees)
        } ?? videoRotationAngle
        let isPortrait = Int(rotation.rounded()) % 180 != 0
        let width = isPortrait
            ? min(resolution.width, resolution.height)
            : max(resolution.width, resolution.height)
        let height = isPortrait
            ? max(resolution.width, resolution.height)
            : min(resolution.width, resolution.height)
        return CGFloat(width) / CGFloat(height)
    }

    private func savedPhotoResolutionTitle(for role: MultiCameraRole) -> String? {
        if let size = appliedCaptureResolutions[role], size.width > 0, size.height > 0 {
            let requested = photoResolutions[role].map {
                CGSize(width: $0.width, height: $0.height)
            }
            let resized = PhotoRasterGeometry.resizedSize(source: size, requested: requested)
            guard allowsRenderedDownsize || resized == size else {
                return "Output Pending · Photo encoding readback"
            }
            let horizonRoll: Double?
            if horizonLockEnabled {
                guard let roll = levelMonitor.gravityRollRadians, roll.isFinite else {
                    return "Output Pending · Awaiting Horizon angle"
                }
                horizonRoll = roll
            } else {
                horizonRoll = nil
            }
            guard let orientation = surfaces.orientationResolutions[role],
                  let output = PhotoRasterGeometry.uprightEstimatedOutputSize(
                    source: size,
                    requested: requested,
                    horizonRollRadians: horizonRoll,
                    captureRotationDegrees: orientation.sensor.photoRasterRotationDegrees(
                        forSensorAngle: orientation.captureRotationDegrees
                    )
                  ) else {
                return "Output Pending · Capture orientation readback"
            }
            if horizonLockEnabled {
                return "Estimated leveled · \(Int(output.width)) × \(Int(output.height))"
            }
            return "Estimated output · \(Int(output.width)) × \(Int(output.height)) · Crop unknown"
        }
        guard let requested = photoResolutionLabels[role] else { return "Saved Pending" }
        return "Pending · Requested \(requested)"
    }

    @ViewBuilder
    private func horizonCropOverlay(
        for role: MultiCameraRole,
        sourceAspectRatio: CGFloat?,
        targetAspectRatio: CGFloat?,
        in bounds: CGRect
    ) -> some View {
        if horizonLockEnabled,
           let size = appliedCaptureResolutions[role],
           size.width > 0, size.height > 0 {
            let requested = photoResolutions[role].map {
                CGSize(width: $0.width, height: $0.height)
            }
            let resized = PhotoRasterGeometry.resizedSize(source: size, requested: requested)
            if !allowsRenderedDownsize && resized != size {
                Text("Crop geometry pending")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(5)
                    .background(.black.opacity(0.7), in: Capsule())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .allowsHitTesting(false)
            } else {
                PhotoHorizonCropOverlay(
                    monitor: levelMonitor,
                    source: resized,
                    preview: multiPhotoContentRect(
                        sourceAspectRatio: sourceAspectRatio,
                        targetAspectRatio: targetAspectRatio,
                        in: bounds
                    ),
                    quarterTurn: Int((surfaces.orientationResolutions[role].map {
                        $0.sensor.photoRasterRotationDegrees(forSensorAngle: $0.previewRotationDegrees)
                    } ?? videoRotationAngle).rounded()) % 180 != 0,
                    captureRotationDegrees: surfaces.orientationResolutions[role].map {
                        $0.sensor.photoRasterRotationDegrees(forSensorAngle: $0.captureRotationDegrees)
                    },
                    accessibilityID: "shotguide.multi-photo.crop.\(role.rawValue)"
                )
            }
        }
    }

    @ViewBuilder
    private func tileControlRow(
        for role: MultiCameraRole,
        isSelected: Bool,
        selectionFill: Color,
        selectionStroke: Color,
        resolutionLabel: String?,
        sensorMenu: AnyView?,
        compact: Bool
    ) -> some View {
        VStack(spacing: 2) {
            if let resolutionLabel {
                Text(resolutionLabel)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Resolution \(resolutionLabel)")
                    .accessibilityIdentifier("shotguide.multi-photo.resolution.\(role.rawValue)")
            }

            if compact {
                VStack(spacing: 2) {
                    positionControl(for: role)
                    HStack(spacing: 2) {
                        selectionControl(
                            for: role,
                            isSelected: isSelected,
                            selectionFill: selectionFill,
                            selectionStroke: selectionStroke
                        )
                        if let sensorMenu {
                            sensorMenu
                                .id("shotguide.multi-photo.sensor-menu.\(role.rawValue).\(layout.rawValue)")
                                .allowsHitTesting(!customization.editing)
                                .accessibilityHidden(customization.editing)
                        }
                    }
                }
            } else {
                HStack(spacing: 2) {
                    positionControl(for: role)
                    selectionControl(
                        for: role,
                        isSelected: isSelected,
                        selectionFill: selectionFill,
                        selectionStroke: selectionStroke
                    )
                    if let sensorMenu {
                        sensorMenu
                            .id("shotguide.multi-photo.sensor-menu.\(role.rawValue).\(layout.rawValue)")
                            .allowsHitTesting(!customization.editing)
                            .accessibilityHidden(customization.editing)
                    }
                }
            }
        }
        .padding(.horizontal, 4)
        .foregroundStyle(.white)
        .background(.black.opacity(0.68), in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.multi-photo.controls.\(role.rawValue)")
    }

    private func positionControl(for role: MultiCameraRole) -> some View {
        Button {
            repositioningRole = role
        } label: {
            VStack(spacing: 0) {
                Text(zoomLabels[role] ?? "—")
                    .font(.caption2.weight(.bold).monospacedDigit())
                Text(role.displayName)
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(.white)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("shotguide.multi-photo.position.\(role.rawValue)")
        .accessibilityLabel("Change \(zoomLabels[role] ?? "—") \(role.displayName) position")
    }

    private func selectionControl(
        for role: MultiCameraRole,
        isSelected: Bool,
        selectionFill: Color,
        selectionStroke: Color
    ) -> some View {
        Button {
            recordRoleInteraction("selection_toggle", role: role)
            onToggleSelection(role)
        } label: {
            Image(systemName: isSelected ? "checkmark" : "circle")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(isSelected ? Color.black : Color.white)
                .frame(width: 36, height: 36)
                .background(selectionFill, in: Circle())
                .overlay {
                    Circle()
                        .stroke(selectionStroke, lineWidth: 1)
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("shotguide.multi-photo.selection.\(role.rawValue)")
        .accessibilityLabel("Select \(role.displayName) for capture")
        .accessibilityValue(isSelected ? "Selected" : "Not selected")
    }

    private func tileAccessibilityValue(
        for role: MultiCameraRole,
        availability: PreviewAvailability,
        sourceAspectRatio: CGFloat?,
        surfaceOrientation: CameraOrientationResolution?
    ) -> String {
        var value = "\(availability.localizedValue), \(selectedRoles.contains(role) ? "Selected" : "Not selected")"
        if let resolutionLabel = photoResolutionLabels[role] {
            value += ", \(resolutionLabel)"
        }
        if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestMultiPhotoReliability") {
            if let sourceAspectRatio {
                value += String(format: ", aspect=%.4f", sourceAspectRatio)
            }
            if let surfaceOrientation {
                value += ", surfaceRotation=\(Int(surfaceOrientation.previewRotationDegrees.rounded()))"
                value += ", surfaceMirror=\(surfaceOrientation.mirror)"
                value += ", surfacePhysical=\(surfaceOrientation.physicalOrientation.rawValue)"
                value += ", surfaceEpoch=\(surfaceOrientation.orientationEpoch)"
            }
        }
        return value + focusAccessibilityDescription(for: role)
    }

    private func focusAccessibilityDescription(for role: MultiCameraRole) -> String {
        guard let state = focusStates[role] else { return "" }
        var value = ", focus=\(state.phase.rawValue), hardwareLock=\(state.isHardwareLocked)"
        if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestMultiPhotoReliability") {
            value += String(
                format: ", displayPoint=%.4f:%.4f, devicePoint=%.4f:%.4f, rotation=%.0f, mirror=%@, physical=%@, orientationEpoch=%llu",
                state.displayPoint.x,
                state.displayPoint.y,
                state.devicePoint.x,
                state.devicePoint.y,
                state.orientationResolution.previewRotationDegrees,
                state.orientationResolution.mirror ? "true" : "false",
                state.orientationResolution.physicalOrientation.rawValue,
                state.orientationResolution.orientationEpoch
            )
        }
        return value
    }

    private func recordRoleInteraction(
        _ action: String,
        role: MultiCameraRole,
        point: CGPoint? = nil
    ) {
        var fields: [String: String] = [
            "action": action,
            "role": role.rawValue,
            "interaction_id": UUID().uuidString,
            "selected": String(selectedRoles.contains(role)),
            "has_surface": String(surfaces.availableRoles.contains(role))
        ]
        if let point {
            fields["normalized_x"] = String(format: "%.4f", point.x)
            fields["normalized_y"] = String(format: "%.4f", point.y)
        }
        recordPreviewEvent("multi_photo_ui_interaction", fields: fields)
    }

    private func recordPreviewEvent(_ event: String, fields: [String: String] = [:]) {
        var details = fields
        details["preview_instance_id"] = previewInstanceID.uuidString
        details["layout"] = layout.rawValue
        details["roles"] = roles.map(\.rawValue).joined(separator: ",")
        details["selected_roles"] = roleList(selectedRoles)
        details["available_surfaces"] = roleList(surfaces.availableRoles)
        details["rotation"] = String(format: "%.1f", videoRotationAngle)
        details["policy"] = previewPlan?.policy.rawValue ?? "unavailable"
        CameraDiagnostics.shared.record(event, fields: details)
    }

    private func roleList(_ roles: Set<MultiCameraRole>) -> String {
        MultiCameraRole.allCases.filter(roles.contains).map(\.rawValue).joined(separator: ",")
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
            if thumbnails[role] == nil {
                Image(systemName: "camera.slash")
                    .font(.title2)
            }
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
        switch feed.mode {
        case .live:
            return .live
        case .cached:
            return .cached
        case .rotating:
            return .rotating
        case .refreshing:
            return .refreshing
        }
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

private enum TileControlPlacement {
    case topLeading
    case bottomLeading

    var alignment: Alignment {
        switch self {
        case .topLeading: .topLeading
        case .bottomLeading: .bottomLeading
        }
    }

    var statusAlignment: Alignment {
        switch self {
        case .topLeading: .bottomTrailing
        case .bottomLeading: .topTrailing
        }
    }
}

struct MultiPhotoPreviewLayoutBar: View {
    let selected: MultiPhotoPreviewLayout
    let onSelect: (MultiPhotoPreviewLayout) -> Void

    init(
        selected: MultiPhotoPreviewLayout,
        onSelect: @escaping (MultiPhotoPreviewLayout) -> Void
    ) {
        self.selected = selected
        self.onSelect = onSelect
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
        }
        .padding(5)
        .background(.black.opacity(0.62), in: Capsule())
        .accessibilityElement(children: .contain)
    }
}

private final class MultiPhotoPreviewSurfaceCoordinator: NSObject, ObservableObject,
    MTKViewDelegate, @unchecked Sendable {
    private final class SurfaceFrame {
        let pixelBuffer: CVPixelBuffer
        let metalTexture: CVMetalTexture
        let texture: MTLTexture
        let sourceColorSpace: CGColorSpace
        let colorProfile: CameraVideoColorProfile
        let identity: MultiPhotoPreviewFrameIdentity
        let receivedUptimeNanoseconds: UInt64
        let orientationResolution: CameraOrientationResolution

        init(
            pixelBuffer: CVPixelBuffer,
            metalTexture: CVMetalTexture,
            texture: MTLTexture,
            identity: MultiPhotoPreviewFrameIdentity,
            receivedUptimeNanoseconds: UInt64,
            orientationResolution: CameraOrientationResolution,
            fallbackColorSpace: CGColorSpace
        ) {
            self.pixelBuffer = pixelBuffer
            self.metalTexture = metalTexture
            self.texture = texture
            let colorProfile = CameraVideoColorProfile.read(from: pixelBuffer)
            self.colorProfile = colorProfile
            self.sourceColorSpace = CameraVideoColorProfile.sourceColorSpace(
                for: pixelBuffer,
                profile: colorProfile
            )
                ?? fallbackColorSpace
            self.identity = identity
            self.receivedUptimeNanoseconds = receivedUptimeNanoseconds
            self.orientationResolution = orientationResolution
        }
    }

    private struct SurfaceSlot {
        var front: SurfaceFrame?
        var back: SurfaceFrame?
        var swapGate = MultiPhotoPreviewFrameSwapGate()
        var latestSourceGeneration: UInt64?
        var latestOrientationEpoch: UInt64?
        var inputFrameCount = 0
        var swappedFrameCount = 0
        var repeatedFrameCount = 0
        var regressedPTSCount = 0
        var previousGenerationCount = 0
        var previousOrientationEpochCount = 0
        var emptyTextureCount = 0
        var blackFrameCount = 0
        var needsDraw = false
    }

    private final class WeakMetalView {
        weak var view: MTKView?
        var role: MultiCameraRole
        var targetAspectRatio: CGFloat?

        init(view: MTKView, role: MultiCameraRole, targetAspectRatio: CGFloat?) {
            self.view = view
            self.role = role
            self.targetAspectRatio = targetAspectRatio
        }
    }

    @Published private(set) var availableRoles = Set<MultiCameraRole>()
    @Published private(set) var sourceAspectRatios: [MultiCameraRole: CGFloat] = [:]
    @Published private(set) var orientationResolutions: [MultiCameraRole: CameraOrientationResolution] = [:]
    @Published private(set) var reliabilityValue =
        "windows=0;swaps=0;repeat=0;regress=0;oldgen=0;oldepoch=0;empty=0;black=0;missed=0;renderFailures=0"

    private let stateLock = NSLock()
    private let device: MTLDevice?
    private let imageContext: CIContext?
    private let commandQueue: MTLCommandQueue?
    private var textureCache: CVMetalTextureCache?
    private let colorSpace = CGColorSpace(name: CGColorSpace.displayP3)
        ?? CGColorSpaceCreateDeviceRGB()
    private weak var service: MultiPhotoCaptureService?
    private var displayLink: CADisplayLink?
    private var slots: [MultiCameraRole: SurfaceSlot] = [:]
    private var views: [ObjectIdentifier: WeakMetalView] = [:]
    private var lastDisplayTimestamp: CFTimeInterval?
    private var metricsStartedUptime = DispatchTime.now().uptimeNanoseconds
    private var displayTickCount = 0
    private var missedDisplayDeadlineCount = 0
    private var displayIntervalNanosecondsTotal: UInt64 = 0
    private var renderLatencySamplesMilliseconds: [Double] = []
    private var renderFailureCount = 0
    private var metricWindowCount = 0
    private var cumulativeSwapCount = 0
    private var cumulativeRepeatedFrameCount = 0
    private var cumulativeRegressedPTSCount = 0
    private var cumulativePreviousGenerationCount = 0
    private var cumulativePreviousOrientationEpochCount = 0
    private var cumulativeEmptyTextureCount = 0
    private var cumulativeBlackFrameCount = 0
    private var cumulativeMissedDisplayDeadlineCount = 0
    private var cumulativeRenderFailureCount = 0
    private var lutItem: CameraLUTItem?
    private var lutIntensity = 0.0
    private var preparedLUTCubeData: CameraPreparedLUTCube?

    override init() {
        let device = MTLCreateSystemDefaultDevice()
        self.device = device
        imageContext = device.map {
            CIContext(mtlDevice: $0, options: [.cacheIntermediates: false])
        }
        commandQueue = device?.makeCommandQueue()
        if let device {
            var cache: CVMetalTextureCache?
            CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache)
            textureCache = cache
        }
        super.init()
    }

    func connect(
        to service: MultiPhotoCaptureService,
        lutItem: CameraLUTItem?,
        intensity: Double
    ) {
        guard self.service !== service else { return }
        disconnect(from: self.service)
        self.service = service
        setLUT(item: lutItem, intensity: intensity)
        guard device != nil, textureCache != nil else {
            CameraDiagnostics.shared.record("multi_photo_gpu_surface_unavailable")
            return
        }
        service.previewPixelFrameHandler = { [weak self] role, frame in
            self?.receive(frame, for: role)
        }
        let link = CADisplayLink(target: self, selector: #selector(displayTick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(
            minimum: 15,
            maximum: 15,
            preferred: 15
        )
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    func setLUT(item: CameraLUTItem?, intensity: Double) {
        let clampedIntensity = min(max(intensity, 0), 1)
        let changed = stateLock.withLock {
            lutItem?.id != item?.id || lutIntensity != clampedIntensity
        }
        guard changed else { return }
        let prepared = item.flatMap { CameraLUTRenderer.prepareCubeData(for: $0) }
        CameraDiagnostics.shared.record("multi_photo_lut_preview_changed", fields: [
            "lut": item?.id ?? "none",
            "intensity": String(format: "%.3f", clampedIntensity),
            "redraw_retained_frames": "true"
        ])
        stateLock.withLock {
            lutItem = item
            lutIntensity = clampedIntensity
            preparedLUTCubeData = prepared
            for role in MultiCameraRole.allCases {
                guard var slot = slots[role], slot.front != nil else { continue }
                slot.needsDraw = true
                slots[role] = slot
            }
        }
    }

    func disconnect(from service: MultiPhotoCaptureService?) {
        guard self.service != nil else { return }
        if service === self.service {
            service?.previewPixelFrameHandler = nil
        }
        displayLink?.invalidate()
        displayLink = nil
        self.service = nil
        stateLock.lock()
        slots.removeAll(keepingCapacity: false)
        views.removeAll(keepingCapacity: false)
        lutItem = nil
        lutIntensity = 0
        preparedLUTCubeData = nil
        stateLock.unlock()
        availableRoles.removeAll(keepingCapacity: false)
        sourceAspectRatios.removeAll(keepingCapacity: false)
        orientationResolutions.removeAll(keepingCapacity: false)
        lastDisplayTimestamp = nil
        metricsStartedUptime = DispatchTime.now().uptimeNanoseconds
        displayTickCount = 0
        displayIntervalNanosecondsTotal = 0
        renderLatencySamplesMilliseconds.removeAll(keepingCapacity: false)
        renderFailureCount = 0
        metricWindowCount = 0
        cumulativeSwapCount = 0
        cumulativeRepeatedFrameCount = 0
        cumulativeRegressedPTSCount = 0
        cumulativePreviousGenerationCount = 0
        cumulativePreviousOrientationEpochCount = 0
        cumulativeEmptyTextureCount = 0
        cumulativeBlackFrameCount = 0
        cumulativeMissedDisplayDeadlineCount = 0
        cumulativeRenderFailureCount = 0
        reliabilityValue =
            "windows=0;swaps=0;repeat=0;regress=0;oldgen=0;oldepoch=0;empty=0;black=0;missed=0;renderFailures=0"
        if let textureCache { CVMetalTextureCacheFlush(textureCache, 0) }
    }

    func setDisplayActive(_ active: Bool) {
        displayLink?.isPaused = !active
        guard active else { return }
        stateLock.withLock {
            lastDisplayTimestamp = nil
            metricsStartedUptime = DispatchTime.now().uptimeNanoseconds
            displayTickCount = 0
            missedDisplayDeadlineCount = 0
            displayIntervalNanosecondsTotal = 0
            renderLatencySamplesMilliseconds.removeAll(keepingCapacity: true)
            renderFailureCount = 0
        }
    }

    func register(
        _ view: MTKView,
        for role: MultiCameraRole,
        targetAspectRatio: CGFloat?
    ) {
        view.device = device
        view.delegate = self
        view.framebufferOnly = false
        view.colorPixelFormat = .bgra8Unorm
        if let layer = view.layer as? CAMetalLayer {
            layer.colorspace = colorSpace
            layer.wantsExtendedDynamicRangeContent = false
        }
        view.enableSetNeedsDisplay = false
        view.isPaused = true
        view.autoResizeDrawable = true
        view.backgroundColor = .black
        stateLock.withLock {
            if let reference = views[ObjectIdentifier(view)] {
                // SwiftUI reuses a tile view when the user swaps its sensor.
                reference.role = role
                reference.targetAspectRatio = targetAspectRatio
            } else {
                views[ObjectIdentifier(view)] = WeakMetalView(
                    view: view,
                    role: role,
                    targetAspectRatio: targetAspectRatio
                )
            }
            var slot = slots[role] ?? SurfaceSlot()
            slot.needsDraw = slot.front != nil
            slots[role] = slot
        }
    }

    func unregister(_ view: MTKView) {
        _ = stateLock.withLock {
            views.removeValue(forKey: ObjectIdentifier(view))
        }
        view.delegate = nil
    }

    private func receive(_ frame: MultiPhotoPreviewPixelFrame, for role: MultiCameraRole) {
        guard let textureCache else {
            service?.requestPreviewJPEGFallback(for: role)
            return
        }
        let pixelBuffer = frame.pixelBuffer
        guard CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA else {
            service?.requestPreviewJPEGFallback(for: role)
            stateLock.withLock {
                var slot = slots[role] ?? SurfaceSlot()
                slot.emptyTextureCount += 1
                slots[role] = slot
            }
            return
        }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        if isZeroFilledFrame(pixelBuffer, width: width, height: height) {
            // A valid camera image can be completely black in a dark scene.
            // Keep the BGRA frame on the normal Metal path so a dark sensor
            // does not get reported as an unavailable preview surface.
            stateLock.withLock {
                var slot = slots[role] ?? SurfaceSlot()
                slot.blackFrameCount += 1
                slots[role] = slot
            }
        }
        var cvTexture: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            textureCache,
            pixelBuffer,
            nil,
            .bgra8Unorm,
            width,
            height,
            0,
            &cvTexture
        )
        guard status == kCVReturnSuccess,
              let cvTexture,
              let texture = CVMetalTextureGetTexture(cvTexture) else {
            service?.requestPreviewJPEGFallback(for: role)
            stateLock.withLock {
                var slot = slots[role] ?? SurfaceSlot()
                slot.emptyTextureCount += 1
                slots[role] = slot
            }
            return
        }
        let candidate = SurfaceFrame(
            pixelBuffer: pixelBuffer,
            metalTexture: cvTexture,
            texture: texture,
            identity: MultiPhotoPreviewFrameIdentity(
                generation: frame.sourceGeneration,
                presentationTimestampNanoseconds: frame.presentationTimestamp.nanoseconds
            ),
            receivedUptimeNanoseconds: frame.receivedUptimeNanoseconds,
            orientationResolution: frame.orientationResolution,
            fallbackColorSpace: colorSpace
        )
        var accepted = false
        var colorProfileReport: [String: String]?
        stateLock.withLock {
            var slot = slots[role] ?? SurfaceSlot()
            if let latestSourceGeneration = slot.latestSourceGeneration,
               candidate.identity.generation < latestSourceGeneration {
                slot.previousGenerationCount += 1
                slots[role] = slot
                return
            }
            let candidateOrientationEpoch = candidate.orientationResolution.orientationEpoch
            if let latestOrientationEpoch = slot.latestOrientationEpoch,
               candidateOrientationEpoch < latestOrientationEpoch {
                slot.previousOrientationEpochCount += 1
                slots[role] = slot
                return
            }
            if slot.latestSourceGeneration != candidate.identity.generation {
                slot.latestSourceGeneration = candidate.identity.generation
                slot.swapGate = MultiPhotoPreviewFrameSwapGate()
                slot.back = nil
            }
            if slot.latestOrientationEpoch != candidateOrientationEpoch {
                slot.latestOrientationEpoch = candidateOrientationEpoch
                slot.back = nil
            }
            slot.inputFrameCount += 1
            let reference = slot.back?.identity ?? slot.front?.identity
            let decision = MultiPhotoPreviewFrameSwapGate(displayed: reference)
                .decision(for: candidate.identity)
            switch decision {
            case .accept:
                let previousProfile = slot.back?.colorProfile ?? slot.front?.colorProfile
                slot.back = candidate
                accepted = true
                if previousProfile != candidate.colorProfile {
                    let input = candidate.colorProfile.colorContract.input
                    let output = candidate.colorProfile.sdrPreviewColorContract.output
                    colorProfileReport = [
                        "role": role.rawValue,
                        "color_primaries": candidate.colorProfile.colorPrimaries,
                        "transfer_function": candidate.colorProfile.transferFunction,
                        "ycbcr_matrix": candidate.colorProfile.yCbCrMatrix,
                        "input_gamut": input.gamut.rawValue,
                        "input_dynamic_range": input.dynamicRange.rawValue,
                        "input_bit_depth": String(input.bitDepth.rawValue),
                        "source_color_space": candidate.sourceColorSpace.name
                            .map(String.init(describing:)) ?? "display_p3_fallback",
                        "tone_map_hdr_to_sdr": String(input.dynamicRange == .hdr),
                        "output_gamut": output.gamut.rawValue,
                        "output_dynamic_range": output.dynamicRange.rawValue,
                        "lut": lutItem?.id ?? "none",
                        "lut_intensity": String(format: "%.3f", lutIntensity)
                    ]
                }
            case .repeatedFrame:
                slot.repeatedFrameCount += 1
            case .presentationTimestampRegressed:
                slot.regressedPTSCount += 1
            case .previousGeneration:
                slot.previousGenerationCount += 1
            }
            slots[role] = slot
        }
        if accepted {
            service?.clearPreviewJPEGFallback(for: role)
        }
        if let colorProfileReport {
            CameraDiagnostics.shared.record(
                "multi_photo_preview_color_contract_changed",
                fields: colorProfileReport
            )
        }
    }

    @objc private func displayTick(_ link: CADisplayLink) {
        let now = DispatchTime.now().uptimeNanoseconds
        var viewsToDraw: [MTKView] = []
        var rolesToDraw = Set<MultiCameraRole>()
        var newAvailableRoles = Set<MultiCameraRole>()
        var newAspectRatios: [MultiCameraRole: CGFloat] = [:]
        var newOrientationResolutions: [MultiCameraRole: CameraOrientationResolution] = [:]
        var reportFields: [String: String]?
        var newReliabilityValue: String?

        stateLock.lock()
        displayTickCount += 1
        if let previous = lastDisplayTimestamp {
            let interval = max(0, link.timestamp - previous)
            let intervalNanoseconds = UInt64((interval * 1_000_000_000).rounded())
            displayIntervalNanosecondsTotal += intervalNanoseconds
            let expected = max(1 / 120, link.targetTimestamp - link.timestamp)
            if interval > expected * 1.5 + 0.002 {
                missedDisplayDeadlineCount += 1
            }
        }
        lastDisplayTimestamp = link.timestamp

        for role in MultiCameraRole.allCases {
            var slot = slots[role] ?? SurfaceSlot()
            if let back = slot.back {
                switch slot.swapGate.commit(back.identity) {
                case .accept:
                    slot.front = back
                    slot.back = nil
                    slot.swappedFrameCount += 1
                    slot.needsDraw = true
                case .repeatedFrame:
                    slot.repeatedFrameCount += 1
                    slot.back = nil
                case .presentationTimestampRegressed:
                    slot.regressedPTSCount += 1
                    slot.back = nil
                case .previousGeneration:
                    slot.previousGenerationCount += 1
                    slot.back = nil
                }
            }
            if let front = slot.front {
                newAvailableRoles.insert(role)
                newOrientationResolutions[role] = front.orientationResolution
                newAspectRatios[role] = front.orientationResolution.previewTransform.displayAspectRatio(
                    sourceWidth: front.texture.width,
                    sourceHeight: front.texture.height
                )
                if slot.needsDraw {
                    rolesToDraw.insert(role)
                    slot.needsDraw = false
                }
            }
            slots[role] = slot
        }
        views = views.filter { $0.value.view != nil }
        viewsToDraw = views.values.compactMap { reference in
            rolesToDraw.contains(reference.role) ? reference.view : nil
        }

        if now - metricsStartedUptime >= 1_000_000_000 {
            let elapsed = max(1, now - metricsStartedUptime)
            let displayFPS = Double(displayTickCount) * 1_000_000_000 / Double(elapsed)
            let averageDisplayInterval = displayTickCount > 1
                ? Double(displayIntervalNanosecondsTotal) / Double(displayTickCount - 1) / 1_000_000
                : 0
            let renderSamples = renderLatencySamplesMilliseconds.sorted()
            func percentile(_ value: Double) -> Double {
                guard !renderSamples.isEmpty else { return 0 }
                let index = min(
                    max(Int(ceil(Double(renderSamples.count) * value)) - 1, 0),
                    renderSamples.count - 1
                )
                return renderSamples[index]
            }
            let roleMetrics = MultiCameraRole.allCases.map { role -> String in
                let slot = slots[role] ?? SurfaceSlot()
                let cacheAge = slot.front.map {
                    Double(now - $0.receivedUptimeNanoseconds) / 1_000_000
                } ?? -1
                return [
                    role.rawValue,
                    "in=\(slot.inputFrameCount)",
                    "swap=\(slot.swappedFrameCount)",
                    "repeat=\(slot.repeatedFrameCount)",
                    "regress=\(slot.regressedPTSCount)",
                    "oldgen=\(slot.previousGenerationCount)",
                    "oldepoch=\(slot.previousOrientationEpochCount)",
                    "empty=\(slot.emptyTextureCount)",
                    "black=\(slot.blackFrameCount)",
                    String(format: "age=%.1f", cacheAge)
                ].joined(separator: ":")
            }.joined(separator: ";")
            metricWindowCount += 1
            cumulativeSwapCount += MultiCameraRole.allCases.reduce(0) {
                $0 + (slots[$1]?.swappedFrameCount ?? 0)
            }
            cumulativeRepeatedFrameCount += MultiCameraRole.allCases.reduce(0) {
                $0 + (slots[$1]?.repeatedFrameCount ?? 0)
            }
            cumulativeRegressedPTSCount += MultiCameraRole.allCases.reduce(0) {
                $0 + (slots[$1]?.regressedPTSCount ?? 0)
            }
            cumulativePreviousGenerationCount += MultiCameraRole.allCases.reduce(0) {
                $0 + (slots[$1]?.previousGenerationCount ?? 0)
            }
            cumulativePreviousOrientationEpochCount += MultiCameraRole.allCases.reduce(0) {
                $0 + (slots[$1]?.previousOrientationEpochCount ?? 0)
            }
            cumulativeEmptyTextureCount += MultiCameraRole.allCases.reduce(0) {
                $0 + (slots[$1]?.emptyTextureCount ?? 0)
            }
            cumulativeBlackFrameCount += MultiCameraRole.allCases.reduce(0) {
                $0 + (slots[$1]?.blackFrameCount ?? 0)
            }
            cumulativeMissedDisplayDeadlineCount += missedDisplayDeadlineCount
            cumulativeRenderFailureCount += renderFailureCount
            newReliabilityValue = [
                "windows=\(metricWindowCount)",
                "swaps=\(cumulativeSwapCount)",
                "repeat=\(cumulativeRepeatedFrameCount)",
                "regress=\(cumulativeRegressedPTSCount)",
                "oldgen=\(cumulativePreviousGenerationCount)",
                "oldepoch=\(cumulativePreviousOrientationEpochCount)",
                "empty=\(cumulativeEmptyTextureCount)",
                "black=\(cumulativeBlackFrameCount)",
                "missed=\(cumulativeMissedDisplayDeadlineCount)",
                "renderFailures=\(cumulativeRenderFailureCount)"
            ].joined(separator: ";")
            reportFields = [
                "display_fps": String(format: "%.2f", displayFPS),
                "actual_display_interval_ms": String(format: "%.3f", averageDisplayInterval),
                "missed_display_deadlines": String(missedDisplayDeadlineCount),
                "render_p50_ms": String(format: "%.2f", percentile(0.50)),
                "render_p95_ms": String(format: "%.2f", percentile(0.95)),
                "render_max_ms": String(format: "%.2f", renderSamples.last ?? 0),
                "render_failures": String(renderFailureCount),
                "roles": roleMetrics
            ]
            for role in MultiCameraRole.allCases {
                var slot = slots[role] ?? SurfaceSlot()
                slot.inputFrameCount = 0
                slot.swappedFrameCount = 0
                slot.repeatedFrameCount = 0
                slot.regressedPTSCount = 0
                slot.previousGenerationCount = 0
                slot.previousOrientationEpochCount = 0
                slot.emptyTextureCount = 0
                slot.blackFrameCount = 0
                slots[role] = slot
            }
            metricsStartedUptime = now
            displayTickCount = 0
            missedDisplayDeadlineCount = 0
            displayIntervalNanosecondsTotal = 0
            renderLatencySamplesMilliseconds.removeAll(keepingCapacity: true)
            renderFailureCount = 0
        }
        stateLock.unlock()

        if availableRoles != newAvailableRoles { availableRoles = newAvailableRoles }
        if sourceAspectRatios != newAspectRatios { sourceAspectRatios = newAspectRatios }
        if orientationResolutions != newOrientationResolutions {
            orientationResolutions = newOrientationResolutions
        }
        if let newReliabilityValue { reliabilityValue = newReliabilityValue }
        for view in viewsToDraw { view.draw() }
        if let reportFields {
            CameraDiagnostics.shared.record(
                "multi_photo_display_metrics",
                fields: reportFields
            )
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    private func isZeroFilledFrame(
        _ pixelBuffer: CVPixelBuffer,
        width: Int,
        height: Int
    ) -> Bool {
        guard width > 0, height > 0,
              CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly) == kCVReturnSuccess else {
            return false
        }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else { return false }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let bytes = baseAddress.assumingMemoryBound(to: UInt8.self)
        let sampleCount = 7
        for rowIndex in 0..<sampleCount {
            let y = min(height - 1, (rowIndex * height + height / 2) / sampleCount)
            let row = bytes.advanced(by: y * bytesPerRow)
            for columnIndex in 0..<sampleCount {
                let x = min(width - 1, (columnIndex * width + width / 2) / sampleCount)
                let pixel = row.advanced(by: x * 4)
                if pixel[0] > 2 || pixel[1] > 2 || pixel[2] > 2 { return false }
            }
        }
        return true
    }

    func draw(in view: MTKView) {
        let renderState: (SurfaceFrame, CameraLUTItem?, CameraPreparedLUTCube?, Double, CGFloat?)? = stateLock.withLock {
            guard let metalView = views[ObjectIdentifier(view)],
                  let frame = slots[metalView.role]?.front else { return nil }
            return (frame, lutItem, preparedLUTCubeData, lutIntensity, metalView.targetAspectRatio)
        }
        guard let renderState else { return }
        let frame = renderState.0
        let colorPlan = CameraPreviewDisplayColorPlan.resolve(
            profile: frame.colorProfile, usesVideoColorProfile: false,
            supportsExtendedDynamicRangeContent: false
        )
        let colorContract = colorPlan.colorContract
        guard let imageContext,
              let commandQueue,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let drawable = view.currentDrawable,
              view.drawableSize.width > 0,
              view.drawableSize.height > 0 else {
            stateLock.withLock {
                guard let role = views[ObjectIdentifier(view)]?.role else { return }
                var slot = slots[role] ?? SurfaceSlot()
                slot.needsDraw = true
                slots[role] = slot
                renderFailureCount += 1
            }
            return
        }
        let textureImage = CameraPreviewDisplayColorPlan.previewImage(
            from: frame.pixelBuffer,
            profile: frame.colorProfile,
            toneMapHDRInput: colorPlan.toneMapHDRInput
        )
        // Core Image imports the pixel buffer in canonical image coordinates;
        // only the immutable role-specific display transform remains.
        let oriented = Self.orientedImage(
            textureImage,
            transform: frame.orientationResolution.previewTransform
        )
        let source = renderState.1.flatMap { item in
            guard !item.isIdentity, renderState.3 > 0 else { return oriented }
            return CameraLUTRenderer.filteredImage(
                oriented,
                item: item,
                intensity: renderState.3,
                colorContract: colorContract,
                preparedCubeData: renderState.2
            ) ?? oriented
        } ?? oriented
        let destination = CGRect(origin: .zero, size: view.drawableSize)
        let contentBounds = multiPhotoAspectFitRect(
            aspectRatio: renderState.4,
            in: destination
        )
        let normalized = source.transformed(by: CGAffineTransform(
            translationX: -source.extent.minX,
            y: -source.extent.minY
        ))
        let scale = min(
            contentBounds.width / max(normalized.extent.width, 1),
            contentBounds.height / max(normalized.extent.height, 1)
        )
        let scaled = normalized.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let centered = scaled.transformed(by: CGAffineTransform(
            translationX: contentBounds.midX - scaled.extent.width / 2 - scaled.extent.minX,
            y: contentBounds.midY - scaled.extent.height / 2 - scaled.extent.minY
        ))
        let composed = centered.composited(
            over: CIImage(color: .black).cropped(to: destination)
        )
        imageContext.render(
            composed,
            to: drawable.texture,
            commandBuffer: commandBuffer,
            bounds: destination,
            colorSpace: colorSpace
        )
        commandBuffer.present(drawable)
        commandBuffer.addCompletedHandler { [weak self, frame] commandBuffer in
            guard let self else { return }
            let latency = Double(
                DispatchTime.now().uptimeNanoseconds - frame.receivedUptimeNanoseconds
            ) / 1_000_000
            self.stateLock.withLock {
                self.renderLatencySamplesMilliseconds.append(latency)
                if self.renderLatencySamplesMilliseconds.count > 240 {
                    self.renderLatencySamplesMilliseconds.removeFirst(
                        self.renderLatencySamplesMilliseconds.count - 240
                    )
                }
                if commandBuffer.status == .error { self.renderFailureCount += 1 }
            }
        }
        commandBuffer.commit()
    }

    private static func orientedImage(
        _ image: CIImage,
        transform: CameraSourceToDisplayTransform
    ) -> CIImage {
        var result = image.transformed(by: CGAffineTransform(
            rotationAngle: CGFloat(-transform.rotationDegrees * .pi / 180)
        ))
        result = result.transformed(by: CGAffineTransform(
            translationX: -result.extent.minX,
            y: -result.extent.minY
        ))
        if transform.mirrorsHorizontally {
            result = result.oriented(.upMirrored)
            result = result.transformed(by: CGAffineTransform(
                translationX: -result.extent.minX,
                y: -result.extent.minY
            ))
        }
        return result
    }
}

private final class MultiPhotoMetalView: MTKView {
    weak var surfaceCoordinator: MultiPhotoPreviewSurfaceCoordinator?
}

private struct MultiPhotoTextureView: UIViewRepresentable {
    let role: MultiCameraRole
    let coordinator: MultiPhotoPreviewSurfaceCoordinator
    let targetAspectRatio: CGFloat?

    func makeUIView(context: Context) -> MultiPhotoMetalView {
        let view = MultiPhotoMetalView()
        view.surfaceCoordinator = coordinator
        coordinator.register(view, for: role, targetAspectRatio: targetAspectRatio)
        return view
    }

    func updateUIView(_ view: MultiPhotoMetalView, context: Context) {
        coordinator.register(view, for: role, targetAspectRatio: targetAspectRatio)
    }

    static func dismantleUIView(_ view: MultiPhotoMetalView, coordinator: ()) {
        view.surfaceCoordinator?.unregister(view)
        view.surfaceCoordinator = nil
    }
}

private struct MultiPhotoInteractionView: UIViewRepresentable {
    let sourceAspectRatio: CGFloat?
    let targetAspectRatio: CGFloat?
    let onTap: (CGPoint) -> Void
    let onLongPress: (CGPoint) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isAccessibilityElement = false
        view.accessibilityElementsHidden = true
        let tap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTap(_:))
        )
        let longPress = UILongPressGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleLongPress(_:))
        )
        longPress.minimumPressDuration = 0.45
        tap.require(toFail: longPress)
        view.addGestureRecognizer(tap)
        view.addGestureRecognizer(longPress)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject {
        var parent: MultiPhotoInteractionView

        init(parent: MultiPhotoInteractionView) {
            self.parent = parent
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view else { return }
            parent.onTap(normalizedPoint(gesture.location(in: view), in: view.bounds))
        }

        @objc func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began, let view = gesture.view else { return }
            parent.onLongPress(normalizedPoint(gesture.location(in: view), in: view.bounds))
        }

        private func normalizedPoint(_ point: CGPoint, in bounds: CGRect) -> CGPoint {
            let content = multiPhotoContentRect(
                sourceAspectRatio: parent.sourceAspectRatio,
                targetAspectRatio: parent.targetAspectRatio,
                in: bounds
            )
            return CGPoint(
                x: min(max((point.x - content.minX) / max(content.width, 1), 0), 1),
                y: min(max((point.y - content.minY) / max(content.height, 1), 0), 1)
            )
        }
    }
}

private struct MultiPhotoFocusReticleOverlay: View {
    let state: MultiPhotoFocusState
    let sourceAspectRatio: CGFloat?
    let targetAspectRatio: CGFloat?

    var body: some View {
        GeometryReader { proxy in
            let content = multiPhotoContentRect(
                sourceAspectRatio: sourceAspectRatio,
                targetAspectRatio: targetAspectRatio,
                in: CGRect(origin: .zero, size: proxy.size)
            )
            VStack(spacing: 3) {
                ZStack {
                    RoundedRectangle(cornerRadius: 3)
                        .stroke(Color.yellow, lineWidth: 1.5)
                        .frame(width: 38, height: 38)
                    switch state.phase {
                    case .adjusting, .queued:
                        ProgressView().tint(.yellow).scaleEffect(0.65)
                    case .locked:
                        Image(systemName: "lock.fill")
                            .font(.caption.bold())
                            .foregroundStyle(.yellow)
                    case .failed, .tooClose:
                        Image(systemName: "exclamationmark")
                            .font(.caption.bold())
                            .foregroundStyle(.yellow)
                    case .idle, .converged:
                        EmptyView()
                    }
                }
                if state.phase == .tooClose {
                    Text("Near focus limit · Move farther away")
                        .font(.caption2.bold())
                        .foregroundStyle(.yellow)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.68), in: Capsule())
                }
            }
            .position(
                x: content.minX + state.displayPoint.x * content.width,
                y: content.minY + state.displayPoint.y * content.height
            )
        }
        .accessibilityHidden(true)
    }
}

private func multiPhotoAspectFitRect(
    aspectRatio: CGFloat?,
    in bounds: CGRect
) -> CGRect {
    guard let aspectRatio, aspectRatio.isFinite, aspectRatio > 0,
          bounds.width > 0, bounds.height > 0 else { return bounds }
    let boundsRatio = bounds.width / bounds.height
    if aspectRatio > boundsRatio {
        let height = bounds.width / aspectRatio
        return CGRect(
            x: bounds.minX,
            y: bounds.midY - height / 2,
            width: bounds.width,
            height: height
        )
    }
    let width = bounds.height * aspectRatio
    return CGRect(
        x: bounds.midX - width / 2,
        y: bounds.minY,
        width: width,
        height: bounds.height
    )
}

private func multiPhotoContentRect(
    sourceAspectRatio: CGFloat?,
    targetAspectRatio: CGFloat?,
    in bounds: CGRect
) -> CGRect {
    let target = multiPhotoAspectFitRect(aspectRatio: targetAspectRatio, in: bounds)
    return multiPhotoAspectFitRect(aspectRatio: sourceAspectRatio, in: target)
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

extension MultiPhotoPreviewLayout {
    var symbol: String {
        switch self {
        case .grid2x2: "square.grid.2x2"
        case .rearThree: "rectangle.3.group"
        case .heroPlusThree: "rectangle.3.group"
        case .verticalFilmstrip: "rectangle.split.2x1"
        case .horizontalFilmstrip: "rectangle.split.1x2"
        case .carousel: "rectangle.on.rectangle.angled"
        }
    }

    var localizedTitle: String {
        switch self {
        case .grid2x2: cameraUIString("camera.multiPhoto.layout.grid")
        case .rearThree: cameraUIString("camera.multiPhoto.layout.rearThree")
        case .heroPlusThree: cameraUIString("camera.multiPhoto.layout.hero")
        case .verticalFilmstrip: cameraUIString("camera.multiPhoto.layout.vertical")
        case .horizontalFilmstrip: cameraUIString("camera.multiPhoto.layout.horizontal")
        case .carousel: cameraUIString("camera.multiPhoto.layout.carousel")
        }
    }
}
