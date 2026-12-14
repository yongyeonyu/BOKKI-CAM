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
    func depthMonitorMagnificationGesture() -> some Gesture {
        MagnificationGesture()
            .onChanged { value in
                if depthMonitorScaleOrigin == nil { depthMonitorScaleOrigin = depthMonitorScale }
                guard let origin = depthMonitorScaleOrigin else { return }
                depthMonitorScale = min(max(origin * Double(value), 0.7), 3.0)
            }
            .onEnded { _ in depthMonitorScaleOrigin = nil }
    }

    func adjustableAudioWaveformOverlay(
        mode: CameraMode,
        orientation: CameraInterfaceOrientation,
        safeTop: CGFloat,
        safeLeading: CGFloat
    ) -> some View {
        LiveAudioWaveformOverlay(
            camera: camera,
            isGlobalEditing: isWaveformEditing,
            minimumTop: mode == .dualAspect ? safeTop + 220 : 0,
            safeTop: safeTop,
            safeLeading: safeLeading,
            orientation: orientation,
            rotationDegrees: cameraContentRotationDegrees
        )
        // MICLAND1101: held sideways, the mic set lives in an upright landscape canvas like the HUD.
        .modifier(CameraLandscapeOverlayModifier(bounds: { CGRect(origin: .zero, size: $0) },
                                                 rotationDegrees: cameraContentRotationDegrees))
    }

    func recordCameraViewport(_ proxy: GeometryProxy, reason: String) {
        let fullSize = CGSize(width: proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing,
                              height: proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom)
        if cameraSurfaceSize != fullSize { cameraSurfaceSize = fullSize }
        recordCameraScreenEvent("camera_ui_viewport_snapshot", fields: [
            "reason": reason,
            "width": String(format: "%.1f", proxy.size.width),
            "height": String(format: "%.1f", proxy.size.height),
            "safe_top": String(format: "%.1f", proxy.safeAreaInsets.top),
            "safe_leading": String(format: "%.1f", proxy.safeAreaInsets.leading),
            "safe_bottom": String(format: "%.1f", proxy.safeAreaInsets.bottom),
            "safe_trailing": String(format: "%.1f", proxy.safeAreaInsets.trailing),
            "layout": proxy.size.height >= proxy.size.width ? "portrait" : "landscape",
            "video_rotation": String(format: "%.1f", camera.videoRotationAngle),
            "interface_orientation": String(camera.cameraOrientationState.interfaceOrientation.rawValue)
        ])
    }

    func updateKeyboardHeight(from notification: Notification) {
        guard let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else {
            return
        }
        let window = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.windows.first(where: \.isKeyWindow) }
            .first
        let bottom = window?.bounds.maxY ?? frame.maxY
        keyboardVisibleTop = frame.minY
        keyboardHeight = max(0, bottom - frame.minY)
        if keyboardHeight <= 0 {
            creatorPromptEditing = false
            creatorEditorFocused = false
            controlsExpanded = false
        }
    }

    func restoreMultiPhotoRoleOrder() {
        let allowed = MultiPhotoProductionResultPolicy.allowedRoles
        let saved = UserDefaults.standard.stringArray(forKey: "camera.multiPhoto.roleOrder")?
            .compactMap(MultiCameraRole.init(rawValue:)) ?? []
        var restored: [MultiCameraRole] = []
        for role in saved + allowed where allowed.contains(role) && !restored.contains(role) { restored.append(role) }
        multiPhotoRoleOrder = restored
        camera.preferMultiPhotoCaptureRole(restored.first)
    }

    func handleCameraAppear() {
        previewCustomization.reload()
        restoreMultiPhotoRoleOrder()

        uiScreenInstanceID = UUID()
        recordCameraScreenEvent("camera_ui_screen_appeared")
        ProductUsage.screen(.camera)   // PHG1208A01
        reconcileOverlayGridSelection()
        if let slot = Self.overlayPhotoFixtureSlot(arguments: ProcessInfo.processInfo.arguments) {
            var updated = camera.settings
            updated.overlayGridSlot = slot
            camera.applySettings(updated)
        }
        refreshActiveOverlayPhoto()
        camera.updateRideHUDMapOrientation(rideHUDLayout.mapOrientation)
        camera.start()
        camera.startSessionChurnStressIfRequested()
        if !LaunchArguments.has(.uiTestPerformanceManualStart) {
            camera.startPerformanceProbeIfRequested()
        }
    }

    func handleCameraDisappear() {
        overlayGridPhotoImportTask?.cancel()
        saveRideHUDLayout()
        recordCameraScreenEvent("camera_ui_screen_disappeared")
        camera.stop()
    }

    func cameraControlsSurface(isPortrait: Bool, canvasSize: CGSize,
                               topChromePlacement: CameraTopChromePlacement,
                               bottomControlsLift: CGFloat) -> some View {
        CameraControlsView(
            mode: modeBinding,
            settings: settingsBinding,
            isRecording: recordingBinding,
            isRecordingPaused: recordingPausedBinding,
            isExpanded: $controlsExpanded,
            capability: camera.capability,
            apertureReadbackSource: camera.apertureReadbackSource,
            apertureReadbackGraph: camera.activeCaptureGraph,
            availableModes: camera.availableModes,
            availableLenses: camera.availableLenses,
            dualVideoOptions: camera.availableDualVideoOptions,
            dualFrontVideoOptions: camera.availableDualFrontVideoOptions,
            dualBackVideoOptions: camera.availableDualBackVideoOptions,
            appliedDualVideoConfiguration: camera.appliedDualVideoConfiguration,
            outputIsPortrait: camera.settings.mode == .video
                ? !(camera.horizonLockActivationOrientation ?? camera.cameraOrientationState.interfaceOrientation).isLandscape
                : isPortrait,
            layoutSize: canvasSize,
            topChromePlacement: topChromePlacement,
            bottomControlsLift: bottomControlsLift,
            contentRotationDegrees: cameraContentRotationDegrees,
            recentThumbnail: camera.recentThumbnail.map(Image.init(uiImage:)),
            recentResult: camera.recentResult,
            // The shutter stays live during interval photos so it can stop them.
            isCaptureDisabled: !camera.isPhotoIntervalRunning && (camera.accessState != .ready
                || CaptureInterruptionPolicy.disablesShutter(isInterrupted: camera.isSessionInterrupted, isRecording: camera.isRecording)
                || camera.activeCaptureGraph == .none
                || (camera.isBusy && !camera.acceptsRecordingControl)
                || camera.isModeTransitioning
                || (camera.settings.mode == .dualAspect
                && !camera.dualAspectLensCaptureEnabled)
                || (camera.settings.mode == .multiPhoto
                    && !camera.multiPhotoCaptureEnabled)),
            isPhotoIntervalRunning: camera.isPhotoIntervalRunning,
            photoIntervalStartedUptime: camera.photoIntervalStartedUptime,
            recordingControlPhase: camera.recordingControlPhase,
            recordingRestartQueued: camera.recordingRestartQueued,
            isCaptureReady: camera.accessState == .ready,
            isModeTransitioning: camera.isModeTransitioning,
            sensorRAWAvailable: camera.sensorRAWCaptureAvailable,
            onSelectSensorRAW: camera.selectSensorRAW,
            resourceHealth: camera.resourceHealth,
            configuredOverlayGridSlots: overlayGridLibrary.configuredSlots,
            configuredOverlayPhotoSlots: overlayGridPhotoLibrary.configuredSlots,
            multiPhotoCompositionFOV: camera.multiPhotoCompositionFOV,
            modeSwitchOnly: isRideHUDEditing || previewCustomization.editing,
            onCapture: camera.capture,
            onFlipCamera: camera.flipCamera,
            onRecentCapture: openPhotoLibrary,
            onPauseRecording: camera.toggleRecordingPause,
            onPhotoDuringRecording: camera.capturePhotoDuringRecording,
            // REL104A15 (user decision 11/28): Photo mode shutter long-press triggers burst instead of Quick Take.
            onQuickTake: { camera.captureBurst() },
            onCalibrate: {
                controlsExpanded = false
                closeSettingsPanels()
                // CALIBMODE1101 (user: iPhone 11 in Video never read the Checker QR): the QR is only
                // read in Photo mode, so the card brings the camera there.
                if camera.settings.mode != .photo, !camera.isRecording { camera.setMode(.photo) }
                showingCalibration = true
            },
            onLUT: { showingLUTPicker = true },
            // LUTGRAY1031b: Cinematic applies the LUT per region (person / background) and Photo/Video
            // whole-frame, so the icon follows whichever LUT the current mode actually uses.
            lutIsActive: camera.activePreviewLUT != nil || camera.activeRegionalLUT?.hasEffect == true,
            lutIconColors: camera.lutIconSwatches?.map { Color(red: $0.red, green: $0.green, blue: $0.blue) },
            lutIconFlag: camera.lutIconFlag,
            showsLUTButton: camera.settings.effectiveVideoStabilizationIntent != .action,
            processingOptions: Bindable(camera).processingOptions,
            onEdit: { isWaveformEditing.toggle() },
            onResourceStatus: { showingResourceStatus = true },
            onOverlayGridSlot: { selectOverlayGridSlot($0) },
            onOverlayGridPhotoSelected: importOverlayGridPhoto,
            onOverlayGridPhotoRemoved: removeOverlayGridPhoto,
            onOverlaySlotToggle: toggleOverlaySlot,
            onOverlayGridLayerToggle: toggleOverlayGridLayer,
            onOverlayPhotoLayerToggle: toggleOverlayPhotoLayer,
            orientationLock: camera.orientationLock,
            gridMenu: gridMenu,
            videoCaptureCropSize: videoCaptureCropSize,
            photoCaptureCropSize: uprightPhotoCaptureOutputSize,
            photoOutputPercent: photoLevelingPercent,
            multiVideoCapturePixelSizes: [
                .front: multiVideoOutputPixelSize(for: .front) ?? .zero,
                .back: multiVideoOutputPixelSize(for: .back) ?? .zero
            ],
            onLensStripFrameChanged: { frame in
                guard singleLensStripFrame != frame else { return }
                singleLensStripFrame = frame
            },
            onTopBarFrameChanged: { frame in
                guard singleTopBarFrame != frame else { return }
                singleTopBarFrame = frame
            },
            hidesLensStrip: editingOverlayGridSlot != nil
        )
        .frame(width: canvasSize.width, height: canvasSize.height, alignment: .topLeading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// WGSNAP1031: the stored offset plus the live drag, clamped as before and pulled weakly onto
    /// the layout grid by the widget's own frame.
    func subWidgetOffset(translation: CGSize) -> CGSize {
        // IPADMAC1206: the camera screen's own size, not the main screen's (an iPad or Mac window can differ).
        let bounds = cameraSurfaceSize
        let stored = storedSubWidgetOffset
        var offset = CGSize(width: stored.width + translation.width, height: stored.height + translation.height)
        guard bounds.width > 0, bounds.height > 0 else { return offset }
        if translation != .zero, !subWidgetBaseFrame.isEmpty {
            offset = FloatingWidgetSnap.snappedTranslation(offset, frame: subWidgetBaseFrame,
                                                           in: CGRect(origin: .zero, size: bounds))
        }
        return CGSize(width: min(max(offset.width, -bounds.width / 2), bounds.width / 2),
                      height: min(max(offset.height, -40), bounds.height * 0.7))
    }

    /// The sub widget's frame at zero offset; it is measured where the offset is already applied.
    func recordSubWidgetFrame(_ frame: CGRect) {
        let base = frame.offsetBy(dx: -subWidgetOffset.width, dy: -subWidgetOffset.height)
        if base != subWidgetBaseFrame { subWidgetBaseFrame = base }
    }

    func updateSceneInterfaceOrientation(_ orientation: UIInterfaceOrientation) {
        let mapped: CameraInterfaceOrientation
        switch orientation {
        case .portrait: mapped = .portrait
        case .portraitUpsideDown: mapped = .portraitUpsideDown
        case .landscapeLeft: mapped = .landscapeLeft
        case .landscapeRight: mapped = .landscapeRight
        default: return
        }
        guard mapped != sceneInterfaceOrientation else { return }
        DispatchQueue.main.async {
            sceneInterfaceOrientation = mapped
        }
    }

    func handleCameraModeChange(_ oldMode: CameraMode, _ newMode: CameraMode) {
        finishLayoutEditingBeforeModeChange(to: newMode, reason: "mode_observer")
        if newMode != .creator {
            creatorPromptEditing = false
            creatorEditorFocused = false
            creatorPromptFrameEditing = false   // RELQA1121: the frame editor came back on return to Creator
        }
        recordCameraScreenEvent("camera_ui_mode_changed", fields: [
            "old_mode": oldMode.rawValue,
            "new_mode": newMode.rawValue
        ])
    }

    private func finishLayoutEditingBeforeModeChange(
        to mode: CameraMode,
        reason: String
    ) {
        var finishedEditors: [String] = []
        if previewCustomization.editing {
            previewCustomization.finish()
            finishedEditors.append("preview_layout")
        }
        if isRideHUDEditing {
            endRideHUDEditing()
            finishedEditors.append("ride_hud")
        }
        guard !finishedEditors.isEmpty else { return }
        recordCameraScreenEvent("camera_ui_editing_finished_for_mode_change", fields: [
            "editors": finishedEditors.joined(separator: ","),
            "reason": reason,
            "target_mode": mode.rawValue
        ])
    }

    func recordCameraPresentation(_ surface: String, isPresented: Bool) {
        ProductUsage.presentation(surface, isPresented: isPresented)   // PHG1208A01
        recordCameraScreenEvent("camera_ui_presentation_changed", fields: [
            "surface": surface,
            "presented": String(isPresented)
        ])
    }

    /// UXOPT04: 편집 모드 종료를 한 곳에서 처리한다.
    /// 사유를 진단 로그에 남겨, UI 자동화가 막힌 기기에서도 로그로 해제를 확인할 수 있게 한다.
    func endWaveformEditing(reason: String) {
        guard isWaveformEditing else { return }
        isWaveformEditing = false
        recordCameraScreenEvent("camera_ui_waveform_editing_ended", fields: ["reason": reason])
    }

    func recordCameraScreenEvent(
        _ event: String,
        fields: [String: String] = [:]
    ) {
        var details = fields
        details["screen_instance_id"] = uiScreenInstanceID.uuidString
        details["audit_step"] = Self.visualAuditStep
        details["mode"] = camera.settings.mode.rawValue
        details["graph"] = camera.activeCaptureGraph.rawValue
        details["access_state"] = String(describing: camera.accessState)
        details["recording"] = String(camera.isRecording)
        details["busy"] = String(camera.isBusy)
        details["controls_expanded"] = String(controlsExpanded)
        CameraDiagnostics.shared.record(event, fields: details)
    }

    static func overlayPhotoFixtureSlot(arguments: [String]) -> CameraOverlayGridSlot? {
        guard let index = LaunchArguments.index(in: arguments, .uiTestOverlayGridPhotoFixture),
              arguments.indices.contains(index + 1),
              let rawValue = Int(arguments[index + 1]) else { return nil }
        return CameraOverlayGridSlot(rawValue: rawValue)
    }

    static func overlayPhotoFixtureData() -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1_200, height: 800))
        return renderer.jpegData(withCompressionQuality: 0.95) { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 600, height: 800))
            UIColor.systemOrange.setFill()
            context.fill(CGRect(x: 600, y: 0, width: 600, height: 800))
            UIColor.white.setStroke()
            context.cgContext.setLineWidth(24)
            context.cgContext.move(to: CGPoint(x: 80, y: 80))
            context.cgContext.addLine(to: CGPoint(x: 1_120, y: 720))
            context.cgContext.strokePath()
        }
    }

    func selectCameraMode(_ mode: CameraMode) {
        let selected = camera.selectedMode == .dualAspect ? CameraMode.dualCapture : camera.selectedMode
        guard mode != selected else { return }
        finishLayoutEditingBeforeModeChange(to: mode, reason: "mode_binding")
        camera.selectVisibleMode(mode)
        ProductUsage.feature("mode", "select", ["mode": mode.rawValue])   // PHG1208A01
    }

    func photoCaptureBox(in preview: CGRect) -> CGRect? {
        guard camera.settings.mode == .photo,
              camera.settings.photoCodec != .raw,
              !camera.settings.livePhotoEnabled,
              let raster = photoCaptureSourceRaster else { return nil }
        if camera.settings.photoAspectRatio == .fourByThree {
            // Horizon's exact crop outline is drawn in source-raster space by
            // photoHorizonCropOverlay; do not cover it with a full-frame box.
            guard !camera.settings.horizonLockMode.isEnabled else { return nil }
            return preview
        }
        guard showsPhotoCaptureCropBox else { return nil }
        var leveledRaster = raster
        if camera.settings.horizonLockMode.isEnabled {
            let fixed = camera.settings.photoFixedCropRadians
            let roll = HorizonLeveling.clampedRoll(
                camera.levelMonitor.gravityRollRadians.flatMap { $0.isFinite ? $0 : nil } ?? 0,
                fixedCropRadians: camera.settings.photoFixedCropRadians)
            if fixed != nil || abs(roll) > 0.5 * .pi / 180 {
                leveledRaster = HorizonLeveling.outputDimensions(
                    width: Int(raster.width), height: Int(raster.height), rollRadians: roll, fixedCropRadians: fixed
                )
            }
        }
        let ratio: CGFloat = switch camera.settings.photoAspectRatio {
        case .fourByThree: 4.0 / 3.0
        case .sixteenByNine: 16.0 / 9.0
        case .oneByOne: 1
        case .nineBySixteen: 9.0 / 16.0
        }
        let orientedRatio = leveledRaster.width >= leveledRaster.height ? ratio : 1 / ratio
        let crop = VideoFramingGeometry.photoAspectCropRect(source: leveledRaster, ratio: orientedRatio)
        // CROPDIM1120: the sensor raster is landscape while the viewport is portrait, and the layer shows the feed upright.
        // The display rotation reads 0 there, so the box was drawn on the wrong axis (dimmed top and bottom for a 16:9
        // photo that is saved narrower on the sides). A raster and a viewport of different orientation are a quarter turn
        // apart whatever the display rotation says.
        let rotatedDisplay = Int(abs(singlePreviewDisplayRotation.rounded())) % 180 == 90
        let rasterIsLandscape = leveledRaster.width >= leveledRaster.height
        let viewportIsLandscape = preview.width >= preview.height
        let quarterTurn = rotatedDisplay || rasterIsLandscape != viewportIsLandscape
        return VideoFramingGeometry.previewCropRect(
            source: leveledRaster, crop: crop, preview: preview, quarterTurn: quarterTurn
        )
    }

    var nativeCropPendingLabel: some View {
        Text("Output crop boundary · Pending native capture geometry")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(BokkiColors.backdropStrong.color, in: Capsule())
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .allowsHitTesting(false)
            .accessibilityIdentifier("shotguide.camera.crop.pending")
    }

    @ViewBuilder
    func photoHorizonCropOverlay(in preview: CGRect) -> some View {
        if horizonLevelViewCropped {
            EmptyView()
        } else if showsVideoHorizonSensorPreview {
            PhotoHorizonCropOverlay(
                monitor: camera.levelMonitor.previewRoll,
                source: camera.processedPreviewRaster,
                fixedCropRadians: videoHorizonFixedCropRadians,
                preview: preview,
                quarterTurn: Int(singleSensorPreviewRotation.rounded()) % 180 != 0,
                captureRotationDegrees: nil,
                accessibilityID: "shotguide.camera.horizon.crop"
            )
        } else {
            photoModeHorizonCropOverlay(in: preview)
        }
    }

    @ViewBuilder
    private func photoModeHorizonCropOverlay(in preview: CGRect) -> some View {
        if camera.settings.mode == .photo || camera.settings.mode == .portrait,
           camera.settings.photoCodec != .raw,
           !camera.settings.livePhotoEnabled,
           camera.settings.horizonLockMode.isEnabled,
           let source = photoCaptureSourceRaster {
            PhotoHorizonCropOverlay(
                monitor: camera.levelMonitor.previewRoll,
                source: source,
                fixedCropRadians: camera.settings.photoFixedCropRadians,
                preview: preview,
                quarterTurn: Int(singleSensorPreviewRotation.rounded()) % 180 != 0,
                captureRotationDegrees: camera.sensorDriver.previewOrientationTargetSnapshot.map {
                    $0.sensor.photoRasterRotationDegrees(forSensorAngle: $0.captureRotationDegrees)
                },
                accessibilityID: "shotguide.camera.horizon.crop"
            )
        }
    }

    func videoCaptureBox(in preview: CGRect) -> CGRect? {
        guard showsVideoCaptureCropBox, let source = videoCaptureSourceSize else { return nil }
        if fitsLandscapeVideoCapture { return preview }
        return VideoFramingGeometry.previewCropRect(
            source: source, ratio: videoCaptureCropRatio, preview: preview,
            quarterTurn: landscapeCapturePreviewIsQuarterTurn
        )
    }

    func selectOverlayGridSlot(_ slot: CameraOverlayGridSlot, fromPreview: Bool = false) {
        overlayEditorOpenedFromPreview = fromPreview   // OVLTAPOUT1112
        guard overlayGridLibrary.document(for: slot) != nil else {
            controlsExpanded = false
            editingOverlayShown = true
            editingOverlayGridSlot = slot
            editingOverlayPhoto = overlayGridPhotoStore.previewImage(
                for: slot,
                library: overlayGridPhotoLibrary
            )
            CameraDiagnostics.shared.record("overlay_grid_editor_opened", fields: [
                "slot": String(slot.rawValue),
                "source": "empty_slot"
            ])
            return
        }
        if camera.settings.overlayGridSlot == slot {
            controlsExpanded = false
            editingOverlayShown = camera.settings.overlayShowsGrid
            editingOverlayGridSlot = slot
            editingOverlayPhoto = overlayGridPhotoStore.previewImage(
                for: slot,
                library: overlayGridPhotoLibrary
            )
            CameraDiagnostics.shared.record("overlay_grid_editor_opened", fields: [
                "slot": String(slot.rawValue),
                "source": "selected_slot"
            ])
            return
        }
        var updated = camera.settings
        updated.overlayGridSlot = slot
        camera.applySettings(updated)
        refreshActiveOverlayPhoto(for: slot)
        CameraDiagnostics.shared.record("overlay_grid_selected", fields: [
            "slot": String(slot.rawValue),
            "mode": camera.settings.mode.rawValue,
            "graph": camera.activeCaptureGraph.rawValue
        ])
    }

    func saveOverlayGrid(
        _ document: OverlayVectorDocument,
        in slot: CameraOverlayGridSlot
    ) throws {
        let updatedLibrary = try overlayGridStore.replace(
            document,
            in: slot,
            library: overlayGridLibrary
        )
        overlayGridLibrary = updatedLibrary
        var updatedSettings = camera.settings
        // OVLSHOW1029/OVLSEP1030: Save activates the slot and its grid only while the Show
        // checkbox is on; off hides the grid (the slot stays for its photo).
        if editingOverlayShown {
            updatedSettings.overlayGridSlot = slot
            updatedSettings.overlayShowsGrid = true
        } else if updatedSettings.overlayGridSlot == slot {
            updatedSettings.overlayShowsGrid = false
        }
        camera.applySettings(updatedSettings)
        // REVIEW1117-UI: Show off keeps the old active slot; its photo must stay, not the saved slot's.
        refreshActiveOverlayPhoto()
        editingOverlayGridSlot = nil
        editingOverlayPhoto = nil
        CameraDiagnostics.shared.record("overlay_grid_saved", fields: [
            "slot": String(slot.rawValue),
            "path_count": String(document.paths.count),
            "mode": camera.settings.mode.rawValue,
            "graph": camera.activeCaptureGraph.rawValue
        ])
    }

    private func reconcileOverlayGridSelection() {
        if let overlayGridLoadError {
            CameraDiagnostics.shared.record("overlay_grid_load_failed", fields: [
                "error": overlayGridLoadError
            ])
            self.overlayGridLoadError = nil
        }
        if let overlayGridPhotoLoadError {
            CameraDiagnostics.shared.record("overlay_grid_photo_load_failed", fields: [
                "error": overlayGridPhotoLoadError
            ])
            self.overlayGridPhotoLoadError = nil
        }
        guard let slot = camera.settings.overlayGridSlot,
              overlayGridLibrary.document(for: slot) == nil,
              !overlayGridPhotoLibrary.configuredSlots.contains(slot) else { return }
        var updated = camera.settings
        updated.overlayGridSlot = nil
        camera.applySettings(updated)
        CameraDiagnostics.shared.record("overlay_grid_missing_selection_recovered", fields: [
            "slot": String(slot.rawValue)
        ])
    }

    private func importOverlayGridPhoto(
        _ slot: CameraOverlayGridSlot,
        _ item: PhotosPickerItem
    ) {
        overlayGridPhotoImportTask?.cancel()
        overlayGridPhotoImportTask = Task { @MainActor in
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    throw OverlayGridPhotoStoreError.invalidImage
                }
                try Task.checkCancellation()
                overlayGridPhotoLibrary = try overlayGridPhotoStore.replace(
                    data,
                    in: slot,
                    library: overlayGridPhotoLibrary
                )
                var updated = camera.settings
                // OVLSEP1030: a photo switches the slot on and shows the photo; whether the
                // slot's grid is shown is the Grid checkbox's business.
                updated.overlayGridSlot = slot
                updated.overlayShowsPhoto = true
                camera.applySettings(updated)
                refreshActiveOverlayPhoto(for: slot)
                controlsExpanded = false
                CameraDiagnostics.shared.record("overlay_grid_photo_imported", fields: [
                    "slot": String(slot.rawValue),
                    "byte_count": String(data.count)
                ])
            } catch is CancellationError {
                return
            } catch {
                camera.lastError = error.localizedDescription
                CameraDiagnostics.shared.record("overlay_grid_photo_import_failed", fields: [
                    "slot": String(slot.rawValue),
                    "error": error.localizedDescription
                ])
            }
        }
    }

    // OVLSEP1030: grid popup checkboxes. The slot row shows/hides the whole slot; the Grid and
    // Photo rows show/hide each layer and switch the active slot when they belong to another.
    private func toggleOverlaySlot(_ slot: CameraOverlayGridSlot) {
        var updated = camera.settings
        updated.overlayGridSlot = updated.overlayGridSlot == slot ? nil : slot
        camera.applySettings(updated)
        refreshActiveOverlayPhoto()
    }

    private func toggleOverlayGridLayer(_ slot: CameraOverlayGridSlot) {
        var updated = camera.settings
        if updated.overlayGridSlot == slot {
            updated.overlayShowsGrid.toggle()
        } else {
            updated.overlayGridSlot = slot
            updated.overlayShowsGrid = true
        }
        camera.applySettings(updated)
        refreshActiveOverlayPhoto()
    }

    private func toggleOverlayPhotoLayer(_ slot: CameraOverlayGridSlot) {
        var updated = camera.settings
        if updated.overlayGridSlot == slot {
            updated.overlayShowsPhoto.toggle()
        } else {
            updated.overlayGridSlot = slot
            updated.overlayShowsPhoto = true
        }
        camera.applySettings(updated)
        refreshActiveOverlayPhoto()
    }

    private func removeOverlayGridPhoto(_ slot: CameraOverlayGridSlot) {
        do {
            overlayGridPhotoLibrary = try overlayGridPhotoStore.remove(
                from: slot,
                library: overlayGridPhotoLibrary
            )
            if camera.settings.overlayGridSlot == slot,
               overlayGridLibrary.document(for: slot) == nil {
                var updated = camera.settings
                updated.overlayGridSlot = nil
                camera.applySettings(updated)
            }
            refreshActiveOverlayPhoto()
            CameraDiagnostics.shared.record("overlay_grid_photo_removed", fields: [
                "slot": String(slot.rawValue)
            ])
        } catch {
            camera.lastError = error.localizedDescription
            CameraDiagnostics.shared.record("overlay_grid_photo_remove_failed", fields: [
                "slot": String(slot.rawValue),
                "error": error.localizedDescription
            ])
        }
    }

    func refreshActiveOverlayPhoto(for slot: CameraOverlayGridSlot? = nil) {
        guard camera.settings.overlayShowsPhoto,
              let selectedSlot = slot ?? camera.settings.overlayGridSlot else {
            activeOverlayPhoto = nil
            return
        }
        activeOverlayPhoto = overlayGridPhotoStore.previewImage(
            for: selectedSlot,
            library: overlayGridPhotoLibrary
        )
    }

    @ViewBuilder
    func multiPhotoLayoutMenu(
        safeTop: CGFloat,
        cameraLayout: CameraUILayoutSnapshot,
        isCreatorPromptEditing: Bool
    ) -> some View {
        if camera.settings.mode == .multiPhoto && !isCreatorPromptEditing {
            HStack(spacing: 8) {
                CameraTopLayoutMenu(
                    title: "Preview Layout",
                    selected: camera.multiPhotoPreviewLayout,
                    options: MultiPhotoPreviewLayout.allCases,
                    optionTitle: { $0.localizedTitle },
                    optionSymbol: { $0.symbol },
                    optionIdentifier: { $0.rawValue },
                    onSelect: { layout in
                        previewCustomization.select("photo", custom: false)
                        camera.setMultiPhotoPreviewLayout(layout)
                    },
                    accessibilityIdentifier: "shotguide.camera.multiPhotoLayout",
                    presetSelectionEnabled: !previewCustomization.editing
                )
                Button {
                    showingMultiPhotoCustomMenu.toggle()
                } label: {
                    Label("Custom", systemImage: "slider.horizontal.3")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(minHeight: CameraSettingsUIStyle.rowMinimumHeight)
                }
                .buttonStyle(.plain)
                .foregroundStyle(previewCustomization.enabled.contains("photo") ? .yellow : .white)
                .accessibilityIdentifier("shotguide.camera.multiPhotoCustom")
                .cameraInViewMenu(isPresented: $showingMultiPhotoCustomMenu, arrowEdge: .top) {
                    CameraBoundedScrollContent(maxHeight: CameraSettingsUIStyle.boundedPopoverMaximumHeight) {
                        customPreviewLayoutMenu { showingMultiPhotoCustomMenu = false }
                    }
                    .cameraTopPopoverSurface()
                }
                if MultiPhotoMergeMode.isOffered {
                    // WIDEBIG1112: one big photo from the wide and ultra-wide shots.
                    CameraTopSelectionMenu(
                        title: "Merge",
                        selected: camera.multiPhotoMergeMode,
                        options: MultiPhotoMergeMode.allCases,
                        optionTitle: { $0 == .wideExtended ? "Wide + Ultra Wide (big)" : "Off" },
                        onSelect: camera.setMultiPhotoMergeMode,
                        optionIdentifier: { "shotguide.camera.multiPhotoMerge.\($0.rawValue)" },
                        // MERGEADJ1113: lens alignment, offered only while the merge preview is showing.
                        dismissingFooter: camera.multiPhotoEffectiveRoles.lockedToMergePair ? { dismiss in
                            AnyView(Button {
                                camera.setMultiPhotoMergeAdjusting(true)
                                dismiss()
                            } label: {
                                CameraTopPopoverChoice(title: "Adjust", selected: false)
                            }
                            .accessibilityIdentifier("shotguide.camera.multiPhotoMerge.adjust"))
                        } : nil
                    ) {
                        Label("Merge", systemImage: "square.on.square")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                            .frame(minHeight: CameraSettingsUIStyle.rowMinimumHeight)
                            .foregroundStyle(camera.multiPhotoMergeMode == .off ? .white : .yellow)
                    }
                    .accessibilityIdentifier("shotguide.camera.multiPhotoMerge")
                }
            }
            // SUBDRG1031 / ROTWID1031: like the other sub widgets, drag to move and turn with the device.
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { recordSubWidgetFrame($0) }
            .simultaneousGesture(subWidgetDragGesture)
            .rotationEffect(.degrees(cameraContentRotationDegrees))
            .animation(.easeInOut(duration: 0.2), value: cameraContentRotationDegrees)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.top, max(0, cameraLayout.contextBarTop - safeTop))
            .padding(.horizontal, 18)
            .offset(subWidgetOffset)
        }
    }

    func setRideHUDEnabled(_ enabled: Bool) {
        var updated = camera.settings
        updated.setRideHUDEnabledForRecording(enabled)
        camera.applySettings(updated)
        if !enabled {
            endRideHUDEditing()
        }
    }

    func beginRideHUDEditing(selecting widget: RideHUDWidgetID? = nil) {
        guard !camera.isRecording,
              !previewCustomization.editing,
              showsRideHUDOverlay else { return }
        if !isRideHUDEditing {
            isRideHUDEditing = true
            CameraDiagnostics.shared.record("ride_hud_editing_changed", fields: [
                "state": "entered"
            ])
        }
        setRideHUDSelection(widget)
    }

    func commitCreatorOverlayFrame(_ rect: CameraOverlayKit.NormalizedRect) {
        creatorOverlayFrameOverride = rect
        if CameraCaptureController.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) {
            creatorOverlayFrameRawValue = CreatorPromptOverlayFrame.format(rect)
        }
    }

    func setCreatorPromptPresentation(_ presentation: CreatorPromptPresentation) {
        guard camera.settings.mode == .creator, !camera.isRecording, camera.countdown == nil else { return }
        if CameraCaptureController.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) {
            creatorPromptPresentationRawValue = presentation.rawValue
        } else {
            creatorPromptPresentationOverride = presentation
        }
        CameraDiagnostics.shared.record("creator_prompt_presentation_changed", fields: [
            "presentation": presentation.rawValue,
            "single_sensor": String(camera.settings.isSingleSensorCreator),
            "dimming_enabled": String(presentation.permitsDimming)
        ])
    }

    func endRideHUDEditing() {
        let wasEditing = isRideHUDEditing
        if wasEditing {
            saveRideHUDLayout()
        }
        isRideHUDEditing = false
        setRideHUDSelection(nil)
        rideHUDDragOrigin = nil
        rideHUDScaleOrigin = nil
        if wasEditing {
            CameraDiagnostics.shared.record("ride_hud_editing_changed", fields: [
                "state": "exited"
            ])
        }
    }

    func setRideHUDSelection(_ widget: RideHUDWidgetID?) {
        guard rideHUDSelectedWidget != widget else { return }
        rideHUDSelectedWidget = widget
        CameraDiagnostics.shared.record("ride_hud_widget_selection_changed", fields: [
            "widget_id": widget?.rawValue ?? "none"
        ])
    }

    func setRideHUDStyle(_ style: RideHUDStyle) {
        var updated = camera.settings
        updated.rideHUDStyle = style
        camera.applySettings(updated)
    }

    func toggleRideHUDDerivedOutput() {
        var updated = camera.settings
        updated.rideHUDDerivedOutput = updated.rideHUDDerivedOutput == .synchronizedHUD
            ? .originalsOnly
            : .synchronizedHUD
        RideHUDRecordingOutputPreferences.recordExplicitSelection(for: updated.mode,
            persists: CameraCaptureController.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments))
        camera.applySettings(updated)
    }

    func setRideHUDOpacity(_ opacity: Double) {
        rideHUDOpacity = min(max(opacity, 0.35), 1)
    }

    func setRideHUDMapBackgroundEnabled(_ enabled: Bool) {
        guard !camera.isRecording, camera.countdown == nil, !isRideHUDEditing else { return }
        rideHUDLayout.mapBackgroundEnabled = enabled
        saveRideHUDLayout()
    }

    func saveRideHUDLayout() {
        camera.updateRideHUDMapOrientation(rideHUDLayout.mapOrientation)
        guard CameraCaptureController.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) else {
            recordRideHUDLayoutChange()
            return
        }
        rideHUDLayout.save()
        let map = rideHUDLayout.layout(for: .map)
        rideHUDMapNormalizedX = map.normalizedX
        rideHUDMapNormalizedY = map.normalizedY
        rideHUDMapScale = map.scale
        rideHUDMapCustomized = true
        recordRideHUDLayoutChange()
    }

    private func recordRideHUDLayoutChange() {
        CameraDiagnostics.shared.record("hud_layout_changed", fields: [
            "mode": camera.settings.mode.rawValue,
            "orientation": camera.cameraOrientationState.interfaceOrientation.rawValue,
            "layout": rideHUDLayout.diagnosticValue,
            "opacity": rideHUDOpacity.formatted(.number.precision(.fractionLength(2)))
        ])
    }

    func rideHUDWidth(in size: CGSize) -> CGFloat {
        let base = min(320, max(180, size.width * 0.57))
        return min(max(180, size.width - 36), base * rideHUDScale)
    }

    func rideHUDCenter(in size: CGSize, width: CGFloat) -> CGPoint {
        let horizontalInset = width / 2 + 18
        let x = min(max(rideHUDNormalizedX * size.width, horizontalInset), size.width - horizontalInset)
        let yInset = min(max(132, size.height * 0.16), 220)
        let y = min(max(rideHUDNormalizedY * size.height, yInset), size.height - yInset)
        return CGPoint(x: x, y: y)
    }

    func rideHUDDragGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                guard isRideHUDEditing, size.width > 0, size.height > 0 else { return }
                if rideHUDDragOrigin == nil {
                    rideHUDDragOrigin = CGPoint(x: rideHUDNormalizedX, y: rideHUDNormalizedY)
                }
                guard let origin = rideHUDDragOrigin else { return }
                // WGSNAP1031: weak magnet onto the layout grid.
                let center = FloatingWidgetSnap.snappedCenter(
                    CGPoint(x: origin.x * size.width + value.translation.width,
                            y: origin.y * size.height + value.translation.height),
                    size: rideHUDSize, in: size)
                rideHUDNormalizedX = min(max(center.x / size.width, 0.08), 0.92)
                rideHUDNormalizedY = min(max(center.y / size.height, 0.16), 0.84)
            }
            .onEnded { _ in
                rideHUDDragOrigin = nil
                CameraDiagnostics.shared.record("hud_layout_changed", fields: [
                    "mode": CameraMode.dualCapture.rawValue,
                    "orientation": camera.cameraOrientationState.interfaceOrientation.rawValue,
                    "normalized_x": rideHUDNormalizedX.formatted(.number.precision(.fractionLength(3))),
                    "normalized_y": rideHUDNormalizedY.formatted(.number.precision(.fractionLength(3))),
                    "scale": rideHUDScale.formatted(.number.precision(.fractionLength(2))),
                    "opacity": rideHUDOpacity.formatted(.number.precision(.fractionLength(2)))
                ])
            }
    }

    func rideHUDMagnificationGesture(in size: CGSize) -> some Gesture {
        MagnificationGesture()
            .onChanged { value in
                guard isRideHUDEditing, size.width > 0 else { return }
                if rideHUDScaleOrigin == nil {
                    rideHUDScaleOrigin = rideHUDScale
                }
                guard let origin = rideHUDScaleOrigin else { return }
                rideHUDScale = min(max(origin * Double(value), 0.75), 1.45)
            }
            .onEnded { _ in
                rideHUDScaleOrigin = nil
                CameraDiagnostics.shared.record("hud_layout_changed", fields: [
                    "mode": CameraMode.dualCapture.rawValue,
                    "orientation": camera.cameraOrientationState.interfaceOrientation.rawValue,
                    "normalized_x": rideHUDNormalizedX.formatted(.number.precision(.fractionLength(3))),
                    "normalized_y": rideHUDNormalizedY.formatted(.number.precision(.fractionLength(3))),
                    "scale": rideHUDScale.formatted(.number.precision(.fractionLength(2))),
                    "opacity": rideHUDOpacity.formatted(.number.precision(.fractionLength(2)))
                ])
            }
    }

    func releaseCameraForAlbum() {
        guard showingRecentCapture, albumCameraRelease != nil else { return }
#if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        // MENUSWEEP1126: stopping the camera also ends the sweep, so the album keeps it while a sweep presses buttons.
        if UISweepRegistry.isRunning { return }
#endif
        albumCameraRelease?.cancel()
        albumCameraRelease = nil
        camera.stop()
    }

    private func openPhotoLibrary() {
        camera.lastError = nil
        albumCameraRelease?.cancel()
        albumCameraRelease = nil
        if camera.isRecording {
            camera.stop()
        } else {
            albumCameraRelease = Task { @MainActor in
                try? await Task.sleep(for: .seconds(Self.albumCameraGraceSeconds))
                guard !Task.isCancelled else { return }
                releaseCameraForAlbum()
            }
        }
        Task { @MainActor in
            await Task.yield()
            // ALBLAND1101: held sideways, the album appears without the upright slide-up.
            var transaction = Transaction()
            transaction.disablesAnimations = AppOrientationGate.opensInLandscape
            withTransaction(transaction) { showingRecentCapture = true }
        }
    }

    @ViewBuilder
    var launchRecoveryOverlay: some View {
        if let mode = camera.recoveryModeAvailable, camera.accessState == .ready {
            Button {
                camera.retryRecoveredMode()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.clockwise.circle.fill")
                    Text("\(cameraUIString("camera.recovery.retry")) · \(mode.title)")
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.black.opacity(0.78), in: Capsule())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.top, 58)
            .accessibilityHint(cameraUIString("camera.recovery.hint"))
            .accessibilityIdentifier("shotguide.camera.recovery.retryMode")
        }
    }

    @ViewBuilder
    var captureStatusOverlay: some View {
        if let countdown = camera.countdown {
            Text("\(countdown)")
                .font(.system(size: 76, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.6), radius: 8)
                .accessibilityLabel("\(countdown) \(cameraUIString("camera.value.seconds"))")
                .accessibilityIdentifier("shotguide.capture.countdown")
                .accessibilityValue(String(countdown))
                .rotationEffect(.degrees(cameraContentRotationDegrees))
                .allowsHitTesting(false)
        } else if let progress = camera.multiPhotoProgress {
            VStack(spacing: 8) {
                Text(multiPhotoProgressTitle(progress.stage))
                    .font(.footnote.weight(.semibold))
                ProgressView(value: progress.fraction)
                    .tint(.yellow)
                    .frame(width: 180)
                Text("\(progress.completed) / \(progress.total)")
                    .font(.caption.monospacedDigit())
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 14))
            .accessibilityElement(children: .combine)
        } else if camera.isRecording {
            VStack(spacing: 4) {
                // REVIEW1111: read in its own view, so the 4 Hz clock does not re-evaluate the whole surface.
                RecordingDurationLabel(camera: camera, formatter: Self.durationFormatter)
                if let audioStatus = camera.airPodsRecordingStatus {
                    Text(audioStatus).font(.caption).multilineTextAlignment(.center)
                        .accessibilityIdentifier("shotguide.camera.airpodsAudioStatus")
                }
            }
                .font(.headline.monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(.red.opacity(0.86), in: Capsule())
                .padding(.top, 70)
                .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private func multiPhotoProgressTitle(_ stage: MultiPhotoWorkStage) -> String {
        switch stage {
        case .capturing: cameraUIString("camera.multiPhoto.progress.capturing")
        case .processing: cameraUIString("camera.multiPhoto.progress.processing")
        case .saving: cameraUIString("camera.multiPhoto.progress.saving")
        }
    }

    @ViewBuilder
    var diagnosticsStatusOverlay: some View {
        // NOTICE1030: one pill for every short status. It stays 2 s (set by the controller), then
        // fades out over a second instead of vanishing.
        ZStack {
            if let status = camera.diagnosticsExportStatus {
                Text(status)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.78), in: Capsule())
                    .padding(.top, 54)
                    .padding(.horizontal, 24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .transition(.opacity)
                    .accessibilityLabel(status)
                    .accessibilityValue(status)
                    .accessibilityIdentifier("shotguide.camera.diagnosticsStatus")
            }
        }
        .animation(.easeOut(duration: 1.0), value: camera.diagnosticsExportStatus)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    var cameraAccessOverlay: some View {
        switch camera.accessState {
        case .ready:
            EmptyView()
        case .restricted, .denied:
            // MDMUIX1001: the preview carries the notice; controls remain exposed.
            EmptyView()
        case .checking, .unavailable:
            // UXSTA1024K: while a start is failing, this surface carries the reason and, once the
            // 6s budget is spent, a retry. It is used for both `.checking` and `.unavailable` so the
            // copy does not change under the user when the Photo fallback also fails.
            if case .preparing(let reason) = camera.startStatus {
                cameraStatusView(
                    symbol: "camera",
                    title: cameraUIString("camera.start.preparing"),
                    detail: cameraUIString(reason.messageKey),
                    titleIdentifier: "shotguide.camera.start.preparing"
                )
            } else if case .failed(let reason) = camera.startStatus {
                cameraStatusView(
                    symbol: "camera.fill",
                    title: cameraUIString("camera.start.failed.title"),
                    detail: cameraUIString(reason.messageKey),
                    titleIdentifier: "shotguide.camera.start.failed",
                    onRetry: camera.retryCameraStart
                )
            } else if camera.accessState == .checking {
                cameraStatusView(
                    symbol: "camera",
                    title: cameraUIString("camera.access.state.checking"),
                    detail: cameraUIString("camera.access.detail.checking")
                )
            } else {
                cameraStatusView(
                    symbol: "camera.fill",
                    title: cameraUIString("camera.access.state.unavailable"),
                    detail: cameraUIString("camera.access.detail.unavailable"),
                    onReturnToPhoto: camera.returnToPhotoMode,
                    onRetry: camera.retryCameraStart
                )
            }
        }
    }

    private func cameraStatusView(
        symbol: String,
        title: String,
        detail: String,
        titleIdentifier: String? = nil,
        onReturnToPhoto: (() -> Void)? = nil,
        onRetry: (() -> Void)? = nil,
        onOpenSettings: (() -> Void)? = nil
    ) -> some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 42, weight: .semibold))
            // The identifier sits on the title, not on the container: an identifier plus a value on
            // a container turns it into one element and hides the buttons inside it.
            Text(title)
                .font(.headline)
                .accessibilityIdentifier(titleIdentifier ?? "shotguide.camera.access.title")
            Text(detail)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.8))
            if onReturnToPhoto != nil || onRetry != nil || onOpenSettings != nil {
                HStack(spacing: 10) {
                    if let onOpenSettings {
                        Button("Open Settings", action: onOpenSettings)
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("shotguide.camera.access.openSettings")
                    }
                    if let onReturnToPhoto {
                        Button(cameraUIString("camera.action.returnToPhoto"), action: onReturnToPhoto)
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("shotguide.camera.access.returnToPhoto")
                    }
                    if let onRetry {
                        Button(cameraUIString("camera.action.retry"), action: onRetry)
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("shotguide.camera.start.retry")
                    }
                }
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
        .background(.black.opacity(0.88))
    }

    func cameraCaptureEvent(_ event: AVCaptureEvent) async {
        guard event.phase == .ended else { return }
        await MainActor.run { camera.captureFromCameraEvent() }
    }
}
