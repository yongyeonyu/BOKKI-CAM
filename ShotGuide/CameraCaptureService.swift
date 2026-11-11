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

/// MODSW1015A: monotonic phase marks for one mode transition; shared across the
/// controller task and the capture-session lease closure.
final class ModeSwitchPhaseClock: @unchecked Sendable {
    private let lock = NSLock()
    private let start = ProcessInfo.processInfo.systemUptime
    private var marks: [(name: String, elapsedMilliseconds: Double)] = []

    func mark(_ name: String) {
        let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1_000
        lock.withLock { marks.append((name, elapsed)) }
    }

    func fields(mode: String) -> [String: String] {
        var result = ["mode": mode]
        var previous = 0.0
        for item in lock.withLock({ marks }) {
            result[item.name + "_ms"] = String(format: "%.1f", item.elapsedMilliseconds - previous)
            previous = item.elapsedMilliseconds
        }
        result["total_ms"] = String(format: "%.1f", previous)
        return result
    }
}

/// Serializes camera-session mutations and capture requests behind an actor.
/// Guide layers are not part of this service and are never written into media.
/// APICAM1105: the Camera Control sliders need a delegate to become active. The app has nothing to hide for them.
private final class CaptureControlsActivityDelegate: NSObject, AVCaptureSessionControlsDelegate {
    static let shared = CaptureControlsActivityDelegate()
    static let queue = DispatchQueue(label: "com.taption.shotguide.capture-controls")

    func sessionControlsDidBecomeActive(_ session: AVCaptureSession) {
        CameraDiagnostics.shared.record("capture_controls_active", fields: [:])
    }
    func sessionControlsWillEnterFullscreenAppearance(_ session: AVCaptureSession) {}
    func sessionControlsWillExitFullscreenAppearance(_ session: AVCaptureSession) {}
    func sessionControlsDidBecomeInactive(_ session: AVCaptureSession) {
        CameraDiagnostics.shared.record("capture_controls_inactive", fields: [:])
    }
}

actor CameraCaptureService {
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
        if reference.request.session === session
            && (!isConfigured || lifecycle == .configuring || lifecycle == .idle || lifecycle == .failed) {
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

    private struct CameraVideoFormatInventory {
        let nativeFormats: [AVCaptureDevice.Format]
        let formatFacts: [CameraDeviceVideoFormatFacts]

        init(device: AVCaptureDevice) {
            let nativeFormats = device.formats
            self.nativeFormats = nativeFormats
            formatFacts = CameraHardwareDiscovery.videoFormatFacts(from: nativeFormats)
        }

        func supportsSlowMotion(requestedFrameRate: Double) -> Bool {
            VideoModeFormatSelectionPolicy.supportsSlowMotion(
                from: formatFacts,
                requestedFrameRate: requestedFrameRate
            )
        }

        func exactFormat(for settings: ShotGuideCaptureSettings) -> AVCaptureDevice.Format? {
            guard let target = settings.videoResolution.dimensions else { return nil }
            let request = VideoFormatSelectionRequest(
                targetWidth: Int(target.width),
                targetHeight: Int(target.height),
                requestedFrameRate: settings.frameRate,
                wantsHDR: settings.hdrEnabled,
                requiresMultiCam: false,
                requiresExactDimensions: true
            )
            guard let selection = VideoFormatSelectionPolicy.select(
                from: formatFacts,
                request: request
            ), nativeFormats.indices.contains(selection.deviceOrder) else {
                return nil
            }
            return nativeFormats[selection.deviceOrder]
        }
    }

    private struct ResolvedCameraDevice {
        let device: AVCaptureDevice
        let videoFormatInventory: CameraVideoFormatInventory?

        init(
            device: AVCaptureDevice,
            videoFormatInventory: CameraVideoFormatInventory? = nil
        ) {
            self.device = device
            self.videoFormatInventory = videoFormatInventory
        }
    }

    private struct NativeVideoFormatSelection {
        let selectedFormat: AVCaptureDevice.Format?
        let formatFacts: [CameraDeviceVideoFormatFacts]
    }

    private struct HorizonLockSupportResolution {
        let support: HorizonLockSupport
        let resolvedDevice: ResolvedCameraDevice?
        let videoFormatSelection: NativeVideoFormatSelection?

        init(
            support: HorizonLockSupport,
            resolvedDevice: ResolvedCameraDevice? = nil,
            videoFormatSelection: NativeVideoFormatSelection? = nil
        ) {
            self.support = support
            self.resolvedDevice = resolvedDevice
            self.videoFormatSelection = videoFormatSelection
        }
    }

    /// The preview layer or a custom renderer may attach to this session.
    nonisolated private let sessionRuntime = SingleCameraSessionRuntime()
    /// Read-only identity for UI binding requests. Even preview attachment must
    /// return to this actor; setSession can synchronously commit the graph.
    nonisolated var session: AVCaptureSession { sessionRuntime.session }
    /// SESRACE925 verification readback: number of retired sessions held for the
    /// process lifetime on iOS 27 (the eviction path that previously crashed on
    /// synchronous release). Read-only; used only by the opt-in session-churn UI test.
    nonisolated var retiredQuarantineCount: Int { sessionRuntime.processLifetimeQuarantineCount }
    nonisolated let cinematicSubjects: AsyncStream<[CinematicSubject]>
    /// QRLIVE1018A: QR strings detected in the live preview of photo modes.
    nonisolated let liveQRCodes: AsyncStream<[String]>

    private var photoOutput = AVCapturePhotoOutput()
    /// PHZLOCK91E: roll (radians) captured at photo shutter time when Horizon
    /// Lock is on in a photo mode; the finalized still is rotated by −roll and
    /// cropped to hide the exposed corners. nil = no levelling.
    private var pendingHorizonPhotoRoll: Double?
    private var movieOutput = AVCaptureMovieFileOutput()
    private var videoDataOutput = AVCaptureVideoDataOutput()
    private var depthDataOutput = AVCaptureDepthDataOutput()
    private var audioDataOutput = AVCaptureAudioDataOutput()
    private var metadataOutput = AVCaptureMetadataOutput()
    private let cinematicMetadataMonitor: CinematicMetadataMonitor
    private let focusStackMerger = FocusStackMerger()
    private let frameQueue = DispatchQueue(label: "com.taption.shotguide.camera.frames", qos: .userInitiated) // HWPATH-H5: capture callbacks (Horizon render, writer appends) run ahead of utility work.
    private let depthFrameQueue = DispatchQueue(label: "com.taption.shotguide.camera.depth")
    // COREHW1101: this queue also feeds the writers' audio, so it runs at the video queue's priority.
    private let audioWaveformQueue = DispatchQueue(label: "com.taption.shotguide.camera.audio.waveform", qos: .userInitiated)
    private let videoDataMultiplexer = CameraVideoDataMultiplexer()
    /// Sampled in `configureOutput` so the multiplexer can report how stale the
    /// frames it forwards are; see `CameraVideoDataMultiplexer.setVideoClock`.
    private var multiplexerVideoClock: CMClock?
    private var audioWaveformMeter: AudioWaveformMeter?
    private var audioWaveformDelegate: AudioWaveformSampleBufferDelegate?
    private var audioWaveformRouteID: String?
    private var horizonLockProcessor: HorizonLockFrameProcessor?
    private var horizonExposureBaselines: [String: (format: AVCaptureDevice.Format, duration: CMTime)] = [:]
    private var horizonLowLightTask: Task<Void, Never>?
    /// NIGHTAUTO1027: automatic night handling for the single-camera session.
    private var nightSceneState = NightScenePolicy.State()
    private var nightSceneTask: Task<Void, Never>?
    /// The auto-exposure ceiling before night lengthened it, kept per format.
    private var nightExposureBaseline: (format: AVCaptureDevice.Format, duration: CMTime)?
    private var horizonLowLightRelaxed = false
    private var horizonLockRecorder: HorizonLockMediaSink?
    /// STAMP1101: the place line for the next photo, set by the controller per shot.
    private var photoStampPlaceName: String?

    func setPhotoStampPlace(_ name: String?) {
        photoStampPlaceName = name
    }

    /// SENSLUT1101: the active sensor's ISO, exposure time and white-balance temperature.
    func currentSensorContext() -> CameraLUTSensorContext? {
        guard let device = currentVideoInput?.device else { return nil }
        let gains = device.deviceWhiteBalanceGains
        let cct: Double? = gains.redGain >= 1 && gains.blueGain >= 1 && gains.greenGain >= 1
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

    /// The photo-output features switched off for a calibration run, to put back afterwards.
    private var calibrationSavedPhotoFeatures: (live: Bool, depth: Bool, matte: Bool, zsl: Bool, responsive: Bool,
                                                deferred: Bool, preset: AVCaptureSession.Preset,
                                                format: AVCaptureDevice.Format?)?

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
                + "deferred \(photoOutput.isAutoDeferredPhotoDeliveryEnabled) preset \(session.sessionPreset.rawValue) "
                + "format \(currentVideoInput.map { CMVideoFormatDescriptionGetDimensions($0.device.activeFormat.formatDescription) }.map { "\($0.width)x\($0.height)" } ?? "-") "
                + "raw \(raw.count) bayer \(raw.filter { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }.count)"
        }
        let before = state()
        if on {
            guard calibrationSavedPhotoFeatures == nil else { return before }
            calibrationSavedPhotoFeatures = (photoOutput.isLivePhotoCaptureEnabled, photoOutput.isDepthDataDeliveryEnabled,
                                             photoOutput.isPortraitEffectsMatteDeliveryEnabled,
                                             photoOutput.isZeroShutterLagEnabled, photoOutput.isResponsiveCaptureEnabled,
                                             photoOutput.isAutoDeferredPhotoDeliveryEnabled, session.sessionPreset,
                                             currentVideoInput?.device.activeFormat)
            session.beginConfiguration()
            photoOutput.isLivePhotoCaptureEnabled = false
            photoOutput.isPortraitEffectsMatteDeliveryEnabled = false
            photoOutput.isDepthDataDeliveryEnabled = false
            if photoOutput.isAutoDeferredPhotoDeliverySupported { photoOutput.isAutoDeferredPhotoDeliveryEnabled = false }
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
            if let format = saved.format, let device = currentVideoInput?.device, device.activeFormat != format,
               (try? device.lockForConfiguration()) != nil {
                device.activeFormat = format
                device.unlockForConfiguration()
            }
            if saved.zsl, photoOutput.isZeroShutterLagSupported { photoOutput.isZeroShutterLagEnabled = true }
            if saved.responsive, photoOutput.isResponsiveCaptureSupported { photoOutput.isResponsiveCaptureEnabled = true }
            if saved.deferred, photoOutput.isAutoDeferredPhotoDeliverySupported {
                photoOutput.isAutoDeferredPhotoDeliveryEnabled = true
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
            photoOutput.capturePhoto(with: settings, delegate: delegate)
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
            photoOutput.capturePhoto(with: settings, delegate: delegate)
            DispatchQueue.global().asyncAfter(deadline: .now() + 10) {
                delegate.fail(CaptureError.unsupported("Photo did not arrive in 10 s"))
            }
        }
    }

    /// CALIB1101: loads the saved calibration for the camera now in use.
    private func activateCalibrationProfile() {
        guard let cameraID = calibrationCameraID() else { return }
        CameraCalibrationStore.shared.activate(deviceModel: CameraCalibrationStore.deviceModel, cameraID: cameraID)
    }

    /// SENSLUT1101: keeps `CameraLUTSensorState` current for the live preview (twice a second).
    private var sensorStateTask: Task<Void, Never>?

    func startSensorStateUpdates() {
        guard sensorStateTask == nil else { return }
        sensorStateTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                CameraLUTSensorState.shared.update(await self.currentSensorContext())
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }
    /// LUTLIVE1101: the next take's full-frame LUT, baked into the Horizon Lock render when that take
    /// records through the leveled writer with an untouched companion original. Set per take.
    private var horizonLiveLUT: (item: CameraLUTItem, intensity: Double)?
    private var horizonLiveLUTActive = false
    private var liveLUTFrameGrader: LiveLUTFrameGrader?

    /// LUTLIVE1101: the controller passes the take's LUT only when nothing else in the take needs
    /// the ungraded leveled frames (no regional/background LUT, aperture blur or denoise).
    func setHorizonLiveLUT(_ item: CameraLUTItem?, intensity: Double) {
        horizonLiveLUT = item.map { ($0, intensity) }
    }
    /// SAVEHW1101: bakes the look for the format the camera is delivering, before the take's first frame.
    private func makeLiveLUTGrader(_ live: (item: CameraLUTItem, intensity: Double)) -> LiveLUTMetalGrader? {
        guard let grader = LiveLUTMetalGrader(item: live.item, intensity: live.intensity,
                                              sensor: CameraLUTSensorState.shared.current) else { return nil }
        if let format = videoDataMultiplexer.latestVideoFormat { grader.prepare(format: format.description) }
        return grader
    }
    private var horizonLockAudioDelegate: HorizonLockAudioSampleBufferDelegate?
    private var horizonLockTransformObserver: (@Sendable (HorizonLockTransform) -> Void)?
    private var horizonLockFailureObserver: (@Sendable (String) -> Void)?
    private var horizonLockReadinessWatch: Task<Void, Never>?
    nonisolated(unsafe) private var audioRouteObserver: NSObjectProtocol?
    private var microphoneRouteRefreshGate = MicrophoneRouteRefreshGate()

    private var currentVideoInput: AVCaptureDeviceInput?
    private var currentAudioInput: AVCaptureDeviceInput?
    private var preparedAudioInput: AVCaptureDeviceInput?
    private var microphoneReadinessReport = MicrophoneReadinessReport.unavailable
    private var currentSettings = ShotGuideCaptureSettings.default
    /// TFIX1026A: whether the caller intends to bake its own colour/effect work
    /// into the captured pixels. Drives the deferred-delivery plan, which is
    /// session-scoped, so a change here forces a reconfiguration. Every entry
    /// point takes it as a parameter instead of exposing it as mutable state.
    private var bakesPhotoEffects = false
    private var configuredBakesPhotoEffects = false
    private var ownsHorizonAudioSession = false
    private var lastConfiguredSettings: ShotGuideCaptureSettings?
    private var requiresGraphReplacement = false
    private var didInjectConfigurationFailure = false
    private var capability = CaptureCapability.unavailable
    private var lifecycle: CaptureLifecycle = .idle
    /// Invalidates stop continuations when a reset or a newer recording takes
    /// ownership while an actor-isolated stop is suspended at an await.
    private var recordingLifecycleGeneration: UInt64 = 0
    private var activeGraph: CaptureGraphDescriptor?
    private var hardwareSupportsLivePhoto = false
    private var isConfigured = false
    private var videoFrameSink: AVCaptureVideoDataOutputSampleBufferDelegate?
    private weak var previewOrientationDriver: CameraSensorDriver?
    private var videoFrameQueue: DispatchQueue?
    private var videoFrameSinkGeneration: CaptureGeneration?
    private var videoFrameSinkRebindRequestedCount: UInt64 = 0
    private var videoFrameSinkRebindAppliedCount: UInt64 = 0
    private var videoFrameSinkRebindNoOpCount: UInt64 = 0
    /// OUTPUTKEEP1026B: set when the preview stopped needing software frames
    /// while the session was running. The output stays attached (delegate
    /// cleared, so it produces nothing) until the next graph transaction pays
    /// for the removal. See `updateVideoDataDelegate`.
    private var pendingVideoDataOutputRemoval = false
    private var previewDepthOutputUpdateRequestedCount: UInt64 = 0
    private var previewDepthOutputUpdateAppliedCount: UInt64 = 0
    private var previewDepthOutputUpdateNoOpCount: UInt64 = 0
    /// SHUTFREE1101: photos in flight, keyed by request id. The shutter is released when the
    /// exposure is done, so the next photo can start while earlier ones are still processing.
    private struct PhotoRequest {
        let delegate: PhotoCaptureDelegate
        let continuation: CheckedContinuation<CaptureResult, Error>
        let timeout: Task<Void, Never>
    }
    private var photoRequests: [Int64: PhotoRequest] = [:]
    var photosInFlight: Int { photoRequests.count }
    private var focusContinuation: CheckedContinuation<Void, Error>?
    private var focusTimeoutTask: Task<Void, Never>?
    private var movieDelegate: MovieRecordingDelegate?
    private var movieStartContinuation: CheckedContinuation<Void, Error>?
    private var movieStartTimeoutTask: Task<Void, Never>?
    private var movieContinuation: CheckedContinuation<CaptureResult, Error>?
    private var movieStopTimeoutTask: Task<Void, Never>?
    private var timeLapseRecorder: TimeLapseRecordingCoordinator?
    private var recordingSettings: ShotGuideCaptureSettings?
    private var recordingURL: URL?
    /// REVTOP1027 (E3): a take whose stop timed out. AVFoundation may still be finishing the
    /// file, so it is not deleted; its late `didFinish` keeps or saves it.
    private var stopTimedOutRecordingURL: URL?
    private var recordingMetadataSnapshot: CaptureMetadataSnapshot?
    private var captureControls: [AVCaptureControl] = []
    private var configuredCaptureFrameRate: Double = 0
    private var videoRotationAngle: CGFloat = 90
    private var physicalOrientation = CameraPhysicalOrientation.portrait
    private var usesHorizonLevelRotation = true
    private let portraitLockedPreviewCanvas: Bool
    nonisolated(unsafe) private var photoLibraryActivationObserver: NSObjectProtocol?
    private let photoLibraryImporter = CameraPhotoLibraryImporter()
    private var sensorRotationOverrides: [MultiCameraRole: Double] = [:]
    private var orientationEpoch: UInt64 = 0
    private let sensorOrientationRegistry = SensorOrientationRegistry()
    private var sensorOrientationSnapshot: SensorUprightSnapshot?
    private var sensorRegistrySnapshot: SensorRegistrySnapshot?
    private var devicePhotoDimensionsByID: [String: [CameraDevicePhotoDimensions]] = [:]
    /// UIMIN1017A: the resolution list is filtered to standard ratios, so "what does
    /// this device actually advertise" is no longer visible from the menu alone.
    /// Record it once per service so a device run can answer that question exactly.
    private var didRecordPhotoResolutionInventory = false
    private var sensorRegistryGeneration: UInt64 = 0
    private var zoomOperationGeneration: UInt64 = 0
    private static let photoCaptureTimeoutNanoseconds: UInt64 = 30_000_000_000
    private static let focusTimeoutNanoseconds: UInt64 = 3_000_000_000
    private static let serializesFullyProcessedShots =
        CameraGPUResources.shared?.device.supportsFamily(.apple7) == false
    private static let movieStartTimeoutNanoseconds: UInt64 = 10_000_000_000
    private static let movieStopTimeoutNanoseconds: UInt64 = 30_000_000_000

    nonisolated static func requestsDepthData(for mode: CameraMode) -> Bool {
        mode == .portrait
    }

    init(
        previewOrientationDriver: CameraSensorDriver? = nil,
        portraitLockedPreviewCanvas: Bool = false
    ) {
        self.previewOrientationDriver = previewOrientationDriver
        self.portraitLockedPreviewCanvas = portraitLockedPreviewCanvas
        let stream = AsyncStream<[CinematicSubject]>.makeStream(
            bufferingPolicy: .bufferingNewest(1)
        )
        cinematicSubjects = stream.stream
        let qrStream = AsyncStream<[String]>.makeStream(bufferingPolicy: .bufferingNewest(1))
        liveQRCodes = qrStream.stream
        cinematicMetadataMonitor = CinematicMetadataMonitor(continuation: stream.continuation,
                                                            qrContinuation: qrStream.continuation)
        metadataOutput.setMetadataObjectsDelegate(cinematicMetadataMonitor, queue: frameQueue)
        photoLibraryActivationObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            Task { await self?.handlePhotoLibraryActivation() }
        }
        audioRouteObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil
        ) { [weak self] notification in
            // VIDLOG1015: category/configuration changes include our own setters.
            // Only physical arrival/removal requests a new preference selection.
            let reason = (notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue
            let hardwareChanged = reason == AVAudioSession.RouteChangeReason.newDeviceAvailable.rawValue
                || reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
            // AIRSTALL1108: posted on the main thread during a route switch; reading AVAudioSession there
            // waited on the switch (12 of 12 main-thread samples, 2 s frozen with AirPods at Record).
            DispatchQueue.global(qos: .utility).async {
            // AIRLR1018B: every route change records the whole audio session state, so a hidden or
            // missing Bluetooth route is visible in the log (category options decide what is listed).
            let audio = AVAudioSession.sharedInstance()
            CameraDiagnostics.shared.record("audio_route_snapshot", fields: [
                "reason": reason.map(String.init) ?? "none",
                "category": audio.category.rawValue,
                "mode": audio.mode.rawValue,
                "options": String(audio.categoryOptions.rawValue),
                "inputs": audio.currentRoute.inputs.map { "\($0.portType.rawValue):\($0.channels?.count ?? 0)" }.joined(separator: ","),
                "outputs": audio.currentRoute.outputs.map(\.portType.rawValue).joined(separator: ","),
                "available_inputs": (audio.availableInputs ?? []).map(\.portType.rawValue).joined(separator: ","),
                "preferred_input": audio.preferredInput?.portType.rawValue ?? "none"
            ])
            if hardwareChanged {
                // AIRLR1018A: record what the route exposes (channels, data sources, HQ support) so
                // the earbud channel layout is known from logs, not assumed.
                CameraDiagnostics.shared.record("airpods_route_probe", fields:
                    AirPodsTrackRecorder.bluetoothRouteProbeFields().merging(
                        ["trigger": hardwareChanged ? "route_change" : "other",
                         "input_channels": String(AVAudioSession.sharedInstance().inputNumberOfChannels)]
                    ) { current, _ in current })
            }
            }
            Task { await self?.refreshMicrophoneDirectionAfterRouteChange(requestPreferences: hardwareChanged) }
        }
    }

    /// MCAUD1019: route changes are system-wide. While the multi-camera session owns the
    /// microphones (the single session is stopped), re-taking the app audio session here
    /// collapsed its per-direction built-in routes (3 -> 1 channel) and the multi-camera
    /// session failed with -11800/-12780. Only the running single session reacts.
    private func refreshMicrophoneDirectionAfterRouteChange(requestPreferences: Bool) {
        guard session.isRunning else { return }
        // MICROUTE1026C: one call now does both halves — the refresh resolves the
        // route through the policy and applies it, so there is no second opinion
        // to disagree with. MICAUTO1019's reason for the second call was that
        // apply() used to back off while AirPods owned the route; the policy
        // models that as an input inventory instead of a special case.
        refreshMicrophoneDirection(requestPreferences: requestPreferences)
    }

    deinit {
        if let audioRouteObserver { NotificationCenter.default.removeObserver(audioRouteObserver) }
        if let photoLibraryActivationObserver {
            NotificationCenter.default.removeObserver(photoLibraryActivationObserver)
        }
        // Nil each continuation right after resuming: a CheckedContinuation
        // resumed twice traps, and reset() already clears them this way.
        for request in photoRequests.values {
            request.timeout.cancel()
            request.continuation.resume(throwing: CaptureError.cancelled)
        }
        photoRequests.removeAll()
        focusTimeoutTask?.cancel()
        focusContinuation?.resume(throwing: CaptureError.cancelled)
        focusContinuation = nil
        movieStartTimeoutTask?.cancel()
        movieStartContinuation?.resume(throwing: CaptureError.cancelled)
        movieStartContinuation = nil
        movieStopTimeoutTask?.cancel()
        movieContinuation?.resume(throwing: CaptureError.cancelled)
        movieContinuation = nil
        timeLapseRecorder?.cancel()
        horizonLockRecorder?.cancel()
        horizonLockProcessor?.stop()
        audioDataOutput.setSampleBufferDelegate(nil, queue: nil)
        audioWaveformDelegate = nil
        horizonLockAudioDelegate = nil
        movieDelegate = nil
        horizonLockTransformObserver = nil
        horizonLockFailureObserver = nil
        videoDataMultiplexer.setHorizonLock(processor: nil, sink: nil, transformObserver: nil)
        videoDataMultiplexer.detachAll()
        videoDataMultiplexer.setSink(nil)
        videoDataMultiplexer.setVideoClock(nil)
        videoFrameSink = nil
        videoFrameQueue = nil
        videoFrameSinkGeneration = nil
        videoDataOutput.setSampleBufferDelegate(nil, queue: nil)
        depthDataOutput.setDelegate(nil, callbackQueue: nil)
        metadataOutput.setMetadataObjectsDelegate(nil, queue: nil)
    }

    // MARK: Authorization and capability discovery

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
        result.photoQuality.supportsHEIF = photoOutput.availablePhotoCodecTypes.contains(.hevc)
        result.photoQuality.supportsZeroShutterLag = photoOutput.isZeroShutterLagSupported
        result.photoQuality.supportsResponsiveCapture = photoOutput.isResponsiveCaptureSupported
        result.photoQuality.supportsDeferredDelivery = photoOutput.isAutoDeferredPhotoDeliverySupported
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

    // MARK: Session lifecycle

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
    private func startSessionWithWatchdog(phase: String, mode: CameraMode) throws {
        let timeout = SingleCameraSessionRuntime.startTimeout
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
        recordingLifecycleGeneration &+= 1
        zoomOperationGeneration &+= 1
        horizonLowLightTask?.cancel()
        horizonLowLightTask = nil
        cancelNightSceneMonitor()
        if movieContinuation != nil {
            CameraDiagnostics.shared.record("recording_stop_cancelled_for_graph_reset")
            completeMovieRecording(.failure(CaptureError.cancelled))
        }
        if !photoRequests.isEmpty {
            CameraDiagnostics.shared.record("photo_capture_cancelled_for_graph_reset",
                                            fields: ["in_flight": String(photoRequests.count)])
            for id in Array(photoRequests.keys) { completePhotoCapture(.failure(CaptureError.cancelled), id: id) }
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

    /// The output a take with these settings is written from, and so the one whose connection carries its
    /// stabilization. GRIDNIGHT1112: a take written from the data output (4:3 crop, live grade:
    /// `sharesHighRateMovieData`) has no movie output; reading that one gave no mode (-99) and an empty Action readback.
    private func recordingOutput(for settings: ShotGuideCaptureSettings) -> AVCaptureOutput {
        let usesDataOutput = settings.mode == .timeLapse || settings.timeLapseIntervalSeconds > 0
            || (settings.singleCameraMode == .video && settings.horizonLockMode.isEnabled)
            || settings.sharesHighRateMovieData
        return usesDataOutput ? videoDataOutput : movieOutput
    }

    private func refreshedActiveCapability() -> CaptureCapability {
        guard capability != .unavailable else { return capability }
        var result = capability
        let stabilizationConnection = recordingOutput(for: currentSettings).connection(with: .video)
        result.preferredVideoStabilizationModeRawValue = stabilizationConnection?.preferredVideoStabilizationMode.rawValue
        result.activeVideoStabilizationModeRawValue = stabilizationConnection?.activeVideoStabilizationMode.rawValue
        result.supportsRAW = photoOutput.isAppleProRAWSupported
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

    private func cinematicCapabilityStatus(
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

    private func hardwareApertureCapabilityStatus(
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

    private func resolveHorizonLockSupport(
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
        if Self.exceedsObservedHorizonLockHardwareBudget(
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

    nonisolated static func exceedsObservedHorizonLockHardwareBudget(
        width: Int,
        height: Int,
        frameRate: Double
    ) -> Bool {
        let pixels = Double(width) * Double(height)
        return frameRate > 60.01 && pixels >= 3_840.0 * 2_160.0
    }

    nonisolated static func horizonLockFormatRequest(
        _ requested: ShotGuideCaptureSettings
    ) -> ShotGuideCaptureSettings {
        guard requested.singleCameraMode == .video, requested.videoResolution.isAutomatic else { return requested }
        // Auto normally prefers the largest sensor raster, including the
        // full-sensor format that cannot run Horizon Lock on this device.
        // Use 1080p for Auto + Horizon; Off restores normal Auto selection.
        var result = requested
        result.videoResolution = .hd1080
        if !result.frameRate.isFinite || result.frameRate <= 0 {
            result.frameRate = 30
        }
        return result
    }

    nonisolated static func horizonPipelineReady(
        renderedFrames: Int, audioRequired: Bool, inputChannels: Int,
        sampleRate: Double, recordingAudioMode: Bool,
        cinematicMode: Bool = false,
        automaticAudioSession: Bool = false,
        recentValidAudioSample: Bool = false,
        nativePassthroughFrames: Int = 0
    ) -> Bool {
        max(renderedFrames, nativePassthroughFrames) >= 3 && (!audioRequired
            || (inputChannels > 0 && sampleRate.isFinite && sampleRate > 0
                && (recordingAudioMode
                    || (cinematicMode && automaticAudioSession && recentValidAudioSample))))
    }

    private func configureHorizonAudioSession(for settings: ShotGuideCaptureSettings) throws {
        releaseOwnedBluetoothAudioSessionIfNeeded()
        if AirPodsTrackRecorder.shared.isActive {
            session.usesApplicationAudioSession = true
            session.automaticallyConfiguresApplicationAudioSession = false
            return
        }
        let required = settings.singleCameraMode == .video && settings.horizonLockMode.isEnabled
            && settings.includeAudio
            && CameraHardwareDiscovery.authorizationState(for: .audio) == .authorized
        guard required else {
            releaseHorizonAudioSession()
            return
        }
        // The data-output graph has no movie output to maintain AVFoundation's
        // automatic recording mode. One owner configures/activates shared audio.
        session.usesApplicationAudioSession = true
        session.automaticallyConfiguresApplicationAudioSession = false
        let audio = AVAudioSession.sharedInstance()
        if ownsHorizonAudioSession, audio.category == .playAndRecord,
           audio.mode == .videoRecording, audio.inputNumberOfChannels > 0 { return }
        do {
            try audio.setCategory(.playAndRecord, mode: .videoRecording,
                                  options: [.defaultToSpeaker, .allowBluetoothHFP])
            try audio.setActive(true)
            ownsHorizonAudioSession = true
            CameraDiagnostics.shared.record("horizon_audio_session_activated", fields: [
                "category": audio.category.rawValue,
                "mode": audio.mode.rawValue,
                "input_channels": String(audio.inputNumberOfChannels),
                "sample_rate": String(audio.sampleRate),
                "automatic_capture_audio": String(session.automaticallyConfiguresApplicationAudioSession)
            ])
        } catch {
            // setCategory can succeed before activation fails; return ownership
            // to capture even on this partial setup path.
            try? audio.setActive(false, options: .notifyOthersOnDeactivation)
            session.automaticallyConfiguresApplicationAudioSession = true
            ownsHorizonAudioSession = false
            CameraDiagnostics.shared.record(error: error, event: "horizon_audio_session_activation_failed")
            throw error
        }
    }

    private func releaseHorizonAudioSession() {
        guard ownsHorizonAudioSession, !AirPodsTrackRecorder.shared.isActive else { return }
        defer {
            ownsHorizonAudioSession = false
            session.automaticallyConfiguresApplicationAudioSession = true
        }
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            CameraDiagnostics.shared.record("horizon_audio_session_released")
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "horizon_audio_session_release_failed")
        }
    }

    /// MODSPD2901: the preview is published as soon as the session runs; the
    /// Horizon Lock pipeline converges in the background. Recording still
    /// awaits `waitForHorizonLockReadiness()` itself, and a pipeline that never
    /// converges takes the same runtime-failure path (Horizon Lock turned off).
    private func cancelHorizonLockReadinessWatch() {
        horizonLockReadinessWatch?.cancel()
        horizonLockReadinessWatch = nil
    }

    private func beginHorizonLockReadinessWatch() {
        cancelHorizonLockReadinessWatch()
        guard (currentSettings.singleCameraMode == .video || currentSettings.mode == .cinematic),
              currentSettings.horizonLockMode.isEnabled,
              let processor = horizonLockProcessor else { return }
        horizonLockReadinessWatch = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.waitForHorizonLockReadiness()
            } catch is CancellationError {
            } catch CaptureError.cancelled {
            } catch {
                await self.reportHorizonLockReadinessFailure(error, processor: processor)
            }
        }
    }

    private func reportHorizonLockReadinessFailure(
        _ error: Error,
        processor: HorizonLockFrameProcessor
    ) {
        guard horizonLockProcessor === processor, horizonLockRecorder == nil else { return }
        CameraDiagnostics.shared.record(error: error, event: "horizon_lock_readiness_failed_after_preview")
        horizonLockFailureObserver?(error.localizedDescription)
    }

    private func waitForHorizonLockReadiness() async throws {
        guard (currentSettings.singleCameraMode == .video || currentSettings.mode == .cinematic), currentSettings.horizonLockMode.isEnabled,
              let processor = horizonLockProcessor else { return }
        for _ in 0..<200 {
            try Task.checkCancellation()
            guard horizonLockProcessor === processor else {
                throw CaptureError.cancelled
            }
            switch processor.readiness {
            case .ready:
                let audio = AVAudioSession.sharedInstance()
                if Self.horizonPipelineReady(
                    renderedFrames: processor.renderedFrameCount,
                    audioRequired: currentSettings.includeAudio && currentAudioInput != nil,
                    inputChannels: audio.inputNumberOfChannels,
                    sampleRate: audio.sampleRate,
                    recordingAudioMode: AirPodsTrackRecorder.shared.isActive
                        ? (audioWaveformMeter?.hasRecentValidSample(within: 1.5) ?? false)
                        : audio.mode == .videoRecording,
                    cinematicMode: currentSettings.mode == .cinematic,
                    automaticAudioSession: session.usesApplicationAudioSession
                        && session.automaticallyConfiguresApplicationAudioSession,
                    recentValidAudioSample: audioWaveformMeter?.hasRecentValidSample(within: 1.5) ?? false,
                    nativePassthroughFrames: processor.nativePassthroughFrameCount
                ) {
                    CameraDiagnostics.shared.record("horizon_lock_pipeline_ready", fields: [
                        "mode": currentSettings.horizonLockMode.rawValue,
                        "rendered_frames": String(processor.renderedFrameCount),
                        "native_passthrough_frames": String(processor.nativePassthroughFrameCount),
                        "audio_channels": String(audio.inputNumberOfChannels),
                        "audio_sample_rate": String(audio.sampleRate),
                        "automatic_audio_session": String(session.usesApplicationAudioSession
                            && session.automaticallyConfiguresApplicationAudioSession),
                        "recent_valid_audio_sample": String(audioWaveformMeter?.hasRecentValidSample(within: 1.5) ?? false),
                        "audio_owned": String(ownsHorizonAudioSession)
                    ])
                    return
                }
            case .failed: throw HorizonLockProcessingError.motionStartFailed
            case .unavailable: throw HorizonLockProcessingError.motionUnavailable
            case .stopped: throw CaptureError.cancelled
            case .starting: break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        let audio = AVAudioSession.sharedInstance()
        let automaticAudioSession = session.usesApplicationAudioSession
            && session.automaticallyConfiguresApplicationAudioSession
        let recentValidAudioSample = audioWaveformMeter?.hasRecentValidSample(within: 1.5) ?? false
        CameraDiagnostics.shared.record("horizon_lock_pipeline_not_ready", fields: [
            "motion": String(describing: processor.readiness),
            "rendered_frames": String(processor.renderedFrameCount),
            "native_passthrough_frames": String(processor.nativePassthroughFrameCount),
            "audio_channels": String(audio.inputNumberOfChannels),
            "audio_mode": audio.mode.rawValue,
            "capture_mode": currentSettings.mode.rawValue,
            "audio_required": String(currentSettings.includeAudio && currentAudioInput != nil),
            "automatic_audio_session": String(automaticAudioSession),
            "recent_valid_audio_sample": String(recentValidAudioSample),
            "audio_owned": String(ownsHorizonAudioSession)
        ])
        throw CaptureError.captureFailed("Horizon Lock video/audio pipeline did not become ready.")
    }

    func setHorizonLockFailureObserver(
        _ observer: (@Sendable (String) -> Void)?
    ) {
        horizonLockFailureObserver = observer
    }

    func setAudioWaveformMeter(_ meter: AudioWaveformMeter) {
        audioWaveformMeter = meter
        configureAudioWaveformDelegate()
    }

    func prepareMicrophoneRoutes() async -> MicrophoneReadinessReport {
        let authorization = await CameraHardwareDiscovery.requestAuthorization(for: .audio)
        let input = authorization == .authorized
            ? CameraHardwareDiscovery.makeDefaultAudioInput()
            : nil
        preparedAudioInput = input
        microphoneReadinessReport = CameraHardwareDiscovery.microphoneReadiness(
            input: input,
            authorization: authorization
        )
        let deviceName = input?.device.localizedName ?? "unavailable"
        CameraDiagnostics.shared.record("microphone_routes_prepared", fields: [
            "device": deviceName,
            "readback": microphoneReadinessReport.readbackValue
        ])
        return microphoneReadinessReport
    }

    /// REVTOP1027: whether the take used the enhanced built-in microphone pair; voice isolation
    /// follows it automatically.
    func usesEnhancedMicrophoneRoute() -> Bool {
        // EXTMIC1104: the policy also calls aux + system and AirPods + system "enhanced", but only
        // one input is captured there. Voice isolation must not touch an external stereo take.
        guard let route = appliedMicrophoneRoute, route.enhanced else { return false }
        return route.kind == .front || route.kind == .back
    }

    func currentCapability() -> CaptureCapability {
        refreshedActiveCapability()
    }

    func currentCaptureSettings() -> ShotGuideCaptureSettings {
        currentSettings
    }

    func currentLifecycle() -> CaptureLifecycle {
        lifecycle
    }

    // MARK: Photo and video capture

    func capturePhoto(
        settings: ShotGuideCaptureSettings? = nil,
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        horizonRollRadians: Double? = nil,
        defersPortraitEffects: Bool = false,
        // PHSAVE1025: stage the payload and return; the caller commits after
        // the shutter is released. Default keeps every other caller synchronous.
        deferPhotoSave: Bool = false,
        // TFIX1026A: the caller knows whether it will render the LUT, crop the
        // aspect or level the horizon. Deferred photo delivery would hand those
        // pixels back to the system, so the decision has to arrive before the
        // session transaction.
        bakesEffects: Bool = false,
        // SHUTFREE1101: called when the exposure is done; processing and saving continue after it.
        onShutterReleased: (@Sendable () -> Void)? = nil
    ) async throws -> CaptureResult {
        let photoPipelineStarted = ProcessInfo.processInfo.systemUptime
        pendingHorizonPhotoRoll = horizonRollRadians
        bakesPhotoEffects = bakesEffects
        let previousSettings = currentSettings
        var requested = settings ?? currentSettings
        guard authorizationState() == .authorized else {
            throw error(for: authorizationState())
        }
        guard !requested.mode.requiresVideoRecording else {
            throw CaptureError.unsupported("Not in Photo mode")
        }
        // Preserve the latest interactive focus/exposure points when a
        // caller passes a settings snapshot that predates the tap gesture.
        requested.focusPoint = requested.focusPoint ?? currentSettings.focusPoint
        requested.exposurePoint = requested.exposurePoint ?? currentSettings.exposurePoint
        currentSettings = requested
        if requested.livePhotoEnabled {
            if await requestMicrophoneAuthorization() {
                try addAudioInputIfNeeded()
            }
        }
        let graphMatches = activeGraph == CaptureGraphDescriptor.forSettings(requested)
        let requestedDeviceID = requested.mode == .photo
            ? resolveDevice(for: requested)?.device.uniqueID : requested.lensID
        let inputMatches = currentVideoInput?.device.position == (requested.position == .front ? .front : .back)
            && (requestedDeviceID == nil || currentVideoInput?.device.uniqueID == requestedDeviceID)
        let needsConfiguration = !isConfigured
            || !graphMatches
            || !inputMatches
            || previousSettings.mode != requested.mode
            || previousSettings.lensID != requested.lensID
            || previousSettings.photoResolution != requested.photoResolution
            || previousSettings.photoCodec != requested.photoCodec
            || previousSettings.livePhotoEnabled != requested.livePhotoEnabled
            || previousSettings.hdrEnabled != requested.hdrEnabled
            // TFIX1026A: the deferred-delivery switch can only change with the
            // session transaction, so a change in what we bake has to reconfigure.
            // SAVEHW1101: without deferred delivery there is no switch to change, so no rebuild.
            || (configuredBakesPhotoEffects != bakesPhotoEffects && photoOutput.isAutoDeferredPhotoDeliverySupported)
        if needsConfiguration {
            // SHUTFREE1101: earlier photos may still be processing; a rebuilt graph would cut them off.
            await waitForPhotosInFlight()
            // TFIX1026A: `configuredBakesPhotoEffects` is latched by
            // `configureSession`, so it always reflects the committed graph.
            try configureSession(for: requested)
        } else if let device = currentVideoInput?.device {
            // Keep a shutter press from rebuilding the graph, while still
            // applying the latest zoom, focus, exposure and torch controls.
            try configureDevice(device, for: requested)
        }
        guard session.isRunning else { throw CaptureError.notConfigured }

        if requested.timerDuration > 0 {
            lifecycle = .countdown
            let nanoseconds = UInt64(max(0, requested.timerDuration) * 1_000_000_000)
            try await Task.sleep(nanoseconds: nanoseconds)
        }

        lifecycle = .capturingPhoto
        try await settleFocusAndExposure(for: requested)
        let metadataSnapshot = enrichedMetadataSnapshot(
            metadataSnapshot,
            settings: requested
        )
        let result: CaptureResult
        do {
            result = embedPhotoMetadata(
                in: try await performPhotoCapture(requested, defersPortraitEffects: defersPortraitEffects,
                                                  onShutterReleased: onShutterReleased),
                snapshot: metadataSnapshot,
                codec: requested.photoCodec
            )
        } catch {
            lifecycle = .failed
            throw error
        }
        lifecycle = .ready

        guard requested.saveToPhotos, let data = result.data else { return result }
        var savedResult = result
        let hasProcessedDerivative = result.metadata["focusStackCaptureExecuted"] == "true"
            || result.metadata["shotguideDepthBokehApplied"] == "true"
            || result.metadata["portraitLightingApplied"] == "true"
            || result.metadata["shotguideAspectRatio"] != nil
        let photoSave: (saved: Bool, identifier: String?)
        var pendingSave: PhotoSaveHandle?
        if requested.outputStoragePolicy == .originalAndProcessed,
           hasProcessedDerivative,
           let nativeData = result.photoPayload?.imageData,
           nativeData != data {
            let nativeEmbeddingStarted = ProcessInfo.processInfo.systemUptime
            let nativeEmbedded = metadataSnapshot.embeddingImageMetadata(in: nativeData,
                codec: requested.photoCodec) ?? nativeData
            let nativeEmbeddingMilliseconds = (ProcessInfo.processInfo.systemUptime - nativeEmbeddingStarted) * 1_000
            let saves = try await savePhotoPairToLibrary(
                original: nativeEmbedded,
                processed: applyingRecordedStamp(data, metadata: result.metadata),
                pairedVideoURL: result.pairedVideoURL,
                metadataSnapshot: metadataSnapshot
            )
            let nativeSave = saves[0]
            photoSave = saves[1]
            var metadata = result.metadata
            metadata["photoNativeMetadataEmbeddingMilliseconds"] = String(nativeEmbeddingMilliseconds)
            metadata["nativeOriginalSavedToPhotos"] = String(nativeSave.saved)
            if let identifier = nativeSave.identifier {
                metadata["nativeOriginalPhotoLibraryIdentifier"] = identifier
            }
            savedResult = result.replacing(
                metadata: metadata
            )
        } else if deferPhotoSave {
            // PHSAVE1025: the payload is on disk and its journal is written, so
            // it survives termination. Only the Photos transaction is left, and
            // the shutter must not wait for it.
            pendingSave = try await stagePhotoToLibrary(
                data,
                pairedVideoURL: result.pairedVideoURL,
                isDeferredProxy: result.metadata["resourceType"] == "photoProxy",
                metadataSnapshot: metadataSnapshot
            )
            photoSave = (saved: false, identifier: nil)
        } else {
            photoSave = try await savePhotoToLibraryWithIdentifier(
                applyingRecordedStamp(data, metadata: result.metadata),
                pairedVideoURL: result.pairedVideoURL,
                isDeferredProxy: result.metadata["resourceType"] == "photoProxy",
                metadataSnapshot: metadataSnapshot
            )
        }
        savedResult.savedToPhotos = photoSave.saved
        savedResult.pendingSave = pendingSave
        if let identifier = photoSave.identifier {
            var metadata = savedResult.metadata
            metadata["photoLibraryIdentifier"] = identifier
            savedResult = CaptureResult(
                kind: savedResult.kind,
                data: savedResult.data,
                fileURL: savedResult.fileURL,
                pairedVideoURL: savedResult.pairedVideoURL,
                mode: savedResult.mode,
                capturedAt: savedResult.capturedAt,
                metadata: metadata,
                photoPayload: savedResult.photoPayload,
                savedToPhotos: savedResult.savedToPhotos,
                pendingSave: savedResult.pendingSave
            )
        }
        var timedMetadata = savedResult.metadata
        timedMetadata["photoServiceTotalMilliseconds"] = String(
            (ProcessInfo.processInfo.systemUptime - photoPipelineStarted) * 1_000
        )
        return CaptureResult(kind: savedResult.kind, data: savedResult.data,
            fileURL: savedResult.fileURL, pairedVideoURL: savedResult.pairedVideoURL,
            mode: savedResult.mode, capturedAt: savedResult.capturedAt,
            metadata: timedMetadata, photoPayload: savedResult.photoPayload,
            savedToPhotos: savedResult.savedToPhotos,
            pendingSave: savedResult.pendingSave)
    }

    func capturePhotoWhileRecording(
        saveToPhotos: Bool? = nil,
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        // TFIX1026A: a still taken during a take shares the take's session, so
        // this only records the intent — the take configured the switch already.
        bakesEffects: Bool = false
    ) async throws -> CaptureResult {
        guard recordingSettings?.mode != .timeLapse else {
            throw CaptureError.unsupported("Photo during time-lapse recording")
        }
        bakesPhotoEffects = bakesEffects
        guard movieOutput.isRecording || horizonLockRecorder != nil,
              let recordingSettings else {
            throw CaptureError.notRecording
        }
        var requested = recordingSettings
        if let saveToPhotos { requested.saveToPhotos = saveToPhotos }
        requested.timerDuration = 0
        requested.livePhotoEnabled = false
        requested.flashMode = .off
        let metadataSnapshot = enrichedMetadataSnapshot(
            metadataSnapshot,
            settings: requested
        )
        let result = embedPhotoMetadata(
            in: try await performPhotoCapture(requested, allowsFocusStack: false),
            snapshot: metadataSnapshot,
            codec: requested.photoCodec
        )
        guard requested.saveToPhotos, let data = result.data else { return result }
        var savedResult = result
        savedResult.savedToPhotos = try await savePhotoToLibrary(
            data,
            pairedVideoURL: nil,
            isDeferredProxy: result.metadata["resourceType"] == "photoProxy",
            metadataSnapshot: metadataSnapshot
        )
        return savedResult
    }

    func captureBurst(
        settings: ShotGuideCaptureSettings? = nil,
        count: Int = 10,
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        bakesEffects: Bool = false
    ) async throws -> [CaptureResult] {
        var requested = settings ?? currentSettings
        guard !requested.mode.requiresVideoRecording else {
            throw CaptureError.unsupported("Not in Photo mode")
        }
        bakesPhotoEffects = bakesEffects
        requested.livePhotoEnabled = false
        requested.timerDuration = 0
        pendingHorizonPhotoRoll = nil
        try configureSession(for: requested)
        let metadataSnapshot = enrichedMetadataSnapshot(
            metadataSnapshot,
            settings: requested
        )
        var results: [CaptureResult] = []
        lifecycle = .capturingPhoto
        defer {
            if lifecycle == .capturingPhoto {
                lifecycle = .ready
            }
        }
        for _ in 0..<min(max(count, 2), 20) {
            try Task.checkCancellation()
            var result = embedPhotoMetadata(
                in: try await performPhotoCapture(
                    requested,
                    prioritization: .speed,
                    allowsFocusStack: false
                ),
                snapshot: metadataSnapshot,
                codec: requested.photoCodec
            )
            if requested.saveToPhotos, let data = result.data {
                result.savedToPhotos = try await savePhotoToLibrary(
                    data,
                    pairedVideoURL: nil,
                    isDeferredProxy: result.metadata["resourceType"] == "photoProxy",
                    metadataSnapshot: metadataSnapshot
                )
            }
            results.append(result)
        }
        return results
    }

    func saveProcessedPhoto(
        _ data: Data,
        mode: CameraMode,
        metadata: [String: String],
        photoPayload: PhotoCapturePayload? = nil,
        saveToPhotos: Bool? = nil,
        codec: CapturePhotoCodec? = nil,
        metadataSnapshot: CaptureMetadataSnapshot? = nil
    ) async throws -> CaptureResult {
        let settings = currentSettings
        let metadataSnapshot = enrichedMetadataSnapshot(
            metadataSnapshot,
            settings: settings
        ).addingMediaFields(metadata)
        let embeddedData = metadataSnapshot.embeddingImageMetadata(
            in: data,
            codec: codec ?? settings.photoCodec
        ) ?? data
        var result = CaptureResult(
            kind: .photo,
            data: embeddedData,
            mode: mode,
            capturedAt: metadataSnapshot.capturedAt,
            metadata: metadata.merging(metadataSnapshot.mediaFields) { current, _ in current },
            photoPayload: photoPayload
        )
        if saveToPhotos ?? currentSettings.saveToPhotos {
            try Task.checkCancellation()
            result.savedToPhotos = try await savePhotoToLibrary(
                embeddedData,
                pairedVideoURL: nil,
                isDeferredProxy: false,
                metadataSnapshot: metadataSnapshot
            )
        }
        return result
    }

    private func performPhotoCapture(
        _ settings: ShotGuideCaptureSettings,
        prioritization: AVCapturePhotoOutput.QualityPrioritization = .quality,
        allowsFocusStack: Bool = true,
        defersPortraitEffects: Bool = false,
        onShutterReleased: (@Sendable () -> Void)? = nil
    ) async throws -> CaptureResult {
        let horizonRoll = pendingHorizonPhotoRoll
        guard session.isRunning else { throw CaptureError.notConfigured }
        let focusPlan = makeFocusStackPlan(settings: settings)
        if allowsFocusStack,
           prioritization == .quality,
           FocusStackCapturePolicy.shouldExecute(
               mode: settings.mode,
               usesRawPhotoCodec: settings.photoCodec == .raw,
               livePhotoEnabled: settings.livePhotoEnabled,
               flashModeIsOff: settings.flashMode == .off,
               plan: focusPlan,
               readCameraCapabilities: {
                   guard let device = self.currentVideoInput?.device else { return nil }
                   let supportsLockedFocus = device.isFocusModeSupported(.locked)
                   return FocusStackCapturePolicy.CameraCapabilities(
                       supportsLockedFocus: supportsLockedFocus,
                       supportsCustomLensPosition: supportsLockedFocus
                           && device.isLockingFocusWithCustomLensPositionSupported
                   )
               }
           ) {
            let stacked = try await performFocusStackCapture(settings, plan: focusPlan)
            onShutterReleased?()
            return finalizedPhotoResult(stacked, settings: settings, defersPortraitEffects: defersPortraitEffects,
                                        horizonRoll: horizonRoll)
        }
        let native = try await performNativePhotoCapture(
            settings,
            prioritization: prioritization,
            focusStackPlan: focusPlan,
            onShutterReleased: onShutterReleased
        )
        return finalizedPhotoResult(native, settings: settings, defersPortraitEffects: defersPortraitEffects,
                                    horizonRoll: horizonRoll)
    }

    private func performNativePhotoCapture(
        _ settings: ShotGuideCaptureSettings,
        prioritization: AVCapturePhotoOutput.QualityPrioritization,
        focusStackPlan: FocusStackPlan,
        onShutterReleased: (@Sendable () -> Void)? = nil
    ) async throws -> CaptureResult {
        let nativeCaptureStarted = ProcessInfo.processInfo.systemUptime
        let livePhotoURL = settings.livePhotoEnabled && photoOutput.isLivePhotoCaptureEnabled
            ? FileManager.default.temporaryDirectory.appendingPathComponent("ShotGuide-Live-\(UUID().uuidString).mov")
            : nil
        let photoSettings = try makePhotoSettings(
            for: settings,
            livePhotoURL: livePhotoURL,
            prioritization: prioritization
        )
        // SHUSIL1006: retain the actual native request, so a quiet Portrait
        // render is not mistaken for a different shutter policy or photo size.
        let shutterReadback = [
            "photoNativeRequestID": String(photoSettings.uniqueID),
            "photoShutterSoundRequested": "true",
            "photoShutterSoundSupported": String(photoOutput.isShutterSoundSuppressionSupported),
            "photoShutterSoundEnabled": String(photoSettings.isShutterSoundSuppressionEnabled),
            "photoLivePhotoRequested": String(settings.livePhotoEnabled),
            "photoLivePhotoActive": String(photoSettings.livePhotoMovieFileURL != nil),
            "photoShutterLightingEffect": settings.mode == .portrait
                ? settings.portraitLightingEffect.rawValue : "not_applicable",
            "photoNativeRequestedWidth": String(photoSettings.maxPhotoDimensions.width),
            "photoNativeRequestedHeight": String(photoSettings.maxPhotoDimensions.height),
            "photoNativeQualityPrioritization": String(photoSettings.photoQualityPrioritization.rawValue)
        ]
        // IP11NIGHT1101: on iPhone 11 Pro a shot started while another was still being fully processed
        // (a stamped or LUT shot, which cannot use Apple's deferred delivery) was exposed and then never
        // delivered: no photo, no error, no late arrival. Measured on A13 only; iPhone 18 Pro Max overlaps
        // such shots without loss. `captureReadiness` stays ready throughout, so the wait is on our own count.
        if Self.serializesFullyProcessedShots, !photoOutput.isAutoDeferredPhotoDeliveryEnabled, !photoRequests.isEmpty {
            let waitStarted = ProcessInfo.processInfo.systemUptime
            while !photoRequests.isEmpty,
                  ProcessInfo.processInfo.systemUptime - waitStarted < Double(Self.photoCaptureTimeoutNanoseconds) / 1e9 {
                try await Task.sleep(for: .milliseconds(5))
            }
            CameraDiagnostics.shared.record("photo_waited_for_previous_shot", fields: [
                "milliseconds": String(Int((ProcessInfo.processInfo.systemUptime - waitStarted) * 1_000)),
                "in_flight": String(photoRequests.count)
            ])
        }
        let capturedAt = Date()
        let requestID = photoSettings.uniqueID
        let result: CaptureResult = try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                let delegate = PhotoCaptureDelegate(
                    settings: settings,
                    livePhotoURL: livePhotoURL,
                    capturedAt: capturedAt,
                    lensPosition: currentVideoInput?.device.lensPosition,
                    focusStackPlan: focusStackPlan,
                    onCaptured: onShutterReleased
                ) { [weak self] result in
                    Task { await self?.completePhotoCapture(result, id: requestID) }
                }
                let timeout = Task.detached(priority: .userInitiated) { [weak self] in
                    do {
                        try await Task.sleep(nanoseconds: Self.photoCaptureTimeoutNanoseconds)
                    } catch {
                        return
                    }
                    guard !Task.isCancelled else { return }
                    await self?.photoCaptureTimedOut(id: requestID)
                }
                photoRequests[requestID] = PhotoRequest(delegate: delegate, continuation: continuation, timeout: timeout)
                // PHAPQ01010: count native shutter submissions independently of Photos outputs.
                CameraDiagnostics.shared.record("photo_native_request_begin", fields: [
                    "request_id": String(photoSettings.uniqueID),
                    "mode": settings.mode.rawValue,
                    "focus_stack_frames": String(focusStackPlan.frameCount),
                    "in_flight": String(photoRequests.count)
                ])
                photoOutput.capturePhoto(with: photoSettings, delegate: delegate)
            }
        }, onCancel: { [weak self] in
            Task { await self?.cancelPhotoCapture(id: requestID) }
        })
        var timedMetadata = result.metadata.merging(shutterReadback) { _, value in value }
        timedMetadata["photoNativeCaptureMilliseconds"] = String(
            (ProcessInfo.processInfo.systemUptime - nativeCaptureStarted) * 1_000
        )
        // MODSW1015A (NIGHT MODE): Apple exposes no night-mode switch, so record what the
        // shot actually ran with (ISO / exposure / requested priority / output features)
        // to let low-light behaviour be judged from evidence on a real device.
        var captureTelemetry: [String: String] = [
            "mode": settings.mode.rawValue,
            "capture_ms": timedMetadata["photoNativeCaptureMilliseconds"] ?? "unavailable",
            "requested_priority": String(photoSettings.photoQualityPrioritization.rawValue),
            "output_max_priority": String(photoOutput.maxPhotoQualityPrioritization.rawValue),
            "zero_shutter_lag": String(photoOutput.isZeroShutterLagEnabled),
            "responsive_capture": String(photoOutput.isResponsiveCaptureEnabled),
            "fast_capture_prioritization": String(photoOutput.isFastCapturePrioritizationEnabled),
            "auto_deferred_delivery": String(photoOutput.isAutoDeferredPhotoDeliveryEnabled),
            "flash_mode": String(photoSettings.flashMode.rawValue),
            "thermal_state": String(ProcessInfo.processInfo.thermalState.rawValue)
        ]
        if let device = currentVideoInput?.device {
            captureTelemetry["iso"] = String(format: "%.0f", device.iso)
            captureTelemetry["exposure_seconds"] = String(format: "%.5f", CMTimeGetSeconds(device.exposureDuration))
            captureTelemetry["device_type"] = device.deviceType.rawValue
        }
        CameraDiagnostics.shared.record("photo_native_capture_telemetry", fields: captureTelemetry)
        return result.replacing(
            metadata: timedMetadata
        )
    }

    private func finalizedPhotoResult(
        _ result: CaptureResult,
        settings: ShotGuideCaptureSettings,
        defersPortraitEffects: Bool = false,
        horizonRoll: Double?
    ) -> CaptureResult {
        // SHUTFREE1101: the roll comes with this shot; a later shot may already have set its own.
        var transformed = horizonLevelledPhotoResult(result, settings: settings, roll: horizonRoll)
        transformed = transformedPhotoResult(transformed, settings: settings)
        if !defersPortraitEffects {
            transformed = portraitLightingProcessedResult(transformed, settings: settings)
        }
        // STAMP1101: after levelling and crop, before any colour look (the deferred LUT reads this).
        transformed = stampedPhotoResult(transformed, settings: settings)
        if settings.photoCodec == .raw,
           let data = transformed.data,
           let profile = CameraDNGMetadataReader.profile(
                from: data,
                lensIdentifier: currentVideoInput?.device.uniqueID ?? "unknown"
           ) {
            var metadata = transformed.metadata
            metadata["calibrationProfile"] = profile.identifier
            metadata["calibrationSource"] = profile.source
            transformed = transformed.replacing(
                metadata: metadata
            )
        }
        return transformed
    }

    private func portraitLightingProcessedResult(
        _ result: CaptureResult,
        settings: ShotGuideCaptureSettings
    ) -> CaptureResult {
        guard settings.mode == .portrait,
              result.pairedVideoURL == nil,
              result.metadata["resourceType"] != "photoProxy",
              let payload = result.photoPayload else {
            return result
        }
        let sourceData = result.data ?? payload.imageData
        let auxiliaryGeometryMatches = result.metadata["shotguideHorizonLevelledDegrees"] == nil
        let formats: Set<OSType> = [kCVPixelFormatType_DisparityFloat16, kCVPixelFormatType_DisparityFloat32]
        let rendered = PortraitLightingRenderer.renderPortraitPhoto(
            imageData: sourceData,
            apertureFNumber: capability.hardwareApertureStatus.isSupported
                ? nil : settings.portraitEffects.effectiveApertureFNumber,
            effect: settings.portraitLightingEffect,
            intensity: Double(settings.portraitLightingIntensity),
            depthData: auxiliaryGeometryMatches ? payload.depthData : nil,
            depthIsDisparity: result.metadata["depthDataPixelFormat"].flatMap(UInt32.init).map(formats.contains) ?? false,
            portraitEffectsMatteData: auxiliaryGeometryMatches ? payload.portraitEffectsMatte : nil,
            codec: settings.photoCodec
        )
        var metadata = result.metadata
        metadata["shotguideDepthBokehApplied"] = String(rendered.backgroundBlurApplied)
        metadata["portraitBackgroundMaskSource"] = rendered.maskSource
        metadata["portraitAperture"] = settings.portraitEffects.effectiveApertureFNumber.map { String(format: "f/%.1f", $0) } ?? "off"
        metadata["portraitApertureSource"] = capability.hardwareApertureStatus.isSupported ? "lens" : "software"
        metadata["nativeOriginalPreserved"] = "true"
        metadata["portraitLightingEffect"] = rendered.status.effect.rawValue
        metadata["portraitLightingIntensity"] = String(rendered.status.intensity)
        metadata["portraitLightingApplied"] = String(rendered.status.applied)
        metadata["portraitLightingMaskSource"] = rendered.status.maskSource.rawValue
        metadata["portraitLightingFallbackReason"] = rendered.status.fallbackReason?.rawValue ?? "none"
        metadata["portraitLightingUnavailableReason"] = rendered.status.unavailableReason?.rawValue ?? "none"
        metadata["portraitLightingStatus"] = rendered.status.readbackValue
        return result.replacing(
            data: .some(rendered.data),
            metadata: metadata,
            photoPayload: .some(payload)
        )
    }

    private func makeFocusStackPlan(settings: ShotGuideCaptureSettings) -> FocusStackPlan {
        guard let device = currentVideoInput?.device else { return .nativeSingleFrame }
        // MACAUT1008: automatic close-focus planning ignores the retired macro toggle.
        let nearSubject = device.deviceType == .builtInUltraWideCamera || device.lensPosition <= 0.38
        let lowLight = device.iso > (device.activeFormat.maxISO * 0.45)
            || CMTimeGetSeconds(device.exposureDuration) > (1.0 / 30.0)
        return AdaptiveFocusStackPlanner.plan(
            nearSubject: nearSubject,
            stackingRequested: false, // PHAPQ01010: ordinary Photo has one native shutter.
            lowLight: lowLight,
            thermalState: ProcessInfo.processInfo.thermalState
        )
    }

    private func performFocusStackCapture(
        _ settings: ShotGuideCaptureSettings,
        plan: FocusStackPlan
    ) async throws -> CaptureResult {
        guard let device = currentVideoInput?.device else { throw CaptureError.notConfigured }
        let startedAt = Date()
        let originalPosition = device.lensPosition
        let originalMode = device.focusMode
        var stackSettings = settings
        stackSettings.livePhotoEnabled = false
        let stackCaptureSettings = stackSettings
        let outcome: FocusStackCaptureOutcome<CaptureResult, FocusStackMergeResult>
        do {
            outcome = try await FocusStackCaptureRuntime.execute(
                plan: plan,
                originalFocusPosition: originalPosition,
                captureNativeSingleFrame: {
                    try await self.performNativePhotoCapture(
                        settings,
                        prioritization: .quality,
                        focusStackPlan: .nativeSingleFrame
                    )
                },
                setFocus: { position in
                    try await self.setLockedFocus(position, on: device)
                },
                captureStackFrame: {
                    try await self.performNativePhotoCapture(
                        stackCaptureSettings,
                        prioritization: .speed,
                        focusStackPlan: plan
                    )
                },
                restoreFocus: {
                    try await self.restoreFocus(
                        mode: originalMode,
                        position: originalPosition,
                        on: device
                    )
                },
                merge: { captures in
                    do {
                        return try await self.focusStackMerger.merge(
                            imageData: captures.compactMap(\.data),
                            outputFormat: settings.photoCodec == .jpeg ? .jpeg : .heif
                        )
                    } catch let error as FocusStackMergeError {
                        throw CaptureError.captureFailed(error.localizedDescription)
                    }
                }
            )
        } catch FocusStackCaptureRuntimeError.noFrames {
            throw CaptureError.captureFailed("The focus stack frames could not be captured.")
        }

        switch outcome {
        case .nativeSingleFrame(let capture):
            return capture
        case let .fallback(capture, reason, lensPositions):
            return focusStackFallback(
                capture,
                reason: reason,
                positions: lensPositions,
                duration: Date().timeIntervalSince(startedAt)
            )
        case let .merged(native, merged, captures, lensPositions):
            return makeFocusStackMergedResult(
                settings: settings,
                plan: plan,
                native: native,
                merged: merged,
                captures: captures,
                lensPositions: lensPositions,
                duration: Date().timeIntervalSince(startedAt)
            )
        }
    }

    private func makeFocusStackMergedResult(
        settings: ShotGuideCaptureSettings,
        plan: FocusStackPlan,
        native: CaptureResult,
        merged: FocusStackMergeResult,
        captures: [CaptureResult],
        lensPositions: [Float],
        duration: TimeInterval
    ) -> CaptureResult {
        var metadata = native.metadata
        metadata["focusStackCaptureExecuted"] = "true"
        metadata["focusStackFrameCount"] = String(captures.count)
        metadata["focusStackAlignedFrameCount"] = String(merged.alignedFrameCount)
        metadata["focusStackRejectedFrameIndices"] = merged.rejectedFrameIndices
            .map { String($0) }
            .joined(separator: ",")
        metadata["focusStackLensPositions"] = lensPositions
            .map { String($0) }
            .joined(separator: ",")
        metadata["focusStackCaptureTimestamps"] = captures.compactMap {
            $0.metadata["captureTimestampSeconds"]
        }.joined(separator: ",")
        metadata["focusStackDurationMilliseconds"] = String(Int(duration * 1_000))
        metadata["nativeOriginalPreserved"] = "true"
        metadata["pipeline"] = "shotguide_focus_stack"
        let sourcePayload = native.photoPayload
        let payload = PhotoCapturePayload(
            imageData: sourcePayload?.imageData ?? native.data ?? merged.data,
            depthData: sourcePayload?.depthData,
            portraitEffectsMatte: sourcePayload?.portraitEffectsMatte,
            calibrationData: sourcePayload?.calibrationData,
            timestampSeconds: sourcePayload?.timestampSeconds ?? 0,
            capturedAt: sourcePayload?.capturedAt ?? native.capturedAt,
            lensPosition: sourcePayload?.lensPosition,
            focusStackPlan: plan,
            nativeOriginalPreserved: true
        )
        return CaptureResult(
            kind: .photo,
            data: merged.data,
            mode: settings.mode,
            capturedAt: native.capturedAt,
            metadata: metadata,
            photoPayload: payload
        )
    }

    private func focusStackFallback(
        _ result: CaptureResult,
        reason: String,
        positions: [Float],
        duration: TimeInterval
    ) -> CaptureResult {
        var metadata = result.metadata
        metadata["focusStackCaptureExecuted"] = "false"
        metadata["focusStackFallbackReason"] = reason
        metadata["focusStackLensPositions"] = positions
            .map { String($0) }
            .joined(separator: ",")
        metadata["focusStackDurationMilliseconds"] = String(Int(duration * 1_000))
        metadata["pipeline"] = "native_focus_fallback"
        return result.replacing(
            metadata: metadata
        )
    }

    private func setLockedFocus(
        _ position: Float,
        on device: AVCaptureDevice
    ) async throws {
        guard device.isFocusModeSupported(.locked),
              device.isLockingFocusWithCustomLensPositionSupported else {
            throw CaptureError.unsupported("This camera does not support locking a custom focus position.")
        }
        try Task.checkCancellation()
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                // REVTOP1027 (E9): a second lock supersedes the first. Resume the earlier
                // waiter and cancel its timeout so neither is left behind.
                completeFocusLock(.failure(CancellationError()))
                focusContinuation = continuation
                focusTimeoutTask = Task.detached(priority: .userInitiated) { [weak self] in
                    do {
                        try await Task.sleep(nanoseconds: Self.focusTimeoutNanoseconds)
                    } catch {
                        return
                    }
                    guard !Task.isCancelled else { return }
                    await self?.focusLockTimedOut()
                }
                device.setFocusModeLocked(lensPosition: position) { [weak self] _ in
                    Task { await self?.completeFocusLock(.success(())) }
                }
            }
        }, onCancel: { [weak self] in
            Task { await self?.cancelFocusLock() }
        })
    }

    private func focusLockTimedOut() {
        guard focusContinuation != nil else { return }
        CameraDiagnostics.shared.record("focus_lock_timed_out", fields: [
            "timeout_seconds": "3"
        ])
        completeFocusLock(
            .failure(CaptureError.captureFailed("Applying the focus position timed out."))
        )
    }

    private func cancelFocusLock() {
        guard focusContinuation != nil else { return }
        CameraDiagnostics.shared.record("focus_lock_cancelled")
        completeFocusLock(.failure(CaptureError.cancelled))
    }

    private func completeFocusLock(_ result: Result<Void, Error>) {
        guard let continuation = focusContinuation else { return }
        focusContinuation = nil
        focusTimeoutTask?.cancel()
        focusTimeoutTask = nil
        continuation.resume(with: result)
    }

    private func restoreFocus(
        mode: AVCaptureDevice.FocusMode,
        position: Float,
        on device: AVCaptureDevice
    ) async throws {
        if mode == .locked, device.isFocusModeSupported(.locked) {
            try await setLockedFocus(position, on: device)
            return
        }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if device.isFocusModeSupported(.continuousAutoFocus) {
            device.focusMode = .continuousAutoFocus
        } else if device.isFocusModeSupported(.autoFocus) {
            device.focusMode = .autoFocus
        }
    }

    /// STAMP1101 (user): burns the film data-back stamp into the lower-left corner. Skips RAW, proxies
    /// and Live Photos (the paired movie would not carry it). Re-encodes at full quality (PHOTOQ1101).
    /// STAMPBG1101 (user: saving was slow): records what to stamp at shutter time; the stamp is drawn
    /// later, off the shutter path (`CameraFilmStampEncoder`), before the Photos commit or the
    /// deferred look.
    private func stampedPhotoResult(
        _ result: CaptureResult,
        settings: ShotGuideCaptureSettings
    ) -> CaptureResult {
        guard settings.photoCodec != .raw,
              result.metadata["resourceType"] != "photoProxy",
              result.pairedVideoURL == nil else { return result }
        let fields = CameraFilmStampEncoder.fields(
            date: settings.photoStampDate ? result.capturedAt : nil,
            camera: settings.photoStampCamera,
            place: settings.photoStampPlace ? photoStampPlaceName : nil)
        guard !fields.isEmpty else { return result }
        return result.replacing(metadata: result.metadata.merging(fields) { _, new in new })
    }

    /// STAMPBG1101: draws the recorded stamp now, for the save paths that commit inside the shutter.
    private func applyingRecordedStamp(_ data: Data, metadata: [String: String]) -> Data {
        guard CameraFilmStampEncoder.hasStamp(metadata) else { return data }
        let started = ProcessInfo.processInfo.systemUptime
        let stamped = CameraFilmStampEncoder.stamped(data, fields: metadata,
                                                     context: CameraGPUResources.context(.realtime)) ?? data
        CameraDiagnostics.shared.record("photo_stamp_drawn", fields: [
            "where": "shutter", "milliseconds": String(Int((ProcessInfo.processInfo.systemUptime - started) * 1_000))])
        return stamped
    }

    /// STAMPBG1101: draws the recorded stamp into a staged photo just before it is committed.
    func stampStagedPhoto(_ handle: PhotoSaveHandle, fields: [String: String]) async {
        await photoLibraryImporter.stampStagedPhoto(handle, fields: fields)
    }

    private func transformedPhotoResult(
        _ result: CaptureResult,
        settings: ShotGuideCaptureSettings
    ) -> CaptureResult {
        if settings.mode == .portrait {
            // APRPOR1018A: Portrait saves the selected aspect (4:3, 1:1, 16:9) exactly.
            guard settings.photoCodec != .raw,
                  result.metadata["resourceType"] != "photoProxy",
                  result.pairedVideoURL == nil,
                  let sourceData = result.data,
                  let raster = Self.encodedPhotoPixelSize(sourceData),
                  Self.portraitNeedsAspectCrop(raster, targetRatio: Self.portraitTargetLongShortRatio(settings.photoResolution)) else {
                return result
            }
            let targetRatio = Self.portraitTargetLongShortRatio(settings.photoResolution)
            var cropSettings = settings
            // centerCroppedPhotoData keys off the aspect enum; map the target ratio onto it.
            cropSettings.photoAspectRatio = targetRatio < 1.1 ? .oneByOne : targetRatio < 1.5 ? .fourByThree : .sixteenByNine
            guard let croppedData = centerCroppedPhotoData(sourceData, settings: cropSettings) else { return result }
            var metadata = result.metadata
            metadata["shotguideAspectRatio"] = cropSettings.photoAspectRatio.rawValue
            metadata["shotguidePortraitAspectCrop"] = "true"
            return result.replacing(
                data: .some(croppedData),
                metadata: metadata
            )
        }
        guard settings.photoAspectRatio != .fourByThree,
              settings.mode == .photo,
              settings.photoCodec != .raw,
              result.metadata["resourceType"] != "photoProxy",
              result.pairedVideoURL == nil,
              let sourceData = result.data,
              let croppedData = centerCroppedPhotoData(sourceData, settings: settings) else {
            return result
        }
        var metadata = result.metadata
        metadata["shotguideAspectRatio"] = settings.photoAspectRatio.rawValue
        return result.replacing(
            data: .some(croppedData),
            metadata: metadata
        )
    }

    /// PHZLOCK91E: level a still photo by the roll captured at shutter time.
    /// Photo modes have no per-frame pipeline, so the correction is applied
    /// once, post-capture: rotate the upright image by −roll and centre-crop to
    /// hide the corners the rotation exposes. RAW and photoProxy are skipped
    /// (the levelling must run on a rendered RGB image, not a mosaic). Only
    /// applied when Horizon Lock is enabled in a photo mode and a usable roll
    /// was captured.
    private func horizonLevelledPhotoResult(
        _ result: CaptureResult,
        settings: ShotGuideCaptureSettings,
        roll pendingHorizonPhotoRoll: Double?
    ) -> CaptureResult {
        CameraDiagnostics.shared.record("photo_horizon_level_attempt", fields: [
            "horizon_on": String(settings.horizonLockMode.isEnabled),
            "is_photo_mode": String(settings.mode.isPhotoMode),
            "mode": settings.mode.rawValue,
            "codec": settings.photoCodec.rawValue,
            "resource_type": result.metadata["resourceType"] ?? "none",
            "has_paired_video": String(result.pairedVideoURL != nil),
            "pending_roll_deg": pendingHorizonPhotoRoll.map { String(format: "%.2f", $0 * 180 / .pi) } ?? "nil",
            "has_data": String(result.data != nil)
        ])
        let outputFormat: HorizonLeveling.OutputFormat = settings.photoCodec == .jpeg ? .jpeg : .heic
        guard settings.horizonLockMode.isEnabled,
              settings.mode.isPhotoMode,
              settings.photoCodec != .raw,
              result.metadata["resourceType"] != "photoProxy",
              result.pairedVideoURL == nil,
              let roll = pendingHorizonPhotoRoll,
              roll.isFinite,
              // Ignore sub-0.5° noise, except in a fixed-size mode: every photo there is cropped
              // to the same size, level or not.
              settings.photoFixedCropRadians != nil || abs(roll) > 0.5 * .pi / 180,
              let sourceData = result.data,
              let levelledData = HorizonLeveling.level(
                sourceData,
                // LEVELFIX1030: a fixed-size crop corrects only up to its angle, so the size never varies.
                rollRadians: HorizonLeveling.clampedRoll(roll, fixedCropRadians: settings.photoFixedCropRadians),
                // HZFIX1029: an explicit photo resolution keeps one size up to the fixed angle.
                fixedCropRadians: settings.photoFixedCropRadians,
                outputFormat: outputFormat
              )
        else {
            return result
        }
        CameraDiagnostics.shared.record("photo_horizon_level_applied", fields: [
            "roll_deg": String(format: "%.2f", roll * 180 / .pi)
        ])
        var metadata = result.metadata
        metadata["shotguideHorizonLevelledDegrees"] = String(format: "%.2f", roll * 180 / .pi)
        if let fixed = settings.photoFixedCropRadians {
            metadata["shotguideHorizonFixedCropDegrees"] = String(format: "%.0f", fixed * 180 / .pi)
        }
        return result.replacing(
            data: .some(levelledData),
            metadata: metadata
        )
    }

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
    private static func encodedPhotoPixelSize(_ data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = properties[kCGImagePropertyPixelHeight] as? CGFloat else { return nil }
        return CGSize(width: width, height: height)
    }

    private func centerCroppedPhotoData(_ data: Data, settings: ShotGuideCaptureSettings) -> Data? {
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

    private var airPodsSavedAudioMode: AVCaptureMultichannelAudioMode?
    private var airPodsSavedBluetoothHQ: Bool?
    private var airPodsVideoOrigin: Double?
    /// AIRPODS1028: false while the AirPods recorder owns the audio of the current take.
    private var recordingMovieCarriesCaptureAudio = true
    private var savesSystemEndedTake = false
    private var airPodsCorrectedVideoOrigin: Double?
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
                airPodsSavedBluetoothHQ = session.configuresApplicationAudioSessionForBluetoothHighQualityRecording
            }
            currentAudioInput?.multichannelAudioMode = .none
            audioDataOutput.spatialAudioChannelLayoutTag = kAudioChannelLayoutTag_Unknown
            session.configuresApplicationAudioSessionForBluetoothHighQualityRecording = false
        } else {
            if let mode = airPodsSavedAudioMode, let input = currentAudioInput,
               input.isMultichannelAudioModeSupported(mode) {
                input.multichannelAudioMode = mode
                audioDataOutput.spatialAudioChannelLayoutTag = Self.audioLayoutTag(for: input, mode: currentSettings.mode)
            }
            if let highQuality = airPodsSavedBluetoothHQ {
                session.configuresApplicationAudioSessionForBluetoothHighQualityRecording = highQuality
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

    private func audioHostSeconds(_ source: Double) -> Double? {
        guard source.isFinite, let clock = session.synchronizationClock else { return nil }
        let time = CMSyncConvertTime(CMTime(seconds: source, preferredTimescale: 1_000_000),
                                     from: clock, to: CMClockGetHostTimeClock())
        return time.isNumeric && time.seconds.isFinite ? time.seconds : nil
    }

    func startRecording(
        settings: ShotGuideCaptureSettings? = nil,
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        // TFIX1026A: the take configures the still pipeline as well, because a
        // photo can be taken while it runs.
        bakesEffects: Bool = false,
        // REVIEW1111: the controller turns `saveToPhotos` off to save through its queue. A take the system ends has no
        // stop for that queue to act on, so the service saves it itself.
        savesSystemEndedTake: Bool = false
    ) async throws {
        var requested = settings ?? currentSettings
        requested.enforceAudioPolicy()
        bakesPhotoEffects = bakesEffects
        self.savesSystemEndedTake = savesSystemEndedTake
        recordingMovieCarriesCaptureAudio = true
        if requested.mode == .timeLapse {
            requested.videoCodec = .hevc
        }
        guard authorizationState() == .authorized else {
            throw error(for: authorizationState())
        }
        guard !movieOutput.isRecording, timeLapseRecorder == nil,
              horizonLockRecorder == nil else {
            throw CaptureError.alreadyRecording
        }
        airPodsVideoOrigin = nil
        airPodsCorrectedVideoOrigin = nil
        let horizonSupport = horizonLockSupport(for: requested)
        guard horizonSupport.isSupported else {
            throw CaptureError.unsupported(horizonSupport.reason ?? "Horizon Lock")
        }
        if requested.includeAudio && requested.mode != .timeLapse {
            guard await requestMicrophoneAuthorization() else {
                throw CaptureError.microphoneDenied
            }
        }

        let requestedGraph = CaptureGraphDescriptor.forSettings(requested)
        let expectedPosition: AVCaptureDevice.Position = requested.position == .front ? .front : .back
        var requestedSessionSettings = requested
        requestedSessionSettings.saveToPhotos = currentSettings.saveToPhotos
        let canReuseSession = isConfigured
            && activeGraph == requestedGraph
            // TFIX1026A: a reused session keeps the photo pipeline it was built
            // with, so the deferred-delivery switch has to match too.
            && (configuredBakesPhotoEffects == bakesPhotoEffects || !photoOutput.isAutoDeferredPhotoDeliverySupported)
            && currentSettings == requestedSessionSettings
            && currentVideoInput?.device.position == expectedPosition
            && (requested.lensID == nil || currentVideoInput?.device.uniqueID == requested.lensID)
            && requested.mode != .slowMotion
        currentSettings = requested
        if canReuseSession {
            if let device = currentVideoInput?.device {
                try configureDevice(device, for: requested, preparesRecording: true)
            }
            CameraDiagnostics.shared.record("recording_session_configuration_reused", fields: [
                "mode": requested.mode.rawValue,
                "output_count": String(session.outputs.count)
            ])
        } else {
            try configureSession(for: requested, preparesRecording: true)
        }
        if requested.includeAudio && requested.mode != .timeLapse {
            try addAudioInputIfNeeded()
        }
        guard session.isRunning else { throw CaptureError.notConfigured }
        // EISDEF1024: a requested stabilization mode is not proof of an applied
        // one. Verify the active mode, but never fail the recording because a
        // stronger algorithm was unavailable on this sensor/format.
        if requested.singleCameraMode == .video, requested.effectiveVideoStabilizationIntent.isEnabled {
            await settleVideoStabilization(for: requested)
        }
        let metadataSnapshot = enrichedMetadataSnapshot(
            metadataSnapshot,
            settings: requested
        )
        recordingMetadataSnapshot = metadataSnapshot

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShotGuide-\(UUID().uuidString).mov")
        if usesSharedHighRateMovieData(for: requested) {
            // IP11V1013A: MovieFileOutput plus a separate 4K60 data tap costs
            // two sensor streams on A13. Reuse the direct writer and one full-size
            // sample source; standard audio bypasses the Omni mixer.
            try prepareTimeLapseVideoDataOutput()
            let nativeDimensions = currentVideoInput.map {
                CMVideoFormatDescriptionGetDimensions($0.device.activeFormat.formatDescription)
            }
            let recommended = try recommendedWriterVideoSettings(for: requested.videoCodec.avCodec) ?? [AVVideoCodecKey: requested.videoCodec.avCodec.rawValue,
                  AVVideoWidthKey: Int(nativeDimensions?.width ?? 0),
                  AVVideoHeightKey: Int(nativeDimensions?.height ?? 0)]
            // SAVEHW1101: baked before the writer's timeline starts, so the bake is not a hole at its head.
            let liveGrader = requested.videoCodec == .proRes422 ? nil : horizonLiveLUT.flatMap { makeLiveLUTGrader($0) }
            // OISAU1014A: this helper already removes the data connection's
            // applied rotation. Subtracting again rotates portrait samples twice.
            let remainingAngle = effectiveCaptureRotationAngle()
            let sourceClock = session.synchronizationClock ?? CMClockGetHostTimeClock()
            var writerSettings = requested
            if writerSettings.frameRate == 0 {
                let activeRate = currentVideoInput.map { 1 / $0.device.activeVideoMinFrameDuration.seconds } ?? 0
                writerSettings.frameRate = configuredCaptureFrameRate > 0 ? configuredCaptureFrameRate : activeRate
                guard writerSettings.frameRate.isFinite, writerSettings.frameRate > 0 else {
                    throw CaptureError.captureFailed("The current camera frame rate could not be determined.")
                }
            }
            var encodingSettings = qualityAdjustedVideoSettings(recommended, codec: requested.videoCodec, settings: writerSettings)
            var compression = encodingSettings[AVVideoCompressionPropertiesKey] as? [String: Any] ?? [:]
            compression[AVVideoAllowFrameReorderingKey] = false
            // APICAM1105: frames written untouched can keep the camera's HDR metadata instead of the encoder recomputing it.
            let keepsHDRMetadata = requested.hdrEnabled && liveGrader == nil
            videoDataOutput.preservesDynamicHDRMetadata = keepsHDRMetadata
            if keepsHDRMetadata { compression[kVTCompressionPropertyKey_PreserveDynamicHDRMetadata as String] = true }
            encodingSettings[AVVideoCompressionPropertiesKey] = compression
            // AIRPODS1028: under the AirPods dual route the session audio is a 3-channel
            // aggregate the AAC writer rejects; the AirPods take supplies the movie's audio.
            let movieCarriesCaptureAudio = SingleCameraAudioPolicy.movieCarriesCaptureAudio(
                includeAudio: requested.includeAudio, externalRouteActive: AirPodsTrackRecorder.shared.isActive)
            recordingMovieCarriesCaptureAudio = movieCarriesCaptureAudio
            let recorder = try HorizonLockRecorder(
                outputURL: url,
                videoMediaTimeScale: videoDataOutput.recommendedMediaTimeScaleForAssetWriter,
                videoSettings: encodingSettings,
                metadata: writerMetadata(metadataSnapshot.quickTimeMetadataItems, codec: requested.videoCodec.avCodec), includeAudio: movieCarriesCaptureAudio,
                // OISAU1014A: ordinary recording keeps the selected input's
                // channel layout; the roll writer's legacy stereo default stays intact.
                audioSettings: audioDataOutput.recommendedAudioSettingsForAssetWriter(writingTo: .mov)
                    ?? [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000,
                        AVNumberOfChannelsKey: max(1, AVAudioSession.sharedInstance().inputNumberOfChannels),
                        AVEncoderBitRateKey: 96_000 * max(1, AVAudioSession.sharedInstance().inputNumberOfChannels)],
                trackTransform: CGAffineTransform(rotationAngle: remainingAngle * .pi / 180),
                finalDisplayAspectRatio: requested.forcesLandscapeVideoOutput
                    ? VideoFramingGeometry.landscapeRatio(requested.aspectRatio)
                    : Self.aspectCropRatio(for: requested.aspectRatio),
                forceLandscape: requested.forcesLandscapeVideoOutput,
                sourceTimelineOriginProvider: { CMClockGetTime(sourceClock).seconds })
            // OISAU1014A: prepare the writer off the sensor callback queue;
            // cold encoder setup otherwise discards the first ~7 camera frames.
            let formatDeadline = ContinuousClock.now.advanced(by: .seconds(1))
            while videoDataMultiplexer.latestVideoFormat == nil, ContinuousClock.now < formatDeadline {
                do {
                    try await Task.sleep(for: .milliseconds(10))
                } catch {
                    recorder.cancel()
                    throw error
                }
            }
            guard let format = videoDataMultiplexer.latestVideoFormat else {
                recorder.cancel()
                throw CaptureError.cameraUnavailable
            }
            let bufferedSink: BufferedMovieMediaSink
            liveGrader?.prepareFinish(frame: CGSize(width: format.width, height: format.height),
                                      canvasForFrame: { [recorder] in recorder.finalCanvas(for: $0) })
            do {
                try recorder.prepareVideo(format: format.description, width: format.width, height: format.height)
                bufferedSink = try BufferedMovieMediaSink(recorder: recorder, format: format.description,
                    width: format.width, height: format.height, frameRate: writerSettings.frameRate,
                    minimumSourceSeconds: recorder.readback.videoTimelineOriginSeconds)
            } catch {
                recorder.cancel()
                throw error
            }
            horizonLockRecorder = bufferedSink
            // SAVEHW1101: the take grades on the GPU on its way to the writer instead of after Stop.
            if let liveGrader {
                let frameGrader = LiveLUTFrameGrader(grader: liveGrader)
                liveLUTFrameGrader = frameGrader
                videoDataMultiplexer.setLiveGrader(frameGrader)
                horizonLiveLUTActive = true
            }
            videoDataMultiplexer.setHorizonLock(processor: nil, sink: bufferedSink, transformObserver: nil)
            configureAudioWaveformDelegate()
            recordingLifecycleGeneration &+= 1
            recordingSettings = requested
            recordingURL = url
            lifecycle = .recording
            CameraDiagnostics.shared.record("shared_video_data_movie_started", fields: [
                "resolution": requested.videoResolution.rawValue, "frame_rate": String(requested.frameRate),
                "codec": requested.videoCodec.rawValue, "enhanced_audio": "false",
                "horizon": "false", "hardware_cost": String(session.hardwareCost)])
            return
        }
        // Enter the custom Horizon Lock recording path only for ROLL levelling.
        // Shake stabilization now runs on the iOS HARDWARE video-stabilization
        // connection (see configureVideoConnections / configureMovieOutput), so
        // configureHorizonLockProcessor leaves horizonLockProcessor nil for a
        // shake-only recording (pipelineOn = rollOn). Gating this on
        // horizonPipelineEnabled (roll OR shake) sent a shake-only recording
        // into this branch and then threw on the nil processor guard below —
        // "Could not prepare the camera: Horizon Lock processor". Match the
        // processor's own gate: the custom pipeline runs for roll only, and a
        // shake-only take goes down the plain hardware-stabilized path.
        let horizon = (requested.singleCameraMode == .video || requested.mode == .cinematic) && requested.horizonLockMode.isEnabled
        if horizon {
            let renderedURL = requested.mode == .cinematic
                ? url.deletingPathExtension().appendingPathExtension("horizon.mov") : url
            try await waitForHorizonLockReadiness()
            guard let processor = horizonLockProcessor else {
                throw CaptureError.configurationFailed("Horizon Lock processor")
            }
            // Keep the activation-time capture transform. Re-reading gravity
            // here would change the saved raster after the handset was rotated.
            try prepareHorizonLockVideoDataOutput()
            processor.setOrientation(
                baseRotationDegrees: horizonFrameBaseRotationDegrees,
                mirrored: Self.horizonFrameIsHandednessFlipped(requested),
                effectiveHostTimestamp: CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock()))
            )
            CameraDiagnostics.shared.record("horizon_lock_recording_orientation", fields: [
                "source": "activation_orientation",
                "physical_orientation": physicalOrientation.rawValue,
                "capture_rotation": String(Double(videoRotationAngle)),
                "mode": requested.horizonLockMode.rawValue,
                "selected_fps": String(horizonSupport.frameRate)
            ])
            if requested.singleCameraMode == .video, requested.timeLapseIntervalSeconds > 0 {
                let recorder = TimeLapseRecordingCoordinator(
                    outputURL: renderedURL, playbackFrameRate: 30,
                    captureIntervalSeconds: requested.timeLapseIntervalSeconds,
                    videoCodec: requested.videoCodec.avCodec, hdrEnabled: requested.hdrEnabled,
                    rotationAngle: effectiveCaptureRotationAngle(),
                    metadata: metadataSnapshot.quickTimeMetadataItems
                )
                recorder.trace = { event, fields in CameraDiagnostics.shared.record(event, fields: fields) }
                timeLapseRecorder = recorder
                videoDataMultiplexer.attach(recorder)
                updateVideoDataDelegate()
                recordingLifecycleGeneration &+= 1
                recordingSettings = requested
                recordingURL = url
                lifecycle = .recording
                return
            }
            guard let recommendedVideoSettings = try recommendedWriterVideoSettings(
                for: requested.videoCodec.avCodec
            ) else {
                throw CaptureError.unsupported("Horizon Lock video codec")
            }
            let videoSettings = qualityAdjustedVideoSettings(
                recommendedVideoSettings, codec: requested.videoCodec, settings: requested
            )
            let recorder: HorizonLockMediaSink
            // This writer creates only the Horizon derivative in Cinematic;
            // the editable native movie is separate. Crop during its existing
            // encode as in Video, retaining the selected codec and audio.
            let finalAspectCrop = requested.forcesLandscapeVideoOutput
                ? VideoFramingGeometry.landscapeRatio(requested.aspectRatio)
                : Self.aspectCropRatio(for: requested.aspectRatio)
            let forceLandscapeAspect = requested.forcesLandscapeVideoOutput
            let direct = try HorizonLockRecorder(
                outputURL: renderedURL,
                videoMediaTimeScale: videoDataOutput.recommendedMediaTimeScaleForAssetWriter,
                videoSettings: videoSettings,
                metadata: writerMetadata(metadataSnapshot.quickTimeMetadataItems, codec: requested.videoCodec.avCodec),
                includeAudio: requested.includeAudio,
                trackTransform: CGAffineTransform(
                    rotationAngle: effectiveCaptureRotationAngle() * .pi / 180
                ),
                finalDisplayAspectRatio: finalAspectCrop,
                forceLandscape: forceLandscapeAspect
            )
            if requested.mode != .cinematic {
                // OISAU1014A: the processor determines the cropped raster
                // on its first frame. Buffer that raster without blocking
                // camera delivery on the encoder's first submission.
                let buffered = try BufferedMovieMediaSink(recorder: direct,
                    frameRate: horizonSupport.frameRate)
                // HZORIG1031 (user: keep the original too): a second writer records the untouched sensor
                // frames beside the leveled take. AirPods takes stay single, because their audio alignment
                // has one corrected-movie clock only.
                if !AirPodsTrackRecorder.shared.isActive {
                    let originalURL = url.deletingPathExtension().appendingPathExtension("original.mov")
                    let rawWriter = try HorizonLockRecorder(
                        outputURL: originalURL,
                videoMediaTimeScale: videoDataOutput.recommendedMediaTimeScaleForAssetWriter,
                        videoSettings: videoSettings,
                        metadata: writerMetadata(metadataSnapshot.quickTimeMetadataItems, codec: requested.videoCodec.avCodec),
                        includeAudio: requested.includeAudio,
                        trackTransform: CGAffineTransform(
                            rotationAngle: effectiveCaptureRotationAngle() * .pi / 180
                        ),
                        finalDisplayAspectRatio: finalAspectCrop,
                        forceLandscape: forceLandscapeAspect
                    )
                    let rawBuffered = try BufferedMovieMediaSink(recorder: rawWriter,
                        frameRate: horizonSupport.frameRate)
                    let companion = HorizonCompanionMediaSink(primary: buffered, companion: rawBuffered)
                    recorder = companion
                    horizonLockRecorder = companion
                    // LUTLIVE1101: only with the companion, so the take keeps an ungraded original.
                    // Set before the sink is attached below, so every recorded frame is graded.
                    if let live = horizonLiveLUT {
                        let grader = makeLiveLUTGrader(live)
                        grader?.prepareFinish(frame: videoDataMultiplexer.latestVideoFormat.map {
                            CGSize(width: $0.width, height: $0.height) } ?? .zero,
                                              canvasForFrame: { [direct] in direct.finalCanvas(for: $0) })
                        processor.setLiveLUT(live.item, intensity: live.intensity, metalGrader: grader)
                        horizonLiveLUTActive = true
                    }
                } else {
                    recorder = buffered
                    horizonLockRecorder = buffered
                }
            } else {
                recorder = direct
                horizonLockRecorder = direct
            }
            if requested.mode == .cinematic {
                // Native capture is not recording until its didStart callback.
                // Keep preparation frames out of the corrected take.
                direct.setPaused(true)
            }
            configureAudioWaveformDelegate()
            videoDataMultiplexer.setHorizonLock(
                processor: processor,
                sink: recorder,
                transformObserver: horizonLockTransformObserver
            )
            recordingLifecycleGeneration &+= 1
            recordingSettings = requested
            recordingURL = url
            if requested.mode != .cinematic {
                lifecycle = .recording
                return
            }
        }
        if requested.mode == .timeLapse
            || (requested.singleCameraMode == .video && requested.timeLapseIntervalSeconds > 0) {
            // REVTOP1027 (C10): the output attach and the delegate update used to be two live-graph
            // commits. Blocks nest and apply at the outermost commit (AVCaptureSession.h), and
            // nothing between them awaits, so one block carries both. A failure still throws
            // from the outer commit, which keeps E6's "never report a failed attach" rule.
            session.beginConfiguration()
            var startBatchCommitted = false
            defer { if !startBatchCommitted { try? Self.commitCatchingObjCException(session) } }
            try prepareTimeLapseVideoDataOutput()
            let recorder = TimeLapseRecordingCoordinator(
                outputURL: url,
                playbackFrameRate: 30,
                captureIntervalSeconds: requested.timeLapseIntervalSeconds,
                videoCodec: requested.videoCodec.avCodec,
                hdrEnabled: requested.hdrEnabled,
                rotationAngle: effectiveCaptureRotationAngle(),
                metadata: metadataSnapshot.quickTimeMetadataItems
            )
            recorder.trace = { event, fields in CameraDiagnostics.shared.record(event, fields: fields) }
            timeLapseRecorder = recorder
            videoDataMultiplexer.attach(recorder)
            updateVideoDataDelegate()
            startBatchCommitted = true
            try Self.commitCatchingObjCException(session)
            recordingLifecycleGeneration &+= 1
            recordingSettings = requested
            recordingURL = url
            lifecycle = .recording
            return
        }
        // FILLW1027 follow-up: at some formats (action's 1920x1440 fallback on iPhone 18 Pro Max) the
        // movie output offers only ProRes. Leaving the codec unset then records ProRes, which needs
        // Pro Video Storage and aborted the app. Refuse the start instead of recording an unrequested codec.
        let offersRequestedCodec = requested.videoCodec == .proRes422
            || movieOutput.availableVideoCodecTypes.contains(requested.videoCodec.avCodec)
        guard offersRequestedCodec else {
            CameraDiagnostics.shared.record("movie_codec_unavailable", fields: [
                "requested_codec": requested.videoCodec.rawValue,
                "available_codecs": movieOutput.availableVideoCodecTypes.map(\.rawValue).joined(separator: ","),
                "mode": requested.mode.rawValue
            ])
            throw CaptureError.configurationFailed(
                "\(requested.videoCodec.rawValue) is not offered at this format. Choose another format or codec."
            )
        }
        recordingLifecycleGeneration &+= 1
        let startGeneration = recordingLifecycleGeneration
        let delegate = MovieRecordingDelegate(
            didStart: { [weak self] startPTS in
                Task {
                    guard let self else { return }
                    await self.recordMovieFrameRateReadback(for: requested, phase: "did_start")
                    await self.recordAirPodsVideoOrigin(startPTS, generation: startGeneration)
                    await self.completeMovieStart(.success(()), generation: startGeneration)
                }
            },
            didFinish: { [weak self] url, error in
                Task { [weak self] in
                    await self?.finishRecording(url: url, error: error, generation: startGeneration)
                }
            }
        )
        movieDelegate = delegate
        recordingSettings = currentSettings
        recordingURL = url
        stopTimedOutRecordingURL = nil
        configureMovieOutput(for: requested)
        // FILLW1027 follow-up: which codec the movie output really holds before start. ProRes here
        // needs Pro Video Storage and raised an NSException on iPhone 18 Pro Max (2/2 action runs).
        CameraDiagnostics.shared.record("movie_codec_before_start", fields: [
            "requested_codec": requested.videoCodec.rawValue,
            "available_prores": String(movieOutput.availableVideoCodecTypes.contains(.proRes422)),
            "available_codecs": movieOutput.availableVideoCodecTypes.map(\.rawValue).joined(separator: ","),
            "codec_key_supported": (movieOutput.connection(with: .video).map {
                String(movieOutput.supportedOutputSettingsKeys(for: $0).contains(AVVideoCodecKey))
            }) ?? "no_connection",
            "output_codec": (movieOutput.connection(with: .video).flatMap {
                movieOutput.outputSettings(for: $0)[AVVideoCodecKey] as? String
            }) ?? "unset"
        ])
        recordMovieFrameRateReadback(for: requested, phase: "output_configured")
        movieOutput.metadata = metadataSnapshot.quickTimeMetadataItems
        do {
            try await withTaskCancellationHandler(operation: {
                try await withCheckedThrowingContinuation { continuation in
                    movieStartContinuation = continuation
                    movieStartTimeoutTask = Task.detached(priority: .userInitiated) { [weak self] in
                        do {
                            try await Task.sleep(nanoseconds: Self.movieStartTimeoutNanoseconds)
                        } catch {
                            return
                        }
                        guard !Task.isCancelled else { return }
                        await self?.movieRecordingStartTimedOut(generation: startGeneration)
                    }
                    // FILLW1027 follow-up: AVCaptureMovieFileOutput raises an NSException here for some
                    // connection states, and an uncaught one aborts the app (2/2 action-mode runs on
                    // iPhone 18 Pro Max). Report it as a start failure with AVFoundation's reason.
                    var caught: NSError?
                    let started = SGRunCatchingObjCException({
                        movieOutput.startRecording(to: url, recordingDelegate: delegate)
                    }, &caught)
                    if !started {
                        let reason = caught?.localizedDescription ?? "unknown"
                        CameraDiagnostics.shared.record("movie_start_exception_caught", fields: [
                            "reason": reason,
                            "name": (caught?.userInfo["ExceptionName"] as? String) ?? "unknown",
                            "mode": requested.mode.rawValue
                        ])
                        completeMovieStart(
                            .failure(CaptureError.configurationFailed("Starting the movie recording failed: \(reason)")),
                            generation: startGeneration
                        )
                    }
                }
            }, onCancel: { [weak self] in
                Task { await self?.cancelMovieStart(generation: startGeneration) }
            })
            guard recordingLifecycleGeneration == startGeneration else {
                throw CaptureError.cancelled
            }
            if requested.mode == .cinematic { horizonLockRecorder?.setPaused(false) }
        } catch {
            guard recordingLifecycleGeneration == startGeneration else {
                throw CaptureError.cancelled
            }
            if requested.mode == .cinematic {
                horizonLockRecorder?.cancel()
                horizonLockRecorder = nil
                videoDataMultiplexer.setHorizonLock(processor: horizonLockProcessor, sink: nil,
                                                   transformObserver: horizonLockTransformObserver)
                configureAudioWaveformDelegate()
            }
            if movieOutput.isRecording {
                // REVTOP1027 (decided 2026-10-27): footage AVFoundation already wrote is kept.
                // Its late `didFinish` takes the unsolicited-finish path below and, when the
                // movie closed cleanly, saves it to Photos even though this start reports failure.
                movieOutput.stopRecording()
            } else {
                Self.removeFailedRecording(at: url, stage: "start")
            }
            restoreIdlePreviewConfiguration(for: requested)
            lifecycle = .failed
            throw error
        }
        lifecycle = .recording
    }

    private func recordAirPodsVideoOrigin(_ pts: CMTime, generation: UInt64) {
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
                // Audio arrives on time, so it ends here: left attached it ran on through the wait.
                horizonLockAudioDelegate?.setSink(nil)
                let stopHost = CMClockGetTime(CMClockGetHostTimeClock()).seconds
                let drainDeadline = ContinuousClock.now.advanced(by: .milliseconds(2500))
                while ContinuousClock.now < drainDeadline,
                      (videoDataMultiplexer.latestVideoHostPTSSeconds ?? -Double.infinity) < stopHost {
                    try Task.checkCancellation()
                    try await Task.sleep(for: .milliseconds(10))
                }
                CameraDiagnostics.shared.record("shared_video_data_movie_stop_drain", fields: [
                    "capture_stop_reached": String((videoDataMultiplexer.latestVideoHostPTSSeconds ?? -Double.infinity) >= stopHost)])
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
            processor?.setLiveLUT(nil, intensity: 0)
            liveLUTFrameGrader = nil
            horizonLiveLUTActive = false
            horizonLiveLUT = nil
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
                        try? configureHorizonLockProcessor(for: currentSettings)
                        updateVideoDataDelegate()
                    }
                    configureAudioWaveformDelegate()
                }
            }
            do {
                let rawURL = try await recorder.finish()
                guard recordingLifecycleGeneration == recorderGeneration else { throw CaptureError.cancelled }
                airPodsVideoOrigin = recorder.videoTimelineOriginSeconds.flatMap(audioHostSeconds)
                let url = recorder.didApplyFinalAspectCrop
                    ? rawURL
                    : await Self.videoAspectCropKeepingOriginal(
                        at: rawURL,
                        aspect: settings.aspectRatio,
                        forceLandscape: settings.singleCameraMode == .video && settings.forcesLandscapeVideoOutput
                    )
                guard recordingLifecycleGeneration == recorderGeneration else { throw CaptureError.cancelled }
                var metadata = try await Self.validateRecordingTrackReadback(
                    at: url,
                    expectsAudio: settings.includeAudio && recordingMovieCarriesCaptureAudio
                )
                guard recordingLifecycleGeneration == recorderGeneration else { throw CaptureError.cancelled }
                metadata["horizonLockMode"] = settings.horizonLockMode.rawValue
                metadata["horizonLockPerFrame"] = String(settings.horizonLockMode.isEnabled)
                if !settings.horizonLockMode.isEnabled { metadata["videoCaptureTransport"] = "shared_video_data" }
                let primarySink = (recorder as? HorizonCompanionMediaSink)?.primary ?? recorder
                if let buffered = primarySink as? BufferedMovieMediaSink {
                    metadata.merge(buffered.completedPacingMetadata) { _, value in value }
                }
                // HZORIG1031: the untouched original becomes the take's file and the leveled movie its
                // Horizon derivative, the same shape Cinematic already hands to deferred processing.
                var originalCompanion: URL?
                if let pair = recorder as? HorizonCompanionMediaSink {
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
                if let liveLUTCounts {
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
                let croppedURL = await Self.videoAspectCropKeepingOriginal(
                    at: summary.outputURL,
                    aspect: settings.aspectRatio,
                    forceLandscape: settings.singleCameraMode == .video && settings.forcesLandscapeVideoOutput
                )
                var metadata = summary.metadata
                metadata.merge(deviceReadback) { _, latest in latest }
                metadata["hdrEnabled"] = String(settings.hdrEnabled)
                metadata["stabilization"] = settings.stabilization.rawValue
                metadata["writerStatus"] = "completed"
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
        guard movieOutput.isRecording else { throw CaptureError.notRecording }
        let shouldSave = recordingSettings?.saveToPhotos == true
        let expectsAudio = recordingSettings?.includeAudio == true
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
                movieOutput.stopRecording()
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
                Self.removeFailedRecording(at: pendingURL, stage: "writer")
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
    private static func aspectCropRatio(for aspect: CameraAspectRatio) -> CGFloat? {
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


    private static func removeFailedRecording(at url: URL, stage: String) {
        let existed = FileManager.default.fileExists(atPath: url.path)
        try? FileManager.default.removeItem(at: url)
        CameraDiagnostics.shared.record("recording_failed_staging_removed", fields: [
            "stage": stage,
            "file_extension": url.pathExtension.lowercased(),
            "existed": String(existed),
            "exists_after": String(FileManager.default.fileExists(atPath: url.path))
        ])
    }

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
                maximumVideoForwardPTSGapSeconds: RecordingReadbackVerifier.singleCameraForwardGapLimitSeconds
            )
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

    func pauseRecording() throws {
        if let horizonLockRecorder {
            horizonLockRecorder.setPaused(true)
            if recordingSettings?.mode == .cinematic, movieOutput.isRecording { movieOutput.pauseRecording() }
            lifecycle = .paused
            return
        }
        guard recordingSettings?.mode != .timeLapse else {
            throw CaptureError.unsupported("Time-lapse paused")
        }
        guard movieOutput.isRecording else { throw CaptureError.notRecording }
        guard !movieOutput.isRecordingPaused else { return }
        movieOutput.pauseRecording()
        lifecycle = .paused
    }

    func resumeRecording() throws {
        if let horizonLockRecorder {
            horizonLockRecorder.setPaused(false)
            if recordingSettings?.mode == .cinematic, movieOutput.isRecordingPaused { movieOutput.resumeRecording() }
            lifecycle = .recording
            return
        }
        guard recordingSettings?.mode != .timeLapse else {
            throw CaptureError.unsupported("Time-lapse paused")
        }
        guard movieOutput.isRecording else { throw CaptureError.notRecording }
        guard movieOutput.isRecordingPaused else { return }
        movieOutput.resumeRecording()
        lifecycle = .recording
    }

    // MARK: Camera controls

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
        let clamped = min(max(level, 0), 1)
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

    // MARK: Private configuration

    private func configureSession(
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
        if wasRunning && !session.isRunning {
            // FSTALL1026A: this restart is the one that froze on 2026-10-26 — the
            // session was running before the graph changed, so the start happened
            // here rather than in the caller.
            try startSessionWithWatchdog(phase: "configure", mode: settings.mode)
        }
        refreshMicrophoneDirection()
    }

    // ACTLAT1006: an optional preview must not trigger the Enhanced-audio
    // single-input fallback. Retire an invalid graph and retry the same capture
    // settings and session family once with only that preview branch excluded.
    private func configureSessionGraphPreservingRecording(
        for settings: ShotGuideCaptureSettings, preparesRecording: Bool,
        horizonSupportResolution: HorizonLockSupportResolution
    ) throws {
        try configureSessionGraph(for: settings, preparesRecording: preparesRecording,
            horizonSupportResolution: horizonSupportResolution)
    }

    // CRASH1001A: outputs carry Fig session identity. Never attach an output
    // from a retired graph to a fresh session while its detach notification drains.
    private func renewSessionOutputs() {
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

    func sessionOutputIdentityReadback() -> [ObjectIdentifier] {
        [photoOutput, movieOutput, videoDataOutput, depthDataOutput, audioDataOutput, metadataOutput]
            .map { ObjectIdentifier($0) }
    }

    private func replaceSessionIfNeeded(multiCam: Bool) {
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

    private func configureSessionGraph(
        for settings: ShotGuideCaptureSettings,
        preparesRecording: Bool = false,
        horizonSupportResolution preflightedHorizonSupportResolution: HorizonLockSupportResolution? = nil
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
        let hasVideoDataConsumer = videoFrameSink != nil || timeLapseRecorder != nil || horizon || sharedMovieData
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
        let fastPreviewProxy = wantsFastIndependentVideoPreview(for: settings)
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
            previewSized: hasVideoDataConsumer && videoFrameSink != nil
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
    private func recommendedWriterVideoSettings(for codec: AVVideoCodecType) throws -> [String: Any]? {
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

    private static func commitCatchingObjCException(_ session: AVCaptureSession) throws {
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

    private func configureOutput(_ output: AVCaptureOutput, enabled: Bool, name: String) throws {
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
    private func updateVideoDataDelegateAndPreviewDepthOutputBatched() {
        let restartFrontPhoto = videoDataOutputChangeNeedsStoppedSession()
        if restartFrontPhoto { sessionRuntime.stopRunning() }
        session.beginConfiguration()
        updateVideoDataDelegate()
        updatePreviewDepthOutput()
        try? Self.commitCatchingObjCException(session)
        if restartFrontPhoto, isConfigured { sessionRuntime.startRunning() }
    }

    private func updateVideoDataDelegate() {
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

    private func usesSharedHighRateMovieData(for settings: ShotGuideCaptureSettings) -> Bool {
        // VIDNR1018A: video modes keep their native ISP recording path (wide camera,
        // MovieFileOutput, no re-encode); the depth monitor must not change recording quality.
        // LAT6025: the rule lives on the settings now, because the preview policy has to ask
        // the same question and the two answers must not drift apart.
        settings.sharesHighRateMovieData
    }

    private func wantsFastIndependentVideoPreview(for settings: ShotGuideCaptureSettings) -> Bool {
        let choice = settings.effectiveVideoStabilizationChoice
        return !usesSharedHighRateMovieData(for: settings) && videoFrameSink != nil
            && settings.singleCameraMode == .video
            && !settings.horizonLockMode.isEnabled && settings.timeLapseIntervalSeconds == 0
            && timeLapseRecorder == nil && (choice == .action || choice == .high)
    }

    private func videoDataOutputBindingIsCurrent() -> Bool {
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

    private func previewDepthOutputNeedsRefresh() -> Bool {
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
            "min_frame_duration_ms": String(Int(CMTimeGetSeconds(device.activeDepthDataMinFrameDuration) * 1000)),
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

    private func configureDepthDataConnection(mirrorFrontCamera: Bool) {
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
    private func configurePhotoQualityPipeline(for settings: ShotGuideCaptureSettings) {
        let usesProcessedPhoto = settings.photoCodec != .raw
        let policy = CameraQualityPolicy.decision(requested: .maximum)
        let plan = StillPhotoOutputQualityPlan.resolve(facts: .init(
            usesProcessedPhoto: usesProcessedPhoto,
            effectiveQuality: StillPhotoOutputQualityLevel(rawValue: policy.effective.rawValue) ?? .balanced,
            requestedPhotoPixels: settings.photoResolution.pixelCount,
            supportsZeroShutterLag: photoOutput.isZeroShutterLagSupported,
            supportsResponsiveCapture: photoOutput.isResponsiveCaptureSupported,
            supportsDeferredPhotoDelivery: photoOutput.isAutoDeferredPhotoDeliverySupported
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
            isAutoDeferredPhotoDeliveryEnabled: photoOutput.isAutoDeferredPhotoDeliveryEnabled,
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
            photoOutput.isAutoDeferredPhotoDeliveryEnabled = plan.isAutoDeferredPhotoDeliveryEnabled
        }
        if changes.contains(.contentAwareDistortionCorrection) {
            photoOutput.isContentAwareDistortionCorrectionEnabled = plan.isContentAwareDistortionCorrectionEnabled
        }
    }

    private func stillPhotoOutputQualityPrioritization(
        from value: AVCapturePhotoOutput.QualityPrioritization
    ) -> StillPhotoOutputQualityPrioritization {
        switch value {
        case .speed: return .speed
        case .balanced: return .balanced
        case .quality: return .quality
        @unknown default: return .quality
        }
    }

    private func avPhotoQualityPrioritization(
        from value: StillPhotoOutputQualityPrioritization
    ) -> AVCapturePhotoOutput.QualityPrioritization {
        switch value {
        case .speed: return .speed
        case .balanced: return .balanced
        case .quality: return .quality
        }
    }

    private func configureDevice(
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
            device.activeMaxExposureDuration = CMTime(seconds: duration, preferredTimescale: 1_000_000_000)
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
                        settings.manualExposureDurationSeconds,
                        CMTimeGetSeconds(format.minExposureDuration)
                    ),
                    min(CMTimeGetSeconds(format.maxExposureDuration), frameMaximum)
                )
                let duration = CMTime(seconds: durationSeconds, preferredTimescale: 1_000_000_000)
                let iso = min(max(settings.manualISO, format.minISO), format.maxISO)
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
                                settings.manualExposureDurationSeconds,
                                CMTimeGetSeconds(format.minExposureDuration)
                            ),
                            min(CMTimeGetSeconds(format.maxExposureDuration), frameMaximum)
                        )
                        duration = CMTime(seconds: durationSeconds, preferredTimescale: 1_000_000_000)
                        iso = min(max(settings.manualISO, format.minISO), format.maxISO)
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
        let wantsHDR = settings.hdrEnabled
            && settings.mode != .portrait
            && device.activeFormat.isVideoHDRSupported
            && device.isVideoHDREnabled
        guard let target = CameraCaptureColorSpacePolicy.preferred(
            supported: supported, hdrEnabled: wantsHDR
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
        CameraDiagnostics.shared.record("camera_color_space_applied", fields: [
            "mode": settings.mode.rawValue,
            "hdr_requested": String(settings.hdrEnabled),
            "hdr_active": String(wantsHDR),
            "color_space": String(describing: target),
            "active_color_space": String(device.activeColorSpace.rawValue),
            "supported": supported.map { String(describing: $0) }.joined(separator: ",")
        ])
    }

    /// Applies the package bitrate/profile plan to AVFoundation's recommended settings.
    private func qualityAdjustedVideoSettings(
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
            adjustedCompression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String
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

    private func restoreIdlePreviewConfiguration(for settings: ShotGuideCaptureSettings) {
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
    private func settleFocusAndExposure(for settings: ShotGuideCaptureSettings) async throws {
        guard settings.mode.isPhotoMode,
              let device = currentVideoInput?.device else { return }

        let maximumWaits = 16
        for _ in 0..<maximumWaits {
            try Task.checkCancellation()
            guard device.isAdjustingFocus || device.isAdjustingExposure else { return }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
    }

    private func adaptHorizonLowLightExposure(deviceID: String, sharpLimit: Double) {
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
        device.activeMaxExposureDuration = CMTime(seconds: limit, preferredTimescale: 1_000_000_000)
        device.unlockForConfiguration()
        horizonLowLightRelaxed = relax
        CameraDiagnostics.shared.record("horizon_low_light_exposure_limit", fields: [
            "relaxed": String(relax), "applied_limit_seconds": String(limit),
            "iso": String(device.iso), "max_iso": String(format.maxISO),
            "sharp_equivalent_iso": String(sharpEquivalentISO), "device": device.uniqueID
        ])
    }

    // MARK: Night scene (NIGHTAUTO1027)

    /// Night changes only automatic exposure. Manual and locked exposure are the user's.
    private static func nightAdjustmentsAllowed(_ settings: ShotGuideCaptureSettings) -> Bool {
        settings.exposureControlMode == .automatic && !settings.focusExposureLocked
    }

    private func startNightSceneMonitorIfNeeded() {
        guard nightSceneTask == nil else { return }
        nightSceneTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: NightScenePolicy.sampleInterval)
                await self?.evaluateNightScene()
            }
        }
    }

    private func cancelNightSceneMonitor() {
        nightSceneTask?.cancel()
        nightSceneTask = nil
        nightSceneState = NightScenePolicy.State()
        nightExposureBaseline = nil
    }

    /// Lengthens the auto-exposure ceiling to the frame interval while night is active and
    /// restores it afterwards. The caller holds the device configuration lock.
    private func applyNightExposureCeiling(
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
        device.activeMaxExposureDuration = CMTime(seconds: ceiling, preferredTimescale: 1_000_000_000)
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

    private func recordHorizonExposureReadback(deviceID: String, limit: Double) {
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

    private func configureAutomaticMacro(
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

    private func configureModeSpecificCapture(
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
            preferredFormat = preferredPhotoFormat(for: device, requiresDepth: false, settings: settings)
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

        if let preferredFormat {
            device.activeFormat = preferredFormat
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
    private static func formatHasVariableAperture(_ format: AVCaptureDevice.Format) -> Bool {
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

    private func preferredVideoFormat(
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

    private func preferredVideoFormatSelection(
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

    private func preferredVideoFormatSelection(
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
        let compatibleFacts = formatFacts.filter { facts in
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
                hdrEnabled: settings.hdrEnabled && facts.supportsHDR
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
                "hdr_requested": String(settings.hdrEnabled)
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

    private func activeVideoFrameRate(for device: AVCaptureDevice) -> Double? {
        let seconds = CMTimeGetSeconds(device.activeVideoMinFrameDuration)
        guard seconds.isFinite, seconds > 0 else { return nil }
        return 1 / seconds
    }

    private func cinematicFormatSelectionRequest(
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

    private func preferredCinematicFormat(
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

    private func formatDescription(_ format: AVCaptureDevice.Format) -> String {
        let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        return "\(dimensions.width)x\(dimensions.height)"
    }

    private func selectedPhotoDimensions(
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

    private func supportedPhotoResolutions(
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

    private func hardwareZoomFactor(
        forDisplayFactor displayFactor: Double,
        device: AVCaptureDevice
    ) -> CGFloat {
        CGFloat(VideoZoomPolicy.hardwareFactor(
            forDisplayFactor: displayFactor,
            displayMultiplier: Double(device.displayVideoZoomFactorMultiplier),
            within: videoZoomRange(for: device)
        ))
    }

    private func clampedHardwareZoomFactor(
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

    private func cinematicDisplayZoomRange(for device: AVCaptureDevice) -> VideoZoomRange? {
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

    private func zoomReadback(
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

    private func settledZoomReadback(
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

    private func clampedWhiteBalanceGains(
        _ gains: AVCaptureDevice.WhiteBalanceGains,
        maximum: Float
    ) -> AVCaptureDevice.WhiteBalanceGains {
        AVCaptureDevice.WhiteBalanceGains(
            redGain: min(max(gains.redGain, 1), maximum),
            greenGain: min(max(gains.greenGain, 1), maximum),
            blueGain: min(max(gains.blueGain, 1), maximum)
        )
    }

    private func zoomPresets(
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

    private func cinematicZoomPresets(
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
    private func writerMetadata(_ items: [AVMetadataItem], codec: AVVideoCodecType) -> [AVMetadataItem] {
        guard videoDataOutput.availableVideoCodecTypesForAssetWriter(writingTo: .mov).contains(codec) else { return items }
        return items + (videoDataOutput.recommendedMovieMetadata(forVideoCodecType: codec, assetWriterOutputFileType: .mov) ?? [])
    }

    private func configureCaptureControls(for device: AVCaptureDevice) {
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
    private func recordMovieFrameRateReadback(for settings: ShotGuideCaptureSettings, phase: String) {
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

    /// ACTMODE1024: heat band that removes the Action rung before the hardware
    /// cost turns into a dropped frame.
    private(set) var stabilizationThermalBand: VideoStabilizationThermalBand = .nominal

    /// ACTMODE1024: a band change requested during a take is never applied to a
    /// running writer. It waits here and is adopted at the next configure.
    private(set) var pendingStabilizationThermalBand: VideoStabilizationThermalBand?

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
    private func adoptPendingStabilizationThermalBandIfIdle(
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
    private func supportsStabilization(_ preference: VideoConnectionStabilizationPreference) -> Bool {
        guard let device = currentVideoInput?.device,
              let mode = VideoStabilizationConnectionRuntime.nativeMode(for: preference) else { return false }
        return device.activeFormat.isVideoStabilizationModeSupported(mode)
    }

    /// ACTMODE1024: one place that resolves the rung for a given connection, so
    /// the probe, the settle step and the graph configure cannot disagree.
    private func stabilizationResolution(
        for connection: AVCaptureConnection?
    ) -> VideoStabilizationResolution {
        currentSettings.videoStabilizationResolution(
            thermalBand: stabilizationThermalBand
        ) { preference in
            guard let mode = VideoStabilizationConnectionRuntime.nativeMode(for: preference) else {
                return false
            }
            return (connection?.isVideoStabilizationSupported ?? true)
                && currentVideoInput?.device.activeFormat.isVideoStabilizationModeSupported(mode) == true
        }
    }

    /// ACTMODE1024: the field is named `output`, not `path`, because
    /// `CameraPrivacySanitizer.isSensitiveKey` replaces any key containing
    /// "path" with `[redacted]`, which made the route unreadable.
    private func recordStabilizationResolution(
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

    private func configureMovieOutput(for settings: ShotGuideCaptureSettings) {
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
    private func settleVideoStabilization(for settings: ShotGuideCaptureSettings) async {
        let output = recordingOutput(for: settings)
        guard let connection = output.connection(with: .video) else { return }
        let resolution = settings.videoStabilizationResolution(thermalBand: stabilizationThermalBand) { preference in
            guard let mode = VideoStabilizationConnectionRuntime.nativeMode(for: preference) else {
                return false
            }
            return connection.isVideoStabilizationSupported
                && currentVideoInput?.device.activeFormat.isVideoStabilizationModeSupported(mode) == true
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

    private func timeLapseDeviceReadback(settings: ShotGuideCaptureSettings) -> [String: String] {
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

    private func configureVideoConnections(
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
                        .isVideoStabilizationModeSupported(.lowLatency) == true,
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

    private func configureNativePreviewStabilization() {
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

    private func refreshSensorOrientationSnapshot() {
        guard let device = currentVideoInput?.device else { return }
        let orientation = sensorOrientationRegistry.snapshot(
            device: device,
            orientationEpoch: orientationEpoch
        )
        sensorOrientationSnapshot = orientation
        publishSensorOrientationResolution(orientation)
    }

    private func publishSensorOrientationResolution(_ sensor: SensorUprightSnapshot) {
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

    nonisolated static let portraitCanvasVideoPreviewAngle: Double = 90

    private var portraitCanvasRotationDegrees: Double {
        sensorCaptureRotationDegrees(for: Self.portraitCanvasVideoPreviewAngle)
    }

    private func sensorCaptureRotationDegrees(for deviceOrientationAngle: Double) -> Double {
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

    private var sensorRole: MultiCameraRole {
        guard currentSettings.position == .back else { return .front }
        guard let deviceType = currentVideoInput?.device.deviceType else { return .backWide }
        switch deviceType {
        case .builtInUltraWideCamera: return .backUltraWide
        case .builtInTelephotoCamera: return .backTelephoto
        default: return .backWide
        }
    }

    // Buffer and native preview share the same fixed canvas target.
    func previewRotationAngle(for sensor: SensorUprightSnapshot) -> Double {
        orientationResolution(for: sensor).previewRotationDegrees
    }

    private var horizonFrameBaseRotationDegrees: Double {
        // Motion mapping follows the actual delivered pixels, including the
        // unsupported hardware-rotation fallback, never the movie track angle.
        let applied = videoDataOutput.connection(with: .video).map { Double($0.videoRotationAngle) }
            ?? sensorOrientationSnapshot.map { previewRotationAngle(for: $0) }
            ?? Double(videoRotationAngle)
        return portraitCanvasRotationDegrees - applied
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

    private func configureHorizonLockProcessor(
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
                shakeCropScale: shakeCropScale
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

    private func handleHorizonLockRuntimeFailure(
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

    private func prepareHorizonLockVideoDataOutput() throws {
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

    private func prepareTimeLapseVideoDataOutput() throws {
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

    private func effectiveCaptureRotationAngle() -> CGFloat {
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

    private func configureVideoDataOutputBufferPolicy(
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

    private func makePhotoSettings(
        for settings: ShotGuideCaptureSettings,
        livePhotoURL: URL?,
        prioritization: AVCapturePhotoOutput.QualityPrioritization = .quality,
        records: Bool = true
    ) throws -> AVCapturePhotoSettings {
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

    /// PREPPH1106 (idea C7): reserve the still pipeline before the first shutter, as Multi Photo already
    /// does. The first of ten Horizon photos on iPhone 11 Pro took 1.33 s to save, the next 0.82 and 0.77 s.
    private func prepareStillPhotoSettings(for settings: ShotGuideCaptureSettings) {
        guard settings.mode == .photo || settings.mode == .portrait,
              session.outputs.contains(photoOutput),
              let prepared = try? makePhotoSettings(for: settings, livePhotoURL: nil, records: false) else { return }
        let started = ProcessInfo.processInfo.systemUptime
        let codec = settings.photoCodec.rawValue
        let mode = settings.mode.rawValue
        photoOutput.setPreparedPhotoSettingsArray([prepared]) { done, error in
            CameraDiagnostics.shared.record("photo_settings_prepared", fields: [
                "mode": mode, "codec": codec, "prepared": String(done),
                "elapsed_ms": String(format: "%.1f", (ProcessInfo.processInfo.systemUptime - started) * 1000),
                "error": error?.localizedDescription ?? ""
            ])
        }
    }

    private func addAudioInputIfNeeded() throws {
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
        session.configuresApplicationAudioSessionForBluetoothHighQualityRecording = !AirPodsTrackRecorder.shared.isActive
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

    private var bluetoothAudioOptionApplications: [TimeInterval] = []
    private var ownsBluetoothAudioSession = false

    /// AIRSTABLE1018A: the capture-managed audio session reset its category options at every
    /// recording start and end (back to no Bluetooth), which dropped AirPods to the speaker for a
    /// few seconds each time ("AirPods disconnected after one recording"). While Video records
    /// audio the app now owns the session with fixed Bluetooth-capable options, so capture no
    /// longer touches them. Horizon Lock keeps its own ownership; Photo/other modes hand the
    /// session back to capture.
    private var wantsOwnedBluetoothAudioSession: Bool {
        // AIRENH1018A: Enhanced Microphone is included; its external-route handling mixes the
        // connected AirPods once ("External microphone · Voice priority") once they are visible.
        currentSettings.singleCameraMode == .video && currentSettings.includeAudio
            && !currentSettings.horizonLockMode.isEnabled
            && !AirPodsTrackRecorder.shared.isActive && !ownsHorizonAudioSession
            && CameraHardwareDiscovery.authorizationState(for: .audio) == .authorized
    }

    private func releaseOwnedBluetoothAudioSessionIfNeeded() {
        guard ownsBluetoothAudioSession, !wantsOwnedBluetoothAudioSession,
              !AirPodsTrackRecorder.shared.isActive, !ownsHorizonAudioSession else { return }
        ownsBluetoothAudioSession = false
        session.automaticallyConfiguresApplicationAudioSession = true
        CameraDiagnostics.shared.record("bluetooth_audio_session_released")
    }

    private func ensureBluetoothCapableAudioSession() {
        guard wantsOwnedBluetoothAudioSession else {
            releaseOwnedBluetoothAudioSessionIfNeeded()
            return
        }
        let audio = AVAudioSession.sharedInstance()
        var wanted: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .allowBluetoothHFP]
        if #available(iOS 26.0, *) { wanted.insert(.bluetoothHighQualityRecording) }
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

    /// MICROUTE1026C: the route this session settled on. Everything that needs to
    /// name the microphone — the waveform widget, the readiness readback, the
    /// direction diagnostic — reads this instead of re-deriving it from
    /// `AVAudioSession`, whose `selectedDataSource` is nil until the route
    /// settles. That re-derivation is what showed "system" one moment and
    /// "rear" the next while a Video session was coming up.
    private var appliedMicrophoneRoute: MicrophoneRouteResolution?

    /// Which capture graph the route is being resolved for. Cinematic and the
    /// multi-camera combination have their own enhanced-microphone rules.
    private var microphoneSessionKind: MicrophoneSessionKind {
        if currentSettings.mode == .cinematic { return .cinematic }
        if currentSettings.usesMultiCamSession { return .multiCameraCombination }
        return .single
    }

    private func refreshMicrophoneDirection(requestPreferences: Bool = true) {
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
                } else {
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

    /// FIX26-1028: the audio data output's layout tag must follow the mic input's multichannel
    /// mode (FOA: Stereo for Cinematic or HOA; anything else: Unknown) before the next commit.
    private var currentAudioInputForLayout: AVCaptureDeviceInput?
    private func syncAudioDataOutputLayoutTag() {
        let tag = Self.audioLayoutTag(for: currentAudioInputForLayout ?? currentAudioInput, mode: currentSettings.mode)
        if audioDataOutput.spatialAudioChannelLayoutTag != tag {
            audioDataOutput.spatialAudioChannelLayoutTag = tag
        }
    }

    /// LIBDEV1028C: the rules are `SingleCameraAudioPolicy` (CameraModesKit, host tested).
    private static func audioLayoutTag(for input: AVCaptureDeviceInput?, mode: CameraMode) -> AudioChannelLayoutTag {
        switch SingleCameraAudioPolicy.layout(
            inputUsesFirstOrderAmbisonics: input?.multichannelAudioMode == .firstOrderAmbisonics, mode: mode) {
        case .unknown: kAudioChannelLayoutTag_Unknown
        case .stereo: kAudioChannelLayoutTag_Stereo
        case .firstOrderAmbisonics: kAudioChannelLayoutTag_HOA_ACN_SN3D | 4
        }
    }

    private static func applyFirstOrderAmbisonicsIfWanted(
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
            fields["bluetooth_hq_recording"] = String(session.configuresApplicationAudioSessionForBluetoothHighQualityRecording)
        }
        return fields
    }

    private func configureAudioWaveformDelegate() {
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

    private func enrichedMetadataSnapshot(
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

    private func embedPhotoMetadata(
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

    private func savePhotoToLibrary(
        _ data: Data,
        pairedVideoURL: URL?,
        isDeferredProxy: Bool,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws -> Bool {
        try await photoLibraryImporter.savePhotoToLibrary(data, pairedVideoURL: pairedVideoURL,
            isDeferredProxy: isDeferredProxy, metadataSnapshot: metadataSnapshot)
    }

    private func savePhotoToLibraryWithIdentifier(
        _ data: Data,
        pairedVideoURL: URL?,
        isDeferredProxy: Bool,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws -> (saved: Bool, identifier: String?) {
        try await photoLibraryImporter.savePhotoToLibraryWithIdentifier(data, pairedVideoURL: pairedVideoURL,
            isDeferredProxy: isDeferredProxy, metadataSnapshot: metadataSnapshot)
    }

    private func saveVideoToLibrary(
        _ url: URL,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws -> Bool {
        try await photoLibraryImporter.saveVideoToLibrary(url, metadataSnapshot: metadataSnapshot)
    }

    /// PHSAVE1025: durable staging only. Returns the handle the caller commits
    /// after the shutter is released.
    private func stagePhotoToLibrary(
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

    private func savePhotoPairToLibrary(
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

    private func handlePhotoLibraryActivation() async {
        await resumeAuthorizedPhotoLibraryRecovery()
    }

    private func requestMicrophoneAuthorization() async -> Bool {
        await CameraHardwareDiscovery.requestAuthorization(for: .audio) == .authorized
    }

    private func configureDeferredStartPolicy(hasVideoDataConsumer: Bool) {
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

    private func finishRecording(url: URL?, error: Error?, generation: UInt64) {
        guard recordingLifecycleGeneration == generation else { return }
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
            stopTimedOutRecordingURL = nil
            if finishedCleanly, let url = recordingURL ?? url {
                let snapshot = recordingMetadataSnapshot
                let saveToPhotos = (recordingSettings?.saveToPhotos ?? true) || savesSystemEndedTake
                CameraDiagnostics.shared.record("movie_finished_unsolicited_preserved", fields: [
                    "save_to_photos": String(saveToPhotos)
                ])
                if saveToPhotos {
                    Task { [weak self] in
                        guard let self else { return }
                        do {
                            _ = try await self.saveVideoToLibrary(url, metadataSnapshot: snapshot)
                            CameraDiagnostics.shared.record("movie_finished_unsolicited_saved")
                        } catch {
                            // The file stays in app storage; nothing is deleted on a failed save.
                            CameraDiagnostics.shared.record(error: error, event: "movie_finished_unsolicited_save_failed")
                        }
                    }
                }
            } else if let recordingURL {
                Self.removeFailedRecording(at: recordingURL, stage: "start")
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

    private func movieRecordingStopTimedOut(generation: UInt64) {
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

    private func movieRecordingStartTimedOut(generation: UInt64) {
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

    private func cancelMovieStart(generation: UInt64) {
        guard recordingLifecycleGeneration == generation else { return }
        guard movieStartContinuation != nil else { return }
        CameraDiagnostics.shared.record("recording_start_cancelled")
        completeMovieStart(.failure(CaptureError.cancelled), generation: generation)
    }

    private func completeMovieStart(_ result: Result<Void, Error>, generation: UInt64? = nil) {
        if let generation, recordingLifecycleGeneration != generation { return }
        guard let continuation = movieStartContinuation else { return }
        movieStartContinuation = nil
        movieStartTimeoutTask?.cancel()
        movieStartTimeoutTask = nil
        continuation.resume(with: result)
    }

    private func photoCaptureTimedOut(id: Int64) {
        guard photoRequests[id] != nil else { return }
        CameraDiagnostics.shared.record("photo_capture_timed_out", fields: [
            "timeout_seconds": "30", "request_id": String(id),
            "in_flight": String(photoRequests.count), "session_running": String(session.isRunning),
            "session_interrupted": String(session.isInterrupted)
        ])
        completePhotoCapture(
            .failure(CaptureError.captureFailed("Photo capture processing timed out.")), id: id
        )
    }

    private func cancelPhotoCapture(id: Int64) {
        guard photoRequests[id] != nil else { return }
        CameraDiagnostics.shared.record("photo_capture_cancelled", fields: ["request_id": String(id)])
        completePhotoCapture(.failure(CaptureError.cancelled), id: id)
    }

    private func completePhotoCapture(_ result: Result<CaptureResult, Error>, id: Int64) {
        guard let request = photoRequests.removeValue(forKey: id) else {
            // IP11NIGHT1101: the camera answered after this shot was already reported as failed.
            CameraDiagnostics.shared.record("photo_capture_late_delivery", fields: [
                "request_id": String(id), "succeeded": String((try? result.get()) != nil)
            ])
            return
        }
        request.timeout.cancel()
        request.continuation.resume(with: result)
    }

    /// SHUTFREE1101: a session change must not cut off photos still being processed.
    private func waitForPhotosInFlight(timeout: Double = 30) async {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while !photoRequests.isEmpty, ProcessInfo.processInfo.systemUptime < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private func completeMovieRecording(_ result: Result<CaptureResult, Error>) {
        guard let continuation = movieContinuation else { return }
        movieContinuation = nil
        movieStopTimeoutTask?.cancel()
        movieStopTimeoutTask = nil
        movieDelegate = nil
        recordingSettings = nil
        recordingURL = nil
        continuation.resume(with: result)
    }

    private func resolveCinematicDevice(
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

    private func resolveDevice(for settings: ShotGuideCaptureSettings) -> ResolvedCameraDevice? {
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
    private func depthMonitorDeviceSubstitute(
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

    private func discoverDevices() -> [AVCaptureDevice] {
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

    private func lensKind(for deviceType: AVCaptureDevice.DeviceType) -> CameraLensKind {
        CameraLensKind(
            rawValue: CameraHardwareDiscovery.sensorKind(for: deviceType).rawValue
        ) ?? .wide
    }

    private static func cameraAuthorizationState(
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

    private func error(for authorization: CameraAuthorizationState) -> CaptureError {
        switch authorization {
        case .restricted: return .cameraRestricted
        case .denied: return .cameraDenied
        case .authorized: return .notConfigured
        case .checking, .unavailable: return .cameraUnavailable
        }
    }
}

private extension CaptureFlashMode {
    var avMode: AVCaptureDevice.FlashMode {
        switch self {
        case .off: return .off
        case .auto: return .auto
        case .on: return .on
        }
    }

    var stillPhotoCaptureMode: StillPhotoCaptureFlashMode {
        switch self {
        case .off: return .off
        case .auto: return .auto
        case .on: return .on
        }
    }
}

private extension StillPhotoCaptureFlashMode {
    var avMode: AVCaptureDevice.FlashMode {
        switch self {
        case .off: return .off
        case .auto: return .auto
        case .on: return .on
        }
    }
}

/// CALIBV2-1101: receives one calibration RAW. Holds itself until the photo arrives (the output
/// keeps only a weak reference to its delegate).
private final class CalibrationRAWDelegate: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private var finish: ((Result<(data: Data, iso: Double, duration: Double), Error>) -> Void)?
    private var keepAlive: CalibrationRAWDelegate?
    private let lock = NSLock()
    private let wantsRAW: Bool

    init(wantsRAW: Bool = true, _ finish: @escaping (Result<(data: Data, iso: Double, duration: Double), Error>) -> Void) {
        self.wantsRAW = wantsRAW
        self.finish = finish
        super.init()
        keepAlive = self
    }

    /// Delivers once; later calls (the photo after a time-out, or the reverse) do nothing.
    private func deliver(_ result: Result<(data: Data, iso: Double, duration: Double), Error>) {
        let finish = lock.withLock { () -> ((Result<(data: Data, iso: Double, duration: Double), Error>) -> Void)? in
            defer { self.finish = nil; keepAlive = nil }
            return self.finish
        }
        finish?(result)
    }

    func fail(_ error: Error) { deliver(.failure(error)) }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error { deliver(.failure(error)); return }
        guard photo.isRawPhoto == wantsRAW, let data = photo.fileDataRepresentation() else {
            deliver(.failure(CaptureError.unsupported("RAW photo data")))
            return
        }
        let exif = photo.metadata[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        let iso = (exif[kCGImagePropertyExifISOSpeedRatings as String] as? [Double])?.first ?? 0
        let duration = exif[kCGImagePropertyExifExposureTime as String] as? Double ?? 0
        deliver(.success((data, iso, duration)))
    }
}
