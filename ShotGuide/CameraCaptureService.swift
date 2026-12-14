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

/// Serializes camera-session mutations and capture requests behind an actor.
/// Guide layers are not part of this service and are never written into media.
/// APICAM1105: the Camera Control sliders need a delegate to become active. The app has nothing to hide for them.
final class CaptureControlsActivityDelegate: NSObject, AVCaptureSessionControlsDelegate {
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

    struct CameraVideoFormatInventory {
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

    struct ResolvedCameraDevice {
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

    struct NativeVideoFormatSelection {
        let selectedFormat: AVCaptureDevice.Format?
        let formatFacts: [CameraDeviceVideoFormatFacts]
    }

    struct HorizonLockSupportResolution {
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
    nonisolated let sessionRuntime = SingleCameraSessionRuntime()
    /// W3 (Swift 6 prep #4): actor-isolated session access inside CameraCaptureService.
    var session: AVCaptureSession { sessionRuntime.session }
    /// Read-only identity exposed strictly for hardware preview layer binding.
    /// Session mutations remain serialized inside this actor.
    nonisolated var previewSessionIdentity: AVCaptureSession { sessionRuntime.session }
    /// SESRACE925 verification readback: number of retired sessions held for the
    /// process lifetime on iOS 27 (the eviction path that previously crashed on
    /// synchronous release). Read-only; used only by the opt-in session-churn UI test.
    nonisolated var retiredQuarantineCount: Int { sessionRuntime.processLifetimeQuarantineCount }
    nonisolated let cinematicSubjects: AsyncStream<[CinematicSubject]>
    /// QRLIVE1018A: QR strings detected in the live preview of photo modes.
    nonisolated let liveQRCodes: AsyncStream<[String]>

    var photoOutput = AVCapturePhotoOutput()
    /// PHZLOCK91E: roll (radians) captured at photo shutter time when Horizon
    /// Lock is on in a photo mode; the finalized still is rotated by −roll and
    /// cropped to hide the exposed corners. nil = no levelling.
    var pendingHorizonPhotoRoll: Double?
    var movieOutput = AVCaptureMovieFileOutput()
    var videoDataOutput = AVCaptureVideoDataOutput()
    var depthDataOutput = AVCaptureDepthDataOutput()
    var audioDataOutput = AVCaptureAudioDataOutput()
    var metadataOutput = AVCaptureMetadataOutput()
    let cinematicMetadataMonitor: CinematicMetadataMonitor
    let focusStackMerger = FocusStackMerger()
    let frameQueue = DispatchQueue(label: "com.taption.shotguide.camera.frames", qos: .userInitiated) // HWPATH-H5: capture callbacks (Horizon render, writer appends) run ahead of utility work.
    let depthFrameQueue = DispatchQueue(label: "com.taption.shotguide.camera.depth")
    // COREHW1101: this queue also feeds the writers' audio, so it runs at the video queue's priority.
    let audioWaveformQueue = DispatchQueue(label: "com.taption.shotguide.camera.audio.waveform", qos: .userInitiated)
    let videoDataMultiplexer = CameraVideoDataMultiplexer()
    /// Sampled in `configureOutput` so the multiplexer can report how stale the
    /// frames it forwards are; see `CameraVideoDataMultiplexer.setVideoClock`.
    var multiplexerVideoClock: CMClock?
    var audioWaveformMeter: AudioWaveformMeter?
    var audioWaveformDelegate: AudioWaveformSampleBufferDelegate?
    var audioWaveformRouteID: String?
    var horizonLockProcessor: HorizonLockFrameProcessor?
    var horizonExposureBaselines: [String: (format: AVCaptureDevice.Format, duration: CMTime)] = [:]
    var horizonLowLightTask: Task<Void, Never>?
    /// NIGHTAUTO1027: automatic night handling for the single-camera session.
    var nightSceneState = NightScenePolicy.State()
    var nightSceneTask: Task<Void, Never>?
    /// The auto-exposure ceiling before night lengthened it, kept per format.
    var nightExposureBaseline: (format: AVCaptureDevice.Format, duration: CMTime)?
    var horizonLowLightRelaxed = false
    var horizonLockRecorder: HorizonLockMediaSink? {
        // RECFAIL1116: every take's writer reports a mid-take failure to the screen.
        didSet { if horizonLockRecorder !== oldValue { installRecordingWriterFailureHandler() } }
    }
    /// RECFAIL1116: told when the take's writer stops accepting media; the screen stops and saves the take.
    var recordingWriterFailureObserver: (@Sendable (String) -> Void)?
    /// RECFAIL1116: movie-output takes whose `didFinish` was still due when `reset()` retired their generation.
    var orphanedMovieTakes: [UInt64: OrphanedMovieTake] = [:]
    /// STAMP1101: the place line for the next photo, set by the controller per shot.
    var photoStampPlaceName: String?

    /// The photo-output features switched off for a calibration run, to put back afterwards.
    var calibrationSavedPhotoFeatures: (live: Bool, depth: Bool, matte: Bool, zsl: Bool, responsive: Bool,
                                                deferred: Bool, preset: AVCaptureSession.Preset,
                                                format: AVCaptureDevice.Format?)?

    /// SENSLUT1101: keeps `CameraLUTSensorState` current for the live preview (twice a second).
    var sensorStateTask: Task<Void, Never>?

    /// LUTLIVE1101: the next take's full-frame LUT, baked into the Horizon Lock render when that take
    /// records through the leveled writer with an untouched companion original. Set per take.
    var horizonLiveLUT: (item: CameraLUTItem, intensity: Double)?
    var horizonLiveLUTActive = false
    var liveLUTFrameGrader: LiveLUTFrameGrader?
    /// LIGHTVID1114: the Light effect the next plain Video take draws on its frames; nil for none.
    var liveLightEffect: CameraLightEffect?
    /// REALTIME1116: the HUD state a Video take draws into its frames while recording; nil draws none.
    var liveHUDState: RealtimeMultiCameraPiPState?

    var horizonLockAudioDelegate: HorizonLockAudioSampleBufferDelegate?
    var horizonLockTransformObserver: (@Sendable (HorizonLockTransform) -> Void)?
    var horizonLockFailureObserver: (@Sendable (String) -> Void)?
    var horizonLockReadinessWatch: Task<Void, Never>?
    nonisolated(unsafe) private var audioRouteObserver: NSObjectProtocol?
    var microphoneRouteRefreshGate = MicrophoneRouteRefreshGate()

    var currentVideoInput: AVCaptureDeviceInput?
    var currentAudioInput: AVCaptureDeviceInput?
    var preparedAudioInput: AVCaptureDeviceInput?
    var microphoneReadinessReport = MicrophoneReadinessReport.unavailable
    var currentSettings = ShotGuideCaptureSettings.default
    /// TFIX1026A: whether the caller intends to bake its own colour/effect work
    /// into the captured pixels. Drives the deferred-delivery plan, which is
    /// session-scoped, so a change here forces a reconfiguration. Every entry
    /// point takes it as a parameter instead of exposing it as mutable state.
    var bakesPhotoEffects = false
    var configuredBakesPhotoEffects = false
    var awaitsFirstStillAfterStart = true   // FIRST12MP1204: set by every session start or rebuild
    var photoBakeSyncRequest: UInt64 = 0   // PHOTO48FIRST1126: the newest ahead-of-shutter request
    var ownsHorizonAudioSession = false
    var lastConfiguredSettings: ShotGuideCaptureSettings?
    var requiresGraphReplacement = false
    var didInjectConfigurationFailure = false
    var capability = CaptureCapability.unavailable
    var lifecycle: CaptureLifecycle = .idle
    /// Invalidates stop continuations when a reset or a newer recording takes
    /// ownership while an actor-isolated stop is suspended at an await.
    var recordingLifecycleGeneration: UInt64 = 0
    var activeGraph: CaptureGraphDescriptor?
    var hardwareSupportsLivePhoto = false
    var isConfigured = false
    var videoFrameSink: AVCaptureVideoDataOutputSampleBufferDelegate?
    weak var previewOrientationDriver: CameraSensorDriver?
    var videoFrameQueue: DispatchQueue?
    var videoFrameSinkGeneration: CaptureGeneration?
    var videoFrameSinkRebindRequestedCount: UInt64 = 0
    var videoFrameSinkRebindAppliedCount: UInt64 = 0
    var videoFrameSinkRebindNoOpCount: UInt64 = 0
    /// OUTPUTKEEP1026B: set when the preview stopped needing software frames
    /// while the session was running. The output stays attached (delegate
    /// cleared, so it produces nothing) until the next graph transaction pays
    /// for the removal. See `updateVideoDataDelegate`.
    var pendingVideoDataOutputRemoval = false
    var previewDepthOutputUpdateRequestedCount: UInt64 = 0
    var previewDepthOutputUpdateAppliedCount: UInt64 = 0
    var previewDepthOutputUpdateNoOpCount: UInt64 = 0
    /// SHUTFREE1101: photos in flight, keyed by request id. The shutter is released when the
    /// exposure is done, so the next photo can start while earlier ones are still processing.
    struct PhotoRequest {
        let delegate: PhotoCaptureDelegate
        let continuation: CheckedContinuation<CaptureResult, Error>
        let timeout: Task<Void, Never>
        /// AUDIT1113: the shot is meant to reach Photos (directly, or through the effects job).
        var savesLateDelivery = true
        /// RELFIX1125: the shot's own time and location, so a photo that arrives late is saved with them.
        var lateMetadata: CaptureMetadataSnapshot?
        var codec: CapturePhotoCodec = .heif
    }
    var photoRequests: [Int64: PhotoRequest] = [:]
    /// AUDIT1113 (A4): shots already reported as ended (timeout, graph reset, task cancel) whose camera
    /// callback may still arrive. The delegate is retained so a late photo is delivered, not dropped.
    struct EndedPhotoRequest {
        let delegate: PhotoCaptureDelegate
        let reason: LatePhotoDeliveryPolicy.EndReason
        let savesLateDelivery: Bool
        let lateMetadata: CaptureMetadataSnapshot?
        let codec: CapturePhotoCodec
    }
    var endedPhotoRequests: [Int64: EndedPhotoRequest] = [:]
    private var systemPressureObservation: NSKeyValueObservation?
    /// RELFIX1125: a record only; iOS throttles or interrupts the session itself.
    func observeSystemPressure(of device: AVCaptureDevice) {
        systemPressureObservation = device.observe(\.systemPressureState, options: [.new]) { device, _ in
            let state = device.systemPressureState
            CameraDiagnostics.shared.record("camera_system_pressure_changed", fields: [
                "level": state.level.rawValue, "factors": String(state.factors.rawValue),
                "device_type": device.deviceType.rawValue
            ])
        }
    }
    var photosInFlight: Int { photoRequests.count }
    var focusContinuation: CheckedContinuation<Void, Error>?
    var focusTimeoutTask: Task<Void, Never>?
    var movieDelegate: MovieRecordingDelegate?
    var movieStartContinuation: CheckedContinuation<Void, Error>?
    var movieStartTimeoutTask: Task<Void, Never>?
    var movieContinuation: CheckedContinuation<CaptureResult, Error>?
    var movieStopTimeoutTask: Task<Void, Never>?
    var timeLapseRecorder: TimeLapseRecordingCoordinator?
    var recordingSettings: ShotGuideCaptureSettings?
    var recordingURL: URL?
    /// REVTOP1027 (E3): a take whose stop timed out. AVFoundation may still be finishing the
    /// file, so it is not deleted; its late `didFinish` keeps or saves it.
    var stopTimedOutRecordingURL: URL?
    var recordingMetadataSnapshot: CaptureMetadataSnapshot?
    var captureControls: [AVCaptureControl] = []
    var configuredCaptureFrameRate: Double = 0
    var videoRotationAngle: CGFloat = 90
    var physicalOrientation = CameraPhysicalOrientation.portrait
    var usesHorizonLevelRotation = true
    let portraitLockedPreviewCanvas: Bool
    nonisolated(unsafe) private var photoLibraryActivationObserver: NSObjectProtocol?
    let photoLibraryImporter = CameraPhotoLibraryImporter()
    var sensorRotationOverrides: [MultiCameraRole: Double] = [:]
    var orientationEpoch: UInt64 = 0
    let sensorOrientationRegistry = SensorOrientationRegistry()
    var sensorOrientationSnapshot: SensorUprightSnapshot?
    var sensorRegistrySnapshot: SensorRegistrySnapshot?
    var devicePhotoDimensionsByID: [String: [CameraDevicePhotoDimensions]] = [:]
    /// UIMIN1017A: the resolution list is filtered to standard ratios, so "what does
    /// this device actually advertise" is no longer visible from the menu alone.
    /// Record it once per service so a device run can answer that question exactly.
    var didRecordPhotoResolutionInventory = false
    var sensorRegistryGeneration: UInt64 = 0
    var zoomOperationGeneration: UInt64 = 0
    static let photoCaptureTimeoutNanoseconds: UInt64 = 30_000_000_000
    static let focusTimeoutNanoseconds: UInt64 = 3_000_000_000
    static let serializesFullyProcessedShots =
        CameraGPUResources.shared?.device.supportsFamily(.apple7) == false
    static let movieStartTimeoutNanoseconds: UInt64 = 10_000_000_000
    static let movieStopTimeoutNanoseconds: UInt64 = 30_000_000_000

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
        // STABOPT1214 (REVIEW1117 / W1 S1): ensure background polling tasks are cancelled on deinit.
        sensorStateTask?.cancel()
        horizonLowLightTask?.cancel()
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

    // MARK: Session lifecycle

    // MARK: Photo and video capture

    var airPodsSavedAudioMode: AVCaptureMultichannelAudioMode?
    var airPodsSavedBluetoothHQ: Bool?
    var airPodsVideoOrigin: Double?
    /// AIRPODS1028: false while the AirPods recorder owns the audio of the current take.
    var recordingMovieCarriesCaptureAudio = true
    /// AUDIT1113 (C3): this take's microphone plan (set at start; read by the stop notice).
    var recordingAudioPlan: RecordingAudioPlan?
    var savesSystemEndedTake = false
    /// SYSEND1114 (audit D6): the system ended the take with no stop pending and the movie was kept. The value says
    /// whether it goes to Photos. The screen is told through `systemEndedRecordingObserver`; its stop then gets
    /// `CaptureError.endedBySystem` instead of a failure.
    var systemEndedTakeSavesToPhotos: Bool?
    var systemEndedRecordingObserver: (@Sendable () -> Void)?
    var airPodsCorrectedVideoOrigin: Double?

    // MARK: Camera controls

    // MARK: Private configuration

    // MARK: Night scene (NIGHTAUTO1027)

    /// ACTMODE1024: heat band that removes the Action rung before the hardware
    /// cost turns into a dropped frame.
    var stabilizationThermalBand: VideoStabilizationThermalBand = .nominal

    /// ACTMODE1024: a band change requested during a take is never applied to a
    /// running writer. It waits here and is adopted at the next configure.
    var pendingStabilizationThermalBand: VideoStabilizationThermalBand?

    nonisolated static let portraitCanvasVideoPreviewAngle: Double = 90

    var portraitCanvasRotationDegrees: Double {
        sensorCaptureRotationDegrees(for: Self.portraitCanvasVideoPreviewAngle)
    }

    var sensorRole: MultiCameraRole {
        guard currentSettings.position == .back else { return .front }
        guard let deviceType = currentVideoInput?.device.deviceType else { return .backWide }
        switch deviceType {
        case .builtInUltraWideCamera: return .backUltraWide
        case .builtInTelephotoCamera: return .backTelephoto
        default: return .backWide
        }
    }

    var horizonFrameBaseRotationDegrees: Double {
        // Motion mapping follows the actual delivered pixels, including the
        // unsupported hardware-rotation fallback, never the movie track angle.
        let applied = videoDataOutput.connection(with: .video).map { Double($0.videoRotationAngle) }
            ?? sensorOrientationSnapshot.map { previewRotationAngle(for: $0) }
            ?? Double(videoRotationAngle)
        return portraitCanvasRotationDegrees - applied
    }

    var bluetoothAudioOptionApplications: [TimeInterval] = []
    var ownsBluetoothAudioSession = false

    /// AIRSTABLE1018A: the capture-managed audio session reset its category options at every
    /// recording start and end (back to no Bluetooth), which dropped AirPods to the speaker for a
    /// few seconds each time ("AirPods disconnected after one recording"). While Video records
    /// audio the app now owns the session with fixed Bluetooth-capable options, so capture no
    /// longer touches them. Horizon Lock keeps its own ownership; Photo/other modes hand the
    /// session back to capture.
    var wantsOwnedBluetoothAudioSession: Bool {
        // AIRENH1018A: Enhanced Microphone is included; its external-route handling mixes the
        // connected AirPods once ("External microphone · Voice priority") once they are visible.
        currentSettings.singleCameraMode == .video && currentSettings.includeAudio
            && !currentSettings.horizonLockMode.isEnabled
            && !AirPodsTrackRecorder.shared.isActive && !ownsHorizonAudioSession
            && CameraHardwareDiscovery.authorizationState(for: .audio) == .authorized
    }

    /// MICROUTE1026C: the route this session settled on. Everything that needs to
    /// name the microphone — the waveform widget, the readiness readback, the
    /// direction diagnostic — reads this instead of re-deriving it from
    /// `AVAudioSession`, whose `selectedDataSource` is nil until the route
    /// settles. That re-derivation is what showed "system" one moment and
    /// "rear" the next while a Video session was coming up.
    var appliedMicrophoneRoute: MicrophoneRouteResolution?

    /// Which capture graph the route is being resolved for. Cinematic and the
    /// multi-camera combination have their own enhanced-microphone rules.
    var microphoneSessionKind: MicrophoneSessionKind {
        if currentSettings.mode == .cinematic { return .cinematic }
        if currentSettings.usesMultiCamSession { return .multiCameraCombination }
        return .single
    }

    /// FIX26-1028: the audio data output's layout tag must follow the mic input's multichannel
    /// mode (FOA: Stereo for Cinematic or HOA; anything else: Unknown) before the next commit.
    var currentAudioInputForLayout: AVCaptureDeviceInput?

}

extension CaptureFlashMode {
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

extension StillPhotoCaptureFlashMode {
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
final class CalibrationRAWDelegate: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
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
