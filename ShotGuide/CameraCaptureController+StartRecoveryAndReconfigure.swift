import enum CameraCore.RecordingPhotoLibraryPolicy
import enum CameraCore.RecordingControlPhase
import enum CameraCore.RecordingCaptureActionPolicy
import enum CameraCore.AppScreenRecordingPolicy
import enum CameraCore.CaptureLUTPublicationPolicy
import enum CameraCore.RideHUDMapCameraPolicy
import enum CameraCore.RideHUDMapOrientation
import enum CameraCore.VideoFramingGeometry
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

/// REPRIV2-1112: state of the UXSTA1024K forced-start-failure hook. Only this file reads or
/// writes the fields; the controller just stores the value.
struct ForcedStartFailureHookState {
    /// Nil means the launch argument was absent, or was not read yet.
    fileprivate var deadline: ContinuousClock.Instant?
    fileprivate var configured = false
}

extension CameraCaptureController {
    /// UXSTA1024K test hook. The launch argument is read once and turned into a deadline, so the
    /// same window covers the retry attempts AND the Photo fallback; a counter would let the
    /// fallback succeed and hide the state this hook exists to measure.
    func forcedStartFailureActive() -> Bool {
        if !forcedStartFailureHook.configured {
            forcedStartFailureHook.configured = true
            let arguments = ProcessInfo.processInfo.arguments
            if let index = LaunchArguments.index(in: arguments, .uiTestCameraStartFailureSeconds),
               arguments.indices.contains(index + 1),
               let seconds = Double(arguments[index + 1]), seconds > 0 {
                forcedStartFailureHook.deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
            }
        }
        guard let deadline = forcedStartFailureHook.deadline else { return false }
        return ContinuousClock.now < deadline
    }

    /// UXSTA1024K: publishes "preparing" when a start has not become ready quickly.    ///
    /// A normal launch is ready in ~0.54s on iPhone 11 Pro, so the threshold sits above that and
    /// the banner does not flash on healthy starts. When it does fire, it starts the retry budget
    /// too: the budget is measured from the user's point of view, not from the first error.
    func startStatusWatchdog(generation: Int) {
        guard startStatus == .idle else { return }
        let requestedAt = ContinuousClock.now
        Task { [weak self] in
            // FIX26-1028 (#26): a cold start on iPhone 18 Pro Max measured 1.13–1.16 s
            // (`camera_start_status_published since_request_ms`), so the 1.1 s watchdog fired on
            // healthy launches and, because the session lock made the state read time out,
            // showed "The camera did not start. Another app may be using it." for a camera that
            // was starting fine. The banner now waits 3 s (a cinematic cold start measured 2.5 s)
            // and says only that the start is slow; the failure sentences are reserved for an
            // actual failure.
            try? await Task.sleep(for: .milliseconds(3_000))
            guard let self, !Task.isCancelled else { return }
            guard lifecycleGeneration == generation,
                  startupTask != nil,
                  accessState != .ready,
                  startStatus == .idle else { return }
            let reason = CameraStartFailureReason.slowStart
            guard lifecycleGeneration == generation,
                  startupTask != nil,
                  accessState != .ready,
                  startStatus == .idle else { return }
            if startAttemptClock.failureBeganAt == nil {
                startAttemptClock.beginFailureWindow(at: requestedAt)
            }
            publishStartStatus(
                .preparing(reason),
                elapsed: ContinuousClock.now - requestedAt
            )
        }
    }

    /// UXSTA1024K: which sentence the surface shows for the current failure.
    ///
    /// Only two cases are observable here. "Another app is using the camera" arrives as a
    /// session interruption, so it is reported as `sessionInterrupted` rather than guessed.
    /// REVTOP1027: takes a snapshot from `sessionStateSnapshot` instead of reading the session
    /// on main. An unknown state (timed-out read) is reported as `.unavailable`.
    static func startFailureReason(
        _ state: (running: Bool, interrupted: Bool)?
    ) -> CameraStartFailureReason {
        state?.interrupted == true ? .sessionInterrupted : .unavailable
    }

    func publishStartStatus(_ status: CameraStartStatus, elapsed: Duration) {
        startStatus = status
        let reason: String
        switch status {
        case .idle: reason = "idle"
        case .preparing(let value), .failed(let value): reason = value.rawValue
        }
        CameraDiagnostics.shared.record("camera_start_status_published", fields: [
            "state": {
                if case .preparing = status { return "preparing" }
                if case .failed = status { return "failed" }
                return "idle"
            }(),
            "reason": reason,
            // The screen and the log must say the same thing; the message key is the join.
            "message_key": {
                switch status {
                case .preparing(let value), .failed(let value): return value.messageKey
                case .idle: return "none"
                }
            }(),
            "elapsed_ms": String(Int(elapsed / .milliseconds(1))),
            // Distance from `camera_start_requested`: this is the number the 1.5s criterion uses.
            "since_request_ms": startAttemptClock.requestedAt.map {
                String(Int((ContinuousClock.now - $0) / .milliseconds(1)))
            } ?? "none",
            "budget_ms": String(Int(CaptureStartRetryPolicy.totalLimit / .milliseconds(1))),
            "mode": settings.mode.rawValue
        ])
    }

    /// Clears the banner and the retry budget. Called once a start actually succeeds.
    // ENGV2HOOK01: CaptureEngine (-CaptureEngineV2) finished a start or mode change.
    func captureEngineV2PublishReady(mode: CameraMode, fields: [String: String]) {
        singlePreviewGeneration &+= 1
        activeCaptureGraph = .single
        hasActiveCaptureSession = true
        isModeTransitioning = false
        hasCompletedInitialCameraCheck = true
        accessState = .ready
        clearStartStatus()
        var ready = fields
        ready["graph"] = ActiveCaptureGraph.single.rawValue
        ready["mode"] = mode.rawValue
        ready["engine"] = "v2"
        reassertTorchAfterSessionChange()
        CameraDiagnostics.shared.record("camera_start_ready", fields: ready)
    }

    func clearStartStatus() {
        guard startStatus != .idle || startAttemptClock.failureBeganAt != nil else { return }
        startStatus = .idle
        startAttemptClock.clearFailureWindow()
        lifecycleTasks.startupRetryAttempts = 0
    }

    private func resetStartFailureBudget() {
        if startStatus != .idle {
            startStatus = .idle
            CameraDiagnostics.shared.record("camera_start_status_cleared", fields: [
                "mode": settings.mode.rawValue
            ])
        }
        startAttemptClock.clearFailureWindow()
    }

    func retryCameraStart() {
        runtimeRecoveryAttempts = 0
        hasAttemptedSafeModeFallback = false
        lifecycleTasks.startupRetryAttempts = 0
        lifecycleTasks.cancelStartupRetry()
        resetStartFailureBudget()
        // MDMUIX1001: return to stored physical settings before retrying authorization.
        if isCameraUIOnly {
            settings = Self.loadSettings()
            capability = .unavailable
        }
        stop()
        accessState = .checking
        hasCompletedInitialCameraCheck = false
        isLifecycleActive = true
        startCapture()
    }

    func retryRecoveredMode() {
        guard let recovered = pendingRecoverySettings else { return }
        pendingRecoverySettings = nil
        recoveryModeAvailable = nil
        CameraLaunchJournal.clearRecovery()
        recoveryHold = nil
        settings = recovered.enforcingAudioPolicy()
        persistSettings(settings)
        retryCameraStart()
    }

    func returnToPhotoMode() {
        clearPendingLaunchRecovery()
        recoveryHold = nil
        var fallback = settings
        fallback.mode = .photo
        fallback.position = .back
        fallback.lensID = nil
        fallback.frameRate = 30
        fallback.livePhotoEnabled = false
        settings = fallback
        persistSettings(fallback)
        retryCameraStart()
    }

    func clearPendingLaunchRecovery() {
        guard pendingRecoverySettings != nil else { return }
        pendingRecoverySettings = nil
        recoveryModeAvailable = nil
        CameraLaunchJournal.clearRecovery()
    }

    // STACKFIX1123: Debug (-Onone) gives this function a frame of tens of KB; on a mode switch it nests with
    // three siblings and the SwiftUI layout it triggers, which overflowed the main thread's 1 MB stack
    // (`___chkstk_darwin`, builds 143/145). Optimising just this function keeps the frame small.
    @_optimize(speed)
    func applySettings(_ updated: ShotGuideCaptureSettings, requiresReconfiguration: Bool) {
        guard Self.isEnabledProductMode(updated.mode) else { return }
        if requiresReconfiguration, startupTask != nil, accessState != .ready {
            deferCameraControl(.settings(updated))
            return
        }
        invalidateHorizonLockPreflight()
        var updated = updated.enforcingAudioPolicy()
        updated.liveLUTRecording = liveLUTRecordingWanted(updated)
        guard !(isBusy && requiresReconfiguration) else { return }
        if let profile = pendingModeProfile, profile.settings.mode == updated.mode {
            pendingModeProfile = nil
            restoreModeProfileExtras(profile, keepsLUT: true)
        }
        // MDMUIX1001: store UI selections without preflighting or touching hardware.
        if isCameraUIOnly {
            settings = updated
            // UI fixture lens/format choices must not replace real capture defaults.
            isBusy = false
            isModeTransitioning = false
            CameraDiagnostics.shared.record("camera_ui_only_settings_changed", fields: [
                "mode": updated.mode.rawValue,
                "access_state": String(describing: accessState),
                "hardware_applied": "false"
            ])
            return
        }
        if captureEngineV2ClaimsSettings(updated, requiresReconfiguration: requiresReconfiguration) { settings = updated; return }  // ENGV2HOOK01
        if requiresReconfiguration { clearLUTPreviewFailure() }
        let previousSettings = settings
        let modeFormatChanged = previousSettings.mode != updated.mode
            || previousSettings.videoResolution != updated.videoResolution
            || previousSettings.frameRate != updated.frameRate
            || previousSettings.dualFrontVideoResolution != updated.dualFrontVideoResolution
            || previousSettings.dualFrontFrameRate != updated.dualFrontFrameRate
            || previousSettings.dualBackVideoResolution != updated.dualBackVideoResolution
            || previousSettings.dualBackFrameRate != updated.dualBackFrameRate
            || previousSettings.photoResolution != updated.photoResolution
            || previousSettings.photoCodec != updated.photoCodec
            || previousSettings.videoCodec != updated.videoCodec
            || previousSettings.whiteBalanceControlMode != updated.whiteBalanceControlMode
            || previousSettings.whiteBalanceTemperature != updated.whiteBalanceTemperature
            || previousSettings.whiteBalanceTint != updated.whiteBalanceTint
            || previousSettings.focusControlMode != updated.focusControlMode
            || previousSettings.manualFocusPosition != updated.manualFocusPosition
        if modeFormatChanged {
            // Persist per-(mode,camera) for every mode — photo modes save their
            // photo resolution / codec / WB / focus too.
            modeVideoFormatMemory[Self.modeCameraMemoryKey(for: previousSettings)] = CameraModeVideoFormatMemory(
                settings: previousSettings
            )
            modeVideoFormatMemory[Self.modeCameraMemoryKey(for: updated)] = CameraModeVideoFormatMemory(
                settings: updated
            )
            Self.saveModeVideoFormatMemory(modeVideoFormatMemory)
        }
        let sourceSignature = activeCaptureSignature ?? captureGraphSignature(for: previousSettings)
        let targetSignature = captureGraphSignature(for: updated)
        let operation = requiresReconfiguration
            ? transitionCoordinator.begin(
                source: sourceSignature,
                target: targetSignature,
                currentLifecycleGeneration: lifecycleGeneration
            )
            : nil
        let interruptedStartup = requiresReconfiguration ? startupTask : nil
        if let interruptedStartup {
            interruptedStartup.cancel()
            startupTask = nil
            isBusy = false
        }
        if requiresReconfiguration {
            appliedDualVideoConfiguration = nil
            simulatedApertureUpdateGeneration &+= 1
            simulatedApertureTask?.cancel()
            simulatedApertureTask = nil
        }
        if (updated.singleCameraMode == .video || updated.mode == .cinematic || updated.usesMultiCamSession), updated.horizonLockMode.isEnabled {
            if !previousSettings.horizonLockMode.isEnabled || previousSettings.mode != updated.mode
                || previousSettings.videoCaptureFraming != updated.videoCaptureFraming {
                horizonLockActivationOrientation = requestedHorizonActivationOrientation
                    ?? Self.cameraInterfaceOrientation(from: physicalDeviceOrientation)
            }
        } else {
            horizonLockActivationOrientation = nil
        }
        updated.horizonLockCaptureOrientation = horizonLockActivationOrientation
        requestedHorizonActivationOrientation = nil
        settings = updated
        if previousSettings.horizonLockMode != updated.horizonLockMode
            || previousSettings.videoCaptureFraming != updated.videoCaptureFraming {
            updateVideoRotation()
        }
        if previousSettings.effectiveMicrophoneMode != updated.effectiveMicrophoneMode {
            audioWaveforms = []
        }
        persistSettings(updated)
        if previousSettings.mode != updated.mode { persistModeProfile() }
        refreshPreviewFrameDeliveryAfterControlChange()
        if previousSettings.mode != updated.mode
            || previousSettings.locationTaggingEnabled != updated.locationTaggingEnabled
            || previousSettings.rideHUDEnabled != updated.rideHUDEnabled
            || previousSettings.videoRideHUDEnabled != updated.videoRideHUDEnabled
            || previousSettings.rideHUDStyle != updated.rideHUDStyle {
            updateLocationService(active: isLifecycleActive)
        }
        updateSystemCameraContext()
        guard requiresReconfiguration, accessState == .ready, !isRecording else { return }
        guard let operation else { return }
        let targetsMultiCamPreview = targetSignature.family == .multiCam
        if multiCamPreviewAttachAllowed != targetsMultiCamPreview {
            multiCamPreviewAttachAllowed = targetsMultiCamPreview
        }

        if canWarmReconfigureCapture(from: sourceSignature, to: targetSignature) {
            switch targetSignature.family {
            case .single:
                warmReconfigureSingleCapture(updated, operation: operation)
            case .multiCam:
                warmReconfigureMultiCamCapture(updated, operation: operation)
            case .dualAspect, .multiPhoto:
                break
            }
            return
        }

        isModeTransitioning = true
        isBusy = true
        hasActiveCaptureSession = false
        let graphsToReset = Set(
            [activeCaptureGraph, preparingCaptureGraph]
                .compactMap { $0 }
                .filter { $0 != .none }
        )
        let previousShutdown = shutdownTask
        shutdownTask = Task { [self] in
            await previousShutdown?.value
            await interruptedStartup?.value
            guard lifecycleGeneration == operation.expectedStartupGeneration,
                  transitionCoordinator.isCurrent(operation) else { return }
            if !graphsToReset.isEmpty {
                await resetCaptureResources(
                    graphs: graphsToReset,
                    reason: "settings_reconfiguration",
                    preservePresentationGraph: true
                )
            }
        }
        CameraDiagnostics.shared.record("camera_transition_cold_started", fields: [
            "operation_id": String(operation.id),
            "source_family": operation.source?.family.rawValue ?? "none",
            "target_family": operation.target.family.rawValue,
            "interrupted_startup": String(interruptedStartup != nil),
            "reset_graphs": graphsToReset.map(\.rawValue).sorted().joined(separator: ",")
        ])
        startCapture(resourcesAlreadyReset: true, transitionOperation: operation)
    }

    private func canWarmReconfigureCapture(
        from source: CaptureGraphSignature,
        to target: CaptureGraphSignature
    ) -> Bool {
#if targetEnvironment(simulator)
        if LaunchArguments.has(.cameraDemo) {
            return false
        }
#endif
        return CaptureReconfigurationPolicy.canReconfigure(
            from: source, to: target,
            activePresentation: CaptureGraphFamily(rawValue: activeCaptureGraph.rawValue),
            isLifecycleActive: isLifecycleActive,
            hasActiveSession: hasActiveCaptureSession,
            isStarting: startupTask != nil
        )
    }

    private func warmReconfigureSingleCapture(
        _ updated: ShotGuideCaptureSettings,
        operation: CaptureTransitionOperation
    ) {
        lifecycleGeneration = operation.expectedStartupGeneration
        let generation = lifecycleGeneration
        let captureGeneration = CaptureGeneration(rawValue: UInt64(max(0, generation)))
        isModeTransitioning = true
        isBusy = true
        let applied = singleCaptureSettings(for: updated)
        let presentation: ActiveCaptureGraph = updated.mode == .dualAspect ? .dualAspect : .single
        preparingCaptureGraph = presentation
        let phaseClock = ModeSwitchPhaseClock()
        CameraDiagnostics.shared.record("camera_warm_reconfiguration_started", fields: [
            "mode": updated.mode.rawValue,
            "lens": applied.lensID ?? "automatic",
            "generation": String(generation),
            "operation_id": String(operation.id)
        ])
        startupTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if lifecycleGeneration == generation {
                    startupTask = nil
                    preparingCaptureGraph = nil
                    isModeTransitioning = false
                    isBusy = false
                }
            }
            phaseClock.mark("task_begin")
            let previewFramesRequired = singlePreviewFrameDeliveryRequired(for: updated)
            applyPreviewFrameDeliveryPolicy(for: updated)
            phaseClock.mark("frame_policy")
            do {
                if updated.mode.requiresVideoRecording,
                   updated.mode != .timeLapse,
                   microphoneReadiness.overallReadiness != .ready {
                    microphoneReadiness = await captureService.prepareMicrophoneRoutes()
                }
                phaseClock.mark("microphone")
                let plan = captureGraphPlan(for: applied, generation: generation)
                let service = captureService
                let nextSink = previewFramesRequired ? sensorDriver : nil
                phaseClock.mark("plan")
                var discovered = try await captureSessionCoordinator.reconfigure(plan) { lease in
                    phaseClock.mark("coordinator_acquire")
                    defer { phaseClock.mark("service_reconfigure") }
                    return try await service.reconfigure(
                        settings: applied,
                        videoFrameSink: nextSink,
                        generation: captureGeneration,
                        checkpoint: { try await lease.checkpoint() }
                    )
                }
                phaseClock.mark("coordinator_return")
                try Task.checkCancellation()
                guard isLifecycleActive,
                      lifecycleGeneration == generation,
                      transitionCoordinator.isCurrent(operation) else { return }
                discovered = discovered.preservingCoordinatedModeSupport(from: capability)
                capability = discovered
                if updated.mode == .dualAspect {
                    dualAspectLensSupport = Self.dualAspectSharedLensSupportReport(
                        configuration: dualAspectPreviewConfiguration,
                        capability: discovered,
                        commonEpoch: cameraOrientationState.epoch,
                        physicalOrientation: physicalDeviceOrientation
                    )
                } else {
                    await reconcileSettingsWithAppliedCapture()
                }
                phaseClock.mark("reconcile")
                try await finishStartup(graph: presentation, plan: plan)
                phaseClock.mark("finish_startup")
                CameraDiagnostics.shared.record("single_warm_phase_timing", fields: phaseClock.fields(mode: updated.mode.rawValue))
                // TORCHDA1109: no immediate reassert here. The preview attaches after this point and iOS drops the
                // light, so the settled reassert from finishStartup (700 ms) is the one that holds.
                CameraDiagnostics.shared.record("camera_warm_reconfiguration_ready", fields: [
                    "mode": updated.mode.rawValue,
                    "generation": String(generation),
                    "operation_id": String(operation.id)
                ])
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled,
                      isLifecycleActive,
                      lifecycleGeneration == generation else { return }
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "camera_warm_reconfiguration_failed"
                )
                guard !Task.isCancelled,
                      isLifecycleActive,
                      lifecycleGeneration == generation else { return }
                await captureService.advanceVideoFrameSinkGeneration(to: captureGeneration)
                applyPreviewFrameDeliveryPolicy(for: updated)
                await captureService.setVideoFrameSink(
                    previewFramesRequired ? sensorDriver : nil,
                    generation: captureGeneration
                )
                do {
                    let plan = try await prepareCaptureGraph(
                        for: applied,
                        generation: generation
                    )
                    let service = captureService
                    var discovered = try await captureSessionCoordinator.start(
                        generation: plan.generation
                    ) { lease in
                        try await service.start(
                            settings: applied,
                            checkpoint: { try await lease.checkpoint() }
                        )
                    }
                    guard isLifecycleActive, lifecycleGeneration == generation else { return }
                    discovered = discovered.preservingCoordinatedModeSupport(from: capability)
                    capability = discovered
                    if updated.mode == .dualAspect {
                        dualAspectLensSupport = Self.dualAspectSharedLensSupportReport(
                            configuration: dualAspectPreviewConfiguration,
                            capability: discovered,
                            commonEpoch: cameraOrientationState.epoch,
                            physicalOrientation: physicalDeviceOrientation
                        )
                    } else {
                        await reconcileSettingsWithAppliedCapture()
                    }
                    try await finishStartup(graph: presentation, plan: plan)
                    CameraDiagnostics.shared.record("camera_warm_reconfiguration_cold_fallback_ready", fields: [
                        "mode": updated.mode.rawValue,
                        "generation": String(generation),
                        "operation_id": String(operation.id)
                    ])
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled,
                          isLifecycleActive,
                          lifecycleGeneration == generation else { return }
                    isModeTransitioning = false
                    hasActiveCaptureSession = false
                    activeCaptureGraph = .none
                    activeCaptureSignature = nil
                    preparingCaptureGraph = nil
                    await recoverFromStartFailure(error, generation: generation)
                }
            }
        }
    }

    private func warmReconfigureMultiCamCapture(
        _ updated: ShotGuideCaptureSettings,
        operation: CaptureTransitionOperation
    ) {
        lifecycleGeneration = operation.expectedStartupGeneration
        let generation = lifecycleGeneration
        let captureGeneration = CaptureGeneration(rawValue: UInt64(max(0, generation)))
        isModeTransitioning = true
        isBusy = true
        preparingCaptureGraph = .multiCam
        CameraDiagnostics.shared.record("multicam_warm_reconfiguration_started", fields: [
            "mode": updated.mode.rawValue,
            "generation": String(generation),
            "operation_id": String(operation.id)
        ])
        startupTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if lifecycleGeneration == generation {
                    startupTask = nil
                    preparingCaptureGraph = nil
                    isModeTransitioning = false
                    isBusy = false
                }
            }
            await captureService.advanceVideoFrameSinkGeneration(to: captureGeneration)
            do {
                if microphoneReadiness.overallReadiness != .ready {
                    microphoneReadiness = await captureService.prepareMicrophoneRoutes()
                }
                let plan = captureGraphPlan(for: updated, generation: generation)
                let service = multiCamService
                let configuration = dualVideoConfiguration(for: updated)
                let frontDeviceID = updated.dualFrontLensID
                let backDeviceID = updated.dualBackLensID
                let stabilization = updated.multiCameraStabilizationPreference
                recordCreatorAudioRoutePrepared(for: updated)
                let report = try await captureSessionCoordinator.reconfigure(plan) { lease in
                    try await service.start(
                        configuration: configuration,
                        frontDeviceID: frontDeviceID,
                        backDeviceID: backDeviceID,
                        stabilization: stabilization,
                        checkpoint: { try await lease.checkpoint() }
                    )
                }
                try Task.checkCancellation()
                guard isLifecycleActive,
                      lifecycleGeneration == generation,
                      transitionCoordinator.isCurrent(operation) else { return }
                capability.supportsDualCapture = report.isSupported
                capability.supportsCreator = report.isSupported
                CameraDiagnostics.shared.recordRuntimeCaptureMetrics(
                    hardwareCost: report.hardwareCost,
                    systemPressureCost: report.systemPressureCost
                )
                await reconcileDualVideoConfiguration()
                try await multiCamService.configureHorizonLock(settings: settings)
                capability.supportsAutoMacro = await multiCamService.supportsMacroControl()
                dualPreviewGeneration &+= 1
                try await finishStartup(graph: .multiCam, plan: plan)
                reassertTorchAfterSessionChange()
                CameraDiagnostics.shared.record("multicam_warm_reconfiguration_ready", fields: [
                    "mode": updated.mode.rawValue,
                    "generation": String(generation),
                    "operation_id": String(operation.id)
                ])
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled,
                      isLifecycleActive,
                      lifecycleGeneration == generation,
                      transitionCoordinator.isCurrent(operation) else { return }
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "multicam_warm_reconfiguration_failed",
                    fields: ["operation_id": String(operation.id)]
                )
                guard !Task.isCancelled,
                      isLifecycleActive,
                      lifecycleGeneration == generation else { return }
                do {
                    let plan = try await prepareCaptureGraph(
                        for: updated,
                        generation: generation
                    )
                    let service = multiCamService
                    let configuration = dualVideoConfiguration(for: updated)
                    let frontDeviceID = updated.dualFrontLensID
                let backDeviceID = updated.dualBackLensID
                    let stabilization = updated.multiCameraStabilizationPreference
                    recordCreatorAudioRoutePrepared(for: updated)
                    let report = try await captureSessionCoordinator.start(
                        generation: plan.generation
                    ) { lease in
                        try await service.start(
                            configuration: configuration,
                            frontDeviceID: frontDeviceID,
                            backDeviceID: backDeviceID,
                            stabilization: stabilization,
                            checkpoint: { try await lease.checkpoint() }
                        )
                    }
                    capability.supportsDualCapture = report.isSupported
                    capability.supportsCreator = report.isSupported
                    await reconcileDualVideoConfiguration()
                    try await multiCamService.configureHorizonLock(settings: settings)
                    capability.supportsAutoMacro = await multiCamService.supportsMacroControl()
                    dualPreviewGeneration &+= 1
                    try await finishStartup(graph: .multiCam, plan: plan)
                    CameraDiagnostics.shared.record(
                        "multicam_warm_reconfiguration_cold_fallback_ready",
                        fields: [
                            "mode": updated.mode.rawValue,
                            "generation": String(generation),
                            "operation_id": String(operation.id)
                        ]
                    )
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled,
                          isLifecycleActive,
                          lifecycleGeneration == generation else { return }
                    isModeTransitioning = false
                    hasActiveCaptureSession = false
                    activeCaptureGraph = .none
                    activeCaptureSignature = nil
                    preparingCaptureGraph = nil
                    await recoverFromStartFailure(error, generation: generation)
                }
            }
        }
    }

    func dualVideoConfiguration(
        for captureSettings: ShotGuideCaptureSettings
    ) -> DualCaptureVideoConfiguration {
        DualCaptureVideoConfiguration(
            resolution: captureSettings.videoResolution,
            frameRate: captureSettings.frameRate,
            frontResolution: captureSettings.dualFrontVideoResolution,
            frontFrameRate: captureSettings.dualFrontFrameRate,
            backResolution: captureSettings.dualBackVideoResolution,
            backFrameRate: captureSettings.dualBackFrameRate,
            codec: captureSettings.videoCodec,
            hdrEnabled: captureSettings.hdrEnabled,
            performancePolicy: captureSettings.videoPerformancePolicy,
            encodingQuality: captureSettings.videoEncodingQuality,
            encoderTopology: captureSettings.dualEncoderTopology,
            processingMode: captureSettings.multiCamProcessingMode,
            mainPane: dualPreviewConfiguration.mainPane == .front ? .front : .back
        )
    }

    func reconcileSettingsWithAppliedCapture(
        using activeCapability: CaptureCapability? = nil
    ) async {
        let activeCapability = (activeCapability ?? capability)
            .preservingCoordinatedModeSupport(from: capability)
        capability = activeCapability
        let settingsSnapshot = settings
        let generation = lifecycleGeneration
        let appliedFrameRate: Double?
        if settingsSnapshot.mode == .slowMotion {
            let appliedSettings = await captureService.currentCaptureSettings()
            guard !Task.isCancelled,
                  isLifecycleActive,
                  lifecycleGeneration == generation,
                  settings == settingsSnapshot else { return }
            appliedFrameRate = appliedSettings.frameRate
        } else {
            appliedFrameRate = activeCapability.activeVideoFrameRate
        }
        let result = SingleCameraSettingsReconciliationPolicy.reconcile(
            .init(
                mode: settingsSnapshot.mode,
                requestedPhotoResolution: .init(
                    width: settingsSnapshot.photoResolution.width,
                    height: settingsSnapshot.photoResolution.height
                ),
                activePhotoResolution: activeCapability.activePhotoResolution.map {
                    .init(width: $0.width, height: $0.height)
                },
                supportedPhotoResolutions: activeCapability.supportedPhotoResolutions.map {
                    .init(width: $0.width, height: $0.height)
                },
                requestedVideoResolution: .init(
                    width: settingsSnapshot.videoResolution.width,
                    height: settingsSnapshot.videoResolution.height
                ),
                activeVideoResolution: activeCapability.activeVideoResolution.map {
                    .init(width: $0.width, height: $0.height)
                },
                requestedFrameRate: settingsSnapshot.frameRate,
                appliedFrameRate: appliedFrameRate,
                requestedZoomFactor: settingsSnapshot.zoomFactor,
                appliedZoomFactor: activeCapability.zoomReadback.source == .unavailable
                    ? nil
                    : activeCapability.zoomReadback.appliedDisplayFactor
            )
        )
        var didChange = false
        if let applied = result.portraitPhotoResolution {
            let requested = settingsSnapshot.photoResolution
            settings.photoResolution = CapturePhotoResolution(
                width: applied.width,
                height: applied.height
            )
            didChange = true
            CameraDiagnostics.shared.record("portrait_resolution_controls_reconciled", fields: [
                "requested_resolution": requested.rawValue,
                "applied_resolution": settings.photoResolution.rawValue
            ])
        }
        if result.videoResolutionFallback != nil,
           let applied = activeCapability.activeVideoResolution {
            CameraDiagnostics.shared.record("video_resolution_fallback_observed", fields: [
                "requested_resolution": settingsSnapshot.videoResolution.rawValue,
                "applied_resolution": applied.rawValue,
                "reason": "active_format_fallback_requested_setting_preserved"
            ])
        }
        if let fallback = result.photoResolutionFallback {
            let requested = settingsSnapshot.photoResolution
            settings.photoResolution = CapturePhotoResolution(
                width: fallback.applied.width,
                height: fallback.applied.height
            )
            didChange = true
            CameraDiagnostics.shared.record("photo_resolution_controls_reconciled", fields: [
                "requested_resolution": requested.rawValue,
                "applied_resolution": settings.photoResolution.rawValue,
                "reason": "requested_dimensions_unavailable"
            ])
        }
        if let applied = result.slowMotionFrameRate {
            settings.frameRate = applied
            didChange = true
            CameraDiagnostics.shared.record("slow_motion_controls_reconciled", fields: [
                "applied_fps": String(applied)
            ])
        }
        if let applied = result.cinematicFrameRate {
            let requested = settingsSnapshot.frameRate
            settings.frameRate = applied
            didChange = true
            CameraDiagnostics.shared.record("cinematic_frame_rate_controls_reconciled", fields: [
                "requested_fps": String(requested),
                "applied_fps": String(settings.frameRate)
            ])
        }
        if let applied = result.cinematicZoomFactor {
            settings.zoomFactor = applied
            didChange = true
            CameraDiagnostics.shared.record("cinematic_zoom_controls_reconciled", fields: [
                "applied_display_factor": String(applied),
                "source": activeCapability.zoomReadback.source.rawValue,
                "fallback_reason": activeCapability.zoomReadback.fallbackReason
            ])
        }
        if didChange {
            if settingsSnapshot.mode.requiresVideoRecording {
                modeVideoFormatMemory[Self.modeCameraMemoryKey(for: settings)] = CameraModeVideoFormatMemory(
                    settings: settings
                )
                Self.saveModeVideoFormatMemory(modeVideoFormatMemory)
            }
            persistSettings(settings)
        }
    }

    func reconcileDualVideoConfiguration() async {
        let options = await multiCamService.supportedVideoOptionsSnapshot()
        availableDualVideoOptions = options.common
        availableDualFrontVideoOptions = options.front
        availableDualBackVideoOptions = options.back
        guard let applied = await multiCamService.currentVideoConfiguration() else {
            appliedDualVideoConfiguration = nil
            return
        }
        appliedDualVideoConfiguration = applied
        // FIX26-1028 (#9, #10, #15): the automatic sentinels were never written back, so the
        // front and PiP menus showed "—". The negotiated format is what runs, so it is the value.
        var resolvedSettings = settings
        if resolvedSettings.dualFrontVideoResolution.isAutomatic || !(resolvedSettings.dualFrontFrameRate > 0) {
            resolvedSettings.dualFrontVideoResolution = applied.applied.resolution(for: .front)
            resolvedSettings.dualFrontFrameRate = applied.applied.frameRate(for: .front)
        }
        if resolvedSettings.dualBackVideoResolution.isAutomatic || !(resolvedSettings.dualBackFrameRate > 0) {
            resolvedSettings.dualBackVideoResolution = applied.applied.resolution(for: .back)
            resolvedSettings.dualBackFrameRate = applied.applied.frameRate(for: .back)
        }
        if resolvedSettings != settings {
            settings = resolvedSettings
            persistSettings(settings)
        }
        CameraDiagnostics.shared.record("multicam_controls_reconciled", fields: [
            "requested_resolution": settings.videoResolution.rawValue,
            "requested_frame_rate": String(settings.frameRate),
            "front_requested_resolution": settings.dualFrontVideoResolution.rawValue,
            "front_requested_frame_rate": String(settings.dualFrontFrameRate),
            "back_requested_resolution": settings.dualBackVideoResolution.rawValue,
            "back_requested_frame_rate": String(settings.dualBackFrameRate),
            "applied_resolution": applied.applied.resolution.rawValue,
            "applied_frame_rate": String(applied.applied.frameRate),
            "front_applied_resolution": applied.applied.resolution(for: .front).rawValue,
            "front_applied_frame_rate": String(applied.applied.frameRate(for: .front)),
            "back_applied_resolution": applied.applied.resolution(for: .back).rawValue,
            "back_applied_frame_rate": String(applied.applied.frameRate(for: .back)),
            "codec": applied.applied.codec.rawValue,
            "performance_policy": applied.applied.performancePolicy.rawValue,
            "encoding_quality_requested": applied.requested.encodingQuality.rawValue,
            "encoding_quality_applied": applied.applied.encodingQuality.rawValue,
            "encoder_topology": applied.applied.encoderTopology.rawValue,
            "fallback": String(applied.didFallback)
        ])
    }

    func reliabilitySoakReadbackFields(
        take: DualCaptureTake,
        applied: DualCaptureAppliedVideoConfiguration?
    ) throws -> [String: String] {
        guard let profile = requestedReliabilitySoakProfile else { return [:] }
        guard let applied, let readback = take.readback else {
            throw CaptureError.captureFailed("The dual recording has no actual format or media readback.")
        }

        let expectedDuration = Double(CameraDiagnostics.reliabilitySoakDurationSeconds())
        let targetWidth = profile.resolution.width
        let targetHeight = profile.resolution.height
        let targetFrameRate = profile.frameRate
        let frontActiveFrameRate = applied.frontFrameRate
            ?? applied.applied.frameRate(for: .front)
        let backActiveFrameRate = applied.backFrameRate
            ?? applied.applied.frameRate(for: .back)
        var failures: [String] = []

        if applied.frontWidth != targetWidth || applied.frontHeight != targetHeight {
            failures.append("front_active_dimensions")
        }
        if applied.backWidth != targetWidth || applied.backHeight != targetHeight {
            failures.append("back_active_dimensions")
        }
        if abs(frontActiveFrameRate - targetFrameRate) > 0.6 {
            failures.append("front_active_fps")
        }
        if abs(backActiveFrameRate - targetFrameRate) > 0.6 {
            failures.append("back_active_fps")
        }
        if readback.front.encodedWidth != targetWidth
            || readback.front.encodedHeight != targetHeight {
            failures.append("front_encoded_dimensions")
        }
        if readback.back.encodedWidth != targetWidth
            || readback.back.encodedHeight != targetHeight {
            failures.append("back_encoded_dimensions")
        }
        if abs(readback.front.nominalFrameRate - targetFrameRate) > 1
            || abs(readback.front.measuredFrameRate - targetFrameRate) > 1 {
            failures.append("front_encoded_fps")
        }
        if abs(readback.back.nominalFrameRate - targetFrameRate) > 1
            || abs(readback.back.measuredFrameRate - targetFrameRate) > 1 {
            failures.append("back_encoded_fps")
        }
        if readback.front.durationSeconds + 2 < expectedDuration {
            failures.append("front_duration")
        }
        if readback.back.durationSeconds + 2 < expectedDuration {
            failures.append("back_duration")
        }
        if readback.front.audioTrackCount == 0 || readback.front.audioSampleCount == 0 {
            failures.append("front_audio_track")
        }
        if readback.back.audioTrackCount == 0 || readback.back.audioSampleCount == 0 {
            failures.append("back_audio_track")
        }
        if readback.audioStemCount == 0 || readback.audioStemSampleCount == 0 {
            failures.append("wav_stem")
        }
        if audioWaveformSeenRoles.count < 3 {
            failures.append("waveform_routes")
        }
        if readback.deliveredFrames == 0 || readback.droppedFrames != 0 {
            failures.append("capture_frame_drop")
        }
        if readback.encoderBackPressure > 0 {
            failures.append("encoder_back_pressure")
        }
        if readback.audioWriterBackPressure > 0 {
            failures.append("audio_writer_back_pressure")
        }
        let droppedFrameReasons = readback.droppedFrameReasons
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: ",")

        let fields: [String: String] = [
            "profile": profile.rawValue,
            "actual_profile": reliabilitySoakAppliedProfileValue,
            "front_nominal_fps": String(readback.front.nominalFrameRate),
            "front_measured_fps": String(format: "%.3f", readback.front.measuredFrameRate),
            "front_duration_seconds": String(format: "%.3f", readback.front.durationSeconds),
            "back_nominal_fps": String(readback.back.nominalFrameRate),
            "back_measured_fps": String(format: "%.3f", readback.back.measuredFrameRate),
            "back_duration_seconds": String(format: "%.3f", readback.back.durationSeconds),
            "front_audio_track_count": String(readback.front.audioTrackCount),
            "back_audio_track_count": String(readback.back.audioTrackCount),
            "audio_stem_count": String(readback.audioStemCount),
            "audio_stem_sample_count": String(readback.audioStemSampleCount),
            "waveform_route_count": String(audioWaveformSeenRoles.count),
            "dropped_frames": String(readback.droppedFrames),
            "dropped_frame_reasons": droppedFrameReasons,
            "encoder_back_pressure": String(readback.encoderBackPressure),
            "audio_writer_back_pressure": String(readback.audioWriterBackPressure),
            "fallback_reasons": applied.fallbackReasons.joined(separator: ","),
            "result": failures.isEmpty ? "pass" : "fail",
            "failures": failures.joined(separator: ",")
        ]
        CameraDiagnostics.shared.record("reliability_soak_media_validation", fields: fields)
        guard failures.isEmpty else {
            throw CaptureError.captureFailed(
                "Dual recording device readback failed: \(failures.joined(separator: ", "))"
            )
        }
        return fields
    }

    private func setAirPodsSessionOwnership(_ managed: Bool) async {
        if managed { airPodsOwningGraph = activeCaptureGraph }
        switch airPodsOwningGraph {
        case .single: await captureService.setExternalAudioSessionManaged(managed)
        case .multiCam: await multiCamService.setExternalAudioSessionManaged(managed)
        case .dualAspect: await dualAspectLensService.setExternalAudioSessionManaged(managed)
        case .none, .multiPhoto: break
        }
        if !managed { airPodsOwningGraph = .none }
    }

    private func prepareAirPodsRecording(
        settings snapshot: ShotGuideCaptureSettings,
        audioPlan: RecordingAudioPlan
    ) async throws -> Bool {
        completedAirPodsAudioPlan = nil
        airPodsRecordingStatus = nil
        let audioSession = AVAudioSession.sharedInstance()
        CameraDiagnostics.shared.record("airpods_recording_prepare", fields: [
            "mode": snapshot.mode.rawValue,
            "include_audio": String(snapshot.includeAudio),
            "interval_seconds": String(snapshot.timeLapseIntervalSeconds),
            "audio_category": audioSession.category.rawValue,
            "audio_mode": audioSession.mode.rawValue,
            "audio_options": String(audioSession.categoryOptions.rawValue),
            "available_input_types": (audioSession.availableInputs ?? []).map { $0.portType.rawValue }.joined(separator: ","),
            "active_input_types": audioSession.currentRoute.inputs.map { $0.portType.rawValue }.joined(separator: ","),
            "active_output_types": audioSession.currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ",")
        ])
        // AUDIT1113 (C3): a silent take (microphone declined) has no AirPods track either.
        guard audioPlan.recordsAudio, snapshot.mode != .timeLapse,
              snapshot.timeLapseIntervalSeconds == 0 else { return false }
        // RECICL1005: a negative route discovery must leave native spatial audio
        // and the running capture graph untouched. Connected Bluetooth output
        // remains sufficient evidence when the capture category hides its input.
        guard AirPodsTrackRecorder.shouldDiscoverBluetoothMicrophone else {
            CameraDiagnostics.shared.record("airpods_recording_unavailable", fields: [
                "mode": snapshot.mode.rawValue, "reason": "no_bluetooth_route_evidence",
                "capture_audio_unchanged": "true"
            ])
            return false
        }
        let root = try FileManager.default.url(for: .applicationSupportDirectory,
            in: .userDomainMask, appropriateFor: nil, create: true)
        let directory = root.appendingPathComponent("ShotGuide/AirPodsTakes/" + UUID().uuidString, isDirectory: true)
        // Stop capture services from reconfiguring audio during discovery.
        // The recorder configures a Bluetooth-capable category before probing.
        await setAirPodsSessionOwnership(true)
        AirPodsTrackRecorder.shared.statusHandler = { [weak self] message in
            Task { @MainActor [weak self] in self?.airPodsRecordingStatus = message }
        }
        do {
            // AIRSTALL1108 (iPhone 18: the screen froze 5-7 s at Record with AirPods connected): the route
            // switch runs off the main thread, and the longest main-thread gap is logged.
            let startedAt = ProcessInfo.processInfo.systemUptime
            airPodsStartInProgress = true
            defer {
                airPodsStartInProgress = false
                refreshAirPodsMicrophone()
                noteAirPodsRouteChange()
            }
            let stallWatch = Task { @MainActor () -> Double in
                var last = ProcessInfo.processInfo.systemUptime
                var longest = 0.0
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(16))
                    let now = ProcessInfo.processInfo.systemUptime
                    longest = max(longest, now - last)
                    last = now
                }
                return longest
            }
            let status: AirPodsTrackRecorder.StartStatus?
            do {
                status = try await Task.detached(priority: .userInitiated) {
                    try AirPodsTrackRecorder.shared.startIfAvailable(directory: directory)
                }.value
            } catch {
                stallWatch.cancel()
                throw error
            }
            stallWatch.cancel()
            let longestMainGap = await stallWatch.value
            CameraDiagnostics.shared.record("airpods_recording_start_timing", fields: [
                "elapsed_ms": String(format: "%.0f", (ProcessInfo.processInfo.systemUptime - startedAt) * 1000),
                "main_longest_gap_ms": String(format: "%.0f", longestMainGap * 1000),
                "started": String(status != nil)
            ])
            if status == nil {
                await setAirPodsSessionOwnership(false)
                CameraDiagnostics.shared.record("airpods_recording_unavailable", fields: ["mode": snapshot.mode.rawValue])
            }
            if let status {
                // A selected route must never turn into a silent nil-plan success.
                completedAirPodsAudioPlan = AirPodsMovieAudioPlan(take: .init(
                    version: 1, createdAt: Date(), mode: status.mode,
                    fallbackReason: status.fallbackReason, tracks: [], pauseIntervals: [],
                    finishedAt: nil, failure: "Independent audio finalization did not complete."),
                    videoHostStartSeconds: nil)
                airPodsRecordingStatus = status.message + " · AirPods priority (Enhanced/Spatial audio paused)"
                CameraDiagnostics.shared.record("airpods_recording_selected", fields: [
                    "mode": snapshot.mode.rawValue, "audio_route": status.mode.rawValue,
                    "sources": status.roles.map(\.rawValue).joined(separator: ","),
                    "fallback": status.fallbackReason ?? "none"
                ])
                CameraDiagnostics.shared.record("airpods_route_probe", fields: AirPodsTrackRecorder.bluetoothRouteProbeFields())
            }
            return status != nil
        } catch {
            await setAirPodsSessionOwnership(false)
            // MODSW1015A (AIRPODS H1): a Bluetooth recorder failure must not abort the
            // whole take. Permission problems and cancellation still surface; every
            // other failure records with the normal capture-session audio instead.
            if error is CancellationError { throw error }
            if case AirPodsTrackRecorder.RecorderError.permissionDenied = error { throw error }
            CameraDiagnostics.shared.record(error: error, event: "airpods_recording_failed_capture_audio_fallback")
            airPodsRecordingStatus = nil
            publishDiagnosticsStatus("AirPods recording could not start. Recording with the standard microphone.")
            return false
        }
    }

    func finishAirPodsRecording() async -> AirPodsMovieAudioPlan? {
        guard AirPodsTrackRecorder.shared.isActive else { return completedAirPodsAudioPlan }
        let origin: Double?
        if airPodsOwningGraph == .dualAspect {
            origin = await dualAspectLensService.recordingAudioHostOrigin()
        } else if airPodsOwningGraph == .multiCam {
            origin = await multiCamService.recordingAudioHostOrigin()
        } else { origin = await captureService.recordingAudioHostOrigin() }
        do {
            // RELREVIEW1123: the stop waits off the main thread (engine stop, session restore, a start still running).
            let finished = try await Task.detached(priority: .userInitiated) {
                try AirPodsTrackRecorder.shared.finish()
            }.value
            if let take = finished {
                let plan = AirPodsMovieAudioPlan(take: take, videoHostStartSeconds: origin)
                completedAirPodsAudioPlan = plan
                if let file = take.tracks.flatMap(\.segments).first?.fileURL {
                    try JSONEncoder().encode(plan).write(to: file.deletingLastPathComponent()
                        .appendingPathComponent("airpods-video-plan.json"), options: .atomic)
                }
                if let failure = take.failure { publishDiagnosticsStatus(failure) }
                if origin == nil { publishDiagnosticsStatus("Audio preserved; video clock verification is pending.") }
            }
        } catch {
            publishError(error)
            CameraDiagnostics.shared.record(error: error, event: "airpods_audio_finish_failed")
        }
        await setAirPodsSessionOwnership(false)
        refreshAirPodsMicrophone()
        return completedAirPodsAudioPlan
    }

    func startRecording(
        settings requestedSettings: ShotGuideCaptureSettings? = nil,
        source: String
    ) {
        let usageRequestedAt = ProcessInfo.processInfo.systemUptime   // PHG1208A01 perf record_start
        CameraDiagnostics.shared.record("recording_start_requested", fields: [
            "mode": (requestedSettings ?? settings).mode.rawValue,
            "source": source,
            "access_state": String(describing: accessState),
            "is_busy": String(isBusy),
            "is_mode_transitioning": String(isModeTransitioning),
            "has_pending_start": String(recordingStartTask != nil),
            "lifecycle_active": String(isLifecycleActive)
        ])
        guard hasActiveCaptureSession, activeCaptureGraph != .none else {
            if requestedSettings != nil { isQuickTake = false }
            rejectCapture(for: (requestedSettings ?? settings).mode, reason: "camera_graph_not_ready")
            return
        }
        guard recordingStartTask == nil, !isModeTransitioning else {
            CameraDiagnostics.shared.record("recording_start_rejected", fields: [
                "mode": (requestedSettings ?? settings).mode.rawValue,
                "source": source,
                "reason": recordingStartTask != nil ? "start_already_pending" : "mode_transitioning"
            ])
            rejectCapture(
                for: (requestedSettings ?? settings).mode,
                reason: recordingStartTask != nil ? "start_already_pending" : "mode_transitioning"
            )
            if requestedSettings != nil { isQuickTake = false }
            return
        }
        // STORAGE1114: a take that cannot be finished is not started.
        let freeBytes = recordingFreeBytes()
        if RecordingStoragePolicy.decision(freeBytes: freeBytes, isRecording: false) == .refuseStart {
            CameraDiagnostics.shared.record("recording_start_rejected", fields: [
                "mode": (requestedSettings ?? settings).mode.rawValue, "source": source,
                "reason": "storage_low", "free_bytes": String(freeBytes ?? -1), "audit": "STORAGE1114"
            ])
            lastError = RecordingStoragePolicy.refuseStartNotice   // an alert with OK (owner decision 11/14)
            rejectCapture(for: (requestedSettings ?? settings).mode, reason: "storage_low")
            if requestedSettings != nil { isQuickTake = false }
            return
        }
        recentVideoThumbnailTask?.cancel()
        recentVideoThumbnailTask = nil
        setCaptureReliabilityState("starting", mode: (requestedSettings ?? settings).mode)
        if pendingVideoSaveTask != nil {
            pendingVideoSaveTask?.cancel()
            CameraDiagnostics.shared.record("multicam_pending_output_paused", fields: [
                "reason": "new_recording"
            ])
        }
        isBusy = true
        updateVideoRotation()
        var captureSettings = requestedSettings ?? settings
        captureSettings.enforceAudioPolicy()
        captureSettings.saveToPhotos = RecordingPhotoLibraryPolicy.shouldSave(
            mode: captureSettings.mode, saveToPhotos: captureSettings.saveToPhotos
        )
        if skipsPhotoSaveForUITesting { captureSettings.saveToPhotos = false }
        recordingWantsPhotoLibrarySave = captureSettings.saveToPhotos
        let recordsRideHUD = captureSettings.recordsRideHUD   // REALTIME1116: Video has its own switch
        recordingRideTelemetryTimeline = RideTelemetryTimeline()
        isRecordingRideTelemetry = recordsRideHUD
        if recordsRideHUD {
            // HUDREC1009: reset at the record request, before asynchronous camera admission.
            let timestamp = Date()
            let metrics = rideTelemetryReducer.beginRecording(at: timestamp)
            rideTelemetry = rideTelemetry?.applyingRecordingMetrics(metrics)
            recordingRideTelemetryTimeline.beginPresentation(
                atHostSeconds: Self.currentHostTimeSeconds, timestamp: timestamp)
        }
        recordingRideHUDStyleSnapshot = recordsRideHUD ? captureSettings.rideHUDStyle : nil
        recordingRideHUDLayoutSnapshot = recordsRideHUD ? .current() : nil
        recordingRideMeasurementSnapshot = recordsRideHUD ? .resolved() : nil
        // REALTIME1116: Video's HUD switch always means a saved HUD video.
        recordingRideHUDDerivedOutputSnapshot = recordsRideHUD
            ? (captureSettings.mode == .video ? .synchronizedHUD : captureSettings.rideHUDDerivedOutput)
            : nil
        if recordsRideHUD, let rideTelemetry, rideLocation != nil {
            recordingRideTelemetryTimeline.append(RideTelemetryTimelineSample(
                hostTimeSeconds: Self.currentHostTimeSeconds,
                state: rideTelemetry
            ))
        } else if recordsRideHUD {
            recordingRideTelemetryTimeline.markLocationUnavailable(atHostSeconds: Self.currentHostTimeSeconds)
        }
        let colorEffectSnapshot = currentLUTSelectionSnapshot()
        recordingRegionalLUTSnapshot = activeRegionalLUT
        recordingLUTSnapshot = colorEffectSnapshot
        recordingOutputStoragePolicySnapshot = colorEffectSnapshot.originalPublicationIntent(
            hasProcessing: recordingRegionalLUTSnapshot?.hasEffect == true,
            storagePolicy: captureSettings.outputStoragePolicy) == false
            ? .processedOnly : captureSettings.outputStoragePolicy
        // TFIX1026A: the take configures the still pipeline too, because a photo
        // can be taken while it runs. Deciding this before the session transaction
        // is what keeps that still out of Apple's deferred delivery.
        let recordingBakesEffects = photoBakesEffects(
            lut: colorEffectSnapshot.item,
            hasProcessing: recordingRegionalLUTSnapshot?.hasEffect == true,
            softwareApertureFNumber: activeSoftwareApertureFNumber,
            portraitRenderingRequired: false,
            settings: captureSettings
        )
        let shouldDeferVideoSave = captureSettings.saveToPhotos
        if shouldDeferVideoSave { captureSettings.saveToPhotos = false }
        if captureSettings.videoCodec == .av1Experimental {
            captureSettings.videoCodec = .hevc
            CameraDiagnostics.shared.record("av1_preflight_fallback", fields: [
                "reason": "software_encoder_runtime_unavailable",
                "fallback": "hevc"
            ])
            publishDiagnosticsStatus("The AV1 encoder is not available, so HEVC was used before recording.")
        }
        if captureSettings.mode == .slowMotion || captureSettings.mode == .timeLapse {
            captureSettings.videoCodec = .hevc
        }
        let generation = lifecycleGeneration
        let sessionGeneration = CaptureGeneration(rawValue: UInt64(max(0, generation)))
        let commonEpoch = recordingEpoch &+ 1
        let dualAspectConfigurationSnapshot = captureSettings.mode == .dualAspect
            ? dualAspectPreviewConfiguration
            : nil
        let usesIndependentDualAspect = captureSettings.mode == .dualAspect
            && dualAspectConfigurationSnapshot?.lensConfiguration.usesIndependentLenses == true
        let usesSharedSensorDualAspect = captureSettings.mode == .dualAspect
            && dualAspectConfigurationSnapshot?.lensConfiguration.sourcePolicy == .sharedSensorCrop
        let usesMultiCam = captureSettings.usesMultiCamSession && !usesIndependentDualAspect
        let usesScreenCapture = AppScreenRecordingPolicy.usesSystemRecording(
            isMultiCameraVideo: captureSettings.mode == .dualCapture && usesMultiCam,
            pictureInPicture: dualPreviewConfiguration.mode == .pictureInPicture,
            hudEnabled: captureSettings.rideHUDEnabled)
        recordingUsesScreenCapture = usesScreenCapture
        recordingDualAspectConfiguration = dualAspectConfigurationSnapshot
        recordingDualPreviewConfiguration = usesMultiCam ? dualPreviewConfiguration : nil
        // PIPBG1003A: sidecar capture and frame rendering have independent lifetimes.
        if usesMultiCam, !usesScreenCapture, dualPreviewConfiguration.mode == .pictureInPicture {
            recordingCompositionSession = RecordingCompositionSession(
                configuration: dualPreviewConfiguration,
                hudStyle: recordsRideHUD && captureSettings.rideHUDDerivedOutput == .synchronizedHUD ? captureSettings.rideHUDStyle : nil,
                measurementSystem: recordingRideMeasurementSnapshot ?? .resolved(),
                hudLayout: recordingRideHUDLayoutSnapshot ?? .current(),
                backgroundEnabled: captureSettings.backgroundCompositionEnabled,
                hostSeconds: Self.currentHostTimeSeconds
            )
        } else if !usesMultiCam, recordsRideHUD, captureSettings.rideHUDDerivedOutput == .synchronizedHUD,
                  liveHUDRecordingWanted(captureSettings), captureSettings.sharesHighRateMovieData {
            // REALTIME1116: the same HUD state the Multi Camera recorder reads, drawn into the Video frames.
            recordingCompositionSession = RecordingCompositionSession(
                configuration: dualPreviewConfiguration, hudStyle: captureSettings.rideHUDStyle,
                measurementSystem: recordingRideMeasurementSnapshot ?? .resolved(),
                hudLayout: recordingRideHUDLayoutSnapshot ?? .current(),
                backgroundEnabled: captureSettings.backgroundCompositionEnabled,
                hostSeconds: Self.currentHostTimeSeconds)
        } else { recordingCompositionSession = nil }
        recordingCommonEpoch = captureSettings.mode == .dualAspect ? commonEpoch : nil
        recordingDualAspectRotationSamples.removeAll(keepingCapacity: true)
        recordingDualAspectSourceStartPTS = nil
        let previewFramesRequired = singlePreviewFrameDeliveryRequired(for: captureSettings)
        applyPreviewFrameDeliveryPolicy(for: captureSettings)
        let orientationState = cameraOrientationState
        let physicalOrientation = appliedPhysicalDeviceOrientation
        recordingOrientationState = orientationState
        recordingPhysicalOrientation = physicalOrientation
        recordingDualAspectAppliedConfiguration = captureSettings.mode == .dualAspect
            ? dualAspectLensSupport.appliedConfiguration
            : nil
        let metadataSnapshot = captureMetadataSnapshot(
            mediaFields: [
                "captureType": "video",
                "mode": captureSettings.mode.rawValue,
                "videoCodec": captureSettings.videoCodec.rawValue
            ].merging(usesMultiCam ? TakePostProcessingFields.fields(
                lutIdentifier: colorEffectSnapshot.usesCreativeEffect ? colorEffectSnapshot.item?.id : nil,
                lutIntensity: colorEffectSnapshot.intensity,
                configuration: dualPreviewConfiguration.mode == .pictureInPicture ? dualPreviewConfiguration : nil,
                hudStyle: recordingRideHUDStyleSnapshot) : [:]) { _, new in new }
        )
        recordingMetadataSnapshot = metadataSnapshot
        CameraDiagnostics.shared.record("recording_orientation_snapshot", fields: [
            "interface_orientation": orientationState.interfaceOrientation.rawValue,
            "rotation_angle": String(orientationState.videoRotationAngle),
            "epoch": String(orientationState.epoch),
            "locked": String(orientationState.isLocked)
        ])
        // RECSP1015A: video starts are not delayed by an implicit Creator countdown.
        let startIdentity = recordingStartCoordinator.begin()
        let task = Task { [weak self] in
            guard let self else { return }
            // RECICL1005: recovery can change the graph before this task catches cancellation.
            defer {
                if recordingStartCoordinator.finish(startIdentity) {
                    CameraProcessingActivity.shared.setRecording(isRecording || recordingStartTask != nil, owner: ObjectIdentifier(self))
                    CameraDiagnostics.shared.record("recording_start_task_released", fields: [
                        "mode": captureSettings.mode.rawValue,
                        "generation": String(generation),
                        "current_generation": String(lifecycleGeneration)
                    ])
                    syncPhotoBakesEffects()   // PHOTO48FIRST1126: a start that did not record changed it too
                }
            }
            do {
                audioWaveformSeenRoles.removeAll()
                try Task.checkCancellation()
                guard isLifecycleActive, lifecycleGeneration == generation else {
                    throw CancellationError()
                }
                // MODEGLOBAL1031: the timer is a top-bar choice for every mode, so a recording waits
                // for it too. The shutter pressed during the countdown cancels the start.
                if captureSettings.timerDuration > 0, requestedSettings == nil {
                    for remaining in stride(from: Int(captureSettings.timerDuration), through: 1, by: -1) {
                        try Task.checkCancellation()
                        countdown = remaining
                        try await Task.sleep(for: .seconds(1))
                    }
                    countdown = nil
                    try Task.checkCancellation()
                    guard isLifecycleActive, lifecycleGeneration == generation else {
                        throw CancellationError()
                    }
                }
                try await captureSessionCoordinator.reserveRecordingStart(
                    generation: sessionGeneration
                )
                // AUDIT1113 (C3): the take's microphone plan, decided once. The system prompt still
                // appears the first time; a declined or restricted microphone records without sound.
                let audioPlan = await RecordingMicrophonePolicy.resolve(
                    audioPlanned: captureSettings.includeAudio && captureSettings.mode != .timeLapse
                ) { await CameraHardwareDiscovery.requestAuthorization(for: .audio) }
                recordingAudioPlan = audioPlan
                CameraDiagnostics.shared.record("recording_audio_plan", fields: audioPlan.diagnosticFields
                    .merging(["mode": captureSettings.mode.rawValue, "service": "controller"]) { current, _ in current })
                try Task.checkCancellation()
                _ = usesScreenCapture ? false
                    : try await prepareAirPodsRecording(settings: captureSettings, audioPlan: audioPlan)
                await applyVideoRotation(
                    for: orientationState,
                    physicalOrientation: physicalOrientation
                )
                try Task.checkCancellation()
                if usesScreenCapture {
                    multiCameraScreenRecording.onRecoveryAvailable = { [weak self] in
                        self?.presentPendingScreenRecordingRecovery()
                    }
                    multiCameraScreenRecording.onInterruption = { [weak self] message in
                        guard let self, self.recordingUsesScreenCapture else { return }
                        self.publishDiagnosticsStatus(message)
                        let finalization: Task<Void, Never>?
                        if self.isRecording { finalization = self.stopRecording() }
                        else {
                            self.recordingStartTask?.cancel()
                            finalization = self.recordingStartTask
                        }
                        Task { @MainActor [weak self] in
                            await finalization?.value
                            guard let self else { return }
                            self.presentPendingScreenRecordingRecovery()
                        }
                    }
                    publishDiagnosticsStatus("PIP + HUD records the whole app screen at system quality. iOS may ask for recording permission.")
                    try await multiCameraScreenRecording.start(includeAudio: audioPlan.recordsAudio,
                        savePerRouteWAV: captureSettings.savePerRouteWAV,
                        hasPostOnlyEffects: activeSoftwareApertureFNumber != nil || recordingRegionalLUTSnapshot != nil)
                } else if usesIndependentDualAspect {
                    guard dualAspectLensCaptureEnabled else {
                        throw CaptureError.unsupported(
                            dualAspectLensSupport.reason ?? "The selected lens combination cannot be used."
                        )
                    }
                    try await dualAspectLensService.startRecording(
                        metadataSnapshot: metadataSnapshot,
                        commonEpoch: commonEpoch,
                        storagePolicy: captureSettings.outputStoragePolicy,
                        savePerRouteWAV: captureSettings.savePerRouteWAV
                    )
                } else if usesMultiCam {
                    if let composition = recordingCompositionSession {
                        let size = await multiCamService.realtimeCompositionCanvasSize(
                            mainPane: dualPreviewConfiguration.mainPane)
                        await composition.prepareTelemetry(rideLocation == nil ? nil : rideTelemetry,
                            canvasAspectRatio: size.height / max(size.width, 1))
                        try Task.checkCancellation()
                    }
                    // LUTLIVE1101: leveled Multi Camera sides grade inside their Horizon render, with the
                    // same full-frame-only rule as Video.
                    let liveLUT = colorEffectSnapshot.item.flatMap { item -> CameraLUTItem? in
                        guard captureSettings.horizonLockMode.isEnabled,
                              recordingRegionalLUTSnapshot == nil, activeSoftwareApertureFNumber == nil,
                              colorEffectSnapshot.intensity > 0, !item.isIdentity,
                              // LUTFORM1101: blur-based finishes stay in the deferred pass (A13 budget).
                              !item.hasRuntimeFinish, HorizonLockFrameProcessor.liveLUTSupported,
                              item.cube.descriptor.dimension == .threeD else { return nil }
                        return item
                    }
                    await multiCamService.setHorizonLiveLUT(liveLUT, intensity: colorEffectSnapshot.intensity)
                    // MULTILUT1103: both sensor files and the composite take the look on the GPU while recording.
                    let liveFrameLUT = colorEffectSnapshot.item.flatMap { item -> CameraLUTItem? in
                        colorEffectSnapshot.intensity > 0 && !item.isIdentity
                            && VideoLookPolicy.multiCameraGradesLive(
                                videoLookTraits(item), composesPiPInRealtime: PiPRecordingPolicy.composesInRealtime,
                                horizonLockEnabled: captureSettings.horizonLockMode.isEnabled,
                                hasRegionalLUT: recordingRegionalLUTSnapshot != nil,
                                hasSoftwareAperture: activeSoftwareApertureFNumber != nil) ? item : nil
                    }
                    await multiCamService.setLiveFrameLUT(liveFrameLUT, intensity: colorEffectSnapshot.intensity)
                    let lookNeedsDeferredGrade = colorEffectSnapshot.item?.isIdentity == false && liveFrameLUT == nil
                    _ = try await multiCamService.startRecording(
                        metadataSnapshot: metadataSnapshot,
                        previewFrameDelivery: multiCamPreviewFrameDeliveryRequired(for: captureSettings),
                        storagePolicy: captureSettings.outputStoragePolicy,
                        savePerRouteWAV: captureSettings.savePerRouteWAV,
                        // PIPJSON1029: originals + layout sidecar now; the composite is a queued job.
                        realtimePiPRequest: PiPRecordingPolicy.composesInRealtime ? recordingCompositionSession.map { session in
                            RealtimeMultiCameraPiPRecordingRequest(state: session.state,
                                admissionFailure: (captureSettings.horizonLockMode.isEnabled || lookNeedsDeferredGrade
                                    || self.recordingRegionalLUTSnapshot != nil || self.activeSoftwareApertureFNumber != nil
                                    || AirPodsTrackRecorder.shared.isActive) ? "Effects or external audio require synchronized deferred composition" : nil,
                                screenCaptureRegion: PiPScreenCaptureSurfaceStore.shared.snapshot())
                        } : nil
                    )
                } else {
                    await captureService.setVideoFrameSink(
                        previewFramesRequired ? sensorDriver : nil,
                        generation: CaptureGeneration(rawValue: UInt64(max(0, generation)))
                    )
                    // LUTLIVE1101 (user: LUT first, right after the sensor) / SAVEHW1101: a Video take grades
                    // its frames on the GPU instead of re-encoding afterwards.
                    let liveLUT = colorEffectSnapshot.item.flatMap { item -> CameraLUTItem? in
                        // OUTDEF1102 / VIDLIVE1112: a take graded live has no original before the LUT, whatever the
                        // storage setting; Horizon keeps its unleveled companion.
                        liveLUTGradingEligible(captureSettings) && colorEffectSnapshot.intensity > 0 ? item : nil
                    }
                    await captureService.setHorizonLiveLUT(liveLUT, intensity: colorEffectSnapshot.intensity)
                    await captureService.setLiveLightEffect(activeVideoLightEffect(captureSettings))   // LIGHTVID1114
                    if let composition = recordingCompositionSession {
                        // REALTIME1116: the first map is ready before the first frame, like Multi Camera.
                        let aspect = captureSettings.forcesLandscapeVideoOutput
                            ? VideoFramingGeometry.landscapeRatio(captureSettings.aspectRatio)
                            : VideoFramingGeometry.videoAspectCropRatio(for: captureSettings.aspectRatio)
                        let portrait = cameraOrientationState.videoRotationAngle.truncatingRemainder(dividingBy: 180) != 0
                        let widthOverHeight = max(0.1, aspect ?? 16 / 9)
                        await composition.prepareTelemetry(rideLocation == nil ? nil : rideTelemetry,
                            canvasAspectRatio: portrait && !captureSettings.forcesLandscapeVideoOutput
                                ? widthOverHeight : 1 / widthOverHeight)
                        try Task.checkCancellation()
                    }
                    await captureService.setLiveHUD(recordingCompositionSession?.state)   // REALTIME1116
                    // REALTIME1116: Voice Clear while recording where the device table allows it (off until measured).
                    if LiveLUTPolicy.isolatesVoiceLive, captureSettings.mode == .video, captureSettings.includeAudio,
                       audioPlan.recordsAudio, captureSettings.effectiveMicrophoneMode != .auto,
                       captureSettings.voiceClearEnabled, !AirPodsTrackRecorder.shared.isActive,
                       LiveVoiceIsolationWriter.isAvailable, await captureService.usesEnhancedMicrophoneRoute() {
                        let url = FileManager.default.temporaryDirectory
                            .appendingPathComponent("ShotGuide-voice-\(UUID().uuidString).m4a")
                        LiveVoiceTap.shared.attach(LiveVoiceIsolationWriter(
                            outputURL: url, hostSeconds: await captureService.audioSampleHostSecondsConverter()))
                        CameraDiagnostics.shared.record("voice_live_started", fields: ["audit": "REALTIME1116"])
                    } else {
                        LiveVoiceTap.shared.attach(nil)
                    }
                    try await captureService.startRecording(
                        settings: captureSettings,
                        metadataSnapshot: metadataSnapshot,
                        bakesEffects: recordingBakesEffects,
                        savesSystemEndedTake: shouldDeferVideoSave,
                        audioPlan: audioPlan
                    )
                    if requestedSettings == nil, !AirPodsTrackRecorder.shared.isActive {
                        let refreshed = await captureService.currentCapability()
                        try Task.checkCancellation()
                        guard isLifecycleActive, lifecycleGeneration == generation else {
                            throw CancellationError()
                        }
                        await reconcileSettingsWithAppliedCapture(using: refreshed)
                    }
                }
                try Task.checkCancellation()
                guard isLifecycleActive, lifecycleGeneration == generation else {
                    throw CancellationError()
                }
                try await captureSessionCoordinator.markRecordingStarted(generation: sessionGeneration)
                try Task.checkCancellation()
                guard isLifecycleActive, lifecycleGeneration == generation else {
                    throw CancellationError()
                }
                recordingEpoch &+= 1
                countdown = nil
                isRecording = true
                isRecordingPaused = false
                isBusy = false
                recordingDuration = 0
                // UXOPT03: 표시 시간의 기준점. 이후 값은 시계에서 계산한다.
                recordingElapsedClock.reset(at: ProcessInfo.processInfo.systemUptime)
                if usesSharedSensorDualAspect {
                    recordingDualAspectSourceStartPTS = dualAspectPreviewSensorDriver
                        .currentPresentationTimestamp()
                    CameraDiagnostics.shared.record("dual_aspect_recording_source_start", fields: [
                        "source_pts_seconds": recordingDualAspectSourceStartPTS.map {
                            String(format: "%.6f", CMTimeGetSeconds($0))
                        } ?? "unknown",
                        "physical_orientation": physicalOrientation.rawValue
                    ])
                }
                setCaptureReliabilityState("recording", mode: captureSettings.mode)
                if requestedReliabilitySoakProfile != nil {
                    reliabilitySoakFinalResultValue = "recording"
                }
                startRecordingTimer()
                if usesMultiCam {
                    startDualResourceMonitor()
                } else {
                    startSingleCameraCriticalPressureGuard()
                }
                reassertTorchAfterSessionChange()
                // AUDIT1113 (C3): told once per take, after the start messages so none replaces it.
                if let notice = audioPlan.startNotice { publishDiagnosticsStatus(notice) }
                CameraDiagnostics.shared.record("recording_start_committed", fields: [
                    "mode": captureSettings.mode.rawValue,
                    "generation": String(generation)
                ])
                // PHG1208A01: a countdown is not start latency.
                let usageTake = ProductUsage.takeAttributes(captureSettings)
                ProductUsage.feature("record", "start", usageTake)
                ProductUsage.takeStarted()
                if captureSettings.timerDuration <= 0 {
                    ProductUsage.perf("record_start", seconds: ProcessInfo.processInfo.systemUptime - usageRequestedAt,
                                      usageTake)
                }
            } catch is CancellationError {
                await discardStartedRecording(
                    usesIndependentDualAspect: usesIndependentDualAspect,
                    usesMultiCam: usesMultiCam, usesScreenCapture: usesScreenCapture
                )
                _ = await finishAirPodsRecording()
                await captureSessionCoordinator.markRecordingFinished(
                    generation: CaptureGeneration(rawValue: UInt64(max(0, generation)))
                )
                if lifecycleGeneration == generation {
                    isBusy = false
                    countdown = nil
                    if requestedSettings != nil { isQuickTake = false }
                }
                if recordingStartCoordinator.owns(startIdentity) {
                    clearRecordingStartSnapshots()
                }
                setCaptureReliabilityState("cancelled", mode: captureSettings.mode)
                CameraDiagnostics.shared.record("recording_start_cancelled", fields: [
                    "mode": captureSettings.mode.rawValue,
                    "generation": String(generation)
                ])
                ProductUsage.feature("record", "cancel", result: .cancel, ProductUsage.takeAttributes(captureSettings))
            } catch {
                await discardStartedRecording(
                    usesIndependentDualAspect: usesIndependentDualAspect,
                    usesMultiCam: usesMultiCam, usesScreenCapture: usesScreenCapture
                )
                _ = await finishAirPodsRecording()
                await captureSessionCoordinator.markRecordingFinished(
                    generation: CaptureGeneration(rawValue: UInt64(max(0, generation)))
                )
                if lifecycleGeneration == generation, isLifecycleActive {
                    isBusy = false
                    countdown = nil
                    if requestedSettings != nil { isQuickTake = false }
                    setCaptureReliabilityFailure(for: captureSettings.mode)
                    publishError(error)
                }
                ProductUsage.feature("record", "start", result: .fail, ProductUsage.takeAttributes(captureSettings))
                if requestedReliabilitySoakProfile != nil {
                    reliabilitySoakFinalResultValue = "fail:recording_start"
                }
                if recordingStartCoordinator.owns(startIdentity) {
                    clearRecordingStartSnapshots()
                }
            }
        }
        recordingStartTask = task
    }
}
