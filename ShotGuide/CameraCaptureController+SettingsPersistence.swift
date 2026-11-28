import CameraHardwareKit
import enum CameraCore.HorizonFixedCropAngle
import enum CameraCore.RecordingPhotoLibraryPolicy
import enum CameraCore.RecordingControlPhase
import enum CameraCore.RecordingCaptureActionPolicy
import enum CameraCore.AppScreenRecordingPolicy
import enum CameraCore.CaptureLUTPublicationPolicy
import enum CameraCore.RideHUDMapCameraPolicy
import enum CameraCore.RideHUDMapOrientation
@preconcurrency import AVFoundation
import struct CameraCore.PhotoQRCodePayload
import Observation
import AVKit
import os
import CoreVideo
import CameraMediaProcessing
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
import CameraUI
import CameraContracts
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

// RFTOP1019A: static settings persistence moved out of CameraCaptureController.swift unchanged.
extension CameraCaptureController {
    /// WIDEBIG1112: "Merge" menu in the Multi Photo top row.
    func setMultiPhotoMergeMode(_ mode: MultiPhotoMergeMode) {
        // MERGEPV1113: the choice changes the running lenses, so it waits for a take or a mode change to end.
        guard MultiPhotoMergeMode.isOffered || mode == .off,
              !isBusy, !isModeTransitioning, !captureTaskCoordinator.hasTask,
              multiPhotoPreviewRestoresInFlight == 0,
              mode != multiPhotoMergeMode else { return }
        let previousRoles = multiPhotoEffectiveRoles
        multiPhotoMergeMode = mode
        let roles = multiPhotoEffectiveRoles
        CameraDiagnostics.shared.record("wide_extended_composition_mode_changed", fields: [
            "merge": mode.rawValue,
            "selected_roles": multiPhotoCaptureRoles.map(\.rawValue).joined(separator: ","),
            "effective_preview_roles": roles.previewRoles.map(\.rawValue).joined(separator: ","),
            "effective_capture_roles": roles.captureRoles.map(\.rawValue).joined(separator: ","),
            "locked_to_merge_pair": String(roles.lockedToMergePair),
            "stored_selection": multiPhotoRoles.filter(selectedMultiPhotoRoles.contains)
                .map(\.rawValue).joined(separator: ",")
        ])
        // MERGEADJ1113: the adjust panel belongs to the merge preview.
        if !roles.lockedToMergePair { setMultiPhotoMergeAdjusting(false) }
        guard roles.previewRoles != previousRoles.previewRoles else { return }
        rebuildMultiPhotoPreviewForEffectiveRoles()
    }

    /// MERGEADJ1113: the stored adjustment. A launch argument of the same name wins for that run; it is
    /// JSON, and a value the argument parser already turned into a dictionary is read as well.
    nonisolated static func loadMultiPhotoMergeAdjustment(defaults: UserDefaults = .standard) -> MultiPhotoMergeAdjustment {
        let key = MultiPhotoMergeAdjustment.defaultsKey
        if let adjustment = MultiPhotoMergeAdjustment(jsonString: defaults.string(forKey: key)) { return adjustment }
        guard let dictionary = defaults.dictionary(forKey: key) else { return .identity }
        func value(_ name: String, _ fallback: Double) -> Double {
            (dictionary[name] as? NSNumber)?.doubleValue
                ?? (dictionary[name] as? String).flatMap(Double.init)
                ?? fallback
        }
        return MultiPhotoMergeAdjustment(
            offsetX: value("offsetX", 0), offsetY: value("offsetY", 0),
            scale: value("scale", 1), ultraWideK1Delta: value("ultraWideK1Delta", 0)
        )
    }

    // MARK: DEVCAL1113 this phone's own lens values

    /// The reading stored by an earlier launch, so Merge has this phone's values before the first frame.
    /// A value read on another model (a restored backup) is ignored.
    nonisolated static func loadStoredMultiPhotoDeviceLens(
        defaults: UserDefaults = .standard,
        ultraWideCorrectionEnabled: Bool? = nil
    ) -> MultiPhotoDeviceLensBase? {
        let correctionEnabled = ultraWideCorrectionEnabled
            ?? (defaults.object(forKey: "camera.ultraWide.distortionCorrection") == nil
                || defaults.bool(forKey: "camera.ultraWide.distortionCorrection"))
        return MultiPhotoDeviceLensBase.resolved(
            live: nil,
            stored: DeviceLensDefaults(jsonString: defaults.string(forKey: DeviceLensDefaults.defaultsKey(
                ultraWideCorrectionEnabled: correctionEnabled))),
            deviceModel: WideExtendedCompositionPolicy.currentDeviceModel,
            usesCentreOffset: defaults.bool(forKey: DeviceLensDefaults.centreOffsetSwitchKey)
        )
    }

    /// Takes the capture service's latest lens reading as the Merge base. The merge preview calls this
    /// once a second (`forCapture` false: a change too small to see is not published, so the view is
    /// not redrawn for nothing); the shutter calls it with `forCapture` true right before the merge
    /// request is built, so the preview and the request hold the same numbers.
    func refreshMultiPhotoDeviceLens(forCapture: Bool) {
        guard multiPhotoEffectiveRoles.lockedToMergePair else { return }
        let live = DeviceLensDefaults(
            snapshot: multiPhotoCaptureService.lensGeometrySnapshot(),
            uptime: ProcessInfo.processInfo.systemUptime,
            readAt: Date().timeIntervalSince1970
        )
        guard let resolved = MultiPhotoDeviceLensBase.resolved(
            live: live,
            stored: multiPhotoDeviceLens?.defaults,
            deviceModel: WideExtendedCompositionPolicy.currentDeviceModel,
            usesCentreOffset: UserDefaults.standard.bool(forKey: DeviceLensDefaults.centreOffsetSwitchKey)
        ) else { return }
        if resolved != multiPhotoDeviceLens,
           forCapture || resolved.isNoticeablyDifferent(from: multiPhotoDeviceLens) {
            multiPhotoDeviceLens = resolved
        }
        // Stored once per session, and again only when the ratio moved by more than 0.2%.
        guard resolved.origin == .live,
              resolved.defaults.shouldStore(replacing: multiPhotoDeviceLensLastRecorded) else { return }
        multiPhotoDeviceLensLastRecorded = resolved.defaults
        let persists = Self.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments)
        if persists {
            UserDefaults.standard.set(resolved.defaults.jsonString, forKey: DeviceLensDefaults.defaultsKey(
                ultraWideCorrectionEnabled: UltraWideGeometricCorrection.isCorrectionEnabled))
        }
        var fields = resolved.diagnosticFields
        fields["stored"] = String(persists)
        fields["device_model"] = resolved.defaults.deviceModel
        CameraDiagnostics.shared.record("multi_photo_device_lens_defaults_read", fields: fields)
    }

    /// MERGEADJ1113: opens or closes the adjust panel. Only the merge preview has one.
    func setMultiPhotoMergeAdjusting(_ adjusting: Bool) {
        let open = adjusting && multiPhotoEffectiveRoles.lockedToMergePair
        guard open != isMultiPhotoMergeAdjusting else { return }
        isMultiPhotoMergeAdjusting = open
        var fields = multiPhotoMergeAdjustment.diagnosticFields
        fields["state"] = open ? "opened" : "closed"
        CameraDiagnostics.shared.record("multi_photo_merge_adjust_panel_changed", fields: fields)
    }

    /// MERGEADJ1113: one value moved by whole steps. Only the preview's drawing and the next merge read it;
    /// the capture session is not touched.
    func adjustMultiPhotoMerge(_ field: MultiPhotoMergeAdjustment.Field, steps: Int) {
        guard steps != 0 else { return }
        let candidate = multiPhotoMergeAdjustment.stepped(field, by: steps)
        guard candidate != multiPhotoMergeAdjustment else { return }
        if field == .ultraWideK1Delta, candidate.ultraWideK1Delta != 0 {
            // A value that would fold the picture is not applied by the merge, so the step is not taken.
            let base = multiPhotoMergeUltraWideTableDistortion
            let resolution = multiPhotoResolution(for: .backUltraWide)
            let applied = candidate.ultraWideDistortion(
                base: base, photoWidth: resolution.width, photoHeight: resolution.height
            )?.kernelCoefficients.0
            let wanted = (base?.kernelCoefficients.0 ?? 0) + candidate.ultraWideK1Delta
            guard let applied, abs(applied - wanted) < 0.000_000_1 else { return }
        }
        multiPhotoMergeAdjustment = candidate
        scheduleMultiPhotoMergeAdjustLog(reason: "step")
    }

    func resetMultiPhotoMergeAdjustment() {
        guard !multiPhotoMergeAdjustment.isIdentity else { return }
        multiPhotoMergeAdjustment = .identity
        scheduleMultiPhotoMergeAdjustLog(reason: "reset")
    }

    /// One log line once the value has rested for half a second, so a held button does not log every step.
    private func scheduleMultiPhotoMergeAdjustLog(reason: String) {
        multiPhotoMergeAdjustLogTask?.cancel()
        multiPhotoMergeAdjustLogTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self else { return }
            var fields = multiPhotoMergeAdjustment.diagnosticFields
            fields["reason"] = reason
            fields["k1_total"] = String(
                format: "%.3f", locale: Locale(identifier: "en_US_POSIX"),
                multiPhotoMergePreviewUltraWideDistortion?.kernelCoefficients.0 ?? 0
            )
            fields["zoom_ratio"] = String(
                format: "%.4f", locale: Locale(identifier: "en_US_POSIX"),
                WideExtendedCompositionPolicy.zoomRatio(calibration: multiPhotoMergeCalibrationProfile)
            )
            CameraDiagnostics.shared.record("multi_photo_merge_adjust_changed", fields: fields)
        }
    }

    /// MERGEPV1113: restarts the Multi Photo preview with the lenses in `multiPhotoEffectiveRoles`, through the
    /// same path that brings the preview back after a take. Outside a running Multi Photo preview nothing is
    /// done: the next start reads the roles itself.
    private func rebuildMultiPhotoPreviewForEffectiveRoles() {
        guard settings.mode == .multiPhoto,
              isLifecycleActive,
              hasActiveCaptureSession,
              activeCaptureGraph == .multiPhoto,
              startupTask == nil else { return }
        let generation = lifecycleGeneration
        // Shutter and further setting changes wait until the new lens set is running.
        isModeTransitioning = true
        Task { [weak self] in
            guard let self else { return }
            await restoreMultiPhotoPreviewIfNeeded(generation: generation)
            // A successful restore clears the flag in `finishStartup`; this covers the failed and
            // cancelled ones. A newer lifecycle generation owns the flag itself.
            if lifecycleGeneration == generation { isModeTransitioning = false }
        }
    }

    static func loadSettings(defaults: UserDefaults = .standard) -> ShotGuideCaptureSettings {
        var settings = ShotGuideCaptureSettings.default
        settings.creatorSingleSensor = defaults.object(forKey: "camera.creator.singleSensor") == nil
            ? nil : defaults.bool(forKey: "camera.creator.singleSensor")
        settings.multiCamProcessingModeBeforeHorizon = defaults.string(forKey: "camera.video.processingModeBeforeHorizon")
            .flatMap(MultiCamProcessingMode.init(rawValue:))
        settings.videoStabilizationChoice = defaults.string(forKey: "camera.video.stabilizationChoice")
            .flatMap(VideoStabilizationChoice.init(rawValue:))
        if let mode = defaults.string(forKey: "camera.mode").flatMap(CameraMode.init(rawValue:)) {
            settings.mode = Self.migratingRemovedCameraMode(mode)
        }
        settings.depthMonitorEnabled = defaults.bool(forKey: "camera.depthMonitor")
        if let position = defaults.string(forKey: "camera.position").flatMap(CameraLensPosition.init(rawValue:)) {
            settings.position = position
        }
        let gridSelection = CameraGridSelectionMigration.resolve(
            overlaySlotRawValue: (defaults.object(forKey: "camera.overlayGridSlot") as? NSNumber)?.intValue,
            presetRawValue: defaults.string(forKey: "camera.gridPreset"),
            legacyEnabled: defaults.object(forKey: "camera.grid") as? Bool,
            nByNDimension: (defaults.object(forKey: "camera.grid.dimension") as? NSNumber)?.intValue
        )
        settings.gridPreset = gridSelection.preset
        settings.overlayGridSlot = gridSelection.overlaySlot
        settings.nByNGridDimension = gridSelection.nByNDimension
        settings.levelEnabled = defaults.object(forKey: "camera.level") as? Bool ?? settings.levelEnabled
        // bool(forKey:) also reads the "YES"/"NO" strings a launch argument produces.
        if defaults.object(forKey: "camera.ultraWide.distortionCorrection") != nil {
            settings.ultraWideDistortionCorrectionEnabled = defaults.bool(forKey: "camera.ultraWide.distortionCorrection")
        }
        UltraWideGeometricCorrection.store(settings.ultraWideDistortionCorrectionEnabled)
        if defaults.object(forKey: "camera.hdr") != nil {
            settings.hdrEnabled = defaults.bool(forKey: "camera.hdr")
        }
        settings.livePhotoEnabled = defaults.object(forKey: "camera.livePhoto") as? Bool ?? settings.livePhotoEnabled
        settings.mirrorFrontCamera = defaults.object(forKey: "camera.mirrorFront") as? Bool ?? settings.mirrorFrontCamera
        settings.focusExposureLocked = defaults.object(forKey: "camera.focusExposureLocked") as? Bool ?? settings.focusExposureLocked
        // MACAUT1008: legacy macro preference is no longer read; capture is automatic.
        settings.portraitLightingEffect = defaults.string(forKey: "camera.portrait.lighting.effect").flatMap(PortraitLightingEffect.init(rawValue:)) ?? .natural
        settings.portraitLightingIntensity = min(max((defaults.object(forKey: "camera.portrait.lighting.intensity") as? NSNumber)?.floatValue ?? 1, 0), 1)
        settings.simulatedAperture = (defaults.object(forKey: "camera.cinematic.aperture") as? NSNumber)?.floatValue
            ?? settings.simulatedAperture
        if let focusBehavior = defaults.string(forKey: "camera.cinematic.focusBehavior")
            .flatMap(CaptureCinematicFocusBehavior.init(rawValue:)) {
            settings.cinematicFocusBehavior = focusBehavior
        }
        if let exposureMode = defaults.string(forKey: "camera.pro.exposureMode")
            .flatMap(CaptureExposureControlMode.init(rawValue:)) {
            settings.exposureControlMode = exposureMode
        }
        settings.manualISO = (defaults.object(forKey: "camera.pro.iso") as? NSNumber)?.floatValue
            ?? settings.manualISO
        settings.manualExposureDurationSeconds = (defaults.object(forKey: "camera.pro.shutter") as? NSNumber)?.doubleValue
            ?? settings.manualExposureDurationSeconds
        if let focusMode = defaults.string(forKey: "camera.pro.focusMode")
            .flatMap(CaptureFocusControlMode.init(rawValue:)) {
            settings.focusControlMode = focusMode
        }
        settings.manualFocusPosition = (defaults.object(forKey: "camera.pro.focusPosition") as? NSNumber)?.floatValue
            ?? settings.manualFocusPosition
        if let whiteBalanceMode = defaults.string(forKey: "camera.pro.whiteBalanceMode")
            .flatMap(CaptureWhiteBalanceControlMode.init(rawValue:)) {
            settings.whiteBalanceControlMode = whiteBalanceMode
        }
        settings.whiteBalanceTemperature = (defaults.object(forKey: "camera.pro.temperature") as? NSNumber)?.floatValue
            ?? settings.whiteBalanceTemperature
        settings.whiteBalanceTint = (defaults.object(forKey: "camera.pro.tint") as? NSNumber)?.floatValue
            ?? settings.whiteBalanceTint
        [
            "camera.pro.histogram",
            "camera.pro.zebra",
            "camera.pro.focusPeaking",
            "camera.pro.waveform",
            "camera.pro.rgbParade",
            "camera.pro.vectorscope"
        ].forEach { defaults.removeObject(forKey: $0) }
        #if SHOTGUIDE_RECORDING_ACCEPTANCE
        // DEVCTL1030: analysis overlays are not persisted, so a devicectl check turns them on by argument.
        if LaunchArguments.has(.debugZebra) { settings.zebraEnabled = true }
        #endif
        settings.frontScreenLightEnabled = defaults.object(forKey: "camera.frontScreenLight") as? Bool
            ?? settings.frontScreenLightEnabled
        if let resolution = defaults.string(forKey: "camera.photo.resolution")
            .flatMap(CapturePhotoResolution.init(rawValue:)) {
            settings.photoResolution = resolution
        }
        settings.photoResolutionAutomatic = defaults.object(forKey: "camera.photo.resolutionAutomatic") as? Bool
            ?? settings.photoResolutionAutomatic
        settings.overlayShowsGrid = defaults.object(forKey: "camera.overlay.showsGrid") as? Bool ?? settings.overlayShowsGrid
        settings.overlayShowsPhoto = defaults.object(forKey: "camera.overlay.showsPhoto") as? Bool ?? settings.overlayShowsPhoto
        settings.horizonFixedCropAngle = (defaults.object(forKey: "camera.horizon.fixedCropAngle") as? Int)
            .flatMap(HorizonFixedCropAngle.init(rawValue:)) ?? settings.horizonFixedCropAngle
        settings.videoHorizonAutoFit = defaults.object(forKey: "camera.horizon.videoAutoFit") as? Bool ?? settings.videoHorizonAutoFit
        if let policy = defaults.string(forKey: "camera.video.performancePolicy")
            .flatMap(VideoPerformancePolicy.init(rawValue:)) {
            settings.videoPerformancePolicy = policy
        }
        if let quality = defaults.string(forKey: "camera.video.encodingQuality")
            .flatMap(VideoEncodingQualityFloor.init(rawValue:)) {
            settings.videoEncodingQuality = quality
        }
        if let topology = defaults.string(forKey: "camera.video.encoderTopology")
            .flatMap(DualEncoderTopology.init(rawValue:)) {
            settings.dualEncoderTopology = topology
        }
        if let processingMode = defaults.string(forKey: "camera.video.multiCamProcessingMode")
            .flatMap(MultiCamProcessingMode.init(rawValue:)) {
            settings.multiCamProcessingMode = processingMode
        }
        if let resolution = defaults.string(forKey: "camera.video.resolution")
            .flatMap(CaptureVideoResolution.init(rawValue:)) {
            settings.videoResolution = resolution.isAutomatic ? .hd1080 : resolution
        }
        if defaults.object(forKey: "camera.video.frameRate") != nil {
            settings.frameRate = defaults.double(forKey: "camera.video.frameRate")
        }
        if let resolution = defaults.string(forKey: "camera.video.dual.front.resolution")
            .flatMap(CaptureVideoResolution.init(rawValue:)) {
            settings.dualFrontVideoResolution = resolution
        }
        settings.dualFrontFrameRate = (defaults.object(forKey: "camera.video.dual.front.frameRate") as? NSNumber)?.doubleValue
            ?? settings.dualFrontFrameRate
        if let resolution = defaults.string(forKey: "camera.video.dual.back.resolution")
            .flatMap(CaptureVideoResolution.init(rawValue:)) {
            settings.dualBackVideoResolution = resolution
        }
        settings.dualBackFrameRate = (defaults.object(forKey: "camera.video.dual.back.frameRate") as? NSNumber)?.doubleValue
            ?? settings.dualBackFrameRate
        settings.dualFrontLensID = defaults.string(forKey: "camera.video.dual.front.lensID")
        settings.dualBackLensID = defaults.string(forKey: "camera.video.dual.back.lensID")
        let storedInterval = defaults.double(forKey: "camera.timeLapse.interval")
        if defaults.object(forKey: "camera.timeLapse.interval") != nil,
           storedInterval == 0 || TimeLapseCadence.captureIntervalRange.contains(storedInterval) {
            // 0.5 was the old Time Lapse default, before interval capture was
            // folded into Video. It was never an explicit Video menu choice.
            settings.timeLapseIntervalSeconds = storedInterval == 0.5 && settings.mode != .timeLapse
                ? 0 : storedInterval
        }
        if let storedPhotoInterval = defaults.object(forKey: "camera.photo.interval") as? Double, storedPhotoInterval > 0 {
            settings.photoIntervalChoice = storedPhotoInterval
        }
        settings.videoCaptureFraming = defaults.string(forKey: "camera.video.captureFraming")
            .flatMap(VideoCaptureFraming.init(rawValue:)) ?? .automatic
        // QAREL1114 (owner decision 11/14): on until the user turns it off; the choice is kept.
        settings.locationTaggingEnabled = defaults.object(
            forKey: "camera.metadata.locationTagging"
        ) as? Bool ?? true
        settings.photoStampDate = defaults.bool(forKey: "camera.photo.stamp.date")          // STAMP1101
        settings.photoStampCamera = defaults.bool(forKey: "camera.photo.stamp.camera")
        settings.photoStampPlace = defaults.bool(forKey: "camera.photo.stamp.place")
        settings.videoRideHUDEnabled = defaults.bool(forKey: "camera.video.rideHUD.enabled")   // REALTIME1116
        if let storedRideHUD = defaults.object(forKey: "camera.rideHUD.enabled") as? Bool {
            settings.rideHUDEnabled = storedRideHUD
        } else {
            settings.rideHUDEnabled = settings.locationTaggingEnabled
        }
        if let style = defaults.string(forKey: "camera.rideHUD.style")
            .flatMap(RideHUDStyle.init(rawValue:)) {
            settings.rideHUDStyle = style
        }
        if let policy = defaults.string(forKey: "camera.rideHUD.derivedOutput")
            .flatMap(RideHUDDerivedOutputPolicy.init(rawValue:)) {
            settings.rideHUDDerivedOutput = policy
        }
        let needsOriginalFirstMigration = !defaults.bool(forKey: "camera.output.originalFirst2701")
        if needsOriginalFirstMigration,
           shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) {
            defaults.set(CaptureOutputStoragePolicy.originalAndProcessed.rawValue, forKey: "camera.output.storagePolicy")
            defaults.set(true, forKey: "camera.output.originalFirst2701")
        }
        if needsOriginalFirstMigration {
            settings.outputStoragePolicy = .originalAndProcessed
        } else if let policy = defaults.string(forKey: "camera.output.storagePolicy")
            .flatMap(CaptureOutputStoragePolicy.init(rawValue:)) {
            settings.outputStoragePolicy = policy
        }
        settings.savePerRouteWAV = defaults.object(
            forKey: "camera.audio.savePerRouteWAV"
        ) as? Bool ?? false
        settings.videoContainerChoice = defaults.string(forKey: "camera.save.videoContainer")
            .flatMap(CaptureVideoContainer.init(rawValue:))
        settings.photoPNGChoice = defaults.object(forKey: "camera.save.photoPNG") as? Bool
        settings.naturalPhotoChoice = defaults.object(forKey: "camera.photo.natural") as? Bool
        settings.naturalKeepsDNGChoice = defaults.object(forKey: "camera.photo.naturalKeepsDNG") as? Bool
        settings.naturalLuminanceNRChoice = defaults.object(forKey: "camera.photo.naturalLuminanceNR") as? Double
        #if SHOTGUIDE_RECORDING_ACCEPTANCE
        // SAVEFMT1030: devicectl checks pick the save format by argument.
        if LaunchArguments.has(.debugSaveMP4) { settings.videoContainerChoice = .mp4 }
        if LaunchArguments.has(.debugSavePNG) { settings.photoPNGChoice = true }
        if LaunchArguments.has(.debugSaveReset) {
            settings.videoContainerChoice = .mov
            settings.photoPNGChoice = false
            saveSettings(settings)
        }
        #endif
        settings.microphoneMode = defaults.string(forKey: "camera.audio.microphoneMode")
            .flatMap(CaptureMicrophoneMode.init(rawValue:))
        settings.voiceClearEnabled = defaults.object(forKey: "camera.audio.voiceClear") as? Bool ?? true
        // HZDFLT2701: Horizon Lock is opt-in for each fresh app launch.
        // Read the previous activation only to restore the processing mode it
        // temporarily forced. No observer ever receives an enabled launch value.
        settings.horizonLockMode = defaults.string(forKey: "camera.video.horizonLockMode")
            .flatMap(HorizonLockMode.init(rawValue:)) ?? .off
        settings.resetHorizonForLaunch()
        // UIMIN1017A: the still aspect is the user's again. It used to be pinned
        // to 4:3 here and deleted on save, which is why no UI could hold a value.
        // Stored apart from `camera.aspectRatio` because that one belongs to the
        // video format selection and Horizon Lock rewrites it.
        settings.photoAspectRatio = defaults.string(forKey: "camera.photo.aspectRatio")
            .flatMap(CameraAspectRatio.init(rawValue:)) ?? .fourByThree
        // ACTFMT1027: the video aspect the user chose in the Aspect Ratio row. Stored only by
        // `setVideoAspectRatio`, never by a save, because Horizon Lock rewrites `aspectRatio`.
        if let videoAspect = defaults.string(forKey: videoAspectRatioKey)
            .flatMap(CameraAspectRatio.init(rawValue:)) {
            settings.aspectRatio = videoAspect
        }
        // Save to Photos is not user-toggleable: captures always save to the album. Location tagging follows the
        // stored choice (QAREL1114), read above.
        settings.saveToPhotos = true
        // Enhanced microphone is now a per-mode top-bar toggle again, so the
        // persisted user value is honored rather than forced on.
        settings.enforceAudioPolicy()
        defaults.removeObject(forKey: "camera.video.includeAudio")
        defaults.removeObject(forKey: "camera.includeAudio")
        return settingsByEnforcingHorizonLockHDRCompatibility(settings)
    }

    /// RECSESS1126: every save goes through here, so a runtime-error fallback is not written
    /// over the camera the user chose.
    func persistSettings(_ value: ShotGuideCaptureSettings) {
        releaseRecoveryHold(unlessActiveFor: value)
        Self.saveSettings(recoveryHold?.settingsToPersist(value) ?? value)
    }

    func releaseRecoveryHold(unlessActiveFor value: ShotGuideCaptureSettings) {
        if let hold = recoveryHold, !hold.isActive(for: value) { recoveryHold = nil }
    }

    // RESUME1007: inject launch arguments for isolated preference tests; production retains its guard.
    static func saveSettings(
        _ settings: ShotGuideCaptureSettings,
        defaults: UserDefaults = .standard,
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) {
        guard shouldPersistCapturePreferences(arguments: arguments) else { return }
        defaults.removeObject(forKey: "camera.video.includeAudio")
        defaults.removeObject(forKey: "camera.includeAudio")
        defaults.set(settings.creatorSingleSensor, forKey: "camera.creator.singleSensor")
        defaults.set(settings.mode.rawValue, forKey: "camera.mode")
        defaults.set(settings.position.rawValue, forKey: "camera.position")
        defaults.set(settings.depthMonitorEnabled, forKey: "camera.depthMonitor")
        defaults.set(settings.videoStabilizationChoice?.rawValue, forKey: "camera.video.stabilizationChoice")
        // EISDEF1024: records that this build writes an explicit intent, so a
        // missing key can only mean a legacy document (which resolves to On).
        defaults.set(1, forKey: "camera.video.stabilizationIntentVersion")
        defaults.set(settings.multiCamProcessingModeBeforeHorizon?.rawValue, forKey: "camera.video.processingModeBeforeHorizon")
        defaults.set(settings.gridEnabled, forKey: "camera.grid")
        defaults.set(settings.gridPreset.rawValue, forKey: "camera.gridPreset")
        if let overlayGridSlot = settings.overlayGridSlot {
            defaults.set(overlayGridSlot.rawValue, forKey: "camera.overlayGridSlot")
        } else {
            defaults.removeObject(forKey: "camera.overlayGridSlot")
        }
        if let nByNGridDimension = settings.resolvedNByNGridDimension {
            defaults.set(nByNGridDimension, forKey: "camera.grid.dimension")
        } else {
            defaults.removeObject(forKey: "camera.grid.dimension")
        }
        defaults.set(settings.levelEnabled, forKey: "camera.level")
        defaults.set(settings.ultraWideDistortionCorrectionEnabled, forKey: "camera.ultraWide.distortionCorrection")
        defaults.set(settings.hdrEnabled, forKey: "camera.hdr")
        defaults.set(settings.livePhotoEnabled, forKey: "camera.livePhoto")
        defaults.set(settings.mirrorFrontCamera, forKey: "camera.mirrorFront")
        defaults.set(settings.focusExposureLocked, forKey: "camera.focusExposureLocked")
        defaults.set(settings.portraitLightingEffect.rawValue, forKey: "camera.portrait.lighting.effect")
        defaults.set(settings.portraitLightingIntensity, forKey: "camera.portrait.lighting.intensity")
        defaults.set(settings.simulatedAperture, forKey: "camera.cinematic.aperture")
        defaults.set(settings.cinematicFocusBehavior.rawValue, forKey: "camera.cinematic.focusBehavior")
        defaults.set(settings.exposureControlMode.rawValue, forKey: "camera.pro.exposureMode")
        defaults.set(settings.manualISO, forKey: "camera.pro.iso")
        defaults.set(settings.manualExposureDurationSeconds, forKey: "camera.pro.shutter")
        defaults.set(settings.focusControlMode.rawValue, forKey: "camera.pro.focusMode")
        defaults.set(settings.manualFocusPosition, forKey: "camera.pro.focusPosition")
        defaults.set(settings.whiteBalanceControlMode.rawValue, forKey: "camera.pro.whiteBalanceMode")
        defaults.set(settings.whiteBalanceTemperature, forKey: "camera.pro.temperature")
        defaults.set(settings.whiteBalanceTint, forKey: "camera.pro.tint")
        defaults.set(settings.frontScreenLightEnabled, forKey: "camera.frontScreenLight")
        defaults.set(settings.photoResolution.rawValue, forKey: "camera.photo.resolution")
        defaults.set(settings.photoResolutionAutomatic, forKey: "camera.photo.resolutionAutomatic")
        defaults.set(settings.overlayShowsGrid, forKey: "camera.overlay.showsGrid")
        defaults.set(settings.overlayShowsPhoto, forKey: "camera.overlay.showsPhoto")
        defaults.set(settings.horizonFixedCropAngle.rawValue, forKey: "camera.horizon.fixedCropAngle")
        defaults.set(settings.videoHorizonAutoFit, forKey: "camera.horizon.videoAutoFit")
        defaults.set(settings.videoPerformancePolicy.rawValue, forKey: "camera.video.performancePolicy")
        defaults.set(settings.videoEncodingQuality.rawValue, forKey: "camera.video.encodingQuality")
        defaults.set(settings.dualEncoderTopology.rawValue, forKey: "camera.video.encoderTopology")
        defaults.set(settings.multiCamProcessingMode.rawValue, forKey: "camera.video.multiCamProcessingMode")
        defaults.set(settings.videoResolution.rawValue, forKey: "camera.video.resolution")
        defaults.set(settings.frameRate, forKey: "camera.video.frameRate")
        defaults.set(settings.dualFrontVideoResolution.rawValue, forKey: "camera.video.dual.front.resolution")
        defaults.set(settings.dualFrontFrameRate, forKey: "camera.video.dual.front.frameRate")
        defaults.set(settings.dualBackVideoResolution.rawValue, forKey: "camera.video.dual.back.resolution")
        defaults.set(settings.dualBackFrameRate, forKey: "camera.video.dual.back.frameRate")
        defaults.set(settings.dualFrontLensID, forKey: "camera.video.dual.front.lensID")
        if let dualBackLensID = settings.dualBackLensID {
            defaults.set(dualBackLensID, forKey: "camera.video.dual.back.lensID")
        } else {
            defaults.removeObject(forKey: "camera.video.dual.back.lensID")
        }
        defaults.set(settings.timeLapseIntervalSeconds, forKey: "camera.timeLapse.interval")
        defaults.set(settings.photoIntervalSeconds, forKey: "camera.photo.interval")
        defaults.set(settings.videoCaptureFraming.rawValue, forKey: "camera.video.captureFraming")
        defaults.set(
            settings.locationTaggingEnabled,
            forKey: "camera.metadata.locationTagging"
        )
        defaults.set(settings.photoStampDate, forKey: "camera.photo.stamp.date")             // STAMP1101
        defaults.set(settings.photoStampCamera, forKey: "camera.photo.stamp.camera")
        defaults.set(settings.photoStampPlace, forKey: "camera.photo.stamp.place")
        defaults.set(settings.rideHUDEnabled, forKey: "camera.rideHUD.enabled")
        defaults.set(settings.videoRideHUDEnabled, forKey: "camera.video.rideHUD.enabled")   // REALTIME1116
        defaults.set(settings.rideHUDStyle.rawValue, forKey: "camera.rideHUD.style")
        defaults.set(
            settings.rideHUDDerivedOutput.rawValue,
            forKey: "camera.rideHUD.derivedOutput"
        )
        defaults.set(
            settings.outputStoragePolicy.rawValue,
            forKey: "camera.output.storagePolicy"
        )
        defaults.set(
            settings.savePerRouteWAV,
            forKey: "camera.audio.savePerRouteWAV"
        )
        defaults.set(settings.videoContainer.rawValue, forKey: "camera.save.videoContainer")
        defaults.set(settings.savesPhotoAsPNG, forKey: "camera.save.photoPNG")
        defaults.set(settings.naturalPhotoChoice ?? false, forKey: "camera.photo.natural")
        defaults.set(settings.naturalKeepsDNGChoice ?? false, forKey: "camera.photo.naturalKeepsDNG")
        if let amount = settings.naturalLuminanceNRChoice {
            defaults.set(amount, forKey: "camera.photo.naturalLuminanceNR")
        } else {
            defaults.removeObject(forKey: "camera.photo.naturalLuminanceNR")
        }
        defaults.set(settings.effectiveMicrophoneMode.rawValue, forKey: "camera.audio.microphoneMode")
        defaults.set(settings.voiceClearEnabled, forKey: "camera.audio.voiceClear")
        defaults.set(settings.horizonLockMode.rawValue, forKey: "camera.video.horizonLockMode")
        // UIMIN1017A: this used to be removed on every save, which threw the
        // user's choice away one launch later. The video aspect stays derived
        // from the chosen raster, so only the still aspect is stored.
        defaults.set(settings.photoAspectRatio.rawValue, forKey: "camera.photo.aspectRatio")
        defaults.removeObject(forKey: "camera.aspectRatio")
    }

    static let modeVideoFormatMemoryKey = "camera.video.modeFormats"
    static let videoAspectRatioKey = "camera.video.aspectRatio"

    static func saveVideoAspectRatio(_ aspect: CameraAspectRatio, defaults: UserDefaults = .standard) {
        guard shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) else { return }
        defaults.set(aspect.rawValue, forKey: videoAspectRatioKey)
    }

    /// Per-(mode, camera position, lens) key for the format memory so each
    /// mode AND each camera remembers its own resolution/frame-rate instead of
    /// carrying one value across camera swaps.
    static func modeCameraMemoryKey(for settings: ShotGuideCaptureSettings) -> String {
        modeCameraMemoryKey(
            mode: settings.mode,
            position: settings.position,
            lensID: settings.lensID
        )
    }

    static func modeCameraMemoryKey(
        mode: CameraMode,
        position: CameraLensPosition,
        lensID: String?
    ) -> String {
        "\(mode.rawValue)|\(position.rawValue)|\(lensID ?? "auto")"
    }

    nonisolated static func preferredDefaultVideoFormat(
        in capability: CaptureCapability,
        hdrEnabled: Bool = false,
        aspect: CameraAspectRatio = .sixteenByNine
    ) -> (lensID: String, resolution: CaptureVideoResolution, frameRate: Double)? {
        guard let lens = capability.lenses.first(where: {
            $0.position == .back && $0.kind == .wide && !$0.isVirtualDevice
                && abs($0.nativeZoomFactor - 1) < 0.01
        }) else { return nil }
        let usable = capability.formats.filter {
            $0.deviceID == lens.id && $0.maximumFrameRate.isFinite && $0.maximumFrameRate > 0
                && $0.supportsStandardVideoColor(hdrEnabled: hdrEnabled)
        }
        // UIFMT1020D: prefer rasters that already have the aspect ratio (no post-record crop).
        let native = usable.filter {
            VideoCombinationFormatPolicy.isNativeAspect(width: $0.width, height: $0.height, aspect: aspect)
        }
        guard let format = (native.isEmpty ? usable : native).max(by: {
            let aPixels = Int64($0.width) * Int64($0.height)
            let bPixels = Int64($1.width) * Int64($1.height)
            return aPixels == bPixels
                ? $0.maximumFrameRate < $1.maximumFrameRate
                : aPixels < bPixels
        }) else { return nil }
        return (lens.id, CaptureVideoResolution(width: format.width, height: format.height),
                format.maximumFrameRate)
    }

    static func loadModeVideoFormatMemory(
        defaults: UserDefaults = .standard
    ) -> [String: CameraModeVideoFormatMemory] {
        guard let data = defaults.data(forKey: modeVideoFormatMemoryKey),
              let memory = try? JSONDecoder().decode(
                  [String: CameraModeVideoFormatMemory].self,
                  from: data
              ) else { return [:] }
        return memory
    }

    static func saveModeVideoFormatMemory(
        _ memory: [String: CameraModeVideoFormatMemory],
        defaults: UserDefaults = .standard
    ) {
        guard shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) else { return }
        guard let data = try? JSONEncoder().encode(memory) else { return }
        defaults.set(data, forKey: modeVideoFormatMemoryKey)
    }

    static func loadDualPreviewConfiguration(
        defaults: UserDefaults = .standard
    ) -> MultiCamPreviewConfiguration {
        guard let data = defaults.data(forKey: "camera.multicam.previewConfiguration"),
              let configuration = try? JSONDecoder().decode(
                MultiCamPreviewConfiguration.self,
                from: data
              ) else { return .backMain }
        return configuration
    }

    static func saveDualPreviewConfiguration(
        _ configuration: MultiCamPreviewConfiguration,
        defaults: UserDefaults = .standard
    ) {
        // MAPNEO1002: real-camera UI fixtures must not persist preview settings.
        guard shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) else { return }
        guard let data = try? JSONEncoder().encode(configuration) else { return }
        defaults.set(data, forKey: "camera.multicam.previewConfiguration")
    }

    static func loadDualAspectPreviewConfiguration(
        defaults: UserDefaults = .standard
    ) -> DualAspectPreviewConfiguration {
        guard let data = defaults.data(forKey: "camera.dualAspect.previewConfiguration"),
              let configuration = try? JSONDecoder().decode(
                DualAspectPreviewConfiguration.self,
                from: data
              ) else {
            return DualAspectPreviewConfiguration(
                verticalResolution: .automatic, horizontalResolution: .automatic,
                verticalFrameRate: 0, horizontalFrameRate: 0
            )
        }
        var restored = configuration
        if restored.verticalOrientation == .landscapeRight,
           restored.horizontalOrientation == .portraitUpsideDown,
           defaults.string(forKey: "camera.multicam.rotation.front") == nil,
           defaults.string(forKey: "camera.multicam.rotation.back") == nil {
            restored.verticalOrientation = .portrait
            restored.horizontalOrientation = .landscapeRight
        }
        // DALAND1108: a box saved as Auto keeps no turn. iPhone 18 kept a 270° Horizontal turn while the
        // rotation menu showed Auto, which laid the back camera on its side.
        if defaults.string(forKey: "camera.multicam.rotation.front") ?? "auto" == "auto" {
            restored.verticalOrientation = .portrait
        }
        if defaults.string(forKey: "camera.multicam.rotation.back") ?? "auto" == "auto" {
            restored.horizontalOrientation = .landscapeRight
        }
        return restored
    }

    static func saveDualAspectPreviewConfiguration(
        _ configuration: DualAspectPreviewConfiguration,
        defaults: UserDefaults = .standard
    ) {
        // MAPNEO1002: real-camera UI fixtures must not persist preview settings.
        guard shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) else { return }
        guard let data = try? JSONEncoder().encode(configuration) else { return }
        defaults.set(data, forKey: "camera.dualAspect.previewConfiguration")
    }
}

/// RECSESS1126 (owner decision 2026-11-26): the camera a runtime error falls back to (Photo, rear
/// camera, Live Photo off) is for this run only; the next launch returns to the user's choice. The
/// hold ends as soon as the user changes the mode, the camera or Live Photo.
struct CameraRecoveryHold: Equatable {
    private(set) var chosen: ShotGuideCaptureSettings
    let fallback: ShotGuideCaptureSettings

    /// Nil when the recovery keeps the same camera selection, so there is nothing to hold.
    init?(chosen: ShotGuideCaptureSettings, fallback: ShotGuideCaptureSettings) {
        guard chosen.mode != fallback.mode || chosen.position != fallback.position
                || chosen.lensID != fallback.lensID
                || chosen.livePhotoEnabled != fallback.livePhotoEnabled else { return nil }
        self.chosen = chosen
        self.fallback = fallback
    }

    /// The lens and the format are not compared: the fallback start picks them on its own.
    func isActive(for current: ShotGuideCaptureSettings) -> Bool {
        current.mode == fallback.mode && current.position == fallback.position
            && current.livePhotoEnabled == fallback.livePhotoEnabled
    }

    /// A format picked while the fallback runs is the user's choice now; the camera selection stays held.
    mutating func adoptFormatChange(from previous: ShotGuideCaptureSettings, to updated: ShotGuideCaptureSettings) {
        if updated.videoResolution != previous.videoResolution { chosen.videoResolution = updated.videoResolution }
        if updated.frameRate != previous.frameRate { chosen.frameRate = updated.frameRate }
        if updated.aspectRatio != previous.aspectRatio { chosen.aspectRatio = updated.aspectRatio }
    }

    /// `current` with the user's camera selection, so other preferences changed meanwhile are kept.
    func settingsToPersist(_ current: ShotGuideCaptureSettings) -> ShotGuideCaptureSettings {
        var result = current
        result.mode = chosen.mode
        result.position = chosen.position
        result.lensID = chosen.lensID
        result.livePhotoEnabled = chosen.livePhotoEnabled
        result.videoResolution = chosen.videoResolution
        result.frameRate = chosen.frameRate
        result.aspectRatio = chosen.aspectRatio
        return result
    }
}
