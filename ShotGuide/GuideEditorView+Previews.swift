import AVFoundation
import AVKit
import CameraCore
import enum CameraCore.HorizonLeveling
import enum CameraCore.CameraMode
import enum CameraCore.CameraPhysicalOrientation
import struct CameraCore.CameraSourceToDisplayTransform
import enum CameraCore.MultiCameraRole
import enum CameraCore.HorizonLockMode
import struct CameraCore.OverlayNormalizedPoint
import struct CameraCore.OverlayVectorColor
import struct CameraCore.OverlayVectorDocument
import struct CameraCore.OverlayVectorPath
import enum CameraCore.OverlayVectorPathKind
import CameraOverlayKit
import CameraModesKit
import VideoModes
import MultiCameraModes
import enum MultiPhotoModeRuntime.MultiPhotoProductionResultPolicy
import CameraUI
import CoreImage
import CoreLocation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// REFSPLIT2-1112: members of GuideEditorView, moved out of ShotGuideCameraView.swift unchanged.

extension GuideEditorView {
    func singleCameraPreview() -> some View {
        GeometryReader { proxy in
            let viewport = singlePreviewViewport(in: proxy)
            let routeDecision = singleCameraPreviewRouteDecision
            let previewBounds = CGRect(origin: .zero, size: viewport.size)
            let isCreatorSingle = camera.settings.mode == .creator && camera.settings.isSingleSensorCreator
            // FIX26-1028 (#17): the single Creator pane fills its width in both reader layouts.
            let fillsCreatorPane = isCreatorSingle
            // The regular crop guide projects onto a source-fit canvas. Creator
            // now fills its pane, so that guide would misstate the saved frame.
            let captureBox = fillsCreatorPane ? nil
                : videoCaptureBox(in: previewBounds) ?? photoCaptureBox(in: previewBounds)
            // FILLW1027: the viewport already has the saved frame's aspect and the screen's width.
            // Aspect-fitting the feed inside it letterboxed whenever the delivered frames had a
            // different aspect (0.5x photo with the software aperture showed a 9:16 image with side
            // bars inside the 4:3 box). Every single preview fills its viewport.
            let displayRotation = singlePreviewDisplayRotation
            let isQuarterTurn = Int(abs(displayRotation.rounded())) % 180 == 90
            let sourceSize = isQuarterTurn
                ? CGSize(width: viewport.height, height: viewport.width)
                : viewport.size
            ZStack {
                if routeDecision.route == .processedFrames {
                    LUTCameraPreview(
                        sensorDriver: camera.sensorDriver,
                        item: camera.activePreviewLUT,
                        portraitLighting: camera.settings.mode == .portrait && camera.settings.photoCodec != .raw
                            && !camera.settings.livePhotoEnabled ? camera.settings.portraitLightingEffect : .natural,
                        portraitLightingIntensity: Double(camera.settings.portraitLightingIntensity),
                        portraitMode: camera.settings.mode == .portrait,
                        intensity: camera.previewLUTIntensity,
                        adaptiveLook: camera.activePreviewLUT.map { camera.usesAdaptiveLook($0, settings: camera.settings) } ?? false,
                        usesVideoColorProfile: !camera.settings.mode.isPhotoMode,
                        rotationAngle: singleSensorPreviewRotation,
                        usesHorizonLevelRotation: camera.settings.singleCameraMode != .video && camera.settings.mode != .cinematic
                            && camera.sensorRotation(for: singleSensorRole) == .automatic && camera.orientationLock
                            .usesHorizonLevelPreviewRotation(for: camera.settings.mode),
                        mirrored: false,
                        backgroundOnly: false,
                        regionalLUT: camera.activeRegionalLUT,
                        softwareApertureFNumber: camera.activeSoftwareApertureFNumber,
                        fillsBounds: true,
                        coordinateConverter: camera.previewCoordinateConverter,
                        onRendererFailure: camera.reportLUTPreviewFailure,
                        lightEffect: camera.viewfinderLightEffect,
                        lightTurnDegrees: camera.viewfinderLightTurnDegrees
                    )
                } else {
                    CameraPreview(
                        session: camera.previewSession,
                        sensorDriver: camera.sensorDriver,
                        connectionGeneration: camera.singlePreviewGeneration,
                        allowsSessionBinding: nativePreviewReady,
                        onBindingRequest: camera.updateSinglePreviewBinding,
                        fillsBounds: true,
                        mirrored: camera.settings.position == .front && camera.settings.mirrorFrontCamera,
                        rotationAngle: singleSensorPreviewRotation,
                        usesHorizonLevelRotation: camera.settings.singleCameraMode != .video && camera.settings.mode != .cinematic && camera.sensorRotation(for: singleSensorRole) == .automatic && camera.orientationLock
                            .usesHorizonLevelPreviewRotation(for: camera.settings.mode),
                        coordinateConverter: camera.previewCoordinateConverter,
                        videoDeviceID: camera.capability.activeVideoDeviceID
                    )
                }
                // ZEBFIT1030: the analysis layer lives in the preview's own stack, so it gets the same
                // frame, display rotation and Level transform as the picture by construction. It was
                // laid out in the outer reader before, whose safe-area canvas differs from this one.
                if camera.settings.histogramEnabled
                    || camera.settings.zebraEnabled
                    || camera.settings.focusPeakingEnabled
                    || camera.settings.waveformEnabled
                    || camera.settings.rgbParadeEnabled
                    || camera.settings.vectorscopeEnabled {
                    CameraAnalysisOverlay(
                        sensorDriver: camera.sensorDriver,
                        visibleAspectRatio: sourceSize.width / max(sourceSize.height, 1),
                        rotationAngle: singleSensorPreviewRotation,
                        histogramEnabled: camera.settings.histogramEnabled,
                        zebraEnabled: camera.settings.zebraEnabled,
                        focusPeakingEnabled: camera.settings.focusPeakingEnabled,
                        waveformEnabled: camera.settings.waveformEnabled,
                        rgbParadeEnabled: camera.settings.rgbParadeEnabled,
                        vectorscopeEnabled: camera.settings.vectorscopeEnabled
                    )
                    .allowsHitTesting(false)
                }
            }
            // PHZLOCK91E preview: in a photo mode with Horizon Lock on, level
            // the LIVE preview by the same shutter-time roll convention used for
            // the saved still, so what you see matches what you get. Applied as
            // a view transform (rotate about centre at the native fit)
            // BEFORE .clipped(), so it works on either preview
            // path (hardware layer or MTKView) without rerouting. Video keeps
            // its per-frame pipeline and is excluded here.
            .modifier(
                PhotoHorizonPreviewLevel(
                    monitor: camera.levelMonitor.previewRoll,
                    active: (camera.settings.mode.isPhotoMode
                        && camera.settings.horizonLockMode.isEnabled
                        && camera.settings.photoCodec != .raw
                        && !camera.settings.livePhotoEnabled)
                        || showsVideoHorizonSensorPreview,
                    fixedCropRadians: showsVideoHorizonSensorPreview
                        ? videoHorizonFixedCropRadians : camera.settings.photoFixedCropRadians
                )
            )
            // LEVVIEW1031: "Cropped view" magnifies the leveled frame to the saved crop.
            .modifier(
                HorizonZoomToRaster(
                    monitor: camera.levelMonitor.previewRoll,
                    active: horizonLevelViewCropped && (showsVideoHorizonSensorPreview || showsPhotoHorizonCrop),
                    raster: showsVideoHorizonSensorPreview
                        ? camera.processedPreviewRaster : photoCaptureSourceRaster,
                    fixedCropRadians: showsVideoHorizonSensorPreview
                        ? videoHorizonFixedCropRadians : camera.settings.photoFixedCropRadians
                )
            )
            // The save path rotates the source first, then crops an aligned
            // rectangle. Keep that rectangle out of the leveling transform.
            .overlay {
                photoHorizonCropOverlay(in: CGRect(origin: .zero, size: sourceSize))
            }
            .frame(width: sourceSize.width, height: sourceSize.height)
            .rotationEffect(.degrees(displayRotation))
            .frame(width: viewport.width, height: viewport.height)
            .overlay {
                if camera.settings.mode == .portrait, camera.settings.portraitEffects.compositionGuideEnabled {
                    PortraitCompositionGuide(contentRotationDegrees: cameraContentRotationDegrees)
                }
            }
            // APRPOR1017B: exposes the fitted viewport size to UI tests; not hit-testable.
            .overlay {
                Color.clear
                    .frame(width: viewport.width, height: viewport.height)
                    .allowsHitTesting(false)
                    .accessibilityElement(children: .ignore)
                    .accessibilityIdentifier("shotguide.camera.singlePreviewViewport")
                    .accessibilityHidden(false)
            }
            .onAppear {
                recordSingleCameraPreviewRoute(routeDecision)
                recordSinglePreviewDisplayRotation(displayRotation, sourceSize: sourceSize, viewport: viewport)
            }
            .onChange(of: routeDecision) { _, decision in
                recordSingleCameraPreviewRoute(decision)
            }
            .onChange(of: displayRotation) { _, angle in
                recordSinglePreviewDisplayRotation(angle, sourceSize: sourceSize, viewport: viewport)
            }
            .clipped()
            .contentShape(Rectangle())
            .overlay {
                ZStack {
                    if let captureBox {
                        Path { path in
                            path.addRect(CGRect(origin: .zero, size: viewport.size))
                            path.addRect(captureBox)
                        }
                        .fill(.black.opacity(0.6), style: FillStyle(eoFill: true))
                        .allowsHitTesting(false)
                        Rectangle()
                            .fill(.clear) // PRVZM1015A: retain saved-frame bounds without a yellow outline.
                            .frame(width: captureBox.width, height: captureBox.height)
                            .position(x: captureBox.midX, y: captureBox.midY)
                            .allowsHitTesting(false)
                            .accessibilityIdentifier("shotguide.camera.capture.crop")
                            .accessibilityLabel("Saved capture area")
                            .accessibilityValue((videoCaptureCropSize ?? uprightPhotoCaptureOutputSize).map { "\(Int($0.width)) × \(Int($0.height))" } ?? "")
                    }
                    if camera.settings.mode == .portrait {
                        if let size = uprightPhotoCaptureOutputSize {
                            let portraitOutputTitle = camera.settings.horizonLockMode.isEnabled
                                && camera.settings.photoCodec != .raw
                                && !camera.settings.livePhotoEnabled
                                ? "Leveled output · \(Int(size.width)) × \(Int(size.height))" + (photoLevelingPercent.map { " · \($0)%" } ?? "")
                                : "Native output · \(Int(size.width)) × \(Int(size.height)) · crop loss unknown"
                            Rectangle()
                                .fill(.clear) // PRVZM1015A: retain saved-frame bounds without a yellow outline.
                                .allowsHitTesting(false)
                                .accessibilityLabel("Native portrait output boundary")
                                .accessibilityValue("\(Int(size.width)) × \(Int(size.height))")
                            Text(portraitOutputTitle)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(BokkiColors.backdropStrong.color, in: Capsule())
                                // PHRES2801: top of the preview, clear of the grid centre.
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                                .padding(.top, 12)
                                .allowsHitTesting(false)
                                .accessibilityIdentifier("shotguide.camera.crop.nativePortrait")
                        } else {
                            nativeCropPendingLabel
                        }
                    // NOTICE1030: the leveled size is read in the bottom resolution row; this top
                    // slot is only for short alerts, so no "Leveled output" pill here.
                    } else if camera.settings.mode == .photo,
                              camera.settings.photoCodec == .raw || camera.settings.livePhotoEnabled {
                        Rectangle()
                            .fill(.clear) // PRVZM1015A: retain saved-frame bounds without a yellow outline.
                            .allowsHitTesting(false)
                        // NOTICE1031: the top slot is only for short alerts, so no RAW / Live Photo pill.
                    } else if nativeCaptureCropBoundaryPending {
                        nativeCropPendingLabel
                    }
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
                        .accessibilityElement(children: .ignore)
                        .accessibilityIdentifier("shotguide.camera.single.viewport")
                        .accessibilityValue(LaunchArguments.has(.uiTestOrientation)
                            ? "displayRotation=\(Int(displayRotation))" : "")
                        .accessibilityLabel("Camera preview")
                    if let focusPoint {
                        FocusReticle()
                            .position(focusPoint)
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { location in
                    guard captureBox?.contains(location) != false else { return }
                    let sourcePoint = singlePreviewSourcePoint(
                        from: location,
                        viewport: viewport,
                        sourceSize: sourceSize,
                        rotation: displayRotation
                    )
                    guard let devicePoint = camera.previewCoordinateConverter
                        .captureDevicePoint(fromLayerPoint: sourcePoint) else { return }
                    focusPoint = location
                    camera.focusAndExpose(atDevicePoint: devicePoint)
                    focusClearTask?.cancel()
                    focusClearTask = Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1))
                        guard !Task.isCancelled else { return }
                        focusPoint = nil
                    }
                }
            }
            // FLTCRN1001: read the rendered viewport in the controls' space;
            // its safe-area/Creator canvas can differ from the outer reader.
            .onGeometryChange(for: CGRect.self) { geometry in
                let rendered = geometry.frame(in: .named(SensorPreviewMenuLayout.coordinateSpace))
                // The dimmed margins outside a saved-area guide are not part
                // of the active preview surface.
                return captureBox?.offsetBy(dx: rendered.minX, dy: rendered.minY) ?? rendered
            } action: { frame in
                singleMenuFrame = frame
            }
            .position(x: viewport.midX, y: viewport.midY)
        }
    }

    private func singlePreviewSourcePoint(
        from displayPoint: CGPoint,
        viewport: CGRect,
        sourceSize: CGSize,
        rotation: Double
    ) -> CGPoint {
        let normalizedDisplay = CGPoint(
            x: displayPoint.x / max(viewport.width, 1),
            y: displayPoint.y / max(viewport.height, 1)
        )
        let normalizedSource = CameraSourceToDisplayTransform(
            rotationDegrees: rotation,
            mirrorsHorizontally: false
        ).sourcePoint(fromDisplayPoint: normalizedDisplay)
        return CGPoint(
            x: normalizedSource.x * sourceSize.width,
            y: normalizedSource.y * sourceSize.height
        )
    }

    private func recordSinglePreviewDisplayRotation(
        _ angle: Double,
        sourceSize: CGSize,
        viewport: CGRect
    ) {
        CameraDiagnostics.shared.record("single_preview_display_rotation", fields: [
            "angle": String(angle),
            "source_size": "\(Int(sourceSize.width))x\(Int(sourceSize.height))",
            "viewport_size": "\(Int(viewport.width))x\(Int(viewport.height))",
            "physical_orientation": camera.physicalDeviceOrientation.rawValue
        ])
    }

    private func recordSingleCameraPreviewRoute(_ decision: SingleCameraPreviewRouteDecision) {
        CameraDiagnostics.shared.record("single_preview_route_decision", fields: [
            "route": decision.route.rawValue,
            "mode": camera.settings.mode.rawValue,
            "has_preview_lut": String(decision.hasPreviewLUT),
            "has_regional_lut": String(decision.hasRegionalLUT),
            "horizon_lock_enabled": String(decision.horizonLockEnabled),
            "portrait_lighting_enabled": String(decision.portraitLightingEnabled),
            "renderer_failed": String(camera.lutPreviewRendererFailed)
        ])
    }

    private func singlePreviewViewport(in proxy: GeometryProxy) -> CGRect {
        let size = proxy.size
        if camera.settings.mode == .creator && camera.settings.isSingleSensorCreator {
            // CRTOVR1005: single Creator's canvas spans the whole screen,
            // including the area behind the prompt. Use that full viewport;
            // CameraPreview's existing fill mapping crops the live image to it.
            return CGRect(origin: .zero, size: size)
        }
        let rendered = proxy.frame(in: .named(SensorPreviewMenuLayout.coordinateSpace))
        let controlsTop = singleLensStripFrame.isEmpty ? nil
            : singleLensStripFrame.minY - rendered.minY
        // TOPCLR1025: a 16:9 frame is tall enough to ride up behind the action
        // bar. Keep the image inside the band below the measured top chrome.
        let controlsBottom = singleTopBarFrame.isEmpty ? nil
            : singleTopBarFrame.maxY - rendered.minY
        return CameraSinglePreviewLayout.viewport(
            in: CGRect(origin: .zero, size: size),
            aspectRatio: activeSinglePreviewAspectRatio ?? 0.75,
            controlsTop: controlsTop,
            controlsBottom: controlsBottom
        )
    }

    @ViewBuilder
    func customPreviewLayoutMenu(close: @escaping () -> Void) -> some View {
        if previewCustomization.editing {
            Button("Done") {
                previewCustomization.finish()
                close()
            }
        } else {
            Button("Custom") {
                previewCustomization.select(customPreviewKey, custom: true)
                close()
            }
            Button("Edit Layout") {
                previewCustomization.select(customPreviewKey, custom: true)
                previewCustomization.editing = true
                close()
            }
            Button("Reset Layout") {
                previewCustomization.reset(customPreviewKey)
                close()
            }
            Button("Use Preset") {
                previewCustomization.select(customPreviewKey, custom: false)
                close()
            }
        }
    }

    func creatorOverlayMenuLimit(_ size: CGSize, promptY: Double) -> CGRect? {
        guard camera.settings.mode == .creator, !camera.settings.isSingleSensorCreator,
              creatorPromptPresentation == .overlay else { return nil }
        return CGRect(x: 0, y: 0, width: size.width,
                      height: CGFloat(promptY) * size.height)
    }

    func dualMenuFrame(_ frame: CGRect, pane: MultiCamPreviewPane) -> CGRect {
        let configuration = camera.dualPreviewConfiguration
        // FLTCRN1001: Creator fills its pane and positions the whole canvas
        // separately from the screen's controls. Convert the native local rect.
        if camera.settings.mode == .creator {
            return frame.offsetBy(dx: multiPreviewOrigin.x, dy: multiPreviewOrigin.y)
        }
        if configuration.mode == .pictureInPicture && configuration.mainPane != pane { return frame }
        let resolution = pane == .front ? camera.settings.dualFrontVideoResolution : camera.settings.dualBackVideoResolution
        let driver = pane == .front ? camera.dualFrontSensorDriver : camera.dualBackSensorDriver
        let angle = camera.dualPaneRotation(for: pane).videoRotationAngle
            ?? driver.orientationResolutionSnapshot?.previewRotationDegrees
            ?? Double(camera.videoRotationAngle)
        let portrait = Int(angle.rounded()) % 180 != 0
        let applied = camera.appliedDualVideoConfiguration
        let width = pane == .front ? applied?.frontWidth : applied?.backWidth
        let height = pane == .front ? applied?.frontHeight : applied?.backHeight
        let ratio = if let width, let height, width > 0, height > 0 {
            CGFloat(width) / CGFloat(height)
        } else {
            resolution.isAutomatic ? 16.0 / 9.0 : CGFloat(resolution.width) / CGFloat(resolution.height)
        }
        return AVMakeRect(aspectRatio: CGSize(width: portrait ? min(ratio, 1 / ratio) : max(ratio, 1 / ratio), height: 1), insideRect: frame)
    }

    func rideHUDVideoBounds(in size: CGSize) -> CGRect {
        // HUDVPT1009: the map belongs to the image, not the full-screen controls.
        let canvas = CGRect(origin: .zero, size: size)
        let image: CGRect
        if previewSurface == .dualAspect, let layout = dualAspectMenuLayout {
            image = layout.verticalFrame.union(layout.horizontalFrame)
        } else if camera.dualPreviewConfiguration.mode == .pictureInPicture {
            let pane = camera.dualPreviewConfiguration.mainPane
            image = dualHUDVideoFrames[pane]
                ?? dualMenuFrame(dualMenuFrames[pane] ?? canvas, pane: pane)
        } else {
            image = dualHUDVideoFrames.values.reduce(CGRect.null) { bounds, frame in
                bounds.union(frame)
            }
        }
        let clipped = image.intersection(canvas)
        return clipped.isNull || clipped.isEmpty ? canvas : clipped
    }

    func multiVideoOutputPixelSize(for pane: MultiCamPreviewPane) -> CGSize? {
        guard camera.appliedDualVideoConfiguration != nil else { return nil }
        let source = camera.dualPaneOutputSize(for: pane)
        guard source.width > 0, source.height > 0 else { return nil }
        let output: CGSize
        if camera.settings.horizonLockMode.isEnabled {
            let dimensions = HorizonLockGeometry.outputDimensions(
                width: Int(source.width),
                height: Int(source.height),
                maximumCorrectionDegrees: camera.settings.videoFixedCropDegrees
            )
            output = CGSize(width: dimensions.width, height: dimensions.height)
        } else {
            output = source
        }
        let angle = camera.dualPaneRotationAngle(for: pane)
        return Int(angle.rounded()) % 180 == 90
            ? CGSize(width: output.height, height: output.width) : output
    }

    private func sensorVideoOptions(for role: MultiCameraRole, pane: DualAspectPreviewPane?) -> [DualCaptureVideoOption] {
        if let pane { return camera.dualAspectVideoOptions(for: pane) }
        if camera.settings.usesMultiCamSession {
            return role == .front ? camera.availableDualFrontVideoOptions : camera.availableDualBackVideoOptions
        }
        let settings = camera.settings
        if settings.mode == .video {
            return VideoCombinationFormatPolicy.options(settings: settings, capability: camera.capability)
        }
        let deviceID = settings.lensID ?? camera.capability.activeVideoDeviceID
        // FIX26-1028 (#1, #3, #4): cinematic formats live on the virtual (auto-switching)
        // device, not on the physical lens the menu lists, and the capture side picks the
        // device from the zoom. List every cinematic format on this side instead.
        let cinematic = settings.mode == .cinematic
        guard cinematic || deviceID != nil else { return [] }
        let automaticVideo = settings.mode == .video && settings.lensID == nil
        let rates: [Double] = switch settings.mode {
        case .slowMotion: [120, 240]
        case .spatialVideo, .timeLapse: [30]
        case .cinematic: [24, 25, 30, 60]
        default: [24, 25, 30, 48, 50, 60, 120, 240]
        }
        return Array(Set(camera.capability.formats.filter {
            $0.position == settings.position
                && (cinematic ? $0.supportsCinematicVideo : (automaticVideo || $0.deviceID == deviceID))
                && $0.supportsStandardVideoColor(hdrEnabled: settings.hdrEnabled)
                && (settings.mode != .spatialVideo || $0.supportsSpatialVideo)
        }.flatMap { format in
            VideoModeSelectionPolicy.frameRateOptions(for: settings.mode, candidates: rates,
                minimum: format.minimumFrameRate, maximum: format.maximumFrameRate,
                cinematicMinimum: format.cinematicMinimumFrameRate,
                cinematicMaximum: format.cinematicMaximumFrameRate).map {
                DualCaptureVideoOption(
                    resolution: CaptureVideoResolution(width: format.width, height: format.height),
                    frameRate: $0,
                    width: format.width,
                    height: format.height
                )
            }
        }))
    }

    func sensorMenu(for role: MultiCameraRole, pane: DualAspectPreviewPane? = nil, multiPane: MultiCamPreviewPane? = nil) -> some View {
        let menuID = multiPane.map { $0.rawValue } ?? pane.map { "dualAspect.\($0.rawValue)" } ?? role.rawValue
        let photo = camera.settings.mode.isPhotoMode
        let multiPhoto = camera.settings.mode == .multiPhoto
        // UIMIN1017A: aspect applies to the single-sensor still modes only.
        let dual = camera.settings.usesMultiCamSession
        // ACTFMT1027: Video uses the same Aspect Ratio row, so 16:9 can be chosen again.
        let offersVideoAspectChoice = camera.settings.mode == .video && !dual
        let offersAspectChoice = (!multiPhoto
            && (camera.settings.mode == .photo || camera.settings.mode == .portrait))
            || offersVideoAspectChoice
        let showsRotationMenu: Bool
        switch camera.settings.mode {
        // FIX26-1028 (#12, #18): Multi Photo and Creator are fixed to Auto.
        case .video, .slowMotion, .timeLapse, .cinematic, .multiPhoto, .creator:
            showsRotationMenu = false
        default:
            showsRotationMenu = true
        }
        let sensors = previewSensorLenses(for: role, pane: pane)
        // SNSMNU1028A: the menu never reads "—"; an unlisted or missing id falls back to a listed lens.
        let selectedSensorID = SensorMenuPolicy.selectedID(
            preferred: [multiPane.map { $0 == .front ? camera.settings.dualFrontLensID : camera.settings.dualBackLensID }
                ?? selectedPreviewSensorID(for: role, pane: pane, sensors: sensors),
                        camera.capability.zoomReadback.activeLensID],
            listed: sensors.map(\.id))
        let portrait = pane.map { $0 == .vertical } ?? (Int((multiPane.map { camera.dualPaneRotationAngle(for: $0) } ?? camera.previewRotationAngle(for: role)).rounded()) % 180 != 0)
        let options = multiPane.map { $0 == .front ? camera.availableDualFrontVideoOptions : camera.availableDualBackVideoOptions } ?? sensorVideoOptions(for: role, pane: pane)
        let videoResolution = pane.map { camera.dualAspectPreviewConfiguration.resolution(for: $0) }
            ?? (dual
                ? (multiPane == .front
                    ? camera.settings.dualFrontVideoResolution
                    : camera.settings.dualBackVideoResolution)
                : camera.settings.videoResolution)
        let frameRate = pane.map { camera.dualAspectPreviewConfiguration.frameRate(for: $0) }
            ?? (dual
                ? (multiPane == .front
                    ? camera.settings.dualFrontFrameRate
                    : camera.settings.dualBackFrameRate)
                : camera.settings.frameRate)
        let photoResolution = multiPhoto ? camera.multiPhotoResolution(for: role) : camera.settings.photoResolution
        let photoResolutions = multiPhoto ? camera.supportedMultiPhotoResolutions(for: role) : camera.capability.supportedPhotoResolutions
        let captureGeometryStatus: String? = {
            if multiPhoto {
                if let size = camera.multiPhotoPreviewCaptureResolutions[role], size.width > 0, size.height > 0 {
                    let requestedSize = camera.settings.photoCodec == .raw
                        ? nil : CGSize(width: photoResolution.width, height: photoResolution.height)
                    let resized = PhotoRasterGeometry.resizedSize(source: size, requested: requestedSize)
                    if camera.settings.horizonLockMode.isEnabled, camera.settings.photoCodec != .raw {
                        guard let roll = camera.levelMonitor.gravityRollRadians, roll.isFinite else {
                            return "Output · Leveled at the shutter"
                        }
                        let output = abs(roll) > 0.5 * .pi / 180
                            ? HorizonLeveling.outputDimensions(
                                width: Int(resized.width), height: Int(resized.height), rollRadians: roll
                            ) : resized
                        return "Leveled output · \(Int(output.width)) × \(Int(output.height))"
                    }
                    return "Output · \(Int(resized.width)) × \(Int(resized.height))"
                }
                return "Output · \(photoResolution.displayLabel(portrait: portrait))"
            }
            if camera.settings.mode == .photo {
                if let size = uprightPhotoCaptureOutputSize {
                    if camera.settings.photoCodec == .raw {
                        return "RAW · \(Int(size.width)) × \(Int(size.height))"
                    }
                    if camera.settings.livePhotoEnabled {
                        return "Live Photo · \(Int(size.width)) × \(Int(size.height))"
                    }
                    return "Output · \(Int(size.width)) × \(Int(size.height))"
                }
                return "Output · Preparing"
            }
            if camera.settings.mode == .spatialPhoto {
                return "Output · Preparing"
            }
            if let multiPane {
                let label = multiPane == .front ? "Front" : "Back"
                guard let size = multiVideoOutputPixelSize(for: multiPane) else {
                    return "\(label) · Preparing"
                }
                return camera.settings.horizonLockMode.isEnabled
                    ? "\(label) leveled · \(Int(size.width)) × \(Int(size.height))"
                    : "\(label) · \(Int(size.width)) × \(Int(size.height))"
            }
            if camera.settings.mode == .spatialVideo {
                return "Output · Preparing"
            }
            if camera.settings.mode == .portrait {
                if let size = uprightPhotoCaptureOutputSize {
                    if camera.settings.horizonLockMode.isEnabled,
                       camera.settings.photoCodec != .raw,
                       !camera.settings.livePhotoEnabled {
                        return "Leveled output · \(Int(size.width)) × \(Int(size.height))"
                    }
                    return "Output · \(Int(size.width)) × \(Int(size.height))"
                }
                return "Output · Preparing"
            }
            return nil
        }()
        let combinedAppliedStatus = [
            pane.flatMap { camera.dualAspectAppliedStatus(for: $0) },
            multiPane.flatMap { camera.dualAppliedStatus(for: $0) },
            videoSensorAppliedStatus,
            captureGeometryStatus
        ].compactMap { $0 }.joined(separator: "\n")
        let resolutionGroups = Dictionary(grouping: options) { option in
            "\(max(option.resolution.width, option.resolution.height))x\(min(option.resolution.width, option.resolution.height))"
        }
        let menuVideoResolutions = resolutionGroups.values.compactMap { group in
            group.max { $0.frameRate < $1.frameRate }?.resolution
        }
        // Video's combination policy owns its minimum resolution and Action
        // exceptions. Preserve the existing 1080p floor for other video modes
        // and Multi Photo.
        // HZFIX1029: with Horizon on, every row shows the size it actually saves: photos at an
        // explicit resolution and videos are cropped for the fixed leveling angle.
        let horizonOn = camera.settings.horizonLockMode.isEnabled && !multiPhoto
        let fixedAngle = camera.settings.horizonFixedCropAngle
        let videoAuto = !photo && camera.settings.videoHorizonAutoFit
        let singlePhoto = camera.settings.mode == .photo
        // Photo rows show only the fixed size (user: no "original → cropped" arrow); video rows
        // keep the arrow so the FPS suffix still reads as the sensor format.
        func leveledLabel(_ label: String, width: Int, height: Int, degrees: Double, sizeOnly: Bool = false) -> String {
            let out = HorizonLockGeometry.outputDimensions(width: width, height: height,
                                                           maximumCorrectionDegrees: degrees)
            guard out.width > 0, out.height > 0 else { return label }
            let (w, h) = portrait ? (min(out.width, out.height), max(out.width, out.height))
                : (max(out.width, out.height), min(out.width, out.height))
            return sizeOnly ? "\(w) × \(h)" : "\(label) → \(w) × \(h)"
        }
        // LEVELMENU1030 / LEVELVID1031: the Leveling page (Auto fit and the fixed angles) exists in Photo,
        // Multi Photo and every video-type mode (Video, Creator, Cinematic, Multi Camera), because the
        // saved crop of a video depends on the same fixed angle.
        let horizonAny = camera.settings.horizonLockMode.isEnabled
        let angleRows: [SensorPreviewMenuOption] = horizonAny && (singlePhoto || multiPhoto || !photo)
            ? (multiPhoto ? [] : [SensorPreviewMenuOption(id: "horizonAngle.auto", title: "Auto fit")])
                + HorizonFixedCropAngle.allCases.map { angle in
                    .init(id: "horizonAngle.\(angle.rawValue)",
                          title: angle.title)
                }
            : []
        let resolutions: [SensorPreviewMenuOption] = (photo
            ? photoResolutions
                .filter { !multiPhoto || $0.atLeastHD1080 }
                .map { resolution in
                    // MORE1026A: photo and portrait fold the intermediate rasters
                    // (and 24MP on the back sensor) behind "More…"; Multi Photo
                    // keeps the size rule only.
                    let group: SensorPreviewMenuOption.Group = resolution.belongsBehindMoreResolutionPage(
                        mode: camera.settings.mode,
                        position: camera.settings.position
                    ) ? .low : .standard
                    let label = resolution.displayLabel(portrait: portrait)
                    return .init(
                        id: resolution.rawValue,
                        title: horizonAny && (singlePhoto || multiPhoto)
                            ? leveledLabel(label, width: resolution.width, height: resolution.height,
                                           degrees: Double(fixedAngle.rawValue), sizeOnly: true)
                            : label,
                        group: group
                    )
                }
            : CaptureVideoResolution.sortedUnique(menuVideoResolutions)
                .filter { camera.settings.mode == .video || $0.atLeastHD1080 }
                .map { resolution in
                let maximumFPS = options.filter { max($0.resolution.width, $0.resolution.height) == max(resolution.width, resolution.height) && min($0.resolution.width, $0.resolution.height) == min(resolution.width, resolution.height) }.map(\.frameRate).max() ?? 0
                let label = horizonAny
                    ? leveledLabel(resolution.displayLabel(portrait: portrait), width: resolution.width,
                                   height: resolution.height, degrees: camera.settings.videoFixedCropDegrees, sizeOnly: true)
                    : resolution.displayLabel(portrait: portrait)
                return .init(
                    id: resolution.rawValue,
                    title: "\(label) · Up to \(Int(maximumFPS)) FPS",
                    // FIX26-1028 (#5, #7): the video More page is an explicit list per side.
                    group: resolution.belongsBehindMoreResolutionPage(
                        position: multiPane == .front ? .front : camera.settings.position
                    ) ? .low : .standard
                )
            })
        // FIX26-1028: the sensor advertises both orientations of a raster, so the front photo list
        // showed "1080 × 1920" and "2160 × 3840" twice. One entry per label, keeping the selected one.
        var seenResolutionTitles = Set<String>()
        let selectedResolutionKey = photo ? photoResolution.rawValue : nil
        let uniqueResolutions = resolutions
            .sorted { ($0.id == selectedResolutionKey ? 0 : 1) < ($1.id == selectedResolutionKey ? 0 : 1) }
            .filter { seenResolutionTitles.insert($0.title).inserted }
        let orderedResolutions = resolutions.filter { option in uniqueResolutions.contains { $0.id == option.id } }
        return SensorPreviewMenuView(
            sensorID: menuID,
            sensorOptions: sensors.map { .init(id: $0.id, title: sensorTitle($0)) },
            selectedSensorID: selectedSensorID,
            resolutionOptions: orderedResolutions,
            selectedResolutionID: photo ? photoResolution.rawValue : (menuVideoResolutions.first { max($0.width, $0.height) == max(videoResolution.width, videoResolution.height) && min($0.width, $0.height) == min(videoResolution.width, videoResolution.height) }
                ?? menuVideoResolutions.max { Int64($0.width) * Int64($0.height) < Int64($1.width) * Int64($1.height) }
                ?? videoResolution).rawValue,
            frameRateOptions: Array(Set(options.filter { camera.settings.mode == .video || videoResolution.isAutomatic || VideoModeSelectionPolicy.sameRaster($0.width, $0.height, as: videoResolution.width, videoResolution.height) }.map(\.frameRate))).sorted().map {
                .init(id: String($0), title: "\(Int($0)) FPS")
            },
            selectedFrameRateID: String(frameRate),
            rotationOptions: CameraSensorRotation.allCases.map { .init(id: $0.rawValue, title: $0.title) },
            selectedRotationID: (multiPane.map { camera.dualPaneRotation(for: $0) } ?? pane.map { camera.dualAspectPaneRotation(for: $0) } ?? camera.sensorRotation(for: role)).rawValue,
            appliedStatus: combinedAppliedStatus.isEmpty ? nil : combinedAppliedStatus,
            showsFrameRate: !photo,
            showsRotation: showsRotationMenu,
            onSensorSelected: { id in
                guard let lens = sensors.first(where: { $0.id == id }) else { return }
                if let pane {
                    camera.setDualAspectLens(lens.id, pane: pane)
                } else if multiPhoto, let targetRole = multiPhotoRole(for: lens) {
                    var order = multiPhotoRoleOrder.filter(camera.multiPhotoRoles.contains)
                    order.append(contentsOf: camera.multiPhotoRoles.filter { !order.contains($0) })
                    guard let sourceIndex = order.firstIndex(of: role),
                          let targetIndex = order.firstIndex(of: targetRole) else { return }
                    order.swapAt(sourceIndex, targetIndex)
                    multiPhotoRoleOrder = order
                    // MPSWAP1028: in a custom layout the slots are stored per sensor; trade them
                    // so the chosen sensor appears in this slot and the old one moves away.
                    previewCustomization.swapPanes(role.rawValue, targetRole.rawValue, key: "photo")
                    camera.preferMultiPhotoCaptureRole(targetRole)
                } else if dual {
                    camera.setDualSensor(lens.id, pane: multiPane ?? .back)
                } else {
                    var updated = camera.settings
                    updated.position = lens.position
                    updated.lensID = lens.id
                    // SNSMNU1028A: every mode lands on the lens's own strip number (0.5, 1, 4),
                    // so the zoom strip and the readback name the lens the menu shows.
                    updated.zoomFactor = LensStripPolicy.zoom(forLens: lens.lensStripLens)
                    camera.applySettings(updated)
                }
            },
            onResolutionSelected: { id in
                // PHG1208A01: the menu's own resolution id (e.g. `uhd4k`, `megapixels24`).
                ProductUsage.feature("quality", "resolution_change",
                                     ["value_bucket": id, "mode": camera.settings.mode.rawValue])
                if photo, id == "automatic" {
                    var updated = camera.settings
                    updated.photoResolutionAutomatic = true
                    camera.applySettings(updated)
                    return
                }
                if photo {
                    guard let resolution = CapturePhotoResolution(rawValue: id) else { return }
                    if multiPhoto { camera.setMultiPhotoResolution(resolution, for: role) }
                    else {
                        var updated = camera.settings
                        updated.photoResolution = resolution
                        updated.photoResolutionAutomatic = false
                        camera.applySettings(updated)
                    }
                } else {
                    guard let resolution = CaptureVideoResolution(rawValue: id) else { return }
                    if let pane { camera.setDualAspectResolution(resolution, pane: pane) }
                    else {
                        var updated = camera.settings
                        let selectedRate = preferredSensorVideoFrameRate(
                            selectedResolution: resolution,
                            currentResolution: videoResolution,
                            currentFrameRate: frameRate,
                            options: options
                        )
                        if dual && multiPane == .front {
                            updated.dualFrontVideoResolution = resolution
                            updated.dualFrontFrameRate = selectedRate
                        } else if dual {
                            updated.dualBackVideoResolution = resolution
                            updated.dualBackFrameRate = selectedRate
                        } else {
                            updated.videoResolution = resolution
                            updated.frameRate = selectedRate
                        }
                        if dual {
                            updated.videoPerformancePolicy = .resolutionAndFrameRatePriority
                        }
                        camera.applySettings(updated, retryMultiCamFormat: dual)
                    }
                }
            },
            onFrameRateSelected: { id in
                guard let rate = Double(id) else { return }
                ProductUsage.feature("quality", "fps_change",
                                     ["value_bucket": "\(Int(rate.rounded()))", "mode": camera.settings.mode.rawValue])   // PHG1208A01
                if let pane { camera.setDualAspectFrameRate(rate, pane: pane) }
                else {
                    var updated = camera.settings
                    if dual && multiPane == .front { updated.dualFrontFrameRate = rate }
                    else if dual { updated.dualBackFrameRate = rate }
                    else {
                        updated.frameRate = rate
                        if updated.mode == .video,
                           rate == 240 || !options.contains(where: {
                               $0.frameRate == rate && VideoModeSelectionPolicy.sameRaster(
                                   $0.width, $0.height,
                                   as: updated.videoResolution.width, updated.videoResolution.height
                               )
                           }),
                           let maximum = options.filter({ $0.frameRate == rate }).max(by: {
                               Int64($0.width) * Int64($0.height) < Int64($1.width) * Int64($1.height)
                           }) {
                            updated.videoResolution = maximum.resolution
                        }
                    }
                    if dual {
                        updated.videoPerformancePolicy = .resolutionAndFrameRatePriority
                    }
                    camera.applySettings(updated, retryMultiCamFormat: dual)
                }
            },
            onRotationSelected: { id in
                guard let rotation = CameraSensorRotation(rawValue: id) else { return }
                if let multiPane { camera.setDualPaneRotation(rotation, pane: multiPane) }
                else if let pane { camera.setDualAspectPaneRotation(rotation, pane: pane) }
                else { camera.setSensorRotation(rotation, for: role) }
            },
            sourceFraming: pane != nil && camera.dualAspectPreviewConfiguration.lensConfiguration.sourcePolicy == .sharedSensorCrop ? camera.dualAspectPreviewConfiguration.sourceFraming : nil,
            onSourceFramingSelected: { value in
                var configuration = camera.dualAspectPreviewConfiguration
                configuration.sourceFraming = value
                camera.updateDualAspectPreviewConfiguration(configuration)
            },
            captureFraming: camera.settings.mode == .video ? camera.settings.videoCaptureFraming : nil,
            onCaptureFramingSelected: { value in
                camera.setVideoCaptureFraming(value)
            },
            // INTERVAL1031: interval capture lives in Photo only (a still every N seconds).
            // INTERVAL1031: Video makes a time-lapse movie from the interval; Photo takes a still every
            // N seconds. Each keeps its own interval.
            interval: camera.settings.mode == .photo ? camera.settings.photoIntervalSeconds
                : ((camera.settings.mode == .video || camera.settings.mode == .timeLapse) ? camera.settings.timeLapseIntervalSeconds : nil),
            onIntervalSelected: { interval in
                var updated = camera.settings
                if updated.mode == .photo {
                    updated.photoIntervalChoice = interval > 0 ? interval : nil
                } else {
                    updated.timeLapseIntervalSeconds = interval
                }
                camera.applySettings(updated)
            },
            // UIMIN1017A: the still aspect is selectable again, and the value now
            // survives a relaunch. Multi-photo composes per sensor and pano/spatial
            // stitch their own frame, so the row only appears where it applies.
            aspectOptions: offersAspectChoice
                ? (camera.settings.horizonLockMode.isEnabled
                    ? [CameraAspectRatio.fourByThree, .oneByOne]
                    : offersVideoAspectChoice ? [.sixteenByNine, .fourByThree] : CameraAspectRatio.allCases)
                    .map { .init(id: $0.rawValue, title: $0.rawValue) }
                : [],
            selectedAspectID: offersAspectChoice
                ? (offersVideoAspectChoice ? camera.settings.aspectRatio : camera.settings.photoAspectRatio).rawValue
                : nil,
            onAspectSelected: { id in
                guard let ratio = CameraAspectRatio(rawValue: id) else { return }
                if offersVideoAspectChoice {
                    camera.setVideoAspectRatio(ratio)
                    return
                }
                var updated = camera.settings
                updated.photoAspectRatio = ratio
                camera.applySettings(updated)
            },
            levelingOptions: angleRows,
            selectedLevelingID: (videoAuto || (singlePhoto && camera.settings.photoResolutionAutomatic)) ? "horizonAngle.auto" : "horizonAngle.\(fixedAngle.rawValue)",
            onLevelingSelected: { id in
                var updated = camera.settings
                if id == "horizonAngle.auto" {
                    if singlePhoto { updated.photoResolutionAutomatic = true } else { updated.videoHorizonAutoFit = true }
                    camera.applySettings(updated)
                    return
                }
                guard let angle = Int(id.dropFirst("horizonAngle.".count)).flatMap(HorizonFixedCropAngle.init(rawValue:)) else { return }
                updated.horizonFixedCropAngle = angle
                if singlePhoto { updated.photoResolutionAutomatic = false } else if !photo { updated.videoHorizonAutoFit = false }
                camera.applySettings(updated)
            },
            levelViewOptions: horizonAny
                ? [SensorPreviewMenuOption(id: "full", title: "Full frame + crop"),
                   SensorPreviewMenuOption(id: "cropped", title: "Cropped view")]
                : [],
            selectedLevelViewID: horizonLevelViewCropped ? "cropped" : "full",
            onLevelViewSelected: { id in horizonLevelViewCropped = id == "cropped" },
            mirrorOptions: multiPane == nil && pane == nil && !camera.settings.usesMultiCamSession
                && camera.settings.position == .front
                ? [SensorPreviewMenuOption(id: "on", title: "On"), SensorPreviewMenuOption(id: "off", title: "Off")]
                : [],
            selectedMirrorID: camera.settings.mirrorFrontCamera ? "on" : "off",
            onMirrorSelected: { id in
                var updated = camera.settings
                updated.mirrorFrontCamera = id == "on"
                camera.applySettings(updated)
            },
            distortionCorrection: sensors.first(where: { $0.id == selectedSensorID })?.kind == .ultraWide
                && camera.settings.position == .back ? camera.settings.ultraWideDistortionCorrectionEnabled : nil,
            onDistortionCorrectionChanged: { enabled in
                var updated = camera.settings
                updated.ultraWideDistortionCorrectionEnabled = enabled
                camera.applySettings(updated)
            },
            isPresented: Binding(
                get: { presentedSensorMenuID == menuID },
                set: { presentedSensorMenuID = $0 ? menuID : nil }
            ),
            page: Binding(
                get: { sensorMenuPages[menuID] ?? .root },
                set: { sensorMenuPages[menuID] = $0 }
            )
        )
        .disabled(camera.isRecording || camera.isBusy)
    }

    private func previewSensorLenses(
        for role: MultiCameraRole,
        pane: DualAspectPreviewPane?
    ) -> [CameraLens] {
        if pane != nil || camera.settings.usesMultiCamSession || camera.settings.isSingleSensorCreator {
            let physical = camera.capability.lenses.filter { !$0.isVirtualDevice }
            // FIX26-1028: a multi-camera pane keeps its own camera position, so list only
            // lenses on the same side as that pane's current role.
            if pane == nil, camera.settings.usesMultiCamSession, !camera.settings.isSingleSensorCreator {
                let side: CameraLensPosition = role == .front ? .front : .back
                let sameSide = physical.filter { $0.position == side }
                if !sameSide.isEmpty { return sameSide }
            }
            return physical
        }
        if camera.settings.mode == .multiPhoto {
            let lenses = camera.capability.lenses.filter { !$0.isVirtualDevice }
            return camera.multiPhotoRoles.compactMap { sensorRole in
                lenses.first { multiPhotoRole(for: $0) == sensorRole }
            }
        }
        if camera.settings.usesMultiCamSession, role == .front {
            let front = camera.capability.lenses.filter {
                $0.position == .front && !$0.isVirtualDevice
            }
            return [front.first(where: { $0.kind == .wide }) ?? front.first].compactMap { $0 }
        }
        // Exclude "Auto ..." virtual devices (auto lens-switching) from the
        // sensor picker in single modes too — only physical lenses are listed.
        let lenses = camera.availableLenses.filter { !$0.isVirtualDevice }
        // FIX26-1028: front Portrait runs on TrueDepth (built on the front wide lens) only.
        if camera.settings.mode == .portrait, camera.settings.position == .front {
            let wide = lenses.filter { $0.position == .front && $0.kind == .wide }
            if !wide.isEmpty { return wide }
        }
        // SNSMNU1028A: Cinematic lists only lenses with cinematic formats, on both sides
        // (iPhone 18 Pro Max: back 1x Wide, front Ultra Wide). The others could never record it.
        if camera.settings.mode == .cinematic {
            let ids = SensorMenuPolicy.cinematicLensIDs(lenses.map(\.id), cinematicCapable: cinematicCapableLensIDs)
            return lenses.filter { ids.contains($0.id) }
        }
        return lenses
    }

    private func selectedPreviewSensorID(
        for role: MultiCameraRole,
        pane: DualAspectPreviewPane?,
        sensors: [CameraLens]
    ) -> String? {
        if let pane {
            return pane == .vertical
                ? camera.dualAspectPreviewConfiguration.lensConfiguration.verticalLensID
                : camera.dualAspectPreviewConfiguration.lensConfiguration.horizontalLensID
        }
        if camera.settings.mode == .multiPhoto {
            return sensors.first(where: { multiPhotoRole(for: $0) == role })?.id
        }
        if camera.settings.usesMultiCamSession {
            return role == .front ? sensors.first?.id : camera.settings.dualBackLensID
        }
        if let selected = VideoCombinationFormatPolicy.selectedPhysicalSensorID(
            settings: camera.settings, capability: camera.capability
        ) { return selected }
        // FIX26-1028 (#21): portrait on the front runs on the virtual TrueDepth device, which
        // the menu never lists; show the front wide lens it is built on.
        if camera.settings.mode == .portrait, camera.settings.position == .front {
            return (sensors.first { $0.kind == .wide } ?? sensors.first)?.id
        }
        return nil
    }

    func multiPhotoRole(for lens: CameraLens) -> MultiCameraRole? {
        guard lens.position == .back else { return nil }
        return switch lens.kind {
        case .ultraWide: .backUltraWide
        case .wide: .backWide
        case .telephoto: .backTelephoto
        default: nil
        }
    }

    private func sensorTitle(_ lens: CameraLens) -> String {
        let kind = switch lens.kind {
        case .wide: "Wide"
        case .ultraWide: "Ultra Wide"
        case .telephoto: "Telephoto"
        case .trueDepth: "TrueDepth"
        case .dual: "Dual Camera"
        case .dualWide: "Dual Wide"
        case .triple: "Back Cameras"
        case .unknown: "Camera"
        }
        if lens.position == .front { return "Front \(kind)" }
        if lens.isVirtualDevice { return "Auto \(kind)" }
        return "\(lens.title) \(kind)"
    }

    @ViewBuilder
    var settingsPanelOverlay: some View {
        if showingCreatorSettings || showingLUTPicker {
            ZStack {
                Color.black.opacity(0.42)
                    .ignoresSafeArea()
                    .onTapGesture { closeSettingsPanels() }

                Group {
                    if showingCreatorSettings {
                        CreatorTeleprompterSettingsView(
                            script: $creatorScript,
                            fontSize: $creatorFontSize,
                            secondsPerCharacter: $creatorSecondsPerCharacter,
                            followsVoice: $creatorFollowsVoice,
                            opacity: $creatorOpacity,
                            presentation: creatorPromptPresentation,
                            dimming: creatorPromptDimmingBinding,
                            isRecording: camera.isRecording || camera.countdown != nil,
                            onDone: closeSettingsPanels
                        )
                    } else if showingLUTPicker {
                        VStack(spacing: 0) {
                            CameraLUTPickerView(
                                items: camera.availableLUTs,
                                selectedIdentifier: Binding(
                                    get: { camera.editingLUTIdentifier },
                                    set: { camera.selectEditingLUT($0) }
                                ),
                                intensity: Binding(
                                    get: { camera.editingLUTIntensity },
                                    set: { camera.setEditingLUTIntensity($0) }
                                ),
                                sensorRAWSelected: camera.sensorRAWCaptureSelected,
                                sensorRAWAvailable: camera.sensorRAWCaptureAvailable,
                                isRecording: camera.isRecording,
                                onSelectSensorRAW: camera.selectSensorRAW,
                                onImport: camera.importLUT,
                                onDone: closeSettingsPanels,
                                isUsable: camera.lookAppliesInCurrentMode,   // VIDLIVE1112
                                isVideoCapable: camera.lookWorksInVideo,   // VIDSTYLE1112
                                // GLOW1114: the one Light entry; its panel is a page of the picker.
                                lightEntry: CameraLightPickerEntry(
                                    mode: camera.photoLightEffect.mode,
                                    cinemaOn: !camera.photoCinema.isEmpty,   // CINEMA1122
                                    available: camera.lightEffectAvailable,
                                    isOpen: Binding(get: { camera.isLightPanelOpen },
                                                    set: { camera.setLightPanelOpen($0) }),
                                    panel: CameraLightEffectPanel(camera: camera, onDone: closeSettingsPanels)
                                )
                            )
                        }
                    }
                }
                .frame(maxWidth: 620, maxHeight: 720)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .padding(20)
            }
            .zIndex(30)
            .accessibilityIdentifier("shotguide.camera.settingsPanel")
        }
    }

    func closeSettingsPanels() {
        showingCreatorSettings = false
        showingLUTPicker = false
    }

    @ViewBuilder
    func audioWaveformOverlay(
        safeTop: CGFloat,
        safeLeading: CGFloat,
        isCreatorPromptEditing: Bool
    ) -> some View {
        let mode = camera.settings.mode
        let orientation = camera.cameraOrientationState.interfaceOrientation
        if supportsAudioWaveform, !isCreatorPromptEditing {
            adjustableAudioWaveformOverlay(
                mode: mode,
                orientation: orientation,
                safeTop: safeTop,
                safeLeading: safeLeading
            )
        }
    }

    // DPTMON1030: with the monitor on but a lens that cannot reach the LiDAR sensor (ultra wide,
    // telephoto), say so in place instead of silently showing nothing.
    @ViewBuilder
    func depthMonitorUnavailableLayer(isCreatorPromptEditing: Bool) -> some View {
        if camera.settings.depthMonitorEnabled,
           camera.settings.position == .back,
           camera.capability.hasRearLiDARDepthDevice,
           !camera.capability.hasDepthMonitorDevice(
               at: camera.settings.position, lensID: camera.settings.lensID,
               zoomFactor: camera.settings.zoomFactor),
           !camera.settings.usesMultiCamSession, !isCreatorPromptEditing,
           camera.settings.mode != .cinematic {
            Color.clear.frame(width: 0, height: 0)
                .onChange(of: "\(camera.settings.lensID ?? "auto")-\(Int((camera.settings.zoomFactor * 10).rounded()))",
                          initial: true) { _, _ in
                    camera.publishDiagnosticsStatus("LiDAR depth works at 1x only")
                }
            .zIndex(6)
        }
    }

    // SCOPES1030: histogram, waveform, RGB parade and vectorscope are separate widgets that drag,
    // pinch and overlap like the depth monitor; the last one touched is on top.
    @ViewBuilder
    func analysisScopesLayer(isCreatorPromptEditing: Bool) -> some View {
        if !camera.settings.usesMultiCamSession,
           camera.settings.mode != .dualAspect,
           camera.settings.mode != .multiPhoto,
           !isCreatorPromptEditing {
            let kinds = analysisScopeKinds
            if !kinds.isEmpty {
                AnalysisScopeWidgets(kinds: kinds, rotationDegrees: cameraContentRotationDegrees).zIndex(6)
            }
        }
    }

    /// NOTICE1030: say once, in the shared top pill, what the leveling crop will do to the photo size.
    @ViewBuilder
    var levelingResolutionNoticeLayer: some View {
        if camera.settings.mode == .photo, camera.settings.horizonLockMode.isEnabled,
           camera.settings.photoCodec != .raw, !camera.settings.livePhotoEnabled {
            Color.clear.frame(width: 0, height: 0)
                .onChange(of: camera.settings.photoResolutionAutomatic, initial: true) { _, automatic in
                    if automatic {
                        camera.publishDiagnosticsStatus("Auto: resolution changes with tilt")
                    } else if let size = uprightPhotoCaptureOutputSize {
                        camera.publishDiagnosticsStatus(
                            "Fixed: every photo is \(Int(size.width)) × \(Int(size.height))")
                    }
                }
        }
    }

    /// NOTICE1031: RAW is saved as the sensor delivered it, so Horizon Lock cannot level it.
    @ViewBuilder
    var rawLevelingNoticeLayer: some View {
        if camera.settings.mode == .photo, camera.settings.photoCodec == .raw,
           camera.settings.horizonLockMode.isEnabled {
            Color.clear.frame(width: 0, height: 0)
                .onAppear { camera.publishDiagnosticsStatus("RAW is saved unleveled. Horizon Lock does not apply.") }
        }
    }

    func depthMonitorDragGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                guard size.width > 0, size.height > 0 else { return }
                if depthMonitorDragOrigin == nil {
                    depthMonitorDragOrigin = CGPoint(x: depthMonitorNormalizedX, y: depthMonitorNormalizedY)
                }
                guard let origin = depthMonitorDragOrigin else { return }
                // WGSNAP1031: weak magnet onto the layout grid.
                let center = FloatingWidgetSnap.snappedCenter(
                    CGPoint(x: origin.x * size.width + value.translation.width,
                            y: origin.y * size.height + value.translation.height),
                    size: depthMonitorSize, in: size)
                depthMonitorNormalizedX = min(max(center.x / size.width, 0.08), 0.92)
                depthMonitorNormalizedY = min(max(center.y / size.height, 0.08), 0.92)
            }
            .onEnded { _ in depthMonitorDragOrigin = nil }
    }
}
