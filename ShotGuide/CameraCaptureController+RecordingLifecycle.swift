// STRUCT1101: named stages of the recording finalize task (finish -> verify -> save -> thumbnail -> dual
// outputs). Bodies moved verbatim from `stopRecording`; RECSP1015A and PHSAVE1025 behaviour is unchanged.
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
import Foundation

extension CameraCaptureController {
    /// STRUCT1101: the per-take values `stopRecording` captures before it starts the finalize task.
    struct RecordingStopContext {
        let stopRequestedAt: Double
        let recordingMode: CameraMode
        let recordingUsesMultiCam: Bool
        let recordingUsesScreenCapture: Bool
        let permitsAutomaticDenoiseCopy: Bool
        let multiCamHorizonRequested: Bool
        let commonEpoch: UInt64
        let colorEffectSnapshot: CameraCaptureController.CameraLUTSelectionSnapshot
        let regionalLUTSnapshot: RegionLUTSnapshot?
        let outputStoragePolicySnapshot: CaptureOutputStoragePolicy
        let rideHUDStyleSnapshot: RideHUDStyle?
        let rideHUDLayoutSnapshot: RideHUDVideoLayout
        let rideMeasurementSnapshot: RideMeasurementSystem
        let rideHUDDerivedOutputSnapshot: RideHUDDerivedOutputPolicy?
        let rideTelemetryTimelineSnapshot: RideTelemetryTimeline
        let dualAspectConfigurationSnapshot: DualAspectPreviewConfiguration?
        let dualPreviewConfigurationSnapshot: MultiCamPreviewConfiguration?
        let compositionSessionSnapshot: RecordingCompositionSession?
        let dualAspectRotationTimelineSnapshot: DualAspectRecordingRotationTimeline?
        let captureCommonEpoch: UInt64
        let usesIndependentDualAspect: Bool
        let metadataSnapshot: CaptureMetadataSnapshot?
        let recordingDurationAtStop: TimeInterval
        let wantsPhotoLibrarySave: Bool
        let shouldSaveToPhotos: Bool
        let thermalState: ProcessInfo.ThermalState
        let sessionGeneration: CaptureGeneration
        let prioritizeDurableSave: Bool
        let restorePreviewSettings: Bool
        let deferPhotoLibrarySave: Bool
    }

    /// STRUCT1101 Deferred-save path: stop the backend, stage originals and enqueue the DeferredCaptureJob (PHSAVE1025).
    func stopRecordingStageDeferredSave(
        _ ctx: RecordingStopContext,
        _ soakFields: inout [String: String],
        _ stagingDirectories: inout Set<URL>,
        _ canDeleteStaging: inout Bool,
        _ backendRecordingStopped: inout Bool
    ) async throws -> CaptureResult {
        let recordingMode = ctx.recordingMode
        let recordingUsesMultiCam = ctx.recordingUsesMultiCam
        let permitsAutomaticDenoiseCopy = ctx.permitsAutomaticDenoiseCopy
        let multiCamHorizonRequested = ctx.multiCamHorizonRequested
        let colorEffectSnapshot = ctx.colorEffectSnapshot
        let regionalLUTSnapshot = ctx.regionalLUTSnapshot
        let outputStoragePolicySnapshot = ctx.outputStoragePolicySnapshot
        let rideHUDStyleSnapshot = ctx.rideHUDStyleSnapshot
        let rideHUDLayoutSnapshot = ctx.rideHUDLayoutSnapshot
        let rideMeasurementSnapshot = ctx.rideMeasurementSnapshot
        let rideHUDDerivedOutputSnapshot = ctx.rideHUDDerivedOutputSnapshot
        let rideTelemetryTimelineSnapshot = ctx.rideTelemetryTimelineSnapshot
        let dualAspectConfigurationSnapshot = ctx.dualAspectConfigurationSnapshot
        let dualPreviewConfigurationSnapshot = ctx.dualPreviewConfigurationSnapshot
        let compositionSessionSnapshot = ctx.compositionSessionSnapshot
        let dualAspectRotationTimelineSnapshot = ctx.dualAspectRotationTimelineSnapshot
        let captureCommonEpoch = ctx.captureCommonEpoch
        let usesIndependentDualAspect = ctx.usesIndependentDualAspect
        let metadataSnapshot = ctx.metadataSnapshot
        var result: CaptureResult
        let originals: [URL]
        let directory: URL
        var audioPlan: DualCaptureAudioRenderPlan?
        var correctedVideoURLs: [URL]?
        var lutBakedLive = false
        /// VIDLIVE1112: the sensor files themselves were graded while recording (Multi Camera).
        var framesGradedLive = false
        var correctedVideoOffsetsFromCommonStart: [Double]?
        var correctionFailureReason: String?
        var commonStartSeconds = 0.0
        var singleHUDClockMissing = false
        var hudBakedLive = false
        var realtimeCompositionURL: URL?
        var compositionVideoBitRate: Int?
        var realtimeCompositionHostStartSeconds: Double?
        var captureFields: [String: String] = [:]
        if usesIndependentDualAspect {
            let take = try await dualAspectLensService.stopRecording(deferPostProcessing: true)
            backendRecordingStopped = true
            originals = [take.backVideoURL, take.frontVideoURL]
            directory = take.frontVideoURL.deletingLastPathComponent()
            audioPlan = take.audioRenderPlan
            commonStartSeconds = take.manifest.commonStartSeconds
        } else if recordingUsesMultiCam {
            let take = try await multiCamService.stopRecording(
                validateReadback: requestedReliabilitySoakProfile != nil
                    || captureReliabilityReadbackRequested
            )
            backendRecordingStopped = true
            originals = [take.backVideoURL, take.frontVideoURL]
            directory = take.frontVideoURL.deletingLastPathComponent()
            audioPlan = take.audioRenderPlan
            commonStartSeconds = take.manifest.commonStartSeconds
            lutBakedLive = take.framesLUTBakedLive && take.realtimePiPVideoURL != nil
            framesGradedLive = take.framesLUTBakedLive || take.framesLUTGradedAny
            realtimeCompositionURL = take.realtimePiPVideoURL
            compositionVideoBitRate = take.compositionVideoBitRate
            realtimeCompositionHostStartSeconds = take.realtimePiPHostStartSeconds
            captureFields["realtimeComposition"] = realtimeCompositionURL == nil ? "deferred" : "completed"
            captureFields["realtimeCompositionFallbackReason"] = take.realtimePiPFailure ?? ""
            if LaunchArguments.has(.uiTestPerformanceMultiCamHorizon) {
                captureFields["multicamSyncManifestPath"] = directory
                    .appendingPathComponent("sync.json").path
                captureFields["backHorizonVideoURL"] = take.backHorizonVideoURL?.path ?? ""
                captureFields["frontHorizonVideoURL"] = take.frontHorizonVideoURL?.path ?? ""
                captureFields["backHorizonStartOffsetSeconds"] = take.horizonTimelineOffsetsFromCommonStart[.back]
                    .map { String($0) } ?? "unavailable"
                captureFields["frontHorizonStartOffsetSeconds"] = take.horizonTimelineOffsetsFromCommonStart[.front]
                    .map { String($0) } ?? "unavailable"
                captureFields["horizonOutputErrors"] = take.horizonOutputErrors
                    .sorted { $0.key < $1.key }
                    .map { "\($0.key):\($0.value)" }
                    .joined(separator: "|")
            }
            if multiCamHorizonRequested {
                let offsets = take.horizonTimelineOffsetsFromCommonStart
                if let back = take.backHorizonVideoURL, let front = take.frontHorizonVideoURL,
                   let backOffset = offsets[.back], let frontOffset = offsets[.front],
                   take.horizonOutputErrors.isEmpty {
                    correctedVideoURLs = [back, front]
                    correctedVideoOffsetsFromCommonStart = [backOffset, frontOffset]
                    lutBakedLive = take.horizonLUTBakedLive   // LUTLIVE1101
                } else {
                    let failures = take.horizonOutputErrors.sorted(by: { $0.key < $1.key })
                        .map { "\($0.key): \($0.value)" }.joined(separator: "; ")
                    let reason = failures.isEmpty
                        ? "Horizon copy is incomplete; original sensor recordings are preserved."
                        : failures
                    correctionFailureReason = reason
                    publishDiagnosticsStatus(reason)
                }
            }
            refreshResourceHealth()
            if requestedReliabilitySoakProfile != nil {
                let applied = await multiCamService.currentVideoConfiguration()
                soakFields.merge(try reliabilitySoakReadbackFields(take: take, applied: applied)) {
                    _, new in new
                }
                soakFields["staging_preserved"] = "true"
                soakFields["processing_state"] = "waiting_for_device_idle"
            }
        } else {
            let native = try await captureService.stopRecording(deferPostProcessing: true)
            backendRecordingStopped = true
            guard let source = native.fileURL else {
                throw CaptureError.saveFailed("There is no recording original file.")
            }
            // AUDIT1113 A2: the take's marker is on disk before the movie leaves tmp (was a bare move, journal at enqueue).
            let staged = try await Task.detached(priority: .userInitiated) {
                try DeferredCaptureProcessing.stageSingleVideoBehindMarker(source)
            }.value
            directory = staged.directory
            captureFields = native.metadata
            // LUTLIVE1101: the leveled movie already carries the LUT (graded in the Horizon render).
            lutBakedLive = native.metadata["lutBakedLive"] == "true"
            if let message = native.metadata["cinematicHorizonError"] {
                publishDiagnosticsStatus("Cinematic original preserved. Horizon copy failed: " + message)
                correctionFailureReason = message
            } else if let message = native.metadata["horizonCopyError"] {
                // RECFAIL1116: the leveled writer failed; the untouched original is the take.
                publishDiagnosticsStatus("Original preserved. Horizon copy failed: " + message)
                correctionFailureReason = message
            }
            // RELFIX1123: a take stopped at a writer failure can be the failed writer's fragmented file. As the
            // launch adoption does, Photos gets a self-contained copy made beside it in the take folder (the
            // untouched file stays there; the copy is the original only when it reads back complete).
            let endedEarlyByWriterFailure = native.metadata["recordingEndedEarlyByWriterFailure"] != nil
            if endedEarlyByWriterFailure {
                originals = [await DeferredCaptureProcessing.selfContainedMovie(for: staged.url)]
            } else {
                originals = [staged.url]
            }
            // REALTIME1116: the voice isolated while recording waits in the take folder for the voice stage.
            if let liveVoice = LiveVoiceTap.shared.detach() {
                await keepLiveVoice(liveVoice, in: staged.directory)
            }
            // REALTIME1116: a HUD drawn while recording is in the take's one file; nothing is drawn again.
            hudBakedLive = native.metadata["hudBakedLive"] == "true"
            // REALTIME1116: the HUD timeline maps movie time to host time from the movie's first frame.
            let singleHUD = rideHUDDerivedOutputSnapshot == .synchronizedHUD && !hudBakedLive
                && rideTelemetryTimelineSnapshot.hasPresentation
            if singleHUD {
                if let origin = await captureService.recordingAudioHostOrigin() {
                    commonStartSeconds = origin
                } else {
                    singleHUDClockMissing = true
                    CameraDiagnostics.shared.record("single_hud_clock_unavailable", fields: ["audit": "REALTIME1116"])
                }
            }
            if native.mode == .cinematic || native.metadata["horizonOriginalCompanion"] == "true",
               let derivative = native.pairedVideoURL {
                let destination = staged.directory.appendingPathComponent(
                    native.mode == .cinematic ? "cinematic-horizon.mov" : "horizon.mov")
                do {
                    try FileManager.default.moveItem(at: derivative, to: destination)
                    // RELFIX1123: the leveled copy is the one a Horizon writer failure cut short.
                    if endedEarlyByWriterFailure {
                        correctedVideoURLs = [await DeferredCaptureProcessing.selfContainedMovie(for: destination)]
                    } else {
                        correctedVideoURLs = [destination]
                    }
                    if AirPodsTrackRecorder.shared.isActive || singleHUD {
                        if let offset = await captureService.recordingCorrectedAudioOffset() {
                            correctedVideoOffsetsFromCommonStart = [offset]
                        } else {
                            correctionFailureReason = "Cinematic corrected audio/video clock is unavailable; original preserved."
                        }
                    }
                } catch {
                    captureFields["cinematicHorizonError"] = error.localizedDescription
                    correctionFailureReason = error.localizedDescription
                    CameraDiagnostics.shared.record(error: error, event: "cinematic_horizon_staging_failed")
                }
            }
        }
        stagingDirectories.insert(directory)
        canDeleteStaging = false
        // AUDIT1113 A2: a recorder-made take folder (Multi Camera, two-lens Dual Aspect) is marked before the awaits
        // below (AirPods finish, route reads), so a kill before enqueue leaves a take the next launch adopts.
        if usesIndependentDualAspect || recordingUsesMultiCam {
            let markedDirectory = directory, markedFiles = originals + (correctedVideoURLs ?? [])
                + [realtimeCompositionURL].compactMap { $0 }
            await Task.detached(priority: .userInitiated) {
                DeferredCaptureProcessing.markStoppedTake(in: markedDirectory, files: markedFiles)
            }.value
        }
        let sharedPlan: PendingDualAspectProcessingPlan?
        if recordingMode == .dualAspect, !usesIndependentDualAspect,
           let configuration = dualAspectConfigurationSnapshot {
            sharedPlan = PendingDualAspectProcessingPlan(
                sourceURL: originals[0], configuration: configuration,
                rotationTimeline: dualAspectRotationTimelineSnapshot,
                commonEpoch: captureCommonEpoch,
                appliedConfiguration: recordingDualAspectAppliedConfiguration,
                lutIdentifier: colorEffectSnapshot.item?.id,
                lutIntensity: colorEffectSnapshot.intensity,
                outputStoragePolicy: outputStoragePolicySnapshot
            )
        } else {
            sharedPlan = nil
        }
        let hud: DeferredCaptureHUD?
        if rideHUDDerivedOutputSnapshot == .synchronizedHUD, !singleHUDClockMissing, !hudBakedLive,
           let style = rideHUDStyleSnapshot,
           rideTelemetryTimelineSnapshot.hasPresentation {
            hud = DeferredCaptureHUD(
                style: style, measurementSystem: rideMeasurementSnapshot,
                timeline: rideTelemetryTimelineSnapshot,
                commonStartSeconds: commonStartSeconds,
                layout: rideHUDLayoutSnapshot
            )
        } else { hud = nil }
        let airPodsAudioPlan = await finishAirPodsRecording()
        // REVTOP1027 (decided 2026-10-27): voice isolation follows the enhanced built-in
        // microphone automatically. Takes whose audio is replaced later (AirPods or a
        // mixed audio plan) are left alone so the isolated track is not overwritten.
        let enhancedMicrophoneRoute = await captureService.usesEnhancedMicrophoneRoute()
        // VOICEOPT1031 (user): Voice Clear runs only when a microphone was chosen in the top
        // bar (the yellow, non-Auto state). In Auto the enhanced pair may still be the route,
        // but the take is saved without the extra voice-isolated copy.
        let voiceIsolation = recordingMode == .video && !recordingUsesMultiCam
            && settings.includeAudio && airPodsAudioPlan == nil && audioPlan == nil
            // AUDIT1113 (C3): a take recorded silent (microphone declined) has no sound to isolate.
            && recordingAudioPlan?.recordsAudio != false
            && settings.effectiveMicrophoneMode != .auto && settings.voiceClearEnabled
            && enhancedMicrophoneRoute && VoiceIsolationProcessor.isAvailable
        // POLICYPKG1112: LITE1103 / VIDLIVE1112 / FINISH1105 / DALIVE1107 — what the take saves and still renders is
        // decided by `RecordedTakeSavePlan` (CameraModesKit) from these facts.
        let savePlan = RecordedTakeSavePlan(.init(
            usesMultiCam: recordingUsesMultiCam, hasRealtimeComposition: realtimeCompositionURL != nil,
            framesGradedLive: framesGradedLive,
            lookHasEffect: colorEffectSnapshot.item.map { !$0.hasNoEffect && !$0.isIdentity } == true,
            lookIntensity: colorEffectSnapshot.intensity, hasCorrectedVideos: correctedVideoURLs != nil,
            hasHUD: hud != nil, regionalLUTHasEffect: regionalLUTSnapshot?.hasEffect == true,
            hasSoftwareAperture: activeSoftwareApertureFNumber != nil,
            isPictureInPicture: dualPreviewConfigurationSnapshot?.mode == .pictureInPicture,
            lutBakedLive: lutBakedLive, hasSharedDualAspectPlan: sharedPlan != nil,
            finishesWithoutAsking: LiveLUTPolicy.finishesMultiCameraWithoutAsking))
        let originalsOnly = savePlan.originalsOnly
        let awaitsFinishApproval = savePlan.awaitsFinishApproval
        let dropsFinish = savePlan.dropsFinish
        let compositesPiP = savePlan.compositesPiP
        let keepsEveryOriginal = savePlan.keepsEveryOriginal
        let job = DeferredCaptureJob(
            directory: directory, originalVideoURLs: originals,
            correctedVideoURLs: correctedVideoURLs,
            correctedVideoOffsetsFromCommonStart: correctedVideoOffsetsFromCommonStart,
            correctionFailureReason: correctionFailureReason,
            // SENSLUT1101: the sensor's gain and white balance at the end of the take, for the look.
            metadataSnapshot: metadataSnapshot?.addingMediaFields(CameraLUTSensorState.shared.current?.fields ?? [:]),
            airPodsAudioPlan: airPodsAudioPlan,
            // LITE1103: the final mix only feeds a composite; requested per-route WAVs still export.
            audioPlan: dropsFinish && audioPlan?.exportedWAVURLs.isEmpty != false ? nil : audioPlan,
            lutCube: dropsFinish || framesGradedLive ? nil : colorEffectSnapshot.item?.cube,
            lutIntensity: colorEffectSnapshot.intensity,
            lutBakedLive: lutBakedLive,
            // OUTDEF1103: an approved composite grades in its one encode.
            compositesLUTInPiP: savePlan.compositesLUTInPiP,
            softwareApertureFNumber: dropsFinish ? nil : activeSoftwareApertureFNumber,
            // OUTDEF1102: one rule in every mode, including Cinematic (replaces CINSAVE1031). A Horizon copy
            // counts as processing, so its untouched original follows the setting too.
            // SAVEHW1101: a plain take graded live has one file, and it is the final one.
            storagePolicy: keepsEveryOriginal ? .originalAndProcessed : outputStoragePolicySnapshot,
            publishOriginalToPhotos: keepsEveryOriginal ? true
                : colorEffectSnapshot.originalPublicationIntent(
                    hasProcessing: regionalLUTSnapshot?.hasEffect == true || correctedVideoURLs != nil
                        || sharedPlan != nil || usesIndependentDualAspect,
                    storagePolicy: outputStoragePolicySnapshot),
            regionalLUT: dropsFinish ? nil : regionalLUTSnapshot,
            completesCompositionInForeground: recordingMode == .creator && !dropsFinish,
            backgroundCompositionEnabled: compositionSessionSnapshot?.backgroundEnabled ?? settings.backgroundCompositionEnabled,
            pipLayoutTimeline: recordingUsesMultiCam
                ? compositionSessionSnapshot?.samples(commonStartSeconds: commonStartSeconds) ?? [] : [],
            realtimeCompositionURL: realtimeCompositionURL,
            compositionVideoBitRate: compositionVideoBitRate,
            realtimeCompositionHostStartSeconds: realtimeCompositionHostStartSeconds,
            pipConfiguration: compositesPiP ? dualPreviewConfigurationSnapshot : nil,
            hud: dropsFinish ? nil : hud,
            denoise: permitsAutomaticDenoiseCopy && !recordingUsesMultiCam
                && recordingMode != .dualAspect && recordingMode != .timeLapse && recordingMode != .cinematic,
            voiceIsolation: voiceIsolation,
            dualAspectPlan: sharedPlan,
            lutBackgroundOnly: !dropsFinish && regionalLUTSnapshot != nil,
            independentDualAspectConfiguration: usesIndependentDualAspect
                ? dualAspectConfigurationSnapshot : nil,
            independentDualAspectSourcesAreNative: usesIndependentDualAspect,
            slowMotion: recordingMode == .slowMotion,
            timeLapse: recordingMode == .timeLapse,
            awaitsFinishApproval: awaitsFinishApproval
        )
        // PIPJSON1029: the layout record lives next to the originals before the job
        // that renders from it is queued.
        if let pipConfiguration = dualPreviewConfigurationSnapshot, pipConfiguration.mode == .pictureInPicture,
           job.pipConfiguration != nil || originalsOnly {
            let sidecar = PiPLayoutSidecar(
                version: PiPLayoutSidecar.currentVersion, createdAt: Date(), mode: recordingMode.rawValue,
                commonStartSeconds: commonStartSeconds, originals: originals.map(\.lastPathComponent),
                configuration: pipConfiguration, samples: job.pipLayoutTimeline, hudIncluded: hud != nil)
            do {
                let url = try sidecar.write(to: directory)
                CameraDiagnostics.shared.record("pip_layout_sidecar_written", fields: [
                    "job_id": job.id.uuidString, "samples": String(sidecar.samples.count),
                    "file": url.lastPathComponent, "realtime_composite": String(realtimeCompositionURL != nil)
                ])
            } catch {
                CameraDiagnostics.shared.record(error: error, event: "pip_layout_sidecar_write_failed")
            }
        }
        // LITE1103: the take's ride data for BOKKI Filter; the job no longer carries it.
        if originalsOnly, let hud {
            do {
                try JSONEncoder().encode(hud).write(to: directory.appendingPathComponent("ride-hud.json"), options: .atomic)
            } catch {
                CameraDiagnostics.shared.record(error: error, event: "ride_hud_sidecar_write_failed")
            }
        }
        // PROBEDRV1110: whether this job will put a file other than its originals into Photos. A plain take with
        // no look, voice copy, HUD, level or aperture has nothing to derive, and the acceptance probe must not
        // fail it for the derivative that was never planned (iPhone 11 regression: 1 of 3 cycles ran).
        let derivedOutputPlanned = job.correctedVideoURLs != nil
            || (job.lutCube != nil && !job.lutBakedLive)
            || job.regionalLUT != nil
            || job.softwareApertureFNumber != nil
            || job.hud != nil
            || job.pipConfiguration != nil
            || job.denoise
            || job.voiceIsolation
            || job.dualAspectPlan != nil
            || job.independentDualAspectConfiguration != nil
            || job.airPodsAudioPlan != nil
            || job.realtimeCompositionURL != nil
        let continuesAfterLeaving = DeferredCaptureProcessing.continuesAfterLeaving(job)
        try await DeferredCaptureProcessing.shared.enqueue(job, continuesAfterLeaving: continuesAfterLeaving)
        // CRTSAV1005: log the concrete take plan, without changing
        // selected effects or rewriting an existing queue journal.
        CameraDiagnostics.shared.record("single_video_save_plan", fields: [
            "mode": recordingMode.rawValue,
            "single_creator": String(recordingMode == .creator && !recordingUsesMultiCam),
            "automatic_denoise_copy": String(job.denoise),
            "voice_isolation": String(job.voiceIsolation),
            "lut_effect": String(colorEffectSnapshot.item?.isIdentity == false),
            "regional_lut_effect": String(regionalLUTSnapshot?.hasEffect == true),
            "software_aperture": String(job.softwareApertureFNumber != nil),
            "hud_composition": String(job.hud != nil),
            "pip_composition": String(job.pipConfiguration != nil),
            "airpods_audio": String(job.airPodsAudioPlan != nil),
            "originals_only": String(originalsOnly),
            "derived_output_planned": String(derivedOutputPlanned),
            "awaits_finish_approval": String(awaitsFinishApproval),
            "job_id": job.id.uuidString
        ])
        CaptureIdleScheduler.schedule()
        captureFields["processingState"] = "processing_lut"
        captureFields["processingJobID"] = job.id.uuidString
        captureFields["compositionRequested"] = String(job.pipConfiguration != nil && !awaitsFinishApproval)
        captureFields["continuesAfterLeaving"] = String(continuesAfterLeaving)
        captureFields["awaitsFinishApproval"] = String(awaitsFinishApproval)
        captureFields["derivedOutputPlanned"] = String(derivedOutputPlanned)
        captureFields["backgroundCompositionEnabled"] = String(job.backgroundCompositionEnabled)
        // RTPIPH1006: a live-composited movie only needs its Photos
        // transaction; do not announce another background encode.
        if job.realtimeCompositionURL != nil {
            publishDiagnosticsStatus("PIP and HUD recording finished. Saving to Photos.")
        } else if job.pipConfiguration != nil, !awaitsFinishApproval {
            let mapPreparationNeeded = job.hud?.requiresMapSnapshots == true && job.realtimeCompositionURL == nil
            publishDiagnosticsStatus(job.backgroundCompositionEnabled
                ? (mapPreparationNeeded
                    ? ("Preparing maps for background PIP and HUD composition. Keep the app open until preparation finishes; view progress in the processing queue.")
                    : ("Composing PIP and HUD in the background. View progress in the processing queue."))
                : ("Composing PIP and HUD. Keep the app open; progress is shown in the processing queue."))
        }
        captureFields["photoLibraryVideoIdentifiers"] = ""
        captureFields["nativeOriginalPreserved"] = "true"
        captureFields["frontVideoURL"] = originals.count > 1 ? originals[1].path : ""
        captureFields["backVideoURL"] = originals[0].path
        // The deferred path hands the Dual Aspect panes to the
        // background processor, so neither inline branch below runs
        // and the readback reported no roles at all
        // (dualAspectRoleCount read 0 while the panes were in fact
        // produced). Mirror the inline paths' contract here, but
        // only when a Dual Aspect plan was actually enqueued.
        if recordingMode == .dualAspect,
           sharedPlan != nil || usesIndependentDualAspect {
            captureFields["dualAspectResultRoles"] = "vertical,horizontal"
        }
        result = CaptureResult(
            kind: .video,
            mode: recordingMode, capturedAt: metadataSnapshot?.capturedAt ?? Date(),
            metadata: captureFields,
            savedToPhotos: false
        )
        return result
    }

    /// STRUCT1101 Inline Independent Dual Aspect path: stop both lenses and publish the panes.
    func stopRecordingStageIndependentDualAspect(
        _ ctx: RecordingStopContext,
        _ stagingFiles: inout Set<URL>,
        _ stagingDirectories: inout Set<URL>,
        _ canDeleteStaging: inout Bool,
        _ backendRecordingStopped: inout Bool
    ) async throws -> CaptureResult {
        let colorEffectSnapshot = ctx.colorEffectSnapshot
        let outputStoragePolicySnapshot = ctx.outputStoragePolicySnapshot
        let dualAspectConfigurationSnapshot = ctx.dualAspectConfigurationSnapshot
        let captureCommonEpoch = ctx.captureCommonEpoch
        let metadataSnapshot = ctx.metadataSnapshot
        let wantsPhotoLibrarySave = ctx.wantsPhotoLibrarySave
        let shouldSaveToPhotos = ctx.shouldSaveToPhotos
        let deferPhotoLibrarySave = ctx.deferPhotoLibrarySave
        var result: CaptureResult
        let take = try await dualAspectLensService.stopRecording()
        backendRecordingStopped = true
        stagingDirectories.insert(take.frontVideoURL.deletingLastPathComponent())
        var verticalURL = take.frontVideoURL
        var horizontalURL = take.backVideoURL
        let manifestURL = take.frontVideoURL.deletingLastPathComponent()
            .appendingPathComponent("sync.json")
        guard let captureConfiguration = dualAspectConfigurationSnapshot else {
            throw CaptureError.captureFailed("There is no Dual Aspect recording settings snapshot.")
        }
        let lensConfiguration = captureConfiguration.lensConfiguration
        let appliedReadback = take.manifest.appliedConfiguration
        let cropped = try await dualAspectProcessor.process(
            verticalSourceURL: take.frontVideoURL,
            horizontalSourceURL: take.backVideoURL,
            verticalResolution: appliedReadback?.appliedVerticalResolution ?? captureConfiguration.verticalResolution,
            horizontalResolution: appliedReadback?.appliedHorizontalResolution ?? captureConfiguration.horizontalResolution,
            verticalCenter: captureConfiguration.verticalCenter.point,
            horizontalCenter: captureConfiguration.horizontalCenter.point,
            metadataSnapshot: metadataSnapshot
        )
        verticalURL = cropped.vertical.fileURL
        horizontalURL = cropped.horizontal.fileURL
        stagingFiles.formUnion([verticalURL, horizontalURL])
        var metadata: [String: String] = [
            "vertical9x16URL": verticalURL.path,
            "horizontal16x9URL": horizontalURL.path,
            "dualAspectManifestURL": manifestURL.path,
            "verticalLensID": lensConfiguration.verticalLensID ?? "",
            "horizontalLensID": lensConfiguration.horizontalLensID ?? "",
            "dualAspectSourcePolicy": lensConfiguration.sourcePolicy.rawValue,
            "dualAspectCommonEpoch": String(take.manifest.commonEpoch ?? captureCommonEpoch),
            "dualAspectResultRoles": "vertical,horizontal",
            "independentLensGraph": "true",
            "guideComposited": "false"
        ]
        if let appliedReadback {
            metadata["dualAspectAppliedReadback"] = appliedReadback.readbackValue
            metadata["dualAspectFallbackReasons"] = appliedReadback.fallbackReasons.joined(separator: ";")
        }
        if let item = colorEffectSnapshot.item {
            do {
                let verticalSourceURL = verticalURL
                let horizontalSourceURL = horizontalURL
                async let vertical = lutVideoProcessor.process(
                    sourceURL: verticalSourceURL,
                    item: item,
                    intensity: colorEffectSnapshot.intensity,
                    metadataSnapshot: metadataSnapshot?.addingMediaFields([
                        "cameraRole": "vertical"
                    ])
                )
                async let horizontal = lutVideoProcessor.process(
                    sourceURL: horizontalSourceURL,
                    item: item,
                    intensity: colorEffectSnapshot.intensity,
                    metadataSnapshot: metadataSnapshot?.addingMediaFields([
                        "cameraRole": "horizontal"
                    ])
                )
                let derivatives = try await (vertical, horizontal)
                stagingFiles.formUnion([
                    derivatives.0.derivativeURL,
                    derivatives.1.derivativeURL
                ])
                verticalURL = derivatives.0.derivativeURL
                horizontalURL = derivatives.1.derivativeURL
                metadata["vertical9x16URL"] = verticalURL.path
                metadata["horizontal16x9URL"] = horizontalURL.path
                metadata["lutIdentifier"] = item.id
                metadata["lutIntensity"] = String(colorEffectSnapshot.intensity)
            } catch {
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "dual_aspect_independent_lut_failed"
                )
                canDeleteStaging = false
                throw error
            }
        }
        let audioRenderPlan = take.audioRenderPlan
        let audioRender = await makeDualCaptureAudioOutputs(
            plan: audioRenderPlan,
            metadataSnapshot: metadataSnapshot
        )
        var audioOutputFailures = audioRender.failures
        let expectedUnusedAudioCompanionCount = audioRenderPlan.unusedRouteSources.count
        if audioRender.unusedCompanionsByRouteID.count
            != expectedUnusedAudioCompanionCount {
            audioOutputFailures["unusedOutputCount"] = "expected_\(expectedUnusedAudioCompanionCount)_actual_\(audioRender.unusedCompanionsByRouteID.count)"
        }
        if take.manifest.recordingConfiguration?.audio.savePerRouteWAV == true,
           audioRenderPlan.exportedWAVURLs.count != audioRenderPlan.deliveredRouteIDs.count {
            audioOutputFailures["wavOutputCount"] = "expected_\(audioRenderPlan.deliveredRouteIDs.count)_actual_\(audioRenderPlan.exportedWAVURLs.count)"
        }
        if !audioOutputFailures.isEmpty { canDeleteStaging = false }
        let audioOutputManifest = makeDualCaptureAudioOutputManifest(
            plan: audioRenderPlan,
            render: DualCaptureAudioRenderResult(
                unusedCompanionsByRouteID: audioRender.unusedCompanionsByRouteID,
                finalMixRouteIDs: audioRender.finalMixRouteIDs,
                finalMixMovieURL: audioRender.finalMixMovieURL,
                failures: audioOutputFailures
            )
        )
        let finalManifest = DualCaptureSyncManifest(
            commonStartSeconds: take.manifest.commonStartSeconds,
            frontFirstSampleSeconds: take.manifest.frontFirstSampleSeconds,
            backFirstSampleSeconds: take.manifest.backFirstSampleSeconds,
            audioFirstSampleSeconds: take.manifest.audioFirstSampleSeconds,
            frontFrameCount: take.manifest.frontFrameCount,
            backFrameCount: take.manifest.backFrameCount,
            audioSampleCount: take.manifest.audioSampleCount,
            frontVideoURL: verticalURL,
            backVideoURL: horizontalURL,
            audioURL: take.manifest.audioURL,
            audioStems: take.manifest.audioStems,
            recordingConfiguration: take.manifest.recordingConfiguration,
            audioRoutingPlan: take.manifest.audioRoutingPlan,
            audioOutputs: audioOutputManifest,
            commonEpoch: take.manifest.commonEpoch ?? captureCommonEpoch,
            sourcePolicy: take.manifest.sourcePolicy ?? lensConfiguration.sourcePolicy,
            resultRoles: take.manifest.resultRoles ?? ["vertical", "horizontal"],
            appliedConfiguration: take.manifest.appliedConfiguration
        )
        do {
            try CameraPrivacySanitizer.sanitizedJSONData(finalManifest).write(
                to: manifestURL,
                options: .atomic
            )
        } catch {
            audioOutputFailures["manifest"] = String(describing: error)
            canDeleteStaging = false
            CameraDiagnostics.shared.record(
                error: error,
                event: "dual_aspect_audio_output_manifest_write_failed"
            )
        }
        let routingPlan = take.manifest.audioRoutingPlan
        metadata["audioRoutingMode"] = routingPlan?.mode.rawValue ?? "unavailable"
        metadata["audioRoutingFallbackReason"] = routingPlan?.fallbackReason?.rawValue ?? "none"
        metadata["audioAvailableRouteIDs"] = routingPlan?.availableRoutes
            .map(\.id).joined(separator: ",") ?? ""
        metadata["verticalAudioRouteID"] = routingPlan?.verticalRouteID ?? ""
        metadata["horizontalAudioRouteID"] = routingPlan?.horizontalRouteID ?? ""
        metadata["unusedAudioRouteIDs"] = routingPlan?.unusedRouteIDs
            .joined(separator: ",") ?? ""
        metadata["unusedAudioCompanionURLs"] = audioRender
            .unusedCompanionsByRouteID.keys.sorted().compactMap {
                audioRender.unusedCompanionsByRouteID[$0]?.movieURL.path
            }.joined(separator: ";")
        metadata["finalMixAudioURL"] = audioRender.finalMixMovieURL?.path ?? ""
        metadata["finalMixRouteIDs"] = audioRender.finalMixRouteIDs.joined(separator: ",")
        metadata["routeWAVURLs"] = audioRenderPlan.exportedWAVURLs.keys.sorted().compactMap {
            audioRenderPlan.exportedWAVURLs[$0]?.path
        }.joined(separator: ";")
        metadata["audioOutputFailures"] = audioOutputFailures.keys.sorted().map {
            "\($0)=\(audioOutputFailures[$0] ?? "unknown")"
        }.joined(separator: ";")
        let processedVideoURLs = Self.videoOutputURLs(
            processed: [verticalURL, horizontalURL],
            processingOriginals: [],
            storagePolicy: .processedOnly
        )
        let photoLibraryVideoURLs = Self.videoOutputURLs(
            processed: processedVideoURLs,
            processingOriginals: [take.frontVideoURL, take.backVideoURL],
            storagePolicy: outputStoragePolicySnapshot
        )
        let processingOriginalAssetCount = photoLibraryVideoURLs.count
            - processedVideoURLs.count
        metadata["outputStoragePolicy"] = outputStoragePolicySnapshot.rawValue
        metadata["processingOriginalAssetCount"] = String(processingOriginalAssetCount)
        metadata["nativeOriginalPreserved"] = String(processingOriginalAssetCount > 0)
        var photoLibrarySaveComplete = false
        if wantsPhotoLibrarySave {
            let saveSummary = await saveDualCaptureArtifacts(
                videoURLs: photoLibraryVideoURLs + audioRender.videoURLs,
                audioURLs: Array(audioRenderPlan.exportedWAVURLs.values),
                directory: take.frontVideoURL.deletingLastPathComponent(),
                metadataSnapshot: metadataSnapshot,
                pendingAudioRenderPlan: audioOutputFailures.isEmpty
                    ? nil
                    : audioRenderPlan,
                failures: audioOutputFailures,
                deferUntilForeground: deferPhotoLibrarySave
            )
            photoLibrarySaveComplete = saveSummary.isComplete
            canDeleteStaging = canDeleteStaging && saveSummary.isComplete
            metadata["photoLibraryAudioIdentifiers"] = saveSummary.audioIdentifiers
                .joined(separator: ";")
            metadata["photoLibraryVideoIdentifiers"] = saveSummary.videoIdentifiers
                .joined(separator: ";")
            metadata["photoLibraryArtifactFailures"] = saveSummary.failures.keys.sorted().map {
                "\($0)=\(saveSummary.failures[$0] ?? "unknown")"
            }.joined(separator: ";")
            if !saveSummary.isComplete {
                metadata["photoLibrarySaveDeferred"] = "foreground"
            }
        }
        result = CaptureResult(
            kind: .video,
            fileURL: verticalURL,
            pairedVideoURL: horizontalURL,
            mode: .dualAspect,
            capturedAt: metadataSnapshot?.capturedAt ?? Date(),
            metadata: metadata,
            savedToPhotos: shouldSaveToPhotos
                && photoLibrarySaveComplete
                && audioOutputFailures.isEmpty
        )
        return result
    }

    /// STRUCT1101 Inline multicam path: stop the writers, verify the take and publish the outputs.
    func stopRecordingStageMultiCam(
        _ ctx: RecordingStopContext,
        _ soakFields: inout [String: String],
        _ stagingFiles: inout Set<URL>,
        _ stagingDirectories: inout Set<URL>,
        _ canDeleteStaging: inout Bool,
        _ backendRecordingStopped: inout Bool,
        _ retryPendingOutputsAfterFinalization: inout Bool
    ) async throws -> CaptureResult {
        let recordingMode = ctx.recordingMode
        let colorEffectSnapshot = ctx.colorEffectSnapshot
        let outputStoragePolicySnapshot = ctx.outputStoragePolicySnapshot
        let rideHUDStyleSnapshot = ctx.rideHUDStyleSnapshot
        let rideHUDDerivedOutputSnapshot = ctx.rideHUDDerivedOutputSnapshot
        let rideTelemetryTimelineSnapshot = ctx.rideTelemetryTimelineSnapshot
        let dualPreviewConfigurationSnapshot = ctx.dualPreviewConfigurationSnapshot
        let metadataSnapshot = ctx.metadataSnapshot
        let wantsPhotoLibrarySave = ctx.wantsPhotoLibrarySave
        let prioritizeDurableSave = ctx.prioritizeDurableSave
        let deferPhotoLibrarySave = ctx.deferPhotoLibrarySave
        var result: CaptureResult
        let take = try await multiCamService.stopRecording(
            validateReadback: requestedReliabilitySoakProfile != nil
                || captureReliabilityReadbackRequested
        )
        backendRecordingStopped = true
        CameraDiagnostics.shared.recordRuntimeCaptureMetrics(
            hardwareCost: nil,
            systemPressureCost: nil,
            droppedFrameCount: take.readback?.droppedFrames ?? 0,
            writerBackPressureCount: Int(
                ((take.readback?.encoderBackPressure ?? 0) * 1_000).rounded()
            )
        )
        refreshResourceHealth()
        let takeDirectory = take.frontVideoURL.deletingLastPathComponent()
        stagingDirectories.insert(takeDirectory)
        let appliedConfiguration = await multiCamService.currentVideoConfiguration()
        if requestedReliabilitySoakProfile != nil {
            soakFields.merge(
                try reliabilitySoakReadbackFields(
                    take: take,
                    applied: appliedConfiguration
                )
            ) { _, new in new }
        }
        var preferredURL = take.backVideoURL
        var pairedURL = take.frontVideoURL
        var rideHUDDerivedURL: URL?
        let takeOutputStoragePolicy = take.manifest.recordingConfiguration?.storagePolicy
            ?? outputStoragePolicySnapshot
        var metadata: [String: String] = [
            "frontVideoURL": take.frontVideoURL.path,
            "backVideoURL": take.backVideoURL.path,
            "audioURL": take.audioURL?.path ?? "",
            "audioStemURLs": take.audioStemURLs.map(\.path).joined(separator: ";"),
            "syncManifestURL": takeDirectory.appendingPathComponent("sync.json").path,
            "guideComposited": "false",
            "outputStoragePolicy": takeOutputStoragePolicy.rawValue
        ]
        if let backReadback = take.readback?.back {
            metadata["recordingFileExtension"] = take.backVideoURL.pathExtension.lowercased()
            metadata["recordingTrackReadback"] = "valid"
            metadata["recordingVideoDecode"] = String(backReadback.videoDecode)
            metadata["recordingEncodedWidth"] = String(backReadback.encodedWidth)
            metadata["recordingEncodedHeight"] = String(backReadback.encodedHeight)
            metadata["recordingNominalFrameRate"] = String(backReadback.nominalFrameRate)
            metadata["recordingMeasuredFrameRate"] = String(
                format: "%.3f",
                backReadback.measuredFrameRate
            )
            metadata["recordingDurationSeconds"] = String(
                format: "%.6f",
                backReadback.durationSeconds
            )
            metadata["recordingVideoSampleCount"] = String(backReadback.videoSampleCount)
            metadata["recordingAudioSampleCount"] = String(backReadback.audioSampleCount)
            metadata["recordingAudioTrackCount"] = String(backReadback.audioTrackCount)
            metadata["recordingVideoEndPTS"] = String(
                format: "%.6f",
                backReadback.videoEndSeconds
            )
        }
        if let appliedConfiguration {
            metadata["appliedResolution"] = appliedConfiguration.applied.resolution.rawValue
            metadata["appliedFrameRate"] = String(appliedConfiguration.applied.frameRate)
            metadata["frontAppliedResolution"] = appliedConfiguration.applied.resolution(for: .front).rawValue
            metadata["frontAppliedFrameRate"] = String(appliedConfiguration.applied.frameRate(for: .front))
            metadata["frontAppliedFormatID"] = appliedConfiguration.frontFormatID ?? "unknown"
            metadata["backAppliedResolution"] = appliedConfiguration.applied.resolution(for: .back).rawValue
            metadata["backAppliedFrameRate"] = String(appliedConfiguration.applied.frameRate(for: .back))
            metadata["backAppliedFormatID"] = appliedConfiguration.backFormatID ?? "unknown"
            metadata["formatFallbackReasons"] = appliedConfiguration.fallbackReasons.joined(separator: ",")
            metadata["appliedCodec"] = appliedConfiguration.applied.codec.rawValue
            metadata["hdrApplied"] = String(appliedConfiguration.applied.hdrEnabled)
        }

        if prioritizeDurableSave {
            metadata["postProcessingDeferred"] = "thermal_or_background"
        } else if let item = colorEffectSnapshot.item {
            do {
                async let front = lutVideoProcessor.process(
                    sourceURL: take.frontVideoURL,
                    item: item,
                    intensity: colorEffectSnapshot.intensity,
                    metadataSnapshot: metadataSnapshot?.addingMediaFields([
                        "cameraRole": "front"
                    ])
                )
                async let back = lutVideoProcessor.process(
                    sourceURL: take.backVideoURL,
                    item: item,
                    intensity: colorEffectSnapshot.intensity,
                    metadataSnapshot: metadataSnapshot?.addingMediaFields([
                        "cameraRole": "back"
                    ])
                )
                let derivatives = try await (front, back)
                stagingFiles.formUnion([
                    derivatives.0.derivativeURL,
                    derivatives.1.derivativeURL
                ])
                preferredURL = derivatives.1.derivativeURL
                pairedURL = derivatives.0.derivativeURL
                metadata["frontLUTVideoURL"] = derivatives.0.derivativeURL.path
                metadata["backLUTVideoURL"] = derivatives.1.derivativeURL.path
                metadata["lutIdentifier"] = item.id
                metadata["lutIntensity"] = String(colorEffectSnapshot.intensity)
            } catch {
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "multicam_lut_derivative_failed"
                )
                canDeleteStaging = false
                throw error
            }
        }

        if !prioritizeDurableSave,
           rideHUDDerivedOutputSnapshot == .synchronizedHUD,
           let rideHUDStyleSnapshot,
           rideTelemetryTimelineSnapshot.hasPresentation {
            do {
                let layout = RideHUDVideoLayout.current()
                let mapDirectory = FileManager.default.temporaryDirectory
                    .appendingPathComponent("RideHUDMap-\(UUID().uuidString)", isDirectory: true)
                defer { try? FileManager.default.removeItem(at: mapDirectory) }
                var mapSnapshots: RideHUDMapSnapshotProvider.Snapshots?
                if rideHUDStyleSnapshot == .dashboard,
                   !rideTelemetryTimelineSnapshot.samples.isEmpty,
                   let size = try await RideHUDVideoProcessor.mapSnapshotSize(
                       sourceURL: preferredURL, layout: layout
                   ) {
                    let duration = try await AVURLAsset(url: preferredURL).load(.duration)
                    mapSnapshots = try await RideHUDMapSnapshotProvider.build(
                        timeline: rideTelemetryTimelineSnapshot,
                        commonStartSeconds: take.manifest.commonStartSeconds,
                        duration: duration.seconds, size: size, cacheDirectory: mapDirectory,
                        placement: layout.dashboardLayout?.mapPlacement(snapshotSize: size) ?? .bottom,
                        orientation: layout.dashboardLayout?.mapOrientation ?? .northUp,
                        backgroundEnabled: layout.dashboardLayout?.mapBackgroundEnabled ?? true
                    )
                }
                let derivative = try await rideHUDVideoProcessor.process(
                    sourceURL: preferredURL,
                    style: rideHUDStyleSnapshot,
                    measurementSystem: .resolved(),
                    timeline: rideTelemetryTimelineSnapshot,
                    commonStartSeconds: take.manifest.commonStartSeconds,
                    layout: layout,
                    mapSnapshots: mapSnapshots,
                    metadataSnapshot: metadataSnapshot
                )
                rideHUDDerivedURL = derivative.fileURL
                stagingFiles.insert(derivative.fileURL)
                metadata["rideHUDStyle"] = rideHUDStyleSnapshot.rawValue
                metadata["rideHUDDerivedURL"] = derivative.fileURL.path
                metadata["rideHUDTelemetrySampleCount"] = String(
                    rideTelemetryTimelineSnapshot.samples.count
                )
                metadata["rideHUDCommonStartSeconds"] = String(
                    take.manifest.commonStartSeconds
                )
            } catch {
                metadata["rideHUDDerivedFailure"] = String(describing: error)
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "ride_hud_derivative_failed"
                )
            }
        } else if rideHUDDerivedOutputSnapshot == .synchronizedHUD,
                  prioritizeDurableSave {
            metadata["rideHUDDerivedDeferred"] = "thermal_or_background"
        }

        let processedVideoURLs = Self.videoOutputURLs(
            processed: [preferredURL, pairedURL],
            processingOriginals: [],
            storagePolicy: .processedOnly
        )
        let primaryVideoURLs: [URL]
        if let rideHUDDerivedURL {
            primaryVideoURLs = Self.videoOutputURLs(
                processed: [rideHUDDerivedURL, take.backVideoURL, take.frontVideoURL],
                processingOriginals: [],
                storagePolicy: .processedOnly
            )
        } else {
            primaryVideoURLs = Self.videoOutputURLs(
                processed: processedVideoURLs,
                processingOriginals: [take.backVideoURL, take.frontVideoURL],
                storagePolicy: takeOutputStoragePolicy
            )
        }
        let processingOriginalAssetCount = rideHUDDerivedURL == nil
            ? primaryVideoURLs.count - processedVideoURLs.count
            : 2
        metadata["processingOriginalAssetCount"] = String(processingOriginalAssetCount)
        metadata["nativeOriginalPreserved"] = String(processingOriginalAssetCount > 0)
        metadata["rideHUDDerivedAssetCount"] = rideHUDDerivedURL == nil ? "0" : "1"

        let audioRenderPlan = take.audioRenderPlan
        let deferAudioOutputs = Self.shouldDeferMultiCamAudioOutputs(
            recordingMode: recordingMode,
            wantsPhotoLibrarySave: wantsPhotoLibrarySave,
            prioritizesDurableSave: prioritizeDurableSave,
            usesPictureInPicture: dualPreviewConfigurationSnapshot?.mode
                == .pictureInPicture,
            reliabilitySoakRequested: requestedReliabilitySoakProfile != nil,
            deliveredAudioRouteCount: audioRenderPlan.deliveredRouteIDs.count
        )
        let audioRender: DualCaptureAudioRenderResult
        if (prioritizeDurableSave || deferAudioOutputs),
           !audioRenderPlan.deliveredRouteIDs.isEmpty {
            let reason = prioritizeDurableSave
                ? "thermal_or_background"
                : "background_save"
            audioRender = DualCaptureAudioRenderResult(
                unusedCompanionsByRouteID: [:],
                finalMixRouteIDs: [],
                finalMixMovieURL: nil,
                failures: ["deferred": reason]
            )
            canDeleteStaging = false
            retryPendingOutputsAfterFinalization = deferAudioOutputs
            metadata["audioOutputsDeferred"] = reason
            CameraDiagnostics.shared.record("multicam_audio_outputs_deferred", fields: [
                "reason": reason,
                "route_count": String(audioRenderPlan.deliveredRouteIDs.count)
            ])
        } else {
            audioRender = await makeDualCaptureAudioOutputs(
                plan: audioRenderPlan,
                metadataSnapshot: metadataSnapshot
            )
        }
        var audioOutputFailures = audioRender.failures
        let expectedUnusedAudioCompanionCount = audioRenderPlan
            .unusedRouteSources.count
        if !deferAudioOutputs,
           !prioritizeDurableSave,
           audioRender.unusedCompanionsByRouteID.count
            != expectedUnusedAudioCompanionCount {
            audioOutputFailures["unusedOutputCount"] = "expected_\(expectedUnusedAudioCompanionCount)_actual_\(audioRender.unusedCompanionsByRouteID.count)"
        }
        let routeWAVs = audioRenderPlan.exportedWAVURLs
        if take.manifest.recordingConfiguration?.audio.savePerRouteWAV == true,
           routeWAVs.count != audioRenderPlan.deliveredRouteIDs.count {
            audioOutputFailures["wavOutputCount"] = "expected_\(audioRenderPlan.deliveredRouteIDs.count)_actual_\(routeWAVs.count)"
        }
        if !audioOutputFailures.isEmpty {
            canDeleteStaging = false
        }
        let unusedAudioCompanions = audioRender.unusedCompanionsByRouteID
            .keys.sorted().compactMap { audioRender.unusedCompanionsByRouteID[$0] }
        metadata["unusedAudioCompanionURLs"] = unusedAudioCompanions
            .map(\.movieURL.path)
            .joined(separator: ";")
        metadata["finalMixAudioURL"] = audioRender.finalMixMovieURL?.path ?? ""
        metadata["finalMixRouteIDs"] = audioRender.finalMixRouteIDs.joined(separator: ",")
        metadata["routeWAVURLs"] = routeWAVs.keys.sorted().compactMap {
            routeWAVs[$0]?.path
        }.joined(separator: ";")
        let verifiedAudioRender = DualCaptureAudioRenderResult(
            unusedCompanionsByRouteID: audioRender.unusedCompanionsByRouteID,
            finalMixRouteIDs: audioRender.finalMixRouteIDs,
            finalMixMovieURL: audioRender.finalMixMovieURL,
            failures: audioOutputFailures
        )
        let audioOutputManifest = makeDualCaptureAudioOutputManifest(
            plan: audioRenderPlan,
            render: verifiedAudioRender
        )
        do {
            try writeDualCaptureAudioOutputManifest(
                audioOutputManifest,
                baseManifest: take.manifest
            )
        } catch {
            audioOutputFailures["manifest"] = String(describing: error)
            canDeleteStaging = false
            CameraDiagnostics.shared.record(
                error: error,
                event: "multicam_audio_output_manifest_write_failed"
            )
        }
        metadata["audioOutputFailures"] = audioOutputFailures.keys.sorted().map {
            "\($0)=\(audioOutputFailures[$0] ?? "unknown")"
        }.joined(separator: ";")

        var pipDerivedURL: URL?
        if !prioritizeDurableSave,
           let previewConfiguration = dualPreviewConfigurationSnapshot,
           previewConfiguration.mode == .pictureInPicture {
            do {
                let pipURL = try await pipVideoProcessor.process(
                    frontURL: take.frontVideoURL,
                    backURL: take.backVideoURL,
                    configuration: previewConfiguration,
                    finalMixAudioURL: audioRender.finalMixMovieURL,
                    metadataSnapshot: metadataSnapshot
                )
                pipDerivedURL = pipURL
                stagingFiles.insert(pipURL)
                metadata["pipVideoURL"] = pipURL.path
                metadata["pipMainRole"] = previewConfiguration.mainPane.rawValue
                metadata["pipMask"] = (previewConfiguration.pipMask ?? .roundedRectangle).rawValue
                metadata["pipAudioSource"] = audioRender.finalMixMovieURL == nil
                    ? "main_embedded"
                    : "final_mix"
            } catch {
                metadata["pipFailure"] = String(describing: error)
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "multicam_pip_derivative_failed"
                )
            }
        }

        var videoIdentifiers: [String] = []
        var audioIdentifiers: [String] = []
        var photoLibrarySaveComplete = false
        if wantsPhotoLibrarySave {
            let videoURLs = (pipDerivedURL.map { [$0] } ?? []) + primaryVideoURLs
                + audioRender.videoURLs
            let saveSummary = await saveDualCaptureArtifacts(
                videoURLs: videoURLs,
                audioURLs: take.exportedPerRouteWAVURLs,
                directory: takeDirectory,
                metadataSnapshot: metadataSnapshot,
                pendingAudioRenderPlan: audioOutputFailures.isEmpty
                    ? nil
                    : audioRenderPlan,
                failures: audioOutputFailures,
                deferUntilForeground: deferPhotoLibrarySave
            )
            videoIdentifiers = saveSummary.videoIdentifiers
            audioIdentifiers = saveSummary.audioIdentifiers
            photoLibrarySaveComplete = saveSummary.isComplete
            canDeleteStaging = canDeleteStaging && saveSummary.isComplete
            metadata["photoLibraryAudioIdentifiers"] = audioIdentifiers
                .joined(separator: ";")
            metadata["photoLibraryVideoIdentifiers"] = videoIdentifiers.joined(separator: ";")
            metadata["photoLibraryArtifactFailures"] = saveSummary.failures
                .keys.sorted().map {
                    "\($0)=\(saveSummary.failures[$0] ?? "unknown")"
                }.joined(separator: ";")
            if !saveSummary.isComplete {
                metadata["photoLibrarySaveDeferred"] = "foreground"
            }
        }
        if requestedReliabilitySoakProfile != nil,
           !audioOutputFailures.isEmpty {
            throw CaptureError.captureFailed(
                "The audio derivatives did not complete: \(audioOutputFailures.keys.sorted().joined(separator: ","))"
            )
        }
        result = CaptureResult(
            kind: .video,
            fileURL: pipDerivedURL ?? rideHUDDerivedURL ?? preferredURL,
            pairedVideoURL: pairedURL,
            mode: settings.mode,
            capturedAt: metadataSnapshot?.capturedAt ?? Date(),
            metadata: metadata,
            savedToPhotos: wantsPhotoLibrarySave
                && photoLibrarySaveComplete
                && audioOutputFailures.isEmpty
        )
        return result
    }

    /// STRUCT1101 Inline single-camera path: stop the movie output, verify readback and save.
    func stopRecordingStageSingleCamera(
        _ ctx: RecordingStopContext,
        _ stagingFiles: inout Set<URL>,
        _ stagingDirectories: inout Set<URL>,
        _ canDeleteStaging: inout Bool,
        _ backendRecordingStopped: inout Bool
    ) async throws -> CaptureResult {
        let recordingMode = ctx.recordingMode
        let permitsAutomaticDenoiseCopy = ctx.permitsAutomaticDenoiseCopy
        let colorEffectSnapshot = ctx.colorEffectSnapshot
        let regionalLUTSnapshot = ctx.regionalLUTSnapshot
        let outputStoragePolicySnapshot = ctx.outputStoragePolicySnapshot
        let dualAspectConfigurationSnapshot = ctx.dualAspectConfigurationSnapshot
        let dualAspectRotationTimelineSnapshot = ctx.dualAspectRotationTimelineSnapshot
        let captureCommonEpoch = ctx.captureCommonEpoch
        let metadataSnapshot = ctx.metadataSnapshot
        let wantsPhotoLibrarySave = ctx.wantsPhotoLibrarySave
        let shouldSaveToPhotos = ctx.shouldSaveToPhotos
        let thermalState = ctx.thermalState
        let prioritizeDurableSave = ctx.prioritizeDurableSave
        let deferPhotoLibrarySave = ctx.deferPhotoLibrarySave
        var result: CaptureResult
        result = try await captureService.stopRecording()
        backendRecordingStopped = true
        if let sourceURL = result.fileURL { stagingFiles.insert(sourceURL) }
        if !prioritizeDurableSave,
           recordingMode != .timeLapse,
           let sourceURL = result.fileURL {
            do {
                if shouldSaveToPhotos, !result.savedToPhotos {
                    try await saveVideosToPhotoLibrary(
                        [sourceURL],
                        metadataSnapshot: metadataSnapshot
                    )
                }
                if permitsAutomaticDenoiseCopy {
                    let derivativeURL = try await denoisedVideoProcessor.process(
                        sourceURL: sourceURL,
                        metadataSnapshot: metadataSnapshot
                    )
                    stagingFiles.insert(derivativeURL)
                    if shouldSaveToPhotos {
                        try await saveVideosToPhotoLibrary(
                            [derivativeURL],
                            metadataSnapshot: metadataSnapshot
                        )
                    }
                    var metadata = result.metadata
                    metadata["nativeVideoURL"] = sourceURL.path
                    metadata["denoisedVideoURL"] = derivativeURL.path
                    metadata["videoNoiseReduction"] = "temporal_v1"
                    metadata["audioNoiseReduction"] = "disabled"
                    metadata["nativeOriginalPreserved"] = String(
                        result.savedToPhotos || shouldSaveToPhotos
                    )
                    result = CaptureResult(
                        kind: .video,
                        fileURL: derivativeURL,
                        mode: result.mode,
                        capturedAt: result.capturedAt,
                        metadata: metadata,
                        savedToPhotos: shouldSaveToPhotos
                    )
                }
            } catch {
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "video_denoise_derivative_failed"
                )
            }
        }
        if prioritizeDurableSave,
           (recordingMode != .dualAspect || deferPhotoLibrarySave),
           let sourceURL = result.fileURL {
            if recordingMode == .dualAspect, wantsPhotoLibrarySave {
                do {
                    guard let captureConfiguration = dualAspectConfigurationSnapshot else {
                        throw CaptureError.captureFailed(
                            "There is no Dual Aspect recording settings snapshot."
                        )
                    }
                    let staged = try await stageSingleVideoForDeferredSave(sourceURL)
                    stagingDirectories.insert(staged.directory)
                    let processingPlan = PendingDualAspectProcessingPlan(
                        sourceURL: staged.url,
                        configuration: captureConfiguration,
                        rotationTimeline: dualAspectRotationTimelineSnapshot,
                        commonEpoch: captureCommonEpoch,
                        appliedConfiguration: recordingDualAspectAppliedConfiguration,
                        lutIdentifier: colorEffectSnapshot.item?.id,
                        lutIntensity: colorEffectSnapshot.intensity,
                        outputStoragePolicy: outputStoragePolicySnapshot
                    )
                    let saveSummary = await saveDualCaptureArtifacts(
                        videoURLs: [staged.url],
                        audioURLs: [],
                        directory: staged.directory,
                        metadataSnapshot: metadataSnapshot,
                        pendingAudioRenderPlan: nil,
                        failures: [:],
                        deferUntilForeground: deferPhotoLibrarySave,
                        pendingDualAspectProcessingPlan: processingPlan
                    )
                    canDeleteStaging = canDeleteStaging && saveSummary.isComplete
                    result.savedToPhotos = !deferPhotoLibrarySave && saveSummary.isComplete
                } catch {
                    canDeleteStaging = false
                    CameraDiagnostics.shared.record(
                        error: error,
                        event: "dual_aspect_photo_library_save_staging_failed"
                    )
                }
            } else if wantsPhotoLibrarySave, !result.savedToPhotos {
                do {
                    let staged = try await stageSingleVideoForDeferredSave(sourceURL)
                    stagingDirectories.insert(staged.directory)
                    let saveSummary = await saveDualCaptureArtifacts(
                        videoURLs: [staged.url],
                        audioURLs: [],
                        directory: staged.directory,
                        metadataSnapshot: metadataSnapshot,
                        pendingAudioRenderPlan: nil,
                        failures: [:],
                        deferUntilForeground: deferPhotoLibrarySave
                    )
                    canDeleteStaging = canDeleteStaging && saveSummary.isComplete
                    result.savedToPhotos = !deferPhotoLibrarySave && saveSummary.isComplete
                } catch {
                    canDeleteStaging = false
                    CameraDiagnostics.shared.record(
                        error: error,
                        event: "single_video_photo_library_save_staging_failed"
                    )
                }
            }
            CameraDiagnostics.shared.record("recording_native_original_preserved", fields: [
                "mode": settings.mode.rawValue,
                "thermal_state": Self.thermalStateName(thermalState),
                "saved_to_photos": String(result.savedToPhotos)
            ])
        }
        if settings.mode == .dualAspect,
           !deferPhotoLibrarySave,
           let sourceURL = result.fileURL {
            var preservedSourceURL = sourceURL
            do {
                guard let captureConfiguration = dualAspectConfigurationSnapshot else {
                    throw CaptureError.captureFailed("There is no Dual Aspect recording settings snapshot.")
                }
                let set = try await dualAspectProcessor.process(
                    sourceURL: sourceURL,
                    verticalResolution: captureConfiguration.verticalResolution,
                    horizontalResolution: captureConfiguration.horizontalResolution,
                    verticalFrameRate: captureConfiguration.verticalFrameRate,
                    horizontalFrameRate: captureConfiguration.horizontalFrameRate,
                    verticalCenter: captureConfiguration.verticalCenter.point,
                    horizontalCenter: captureConfiguration.appliedHorizontalCenter.point,
                    sourceFraming: captureConfiguration.sourceFraming,
                    verticalMirrored: captureConfiguration.verticalMirror,
                    horizontalMirrored: captureConfiguration.horizontalMirror,
                    verticalOrientation: captureConfiguration.verticalOrientation,
                    horizontalOrientation: captureConfiguration.horizontalOrientation,
                    metadataSnapshot: metadataSnapshot,
                    rotationTimeline: dualAspectRotationTimelineSnapshot
                )
                preservedSourceURL = set.masterURL
                try CameraPrivacySanitizer.sanitizedJSONData(set).write(
                    to: set.manifestURL,
                    options: .atomic
                )
                stagingDirectories.insert(set.masterURL.deletingLastPathComponent())
                var verticalURL = set.vertical.fileURL
                var horizontalURL = set.horizontal.fileURL
                let lensConfiguration = captureConfiguration.lensConfiguration
                let syncManifestURL = set.masterURL.deletingLastPathComponent()
                    .appendingPathComponent("sync.json")
                var metadata = result.metadata
                metadata["masterURL"] = set.masterURL.path
                metadata["dualAspectManifestURL"] = syncManifestURL.path
                metadata["dualAspectSourceManifestURL"] = set.manifestURL.path
                metadata["dualAspectSourcePolicy"] = lensConfiguration.sourcePolicy.rawValue
                metadata["dualAspectCommonEpoch"] = String(captureCommonEpoch)
                metadata["dualAspectResultRoles"] = "vertical,horizontal"
                if let appliedReadback = dualAspectLensSupport.appliedConfiguration?
                    .applyingCommonEpoch(captureCommonEpoch) {
                    metadata["dualAspectAppliedReadback"] = appliedReadback.readbackValue
                    metadata["dualAspectFallbackReasons"] = appliedReadback.fallbackReasons.joined(separator: ";")
                }
                metadata["guideComposited"] = "false"
                if let item = colorEffectSnapshot.item {
                    do {
                        async let vertical = lutVideoProcessor.process(
                            sourceURL: set.vertical.fileURL,
                            item: item,
                            intensity: colorEffectSnapshot.intensity,
                            metadataSnapshot: metadataSnapshot?.addingMediaFields([
                                "outputRole": "vertical"
                            ])
                        )
                        async let horizontal = lutVideoProcessor.process(
                            sourceURL: set.horizontal.fileURL,
                            item: item,
                            intensity: colorEffectSnapshot.intensity,
                            metadataSnapshot: metadataSnapshot?.addingMediaFields([
                                "outputRole": "horizontal"
                            ])
                        )
                        let derivatives = try await (vertical, horizontal)
                        stagingFiles.formUnion([
                            derivatives.0.derivativeURL,
                            derivatives.1.derivativeURL
                        ])
                        verticalURL = derivatives.0.derivativeURL
                        horizontalURL = derivatives.1.derivativeURL
                        metadata["lutIdentifier"] = item.id
                        metadata["lutIntensity"] = String(colorEffectSnapshot.intensity)
                    } catch {
                        CameraDiagnostics.shared.record(
                            error: error,
                            event: "dual_aspect_lut_failed"
                        )
                        canDeleteStaging = false
                        throw error
                    }
                }
                let syncManifest = DualAspectCommonEpochManifest(
                    commonEpoch: captureCommonEpoch,
                    sourcePolicy: .sharedSensorCrop,
                    verticalLensID: lensConfiguration.verticalLensID,
                    horizontalLensID: lensConfiguration.horizontalLensID,
                    verticalURL: verticalURL,
                    horizontalURL: horizontalURL,
                    commonStartSeconds: result.metadata["recordingVideoStartPTS"].flatMap(Double.init),
                    verticalFirstSampleSeconds: result.metadata["recordingVideoStartPTS"].flatMap(Double.init),
                    horizontalFirstSampleSeconds: result.metadata["recordingVideoStartPTS"].flatMap(Double.init),
                    verticalFrameCount: result.metadata["recordingVideoSampleCount"].flatMap(Int.init),
                    horizontalFrameCount: result.metadata["recordingVideoSampleCount"].flatMap(Int.init),
                    audioFirstSampleSeconds: result.metadata["recordingAudioStartPTS"].flatMap(Double.init),
                    audioSampleCount: result.metadata["recordingAudioSampleCount"].flatMap(Int.init),
                    appliedConfiguration: dualAspectLensSupport.appliedConfiguration?
                        .applyingCommonEpoch(captureCommonEpoch)
                )
                try CameraPrivacySanitizer.sanitizedJSONData(syncManifest).write(
                    to: syncManifestURL,
                    options: .atomic
                )
                let processedVideoURLs = Self.videoOutputURLs(
                    processed: [verticalURL, horizontalURL],
                    processingOriginals: [],
                    storagePolicy: .processedOnly
                )
                let photoLibraryVideoURLs = Self.videoOutputURLs(
                    processed: processedVideoURLs,
                    processingOriginals: [preservedSourceURL],
                    storagePolicy: outputStoragePolicySnapshot
                )
                let processingOriginalAssetCount = photoLibraryVideoURLs.count
                    - processedVideoURLs.count
                metadata["outputStoragePolicy"] = outputStoragePolicySnapshot.rawValue
                metadata["processingOriginalAssetCount"] = String(
                    processingOriginalAssetCount
                )
                metadata["nativeOriginalPreserved"] = String(
                    processingOriginalAssetCount > 0
                )
                metadata["vertical9x16URL"] = verticalURL.path
                metadata["horizontal16x9URL"] = horizontalURL.path
                var photoLibrarySaveComplete = false
                if shouldSaveToPhotos {
                    let saveSummary = await saveDualCaptureArtifacts(
                        videoURLs: photoLibraryVideoURLs,
                        audioURLs: [],
                        directory: set.masterURL.deletingLastPathComponent(),
                        metadataSnapshot: metadataSnapshot,
                        pendingAudioRenderPlan: nil,
                        failures: [:],
                        deferUntilForeground: false
                    )
                    photoLibrarySaveComplete = saveSummary.isComplete
                    canDeleteStaging = canDeleteStaging && saveSummary.isComplete
                    metadata["photoLibraryVideoIdentifiers"] = saveSummary
                        .videoIdentifiers.joined(separator: ";")
                    metadata["photoLibraryArtifactFailures"] = saveSummary.failures
                        .keys.sorted().map {
                            "\($0)=\(saveSummary.failures[$0] ?? "unknown")"
                        }.joined(separator: ";")
                    if !saveSummary.isComplete {
                        metadata["photoLibrarySaveDeferred"] = "foreground"
                    }
                }
                result = CaptureResult(
                    kind: .video,
                    fileURL: verticalURL,
                    pairedVideoURL: horizontalURL,
                    mode: .dualAspect,
                    capturedAt: result.capturedAt,
                    metadata: metadata,
                    savedToPhotos: shouldSaveToPhotos && photoLibrarySaveComplete
                )
            } catch {
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "dual_aspect_derivative_failed",
                    fields: ["source_extension": sourceURL.pathExtension.lowercased()]
                )
                canDeleteStaging = false
                throw error
            }
        }
        if !prioritizeDurableSave,
           settings.mode != .dualAspect,
           let item = colorEffectSnapshot.item,
           let sourceURL = (recordingMode == .cinematic
               ? result.pairedVideoURL ?? result.fileURL : result.fileURL) {
            var derivativeGenerated = false
            do {
                let derivative = try await lutVideoProcessor.process(
                    sourceURL: sourceURL,
                    item: item,
                    intensity: colorEffectSnapshot.intensity,
                    metadataSnapshot: metadataSnapshot,
                    backgroundOnly: regionalLUTSnapshot != nil,
                    regionalLUT: regionalLUTSnapshot
                )
                derivativeGenerated = true
                stagingFiles.insert(derivative.derivativeURL)
                let processedVideoURLs = Self.videoOutputURLs(
                    processed: [derivative.derivativeURL],
                    processingOriginals: [],
                    storagePolicy: .processedOnly
                )
                var photoLibraryVideoURLs = Self.videoOutputURLs(
                    processed: processedVideoURLs,
                    processingOriginals: [sourceURL],
                    storagePolicy: outputStoragePolicySnapshot
                )
                var metadata = result.metadata
                var photoLibrarySaveComplete = !shouldSaveToPhotos
                if shouldSaveToPhotos {
                    let stagedDerivative = try await stageSingleVideoForDeferredSave(
                        derivative.derivativeURL
                    )
                    stagingDirectories.insert(stagedDerivative.directory)
                    let processingOriginals = photoLibraryVideoURLs.contains(sourceURL)
                        ? [stagedDerivative.directory.appendingPathComponent(sourceURL.lastPathComponent)]
                        : []
                    if let processingOriginal = processingOriginals.first {
                        try FileManager.default.copyItem(
                            at: sourceURL,
                            to: processingOriginal
                        )
                    }
                    photoLibraryVideoURLs = Self.videoOutputURLs(
                        processed: [stagedDerivative.url],
                        processingOriginals: processingOriginals,
                        storagePolicy: outputStoragePolicySnapshot
                    )
                    let saveSummary = await saveDualCaptureArtifacts(
                        videoURLs: photoLibraryVideoURLs,
                        audioURLs: [],
                        directory: stagedDerivative.directory,
                        metadataSnapshot: metadataSnapshot,
                        pendingAudioRenderPlan: nil,
                        failures: [:],
                        deferUntilForeground: false
                    )
                    photoLibrarySaveComplete = saveSummary.isComplete
                    canDeleteStaging = canDeleteStaging && saveSummary.isComplete
                    metadata["photoLibraryVideoIdentifiers"] = saveSummary.videoIdentifiers
                        .joined(separator: ";")
                    metadata["photoLibraryArtifactFailures"] = saveSummary.failures
                        .keys.sorted().map {
                            "\($0)=\(saveSummary.failures[$0] ?? "unknown")"
                        }.joined(separator: ";")
                    if !saveSummary.isComplete {
                        metadata["photoLibrarySaveDeferred"] = "foreground"
                    }
                }
                let processingOriginalAssetCount = shouldSaveToPhotos
                    ? photoLibraryVideoURLs.count - processedVideoURLs.count
                    : 0
                metadata["nativeVideoURL"] = sourceURL.path
                metadata["lutVideoURL"] = derivative.derivativeURL.path
                metadata["lutIdentifier"] = item.id
                metadata["lutIntensity"] = String(colorEffectSnapshot.intensity)
                metadata["lutScope"] = recordingMode == .cinematic
                    ? "depth_background"
                    : "full_frame"
                metadata["backgroundMaskSource"] = derivative.backgroundMaskSource
                metadata["outputStoragePolicy"] = outputStoragePolicySnapshot.rawValue
                metadata["processingOriginalAssetCount"] = String(
                    processingOriginalAssetCount
                )
                metadata["nativeOriginalPreserved"] = String(
                    processingOriginalAssetCount > 0
                )
                result = CaptureResult(
                    kind: .video,
                    fileURL: recordingMode == .cinematic ? result.fileURL : derivative.derivativeURL,
                    pairedVideoURL: recordingMode == .cinematic ? derivative.derivativeURL : nil,
                    mode: result.mode,
                    capturedAt: result.capturedAt,
                    metadata: metadata,
                    savedToPhotos: shouldSaveToPhotos
                        && photoLibrarySaveComplete
                )
            } catch {
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "video_lut_derivative_failed",
                    fields: ["source_extension": sourceURL.pathExtension.lowercased()]
                )
                if derivativeGenerated {
                    canDeleteStaging = false
                }
                canDeleteStaging = false
                throw error
            }
        }
        return result
    }

    /// STRUCT1101 Replace the movie audio with the AirPods take when one was recorded.
    func stopRecordingStageAirPodsAudio(
        _ ctx: RecordingStopContext,
        _ canDeleteStaging: inout Bool,
        _ result: inout CaptureResult
    ) async throws {
        let recordingMode = ctx.recordingMode
        let recordingUsesScreenCapture = ctx.recordingUsesScreenCapture
        let wantsPhotoLibrarySave = ctx.wantsPhotoLibrarySave
        if !recordingUsesScreenCapture, !wantsPhotoLibrarySave, let plan = await finishAirPodsRecording(),
           let source = result.fileURL {
            if let failure = plan.take.failure { throw CaptureError.saveFailed(failure) }
            func renderAudio(_ input: URL, offset: Double = 0) async throws -> URL {
                let output = input.deletingLastPathComponent()
                    .appendingPathComponent("airpods-" + UUID().uuidString + ".mov")
                return try await AirPodsMovieAudio.render(source: input, destination: output,
                    plan: plan, outputStartOffset: offset)
            }
            let primary: URL
            let paired: URL?
            if recordingMode == .cinematic {
                // Keep the editable native movie and all its private media tracks intact.
                primary = source
                let derivative = result.pairedVideoURL ?? source
                let offset: Double
                if result.pairedVideoURL != nil {
                    guard let verifiedOffset = await captureService.recordingCorrectedAudioOffset() else {
                        throw CaptureError.saveFailed("Corrected video/audio clock anchor is missing; originals are preserved.")
                    }
                    offset = verifiedOffset
                } else { offset = 0 }
                paired = try await renderAudio(derivative, offset: offset)
            } else {
                primary = try await renderAudio(source)
                if let second = result.pairedVideoURL { paired = try await renderAudio(second) }
                else { paired = nil }
            }
            result = result.replacing(
                fileURL: .some(primary),
                pairedVideoURL: .some(paired),
                metadata: result.metadata.merging(["audioSources": plan.take.tracks.map { $0.role.rawValue }.joined(separator: ",")]) { _, new in new }
            )
            canDeleteStaging = false
        }
    }

    /// STRUCT1101 Remove the capture staging once the take is durable; verifies the soak readback when requested.
    func stopRecordingStageCleanupStaging(
        _ ctx: RecordingStopContext,
        _ soakFields: inout [String: String],
        _ stagingFiles: inout Set<URL>,
        _ stagingDirectories: inout Set<URL>,
        _ canDeleteStaging: inout Bool,
        _ result: inout CaptureResult
    ) async throws {
        let recordingMode = ctx.recordingMode
        let wantsPhotoLibrarySave = ctx.wantsPhotoLibrarySave
        if recordingMode == .creator {
            canDeleteStaging = false
        }
        if canDeleteStaging, result.savedToPhotos || !wantsPhotoLibrarySave {
            let removed = await removeCaptureStaging(
                files: stagingFiles,
                directories: stagingDirectories
            )
            if requestedReliabilitySoakProfile != nil {
                soakFields["staging_removed"] = String(removed)
                guard removed else {
                    throw CaptureError.captureFailed("The soak capture staging could not be removed.")
                }
            }
            if removed {
                result = captureResultWithoutLocalMedia(result)
            }
        }
        if requestedReliabilitySoakProfile != nil,
           soakFields["result"] != "pass" {
            throw CaptureError.captureFailed("There is no soak media readback completion value.")
        }
    }

    /// STRUCT1101 Publish the finished take: thumbnail, processing job, Photos refresh, composition start.
    func stopRecordingStagePublishResult(
        _ ctx: RecordingStopContext,
        _ result: inout CaptureResult
    ) async throws {
        let sessionGeneration = ctx.sessionGeneration
        let prioritizeDurableSave = ctx.prioritizeDurableSave
        recentResult = result
        if !prioritizeDurableSave { scheduleRecentVideoThumbnail(for: result) }
        if let rawID = result.metadata["processingJobID"], let jobID = UUID(uuidString: rawID) {
            if result.metadata["compositionRequested"] != "true" { schedulePriorityVideoProcessing(jobID: jobID) }
        }
        updateCaptureReliabilityReadback(for: result)
        if isLifecycleActive {
            photoLibrarySync.refresh()
        }
        await captureSessionCoordinator.markRecordingFinished(
            generation: sessionGeneration
        )
        if result.metadata["compositionRequested"] == "true", let rawID = result.metadata["processingJobID"],
           let jobID = UUID(uuidString: rawID) {
            // MCSAVE1101 (user: multi-camera saving was slow): the original movies go to Photos now;
            // the HUD + PiP composite follows later. The composition worker used to save them first,
            // so they waited for map preparation and for iOS to start the background task.
            // `saveOriginals` is coalesced and idempotent, so the worker's own call reuses this save.
            saveMultiCameraOriginalsNow(jobID: jobID)
            BackgroundCompositionCoordinator.start(jobID: jobID, enabled: result.metadata["backgroundCompositionEnabled"] != "false")
        } else if result.metadata["continuesAfterLeaving"] == "true", let rawID = result.metadata["processingJobID"],
                  let jobID = UUID(uuidString: rawID) {
            // REALTIME1116: the take's remaining render keeps going if the user leaves the app.
            BackgroundCompositionCoordinator.start(jobID: jobID, enabled: result.metadata["backgroundCompositionEnabled"] != "false")
        }
    }

    /// MCSAVE1101: publishes a composition job's original movies right after the take.
    private func saveMultiCameraOriginalsNow(jobID: UUID) {
        Task(priority: .userInitiated) { [weak self] in
            let started = ProcessInfo.processInfo.systemUptime
            do {
                try await Self.requestPhotoLibrarySaveAuthorization()
                let identifiers = try await DeferredCaptureProcessing.shared.saveOriginals(jobID: jobID)
                CameraDiagnostics.shared.record("multicam_originals_saved_early", fields: [
                    "job": jobID.uuidString, "count": String(identifiers.count),
                    "milliseconds": String(Int((ProcessInfo.processInfo.systemUptime - started) * 1_000))])
                guard let self else { return }
                if isLifecycleActive { photoLibrarySync.refresh() }
            } catch {
                // The composition worker saves them again before it renders, so nothing is lost.
                CameraDiagnostics.shared.record(error: error, event: "multicam_originals_early_save_failed",
                                                fields: ["job": jobID.uuidString])
            }
        }
    }

    /// STRUCT1101 Restore the preview graph after a recording that changed the capture settings.
    func stopRecordingStageRestorePreview(
        _ ctx: RecordingStopContext
    ) async throws {
        let restorePreviewSettings = ctx.restorePreviewSettings
        if restorePreviewSettings {
            let restoreSettings = settings
            let plan = captureGraphPlan(
                for: restoreSettings,
                generation: lifecycleGeneration
            )
            let service = captureService
            let restoredCapability = try await captureSessionCoordinator.reconfigure(plan) { lease in
                try await service.start(
                    settings: restoreSettings,
                    checkpoint: { try await lease.checkpoint() }
                )
            }
            capability = restoredCapability.preservingCoordinatedModeSupport(from: capability)
            try await finishStartup(graph: .single, plan: plan)
        }
    }

    /// STRUCT1101 Failure path of the finalize task: release the backend, preserve staging and report the error.
    func stopRecordingStageHandleFailure(
        _ ctx: RecordingStopContext,
        _ error: Error,
        _ soakFields: inout [String: String],
        _ stagingFiles: inout Set<URL>,
        _ stagingDirectories: inout Set<URL>,
        _ backendRecordingStopped: inout Bool,
        _ soakReason: inout String,
        _ soakResult: inout String
    ) async {
        let recordingMode = ctx.recordingMode
        let sessionGeneration = ctx.sessionGeneration
        _ = await finishAirPodsRecording()
        // SYSEND1114: the system already ended this take, so there is no backend left to force down.
        if case CaptureError.endedBySystem = error { backendRecordingStopped = true }
        if backendRecordingStopped {
            await captureSessionCoordinator.markRecordingFinished(
                generation: sessionGeneration
            )
        } else {
            try? await captureSessionCoordinator.stop(force: true)
            hasActiveCaptureSession = false
            activeCaptureGraph = .none
            activeCaptureSignature = nil
            preparingCaptureGraph = nil
        }
        soakReason = "capture_error"
        soakResult = "fail"
        if !stagingFiles.isEmpty || !stagingDirectories.isEmpty {
            soakFields["staging_preserved"] = "true"
            soakFields["staging_file_count"] = String(stagingFiles.count)
            soakFields["staging_directory_count"] = String(stagingDirectories.count)
            CameraDiagnostics.shared.record("recording_staging_preserved_after_failure", fields: [
                "mode": recordingMode.rawValue,
                "file_count": String(stagingFiles.count),
                "directory_count": String(stagingDirectories.count)
            ])
            // AUDIT1113 A2: "preserved" is now on disk too, so the hourly sweep keeps it as unsaved.
            let preservedFiles = stagingFiles, preservedDirectories = stagingDirectories
            await Task.detached(priority: .utility) {
                DeferredCaptureProcessing.markPreservedAfterFailure(files: preservedFiles, directories: preservedDirectories)
            }.value
        }
        if case CaptureError.endedBySystem = error {
            // SYSEND1114: not a failure. The same alert, without a support code.
            soakReason = "ended_by_system"
            CameraDiagnostics.shared.record("recording_ended_by_system", fields: ["mode": recordingMode.rawValue])
            if isLifecycleActive { lastError = error.localizedDescription }
        } else if isLifecycleActive {
            setCaptureReliabilityFailure(for: recordingMode)
            publishError(error)
        } else {
            CameraDiagnostics.shared.record(
                error: error,
                event: "recording_finalize_error_suppressed_for_lifecycle_stop",
                fields: ["mode": settings.mode.rawValue]
            )
        }
    }

    /// STRUCT1101 Final bookkeeping of the finalize task: soak completion, per-take state reset, preview recovery and re-arm.
    func stopRecordingStageComplete(
        _ ctx: RecordingStopContext,
        _ soakFields: inout [String: String],
        _ retryPendingOutputsAfterFinalization: inout Bool,
        _ soakReason: inout String,
        _ soakResult: inout String
    ) async {
        let stopRequestedAt = ctx.stopRequestedAt
        let recordingMode = ctx.recordingMode
        let soakCompletion = CameraDiagnostics.shared.finishReliabilitySoak(
            reason: soakReason,
            result: soakResult,
            fields: soakFields
        )
        if let soakCompletion {
            reliabilitySoakFinalResultValue = soakCompletion.result == "pass"
                ? "pass"
                : "fail:\(soakCompletion.reason)"
        }
        // PHG1208A01: one stop per take, whatever ended it.
        var usageTake = ProductUsage.takeAttributes(settings)
        usageTake["mode"] = recordingMode.rawValue
        ProductUsage.takeStopped(usageTake, seconds: ctx.recordingDurationAtStop, passed: soakResult == "pass")
        isRecording = false
        recordingRegionalLUTSnapshot = nil
        isRecordingPaused = false
        isQuickTake = false
        isBusy = false
        recordingDuration = 0
        recordingFinalizeTask = nil
        syncPhotoBakesEffects()   // PHOTO48FIRST1126: the take left its own answer on the photo output
        recordingWantsPhotoLibrarySave = false
        self.recordingUsesScreenCapture = false
        recordingOrientationState = nil
        recordingPhysicalOrientation = nil
        recordingDualAspectRotationSamples.removeAll(keepingCapacity: false)
        recordingDualAspectSourceStartPTS = nil
        recordingDualAspectConfiguration = nil
        recordingDualAspectAppliedConfiguration = nil
        recordingDualPreviewConfiguration = nil
        recordingCommonEpoch = nil
        if recordingRuntimeRecoveryError == nil { updateVideoRotation() }
        if retryPendingOutputsAfterFinalization, isLifecycleActive {
            retryPendingDualCapturePhotoSavesIfNeeded()
        }
        if let runtimeError = recordingRuntimeRecoveryError {
            recordingRuntimeRecoveryError = nil
            interruptionRecoveryPending = false
            if isLifecycleActive {
                publishDiagnosticsStatus("Recording interrupted by a camera error. Restoring preview.")
                recoverFromRuntimeError(horizonGraphError: Self.shouldRecoverVideoAfterHorizonGraphError(
                    error: runtimeError, settings: settings), runtimeError: runtimeError)
            }
        } else if interruptionRecoveryPending {
            interruptionRecoveryPending = false
            if isLifecycleActive { resumePreview() }
        }
        let restartSource = pendingRecordingRestartSource
        pendingRecordingRestartSource = nil
        // A writer/tail failure previously left graph == none and the
        // shutter disabled until a manual mode change or app restart.
        if soakResult != "pass", isLifecycleActive, !hasActiveCaptureSession {
            CameraDiagnostics.shared.record("recording_finalize_preview_recovery_requested",
                fields: ["mode": recordingMode.rawValue])
            resumePreview()
        }
        CameraDiagnostics.shared.record("recording_capture_rearmed", fields: [
            "mode": recordingMode.rawValue,
            "stop_to_rearm_seconds": String(Self.currentHostTimeSeconds - stopRequestedAt),
            "result": soakResult,
            "restart_queued": String(restartSource != nil)
        ])
        // All per-take state and the graph recording lease are released first.
        // The prior take is durable; its Photos/effects job proceeds independently.
        if soakResult == "pass", isLifecycleActive, hasActiveCaptureSession,
           !isModeTransitioning, let restartSource {
            capture(source: restartSource)
        }
    }
}

extension CameraCaptureController {
    /// REALTIME1116: closes the live Voice Clear file and records where it sits on the movie timeline. A failure only
    /// costs the speed-up: the voice stage isolates the take after Stop as before.
    func keepLiveVoice(_ writer: LiveVoiceIsolationWriter, in directory: URL) async {
        do {
            let result = try await writer.finish()
            guard let origin = await captureService.recordingAudioHostOrigin() else {
                try? FileManager.default.removeItem(at: result.url)
                throw CaptureError.captureFailed("The movie's start time is unknown.")
            }
            let destination = LiveVoiceSidecar.audioURL(in: directory)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: result.url, to: destination)
            let sidecar = LiveVoiceSidecar(offsetSeconds: result.firstSampleSeconds - origin,
                audioSeconds: result.audioSeconds, processingSeconds: result.processingSeconds,
                silencedBuffers: result.silencedBuffers, maximumBacklog: result.maximumBacklog)
            try sidecar.write(to: directory)
            CameraDiagnostics.shared.record("voice_live_finished", fields: [
                "offset_seconds": String(format: "%.4f", sidecar.offsetSeconds),
                "audio_seconds": String(format: "%.2f", result.audioSeconds),
                "processing_seconds": String(format: "%.2f", result.processingSeconds),
                "realtime_factor": String(format: "%.3f", result.processingSeconds / max(result.audioSeconds, 0.001)),
                "silenced_buffers": String(result.silencedBuffers), "maximum_backlog": String(result.maximumBacklog),
                "audit": "REALTIME1116"])
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "voice_live_unavailable")
        }
    }
}
