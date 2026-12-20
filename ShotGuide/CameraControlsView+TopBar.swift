import enum CameraCore.CameraMode
import enum CameraCore.HorizonLockResponsiveness
import CameraCore
import enum CameraCore.CaptureOutputStoragePolicy
import enum CameraCore.MultiPhotoCompositionFOV
import CameraInteractionKit
import CameraMediaProcessing
import CameraModesKit
import CameraUI
import MultiCameraModes
import enum DualCameraEngine.DualEncoderTopology
import enum DualCameraEngine.VideoEncodingQualityFloor
import enum DualCameraEngine.VideoPerformancePolicy
import VideoModes
import Foundation
import PhotosUI
import StillModes
import SwiftUI
import UIKit

// REFSPLIT2-1112: members of CameraControlsView, moved out of CameraControlsView.swift unchanged.

extension CameraControlsView {
    var topBar: some View {
        // RESROW1003: resolution lives beside the bottom lens readback. The
        // action bar and trailing codec/status/settings retain their positions.
        // AUDIT1113 (C2): without a notch/Island ear (home-button phones, iPad compatibility mode) the two
        // capsules get a row of their own above the action row instead of being drawn off screen.
        VStack(spacing: 0) {
            if case .ownRow(let rowHeight) = topChromePlacement {
                topCapsuleRow(rowHeight: rowHeight)
            }
            ZStack(alignment: .topLeading) {
                // Full-width action/menu bar.
                HStack(alignment: .center, spacing: 10) {
                    topStatusGroup
                    topActionCapsule
                }
                .frame(maxWidth: .infinity)
                .frame(height: CameraUIControlMetrics.topActionRowHeight)
                .padding(.horizontal, CameraUIControlMetrics.topBarContentHorizontalPadding)
                .background(BokkiColors.backdrop.color, in: Capsule())
                .overlay(Capsule().stroke(BokkiColors.stroke.color, lineWidth: BokkiStroke.thin))
                // FMTLEFT1101 (user): on notched iPhones the right band was too narrow and clipped the
                // format, so the save format is its own capsule on the left of the notch/Island.
                // FMTTAP1101 (user: "PNG / MOV·MP4 only switch the first time"): placed 46 pt up by layout
                // (overlay + alignment guide), not by `.offset`. A Menu takes touches through a UIKit view
                // at its layout frame, so an offset left that frame under the action row and taps on the
                // drawn capsule went missing.
                // TOPFMT1115 (user, iPhone 18: "HEIC 알약 아이콘 겹침"): the guide sits outside the `if`. Set on the
                // view inside the conditional, it did not reach the overlay and the capsule stayed on the action row.
                .overlay(alignment: .topLeading) {
                    Group {
                        if topChromeLift != nil {
                            topFormatLeadingCapsule(labelHeight: CameraUIControlMetrics.trailingStatusItemSize)
                        }
                    }
                    .alignmentGuide(.top) { $0[.top] + (topChromeLift ?? 0) }
                }

                // Device status + settings: pinned top-trailing, lifted into the Dynamic Island band.
                // CRLAYT1006: equal slots, equal gaps and symmetric capsule insets.

                // FMTLEFT1101 (user): smaller and against the right edge, clear of the iPhone 11 notch.
                if case .liftedAboveActionRow(let lift) = topChromePlacement {
                    trailingStatusGroup(itemSize: Self.compactStatusItemSize)
                        .offset(x: CameraUIControlMetrics.topBarOuterMargin - 2, y: -lift)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
        .padding(.top, 0)
        .padding(.horizontal, CameraUIControlMetrics.topBarOuterMargin)
        .padding(.bottom, CameraUIControlMetrics.topBarBottomSpacing)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.camera.topBar")
    }

    /// How far the format capsule rises above the action row; nil when the capsules have their own row.
    private var topChromeLift: CGFloat? {
        if case .liftedAboveActionRow(let lift) = topChromePlacement { return lift }
        return nil
    }

    /// AUDIT1113 (C2): the same two capsules, same left/right order, laid out in place (no offset, so the
    /// format Menu's touch frame is where it is drawn). Each control is at least the minimum touch target.
    private func topCapsuleRow(rowHeight: CGFloat) -> some View {
        let controlHeight = CameraTopChromePlacement.ownRowControlHeight
        return HStack(alignment: .center, spacing: 0) {
            topFormatLeadingCapsule(labelHeight: controlHeight)
            Spacer(minLength: BokkiHitTarget.spacing)
            trailingStatusGroup(itemSize: controlHeight)
        }
        .frame(maxWidth: .infinity)
        .frame(height: controlHeight)
        .padding(.bottom, max(0, rowHeight - controlHeight))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.camera.topCapsuleRow")
    }

    private func trailingStatusGroup(itemSize: CGFloat) -> some View {
        HStack(alignment: .center, spacing: 2) {
            resourceStatusButton(itemSize: itemSize)
            // Settings gear: rightmost item of the trailing Island widget.
            Button {
                withAnimation(.snappy(duration: 0.2)) { isExpanded.toggle() }
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .rotationEffect(.degrees(contentRotationDegrees))
                    .frame(width: itemSize, height: itemSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isExpanded ? cameraUIString("camera.controls.hide") : cameraUIString("camera.controls.show"))
            .accessibilityIdentifier("shotguide.camera.settings")
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 4)
        .background(BokkiColors.backdrop.color, in: Capsule())
        .overlay(Capsule().stroke(BokkiColors.stroke.color, lineWidth: BokkiStroke.thin))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.camera.trailingStatusGroup")
    }

    // Manual white-balance sliders shown directly under the top bar when the
    // top-bar WB menu is set to Manual. Reuses the same bindings as the
    // (removed) settings-panel sliders so state and behavior are unchanged.
    var topWhiteBalanceSlider: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "thermometer.medium")
                Text("\(Int(settings.whiteBalanceTemperature))K")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .frame(width: 44, alignment: .leading)
                Slider(value: whiteBalanceTemperatureBinding, in: 2_000...10_000, step: 50)
                    .tint(.white)
                    .accessibilityLabel(cameraUIString("camera.accessibility.whiteBalanceTemperature"))
            }
            HStack(spacing: 6) {
                Image(systemName: "slider.horizontal.3")
                Text(String(Int(settings.whiteBalanceTint)))
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .frame(width: 32, alignment: .leading)
                Slider(value: whiteBalanceTintBinding, in: -150...150, step: 1)
                    .tint(.white)
                    .accessibilityLabel(cameraUIString("camera.accessibility.whiteBalanceTint"))
            }
            Button {
                settings.whiteBalanceControlMode = .automatic
                notifySettingsChanged()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
            }
            .accessibilityLabel("Close white balance")
            .accessibilityIdentifier("shotguide.camera.whiteBalance.manualSlider.close")
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(BokkiColors.backdrop.color, in: Capsule())
        .overlay(Capsule().stroke(BokkiColors.stroke.color, lineWidth: BokkiStroke.thin))
        .padding(.horizontal, CameraUIControlMetrics.topBarOuterMargin)
        .padding(.bottom, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.camera.whiteBalance.manualSlider")
    }

    // Manual focus slider shown directly under the top bar when the top-bar
    // Focus menu is set to Manual. Reuses the same binding as the (removed)
    // settings-panel slider so state and behavior are unchanged.
    var topManualFocusSlider: some View {
        HStack(spacing: 8) {
            Image(systemName: "viewfinder")
            Text("\(Int(settings.manualFocusPosition * 100))%")
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .frame(width: 40, alignment: .leading)
            Slider(value: manualFocusBinding, in: 0...1, step: 0.005)
                .tint(.white)
                .accessibilityLabel(cameraUIString("camera.accessibility.manualFocus"))
            Button {
                settings.focusControlMode = .automatic
                notifySettingsChanged()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
            }
            .accessibilityLabel("Close focus")
            .accessibilityIdentifier("shotguide.camera.focus.manualSlider.close")
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(BokkiColors.backdrop.color, in: Capsule())
        .overlay(Capsule().stroke(BokkiColors.stroke.color, lineWidth: BokkiStroke.thin))
        .padding(.horizontal, CameraUIControlMetrics.topBarOuterMargin)
        .padding(.bottom, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.camera.focus.manualSlider")
    }

    // Status items that stay in the action-menu capsule.
    private var topStatusGroup: some View {
        HStack(alignment: .center, spacing: 4) {
            if isCaptureReady {
                captureReadyIndicator
            }
        }
        .frame(height: 38)
        .fixedSize(horizontal: true, vertical: false)
    }

    private func resourceStatusButton(itemSize: CGFloat) -> some View {
        Button(action: onResourceStatus) {
            Image(systemName: resourceHealth.statusSymbolName)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(resourceStatusColor)
                .rotationEffect(.degrees(contentRotationDegrees))
                .frame(width: itemSize, height: itemSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(width: itemSize, height: itemSize)
        .accessibilityIdentifier("shotguide.resource.status")
        .accessibilityLabel("Device status")
        .accessibilityValue(resourceHealth.accessibilityValue)
    }

    private var captureReadyIndicator: some View {
        Circle()
            .fill(Color.green)
            .frame(width: 8, height: 8)
            .overlay(Circle().stroke(.black.opacity(0.35), lineWidth: 1))
            .frame(width: 8, height: 38)
            .accessibilityLabel("Camera ready")
            .accessibilityIdentifier("shotguide.camera.captureReady")
    }

    @ViewBuilder
    private var captureFormatReadback: some View {
        if mode.requiresVideoRecording && settings.usesMultiCamSession {
            dualVideoSummaryControl
        } else {
            singleCameraFormatChip
        }
    }

    // RESROW1003: compact bottom readback of resolution (video adds FPS).
    // Values are still changed from the settings panel.
    private var singleCameraFormatChip: some View {
        let isVideo = mode.requiresVideoRecording && !settings.usesMultiCamSession
        let base: String = isVideo
            ? "\(currentVideoResolutionTitle) · \(currentVideoFrameRateTitle)"
            : photoResolutionTitle
        // ACTMODE1024: Action narrows the field of view; say so on the readback.
        let label = base + (isVideo ? stabilizationChipSuffix : "")
        return Text(label)
            .font(.caption2.weight(.semibold).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.72)
            .allowsTightening(true)
            .foregroundStyle(.white.opacity(0.82))
            .accessibilityIdentifier("shotguide.camera.resolutionChip")
            .accessibilityLabel("\(cameraUIString("camera.menu.resolution")), \(label)")
    }

    /// Save format, its own capsule left of the notch/Island (FMTLEFT1101). Video picks the movie container (MP4/MOV);
    /// photo picks HEIC/PNG/JPG/RAW. The codec (HEVC/H.264) stays in the settings menu.
    @ViewBuilder
    private func topFormatTrailingControl(labelHeight: CGFloat) -> some View {
        if mode.requiresVideoRecording {
            // All video-recording modes (video, creator, multi-camera) share the container choice.
            let container: CaptureVideoContainer = settings.videoCodec == .proRes422 ? .mov : settings.videoContainer
            saveFormatMenu(title: container.title, labelHeight: labelHeight) {
                ForEach(CaptureVideoContainer.allCases, id: \.self) { choice in
                    Button(choice.title) {
                        settings.videoContainerChoice = choice
                        notifySettingsChanged()
                    }
                    .disabled(choice == .mp4 && settings.videoCodec == .proRes422)
                }
            }
        } else if mode.isPhotoMode {
            saveFormatMenu(title: photoSaveFormatTitle, labelHeight: labelHeight) {
                Button("HEIC") { selectPhotoSaveFormat(codec: .heif, png: false) }
                    .disabled(!capability.photoQuality.supportsHEIF)
                Button("PNG") { selectPhotoSaveFormat(codec: capability.photoQuality.supportsHEIF ? .heif : .jpeg, png: true) }
                Button("JPG") { selectPhotoSaveFormat(codec: .jpeg, png: false) }
                if mode == .photo {
                    Button("RAW") { onSelectSensorRAW() }
                        .disabled(!sensorRAWAvailable)
                    // NATRAW1121 (user): one Bayer RAW frame developed by the app, saved as HEIC/JPG.
                    Divider()
                    Toggle("Natural", isOn: Binding(
                        get: { settings.naturalPhotoChoice ?? false },
                        set: { enabled in
                            settings.naturalPhotoChoice = enabled
                            // A Natural photo is a single RAW frame: it has no Live Photo movie.
                            if enabled { settings.livePhotoEnabled = false }
                            notifySettingsChanged()
                        }
                    ))
                    .disabled(settings.photoCodec == .raw)
                    Toggle("Keep DNG", isOn: Binding(
                        get: { settings.naturalKeepsDNGChoice ?? false },
                        set: { settings.naturalKeepsDNGChoice = $0; notifySettingsChanged() }
                    ))
                    .disabled(!settings.wantsNaturalPhoto)
                    // NATNR1124 (user decision): how much luminance noise a Natural develop smooths away.
                    Picker("Noise Reduction", selection: Binding(
                        get: { NaturalNoiseReductionLevel.nearest(to: settings.naturalLuminanceNRChoice) },
                        set: { settings.naturalLuminanceNRChoice = $0.amount; notifySettingsChanged() }
                    )) {
                        ForEach(NaturalNoiseReductionLevel.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .disabled(!settings.wantsNaturalPhoto)
                }
            }
        }
    }

    private func selectPhotoSaveFormat(codec: CapturePhotoCodec, png: Bool) {
        settings.photoCodec = codec
        settings.photoPNGChoice = png
        notifySettingsChanged()
    }

    @ViewBuilder
    private func topFormatLeadingCapsule(labelHeight: CGFloat) -> some View {
        if mode.requiresVideoRecording || mode.isPhotoMode {
            topFormatTrailingControl(labelHeight: labelHeight)
                .padding(.horizontal, CameraUIControlMetrics.trailingStatusHorizontalPadding)
                .background(BokkiColors.backdrop.color, in: Capsule())
                .overlay(Capsule().stroke(BokkiColors.stroke.color, lineWidth: BokkiStroke.thin))
                .fixedSize()
        }
    }

    private func saveFormatMenu<Items: View>(title: String, labelHeight: CGFloat,
                                             @ViewBuilder items: () -> Items) -> some View {
        Menu {
            items()
        } label: {
            // FMTLEFT1101 (user: the format menu was hard to hit): the whole capsule is the target —
            // a bare 9 pt label only answered on its glyphs.
            Text(title)
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .foregroundStyle(.white)
                .rotationEffect(.degrees(contentRotationDegrees))
                .frame(minWidth: 44, minHeight: labelHeight)
                .contentShape(Rectangle())
        }
        .disabled(isRecording)
        .accessibilityLabel("Save format \(title)")
        .accessibilityIdentifier("shotguide.camera.formatTrailing")
    }

    private var dualVideoSummaryControl: some View {
        VStack(alignment: .center, spacing: 1) {
            Text(dualVideoSummaryLine(for: .front))
            Text(dualVideoSummaryLine(for: .back))
        }
        .font(.caption2.weight(.semibold).monospacedDigit())
        .lineLimit(1)
        .minimumScaleFactor(0.72)
        .foregroundStyle(.white.opacity(0.82))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("camera.dual.video.format.summary")
        .accessibilityLabel(
            "\(cameraUIString("camera.accessibility.videoFormat")), "
                + "\(dualVideoSummaryLine(for: .front)), "
                + "\(dualVideoSummaryLine(for: .back))"
        )
    }

    private func dualVideoSummaryLine(for side: DualCaptureCameraSide) -> String {
        // Short F / R labels distinguish both streams in the bottom readback.
        let title = side == .front ? "F" : "R"
        let pane: MultiCamPreviewPane = side == .front ? .front : .back
        if settings.usesMultiCamSession {
            guard let size = multiVideoCapturePixelSizes[pane], size.width > 0, size.height > 0 else {
                return "\(title) Pending · \(dualFrameRateTitle(for: side))"
            }
            return "\(title) \(Int(size.width)) × \(Int(size.height)) · \(dualFrameRateTitle(for: side))"
        }
        return "\(title) \(dualResolutionTitle(for: side)) · \(dualFrameRateTitle(for: side))"
    }

    var exposureStatus: some View {
        ExposureStatusHost(
            settings: $settings, capability: capability,
            rotationDegrees: contentRotationDegrees, notify: notifySettingsChanged)
    }

    private func dualResolution(for side: DualCaptureCameraSide) -> CaptureVideoResolution {
        side == .front ? settings.dualFrontVideoResolution : settings.dualBackVideoResolution
    }

    private func dualFrameRate(for side: DualCaptureCameraSide) -> Double {
        side == .front ? settings.dualFrontFrameRate : settings.dualBackFrameRate
    }

    private func appliedDualResolution(for side: DualCaptureCameraSide) -> CaptureVideoResolution? {
        appliedDualVideoConfiguration?.applied.resolution(for: side)
    }

    private func appliedDualFrameRate(for side: DualCaptureCameraSide) -> Double? {
        appliedDualVideoConfiguration?.applied.frameRate(for: side)
    }

    private func dualResolutionTitle(for side: DualCaptureCameraSide) -> String {
        let requested = videoResolutionLabel(dualResolution(for: side))
        guard let applied = appliedDualResolution(for: side), applied != dualResolution(for: side) else {
            return requested
        }
        return "\(requested) → \(videoResolutionLabel(applied))"
    }

    private func dualFrameRateTitle(for side: DualCaptureCameraSide) -> String {
        let requested = Int(dualFrameRate(for: side))
        guard let applied = appliedDualFrameRate(for: side), abs(applied - dualFrameRate(for: side)) > 0.1 else {
            return "\(requested)"
        }
        return "\(requested) → \(Int(applied))"
    }

    /// GRIDSLOW1111 / GRIDINVIEW1112: the open state lives in `CameraGridMenuState`, read only by the button and the menu
    /// layer, so opening the menu does not re-evaluate this whole controls view.
    private var gridSelectionPopoverButton: some View {
        CameraGridMenuButton(
            state: gridMenu,
            symbolName: gridSelectionSymbolName,
            contentRotationDegrees: contentRotationDegrees,
            accessibilityLabel: cameraUIString("camera.grid.title"),
            accessibilityValue: gridSelectionTitle
        )
    }

    private var aperturePopoverButton: some View {
        CameraLiveApertureButton(settings: $settings, isPresented: $isAperturePopoverPresented,
            isRecording: isRecording, capability: capability,
            editingBinding: mode == .cinematic ? cinematicApertureBinding : softwareApertureBinding,
            editingRange: mode == .cinematic ? cinematicApertureRange : softwareApertureRange,
            cinematicDefault: cinematicDefaultAperture, rotationDegrees: contentRotationDegrees,
            source: apertureReadbackSource, graph: apertureReadbackGraph,
            alignLens: alignLensForHardwareAperture, notifySettingsChanged: notifySettingsChanged,
            portraitEffectsAvailable: capability.availableModes.contains(.portrait),
            onTogglePortraitEffects: { mode = $0 ? .portrait : .photo })
            // CINAPR1028: Cinematic's aperture is the device's simulated aperture. When the
            // active format reports no adjustable range (no Cinematic, or a fixed value), the
            // control is shown disabled instead of offering values that do nothing.
            .disabled(mode == .cinematic && !cinematicApertureAdjustable)
    }

    /// APRLNS2801: turning the aperture on moves to the sensor with a physical
    /// variable aperture (and its zoom) when the current one has none. A virtual
    /// multi-lens device keeps its lens and zooms to that sensor's native factor;
    /// a fixed-aperture physical lens switches to the supporting physical lens.
    func alignLensForHardwareAperture() {
        var updated = settings
        alignLensForHardwareAperture(&updated)
        settings = updated
    }

    func alignLensForHardwareAperture(_ candidate: inout ShotGuideCaptureSettings) {
        guard mode != .cinematic,
              let target = availableLenses.first(where: {
                  $0.supportsVariableAperture && !$0.isVirtualDevice && $0.position == candidate.position
              }) else { return }
        let current = availableLenses.first { $0.id == candidate.lensID && $0.position == candidate.position }
        if let current, !current.isVirtualDevice {
            guard !current.supportsVariableAperture else { return }
            candidate.lensID = target.id
        }
        candidate.zoomFactor = target.minimumZoomFactor
    }

    // STACKFIX1123: this row used to be one closure of ~25 controls. Debug builds give such a closure one
    // enormous stack frame (every control's closures copy the whole view value), and entering Video, which
    // has the most controls, overflowed the main thread's stack (`___chkstk_darwin`, builds 143 and 145).
    // Four smaller groups run one after another, so their frames are never alive together.
    @ViewBuilder private var topSlotsA: some View {
        // EXPICN1031: exposure first, with LUT, focus and white balance to its right.
        exposureStatus

        // EXPSHT1031: shutter speed is its own control. A speed switches exposure to
        // Manual (the ISO stays in the exposure popover); Auto returns to automatic.
        if capability.supportsManualExposure {
            CameraTopSelectionMenu(
                title: "Shutter",
                selected: settings.exposureControlMode == .manual ? settings.manualExposureDurationSeconds : 0,
                options: [0] + availableShutterDurations,
                optionTitle: shutterTitle,
                onSelect: { duration in
                    if duration > 0 {
                        settings.manualExposureDurationSeconds = duration
                        settings.exposureControlMode = .manual
                    } else {
                        settings.exposureControlMode = .automatic
                    }
                    notifySettingsChanged()
                }
            ) {
                Image(systemName: "camera.shutter.button")
                    .foregroundStyle(settings.exposureControlMode == .manual ? .yellow : .white)
                    .rotationEffect(.degrees(contentRotationDegrees))
            }
            .accessibilityLabel("Shutter")
            .accessibilityIdentifier("shotguide.camera.exposure.shutter")
            .accessibilityValue(settings.exposureControlMode == .manual
                ? shutterTitle(settings.manualExposureDurationSeconds) : shutterTitle(0))
        }

        // 7. LUT / color filter (hidden in action mode)
        if showsLUTButton {
            Button(action: onLUT) {
                LUTRGBIcon(isActive: lutIsActive, tint: lutIconColors, flag: lutIconFlag,
                           isRAW: mode.isPhotoMode && settings.photoCodec == .raw)
                    .rotationEffect(.degrees(contentRotationDegrees))
            }
            .accessibilityLabel(cameraUIString("camera.accessibility.colorFilter"))
            .accessibilityIdentifier("shotguide.camera.lut")
        }

        // 7b. Focus — CINFOC1031: in Cinematic the menu holds the Cinematic focus behavior
        // (Auto / Tracking / Fixed), which used to sit in the settings panel.
        if mode == .cinematic {
            CameraTopSelectionMenu(
                title: "Focus",
                selected: settings.cinematicFocusBehavior,
                options: CaptureCinematicFocusBehavior.allCases,
                optionTitle: cinematicFocusTitle,
                onSelect: { behavior in
                    settings.cinematicFocusBehavior = behavior
                    notifySettingsChanged()
                }
            ) {
                Image(systemName: settings.cinematicFocusBehavior == .tracking ? "scope"
                    : settings.cinematicFocusBehavior == .fixed ? "camera.metering.spot" : "viewfinder")
                    .foregroundStyle(settings.cinematicFocusBehavior == .automatic ? .white : .yellow)
                    .rotationEffect(.degrees(contentRotationDegrees))
            }
            .accessibilityLabel("Focus")
            .accessibilityIdentifier("shotguide.camera.focus")
            .accessibilityValue(cinematicFocusTitle(settings.cinematicFocusBehavior))
        } else {
        CameraTopSelectionMenu(
            title: "Focus",
            selected: settings.focusControlMode,
            options: CaptureFocusControlMode.allCases,
            optionTitle: { $0 == .automatic ? cameraUIString("camera.value.automatic") : cameraUIString("camera.value.manual") },
            onSelect: { choice in
                settings.focusControlMode = choice
                notifySettingsChanged()
            }
        ) {
            Image(systemName: settings.focusControlMode == .manual ? "camera.metering.spot" : "viewfinder")
                .foregroundStyle(settings.focusControlMode == .manual ? .yellow : .white)
                .rotationEffect(.degrees(contentRotationDegrees))
        }
        .accessibilityLabel("Focus")
        .accessibilityIdentifier("shotguide.camera.focus")
        .bokkiControlStatus(focusStatus,
                            value: settings.focusControlMode == .manual ? "manual" : "automatic")
        }

        // 7c. White balance
        CameraTopSelectionMenu(
            title: "White Balance",
            selected: settings.whiteBalanceControlMode,
            options: CaptureWhiteBalanceControlMode.allCases,
            optionTitle: whiteBalanceModeTitle,
            onSelect: { choice in
                settings.whiteBalanceControlMode = choice
                notifySettingsChanged()
            }
        ) {
            Image(systemName: "circle.lefthalf.filled")
                .foregroundStyle(settings.whiteBalanceControlMode != .automatic ? .yellow : .white)
                .rotationEffect(.degrees(contentRotationDegrees))
        }
        .accessibilityLabel("White Balance")
        .accessibilityIdentifier("shotguide.camera.whiteBalance")
        .bokkiControlStatus(whiteBalanceStatus, value: whiteBalanceModeTitle(settings.whiteBalanceControlMode))
    }

    @ViewBuilder private var topSlotsB: some View {
        // 1. Flash / torch
        Button(action: cycleLightMode) {
            // FLASHICON1108 (user set "On" but the shot was Auto): Auto and On drew the same bolt.
            Image(systemName: !lightEnabled ? "bolt.slash"
                : (!mode.requiresVideoRecording && settings.flashMode == .auto) ? "bolt.badge.automatic.fill" : "bolt.fill")
                .rotationEffect(.degrees(contentRotationDegrees))
        }
        .accessibilityLabel(lightAccessibilityLabel)
        .accessibilityIdentifier("shotguide.camera.flash")
        .bokkiControlStatus(lightStatus)

        // 2. Aperture (Cinematic = hardware simulated aperture; other modes =
        // APRALL2801 software depth-of-field) + Live Photo where supported.
        if apertureControlSupported {
            aperturePopoverButton
        }
        if mode != .cinematic {
            Button {
                settings.livePhotoEnabled.toggle()
                if settings.livePhotoEnabled, mode.isPhotoMode, settings.horizonLockMode.isEnabled {
                    settings.horizonLockMode = .off
                }
                // NATRAW1121: a Live Photo is Apple's processed still, so Natural turns off with it.
                if settings.livePhotoEnabled { settings.naturalPhotoChoice = false }
                notifySettingsChanged()
            } label: {
                Image(systemName: settings.livePhotoEnabled ? "livephoto" : "livephoto.slash")
                    .rotationEffect(.degrees(contentRotationDegrees))
            }
            .accessibilityLabel(settings.livePhotoEnabled ? cameraUIString("camera.livePhoto.on") : cameraUIString("camera.livePhoto.off"))
            .accessibilityIdentifier("shotguide.camera.livePhoto")
            .bokkiControlStatus(livePhotoStatus)
        }

        // 3. Timer
        CameraTopSelectionMenu(
            title: cameraUIString("camera.control.timer"),
            selected: Int(settings.timerDuration),
            options: [0, 3, 10],
            optionTitle: { seconds in
                seconds == 0 ? cameraUIString("camera.value.off")
                    : "\(seconds)\(cameraUIString("camera.value.seconds"))"
            },
            onSelect: { seconds in
                settings.timerDuration = TimeInterval(seconds)
                notifySettingsChanged()
            }
        ) {
            Image(systemName: "timer")
                .foregroundStyle(settings.timerDuration > 0 ? .yellow : .white)
                .rotationEffect(.degrees(contentRotationDegrees))
        }
        .accessibilityLabel(cameraUIString("camera.control.timer"))
        .accessibilityIdentifier("shotguide.camera.timer")
        .bokkiControlStatus(timerStatus, value: settings.timerDuration == 0
            ? cameraUIString("camera.value.off")
            : "\(Int(settings.timerDuration))\(cameraUIString("camera.value.seconds"))")
    }

    @ViewBuilder private var topSlotsC: some View {
        // 4. Horizon Lock
        Button {
            settings.horizonLockMode = settings.horizonLockMode.isEnabled ? .off : .lock360
            // PHHZLV2801: a Live Photo still cannot be levelled (its paired
            // movie would no longer match), so photo Horizon Lock turns it off.
            if settings.horizonLockMode.isEnabled, mode.isPhotoMode { settings.livePhotoEnabled = false }
            // EXCL1031: Action stabilization and Horizon Lock cannot run together; the one just
            // chosen wins and the other is switched off with a notice.
            if settings.horizonLockMode.isEnabled, settings.effectiveVideoStabilizationIntent == .action {
                settings.videoStabilizationChoice = VideoStabilizationIntent.on.persistedChoice
                CameraUserNotice.post("Action mode turned off for Horizon Lock")
            }
            notifySettingsChanged()
        } label: {
            Image(systemName: settings.horizonLockMode.isEnabled ? "level.fill" : "level")
                .foregroundStyle(settings.horizonLockMode.isEnabled ? .yellow : .white)
                .rotationEffect(.degrees(contentRotationDegrees))
        }
        .accessibilityLabel("Horizon Lock")
        .accessibilityIdentifier("shotguide.camera.horizonLock")
        .bokkiControlStatus(horizonLockStatus,
                            value: settings.horizonLockMode.isEnabled ? "on" : "off")

        // 4b. ACTMODE1024: Off → On → Action → Off in one control. The row
        // has no room for a second child, so Action is the third state.
        Button {
            settings.videoStabilizationChoice =
                settings.effectiveVideoStabilizationIntent.next.persistedChoice
            if settings.effectiveVideoStabilizationIntent == .action, settings.horizonLockMode.isEnabled {
                settings.horizonLockMode = .off
                CameraUserNotice.post("Horizon Lock turned off for Action mode")
            }
            notifySettingsChanged()
        } label: {
            Image(systemName: stabilizationSymbol)
                .foregroundStyle(stabilizationTint)
                .rotationEffect(.degrees(contentRotationDegrees))
        }
        .accessibilityLabel("Stabilization")
        .accessibilityIdentifier("shotguide.camera.stabilization")
        .bokkiControlStatus(stabilizationStatus, value: stabilizationAccessibilityValue)

        // 5. Depth monitor (LiDAR / TrueDepth readback) — DPTMON1018A
        Button {
            settings.depthMonitorEnabled.toggle()
            notifySettingsChanged()
        } label: {
            Image(systemName: depthMonitorActive ? "cube.transparent.fill" : "cube.transparent")
                .foregroundStyle(depthMonitorActive ? .yellow : .white)
                .rotationEffect(.degrees(contentRotationDegrees))
        }
        .accessibilityLabel("Depth monitor")
        .accessibilityIdentifier("shotguide.camera.depthMonitor")
        // LIDAR1025: read back what is running, not what is stored.
        .bokkiControlStatus(depthMonitorStatus, value: depthMonitorActive ? "on" : "off")
    }

    @ViewBuilder private var topSlotsD: some View {
        // ACTMODE1024: stabilization occupies the slot EISON1015A had freed,
        // so EvenlySpacedFittingRow still distributes the same child count.
        // 6. MICROUTE1026C: the microphone route is a real choice now — Auto,
        // Front, Rear, System, AirPods, AUX — instead of an Auto/All toggle.
        // Auto follows the stated priority: AirPods, external microphone,
        // the built-in source on the camera's side, then the system default.
        CameraTopSelectionMenu(
            title: "Microphone",
            selected: settings.effectiveMicrophoneMode,
            options: CaptureMicrophoneMode.selectable,
            optionTitle: { $0.title },
            onSelect: { choice in
                settings.microphoneMode = choice
                notifySettingsChanged()
            },
            // VOICEOFF1108 (user): Voice Clear runs only with a chosen microphone; this turns it off there too.
            footer: AnyView(
                Toggle("Voice Clear", isOn: Binding(
                    get: { settings.voiceClearEnabled },
                    set: { settings.voiceClearEnabled = $0; notifySettingsChanged() }
                ))
                .disabled(settings.effectiveMicrophoneMode == .auto || isRecording)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .accessibilityIdentifier("shotguide.camera.voiceClear")
            )
        ) {
            Image(systemName: microphoneSymbol)
                .foregroundStyle(settings.effectiveMicrophoneMode == .auto ? .white : .yellow)
                .rotationEffect(.degrees(contentRotationDegrees))
        }
        .accessibilityLabel("Microphone")
        .accessibilityIdentifier("shotguide.camera.microphoneMode")
        .bokkiControlStatus(microphoneStatus, value: settings.effectiveMicrophoneMode.title)

        // 8. Grid overlay (always available)
        gridSelectionPopoverButton
    }

    private var topActionCapsule: some View {
        // Keep the same top-bar slots across modes. Cinematic uses the inactive
        // Live Photo slot for aperture, so adding it does not crowd other controls.
        return EvenlySpacedFittingRow {
            topSlotsA
            topSlotsB
            topSlotsC
            topSlotsD
            // Settings gear moved to the top-trailing Dynamic Island widget
            // (see topBar trailing chip). Removed from the action capsule.
        }
        .font(.system(size: 16, weight: .semibold))
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .frame(height: 38)
        .animation(.easeInOut(duration: 0.2), value: contentRotationDegrees)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(cameraUIString("camera.accessibility.controls"))
        .accessibilityIdentifier("shotguide.camera.topActions")
    }

    func expandedPanel(maxHeight: CGFloat) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: CameraSettingsUIStyle.sectionSpacing) {
                // UIPAN1020A: every mode's settings live in one panel. Sections that do not apply to
                // the current mode stay visible but dimmed and disabled.
                panelSection("General", enabled: true, reason: "") {
                    settingMenu(
                        title: cameraUIString("camera.output.storagePolicy"),
                        value: outputStoragePolicyTitle
                    ) {
                        ForEach(CaptureOutputStoragePolicy.allCases, id: \.self) { policy in
                            Button(outputStoragePolicyTitle(policy)) {
                                settings.outputStoragePolicy = policy
                                notifySettingsChanged()
                            }
                        }
                    }
                    .accessibilityIdentifier("shotguide.camera.output.storagePolicy")
                    .disabled(isRecording)
                    BokkiProjectsButton().disabled(isRecording)
                    CaptureStorageCleanupRow(isRecording: isRecording)
                    // UWGDC1120 (user): the ultra-wide's distortion correction switch lives in its sensor menu below the preview.
                }
                // STAMP1101 (user): film date-back stamp, each line on its own switch.
                panelSection("Photo Stamp", enabled: mode.isPhotoMode,
                            reason: "The stamp applies to photos only") {
                    HStack(spacing: 8) {
                        compactToggle(title: "Date", symbol: "calendar", isOn: stampBinding(\.photoStampDate))
                            .accessibilityIdentifier("shotguide.camera.stamp.date")
                        compactToggle(title: "Camera", symbol: "camera.aperture", isOn: stampBinding(\.photoStampCamera))
                            .accessibilityIdentifier("shotguide.camera.stamp.camera")
                        compactToggle(title: "Place", symbol: "mappin.and.ellipse", isOn: stampBinding(\.photoStampPlace))
                            .accessibilityIdentifier("shotguide.camera.stamp.place")
                    }
                    .disabled(isRecording)
                }
                // QAREL1114 (owner decision 11/14): location is added to captures by default and can be turned off.
                panelSection("Location", enabled: true, reason: "") {
                    compactToggle(title: "Location Tagging", symbol: "location", isOn: stampBinding(\.locationTaggingEnabled))
                        .accessibilityIdentifier("shotguide.camera.location.tagging")
                        .disabled(isRecording)
                }
                // CALIB1101 (user): measure this camera against BOKKI Chart; the result is applied
                // before every look while "Use Calibration" is on.
                panelSection("Calibration", enabled: true, reason: "") {
                    actionButton(title: "Calibrate with BOKKI Chart", symbol: "checkerboard.rectangle",
                                 action: onCalibrate)
                        .disabled(isRecording)
                        .accessibilityIdentifier("shotguide.camera.calibration.start")
                    compactToggle(title: "Use Calibration", symbol: "eyedropper.halffull", isOn: Binding(
                        get: { calibrationEnabled },
                        set: { calibrationEnabled = $0; CameraCalibrationStore.shared.isEnabled = $0 }))
                        .disabled(isRecording)
                        .accessibilityIdentifier("shotguide.camera.calibration.enabled")
                }
                panelSection("Video", enabled: mode.requiresVideoRecording,
                            reason: "Video settings apply to video modes only") {
                    videoFormatControls
                }
                panelSection("Multi-Camera", enabled: settings.usesMultiCamSession,
                            reason: "Multi-camera settings need a multi-camera mode") {
                    multiCamOptionControls
                }
                panelSection("Analysis", enabled: showsProControls,
                            reason: "Analysis controls are not available for this output") {
                    proControls
                }
                // RELQA1121: these two were inside Analysis, which is disabled for multi-camera sessions and
                // Cinematic, so a screen light turned on with the front camera could not be turned off there.
                displayWidgetControls
                // Advanced Settings merged into this panel (button removed).
                // Processing Quality and Color Style were the merged extras but
                // are removed at the user's request (Color Style also crashed on
                // tap and the color-tint feature is non-essential).

                HStack {
                    Text("Version")
                    Spacer()
                    Text("\(AppVersionInfo.current.version) (\(AppVersionInfo.current.build))")
                        .foregroundStyle(.white.opacity(0.6))
                }
                .font(CameraSettingsUIStyle.rowFont)
                .accessibilityIdentifier("shotguide.camera.about.version")

                CameraAgentRow(selection: {
                    guard !isRecording, !isCaptureDisabled else { return nil }
                    return "\(mode.rawValue)/\(settings.gridPreset.rawValue)/\(settings.nByNGridDimension ?? 0)"
                }, apply: {
                    guard !isRecording, !isCaptureDisabled else { return false }
                    setGridPreset(.thirds)
                    return settings.gridPreset == .thirds && settings.nByNGridDimension == nil
                })
                CameraAboutRow()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
        .frame(height: maxHeight)
        // UIPOL1016A: scrolled rows must follow the rounded panel edge and fade out at the
        // bottom instead of leaving a cut-off sliver of the next row on the glass border.
        .clipShape(RoundedRectangle(cornerRadius: BokkiRadius.xxl, style: .continuous))
        .mask {
            VStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 12)
            }
        }
        // UIPOL1016A: iOS 26 glass instead of a flat material; frame/radius unchanged.
        .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: BokkiRadius.xxl, style: .continuous))
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: BokkiRadius.xxl, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: BokkiRadius.xxl, style: .continuous)
                .strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.26), .white.opacity(0.05)],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: 0.75
                )
                .allowsHitTesting(false)
        }
        .accessibilityIdentifier(CameraUIAccessibilityID.expandedPanel)
        .accessibilityAction(.escape) { isExpanded = false }
        .anchorPreference(key: CameraExpandedPanelBoundsKey.self, value: .bounds) { $0 }
        .padding(.horizontal, 12)
        .padding(.bottom, CameraUIControlMetrics.expandedPanelBottomSpacing)
    }

    var lensStrip: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach(lensStripPresets) { preset in
                    Button {
                        var updated = settings
                        if let lensID = LensStripPolicy.lensID(
                            forPreset: preset.factor, mode: mode,
                            isFront: settings.position == .front, lenses: sideStripLenses
                        ) {
                            updated.lensID = lensID
                        }
                        updated.zoomFactor = preset.factor
                        settings = updated
                        notifySettingsChanged()
                    } label: {
                        Text(zoomPresetTitle(preset.factor, selected: isSelectedZoom(preset.factor)))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(isSelectedZoom(preset.factor) ? .yellow : .white.opacity(0.9))
                            .frame(width: 42, height: 42)
                    }
                    .accessibilityLabel("\(preset.factor.formatted(.number.precision(.fractionLength(1))))\(cameraUIString("camera.accessibility.zoom"))")
                    .accessibilityIdentifier(
                        "shotguide.camera.zoom.\(String(format: "%.1f", preset.factor))"
                    )
                    .disabled(isRecording && LensStripPolicy.presetIsLockedWhileRecording(
                        preset.factor, mode: mode, currentLensID: settings.lensID, lenses: sideStripLenses))
                    .accessibilityAddTraits(isSelectedZoom(preset.factor) ? .isSelected : [])
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 4)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(cameraUIString("camera.accessibility.lenses"))
            .accessibilityIdentifier("shotguide.camera.lensStrip")
        }
        .frame(height: 50)
        .frame(maxWidth: .infinity)
        // PRVZM1015A: separate zoom labels from the preview edge.
        .offset(y: 12)
        .onGeometryChange(for: CGRect.self) { geometry in
            geometry.frame(in: .named(SensorPreviewMenuLayout.coordinateSpace))
        } action: { frame in
            onLensStripFrameChanged?(frame)
        }
        // REVIEW1117-UI: during a take only presets that would switch the physical lens are locked (per button above);
        // the whole strip is locked only when every preset is. (Removing this modifier outright crashed SwiftUI in
        // bottomControls on device, so the modifier stays.)
        .disabled(isRecording && lensStripPresets.allSatisfy { preset in
            LensStripPolicy.presetIsLockedWhileRecording(
                preset.factor, mode: mode, currentLensID: settings.lensID, lenses: sideStripLenses)
        })
    }

    // RESROW1003: center the combined content, with resolution to the right of
    // the existing lens description. This also reserves room for two streams.
    var captureInfoRow: some View {
        HStack(alignment: .center, spacing: 10) {
            if !settings.usesMultiCamSession,
               [.cinematic, .video, .photo, .portrait, .spatialVideo, .pano].contains(mode) {
                Text(cinematicZoomReadbackTitle)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .allowsTightening(true)
                    .accessibilityLabel(cameraUIString("camera.cinematic.zoomReadback"))
                    .accessibilityValue(cinematicZoomReadbackAccessibilityValue)
                    .accessibilityIdentifier("shotguide.camera.cinematic.zoomReadback")
            }
            captureFormatReadback
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .frame(minHeight: 28)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shotguide.camera.captureInfoRow")
    }

    private var videoFormatControls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                settingMenu(title: cameraUIString("camera.menu.codec"), value: currentVideoCodecTitle) {
                    ForEach(videoCodecChoices, id: \.self) { codec in
                        Button(videoCodecLabel(codec)) {
                            settings.videoCodec = codec
                            notifySettingsChanged()
                        }
                        .disabled(settings.usesMultiCamSession && codec == .proRes422)
                    }
                }
                // UIMIN1018A: time-lapse interval is set from the sensor menu only.
            }
        }
        .disabled(isRecording)
    }

    private var multiCamOptionControls: some View {
        VStack(spacing: 10) {
            settingMenu(
                title: cameraUIString("camera.output.audioFiles"),
                value: audioFileStorageTitle
            ) {
                Button(cameraUIString("camera.output.movOnly")) {
                    settings.savePerRouteWAV = false
                    notifySettingsChanged()
                }
                Button(cameraUIString("camera.output.movAndWAV")) {
                    settings.savePerRouteWAV = true
                    notifySettingsChanged()
                }
            }
            .disabled(isRecording)

            VStack(alignment: .leading, spacing: 6) {
                Toggle(
                    LocalizedStringKey("camera.processing.backgroundComposition"),
                    isOn: Binding(
                        get: { CameraModeSettingsStore.backgroundCompositionEnabled },
                        set: { enabled in
                            CameraModeSettingsStore.backgroundCompositionEnabled = enabled
                            settings.backgroundCompositionEnabled = enabled
                            notifySettingsChanged()
                        }
                    )
                )
                .accessibilityIdentifier("shotguide.camera.backgroundComposition")
                Text(LocalizedStringKey("camera.processing.backgroundComposition.detail"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .disabled(isRecording)
            VStack(spacing: 10) {
                // REVIEW1117-UI: a processing change during a take is saved but never applied to it.
                // UIPAN1018A: one full-width row per setting; three side-by-side tiles truncated.
                VStack(spacing: 10) {
                    VStack(spacing: 10) {
                        settingMenu(
                            title: cameraUIString("camera.menu.performancePolicy"),
                            value: videoPerformancePolicyTitle(settings.videoPerformancePolicy)
                        ) {
                            ForEach(VideoPerformancePolicy.allCases, id: \.self) { policy in
                                Button(videoPerformancePolicyTitle(policy)) {
                                    settings.videoPerformancePolicy = policy
                                    notifySettingsChanged()
                                }
                            }
                        }
                        settingMenu(
                            title: cameraUIString("camera.menu.encodingQuality"),
                            value: videoEncodingQualityTitle(settings.videoEncodingQuality)
                        ) {
                            ForEach(VideoEncodingQualityFloor.allCases, id: \.self) { quality in
                                Button(videoEncodingQualityTitle(quality)) {
                                    settings.videoEncodingQuality = quality
                                    notifySettingsChanged()
                                }
                            }
                        }
                        settingMenu(
                            title: cameraUIString("camera.menu.encoderTopology"),
                            value: encoderTopologyTitle(settings.dualEncoderTopology)
                        ) {
                            ForEach(DualEncoderTopology.allCases, id: \.self) { topology in
                                Button(encoderTopologyTitle(topology)) {
                                    settings.dualEncoderTopology = topology
                                    notifySettingsChanged()
                                }
                                .disabled(topology == .hardwareSoftware || topology == .softwareHardware)
                            }
                        }
                    }
                    VStack(spacing: 10) {
                        settingMenu(
                            title: cameraUIString("camera.menu.multiCamProcessing"),
                            value: multiCamProcessingModeTitle(settings.multiCamProcessingMode)
                        ) {
                            ForEach(MultiCamProcessingMode.allCases, id: \.self) { processingMode in
                                Button(multiCamProcessingModeTitle(processingMode)) {
                                    settings.multiCamProcessingMode = processingMode
                                    notifySettingsChanged()
                                }
                            }
                        }
                        .accessibilityIdentifier("shotguide.camera.multiCamProcessingMode")
                    }
                }
            }
            .disabled(isRecording)
        }
    }

    /// UIPAN1020A: every mode's settings live in one panel. Sections that do not apply
    /// to the current mode stay visible but dimmed and disabled.
    ///
    /// UXOPT1024S: 흐리게만 두면 "고장"으로 읽힌다. 적용되지 않는 이유를 한 줄로 적는다
    /// (MCOPT82901). 사유는 섹션마다 다르므로 호출부가 넘긴다 — 기본값을 두면
    /// 엉뚱한 사유가 조용히 붙는다.
    private func panelSection<Content: View>(
        _ title: String, enabled: Bool, reason: String, @ViewBuilder content: () -> Content
    ) -> some View {
        let status = enabled ? BokkiControlStatus.enabled : .unsupported(reason)
        return VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.6))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            if !enabled, !reason.isEmpty {
                Text(reason)
                    .font(.caption2)
                    .foregroundStyle(BokkiColors.textTertiary.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            content()
                .bokkiControlStatus(status)
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var displayWidgetControls: some View {
            if settings.waveformEnabled {
                Button(action: onEdit) {
                            Label("Adjust microphone widget", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("shotguide.audio.microphone.edit")
            }

            if settings.position == .front || settings.usesMultiCamSession {
                HStack(spacing: 10) {
                    compactToggle(
                        title: cameraUIString("camera.control.frontScreenLight"),
                        symbol: "sun.max.fill",
                        isOn: frontScreenLightBinding
                    )
                    Spacer(minLength: 0)
                }
            }
    }

    private var proControls: some View {
        VStack(spacing: 10) {
            VStack(spacing: 8) {
                // UIMIN1018A: exposure mode lives in the top-bar EV control.
                // Focus and White Balance moved to the top action bar
                // (shotguide.camera.focus / .whiteBalance). Removed from here.
            }

            LazyVGrid(
                columns: [
                    GridItem(.adaptive(minimum: 100, maximum: 160), spacing: 10)
                ],
                spacing: 10
            ) {
                compactToggle(title: cameraUIString("camera.analysis.histogram"), symbol: "chart.bar", isOn: histogramBinding)
                    .accessibilityIdentifier("shotguide.camera.analysis.histogram")
                compactToggle(title: cameraUIString("camera.analysis.zebra"), symbol: "lines.measurement.horizontal", isOn: zebraBinding)
                    .accessibilityIdentifier("shotguide.camera.analysis.zebra")
                compactToggle(title: cameraUIString("camera.analysis.focusPeaking"), symbol: "scope", isOn: focusPeakingBinding)
                    .accessibilityIdentifier("shotguide.camera.analysis.focusPeaking")
                compactToggle(title: cameraUIString("camera.analysis.waveform"), symbol: "waveform.path.ecg", isOn: waveformBinding)
                    .accessibilityIdentifier("shotguide.camera.analysis.waveform")
                compactToggle(title: cameraUIString("camera.analysis.rgbParade"), symbol: "chart.line.uptrend.xyaxis", isOn: rgbParadeBinding)
                    .accessibilityIdentifier("shotguide.camera.analysis.rgbParade")
                compactToggle(title: cameraUIString("camera.analysis.vectorscope"), symbol: "circle.hexagongrid", isOn: vectorscopeBinding)
                    .accessibilityIdentifier("shotguide.camera.analysis.vectorscope")
            }

            // Manual focus slider moved under the top bar
            // (shotguide.camera.focus.manualSlider). Removed from here.

            // Manual white-balance sliders moved under the top bar
            // (shotguide.camera.whiteBalance.manualSlider). Removed from here.
        }
    }
}
