@preconcurrency import AVFoundation
import AudioToolbox
import CameraContracts
import CameraCore
import CameraHardwareKit
import CameraLUTRender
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
    // STAB270001: settled connection readback for explicit real-device validation only.
    func stabilizationProbeReadback() -> [String: String] {
        guard CameraPerformanceProbe.enabled,
              LaunchArguments.has(.uiTestPerformanceStabilization) else { return [:] }
        var fields: [String: String] = [
            "service_strength": currentSettings.shakeStabilizationStrength.rawValue,
            "service_fallback": currentSettings.stabilization.rawValue,
            "service_horizon": String(currentSettings.horizonLockMode.isEnabled),
            "translation_enabled": String(horizonLockProcessor?.translationEnabledValue ?? false),
            "roll_enabled": String(horizonLockProcessor?.rollEnabledValue ?? false),
            "movie_recording": String(movieOutput.isRecording),
            "horizon_recording": String(horizonLockRecorder != nil)
        ]
        for (name, output) in [("movie", movieOutput as AVCaptureOutput), ("data", videoDataOutput as AVCaptureOutput)] {
            fields[name + "_attached"] = String(session.outputs.contains { $0 === output })
            if let connection = output.connection(with: .video) {
                fields[name + "_supported"] = String(connection.isVideoStabilizationSupported)
                fields[name + "_preferred"] = String(connection.preferredVideoStabilizationMode.rawValue)
                fields[name + "_active"] = String(connection.activeVideoStabilizationMode.rawValue)
            }
        }
        fields["data_preview_sized"] = String(videoDataOutput.deliversPreviewSizedOutputBuffers)
        fields["hardware_cost"] = String(session.hardwareCost)
        // ACTMODE1024: the probe must report the policy outcome, not just the
        // connection raw values, otherwise a UI test cannot tell "requested but
        // degraded" from "applied as asked".
        let movieResolution = stabilizationResolution(for: movieOutput.connection(with: .video))
        fields["intent"] = currentSettings.effectiveVideoStabilizationIntent.rawValue
        fields["movie_resolved"] = movieResolution.resolved.rawValue
        fields["movie_resolved_mode"] = String(movieResolution.resolved.modeRawValue)
        fields["movie_reason"] = movieResolution.reason?.rawValue ?? "none"
        fields["movie_degraded"] = String(movieResolution.isDegraded)
        fields["movie_terminal_off"] = String(movieResolution.isTerminalOff)
        fields["movie_candidates"] = movieResolution.candidates.map(\.rawValue).joined(separator: ",")
        fields["movie_candidate_modes"] = movieResolution.candidates
            .map { String($0.modeRawValue) }.joined(separator: ",")
        fields["action_state"] = VideoModeStabilizationPolicy
            .actionState(movieResolution)?.diagnosticValue ?? "not_action"
        fields["thermal_band"] = stabilizationThermalBand.rawValue
        fields["pending_thermal_band"] = pendingStabilizationThermalBand?.rawValue ?? "none"
        if let device = currentVideoInput?.device {
            fields["movie_candidate_support"] = movieResolution.candidates.map { preference in
                guard let mode = VideoStabilizationConnectionRuntime.nativeMode(for: preference) else {
                    return "\(preference.modeRawValue)=unknown"
                }
                return "\(preference.modeRawValue)="
                    + String(device.activeFormat.isVideoStabilizationModeSupported(mode))
            }.joined(separator: ",")
        }
        let dataResolution = stabilizationResolution(for: videoDataOutput.connection(with: .video))
        fields["data_resolved"] = dataResolution.resolved.rawValue
        fields["data_resolved_mode"] = String(dataResolution.resolved.modeRawValue)
        fields["data_reason"] = dataResolution.reason?.rawValue ?? "none"
        fields["data_degraded"] = String(dataResolution.isDegraded)
        fields["data_candidates"] = dataResolution.candidates.map(\.rawValue).joined(separator: ",")
        fields["data_applied_preference"] = fields["data_preferred"]
            .flatMap { Int($0) }
            .flatMap { VideoConnectionStabilizationPreference(modeRawValue: $0) }
            .map(\.rawValue) ?? "unavailable"
        fields["data_carries_recording_samples"] = String(
            VideoModeStabilizationPolicy.videoDataOutputCarriesRecordingSamples(
                for: currentSettings.singleCameraMode,
                horizonLockEnabled: currentSettings.horizonLockMode.isEnabled,
                timeLapseIntervalSeconds: currentSettings.timeLapseIntervalSeconds
            ) || usesSharedHighRateMovieData(for: currentSettings)
        )
        if let device = currentVideoInput?.device {
            let size = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
            fields["device_format"] = "\(size.width)x\(size.height)"
            fields["device_fps"] = String(1 / device.activeVideoMinFrameDuration.seconds)
            fields["device_lens"] = device.deviceType.rawValue
            fields["device_format_fov_degrees"] = String(device.activeFormat.videoFieldOfView)
            fields["device_format_fov_source"] = "AVCaptureDevice.activeFormat.videoFieldOfView"
            fields["iso"] = String(device.iso)
            fields["exposure_seconds"] = String(device.exposureDuration.seconds)
        }
        return fields
    }

    // ACTLAT1006: measure capture-matched vs causal preview on one unchanged
    // real-device graph. The opt-in probe does not touch recording preferences.
    func setPreviewStabilizationForLatencyProbe(captureMatched: Bool) {
        let arguments = ProcessInfo.processInfo.arguments
        guard CameraPerformanceProbe.enabled,
              LaunchArguments.contains(arguments, .uiTestPerformanceStabilization),
              LaunchArguments.contains(arguments, .uiTestNoPreferencePersistence) else { return }
        if captureMatched {
            let output = videoDataOutput
            guard let connection = output.connection(with: .video) else { return }
            // STBAUT1011: test-only comparison against the former system Auto.
            // Normal capture always resolves Auto through the low-latency policy.
            if currentSettings.effectiveVideoStabilizationChoice == .auto {
                _ = VideoStabilizationConnectionRuntime.applySystemAutomaticLatencyProbe(to: connection)
            } else {
                _ = VideoStabilizationConnectionRuntime.apply(VideoModeStabilizationPolicy.movieOutputPreference(
                    for: currentSettings.singleCameraMode, horizonLockEnabled: currentSettings.horizonLockMode.isEnabled,
                    shakeStrength: currentSettings.shakeStabilizationStrength, fallback: currentSettings.stabilization,
                    choice: currentSettings.effectiveVideoStabilizationChoice), to: connection)
            }
        } else {
            configureVideoConnections(mirrorFrontCamera: currentSettings.position == .front
                && currentSettings.mirrorFrontCamera, stabilization: currentSettings.stabilization)
        }
    }

    func timeLapseDeviceReadback(settings: ShotGuideCaptureSettings) -> [String: String] {
        guard let device = currentVideoInput?.device else {
            return ["low_light_readback": "device_unavailable"]
        }
        let exposureDuration = CMTimeGetSeconds(device.exposureDuration)
        let snapshot = TimeLapseLowLightSnapshot(
            iso: Double(device.iso),
            maximumISO: Double(device.activeFormat.maxISO),
            exposureDurationSeconds: exposureDuration
        )
        let connection = videoDataOutput.connection(with: .video)
        return [
            "low_light": String(snapshot.isLowLight),
            "low_light_iso": String(device.iso),
            "low_light_iso_ratio": String(snapshot.isoRatio),
            "low_light_exposure_seconds": String(snapshot.exposureDurationSeconds),
            "low_light_boost_supported": String(device.isLowLightBoostSupported),
            "low_light_boost_enabled": String(device.isLowLightBoostEnabled),
            "stabilization_requested": settings.stabilization.rawValue,
            "stabilization_supported": String(connection?.isVideoStabilizationSupported == true),
            "stabilization_applied": connection.map {
                String($0.activeVideoStabilizationMode.rawValue)
            } ?? "unavailable"
        ]
    }

    func configureVideoConnections(
        mirrorFrontCamera: Bool,
        stabilization: CaptureStabilization?
    ) {
        let carriesRecordingSamples = VideoModeStabilizationPolicy.videoDataOutputCarriesRecordingSamples(
            for: currentSettings.singleCameraMode,
            horizonLockEnabled: currentSettings.horizonLockMode.isEnabled,
            timeLapseIntervalSeconds: currentSettings.timeLapseIntervalSeconds
        ) || usesSharedHighRateMovieData(for: currentSettings)
        // APICAM1105: automatic low-light noise reduction targets movie outputs; a data output that records asks for it.
        if #available(iOS 27.0, *), carriesRecordingSamples {
            videoDataOutput.connection(with: .video)?.automaticallyEnablesLowLightVideoNoiseReduction = true
        }
        for output in session.outputs {
            guard let connection = output.connection(with: .video) else { continue }
            let isVideoDataOutput = output === videoDataOutput
            let rotationAngle: CGFloat
            if isVideoDataOutput {
                rotationAngle = CGFloat(
                    sensorOrientationSnapshot.map { previewRotationAngle(for: $0) }
                        ?? Double(videoRotationAngle)
                )
            } else {
                rotationAngle = CGFloat(
                    sensorOrientationSnapshot.map {
                        orientationResolution(for: $0).captureRotationDegrees
                    } ?? Double(videoRotationAngle)
                )
            }
            let dataResolution: VideoStabilizationResolution? = isVideoDataOutput
                ? currentSettings.videoStabilizationResolution(thermalBand: stabilizationThermalBand, supports: { preference in
                    guard let mode = VideoStabilizationConnectionRuntime.nativeMode(for: preference) else {
                        return false
                    }
                    return connection.isVideoStabilizationSupported
                        && currentVideoInput?.device.activeFormat
                            .isVideoStabilizationModeSupported(mode) == true
                })
                : nil
            let recordingPreference = dataResolution?.resolved
            let preference: VideoConnectionStabilizationPreference? = recordingPreference.map { requested in
                // ACTLAT1006: MovieFileOutput retains Action. The independent
                // display output can use causal hardware EIS without lookahead.
                VideoModeStabilizationPolicy.previewDataPreference(
                    recordingPreference: requested,
                    carriesRecordingSamples: carriesRecordingSamples,
                    previewSized: videoDataOutput.deliversPreviewSizedOutputBuffers,
                    supportsPreviewOptimized: connection.isVideoStabilizationSupported && currentVideoInput?.device.activeFormat
                        .isVideoStabilizationModeSupported(.previewOptimized) == true,
                    supportsLowLatency: connection.isVideoStabilizationSupported && currentVideoInput?.device.activeFormat
                        .sgSupportsLowLatencyStabilization == true,
                    supportsStandard: connection.isVideoStabilizationSupported && currentVideoInput?.device.activeFormat
                        .isVideoStabilizationModeSupported(.standard) == true
                )
            }
            let readback = VideoCaptureConnectionRuntime.apply(
                // PHJIT27001: a physical orientation change need not rewrite
                // the fixed photo preview connection's existing transform.
                rotationAngle: connection.videoRotationAngle == rotationAngle ? nil : rotationAngle,
                mirrored: connection.isVideoMirrored == mirrorFrontCamera ? nil : mirrorFrontCamera,
                stabilization: preference,
                to: connection
            )
            // CINLAT1006: distinguish a supported fast request from a fallback
            // and from the active value, which can settle after configuration.
            if output === videoDataOutput, currentSettings.mode == .cinematic {
                CameraDiagnostics.shared.record("cinematic_preview_stabilization_applied", fields: [
                    "recording_preference": recordingPreference?.rawValue ?? "unchanged",
                    "preview_preference": preference?.rawValue ?? "unchanged",
                    "carries_recording_samples": String(carriesRecordingSamples),
                    "preview_sized": String(videoDataOutput.deliversPreviewSizedOutputBuffers),
                    "connection_supported": String(connection.isVideoStabilizationSupported),
                    "preferred_mode": readback.map { String($0.preferredModeRawValue) } ?? "unavailable",
                    "active_mode": readback.map { String($0.activeModeRawValue) } ?? "unavailable",
                    "readback_phase": "configuration",
                    "reason": !connection.isVideoStabilizationSupported ? "connection_stabilization_unsupported"
                        : carriesRecordingSamples ? "recording_samples_preserved"
                        : preference == .cinematicExtended ? "fast_preview_format_unsupported"
                        : "independent_preview_requested"
                ])
            }
            // ACTMODE1024: the data route used to record nothing, so Horizon
            // Lock + Action had no stabilization row at all. This runs before
            // the readback guard, so a request that failed to apply is still
            // recorded as a resolution.
            if isVideoDataOutput, let dataResolution {
                recordStabilizationResolution(
                    dataResolution,
                    output: "videoDataOutput",
                    settings: currentSettings,
                    appliedMode: readback?.preferredModeRawValue,
                    carriesRecordingSamples: carriesRecordingSamples
                )
            }
            guard isVideoDataOutput, let readback else { continue }
            if currentSettings.singleCameraMode == .video,
               !currentSettings.horizonLockMode.isEnabled {
                CameraDiagnostics.shared.record("shake_stabilization_applied", fields: [
                    "strength": currentSettings.shakeStabilizationStrength.rawValue,
                    "choice": currentSettings.effectiveVideoStabilizationChoice.rawValue,
                    "supported": String(currentSettings.effectiveVideoStabilizationChoice == .off
                        || readback.preferredModeRawValue != 0),
                    "preferred_mode": String(readback.preferredModeRawValue),
                    "active_mode": String(readback.activeModeRawValue),
                    "recording_preference": recordingPreference?.rawValue ?? "unchanged",
                    "preview_only": String(!currentSettings.horizonLockMode.isEnabled
                        && currentSettings.timeLapseIntervalSeconds == 0),
                    "output": "videoDataOutput"
                ])
            }
        }
        if session.outputs.contains(where: { $0 === depthDataOutput }) {
            configureDepthDataConnection(mirrorFrontCamera: mirrorFrontCamera)
        }
        configureNativePreviewStabilization()
    }

    func configureNativePreviewStabilization() {
        let preference: VideoConnectionStabilizationPreference
        if VideoModeStabilizationPolicy.supportsUserChoice(for: currentSettings.singleCameraMode) {
            preference = currentSettings.videoStabilizationResolution(
                thermalBand: stabilizationThermalBand,
                supports: supportsStabilization
            ).resolved
        } else {
            // A preview layer can survive a Video -> Photo warm transition.
            preference = .off
        }
        let previewPreference = VideoModeStabilizationPolicy.nativePreviewPreference(for: preference)
        for connection in session.connections where connection.videoPreviewLayer != nil {
            let status = VideoStabilizationConnectionRuntime.apply(previewPreference, to: connection)
            CameraDiagnostics.shared.record("single_preview_stabilization_applied", fields: [
                "requested": preference.rawValue,
                "preview_requested": previewPreference.rawValue,
                "connection_supported": String(connection.isVideoStabilizationSupported),
                "preferred_mode": status.map { String($0.preferredModeRawValue) } ?? "unavailable",
                "active_mode": status.map { String($0.activeModeRawValue) } ?? "unavailable",
                // LAT6025: this layer is the fallback when the frame tap stops, so the
                // preview-lag fix is only proven if `active_mode` here is above 0 while
                // the tap is suppressed. Recorded together so the two rows pair up.
                "preview_frames_suppressed_for_lookahead": String(
                    VideoModeStabilizationPolicy.previewInheritsRecordingLookahead(
                        sharesHighRateMovieData: currentSettings.sharesHighRateMovieData,
                        intent: currentSettings.effectiveVideoStabilizationIntent,
                        recordingPreference: currentSettings.lookaheadCheckPreference))
            ])
        }
    }

    func refreshSensorOrientationSnapshot() {
        guard let device = currentVideoInput?.device else { return }
        let orientation = sensorOrientationRegistry.snapshot(
            device: device,
            orientationEpoch: orientationEpoch
        )
        sensorOrientationSnapshot = orientation
        publishSensorOrientationResolution(orientation)
    }

    func publishSensorOrientationResolution(_ sensor: SensorUprightSnapshot) {
        let resolution = orientationResolution(for: sensor)
        previewOrientationDriver?.setPreviewOrientationTarget(resolution)
        if let driver = videoFrameSink as? CameraSensorDriver,
           driver !== previewOrientationDriver {
            driver.setPreviewOrientationTarget(resolution)
        }
    }

    func orientationResolution(
        for sensor: SensorUprightSnapshot
    ) -> CameraOrientationResolution {
        let override = currentSettings.usesUprightHorizonVideoRaster
            || (currentSettings.singleCameraMode == .video && currentSettings.videoCaptureFraming == .landscape)
            ? nil : sensorRotationOverrides[sensorRole]
        // Cinematic's editable native movie still follows its capture pose.
        // Only its separate leveled writer uses the canonical processed raster.
        let lockedCaptureAngle = currentSettings.singleCameraMode == .video
            ? currentSettings.uprightHorizonVideoRotationDegrees.map { _ in portraitCanvasRotationDegrees }
            : ((currentSettings.mode == .cinematic && currentSettings.horizonLockMode.isEnabled)
                ? currentSettings.horizonLockCaptureOrientation.map {
                    sensorCaptureRotationDegrees(for: $0.videoRotationAngle)
                } : nil)
        // Preview uses a fixed sensor-to-portrait transform. Capture orientation
        // remains independent so movie metadata can still follow the handset.
        let normalVideoPreviewAngle: Double? = portraitLockedPreviewCanvas
            && (currentSettings.singleCameraMode == .video || currentSettings.mode == .cinematic)
            ? portraitCanvasRotationDegrees
            : nil
        // PHROT27001: capture follows the controller's cardinal direction;
        // automatic phone preview stays in the fixed portrait UI canvas.
        let photoOrientationAngle: Double? = currentSettings.mode.isPhotoMode
            ? sensorCaptureRotationDegrees(for: Double(videoRotationAngle)) : nil
        // Keep automatic photo preview in the phone's fixed UI canvas. Changing
        // both the buffer rotation and the view rotation produces a second turn.
        let fixedPhotoPreviewAngle: Double? = currentSettings.mode.isPhotoMode
            && portraitLockedPreviewCanvas && usesHorizonLevelRotation
            ? portraitCanvasRotationDegrees : nil
        return CameraOrientationResolution(
            sensor: sensor,
            canvas: .followDevice,
            mirror: currentSettings.position == .front && currentSettings.mirrorFrontCamera,
            physicalOrientation: physicalOrientation,
            previewRotationDegrees: override ?? fixedPhotoPreviewAngle ?? photoOrientationAngle ?? normalVideoPreviewAngle ?? (usesHorizonLevelRotation
                ? sensor.captureAngle
                : sensorCaptureRotationDegrees(for: Double(videoRotationAngle))),
            captureRotationDegrees: lockedCaptureAngle ?? override ?? photoOrientationAngle ?? (usesHorizonLevelRotation
                ? sensor.captureAngle
                : sensorCaptureRotationDegrees(for: Double(videoRotationAngle))),
            orientationEpoch: orientationEpoch
        )
    }

    func sensorCaptureRotationDegrees(for deviceOrientationAngle: Double) -> Double {
        guard let device = currentVideoInput?.device else { return deviceOrientationAngle }
        return sensorOrientationRegistry.captureRotationAngle(
            for: device, deviceOrientationAngle: deviceOrientationAngle
        )
    }

    nonisolated static func requiresStoppedHorizonTransition(
        previous: ShotGuideCaptureSettings?, next: ShotGuideCaptureSettings
    ) -> Bool {
        // ICDBG1001A: Photo uses the same live rotated-frame pipeline. The
        // observed Photo Horizon transition reset media services on iOS 27.2.
        func usesHorizonPipeline(_ settings: ShotGuideCaptureSettings) -> Bool {
            settings.horizonLockMode.isEnabled
                && (settings.singleCameraMode == .video || settings.mode == .cinematic
                    || settings.mode.isPhotoMode)
        }
        return previous.map(usesHorizonPipeline) == true || usesHorizonPipeline(next)
    }

    // Buffer and native preview share the same fixed canvas target.
    func previewRotationAngle(for sensor: SensorUprightSnapshot) -> Double {
        orientationResolution(for: sensor).previewRotationDegrees
    }

    /// HZFRONT1031: the processor flips the roll (and the gyro offset) when the buffer it receives is
    /// left-right reversed against the back camera's view. The video data connection already mirrors
    /// front buffers when "Mirror Front Camera" is on, so a mirrored selfie buffer behaves like the back
    /// camera and needs no flip; only an unmirrored front buffer does. Passing "front && mirrored" (the
    /// old rule) corrected mirrored front video the wrong way: device logs showed the applied rotation
    /// opposite in sign to the back camera's for the same tilt, and the saved video stayed tilted.
    static func horizonFrameIsHandednessFlipped(_ settings: ShotGuideCaptureSettings) -> Bool {
        settings.position == .front && !settings.mirrorFrontCamera
    }

    func configureHorizonLockProcessor(
        for settings: ShotGuideCaptureSettings
    ) throws {
        // STBAUT1011: hardware EIS owns the normal path. Horizon's renderer
        // combines roll with causal gyro stabilization without double EIS.
        let rollOn = (settings.singleCameraMode == .video || settings.mode == .cinematic) && settings.horizonLockMode.isEnabled
        // HZSEIS1024: hardware EIS is off while Horizon runs, so the gyro
        // translation path supplies shake reduction under the same intent.
        let shakeOn = rollOn && settings.effectiveVideoStabilizationIntent.isEnabled
        let pipelineOn = rollOn
        // Roll supplies its own crop via its lock mode.
        let mode: HorizonLockMode = rollOn ? settings.horizonLockMode : .off
        let shakeCropScale = 1.0
        guard pipelineOn else {
            horizonLockProcessor?.setReadinessObserver(nil)
            horizonLockProcessor?.stop()
            horizonLockProcessor = nil
            videoDataMultiplexer.setHorizonLock(
                processor: nil,
                sink: horizonLockRecorder,
                transformObserver: horizonLockTransformObserver
            )
            return
        }
        let processor: HorizonLockFrameProcessor
        // HZANGLE1031: the filter keeps the angle it was built with, so a changed angle must rebuild it; reusing
        // it left an Auto-fit filter running after 30° was chosen (the frame kept zooming with the tilt).
        if let existing = horizonLockProcessor, existing.modeValue == mode,
           existing.fixedCropMaximumDegreesValue == settings.videoFixedCropDegrees,
           existing.rollEnabledValue == rollOn, existing.translationEnabledValue == shakeOn,
           abs(existing.shakeCropScaleValue - shakeCropScale) < 0.0001 {
            processor = existing
            if !existing.isRunning {
                existing.setOrientation(
                    baseRotationDegrees: horizonFrameBaseRotationDegrees,
                    mirrored: Self.horizonFrameIsHandednessFlipped(settings)
                )
                try existing.start()
            }
        } else {
            horizonLockProcessor?.stop()
            let created = HorizonLockFrameProcessor(
                mode: mode,
                fixedCropMaximumDegrees: settings.videoFixedCropDegrees,
                captureClock: session.synchronizationClock,
                responsiveness: settings.horizonLockResponsiveness,
                translationEnabled: shakeOn,
                rollEnabled: rollOn,
                shakeCropScale: shakeCropScale,
                measuresSync: true
            )
            created.setOrientation(
                baseRotationDegrees: horizonFrameBaseRotationDegrees,
                mirrored: Self.horizonFrameIsHandednessFlipped(settings)
            )
            try created.start()
            horizonLockProcessor = created
            processor = created
        }
        if let device = currentVideoInput?.device {
            processor.setStabilizationProjection(fieldOfView: Double(device.activeFormat.videoFieldOfView),
                                                 zoom: Double(device.videoZoomFactor))
            processor.setSyncCamera("\(device.deviceType.rawValue).\(device.position.rawValue)")
        }
        // HZREG27001: leveling is the requested capture behavior, not optional
        // decoration. A resource tier must never leave the switch on while
        // silently recording uncorrected frames. Keep renderer failure recovery
        // active and let actual capture/renderer failures report themselves.
        processor.setForcePassthrough(false)
        processor.setReadinessObserver { [weak self, weak processor] state in
            guard state == .failed, let processor else { return }
            Task { [weak self] in
                await self?.handleHorizonLockRuntimeFailure(from: processor)
            }
        }
        processor.setOrientation(
            baseRotationDegrees: horizonFrameBaseRotationDegrees,
            mirrored: Self.horizonFrameIsHandednessFlipped(settings)
        )
        videoDataMultiplexer.setHorizonLock(
            processor: processor,
            sink: horizonLockRecorder,
            transformObserver: horizonLockTransformObserver
        )
    }

    func handleHorizonLockRuntimeFailure(
        from processor: HorizonLockFrameProcessor
    ) {
        guard horizonLockProcessor === processor,
              (currentSettings.singleCameraMode == .video || currentSettings.mode == .cinematic),
              currentSettings.horizonLockMode.isEnabled else { return }
        let message = "Horizon Lock motion updates stopped during capture."
        CameraDiagnostics.shared.record("horizon_lock_runtime_failed", fields: [
            "mode": currentSettings.horizonLockMode.rawValue,
            "recording": String(horizonLockRecorder != nil)
        ])
        horizonLockFailureObserver?(message)
    }

    func prepareHorizonLockVideoDataOutput() throws {
        guard (currentSettings.singleCameraMode == .video || currentSettings.mode == .cinematic),
              currentSettings.horizonLockMode.isEnabled,
              let device = currentVideoInput?.device else {
            throw CaptureError.notConfigured
        }
        let mirrorFrontCamera = currentSettings.position == .front
            && currentSettings.mirrorFrontCamera
        // The front and rear sensors need different physical output rotations
        // for the same upright portrait image. Keep the Horizon Lock cardinal
        // reference separate: it follows device roll, not sensor mounting.
        let baseAngle = CGFloat(sensorOrientationSnapshot.map { previewRotationAngle(for: $0) }
            ?? Double(videoRotationAngle))
        let wasAttached = session.outputs.contains { $0 === videoDataOutput }
        session.beginConfiguration()
        var didAttach = false
        // REVTOP1027 (E6): a failure path commits here; the success path commits below and
        // throws if AVFoundation rejects the change, so the caller never waits for frames
        // from an output that was not attached.
        var committed = false
        defer { if !committed { try? Self.commitCatchingObjCException(session) } }
        if !wasAttached {
            guard session.canAddOutput(videoDataOutput) else {
                throw CaptureError.captureFailed("Horizon Lock video output cannot be attached.")
            }
            session.addOutput(videoDataOutput)
            didAttach = true
        }
        guard let connection = videoDataOutput.connection(with: .video) else {
            if didAttach { session.removeOutput(videoDataOutput) }
            throw CaptureError.captureFailed("Horizon Lock video connection is unavailable.")
        }
        do {
            try useSensorNativeRotationIfNeeded(
                on: connection,
                requestedAngle: baseAngle,
                path: "horizon_lock"
            )
        } catch {
            if didAttach { session.removeOutput(videoDataOutput) }
            throw error
        }
        if mirrorFrontCamera && !connection.isVideoMirroringSupported {
            if didAttach { session.removeOutput(videoDataOutput) }
            throw CaptureError.unsupported("Horizon Lock front-camera mirroring")
        }
        configureVideoConnections(
            mirrorFrontCamera: mirrorFrontCamera,
            stabilization: currentSettings.stabilization
        )
        configureVideoDataOutputBufferPolicy(
            for: device,
            previewSized: false,
            horizonLocked: true
        )
        committed = true
        try Self.commitCatchingObjCException(session)
    }

    func prepareTimeLapseVideoDataOutput() throws {
        guard let device = currentVideoInput?.device else {
            throw CaptureError.notConfigured
        }
        let mirrorFrontCamera = currentSettings.position == .front
            && currentSettings.mirrorFrontCamera
        let previewAngle = CGFloat(
            sensorOrientationSnapshot.map { previewRotationAngle(for: $0) }
                ?? Double(videoRotationAngle)
        )
        let wasAttached = session.outputs.contains { $0 === videoDataOutput }
        session.beginConfiguration()
        var didAttach = false
        // REVTOP1027 (E6): a failure path commits here; the success path commits below and
        // throws if AVFoundation rejects the change, so the caller never waits for frames
        // from an output that was not attached.
        var committed = false
        defer { if !committed { try? Self.commitCatchingObjCException(session) } }
        if !wasAttached {
            guard session.canAddOutput(videoDataOutput) else {
                throw CaptureError.captureFailed("The time-lapse sensor frame output connection could not be configured.")
            }
            session.addOutput(videoDataOutput)
            didAttach = true
        }
        guard let connection = videoDataOutput.connection(with: .video) else {
            if didAttach { session.removeOutput(videoDataOutput) }
            throw CaptureError.captureFailed("The time-lapse sensor frame connection could not be verified.")
        }
        do {
            try useSensorNativeRotationIfNeeded(
                on: connection,
                requestedAngle: previewAngle,
                path: "time_lapse"
            )
        } catch {
            if didAttach { session.removeOutput(videoDataOutput) }
            throw error
        }
        if mirrorFrontCamera && !connection.isVideoMirroringSupported {
            if didAttach { session.removeOutput(videoDataOutput) }
            throw CaptureError.unsupported("Time-lapse front mirroring")
        }
        configureVideoConnections(
            mirrorFrontCamera: mirrorFrontCamera,
            stabilization: currentSettings.stabilization
        )
        configureVideoDataOutputBufferPolicy(for: device, previewSized: false)
        committed = true
        try Self.commitCatchingObjCException(session)
    }

    private func useSensorNativeRotationIfNeeded(
        on connection: AVCaptureConnection,
        requestedAngle: CGFloat,
        path: String
    ) throws {
        guard !connection.isVideoRotationAngleSupported(requestedAngle) else { return }
        guard connection.isVideoRotationAngleSupported(0) else {
            throw CaptureError.unsupported("\(path) video rotation \(requestedAngle)°")
        }
        // The writer already applies effectiveCaptureRotationAngle() as a
        // track transform. Leave the sensor buffer unrotated when this output
        // cannot perform a cardinal rotation at the selected video format.
        connection.videoRotationAngle = 0
        CameraDiagnostics.shared.record("video_data_rotation_software_fallback", fields: [
            "path": path,
            "requested_angle": String(Double(requestedAngle)),
            "connection_angle": String(Double(connection.videoRotationAngle))
        ])
    }

    func effectiveCaptureRotationAngle() -> CGFloat {
        let capture = (currentSettings.usesUprightHorizonVideoRaster ? portraitCanvasRotationDegrees : nil) ?? sensorOrientationSnapshot.map {
            orientationResolution(for: $0).captureRotationDegrees
        } ?? sensorRotationOverrides[sensorRole] ?? Double(videoRotationAngle)
        let connection = videoDataOutput.connection(with: .video)
        return CGFloat(TimeLapseRotationPolicy.residualRotationDegrees(
            capture: capture,
            applied: Double(connection?.videoRotationAngle ?? 0),
            mirrored: connection?.isVideoMirrored ?? false
        ))
    }

    func configureVideoDataOutputBufferPolicy(
        for device: AVCaptureDevice,
        previewSized: Bool,
        horizonLocked: Bool = false
    ) {
        // Let AVFoundation choose the preview proxy size for on-screen preview.
        // Explicitly setting preview-sized delivery can throw while this output
        // is attached; the runtime only disables it for Horizon Lock and returns
        // the effective settings for diagnostics.
        let readback = VideoDataOutputBufferRuntime.configure(
            to: videoDataOutput,
            automaticDimensions: previewSized && !wantsFastIndependentVideoPreview(for: currentSettings),
            disablePreviewSizedDelivery: horizonLocked
        )
        let dimensions = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        CameraDiagnostics.shared.record("camera_preview_buffer_policy", fields: [
            "policy": horizonLocked ? "horizon_full_size" : (previewSized ? "automatic_preview_sized" : "full_size"),
            "source_dimensions": "\(dimensions.width)x\(dimensions.height)",
            "delivers_preview_sized": String(readback.previewSizedDelivery),
            "automatic_dimensions": String(readback.automaticDimensions)
        ])
    }

    func makePhotoSettings(
        for settings: ShotGuideCaptureSettings,
        livePhotoURL: URL?,
        prioritization: AVCapturePhotoOutput.QualityPrioritization = .quality,
        records: Bool = true,
        naturalBayerFormat: OSType? = nil
    ) throws -> AVCapturePhotoSettings {
        if let naturalBayerFormat {
            return makeNaturalPhotoSettings(for: settings, pixelFormat: naturalBayerFormat, records: records)
        }
        let rawPixelFormat = photoOutput.availableRawPhotoPixelFormatTypes.first(where: {
            AVCapturePhotoOutput.isAppleProRAWPixelFormat($0)
        })
        let policy = CameraQualityPolicy.decision(requested: .maximum)
        let plan: StillPhotoCaptureSettingsPlan
        do {
            plan = try StillPhotoCaptureSettingsPlan.resolve(facts: .init(
                requestedCodec: PhotoCodec(rawValue: settings.photoCodec.rawValue) ?? .heif,
                appleProRAWPixelFormat: rawPixelFormat,
                supportsHEIF: photoOutput.availablePhotoCodecTypes.contains(.hevc),
                supportsJPEG: photoOutput.availablePhotoCodecTypes.contains(.jpeg),
                requestedFlashMode: settings.flashMode.stillPhotoCaptureMode,
                isRequestedFlashModeSupported: photoOutput.supportedFlashModes.contains(
                    settings.flashMode.avMode
                ),
                requestsDepthData: Self.requestsDepthData(for: settings.mode),
                isDepthDataDeliveryEnabled: photoOutput.isDepthDataDeliveryEnabled,
                isPortraitEffectsMatteDeliveryEnabled: photoOutput.isPortraitEffectsMatteDeliveryEnabled,
                requestedQualityPrioritization: stillPhotoOutputQualityPrioritization(
                    from: prioritization
                ),
                effectiveQuality: StillPhotoOutputQualityLevel(
                    rawValue: policy.effective.rawValue
                ) ?? .balanced,
                maximumQualityPrioritization: stillPhotoOutputQualityPrioritization(
                    from: photoOutput.maxPhotoQualityPrioritization
                ),
                supportsVirtualDeviceFusion: photoOutput.isVirtualDeviceFusionSupported,
                isContentAwareDistortionCorrectionEnabled: photoOutput.isContentAwareDistortionCorrectionEnabled,
                supportsContentAwareDistortionCorrection: photoOutput.isContentAwareDistortionCorrectionSupported
            ))
        } catch StillPhotoCaptureSettingsPlanError.appleProRAWUnavailable {
            throw CaptureError.unsupported("Apple ProRAW")
        }

        let photoSettings: AVCapturePhotoSettings
        switch plan.encoding {
        case let .appleProRAW(pixelFormat):
            photoSettings = AVCapturePhotoSettings(rawPixelFormatType: pixelFormat)
            if records { CameraDiagnostics.shared.record("sensor_raw_capture_configured", fields: [
                "capture_format": "apple_proraw_dng",
                "pixel_format": String(pixelFormat),
                "apple_proraw": "true"
            ]) }
        case .heif:
            photoSettings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
        case .jpeg:
            photoSettings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
        case .automatic:
            photoSettings = AVCapturePhotoSettings()
        }

        if let flashMode = plan.flashMode {
            photoSettings.flashMode = flashMode.avMode
        }
        photoSettings.maxPhotoDimensions = photoOutput.maxPhotoDimensions
        photoSettings.livePhotoMovieFileURL = livePhotoURL
        if plan.isDepthDataDeliveryEnabled {
            photoSettings.isDepthDataDeliveryEnabled = plan.isDepthDataDeliveryEnabled
            photoSettings.embedsDepthDataInPhoto = plan.embedsDepthDataInPhoto
            photoSettings.embedsPortraitEffectsMatteInPhoto = plan.embedsPortraitEffectsMatteInPhoto
            // PORQLT1004: embedding alone does not request a matte. Opt in
            // for processed photos only; preserve the existing RAW pathway.
            if settings.photoCodec != .raw {
                photoSettings.isPortraitEffectsMatteDeliveryEnabled = plan.embedsPortraitEffectsMatteInPhoto
            }
        }
        // NIGHTAUTO1027: in a night scene a balanced capture uses the system's multi-frame fusion.
        let nightPrioritization = plan.photoQualityPrioritization.upgradedForNight(
            nightSceneState.isNight && Self.nightAdjustmentsAllowed(settings),
            maximum: photoOutput.maxPhotoQualityPrioritization == .quality ? .quality : .balanced
        )
        photoSettings.photoQualityPrioritization = avPhotoQualityPrioritization(from: nightPrioritization)
        if plan.isAutoVirtualDeviceFusionEnabled {
            photoSettings.isAutoVirtualDeviceFusionEnabled = true
        }
        if plan.isAutoContentAwareDistortionCorrectionEnabled {
            photoSettings.isAutoContentAwareDistortionCorrectionEnabled = true
        }
        let shutterSound = PhotoShutterSoundConfiguration.apply(
            to: photoSettings,
            output: photoOutput
        )
        if records { CameraDiagnostics.shared.record("photo_shutter_sound_configured", fields:
            shutterSound.diagnosticFields.merging([
                "mode": settings.mode.rawValue,
                "codec": settings.photoCodec.rawValue,
                "photo_width": String(photoSettings.maxPhotoDimensions.width),
                "photo_height": String(photoSettings.maxPhotoDimensions.height),
                "quality_prioritization": String(describing: photoSettings.photoQualityPrioritization),
                "device_position": settings.position.rawValue,
                "live_photo_requested": String(settings.livePhotoEnabled),
                "live_photo_active": String(photoSettings.livePhotoMovieFileURL != nil),
                "portrait_lighting": settings.mode == .portrait
                    ? settings.portraitLightingEffect.rawValue : "not_applicable"
            ]) { _, value in value }
        ) }
        return photoSettings
    }

    /// NATRAW1121: what the output offers as RAW right now, classified for `NaturalPhotoPlan`.
    func naturalRAWFormats() -> [NaturalRAWFormat] {
        photoOutput.availableRawPhotoPixelFormatTypes.map {
            NaturalRAWFormat(
                pixelFormat: $0,
                isBayer: AVCapturePhotoOutput.isBayerRAWPixelFormat($0),
                isAppleProRAW: AVCapturePhotoOutput.isAppleProRAWPixelFormat($0)
            )
        }
    }

    func naturalPhotoPlan(for settings: ShotGuideCaptureSettings, isBurst: Bool) -> NaturalPhotoPlan {
        NaturalPhotoPlan.resolve(facts: .init(
            requested: settings.naturalPhotoChoice ?? false,
            isPhotoMode: settings.mode == .photo,
            usesRawCodec: settings.photoCodec == .raw,
            livePhotoEnabled: settings.livePhotoEnabled || photoOutput.isLivePhotoCaptureEnabled,
            isBurst: isBurst,
            rawFormats: naturalRAWFormats()
        ))
    }

    /// RAWSTACK1122: the exposure biases of a stack's bracket, or nil when this output and camera
    /// cannot take it (too few bracket frames, flash wanted) and the shot stays a single frame. Each
    /// bias is held inside what the camera accepts; a value outside throws.
    private func naturalBracketBiases(for mode: RawBurstStackMode, flashOff: Bool) -> [Float]? {
        guard mode != .off, flashOff, let device = currentVideoInput?.device,
              photoOutput.maxBracketedCapturePhotoCount >= mode.frameCount,
              device.minExposureTargetBias <= device.maxExposureTargetBias else { return nil }
        return mode.exposureBiases.map { min(max($0, device.minExposureTargetBias), device.maxExposureTargetBias) }
    }

    /// NATRAW1121: a RAW-only request for one Bayer frame. No processed companion is asked for, so
    /// Apple's fusion, sharpening and tone mapping have nothing to render; the app develops the DNG.
    private func makeNaturalPhotoSettings(
        for settings: ShotGuideCaptureSettings,
        pixelFormat: OSType,
        records: Bool
    ) -> AVCapturePhotoSettings {
        // RAWSTACK1122: a stack asks for its frames as one bracket; without one this is a single RAW.
        let stackMode = NaturalRAWDeveloper.selectedStackMode
        let bracket = naturalBracketBiases(for: stackMode, flashOff: settings.flashMode.avMode == .off)
        let photoSettings: AVCapturePhotoSettings
        if let bracket {
            let bracketSettings = AVCapturePhotoBracketSettings(
                rawPixelFormatType: pixelFormat, processedFormat: nil,
                bracketedSettings: bracket.map {
                    AVCaptureAutoExposureBracketedStillImageSettings.autoExposureSettings(exposureTargetBias: $0)
                })
            if photoOutput.isLensStabilizationDuringBracketedCaptureSupported {
                bracketSettings.isLensStabilizationEnabled = true
            }
            photoSettings = bracketSettings
        } else {
            photoSettings = AVCapturePhotoSettings(rawPixelFormatType: pixelFormat)
            if photoOutput.supportedFlashModes.contains(settings.flashMode.avMode) {
                photoSettings.flashMode = settings.flashMode.avMode
            }
        }
        photoSettings.maxPhotoDimensions = photoOutput.maxPhotoDimensions
        // NATBRIGHT1121: a small Apple-rendered thumbnail inside the RAW is the brightness reference
        // for the develop step. Only a codec the settings list is set (anything else throws).
        if let thumbnailCodec = photoSettings.availableRawEmbeddedThumbnailPhotoCodecTypes.first {
            photoSettings.rawEmbeddedThumbnailPhotoFormat = [
                AVVideoCodecKey: thumbnailCodec, AVVideoWidthKey: 640, AVVideoHeightKey: 480
            ]
        }
        // `.speed` is the lowest level, so it is always within the output's maximum.
        photoSettings.photoQualityPrioritization = avPhotoQualityPrioritization(
            from: NaturalPhotoPlan.qualityPrioritization)
        photoSettings.isAutoVirtualDeviceFusionEnabled = NaturalPhotoPlan.isAutoVirtualDeviceFusionEnabled
        photoSettings.isAutoContentAwareDistortionCorrectionEnabled =
            NaturalPhotoPlan.isAutoContentAwareDistortionCorrectionEnabled
        let shutterSound = PhotoShutterSoundConfiguration.apply(to: photoSettings, output: photoOutput)
        if records {
            CameraDiagnostics.shared.record("natural_photo_configured", fields:
                shutterSound.diagnosticFields.merging([
                    "pixel_format": String(pixelFormat),
                    "codec": settings.photoCodec.rawValue,
                    "photo_width": String(photoSettings.maxPhotoDimensions.width),
                    "photo_height": String(photoSettings.maxPhotoDimensions.height),
                    "quality_prioritization": String(photoSettings.photoQualityPrioritization.rawValue),
                    "keeps_dng": String(settings.naturalKeepsDNG),
                    "stack_mode": stackMode.rawValue,
                    "bracket_biases": bracket.map { $0.map { String(format: "%.1f", $0) }.joined(separator: ",") } ?? "none",
                    "max_bracket_count": String(photoOutput.maxBracketedCapturePhotoCount),
                    "brightness_reference": String(photoSettings.rawEmbeddedThumbnailPhotoFormat != nil)
                ]) { _, value in value })
        }
        return photoSettings
    }

    /// PHOTO48FIRST1126: when the newest still-pipeline prepare began and whether its callback has
    /// come back, read by the capture telemetry to judge a first shot delivered below the request.
    static let photoPrepareClock = OSAllocatedUnfairLock<(started: TimeInterval, finished: TimeInterval?)>(
        initialState: (0, nil))

    /// PREPPH1106 (idea C7): reserve the still pipeline before the first shutter, as Multi Photo already
    /// does. The first of ten Horizon photos on iPhone 11 Pro took 1.33 s to save, the next 0.82 and 0.77 s.
    func prepareStillPhotoSettings(for settings: ShotGuideCaptureSettings) {
        guard settings.mode == .photo || settings.mode == .portrait,
              session.outputs.contains(photoOutput),
              let prepared = try? makePhotoSettings(
                  for: settings, livePhotoURL: nil, records: false,
                  naturalBayerFormat: naturalPhotoPlan(for: settings, isBurst: false).pixelFormat
              ) else { return }
        let started = ProcessInfo.processInfo.systemUptime
        let codec = settings.photoCodec.rawValue
        let mode = settings.mode.rawValue
        // RELFIX1123: AVFoundation raises an uncatchable-in-Swift exception when a prepared setting
        // no longer matches the output (format or codec changed under it). Preparing is only a
        // warm-up, so a refusal is logged and the first shot simply pays the setup cost.
        let output = photoOutput
        var caught: NSError?
        Self.photoPrepareClock.withLock { $0 = (started, nil) }
        let ok = SGRunCatchingObjCException({
            output.setPreparedPhotoSettingsArray([prepared]) { done, error in
                Self.photoPrepareClock.withLock { clock in
                    if clock.started == started { clock.finished = ProcessInfo.processInfo.systemUptime }
                }
                CameraDiagnostics.shared.record("photo_settings_prepared", fields: [
                    "mode": mode, "codec": codec, "prepared": String(done),
                    "elapsed_ms": String(format: "%.1f", (ProcessInfo.processInfo.systemUptime - started) * 1000),
                    "error": error?.localizedDescription ?? ""
                ])
            }
        }, &caught)
        if !ok {
            CameraDiagnostics.shared.record("photo_settings_prepare_exception", fields: [
                "mode": mode, "codec": codec, "reason": caught?.localizedDescription ?? "unknown"
            ])
        }
    }

    func addAudioInputIfNeeded() throws {
        if currentAudioInput != nil {
            configureAudioWaveformDelegate()
            refreshMicrophoneDirection()
            return
        }
        guard let input = preparedAudioInput ?? CameraHardwareDiscovery.makeDefaultAudioInput(),
              session.canAddInput(input) else {
            throw CaptureError.configurationFailed("Microphone input")
        }
        session.beginConfiguration()
        session.addInput(input)
        if SingleCameraAudioPolicy.appliesMicrophoneDirection(singleCameraModeIsVideo: currentSettings.singleCameraMode == .video) {
            CaptureMicrophoneConfiguration.apply(currentSettings.effectiveMicrophoneMode,
                cameraPosition: currentSettings.position, to: input,
                sessionKind: microphoneSessionKind,
                externalRouteActive: AirPodsTrackRecorder.shared.isActive)
        } else {
            CaptureMicrophoneConfiguration.clearStereoPattern()
        }
        Self.applyFirstOrderAmbisonicsIfWanted(to: input, settings: currentSettings,
                                               externalRouteActive: AirPodsTrackRecorder.shared.isActive)
        audioDataOutput.spatialAudioChannelLayoutTag = Self.audioLayoutTag(for: input, mode: currentSettings.mode)
        session.sgBluetoothHighQualityRecording = !AirPodsTrackRecorder.shared.isActive
        ensureBluetoothCapableAudioSession()
        if !session.outputs.contains(where: { $0 === audioDataOutput }),
           session.canAddOutput(audioDataOutput) {
            session.addOutput(audioDataOutput)
        }
        do {
            try Self.commitCatchingObjCException(session)
        } catch {
            // REVTOP1027 (E4): recording `currentAudioInput` after a failed commit made every
            // later call return early, so the microphone was never added again and each take
            // was silent. Take the input back out and let the caller see the failure.
            session.beginConfiguration()
            if session.inputs.contains(where: { $0 === input }) { session.removeInput(input) }
            try? Self.commitCatchingObjCException(session)
            throw error
        }
        currentAudioInput = input
        configureAudioWaveformDelegate()
        refreshMicrophoneDirection()
    }

    func releaseOwnedBluetoothAudioSessionIfNeeded() {
        guard ownsBluetoothAudioSession, !wantsOwnedBluetoothAudioSession,
              !AirPodsTrackRecorder.shared.isActive, !ownsHorizonAudioSession else { return }
        ownsBluetoothAudioSession = false
        session.automaticallyConfiguresApplicationAudioSession = true
        CameraDiagnostics.shared.record("bluetooth_audio_session_released")
    }

    func ensureBluetoothCapableAudioSession() {
        guard wantsOwnedBluetoothAudioSession else {
            releaseOwnedBluetoothAudioSessionIfNeeded()
            return
        }
        let audio = AVAudioSession.sharedInstance()
        var wanted: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .allowBluetoothHFP]
        #if !targetEnvironment(macCatalyst)
        if #available(iOS 26.0, *) { wanted.insert(.bluetoothHighQualityRecording) }
        #endif
        if !ownsBluetoothAudioSession {
            ownsBluetoothAudioSession = true
            session.usesApplicationAudioSession = true
            session.automaticallyConfiguresApplicationAudioSession = false
        }
        guard audio.category != .playAndRecord || audio.categoryOptions != wanted
                || (audio.mode != .default) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        bluetoothAudioOptionApplications.removeAll { now - $0 > 10 }
        guard bluetoothAudioOptionApplications.count < 4 else { return }
        bluetoothAudioOptionApplications.append(now)
        do {
            try audio.setCategory(.playAndRecord, mode: .default, options: wanted)
            try audio.setActive(true)
            CameraDiagnostics.shared.record("bluetooth_audio_options_applied", fields: [
                "options": String(audio.categoryOptions.rawValue),
                "owned": "true",
                "available_inputs": (audio.availableInputs ?? []).map(\.portType.rawValue).joined(separator: ","),
                "outputs": audio.currentRoute.outputs.map(\.portType.rawValue).joined(separator: ",")
            ])
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "bluetooth_audio_options_failed")
            ownsBluetoothAudioSession = false
            session.automaticallyConfiguresApplicationAudioSession = true
        }
    }

    func refreshMicrophoneDirection(requestPreferences: Bool = true) {
        ensureBluetoothCapableAudioSession()
        guard !AirPodsTrackRecorder.shared.isActive else { return }
        // MICROUTE1026C: Cinematic takes the route too — it forbids the enhanced
        // pair but still allows a single aux or AirPods input, which is exactly
        // what the policy returns for that session kind.
        let recordsAudio = SingleCameraAudioPolicy.refreshesMicrophoneRoute(
            singleCameraModeIsVideo: currentSettings.singleCameraMode == .video, mode: currentSettings.mode)
        guard recordsAudio, let input = currentAudioInput else { return }
        let audioSession = AVAudioSession.sharedInstance()
        // VIDLOG1015: changing preferred input while capture is negotiating an
        // empty/interrupted route can restart negotiation and feed back forever.
        let applyPreferences = microphoneRouteRefreshGate.shouldApplyPreferences(
            requested: requestPreferences, sessionRunning: session.isRunning,
            sessionInterrupted: session.isInterrupted,
            hasInput: !audioSession.currentRoute.inputs.isEmpty,
            inputChannels: audioSession.inputNumberOfChannels, sampleRate: audioSession.sampleRate)
        // Nothing below throws: every AVAudioSession write is best-effort and
        // recorded, so there is no fallback path to catch.
        if applyPreferences {
                // One answer per refresh, applied idempotently. The policy is
                // pure, so a refresh that changes nothing also changes no route.
                appliedMicrophoneRoute = CaptureMicrophoneConfiguration.apply(
                    currentSettings.effectiveMicrophoneMode,
                    cameraPosition: currentSettings.position,
                    to: input,
                    sessionKind: microphoneSessionKind,
                    audioSession: audioSession
                )
                // FIX26-1028 (cinematic crash): the policy above writes .none/.stereo, but Cinematic
                // configures FOA like the session build does. Losing FOA while the data output kept
                // its Stereo tag made the next commit throw "Invalid spatialAudioChannelLayoutTag".
                Self.applyFirstOrderAmbisonicsIfWanted(to: input, settings: currentSettings,
                                                       externalRouteActive: AirPodsTrackRecorder.shared.isActive)
                syncAudioDataOutputLayoutTag()
                // Most built-in routes share one capture device. USB changes can expose a new device.
            if let device = CameraHardwareDiscovery.defaultAudioDevice(),
               device.uniqueID != input.device.uniqueID,
               let replacement = try? AVCaptureDeviceInput(device: device) {
                session.beginConfiguration()
                session.removeInput(input)
                let swapped = session.canAddInput(replacement)
                if swapped {
                    replacement.multichannelAudioMode = .none
                    session.addInput(replacement)
                    currentAudioInputForLayout = replacement
                } else if session.canAddInput(input) {
                    // RELFIX1123: addInput without canAddInput raises an uncatchable exception.
                    session.addInput(input)
                }
                syncAudioDataOutputLayoutTag()
                currentAudioInputForLayout = nil
                // REVTOP1027 (E5): record the replacement only once the session accepted it;
                // on a failed commit put the previous input back.
                do {
                    try Self.commitCatchingObjCException(session)
                    if swapped {
                        currentAudioInput = replacement
                        preparedAudioInput = replacement
                    }
                } catch {
                    session.beginConfiguration()
                    if session.inputs.contains(where: { $0 === replacement }) { session.removeInput(replacement) }
                    if !session.inputs.contains(where: { $0 === input }), session.canAddInput(input) {
                        session.addInput(input)
                    }
                    try? Self.commitCatchingObjCException(session)
                    CameraDiagnostics.shared.record(error: error, event: "audio_input_swap_commit_failed")
                }
            }
        }
        // EXTMIC1104: outside the gate on purpose. Selecting the input moves the route later,
        // and that route change does not re-request preferences.
        CaptureMicrophoneConfiguration.requestStereoFromExternalInput(audioSession: audioSession)
        let actualExternal = audioSession.currentRoute.inputs.contains { $0.portType != .builtInMic }
        configureAudioWaveformDelegate()
        if applyPreferences {
            CameraDiagnostics.shared.record("video_microphone_direction_applied", fields: [
                    "external": String(actualExternal),
                    "requested": currentSettings.position.rawValue,
                    "requested_mode": currentSettings.effectiveMicrophoneMode.rawValue,
                    "route": appliedMicrophoneRoute?.kind.rawValue ?? "unknown",
                    "route_reason": appliedMicrophoneRoute?.reason ?? "unknown",
                    "enhanced": String(appliedMicrophoneRoute?.enhanced ?? false),
                    "actual_source": audioSession.currentRoute.inputs.first?.selectedDataSource?.dataSourceName ?? "system",
                    "preferred_source": audioSession.preferredInput?.preferredDataSource?.dataSourceName ?? "system",
                    "sample_rate": String(audioSession.sampleRate),
                    "input_channels": String(audioSession.inputNumberOfChannels),
                    "audio_mode": audioSession.mode.rawValue,
                    "audio_category": audioSession.category.rawValue,
                    "multichannel_mode": currentAudioInput.map { String($0.multichannelAudioMode.rawValue) } ?? "none",
                "spatial_layout": String(audioDataOutput.spatialAudioChannelLayoutTag)
            ])
        }
    }

    func syncAudioDataOutputLayoutTag() {
        let tag = Self.audioLayoutTag(for: currentAudioInputForLayout ?? currentAudioInput, mode: currentSettings.mode)
        if audioDataOutput.spatialAudioChannelLayoutTag != tag {
            audioDataOutput.spatialAudioChannelLayoutTag = tag
        }
    }

    /// LIBDEV1028C: the rules are `SingleCameraAudioPolicy` (CameraModesKit, host tested).
    static func audioLayoutTag(for input: AVCaptureDeviceInput?, mode: CameraMode) -> AudioChannelLayoutTag {
        switch SingleCameraAudioPolicy.layout(
            inputUsesFirstOrderAmbisonics: input?.multichannelAudioMode == .firstOrderAmbisonics, mode: mode) {
        case .unknown: kAudioChannelLayoutTag_Unknown
        case .stereo: kAudioChannelLayoutTag_Stereo
        case .firstOrderAmbisonics: kAudioChannelLayoutTag_HOA_ACN_SN3D | 4
        }
    }

    static func applyFirstOrderAmbisonicsIfWanted(
        to input: AVCaptureDeviceInput,
        settings: ShotGuideCaptureSettings,
        externalRouteActive: Bool
    ) {
        guard SingleCameraAudioPolicy.inputWantsFirstOrderAmbisonics(
            singleCameraModeIsVideo: settings.singleCameraMode == .video,
            externalRouteActive: externalRouteActive,
            supported: input.isMultichannelAudioModeSupported(.firstOrderAmbisonics)),
            input.multichannelAudioMode != .firstOrderAmbisonics else { return }
        input.multichannelAudioMode = .firstOrderAmbisonics
    }

    /// EXTMIC1104: the refresh can run before a mode switch has finished and the route may settle
    /// without a notification, so this runs again once audio is actually flowing.
    func requestExternalStereoInputIfNeeded() {
        guard session.isRunning, !AirPodsTrackRecorder.shared.isActive else { return }
        CaptureMicrophoneConfiguration.requestStereoFromExternalInput()
    }

    /// AWSTAT1029: everything that decides whether the waveform widget can show a signal, for
    /// `audio_waveform_widget_state` / `audio_waveform_no_samples`. The widget stayed on
    /// "waiting for signal" with AirPods connected and nothing in the log said why.
    func audioWaveformPipelineFacts() -> [String: String] {
        let audio = AVAudioSession.sharedInstance()
        var fields: [String: String] = [
            "audio_output_attached": String(session.outputs.contains { $0 === audioDataOutput }),
            "audio_delegate_set": String(audioDataOutput.sampleBufferDelegate != nil),
            "audio_input_present": String(currentAudioInput != nil),
            "waveform_route": audioWaveformRouteID ?? "none",
            "applied_route": appliedMicrophoneRoute?.kind.rawValue ?? "none",
            "applied_enhanced": String(appliedMicrophoneRoute?.enhanced ?? false),
            "multichannel_mode": currentAudioInput.map { String($0.multichannelAudioMode.rawValue) } ?? "none",
            "session_running": String(session.isRunning),
            "session_interrupted": String(session.isInterrupted),
            "airpods_recorder_active": String(AirPodsTrackRecorder.shared.isActive),
            "uses_app_audio_session": String(session.usesApplicationAudioSession),
            "auto_configures_audio_session": String(session.automaticallyConfiguresApplicationAudioSession),
            "owns_bluetooth_session": String(ownsBluetoothAudioSession),
            "category": audio.category.rawValue,
            "audio_mode": audio.mode.rawValue,
            "options": String(audio.categoryOptions.rawValue),
            "inputs": audio.currentRoute.inputs.map { "\($0.portType.rawValue):\($0.channels?.count ?? 0)" }.joined(separator: ","),
            "outputs": audio.currentRoute.outputs.map(\.portType.rawValue).joined(separator: ","),
            "preferred_input": audio.preferredInput?.portType.rawValue ?? "none",
            "input_channels": String(audio.inputNumberOfChannels),
            "max_input_channels": String(audio.maximumInputNumberOfChannels),
            "preferred_input_channels": String(audio.preferredInputNumberOfChannels),
            "sample_rate": String(audio.sampleRate)
        ]
        if #available(iOS 26.0, *) {
            fields["bluetooth_hq_recording"] = String(session.sgBluetoothHighQualityRecording)
        }
        return fields
    }

    func configureAudioWaveformDelegate() {
        guard session.outputs.contains(where: { $0 === audioDataOutput }) else {
            audioDataOutput.setSampleBufferDelegate(nil, queue: nil)
            audioWaveformDelegate = nil
            horizonLockAudioDelegate = nil
            audioWaveformRouteID = nil
            return
        }
        let actualInput = AVAudioSession.sharedInstance().currentRoute.inputs.first
        // AIRLR1018C: separate channel meters only when one input port carries the stereo pair.
        audioWaveformMeter?.setReportsChannelBreakdown(AVAudioSession.sharedInstance().currentRoute.inputs.count <= 1)
        // AIRLR1018A: when the live microphone is a Bluetooth route (AirPods), the widget takes
        // that identity immediately: its own id (so placement is kept) and the product name.
        let isBluetoothInput = actualInput?.portType == .bluetoothHFP || actualInput?.portType == .bluetoothLE
        // MICROUTE1026C: name the route the app decided on, not the one
        // `AVAudioSession` happens to be reporting. `selectedDataSource` is nil
        // until a route settles, so deriving the label from it made the widget
        // alternate between "System Microphone" and "Rear Microphone" while a
        // Video session was starting. The latched resolution is stable.
        let latched = appliedMicrophoneRoute
        let route: (id: String, label: String, isShared: Bool)
        switch latched?.kind {
        // FIX26-1028 (#11): the widget names the route in one word — Front / Rear / System /
        // Ext (external input) / AirPods — so it stays readable at widget size.
        case .airPods:
            route = ("single.airpods.mic", "AirPods", true)
        case .aux:
            route = ("single.aux", "Ext", true)
        case .front:
            route = ("single.front", "Front", false)
        case .back:
            route = ("single.back", "Back", false)
        case .system, .none:
            route = isBluetoothInput
                ? ("single.airpods.mic", "AirPods", true)
                : Self.audioWaveformRoute(for: currentVideoInput?.device.position ?? .unspecified)
        }
        let orientation = actualInput?.selectedDataSource?.orientation
        let directional = orientation == .front || orientation == .back
        let actualLabel: String = {
            if let latched { return route.label }
            if isBluetoothInput { return route.label }
            if let port = actualInput?.portType, port != .builtInMic { return "Ext" }
            if directional { return orientation == .front ? "Front" : "Back" }
            return "System"
        }()
        if audioWaveformRouteID != route.id {
            let previousRoute = audioWaveformRouteID
            audioWaveformMeter?.reset()
            audioWaveformRouteID = route.id
            CameraDiagnostics.shared.record("microphone_waveform_route_changed", fields: [
                "previous_route": previousRoute ?? "none",
                "route": route.id
            ])
        }
        // DALIVE1107: a live-graded Dual Aspect records through the same writer, so it needs the audio too.
        if (currentSettings.singleCameraMode == .video || currentSettings.mode == .cinematic
            || (currentSettings.singleCameraMode == .dualAspect && currentSettings.sharesHighRateMovieData)),
           let horizonLockRecorder {
            // IP11V1013A: the shared high-rate writer also owns standard audio,
            // including when no waveform meter or roll processor is active.
            let delegate = HorizonLockAudioSampleBufferDelegate(
                meter: audioWaveformMeter,
                routeID: route.id,
                label: actualLabel,
                isShared: !directional,
                sourceClock: session.synchronizationClock,
                sink: horizonLockRecorder
            )
            horizonLockAudioDelegate = delegate
            audioWaveformDelegate = nil
            audioDataOutput.setSampleBufferDelegate(delegate, queue: audioWaveformQueue)
            return
        }
        horizonLockAudioDelegate = nil
        guard let audioWaveformMeter else {
            audioDataOutput.setSampleBufferDelegate(nil, queue: nil)
            audioWaveformDelegate = nil
            return
        }
        let delegate = AudioWaveformSampleBufferDelegate(
            meter: audioWaveformMeter,
            routeID: route.id,
            label: actualLabel,
            isShared: !directional
        )
        audioWaveformDelegate = delegate
        audioDataOutput.setSampleBufferDelegate(delegate, queue: audioWaveformQueue)
    }

    nonisolated static func audioWaveformRoute(
        for position: AVCaptureDevice.Position
    ) -> (id: String, label: String, isShared: Bool) {
        switch position {
        case .front: ("single.front", "Front", false)
        case .back: ("single.back", "Back", false)
        default: ("single.shared", "System", true)
        }
    }

    func enrichedMetadataSnapshot(
        _ snapshot: CaptureMetadataSnapshot?,
        settings: ShotGuideCaptureSettings
    ) -> CaptureMetadataSnapshot {
        let device = currentVideoInput?.device
        let captureFields = [
            "captureMode": settings.mode.rawValue,
            "cameraPosition": device?.position == .front ? "front" : "back",
            "cameraDeviceType": device?.deviceType.rawValue ?? "unknown",
            "cameraModelID": device?.modelID ?? "unknown",
            "photoResolution": settings.photoResolution.rawValue,
            "videoResolution": settings.videoResolution.rawValue,
            "frameRate": String(settings.frameRate),
            "photoCodec": settings.photoCodec.rawValue,
            "videoCodec": settings.videoCodec.rawValue
        ]
        return (snapshot ?? CaptureMetadataSnapshot.current(location: nil))
            .addingMediaFields(captureFields)
    }

    func embedPhotoMetadata(
        in result: CaptureResult,
        snapshot: CaptureMetadataSnapshot,
        codec: CapturePhotoCodec
    ) -> CaptureResult {
        guard let data = result.data else { return result }
        // SAVEHW1101: a deferred proxy goes to Photos untouched. Its metadata fallback re-encoded
        // the placeholder (1.5 → 5.7 MB), which could cut it off from Apple's final render. The
        // capture EXIF is already in it; location and date travel with the Photos request.
        guard result.metadata["resourceType"] != "photoProxy" else {
            var metadata = result.metadata.merging(snapshot.mediaFields) { current, _ in current }
            metadata["metadataEmbedded"] = "false"
            metadata["locationTagged"] = String(snapshot.location != nil)
            return result.replacing(metadata: metadata)
        }
        let embeddingStarted = ProcessInfo.processInfo.systemUptime
        // SENSLUT1101: the sensor's gain, exposure and white balance travel in the EXIF user comment,
        // so a look applied later (deferred processing) still knows the light it was shot in.
        let snapshot = snapshot.addingMediaFields(currentSensorContext()?.fields ?? [:])
            .carryingNaturalRecipe(from: result.metadata)
        let embedded = snapshot.embeddingImageMetadata(in: data, codec: codec)
        let embeddedData = embedded ?? data
        var metadata = result.metadata.merging(snapshot.mediaFields) { current, _ in current }
        metadata["metadataEmbedded"] = String(embedded != nil)
        metadata["locationTagged"] = String(snapshot.location != nil)
        metadata["photoMetadataEmbeddingMilliseconds"] = String(
            (ProcessInfo.processInfo.systemUptime - embeddingStarted) * 1_000
        )
        CameraDiagnostics.shared.record("photo_metadata_embedding_completed", fields: [
            "mode": result.mode.rawValue, "codec": codec.rawValue,
            "milliseconds": metadata["photoMetadataEmbeddingMilliseconds"] ?? "",
            "source_bytes": String(data.count), "output_bytes": String(embeddedData.count)
        ])
        return CaptureResult(
            kind: result.kind,
            data: embeddedData,
            fileURL: result.fileURL,
            pairedVideoURL: result.pairedVideoURL,
            mode: result.mode,
            capturedAt: snapshot.capturedAt,
            metadata: metadata,
            photoPayload: result.photoPayload,
            savedToPhotos: result.savedToPhotos
        )
    }

    func savePhotoToLibrary(
        _ data: Data,
        pairedVideoURL: URL?,
        isDeferredProxy: Bool,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws -> Bool {
        try await photoLibraryImporter.savePhotoToLibrary(data, pairedVideoURL: pairedVideoURL,
            isDeferredProxy: isDeferredProxy, metadataSnapshot: metadataSnapshot)
    }

    func savePhotoToLibraryWithIdentifier(
        _ data: Data,
        pairedVideoURL: URL?,
        isDeferredProxy: Bool,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws -> (saved: Bool, identifier: String?) {
        try await photoLibraryImporter.savePhotoToLibraryWithIdentifier(data, pairedVideoURL: pairedVideoURL,
            isDeferredProxy: isDeferredProxy, metadataSnapshot: metadataSnapshot)
    }

    func saveVideoToLibrary(
        _ url: URL,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws -> Bool {
        try await photoLibraryImporter.saveVideoToLibrary(url, metadataSnapshot: metadataSnapshot)
    }

    /// PHSAVE1025: durable staging only. Returns the handle the caller commits
    /// after the shutter is released.
    func stagePhotoToLibrary(
        _ data: Data,
        pairedVideoURL: URL?,
        isDeferredProxy: Bool,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws -> PhotoSaveHandle {
        try await photoLibraryImporter.stagePhotoToLibrary(
            data, pairedVideoURL: pairedVideoURL,
            isDeferredProxy: isDeferredProxy, metadataSnapshot: metadataSnapshot
        )
    }

    /// PHSAVE1025: commit a previously staged handle. The importer serializes
    /// concurrent commits, so several shots may be in flight.
    func commitPhotoSave(_ handle: PhotoSaveHandle) async throws -> String {
        try await photoLibraryImporter.commitPhotoSave(handle)
    }

    func savePhotoPairToLibrary(
        original: Data, processed: Data, pairedVideoURL: URL?,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws -> [(saved: Bool, identifier: String?)] {
        try await photoLibraryImporter.savePhotoPairToLibrary(original: original, processed: processed,
            pairedVideoURL: pairedVideoURL, metadataSnapshot: metadataSnapshot)
    }

    func photoPairRecoveryAcceptance(original: Data) async throws -> [String: String] {
        try await photoLibraryImporter.photoPairRecoveryAcceptance(original: original)
    }

    func resumeAuthorizedPhotoLibraryRecovery() async {
        await photoLibraryImporter.resumeAuthorizedPhotoLibraryRecovery()
    }

    func handlePhotoLibraryActivation() async {
        await resumeAuthorizedPhotoLibraryRecovery()
    }

    func requestMicrophoneAuthorization() async -> Bool {
        await CameraHardwareDiscovery.requestAuthorization(for: .audio) == .authorized
    }

    func configureDeferredStartPolicy(hasVideoDataConsumer: Bool) {
        let decision = DeferredStartPolicy.resolve(
            hasVideoDataConsumer: hasVideoDataConsumer,
            manualDeferredStartSupported: session.isManualDeferredStartSupported
        )
        let horizonGraph = currentSettings.singleCameraMode == .video && currentSettings.horizonLockMode.isEnabled
        // The frame writer needs video and audio ready together. Do not lazily
        // start the audio route after the Horizon graph begins delivering video.
        session.automaticallyRunsDeferredStart = !horizonGraph && decision.automaticallyRunsDeferredStart
        let policies: [(DeferredStartOutputKind, AVCaptureOutput)] = [
            (.photo, photoOutput),
            (.movie, movieOutput),
            (.metadata, metadataOutput),
            (.audio, audioDataOutput),
            (.videoData, videoDataOutput),
            (.depthData, depthDataOutput)
        ]
        var readback: [String] = []
        for (kind, output) in policies {
            guard output.isDeferredStartSupported else {
                readback.append("\(kind.rawValue)=unsupported")
                continue
            }
            let deferred = !horizonGraph && decision.defers(kind)
            output.isDeferredStartEnabled = deferred
            readback.append("\(kind.rawValue)=\(deferred ? "deferred" : "immediate")")
        }
        CameraDiagnostics.shared.record("single_session_deferred_start_policy", fields: [
            "automatic": String(session.automaticallyRunsDeferredStart),
            "manual_supported": String(decision.manualDeferredStartSupported),
            "video_data_consumer": String(hasVideoDataConsumer),
            "outputs": readback.joined(separator: ",")
        ])
    }

    func finishRecording(url: URL?, error: Error?, generation: UInt64) {
        guard recordingLifecycleGeneration == generation else {
            // RECFAIL1116: a take whose graph was reset before its movie finished is saved, not dropped.
            finishOrphanedMovieTake(url: url, error: error, generation: generation)
            return
        }
        let startWasPending = movieStartContinuation != nil
        if movieStartContinuation != nil {
            let startError = error.map {
                CaptureError.captureFailed($0.localizedDescription)
            } ?? CaptureError.captureFailed("Recording ended before it started.")
            completeMovieStart(.failure(startError), generation: generation)
        }
        guard movieContinuation != nil else {
            // UNSOL1019: the system ended the take with no stop pending (storage full, limit
            // reached, interruption). A movie that AVFoundation finished cleanly (no error) is
            // real footage: keep it and put it in Photos instead of deleting it. Anything else
            // is a failed start and is removed as before.
            let finishedCleanly = error == nil && url.map { FileManager.default.fileExists(atPath: $0.path) } == true
            // After a stop that timed out, the screen has already left recording; this is the late finish of that take.
            let stopAlreadyHandled = stopTimedOutRecordingURL != nil
            stopTimedOutRecordingURL = nil
            if finishedCleanly, let url = recordingURL ?? url {
                let snapshot = recordingMetadataSnapshot
                let saveToPhotos = (recordingSettings?.saveToPhotos ?? true) || savesSystemEndedTake
                CameraDiagnostics.shared.record("movie_finished_unsolicited_preserved", fields: [
                    "save_to_photos": String(saveToPhotos)
                ])
                if !stopAlreadyHandled {
                    systemEndedTakeSavesToPhotos = saveToPhotos
                    systemEndedRecordingObserver?()
                }
                if saveToPhotos {
                    Task { [weak self] in
                        guard let self else { return }
                        do {
                            _ = try await self.saveVideoToLibrary(url, metadataSnapshot: snapshot)
                            CameraDiagnostics.shared.record("movie_finished_unsolicited_saved")
                        } catch {
                            // The file stays in app storage; nothing is deleted on a failed save.
                            CameraDiagnostics.shared.record(error: error, event: "movie_finished_unsolicited_save_failed")
                            // REMAIN1120 A4: the alert said the video is being saved; say it was not.
                            CameraUserNotice.post(CaptureError.systemEndedCopyFailedNotice)
                        }
                    }
                }
            } else if let recordingURL {
                // PAIDQA1120: a take that was already running and ended with an error keeps its file for
                // the next launch's recovery, and the screen leaves recording now.
                let kept = Self.removeFailedRecording(
                    at: recordingURL, stage: "start", keepsRecordedBytes: !startWasPending)
                if kept, !stopAlreadyHandled {
                    systemEndedTakeSavesToPhotos = false
                    systemEndedRecordingObserver?()
                }
            }
            movieDelegate = nil
            recordingSettings = nil
            recordingURL = nil
            recordingMetadataSnapshot = nil
            lifecycle = .failed
            return
        }
        let result: Result<CaptureResult, Error>
        if let error {
            result = .failure(CaptureError.captureFailed(error.localizedDescription))
        } else if let url, let settings = recordingSettings {
            let metadataSnapshot = recordingMetadataSnapshot
            var metadata = metadataSnapshot?.mediaFields ?? [:]
            metadata["locationTagged"] = String(metadataSnapshot?.location != nil)
            if settings.mode == .cinematic {
                metadata.merge([
                    "cinematicCaptureEnabled": "true",
                    "simulatedAperture": String(settings.simulatedAperture),
                    "cinematicFocusBehavior": settings.cinematicFocusBehavior.rawValue
                ]) { _, new in new }
            }
            result = .success(CaptureResult(
                kind: .video,
                fileURL: url,
                mode: settings.mode,
                capturedAt: metadataSnapshot?.capturedAt ?? Date(),
                metadata: metadata
            ))
        } else {
            result = .failure(CaptureError.captureFailed("The movie file was not created."))
        }
        completeMovieRecording(result)
    }
}
