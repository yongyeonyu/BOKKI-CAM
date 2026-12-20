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
    /// REVTOP1027: drops every per-take snapshot captured for a start that did not become a
    /// recording. Shared by the cancelled and failed start paths so the two cannot drift.
    func clearRecordingStartSnapshots() {
        recordingOrientationState = nil
        recordingPhysicalOrientation = nil
        recordingDualAspectRotationSamples.removeAll(keepingCapacity: false)
        recordingDualAspectSourceStartPTS = nil
        recordingDualAspectConfiguration = nil
        recordingDualAspectAppliedConfiguration = nil
        recordingDualPreviewConfiguration = nil
        recordingCompositionSession = nil
        recordingCommonEpoch = nil
        recordingLUTSnapshot = nil
        recordingOutputStoragePolicySnapshot = nil
        recordingRideHUDStyleSnapshot = nil
        recordingRideHUDDerivedOutputSnapshot = nil
        recordingRideTelemetryTimeline = RideTelemetryTimeline()
        isRecordingRideTelemetry = false
        let metrics = rideTelemetryReducer.cancelRecording()
        rideTelemetry = rideTelemetry?.applyingRecordingMetrics(metrics)
        recordingMetadataSnapshot = nil
    }

    func discardStartedRecording(
        usesIndependentDualAspect: Bool,
        usesMultiCam: Bool,
        usesScreenCapture: Bool
    ) async {
        LiveVoiceTap.shared.attach(nil)   // REALTIME1116
        if usesScreenCapture {
            await multiCameraScreenRecording.finishCancelledStart()
            recordingUsesScreenCapture = false
        } else if usesIndependentDualAspect {
            _ = try? await dualAspectLensService.stopRecording()
        } else if usesMultiCam {
            _ = try? await multiCamService.stopRecording()
        } else if let clip = try? await captureService.stopRecording(deferPostProcessing: true) {
            // RELFIX1123: the start was cancelled or failed before it was committed (no take was shown as
            // recording). Left in tmp, the clip (and a Horizon take's second file) was adopted and saved to
            // Photos at the next launch. Deferred post-processing: no slow-motion retime of a discarded clip.
            for url in [clip.fileURL, clip.pairedVideoURL].compactMap({ $0 }) {
                CameraCaptureService.removeFailedRecording(at: url, stage: "start_not_committed")
            }
        }
        recordingWantsPhotoLibrarySave = false
    }

    @discardableResult
    func stopRecording(
        restorePreviewSettings requestedRestore: Bool = false,
        deferPhotoLibrarySave: Bool = false
    ) -> Task<Void, Never> {
        if let recordingFinalizeTask { return recordingFinalizeTask }
        // REMAIN1120 B2: a Quick Take ended by the system (storage, thermal, writer, interruption) calls this
        // without the flag; the 1080p video graph must still give way to the Photo graph.
        let restorePreviewSettings = QuickTakePreviewRestorePolicy.restores(requested: requestedRestore, isQuickTake: isQuickTake)
        let stopRequestedAt = Self.currentHostTimeSeconds
        CameraDiagnostics.shared.record("recording_stop_requested", fields: ["mode": settings.mode.rawValue])
        // RECFAIL1116: Quick Take records Video while the screen stays in Photo; the take is a Video take.
        let recordingMode: CameraMode = isQuickTake ? .video : settings.mode
        let recordingUsesMultiCam = settings.usesMultiCamSession
        let recordingUsesScreenCapture = self.recordingUsesScreenCapture
        let permitsAutomaticDenoiseCopy = SingleCameraVideoSavePolicy.permitsAutomaticDenoiseCopy(
            mode: recordingMode, isSingleSensorCreator: settings.isSingleSensorCreator)
        let multiCamHorizonRequested = recordingUsesMultiCam && settings.horizonLockMode.isEnabled
        recordingEpoch &+= 1
        let commonEpoch = recordingEpoch
        isBusy = true
        setCaptureReliabilityState("finalizing", mode: recordingMode)
        let colorEffectSnapshot = recordingLUTSnapshot ?? currentLUTSelectionSnapshot()
        let regionalLUTSnapshot = recordingRegionalLUTSnapshot
        recordingLUTSnapshot = nil
        let outputStoragePolicySnapshot = recordingOutputStoragePolicySnapshot
            ?? settings.outputStoragePolicy
        recordingOutputStoragePolicySnapshot = nil
        let rideHUDStyleSnapshot = recordingRideHUDStyleSnapshot
        recordingRideHUDStyleSnapshot = nil
        let rideHUDLayoutSnapshot = recordingRideHUDLayoutSnapshot ?? .current()
        recordingRideHUDLayoutSnapshot = nil
        let rideMeasurementSnapshot = recordingRideMeasurementSnapshot ?? .resolved()
        recordingRideMeasurementSnapshot = nil
        let rideHUDDerivedOutputSnapshot = recordingRideHUDDerivedOutputSnapshot
        recordingRideHUDDerivedOutputSnapshot = nil
        if isRecordingRideTelemetry {
            let metrics = rideTelemetryReducer.finishRecording(at: Date())
            rideTelemetry = rideTelemetry?.applyingRecordingMetrics(metrics)
            if !recordingUsesScreenCapture, let rideTelemetry, rideLocation != nil {
                recordingRideTelemetryTimeline.append(.init(
                    hostTimeSeconds: Self.currentHostTimeSeconds, state: rideTelemetry))
            }
        }
        let rideTelemetryTimelineSnapshot = recordingRideTelemetryTimeline
        recordingRideTelemetryTimeline = RideTelemetryTimeline()
        isRecordingRideTelemetry = false
        let dualAspectConfigurationSnapshot = recordingDualAspectConfiguration
        let dualPreviewConfigurationSnapshot = recordingDualPreviewConfiguration
        let compositionSessionSnapshot = recordingCompositionSession
        compositionSessionSnapshot?.finishHUDUpdates()
        recordingCompositionSession = nil
        let dualAspectRotationTimelineSnapshot = recordingDualAspectRotationTimelineSnapshot()
        let captureCommonEpoch = recordingCommonEpoch ?? commonEpoch
        let usesIndependentDualAspect = recordingMode == .dualAspect
            && dualAspectConfigurationSnapshot?.lensConfiguration.usesIndependentLenses == true
        let metadataSnapshot = recordingMetadataSnapshot
        recordingMetadataSnapshot = nil
        dualResourceMonitorTask?.cancel()
        dualResourceMonitorTask = nil
        stopRecordingTimer()
        let recordingDurationAtStop = recordingDuration
        let wantsPhotoLibrarySave = recordingWantsPhotoLibrarySave
        let shouldSaveToPhotos = wantsPhotoLibrarySave && !deferPhotoLibrarySave
        let thermalState = ProcessInfo.processInfo.thermalState
        let sessionGeneration = CaptureGeneration(
            rawValue: UInt64(max(0, lifecycleGeneration))
        )
        let prioritizeDurableSave = deferPhotoLibrarySave || thermalState == .critical
        CameraDiagnostics.shared.record("recording_finalize_priority_selected", fields: [
            "defer_photo_library_save": String(deferPhotoLibrarySave),
            "thermal_state": Self.thermalStateName(thermalState),
            "prioritize_durable_save": String(prioritizeDurableSave)
        ])
        let stopContext = RecordingStopContext(
            stopRequestedAt: stopRequestedAt,
            recordingMode: recordingMode,
            recordingUsesMultiCam: recordingUsesMultiCam,
            recordingUsesScreenCapture: recordingUsesScreenCapture,
            permitsAutomaticDenoiseCopy: permitsAutomaticDenoiseCopy,
            multiCamHorizonRequested: multiCamHorizonRequested,
            commonEpoch: commonEpoch,
            colorEffectSnapshot: colorEffectSnapshot,
            regionalLUTSnapshot: regionalLUTSnapshot,
            outputStoragePolicySnapshot: outputStoragePolicySnapshot,
            rideHUDStyleSnapshot: rideHUDStyleSnapshot,
            rideHUDLayoutSnapshot: rideHUDLayoutSnapshot,
            rideMeasurementSnapshot: rideMeasurementSnapshot,
            rideHUDDerivedOutputSnapshot: rideHUDDerivedOutputSnapshot,
            rideTelemetryTimelineSnapshot: rideTelemetryTimelineSnapshot,
            dualAspectConfigurationSnapshot: dualAspectConfigurationSnapshot,
            dualPreviewConfigurationSnapshot: dualPreviewConfigurationSnapshot,
            compositionSessionSnapshot: compositionSessionSnapshot,
            dualAspectRotationTimelineSnapshot: dualAspectRotationTimelineSnapshot,
            captureCommonEpoch: captureCommonEpoch,
            usesIndependentDualAspect: usesIndependentDualAspect,
            metadataSnapshot: metadataSnapshot,
            recordingDurationAtStop: recordingDurationAtStop,
            wantsPhotoLibrarySave: wantsPhotoLibrarySave,
            shouldSaveToPhotos: shouldSaveToPhotos,
            thermalState: thermalState,
            sessionGeneration: sessionGeneration,
            prioritizeDurableSave: prioritizeDurableSave,
            restorePreviewSettings: restorePreviewSettings,
            deferPhotoLibrarySave: deferPhotoLibrarySave
        )
        let task = Task(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            defer {
                if isLifecycleActive {
                    endRecordingFinalizationBackgroundTask()
                }
            }
            var soakReason = "recording_stopped"
            var soakResult = "pass"
            var soakFields: [String: String] = [
                "mode": settings.mode.rawValue,
                "recording_elapsed_seconds": String(format: "%.1f", recordingDurationAtStop)
            ]
            var stagingFiles = Set<URL>()
            var stagingDirectories = Set<URL>()
            var canDeleteStaging = true
            var backendRecordingStopped = false
            var retryPendingOutputsAfterFinalization = false
            var previewRestoreStarted = false
            var restartPreview = false
            do {
                var result: CaptureResult
                if recordingUsesScreenCapture {
                    // PIPSC1015A: the live screen already contains PIP/HUD/LUT.
                    // Save one system movie; no native sensor take or effect plan.
                    backendRecordingStopped = true
                    canDeleteStaging = false
                    result = try await multiCameraScreenRecording.finish(
                        saveToPhotos: wantsPhotoLibrarySave, metadataSnapshot: metadataSnapshot)
                } else if wantsPhotoLibrarySave {
                    result = try await stopRecordingStageDeferredSave(stopContext, &soakFields, &stagingDirectories, &canDeleteStaging, &backendRecordingStopped)
                } else if recordingMode == .dualAspect, usesIndependentDualAspect {
                    result = try await stopRecordingStageIndependentDualAspect(stopContext, &stagingFiles, &stagingDirectories, &canDeleteStaging, &backendRecordingStopped)
                } else if settings.usesMultiCamSession {
                    result = try await stopRecordingStageMultiCam(stopContext, &soakFields, &stagingFiles, &stagingDirectories, &canDeleteStaging, &backendRecordingStopped, &retryPendingOutputsAfterFinalization)
                } else {
                    result = try await stopRecordingStageSingleCamera(stopContext, &stagingFiles, &stagingDirectories, &canDeleteStaging, &backendRecordingStopped)
                }
                try await stopRecordingStageAirPodsAudio(stopContext, &canDeleteStaging, &result)
                try await stopRecordingStageCleanupStaging(stopContext, &soakFields, &stagingFiles, &stagingDirectories, &canDeleteStaging, &result)
                try await stopRecordingStagePublishResult(stopContext, &result)
                previewRestoreStarted = true
                try await stopRecordingStageRestorePreview(stopContext)
            } catch where previewRestoreStarted {
                // REMAIN1120 A5: the take is already saved and published. Only the preview restore failed, so
                // this is not "recording failed": say the video is saved and bring the Photo graph back.
                CameraDiagnostics.shared.record(error: error, event: "quick_take_preview_restore_failed", fields: [
                    "mode": recordingMode.rawValue, "audit": "REMAIN1120"
                ])
                hasActiveCaptureSession = false
                activeCaptureGraph = .none
                activeCaptureSignature = nil
                preparingCaptureGraph = nil
                if isLifecycleActive { publishDiagnosticsStatus(QuickTakePreviewRestorePolicy.restoreFailedNotice, seconds: 3) }
                soakFields["preview_restore_failed"] = "true"
                restartPreview = true
            } catch {
                await stopRecordingStageHandleFailure(stopContext, error, &soakFields, &stagingFiles, &stagingDirectories, &backendRecordingStopped, &soakReason, &soakResult)
                // REMAIN1120 B2: the take ended on the error path (for example `endedBySystem`) with the video graph still
                // running behind the Photo screen: return to the Photo graph now, not at the next shutter.
                if stopContext.restorePreviewSettings, isLifecycleActive, hasActiveCaptureSession {
                    do { try await stopRecordingStageRestorePreview(stopContext) } catch {
                        CameraDiagnostics.shared.record(error: error, event: "quick_take_preview_restore_failed", fields: [
                            "mode": recordingMode.rawValue, "audit": "REMAIN1120", "path": "after_failure"
                        ])
                        hasActiveCaptureSession = false
                        activeCaptureGraph = .none
                        activeCaptureSignature = nil
                        preparingCaptureGraph = nil
                        restartPreview = true
                    }
                }
            }
            await stopRecordingStageComplete(stopContext, &soakFields, &retryPendingOutputsAfterFinalization, &soakReason, &soakResult)
            if restartPreview {
                if isLifecycleActive, !hasActiveCaptureSession { resumePreview() }
            }
        }
        recordingFinalizeTask = task
        return task
    }

    private func recordingDualAspectRotationTimelineSnapshot() -> DualAspectRecordingRotationTimeline? {
        guard let startPhysicalOrientation = recordingPhysicalOrientation,
              recordingDualAspectConfiguration?.lensConfiguration.sourcePolicy == .sharedSensorCrop else {
            return nil
        }
        return DualAspectRecordingRotationTimeline(
            startPhysicalOrientation: startPhysicalOrientation,
            samples: recordingDualAspectRotationSamples
        )
    }

    func startRecordingTimer() {
        recordingTimer?.invalidate()
        // RECFAIL1116: the single-camera writer reports a mid-take failure; the take stops and saves there.
        Task { [weak self] in
            await self?.captureService.setRecordingWriterFailureObserver { [weak self] message in
                Task { @MainActor [weak self] in self?.stopRecordingAfterWriterFailure(message) }
            }
        }
        var lastStorageCheck = ProcessInfo.processInfo.systemUptime
        recordingTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                // UXOPT03: 틱을 세지 않고 시계를 읽는다. 틱이 유실되어도 표시가 뒤처지지 않는다.
                let now = ProcessInfo.processInfo.systemUptime
                recordingDuration = recordingElapsedClock.elapsed(at: now)
                if now - lastStorageCheck >= RecordingStoragePolicy.checkIntervalSeconds {
                    lastStorageCheck = now
                    stopRecordingIfStorageIsAlmostFull()
                }
            }
        }
    }

    /// STORAGE1114: free space as the take sees it. `-camera.storage.simulatedFreeBytes` (acceptance builds only)
    /// stands in for a full phone.
    func recordingFreeBytes() -> Int64? {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        if let simulated = UserDefaults.standard.object(forKey: "camera.storage.simulatedFreeBytes") {
            // The simulated value shrinks while recording, like a take filling the phone.
            let start = Int64((simulated as? NSNumber)?.int64Value ?? Int64(String(describing: simulated)) ?? 0)
            let perSecond = Int64(UserDefaults.standard.double(forKey: "camera.storage.simulatedBytesPerSecond"))
            return max(1, start - Int64(isRecording ? recordingDuration : 0) * perSecond)
        }
        #endif
        return RecordingStoragePolicy.freeBytes()
    }

    /// RECFAIL1116: the take's writer stopped accepting media. Stop through the normal path with the Photos save
    /// deferred, so the part already written is finished and kept, and say so with the usual alert.
    func stopRecordingAfterWriterFailure(_ message: String) {
        guard isRecording, recordingFinalizeTask == nil else { return }
        CameraDiagnostics.shared.record("recording_stopped_writer_failed", fields: [
            "mode": settings.mode.rawValue, "reason": message,
            "elapsed_seconds": String(format: "%.1f", recordingDuration), "audit": "RECFAIL1116"
        ])
        lastError = "Recording stopped because the video could not be written. The part already recorded is saved."
        _ = stopRecording(deferPhotoLibrarySave: true)
    }

    /// STORAGE1114: stops a running take while there is still room to close and save its file.
    func stopRecordingIfStorageIsAlmostFull() {
        guard isRecording, recordingFinalizeTask == nil else { return }
        let freeBytes = recordingFreeBytes()
        guard RecordingStoragePolicy.decision(freeBytes: freeBytes, isRecording: true) == .stopAndSave else { return }
        CameraDiagnostics.shared.record("recording_stopped_storage_low", fields: [
            "mode": settings.mode.rawValue, "free_bytes": String(freeBytes ?? -1),
            "elapsed_seconds": String(format: "%.1f", recordingDuration), "audit": "STORAGE1114"
        ])
        lastError = RecordingStoragePolicy.stoppedNotice   // an alert with OK (owner decision 11/14)
        _ = stopRecording()
    }

    func startDualResourceMonitor() {
        dualResourceMonitorTask?.cancel()
        let pressureToken = CameraResourcePressureToken(
            lifecycleGeneration: lifecycleGeneration,
            recordingEpoch: recordingEpoch
        )
        dualResourceMonitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self, !Task.isCancelled, isRecording else { return }
                if recordingUsesScreenCapture {
                    // PIPSC1015A: screen recording has no sensor writer budget
                    // to govern, but critical pressure still safely ends it.
                    guard ProcessInfo.processInfo.thermalState == .critical
                            || CameraDiagnostics.currentMemoryPressure == .critical else { continue }
                    stopRecording(deferPhotoLibrarySave: true)
                    return
                }
                let decision = await multiCamService.handleResourcePressure()
                let recorderHealth = await multiCamService.recorderHealth()
                guard !Task.isCancelled,
                      pressureToken.matches(
                          lifecycleGeneration: lifecycleGeneration,
                          recordingEpoch: recordingEpoch
                      ),
                      isRecording else { return }
                // PAIDQA1120: a recorder that never started or lost both sides ends the take now, with
                // the usual "could not be written" alert, instead of running the timer until Stop.
                if !isBusy, let message = recorderHealth?.failureMessage(elapsedSeconds: recordingDuration) {
                    stopRecordingAfterWriterFailure(message)
                    return
                }
                dualHighCostPreviewEnabled = decision.usesHighCostPreview
                let thermalWarning = decision.reasons.contains("thermal_critical")
                guard decision.shouldSafelyFinishRecording, !isBusy else { continue }
                CameraDiagnostics.shared.record(
                    thermalWarning
                        ? "multicam_recording_thermal_warning_finalize_requested"
                        : "multicam_recording_safe_finish_requested",
                    fields: [
                        "tier": decision.tier.rawValue,
                        "reasons": decision.reasons.joined(separator: ","),
                        "thermal_state": Self.thermalStateName(ProcessInfo.processInfo.thermalState),
                        "recording_elapsed_seconds": String(format: "%.1f", recordingDuration)
                    ]
                )
                stopRecording(deferPhotoLibrarySave: thermalWarning)
                return
            }
        }
    }

    /// EDGE1101 (CRITFL1005): single-camera recordings had no periodic critical check, only one
    /// thermal notification that was ignored while `isBusy`. Critical pressure is the one condition
    /// that may end a recording; it finishes the file first and defers the Photos save.
    nonisolated static func shouldSafeStopForCriticalPressure(
        thermalState: ProcessInfo.ThermalState,
        memoryCritical: Bool,
        isRecording: Bool,
        isBusy: Bool
    ) -> Bool {
        isRecording && !isBusy && (thermalState == .critical || memoryCritical)
    }

    func startSingleCameraCriticalPressureGuard() {
        dualResourceMonitorTask?.cancel()
        let pressureToken = CameraResourcePressureToken(
            lifecycleGeneration: lifecycleGeneration,
            recordingEpoch: recordingEpoch
        )
        dualResourceMonitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self, !Task.isCancelled, isRecording,
                      pressureToken.matches(
                          lifecycleGeneration: lifecycleGeneration,
                          recordingEpoch: recordingEpoch
                      ) else { return }
                guard Self.shouldSafeStopForCriticalPressure(
                    thermalState: ProcessInfo.processInfo.thermalState,
                    memoryCritical: CameraDiagnostics.currentMemoryPressure == .critical,
                    isRecording: isRecording,
                    isBusy: isBusy
                ) else { continue }
                CameraDiagnostics.shared.record("single_recording_critical_pressure_finalize_requested", fields: [
                    "thermal_state": Self.thermalStateName(ProcessInfo.processInfo.thermalState),
                    "recording_elapsed_seconds": String(format: "%.1f", recordingDuration)
                ])
                stopRecording(deferPhotoLibrarySave: true)
                return
            }
        }
    }

    func stopRecordingTimer() {
        recordingTimer?.invalidate()
        recordingTimer = nil
    }

    func makeDualCaptureAudioOutputs(
        plan: DualCaptureAudioRenderPlan,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async -> DualCaptureAudioRenderResult {
        let beganAt = ProcessInfo.processInfo.systemUptime
        var companions: [String: UnusedAudioCompanionMovie] = [:]
        var failures: [String: String] = [:]
        let plannedRouteSet = Set(plan.plannedRouteIDs)
        let deliveredRouteSet = Set(plan.deliveredRouteIDs)
        if plannedRouteSet != deliveredRouteSet {
            let missing = plannedRouteSet.subtracting(deliveredRouteSet).sorted()
            let unexpected = deliveredRouteSet.subtracting(plannedRouteSet).sorted()
            failures["routeSet"] = "missing_\(missing.joined(separator: ","))_unexpected_\(unexpected.joined(separator: ","))"
        }
        let expectedUnusedRouteIDs = Set(
            plan.baseManifest.audioStems.filter { $0.role == .unused }.map(\.routeID)
        )
        let suppliedUnusedRouteIDs = Set(plan.unusedRouteSources.map(\.routeID))
        if expectedUnusedRouteIDs != suppliedUnusedRouteIDs {
            failures["unusedSources"] = "expected_\(expectedUnusedRouteIDs.sorted().joined(separator: ","))_actual_\(suppliedUnusedRouteIDs.sorted().joined(separator: ","))"
        }
        let fileLines = [
            Self.photoLibraryOriginalFilename(for: plan.baseManifest.backVideoURL),
            Self.photoLibraryOriginalFilename(for: plan.baseManifest.frontVideoURL)
        ]
        for source in plan.unusedRouteSources {
            let position = plan.baseManifest.audioStems.first { $0.routeID == source.routeID }?.sourcePosition
            let microphoneName: String = switch position {
            case "front": "Front Microphone"
            case "back": "Back Microphone"
            case "bottom": "Bottom Microphone"
            default: "Microphone (\(source.routeID))"
            }
            do {
                companions[source.routeID] = try await audioCompanionMovieProcessor.process(
                    wavURL: source.sourceURL,
                    displayLines: fileLines + [microphoneName],
                    metadataSnapshot: metadataSnapshot?.addingMediaFields([
                        "outputRole": "unusedAudioCompanion",
                        "audioRouteID": source.routeID
                    ])
                )
            } catch {
                failures["unused:\(source.routeID)"] = String(describing: error)
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "unused_audio_companion_failed",
                    fields: ["route_id": source.routeID]
                )
            }
        }
        let finalMixSources = plan.finalMixSources
        var finalMixMovieURL: URL?
        if !plan.deliveredRouteIDs.isEmpty {
            if Set(finalMixSources.map(\.routeID)) != deliveredRouteSet {
                failures["finalMixSources"] = "expected_\(plan.deliveredRouteIDs.joined(separator: ","))_actual_\(finalMixSources.map(\.routeID).joined(separator: ","))"
            }
            if finalMixSources.isEmpty {
                failures["finalMix"] = "actual_audio_source_missing"
            } else {
                do {
                    finalMixMovieURL = try await audioCompanionMovieProcessor.processFinalMix(
                        sources: finalMixSources,
                        outputURL: plan.finalMixMovieURL,
                        metadataSnapshot: metadataSnapshot?.addingMediaFields([
                            "outputRole": "finalMix",
                            "audioRouteIDs": finalMixSources.map(\.routeID).joined(separator: ",")
                        ]),
                        displayLines: fileLines + ["This recording was generated synthetically."]
                    )
                } catch {
                    failures["finalMix"] = String(describing: error)
                    CameraDiagnostics.shared.record(
                        error: error,
                        event: "final_mix_audio_companion_failed",
                        fields: [
                            "route_ids": finalMixSources.map(\.routeID).joined(separator: ",")
                        ]
                    )
                }
            }
        }
        let result = DualCaptureAudioRenderResult(
            unusedCompanionsByRouteID: companions,
            finalMixRouteIDs: finalMixSources.map(\.routeID),
            finalMixMovieURL: finalMixMovieURL,
            failures: failures
        )
        CameraDiagnostics.shared.record("multicam_audio_outputs_completed", fields: [
            "route_count": String(plan.deliveredRouteIDs.count),
            "unused_companion_count": String(result.unusedCompanionsByRouteID.count),
            "final_mix_created": String(result.finalMixMovieURL != nil),
            "failure_count": String(result.failures.count),
            "elapsed_milliseconds": String(
                format: "%.3f",
                max(0, ProcessInfo.processInfo.systemUptime - beganAt) * 1_000
            )
        ])
        return result
    }

    func makeDualCaptureAudioOutputManifest(
        plan: DualCaptureAudioRenderPlan,
        render: DualCaptureAudioRenderResult
    ) -> DualCaptureAudioOutputManifest {
        DualCaptureAudioOutputManifest(
            commonStartSeconds: plan.baseManifest.commonStartSeconds,
            unusedRouteMovieURLs: render.unusedCompanionsByRouteID.mapValues(\.movieURL),
            finalMixRouteIDs: render.finalMixRouteIDs,
            finalMixMovieURL: render.finalMixMovieURL,
            exportedWAVURLs: plan.exportedWAVURLs,
            failures: render.failures
        )
    }

    func writeDualCaptureAudioOutputManifest(
        _ outputManifest: DualCaptureAudioOutputManifest,
        baseManifest: DualCaptureSyncManifest
    ) throws {
        let updatedManifest = baseManifest.includingAudioOutputs(outputManifest)
        try CameraPrivacySanitizer.sanitizedJSONData(updatedManifest).write(
            to: baseManifest.frontVideoURL.deletingLastPathComponent()
                .appendingPathComponent("sync.json"),
            options: .atomic
        )
    }

    func saveMultiPhotoToPhotoLibrary(
        _ result: MultiPhotoMemoryResult,
        existingIdentifiers: [String: String] = [:],
        existingFailures: [String: String] = [:],
        checkpointDirectory: URL? = nil,
        outputStoragePolicy: CaptureOutputStoragePolicy,
        compositionRequested: Bool = false,
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        progress: ((Int, Int) -> Void)? = nil
    ) async -> MultiPhotoLibrarySaveSummary {
        typealias SaveItem = (
            assetID: String,
            data: Data,
            role: MultiCameraRole,
            outputRole: String,
            compositionFOV: String?
        )
        let compositionAsset = result.manifest.compositionAssets?.first
        let compositionItem: SaveItem? = compositionAsset.flatMap { asset in
            guard let data = result.dataByCompositionAssetID[asset.id] else { return nil }
            return (asset.id, data, asset.referenceRole, "processed", asset.targetFOV.rawValue)
        }
        let requiresLUT = result.manifest.lutConfiguration.identifier != nil
        let derivativeByOriginalID = Dictionary(
            grouping: result.manifest.derivedAssets,
            by: \.originalAssetID
        ).compactMapValues { $0.first }
        let items: [SaveItem]
        items = (compositionItem.map { [$0] } ?? []) + result.take.assets.flatMap { asset -> [SaveItem] in
            let derivative: (id: String, data: Data)?
            if let derivedAsset = derivativeByOriginalID[asset.id],
               let data = result.dataByDerivedAssetID[derivedAsset.id] {
                derivative = (id: derivedAsset.id, data: data)
            } else {
                derivative = nil
            }
            var outputs: [SaveItem] = []
            if let derivative {
                outputs.append((
                    derivative.id,
                    derivative.data,
                    asset.role,
                    "processed",
                    nil
                ))
            } else if !requiresLUT,
                      // WIDEBIG1112: the big merge is saved in addition to the role photos.
                      !compositionRequested || compositionAsset?.targetFOV == .wideExtended,
                      let originalData = result.dataByAssetID[asset.id] {
                outputs.append((asset.id, originalData, asset.role, "processed", nil))
            } else if !requiresLUT, compositionRequested, compositionItem == nil,
                      let originalData = result.dataByAssetID[asset.id] {
                outputs.append((asset.id, originalData, asset.role, "processed_fallback", nil))
            }
            return outputs
        }
        let expectedIDs = items.map(\.assetID)
        let missingAssetIDs = result.take.assets.compactMap { asset -> String? in
            if requiresLUT {
                guard let derivative = derivativeByOriginalID[asset.id],
                      result.dataByDerivedAssetID[derivative.id] != nil else { return asset.id }
            } else if result.dataByAssetID[asset.id] == nil {
                return asset.id
            }
            return nil
        }
        guard missingAssetIDs.isEmpty else {
            return MultiPhotoLibrarySaveSummary(
                identifiers: [:],
                failures: Dictionary(uniqueKeysWithValues: missingAssetIDs.map {
                    ($0, "encoded_photo_data_missing")
                }),
                expectedCount: expectedIDs.count
            )
        }
        let status = await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                continuation.resume(returning: status)
            }
        }
        guard status == .authorized || status == .limited else {
            return MultiPhotoLibrarySaveSummary(
                identifiers: [:],
                failures: Dictionary(uniqueKeysWithValues: expectedIDs.map {
                    ($0, "photo_library_permission_denied")
                }),
                expectedCount: expectedIDs.count
            )
        }
        let album: PHAssetCollection
        do {
            album = try await ensureMultiPhotoAlbum()
        } catch {
            return MultiPhotoLibrarySaveSummary(
                identifiers: [:],
                failures: Dictionary(uniqueKeysWithValues: expectedIDs.map {
                    ($0, error.localizedDescription)
                }),
                expectedCount: expectedIDs.count
            )
        }
        var identifiers = existingMultiPhotoIdentifiers(
            in: album,
            expectedIDs: Set(expectedIDs),
            journalIdentifiers: existingIdentifiers,
            capturedAt: metadataSnapshot?.capturedAt
        )
        var failures = existingFailures.filter { expectedIDs.contains($0.key) }
        var pendingItems: [(
            item: SaveItem,
            metadata: CaptureMetadataSnapshot?
        )] = []
        progress?(0, items.count)
        for item in items where identifiers[item.assetID] == nil {
            var mediaFields = [
                "cameraRole": item.role.rawValue,
                "captureType": "multiPhoto",
                "outputRole": item.outputRole,
                "nativeOriginalPreserved": String(item.outputRole == "original")
            ]
            if let compositionFOV = item.compositionFOV {
                mediaFields["compositionFOV"] = compositionFOV
                mediaFields["guideComposited"] = "false"
            }
            let metadata = metadataSnapshot?.addingMediaFields(mediaFields)
            pendingItems.append((
                item: item,
                metadata: metadata
            ))
        }
        var batches = pendingItems.isEmpty ? [] : [pendingItems]
        while let pendingItems = batches.popLast() {
            var pendingIdentifiers: [String: String] = [:]
            var missingPlaceholderIDs: Set<String> = []
            var albumChangeUnavailable = false
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    guard let albumChange = PHAssetCollectionChangeRequest(for: album) else {
                        albumChangeUnavailable = true
                        return
                    }
                    for pending in pendingItems {
                        let request = PHAssetCreationRequest.forAsset()
                        request.creationDate = pending.metadata?.capturedAt ?? Date()
                        request.location = pending.metadata?.photoLibraryLocation
                        let data = autoreleasepool {
                            pending.metadata?.embeddingImageMetadata(
                                in: pending.item.data,
                                codec: .heif
                            ) ?? pending.item.data
                        }
                        let resourceOptions = PHAssetResourceCreationOptions()
                        resourceOptions.originalFilename = self.multiPhotoResourceFilename(
                            assetID: pending.item.assetID,
                            data: data
                        )
                        request.addResource(
                            with: .photo,
                            data: data,
                            options: resourceOptions
                        )
                        guard let placeholder = request.placeholderForCreatedAsset else {
                            missingPlaceholderIDs.insert(pending.item.assetID)
                            continue
                        }
                        pendingIdentifiers[pending.item.assetID] = placeholder.localIdentifier
                        albumChange.addAssets([placeholder] as NSArray)
                    }
                }
                await BokkiCreatorStore.saved(Array(pendingIdentifiers.values))
                for pending in pendingItems {
                    let assetID = pending.item.assetID
                    if let identifier = pendingIdentifiers[assetID] {
                        identifiers[assetID] = identifier
                        failures.removeValue(forKey: assetID)
                    } else if albumChangeUnavailable || missingPlaceholderIDs.contains(assetID) {
                        failures[assetID] = "photo_asset_identifier_missing"
                    }
                }
            } catch {
                if pendingItems.count > 1 {
                    // A bad derivative must not prevent the other originals from saving.
                    batches.append(contentsOf: pendingItems.reversed().map { [$0] })
                } else if let pending = pendingItems.first {
                    failures[pending.item.assetID] = error.localizedDescription
                }
            }
        }
        progress?(items.count, items.count)
        if let checkpointDirectory {
            do {
                try await checkpointMultiPhotoStaging(
                    at: checkpointDirectory,
                    photoLibraryIdentifiers: identifiers,
                    photoLibraryFailures: failures
                )
            } catch {
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "multi_photo_checkpoint_failed"
                )
            }
        }
        for (assetID, localIdentifier) in Array(identifiers) {
            guard PHAsset.fetchAssets(
                withLocalIdentifiers: [localIdentifier],
                options: nil
            ).firstObject != nil else {
                identifiers.removeValue(forKey: assetID)
                failures[assetID] = "photo_library_readback_failed"
                continue
            }
        }
        return MultiPhotoLibrarySaveSummary(
            identifiers: identifiers,
            failures: failures,
            expectedCount: expectedIDs.count
        )
    }

    private func existingMultiPhotoIdentifiers(
        in album: PHAssetCollection,
        expectedIDs: Set<String>,
        journalIdentifiers: [String: String],
        capturedAt: Date?
    ) -> [String: String] {
        var identifiers: [String: String] = [:]
        for (assetID, localIdentifier) in journalIdentifiers where expectedIDs.contains(assetID) {
            let result = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
            if result.firstObject != nil {
                identifiers[assetID] = localIdentifier
            }
        }
        guard identifiers.count < expectedIDs.count else { return identifiers }
        let options = PHFetchOptions()
        if let capturedAt {
            options.predicate = NSPredicate(
                format: "creationDate >= %@ AND creationDate <= %@",
                capturedAt.addingTimeInterval(-1) as NSDate,
                capturedAt.addingTimeInterval(1) as NSDate
            )
        }
        let assets = PHAsset.fetchAssets(in: album, options: options)
        assets.enumerateObjects { asset, _, _ in
            for resource in PHAssetResource.assetResources(for: asset) {
                guard resource.originalFilename.hasPrefix("ShotGuide-") else { continue }
                let stem = URL(fileURLWithPath: resource.originalFilename)
                    .deletingPathExtension()
                    .lastPathComponent
                    .replacingOccurrences(of: "ShotGuide-", with: "")
                if expectedIDs.contains(stem) {
                    identifiers[stem] = asset.localIdentifier
                }
            }
        }
        return identifiers
    }

    nonisolated func multiPhotoResourceFilename(assetID: String, data: Data) -> String {
        let isJPEG = data.count >= 2 && data[data.startIndex] == 0xFF
            && data[data.index(after: data.startIndex)] == 0xD8
        return "ShotGuide-\(assetID).\(isJPEG ? "jpg" : "heic")"
    }

    static func multiPhotoReadbackFailure(
        takeID: String,
        roles: [String],
        photoCount: Int,
        originalCount: Int,
        horizonRoll: String
    ) -> String {
        [
            "state=failed",
            "take_id=\(takeID)",
            "selected=\(roles.joined(separator: ","))",
            "staged=\(roles.joined(separator: ","))",
            "saved=",
            "savedCount=0",
            "photos=\(photoCount)",
            "expectedPhotos=\(roles.count)",
            "originalPhotos=\(originalCount)",
            "photoAssets=",
            "artifactPath=unavailable",
            "artifactManifest=unavailable",
            "horizonRollRadians=\(horizonRoll)",
            "failures=1"
        ].joined(separator: ";")
    }

    static func validateMultiPhotoAssetReadback(
        _ value: String,
        expectedRoles: [String]
    ) throws {
        let entries = value.split(separator: ",").map(String.init)
        guard entries.count == expectedRoles.count else {
            throw CaptureError.saveFailed("Photos did not return every captured MultiPhoto role.")
        }
        for role in expectedRoles {
            guard let entry = entries.first(where: { $0.hasPrefix(role + ":") }),
                  !entry.contains(":missing"),
                  let dimensions = entry.split(separator: ":").dropFirst().first?.split(separator: "x"),
                  dimensions.count == 2,
                  let width = Int(dimensions[0]), width > 0,
                  let height = Int(dimensions[1]), height > 0,
                  let bytesField = entry.split(separator: ":").first(where: { $0.hasPrefix("bytes=") }),
                  let bytes = Int(bytesField.dropFirst("bytes=".count)), bytes > 0 else {
                throw CaptureError.saveFailed("Photos returned an incomplete pixel or image-data readback for \(role).")
            }
        }
    }

    func exportMultiPhotoPhotoResources(
        takeID: String,
        originalIdentifiers: [String: String],
        correctedIdentifiers: [String: String]
    ) async throws -> String {
        guard Set(originalIdentifiers.keys) == Set(correctedIdentifiers.keys),
              !originalIdentifiers.isEmpty,
              Set(originalIdentifiers.values).count == originalIdentifiers.count,
              Set(correctedIdentifiers.values).count == correctedIdentifiers.count else {
            throw CaptureError.saveFailed("The current MultiPhoto take is missing original or corrected Photos identifiers.")
        }
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let relativeDirectory = "MPHZN27001/\(takeID)"
        let outputDirectory = documents.appendingPathComponent(relativeDirectory, isDirectory: true)
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        var resourceRows: [[String: String]] = []

        for role in originalIdentifiers.keys.sorted() {
            for (kind, name, identifier) in [
                ("original", "\(role)-original", originalIdentifiers[role]),
                ("result", "\(role)-result", correctedIdentifiers[role])
            ] {
                guard let identifier,
                      let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject,
                      let resource = PHAssetResource.assetResources(for: asset).first(where: { $0.type == .photo }) else {
                    throw CaptureError.saveFailed("Photos is missing the \(name) resource for this take.")
                }
                let ext = URL(fileURLWithPath: resource.originalFilename).pathExtension
                guard !ext.isEmpty else {
                    throw CaptureError.saveFailed("Photos returned a resource without a file extension for \(name).")
                }
                let destination = outputDirectory.appendingPathComponent("\(name).\(ext)")
                let options = PHAssetResourceRequestOptions()
                options.isNetworkAccessAllowed = false
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    PHAssetResourceManager.default().writeData(
                        for: resource,
                        toFile: destination,
                        options: options
                    ) { error in
                        if let error { continuation.resume(throwing: error) }
                        else { continuation.resume() }
                    }
                }
                let attributes = try FileManager.default.attributesOfItem(atPath: destination.path)
                guard let byteCount = attributes[.size] as? NSNumber, byteCount.intValue > 0 else {
                    throw CaptureError.saveFailed("Photos exported an empty resource for \(name).")
                }
                resourceRows.append([
                    "role": role,
                    "kind": kind,
                    "separateDerivative": String(kind == "result"
                        && identifier != originalIdentifiers[role]),
                    "photoLibraryIdentifier": identifier,
                    "file": destination.lastPathComponent,
                    "photosOriginalFilename": resource.originalFilename,
                    "pixelWidth": String(asset.pixelWidth),
                    "pixelHeight": String(asset.pixelHeight),
                    "bytes": String(byteCount.intValue)
                ])
            }
        }
        let manifest: [String: Any] = [
            "schema_version": 1,
            "take_id": takeID,
            "resource_count": resourceRows.count,
            "resources": resourceRows
        ]
        guard resourceRows.count == originalIdentifiers.count * 2 else {
            throw CaptureError.saveFailed("Photos resource export was incomplete for this take.")
        }
        let manifestData = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        try manifestData.write(to: outputDirectory.appendingPathComponent("manifest.json"), options: .atomic)
        return relativeDirectory
    }

    func readMultiPhotoPhotoLibraryAssets(
        identifiers: [String: String],
        rolesByAssetID: [String: String]
    ) async -> String {
        guard !identifiers.isEmpty else { return "" }
        var entries: [String] = []
        for (assetID, localIdentifier) in identifiers.sorted(by: { $0.key < $1.key }) {
            let role = rolesByAssetID[assetID] ?? assetID
            guard let asset = PHAsset.fetchAssets(
                withLocalIdentifiers: [localIdentifier],
                options: nil
            ).firstObject else {
                entries.append("\(role):missing")
                continue
            }
            let imageReadback = await requestMultiPhotoAssetImageReadback(for: asset)
            entries.append([
                role,
                "\(asset.pixelWidth)x\(asset.pixelHeight)",
                "orientation=\(imageReadback.orientation)",
                "bytes=\(imageReadback.bytes)"
            ].joined(separator: ":"))
        }
        return entries.joined(separator: ",")
    }

    private func requestMultiPhotoAssetImageReadback(
        for asset: PHAsset
    ) async -> (orientation: UInt32, bytes: Int) {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.version = .current
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = false
            PHImageManager.default().requestImageDataAndOrientation(
                for: asset,
                options: options
            ) { data, _, orientation, _ in
                continuation.resume(returning: (
                    orientation: orientation.rawValue,
                    bytes: data?.count ?? 0
                ))
            }
        }
    }

    private func ensureMultiPhotoAlbum() async throws -> PHAssetCollection {
        // QAREL1114 (audit D7): the album carries the app's name. An album made by an earlier build is kept in use.
        let title = "BOKKI CAM"
        if let existing = fetchPhotoAlbum(named: title) ?? fetchPhotoAlbum(named: "ShotGuide MultiCam") { return existing }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
        }
        guard let created = fetchPhotoAlbum(named: title) else {
            throw CaptureError.saveFailed("The BOKKI CAM album could not be created.")
        }
        return created
    }

    private func fetchPhotoAlbum(named title: String) -> PHAssetCollection? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "localizedTitle = %@", title)
        return PHAssetCollection.fetchAssetCollections(
            with: .album,
            subtype: .albumRegular,
            options: options
        ).firstObject
    }

    func persistMultiPhotoManifest(
        _ result: MultiPhotoMemoryResult,
        photoLibraryIdentifiers: [String: String],
        photoLibraryFailures: [String: String],
        outputStoragePolicy: CaptureOutputStoragePolicy,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) throws -> URL {
        let root = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = root
            .appendingPathComponent("ShotGuide", isDirectory: true)
            .appendingPathComponent("MultiPhoto", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        let url = directory.appendingPathComponent("\(result.take.takeID).json")
        let manifest = StoredMultiPhotoManifest(
            take: result.take,
            captureManifest: result.manifest,
            photoLibraryIdentifiers: photoLibraryIdentifiers,
            photoLibraryFailures: photoLibraryFailures,
            outputStoragePolicy: outputStoragePolicy,
            captureMetadata: metadataSnapshot,
            savedAt: Date()
        )
        try CameraPrivacySanitizer.sanitizedJSONData(manifest).write(to: url, options: .atomic)
        return url
    }

    func makeMultiPhotoThumbnails(
        _ result: MultiPhotoMemoryResult
    ) -> [MultiCameraRole: UIImage] {
        var thumbnails: [MultiCameraRole: UIImage] = [:]
        for asset in result.take.assets {
            let derivative = result.manifest.derivedAssets.first {
                $0.originalAssetID == asset.id
            }
            let data = derivative.flatMap { result.dataByDerivedAssetID[$0.id] }
                ?? result.dataByAssetID[asset.id]
            guard let data,
                  let source = CGImageSourceCreateWithData(data as CFData, nil) else { continue }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 640
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(
                source,
                0,
                options as CFDictionary
            ) else { continue }
            thumbnails[asset.role] = UIImage(cgImage: image)
        }
        return thumbnails
    }

    func currentLUTSelectionSnapshot(
        allowsCreativeEffect: Bool = true
    ) -> CameraLUTSelectionSnapshot {
        if allowsCreativeEffect, supportsRegionalLUT {
            if let regional = activeRegionalLUT, regional.hasEffect {
                let cube = regional.personIntensity > 0 ? regional.person ?? regional.background : regional.background
                if let cube {
                    let item = CameraLUTItem(cube: cube)
                    return CameraLUTSelectionSnapshot(identifier: item.id, intensity: 1, item: item)
                }
            }
            let preference = regionalLUTPreference
            if !preference.usesRegions, preference.allIntensity > 0,
               let item = availableLUTs.first(where: { $0.id == preference.allIdentifier && !$0.isIdentity }),
               lookAppliesInCurrentMode(item.id) {
                return CameraLUTSelectionSnapshot(identifier: item.id, intensity: preference.allIntensity, item: item)
            }
            return CameraLUTSelectionSnapshot(identifier: "identity", intensity: 0, item: nil)
        }
        let intensity = min(max(lutIntensity, 0), 1)
        guard allowsCreativeEffect,
              selectedLUTIdentifier != "identity",
              intensity > 0,
              lookAppliesInCurrentMode(selectedLUTIdentifier),   // PHOTOONLY1111
              let item = availableLUTs.first(where: { $0.id == selectedLUTIdentifier }),
              !item.hasNoEffect else {   // LUTRECIPE1102: an untouched Custom is the camera's own picture
            return CameraLUTSelectionSnapshot(
                identifier: "identity",
                intensity: 0,
                item: nil
            )
        }
        return CameraLUTSelectionSnapshot(
            identifier: item.id,
            intensity: intensity,
            item: CameraLUTRecipeStore.frozen(item)   // LUTRECIPE1102: a capture keeps these values
        )
    }

    /// TFIX1026A: one place that answers "does this still bake pixels?", so the
    /// shutter, the photo-during-recording path and the session a recording is
    /// configured with all agree. Apple's deferred delivery replaces the capture
    /// with the system's own render, so a baking capture must not use it — the
    /// 24MP raster is the only one inside that pixel window, which is why only
    /// one resolution came back ungraded.
    func photoBakesEffects(
        lut: CameraLUTItem?,
        hasProcessing: Bool,
        softwareApertureFNumber: Double?,
        portraitRenderingRequired: Bool,
        settings: ShotGuideCaptureSettings
    ) -> Bool {
        let portraitRatio = Double(
            CameraCaptureService.portraitTargetLongShortRatio(settings.photoResolution)
        )
        return StillPhotoBakedEffectPolicy.requiresBakedEffects(.init(
            hasCreativeLUT: lut != nil,
            regionalLUTHasEffect: hasProcessing,
            softwareApertureActive: softwareApertureFNumber != nil,
            portraitRenderingRequired: portraitRenderingRequired,
            usesProcessedPhoto: settings.photoCodec != .raw,
            cropsPhotoAspect: settings.mode == .photo
                && settings.photoAspectRatio != .fourByThree,
            portraitCropsAspect: settings.mode == .portrait
                && StillPhotoBakedEffectPolicy.portraitCropsAspect(longShortRatio: portraitRatio),
            horizonLockEnabled: settings.horizonLockMode.isEnabled && settings.mode.isPhotoMode
        )) || (settings.photoCodec != .raw     // STAMP1101: the stamp is burned into our own render
            && (settings.photoStampDate || settings.photoStampCamera || settings.photoStampPlace))
    }

    /// PHOTO48FIRST1126: what the next shutter press would answer, from the same choices `capture` reads.
    var expectedPhotoBakesEffects: Bool {
        guard settings.mode == .photo || settings.mode == .portrait else { return false }
        let lut = currentLUTSelectionSnapshot(allowsCreativeEffect: settings.photoCodec != .raw).item
        var portraitEffects = settings.mode == .portrait
            && settings.photoCodec != .raw && !settings.livePhotoEnabled ? settings.portraitEffects : nil
        if capability.hardwareApertureStatus.isSupported { portraitEffects?.backgroundBlurEnabled = false }
        return photoBakesEffects(
            lut: lut,
            hasProcessing: activeRegionalLUT?.hasEffect == true
                || activePhotoLightEffect(codec: settings.photoCodec) != nil,
            softwareApertureFNumber: activeSoftwareApertureFNumber,
            portraitRenderingRequired: portraitEffects?.requiresRendering(
                lighting: settings.portraitLightingEffect,
                intensity: Double(settings.portraitLightingIntensity)
            ) == true,
            settings: settings
        )
    }

    /// Puts that answer on the photo output when the choice changes. A switch first made at the shutter
    /// rebuilt the graph and the 48 MP request that followed came back as 12 MP (iPhone 18 Pro Max).
    func syncPhotoBakesEffects() {
        guard !isRecording, recordingStartTask == nil, recordingFinalizeTask == nil else { return }
        Task { [weak self] in
            guard let self else { return }
            await captureService.syncPhotoBakesEffects(expectedPhotoBakesEffects)
        }
    }

    func captureMetadataSnapshot(
        capturedAt: Date = Date(),
        mediaFields: [String: String] = [:]
    ) -> CaptureMetadataSnapshot {
        let commonFields = [
            "mode": settings.mode.rawValue,
            // FILENAME1031: lets the saved-photo name say the still was levelled.
            "horizon": settings.horizonLockMode.isEnabled && settings.photoCodec != .raw ? "1" : "0",
            "orientation": cameraOrientationState.interfaceOrientation.rawValue,
            "rotationAngle": String(cameraOrientationState.videoRotationAngle)
        ]
        // COLORREF1118: the calibration of the look selected now, written unapplied into the capture
        // (the original's pixels carry no correction). Apple ProRAW and regional looks have none.
        let regional = supportsRegionalLUT && activeRegionalLUT?.hasEffect == true
        let rawStill = settings.photoCodec == .raw && mediaFields["captureType"] != "video"
        let item = currentLUTSelectionSnapshot().item
        let colorReference = rawStill || regional ? nil : CaptureMetadataSnapshot.colorReference(forLUTID: item?.id)
        var snapshot = CaptureMetadataSnapshot.current(
            capturedAt: capturedAt,
            location: settings.locationTaggingEnabled
                ? locationService.snapshot(at: capturedAt)
                : nil,
            mediaFields: commonFields.merging(mediaFields) { _, new in new },
            colorReference: colorReference
        )
        if let item, !regional, !rawStill, usesAdaptiveLook(item, settings: settings) {
            snapshot.adaptiveLookID = item.id
        }
        return snapshot
    }

    private func dualCaptureStagingRoot() throws -> URL {
        try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("ShotGuide/DualCaptures", isDirectory: true)
    }

    /// REVTOP1027: a 4K take can be several GB, and `copyItem` of it on the main actor stalls
    /// the UI long enough for the watchdog. The file work runs off main; callers await it.
    func stageSingleVideoForDeferredSave(
        _ sourceURL: URL,
        moveSource: Bool = false
    ) async throws -> (url: URL, directory: URL) {
        let root = try dualCaptureStagingRoot()
        return try await Task.detached(priority: .userInitiated) {
            let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let stableURL = directory.appendingPathComponent(sourceURL.lastPathComponent)
            if moveSource {
                try FileManager.default.moveItem(at: sourceURL, to: stableURL)
            } else {
                try FileManager.default.copyItem(at: sourceURL, to: stableURL)
            }
            return (url: stableURL, directory: directory)
        }.value
    }

    private func persistPendingDualCapturePhotoSave(
        _ journal: PendingDualCapturePhotoSave,
        directory: URL
    ) throws {
        let sourceURLs = journal.videoURLs
            + journal.audioURLs
            + (journal.audioRenderPlan?.unusedRouteSources.map(\.sourceURL) ?? [])
            + (journal.audioRenderPlan?.finalMixSources.map(\.sourceURL) ?? [])
        guard !journal.videoURLs.isEmpty,
              sourceURLs.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else {
            throw CaptureError.saveFailed("There is no original for Photos saving or audio processing.")
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(journal).write(
            to: directory.appendingPathComponent("photo-library-pending.json"),
            options: .atomic
        )
    }

    private func removePendingDualCapturePhotoSave(at directory: URL) {
        try? FileManager.default.removeItem(
            at: directory.appendingPathComponent("photo-library-pending.json")
        )
    }

    func saveDualCaptureArtifacts(
        videoURLs: [URL],
        audioURLs: [URL],
        directory: URL,
        metadataSnapshot: CaptureMetadataSnapshot?,
        pendingAudioRenderPlan: DualCaptureAudioRenderPlan?,
        failures: [String: String],
        deferUntilForeground: Bool,
        pendingDualAspectProcessingPlan: PendingDualAspectProcessingPlan? = nil
    ) async -> DualCapturePhotoSaveSummary {
        let renderFailures = Dictionary(uniqueKeysWithValues: failures.map {
            ("render:\($0.key)", $0.value)
        })
        var job = PendingDualCapturePhotoSave(
            videoURLs: videoURLs,
            audioURLs: audioURLs,
            metadataSnapshot: metadataSnapshot,
            audioRenderPlan: pendingAudioRenderPlan,
            dualAspectProcessingPlan: pendingDualAspectProcessingPlan,
            failures: renderFailures
        )
        do {
            try persistPendingDualCapturePhotoSave(job, directory: directory)
            CameraDiagnostics.shared.record("multicam_photo_library_save_journaled", fields: [
                "video_count": String(job.videoURLs.count),
                "audio_count": String(job.audioURLs.count),
                "render_pending": String(job.audioRenderPlan != nil),
                "dual_aspect_processing_pending": String(job.dualAspectProcessingPlan != nil)
            ])
        } catch {
            CameraDiagnostics.shared.record(
                error: error,
                event: "multicam_photo_library_save_journal_failed"
            )
            return DualCapturePhotoSaveSummary(job)
        }
        if deferUntilForeground {
            CameraDiagnostics.shared.record("multicam_photo_library_save_deferred", fields: [
                "video_count": String(job.videoURLs.count),
                "audio_count": String(job.audioURLs.count),
                "reason": "background",
                "dual_aspect_processing_pending": String(job.dualAspectProcessingPlan != nil)
            ])
            return DualCapturePhotoSaveSummary(job)
        }
        job = await savePendingDualCaptureArtifacts(job, directory: directory)
        if job.isComplete {
            removePendingDualCapturePhotoSave(at: directory)
            CameraDiagnostics.shared.record("multicam_photo_library_save_completed", fields: [
                "video_count": String(job.videoIdentifiers.count),
                "audio_count": String(job.audioIdentifiers.count)
            ])
        }
        return DualCapturePhotoSaveSummary(job)
    }

    func retryPendingDualCapturePhotoSavesIfNeeded() {
        guard isLifecycleActive, pendingVideoSaveTask == nil else { return }
        pendingVideoSaveTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { pendingVideoSaveTask = nil }
            _ = await CaptureProcessingQueue.shared.runPending(mode: .priorityRecovery)
            CaptureIdleScheduler.schedule()
            if isLifecycleActive { photoLibrarySync.refresh() }
        }
    }

    private func savePendingDualCaptureArtifacts(
        _ pending: PendingDualCapturePhotoSave,
        directory: URL
    ) async -> PendingDualCapturePhotoSave {
        var job = pending
        let artifacts = job.pendingVideoURLs.map {
            DualCapturePhotoLibraryArtifact(url: $0, kind: .video)
        } + job.pendingAudioURLs.map {
            DualCapturePhotoLibraryArtifact(url: $0, kind: .audio)
        }
        guard !artifacts.isEmpty else { return job }

        let beganAt = ProcessInfo.processInfo.systemUptime
        let status = await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                continuation.resume(returning: status)
            }
        }
        guard status == .authorized || status == .limited else {
            let error = CaptureError.saveFailed("There is no Photos permission.")
            for artifact in artifacts {
                job = job.recording(
                    error: String(describing: error),
                    for: artifact.url,
                    kind: artifact.kind
                )
            }
            try? persistPendingDualCapturePhotoSave(job, directory: directory)
            CameraDiagnostics.shared.record(
                error: error,
                event: "multicam_photo_library_artifact_save_failed",
                fields: ["artifact_count": String(artifacts.count)]
            )
            return job
        }

        let existingIdentifiers = existingPhotoLibraryIdentifiers(
            for: artifacts,
            capturedAt: job.metadataSnapshot?.capturedAt
        )
        for artifact in artifacts {
            if let identifier = existingIdentifiers[artifact.url.path] {
                job = job.recording(
                    identifier: identifier,
                    for: artifact.url,
                    kind: artifact.kind
                )
            }
        }

        var transactionCount = 0
        var fallbackCount = 0
        for kind in [DualCapturePhotoArtifactKind.video, .audio] {
            let batch = artifacts.filter {
                $0.kind == kind
                    && (kind == .video
                        ? job.videoIdentifiers[$0.url.path]
                        : job.audioIdentifiers[$0.url.path]) == nil
            }
            guard !batch.isEmpty else { continue }
            guard !Task.isCancelled else { return job }
            do {
                transactionCount += 1
                let identifiers = try await saveMediaArtifactsToPhotoLibrary(
                    batch,
                    metadataSnapshot: job.metadataSnapshot
                )
                for artifact in batch {
                    if let identifier = identifiers[artifact.url.path] {
                        job = job.recording(
                            identifier: identifier,
                            for: artifact.url,
                            kind: artifact.kind
                        )
                    } else {
                        job = job.recording(
                            error: "photo_library_readback_failed",
                            for: artifact.url,
                            kind: artifact.kind
                        )
                    }
                }
                do {
                    try persistPendingDualCapturePhotoSave(job, directory: directory)
                } catch {
                    CameraDiagnostics.shared.record(
                        error: error,
                        event: "multicam_photo_library_journal_update_failed",
                        fields: ["kind": kind.rawValue]
                    )
                }
                CameraDiagnostics.shared.record("multicam_photo_library_batch_saved", fields: [
                    "kind": kind.rawValue,
                    "artifact_count": String(batch.count)
                ])
            } catch {
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "multicam_photo_library_batch_fallback",
                    fields: [
                        "kind": kind.rawValue,
                        "artifact_count": String(batch.count)
                    ]
                )
                for artifact in batch {
                    guard !Task.isCancelled else { return job }
                    fallbackCount += 1
                    do {
                        transactionCount += 1
                        let identifiers = try await saveMediaArtifactsToPhotoLibrary(
                            [artifact],
                            metadataSnapshot: job.metadataSnapshot
                        )
                        guard let identifier = identifiers[artifact.url.path] else {
                            throw CaptureError.saveFailed(
                                "The Photos save result for the media could not be verified."
                            )
                        }
                        job = job.recording(
                            identifier: identifier,
                            for: artifact.url,
                            kind: artifact.kind
                        )
                    } catch {
                        job = job.recording(
                            error: String(describing: error),
                            for: artifact.url,
                            kind: artifact.kind
                        )
                        CameraDiagnostics.shared.record(
                            error: error,
                            event: "multicam_photo_library_artifact_save_failed",
                            fields: [
                                "kind": artifact.kind.rawValue,
                                "filename": artifact.url.lastPathComponent
                            ]
                        )
                    }
                    try? persistPendingDualCapturePhotoSave(job, directory: directory)
                }
            }
        }
        CameraDiagnostics.shared.record("multicam_photo_library_save_timing", fields: [
            "artifact_count": String(artifacts.count),
            "existing_count": String(existingIdentifiers.count),
            "transaction_count": String(transactionCount),
            "fallback_count": String(fallbackCount),
            "elapsed_milliseconds": String(
                format: "%.3f",
                max(0, ProcessInfo.processInfo.systemUptime - beganAt) * 1_000
            )
        ])
        return job
    }
}
