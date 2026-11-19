// STRUCT1101 (R7): split from MultiCamCaptureService.swift; bodies unchanged. Night-exposure code stays in the main file.
@preconcurrency import AVFoundation
import CameraCore
import CameraMediaProcessing
import CameraModesKit
import CameraPreviewKit
import CameraHardwareKit
import CoreMedia
import CoreImage
import DeviceHealthKit
import LUTKit
import DualCameraEngine
import MultiCameraModes
import MultiCameraRuntime
import MultiCameraModeRuntime
import MultiCameraRecordingPolicy
import Foundation
import Metal
import SensorEngine
import VideoModes
import VideoModeRuntime
import VideoToolbox

extension MultiCamCaptureService {
    func startRecording(
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        previewFrameDelivery: Bool = true,
        storagePolicy: CaptureOutputStoragePolicy = .processedOnly,
        savePerRouteWAV: Bool = false,
        realtimePiPRequest: RealtimeMultiCameraPiPRecordingRequest? = nil
    ) async throws -> (
        frontVideoURL: URL,
        backVideoURL: URL,
        audioURL: URL?,
        frontHorizonURL: URL?,
        backHorizonURL: URL?
    ) {
        guard configured, session.isRunning else { throw CaptureError.notConfigured }
        guard !isRecording, !isFinishingRecording, pendingGraphTeardownCount == 0,
              recorder == nil else { throw CaptureError.alreadyRecording }
        // RTPIPH1006: the system screen picker can suspend preparation. Hold
        // the existing recording-transition lease so teardown and another
        // start cannot replace this graph while permission is being handled.
        isFinishingRecording = true
        defer {
            isFinishingRecording = false
            let waiters = recordingFinalizationWaiters
            recordingFinalizationWaiters.removeAll(keepingCapacity: false)
            waiters.forEach { $0.resume() }
        }
        if requestedStabilization == .cinematicExtendedEnhanced {
            let states = stabilizationReadback()
            guard states.count == 2, states.values.allSatisfy(\.isApplied) else {
                throw CaptureError.unsupported(
                    "Action stabilization is unavailable for one or both active MultiCam sensors and formats."
                )
            }
        }
        lastAirPodsVideoOrigin = nil
        guard let appliedVideoConfiguration else { throw CaptureError.notConfigured }
        // The data-output connections can already rotate the delivered sample
        // buffers. Match the preview's target-minus-applied contract for the
        // native writers, using the exact connections that feed their delegates.
        guard let frontVideoConnection = frontOutput.connection(with: .video),
              let backVideoConnection = backOutput.connection(with: .video) else {
            throw CaptureError.configurationFailed("The multi-camera video output connection could not be found.")
        }
        let frontTargetOrientation = frontSensorDriver.previewOrientationTargetSnapshot
        let backTargetOrientation = backSensorDriver.previewOrientationTargetSnapshot
        let frontTargetRotation = frontTargetOrientation?.captureRotationDegrees
            ?? frontSensorDriver.orientationResolutionSnapshot?.captureRotationDegrees
            ?? Double(recordingRotationAngle)
        let backTargetRotation = backTargetOrientation?.captureRotationDegrees
            ?? backSensorDriver.orientationResolutionSnapshot?.captureRotationDegrees
            ?? Double(recordingRotationAngle)
        let frontAppliedRotation = Double(frontVideoConnection.videoRotationAngle)
        let backAppliedRotation = Double(backVideoConnection.videoRotationAngle)
        let frontWriterRotation = CameraSourceToDisplayTransform(
            rotationDegrees: (frontTargetRotation - frontAppliedRotation)
                * (frontVideoConnection.isVideoMirrored ? -1 : 1),
            mirrorsHorizontally: false
        ).rotationDegrees
        let backWriterRotation = CameraSourceToDisplayTransform(
            rotationDegrees: (backTargetRotation - backAppliedRotation)
                * (backVideoConnection.isVideoMirrored ? -1 : 1),
            mirrorsHorizontally: false
        ).rotationDegrees
        let takeDirectory = try makeTakeDirectory()
        activeTakeDirectory = takeDirectory
        let frontURL = takeDirectory.appendingPathComponent("front.mov")
        let backURL = takeDirectory.appendingPathComponent("back.mov")
        let audioStoragePlan = DualCaptureAudioStoragePlan.make(
            routeIDs: audioRoutes.map(\.descriptor.routeID),
            assignedRouteIDs: [frontAudioRouteID, backAudioRouteID].compactMap { $0 },
            savePerRouteWAV: savePerRouteWAV
        )
        let routeByID = Dictionary(uniqueKeysWithValues: audioRoutes.map {
            ($0.descriptor.routeID, $0.descriptor)
        })
        let stemURLs = Dictionary(uniqueKeysWithValues: audioStoragePlan.stagingWAVRouteIDs
            .enumerated().map { index, routeID in
                let role = routeByID[routeID]?.role.rawValue ?? "route"
                return (
                    routeID,
                    takeDirectory.appendingPathComponent(
                        "microphone-\(role)-\(String(format: "%02d", index + 1)).wav"
                    )
                )
            })
        let writerCodec: AVVideoCodecType = appliedVideoConfiguration.applied.codec == .h264
            ? .h264
            : .hevc
        let hasAssignedHorizonAudio = frontAudioRouteID != nil || backAudioRouteID != nil
        let recordingConfiguration = appliedVideoConfiguration.captureContract(
            assignedAudioRouteIDs: audioStoragePlan.assignedRouteIDs,
            finalMixRouteIDs: audioStoragePlan.finalMixRouteIDs,
            savesPerRouteWAV: savePerRouteWAV,
            storagePolicy: storagePolicy
        )
        let storageBudget = currentStorageBudget()
        // CRITFL1005: preserve the requested quality for direct and PIP writers.
        // Initial storage throughput is advisory; critical pressure is sampled live.
        let compositionBitratePlan = DualCaptureBitratePlanner.plan(
            frontDimensions: DualCaptureVideoDimensions(
                width: appliedVideoConfiguration.frontWidth,
                height: appliedVideoConfiguration.frontHeight
            ),
            frontFrameRate: appliedVideoConfiguration.applied.frameRate(for: .front),
            backDimensions: DualCaptureVideoDimensions(
                width: appliedVideoConfiguration.backWidth,
                height: appliedVideoConfiguration.backHeight
            ),
            backFrameRate: appliedVideoConfiguration.applied.frameRate(for: .back),
            codec: writerCodec == .hevc ? .hevc : .other,
            bitrateMultiplier: appliedVideoConfiguration.applied.encodingQuality.bitrateMultiplier
        )
        let selectedCompositionBitRate = appliedVideoConfiguration.applied.mainPane == .front
            ? compositionBitratePlan.appliedFrontBitsPerSecond
            : compositionBitratePlan.appliedBackBitsPerSecond
        let recorder = DualCaptureRecordingCoordinator(
            frontURL: frontURL,
            backURL: backURL,
            audioRoutes: audioRoutes.map(\.descriptor),
            frontAudioRouteID: frontAudioRouteID,
            backAudioRouteID: backAudioRouteID,
            stemURLs: stemURLs,
            videoCodec: writerCodec,
            hdrEnabled: appliedVideoConfiguration.applied.hdrEnabled,
            frontFrameRate: appliedVideoConfiguration.applied.frameRate(for: .front),
            backFrameRate: appliedVideoConfiguration.applied.frameRate(for: .back),
            bitrateMultiplier: appliedVideoConfiguration.applied.encodingQuality.bitrateMultiplier,
            videoRotationAngle: recordingRotationAngle,
            frontVideoRotationAngle: CGFloat(frontWriterRotation),
            backVideoRotationAngle: CGFloat(backWriterRotation),
            frontMetadataItems: dualCaptureMetadataItems(
                snapshot: metadataSnapshot,
                cameraFields: publicCameraMetadataFields(for: frontInput?.device),
                role: "front"
            ),
            backMetadataItems: dualCaptureMetadataItems(
                snapshot: metadataSnapshot,
                cameraFields: publicCameraMetadataFields(for: backInput?.device),
                role: "back"
            ),
            diagnosticRecorder: { event, fields in
                CameraDiagnostics.shared.record(event, fields: fields)
            },
            diagnosticErrorRecorder: { error, event, fields in
                CameraDiagnostics.shared.record(error: error, event: event, fields: fields)
            },
            captureErrorFactory: { CaptureError.captureFailed($0) },
            recordingConfiguration: recordingConfiguration,
            storageBudget: storageBudget,
            isCriticalResourcePressure: {
                ProcessInfo.processInfo.thermalState == .critical
                    || CameraDiagnostics.currentMemoryPressure == .critical
            },
            synchronizationClock: session.synchronizationClock
        )
        var horizonOutputs: [DualCaptureCameraSide: HorizonLockRecorder] = [:]
        let outputStates: [DualCaptureCameraSide: MultiCamHorizonOutputState] = [
            .front: MultiCamHorizonOutputState(),
            .back: MultiCamHorizonOutputState()
        ]
        var frontHorizonURL: URL?
        var backHorizonURL: URL?
        if horizonMode.isEnabled {
            do {
                for side in [DualCaptureCameraSide.front, .back] {
                    guard horizonProcessors[side] != nil else {
                        throw CaptureError.configurationFailed("MultiCam Horizon Lock processor for \(side.rawValue)")
                    }
                    let dimensions = side == .front
                        ? (appliedVideoConfiguration.frontWidth, appliedVideoConfiguration.frontHeight)
                        : (appliedVideoConfiguration.backWidth, appliedVideoConfiguration.backHeight)
                    let frameRate = appliedVideoConfiguration.applied.frameRate(for: side)
                    let url = takeDirectory.appendingPathComponent("\(side.rawValue)-horizon.mov")
                    let videoSettings: [String: Any] = [
                        AVVideoCodecKey: writerCodec,
                        AVVideoWidthKey: dimensions.0,
                        AVVideoHeightKey: dimensions.1,
                        AVVideoCompressionPropertiesKey: [
                            AVVideoExpectedSourceFrameRateKey: Int(frameRate.rounded()),
                            AVVideoMaxKeyFrameIntervalKey: max(1, Int(frameRate.rounded()))
                        ]
                    ]
                    let sideFields = publicCameraMetadataFields(
                        for: side == .front ? frontInput?.device : backInput?.device
                    )
                    // MCHZROT1108 (user, iPhone 18: the front Horizon copy saved a quarter turn
                    // anticlockwise, landscape, from a portrait hold): the processor draws the
                    // connection's already-turned buffers, so the copy needs the same residual turn as
                    // the native writer, not the full capture angle. The back connection is unturned,
                    // which hid this.
                    let trackRotation = CGFloat(side == .front ? frontWriterRotation : backWriterRotation)
                    horizonOutputs[side] = try HorizonLockRecorder(
                        outputURL: url,
                        videoSettings: videoSettings,
                        metadata: dualCaptureMetadataItems(
                            snapshot: metadataSnapshot,
                            cameraFields: sideFields,
                            role: side.rawValue
                        )(["horizon_lock": "software_rendered"]),
                        includeAudio: hasAssignedHorizonAudio,
                        trackTransform: CGAffineTransform(rotationAngle: trackRotation * .pi / 180),
                        sourceTimelineOriginProvider: { recorder.commonStartSeconds }
                    )
                    if side == .front { frontHorizonURL = url } else { backHorizonURL = url }
                }
            } catch {
                horizonOutputs.values.forEach { $0.cancel() }
                throw error
            }
        }
        horizonRecorders = horizonOutputs
        self.horizonOutputStates = outputStates
        let realtimeSnapshot = realtimePiPRequest?.state.snapshot(
            atHostTimeSeconds: CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock()))
        )
        var realtimeRecorder: (any RealtimePiPRecordingSink)?
        var realtimeFailure = realtimePiPRequest?.admissionFailure
        #if SHOTGUIDE_RECORDING_ACCEPTANCE
        // REALTIME1116: stand in for a live composite refused at Record (heat, pane mismatch) on any device.
        if realtimeFailure == nil, LaunchArguments.has(.uiTestForceDeferredPiP) { realtimeFailure = "explicit_deferred_pip_test" }
        #endif
        if let realtimePiPRequest, realtimeFailure == nil {
            if horizonMode.isEnabled {
                realtimeFailure = "horizon_processed_frames_not_supported"
            } else if appliedVideoConfiguration.applied.hdrEnabled {
                realtimeFailure = "hdr_realtime_renderer_unsupported"
            } else if ProcessInfo.processInfo.thermalState == .critical {
                realtimeFailure = "thermal_pressure"
            } else if let realtimeSnapshot,
                      realtimeSnapshot.configuration.mode != .pictureInPicture {
                realtimeFailure = "layout_is_not_picture_in_picture"
            } else if let realtimeSnapshot,
                      (realtimeSnapshot.configuration.mainPane == .front) !=
                        (appliedVideoConfiguration.applied.mainPane == .front) {
                realtimeFailure = "preview_and_capture_main_pane_mismatch"
            } else if let realtimeSnapshot,
                      realtimeSnapshot.hasMissingRequiredDashboardMap {
                realtimeFailure = "dashboard_map_snapshot_unavailable"
            } else if case nil = realtimeSnapshot {
                realtimeFailure = "pip_state_unavailable"
            }

            if realtimeFailure == nil, let realtimeSnapshot {
                let mainSide = appliedVideoConfiguration.applied.mainPane
                let selectedAudioRouteID = mainSide == .front
                    ? (frontAudioRouteID ?? backAudioRouteID)
                    : (backAudioRouteID ?? frontAudioRouteID)
                do {
                    #if SHOTGUIDE_RECORDING_ACCEPTANCE
                    if LaunchArguments.has(.uiTestForceScreenPiP) {
                        throw CaptureError.unsupported("explicit_screen_capture_fallback_test")
                    }
                    #endif
                    realtimeRecorder = try RealtimeMultiCameraPiPRecorder(
                        state: realtimePiPRequest.state,
                        outputURL: takeDirectory.appendingPathComponent("pip-live.mov"),
                        mainSide: mainSide,
                        mainAudioRouteID: selectedAudioRouteID,
                        frontSize: CGSize(
                            width: appliedVideoConfiguration.frontWidth,
                            height: appliedVideoConfiguration.frontHeight
                        ),
                        backSize: CGSize(
                            width: appliedVideoConfiguration.backWidth,
                            height: appliedVideoConfiguration.backHeight
                        ),
                        frontRotationDegrees: frontWriterRotation,
                        backRotationDegrees: backWriterRotation,
                        frontFrameRate: appliedVideoConfiguration.applied.frameRate(for: .front),
                        backFrameRate: appliedVideoConfiguration.applied.frameRate(for: .back),
                        codec: writerCodec,
                        bitrate: selectedCompositionBitRate,
                        metadata: dualCaptureMetadataItems(
                            snapshot: metadataSnapshot,
                            cameraFields: publicCameraMetadataFields(
                                for: mainSide == .front ? frontInput?.device : backInput?.device
                            ),
                            role: "pip"
                        )([
                            "outputRole": "pip_live",
                            "pipMainRole": mainSide.rawValue,
                            "pipMask": (realtimeSnapshot.configuration.pipMask ?? .roundedRectangle).rawValue
                        ]),
                        sourceTimelineOriginProvider: { recorder.commonStartSeconds }
                    )
                } catch {
                    let nativeFailure = "writer_admission_failed: \(String(describing: error))"
                    // RECSP1015A: an implicit screen-capture permission/preparation
                    // must not hold the user's camera start. Native source movies
                    // retain the selected PIP/HUD plan for the existing deferred path.
                    var explicitScreenFallbackTest = false
                    #if SHOTGUIDE_RECORDING_ACCEPTANCE
                    explicitScreenFallbackTest = LaunchArguments.has(.uiTestForceScreenPiP)
                    #endif
                    if explicitScreenFallbackTest, let region = realtimePiPRequest.screenCaptureRegion {
                        #if !targetEnvironment(simulator)
                        do {
                            realtimeRecorder = try await PiPScreenCaptureFallback.prepare(
                                outputURL: takeDirectory.appendingPathComponent("pip-screen.mov"),
                                region: region, mainSide: mainSide, mainAudioRouteID: selectedAudioRouteID,
                                outputSize: realtimeCompositionCanvasSize(mainPane: realtimeSnapshot.configuration.mainPane),
                                frameRate: appliedVideoConfiguration.applied.frameRate(for: mainSide),
                                codec: writerCodec, bitrate: selectedCompositionBitRate,
                                metadata: dualCaptureMetadataItems(snapshot: metadataSnapshot,
                                    cameraFields: publicCameraMetadataFields(
                                        for: mainSide == .front ? frontInput?.device : backInput?.device),
                                    role: "pip")(["outputRole": "pip_screen_capture", "pipMainRole": mainSide.rawValue]))
                            realtimeFailure = nil
                            CameraDiagnostics.shared.record("multicam_screen_pip_prepared",
                                fields: ["native_path_failure": nativeFailure])
                        } catch {
                            realtimeFailure = nativeFailure + ";screen_fallback:" + String(describing: error)
                        }
                        #else
                        // ScreenCaptureKit is not part of the iPhoneSimulator SDK.
                        realtimeFailure = nativeFailure + ";screen_fallback:unsupported_on_simulator"
                        #endif
                    } else { realtimeFailure = nativeFailure + ";deferred_composition_from_native_sources" }
                }
            }
        }
        if Task.isCancelled || pendingGraphTeardownCount > 0 || !configured || !session.isRunning {
            realtimeRecorder?.cancel()
            horizonOutputs.values.forEach { $0.cancel() }
            throw CancellationError()
        }
        realtimePiPRecorder = realtimeRecorder
        realtimePiPStartFailure = realtimeFailure
        compositionVideoBitRate = selectedCompositionBitRate
        self.recorder = recorder
        frameTelemetry.reset()
        let generation = horizonGeneration
        // LUTLIVE1101: set before the frame processors are attached, so every leveled frame is graded.
        // Only leveled frames reach the role writers, and the raw originals stay ungraded.
        if let live = horizonLiveLUT, horizonMode.isEnabled {
            horizonProcessors.values.forEach { $0.setLiveLUT(live.item, intensity: live.intensity) }
        }
        let frameProcessorForSide: (DualCaptureCameraSide) -> MultiCameraHorizonFrameProcessor? = { [horizonProcessors, outputStates] side in
            guard let processor = horizonProcessors[side] else { return nil }
            guard let outputState = outputStates[side] else { return nil }
            return { sampleBuffer, callbackSide, callbackGeneration in
                guard callbackSide == side, callbackGeneration == generation else {
                    return .failed("stale_horizon_generation")
                }
                if let failure = outputState.failure {
                    return .failed(failure)
                }
                let previousRenderedCount = processor.renderedFrameCount
                let frame = processor.process(sampleBuffer)
                let didRender = processor.renderedFrameCount > previousRenderedCount
                let readiness = processor.readiness
                let reason = "frame_not_leveled_\(readiness.rawValue)"
                switch MultiCameraHorizonRenderDisposition.resolve(
                    didRender: didRender,
                    motionIsStarting: readiness == .starting
                ) {
                case .corrected:
                    guard let frame else { return .failed("render_result_missing") }
                    return .corrected(frame.sampleBuffer)
                case .pending:
                    return .pending(reason)
                case .failed:
                    return .failed(reason)
                }
            }
        }
        let frameSinkForSide: (DualCaptureCameraSide) -> MultiCameraHorizonFrameSink? = { [horizonOutputs, outputStates] side in
            guard let sink = horizonOutputs[side] else { return nil }
            guard let outputState = outputStates[side] else { return nil }
            return { sampleBuffer, callbackSide, callbackGeneration in
                guard callbackSide == side,
                      callbackGeneration == generation,
                      outputState.failure == nil else { return }
                sink.appendVideo(sampleBuffer)
            }
        }
        let frameStatusHandler: MultiCameraHorizonFrameStatusHandler?
        if horizonMode.isEnabled {
            frameStatusHandler = { [outputStates] side, callbackGeneration, corrected, reason in
                guard callbackGeneration == generation else { return }
                guard !corrected,
                      let reason,
                      reason != "frame_not_leveled_starting",
                      let state = outputStates[side],
                      state.fail(reason) else { return }
                CameraDiagnostics.shared.record("multicam_horizon_processing_failed", fields: [
                    "side": side.rawValue,
                    "generation": String(callbackGeneration),
                    "reason": reason,
                    "original_preserved": "true"
                ])
            }
        } else {
            frameStatusHandler = nil
        }
        // MULTILUT1103: one grader per side, on that side's own worker, so the cameras grade in parallel.
        // The look goes into the composite only; each camera's own file is its original.
        var frameGraders: [DualCaptureCameraSide: LiveLUTFrameGrader] = [:]
        if let live = liveFrameLUT, !horizonMode.isEnabled, realtimeRecorder != nil {
            for side in [DualCaptureCameraSide.front, .back] {
                guard let grader = LiveLUTMetalGrader(item: live.item, intensity: live.intensity,
                                                      sensor: CameraLUTSensorState.shared.current) else {
                    frameGraders.removeAll()
                    break
                }
                frameGraders[side] = LiveLUTFrameGrader(grader: grader)
            }
        }
        liveFrameGraders = frameGraders
        var compositeFrameTransform: MultiCameraCompositeFrameTransform?
        if !frameGraders.isEmpty {
            compositeFrameTransform = { [frameGraders] (sample: CMSampleBuffer, side: DualCaptureCameraSide) -> CMSampleBuffer in
                frameGraders[side]?.grade(sample) ?? sample
            }
        }
        // REVTOP1027: state the handler type so the inner closures are formed `@Sendable`.
        let realtimeVideoSampleHandler: MultiCameraRealtimeVideoSampleHandler? = realtimeRecorder.map {
            sink -> MultiCameraRealtimeVideoSampleHandler in
            { sampleBuffer, side in sink.enqueueVideo(sampleBuffer, side: side) }
        }
        let realtimeAudioSampleHandler: MultiCameraRealtimeAudioSampleHandler? = realtimeRecorder.map {
            sink -> MultiCameraRealtimeAudioSampleHandler in
            { sampleBuffer, routeID in sink.enqueueAudio(sampleBuffer, routeID: routeID) }
        }
        let frontDelegate = MultiCameraSampleBufferDelegate(
            side: .front,
            recorder: recorder,
            frameTelemetry: frameTelemetry,
            previewFrameSink: previewFrameDelivery ? frontSensorDriver : nil,
            horizonFrameProcessor: frameProcessorForSide(.front),
            horizonFrameSink: frameSinkForSide(.front),
            horizonFrameStatusHandler: frameStatusHandler,
            compositeFrameTransform: compositeFrameTransform,
            realtimeVideoSampleHandler: realtimeVideoSampleHandler,
            horizonGeneration: generation,
            recordDiagnostic: { event, fields in
                CameraDiagnostics.shared.record(event, fields: fields)
            }
        )
        let backDelegate = MultiCameraSampleBufferDelegate(
            side: .back,
            recorder: recorder,
            frameTelemetry: frameTelemetry,
            previewFrameSink: previewFrameDelivery ? backSensorDriver : nil,
            horizonFrameProcessor: frameProcessorForSide(.back),
            horizonFrameSink: frameSinkForSide(.back),
            horizonFrameStatusHandler: frameStatusHandler,
            compositeFrameTransform: compositeFrameTransform,
            realtimeVideoSampleHandler: realtimeVideoSampleHandler,
            horizonGeneration: generation,
            recordDiagnostic: { event, fields in
                CameraDiagnostics.shared.record(event, fields: fields)
            }
        )
        let waveformGeneration = audioWaveformMeter?.currentGeneration() ?? 0
        let assignedFrontAudioRouteID = frontAudioRouteID
        let assignedBackAudioRouteID = backAudioRouteID
        let audioDelegates = audioRoutes.map { route -> MultiCameraSampleBufferDelegate in
            let routeID = route.descriptor.routeID
            let horizonAudioHandler: MultiCameraHorizonAudioSampleHandler?
            if horizonMode.isEnabled {
                // REVTOP1027: capture the finished recorder map by value, not the `var`.
                horizonAudioHandler = { [horizonOutputs] sampleBuffer, callbackRouteID in
                    guard callbackRouteID == routeID else { return }
                    if assignedFrontAudioRouteID == callbackRouteID {
                        horizonOutputs[.front]?.appendAudio(sampleBuffer, routeID: callbackRouteID)
                    }
                    if assignedBackAudioRouteID == callbackRouteID {
                        horizonOutputs[.back]?.appendAudio(sampleBuffer, routeID: callbackRouteID)
                    }
                }
            } else {
                horizonAudioHandler = nil
            }
            return MultiCameraSampleBufferDelegate(
                side: nil,
                audioRouteID: route.descriptor.routeID,
                recorder: recorder,
                horizonAudioSampleHandler: horizonAudioHandler,
                realtimeAudioSampleHandler: realtimeAudioSampleHandler,
                waveformSampleHandler: audioWaveformMeter.map {
                    makeWaveformSampleHandler(for: $0)
                },
                waveformRouteID: waveformRouteID(for: route.descriptor),
                waveformLabel: waveformLabel(for: route.descriptor),
                waveformIsShared: waveformIsShared(route.descriptor),
                waveformGeneration: waveformGeneration,
                recordDiagnostic: { event, fields in
                    CameraDiagnostics.shared.record(event, fields: fields)
                }
            )
        }
        delegates = [frontDelegate, backDelegate].map { $0 as NSObject }
            + audioDelegates.map { $0 as NSObject }
        // Build every take delegate before swapping any output. Old video
        // callbacks are stopped, then each output is switched exactly once;
        // draining the queues below closes the old generation before start
        // returns and before these delegates can feed a later take.
        frontVideoDelegate?.stopAcceptingVideoCallbacks()
        backVideoDelegate?.stopAcceptingVideoCallbacks()
        frontOutput.alwaysDiscardsLateVideoFrames = false
        backOutput.alwaysDiscardsLateVideoFrames = false
        for (route, delegate) in zip(audioRoutes, audioDelegates) {
            route.output.setSampleBufferDelegate(delegate, queue: route.queue)
        }
        frontOutput.setSampleBufferDelegate(frontDelegate, queue: frontQueue)
        backOutput.setSampleBufferDelegate(backDelegate, queue: backQueue)
        audioRoutes.forEach { $0.queue.sync {} }
        frontQueue.sync {}
        backQueue.sync {}
        frontVideoDelegate = frontDelegate
        backVideoDelegate = backDelegate
        isRecording = true
        for (side, target, applied, residual, connection) in [
            ("front", frontTargetRotation, frontAppliedRotation, frontWriterRotation, frontVideoConnection),
            ("back", backTargetRotation, backAppliedRotation, backWriterRotation, backVideoConnection)
        ] {
            CameraDiagnostics.shared.record("multicam_writer_rotation_resolved", fields: [
                "side": side,
                "input_rotation": String(applied),
                "input_mirrored": String(connection.isVideoMirrored),
                "target_rotation": String(target),
                "writer_residual_rotation": String(residual),
                "orientation_epoch": String(orientationEpoch)
            ])
        }
        let startedFields: [String: String] = [
            "audio_enabled": String(!audioRoutes.isEmpty),
            "front_audio_route": frontAudioRouteID ?? "none",
            "back_audio_route": backAudioRouteID ?? "none",
            "unused_audio_routes": audioStoragePlan.unusedRouteIDs.joined(separator: ","),
            "final_mix_routes": audioStoragePlan.finalMixRouteIDs.joined(separator: ","),
            "wav_export_routes": audioStoragePlan.exportedWAVRouteIDs.joined(separator: ","),
            "front_camera_id": frontInput?.device.uniqueID ?? "none",
            "back_camera_id": backInput?.device.uniqueID ?? "none",
            "front_resolution": appliedVideoConfiguration.applied.resolution(for: .front).rawValue,
            "front_frame_rate": String(appliedVideoConfiguration.applied.frameRate(for: .front)),
            "back_resolution": appliedVideoConfiguration.applied.resolution(for: .back).rawValue,
            "back_frame_rate": String(appliedVideoConfiguration.applied.frameRate(for: .back)),
            "codec": appliedVideoConfiguration.applied.codec.rawValue,
            "output_storage_policy": storagePolicy.rawValue,
            "recording_contract": "DualRecordingConfiguration",
            "horizon_lock_mode": horizonMode.rawValue,
            "horizon_generation": String(generation),
            "video_sink": realtimeRecorder == nil ? "direct_append" : "direct_append_plus_realtime_pip",
            "realtime_pip_requested": String(realtimePiPRequest != nil),
            "realtime_pip_started": String(realtimeRecorder != nil),
            "realtime_pip_start_failure": realtimeFailure ?? "none",
            "composition_video_bitrate": String(selectedCompositionBitRate),
            "composition_video_bitrate_requested": String(
                appliedVideoConfiguration.applied.mainPane == .front
                    ? compositionBitratePlan.requestedFrontBitsPerSecond
                    : compositionBitratePlan.requestedBackBitsPerSecond
            ),
            "composition_video_bitrate_constrained": String(compositionBitratePlan.wasConstrained),
            "preview_frame_delivery": String(previewFrameDelivery),
            "rotation_angle": String(describing: recordingRotationAngle)
        ]
        CameraDiagnostics.shared.record("multicam_recording_started", fields: startedFields)
        let exportedAudioURL = savePerRouteWAV
            ? stemURLs.values.sorted { $0.lastPathComponent < $1.lastPathComponent }.first
            : nil
        return (frontURL, backURL, exportedAudioURL, frontHorizonURL, backHorizonURL)
    }

    /// AUDIT1113 (A4): the take is saved; the status pill names what is shorter or un-aligned in it.
    nonisolated static func noticePartialSides(
        _ partial: [DualCaptureCameraSide: String],
        alignmentSkipped: [String: String]
    ) {
        if !partial.isEmpty {
            CameraDiagnostics.shared.record("multicam_take_saved_with_partial_side", fields: [
                "audit": "AUDIT1113",
                "partial_sides": partial.keys.map(\.rawValue).sorted().joined(separator: ","),
                "reasons": partial.sorted { $0.key.rawValue < $1.key.rawValue }.map(\.value).joined(separator: " | ")
            ])
            CameraUserNotice.post("Video saved. One of the two videos ends early.")
        }
        if !alignmentSkipped.isEmpty {
            CameraDiagnostics.shared.record("multicam_take_saved_unaligned_movie", fields: [
                "audit": "AUDIT1113",
                "sides": alignmentSkipped.keys.sorted().joined(separator: ","),
                "reasons": alignmentSkipped.sorted { $0.key < $1.key }.map(\.value).joined(separator: " | ")
            ])
        }
    }

    func setExternalAudioSessionManaged(_ managed: Bool) {
        session.usesApplicationAudioSession = true
        session.automaticallyConfiguresApplicationAudioSession = !managed
    }

    // MCPREV1006: actual capture callback progress; preview-layer KVO alone
    // does not prove that fresh video frames keep arriving during recording.
    func recordingPreviewCadenceReadback() -> [String: String] {
        var fields = frameTelemetry.callbackCadenceReadback()
        for (side, delegate) in [("front", frontVideoDelegate), ("back", backVideoDelegate)] {
            for (key, value) in delegate?.videoProcessingReadback() ?? [:] { fields[side + "_" + key] = value }
        }
        return fields
    }

    // RTPIPH1006: the same source raster/residual rotation used by the writer.
    func realtimeCompositionCanvasSize(mainPane: MultiCamPreviewPane) -> CGSize {
        guard let applied = appliedVideoConfiguration else { return CGSize(width: 9, height: 16) }
        let size = mainPane == .front
            ? CGSize(width: applied.frontWidth, height: applied.frontHeight)
            : CGSize(width: applied.backWidth, height: applied.backHeight)
        let driver = mainPane == .front ? frontSensorDriver : backSensorDriver
        let connection = (mainPane == .front ? frontOutput : backOutput).connection(with: .video)
        let target = driver.previewOrientationTargetSnapshot?.captureRotationDegrees
            ?? driver.orientationResolutionSnapshot?.captureRotationDegrees ?? Double(recordingRotationAngle)
        let rotation = CGFloat(target - Double(connection?.videoRotationAngle ?? 0))
        let bounds = CGRect(origin: .zero, size: size).applying(
            CGAffineTransform(rotationAngle: rotation * .pi / 180)).standardized
        return bounds.size
    }

    func recordingAudioHostOrigin() -> Double? { lastAirPodsVideoOrigin }

    #if SHOTGUIDE_RECORDING_ACCEPTANCE
    // WAVFIX1004: begin short-take measurement after the writers establish
    // their capture epoch, rather than the earlier recording UI state.
    func recordingAcceptanceWriterHasStarted() -> Bool {
        isRecording && recorder?.commonStartSeconds != nil
    }
    #endif

    func recordingAudioHostOrigin(sourceSeconds: Double) -> Double? {
        guard sourceSeconds.isFinite, let clock = session.synchronizationClock else { return nil }
        let time = CMSyncConvertTime(CMTime(seconds: sourceSeconds, preferredTimescale: 1_000_000), from: clock, to: CMClockGetHostTimeClock())
        return time.isNumeric && time.seconds.isFinite ? time.seconds : nil
    }

    func stopRecording(validateReadback: Bool = false) async throws -> DualCaptureTake {
        guard isRecording, let recorder else { throw CaptureError.notRecording }
        isRecording = false
        isFinishingRecording = true
        defer {
            isFinishingRecording = false
            let waiters = recordingFinalizationWaiters
            recordingFinalizationWaiters.removeAll(keepingCapacity: false)
            waiters.forEach { $0.resume() }
        }
        var stabilizationTailTimedOut = false
        if let clock = session.synchronizationClock {
            let sourceStop = CMClockGetTime(clock)
            recorder.requestCaptureStop(at: sourceStop)
            let began = ProcessInfo.processInfo.systemUptime
            var critical = false
            // REVIEW1111: an interrupted or stopped session delivers no frame past the stop time.
            while !recorder.captureStopBoundaryReached, session.isRunning, !session.isInterrupted,
                  ProcessInfo.processInfo.systemUptime - began < 6 {
                critical = ProcessInfo.processInfo.thermalState == .critical
                    || CameraDiagnostics.currentMemoryPressure == .critical
                if critical { break }
                // Finalizing a user-requested stop must also drain after task
                // cancellation without turning a cancelled sleep into a spin.
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .milliseconds(20)) {
                        continuation.resume()
                    }
                }
            }
            stabilizationTailTimedOut = !recorder.captureStopBoundaryReached && !critical
            CameraDiagnostics.shared.record("multicam_stabilization_tail_drained", fields: [
                "source_stop_seconds": String(sourceStop.seconds),
                "boundary_reached": String(recorder.captureStopBoundaryReached),
                "drain_seconds": String(ProcessInfo.processInfo.systemUptime - began),
                "critical": String(critical)
            ])
        }
        let realtimeRecorder = self.realtimePiPRecorder
        let realtimeWasRequested = realtimeRecorder != nil || realtimePiPStartFailure != nil
        let realtimeStartFailure = realtimePiPStartFailure
        let compositionBitRate = compositionVideoBitRate
        frontVideoDelegate?.stopAcceptingVideoCallbacks()
        backVideoDelegate?.stopAcceptingVideoCallbacks()
        frontOutput.setSampleBufferDelegate(frontSensorDriver, queue: frontQueue)
        backOutput.setSampleBufferDelegate(backSensorDriver, queue: backQueue)
        frontOutput.alwaysDiscardsLateVideoFrames = true
        backOutput.alwaysDiscardsLateVideoFrames = true
        audioRoutes.forEach { $0.output.setSampleBufferDelegate(nil, queue: nil) }
        frontQueue.sync {}
        backQueue.sync {}
        audioRoutes.forEach { $0.queue.sync {} }
        // MCPREV1006: no camera callback remains, but admitted owned frames
        // may still be encoding. Close recorder admission only after both FIFOs.
        await frontVideoDelegate?.drainVideoProcessing()
        await backVideoDelegate?.drainVideoProcessing()
        CameraDiagnostics.shared.record("multicam_recording_owned_queue_drained",
                                        fields: recordingPreviewCadenceReadback())
        recorder.stopAcceptingSamples()
        defer {
            self.recorder = nil
            self.realtimePiPRecorder = nil
            self.realtimePiPStartFailure = nil
            self.compositionVideoBitRate = nil
            installAudioWaveformDelegates()
        }
        let frameTotals = frameTelemetry.totals()
        var stagingAudioFilesByRouteID = recorder.stagingAudioFilesByRouteID()
        var manifest: DualCaptureSyncManifest
        do {
            let finished = try await recorder.finish()
            manifest = finished.syncManifest
            // REVMC1116 (#6): a WAV stem that failed during the take or at finish has no file to hand on.
            stagingAudioFilesByRouteID = recorder.stagingAudioFilesByRouteID()
            // AUDIT1113 (A4): a side that failed during the take ends early; both movies are kept.
            Self.noticePartialSides(finished.partialSideReasons, alignmentSkipped: finished.alignmentSkippedReasons)
            // AUDIT1113 (A4, review A7): both movies are finished at this point. A failed WAV-stem
            // alignment keeps the take with its raw (longer) stems instead of discarding it.
            do {
                let alignment = try await MultiCamCaptureAudioAlignment.align(
                    manifest: manifest, stagingFiles: stagingAudioFilesByRouteID)
                manifest = alignment.manifest
                stagingAudioFilesByRouteID = alignment.stagingFiles
            } catch {
                CameraDiagnostics.shared.record(error: error, event: "multicam_take_kept_unaligned", fields: [
                    "audit": "AUDIT1113", "movies_kept": "true", "raw_stems_kept": "true"
                ])
            }
            lastAirPodsVideoOrigin = recordingAudioHostOrigin(sourceSeconds: manifest.commonStartSeconds)
        } catch {
            realtimeRecorder?.cancel()
            horizonRecorders.values.forEach { $0.cancel() }
            horizonRecorders.removeAll()
            horizonOutputStates.removeAll()
            horizonProcessors.values.forEach { $0.setLiveLUT(nil, intensity: 0) }   // LUTLIVE1101
            horizonLiveLUT = nil
            installHorizonPreviewDelegatesIfNeeded()
            if let sideMissing = error as? DualCaptureSideMissingError {
                await Self.queueKeptSide(of: sideMissing)
            } else if let takeDirectory = activeTakeDirectory,
                      FileManager.default.fileExists(atPath: takeDirectory.path) {
                // PAIDQA1120: a failed Stop can leave playable fragments. Unmarked, the storage panel's
                // normal clean removed them an hour later; marked, they stay until the next launch adopts them.
                DeferredCaptureProcessing.markPreservedAfterFailure(files: [], directories: [takeDirectory])
                CameraDiagnostics.shared.record("multicam_take_preserved_after_stop_failed", fields: [
                    "audit": "PAIDQA1120"
                ])
            }
            throw error
        }
        finishedHorizonURLs.removeAll()
        horizonOutputErrors.removeAll()
        var finishedHorizonOrigins: [DualCaptureCameraSide: Double] = [:]
        for (side, horizonRecorder) in horizonRecorders {
            if let failure = horizonOutputStates[side]?.failure {
                horizonRecorder.cancel()
                horizonOutputErrors[side.rawValue] = failure
                continue
            }
            do {
                let finishedURL = try await horizonRecorder.finish()
                if let origin = horizonRecorder.readback.videoTimelineOriginSeconds,
                   origin.isFinite {
                    finishedHorizonURLs[side] = finishedURL
                    finishedHorizonOrigins[side] = origin
                } else {
                    horizonOutputErrors[side.rawValue] =
                        "Horizon Lock output is missing its source timeline origin."
                    finishedHorizonURLs[side] = nil
                    try? FileManager.default.removeItem(at: finishedURL)
                }
            } catch {
                horizonRecorder.cancel()
                horizonOutputErrors[side.rawValue] = error.localizedDescription
                CameraDiagnostics.shared.record(error: error, event: "multicam_horizon_output_failed", fields: [
                    "side": side.rawValue,
                    "generation": String(horizonGeneration),
                    "original_preserved": "true"
                ])
            }
        }
        let liveLUTCounts = horizonLiveLUT == nil ? [] : horizonProcessors.values.map(\.liveLUTCounts)
        let horizonLUTBakedLive = !liveLUTCounts.isEmpty && liveLUTCounts.allSatisfy { $0.graded > 0 }
            && horizonOutputErrors.isEmpty && finishedHorizonURLs.count == 2
        if !liveLUTCounts.isEmpty {
            CameraDiagnostics.shared.record("lut_live_bake_finished", fields: [
                "graded_frames": liveLUTCounts.map { String($0.graded) }.joined(separator: ","),
                "missed_frames": liveLUTCounts.map { String($0.missed) }.joined(separator: ","),
                "baked": String(horizonLUTBakedLive), "multicam": "true"
            ])
        }
        horizonProcessors.values.forEach { $0.setLiveLUT(nil, intensity: 0) }
        horizonLiveLUT = nil
        let frameLUTCounts = liveFrameGraders.values.map(\.counts)
        let framesLUTBakedLive = LiveLUTGradeCoverage.isComplete(frameLUTCounts)
        let framesLUTGradedAny = LiveLUTGradeCoverage.gradedAny(frameLUTCounts)
        if !frameLUTCounts.isEmpty {
            CameraDiagnostics.shared.record("multicam_live_lut_finished", fields: [
                "graded_frames": frameLUTCounts.map { String($0.graded) }.joined(separator: ","),
                "missed_frames": frameLUTCounts.map { String($0.missed) }.joined(separator: ","),
                "baked": String(framesLUTBakedLive)
            ])
        }
        liveFrameGraders.removeAll()
        liveFrameLUT = nil
        horizonRecorders.removeAll()
        horizonOutputStates.removeAll()
        installHorizonPreviewDelegatesIfNeeded()
        let takeDirectory = manifest.frontVideoURL.deletingLastPathComponent()
        manifest.writeSidecar(in: takeDirectory)
        // A composite with ungraded frames in it is no final file: the take composes afterwards from its originals.
        let realtimePiPFinished = await realtimeRecorder?.finish()
        let realtimePiPURL = frameLUTCounts.isEmpty || framesLUTBakedLive ? realtimePiPFinished : nil
        let realtimePiPHostStartSeconds = realtimeRecorder?.hostStartSeconds
        let realtimePiPFailure = realtimeWasRequested && realtimePiPURL == nil
            ? (realtimeRecorder?.failureReason ?? realtimeStartFailure ?? "realtime_pip_incomplete")
            : nil
        var realtimeReadback = realtimeRecorder?.readback ?? [:]
        realtimeReadback.merge([
            "requested": String(realtimeWasRequested),
            "completed": String(realtimePiPURL != nil),
            "failure": realtimePiPFailure ?? "none",
            "originals_preserved": "true"
        ], uniquingKeysWith: { _, new in new })
        CameraDiagnostics.shared.record("multicam_realtime_pip_finished", fields: realtimeReadback)
        let durableTake = DualCaptureTake(
            frontVideoURL: manifest.frontVideoURL,
            backVideoURL: manifest.backVideoURL,
            audioURL: manifest.audioURL,
            audioStemURLs: manifest.audioStems.compactMap(\.fileURL),
            stagingAudioFilesByRouteID: stagingAudioFilesByRouteID,
            manifest: manifest,
            readback: nil,
            frontHorizonVideoURL: finishedHorizonURLs[.front],
            backHorizonVideoURL: finishedHorizonURLs[.back],
            frontHorizonFirstSourceSeconds: finishedHorizonOrigins[.front],
            backHorizonFirstSourceSeconds: finishedHorizonOrigins[.back],
            horizonOutputErrors: horizonOutputErrors,
            realtimePiPVideoURL: realtimePiPURL,
            realtimePiPFailure: realtimePiPFailure,
            realtimePiPHostStartSeconds: realtimePiPHostStartSeconds,
            compositionVideoBitRate: compositionBitRate,
            horizonLUTBakedLive: horizonLUTBakedLive,
            framesLUTBakedLive: framesLUTBakedLive,
            framesLUTGradedAny: framesLUTGradedAny
        )
        if stabilizationTailTimedOut {
            CameraDiagnostics.shared.record("multicam_stabilization_tail_timeout", fields: [
                "originals_preserved": "true", "manifest_written": "true", "timeout_seconds": "6"
            ])
            // REVIEW1111: both movies are finalized. Throwing here left them unqueued (phone call, another app taking
            // the camera), so the take is returned and saved; it ends at the last delivered frame.
        }
        guard validateReadback else {
            CameraDiagnostics.shared.record("multicam_recording_readback_deferred", fields: [
                "delivered_frames": String(frameTotals.delivered),
                "dropped_frames": String(frameTotals.dropped),
                "reason": "durable_save_priority"
            ])
            return durableTake
        }
        do {
            let hasSharedAudio = manifest.audioStems.contains { $0.role == .aggregate }
            let expectsFrontAudio = hasSharedAudio
                || manifest.audioStems.contains { $0.role == .frontCamera }
            let expectsBackAudio = hasSharedAudio
                || manifest.audioStems.contains { $0.role == .backCamera }
            async let frontReadback = Self.validateTrackReadback(
                at: manifest.frontVideoURL,
                side: "front",
                expectsAudio: expectsFrontAudio
            )
            async let backReadback = Self.validateTrackReadback(
                at: manifest.backVideoURL,
                side: "back",
                expectsAudio: expectsBackAudio
            )
            let movieReadbacks = try await (frontReadback, backReadback)
            let expectedStemDuration = max(
                movieReadbacks.0.videoEndSeconds,
                movieReadbacks.1.videoEndSeconds
            )
            var audioStemReadbackCount = 0
            var audioStemSampleCount = 0
            for stem in manifest.audioStems {
                guard let fileURL = stagingAudioFilesByRouteID[stem.routeID]
                    ?? stem.fileURL else { continue }
                let readback = try await MediaTrackReadback.validateAudio(
                    at: fileURL,
                    expectedDurationSeconds: expectedStemDuration,
                    // WAVFIX1004: use the same Front/Rear/Aux name as the meter.
                    label: "\(waveformLabel(for: stem.role, sourcePosition: audioRoutes.first { $0.descriptor.routeID == stem.routeID }?.descriptor.sourcePosition ?? "unspecified")) microphone WAV"
                )
                audioStemReadbackCount += 1
                audioStemSampleCount += readback.sampleCount
                CameraDiagnostics.shared.record("multicam_audio_stem_readback", fields: [
                    "role": stem.role.rawValue,
                    "file_extension": fileURL.pathExtension.lowercased(),
                    "sample_count": String(readback.sampleCount),
                    "first_pts_seconds": String(format: "%.6f", readback.firstPresentationSeconds),
                    "last_pts_seconds": String(format: "%.6f", readback.lastPresentationSeconds),
                    "end_seconds": String(format: "%.6f", readback.maximumEndSeconds),
                    "max_pts_regression_ms": String(
                        format: "%.3f",
                        readback.maximumRegressionSeconds * 1_000
                    )
                ])
            }
            let droppedFrameReasons = frameTotals.droppedReasons
                .sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value)" }
                .joined(separator: ",")
            CameraDiagnostics.shared.record("multicam_frame_telemetry", fields: [
                "delivered_frames": String(frameTotals.delivered),
                "dropped_frames": String(frameTotals.dropped),
                "dropped_frame_reasons": droppedFrameReasons,
                "dropped_frame_rate": String(frameTotals.droppedFrameRate),
                "encoder_back_pressure": String(recorder.backPressureRate()),
                "audio_writer_back_pressure": String(recorder.audioBackPressureRate())
            ])
            let takeReadback = DualCaptureTakeReadback(
                front: movieReadbacks.0,
                back: movieReadbacks.1,
                audioStemCount: audioStemReadbackCount,
                audioStemSampleCount: audioStemSampleCount,
                deliveredFrames: frameTotals.delivered,
                droppedFrames: frameTotals.dropped,
                droppedFrameReasons: frameTotals.droppedReasons,
                encoderBackPressure: recorder.backPressureRate(),
                audioWriterBackPressure: recorder.audioBackPressureRate()
            )
            CameraDiagnostics.shared.record("multicam_recording_readback_complete", fields: [
                "front_encoded_dimensions": "\(takeReadback.front.encodedWidth)x\(takeReadback.front.encodedHeight)",
                "front_nominal_fps": String(takeReadback.front.nominalFrameRate),
                "front_measured_fps": String(format: "%.3f", takeReadback.front.measuredFrameRate),
                "front_duration_seconds": String(format: "%.3f", takeReadback.front.durationSeconds),
                "back_encoded_dimensions": "\(takeReadback.back.encodedWidth)x\(takeReadback.back.encodedHeight)",
                "back_nominal_fps": String(takeReadback.back.nominalFrameRate),
                "back_measured_fps": String(format: "%.3f", takeReadback.back.measuredFrameRate),
                "back_duration_seconds": String(format: "%.3f", takeReadback.back.durationSeconds),
                "front_audio_track_count": String(takeReadback.front.audioTrackCount),
                "back_audio_track_count": String(takeReadback.back.audioTrackCount),
                "audio_stem_count": String(takeReadback.audioStemCount),
                "audio_stem_sample_count": String(takeReadback.audioStemSampleCount),
                "dropped_frames": String(takeReadback.droppedFrames),
                "dropped_frame_reasons": droppedFrameReasons,
                "encoder_back_pressure": String(takeReadback.encoderBackPressure),
                "audio_writer_back_pressure": String(takeReadback.audioWriterBackPressure)
            ])
            return DualCaptureTake(
                frontVideoURL: manifest.frontVideoURL,
                backVideoURL: manifest.backVideoURL,
                audioURL: manifest.audioURL,
                audioStemURLs: manifest.audioStems.compactMap(\.fileURL),
                stagingAudioFilesByRouteID: stagingAudioFilesByRouteID,
                manifest: manifest,
                readback: takeReadback,
                frontHorizonVideoURL: finishedHorizonURLs[.front],
                backHorizonVideoURL: finishedHorizonURLs[.back],
                frontHorizonFirstSourceSeconds: finishedHorizonOrigins[.front],
                backHorizonFirstSourceSeconds: finishedHorizonOrigins[.back],
                horizonOutputErrors: horizonOutputErrors,
                realtimePiPVideoURL: realtimePiPURL,
                realtimePiPFailure: realtimePiPFailure,
                realtimePiPHostStartSeconds: realtimePiPHostStartSeconds,
                compositionVideoBitRate: compositionBitRate,
                horizonLUTBakedLive: horizonLUTBakedLive,
                framesLUTBakedLive: framesLUTBakedLive,
                framesLUTGradedAny: framesLUTGradedAny
            )
        } catch {
            CameraDiagnostics.shared.record("multicam_failed_staging_preserved", fields: [
                "exists_after": String(FileManager.default.fileExists(atPath: takeDirectory.path)),
                "reason": "readback"
            ])
            CameraMediaReadbackAdapter.recordSkewFailure(error)
            throw CameraMediaReadbackAdapter.captureError(error)
        }
    }

    /// REVMC1116 (#1, AUDIT1113 A4): one side has no playable movie; the other was finished normally.
    /// The kept movie goes the way a recovered single movie does (`adoptOrphanedTakesOnce`): one
    /// DeferredCaptureJob with its original published to Photos. If the journal cannot be written,
    /// the folder is marked preserved, so the next launch adopts it and the sweep never ages it out.
    /// The error is still thrown, so Stop reports that one of the two videos was not saved.
    /// Decided 11/16 (REVIEW1116): it reaches Photos even with Save to Photos off, so a half-failed take is never lost.
    private static func queueKeptSide(of sideMissing: DualCaptureSideMissingError) async {
        let kept = sideMissing.keptVideoURL
        let directory = kept.deletingLastPathComponent()
        var fields = [
            "audit": "AUDIT1113", "kept_side": sideMissing.keptSide.rawValue,
            "missing_side": sideMissing.missingSide.rawValue, "reason": sideMissing.reason
        ]
        let job = DeferredCaptureJob(directory: directory, originalVideoURLs: [kept],
                                     storagePolicy: .originalAndProcessed, publishOriginalToPhotos: true)
        do {
            try await DeferredCaptureProcessing.shared.enqueue(job)
            fields["job_id"] = job.id.uuidString
            CameraDiagnostics.shared.record("multicam_kept_side_queued_for_save", fields: fields)
            await CaptureIdleScheduler.schedule()
            return
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "multicam_kept_side_queue_failed", fields: fields)
        }
        await Task.detached(priority: .utility) {
            DeferredCaptureProcessing.markPreservedAfterFailure(files: [kept], directories: [directory])
        }.value
        fields["preserved_for_recovery"] = "true"
        CameraDiagnostics.shared.record("multicam_kept_side_preserved", fields: fields)
    }

    private static func validateTrackReadback(
        at url: URL,
        side: String,
        expectsAudio: Bool
    ) async throws -> DualCaptureTrackReadback {
        do {
            let result = try await RecordingReadbackVerifier.verify(
                at: url,
                label: "\(side) recording",
                expectsAudio: expectsAudio,
                // MCFRZ1015A: endpoint A/V skew alone misses an internal video hole.
                maximumVideoForwardPTSGapSeconds: RecordingReadbackVerifier.multiCamForwardGapLimitSeconds
            )
            let readback = result.timeline
            let geometry = result.geometry
            CameraDiagnostics.shared.record(
                "multicam_recording_track_readback",
                fields: readback.timelineDiagnosticFields.merging([
                    "side": side,
                    "file_extension": url.pathExtension.lowercased(),
                    "encoded_width": String(geometry.encodedWidth),
                    "encoded_height": String(geometry.encodedHeight),
                    "presentation_width": String(geometry.presentationWidth),
                    "presentation_height": String(geometry.presentationHeight),
                    "nominal_fps": String(result.nominalFrameRate),
                    "measured_fps": String(format: "%.3f", result.measuredFrameRate),
                    "estimated_bit_rate": String(result.estimatedDataRate),
                    "file_bytes": String(result.fileBytes),
                    "video_decode": String(result.videoDecode)
                ]) { $1 }
            )
            return DualCaptureTrackReadback(
                encodedWidth: geometry.encodedWidth,
                encodedHeight: geometry.encodedHeight,
                nominalFrameRate: Double(result.nominalFrameRate),
                measuredFrameRate: result.measuredFrameRate,
                durationSeconds: readback.durationSeconds,
                videoSampleCount: readback.video.sampleCount,
                audioSampleCount: readback.audioSampleCount,
                audioTrackCount: readback.audio.count,
                videoEndSeconds: readback.video.maximumEndSeconds,
                videoDecode: result.videoDecode
            )
        } catch {
            var fields = await RecordingReadbackVerifier.failureFields(at: url)
            fields["side"] = side
            fields["file_extension"] = url.pathExtension.lowercased()
            CameraMediaReadbackAdapter.recordSkewFailure(error)
            if let readbackError = error as? MediaTrackReadbackError,
               case .audioVideoSkew(let evidence) = readbackError {
                fields.merge(CameraMediaReadbackAdapter.skewFields(evidence)) { _, new in new }
            }
            CameraDiagnostics.shared.record(
                error: error,
                event: "multicam_recording_track_readback_failed",
                fields: fields
            )
            throw CameraMediaReadbackAdapter.captureError(error)
        }
    }
}
