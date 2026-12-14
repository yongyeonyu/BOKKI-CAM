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
    // PRVCRS1003: both attach and detach are graph mutations, serialized with
    // configure/start/stop/reset. UI readiness alone cannot protect setSession.
    func updatePreviewBinding(
        _ reference: CameraNativePreviewLayerReference
    ) async -> SingleCameraNativePreviewBinding.Outcome {
        // RECSTART1030: a bind that lands while a take is starting or running ended it at once
        // with AVError -11818 (iPhone 11 Pro FHD30/4K30 soak: the bind arrived 150 ms after the
        // start and every such run died inside its apply). The take wins; the preview binds
        // again on the next view update.
        if movieStartContinuation != nil || movieOutput.isRecording {
            CameraDiagnostics.shared.record("single_preview_binding_deferred_for_recording", fields: [
                "start_pending": String(movieStartContinuation != nil),
                "recording": String(movieOutput.isRecording)
            ])
            return .notReady
        }
        // MODSW1015A: binding mutates the live graph on this actor; record its cost.
        let bindingStart = ProcessInfo.processInfo.systemUptime
        let outcome: SingleCameraNativePreviewBinding.Outcome
        // PRVBLACK1125: a refused or failed capture also leaves `.failed` while the graph keeps running
        // (iPhone 18 Pro Max: Log ProRes refused before the first bind left the viewfinder black for good).
        // Only a graph that is not running stays unbound.
        if reference.request.session === session
            && (!isConfigured || lifecycle == .configuring || lifecycle == .idle
                || (lifecycle == .failed && !session.isRunning)) {
            outcome = .notReady
        } else {
            outcome = sessionRuntime.applyPreviewBinding(reference.binding, request: reference.request)
        }
        let bindingApplied = ProcessInfo.processInfo.systemUptime
        if outcome.isBound, reference.request.session === session {
            configureNativePreviewStabilization()
        }
        let bindingDone = ProcessInfo.processInfo.systemUptime
        CameraDiagnostics.shared.record("single_preview_binding_applied", fields: [
            "apply_ms": String(format: "%.1f", (bindingApplied - bindingStart) * 1_000),
            "stabilization_ms": String(format: "%.1f", (bindingDone - bindingApplied) * 1_000),
            "mode": currentSettings.mode.rawValue,
            "outcome": outcome.rawValue,
            "request_revision": String(reference.request.revision),
            "session_current": String(reference.request.session === session),
            "session_bound": String(reference.layer.session != nil),
            "execution": "capture_service_actor"
        ])
        return outcome
    }

    func setPhotoStampPlace(_ name: String?) {
        photoStampPlaceName = name
    }

    /// SENSLUT1101: the active sensor's ISO, exposure time and white-balance temperature.
    func currentSensorContext() -> CameraLUTSensorContext? {
        guard let device = currentVideoInput?.device else { return nil }
        let gains = device.deviceWhiteBalanceGains
        // WBGAIN1121: the conversion raises an Objective-C exception (app abort on iPhone 18 Pro Max, 11/21)
        // for any gain outside 1...maxWhiteBalanceGain, which a device between capture graphs can report.
        let maxGain = device.maxWhiteBalanceGain
        let gainsValid = [gains.redGain, gains.greenGain, gains.blueGain].allSatisfy { $0 >= 1 && $0 <= maxGain }
        let cct: Double? = gainsValid
            ? Double(device.temperatureAndTintValues(for: gains).temperature) : nil
        let exposure = CMTimeGetSeconds(device.exposureDuration)
        return CameraLUTSensorContext(iso: Double(device.iso), exposureSeconds: exposure.isFinite ? exposure : nil,
                                      colorTemperature: cct.flatMap { $0.isFinite && $0 > 1000 ? $0 : nil })
    }

    /// CALIB1101: the active camera, as a calibration profile key (lens type + side).
    func calibrationCameraID() -> String? {
        guard let device = currentVideoInput?.device else { return nil }
        return device.deviceType.rawValue.replacingOccurrences(of: "AVCaptureDeviceTypeBuiltIn", with: "")
            + (device.position == .front ? "-front" : "-back")
    }

    /// CALIB1101: holds exposure and white balance where they are (metered on the Checker's white
    /// screen) so the chart is shot with fixed settings; `false` returns both to continuous auto.
    func setCalibrationLocks(_ locked: Bool) throws {
        guard let device = currentVideoInput?.device else { throw CaptureError.notConfigured }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if locked {
            guard device.isExposureModeSupported(.locked), device.isWhiteBalanceModeSupported(.locked) else {
                throw CaptureError.unsupported("Exposure and white balance lock")
            }
            device.exposureMode = .locked
            device.whiteBalanceMode = .locked
        } else {
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                device.whiteBalanceMode = .continuousAutoWhiteBalance
            }
        }
    }

    /// CALIBV2-1101: whether the current lens can give a Bayer RAW for calibration (virtual
    /// multi-camera devices and Apple ProRAW mode cannot).
    func calibrationRAWAvailable() -> Bool {
        photoOutput.availableRawPhotoPixelFormatTypes.contains { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }
    }

    /// CALIBRAW1101 (user: iPhone 11 said "This lens cannot take the RAW photos" on 1x): Live
    /// Photo, depth and matte delivery can hide Bayer RAW, so a run turns them off and back on.
    /// Returns what the output looked like, for the run's log.
    func prepareCalibrationRAW(_ on: Bool) -> String {
        func state() -> String {
            let raw = photoOutput.availableRawPhotoPixelFormatTypes
            return "session \(type(of: session)) outputs \(session.outputs.map { String(describing: type(of: $0)) }) "
                + "device \(currentVideoInput?.device.deviceType.rawValue ?? "none") "
                + "live \(photoOutput.isLivePhotoCaptureEnabled) depth \(photoOutput.isDepthDataDeliveryEnabled) "
                + "matte \(photoOutput.isPortraitEffectsMatteDeliveryEnabled) proraw \(photoOutput.isAppleProRAWEnabled) "
                + "zsl \(photoOutput.isZeroShutterLagEnabled) responsive \(photoOutput.isResponsiveCaptureEnabled) "
                + "deferred \(photoOutput.sgAutoDeferredPhotoDeliveryEnabled) preset \(session.sessionPreset.rawValue) "
                + "format \(currentVideoInput.map { CMVideoFormatDescriptionGetDimensions($0.device.activeFormat.formatDescription) }.map { "\($0.width)x\($0.height)" } ?? "-") "
                + "raw \(raw.count) bayer \(raw.filter { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }.count)"
        }
        let before = state()
        if on {
            guard calibrationSavedPhotoFeatures == nil else { return before }
            calibrationSavedPhotoFeatures = (photoOutput.isLivePhotoCaptureEnabled, photoOutput.isDepthDataDeliveryEnabled,
                                             photoOutput.isPortraitEffectsMatteDeliveryEnabled,
                                             photoOutput.isZeroShutterLagEnabled, photoOutput.isResponsiveCaptureEnabled,
                                             photoOutput.sgAutoDeferredPhotoDeliveryEnabled, session.sessionPreset,
                                             currentVideoInput?.device.activeFormat)
            session.beginConfiguration()
            photoOutput.isLivePhotoCaptureEnabled = false
            photoOutput.isPortraitEffectsMatteDeliveryEnabled = false
            photoOutput.isDepthDataDeliveryEnabled = false
            if photoOutput.sgAutoDeferredPhotoDeliverySupported { photoOutput.sgAutoDeferredPhotoDeliveryEnabled = false }
            if photoOutput.isResponsiveCaptureSupported { photoOutput.isResponsiveCaptureEnabled = false }
            if photoOutput.isZeroShutterLagSupported { photoOutput.isZeroShutterLagEnabled = false }
            session.commitConfiguration()
            // A hand-picked video format can lack RAW; Apple's photo preset picks one that has it.
            if !calibrationRAWAvailable(), session.sessionPreset != .photo, session.canSetSessionPreset(.photo) {
                session.beginConfiguration()
                session.sessionPreset = .photo
                session.commitConfiguration()
            }
        } else if let saved = calibrationSavedPhotoFeatures {
            calibrationSavedPhotoFeatures = nil
            session.beginConfiguration()
            if session.sessionPreset != saved.preset, session.canSetSessionPreset(saved.preset) {
                session.sessionPreset = saved.preset
            }
            // RELREVIEW1122: the graph may have been rebuilt on another lens since `prepare(true)` (recovery, a lens
            // change); a format of another camera is an uncatchable exception, so restore only the device's own.
            if let format = saved.format, let device = currentVideoInput?.device, device.activeFormat != format,
               device.formats.contains(format), (try? device.lockForConfiguration()) != nil {
                device.activeFormat = format
                UltraWideGeometricCorrection.applyWhileLocked(device)
                device.unlockForConfiguration()
            }
            if saved.zsl, photoOutput.isZeroShutterLagSupported { photoOutput.isZeroShutterLagEnabled = true }
            if saved.responsive, photoOutput.isResponsiveCaptureSupported { photoOutput.isResponsiveCaptureEnabled = true }
            if saved.deferred, photoOutput.sgAutoDeferredPhotoDeliverySupported {
                photoOutput.sgAutoDeferredPhotoDeliveryEnabled = true
            }
            if saved.live, photoOutput.isLivePhotoCaptureSupported { photoOutput.isLivePhotoCaptureEnabled = true }
            if saved.depth, photoOutput.isDepthDataDeliverySupported { photoOutput.isDepthDataDeliveryEnabled = true }
            if saved.matte, photoOutput.isPortraitEffectsMatteDeliverySupported {
                photoOutput.isPortraitEffectsMatteDeliveryEnabled = true
            }
            session.commitConfiguration()
        }
        let after = state()
        CameraDiagnostics.shared.record("calibration_raw_prepare", fields: ["on": String(on), "before": before, "after": after])
        return "before: \(before) | after: \(after)"
    }

    /// CALIBV2-1101: one Bayer RAW (DNG) at the locked exposure, with the ISO and shutter it really
    /// used, for measuring the Checker screen without Apple's tone mapping.
    func captureCalibrationRAW() async throws -> (data: Data, iso: Double, duration: Double) {
        guard let format = photoOutput.availableRawPhotoPixelFormatTypes.first(where: {
            AVCapturePhotoOutput.isBayerRAWPixelFormat($0)
        }) else { throw CaptureError.unsupported("RAW on this lens") }
        let settings = AVCapturePhotoSettings(rawPixelFormatType: format)
        settings.flashMode = .off
        return try await withCheckedThrowingContinuation { continuation in
            let delegate = CalibrationRAWDelegate { continuation.resume(with: $0) }
            capturePhotoCatching(settings, delegate: delegate)
            // CALIBEND1101: a RAW that never arrives must not leave the Checker waiting forever.
            DispatchQueue.global().asyncAfter(deadline: .now() + 10) {
                delegate.fail(CaptureError.unsupported("RAW photo did not arrive in 10 s"))
            }
        }
    }

    /// LUTRECIPE1102: the same screen through Apple's processing, which is what a look receives.
    func captureCalibrationProcessed() async throws -> (data: Data, iso: Double, duration: Double) {
        let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
        settings.flashMode = .off
        return try await withCheckedThrowingContinuation { continuation in
            let delegate = CalibrationRAWDelegate(wantsRAW: false) { continuation.resume(with: $0) }
            capturePhotoCatching(settings, delegate: delegate)
            DispatchQueue.global().asyncAfter(deadline: .now() + 10) {
                delegate.fail(CaptureError.unsupported("Photo did not arrive in 10 s"))
            }
        }
    }

    /// CALIBEXC1126: settings the output rejects raise an Objective-C exception, which Swift cannot catch.
    private func capturePhotoCatching(_ settings: AVCapturePhotoSettings, delegate: CalibrationRAWDelegate) {
        var caught: NSError?
        let output = photoOutput
        if !SGRunCatchingObjCException({ output.capturePhoto(with: settings, delegate: delegate) }, &caught) {
            CameraDiagnostics.shared.record("calibration_capture_exception", fields: [
                "reason": caught?.localizedDescription ?? "unknown"
            ])
            delegate.fail(CaptureError.captureFailed(caught?.localizedDescription ?? "capturePhoto"))
        }
    }

    /// CALIB1101: loads the saved calibration for the camera now in use.
    func activateCalibrationProfile() {
        guard let cameraID = calibrationCameraID() else { return }
        CameraCalibrationStore.shared.activate(deviceModel: CameraCalibrationStore.deviceModel, cameraID: cameraID)
    }

    func startSensorStateUpdates() {
        guard sensorStateTask == nil else { return }
        sensorStateTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                // STABOPT1214 (W1 S1): skip sensor context polling while session is inactive.
                if await self.session.isRunning {
                    CameraLUTSensorState.shared.update(await self.currentSensorContext())
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    func stopSensorStateUpdates() {
        sensorStateTask?.cancel()
        sensorStateTask = nil
    }

    /// LUTLIVE1101: the controller passes the take's LUT only when nothing else in the take needs
    /// the ungraded leveled frames (no regional/background LUT, aperture blur or denoise).
    func setHorizonLiveLUT(_ item: CameraLUTItem?, intensity: Double) {
        horizonLiveLUT = item.map { ($0, intensity) }
    }

    /// LIGHTVID1114: the controller passes the effect only for a take written from the data output (plain Video).
    func setLiveLightEffect(_ effect: CameraLightEffect?) {
        liveLightEffect = effect.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// REALTIME1116: an audio sample's time in host seconds, the clock the movie's origin is kept on.
    func audioSampleHostSecondsConverter() -> @Sendable (CMTime) -> Double {
        let clock = UncheckedSendableBox(session.synchronizationClock ?? CMClockGetHostTimeClock())
        return { CMSyncConvertTime($0, from: clock.value, to: CMClockGetHostTimeClock()).seconds }
    }

    /// REALTIME1116: the controller passes the HUD state only for a Video take written from the data output.
    func setLiveHUD(_ state: RealtimeMultiCameraPiPState?) {
        liveHUDState = state
    }

    /// SAVEHW1101: bakes the look for the format the camera is delivering, before the take's first frame.
    func makeLiveLUTGrader(_ live: (item: CameraLUTItem, intensity: Double)) -> LiveLUTMetalGrader? {
        guard let grader = LiveLUTMetalGrader(item: live.item, intensity: live.intensity,
                                              sensor: CameraLUTSensorState.shared.current) else { return nil }
        if let format = videoDataMultiplexer.latestVideoFormat { grader.prepare(format: format.description) }
        return grader
    }

    nonisolated static func requestsDepthData(for mode: CameraMode) -> Bool {
        mode == .portrait
    }

    /// MCAUD1019: route changes are system-wide. While the multi-camera session owns the
    /// microphones (the single session is stopped), re-taking the app audio session here
    /// collapsed its per-direction built-in routes (3 -> 1 channel) and the multi-camera
    /// session failed with -11800/-12780. Only the running single session reacts.
    func refreshMicrophoneDirectionAfterRouteChange(requestPreferences: Bool) {
        guard session.isRunning else { return }
        // MICROUTE1026C: one call now does both halves — the refresh resolves the
        // route through the policy and applies it, so there is no second opinion
        // to disagree with. MICAUTO1019's reason for the second call was that
        // apply() used to back off while AirPods owned the route; the policy
        // models that as an input inventory instead of a special case.
        refreshMicrophoneDirection(requestPreferences: requestPreferences)
    }

    func authorizationState() -> CameraAuthorizationState {
        switch CameraHardwareDiscovery.authorizationState(for: .video) {
        case .authorized: return .authorized
        case .restricted: return .restricted
        case .denied: return .denied
        case .notDetermined: return .checking
        case .unavailable: return .unavailable
        }
    }

    func requestAuthorization() async -> CameraAuthorizationState {
        switch authorizationState() {
        case .authorized, .restricted, .denied, .unavailable:
            return authorizationState()
        case .checking:
            let result = await CameraHardwareDiscovery.requestAuthorization(for: .video)
            return Self.cameraAuthorizationState(result)
        }
    }

    func discoverCapabilities(forceRefresh: Bool = false) -> CaptureCapability {
        if !forceRefresh, sensorRegistrySnapshot != nil, capability != .unavailable {
            return refreshedActiveCapability()
        }
        let discovery = CameraHardwareDiscovery.discoverySession()
        let devices = discovery.devices
        var result = CaptureCapability()
        var formatIDs = Set<String>()
        var formatSnapshotsByID: [String: CameraDeviceFormatSnapshot] = [:]
        var sensorRegistryDescriptors: [SensorRegistryDescriptor] = []
        var supportsStillImageStabilization = false
        var maximumPhotoDimensions: CameraDevicePhotoDimensions?

        for device in devices {
            let position: CameraLensPosition = device.position == .front ? .front : .back
            let nativeFormats = device.formats
            let formatSnapshot = CameraHardwareDiscovery.formatSnapshot(for: device)
            formatSnapshotsByID[device.uniqueID] = formatSnapshot
            sensorRegistryDescriptors.append(formatSnapshot.sensorRegistryDescriptor)
            let descriptor = formatSnapshot.sensorRegistryDescriptor
            let supportsDepth = descriptor.supportsDepth
            supportsStillImageStabilization = supportsStillImageStabilization
                || formatSnapshot.supportsHighPhotoQuality
            if let candidate = formatSnapshot.maximumPhotoDimensions {
                let candidatePixelCount = Int64(candidate.width) * Int64(candidate.height)
                if let current = maximumPhotoDimensions {
                    if candidatePixelCount > Int64(current.width) * Int64(current.height) {
                        maximumPhotoDimensions = candidate
                    }
                } else {
                    maximumPhotoDimensions = candidate
                }
            }
            let displayZoomMultiplier = Double(device.displayVideoZoomFactorMultiplier)
            let referenceWideFOV = devices.first {
                $0.position == device.position && $0.deviceType == .builtInWideAngleCamera
            }?.activeFormat.videoFieldOfView ?? device.activeFormat.videoFieldOfView
            let fieldOfView = max(device.activeFormat.videoFieldOfView, 1)
            let nativeZoom = tan(Double(referenceWideFOV) * .pi / 360)
                / tan(Double(fieldOfView) * .pi / 360)
            for format in formatSnapshot.formats {
                let ranges = format.frameRateRanges
                guard !ranges.isEmpty else { continue }

                // Aggregate feature capabilities before the per-range format
                // de-duplication below. AVFoundation can expose two formats
                // with the same dimensions/FPS but different feature flags;
                // otherwise a non-cinematic entry can hide the cinematic one.
                result.supportsHDR = result.supportsHDR || format.supportsHDR
                result.supportsSlowMotion = result.supportsSlowMotion
                    || ranges.contains { $0.maximumFrameRate >= 120 }
                result.supportsSpatialVideo = result.supportsSpatialVideo || format.supportsSpatialVideo
                if format.supportsCinematicVideo {
                    result.supportsCinematic = true
                    let minimumAperture = format.minimumSimulatedAperture
                    let maximumAperture = format.maximumSimulatedAperture
                    if minimumAperture > 0 {
                        result.cinematicMinimumAperture = result.cinematicMinimumAperture == 0
                            ? minimumAperture
                            : min(result.cinematicMinimumAperture, minimumAperture)
                    }
                    if maximumAperture > 0 {
                        result.cinematicMaximumAperture = max(
                            result.cinematicMaximumAperture,
                            maximumAperture
                        )
                    }
                    if format.defaultSimulatedAperture > 0,
                       result.cinematicDefaultAperture == 0 {
                        result.cinematicDefaultAperture = format.defaultSimulatedAperture
                    }
                    let minimumZoom = format.minimumCinematicZoomFactor * displayZoomMultiplier
                    result.cinematicMinimumZoomFactor = result.cinematicMinimumZoomFactor == 0
                        ? minimumZoom
                        : min(result.cinematicMinimumZoomFactor, minimumZoom)
                    result.cinematicMaximumZoomFactor = max(
                        result.cinematicMaximumZoomFactor,
                        format.maximumCinematicZoomFactor * displayZoomMultiplier
                    )
                    if let cinematicFrameRate = format.cinematicFrameRateRange {
                        result.cinematicMinimumFrameRate = result.cinematicMinimumFrameRate == 0
                            ? cinematicFrameRate.minimumFrameRate
                            : min(result.cinematicMinimumFrameRate, cinematicFrameRate.minimumFrameRate)
                        result.cinematicMaximumFrameRate = max(
                            result.cinematicMaximumFrameRate,
                            cinematicFrameRate.maximumFrameRate
                        )
                    }
                }

                for range in ranges {
                    let minimumFrameRate = range.minimumFrameRate
                    let maximumFrameRate = range.maximumFrameRate
                    guard minimumFrameRate.isFinite,
                          maximumFrameRate.isFinite,
                          minimumFrameRate >= 0,
                          maximumFrameRate >= minimumFrameRate,
                          maximumFrameRate > 0 else { continue }
                    let colorKey = format.supportedColorSpaceRawValues.map(String.init).joined(separator: ",")
                    let id = "\(device.uniqueID)-\(format.deviceOrder)-\(format.width)x\(format.height)-\(minimumFrameRate)-\(maximumFrameRate)-\(colorKey)"
                    guard formatIDs.insert(id).inserted else { continue }
                    result.formats.append(
                        CameraFormat(
                            id: id,
                            deviceID: device.uniqueID,
                            position: position,
                            width: format.width,
                            height: format.height,
                            minimumFrameRate: minimumFrameRate,
                            maximumFrameRate: maximumFrameRate,
                            pixelFormatType: format.pixelFormatType,
                            supportsHDR: format.supportsHDR,
                            supportsMultiCam: format.supportsMultiCam,
                            supportsCinematicVideo: format.supportsCinematicVideo,
                            supportsSpatialVideo: format.supportsSpatialVideo,
                            supportedColorSpaceRawValues: format.supportedColorSpaceRawValues,
                            supportedStabilizationModes: [AVCaptureVideoStabilizationMode.standard, .cinematic, .cinematicExtended, .cinematicExtendedEnhanced]
                                .filter { nativeFormats.indices.contains(format.deviceOrder)
                                    && nativeFormats[format.deviceOrder].isVideoStabilizationModeSupported($0) }
                                .map(\.rawValue),
                            cinematicMinimumFrameRate: format.cinematicFrameRateRange?.minimumFrameRate,
                            cinematicMaximumFrameRate: format.cinematicFrameRateRange?.maximumFrameRate
                        )
                    )
                }
            }

            var lens = CameraLens(
                id: device.uniqueID,
                position: position,
                kind: lensKind(for: device.deviceType),
                localizedName: device.localizedName,
                minimumZoomFactor: device.minAvailableVideoZoomFactor * displayZoomMultiplier,
                maximumZoomFactor: device.maxAvailableVideoZoomFactor * displayZoomMultiplier,
                supportsFlash: device.hasFlash,
                supportsTorch: device.hasTorch,
                supportsDepth: supportsDepth,
                nativeZoomFactor: max(0.1, descriptor.isVirtualDevice
                    ? nativeZoom
                    // ZMPHYS2801: a physical lens's optical factor is its display
                    // zoom multiplier (0.5 / 1 / 4 / 5… per model). The FOV ratio
                    // of the active formats drifts (4x read as ~3.6x → "digital").
                    : Double(device.minAvailableVideoZoomFactor) * displayZoomMultiplier),
                isVirtualDevice: descriptor.isVirtualDevice,
                minimumFocusDistanceMillimeters: device.minimumFocusDistance
            )
            if #available(iOS 27, *) {
                lens.supportsVariableAperture = device.formats.contains {
                    $0.maxLensAperture > $0.minLensAperture + 0.01
                }
            }
            result.lenses.append(lens)
            result.supportsFlash = result.supportsFlash || device.hasFlash
            result.supportsTorch = result.supportsTorch || device.hasTorch
            result.supportsDepth = result.supportsDepth || supportsDepth
            if position == .front { result.hasFrontCamera = true }
            if position == .back { result.hasBackCamera = true }
        }

        result.lenses.sort { $0.localizedName < $1.localizedName }
        result.formats.sort { lhs, rhs in
            if lhs.width == rhs.width { return lhs.height < rhs.height }
            return lhs.width < rhs.width
        }
        result.supportsRAW = photoOutput.isAppleProRAWSupported
        result.lensOffersBayerRAW = calibrationRAWAvailable()
        result.photoQuality.supportsHEIF = photoOutput.availablePhotoCodecTypes.contains(.hevc)
        result.photoQuality.supportsZeroShutterLag = photoOutput.isZeroShutterLagSupported
        result.photoQuality.supportsResponsiveCapture = photoOutput.isResponsiveCaptureSupported
        result.photoQuality.supportsDeferredDelivery = photoOutput.sgAutoDeferredPhotoDeliverySupported
        result.photoQuality.supportsVirtualDeviceFusion = photoOutput.isVirtualDeviceFusionSupported
        result.photoQuality.supportsContentAwareDistortionCorrection = photoOutput.isContentAwareDistortionCorrectionSupported
        result.photoQuality.supportsStillImageStabilization = supportsStillImageStabilization
        if let maximumPhotoDimensions {
            result.photoQuality.maximumPhotoWidth = Int(maximumPhotoDimensions.width)
            result.photoQuality.maximumPhotoHeight = Int(maximumPhotoDimensions.height)
        }
        // This property is false while a movie output is attached.  Preserve
        // the hardware result learned from the still-photo graph so the
        // capability matrix remains stable while the user is in Video mode.
        result.supportsLivePhoto = hardwareSupportsLivePhoto || photoOutput.isLivePhotoCaptureSupported
        result.supportsProRes = movieOutput.availableVideoCodecTypes.contains(.proRes422)
        result.supportsAudio = CameraHardwareDiscovery.defaultAudioDevice() != nil
        // LIDAR1024T: the depth monitor runs on the rear LiDAR depth camera. Discovering it here
        // is what lets the control say "needs a LiDAR sensor" instead of silently doing nothing
        // on devices that report depth for photos only.
        result.hasRearLiDARDepthDevice = !CameraHardwareDiscovery.discoverVideoDevices(
            position: .back,
            deviceTypes: [.builtInLiDARDepthCamera]
        ).isEmpty
        result.supportsVideoStabilization = devices.contains {
            $0.activeFormat.isVideoStabilizationModeSupported(.auto)
        }
        result.supportsCameraControls = session.supportsControls
        result.supportsDualCapture = false
        result.supportsDualAspect = result.hasBackCamera || result.hasFrontCamera
        result.supportsCreator = result.hasBackCamera || result.hasFrontCamera
        result.supportsPortraitLighting = result.supportsDepth
            || result.hasBackCamera
            || result.hasFrontCamera
        result.supportsPano = false
        result.supportsSpatialPhoto = false
        result.supportsPauseResume = true
        result.supportsPhotoDuringRecording = true
        result.supportsBurst = true
        result.supportsQuickTake = true
        result.supportsAEAFLock = devices.contains {
            $0.isFocusModeSupported(.locked) && $0.isExposureModeSupported(.locked)
        }
        result.supportsAutoMacro = currentVideoInput.map {
            CameraMacroFocusControl.supportsControl(for: $0.device, prioritizesPhysicalLens: currentSettings.mode == .cinematic)
        } ?? false
        // PANDEL1001: no runtime capability may restore the removed mode.
        if let activeDevice = currentVideoInput?.device {
            let activeDimensions = CMVideoFormatDescriptionGetDimensions(activeDevice.activeFormat.formatDescription)
            result.activeVideoDeviceID = activeDevice.uniqueID
            result.activeVideoResolution = CaptureVideoResolution(
                width: Int(activeDimensions.width),
                height: Int(activeDimensions.height)
            )
            result.activeVideoFrameRate = activeVideoFrameRate(for: activeDevice)
            result.zoomPresets = zoomPresets(for: activeDevice, mode: currentSettings.mode)
            if currentSettings.mode == .cinematic,
               let range = cinematicDisplayZoomRange(for: activeDevice) {
                result.cinematicMinimumZoomFactor = range.minimum
                result.cinematicMaximumZoomFactor = range.maximum
            }
            result.minimumISO = activeDevice.activeFormat.minISO
            result.maximumISO = activeDevice.activeFormat.maxISO
            result.minimumExposureDurationSeconds = CMTimeGetSeconds(
                activeDevice.activeFormat.minExposureDuration
            )
            result.maximumExposureDurationSeconds = CMTimeGetSeconds(
                activeDevice.activeFormat.maxExposureDuration
            )
            result.maximumWhiteBalanceGain = activeDevice.maxWhiteBalanceGain
            result.supportsManualExposure = activeDevice.isExposureModeSupported(.custom)
            result.supportsManualFocus = activeDevice.isFocusModeSupported(.locked)
            result.supportsManualWhiteBalance = activeDevice.isWhiteBalanceModeSupported(.locked)
            result.zoomReadback = zoomReadback(
                for: activeDevice,
                requestedDisplayFactor: currentSettings.zoomFactor,
                lenses: result.lenses
            )
        }
        if currentSettings.mode == .cinematic {
            result.zoomPresets = cinematicZoomPresets(
                for: devices,
                settings: currentSettings
            )
        }
        if let activeDevice = currentVideoInput?.device {
            let snapshot = formatSnapshotsByID[activeDevice.uniqueID]
                ?? CameraHardwareDiscovery.formatSnapshot(for: activeDevice)
            formatSnapshotsByID[activeDevice.uniqueID] = snapshot
            result.supportedPhotoResolutions = supportedPhotoResolutions(
                from: snapshot.supportedPhotoDimensions
            )
        }
        result.supportedVideoCodecs = [.h264, .hevc]
        if result.supportsProRes { result.supportedVideoCodecs.append(.proRes422) }
        result.cinematicStatus = cinematicCapabilityStatus(
            for: result,
            device: currentVideoInput?.device,
            input: currentVideoInput
        )
        result.hardwareApertureStatus = hardwareApertureCapabilityStatus(
            device: currentVideoInput?.device
        )
        capability = result
        devicePhotoDimensionsByID = formatSnapshotsByID.mapValues {
            $0.supportedPhotoDimensions
        }
        sensorRegistryGeneration &+= 1
        let supportedSets = discovery.supportedMultiCamDeviceSets.map { deviceSet in
            deviceSet.map(\.uniqueID)
        }
        sensorRegistrySnapshot = SensorRegistrySnapshot(
            generation: sensorRegistryGeneration,
            descriptors: sensorRegistryDescriptors,
            supportedMultiCameraSets: supportedSets
        )
        CameraDiagnostics.shared.record("sensor_registry_bootstrapped", fields: [
            "generation": String(sensorRegistryGeneration),
            "sensor_count": String(sensorRegistrySnapshot?.descriptors.count ?? 0),
            "physical_sensor_count": String(sensorRegistrySnapshot?.physicalDescriptors.count ?? 0),
            "multicam_set_count": String(supportedSets.count)
        ])
        // Discovery describes supported formats. Once the graph is configured,
        // publish the output's applied raster as well, including the first start.
        return isConfigured ? refreshedActiveCapability() : result
    }

    func sensorRegistryReadback() -> String {
        sensorRegistrySnapshot?.readbackValue ?? "state=uninitialized"
    }

    func invalidateSensorRegistry(reason: String) {
        sensorRegistrySnapshot = nil
        devicePhotoDimensionsByID.removeAll(keepingCapacity: false)
        capability = .unavailable
        CameraDiagnostics.shared.record("sensor_registry_invalidated", fields: [
            "reason": reason,
            "next_generation": String(sensorRegistryGeneration &+ 1)
        ])
    }

    func start(
        settings: ShotGuideCaptureSettings = .default,
        checkpoint: @escaping @Sendable () async throws -> Void = {}
    ) async throws -> CaptureCapability {
        let settings = settings.enforcingAudioPolicy()
        try await checkpoint()
        // SHUTFREE1101: the shutter is released before a photo finishes processing, so a mode or
        // format change can arrive meanwhile; let those photos finish before the graph is rebuilt.
        await waitForPhotosInFlight()
        lifecycle = .configuring
        // BOOTSPD001: sensor startup must not wait for Photos permission or
        // pending-media writes. Saving requests authorization when needed.
        CameraDiagnostics.shared.record("single_session_start_begin", fields: [
            "mode": settings.mode.rawValue,
            "session_running": String(session.isRunning)
        ])
        let authorization = await requestAuthorization()
        try await checkpoint()
        guard authorization == .authorized else {
            lifecycle = .failed
            throw error(for: authorization)
        }
        let horizonSupportResolution = resolveHorizonLockSupport(
            for: settings,
            resolvedDevice: nil
        )
        let horizonSupport = horizonSupportResolution.support
        guard horizonSupport.isSupported else {
            lifecycle = .failed
            throw CaptureError.unsupported(horizonSupport.reason ?? "Horizon Lock")
        }
        currentSettings = settings
        try await checkpoint()
        do {
            try configureSession(
                for: settings,
                horizonSupportResolution: horizonSupportResolution
            )
            CameraDiagnostics.shared.record("single_session_configuration_completed", fields: [
                "mode": settings.mode.rawValue,
                "input_count": String(session.inputs.count),
                "output_count": String(session.outputs.count),
                "video_data_output_attached": String(
                    session.outputs.contains(where: { $0 === videoDataOutput })
                )
            ])
        } catch {
            lifecycle = .failed
            throw error
        }
        try await checkpoint()
        if !session.isRunning {
            // Prefetch Core Motion for Horizon Lock to reduce 0.5-1.5s start delay
            CoreMotionHorizonLockSource.prefetch()
            CameraDiagnostics.shared.record("single_session_start_running_requested", fields: [
                "mode": settings.mode.rawValue
            ])
            try startSessionWithWatchdog(phase: "start", mode: settings.mode)
        }
        try await checkpoint()
        try await waitForRunningSession(phase: "start", mode: settings.mode, checkpoint: checkpoint)
        prepareStillPhotoSettings(for: settings)
        refreshMicrophoneDirection()
        beginHorizonLockReadinessWatch()
        try await checkpoint()
        CameraDiagnostics.shared.record("single_session_start_running_completed", fields: [
            "mode": settings.mode.rawValue,
            "session_running": String(session.isRunning),
            "session_interrupted": String(session.isInterrupted)
        ])
        // The first single-camera start is also the one-time physical-sensor
        // bootstrap. Subsequent starts reuse the cached registry and only
        // refresh active-device fields.
        let discovered = capability == .unavailable
            ? discoverCapabilities()
            : refreshedActiveCapability()
        try await checkpoint()
        lifecycle = .ready
        return discovered
    }

    /// FSTALL1026A: starts the already-configured session under a watchdog.
    ///
    /// On 2026-10-26 the app froze for good when `startRunning()` never returned
    /// during a portrait mode switch: the call held the session runtime's lifecycle
    /// lock, so nothing could replace the wedged session. The runtime no longer
    /// holds that lock across the call and reports a timeout instead, which turns a
    /// permanent freeze into a start failure the caller's recovery path can rebuild
    /// from a fresh session.
    func startSessionWithWatchdog(phase: String, mode: CameraMode) throws {
        let timeout = SingleCameraSessionRuntime.startTimeout
        awaitsFirstStillAfterStart = true
        let outcome = sessionRuntime.startRunning(timeout: timeout)
        guard outcome != .timedOut else {
            lifecycle = .failed
            CameraDiagnostics.shared.record("camera_session_start_watchdog_fired", fields: [
                "phase": phase,
                "mode": mode.rawValue,
                "timeout_ms": String(Int(timeout / .milliseconds(1))),
                // REVTOP1027: never read the wedged session. Its start thread still holds the
                // session lock, so `isRunning` here would park this actor for good.
                "session_running": "wedged",
                "quarantined_sessions": String(sessionRuntime.processLifetimeQuarantineCount)
            ])
            throw CaptureError.sessionStartTimedOut
        }
        startSensorStateUpdates()
    }

    // SENSINIT1021: a session that is interrupted the moment it starts (the app is not yet
    // foreground active, or another client still holds the camera) usually becomes usable
    // within a second or two. Wait that long instead of failing at once; the controller
    // retries the same settings if the grace runs out.
    private func waitForRunningSession(
        phase: String,
        mode: CameraMode,
        checkpoint: @escaping @Sendable () async throws -> Void
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: SingleCameraStartReadinessPolicy.interruptionGrace)
        let initial = SingleCameraStartReadinessPolicy.classify(
            sessionRunning: session.isRunning,
            sessionInterrupted: session.isInterrupted
        )
        var state = initial
        var polls = 0
        while state != .running, clock.now < deadline {
            try await checkpoint()
            try await Task.sleep(for: SingleCameraStartReadinessPolicy.pollInterval)
            polls += 1
            state = SingleCameraStartReadinessPolicy.classify(
                sessionRunning: session.isRunning,
                sessionInterrupted: session.isInterrupted
            )
        }
        if polls > 0 {
            CameraDiagnostics.shared.record("single_session_start_readiness_wait", fields: [
                "phase": phase,
                "mode": mode.rawValue,
                "initial_state": initial.rawValue,
                "final_state": state.rawValue,
                "polls": String(polls)
            ])
        }
        guard state == .running else {
            lifecycle = .failed
            CameraDiagnostics.shared.record("single_session_start_running_timeout", fields: [
                "phase": phase,
                "mode": mode.rawValue,
                "state": state.rawValue,
                "grace_ms": String(Int(SingleCameraStartReadinessPolicy.interruptionGrace / .milliseconds(1)))
            ])
            throw CaptureError.cameraUnavailable
        }
    }

    /// Rebuilds the active single-camera graph in place. Authorization and
    /// physical-device discovery were already completed by `start`, so normal
    /// mode and lens transitions keep the same session and frame sink alive.
    func reconfigure(
        settings: ShotGuideCaptureSettings,
        videoFrameSink nextVideoFrameSink: AVCaptureVideoDataOutputSampleBufferDelegate? = nil,
        generation: CaptureGeneration? = nil,
        checkpoint: @escaping @Sendable () async throws -> Void = {}
    ) async throws -> CaptureCapability {
        // MODSW1015A: per-phase wall time of one warm reconfiguration.
        let phaseStart = ProcessInfo.processInfo.systemUptime
        var phaseMarks: [(String, Double)] = []
        func markPhase(_ name: String) {
            phaseMarks.append((name, (ProcessInfo.processInfo.systemUptime - phaseStart) * 1_000))
        }
        let settings = settings.enforcingAudioPolicy()
        try await checkpoint()
        markPhase("checkpoint")
        guard authorizationState() == .authorized else {
            throw error(for: authorizationState())
        }
        guard isConfigured, session.isRunning else {
            throw CaptureError.notConfigured
        }
        let horizonSupportResolution = resolveHorizonLockSupport(
            for: settings,
            resolvedDevice: nil
        )
        markPhase("horizon_support")
        let horizonSupport = horizonSupportResolution.support
        guard horizonSupport.isSupported else {
            throw CaptureError.unsupported(horizonSupport.reason ?? "Horizon Lock")
        }
        try await checkpoint()
        // MODBEN1002: stage the consumer inside the existing configuration
        // transaction. Clearing/readding outputs via advance/set beforehand
        // committed the old graph twice and restarted sensor delivery.
        if let generation {
            guard videoFrameSinkGeneration.map({ generation.rawValue >= $0.rawValue }) ?? true else {
                throw CancellationError()
            }
            videoFrameSinkGeneration = generation
            videoFrameSink = nextVideoFrameSink
            videoFrameQueue = nil
            videoDataMultiplexer.setSink(nextVideoFrameSink, generation: generation)
            videoFrameSinkRebindRequestedCount &+= 1
            videoFrameSinkRebindAppliedCount &+= 1
            CameraDiagnostics.shared.record("video_frame_sink_rebind", fields: [
                "outcome": "applied", "reason": "batched_reconfiguration",
                "generation": String(generation.rawValue),
                "sink_present": String(nextVideoFrameSink != nil),
                "requested_count": String(videoFrameSinkRebindRequestedCount),
                "applied_count": String(videoFrameSinkRebindAppliedCount),
                "no_op_count": String(videoFrameSinkRebindNoOpCount)
            ])
        }
        // The observed failure occurred while the old 4032x3024 graph was
        // still delivering into the newly configured 1080p Horizon pipeline.
        // Stop the graph before changing its outputs/format; restart only after
        // the entire configuration and processor are ready.
        let nextGraph = CaptureGraphDescriptor.forSettings(
            settings, sharesMovieData: usesSharedHighRateMovieData(for: settings))
        let audioTopologyChanged = activeGraph.map {
            SingleCameraGraphPolicy.requiresStoppedAudioTransition(from: $0, to: nextGraph)
        } ?? false
        if audioTopologyChanged {
            sessionRuntime.stopRunning()
            CameraDiagnostics.shared.record("single_audio_graph_reconfiguration_stopped", fields: [
                "from_mode": lastConfiguredSettings?.mode.rawValue ?? "none",
                "to_mode": settings.mode.rawValue,
                "previous_audio": String(activeGraph?.audioInput ?? false),
                "next_audio": String(nextGraph.audioInput),
                "previous_movie": String(activeGraph?.movieOutput ?? false),
                "next_movie": String(nextGraph.movieOutput),
                "running_after_stop": String(session.isRunning)
            ])
        }
        if Self.requiresStoppedHorizonTransition(previous: lastConfiguredSettings, next: settings) {
            sessionRuntime.stopRunning()
            horizonLockProcessor?.stop()
            CameraDiagnostics.shared.record("horizon_graph_reconfiguration_stopped", fields: [
                "running_after_stop": String(session.isRunning),
                "requested_mode": settings.horizonLockMode.rawValue
            ])
        }
        markPhase("sink_and_audio_stop")
        currentSettings = settings
        try configureSession(
            for: settings,
            horizonSupportResolution: horizonSupportResolution
        )
        markPhase("configure_session")
        try await checkpoint()
        if !session.isRunning {
            try startSessionWithWatchdog(phase: "reconfigure", mode: settings.mode)
        }
        prepareStillPhotoSettings(for: settings)
        markPhase("start_running")
        try await checkpoint()
        try await waitForRunningSession(phase: "reconfigure", mode: settings.mode, checkpoint: checkpoint)
        beginHorizonLockReadinessWatch()
        try await checkpoint()
        let discovered = discoverCapabilities()
        markPhase("discover_capabilities")
        try await checkpoint()
        lifecycle = .ready
        var timingFields = ["mode": settings.mode.rawValue]
        var previousMark = 0.0
        for (name, elapsed) in phaseMarks {
            timingFields[name + "_ms"] = String(format: "%.1f", elapsed - previousMark)
            previousMark = elapsed
        }
        timingFields["total_ms"] = String(format: "%.1f", previousMark)
        CameraDiagnostics.shared.record("single_reconfigure_phase_timing", fields: timingFields)
        return discovered
    }

    func stop() {
        zoomOperationGeneration &+= 1
        horizonLowLightTask?.cancel()
        horizonLowLightTask = nil
        stopSensorStateUpdates()
        cancelNightSceneMonitor()
        sessionRuntime.stopRunning()
        releaseHorizonAudioSession()
        cancelHorizonLockReadinessWatch()
        horizonLockProcessor?.stop()
    }

    /// Releases the current capture graph after a lifecycle or session-family
    /// transition. The next `start` rebuilds every connection on the actor's
    /// serialized executor, so an old renderer cannot keep receiving frames.
    func reset() {
        stageOrphanedMovieTakeForReset()
        recordingLifecycleGeneration &+= 1
        zoomOperationGeneration &+= 1
        horizonLowLightTask?.cancel()
        horizonLowLightTask = nil
        stopSensorStateUpdates()
        cancelNightSceneMonitor()
        if movieContinuation != nil {
            CameraDiagnostics.shared.record("recording_stop_cancelled_for_graph_reset")
            completeMovieRecording(.failure(CaptureError.cancelled))
        }
        if !photoRequests.isEmpty {
            CameraDiagnostics.shared.record("photo_capture_cancelled_for_graph_reset",
                                            fields: ["in_flight": String(photoRequests.count)])
            for id in Array(photoRequests.keys) {
                endPhotoRequestEarly(id: id, reason: .graphReset, error: CaptureError.cancelled)
            }
        }
        if focusContinuation != nil {
            CameraDiagnostics.shared.record("focus_lock_cancelled_for_graph_reset")
            completeFocusLock(.failure(CaptureError.cancelled))
        }
        if movieStartContinuation != nil {
            CameraDiagnostics.shared.record("recording_start_cancelled_for_graph_reset")
            completeMovieStart(.failure(CaptureError.cancelled))
        }
        // MODSW1015A: graph-crossing transitions pay for this stop before rebuilding.
        let resetStopStart = ProcessInfo.processInfo.systemUptime
        sessionRuntime.stopRunning()
        let resetStopMilliseconds = (ProcessInfo.processInfo.systemUptime - resetStopStart) * 1_000
        CameraDiagnostics.shared.record("single_reset_stop_timing", fields: [
            "stop_running_ms": String(format: "%.1f", resetStopMilliseconds),
            "had_depth_output": String(session.outputs.contains { $0 === depthDataOutput })
        ])
        releaseHorizonAudioSession()
        CoreMotionHorizonLockSource.cancelPrefetch()
        timeLapseRecorder?.cancel()
        timeLapseRecorder = nil
        horizonLockRecorder?.cancel()
        horizonLockRecorder = nil
        horizonLockProcessor?.setLiveLUT(nil, intensity: 0)   // LUTLIVE1101
        liveLightEffect = nil
        liveHUDState = nil
        liveLUTFrameGrader = nil
        horizonLiveLUTActive = false
        horizonLiveLUT = nil
        cancelHorizonLockReadinessWatch()
        horizonLockProcessor?.stop()
        horizonLockProcessor = nil
        horizonLockAudioDelegate = nil
        videoFrameSink = nil
        videoFrameQueue = nil
        videoDataMultiplexer.detachAll()
        videoDataMultiplexer.setSink(nil)
        videoDataMultiplexer.setHorizonLock(processor: nil, sink: nil, transformObserver: nil)
        videoDataOutput.setSampleBufferDelegate(nil, queue: nil)
        depthDataOutput.setDelegate(nil, callbackQueue: nil)
        audioDataOutput.setSampleBufferDelegate(nil, queue: nil)
        let replacement = sessionRuntime.recreateSessionPreservingFamily()
        renewSessionOutputs()
        CameraDiagnostics.shared.record("single_session_recreated_after_reset", fields: [
            "family": replacement is AVCaptureMultiCamSession ? "multi" : "single",
            "retired_quarantine_count": String(sessionRuntime.processLifetimeQuarantineCount)
        ])

        currentVideoInput = nil
        currentAudioInput = nil
        preparedAudioInput = nil
        audioWaveformDelegate = nil
        audioWaveformRouteID = nil
        focusContinuation = nil
        focusTimeoutTask?.cancel()
        focusTimeoutTask = nil
        movieDelegate = nil
        movieStartContinuation = nil
        movieStartTimeoutTask?.cancel()
        movieStartTimeoutTask = nil
        movieContinuation = nil
        movieStopTimeoutTask?.cancel()
        movieStopTimeoutTask = nil
        recordingSettings = nil
        recordingURL = nil
        recordingMetadataSnapshot = nil
        captureControls.removeAll(keepingCapacity: false)
        activeGraph = nil
        hardwareSupportsLivePhoto = false
        lastConfiguredSettings = nil
        configuredCaptureFrameRate = 0
        isConfigured = false
        lifecycle = .idle
    }

    /// RECFAIL1116: a movie-output take still finishing when the graph is reset (a stop that failed or timed
    /// out and was forced down) keeps its delegate and URL under its own generation, so the late `didFinish`
    /// saves it as the stop-timeout notice promises instead of being dropped as a stale callback.
    private func stageOrphanedMovieTakeForReset() {
        guard let url = recordingURL, let delegate = movieDelegate,
              movieOutput.isRecording || stopTimedOutRecordingURL != nil
                || FileManager.default.fileExists(atPath: url.path) else { return }
        let generation = recordingLifecycleGeneration
        orphanedMovieTakes[generation] = OrphanedMovieTake(
            url: url, delegate: delegate,
            saveToPhotos: (recordingSettings?.saveToPhotos ?? true) || savesSystemEndedTake,
            metadataSnapshot: recordingMetadataSnapshot)
        stopTimedOutRecordingURL = nil
        CameraDiagnostics.shared.record("recording_handed_off_for_graph_reset", fields: [
            "audit": "RECFAIL1116", "movie_output_recording": String(movieOutput.isRecording)])
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(120))
            await self?.forgetOrphanedMovieTake(generation: generation)
        }
    }

    private func forgetOrphanedMovieTake(generation: UInt64) {
        guard let take = orphanedMovieTakes.removeValue(forKey: generation) else { return }
        CameraDiagnostics.shared.record("recording_handoff_finish_never_arrived", fields: [
            "audit": "RECFAIL1116", "file_exists": String(FileManager.default.fileExists(atPath: take.url.path))])
    }

    /// RECFAIL1116: the late `didFinish` of a take handed off by `reset()`. A cleanly finished movie goes to
    /// Photos like an unsolicited finish (UNSOL1019); a movie that finished with an error keeps its bytes
    /// under the recovery name. Nothing is deleted.
    func finishOrphanedMovieTake(url: URL?, error: Error?, generation: UInt64) {
        guard let take = orphanedMovieTakes.removeValue(forKey: generation) else { return }
        let fileURL = take.url
        _ = url
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            CameraDiagnostics.shared.record("recording_handoff_finished_without_file", fields: ["audit": "RECFAIL1116"])
            return
        }
        guard error == nil else {
            let preserved = CaptureCallbackDeadline.preservedIncompleteOutput(at: fileURL)
            if preserved != nil { try? FileManager.default.removeItem(at: fileURL) }
            CameraDiagnostics.shared.record("recording_handoff_preserved_for_recovery", fields: [
                "audit": "RECFAIL1116", "recovery_file": preserved?.lastPathComponent ?? "none",
                "error": error.map { String(describing: $0) } ?? "none"])
            return
        }
        CameraDiagnostics.shared.record("recording_handoff_finished", fields: [
            "audit": "RECFAIL1116", "save_to_photos": String(take.saveToPhotos)])
        guard take.saveToPhotos else { return }
        let snapshot = take.metadataSnapshot
        Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await self.saveVideoToLibrary(fileURL, metadataSnapshot: snapshot)
                CameraDiagnostics.shared.record("recording_handoff_saved", fields: ["audit": "RECFAIL1116"])
            } catch {
                // The file stays in app storage; nothing is deleted on a failed save.
                CameraDiagnostics.shared.record(error: error, event: "recording_handoff_save_failed")
            }
        }
    }

    /// The output a take with these settings is written from, and so the one whose connection carries its
    /// stabilization. GRIDNIGHT1112: a take written from the data output (4:3 crop, live grade:
    /// `sharesHighRateMovieData`) has no movie output; reading that one gave no mode (-99) and an empty Action readback.
    func recordingOutput(for settings: ShotGuideCaptureSettings) -> AVCaptureOutput {
        VideoRecordingOutputPolicy.recordsFromVideoDataOutput(
            mode: settings.mode, singleCameraMode: settings.singleCameraMode,
            horizonLockEnabled: settings.horizonLockMode.isEnabled,
            timeLapseIntervalSeconds: settings.timeLapseIntervalSeconds,
            sharesHighRateMovieData: settings.sharesHighRateMovieData) ? videoDataOutput : movieOutput
    }

    func refreshedActiveCapability() -> CaptureCapability {
        guard capability != .unavailable else { return capability }
        var result = capability
        let stabilizationConnection = recordingOutput(for: currentSettings).connection(with: .video)
        result.preferredVideoStabilizationModeRawValue = stabilizationConnection?.preferredVideoStabilizationMode.rawValue
        result.activeVideoStabilizationModeRawValue = stabilizationConnection?.activeVideoStabilizationMode.rawValue
        result.supportsRAW = photoOutput.isAppleProRAWSupported
        result.lensOffersBayerRAW = calibrationRAWAvailable()
        let photoDimensions = photoOutput.maxPhotoDimensions
        if photoDimensions.width > 0, photoDimensions.height > 0 {
            result.activePhotoResolution = CapturePhotoResolution(
                width: Int(photoDimensions.width), height: Int(photoDimensions.height)
            )
        } else {
            result.activePhotoResolution = nil
        }
        if let activeDevice = currentVideoInput?.device {
            result.supportsAutoMacro = CameraMacroFocusControl.supportsControl(
                for: activeDevice, prioritizesPhysicalLens: currentSettings.mode == .cinematic)
            let dimensions = CMVideoFormatDescriptionGetDimensions(activeDevice.activeFormat.formatDescription)
            result.activeVideoDeviceID = activeDevice.uniqueID
            result.activeVideoResolution = CaptureVideoResolution(
                width: Int(dimensions.width),
                height: Int(dimensions.height)
            )
            result.activeVideoFrameRate = activeVideoFrameRate(for: activeDevice)
            result.zoomPresets = zoomPresets(for: activeDevice, mode: currentSettings.mode)
            if currentSettings.mode == .cinematic,
               let range = cinematicDisplayZoomRange(for: activeDevice) {
                result.cinematicMinimumZoomFactor = range.minimum
                result.cinematicMaximumZoomFactor = range.maximum
            }
            result.minimumISO = activeDevice.activeFormat.minISO
            result.maximumISO = activeDevice.activeFormat.maxISO
            result.minimumExposureDurationSeconds = CMTimeGetSeconds(
                activeDevice.activeFormat.minExposureDuration
            )
            result.maximumExposureDurationSeconds = CMTimeGetSeconds(
                activeDevice.activeFormat.maxExposureDuration
            )
            result.maximumWhiteBalanceGain = activeDevice.maxWhiteBalanceGain
            result.supportsManualExposure = activeDevice.isExposureModeSupported(.custom)
            result.supportsManualFocus = activeDevice.isFocusModeSupported(.locked)
            result.supportsManualWhiteBalance = activeDevice.isWhiteBalanceModeSupported(.locked)
            let photoDimensions = devicePhotoDimensionsByID[activeDevice.uniqueID]
                ?? CameraHardwareDiscovery.formatSnapshot(for: activeDevice).supportedPhotoDimensions
            devicePhotoDimensionsByID[activeDevice.uniqueID] = photoDimensions
            result.supportedPhotoResolutions = supportedPhotoResolutions(
                from: photoDimensions
            )
            result.zoomReadback = zoomReadback(
                for: activeDevice,
                requestedDisplayFactor: currentSettings.zoomFactor,
                lenses: result.lenses
            )
        }
        if currentSettings.mode == .cinematic {
            result.zoomPresets = cinematicZoomPresets(
                for: discoverDevices().filter {
                    $0.position == (currentSettings.position == .front ? .front : .back)
                },
                settings: currentSettings
            )
        }
        result.cinematicStatus = cinematicCapabilityStatus(
            for: result,
            device: currentVideoInput?.device,
            input: currentVideoInput
        )
        result.hardwareApertureStatus = hardwareApertureCapabilityStatus(
            device: currentVideoInput?.device
        )
        result.supportsLivePhoto = hardwareSupportsLivePhoto || photoOutput.isLivePhotoCaptureSupported
        capability = result
        return result
    }

    /// Returns documented cinematic format/input readback without requiring a
    /// session reconfiguration. This is also used after fast aperture changes.
    func cinematicCapabilityStatus() -> CinematicCapabilityStatus {
        let status = cinematicCapabilityStatus(
            for: capability,
            device: currentVideoInput?.device,
            input: currentVideoInput
        )
        capability.cinematicStatus = status
        return status
    }

    func cinematicCapabilityStatus(
        for capability: CaptureCapability,
        device: AVCaptureDevice?,
        input: AVCaptureDeviceInput?
    ) -> CinematicCapabilityStatus {
        var result = CinematicCapabilityStatus(
            isSupported: capability.supportsCinematic,
            isActive: false,
            minimumAperture: capability.cinematicMinimumAperture,
            maximumAperture: capability.cinematicMaximumAperture,
            defaultAperture: capability.cinematicDefaultAperture,
            requestedAperture: currentSettings.simulatedAperture,
            appliedAperture: input?.simulatedAperture ?? 0,
            minimumFrameRate: capability.cinematicMinimumFrameRate,
            maximumFrameRate: capability.cinematicMaximumFrameRate
        )
        guard let device,
              device.activeFormat.isCinematicVideoCaptureSupported else {
            return result
        }
        result.isSupported = true
        result.isActive = currentSettings.mode == .cinematic
            && input?.isCinematicVideoCaptureEnabled == true
        result.minimumAperture = device.activeFormat.minSimulatedAperture
        result.maximumAperture = device.activeFormat.maxSimulatedAperture
        result.defaultAperture = device.activeFormat.defaultSimulatedAperture
        result.appliedAperture = input?.simulatedAperture ?? currentSettings.simulatedAperture
        if let range = device.activeFormat.videoFrameRateRangeForCinematicVideo {
            result.minimumFrameRate = range.minFrameRate
            result.maximumFrameRate = range.maxFrameRate
        }
        return result
    }

    /// APRALL2801: whether `device`'s active format exposes a usable physical
    /// variable aperture and, if so, its range/applied readback. Capable means
    /// the format reports a real aperture range (max > min + 0.01) AND accepts
    /// aperture-priority custom exposure. Gated on iOS 27 where the API exists;
    /// on earlier systems / fixed-aperture hardware the caller falls back to the
    /// software depth-of-field blur.
    func hardwareApertureCapabilityStatus() -> HardwareApertureCapabilityStatus {
        let status = hardwareApertureCapabilityStatus(device: currentVideoInput?.device)
        capability.hardwareApertureStatus = status
        return status
    }

    // APRAUT1007: read actual values on the session actor, without reconfiguration.
    func apertureReading(for request: CameraApertureReadbackRequest) -> CameraDeviceApertureReading? {
        guard !Task.isCancelled, session.isRunning, isConfigured,
              currentSettings.mode == request.mode, currentSettings.position == request.position,
              currentSettings.lensID == request.lensID,
              let input = currentVideoInput else { return nil }
        if request.mode == .cinematic, input.isCinematicVideoCaptureEnabled {
            return CameraDeviceApertureReading(fNumber: Double(input.simulatedAperture),
                range: Double(input.device.activeFormat.minSimulatedAperture)...Double(input.device.activeFormat.maxSimulatedAperture),
                deviceID: input.device.uniqueID, isSimulated: true)
        }
        return CameraDeviceApertureReading(device: input.device)
    }

    /// APRALL2801: apply an aperture change live (slider move) without a full
    /// session reconfiguration. Updates the retained settings so a subsequent
    /// `configureDevice` keeps the same value, drives the device, and returns
    /// the refreshed hardware readback. On fixed-aperture hardware the device
    /// call is a no-op inside `configureDevice`'s capability guard.
    @discardableResult
    func setHardwareAperture(_ settings: ShotGuideCaptureSettings) throws -> HardwareApertureCapabilityStatus {
        guard let device = currentVideoInput?.device else { throw CaptureError.notConfigured }
        currentSettings.simulatedAperture = settings.simulatedAperture
        currentSettings.softwareApertureEnabled = settings.softwareApertureEnabled
        try configureDevice(device, for: currentSettings)
        return hardwareApertureCapabilityStatus()
    }

    func hardwareApertureCapabilityStatus(
        device: AVCaptureDevice?
    ) -> HardwareApertureCapabilityStatus {
        guard #available(iOS 27, *), let device else {
            return .unavailable
        }
        let format = device.activeFormat
        let minAperture = format.minLensAperture
        let maxAperture = format.maxLensAperture
        // APRFIX1015: query aperture priority, not all-auto exposure. The SDK
        // explicitly distinguishes supported combinations of locked/auto values.
        guard minAperture.isFinite, maxAperture.isFinite, minAperture > 0,
              maxAperture > minAperture + 0.01,
              device.isExposureModeSupported(.custom),
              format.supportsExposureModeCustom(
                lensAperture: AVCaptureDevice.currentLensAperture,
                duration: AVCaptureDevice.autoExposureDuration,
                iso: AVCaptureDevice.autoISO
              ) else {
            return .unavailable
        }
        let stops = format.__recommendedLensApertureStops.map { $0.floatValue }.sorted()
        var result = HardwareApertureCapabilityStatus(
            isSupported: true,
            isActive: currentSettings.mode != .cinematic
                && Self.drivesHardwareAperture(currentSettings)
                && !device.automaticallyAdjustsLensAperture,
            minimumAperture: minAperture,
            maximumAperture: maxAperture,
            defaultAperture: format.defaultLensAperture,
            requestedAperture: Self.requestedHardwareAperture(currentSettings),
            appliedAperture: device.lensAperture,
            recommendedStops: stops
        )
        result.requestedAperture = result.snapped(Self.requestedHardwareAperture(currentSettings))
        return result
    }

    /// APRPOR1017B: Portrait's own background-blur setting drives the physical lens; other
    /// modes keep the aperture-effect toggle and `simulatedAperture`.
    static func drivesHardwareAperture(_ settings: ShotGuideCaptureSettings) -> Bool {
        settings.mode == .portrait
            ? settings.portraitEffects.backgroundBlurEnabled
            : settings.softwareApertureEnabled
    }

    static func requestedHardwareAperture(_ settings: ShotGuideCaptureSettings) -> Float {
        settings.mode == .portrait
            ? Float(settings.portraitEffects.sanitizedApertureFNumber)
            : settings.simulatedAperture
    }

    /// MODSW1015A: `detachesOutputs == false` is for a cold start whose old graph is
    /// reset right afterwards. Frame delivery stops immediately (sinks are cleared),
    /// but the video-data and depth outputs are not detached with a session commit
    /// that `reset()` makes pointless (≈2.5 s when leaving Portrait).
    func advanceVideoFrameSinkGeneration(to generation: CaptureGeneration, detachesOutputs: Bool = true) {
        videoFrameSinkRebindRequestedCount &+= 1
        guard videoFrameSinkGeneration.map({ generation.rawValue >= $0.rawValue }) ?? true else {
            videoFrameSinkRebindNoOpCount &+= 1
            CameraDiagnostics.shared.record("video_frame_sink_rebind", fields: [
                "outcome": "no_op",
                "reason": "stale_generation",
                "generation": String(generation.rawValue),
                "requested_count": String(videoFrameSinkRebindRequestedCount),
                "applied_count": String(videoFrameSinkRebindAppliedCount),
                "no_op_count": String(videoFrameSinkRebindNoOpCount)
            ])
            return
        }
        videoFrameSinkGeneration = generation
        videoFrameSink = nil
        videoFrameQueue = nil
        videoDataMultiplexer.setSink(nil)
        if detachesOutputs {
            updateVideoDataDelegateAndPreviewDepthOutputBatched()
        }
        videoFrameSinkRebindAppliedCount &+= 1
        CameraDiagnostics.shared.record("video_frame_sink_rebind", fields: [
            "outcome": "applied",
            "reason": detachesOutputs ? "generation_advance" : "generation_advance_reset_pending",
            "generation": String(generation.rawValue),
            "sink_present": "false",
            "queue_present": "false",
            "requested_count": String(videoFrameSinkRebindRequestedCount),
            "applied_count": String(videoFrameSinkRebindAppliedCount),
            "no_op_count": String(videoFrameSinkRebindNoOpCount)
        ])
    }

    func setVideoFrameSink(
        _ sink: AVCaptureVideoDataOutputSampleBufferDelegate?,
        generation: CaptureGeneration,
        queue: DispatchQueue? = nil
    ) {
        videoFrameSinkRebindRequestedCount &+= 1
        guard videoFrameSinkGeneration == generation else {
            videoFrameSinkRebindNoOpCount &+= 1
            CameraDiagnostics.shared.record("video_frame_sink_rebind", fields: [
                "outcome": "no_op",
                "reason": "generation_mismatch",
                "generation": String(generation.rawValue),
                "sink_present": String(sink != nil),
                "queue_present": String(queue != nil),
                "requested_count": String(videoFrameSinkRebindRequestedCount),
                "applied_count": String(videoFrameSinkRebindAppliedCount),
                "no_op_count": String(videoFrameSinkRebindNoOpCount)
            ])
            return
        }
        if let driver = sink as? CameraSensorDriver {
            // PVORI0919G: at cold start the sink is attached before the rotation
            // coordinator has produced a snapshot, so sensorOrientationSnapshot
            // was still nil here and the preview target was never seeded — the
            // first frames rendered with the raw sensor orientation (preview
            // lay 90° sideways until a later refresh caught up). Compute the
            // snapshot NOW so the target is published before frames flow; fall
            // back to any cached snapshot if the device is momentarily absent.
            if sensorOrientationSnapshot == nil {
                refreshSensorOrientationSnapshot()
            }
            if let sensorOrientationSnapshot {
                driver.setPreviewOrientationTarget(orientationResolution(
                    for: sensorOrientationSnapshot
                ))
            }
        }
        let sinkUnchanged: Bool
        switch (videoFrameSink, sink) {
        case (nil, nil):
            sinkUnchanged = true
        case let (current?, requested?):
            sinkUnchanged = current === requested
        default:
            sinkUnchanged = false
        }
        let queueUnchanged = (videoFrameQueue == nil && queue == nil)
            || (videoFrameQueue != nil && videoFrameQueue === queue)
        let bindingIsCurrent = videoDataOutputBindingIsCurrent()
        guard !sinkUnchanged || !queueUnchanged || !bindingIsCurrent else {
            videoFrameSinkRebindNoOpCount &+= 1
            CameraDiagnostics.shared.record("video_frame_sink_rebind", fields: [
                "outcome": "no_op",
                "reason": "same_sink_and_queue",
                "generation": String(generation.rawValue),
                "sink_present": String(sink != nil),
                "queue_present": String(queue != nil),
                "requested_count": String(videoFrameSinkRebindRequestedCount),
                "applied_count": String(videoFrameSinkRebindAppliedCount),
                "no_op_count": String(videoFrameSinkRebindNoOpCount)
            ])
            return
        }
        videoFrameSink = sink
        videoFrameQueue = queue
        videoDataMultiplexer.setSink(sink, generation: generation)
        if previewDepthOutputNeedsRefresh() {
            updateVideoDataDelegateAndPreviewDepthOutputBatched()
        } else {
            updateVideoDataDelegate()
        }
        videoFrameSinkRebindAppliedCount &+= 1
        CameraDiagnostics.shared.record("video_frame_sink_rebind", fields: [
            "outcome": "applied",
            "reason": sinkUnchanged && queueUnchanged
                ? "binding_repair"
                : "sink_or_queue_changed",
            "generation": String(generation.rawValue),
            "sink_present": String(sink != nil),
            "queue_present": String(queue != nil),
            "requested_count": String(videoFrameSinkRebindRequestedCount),
            "applied_count": String(videoFrameSinkRebindAppliedCount),
            "no_op_count": String(videoFrameSinkRebindNoOpCount)
        ])
    }

    /// Returns Horizon Lock support for the complete requested capture
    /// configuration, before any session graph mutation occurs.
    func horizonLockSupport(for settings: ShotGuideCaptureSettings) -> HorizonLockSupport {
        resolveHorizonLockSupport(for: settings, resolvedDevice: nil).support
    }

    func resolveHorizonLockSupport(
        for settings: ShotGuideCaptureSettings,
        resolvedDevice: ResolvedCameraDevice?
    ) -> HorizonLockSupportResolution {
        let requested = settings.enforcingAudioPolicy()
        if case .unsupported(let reason) = VideoCombinationFormatPolicy.actionHorizonLockStatus(for: requested) {
            return HorizonLockSupportResolution(
                support: .unsupported(requested.horizonLockMode, reason: reason),
                videoFormatSelection: nil
            )
        }
        let mode = (requested.singleCameraMode == .video || requested.mode == .cinematic)
            ? requested.horizonLockMode : .off
        guard mode != .off else {
            return HorizonLockSupportResolution(
                support: .supported(mode: .off),
                videoFormatSelection: nil
            )
        }
        guard CoreMotionHorizonLockSource().isAvailable else {
            return HorizonLockSupportResolution(
                support: .unsupported(mode, reason: "Device Motion is unavailable on this hardware."),
                videoFormatSelection: nil
            )
        }
        guard !requested.hdrEnabled else {
            return HorizonLockSupportResolution(
                support: .unsupported(
                    mode,
                    reason: "Horizon Lock requires HDR off; 8-bit rendered frames cannot preserve HLG tags."
                ),
                videoFormatSelection: nil
            )
        }
        guard let resolvedDevice = resolvedDevice ?? resolveDevice(for: requested) else {
            return HorizonLockSupportResolution(
                support: .unsupported(mode, reason: "The requested video camera is unavailable."),
                videoFormatSelection: nil
            )
        }
        let device = resolvedDevice.device
        // Horizon Lock does not require the requested (possibly photo-derived,
        // e.g. 4:3 3024×4032) resolution to have an exact video format. If no
        // format matches, inspect the active format before deciding support.
        // The per-frame pipeline uses the dimensions the camera delivers.
        let formatRequest = Self.horizonLockFormatRequest(requested)
        let formatSelection: NativeVideoFormatSelection
        if requested.mode == .cinematic {
            // Validate the native Cinematic format, never a generic video
            // candidate with different depth, frame-rate, or zoom support.
            guard let format = preferredCinematicFormat(for: device, settings: requested) else {
                return HorizonLockSupportResolution(
                    support: .unsupported(mode, reason: "The requested Cinematic format is unavailable."))
            }
            formatSelection = NativeVideoFormatSelection(selectedFormat: format, formatFacts: [])
        } else {
            formatSelection = resolvedDevice.videoFormatInventory.map { inventory in
                preferredVideoFormatSelection(
                    settings: formatRequest,
                    nativeFormats: inventory.nativeFormats,
                    formatFacts: inventory.formatFacts
                )
            } ?? preferredVideoFormatSelection(for: device, settings: formatRequest)
        }
        let format = formatSelection.selectedFormat ?? device.activeFormat
        let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        let requestedFrameRate = formatRequest.frameRate
        if requested.videoResolution.isAutomatic {
            CameraDiagnostics.shared.record("horizon_lock_auto_format_selected", fields: [
                "requested_frame_rate": String(requested.frameRate),
                "selected_frame_rate": String(requestedFrameRate),
                "selected_resolution": "\(dimensions.width)x\(dimensions.height)",
                "selected_format_present": String(formatSelection.selectedFormat != nil)
            ])
        }
        let supportedFrameRateRanges = requested.mode == .cinematic
            ? format.videoFrameRateRangeForCinematicVideo.map { [$0] } ?? []
            : format.videoSupportedFrameRateRanges
        guard requestedFrameRate.isFinite, requestedFrameRate > 0,
              supportedFrameRateRanges.contains(where: {
                  requestedFrameRate >= $0.minFrameRate - 0.01
                      && requestedFrameRate <= $0.maxFrameRate + 0.01
              }) else {
            return HorizonLockSupportResolution(
                support: .unsupported(
                    mode,
                    reason: "The selected frame rate is unsupported by the selected video format."
                ),
                videoFormatSelection: formatSelection
            )
        }
        // Keep the observed high-frame-rate hardware overage out of the graph.
        // Full-sensor 4:3 formats use the data-output-only Horizon graph and
        // must not be rejected solely because their pixel count exceeds 4K.
        if HorizonLockHardwareBudgetPolicy.exceedsObservedBudget(
            width: Int(dimensions.width),
            height: Int(dimensions.height),
            frameRate: requestedFrameRate
        ) {
            return HorizonLockSupportResolution(
                support: .unsupported(
                    mode,
                    reason: "Horizon Lock is unavailable at this video format. Select a lower resolution or turn Horizon Lock off."
                ),
                videoFormatSelection: formatSelection
            )
        }
        let advertisedCodecs = videoDataOutput.availableVideoCodecTypes
        guard advertisedCodecs.isEmpty || advertisedCodecs.contains(requested.videoCodec.avCodec) else {
            return HorizonLockSupportResolution(
                support: .unsupported(
                    mode,
                    reason: "The selected video codec is unavailable for per-frame rendered output."
                ),
                videoFormatSelection: formatSelection
            )
        }
        return HorizonLockSupportResolution(
            support: .supported(
                mode: mode,
                width: Int(dimensions.width),
                height: Int(dimensions.height),
                frameRate: requestedFrameRate
            ),
            resolvedDevice: resolvedDevice,
            videoFormatSelection: formatSelection
        )
    }
}


/// RECFAIL1116: a movie-output take handed off by `CameraCaptureService.reset()` until its late `didFinish`.
struct OrphanedMovieTake {
    let url: URL
    /// Kept alive until the movie output's callback arrives.
    let delegate: MovieRecordingDelegate
    let saveToPhotos: Bool
    let metadataSnapshot: CaptureMetadataSnapshot?
}
