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
import SwiftUI
import UIKit

// REFSPLIT2-1112: members of CameraControlsView, moved out of CameraControlsView.swift unchanged.

extension CameraControlsView {
    private var modePicker: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black.opacity(0.001)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)

                ForEach(visibleModes) { candidate in
                    let selectionProgress = modePickerSelectionProgress(candidate)
                    let itemCenter = modePickerItemCenter(
                        candidate,
                        viewportWidth: proxy.size.width
                    )
                    let isBehindShutter = abs(itemCenter - proxy.size.width / 2)
                        < (CameraUIControlMetrics.photoShutterOuterDiameter + CameraUIControlMetrics.modeItemWidth) / 2
                    let flipButtonWidth: CGFloat = 52
                    let flipButtonCenter = proxy.size.width - 22 - flipButtonWidth / 2
                    let adjacentCenter = proxy.size.width / 2 + CameraUIControlMetrics.modeItemStride
                    let availableTextWidth = max(0, 2 * (flipButtonCenter - adjacentCenter - flipButtonWidth / 2 - 2))
                    let textScale = min(1, max(0.7, availableTextWidth / CameraUIControlMetrics.modeTextWidth))
                    let isBehindFlip = abs(itemCenter - flipButtonCenter)
                        < (CameraUIControlMetrics.modeTextWidth * textScale + flipButtonWidth) / 2
                    let albumButtonCenter: CGFloat = 22 + 52 / 2
                    let isBehindAlbum = abs(itemCenter - albumButtonCenter)
                        < (CameraUIControlMetrics.modeTextWidth * textScale + 52) / 2
                    let isFullyVisible = modePickerItemIsFullyVisible(
                        itemCenter,
                        viewportWidth: proxy.size.width
                    )
                    Button {
                        handleModePickerTap(candidate)
                    } label: {
                        modePickerItem(
                            candidate,
                            selectionProgress: selectionProgress
                        )
                        .scaleEffect(x: textScale, y: 1)
                        .opacity(isBehindShutter || isBehindFlip || isBehindAlbum ? 0 : 1)
                    }
                    .buttonStyle(.plain)
                    .opacity(isFullyVisible ? 1 : 0)
                    .allowsHitTesting(!isBehindShutter && !isBehindFlip && !isBehindAlbum && selectionProgress < 0.9 && isFullyVisible)
                    .position(
                        x: itemCenter,
                        y: proxy.size.height / 2
                    )
                    .zIndex(selectionProgress)
                    .accessibilityLabel("\(candidate.title) \(cameraUIString("camera.accessibility.mode"))")
                    .accessibilityIdentifier(
                        CameraUIAccessibilityID.modeButton(modeID: candidate.rawValue)
                    )
                    .accessibilityAddTraits(pickerCurrentMode == candidate ? .isSelected : [])
                    .accessibilityHidden(isBehindAlbum)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        }
        .frame(maxWidth: .infinity)
        .frame(height: CameraUIControlMetrics.modePickerHeight)
        .coordinateSpace(name: "modePickerViewport")
        .disabled(isRecording)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(CameraUIAccessibilityID.modePicker)
        .accessibilityLabel(cameraUIString("camera.accessibility.modes"))
        .accessibilityValue(mode.rawValue)
        .contentShape(Rectangle())
        .simultaneousGesture(bottomModeDragGesture, including: .all)
        .onAppear {
            modePickerCenteredID = pickerCurrentMode.rawValue
        }
        .onChange(of: mode) { _, _ in
            if !modePickerDragging {
                modePickerCenteredID = pickerCurrentMode.rawValue
            }
        }
    }

    private func modePickerItemIsFullyVisible(
        _ center: CGFloat,
        viewportWidth: CGFloat
    ) -> Bool {
        let halfWidth = CameraUIControlMetrics.modeItemWidth / 2
        return center >= halfWidth && center <= viewportWidth - halfWidth
    }

    private func modePickerItemCenter(
        _ candidate: CameraMode,
        viewportWidth: CGFloat
    ) -> CGFloat {
        guard let currentIndex = visibleModes.firstIndex(of: pickerCurrentMode),
              let candidateIndex = visibleModes.firstIndex(of: candidate) else {
            return viewportWidth / 2
        }
        let restingOffset = CGFloat(candidateIndex - currentIndex)
            * CameraUIControlMetrics.modeItemStride
        return viewportWidth / 2
            + restingOffset
            + (modePickerDragging ? displayedModePickerDrag : 0)
    }

    func modeDragGesture(minimumDistance: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: minimumDistance, coordinateSpace: .global)
            .updating($modePickerDragInProgress) { value, state, _ in
                let horizontalDistance = abs(value.translation.width)
                let verticalDistance = abs(value.translation.height)
                if modePickerDragging
                    || (horizontalDistance > 2 && horizontalDistance >= verticalDistance * 0.7) {
                    state = true
                }
            }
            .onChanged { value in
                guard !isRecording else { return }
                if modePickerCommitScheduled {
                    cancelModePickerSnapForNewDrag()
                }
                if !modePickerDragging {
                    let horizontalDistance = abs(value.translation.width)
                    let verticalDistance = abs(value.translation.height)
                    guard horizontalDistance > 2,
                          horizontalDistance >= verticalDistance * 0.7 else { return }
                    beginModePickerDragIfNeeded(value)
                }
                modePickerLastTranslation = value.translation
                modePickerLastPredictedEndTranslation = value.predictedEndTranslation
                modePickerHorizontalDrag = value.translation.width
                updateCenteredModeForDrag(value.translation.width)
            }
            .onEnded { value in
                guard modePickerDragging else { return }
                modePickerLastTranslation = value.translation
                modePickerLastPredictedEndTranslation = value.predictedEndTranslation
                modePickerHorizontalDrag = value.translation.width
                updateCenteredModeForDrag(value.translation.width)
                let gestureID = modePickerInteraction.gestureID ?? UUID()
                recordModePickerEvent(
                    "mode_gesture_release",
                    gestureID: gestureID,
                    source: "bottom_controls_drag",
                    pendingMode: modePickerInteraction.state.pendingMode,
                    translation: value.translation,
                    predictedEndTranslation: value.predictedEndTranslation
                )
                finishModePickerSwipe(
                    translation: value.translation.width,
                    predictedEndTranslation: value.predictedEndTranslation.width,
                    gestureID: gestureID
                )
            }
    }

    private func modePickerSelectionProgress(_ candidate: CameraMode) -> CGFloat {
        guard let index = visibleModes.firstIndex(of: candidate),
              let visualState = modePickerTransitionVisualState else {
            return candidate == pickerCurrentMode ? 1 : 0
        }
        return CGFloat(visualState.selectionProgress(at: index))
    }

    private func modePickerItem(
        _ candidate: CameraMode,
        selectionProgress: CGFloat
    ) -> some View {
        CameraModePill(
            title: modeDisplayTitle(candidate),
            selectionProgress: selectionProgress,
            selectedUsesLightText: candidate.usesVideoShutter,
            contentRotationDegrees: contentRotationDegrees
        )
    }

    private func updateCenteredModeForDrag(_ translation: CGFloat) {
        guard let currentIndex = visibleModes.firstIndex(of: pickerCurrentMode), !visibleModes.isEmpty else {
            modePickerCenteredID = nil
            return
        }
        let rawIndex = CGFloat(currentIndex)
            - translation / CameraUIControlMetrics.modeItemStride
        let centeredIndex = min(
            max(Int(rawIndex.rounded()), 0),
            visibleModes.count - 1
        )
        let centeredMode = visibleModes[centeredIndex]
        modePickerCenteredID = centeredMode.rawValue
        if let gestureID = modePickerInteraction.gestureID {
            modePickerInteraction.reduce(
                .updateDrag(gestureID: gestureID, pendingMode: centeredMode),
                currentMode: pickerCurrentMode
            )
        }
    }

    private func beginModePickerDragIfNeeded(_ value: DragGesture.Value) {
        guard !modePickerDragging else { return }
        let gestureID = UUID()
        modePickerDragOccurred = true
        modePickerDragging = true
        modePickerCommitScheduled = false
        modePickerLastTranslation = value.translation
        modePickerLastPredictedEndTranslation = value.predictedEndTranslation
        modePickerInteraction.reduce(
            .beginDrag(gestureID: gestureID),
            currentMode: pickerCurrentMode
        )
        recordModePickerEvent(
            "mode_gesture_begin",
            gestureID: gestureID,
            source: "drag",
            translation: value.translation,
            predictedEndTranslation: value.predictedEndTranslation
        )
    }

    private func finishModePickerSwipe(
        translation: CGFloat,
        predictedEndTranslation: CGFloat,
        gestureID: UUID
    ) {
        guard !modePickerCommitScheduled else { return }
        guard let currentIndex = visibleModes.firstIndex(of: pickerCurrentMode),
              let targetIndex = ModePickerSwipeResolver.targetIndex(
                  currentIndex: currentIndex,
                  count: visibleModes.count,
                  translation: Double(translation),
                  predictedEndTranslation: Double(predictedEndTranslation),
                  itemStride: Double(CameraUIControlMetrics.modeItemStride)
              ) else {
            modePickerInteraction.reduce(
                .cancelDrag(gestureID: gestureID),
                currentMode: pickerCurrentMode
            )
            modePickerDragging = false
            modePickerHorizontalDrag = 0
            modePickerLastTranslation = .zero
            modePickerLastPredictedEndTranslation = .zero
            clearModePickerDragOccurrence()
            return
        }
        let targetMode = visibleModes[targetIndex]
        modePickerCommitScheduled = true
        withAnimation(.interactiveSpring(response: 0.12, dampingFraction: 1)) {
            modePickerHorizontalDrag = -CGFloat(targetIndex - currentIndex)
                * CameraUIControlMetrics.modeItemStride
            modePickerCenteredID = targetMode.rawValue
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            guard self.modePickerDragging,
                  self.modePickerInteraction.gestureID == gestureID else { return }
            self.commitModePickerSnap(targetMode, gestureID: gestureID)
        }
        recordModePickerEvent(
            "mode_gesture_snap_scheduled",
            gestureID: gestureID,
            source: "drag",
            pendingMode: targetMode,
            translation: CGSize(width: translation, height: 0),
            predictedEndTranslation: CGSize(width: predictedEndTranslation, height: 0)
        )
    }

    private func commitModePickerSnap(_ finalMode: CameraMode, gestureID: UUID) {
        recordModePickerEvent(
            "mode_gesture_centered",
            gestureID: gestureID,
            source: "drag",
            pendingMode: finalMode,
            finalMode: finalMode
        )
        let effect = modePickerInteraction.reduce(
            .snap(gestureID: gestureID, finalMode: finalMode),
            currentMode: pickerCurrentMode
        )
        if case .selectMode(let committedMode)? = effect {
            mode = committedMode
            modePickerCenteredID = committedMode.rawValue
            recordModePickerEvent(
                "mode_gesture_commit",
                gestureID: gestureID,
                source: "drag",
                finalMode: committedMode,
                commitCount: modePickerInteraction.commitCount
            )
        }
        modePickerDragging = false
        modePickerCommitScheduled = false
        modePickerHorizontalDrag = 0
        modePickerLastTranslation = .zero
        modePickerLastPredictedEndTranslation = .zero
        clearModePickerDragOccurrence()
    }

    private func clearModePickerDragOccurrence() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            guard !self.modePickerDragging else { return }
            modePickerDragOccurred = false
        }
    }

    private func cancelModePickerSnapForNewDrag() {
        guard let gestureID = modePickerInteraction.gestureID else {
            modePickerCommitScheduled = false
            modePickerDragging = false
            return
        }
        recordModePickerEvent(
            "mode_gesture_cancel",
            gestureID: gestureID,
            source: "new_drag_during_snap",
            pendingMode: modePickerInteraction.state.pendingMode
        )
        modePickerInteraction.reduce(
            .cancelDrag(gestureID: gestureID),
            currentMode: pickerCurrentMode
        )
        modePickerCommitScheduled = false
        modePickerDragging = false
        modePickerHorizontalDrag = 0
        modePickerLastTranslation = .zero
        modePickerLastPredictedEndTranslation = .zero
        // REVIEW1117-UI: without a commit or onEnded nothing else clears this, and every bottom button stays dead.
        clearModePickerDragOccurrence()
    }

    private func handleModePickerTap(_ candidate: CameraMode) {
        guard !modePickerDragInProgress, !modePickerDragging else { return }
        let gestureID = UUID()
        recordModePickerEvent(
            "mode_gesture_begin",
            gestureID: gestureID,
            source: "tap",
            pendingMode: candidate
        )
        commitCenteredMode(candidate, gestureID: gestureID, source: "tap")
    }

    private func commitCenteredMode(_ candidate: CameraMode, gestureID: UUID, source: String) {
        let effect = modePickerInteraction.reduce(
            .tap(candidate),
            currentMode: pickerCurrentMode
        )
        if case .selectMode(let committedMode)? = effect {
            // STACKFIX1123: the mode change ran `setMode` and the SwiftUI update it triggers nested inside
            // this gesture's event stack, which in a Debug build (large -Onone frames) overflowed the
            // main thread's 1 MB stack (`___chkstk_darwin`, builds 143/145). Starting it from a fresh
            // run-loop turn leaves that stack out of the chain.
            DispatchQueue.main.async {
                withAnimation(.interactiveSpring(response: 0.2, dampingFraction: 0.9)) {
                    mode = committedMode
                    modePickerCenteredID = committedMode.rawValue
                }
            }
        }
        recordModePickerEvent(
            "mode_gesture_commit",
            gestureID: gestureID,
            source: source,
            finalMode: candidate,
            commitCount: modePickerInteraction.commitCount
        )
    }

    private func recordModePickerEvent(
        _ event: String,
        gestureID: UUID,
        source: String,
        pendingMode: CameraMode? = nil,
        finalMode: CameraMode? = nil,
        translation: CGSize? = nil,
        predictedEndTranslation: CGSize? = nil,
        commitCount: Int? = nil
    ) {
        var fields: [String: String] = [
            "operation_id": gestureID.uuidString,
            "source": source,
            "source_mode": mode.rawValue,
            "pending_mode": pendingMode?.rawValue ?? "none",
            "final_mode": finalMode?.rawValue ?? "none",
            "interaction_phase": modePickerInteraction.phase.rawValue
        ]
        if let translation {
            fields["translation"] = String(describing: translation)
        }
        if let predictedEndTranslation {
            fields["predicted_end_translation"] = String(describing: predictedEndTranslation)
            fields["velocity_estimate"] = String(
                describing: CGSize(
                    width: predictedEndTranslation.width - (translation?.width ?? 0),
                    height: predictedEndTranslation.height - (translation?.height ?? 0)
                )
            )
        }
        if let commitCount {
            fields["commit_count"] = String(commitCount)
        }
        CameraDiagnostics.shared.record(event, fields: fields)
    }

    private var shutterBar: some View {
        return VStack(spacing: 0) {
            ZStack {
                ZStack {
                    captureButton
                    if isPhotoIntervalRunning, photoIntervalShutterSeconds > 0 {
                        photoIntervalRing(seconds: photoIntervalShutterSeconds)
                    }
                    shutterModeTitle
                        .frame(
                            width: CameraUIControlMetrics.modeItemWidth,
                            height: CameraUIControlMetrics.modeItemHeight
                        )
                        .opacity(isPhotoIntervalRunning ? 0 : 1)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 82)
        }
        .padding(.horizontal, 28)
        .frame(height: 110)
    }

    /// INTRING1123 (user): Photo with an interval set shows the interval under PHOTO in the shutter.
    var photoIntervalShutterSeconds: Double {
        guard mode == .photo, !isRecording else { return 0 }
        return settings.photoIntervalSeconds
    }

    static func photoIntervalLabel(_ seconds: Double) -> String {
        seconds >= 1 || seconds <= 0
            ? "\(Int(seconds.rounded()))s"
            : "\(seconds.formatted(.number.precision(.fractionLength(1))))s"
    }

    /// INTRING1123 (user): while interval photos run, a red arc goes once round the shutter per
    /// interval (1 s → one turn a second, 10 s → one turn every ten seconds). Same timing as the loop,
    /// which shoots and then waits `max(1, seconds)`.
    private static func photoIntervalProgress(startedUptime: TimeInterval?, now: TimeInterval, period: Double,
                                              redrawDate: Date) -> Double {
        let elapsed = max(0, now - (startedUptime ?? now))
        return elapsed.truncatingRemainder(dividingBy: period) / period
    }

    private func photoIntervalRing(seconds: Double) -> some View {
        let period = max(1, seconds)
        return TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
            // RELREVIEW1124 (V4): `context.date` only drives the redraw; the elapsed time is the monotonic clock's.
            let progress = Self.photoIntervalProgress(
                startedUptime: photoIntervalStartedUptime, now: ProcessInfo.processInfo.systemUptime,
                period: period, redrawDate: context.date)
            return Circle()
                .trim(from: 0, to: progress)
                .stroke(Color.red, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: CameraUIControlMetrics.videoShutterDiameter,
                       height: CameraUIControlMetrics.videoShutterDiameter)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var captureButton: some View {
        Button {
            guard !modePickerDragging, !modePickerDragOccurred else { return }
            recordControlAction(
                "capture_pressed",
                surface: "shutter",
                fields: ["capture_state": isRecording ? "recording" : (isCaptureDisabled ? "busy" : "idle")]
            )
            onCapture()
        } label: {
            CameraCaptureVisual(
                style: isPhotoIntervalRunning
                    ? .video(isRecording: true)
                    : mode.usesVideoShutter || isRecording
                    ? .video(isRecording: recordingControlPhase == .starting
                        || (isRecording && recordingControlPhase != .finishing))
                    : .photo
            )
        }
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.35)
                .sequenced(before: DragGesture(minimumDistance: 0))
                .onChanged { value in
                    guard !isCaptureDisabled, mode.isPhotoMode, capability.supportsQuickTake else { return }
                    if case .second(true, _) = value, !quickTakeGestureStarted {
                        quickTakeGestureStarted = true
                        onQuickTake()
                    }
                }
                .onEnded { value in
                    if quickTakeGestureStarted {
                        quickTakeGestureStarted = false
                        guard !isCaptureDisabled else { return }
                        onCapture()
                    } else if case .second(true, _) = value {
                        quickTakeGestureStarted = false
                    }
                },
            including: RecordingCaptureActionPolicy.enablesQuickTakeGesture(
                isPhotoMode: mode.isPhotoMode, supported: capability.supportsQuickTake,
                phase: recordingControlPhase, gestureAlreadyActive: quickTakeGestureStarted) ? .all : .none
        )
        .simultaneousGesture(bottomButtonModeDragGesture, including: .all)
        .accessibilityLabel(
            recordingControlPhase == .starting ? "Cancel recording start"
                : recordingControlPhase == .finishing ? "Restart recording"
                : isPhotoIntervalRunning ? "Stop interval photos"
                : (mode.usesVideoShutter || isRecording)
                ? (isRecording ? cameraUIString("camera.recording.stop") : cameraUIString("camera.recording.start"))
                : cameraUIString("camera.capture.photo")
        )
        .accessibilityHint(
            (mode.usesVideoShutter || isRecording)
                ? cameraUIString("camera.capture.videoHint")
                : cameraUIString("camera.capture.photoHint")
        )
        .accessibilityIdentifier(CameraUIAccessibilityID.capture)
        // UXOPT1024S: 처리 중에는 값이 "busy"이고 상태가 "in progress"라 둘을 합치면
        // 같은 말을 두 번 한다. 상태가 이미 말하는 경우 값은 비운다.
        .bokkiControlStatus(captureStatus, value: recordingRestartQueued ? "restart_queued"
            : (recordingControlPhase == .idle
                ? (isCaptureDisabled ? nil : "idle")
                : recordingControlPhase.rawValue))
    }

    var bottomControls: some View {
        VStack(spacing: 16) {
            if !settings.usesMultiCamSession && mode != .multiPhoto {
                lensStrip
                    .opacity(hidesLensStrip ? 0 : 1)
                    .allowsHitTesting(!modeSwitchOnly && !hidesLensStrip)
                    .accessibilityHidden(modeSwitchOnly || hidesLensStrip)
            }

            ZStack(alignment: .bottom) {
                modePicker
                    .offset(y: CameraUIControlMetrics.modePickerVerticalOffset)

                bottomBar
                    .frame(height: 72)
                    .offset(y: CameraUIControlMetrics.sideControlVerticalOffset)
                    .allowsHitTesting(!modeSwitchOnly)
                    .accessibilityHidden(modeSwitchOnly)

                shutterBar
                    .offset(y: CameraUIControlMetrics.shutterVerticalOffset)
                    .allowsHitTesting(!modeSwitchOnly)
                    .accessibilityHidden(modeSwitchOnly)
            }
            .frame(height: 160)
            .overlay(alignment: .top) {
                captureInfoRow
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(height: 28, alignment: .bottom)
                    .offset(y: -12)
                    .opacity(hidesLensStrip ? 0 : 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(modeSwitchOnly || hidesLensStrip)
            }
            // OVLMENU1029B: while an overlay grid is edited the editor's rows take this band.
            .opacity(hidesLensStrip ? 0 : 1)
            .allowsHitTesting(!hidesLensStrip)
            .accessibilityHidden(hidesLensStrip)
            .background(alignment: .center) {
                RoundedRectangle(
                    cornerRadius: CameraUIControlMetrics.bottomControlsCornerRadius,
                    style: .continuous
                )
                    .fill(.black.opacity(hidesLensStrip ? 0 : 0.42))
                    .frame(height: 112)
                    .padding(.horizontal, 8)
                    .offset(y: 3)
                    .allowsHitTesting(false)
            }
            .onChange(of: modePickerDragInProgress) { wasInProgress, isInProgress in
                guard wasInProgress,
                      !isInProgress,
                      modePickerDragging,
                      !modePickerCommitScheduled else { return }
                let gestureID = modePickerInteraction.gestureID ?? UUID()
                recordModePickerEvent(
                    "mode_gesture_release",
                    gestureID: gestureID,
                    source: "bottom_controls_cancelled_outside",
                    pendingMode: modePickerInteraction.state.pendingMode,
                    translation: modePickerLastTranslation,
                    predictedEndTranslation: modePickerLastPredictedEndTranslation
                )
                finishModePickerSwipe(
                    translation: modePickerLastTranslation.width,
                    predictedEndTranslation: modePickerLastPredictedEndTranslation.width,
                    gestureID: gestureID
                )
            }
        }
        .frame(
            height: settings.usesMultiCamSession || mode == .multiPhoto
                ? ShotGuideCameraControlMetrics.multiCameraBottomControlsHeight
                : CameraUIControlMetrics.bottomControlsHeight
        )
        .offset(y: bottomControlsVerticalOffset)
        // HUDREC1009: empty control space lets through HUD widget editing.
    }

    private var recordsVideoTimeLapse: Bool {
        settings.singleCameraMode == .video && settings.timeLapseIntervalSeconds > 0 && !settings.usesMultiCamSession
    }

    private var bottomBar: some View {
        ZStack {
            if isRecording && mode != .timeLapse {
                HStack {
                    // RECFAIL1116: a Video time-lapse take (frame interval set) cannot pause; no pause button.
                    // RELQA1121: a multi-camera take (Multi Camera, two-camera Creator) cannot pause; the button
                    // was shown and did nothing.
                    if !recordsVideoTimeLapse, !settings.usesMultiCamSession {
                        Button(action: onPauseRecording) {
                            Image(systemName: isRecordingPaused ? "play.fill" : "pause.fill")
                                .font(.title2.weight(.semibold))
                                .frame(width: 52, height: 52)
                                .background(BokkiColors.backdrop.color, in: Circle())
                        }
                        .accessibilityLabel(isRecordingPaused ? cameraUIString("camera.recording.resume") : cameraUIString("camera.recording.pause"))
                        .accessibilityIdentifier("shotguide.camera.recording.pauseResume")
                    }

                    Spacer(minLength: 0)

                    Button(action: onPhotoDuringRecording) {
                        Image(systemName: "camera.fill")
                            .font(.title2.weight(.semibold))
                            .frame(width: 52, height: 52)
                            .background(BokkiColors.backdrop.color, in: Circle())
                    }
                    .accessibilityLabel(cameraUIString("camera.capture.photoDuringVideo"))
                    .accessibilityIdentifier(CameraUIAccessibilityID.photoDuringRecording)
                    // UXOPT1024S: 사유를 값·힌트에 두 번 적던 자리. 이제 상태가 한 번 말한다.
                    .bokkiControlStatus(photoDuringRecordingStatus)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 22)
            } else {
                HStack(spacing: 0) {
                    recentButton
                    Spacer(minLength: 0)
                    Button {
                        guard !modePickerDragging, !modePickerDragOccurred else { return }
                        onFlipCamera()
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath.camera")
                            .font(.system(size: 23, weight: .semibold))
                            .frame(width: 52, height: 52)
                            .background(BokkiColors.backdrop.color, in: Circle())
                    }
                    .simultaneousGesture(bottomButtonModeDragGesture, including: .all)
                    .accessibilityLabel(cameraUIString("camera.capture.flip"))
                    .accessibilityIdentifier("shotguide.camera.flip")
                    .bokkiControlStatus(flipCameraStatus,
                                        value: settings.position == .front ? "front" : "back")
                }
                .padding(.horizontal, 22)
            }
        }
        .padding(.top, 0)
        .padding(.bottom, 0)
        .frame(maxWidth: .infinity)
        .frame(height: 72)
    }

    private var recentButton: some View {
        Button {
            guard !modePickerDragging, !modePickerDragOccurred else { return }
            onRecentCapture()
        } label: {
            recentButtonLabel
        }
        .simultaneousGesture(bottomButtonModeDragGesture, including: .all)
        .accessibilityLabel(recentThumbnail == nil ? cameraUIString("camera.capture.photos") : cameraUIString("camera.capture.recent"))
        .accessibilityHint(cameraUIString("camera.capture.recentHint"))
        .accessibilityIdentifier("shotguide.camera.recent")
    }

    private var recentButtonLabel: some View {
        Group {
            if let recentThumbnail {
                recentThumbnail
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "photo.on.rectangle")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.82))
            }
        }
        .frame(width: 52, height: 52)
        .background(.black.opacity(0.44), in: Circle())
        .clipShape(Circle())
        .overlay {
            Circle().stroke(.white.opacity(0.34), lineWidth: 1)
        }
    }

    private var shutterModeTitle: some View {
        VStack(spacing: 1) {
            Text(recordingControlTitle ?? displayedShutterMode.controlTitle)
                .font(.system(size: shutterModeTitleFontSize(for: displayedShutterMode), weight: .semibold))
            if recordingControlTitle == nil, displayedShutterMode == .photo, photoIntervalShutterSeconds > 0 {
                Text(Self.photoIntervalLabel(photoIntervalShutterSeconds))
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
            }
        }
        .foregroundStyle(
            displayedShutterMode.usesVideoShutter || isRecording
                ? Color.white
                : Color.black.opacity(0.78)
        )
        .lineLimit(2)
        .minimumScaleFactor(0.65)
        .allowsTightening(true)
        .multilineTextAlignment(.center)
        .frame(width: CameraUIControlMetrics.modeTextWidth)
        .rotationEffect(.degrees(contentRotationDegrees))
        .allowsHitTesting(false)
        .accessibilityIdentifier(CameraUIAccessibilityID.captureModeLabel)
        .accessibilityValue(mode.rawValue)
    }

    private func shutterModeTitleFontSize(for mode: CameraMode) -> CGFloat {
        switch mode {
        case .dualCapture, .creator, .dualAspect:
            10
        case .video, .cinematic, .slowMotion, .timeLapse, .spatialVideo, .multiPhoto:
            11
        default:
            13
        }
    }

    func compactToggle(title: String, symbol: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Label(title, systemImage: symbol)
                .labelStyle(.titleAndIcon)
                .font(CameraSettingsUIStyle.rowFont)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
        }
        .toggleStyle(.button)
        .tint(.yellow)
        .frame(maxWidth: .infinity, minHeight: CameraSettingsUIStyle.rowMinimumHeight)
        .accessibilityLabel(title)
    }

    func timeLapseIntervalTitle(_ interval: Double) -> String {
        if interval >= 60 {
            let minutes = interval / 60
            return minutes == minutes.rounded() ? "\(Int(minutes))m" : String(format: "%.1fm", minutes)
        }
        return interval == interval.rounded() ? "\(Int(interval))s" : String(format: "%.1fs", interval)
    }

    func actionButton(title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(CameraSettingsUIStyle.rowFont)
                .frame(maxWidth: .infinity, minHeight: CameraSettingsUIStyle.rowMinimumHeight)
                .cameraSettingsRowSurface()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    func settingMenu<Content: View>(
        title: String,
        value: String,
        dismissOnContentTap: Bool = true,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        DropdownSettingMenu(
            title: title,
            value: value,
            maxHeight: inlinePopoverHeight,
            dismissOnContentTap: dismissOnContentTap,
            content: content
        )
    }

    func stampBinding(_ keyPath: WritableKeyPath<ShotGuideCaptureSettings, Bool>) -> Binding<Bool> {
        Binding(
            get: { settings[keyPath: keyPath] },
            set: { settings[keyPath: keyPath] = $0; notifySettingsChanged() }
        )
    }

    func shutterTitle(_ duration: Double) -> String {
        guard duration > 0 else { return cameraUIString("camera.value.automatic") }
        if duration >= 1 { return "\(duration.formatted(.number.precision(.fractionLength(1))))s" }
        return "1/\(Int((1 / duration).rounded()))"
    }

    func whiteBalanceModeTitle(_ mode: CaptureWhiteBalanceControlMode) -> String {
        switch mode {
        case .automatic: return cameraUIString("camera.value.automatic")
        case .locked: return cameraUIString("camera.value.locked")
        case .manual: return cameraUIString("camera.value.manual")
        }
    }

    func cinematicFocusTitle(_ behavior: CaptureCinematicFocusBehavior) -> String {
        switch behavior {
        case .automatic: return cameraUIString("camera.value.automatic")
        case .tracking: return cameraUIString("camera.value.tracking")
        case .fixed: return cameraUIString("camera.value.fixed")
        }
    }

    func isSelectedZoom(_ factor: Double) -> Bool {
        LensStripPolicy.isSelected(factor, zoomFactor: settings.zoomFactor)
    }

    func zoomPresetTitle(_ factor: Double, selected: Bool) -> String {
        let number: String
        if factor < 1 {
            number = factor.formatted(.number.precision(.fractionLength(1))).replacingOccurrences(of: "0", with: "")
        } else if factor.rounded() == factor {
            number = String(Int(factor))
        } else {
            number = factor.formatted(.number.precision(.fractionLength(1)))
        }
        return selected ? "\(number)x" : number
    }

    func cycleLightMode() {
        guard currentLightSupported else { return }
        if mode.requiresVideoRecording {
            settings.torchLevel = lightEnabled ? 0 : 1
        } else if mode == .multiPhoto {
            settings.flashMode = settings.flashMode == .on ? .off : .on
        } else {
            switch settings.flashMode {
            case .off: settings.flashMode = .auto
            case .auto: settings.flashMode = .on
            case .on: settings.flashMode = .off
            }
        }
        notifySettingsChanged()
    }

    func outputStoragePolicyTitle(_ policy: CaptureOutputStoragePolicy) -> String {
        switch policy {
        case .processedOnly:
            return cameraUIString("camera.output.processedOnly")
        case .originalAndProcessed:
            return cameraUIString("camera.output.originalAndProcessed")
        }
    }

    /// Drops the " · A:B" aspect suffix that displayLabel appends, so the
    /// resolution readback shows the pixel dimensions only.
    static func resolutionOnly(_ label: String) -> String {
        if let range = label.range(of: " · ") {
            return String(label[..<range.lowerBound])
        }
        return label
    }

    private func modeDisplayTitle(_ mode: CameraMode) -> String {
        mode.controlTitle
    }

    func videoResolutionLabel(_ resolution: CaptureVideoResolution) -> String {
        Self.resolutionOnly(resolution.displayLabel(portrait: outputIsPortrait))
    }

    func videoCodecLabel(_ codec: CaptureVideoCodec) -> String {
        switch codec {
        case .h264: return "H.264"
        case .hevc: return "HEVC"
        case .proRes422: return "ProRes"
        case .av1Experimental: return "AV1 Experimental"
        }
    }

    func videoPerformancePolicyTitle(_ policy: VideoPerformancePolicy) -> String {
        switch policy {
        case .automatic: cameraUIString("camera.videoPolicy.automatic")
        case .resolutionAndFrameRatePriority: cameraUIString("camera.videoPolicy.resolutionFrameRate")
        case .qualityPriority: cameraUIString("camera.videoPolicy.quality")
        case .manual: cameraUIString("camera.videoPolicy.manual")
        }
    }

    func videoEncodingQualityTitle(_ quality: VideoEncodingQualityFloor) -> String {
        switch quality {
        case .high: cameraUIString("camera.encodingQuality.high")
        case .balanced: cameraUIString("camera.encodingQuality.balanced")
        case .economy: cameraUIString("camera.encodingQuality.economy")
        }
    }

    func encoderTopologyTitle(_ topology: DualEncoderTopology) -> String {
        switch topology {
        case .automatic: cameraUIString("camera.encoderTopology.automatic")
        case .hardwareHardware: cameraUIString("camera.encoderTopology.hardware")
        case .hardwareSoftware, .softwareHardware:
            cameraUIString("camera.encoderTopology.unavailableMixed")
        }
    }

    func multiCamProcessingModeTitle(_ mode: MultiCamProcessingMode) -> String {
        switch mode {
        case .hardwareOnly: cameraUIString("camera.multiCamProcessing.hardwareOnly")
        case .softwareAndHardware: cameraUIString("camera.multiCamProcessing.softwareAndHardware")
        }
    }

    func notifySettingsChanged() {
        CameraDiagnostics.shared.record("camera_ui_settings_applied", fields: [
            "mode": settings.mode.rawValue,
            "position": settings.position.rawValue,
            "lens_id": settings.lensID ?? "automatic",
            "zoom": String(format: "%.3f", settings.zoomFactor),
            "exposure_bias": String(format: "%.3f", settings.exposureBias),
            "photo_codec": settings.photoCodec.rawValue,
            "photo_resolution": settings.photoResolution.rawValue,
            "video_resolution": settings.videoResolution.rawValue,
            "frame_rate": String(format: "%.3f", settings.frameRate),
            "video_codec": settings.videoCodec.rawValue,
            "hdr": String(settings.hdrEnabled),
            "multicam_processing_mode": settings.multiCamProcessingMode.rawValue,
            "stabilization": settings.stabilization.rawValue,
            "include_audio": String(settings.includeAudio),
            "portrait_lighting_effect": settings.portraitLightingEffect.rawValue,
            "portrait_lighting_intensity": String(format: "%.3f", portraitLightingIntensityValue),
            "cinematic_status": capability.cinematicStatus.readbackValue,
            // APRFIX1015: distinguish UI request and native readback during verification.
            "aperture_requested": String(settings.simulatedAperture),
            "aperture_manual": String(settings.softwareApertureEnabled),
            "portrait_aperture_requested": String(settings.portraitEffects.sanitizedApertureFNumber),
            "hardware_aperture_status": capability.hardwareApertureStatus.readbackValue
        ])
        onSettingsChanged(settings)
    }

    private func recordControlAction(
        _ action: String,
        surface: String,
        fields: [String: String] = [:]
    ) {
        var details = fields
        details["action"] = action
        details["surface"] = surface
        details["interaction_id"] = UUID().uuidString
        details["mode"] = mode.rawValue
        details["expanded"] = String(isExpanded)
        details["recording"] = String(isRecording)
        details["capture_ready"] = String(isCaptureReady)
        CameraDiagnostics.shared.record("camera_ui_control_action", fields: details)
    }

    @ViewBuilder
    func gridSelectionMenuItems(presented: Binding<Bool>) -> some View {
        // A choice closes the menu, then acts.
        let close = { presented.wrappedValue = false }
        CameraGridSettingsPanel(
            settings: $settings,
            isGridSelectionPopoverPresented: presented,
            configuredOverlayGridSlots: configuredOverlayGridSlots,
            configuredOverlayPhotoSlots: configuredOverlayPhotoSlots,
            isGridSelectionEmpty: isGridSelectionEmpty,
            isBuiltInGridSelectionEmpty: isBuiltInGridSelectionEmpty,
            nByNGridTitle: nByNGridTitle,
            clearGridSelection: { close(); clearGridSelection() },
            clearOverlayGridSelection: { close(); clearOverlayGridSelection() },
            setGridPreset: { close(); setGridPreset($0) },
            setGridDimension: { close(); setGridDimension($0) },
            onOverlayGridSlot: onOverlayGridSlot,
            onOverlayGridPhotoSelected: onOverlayGridPhotoSelected,
            onOverlayGridPhotoRemoved: onOverlayGridPhotoRemoved,
            onOverlaySlotToggle: onOverlaySlotToggle,
            onOverlayGridLayerToggle: onOverlayGridLayerToggle,
            onOverlayPhotoLayerToggle: onOverlayPhotoLayerToggle,
            gridPresetTitle: gridPresetTitle
        )
    }

    func setGridPreset(_ preset: CameraGridPreset) {
        settings.gridPreset = preset
        settings.nByNGridDimension = nil
        CameraDiagnostics.shared.record("grid_preset_changed", fields: [
            "preset": preset.rawValue,
            "mode": mode.rawValue
        ])
        notifySettingsChanged()
    }

    func setGridDimension(_ dimension: Int) {
        settings.nByNGridDimension = min(
            max(dimension, CameraGridLayerKind.minimumDimension),
            CameraGridLayerKind.maximumDimension
        )
        settings.gridPreset = .off
        notifySettingsChanged()
    }

    func clearOverlayGridSelection() {
        settings.overlayGridSlot = nil
        notifySettingsChanged()
    }

    func clearGridSelection() {
        settings.gridPreset = .off
        settings.nByNGridDimension = nil
        settings.overlayGridSlot = nil
        notifySettingsChanged()
    }

    func gridPresetTitle(_ preset: CameraGridPreset) -> String {
        cameraUIString(preset.localizationKey)
    }
}
