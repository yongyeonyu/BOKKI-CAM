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
    nonisolated static func shouldPersistCapturePreferences(arguments: [String]) -> Bool {
        !LaunchArguments.contains(arguments, .uiTestNoPreferencePersistence)
            && CameraReliabilitySoakProfile.requested(arguments: arguments) == nil
    }

    nonisolated static func shouldDeferMultiCamAudioOutputs(
        recordingMode: CameraMode,
        wantsPhotoLibrarySave: Bool,
        prioritizesDurableSave: Bool,
        usesPictureInPicture: Bool,
        reliabilitySoakRequested: Bool,
        deliveredAudioRouteCount: Int
    ) -> Bool {
        recordingMode == .dualCapture
            && wantsPhotoLibrarySave
            && !prioritizesDurableSave
            && !usesPictureInPicture
            && !reliabilitySoakRequested
            && deliveredAudioRouteCount > 0
    }

    nonisolated static func isCurrentMultiPhotoProcessing(
        _ identity: MultiPhotoProcessingIdentity,
        activeIdentity: MultiPhotoProcessingIdentity?,
        lifecycleGeneration: Int
    ) -> Bool {
        identity.lifecycleGeneration == lifecycleGeneration
            && activeIdentity == identity
    }

    nonisolated static func shouldRetainAudioWaveforms(
        duringModeTransition: Bool,
        targetMode: CameraMode,
        hasDisplayedWaveforms: Bool
    ) -> Bool {
        duringModeTransition
            && targetMode.requiresVideoRecording
            && targetMode != .timeLapse
            && hasDisplayedWaveforms
    }

    nonisolated static func audioWaveformsMatchVideoCamera(
        _ snapshots: [AudioWaveformSnapshot],
        position: CameraLensPosition
    ) -> Bool {
        let expectedRouteID = position == .front ? "single.front" : "single.back"
        // EXTMIC1104: an external microphone does not belong to a camera side. Dropping its route
        // left the widget on "waiting for signal" while audio was flowing.
        return snapshots.allSatisfy { $0.routeID == expectedRouteID || $0.routeID == "single.aux" }
    }

    nonisolated static func dualAspectReadinessUsesIndependentDrivers(
        configuration: DualAspectLensConfiguration,
        support: DualAspectLensSupportReport
    ) -> Bool {
        configuration.usesIndependentLenses && support.isSupported
    }

    nonisolated static func dualAspectSharedSourceResolution(
        vertical: CaptureVideoResolution,
        horizontal: CaptureVideoResolution
    ) -> CaptureVideoResolution {
        vertical.pixelCount >= horizontal.pixelCount ? vertical : horizontal
    }

    nonisolated static func dualAspectSharedLensSupportReport(
        configuration: DualAspectPreviewConfiguration,
        capability: CaptureCapability,
        commonEpoch: UInt64?,
        physicalOrientation: CameraPhysicalOrientation = .portrait
    ) -> DualAspectLensSupportReport {
        let lensConfiguration = configuration.lensConfiguration
        guard let verticalLensID = lensConfiguration.verticalLensID,
              let horizontalLensID = lensConfiguration.horizontalLensID else {
            return .unavailable("Both the portrait and landscape lenses must be selected.")
        }
        let requestedSourceResolution = sharedDualAspectSourceResolution(
            configuration: configuration, formats: capability.formats,
            physicalOrientation: physicalOrientation
        )
        let appliedResolution = capability.activeVideoResolution
        func outputResolution(_ requested: CaptureVideoResolution, portrait: Bool) -> CaptureVideoResolution? {
            guard let appliedResolution else { return nil }
            let crop = appliedResolution.maximumAspectCrop(portrait: portrait, deviceOrientation: physicalOrientation)
            if requested.isAutomatic { return crop }
            return max(requested.width, requested.height) <= max(crop.width, crop.height)
                && min(requested.width, requested.height) <= min(crop.width, crop.height) ? requested : crop
        }
        let appliedFrameRate = capability.activeVideoFrameRate
        let lensSelectionIsShared = verticalLensID == horizontalLensID
        let activeLensMatchesSelection = lensSelectionIsShared
            && capability.activeVideoDeviceID == verticalLensID
        let formatID = appliedResolution.flatMap { resolution in
            capability.formats.first {
                $0.deviceID == capability.activeVideoDeviceID
                    && $0.width == resolution.width
                    && $0.height == resolution.height
            }?.id
        }
        var fallbackReasons: [String] = []
        if !lensSelectionIsShared {
            fallbackReasons.append(
                "shared source lens selection mismatch: vertical=\(verticalLensID), horizontal=\(horizontalLensID)"
            )
        } else if !activeLensMatchesSelection {
            fallbackReasons.append(
                "shared source lens fallback: requested=\(verticalLensID), applied=\(capability.activeVideoDeviceID ?? "none")"
            )
        }
        if let appliedResolution, !requestedSourceResolution.isAutomatic, appliedResolution != requestedSourceResolution {
            fallbackReasons.append(
                "shared source format fallback: requested=\(requestedSourceResolution.rawValue), applied=\(appliedResolution.rawValue)"
            )
        }
        let requestedFrameRate = max(
            configuration.verticalFrameRate,
            configuration.horizontalFrameRate
        )
        if let appliedFrameRate, requestedFrameRate > 0,
           abs(appliedFrameRate - requestedFrameRate) > 0.01 {
            fallbackReasons.append(
                "shared source FPS fallback: requested=\(requestedFrameRate), applied=\(appliedFrameRate)"
            )
        }
        let readback = DualAspectCaptureReadback(
            sourcePolicy: .sharedSensorCrop,
            verticalLensID: verticalLensID,
            horizontalLensID: horizontalLensID,
            requestedVerticalResolution: configuration.verticalResolution,
            requestedHorizontalResolution: configuration.horizontalResolution,
            appliedVerticalResolution: outputResolution(configuration.verticalResolution, portrait: true),
            appliedHorizontalResolution: outputResolution(configuration.horizontalResolution, portrait: false),
            requestedVerticalFrameRate: configuration.verticalFrameRate,
            requestedHorizontalFrameRate: configuration.horizontalFrameRate,
            appliedVerticalFrameRate: appliedFrameRate.map { configuration.verticalFrameRate > 0 ? min($0, configuration.verticalFrameRate) : $0 },
            appliedHorizontalFrameRate: appliedFrameRate.map { configuration.horizontalFrameRate > 0 ? min($0, configuration.horizontalFrameRate) : $0 },
            verticalFormatID: formatID,
            horizontalFormatID: formatID,
            verticalMirror: configuration.verticalMirror,
            horizontalMirror: configuration.horizontalMirror,
            verticalOrientation: configuration.verticalOrientation,
            horizontalOrientation: configuration.horizontalOrientation,
            commonEpoch: commonEpoch,
            fallbackReasons: fallbackReasons
        )
        return DualAspectLensSupportReport(
            isSupported: appliedResolution != nil && activeLensMatchesSelection,
            verticalLensID: verticalLensID,
            horizontalLensID: horizontalLensID,
            hardwareCost: nil,
            systemPressureCost: nil,
            reason: !lensSelectionIsShared
                ? "A shared sensor must apply the same physical lens to portrait and landscape."
                : !activeLensMatchesSelection
                ? "The selected physical lens was not applied to the shared sensor."
                : appliedResolution == nil
                ? "The applied format of the shared sensor could not be read."
                : nil,
            sourcePolicy: .sharedSensorCrop,
            appliedConfiguration: readback
        )
    }

    nonisolated static func usesBackgroundOnlyPhotoLUT(for mode: CameraMode) -> Bool {
        mode == .portrait || mode == .cinematic
    }

    func updateSinglePreviewBinding(
        _ reference: CameraNativePreviewLayerReference
    ) async -> SingleCameraNativePreviewBinding.Outcome {
        // CaptureEngine V2 retired (W3)
        let outcome = await captureService.updatePreviewBinding(reference)
        // TORCHDA1109: attaching the preview layer is the moment iOS drops the torch (iPhone 11 probe: lit 0.49 s,
        // bind requested 0.64 s, LED off 0.79 s, bind applied 0.93 s). Relight right after the attach instead of
        // waiting out the 700 ms settle; that settle stays as the fallback for a session that needed no rebind.
        if outcome.isBound { reassertTorchAfterSessionChange(settleMilliseconds: 100) }
        return outcome
    }

    func dismissScreenRecordingRecovery(id: UUID? = nil) {
        guard id == nil || screenRecordingRecovery?.id == id else { return }
        screenRecordingRecovery = nil
        presentsScreenRecordingRecovery = false
        photoLibrarySync.refresh()
    }

    func presentPendingScreenRecordingRecovery() {
        if screenRecordingRecovery == nil {
            screenRecordingRecovery = multiCameraScreenRecording.takeInterruptedRecovery()
        }
        showScreenRecordingRecoveryIfReady()
    }

    func showScreenRecordingRecoveryIfReady() {
        guard screenRecordingRecovery != nil, !isBusy, recordingControlPhase == .idle else { return }
        presentsScreenRecordingRecovery = true
    }

    func setLUTEditingTarget(_ target: LUTEditingTarget) {
        guard !isRecording else { return }
        selectedLUTRegion = target
        guard supportsRegionalLUT else { return }
        var value = regionalLUTPreference
        value.usesRegions = target != .all
        regionalLUTPreference = value
    }

    /// ACTEXCL1101: Action mode was just turned on, so the look goes back to Apple Default.
    func clearLUTForActionMode() {
        if supportsRegionalLUT {
            var value = regionalLUTPreference
            value.usesRegions = false
            value.allIdentifier = "identity"
            regionalLUTPreference = value
        } else {
            selectedLUTIdentifier = "identity"
        }
        publishDiagnosticsStatus("LUT turned off — it can't run with Action mode.")
    }

    /// ACTEXCL1101: a look was just chosen while Action mode is on, so Action gives way.
    func turnOffActionForLUT(_ identifier: String) {
        guard identifier != "identity", availableLUTs.first(where: { $0.id == identifier })?.hasNoEffect != true,
              VideoModeStabilizationPolicy.supportsUserChoice(for: settings.mode),
              settings.effectiveVideoStabilizationIntent == .action else { return }
        var updated = settings
        updated.videoStabilizationChoice = .auto
        applySettings(updated)
        publishDiagnosticsStatus("Action mode turned off — it can't run with a LUT.")
    }

    /// SAVEHW1101: only a plain full-frame LUT qualifies for the live grade; regional/background LUT,
    /// aperture blur and denoise still need the ungraded frames.
    func liveLUTGradingEligible(_ settings: ShotGuideCaptureSettings) -> Bool {
        guard singleCameraLiveMode(settings),
              let item = availableLUTs.first(where: { $0.id == selectedLUTIdentifier }) else { return false }
        return lookGradesLive(item, intensity: lutIntensity, settings: settings)
    }

    /// DALIVE1107 (idea 1): a one-lens Dual Aspect records one sensor file like Video, so it can grade live too.
    private func singleCameraLiveMode(_ settings: ShotGuideCaptureSettings) -> Bool {
        VideoLookPolicy.isSingleCameraLiveMode(
            mode: settings.mode, isSingleSensorCreator: settings.isSingleSensorCreator,
            dualAspectSharesOneSensor: dualAspectSharesOneSensor)
    }

    private var dualAspectSharesOneSensor: Bool {
        dualAspectPreviewConfiguration.lensConfiguration.sourcePolicy == .sharedSensorCrop
            && !dualAspectPreviewConfiguration.lensConfiguration.usesIndependentLenses
    }

    /// POLICYPKG1112: the facts `VideoLookPolicy` (CameraModesKit) decides from. The rules live there.
    // A scene average cannot be represented by a reusable 3D LUT. Plain SDR movies
    // use the existing after-take render so the graph sees the actual frame.
    func usesAdaptiveLook(_ item: CameraLUTItem, settings: ShotGuideCaptureSettings) -> Bool {
        guard item.supportsAdaptiveLook, activeRegionalLUT == nil else { return false }
        if settings.mode == .photo { return settings.photoCodec != .raw && !settings.livePhotoEnabled }
        return settings.mode == .video && !settings.hdrEnabled && !settings.horizonLockMode.isEnabled
            && settings.timeLapseIntervalSeconds <= 0 && settings.videoCodec != .proRes422
            && !CameraCaptureColorSpacePolicy.activeIsAppleLog && !settings.recordsRideHUD
            && photoLightAndCinemaEffect == nil && activeSoftwareApertureFNumber == nil
    }

    func videoLookTraits(_ item: CameraLUTItem, for requested: ShotGuideCaptureSettings? = nil) -> VideoLookTraits {
        let take = requested ?? settings
        let afterTake = take.mode == .video && usesAdaptiveLook(item, settings: take)
        return VideoLookTraits(
            hasEffect: !item.hasNoEffect, isThreeDimensional: item.cube.descriptor.dimension == .threeD,
            styleGradesLive: afterTake ? false : CameraLUTFinish.finish(forIdentifier: item.id)?.stylize?.gradesLive,
            isPhotoOnly: CameraLUTPresets.isPhotoOnly(item.id))
    }

    private func videoLookTake(_ item: CameraLUTItem, intensity: Double, settings: ShotGuideCaptureSettings) -> VideoLookTake {
        VideoLookTake(
            mode: settings.mode, isSingleSensorCreator: settings.isSingleSensorCreator,
            dualAspectSharesOneSensor: dualAspectSharesOneSensor,
            deviceAllowsLiveGrade: LiveLUTPolicy.allows(frameRate: settings.frameRate, lutIdentifier: item.id),
            composesPiPInRealtime: PiPRecordingPolicy.composesInRealtime,
            timeLapseIntervalSeconds: settings.timeLapseIntervalSeconds, isProRes: settings.videoCodec == .proRes422,
            hdrEnabled: settings.hdrEnabled, intensity: intensity,
            horizonLockEnabled: settings.horizonLockMode.isEnabled,
            hasRegionalLUT: activeRegionalLUT != nil, hasSoftwareAperture: activeSoftwareApertureFNumber != nil,
            // LOGFILM1122
            sourceIsLog: settings.mode == .video && CameraCaptureColorSpacePolicy.activeIsAppleLog,
            logLookBaked: CameraCaptureColorSpacePolicy.logLookBaked)
    }

    /// The look itself and the take's settings allow the GPU to grade every frame while it records.
    private func lookGradesLive(_ item: CameraLUTItem, intensity: Double, settings: ShotGuideCaptureSettings) -> Bool {
        VideoLookPolicy.gradesLive(
            videoLookTraits(item, for: settings), take: videoLookTake(item, intensity: intensity, settings: settings))
    }

    /// The picker's video mark: the look can be in a video, live or after the take (VIDSTYLE1112).
    func lookWorksInVideo(_ item: CameraLUTItem) -> Bool {
        VideoLookPolicy.worksInVideo(
            videoLookTraits(item), timeLapseIntervalSeconds: settings.timeLapseIntervalSeconds,
            isProRes: settings.videoCodec == .proRes422)
    }

    /// VIDLIVE1112: in a mode that records video, a look applies only where it is graded while recording (or, in
    /// plain Video, after the take: VIDSTYLE1112).
    private func videoLookApplies(_ item: CameraLUTItem, settings: ShotGuideCaptureSettings) -> Bool {
        VideoLookPolicy.applies(
            videoLookTraits(item, for: settings), take: videoLookTake(item, intensity: lutIntensity, settings: settings))
    }

    /// SAVEHW1101: whether the session should be built for the live grade. VIDLIVE1112 (user): whenever a look applies,
    /// whatever the storage setting; stabilization then stays off the lookahead rungs (`stabilizationAvoidsLookahead`).
    /// A live-graded plain take writes one file, with no original before the LUT.
    func liveLUTRecordingWanted(_ settings: ShotGuideCaptureSettings) -> Bool {
        (liveLUTGradingEligible(settings) && lutIntensity > 0 && !settings.horizonLockMode.isEnabled)
            || activeVideoLightEffect(settings) != nil   // LIGHTVID1114
            || liveHUDRecordingWanted(settings)          // REALTIME1116
    }

    /// REALTIME1116 (user: every phone that grades looks live draws the Video GPS HUD live too, even if frames drop):
    /// plain Video written from the data output, with no look or a look that grades live. Horizon Lock, time-lapse,
    /// ProRes, regional looks and the software aperture keep their own frame paths; their HUD is drawn after Stop.
    func liveHUDRecordingWanted(_ settings: ShotGuideCaptureSettings) -> Bool {
        guard settings.mode == .video, settings.recordsRideHUD, !settings.horizonLockMode.isEnabled,
              settings.videoCodec != .proRes422, activeRegionalLUT == nil, activeSoftwareApertureFNumber == nil,
              LiveLUTPolicy.drawsVideoHUDLive(frameRate: settings.frameRate) else { return false }
        let look = availableLUTs.first { $0.id == selectedLUTIdentifier }
        let lookDraws = look.map { !$0.hasNoEffect } == true && lutIntensity > 0
        return !lookDraws || liveLUTGradingEligible(settings)
    }

    private func syncLiveLUTRecording() {
        if settings.mode == .video, selectedLUTIdentifier != "identity" {
            let item = availableLUTs.first { $0.id == selectedLUTIdentifier }
            Task.detached(priority: .utility) { LiveLUTMetalGrader.warmUp(for: item) }
        }
        guard !isRecording, settings.liveLUTRecording != liveLUTRecordingWanted(settings) else { return }
        applySettings(settings)
    }

    func selectEditingLUT(_ identifier: String) {
        guard !isRecording else { return }
        defer { syncLiveLUTRecording() }
        // PHG1208A01: the look's kind only, never its (city) name.
        let usageCleared = identifier == "identity"
        ProductUsage.feature("lut", usageCleared ? "clear" : "select", [
            "lut_kind": ProductUsage.lutKind(usageCleared ? nil : identifier).rawValue,
            "lut_scope": supportsRegionalLUT && lutEditingTarget != .all ? "region" : "all",
            "mode": settings.mode.rawValue
        ])
        turnOffActionForLUT(identifier)
        guard supportsRegionalLUT else { selectLUT(identifier); return }
        guard availableLUTs.contains(where: { $0.id == identifier }) else { return }
        var value = regionalLUTPreference
        value.usesRegions = lutEditingTarget != .all
        switch lutEditingTarget {
        case .all: value.allIdentifier = identifier
        case .person: value.personIdentifier = identifier
        case .background: value.backgroundIdentifier = identifier
        }
        regionalLUTPreference = value
    }

    func setEditingLUTIntensity(_ intensity: Double) {
        guard !isRecording, intensity.isFinite else { return }
        defer {   // HDR takes grade live only at full intensity.
            if !isRecording, settings.liveLUTRecording != liveLUTRecordingWanted(settings) { applySettings(settings) }
        }
        let amount = min(max(intensity, 0), 1)
        guard supportsRegionalLUT else { lutIntensity = amount; return }
        var value = regionalLUTPreference
        value.usesRegions = lutEditingTarget != .all
        switch lutEditingTarget {
        case .all: value.allIntensity = amount
        case .person: value.personIntensity = amount
        case .background: value.backgroundIntensity = amount
        }
        regionalLUTPreference = value
    }

    func reportLUTPreviewFailure() {
        // ICDBG1001A: an intentionally stopped/rebuilding graph is expected
        // to have stale frames; it must not latch the native fallback.
        guard hasActiveCaptureSession, !isModeTransitioning, startupTask == nil else {
            CameraDiagnostics.shared.record("lut_preview_failure_deferred", fields: [
                "mode": settings.mode.rawValue,
                "reason": "graph_preparing"
            ])
            return
        }
        CameraDiagnostics.shared.record("lut_preview_waiting_for_renderer", fields: [
            "mode": settings.mode.rawValue,
            "horizon_lock_enabled": String(settings.horizonLockMode.isEnabled)
        ])
        if !lutPreviewRendererFailed { lutPreviewRendererFailed = true }
    }

    /// Clear the processed-preview failure latch when the preview pipeline is
    /// reconfigured (mode change, horizon toggle, camera flip), so a transient
    /// failure does not permanently pin the preview to the native path.
    func clearLUTPreviewFailure() {
        if lutPreviewRendererFailed { lutPreviewRendererFailed = false }
    }

    private func airPodsSnapshot(rms: Float = -80, peak: Float = -80, live: Bool = false) -> AudioWaveformSnapshot {
        AudioWaveformSnapshot(
            routeID: "airpods", label: "AirPods", samples: [], rmsDecibels: rms,
            peakDecibels: peak, peakHoldDecibels: peak, isClipping: peak >= -0.5, isShared: false,
            presentationTime: ProcessInfo.processInfo.systemUptime,
            updateSequence: live ? airPodsLevelSequence : 0,
            availabilityLabel: live ? nil : "Ready"
        )
    }

    func refreshAirPodsMicrophone() {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        // AIRLR1018A: render the left/right earbud card without earbuds (UI fixture only).
        if LaunchArguments.has(.uiTestFakeAirPodsStereo) {
            airPodsLevelSequence &+= 1
            airPodsMicrophone = AudioWaveformSnapshot(
                routeID: "airpods", label: "AirPods Pro", samples: [], rmsDecibels: -22,
                peakDecibels: -14, peakHoldDecibels: -12, isClipping: false, isShared: false,
                presentationTime: ProcessInfo.processInfo.systemUptime,
                updateSequence: airPodsLevelSequence, availabilityLabel: nil,
                channelDecibels: [-22, -80])
            return
        }
        #endif
        guard AirPodsTrackRecorder.hasBluetoothMicrophone else {
            if airPodsMicrophone != nil { airPodsMicrophone = nil }
            return
        }
        // AIRAUTO1018A: while AirPods are the live microphone the main widget already shows them
        // (icon, left/right levels); the separate Ready card appears only for a take.
        let liveInputIsBluetooth = AVAudioSession.sharedInstance().currentRoute.inputs.contains {
            $0.portType == .bluetoothHFP || $0.portType == .bluetoothLE
        }
        if !AirPodsTrackRecorder.shared.isActive, liveInputIsBluetooth, settings.singleCameraMode == .video {
            if airPodsMicrophone != nil { airPodsMicrophone = nil }
            return
        }
        if !AirPodsTrackRecorder.shared.isActive || airPodsMicrophone == nil {
            airPodsMicrophone = airPodsSnapshot()
        }
        if !AirPodsTrackRecorder.shared.isActive, iPhoneTrackMicrophone != nil {
            iPhoneTrackMicrophone = nil
        }
    }

    /// NOTICE1030: AirPods joining or leaving the audio route is announced once per change.
    func noteAirPodsRouteChange() {
        let route = AVAudioSession.sharedInstance().currentRoute
        let ports = route.inputs + route.outputs
        let connected = ports.contains { port in
            [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE].contains(port.portType)
                && port.portName.localizedCaseInsensitiveContains("AirPods")
        }
        guard userNotices.recordAirPodsRoute(connected: connected) else { return }
        publishDiagnosticsStatus(connected ? "AirPods connected" : "AirPods disconnected")
    }

    /// ACTMODE1024: map device heat onto the stabilization rung. The notification
    /// gives an immediate reaction; the 2 s cadence runs only while the observed
    /// thermal state differs from the debounced band (W1 S1: no idle 2 s polling).
    func startStabilizationThermalMonitoring() {
        if !stabilizationThermalWatch.isObserving {
            stabilizationThermalWatch.keepObserver(NotificationCenter.default.addObserver(
                forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.refreshStabilizationThermalBand() }
            })
        }
        refreshStabilizationThermalBand()
    }

    private func refreshStabilizationThermalBand() {
        let observed: VideoStabilizationThermalBand =
            switch ProcessInfo.processInfo.thermalState {
            case .serious, .critical: .hot
            default: .nominal
            }
        let changed = stabilizationThermalWatch.observe(
            observed, at: ProcessInfo.processInfo.systemUptime
        )
        // STABOPT1214 (W1 S1): run the 2 s debounce timer only while transitioning between bands.
        if observed != stabilizationThermalWatch.band {
            if !stabilizationThermalWatch.isTimerRunning {
                stabilizationThermalWatch.keepTimer(Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                    Task { @MainActor [weak self] in self?.refreshStabilizationThermalBand() }
                })
            }
        } else {
            stabilizationThermalWatch.invalidateTimer()
        }
        guard changed else { return }
        // The capture service is its own actor; hop instead of blocking the UI.
        let band = stabilizationThermalWatch.band
        Task { await self.captureService.setStabilizationThermalBand(band) }
    }

    func startAirPodsMicrophoneMonitoring() {
        refreshAirPodsMicrophone()
        guard airPodsRouteObserver == nil else { return }
        airPodsRouteObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                // AIRSTALL1108: these read AVAudioSession, which waits for the route switch; on the main
                // thread that froze the screen 3.2 s even with the switch itself off the main thread.
                guard let self, !airPodsStartInProgress else { return }
                refreshAirPodsMicrophone()
                noteAirPodsRouteChange()
            }
        }
        AirPodsTrackRecorder.shared.levelHandler = { [weak self] role, rms, peak in
            Task { @MainActor [weak self] in
                guard let self, AirPodsTrackRecorder.shared.isActive else { return }
                switch role {
                case .AirPods:
                    if airPodsMicrophone?.availabilityLabel != nil {
                        CameraDiagnostics.shared.record("take_input_level_live", fields: ["role": "AirPods"])
                    }
                    airPodsLevelSequence &+= 1
                    // LITE1103: same split as the camera routes.
                    let snapshot = airPodsSnapshot(rms: rms, peak: peak, live: true)
                    AudioLevelFeed.shared.publish(snapshot)
                    if airPodsMicrophone.map({ $0.cardsDiffer(snapshot) }) ?? true
                        || snapshot.presentationTime - (airPodsMicrophone?.presentationTime ?? 0) >= 1 {
                        airPodsMicrophone = snapshot
                    }
                case .iPhone:
                    if iPhoneTrackMicrophone == nil {
                        CameraDiagnostics.shared.record("take_input_level_live", fields: ["role": "iPhone"])
                    }
                    iPhoneTrackLevelSequence &+= 1
                    let snapshot = AudioWaveformSnapshot(
                        routeID: "airpods.iphone", label: "iPhone", samples: [], rmsDecibels: rms,
                        peakDecibels: peak, peakHoldDecibels: peak, isClipping: peak >= -0.5,
                        isShared: false, presentationTime: ProcessInfo.processInfo.systemUptime,
                        updateSequence: iPhoneTrackLevelSequence
                    )
                    AudioLevelFeed.shared.publish(snapshot)
                    if iPhoneTrackMicrophone.map({ $0.cardsDiffer(snapshot) }) ?? true
                        || snapshot.presentationTime - (iPhoneTrackMicrophone?.presentationTime ?? 0) >= 1 {
                        iPhoneTrackMicrophone = snapshot
                    }
                }
            }
        }
    }

    func recordAudioWaveformWidgetState(reason: String, force: Bool = false) {
        let state = audioWaveformWidgetDisplayState
        guard force || state != lastLoggedAudioWaveformWidgetState else { return }
        lastLoggedAudioWaveformWidgetState = state
        let mode = settings.mode
        let readiness = microphoneReadiness.readbackValue
        let graph = activeCaptureGraph.rawValue
        Task { [captureService] in
            await captureService.requestExternalStereoInputIfNeeded()
            var fields = await captureService.audioWaveformPipelineFacts()
            fields["state"] = state
            fields["reason"] = reason
            fields["mode"] = mode.rawValue
            fields["graph"] = graph
            fields["microphone_readiness"] = readiness
            CameraDiagnostics.shared.record("audio_waveform_widget_state", fields: fields)
        }
    }

    func scheduleAudioWaveformNoSampleCheck(generation: Int) {
        audioWaveformNoSampleCheck?.cancel()
        guard settings.singleCameraMode == .video || settings.mode == .cinematic || settings.usesMultiCamSession else { return }
        audioWaveformNoSampleCheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, let self, self.lifecycleGeneration == generation,
                  self.audioWaveforms.isEmpty else { return }
            let mode = self.settings.mode
            let readiness = self.microphoneReadiness.readbackValue
            var fields = await self.captureService.audioWaveformPipelineFacts()
            fields["state"] = self.audioWaveformWidgetDisplayState
            fields["mode"] = mode.rawValue
            fields["microphone_readiness"] = readiness
            fields["seconds_since_ready"] = "4"
            CameraDiagnostics.shared.record("audio_waveform_no_samples", fields: fields)
        }
    }

    func resourceAllows(_ feature: ResourceFeature) -> Bool {
        CameraDiagnostics.shared.resourceAllocationPlan?.allows(feature) ?? true
    }

    func resourceBlockReason(_ feature: ResourceFeature) -> String {
        let plan = CameraDiagnostics.shared.resourceAllocationPlan
        let reasons = plan?.reasons.joined(separator: ",") ?? "runtime_probe_pending"
        return "\(feature.rawValue):\(reasons)"
    }

    func setCaptureReliabilityState(_ state: String, mode: CameraMode) {
        captureReliabilityReadbackValue = [
            "state=\(state)",
            "kind=\(mode.isPhotoMode ? "photo" : "video")",
            "mode=\(mode.rawValue)"
        ].joined(separator: ";")
    }

    func setCaptureReliabilityFailure(for mode: CameraMode) {
        captureReliabilityReadbackValue = [
            "state=failed",
            "kind=\(mode.isPhotoMode ? "photo" : "video")",
            "mode=\(mode.rawValue)",
            "errorCount=1"
        ].joined(separator: ";")
    }

    func rejectCapture(for mode: CameraMode, reason: String) {
        CameraDiagnostics.shared.record("capture_rejected", fields: [
            "mode": mode.rawValue,
            "reason": reason,
            "access_state": String(describing: accessState),
            "is_busy": String(isBusy),
            "is_mode_transitioning": String(isModeTransitioning)
        ])
        setCaptureReliabilityState("rejected", mode: mode)
    }

    func updateCaptureReliabilityReadback(for result: CaptureResult) {
        let previewRestored = hasActiveCaptureSession && activeCaptureGraph != .none
        if result.kind == .photo {
            let nativeOriginalSaved = result.metadata["nativeOriginalSavedToPhotos"]
                ?? (result.metadata["nativeOriginalPreserved"] == "false"
                    ? "false"
                    : String(result.savedToPhotos))
            // PHSAVE1025: `completed` means the asset is in Photos. While the
            // commit is still outstanding the readback says `saving`, so a
            // caller that waits for `completed` cannot read a stale
            // `savedToPhotos=false`. The shutter is already free either way.
            let saveState = result.pendingSave == nil ? "completed" : "saving"
            captureReliabilityReadbackValue = [
                "state=\(saveState)",
                "kind=photo",
                "mode=\(result.mode.rawValue)",
                "savedToPhotos=\(result.savedToPhotos)",
                "pendingPhotoSaves=\(pendingPhotoSaveCount)",
                "lastPhotoSaveFailed=\(lastPhotoSaveFailed)",
                "dataBytes=\(result.data?.count ?? 0)",
                "nativeOriginalBytes=\(result.photoPayload?.imageData.count ?? 0)",
                "nativeOriginalSavedToPhotos=\(nativeOriginalSaved)",
                "photoLibraryIdentifier=\(captureReliabilityReadbackRequested ? (result.metadata["photoLibraryIdentifier"] ?? "missing") : "redacted")",
                "nativeOriginalPhotoLibraryIdentifier=\(captureReliabilityReadbackRequested ? (result.metadata["nativeOriginalPhotoLibraryIdentifier"] ?? "missing") : "redacted")",
                "bayerRAW=\(result.metadata["bayerRAW"] ?? "false")",
                "appleProRAW=\(result.metadata["appleProRAW"] ?? "false")",
                "rawPhotoDimensions=\(result.metadata["rawPhotoDimensions"] ?? "0x0")",
                "previewRestored=\(previewRestored)",
                "errorCount=0"
            ].joined(separator: ";")
            return
        }

        func metadata(_ key: String) -> String {
            result.metadata[key] ?? "missing"
        }
        let dualAspectRoleCount = result.metadata["dualAspectResultRoles"]?
            .split(separator: ",").count ?? 0
        let photoLibraryVideoCount = result.metadata["photoLibraryVideoIdentifiers"]?
            .split(separator: ";").count ?? 0
        let photoLibraryFailureCount = result.metadata["photoLibraryArtifactFailures"]?
            .split(separator: ";").count ?? 0
        let processingFailed = result.metadata["processingState"] == "failed"
        captureReliabilityReadbackValue = [
            "state=\(processingFailed ? "failed" : "completed")",
            "kind=video",
            "mode=\(result.mode.rawValue)",
            "savedToPhotos=\(result.savedToPhotos)",
            "processingState=\(metadata("processingState"))",
            "processingErrorDomain=\(metadata("processingErrorDomain"))",
            "processingErrorCode=\(metadata("processingErrorCode"))",
            "originalSavedToPhotos=\(metadata("originalSavedToPhotos"))",
            "mov=\(metadata("recordingFileExtension") == "mov")",
            "trackReadback=\(metadata("recordingTrackReadback"))",
            "videoDecode=\(metadata("recordingVideoDecode"))",
            "encodedWidth=\(metadata("recordingEncodedWidth"))",
            "encodedHeight=\(metadata("recordingEncodedHeight"))",
            "presentationWidth=\(metadata("recordingPresentationWidth"))",
            "presentationHeight=\(metadata("recordingPresentationHeight"))",
            "trackRotationDegrees=\(metadata("recordingTrackRotationDegrees"))",
            "nominalFPS=\(metadata("recordingNominalFrameRate"))",
            "measuredFPS=\(metadata("recordingMeasuredFrameRate"))",
            "durationSeconds=\(metadata("recordingDurationSeconds"))",
            "videoSamples=\(metadata("recordingVideoSampleCount"))",
            "audioSamples=\(metadata("recordingAudioSampleCount"))",
            "audioTrackCount=\(metadata("recordingAudioTrackCount"))",
            "videoStartPTS=\(metadata("recordingVideoStartPTS"))",
            "videoLastPTS=\(metadata("recordingVideoLastPTS"))",
            "videoEndPTS=\(metadata("recordingVideoEndPTS"))",
            "videoMaxPTSRegressionMs=\(metadata("recordingVideoMaxPTSRegressionMs"))",
            "audioStartPTS=\(metadata("recordingAudioStartPTS"))",
            "audioEndPTS=\(metadata("recordingAudioEndPTS"))",
            "avStartSkewMs=\(metadata("recordingAVStartSkewMs"))",
            "dualAspectRoleCount=\(dualAspectRoleCount)",
            "photoLibraryVideoCount=\(photoLibraryVideoCount)",
            "photoLibraryFailureCount=\(photoLibraryFailureCount)",
            "processingJobID=\(captureReliabilityReadbackRequested ? metadata("processingJobID") : "redacted")",
            "originalPhotoLibraryIdentifiers=\(captureReliabilityReadbackRequested ? metadata("originalPhotoLibraryIdentifiers").replacingOccurrences(of: ";", with: ",") : "redacted")",
            "photoLibraryVideoIdentifiers=\(captureReliabilityReadbackRequested ? metadata("photoLibraryVideoIdentifiers").replacingOccurrences(of: ";", with: ",") : "redacted")",
            "previewRestored=\(previewRestored)",
            "errorCount=\(processingFailed ? 1 : 0)"
        ].joined(separator: ";")
    }

    static func isEnabledProductMode(_ mode: CameraMode) -> Bool {
        mode != .spatialPhoto && mode != .spatialVideo && mode != .pano
    }

    static func migratingRemovedCameraMode(_ mode: CameraMode) -> CameraMode {
        switch mode {
        case .spatialPhoto, .pano: .photo // PANDEL1001: preserve legacy decoding.
        case .spatialVideo: .video
        default: mode
        }
    }

    func setPortraitEffects(_ enabled: Bool) {
        setMode(enabled ? .portrait : .photo)
    }

    /// PHOTOONLY1111 / VIDLIVE1112 (user): in a mode that records video a look applies only where it is graded live; a
    /// photo-only look never is.
    func lookAppliesInCurrentMode(_ identifier: String) -> Bool {
        guard !settings.mode.isPhotoMode, identifier != "identity" else { return true }
        guard let item = availableLUTs.first(where: { $0.id == identifier }) else { return !CameraLUTPresets.isPhotoOnly(identifier) }
        return videoLookApplies(item, settings: settings)
    }

    nonisolated static func requiresLUTPreviewFrames(
        identifier: String,
        intensity: Double
    ) -> Bool {
        identifier != "identity" && intensity > 0
    }

    nonisolated static func videoOutputURLs(
        processed: [URL],
        processingOriginals: [URL],
        storagePolicy: CaptureOutputStoragePolicy
    ) -> [URL] {
        let candidates = storagePolicy == .originalAndProcessed
            ? processed + processingOriginals
            : processed
        var seen = Set<URL>()
        return candidates.filter { seen.insert($0.standardizedFileURL).inserted }
    }

    /// LUTSTYLE1026: one place for the LUT gate, so the delivery decision and the
    /// `lut_preview_deferred` diagnostic cannot drift apart.
    private func lutPreviewFramesRequired(for configuration: ShotGuideCaptureSettings) -> Bool {
        VideoModeStabilizationPolicy.lutPreviewFramesRequired(
            // LIGHTVID1114 / LIGHTPREV1127: the viewfinder draws the Light effect from frames, like a look.
            lutRequiresFrames: selectedLUTRequiresPreviewFrames || viewfinderLightEffect(for: configuration) != nil,
            sharesHighRateMovieData: configuration.sharesHighRateMovieData,
            intent: stabilizationOnHasNoEffect(configuration) ? .off : configuration.effectiveVideoStabilizationIntent,
            recordingPreference: configuration.lookaheadCheckPreference
        )
    }

    /// LUTON1108 (user): stabilization "On" on a format that cannot stabilize at all (4:3 4032×3024 reports
    /// `connectionUnsupported`) has no look-ahead to protect, so the preview keeps its LUT. Unknown formats
    /// keep the old behaviour.
    private func stabilizationOnHasNoEffect(_ configuration: ShotGuideCaptureSettings) -> Bool {
        guard configuration.effectiveVideoStabilizationIntent == .on else { return false }
        var matching = capability.formats.filter {
            $0.position == configuration.position
                && CaptureVideoResolution(width: $0.width, height: $0.height) == configuration.videoResolution
        }
        guard !matching.isEmpty else { return false }
        // STABFMT1110 (review 11/9 (3)): the same resolution can exist on another lens or only at another frame
        // rate with different stabilization support. Narrow to the selected lens and the requested rate when
        // the list has them; when it does not, keep the resolution match so an unknown combination behaves as before.
        if let lensID = configuration.lensID {
            let onLens = matching.filter { $0.deviceID == lensID }
            if !onLens.isEmpty { matching = onLens }
        }
        let atRate = matching.filter {
            $0.minimumFrameRate <= configuration.frameRate && configuration.frameRate <= $0.maximumFrameRate
        }
        if !atRate.isEmpty { matching = atRate }
        let modes = VideoModeStabilizationPolicy.ladder(for: .on).map(\.modeRawValue)
        return !matching.contains { format in modes.contains { format.supportedStabilizationModes.contains($0) } }
    }

    func singlePreviewFrameDeliveryRequired(for configuration: ShotGuideCaptureSettings) -> Bool {
        let analysisEnabled = configuration.histogramEnabled
            || configuration.zebraEnabled
            || configuration.focusPeakingEnabled
            || configuration.waveformEnabled
            || configuration.rgbParadeEnabled
            || configuration.vectorscopeEnabled
        let portraitLightingEnabled = configuration.mode == .portrait
            && configuration.photoCodec != .raw && !configuration.livePhotoEnabled
            && configuration.portraitLightingEffect != .natural
            && configuration.portraitLightingIntensity > 0
        let apertureEnabled = configuration.mode == .portrait
            ? configuration.photoCodec != .raw && !configuration.livePhotoEnabled
                && configuration.portraitEffects.effectiveApertureFNumber != nil
                && !capability.hardwareApertureStatus.isSupported
            : configuration.softwareApertureEnabled && !capability.hardwareApertureStatus.isSupported
        // ACTIONNATIVE1027: with the action lookahead active the viewfinder stays on the native
        // layer, so analysis overlays must not re-open the frame tap either. The LUT already
        // follows this rule through `lutPreviewFramesRequired`.
        // STABOVL1110 (review 11/9 (2)): the same "On has no effect here" exception that keeps the preview LUT
        // (LUTON1108) applies to the overlays; otherwise histogram/zebra/peaking stayed off on a 4:3 format
        // that never had a lookahead to protect.
        let actionPreviewNative = VideoModeStabilizationPolicy.previewInheritsRecordingLookahead(
            sharesHighRateMovieData: configuration.sharesHighRateMovieData,
            intent: stabilizationOnHasNoEffect(configuration) ? .off : configuration.effectiveVideoStabilizationIntent,
            recordingPreference: configuration.lookaheadCheckPreference)
        return SingleCameraPreviewFrameDeliveryPolicy.requiresSoftwarePreviewFrames(
            mode: configuration.isSingleSensorCreator ? .video : configuration.mode,
            dualAspectUsesIndependentLenses:
                dualAspectPreviewConfiguration.lensConfiguration.usesIndependentLenses,
            horizonLockEnabled: configuration.horizonLockMode.isEnabled,
            lutRequiresFrames: lutPreviewFramesRequired(for: configuration),
            qualityLabEnabled: qualityLabEnabled,
            // GLOW1114: the Light panel takes one frame from the preview, then gives the tap back.
            analysisOverlaysEnabled: analysisEnabled || lightPanelRequestsPreviewFrame,
            portraitLightingEnabled: portraitLightingEnabled,
            softwareApertureEnabled: apertureEnabled,
            stabilizedVideoPreviewEnabled: configuration.stabilizedSingleCameraPreviewEnabled,
            actionPreviewNative: actionPreviewNative
        )
    }

    func multiCamPreviewFrameDeliveryRequired(for configuration: ShotGuideCaptureSettings) -> Bool {
        MultiCameraPreviewFrameDeliveryPolicy.requiresSoftwarePreviewFrames(
            isMultiCameraMode: configuration.usesMultiCamSession,
            softwarePreviewSelected: recordingUsesScreenCapture || configuration.multiCamProcessingMode == .softwareAndHardware,
            previewEffectsRequireFrames: activeDualPreviewLUT != nil && selectedLUTRequiresPreviewFrames
        )
    }

    func applyPreviewFrameDeliveryPolicy(for configuration: ShotGuideCaptureSettings) {
        previewFrameDeliveryPolicyRequestedCount &+= 1
        // No composition card is displayed; per-sensor previews and capture remain active.
        let compositionPreviewEnabled = false
        multiPhotoCaptureService.setCompositionPreviewEnabled(compositionPreviewEnabled)
        if !compositionPreviewEnabled,
           (multiPhotoCompositionPreviewState != "disabled"
                || multiPhotoCompositionPreviewTask != nil
                || !latestMultiPhotoCompositionSamples.isEmpty
                || multiPhotoCompositionPreviewImage != nil) {
            resetMultiPhotoCompositionPreview(state: "disabled", reason: "composition_disabled")
        }
        let singleEnabled = singlePreviewFrameDeliveryRequired(for: configuration)
        let multiCamEnabled = multiCamPreviewFrameDeliveryRequired(for: configuration)
        // LAT6025: without these two fields the preview-lag fix cannot be proven from a
        // log. `preview_source` names the surface the viewfinder is actually showing, and
        // `stabilization_preview_tap_suppressed` separates "the tap stopped because the
        // recording looks ahead" from "the tap stopped because nothing needed frames".
        let stabilizationPreviewTapSuppressed =
            !configuration.usesMultiCamSession
                && VideoModeStabilizationPolicy.previewInheritsRecordingLookahead(
                    sharesHighRateMovieData: configuration.sharesHighRateMovieData,
                    intent: configuration.effectiveVideoStabilizationIntent,
                    recordingPreference: configuration.lookaheadCheckPreference)
        // LUTSTYLE1026: the LUT asked for preview frames and the lookahead rule took them
        // back. Recorded on its own so "LUT on, preview deferred" is never mistaken for
        // "LUT off" when reading a run.
        let lutPreviewDeferred = selectedLUTRequiresPreviewFrames
            && !lutPreviewFramesRequired(for: configuration)
        // ACTLUT1101 (user): Action mode's look-ahead and a LUT preview cannot run together on any
        // iPhone (11 Pro and 18 Pro Max), so say so on screen instead of a silently plain preview.
        if lutPreviewDeferred, !actionLUTNoticeShown {
            actionLUTNoticeShown = true
            // Action and a LUT are kept apart (ACTEXCL1101); stabilization "On" can also take the
            // look-ahead route, where only the preview loses the look.
            publishDiagnosticsStatus("LUT preview is paused while stabilization looks ahead. The LUT is applied to the saved video.")
        } else if !lutPreviewDeferred {
            actionLUTNoticeShown = false
        }
        let previewSource = configuration.usesMultiCamSession
            ? (multiCamEnabled ? "data_output" : "native_layer")
            : (singleEnabled ? "data_output" : "native_layer")
        // Quality Lab reads full-rate current/recent snapshots outside preview handlers.
        let singleCopyPolicy: CameraPreviewFrameCopyPolicy =
            singleEnabled && !qualityLabEnabled
                ? .thermalLimitedPreview
                : .fullRate
        let multiCamCopyPolicy: CameraPreviewFrameCopyPolicy =
            multiCamEnabled && !recordingUsesScreenCapture ? .thermalLimitedPreview : .fullRate
        let dualAspectIndependentPreviewRequired =
            configuration.mode == .dualAspect
                && dualAspectPreviewConfiguration.lensConfiguration.usesIndependentLenses
        let dualAspectCopyPolicy: CameraPreviewFrameCopyPolicy =
            dualAspectIndependentPreviewRequired ? .thermalLimitedPreview : .fullRate
        let singleResolution = capability.activeVideoResolution ?? configuration.videoResolution
        let frontResolution = appliedDualVideoConfiguration?.applied.resolution(for: .front)
            ?? configuration.dualFrontVideoResolution
        let backResolution = appliedDualVideoConfiguration?.applied.resolution(for: .back)
            ?? configuration.dualBackVideoResolution
        let preferredBuffers = CameraDiagnostics.shared.resourceAllocationPlan?.preferredBufferedFrames ?? 2
        let maximumBufferCount = min(8, max(4, preferredBuffers))
        let signature = PreviewFrameDeliveryPolicySignature(
            lifecycleGeneration: lifecycleGeneration,
            sessionActive: hasActiveCaptureSession,
            mode: configuration.mode,
            frameRate: configuration.frameRate,
            singleEnabled: singleEnabled,
            singleCopyPolicy: singleCopyPolicy,
            multiCamEnabled: multiCamEnabled,
            multiCamCopyPolicy: multiCamCopyPolicy,
            dualAspectIndependent: dualAspectIndependentPreviewRequired,
            dualAspectCopyPolicy: dualAspectCopyPolicy,
            singleResolution: singleResolution,
            frontResolution: frontResolution,
            backResolution: backResolution,
            maximumBufferCount: maximumBufferCount
        )
        guard appliedPreviewFrameDeliveryPolicy != signature else {
            previewFrameDeliveryPolicyNoOpCount &+= 1
            sensorBufferPoolReadbackValue = sensorDriver.bufferPoolReadbackValue
            CameraDiagnostics.shared.record("preview_frame_delivery_policy", fields: [
                "outcome": "no_op",
                "mode": configuration.mode.rawValue,
                "single_enabled": String(singleEnabled),
                "single_copy_policy": String(describing: singleCopyPolicy),
                "multicam_enabled": String(multiCamEnabled),
                "multicam_copy_policy": String(describing: multiCamCopyPolicy),
                "dual_aspect_independent_preview": String(dualAspectIndependentPreviewRequired),
                "dual_aspect_copy_policy": String(describing: dualAspectCopyPolicy),
                "preview_source": previewSource,
                "stabilization_preview_tap_suppressed": String(stabilizationPreviewTapSuppressed),
                "lut_preview_deferred": String(lutPreviewDeferred),
                "reason": "same_signature",
                "requested_count": String(previewFrameDeliveryPolicyRequestedCount),
                "applied_count": String(previewFrameDeliveryPolicyAppliedCount),
                "no_op_count": String(previewFrameDeliveryPolicyNoOpCount)
            ])
            return
        }
        sensorDriver.setFrameCopyPolicy(singleCopyPolicy)
        sensorDriver.setFrameCopyRateCap(configuration.mode == .portrait ? 24 : nil)
        dualFrontSensorDriver.setFrameCopyPolicy(multiCamCopyPolicy)
        dualBackSensorDriver.setFrameCopyPolicy(multiCamCopyPolicy)
        dualAspectLensService.verticalSensorDriver.setFrameCopyPolicy(dualAspectCopyPolicy)
        dualAspectLensService.horizontalSensorDriver.setFrameCopyPolicy(dualAspectCopyPolicy)
        sensorDriver.setFrameDeliveryEnabled(singleEnabled)
        dualFrontSensorDriver.setFrameDeliveryEnabled(multiCamEnabled)
        dualBackSensorDriver.setFrameDeliveryEnabled(multiCamEnabled)
        if singleEnabled, hasActiveCaptureSession {
            prepareSensorBufferPool(
                for: sensorDriver,
                resolution: singleResolution
            )
        }
        if multiCamEnabled, hasActiveCaptureSession {
            prepareSensorBufferPool(
                for: dualFrontSensorDriver,
                resolution: frontResolution
            )
            prepareSensorBufferPool(
                for: dualBackSensorDriver,
                resolution: backResolution
            )
        }
        let singlePoolReady = !singleEnabled || !hasActiveCaptureSession
            || sensorDriver.bufferPoolReadbackValue.hasPrefix("state=ready")
        let frontPoolReady = !multiCamEnabled || !hasActiveCaptureSession
            || dualFrontSensorDriver.bufferPoolReadbackValue.hasPrefix("state=ready")
        let backPoolReady = !multiCamEnabled || !hasActiveCaptureSession
            || dualBackSensorDriver.bufferPoolReadbackValue.hasPrefix("state=ready")
        appliedPreviewFrameDeliveryPolicy = singlePoolReady && frontPoolReady && backPoolReady
            ? signature
            : nil
        sensorBufferPoolReadbackValue = sensorDriver.bufferPoolReadbackValue
        previewFrameDeliveryPolicyAppliedCount &+= 1
        CameraDiagnostics.shared.record("preview_frame_delivery_policy", fields: [
            "outcome": "applied",
            "mode": configuration.mode.rawValue,
            "single_enabled": String(singleEnabled),
            "single_copy_policy": String(describing: singleCopyPolicy),
            "multicam_enabled": String(multiCamEnabled),
            "multicam_copy_policy": String(describing: multiCamCopyPolicy),
            "dual_aspect_independent_preview": String(dualAspectIndependentPreviewRequired),
            "dual_aspect_copy_policy": String(describing: dualAspectCopyPolicy),
            "preview_source": previewSource,
            "stabilization_preview_tap_suppressed": String(stabilizationPreviewTapSuppressed),
            "lut_preview_deferred": String(lutPreviewDeferred),
            "reason": singleEnabled || multiCamEnabled || dualAspectIndependentPreviewRequired
                ? "frame_consumer"
                : "native_preview_only",
            "pool_ready": String(singlePoolReady && frontPoolReady && backPoolReady),
            "requested_count": String(previewFrameDeliveryPolicyRequestedCount),
            "applied_count": String(previewFrameDeliveryPolicyAppliedCount),
            "no_op_count": String(previewFrameDeliveryPolicyNoOpCount)
        ])
    }

    func refreshPreviewFrameDeliveryAfterControlChange() {
        guard isLifecycleActive else { return }
        let configuration = settings
        applyPreviewFrameDeliveryPolicy(for: configuration)
        guard hasActiveCaptureSession else { return }
        let singleEnabled = singlePreviewFrameDeliveryRequired(for: configuration)
        let generation = lifecycleGeneration
        previewFrameDeliveryControlRevision &+= 1
        let revision = previewFrameDeliveryControlRevision
        Task { [weak self] in
            guard let self else { return }
            guard isLifecycleActive,
                  lifecycleGeneration == generation,
                  previewFrameDeliveryControlRevision == revision else { return }
            await captureService.setVideoFrameSink(
                singleEnabled ? sensorDriver : nil,
                generation: CaptureGeneration(rawValue: UInt64(max(0, generation)))
            )
        }
    }

    func updateLocationService(active: Bool) {
        let rideHUD = active && settings.recordsRideHUD   // REALTIME1116
        if usesRideHUDPreviewFixture {
            return
        }
        locationService.update(
            enabled: settings.locationTaggingEnabled,
            active: active,
            rideHUD: rideHUD
        )
        if !rideHUD {
            rideLocation = nil
            rideTrack.removeAll(keepingCapacity: true)
            lastRideTrackLocation = nil
            rideTelemetry = nil
            // HUDREC1009: suspension clears GPS, while retaining this take's metrics.
            if isRecordingRideTelemetry || settings.recordsRideHUD {
                rideTelemetryReducer.clearLocation()
            } else {
                rideTelemetryReducer.reset()
            }
            if !isRecording {
                recordingRideTelemetryTimeline = RideTelemetryTimeline()
                isRecordingRideTelemetry = false
            }
        }
    }

    func updateRideLocation(_ location: CLLocation?) {
        let now = Date() // HUDSPD1003: live and recorded acceptance share one clock.
        guard let location,
              RideHUDMapCameraPolicy.isUsableFix(
                latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                horizontalAccuracy: location.horizontalAccuracy,
                timestampSeconds: location.timestamp.timeIntervalSince1970,
                nowSeconds: now.timeIntervalSince1970
              ) else {
            rideLocation = nil
            rideTelemetryReducer.markLocationUnavailable()
            recordingCompositionSession?.updateTelemetry(nil)
            if isRecordingRideTelemetry, !recordingUsesScreenCapture {
                recordingRideTelemetryTimeline.markLocationUnavailable(atHostSeconds: Self.currentHostTimeSeconds)
            }
            return
        }

        rideLocation = RideLocationSnapshot(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            speedMetersPerSecond: location.speed >= 0 ? location.speed : nil,
            altitude: location.verticalAccuracy >= 0 ? location.altitude : nil,
            horizontalAccuracy: location.horizontalAccuracy,
            verticalAccuracy: location.verticalAccuracy >= 0 ? location.verticalAccuracy : nil,
            courseDegrees: location.course >= 0 ? location.course : nil,
            isFullAccuracy: locationService.isFullAccuracy,
            timestamp: location.timestamp,
            headingDegrees: locationService.currentHeadingDegrees(at: now)
        )

        let input = RideTelemetryInput(
            timestamp: location.timestamp,
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            speedMetersPerSecond: location.speed >= 0 ? location.speed : nil,
            altitudeMeters: location.verticalAccuracy >= 0 ? location.altitude : nil,
            horizontalAccuracy: location.horizontalAccuracy,
            verticalAccuracy: location.verticalAccuracy >= 0 ? location.verticalAccuracy : nil,
            courseDegrees: location.course >= 0 ? location.course : nil,
            isFullAccuracy: locationService.isFullAccuracy
        )
        if var telemetry = rideTelemetryReducer.consume(
            input,
            now: now
        ) {
            telemetry.accelerationG = levelMonitor.isAvailable ? levelMonitor.userAccelerationG : nil
            telemetry.headingDegrees = locationService.currentHeadingDegrees(at: now)
            telemetry.mapOrientation = locationService.mapOrientation
            rideTelemetry = telemetry
            recordingCompositionSession?.updateTelemetry(telemetry)
            if isRecordingRideTelemetry, !recordingUsesScreenCapture {
                recordingRideTelemetryTimeline.append(RideTelemetryTimelineSample(
                    hostTimeSeconds: Self.currentHostTimeSeconds,
                    state: telemetry
                ))
                recordingRideTelemetryTimeline.appendMapDirection(
                    atHostSeconds: Self.currentHostTimeSeconds, headingDegrees: telemetry.headingDegrees,
                    orientation: locationService.mapOrientation)
            }
        }

        let shouldAppendTrackPoint: Bool
        if let lastRideTrackLocation {
            shouldAppendTrackPoint = location.distance(from: lastRideTrackLocation) >= 2
        } else {
            shouldAppendTrackPoint = true
        }
        if shouldAppendTrackPoint {
            rideTrack.append(
                RideCoordinate(
                    latitude: location.coordinate.latitude,
                    longitude: location.coordinate.longitude
                )
            )
            if rideTrack.count > 300 {
                rideTrack.removeFirst(rideTrack.count - 300)
            }
            lastRideTrackLocation = location
        }
    }

    func updateRideHUDMapOrientation(_ orientation: RideHUDMapOrientation) {
        locationService.updateMapOrientation(orientation)
    }

    func beginRecordingFinalizationBackgroundTask() {
        recordingFinalizationCoordinator.beginBackgroundTask {
            UIApplication.shared.beginBackgroundTask(
                withName: "ShotGuide Recording Finalization"
            ) { [weak self] in
                CameraDiagnostics.shared.record("recording_finalization_background_time_expired")
                // EDGE1101: an expired task that is never ended makes the system terminate the app.
                Task { @MainActor [weak self] in
                    self?.endRecordingFinalizationBackgroundTask()
                }
            }
        }
    }

    func endRecordingFinalizationBackgroundTask() {
        recordingFinalizationCoordinator.endBackgroundTask {
            UIApplication.shared.endBackgroundTask($0)
        }
    }

    func beginDeviceOrientationNotifications() {
        guard !deviceOrientationNotificationsActive else { return }
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        deviceOrientationNotificationsActive = true
        updatePhysicalDeviceOrientation()
    }

    func endDeviceOrientationNotifications() {
        guard deviceOrientationNotificationsActive else { return }
        UIDevice.current.endGeneratingDeviceOrientationNotifications()
        deviceOrientationNotificationsActive = false
    }

    @discardableResult
    private func beginSensorShutdownBackgroundTask() -> UInt64 {
        sensorShutdownBackgroundTaskGeneration &+= 1
        let generation = sensorShutdownBackgroundTaskGeneration
        guard sensorShutdownBackgroundTaskID == .invalid else { return generation }
        sensorShutdownBackgroundTaskID = UIApplication.shared.beginBackgroundTask(
            withName: "ShotGuide Sensor Shutdown"
        ) { [weak self] in
            CameraDiagnostics.shared.record("sensor_shutdown_background_time_expired")
            Task { @MainActor [weak self] in
                self?.endSensorShutdownBackgroundTask()
            }
        }
        return generation
    }

    func endSensorShutdownBackgroundTask(generation: UInt64? = nil) {
        guard generation == nil || generation == sensorShutdownBackgroundTaskGeneration,
              sensorShutdownBackgroundTaskID != .invalid else { return }
        let identifier = sensorShutdownBackgroundTaskID
        sensorShutdownBackgroundTaskID = .invalid
        UIApplication.shared.endBackgroundTask(identifier)
    }

    func invalidateCaptureTask(resetBusy: Bool = false) {
        captureTaskCoordinator.invalidate()
        if resetBusy { isBusy = false }
    }

    func beginMultiPhotoProcessing() -> MultiPhotoProcessingIdentity {
        multiPhotoProcessingSequence &+= 1
        let identity = MultiPhotoProcessingIdentity(
            lifecycleGeneration: lifecycleGeneration,
            sequence: multiPhotoProcessingSequence
        )
        activeMultiPhotoProcessingIdentity = identity
        return identity
    }

    func ownsMultiPhotoProcessing(_ identity: MultiPhotoProcessingIdentity) -> Bool {
        Self.isCurrentMultiPhotoProcessing(
            identity,
            activeIdentity: activeMultiPhotoProcessingIdentity,
            lifecycleGeneration: lifecycleGeneration
        )
    }

    func invalidateMultiPhotoProcessingPresentation() {
        activeMultiPhotoProcessingIdentity = nil
        countdown = nil
        multiPhotoProgress = nil
        multiPhotoCaptureReadbackValue = "state=idle"
        multiPhotoHorizonAngleReadbackValue = "state=idle"
    }

    func start() {
        // FINISH1105: the encode has the phone to itself until it ends.
        guard !isFinishingTake else { return }
        askToFinishPendingTake()
        beginDeviceOrientationNotifications()
        endRecordingFinalizationBackgroundTask()
        endSensorShutdownBackgroundTask()
        if !isLifecycleActive {
            runtimeRecoveryAttempts = 0
            hasAttemptedSafeModeFallback = false
            lifecycleTasks.startupRetryAttempts = 0
        }
        isLifecycleActive = true
        updateLocationService(active: true)
        retryPendingDualCapturePhotoSavesIfNeeded()
        startCapture()
    }

    func resumePreview() {
        guard screenRecordingRecovery == nil else { return }
        // REVIEW1117-UI: a Finish Now encode keeps the camera off until it ends; start() runs afterwards.
        guard !isFinishingTake else { return }
        beginDeviceOrientationNotifications()
        endRecordingFinalizationBackgroundTask()
        endSensorShutdownBackgroundTask()
        if !isLifecycleActive {
            runtimeRecoveryAttempts = 0
            hasAttemptedSafeModeFallback = false
            lifecycleTasks.startupRetryAttempts = 0
        }
        isLifecycleActive = true
        updateLocationService(active: true)
        retryPendingDualCapturePhotoSavesIfNeeded()
        if hasActiveCaptureSession {
            CameraLaunchJournal.markClean()
            syncLevelMonitor()
            CameraDiagnostics.shared.record("camera_preview_resumed_after_interruption", fields: [
                "graph": activeCaptureGraph.rawValue,
                "mode": settings.mode.rawValue
            ])
            return
        }
        startCapture()
    }

    func suspendForBackground() {
        // CaptureEngine V2 retired (W3)
        isSessionInterrupted = false   // REMAIN1120 B3: the camera restarts from scratch on return
        stopPhotoInterval(reason: "background")
        // OMNMX1015A: iCloud itself owns the transfer; optional progress polling
        // must not keep running after the camera leaves the foreground.
        persistModeProfile()
        performanceTask?.cancel()
        let shutdownBackgroundGeneration = beginSensorShutdownBackgroundTask()
        endDeviceOrientationNotifications()
        CoreMotionHorizonLockSource.cancelPrefetch()
        updateLocationService(active: false)
        levelMonitor.stop()
        cancelPriorityProcessing()
        invalidateHorizonLockPreflight()
        guard isLifecycleActive else {
            if let previousShutdown = shutdownTask {
                shutdownTask = Task { [self] in
                    await previousShutdown.value
                    endSensorShutdownBackgroundTask(generation: shutdownBackgroundGeneration)
                }
            } else {
                endSensorShutdownBackgroundTask(generation: shutdownBackgroundGeneration)
            }
            return
        }
        if isRecording || recordingFinalizeTask != nil {
            beginRecordingFinalizationBackgroundTask()
        }
        if isRecording, recordingFinalizeTask == nil {
            stopRecording(deferPhotoLibrarySave: settings.usesMultiCamSession)
        }
        guard startupTask == nil, hasActiveCaptureSession else {
            stopCaptureSession(backgroundTaskGeneration: shutdownBackgroundGeneration)
            return
        }
        let pendingRecordingStart = recordingStartTask
        recordingStartTask?.cancel()
        recordingStartTask = nil
        let pendingRecordingFinalization = recordingFinalizeTask
        let suspendedGraph = activeCaptureGraph
        isLifecycleActive = false
        isGraphRecoveryInProgress = false
        // The cancelled startup no longer owns this generation, so its defer cannot release busy.
        if isModeTransitioning { isBusy = false }
        isModeTransitioning = false
        hasActiveCaptureSession = false
        activeCaptureGraph = .none
        lifecycleGeneration &+= 1
        lifecycleTasks.cancelStartupRetry()
        invalidateCaptureTask(resetBusy: true)
        invalidateMultiPhotoProcessingPresentation()
        dualResourceMonitorTask?.cancel()
        dualResourceMonitorTask = nil
        exposureTask?.cancel()
        exposureTask = nil
        deferredControlTask?.cancel()
        deferredControlTask = nil
        deferredCameraControl = nil
        audioWaveformMeter.reset()
        CameraDiagnostics.shared.record("camera_controller_suspended_for_background", fields: [
            "graph": suspendedGraph.rawValue,
            "mode": settings.mode.rawValue,
            "is_recording": String(isRecording)
        ])

        let previousShutdown = shutdownTask
        let suspendGeneration = lifecycleGeneration
        shutdownTask = Task { [self] in
            await previousShutdown?.value
            await pendingRecordingStart?.value
            await pendingRecordingFinalization?.value
            defer {
                endSensorShutdownBackgroundTask(generation: shutdownBackgroundGeneration)
            }
            guard !isLifecycleActive, lifecycleGeneration == suspendGeneration else { return }
            await resetAllCaptureResources(reason: "background")
            guard !isLifecycleActive, lifecycleGeneration == suspendGeneration else { return }
            endRecordingFinalizationBackgroundTask()
            CameraLaunchJournal.markClean()
            CameraDiagnostics.shared.record("camera_controller_background_suspension_settled", fields: [
                "generation": String(suspendGeneration)
            ])
        }
    }

    func stop() {
        // CaptureEngine V2 retired (W3)
        persistModeProfile()
        performanceTask?.cancel()
        let shutdownBackgroundGeneration = UIApplication.shared.applicationState == .active
            ? nil
            : beginSensorShutdownBackgroundTask()
        stopCaptureSession(backgroundTaskGeneration: shutdownBackgroundGeneration)
    }
}
