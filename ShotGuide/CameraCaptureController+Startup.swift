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
    func startCapture(
        resourcesAlreadyReset: Bool = false,
        transitionOperation: CaptureTransitionOperation? = nil
    ) {
        guard isLifecycleActive else { return }
        guard startupTask == nil, !hasActiveCaptureSession else { return }
        // MDMUIX1001: deterministic UI-only entry on simulator or managed devices.
        if LaunchArguments.has(.uiTestCameraRestricted) {
            updateAccessState(from: CaptureError.cameraRestricted)
            return
        }
        if let transitionOperation {
            guard transitionCoordinator.isCurrent(transitionOperation) else { return }
            lifecycleGeneration = transitionOperation.expectedStartupGeneration
        } else {
            lifecycleGeneration &+= 1
        }
        let generation = lifecycleGeneration
        let captureGeneration = CaptureGeneration(rawValue: UInt64(max(0, generation)))
        if captureEngineV2ClaimsStart(publishCapability: { [weak self] in self?.capability = $0 }) { return }  // ENGV2HOOK01
        CameraLaunchJournal.markActive()
        if !isModeTransitioning { activeCaptureGraph = .none }
        // UXSTA1024K: only the first request of a failure window starts the clock. Retries reuse
        // it, otherwise the "≤6s to the retry button" number would reset every 500ms.
        startAttemptClock.markRequestedUnlessFailing()
        CameraDiagnostics.shared.record("camera_start_requested", fields: [
            "mode": settings.mode.rawValue,
            "position": settings.position.rawValue,
            "operation_id": transitionOperation.map { String($0.id) } ?? "lifecycle",
            "resources_already_reset": String(resourcesAlreadyReset)
        ])
        // UXSTA1024K: the first failure is only known after the readiness grace, which can take
        // seconds. If the session is still not ready shortly after the request, say so — the
        // plan's budget for the first visible state is 1.5s from the user's point of view.
        startStatusWatchdog(generation: generation)
        // UXSTA1024K test hook: fail deterministically so the 6s window can be measured on a
        // real device without trying to steal the camera from another app.
        if forcedStartFailureActive() {
            CameraDiagnostics.shared.record("camera_start_forced_failure", fields: [
                "mode": settings.mode.rawValue
            ])
            startupTask = Task { [weak self] in
                guard let self else { return }
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled, lifecycleGeneration == generation else { return }
                startupTask = nil
                await recoverFromStartFailure(CaptureError.cameraUnavailable, generation: generation)
            }
            return
        }
        let pendingShutdown = shutdownTask
#if targetEnvironment(simulator)
        if LaunchArguments.has(.cameraDemo) {
            startupTask = Task { [weak self] in
                guard let self else { return }
                defer {
                    if lifecycleGeneration == generation {
                        startupTask = nil
                        if transitionOperation != nil { isBusy = false }
                    }
                }
                await captureService.advanceVideoFrameSinkGeneration(to: captureGeneration)
                await pendingShutdown?.value
                // MODLAY1003: keep the old graph alive long enough for UI regression checks.
                let arguments = ProcessInfo.processInfo.arguments
                if transitionOperation != nil,
                   let index = LaunchArguments.index(in: arguments, .uiTestModeTransitionDelay),
                   arguments.indices.contains(index + 1),
                   let seconds = Double(arguments[index + 1]), seconds > 0, seconds <= 12 {
                    try? await Task.sleep(for: .seconds(seconds))
                }
                guard !Task.isCancelled else { return }
                let previewsMultiPhoto = LaunchArguments.has(.uiTestMultiPhotoReliability)
                let videoFormatMenuFixture = LaunchArguments.has(.uiTestVideoFormatMenus)
                let sensorSelectionFixture = LaunchArguments.has(.uiTestSensorSelection)
                var demoCapability = CameraUIOnlyPreview.fixtureCapability
                demoCapability.supportsMultiPhoto = previewsMultiPhoto
                if videoFormatMenuFixture {
                    demoCapability.lenses = demoCapability.lenses.map { lens in
                        guard lens.id == "demo-back" else { return lens }
                        return CameraLens(
                            id: lens.id,
                            position: lens.position,
                            kind: .wide,
                            localizedName: lens.localizedName,
                            minimumZoomFactor: lens.minimumZoomFactor,
                            maximumZoomFactor: lens.maximumZoomFactor,
                            supportsFlash: lens.supportsFlash,
                            supportsTorch: lens.supportsTorch,
                            supportsDepth: lens.supportsDepth,
                            nativeZoomFactor: lens.nativeZoomFactor,
                            isVirtualDevice: false,
                            minimumFocusDistanceMillimeters: lens.minimumFocusDistanceMillimeters
                        )
                    }
                    let videoOptions = demoCapability.formats.flatMap { format in
                        [24.0, 25.0, 30.0, 48.0, 50.0, 60.0, 120.0, 240.0].compactMap { frameRate -> DualCaptureVideoOption? in
                            guard format.minimumFrameRate <= frameRate,
                                  format.maximumFrameRate >= frameRate else { return nil }
                            return DualCaptureVideoOption(
                                resolution: CaptureVideoResolution(width: format.width, height: format.height),
                                frameRate: frameRate,
                                width: format.width,
                                height: format.height
                            )
                        }
                    }
                    availableDualVideoOptions = videoOptions
                    availableDualFrontVideoOptions = videoOptions
                    availableDualBackVideoOptions = videoOptions
                    if !sensorSelectionFixture,
                       dualAspectPreviewConfiguration.lensConfiguration.verticalLensID != "demo-back"
                        || dualAspectPreviewConfiguration.lensConfiguration.horizontalLensID != "demo-back" {
                        dualAspectPreviewConfiguration = DualAspectPreviewConfiguration(
                            lensConfiguration: DualAspectLensConfiguration(
                                verticalLensID: "demo-back",
                                horizontalLensID: "demo-back",
                                sourcePolicy: .sharedSensorCrop
                            )
                        )
                    }
                }
                if sensorSelectionFixture {
                    demoCapability.lenses = demoCapability.lenses.map { lens in
                        guard lens.id == "demo-back", lens.isVirtualDevice else { return lens }
                        return CameraLens(
                            id: lens.id,
                            position: lens.position,
                            kind: .wide,
                            localizedName: lens.localizedName,
                            minimumZoomFactor: lens.minimumZoomFactor,
                            maximumZoomFactor: lens.maximumZoomFactor,
                            supportsFlash: lens.supportsFlash,
                            supportsTorch: lens.supportsTorch,
                            supportsDepth: lens.supportsDepth,
                            nativeZoomFactor: 1,
                            isVirtualDevice: false,
                            minimumFocusDistanceMillimeters: lens.minimumFocusDistanceMillimeters
                        )
                    }
                    demoCapability.lenses += [
                        CameraLens(
                            id: "demo-ultra",
                            position: .back,
                            kind: .ultraWide,
                            localizedName: "Ultra Wide Camera",
                            nativeZoomFactor: 0.5
                        ),
                        CameraLens(
                            id: "demo-telephoto",
                            position: .back,
                            kind: .telephoto,
                            localizedName: "Telephoto Camera",
                            nativeZoomFactor: 3
                        )
                    ]
                    let sensorFormats = demoCapability.formats
                        .filter { $0.deviceID == "demo-back" }
                        .flatMap { format in
                            ["demo-ultra", "demo-telephoto"].map { deviceID in
                                CameraFormat(
                                    id: format.id.replacingOccurrences(of: "demo-back", with: deviceID),
                                    deviceID: deviceID,
                                    position: .back,
                                    width: format.width,
                                    height: format.height,
                                    minimumFrameRate: format.minimumFrameRate,
                                    maximumFrameRate: format.maximumFrameRate,
                                    pixelFormatType: format.pixelFormatType,
                                    supportsHDR: format.supportsHDR,
                                    supportsMultiCam: format.supportsMultiCam,
                                    supportsCinematicVideo: format.supportsCinematicVideo,
                                    supportsSpatialVideo: format.supportsSpatialVideo
                                )
                            }
                        }
                    demoCapability.formats += sensorFormats
                    availableDualBackCameraIDs = ["demo-back", "demo-ultra", "demo-telephoto"]
                    let fixtureLensIDs = Set(demoCapability.lenses.map(\.id))
                    let fixtureConfiguration = dualAspectPreviewConfiguration.lensConfiguration
                    if settings.mode == .dualAspect,
                       fixtureConfiguration.verticalLensID.map(fixtureLensIDs.contains) != true
                        || fixtureConfiguration.horizontalLensID.map(fixtureLensIDs.contains) != true {
                        dualAspectPreviewConfiguration = DualAspectPreviewConfiguration(
                            lensConfiguration: DualAspectLensConfiguration(
                                verticalLensID: "demo-back",
                                horizontalLensID: "demo-ultra",
                                sourcePolicy: .independentSensors
                            )
                        )
                    }
                }
                capability = demoCapability
                if settings.dualFrontLensID == nil {
                    settings.dualFrontLensID = demoCapability.lenses.first(where: { $0.position == .front && !$0.isVirtualDevice })?.id
                }
                if settings.dualBackLensID == nil { settings.dualBackLensID = "demo-back" }
                if !availableModes.contains(settings.mode) { settings.mode = .photo }
                do {
                    let plan = try await prepareCaptureGraph(
                        for: settings,
                        generation: generation
                    )
                    _ = try await captureSessionCoordinator.start(
                        generation: plan.generation
                    ) { _ in true }
                    try await captureSessionCoordinator.publish(CaptureReadiness(
                        generation: plan.generation,
                        mode: plan.settings.mode,
                        camera: .ready,
                        preview: .ready,
                        microphone: .ready
                    ))
                    guard isLifecycleActive, lifecycleGeneration == generation else { return }
                    isModeTransitioning = false
                    accessState = .ready
                    CameraLaunchJournal.markClean()
                    hasActiveCaptureSession = true
                    if previewsMultiPhoto && settings.mode == .multiPhoto
                        && !LaunchArguments.contains(arguments, .uiTestDegradedMultiPhotoPreview) {
                        activeCaptureGraph = .multiPhoto
                    } else if videoFormatMenuFixture && settings.usesMultiCamSession {
                        activeCaptureGraph = .multiCam
                    } else if videoFormatMenuFixture && settings.mode == .dualAspect {
                        activeCaptureGraph = .dualAspect
                    } else {
                        activeCaptureGraph = .single
                    }
                    activeCaptureSignature = plan.signature
                    syncLevelMonitor()
                    if LaunchArguments.has(.uiTestAudioLevelMeters) {
                        audioWaveforms = Self.simulatorAudioLevelMeterSnapshots()
                    }
                } catch {
                    guard isLifecycleActive, lifecycleGeneration == generation else { return }
                    accessState = .unavailable
                    publishError(error)
                }
            }
            return
        }
#endif
        if !hasCompletedInitialCameraCheck { accessState = .checking }
        startupTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if lifecycleGeneration == generation {
                    startupTask = nil
                    if transitionOperation != nil { isBusy = false }
                    scheduleDeferredCameraControlIfReady()
                }
            }
            // MODSW1015A: this cold start resets the old graph below (or it was already
            // reset), so do not spend session commits detaching its outputs first.
            await captureService.advanceVideoFrameSinkGeneration(to: captureGeneration, detachesOutputs: false)
            await pendingShutdown?.value
            guard !Task.isCancelled else { return }
            var initialMicrophonePreparation: Task<MicrophoneReadinessReport, Never>?
            do {
                guard isLifecycleActive, lifecycleGeneration == generation else { return }
                if let transitionOperation,
                   !transitionCoordinator.isCurrent(transitionOperation) {
                    return
                }
                if !hasCompletedInitialCameraCheck {
                    switch await captureService.requestAuthorization() {
                    case .authorized:
                        break
                    case .restricted:
                        throw CaptureError.cameraRestricted
                    case .denied:
                        throw CaptureError.cameraDenied
                    case .checking, .unavailable:
                        throw CaptureError.cameraUnavailable
                    }
                    if settings.mode.requiresVideoRecording,
                       settings.mode != .timeLapse {
                        initialMicrophonePreparation = Task { [captureService] in
                            await captureService.prepareMicrophoneRoutes()
                        }
                    }
                } else if settings.mode.requiresVideoRecording,
                          settings.mode != .timeLapse,
                          microphoneReadiness.overallReadiness != .ready {
                    microphoneReadiness = await captureService.prepareMicrophoneRoutes()
                }
                if !resourcesAlreadyReset {
                    let graphs = Set(
                        [activeCaptureGraph, preparingCaptureGraph]
                            .compactMap { $0 }
                            .filter { $0 != .none }
                    )
                    if !graphs.isEmpty {
                        await resetCaptureResources(
                            graphs: graphs,
                            reason: "startup",
                            preservePresentationGraph: isModeTransitioning
                        )
                    } else {
                        CameraDiagnostics.shared.record("camera_startup_reset_skipped", fields: [
                            "reason": hasCompletedInitialCameraCheck ? "no_active_graph" : "cold_launch"
                        ])
                    }
                }
                try Task.checkCancellation()
                guard isLifecycleActive, lifecycleGeneration == generation else { return }
                if settings.mode == .dualAspect {
                    if capability.formats.isEmpty {
                        capability = try await discoverAuthorizedCapabilities()
                        guard isLifecycleActive, lifecycleGeneration == generation else { return }
                    }
                    ensureDualAspectLensSelection(from: capability)
                }
                if settings.mode == .video, needsInitialVideoDefaults {
                    if capability.formats.isEmpty {
                        capability = try await discoverAuthorizedCapabilities()
                        guard isLifecycleActive, lifecycleGeneration == generation else { return }
                    }
                    if let selection = Self.preferredDefaultVideoFormat(in: capability, hdrEnabled: settings.hdrEnabled, aspect: settings.aspectRatio) {
                        var initialSettings = settings
                        initialSettings.position = .back
                        initialSettings.lensID = selection.lensID
                        initialSettings.zoomFactor = 1
                        // Automatic startup must use the same combination
                        // support as the menu. The sensor's unconstrained
                        // maximum can be invalid for Enhanced Microphone.
                        guard selectMaximumCombinationFormat(&initialSettings) else {
                            throw CaptureError.unsupported("No supported initial video format for this camera combination.")
                        }
                        settings = initialSettings
                        needsInitialVideoDefaults = false
                        persistSettings(settings)
                        CameraDiagnostics.shared.record("video_initial_format_selected", fields: [
                            "resolution": settings.videoResolution.rawValue,
                            "frame_rate": String(settings.frameRate),
                            "stabilization_choice": settings.effectiveVideoStabilizationChoice.rawValue,
                            "lens_kind": "wide",
                            "zoom": "1"
                        ])
                    }
                }
                // FIX26-1028: a launch into any single-camera mode pins the default lens and,
                // outside Video, resolves the automatic format sentinels before the graph starts.
                let videoNeedsFormat = settings.mode == .video && !settings.usesMultiCamSession
                    && (settings.videoResolution.isAutomatic || !(settings.frameRate > 0))
                if Self.pinsDefaultLens(settings),
                   settings.lensID == nil || Self.needsDefaultVideoFormat(settings) || videoNeedsFormat
                    || cinematicLensNeedsReplacement(settings) {
                    if capability.formats.isEmpty {
                        capability = try await discoverAuthorizedCapabilities()
                        guard isLifecycleActive, lifecycleGeneration == generation else { return }
                    }
                    var launchSettings = settings
                    pinDefaultLensIfNeeded(&launchSettings)
                    if Self.needsDefaultVideoFormat(launchSettings) {
                        applyHighestVideoFormat(&launchSettings)
                    } else if videoNeedsFormat {
                        // FIX26-1028 (#6): a front video launch left the sentinels, so the menu read "—".
                        _ = selectMaximumCombinationFormat(&launchSettings)
                    }
                    if launchSettings != settings {
                        settings = launchSettings
                        persistSettings(settings)
                    }
                }
                let requestedMode = settings.mode
                let targetSignature = captureGraphSignature(for: settings)
                preparingCaptureGraph = activeGraph(for: targetSignature)
                applyPreviewFrameDeliveryPolicy(for: settings)
                let singlePreviewFramesRequired = singlePreviewFrameDeliveryRequired(for: settings)
                await captureService.setVideoFrameSink(
                    singlePreviewFramesRequired ? sensorDriver : nil,
                    generation: captureGeneration
                )
                let requestedDualCapture = settings.usesMultiCamSession
                let requestedMultiPhoto = requestedMode == .multiPhoto
                CameraDiagnostics.shared.refreshRuntimeResourceState()
                refreshResourceHealth()
                if requestedDualCapture,
                   !resourceAllows(.multiCameraCapture) {
                    accessState = .unavailable
                    publishError(CaptureError.unsupported(resourceBlockReason(.multiCameraCapture)))
                    return
                }
                let usesDegradedMultiPhotoPreview = requestedMultiPhoto
                    && !resourceAllows(.multiPhotoCapture)
                let lensConfiguration = dualAspectPreviewConfiguration.lensConfiguration
                let requestedIndependentDualAspect = requestedMode == .dualAspect
                    && lensConfiguration.usesIndependentLenses
                let requiresAdvancedGraph = requestedDualCapture
                    || (requestedMultiPhoto && !usesDegradedMultiPhotoPreview)
                    || requestedIndependentDualAspect

                var discovered: CaptureCapability
                var singleStartupPlan: CaptureGraphPlan?
                if requiresAdvancedGraph {
                    discovered = hasCompletedInitialCameraCheck
                        ? capability
                        : try await discoverAuthorizedCapabilities()
                } else {
                    var singleCaptureSettings = settings
                    if usesDegradedMultiPhotoPreview {
                        singleCaptureSettings.mode = .photo
                        singleCaptureSettings.position = .back
                        singleCaptureSettings.lensID = nil
                        singleCaptureSettings.livePhotoEnabled = false
                        preparingCaptureGraph = .single
                    }
                    singleCaptureSettings = self.singleCaptureSettings(for: singleCaptureSettings)
                    let preparedSingleSettings = singleCaptureSettings
                    let service = captureService
                    let plan: CaptureGraphPlan
                    if usesDegradedMultiPhotoPreview {
                        plan = CaptureGraphPlan(
                            generation: CaptureGeneration(rawValue: UInt64(max(0, generation))),
                            signature: captureGraphSignature(for: preparedSingleSettings),
                            settings: settings.contractSettings
                        )
                        try await captureSessionCoordinator.prepare(
                            plan,
                            stop: { await service.reset() }
                        )
                    } else {
                        plan = try await prepareCaptureGraph(
                            for: preparedSingleSettings,
                            generation: generation
                        )
                    }
                    discovered = try await captureSessionCoordinator.start(
                        generation: plan.generation
                    ) { lease in
                        try await service.start(
                            settings: preparedSingleSettings,
                            checkpoint: { try await lease.checkpoint() }
                        )
                    }
                    singleStartupPlan = plan
                    if requestedMode == .dualAspect,
                       !requestedIndependentDualAspect {
                        dualAspectLensSupport = Self.dualAspectSharedLensSupportReport(
                            configuration: dualAspectPreviewConfiguration,
                            capability: discovered,
                            commonEpoch: cameraOrientationState.epoch,
                            physicalOrientation: physicalDeviceOrientation
                        )
                    }
                    if requestedMode != .dualAspect {
                        await reconcileSettingsWithAppliedCapture(using: discovered)
                    }
                }
                sensorRegistryReadbackValue = await captureService.sensorRegistryReadback()
                guard isLifecycleActive, lifecycleGeneration == generation else {
                    CameraDiagnostics.shared.record("camera_stale_startup_discarded", fields: [
                        "stale_generation": String(generation),
                        "current_generation": String(lifecycleGeneration),
                        "target_graph": targetSignature.family.rawValue
                    ])
                    return
                }
                let dualReport = await multiCamService.capabilityReport()
                CameraDiagnostics.shared.recordRuntimeCaptureMetrics(
                    hardwareCost: dualReport.hardwareCost,
                    systemPressureCost: dualReport.systemPressureCost
                )
                refreshResourceHealth()
                availableDualBackCameraIDs = Set(await multiCamService.supportedBackCameraIDs())
                if let selectedLensID = settings.dualFrontLensID,
                   !discovered.lenses.contains(where: { $0.id == selectedLensID && !$0.isVirtualDevice }) {
                    settings.dualFrontLensID = nil
                }
                if settings.dualFrontLensID == nil { settings.dualFrontLensID = dualReport.frontCameraID }
                if let selectedLensID = settings.dualBackLensID,
                   !discovered.lenses.contains(where: { $0.id == selectedLensID && !$0.isVirtualDevice }) {
                    settings.dualBackLensID = nil
                }
                if settings.dualBackLensID == nil {
                    settings.dualBackLensID = dualReport.backCameraID
                }
                persistSettings(settings)
                discovered.supportsDualCapture = dualReport.isSupported
                discovered.supportsCreator = dualReport.isSupported
                // TWOLENS1114: the plan is asked for the lenses this phone has (`capability` is assigned below).
                let availableMultiPhotoPlan = multiPhotoCaptureService.plan(for: multiPhotoRoles(in: discovered))
                discovered.supportsMultiPhoto = availableMultiPhotoPlan.kind != .unavailable
                multiPhotoPlan = availableMultiPhotoPlan
                // MERGEPV1113: `capability` is assigned below, so the lenses come from this discovery.
                multiPhotoPreviewPlan = multiPhotoCaptureService.previewPlan(
                    for: multiPhotoEffectiveRoles(in: discovered).previewRoles
                )
                refreshMultiPhotoSupportedResolutions()
                multiPhotoCalibrationProfile = multiPhotoCaptureService.compositionCalibrationProfile()
                if multiPhotoCalibrationProfile == nil {
                    CameraDiagnostics.shared.record("multi_photo_composition_calibration_unavailable")
                }
                capability = discovered
                if let initialMicrophonePreparation {
                    microphoneReadiness = await initialMicrophonePreparation.value
                }
                ensureDualAspectLensSelection(from: discovered)
                if requestedMultiPhoto {
                    guard discovered.supportsMultiPhoto else {
                        hasActiveCaptureSession = false
                        accessState = .unavailable
                        publishError(CaptureError.unsupported(
                            availableMultiPhotoPlan.reason
                                ?? "The rear camera capture combination cannot be configured on this device."
                        ))
                        return
                    }
                    if usesDegradedMultiPhotoPreview {
                        guard let singleStartupPlan else {
                            throw CaptureSessionCoordinatorError.graphNotPrepared
                        }
                        try await finishStartup(graph: .single, plan: singleStartupPlan)
                        thermalWarningMessage = "Multi-photo capture is paused until your device cools down or memory becomes available. The preview will remain open."
                        CameraDiagnostics.shared.record("multi_photo_degraded_preview_started", fields: [
                            "resource_plan": resourceAllocationPlanReadbackValue,
                            "capture_enabled": "false"
                        ])
                        return
                    }
                    let plan = try await prepareCaptureGraph(
                        for: settings,
                        generation: generation
                    )
                    let service = multiPhotoCaptureService
                    // MERGEPV1113: Merge runs wide + ultra-wide only.
                    let roles = multiPhotoEffectiveRoles.previewRoles
                    let requestedDimensions = multiPhotoRequestedPhotoDimensions
                    let maximumPixelCount = multiPhotoMaximumPhotoPixelCount
                    await applyMultiPhotoResolutionOverrides()
                    service.depthMonitorEnabled = settings.depthMonitorEnabled
                    let preparation = try await captureSessionCoordinator.start(
                        generation: plan.generation
                    ) { _ in
                        try await service.preparePreview(
                            roles: roles,
                            previewCyclingEnabled: true,
                            requestedPhotoDimensions: requestedDimensions,
                            maximumPhotoPixelCount: maximumPixelCount
                        )
                    }
                    multiPhotoPlan = preparation.capturePlan
                    multiPhotoPreviewPlan = preparation.previewPlan
                    multiPhotoPreviewGeneration &+= 1
                    try await finishStartup(graph: .multiPhoto, plan: plan)
                    CameraDiagnostics.shared.record("multi_photo_preview_started", fields: [
                        "plan": preparation.capturePlan.kind.rawValue,
                        "exact_simultaneous": String(preparation.capturePlan.isExactSimultaneous),
                        "exact_all_live": String(preparation.previewPlan.isExactAllLive),
                        "live_roles": preparation.previewPlan.liveRoles.map(\.rawValue).joined(separator: ","),
                        "cached_roles": preparation.previewPlan.cachedRoles.map(\.rawValue).joined(separator: ","),
                        "rotating_roles": preparation.previewPlan.rotatingRoles.map(\.rawValue).joined(separator: ","),
                        "pinned_roles": preparation.previewPlan.pinnedRoles.map(\.rawValue).joined(separator: ","),
                        "preview_policy": preparation.previewPlan.policy.rawValue
                    ])
                    return
                }
                if requestedIndependentDualAspect {
                    let report = await dualAspectLensService.supportReport(
                        verticalLensID: lensConfiguration.verticalLensID,
                        horizontalLensID: lensConfiguration.horizontalLensID,
                        sourcePolicy: lensConfiguration.sourcePolicy
                    )
                    dualAspectLensSupport = report
                    guard report.isSupported else {
                        hasActiveCaptureSession = false
                        accessState = .unavailable
                        publishError(CaptureError.unsupported(report.reason ?? "The selected lens combination cannot be used."))
                        return
                    }
                    let plan = try await prepareCaptureGraph(
                        for: settings,
                        generation: generation
                    )
                    let service = dualAspectLensService
                    let previewConfiguration = dualAspectPreviewConfiguration
                    let rotationAngle = videoRotationAngle
                    let started = try await captureSessionCoordinator.start(
                        generation: plan.generation
                    ) { lease in
                        try await service.start(
                            verticalLensID: lensConfiguration.verticalLensID,
                            horizontalLensID: lensConfiguration.horizontalLensID,
                            verticalResolution: previewConfiguration.verticalResolution,
                            horizontalResolution: previewConfiguration.horizontalResolution,
                            verticalFrameRate: previewConfiguration.verticalFrameRate,
                            horizontalFrameRate: previewConfiguration.horizontalFrameRate,
                            verticalCropCenter: previewConfiguration.verticalCenter.point,
                            horizontalCropCenter: previewConfiguration.appliedHorizontalCenter.point,
                            rotationAngle: rotationAngle,
                            physicalOrientation: self.physicalDeviceOrientation,
                            sourcePolicy: previewConfiguration.lensConfiguration.sourcePolicy,
                            verticalMirror: previewConfiguration.verticalMirror,
                            horizontalMirror: previewConfiguration.horizontalMirror,
                            verticalOrientation: previewConfiguration.verticalOrientation,
                            horizontalOrientation: previewConfiguration.horizontalOrientation,
                            checkpoint: { try await lease.checkpoint() }
                        )
                    }
                    dualAspectLensSupport = started
                    try await finishStartup(graph: .dualAspect, plan: plan)
                    return
                }
                if requestedDualCapture {
                    guard dualReport.isSupported else {
                        var fallback = settings
                        fallback.mode = .video
                        fallback.position = .back
                        fallback.lensID = nil
                        let fallbackSettings = fallback
                        let plan = try await prepareCaptureGraph(
                            for: fallbackSettings,
                            generation: generation
                        )
                        let service = captureService
                        let fallbackCapability = try await captureSessionCoordinator.start(
                            generation: plan.generation
                        ) { lease in
                            try await service.start(
                                settings: fallbackSettings,
                                checkpoint: { try await lease.checkpoint() }
                            )
                        }
                        settings = fallback
                        persistSettings(fallback)
                        capability = fallbackCapability.preservingCoordinatedModeSupport(from: capability)
                        publishError(CaptureError.unsupported(
                            dualReport.reason ?? "The front and back camera combination of this device does not support MultiCam."
                        ))
                        try await finishStartup(graph: .single, plan: plan)
                        return
                    }
                    let plan = try await prepareCaptureGraph(
                        for: settings,
                        generation: generation
                    )
                    let service = multiCamService
                    let configuration = dualVideoConfiguration(for: settings)
                    let frontDeviceID = settings.dualFrontLensID
                    let backDeviceID = settings.dualBackLensID
                    let stabilization = settings.multiCameraStabilizationPreference
                    recordCreatorAudioRoutePrepared(for: settings)
                    _ = try await captureSessionCoordinator.start(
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
                    await reconcileDualVideoConfiguration()
                    try await multiCamService.configureHorizonLock(settings: settings)
                    capability.supportsAutoMacro = await multiCamService.supportsMacroControl()
                    dualPreviewGeneration += 1
                    try await finishStartup(graph: .multiCam, plan: plan)
                    return
                }
                let singleGraph: ActiveCaptureGraph = requestedMode == .dualAspect ? .dualAspect : .single
                guard let singleStartupPlan else {
                    throw CaptureSessionCoordinatorError.graphNotPrepared
                }
                try await finishStartup(graph: singleGraph, plan: singleStartupPlan)
                if !availableModes.contains(settings.mode), !(settings.mode == .portrait && portraitEffectsAvailable) {
                    setMode(.photo)
                }
            } catch {
                if error is CancellationError, !Task.isCancelled,
                   isLifecycleActive, lifecycleGeneration == generation {
                    CameraDiagnostics.shared.record("camera_startup_cancelled_while_current", fields: [
                        "mode": settings.mode.rawValue,
                        "generation": String(generation)
                    ])
                }
                guard !Task.isCancelled, !(error is CancellationError),
                      isLifecycleActive, lifecycleGeneration == generation else { return }
                await recoverFromStartFailure(error, generation: generation)
            }
        }
    }

    private func discoverAuthorizedCapabilities() async throws -> CaptureCapability {
        switch await captureService.requestAuthorization() {
        case .authorized:
            return await captureService.discoverCapabilities()
        case .restricted:
            throw CaptureError.cameraRestricted
        case .denied:
            throw CaptureError.cameraDenied
        case .checking, .unavailable:
            throw CaptureError.cameraUnavailable
        }
    }

    func finishStartup(
        graph: ActiveCaptureGraph,
        plan: CaptureGraphPlan
    ) async throws {
        guard let generation = Int(exactly: plan.generation.rawValue) else {
            throw CancellationError()
        }
        guard isLifecycleActive, lifecycleGeneration == generation, !Task.isCancelled else {
            throw CancellationError()
        }
        let ready: Bool
        switch graph {
        case .single:
            // ICDBG1001A: bind the current consumer before waiting. LUT loading
            // can change frame demand after the initial graph was configured.
            let framesRequired = singlePreviewFrameDeliveryRequired(for: settings)
            applyPreviewFrameDeliveryPolicy(for: settings)
            await captureService.setVideoFrameSink(
                framesRequired ? sensorDriver : nil,
                generation: plan.generation
            )
            try Task.checkCancellation()
            guard isLifecycleActive, lifecycleGeneration == generation else {
                throw CancellationError()
            }
            if framesRequired {
                prepareSensorBufferPool(
                    for: sensorDriver,
                    resolution: capability.activeVideoResolution ?? settings.videoResolution
                )
                ready = await waitForAdvancingFrames(from: [sensorDriver])
            } else {
                // SENSINIT1021: a running session the system interrupted draws black; give it the start grace.
                // UXSTA1024K: a retried attempt may only wait for what is left of the 6s budget.
                ready = await waitForRunningUninterruptedSession(
                    previewSession,
                    timeout: retryReadinessTimeout
                )
            }
        case .multiCam:
            // A rebuilt graph clears pane overrides. Restore them before accepting
            // preview frames, using the same orientation contract as recording.
            await applyVideoRotation(
                for: cameraOrientationState,
                physicalOrientation: appliedPhysicalDeviceOrientation
            )
            try Task.checkCancellation()
            guard isLifecycleActive, lifecycleGeneration == generation else {
                throw CancellationError()
            }
            if multiCamPreviewFrameDeliveryRequired(for: settings) {
                prepareSensorBufferPool(for: dualFrontSensorDriver, resolution: settings.dualFrontVideoResolution)
                prepareSensorBufferPool(for: dualBackSensorDriver, resolution: settings.dualBackVideoResolution)
                ready = await waitForAdvancingFrames(from: [dualFrontSensorDriver, dualBackSensorDriver])
            } else {
                // REVTOP1027 (C6): the multi-camera actor may still be inside startRunning(),
                // which holds the lock `isRunning` takes. Read it off main, bounded.
                ready = await Self.sessionStateSnapshot(dualPreviewSession, timeout: .seconds(2))?.running ?? false
            }
        case .dualAspect:
            let independentMacroSensors = Self.dualAspectReadinessUsesIndependentDrivers(
                configuration: dualAspectPreviewConfiguration.lensConfiguration,
                support: dualAspectLensSupport)
            if independentMacroSensors {
                capability.supportsAutoMacro = try await dualAspectLensService.configureAutomaticMacro()
            }
            let usesIndependentDrivers = Self.dualAspectReadinessUsesIndependentDrivers(
                configuration: dualAspectPreviewConfiguration.lensConfiguration,
                support: dualAspectLensSupport
            )
            let primaryDriver = usesIndependentDrivers
                ? dualAspectLensService.verticalSensorDriver
                : sensorDriver
            let secondaryDriver = usesIndependentDrivers
                ? dualAspectLensService.horizontalSensorDriver
                : nil
            let drivers = secondaryDriver.map { [primaryDriver, $0] } ?? [primaryDriver]
            prepareSensorBufferPool(
                for: primaryDriver,
                resolution: dualAspectPreviewConfiguration.verticalResolution
            )
            if let secondaryDriver {
                prepareSensorBufferPool(
                    for: secondaryDriver,
                    resolution: dualAspectPreviewConfiguration.horizontalResolution
                )
            }
            ready = await waitForAdvancingFrames(from: drivers)
        case .multiPhoto:
            capability.supportsAutoMacro = try await multiPhotoCaptureService.configureAutomaticMacro()
            if let role = multiPhotoPreviewPlan?.liveRoles.first {
                ready = (try? await multiPhotoCaptureService.waitForAdvancingPreviewFrame(
                    for: role,
                    timeout: .seconds(5)
                )) != nil
            } else {
                ready = false
            }
        case .none:
            ready = false
        }
        try Task.checkCancellation()
        guard ready else { throw CaptureError.cameraUnavailable }
        guard isLifecycleActive, lifecycleGeneration == generation, !Task.isCancelled else {
            throw CancellationError()
        }
        let stabilizationStates = graph == .multiCam
            ? await multiCamService.stabilizationReadback() : [:]
        try Task.checkCancellation()
        guard isLifecycleActive, lifecycleGeneration == generation else { throw CancellationError() }
        capability.multiCameraStabilization = stabilizationStates
        let captureGeneration = plan.generation
        let expectedMode = plan.settings.mode
        if settings.mode != expectedMode {
            CameraDiagnostics.shared.record("camera_startup_plan_settings_mismatch", fields: [
                "generation": String(captureGeneration.rawValue),
                "plan_mode": expectedMode.rawValue,
                "current_mode": settings.mode.rawValue,
                "graph": graph.rawValue
            ])
        }
        let readiness = CaptureReadiness(
            generation: captureGeneration,
            mode: expectedMode,
            camera: .ready,
            preview: .ready,
            microphone: microphoneCaptureReadiness(for: settings)
        )
        let prePublicationSnapshot = await captureSessionCoordinator.snapshot()
        CameraDiagnostics.shared.record("camera_readiness_publication_attempt", fields: [
            "graph": graph.rawValue,
            "plan_generation": String(captureGeneration.rawValue),
            "plan_mode": expectedMode.rawValue,
            "readiness_generation": String(readiness.generation.rawValue),
            "readiness_mode": readiness.mode.rawValue,
            "current_mode": settings.mode.rawValue,
            "coordinator_phase": prePublicationSnapshot.phase.rawValue,
            "coordinator_generation": prePublicationSnapshot.plan.map {
                String($0.generation.rawValue)
            } ?? "none",
            "coordinator_mode": prePublicationSnapshot.plan?.settings.mode.rawValue ?? "none",
            "coordinator_family": prePublicationSnapshot.plan?.signature.family.rawValue ?? "none",
            "coordinator_request_id": String(prePublicationSnapshot.latestRequestID)
        ])
        let publishedSnapshot: CaptureSessionSnapshot
        do {
            publishedSnapshot = try await captureSessionCoordinator.publish(readiness)
        } catch {
            let failedSnapshot = await captureSessionCoordinator.snapshot()
            let trace = await captureSessionCoordinator.traceEvents().last
            CameraDiagnostics.shared.record(
                error: error,
                event: "camera_readiness_publication_failed",
                fields: [
                    "graph": graph.rawValue,
                    "plan_generation": String(captureGeneration.rawValue),
                    "plan_mode": expectedMode.rawValue,
                    "readiness_generation": String(readiness.generation.rawValue),
                    "readiness_mode": readiness.mode.rawValue,
                    "current_mode": settings.mode.rawValue,
                    "coordinator_phase": failedSnapshot.phase.rawValue,
                    "coordinator_generation": failedSnapshot.plan.map {
                        String($0.generation.rawValue)
                    } ?? "none",
                    "coordinator_mode": failedSnapshot.plan?.settings.mode.rawValue ?? "none",
                    "coordinator_family": failedSnapshot.plan?.signature.family.rawValue ?? "none",
                    "coordinator_request_id": String(failedSnapshot.latestRequestID),
                    "trace_command": trace?.command.rawValue ?? "none",
                    "trace_generation": trace?.generation.map {
                        String($0.rawValue)
                    } ?? "none",
                    "trace_family": trace?.family?.rawValue ?? "none",
                    "trace_detail": trace?.detail ?? "none"
                ]
            )
            throw error
        }
        let sessionSnapshot = await captureSessionCoordinator.snapshot()
        guard isLifecycleActive,
              lifecycleGeneration == generation,
              !Task.isCancelled,
              let publishedPlan = publishedSnapshot.plan,
              publishedPlan == plan,
              signature(publishedPlan.signature, backs: graph),
              sessionSnapshot.confirmsCurrentReadyPublication(
                publishedSnapshot,
                generation: captureGeneration,
                mode: expectedMode
              ) else {
            throw CancellationError()
        }
        if graph == .single || graph == .dualAspect {
            let previewFramesRequired = singlePreviewFrameDeliveryRequired(for: settings)
            applyPreviewFrameDeliveryPolicy(for: settings)
            await captureService.setVideoFrameSink(
                previewFramesRequired ? sensorDriver : nil,
                generation: captureGeneration
            )
        }
        let committedSnapshot = await captureSessionCoordinator.snapshot()
        guard isLifecycleActive,
              lifecycleGeneration == generation,
              !Task.isCancelled,
              let committedPlan = committedSnapshot.plan,
              committedPlan == plan,
              signature(committedPlan.signature, backs: graph),
              committedSnapshot.confirmsCurrentReadyPublication(
                publishedSnapshot,
                generation: captureGeneration,
                mode: expectedMode
              ) else {
            throw CancellationError()
        }
        if graph == .single {
            // Rebind the preview only after AVCaptureSession configuration has committed.
            singlePreviewGeneration &+= 1
        }
        dualPreviewCaptureGeneration = graph == .multiCam ? captureGeneration : nil
        if graph == .multiCam, !multiCamPreviewAttachAllowed { multiCamPreviewAttachAllowed = true }
        activeCaptureGraph = graph
        hasActiveCaptureSession = true
        pendingMultiCameraRestore = nil
        activeCaptureSignature = committedPlan.signature
        preparingCaptureGraph = nil
        hasCompletedInitialCameraCheck = true
        runtimeRecoveryAttempts = 0
        hasAttemptedSafeModeFallback = false
        lifecycleTasks.startupRetryAttempts = 0
        let completedGraphRecovery = isGraphRecoveryInProgress
        isGraphRecoveryInProgress = false
        isModeTransitioning = false
        if completedGraphRecovery { isBusy = false }
        accessState = .ready
        // UXSTA1024K: a start that succeeded ends the failure window and clears the banner.
        clearStartStatus()
        CameraLaunchJournal.markClean()
        lastError = nil
        syncLevelMonitor()
        updateVideoRotation()
        // TORCHSETTLE1108: probe on iPhone 18: lit here, iOS dropped it 0.16-0.33 s later with no app call, when
        // the preview attached after its 150 ms settle (Multi Photo -> Video blinked and stayed off).
        reassertTorchAfterSessionChange(settleMilliseconds: 700)
        CameraDiagnostics.shared.record("camera_start_ready", fields: [
            "graph": graph.rawValue,
            "generation": String(generation),
            "mode": expectedMode.rawValue,
            "current_mode": settings.mode.rawValue,
            "busy": String(isBusy),
            "selected_lut": selectedLUTIdentifier,
            "single_preview_frames": String(singlePreviewFrameDeliveryRequired(for: settings)),
            "microphone_readiness": microphoneReadiness.readbackValue
        ])
        ProductUsage.firstPreviewReady(mode: expectedMode.rawValue)   // PHG1208A01: once per launch
        recordAudioWaveformWidgetState(reason: "camera_start_ready", force: true)
        scheduleAudioWaveformNoSampleCheck(generation: generation)
        // BOOTSPD001: publish camera readiness before Photos/thumbnail work.
        photoLibrarySync.start()
        Task(priority: .utility) { [captureService] in
            await captureService.resumeAuthorizedPhotoLibraryRecovery()
        }
    }

    private func waitForAdvancingFrames(
        from drivers: [CameraSensorDriver],
        timeout: Duration = .seconds(5)
    ) async -> Bool {
        guard !drivers.isEmpty else { return false }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        let initialProgress = drivers.map { $0.frameProgress() }
        var advancingCounts = Array(repeating: 0, count: drivers.count)
        var lastSequences = initialProgress.map(\.sequence)
        while clock.now < deadline, !Task.isCancelled {
            for index in drivers.indices {
                let progress = drivers[index].frameProgress()
                if progress.sequence < lastSequences[index] {
                    lastSequences[index] = progress.sequence
                    advancingCounts[index] = 0
                    continue
                }
                if progress.sequence > lastSequences[index] {
                    advancingCounts[index] += Int(progress.sequence - lastSequences[index])
                    lastSequences[index] = progress.sequence
                }
            }
            if advancingCounts.allSatisfy({ $0 >= 2 }) { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        if Task.isCancelled { return false }
        CameraDiagnostics.shared.record("camera_first_frame_timeout", fields: [
            "drivers": String(drivers.count),
            "advancing_counts": advancingCounts.map(String.init).joined(separator: ","),
            "initial_sequences": initialProgress.map { String($0.sequence) }.joined(separator: ","),
            "final_sequences": lastSequences.map(String.init).joined(separator: ",")
        ])
        return false
    }

    // SENSINIT1021: native-preview readiness. `isRunning` alone accepts a session that the
    // system interrupted (app not yet active, camera held by another client), which draws black.
    private func waitForRunningUninterruptedSession(
        _ session: AVCaptureSession,
        timeout: Duration = SingleCameraStartReadinessPolicy.interruptionGrace
    ) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        var state = await sessionReadiness(session)
        while state != .running, clock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: SingleCameraStartReadinessPolicy.pollInterval)
            state = await sessionReadiness(session)
        }
        if state == .running { return true }
        if Task.isCancelled { return false }
        CameraDiagnostics.shared.record("camera_native_preview_readiness_timeout", fields: [
            "state": state.rawValue,
            "session_running": String(state == .running),
            "session_interrupted": String(state == .interrupted)
        ])
        return false
    }

    /// HANG1026B: `isRunning` and `isInterrupted` take the session's internal
    /// lock, which the capture actor holds for the whole of `startRunning()`.
    /// Reading them from the main actor froze the UI for the length of a start,
    /// and iOS kills an app whose main thread stops answering for five seconds
    /// (0x8BADF00D on 2026-10-26). Read them on a utility queue instead.
    private func sessionReadiness(
        _ session: AVCaptureSession
    ) async -> SingleCameraSessionStartState {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: SingleCameraStartReadinessPolicy.classify(
                    sessionRunning: session.isRunning,
                    sessionInterrupted: session.isInterrupted
                ))
            }
        }
    }

    /// REVTOP1027: the same off-main read for status text and diagnostics, but bounded. A
    /// wedged `startRunning()` can hold the session lock indefinitely, so this gives up after
    /// `timeout` and returns nil ("unknown") rather than parking its caller behind the start.
    nonisolated private static func sessionStateSnapshot(
        _ session: AVCaptureSession,
        timeout: Duration = .milliseconds(250)
    ) async -> (running: Bool, interrupted: Bool)? {
        await withCheckedContinuation { continuation in
            let resumed = OSAllocatedUnfairLock(initialState: false)
            let finish: @Sendable ((running: Bool, interrupted: Bool)?) -> Void = { value in
                let first = resumed.withLock { done -> Bool in
                    defer { done = true }
                    return !done
                }
                if first { continuation.resume(returning: value) }
            }
            DispatchQueue.global(qos: .utility).async {
                finish((session.isRunning, session.isInterrupted))
            }
            let milliseconds = Int(timeout / .milliseconds(1))
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .milliseconds(milliseconds)) {
                finish(nil)
            }
        }
    }

    /// REVTOP1027: logs a session notification with its running/interrupted state without
    /// reading that state on main. The event is recorded once the bounded read returns.
    static func recordSessionNotification(
        _ event: String,
        fields: [String: String],
        session: AVCaptureSession?
    ) {
        guard let session else {
            CameraDiagnostics.shared.record(event, fields: fields)
            return
        }
        Task.detached(priority: .utility) {
            let state = await sessionStateSnapshot(session)
            CameraDiagnostics.shared.record(
                event,
                fields: fields.merging(sessionStateFields(state)) { $1 }
            )
        }
    }

    nonisolated private static func sessionStateFields(
        _ state: (running: Bool, interrupted: Bool)?
    ) -> [String: String] {
        [
            "session_running": state.map { String($0.running) } ?? "unknown",
            "session_interrupted": state.map { String($0.interrupted) } ?? "unknown"
        ]
    }

    func prepareSensorBufferPool(
        for driver: CameraSensorDriver,
        resolution: CaptureVideoResolution
    ) {
        let preferredBuffers = CameraDiagnostics.shared.resourceAllocationPlan?.preferredBufferedFrames ?? 2
        let maximumBuffers = min(8, max(4, preferredBuffers))
        driver.prepareBufferPool(
            width: resolution.width,
            height: resolution.height,
            pixelFormatType: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            minimumBufferCount: 1,
            maximumBufferCount: maximumBuffers
        )
        sensorBufferPoolReadbackValue = driver.bufferPoolReadbackValue
        CameraDiagnostics.shared.record("sensor_buffer_pool_prepared", fields: [
            "width": String(resolution.width),
            "height": String(resolution.height),
            "minimum_buffers": "1",
            "requested_maximum_buffers": String(maximumBuffers),
            "pool_readback": driver.bufferPoolReadbackValue,
            "driver": driver === sensorDriver ? "single" : "multi_or_dual_aspect"
        ])
    }

    func resetAllCaptureResources(
        reason: String,
        preservePresentationGraph: Bool = false
    ) async {
        await resetCaptureResources(
            graphs: [.single, .multiCam, .dualAspect, .multiPhoto],
            reason: reason,
            preservePresentationGraph: preservePresentationGraph
        )
    }

    func resetCaptureResources(
        graphs: Set<ActiveCaptureGraph>,
        reason: String,
        preservePresentationGraph: Bool
    ) async {
        previewFrameDeliveryControlRevision &+= 1
        appliedPreviewFrameDeliveryPolicy = nil
        if !preservePresentationGraph { activeCaptureGraph = .none }
        hasActiveCaptureSession = false
        sensorDriver.setFrameDeliveryEnabled(false)
        dualFrontSensorDriver.setFrameDeliveryEnabled(false)
        dualBackSensorDriver.setFrameDeliveryEnabled(false)
        levelMonitor.stop()
        // MODSW1015A: the forced coordinator stop below resets the single graph, so
        // detaching its video-data/depth outputs first only adds session commits
        // (≈2.5 s when leaving Portrait). Graphs that survive keep the old detach.
        await captureService.advanceVideoFrameSinkGeneration(
            to: CaptureGeneration(rawValue: UInt64(max(0, lifecycleGeneration))),
            detachesOutputs: !graphs.contains(.single)
        )
        try? await captureSessionCoordinator.stop(force: true)
        sensorDriver.discardBufferedFrames()
        dualFrontSensorDriver.discardBufferedFrames()
        dualBackSensorDriver.discardBufferedFrames()
        multiPhotoThumbnails.removeAll(keepingCapacity: false)
        multiPhotoFocusStates.removeAll(keepingCapacity: false)
        resetMultiPhotoCompositionPreview(
            state: settings.mode == .multiPhoto
                && settings.multiCamProcessingMode == .softwareAndHardware
                ? "waiting_for_three_live_frames"
                : "disabled",
            reason: "capture_resources_reset"
        )
        multiPhotoPreviewPlan = nil
        multiPhotoAppliedResolutions = [:]
        multiPhotoTransitionReadbackValue = "state=idle"
        cinematicSubjectStore.subjects = []
        audioWaveformMeter.reset()
        activeCaptureSignature = nil
        preparingCaptureGraph = nil
        let allGraphs: Set<ActiveCaptureGraph> = [.single, .multiCam, .dualAspect, .multiPhoto]
        let resetEvent = graphs == allGraphs
            ? "camera_all_capture_resources_reset"
            : "camera_capture_resources_reset"
        CameraDiagnostics.shared.record(resetEvent, fields: [
            "reason": reason,
            "generation": String(lifecycleGeneration),
            "graphs": graphs.map(\.rawValue).sorted().joined(separator: ",")
        ])
    }

    /// A mode/format failure must not turn a usable camera into an access
    /// error. Keep the camera surface alive in Photo mode and let the caller
    /// explicitly retry the originally selected mode after a transient device
    /// or interruption change.
    func recoverFromStartFailure(_ error: Error, generation: Int) async {
        switch error {
        case CaptureError.cameraRestricted, CaptureError.cameraDenied:
            isGraphRecoveryInProgress = false
            isModeTransitioning = false
            updateAccessState(from: error)
            return
        default:
            break
        }

        // SENSINIT1021: a start that failed while the session was interrupted (the app was
        // not yet active, or another client held the camera) is retried with the same
        // settings before anything falls back to Photo or shows "No camera is available."
        // UXSTA1024K: the retry window is bounded by CaptureStartRetryPolicy.totalLimit (6s)
        // and the user is told why on the first failure, not after the window closes.
        if case CaptureError.cameraUnavailable = error {
            let sessionState = await Self.sessionStateSnapshot(previewSession)
            guard isLifecycleActive, lifecycleGeneration == generation else { return }
            let reason = Self.startFailureReason(sessionState)
            let now = ContinuousClock.now
            let beganAt: ContinuousClock.Instant
            if let existing = startAttemptClock.failureBeganAt {
                beganAt = existing
            } else {
                beganAt = now
                startAttemptClock.beginFailureWindow(at: now)
                // Published before any sleep so the surface changes inside the 1.5s budget.
                publishStartStatus(.preparing(reason), elapsed: .zero)
            }
            let spent = now - beganAt
            startAttemptClock.recordRetrySpent(spent)

            let attempt = lifecycleTasks.startupRetryAttempts + 1
            if let delay = CaptureStartRetryPolicy.delay(forAttempt: attempt, spent: spent) {
                lifecycleTasks.startupRetryAttempts = attempt
                CameraDiagnostics.shared.record("camera_start_retry_scheduled", fields: [
                    "attempt": String(attempt),
                    "delay_ms": String(Int(delay / .milliseconds(1))),
                    "spent_ms": String(Int(spent / .milliseconds(1))),
                    "remaining_ms": String(Int(CaptureStartRetryPolicy.remaining(spent: spent) / .milliseconds(1))),
                    "mode": settings.mode.rawValue
                ].merging(Self.sessionStateFields(sessionState)) { $1 })
                await resetAllCaptureResources(reason: "startup_retry")
                guard isLifecycleActive, lifecycleGeneration == generation else { return }
                startupTask = nil
                isBusy = false
                isModeTransitioning = false
                isGraphRecoveryInProgress = false
                let retryGeneration = lifecycleGeneration
                lifecycleTasks.cancelStartupRetry()
                lifecycleTasks.startupRetryTask = Task { [weak self] in
                    try? await Task.sleep(for: delay)
                    guard let self, !Task.isCancelled else { return }
                    lifecycleTasks.startupRetryTask = nil
                    // A scene activation may already have restarted the camera; never double-start.
                    guard isLifecycleActive, lifecycleGeneration == retryGeneration,
                          startupTask == nil, !hasActiveCaptureSession else {
                        CameraDiagnostics.shared.record("camera_start_retry_skipped", fields: [
                            "attempt": String(attempt),
                            "lifecycle_active": String(isLifecycleActive),
                            "generation_changed": String(lifecycleGeneration != retryGeneration),
                            "startup_pending": String(startupTask != nil),
                            "session_active": String(hasActiveCaptureSession)
                        ])
                        return
                    }
                    CameraDiagnostics.shared.record("camera_start_retry_started", fields: [
                        "attempt": String(attempt),
                        "mode": settings.mode.rawValue
                    ])
                    startCapture(resourcesAlreadyReset: true)
                }
                return
            }
            CameraDiagnostics.shared.record("camera_start_retry_exhausted", fields: [
                "attempts": String(lifecycleTasks.startupRetryAttempts),
                "spent_ms": String(Int(spent / .milliseconds(1))),
                "limit_ms": String(Int(CaptureStartRetryPolicy.totalLimit / .milliseconds(1))),
                "reason": reason.rawValue,
                "mode": settings.mode.rawValue
            ])
            publishStartStatus(.failed(reason), elapsed: spent)
        }

        if let previous = pendingMultiCameraRestore {
            pendingMultiCameraRestore = nil
            await resetAllCaptureResources(reason: "restore_previous_sensor_configuration")
            guard isLifecycleActive, lifecycleGeneration == generation else { return }
            settings = previous.settings
            dualAspectPreviewConfiguration = previous.aspect
            persistSettings(settings)
            multiCameraConfigurationNotice = "Keeping the previous camera setup. " + error.localizedDescription
            startupTask = nil
            isBusy = false
            isModeTransitioning = false
            startCapture(resourcesAlreadyReset: true)
            return
        }
        if (settings.mode == .video || settings.mode == .cinematic), settings.horizonLockMode.isEnabled {
            invalidateHorizonLockPreflight()
            await resetAllCaptureResources(reason: "horizon_lock_start_failed")
            guard isLifecycleActive, lifecycleGeneration == generation else { return }
            let storedRate = UserDefaults.standard.object(
                forKey: "camera.video.horizonUnlockedFrameRate"
            ) as? Double
            var recovered = Self.settingsAfterHorizonLockFailure(
                settings,
                unlockedFrameRate: storedRate
            )
            if settings.mode == .video, let unlocked = horizonUnlockedVideoFormat {
                recovered.videoResolution = unlocked.resolution
                recovered.frameRate = unlocked.frameRate
                horizonUnlockedVideoFormat = nil
            }
            settings = recovered
            persistSettings(settings)
            publishDiagnosticsStatus(
                "Horizon Lock was disabled: " + error.localizedDescription + " Video is ready."
            )
            CameraDiagnostics.shared.record(error: error, event: "horizon_lock_start_failed_video_preserved")
            startupTask = nil
            isBusy = false
            isModeTransitioning = false
            isGraphRecoveryInProgress = false
            startCapture(resourcesAlreadyReset: true)
            return
        }
        CameraDiagnostics.shared.record(error: error, event: "camera_start_fallback_to_photo")
        let requestedSettings = settings
        var fallback = settings
        fallback.mode = .photo
        fallback.lensID = nil
        fallback.livePhotoEnabled = false
        do {
            // UXSTA1024K test hook: the fallback must fail too, otherwise it succeeds and the
            // `.failed` state (and its retry button) never appears.
            if forcedStartFailureActive() { throw CaptureError.cameraUnavailable }
            await resetAllCaptureResources(reason: "startup_fallback")
            applyPreviewFrameDeliveryPolicy(for: fallback)
            let singlePreviewFramesRequired = singlePreviewFrameDeliveryRequired(for: fallback)
            await captureService.setVideoFrameSink(
                singlePreviewFramesRequired ? sensorDriver : nil,
                generation: CaptureGeneration(rawValue: UInt64(max(0, generation)))
            )
            let fallbackSettings = fallback
            let plan = try await prepareCaptureGraph(
                for: fallbackSettings,
                generation: generation
            )
            let service = captureService
            let discovered = try await captureSessionCoordinator.start(
                generation: plan.generation
            ) { lease in
                try await service.start(
                    settings: fallbackSettings,
                    checkpoint: { try await lease.checkpoint() }
                )
            }
            guard isLifecycleActive, lifecycleGeneration == generation else {
                try? await captureSessionCoordinator.stop(force: true)
                return
            }
            settings = fallback
            persistSettings(fallback)
            capability = discovered.preservingCoordinatedModeSupport(from: capability)
            try await finishStartup(graph: .single, plan: plan)
            lastError = nil
            if requestedSettings.mode != .photo {
                pendingRecoverySettings = requestedSettings
                recoveryModeAvailable = requestedSettings.mode
                publishDiagnosticsStatus(
                    "\(requestedSettings.mode.title) could not be started, so Photo mode was restored. You can try again."
                )
            }
            CameraDiagnostics.shared.record("camera_start_fallback_to_photo_succeeded", fields: [
                "requested_mode": requestedSettings.mode.rawValue,
                "fallback_mode": fallback.mode.rawValue
            ])
        } catch {
            guard isLifecycleActive, lifecycleGeneration == generation else { return }
            isGraphRecoveryInProgress = false
            isModeTransitioning = false
            switch error {
            case CaptureError.cameraRestricted, CaptureError.cameraDenied, CaptureError.cameraUnavailable:
                updateAccessState(from: error)
            default:
                accessState = .unavailable
            }
            // UXSTA1024K: when the full-screen surface already states the reason and offers Retry,
            // a modal alert would repeat the same sentence and block that button. The alert is
            // still used for every other failure, which has no inline surface of its own.
            if case .failed = startStatus {
                let reason = Self.startFailureReason(await Self.sessionStateSnapshot(previewSession))
                CameraDiagnostics.shared.record("camera_start_alert_suppressed", fields: [
                    "reason": reason.rawValue,
                    "mode": settings.mode.rawValue
                ])
            } else {
                publishError(error)
            }
            CameraDiagnostics.shared.record(error: error, event: "camera_start_fallback_to_photo_failed")
        }
    }
}
