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
    func sessionOutputIdentityReadback() -> [ObjectIdentifier] {
        [photoOutput, movieOutput, videoDataOutput, depthDataOutput, audioDataOutput, metadataOutput]
            .map { ObjectIdentifier($0) }
    }

    func replaceSessionIfNeeded(multiCam: Bool) {
        guard (session is AVCaptureMultiCamSession) != multiCam else { return }
        let oldSession = session
        // REVTOP1027 (C12): a wedged start still holds the lock `isRunning` takes.
        if !sessionRuntime.hasWedgedSession, oldSession.isRunning { sessionRuntime.stopRunning() }
        horizonLockProcessor?.stop()
        horizonLockProcessor = nil
        videoDataMultiplexer.setHorizonLock(processor: nil, sink: horizonLockRecorder, transformObserver: nil)
        videoDataOutput.setSampleBufferDelegate(nil, queue: nil)
        audioDataOutput.setSampleBufferDelegate(nil, queue: nil)
        // The runtime tears down the old graph before atomically swapping the
        // session. Preview layers may still hold the stripped old session.
        sessionRuntime.replaceSessionIfNeeded(multiCam: multiCam)
        renewSessionOutputs()
        currentAudioInput = nil
        currentVideoInput = nil
        activeGraph = nil
        isConfigured = false
        captureControls = []
    }

    func configureSessionGraph(
        for settings: ShotGuideCaptureSettings,
        preparesRecording: Bool = false,
        horizonSupportResolution preflightedHorizonSupportResolution: HorizonLockSupportResolution? = nil,
        excludeOptionalPreviewBranch: Bool = false
    ) throws {
        // MODSW1015A: graph build timing (resolve / pre-begin / build / commit).
        let graphTimingStart = ProcessInfo.processInfo.systemUptime
        if requiresGraphReplacement {
            reset()
            requiresGraphReplacement = false
            CameraDiagnostics.shared.record("single_failed_graph_replaced")
        }
        zoomOperationGeneration &+= 1
        let settings = settings.enforcingAudioPolicy()
        let cinematicResolution: (device: AVCaptureDevice, format: AVCaptureDevice.Format)?
        let resolvedDevice: ResolvedCameraDevice?
        if settings.mode == .cinematic {
            cinematicResolution = resolveCinematicDevice(for: settings)
            resolvedDevice = cinematicResolution.map { ResolvedCameraDevice(device: $0.device) }
        } else if let preflightedDevice = preflightedHorizonSupportResolution?.resolvedDevice {
            cinematicResolution = nil
            resolvedDevice = preflightedDevice
        } else {
            cinematicResolution = nil
            resolvedDevice = resolveDevice(for: settings)
        }
        guard var resolvedDevice else {
            throw CaptureError.cameraUnavailable
        }
        var usablePreflight = preflightedHorizonSupportResolution
        if resolvedDevice.device.deviceType != .builtInLiDARDepthCamera,
           let substitute = depthMonitorDeviceSubstitute(
               for: settings,
               candidates: discoverDevices().filter { $0.position == resolvedDevice.device.position },
               position: resolvedDevice.device.position) {
            resolvedDevice = substitute
            // DPTMON1018C: a preflighted format belongs to the previous device; re-resolve on LiDAR.
            usablePreflight = nil
        }
        let device = resolvedDevice.device
        let videoFormatInventory = resolvedDevice.videoFormatInventory
        let cinematicFormat = cinematicResolution?.format
        let deviceSupportsRequestedMode: Bool = switch settings.mode {
        case .slowMotion:
            videoFormatInventory?.supportsSlowMotion(
                requestedFrameRate: max(120, settings.frameRate)
            ) ?? false
        case .cinematic:
            cinematicFormat != nil
        default:
            false
        }
        guard capability == .unavailable
            || capability.supports(settings.mode)
            || settings.mode == .photo
            || deviceSupportsRequestedMode else {
            let cinematicFormatAvailable = settings.mode == .cinematic
                ? cinematicFormat != nil
                : preferredCinematicFormat(for: device, settings: settings) != nil
            CameraDiagnostics.shared.record("capture_mode_rejected", fields: [
                "mode": settings.mode.rawValue,
                "device": device.uniqueID,
                "device_type": device.deviceType.rawValue,
                "cinematic_format_available": String(cinematicFormatAvailable)
            ])
            throw CaptureError.unsupported(settings.mode.rawValue)
        }

        let horizonSupportResolution = usablePreflight
            ?? resolveHorizonLockSupport(for: settings, resolvedDevice: resolvedDevice)
        let horizonSupport = horizonSupportResolution.support
        guard horizonSupport.isSupported else {
            throw CaptureError.unsupported(horizonSupport.reason ?? "Horizon Lock")
        }
        try configureHorizonAudioSession(for: settings)
        if (settings.singleCameraMode == .video || settings.mode == .cinematic), settings.horizonLockMode.isEnabled,
           let locked = settings.horizonLockCaptureOrientation {
            videoRotationAngle = CGFloat(locked.videoRotationAngle)
            usesHorizonLevelRotation = false
        }
        let sharedMovieData = usesSharedHighRateMovieData(for: settings)
        let graph = CaptureGraphDescriptor.forSettings(settings, sharesMovieData: sharedMovieData)
        let horizon = settings.singleCameraMode == .video && settings.horizonLockMode.isEnabled
        let includeVideoFrameSink = !excludeOptionalPreviewBranch && videoFrameSink != nil
        let hasVideoDataConsumer = includeVideoFrameSink || timeLapseRecorder != nil || horizon || sharedMovieData
        lifecycle = .configuring
        let graphBeginUptime = ProcessInfo.processInfo.systemUptime

        session.beginConfiguration()
        // OUTPUTKEEP1026B: pay for a deferred video-data-output removal here.
        // The graph is being rebuilt anyway, so dropping the output costs
        // nothing — unlike the live commit it would have needed on the running
        // session that deferred it.
        if pendingVideoDataOutputRemoval {
            pendingVideoDataOutputRemoval = false
            if !hasVideoDataConsumer,
               session.outputs.contains(where: { $0 === videoDataOutput }) {
                session.removeOutput(videoDataOutput)
                CameraDiagnostics.shared.record("video_data_output_removal_deferred_applied", fields: [
                    "mode": settings.mode.rawValue,
                    "graph": String(describing: graph)
                ])
            }
        }
        // SESCMT925: commitConfiguration validates the graph and raises an ObjC
        // NSException on an illegal input/output/connection combination (e.g. a
        // cinematic→video warm reconfigure). That exception is not catchable by
        // Swift try/catch and aborts the process. Commit only after the whole
        // configuration succeeded, and route the commit through the ObjC bridge
        // so a validation failure surfaces as a Swift error and leaves the
        // session marked unconfigured for the caller to rebuild, rather than a
        // half-built graph being committed on a mid-configuration throw.
        var configurationCommitted = false
        var configurationCommitAttempted = false
        defer {
            if !configurationCommitted {
                if !configurationCommitAttempted {
                    // End a failed mutation with an empty, coherent graph. Never
                    // publish the half-configured inputs/outputs as a fallback.
                    session.controls.forEach(session.removeControl)
                    session.connections.forEach(session.removeConnection)
                    session.outputs.forEach(session.removeOutput)
                    session.inputs.forEach(session.removeInput)
                    try? Self.commitCatchingObjCException(session)
                }
                // A failed commit must not be committed a second time by defer.
                // The next attempt recreates the session before rebuilding.
                requiresGraphReplacement = true
                isConfigured = false
                activeGraph = nil
                lifecycle = .failed
            }
        }
        if let currentAudioInput {
            if SingleCameraAudioPolicy.appliesMicrophoneDirection(singleCameraModeIsVideo: settings.singleCameraMode == .video) {
                CaptureMicrophoneConfiguration.apply(settings.effectiveMicrophoneMode, cameraPosition: settings.position,
                    to: currentAudioInput, sessionKind: microphoneSessionKind,
                    externalRouteActive: AirPodsTrackRecorder.shared.isActive)
            } else {
                CaptureMicrophoneConfiguration.clearStereoPattern()
                // LIBDEV1028C: kept as before — this path has never checked the AirPods recorder.
                Self.applyFirstOrderAmbisonicsIfWanted(to: currentAudioInput, settings: settings,
                                                       externalRouteActive: false)
            }
        }
        let fastPreviewProxy = !excludeOptionalPreviewBranch && wantsFastIndependentVideoPreview(for: settings)
        let manualDimensions = horizon || fastPreviewProxy || sharedMovieData
        if manualDimensions || (videoDataOutput.deliversPreviewSizedOutputBuffers && !fastPreviewProxy) {
            // Set the native-size policy while detached; never encode a preview proxy as 4K.
            if session.outputs.contains(where: { $0 === videoDataOutput }) { session.removeOutput(videoDataOutput) }
            VideoDataOutputBufferRuntime.configure(
                to: videoDataOutput,
                automaticDimensions: false,
                disablePreviewSizedDelivery: true
            )
            videoDataOutput.deliversPreviewSizedOutputBuffers = fastPreviewProxy
        }

        let needsAudio = graph.audioInput
        if !needsAudio {
            audioDataOutput.setSampleBufferDelegate(nil, queue: nil)
            audioWaveformDelegate = nil
            audioWaveformRouteID = nil
            if session.outputs.contains(where: { $0 === audioDataOutput }) {
                session.removeOutput(audioDataOutput)
            }
            if let currentAudioInput {
                session.removeInput(currentAudioInput)
                self.currentAudioInput = nil
            }
        } else if currentAudioInput == nil,
                  CameraHardwareDiscovery.authorizationState(for: .audio) == .authorized,
                  let input = preparedAudioInput ?? CameraHardwareDiscovery.makeDefaultAudioInput(),
                  session.canAddInput(input) {
            session.addInput(input)
            if SingleCameraAudioPolicy.appliesMicrophoneDirection(singleCameraModeIsVideo: settings.singleCameraMode == .video) {
                CaptureMicrophoneConfiguration.apply(settings.effectiveMicrophoneMode, cameraPosition: settings.position,
                    to: input, sessionKind: microphoneSessionKind,
                    externalRouteActive: AirPodsTrackRecorder.shared.isActive)
            } else {
                CaptureMicrophoneConfiguration.clearStereoPattern()
            }
            currentAudioInput = input
            Self.applyFirstOrderAmbisonicsIfWanted(to: input, settings: settings,
                                                   externalRouteActive: AirPodsTrackRecorder.shared.isActive)
        }

        if currentVideoInput?.device.uniqueID != device.uniqueID {
            if let currentVideoInput { session.removeInput(currentVideoInput) }
            guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
                throw CaptureError.configurationFailed("Camera input")
            }
            session.addInput(input)
            currentVideoInput = input
            observeSystemPressure(of: input.device)
            startSensorStateUpdates()   // SENSLUT1101
            activateCalibrationProfile()
        }

        try configureOutput(photoOutput, enabled: graph.photoOutput, name: "Photo output")
        try configureOutput(
            videoDataOutput,
            enabled: hasVideoDataConsumer,
            name: "Sensor frame output"
        )
        try configureOutput(
            movieOutput,
            enabled: graph.movieOutput && !horizon,
            name: "Movie output"
        )
        // The output channel layout must match the input's multichannel mode
        // before commit. Per AVCaptureAudioDataOutput: with a non-FOA input the
        // session accepts only kAudioChannelLayoutTag_Unknown, and an FOA input
        // requires FOA or Stereo. A stale Stereo tag left over from a prior FOA
        // mode makes -[AVCaptureSession _validateAudioConfiguration:] throw on
        // video entry (input is forced to .none there).
        audioDataOutput.spatialAudioChannelLayoutTag = Self.audioLayoutTag(for: currentAudioInput, mode: settings.mode)
        try configureOutput(
            audioDataOutput,
            enabled: needsAudio && currentAudioInput != nil,
            name: "Audio waveform output"
        )

        try configureOutput(metadataOutput, enabled: graph.metadataOutput, name: "Cinematic metadata output")
        // QRLIVE1018A: photo modes scan QR codes from the preview; Cinematic sets its own types later.
        if graph.metadataOutput, settings.mode != .cinematic {
            let types: [AVMetadataObject.ObjectType] = metadataOutput.availableMetadataObjectTypes.contains(.qr) ? [.qr] : []
            metadataOutput.metadataObjectTypes = types
            CameraDiagnostics.shared.record("live_qr_metadata_configured", fields: [
                "mode": settings.mode.rawValue, "qr_available": String(!types.isEmpty)
            ])
        }
        configureDeferredStartPolicy(hasVideoDataConsumer: hasVideoDataConsumer)

        let preset = session is AVCaptureMultiCamSession || settings.mode == .slowMotion || settings.mode == .cinematic
            ? AVCaptureSession.Preset.inputPriority
            : settings.mode.requiresVideoRecording
                ? settings.videoResolution.sessionPreset
            : .photo
        if session.canSetSessionPreset(preset) { session.sessionPreset = preset }
        videoDataOutput.alwaysDiscardsLateVideoFrames = true
        multiplexerVideoClock = session.synchronizationClock
        videoDataMultiplexer.setVideoClock(session.synchronizationClock)
        let preferredPixelFormat = VideoDataPixelFormatPolicy.preferredPixelFormat(
            available: videoDataOutput.availableVideoPixelFormatTypes,
            hdrEnabled: settings.mode.requiresVideoRecording && settings.hdrEnabled
        )
        // Configure once before activeFormat changes; resetting an attached
        // output afterward raises an AVFoundation exception on physical iPhone.
        videoDataOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: preferredPixelFormat
        ]
        videoDataOutput.setSampleBufferDelegate(
            hasVideoDataConsumer ? videoDataMultiplexer : nil,
            queue: hasVideoDataConsumer ? videoFrameQueue ?? frameQueue : nil
        )
        configureAudioWaveformDelegate()
        if settings.mode == .cinematic,
           session.outputs.contains(where: { $0 === depthDataOutput }) {
            depthDataOutput.setDelegate(nil, callbackQueue: nil)
            session.removeOutput(depthDataOutput)
        }
        try configureModeSpecificCapture(
            for: settings,
            device: device,
            preparesRecording: preparesRecording,
            cinematicFormat: cinematicFormat,
            videoFormatInventory: videoFormatInventory,
            preflightedVideoFormatSelection: horizonSupportResolution.videoFormatSelection
        )
        if LaunchArguments.has(.uiTestInjectSingleGraphFailure),
           lastConfiguredSettings != nil, !didInjectConfigurationFailure {
            didInjectConfigurationFailure = true
            CameraDiagnostics.shared.record("single_graph_failure_injected", fields: ["mode": settings.mode.rawValue])
            throw CaptureError.configurationFailed("ALLTMP0001 injected partial graph failure")
        }
        try configureDevice(device, for: settings, preparesRecording: preparesRecording)
        let orientation = sensorOrientationRegistry.register(
            device: device,
            orientationEpoch: orientationEpoch
        )
        sensorOrientationSnapshot = orientation
        publishSensorOrientationResolution(orientation)
        CameraDiagnostics.shared.record("sensor_orientation_registered", fields: [
            "position": orientation.position.rawValue,
            "device_type": orientation.deviceType,
            "preview_angle": String(orientation.previewAngle),
            "capture_angle": String(orientation.captureAngle),
            "portrait_canvas_angle": String(portraitCanvasRotationDegrees),
            "cardinal_capture_angles": CameraInterfaceOrientation.allCases.map {
                "\($0.rawValue):\(sensorCaptureRotationDegrees(for: $0.videoRotationAngle))"
            }.joined(separator: "|"),
            "source_dimensions": "\(orientation.sourceWidth ?? 0)x\(orientation.sourceHeight ?? 0)",
            "epoch": String(orientation.orientationEpoch),
            "revision": String(orientation.revision),
            "source": orientation.source.rawValue
        ])
        configurePreviewDepthOutput(for: settings, device: device)
        if graph.photoOutput {
            let enablesAppleProRAW = settings.photoCodec == .raw
                && photoOutput.isAppleProRAWSupported
            if photoOutput.isAppleProRAWEnabled != enablesAppleProRAW {
                photoOutput.isAppleProRAWEnabled = enablesAppleProRAW
            }
            if let dimensions = selectedPhotoDimensions(for: settings, device: device) {
                photoOutput.maxPhotoDimensions = dimensions
            }
            if !graph.movieOutput && !sharedMovieData {
                hardwareSupportsLivePhoto = photoOutput.isLivePhotoCaptureSupported
            }
            photoOutput.isLivePhotoCaptureEnabled = settings.livePhotoEnabled
                && !graph.movieOutput
                && !sharedMovieData
                && settings.photoCodec != .raw
                && (hardwareSupportsLivePhoto || photoOutput.isLivePhotoCaptureSupported)
            let requestsDepthData = Self.requestsDepthData(for: settings.mode)
            photoOutput.isDepthDataDeliveryEnabled = requestsDepthData
                && photoOutput.isDepthDataDeliverySupported
            photoOutput.isPortraitEffectsMatteDeliveryEnabled = requestsDepthData
                && photoOutput.isPortraitEffectsMatteDeliverySupported
            configurePhotoQualityPipeline(for: settings)
        }
        configureVideoConnections(
            mirrorFrontCamera: settings.mirrorFrontCamera && settings.position == .front,
            stabilization: settings.mode == .timeLapse || horizon
                ? settings.stabilization
                : nil
        )
        if graph.movieOutput {
            // Apply against the final format before preview starts. Previously
            // movie stabilization changed only when recording began.
            configureMovieOutput(for: settings)
        }
        configureVideoDataOutputBufferPolicy(
            for: device,
            previewSized: hasVideoDataConsumer && includeVideoFrameSink
                && timeLapseRecorder == nil && !horizon && !sharedMovieData,
            horizonLocked: horizon
        )
        try configureHorizonLockProcessor(for: settings)
        configureCaptureControls(for: device)
        // Commit exactly once; the failure path retires this graph before reuse.
        configurationCommitAttempted = true
        let graphCommitUptime = ProcessInfo.processInfo.systemUptime
        try Self.commitCatchingObjCException(session)
        configurationCommitted = true
        let graphDoneUptime = ProcessInfo.processInfo.systemUptime
        CameraDiagnostics.shared.record("single_graph_phase_timing", fields: [
            "mode": settings.mode.rawValue,
            "resolve_and_pre_ms": String(format: "%.1f", (graphBeginUptime - graphTimingStart) * 1_000),
            "build_ms": String(format: "%.1f", (graphCommitUptime - graphBeginUptime) * 1_000),
            "commit_ms": String(format: "%.1f", (graphDoneUptime - graphCommitUptime) * 1_000)
        ])
        activeGraph = graph
        isConfigured = true
        lifecycle = .ready
    }

    /// Commits an AVCaptureSession configuration, converting the ObjC
    /// ``NSException`` that ``commitConfiguration`` raises on an invalid graph
    /// into a Swift-catchable error (SESCMT925).
    /// ACTCRASH1107 (iPhone 18, Action 4K fell back to 1920x1440): AVFoundation threw an
    /// Objective-C exception from `recommendedVideoSettings` and the app aborted at Record.
    /// Check the codec first and turn any exception into a thrown error, so the take fails
    /// with a message instead of crashing.
    func recommendedWriterVideoSettings(for codec: AVVideoCodecType) throws -> [String: Any]? {
        // PRORESREC1122 (iPhone 18, 11/22: every ProRes take through the writer ended in "Capture failed"):
        // the data output recommends ProRes settings only on a 4:2:2 camera format, and raises for the usual
        // 4:2:0 ones. The writer encodes ProRes from either, so the caller builds plain settings (codec and
        // size) when nil comes back.
        if codec == .proRes422,
           !videoDataOutput.availableVideoCodecTypesForAssetWriter(writingTo: .mov).contains(codec) {
            CameraDiagnostics.shared.record("prores_writer_settings_plain", fields: ["codec": codec.rawValue])
            return nil
        }
        let available = videoDataOutput.availableVideoCodecTypes
        guard available.isEmpty || available.contains(codec) else {
            throw CaptureError.unsupported("Video codec \(codec.rawValue)")
        }
        var result: [String: Any]?
        var caught: NSError?
        let output = videoDataOutput
        let ok = SGRunCatchingObjCException({
            result = output.recommendedVideoSettings(forVideoCodecType: codec, assetWriterOutputFileType: .mov)
        }, &caught)
        guard ok else {
            CameraDiagnostics.shared.record("recommended_video_settings_exception", fields: [
                "codec": codec.rawValue,
                "attached": session.outputs.contains { $0 === output } ? "true" : "false",
                "has_connection": output.connection(with: .video) == nil ? "false" : "true",
                "reason": caught?.localizedDescription ?? "unknown",
                "name": (caught?.userInfo["ExceptionName"] as? String) ?? "unknown"
            ])
            throw CaptureError.captureFailed(caught?.localizedDescription ?? "recommendedVideoSettings")
        }
        return result
    }

    static func commitCatchingObjCException(_ session: AVCaptureSession) throws {
        var caught: NSError?
        let ok = SGRunCatchingObjCException({ session.commitConfiguration() }, &caught)
        if !ok {
            CameraDiagnostics.shared.record("session_commit_configuration_exception", fields: [
                "reason": caught?.localizedDescription ?? "unknown",
                "name": (caught?.userInfo["ExceptionName"] as? String) ?? "unknown"
            ])
            throw CaptureError.configurationFailed(caught?.localizedDescription ?? "commitConfiguration")
        }
    }

    func configureOutput(_ output: AVCaptureOutput, enabled: Bool, name: String) throws {
        let attached = session.outputs.contains(where: { $0 === output })
        if enabled {
            guard attached || session.canAddOutput(output) else {
                throw CaptureError.configurationFailed(name)
            }
            if !attached { session.addOutput(output) }
        } else if attached {
            session.removeOutput(output)
        }
    }

    /// FIX26-1028 (#23): the front-photo restart below must not happen inside a configuration
    /// block — `stopRunning` throws there and aborted the app on portrait back→front after
    /// REVTOP1027 (C9) started batching this update. A caller that opens the block stops the
    /// session first with this predicate and restarts it after its commit.
    private func videoDataOutputChangeNeedsStoppedSession() -> Bool {
        isConfigured && session.isRunning
            && session.outputs.contains(where: { $0 === videoDataOutput }) != requiresVideoDataOutput(for: currentSettings)
            && currentSettings.mode.isPhotoMode && currentSettings.position == .front
    }

    /// Runs `updateVideoDataDelegate` and `updatePreviewDepthOutput` under one commit
    /// (REVTOP1027 C9), with the TrueDepth stop/start kept outside the block.
    func updateVideoDataDelegateAndPreviewDepthOutputBatched() {
        let restartFrontPhoto = videoDataOutputChangeNeedsStoppedSession()
        if restartFrontPhoto { sessionRuntime.stopRunning() }
        session.beginConfiguration()
        updateVideoDataDelegate()
        updatePreviewDepthOutput()
        try? Self.commitCatchingObjCException(session)
        if restartFrontPhoto, isConfigured { sessionRuntime.startRunning() }
    }

    func updateVideoDataDelegate() {
        let hasVideoDataConsumer = requiresVideoDataOutput(for: currentSettings)
        var outputAttached = session.outputs.contains(where: { $0 === videoDataOutput })
        let wasOutputAttached = outputAttached
        // OUTPUTKEEP1026B: removing the video data output from a *running*
        // session commits a live graph change, and on portrait that commit
        // costs ~1.25 s (LiDAR depth connection plus hardware aperture). It is
        // the tail that made a dualAspect -> portrait transition take 1.85 s
        // while the session itself was already delivering frames at 0.58 s.
        //
        // The removal is only ever needed because the preview stopped needing
        // software frames — and that flip is discovered right after a start,
        // against a capability that was still stale while the graph was built.
        // Clearing the delegate stops delivery immediately; the attachment
        // itself can wait for the next `beginConfiguration`, where removing an
        // output is free because the graph is being rebuilt anyway.
        let defersRemoval = isConfigured && !hasVideoDataConsumer
            && outputAttached && session.isRunning
        // TrueDepth can report -12780 when a processed photo preview adds its
        // video output to a running graph. Finish the output/delegate update
        // while stopped, then resume the same selected front sensor.
        let restartFrontPhoto = !defersRemoval && videoDataOutputChangeNeedsStoppedSession()
        if restartFrontPhoto { sessionRuntime.stopRunning() }
        defer {
            if restartFrontPhoto, isConfigured { sessionRuntime.startRunning() }
        }

        if isConfigured, outputAttached != hasVideoDataConsumer {
            if !hasVideoDataConsumer {
                videoDataOutput.setSampleBufferDelegate(nil, queue: nil)
            }
            if defersRemoval {
                pendingVideoDataOutputRemoval = true
                CameraDiagnostics.shared.record("video_data_output_removal_deferred", fields: [
                    "mode": currentSettings.mode.rawValue,
                    "reason": "running_session_commit",
                    "session_running": String(session.isRunning)
                ])
            } else {
                session.beginConfiguration()
                if hasVideoDataConsumer, !outputAttached {
                    if wantsFastIndependentVideoPreview(for: currentSettings) {
                        videoDataOutput.automaticallyConfiguresOutputBufferDimensions = false
                        videoDataOutput.deliversPreviewSizedOutputBuffers = true
                    }
                    if session.canAddOutput(videoDataOutput) {
                        session.addOutput(videoDataOutput)
                        outputAttached = true
                        configureVideoConnections(
                            mirrorFrontCamera: currentSettings.mirrorFrontCamera
                                && currentSettings.position == .front,
                            stabilization: currentSettings.mode == .timeLapse
                                || (currentSettings.singleCameraMode == .video
                                    && currentSettings.horizonLockMode.isEnabled)
                                ? currentSettings.stabilization
                                : nil
                        )
                    } else {
                        CameraDiagnostics.shared.record("video_data_output_attach_failed", fields: [
                            "mode": currentSettings.mode.rawValue,
                            "reason": "session_cannot_add_output"
                        ])
                    }
                } else if !hasVideoDataConsumer, outputAttached {
                    session.removeOutput(videoDataOutput)
                    outputAttached = false
                    pendingVideoDataOutputRemoval = false
                }
                syncAudioDataOutputLayoutTag()
                do { try Self.commitCatchingObjCException(session) }
                catch {
                    requiresGraphReplacement = true
                    isConfigured = false
                    CameraDiagnostics.shared.record(error: error, event: "video_data_binding_commit_failed")
                }
            }
        }
        if !outputAttached { pendingVideoDataOutputRemoval = false }

        guard isConfigured else { return }
        if let device = currentVideoInput?.device {
            configureVideoDataOutputBufferPolicy(
                for: device,
                previewSized: hasVideoDataConsumer && videoFrameSink != nil && timeLapseRecorder == nil
                    && !usesSharedHighRateMovieData(for: currentSettings)
                    && !((currentSettings.singleCameraMode == .video || currentSettings.mode == .cinematic) && currentSettings.horizonLockMode.isEnabled),
                horizonLocked: (currentSettings.singleCameraMode == .video || currentSettings.mode == .cinematic)
                    && currentSettings.horizonLockMode.isEnabled
            )
        }
        videoDataMultiplexer.setVideoClock(multiplexerVideoClock)
        videoDataOutput.setSampleBufferDelegate(
            hasVideoDataConsumer && outputAttached ? videoDataMultiplexer : nil,
            queue: hasVideoDataConsumer && outputAttached ? videoFrameQueue ?? frameQueue : nil
        )
        videoDataMultiplexer.setSink(videoFrameSink, generation: videoFrameSinkGeneration)
        if wasOutputAttached != outputAttached {
            CameraDiagnostics.shared.record("video_data_output_attachment_changed", fields: [
                "mode": currentSettings.mode.rawValue,
                "attached": String(outputAttached),
                "consumer": String(hasVideoDataConsumer)
            ])
        }
    }

    private func requiresVideoDataOutput(for settings: ShotGuideCaptureSettings) -> Bool {
        videoFrameSink != nil || timeLapseRecorder != nil || usesSharedHighRateMovieData(for: settings)
            || ((settings.singleCameraMode == .video || settings.mode == .cinematic) && settings.horizonLockMode.isEnabled)
            || (settings.mode.isPhotoMode && settings.horizonLockMode.isEnabled)
    }

    func usesSharedHighRateMovieData(for settings: ShotGuideCaptureSettings) -> Bool {
        // VIDNR1018A: video modes keep their native ISP recording path (wide camera,
        // MovieFileOutput, no re-encode); the depth monitor must not change recording quality.
        // LAT6025: the rule lives on the settings now, because the preview policy has to ask
        // the same question and the two answers must not drift apart.
        settings.sharesHighRateMovieData
    }

    func wantsFastIndependentVideoPreview(for settings: ShotGuideCaptureSettings) -> Bool {
        let choice = settings.effectiveVideoStabilizationChoice
        return !usesSharedHighRateMovieData(for: settings) && videoFrameSink != nil
            && settings.singleCameraMode == .video
            && !settings.horizonLockMode.isEnabled && settings.timeLapseIntervalSeconds == 0
            && timeLapseRecorder == nil && (choice == .action || choice == .high)
    }

    func videoDataOutputBindingIsCurrent() -> Bool {
        let consumerRequired = requiresVideoDataOutput(for: currentSettings)
        let outputAttached = session.outputs.contains(where: { $0 === videoDataOutput })
        let delegateMatches: Bool
        let callbackQueueMatches: Bool
        if consumerRequired {
            delegateMatches = (videoDataOutput.sampleBufferDelegate as AnyObject?)
                === videoDataMultiplexer
            let expectedQueue = videoFrameQueue ?? frameQueue
            callbackQueueMatches = videoDataOutput.sampleBufferCallbackQueue === expectedQueue
        } else {
            delegateMatches = videoDataOutput.sampleBufferDelegate == nil
            callbackQueueMatches = videoDataOutput.sampleBufferCallbackQueue == nil
        }
        return VideoFrameBindingPolicy.isCurrent(
            isConfigured: isConfigured,
            consumerRequired: consumerRequired,
            outputAttached: outputAttached,
            delegateMatches: delegateMatches,
            callbackQueueMatches: callbackQueueMatches
        )
    }

    func previewDepthOutputNeedsRefresh() -> Bool {
        // LIDAR1024T: 깊이 출력을 원하는 이유는 두 가지다 — Portrait의 깊이 사진, 그리고
        // 깊이 모니터 토글. 모니터만 켠 상태(사진·영상 모드)를 빼먹으면 비디오 프레임 싱크가
        // 다시 묶일 때 깊이 출력이 복구되지 않는다.
        let wantsDepth = isConfigured
            && currentVideoInput != nil
            && (Self.requestsDepthData(for: currentSettings.mode) || currentSettings.depthMonitorEnabled)
            && videoFrameSink is CameraSensorDriver
        return VideoFrameBindingPolicy.needsDepthRefresh(
            wantsDepth: wantsDepth,
            outputAttached: session.outputs.contains(where: { $0 === depthDataOutput }),
            delegatePresent: depthDataOutput.delegate != nil,
            callbackQueuePresent: depthDataOutput.delegateCallbackQueue != nil
        )
    }

    private func updatePreviewDepthOutput() {
        previewDepthOutputUpdateRequestedCount &+= 1
        guard isConfigured, let device = currentVideoInput?.device else {
            previewDepthOutputUpdateNoOpCount &+= 1
            CameraDiagnostics.shared.record("preview_depth_output_update", fields: [
                "outcome": "no_op",
                "reason": isConfigured ? "video_device_unavailable" : "not_configured",
                "requested_count": String(previewDepthOutputUpdateRequestedCount),
                "applied_count": String(previewDepthOutputUpdateAppliedCount),
                "no_op_count": String(previewDepthOutputUpdateNoOpCount)
            ])
            return
        }
        session.beginConfiguration()
        configurePreviewDepthOutput(for: currentSettings, device: device)
        do {
            try Self.commitCatchingObjCException(session)
        } catch {
            // REVTOP1027 (E10): a rejected commit is not an applied update.
            CameraDiagnostics.shared.record("preview_depth_output_update", fields: [
                "outcome": "commit_failed",
                "mode": currentSettings.mode.rawValue,
                "reason": error.localizedDescription,
                "requested_count": String(previewDepthOutputUpdateRequestedCount)
            ])
            return
        }
        previewDepthOutputUpdateAppliedCount &+= 1
        CameraDiagnostics.shared.record("preview_depth_output_update", fields: [
            "outcome": "applied",
            "mode": currentSettings.mode.rawValue,
            "depth_output_attached": String(
                session.outputs.contains(where: { $0 === depthDataOutput })
            ),
            "requested_count": String(previewDepthOutputUpdateRequestedCount),
            "applied_count": String(previewDepthOutputUpdateAppliedCount),
            "no_op_count": String(previewDepthOutputUpdateNoOpCount)
        ])
    }

    /// LIDAR1024T: the same facts on both outcomes so a field report can be compared against a
    /// healthy start. Without them "has no depth sensor" cannot be told apart from "the format
    /// that is active right now has no depth formats".
    private func previewDepthFacts(
        device: AVCaptureDevice,
        requestedFrameRate: Double
    ) -> [String: String] {
        let dims = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        return [
            "device_type": device.deviceType.rawValue,
            "device_name": device.localizedName,
            "active_format": "\(dims.width)×\(dims.height)",
            "depth_formats": String(device.activeFormat.supportedDepthDataFormats.count),
            "active_depth_format": device.activeDepthDataFormat.map {
                let d = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
                return "\(d.width)×\(d.height)"
            } ?? "none",
            "requested_fps": String(Int(requestedFrameRate)),
            "session_running": String(session.isRunning),
            "video_frame_sink": String(videoFrameSink != nil),
            "orientation_driver": String(previewOrientationDriver != nil)
        ]
    }

    private func configurePreviewDepthOutput(
        for settings: ShotGuideCaptureSettings,
        device: AVCaptureDevice
    ) {
        // DPTMON1018A: the depth monitor reads through the orientation driver when the
        // preview is native-only (no video frame sink), in every single-camera mode.
        let driver = (videoFrameSink as? CameraSensorDriver) ?? previewOrientationDriver
        let wantsDepth = (Self.requestsDepthData(for: settings.mode) || settings.depthMonitorEnabled)
            && driver != nil && !(session is AVCaptureMultiCamSession)
        let requestedFrameRate = settings.mode.requiresVideoRecording
            ? (configuredCaptureFrameRate > 0 ? configuredCaptureFrameRate : settings.frameRate)
            : 0
        guard wantsDepth,
              let driver,
              let depthFormat = preferredPreviewDepthFormat(
                for: device.activeFormat,
                requestedFrameRate: requestedFrameRate
              ) else {
            depthDataOutput.setDelegate(nil, callbackQueue: nil)
            if session.outputs.contains(where: { $0 === depthDataOutput }) {
                session.removeOutput(depthDataOutput)
            }
            let dims = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
            let reason: String
            if session is AVCaptureMultiCamSession { reason = "No depth in multi-camera sessions" }
            else if driver == nil { reason = "No depth consumer" }

            else if device.activeFormat.supportedDepthDataFormats.isEmpty {
                // LIDAR1024T: "has no depth sensor" was wrong whenever the device *does* have a
                // depth-capable format but the one currently applied does not. Say which it is —
                // the two need different fixes (change device vs. change format).
                let hasDepthCapableFormat = device.formats.contains {
                    !$0.supportedDepthDataFormats.isEmpty
                }
                reason = hasDepthCapableFormat
                    ? "No depth in the \(dims.width)×\(dims.height) format"
                    : "\(device.localizedName) has no depth sensor"
            } else { reason = "No depth at \(Int(requestedFrameRate)) fps for \(dims.width)×\(dims.height)" }
            if wantsDepth {
                var fields = previewDepthFacts(device: device, requestedFrameRate: requestedFrameRate)
                fields["mode"] = settings.mode.rawValue
                fields["fallback"] = "vision_person_segmentation"
                fields["reason"] = reason
                CameraDiagnostics.shared.record("preview_depth_output_unavailable", fields: fields)
            }
            (driver ?? previewOrientationDriver)?.depthMonitor.publishUnavailable(wantsDepth ? reason : nil)
            return
        }

        do {
            try device.lockForConfiguration()
            device.activeDepthDataFormat = depthFormat
            device.unlockForConfiguration()
        } catch {
            CameraDiagnostics.shared.record(
                error: error,
                event: "preview_depth_format_configuration_failed"
            )
            depthDataOutput.setDelegate(nil, callbackQueue: nil)
            if session.outputs.contains(where: { $0 === depthDataOutput }) {
                session.removeOutput(depthDataOutput)
            }
            return
        }

        let attached = session.outputs.contains(where: { $0 === depthDataOutput })
        guard attached || session.canAddOutput(depthDataOutput) else {
            depthDataOutput.setDelegate(nil, callbackQueue: nil)
            CameraDiagnostics.shared.record("preview_depth_output_unavailable", fields: [
                "mode": settings.mode.rawValue,
                "fallback": "session_cannot_add_depth_output"
            ])
            return
        }
        if !attached { session.addOutput(depthDataOutput) }
        depthDataOutput.alwaysDiscardsLateDepthData = true
        depthDataOutput.isFilteringEnabled = true
        depthDataOutput.setDelegate(driver, callbackQueue: depthFrameQueue)
        configureDepthDataConnection(
            mirrorFrontCamera: settings.mirrorFrontCamera && settings.position == .front
        )

        let dimensions = CMVideoFormatDescriptionGetDimensions(depthFormat.formatDescription)
        let configuredDims = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        driver.depthMonitor.publishConfigured(format: "\(configuredDims.width)×\(configuredDims.height)")
        var configuredFields = previewDepthFacts(device: device, requestedFrameRate: requestedFrameRate)
        configuredFields["connection_enabled"] = String(depthDataOutput.connection(with: .depthData)?.isEnabled ?? false)
        configuredFields["connection_active"] = String(depthDataOutput.connection(with: .depthData)?.isActive ?? false)
        configuredFields["mode"] = settings.mode.rawValue
        configuredFields["width"] = String(dimensions.width)
        configuredFields["height"] = String(dimensions.height)
        CameraDiagnostics.shared.record("preview_depth_output_configured", fields: configuredFields.merging([
            "movie_output_attached": String(session.outputs.contains { $0 === movieOutput }),
            "video_data_attached": String(session.outputs.contains { $0 === videoDataOutput }),
            "delegate_is_orientation_driver": String((depthDataOutput.delegate as AnyObject?) === previewOrientationDriver),
            // SPEED11130: an invalid CMTime reads as NaN, and Int(NaN) traps.
            "min_frame_duration_ms": { let s = CMTimeGetSeconds(device.activeDepthDataMinFrameDuration); return s.isFinite ? String(Int(s * 1000)) : "invalid" }(),
            "pixel_format": String(CMFormatDescriptionGetMediaSubType(depthFormat.formatDescription)),
            "source": "avdepthdata"
        ]) { _, new in new })
    }

    private func preferredPreviewDepthFormat(
        for videoFormat: AVCaptureDevice.Format,
        requestedFrameRate: Double
    ) -> AVCaptureDevice.Format? {
        let nativeFormats = videoFormat.supportedDepthDataFormats
        let formatFacts = nativeFormats.enumerated().map { deviceOrder, format in
            let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return PreviewDepthFormatFacts(
                deviceOrder: deviceOrder,
                width: Int(dimensions.width),
                height: Int(dimensions.height),
                frameRateRanges: format.videoSupportedFrameRateRanges.map {
                    StillModeFrameRateRange(minimum: $0.minFrameRate, maximum: $0.maxFrameRate)
                },
                pixelFormat: CMFormatDescriptionGetMediaSubType(format.formatDescription)
            )
        }
        guard let deviceOrder = StillModeFormatSelectionPolicy.selectPreviewDepthFormatDeviceOrder(
            from: formatFacts,
            requestedFrameRate: requestedFrameRate
        ), nativeFormats.indices.contains(deviceOrder) else { return nil }
        return nativeFormats[deviceOrder]
    }

    func configureDepthDataConnection(mirrorFrontCamera: Bool) {
        guard let connection = depthDataOutput.connection(with: .depthData) else { return }
        let rotationAngle = CGFloat(
            sensorOrientationSnapshot.map { previewRotationAngle(for: $0) }
                ?? Double(videoRotationAngle)
        )
        VideoCaptureConnectionRuntime.apply(
            rotationAngle: rotationAngle,
            mirrored: mirrorFrontCamera,
            stabilization: nil,
            to: connection
        )
    }

    /// Enables only public photo-pipeline features that the current output,
    /// format, and requested codec can actually support. This is deliberately
    /// configured inside the session transaction because several of these
    /// switches rebuild the photo pipeline and can otherwise interrupt the
    /// live preview.
    func configurePhotoQualityPipeline(for settings: ShotGuideCaptureSettings) {
        // NATRAW1121: a Natural photo is a RAW request, so zero shutter lag, responsive capture and
        // deferred delivery (which can hide Bayer RAW) are off, as they are for RAW.
        let usesProcessedPhoto = settings.photoCodec != .raw && !settings.wantsNaturalPhoto
        let policy = CameraQualityPolicy.decision(requested: .maximum)
        let plan = StillPhotoOutputQualityPlan.resolve(facts: .init(
            usesProcessedPhoto: usesProcessedPhoto,
            effectiveQuality: StillPhotoOutputQualityLevel(rawValue: policy.effective.rawValue) ?? .balanced,
            requestedPhotoPixels: settings.photoResolution.pixelCount,
            // PHOTO24FIRST1128: `-ShotGuideUITestNoZeroShutterLag` compares without it (test builds only).
            supportsZeroShutterLag: photoOutput.isZeroShutterLagSupported
                && !LaunchArguments.has(.uiTestNoZeroShutterLag),
            supportsResponsiveCapture: photoOutput.isResponsiveCaptureSupported,
            supportsDeferredPhotoDelivery: photoOutput.sgAutoDeferredPhotoDeliverySupported
                && !CameraProcessingActivity.comparesWithoutAutoDeferred,
            supportsContentAwareDistortionCorrection: photoOutput.isContentAwareDistortionCorrectionSupported,
            supportsHEVC: photoOutput.availablePhotoCodecTypes.contains(.hevc),
            requiresBakedEffects: bakesPhotoEffects
        ))
        let current = StillPhotoOutputQualityState(
            maxPhotoQualityPrioritization: stillPhotoOutputQualityPrioritization(
                from: photoOutput.maxPhotoQualityPrioritization
            ),
            isZeroShutterLagEnabled: photoOutput.isZeroShutterLagEnabled,
            isResponsiveCaptureEnabled: photoOutput.isResponsiveCaptureEnabled,
            isFastCapturePrioritizationEnabled: photoOutput.isFastCapturePrioritizationEnabled,
            isAutoDeferredPhotoDeliveryEnabled: photoOutput.sgAutoDeferredPhotoDeliveryEnabled,
            isContentAwareDistortionCorrectionEnabled: photoOutput.isContentAwareDistortionCorrectionEnabled
        )
        let changes = plan.changes(from: current)

        if changes.contains(.maxPhotoQualityPrioritization) {
            photoOutput.maxPhotoQualityPrioritization = avPhotoQualityPrioritization(
                from: plan.maxPhotoQualityPrioritization
            )
        }
        if changes.contains(.zeroShutterLag) {
            photoOutput.isZeroShutterLagEnabled = plan.isZeroShutterLagEnabled
        }
        if changes.contains(.responsiveCapture) {
            photoOutput.isResponsiveCaptureEnabled = plan.isResponsiveCaptureEnabled
        }
        // Fast capture prioritization may lower the requested photo quality
        // during rapid captures. Burst explicitly requests `.speed` per
        // photo when that trade-off is intentional.
        if changes.contains(.fastCapturePrioritization) {
            photoOutput.isFastCapturePrioritizationEnabled = plan.isFastCapturePrioritizationEnabled
        }
        if changes.contains(.autoDeferredPhotoDelivery) {
            photoOutput.sgAutoDeferredPhotoDeliveryEnabled = plan.isAutoDeferredPhotoDeliveryEnabled
        }
        if changes.contains(.contentAwareDistortionCorrection) {
            photoOutput.isContentAwareDistortionCorrectionEnabled = plan.isContentAwareDistortionCorrectionEnabled
        }
    }

    func stillPhotoOutputQualityPrioritization(
        from value: AVCapturePhotoOutput.QualityPrioritization
    ) -> StillPhotoOutputQualityPrioritization {
        switch value {
        case .speed: return .speed
        case .balanced: return .balanced
        case .quality: return .quality
        @unknown default: return .quality
        }
    }

    func avPhotoQualityPrioritization(
        from value: StillPhotoOutputQualityPrioritization
    ) -> AVCapturePhotoOutput.QualityPrioritization {
        switch value {
        case .speed: return .speed
        case .balanced: return .balanced
        case .quality: return .quality
        }
    }

    func configureDevice(
        _ device: AVCaptureDevice,
        for settings: ShotGuideCaptureSettings,
        preparesRecording: Bool = false
    ) throws {
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }

        device.videoZoomFactor = clampedHardwareZoomFactor(
            forDisplayFactor: settings.zoomFactor,
            device: device,
            mode: settings.mode
        )

        // NGHTHZ2801: enable automatic low-light (night) boost for every mode, not just
        // timeLapse. The system engages it only in genuinely dark scenes, so this is safe
        // in bright light. Horizon lock keeps the same device, so night mode now stays
        // active with horizon lock on for Video/Photo.
        if device.isLowLightBoostSupported {
            device.automaticallyEnablesLowLightBoostWhenAvailable = true
        }

        if let focusPoint = settings.focusPoint, device.isFocusPointOfInterestSupported {
            device.focusPointOfInterest = CGPoint(
                x: min(max(focusPoint.x, 0), 1),
                y: min(max(focusPoint.y, 0), 1)
            )
        }
        if let exposurePoint = settings.exposurePoint, device.isExposurePointOfInterestSupported {
            device.exposurePointOfInterest = CGPoint(
                x: min(max(exposurePoint.x, 0), 1),
                y: min(max(exposurePoint.y, 0), 1)
            )
        }

        // BLUR27001: keep automatic ISO while bounding motion blur. Preserve
        // each format's baseline and restore it when this policy no longer applies.
        let sharpnessPriority = settings.singleCameraMode == .video && settings.horizonLockMode.isEnabled
            && settings.exposureControlMode == .automatic && !settings.focusExposureLocked
        if !sharpnessPriority {
            horizonLowLightTask?.cancel()
            horizonLowLightTask = nil
            horizonLowLightRelaxed = false
        }
        if let baseline = horizonExposureBaselines[device.uniqueID], baseline.format === device.activeFormat {
            if !sharpnessPriority {
                device.activeMaxExposureDuration = baseline.duration
                horizonExposureBaselines.removeValue(forKey: device.uniqueID)
            }
        } else {
            horizonExposureBaselines.removeValue(forKey: device.uniqueID)
        }
        if sharpnessPriority {
            if horizonExposureBaselines[device.uniqueID] == nil {
                horizonExposureBaselines[device.uniqueID] = (device.activeFormat, device.activeMaxExposureDuration)
            }
            let frameDuration = CMTimeGetSeconds(device.activeVideoMinFrameDuration)
            let requested = min(1.0 / 240, frameDuration.isFinite && frameDuration > 0 ? frameDuration / 2 : 1.0 / 240)
            let duration = min(max(requested, CMTimeGetSeconds(device.activeFormat.minExposureDuration)),
                               CMTimeGetSeconds(device.activeFormat.maxExposureDuration))
            // RELREVIEW1122: clamped on the CMTime (EXPCLAMP1121); the rounded seconds could pass the format's maximum.
            device.activeMaxExposureDuration = CameraCaptureService.exposureDuration(seconds: duration, in: device.activeFormat)
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                await self?.recordHorizonExposureReadback(deviceID: device.uniqueID, limit: duration)
            }
            // NGHTHZ2801: in dark scenes the 1/240 cap starves exposure; relax it to the
            // frame duration while ISO is saturated and restore it once light returns.
            horizonLowLightRelaxed = false
            horizonLowLightTask?.cancel()
            horizonLowLightTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(500))
                    await self?.adaptHorizonLowLightExposure(deviceID: device.uniqueID, sharpLimit: duration)
                }
            }
            CameraDiagnostics.shared.record("horizon_sharpness_exposure_limit", fields: [
                "requested_seconds": String(requested), "applied_limit_seconds": String(duration),
                "actual_seconds": String(CMTimeGetSeconds(device.exposureDuration)),
                "iso": String(device.iso), "device": device.uniqueID
            ])
        }

        // NIGHTAUTO1027: Horizon Lock's sharpness ceiling owns the limit while it applies.
        applyNightExposureCeiling(
            device,
            eligible: nightSceneState.isNight && Self.nightAdjustmentsAllowed(settings),
            sharpnessPriority: sharpnessPriority
        )
        startNightSceneMonitorIfNeeded()

        if settings.mode != .cinematic {
            // PORTRA1003: documented face-driven AF/AE, applied under the
            // existing device lock before setting focus/exposure mode.
            let portrait = settings.mode == .portrait
            let facePriority = settings.portraitEffects.facePriorityEnabled
            let previousFaceFocus = device.isFaceDrivenAutoFocusEnabled
            let previousFaceExposure = device.isFaceDrivenAutoExposureEnabled
            if device.isFocusModeSupported(.continuousAutoFocus) || device.isFocusModeSupported(.autoFocus) {
                device.automaticallyAdjustsFaceDrivenAutoFocusEnabled = !portrait
                if portrait {
                    device.isFaceDrivenAutoFocusEnabled = facePriority
                        && settings.focusControlMode == .automatic && !settings.focusExposureLocked
                }
            }
            if device.isExposureModeSupported(.continuousAutoExposure) || device.isExposureModeSupported(.autoExpose) {
                device.automaticallyAdjustsFaceDrivenAutoExposureEnabled = !portrait
                if portrait {
                    device.isFaceDrivenAutoExposureEnabled = facePriority
                        && settings.exposureControlMode == .automatic && !settings.focusExposureLocked
                }
            }
            if portrait || previousFaceFocus != device.isFaceDrivenAutoFocusEnabled
                || previousFaceExposure != device.isFaceDrivenAutoExposureEnabled {
                CameraDiagnostics.shared.record("portrait_face_priority_applied", fields: [
                    "mode": settings.mode.rawValue, "requested": String(portrait && facePriority),
                    "face_focus": String(device.isFaceDrivenAutoFocusEnabled),
                    "face_exposure": String(device.isFaceDrivenAutoExposureEnabled)
                ])
            }
            // Horizon Lock keeps continuous autofocus (and smooth AF) engaged
            // regardless of the manual/locked focus setting. The frame is being
            // rotated and cropped every frame, and a locked or manual focus
            // drifted out when the device turned; continuous AF with smooth
            // transitions keeps the subject sharp through the rotation.
            if settings.singleCameraMode == .video, settings.horizonPipelineEnabled,
               device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
                if device.isSmoothAutoFocusSupported {
                    device.isSmoothAutoFocusEnabled = true
                }
            } else if settings.focusControlMode == .manual,
               device.isFocusModeSupported(.locked),
               device.isLockingFocusWithCustomLensPositionSupported {
                let position = min(max(settings.manualFocusPosition, 0), 1)
                device.setFocusModeLocked(lensPosition: position) { syncTime in
                    CameraDiagnostics.shared.record("manual_focus_applied", fields: [
                        "lens_position": String(position),
                        "sync_seconds": String(CMTimeGetSeconds(syncTime))
                    ])
                }
            } else if settings.focusExposureLocked,
                      device.isFocusModeSupported(.locked) {
                device.focusMode = .locked
            } else {
                if device.isFocusModeSupported(.continuousAutoFocus) {
                    device.focusMode = .continuousAutoFocus
                }
            }

            if settings.exposureControlMode == .manual,
               device.isExposureModeSupported(.custom) {
                let format = device.activeFormat
                let frameMaximum = settings.mode.requiresVideoRecording && settings.frameRate > 0
                    ? 1.0 / settings.frameRate
                    : CMTimeGetSeconds(format.maxExposureDuration)
                let durationSeconds = min(
                    max(
                        Self.finiteOr(settings.manualExposureDurationSeconds, CMTimeGetSeconds(format.minExposureDuration)),
                        CMTimeGetSeconds(format.minExposureDuration)
                    ),
                    min(CMTimeGetSeconds(format.maxExposureDuration), frameMaximum)
                )
                let duration = Self.exposureDuration(seconds: durationSeconds, in: format)
                let iso = min(max(Self.finiteOr(settings.manualISO, format.minISO), format.minISO), format.maxISO)
                // APRFIN2801: aperture OFF means Auto. The plain duration/ISO call
                // locks the lens aperture at its current value, so pass Auto.
                if #available(iOS 27, *), !settings.softwareApertureEnabled,
                   format.maxLensAperture > format.minLensAperture + 0.01,
                   format.supportsExposureModeCustom(lensAperture: AVCaptureDevice.autoLensAperture, duration: duration, iso: iso) {
                    device.setExposureModeCustom(lensAperture: AVCaptureDevice.autoLensAperture, duration: duration, iso: iso) { syncTime in
                        CameraDiagnostics.shared.record("manual_exposure_applied", fields: [
                            "iso": String(iso),
                            "duration_seconds": String(durationSeconds),
                            "aperture": "auto",
                            "sync_seconds": String(CMTimeGetSeconds(syncTime))
                        ])
                    }
                } else {
                    device.setExposureModeCustom(duration: duration, iso: iso) { syncTime in
                        CameraDiagnostics.shared.record("manual_exposure_applied", fields: [
                            "iso": String(iso),
                            "duration_seconds": String(durationSeconds),
                            "sync_seconds": String(CMTimeGetSeconds(syncTime))
                        ])
                    }
                }
            } else if settings.focusExposureLocked,
                      device.isExposureModeSupported(.locked) {
                device.exposureMode = .locked
            } else {
                if device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposureMode = .continuousAutoExposure
                }
                // NIGHTAUTO1027: the night lift rides on top of the user's own bias.
                let exposureBias = Float(NightScenePolicy.exposureBias(
                    userBias: Double(settings.exposureBias),
                    isNight: nightSceneState.isNight,
                    minimum: Double(device.minExposureTargetBias),
                    maximum: Double(device.maxExposureTargetBias)
                ))
                device.setExposureTargetBias(exposureBias, completionHandler: nil)
            }

            switch settings.whiteBalanceControlMode {
            case .automatic:
                if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                    device.whiteBalanceMode = .continuousAutoWhiteBalance
                }
            case .locked:
                if device.isWhiteBalanceModeSupported(.locked) {
                    device.whiteBalanceMode = .locked
                }
            case .manual:
                // setWhiteBalanceModeLocked(with:) requires the SEPARATE
                // custom-gains capability, not just .locked support. Calling it
                // on a device that only supports plain .locked throws
                // NSInvalidArgumentException (SIGABRT at launch when a saved
                // .manual mode is restored). Guard with the correct check and
                // degrade gracefully.
                if device.isLockingWhiteBalanceWithCustomDeviceGainsSupported {
                    let values = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(
                        temperature: min(max(settings.whiteBalanceTemperature, 2_000), 10_000),
                        tint: min(max(settings.whiteBalanceTint, -150), 150)
                    )
                    let gains = clampedWhiteBalanceGains(
                        device.deviceWhiteBalanceGains(for: values),
                        maximum: device.maxWhiteBalanceGain
                    )
                    device.setWhiteBalanceModeLocked(with: gains) { syncTime in
                        CameraDiagnostics.shared.record("manual_white_balance_applied", fields: [
                            "temperature": String(values.temperature),
                            "tint": String(values.tint),
                            "red_gain": String(gains.redGain),
                            "green_gain": String(gains.greenGain),
                            "blue_gain": String(gains.blueGain),
                            "sync_seconds": String(CMTimeGetSeconds(syncTime))
                        ])
                    }
                } else if device.isWhiteBalanceModeSupported(.locked) {
                    // Custom gains unsupported on this device: fall back to a
                    // plain locked WB instead of crashing.
                    device.whiteBalanceMode = .locked
                    CameraDiagnostics.shared.record("manual_white_balance_unsupported_fallback", fields: [
                        "fallback": "locked"
                    ])
                } else if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                    device.whiteBalanceMode = .continuousAutoWhiteBalance
                    CameraDiagnostics.shared.record("manual_white_balance_unsupported_fallback", fields: [
                        "fallback": "auto"
                    ])
                }
            }

            // APRALL2801: physical variable-aperture control (iPhone 18 Pro Max
            // class). When the active format exposes a real lens aperture and the
            // user has enabled the aperture effect, drive the lens directly via
            // aperture-priority custom exposure — f is locked, duration/ISO are
            // taken from the manual-exposure settings when set, else left on Auto
            // so the system keeps image brightness balanced. When the effect is
            // off (or the hardware is fixed-aperture) the exposure branches above
            // already restored continuous/locked/manual exposure, which unlocks
            // the aperture (automaticallyAdjustsLensAperture) — nothing to undo.
            if #available(iOS 27, *),
               Self.drivesHardwareAperture(settings),
               settings.mode != .spatialVideo, settings.mode != .pano, settings.mode != .cinematic,
               device.isExposureModeSupported(.custom) {
                let format = device.activeFormat
                let minAperture = format.minLensAperture
                let maxAperture = format.maxLensAperture
                if maxAperture > minAperture + 0.01 {
                    // APRFIN2801: continuous f-number across the full lens range.
                    let target = min(max(Self.requestedHardwareAperture(settings), minAperture), maxAperture)
                    let duration: CMTime
                    let iso: Float
                    if settings.exposureControlMode == .manual {
                        let frameMaximum = settings.mode.requiresVideoRecording && settings.frameRate > 0
                            ? 1.0 / settings.frameRate
                            : CMTimeGetSeconds(format.maxExposureDuration)
                        let durationSeconds = min(
                            max(
                                Self.finiteOr(settings.manualExposureDurationSeconds, CMTimeGetSeconds(format.minExposureDuration)),
                                CMTimeGetSeconds(format.minExposureDuration)
                            ),
                            min(CMTimeGetSeconds(format.maxExposureDuration), frameMaximum)
                        )
                        duration = Self.exposureDuration(seconds: durationSeconds, in: format)
                        iso = min(max(Self.finiteOr(settings.manualISO, format.minISO), format.minISO), format.maxISO)
                    } else {
                        duration = AVCaptureDevice.autoExposureDuration
                        iso = AVCaptureDevice.autoISO
                    }
                    if format.supportsExposureModeCustom(lensAperture: target, duration: duration, iso: iso) {
                        device.setExposureModeCustom(lensAperture: target, duration: duration, iso: iso) { syncTime in
                            CameraDiagnostics.shared.record("hardware_aperture_applied", fields: [
                                "mode": settings.mode.rawValue,
                                "requested": String(settings.simulatedAperture),
                                "target": String(target),
                                "applied": String(device.lensAperture),
                                "range": "\(minAperture)-\(maxAperture)",
                                "exposure": settings.exposureControlMode.rawValue,
                                "sync_seconds": String(CMTimeGetSeconds(syncTime))
                            ])
                        }
                    } else {
                        CameraDiagnostics.shared.record("hardware_aperture_unsupported_combo", fields: [
                            "mode": settings.mode.rawValue,
                            "target": String(target),
                            "exposure": settings.exposureControlMode.rawValue
                        ])
                    }
                }
            }
        }

        if device.hasTorch {
            // TORCHMODE1108: the light button shows the flash in photo modes, so a torch value carried
            // over from Video must not leave the LED on behind an "off" icon.
            // TORCHKEEP1108: a saved light is lit once the session is ready, not here: lighting it mid-setup
            // made it blink when the commit dropped it.
            if settings.torchLevel == 0 || !settings.mode.requiresVideoRecording {
                if device.torchMode != .off {
                    CameraDiagnostics.shared.record("torch_call", fields: [
                        "source": "configure_off", "mode": settings.mode.rawValue
                    ])
                }
                device.torchMode = .off
            }
        }

        if settings.mode != .spatialVideo {
            let captureFrameRate = settings.mode.requiresVideoRecording
                ? (configuredCaptureFrameRate > 0 ? configuredCaptureFrameRate : settings.frameRate)
                : 30
            // Horizon Lock preview must run at the full requested rate (e.g.
            // 60 fps). The default preview policy caps at 30 fps for battery,
            // but that made the horizon preview run at half rate and stutter,
            // and it forced 60 fps takes down to 30. Treat Horizon Lock like
            // recording so the cap does not apply.
            let bypassPreviewCap = settings.singleCameraMode == .video && settings.horizonPipelineEnabled
            let requestedFrameRate = VideoModeSelectionPolicy.captureFrameRate(
                forRequestedCaptureFrameRate: captureFrameRate,
                preparesRecording: preparesRecording || bypassPreviewCap,
                mode: settings.singleCameraMode
            )
            let frameRateRanges = if settings.mode == .cinematic,
                                     let range = device.activeFormat.videoFrameRateRangeForCinematicVideo {
                [range]
            } else {
                device.activeFormat.videoSupportedFrameRateRanges
            }
            if let range = frameRateRanges
                .filter({
                    $0.minFrameRate <= requestedFrameRate
                        && $0.maxFrameRate >= requestedFrameRate
                })
                .min(by: { $0.maxFrameRate < $1.maxFrameRate }) {
                let fps = min(max(requestedFrameRate, range.minFrameRate), range.maxFrameRate)
                let timescale = Int32(max(1, Int(fps.rounded())))
                device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: timescale)
                device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: timescale)
                CameraDiagnostics.shared.record("camera_frame_rate_policy_applied", fields: [
                    "mode": settings.mode.rawValue,
                    "phase": preparesRecording ? "recording" : "preview",
                    "requested_fps": String(requestedFrameRate),
                    "applied_fps": String(fps)
                ])
            }
        }

        configureAutomaticMacro(
            for: device,
            prioritizesRequestedPhysicalLens: settings.mode == .cinematic
        )

        if device.activeFormat.isVideoHDRSupported {
            device.automaticallyAdjustsVideoHDREnabled = settings.mode == .portrait
            if settings.mode != .portrait,
               device.isVideoHDREnabled != settings.hdrEnabled {
                device.isVideoHDREnabled = settings.hdrEnabled
            }
        }
        applyColorSpace(to: device, settings: settings)
        CameraDiagnostics.shared.record("camera_device_configuration_readback", fields: CameraDiagnostics.deviceFields(device))
    }

    /// Pin the capture color space so HDR is not just a bit flag: enabling HDR
    /// previously left the device in its default (SDR) color space, so 10-bit
    /// buffers were tagged/encoded as SDR. Select HLG BT.2020 when HDR is active
    /// and the format supports it, otherwise the widest SDR space (P3_D65),
    /// always falling back to sRGB.
    private func applyColorSpace(to device: AVCaptureDevice, settings: ShotGuideCaptureSettings) {
        let supported = device.activeFormat.supportedColorSpaces
        guard !supported.isEmpty else {
            let dimensions = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
            CameraDiagnostics.shared.record("camera_color_space_unavailable", fields: [
                "mode": settings.mode.rawValue,
                "hdr_requested": String(settings.hdrEnabled),
                "active_color_space": String(describing: device.activeColorSpace),
                "format": "\(dimensions.width)x\(dimensions.height)"
            ])
            return
        }
        // HLG does not depend on the switchable sensor EDR mode.
        let wantsHDR = settings.hdrEnabled && settings.mode != .portrait
            && (supported.contains(.HLG_BT2020)
                || (device.activeFormat.isVideoHDRSupported && device.isVideoHDREnabled))
        // LOGFILM1122: `-camera.video.appleLog YES` asks for Apple Log in Video where the active format has it.
        let wantsLog = CameraCaptureColorSpacePolicy.appleLogRequested && settings.mode == .video
        if wantsLog { recordAppleLogInventory(for: device) }
        guard let target = CameraCaptureColorSpacePolicy.preferred(
            supported: supported, hdrEnabled: wantsHDR, appleLog: wantsLog
        ) else {
            let dimensions = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
            CameraDiagnostics.shared.record("camera_color_space_incompatible", fields: [
                "mode": settings.mode.rawValue,
                "hdr_requested": String(settings.hdrEnabled),
                "active_color_space": String(device.activeColorSpace.rawValue),
                "supported_color_spaces": supported.map { String($0.rawValue) }.joined(separator: ","),
                "format": "\(dimensions.width)x\(dimensions.height)",
                "pixel_format": String(CMFormatDescriptionGetMediaSubType(device.activeFormat.formatDescription))
            ])
            return
        }
        if device.activeColorSpace != target {
            device.activeColorSpace = target
        }
        CameraCaptureColorSpacePolicy.activeIsAppleLog = device.activeColorSpace == .appleLog
        CameraDiagnostics.shared.record("camera_color_space_applied", fields: [
            "mode": settings.mode.rawValue,
            "hdr_requested": String(settings.hdrEnabled),
            "hdr_active": String(device.activeColorSpace == .HLG_BT2020),
            "sensor_edr": String(device.isVideoHDREnabled),
            "color_space": String(describing: target),
            "active_color_space": String(device.activeColorSpace.rawValue),
            "supported": supported.map { String(describing: $0) }.joined(separator: ",")
        ])
    }

    /// LOGFILM1122: which of the camera's formats offer Apple Log, once per device, for the capture log.
    private func recordAppleLogInventory(for device: AVCaptureDevice) {
        let formats = device.formats.filter { $0.supportedColorSpaces.contains(.appleLog) }
        let described = formats.prefix(24).map { format -> String in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let code = CMFormatDescriptionGetMediaSubType(format.formatDescription)
            let fourCC = String(bytes: [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }, encoding: .ascii) ?? String(code)
            let fps = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
            return "\(size.width)x\(size.height)/\(fourCC)/\(Int(fps))"
        }
        let active = device.activeFormat
        CameraDiagnostics.shared.record("camera_apple_log_inventory", fields: [
            "device_type": device.deviceType.rawValue,
            "log_formats": String(formats.count),
            "formats": described.joined(separator: ","),
            "active_supports_log": String(active.supportedColorSpaces.contains(.appleLog)),
            "active_pixel_format": String(CMFormatDescriptionGetMediaSubType(active.formatDescription)),
            "active_supported": active.supportedColorSpaces.map { String($0.rawValue) }.joined(separator: ",")
        ])
    }
}

extension CameraCaptureService {
    /// EXPCLAMP1121: `setExposureModeCustom` raises an Objective-C exception (a crash Swift cannot catch)
    /// for a duration outside the format's range. Seconds turned into a `CMTime` can round one nanosecond
    /// past the limit they were clamped to, so the clamp is done again on the `CMTime` itself.
    static func exposureDuration(seconds: Double, in format: AVCaptureDevice.Format) -> CMTime {
        exposureDuration(seconds: seconds, minimum: format.minExposureDuration, maximum: format.maxExposureDuration)
    }

    static func exposureDuration(seconds: Double, minimum: CMTime, maximum: CMTime) -> CMTime {
        guard seconds.isFinite, seconds > 0 else { return minimum }
        let time = CMTime(seconds: seconds, preferredTimescale: 1_000_000_000)
        return CMTimeMinimum(CMTimeMaximum(time, minimum), maximum)
    }

    static func finiteOr<Value: BinaryFloatingPoint>(_ value: Value, _ fallback: Value) -> Value {
        value.isFinite ? value : fallback
    }
}
