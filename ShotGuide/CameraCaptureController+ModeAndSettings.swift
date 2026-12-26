import enum CameraCore.RecordingPhotoLibraryPolicy
import enum CameraCore.RecordingControlPhase
import enum CameraCore.RecordingCaptureActionPolicy
import enum CameraCore.AppScreenRecordingPolicy
import enum CameraCore.CaptureLUTPublicationPolicy
import enum CameraCore.RideHUDMapCameraPolicy
import enum CameraCore.RideHUDMapOrientation
@preconcurrency import AVFoundation
import struct CameraCore.PhotoQRCodePayload
import struct CameraCore.RecordingElapsedClock
import Observation
import AVKit
import os
import CoreVideo
import CameraHardwareKit
import CameraInteractionKit
import CameraMediaProcessing
import CameraPreviewKit
import CameraSessionRuntime
import SingleCameraModeRuntime
import StillModes
import enum CameraCore.CameraMode
import enum CameraCore.HorizonLockMode
import enum CameraCore.CameraPhysicalOrientation
import struct CameraCore.CaptureGeneration
import struct CameraCore.CaptureGraphPlan
import enum CameraCore.CaptureOutputStoragePolicy
import struct CameraCore.CaptureGraphSignature
import struct CameraCore.CaptureReadiness
import enum CameraCore.CaptureResourceReadiness
import enum CameraCore.MultiCameraRole
import struct CameraCore.CaptureClock
import struct CameraCore.MultiPhotoLUTConfiguration
import struct CameraCore.MultiPhotoCapturePlan
import struct CameraCore.MultiPhotoPreviewPlan
import struct CameraCore.MultiPhotoCaptureManifest
import struct CameraCore.MultiPhotoTake
import struct CameraCore.MultiPhotoPhaseTiming
import struct CameraCore.MultiPhotoDimensions
import struct CameraCore.MultiPhotoCalibrationProfile
import enum CameraCore.MultiPhotoCompositionFOV
import struct CameraCore.MultiPhotoCompositionRequest
import CameraModesKit
import CameraUI
import CameraContracts
import DeviceHealthKit
import MultiCameraModes
import Combine
import LUTKit
import VideoModes
@preconcurrency import CoreLocation
import CoreMotion
import CryptoKit
import class MultiPhotoModeRuntime.MultiPhotoCaptureService
import struct MultiPhotoModeRuntime.MultiPhotoFocusState
import struct MultiPhotoModeRuntime.MultiPhotoMemoryResult
import struct MultiPhotoModeRuntime.MultiPhotoProcessingProgress
import struct MultiPhotoModeRuntime.MultiPhotoStagedResult
import enum MultiPhotoModeRuntime.MultiPhotoProductionResultPolicy
import enum DualCameraEngine.DualEncoderTopology
import enum DualCameraEngine.VideoEncodingQualityFloor
import enum DualCameraEngine.VideoPerformancePolicy
import enum ImagePipeline.MultiPhotoOutputFormat
import ImageIO
import struct LUTKit.LUTLibrary
import Photos
import SensorEngine
import SwiftUI
import UIKit

// REFCTRL1112: methods of CameraCaptureController, moved out of CameraCaptureController.swift unchanged.

extension CameraCaptureController {
    func finishRecordingForShutdown(deferPhotoLibrarySave: Bool) {
        if isRecording || recordingFinalizeTask != nil {
            beginRecordingFinalizationBackgroundTask()
        }
        if isRecording, recordingFinalizeTask == nil {
            stopRecording(deferPhotoLibrarySave: deferPhotoLibrarySave)
        }
    }

    func cancelPendingRecordingStart() -> Task<Void, Never>? {
        let pendingRecordingStart = recordingStartTask
        recordingStartTask?.cancel()
        recordingStartTask = nil
        return pendingRecordingStart
    }

    func invalidateSessionGeneration() {
        isGraphRecoveryInProgress = false
        // The cancelled startup no longer owns this generation, so its defer cannot release busy.
        if isModeTransitioning { isBusy = false }
        isModeTransitioning = false
        hasActiveCaptureSession = false
        activeCaptureGraph = .none
        lifecycleGeneration &+= 1
    }

    func cancelSessionMonitoringAndCapture() {
        lifecycleTasks.cancelStartupRetry()
        invalidateCaptureTask(resetBusy: true)
        invalidateMultiPhotoProcessingPresentation()
        dualResourceMonitorTask?.cancel()
        dualResourceMonitorTask = nil
    }

    func stopCaptureSession(backgroundTaskGeneration: UInt64?) {
        endDeviceOrientationNotifications()
        CoreMotionHorizonLockSource.cancelPrefetch()
        invalidateHorizonLockPreflight()
        finishRecordingForShutdown(deferPhotoLibrarySave: false)
        let pendingRecordingStart = cancelPendingRecordingStart()
        let pendingRecordingFinalization = recordingFinalizeTask
        isLifecycleActive = false
        updateLocationService(active: false)
        invalidateSessionGeneration()
        let pendingStartup = startupTask
        pendingStartup?.cancel()
        startupTask = nil
        cancelSessionMonitoringAndCapture()
        deferredControlTask?.cancel()
        deferredControlTask = nil
        deferredCameraControl = nil
        levelMonitor.stop()
        audioWaveformMeter.reset()
        CameraDiagnostics.shared.record("camera_controller_stop", fields: [
            "mode": settings.mode.rawValue,
            "is_recording": String(isRecording)
        ])
        let previousShutdown = shutdownTask
        let stopGeneration = lifecycleGeneration
        shutdownTask = Task { [self] in
            await previousShutdown?.value
            await pendingStartup?.value
            await pendingRecordingStart?.value
            await pendingRecordingFinalization?.value
            defer {
                if let backgroundTaskGeneration {
                    endSensorShutdownBackgroundTask(generation: backgroundTaskGeneration)
                }
            }
            await resetAllCaptureResources(reason: "lifecycle_stop")
            guard !isLifecycleActive, lifecycleGeneration == stopGeneration else { return }
            endRecordingFinalizationBackgroundTask()
            CameraLaunchJournal.markClean()
            CameraDiagnostics.shared.record("camera_controller_stopped_cleanly", fields: [
                "generation": String(stopGeneration)
            ])
        }
    }

    /// QUELOG1031: one diagnostics event per processing-queue item (video and photo), with the full
    /// failure reason, stage, planned operations and source count, so a failed job can be read from
    /// the exported log alone.
    nonisolated static func recordProcessingQueueSnapshot() async {
        let video = await DeferredCaptureProcessing.shared.queueSnapshot()
        let photo = await DeferredPhotoProcessing.shared.queueSnapshot()
        CameraDiagnostics.shared.record("processing_queue_snapshot", fields: [
            "video_items": String(video.count),
            "photo_items": String(photo.count),
            "failed_items": String((video + photo).filter { $0.reason != nil && !$0.completed }.count)
        ])
        for item in video + photo {
            CameraDiagnostics.shared.record("processing_queue_item", fields: [
                "id": item.id,
                "kind": item.kind,
                "captured_at": DiagnosticTimestamp.iso8601.string(from: item.capturedAt),
                "stage": item.stage,
                "completed": String(item.completed),
                "can_retry": String(item.canRetry),
                "originals_saved": String(item.originalsSaved),
                "reason": item.reason ?? "none",
                "detail": item.processingDetail ?? "none",
                "operations": item.operations.map { $0.kind.rawValue + ($0.value.map { "=" + $0 } ?? "") }
                    .joined(separator: ","),
                "sources": String(item.sourceCount),
                "output_format": item.outputFormat ?? "none",
                "storage_policy": item.storagePolicy.map { String(describing: $0) } ?? "none",
                "saves_to_photos": String(item.savesToPhotos)
            ])
        }
    }

    func handleAudioWaveformSnapshots(_ snapshots: [AudioWaveformSnapshot]) {
        if settings.mode == .video,
           !Self.audioWaveformsMatchVideoCamera(snapshots, position: settings.position) {
            audioWaveforms = []
            return
        }
        guard !snapshots.isEmpty else {
            let shouldRetainDuringTransition = Self.shouldRetainAudioWaveforms(
                duringModeTransition: isModeTransitioning,
                targetMode: settings.mode,
                hasDisplayedWaveforms: !audioWaveforms.isEmpty
            )
            let shouldRetainForActiveVideoPresentation = isLifecycleActive
                && settings.mode.requiresVideoRecording
                && settings.mode != .timeLapse
                && !audioWaveforms.isEmpty
            if !shouldRetainDuringTransition && !shouldRetainForActiveVideoPresentation {
                audioWaveforms = []
            }
            audioWaveformSeenRoles.removeAll()
            audioWaveformTelemetryStartedUptime = 0
            audioWaveformTelemetrySnapshotCount = 0
            reliabilitySoakWaveformValue = "pending"
            return
        }

        let isFirstSampleForGeneration = audioWaveformSeenRoles.isEmpty
        // LITE1103: levels go to the meter layers; the cards redraw on a state change or once a second.
        for snapshot in snapshots { AudioLevelFeed.shared.publish(snapshot) }
        let cardsUptime = ProcessInfo.processInfo.systemUptime
        if snapshots.count != audioWaveforms.count
            || zip(snapshots, audioWaveforms).contains(where: { $0.cardsDiffer($1) })
            || cardsUptime - audioWaveformCardsUptime >= 1 {
            audioWaveformCardsUptime = cardsUptime
            audioWaveforms = snapshots
        }
        if isFirstSampleForGeneration {
            CameraDiagnostics.shared.record("audio_waveform_first_sample_ready", fields: [
                "mode": settings.mode.rawValue,
                "route_count": String(snapshots.count),
                "route_prepared": String(microphoneReadiness.overallReadiness == .ready)
            ])
            audioWaveformNoSampleCheck?.cancel()
            recordAudioWaveformWidgetState(reason: "first_sample")
        }

        for snapshot in snapshots {
            let role = Self.audioWaveformRole(for: snapshot)
            guard audioWaveformSeenRoles.insert(role).inserted else { continue }
            CameraDiagnostics.shared.record("audio_waveform_route_live", fields: [
                "mode": settings.mode.rawValue,
                "role": role,
                "shared": String(snapshot.isShared),
                "rms_db": String(format: "%.1f", snapshot.rmsDecibels),
                "peak_db": String(format: "%.1f", snapshot.peakDecibels),
                "pts_seconds": String(format: "%.6f", snapshot.presentationTime)
            ])
        }

        let uptime = ProcessInfo.processInfo.systemUptime
        if audioWaveformTelemetryStartedUptime == 0 {
            audioWaveformTelemetryStartedUptime = uptime
        }
        audioWaveformTelemetrySnapshotCount += 1
        let telemetryDuration = uptime - audioWaveformTelemetryStartedUptime
        guard telemetryDuration >= 5 else { return }
        let timestamps = snapshots.map(\.presentationTime).filter { $0.isFinite && $0 > 0 }
        let ptsSkewMilliseconds: Double
        if let minimum = timestamps.min(), let maximum = timestamps.max() {
            ptsSkewMilliseconds = max(0, (maximum - minimum) * 1_000)
        } else {
            ptsSkewMilliseconds = 0
        }
        CameraDiagnostics.shared.record("audio_waveform_telemetry", fields: [
            "mode": settings.mode.rawValue,
            "route_count": String(snapshots.count),
            "clipping_routes": String(snapshots.filter(\.isClipping).count),
            "max_peak_db": String(format: "%.1f", snapshots.map(\.peakDecibels).max() ?? -80),
            "pts_skew_ms": String(format: "%.1f", ptsSkewMilliseconds),
            "ui_snapshot_hz": String(
                format: "%.1f",
                Double(audioWaveformTelemetrySnapshotCount) / telemetryDuration
            ),
            "thermal_state": Self.thermalStateName(ProcessInfo.processInfo.thermalState)
        ])
        if requestedReliabilitySoakProfile != nil {
            var sequences: [String: UInt64] = [:]
            for snapshot in snapshots {
                let role = Self.audioWaveformRole(for: snapshot)
                sequences[role] = max(sequences[role, default: 0], snapshot.updateSequence)
            }
            reliabilitySoakWaveformValue = sequences
                .sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value)" }
                .joined(separator: ";")
        }
        audioWaveformTelemetryStartedUptime = uptime
        audioWaveformTelemetrySnapshotCount = 0
    }

    private static func audioWaveformRole(for snapshot: AudioWaveformSnapshot) -> String {
        let route = snapshot.routeID.lowercased()
        if route.contains("front") { return "front" }
        if route.contains("back") { return "back" }
        if route.contains("unused") { return "unused" }
        return snapshot.isShared ? "shared" : "microphone"
    }

    static func thermalStateName(_ state: ProcessInfo.ThermalState) -> String {
        state.shotGuideName
    }

    // STACKFIX1123: Debug (-Onone) gives this function a frame of tens of KB; on a mode switch it nests with
    // three siblings and the SwiftUI layout it triggers, which overflowed the main thread's 1 MB stack
    // (`___chkstk_darwin`, builds 143/145). Optimising just this function keeps the frame small.
    @_optimize(speed)
    func setMode(_ mode: CameraMode) {
        guard Self.isEnabledProductMode(mode) else { return }
        if mode != .photo { stopPhotoInterval(reason: "mode_changed") }
        if startupTask != nil, accessState != .ready {
            deferCameraControl(.mode(mode))
            return
        }
        let resolvedMode = mode == .dualCapture ? multiCameraLayout.engineMode : mode
        // PORFIX1030: the rail no longer lists Portrait, but the "Portrait effects" toggle still enters it.
        let isPortraitEffectsEntry = resolvedMode == .portrait && portraitEffectsAvailable
        if isCameraUIOnly {
            guard availableModes.contains(resolvedMode) || isPortraitEffectsEntry else { return }
            var updated = settings
            updated.mode = resolvedMode
            applySettings(updated, requiresReconfiguration: false)
            return
        }
        invalidateHorizonLockPreflight()
        let isRequestedModeAvailable = availableModes.contains(resolvedMode) || isPortraitEffectsEntry
        let modeChangeDecision = CameraModeChangePolicy.decision(
            requestedMode: resolvedMode,
            currentMode: settings.mode,
            isRequestedModeAvailable: isRequestedModeAvailable,
            isBusy: isBusy,
            isModeTransitioning: isModeTransitioning,
            isRecording: isRecording,
            isPanoramaCapturing: false
        )
        switch modeChangeDecision {
        case .deferUntilIdle:
            deferCameraControl(.mode(resolvedMode))
            return
        case .reject:
            CameraDiagnostics.shared.record("camera_mode_change_rejected", fields: [
                "requested": resolvedMode.rawValue,
                "current": settings.mode.rawValue,
                "busy": String(isBusy),
                "transitioning": String(isModeTransitioning),
                "recording": String(isRecording),
                "available": String(isRequestedModeAvailable)
            ])
            pendingCreatorSingleSensor = nil
            return
        case .unchanged:
            pendingCreatorSingleSensor = nil
            return
        case .change:
            break
        }
        CameraDiagnostics.shared.record("camera_mode_change_requested", fields: [
            "from": settings.mode.rawValue,
            "to": resolvedMode.rawValue
        ])
        // RELREVIEW1122: save the mode being left first. Forcing Creator's PiP before the save wrote PiP into
        // Multi Camera's profile while its layout stayed Speaker or Split, so the bar and the take disagreed on return.
        persistModeProfile()
        if resolvedMode == .creator { enforceCreatorPreviewLayout() }
        pendingModeProfile = nil
        clearPendingLaunchRecovery()
        // VIDPROMPT1122: the prompter turned on from Video opens Creator on one sensor. Set before the lens is
        // carried over, so Video's lens and zoom come along (they are carried between single-sensor modes only).
        let creatorSingleSensor = resolvedMode == .creator ? pendingCreatorSingleSensor : nil
        pendingCreatorSingleSensor = nil
        if modePreferencesEnabled, let profile = CameraModeSettingsStore.shared.profile(for: resolvedMode) {
            pendingModeProfile = profile
            var restored = profile.settings
            if let creatorSingleSensor { restored.creatorSingleSensor = creatorSingleSensor }
            // UIMIN1017A: the still aspect is global. A profile saved while 4:3 was
            // forced would otherwise undo the user's choice on every mode switch.
            restored.photoAspectRatio = settings.photoAspectRatio
            carryTopBarSettings(from: settings, into: &restored)
            // VIDPROMPT1122: one sensor needs a physical lens (the same rule as choosing Single Sensor in Creator).
            if creatorSingleSensor == true,
               !capability.lenses.contains(where: { $0.id == restored.lensID && !$0.isVirtualDevice }) {
                let lenses = capability.lenses.filter { $0.position == restored.position && !$0.isVirtualDevice }
                restored.lensID = (lenses.first { $0.kind == .wide } ?? lenses.first)?.id
                restored.zoomFactor = 1
            }
            // TOPSHR1031: the carried LUT wins over a RAW choice stored with the target mode.
            if restored.photoCodec == .raw, selectedLUTIdentifier != "identity" {
                restored.photoCodec = capability.photoQuality.supportsHEIF ? .heif : .jpeg
            }
            restored.backgroundCompositionEnabled = CameraModeSettingsStore.backgroundCompositionEnabled
            restored.horizonLockCaptureOrientation = nil
            restored.enforceAudioPolicy()
            restored.restoreRideHUDRecordingOutputPreference()
            // FMT1031: a carried lens/zoom can leave a single-camera video mode without a concrete
            // format. The sensor menu then read "—" and the LiDAR substitute (which needs an exact
            // format) never started. Pick the highest format of the lens the mode will run on.
            if restored.mode.requiresVideoRecording, !restored.usesMultiCamSession,
               restored.videoResolution.isAutomatic || restored.videoResolution.width <= 0 {
                applyHighestVideoFormat(&restored)
            }
            applySettings(restored, restoringModePreferences: true)
            audioWaveformMeter.reset()
            return
        }
        var updated = settings
        updated.mode = resolvedMode
        if let creatorSingleSensor { updated.creatorSingleSensor = creatorSingleSensor }
        // PORTRA1003: first-use Portrait starts with its own rendering defaults;
        // persisted profiles still restore every explicit choice above.
        if resolvedMode == .portrait {
            updated.portraitEffects = .init()
            updated.portraitLightingEffect = .natural
            updated.portraitLightingIntensity = 1
            updated.focusControlMode = .automatic
            updated.focusExposureLocked = false
            updated.photoCodec = .heif
            updated.livePhotoEnabled = false
        }
        // MODEGLOBAL1031: the six analysis tools are a top-bar choice, so they stay on across modes.
        #if SHOTGUIDE_RECORDING_ACCEPTANCE
        if LaunchArguments.has(.debugZebra) { updated.zebraEnabled = true }
        #endif
        if resolvedMode != .cinematic { cinematicSubjectStore.subjects = [] }
        let selection = CameraModePolicyRegistry.standard.settingsBySelecting(
            resolvedMode,
            from: updated.contractSettings
        )
        updated.applyModeSelection(selection)
        pinDefaultLensIfNeeded(&updated)
        if resolvedMode == .video, needsInitialVideoDefaults,
           let selection = Self.preferredDefaultVideoFormat(in: capability, hdrEnabled: updated.hdrEnabled, aspect: updated.aspectRatio) {
            updated.position = .back
            updated.lensID = selection.lensID
            updated.zoomFactor = 1
            updated.videoResolution = selection.resolution
            updated.frameRate = selection.frameRate
            needsInitialVideoDefaults = false
            CameraDiagnostics.shared.record("video_initial_format_selected", fields: [
                "resolution": selection.resolution.rawValue,
                "frame_rate": String(selection.frameRate),
                "lens_kind": "wide",
                "zoom": "1"
            ])
        } else if let remembered = modeVideoFormatMemory[Self.modeCameraMemoryKey(for: updated)] {
            updated = remembered.applying(to: updated)
        } else if updated.mode.requiresVideoRecording, !updated.usesMultiCamSession {
            // Use the largest raster and its highest supported rate together.
            applyHighestVideoFormat(&updated)
        }
        if resolvedMode == .multiPhoto { updated.livePhotoEnabled = false }
        updated.enforceAudioPolicy()
        if resolvedMode == .dualAspect,
           !dualAspectPreviewConfiguration.lensConfiguration.hasLensSelection {
            let options = dualAspectLensOptions
            if let defaultLens = options.first(where: { $0.position == .back }) ?? options.first {
                var configuration = dualAspectPreviewConfiguration
                configuration.lensConfiguration = DualAspectLensConfiguration(
                    verticalLensID: defaultLens.id,
                    horizontalLensID: defaultLens.id,
                    sourcePolicy: .sharedSensorCrop
                )
                dualAspectPreviewConfiguration = configuration
            }
        }
        applySettings(updated)
        audioWaveformMeter.reset()
    }

    /// MODEGLOBAL1031: what the top bar sets is one choice for every mode, not one per mode. The per-mode
    /// profile keeps everything else (formats, effects), but these values follow the user across modes.
    /// Values a mode cannot use are ignored by that mode's own pipeline (for example analysis tools in
    /// the multi-sensor modes, or Action stabilization outside video).
    private func carryTopBarSettings(from current: ShotGuideCaptureSettings, into target: inout ShotGuideCaptureSettings) {
        target.histogramEnabled = current.histogramEnabled
        target.zebraEnabled = current.zebraEnabled
        target.focusPeakingEnabled = current.focusPeakingEnabled
        target.waveformEnabled = current.waveformEnabled
        target.rgbParadeEnabled = current.rgbParadeEnabled
        target.vectorscopeEnabled = current.vectorscopeEnabled
        target.timerDuration = current.timerDuration
        target.levelEnabled = current.levelEnabled
        target.ultraWideDistortionCorrectionEnabled = current.ultraWideDistortionCorrectionEnabled
        target.depthMonitorEnabled = current.depthMonitorEnabled
        target.microphoneMode = current.microphoneMode
        target.gridPreset = current.gridPreset
        target.overlayGridSlot = current.overlayGridSlot
        target.nByNGridDimension = current.nByNGridDimension
        target.overlayShowsGrid = current.overlayShowsGrid
        target.overlayShowsPhoto = current.overlayShowsPhoto
        // APRCARRY1031: the software depth-of-field blur needs a person mask the multi-sensor modes
        // do not produce, so their jobs failed ("LUT rendering or its mask was not available").
        // The choice is remembered across them and is off while a multi-sensor mode is active.
        if !current.usesMultiCamSession { sharedSoftwareApertureEnabled = current.softwareApertureEnabled }
        target.softwareApertureEnabled = target.usesMultiCamSession ? false : sharedSoftwareApertureEnabled
        target.simulatedAperture = current.simulatedAperture
        target.focusControlMode = current.focusControlMode
        target.manualFocusPosition = current.manualFocusPosition
        target.whiteBalanceControlMode = current.whiteBalanceControlMode
        target.whiteBalanceTemperature = current.whiteBalanceTemperature
        target.whiteBalanceTint = current.whiteBalanceTint
        target.videoStabilizationChoice = current.videoStabilizationChoice
        // TOPSHR1031: every top-bar control is one setting for all modes — exposure, shutter,
        // flash/torch and Live Photo too (the LUT is carried in `restoreModeProfileExtras`).
        target.exposureBias = current.exposureBias
        target.exposureControlMode = current.exposureControlMode
        target.manualISO = current.manualISO
        target.manualExposureDurationSeconds = current.manualExposureDurationSeconds
        target.flashMode = current.flashMode
        target.torchLevel = current.torchLevel
        target.livePhotoEnabled = current.livePhotoEnabled && target.mode != .multiPhoto
            && !(target.mode.isPhotoMode && current.horizonLockMode.isEnabled)
        // Lens and zoom move together, and only between single-sensor modes.
        if !current.usesMultiCamSession, !target.usesMultiCamSession {
            target.position = current.position
            target.lensID = current.lensID
            target.zoomFactor = current.zoomFactor
        }
        // Horizon is carried only when the target mode allows it with its own video options.
        var withHorizon = target
        withHorizon.horizonLockMode = current.horizonLockMode
        if case .unsupported = VideoCombinationFormatPolicy.actionHorizonLockStatus(for: withHorizon) {
            return
        }
        target.horizonLockMode = current.horizonLockMode
    }

    // STACKFIX1123: Debug (-Onone) gives this function a frame of tens of KB; on a mode switch it nests with
    // three siblings and the SwiftUI layout it triggers, which overflowed the main thread's 1 MB stack
    // (`___chkstk_darwin`, builds 143/145). Optimising just this function keeps the frame small.
    @_optimize(speed)
    func applySettings(_ updated: ShotGuideCaptureSettings, retryMultiCamFormat: Bool = false,
                       restoringModePreferences: Bool = false) {
        guard Self.isEnabledProductMode(updated.mode) else { return }
        if isCameraUIOnly {
            applySettings(updated, requiresReconfiguration: false)
            return
        }
        // ACTEXCL1101 (user): Action mode never runs together with Horizon Lock or a LUT. The
        // switch just turned on wins and the other is turned off, with a notice.
        var updated = updated
        var clearsLUTForAction = false
        // HWGATE1105: a saved Horizon choice does not carry into Multi Camera where the phone cannot hold 30 fps with it.
        if updated.usesMultiCamSession, !LiveLUTPolicy.allowsMultiCamHorizon { updated.horizonLockMode = .off }
        if VideoModeStabilizationPolicy.supportsUserChoice(for: updated.mode),
           updated.effectiveVideoStabilizationIntent == .action {
            let actionJustOn = settings.effectiveVideoStabilizationIntent != .action
                || !VideoModeStabilizationPolicy.supportsUserChoice(for: settings.mode)
            if updated.horizonLockMode.isEnabled {
                if actionJustOn {
                    updated.horizonLockMode = .off
                    publishDiagnosticsStatus("Horizon Lock turned off — it can't run with Action mode.")
                } else {
                    updated.videoStabilizationChoice = .auto
                    publishDiagnosticsStatus("Action mode turned off — it can't run with Horizon Lock.")
                }
            }
            clearsLUTForAction = actionJustOn && updated.effectiveVideoStabilizationIntent == .action && lutIsActive
        }
        if case .unsupported(let reason) = VideoCombinationFormatPolicy.actionHorizonLockStatus(for: updated) {
            publishDiagnosticsStatus(reason)
            return
        }
        let selectMaximum = !restoringModePreferences
            && VideoCombinationFormatPolicy.shouldSelectMaximum(previous: settings, updated: updated)
        guard !isRecording || !selectMaximum else { return }
        // REVIEW1117-UI: the look is turned off only once Action is going to be applied, not before a refusal above.
        if clearsLUTForAction { clearLUTForActionMode() }
        if updated.mode == .video, updated.horizonLockMode.isEnabled,
           !settings.horizonLockMode.isEnabled || updated.videoCaptureFraming != settings.videoCaptureFraming {
            requestedHorizonActivationOrientation = Self.cameraInterfaceOrientation(from: physicalDeviceOrientation)
        }

        pinDefaultLensIfNeeded(&updated)
        // ACTZEB1031: Action stabilization on the back camera feeds the analysis tools stale frames,
        // so the zebra and its siblings stood still. Until that path is fixed they are switched off
        // while Action is on (the front camera is fine and keeps them).
        if updated.position == .back, !updated.usesMultiCamSession,
           VideoModeStabilizationPolicy.supportsUserChoice(for: updated.mode),
           updated.effectiveVideoStabilizationIntent == .action,
           updated.histogramEnabled || updated.zebraEnabled || updated.focusPeakingEnabled
            || updated.waveformEnabled || updated.rgbParadeEnabled || updated.vectorscopeEnabled {
            updated.histogramEnabled = false
            updated.zebraEnabled = false
            updated.focusPeakingEnabled = false
            updated.waveformEnabled = false
            updated.rgbParadeEnabled = false
            updated.vectorscopeEnabled = false
            publishDiagnosticsStatus("Analysis tools are off while Action mode is on")
        }
        if updated.usesMultiCamSession {
            if updated.horizonLockMode.isEnabled {
                if settings.mode == updated.mode, settings.horizonLockMode.isEnabled,
                   updated.multiCamProcessingMode == .hardwareOnly {
                    publishDiagnosticsStatus("Horizon Lock requires SW + HW. Turn Horizon Lock off to use HW only.")
                    return
                }
                if !settings.horizonLockMode.isEnabled || settings.mode != updated.mode {
                    updated.multiCamProcessingModeBeforeHorizon = updated.multiCamProcessingMode
                }
                updated.multiCamProcessingMode = .softwareAndHardware
            } else if settings.mode == updated.mode, settings.horizonLockMode.isEnabled {
                if updated.multiCamProcessingMode == settings.multiCamProcessingMode,
                   let previous = settings.multiCamProcessingModeBeforeHorizon {
                    updated.multiCamProcessingMode = previous
                }
                updated.multiCamProcessingModeBeforeHorizon = nil
            }
        }
        let requestedSettings = updated
        updated = Self.settingsByEnforcingHorizonLockHDRCompatibility(updated)
        let didAutoDisableHorizonLockHDR = requestedSettings.hdrEnabled && !updated.hdrEnabled
        if !restoringModePreferences, updated.mode.isPhotoMode, updated.horizonLockMode.isEnabled,
           !settings.horizonLockMode.isEnabled,
           let largest = capability.supportedPhotoResolutions.max(by: {
               Int64($0.width) * Int64($0.height) < Int64($1.width) * Int64($1.height)
           }) {
            updated.photoResolution = largest
        }
        invalidateHorizonLockPreflight()
        if updated.mode == .video, updated.horizonLockMode.isEnabled, updated != settings {
            let previous = settings
            let wasHorizonActive = restoringModePreferences || (previous.mode == .video && previous.horizonLockMode.isEnabled)
            let generation = horizonLockPreflightGeneration
            horizonLockPreflightTask = Task { [weak self] in
                defer {
                    if let self, self.horizonLockPreflightGeneration == generation {
                        self.horizonLockPreflightTask = nil
                    }
                }
                guard let self else { return }
                var candidate = updated
                // HZUWDF0001: start on this side's physical ultra-wide when available,
                // then select its highest supported Horizon Lock format.
                // Later combination/lens changes use the same capability list
                // as the floating menu. Manual format picks remain unchanged.
                let formatLens: CameraLens? = restoringModePreferences ? nil : !wasHorizonActive
                    ? (self.capability.lenses.first(where: {
                        $0.position == candidate.position && $0.kind == .ultraWide && !$0.isVirtualDevice
                    }) ?? self.capability.lenses.first(where: {
                        $0.position == candidate.position && $0.kind == .wide && !$0.isVirtualDevice
                            && abs($0.nativeZoomFactor - 1) < 0.01
                    }))
                    : (previous.lensID != candidate.lensID
                        ? self.capability.lenses.first(where: { $0.id == candidate.lensID }) : nil)
                if let formatLens {
                    candidate.position = formatLens.position
                    candidate.lensID = formatLens.id
                    candidate.zoomFactor = formatLens.minimumZoomFactor
                }
                if selectMaximum || formatLens != nil {
                    guard self.selectMaximumCombinationFormat(&candidate) else { return }
                    // Capability filtering handles lens/audio/stabilization constraints;
                    // the live preflight still validates codec and session support.
                }
                let support = await captureService.horizonLockSupport(for: candidate)
                guard !Task.isCancelled,
                      horizonLockPreflightGeneration == generation,
                      settings == previous,
                      !isRecording else { return }
                if support.isSupported {
                    if !wasHorizonActive {
                        horizonUnlockedVideoFormat = (
                            previous.mode == .video ? previous.videoResolution : updated.videoResolution,
                            previous.mode == .video ? previous.frameRate : updated.frameRate
                        )
                    }
                    if !wasHorizonActive
                        || UserDefaults.standard.object(forKey: "camera.video.horizonUnlockedFrameRate") == nil {
                        let unlockedFrameRate = previous.mode.requiresVideoRecording
                            ? previous.frameRate
                            : updated.frameRate
                        if unlockedFrameRate.isFinite, unlockedFrameRate > 0 {
                            UserDefaults.standard.set(
                                unlockedFrameRate,
                                forKey: "camera.video.horizonUnlockedFrameRate"
                            )
                        }
                    }
                    var resolved = candidate
                    resolved.frameRate = support.frameRate
                    CameraDiagnostics.shared.record("horizon_lock_preflight_supported", fields: [
                        "generation": String(generation),
                        "frame_rate": String(support.frameRate),
                        "hdr_auto_disabled": String(didAutoDisableHorizonLockHDR)
                    ])
                    applyValidatedSettings(resolved, retryMultiCamFormat: retryMultiCamFormat)
                    if didAutoDisableHorizonLockHDR {
                        CameraDiagnostics.shared.record("horizon_lock_hdr_auto_disabled", fields: [
                            "generation": String(generation),
                            "mode": resolved.mode.rawValue
                        ])
                        publishDiagnosticsStatus("HDR was turned off automatically for Horizon Lock.")
                    }
                } else {
                    if selectMaximum {
                        publishDiagnosticsStatus(support.reason ?? "This camera combination is unavailable.")
                        return
                    }
                    let storedRate = UserDefaults.standard.object(
                        forKey: "camera.video.horizonUnlockedFrameRate"
                    ) as? Double
                    let restoredRate = storedRate.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
                        ?? (updated.frameRate.isFinite && updated.frameRate > 0 ? updated.frameRate : nil)
                    let resolved = Self.settingsAfterHorizonLockFailure(
                        requestedSettings,
                        unlockedFrameRate: restoredRate
                    )
                    let reason = support.reason ?? "Horizon Lock unavailable"
                    CameraDiagnostics.shared.record("horizon_lock_preflight_disabled", fields: [
                        "generation": String(generation),
                        "reason": reason,
                        "restored_frame_rate": String(resolved.frameRate),
                        "mode": resolved.mode.rawValue
                    ])
                    applyValidatedSettings(resolved, retryMultiCamFormat: retryMultiCamFormat)
                    publishDiagnosticsStatus(
                        "Horizon Lock was disabled: " + reason + " Video is ready."
                    )
                }
            }
        } else {
            var resolved = updated
            if selectMaximum {
                // UIFMT1020B: a lens-only change (zoom preset, or a format that needs another lens)
                // keeps the chosen resolution and frame rate when the new lens records them.
                let lensOnlyChange = settings.mode == updated.mode && settings.position == updated.position
                    && settings.horizonLockMode == updated.horizonLockMode
                // CODEREV1107 G5-15: turning HDR on or off keeps the chosen format when the HDR (or SDR)
                // formats still offer it, otherwise the nearest offered one.
                let hdrOnlyChange = settings.mode == updated.mode && settings.position == updated.position
                    && settings.lensID == updated.lensID && settings.horizonLockMode == updated.horizonLockMode
                    && settings.hdrEnabled != updated.hdrEnabled
                guard selectMaximumCombinationFormat(
                    &resolved, keepingValidSelection: lensOnlyChange || hdrOnlyChange,
                    nearestWhenInvalid: hdrOnlyChange) else { return }
                if !resolved.horizonLockMode.isEnabled { horizonUnlockedVideoFormat = nil }
            } else if settings.mode == .video, updated.mode == .video,
                      settings.horizonLockMode.isEnabled, !updated.horizonLockMode.isEnabled {
                if let unlocked = horizonUnlockedVideoFormat {
                    resolved.videoResolution = unlocked.resolution
                    resolved.frameRate = unlocked.frameRate
                } else if let previousRate = UserDefaults.standard.object(
                    forKey: "camera.video.horizonUnlockedFrameRate"
                ) as? Double {
                    resolved.frameRate = previousRate
                }
                horizonUnlockedVideoFormat = nil
            }
            if Self.needsDefaultVideoFormat(resolved) {
                applyHighestVideoFormat(&resolved)
            }
            applyValidatedSettings(resolved, retryMultiCamFormat: retryMultiCamFormat)
        }
    }

    /// FIX26-1028: the sensor menu lists physical lenses only, so a nil `lensID` rendered "—"
    /// (the capture side was on the virtual or TrueDepth device). Single-camera modes start on
    /// this side's 1x wide lens; portrait on the front keeps the TrueDepth device, which is the
    /// same wide sensor with the depth the mode needs.
    func defaultPhysicalLensID(position: CameraLensPosition, mode: CameraMode) -> String? {
        let physical = capability.lenses.filter { $0.position == position && !$0.isVirtualDevice }
        // Portrait on the front needs the TrueDepth device, which is virtual on iPhone 18 Pro Max
        // (device check 2026-10-28: pinning "Front Ultra Wide" delivered no depth). Leave the lens
        // unpinned so the capture side keeps TrueDepth; the menu shows the wide lens for it.
        if position == .front, mode == .portrait { return nil }
        // Cinematic only runs on a device that has cinematic formats; on this phone the front
        // ones sit on the ultra wide, so that lens is the honest default there.
        if mode == .cinematic, let cinematicLens = physical.first(where: { lens in
            capability.formats.contains { $0.deviceID == lens.id && $0.supportsCinematicVideo }
        }) {
            return cinematicLens.id
        }
        let wide = physical.filter { $0.kind == .wide }
        return (wide.first { abs($0.nativeZoomFactor - 1) < 0.01 } ?? wide.first
            ?? physical.first { $0.kind == .trueDepth })?.id
    }

    func cinematicLensNeedsReplacement(_ settings: ShotGuideCaptureSettings) -> Bool {
        guard settings.mode == .cinematic, !settings.usesMultiCamSession else { return false }
        return SensorMenuPolicy.cinematicLensNeedsReplacement(
            lensID: settings.lensID,
            sideLensIDs: capability.lenses.filter { $0.position == settings.position && !$0.isVirtualDevice }.map(\.id),
            cinematicCapable: Set(capability.formats.filter(\.supportsCinematicVideo).map(\.deviceID)))
    }

    static func pinsDefaultLens(_ settings: ShotGuideCaptureSettings) -> Bool {
        !settings.usesMultiCamSession && settings.mode != .multiPhoto && settings.mode != .dualAspect
    }

    func pinDefaultLensIfNeeded(_ candidate: inout ShotGuideCaptureSettings) {
        // SNSMNU1028A: a saved Cinematic lens without cinematic formats (front Wide, back Ultra
        // Wide or Telephoto on iPhone 18 Pro Max) is replaced by the lens that has them.
        let replacesCinematicLens = cinematicLensNeedsReplacement(candidate)
        if replacesCinematicLens { candidate.lensID = nil }
        guard candidate.lensID == nil, Self.pinsDefaultLens(candidate) else { return }
        defer {
            if replacesCinematicLens, let lens = capability.lenses.first(where: { $0.id == candidate.lensID }) {
                candidate.zoomFactor = LensStripPolicy.zoom(forLens: lens.lensStripLens)
            }
        }
        // Back photo chooses its lens from the zoom (`resolveDevice`), so pinch zoom reaches the
        // telephoto; a pinned lens would freeze that. The menu already reads the observed lens.
        if candidate.mode == .photo, candidate.position == .back { return }
        candidate.lensID = defaultPhysicalLensID(position: candidate.position, mode: candidate.mode)
    }

    /// FIX26-1028 (#2, #15 single): `applyMaximumFormatDefaults` leaves the automatic
    /// sentinels, and only Video resolved them. The other video modes resolve here.
    static func needsDefaultVideoFormat(_ settings: ShotGuideCaptureSettings) -> Bool {
        settings.mode.requiresVideoRecording && settings.mode != .video && !settings.usesMultiCamSession
            && (settings.videoResolution.isAutomatic || !(settings.frameRate > 0))
    }

    func applyHighestVideoFormat(_ candidate: inout ShotGuideCaptureSettings) {
        guard let best = highestResolutionFormat(
            for: candidate.position, lensID: candidate.lensID, mode: candidate.mode
        ) else { return }
        candidate.videoResolution = CaptureVideoResolution(width: best.width, height: best.height)
        let maximum = candidate.mode == .cinematic
            ? (best.cinematicMaximumFrameRate ?? best.maximumFrameRate)
            : best.maximumFrameRate
        candidate.frameRate = VideoModeSelectionPolicy.resolvedFrameRate(
            for: candidate.mode, requestedFrameRate: maximum
        )
        CameraDiagnostics.shared.record("video_format_default_selected", fields: [
            "mode": candidate.mode.rawValue,
            "lens": candidate.lensID ?? "automatic",
            "resolution": candidate.videoResolution.rawValue,
            "frame_rate": String(candidate.frameRate)
        ])
    }

    func selectMaximumCombinationFormat(
        _ candidate: inout ShotGuideCaptureSettings, keepingValidSelection: Bool = false,
        nearestWhenInvalid: Bool = false
    ) -> Bool {
        var options = VideoCombinationFormatPolicy.options(settings: candidate, capability: capability)
        if keepingValidSelection, !candidate.videoResolution.isAutomatic, options.contains(where: {
            $0.resolution.width == candidate.videoResolution.width
                && $0.resolution.height == candidate.videoResolution.height
                && Int($0.frameRate.rounded()) == Int(candidate.frameRate.rounded())
                // A raster without the chosen aspect would need the post-record crop; pick a native one instead.
                && VideoCombinationFormatPolicy.isNativeAspect(width: $0.width, height: $0.height, aspect: candidate.aspectRatio)
        }) {
            return true
        }
        // A virtual camera may not expose a MultiCam format. Keep the currently
        // observed physical sensor instead of borrowing another lens's formats.
        if options.isEmpty, candidate.lensID == nil,
           let physicalID = VideoCombinationFormatPolicy.selectedPhysicalSensorID(settings: candidate, capability: capability) {
            candidate.lensID = physicalID
            options = VideoCombinationFormatPolicy.options(settings: candidate, capability: capability)
        }
        if keepingValidSelection, nearestWhenInvalid, !candidate.videoResolution.isAutomatic,
           let nearest = VideoCombinationFormatPolicy.nearestOption(
            to: candidate.videoResolution, frameRate: candidate.frameRate, aspect: candidate.aspectRatio, in: options) {
            candidate.videoResolution = nearest.resolution
            candidate.frameRate = nearest.frameRate
            return true
        }
        // UIFMT1020D: the default is the largest raster that already has the chosen aspect ratio (no
        // post-record crop), then the highest frame rate that raster supports.
        let nativeOptions = options.filter {
            VideoCombinationFormatPolicy.isNativeAspect(width: $0.width, height: $0.height, aspect: candidate.aspectRatio)
        }
        guard let maximum = nativeOptions.first ?? options.first else {
            CameraDiagnostics.shared.record("video_combination_selection_failed", fields: [
                "request_id": "VIDENT2701", "from_mode": settings.mode.rawValue,
                "requested_lens": candidate.lensID ?? "automatic",
                "active_device": capability.activeVideoDeviceID ?? "unavailable",
                "position": candidate.position.rawValue, "format_count": String(capability.formats.count),
                "horizon": candidate.horizonLockMode.rawValue,
                "stabilization": String(describing: candidate.stabilization),
                "shake_strength": candidate.shakeStabilizationStrength.rawValue
            ])
            publishDiagnosticsStatus("No supported resolution for this sensor and camera combination.")
            return false
        }
        candidate.videoResolution = maximum.resolution
        candidate.frameRate = maximum.frameRate
        CameraDiagnostics.shared.record("video_combination_maximum_selected", fields: [
            "request_id": "FMTMIC2701", "lens": candidate.lensID ?? capability.activeVideoDeviceID ?? "unavailable",
            "resolution": maximum.resolution.rawValue, "frame_rate": String(maximum.frameRate),
            "horizon": candidate.horizonLockMode.rawValue,
            "shake_strength": candidate.shakeStabilizationStrength.rawValue,
            "options": options.map { "\($0.resolution.rawValue)@\($0.frameRate)" }.joined(separator: "|")
        ])
        return true
    }

    nonisolated static func settingsByEnforcingHorizonLockHDRCompatibility(
        _ settings: ShotGuideCaptureSettings
    ) -> ShotGuideCaptureSettings {
        var resolved = settings
        if resolved.horizonLockMode.isEnabled {
            // VID11R2801: the Horizon Lock video recorder crops 1:1 during its
            // encode (aspectCropRatio), so Video keeps 1:1; everything else is 4:3.
            let keepsSquare = resolved.singleCameraMode == .video && resolved.aspectRatio == .oneByOne
            if !keepsSquare { resolved.aspectRatio = .fourByThree }
        }
        let resolution = HorizonLockHDRPolicy.resolve(
            mode: resolved.mode,
            horizonLockEnabled: resolved.horizonLockMode.isEnabled,
            hdrEnabled: resolved.hdrEnabled
        )
        resolved.hdrEnabled = resolution.hdrEnabled
        return resolved
    }

    nonisolated static func settingsAfterHorizonLockFailure(
        _ settings: ShotGuideCaptureSettings,
        unlockedFrameRate: Double?
    ) -> ShotGuideCaptureSettings {
        var resolved = settings
        resolved.horizonLockMode = .off
        if settings.mode == .video, let unlockedFrameRate,
           unlockedFrameRate.isFinite, unlockedFrameRate > 0 {
            resolved.frameRate = unlockedFrameRate
        }
        return resolved
    }

    func handleHorizonLockRuntimeFailure(_ message: String) {
        guard isLifecycleActive,
              (settings.mode == .video || settings.mode == .cinematic),
              settings.horizonLockMode.isEnabled,
              horizonLockRuntimeRecoveryTask == nil else { return }
        let error = CaptureError.captureFailed(message)
        CameraDiagnostics.shared.record("horizon_lock_runtime_recovery_requested", fields: [
            "recording": String(isRecording),
            "mode": settings.horizonLockMode.rawValue
        ])
        guard isRecording else {
            let storedRate = UserDefaults.standard.object(
                forKey: "camera.video.horizonUnlockedFrameRate"
            ) as? Double
            applySettings(Self.settingsAfterHorizonLockFailure(
                settings,
                unlockedFrameRate: storedRate
            ))
            publishError(error)
            return
        }

        let finalizeTask = stopRecording(deferPhotoLibrarySave: true)
        horizonLockRuntimeRecoveryTask = Task { [weak self] in
            await finalizeTask.value
            guard let self else { return }
            defer { horizonLockRuntimeRecoveryTask = nil }
            guard isLifecycleActive,
                  (settings.mode == .video || settings.mode == .cinematic),
                  settings.horizonLockMode.isEnabled else { return }
            let storedRate = UserDefaults.standard.object(
                forKey: "camera.video.horizonUnlockedFrameRate"
            ) as? Double
            applySettings(Self.settingsAfterHorizonLockFailure(
                settings,
                unlockedFrameRate: storedRate
            ))
            publishError(error)
        }
    }

    func invalidateHorizonLockPreflight() {
        horizonLockPreflightGeneration &+= 1
        horizonLockPreflightTask?.cancel()
        horizonLockPreflightTask = nil
    }

    // STACKFIX1123: Debug (-Onone) gives this function a frame of tens of KB; on a mode switch it nests with
    // three siblings and the SwiftUI layout it triggers, which overflowed the main thread's 1 MB stack
    // (`___chkstk_darwin`, builds 143/145). Optimising just this function keeps the frame small.
    @_optimize(speed)
    private func applyValidatedSettings(_ updated: ShotGuideCaptureSettings, retryMultiCamFormat: Bool) {
        let updated = updated.enforcingAudioPolicy()
        // FMTARG1110: the aspect is not in any format event; an explicit 16:9 request came back 4:3 on iPhone 11.
        if updated.aspectRatio != settings.aspectRatio || updated.videoResolution != settings.videoResolution {
            CameraDiagnostics.shared.record("capture_format_request_applied", fields: [
                "mode": updated.mode.rawValue, "aspect_from": settings.aspectRatio.rawValue,
                "aspect_to": updated.aspectRatio.rawValue, "resolution_to": updated.videoResolution.rawValue,
                "frame_rate_to": String(updated.frameRate)
            ])
        }
        guard !isRecording || (updated.effectiveMicrophoneMode == settings.effectiveMicrophoneMode
            && updated.horizonLockMode == settings.horizonLockMode) else { return }
        let previous = settings
        let manualControlsChanged = previous.exposureControlMode != updated.exposureControlMode
            || previous.manualISO != updated.manualISO
            || previous.manualExposureDurationSeconds != updated.manualExposureDurationSeconds
            || previous.focusControlMode != updated.focusControlMode
            || previous.manualFocusPosition != updated.manualFocusPosition
            || previous.whiteBalanceControlMode != updated.whiteBalanceControlMode
            || previous.whiteBalanceTemperature != updated.whiteBalanceTemperature
            || previous.whiteBalanceTint != updated.whiteBalanceTint
            || (updated.mode == .portrait
                && previous.portraitEffects.facePriorityEnabled != updated.portraitEffects.facePriorityEnabled)
        // A repeated explicit selection must retry a resource-limited format,
        // even when the stored request already equals the user's selection.
        let needsReconfiguration = (retryMultiCamFormat && updated.usesMultiCamSession
                && appliedDualVideoConfiguration?.hasRequestedFormatMismatch == true)
            || previous.mode != updated.mode
            // FIX26-1028 (zoom): with the depth monitor on, back photo/video below 2x runs on the
            // LiDAR depth camera, whose zoom tops out at 1x. Crossing 2x must swap the device,
            // otherwise 2x stayed clamped at 1x.
            || SingleCameraDeviceSelectionPolicy.zoomChangeSwapsDepthMonitorDevice(
                from: previous.zoomFactor, to: updated.zoomFactor,
                request: CameraCaptureService.deviceSelectionRequest(for: updated))
            || previous.isSingleSensorCreator != updated.isSingleSensorCreator
            || previous.position != updated.position
            || previous.lensID != updated.lensID
            || previous.videoResolution != updated.videoResolution
            || previous.frameRate != updated.frameRate
            || previous.timeLapseIntervalSeconds != updated.timeLapseIntervalSeconds
            || previous.liveLUTRecording != updated.liveLUTRecording
            || previous.dualFrontVideoResolution != updated.dualFrontVideoResolution
            || previous.dualFrontFrameRate != updated.dualFrontFrameRate
            || previous.dualBackVideoResolution != updated.dualBackVideoResolution
            || previous.dualBackFrameRate != updated.dualBackFrameRate
            || previous.dualFrontLensID != updated.dualFrontLensID
            || previous.dualBackLensID != updated.dualBackLensID
            || previous.hdrEnabled != updated.hdrEnabled
            || previous.videoPerformancePolicy != updated.videoPerformancePolicy
            || previous.videoEncodingQuality != updated.videoEncodingQuality
            || previous.dualEncoderTopology != updated.dualEncoderTopology
            || previous.multiCamProcessingMode != updated.multiCamProcessingMode
            || previous.livePhotoEnabled != updated.livePhotoEnabled
            || previous.photoResolution != updated.photoResolution
            || previous.photoCodec != updated.photoCodec
            // NATRAW1121: Natural turns off the output features that hide Bayer RAW.
            || previous.wantsNaturalPhoto != updated.wantsNaturalPhoto
            || previous.videoCodec != updated.videoCodec
            || previous.stabilization != updated.stabilization
            || previous.shakeStabilizationStrength != updated.shakeStabilizationStrength
            || previous.videoStabilizationChoice != updated.videoStabilizationChoice
            || previous.includeAudio != updated.includeAudio
            // MICAUTO1019: Auto/All reconfigures the audio input only, never the video format.
            || previous.effectiveMicrophoneMode != updated.effectiveMicrophoneMode
            || previous.horizonLockMode != updated.horizonLockMode
            // The Horizon processors are built with the crop angle, so a changed angle rebuilds them.
            || (updated.horizonLockMode.isEnabled && !updated.mode.isPhotoMode
                && previous.videoFixedCropDegrees != updated.videoFixedCropDegrees)
            // LIDAR1024T: the depth monitor is not an overlay switch — with it on, the session is
            // built on the LiDAR depth camera instead of the plain back camera
            // (`depthMonitorDeviceSubstitute`). Toggling it without rebuilding the graph left the
            // session on the wide-angle device, whose active photo format has no depth formats,
            // so no depth frame could ever arrive until a lens change forced a rebuild.
            || previous.depthMonitorEnabled != updated.depthMonitorEnabled
            || previous.mirrorFrontCamera != updated.mirrorFrontCamera
            // PAIDQA1120: the 0.5x correction changes the format's field of view and photo size.
            || previous.ultraWideDistortionCorrectionEnabled != updated.ultraWideDistortionCorrectionEnabled
            || (updated.mode == .cinematic
                && previous.zoomFactor != updated.zoomFactor
                && (updated.zoomFactor < capability.cinematicMinimumZoomFactor - 0.01
                    || updated.zoomFactor > capability.cinematicMaximumZoomFactor + 0.01))
        if (isBusy || isModeTransitioning) && needsReconfiguration {
            deferCameraControl(.settings(updated))
            return
        }
        recoveryHold?.adoptFormatChange(from: previous, to: updated)   // RECSESS1126
        applySettings(updated, requiresReconfiguration: needsReconfiguration)

        if previous.simulatedAperture != updated.simulatedAperture,
           updated.mode == .cinematic,
           !needsReconfiguration,
           hasActiveCaptureSession,
           activeCaptureGraph == .single,
           !isBusy,
           !isModeTransitioning {
            simulatedApertureUpdateGeneration &+= 1
            let updateGeneration = simulatedApertureUpdateGeneration
            let captureGeneration = lifecycleGeneration
            simulatedApertureTask?.cancel()
            simulatedApertureTask = Task { [weak self] in
                defer {
                    if let self,
                       self.simulatedApertureUpdateGeneration == updateGeneration {
                        self.simulatedApertureTask = nil
                    }
                }
                do {
                    guard let self, !Task.isCancelled else { return }
                    let appliedCapability = try await self.captureService.setSimulatedAperture(
                        updated.simulatedAperture
                    )
                    guard !Task.isCancelled,
                          self.simulatedApertureUpdateGeneration == updateGeneration,
                          self.lifecycleGeneration == captureGeneration,
                          self.isLifecycleActive,
                          self.settings.mode == .cinematic else { return }
                    self.capability = appliedCapability.preservingCoordinatedModeSupport(from: self.capability)
                    let applied = appliedCapability.cinematicStatus.appliedAperture
                    if applied > 0,
                       abs(self.settings.simulatedAperture - applied) > 0.001 {
                        self.settings.simulatedAperture = applied
                        self.persistSettings(self.settings)
                    }
                } catch is CancellationError {
                    return
                } catch {
                    guard let self,
                          self.simulatedApertureUpdateGeneration == updateGeneration else { return }
                    self.publishError(error)
                }
            }
        }

        if previous.zoomFactor != updated.zoomFactor, !needsReconfiguration {
            zoomTask?.cancel()
            let captureGeneration = lifecycleGeneration
            zoomTask = Task { [weak self] in
                guard let self else { return }
                guard !Task.isCancelled else { return }
                if updated.usesMultiCamSession {
                    try? await multiCamService.setZoomFactor(updated.zoomFactor, side: .back)
                } else {
                    if let appliedCapability = try? await captureService.setZoomFactor(updated.zoomFactor) {
                        guard !Task.isCancelled,
                              lifecycleGeneration == captureGeneration,
                              isLifecycleActive,
                              settings.mode == updated.mode else { return }
                        self.capability = appliedCapability.preservingCoordinatedModeSupport(from: self.capability)
                        let applied = appliedCapability.zoomReadback.appliedDisplayFactor
                        if abs(self.settings.zoomFactor - applied) > 0.01 {
                            self.settings.zoomFactor = applied
                            self.persistSettings(self.settings)
                        }
                    }
                }
            }
        }
        if previous.exposureBias != updated.exposureBias, !needsReconfiguration {
            scheduleExposureBias(updated.exposureBias)
        }
        if previous.torchLevel != updated.torchLevel {
            Task { [weak self] in
                guard let self else { return }
                if updated.usesMultiCamSession {
                    try? await multiCamService.setTorchLevel(updated.torchLevel, side: .back)
                } else {
                    try? await captureService.setTorchLevel(updated.torchLevel)
                }
            }
        }
        // APRPOR1017C: Portrait's blur setting is the lens f-number on variable-aperture
        // hardware; apply it live without rebuilding the graph.
        if updated.mode == .portrait, !updated.usesMultiCamSession, !needsReconfiguration,
           capability.hardwareApertureStatus.isSupported,
           previous.portraitEffects.apertureFNumber != updated.portraitEffects.apertureFNumber
            || previous.portraitEffects.backgroundBlurEnabled != updated.portraitEffects.backgroundBlurEnabled {
            Task { [weak self] in
                guard let self, let applied = try? await captureService.setHardwareAperture(updated) else { return }
                guard self.settings.mode == .portrait, self.settings.lensID == updated.lensID,
                      self.settings.portraitEffects == updated.portraitEffects else { return }
                self.capability.hardwareApertureStatus = applied
            }
        }
        // APRALL2801: a hardware variable aperture (iPhone 18 Pro Max class) is
        // driven live on the device; the software depth-of-field path needs no
        // device call (the published f-number flows through the render pipeline).
        // Cinematic keeps its own simulatedAperture path and is excluded here.
        if updated.mode != .cinematic,
           previous.simulatedAperture != updated.simulatedAperture
            || previous.softwareApertureEnabled != updated.softwareApertureEnabled,
           !needsReconfiguration {
            Task { [weak self] in
                guard let self else { return }
                if updated.usesMultiCamSession {
                    try? await multiCamService.setHardwareAperture(
                        fNumber: updated.simulatedAperture,
                        enabled: updated.softwareApertureEnabled,
                        side: .back
                    )
                    try? await multiCamService.setHardwareAperture(
                        fNumber: updated.simulatedAperture,
                        enabled: updated.softwareApertureEnabled,
                        side: .front
                    )
                } else if let applied = try? await captureService.setHardwareAperture(updated) {
                    guard self.settings.mode == updated.mode,
                          self.settings.lensID == updated.lensID,
                          self.settings.position == updated.position,
                          self.settings.simulatedAperture == updated.simulatedAperture,
                          self.settings.softwareApertureEnabled == updated.softwareApertureEnabled else { return }
                    self.capability.hardwareApertureStatus = applied
                    // APRDET1006: the exposure setter completes asynchronously.
                    // Refresh its physical value without publishing an older edit
                    // over a newer one or rebuilding the capture graph.
                    for _ in 0..<2 where applied.isSupported && applied.isActive {
                        try? await Task.sleep(for: .milliseconds(150))
                        guard self.settings.mode == updated.mode,
                              self.settings.lensID == updated.lensID,
                              self.settings.position == updated.position,
                              self.settings.simulatedAperture == updated.simulatedAperture,
                              self.settings.softwareApertureEnabled == updated.softwareApertureEnabled else { return }
                        let refreshed = await captureService.hardwareApertureCapabilityStatus()
                        guard self.settings.mode == updated.mode,
                              self.settings.lensID == updated.lensID,
                              self.settings.position == updated.position,
                              self.settings.simulatedAperture == updated.simulatedAperture,
                              self.settings.softwareApertureEnabled == updated.softwareApertureEnabled else { return }
                        self.capability.hardwareApertureStatus = refreshed
                        if abs(refreshed.appliedAperture - refreshed.requestedAperture) < 0.005 { break }
                    }
                }
            }
        }
        if previous.focusExposureLocked != updated.focusExposureLocked {
            Task { [weak self] in
                do {
                    try await self?.captureService.setFocusExposureLocked(updated.focusExposureLocked)
                } catch {
                    self?.publishError(error)
                }
            }
        }
        if previous.cinematicFocusBehavior != updated.cinematicFocusBehavior,
           updated.mode == .cinematic,
           !needsReconfiguration {
            Task { [weak self] in
                do {
                    try await self?.captureService.setCinematicFocusBehavior(
                        updated.cinematicFocusBehavior
                    )
                } catch {
                    self?.publishError(error)
                }
            }
        }
        if manualControlsChanged, !needsReconfiguration, !updated.usesMultiCamSession {
            Task { [weak self] in
                do {
                    try await self?.captureService.applyManualControls(updated)
                } catch {
                    self?.publishError(error)
                }
            }
        }
    }

    func deferCameraControl(_ control: DeferredCameraControl) {
        let replacedPendingControl = deferredCameraControl != nil
        deferredCameraControl = control
        let controlKind = switch control {
        case .mode: "mode"
        case .layout: "layout"
        case .settings: "settings"
        }
        CameraDiagnostics.shared.record("camera_control_deferred", fields: [
            "kind": controlKind,
            "replaced_pending": String(replacedPendingControl)
        ])
        scheduleDeferredCameraControlIfReady()
    }

    func scheduleDeferredCameraControlIfReady() {
        guard deferredCameraControl != nil, deferredControlTask == nil,
              isLifecycleActive, (accessState == .ready || isCameraUIOnly), startupTask == nil,
              !isBusy, !isModeTransitioning,
              !isRecording else { return }
        // Run after the startup/finalization stack has released its task ownership.
        deferredControlTask = Task { [weak self] in
            guard !Task.isCancelled, let self else { return }
            deferredControlTask = nil
            guard isLifecycleActive, (accessState == .ready || isCameraUIOnly), startupTask == nil,
                  !isBusy, !isModeTransitioning,
                  !isRecording else { return }
            let pending = deferredCameraControl
            deferredCameraControl = nil
            switch pending {
            case .mode(let mode): setMode(mode)
            case .layout(let layout): setMultiCameraLayout(layout)
            case .settings(let settings): applySettings(settings)
            case nil: break
            }
        }
    }

    func focusCinematicSubject(_ subject: CinematicSubject) {
        guard settings.mode == .cinematic else { return }
        let command = CinematicFocusCommand(
            objectID: subject.objectID,
            normalizedPoint: CGPoint(x: subject.bounds.midX, y: subject.bounds.midY),
            behavior: .tracking
        )
        Task { [weak self] in
            do {
                guard let self else { return }
                _ = try await captureService.focusCinematicSubject(command: command)
                settings.cinematicFocusBehavior = .tracking
                persistSettings(settings)
            } catch {
                self?.publishError(error)
            }
        }
    }

    func flipCamera() {
        guard settings.mode != .multiPhoto, !isRecording, recordingStartTask == nil,
              recordingFinalizeTask == nil else { return }
        if settings.mode == .dualAspect {
            setMultiCameraLayout(multiCameraLayout == .portraitOnTop ? .landscapeOnTop : .portraitOnTop)
            return
        }
        if settings.usesMultiCamSession {
            var updated = dualPreviewConfiguration
            updated.mainPane = updated.mainPane.opposite
            dualPreviewConfiguration = updated
            return
        }
        guard !isRecording else { return }
        var updated = settings
        updated.position = settings.position == .back ? .front : .back
        updated.lensID = nil
        pinDefaultLensIfNeeded(&updated)
        updated.zoomFactor = 1
        // MAXFMT1026A: the camera being switched to starts at its own maximum
        // still raster. `.megapixels48` is the largest raster the app knows, and
        // `SingleCameraSettingsReconciliationPolicy` replaces it with the highest
        // one the new sensor actually advertises. Without this the front
        // camera's 12MP pick survived the flip back and the rear camera stayed at
        // 12MP instead of 48MP. The video sentinels are re-applied for the same
        // reason: the sensor that just became active has never been configured.
        updated.photoResolution = .megapixels48
        updated.applyMaximumFormatDefaults()
        applySettings(updated, requiresReconfiguration: true)
    }

    /// SESRACE925 verification: rapidly churns session identity through the real
    /// public mode/flip APIs so the retired-session eviction path (which used to
    /// crash on synchronous release) runs many times. Opt-in, device-only; started
    /// from the camera surface when `-ShotGuideUITestSessionChurn` is present.
    /// It changes no production behaviour — it only exercises existing entry points.
    func startSessionChurnStressIfRequested() {
        let arguments = ProcessInfo.processInfo.arguments
        guard LaunchArguments.contains(arguments, .uiTestSessionChurn) else { return }
        guard sessionChurnTask == nil else { return }

        let iterations: Int = {
            guard let idx = LaunchArguments.index(in: arguments, .uiTestSessionChurnIterations),
                  arguments.indices.contains(idx + 1),
                  let value = Int(arguments[idx + 1]) else { return 40 }
            return min(max(value, 1), 400)
        }()

        // Family-changing sequence: single ↔ multiCam swaps grow the retired[]
        // ring past its 3-generation cap, forcing the overflow eviction that
        // previously deallocated a session on the lifecycle path (SESRACE925).
        // NAT18T1003: exercise current product modes. This runs before initial
        // capability discovery; setMode checks actual availability for each
        // request. Removed modes stay excluded even on supporting hardware.
        let churnModes: [CameraMode] = [.video, .dualCapture, .cinematic,
                                       .dualAspect, .slowMotion, .portrait, .photo]
            .filter(Self.isEnabledProductMode)
        guard !churnModes.isEmpty else { return }

        sessionChurnTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var modeRequests = 0
            var flips = 0
            var cinematicAudioToVideo = 0
            self.sessionChurnReadbackValue =
                "state=running;iterations=0;modeRequests=0;flips=0;cinematicAudioToVideo=0;quarantine=\(self.captureService.retiredQuarantineCount);alive=true"
            CameraDiagnostics.shared.record("session_churn_stress_started", fields: [
                "planned_iterations": String(iterations)
            ])

            for iteration in 1...iterations {
                let mode = churnModes[iteration % churnModes.count]
                self.setMode(mode)
                modeRequests += 1
                // Keep rapid requests overlapping. This counter measures requests;
                // MODBEN1002 separately verifies graph readiness and resolved lens.
                try? await Task.sleep(nanoseconds: 220_000_000)

                // SESCMT925: the commitConfiguration exception was a
                // cinematic(FOA audio live) → video warm reconfigure. When
                // cinematic actually settled, wait (bounded) for its FOA audio
                // waveform route to go live, then switch straight to video so
                // the exact failing transition is exercised.
                if mode == .cinematic, self.settings.mode == .cinematic {
                    var waited = 0
                    while self.audioWaveformInputReadiness != .live, waited < 20 {
                        try? await Task.sleep(nanoseconds: 100_000_000)
                        waited += 1
                    }
                    let audioLive = self.audioWaveformInputReadiness == .live
                    self.setMode(.video)
                    modeRequests += 1
                    try? await Task.sleep(nanoseconds: 220_000_000)
                    if audioLive, self.settings.mode == .video {
                        cinematicAudioToVideo += 1
                    }
                }

                if iteration % 3 == 0 {
                    self.flipCamera()
                    flips += 1
                    try? await Task.sleep(nanoseconds: 160_000_000)
                }

                self.sessionChurnReadbackValue =
                    "state=running;iterations=\(iteration);modeRequests=\(modeRequests);flips=\(flips);cinematicAudioToVideo=\(cinematicAudioToVideo);quarantine=\(self.captureService.retiredQuarantineCount);alive=true"
            }

            let quarantine = self.captureService.retiredQuarantineCount
            let spatialProductEnabled = Self.isEnabledProductMode(.spatialVideo)
            self.sessionChurnReadbackValue =
                "state=done;iterations=\(iterations);modeRequests=\(modeRequests);flips=\(flips);cinematicAudioToVideo=\(cinematicAudioToVideo);spatialProductEnabled=\(spatialProductEnabled);quarantine=\(quarantine);alive=true"
            CameraDiagnostics.shared.record("session_churn_stress_finished", fields: [
                "iterations": String(iterations),
                "mode_requests": String(modeRequests),
                "flips": String(flips),
                "cinematic_audio_to_video": String(cinematicAudioToVideo),
                "spatial_product_enabled": String(spatialProductEnabled),
                "retired_quarantine_count": String(quarantine)
            ])
            self.sessionChurnTask = nil
        }
    }
}

extension CameraCaptureController {
    /// NATWIDE1124 (user decision): a Natural photo needs a Bayer RAW, which some physical lenses do not
    /// give (iPhone 11 Pro ultra wide). Once the running session shows that, the camera moves to 1x and says so.
    func moveNaturalToWideIfLensLacksBayer(retries: Int = 20) {
        guard capability != .unavailable, !isCameraUIOnly, !isRecording, settings.position == .back,
              !capability.lensOffersBayerRAW, settings.wantsNaturalPhoto else { return }
        // The capability usually lands while the session is still being rebuilt; look again once it settles.
        if isBusy || isModeTransitioning {
            guard retries > 0 else { return }
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                self?.moveNaturalToWideIfLensLacksBayer(retries: retries - 1)
            }
            return
        }
        // An unknown lens is left alone: Bayer can be hidden on the wide too, and moving there again would loop.
        guard let activeKind = capability.zoomReadback.activeLensKind,
              NaturalPhotoPlan.switchesToWideCamera(
                wantsNaturalSession: settings.wantsNaturalPhoto,
                lensOffersBayer: capability.lensOffersBayerRAW,
                lensIsWide: activeKind == .wide,
                hasWide: capability.lenses.contains { $0.kind == .wide && $0.position == .back })
        else {
            CameraDiagnostics.shared.record("natural_photo_lens_kept", fields: [
                "lens": capability.zoomReadback.activeLensKind?.rawValue ?? "unknown"
            ])
            return
        }
        // Several capability updates arrive before the move lands; one move and one notice.
        let now = ProcessInfo.processInfo.systemUptime
        guard now - NaturalWideSwitchNotice.lastMoveUptime > 2 else { return }
        NaturalWideSwitchNotice.lastMoveUptime = now
        let fromKind = activeKind.rawValue
        CameraDiagnostics.shared.record("natural_photo_lens_switched", fields: [
            "from_lens": fromKind, "to_lens": "wide", "reason": "no_bayer_raw",
            "zoom_before": String(format: "%.2f", settings.zoomFactor)
        ])
        CameraUserNotice.post(NaturalPhotoPlan.wideCameraSwitchMessage)
        var updated = settings
        // As the 1x lens-strip button does: naming the lens rebuilds on it instead of zooming the ultra wide digitally.
        updated.lensID = capability.lenses.first { $0.kind == .wide && $0.position == .back && !$0.isVirtualDevice }?.id
        updated.zoomFactor = 1
        Task { @MainActor [weak self] in self?.applySettings(updated) }
    }
}
