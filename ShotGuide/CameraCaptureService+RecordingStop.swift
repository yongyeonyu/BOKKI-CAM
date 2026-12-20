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
    func recordAirPodsVideoOrigin(_ pts: CMTime, generation: UInt64) {
        guard generation == recordingLifecycleGeneration, pts.isNumeric else { return }
        airPodsVideoOrigin = audioHostSeconds(pts.seconds)
    }

    private func drainCaptureCallbackQueue(_ queue: DispatchQueue) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                continuation.resume()
            }
        }
    }

    func stopRecording(deferPostProcessing: Bool = false) async throws -> CaptureResult {
        if let savesToPhotos = systemEndedTakeSavesToPhotos {
            systemEndedTakeSavesToPhotos = nil
            throw CaptureError.endedBySystem(savesToPhotos: savesToPhotos)
        }
        let stopGeneration = recordingLifecycleGeneration
        if let recorder = horizonLockRecorder, let settings = recordingSettings,
           settings.mode != .cinematic {
            let snapshot = recordingMetadataSnapshot
            let processor = horizonLockProcessor
            let recorderGeneration = stopGeneration
            lifecycle = .processing
            if !settings.horizonLockMode.isEnabled {
                // IP11V1013A: standard EIS has a delayed source. Keep its writer
                // attached until frames through stop reach the tap, bounded at 2.5s.
                // SAVEHW1101: lookahead stabilization held frames 1.4 s on iPhone 18; a 1 s bound cut the
                // take's end, the readback then refused the take as audio-longer and it was lost.
                let stopHost = CMClockGetTime(CMClockGetHostTimeClock()).seconds
                videoDataMultiplexer.setRecordingStopHostSeconds(stopHost)
                // The audio callback can lag the stop request by about 200 ms
                // on 4:3 takes. Drain its already captured samples through the
                // same source-clock boundary as video, without recording sound
                // from the subsequent wait.
                horizonLockAudioDelegate?.stopAtHostSeconds(stopHost)
                let firstVideoHost = recorder.videoTimelineOriginSeconds.flatMap(audioHostSeconds)
                let videoHostAtStop = videoDataMultiplexer.latestVideoHostPTSSeconds
                let drainStarted = ProcessInfo.processInfo.systemUptime
                let drainDeadline = ContinuousClock.now.advanced(by: .milliseconds(2500))
                while ContinuousClock.now < drainDeadline,
                      (videoDataMultiplexer.latestVideoHostPTSSeconds ?? -Double.infinity) < stopHost {
                    try Task.checkCancellation()
                    try await Task.sleep(for: .milliseconds(10))
                }
                // The microphone callback may be behind the video callback at
                // Stop. Keep only samples stamped before Stop, then give those
                // already captured samples a short bounded chance to arrive.
                if settings.includeAudio, let audio = horizonLockAudioDelegate,
                   audio.latestAudioHostEndSeconds != nil {
                    let audioDeadline = ContinuousClock.now.advanced(by: .milliseconds(350))
                    while ContinuousClock.now < audioDeadline,
                          (audio.latestAudioHostEndSeconds ?? -Double.infinity) < stopHost - 0.03 {
                        try Task.checkCancellation()
                        try await Task.sleep(for: .milliseconds(10))
                    }
                }
                let audioHostAfterDrain = horizonLockAudioDelegate?.latestAudioHostEndSeconds
                let audioSourceAfterDrain = horizonLockAudioDelegate?.latestAudioSourceEndSeconds
                CameraDiagnostics.shared.record("shared_video_data_movie_stop_drain", fields: [
                    "capture_stop_reached": String((videoDataMultiplexer.latestVideoHostPTSSeconds ?? -Double.infinity) >= stopHost),
                    "video_host_at_stop_delta_ms": videoHostAtStop.map { String(($0 - stopHost) * 1_000) } ?? "none",
                    "video_host_after_drain_delta_ms": videoDataMultiplexer.latestVideoHostPTSSeconds.map {
                        String(($0 - stopHost) * 1_000)
                    } ?? "none",
                    "origin_to_stop_ms": firstVideoHost.map { String((stopHost - $0) * 1_000) } ?? "none",
                    "audio_host_after_drain_delta_ms": audioHostAfterDrain.map {
                        String(($0 - stopHost) * 1_000)
                    } ?? "none",
                    "audio_source_minus_video_origin_ms": audioSourceAfterDrain.flatMap { audioSource in
                        recorder.videoTimelineOriginSeconds.map { String((audioSource - $0) * 1_000) }
                    } ?? "none",
                    "drain_ms": String((ProcessInfo.processInfo.systemUptime - drainStarted) * 1_000)])
            }
            let videoCallbackQueue = videoFrameQueue ?? frameQueue
            videoDataMultiplexer.setHorizonLock(
                processor: nil,
                sink: nil,
                transformObserver: nil
            )
            videoDataMultiplexer.setLiveGrader(nil)
            horizonLockAudioDelegate?.setSink(nil)
            // A callback can hold a snapshot of the old processor/sink even
            // after the multiplexer has been detached. Drain both serial
            // AVFoundation callback queues before stopping the processor or
            // finishing its writer, so every already-dispatched sample reaches
            // the recorder.
            await drainCaptureCallbackQueue(videoCallbackQueue)
            await drainCaptureCallbackQueue(audioWaveformQueue)
            // LUTLIVE1101: the sink is detached and drained; read the take's live-grade counts, then clear.
            let liveLUTCounts = horizonLiveLUTActive ? (liveLUTFrameGrader?.counts ?? processor?.liveLUTCounts) : nil
            let liveHUDCounts = liveLUTFrameGrader?.hudCounts   // REALTIME1116
            if let light = liveLUTFrameGrader?.lightCounts {
                CameraDiagnostics.shared.record("light_video_take_finished", fields: [
                    "lit": String(light.lit), "unlit": String(light.unlit)])
            }
            if let cinema = liveLUTFrameGrader?.cinemaCounts {   // CINEMA1122
                CameraDiagnostics.shared.record("cinema_video_take_finished", fields: [
                    "drawn": String(cinema.drawn), "undrawn": String(cinema.undrawn),
                    "mean_ms": liveLUTFrameGrader?.cinemaAverageMilliseconds.map { String(format: "%.1f", $0) } ?? "none"])
            }
            processor?.setLiveLUT(nil, intensity: 0)
            let tookCinema = liveLUTFrameGrader?.cinemaCounts != nil
            liveLUTFrameGrader = nil
            // RELFIX1125: the take's cinema pools are not needed once it ends, whichever way the save below goes.
            defer { if tookCinema { LiveCinemaFrameRenderer.releaseGPUMemory() } }
            horizonLiveLUTActive = false
            horizonLiveLUT = nil
            liveLightEffect = nil
            liveHUDState = nil
            guard recordingLifecycleGeneration == recorderGeneration,
                  horizonLockRecorder === recorder,
                  horizonLockProcessor === processor else {
                throw CaptureError.cancelled
            }
            processor?.stop()
            horizonLockAudioDelegate = nil
            horizonLockRecorder = nil
            recordingSettings = nil
            recordingURL = nil
            recordingMetadataSnapshot = nil
            defer {
                if recordingLifecycleGeneration == recorderGeneration {
                    restoreIdlePreviewConfiguration(for: settings)
                    if currentSettings.singleCameraMode == .video,
                       currentSettings.horizonLockMode.isEnabled,
                       isConfigured {
                        do {
                            try configureHorizonLockProcessor(for: currentSettings)
                        } catch {
                            CameraDiagnostics.shared.record(
                                error: error,
                                event: "horizon_lock_reconfigure_after_stop_failed",
                                fields: ["mode": currentSettings.horizonLockMode.rawValue]
                            )
                        }
                        updateVideoDataDelegate()
                    }
                    configureAudioWaveformDelegate()
                }
            }
            do {
                // RECFAIL1116: a Horizon take whose leveled writer failed keeps its untouched original as the take
                // (the Horizon copy is marked failed), the way Cinematic keeps its original when its copy fails.
                var takeSink: HorizonLockMediaSink = recorder
                var horizonCopyError: String?
                let rawURL: URL
                do {
                    rawURL = try await recorder.finish()
                } catch {
                    guard let pair = recorder as? HorizonCompanionMediaSink, !(error is CancellationError),
                          recordingLifecycleGeneration == recorderGeneration else { throw error }
                    CameraDiagnostics.shared.record(error: error, event: "horizon_leveled_copy_failed", fields: [
                        "audit": "RECFAIL1116"])
                    do {
                        rawURL = try await pair.companion.finish()
                    } catch let companionError {
                        CameraDiagnostics.shared.record(error: companionError, event: "horizon_original_companion_failed")
                        throw error
                    }
                    takeSink = pair.companion
                    horizonCopyError = error.localizedDescription
                }
                guard recordingLifecycleGeneration == recorderGeneration else { throw CaptureError.cancelled }
                airPodsVideoOrigin = takeSink.videoTimelineOriginSeconds.flatMap(audioHostSeconds)
                let url = takeSink.didApplyFinalAspectCrop
                    ? rawURL
                    : await Self.videoAspectCropKeepingOriginal(
                        at: rawURL,
                        aspect: settings.aspectRatio,
                        forceLandscape: settings.singleCameraMode == .video && settings.forcesLandscapeVideoOutput
                    )
                guard recordingLifecycleGeneration == recorderGeneration else { throw CaptureError.cancelled }
                // AUDIT1113 (A4): a take whose audio never arrived is a saved, silent take.
                let savedWithoutAudio = takeSink.finishedWithoutAudio
                let expectsAudio = RecordingMicrophonePolicy.readbackRequiresAudio(
                    plan: recordingAudioPlan,
                    modeExpectsAudio: settings.includeAudio && recordingMovieCarriesCaptureAudio && !savedWithoutAudio)
                var metadata: [String: String]
                do {
                    metadata = try await Self.validateRecordingTrackReadback(at: url, expectsAudio: expectsAudio)
                } catch {
                    guard !(error is CancellationError),
                          recordingLifecycleGeneration == recorderGeneration else { throw CaptureError.cancelled }
                    // RECFAIL1116: the same rule as the movie-output path (REVTOP1027): a failed readback
                    // describes a degraded movie, not a missing one, so the footage is kept and saved.
                    let reason = String(describing: error)
                    CameraDiagnostics.shared.record("recording_readback_failed_footage_kept", fields: [
                        "mode": settings.mode.rawValue,
                        "file_extension": url.pathExtension.lowercased(),
                        "expects_audio": String(expectsAudio),
                        "transport": "writer",
                        "reason": reason
                    ])
                    metadata = ["recordingReadbackFailure": reason]
                }
                guard recordingLifecycleGeneration == recorderGeneration else { throw CaptureError.cancelled }
                if let endedEarly = takeSink.endedEarlyFailureDescription {
                    metadata["recordingEndedEarlyByWriterFailure"] = endedEarly
                }
                if let horizonCopyError {
                    metadata["horizonCopyError"] = horizonCopyError
                }
                if savedWithoutAudio {
                    metadata["recordingSavedWithoutAudio"] = "true"
                }
                // AUDIT1113 (C3): one sound notice per take; a take planned silent was told at its start.
                if let notice = RecordingMicrophonePolicy.stopNotice(
                    plan: recordingAudioPlan, savedWithoutAudio: savedWithoutAudio) {
                    CameraUserNotice.post(notice)
                }
                metadata["horizonLockMode"] = settings.horizonLockMode.rawValue
                metadata["horizonLockPerFrame"] = String(settings.horizonLockMode.isEnabled)
                if !settings.horizonLockMode.isEnabled { metadata["videoCaptureTransport"] = "shared_video_data" }
                let pacingSink = (takeSink as? HorizonCompanionMediaSink)?.primary ?? takeSink
                if let buffered = pacingSink as? BufferedMovieMediaSink {
                    metadata.merge(buffered.completedPacingMetadata) { _, value in value }
                }
                // HZORIG1031: the untouched original becomes the take's file and the leveled movie its
                // Horizon derivative, the same shape Cinematic already hands to deferred processing.
                var originalCompanion: URL?
                if let pair = recorder as? HorizonCompanionMediaSink, horizonCopyError == nil {
                    do {
                        let rawOriginal = try await pair.companion.finish()
                        originalCompanion = pair.companion.didApplyFinalAspectCrop
                            ? rawOriginal
                            : await Self.videoAspectCropKeepingOriginal(
                                at: rawOriginal,
                                aspect: settings.aspectRatio,
                                forceLandscape: settings.singleCameraMode == .video && settings.forcesLandscapeVideoOutput
                            )
                    } catch {
                        CameraDiagnostics.shared.record(error: error, event: "horizon_original_companion_failed")
                    }
                    guard recordingLifecycleGeneration == recorderGeneration else { throw CaptureError.cancelled }
                }
                if originalCompanion != nil { metadata["horizonOriginalCompanion"] = "true" }
                if let liveHUDCounts, horizonCopyError == nil {
                    // REALTIME1116: a take with any HUD frame is not drawn again after Stop (that would double it).
                    metadata["hudLiveDrawnFrames"] = String(liveHUDCounts.drawn)
                    metadata["hudLiveUndrawnFrames"] = String(liveHUDCounts.undrawn)
                    if liveHUDCounts.drawn > 0 { metadata["hudBakedLive"] = "true" }
                    CameraDiagnostics.shared.record("hud_live_bake_finished", fields: [
                        "drawn_frames": String(liveHUDCounts.drawn), "undrawn_frames": String(liveHUDCounts.undrawn),
                        "audit": "REALTIME1116"])
                }
                if let liveLUTCounts, horizonCopyError == nil {
                    // A take with any graded frame is marked baked: grading it again would double the
                    // look on those frames. Missed frames (render failures) are reported, not hidden.
                    metadata["lutLiveGradedFrames"] = String(liveLUTCounts.graded)
                    metadata["lutLiveMissedFrames"] = String(liveLUTCounts.missed)
                    if liveLUTCounts.graded > 0 { metadata["lutBakedLive"] = "true" }
                    if liveLUTCounts.missed > 0 { CameraUserNotice.post("Some frames of this video were saved without the look.") }
                    CameraDiagnostics.shared.record("lut_live_bake_finished", fields: [
                        "graded_frames": String(liveLUTCounts.graded),
                        "missed_frames": String(liveLUTCounts.missed),
                        "original_companion": String(originalCompanion != nil)
                    ])
                }
                var result = CaptureResult(
                    kind: .video,
                    fileURL: deferPostProcessing ? (originalCompanion ?? url) : url,
                    pairedVideoURL: deferPostProcessing && originalCompanion != nil ? url : nil,
                    mode: settings.horizonLockMode.isEnabled ? .video : settings.mode,
                    capturedAt: snapshot?.capturedAt ?? Date(),
                    metadata: metadata
                )
                if settings.saveToPhotos {
                    result.savedToPhotos = try await saveVideoToLibrary(
                        url,
                        metadataSnapshot: snapshot
                    )
                    guard recordingLifecycleGeneration == recorderGeneration else { throw CaptureError.cancelled }
                }
                lifecycle = .ready
                return result
            } catch {
                if recordingLifecycleGeneration == recorderGeneration { lifecycle = .failed }
                throw error
            }
        }
        if let recorder = timeLapseRecorder,
           let settings = recordingSettings {
            let metadataSnapshot = recordingMetadataSnapshot
            let deviceReadback = timeLapseDeviceReadback(settings: settings)
            let shouldSave = settings.saveToPhotos
            lifecycle = .processing
            videoDataMultiplexer.detach(recorder)
            timeLapseRecorder = nil
            updateVideoDataDelegate()
            recordingSettings = nil
            recordingURL = nil
            recordingMetadataSnapshot = nil
            restoreIdlePreviewConfiguration(for: settings)
            // TLHANG1111: iPhone 18 never logged timelapse_recording_finished after this point.
            // These two records tell a hang inside finish() from an error thrown without a trace.
            CameraDiagnostics.shared.record("timelapse_finish_started", fields: [
                "interval_seconds": String(settings.timeLapseIntervalSeconds)
            ])
            do {
                let summary = try await recorder.finish()
                // RELFIX1123: a take stopped at a writer failure comes back as the failed writer's fragments.
                // With no readable picture it stays what it was: kept under the recovery name, a failed take.
                let endedEarly = summary.metadata[TimeLapseRecordingCoordinator.endedEarlyMetadataKey]
                if let endedEarly, await !DeferredCaptureProcessing.isCompleteMovie(summary.outputURL) {
                    _ = CaptureCallbackDeadline.preservedIncompleteOutput(at: summary.outputURL)
                    throw TimeLapseRecordingError.captureFailed(endedEarly)
                }
                let croppedURL = await Self.videoAspectCropKeepingOriginal(
                    at: summary.outputURL,
                    aspect: settings.aspectRatio,
                    forceLandscape: settings.singleCameraMode == .video && settings.forcesLandscapeVideoOutput
                )
                var metadata = summary.metadata
                metadata.merge(deviceReadback) { _, latest in latest }
                metadata["hdrEnabled"] = String(settings.hdrEnabled)
                metadata["stabilization"] = settings.stabilization.rawValue
                metadata["writerStatus"] = endedEarly == nil ? "completed" : "failed_mid_take"
                if let endedEarly { metadata["recordingEndedEarlyByWriterFailure"] = endedEarly }   // RELFIX1123
                CameraDiagnostics.shared.record("timelapse_recording_finished", fields: metadata)
                var result = CaptureResult(
                    kind: .video,
                    fileURL: croppedURL,
                    mode: settings.mode,
                    capturedAt: metadataSnapshot?.capturedAt ?? Date(),
                    metadata: metadata
                )
                if shouldSave {
                    result.savedToPhotos = try await saveVideoToLibrary(
                        croppedURL,
                        metadataSnapshot: metadataSnapshot
                    )
                }
                lifecycle = .ready
                return result
            } catch let error as TimeLapseRecordingError {
                lifecycle = .failed
                CameraDiagnostics.shared.record(error: error, event: "timelapse_recording_failed", fields: [:])
                switch error {
                case .notRecording:
                    throw CaptureError.notRecording
                case .noFrames:
                    throw CaptureError.captureFailed("There are no valid frames to record for the time-lapse.")
                case .captureFailed(let message):
                    throw CaptureError.captureFailed(message)
                }
            } catch {
                lifecycle = .failed
                CameraDiagnostics.shared.record(error: error, event: "timelapse_recording_failed", fields: [:])
                throw error
            }
        }
        // RECFAIL1116: an interruption can end the movie output just before this stop. Its `didFinish` is then
        // still on the way (the delegate and URL are set, the file exists): wait for it like a normal stop
        // instead of reporting "not recording" and leaving the finished movie behind.
        let finishAlreadyPending = !movieOutput.isRecording
            && movieDelegate != nil
            && movieStartContinuation == nil
            && stopTimedOutRecordingURL == nil
            && recordingURL.map { FileManager.default.fileExists(atPath: $0.path) } == true
        guard movieOutput.isRecording || finishAlreadyPending else { throw CaptureError.notRecording }
        let shouldSave = recordingSettings?.saveToPhotos == true
        // AUDIT1113 (C3): a take planned silent (microphone declined) never requires an audio track.
        let expectsAudio = RecordingMicrophonePolicy.readbackRequiresAudio(
            plan: recordingAudioPlan, modeExpectsAudio: recordingSettings?.includeAudio == true)
        let metadataSnapshot = recordingMetadataSnapshot
        let pendingURL = recordingURL
        let stoppedSettings = recordingSettings ?? currentSettings
        if stoppedSettings.mode == .cinematic, horizonLockRecorder != nil {
            // Native finalization and metadata validation can take seconds.
            // Stop collecting the derivative at the user's stop boundary.
            videoDataMultiplexer.setHorizonLock(processor: horizonLockProcessor, sink: nil,
                                               transformObserver: horizonLockTransformObserver)
            horizonLockAudioDelegate?.setSink(nil)
        }
        defer {
            // A timed-out stop leaves the snapshot for the late finish that saves the take.
            if recordingLifecycleGeneration == stopGeneration, stopTimedOutRecordingURL == nil {
                recordingMetadataSnapshot = nil
            }
        }
        lifecycle = .processing
        var result: CaptureResult
        do {
            result = try await withCheckedThrowingContinuation { continuation in
                movieContinuation = continuation
                movieStopTimeoutTask?.cancel()
                movieStopTimeoutTask = Task.detached(priority: .userInitiated) { [weak self] in
                    do {
                        try await Task.sleep(nanoseconds: Self.movieStopTimeoutNanoseconds)
                    } catch {
                        return
                    }
                    guard !Task.isCancelled else { return }
                    await self?.movieRecordingStopTimedOut(generation: stopGeneration)
                }
                recordMovieFrameRateReadback(for: stoppedSettings, phase: "before_stop")
                if finishAlreadyPending {
                    CameraDiagnostics.shared.record("recording_stop_joined_pending_finish", fields: [
                        "audit": "RECFAIL1116", "mode": stoppedSettings.mode.rawValue])
                } else {
                    movieOutput.stopRecording()
                }
            }
        } catch {
            guard recordingLifecycleGeneration == stopGeneration else {
                throw CaptureError.cancelled
            }
            if stoppedSettings.mode == .cinematic {
                horizonLockRecorder?.cancel()
                horizonLockRecorder = nil
                videoDataMultiplexer.setHorizonLock(processor: horizonLockProcessor, sink: nil,
                                                   transformObserver: horizonLockTransformObserver)
                configureAudioWaveformDelegate()
            }
            if let pendingURL, pendingURL != stopTimedOutRecordingURL {
                // PAIDQA1120: the take was running; what it wrote stays for the next launch's recovery.
                Self.removeFailedRecording(at: pendingURL, stage: "writer", keepsRecordedBytes: true)
            }
            restoreIdlePreviewConfiguration(for: stoppedSettings)
            lifecycle = .failed
            throw error
        }
        guard recordingLifecycleGeneration == stopGeneration else {
            throw CaptureError.cancelled
        }
        restoreIdlePreviewConfiguration(for: stoppedSettings)
        if let url = result.fileURL {
            do {
                let readbackMetadata = try await Self.validateRecordingTrackReadback(
                    at: url,
                    expectsAudio: expectsAudio
                )
                guard recordingLifecycleGeneration == stopGeneration else {
                    throw CaptureError.cancelled
                }
                var metadata = result.metadata
                metadata.merge(readbackMetadata) { _, new in new }
                result = result.replacing(
                    metadata: metadata
                )
            } catch {
                guard recordingLifecycleGeneration == stopGeneration else {
                    throw CaptureError.cancelled
                }
                // REVTOP1027: a failed readback used to delete the whole take. The checks it
                // runs (audio track present, PTS order, A/V start skew, geometry, one decoded
                // frame) describe a degraded movie, not a missing one — a route that drops
                // mid-take leaves video with no audio track. Keep the footage and let the
                // normal save path continue; if the file really is unusable, the Photos save
                // fails and the original stays on disk. Multi-camera already preserves its
                // staging on the same failure (`multicam_failed_staging_preserved`).
                let reason = String(describing: error)
                CameraDiagnostics.shared.record("recording_readback_failed_footage_kept", fields: [
                    "mode": stoppedSettings.mode.rawValue,
                    "file_extension": url.pathExtension.lowercased(),
                    "expects_audio": String(expectsAudio),
                    "reason": reason
                ])
                var metadata = result.metadata
                metadata["recordingReadbackFailure"] = reason
                result = result.replacing(
                    metadata: metadata
                )
            }
        }
        do {
            // SOAK301005: shared-sensor Dual Aspect crops each role from this
            // source in its durable processing plan. A generic aspect crop
            // here would discard source pixels and block staging on an extra
            // full-length export before either role can be produced.
            if let url = result.fileURL, result.mode != .cinematic, result.mode != .dualAspect {
                let cropped = await Self.videoAspectCropKeepingOriginal(
                    at: url,
                    aspect: stoppedSettings.aspectRatio,
                    forceLandscape: stoppedSettings.mode == .video && stoppedSettings.forcesLandscapeVideoOutput
                )
                if cropped != url {
                    result = result.replacing(
                        fileURL: .some(cropped)
                    )
                }
            }
            if result.mode == .slowMotion, !deferPostProcessing {
                result = try await retimedVideoResult(result)
            }
            if result.mode == .cinematic {
                result = await cinematicValidatedResult(result)
                guard recordingLifecycleGeneration == stopGeneration else {
                    throw CaptureError.cancelled
                }
                if let recorder = horizonLockRecorder {
                    let videoCallbackQueue = videoFrameQueue ?? frameQueue
                    horizonLockRecorder = nil
                    videoDataMultiplexer.setHorizonLock(processor: horizonLockProcessor, sink: nil,
                                                       transformObserver: horizonLockTransformObserver)
                    horizonLockAudioDelegate?.setSink(nil)
                    configureAudioWaveformDelegate()
                    // Keep the processor running for the cinematic preview,
                    // but wait for callbacks that already captured the old
                    // recording sink before finishing its writer.
                    await drainCaptureCallbackQueue(videoCallbackQueue)
                    await drainCaptureCallbackQueue(audioWaveformQueue)
                    guard recordingLifecycleGeneration == stopGeneration else {
                        throw CaptureError.cancelled
                    }
                    var fields = result.metadata
                    var derivative: URL?
                    do {
                        let rendered = try await recorder.finish()
                        // RECFAIL1116: a derivative cut short by a mid-take writer failure is not the Horizon
                        // copy of this take; the Cinematic original keeps the whole take.
                        if let endedEarly = recorder.endedEarlyFailureDescription {
                            try? FileManager.default.removeItem(at: rendered)
                            throw HorizonLockRecorderError.writer(endedEarly)
                        }
                        if let direct = recorder as? HorizonLockRecorder {
                            airPodsCorrectedVideoOrigin = direct.readback.videoTimelineOriginSeconds.flatMap(audioHostSeconds)
                        }
                        guard recordingLifecycleGeneration == stopGeneration else {
                            throw CaptureError.cancelled
                        }
                        _ = try await Self.validateRecordingTrackReadback(at: rendered, expectsAudio: expectsAudio)
                        guard recordingLifecycleGeneration == stopGeneration else {
                            throw CaptureError.cancelled
                        }
                        if let directRecorder = recorder as? HorizonLockRecorder,
                           directRecorder.didApplyFinalAspectCrop {
                            derivative = rendered
                        } else {
                            derivative = try await Self.applyVideoAspectCropIfNeeded(at: rendered,
                                aspect: stoppedSettings.aspectRatio,
                                forceLandscape: stoppedSettings.forcesLandscapeVideoOutput)
                        }
                        guard recordingLifecycleGeneration == stopGeneration else {
                            throw CaptureError.cancelled
                        }
                        fields["cinematicHorizonDerivative"] = "completed"
                    } catch {
                        guard recordingLifecycleGeneration == stopGeneration else {
                            throw CaptureError.cancelled
                        }
                        fields["cinematicHorizonDerivative"] = "failed"
                        fields["cinematicHorizonError"] = error.localizedDescription
                        var failureFields = ["recorder_error": String(describing: error)]
                        if let directRecorder = recorder as? HorizonLockRecorder {
                            let readback = directRecorder.readback
                            failureFields["received_video_frames"] = String(readback.receivedVideoFrames)
                            failureFields["written_video_frames"] = String(readback.writtenVideoFrames)
                            failureFields["received_audio_samples"] = String(readback.receivedAudioSamples)
                            failureFields["written_audio_samples"] = String(readback.writtenAudioSamples)
                        }
                        CameraDiagnostics.shared.record(error: error,
                            event: "cinematic_horizon_derivative_failed", fields: failureFields)
                    }
                    if recordingLifecycleGeneration == stopGeneration {
                        restoreIdlePreviewConfiguration(for: stoppedSettings)
                    }
                    result = result.replacing(
                        data: .some(nil),
                        pairedVideoURL: .some(derivative),
                        metadata: fields,
                        photoPayload: .some(nil)
                    )
                }
            }
            if shouldSave, let url = result.fileURL {
                let originalSaved = try await saveVideoToLibrary(url, metadataSnapshot: metadataSnapshot)
                guard recordingLifecycleGeneration == stopGeneration else { throw CaptureError.cancelled }
                if result.mode == .cinematic, let derivative = result.pairedVideoURL {
                    // REVTOP1027 (E8): the original is already in Photos here. A failed
                    // derivative save is recorded, not reported as a failed recording.
                    do {
                        let derivativeSaved = try await saveVideoToLibrary(derivative, metadataSnapshot: metadataSnapshot)
                        result.savedToPhotos = originalSaved && derivativeSaved
                    } catch {
                        CameraDiagnostics.shared.record(error: error, event: "cinematic_derivative_save_failed_original_saved")
                        result.savedToPhotos = originalSaved
                    }
                    guard recordingLifecycleGeneration == stopGeneration else { throw CaptureError.cancelled }
                } else {
                    result.savedToPhotos = originalSaved
                }
            }
            guard recordingLifecycleGeneration == stopGeneration else { throw CaptureError.cancelled }
            lifecycle = .ready
            return result
        } catch {
            if recordingLifecycleGeneration == stopGeneration { lifecycle = .failed }
            throw error
        }
    }

    /// VIDASPCROP925: the video presets record 16:9 (the sensor's video raster),
    /// so a 4:3 / 1:1 selection is a centre crop of the finished file. movieOutput
    /// has no per-frame crop, so every recorder's output is cropped uniformly here
    /// after the writer closes — a single re-export pass keyed off the selected
    /// aspect. 16:9 (and any ratio that already matches the source) is a no-op.
    /// LAT6025: the ratio itself lives in `VideoFramingGeometry` so the preview policy
    /// can size the shared writer without duplicating this table.
    static func aspectCropRatio(for aspect: CameraAspectRatio) -> CGFloat? {
        VideoFramingGeometry.videoAspectCropRatio(for: aspect)
    }

    /// REVTOP1027 (E7): a failed landscape framing used to throw before the Photos save, so
    /// the original stayed only in app storage with no recovery job. The take is the user's
    /// footage either way: keep the original, save it, and record the framing failure.
    static func videoAspectCropKeepingOriginal(
        at url: URL,
        aspect: CameraAspectRatio,
        forceLandscape: Bool
    ) async -> URL {
        do {
            return try await applyVideoAspectCropIfNeeded(at: url, aspect: aspect, forceLandscape: forceLandscape)
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "video_framing_failed_original_kept", fields: [
                "aspect": aspect.rawValue,
                "force_landscape": String(forceLandscape),
                "original_exists": String(FileManager.default.fileExists(atPath: url.path))
            ])
            return url
        }
    }

    static func applyVideoAspectCropIfNeeded(
        at url: URL,
        aspect: CameraAspectRatio,
        forceLandscape: Bool = false
    ) async throws -> URL {
        guard let targetLandscapeRatio = forceLandscape
            ? VideoFramingGeometry.landscapeRatio(aspect) : aspectCropRatio(for: aspect) else { return try originalOrFailure() }
        func originalOrFailure() throws -> URL {
            if forceLandscape { throw CaptureError.captureFailed("Saving the landscape framing failed. The original file is kept.") }
            return url
        }
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first else { return try originalOrFailure() }
        guard let naturalSize = try? await track.load(.naturalSize),
              let preferredTransform = try? await track.load(.preferredTransform),
              naturalSize.width > 0, naturalSize.height > 0 else { return try originalOrFailure() }

        // Displayed size after the track's transform (portrait vs landscape).
        let displayedBounds = CGRect(origin: .zero, size: naturalSize)
            .applying(preferredTransform).standardized
        let displayW = displayedBounds.width
        let displayH = displayedBounds.height
        guard displayW > 0, displayH > 0 else { return try originalOrFailure() }
        let isPortrait = displayH > displayW
        // Orient the target ratio to the footage: a portrait take crops to the
        // reciprocal so 4:3 stays 3:4 tall, 1:1 stays square.
        let targetRatio = isPortrait && !forceLandscape ? 1.0 / targetLandscapeRatio : targetLandscapeRatio

        let cropRect = VideoFramingGeometry.cropRect(
            source: CGSize(width: displayW, height: displayH), ratio: targetRatio)
        let renderSize = cropRect.size
        guard renderSize.width > 0, renderSize.height > 0 else { return try originalOrFailure() }
        // Use the same integer-pixel decision as the on-screen readout. A loose
        // aspect tolerance can otherwise retain pixels outside the shown box.
        if renderSize == CGSize(width: displayW, height: displayH) { return url }

        // REVTOP1027: iOS 26 `Configuration` values replace the deprecated mutable composition types.
        let frameRate = (try? await track.load(.nominalFrameRate)) ?? 30
        let duration = (try? await asset.load(.duration)) ?? .positiveInfinity
        var layer = AVVideoCompositionLayerInstruction.Configuration(assetTrack: track)
        // A pure 90/180-degree track rotation puts pixels at negative origins.
        // Normalize the transformed bounds before centering the crop; otherwise
        // export can succeed while sampling entirely outside the image.
        let tx = -displayedBounds.minX - cropRect.minX
        let ty = -displayedBounds.minY - cropRect.minY
        let transform = preferredTransform.concatenating(
            CGAffineTransform(translationX: tx, y: ty)
        )
        layer.setTransform(transform, at: .zero)
        let instruction = AVVideoCompositionInstruction(configuration: .init(
            layerInstructions: [AVVideoCompositionLayerInstruction(configuration: layer)],
            timeRange: CMTimeRange(start: .zero, duration: duration)
        ))
        var compositionConfiguration = AVVideoComposition.Configuration()
        compositionConfiguration.renderSize = renderSize
        compositionConfiguration.sourceTrackIDForFrameTiming = track.trackID
        compositionConfiguration.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(1, frameRate.rounded())))
        compositionConfiguration.instructions = [instruction]
        let composition = AVVideoComposition(configuration: compositionConfiguration)

        let outURL = url.deletingLastPathComponent()
            .appendingPathComponent("cropped-\(aspect.rawValue.replacingOccurrences(of: ":", with: "x"))-\(url.lastPathComponent)")
        try? FileManager.default.removeItem(at: outURL)
        // CRTSAV1005: HighestQuality implicitly encodes H.264. A necessary
        // aspect crop must retain HEVC instead of converting a native HEVC
        // take to AVC and forcing another encode to get HEVC back.
        let formatDescriptions = try await track.load(.formatDescriptions)
        let sourceIsHEVC = formatDescriptions.contains {
            CMFormatDescriptionGetMediaSubType($0) == kCMVideoCodecType_HEVC
        }
        let sourceIsProRes422 = formatDescriptions.contains {
            CMFormatDescriptionGetMediaSubType($0) == kCMVideoCodecType_AppleProRes422
        }
        let cropPreset = sourceIsHEVC
            ? AVAssetExportPresetHEVCHighestQuality
            : (sourceIsProRes422 ? AVAssetExportPresetAppleProRes422LPCM : AVAssetExportPresetHighestQuality)
        let cropStartedAt = ProcessInfo.processInfo.systemUptime
        guard let export = AVAssetExportSession(
            asset: asset,
            presetName: cropPreset
        ) else { return try originalOrFailure() }
        export.videoComposition = composition

        // REVTOP1027: `export(to:as:)` throws instead of reporting through the deprecated
        // `status`/`error` pair.
        var exportError: Error?
        do {
            // SAVEHW1101 (CRITFL1005): keeps the source's rate per pixel and bit depth when it can.
            let wroteAtSourceQuality = try await CompositedVideoWriter.exportKeepingSourceQuality(
                asset: asset, videoComposition: composition, outputURL: outURL, metadata: try await asset.load(.metadata),
                diagnostics: { CameraDiagnostics.shared.record("video_aspect_crop_\($0)", fields: $1) },
                // TLHANG1111 (user: crop only): the take being stopped waits for this crop, and the capture
                // pause waits for that take to end. iPhone 18 interval shots never saved.
                holdsForCapture: false)
            if !wroteAtSourceQuality { try await export.export(to: outURL, as: .mov) }
        } catch {
            exportError = error
        }
        guard exportError == nil, FileManager.default.fileExists(atPath: outURL.path) else {
            CameraDiagnostics.shared.record("video_aspect_crop_failed", fields: [
                "aspect": aspect.rawValue,
                "status": exportError == nil ? "missing_output" : "failed",
                "error": exportError?.localizedDescription ?? "none"
            ])
            try? FileManager.default.removeItem(at: outURL)
            return try originalOrFailure()
        }
        // Replace the original with the cropped file, keeping the original name.
        // REVIEW1111: one swap; the original is not removed before the cropped file is in place.
        do {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: outURL)
        } catch {
            return FileManager.default.fileExists(atPath: outURL.path) ? outURL : try originalOrFailure()
        }
        CameraDiagnostics.shared.record("video_aspect_crop_applied", fields: [
            "aspect": aspect.rawValue,
            "source_codec": sourceIsHEVC ? "hevc" : (sourceIsProRes422 ? "prores422" : "other"),
            "export_preset": cropPreset,
            "duration_ms": String(Int((ProcessInfo.processInfo.systemUptime - cropStartedAt) * 1_000)),
            "render_w": String(Int(renderSize.width)),
            "render_h": String(Int(renderSize.height))
        ])
        return url
    }

    /// PAIDQA1120: with `keepsRecordedBytes`, a file that holds recorded media is left in place (the
    /// launch-time recovery adopts and saves it, as it does after a crash). Returns whether it was kept.
    @discardableResult
    static func removeFailedRecording(at url: URL, stage: String, keepsRecordedBytes: Bool = false) -> Bool {
        if keepsRecordedBytes {
            let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if bytes >= minimumRecoverableRecordingBytes {
                CameraDiagnostics.shared.record("recording_failed_staging_kept_for_recovery", fields: [
                    "stage": stage, "file_extension": url.pathExtension.lowercased(), "bytes": String(bytes)
                ])
                return true
            }
        }
        let existed = FileManager.default.fileExists(atPath: url.path)
        try? FileManager.default.removeItem(at: url)
        CameraDiagnostics.shared.record("recording_failed_staging_removed", fields: [
            "stage": stage,
            "file_extension": url.pathExtension.lowercased(),
            "existed": String(existed),
            "exists_after": String(FileManager.default.fileExists(atPath: url.path))
        ])
        return false
    }

    /// Below this a movie file holds a header at most.
    static let minimumRecoverableRecordingBytes = 256 * 1024

    private static func validateRecordingTrackReadback(
        at url: URL,
        expectsAudio: Bool
    ) async throws -> [String: String] {
        do {
            let readbackStarted = ProcessInfo.processInfo.systemUptime
            let result = try await RecordingReadbackVerifier.verify(
                at: url,
                label: "Recording",
                expectsAudio: expectsAudio,
                maximumVideoForwardPTSGapSeconds: RecordingReadbackVerifier.singleCameraForwardGapLimitSeconds,
                lateAudioStartAllowanceSeconds: RecordingReadbackVerifier.singleCameraLateAudioStartAllowanceSeconds
            )
            if let audioStart = result.timeline.audio.map(\.minimumPresentationSeconds).min(),
               audioStart - result.timeline.video.minimumPresentationSeconds > MediaTrackReadback.startToleranceSeconds {
                CameraDiagnostics.shared.record("recording_audio_started_late", fields: [
                    "late_ms": String(Int((audioStart - result.timeline.video.minimumPresentationSeconds) * 1_000)),
                    "audit": "LATEAUDIO1114"])
            }
            CameraDiagnostics.shared.record("recording_readback_finished", fields: [
                "duration_ms": String(Int((ProcessInfo.processInfo.systemUptime - readbackStarted) * 1_000))
            ])
            let readback = result.timeline
            let geometry = result.geometry
            let measuredFrameRate = result.measuredFrameRate
            let videoStart = readback.video.minimumPresentationSeconds
            let audioStart = readback.firstAudioPresentationSeconds
            let metadata: [String: String] = [
                "recordingFileExtension": url.pathExtension.lowercased(),
                "recordingTrackReadback": "valid",
                "recordingVideoDecode": "true",
                "recordingEncodedWidth": String(geometry.encodedWidth),
                "recordingEncodedHeight": String(geometry.encodedHeight),
                "recordingPresentationWidth": String(geometry.presentationWidth),
                "recordingPresentationHeight": String(geometry.presentationHeight),
                "recordingTrackRotationDegrees": String(format: "%.3f", geometry.rotationDegrees),
                "recordingNominalFrameRate": String(Double(result.nominalFrameRate)),
                "recordingMeasuredFrameRate": String(format: "%.3f", measuredFrameRate),
                "recordingDurationSeconds": String(format: "%.6f", readback.durationSeconds),
                "recordingVideoSampleCount": String(readback.video.sampleCount),
                "recordingAudioSampleCount": String(readback.audioSampleCount),
                "recordingAudioTrackCount": String(readback.audio.count),
                "recordingVideoStartPTS": String(format: "%.6f", videoStart),
                "recordingVideoLastPTS": String(
                    format: "%.6f",
                    readback.video.lastPresentationSeconds
                ),
                "recordingVideoEndPTS": String(format: "%.6f", readback.video.maximumEndSeconds),
                "recordingVideoMaxPTSRegressionMs": String(
                    format: "%.3f",
                    readback.video.maximumRegressionSeconds * 1_000
                ),
                "recordingAudioStartPTS": audioStart.map {
                    String(format: "%.6f", $0)
                } ?? "none",
                "recordingAudioEndPTS": readback.lastAudioEndSeconds.map {
                    String(format: "%.6f", $0)
                } ?? "none",
                "recordingAVStartSkewMs": audioStart.map {
                    String(format: "%.3f", abs($0 - videoStart) * 1_000)
                } ?? "none"
            ]
            CameraDiagnostics.shared.record(
                "recording_track_readback",
                fields: readback.timelineDiagnosticFields.merging([
                    "file_extension": url.pathExtension.lowercased(),
                    "nominal_frame_rate": String(Double(result.nominalFrameRate)),
                    "measured_frame_rate": String(format: "%.3f", measuredFrameRate),
                    "encoded_width": String(geometry.encodedWidth),
                    "encoded_height": String(geometry.encodedHeight),
                    "presentation_width": String(geometry.presentationWidth),
                    "presentation_height": String(geometry.presentationHeight),
                    "track_rotation_degrees": String(format: "%.3f", geometry.rotationDegrees),
                    "video_decode": "true"
                ]) { $1 }
            )
            return metadata
        } catch {
            CameraMediaReadbackAdapter.recordSkewFailure(error)
            CameraDiagnostics.shared.record(
                error: error,
                event: "recording_track_readback_failed",
                fields: {
                    var fields = ["file_extension": url.pathExtension.lowercased()]
                    if let readbackError = error as? MediaTrackReadbackError, case .audioVideoSkew(let evidence) = readbackError {
                        fields.merge(CameraMediaReadbackAdapter.skewFields(evidence)) { _, new in new }
                    }
                    if let readbackError = error as? MediaTrackReadbackError,
                       case .sampleRangeMismatch(_, let detail) = readbackError {
                        fields["range_detail"] = detail
                    }
                    return fields
                }()
            )
            throw CameraMediaReadbackAdapter.captureError(error)
        }
    }

    private func retimedVideoResult(_ result: CaptureResult) async throws -> CaptureResult {
        guard let sourceURL = result.fileURL else { return result }
        let asset = AVURLAsset(url: sourceURL)
        let duration = try await asset.load(.duration)
        guard duration.isNumeric, duration.seconds > 0 else { return result }

        let composition = AVMutableComposition()
        var sourceVideoTrack: AVAssetTrack?
        for mediaType in [AVMediaType.video, .audio] {
            guard let sourceTrack = try await asset.loadTracks(withMediaType: mediaType).first,
                  let targetTrack = composition.addMutableTrack(
                    withMediaType: mediaType,
                    preferredTrackID: kCMPersistentTrackID_Invalid
            ) else { continue }
            if mediaType == .video { sourceVideoTrack = sourceTrack }
            try targetTrack.insertTimeRange(
                CMTimeRange(start: .zero, duration: duration),
                of: sourceTrack,
                at: .zero
            )
            if mediaType == .video {
                targetTrack.preferredTransform = try await sourceTrack.load(.preferredTransform)
            }
        }

        var metadata = result.metadata
        let multiplier: Double
        if result.mode == .slowMotion {
            let nominalFrameRate: Double
            if let sourceVideoTrack {
                nominalFrameRate = Double(try await sourceVideoTrack.load(.nominalFrameRate))
            } else {
                nominalFrameRate = 0
            }
            let capturedFrameRate = nominalFrameRate > 0
                ? nominalFrameRate
                : recordingSettings?.frameRate ?? 120
            multiplier = max(capturedFrameRate / 30, 2)
            metadata["shotguideCapturedFrameRate"] = String(capturedFrameRate)
        } else {
            multiplier = 1 / 15
        }
        composition.scaleTimeRange(
            CMTimeRange(start: .zero, duration: duration),
            toDuration: CMTimeMultiplyByFloat64(duration, multiplier: multiplier)
        )

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShotGuide-\(result.mode.rawValue)-\(UUID().uuidString).mov")
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw CaptureError.captureFailed("The video speed conversion could not be started.")
        }
        if let recordingMetadataSnapshot {
            exporter.metadata = recordingMetadataSnapshot.quickTimeMetadataItems
        }
        try await exporter.export(to: outputURL, as: .mov)
        try? FileManager.default.removeItem(at: sourceURL)
        metadata["shotguideTimeScale"] = String(multiplier)
        return CaptureResult(
            kind: .video,
            fileURL: outputURL,
            mode: result.mode,
            capturedAt: result.capturedAt,
            metadata: metadata,
            savedToPhotos: result.savedToPhotos
        )
    }

    private func cinematicValidatedResult(_ result: CaptureResult) async -> CaptureResult {
        guard let fileURL = result.fileURL else { return result }
        var metadata = result.metadata
        do {
            let asset = AVURLAsset(url: fileURL)
            let identifiers = try await asset.load(.metadata).compactMap { $0.identifier?.rawValue }
            let metadataTracks = try await asset.loadTracks(withMediaType: .metadata)
            metadata["cinematicIntentMetadataPresent"] = String(
                identifiers.contains { $0.localizedCaseInsensitiveContains("cinematic") }
            )
            metadata["cinematicMetadataTrackCount"] = String(metadataTracks.count)
            metadata["cinematicMetadataIdentifiers"] = identifiers.joined(separator: ",")
            CameraDiagnostics.shared.record("cinematic_result_validated", fields: [
                "intent_present": metadata["cinematicIntentMetadataPresent"] ?? "false",
                "metadata_track_count": String(metadataTracks.count)
            ])
        } catch {
            metadata["cinematicValidationError"] = error.localizedDescription
            CameraDiagnostics.shared.record(error: error, event: "cinematic_result_validation_failed")
        }
        return result.replacing(
            metadata: metadata
        )
    }

    func setRecordingWriterFailureObserver(_ observer: (@Sendable (String) -> Void)?) {
        recordingWriterFailureObserver = observer
        // RELFIX1123: the controller installs its observer from a Task after the writer has started. A failure
        // reported before that found no observer and the take ran on to the user's Stop; deliver it now. The
        // controller ignores a second call for a take that is already stopping.
        guard let observer, let settings = recordingSettings, lifecycle != .processing else { return }
        if let timeLapse = timeLapseRecorder {
            if let message = timeLapse.reportedFailureDescription { observer(message) }
        } else if settings.mode != .cinematic, let message = horizonLockRecorder?.endedEarlyFailureDescription {
            observer(message)
        }
    }

    /// RECFAIL1116: hands the take's writer a one-shot failure callback that reaches the screen.
    func installRecordingWriterFailureHandler() {
        // PAIDQA1120: the interval (time-lapse) writer reports through the same path.
        if let timeLapse = timeLapseRecorder {
            let recorderID = ObjectIdentifier(timeLapse)
            timeLapse.setFailureHandler { [weak self] error in
                Task { await self?.handleTimeLapseWriterFailure(error, recorderID: recorderID) }
            }
        }
        guard let sink = horizonLockRecorder else { return }
        let sinkID = ObjectIdentifier(sink)
        sink.setFailureHandler { [weak self] error in
            Task { await self?.handleRecordingWriterFailure(error, sinkID: sinkID) }
        }
    }

    /// RECFAIL1116: the writer stopped accepting media mid-take. Only a writer that is the take (not the
    /// Cinematic derivative, whose original keeps recording) stops the recording.
    func handleRecordingWriterFailure(_ error: Error, sinkID: ObjectIdentifier) {
        guard let sink = horizonLockRecorder, ObjectIdentifier(sink) == sinkID,
              let settings = recordingSettings, settings.mode != .cinematic,
              lifecycle != .processing else {
            CameraDiagnostics.shared.record(error: error, event: "recording_writer_failure_not_take", fields: [
                "audit": "RECFAIL1116"])
            return
        }
        CameraDiagnostics.shared.record(error: error, event: "recording_writer_failed_mid_take", fields: [
            "audit": "RECFAIL1116", "mode": settings.mode.rawValue,
            "observer": String(recordingWriterFailureObserver != nil)])
        recordingWriterFailureObserver?(error.localizedDescription)
    }

    /// PAIDQA1120: the interval writer stopped accepting frames mid-take; stop and keep what was written.
    func handleTimeLapseWriterFailure(_ error: Error, recorderID: ObjectIdentifier) {
        guard let recorder = timeLapseRecorder, ObjectIdentifier(recorder) == recorderID,
              let settings = recordingSettings, lifecycle != .processing else { return }
        CameraDiagnostics.shared.record(error: error, event: "recording_writer_failed_mid_take", fields: [
            "audit": "PAIDQA1120", "mode": settings.mode.rawValue, "writer": "interval",
            "observer": String(recordingWriterFailureObserver != nil)])
        recordingWriterFailureObserver?(error.localizedDescription)
    }

    func pauseRecording() throws {
        if let horizonLockRecorder {
            horizonLockRecorder.setPaused(true)
            if recordingSettings?.mode == .cinematic, movieOutput.isRecording { movieOutput.pauseRecording() }
            LiveVoiceTap.shared.setPaused(true)   // SPEED11130 QK-01
            lifecycle = .paused
            return
        }
        guard recordingSettings?.mode != .timeLapse, timeLapseRecorder == nil else {
            throw CaptureError.unsupported("Time-lapse paused")
        }
        guard movieOutput.isRecording else { throw CaptureError.notRecording }
        guard !movieOutput.isRecordingPaused else { return }
        movieOutput.pauseRecording()
        LiveVoiceTap.shared.setPaused(true)   // SPEED11130 QK-01: the paused span leaves the live voice too
        lifecycle = .paused
    }

    func resumeRecording() throws {
        if let horizonLockRecorder {
            horizonLockRecorder.setPaused(false)
            if recordingSettings?.mode == .cinematic, movieOutput.isRecordingPaused { movieOutput.resumeRecording() }
            LiveVoiceTap.shared.setPaused(false)   // SPEED11130 QK-01
            lifecycle = .recording
            return
        }
        guard recordingSettings?.mode != .timeLapse else {
            throw CaptureError.unsupported("Time-lapse paused")
        }
        guard movieOutput.isRecording else { throw CaptureError.notRecording }
        guard movieOutput.isRecordingPaused else { return }
        movieOutput.resumeRecording()
        LiveVoiceTap.shared.setPaused(false)   // SPEED11130 QK-01
        lifecycle = .recording
    }

    func selectLens(id: String) throws {
        guard let lens = capability.lenses.first(where: { $0.id == id }) else {
            throw CaptureError.unsupported("Lens \(id)")
        }
        var settings = currentSettings
        settings.position = lens.position
        settings.lensID = lens.id
        currentSettings = settings
        try configureSession(for: settings)
    }

    @discardableResult
    func setZoomFactor(_ zoomFactor: Double) async throws -> CaptureCapability {
        guard let device = currentVideoInput?.device else { throw CaptureError.notConfigured }
        // RELFIX1123: NaN passes min/max and AVFoundation raises on a NaN zoom factor.
        guard zoomFactor.isFinite else { throw CaptureError.unsupported("Zoom factor") }
        zoomOperationGeneration &+= 1
        let operationGeneration = zoomOperationGeneration
        try Task.checkCancellation()
        try device.lockForConfiguration()
        let applied = clampedHardwareZoomFactor(forDisplayFactor: zoomFactor, device: device)
        device.videoZoomFactor = applied
        horizonLockProcessor?.setStabilizationProjection(
            fieldOfView: Double(device.activeFormat.videoFieldOfView), zoom: Double(applied))
        device.unlockForConfiguration()
        let readback = await settledZoomReadback(
            for: device,
            requestedDisplayFactor: zoomFactor,
            lenses: capability.lenses
        )
        try Task.checkCancellation()
        guard operationGeneration == zoomOperationGeneration,
              currentVideoInput?.device === device else {
            throw CancellationError()
        }
        let appliedDisplayFactor = readback.appliedDisplayFactor
        currentSettings.zoomFactor = appliedDisplayFactor
        let requestedHardwareFactor = hardwareZoomFactor(
            forDisplayFactor: zoomFactor,
            device: device
        )
        var refreshedCapability = refreshedActiveCapability()
        refreshedCapability.zoomReadback = readback
        capability = refreshedCapability
        CameraDiagnostics.shared.record("camera_zoom_applied", fields: [
            "mode": currentSettings.mode.rawValue,
            "requested_display_factor": String(zoomFactor),
            "requested_hardware_factor": String(describing: requestedHardwareFactor),
            "applied_hardware_factor": String(describing: device.videoZoomFactor),
            "applied_display_factor": String(appliedDisplayFactor),
            "device": device.uniqueID,
            "device_type": device.deviceType.rawValue,
            "primary_constituent": readback.activeLensID ?? "unavailable",
            "primary_constituent_kind": readback.activeLensKind?.rawValue ?? "unavailable",
            "zoom_source": readback.source.rawValue,
            "fallback_reason": readback.fallbackReason
        ])
        return refreshedCapability
    }

    func focus(at point: CGPoint) async throws {
        guard let device = currentVideoInput?.device else { throw CaptureError.notConfigured }
        let normalizedPoint = CGPoint(x: min(max(point.x, 0), 1), y: min(max(point.y, 0), 1))
        if currentSettings.mode == .cinematic,
           currentVideoInput?.isCinematicVideoCaptureEnabled == true {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            switch currentSettings.cinematicFocusBehavior {
            case .automatic:
                device.setCinematicVideoTrackingFocus(at: normalizedPoint, focusMode: .weak)
            case .tracking:
                device.setCinematicVideoTrackingFocus(at: normalizedPoint, focusMode: .strong)
            case .fixed:
                device.setCinematicVideoFixedFocus(at: normalizedPoint, focusMode: .strong)
            }
            currentSettings.focusPoint = normalizedPoint
            return
        }
        if currentSettings.focusControlMode == .manual { return }
        guard device.isFocusPointOfInterestSupported else {
            // Fixed-focus ultra-wide cameras still support tap exposure. A
            // no-op focus request must not abort the following exposure step.
            CameraDiagnostics.shared.record("focus_point_skipped_fixed_focus", fields: [
                "device_type": device.deviceType.rawValue
            ])
            return
        }
        try device.lockForConfiguration()
        device.focusPointOfInterest = normalizedPoint
        configureAutomaticMacro(
            for: device,
            prioritizesRequestedPhysicalLens: currentSettings.mode == .cinematic
        )
        if device.isFocusModeSupported(.continuousAutoFocus) {
            device.focusMode = .continuousAutoFocus
        } else if device.isFocusModeSupported(.autoFocus) {
            device.focusMode = .autoFocus
        }
        currentSettings.focusPoint = device.focusPointOfInterest
        device.unlockForConfiguration()

        // Let the hardware settle before returning. This prevents a rapid
        // focus/exposure gesture from racing the virtual-camera fallback.
        for _ in 0..<8 where device.isAdjustingFocus {
            try await Task.sleep(nanoseconds: 25_000_000)
        }

        if device.isAdjustingFocus,
           device.isVirtualDevice {
            try device.lockForConfiguration()
            configureAutomaticMacro(
                for: device,
                prioritizesRequestedPhysicalLens: currentSettings.mode == .cinematic
            )
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
            device.unlockForConfiguration()
        }
    }

    func photoTelephotoNearFocusLimit() -> Int? {
        guard currentSettings.mode == .photo,
              currentSettings.focusControlMode == .automatic,
              let device = currentVideoInput?.device,
              device.deviceType == .builtInTelephotoCamera,
              !device.isAdjustingFocus,
              device.minimumFocusDistance >= 0, device.lensPosition <= 0.05 else { return nil }
        return device.minimumFocusDistance
    }

    func expose(at point: CGPoint) throws {
        guard let device = currentVideoInput?.device else { throw CaptureError.notConfigured }
        if currentSettings.exposureControlMode == .manual { return }
        guard device.isExposurePointOfInterestSupported else {
            throw CaptureError.unsupported("Exposure point")
        }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.exposurePointOfInterest = CGPoint(x: min(max(point.x, 0), 1), y: min(max(point.y, 0), 1))
        if device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposureMode = .continuousAutoExposure
        } else if device.isExposureModeSupported(.autoExpose) {
            device.exposureMode = .autoExpose
        }
        currentSettings.exposurePoint = device.exposurePointOfInterest
    }

    @discardableResult
    func setExposureBias(_ bias: Float) async throws -> Float {
        guard let device = currentVideoInput?.device else { throw CaptureError.notConfigured }
        guard bias.isFinite else { throw CaptureError.unsupported("Exposure bias value") }
        guard device.isExposureModeSupported(.continuousAutoExposure)
            || device.isExposureModeSupported(.autoExpose)
            || device.isExposureModeSupported(.locked) else {
            throw CaptureError.unsupported("Exposure bias")
        }
        let minimum = device.minExposureTargetBias
        let maximum = device.maxExposureTargetBias
        guard minimum.isFinite, maximum.isFinite, minimum <= maximum else {
            throw CaptureError.unsupported("Exposure bias range")
        }
        let clamped = min(max(bias, minimum), maximum)
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if device.exposureMode == .custom {
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            } else if device.isExposureModeSupported(.autoExpose) {
                device.exposureMode = .autoExpose
            }
        }
        currentSettings.exposureBias = clamped
        CameraDiagnostics.shared.record("exposure_bias_requested", fields: [
            "requested": String(bias),
            "applied": String(clamped),
            "minimum": String(minimum),
            "maximum": String(maximum),
            "device": device.uniqueID
        ])
        return await withCheckedContinuation { continuation in
            device.setExposureTargetBias(clamped) { _ in
                continuation.resume(returning: clamped)
            }
        }
    }

    func setFocusExposureLocked(_ locked: Bool) throws {
        guard let device = currentVideoInput?.device else { throw CaptureError.notConfigured }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if locked {
            guard device.isFocusModeSupported(.locked), device.isExposureModeSupported(.locked) else {
                throw CaptureError.unsupported("AE/AF lock")
            }
            device.focusMode = .locked
            device.exposureMode = .locked
        } else {
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
        }
        currentSettings.focusExposureLocked = locked
    }

    /// Applies the cinematic simulated aperture in place so the slider does
    /// not rebuild the capture graph on every drag.
    @discardableResult
    func setSimulatedAperture(_ aperture: Float) throws -> CaptureCapability {
        guard aperture.isFinite else {
            throw CaptureError.unsupported("Cinematic aperture")
        }
        guard currentSettings.mode == .cinematic,
              let input = currentVideoInput,
              input.isCinematicVideoCaptureEnabled,
              let device = currentVideoInput?.device,
              device.activeFormat.isCinematicVideoCaptureSupported else {
            throw CaptureError.unsupported("Cinematic aperture")
        }
        let minimum = device.activeFormat.minSimulatedAperture
        let maximum = device.activeFormat.maxSimulatedAperture
        guard minimum.isFinite, maximum.isFinite, minimum <= maximum else {
            throw CaptureError.unsupported("Cinematic aperture range")
        }
        let applied = min(max(aperture, minimum), maximum)
        try device.lockForConfiguration()
        input.simulatedAperture = applied
        device.unlockForConfiguration()
        currentSettings.simulatedAperture = applied
        var refreshed = refreshedActiveCapability()
        refreshed.cinematicStatus = cinematicCapabilityStatus(
            for: refreshed,
            device: device,
            input: input
        )
        refreshed.hardwareApertureStatus = hardwareApertureCapabilityStatus(device: device)
        capability = refreshed
        CameraDiagnostics.shared.record("cinematic_aperture_applied", fields: [
            "requested": String(aperture),
            "applied": String(applied),
            "minimum": String(minimum),
            "maximum": String(maximum),
            "device": device.uniqueID,
            "status": refreshed.cinematicStatus.readbackValue
        ])
        return refreshed
    }

    func applyManualControls(_ settings: ShotGuideCaptureSettings) throws {
        guard let device = currentVideoInput?.device else { throw CaptureError.notConfigured }
        currentSettings.exposureControlMode = settings.exposureControlMode
        currentSettings.manualISO = settings.manualISO
        currentSettings.manualExposureDurationSeconds = settings.manualExposureDurationSeconds
        currentSettings.focusControlMode = settings.focusControlMode
        currentSettings.manualFocusPosition = settings.manualFocusPosition
        currentSettings.whiteBalanceControlMode = settings.whiteBalanceControlMode
        currentSettings.whiteBalanceTemperature = settings.whiteBalanceTemperature
        currentSettings.whiteBalanceTint = settings.whiteBalanceTint
        currentSettings.portraitEffects = settings.portraitEffects
        try configureDevice(device, for: currentSettings)
    }

    func setCinematicFocusBehavior(_ behavior: CaptureCinematicFocusBehavior) throws {
        guard currentSettings.mode == .cinematic,
              let input = currentVideoInput,
              input.isCinematicVideoCaptureEnabled,
              let device = currentVideoInput?.device else {
            throw CaptureError.unsupported("Cinematic focus")
        }
        let point = currentSettings.focusPoint ?? CGPoint(x: 0.5, y: 0.5)
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        switch behavior {
        case .automatic:
            device.setCinematicVideoTrackingFocus(at: point, focusMode: .weak)
        case .tracking:
            device.setCinematicVideoTrackingFocus(at: point, focusMode: .strong)
        case .fixed:
            device.setCinematicVideoFixedFocus(at: point, focusMode: .strong)
        }
        currentSettings.cinematicFocusBehavior = behavior
    }

    func focusCinematicSubject(command: CinematicFocusCommand) throws -> CinematicFocusResult {
        guard currentSettings.mode == .cinematic,
              let input = currentVideoInput,
              input.isCinematicVideoCaptureEnabled,
              let device = currentVideoInput?.device else {
            throw CaptureError.unsupported("Cinematic subject tracking")
        }

        let point = CGPoint(
            x: min(max(command.normalizedPoint.x, 0), 1),
            y: min(max(command.normalizedPoint.y, 0), 1)
        )
        CameraDiagnostics.shared.beginCinematicFocusAttempt(fields: [
            "object_id": command.objectID.map(String.init) ?? "none",
            "point_x": String(describing: point.x),
            "point_y": String(describing: point.y),
            "behavior": command.behavior.rawValue
        ])

        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }

        let result: CinematicFocusResult
        if command.behavior == .fixed {
            device.setCinematicVideoFixedFocus(at: point, focusMode: .strong)
            result = .fixedPoint(point)
        } else if let objectID = command.objectID,
                  cinematicMetadataMonitor.contains(objectID: objectID) {
            let strong = command.behavior == .tracking
            device.setCinematicVideoTrackingFocus(
                detectedObjectID: objectID,
                focusMode: strong ? .strong : .weak
            )
            result = .trackedObject(objectID, strong: strong)
        } else {
            device.setCinematicVideoTrackingFocus(at: point, focusMode: .weak)
            result = .trackedPoint(point, weak: true)
        }
        currentSettings.cinematicFocusBehavior = command.behavior
        currentSettings.focusPoint = point
        let resultName: String
        switch result {
        case .trackedObject:
            resultName = "object"
        case .trackedPoint:
            resultName = "weak_point"
        case .fixedPoint:
            resultName = "fixed_point"
        }
        CameraDiagnostics.shared.completeCinematicFocusAttempt(fields: [
            "result": resultName,
            "object_id": command.objectID.map(String.init) ?? "none",
            "behavior": command.behavior.rawValue
        ])
        return result
    }

    func setVideoRotationAngle(
        _ angle: CGFloat,
        physicalOrientation: CameraPhysicalOrientation = .portrait,
        usesHorizonLevelRotation: Bool = true,
        sensorRotationOverrides: [MultiCameraRole: Double] = [:]
    ) {
        guard angle.isFinite, timeLapseRecorder == nil,
              horizonLockRecorder == nil else { return }
        // Horizon Lock owns orientation itself: it bakes the continuous roll
        // (and, for the level modes, the cardinal reference) into the frame
        // pixels. Re-applying a 90° cardinal video rotation here on every
        // portrait↔landscape change fought that — the connection angle jumped
        // 0↔90↔180↔270 and the preview snapped with it, and rewriting the
        // processor's base rotation shifted the correction mid-stream so the
        // horizon stopped holding. While Horizon Lock is active in video mode,
        // hold the cardinal rotation fixed and do not disturb the processor's
        // orientation; the roll correction already covers every device angle.
        if (currentSettings.singleCameraMode == .video || currentSettings.mode == .cinematic),
           currentSettings.horizonLockMode.isEnabled,
           horizonLockProcessor != nil {
            self.physicalOrientation = physicalOrientation
            CameraDiagnostics.shared.record("capture_rotation_suppressed_horizon_lock", fields: [
                "requested_angle": String(describing: angle),
                "held_angle": String(describing: videoRotationAngle),
                "mode": currentSettings.horizonLockMode.rawValue,
                "physical_orientation": physicalOrientation.rawValue
            ])
            return
        }
        videoRotationAngle = angle
        self.physicalOrientation = physicalOrientation
        self.usesHorizonLevelRotation = usesHorizonLevelRotation
        self.sensorRotationOverrides = sensorRotationOverrides
        orientationEpoch &+= 1
        refreshSensorOrientationSnapshot()
        configureVideoConnections(
            mirrorFrontCamera: currentSettings.mirrorFrontCamera
                && currentSettings.position == .front,
            stabilization: currentSettings.mode == .timeLapse
                || (currentSettings.singleCameraMode == .video && currentSettings.horizonLockMode.isEnabled)
                ? currentSettings.stabilization
                : nil
        )
        horizonLockProcessor?.setOrientation(
            baseRotationDegrees: horizonFrameBaseRotationDegrees,
            mirrored: Self.horizonFrameIsHandednessFlipped(currentSettings),
            effectiveHostTimestamp: CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock()))
        )
        for (outputIndex, output) in session.outputs.enumerated() {
            for (connectionIndex, connection) in output.connections.enumerated() {
                CameraDiagnostics.shared.record("capture_connection_orientation_readback", fields: [
                    "orientation_epoch": String(orientationEpoch),
                    "output_index": String(outputIndex),
                    "output_type": String(describing: type(of: output)),
                    "connection_index": String(connectionIndex),
                    "media_types": connection.inputPorts.map { $0.mediaType.rawValue }.joined(separator: ","),
                    "requested_rotation": String(describing: angle),
                    "actual_rotation": String(describing: connection.videoRotationAngle),
                    "mirrored": String(connection.isVideoMirrored),
                    "enabled": String(connection.isEnabled),
                    "active": String(connection.isActive),
                    "stabilization_requested": String(connection.preferredVideoStabilizationMode.rawValue),
                    "stabilization_actual": String(connection.activeVideoStabilizationMode.rawValue)
                ])
            }
        }
        CameraDiagnostics.shared.record("capture_rotation_applied", fields: [
            "angle": String(describing: angle),
            "output_count": String(session.outputs.count),
            "physical_orientation": physicalOrientation.rawValue,
            "orientation_epoch": String(orientationEpoch)
        ])
    }

    func setTorchLevel(_ level: Float) throws {
        guard let device = currentVideoInput?.device, device.hasTorch else {
            throw CaptureError.unsupported("Torch")
        }
        // RELFIX1123: NaN passes min/max and reaches setTorchModeOn(level:).
        let clamped = level.isFinite ? min(max(level, 0), 1) : 0
        CameraDiagnostics.shared.record("torch_call", fields: [
            "source": "single_setTorchLevel", "level": String(clamped), "before_active": String(device.isTorchActive),
            "session_running": String(session.isRunning)
        ])
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if clamped == 0 {
            device.torchMode = .off
        } else {
            try device.setTorchModeOn(level: clamped)
        }
        currentSettings.torchLevel = clamped
    }

    func configureSession(
        for settings: ShotGuideCaptureSettings,
        preparesRecording: Bool = false,
        horizonSupportResolution preflightedHorizonSupportResolution: HorizonLockSupportResolution? = nil
    ) throws {
        // ACTMODE1024: a heat band that arrived during the previous take is
        // adopted here, before the graph is rebuilt, instead of racing the
        // recording-finish callbacks.
        adoptPendingStabilizationThermalBandIfIdle(for: settings)
        let wasRunning = session.isRunning
        let previousSettings = lastConfiguredSettings
        let wasMultiCam = session is AVCaptureMultiCamSession
        let horizonSupportResolution = preflightedHorizonSupportResolution
            ?? resolveHorizonLockSupport(for: settings, resolvedDevice: nil)
        let horizonSupport = horizonSupportResolution.support
        guard horizonSupport.isSupported else {
            throw CaptureError.unsupported(horizonSupport.reason ?? "Horizon Lock")
        }
        replaceSessionIfNeeded(multiCam: false)
        do {
            try configureSessionGraphPreservingRecording(
                for: settings,
                preparesRecording: preparesRecording,
                horizonSupportResolution: horizonSupportResolution
            )
        } catch {
            let configurationError = error
            if let previousSettings {
                replaceSessionIfNeeded(multiCam: wasMultiCam)
                currentSettings = previousSettings
                do {
                    try configureSessionGraph(for: previousSettings)
                    if wasRunning && !session.isRunning { sessionRuntime.startRunning() }
                } catch {
                    CameraDiagnostics.shared.record(error: error, event: "video_graph_restore_failed")
                }
            }
            throw configurationError
        }
        lastConfiguredSettings = settings
        // TFIX1026A: the deferred-delivery switch is only applied inside this
        // transaction, so this is the one place that can say what the session was
        // actually configured with. Recording and burst configure through here as
        // well, so a later shutter press compares against the real state.
        configuredBakesPhotoEffects = bakesPhotoEffects
        awaitsFirstStillAfterStart = true
        if wasRunning && !session.isRunning {
            // FSTALL1026A: this restart is the one that froze on 2026-10-26 — the
            // session was running before the graph changed, so the start happened
            // here rather than in the caller.
            try startSessionWithWatchdog(phase: "configure", mode: settings.mode)
        }
        refreshMicrophoneDirection()
    }

    // ACTLAT1006 / CODEREV1107 G2-16: an optional preview must not trigger the
    // Enhanced-audio single-input fallback. Retire an invalid graph and retry
    // the same capture settings and session family once with only that preview
    // branch excluded.
    private func configureSessionGraphPreservingRecording(
        for settings: ShotGuideCaptureSettings, preparesRecording: Bool,
        horizonSupportResolution: HorizonLockSupportResolution
    ) throws {
        do {
            try configureSessionGraph(
                for: settings,
                preparesRecording: preparesRecording,
                horizonSupportResolution: horizonSupportResolution
            )
        } catch {
            guard wantsFastIndependentVideoPreview(for: settings) else {
                throw error
            }
            CameraDiagnostics.shared.record(
                error: error,
                event: "optional_preview_branch_rejected_retrying",
                fields: [
                    "mode": settings.mode.rawValue,
                    "stabilization": settings.effectiveVideoStabilizationChoice.rawValue
                ]
            )
            requiresGraphReplacement = true
            try configureSessionGraph(
                for: settings,
                preparesRecording: preparesRecording,
                horizonSupportResolution: horizonSupportResolution,
                excludeOptionalPreviewBranch: true
            )
        }
    }

    // CRASH1001A: outputs carry Fig session identity. Never attach an output
    // from a retired graph to a fresh session while its detach notification drains.
    func renewSessionOutputs() {
        metadataOutput.setMetadataObjectsDelegate(nil, queue: nil)
        photoOutput = AVCapturePhotoOutput()
        movieOutput = AVCaptureMovieFileOutput()
        videoDataOutput = AVCaptureVideoDataOutput()
        depthDataOutput = AVCaptureDepthDataOutput()
        audioDataOutput = AVCaptureAudioDataOutput()
        metadataOutput = AVCaptureMetadataOutput()
        metadataOutput.setMetadataObjectsDelegate(cinematicMetadataMonitor, queue: frameQueue)
        CameraDiagnostics.shared.record("single_session_outputs_renewed")
    }
}
