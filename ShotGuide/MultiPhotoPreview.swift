@preconcurrency import AVFoundation
import CameraCore
import CameraPreviewKit
import CameraUI
import CoreImage
import ImagePipeline
import MultiPhotoModeRuntime
import LUTKit
import MetalKit
import QuartzCore
import SwiftUI
import UIKit
import CameraQualityRender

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
    @AppStorage(HorizonLevelView.storageKey) private var horizonLevelViewCropped = false
    @EnvironmentObject private var customization: CameraPreviewCustomization
    @Environment(\.scenePhase) private var scenePhase

    let service: MultiPhotoCaptureService
    let levelMonitor: CameraLevelMonitor
    let horizonLockEnabled: Bool
    /// LEVELFIX1030: Multi Photo saves every sensor at one fixed size, cropped for this tilt.
    private(set) var horizonFixedCropRadians: Double?
    let roles: [MultiCameraRole]
    @Binding var roleOrder: [MultiCameraRole]
    let layout: MultiPhotoPreviewLayout
    /// MERGEPV1113: wide / ultra-wide size ratio while "Merge" is on, `nil` otherwise. With a value the
    /// preview is the ultra-wide feed with the wide feed on top; `layout` is ignored but not changed.
    let mergeZoomRatio: Double?
    /// MERGEADJ1113: the user's lens alignment, drawn into the merge preview.
    let mergeAdjustment: MultiPhotoMergeAdjustment
    /// DEVCAL1113: where the wide box is drawn: `mergeAdjustment` plus the phone's own centre offset when
    /// that is switched on. The panel keeps showing the user's own values.
    let mergePlacementAdjustment: MultiPhotoMergeAdjustment
    /// Called once a second while the merge preview is shown, to take the phone's latest lens reading.
    let onMergeDeviceLensPoll: () -> Void
    /// What the ultra-wide feed is straightened with while Merge is on; `nil` = as it comes.
    let mergeUltraWideDistortion: ResolvedLensDistortion?
    /// The adjust panel is open.
    let isMergeAdjusting: Bool
    /// How far the controls are turned for a phone held sideways (clockwise).
    let contentRotationDegrees: Double
    let onMergeAdjust: (MultiPhotoMergeAdjustment.Field, Int) -> Void
    let onMergeAdjustReset: () -> Void
    let onMergeAdjustDone: () -> Void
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
    func horizonFixedCrop(_ radians: Double?) -> Self {
        var copy = self
        copy.horizonFixedCropRadians = radians
        return copy
    }

    @State private var previewInstanceID = UUID()
    @State private var repositioningRole: MultiCameraRole?
    /// MERGEZOOM1113: zoom of the merge preview while the adjust panel is open; `nil` = not touched yet.
    @State private var mergeViewport: MultiPhotoMergePreviewViewport?
    /// The picture point a pinch or drag took hold of, and the scale it started at.
    @State private var mergeZoomGrip: (point: CGPoint, scale: Double)?
    @State private var mergeZoomLogTask: Task<Void, Never>?

    init(
        service: MultiPhotoCaptureService,
        levelMonitor: CameraLevelMonitor,
        horizonLockEnabled: Bool,
        roles: [MultiCameraRole] = MultiCameraRole.allCases,
        roleOrder: Binding<[MultiCameraRole]>,
        layout: MultiPhotoPreviewLayout = .rearThree,
        mergeZoomRatio: Double? = nil,
        mergeAdjustment: MultiPhotoMergeAdjustment = .identity,
        mergePlacementAdjustment: MultiPhotoMergeAdjustment? = nil,
        onMergeDeviceLensPoll: @escaping () -> Void = {},
        mergeUltraWideDistortion: ResolvedLensDistortion? = nil,
        isMergeAdjusting: Bool = false,
        contentRotationDegrees: Double = 0,
        onMergeAdjust: @escaping (MultiPhotoMergeAdjustment.Field, Int) -> Void = { _, _ in },
        onMergeAdjustReset: @escaping () -> Void = {},
        onMergeAdjustDone: @escaping () -> Void = {},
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
        self.mergeZoomRatio = mergeZoomRatio
        self.mergeAdjustment = mergeAdjustment
        self.mergePlacementAdjustment = mergePlacementAdjustment ?? mergeAdjustment
        self.onMergeDeviceLensPoll = onMergeDeviceLensPoll
        self.mergeUltraWideDistortion = mergeUltraWideDistortion
        self.isMergeAdjusting = isMergeAdjusting
        self.contentRotationDegrees = contentRotationDegrees
        self.onMergeAdjust = onMergeAdjust
        self.onMergeAdjustReset = onMergeAdjustReset
        self.onMergeAdjustDone = onMergeAdjustDone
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
                                customization.swapPanes(source.rawValue, destination.rawValue, key: "photo")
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
            repositioningRole = nil
            // MERGEPV1113: Merge hides a lens for a while; the user's tile order must outlive it.
            guard activeMergeZoomRatio == nil else { return }
            roleOrder = displayedRoles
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
        // MERGEADJ1113: the ultra-wide feed is straightened only while the merge preview shows it.
        .onChange(of: activeMergeUltraWideDistortion) { _, newDistortion in
            surfaces.setMergeUltraWideDistortion(newDistortion)
        }
        // MERGEZOOM1113: Done, Merge off and anything else that closes the panel end the zoom.
        .onChange(of: isMergeAdjusting) { _, adjusting in
            guard !adjusting else { return }
            mergeViewport = nil
            mergeZoomGrip = nil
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
            if let activeMergeZoomRatio {
                // MERGEPV1113: Merge wins over the stored layout and the Custom preview while it is on.
                mergePreview(zoomRatio: activeMergeZoomRatio)
            } else if customization.enabled.contains("photo") {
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
            surfaces.setMergeUltraWideDistortion(activeMergeUltraWideDistortion)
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

    /// MERGEPV1113: the merge layout needs both of its lenses in the session.
    private var activeMergeZoomRatio: Double? {
        guard let mergeZoomRatio,
              roles.contains(.backUltraWide), roles.contains(.backWide) else { return nil }
        return mergeZoomRatio
    }

    /// MERGEADJ1113: nothing is straightened outside the merge preview.
    private var activeMergeUltraWideDistortion: ResolvedLensDistortion? {
        activeMergeZoomRatio == nil ? nil : mergeUltraWideDistortion
    }

    /// MERGEADJ1113: how the ultra-wide feed is drawn, as the EXIF orientation that turns the sensor
    /// picture the same way. The feed arrives unturned and is drawn turned clockwise by the preview
    /// rotation, the same turn tap-to-focus maps back through.
    private var mergePreviewOrientation: Int {
        MultiPhotoMergeAdjustment.exifOrientation(clockwiseDegrees: mergePreviewRotationDegrees)
    }

    private var mergePreviewRotationDegrees: Double {
        surfaces.orientationResolutions[.backUltraWide]?.previewRotationDegrees ?? Double(videoRotationAngle)
    }

    /// The same picture as the person holding the phone sees it: the controls are turned clockwise by
    /// `contentRotationDegrees` to face them, so their "right" is that much further round.
    private var mergeViewerOrientation: Int {
        MultiPhotoMergeAdjustment.exifOrientation(
            clockwiseDegrees: mergePreviewRotationDegrees - contentRotationDegrees
        )
    }

    private func mergeAdjustValues(zoomRatio: Double) -> [MultiPhotoMergeAdjustPanel.Row: String] {
        let offset = mergeAdjustment.uprightOffset(exifOrientation: mergeViewerOrientation)
        let ratio = min(
            max(zoomRatio * mergeAdjustment.scale, WideExtendedCompositionPolicy.zoomRatioRange.lowerBound),
            WideExtendedCompositionPolicy.zoomRatioRange.upperBound
        )
        return [
            .horizontal: MultiPhotoMergeAdjustment.pixelLabel(forOffset: offset.x),
            .vertical: MultiPhotoMergeAdjustment.pixelLabel(forOffset: offset.y),
            .size: String(format: "%.3f", ratio),
            .distortion: String(format: "%.3f", mergeUltraWideDistortion?.kernelCoefficients.0 ?? 0)
        ]
    }

    /// One press of a panel button as one step of a stored value. Left / Right and Up / Down are the
    /// viewer's directions; which sensor axis that is depends on how the phone is held.
    private func stepMergeAdjustment(_ row: MultiPhotoMergeAdjustPanel.Row, direction: Int) {
        switch row {
        case .horizontal, .vertical:
            let sensor = MultiPhotoMergeAdjustment.sensorVector(
                fromUprightX: row == .horizontal ? Double(direction) : 0,
                y: row == .vertical ? Double(direction) : 0,
                exifOrientation: mergeViewerOrientation
            )
            if sensor.x != 0 {
                onMergeAdjust(.offsetX, Int(sensor.x.rounded()))
            } else if sensor.y != 0 {
                onMergeAdjust(.offsetY, Int(sensor.y.rounded()))
            }
        case .size:
            onMergeAdjust(.scale, direction)
        case .distortion:
            onMergeAdjust(.ultraWideK1Delta, direction)
        }
    }

    /// The adjust panel in the band under the wide box, turned to face a phone held sideways and made
    /// a little smaller when the band is short.
    private func mergeAdjustPanel(zoomRatio: Double, wideRect: CGRect, in size: CGSize) -> some View {
        let sideways = Int((contentRotationDegrees / 90).rounded()) % 2 != 0
        let arrangement: MultiPhotoMergeAdjustPanel.Arrangement = sideways ? .tall : .wide
        let panel = MultiPhotoMergeAdjustPanel.size(for: arrangement)
        let footprint = sideways ? CGSize(width: panel.height, height: panel.width) : panel
        let margin = BokkiSpacing.sm
        let scale = min(1, max(0.8, min(
            (size.height - wideRect.maxY - margin * 2) / footprint.height,
            (size.width - margin * 2) / footprint.width
        )))
        return MultiPhotoMergeAdjustPanel(
            arrangement: arrangement,
            values: mergeAdjustValues(zoomRatio: zoomRatio),
            canReset: !mergeAdjustment.isIdentity,
            onStep: stepMergeAdjustment,
            onReset: onMergeAdjustReset,
            onDone: onMergeAdjustDone
        )
        .scaleEffect(scale)
        .rotationEffect(.degrees(contentRotationDegrees))
        .position(x: size.width / 2, y: size.height - margin - footprint.height * scale / 2)
        .animation(.easeInOut(duration: BokkiMotion.standard), value: contentRotationDegrees)
    }

    // MARK: MERGEZOOM1113 zoom while adjusting

    /// `-ShotGuideUITestMergeAdjustZoom <scale>` and `-ShotGuideUITestMergeAdjustZoomCenter <x,y>`: the zoom
    /// a probe run opens the panel with, for a device screenshot without a finger.
    private static let mergeLaunchZoom: (scale: Double, center: CGPoint?)? = {
        guard let scale = LaunchArguments.value(after: .uiTestMergeAdjustZoom).flatMap(Double.init),
              scale.isFinite else { return nil }
        return (
            scale,
            MultiPhotoMergePreviewViewport.contentPoint(
                fromArgument: LaunchArguments.value(after: .uiTestMergeAdjustZoomCenter)
            )
        )
    }()

    /// The zoom the merge preview is drawn with: 1x unless the adjust panel is open.
    private func activeMergeViewport(content: CGRect, wideRect: CGRect) -> MultiPhotoMergePreviewViewport {
        guard isMergeAdjusting else { return .identity }
        if let mergeViewport { return mergeViewport }
        guard let launch = Self.mergeLaunchZoom, content.width > 0, content.height > 0 else { return .identity }
        // Without a centre: the wide box's top-right corner, so a corner of the seam is in view.
        let center = launch.center ?? CGPoint(
            x: (wideRect.maxX - content.minX) / content.width,
            y: (wideRect.minY - content.minY) / content.height
        )
        return MultiPhotoMergePreviewViewport(scale: launch.scale, centerX: center.x, centerY: center.y)
    }

    private func handleMergeZoomGesture(
        _ phase: MultiPhotoMergeZoomGestureView.Phase,
        location: CGPoint,
        magnification: CGFloat,
        current: MultiPhotoMergePreviewViewport,
        content: CGRect
    ) {
        switch phase {
        case .began:
            mergeZoomGrip = (current.contentPoint(forScreenPoint: location, content: content), current.scale)
        case .changed:
            guard let grip = mergeZoomGrip else { return }
            mergeViewport = .placing(
                contentPoint: grip.point, atScreenPoint: location,
                scale: grip.scale * Double(magnification), content: content
            )
        case .ended:
            mergeZoomGrip = nil
        }
    }

    /// One log line once the zoom has rested for half a second.
    private func scheduleMergeZoomLog(_ viewport: MultiPhotoMergePreviewViewport) {
        mergeZoomLogTask?.cancel()
        mergeZoomLogTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            recordPreviewEvent("multi_photo_merge_preview_zoom", fields: [
                "scale": String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), viewport.scale),
                "center_x": String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), viewport.centerX),
                "center_y": String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), viewport.centerY)
            ])
        }
    }

    /// MERGEPV1113: the ultra-wide feed at full size with the wide feed on top of it, where the wide
    /// sits in the merged photo. MERGEADJ1113: the place and size start at the sensor centre and the
    /// device's ratio and follow the user's adjustment; the measured shift of a take is not known here.
    private func mergePreview(zoomRatio: Double) -> some View {
        let ultraWide = MultiCameraRole.backUltraWide
        let wide = MultiCameraRole.backWide
        let ultraWideSourceAspectRatio = surfaces.sourceAspectRatios[ultraWide]
        let ultraWideTargetAspectRatio = photoAspectRatio(
            for: ultraWide,
            orientation: surfaces.orientationResolutions[ultraWide]
        )
        let hasUltraWideSurface = surfaces.availableRoles.contains(ultraWide)
        let hasWideSurface = surfaces.availableRoles.contains(wide)
        return GeometryReader { proxy in
            let bounds = CGRect(origin: .zero, size: proxy.size)
            // Same rectangle the single tile uses, so letterboxing and rotation behave as they do there.
            let content = multiPhotoContentRect(
                sourceAspectRatio: ultraWideSourceAspectRatio,
                targetAspectRatio: ultraWideTargetAspectRatio,
                in: bounds
            )
            let wideRect = MultiPhotoMergePreviewPolicy.wideRect(
                ultraWideContent: content,
                zoomRatio: zoomRatio,
                wideAspectRatio: surfaces.sourceAspectRatios[wide],
                adjustment: mergePlacementAdjustment,
                exifOrientation: mergePreviewOrientation
            )
            // MERGEZOOM1113: while the adjust panel is open the picture can be zoomed. The ultra-wide
            // view then draws both feeds itself, zoomed from the camera frames (`MergeDrawViewport`);
            // the outline and the grid are placed through the same viewport. At 1x nothing moves.
            let viewport = activeMergeViewport(content: content, wideRect: wideRect)
            let zoomedContent = viewport.screenRect(forUnzoomedRect: content, content: content)
            let zoomedWideRect = viewport.screenRect(forUnzoomedRect: wideRect, content: content)
            let visibleContent = zoomedContent.intersection(bounds)
            let drawViewport: MultiPhotoPreviewSurfaceCoordinator.MergeDrawViewport? =
                isMergeAdjusting && bounds.width > 0 && bounds.height > 0
                    ? .init(
                        region: viewport.visibleUnitRect(ofView: bounds, content: content),
                        wideRect: wideRect.width > 1 && wideRect.height > 1
                            ? CGRect(
                                x: wideRect.minX / bounds.width, y: wideRect.minY / bounds.height,
                                width: wideRect.width / bounds.width, height: wideRect.height / bounds.height
                            )
                            : nil
                    )
                    : nil
            ZStack {
                ZStack {
                    MultiPhotoTextureView(
                        role: ultraWide,
                        coordinator: surfaces,
                        targetAspectRatio: ultraWideTargetAspectRatio
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .opacity(hasUltraWideSurface ? 1 : 0)

                    fallbackContent(for: ultraWide, availability: previewAvailability(for: ultraWide))
                        .opacity(hasUltraWideSurface ? 0 : 1)
                        .allowsHitTesting(false)

                    if isMergeAdjusting {
                        // The wide feed is drawn by the ultra-wide view; only its outline is laid out here,
                        // at a constant line width whatever the zoom.
                        if wideRect.width > 1, wideRect.height > 1 {
                            Rectangle()
                                .stroke(BokkiColors.guide.color, lineWidth: BokkiStroke.medium)
                                .frame(width: zoomedWideRect.width, height: zoomedWideRect.height)
                                .position(x: zoomedWideRect.midX, y: zoomedWideRect.midY)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    } else if wideRect.width > 1, wideRect.height > 1 {
                        // The target shape is the rectangle's own, so the wide picture fills it exactly.
                        MultiPhotoTextureView(
                            role: wide,
                            coordinator: surfaces,
                            targetAspectRatio: wideRect.width / wideRect.height
                        )
                        .frame(width: wideRect.width, height: wideRect.height)
                        .opacity(hasWideSurface ? 1 : 0)
                        .overlay {
                            Rectangle().stroke(Color.white.opacity(0.6), lineWidth: BokkiStroke.thin)
                        }
                        .position(x: wideRect.midX, y: wideRect.midY)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }

                    if isMergeAdjusting {
                        // MERGEZOOM1113: pinch, drag and double tap. Tap to focus and the long-press lock are
                        // off while the panel is open, so the end of a drag can never move the focus.
                        MultiPhotoMergeZoomGestureView(
                            onTransform: { phase, location, magnification in
                                handleMergeZoomGesture(
                                    phase, location: location, magnification: magnification,
                                    current: viewport, content: content
                                )
                            },
                            onDoubleTap: {
                                mergeZoomGrip = nil
                                mergeViewport = .identity
                            }
                        )
                    } else {
                    MultiPhotoInteractionView(
                        sourceAspectRatio: ultraWideSourceAspectRatio,
                        targetAspectRatio: ultraWideTargetAspectRatio,
                        onTap: { point in
                            recordRoleInteraction("focus_tap", role: ultraWide, point: point)
                            onFocus(ultraWide, point)
                            // The wide lens draws the middle of the merged photo, so it focuses on the same spot.
                            if let widePoint = MultiPhotoMergePreviewPolicy.widePoint(
                                forUltraWidePoint: point, ultraWideContent: content, wideRect: wideRect
                            ) {
                                onFocus(wide, widePoint)
                            }
                        },
                        onLongPress: { point in
                            recordRoleInteraction("focus_lock_long_press", role: ultraWide, point: point)
                            // The capture service holds one locked lens at a time.
                            onToggleFocusExposureLock(ultraWide, point)
                        }
                    )
                    }

                    // One mark per tap: the ultra-wide's, which covers the whole picture. It is laid out
                    // for 1x, so it is left out while the panel (and its zoom) is open.
                    if !isMergeAdjusting, let focusState = focusStates[ultraWide], focusState.phase != .idle {
                        MultiPhotoFocusReticleOverlay(
                            state: focusState,
                            sourceAspectRatio: ultraWideSourceAspectRatio,
                            targetAspectRatio: ultraWideTargetAspectRatio
                        )
                        .allowsHitTesting(false)
                    }
                }
                // Both feeds turn together, so the wide stays on its part of the ultra-wide.
                .modifier(PhotoHorizonPreviewLevel(
                    monitor: levelMonitor.previewRoll,
                    active: horizonLockEnabled,
                    fixedCropRadians: horizonFixedCropRadians
                ))
                .mask {
                    Rectangle()
                        .frame(
                            width: visibleContent.isNull ? 0 : visibleContent.width,
                            height: visibleContent.isNull ? 0 : visibleContent.height
                        )
                        .position(
                            x: visibleContent.isNull ? content.midX : visibleContent.midX,
                            y: visibleContent.isNull ? content.midY : visibleContent.midY
                        )
                }

                // The grid is laid out at its 1x size and enlarged with the picture, so its lines stay
                // on the same picture points (they get thicker; the box outline above does not).
                CameraFramingOverlay(
                    gridLayers: gridLayers,
                    overlayDocument: overlayDocument,
                    overlayPhoto: overlayPhoto,
                    levelEnabled: false
                )
                .keepingOverlayProportions()
                .frame(width: content.width, height: content.height)
                .scaleEffect(CGFloat(viewport.scale))
                .position(x: zoomedContent.midX, y: zoomedContent.midY)
                // MERGEZOOM1113 (iPhone 11 Pro, 11/13): at 4x the enlarged grid lines were thick enough to
                // cover the seam the zoom is there to show. The grid comes back at 1x.
                .opacity(viewport.scale > 1.001 ? 0 : 1)
                .allowsHitTesting(false)

                if isMergeAdjusting {
                    // The panel is not part of the picture: it stays where it is at every zoom.
                    mergeAdjustPanel(zoomRatio: zoomRatio, wideRect: wideRect, in: proxy.size)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .onChange(of: drawViewport, initial: true) { _, newViewport in
                surfaces.setMergeDrawViewport(newViewport)
            }
            .onChange(of: viewport, initial: true) { oldViewport, newViewport in
                guard isMergeAdjusting, !(oldViewport == newViewport && newViewport.isIdentity) else { return }
                scheduleMergeZoomLog(newViewport)
            }
            .onDisappear {
                surfaces.setMergeDrawViewport(nil)
                mergeZoomLogTask?.cancel()
            }
        }
        .background(Color(white: 0.08))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.multi-photo.merge-preview")
        .accessibilityValue(String(
            format: "zoomRatio=%.3f;offsetX=%.4f;offsetY=%.4f;scale=%.3f;k1Delta=%.3f;adjusting=%@",
            zoomRatio, mergeAdjustment.offsetX, mergeAdjustment.offsetY, mergeAdjustment.scale,
            mergeAdjustment.ultraWideK1Delta, String(isMergeAdjusting)
        ))
        .task {
            // DEVCAL1113: the phone's own lens reading follows focus; once a second is enough.
            while !Task.isCancelled {
                onMergeDeviceLensPoll()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onAppear {
            recordPreviewEvent("multi_photo_ui_merge_layout_shown", fields: [
                "zoom_ratio": String(format: "%.4f", zoomRatio),
                "merge_roles": [ultraWide, wide].map(\.rawValue).joined(separator: ","),
                // MERGEADJ1113: what the preview is drawn with.
                "preview_rotation": String(format: "%.1f", mergePreviewRotationDegrees),
                "k1_total": String(format: "%.3f", mergeUltraWideDistortion?.kernelCoefficients.0 ?? 0)
            ].merging(mergeAdjustment.diagnosticFields) { current, _ in current })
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
                monitor: levelMonitor.previewRoll,
                active: horizonLockEnabled,
                fixedCropRadians: horizonFixedCropRadians
            ))
            // MPZOOM1031 / LEVVIEW1031: "Cropped view" enlarges the leveled feed so the saved area fills the
            // tile; "Full frame + crop" keeps the whole frame and outlines the saved area instead.
            .modifier(HorizonZoomToCrop(
                monitor: levelMonitor.previewRoll,
                active: horizonLockEnabled && horizonLevelViewCropped,
                raster: horizonZoomRaster(for: role),
                fixedCropRadians: horizonFixedCropRadians
            ))
            .overlay {
                if !horizonLevelViewCropped {
                    horizonCropOverlay(
                        for: role,
                        sourceAspectRatio: sourceAspectRatio,
                        targetAspectRatio: targetAspectRatio,
                        in: CGRect(origin: .zero, size: mediaProxy.size)
                    )
                }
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
                .keepingOverlayProportions()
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
                // LEVEL100: with no usable angle (phone flat, motion not ready) the save path does
                // not level either, so the readout shows the full size like Photo does.
                horizonRoll = levelMonitor.gravityRollRadians.flatMap { $0.isFinite ? $0 : nil } ?? 0
            } else {
                horizonRoll = nil
            }
            guard let orientation = surfaces.orientationResolutions[role],
                  let output = PhotoRasterGeometry.uprightEstimatedOutputSize(
                    source: size,
                    requested: requested,
                    horizonRollRadians: horizonRoll,
                    fixedCropRadians: horizonFixedCropRadians,
                    captureRotationDegrees: orientation.sensor.photoRasterRotationDegrees(
                        forSensorAngle: orientation.captureRotationDegrees
                    )
                  ) else {
                return "Output Pending · Capture orientation readback"
            }
            if horizonLockEnabled {
                // LEVEL100: same readout as Photo, with the share of the raster the leveling keeps.
                let fullArea = resized.width * resized.height
                let percent = fullArea > 0 ? Int((output.width * output.height / fullArea * 100).rounded()) : 100
                return "Leveled · \(Int(output.width)) × \(Int(output.height)) · \(percent)%"
            }
            return "Estimated output · \(Int(output.width)) × \(Int(output.height)) · Crop unknown"
        }
        guard let requested = photoResolutionLabels[role] else { return "Saved Pending" }
        return "Pending · Requested \(requested)"
    }

    private func horizonZoomRaster(for role: MultiCameraRole) -> CGSize? {
        guard let size = appliedCaptureResolutions[role], size.width > 0, size.height > 0 else { return nil }
        let requested = photoResolutions[role].map { CGSize(width: $0.width, height: $0.height) }
        let resized = PhotoRasterGeometry.resizedSize(source: size, requested: requested)
        return allowsRenderedDownsize || resized == size ? resized : nil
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
                    monitor: levelMonitor.previewRoll,
                    source: resized,
                    fixedCropRadians: horizonFixedCropRadians,
                    showsOutline: true,
                    preview: multiPhotoRasterRect(
                        raster: resized,
                        content: multiPhotoContentRect(
                            sourceAspectRatio: sourceAspectRatio,
                            targetAspectRatio: targetAspectRatio,
                            in: bounds
                        ),
                        quarterTurn: Int((surfaces.orientationResolutions[role].map {
                            $0.sensor.photoRasterRotationDegrees(forSensorAngle: $0.previewRotationDegrees)
                        } ?? videoRotationAngle).rounded()) % 180 != 0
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
        if LaunchArguments.contains(ProcessInfo.processInfo.arguments, .uiTestMultiPhotoReliability) {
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
        if LaunchArguments.contains(ProcessInfo.processInfo.arguments, .uiTestMultiPhotoReliability) {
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

final class MultiPhotoPreviewSurfaceCoordinator: NSObject, ObservableObject,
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
    /// MERGEADJ1113: straightens the ultra-wide feed while the merge preview shows it; `nil` = off.
    private var mergeUltraWideDistortion: ResolvedLensDistortion?
    /// MERGEZOOM1113: what the ultra-wide view draws while the adjust panel is open. Both rectangles are
    /// unit rectangles of that view as it is laid out at 1x, top-left origin.
    struct MergeDrawViewport: Equatable {
        /// The part of the 1x view drawn across the whole view (the unit square at 1x).
        var region: CGRect
        /// Where the wide feed sits; it is drawn by the ultra-wide view so both zoom as one picture.
        var wideRect: CGRect?
    }
    private var mergeDrawViewport: MergeDrawViewport?

    override init() {
        // HWPATH-H3: shared device, realtime context and texture cache; own command queue.
        let resources = CameraGPUResources.shared
        self.device = resources?.device
        imageContext = resources.map { _ in CameraGPUResources.context(.realtime) }
        commandQueue = resources?.makeCommandQueue(label: "MultiPhotoPreview")
        textureCache = resources?.textureCache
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

    /// MERGEADJ1113: `nil` or values that change nothing cost nothing in `draw`.
    func setMergeUltraWideDistortion(_ distortion: ResolvedLensDistortion?) {
        let effective = distortion.flatMap { $0.isIdentity ? nil : $0 }
        stateLock.withLock {
            guard mergeUltraWideDistortion != effective else { return }
            mergeUltraWideDistortion = effective
            guard var slot = slots[.backUltraWide], slot.front != nil else { return }
            slot.needsDraw = true
            slots[.backUltraWide] = slot
        }
    }

    /// MERGEZOOM1113: `nil` = the ultra-wide view draws only its own feed, as always.
    func setMergeDrawViewport(_ viewport: MergeDrawViewport?) {
        stateLock.withLock {
            guard mergeDrawViewport != viewport else { return }
            mergeDrawViewport = viewport
            guard var slot = slots[.backUltraWide], slot.front != nil else { return }
            slot.needsDraw = true
            slots[.backUltraWide] = slot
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
        mergeUltraWideDistortion = nil
        mergeDrawViewport = nil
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
        // MERGEZOOM1113: the ultra-wide view draws the wide feed too while the adjust panel is open.
        if mergeDrawViewport?.wideRect != nil, rolesToDraw.contains(.backWide) {
            rolesToDraw.insert(.backUltraWide)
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
        let renderState: (
            frame: SurfaceFrame, lutItem: CameraLUTItem?, lutCube: CameraPreparedLUTCube?, lutIntensity: Double,
            targetAspectRatio: CGFloat?, distortion: ResolvedLensDistortion?,
            viewport: MergeDrawViewport?, wideFrame: SurfaceFrame?
        )? = stateLock.withLock {
            guard let metalView = views[ObjectIdentifier(view)],
                  let frame = slots[metalView.role]?.front else { return nil }
            let isUltraWide = metalView.role == .backUltraWide
            let viewport = isUltraWide ? mergeDrawViewport : nil
            return (
                frame, lutItem, preparedLUTCubeData, lutIntensity, metalView.targetAspectRatio,
                isUltraWide ? mergeUltraWideDistortion : nil,
                viewport, viewport?.wideRect == nil ? nil : slots[.backWide]?.front
            )
        }
        guard let renderState else { return }
        let frame = renderState.frame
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
        /// One feed as it is shown: colour, straightening (ultra-wide in the merge preview only), turn, look.
        func displayImage(_ frame: SurfaceFrame, distortion: ResolvedLensDistortion?) -> CIImage {
            let colorPlan = CameraPreviewDisplayColorPlan.resolve(
                profile: frame.colorProfile, usesVideoColorProfile: false,
                supportsExtendedDynamicRangeContent: false
            )
            var textureImage = CameraPreviewDisplayColorPlan.previewImage(
                from: frame.pixelBuffer,
                profile: frame.colorProfile,
                toneMapHDRInput: colorPlan.toneMapHDRInput
            )
            // MERGEADJ1113: the merge preview shows the ultra-wide as the merge will straighten it, with the
            // same kernel and placement. The feed is the sensor picture unturned (a buffer that arrives
            // already turned a quarter is told apart by its shape), and its video crop is taken to be centred.
            if let distortion, !textureImage.extent.isInfinite,
               let corrected = LensDistortionImageCorrection.undistorted(
                   textureImage, distortion,
                   exifOrientation: textureImage.extent.width >= textureImage.extent.height ? 1 : 6
               ) {
                textureImage = corrected.image
            }
            // Core Image imports the pixel buffer in canonical image coordinates;
            // only the immutable role-specific display transform remains.
            let oriented = Self.orientedImage(
                textureImage,
                transform: frame.orientationResolution.previewTransform
            )
            return renderState.lutItem.flatMap { item in
                guard !item.isIdentity, renderState.lutIntensity > 0 else { return oriented }
                return CameraLUTRenderer.filteredImage(
                    oriented,
                    item: item,
                    intensity: renderState.lutIntensity,
                    colorContract: colorPlan.colorContract,
                    preparedCubeData: renderState.lutCube,
                    recipeTable: .whenReady   // LITE1103
                ) ?? oriented
            } ?? oriented
        }
        /// `image` scaled to fit inside `rect`, centred.
        func fitted(_ image: CIImage, in rect: CGRect) -> CIImage {
            let normalized = image.transformed(by: CGAffineTransform(
                translationX: -image.extent.minX,
                y: -image.extent.minY
            ))
            let scale = min(
                rect.width / max(normalized.extent.width, 1),
                rect.height / max(normalized.extent.height, 1)
            )
            let scaled = normalized.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            return scaled.transformed(by: CGAffineTransform(
                translationX: rect.midX - scaled.extent.width / 2 - scaled.extent.minX,
                y: rect.midY - scaled.extent.height / 2 - scaled.extent.minY
            ))
        }
        let destination = CGRect(origin: .zero, size: view.drawableSize)
        // MERGEZOOM1113: the view as it is laid out at 1x, in drawable pixels. Zoomed, that layout is larger
        // than the drawable and shifted, so Core Image scales the camera frames themselves to the zoom and
        // only the part inside the drawable is rendered. Rows count from the top in `region`, from the
        // bottom here.
        var layout = destination
        if let region = renderState.viewport?.region, region.width > 0, region.height > 0,
           region != CGRect(x: 0, y: 0, width: 1, height: 1) {
            let width = destination.width / region.width, height = destination.height / region.height
            layout = CGRect(x: -region.minX * width, y: -(1 - region.maxY) * height, width: width, height: height)
        }
        var picture = fitted(
            displayImage(frame, distortion: renderState.distortion),
            in: cameraPreviewWidthFitRect(aspectRatio: renderState.targetAspectRatio, in: layout)
        )
        if let unit = renderState.viewport?.wideRect, let wideFrame = renderState.wideFrame {
            // The wide feed on its part of the ultra-wide, as its own view draws it at 1x: fitted into
            // the box over black.
            let box = CGRect(
                x: layout.minX + unit.minX * layout.width,
                y: layout.minY + (1 - unit.maxY) * layout.height,
                width: unit.width * layout.width,
                height: unit.height * layout.height
            )
            picture = fitted(displayImage(wideFrame, distortion: nil), in: box)
                .composited(over: CIImage(color: .black).cropped(to: box))
                .composited(over: picture)
        }
        let composed = picture.composited(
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

/// MPZOOM1031: scales the leveled preview so the rotated feed covers its whole frame (no black
/// wedges), using the same crop math as Photo's saved crop. Evaluated on the frame's own size because
/// the feed and the photo raster differ in aspect in Multi Photo.
struct HorizonZoomToCrop: ViewModifier {
    @ObservedObject var monitor: HorizonPreviewRoll
    let active: Bool
    let raster: CGSize?
    let fixedCropRadians: Double?

    func body(content: Content) -> some View {
        GeometryReader { proxy in
            content.scaleEffect(scale(in: proxy.size))
        }
    }

    private func scale(in size: CGSize) -> CGFloat {
        guard active, raster != nil, size.width > 1, size.height > 1 else { return 1 }
        let roll = HorizonLeveling.clampedRoll(
            PhotoHorizonPreviewPolicy.correctionRadians(residual: monitor.radians ?? 0),
            fixedCropRadians: fixedCropRadians
        )
        guard roll.isFinite, fixedCropRadians != nil || abs(roll) > 0.5 * .pi / 180 else { return 1 }
        let crop = HorizonLeveling.outputCropRect(
            width: Int(size.width * 4), height: Int(size.height * 4), rollRadians: roll,
            fixedCropRadians: fixedCropRadians
        )
        guard crop.width > 0, crop.height > 0 else { return 1 }
        return max(1, min(size.width * 4 / crop.width, size.height * 4 / crop.height))
    }
}
