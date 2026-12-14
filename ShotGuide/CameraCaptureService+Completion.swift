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
import StillModes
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
    func movieRecordingStopTimedOut(generation: UInt64) {
        guard recordingLifecycleGeneration == generation else { return }
        guard movieContinuation != nil else { return }
        CameraDiagnostics.shared.record("recording_stop_timed_out", fields: [
            "timeout_seconds": "30",
            "movie_output_recording": String(movieOutput.isRecording),
            "file_kept": String(recordingURL != nil)
        ])
        // REVTOP1027 (E3): the file may still be finalizing. Fail the stop for the caller but
        // keep the delegate, URL and settings so the late `didFinish` takes the
        // unsolicited-finish path, which keeps a cleanly closed movie and saves it.
        guard let continuation = movieContinuation else { return }
        movieContinuation = nil
        movieStopTimeoutTask = nil
        stopTimedOutRecordingURL = recordingURL
        continuation.resume(throwing: CaptureError.captureFailed(
            "Stopping the movie recording timed out. The recording is kept and saved when it finishes."
        ))
    }

    func movieRecordingStartTimedOut(generation: UInt64) {
        guard recordingLifecycleGeneration == generation else { return }
        guard movieStartContinuation != nil else { return }
        CameraDiagnostics.shared.record("recording_start_timed_out", fields: [
            "timeout_seconds": "10"
        ])
        completeMovieStart(
            .failure(CaptureError.captureFailed("Starting the movie recording timed out.")),
            generation: generation
        )
    }

    func cancelMovieStart(generation: UInt64) {
        guard recordingLifecycleGeneration == generation else { return }
        guard movieStartContinuation != nil else { return }
        CameraDiagnostics.shared.record("recording_start_cancelled")
        completeMovieStart(.failure(CaptureError.cancelled), generation: generation)
    }

    func completeMovieStart(_ result: Result<Void, Error>, generation: UInt64? = nil) {
        if let generation, recordingLifecycleGeneration != generation { return }
        guard let continuation = movieStartContinuation else { return }
        movieStartContinuation = nil
        movieStartTimeoutTask?.cancel()
        movieStartTimeoutTask = nil
        continuation.resume(with: result)
    }

    func photoCaptureTimedOut(id: Int64) {
        guard photoRequests[id] != nil else { return }
        CameraDiagnostics.shared.record("photo_capture_timed_out", fields: [
            "timeout_seconds": "30", "request_id": String(id),
            "in_flight": String(photoRequests.count), "session_running": String(session.isRunning),
            "session_interrupted": String(session.isInterrupted)
        ])
        endPhotoRequestEarly(
            id: id, reason: .timedOut,
            error: CaptureError.captureFailed("Photo capture processing timed out.")
        )
    }

    func cancelPhotoCapture(id: Int64) {
        guard photoRequests[id] != nil else { return }
        CameraDiagnostics.shared.record("photo_capture_cancelled", fields: ["request_id": String(id)])
        endPhotoRequestEarly(id: id, reason: .taskCancelled, error: CaptureError.cancelled)
    }

    /// AUDIT1113 (A4): report the shot as ended now, but keep listening for its photo; bytes that still
    /// arrive are saved (`LatePhotoDeliveryPolicy`). The delegate is released after 2 minutes.
    func endPhotoRequestEarly(id: Int64, reason: LatePhotoDeliveryPolicy.EndReason, error: Error) {
        guard let request = photoRequests[id] else { return }
        endedPhotoRequests[id] = EndedPhotoRequest(
            delegate: request.delegate, reason: reason, savesLateDelivery: request.savesLateDelivery,
            lateMetadata: request.lateMetadata, codec: request.codec)
        completePhotoCapture(.failure(error), id: id)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(120))
            await self?.forgetEndedPhotoRequest(id: id)
        }
    }

    private func forgetEndedPhotoRequest(id: Int64) {
        guard endedPhotoRequests.removeValue(forKey: id) != nil else { return }
        CameraDiagnostics.shared.record("photo_capture_late_delivery_window_closed", fields: [
            "audit": "AUDIT1113", "request_id": String(id)
        ])
    }

    func completePhotoCapture(_ result: Result<CaptureResult, Error>, id: Int64) {
        guard let request = photoRequests.removeValue(forKey: id) else {
            // IP11NIGHT1101: the camera answered after this shot was already reported as failed.
            let ended = endedPhotoRequests.removeValue(forKey: id)
            let late = try? result.get()
            let saves = ended.map {
                $0.savesLateDelivery
                    && LatePhotoDeliveryPolicy.savesLateDelivery(endReason: $0.reason, hasPhotoData: late?.data != nil)
            } ?? false
            CameraDiagnostics.shared.record("photo_capture_late_delivery", fields: [
                "request_id": String(id), "succeeded": String(late != nil),
                "end_reason": ended?.reason.rawValue ?? "unknown",
                "saved": String(saves), "audit": "AUDIT1113"
            ])
            if saves, let late, let ended {
                saveLatePhoto(late, id: id, metadata: ended.lateMetadata, codec: ended.codec)
            }
            return
        }
        request.timeout.cancel()
        request.continuation.resume(with: result)
    }

    /// AUDIT1113 (A4): the shot was already reported as failed, so its photo is saved as an extra
    /// asset through the same durable path as every shot (stage + journal, then the Photos commit; a
    /// commit that fails is resumed by `resumeAuthorizedPhotoLibraryRecovery`). Look/effects that were
    /// to be baked are not applied: the native photo is what the camera delivered.
    private func saveLatePhoto(_ late: CaptureResult, id: Int64,
                               metadata: CaptureMetadataSnapshot?, codec: CapturePhotoCodec) {
        let late = metadata.map { embedPhotoMetadata(in: late, snapshot: $0, codec: codec) } ?? late
        guard let data = late.data else { return }
        Task { [weak self] in
            guard let self else { return }
            do {
                let handle = try await self.stagePhotoToLibrary(
                    data, pairedVideoURL: late.pairedVideoURL,
                    isDeferredProxy: late.metadata["resourceType"] == "photoProxy",
                    metadataSnapshot: metadata
                )
                let identifier = try await self.commitPhotoSave(handle)
                CameraDiagnostics.shared.record("photo_capture_late_delivery_saved", fields: [
                    "audit": "AUDIT1113", "request_id": String(id), "asset_saved": String(!identifier.isEmpty)
                ])
                CameraUserNotice.post("A delayed photo was saved.")
            } catch {
                CameraDiagnostics.shared.record(error: error, event: "photo_capture_late_delivery_save_failed", fields: [
                    "audit": "AUDIT1113", "request_id": String(id)
                ])
            }
        }
    }

    /// SHUTFREE1101: a session change must not cut off photos still being processed.
    func waitForPhotosInFlight(timeout: Double = 30) async {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while !photoRequests.isEmpty, ProcessInfo.processInfo.systemUptime < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    func completeMovieRecording(_ result: Result<CaptureResult, Error>) {
        guard let continuation = movieContinuation else { return }
        movieContinuation = nil
        movieStopTimeoutTask?.cancel()
        movieStopTimeoutTask = nil
        movieDelegate = nil
        recordingSettings = nil
        recordingURL = nil
        continuation.resume(with: result)
    }

    func resolveCinematicDevice(
        for settings: ShotGuideCaptureSettings
    ) -> (device: AVCaptureDevice, format: AVCaptureDevice.Format)? {
        let position: AVCaptureDevice.Position = settings.position == .front ? .front : .back
        let devices = discoverDevices().filter { $0.position == position }
        let preferredTypes: [AVCaptureDevice.DeviceType] = position == .front
            ? [.builtInTrueDepthCamera, .builtInWideAngleCamera]
            : [
                .builtInTripleCamera,
                .builtInDualWideCamera,
                .builtInDualCamera,
                .builtInWideAngleCamera
            ]
        let deviceSnapshots = devices.enumerated().map { deviceOrder, device in
            let nativeFormats = device.formats
            let formatFacts = CameraHardwareDiscovery.videoFormatFacts(from: nativeFormats)
            let formatSelection = VideoModeFormatSelectionPolicy.selectCinematic(
                from: formatFacts,
                request: cinematicFormatSelectionRequest(for: device, settings: settings)
            )
            let candidate = formatSelection.flatMap { formatOrder -> CinematicDeviceSelectionCandidate? in
                guard nativeFormats.indices.contains(formatOrder),
                      formatFacts.indices.contains(formatOrder) else { return nil }
                let format = formatFacts[formatOrder]
                return CinematicDeviceSelectionCandidate(
                    deviceOrder: deviceOrder,
                    formatOrder: formatOrder,
                    minimumZoomFactor: format.minimumCinematicZoomFactor,
                    maximumZoomFactor: format.maximumCinematicZoomFactor,
                    displayVideoZoomFactorMultiplier: Double(
                        device.displayVideoZoomFactorMultiplier
                    ),
                    constituentDeviceCount: device.constituentDevices.count,
                    preferredTypeRank: preferredTypes.firstIndex(of: device.deviceType)
                        ?? preferredTypes.count
                )
            }
            let selectedFormat = candidate.map { nativeFormats[$0.formatOrder] }
            let multiplier = VideoZoomPolicy.normalizedDisplayMultiplier(
                Double(device.displayVideoZoomFactorMultiplier)
            )
            let supportedFormats = formatFacts.filter {
                $0.supportsCinematicVideo && $0.cinematicFrameRateRange != nil
            }
            let minimum = supportedFormats.map {
                $0.minimumCinematicZoomFactor * multiplier
            }.min() ?? 0
            let maximum = supportedFormats.map {
                $0.maximumCinematicZoomFactor * multiplier
            }.max() ?? 0
            return (
                device: device,
                candidate: candidate,
                selectedFormat: selectedFormat,
                inventory: "\(device.deviceType.rawValue):\(supportedFormats.count):\(minimum)-\(maximum)"
            )
        }
        let inventory = deviceSnapshots.map(\.inventory).joined(separator: "|")
        CameraDiagnostics.shared.record("cinematic_device_inventory", fields: [
            "devices": inventory
        ])
        let candidates = deviceSnapshots.compactMap(\.candidate)
        guard let selection = CinematicDeviceSelectionPolicy.select(
            from: candidates,
            requestedZoomFactor: settings.zoomFactor
        ),
        let selected = deviceSnapshots.first(where: {
            $0.candidate?.deviceOrder == selection.deviceOrder
                && $0.candidate?.formatOrder == selection.formatOrder
        }),
        let format = selected.selectedFormat else { return nil }
        return (selected.device, format)
    }

    func resolveDevice(for settings: ShotGuideCaptureSettings) -> ResolvedCameraDevice? {
        if settings.mode == .cinematic {
            return resolveCinematicDevice(for: settings).map {
                ResolvedCameraDevice(device: $0.device)
            }
        }
        let position: AVCaptureDevice.Position = settings.position == .front ? .front : .back
        let devices = discoverDevices().filter { $0.position == position }
        var videoFormatInventories: [String: CameraVideoFormatInventory] = [:]

        func videoFormatInventory(for device: AVCaptureDevice) -> CameraVideoFormatInventory {
            if let inventory = videoFormatInventories[device.uniqueID] {
                return inventory
            }
            let inventory = CameraVideoFormatInventory(device: device)
            videoFormatInventories[device.uniqueID] = inventory
            return inventory
        }

        if settings.mode == .slowMotion {
            let requestedFrameRate = max(120, settings.frameRate)
            if let lensID = settings.lensID,
               let lens = devices.first(where: { $0.uniqueID == lensID }) {
                let inventory = videoFormatInventory(for: lens)
                if inventory.supportsSlowMotion(requestedFrameRate: requestedFrameRate) {
                    return ResolvedCameraDevice(
                        device: lens,
                        videoFormatInventory: inventory
                    )
                }
            }

            let physicalDevices = devices.filter { $0.constituentDevices.isEmpty }
            let capableDevices = physicalDevices.filter {
                videoFormatInventory(for: $0).supportsSlowMotion(requestedFrameRate: requestedFrameRate)
            }
            let preferredTypes: [AVCaptureDevice.DeviceType] = position == .front
                ? [.builtInTrueDepthCamera, .builtInWideAngleCamera]
                : [.builtInWideAngleCamera, .builtInUltraWideCamera, .builtInTelephotoCamera]
            for type in preferredTypes {
                if let device = capableDevices.first(where: { $0.deviceType == type }) {
                    return ResolvedCameraDevice(
                        device: device,
                        videoFormatInventory: videoFormatInventory(for: device)
                    )
                }
            }
            return capableDevices.first.map { device in
                ResolvedCameraDevice(
                    device: device,
                    videoFormatInventory: videoFormatInventory(for: device)
                )
            }
        }

        // LIBDEV1028A: the rules are `SingleCameraDeviceSelectionPolicy` (CameraModesKit, host
        // tested); this adapter supplies the devices and answers its format questions.
        let request = Self.deviceSelectionRequest(for: settings)
        let decision = SingleCameraDeviceSelectionPolicy.decide(
            request,
            candidates: devices.map(Self.deviceCandidate),
            portraitLiDARWithVariableAperture: { [self] in
                portraitVariableApertureDepthDevice(for: settings)?.uniqueID
            },
            depthMonitorLiDAR: { [self] requiresExactVideoFormat in
                depthMonitorLiDARDevice(for: settings, requiresExactVideoFormat: requiresExactVideoFormat)?.uniqueID
            }
        )
        switch decision {
        case .none:
            return nil
        case .device(let id, let reason):
            guard let device = devices.first(where: { $0.uniqueID == id })
                ?? Self.lidarDevice(id: id) else { return nil }
            // NATWIDE1124 (user decision): Natural needs Bayer RAW, which a virtual camera does not offer.
            let physicalWide = devices.first { $0.deviceType == .builtInWideAngleCamera && !$0.isVirtualDevice }
            if let physicalWide, NaturalPhotoPlan.switchesToWideCamera(
                wantsNaturalSession: settings.wantsNaturalPhoto, currentIsVirtual: device.isVirtualDevice,
                hasPhysicalWide: true) {
                Self.noteNaturalWideSwitch(from: device)
                return ResolvedCameraDevice(device: physicalWide)
            }
            NaturalWideSwitchNotice.lastSwitchedFrom = nil
            if reason == .depthMonitorLiDAR, !settings.mode.isPhotoMode {
                return ResolvedCameraDevice(device: device, videoFormatInventory: CameraVideoFormatInventory(device: device))
            }
            return ResolvedCameraDevice(device: device)
        case .automaticVideo(let id, _):
            guard let defaultDevice = devices.first(where: { $0.uniqueID == id }) else { return nil }
            return automaticVideoDevice(for: settings, defaultDevice: defaultDevice, candidates: devices)
                ?? ResolvedCameraDevice(device: defaultDevice)
        }
    }

    /// Logs every switch; tells the user once per lens they had, not on every session rebuild.
    private static func noteNaturalWideSwitch(from device: AVCaptureDevice) {
        CameraDiagnostics.shared.record("natural_photo_lens_switched", fields: [
            "from_device_type": device.deviceType.rawValue, "to_device_type": "builtInWideAngleCamera"
        ])
        guard NaturalWideSwitchNotice.lastSwitchedFrom != device.uniqueID else { return }
        NaturalWideSwitchNotice.lastSwitchedFrom = device.uniqueID
        CameraUserNotice.post(NaturalPhotoPlan.wideCameraSwitchMessage)
    }

    static func deviceSelectionRequest(for settings: ShotGuideCaptureSettings) -> SingleCameraDeviceRequest {
        SingleCameraDeviceRequest(
            mode: settings.mode,
            isFront: settings.position == .front,
            lensID: settings.lensID,
            zoomFactor: settings.zoomFactor,
            depthMonitorEnabled: settings.depthMonitorEnabled,
            usesMultiCamSession: settings.usesMultiCamSession,
            singleCameraModeIsVideo: settings.singleCameraMode == .video
        )
    }

    static func deviceCandidate(_ device: AVCaptureDevice) -> CameraDeviceCandidate {
        let kind: CameraDeviceKind = switch device.deviceType {
        case .builtInWideAngleCamera: .wide
        case .builtInUltraWideCamera: .ultraWide
        case .builtInTelephotoCamera: .telephoto
        case .builtInTrueDepthCamera: .trueDepth
        case .builtInLiDARDepthCamera: .lidarDepth
        case .builtInDualWideCamera: .dualWide
        case .builtInDualCamera: .dual
        case .builtInTripleCamera: .triple
        default: .other
        }
        return CameraDeviceCandidate(
            id: device.uniqueID,
            kind: kind,
            isVirtual: device.isVirtualDevice,
            displayZoomMultiplier: Double(device.displayVideoZoomFactorMultiplier),
            minimumHardwareZoom: Double(device.minAvailableVideoZoomFactor)
        )
    }

    private static func lidarDevice(id: String) -> AVCaptureDevice? {
        CameraHardwareDiscovery.discoverVideoDevices(position: .back, deviceTypes: [.builtInLiDARDepthCamera])
            .first { $0.uniqueID == id }
    }

    private func automaticVideoDevice(
        for settings: ShotGuideCaptureSettings,
        defaultDevice: AVCaptureDevice,
        candidates: [AVCaptureDevice]
    ) -> ResolvedCameraDevice? {
        guard settings.frameRate.isFinite,
              settings.frameRate > 0,
              settings.videoResolution.dimensions != nil else {
            return nil
        }
        if settings.videoResolution.isAutomatic { return nil }
        // The capability probe must demand both the requested resolution and
        // the requested frame rate.
        //
        // `preferredVideoFormat` always returns a format — it degrades silently
        // rather than reporting "impossible" — so using it as a probe always
        // answered "yes". That disabled this fallback whenever the enhanced
        // microphone was on (the default for video), which is how a 4K60 request
        // was recorded as 1920x1440@60 on the TripleCamera even though the Wide
        // camera could deliver true 4K60 on the same device.
        let defaultInventory = CameraVideoFormatInventory(device: defaultDevice)
        if defaultInventory.exactFormat(for: settings) != nil {
            return ResolvedCameraDevice(
                device: defaultDevice,
                videoFormatInventory: defaultInventory
            )
        }
        let preferredTypes: [AVCaptureDevice.DeviceType] = [
            .builtInWideAngleCamera,
            .builtInTrueDepthCamera,
            .builtInDualWideCamera,
            .builtInDualCamera,
            .builtInTripleCamera,
            .builtInUltraWideCamera,
            .builtInTelephotoCamera
        ]
        let fallback = preferredTypes.lazy
            .compactMap { type -> (device: AVCaptureDevice, inventory: CameraVideoFormatInventory)? in
                guard let device = candidates.first(where: { $0.deviceType == type }),
                      device.uniqueID != defaultDevice.uniqueID else { return nil }
                let inventory = CameraVideoFormatInventory(device: device)
                guard inventory.exactFormat(for: settings) != nil else { return nil }
                return (device, inventory)
            }
            .first
        guard let fallback else {
            return ResolvedCameraDevice(
                device: defaultDevice,
                videoFormatInventory: defaultInventory
            )
        }
        CameraDiagnostics.shared.record("automatic_video_device_fallback", fields: [
            "requested_resolution": settings.videoResolution.rawValue,
            "requested_frame_rate": String(settings.frameRate),
            "from_device_type": defaultDevice.deviceType.rawValue,
            "to_device_type": fallback.device.deviceType.rawValue,
            "reason": "automatic_device_missing_exact_format"
        ])
        return ResolvedCameraDevice(
            device: fallback.device,
            videoFormatInventory: fallback.inventory
        )
    }

    /// APRPOR1017B: Portrait at the wide (1x) framing on a back virtual camera cannot drive the
    /// physical lens aperture (virtual devices expose none). The LiDAR depth camera is the
    /// physical wide lens with depth, so it is preferred only when it has a depth-capable
    /// format that also reports a variable aperture; otherwise the previous device stands.
    /// The LiDAR depth camera when it has a depth-capable format with a variable aperture.
    /// `SingleCameraDeviceSelectionPolicy` decides when back Portrait asks (wide framing only).
    private func portraitVariableApertureDepthDevice(
        for settings: ShotGuideCaptureSettings
    ) -> AVCaptureDevice? {
        guard #available(iOS 27, *) else { return nil }
        let lidarDevices = CameraHardwareDiscovery.discoverVideoDevices(
            position: .back, deviceTypes: [.builtInLiDARDepthCamera])
        let usable = lidarDevices.first { device in
            device.formats.contains { format in
                !format.supportedDepthDataFormats.isEmpty && Self.formatHasVariableAperture(format)
            }
        }
        CameraDiagnostics.shared.record("portrait_depth_device_selection", fields: [
            "lidar_devices": String(lidarDevices.count),
            "lidar_depth_variable_aperture": String(usable != nil),
            "zoom_factor": String(format: "%.2f", settings.zoomFactor)
        ])
        return usable
    }

    /// DPTMON1018B/C: with the depth monitor on, back single-camera photo and video modes use
    /// the LiDAR depth camera (same wide lens + depth). Video needs the requested format there;
    /// photo modes always have a still format. Cinematic/spatial/slow-motion keep their devices.
    /// Applied after every device resolution path, including the preflighted video one.
    func depthMonitorDeviceSubstitute(
        for settings: ShotGuideCaptureSettings,
        candidates: [AVCaptureDevice],
        position: AVCaptureDevice.Position
    ) -> ResolvedCameraDevice? {
        var request = Self.deviceSelectionRequest(for: settings)
        request.isFront = position == .front
        guard SingleCameraDeviceSelectionPolicy.depthMonitorSubstitutionApplies(
            request, candidates: candidates.map(Self.deviceCandidate)) else { return nil }
        let requiresExactVideoFormat = !settings.mode.isPhotoMode
        guard let lidar = depthMonitorLiDARDevice(for: settings, requiresExactVideoFormat: requiresExactVideoFormat)
        else { return nil }
        return requiresExactVideoFormat
            ? ResolvedCameraDevice(device: lidar, videoFormatInventory: CameraVideoFormatInventory(device: lidar))
            : ResolvedCameraDevice(device: lidar)
    }

    /// DPTMON1018B/C/VIDNR1018B: the LiDAR depth camera for the depth monitor. Video keeps its
    /// native MovieFileOutput recording there, so it needs the requested format on that device.
    private func depthMonitorLiDARDevice(
        for settings: ShotGuideCaptureSettings,
        requiresExactVideoFormat: Bool
    ) -> AVCaptureDevice? {
        guard let lidar = CameraHardwareDiscovery.discoverVideoDevices(
            position: .back, deviceTypes: [.builtInLiDARDepthCamera]).first else { return nil }
        guard requiresExactVideoFormat else {
            CameraDiagnostics.shared.record("depth_monitor_device", fields: ["mode": settings.mode.rawValue, "lidar": "true"])
            return lidar
        }
        let usable = CameraVideoFormatInventory(device: lidar).exactFormat(for: settings) != nil
        CameraDiagnostics.shared.record("depth_monitor_device", fields: [
            "mode": settings.mode.rawValue, "lidar": String(usable)
        ])
        return usable ? lidar : nil
    }

    func discoverDevices() -> [AVCaptureDevice] {
        // CLDSTR1018A: on a cold launch the discovery session can be empty for a moment
        // (the camera is not yet available to the app); that surfaced as "No camera is
        // available" and a reset. Retry briefly before giving up.
        var devices = CameraHardwareDiscovery.discoverVideoDevices()
        var attempts = 0
        while devices.isEmpty, attempts < 4 {
            attempts += 1
            Thread.sleep(forTimeInterval: 0.25)
            devices = CameraHardwareDiscovery.discoverVideoDevices()
        }
        if attempts > 0 {
            CameraDiagnostics.shared.record("device_discovery_retried", fields: [
                "attempts": String(attempts), "devices": String(devices.count)
            ])
        }
        return devices
    }

    func lensKind(for deviceType: AVCaptureDevice.DeviceType) -> CameraLensKind {
        CameraLensKind(
            rawValue: CameraHardwareDiscovery.sensorKind(for: deviceType).rawValue
        ) ?? .wide
    }

    static func cameraAuthorizationState(
        _ authorization: HardwareAuthorizationState
    ) -> CameraAuthorizationState {
        switch authorization {
        case .authorized: .authorized
        case .notDetermined: .checking
        case .restricted: .restricted
        case .denied: .denied
        case .unavailable: .unavailable
        }
    }

    func error(for authorization: CameraAuthorizationState) -> CaptureError {
        switch authorization {
        case .restricted: return .cameraRestricted
        case .denied: return .cameraDenied
        case .authorized: return .notConfigured
        case .checking, .unavailable: return .cameraUnavailable
        }
    }

    // W4 (LITE1103): moved from CameraCaptureService+HorizonAndRecordingStart.swift to keep files <= 2,000 lines.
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
    static func encodedPhotoPixelSize(_ data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = properties[kCGImagePropertyPixelHeight] as? CGFloat else { return nil }
        return CGSize(width: width, height: height)
    }

    func centerCroppedPhotoData(_ data: Data, settings: ShotGuideCaptureSettings) -> Data? {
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
}

/// NATWIDE1124: the virtual camera a Natural session last moved off, so the notice is not repeated.
enum NaturalWideSwitchNotice {
    nonisolated(unsafe) static var lastSwitchedFrom: String?
    /// When the controller last moved a Natural session off a lens without Bayer RAW.
    nonisolated(unsafe) static var lastMoveUptime: TimeInterval = 0
}
