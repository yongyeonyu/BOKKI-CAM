@preconcurrency import AVFoundation
import AudioToolbox
import CameraContracts
import CameraCore
import CameraHardwareKit
import CameraMediaProcessing
import CameraQualityRender
import LUTKit
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import Photos
import SensorEngine
import CameraModesKit
import CameraPreviewKit
import CameraSessionRuntime
import VideoModeRuntime
import VideoModes
import StillModes
import SingleCameraModeRuntime
import UniformTypeIdentifiers
import UIKit
import VideoToolbox
import os

// REFSPLIT2-1112: members of CameraCaptureService, moved out of CameraCaptureService.swift unchanged.

extension CameraCaptureService {
    nonisolated static func horizonLockFormatRequest(
        _ requested: ShotGuideCaptureSettings
    ) -> ShotGuideCaptureSettings {
        guard requested.singleCameraMode == .video, requested.videoResolution.isAutomatic else { return requested }
        // Auto normally prefers the largest sensor raster, including the
        // full-sensor format that cannot run Horizon Lock on this device.
        // Use 1080p for Auto + Horizon; Off restores normal Auto selection.
        var result = requested
        result.videoResolution = .hd1080
        if !result.frameRate.isFinite || result.frameRate <= 0 {
            result.frameRate = 30
        }
        return result
    }

    nonisolated static func horizonPipelineReady(
        renderedFrames: Int, audioRequired: Bool, inputChannels: Int,
        sampleRate: Double, recordingAudioMode: Bool,
        cinematicMode: Bool = false,
        automaticAudioSession: Bool = false,
        recentValidAudioSample: Bool = false,
        nativePassthroughFrames: Int = 0
    ) -> Bool {
        max(renderedFrames, nativePassthroughFrames) >= 3 && (!audioRequired
            || (inputChannels > 0 && sampleRate.isFinite && sampleRate > 0
                && (recordingAudioMode
                    || (cinematicMode && automaticAudioSession && recentValidAudioSample))))
    }

    func configureHorizonAudioSession(for settings: ShotGuideCaptureSettings) throws {
        releaseOwnedBluetoothAudioSessionIfNeeded()
        if AirPodsTrackRecorder.shared.isActive {
            session.usesApplicationAudioSession = true
            session.automaticallyConfiguresApplicationAudioSession = false
            return
        }
        let required = settings.singleCameraMode == .video && settings.horizonLockMode.isEnabled
            && settings.includeAudio
            && CameraHardwareDiscovery.authorizationState(for: .audio) == .authorized
        guard required else {
            releaseHorizonAudioSession()
            return
        }
        // The data-output graph has no movie output to maintain AVFoundation's
        // automatic recording mode. One owner configures/activates shared audio.
        session.usesApplicationAudioSession = true
        session.automaticallyConfiguresApplicationAudioSession = false
        let audio = AVAudioSession.sharedInstance()
        if ownsHorizonAudioSession, audio.category == .playAndRecord,
           audio.mode == .videoRecording, audio.inputNumberOfChannels > 0 { return }
        do {
            try audio.setCategory(.playAndRecord, mode: .videoRecording,
                                  options: [.defaultToSpeaker, .allowBluetoothHFP])
            try audio.setActive(true)
            ownsHorizonAudioSession = true
            CameraDiagnostics.shared.record("horizon_audio_session_activated", fields: [
                "category": audio.category.rawValue,
                "mode": audio.mode.rawValue,
                "input_channels": String(audio.inputNumberOfChannels),
                "sample_rate": String(audio.sampleRate),
                "automatic_capture_audio": String(session.automaticallyConfiguresApplicationAudioSession)
            ])
        } catch {
            // setCategory can succeed before activation fails; return ownership
            // to capture even on this partial setup path.
            try? audio.setActive(false, options: .notifyOthersOnDeactivation)
            session.automaticallyConfiguresApplicationAudioSession = true
            ownsHorizonAudioSession = false
            CameraDiagnostics.shared.record(error: error, event: "horizon_audio_session_activation_failed")
            throw error
        }
    }

    func releaseHorizonAudioSession() {
        guard ownsHorizonAudioSession, !AirPodsTrackRecorder.shared.isActive else { return }
        defer {
            ownsHorizonAudioSession = false
            session.automaticallyConfiguresApplicationAudioSession = true
        }
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            CameraDiagnostics.shared.record("horizon_audio_session_released")
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "horizon_audio_session_release_failed")
        }
    }

    /// MODSPD2901: the preview is published as soon as the session runs; the
    /// Horizon Lock pipeline converges in the background. Recording still
    /// awaits `waitForHorizonLockReadiness()` itself, and a pipeline that never
    /// converges takes the same runtime-failure path (Horizon Lock turned off).
    func cancelHorizonLockReadinessWatch() {
        horizonLockReadinessWatch?.cancel()
        horizonLockReadinessWatch = nil
    }

    func beginHorizonLockReadinessWatch() {
        cancelHorizonLockReadinessWatch()
        guard (currentSettings.singleCameraMode == .video || currentSettings.mode == .cinematic),
              currentSettings.horizonLockMode.isEnabled,
              let processor = horizonLockProcessor else { return }
        horizonLockReadinessWatch = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.waitForHorizonLockReadiness()
            } catch is CancellationError {
            } catch CaptureError.cancelled {
            } catch {
                await self.reportHorizonLockReadinessFailure(error, processor: processor)
            }
        }
    }

    private func reportHorizonLockReadinessFailure(
        _ error: Error,
        processor: HorizonLockFrameProcessor
    ) {
        guard horizonLockProcessor === processor, horizonLockRecorder == nil else { return }
        CameraDiagnostics.shared.record(error: error, event: "horizon_lock_readiness_failed_after_preview")
        horizonLockFailureObserver?(error.localizedDescription)
    }

    private func waitForHorizonLockReadiness() async throws {
        guard (currentSettings.singleCameraMode == .video || currentSettings.mode == .cinematic), currentSettings.horizonLockMode.isEnabled,
              let processor = horizonLockProcessor else { return }
        for _ in 0..<200 {
            try Task.checkCancellation()
            guard horizonLockProcessor === processor else {
                throw CaptureError.cancelled
            }
            switch processor.readiness {
            case .ready:
                let audio = AVAudioSession.sharedInstance()
                if Self.horizonPipelineReady(
                    renderedFrames: processor.renderedFrameCount,
                    audioRequired: currentSettings.includeAudio && currentAudioInput != nil,
                    inputChannels: audio.inputNumberOfChannels,
                    sampleRate: audio.sampleRate,
                    recordingAudioMode: AirPodsTrackRecorder.shared.isActive
                        ? (audioWaveformMeter?.hasRecentValidSample(within: 1.5) ?? false)
                        : audio.mode == .videoRecording,
                    cinematicMode: currentSettings.mode == .cinematic,
                    automaticAudioSession: session.usesApplicationAudioSession
                        && session.automaticallyConfiguresApplicationAudioSession,
                    recentValidAudioSample: audioWaveformMeter?.hasRecentValidSample(within: 1.5) ?? false,
                    nativePassthroughFrames: processor.nativePassthroughFrameCount
                ) {
                    CameraDiagnostics.shared.record("horizon_lock_pipeline_ready", fields: [
                        "mode": currentSettings.horizonLockMode.rawValue,
                        "rendered_frames": String(processor.renderedFrameCount),
                        "native_passthrough_frames": String(processor.nativePassthroughFrameCount),
                        "audio_channels": String(audio.inputNumberOfChannels),
                        "audio_sample_rate": String(audio.sampleRate),
                        "automatic_audio_session": String(session.usesApplicationAudioSession
                            && session.automaticallyConfiguresApplicationAudioSession),
                        "recent_valid_audio_sample": String(audioWaveformMeter?.hasRecentValidSample(within: 1.5) ?? false),
                        "audio_owned": String(ownsHorizonAudioSession)
                    ])
                    return
                }
            case .failed: throw HorizonLockProcessingError.motionStartFailed
            case .unavailable: throw HorizonLockProcessingError.motionUnavailable
            case .stopped: throw CaptureError.cancelled
            case .starting: break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        let audio = AVAudioSession.sharedInstance()
        let automaticAudioSession = session.usesApplicationAudioSession
            && session.automaticallyConfiguresApplicationAudioSession
        let recentValidAudioSample = audioWaveformMeter?.hasRecentValidSample(within: 1.5) ?? false
        CameraDiagnostics.shared.record("horizon_lock_pipeline_not_ready", fields: [
            "motion": String(describing: processor.readiness),
            "rendered_frames": String(processor.renderedFrameCount),
            "native_passthrough_frames": String(processor.nativePassthroughFrameCount),
            "audio_channels": String(audio.inputNumberOfChannels),
            "audio_mode": audio.mode.rawValue,
            "capture_mode": currentSettings.mode.rawValue,
            "audio_required": String(currentSettings.includeAudio && currentAudioInput != nil),
            "automatic_audio_session": String(automaticAudioSession),
            "recent_valid_audio_sample": String(recentValidAudioSample),
            "audio_owned": String(ownsHorizonAudioSession)
        ])
        throw CaptureError.captureFailed("Horizon Lock video/audio pipeline did not become ready.")
    }

    func setHorizonLockFailureObserver(
        _ observer: (@Sendable (String) -> Void)?
    ) {
        horizonLockFailureObserver = observer
    }

    func setSystemEndedRecordingObserver(_ observer: (@Sendable () -> Void)?) {
        systemEndedRecordingObserver = observer
    }

    func setAudioWaveformMeter(_ meter: AudioWaveformMeter) {
        audioWaveformMeter = meter
        configureAudioWaveformDelegate()
    }

    func prepareMicrophoneRoutes() async -> MicrophoneReadinessReport {
        let authorization = await CameraHardwareDiscovery.requestAuthorization(for: .audio)
        let input = authorization == .authorized
            ? CameraHardwareDiscovery.makeDefaultAudioInput()
            : nil
        preparedAudioInput = input
        microphoneReadinessReport = CameraHardwareDiscovery.microphoneReadiness(
            input: input,
            authorization: authorization
        )
        let deviceName = input?.device.localizedName ?? "unavailable"
        CameraDiagnostics.shared.record("microphone_routes_prepared", fields: [
            "device": deviceName,
            "readback": microphoneReadinessReport.readbackValue
        ])
        return microphoneReadinessReport
    }

    /// REVTOP1027: whether the take used the enhanced built-in microphone pair; voice isolation
    /// follows it automatically.
    func usesEnhancedMicrophoneRoute() -> Bool {
        // EXTMIC1104: the policy also calls aux + system and AirPods + system "enhanced", but only
        // one input is captured there. Voice isolation must not touch an external stereo take.
        guard let route = appliedMicrophoneRoute, route.enhanced else { return false }
        return route.kind == .front || route.kind == .back
    }

    func currentCapability() -> CaptureCapability {
        refreshedActiveCapability()
    }

    func currentCaptureSettings() -> ShotGuideCaptureSettings {
        currentSettings
    }

    func currentLifecycle() -> CaptureLifecycle {
        lifecycle
    }

    func capturePhoto(
        settings: ShotGuideCaptureSettings? = nil,
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        horizonRollRadians: Double? = nil,
        defersPortraitEffects: Bool = false,
        // PHSAVE1025: stage the payload and return; the caller commits after
        // the shutter is released. Default keeps every other caller synchronous.
        deferPhotoSave: Bool = false,
        // TFIX1026A: the caller knows whether it will render the LUT, crop the
        // aspect or level the horizon. Deferred photo delivery would hand those
        // pixels back to the system, so the decision has to arrive before the
        // session transaction.
        bakesEffects: Bool = false,
        // SHUTFREE1101: called when the exposure is done; processing and saving continue after it.
        onShutterReleased: (@Sendable () -> Void)? = nil
    ) async throws -> CaptureResult {
        let photoPipelineStarted = ProcessInfo.processInfo.systemUptime
        pendingHorizonPhotoRoll = horizonRollRadians
        bakesPhotoEffects = bakesEffects
        let previousSettings = currentSettings
        var requested = settings ?? currentSettings
        guard authorizationState() == .authorized else {
            throw error(for: authorizationState())
        }
        guard !requested.mode.requiresVideoRecording else {
            throw CaptureError.unsupported("Not in Photo mode")
        }
        // Preserve the latest interactive focus/exposure points when a
        // caller passes a settings snapshot that predates the tap gesture.
        requested.focusPoint = requested.focusPoint ?? currentSettings.focusPoint
        requested.exposurePoint = requested.exposurePoint ?? currentSettings.exposurePoint
        currentSettings = requested
        if requested.livePhotoEnabled {
            if await requestMicrophoneAuthorization() {
                try addAudioInputIfNeeded()
            }
        }
        let graphMatches = activeGraph == CaptureGraphDescriptor.forSettings(requested)
        let requestedDeviceID = requested.mode == .photo
            ? resolveDevice(for: requested)?.device.uniqueID : requested.lensID
        let inputMatches = currentVideoInput?.device.position == (requested.position == .front ? .front : .back)
            && (requestedDeviceID == nil || currentVideoInput?.device.uniqueID == requestedDeviceID)
        let needsConfiguration = !isConfigured
            || !graphMatches
            || !inputMatches
            || previousSettings.mode != requested.mode
            || previousSettings.lensID != requested.lensID
            || previousSettings.photoResolution != requested.photoResolution
            || previousSettings.photoCodec != requested.photoCodec
            || previousSettings.wantsNaturalPhoto != requested.wantsNaturalPhoto
            || previousSettings.livePhotoEnabled != requested.livePhotoEnabled
            || previousSettings.hdrEnabled != requested.hdrEnabled
            // TFIX1026A: the deferred-delivery switch can only change with the
            // session transaction, so a change in what we bake has to reconfigure.
            // SAVEHW1101: without deferred delivery there is no switch to change, so no rebuild.
            || (configuredBakesPhotoEffects != bakesPhotoEffects && photoOutput.sgAutoDeferredPhotoDeliverySupported)
        CameraDiagnostics.shared.record("photo_shutter_configuration", fields: [
            "rebuild": String(needsConfiguration), "graph_matches": String(graphMatches), "input_matches": String(inputMatches),
            "bakes": "\(configuredBakesPhotoEffects)>\(bakesPhotoEffects)",
            "resolution_changed": String(previousSettings.photoResolution != requested.photoResolution)
        ])
        let configureStarted = ProcessInfo.processInfo.systemUptime
        if needsConfiguration {
            // SHUTFREE1101: earlier photos may still be processing; a rebuilt graph would cut them off.
            await waitForPhotosInFlight()
            bakesPhotoEffects = bakesEffects
            // TFIX1026A: `configuredBakesPhotoEffects` is latched by
            // `configureSession`, so it always reflects the committed graph.
            try configureSession(for: requested)
            // FIRSTGAP1209: a graph rebuilt at the shutter has nothing prepared, and the first-shot hold reads
            // the prepare clock; without this the clock still held the launch-time prepare and the hold was 0.
            prepareStillPhotoSettings(for: requested)
        } else if let device = currentVideoInput?.device {
            // Keep a shutter press from rebuilding the graph, while still
            // applying the latest zoom, focus, exposure and torch controls.
            try configureDevice(device, for: requested)
        }
        guard session.isRunning else { throw CaptureError.notConfigured }

        if requested.timerDuration > 0 {
            lifecycle = .countdown
            let nanoseconds = UInt64(max(0, requested.timerDuration) * 1_000_000_000)
            try await Task.sleep(nanoseconds: nanoseconds)
        }

        lifecycle = .capturingPhoto
        // FIRST12MP1204: a 48 MP first shot came back as 12 MP on iPhone 18 Pro Max when it was
        // asked for right as focus and exposure finished moving (0 ms 4 of 4, 150 ms or more 0 of 16).
        let firstStill = awaitsFirstStillAfterStart
        awaitsFirstStillAfterStart = false
        let maximum = photoOutput.maxPhotoDimensions
        let pixels = Int(maximum.width) * Int(maximum.height)
        // FIRST24MP1205: a 24 MP first shot taken within about a second of the last photo output
        // prepare after launch came back as 12 MP on iPhone 18 Pro Max (under 1,000 ms: 33 of 43,
        // latest failure 977 ms; 1,013 ms or more: 0 of 21). Later shots were 24 MP. First shot only,
        // waiting until 1.2 s after that prepare started.
        var startupHoldMilliseconds = 0.0
        // FIRSTGAP1209: a hold or settle that is cancelled or fails must not leave the camera in `.capturingPhoto`.
        let settleStarted: TimeInterval
        let settleMilliseconds: Double
        let holdsForFullSize: Bool
        do {
            if firstStill, pixels > 13_000_000, pixels < 30_000_000 {
                let prepared = Self.photoPrepareClock.withLock { $0.started }
                if prepared > 0 {
                    startupHoldMilliseconds = min(1_200, max(0, 1_200 - (ProcessInfo.processInfo.systemUptime - prepared) * 1_000))
                    if startupHoldMilliseconds > 0 {
                        try await Task.sleep(nanoseconds: UInt64(startupHoldMilliseconds * 1_000_000))
                    }
                }
            }
            settleStarted = ProcessInfo.processInfo.systemUptime
            let waitedToSettle = try await settleFocusAndExposure(for: requested)
            settleMilliseconds = (ProcessInfo.processInfo.systemUptime - settleStarted) * 1_000
            holdsForFullSize = firstStill && waitedToSettle && pixels >= 30_000_000
            if holdsForFullSize { try await Task.sleep(nanoseconds: 250_000_000) }
        } catch {
            lifecycle = .ready
            throw error
        }
        CameraDiagnostics.shared.record("photo_shutter_settled", fields: [
            "configure_ms": String(format: "%.0f", (settleStarted - configureStarted) * 1_000),
            "settle_ms": String(format: "%.0f", settleMilliseconds),
            "held": String(holdsForFullSize), "first": String(firstStill),
            "startup_hold_ms": String(format: "%.0f", startupHoldMilliseconds),
            "adjusting_focus": String(currentVideoInput?.device.isAdjustingFocus ?? false),
            "adjusting_exposure": String(currentVideoInput?.device.isAdjustingExposure ?? false),
            "readiness": String(photoOutput.captureReadiness.rawValue)
        ])
        let metadataSnapshot = enrichedMetadataSnapshot(
            metadataSnapshot,
            settings: requested
        )
        let result: CaptureResult
        do {
            result = embedPhotoMetadata(
                in: try await performPhotoCapture(requested, defersPortraitEffects: defersPortraitEffects,
                                                  lateMetadata: metadataSnapshot,
                                                  onShutterReleased: onShutterReleased),
                snapshot: metadataSnapshot,
                codec: requested.photoCodec
            )
        } catch {
            lifecycle = .failed
            throw error
        }
        lifecycle = .ready

        guard requested.saveToPhotos, let data = result.data else { return result }
        var savedResult = result
        let hasProcessedDerivative = result.metadata["focusStackCaptureExecuted"] == "true"
            || result.metadata["shotguideDepthBokehApplied"] == "true"
            || result.metadata["portraitLightingApplied"] == "true"
            || result.metadata["shotguideAspectRatio"] != nil
        let photoSave: (saved: Bool, identifier: String?)
        var pendingSave: PhotoSaveHandle?
        if requested.outputStoragePolicy == .originalAndProcessed,
           hasProcessedDerivative,
           let nativeData = result.photoPayload?.imageData,
           nativeData != data {
            let nativeEmbeddingStarted = ProcessInfo.processInfo.systemUptime
            let nativeEmbedded = metadataSnapshot.embeddingImageMetadata(in: nativeData,
                codec: requested.photoCodec) ?? nativeData
            let nativeEmbeddingMilliseconds = (ProcessInfo.processInfo.systemUptime - nativeEmbeddingStarted) * 1_000
            let saves = try await savePhotoPairToLibrary(
                original: nativeEmbedded,
                processed: applyingRecordedStamp(data, metadata: result.metadata),
                pairedVideoURL: result.pairedVideoURL,
                metadataSnapshot: metadataSnapshot
            )
            let nativeSave = saves[0]
            photoSave = saves[1]
            var metadata = result.metadata
            metadata["photoNativeMetadataEmbeddingMilliseconds"] = String(nativeEmbeddingMilliseconds)
            metadata["nativeOriginalSavedToPhotos"] = String(nativeSave.saved)
            if let identifier = nativeSave.identifier {
                metadata["nativeOriginalPhotoLibraryIdentifier"] = identifier
            }
            savedResult = result.replacing(
                metadata: metadata
            )
        } else if deferPhotoSave {
            // PHSAVE1025: the payload is on disk and its journal is written, so
            // it survives termination. Only the Photos transaction is left, and
            // the shutter must not wait for it.
            pendingSave = try await stagePhotoToLibrary(
                data,
                pairedVideoURL: result.pairedVideoURL,
                isDeferredProxy: result.metadata["resourceType"] == "photoProxy",
                metadataSnapshot: metadataSnapshot
            )
            photoSave = (saved: false, identifier: nil)
        } else {
            photoSave = try await savePhotoToLibraryWithIdentifier(
                applyingRecordedStamp(data, metadata: result.metadata),
                pairedVideoURL: result.pairedVideoURL,
                isDeferredProxy: result.metadata["resourceType"] == "photoProxy",
                metadataSnapshot: metadataSnapshot
            )
        }
        savedResult.savedToPhotos = photoSave.saved
        savedResult.pendingSave = pendingSave
        if let identifier = photoSave.identifier {
            var metadata = savedResult.metadata
            metadata["photoLibraryIdentifier"] = identifier
            savedResult = CaptureResult(
                kind: savedResult.kind,
                data: savedResult.data,
                fileURL: savedResult.fileURL,
                pairedVideoURL: savedResult.pairedVideoURL,
                mode: savedResult.mode,
                capturedAt: savedResult.capturedAt,
                metadata: metadata,
                photoPayload: savedResult.photoPayload,
                savedToPhotos: savedResult.savedToPhotos,
                pendingSave: savedResult.pendingSave
            )
        }
        var timedMetadata = savedResult.metadata
        timedMetadata["photoServiceTotalMilliseconds"] = String(
            (ProcessInfo.processInfo.systemUptime - photoPipelineStarted) * 1_000
        )
        return CaptureResult(kind: savedResult.kind, data: savedResult.data,
            fileURL: savedResult.fileURL, pairedVideoURL: savedResult.pairedVideoURL,
            mode: savedResult.mode, capturedAt: savedResult.capturedAt,
            metadata: timedMetadata, photoPayload: savedResult.photoPayload,
            savedToPhotos: savedResult.savedToPhotos,
            pendingSave: savedResult.pendingSave)
    }

    /// PHOTO48FIRST1126: changes deferred delivery ahead of the shutter. Only the photo output's
    /// switches move; a shutter press that still finds a difference rebuilds the graph as before.
    func syncPhotoBakesEffects(_ bakes: Bool) async {
        guard !movieOutput.isRecording, horizonLockRecorder == nil, timeLapseRecorder == nil else { return }
        photoBakeSyncRequest &+= 1
        let request = photoBakeSyncRequest
        await waitForPhotosInFlight()
        // Waiters resume in no set order; only the newest request may answer.
        guard request == photoBakeSyncRequest else { return }
        // A shot in progress owns the flag (it decides how that shot is saved); the controller asks again after it.
        guard lifecycle != .countdown, lifecycle != .capturingPhoto, photoRequests.isEmpty else { return }
        // Kept even with no session to switch yet: the next session transaction reads it (the app's launch).
        bakesPhotoEffects = bakes
        // Re-read after the wait: a shutter, a mode change or a take may have configured the session since.
        guard isConfigured, currentSettings.mode == .photo || currentSettings.mode == .portrait,
              session.outputs.contains(photoOutput), photoOutput.sgAutoDeferredPhotoDeliverySupported,
              configuredBakesPhotoEffects != bakes else { return }
        session.beginConfiguration()
        configurePhotoQualityPipeline(for: currentSettings)
        do {
            try Self.commitCatchingObjCException(session)
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "photo_bake_switch_failed")
            return
        }
        configuredBakesPhotoEffects = bakesPhotoEffects
        CameraDiagnostics.shared.record("photo_bake_switch_applied", fields: [
            "bakes": String(bakesPhotoEffects), "mode": currentSettings.mode.rawValue,
            "deferred": String(photoOutput.sgAutoDeferredPhotoDeliveryEnabled),
            "maximum": "\(photoOutput.maxPhotoDimensions.width)x\(photoOutput.maxPhotoDimensions.height)"
        ])
        prepareStillPhotoSettings(for: currentSettings)
        // FIRSTGAP1209: the bake switch rebuilds the photo pipeline and prepares it again, so the next shot is a
        // first shot for that pipeline: a 24 MP shot within about a second of this prepare waits like one after a start.
        awaitsFirstStillAfterStart = true
    }

    func capturePhotoWhileRecording(
        saveToPhotos: Bool? = nil,
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        // TFIX1026A: a still taken during a take shares the take's session, so
        // this only records the intent — the take configured the switch already.
        bakesEffects: Bool = false
    ) async throws -> CaptureResult {
        guard recordingSettings?.mode != .timeLapse else {
            throw CaptureError.unsupported("Photo during time-lapse recording")
        }
        bakesPhotoEffects = bakesEffects
        guard movieOutput.isRecording || horizonLockRecorder != nil,
              let recordingSettings else {
            throw CaptureError.notRecording
        }
        var requested = recordingSettings
        if let saveToPhotos { requested.saveToPhotos = saveToPhotos }
        requested.timerDuration = 0
        requested.livePhotoEnabled = false
        requested.flashMode = .off
        let metadataSnapshot = enrichedMetadataSnapshot(
            metadataSnapshot,
            settings: requested
        )
        let result = embedPhotoMetadata(
            in: try await performPhotoCapture(requested, allowsFocusStack: false,
                                              lateMetadata: metadataSnapshot),
            snapshot: metadataSnapshot,
            codec: requested.photoCodec
        )
        guard requested.saveToPhotos, let data = result.data else { return result }
        var savedResult = result
        savedResult.savedToPhotos = try await savePhotoToLibrary(
            data,
            pairedVideoURL: nil,
            isDeferredProxy: result.metadata["resourceType"] == "photoProxy",
            metadataSnapshot: metadataSnapshot
        )
        return savedResult
    }

    func captureBurst(
        settings: ShotGuideCaptureSettings? = nil,
        count: Int = 10,
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        bakesEffects: Bool = false
    ) async throws -> [CaptureResult] {
        var requested = settings ?? currentSettings
        guard !requested.mode.requiresVideoRecording else {
            throw CaptureError.unsupported("Not in Photo mode")
        }
        bakesPhotoEffects = bakesEffects
        requested.livePhotoEnabled = false
        requested.timerDuration = 0
        pendingHorizonPhotoRoll = nil
        try configureSession(for: requested)
        let metadataSnapshot = enrichedMetadataSnapshot(
            metadataSnapshot,
            settings: requested
        )
        var results: [CaptureResult] = []
        lifecycle = .capturingPhoto
        // FIRSTGAP1209: the burst is the first shot after the rebuild above; the next single shot is not.
        awaitsFirstStillAfterStart = false
        defer {
            if lifecycle == .capturingPhoto {
                lifecycle = .ready
            }
        }
        for _ in 0..<min(max(count, 2), 20) {
            try Task.checkCancellation()
            var result = embedPhotoMetadata(
                in: try await performPhotoCapture(
                    requested,
                    prioritization: .speed,
                    allowsFocusStack: false,
                    lateMetadata: metadataSnapshot
                ),
                snapshot: metadataSnapshot,
                codec: requested.photoCodec
            )
            if requested.saveToPhotos, let data = result.data {
                result.savedToPhotos = try await savePhotoToLibrary(
                    data,
                    pairedVideoURL: nil,
                    isDeferredProxy: result.metadata["resourceType"] == "photoProxy",
                    metadataSnapshot: metadataSnapshot
                )
            }
            results.append(result)
        }
        return results
    }

    func saveProcessedPhoto(
        _ data: Data,
        mode: CameraMode,
        metadata: [String: String],
        photoPayload: PhotoCapturePayload? = nil,
        saveToPhotos: Bool? = nil,
        codec: CapturePhotoCodec? = nil,
        metadataSnapshot: CaptureMetadataSnapshot? = nil
    ) async throws -> CaptureResult {
        let settings = currentSettings
        // COLORREF1118: `data` came out of a look render; the reference that render wrote (applied to
        // the pixels) wins over the capture's unapplied one, and a regional look writes none.
        let metadataSnapshot = enrichedMetadataSnapshot(
            metadataSnapshot,
            settings: settings
        ).addingMediaFields(metadata).gradedOutput(fields: metadata, renderedData: data)
        let embeddedData = metadataSnapshot.embeddingImageMetadata(
            in: data,
            codec: codec ?? settings.photoCodec
        ) ?? data
        var result = CaptureResult(
            kind: .photo,
            data: embeddedData,
            mode: mode,
            capturedAt: metadataSnapshot.capturedAt,
            metadata: metadata.merging(metadataSnapshot.mediaFields) { current, _ in current },
            photoPayload: photoPayload
        )
        if saveToPhotos ?? currentSettings.saveToPhotos {
            try Task.checkCancellation()
            result.savedToPhotos = try await savePhotoToLibrary(
                embeddedData,
                pairedVideoURL: nil,
                isDeferredProxy: false,
                metadataSnapshot: metadataSnapshot
            )
        }
        return result
    }

    private func performPhotoCapture(
        _ settings: ShotGuideCaptureSettings,
        prioritization: AVCapturePhotoOutput.QualityPrioritization = .quality,
        allowsFocusStack: Bool = true,
        defersPortraitEffects: Bool = false,
        lateMetadata: CaptureMetadataSnapshot? = nil,
        onShutterReleased: (@Sendable () -> Void)? = nil
    ) async throws -> CaptureResult {
        let horizonRoll = pendingHorizonPhotoRoll
        guard session.isRunning else { throw CaptureError.notConfigured }
        let focusPlan = makeFocusStackPlan(settings: settings)
        if allowsFocusStack,
           prioritization == .quality,
           FocusStackCapturePolicy.shouldExecute(
               mode: settings.mode,
               // NATRAW1121: a Natural photo is one RAW frame; a focus stack is several processed ones.
               usesRawPhotoCodec: settings.photoCodec == .raw || settings.wantsNaturalPhoto,
               livePhotoEnabled: settings.livePhotoEnabled,
               flashModeIsOff: settings.flashMode == .off,
               plan: focusPlan,
               readCameraCapabilities: {
                   guard let device = self.currentVideoInput?.device else { return nil }
                   let supportsLockedFocus = device.isFocusModeSupported(.locked)
                   return FocusStackCapturePolicy.CameraCapabilities(
                       supportsLockedFocus: supportsLockedFocus,
                       supportsCustomLensPosition: supportsLockedFocus
                           && device.isLockingFocusWithCustomLensPositionSupported
                   )
               }
           ) {
            let stacked = try await performFocusStackCapture(settings, plan: focusPlan, lateMetadata: lateMetadata)
            onShutterReleased?()
            return finalizedPhotoResult(stacked, settings: settings, defersPortraitEffects: defersPortraitEffects,
                                        horizonRoll: horizonRoll)
        }
        let native = try await performNativePhotoCapture(
            settings,
            prioritization: prioritization,
            focusStackPlan: focusPlan,
            lateMetadata: lateMetadata,
            onShutterReleased: onShutterReleased
        )
        return finalizedPhotoResult(native, settings: settings, defersPortraitEffects: defersPortraitEffects,
                                    horizonRoll: horizonRoll)
    }

    private func performNativePhotoCapture(
        _ settings: ShotGuideCaptureSettings,
        prioritization: AVCapturePhotoOutput.QualityPrioritization,
        focusStackPlan: FocusStackPlan,
        lateMetadata: CaptureMetadataSnapshot? = nil,
        onShutterReleased: (@Sendable () -> Void)? = nil
    ) async throws -> CaptureResult {
        let nativeCaptureStarted = ProcessInfo.processInfo.systemUptime
        let livePhotoURL = settings.livePhotoEnabled && photoOutput.isLivePhotoCaptureEnabled
            ? FileManager.default.temporaryDirectory.appendingPathComponent("ShotGuide-Live-\(UUID().uuidString).mov")
            : nil
        // NATRAW1121: `.speed` is how a burst asks, and a burst stays on the standard pipeline.
        let naturalPlan = naturalPhotoPlan(for: settings, isBurst: prioritization == .speed)
        if settings.wantsNaturalPhoto, let fallback = naturalPlan.fallback {
            CameraDiagnostics.shared.record("natural_photo_fallback", fields: [
                "reason": fallback.rawValue,
                "device_type": currentVideoInput?.device.deviceType.rawValue ?? "none",
                "raw_formats": String(photoOutput.availableRawPhotoPixelFormatTypes.count)
            ])
            if let message = fallback.userMessage { CameraUserNotice.post(message) }
        }
        let naturalOriginal = NaturalOriginalBox()
        let photoSettings = try makePhotoSettings(
            for: settings,
            livePhotoURL: naturalPlan.isNatural ? nil : livePhotoURL,
            prioritization: prioritization,
            naturalBayerFormat: naturalPlan.pixelFormat
        )
        // SHUSIL1006: retain the actual native request, so a quiet Portrait
        // render is not mistaken for a different shutter policy or photo size.
        let shutterReadback = [
            "photoNativeRequestID": String(photoSettings.uniqueID),
            "photoShutterSoundRequested": "true",
            "photoShutterSoundSupported": String(photoOutput.isShutterSoundSuppressionSupported),
            "photoShutterSoundEnabled": String(photoSettings.isShutterSoundSuppressionEnabled),
            "photoLivePhotoRequested": String(settings.livePhotoEnabled),
            "photoLivePhotoActive": String(photoSettings.livePhotoMovieFileURL != nil),
            "photoShutterLightingEffect": settings.mode == .portrait
                ? settings.portraitLightingEffect.rawValue : "not_applicable",
            "photoNativeRequestedWidth": String(photoSettings.maxPhotoDimensions.width),
            "photoNativeRequestedHeight": String(photoSettings.maxPhotoDimensions.height),
            "photoNativeQualityPrioritization": String(photoSettings.photoQualityPrioritization.rawValue)
        ]
        // IP11NIGHT1101: on iPhone 11 Pro a shot started while another was still being fully processed
        // (a stamped or LUT shot, which cannot use Apple's deferred delivery) was exposed and then never
        // delivered: no photo, no error, no late arrival. Measured on A13 only; iPhone 18 Pro Max overlaps
        // such shots without loss. `captureReadiness` stays ready throughout, so the wait is on our own count.
        if Self.serializesFullyProcessedShots, !photoOutput.sgAutoDeferredPhotoDeliveryEnabled, !photoRequests.isEmpty {
            let waitStarted = ProcessInfo.processInfo.systemUptime
            while !photoRequests.isEmpty,
                  ProcessInfo.processInfo.systemUptime - waitStarted < Double(Self.photoCaptureTimeoutNanoseconds) / 1e9 {
                try await Task.sleep(for: .milliseconds(5))
            }
            CameraDiagnostics.shared.record("photo_waited_for_previous_shot", fields: [
                "milliseconds": String(Int((ProcessInfo.processInfo.systemUptime - waitStarted) * 1_000)),
                "in_flight": String(photoRequests.count)
            ])
        }
        let capturedAt = Date()
        let requestID = photoSettings.uniqueID
        let result: CaptureResult = try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                let delegate = PhotoCaptureDelegate(
                    settings: settings,
                    livePhotoURL: livePhotoURL,
                    capturedAt: capturedAt,
                    lensPosition: currentVideoInput?.device.lensPosition,
                    focusStackPlan: focusStackPlan,
                    naturalDevelop: naturalPlan.isNatural ? settings.naturalDevelopSettings : nil,
                    naturalOriginal: naturalOriginal,
                    onCaptured: onShutterReleased
                ) { [weak self] result in
                    Task { await self?.completePhotoCapture(result, id: requestID) }
                }
                let timeout = Task.detached(priority: .userInitiated) { [weak self] in
                    do {
                        try await Task.sleep(nanoseconds: Self.photoCaptureTimeoutNanoseconds)
                    } catch {
                        return
                    }
                    guard !Task.isCancelled else { return }
                    await self?.photoCaptureTimedOut(id: requestID)
                }
                photoRequests[requestID] = PhotoRequest(delegate: delegate, continuation: continuation, timeout: timeout,
                    savesLateDelivery: settings.saveToPhotos || bakesPhotoEffects,
                    lateMetadata: lateMetadata, codec: settings.photoCodec)
                // PHAPQ01010: count native shutter submissions independently of Photos outputs.
                CameraDiagnostics.shared.record("photo_native_request_begin", fields: [
                    "request_id": String(photoSettings.uniqueID),
                    "mode": settings.mode.rawValue,
                    "focus_stack_frames": String(focusStackPlan.frameCount),
                    "in_flight": String(photoRequests.count)
                ])
                // RELQA1121: settings the output rejects raise an Objective-C exception, which Swift cannot
                // catch. The shot fails with an error instead of ending the app.
                var caught: NSError?
                let output = photoOutput
                if !SGRunCatchingObjCException({ output.capturePhoto(with: photoSettings, delegate: delegate) }, &caught) {
                    CameraDiagnostics.shared.record("photo_capture_exception", fields: [
                        "request_id": String(photoSettings.uniqueID), "mode": settings.mode.rawValue,
                        "reason": caught?.localizedDescription ?? "unknown",
                        "name": (caught?.userInfo["ExceptionName"] as? String) ?? "unknown"
                    ])
                    completePhotoCapture(
                        .failure(CaptureError.captureFailed(caught?.localizedDescription ?? "capturePhoto")), id: requestID)
                }
            }
        }, onCancel: { [weak self] in
            Task { await self?.cancelPhotoCapture(id: requestID) }
        })
        if naturalPlan.isNatural {
            try await finishNaturalPhoto(result, original: naturalOriginal.data, settings: settings)
        }
        var timedMetadata = result.metadata.merging(shutterReadback) { _, value in value }
        if let fallback = naturalPlan.fallback, settings.wantsNaturalPhoto {
            timedMetadata["naturalFallback"] = fallback.rawValue
        }
        timedMetadata["photoNativeCaptureMilliseconds"] = String(
            (ProcessInfo.processInfo.systemUptime - nativeCaptureStarted) * 1_000
        )
        // MODSW1015A (NIGHT MODE): Apple exposes no night-mode switch, so record what the
        // shot actually ran with (ISO / exposure / requested priority / output features)
        // to let low-light behaviour be judged from evidence on a real device.
        var captureTelemetry: [String: String] = [
            "mode": settings.mode.rawValue,
            "capture_ms": timedMetadata["photoNativeCaptureMilliseconds"] ?? "unavailable",
            "resolved_width": timedMetadata["photoResolvedWidth"] ?? "unavailable",
            "requested_priority": String(photoSettings.photoQualityPrioritization.rawValue),
            "output_max_priority": String(photoOutput.maxPhotoQualityPrioritization.rawValue),
            "zero_shutter_lag": String(photoOutput.isZeroShutterLagEnabled),
            "responsive_capture": String(photoOutput.isResponsiveCaptureEnabled),
            "fast_capture_prioritization": String(photoOutput.isFastCapturePrioritizationEnabled),
            "auto_deferred_delivery": String(photoOutput.sgAutoDeferredPhotoDeliveryEnabled),
            "flash_mode": String(photoSettings.flashMode.rawValue),
            "thermal_state": String(ProcessInfo.processInfo.thermalState.rawValue)
        ]
        // PHOTO48FIRST1126: a first 24 MP shot sometimes resolves at 4032 wide. These tell whether the
        // request, the output ceiling or a prepare still in flight is the lower value.
        func size(_ d: CMVideoDimensions) -> String { "\(d.width)x\(d.height)" }
        captureTelemetry["requested_dimensions"] = size(photoSettings.maxPhotoDimensions)
        captureTelemetry["output_max_dimensions"] = size(photoOutput.maxPhotoDimensions)
        captureTelemetry["prepared_dimensions"] = photoOutput.preparedPhotoSettingsArray
            .map { size($0.maxPhotoDimensions) }.joined(separator: ",")
        let prepareClock = Self.photoPrepareClock.withLock { $0 }
        if prepareClock.started > 0 {
            captureTelemetry["ms_since_prepare_started"] = String(format: "%.0f", (nativeCaptureStarted - prepareClock.started) * 1_000)
            captureTelemetry["ms_since_prepare_finished"] = prepareClock.finished.map {
                String(format: "%.0f", (nativeCaptureStarted - $0) * 1_000)
            } ?? "pending"
        }
        if let device = currentVideoInput?.device {
            captureTelemetry["iso"] = String(format: "%.0f", device.iso)
            captureTelemetry["exposure_seconds"] = String(format: "%.5f", CMTimeGetSeconds(device.exposureDuration))
            captureTelemetry["device_type"] = device.deviceType.rawValue
        }
        CameraDiagnostics.shared.record("photo_native_capture_telemetry", fields: captureTelemetry)
        return result.replacing(
            metadata: timedMetadata
        )
    }

    /// NATRAW1121: a Natural shot that could not be developed keeps its DNG in Photos instead of
    /// being lost; a developed one saves the DNG too when the user asked to keep it.
    private func finishNaturalPhoto(
        _ result: CaptureResult,
        original: Data?,
        settings: ShotGuideCaptureSettings
    ) async throws {
        let developed = result.metadata["naturalDeveloped"] == "true"
        let savesToPhotos = settings.saveToPhotos || bakesPhotoEffects
        var savedOriginal = false
        if let original, savesToPhotos, !developed || settings.naturalKeepsDNG {
            do {
                savedOriginal = try await savePhotoToLibrary(
                    original, pairedVideoURL: nil, isDeferredProxy: false, metadataSnapshot: nil)
            } catch {
                CameraDiagnostics.shared.record(error: error, event: "natural_photo_dng_save_failed")
            }
        }
        CameraDiagnostics.shared.record("natural_photo_finished", fields: [
            "developed": String(developed),
            "develop_ms": result.metadata["naturalDevelopMilliseconds"] ?? "",
            "engine": result.metadata["naturalEngine"] ?? "",
            "engine_fallback": result.metadata["naturalEngineFallback"] ?? "none",
            "cfa_pattern": result.metadata["naturalCFAPattern"] ?? "",
            "rolloff": result.metadata["naturalRolloff"] ?? "",
            "stack_mode": result.metadata["naturalStackMode"] ?? "off",
            "stack_frames": result.metadata["naturalStackFrames"] ?? "1",
            "stack_merged": result.metadata["naturalStackMerged"] ?? "1",
            "stack_stops": result.metadata["naturalStackStops"] ?? "",
            "stack_offsets": result.metadata["naturalStackOffsets"] ?? "",
            "stack_ms": result.metadata["naturalStackMilliseconds"] ?? "",
            "stack_fallback": result.metadata["naturalStackFallback"] ?? "none",
            "dng_bytes": String(original?.count ?? 0),
            "output_bytes": String(result.data?.count ?? 0),
            "keeps_dng": String(settings.naturalKeepsDNG),
            "brightness_reference": result.metadata["naturalBrightnessReference"] ?? "",
            "brightness_before": result.metadata["naturalBrightnessBefore"] ?? "",
            "exposure_offset": result.metadata["naturalExposureOffset"] ?? "",
            "boost": result.metadata["naturalBoost"] ?? "",
            "dng_saved": String(savedOriginal),
            "raw_dimensions": result.metadata["rawPhotoDimensions"] ?? "",
            "output_dimensions": "\(result.metadata["photoResolvedWidth"] ?? "")x\(result.metadata["photoResolvedHeight"] ?? "")",
            "sharpness": result.metadata["naturalSharpness"] ?? "unsupported",
            "luminance_nr": result.metadata["naturalLuminanceNR"] ?? "unsupported",
            "color_nr": result.metadata["naturalColorNR"] ?? "unsupported",
            "local_tone_map": result.metadata["naturalLocalToneMap"] ?? "unsupported",
            "lens_correction": result.metadata["naturalLensCorrection"] ?? "unsupported"
        ])
        guard developed else {
            throw CaptureError.captureFailed(savedOriginal
                ? "Natural processing failed. The RAW original was saved."
                : "Natural processing failed.")
        }
    }

    private func finalizedPhotoResult(
        _ result: CaptureResult,
        settings: ShotGuideCaptureSettings,
        defersPortraitEffects: Bool = false,
        horizonRoll: Double?
    ) -> CaptureResult {
        // SHUTFREE1101: the roll comes with this shot; a later shot may already have set its own.
        var transformed = horizonLevelledPhotoResult(result, settings: settings, roll: horizonRoll)
        transformed = transformedPhotoResult(transformed, settings: settings)
        if !defersPortraitEffects {
            transformed = portraitLightingProcessedResult(transformed, settings: settings)
        }
        // STAMP1101: after levelling and crop, before any colour look (the deferred LUT reads this).
        transformed = stampedPhotoResult(transformed, settings: settings)
        if settings.photoCodec == .raw,
           let data = transformed.data,
           let profile = CameraDNGMetadataReader.profile(
                from: data,
                lensIdentifier: currentVideoInput?.device.uniqueID ?? "unknown"
           ) {
            var metadata = transformed.metadata
            metadata["calibrationProfile"] = profile.identifier
            metadata["calibrationSource"] = profile.source
            transformed = transformed.replacing(
                metadata: metadata
            )
        }
        return transformed
    }

    private func portraitLightingProcessedResult(
        _ result: CaptureResult,
        settings: ShotGuideCaptureSettings
    ) -> CaptureResult {
        guard settings.mode == .portrait,
              result.pairedVideoURL == nil,
              result.metadata["resourceType"] != "photoProxy",
              let payload = result.photoPayload else {
            return result
        }
        let sourceData = result.data ?? payload.imageData
        let auxiliaryGeometryMatches = result.metadata["shotguideHorizonLevelledDegrees"] == nil
        let formats: Set<OSType> = [kCVPixelFormatType_DisparityFloat16, kCVPixelFormatType_DisparityFloat32]
        let rendered = PortraitLightingRenderer.renderPortraitPhoto(
            imageData: sourceData,
            apertureFNumber: capability.hardwareApertureStatus.isSupported
                ? nil : settings.portraitEffects.effectiveApertureFNumber,
            effect: settings.portraitLightingEffect,
            intensity: Double(settings.portraitLightingIntensity),
            depthData: auxiliaryGeometryMatches ? payload.depthData : nil,
            depthIsDisparity: result.metadata["depthDataPixelFormat"].flatMap(UInt32.init).map(formats.contains) ?? false,
            portraitEffectsMatteData: auxiliaryGeometryMatches ? payload.portraitEffectsMatte : nil,
            codec: settings.photoCodec
        )
        var metadata = result.metadata
        metadata["shotguideDepthBokehApplied"] = String(rendered.backgroundBlurApplied)
        metadata["portraitBackgroundMaskSource"] = rendered.maskSource
        metadata["portraitAperture"] = settings.portraitEffects.effectiveApertureFNumber.map { String(format: "f/%.1f", $0) } ?? "off"
        metadata["portraitApertureSource"] = capability.hardwareApertureStatus.isSupported ? "lens" : "software"
        metadata["nativeOriginalPreserved"] = "true"
        metadata["portraitLightingEffect"] = rendered.status.effect.rawValue
        metadata["portraitLightingIntensity"] = String(rendered.status.intensity)
        metadata["portraitLightingApplied"] = String(rendered.status.applied)
        metadata["portraitLightingMaskSource"] = rendered.status.maskSource.rawValue
        metadata["portraitLightingFallbackReason"] = rendered.status.fallbackReason?.rawValue ?? "none"
        metadata["portraitLightingUnavailableReason"] = rendered.status.unavailableReason?.rawValue ?? "none"
        metadata["portraitLightingStatus"] = rendered.status.readbackValue
        return result.replacing(
            data: .some(rendered.data),
            metadata: metadata,
            photoPayload: .some(payload)
        )
    }

    private func makeFocusStackPlan(settings: ShotGuideCaptureSettings) -> FocusStackPlan {
        guard let device = currentVideoInput?.device else { return .nativeSingleFrame }
        // MACAUT1008: automatic close-focus planning ignores the retired macro toggle.
        let nearSubject = device.deviceType == .builtInUltraWideCamera || device.lensPosition <= 0.38
        let lowLight = device.iso > (device.activeFormat.maxISO * 0.45)
            || CMTimeGetSeconds(device.exposureDuration) > (1.0 / 30.0)
        return AdaptiveFocusStackPlanner.plan(
            nearSubject: nearSubject,
            stackingRequested: false, // PHAPQ01010: ordinary Photo has one native shutter.
            lowLight: lowLight,
            thermalState: ProcessInfo.processInfo.thermalState
        )
    }

    private func performFocusStackCapture(
        _ settings: ShotGuideCaptureSettings,
        plan: FocusStackPlan,
        lateMetadata: CaptureMetadataSnapshot?
    ) async throws -> CaptureResult {
        guard let device = currentVideoInput?.device else { throw CaptureError.notConfigured }
        let startedAt = Date()
        let originalPosition = device.lensPosition
        let originalMode = device.focusMode
        var stackSettings = settings
        stackSettings.livePhotoEnabled = false
        let stackCaptureSettings = stackSettings
        let outcome: FocusStackCaptureOutcome<CaptureResult, FocusStackMergeResult>
        do {
            outcome = try await FocusStackCaptureRuntime.execute(
                plan: plan,
                originalFocusPosition: originalPosition,
                captureNativeSingleFrame: {
                    try await self.performNativePhotoCapture(
                        settings,
                        prioritization: .quality,
                        focusStackPlan: .nativeSingleFrame,
                        lateMetadata: lateMetadata
                    )
                },
                setFocus: { position in
                    try await self.setLockedFocus(position, on: device)
                },
                captureStackFrame: {
                    try await self.performNativePhotoCapture(
                        stackCaptureSettings,
                        prioritization: .speed,
                        focusStackPlan: plan
                    )
                },
                restoreFocus: {
                    try await self.restoreFocus(
                        mode: originalMode,
                        position: originalPosition,
                        on: device
                    )
                },
                merge: { captures in
                    do {
                        return try await self.focusStackMerger.merge(
                            imageData: captures.compactMap(\.data),
                            outputFormat: settings.photoCodec == .jpeg ? .jpeg : .heif
                        )
                    } catch let error as FocusStackMergeError {
                        throw CaptureError.captureFailed(error.localizedDescription)
                    }
                }
            )
        } catch FocusStackCaptureRuntimeError.noFrames {
            throw CaptureError.captureFailed("The focus stack frames could not be captured.")
        }

        switch outcome {
        case .nativeSingleFrame(let capture):
            return capture
        case let .fallback(capture, reason, lensPositions):
            return focusStackFallback(
                capture,
                reason: reason,
                positions: lensPositions,
                duration: Date().timeIntervalSince(startedAt)
            )
        case let .merged(native, merged, captures, lensPositions):
            return makeFocusStackMergedResult(
                settings: settings,
                plan: plan,
                native: native,
                merged: merged,
                captures: captures,
                lensPositions: lensPositions,
                duration: Date().timeIntervalSince(startedAt)
            )
        }
    }

    private func makeFocusStackMergedResult(
        settings: ShotGuideCaptureSettings,
        plan: FocusStackPlan,
        native: CaptureResult,
        merged: FocusStackMergeResult,
        captures: [CaptureResult],
        lensPositions: [Float],
        duration: TimeInterval
    ) -> CaptureResult {
        var metadata = native.metadata
        metadata["focusStackCaptureExecuted"] = "true"
        metadata["focusStackFrameCount"] = String(captures.count)
        metadata["focusStackAlignedFrameCount"] = String(merged.alignedFrameCount)
        metadata["focusStackRejectedFrameIndices"] = merged.rejectedFrameIndices
            .map { String($0) }
            .joined(separator: ",")
        metadata["focusStackLensPositions"] = lensPositions
            .map { String($0) }
            .joined(separator: ",")
        metadata["focusStackCaptureTimestamps"] = captures.compactMap {
            $0.metadata["captureTimestampSeconds"]
        }.joined(separator: ",")
        metadata["focusStackDurationMilliseconds"] = String(Int(duration * 1_000))
        metadata["nativeOriginalPreserved"] = "true"
        metadata["pipeline"] = "shotguide_focus_stack"
        let sourcePayload = native.photoPayload
        let payload = PhotoCapturePayload(
            imageData: sourcePayload?.imageData ?? native.data ?? merged.data,
            depthData: sourcePayload?.depthData,
            portraitEffectsMatte: sourcePayload?.portraitEffectsMatte,
            calibrationData: sourcePayload?.calibrationData,
            timestampSeconds: sourcePayload?.timestampSeconds ?? 0,
            capturedAt: sourcePayload?.capturedAt ?? native.capturedAt,
            lensPosition: sourcePayload?.lensPosition,
            focusStackPlan: plan,
            nativeOriginalPreserved: true
        )
        return CaptureResult(
            kind: .photo,
            data: merged.data,
            mode: settings.mode,
            capturedAt: native.capturedAt,
            metadata: metadata,
            photoPayload: payload
        )
    }

    private func focusStackFallback(
        _ result: CaptureResult,
        reason: String,
        positions: [Float],
        duration: TimeInterval
    ) -> CaptureResult {
        var metadata = result.metadata
        metadata["focusStackCaptureExecuted"] = "false"
        metadata["focusStackFallbackReason"] = reason
        metadata["focusStackLensPositions"] = positions
            .map { String($0) }
            .joined(separator: ",")
        metadata["focusStackDurationMilliseconds"] = String(Int(duration * 1_000))
        metadata["pipeline"] = "native_focus_fallback"
        return result.replacing(
            metadata: metadata
        )
    }

    private func setLockedFocus(
        _ position: Float,
        on device: AVCaptureDevice
    ) async throws {
        guard device.isFocusModeSupported(.locked),
              device.isLockingFocusWithCustomLensPositionSupported else {
            throw CaptureError.unsupported("This camera does not support locking a custom focus position.")
        }
        try Task.checkCancellation()
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                // REVTOP1027 (E9): a second lock supersedes the first. Resume the earlier
                // waiter and cancel its timeout so neither is left behind.
                completeFocusLock(.failure(CancellationError()))
                focusContinuation = continuation
                focusTimeoutTask = Task.detached(priority: .userInitiated) { [weak self] in
                    do {
                        try await Task.sleep(nanoseconds: Self.focusTimeoutNanoseconds)
                    } catch {
                        return
                    }
                    guard !Task.isCancelled else { return }
                    await self?.focusLockTimedOut()
                }
                device.setFocusModeLocked(lensPosition: position) { [weak self] _ in
                    Task { await self?.completeFocusLock(.success(())) }
                }
            }
        }, onCancel: { [weak self] in
            Task { await self?.cancelFocusLock() }
        })
    }

    private func focusLockTimedOut() {
        guard focusContinuation != nil else { return }
        CameraDiagnostics.shared.record("focus_lock_timed_out", fields: [
            "timeout_seconds": "3"
        ])
        completeFocusLock(
            .failure(CaptureError.captureFailed("Applying the focus position timed out."))
        )
    }

    private func cancelFocusLock() {
        guard focusContinuation != nil else { return }
        CameraDiagnostics.shared.record("focus_lock_cancelled")
        completeFocusLock(.failure(CaptureError.cancelled))
    }

    func completeFocusLock(_ result: Result<Void, Error>) {
        guard let continuation = focusContinuation else { return }
        focusContinuation = nil
        focusTimeoutTask?.cancel()
        focusTimeoutTask = nil
        continuation.resume(with: result)
    }

    private func restoreFocus(
        mode: AVCaptureDevice.FocusMode,
        position: Float,
        on device: AVCaptureDevice
    ) async throws {
        if mode == .locked, device.isFocusModeSupported(.locked) {
            try await setLockedFocus(position, on: device)
            return
        }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if device.isFocusModeSupported(.continuousAutoFocus) {
            device.focusMode = .continuousAutoFocus
        } else if device.isFocusModeSupported(.autoFocus) {
            device.focusMode = .autoFocus
        }
    }

    /// STAMP1101 (user): burns the film data-back stamp into the lower-left corner. Skips RAW, proxies
    /// and Live Photos (the paired movie would not carry it). Re-encodes at full quality (PHOTOQ1101).
    /// STAMPBG1101 (user: saving was slow): records what to stamp at shutter time; the stamp is drawn
    /// later, off the shutter path (`CameraFilmStampEncoder`), before the Photos commit or the
    /// deferred look.
    private func stampedPhotoResult(
        _ result: CaptureResult,
        settings: ShotGuideCaptureSettings
    ) -> CaptureResult {
        guard settings.photoCodec != .raw,
              result.metadata["resourceType"] != "photoProxy",
              result.pairedVideoURL == nil else { return result }
        let fields = CameraFilmStampEncoder.fields(
            date: settings.photoStampDate ? result.capturedAt : nil,
            camera: settings.photoStampCamera,
            place: settings.photoStampPlace ? photoStampPlaceName : nil)
        guard !fields.isEmpty else { return result }
        return result.replacing(metadata: result.metadata.merging(fields) { _, new in new })
    }

    /// STAMPBG1101: draws the recorded stamp now, for the save paths that commit inside the shutter.
    private func applyingRecordedStamp(_ data: Data, metadata: [String: String]) -> Data {
        guard CameraFilmStampEncoder.hasStamp(metadata) else { return data }
        let started = ProcessInfo.processInfo.systemUptime
        let stamped = CameraFilmStampEncoder.stamped(data, fields: metadata,
                                                     context: CameraGPUResources.context(.realtime)) ?? data
        CameraDiagnostics.shared.record("photo_stamp_drawn", fields: [
            "where": "shutter", "milliseconds": String(Int((ProcessInfo.processInfo.systemUptime - started) * 1_000))])
        return stamped
    }

    /// STAMPBG1101: draws the recorded stamp into a staged photo just before it is committed.
    func stampStagedPhoto(_ handle: PhotoSaveHandle, fields: [String: String]) async {
        await photoLibraryImporter.stampStagedPhoto(handle, fields: fields)
    }

    private func transformedPhotoResult(
        _ result: CaptureResult,
        settings: ShotGuideCaptureSettings
    ) -> CaptureResult {
        if settings.mode == .portrait {
            // APRPOR1018A: Portrait saves the selected aspect (4:3, 1:1, 16:9) exactly.
            guard settings.photoCodec != .raw,
                  result.metadata["resourceType"] != "photoProxy",
                  result.pairedVideoURL == nil,
                  let sourceData = result.data,
                  let raster = Self.encodedPhotoPixelSize(sourceData),
                  Self.portraitNeedsAspectCrop(raster, targetRatio: Self.portraitTargetLongShortRatio(settings.photoResolution)) else {
                return result
            }
            let targetRatio = Self.portraitTargetLongShortRatio(settings.photoResolution)
            var cropSettings = settings
            // centerCroppedPhotoData keys off the aspect enum; map the target ratio onto it.
            cropSettings.photoAspectRatio = targetRatio < 1.1 ? .oneByOne : targetRatio < 1.5 ? .fourByThree : .sixteenByNine
            guard let croppedData = centerCroppedPhotoData(sourceData, settings: cropSettings) else { return result }
            var metadata = result.metadata
            metadata["shotguideAspectRatio"] = cropSettings.photoAspectRatio.rawValue
            metadata["shotguidePortraitAspectCrop"] = "true"
            return result.replacing(
                data: .some(croppedData),
                metadata: metadata
            )
        }
        guard settings.photoAspectRatio != .fourByThree,
              settings.mode == .photo,
              settings.photoCodec != .raw,
              result.metadata["resourceType"] != "photoProxy",
              result.pairedVideoURL == nil,
              let sourceData = result.data,
              let croppedData = centerCroppedPhotoData(sourceData, settings: settings) else {
            return result
        }
        var metadata = result.metadata
        metadata["shotguideAspectRatio"] = settings.photoAspectRatio.rawValue
        return result.replacing(
            data: .some(croppedData),
            metadata: metadata
        )
    }

    /// PHZLOCK91E: level a still photo by the roll captured at shutter time.
    /// Photo modes have no per-frame pipeline, so the correction is applied
    /// once, post-capture: rotate the upright image by −roll and centre-crop to
    /// hide the corners the rotation exposes. RAW and photoProxy are skipped
    /// (the levelling must run on a rendered RGB image, not a mosaic). Only
    /// applied when Horizon Lock is enabled in a photo mode and a usable roll
    /// was captured.
    private func horizonLevelledPhotoResult(
        _ result: CaptureResult,
        settings: ShotGuideCaptureSettings,
        roll pendingHorizonPhotoRoll: Double?
    ) -> CaptureResult {
        CameraDiagnostics.shared.record("photo_horizon_level_attempt", fields: [
            "horizon_on": String(settings.horizonLockMode.isEnabled),
            "is_photo_mode": String(settings.mode.isPhotoMode),
            "mode": settings.mode.rawValue,
            "codec": settings.photoCodec.rawValue,
            "resource_type": result.metadata["resourceType"] ?? "none",
            "has_paired_video": String(result.pairedVideoURL != nil),
            "pending_roll_deg": pendingHorizonPhotoRoll.map { String(format: "%.2f", $0 * 180 / .pi) } ?? "nil",
            "has_data": String(result.data != nil)
        ])
        let outputFormat: HorizonLeveling.OutputFormat = settings.photoCodec == .jpeg ? .jpeg : .heic
        guard settings.horizonLockMode.isEnabled,
              settings.mode.isPhotoMode,
              settings.photoCodec != .raw,
              result.metadata["resourceType"] != "photoProxy",
              result.pairedVideoURL == nil,
              let roll = pendingHorizonPhotoRoll,
              roll.isFinite,
              // Ignore sub-0.5° noise, except in a fixed-size mode: every photo there is cropped
              // to the same size, level or not.
              settings.photoFixedCropRadians != nil || abs(roll) > 0.5 * .pi / 180,
              let sourceData = result.data,
              let levelledData = HorizonLeveling.level(
                sourceData,
                // LEVELFIX1030: a fixed-size crop corrects only up to its angle, so the size never varies.
                rollRadians: HorizonLeveling.clampedRoll(roll, fixedCropRadians: settings.photoFixedCropRadians),
                // HZFIX1029: an explicit photo resolution keeps one size up to the fixed angle.
                fixedCropRadians: settings.photoFixedCropRadians,
                outputFormat: outputFormat
              )
        else {
            return result
        }
        CameraDiagnostics.shared.record("photo_horizon_level_applied", fields: [
            "roll_deg": String(format: "%.2f", roll * 180 / .pi)
        ])
        var metadata = result.metadata
        metadata["shotguideHorizonLevelledDegrees"] = String(format: "%.2f", roll * 180 / .pi)
        if let fixed = settings.photoFixedCropRadians {
            metadata["shotguideHorizonFixedCropDegrees"] = String(format: "%.0f", fixed * 180 / .pi)
        }
        return result.replacing(
            data: .some(levelledData),
            metadata: metadata
        )
    }

    /// APRPOR1018E: Portrait's selected size is the sensor-menu resolution (for example 4032×4032),
    /// not the separate aspect setting. Its long/short ratio is the aspect that is saved.
    static func portraitTargetLongShortRatio(_ resolution: CapturePhotoResolution) -> CGFloat {
        let long = CGFloat(max(resolution.width, resolution.height))
        let short = CGFloat(max(1, min(resolution.width, resolution.height)))
        return long / short
    }

    /// A source whose ratio differs from the selected resolution's (the square 0.5x depth format
    /// under a 4:3 size, or 4:3 under a square size) is centre-cropped to the selected ratio.
    static func portraitNeedsAspectCrop(_ raster: CGSize, targetRatio: CGFloat) -> Bool {
        guard raster.width > 0, raster.height > 0, targetRatio.isFinite, targetRatio >= 1 else { return false }
        let longSide = max(raster.width, raster.height), shortSide = min(raster.width, raster.height)
        return abs(longSide / shortSide - targetRatio) > 0.02
    }

    /// Pixel size from the container properties, without decoding the image.
    private static func encodedPhotoPixelSize(_ data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = properties[kCGImagePropertyPixelHeight] as? CGFloat else { return nil }
        return CGSize(width: width, height: height)
    }

    private func centerCroppedPhotoData(_ data: Data, settings: ShotGuideCaptureSettings) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let requestedRatio: CGFloat = switch settings.photoAspectRatio {
        case .fourByThree: 4 / 3
        case .sixteenByNine: 16 / 9
        case .oneByOne: 1
        case .nineBySixteen: 9 / 16
        }
        let targetRatio = image.width >= image.height ? requestedRatio : 1 / requestedRatio
        let cropRect = VideoFramingGeometry.photoAspectCropRect(
            source: CGSize(width: image.width, height: image.height), ratio: targetRatio
        )
        guard let cropped = image.cropping(to: cropRect) else { return nil }
        let output = NSMutableData()
        let type = settings.photoCodec == .jpeg ? UTType.jpeg.identifier : UTType.heic.identifier
        guard let destination = CGImageDestinationCreateWithData(output, type as CFString, 1, nil) else { return nil }
        var properties = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        properties[kCGImageDestinationLossyCompressionQuality] = 1.0  // PHOTOQ1101 (user: no compression, at least Apple's size)
        CGImageDestinationAddImage(destination, cropped, properties as CFDictionary)
        // HDRKEEP1101: crop the gain map, depth and mattes the same way (CG rect is top-left based).
        let ciCrop = CGRect(x: cropRect.minX, y: CGFloat(image.height) - cropRect.maxY,
                            width: cropRect.width, height: cropRect.height)
        AuxiliaryImageGeometry.addTransformed(
            from: source, mainSize: CGSize(width: image.width, height: image.height), outputSize: cropRect.size,
            to: destination
        ) { $0.cropped(to: ciCrop).transformed(by: CGAffineTransform(translationX: -ciCrop.minX, y: -ciCrop.minY)) }
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    func recordingCorrectedAudioOffset() -> Double? {
        guard let original = airPodsVideoOrigin, let corrected = airPodsCorrectedVideoOrigin else { return nil }
        return corrected - original
    }

    func recordingAudioHostOrigin() -> Double? { airPodsVideoOrigin }

    func setExternalAudioSessionManaged(_ managed: Bool) {
        if managed {
            releaseHorizonAudioSession()
            // A repeated call must keep the originally saved values.
            if airPodsSavedBluetoothHQ == nil {
                airPodsSavedAudioMode = currentAudioInput?.multichannelAudioMode
                airPodsSavedBluetoothHQ = session.sgBluetoothHighQualityRecording
            }
            currentAudioInput?.multichannelAudioMode = .none
            audioDataOutput.spatialAudioChannelLayoutTag = kAudioChannelLayoutTag_Unknown
            session.sgBluetoothHighQualityRecording = false
        } else {
            if let mode = airPodsSavedAudioMode, let input = currentAudioInput,
               input.isMultichannelAudioModeSupported(mode) {
                input.multichannelAudioMode = mode
                audioDataOutput.spatialAudioChannelLayoutTag = Self.audioLayoutTag(for: input, mode: currentSettings.mode)
            }
            if let highQuality = airPodsSavedBluetoothHQ {
                session.sgBluetoothHighQualityRecording = highQuality
            }
            airPodsSavedAudioMode = nil
            airPodsSavedBluetoothHQ = nil
        }
        session.usesApplicationAudioSession = true
        session.automaticallyConfiguresApplicationAudioSession = !managed && !ownsBluetoothAudioSession
        if !managed {
            try? configureHorizonAudioSession(for: currentSettings)
            // AIRSTABLE1018A: after the dual-route take the system may leave the route on the
            // built-in microphone and speaker; select the Bluetooth input again right away.
            ensureBluetoothCapableAudioSession()
            refreshMicrophoneDirection()
        }
    }

    func audioHostSeconds(_ source: Double) -> Double? {
        guard source.isFinite, let clock = session.synchronizationClock else { return nil }
        let time = CMSyncConvertTime(CMTime(seconds: source, preferredTimescale: 1_000_000),
                                     from: clock, to: CMClockGetHostTimeClock())
        return time.isNumeric && time.seconds.isFinite ? time.seconds : nil
    }

    func startRecording(
        settings: ShotGuideCaptureSettings? = nil,
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        // TFIX1026A: the take configures the still pipeline as well, because a
        // photo can be taken while it runs.
        bakesEffects: Bool = false,
        // REVIEW1111: the controller turns `saveToPhotos` off to save through its queue. A take the system ends has no
        // stop for that queue to act on, so the service saves it itself.
        savesSystemEndedTake: Bool = false,
        // AUDIT1113 (C3): the controller's plan for this take; callers without one derive it here.
        audioPlan: RecordingAudioPlan? = nil
    ) async throws {
        var requested = settings ?? currentSettings
        requested.enforceAudioPolicy()
        bakesPhotoEffects = bakesEffects
        self.savesSystemEndedTake = savesSystemEndedTake
        systemEndedTakeSavesToPhotos = nil
        recordingMovieCarriesCaptureAudio = true
        if requested.mode == .timeLapse {
            requested.videoCodec = .hevc
        }
        guard authorizationState() == .authorized else {
            throw error(for: authorizationState())
        }
        guard !movieOutput.isRecording, timeLapseRecorder == nil,
              horizonLockRecorder == nil else {
            throw CaptureError.alreadyRecording
        }
        airPodsVideoOrigin = nil
        airPodsCorrectedVideoOrigin = nil
        let horizonSupport = horizonLockSupport(for: requested)
        guard horizonSupport.isSupported else {
            throw CaptureError.unsupported(horizonSupport.reason ?? "Horizon Lock")
        }
        // AUDIT1113 (C3): a declined microphone records this take without sound (the time-lapse
        // path) instead of refusing to record. Applied after `enforceAudioPolicy`, which would turn
        // audio back on, and only to this take's snapshot; the stored settings are not touched.
        let takeAudioPlan: RecordingAudioPlan
        if let audioPlan {
            takeAudioPlan = audioPlan
        } else {
            takeAudioPlan = await RecordingMicrophonePolicy.resolve(
                audioPlanned: requested.includeAudio && requested.mode != .timeLapse
            ) { await CameraHardwareDiscovery.requestAuthorization(for: .audio) }
        }
        recordingAudioPlan = takeAudioPlan
        bakesPhotoEffects = bakesEffects
        requested = requested.applyingRecordingAudioPlan(takeAudioPlan)
        if takeAudioPlan.silentBecauseMicrophoneUnavailable {
            CameraDiagnostics.shared.record("recording_audio_plan", fields: takeAudioPlan.diagnosticFields
                .merging(["mode": requested.mode.rawValue, "service": "single"]) { current, _ in current })
        }

        let requestedGraph = CaptureGraphDescriptor.forSettings(requested)
        let expectedPosition: AVCaptureDevice.Position = requested.position == .front ? .front : .back
        var requestedSessionSettings = requested
        requestedSessionSettings.saveToPhotos = currentSettings.saveToPhotos
        // AUDIT1113 (C3): the graph has no microphone without the permission either way, so a silent
        // take reuses the running session instead of rebuilding it for the `includeAudio` difference.
        if takeAudioPlan.silentBecauseMicrophoneUnavailable {
            requestedSessionSettings.includeAudio = currentSettings.includeAudio
        }
        let canReuseSession = isConfigured
            && activeGraph == requestedGraph
            // TFIX1026A: a reused session keeps the photo pipeline it was built
            // with, so the deferred-delivery switch has to match too.
            && (configuredBakesPhotoEffects == bakesPhotoEffects || !photoOutput.sgAutoDeferredPhotoDeliverySupported)
            && currentSettings == requestedSessionSettings
            && currentVideoInput?.device.position == expectedPosition
            && (requested.lensID == nil || currentVideoInput?.device.uniqueID == requested.lensID)
            && requested.mode != .slowMotion
        currentSettings = requested
        if canReuseSession {
            if let device = currentVideoInput?.device {
                try configureDevice(device, for: requested, preparesRecording: true)
            }
            CameraDiagnostics.shared.record("recording_session_configuration_reused", fields: [
                "mode": requested.mode.rawValue,
                "output_count": String(session.outputs.count)
            ])
        } else {
            try configureSession(for: requested, preparesRecording: true)
        }
        if requested.includeAudio && requested.mode != .timeLapse {
            try addAudioInputIfNeeded()
        }
        guard session.isRunning else { throw CaptureError.notConfigured }
        // EISDEF1024: a requested stabilization mode is not proof of an applied
        // one. Verify the active mode, but never fail the recording because a
        // stronger algorithm was unavailable on this sensor/format.
        if requested.singleCameraMode == .video, requested.effectiveVideoStabilizationIntent.isEnabled {
            await settleVideoStabilization(for: requested)
        }
        let metadataSnapshot = enrichedMetadataSnapshot(
            metadataSnapshot,
            settings: requested
        )
        recordingMetadataSnapshot = metadataSnapshot

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShotGuide-\(UUID().uuidString).mov")
        if usesSharedHighRateMovieData(for: requested) {
            // IP11V1013A: MovieFileOutput plus a separate 4K60 data tap costs
            // two sensor streams on A13. Reuse the direct writer and one full-size
            // sample source; standard audio bypasses the Omni mixer.
            try prepareTimeLapseVideoDataOutput()
            let nativeDimensions = currentVideoInput.map {
                CMVideoFormatDescriptionGetDimensions($0.device.activeFormat.formatDescription)
            }
            let recommendedSettings = try recommendedWriterVideoSettings(for: requested.videoCodec.avCodec)
            // WRITERKEY1121: a writer input given a 0 x 0 size raises; without a camera format the take fails instead.
            if recommendedSettings == nil, (nativeDimensions?.width ?? 0) <= 0 || (nativeDimensions?.height ?? 0) <= 0 {
                throw CaptureError.captureFailed("The current camera format could not be determined.")
            }
            let recommended = recommendedSettings ?? [AVVideoCodecKey: requested.videoCodec.avCodec.rawValue,
                  AVVideoWidthKey: Int(nativeDimensions?.width ?? 0),
                  AVVideoHeightKey: Int(nativeDimensions?.height ?? 0)]
            // SAVEHW1101: baked before the writer's timeline starts, so the bake is not a hole at its head.
            // LOGLIVE1124 (user decision): a look baked into Apple Log is graded live on its 4:2:2 ProRes frames.
            let bakesLogLive = requested.mode == .video && CameraCaptureColorSpacePolicy.activeIsAppleLog
                && CameraCaptureColorSpacePolicy.logLookBaked
            let liveGrader = requested.videoCodec == .proRes422 && !bakesLogLive
                ? nil : horizonLiveLUT.flatMap { makeLiveLUTGrader($0) }
            // LIGHTVID1114: the Light effect is drawn on the same frames, after the look.
            let lightRenderer = requested.videoCodec == .proRes422 ? nil : liveLightEffect.flatMap {
                LiveLightTrailRenderer(effect: $0, displayRotationDegrees: Double(effectiveCaptureRotationAngle()))
            }
            // CINEMA1122: the cinema techniques ride the same frames, after the look and the light effect.
            let cinemaRenderer = requested.videoCodec == .proRes422 ? nil : liveLightEffect?.cinemaStack.flatMap {
                LiveCinemaFrameRenderer(stack: $0, displayRotationDegrees: Double(effectiveCaptureRotationAngle()))
            }
            // OISAU1014A: this helper already removes the data connection's
            // applied rotation. Subtracting again rotates portrait samples twice.
            let remainingAngle = effectiveCaptureRotationAngle()
            let sourceClock = session.synchronizationClock ?? CMClockGetHostTimeClock()
            var writerSettings = requested
            if writerSettings.frameRate == 0 {
                let activeRate = currentVideoInput.map { 1 / $0.device.activeVideoMinFrameDuration.seconds } ?? 0
                writerSettings.frameRate = configuredCaptureFrameRate > 0 ? configuredCaptureFrameRate : activeRate
                guard writerSettings.frameRate.isFinite, writerSettings.frameRate > 0 else {
                    throw CaptureError.captureFailed("The current camera frame rate could not be determined.")
                }
            }
            var encodingSettings = qualityAdjustedVideoSettings(recommended, codec: requested.videoCodec, settings: writerSettings)
            var compression = encodingSettings[AVVideoCompressionPropertiesKey] as? [String: Any] ?? [:]
            // WRITERKEY1121: ProRes rejects the frame-reordering key (an uncatchable exception in the writer input).
            if requested.videoCodec != .proRes422 { compression[AVVideoAllowFrameReorderingKey] = false }
            // APICAM1105: frames written untouched can keep the camera's HDR metadata instead of the encoder recomputing it.
            let drawsHUD = requested.videoCodec != .proRes422 && liveHUDState != nil
            let keepsHDRMetadata = requested.hdrEnabled && liveGrader == nil && lightRenderer == nil && !drawsHUD
            videoDataOutput.preservesDynamicHDRMetadata = keepsHDRMetadata
            if keepsHDRMetadata { compression[kVTCompressionPropertyKey_PreserveDynamicHDRMetadata as String] = true }
            // RELREVIEW1122: ProRes takes no compression properties at all (an uncatchable exception in the writer input).
            if requested.videoCodec == .proRes422 {
                encodingSettings.removeValue(forKey: AVVideoCompressionPropertiesKey)
            } else if !compression.isEmpty {
                encodingSettings[AVVideoCompressionPropertiesKey] = compression
            }
            // AIRPODS1028: under the AirPods dual route the session audio is a 3-channel
            // aggregate the AAC writer rejects; the AirPods take supplies the movie's audio.
            let movieCarriesCaptureAudio = SingleCameraAudioPolicy.movieCarriesCaptureAudio(
                includeAudio: requested.includeAudio, externalRouteActive: AirPodsTrackRecorder.shared.isActive)
            recordingMovieCarriesCaptureAudio = movieCarriesCaptureAudio
            let recorder = try HorizonLockRecorder(
                outputURL: url,
                videoMediaTimeScale: videoDataOutput.recommendedMediaTimeScaleForAssetWriter,
                videoSettings: encodingSettings,
                // COLORREF1118: frames graded live carry the correction in their pixels.
                metadata: writerMetadata(
                    (liveGrader == nil ? metadataSnapshot : metadataSnapshot.gradedOutput(
                        lutID: horizonLiveLUT?.item.id, intensity: horizonLiveLUT?.intensity ?? 0
                    )).quickTimeMetadataItems, codec: requested.videoCodec.avCodec), includeAudio: movieCarriesCaptureAudio,
                // OISAU1014A: ordinary recording keeps the selected input's
                // channel layout; the roll writer's legacy stereo default stays intact.
                audioSettings: audioDataOutput.recommendedAudioSettingsForAssetWriter(writingTo: .mov)
                    ?? [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000,
                        AVNumberOfChannelsKey: max(1, AVAudioSession.sharedInstance().inputNumberOfChannels),
                        AVEncoderBitRateKey: 96_000 * max(1, AVAudioSession.sharedInstance().inputNumberOfChannels)],
                trackTransform: CGAffineTransform(rotationAngle: remainingAngle * .pi / 180),
                finalDisplayAspectRatio: requested.forcesLandscapeVideoOutput
                    ? VideoFramingGeometry.landscapeRatio(requested.aspectRatio)
                    : Self.aspectCropRatio(for: requested.aspectRatio),
                forceLandscape: requested.forcesLandscapeVideoOutput,
                sourceTimelineOriginProvider: { CMClockGetTime(sourceClock).seconds },
                startsOnFirstVideoFrame: true)   // FIRSTFRAME1114
            // OISAU1014A: prepare the writer off the sensor callback queue;
            // cold encoder setup otherwise discards the first ~7 camera frames.
            let formatDeadline = ContinuousClock.now.advanced(by: .seconds(1))
            while videoDataMultiplexer.latestVideoFormat == nil, ContinuousClock.now < formatDeadline {
                do {
                    try await Task.sleep(for: .milliseconds(10))
                } catch {
                    recorder.cancel()
                    throw error
                }
            }
            guard let format = videoDataMultiplexer.latestVideoFormat else {
                recorder.cancel()
                throw CaptureError.cameraUnavailable
            }
            let bufferedSink: BufferedMovieMediaSink
            liveGrader?.prepareFinish(frame: CGSize(width: format.width, height: format.height),
                                      canvasForFrame: { [recorder] in recorder.finalCanvas(for: $0) })
            do {
                try recorder.prepareVideo(format: format.description, width: format.width, height: format.height)
                bufferedSink = try BufferedMovieMediaSink(recorder: recorder, format: format.description,
                    width: format.width, height: format.height, frameRate: writerSettings.frameRate,
                    minimumSourceSeconds: recorder.readback.videoTimelineOriginSeconds)
            } catch {
                recorder.cancel()
                throw error
            }
            horizonLockRecorder = bufferedSink
            // SAVEHW1101: the take grades on the GPU on its way to the writer instead of after Stop.
            // REALTIME1116: the GPS HUD is drawn last, over the look and the Light effect, upright on the final canvas.
            let hudRenderer = drawsHUD ? liveHUDState.map { state in
                LiveHUDFrameRenderer(state: state, rotationDegrees: Double(remainingAngle),
                    canvasForFrame: { [recorder] in recorder.finalCanvas(for: $0) },
                    hostSeconds: { CMSyncConvertTime($0, from: sourceClock, to: CMClockGetHostTimeClock()).seconds })
            } : nil
            if liveGrader != nil || lightRenderer != nil || cinemaRenderer != nil || hudRenderer != nil {
                let frameGrader = LiveLUTFrameGrader(grader: liveGrader, light: lightRenderer, cinema: cinemaRenderer, hud: hudRenderer)
                liveLUTFrameGrader = frameGrader
                videoDataMultiplexer.setLiveGrader(frameGrader)
                horizonLiveLUTActive = liveGrader != nil
            }
            if let effect = liveLightEffect {
                var fields = effect.diagnosticFields
                fields["drawn"] = String(lightRenderer != nil)
                fields["width"] = String(format.width)
                fields["height"] = String(format.height)
                fields["rotation"] = String(Int(effectiveCaptureRotationAngle()))
                fields["with_look"] = String(liveGrader != nil)
                CameraDiagnostics.shared.record("light_video_take_started", fields: fields)
            }
            if let stack = liveLightEffect?.cinemaStack {
                var fields = stack.diagnosticFields
                fields["drawn"] = String(cinemaRenderer != nil)
                fields["width"] = String(format.width)
                fields["height"] = String(format.height)
                fields["rotation"] = String(Int(effectiveCaptureRotationAngle()))
                CameraDiagnostics.shared.record("cinema_video_take_started", fields: fields)
            }
            if liveHUDState != nil {
                CameraDiagnostics.shared.record("hud_video_take_started", fields: [
                    "drawn": String(hudRenderer != nil), "width": String(format.width), "height": String(format.height),
                    "rotation": String(Int(remainingAngle)), "with_look": String(liveGrader != nil),
                    "audit": "REALTIME1116"])
            }
            videoDataMultiplexer.setHorizonLock(processor: nil, sink: bufferedSink, transformObserver: nil)
            configureAudioWaveformDelegate()
            recordingLifecycleGeneration &+= 1
            recordingSettings = requested
            recordingURL = url
            lifecycle = .recording
            CameraDiagnostics.shared.record("shared_video_data_movie_started", fields: [
                "resolution": requested.videoResolution.rawValue, "frame_rate": String(requested.frameRate),
                "codec": requested.videoCodec.rawValue, "enhanced_audio": "false",
                "horizon": "false", "hardware_cost": String(session.hardwareCost)])
            return
        }
        // Enter the custom Horizon Lock recording path only for ROLL levelling.
        // Shake stabilization now runs on the iOS HARDWARE video-stabilization
        // connection (see configureVideoConnections / configureMovieOutput), so
        // configureHorizonLockProcessor leaves horizonLockProcessor nil for a
        // shake-only recording (pipelineOn = rollOn). Gating this on
        // horizonPipelineEnabled (roll OR shake) sent a shake-only recording
        // into this branch and then threw on the nil processor guard below —
        // "Could not prepare the camera: Horizon Lock processor". Match the
        // processor's own gate: the custom pipeline runs for roll only, and a
        // shake-only take goes down the plain hardware-stabilized path.
        let horizon = (requested.singleCameraMode == .video || requested.mode == .cinematic) && requested.horizonLockMode.isEnabled
        if horizon {
            let renderedURL = requested.mode == .cinematic
                ? url.deletingPathExtension().appendingPathExtension("horizon.mov") : url
            try await waitForHorizonLockReadiness()
            guard let processor = horizonLockProcessor else {
                throw CaptureError.configurationFailed("Horizon Lock processor")
            }
            // Keep the activation-time capture transform. Re-reading gravity
            // here would change the saved raster after the handset was rotated.
            try prepareHorizonLockVideoDataOutput()
            processor.setOrientation(
                baseRotationDegrees: horizonFrameBaseRotationDegrees,
                mirrored: Self.horizonFrameIsHandednessFlipped(requested),
                effectiveHostTimestamp: CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock()))
            )
            CameraDiagnostics.shared.record("horizon_lock_recording_orientation", fields: [
                "source": "activation_orientation",
                "physical_orientation": physicalOrientation.rawValue,
                "capture_rotation": String(Double(videoRotationAngle)),
                "mode": requested.horizonLockMode.rawValue,
                "selected_fps": String(horizonSupport.frameRate)
            ])
            if requested.singleCameraMode == .video, requested.timeLapseIntervalSeconds > 0 {
                let recorder = TimeLapseRecordingCoordinator(
                    outputURL: renderedURL, playbackFrameRate: 30,
                    captureIntervalSeconds: requested.timeLapseIntervalSeconds,
                    videoCodec: requested.videoCodec.avCodec, hdrEnabled: requested.hdrEnabled,
                    rotationAngle: effectiveCaptureRotationAngle(),
                    metadata: metadataSnapshot.quickTimeMetadataItems
                )
                recorder.trace = { event, fields in CameraDiagnostics.shared.record(event, fields: fields) }
                timeLapseRecorder = recorder
                videoDataMultiplexer.attach(recorder)
                updateVideoDataDelegate()
                recordingLifecycleGeneration &+= 1
                recordingSettings = requested
                recordingURL = url
                lifecycle = .recording
                return
            }
            // PRORESREC1122: ProRes on a 4:2:0 camera format has no recommended settings; codec and size are enough.
            let horizonNativeDimensions = currentVideoInput.map {
                CMVideoFormatDescriptionGetDimensions($0.device.activeFormat.formatDescription)
            }
            let plainProResSettings: [String: Any]? = requested.videoCodec == .proRes422
                && (horizonNativeDimensions?.width ?? 0) > 0 && (horizonNativeDimensions?.height ?? 0) > 0
                ? [AVVideoCodecKey: requested.videoCodec.avCodec.rawValue,
                   AVVideoWidthKey: Int(horizonNativeDimensions?.width ?? 0),
                   AVVideoHeightKey: Int(horizonNativeDimensions?.height ?? 0)]
                : nil
            guard let recommendedVideoSettings = try recommendedWriterVideoSettings(
                for: requested.videoCodec.avCodec
            ) ?? plainProResSettings else {
                throw CaptureError.unsupported("Horizon Lock video codec")
            }
            let videoSettings = qualityAdjustedVideoSettings(
                recommendedVideoSettings, codec: requested.videoCodec, settings: requested
            )
            let recorder: HorizonLockMediaSink
            // This writer creates only the Horizon derivative in Cinematic;
            // the editable native movie is separate. Crop during its existing
            // encode as in Video, retaining the selected codec and audio.
            let finalAspectCrop = requested.forcesLandscapeVideoOutput
                ? VideoFramingGeometry.landscapeRatio(requested.aspectRatio)
                : Self.aspectCropRatio(for: requested.aspectRatio)
            let forceLandscapeAspect = requested.forcesLandscapeVideoOutput
            // COLORREF1118: with the live look (only recorded beside an ungraded original, below), this
            // movie's pixels carry the correction; the original companion keeps the unapplied reference.
            let gradesLive = requested.mode != .cinematic && !AirPodsTrackRecorder.shared.isActive
                && horizonLiveLUT != nil
            let directSnapshot = gradesLive
                ? metadataSnapshot.gradedOutput(
                    lutID: horizonLiveLUT?.item.id, intensity: horizonLiveLUT?.intensity ?? 0)
                : metadataSnapshot
            let direct = try HorizonLockRecorder(
                outputURL: renderedURL,
                videoMediaTimeScale: videoDataOutput.recommendedMediaTimeScaleForAssetWriter,
                videoSettings: videoSettings,
                metadata: writerMetadata(directSnapshot.quickTimeMetadataItems, codec: requested.videoCodec.avCodec),
                includeAudio: requested.includeAudio,
                trackTransform: CGAffineTransform(
                    rotationAngle: effectiveCaptureRotationAngle() * .pi / 180
                ),
                finalDisplayAspectRatio: finalAspectCrop,
                forceLandscape: forceLandscapeAspect
            )
            if requested.mode != .cinematic {
                // OISAU1014A: the processor determines the cropped raster
                // on its first frame. Buffer that raster without blocking
                // camera delivery on the encoder's first submission.
                let buffered = try BufferedMovieMediaSink(recorder: direct,
                    frameRate: horizonSupport.frameRate)
                // HZORIG1031 (user: keep the original too): a second writer records the untouched sensor
                // frames beside the leveled take. AirPods takes stay single, because their audio alignment
                // has one corrected-movie clock only.
                if !AirPodsTrackRecorder.shared.isActive {
                    let originalURL = url.deletingPathExtension().appendingPathExtension("original.mov")
                    let rawWriter = try HorizonLockRecorder(
                        outputURL: originalURL,
                videoMediaTimeScale: videoDataOutput.recommendedMediaTimeScaleForAssetWriter,
                        videoSettings: videoSettings,
                        metadata: writerMetadata(metadataSnapshot.quickTimeMetadataItems, codec: requested.videoCodec.avCodec),
                        includeAudio: requested.includeAudio,
                        trackTransform: CGAffineTransform(
                            rotationAngle: effectiveCaptureRotationAngle() * .pi / 180
                        ),
                        finalDisplayAspectRatio: finalAspectCrop,
                        forceLandscape: forceLandscapeAspect
                    )
                    let rawBuffered = try BufferedMovieMediaSink(recorder: rawWriter,
                        frameRate: horizonSupport.frameRate)
                    let companion = HorizonCompanionMediaSink(primary: buffered, companion: rawBuffered)
                    recorder = companion
                    horizonLockRecorder = companion
                    // LUTLIVE1101: only with the companion, so the take keeps an ungraded original.
                    // Set before the sink is attached below, so every recorded frame is graded.
                    if let live = horizonLiveLUT {
                        let grader = makeLiveLUTGrader(live)
                        grader?.prepareFinish(frame: videoDataMultiplexer.latestVideoFormat.map {
                            CGSize(width: $0.width, height: $0.height) } ?? .zero,
                                              canvasForFrame: { [direct] in direct.finalCanvas(for: $0) })
                        processor.setLiveLUT(live.item, intensity: live.intensity, metalGrader: grader)
                        horizonLiveLUTActive = true
                    }
                } else {
                    recorder = buffered
                    horizonLockRecorder = buffered
                }
            } else {
                recorder = direct
                horizonLockRecorder = direct
            }
            if requested.mode == .cinematic {
                // Native capture is not recording until its didStart callback.
                // Keep preparation frames out of the corrected take.
                direct.setPaused(true)
            }
            configureAudioWaveformDelegate()
            videoDataMultiplexer.setHorizonLock(
                processor: processor,
                sink: recorder,
                transformObserver: horizonLockTransformObserver
            )
            recordingLifecycleGeneration &+= 1
            recordingSettings = requested
            recordingURL = url
            if requested.mode != .cinematic {
                lifecycle = .recording
                return
            }
        }
        if requested.mode == .timeLapse
            || (requested.singleCameraMode == .video && requested.timeLapseIntervalSeconds > 0) {
            // REVTOP1027 (C10): the output attach and the delegate update used to be two live-graph
            // commits. Blocks nest and apply at the outermost commit (AVCaptureSession.h), and
            // nothing between them awaits, so one block carries both. A failure still throws
            // from the outer commit, which keeps E6's "never report a failed attach" rule.
            session.beginConfiguration()
            var startBatchCommitted = false
            defer { if !startBatchCommitted { try? Self.commitCatchingObjCException(session) } }
            try prepareTimeLapseVideoDataOutput()
            let recorder = TimeLapseRecordingCoordinator(
                outputURL: url,
                playbackFrameRate: 30,
                captureIntervalSeconds: requested.timeLapseIntervalSeconds,
                videoCodec: requested.videoCodec.avCodec,
                hdrEnabled: requested.hdrEnabled,
                rotationAngle: effectiveCaptureRotationAngle(),
                metadata: metadataSnapshot.quickTimeMetadataItems
            )
            recorder.trace = { event, fields in CameraDiagnostics.shared.record(event, fields: fields) }
            timeLapseRecorder = recorder
            videoDataMultiplexer.attach(recorder)
            updateVideoDataDelegate()
            startBatchCommitted = true
            try Self.commitCatchingObjCException(session)
            recordingLifecycleGeneration &+= 1
            recordingSettings = requested
            recordingURL = url
            lifecycle = .recording
            return
        }
        // FILLW1027 follow-up: at some formats (action's 1920x1440 fallback on iPhone 18 Pro Max) the
        // movie output offers only ProRes. Leaving the codec unset then records ProRes, which needs
        // Pro Video Storage and aborted the app. Refuse the start instead of recording an unrequested codec.
        let offersRequestedCodec = requested.videoCodec == .proRes422
            || movieOutput.availableVideoCodecTypes.contains(requested.videoCodec.avCodec)
        guard offersRequestedCodec else {
            CameraDiagnostics.shared.record("movie_codec_unavailable", fields: [
                "requested_codec": requested.videoCodec.rawValue,
                "available_codecs": movieOutput.availableVideoCodecTypes.map(\.rawValue).joined(separator: ","),
                "mode": requested.mode.rawValue
            ])
            if requested.mode == .cinematic, horizonLockRecorder != nil {
                // REVCAP1116: the Cinematic + Horizon recorder is already attached above; leaving it
                // would make every later start fail with alreadyRecording.
                horizonLockRecorder?.cancel()
                horizonLockRecorder = nil
                videoDataMultiplexer.setHorizonLock(processor: horizonLockProcessor, sink: nil,
                                                   transformObserver: horizonLockTransformObserver)
                configureAudioWaveformDelegate()
                recordingSettings = nil
                recordingURL = nil
                Self.removeFailedRecording(at: url, stage: "codec")
                lifecycle = .failed
            }
            throw CaptureError.configurationFailed(
                "\(requested.videoCodec.rawValue) is not offered at this format. Choose another format or codec."
            )
        }
        recordingLifecycleGeneration &+= 1
        let startGeneration = recordingLifecycleGeneration
        let delegate = MovieRecordingDelegate(
            didStart: { [weak self] startPTS in
                Task {
                    guard let self else { return }
                    await self.recordMovieFrameRateReadback(for: requested, phase: "did_start")
                    await self.recordAirPodsVideoOrigin(startPTS, generation: startGeneration)
                    await self.completeMovieStart(.success(()), generation: startGeneration)
                }
            },
            didFinish: { [weak self] url, error in
                Task { [weak self] in
                    await self?.finishRecording(url: url, error: error, generation: startGeneration)
                }
            }
        )
        movieDelegate = delegate
        recordingSettings = currentSettings
        recordingURL = url
        stopTimedOutRecordingURL = nil
        configureMovieOutput(for: requested)
        // PROVIDSTOR1124: on iOS 27 a phone with Pro Video Storage refuses ProRes on the movie output unless the take
        // writes there (NSException at start). Turn it on when the output offers it; otherwise fail with a reason.
        let proVideoStorageRefusal = applyProVideoStorage(for: requested)
        // FILLW1027 follow-up: which codec the movie output really holds before start. ProRes here
        // needs Pro Video Storage and raised an NSException on iPhone 18 Pro Max (2/2 action runs).
        CameraDiagnostics.shared.record("movie_codec_before_start", fields: [
            "requested_codec": requested.videoCodec.rawValue,
            "available_prores": String(movieOutput.availableVideoCodecTypes.contains(.proRes422)),
            "available_codecs": movieOutput.availableVideoCodecTypes.map(\.rawValue).joined(separator: ","),
            "codec_key_supported": (movieOutput.connection(with: .video).map {
                String(movieOutput.supportedOutputSettingsKeys(for: $0).contains(AVVideoCodecKey))
            }) ?? "no_connection",
            "output_codec": (movieOutput.connection(with: .video).flatMap {
                movieOutput.outputSettings(for: $0)[AVVideoCodecKey] as? String
            }) ?? "unset"
        ])
        recordMovieFrameRateReadback(for: requested, phase: "output_configured")
        movieOutput.metadata = metadataSnapshot.quickTimeMetadataItems
        do {
            try await withTaskCancellationHandler(operation: {
                try await withCheckedThrowingContinuation { continuation in
                    movieStartContinuation = continuation
                    movieStartTimeoutTask = Task.detached(priority: .userInitiated) { [weak self] in
                        do {
                            try await Task.sleep(nanoseconds: Self.movieStartTimeoutNanoseconds)
                        } catch {
                            return
                        }
                        guard !Task.isCancelled else { return }
                        await self?.movieRecordingStartTimedOut(generation: startGeneration)
                    }
                    // FILLW1027 follow-up: AVCaptureMovieFileOutput raises an NSException here for some
                    // connection states, and an uncaught one aborts the app (2/2 action-mode runs on
                    // iPhone 18 Pro Max). Report it as a start failure with AVFoundation's reason.
                    if let proVideoStorageRefusal {
                        completeMovieStart(.failure(CaptureError.unsupported(proVideoStorageRefusal)),
                                           generation: startGeneration)
                        return
                    }
                    var caught: NSError?
                    let started = SGRunCatchingObjCException({
                        movieOutput.startRecording(to: url, recordingDelegate: delegate)
                    }, &caught)
                    if !started {
                        let reason = caught?.localizedDescription ?? "unknown"
                        CameraDiagnostics.shared.record("movie_start_exception_caught", fields: [
                            "reason": reason,
                            "name": (caught?.userInfo["ExceptionName"] as? String) ?? "unknown",
                            "mode": requested.mode.rawValue
                        ])
                        completeMovieStart(
                            .failure(CaptureError.configurationFailed("Starting the movie recording failed: \(reason)")),
                            generation: startGeneration
                        )
                    }
                }
            }, onCancel: { [weak self] in
                Task { await self?.cancelMovieStart(generation: startGeneration) }
            })
            guard recordingLifecycleGeneration == startGeneration else {
                throw CaptureError.cancelled
            }
            if requested.mode == .cinematic { horizonLockRecorder?.setPaused(false) }
        } catch {
            guard recordingLifecycleGeneration == startGeneration else {
                throw CaptureError.cancelled
            }
            if requested.mode == .cinematic {
                horizonLockRecorder?.cancel()
                horizonLockRecorder = nil
                videoDataMultiplexer.setHorizonLock(processor: horizonLockProcessor, sink: nil,
                                                   transformObserver: horizonLockTransformObserver)
                configureAudioWaveformDelegate()
            }
            if movieOutput.isRecording {
                // REVTOP1027 (decided 2026-10-27): footage AVFoundation already wrote is kept.
                // Its late `didFinish` takes the unsolicited-finish path below and, when the
                // movie closed cleanly, saves it to Photos even though this start reports failure.
                movieOutput.stopRecording()
            } else {
                Self.removeFailedRecording(at: url, stage: "start")
            }
            restoreIdlePreviewConfiguration(for: requested)
            lifecycle = .failed
            throw error
        }
        lifecycle = .recording
    }
}
