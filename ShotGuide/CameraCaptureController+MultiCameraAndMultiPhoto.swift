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
import enum CameraCore.MediaServicesResetPolicy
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

/// REPRIV2-1112: state of the INTERVAL1031 photo loop. Only this file reads or writes the fields;
/// the controller just stores the value.
struct PhotoIntervalLoopState {
    fileprivate var task: Task<Void, Never>?
    /// True while the loop itself presses the shutter, so that press is not taken as "stop".
    fileprivate var bypass = false
    /// B4/E7: shots that were saved, and failures in a row; a failed shot does not count as a shot.
    fileprivate var tally = PhotoIntervalTally()
}

/// B4/E7: counts saved interval shots (not attempts) and ends the loop after repeated failures.
struct PhotoIntervalTally: Equatable {
    static let failureLimit = 3
    private(set) var savedShots = 0
    private(set) var consecutiveFailures = 0
    /// Returns true when this failure reaches the limit and the loop must end.
    mutating func record(saved: Bool) -> Bool {
        if saved { savedShots += 1; consecutiveFailures = 0; return false }
        consecutiveFailures += 1
        return consecutiveFailures >= Self.failureLimit
    }
}

extension CameraCaptureController {
    func setMultiCameraLayout(_ layout: MultiCameraLayout) {
        if isCameraUIOnly {
            multiCameraLayout = layout
            if let previewMode = MultiCamPreviewLayoutMode(rawValue: layout.rawValue) {
                setDualPreviewMode(previewMode)
            }
            if settings.mode != .creator { setMode(layout.engineMode) }
            return
        }
        guard layout != .singleSensor || settings.mode == .creator else { return }
        guard !isRecording, recordingStartTask == nil, recordingFinalizeTask == nil else { return }
        if isBusy || isModeTransitioning {
            deferCameraControl(.layout(layout))
            return
        }
        if settings.mode == .creator {
            var updated = settings
            updated.creatorSingleSensor = layout == .singleSensor
            if updated.isSingleSensorCreator,
               !capability.lenses.contains(where: { $0.id == updated.lensID && !$0.isVirtualDevice }) {
                let lenses = capability.lenses.filter { $0.position == updated.position && !$0.isVirtualDevice }
                updated.lensID = (lenses.first { $0.kind == .wide } ?? lenses.first)?.id
                updated.zoomFactor = 1
            }
            if let previewMode = MultiCamPreviewLayoutMode(rawValue: layout.rawValue) {
                setDualPreviewMode(previewMode)
            }
            applySettings(updated)
            return
        }
        multiCameraLayout = layout
        if layout.engineMode == .dualAspect {
            var configuration = dualAspectPreviewConfiguration
            if settings.mode == .dualCapture {
                configuration.lensConfiguration = DualAspectLensConfiguration(
                    verticalLensID: settings.dualFrontLensID,
                    horizontalLensID: settings.dualBackLensID,
                    sourcePolicy: settings.dualFrontLensID == settings.dualBackLensID
                        ? .sharedSensorCrop : .independentSensors
                )
                configuration.verticalResolution = settings.dualFrontVideoResolution
                configuration.horizontalResolution = settings.dualBackVideoResolution
                configuration.verticalFrameRate = settings.dualFrontFrameRate
                configuration.horizontalFrameRate = settings.dualBackFrameRate
                // `.automatic` maps to `nil`, which means "leave the sensor
                // coordinator's choice intact". Substituting `.zero` here pinned
                // the pane to a fixed physical orientation, so an Auto pane
                // stopped following device rotation in the Dual Aspect layouts.
                // Only an explicit rotation may overwrite the configuration.
                if let verticalRotation = dualPaneRotation(for: .front)
                    .dualAspectPhysicalOrientation(for: .vertical) {
                    configuration.verticalOrientation = verticalRotation
                }
                if let horizontalRotation = dualPaneRotation(for: .back)
                    .dualAspectPhysicalOrientation(for: .horizontal) {
                    configuration.horizontalOrientation = horizontalRotation
                }
                reconcileDualAspectFormat(for: .vertical, configuration: &configuration)
                reconcileDualAspectFormat(for: .horizontal, configuration: &configuration)
            }
            configuration.verticalPaneFirst = layout == .portraitOnTop
            updateDualAspectPreviewConfiguration(configuration)
        } else if let previewMode = MultiCamPreviewLayoutMode(rawValue: layout.rawValue) {
            if settings.mode == .dualAspect {
                settings.dualFrontLensID = dualAspectPreviewConfiguration.lensConfiguration.verticalLensID
                settings.dualBackLensID = dualAspectPreviewConfiguration.lensConfiguration.horizontalLensID
                settings.dualFrontVideoResolution = dualAspectPreviewConfiguration.verticalResolution
                settings.dualBackVideoResolution = dualAspectPreviewConfiguration.horizontalResolution
                settings.dualFrontFrameRate = dualAspectPreviewConfiguration.verticalFrameRate
                settings.dualBackFrameRate = dualAspectPreviewConfiguration.horizontalFrameRate
                modeVideoFormatMemory[Self.modeCameraMemoryKey(mode: .dualCapture, position: settings.position, lensID: settings.lensID)] = CameraModeVideoFormatMemory(settings: settings)
            }
            setDualPreviewMode(previewMode)
        }
        setMode(layout.engineMode)
    }

    func selectVisibleMode(_ mode: CameraMode) {
        setMode(mode == .dualCapture ? multiCameraLayout.engineMode : mode)
    }

    func setDualPreviewMode(_ mode: MultiCamPreviewLayoutMode) {
        var updated = dualPreviewConfiguration
        updated.mode = mode
        dualPreviewConfiguration = updated
    }

    /// FIX26-1028 (#17): Creator offers PiP and Single Sensor only, so a Speaker or Equal Split
    /// layout saved earlier (or by another mode) is folded back to PiP when Creator is entered.
    /// VIDPROMPT1122 (user): the prompter is switched on from Video as well as from Multi Camera. From Video
    /// it opens Creator on one sensor (Video's camera with the script), and Off goes back to where it was
    /// turned on. The origin is kept in the defaults so Off still returns to Video after a relaunch.
    func setPrompter(on: Bool) {
        let originKey = "camera.creator.enteredFromVideo"
        if on {
            guard settings.mode != .creator else { return }
            let fromVideo = !settings.usesMultiCamSession && settings.mode != .dualAspect
            UserDefaults.standard.set(fromVideo, forKey: originKey)
            // RELREVIEW1122: from Multi Camera it is two sensors, not whatever the last Creator visit (from Video) kept.
            pendingCreatorSingleSensor = fromVideo
            setMode(.creator)
        } else {
            guard settings.mode == .creator else { return }
            setMode(UserDefaults.standard.bool(forKey: originKey) ? .video : .dualCapture)
        }
    }

    func enforceCreatorPreviewLayout() {
        guard dualPreviewConfiguration.mode == .speaker || dualPreviewConfiguration.mode == .equalSplit else { return }
        setDualPreviewMode(.pictureInPicture)
    }

    func toggleDualPreviewMask() {
        var updated = dualPreviewConfiguration
        updated.pipMask = updated.pipMask == .circle ? .roundedRectangle : .circle
        if updated.pipMask == .circle {
            updated.pipRect = updated.pipRect.normalized(for: .circle)
        }
        dualPreviewConfiguration = updated
    }

    func updateDualPreviewConfiguration(_ configuration: MultiCamPreviewConfiguration) {
        dualPreviewConfiguration = configuration
    }

    func setMultiPhotoPreviewLayout(_ layout: MultiPhotoPreviewLayout) {
        guard !isBusy else { return }
        multiPhotoPreviewLayout = [.grid2x2, .heroPlusThree].contains(layout) ? .rearThree : layout
    }

    func setMultiPhotoCompositionFOV(_ fov: MultiPhotoCompositionFOV) {
        guard !isBusy else { return }
        multiPhotoCompositionFOV = fov
        if settings.multiCamProcessingMode == .softwareAndHardware {
            resetMultiPhotoCompositionPreview(
                state: "waiting_for_three_live_frames",
                reason: "fov_changed"
            )
        }
        CameraDiagnostics.shared.record("multi_photo_composition_fov_changed", fields: [
            "target_fov": fov.rawValue
        ])
    }

    func resetMultiPhotoCompositionPreview(state: String, reason: String) {
        multiPhotoCompositionPreviewTask?.cancel()
        multiPhotoCompositionPreviewTask = nil
        latestMultiPhotoCompositionSamples.removeAll(keepingCapacity: true)
        lastMultiPhotoCompositionPreviewScheduledUptime = 0
        multiPhotoCompositionPreviewSequence &+= 1
        multiPhotoCompositionPreviewImage = nil
        multiPhotoCompositionPreviewState = state
        CameraDiagnostics.shared.record("multi_photo_composition_preview_reset", fields: [
            "reason": reason,
            "state": state
        ])
    }

    func updateMultiPhotoCompositionPreviewState(for plan: MultiPhotoPreviewPlan) {
        guard settings.mode == .multiPhoto,
              settings.multiCamProcessingMode == .softwareAndHardware else {
            multiPhotoCompositionPreviewState = "disabled"
            return
        }
        guard multiPhotoCalibrationProfile != nil else {
            multiPhotoCompositionPreviewState = "calibration_unavailable"
            return
        }
        if !plan.isExactAllLive {
            multiPhotoCompositionPreviewState = "cached_or_rotating"
        } else if multiPhotoCompositionPreviewImage == nil {
            multiPhotoCompositionPreviewState = "waiting_for_three_live_frames"
        }
    }

    func receiveMultiPhotoCompositionPreview(
        role: MultiCameraRole,
        data: Data,
        timestamp: CaptureClock,
        generation: UInt64
    ) {
        guard isLifecycleActive,
              !isModeTransitioning,
              hasActiveCaptureSession,
              activeCaptureGraph == .multiPhoto,
              settings.mode == .multiPhoto,
              settings.multiCamProcessingMode == .softwareAndHardware,
              let plan = multiPhotoPreviewPlan else { return }
        let requiredRoles = MultiPhotoProductionResultPolicy.allowedRoles
        guard Set(plan.requestedRoles) == Set(requiredRoles),
              Set(plan.liveRoles) == Set(requiredRoles),
              requiredRoles.contains(role) else { return }
        // CRITFL1005: selected composition stays active below critical.
        if resourceHealth.thermalState == "critical"
            || resourceHealth.memoryPressure.lowercased() == "critical" {
            multiPhotoCompositionPreviewState = "throttled_thermal_or_memory"
            CameraDiagnostics.shared.record("multi_photo_composition_preview_throttled", fields: [
                "thermal_state": resourceHealth.thermalState,
                "memory_pressure": resourceHealth.memoryPressure
            ])
            return
        }
        if let latestGeneration = latestMultiPhotoCompositionGenerationByRole[role],
           generation < latestGeneration {
            CameraDiagnostics.shared.record("multi_photo_composition_preview_stale_callback", fields: [
                "role": role.rawValue,
                "generation": String(generation),
                "latest_generation": String(latestGeneration)
            ])
            return
        }
        latestMultiPhotoCompositionGenerationByRole[role] = generation
        latestMultiPhotoCompositionSamples[role] = MultiPhotoPreviewSample(
            data: data,
            timestampNanoseconds: timestamp.nanoseconds,
            generation: generation
        )
        guard plan.isExactAllLive else {
            multiPhotoCompositionPreviewState = "cached_or_rotating"
            return
        }
        guard requiredRoles.allSatisfy({ latestMultiPhotoCompositionSamples[$0] != nil }) else {
            multiPhotoCompositionPreviewState = "waiting_for_three_live_frames"
            return
        }
        let samples = requiredRoles.compactMap { latestMultiPhotoCompositionSamples[$0] }
        let minimumTimestamp = samples.map(\.timestampNanoseconds).min() ?? 0
        let maximumTimestamp = samples.map(\.timestampNanoseconds).max() ?? 0
        guard maximumTimestamp - minimumTimestamp <= 2 * 33_333_333 else {
            multiPhotoCompositionPreviewState = "stale_pts"
            return
        }
        guard multiPhotoCompositionPreviewTask == nil else {
            return
        }
        let now = DispatchTime.now().uptimeNanoseconds
        guard now - lastMultiPhotoCompositionPreviewScheduledUptime >= 200_000_000 else {
            return
        }
        let dataByRole = Dictionary(uniqueKeysWithValues: zip(requiredRoles, samples).map {
            ($0.0, $0.1.data)
        })
        let assetIDsByRole = Dictionary(uniqueKeysWithValues: requiredRoles.map {
            ($0, "preview-\($0.rawValue)")
        })
        let fov = multiPhotoCompositionFOV
        guard let calibration = multiPhotoCalibrationProfile else {
            multiPhotoCompositionPreviewState = "calibration_unavailable"
            return
        }
        multiPhotoCompositionPreviewSequence &+= 1
        let sequence = multiPhotoCompositionPreviewSequence
        lastMultiPhotoCompositionPreviewScheduledUptime = now
        multiPhotoCompositionPreviewState = "processing"
        multiPhotoCompositionPreviewTask = Task { [weak self] in
            defer {
                if let self,
                   self.multiPhotoCompositionPreviewSequence == sequence {
                    self.multiPhotoCompositionPreviewTask = nil
                }
            }
            let data = await Task.detached(priority: .utility) { () -> Data? in
                do {
                    return try MultiPhotoCompositionProcessor.shared.process(
                        originalDataByRole: dataByRole,
                        assetIDsByRole: assetIDsByRole,
                        request: MultiPhotoCompositionRequest(
                            targetFOV: fov,
                            outputDimensions: MultiPhotoDimensions(width: 640, height: 480),
                            calibration: calibration
                        ),
                        outputFormat: .jpeg
                    ).data
                } catch {
                    return nil
                }
            }.value
            guard let self, !Task.isCancelled,
                  self.multiPhotoCompositionPreviewSequence == sequence,
                  self.isLifecycleActive,
                  !self.isModeTransitioning,
                  self.hasActiveCaptureSession,
                  self.activeCaptureGraph == .multiPhoto,
                  self.settings.mode == .multiPhoto,
                  self.settings.multiCamProcessingMode == .softwareAndHardware else { return }
            guard let data, let image = UIImage(data: data) else {
                self.multiPhotoCompositionPreviewState = "composition_failed"
                CameraDiagnostics.shared.record("multi_photo_composition_preview_failed")
                return
            }
            self.multiPhotoCompositionPreviewImage = image
            self.multiPhotoCompositionPreviewState = "ready"
        }
    }

    func toggleMultiPhotoRole(_ role: MultiCameraRole) {
        guard settings.mode == .multiPhoto, !isBusy else { return }
        guard multiPhotoRoles.contains(role) else { return }
        // MERGEPV1113: Merge fixes the lenses to wide + ultra-wide; the stored selection is not edited meanwhile.
        guard MultiPhotoMergePreviewPolicy.allowsSelectionToggle(in: multiPhotoEffectiveRoles) else { return }
        let availableRoles = Set(
            multiPhotoCaptureService.discoverCapability().devices.map(\.role)
        )
        guard availableRoles.contains(role) else { return }
        var updated = selectedMultiPhotoRoles
        if updated.contains(role) {
            guard updated.count > 1 else { return }
            updated.remove(role)
        } else {
            updated.insert(role)
        }
        selectedMultiPhotoRoles = updated
        if updated.contains(role) { preferMultiPhotoCaptureRole(role) }
        if settings.multiCamProcessingMode == .softwareAndHardware {
            resetMultiPhotoCompositionPreview(
                state: "waiting_for_three_live_frames",
                reason: "capture_roles_changed"
            )
        }
        if Self.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) {
            UserDefaults.standard.set(
                multiPhotoRoles.filter(updated.contains).map(\.rawValue),
                forKey: "camera.multiPhoto.selectedRoles"
            )
        }
        CameraDiagnostics.shared.record("multi_photo_selection_changed", fields: [
            "roles": multiPhotoCaptureRoles.map(\.rawValue).joined(separator: ",")
        ])
    }

    func focusMultiPhotoRole(_ role: MultiCameraRole, at point: CGPoint) {
        guard settings.mode == .multiPhoto, !isBusy, multiPhotoRoles.contains(role) else { return }
        preferMultiPhotoCaptureRole(role)
        Task { [weak self] in
            guard let self else { return }
            do {
                try await multiPhotoCaptureService.focusAndExpose(
                    role: role,
                    atDisplayPoint: point
                )
            } catch {
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "multi_photo_focus_failed"
                )
            }
        }
    }

    func toggleMultiPhotoFocusExposureLock(_ role: MultiCameraRole, at point: CGPoint) {
        guard settings.mode == .multiPhoto, !isBusy, multiPhotoRoles.contains(role) else { return }
        preferMultiPhotoCaptureRole(role)
        Task { [weak self] in
            guard let self else { return }
            do {
                let locked = try await multiPhotoCaptureService.toggleFocusExposureLock(
                    role: role,
                    atDisplayPoint: point
                )
                CameraDiagnostics.shared.record("multi_photo_focus_lock_changed", fields: [
                    "role": role.rawValue,
                    "locked": String(locked)
                ])
            } catch {
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "multi_photo_focus_lock_failed"
                )
            }
        }
    }

    func reportMultiPhotoPreviewError(_ error: Error) {
        CameraDiagnostics.shared.record(error: error, event: "multi_photo_preview_failed")
        guard settings.mode == .multiPhoto, activeCaptureGraph == .multiPhoto else {
            CameraDiagnostics.shared.record("multi_photo_preview_failure_ignored_stale_graph")
            return
        }
        publishError(error)
        recoverCameraGraph(after: error, source: "multi_photo_preview")
    }

    func handleMultiPhotoServiceFailure(
        event: String,
        fields: [String: String]
    ) {
        guard settings.mode == .multiPhoto, activeCaptureGraph == .multiPhoto else { return }
        let error = CaptureError.configurationFailed(
            fields["error"] ?? "Cycling the multi-camera preview failed."
        )
        publishError(error)
        recoverCameraGraph(after: error, source: "multi_photo_service_\(event)")
    }

    func focusAndExpose(at devicePoint: CGPoint, pane: MultiCamPreviewPane) {
        Task { [weak self] in
            do {
                try await self?.multiCamService.focusAndExpose(
                    at: devicePoint,
                    side: pane == .front ? .front : .back
                )
            } catch {
                self?.publishError(error)
            }
        }
    }

    func focusAndExpose(at devicePoint: CGPoint, pane: DualAspectPreviewPane) {
        guard settings.mode == .dualAspect,
              activeCaptureGraph == .dualAspect,
              !isBusy,
              !isRecording,
              !isModeTransitioning else { return }
        guard dualAspectIndependentGraphActive else {
            focusAndExpose(atDevicePoint: devicePoint)
            return
        }
        Task { [weak self] in
            do {
                try await self?.dualAspectLensService.focusAndExpose(
                    at: devicePoint,
                    pane: pane
                )
            } catch {
                self?.publishError(error)
            }
        }
    }

    func focusAndExpose(at normalizedPoint: CGPoint) {
        focusAndExpose(atDevicePoint: captureDevicePoint(from: normalizedPoint))
    }

    func focusAndExpose(atDevicePoint devicePoint: CGPoint) {
        // RELFIX1123: a NaN point (zero-size preview during a layout change) passes the clamps below.
        guard devicePoint.x.isFinite, devicePoint.y.isFinite else { return }
        let captureGeneration = lifecycleGeneration
        let requestedMode = settings.mode
        Task {
            do {
                try await captureService.focus(at: devicePoint)
                try await captureService.expose(at: devicePoint)
                if let minimumDistance = await captureService.photoTelephotoNearFocusLimit() {
                    publishDiagnosticsStatus("Telephoto near focus limit · Move farther away (minimum \(minimumDistance) mm)")
                }
                if requestedMode == .cinematic {
                    try await Task.sleep(for: .milliseconds(120))
                    let refreshed = await captureService.currentCapability()
                    guard isLifecycleActive,
                          lifecycleGeneration == captureGeneration,
                          settings.mode == requestedMode else { return }
                    capability = refreshed.preservingCoordinatedModeSupport(from: capability)
                }
            } catch {
                publishError(error)
            }
        }
    }

    private func reconcileExposureBias(_ applied: Float) {
        guard applied.isFinite, settings.exposureBias != applied else { return }
        settings.exposureBias = applied
        persistSettings(settings)
    }

    func scheduleExposureBias(_ requested: Float) {
        exposureTask?.cancel()
        exposureTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await Task.sleep(for: .milliseconds(35))
                try Task.checkCancellation()
                let applied = try await captureService.setExposureBias(requested)
                try Task.checkCancellation()
                reconcileExposureBias(applied)
            } catch is CancellationError {
                CameraDiagnostics.shared.record("exposure_bias_cancelled")
            } catch {
                let applied = await captureService.currentCaptureSettings().exposureBias
                reconcileExposureBias(applied)
                CameraDiagnostics.shared.record(error: error, event: "exposure_bias_failed")
            }
        }
    }

    func captureDevicePoint(from point: CGPoint) -> CGPoint {
        let transformed: CGPoint
        switch effectiveDeviceOrientation() {
        case .landscapeLeft:
            transformed = point
        case .landscapeRight:
            transformed = CGPoint(x: 1 - point.x, y: 1 - point.y)
        case .portraitUpsideDown:
            transformed = CGPoint(x: 1 - point.y, y: point.x)
        default:
            transformed = CGPoint(x: point.y, y: 1 - point.x)
        }
        if settings.position == .front && settings.mirrorFrontCamera {
            return CGPoint(x: 1 - transformed.x, y: transformed.y)
        }
        return transformed
    }

    func capture() {
        capture(source: "ui")
    }

    func captureFromCameraEvent() {
        guard !ActionCaptureRequest.shared.suppressesCameraEvent else { return }
        capture(source: "camera_capture_event")
    }

    func captureFromActionIntent(_ request: UUID) async {
        let requests = ActionCaptureRequest.shared
        defer { requests.finish(request) }
        while requests.isPending(request), !Task.isCancelled {
            // Start-only semantics: a second shortcut never toggles an active take off.
            if isRecording || recordingStartTask != nil { return }
            if isLifecycleActive, UIApplication.shared.applicationState == .active,
               accessState == .ready, hasActiveCaptureSession,
               activeCaptureGraph != .none, startupTask == nil,
               !isModeTransitioning, !isBusy {
                capture(source: "action_button_shortcut")
                return
            }
            if accessState == .unavailable { return }
            do { try await Task.sleep(for: .milliseconds(50)) }
            catch { return }
        }
        if !Task.isCancelled, requests.id == request {
            CameraDiagnostics.shared.record("action_capture_request_expired")
        }
    }

    func captureFromRemote() {
        capture(source: "watch_remote")
    }

    func capture(source: String) {
        guard !isFinishingTake else { return }
        // Stop/cancel/restart intent must not be dropped by the general busy gate.
        switch RecordingCaptureActionPolicy.action(phase: recordingControlPhase,
            isVideoMode: settings.mode.requiresVideoRecording, lifecycleActive: isLifecycleActive,
            restartAlreadyQueued: recordingRestartQueued) {
        case .cancelStart:
            recordingStartTask?.cancel()
            CameraDiagnostics.shared.record("recording_start_cancel_requested", fields: ["source": source])
            return
        case .stop:
            stopRecording(restorePreviewSettings: isQuickTake)
            return
        case .queueRestart:
            pendingRecordingRestartSource = source
            CameraDiagnostics.shared.record("recording_restart_queued", fields: ["source": source])
            return
        case .ignore: return
        case .normalCapture: break
        }
        // INTERVAL1031: with an interval set, the Photo shutter starts a still every N seconds;
        // pressing it again stops. The loop's own shots skip this check.
        if !photoIntervalLoop.bypass, isPhotoIntervalRunning {
            stopPhotoInterval(reason: "shutter")
            return
        }
        if !photoIntervalLoop.bypass, settings.mode == .photo, settings.photoIntervalSeconds > 0 {
            startPhotoInterval(source: source)
            return
        }
        guard !isModeTransitioning else {
            rejectCapture(for: settings.mode, reason: "mode_transitioning")
            return
        }
        guard accessState == .ready else {
            rejectCapture(for: settings.mode, reason: "access_not_ready")
            return
        }
        guard !isBusy else {
            rejectCapture(for: settings.mode, reason: "capture_busy")
            return
        }
        // QPAUSE1031: queued processing pauses around each shutter and resumes on its own.
        if !settings.mode.requiresVideoRecording { CameraProcessingActivity.shared.noteStillCapture() }
        CameraDiagnostics.shared.refreshRuntimeResourceState()
        refreshResourceHealth()
        if settings.mode == .multiPhoto {
            guard resourceAllows(.multiPhotoCapture) else {
                publishError(CaptureError.unsupported(resourceBlockReason(.multiPhotoCapture)))
                return
            }
            captureMultiPhoto()
            return
        }
        guard settings.mode != .dualAspect || dualAspectLensCaptureEnabled || isRecording else {
            publishError(CaptureError.unsupported(
                dualAspectLensSupport.reason ?? "The selected lens combination cannot be used."
            ))
            return
        }
        if settings.usesMultiCamSession && !resourceAllows(.multiCameraCapture) {
            publishError(CaptureError.unsupported(resourceBlockReason(.multiCameraCapture)))
            return
        }
        if isRecording {
            stopRecording(restorePreviewSettings: isQuickTake)
        } else if settings.mode.requiresVideoRecording {
            startRecording(source: source)
        } else {
            capturePhoto()
        }
    }

    private func startPhotoInterval(source: String) {
        let seconds = settings.photoIntervalSeconds
        guard seconds > 0, photoIntervalLoop.task == nil else { return }
        // RELREVIEW1124 (V4): the schedule and the ring run on the monotonic clock, so a changed device clock moves neither.
        let anchor = ProcessInfo.processInfo.systemUptime
        photoIntervalStartedUptime = anchor
        isPhotoIntervalRunning = true
        photoIntervalLoop.tally = PhotoIntervalTally()
        publishDiagnosticsStatus("Interval photos every \(Int(seconds.rounded())) s. Press the shutter to stop.")
        CameraDiagnostics.shared.record("photo_interval_started", fields: [
            "interval_seconds": String(seconds), "source": source
        ])
        photoIntervalLoop.task = Task { [weak self] in
            var lastTurn = 0
            while !Task.isCancelled {
                guard let self else { return }
                if settings.mode != .photo || settings.photoIntervalSeconds <= 0 {
                    finishPhotoInterval(shots: photoIntervalLoop.tally.savedShots, reason: "settings_changed")
                    return
                }
                if accessState == .ready, !isBusy, !isModeTransitioning {
                    photoIntervalLoop.bypass = true
                    capture(source: "photo_interval")
                    photoIntervalLoop.bypass = false
                }
                // INTRING1123 (user): wait for the next whole turn of the ring instead of a fixed gap after
                // the shot, so the time the shot itself takes does not slide it away from 12 o'clock.
                let period = max(1, settings.photoIntervalSeconds)
                let now = ProcessInfo.processInfo.systemUptime
                let turns = (now - anchor) / period
                let nextTurn = Int(turns.rounded(.down)) + 1
                // RELREVIEW1124 (V3): a shot that took longer than the interval skips the turns it overran; the ring keeps
                // turning, so say how many were missed (what to show or whether to stretch the gap is the user's call).
                let skipped = nextTurn - (lastTurn + 1)
                if skipped > 0 {
                    CameraDiagnostics.shared.record("photo_interval_skipped_turns", fields: [
                        "skipped": String(skipped), "interval_seconds": String(period),
                        "elapsed_seconds": String(format: "%.2f", now - anchor)
                    ])
                    // Interval notice (user decision 11/24): say the chosen interval could not be kept, through the status line.
                    publishDiagnosticsStatus("Interval photos could not keep \(Int(period.rounded())) s: a shot took longer, so \(skipped) turn\(skipped == 1 ? " was" : "s were") skipped.")
                }
                lastTurn = nextTurn
                let wait = max(0.05, anchor + Double(nextTurn) * period - now)
                try? await Task.sleep(for: .seconds(wait))
            }
            if let self { finishPhotoInterval(shots: photoIntervalLoop.tally.savedShots, reason: "stopped") }
        }
    }

    /// B4/E7: a still finished (saved or failed) while the interval runs. Counts saves only; repeated
    /// failures end the loop.
    fileprivate func notePhotoIntervalOutcome(saved: Bool) {
        guard isPhotoIntervalRunning, photoIntervalLoop.task != nil else { return }
        guard photoIntervalLoop.tally.record(saved: saved) else { return }
        let shots = photoIntervalLoop.tally.savedShots
        photoIntervalLoop.task?.cancel()
        finishPhotoInterval(shots: shots, reason: "repeated_failures")
        publishDiagnosticsStatus("Interval photos stopped after repeated failures · \(shots) shots")
    }

    func stopPhotoInterval(reason: String) {
        guard photoIntervalLoop.task != nil else { return }
        photoIntervalLoop.task?.cancel()
        photoIntervalLoop.task = nil
        isPhotoIntervalRunning = false
        photoIntervalStartedUptime = nil
        // B4/E7: a shot that is only counting down is cancelled; one already exposed finishes by itself.
        if countdown != nil, isBusy {
            invalidateCaptureTask(resetBusy: true)
            countdown = nil
            captureOrientationState = nil
            updateVideoRotation()
        }
        CameraDiagnostics.shared.record("photo_interval_stopped", fields: ["reason": reason])
        publishDiagnosticsStatus("Interval photos stopped")
    }

    private func finishPhotoInterval(shots: Int, reason: String) {
        photoIntervalLoop.task = nil
        guard isPhotoIntervalRunning else { return }
        isPhotoIntervalRunning = false
        photoIntervalStartedUptime = nil
        CameraDiagnostics.shared.record("photo_interval_finished", fields: [
            "shots": String(shots), "reason": reason
        ])
        publishDiagnosticsStatus("Interval photos stopped · \(shots) shots")
    }

    /// ADJ1030: after a Portrait still with depth, offer the depth-of-field adjustment screen.
    private func presentPortraitDepthReview(
        nativeResult: CaptureResult,
        settings: ShotGuideCaptureSettings,
        codec: CapturePhotoCodec,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) {
        guard settings.mode == .portrait, codec != .raw,
              let payload = nativeResult.photoPayload,
              let depth = payload.depthData,
              nativeResult.metadata["shotguideHorizonLevelledDegrees"] == nil else { return }
        #if SHOTGUIDE_RECORDING_ACCEPTANCE
        // NIGHT1123: the review's full-screen cover stops the camera on appear, and stop() cancels the
        // running acceptance probe (iPhone 18 Pro Max, Portrait x5 failed with CancellationError after
        // the second shot). Unattended photo runs have nobody to answer the review.
        if LaunchArguments.has(.uiTestRecordingRepeat) { return }
        #endif
        let formats: Set<OSType> = [kCVPixelFormatType_DisparityFloat16, kCVPixelFormatType_DisparityFloat32]
        portraitDepthReview = PortraitDepthReview(
            imageData: nativeResult.data ?? payload.imageData,
            depthData: depth,
            portraitEffectsMatte: payload.portraitEffectsMatte,
            depthIsDisparity: nativeResult.metadata["depthDataPixelFormat"].flatMap(UInt32.init).map(formats.contains) ?? false,
            initialFNumber: settings.portraitEffects.effectiveApertureFNumber ?? 2.8,
            codec: codec,
            metadataSnapshot: metadataSnapshot
        )
    }

    func dismissPortraitDepthReview() {
        portraitDepthReview = nil
    }

    /// `isMediaServicesResetRetry`: AUDIT1113 (D4) the one automatic retake of a shot that iOS's
    /// media-services reset (-11819) failed before its exposure; the timer is not run again.
    func capturePhoto(isMediaServicesResetRetry: Bool = false) {
        guard accessState == .ready, !isBusy, !isModeTransitioning else {
            rejectCapture(for: settings.mode, reason: "photo_gate_not_ready")
            return
        }
        // REMAIN1120 A6: a full phone gets the low-storage notice instead of a raw write error.
        let photoFreeBytes = recordingFreeBytes()
        guard RecordingStoragePolicy.allowsPhoto(freeBytes: photoFreeBytes) else {
            CameraDiagnostics.shared.record("photo_rejected_storage_low", fields: [
                "mode": settings.mode.rawValue, "free_bytes": String(photoFreeBytes ?? -1), "audit": "REMAIN1120"
            ])
            lastError = RecordingStoragePolicy.refusePhotoNotice   // same alert with OK as the recording notices
            rejectCapture(for: settings.mode, reason: "storage_low")
            return
        }
        recentVideoThumbnailTask?.cancel()
        recentVideoThumbnailTask = nil
        // PHSAVE1025: the shutter is held from this instant until `isBusy`
        // clears. Measuring from the Photos commit alone cannot say how long
        // the user was actually blocked, so the window starts here.
        let shutterStartedAt = ProcessInfo.processInfo.systemUptime
        setCaptureReliabilityState("busy", mode: settings.mode)
        invalidateCaptureTask()
        sensorRAWReviewTask?.cancel()
        sensorRAWReview = nil
        isBusy = true
        let captureSettings: ShotGuideCaptureSettings = {
            var snapshot = settings
            if isMediaServicesResetRetry { snapshot.timerDuration = 0 }
            return snapshot
        }()
        let colorEffectSnapshot = currentLUTSelectionSnapshot(
            allowsCreativeEffect: settings.photoCodec != .raw
        )
        let regionalLUTSnapshot = activeRegionalLUT
        // GLOW1114: the Light effect chosen now goes with this shot; it counts as processing like a look.
        let lightEffectSnapshot = activePhotoLightEffect(codec: captureSettings.photoCodec)
        // APRALL2801: software depth-of-field for Photo/Portrait stills. nil when
        // off or in Cinematic (Cinematic uses the hardware simulated aperture).
        let softwareApertureFNumber = activeSoftwareApertureFNumber
        var portraitEffects = captureSettings.mode == .portrait
            && captureSettings.photoCodec != .raw && !captureSettings.livePhotoEnabled
            ? captureSettings.portraitEffects : nil
        // APRPOR1017C: with a physical variable aperture the saved photo keeps the lens
        // bokeh; only Portrait Lighting is rendered.
        if capability.hardwareApertureStatus.isSupported { portraitEffects?.backgroundBlurEnabled = false }
        let portraitRenderingRequired = portraitEffects?.requiresRendering(
            lighting: captureSettings.portraitLightingEffect,
            intensity: Double(captureSettings.portraitLightingIntensity)
        ) == true
        updateVideoRotation()
        let orientationState = cameraOrientationState
        let physicalOrientation = appliedPhysicalDeviceOrientation
        // PHZLOCK91E: snapshot the residual roll at shutter time. The save
        // path crops only for tilt beyond the ~2° green band, so a level shot
        // is still full-resolution — no need to force nil at green, and passing
        // the residual keeps the saved photo identical to the continuous
        // preview (no jump at the green↔yellow boundary).
        let horizonPhotoRoll: Double? = (settings.horizonLockMode.isEnabled && settings.mode.isPhotoMode)
            ? levelMonitor.gravityRollRadians
            : nil
        captureOrientationState = orientationState
        CameraDiagnostics.shared.record("photo_orientation_snapshot", fields: [
            "interface_orientation": orientationState.interfaceOrientation.rawValue,
            "rotation_angle": String(orientationState.videoRotationAngle),
            "epoch": String(orientationState.epoch)
        ])
        let captureGeneration = captureTaskCoordinator.generation
        // SHUTFREE1101 (user): the shutter is free once the exposure is done. From then on this shot
        // finishes on its own — a following shot neither cancels it nor skips its save.
        let shutter = ShutterRelease()
        captureTaskCoordinator.install(Task { [weak self] in
            guard let self else { return }
            await Task.yield()
            guard captureTaskCoordinator.generation == captureGeneration else { return }
            defer {
                if !shutter.released, captureTaskCoordinator.finish(if: captureGeneration) {
                    captureOrientationState = nil
                    isBusy = false
                    countdown = nil
                    updateVideoRotation()
                    syncPhotoBakesEffects()
                }
            }
            /// This shot is still current, or its shutter was already released (so it owns its result).
            @MainActor func ownsResult() -> Bool { shutter.released || captureTaskCoordinator.generation == captureGeneration }
            do {
                await applyVideoRotation(
                    for: orientationState,
                    physicalOrientation: physicalOrientation
                )
                try Task.checkCancellation()
                var request = captureSettings
                let selectedPhotoLUT = colorEffectSnapshot.item
                let shouldSaveFinalPhoto = request.saveToPhotos
                let originalPublicationIntent = colorEffectSnapshot.originalPublicationIntent(
                    hasProcessing: regionalLUTSnapshot?.hasEffect == true || lightEffectSnapshot != nil,
                    storagePolicy: request.outputStoragePolicy)
                let defersPhotoEffects = shouldSaveFinalPhoto && request.photoCodec != .raw
                    && (originalPublicationIntent != nil || softwareApertureFNumber != nil || portraitRenderingRequired)
                // TFIX1026A: Apple's deferred delivery returns a proxy that Photos
                // later swaps for the system's own render, so a capture that bakes
                // a LUT, a regional LUT, a software aperture, portrait lighting, an
                // aspect crop or horizon levelling must not use it. Set before the
                // capture, because the plan is applied when the session is
                // (re)configured inside it.
                let bakesEffects = photoBakesEffects(
                    lut: selectedPhotoLUT,
                    hasProcessing: regionalLUTSnapshot?.hasEffect == true || lightEffectSnapshot != nil,
                    softwareApertureFNumber: softwareApertureFNumber,
                    portraitRenderingRequired: portraitRenderingRequired,
                    settings: request
                )
                // LUTFST1011: persist the source locally; only the graded final is
                // published for new LUT captures. Legacy queue jobs keep their policy.
                if defersPhotoEffects { request.saveToPhotos = false }
                if request.timerDuration > 0 {
                    for remaining in stride(from: Int(request.timerDuration), through: 1, by: -1) {
                        try Task.checkCancellation()
                        countdown = remaining
                        try await Task.sleep(for: .seconds(1))
                    }
                    request.timerDuration = 0
                }
                let metadataSnapshot = captureMetadataSnapshot(
                    mediaFields: ["captureType": "photo"]
                )
                // STAMP1101: the English place name for the stamp; a cached name nearby, else none.
                await captureService.setPhotoStampPlace(request.photoStampPlace
                    ? metadataSnapshot.photoLibraryLocation.flatMap { PhotoStampPlaceNames.shared.name(near: $0) }
                    : nil)
                let nativeResult = try await captureService.capturePhoto(
                    settings: request,
                    metadataSnapshot: metadataSnapshot,
                    horizonRollRadians: horizonPhotoRoll,
                    defersPortraitEffects: defersPhotoEffects && request.mode == .portrait,
                    // PHSAVE1025: the shutter waits for the durable staging write
                    // only. The Photos transaction is committed below, after
                    // `isBusy` clears, so the next shot is not blocked by it.
                    deferPhotoSave: true,
                    bakesEffects: bakesEffects,
                    onShutterReleased: { [weak self] in
                        Task { @MainActor in
                            guard let self, !shutter.released,
                                  self.captureTaskCoordinator.finish(if: captureGeneration) else { return }
                            shutter.released = true
                            self.captureOrientationState = nil
                            self.isBusy = false
                            self.countdown = nil
                            self.updateVideoRotation()
                            // PHOTO48FIRST1126: an effect changed during this shot is applied once it is delivered.
                            self.syncPhotoBakesEffects()
                            CameraDiagnostics.shared.record("photo_shutter_released_at_exposure", fields: [
                                "milliseconds": String(Int((ProcessInfo.processInfo.systemUptime - shutterStartedAt) * 1_000))])
                        }
                    }
                )
                var result = nativeResult
                // TFIX1026A: a proxy can never carry app-baked pixels — Photos
                // replaces it with the system's own render. The session switch is
                // supposed to make this impossible; if it still happens the switch
                // did not take, so leave a trail instead of publishing an ungraded
                // photo with no explanation.
                if bakesEffects, nativeResult.metadata["resourceType"] == "photoProxy" {
                    CameraDiagnostics.shared.record("photo_deferred_proxy_despite_baked_effects", fields: [
                        "mode": request.mode.rawValue,
                        "codec": request.photoCodec.rawValue,
                        "photo_pixels": String(request.photoResolution.pixelCount),
                        "has_lut": String(selectedPhotoLUT != nil),
                        "regional_lut": String(regionalLUTSnapshot?.hasEffect == true),
                        "software_aperture": String(softwareApertureFNumber != nil),
                        "portrait_rendering": String(portraitRenderingRequired),
                        "aspect_ratio": request.aspectRatio.rawValue,
                        "horizon_lock": String(request.horizonLockMode.isEnabled)
                    ])
                }
                if defersPhotoEffects {
                    // APRALL2801: route through deferred processing whenever a LUT
                    // OR software depth-of-field is requested. With no LUT the
                    // cube is identity, so only the background blur is applied.
                    let lutCube = selectedPhotoLUT?.cube ?? LUTCatalog.identity3D(size: 17)
                    let takeID: String
                    do {
                        takeID = try await DeferredPhotoProcessing.shared.enqueueSinglePhoto(
                            nativeResult: nativeResult,
                            lutCube: lutCube,
                            intensity: colorEffectSnapshot.intensity,
                            codec: request.photoCodec,
                            backgroundOnly: regionalLUTSnapshot != nil,
                            // SENSLUT1101: keep the shutter's sensor fields in the final file's metadata too.
                            // STAMPBG1101: the stamp goes with the job and is drawn before the look.
                            metadataSnapshot: metadataSnapshot.addingMediaFields(
                                nativeResult.metadata.filter { $0.key.hasPrefix("sensor") || $0.key.hasPrefix("stamp") }),
                            regionalLUT: regionalLUTSnapshot,
                            storagePolicy: originalPublicationIntent == false ? .processedOnly : request.outputStoragePolicy,
                            publishOriginalToPhotos: originalPublicationIntent,
                            softwareApertureFNumber: softwareApertureFNumber,
                            portraitEffects: portraitEffects,
                            portraitLightingEffect: portraitEffects != nil ? captureSettings.portraitLightingEffect : nil,
                            portraitLightingIntensity: portraitEffects != nil ? Double(captureSettings.portraitLightingIntensity) : nil,
                            lightEffect: lightEffectSnapshot   // GLOW1114
                        )
                    } catch {
                        CameraDiagnostics.shared.record(error: error, event: "photo_enqueue_failed")
                        // PHOTOLOSS1118: the shot was taken without saving (the job was to publish it); with
                        // no job its pixels live only here, so the native still goes to Photos.
                        recentResult = await rescueUnqueuedPhoto(nativeResult, metadataSnapshot: metadataSnapshot,
                                                                 saveToPhotos: shouldSaveFinalPhoto)
                        throw error
                    }
                    CaptureIdleScheduler.schedule()
                    result = CaptureResult(
                        kind: nativeResult.kind,
                        mode: nativeResult.mode, capturedAt: nativeResult.capturedAt,
                        metadata: nativeResult.metadata.merging([
                            "processingState": "processing_lut",
                            "processingJobID": takeID,
                            "nativeOriginalPreserved": "true"
                        ]) { _, new in new }
                    )
                } else if let data = nativeResult.data,
                   request.photoCodec != .raw,
                   let item = selectedPhotoLUT {
                    let intensity = colorEffectSnapshot.intensity
                    let output = try await Task.detached(priority: .userInitiated) {
                        if regionalLUTSnapshot != nil {
                            let pixelFormat = nativeResult.metadata["depthDataPixelFormat"].flatMap(UInt32.init)
                            let disparityFormats: Set<OSType> = [
                                kCVPixelFormatType_DisparityFloat16, kCVPixelFormatType_DisparityFloat32
                            ]
                            return try CinematicBackgroundLUTRenderer.apply(
                                item, intensity: intensity, to: data,
                                depthData: nativeResult.photoPayload?.depthData,
                                depthIsDisparity: pixelFormat.map(disparityFormats.contains) ?? false,
                                portraitEffectsMatte: nativeResult.photoPayload?.portraitEffectsMatte,
                                codec: request.photoCodec, regionalLUT: regionalLUTSnapshot
                            )
                        }
                        // STAMPBG1101: this inline path has no later step, so the stamp is drawn here.
                        let source = CameraFilmStampEncoder.stamped(data, fields: nativeResult.metadata) ?? data
                        return (
                            data: try CameraLUTRenderer.apply(
                                item, intensity: intensity, to: source, codec: request.photoCodec
                            ),
                            maskSource: "full_frame"
                        )
                    }.value
                    result = try await captureService.saveProcessedPhoto(
                        output.data, mode: request.mode,
                        metadata: nativeResult.metadata.merging([
                            "lutIdentifier": regionalLUTSnapshot?.metadataIdentifier ?? item.id,
                            "lutIntensity": String(intensity),
                            "lutScope": regionalLUTSnapshot != nil ? "regions" : "full_frame",
                            "backgroundMaskSource": output.maskSource,
                            "nativeOriginalPreserved": "false",
                            "pipeline": "shotguide_lut_final"
                        ]) { _, new in new },
                        photoPayload: nativeResult.photoPayload,
                        saveToPhotos: false, codec: request.photoCodec,
                        metadataSnapshot: metadataSnapshot
                    )
                }
                guard ownsResult() else { return }
                if !shutter.released {
                    captureOrientationState = nil
                    updateVideoRotation()
                }
                recentResult = result
                if let takeID = result.metadata["processingJobID"] {
                    schedulePriorityPhotoProcessing(takeID: takeID)
                }
                presentPortraitDepthReview(
                    nativeResult: nativeResult, settings: captureSettings,
                    codec: request.photoCodec, metadataSnapshot: metadataSnapshot
                )
                if let data = result.data {
                    // PHSAVE1025: decode a thumbnail, not the full frame.
                    // `UIImage(data:)` deferred a full-resolution decode to the
                    // first draw, so the thumbnail appeared late on large stills
                    // even though the assignment itself was instant.
                    recentThumbnail = makeCaptureThumbnail(data)
                }
                scheduleSensorRAWReview(for: result, codec: request.photoCodec)
                // PHSAVE1025: start the commit before publishing the readback so
                // `pendingPhotoSaves` already reflects this capture.
                if let handle = result.pendingSave {
                    commitPhotoSaveInBackground(handle, stampFields: nativeResult.metadata.filter { $0.key.hasPrefix("stamp") })
                }
                updateCaptureReliabilityReadback(for: result)
                if result.pendingSave == nil {
                    photoLibrarySync.refresh()
                    if result.savedToPhotos { publishDiagnosticsStatus("Photo saved") }
                }
                recordQualitySampleIfEnabled()
                notePhotoIntervalOutcome(saved: true)
                // PHSAVE1025: `saved` is the decisive field. When it is true the
                // Photos commit ran *inside* the shutter window; when it is
                // false the asset was staged only and committed later.
                CameraDiagnostics.shared.record("photo_shutter_to_shutter_free", fields: [
                    "milliseconds": String((ProcessInfo.processInfo.systemUptime - shutterStartedAt) * 1_000),
                    // SHUTFREE1101: when true the shutter was free at the exposure and this is the
                    // time to the finished, staged photo instead.
                    "released_at_exposure": String(shutter.released),
                    "mode": request.mode.rawValue,
                    "codec": request.photoCodec.rawValue,
                    "deferred_effects": String(defersPhotoEffects),
                    "saved": String(result.savedToPhotos),
                    "thermal_state": String(describing: ProcessInfo.processInfo.thermalState)
                ])
                var usagePhoto = ProductUsage.takeAttributes(settings)   // PHG1208A01
                usagePhoto["mode"] = request.mode.rawValue
                usagePhoto["codec"] = request.photoCodec.rawValue
                ProductUsage.feature("photo", "capture", usagePhoto)
            } catch is CancellationError {
                return
            } catch let reset as PhotoCaptureMediaServicesResetError {
                // AUDIT1113 (D4): the camera graph recovers on its own (runtime-error observer), so this
                // is a notice, not an alert. A shot that was never exposed is taken once more.
                let action = MediaServicesResetPolicy.photoFailureAction(
                    isMediaServicesReset: true, wasExposed: reset.wasExposed, isRetry: isMediaServicesResetRetry)
                CameraDiagnostics.shared.record("photo_media_services_reset", fields: [
                    "audit": "AUDIT1113", "was_exposed": String(reset.wasExposed),
                    "is_retry": String(isMediaServicesResetRetry), "action": "\(action)",
                    "mode": captureSettings.mode.rawValue
                ])
                setCaptureReliabilityFailure(for: captureSettings.mode)
                if action == .retryAfterRecovery {
                    publishDiagnosticsStatus("The camera restarted. Taking the photo again.")
                    retryPhotoAfterMediaServicesReset()
                } else {
                    publishDiagnosticsStatus("The camera restarted. The photo was not saved.")
                    notePhotoIntervalOutcome(saved: false)
                    ProductUsage.feature("photo", "capture", result: .fail, ProductUsage.takeAttributes(captureSettings))
                }
            } catch {
                guard ownsResult() else { return }
                setCaptureReliabilityFailure(for: settings.mode)
                publishError(error)
                notePhotoIntervalOutcome(saved: false)
                ProductUsage.feature("photo", "capture", result: .fail, ProductUsage.takeAttributes(settings))
            }
        })
    }

    /// AUDIT1113 (D4): waits (bounded) for `recoverCameraGraph(source: "media_services_reset")` to bring
    /// the graph back, then takes the shot once more. Gives up quietly if the camera is not ready
    /// in time or the user changed mode; the notice already said the shot is being retaken.
    private func retryPhotoAfterMediaServicesReset() {
        let mode = settings.mode
        Task { @MainActor [weak self] in
            let deadline = ContinuousClock.now.advanced(by: .seconds(8))
            // Let the runtime-error observer start the recovery first.
            try? await Task.sleep(for: .milliseconds(300))
            while let self, ContinuousClock.now < deadline {
                if self.accessState == .ready, self.hasActiveCaptureSession, !self.isGraphRecoveryInProgress,
                   !self.isModeTransitioning, !self.isBusy {
                    guard self.settings.mode == mode else { break }
                    CameraDiagnostics.shared.record("photo_media_services_reset_retry", fields: [
                        "audit": "AUDIT1113", "mode": mode.rawValue
                    ])
                    self.capturePhoto(isMediaServicesResetRetry: true)
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            CameraDiagnostics.shared.record("photo_media_services_reset_retry_skipped", fields: [
                "audit": "AUDIT1113", "mode": mode.rawValue,
                "reason": self?.settings.mode == mode ? "camera_not_ready_in_8s" : "mode_changed"
            ])
            self?.publishDiagnosticsStatus("The camera restarted. The photo was not saved.")
        }
    }

    /// AUDIT1113: the status-pill text for a Multi Photo take saved without some lenses.
    nonisolated static func multiPhotoMissingLensNotice(_ missing: [MultiCameraRole]) -> String {
        let names = missing.map { role -> String in
            switch role {
            case .backUltraWide: "Ultra Wide"
            case .backWide: "Wide"
            case .backTelephoto: "Telephoto"
            default: role.rawValue
            }
        }
        return "Saved without the \(names.joined(separator: " and ")) photo."
    }

    /// PHSAVE1025: downsample instead of handing the full-resolution payload to
    /// `UIImage`. ProRAW and other formats that cannot produce a thumbnail fall
    /// back to the previous behaviour rather than losing the thumbnail entirely.
    func makeCaptureThumbnail(_ data: Data, maximumPixelSize: Int = 320) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return UIImage(data: data)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: image)
    }

    /// PHSAVE1025: commit the staged payload after the shutter is released.
    ///
    /// The importer serializes concurrent commits, so a burst leaves several of
    /// these in flight without touching the capture session. Failure is a
    /// delayed save, not a lost photo: the payload and its journal are on disk
    /// and `resumeAuthorizedPhotoLibraryRecovery` picks them up on activation.
    private func commitPhotoSaveInBackground(_ handle: PhotoSaveHandle, stampFields: [String: String] = [:]) {
        pendingPhotoSaveCount += 1
        Task { [weak self] in
            guard let self else { return }
            defer { pendingPhotoSaveCount = max(0, pendingPhotoSaveCount - 1) }
            // STAMPBG1101: the shutter is already free; draw the stamp, then commit.
            if CameraFilmStampEncoder.hasStamp(stampFields) {
                await captureService.stampStagedPhoto(handle, fields: stampFields)
            }
            do {
                let identifier = try await captureService.commitPhotoSave(handle)
                guard !Task.isCancelled else { return }
                lastPhotoSaveFailed = false
                markPhotoSaveCompleted(identifier: identifier, handle: handle)
                publishDiagnosticsStatus("Photo saved")
            } catch is CancellationError {
                return
            } catch {
                CameraDiagnostics.shared.record(
                    error: error, event: "photo_save_commit_failed",
                    fields: ["id": handle.id, "retry": "1"]
                )
                // One bounded retry: a transient Photos error must not leave the
                // user with an asset that only appears on the next app launch.
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                if let identifier = try? await captureService.commitPhotoSave(handle) {
                    lastPhotoSaveFailed = false
                    markPhotoSaveCompleted(identifier: identifier, handle: handle)
                } else {
                    lastPhotoSaveFailed = true
                    publishDiagnosticsStatus("Photo could not be saved. It will retry.")
                    CameraDiagnostics.shared.record(
                        error: error, event: "photo_save_commit_failed",
                        fields: ["id": handle.id, "retry": "exhausted"]
                    )
                }
            }
        }
    }

    /// The asset is now in Photos. `savedToPhotos=true` is published only here,
    /// so probes that wait for it still measure "shutter → asset confirmed".
    private func markPhotoSaveCompleted(identifier: String, handle: PhotoSaveHandle) {
        guard var result = recentResult, result.pendingSave == handle else {
            photoLibrarySync.refresh()
            return
        }
        var metadata = result.metadata
        metadata["photoLibraryIdentifier"] = identifier
        result = CaptureResult(
            kind: result.kind,
            data: result.data,
            fileURL: result.fileURL,
            pairedVideoURL: result.pairedVideoURL,
            mode: result.mode,
            capturedAt: result.capturedAt,
            metadata: metadata,
            photoPayload: result.photoPayload,
            savedToPhotos: true,
            pendingSave: nil
        )
        recentResult = result
        if isBusy {
            pendingReadbackRefresh = true
        } else {
            updateCaptureReliabilityReadback(for: result)
        }
        photoLibrarySync.refresh()
        CameraDiagnostics.shared.record("photo_save_committed", fields: [
            "id": handle.id, "asset_identifier": identifier,
            "pending_saves": String(pendingPhotoSaveCount)
        ])
    }

    func dismissSensorRAWReview() {
        sensorRAWReviewTask?.cancel()
        sensorRAWReviewTask = nil
        sensorRAWReview = nil
    }

    private func scheduleSensorRAWReview(for result: CaptureResult, codec: CapturePhotoCodec) {
        guard SensorRAWReviewRenderer.shouldRender(codec: codec, metadata: result.metadata),
              let data = result.data else { return }
        #if SHOTGUIDE_RECORDING_ACCEPTANCE
        // NIGHT1123: like the Portrait depth review, this cover stops the camera on appear and so cancels
        // the unattended probe (iPhone 18 Pro Max, RAW x5 failed with CancellationError after one shot).
        if LaunchArguments.has(.uiTestRecordingRepeat) { return }
        #endif
        sensorRAWReviewTask = Task { [weak self] in
            let rendered = await Task.detached(priority: .userInitiated) {
                SensorRAWReviewRenderer.render(data)
            }.value
            guard !Task.isCancelled,
                  let rendered,
                  let image = UIImage(data: rendered.imageData),
                  let self else {
                CameraDiagnostics.shared.record("sensor_raw_review_failed", fields: [
                    "capture_format": "apple_proraw_dng"
                ])
                return
            }
            sensorRAWReview = SensorRAWReview(
                image: image,
                nativeWidth: rendered.nativeWidth,
                nativeHeight: rendered.nativeHeight,
                capturedAt: result.capturedAt
            )
            CameraDiagnostics.shared.record("sensor_raw_review_ready", fields: [
                "capture_format": "apple_proraw_dng",
                "native_dimensions": "\(rendered.nativeWidth)x\(rendered.nativeHeight)",
                "rendering": "core_image_raw_review"
            ])
        }
    }

    private func captureMultiPhoto() {
        guard accessState == .ready, !isBusy, !isModeTransitioning else { return }
        // PAIDQA1120: the preview restore after a take holds the service's single operation token
        // for about a second. A press inside it failed with an error alert; it is ignored instead.
        guard multiPhotoPreviewRestoresInFlight == 0 else {
            CameraDiagnostics.shared.record("multi_photo_capture_ignored", fields: [
                "reason": "preview_restore_in_flight"
            ])
            return
        }
        let captureRoles = multiPhotoCaptureRoles
        let preferredRole = preferredMultiPhotoCaptureRole.flatMap { captureRoles.contains($0) ? $0 : nil }
        let selectedPlan = multiPhotoCaptureService.plan(for: captureRoles, preferredCaptureRole: preferredRole)
        let maximumPhotoPixelCount = multiPhotoMaximumPhotoPixelCount
        guard !captureRoles.isEmpty,
              selectedPlan.kind != .unavailable,
              hasActiveCaptureSession else {
            publishError(CaptureError.unsupported(
                selectedPlan.reason ?? "The selected camera capture combination could not be configured."
            ))
            return
        }

        invalidateCaptureTask()
        let colorEffectSnapshot = currentLUTSelectionSnapshot(
            allowsCreativeEffect: settings.photoCodec != .raw
        )
        let colorEffectLibrary = LUTLibrary(availableLUTs.map(\.cube))
        // GLOW1114: drawn on every lens's still and once on the Merge.
        let lightEffectSnapshot = activePhotoLightEffect(codec: settings.photoCodec)
        let shouldSaveToPhotos = settings.saveToPhotos && !skipsPhotoSaveForUITesting
        refreshMultiPhotoSupportedResolutions()
        // DEVCAL1113: the lens values of this moment, shared by the preview and the merge request.
        refreshMultiPhotoDeviceLens(forCapture: true)
        let compositionRequest = multiPhotoCompositionRequest
        let generation = lifecycleGeneration
        let captureGeneration = captureTaskCoordinator.generation
        updateVideoRotation()
        let orientationState = cameraOrientationState
        let physicalOrientation = appliedPhysicalDeviceOrientation
        captureOrientationState = orientationState
        multiPhotoCaptureReadbackValue = "state=busy;selected="
            + captureRoles.map(\.rawValue).joined(separator: ",")
        multiPhotoHorizonAngleReadbackValue = "state=pending"
        CameraDiagnostics.shared.record("multi_photo_orientation_snapshot", fields: [
            "interface_orientation": orientationState.interfaceOrientation.rawValue,
            "rotation_angle": String(orientationState.videoRotationAngle),
            "epoch": String(orientationState.epoch)
        ])
        captureTaskCoordinator.install(Task { [weak self] in
            guard let self else { return }
            guard captureTaskCoordinator.generation == captureGeneration else { return }
            isBusy = true
            countdown = nil
            multiPhotoProgress = MultiPhotoWorkProgress(
                stage: .capturing,
                completed: 0,
                total: captureRoles.count
            )
            do {
                await applyVideoRotation(
                    for: orientationState,
                    physicalOrientation: physicalOrientation
                )
                try Task.checkCancellation()
                if settings.timerDuration > 0 {
                    for remaining in stride(from: Int(settings.timerDuration), through: 1, by: -1) {
                        try Task.checkCancellation()
                        countdown = remaining
                        try await Task.sleep(for: .seconds(1))
                    }
                }

                try validateMultiPhotoCapture(generation: generation)
                let metadataSnapshot = captureMetadataSnapshot(
                    mediaFields: ["captureType": "multiPhoto"]
                )
                let lutConfiguration = MultiPhotoLUTConfiguration(
                    identifier: colorEffectSnapshot.usesCreativeEffect
                        ? colorEffectSnapshot.identifier
                        : nil,
                    intensity: colorEffectSnapshot.usesCreativeEffect
                        ? colorEffectSnapshot.intensity
                        : 0
                )
                let originalPublicationIntent = colorEffectSnapshot.originalPublicationIntent(
                    hasProcessing: lightEffectSnapshot != nil, storagePolicy: settings.outputStoragePolicy)
                let outputFormat: MultiPhotoOutputFormat = settings.photoCodec == .jpeg ? .jpeg : .heif
                await applyMultiPhotoResolutionOverrides()
                // Horizon Lock in multi-photo: level every sensor's image by the
                // roll at shutter time (skip RAW, same as the single path).
                let multiPhotoHorizonRoll: Double? = (settings.horizonLockMode.isEnabled
                    && settings.photoCodec != .raw)
                    ? levelMonitor.gravityRollRadians
                    : nil
                let motionSampleAvailable = levelMonitor.hasDeviceMotionSample
                let gravity = motionSampleAvailable ? levelMonitor.levelGravity : nil
                let gravityProjection = gravity.map {
                    sqrt($0.x * $0.x + $0.y * $0.y)
                }
                let horizonAngleReason: String
                if !settings.horizonLockMode.isEnabled {
                    horizonAngleReason = "off"
                } else if settings.photoCodec == .raw {
                    horizonAngleReason = "rawPreserved"
                } else if !levelMonitor.isAvailable {
                    horizonAngleReason = "motionUnavailable"
                } else if !motionSampleAvailable {
                    horizonAngleReason = "awaitingMotionSample"
                } else if (gravityProjection ?? 0) < 0.25 {
                    horizonAngleReason = "nearFlat"
                } else if multiPhotoHorizonRoll == nil {
                    horizonAngleReason = "rollUnavailable"
                } else {
                    horizonAngleReason = "available"
                }
                var horizonAngleFields: [String: String] = [
                    "state": "recorded",
                    "horizon_enabled": String(settings.horizonLockMode.isEnabled),
                    "horizon_mode": settings.horizonLockMode.rawValue,
                    "photo_codec": settings.photoCodec.rawValue,
                    "motion_available": String(levelMonitor.isAvailable),
                    "motion_sample_available": String(motionSampleAvailable),
                    "gravity_x": gravity.map { String($0.x) } ?? "unavailable",
                    "gravity_y": gravity.map { String($0.y) } ?? "unavailable",
                    "gravity_z": gravity.map { String($0.z) } ?? "unavailable",
                    "gravity_xy_projection": gravityProjection.map { String($0) } ?? "unavailable",
                    "shutter_roll_radians": multiPhotoHorizonRoll.map { String($0) } ?? "none",
                    "reason": horizonAngleReason
                ]
                horizonAngleFields["requested_roles"] = captureRoles.map(\.rawValue).joined(separator: ",")
                horizonAngleFields["planned_strategy"] = selectedPlan.strategy?.rawValue ?? "unknown"
                horizonAngleFields["composition"] = compositionRequest == nil ? "off" : "on"
                multiPhotoHorizonAngleReadbackValue = [
                    "state=recorded",
                    "horizonEnabled=\(horizonAngleFields["horizon_enabled"] ?? "false")",
                    "mode=\(settings.horizonLockMode.rawValue)",
                    "photoCodec=\(settings.photoCodec.rawValue)",
                    "motionAvailable=\(horizonAngleFields["motion_available"] ?? "false")",
                    "motionSampleAvailable=\(horizonAngleFields["motion_sample_available"] ?? "false")",
                    "gravityX=\(horizonAngleFields["gravity_x"] ?? "unavailable")",
                    "gravityY=\(horizonAngleFields["gravity_y"] ?? "unavailable")",
                    "gravityZ=\(horizonAngleFields["gravity_z"] ?? "unavailable")",
                    "projection=\(horizonAngleFields["gravity_xy_projection"] ?? "unavailable")",
                    "rollRadians=\(horizonAngleFields["shutter_roll_radians"] ?? "none")",
                    "reason=\(horizonAngleReason)"
                ].joined(separator: ";")
                CameraDiagnostics.shared.record("multi_photo_capture_started", fields: horizonAngleFields)
                // MPTORCH1108: Flash On keeps the rear light on until every lens has been taken.
                let usesCaptureTorch = settings.flashMode == .on
                if usesCaptureTorch {
                    // Arms the light; it is lit once each lens group's session runs (`reapplyCaptureTorch`).
                    await multiPhotoCaptureService.setCaptureTorch(true)
                    CameraDiagnostics.shared.record("multi_photo_torch", fields: ["state": "armed"])
                }
                let staged: MultiPhotoStagedResult
                do {
                    staged = try await multiPhotoCaptureService.captureOriginals(
                        roles: captureRoles,
                        preferredCaptureRole: preferredRole,
                        requestedPhotoDimensions: multiPhotoRequestedPhotoDimensions,
                        maximumPhotoPixelCount: maximumPhotoPixelCount,
                        horizonRollRadians: multiPhotoHorizonRoll,
                        horizonFixedCropRadians: settings.horizonLockMode.isEnabled && settings.photoCodec != .raw
                            ? settings.horizonFixedCropAngle.radians : nil,
                        horizonOutputIsHEIF: settings.photoCodec != .jpeg
                    )
                } catch {
                    if usesCaptureTorch {
                        let failure = await multiPhotoCaptureService.setCaptureTorch(false)
                        CameraDiagnostics.shared.record("multi_photo_torch", fields: ["state": "released", "failure": failure ?? "none"])
                    }
                    throw error
                }
                if usesCaptureTorch {
                    let failure = await multiPhotoCaptureService.setCaptureTorch(false)
                    CameraDiagnostics.shared.record("multi_photo_torch", fields: ["state": "released", "failure": failure ?? "none"])
                }
                // AUDIT1113 (A4): a take that lost a lens is saved with the lenses it has; the pill names
                // the missing one. Only a result outside the request (or with no photo) is rejected.
                switch MultiPhotoProductionResultPolicy.delivery(
                    requestedRoles: captureRoles,
                    capturedRoles: staged.take.assets.map(\.role)
                ) {
                case .complete:
                    break
                case .partial(let missing):
                    CameraDiagnostics.shared.record("multi_photo_saved_without_lens", fields: [
                        "audit": "AUDIT1113",
                        "take_id": staged.take.takeID,
                        "missing_roles": missing.map(\.rawValue).joined(separator: ","),
                        "reasons": staged.take.captureFailures.map { "\($0.role.rawValue): \($0.message)" }
                            .joined(separator: " | "),
                        "merge_requested": String(compositionRequest != nil)
                    ])
                    publishDiagnosticsStatus(Self.multiPhotoMissingLensNotice(missing))
                case .rejected:
                    throw CaptureError.captureFailed("The rear multi-photo capture result does not match the requested camera configuration.")
                }
                CameraDiagnostics.shared.record("multi_photo_originals_staged", fields: [
                    "take_id": staged.take.takeID,
                    "asset_count": String(staged.take.assets.count),
                    "selected_roles": captureRoles.map(\.rawValue).joined(separator: ","),
                    "staged_roles": staged.take.assets.map(\.role.rawValue).joined(separator: ","),
                    "phase_count": String(staged.phaseTimings.count),
                    "bytes": String(staged.dataByAssetID.values.reduce(0) { $0 + $1.count })
                ])

                if shouldSaveToPhotos {
                    let takeID: String
                    do {
                        takeID = try await DeferredPhotoProcessing.shared.enqueue(
                            staged: staged,
                            lutConfiguration: lutConfiguration,
                            lutLibrary: colorEffectLibrary,
                            outputFormat: outputFormat,
                            compositionRequest: compositionRequest,
                            metadataSnapshot: metadataSnapshot,
                            storagePolicy: originalPublicationIntent == false ? .processedOnly : settings.outputStoragePolicy,
                            publishOriginalToPhotos: originalPublicationIntent,
                            lightEffect: lightEffectSnapshot
                        )
                    } catch {
                        CameraDiagnostics.shared.record(error: error, event: "multi_photo_enqueue_failed")
                        _ = try await persistMultiPhotoStaging(
                            staged,
                            lutConfiguration: lutConfiguration,
                            lutLibrary: colorEffectLibrary,
                            outputFormat: outputFormat,
                            // PHOTOLOSS1118: always publish; the storage policy says whether that is the
                            // processed still only (final-only takes used to be never published).
                            saveToPhotos: true,
                            outputStoragePolicy: originalPublicationIntent == false ? .processedOnly : settings.outputStoragePolicy,
                            compositionRequest: compositionRequest,
                            metadataSnapshot: metadataSnapshot
                        )
                        throw error
                    }
                    CaptureIdleScheduler.schedule()
                    var processingMetadata = [
                        "processingJobID": takeID,
                        "processingState": "processing_lut",
                        "takeID": takeID,
                        "assetCount": String(staged.take.assets.count)
                    ]
                    if LaunchArguments.has(.uiTestMultiPhotoReliability) {
                        processingMetadata["photoRoleOrder"] = staged.take.assets
                            .sorted { $0.id < $1.id }
                            .map { $0.role.rawValue }
                            .joined(separator: ",")
                        processingMetadata["horizonRollRadians"] = multiPhotoHorizonRoll.map { String($0) } ?? "unavailable"
                    }
                    recentResult = CaptureResult(
                        kind: .photo, mode: .multiPhoto,
                        capturedAt: metadataSnapshot.capturedAt,
                        metadata: processingMetadata, savedToPhotos: false
                    )
                    multiPhotoCaptureReadbackValue = "state=processing_lut;take_id=" + takeID
                    let processing = schedulePriorityPhotoProcessing(takeID: takeID)
                    guard captureTaskCoordinator.finish(if: captureGeneration) else { return }
                    captureOrientationState = nil
                    updateVideoRotation()
                    try validateMultiPhotoCapture(generation: generation)
                    countdown = nil
                    multiPhotoProgress = nil
                    // MPMEM1123: a 4 GB phone keeps the shutter busy until this take is processed.
                    let holdsShutter = MultiPhotoProductionResultPolicy.holdsShutterUntilProcessed(
                        physicalMemory: ProcessInfo.processInfo.physicalMemory)
                    if !holdsShutter { isBusy = false }
                    photoLibrarySync.refresh()
                    await restoreMultiPhotoPreviewIfNeeded(generation: generation)
                    // RELREVIEW1123: a mode change or backgrounding during the restore already cleared the progress.
                    if holdsShutter, lifecycleGeneration == generation {
                        // RELREVIEW1123: the shutter shows why it waits, and never waits longer than 30 s.
                        multiPhotoProgress = MultiPhotoWorkProgress(
                            stage: .processing, completed: 0, total: staged.take.assets.count)
                        let heldAt = Date()
                        let done = MultiPhotoHoldFlag()
                        Task { await processing.value; done.finished = true }
                        while !done.finished, Date().timeIntervalSince(heldAt) < 30,
                              lifecycleGeneration == generation {
                            try? await Task.sleep(for: .milliseconds(100))
                        }
                        CameraDiagnostics.shared.record("multi_photo_shutter_held_for_processing", fields: [
                            "take_id": takeID,
                            "finished": String(done.finished),
                            "milliseconds": String(Int(Date().timeIntervalSince(heldAt) * 1000))
                        ])
                        if lifecycleGeneration == generation {
                            multiPhotoProgress = nil
                            isBusy = false
                        }
                    }
                    return
                }
                guard captureTaskCoordinator.finish(if: captureGeneration) else { return }
                captureOrientationState = nil
                updateVideoRotation()
                try validateMultiPhotoCapture(generation: generation)
                let outputStoragePolicy = CaptureOutputStoragePolicy.processedOnly
                let processingIdentity = beginMultiPhotoProcessing()
                multiPhotoProcessingTaskIdentity = processingIdentity
                multiPhotoProcessingTask = Task { [weak self] in
                    await self?.finishMultiPhotoProcessing(
                        staged,
                        lutConfiguration: lutConfiguration,
                        lutLibrary: colorEffectLibrary,
                        outputFormat: outputFormat,
                        compositionRequest: compositionRequest,
                        saveToPhotos: shouldSaveToPhotos,
                        outputStoragePolicy: outputStoragePolicy,
                        metadataSnapshot: metadataSnapshot,
                        requestedRoles: captureRoles,
                        processingIdentity: processingIdentity
                    )
                }
                Task { [weak self] in
                    await self?.restoreMultiPhotoPreviewIfNeeded(generation: generation)
                }
            } catch is CancellationError {
                guard captureTaskCoordinator.finish(if: captureGeneration) else { return }
                CameraDiagnostics.shared.record("multi_photo_capture_cancelled")
                multiPhotoCaptureReadbackValue = "state=cancelled"
                countdown = nil
                multiPhotoProgress = nil
                isBusy = false
                captureOrientationState = nil
                updateVideoRotation()
            } catch {
                guard captureTaskCoordinator.finish(if: captureGeneration) else { return }
                CameraDiagnostics.shared.record(error: error, event: "multi_photo_capture_failed")
                multiPhotoCaptureReadbackValue = "state=failed"
                publishError(error)
                countdown = nil
                multiPhotoProgress = nil
                isBusy = false
                captureOrientationState = nil
                updateVideoRotation()
                await restoreMultiPhotoPreviewIfNeeded(generation: generation)
            }
        })
    }
}
