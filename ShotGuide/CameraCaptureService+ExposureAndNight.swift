@preconcurrency import AVFoundation
import AudioToolbox
import BokkiEncoderCore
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
    /// Applies the package bitrate/profile plan to AVFoundation's recommended settings.
    func qualityAdjustedVideoSettings(
        _ base: [String: Any],
        codec: CaptureVideoCodec,
        settings: ShotGuideCaptureSettings
    ) -> [String: Any] {
        let policyCodec: VideoEncodingQualityPolicy.Codec
        switch codec {
        case .h264: policyCodec = .h264
        case .hevc: policyCodec = .hevc
        case .proRes422: policyCodec = .proRes422
        case .av1Experimental: policyCodec = .av1Experimental
        }
        let width = (base[AVVideoWidthKey] as? NSNumber)?.intValue ?? 0
        let height = (base[AVVideoHeightKey] as? NSNumber)?.intValue ?? 0
        let compression = (base[AVVideoCompressionPropertiesKey] as? [String: Any]) ?? [:]
        let recommended = (compression[AVVideoAverageBitRateKey] as? NSNumber)?.intValue ?? 0
        guard let plan = VideoEncodingQualityPolicy.plan(
            for: policyCodec,
            width: width,
            height: height,
            requestedFrameRate: Double(settings.frameRate),
            recommendedAverageBitRate: recommended,
            hdrEnabled: settings.hdrEnabled,
            mode: settings.mode
        ) else { return base }

        var adjustedCompression = compression
        adjustedCompression[AVVideoAverageBitRateKey] = NSNumber(value: plan.appliedAverageBitRate)
        if plan.appliesHEVCMain10Profile {
            adjustedCompression[AVVideoProfileLevelKey] = EncoderProfile.profileLevel(codec: .hevc, tenBit: true)
        }
        var result = base
        result[AVVideoCompressionPropertiesKey] = adjustedCompression
        CameraDiagnostics.shared.record("camera_video_bitrate_applied", fields: [
            "codec": String(describing: codec),
            "width": String(width),
            "height": String(height),
            "fps": String(format: "%.0f", plan.frameRate),
            "recommended_bitrate": String(plan.recommendedAverageBitRate),
            "target_bitrate": String(plan.appliedAverageBitRate),
            "hdr": String(plan.wantsHDR)
        ])
        return result
    }

    func restoreIdlePreviewConfiguration(for settings: ShotGuideCaptureSettings) {
        if settings.mode == .slowMotion {
            do {
                try configureSession(for: settings)
            } catch {
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "camera_preview_configuration_restore_failed",
                    fields: ["mode": settings.mode.rawValue]
                )
            }
            return
        }
        guard let device = currentVideoInput?.device else { return }
        do {
            try configureDevice(device, for: settings)
        } catch {
            CameraDiagnostics.shared.record(
                error: error,
                event: "camera_preview_frame_rate_restore_failed",
                fields: ["mode": settings.mode.rawValue]
            )
        }
    }

    /// A still capture can be requested immediately after a session/zoom or
    /// lens change. Let the public camera controls finish their AF/AE settle
    /// window first; otherwise close subjects are frequently captured during
    /// focus travel even though the preview settles a moment later.
    /// Returns whether it had to wait.
    func settleFocusAndExposure(for settings: ShotGuideCaptureSettings) async throws -> Bool {
        guard settings.mode.isPhotoMode,
              let device = currentVideoInput?.device else { return false }

        let maximumWaits = 16
        for waits in 0..<maximumWaits {
            try Task.checkCancellation()
            guard device.isAdjustingFocus || device.isAdjustingExposure else { return waits > 0 }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        return true
    }

    func adaptHorizonLowLightExposure(deviceID: String, sharpLimit: Double) {
        guard let device = currentVideoInput?.device, device.uniqueID == deviceID,
              currentSettings.singleCameraMode == .video, currentSettings.horizonLockMode.isEnabled,
              currentSettings.exposureControlMode == .automatic, !currentSettings.focusExposureLocked else { return }
        let format = device.activeFormat
        let frameDuration = CMTimeGetSeconds(device.activeVideoMinFrameDuration)
        let relaxedLimit = min(frameDuration.isFinite && frameDuration > 0 ? frameDuration : 1.0 / 30,
                               CMTimeGetSeconds(format.maxExposureDuration))
        guard relaxedLimit > sharpLimit else { return }
        // ISO the scene would need at the sharp limit; hysteresis avoids flapping
        // because relaxing lengthens exposure and drops the live ISO.
        let sharpEquivalentISO = device.iso * Float(CMTimeGetSeconds(device.exposureDuration) / sharpLimit)
        let relax: Bool
        if horizonLowLightRelaxed {
            relax = sharpEquivalentISO >= format.maxISO * 0.6
        } else {
            relax = device.iso >= format.maxISO * 0.95
        }
        guard relax != horizonLowLightRelaxed, (try? device.lockForConfiguration()) != nil else { return }
        let limit = relax ? relaxedLimit : sharpLimit
        // RELREVIEW1122: clamped on the CMTime (EXPCLAMP1121); the rounded seconds could pass the format's maximum.
        device.activeMaxExposureDuration = CameraCaptureService.exposureDuration(seconds: limit, in: device.activeFormat)
        device.unlockForConfiguration()
        horizonLowLightRelaxed = relax
        CameraDiagnostics.shared.record("horizon_low_light_exposure_limit", fields: [
            "relaxed": String(relax), "applied_limit_seconds": String(limit),
            "iso": String(device.iso), "max_iso": String(format.maxISO),
            "sharp_equivalent_iso": String(sharpEquivalentISO), "device": device.uniqueID
        ])
    }

    /// Night changes only automatic exposure. Manual and locked exposure are the user's.
    static func nightAdjustmentsAllowed(_ settings: ShotGuideCaptureSettings) -> Bool {
        settings.exposureControlMode == .automatic && !settings.focusExposureLocked
    }

    func startNightSceneMonitorIfNeeded() {
        guard nightSceneTask == nil else { return }
        nightSceneTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: NightScenePolicy.sampleInterval)
                await self?.evaluateNightScene()
            }
        }
    }

    func cancelNightSceneMonitor() {
        nightSceneTask?.cancel()
        nightSceneTask = nil
        nightSceneState = NightScenePolicy.State()
        nightExposureBaseline = nil
    }

    /// Lengthens the auto-exposure ceiling to the frame interval while night is active and
    /// restores it afterwards. The caller holds the device configuration lock.
    func applyNightExposureCeiling(
        _ device: AVCaptureDevice,
        eligible: Bool,
        sharpnessPriority: Bool
    ) {
        if let baseline = nightExposureBaseline, baseline.format !== device.activeFormat {
            // A format change already reset the ceiling to that format's default.
            nightExposureBaseline = nil
        }
        guard !sharpnessPriority else {
            nightExposureBaseline = nil
            return
        }
        guard eligible else {
            if let baseline = nightExposureBaseline {
                device.activeMaxExposureDuration = baseline.duration
                nightExposureBaseline = nil
            }
            return
        }
        let baselineSeconds = CMTimeGetSeconds(nightExposureBaseline?.duration ?? device.activeMaxExposureDuration)
        guard let ceiling = NightScenePolicy.maximumExposureDuration(
            isNight: true,
            frameDurationSeconds: CMTimeGetSeconds(device.activeVideoMinFrameDuration),
            baselineSeconds: baselineSeconds,
            formatMinimumSeconds: CMTimeGetSeconds(device.activeFormat.minExposureDuration),
            formatMaximumSeconds: CMTimeGetSeconds(device.activeFormat.maxExposureDuration)
        ) else { return }
        if nightExposureBaseline == nil {
            nightExposureBaseline = (device.activeFormat, device.activeMaxExposureDuration)
        }
        // RELREVIEW1122: clamped on the CMTime (EXPCLAMP1121); the rounded seconds could pass the format's maximum.
        device.activeMaxExposureDuration = CameraCaptureService.exposureDuration(seconds: ceiling, in: device.activeFormat)
    }

    private func evaluateNightScene() {
        guard let device = currentVideoInput?.device else { return }
        // A brightness step in the middle of a take is worse than a late switch.
        guard !movieOutput.isRecording else { return }
        let settings = currentSettings
        guard Self.nightAdjustmentsAllowed(settings) else {
            if nightSceneState.isNight { applyNightTransition(to: NightScenePolicy.State(), device: device, ev100: nil) }
            return
        }
        let ev100 = NightScenePolicy.sceneEV100(NightSceneMeasurement(
            iso: Double(device.iso),
            exposureDurationSeconds: CMTimeGetSeconds(device.exposureDuration),
            lensAperture: Double(device.lensAperture),
            appliedExposureBias: Double(device.exposureTargetBias)
        ))
        let next = NightScenePolicy.update(nightSceneState, ev100: ev100)
        guard next.isNight != nightSceneState.isNight else {
            nightSceneState = next
            return
        }
        applyNightTransition(to: next, device: device, ev100: ev100)
    }

    private func applyNightTransition(to next: NightScenePolicy.State, device: AVCaptureDevice, ev100: Double?) {
        nightSceneState = next
        let settings = currentSettings
        guard (try? device.lockForConfiguration()) != nil else { return }
        let allowed = Self.nightAdjustmentsAllowed(settings)
        if allowed, device.exposureMode == .continuousAutoExposure {
            let bias = Float(NightScenePolicy.exposureBias(
                userBias: Double(settings.exposureBias),
                isNight: next.isNight,
                minimum: Double(device.minExposureTargetBias),
                maximum: Double(device.maxExposureTargetBias)
            ))
            device.setExposureTargetBias(bias, completionHandler: nil)
        }
        let sharpnessPriority = settings.singleCameraMode == .video && settings.horizonLockMode.isEnabled
            && settings.exposureControlMode == .automatic && !settings.focusExposureLocked
        applyNightExposureCeiling(device, eligible: next.isNight && allowed, sharpnessPriority: sharpnessPriority)
        device.unlockForConfiguration()
        CameraDiagnostics.shared.record("night_scene_mode_changed", fields: [
            "is_night": String(next.isNight),
            "mode": settings.mode.rawValue,
            "scene_ev100": ev100.map { String(format: "%.2f", $0) } ?? "none",
            "approx_lux": ev100.map { String(format: "%.1f", NightScenePolicy.approximateLux(ev100: $0)) } ?? "none",
            "iso": String(device.iso),
            "exposure_seconds": String(CMTimeGetSeconds(device.exposureDuration)),
            "lens_aperture": String(device.lensAperture),
            "target_bias": String(device.exposureTargetBias),
            "max_exposure_seconds": String(CMTimeGetSeconds(device.activeMaxExposureDuration)),
            "low_light_boost_enabled": String(device.isLowLightBoostEnabled),
            "device": device.uniqueID
        ])
    }

    func recordHorizonExposureReadback(deviceID: String, limit: Double) {
        guard let device = currentVideoInput?.device, device.uniqueID == deviceID,
              currentSettings.singleCameraMode == .video, currentSettings.horizonLockMode.isEnabled,
              currentSettings.exposureControlMode == .automatic, !currentSettings.focusExposureLocked,
              abs(CMTimeGetSeconds(device.activeMaxExposureDuration) - limit) < 0.000001 else { return }
        CameraDiagnostics.shared.record("horizon_sharpness_exposure_readback", fields: [
            "applied_limit_seconds": String(CMTimeGetSeconds(device.activeMaxExposureDuration)),
            "actual_seconds": String(CMTimeGetSeconds(device.exposureDuration)),
            "iso": String(device.iso), "adjusting_exposure": String(device.isAdjustingExposure),
            "device": device.uniqueID
        ])
    }

    func configureAutomaticMacro(
        for device: AVCaptureDevice,
        prioritizesRequestedPhysicalLens: Bool
    ) {
        // MACAUT1008: allow SDK-managed close focus without a user-visible switch.
        CameraMacroFocusControl.applyToLockedDevice(device,
            prioritizesPhysicalLens: prioritizesRequestedPhysicalLens)
        CameraDiagnostics.shared.record("camera_macro_focus_applied", fields: [
            "enabled": "true", "device_type": device.deviceType.rawValue,
            "focus_range": String(device.autoFocusRangeRestriction.rawValue),
            "switching_behavior": String(device.primaryConstituentDeviceSwitchingBehavior.rawValue)
        ])
    }

    func configureModeSpecificCapture(
        for settings: ShotGuideCaptureSettings,
        device: AVCaptureDevice,
        preparesRecording: Bool,
        cinematicFormat: AVCaptureDevice.Format?,
        videoFormatInventory: CameraVideoFormatInventory?,
        preflightedVideoFormatSelection: NativeVideoFormatSelection?
    ) throws {
        guard let input = currentVideoInput else { throw CaptureError.notConfigured }

        configuredCaptureFrameRate = 0
        let preferredFormat: AVCaptureDevice.Format?
        switch settings.singleCameraMode {
        case .photo, .multiPhoto:
            // NATRAW1121: a hand-picked format can lack Bayer RAW (iPhone 11 Pro 1x offered none);
            // the session's photo preset picks one that has it, as the calibration capture found.
            preferredFormat = settings.wantsNaturalPhoto
                ? nil : preferredPhotoFormat(for: device, requiresDepth: false, settings: settings)
        case .pano:
            preferredFormat = preferredPanoramaFormat(for: device)
        case .portrait:
            preferredFormat = preferredPhotoFormat(for: device, requiresDepth: true, settings: settings)
        case .video:
            if let preflightedVideoFormatSelection {
                preferredFormat = preflightedVideoFormatSelection.selectedFormat
            } else if let videoFormatInventory {
                preferredFormat = preferredVideoFormatSelection(
                    settings: settings,
                    nativeFormats: videoFormatInventory.nativeFormats,
                    formatFacts: videoFormatInventory.formatFacts
                ).selectedFormat
            } else {
                preferredFormat = preferredVideoFormat(for: device, settings: settings)
            }
        case .timeLapse, .dualAspect, .creator:
            preferredFormat = preferredVideoFormat(for: device, settings: settings)
        case .cinematic:
            preferredFormat = cinematicFormat
        case .spatialVideo:
            preferredFormat = preferredSpatialVideoFormat(for: device, settings: settings)
        case .slowMotion:
            let inventory = videoFormatInventory ?? CameraVideoFormatInventory(device: device)
            let nativeFormats = inventory.nativeFormats
            let formatFacts = inventory.formatFacts
            let selection = VideoModeFormatSelectionPolicy.selectSlowMotion(
                from: formatFacts,
                requestedFrameRate: settings.frameRate,
                requiresFullSensorFormat: settings.videoResolution
                    == CaptureVideoResolution(width: 4_032, height: 3_024)
            )
            let selectedFormat = selection.flatMap { selection -> AVCaptureDevice.Format? in
                guard nativeFormats.indices.contains(selection.deviceOrder) else { return nil }
                return nativeFormats[selection.deviceOrder]
            }
            configuredCaptureFrameRate = selection?.effectiveFrameRate ?? 0
            if preparesRecording {
                preferredFormat = selectedFormat
            } else {
                var previewSettings = settings
                previewSettings.frameRate = min(max(settings.frameRate, 1), 30)
                preferredFormat = preferredVideoFormatSelection(
                    settings: previewSettings,
                    nativeFormats: nativeFormats,
                    formatFacts: formatFacts
                ).selectedFormat ?? selectedFormat
            }
        case .spatialPhoto, .dualCapture:
            throw CaptureError.unsupported(settings.mode.rawValue)
        }

        if settings.singleCameraMode == .video || settings.mode == .cinematic || settings.mode == .spatialVideo || settings.mode == .slowMotion,
           preferredFormat == nil {
            throw CaptureError.unsupported(settings.mode.rawValue)
        }

        if settings.mode.requiresVideoRecording,
           VideoFormatSelectionPolicy.requiresExactFullSensorVideoFormat(
               width: settings.videoResolution.width,
               height: settings.videoResolution.height,
               for: settings.mode
           ) {
            // The 4032×3024 full-sensor video format is a best-effort request,
            // NOT a hard requirement. Throwing here blocked returning to Video
            // whenever that exact format+fps was unavailable (e.g. the photo
            // 4:3 resolution had been carried into videoResolution) — the user
            // got stuck unable to switch back to Video. Instead, keep the
            // preferred format if it matches, otherwise fall through and let the
            // normal format selection below pick the best available video
            // format. Only the frame-rate application changes, never a throw.
            let matchesFullSensor: Bool = {
                guard let preferredFormat else { return false }
                let d = CMVideoFormatDescriptionGetDimensions(preferredFormat.formatDescription)
                return d.width == 4_032 && d.height == 3_024
            }()
            if !matchesFullSensor {
                CameraDiagnostics.shared.record("video_full_sensor_format_fallback", fields: [
                    "requested": "4032x3024",
                    "mode": settings.mode.rawValue,
                    "frame_rate": String(settings.frameRate)
                ])
            }
        }

        if input.isCinematicVideoCaptureEnabled, settings.mode != .cinematic {
            input.isCinematicVideoCaptureEnabled = false
        }

        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        UltraWideGeometricCorrection.applyWhileLocked(device)
        if UltraWideGeometricCorrection.containsUltraWide(device) {
            var fields = UltraWideGeometricCorrection.diagnosticFields(for: device)
            fields["device_type"] = device.deviceType.rawValue
            fields["graph"] = "single"
            CameraDiagnostics.shared.record("ultrawide_geometric_correction", fields: fields)
        }

        if let preferredFormat {
            device.activeFormat = preferredFormat
            UltraWideGeometricCorrection.applyWhileLocked(device)
            if settings.singleCameraMode == .video
                || settings.mode == .timeLapse
                || settings.mode == .dualAspect
                || settings.mode == .creator,
               let appliedFrameRate = VideoFormatSelectionPolicy.nearestSupportedFrameRate(
                   requested: settings.frameRate,
                   ranges: preferredFormat.videoSupportedFrameRateRanges.map {
                       CameraDeviceFrameRateRange(
                           minimumFrameRate: $0.minFrameRate,
                           maximumFrameRate: $0.maxFrameRate
                       )
                   }
               ) {
                configuredCaptureFrameRate = appliedFrameRate
            }
            if settings.mode.requiresVideoRecording {
                let dimensions = CMVideoFormatDescriptionGetDimensions(preferredFormat.formatDescription)
                let appliedResolution = CaptureVideoResolution(
                    width: Int(dimensions.width),
                    height: Int(dimensions.height)
                )
                var fields = [
                    "device": device.uniqueID,
                    "device_type": device.deviceType.rawValue,
                    "requested_resolution": settings.videoResolution.rawValue,
                    "applied_resolution": appliedResolution.rawValue,
                    "requested_frame_rate": String(settings.frameRate),
                    "supported_color_spaces": preferredFormat.supportedColorSpaces
                        .map { String($0.rawValue) }.joined(separator: ","),
                    "active_color_space_before_configuration": String(device.activeColorSpace.rawValue),
                    "pixel_format": String(CMFormatDescriptionGetMediaSubType(preferredFormat.formatDescription)),
                    "fallback_reason": appliedResolution == settings.videoResolution
                        || settings.videoResolution.isAutomatic
                        ? "none"
                        : "exact_format_unavailable"
                ]
                if configuredCaptureFrameRate > 0 {
                    fields["applied_frame_rate"] = String(configuredCaptureFrameRate)
                    if abs(configuredCaptureFrameRate - settings.frameRate) > 0.1 {
                        fields["fallback_reason"] = fields["fallback_reason"] == "none"
                            ? "frame_rate_unavailable"
                            : "exact_format_unavailable+frame_rate_unavailable"
                    }
                }
                CameraDiagnostics.shared.record("video_format_applied", fields: fields)
            }
        }

        if settings.mode == .slowMotion,
           configuredCaptureFrameRate > 0,
           let preferredFormat {
            currentSettings.frameRate = configuredCaptureFrameRate
            let dimensions = CMVideoFormatDescriptionGetDimensions(preferredFormat.formatDescription)
            CameraDiagnostics.shared.record("slow_motion_format_selected", fields: [
                "device": device.uniqueID,
                "device_type": device.deviceType.rawValue,
                "width": String(dimensions.width),
                "height": String(dimensions.height),
                "phase": preparesRecording ? "recording" : "preview",
                "requested_fps": String(max(120, settings.frameRate)),
                "applied_fps": String(
                    preparesRecording ? configuredCaptureFrameRate : min(configuredCaptureFrameRate, 30)
                ),
                "session_preset": session.sessionPreset.rawValue
            ])
        }

        if settings.mode == .pano,
           let preferredFormat {
            let dimensions = CMVideoFormatDescriptionGetDimensions(preferredFormat.formatDescription)
            CameraDiagnostics.shared.record("panorama_format_selected", fields: [
                "device": device.uniqueID,
                "width": String(dimensions.width),
                "height": String(dimensions.height),
                "max_fps": String(
                    preferredFormat.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
                )
            ])
        }

        if settings.mode == .cinematic {
            guard input.isCinematicVideoCaptureSupported else {
                CameraDiagnostics.shared.record("cinematic_input_rejected", fields: [
                    "device": device.uniqueID,
                    "device_type": device.deviceType.rawValue,
                    "format": formatDescription(device.activeFormat),
                    "session_preset": session.sessionPreset.rawValue
                ])
                throw CaptureError.unsupported("Cinematic video")
            }
            if let range = device.activeFormat.videoFrameRateRangeForCinematicVideo {
                let requestedFrameRate = settings.frameRate > 0 ? settings.frameRate : range.maxFrameRate
                configuredCaptureFrameRate = min(
                    max(requestedFrameRate, range.minFrameRate),
                    range.maxFrameRate
                )
                currentSettings.frameRate = configuredCaptureFrameRate
                let cinematicSwitchovers = device.virtualDeviceSwitchOverVideoZoomFactors
                    .map(\.stringValue)
                    .joined(separator: ",")
                let cinematicConstituents = device.constituentDevices
                    .map { $0.deviceType.rawValue }
                    .joined(separator: ",")
                let cinematicFormat = device.activeFormat
                let cinematicMinZoom = cinematicFormat.videoMinZoomFactorForCinematicVideo
                let cinematicMaxZoom = cinematicFormat.videoMaxZoomFactorForCinematicVideo
                var diagnosticFields: [String: String] = [:]
                diagnosticFields["device"] = device.uniqueID
                diagnosticFields["device_type"] = device.deviceType.rawValue
                diagnosticFields["format"] = formatDescription(cinematicFormat)
                diagnosticFields["cinematic_fps_min"] = String(range.minFrameRate)
                diagnosticFields["cinematic_fps_max"] = String(range.maxFrameRate)
                diagnosticFields["requested_fps"] = String(requestedFrameRate)
                diagnosticFields["applied_fps"] = String(configuredCaptureFrameRate)
                diagnosticFields["session_preset"] = session.sessionPreset.rawValue
                diagnosticFields["display_zoom_multiplier"] = String(
                    describing: device.displayVideoZoomFactorMultiplier
                )
                diagnosticFields["cinematic_zoom_min_hardware"] = String(describing: cinematicMinZoom)
                diagnosticFields["cinematic_zoom_max_hardware"] = String(describing: cinematicMaxZoom)
                diagnosticFields["virtual_switchovers_hardware"] = cinematicSwitchovers
                diagnosticFields["constituent_types"] = cinematicConstituents
                CameraDiagnostics.shared.record(
                    "cinematic_format_selected",
                    fields: diagnosticFields
                )
            }
            metadataOutput.metadataObjectTypes = metadataOutput.requiredMetadataObjectTypesForCinematicVideoCapture
            input.isCinematicVideoCaptureEnabled = true
            let format = device.activeFormat
            input.simulatedAperture = min(
                max(settings.simulatedAperture, format.minSimulatedAperture),
                format.maxSimulatedAperture
            )
            CameraDiagnostics.shared.record("cinematic_capture_enabled", fields: [
                "metadata_types": String(metadataOutput.metadataObjectTypes.count),
                "simulated_aperture": String(input.simulatedAperture)
            ])
        }
    }

    /// APRPOR1017A: iOS 27 physical aperture range on this format (false on earlier systems).
    static func formatHasVariableAperture(_ format: AVCaptureDevice.Format) -> Bool {
        guard #available(iOS 27, *) else { return false }
        return format.minLensAperture.isFinite && format.maxLensAperture.isFinite
            && format.minLensAperture > 0 && format.maxLensAperture > format.minLensAperture + 0.01
    }

    private func preferredPhotoFormat(
        for device: AVCaptureDevice,
        requiresDepth: Bool,
        settings: ShotGuideCaptureSettings
    ) -> AVCaptureDevice.Format? {
        let nativeFormats = device.formats
        let requestedDimensions = settings.photoResolution.dimensions
        let facts = nativeFormats.enumerated().map { deviceOrder, format in
            let preview = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return StillPhotoFormatFacts(
                deviceOrder: deviceOrder,
                previewWidth: Int(preview.width),
                previewHeight: Int(preview.height),
                frameRateRanges: format.videoSupportedFrameRateRanges.map {
                    StillModeFrameRateRange(minimum: $0.minFrameRate, maximum: $0.maxFrameRate)
                },
                supportedPhotoDimensions: format.supportedMaxPhotoDimensions.map {
                    StillPhotoDimensions(width: Int($0.width), height: Int($0.height))
                },
                supportsDepth: !format.supportedDepthDataFormats.isEmpty,
                isHighPhotoQualitySupported: format.isHighPhotoQualitySupported,
                isHighestPhotoQualitySupported: format.isHighestPhotoQualitySupported,
                supportsVariableAperture: Self.formatHasVariableAperture(format)
            )
        }
        guard let selection = StillModeFormatSelectionPolicy.selectPhotoFormatDeviceOrder(
            from: facts,
            requestedDimensions: StillPhotoDimensions(
                width: Int(requestedDimensions.width),
                height: Int(requestedDimensions.height)
            ),
            requiresDepth: requiresDepth
        ), nativeFormats.indices.contains(selection) else {
            return nil
        }
        // APRPOR1017A: why a mode shows HW or SW aperture. Counts only, no identifiers.
        let candidates = facts.filter { !requiresDepth || $0.supportsDepth }
        CameraDiagnostics.shared.record("photo_format_aperture_selection", fields: [
            "mode": settings.mode.rawValue,
            "requires_depth": String(requiresDepth),
            "formats": String(facts.count),
            "candidates": String(candidates.count),
            "candidates_variable_aperture": String(candidates.filter(\.supportsVariableAperture).count),
            "all_variable_aperture": String(facts.filter(\.supportsVariableAperture).count),
            "selected_variable_aperture": String(facts.first { $0.deviceOrder == selection }?.supportsVariableAperture ?? false),
            "selected_highest_quality": String(facts.first { $0.deviceOrder == selection }?.isHighestPhotoQualitySupported ?? false)
        ])
        return nativeFormats[selection]
    }

    private func preferredPanoramaFormat(for device: AVCaptureDevice) -> AVCaptureDevice.Format? {
        let nativeFormats = device.formats
        let facts = nativeFormats.enumerated().map { deviceOrder, format in
            let preview = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return PanoramaFormatFacts(
                deviceOrder: deviceOrder,
                previewWidth: Int(preview.width),
                previewHeight: Int(preview.height),
                frameRateRanges: format.videoSupportedFrameRateRanges.map {
                    StillModeFrameRateRange(minimum: $0.minFrameRate, maximum: $0.maxFrameRate)
                }
            )
        }
        guard let selection = StillModeFormatSelectionPolicy.selectPanoramaFormatDeviceOrder(
            from: facts
        ), nativeFormats.indices.contains(selection) else {
            return nil
        }
        return nativeFormats[selection]
    }

    func preferredVideoFormat(
        for device: AVCaptureDevice,
        settings: ShotGuideCaptureSettings
    ) -> AVCaptureDevice.Format? {
        preferredVideoFormatSelection(for: device, settings: settings).selectedFormat
    }

    /// ACTFMT1027: while Action is on, keep only formats that can be stabilized at the
    /// strongest available rung without changing the aspect ratio or frame rate. Horizon Lock
    /// keeps hardware stabilization off on purpose, so it is left alone.
    private static func actionStabilizationNarrowing(
        _ facts: [CameraDeviceVideoFormatFacts],
        nativeFormats: [AVCaptureDevice.Format],
        settings: ShotGuideCaptureSettings
    ) -> ActionStabilizationFormatPolicy.Narrowing? {
        guard settings.singleCameraMode == .video,
              settings.effectiveVideoStabilizationIntent == .action,
              !settings.horizonLockMode.isEnabled else { return nil }
        let rate = settings.frameRate
        let candidates = facts.compactMap { fact -> ActionStabilizationFormatPolicy.Candidate? in
            guard nativeFormats.indices.contains(fact.deviceOrder) else { return nil }
            let format = nativeFormats[fact.deviceOrder]
            let rungs = VideoModeStabilizationPolicy.actionStabilizationLadder.filter { rung in
                guard let mode = avStabilizationMode(for: rung) else { return false }
                return format.isVideoStabilizationModeSupported(mode)
            }
            return ActionStabilizationFormatPolicy.Candidate(
                deviceOrder: fact.deviceOrder,
                matchesAspect: VideoCombinationFormatPolicy.isNativeAspect(
                    width: fact.width, height: fact.height, aspect: settings.aspectRatio
                ),
                // 0 is the "device maximum" sentinel, which every format satisfies.
                supportsFrameRate: rate <= 0 || fact.frameRateRanges.contains {
                    $0.minimumFrameRate <= rate + 0.01 && rate - 0.01 <= $0.maximumFrameRate
                },
                supportedRungs: Set(rungs)
            )
        }
        return ActionStabilizationFormatPolicy.narrowing(candidates)
    }

    private static func avStabilizationMode(
        for rung: VideoConnectionStabilizationPreference
    ) -> AVCaptureVideoStabilizationMode? {
        switch rung {
        case .standard: return .standard
        case .cinematic: return .cinematic
        case .cinematicExtended: return .cinematicExtended
        case .cinematicExtendedEnhanced:
            if #available(iOS 18.0, *) { return .cinematicExtendedEnhanced }
            return nil
        case .off, .automatic, .previewOptimized, .lowLatency:
            return nil
        }
    }

    func preferredVideoFormatSelection(
        for device: AVCaptureDevice,
        settings: ShotGuideCaptureSettings
    ) -> NativeVideoFormatSelection {
        let nativeFormats = device.formats
        let videoFormats = CameraHardwareDiscovery.videoFormatFacts(from: nativeFormats)
        return preferredVideoFormatSelection(
            settings: settings,
            nativeFormats: nativeFormats,
            formatFacts: videoFormats
        )
    }

    /// 4:2:2 capture formats (`x422`, `xf22`, `422v`, `422f`): the data output offers only ProRes for them.
    private static func isProResOnlyChroma(_ format: AVCaptureDevice.Format) -> Bool {
        let subtype = CMFormatDescriptionGetMediaSubType(format.formatDescription)
        return [
            kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange,
            kCVPixelFormatType_422YpCbCr10BiPlanarFullRange,
            kCVPixelFormatType_422YpCbCr8BiPlanarVideoRange,
            kCVPixelFormatType_422YpCbCr8BiPlanarFullRange
        ].contains(subtype)
    }

    func preferredVideoFormatSelection(
        settings: ShotGuideCaptureSettings,
        nativeFormats: [AVCaptureDevice.Format],
        formatFacts: [CameraDeviceVideoFormatFacts]
    ) -> NativeVideoFormatSelection {
        let target = settings.videoResolution.dimensions
        let request = VideoFormatSelectionRequest(
            targetWidth: target.map { Int($0.width) },
            targetHeight: target.map { Int($0.height) },
            requestedFrameRate: settings.frameRate,
            wantsHDR: settings.hdrEnabled,
            requiresMultiCam: false,
            requiresExactDimensions: VideoFormatSelectionPolicy.requiresExactFullSensorVideoFormat(
                width: settings.videoResolution.width,
                height: settings.videoResolution.height,
                for: settings.mode
            )
        )
        // Resolution/FPS alone can select a Log-only format. Native preview and
        // the ordinary movie path do not apply a Log-to-display conversion.
        // LOGFILM1122: `-camera.video.appleLog YES` in Video wants a format that carries Apple Log. The 4:2:2 `x422`
        // formats (ProRes only on the data output, kept out above for any other codec) and the 4224-wide `btp2` ones
        // have it; the default `420v` formats do not, so the choice is narrowed to them when the device offers any.
        let wantsLog = CameraCaptureColorSpacePolicy.appleLogRequested && settings.mode == .video
        let logOrders = Set(formatFacts.compactMap { facts -> Int? in
            guard nativeFormats.indices.contains(facts.deviceOrder),
                  nativeFormats[facts.deviceOrder].supportedColorSpaces.contains(.appleLog) else { return nil }
            if settings.videoCodec != .proRes422, Self.isProResOnlyChroma(nativeFormats[facts.deviceOrder]) { return nil }
            return facts.deviceOrder
        })
        let narrowToLog = wantsLog && !logOrders.isEmpty
        // REL104HDR (user decision 11/29): when HDR video is requested (and Apple Log is not),
        // narrow candidate formats to those that actually support HLG_BT2020 so an 8-bit sRGB
        // format with `isVideoHDRSupported == true` cannot silently win and record SDR Rec.709.
        let hlgOrders: Set<Int> = (settings.hdrEnabled && !narrowToLog) ? Set(formatFacts.compactMap { facts -> Int? in
            guard nativeFormats.indices.contains(facts.deviceOrder),
                  facts.supportsHDR,
                  nativeFormats[facts.deviceOrder].supportedColorSpaces.contains(.HLG_BT2020) else { return nil }
            if settings.videoCodec != .proRes422, Self.isProResOnlyChroma(nativeFormats[facts.deviceOrder]) { return nil }
            return facts.deviceOrder
        }) : []
        let narrowToHLG = !hlgOrders.isEmpty
        let compatibleFacts = formatFacts.filter { facts in
            if narrowToLog, !logOrders.contains(facts.deviceOrder) { return false }
            if narrowToHLG, !hlgOrders.contains(facts.deviceOrder) { return false }
            guard nativeFormats.indices.contains(facts.deviceOrder) else { return false }
            // ACTCRASH1107 (iPhone 18, 4K Action fell back to a 1920x1440 4:2:2 10-bit format):
            // a 4:2:2 format only offers ProRes on the data output, so an HEVC take could not start.
            if settings.videoCodec != .proRes422,
               Self.isProResOnlyChroma(nativeFormats[facts.deviceOrder]) { return false }
            if settings.singleCameraMode == .video,
               let stabilization = VideoCombinationFormatPolicy.stabilizationMode(for: settings),
               !nativeFormats[facts.deviceOrder].isVideoStabilizationModeSupported(stabilization) { return false }
            if request.requiresMultiCam {
                // An explicit enhanced-microphone format is a contract, not a
                // hint: let the controller offer the supported alternative.
                if let width = request.targetWidth, let height = request.targetHeight,
                   (facts.width != width || facts.height != height) { return false }
                if request.requestedFrameRate > 0,
                   !facts.frameRateRanges.contains(where: {
                       $0.minimumFrameRate <= request.requestedFrameRate
                           && request.requestedFrameRate <= $0.maximumFrameRate
                   }) { return false }
            }
            return CameraCaptureColorSpacePolicy.preferred(
                supported: nativeFormats[facts.deviceOrder].supportedColorSpaces,
                hdrEnabled: settings.hdrEnabled && facts.supportsHDR,
                appleLog: narrowToLog
            ) != nil
        }
        let actionNarrowing = Self.actionStabilizationNarrowing(
            compatibleFacts,
            nativeFormats: nativeFormats,
            settings: settings
        )
        let candidateFacts = actionNarrowing.map { narrowing in
            compatibleFacts.filter { narrowing.deviceOrders.contains($0.deviceOrder) }
        } ?? compatibleFacts
        let selection = VideoFormatSelectionPolicy.select(from: candidateFacts, request: request)
            ?? VideoFormatSelectionPolicy.select(from: candidateFacts, request: VideoFormatSelectionRequest(
                targetWidth: request.targetWidth,
                targetHeight: request.targetHeight,
                requestedFrameRate: request.requestedFrameRate,
                wantsHDR: request.wantsHDR,
                requiresMultiCam: request.requiresMultiCam,
                requiresExactDimensions: false
            ))
        guard let selection,
              nativeFormats.indices.contains(selection.deviceOrder) else {
            return NativeVideoFormatSelection(selectedFormat: nil, formatFacts: formatFacts)
        }
        if let actionNarrowing {
            let selectedDimensions = CMVideoFormatDescriptionGetDimensions(
                nativeFormats[selection.deviceOrder].formatDescription
            )
            CameraDiagnostics.shared.record("action_stabilizable_format_selected", fields: [
                "requested_resolution": settings.videoResolution.rawValue,
                "selected_resolution": "\(selectedDimensions.width)x\(selectedDimensions.height)",
                "aspect": settings.aspectRatio.rawValue,
                "frame_rate": String(settings.frameRate),
                "rung": actionNarrowing.rung.rawValue,
                "candidates": String(actionNarrowing.deviceOrders.count)
            ])
        }
        if compatibleFacts.count != formatFacts.count {
            let selectedDimensions = CMVideoFormatDescriptionGetDimensions(
                nativeFormats[selection.deviceOrder].formatDescription
            )
            CameraDiagnostics.shared.record("video_color_compatible_format_selected", fields: [
                "requested_resolution": settings.videoResolution.rawValue,
                "selected_resolution": "\(selectedDimensions.width)x\(selectedDimensions.height)",
                "excluded_format_count": String(formatFacts.count - compatibleFacts.count),
                "hdr_requested": String(settings.hdrEnabled),
                "apple_log_narrowed": String(narrowToLog)
            ])
        }
        if selection.bestAvailableFrameRate < settings.frameRate - 0.01 {
            // Nothing on this device can reach the requested rate. Record the
            // shortfall so the degradation is observable instead of silent.
            CameraDiagnostics.shared.record("camera_video_format_frame_rate_shortfall", fields: [
                "mode": settings.mode.rawValue,
                "requested_fps": String(settings.frameRate),
                "best_available_fps": String(selection.bestAvailableFrameRate)
            ])
        }
        return NativeVideoFormatSelection(
            selectedFormat: nativeFormats[selection.deviceOrder],
            formatFacts: formatFacts
        )
    }

    func activeVideoFrameRate(for device: AVCaptureDevice) -> Double? {
        let seconds = CMTimeGetSeconds(device.activeVideoMinFrameDuration)
        guard seconds.isFinite, seconds > 0 else { return nil }
        return 1 / seconds
    }

    func cinematicFormatSelectionRequest(
        for device: AVCaptureDevice,
        settings: ShotGuideCaptureSettings
    ) -> CinematicVideoFormatSelectionRequest {
        let target = settings.videoResolution.dimensions
        return CinematicVideoFormatSelectionRequest(
            targetWidth: target.map { Int($0.width) },
            targetHeight: target.map { Int($0.height) },
            requestedFrameRate: settings.frameRate,
            requestedZoomFactor: settings.zoomFactor,
            displayVideoZoomFactorMultiplier: Double(device.displayVideoZoomFactorMultiplier),
            wantsHDR: settings.hdrEnabled
        )
    }

    func preferredCinematicFormat(
        for device: AVCaptureDevice,
        settings: ShotGuideCaptureSettings
    ) -> AVCaptureDevice.Format? {
        let nativeFormats = device.formats
        let formatFacts = CameraHardwareDiscovery.videoFormatFacts(from: nativeFormats)
        let selection = VideoModeFormatSelectionPolicy.selectCinematic(
            from: formatFacts,
            request: cinematicFormatSelectionRequest(for: device, settings: settings)
        )
        guard let selection, nativeFormats.indices.contains(selection) else { return nil }
        return nativeFormats[selection]
    }

    private func preferredSpatialVideoFormat(
        for device: AVCaptureDevice,
        settings: ShotGuideCaptureSettings
    ) -> AVCaptureDevice.Format? {
        let nativeFormats = device.formats
        let formatFacts = CameraHardwareDiscovery.videoFormatFacts(from: nativeFormats)
        let target = settings.videoResolution.dimensions
        let selection = VideoModeFormatSelectionPolicy.selectSpatialVideo(
            from: formatFacts,
            request: SpatialVideoFormatSelectionRequest(
                targetWidth: target.map { Int($0.width) },
                targetHeight: target.map { Int($0.height) },
                prefersLargestRaster: settings.videoResolution.isAutomatic,
                wantsHDR: settings.hdrEnabled
            )
        )
        guard let selection, nativeFormats.indices.contains(selection) else { return nil }
        return nativeFormats[selection]
    }

    func formatDescription(_ format: AVCaptureDevice.Format) -> String {
        let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        return "\(dimensions.width)x\(dimensions.height)"
    }

    func selectedPhotoDimensions(
        for settings: ShotGuideCaptureSettings,
        device: AVCaptureDevice
    ) -> CMVideoDimensions? {
        let supported = device.activeFormat.supportedMaxPhotoDimensions.map {
            StillPhotoDimensions(width: Int($0.width), height: Int($0.height))
        }
        // HZFIX1029: Photo "Auto" captures the largest raster the format offers.
        let automatic = settings.mode == .photo && settings.photoResolutionAutomatic
        let requested = automatic
            ? (supported.max { $0.width * $0.height < $1.width * $1.height }
                .map { CMVideoDimensions(width: Int32($0.width), height: Int32($0.height)) }
                ?? settings.photoResolution.dimensions)
            : settings.photoResolution.dimensions
        guard let selected = StillModeFormatSelectionPolicy.selectPhotoOutputDimensions(
            from: supported,
            requestedDimensions: StillPhotoDimensions(
                width: Int(requested.width),
                height: Int(requested.height)
            )
        ) else {
            return nil
        }
        return CMVideoDimensions(width: Int32(selected.width), height: Int32(selected.height))
    }

    func supportedPhotoResolutions(
        from dimensions: [CameraDevicePhotoDimensions]
    ) -> [CapturePhotoResolution] {
        let rasters = CapturePhotoResolution.sortedUnique(
            dimensions
                .filter { $0.width > 0 && $0.height > 0 }
                .map {
                    CapturePhotoResolution(width: $0.width, height: $0.height)
                }
        )
        // UIMIN1017A: the device advertises rasters, not shapes. A row the app
        // cannot save (33:67, or a 3:2 it would crop back to 4:3) only misleads,
        // so only standard-ratio rasters reach the resolution menu. The filter
        // returns the input unchanged if nothing survives, so a camera never ends
        // up with an empty list.
        let kept = StandardPhotoAspectPolicy.filtering(rasters) { ($0.width, $0.height) }
        if !didRecordPhotoResolutionInventory {
            didRecordPhotoResolutionInventory = true
            CameraDiagnostics.shared.record("photo_resolution_inventory", fields: [
                "advertised": rasters.map(\.rawValue).joined(separator: "+"),
                "kept": kept.map(\.rawValue).joined(separator: "+"),
                "dropped": rasters.filter { !kept.contains($0) }.map(\.rawValue)
                    .joined(separator: "+")
            ])
        }
        return kept
    }

    func hardwareZoomFactor(
        forDisplayFactor displayFactor: Double,
        device: AVCaptureDevice
    ) -> CGFloat {
        CGFloat(VideoZoomPolicy.hardwareFactor(
            forDisplayFactor: displayFactor,
            displayMultiplier: Double(device.displayVideoZoomFactorMultiplier),
            within: videoZoomRange(for: device)
        ))
    }

    func clampedHardwareZoomFactor(
        forDisplayFactor displayFactor: Double,
        device: AVCaptureDevice,
        mode: CameraMode? = nil
    ) -> CGFloat {
        let cinematicRange: VideoZoomRange?
        if (mode ?? currentSettings.mode) == .cinematic,
           device.activeFormat.isCinematicVideoCaptureSupported {
            cinematicRange = cinematicZoomRange(for: device)
        } else {
            cinematicRange = nil
        }
        return CGFloat(VideoZoomPolicy.clampedHardwareFactor(
            forDisplayFactor: displayFactor,
            displayMultiplier: Double(device.displayVideoZoomFactorMultiplier),
            within: videoZoomRange(for: device),
            cinematicRange: cinematicRange
        ))
    }

    private func videoZoomRange(for device: AVCaptureDevice) -> VideoZoomRange {
        VideoZoomRange(
            minimum: Double(device.minAvailableVideoZoomFactor),
            maximum: Double(device.maxAvailableVideoZoomFactor)
        )
    }

    private func cinematicZoomRange(for device: AVCaptureDevice) -> VideoZoomRange {
        VideoZoomRange(
            minimum: Double(device.activeFormat.videoMinZoomFactorForCinematicVideo),
            maximum: Double(device.activeFormat.videoMaxZoomFactorForCinematicVideo)
        )
    }

    func cinematicDisplayZoomRange(for device: AVCaptureDevice) -> VideoZoomRange? {
        guard device.activeFormat.isCinematicVideoCaptureSupported,
              let hardwareRange = VideoZoomPolicy.effectiveCinematicRange(
                within: videoZoomRange(for: device),
                and: cinematicZoomRange(for: device)
              ) else { return nil }
        return VideoZoomPolicy.displayRange(
            for: hardwareRange,
            displayMultiplier: Double(device.displayVideoZoomFactorMultiplier)
        )
    }

    private func displayZoomFactor(
        forHardwareFactor hardwareFactor: CGFloat,
        device: AVCaptureDevice
    ) -> Double {
        VideoZoomPolicy.displayFactor(
            forHardwareFactor: Double(hardwareFactor),
            displayMultiplier: Double(device.displayVideoZoomFactorMultiplier)
        )
    }

    func zoomReadback(
        for device: AVCaptureDevice,
        requestedDisplayFactor: Double,
        lenses: [CameraLens]
    ) -> CameraZoomReadback {
        let multiplier = VideoZoomPolicy.normalizedDisplayMultiplier(
            Double(device.displayVideoZoomFactorMultiplier)
        )
        let appliedDisplayFactor = displayZoomFactor(
            forHardwareFactor: device.videoZoomFactor,
            device: device
        )
        let primary = device.activePrimaryConstituent
            ?? (device.constituentDevices.isEmpty ? device : nil)
        let activeLensNativeFactor = primary.flatMap {
            activeLensNativeDisplayFactor(
                for: $0,
                in: device,
                lenses: lenses,
                displayMultiplier: multiplier
            )
        }
        let cinematicDisplayRange = currentSettings.mode == .cinematic
            ? cinematicDisplayZoomRange(for: device)
            : nil
        let physicalNativeFactors: [Double]
        if device.constituentDevices.isEmpty {
            physicalNativeFactors = lenses
                .filter { !$0.isVirtualDevice && $0.position == currentSettings.position }
                .map(\.nativeZoomFactor)
        } else {
            physicalNativeFactors = [Double(device.minAvailableVideoZoomFactor) * multiplier]
                + device.virtualDeviceSwitchOverVideoZoomFactors.map {
                    $0.doubleValue * multiplier
                }
        }
        let classification = VideoZoomPolicy.classifyReadback(
            requestedDisplayFactor: requestedDisplayFactor,
            appliedDisplayFactor: appliedDisplayFactor,
            activeLensNativeFactor: activeLensNativeFactor,
            physicalNativeDisplayFactors: physicalNativeFactors,
            usesCinematicRange: currentSettings.mode == .cinematic
                && device.activeFormat.isCinematicVideoCaptureSupported
        )
        return CameraZoomReadback(
            requestedDisplayFactor: requestedDisplayFactor,
            appliedDisplayFactor: appliedDisplayFactor,
            appliedHardwareFactor: Double(device.videoZoomFactor),
            displayMultiplier: multiplier,
            activeLensID: primary?.uniqueID,
            activeLensKind: primary.map { lensKind(for: $0.deviceType) },
            activeLensName: primary?.localizedName,
            activeLensNativeFactor: activeLensNativeFactor,
            source: classification.source,
            fallbackReason: classification.fallbackReason,
            switchOverDisplayFactors: device.virtualDeviceSwitchOverVideoZoomFactors.map {
                $0.doubleValue * multiplier
            },
            cinematicMinimumDisplayFactor: cinematicDisplayRange?.minimum,
            cinematicMaximumDisplayFactor: cinematicDisplayRange?.maximum
        )
    }

    private func activeLensNativeDisplayFactor(
        for primary: AVCaptureDevice,
        in device: AVCaptureDevice,
        lenses: [CameraLens],
        displayMultiplier: Double
    ) -> Double? {
        guard let constituentIndex = device.constituentDevices.firstIndex(where: {
            $0.uniqueID == primary.uniqueID
        }) else {
            return lenses.first(where: { $0.id == primary.uniqueID })?.nativeZoomFactor
        }
        if constituentIndex == 0 {
            return Double(device.minAvailableVideoZoomFactor) * displayMultiplier
        }
        let switchovers = device.virtualDeviceSwitchOverVideoZoomFactors
        guard constituentIndex - 1 < switchovers.count else { return nil }
        return switchovers[constituentIndex - 1].doubleValue * displayMultiplier
    }

    func settledZoomReadback(
        for device: AVCaptureDevice,
        requestedDisplayFactor: Double,
        lenses: [CameraLens]
    ) async -> CameraZoomReadback {
        var latest = zoomReadback(
            for: device,
            requestedDisplayFactor: requestedDisplayFactor,
            lenses: lenses
        )
        var previousSignature: String?
        var stableSamples = 0
        for sampleIndex in 0..<12 {
            try? await Task.sleep(for: .milliseconds(80))
            latest = zoomReadback(
                for: device,
                requestedDisplayFactor: requestedDisplayFactor,
                lenses: lenses
            )
            let signature = [
                latest.activeLensID ?? "unavailable",
                String(format: "%.3f", latest.appliedDisplayFactor),
                latest.source.rawValue
            ].joined(separator: ":")
            if signature == previousSignature {
                stableSamples += 1
            } else {
                previousSignature = signature
                stableSamples = 0
            }
            if sampleIndex >= 3, stableSamples >= 2 { break }
            if Task.isCancelled { break }
        }
        return latest
    }

    func clampedWhiteBalanceGains(
        _ gains: AVCaptureDevice.WhiteBalanceGains,
        maximum: Float
    ) -> AVCaptureDevice.WhiteBalanceGains {
        AVCaptureDevice.WhiteBalanceGains(
            redGain: min(max(gains.redGain, 1), maximum),
            greenGain: min(max(gains.greenGain, 1), maximum),
            blueGain: min(max(gains.blueGain, 1), maximum)
        )
    }

    func zoomPresets(
        for device: AVCaptureDevice,
        mode: CameraMode? = nil
    ) -> [CameraZoomPreset] {
        let input = VideoZoomPresetInput(
            hardwareRange: videoZoomRange(for: device),
            displayMultiplier: Double(device.displayVideoZoomFactorMultiplier),
            switchOverHardwareFactors: device.virtualDeviceSwitchOverVideoZoomFactors.map {
                $0.doubleValue
            }
        )
        let cinematicRange = mode == .cinematic && device.activeFormat.isCinematicVideoCaptureSupported
            ? cinematicZoomRange(for: device)
            : nil
        return VideoZoomPolicy.activePresets(for: input, cinematicRange: cinematicRange)
            .map { CameraZoomPreset(factor: $0) }
    }

    func cinematicZoomPresets(
        for devices: [AVCaptureDevice],
        settings: ShotGuideCaptureSettings
    ) -> [CameraZoomPreset] {
        let inputs = devices.compactMap { device -> VideoZoomPresetInput? in
            guard let format = preferredCinematicFormat(for: device, settings: settings) else {
                return nil
            }
            return VideoZoomPresetInput(
                hardwareRange: VideoZoomRange(
                    minimum: Double(format.videoMinZoomFactorForCinematicVideo),
                    maximum: Double(format.videoMaxZoomFactorForCinematicVideo)
                ),
                displayMultiplier: Double(device.displayVideoZoomFactorMultiplier),
                switchOverHardwareFactors: device.virtualDeviceSwitchOverVideoZoomFactors.map {
                    $0.doubleValue
                }
            )
        }
        return VideoZoomPolicy.cinematicPresets(for: inputs)
            .map { CameraZoomPreset(factor: $0) }
    }

    /// APICAM1105: what the system recommends for this configuration, beside the app's own items.
    func writerMetadata(_ items: [AVMetadataItem], codec: AVVideoCodecType) -> [AVMetadataItem] {
        guard videoDataOutput.availableVideoCodecTypesForAssetWriter(writingTo: .mov).contains(codec) else { return items }
        return items + (videoDataOutput.recommendedMovieMetadata(forVideoCodecType: codec, assetWriterOutputFileType: .mov) ?? [])
    }

    func configureCaptureControls(for device: AVCaptureDevice) {
        guard session.supportsControls else { return }
        // APICAM1105: the header says controls stay inactive without a delegate.
        if session.controlsDelegate == nil {
            session.setControlsDelegate(CaptureControlsActivityDelegate.shared, queue: CaptureControlsActivityDelegate.queue)
        }
        for control in captureControls where session.controls.contains(control) {
            session.removeControl(control)
        }
        let controls: [AVCaptureControl] = [
            AVCaptureSystemZoomSlider(device: device),
            AVCaptureSystemExposureBiasSlider(device: device)
        ]
        captureControls = controls
        for control in controls where session.canAddControl(control) {
            session.addControl(control)
        }
    }

    // CRTSAV1005: compare sensor controls and encoder defaults with the actual
    // saved sample cadence; a requested/applied control value alone is not FPS.
    func recordMovieFrameRateReadback(for settings: ShotGuideCaptureSettings, phase: String) {
        guard let device = currentVideoInput?.device,
              let connection = movieOutput.connection(with: .video) else { return }
        let outputSettings = movieOutput.outputSettings(for: connection)
        let compression = outputSettings[AVVideoCompressionPropertiesKey] as? [String: Any] ?? [:]
        CameraDiagnostics.shared.record("movie_frame_rate_readback", fields: [
            "phase": phase,
            "mode": settings.mode.rawValue,
            "requested_fps": String(settings.frameRate),
            "device_max_fps": String(1 / device.activeVideoMinFrameDuration.seconds),
            "device_min_fps": String(1 / device.activeVideoMaxFrameDuration.seconds),
            "auto_fps_enabled": String(device.isAutoVideoFrameRateEnabled),
            "low_light_boost_enabled": String(device.isLowLightBoostEnabled),
            "exposure_seconds": String(device.exposureDuration.seconds),
            "auto_max_exposure_seconds": String(device.activeMaxExposureDuration.seconds),
            "input_min_duration_override_seconds": currentVideoInput.map { String($0.videoMinFrameDurationOverride.seconds) } ?? "unavailable",
            "encoder_expected_fps": compression[AVVideoExpectedSourceFrameRateKey].map { String(describing: $0) } ?? "unavailable",
            "encoder_codec": outputSettings[AVVideoCodecKey].map { String(describing: $0) } ?? "unavailable"
        ])
    }

    /// ACTMODE1024: applies a new heat band by re-resolving the rung only. The
    /// raster, cadence and HDR state are never touched, and a take in progress
    /// is never reconfigured — the request is recorded and deferred instead of
    /// being dropped silently.
    func setStabilizationThermalBand(_ band: VideoStabilizationThermalBand) {
        guard band != stabilizationThermalBand else { return }
        let recordingActive = recordingURL != nil || movieOutput.isRecording || horizonLockRecorder != nil
        guard !recordingActive, session.isRunning else {
            pendingStabilizationThermalBand = band
            CameraDiagnostics.shared.record("stabilization_thermal_band_deferred", fields: [
                "requested_band": band.rawValue,
                "active_band": stabilizationThermalBand.rawValue,
                "intent": currentSettings.effectiveVideoStabilizationIntent.rawValue,
                "reason": recordingActive ? "recording_in_progress" : "session_not_running",
                "recording_active": String(recordingActive),
                "movie_recording": String(movieOutput.isRecording),
                "horizon_recording": String(horizonLockRecorder != nil)
            ])
            return
        }
        applyStabilizationThermalBand(band, source: "immediate")
    }

    /// ACTMODE1024: adopts a deferred band once the graph is idle again. Called
    /// at the top of `configureSession`, which is about to rebuild the
    /// connections anyway, so the value is promoted without a second configure.
    /// Hooking the recording-finish callbacks would race finalization.
    func adoptPendingStabilizationThermalBandIfIdle(
        for settings: ShotGuideCaptureSettings
    ) {
        guard let pending = pendingStabilizationThermalBand else { return }
        guard recordingURL == nil, !movieOutput.isRecording, horizonLockRecorder == nil else { return }
        pendingStabilizationThermalBand = nil
        guard pending != stabilizationThermalBand else { return }
        stabilizationThermalBand = pending
        CameraDiagnostics.shared.record("stabilization_thermal_band", fields: [
            "band": pending.rawValue,
            "intent": settings.effectiveVideoStabilizationIntent.rawValue,
            "recording": "false",
            "source": "deferred_applied"
        ])
    }

    private func applyStabilizationThermalBand(
        _ band: VideoStabilizationThermalBand, source: String
    ) {
        stabilizationThermalBand = band
        configureMovieOutput(for: currentSettings)
        configureVideoConnections(
            mirrorFrontCamera: currentSettings.position == .front && currentSettings.mirrorFrontCamera,
            stabilization: currentSettings.stabilization
        )
        CameraDiagnostics.shared.record("stabilization_thermal_band", fields: [
            "band": band.rawValue,
            "intent": currentSettings.effectiveVideoStabilizationIntent.rawValue,
            "recording": "false",
            "source": source
        ])
    }

    /// EISDEF1024: does the already-selected format support this rung?
    func supportsStabilization(_ preference: VideoConnectionStabilizationPreference) -> Bool {
        guard let device = currentVideoInput?.device,
              let mode = VideoStabilizationConnectionRuntime.nativeMode(for: preference) else { return false }
        // CAMFIX1219: the physical wide camera on iPhone 11 Pro advertises
        // cinematicExtended at 4K30, but starting that graph fails with
        // AVFoundation -11872. Standard EIS works at the same 4K raster.
        if CameraDiagnostics.hardwareModel() == "iPhone12,3",
           device.deviceType == .builtInWideAngleCamera,
           currentSettings.videoResolution == .uhd4K,
           (preference == .cinematicExtended || preference == .cinematicExtendedEnhanced) {
            return false
        }
        return device.activeFormat.isVideoStabilizationModeSupported(mode)
    }

    /// ACTMODE1024: one place that resolves the rung for a given connection, so
    /// the probe, the settle step and the graph configure cannot disagree.
    func stabilizationResolution(
        for connection: AVCaptureConnection?
    ) -> VideoStabilizationResolution {
        currentSettings.videoStabilizationResolution(
            thermalBand: stabilizationThermalBand
        ) { preference in
            return (connection?.isVideoStabilizationSupported ?? true)
                && supportsStabilization(preference)
        }
    }

    /// ACTMODE1024: the field is named `output`, not `path`, because
    /// `CameraPrivacySanitizer.isSensitiveKey` replaces any key containing
    /// "path" with `[redacted]`, which made the route unreadable.
    func recordStabilizationResolution(
        _ resolution: VideoStabilizationResolution,
        output: String,
        settings: ShotGuideCaptureSettings,
        appliedMode: Int? = nil,
        carriesRecordingSamples: Bool? = nil
    ) {
        let dimensions = currentVideoInput.map {
            CMVideoFormatDescriptionGetDimensions($0.device.activeFormat.formatDescription)
        }
        let frameRate = currentVideoInput.map { input -> String in
            let seconds = input.device.activeVideoMinFrameDuration.seconds
            return seconds > 0 && seconds.isFinite ? String(1 / seconds) : "unavailable"
        } ?? "unavailable"
        var fields: [String: String] = [
            "output": output,
            "intent": resolution.requested.rawValue,
            "resolved": resolution.resolved.rawValue,
            "resolved_mode": String(resolution.resolved.modeRawValue),
            "reason": resolution.reason?.rawValue ?? "none",
            "degraded": String(resolution.isDegraded),
            "terminal_off": String(resolution.isTerminalOff),
            "candidates": resolution.candidates.map(\.rawValue).joined(separator: ","),
            "candidate_modes": resolution.candidates.map { String($0.modeRawValue) }.joined(separator: ","),
            "format": dimensions.map { "\($0.width)x\($0.height)" } ?? "unavailable",
            "fps": frameRate,
            "hdr": String(settings.hdrEnabled),
            "horizon": String(settings.horizonLockMode.isEnabled)
        ]
        // ACTMODE1024: the recording rung is logged as resolved; the mode the
        // connection actually carries and whether it feeds the writer are
        // separate facts, so a preview-only downgrade stays visible.
        if let appliedMode { fields["applied_mode"] = String(appliedMode) }
        if let carriesRecordingSamples {
            fields["carries_recording_samples"] = String(carriesRecordingSamples)
        }
        CameraDiagnostics.shared.record("stabilization_resolved", fields: fields)
    }

    func configureMovieOutput(for settings: ShotGuideCaptureSettings) {
        let resolution = settings.videoStabilizationResolution(
            thermalBand: stabilizationThermalBand, supports: supportsStabilization)
        let preference = resolution.resolved
        recordStabilizationResolution(resolution, output: "movieOutput", settings: settings)
        if let readback = VideoMovieOutputRuntime.configure(
            to: movieOutput,
            codec: settings.videoCodec.avCodec,
            stabilization: preference,
            spatialVideoRequested: settings.mode == .spatialVideo,
            spatialReadback: { [settings] spatial in
                guard settings.mode == .spatialVideo else { return }
                CameraDiagnostics.shared.record("spatial_video_capture_readback", fields: [
                    "requested": String(spatial.requested),
                    "supported": String(spatial.supported),
                    "enabled": String(spatial.enabled),
                    "stabilization": preference.rawValue
                ])
            }
        ),
           settings.singleCameraMode == .video,
           !settings.horizonLockMode.isEnabled {
            CameraDiagnostics.shared.record("shake_stabilization_applied", fields: [
                "strength": settings.shakeStabilizationStrength.rawValue,
                "choice": settings.effectiveVideoStabilizationChoice.rawValue,
                "intent": settings.effectiveVideoStabilizationIntent.rawValue,
                "supported": String(settings.effectiveVideoStabilizationIntent == .off
                    || readback.preferredModeRawValue != 0),
                "preferred_mode": String(readback.preferredModeRawValue),
                "active_mode": String(readback.activeModeRawValue),
                "output": "movieOutput"
            ])
        }
    }

    /// EISDEF1024: wait for the resolved mode to become active and record the
    /// truth. A stronger rung that never settles is reported, not thrown.
    func settleVideoStabilization(for settings: ShotGuideCaptureSettings) async {
        let output = recordingOutput(for: settings)
        guard let connection = output.connection(with: .video) else { return }
        let resolution = settings.videoStabilizationResolution(thermalBand: stabilizationThermalBand) { preference in
            return connection.isVideoStabilizationSupported && supportsStabilization(preference)
        }
        guard resolution.resolved != .off else { return }
        let sessionAtStart = session
        let deadline = ProcessInfo.processInfo.systemUptime + 1
        while connection.activeVideoStabilizationMode == .off,
              ProcessInfo.processInfo.systemUptime < deadline {
            try? await Task.sleep(for: .milliseconds(50))
            guard session === sessionAtStart, session.isRunning,
                  output.connection(with: .video) === connection else { return }
        }
        let settled = connection.activeVideoStabilizationMode
        let outputName = output === videoDataOutput ? "videoDataOutput" : "movieOutput"
        CameraDiagnostics.shared.record("stabilization_settled", fields: [
            "resolved": resolution.resolved.rawValue,
            "resolved_mode": String(resolution.resolved.modeRawValue),
            "preferred_mode": String(connection.preferredVideoStabilizationMode.rawValue),
            "active_mode": String(settled.rawValue),
            "output": outputName
        ])
        guard settled == .off else { return }
        // ACTMODE1024: two different facts are reported. `reason` is why the
        // policy picked this rung (heat, Horizon, unsupported); `settle_failure`
        // is that the connection then refused to leave Off.
        CameraDiagnostics.shared.record("stabilization_degraded", fields: [
            "requested": resolution.requested.rawValue,
            "resolved": resolution.resolved.rawValue,
            "resolved_mode": String(resolution.resolved.modeRawValue),
            "reason": resolution.reason?.rawValue ?? "none",
            "settle_failure": VideoStabilizationResolutionReason.activeModeStayedOff.rawValue,
            "preferred_mode": String(connection.preferredVideoStabilizationMode.rawValue),
            "active_mode": String(settled.rawValue),
            "output": outputName
        ])
    }
}

// PROVIDSTOR1124: iOS 27 phones with Pro Video Storage refuse ProRes on the movie output unless the take writes to it
// ("Capturing ProRes on this device requires Pro Video Storage", an NSException at start on iPhone 18 Pro Max).
extension CameraCaptureService {
    /// Sets `usesProVideoStorage` for this take. Returns a reason when ProRes cannot start on the movie output.
    func applyProVideoStorage(for settings: ShotGuideCaptureSettings) -> String? {
        guard #available(iOS 27.0, *) else { return nil }
        // The codec the output really holds: a 4:2:0 format offers no ProRes and the output falls back to HEVC.
        let outputCodec = movieOutput.connection(with: .video).flatMap {
            movieOutput.outputSettings(for: $0)[AVVideoCodecKey] as? String
        } ?? "unset"
        let writesProRes = outputCodec.hasPrefix("apc") || outputCodec.hasPrefix("ap4")
        let systemSupported = AVProVideoStorage.isSupported
        let outputSupported = movieOutput.isProVideoStorageSupported
        let storage = AVProVideoStorage.shared
        let remaining = storage?.remainingCapacity ?? 0
        let busy = storage?.busyReasons.map(\.rawValue).sorted() ?? []
        // A take on empty storage (not set up in Settings, remaining 0) fails at start, so only a ready store is used.
        let uses = writesProRes && systemSupported && outputSupported && remaining > 0 && busy.isEmpty
        var caught: NSError?
        // Setting YES while unsupported raises; the checks above come first, the catch covers a change in between.
        let applied = SGRunCatchingObjCException({
            if self.movieOutput.usesProVideoStorage != uses { self.movieOutput.usesProVideoStorage = uses }
        }, &caught)
        let refusal: String? = switch ProVideoStorageGate.refusal(
            writesProRes: writesProRes, systemSupported: systemSupported, outputSupported: outputSupported,
            remainingBytes: remaining, busy: !busy.isEmpty, applied: applied) {
        case .none: nil
        case .notSetUp: "ProRes needs Pro Video Storage. Choose HEVC or set it up in the Settings app."
        case .busy: "Pro Video Storage is busy. Try again in a moment."
        }
        CameraDiagnostics.shared.record("pro_video_storage_applied", fields: [
            "wants_prores": String(settings.videoCodec == .proRes422), "output_codec": outputCodec,
            "system_supported": String(systemSupported),
            "output_supported": String(outputSupported), "uses": String(uses && applied),
            "remaining_bytes": String(remaining),
            "busy": busy.joined(separator: ","), "refused": String(refusal != nil),
            "exception": caught?.localizedDescription ?? "none"
        ])
        // PROVIDSTOR1124 (user decision 2026-12-14): inform the user via the status pill when ProRes falls back to HEVC.
        if settings.videoCodec == .proRes422, !writesProRes, refusal == nil {
            NotificationCenter.default.post(
                name: .cameraUserNotice,
                object: "ProRes is unavailable for this format. Recording in HEVC."
            )
        }
        return refusal
    }
}

/// PROVIDSTOR1124: when a ProRes take on the movie output cannot start because of Pro Video Storage.
enum ProVideoStorageGate: Equatable {
    case none, notSetUp, busy

    static func refusal(writesProRes: Bool, systemSupported: Bool, outputSupported: Bool,
                        remainingBytes: Int, busy: Bool, applied: Bool) -> ProVideoStorageGate {
        guard writesProRes, systemSupported else { return .none }
        if !applied || !outputSupported || remainingBytes <= 0 { return .notSetUp }
        return busy ? .busy : .none
    }
}
