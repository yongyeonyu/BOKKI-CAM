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

extension CameraCaptureController {
    func saveMediaArtifactsToPhotoLibrary(
        _ artifacts: [DualCapturePhotoLibraryArtifact],
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws -> [String: String] {
        try await CapturePhotoLibraryWriter.saveMediaArtifacts(artifacts, metadataSnapshot: metadataSnapshot)
    }

    nonisolated static func photoLibraryOriginalFilename(for url: URL) -> String {
        CapturePhotoLibraryWriter.originalFilename(for: url)
    }

    func existingPhotoLibraryIdentifiers(
        for artifacts: [DualCapturePhotoLibraryArtifact],
        capturedAt: Date?
    ) -> [String: String] {
        CapturePhotoLibraryWriter.existingIdentifiers(for: artifacts, capturedAt: capturedAt)
    }

    @discardableResult
    func saveVideosToPhotoLibrary(
        _ urls: [URL],
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws -> [String] {
        try await CapturePhotoLibraryWriter.saveVideos(urls, metadataSnapshot: metadataSnapshot)
    }

    func removeCaptureStaging(
        files: Set<URL>,
        directories: Set<URL>
    ) async -> Bool {
        let verifySoakRoot = requestedReliabilitySoakProfile != nil
        let residualCounts = await Task.detached(priority: .utility) {
            for file in files {
                try? FileManager.default.removeItem(at: file)
            }
            for directory in directories.sorted(by: { $0.path.count > $1.path.count }) {
                try? FileManager.default.removeItem(at: directory)
            }
            let remainingRootEntries: Int
            if verifySoakRoot {
                let roots = Set(directories.map { $0.deletingLastPathComponent() })
                remainingRootEntries = roots.reduce(into: 0) { count, root in
                    count += (try? FileManager.default.contentsOfDirectory(
                        at: root,
                        includingPropertiesForKeys: nil
                    ).count) ?? 0
                }
            } else {
                remainingRootEntries = 0
            }
            return (
                files.filter { FileManager.default.fileExists(atPath: $0.path) }.count,
                directories.filter { FileManager.default.fileExists(atPath: $0.path) }.count,
                remainingRootEntries
            )
        }.value
        let fields = [
            "file_count": String(files.count),
            "directory_count": String(directories.count),
            "remaining_file_count": String(residualCounts.0),
            "remaining_directory_count": String(residualCounts.1),
            "remaining_soak_root_entry_count": String(residualCounts.2)
        ]
        let removed = residualCounts.0 == 0
            && residualCounts.1 == 0
            && (!verifySoakRoot || residualCounts.2 == 0)
        CameraDiagnostics.shared.record(
            removed ? "capture_staging_removed" : "capture_staging_removal_failed",
            fields: fields
        )
        return removed
    }

    func captureResultWithoutLocalMedia(_ result: CaptureResult) -> CaptureResult {
        var metadata = result.metadata
        for key in [
            "frontVideoURL", "backVideoURL", "vertical9x16URL", "horizontal16x9URL",
            "masterURL", "frontLUTVideoURL", "backLUTVideoURL", "nativeVideoURL",
            "lutVideoURL", "audioURL", "audioStemURLs", "unusedAudioCompanionURLs",
            "syncManifestURL", "dualAspectManifestURL", "pipVideoURL", "finalMixAudioURL",
            "denoisedVideoURL"
        ] {
            metadata.removeValue(forKey: key)
        }
        metadata["localStagingRemoved"] = "true"
        return result.replacing(
            fileURL: .some(nil),
            pairedVideoURL: .some(nil),
            metadata: metadata
        )
    }

    func recordQualitySampleIfEnabled() {
        guard qualityLabEnabled, let pixelBuffer = sensorDriver.currentPixelBuffer() else { return }
        let frames = sensorDriver.recentPixelBuffers()
        Task { [weak self] in
            guard let self else { return }
            do {
                let options = processingOptions
                if let burst = await burstMerger.merge(pixelBuffers: frames), burst.decision.accepted {
                    let decision = CameraQualityPolicy.decision(requested: options.quality)
                    let metadata = FrameProcessingMetadata(
                        inputWidth: CVPixelBufferGetWidth(pixelBuffer),
                        inputHeight: CVPixelBufferGetHeight(pixelBuffer),
                        decision: decision,
                        appliedFeatures: ["shotguide_multiframe_registration", "shotguide_multiframe_average"],
                        portraitDepthApplied: false,
                        pipeline: .shotGuideBurst
                    )
                    let mergedResult = FrameProcessingResult(image: burst.image, metadata: metadata)
                    try qualityLab.record(original: pixelBuffer, processed: mergedResult)
                } else {
                    let result = try frameProcessor.process(
                        pixelBuffer: pixelBuffer,
                        options: options
                    )
                    try qualityLab.record(original: pixelBuffer, processed: result)
                }
            } catch {
                publishError(error)
            }
        }
    }

    func updateAccessState(from error: Error) {
        hasActiveCaptureSession = false
        activeCaptureGraph = .none
        switch error {
        case CaptureError.cameraRestricted:
            accessState = .restricted
        case CaptureError.cameraDenied:
            accessState = .denied
        default:
            accessState = .unavailable
            publishError(error)
        }
        if isCameraUIOnly {
            // BOOTSPD001: restricted-camera UI still loads its library thumbnail.
            photoLibrarySync.start()
            // MDMUIX1001: fixture choices describe UI, never actual device support.
            capability = CameraUIOnlyPreview.fixtureCapability
            capability.supportsMultiPhoto = true
            isBusy = false
            isModeTransitioning = false
            lastError = nil
            CameraLaunchJournal.markClean()
            CameraDiagnostics.shared.record("camera_ui_only_entered", fields: [
                "access_state": String(describing: accessState),
                "capability_source": "ui_fixture",
                "capture_enabled": "false"
            ])
        }
    }

    func publishError(_ error: Error) {
        let description = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        CameraDiagnostics.shared.record(error: error, event: "camera_error_presented", fields: [
            "mode": settings.mode.rawValue,
            "position": settings.position.rawValue,
            "access_state": String(describing: accessState)
        ])
        let diagnosticID = String(CameraDiagnostics.shared.sessionIdentifier.prefix(8))
        lastError = "\(description)\nDiagnostic ID: \(diagnosticID)"
    }

    /// NOTICE1030: every short user-facing status (hot device, AirPods, saved, failed, background
    /// work) uses this one top-centre pill: it shows for 2 seconds, then fades out.
    func publishDiagnosticsStatus(_ message: String) {
        diagnosticsExportStatus = message
        let token = userNotices.nextStatusToken()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, userNotices.isCurrentStatusToken(token) else { return }
            diagnosticsExportStatus = nil
        }
    }

    /// Notices raised from outside the controller (the background processor, services) arrive here.
    func startUserNoticeObserver() {
        guard !userNotices.isObservingExternalNotices else { return }
        userNotices.keepExternalNoticeObserver(NotificationCenter.default.addObserver(
            forName: .cameraUserNotice, object: nil, queue: .main
        ) { [weak self] note in
            guard let message = note.object as? String else { return }
            Task { @MainActor [weak self] in self?.publishDiagnosticsStatus(message) }
        })
    }

    func monitorDiagnosticsUpload(at url: URL) {
        diagnosticsUploadTask?.cancel()
        guard isLifecycleActive else { return }
        diagnosticsUploadTask = Task.detached(priority: .utility) {
            var elapsedSeconds = 0
            for (index, interval) in ShotGuideDiagnosticsICloudExporter.uploadPollIntervals.enumerated() {
                do {
                    try await Task.sleep(for: .seconds(interval))
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                elapsedSeconds += interval
                let status = ShotGuideDiagnosticsICloudExporter.uploadStatus(at: url)
                CameraDiagnostics.shared.record("diagnostics_icloud_upload_status", fields: [
                    "filename": url.lastPathComponent,
                    "is_ubiquitous": String(status.isUbiquitousItem),
                    "is_uploading": String(status.isUploading),
                    "is_uploaded": String(status.isUploaded),
                    "error": status.errorDescription ?? "none",
                    "phase": status.phase.rawValue,
                    "terminal": String(status.phase == .uploaded || status.phase == .failed),
                    "poll_index": String(index + 1),
                    "elapsed_seconds": String(elapsedSeconds)
                ])
                switch status.phase {
                case .uploaded:
                    CameraDiagnostics.shared.record("diagnostics_icloud_upload_completed", fields: [
                        "filename": url.lastPathComponent,
                        "elapsed_seconds": String(elapsedSeconds)
                    ])
                    return
                case .failed:
                    CameraDiagnostics.shared.record("diagnostics_icloud_upload_failed", fields: [
                        "filename": url.lastPathComponent,
                        "elapsed_seconds": String(elapsedSeconds),
                        "error": status.errorDescription ?? "unknown"
                    ])
                    return
                case .notUbiquitous, .uploading, .pending:
                    continue
                }
            }
            CameraDiagnostics.shared.record("diagnostics_icloud_upload_deferred", fields: [
                "filename": url.lastPathComponent,
                "elapsed_seconds": String(elapsedSeconds),
                "reason": "saved_to_icloud_drive_sync_continues"
            ])
        }
    }

    func updateSystemCameraContext() {
        let context = ShotGuideCameraContext(
            cameraPosition: settings.position.rawValue,
            mode: settings.mode.rawValue
        )
        Task {
            try? await ShotGuideCameraCaptureIntent.updateAppContext(context)
        }
    }

    func observeSessionNotifications() {
        let notifications = NotificationCenter.default
        sessionObservers = [
            notifications.addObserver(forName: .shotGuideCompositionCompleted, object: nil, queue: .main) { [weak self] notification in
                guard let jobID = notification.object as? UUID else { return }
                Task { @MainActor [weak self] in
                    guard let self, recentResult?.metadata["processingJobID"] == jobID.uuidString else { return }
                    schedulePriorityVideoProcessing(jobID: jobID)
                }
            },
            notifications.addObserver(
                forName: AVCaptureSession.wasInterruptedNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                Task { @MainActor [weak self] in
                    let reason = (notification.userInfo?[AVCaptureSessionInterruptionReasonKey] as? NSNumber)?
                        .stringValue ?? "unknown"
                    let isCurrent = self?.isCurrentSession(notification.object) == true
                    let fields = [
                        "session": self?.sessionName(for: notification.object) ?? "unknown",
                        "reason": reason,
                        "is_current": String(isCurrent)
                    ]
                    // REVTOP1027: the session state is read off main and logged when it arrives,
                    // so the finalize/cancel below never waits behind a session restart.
                    Self.recordSessionNotification(
                        "capture_session_interrupted",
                        fields: fields,
                        session: notification.object as? AVCaptureSession
                    )
                    guard let self, isCurrent, self.isLifecycleActive else { return }
                    if self.isRecording {
                        CameraDiagnostics.shared.record("recording_interruption_finalize_requested", fields: [
                            "mode": self.settings.mode.rawValue,
                            "reason": reason
                        ])
                        self.stopRecording(deferPhotoLibrarySave: true)
                    } else if self.recordingStartTask != nil {
                        CameraDiagnostics.shared.record("recording_start_cancelled_for_interruption", fields: [
                            "mode": self.settings.mode.rawValue,
                            "reason": reason
                        ])
                        self.recordingStartTask?.cancel()
                    }
                }
            },
            notifications.addObserver(
                forName: AVCaptureSession.interruptionEndedNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let fields = [
                        "session": self.sessionName(for: notification.object),
                        "finalization_in_flight": String(self.recordingFinalizeTask != nil)
                    ]
                    Self.recordSessionNotification(
                        "capture_session_interruption_ended",
                        fields: fields,
                        session: notification.object as? AVCaptureSession
                    )
                    self.stopStrayCaptureSession(notification.object, trigger: "interruption_ended")
                    guard self.isLifecycleActive else { return }
                    if self.recordingFinalizeTask != nil {
                        self.interruptionRecoveryPending = true
                        CameraDiagnostics.shared.record(
                            "capture_session_interruption_recovery_deferred",
                            fields: ["reason": "recording_finalization"]
                        )
                        return
                    }
                    // FIX26-1028 (#26): a start that gave up while the session was interrupted
                    // (`camera_start_retry_exhausted reason=session_interrupted`) left "Camera did
                    // not start" with a Retry button on screen even though the interruption that
                    // caused it has just ended. Retry on the user's behalf.
                    if case .failed(let reason) = self.startStatus, reason == .sessionInterrupted {
                        CameraDiagnostics.shared.record("camera_start_retry_after_interruption", fields: [
                            "mode": self.settings.mode.rawValue
                        ])
                        self.retryCameraStart()
                        return
                    }
                    self.resumePreview()
                }
            },
            notifications.addObserver(
                forName: AVCaptureSession.didStartRunningNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                Task { @MainActor [weak self] in
                    self?.stopStrayCaptureSession(notification.object, trigger: "did_start_running")
                }
            },
            notifications.addObserver(
                forName: AVCaptureSession.runtimeErrorNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                Task { @MainActor [weak self] in
                    let isCurrent = self?.isCurrentSession(notification.object) == true
                    var fields = [
                        "session": self?.sessionName(for: notification.object) ?? "unknown",
                        "is_current": String(isCurrent)
                    ]
                    if let error = notification.userInfo?[AVCaptureSessionErrorKey] as? Error {
                        fields["error"] = error.localizedDescription
                        fields["error_domain"] = (error as NSError).domain
                        fields["error_code"] = String((error as NSError).code)
                        if let underlying = (error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError {
                            fields["underlying_domain"] = underlying.domain
                            fields["underlying_code"] = String(underlying.code)
                            fields["underlying_error"] = underlying.localizedDescription
                        }
                    }
                    CameraDiagnostics.shared.record(
                        isCurrent ? "capture_session_runtime_error" : "capture_session_stale_runtime_error",
                        fields: fields
                    )
#if targetEnvironment(simulator)
                    let isDemoMode = LaunchArguments.has(.cameraDemo)
#else
                    let isDemoMode = false
#endif
                    guard let self,
                          !isDemoMode,
                          self.isLifecycleActive,
                          isCurrent else { return }
                    // IP11NIGHT1101: leaving Multi Camera, its session can report -11800 (-16401) as it comes
                    // down. Treated as a failure of the current camera, that dropped the user into Photo with
                    // an error alert (iPhone 11 Pro, 58th of a run of mode changes), though the switch they
                    // asked for was already under way.
                    if self.isModeTransitioning, self.activeCaptureGraph == .multiCam,
                       !self.settings.usesMultiCamSession, !self.isRecording {
                        CameraDiagnostics.shared.record("capture_session_runtime_error_while_leaving", fields: fields)
                        return
                    }
                    let runtimeError = notification.userInfo?[AVCaptureSessionErrorKey] as? NSError
                    if self.isRecording || self.recordingFinalizeTask != nil {
                        self.recordingRuntimeRecoveryError = runtimeError
                            ?? NSError(domain: AVFoundationErrorDomain, code: AVError.unknown.rawValue)
                        CameraDiagnostics.shared.record("recording_runtime_error_finalize_requested", fields: [
                            "mode": self.settings.mode.rawValue
                        ])
                        if self.recordingFinalizeTask == nil { self.stopRecording(deferPhotoLibrarySave: true) }
                        return
                    }
                    if self.recordingStartTask != nil {
                        CameraDiagnostics.shared.record("recording_start_cancelled_for_runtime_error", fields: [
                            "mode": self.settings.mode.rawValue
                        ])
                        self.recordingStartTask?.cancel()
                    }
                    if self.activeCaptureGraph == .multiPhoto,
                       self.multiPhotoProgress?.stage == .capturing {
                        CameraDiagnostics.shared.record(
                            "multi_photo_runtime_recovery_deferred_during_capture"
                        )
                        return
                    }
                    let isHorizonGraphError = runtimeError.map { error in
                        Self.shouldRecoverVideoAfterHorizonGraphError(
                            error: error as NSError,
                            settings: self.settings
                        )
                    } ?? false
                    if !isHorizonGraphError, let runtimeError {
                        // AUDIT1113 (D4): a media-services reset is recovered on its own
                        // (`recoverFromRuntimeError`), so it gets the status pill, not an alert.
                        switch MediaServicesResetPolicy.runtimeErrorPresentation(
                            isMediaServicesReset: MediaServicesResetPolicy.isMediaServicesReset(runtimeError)
                        ) {
                        case .notice:
                            CameraDiagnostics.shared.record("media_services_reset_notice_shown", fields: [
                                "audit": "AUDIT1113", "mode": self.settings.mode.rawValue, "source": "session_runtime_error"
                            ])
                            self.publishDiagnosticsStatus(Self.mediaServicesResetNotice)
                        case .alert:
                            self.publishError(runtimeError)
                        }
                    }
                    Task { await self.captureService.invalidateSensorRegistry(reason: "runtime_error") }
                    self.recoverFromRuntimeError(horizonGraphError: isHorizonGraphError, runtimeError: runtimeError)
                }
            },
            notifications.addObserver(
                forName: UIDevice.orientationDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.updatePhysicalDeviceOrientation() }
            },
            notifications.addObserver(
                forName: UIScene.didActivateNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.updateVideoRotation() }
            },
            notifications.addObserver(
                forName: UIScene.willEnterForegroundNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.updateVideoRotation() }
            },
            notifications.addObserver(
                forName: UIApplication.didReceiveMemoryWarningNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.sensorDriver.discardBufferedFrames()
                    self?.dualFrontSensorDriver.discardBufferedFrames()
                    self?.dualBackSensorDriver.discardBufferedFrames()
                    if self?.settings.mode == .multiPhoto, self?.isBusy != true {
                        self?.multiPhotoThumbnails.removeAll(keepingCapacity: false)
                    }
                    self?.handleDualResourcePressure(memoryWarning: true)
                }
            },
            notifications.addObserver(
                forName: ProcessInfo.thermalStateDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleDualResourcePressure(memoryWarning: false)
                }
            }
        ]
    }

    /// AUDIT1113 (D4): status-pill text when iOS restarted its media services under the camera.
    nonisolated static let mediaServicesResetNotice = "The camera restarted. Try again if a shot is missing."

    nonisolated static func shouldRecoverVideoAfterHorizonGraphError(
        error: NSError,
        settings: ShotGuideCaptureSettings
    ) -> Bool {
        error.domain == AVFoundationErrorDomain
            && (error.code == AVError.sessionHardwareCostOverage.rawValue
                || error.code == AVError.unknown.rawValue)
            && settings.mode == .video
            && settings.horizonLockMode.isEnabled
    }

    func recoverFromRuntimeError(horizonGraphError: Bool, runtimeError: NSError? = nil) {
        if let runtimeError, runtimeError.domain == AVFoundationErrorDomain,
           runtimeError.code == AVError.mediaServicesWereReset.rawValue {
            recoverCameraGraph(after: runtimeError, source: "media_services_reset", fallbackSettings: settings)
            return
        }
        if horizonGraphError {
            let fallback = Self.settingsAfterHorizonLockFailure(
                settings,
                unlockedFrameRate: settings.frameRate
            )
            CameraDiagnostics.shared.record("horizon_lock_graph_error_recovery", fields: [
                "resolution": settings.videoResolution.rawValue,
                "frame_rate": String(settings.frameRate),
                "fallback_mode": fallback.mode.rawValue
            ])
            publishDiagnosticsStatus(
                "Horizon Lock was disabled after a camera error. Restoring Video."
            )
            recoverCameraGraph(
                after: CaptureError.cameraUnavailable,
                source: "runtime_error_horizon_graph",
                fallbackSettings: fallback
            )
            return
        }
        // CRTFX1015A: preserve the actual audio/session failure in recovery logs.
        recoverCameraGraph(after: runtimeError.map { $0 as Error } ?? CaptureError.cameraUnavailable,
                           source: "runtime_error")
    }

    func recoverCameraGraph(
        after error: Error,
        source: String,
        fallbackSettings: ShotGuideCaptureSettings? = nil
    ) {
        // A pending Horizon Lock probe may have captured the same photo settings
        // used by recovery. Invalidate it before any recovery guard so it cannot
        // re-apply Video after the graph has fallen back to Photo.
        invalidateHorizonLockPreflight()
        guard isLifecycleActive, !isRecording else { return }
        guard !isGraphRecoveryInProgress else {
            CameraDiagnostics.shared.record("camera_graph_recovery_coalesced", fields: [
                "source": source
            ])
            return
        }
        guard runtimeRecoveryAttempts < 2 else {
            // WHTSCR926B: normal recovery is exhausted. Before blanking the
            // surface (white screen), try once in a light safe mode so a device
            // that cannot sustain the restored heavy mode still gets a preview.
            if !hasAttemptedSafeModeFallback, settings.mode != .photo {
                hasAttemptedSafeModeFallback = true
                runtimeRecoveryAttempts = 0
                var safe = settings
                safe.mode = .photo
                safe.position = .back
                safe.lensID = nil
                safe.livePhotoEnabled = false
                CameraDiagnostics.shared.record("camera_graph_recovery_safe_mode_fallback", fields: [
                    "source": source,
                    "from_mode": settings.mode.rawValue
                ])
                recoverCameraGraph(after: error, source: "\(source)_safe_mode", fallbackSettings: safe)
                return
            }
            hasActiveCaptureSession = false
            activeCaptureGraph = .none
            accessState = .unavailable
            isModeTransitioning = false
            CameraDiagnostics.shared.record("camera_graph_recovery_exhausted", fields: [
                "source": source
            ])
            let pendingRecordingStart = recordingStartTask
            pendingRecordingStart?.cancel()
            let previousShutdown = shutdownTask
            shutdownTask = Task { [self] in
                await previousShutdown?.value
                await pendingRecordingStart?.value
                await resetAllCaptureResources(reason: "graph_recovery_exhausted")
            }
            return
        }

        runtimeRecoveryAttempts += 1
        isGraphRecoveryInProgress = true
        isModeTransitioning = true
        hasActiveCaptureSession = false
        activeCaptureGraph = .none
        lifecycleGeneration &+= 1
        let previousStartup = startupTask
        startupTask?.cancel()
        startupTask = nil
        let pendingRecordingStart = recordingStartTask
        pendingRecordingStart?.cancel()
        let previousShutdown = shutdownTask
        var fallback = fallbackSettings ?? settings
        if fallbackSettings == nil {
            fallback.mode = .photo
            fallback.position = .back
            fallback.lensID = nil
            fallback.livePhotoEnabled = false
        }
        settings = fallback
        Self.saveSettings(fallback)
        updateSystemCameraContext()
        shutdownTask = Task { [self] in
            await previousShutdown?.value
            await previousStartup?.value
            // RECICL1005: complete old recording cleanup before the new graph owns its services.
            await pendingRecordingStart?.value
            await resetAllCaptureResources(reason: "graph_error_\(source)")
        }
        CameraDiagnostics.shared.record("camera_graph_recovery_started", fields: [
            "attempt": String(runtimeRecoveryAttempts),
            "source": source,
            "error": error.localizedDescription
        ])
        startCapture()
    }

    func refreshResourceHealth() {
#if targetEnvironment(simulator)
        if LaunchArguments.has(.cameraDemo) {
            resourceHealth = .unavailable
            return
        }
#endif
        let diagnostics = CameraDiagnostics.shared
        let health = CameraResourceHealth.evaluate(
            snapshot: diagnostics.runtimeResourceSnapshot.map { snapshot in
                CameraResourceHealthSnapshot(
                    thermalState: snapshot.thermalState,
                    memoryPressure: snapshot.memoryPressure,
                    cameraHardwareCost: snapshot.cameraHardwareCost,
                    cameraSystemPressureCost: snapshot.cameraSystemPressureCost,
                    droppedFrameCount: snapshot.droppedFrameCount,
                    writerBackPressureCount: snapshot.writerBackPressureCount
                )
            },
            plan: diagnostics.resourceAllocationPlan.flatMap { plan in
                guard let tier = DeviceResourceAllocationTier(rawValue: plan.tier.rawValue) else {
                    return nil
                }
                return CameraResourceHealthPlan(tier: tier)
            },
            thermalStateOverride: Self.thermalStateName(ProcessInfo.processInfo.thermalState)
        )
        resourceHealth = health
        let warningState: String?
        if health.thermalState == "critical" {
            warningState = "thermal_critical"
        } else if health.memoryPressure.lowercased() == "critical" {
            warningState = "memory_critical"
        } else {
            warningState = nil
        }
        if let previous = userNotices.recordThermalState(health.thermalState) {
            switch health.thermalState {
            case "serious": publishDiagnosticsStatus("Device is hot. Performance may be reduced.")
            case "nominal" where previous == "serious" || previous == "critical":
                publishDiagnosticsStatus("Device has cooled down")
            default: break
            }
        }
        if warningState != lastThermalWarningState {
            lastThermalWarningState = warningState
            thermalWarningMessage = warningState.map { state in
                state == "memory_critical"
                    ? "Memory is critically low. Saving your recording before stopping."
                    : "Your device is too hot. Saving your recording before stopping."
            }
        }
        let now = Date()
        if resourceHistory.last?.health != health {
            resourceHistory.append(CameraResourceHistorySample(timestamp: now, health: health))
        }
        let cutoff = now.addingTimeInterval(-5 * 60)
        resourceHistory.removeAll { $0.timestamp < cutoff }
    }

    private func handleDualResourcePressure(memoryWarning: Bool) {
        CameraDiagnostics.shared.refreshRuntimeResourceState()
        refreshResourceHealth()
        let criticalWarning = resourceHealth.shouldPresentWarning
        let pressureToken = CameraResourcePressureToken(
            lifecycleGeneration: lifecycleGeneration,
            recordingEpoch: recordingEpoch
        )
        if settings.mode == .multiPhoto,
           activeCaptureGraph == .single,
           !criticalWarning,
           resourceAllows(.multiPhotoCapture),
           !isBusy,
           !isRecording {
            CameraDiagnostics.shared.record("multi_photo_resource_recovery_requested", fields: [
                "resource_plan": resourceAllocationPlanReadbackValue
            ])
            applySettings(settings, requiresReconfiguration: true)
            return
        }
        if settings.mode == .multiPhoto, activeCaptureGraph == .multiPhoto {
            // Keep the persistent rear preview alive through the warning band.
            // Disabling every preview delegate as soon as the health level leaves
            // stable made the UI look frozen while no recording was active. Stop
            // delivery only for an actual critical thermal/memory condition.
            let shouldThrottlePreview = resourceHealth.thermalState == "critical"
                || resourceHealth.memoryPressure.lowercased() == "critical"
            let reason = memoryWarning
                ? "memory_warning"
                : "\(resourceHealth.level.rawValue):\(resourceHealth.thermalState)"
            CameraDiagnostics.shared.record("multi_photo_preview_resource_policy_requested", fields: [
                "throttled": String(shouldThrottlePreview),
                "reason": reason,
                "health": resourceHealth.accessibilityValue
            ])
            if settings.multiCamProcessingMode == .softwareAndHardware,
               shouldThrottlePreview {
                resetMultiPhotoCompositionPreview(
                    state: "throttled_thermal_or_memory",
                    reason: "resource_throttled"
                )
            }
            Task { [weak self] in
                guard let self else { return }
                guard pressureToken.matches(
                    lifecycleGeneration: lifecycleGeneration,
                    recordingEpoch: recordingEpoch
                ), settings.mode == .multiPhoto else { return }
                await multiPhotoCaptureService.setPreviewResourceThrottled(
                    shouldThrottlePreview,
                    reason: reason
                )
            }
        }
        guard settings.usesMultiCamSession else {
            if criticalWarning, isRecording, !isBusy {
                CameraDiagnostics.shared.record("recording_thermal_warning_finalize_requested", fields: [
                    "mode": settings.mode.rawValue,
                    "thermal_state": resourceHealth.thermalState,
                    "recording_elapsed_seconds": String(format: "%.1f", recordingDuration)
                ])
                stopRecording(deferPhotoLibrarySave: true)
            }
            return
        }
        Task { [weak self] in
            guard let self else { return }
            let decision = await multiCamService.handleResourcePressure(memoryWarning: memoryWarning)
            guard !Task.isCancelled,
                  pressureToken.matches(
                      lifecycleGeneration: lifecycleGeneration,
                      recordingEpoch: recordingEpoch
                  ),
                  settings.usesMultiCamSession else {
                CameraDiagnostics.shared.record("resource_pressure_decision_stale_ignored", fields: [
                    "event_lifecycle_generation": String(pressureToken.lifecycleGeneration),
                    "current_lifecycle_generation": String(lifecycleGeneration),
                    "event_recording_epoch": String(pressureToken.recordingEpoch),
                    "current_recording_epoch": String(recordingEpoch)
                ])
                return
            }
            dualHighCostPreviewEnabled = decision.usesHighCostPreview
            applyPreviewFrameDeliveryPolicy(for: settings)
            let decisionThermalWarning = decision.reasons.contains("thermal_critical")
            if isRecording,
               !isBusy,
               decision.shouldSafelyFinishRecording || criticalWarning || decisionThermalWarning {
                let shouldDeferPhotoLibrarySave = criticalWarning || decisionThermalWarning
                CameraDiagnostics.shared.record(
                    shouldDeferPhotoLibrarySave
                        ? "multicam_recording_thermal_warning_finalize_requested"
                        : "multicam_recording_safe_finish_requested",
                    fields: [
                        "tier": decision.tier.rawValue,
                        "reasons": decision.reasons.joined(separator: ","),
                        "thermal_state": Self.thermalStateName(ProcessInfo.processInfo.thermalState),
                        "recording_elapsed_seconds": String(format: "%.1f", recordingDuration)
                    ]
                )
                stopRecording(deferPhotoLibrarySave: shouldDeferPhotoLibrarySave)
            }
        }
    }

    func dismissThermalWarning() {
        thermalWarningMessage = nil
    }

    /// FIX26-1028 ("Camera did not start"): diagnostics on iPhone 18 Pro Max showed an
    /// untracked session of this app ("unknown": a retired graph) resuming when an interruption
    /// ended and holding the camera. The current session was then interrupted with reason 3
    /// (video device in use by another client), its start timed out, the retry built yet another
    /// session, and the cycle ran until "Camera did not start" / AVError -11800 (-12780).
    /// No untracked session may run: stop it as soon as it starts or resumes. Dual Aspect owns a
    /// session this controller does not name, so it is left alone while that graph is active.
    private func stopStrayCaptureSession(_ object: Any?, trigger: String) {
        // GRIDNIGHT1112: in camera-restricted mode (MDMUIX1001, hosted tests) this app runs no session of its own, so
        // there is nothing to protect; a test's own capture service must not be stopped as stray. Debug builds only.
        guard !LaunchArguments.has(.uiTestCameraRestricted) else { return }
        // DISTTABLE1112: the distortion probe reads the lenses through a session of its own; stopped as stray, its
        // capture failed with "Cannot Record" (iPhone 11 Pro, 11/12).
        guard !LaunchArguments.has(.uiTestDistortionProbe) else { return }
        guard let session = object as? AVCaptureSession,
              sessionName(for: session) == "unknown",
              activeCaptureGraph != .dualAspect else { return }
        nonisolated(unsafe) let stray = session
        Task { @MainActor [weak self] in
            // Let a graph hand-over finish naming its new session before judging it stray.
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, self.sessionName(for: stray) == "unknown",
                  self.activeCaptureGraph != .dualAspect, !self.isModeTransitioning else { return }
            // A wedged session can block on its own lock; never touch it on the main actor.
            DispatchQueue.global(qos: .userInitiated).async {
                let inputs = stray.inputs.compactMap { ($0 as? AVCaptureDeviceInput)?.device.deviceType.rawValue }
                let wasRunning = stray.isRunning
                if wasRunning || stray.isInterrupted { stray.stopRunning() }
                CameraDiagnostics.shared.record("stray_capture_session_stopped", fields: [
                    "trigger": trigger,
                    "was_running": String(wasRunning),
                    "inputs": inputs.isEmpty ? "none" : inputs.joined(separator: ","),
                    "family": stray is AVCaptureMultiCamSession ? "multi" : "single"
                ])
            }
        }
    }

    private func sessionName(for object: Any?) -> String {
        if let session = object as? AVCaptureSession {
            if session === multiPhotoCaptureService.session { return "multi_photo" }
            if session === dualPreviewSession { return "multicam" }
            if session === previewSession { return "single" }
            if CaptureEngineV2Host.shared.engine.owns(session) { return "engine_v2" }  // ENGV2HOOK01
            // GRIDNIGHT1112: Dual Aspect's session can start running before its graph is marked active; it is
            // never stray (stopping it left the preview black, about 1 launch in 9 on iPhone 18).
            if dualAspectLensService.owns(session) { return "dual_aspect" }
        }
        return "unknown"
    }

    func isCurrentSession(_ object: Any?) -> Bool {
        guard let session = object as? AVCaptureSession else { return false }
        if activeCaptureGraph == .multiPhoto {
            return session === multiPhotoCaptureService.session
        }
        if activeCaptureGraph == .multiCam { return session === dualPreviewSession }
        return session === previewSession
    }

    func updateInterfaceOrientation(_ interfaceOrientation: UIInterfaceOrientation) {
        guard let orientation = Self.cameraInterfaceOrientation(from: interfaceOrientation) else { return }
        latestInterfaceOrientation = orientation
        locationService.updateHeadingOrientation(UIDevice.current.orientation)
        guard !hasValidPhysicalDeviceOrientation else { return }
        lastValidInterfaceOrientation = orientation
        updateVideoRotation(preferredOrientation: orientation)
    }

    func updatePhysicalDeviceOrientation() {
        let physicalOrientation: CameraPhysicalOrientation
        if let testOrientation = Self.uiTestPhysicalOrientationOverride(
            arguments: ProcessInfo.processInfo.arguments
        ) {
            physicalOrientation = testOrientation
        } else {
            guard let deviceOrientation = Self.physicalOrientation(from: UIDevice.current.orientation) else {
                return
            }
            physicalOrientation = deviceOrientation
        }
        hasValidPhysicalDeviceOrientation = true
        let changed = physicalDeviceOrientation != physicalOrientation
        physicalDeviceOrientation = physicalOrientation
        locationService.updateHeadingOrientation(UIDevice.current.orientation)
        let captureOrientation = Self.cameraInterfaceOrientation(from: physicalOrientation)
        lastValidInterfaceOrientation = captureOrientation
        if changed {
            CameraDiagnostics.shared.record("camera_physical_orientation_changed", fields: [
                "physical_orientation": physicalOrientation.rawValue,
                "mode_text_rotation": String(physicalOrientation.modeTextRotationAngle)
            ])
            // MCORIENT1101 (user): a multi-camera take keeps the angle it started with; turning the
            // phone while recording no longer adds rotation samples to the Dual Aspect output.
        }
        updateVideoRotation(preferredOrientation: captureOrientation)
        if changed,
           settings.mode == .dualAspect,
           dualAspectPreviewConfiguration.lensConfiguration.sourcePolicy == .independentSensors,
           !isRecording,
           !isBusy,
           !dualAspectConfigurationMutationBlocked {
            var configuration = dualAspectPreviewConfiguration
            reconcileDualAspectFormat(for: .vertical, configuration: &configuration)
            reconcileDualAspectFormat(for: .horizontal, configuration: &configuration)
            if configuration != dualAspectPreviewConfiguration {
                updateDualAspectPreviewConfiguration(configuration)
            }
        }
    }

    func applyVideoRotation(
        for state: CameraOrientationState,
        physicalOrientation: CameraPhysicalOrientation,
        overrides: [MultiCameraRole: Double]? = nil
    ) async {
        guard isCurrentOrientationApplication(state, physicalOrientation: physicalOrientation) else {
            return
        }
        let rotationOverrides = overrides ?? sensorRotationOverrides()
        let angle = CGFloat(state.videoRotationAngle)
        await captureService.setVideoRotationAngle(
            angle,
            physicalOrientation: physicalOrientation,
            usesHorizonLevelRotation: !state.isLocked,
            sensorRotationOverrides: settings.mode == .dualAspect ? [:] : rotationOverrides
        )
        guard isCurrentOrientationApplication(state, physicalOrientation: physicalOrientation) else {
            return
        }
        await multiCamService.setRecordingRotationAngle(
            angle,
            physicalOrientation: physicalOrientation,
            fixedCanvasPreviewRotation: orientationLock == .automatic && !settings.horizonLockMode.isEnabled
                ? CGFloat(CameraCaptureService.portraitCanvasVideoPreviewAngle) : nil,
            frontRotationOverride: dualPaneRotation(for: .front).videoRotationAngle,
            backRotationOverride: dualPaneRotation(for: .back).videoRotationAngle
        )
        guard isCurrentOrientationApplication(state, physicalOrientation: physicalOrientation) else {
            return
        }
        await dualAspectLensService.setRotationAngle(
            angle,
            physicalOrientation: physicalOrientation,
            usesHorizonLevelRotation: !state.isLocked,
            sensorRotationOverrides: [:],
            // DALAND1108: Horizon Lock is not offered in Dual Aspect (CameraControlsView `horizonSupported`),
            // so a Horizon choice carried over from another mode must not switch off the fixed canvas.
            fixedCanvasPreviewRotation: orientationLock == .automatic
                ? CameraCaptureService.portraitCanvasVideoPreviewAngle : nil
        )
        guard isCurrentOrientationApplication(state, physicalOrientation: physicalOrientation) else {
            return
        }
        await multiPhotoCaptureService.setVideoRotationAngle(
            angle,
            physicalOrientation: physicalOrientation,
            usesHorizonLevelRotation: !state.isLocked,
            fixedCanvasPreviewRotation: UIDevice.current.userInterfaceIdiom == .phone
                && orientationLock == .automatic
                ? CGFloat(CameraCaptureService.portraitCanvasVideoPreviewAngle) : nil,
            sensorRotationOverrides: rotationOverrides
        )
    }

    func sensorRotationOverrides() -> [MultiCameraRole: Double] {
        if settings.mode == .video, settings.videoCaptureFraming == .landscape { return [:] }
        if settings.mode == .multiPhoto || settings.mode == .creator { return [:] }
        return Dictionary(uniqueKeysWithValues: sensorRotations.compactMap { role, rotation in
            rotation.videoRotationAngle.map { (role, $0) }
        })
    }

    func applyMultiPhotoResolutionOverrides() async {
        refreshMultiPhotoSupportedResolutions()
        let dimensions = Dictionary(uniqueKeysWithValues: multiPhotoResolutions.map { role, resolution in
            (role, MultiPhotoDimensions(width: resolution.width, height: resolution.height))
        })
        let pixelCounts = Dictionary(uniqueKeysWithValues: multiPhotoResolutions.map { role, resolution in
            (role, resolution.pixelCount)
        })
        await multiPhotoCaptureService.setPhotoResolutionOverrides(
            dimensions,
            maximumPhotoPixelCounts: pixelCounts
        )
    }

    func refreshMultiPhotoSupportedResolutions() {
        multiPhotoSupportedResolutions = Dictionary(uniqueKeysWithValues: multiPhotoRoles.map { role in
            let resolutions = multiPhotoCaptureService
                .supportedPhotoDimensions(for: role)
                .map { CapturePhotoResolution(width: $0.width, height: $0.height) }
            return (role, CapturePhotoResolution.sortedUnique(resolutions))
        })
        var updated = multiPhotoResolutions
        for role in multiPhotoRoles {
            guard let supported = multiPhotoSupportedResolutions[role],
                  let maximum = supported.last else { continue }
            let requested = updated[role] ?? settings.photoResolution
            guard !supported.contains(requested) else { continue }
            updated[role] = maximum
            UserDefaults.standard.set(maximum.rawValue, forKey: Self.multiPhotoResolutionDefaultsKey(for: role))
            CameraDiagnostics.shared.record("multi_photo_resolution_reconciled", fields: [
                "role": role.rawValue, "requested": requested.rawValue, "applied": maximum.rawValue
            ])
        }
        if updated != multiPhotoResolutions { multiPhotoResolutions = updated }
        refreshMultiPhotoPreparedResolutions()
    }

    private func refreshMultiPhotoPreparedResolutions() {
        multiPhotoPreparedResolutions = Dictionary(uniqueKeysWithValues: multiPhotoRoles.compactMap { role in
            let requested = multiPhotoResolution(for: role)
            guard let size = multiPhotoCaptureService.plannedPhotoDimensions(
                for: role,
                requested: MultiPhotoDimensions(width: requested.width, height: requested.height),
                maximumPixelCount: requested.pixelCount
            ) else { return nil }
            return (role, CGSize(width: size.width, height: size.height))
        })
    }

    private func isCurrentOrientationApplication(
        _ state: CameraOrientationState,
        physicalOrientation: CameraPhysicalOrientation
    ) -> Bool {
        state.epoch == cameraOrientationState.epoch
            && physicalOrientation == appliedPhysicalDeviceOrientation
    }

    func updateVideoRotation(preferredOrientation: CameraInterfaceOrientation? = nil) {
        let orientation = effectiveInterfaceOrientation(preferredOrientation: preferredOrientation)
        let isLocked = orientationLock != .automatic || ((settings.mode == .video || settings.mode == .cinematic) && settings.horizonLockMode.isEnabled)
        guard !isRecording, recordingStartTask == nil, recordingFinalizeTask == nil, !captureTaskCoordinator.hasTask else {
            CameraDiagnostics.shared.record("camera_orientation_deferred_during_capture", fields: [
                "interface_orientation": orientation.rawValue,
                "rotation_angle": String(orientation.videoRotationAngle),
                "epoch": String(cameraOrientationState.epoch)
            ])
            return
        }
        guard orientation != cameraOrientationState.interfaceOrientation
            || isLocked != cameraOrientationState.isLocked
            || physicalDeviceOrientation != appliedPhysicalDeviceOrientation else { return }
        orientationEpoch &+= 1
        let state = CameraOrientationState(
            interfaceOrientation: orientation,
            epoch: orientationEpoch,
            isLocked: isLocked
        )
        cameraOrientationState = state
        appliedPhysicalDeviceOrientation = physicalDeviceOrientation
        videoRotationAngle = CGFloat(state.videoRotationAngle)
        CameraDiagnostics.shared.record("camera_orientation_applied", fields: [
            "interface_orientation": orientation.rawValue,
            "rotation_angle": String(state.videoRotationAngle),
            "epoch": String(state.epoch),
            "locked": String(state.isLocked)
        ])
        let physicalOrientation = appliedPhysicalDeviceOrientation
        Task { [weak self] in
            guard let self else { return }
            await applyVideoRotation(
                for: state,
                physicalOrientation: physicalOrientation
            )
        }
    }

    func syncLevelMonitor() {
        if levelMonitorNeeded { levelMonitor.start() } else { levelMonitor.stop() }
    }

    /// ACTFMT1027: the video aspect is chosen from the Aspect Ratio row stills already use.
    /// Choosing it also moves to the largest raster that has that aspect natively, so 16:9
    /// records 16:9 sensor pixels instead of a crop of the 4:3 raster.
    func setVideoAspectRatio(_ aspect: CameraAspectRatio) {
        guard settings.mode == .video, !settings.usesMultiCamSession, !isRecording, !isBusy,
              !isModeTransitioning, recordingStartTask == nil, recordingFinalizeTask == nil else { return }
        var updated = settings
        updated.aspectRatio = aspect
        if let deviceID = capability.activeVideoDeviceID {
            let pixels: (CameraFormat) -> Int64 = { Int64($0.width) * Int64($0.height) }
            let native = capability.formats.filter {
                $0.deviceID == deviceID && $0.maximumFrameRate.isFinite && $0.maximumFrameRate > 0
                    && $0.supportsStandardVideoColor(hdrEnabled: updated.hdrEnabled)
                    && VideoCombinationFormatPolicy.isNativeAspect(width: $0.width, height: $0.height, aspect: aspect)
            }
            if let best = native.max(by: {
                pixels($0) == pixels($1) ? $0.maximumFrameRate < $1.maximumFrameRate : pixels($0) < pixels($1)
            }) {
                updated.videoResolution = CaptureVideoResolution(width: best.width, height: best.height)
                if updated.frameRate <= 0 || updated.frameRate > best.maximumFrameRate {
                    updated.frameRate = best.maximumFrameRate
                }
            }
        }
        Self.saveVideoAspectRatio(aspect)
        CameraDiagnostics.shared.record("video_aspect_ratio_selected", fields: [
            "aspect": aspect.rawValue,
            "resolution": updated.videoResolution.rawValue,
            "frame_rate": String(updated.frameRate)
        ])
        applySettings(updated)
    }

    func setVideoCaptureFraming(_ value: VideoCaptureFraming) {
        guard settings.mode == .video, !isRecording, !isBusy, !isModeTransitioning,
              recordingStartTask == nil, recordingFinalizeTask == nil else { return }
        var updated = settings
        updated.videoCaptureFraming = value
        if value == .landscape { updated.aspectRatio = .fourByThree }
        applySettings(updated)
    }

    /// TORCHKEEP1108 (user, iPhone 18: the light went out on Horizon, stayed off while recording and came
    /// back after Stop; Multi Camera never lit): iOS can drop the torch when the session changes, so the
    /// saved level is applied again once the graph or the recording has settled.
    func reassertTorchAfterSessionChange(settleMilliseconds: Int = 0) {
        let snapshot = settings
        guard snapshot.torchLevel > 0, snapshot.mode.requiresVideoRecording else { return }
        Task { [weak self] in
            // Wait out the transition; a readiness from a mode already left must not relight the LED.
            for _ in 0..<40 where self?.isModeTransitioning == true { try? await Task.sleep(for: .milliseconds(50)) }
            if settleMilliseconds > 0 { try? await Task.sleep(for: .milliseconds(settleMilliseconds)) }
            guard let self, !isModeTransitioning, settings.mode == snapshot.mode else { return }
            // The level the user has now, not the one from before the wait.
            let level = settings.torchLevel
            guard level > 0 else { return }
            do {
                // TORCHDA1109: pick the service by the running graph. Shared-sensor Dual Aspect runs on captureService
                // but publishes the .dualAspect graph (iPhone 11 probe: level 1, no torch_call, LED off on re-entry).
                // Independent lenses have no torch.
                switch activeCaptureGraph {
                case .multiCam: try await multiCamService.setTorchLevel(level, side: .back)
                case .single: try await captureService.setTorchLevel(level)
                case .dualAspect:
                    guard !dualAspectIndependentGraphActive else { return }
                    try await captureService.setTorchLevel(level)
                case .none, .multiPhoto: return
                }
                let now = ProcessInfo.processInfo.systemUptime
                let repeated = lastTorchReassert.map { $0.graph == activeCaptureGraph && now - $0.uptime < 1.0 } ?? false
                lastTorchReassert = (activeCaptureGraph, now)
                if !repeated {
                    CameraDiagnostics.shared.record("torch_reasserted", fields: [
                        "mode": snapshot.mode.rawValue, "level": String(level), "graph": activeCaptureGraph.rawValue
                    ])
                }
            } catch {
                CameraDiagnostics.shared.record("torch_reassert_failed", fields: [
                    "mode": snapshot.mode.rawValue, "error": error.localizedDescription
                ])
            }
        }
    }

    func setOrientationLock(_ lock: CameraOrientationLock) {
        guard !isRecording, recordingStartTask == nil, recordingFinalizeTask == nil, orientationLock != lock else {
            return
        }
        orientationLock = lock
    }

    func sensorRotation(for role: MultiCameraRole) -> CameraSensorRotation {
        // FIX26-1028 (#12, #18): Multi Photo and Creator have no rotation menu; a value saved
        // earlier in another mode must not keep steering them.
        guard settings.mode != .multiPhoto, settings.mode != .creator else { return .automatic }
        return sensorRotations[role] ?? .automatic
    }

    func dualSensorRole(for pane: MultiCamPreviewPane) -> MultiCameraRole {
        let lensID = pane == .front ? settings.dualFrontLensID : settings.dualBackLensID
        let position = capability.lenses.first(where: { $0.id == lensID })?.position
            ?? (pane == .front ? .front : .back)
        return sensorRole(for: position, lensID: lensID)
    }

    func dualPaneRotation(for pane: MultiCamPreviewPane) -> CameraSensorRotation {
        guard settings.mode != .creator else { return .automatic }
        return dualPaneRotations[pane] ?? sensorRotation(for: dualSensorRole(for: pane))
    }

    func dualPaneRotationAngle(for pane: MultiCamPreviewPane) -> CGFloat {
        CGFloat(dualPaneRotation(for: pane).videoRotationAngle ?? Double(videoRotationAngle))
    }

    func setDualPaneRotation(_ rotation: CameraSensorRotation, pane: MultiCamPreviewPane) {
        guard !isRecording, !isBusy, recordingStartTask == nil else { return }
        dualPaneRotations[pane] = rotation
        if Self.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) {
            UserDefaults.standard.set(rotation.rawValue, forKey: "camera.multicam.rotation.\(pane.rawValue)")
        }
        orientationEpoch &+= 1
        let state = CameraOrientationState(
            interfaceOrientation: cameraOrientationState.interfaceOrientation,
            epoch: orientationEpoch,
            isLocked: cameraOrientationState.isLocked
        )
        cameraOrientationState = state
        let physical = appliedPhysicalDeviceOrientation
        Task { [weak self] in
            guard let self else { return }
            await applyVideoRotation(for: state, physicalOrientation: physical)
            guard isCurrentOrientationApplication(state, physicalOrientation: physical) else { return }
            orientationApplicationRevision &+= 1
        }
    }

    func previewRotationAngle(for role: MultiCameraRole) -> CGFloat {
        let fixedPhotoCanvas = settings.mode.isPhotoMode && orientationLock == .automatic
            && UIDevice.current.userInterfaceIdiom == .phone
        let automaticAngle = settings.mode == .video || settings.mode == .cinematic || fixedPhotoCanvas
            ? CameraCaptureService.portraitCanvasVideoPreviewAngle
            : Double(videoRotationAngle)
        if settings.usesUprightHorizonVideoRaster
            || (settings.mode == .video && settings.videoCaptureFraming == .landscape) {
            return CGFloat(automaticAngle)
        }
        return CGFloat(sensorRotation(for: role).videoRotationAngle ?? automaticAngle)
    }

    func setSensorRotation(_ rotation: CameraSensorRotation, for role: MultiCameraRole) {
        guard !isRecording,
              recordingStartTask == nil,
              recordingFinalizeTask == nil,
              !captureTaskCoordinator.hasTask else { return }
        var updated = sensorRotations
        updated[role] = rotation
        sensorRotations = updated
        let defaultsKey = Self.sensorRotationDefaultsKey(for: role)
        UserDefaults.standard.set(rotation.rawValue, forKey: defaultsKey)
        orientationEpoch &+= 1
        let state = CameraOrientationState(
            interfaceOrientation: cameraOrientationState.interfaceOrientation,
            epoch: orientationEpoch,
            isLocked: cameraOrientationState.isLocked
        )
        cameraOrientationState = state
        let physicalOrientation = appliedPhysicalDeviceOrientation
        let overrides = sensorRotationOverrides()
        Task { [weak self] in
            guard let self else { return }
            await applyVideoRotation(
                for: state,
                physicalOrientation: physicalOrientation,
                overrides: overrides
            )
            guard isCurrentOrientationApplication(state, physicalOrientation: physicalOrientation) else {
                return
            }
            orientationApplicationRevision &+= 1
        }
    }

    func multiPhotoResolution(for role: MultiCameraRole) -> CapturePhotoResolution {
        multiPhotoResolutions[role] ?? settings.photoResolution
    }

    func supportedMultiPhotoResolutions(for role: MultiCameraRole) -> [CapturePhotoResolution] {
        multiPhotoSupportedResolutions[role] ?? []
    }

    func setMultiPhotoResolution(_ resolution: CapturePhotoResolution, for role: MultiCameraRole) {
        guard !isRecording,
              recordingStartTask == nil,
              recordingFinalizeTask == nil,
              !captureTaskCoordinator.hasTask else { return }
        if let supported = multiPhotoSupportedResolutions[role],
           !supported.isEmpty,
           !supported.contains(resolution) { return }
        var updated = multiPhotoResolutions
        updated[role] = resolution
        multiPhotoResolutions = updated
        multiPhotoAppliedResolutions[role] = nil
        refreshMultiPhotoPreparedResolutions()
        CameraDiagnostics.shared.record("multi_photo_resolution_selected", fields: [
            "role": role.rawValue, "resolution": resolution.rawValue
        ])
        UserDefaults.standard.set(
            resolution.rawValue,
            forKey: Self.multiPhotoResolutionDefaultsKey(for: role)
        )
        Task { [weak self] in
            guard let self else { return }
            await applyMultiPhotoResolutionOverrides()
        }
    }

    func sensorRole(
        for position: CameraLensPosition,
        lensID: String?
    ) -> MultiCameraRole {
        guard position == .back else { return .front }
        let kind = lensID.flatMap { id in capability.lenses.first(where: { $0.id == id })?.kind }
        switch kind {
        case .ultraWide: return .backUltraWide
        case .telephoto: return .backTelephoto
        default: return .backWide
        }
    }

    func effectiveDeviceOrientation() -> UIDeviceOrientation {
        let interfaceOrientation: CameraInterfaceOrientation
        if isRecording || recordingStartTask != nil || recordingFinalizeTask != nil {
            interfaceOrientation = recordingOrientationState?.interfaceOrientation
                ?? cameraOrientationState.interfaceOrientation
        } else if captureTaskCoordinator.hasTask {
            interfaceOrientation = captureOrientationState?.interfaceOrientation
                ?? cameraOrientationState.interfaceOrientation
        } else {
            interfaceOrientation = effectiveInterfaceOrientation()
        }
        switch interfaceOrientation {
        case .portrait: return .portrait
        case .portraitUpsideDown: return .portraitUpsideDown
        case .landscapeLeft: return .landscapeRight
        case .landscapeRight: return .landscapeLeft
        }
    }

    private func effectiveInterfaceOrientation(
        preferredOrientation: CameraInterfaceOrientation? = nil
    ) -> CameraInterfaceOrientation {
        if let preferredOrientation {
            lastValidInterfaceOrientation = preferredOrientation
        } else if hasValidPhysicalDeviceOrientation {
            lastValidInterfaceOrientation = Self.cameraInterfaceOrientation(
                from: physicalDeviceOrientation
            )
        } else if let sceneOrientation = sceneInterfaceOrientation() {
            latestInterfaceOrientation = sceneOrientation
            lastValidInterfaceOrientation = sceneOrientation
        } else if let latestInterfaceOrientation {
            lastValidInterfaceOrientation = latestInterfaceOrientation
        } else if let deviceOrientation = deviceInterfaceOrientation() {
            latestInterfaceOrientation = deviceOrientation
            lastValidInterfaceOrientation = deviceOrientation
        }

        if (settings.singleCameraMode == .video || settings.mode == .cinematic || settings.usesMultiCamSession), settings.horizonLockMode.isEnabled {
            if horizonLockActivationOrientation == nil { horizonLockActivationOrientation = lastValidInterfaceOrientation }
            settings.horizonLockCaptureOrientation = horizonLockActivationOrientation
            return horizonLockActivationOrientation ?? lastValidInterfaceOrientation
        }
        switch orientationLock {
        case .portrait:
            return .portrait
        case .landscape:
            return lastValidInterfaceOrientation.isLandscape
                ? lastValidInterfaceOrientation
                : .landscapeRight
        case .automatic:
            return lastValidInterfaceOrientation
        }
    }
}
