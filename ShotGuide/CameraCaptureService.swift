@preconcurrency import AVFoundation
import AudioToolbox
import CameraContracts
import CameraCore
import CameraHardwareKit
import CameraMediaProcessing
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

struct PendingPhotoLibraryMedia: Codable, Sendable {
    enum Kind: String, Codable, Sendable {
        case photo
        case video
    }

    let id: String
    let kind: Kind
    let payloadFilename: String
    let pairedVideoFilename: String?
    let originalFilename: String
    let isDeferredProxy: Bool
    let metadataSnapshot: CaptureMetadataSnapshot?
}

enum PendingPhotoLibraryMediaStore {
    private static let rootPath = "ShotGuide/Photos/Pending"

    static func root() throws -> URL {
        try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent(rootPath, isDirectory: true)
    }

    static func journalURL(in directory: URL) -> URL {
        directory.appendingPathComponent("pending.json")
    }

    static func pendingDirectories() -> [URL] {
        guard let root = try? root() else { return [] }
        return ((try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey]
        )) ?? []).filter { directory in
            (try? directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }.sorted { $0.path < $1.path }
    }

    static func load(_ directory: URL) -> PendingPhotoLibraryMedia? {
        guard let data = try? Data(contentsOf: journalURL(in: directory)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(PendingPhotoLibraryMedia.self, from: data)
    }

    static func write(_ job: PendingPhotoLibraryMedia, to directory: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(job).write(to: journalURL(in: directory), options: .atomic)
    }

    static func photoFileExtension(for data: Data) -> String {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let identifier = CGImageSourceGetType(source),
              let type = UTType(identifier as String) else {
            return "heic"
        }
        if type.conforms(to: .jpeg) { return "jpg" }
        if type.conforms(to: .rawImage) { return "dng" }
        return type.preferredFilenameExtension ?? "heic"
    }

    static func remove(_ directory: URL) {
        try? FileManager.default.removeItem(at: directory)
    }
}

/// Serializes camera-session mutations and capture requests behind an actor.
/// Guide layers are not part of this service and are never written into media.
actor CameraCaptureService {
    // PRVCRS1003: both attach and detach are graph mutations, serialized with
    // configure/start/stop/reset. UI readiness alone cannot protect setSession.
    func updatePreviewBinding(
        _ reference: CameraNativePreviewLayerReference
    ) -> SingleCameraNativePreviewBinding.Outcome {
        let outcome: SingleCameraNativePreviewBinding.Outcome
        if reference.request.session === session
            && (!isConfigured || lifecycle == .configuring || lifecycle == .idle || lifecycle == .failed) {
            outcome = .notReady
        } else {
            outcome = sessionRuntime.applyPreviewBinding(reference.binding, request: reference.request)
        }
        if outcome.isBound, reference.request.session === session {
            configureNativePreviewStabilization()
        }
        CameraDiagnostics.shared.record("single_preview_binding_applied", fields: [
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

    private var photoOutput = AVCapturePhotoOutput()
    /// PHZLOCK91E: roll (radians) captured at photo shutter time when Horizon
    /// Lock is on in a photo mode; the finalized still is rotated by −roll and
    /// cropped to hide the exposed corners. nil = no levelling.
    private var pendingHorizonPhotoRoll: Double?
    private var movieOutput = AVCaptureMovieFileOutput()
    private var videoDataOutput = AVCaptureVideoDataOutput()
    private let actionPreviewOutput = ActionPreviewOutputRuntime()
    private let actionPreviewMultiplexer = CameraVideoDataMultiplexer(diagnosticLabel: "action_preview")
    private let actionPreviewQueue = DispatchQueue(label: "com.taption.shotguide.camera.action-preview", qos: .userInteractive)
    private var actionPreviewRejectedSettings: ShotGuideCaptureSettings?
    private var actionPreviewGraphCommitFailed = false
    private var depthDataOutput = AVCaptureDepthDataOutput()
    private var audioDataOutput = AVCaptureAudioDataOutput()
    private var metadataOutput = AVCaptureMetadataOutput()
    private let cinematicMetadataMonitor: CinematicMetadataMonitor
    private let focusStackMerger = FocusStackMerger()
    private let frameQueue = DispatchQueue(label: "com.taption.shotguide.camera.frames")
    private let depthFrameQueue = DispatchQueue(label: "com.taption.shotguide.camera.depth")
    private let audioWaveformQueue = DispatchQueue(label: "com.taption.shotguide.camera.audio.waveform")
    private let videoDataMultiplexer = CameraVideoDataMultiplexer()
    /// Sampled in `configureOutput` so the multiplexer can report how stale the
    /// frames it forwards are; see `CameraVideoDataMultiplexer.setVideoClock`.
    private var multiplexerVideoClock: CMClock?
    private var audioWaveformMeter: AudioWaveformMeter?
    private var audioWaveformDelegate: AudioWaveformSampleBufferDelegate?
    private var audioWaveformRouteID: String?
    private var enhancedAudioDelegates: [EnhancedMicrophoneAudioDelegate] = []
    private var enhancedAudioOutputs: [AVCaptureAudioDataOutput] = []
    private var enhancedRecorder: EnhancedMicrophoneRecorder?
    private var enhancedMicrophoneObserver: (@Sendable (String) -> Void)?
    private var horizonLockProcessor: HorizonLockFrameProcessor?
    private var horizonExposureBaselines: [String: (format: AVCaptureDevice.Format, duration: CMTime)] = [:]
    private var horizonLowLightTask: Task<Void, Never>?
    private var horizonLowLightRelaxed = false
    private var horizonLockRecorder: HorizonLockMediaSink?
    private var horizonLockAudioDelegate: HorizonLockAudioSampleBufferDelegate?
    private var horizonLockTransformObserver: (@Sendable (HorizonLockTransform) -> Void)?
    private var horizonLockFailureObserver: (@Sendable (String) -> Void)?
    private var horizonLockReadinessWatch: Task<Void, Never>?
    nonisolated(unsafe) private var audioRouteObserver: NSObjectProtocol?

    private var currentVideoInput: AVCaptureDeviceInput?
    private var currentAudioInput: AVCaptureDeviceInput?
    private var preparedAudioInput: AVCaptureDeviceInput?
    private var microphoneReadinessReport = MicrophoneReadinessReport.unavailable
    private var currentSettings = ShotGuideCaptureSettings.default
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
    private var previewDepthOutputUpdateRequestedCount: UInt64 = 0
    private var previewDepthOutputUpdateAppliedCount: UInt64 = 0
    private var previewDepthOutputUpdateNoOpCount: UInt64 = 0
    private var photoDelegate: PhotoCaptureDelegate?
    private var photoContinuation: CheckedContinuation<CaptureResult, Error>?
    private var photoCaptureTimeoutTask: Task<Void, Never>?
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
    private var recordingMetadataSnapshot: CaptureMetadataSnapshot?
    private var captureControls: [AVCaptureControl] = []
    private var configuredCaptureFrameRate: Double = 0
    private var videoRotationAngle: CGFloat = 90
    private var physicalOrientation = CameraPhysicalOrientation.portrait
    private var usesHorizonLevelRotation = true
    private let portraitLockedPreviewCanvas: Bool
    nonisolated(unsafe) private var photoLibraryActivationObserver: NSObjectProtocol?
    private var isRetryingPendingPhotoLibraryMedia = false
    // PHFAST1006: Serialize Photos imports across actor re-entry so foreground
    // saves and activation recovery cannot submit the same durable job twice.
    private var photoLibraryImportInProgress = false
    private var photoLibraryImportWaiters: [CheckedContinuation<Void, Never>] = []
    private var recentPhotoLibraryImports: [String: String] = [:]
    private var recentPhotoLibraryImportOrder: [String] = []
    private var sensorRotationOverrides: [MultiCameraRole: Double] = [:]
    private var orientationEpoch: UInt64 = 0
    private let sensorOrientationRegistry = SensorOrientationRegistry()
    private var sensorOrientationSnapshot: SensorUprightSnapshot?
    private var sensorRegistrySnapshot: SensorRegistrySnapshot?
    private var devicePhotoDimensionsByID: [String: [CameraDevicePhotoDimensions]] = [:]
    private var sensorRegistryGeneration: UInt64 = 0
    private var zoomOperationGeneration: UInt64 = 0
    private static let photoCaptureTimeoutNanoseconds: UInt64 = 30_000_000_000
    private static let focusTimeoutNanoseconds: UInt64 = 3_000_000_000
    private static let movieStartTimeoutNanoseconds: UInt64 = 10_000_000_000
    private static let movieStopTimeoutNanoseconds: UInt64 = 30_000_000_000
    private static let enhancedMicrophoneReadyTimeoutNanoseconds: UInt64 = 2_000_000_000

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
        cinematicMetadataMonitor = CinematicMetadataMonitor(continuation: stream.continuation)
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
        ) { [weak self] _ in
            Task { await self?.refreshMicrophoneDirection() }
        }
    }

    deinit {
        if let audioRouteObserver { NotificationCenter.default.removeObserver(audioRouteObserver) }
        if let photoLibraryActivationObserver {
            NotificationCenter.default.removeObserver(photoLibraryActivationObserver)
        }
        photoCaptureTimeoutTask?.cancel()
        // Nil each continuation right after resuming: a CheckedContinuation
        // resumed twice traps, and reset() already clears them this way.
        photoContinuation?.resume(throwing: CaptureError.cancelled)
        photoContinuation = nil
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
        enhancedRecorder?.cancel()
        enhancedRecorder = nil
        for delegate in enhancedAudioDelegates {
            delegate.setRecorder(nil)
            delegate.setHorizonLockSink(nil)
            delegate.setExternal(false, enabled: false)
        }
        for output in enhancedAudioOutputs {
            output.setSampleBufferDelegate(nil, queue: nil)
        }
        enhancedAudioOutputs.removeAll()
        enhancedAudioDelegates.removeAll()
        audioDataOutput.setSampleBufferDelegate(nil, queue: nil)
        audioWaveformDelegate = nil
        horizonLockAudioDelegate = nil
        movieDelegate = nil
        photoDelegate = nil
        enhancedMicrophoneObserver = nil
        horizonLockTransformObserver = nil
        horizonLockFailureObserver = nil
        videoDataMultiplexer.setHorizonLock(processor: nil, sink: nil, transformObserver: nil)
        videoDataMultiplexer.detachAll()
        videoDataMultiplexer.setSink(nil)
        videoDataMultiplexer.setVideoClock(nil)
        actionPreviewMultiplexer.setSink(nil)
        actionPreviewOutput.output.setSampleBufferDelegate(nil, queue: nil)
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
                                .map(\.rawValue)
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
        result.supportsProRes = (currentSettings.singleCameraMode == .video && currentSettings.enhancedMicrophoneEnabled
            ? videoDataOutput.availableVideoCodecTypes : movieOutput.availableVideoCodecTypes).contains(.proRes422)
        result.supportsAudio = CameraHardwareDiscovery.defaultAudioDevice() != nil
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
        result.supportsAutoMacro = devices.contains { !$0.constituentDevices.isEmpty }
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
            sessionRuntime.startRunning()
        }
        try await checkpoint()
        guard session.isRunning else {
            lifecycle = .failed
            throw CaptureError.cameraUnavailable
        }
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

    /// Rebuilds the active single-camera graph in place. Authorization and
    /// physical-device discovery were already completed by `start`, so normal
    /// mode and lens transitions keep the same session and frame sink alive.
    func reconfigure(
        settings: ShotGuideCaptureSettings,
        videoFrameSink nextVideoFrameSink: AVCaptureVideoDataOutputSampleBufferDelegate? = nil,
        generation: CaptureGeneration? = nil,
        checkpoint: @escaping @Sendable () async throws -> Void = {}
    ) async throws -> CaptureCapability {
        let settings = settings.enforcingAudioPolicy()
        try await checkpoint()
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
            actionPreviewMultiplexer.setSink(nil)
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
        if Self.requiresStoppedHorizonTransition(previous: lastConfiguredSettings, next: settings) {
            sessionRuntime.stopRunning()
            horizonLockProcessor?.stop()
            CameraDiagnostics.shared.record("horizon_graph_reconfiguration_stopped", fields: [
                "running_after_stop": String(session.isRunning),
                "requested_mode": settings.horizonLockMode.rawValue
            ])
        }
        currentSettings = settings
        try configureSession(
            for: settings,
            horizonSupportResolution: horizonSupportResolution
        )
        try await checkpoint()
        if !session.isRunning { sessionRuntime.startRunning() }
        try await checkpoint()
        guard session.isRunning else {
            lifecycle = .failed
            throw CaptureError.cameraUnavailable
        }
        beginHorizonLockReadinessWatch()
        try await checkpoint()
        let discovered = discoverCapabilities()
        try await checkpoint()
        lifecycle = .ready
        return discovered
    }

    func stop() {
        zoomOperationGeneration &+= 1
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
        if movieContinuation != nil {
            CameraDiagnostics.shared.record("recording_stop_cancelled_for_graph_reset")
            completeMovieRecording(.failure(CaptureError.cancelled))
        }
        if photoContinuation != nil {
            CameraDiagnostics.shared.record("photo_capture_cancelled_for_graph_reset")
            completePhotoCapture(.failure(CaptureError.cancelled))
        }
        if focusContinuation != nil {
            CameraDiagnostics.shared.record("focus_lock_cancelled_for_graph_reset")
            completeFocusLock(.failure(CaptureError.cancelled))
        }
        if movieStartContinuation != nil {
            CameraDiagnostics.shared.record("recording_start_cancelled_for_graph_reset")
            completeMovieStart(.failure(CaptureError.cancelled))
        }
        sessionRuntime.stopRunning()
        releaseHorizonAudioSession()
        CoreMotionHorizonLockSource.cancelPrefetch()
        timeLapseRecorder?.cancel()
        timeLapseRecorder = nil
        enhancedRecorder?.cancel()
        enhancedRecorder = nil
        horizonLockRecorder?.cancel()
        horizonLockRecorder = nil
        cancelHorizonLockReadinessWatch()
        horizonLockProcessor?.stop()
        horizonLockProcessor = nil
        horizonLockAudioDelegate = nil
        clearEnhancedAudioRoutes()
        videoFrameSink = nil
        videoFrameQueue = nil
        videoDataMultiplexer.detachAll()
        videoDataMultiplexer.setSink(nil)
        videoDataMultiplexer.setHorizonLock(processor: nil, sink: nil, transformObserver: nil)
        actionPreviewMultiplexer.setSink(nil)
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
        photoDelegate = nil
        photoContinuation = nil
        photoCaptureTimeoutTask?.cancel()
        photoCaptureTimeoutTask = nil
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

    private func refreshedActiveCapability() -> CaptureCapability {
        guard capability != .unavailable else { return capability }
        var result = capability
        let usesDataRecording = currentSettings.mode == .timeLapse
            || (currentSettings.singleCameraMode == .video && (currentSettings.horizonLockMode.isEnabled
                || currentSettings.enhancedMicrophoneEnabled || currentSettings.timeLapseIntervalSeconds > 0))
        let recordingOutput: AVCaptureOutput = usesDataRecording ? videoDataOutput : movieOutput
        let stabilizationConnection = recordingOutput.connection(with: .video)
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
        guard maxAperture > minAperture + 0.01,
              format.supportsExposureModeCustom(
                lensAperture: AVCaptureDevice.autoLensAperture,
                duration: AVCaptureDevice.autoExposureDuration,
                iso: AVCaptureDevice.autoISO
              ) else {
            return .unavailable
        }
        let stops = format.__recommendedLensApertureStops.map { $0.floatValue }.sorted()
        var result = HardwareApertureCapabilityStatus(
            isSupported: true,
            isActive: currentSettings.mode != .cinematic
                && currentSettings.softwareApertureEnabled
                && !device.automaticallyAdjustsLensAperture,
            minimumAperture: minAperture,
            maximumAperture: maxAperture,
            defaultAperture: format.defaultLensAperture,
            requestedAperture: currentSettings.simulatedAperture,
            appliedAperture: device.lensAperture,
            recommendedStops: stops
        )
        result.requestedAperture = result.snapped(currentSettings.simulatedAperture)
        return result
    }

    func advanceVideoFrameSinkGeneration(to generation: CaptureGeneration) {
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
        actionPreviewMultiplexer.setSink(nil)
        updateVideoDataDelegate()
        updatePreviewDepthOutput()
        videoFrameSinkRebindAppliedCount &+= 1
        CameraDiagnostics.shared.record("video_frame_sink_rebind", fields: [
            "outcome": "applied",
            "reason": "generation_advance",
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
        updateVideoDataDelegate()
        if previewDepthOutputNeedsRefresh() {
            updatePreviewDepthOutput()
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
        if requested.enhancedMicrophoneEnabled, formatSelection.selectedFormat == nil {
            return HorizonLockSupportResolution(
                support: .unsupported(mode, reason: "Enhanced Microphone and Horizon Lock do not support this format."),
                videoFormatSelection: formatSelection)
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

    /// Main normally changes `ShotGuideCaptureSettings` and calls
    /// `reconfigure(settings:)`. This convenience keeps preview-only clients
    /// on the same settings-driven path without introducing another model.
    func setHorizonLockMode(_ mode: HorizonLockMode) async throws {
        var settings = currentSettings
        settings.horizonLockMode = mode
        if isConfigured {
            _ = try await reconfigure(settings: settings)
        } else {
            currentSettings = settings
        }
    }

    /// Supplies the already-selected cardinal base rotation and front-camera
    /// mirror state. The service never applies this as a second pixel rotation.
    func setHorizonLockOrientation(baseRotationDegrees: Double, mirrored: Bool) {
        guard horizonLockRecorder == nil else { return }
        horizonLockProcessor?.setOrientation(
            baseRotationDegrees: baseRotationDegrees,
            mirrored: mirrored
        )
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

    func setHorizonLockTransformObserver(
        _ observer: (@Sendable (HorizonLockTransform) -> Void)?
    ) {
        horizonLockTransformObserver = observer
        videoDataMultiplexer.setHorizonTransformObserver(observer)
    }

    func setHorizonLockFailureObserver(
        _ observer: (@Sendable (String) -> Void)?
    ) {
        horizonLockFailureObserver = observer
    }

    func setAudioWaveformMeter(_ meter: AudioWaveformMeter) {
        audioWaveformMeter = meter
        for delegate in enhancedAudioDelegates { delegate.setMeter(meter) }
        configureAudioWaveformDelegate()
    }

    func setEnhancedMicrophoneObserver(_ observer: @escaping @Sendable (String) -> Void) {
        enhancedMicrophoneObserver = observer
    }

    func requestAudioAuthorization() async -> Bool {
        await CameraHardwareDiscovery.requestAuthorization(for: .audio) == .authorized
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

    func currentMicrophoneReadiness() -> MicrophoneReadinessReport {
        microphoneReadinessReport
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

    func currentGraph() -> CaptureGraphDescriptor? {
        activeGraph
    }

    // MARK: Photo and video capture

    func capturePhoto(
        settings: ShotGuideCaptureSettings? = nil,
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        horizonRollRadians: Double? = nil,
        defersPortraitEffects: Bool = false
    ) async throws -> CaptureResult {
        let photoPipelineStarted = ProcessInfo.processInfo.systemUptime
        pendingHorizonPhotoRoll = horizonRollRadians
        let previousSettings = currentSettings
        var requested = settings ?? currentSettings
        guard authorizationState() == .authorized else {
            throw error(for: authorizationState())
        }
        guard !requested.mode.requiresVideoRecording else {
            throw CaptureError.unsupported("사진 모드가 아님")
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
            || previousSettings.autoMacroEnabled != requested.autoMacroEnabled
        if needsConfiguration {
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
                in: try await performPhotoCapture(requested, defersPortraitEffects: defersPortraitEffects),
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
                processed: data,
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
            savedResult = CaptureResult(
                kind: result.kind,
                data: result.data,
                fileURL: result.fileURL,
                pairedVideoURL: result.pairedVideoURL,
                mode: result.mode,
                capturedAt: result.capturedAt,
                metadata: metadata,
                photoPayload: result.photoPayload,
                savedToPhotos: result.savedToPhotos
            )
        } else {
            photoSave = try await savePhotoToLibraryWithIdentifier(
                data,
                pairedVideoURL: result.pairedVideoURL,
                isDeferredProxy: result.metadata["resourceType"] == "photoProxy",
                metadataSnapshot: metadataSnapshot
            )
        }
        savedResult.savedToPhotos = photoSave.saved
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
                savedToPhotos: savedResult.savedToPhotos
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
            savedToPhotos: savedResult.savedToPhotos)
    }

    func capturePhotoWhileRecording(
        saveToPhotos: Bool? = nil,
        metadataSnapshot: CaptureMetadataSnapshot? = nil
    ) async throws -> CaptureResult {
        guard recordingSettings?.mode != .timeLapse else {
            throw CaptureError.unsupported("타임랩스 촬영 중 사진")
        }
        guard movieOutput.isRecording || enhancedRecorder != nil || horizonLockRecorder != nil,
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
        metadataSnapshot: CaptureMetadataSnapshot? = nil
    ) async throws -> [CaptureResult] {
        var requested = settings ?? currentSettings
        guard !requested.mode.requiresVideoRecording else {
            throw CaptureError.unsupported("사진 모드가 아님")
        }
        requested.livePhotoEnabled = false
        requested.timerDuration = 0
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

    func saveRecoveredPhotoOriginal(
        _ result: CaptureResult,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws -> Bool {
        guard let data = result.photoPayload?.imageData ?? result.data else {
            throw CaptureError.saveFailed("복구할 사진 원본이 없습니다.")
        }
        return try await savePhotoToLibrary(
            data,
            pairedVideoURL: result.pairedVideoURL,
            isDeferredProxy: result.metadata["resourceType"] == "photoProxy",
            metadataSnapshot: metadataSnapshot
        )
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
        defersPortraitEffects: Bool = false
    ) async throws -> CaptureResult {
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
            return finalizedPhotoResult(stacked, settings: settings, defersPortraitEffects: defersPortraitEffects)
        }
        let native = try await performNativePhotoCapture(
            settings,
            prioritization: prioritization,
            focusStackPlan: focusPlan
        )
        return finalizedPhotoResult(native, settings: settings, defersPortraitEffects: defersPortraitEffects)
    }

    private func performNativePhotoCapture(
        _ settings: ShotGuideCaptureSettings,
        prioritization: AVCapturePhotoOutput.QualityPrioritization,
        focusStackPlan: FocusStackPlan
    ) async throws -> CaptureResult {
        let nativeCaptureStarted = ProcessInfo.processInfo.systemUptime
        guard photoDelegate == nil else {
            throw CaptureError.captureFailed("사진 촬영이 이미 진행 중입니다.")
        }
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
        let capturedAt = Date()
        let result: CaptureResult = try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                photoContinuation = continuation
                let delegate = PhotoCaptureDelegate(
                    settings: settings,
                    livePhotoURL: livePhotoURL,
                    capturedAt: capturedAt,
                    lensPosition: currentVideoInput?.device.lensPosition,
                    focusStackPlan: focusStackPlan
                ) { [weak self] result in
                    Task { await self?.completePhotoCapture(result) }
                }
                photoDelegate = delegate
                photoCaptureTimeoutTask?.cancel()
                photoCaptureTimeoutTask = Task.detached(priority: .userInitiated) { [weak self] in
                    do {
                        try await Task.sleep(nanoseconds: Self.photoCaptureTimeoutNanoseconds)
                    } catch {
                        return
                    }
                    guard !Task.isCancelled else { return }
                    await self?.photoCaptureTimedOut()
                }
                photoOutput.capturePhoto(with: photoSettings, delegate: delegate)
            }
        }, onCancel: { [weak self] in
            Task { await self?.cancelPhotoCapture() }
        })
        var timedMetadata = result.metadata.merging(shutterReadback) { _, value in value }
        timedMetadata["photoNativeCaptureMilliseconds"] = String(
            (ProcessInfo.processInfo.systemUptime - nativeCaptureStarted) * 1_000
        )
        return CaptureResult(kind: result.kind, data: result.data,
            fileURL: result.fileURL, pairedVideoURL: result.pairedVideoURL,
            mode: result.mode, capturedAt: result.capturedAt,
            metadata: timedMetadata, photoPayload: result.photoPayload,
            savedToPhotos: result.savedToPhotos)
    }

    private func finalizedPhotoResult(
        _ result: CaptureResult,
        settings: ShotGuideCaptureSettings,
        defersPortraitEffects: Bool = false
    ) -> CaptureResult {
        var transformed = horizonLevelledPhotoResult(result, settings: settings)
        transformed = transformedPhotoResult(transformed, settings: settings)
        if !defersPortraitEffects {
            transformed = portraitLightingProcessedResult(transformed, settings: settings)
        }
        if settings.photoCodec == .raw,
           let data = transformed.data,
           let profile = CameraDNGMetadataReader.profile(
                from: data,
                lensIdentifier: currentVideoInput?.device.uniqueID ?? "unknown"
           ) {
            var metadata = transformed.metadata
            metadata["calibrationProfile"] = profile.identifier
            metadata["calibrationSource"] = profile.source
            transformed = CaptureResult(
                kind: transformed.kind,
                data: transformed.data,
                fileURL: transformed.fileURL,
                pairedVideoURL: transformed.pairedVideoURL,
                mode: transformed.mode,
                capturedAt: transformed.capturedAt,
                metadata: metadata,
                photoPayload: transformed.photoPayload,
                savedToPhotos: transformed.savedToPhotos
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
            apertureFNumber: settings.portraitEffects.effectiveApertureFNumber,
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
        metadata["nativeOriginalPreserved"] = "true"
        metadata["portraitLightingEffect"] = rendered.status.effect.rawValue
        metadata["portraitLightingIntensity"] = String(rendered.status.intensity)
        metadata["portraitLightingApplied"] = String(rendered.status.applied)
        metadata["portraitLightingMaskSource"] = rendered.status.maskSource.rawValue
        metadata["portraitLightingFallbackReason"] = rendered.status.fallbackReason?.rawValue ?? "none"
        metadata["portraitLightingUnavailableReason"] = rendered.status.unavailableReason?.rawValue ?? "none"
        metadata["portraitLightingStatus"] = rendered.status.readbackValue
        return CaptureResult(
            kind: result.kind,
            data: rendered.data,
            fileURL: result.fileURL,
            pairedVideoURL: result.pairedVideoURL,
            mode: result.mode,
            capturedAt: result.capturedAt,
            metadata: metadata,
            photoPayload: payload,
            savedToPhotos: result.savedToPhotos
        )
    }

    private func makeFocusStackPlan(settings: ShotGuideCaptureSettings) -> FocusStackPlan {
        guard let device = currentVideoInput?.device else { return .nativeSingleFrame }
        // `autoMacroEnabled` is the user's macro switch, but here it only gates
        // the close-focus heuristic; the hardware macro handoff is applied when
        // the graph is built. It is pinned on whenever the device supports it.
        let nearSubject = settings.autoMacroEnabled
            && (device.deviceType == .builtInUltraWideCamera || device.lensPosition <= 0.38)
        let lowLight = device.iso > (device.activeFormat.maxISO * 0.45)
            || CMTimeGetSeconds(device.exposureDuration) > (1.0 / 30.0)
        return AdaptiveFocusStackPlanner.plan(
            nearSubject: nearSubject,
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
            throw CaptureError.captureFailed("초점 합성 프레임을 촬영할 수 없습니다.")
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
        return CaptureResult(
            kind: result.kind,
            data: result.data,
            fileURL: result.fileURL,
            pairedVideoURL: result.pairedVideoURL,
            mode: result.mode,
            capturedAt: result.capturedAt,
            metadata: metadata,
            photoPayload: result.photoPayload,
            savedToPhotos: result.savedToPhotos
        )
    }

    private func setLockedFocus(
        _ position: Float,
        on device: AVCaptureDevice
    ) async throws {
        guard device.isFocusModeSupported(.locked),
              device.isLockingFocusWithCustomLensPositionSupported else {
            throw CaptureError.unsupported("이 카메라는 사용자 지정 초점 위치 잠금을 지원하지 않습니다.")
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
            .failure(CaptureError.captureFailed("초점 위치 적용 시간이 초과되었습니다."))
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

    private func transformedPhotoResult(
        _ result: CaptureResult,
        settings: ShotGuideCaptureSettings
    ) -> CaptureResult {
        guard settings.aspectRatio != .fourByThree,
              settings.mode == .photo,
              settings.photoCodec != .raw,
              result.metadata["resourceType"] != "photoProxy",
              result.pairedVideoURL == nil,
              let sourceData = result.data,
              let croppedData = centerCroppedPhotoData(sourceData, settings: settings) else {
            return result
        }
        var metadata = result.metadata
        metadata["shotguideAspectRatio"] = settings.aspectRatio.rawValue
        return CaptureResult(
            kind: result.kind,
            data: croppedData,
            fileURL: result.fileURL,
            pairedVideoURL: result.pairedVideoURL,
            mode: result.mode,
            capturedAt: result.capturedAt,
            metadata: metadata,
            photoPayload: result.photoPayload,
            savedToPhotos: result.savedToPhotos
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
        settings: ShotGuideCaptureSettings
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
              abs(roll) > 0.5 * .pi / 180, // ignore sub-0.5° noise
              let sourceData = result.data,
              let levelledData = HorizonLeveling.level(
                sourceData,
                rollRadians: roll,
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
        return CaptureResult(
            kind: result.kind,
            data: levelledData,
            fileURL: result.fileURL,
            pairedVideoURL: result.pairedVideoURL,
            mode: result.mode,
            capturedAt: result.capturedAt,
            metadata: metadata,
            photoPayload: result.photoPayload,
            savedToPhotos: result.savedToPhotos
        )
    }

    private func centerCroppedPhotoData(_ data: Data, settings: ShotGuideCaptureSettings) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let requestedRatio: CGFloat = switch settings.aspectRatio {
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
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
        CGImageDestinationAddImage(destination, cropped, properties)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    private var airPodsSavedAudioMode: AVCaptureMultichannelAudioMode?
    private var airPodsSavedBluetoothHQ: Bool?
    private var airPodsVideoOrigin: Double?
    private var airPodsCorrectedVideoOrigin: Double?
    func recordingCorrectedAudioOffset() -> Double? {
        guard let original = airPodsVideoOrigin, let corrected = airPodsCorrectedVideoOrigin else { return nil }
        return corrected - original
    }

    func recordingAudioHostOrigin() -> Double? { airPodsVideoOrigin }

    func setExternalAudioSessionManaged(_ managed: Bool) {
        if managed {
            releaseHorizonAudioSession()
            airPodsSavedAudioMode = currentAudioInput?.multichannelAudioMode
            airPodsSavedBluetoothHQ = session.configuresApplicationAudioSessionForBluetoothHighQualityRecording
            currentAudioInput?.multichannelAudioMode = .none
            audioDataOutput.spatialAudioChannelLayoutTag = kAudioChannelLayoutTag_Unknown
            session.configuresApplicationAudioSessionForBluetoothHighQualityRecording = false
        } else {
            if let mode = airPodsSavedAudioMode, let input = currentAudioInput,
               input.isMultichannelAudioModeSupported(mode) {
                input.multichannelAudioMode = mode
                audioDataOutput.spatialAudioChannelLayoutTag = mode == .firstOrderAmbisonics
                    ? (currentSettings.mode == .cinematic ? kAudioChannelLayoutTag_Stereo : kAudioChannelLayoutTag_HOA_ACN_SN3D | 4)
                    : kAudioChannelLayoutTag_Unknown
            }
            if let highQuality = airPodsSavedBluetoothHQ {
                session.configuresApplicationAudioSessionForBluetoothHighQualityRecording = highQuality
            }
            airPodsSavedAudioMode = nil
            airPodsSavedBluetoothHQ = nil
        }
        session.usesApplicationAudioSession = true
        session.automaticallyConfiguresApplicationAudioSession = !managed
        if !managed { try? configureHorizonAudioSession(for: currentSettings) }
    }

    private func audioHostSeconds(_ source: Double) -> Double? {
        guard source.isFinite, let clock = session.synchronizationClock else { return nil }
        let time = CMSyncConvertTime(CMTime(seconds: source, preferredTimescale: 1_000_000),
                                     from: clock, to: CMClockGetHostTimeClock())
        return time.isNumeric && time.seconds.isFinite ? time.seconds : nil
    }

    func startRecording(
        settings: ShotGuideCaptureSettings? = nil,
        metadataSnapshot: CaptureMetadataSnapshot? = nil
    ) async throws {
        var requested = settings ?? currentSettings
        airPodsVideoOrigin = nil
        airPodsCorrectedVideoOrigin = nil
        requested.enforceAudioPolicy()
        if requested.mode == .timeLapse {
            requested.videoCodec = .hevc
        }
        guard authorizationState() == .authorized else {
            throw error(for: authorizationState())
        }
        guard !movieOutput.isRecording, timeLapseRecorder == nil,
              enhancedRecorder == nil, horizonLockRecorder == nil else {
            throw CaptureError.alreadyRecording
        }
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
        var movieOutputConfiguredForRecording = false
        if requested.singleCameraMode == .video, requested.effectiveVideoStabilizationChoice == .action {
            let usesDataOutput = requested.enhancedMicrophoneEnabled || requested.timeLapseIntervalSeconds > 0
            let output: AVCaptureOutput = usesDataOutput ? videoDataOutput : movieOutput
            if !usesDataOutput {
                // The ordinary movie connection does not receive its requested
                // stabilization preference during preview graph setup. Apply
                // it against the final recording format before checking its
                // preferred-mode readback; otherwise Action is rejected while
                // the movie connection still reports the default `.off`.
                configureMovieOutput(for: requested)
                movieOutputConfiguredForRecording = true
            }
            let actionDevice = currentVideoInput?.device
            let actionConnection = output.connection(with: .video)
            let actionFormatSupportsMode = actionDevice?.activeFormat
                .isVideoStabilizationModeSupported(.cinematicExtendedEnhanced) == true
            let actionConnectionSupportsStabilization = actionConnection?.isVideoStabilizationSupported == true
            let actionPreferredMode = actionConnection?.preferredVideoStabilizationMode.rawValue
            if actionFormatSupportsMode, actionConnectionSupportsStabilization,
               actionPreferredMode == AVCaptureVideoStabilizationMode.cinematicExtendedEnhanced.rawValue,
               let actionConnection {
                let actionSession = session
                let deadline = ProcessInfo.processInfo.systemUptime + 1
                while actionConnection.activeVideoStabilizationMode != .cinematicExtendedEnhanced,
                      ProcessInfo.processInfo.systemUptime < deadline {
                    try await Task.sleep(for: .milliseconds(50))
                    guard session === actionSession, session.isRunning,
                          output.connection(with: .video) === actionConnection else {
                        throw CaptureError.notConfigured
                    }
                }
            }
            guard actionDevice != nil,
                  actionFormatSupportsMode,
                  actionConnectionSupportsStabilization,
                  actionPreferredMode == AVCaptureVideoStabilizationMode.cinematicExtendedEnhanced.rawValue,
                  actionConnection?.activeVideoStabilizationMode == .cinematicExtendedEnhanced else {
                let dimensions = actionDevice.map {
                    CMVideoFormatDescriptionGetDimensions($0.activeFormat.formatDescription)
                }
                CameraDiagnostics.shared.record("action_stabilization_output_rejected", fields: [
                    "output": usesDataOutput ? "videoDataOutput" : "movieOutput",
                    "format_supports_mode5": String(actionFormatSupportsMode),
                    "connection_supports_stabilization": String(actionConnectionSupportsStabilization),
                    "preferred_mode": actionPreferredMode.map { String($0) } ?? "unavailable",
                    "active_mode": actionConnection.map {
                        String($0.activeVideoStabilizationMode.rawValue)
                    } ?? "unavailable",
                    "format": dimensions.map { "\($0.width)x\($0.height)" } ?? "unavailable",
                    "fps": actionDevice.map { String(1 / $0.activeVideoMinFrameDuration.seconds) } ?? "unavailable"
                ])
                throw CaptureError.unsupported("Action stabilization is unavailable for this active sensor, format and recording output.")
            }
        }
        if requested.singleCameraMode == .video && requested.enhancedMicrophoneEnabled
            && requested.timeLapseIntervalSeconds == 0 {
            try await waitForEnhancedMicrophoneReadiness()
        }
        let metadataSnapshot = enrichedMetadataSnapshot(
            metadataSnapshot,
            settings: requested
        )
        recordingMetadataSnapshot = metadataSnapshot

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShotGuide-\(UUID().uuidString).mov")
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
                mirrored: requested.position == .front && requested.mirrorFrontCamera,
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
                timeLapseRecorder = recorder
                videoDataMultiplexer.attach(recorder)
                updateVideoDataDelegate()
                recordingLifecycleGeneration &+= 1
                recordingSettings = requested
                recordingURL = url
                lifecycle = .recording
                return
            }
            guard videoDataOutput.availableVideoCodecTypes.isEmpty
                    || videoDataOutput.availableVideoCodecTypes.contains(requested.videoCodec.avCodec),
                  let recommendedVideoSettings = videoDataOutput.recommendedVideoSettings(
                    forVideoCodecType: requested.videoCodec.avCodec,
                    assetWriterOutputFileType: .mov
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
            if requested.singleCameraMode == .video && requested.enhancedMicrophoneEnabled {
                guard !enhancedAudioDelegates.isEmpty else {
                    throw CaptureError.configurationFailed("Enhanced microphone input")
                }
                let enhanced = try HorizonLockEnhancedRecorder(
                    outputURL: renderedURL,
                    videoSettings: videoSettings,
                    metadata: metadataSnapshot.quickTimeMetadataItems,
                    trackTransform: CGAffineTransform(
                        rotationAngle: effectiveCaptureRotationAngle() * .pi / 180
                    )
                )
                recorder = enhanced
                horizonLockRecorder = enhanced
                for delegate in enhancedAudioDelegates {
                    delegate.setRecorder(nil)
                    delegate.setHorizonLockSink(enhanced)
                }
            } else {
                let direct = try HorizonLockRecorder(
                    outputURL: renderedURL,
                    videoSettings: videoSettings,
                    metadata: metadataSnapshot.quickTimeMetadataItems,
                    includeAudio: requested.includeAudio,
                    trackTransform: CGAffineTransform(
                        rotationAngle: effectiveCaptureRotationAngle() * .pi / 180
                    ),
                    finalDisplayAspectRatio: finalAspectCrop,
                    forceLandscape: forceLandscapeAspect
                )
                recorder = direct
                horizonLockRecorder = direct
                if requested.mode == .cinematic {
                    // Native capture is not recording until its didStart callback.
                    // Keep preparation frames out of the corrected take.
                    direct.setPaused(true)
                }
                configureAudioWaveformDelegate()
            }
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
        if requested.singleCameraMode == .video && requested.enhancedMicrophoneEnabled
            && requested.timeLapseIntervalSeconds == 0 {
            guard !enhancedAudioDelegates.isEmpty else {
                throw CaptureError.configurationFailed("Enhanced microphone input")
            }
            try prepareTimeLapseVideoDataOutput()
            let requestedCodec = requested.videoCodec.avCodec
            let availableCodecs = videoDataOutput.availableVideoCodecTypes
            let requestedCodecAdvertised = availableCodecs.contains(requestedCodec)
            let recommendedVideoSettings = requestedCodecAdvertised
                ? videoDataOutput.recommendedVideoSettings(
                    forVideoCodecType: requestedCodec,
                    assetWriterOutputFileType: .mov
                )
                : nil
            let activeFormat = currentVideoInput?.device.activeFormat
            let activeDimensions = activeFormat.map {
                CMVideoFormatDescriptionGetDimensions($0.formatDescription)
            }
            CameraDiagnostics.shared.record("enhanced_microphone_video_codec_probe", fields: [
                "requested_codec": requested.videoCodec.rawValue,
                "avfoundation_codec": requestedCodec.rawValue,
                "available_codecs": availableCodecs.map(\.rawValue).sorted().joined(separator: ","),
                "requested_codec_advertised": String(requestedCodecAdvertised),
                "recommended_settings_queried": String(requestedCodecAdvertised),
                "recommended_settings_returned": String(recommendedVideoSettings != nil),
                "active_format_dimensions": activeDimensions.map {
                    "\($0.width)x\($0.height)"
                } ?? "unavailable",
                "active_format_subtype": activeFormat.map {
                    String(CMFormatDescriptionGetMediaSubType($0.formatDescription))
                } ?? "unavailable",
                "video_data_output_attached": String(
                    session.outputs.contains { $0 === videoDataOutput }
                ),
                "video_data_output_connection": String(
                    videoDataOutput.connection(with: .video) != nil
                ),
                "video_data_output_connection_count": String(videoDataOutput.connections.count),
                "session_type": session is AVCaptureMultiCamSession ? "multi_cam" : "standard",
                "session_input_count": String(session.inputs.count),
                "session_output_count": String(session.outputs.count)
            ])
            let writerSettings: [String: Any]
            if let recommendedVideoSettings {
                writerSettings = recommendedVideoSettings
            } else if availableCodecs.isEmpty, session is AVCaptureMultiCamSession,
                      !requested.hdrEnabled, requestedCodec == .hevc || requestedCodec == .h264,
                      let activeDimensions, activeDimensions.width > 0, activeDimensions.height > 0 {
                // MultiCam can deliver raw frames without advertising encoder
                // recommendations. The asset writer validates this exact format.
                writerSettings = [AVVideoCodecKey: requestedCodec,
                    AVVideoWidthKey: Int(activeDimensions.width),
                    AVVideoHeightKey: Int(activeDimensions.height)]
                CameraDiagnostics.shared.record("enhanced_microphone_writer_settings_fallback", fields: [
                    "reason": "multicam_codec_list_unavailable",
                    "codec": requestedCodec.rawValue,
                    "width": String(activeDimensions.width),
                    "height": String(activeDimensions.height)
                ])
            } else {
                throw CaptureError.unsupported("Enhanced microphone video codec")
            }
            let videoSettings = qualityAdjustedVideoSettings(
                writerSettings, codec: requested.videoCodec, settings: requested
            )
            let recorder = try EnhancedMicrophoneRecorder(
                outputURL: url, videoSettings: videoSettings,
                metadata: metadataSnapshot.quickTimeMetadataItems,
                transform: CGAffineTransform(rotationAngle: effectiveCaptureRotationAngle() * .pi / 180),
                // Video timestamps arrive in the session's synchronization clock
                // while the audio tap uses the host clock. Hand the video clock
                // over so the recorder can put both tracks on one timeline
                // instead of letting their lengths drift apart.
                videoClock: session.synchronizationClock
            )
            enhancedRecorder = recorder
            for delegate in enhancedAudioDelegates { delegate.setRecorder(recorder) }
            videoDataMultiplexer.setEnhancedRecorder(recorder)
            recordingLifecycleGeneration &+= 1
            recordingSettings = requested
            recordingURL = url
            lifecycle = .recording
            return
        }
        if requested.mode == .timeLapse
            || (requested.singleCameraMode == .video && requested.timeLapseIntervalSeconds > 0) {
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
            timeLapseRecorder = recorder
            videoDataMultiplexer.attach(recorder)
            updateVideoDataDelegate()
            recordingLifecycleGeneration &+= 1
            recordingSettings = requested
            recordingURL = url
            lifecycle = .recording
            return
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
        if !movieOutputConfiguredForRecording {
            configureMovieOutput(for: requested)
        }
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
                    movieOutput.startRecording(to: url, recordingDelegate: delegate)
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
            let videoCallbackQueue = videoFrameQueue ?? frameQueue
            videoDataMultiplexer.setHorizonLock(
                processor: nil,
                sink: nil,
                transformObserver: nil
            )
            for delegate in enhancedAudioDelegates {
                delegate.setHorizonLockSink(nil)
                delegate.setRecorder(nil)
            }
            horizonLockAudioDelegate?.setSink(nil)
            // A callback can hold a snapshot of the old processor/sink even
            // after the multiplexer has been detached. Drain both serial
            // AVFoundation callback queues before stopping the processor or
            // finishing its writer, so every already-dispatched sample reaches
            // the recorder.
            await drainCaptureCallbackQueue(videoCallbackQueue)
            await drainCaptureCallbackQueue(audioWaveformQueue)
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
                airPodsVideoOrigin = (recorder as? HorizonLockRecorder)?.readback.videoTimelineOriginSeconds.flatMap(audioHostSeconds)
                let url = recorder.didApplyFinalAspectCrop
                    ? rawURL
                    : try await Self.applyVideoAspectCropIfNeeded(
                        at: rawURL,
                        aspect: settings.aspectRatio,
                        forceLandscape: settings.singleCameraMode == .video && settings.forcesLandscapeVideoOutput
                    )
                guard recordingLifecycleGeneration == recorderGeneration else { throw CaptureError.cancelled }
                var metadata = try await Self.validateRecordingTrackReadback(
                    at: url,
                    expectsAudio: settings.includeAudio
                )
                guard recordingLifecycleGeneration == recorderGeneration else { throw CaptureError.cancelled }
                metadata["horizonLockMode"] = settings.horizonLockMode.rawValue
                metadata["horizonLockPerFrame"] = "true"
                var result = CaptureResult(
                    kind: .video,
                    fileURL: url,
                    mode: .video,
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
        if let recorder = enhancedRecorder, let settings = recordingSettings {
            let snapshot = recordingMetadataSnapshot
            lifecycle = .processing
            // Drain before detaching: the capture pipeline still holds ~0.8 s of
            // footage that was captured before the stop request, and it can only
            // reach the recorder while the recorder is still attached.
            await recorder.drainToPresent()
            videoDataMultiplexer.setEnhancedRecorder(nil)
            for delegate in enhancedAudioDelegates { delegate.setRecorder(nil) }
            enhancedRecorder = nil
            recordingSettings = nil
            recordingURL = nil
            recordingMetadataSnapshot = nil
            defer { restoreIdlePreviewConfiguration(for: settings) }
            do {
                let rawURL = try await recorder.finish()
                airPodsVideoOrigin = recorder.audioVideoHostOrigin
                let url = try await Self.applyVideoAspectCropIfNeeded(at: rawURL, aspect: settings.aspectRatio, forceLandscape: settings.singleCameraMode == .video && settings.forcesLandscapeVideoOutput)
                var metadata = try await Self.validateRecordingTrackReadback(at: url, expectsAudio: true)
                metadata["enhancedMicrophone"] = "realtime_voice_priority"
                metadata["audioRouteCount"] = String(enhancedAudioDelegates.count)
                var result = CaptureResult(
                    kind: .video, fileURL: url, mode: .video,
                    capturedAt: snapshot?.capturedAt ?? Date(), metadata: metadata
                )
                if settings.saveToPhotos {
                    result.savedToPhotos = try await saveVideoToLibrary(url, metadataSnapshot: snapshot)
                }
                lifecycle = .ready
                return result
            } catch {
                lifecycle = .failed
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
            do {
                let summary = try await recorder.finish()
                let croppedURL = try await Self.applyVideoAspectCropIfNeeded(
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
                switch error {
                case .notRecording:
                    throw CaptureError.notRecording
                case .noFrames:
                    throw CaptureError.captureFailed("타임랩스에 기록할 유효한 프레임이 없습니다.")
                case .captureFailed(let message):
                    throw CaptureError.captureFailed(message)
                }
            } catch {
                lifecycle = .failed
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
            if recordingLifecycleGeneration == stopGeneration {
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
            if let pendingURL { Self.removeFailedRecording(at: pendingURL, stage: "writer") }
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
                result = CaptureResult(
                    kind: result.kind,
                    data: result.data,
                    fileURL: result.fileURL,
                    pairedVideoURL: result.pairedVideoURL,
                    mode: result.mode,
                    capturedAt: result.capturedAt,
                    metadata: metadata,
                    photoPayload: result.photoPayload,
                    savedToPhotos: result.savedToPhotos
                )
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
                    restoreIdlePreviewConfiguration(for: stoppedSettings)
                }
                Self.removeFailedRecording(at: url, stage: "readback")
                lifecycle = .failed
                throw error
            }
        }
        do {
            // SOAK301005: shared-sensor Dual Aspect crops each role from this
            // source in its durable processing plan. A generic aspect crop
            // here would discard source pixels and block staging on an extra
            // full-length export before either role can be produced.
            if let url = result.fileURL, result.mode != .cinematic, result.mode != .dualAspect {
                let cropped = try await Self.applyVideoAspectCropIfNeeded(
                    at: url,
                    aspect: stoppedSettings.aspectRatio,
                    forceLandscape: stoppedSettings.mode == .video && stoppedSettings.forcesLandscapeVideoOutput
                )
                if cropped != url {
                    result = CaptureResult(
                        kind: result.kind,
                        data: result.data,
                        fileURL: cropped,
                        pairedVideoURL: result.pairedVideoURL,
                        mode: result.mode,
                        capturedAt: result.capturedAt,
                        metadata: result.metadata,
                        photoPayload: result.photoPayload,
                        savedToPhotos: result.savedToPhotos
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
                    result = CaptureResult(kind: result.kind, fileURL: result.fileURL,
                        pairedVideoURL: derivative, mode: result.mode, capturedAt: result.capturedAt,
                        metadata: fields, savedToPhotos: result.savedToPhotos)
                }
            }
            if shouldSave, let url = result.fileURL {
                let originalSaved = try await saveVideoToLibrary(url, metadataSnapshot: metadataSnapshot)
                guard recordingLifecycleGeneration == stopGeneration else { throw CaptureError.cancelled }
                if result.mode == .cinematic, let derivative = result.pairedVideoURL {
                    let derivativeSaved = try await saveVideoToLibrary(derivative, metadataSnapshot: metadataSnapshot)
                    guard recordingLifecycleGeneration == stopGeneration else { throw CaptureError.cancelled }
                    result.savedToPhotos = originalSaved && derivativeSaved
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
    private static func aspectCropRatio(for aspect: CameraAspectRatio) -> CGFloat? {
        switch aspect {
        case .fourByThree: return 4.0 / 3.0
        case .oneByOne: return 1.0
        case .sixteenByNine, .nineBySixteen: return nil // native/ default — no crop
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
            if forceLandscape { throw CaptureError.captureFailed("가로 구도 저장에 실패했습니다. 원본 파일은 유지됩니다.") }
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

        let composition = AVMutableVideoComposition()
        composition.renderSize = renderSize
        composition.sourceTrackIDForFrameTiming = track.trackID
        let frameRate = (try? await track.load(.nominalFrameRate)) ?? 30
        composition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(1, frameRate.rounded())))

        let instruction = AVMutableVideoCompositionInstruction()
        let duration = (try? await asset.load(.duration)) ?? .positiveInfinity
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        // A pure 90/180-degree track rotation puts pixels at negative origins.
        // Normalize the transformed bounds before centering the crop; otherwise
        // export can succeed while sampling entirely outside the image.
        let tx = -displayedBounds.minX - cropRect.minX
        let ty = -displayedBounds.minY - cropRect.minY
        let transform = preferredTransform.concatenating(
            CGAffineTransform(translationX: tx, y: ty)
        )
        layer.setTransform(transform, at: .zero)
        instruction.layerInstructions = [layer]
        composition.instructions = [instruction]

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
        export.outputURL = outURL
        export.outputFileType = .mov

        await export.export()
        guard export.status == .completed,
              FileManager.default.fileExists(atPath: outURL.path) else {
            CameraDiagnostics.shared.record("video_aspect_crop_failed", fields: [
                "aspect": aspect.rawValue,
                "status": String(export.status.rawValue),
                "error": export.error?.localizedDescription ?? "none"
            ])
            try? FileManager.default.removeItem(at: outURL)
            return try originalOrFailure()
        }
        // Replace the original with the cropped file, keeping the original name.
        try? FileManager.default.removeItem(at: url)
        do {
            try FileManager.default.moveItem(at: outURL, to: url)
        } catch {
            return outURL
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
            let readback = try await MediaTrackReadback.validateMovie(
                at: url,
                expectsAudio: expectsAudio,
                label: "녹화"
            )
            let asset = AVURLAsset(url: url)
            guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                throw CaptureError.captureFailed("녹화 영상 트랙이 없습니다.")
            }
            async let naturalSize = track.load(.naturalSize)
            async let nominalFrameRate = track.load(.nominalFrameRate)
            async let preferredTransform = track.load(.preferredTransform)
            let trackValues = try await (naturalSize, nominalFrameRate, preferredTransform)
            let geometry = try MediaTrackGeometryValidator.validate(
                naturalSize: trackValues.0,
                preferredTransform: trackValues.2
            )
            let measuredDuration = max(
                readback.video.maximumEndSeconds - readback.video.minimumPresentationSeconds,
                0
            )
            let measuredFrameRate = measuredDuration > 0
                ? Double(readback.video.sampleCount) / measuredDuration
                : 0
            try await validateVideoFrameDecode(at: url)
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
                "recordingNominalFrameRate": String(Double(trackValues.1)),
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
            CameraDiagnostics.shared.record("recording_track_readback", fields: [
                "file_extension": url.pathExtension.lowercased(),
                "duration_seconds": String(readback.durationSeconds),
                "nominal_frame_rate": String(Double(trackValues.1)),
                "measured_frame_rate": String(format: "%.3f", measuredFrameRate),
                "video_sample_count": String(readback.video.sampleCount),
                "audio_sample_count": String(readback.audioSampleCount),
                "audio_track_count": String(readback.audio.count),
                "encoded_width": String(geometry.encodedWidth),
                "encoded_height": String(geometry.encodedHeight),
                "presentation_width": String(geometry.presentationWidth),
                "presentation_height": String(geometry.presentationHeight),
                "track_rotation_degrees": String(format: "%.3f", geometry.rotationDegrees),
                "video_start_seconds": String(format: "%.6f", videoStart),
                "video_last_pts_seconds": String(
                    format: "%.6f",
                    readback.video.lastPresentationSeconds
                ),
                "video_end_seconds": String(format: "%.6f", readback.video.maximumEndSeconds),
                "video_max_pts_regression_ms": String(
                    format: "%.3f",
                    readback.video.maximumRegressionSeconds * 1_000
                ),
                "audio_start_seconds": audioStart.map { String(format: "%.6f", $0) } ?? "none",
                "audio_end_seconds": readback.lastAudioEndSeconds.map {
                    String(format: "%.6f", $0)
                } ?? "none",
                "audio_video_start_skew_ms": audioStart.map {
                    String(format: "%.3f", abs($0 - videoStart) * 1_000)
                } ?? "none",
                "video_decode": "true"
            ])
            return metadata
        } catch {
            CameraMediaReadbackAdapter.recordSkewFailure(error)
            CameraDiagnostics.shared.record(
                error: error,
                event: "recording_track_readback_failed",
                fields: ["file_extension": url.pathExtension.lowercased()]
            )
            throw CameraMediaReadbackAdapter.captureError(error)
        }
    }

    private static func validateVideoFrameDecode(at url: URL) async throws {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw CaptureError.captureFailed("녹화 영상 트랙을 디코드할 수 없습니다.")
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]
        )
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw CaptureError.captureFailed("녹화 영상 디코더를 구성할 수 없습니다.")
        }
        reader.add(output)
        guard reader.startReading(),
              let sample = output.copyNextSampleBuffer(),
              CMSampleBufferGetNumSamples(sample) > 0,
              CMSampleBufferGetImageBuffer(sample) != nil else {
            throw reader.error ?? CaptureError.captureFailed("녹화 첫 영상 frame 디코드에 실패했습니다.")
        }
        reader.cancelReading()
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
            throw CaptureError.captureFailed("동영상 속도 변환을 시작할 수 없습니다.")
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
        return CaptureResult(
            kind: result.kind,
            data: result.data,
            fileURL: result.fileURL,
            pairedVideoURL: result.pairedVideoURL,
            mode: result.mode,
            capturedAt: result.capturedAt,
            metadata: metadata,
            photoPayload: result.photoPayload,
            savedToPhotos: result.savedToPhotos
        )
    }

    func pauseRecording() throws {
        if let horizonLockRecorder {
            horizonLockRecorder.setPaused(true)
            if recordingSettings?.mode == .cinematic, movieOutput.isRecording { movieOutput.pauseRecording() }
            lifecycle = .paused
            return
        }
        if let enhancedRecorder {
            enhancedRecorder.setPaused(true)
            lifecycle = .paused
            return
        }
        guard recordingSettings?.mode != .timeLapse else {
            throw CaptureError.unsupported("타임랩스 일시정지")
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
        if let enhancedRecorder {
            enhancedRecorder.setPaused(false)
            lifecycle = .recording
            return
        }
        guard recordingSettings?.mode != .timeLapse else {
            throw CaptureError.unsupported("타임랩스 일시정지")
        }
        guard movieOutput.isRecording else { throw CaptureError.notRecording }
        guard movieOutput.isRecordingPaused else { return }
        movieOutput.resumeRecording()
        lifecycle = .recording
    }

    // MARK: Camera controls

    func selectCamera(position: CameraLensPosition) throws {
        var settings = currentSettings
        settings.position = position
        settings.lensID = nil
        currentSettings = settings
        try configureSession(for: settings)
    }

    func selectLens(id: String) throws {
        guard let lens = capability.lenses.first(where: { $0.id == id }) else {
            throw CaptureError.unsupported("렌즈 \(id)")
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
        configureNearFocus(
            for: device,
            enabled: currentSettings.autoMacroEnabled,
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
           currentSettings.autoMacroEnabled,
           device.isVirtualDevice {
            try device.lockForConfiguration()
            configureNearFocus(
                for: device,
                enabled: true,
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
            throw CaptureError.unsupported("노출 위치")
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
        guard bias.isFinite else { throw CaptureError.unsupported("노출 보정 값") }
        guard device.isExposureModeSupported(.continuousAutoExposure)
            || device.isExposureModeSupported(.autoExpose)
            || device.isExposureModeSupported(.locked) else {
            throw CaptureError.unsupported("노출 보정")
        }
        let minimum = device.minExposureTargetBias
        let maximum = device.maxExposureTargetBias
        guard minimum.isFinite, maximum.isFinite, minimum <= maximum else {
            throw CaptureError.unsupported("노출 보정 범위")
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
                throw CaptureError.unsupported("AE/AF 잠금")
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
            throw CaptureError.unsupported("시네마틱 조리개")
        }
        guard currentSettings.mode == .cinematic,
              let input = currentVideoInput,
              input.isCinematicVideoCaptureEnabled,
              let device = currentVideoInput?.device,
              device.activeFormat.isCinematicVideoCaptureSupported else {
            throw CaptureError.unsupported("시네마틱 조리개")
        }
        let minimum = device.activeFormat.minSimulatedAperture
        let maximum = device.activeFormat.maxSimulatedAperture
        guard minimum.isFinite, maximum.isFinite, minimum <= maximum else {
            throw CaptureError.unsupported("시네마틱 조리개 범위")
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
            throw CaptureError.unsupported("시네마틱 초점")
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
            throw CaptureError.unsupported("시네마틱 피사체 추적")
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
              enhancedRecorder == nil, horizonLockRecorder == nil else { return }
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
            mirrored: currentSettings.position == .front && currentSettings.mirrorFrontCamera,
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

    func setFlashMode(_ mode: CaptureFlashMode) {
        currentSettings.flashMode = mode
    }

    func setTorchLevel(_ level: Float) throws {
        guard let device = currentVideoInput?.device, device.hasTorch else {
            throw CaptureError.unsupported("토치")
        }
        let clamped = min(max(level, 0), 1)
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
        let wasRunning = session.isRunning
        let previousSettings = lastConfiguredSettings
        let wasMultiCam = session is AVCaptureMultiCamSession
        var horizonSupportResolution = preflightedHorizonSupportResolution
            ?? resolveHorizonLockSupport(for: settings, resolvedDevice: nil)
        let horizonSupport = horizonSupportResolution.support
        guard horizonSupport.isSupported else {
            throw CaptureError.unsupported(horizonSupport.reason ?? "Horizon Lock")
        }
        let enhanced = settings.singleCameraMode == .video && settings.enhancedMicrophoneEnabled
        if enhanced, horizonSupportResolution.videoFormatSelection == nil {
            let resolvedDevice = horizonSupportResolution.resolvedDevice ?? resolveDevice(for: settings)
            if let resolvedDevice {
                horizonSupportResolution = HorizonLockSupportResolution(
                    support: horizonSupportResolution.support,
                    resolvedDevice: resolvedDevice,
                    videoFormatSelection: preferredVideoFormatSelection(
                        for: resolvedDevice.device,
                        settings: settings
                    )
                )
            }
        }
        let format = enhanced ? horizonSupportResolution.videoFormatSelection?.selectedFormat : nil
        let wantsDirectional = enhanced && AVCaptureMultiCamSession.isMultiCamSupported
            && format?.isMultiCamSupported == true
        replaceSessionIfNeeded(multiCam: wantsDirectional)
        do {
            try configureSessionGraphPreservingRecording(
                for: settings,
                preparesRecording: preparesRecording,
                horizonSupportResolution: horizonSupportResolution
            )
            if let multiCam = session as? AVCaptureMultiCamSession, multiCam.hardwareCost > 1 {
                throw CaptureError.unsupported("Enhanced audio hardware budget")
            }
        } catch {
            let configurationError = error
            do {
                guard session is AVCaptureMultiCamSession else { throw configurationError }
                CameraDiagnostics.shared.record(error: error, event: "enhanced_audio_single_input_fallback")
                replaceSessionIfNeeded(multiCam: false)
                try configureSessionGraph(
                    for: settings,
                    preparesRecording: preparesRecording,
                    horizonSupportResolution: horizonSupportResolution
                )
            } catch {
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
        }
        lastConfiguredSettings = settings
        if wasRunning && !session.isRunning { sessionRuntime.startRunning() }
        refreshMicrophoneDirection()
    }

    // ACTLAT1006: an optional preview must not trigger the Enhanced-audio
    // single-input fallback. Retire an invalid graph and retry the same capture
    // settings and session family once with only that preview branch excluded.
    private func configureSessionGraphPreservingRecording(
        for settings: ShotGuideCaptureSettings, preparesRecording: Bool,
        horizonSupportResolution: HorizonLockSupportResolution
    ) throws {
        do {
            try configureSessionGraph(for: settings, preparesRecording: preparesRecording,
                horizonSupportResolution: horizonSupportResolution)
        } catch {
            guard actionPreviewGraphCommitFailed else { throw error }
            try rebuildWithoutActionPreview(for: settings, preparesRecording: preparesRecording,
                horizonSupportResolution: horizonSupportResolution, error: error)
        }
    }

    private func rebuildWithoutActionPreview(
        for settings: ShotGuideCaptureSettings, preparesRecording: Bool = false,
        horizonSupportResolution: HorizonLockSupportResolution? = nil, error: Error
    ) throws {
        let sink = videoFrameSink
        let queue = videoFrameQueue
        let generation = videoFrameSinkGeneration
        actionPreviewRejectedSettings = settings
        reset()
        requiresGraphReplacement = false
        currentSettings = settings
        videoFrameSink = sink
        videoFrameQueue = queue
        videoFrameSinkGeneration = generation
        videoDataMultiplexer.setSink(sink, generation: generation)
        CameraDiagnostics.shared.record(error: error, event: "action_preview_optional_graph_rejected")
        try configureSessionGraph(for: settings, preparesRecording: preparesRecording,
            horizonSupportResolution: horizonSupportResolution)
        lastConfiguredSettings = settings
    }

    // CRASH1001A: outputs carry Fig session identity. Never attach an output
    // from a retired graph to a fresh session while its detach notification drains.
    private func renewSessionOutputs() {
        metadataOutput.setMetadataObjectsDelegate(nil, queue: nil)
        photoOutput = AVCapturePhotoOutput()
        movieOutput = AVCaptureMovieFileOutput()
        videoDataOutput = AVCaptureVideoDataOutput()
        actionPreviewOutput.reset()
        actionPreviewMultiplexer.setSink(nil)
        actionPreviewMultiplexer.detachAll()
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
        if oldSession.isRunning { sessionRuntime.stopRunning() }
        horizonLockProcessor?.stop()
        horizonLockProcessor = nil
        videoDataMultiplexer.setHorizonLock(processor: nil, sink: horizonLockRecorder, transformObserver: nil)
        videoDataOutput.setSampleBufferDelegate(nil, queue: nil)
        audioDataOutput.setSampleBufferDelegate(nil, queue: nil)
        clearEnhancedAudioRoutes()
        actionPreviewMultiplexer.setSink(nil)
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
        actionPreviewGraphCommitFailed = false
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
        guard let resolvedDevice else {
            throw CaptureError.cameraUnavailable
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

        let horizonSupportResolution = preflightedHorizonSupportResolution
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
        let graph = CaptureGraphDescriptor.forSettings(settings)
        let enhanced = settings.singleCameraMode == .video && settings.enhancedMicrophoneEnabled
        let horizon = settings.singleCameraMode == .video && settings.horizonLockMode.isEnabled
        let hasVideoDataConsumer = videoFrameSink != nil || timeLapseRecorder != nil || enhanced || horizon
        lifecycle = .configuring

        session.beginConfiguration()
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
        clearEnhancedAudioRoutes()
        // ACTLAT1006: reconnect recording first. Leaving the proxy attached
        // while re-adding the main output can leave its greedy video port unbound.
        actionPreviewMultiplexer.setSink(nil)
        actionPreviewOutput.detach(from: session)
        if let currentAudioInput {
            if settings.singleCameraMode == .video {
                currentAudioInput.multichannelAudioMode = .none
            } else if currentAudioInput.isMultichannelAudioModeSupported(.firstOrderAmbisonics) {
                currentAudioInput.multichannelAudioMode = .firstOrderAmbisonics
            }
        }
        let fastPreviewProxy = wantsFastIndependentVideoPreview(for: settings)
        let manualDimensions = enhanced || horizon || fastPreviewProxy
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
            if settings.singleCameraMode == .video { input.multichannelAudioMode = .none }
            session.addInput(input)
            currentAudioInput = input
            if !AirPodsTrackRecorder.shared.isActive, settings.singleCameraMode != .video, input.isMultichannelAudioModeSupported(.firstOrderAmbisonics) {
                input.multichannelAudioMode = .firstOrderAmbisonics
            }
        }

        if currentVideoInput?.device.uniqueID != device.uniqueID {
            if let currentVideoInput { session.removeInput(currentVideoInput) }
            guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
                throw CaptureError.configurationFailed("카메라 입력")
            }
            session.addInput(input)
            currentVideoInput = input
        }

        try configureOutput(photoOutput, enabled: graph.photoOutput, name: "사진 출력")
        try configureOutput(
            videoDataOutput,
            enabled: hasVideoDataConsumer,
            name: "센서 프레임 출력"
        )
        try configureOutput(
            movieOutput,
            enabled: graph.movieOutput && !enhanced && !horizon,
            name: "동영상 출력"
        )
        // The output channel layout must match the input's multichannel mode
        // before commit. Per AVCaptureAudioDataOutput: with a non-FOA input the
        // session accepts only kAudioChannelLayoutTag_Unknown, and an FOA input
        // requires FOA or Stereo. A stale Stereo tag left over from a prior FOA
        // mode makes -[AVCaptureSession _validateAudioConfiguration:] throw on
        // video entry (input is forced to .none there).
        audioDataOutput.spatialAudioChannelLayoutTag = currentAudioInput?.multichannelAudioMode == .firstOrderAmbisonics
            ? (settings.mode == .cinematic
                ? kAudioChannelLayoutTag_Stereo
                : kAudioChannelLayoutTag_HOA_ACN_SN3D | 4)
            : kAudioChannelLayoutTag_Unknown
        try configureOutput(
            audioDataOutput,
            enabled: needsAudio && currentAudioInput != nil && !enhanced,
            name: "오디오 웨이브폼 출력"
        )

        try configureOutput(metadataOutput, enabled: graph.metadataOutput, name: "시네마틱 메타데이터 출력")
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
        if enhanced, let currentAudioInput {
            configureEnhancedAudioRoutes(input: currentAudioInput)
            guard !enhancedAudioDelegates.isEmpty else {
                throw CaptureError.configurationFailed("Enhanced microphone input")
            }
        } else {
            configureAudioWaveformDelegate()
        }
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
        if ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestInjectSingleGraphFailure"),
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
            if !graph.movieOutput && !enhanced {
                hardwareSupportsLivePhoto = photoOutput.isLivePhotoCaptureSupported
            }
            photoOutput.isLivePhotoCaptureEnabled = settings.livePhotoEnabled
                && !graph.movieOutput
                && !enhanced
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
            stabilization: settings.mode == .timeLapse || enhanced || horizon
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
                && timeLapseRecorder == nil && !enhanced && !horizon,
            horizonLocked: horizon
        )
        configureActionPreviewOutput()
        try configureHorizonLockProcessor(for: settings)
        configureCaptureControls(for: device)
        // Commit exactly once; the failure path retires this graph before reuse.
        configurationCommitAttempted = true
        do { try Self.commitCatchingObjCException(session) }
        catch {
            actionPreviewGraphCommitFailed = actionPreviewOutput.isAttached(to: session)
            throw error
        }
        configurationCommitted = true
        activeGraph = graph
        isConfigured = true
        lifecycle = .ready
    }

    /// Commits an AVCaptureSession configuration, converting the ObjC
    /// ``NSException`` that ``commitConfiguration`` raises on an invalid graph
    /// into a Swift-catchable error (SESCMT925).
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

    private func updateVideoDataDelegate() {
        let hasVideoDataConsumer = requiresVideoDataOutput(for: currentSettings)
        var outputAttached = session.outputs.contains(where: { $0 === videoDataOutput })
        let wasOutputAttached = outputAttached
        // TrueDepth can report -12780 when a processed photo preview adds its
        // video output to a running graph. Finish the output/delegate update
        // while stopped, then resume the same selected front sensor.
        let restartFrontPhoto = isConfigured && session.isRunning
            && outputAttached != hasVideoDataConsumer
            && currentSettings.mode.isPhotoMode && currentSettings.position == .front
        if restartFrontPhoto { sessionRuntime.stopRunning() }
        defer {
            if restartFrontPhoto, isConfigured { sessionRuntime.startRunning() }
        }

        let dedicatedPreviewNeedsConfiguration = actionPreviewOutput.requiresConfiguration(
            in: session, input: currentVideoInput, enabled: wantsDedicatedActionPreview)
        if isConfigured, outputAttached != hasVideoDataConsumer || dedicatedPreviewNeedsConfiguration {
            if !hasVideoDataConsumer {
                videoDataOutput.setSampleBufferDelegate(nil, queue: nil)
            }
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
            }
            configureActionPreviewOutput()
            do { try Self.commitCatchingObjCException(session) }
            catch {
                requiresGraphReplacement = true
                isConfigured = false
                actionPreviewMultiplexer.setSink(nil)
                CameraDiagnostics.shared.record(error: error, event: "action_preview_binding_commit_failed")
                if actionPreviewOutput.isAttached(to: session), !movieOutput.isRecording,
                   enhancedRecorder == nil, horizonLockRecorder == nil, timeLapseRecorder == nil {
                    let wasRunning = session.isRunning
                    do {
                        try rebuildWithoutActionPreview(for: currentSettings, error: error)
                        if wasRunning { sessionRuntime.startRunning() }
                    } catch {
                        CameraDiagnostics.shared.record(error: error, event: "action_preview_graph_recovery_failed")
                    }
                }
            }
        }

        guard isConfigured else { return }
        if let device = currentVideoInput?.device {
            configureVideoDataOutputBufferPolicy(
                for: device,
                previewSized: hasVideoDataConsumer && videoFrameSink != nil && timeLapseRecorder == nil
                    && !(currentSettings.singleCameraMode == .video && currentSettings.enhancedMicrophoneEnabled)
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
        updateActionPreviewSink()
        if wasOutputAttached != outputAttached {
            CameraDiagnostics.shared.record("video_data_output_attachment_changed", fields: [
                "mode": currentSettings.mode.rawValue,
                "attached": String(outputAttached),
                "consumer": String(hasVideoDataConsumer)
            ])
        }
    }

    private func requiresVideoDataOutput(for settings: ShotGuideCaptureSettings) -> Bool {
        videoFrameSink != nil || timeLapseRecorder != nil
            || (settings.singleCameraMode == .video && settings.enhancedMicrophoneEnabled)
            || ((settings.singleCameraMode == .video || settings.mode == .cinematic) && settings.horizonLockMode.isEnabled)
            || (settings.mode.isPhotoMode && settings.horizonLockMode.isEnabled)
    }

    private var wantsDedicatedActionPreview: Bool {
        let choice = currentSettings.effectiveVideoStabilizationChoice
        return videoFrameSink != nil && currentSettings.singleCameraMode == .video
            && currentSettings.enhancedMicrophoneEnabled && !currentSettings.horizonLockMode.isEnabled
            && actionPreviewRejectedSettings != currentSettings
            && (choice == .action || choice == .high)
    }

    private func wantsFastIndependentVideoPreview(for settings: ShotGuideCaptureSettings) -> Bool {
        let choice = settings.effectiveVideoStabilizationChoice
        return videoFrameSink != nil && settings.singleCameraMode == .video
            && !settings.enhancedMicrophoneEnabled && !settings.horizonLockMode.isEnabled
            && settings.timeLapseIntervalSeconds == 0 && timeLapseRecorder == nil
            && (choice == .action || choice == .high)
    }

    // ACTLAT1006: invoked inside the existing graph transaction. Unsupported
    // shared-port/hardware configurations retain their original recording path.
    private func configureActionPreviewOutput() {
        let enabled = actionPreviewOutput.configure(in: session, input: currentVideoInput,
            enabled: wantsDedicatedActionPreview, delegate: actionPreviewMultiplexer,
            queue: actionPreviewQueue,
            pixelFormat: videoDataOutput.videoSettings[kCVPixelBufferPixelFormatTypeKey as String] as? OSType)
        if enabled, let connection = actionPreviewOutput.output.connection(with: .video) {
            _ = VideoCaptureConnectionRuntime.apply(
                rotationAngle: CGFloat(sensorOrientationSnapshot.map { previewRotationAngle(for: $0) }
                    ?? Double(videoRotationAngle)),
                mirrored: currentSettings.position == .front && currentSettings.mirrorFrontCamera,
                stabilization: actionPreviewOutput.stabilizationPreference, to: connection)
        }
        updateActionPreviewSink()
        CameraDiagnostics.shared.record("action_preview_output_configured", fields: [
            "enabled": String(enabled), "recording_choice": currentSettings.effectiveVideoStabilizationChoice.rawValue,
            "reason": actionPreviewOutput.rejectionReason
                ?? (actionPreviewRejectedSettings == currentSettings ? "optional_preview_graph_rejected"
                    : (enabled ? "independent_preview_proxy" : "not_required")),
            "hardware_cost": String(session.hardwareCost),
            "recording_connection_present": String(videoDataOutput.connection(with: .video) != nil),
            "preferred_mode": actionPreviewOutput.output.connection(with: .video).map {
                String($0.preferredVideoStabilizationMode.rawValue)
            } ?? "unavailable",
            "active_mode": actionPreviewOutput.output.connection(with: .video).map {
                String($0.activeVideoStabilizationMode.rawValue)
            } ?? "unavailable"
        ])
    }

    private func updateActionPreviewSink() {
        let dedicated = actionPreviewOutput.isAttached(to: session)
        actionPreviewMultiplexer.setVideoClock(multiplexerVideoClock)
        actionPreviewMultiplexer.setSink(dedicated ? videoFrameSink : nil, generation: videoFrameSinkGeneration)
        videoDataMultiplexer.setSink(dedicated ? nil : videoFrameSink, generation: videoFrameSinkGeneration)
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
        let wantsDepth = isConfigured
            && currentVideoInput != nil
            && Self.requestsDepthData(for: currentSettings.mode)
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
        session.commitConfiguration()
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

    private func configurePreviewDepthOutput(
        for settings: ShotGuideCaptureSettings,
        device: AVCaptureDevice
    ) {
        let driver = videoFrameSink as? CameraSensorDriver
        let wantsDepth = Self.requestsDepthData(for: settings.mode) && driver != nil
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
            if wantsDepth {
                CameraDiagnostics.shared.record("preview_depth_output_unavailable", fields: [
                    "mode": settings.mode.rawValue,
                    "fallback": "vision_person_segmentation"
                ])
            }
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
        CameraDiagnostics.shared.record("preview_depth_output_configured", fields: [
            "mode": settings.mode.rawValue,
            "width": String(dimensions.width),
            "height": String(dimensions.height),
            "pixel_format": String(CMFormatDescriptionGetMediaSubType(depthFormat.formatDescription)),
            "source": "avdepthdata"
        ])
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
            supportsDeferredPhotoDelivery: photoOutput.isAutoDeferredPhotoDeliverySupported,
            supportsContentAwareDistortionCorrection: photoOutput.isContentAwareDistortionCorrectionSupported,
            supportsHEVC: photoOutput.availablePhotoCodecTypes.contains(.hevc)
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
                let exposureBias = min(
                    max(settings.exposureBias, device.minExposureTargetBias),
                    device.maxExposureTargetBias
                )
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
               settings.softwareApertureEnabled,
               settings.mode != .spatialVideo, settings.mode != .pano, settings.mode != .cinematic,
               device.isExposureModeSupported(.custom) {
                let format = device.activeFormat
                let minAperture = format.minLensAperture
                let maxAperture = format.maxLensAperture
                if maxAperture > minAperture + 0.01 {
                    // APRFIN2801: continuous f-number across the full lens range.
                    let target = min(max(settings.simulatedAperture, minAperture), maxAperture)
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
            if settings.torchLevel > 0 {
                try device.setTorchModeOn(level: min(settings.torchLevel, 1))
            } else {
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
                preparesRecording: preparesRecording || bypassPreviewCap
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

        configureNearFocus(
            for: device,
            enabled: settings.autoMacroEnabled,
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

    private func configureNearFocus(
        for device: AVCaptureDevice,
        enabled: Bool,
        prioritizesRequestedPhysicalLens: Bool
    ) {
        let isVirtual = device.isVirtualDevice && !device.constituentDevices.isEmpty
        if isVirtual,
           device.primaryConstituentDeviceSwitchingBehavior != .unsupported {
            device.setPrimaryConstituentDeviceSwitchingBehavior(
                prioritizesRequestedPhysicalLens ? .restricted : .auto,
                restrictedSwitchingBehaviorConditions: []
            )
            if prioritizesRequestedPhysicalLens {
                device.fallbackPrimaryConstituentDevices = []
            } else if enabled, !device.supportedFallbackPrimaryConstituentDevices.isEmpty {
                device.fallbackPrimaryConstituentDevices = device.supportedFallbackPrimaryConstituentDevices
            }
        }

        guard device.isAutoFocusRangeRestrictionSupported else { return }
        let hasNearCapability = device.minimumFocusDistance >= 0
            && (isVirtual || device.deviceType == .builtInUltraWideCamera)
        device.autoFocusRangeRestriction = enabled && hasNearCapability ? .near : .none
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
               for: settings.mode,
               enhancedMicrophoneEnabled: settings.enhancedMicrophoneEnabled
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
                throw CaptureError.unsupported("시네마틱 비디오")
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
                isHighestPhotoQualitySupported: format.isHighestPhotoQualitySupported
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
            requiresMultiCam: settings.singleCameraMode == .video && settings.enhancedMicrophoneEnabled,
            requiresExactDimensions: VideoFormatSelectionPolicy.requiresExactFullSensorVideoFormat(
                width: settings.videoResolution.width,
                height: settings.videoResolution.height,
                for: settings.mode,
                enhancedMicrophoneEnabled: settings.enhancedMicrophoneEnabled
            )
        )
        // Resolution/FPS alone can select a Log-only format. Native preview and
        // the ordinary movie path do not apply a Log-to-display conversion.
        let compatibleFacts = formatFacts.filter { facts in
            guard nativeFormats.indices.contains(facts.deviceOrder) else { return false }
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
        let selection = VideoFormatSelectionPolicy.select(from: compatibleFacts, request: request)
            ?? VideoFormatSelectionPolicy.select(from: compatibleFacts, request: VideoFormatSelectionRequest(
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
        let requested = settings.photoResolution.dimensions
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
        CapturePhotoResolution.sortedUnique(
            dimensions
                .filter { $0.width > 0 && $0.height > 0 }
                .map {
                    CapturePhotoResolution(width: $0.width, height: $0.height)
                }
        )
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

    private func configureCaptureControls(for device: AVCaptureDevice) {
        guard session.supportsControls else { return }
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

    private func configureMovieOutput(for settings: ShotGuideCaptureSettings) {
        let preference = VideoModeStabilizationPolicy.movieOutputPreference(
            for: settings.singleCameraMode,
            horizonLockEnabled: settings.horizonLockMode.isEnabled,
            shakeStrength: settings.shakeStabilizationStrength,
            fallback: settings.stabilization,
            choice: settings.effectiveVideoStabilizationChoice
        )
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
                "supported": "true",
                "preferred_mode": String(readback.preferredModeRawValue),
                "active_mode": String(readback.activeModeRawValue),
                "path": "movieOutput"
            ])
        }
    }

    // STAB270001: settled connection readback for explicit real-device validation only.
    func stabilizationProbeReadback() -> [String: String] {
        guard CameraPerformanceProbe.enabled,
              ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestPerformanceStabilization") else { return [:] }
        var fields: [String: String] = [
            "service_strength": currentSettings.shakeStabilizationStrength.rawValue,
            "service_fallback": currentSettings.stabilization.rawValue,
            "service_horizon": String(currentSettings.horizonLockMode.isEnabled),
            "translation_enabled": String(horizonLockProcessor?.translationEnabledValue ?? false),
            "roll_enabled": String(horizonLockProcessor?.rollEnabledValue ?? false),
            "movie_recording": String(movieOutput.isRecording),
            "horizon_recording": String(horizonLockRecorder != nil)
        ]
        for (name, output) in [("movie", movieOutput as AVCaptureOutput), ("data", videoDataOutput as AVCaptureOutput),
                               ("preview", actionPreviewOutput.output as AVCaptureOutput)] {
            fields[name + "_attached"] = String(session.outputs.contains { $0 === output })
            if let connection = output.connection(with: .video) {
                fields[name + "_supported"] = String(connection.isVideoStabilizationSupported)
                fields[name + "_preferred"] = String(connection.preferredVideoStabilizationMode.rawValue)
                fields[name + "_active"] = String(connection.activeVideoStabilizationMode.rawValue)
            }
        }
        fields["data_preview_sized"] = String(videoDataOutput.deliversPreviewSizedOutputBuffers)
        fields["preview_rejection_reason"] = actionPreviewOutput.rejectionReason
            ?? (actionPreviewRejectedSettings == currentSettings ? "optional_preview_graph_rejected" : "none")
        fields["preview_fast_preference"] = actionPreviewOutput.stabilizationPreference?.rawValue ?? "none"
        fields["hardware_cost"] = String(session.hardwareCost)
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
              arguments.contains("-ShotGuideUITestPerformanceStabilization"),
              arguments.contains("-ShotGuideUITestNoPreferencePersistence") else { return }
        if captureMatched {
            let output = actionPreviewOutput.isAttached(to: session) ? actionPreviewOutput.output : videoDataOutput
            guard let connection = output.connection(with: .video) else { return }
            _ = VideoStabilizationConnectionRuntime.apply(VideoModeStabilizationPolicy.movieOutputPreference(
                for: currentSettings.singleCameraMode, horizonLockEnabled: currentSettings.horizonLockMode.isEnabled,
                shakeStrength: currentSettings.shakeStabilizationStrength, fallback: currentSettings.stabilization,
                choice: currentSettings.effectiveVideoStabilizationChoice), to: connection)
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
        for output in session.outputs {
            guard let connection = output.connection(with: .video) else { continue }
            let isDedicatedPreview = output === actionPreviewOutput.output
            let isVideoDataOutput = output === videoDataOutput || isDedicatedPreview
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
            let recordingPreference = isVideoDataOutput
                ? VideoModeStabilizationPolicy.videoDataOutputPreference(
                    for: currentSettings.singleCameraMode,
                    horizonLockEnabled: currentSettings.horizonLockMode.isEnabled,
                    shakeStrength: currentSettings.shakeStabilizationStrength,
                    configured: stabilization,
                    choice: currentSettings.effectiveVideoStabilizationChoice
                )
                : nil
            let preference: VideoConnectionStabilizationPreference? = isDedicatedPreview ? actionPreviewOutput.stabilizationPreference : recordingPreference.map { requested in
                // ACTLAT1006: MovieFileOutput retains Action. The independent
                // display output can use causal hardware EIS without lookahead.
                VideoModeStabilizationPolicy.previewDataPreference(
                    recordingPreference: requested,
                    carriesRecordingSamples: currentSettings.mode == .timeLapse
                        || currentSettings.timeLapseIntervalSeconds > 0
                        || currentSettings.enhancedMicrophoneEnabled
                        || currentSettings.horizonLockMode.isEnabled,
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
            guard isVideoDataOutput, let readback else { continue }
            if currentSettings.singleCameraMode == .video,
               !currentSettings.horizonLockMode.isEnabled {
                CameraDiagnostics.shared.record("shake_stabilization_applied", fields: [
                    "strength": currentSettings.shakeStabilizationStrength.rawValue,
                    "choice": currentSettings.effectiveVideoStabilizationChoice.rawValue,
                    "supported": "true",
                    "preferred_mode": String(readback.preferredModeRawValue),
                    "active_mode": String(readback.activeModeRawValue),
                    "recording_preference": recordingPreference?.rawValue ?? "unchanged",
                    "preview_only": String(!currentSettings.enhancedMicrophoneEnabled
                        && !currentSettings.horizonLockMode.isEnabled
                        && currentSettings.timeLapseIntervalSeconds == 0),
                    "path": "videoDataOutput"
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
            preference = VideoModeStabilizationPolicy.movieOutputPreference(
                for: currentSettings.singleCameraMode,
                horizonLockEnabled: currentSettings.horizonLockMode.isEnabled,
                shakeStrength: currentSettings.shakeStabilizationStrength,
                fallback: currentSettings.stabilization,
                choice: currentSettings.effectiveVideoStabilizationChoice
            )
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
                "active_mode": status.map { String($0.activeModeRawValue) } ?? "unavailable"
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

    private func configureHorizonLockProcessor(
        for settings: ShotGuideCaptureSettings
    ) throws {
        // Horizon Lock roll uses the per-frame renderer. Shake stabilization is
        // delegated to AVFoundation on the capture connections, outside this path.
        let rollOn = (settings.singleCameraMode == .video || settings.mode == .cinematic) && settings.horizonLockMode.isEnabled
        // Shake stabilization is now handled by iOS HARDWARE video
        // stabilization on the capture connection (see configureVideoConnections),
        // NOT the custom crop/shift pipeline. So the custom processor runs for
        // ROLL levelling only. When only shake is on, the pipeline stays off and
        // the plain (hardware-stabilized) preview/record path is used.
        let shakeOn = false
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
        if let existing = horizonLockProcessor, existing.modeValue == mode,
           existing.rollEnabledValue == rollOn, existing.translationEnabledValue == shakeOn,
           abs(existing.shakeCropScaleValue - shakeCropScale) < 0.0001 {
            processor = existing
            if !existing.isRunning {
                existing.setOrientation(
                    baseRotationDegrees: horizonFrameBaseRotationDegrees,
                    mirrored: settings.position == .front && settings.mirrorFrontCamera
                )
                try existing.start()
            }
        } else {
            horizonLockProcessor?.stop()
            let created = HorizonLockFrameProcessor(
                mode: mode,
                captureClock: session.synchronizationClock,
                responsiveness: settings.horizonLockResponsiveness,
                translationEnabled: shakeOn,
                rollEnabled: rollOn,
                shakeCropScale: shakeCropScale
            )
            created.setOrientation(
                baseRotationDegrees: horizonFrameBaseRotationDegrees,
                mirrored: settings.position == .front && settings.mirrorFrontCamera
            )
            try created.start()
            horizonLockProcessor = created
            processor = created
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
            mirrored: settings.position == .front && settings.mirrorFrontCamera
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
        defer { session.commitConfiguration() }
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
        defer { session.commitConfiguration() }
        if !wasAttached {
            guard session.canAddOutput(videoDataOutput) else {
                throw CaptureError.captureFailed("타임랩스 센서 프레임 출력 연결을 구성할 수 없습니다.")
            }
            session.addOutput(videoDataOutput)
            didAttach = true
        }
        guard let connection = videoDataOutput.connection(with: .video) else {
            if didAttach { session.removeOutput(videoDataOutput) }
            throw CaptureError.captureFailed("타임랩스 센서 프레임 연결을 확인할 수 없습니다.")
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
            throw CaptureError.unsupported("타임랩스 전면 미러링")
        }
        configureVideoConnections(
            mirrorFrontCamera: mirrorFrontCamera,
            stabilization: currentSettings.stabilization
        )
        configureVideoDataOutputBufferPolicy(for: device, previewSized: false)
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
        prioritization: AVCapturePhotoOutput.QualityPrioritization = .quality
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
            CameraDiagnostics.shared.record("sensor_raw_capture_configured", fields: [
                "capture_format": "apple_proraw_dng",
                "pixel_format": String(pixelFormat),
                "apple_proraw": "true"
            ])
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
        photoSettings.photoQualityPrioritization = avPhotoQualityPrioritization(
            from: plan.photoQualityPrioritization
        )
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
        CameraDiagnostics.shared.record("photo_shutter_sound_configured", fields:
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
        )
        return photoSettings
    }

    private func addAudioInputIfNeeded() throws {
        if currentAudioInput != nil {
            if currentSettings.singleCameraMode == .video && currentSettings.enhancedMicrophoneEnabled {
                if enhancedAudioDelegates.isEmpty, let currentAudioInput {
                    session.beginConfiguration()
                    configureEnhancedAudioRoutes(input: currentAudioInput)
                    session.commitConfiguration()
                }
            } else { configureAudioWaveformDelegate() }
            refreshMicrophoneDirection()
            return
        }
        guard let input = preparedAudioInput ?? CameraHardwareDiscovery.makeDefaultAudioInput(),
              session.canAddInput(input) else {
            throw CaptureError.configurationFailed("마이크 입력")
        }
        session.beginConfiguration()
        let enhanced = currentSettings.singleCameraMode == .video && currentSettings.enhancedMicrophoneEnabled
        if currentSettings.singleCameraMode == .video { input.multichannelAudioMode = .none }
        session.addInput(input)
        if !AirPodsTrackRecorder.shared.isActive, currentSettings.singleCameraMode != .video, input.isMultichannelAudioModeSupported(.firstOrderAmbisonics) {
            input.multichannelAudioMode = .firstOrderAmbisonics
        }
        // A Cinematic derivative encodes stereo AAC. Ask this data output for
        // the system's stereo render of FOA; retain FOA input/native movie
        // capture and its spatial tracks. Non-FOA input requires Unknown.
        audioDataOutput.spatialAudioChannelLayoutTag = input.multichannelAudioMode == .firstOrderAmbisonics
            ? (currentSettings.mode == .cinematic
                ? kAudioChannelLayoutTag_Stereo
                : kAudioChannelLayoutTag_HOA_ACN_SN3D | 4)
            : kAudioChannelLayoutTag_Unknown
        session.configuresApplicationAudioSessionForBluetoothHighQualityRecording = !AirPodsTrackRecorder.shared.isActive
        if !enhanced, !session.outputs.contains(where: { $0 === audioDataOutput }),
           session.canAddOutput(audioDataOutput) {
            session.addOutput(audioDataOutput)
        }
        if enhanced { configureEnhancedAudioRoutes(input: input) }
        session.commitConfiguration()
        currentAudioInput = input
        if !enhanced { configureAudioWaveformDelegate() }
        refreshMicrophoneDirection()
    }

    private func clearEnhancedAudioRoutes() {
        for delegate in enhancedAudioDelegates {
            delegate.setRecorder(nil)
            delegate.setHorizonLockSink(nil)
            delegate.setExternal(false, enabled: false)
        }
        for output in enhancedAudioOutputs {
            output.setSampleBufferDelegate(nil, queue: nil)
            if session.outputs.contains(where: { $0 === output }) { session.removeOutput(output) }
        }
        enhancedAudioOutputs.removeAll()
        enhancedAudioDelegates.removeAll()
    }

    private func configureEnhancedAudioRoutes(input: AVCaptureDeviceInput) {
        // OMNRST1001: entering enhanced capture retires the standard route too.
        // Otherwise OFF reuses its cached ID, skips the meter reset, and leaves
        // enhanced snapshots mixed into every standard waveform publication.
        audioDataOutput.setSampleBufferDelegate(nil, queue: nil)
        audioWaveformDelegate = nil
        horizonLockAudioDelegate = nil
        audioWaveformRouteID = nil
        audioWaveformMeter?.reset()
        var ports: [(String, String, AVCaptureInput.Port)] = []
        var seen = Set<ObjectIdentifier>()
        if session is AVCaptureMultiCamSession {
            for (id, label, position) in [("front", "Front", AVCaptureDevice.Position.front),
                                          ("back", "Rear", .back), ("omni", "Omni", .unspecified)] {
                if let port = input.ports(for: .audio, sourceDeviceType: .microphone,
                                          sourceDevicePosition: position).first,
                   seen.insert(ObjectIdentifier(port)).inserted {
                    ports.append((id, label, port))
                }
            }
        }
        if ports.isEmpty, let port = input.ports.first(where: { $0.mediaType == .audio }) {
            ports.append(("omni", "Omni", port))
        }
        for (id, label, port) in ports {
            let output = AVCaptureAudioDataOutput()
            guard session.canAddOutput(output) else { continue }
            session.addOutputWithNoConnections(output)
            let connection = AVCaptureConnection(inputPorts: [port], output: output)
            guard session.canAddConnection(connection) else {
                session.removeOutput(output)
                continue
            }
            session.addConnection(connection)
            let delegate = EnhancedMicrophoneAudioDelegate(
                routeID: "enhanced.\(id)", label: label, meter: audioWaveformMeter
            )
            output.setSampleBufferDelegate(delegate, queue: audioWaveformQueue)
            enhancedAudioOutputs.append(output)
            enhancedAudioDelegates.append(delegate)
        }
        let routeIDs = enhancedAudioDelegates.map(\.routeID)
        let complete = EnhancedMicrophonePresentation.hasAllBuiltInRoutes(routeIDs)
        enhancedMicrophoneObserver?(complete
            ? "Preparing 3 microphone waveforms"
            : "3-mic recording unavailable · \(routeIDs.count)/3 inputs")
        CameraDiagnostics.shared.record("enhanced_microphone_routes_configured", fields: [
            "session": session is AVCaptureMultiCamSession ? "multi" : "single",
            "route_ids": routeIDs.sorted().joined(separator: ","),
            "required_count": "3",
            "complete": String(complete)
        ])
    }

    private func waitForEnhancedMicrophoneReadiness() async throws {
        let configuredRouteIDs = enhancedAudioDelegates.map(\.routeID)
        let audioSession = AVAudioSession.sharedInstance()
        let externalAvailable = audioSession.currentRoute.inputs.contains {
            $0.portType != .builtInMic
        } || audioSession.availableInputs?.contains {
            $0.portType != .builtInMic
        } == true
        guard externalAvailable || EnhancedMicrophonePresentation.hasAllBuiltInRoutes(configuredRouteIDs) else {
            enhancedMicrophoneObserver?(
                "3-mic recording unavailable · \(configuredRouteIDs.count)/3 inputs"
            )
            throw CaptureError.unsupported(
                "Enhanced Microphone requires Front, Rear, and Omni inputs at the selected format."
            )
        }

        let deadline = DispatchTime.now().uptimeNanoseconds
            &+ Self.enhancedMicrophoneReadyTimeoutNanoseconds
        var lastLiveCount = -1
        while DispatchTime.now().uptimeNanoseconds < deadline {
            try Task.checkCancellation()
            let liveRouteIDs = Set(enhancedAudioDelegates.compactMap { $0.liveRouteID() })
            let externalLive = liveRouteIDs.contains("enhanced.external")
            if externalLive || EnhancedMicrophonePresentation.hasAllBuiltInRoutes(liveRouteIDs) {
                enhancedMicrophoneObserver?(
                    externalLive ? "External microphone waveform live" : "3 microphone waveforms live"
                )
                CameraDiagnostics.shared.record("enhanced_microphone_routes_live", fields: [
                    "route_ids": liveRouteIDs.sorted().joined(separator: ","),
                    "route_count": String(liveRouteIDs.count),
                    "external": String(externalLive)
                ])
                return
            }
            if liveRouteIDs.count != lastLiveCount {
                lastLiveCount = liveRouteIDs.count
                enhancedMicrophoneObserver?(externalAvailable
                    ? "Preparing external microphone waveform"
                    : "Preparing microphone waveforms · \(lastLiveCount)/3")
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        let liveRouteIDs = Set(enhancedAudioDelegates.compactMap { $0.liveRouteID() })
        let externalExpected = externalAvailable || audioSession.currentRoute.inputs.contains {
            $0.portType != .builtInMic
        }
        enhancedMicrophoneObserver?(externalExpected
            ? "External microphone signal unavailable"
            : "3-mic signal unavailable · \(liveRouteIDs.count)/3 live")
        CameraDiagnostics.shared.record("enhanced_microphone_routes_not_live", fields: [
            "configured_route_ids": configuredRouteIDs.sorted().joined(separator: ","),
            "live_route_ids": liveRouteIDs.sorted().joined(separator: ","),
            "required_count": externalExpected ? "1" : "3",
            "external": String(externalExpected)
        ])
        throw CaptureError.configurationFailed(
            externalExpected
                ? "The external microphone signal is not ready."
                : "Front, Rear, and Omni microphone signals are not all ready."
        )
    }

    private func refreshMicrophoneDirection() {
        guard !AirPodsTrackRecorder.shared.isActive else { return }
        guard currentSettings.singleCameraMode == .video, currentAudioInput != nil else { return }
        let audioSession = AVAudioSession.sharedInstance()
        let externalPriority: [AVAudioSession.Port] = [.usbAudio, .headsetMic, .lineIn, .bluetoothHFP, .bluetoothLE]
        let external = audioSession.availableInputs?
            .filter { $0.portType != .builtInMic }
            .sorted {
                let left = externalPriority.firstIndex(of: $0.portType) ?? externalPriority.count
                let right = externalPriority.firstIndex(of: $1.portType) ?? externalPriority.count
                return left == right ? $0.uid < $1.uid : left < right
            }.first
        let enhanced = currentSettings.enhancedMicrophoneEnabled
        do {
            if let external {
                if audioSession.preferredInput?.uid != external.uid { try audioSession.setPreferredInput(external) }
            } else if let builtIn = audioSession.availableInputs?.first(where: { $0.portType == .builtInMic }) {
                if audioSession.preferredInput?.uid != builtIn.uid { try audioSession.setPreferredInput(builtIn) }
                if !enhanced || !(session is AVCaptureMultiCamSession) {
                    let direction: AVAudioSession.Orientation = currentSettings.position == .front ? .front : .back
                    if let source = builtIn.dataSources?.first(where: { $0.orientation == direction }),
                       builtIn.selectedDataSource?.dataSourceID != source.dataSourceID,
                       builtIn.preferredDataSource?.dataSourceID != source.dataSourceID {
                        try builtIn.setPreferredDataSource(source)
                    }
                }
            }
            // Most built-in routes share one capture device. USB changes can expose a new device.
            if let device = CameraHardwareDiscovery.defaultAudioDevice(),
               device.uniqueID != currentAudioInput?.device.uniqueID,
               let replacement = try? AVCaptureDeviceInput(device: device),
               let previous = currentAudioInput {
                session.beginConfiguration()
                if enhanced { clearEnhancedAudioRoutes() }
                session.removeInput(previous)
                if session.canAddInput(replacement) {
                    replacement.multichannelAudioMode = .none
                    session.addInput(replacement)
                    currentAudioInput = replacement
                    preparedAudioInput = replacement
                } else {
                    session.addInput(previous)
                }
                if enhanced, let currentAudioInput {
                    configureEnhancedAudioRoutes(input: currentAudioInput)
                    for delegate in enhancedAudioDelegates {
                        delegate.setRecorder(horizonLockRecorder == nil ? enhancedRecorder : nil)
                        delegate.setHorizonLockSink(horizonLockRecorder)
                    }
                }
                session.commitConfiguration()
            }
            let actualExternal = audioSession.currentRoute.inputs.contains { $0.portType != .builtInMic }
            if enhanced {
                // An external route may be delivered on all directional ports. Mix it only once.
                let externalRoute = enhancedAudioDelegates.first { $0.routeID == "enhanced.omni" }
                    ?? enhancedAudioDelegates.first
                for delegate in enhancedAudioDelegates {
                    delegate.setExternal(actualExternal, enabled: !actualExternal || delegate === externalRoute)
                }
                let routeIDs = enhancedAudioDelegates.map(\.routeID)
                enhancedMicrophoneObserver?(actualExternal ? "External microphone · Voice priority"
                    : EnhancedMicrophonePresentation.hasAllBuiltInRoutes(routeIDs)
                        ? "Preparing 3 microphone waveforms"
                        : "3-mic recording unavailable · \(routeIDs.count)/3 inputs")
            } else { configureAudioWaveformDelegate() }
            CameraDiagnostics.shared.record("video_microphone_direction_applied", fields: [
                "enhanced": String(enhanced), "external": String(actualExternal),
                "requested": currentSettings.position.rawValue,
                "actual_source": audioSession.currentRoute.inputs.first?.selectedDataSource?.dataSourceName ?? "system",
                "preferred_source": audioSession.preferredInput?.preferredDataSource?.dataSourceName ?? "system",
                "sample_rate": String(audioSession.sampleRate),
                "input_channels": String(audioSession.inputNumberOfChannels),
                "audio_mode": audioSession.mode.rawValue,
                "audio_category": audioSession.category.rawValue,
                "multichannel_mode": currentAudioInput.map { String($0.multichannelAudioMode.rawValue) } ?? "none",
                "spatial_layout": String(audioDataOutput.spatialAudioChannelLayoutTag)
            ])
        } catch {
            enhancedMicrophoneObserver?("System microphone · Route fallback")
            CameraDiagnostics.shared.record(error: error, event: "video_microphone_direction_fallback")
        }
    }

    private func configureAudioWaveformDelegate() {
        guard session.outputs.contains(where: { $0 === audioDataOutput }) else {
            audioDataOutput.setSampleBufferDelegate(nil, queue: nil)
            audioWaveformDelegate = nil
            horizonLockAudioDelegate = nil
            audioWaveformRouteID = nil
            return
        }
        let route = Self.audioWaveformRoute(for: currentVideoInput?.device.position ?? .unspecified)
        let actualInput = AVAudioSession.sharedInstance().currentRoute.inputs.first
        let orientation = actualInput?.selectedDataSource?.orientation
        let directional = orientation == .front || orientation == .back
        let actualLabel = actualInput?.portType != nil && actualInput?.portType != .builtInMic
            ? "External Microphone" : directional
                ? (orientation == .front ? "Front Microphone" : "Rear Microphone") : "System Microphone"
        if audioWaveformRouteID != route.id {
            let previousRoute = audioWaveformRouteID
            audioWaveformMeter?.reset()
            audioWaveformRouteID = route.id
            CameraDiagnostics.shared.record("microphone_waveform_route_changed", fields: [
                "previous_route": previousRoute ?? "none",
                "route": route.id,
                "enhanced": String(currentSettings.enhancedMicrophoneEnabled)
            ])
        }
        if (currentSettings.singleCameraMode == .video || currentSettings.mode == .cinematic),
           currentSettings.horizonLockMode.isEnabled,
           let horizonLockRecorder {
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
        case .front: ("single.front", "Front Microphone", false)
        case .back: ("single.back", "Rear Microphone", false)
        default: ("single.shared", "Microphone Input", true)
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
        let embeddingStarted = ProcessInfo.processInfo.systemUptime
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
        let result = try await savePhotoToLibraryWithIdentifier(
            data,
            pairedVideoURL: pairedVideoURL,
            isDeferredProxy: isDeferredProxy,
            metadataSnapshot: metadataSnapshot
        )
        return result.saved
    }

    private func savePhotoToLibraryWithIdentifier(
        _ data: Data,
        pairedVideoURL: URL?,
        isDeferredProxy: Bool,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws -> (saved: Bool, identifier: String?) {
        let savingStarted = ProcessInfo.processInfo.systemUptime
        let pending = try stagePendingPhoto(
            data: data,
            pairedVideoURL: pairedVideoURL,
            isDeferredProxy: isDeferredProxy,
            metadataSnapshot: metadataSnapshot
        )
        let stagingMilliseconds = (ProcessInfo.processInfo.systemUptime - savingStarted) * 1_000
        let status = await requestPhotoLibraryAuthorizationIfNeeded()
        try Task.checkCancellation()
        guard status == .authorized || status == .limited else {
            recordPendingPhotoLibraryMedia(pending, reason: "authorization_\(status.rawValue)")
            return (false, nil)
        }
        let identifier: String
        do {
            identifier = try await savePendingPhotoLibraryMedia(
                pending.job,
                directory: pending.directory
            )
            PendingPhotoLibraryMediaStore.remove(pending.directory)
        } catch {
            recordPendingPhotoLibraryMedia(pending, reason: "save_failed")
            throw error
        }
        CameraDiagnostics.shared.record("photo_library_save_completed", fields: [
            "id": pending.job.id, "asset_identifier": identifier,
            "payload_bytes": String(data.count), "staging_milliseconds": String(stagingMilliseconds),
            "total_milliseconds": String((ProcessInfo.processInfo.systemUptime - savingStarted) * 1_000)
        ])
        return (true, identifier)
    }

    private func saveVideoToLibrary(
        _ url: URL,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws -> Bool {
        let pending = try stagePendingVideo(url: url, metadataSnapshot: metadataSnapshot)
        let status = await requestPhotoLibraryAuthorizationIfNeeded()
        guard status == .authorized || status == .limited else {
            recordPendingPhotoLibraryMedia(pending, reason: "authorization_\(status.rawValue)")
            return false
        }
        do {
            _ = try await savePendingPhotoLibraryMedia(
                pending.job,
                directory: pending.directory
            )
            PendingPhotoLibraryMediaStore.remove(pending.directory)
        } catch {
            recordPendingPhotoLibraryMedia(pending, reason: "save_failed")
            throw error
        }
        return true
    }

    private struct StagedPhotoLibraryMedia: Sendable {
        let job: PendingPhotoLibraryMedia
        let directory: URL
    }

    /// Import the native original and its derivative in one Photos transaction.
    /// Each keeps its own durable payload, filename and recovery journal.
    private func savePhotoPairToLibrary(
        original: Data, processed: Data, pairedVideoURL: URL?,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws -> [(saved: Bool, identifier: String?)] {
        let started = ProcessInfo.processInfo.systemUptime
        var pending: [StagedPhotoLibraryMedia] = []
        do {
            pending.append(try stagePendingPhoto(data: original, pairedVideoURL: nil,
                isDeferredProxy: false, metadataSnapshot: metadataSnapshot))
            pending.append(try stagePendingPhoto(data: processed, pairedVideoURL: pairedVideoURL,
                isDeferredProxy: false, metadataSnapshot: metadataSnapshot))
        } catch {
            for item in pending { recordPendingPhotoLibraryMedia(item, reason: "pair_staging_failed") }
            throw error
        }
        let status = await requestPhotoLibraryAuthorizationIfNeeded()
        try Task.checkCancellation()
        guard status == .authorized || status == .limited else {
            for item in pending { recordPendingPhotoLibraryMedia(item, reason: "authorization_\(status.rawValue)") }
            return pending.map { _ in (false, nil) }
        }
        var identifiers: [String: String]
        do {
            identifiers = try await savePendingPhotoLibraryMediaBatch(pending)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // A rejected batch must not prevent a valid native original from
            // being saved. Retry the same journal identities individually.
            identifiers = [:]
            var firstError: Error?
            for item in pending {
                do {
                    identifiers[item.job.id] = try await savePendingPhotoLibraryMedia(item.job, directory: item.directory)
                    PendingPhotoLibraryMediaStore.remove(item.directory)
                } catch {
                    recordPendingPhotoLibraryMedia(item, reason: "save_failed")
                    firstError = firstError ?? error
                }
            }
            if let firstError { throw firstError }
        }
        let results = pending.map { item -> (saved: Bool, identifier: String?) in
            let identifier = identifiers[item.job.id]
            if identifier != nil { PendingPhotoLibraryMediaStore.remove(item.directory) }
            return (identifier != nil, identifier)
        }
        CameraDiagnostics.shared.record("photo_library_pair_save_completed", fields: [
            "asset_count": String(identifiers.count),
            "total_milliseconds": String((ProcessInfo.processInfo.systemUptime - started) * 1_000)
        ])
        return results
    }

    /// Opt-in physical Photos failure/replay fixture. It touches only its two
    /// new journals and assets, without starting a camera or draining old jobs.
    func photoPairRecoveryAcceptance(original: Data) async throws -> [String: String] {
        #if SHOTGUIDE_RECORDING_ACCEPTANCE
        guard ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestNoPreferencePersistence"),
              ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_PHOTO_BATCH_RECOVERY"] == "1",
              [.authorized, .limited].contains(PHPhotoLibrary.authorizationStatus(for: .readWrite)) else {
            throw CaptureError.unsupported("Explicit photo-pair recovery acceptance is required")
        }
        let snapshot = CaptureMetadataSnapshot.current(location: nil,
            mediaFields: ["request_id": "PHFAST1006-recovery"])
        let invalid = Data("PHFAST1006-invalid-photo-fixture".utf8)
        let first = try stagePendingPhoto(data: original, pairedVideoURL: nil,
            isDeferredProxy: false, metadataSnapshot: snapshot)
        let second = try stagePendingPhoto(data: invalid, pairedVideoURL: nil,
            isDeferredProxy: false, metadataSnapshot: snapshot)
        var batchWasRejected = false
        do {
            _ = try await savePendingPhotoLibraryMediaBatch([first, second])
        } catch { batchWasRejected = true }
        guard batchWasRejected,
              FileManager.default.fileExists(atPath: first.directory.appendingPathComponent(first.job.payloadFilename).path),
              FileManager.default.fileExists(atPath: second.directory.appendingPathComponent(second.job.payloadFilename).path) else {
            throw CaptureError.saveFailed("Invalid batch was accepted or lost a durable original")
        }
        let firstID = try await savePendingPhotoLibraryMedia(first.job, directory: first.directory)
        var invalidWasRejected = false
        do { _ = try await savePendingPhotoLibraryMedia(second.job, directory: second.directory) }
        catch { invalidWasRejected = true }
        guard invalidWasRejected else { throw CaptureError.saveFailed("Invalid fixture was not rejected") }
        try original.write(to: second.directory.appendingPathComponent(second.job.payloadFilename), options: .atomic)
        async let resumeImport = savePendingPhotoLibraryMediaBatch([first, second])
        async let concurrentReplay = savePendingPhotoLibraryMediaBatch([first, second])
        let (resumed, replayed) = try await (resumeImport, concurrentReplay)
        guard resumed == replayed, resumed[first.job.id] == firstID,
              let secondID = resumed[second.job.id], secondID != firstID else {
            throw CaptureError.saveFailed("Checkpoint replay duplicated a photo")
        }
        PendingPhotoLibraryMediaStore.remove(first.directory)
        PendingPhotoLibraryMediaStore.remove(second.directory)
        return ["batch_rejected": "true", "durable_files_after_failure": "true",
            "individual_invalid_rejected": "true", "checkpoint_replay_same_identifiers": "true",
            "concurrent_replay_same_identifiers": "true",
            "original_identifier": firstID, "processed_identifier": secondID, "photos_deleted": "false"]
        #else
        throw CaptureError.unsupported("Photo-pair recovery acceptance is unavailable")
        #endif
    }

    private func stagePendingPhoto(
        data: Data,
        pairedVideoURL: URL?,
        isDeferredProxy: Bool,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) throws -> StagedPhotoLibraryMedia {
        let id = UUID().uuidString
        let directory = try PendingPhotoLibraryMediaStore.root()
            .appendingPathComponent(id, isDirectory: true)
        let fileExtension = PendingPhotoLibraryMediaStore.photoFileExtension(for: data)
        let payloadFilename = "media.\(fileExtension)"
        let pairedFilename = pairedVideoURL == nil ? nil : "paired.mov"
        let job = PendingPhotoLibraryMedia(
            id: id,
            kind: .photo,
            payloadFilename: payloadFilename,
            pairedVideoFilename: pairedFilename,
            originalFilename: "ShotGuide-Pending-\(id).\(fileExtension)",
            isDeferredProxy: isDeferredProxy,
            metadataSnapshot: metadataSnapshot
        )
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            try data.write(
                to: directory.appendingPathComponent(payloadFilename),
                options: .atomic
            )
            if let pairedVideoURL, let pairedFilename {
                try FileManager.default.copyItem(
                    at: pairedVideoURL,
                    to: directory.appendingPathComponent(pairedFilename)
                )
            }
            try PendingPhotoLibraryMediaStore.write(job, to: directory)
            return StagedPhotoLibraryMedia(job: job, directory: directory)
        } catch {
            PendingPhotoLibraryMediaStore.remove(directory)
            throw error
        }
    }

    private func stagePendingVideo(
        url: URL,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) throws -> StagedPhotoLibraryMedia {
        let id = UUID().uuidString
        let directory = try PendingPhotoLibraryMediaStore.root()
            .appendingPathComponent(id, isDirectory: true)
        let extensionName = url.pathExtension.isEmpty ? "mov" : url.pathExtension
        let payloadFilename = "media.\(extensionName)"
        let job = PendingPhotoLibraryMedia(
            id: id,
            kind: .video,
            payloadFilename: payloadFilename,
            pairedVideoFilename: nil,
            originalFilename: "ShotGuide-Pending-\(id).\(extensionName)",
            isDeferredProxy: false,
            metadataSnapshot: metadataSnapshot
        )
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            try FileManager.default.copyItem(
                at: url,
                to: directory.appendingPathComponent(payloadFilename)
            )
            try PendingPhotoLibraryMediaStore.write(job, to: directory)
            return StagedPhotoLibraryMedia(job: job, directory: directory)
        } catch {
            PendingPhotoLibraryMediaStore.remove(directory)
            throw error
        }
    }

    private func savePendingPhotoLibraryMedia(
        _ job: PendingPhotoLibraryMedia,
        directory: URL
    ) async throws -> String {
        let identifiers = try await savePendingPhotoLibraryMediaBatch([
            StagedPhotoLibraryMedia(job: job, directory: directory)
        ])
        guard let identifier = identifiers[job.id] else {
            throw CaptureError.saveFailed("미디어의 사진 보관함 저장 결과를 확인할 수 없습니다.")
        }
        return identifier
    }

    private func savePendingPhotoLibraryMediaBatch(
        _ items: [StagedPhotoLibraryMedia]
    ) async throws -> [String: String] {
        while photoLibraryImportInProgress {
            await withCheckedContinuation { photoLibraryImportWaiters.append($0) }
            try Task.checkCancellation()
        }
        photoLibraryImportInProgress = true
        defer {
            photoLibraryImportInProgress = false
            let waiters = photoLibraryImportWaiters
            photoLibraryImportWaiters.removeAll(keepingCapacity: true)
            for waiter in waiters { waiter.resume() }
        }
        try Task.checkCancellation()
        var identifiers: [String: String] = [:]
        var unresolved: [StagedPhotoLibraryMedia] = []
        for item in items {
            // Newly committed Photos assets can be fetched by ID before the
            // creation-date/filename query catches up. Reuse the exact readback
            // result for concurrent retries; bound it to the last 256 jobs.
            if let recent = recentPhotoLibraryImports[item.job.id],
               PHAsset.fetchAssets(withLocalIdentifiers: [recent], options: nil).firstObject != nil {
                identifiers[item.job.id] = recent
            } else if let existing = existingPhotoLibraryIdentifier(
                originalFilename: item.job.originalFilename, capturedAt: item.job.metadataSnapshot?.capturedAt
            ) {
                identifiers[item.job.id] = existing
            } else {
                guard FileManager.default.fileExists(atPath: item.directory.appendingPathComponent(item.job.payloadFilename).path) else {
                    throw CaptureError.saveFailed("대기 중인 미디어 원본을 읽을 수 없습니다.")
                }
                unresolved.append(item)
            }
        }
        guard !unresolved.isEmpty else { return identifiers }
        var mutationError: Error?
        try await PHPhotoLibrary.shared().performChanges {
            for item in unresolved {
                let job = item.job
                let directory = item.directory
                let payloadURL = directory.appendingPathComponent(job.payloadFilename)
                let request = PHAssetCreationRequest.forAsset()
                request.creationDate = job.metadataSnapshot?.capturedAt
                request.location = job.metadataSnapshot?.photoLibraryLocation
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = job.originalFilename
                if job.kind == .video {
                    options.shouldMoveFile = false
                    request.addResource(with: .video, fileURL: payloadURL, options: options)
                } else {
                    // The immutable encoded file is already durably staged. Let
                    // Photos import it directly without another full-size heap copy.
                    // Keep it until success so pending-media recovery remains valid.
                    options.shouldMoveFile = false
                    request.addResource(
                        with: job.isDeferredProxy ? .photoProxy : .photo,
                        fileURL: payloadURL,
                        options: options
                    )
                }
                if let pairedVideoFilename = job.pairedVideoFilename {
                    let pairedURL = directory.appendingPathComponent(pairedVideoFilename)
                    let pairedOptions = PHAssetResourceCreationOptions()
                    pairedOptions.originalFilename = pairedVideoFilename
                    pairedOptions.shouldMoveFile = false
                    request.addResource(with: .pairedVideo, fileURL: pairedURL, options: pairedOptions)
                }
                guard let placeholder = request.placeholderForCreatedAsset else {
                    mutationError = CaptureError.saveFailed("미디어 자산 식별자를 만들 수 없습니다.")
                    return
                }
                identifiers[job.id] = placeholder.localIdentifier
            }
        }
        if let mutationError { throw mutationError }
        for item in unresolved {
            guard let identifier = identifiers[item.job.id],
                  PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject != nil else {
                throw CaptureError.saveFailed("미디어의 사진 보관함 저장 결과를 확인할 수 없습니다.")
            }
            if recentPhotoLibraryImports[item.job.id] == nil {
                recentPhotoLibraryImportOrder.append(item.job.id)
            }
            recentPhotoLibraryImports[item.job.id] = identifier
        }
        while recentPhotoLibraryImportOrder.count > 256 {
            recentPhotoLibraryImports.removeValue(forKey: recentPhotoLibraryImportOrder.removeFirst())
        }
        CameraPerformanceProbe.shared.saved(Array(identifiers.values))
        return identifiers
    }

    private func requestPhotoLibraryAuthorizationIfNeeded() async -> PHAuthorizationStatus {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard current == .notDetermined else { return current }
        return await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                continuation.resume(returning: status)
            }
        }
    }

    func resumeAuthorizedPhotoLibraryRecovery() async {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return }
        await retryPendingPhotoLibraryMedia()
    }

    private func handlePhotoLibraryActivation() async {
        await resumeAuthorizedPhotoLibraryRecovery()
    }

    private func retryPendingPhotoLibraryMedia() async {
        guard !isRetryingPendingPhotoLibraryMedia else { return }
        isRetryingPendingPhotoLibraryMedia = true
        defer { isRetryingPendingPhotoLibraryMedia = false }
        let status = await requestPhotoLibraryAuthorizationIfNeeded()
        guard status == .authorized || status == .limited else { return }
        for directory in PendingPhotoLibraryMediaStore.pendingDirectories() {
            guard let job = PendingPhotoLibraryMediaStore.load(directory) else {
                CameraDiagnostics.shared.record("photo_library_pending_invalid", fields: [
                    "directory": directory.lastPathComponent
                ])
                continue
            }
            do {
                _ = try await savePendingPhotoLibraryMedia(
                    job,
                    directory: directory
                )
                PendingPhotoLibraryMediaStore.remove(directory)
                CameraDiagnostics.shared.record("photo_library_pending_completed", fields: [
                    "kind": job.kind.rawValue,
                    "id": job.id
                ])
            } catch {
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "photo_library_pending_retry_failed",
                    fields: ["kind": job.kind.rawValue, "id": job.id]
                )
            }
        }
    }

    private func existingPhotoLibraryIdentifier(
        originalFilename: String,
        capturedAt: Date?
    ) -> String? {
        let options = PHFetchOptions()
        if let capturedAt {
            options.predicate = NSPredicate(
                format: "creationDate >= %@ AND creationDate <= %@",
                capturedAt.addingTimeInterval(-1) as NSDate,
                capturedAt.addingTimeInterval(1) as NSDate
            )
        }
        let assets = PHAsset.fetchAssets(with: options)
        var identifier: String?
        assets.enumerateObjects { asset, _, stop in
            guard PHAssetResource.assetResources(for: asset).contains(where: {
                $0.originalFilename == originalFilename
            }) else { return }
            identifier = asset.localIdentifier
            stop.pointee = true
        }
        return identifier
    }

    private func recordPendingPhotoLibraryMedia(
        _ staged: StagedPhotoLibraryMedia,
        reason: String
    ) {
        CameraDiagnostics.shared.record("photo_library_media_pending", fields: [
            "kind": staged.job.kind.rawValue,
            "id": staged.job.id,
            "directory": staged.directory.path,
            "reason": reason
        ])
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
            } ?? CaptureError.captureFailed("녹화가 시작되기 전에 종료되었습니다.")
            completeMovieStart(.failure(startError), generation: generation)
        }
        guard movieContinuation != nil else {
            if let recordingURL {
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
            result = .failure(CaptureError.captureFailed("동영상 파일이 생성되지 않았습니다."))
        }
        completeMovieRecording(result)
    }

    private func movieRecordingStopTimedOut(generation: UInt64) {
        guard recordingLifecycleGeneration == generation else { return }
        guard movieContinuation != nil else { return }
        CameraDiagnostics.shared.record("recording_stop_timed_out", fields: [
            "timeout_seconds": "30",
            "movie_output_recording": String(movieOutput.isRecording)
        ])
        completeMovieRecording(
            .failure(CaptureError.captureFailed("동영상 녹화 종료 시간이 초과되었습니다."))
        )
    }

    private func movieRecordingStartTimedOut(generation: UInt64) {
        guard recordingLifecycleGeneration == generation else { return }
        guard movieStartContinuation != nil else { return }
        CameraDiagnostics.shared.record("recording_start_timed_out", fields: [
            "timeout_seconds": "10"
        ])
        completeMovieStart(
            .failure(CaptureError.captureFailed("동영상 녹화 시작 시간이 초과되었습니다.")),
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

    private func photoCaptureTimedOut() {
        guard photoContinuation != nil else { return }
        CameraDiagnostics.shared.record("photo_capture_timed_out", fields: [
            "timeout_seconds": "30"
        ])
        completePhotoCapture(
            .failure(CaptureError.captureFailed("사진 촬영 처리 시간이 초과되었습니다."))
        )
    }

    private func cancelPhotoCapture() {
        guard photoContinuation != nil else { return }
        CameraDiagnostics.shared.record("photo_capture_cancelled")
        completePhotoCapture(.failure(CaptureError.cancelled))
    }

    private func completePhotoCapture(_ result: Result<CaptureResult, Error>) {
        guard let continuation = photoContinuation else { return }
        photoContinuation = nil
        photoCaptureTimeoutTask?.cancel()
        photoCaptureTimeoutTask = nil
        photoDelegate = nil
        continuation.resume(with: result)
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

        if settings.mode == .photo, position == .back,
           settings.lensID == nil || devices.first(where: { $0.uniqueID == settings.lensID })?.isVirtualDevice == true {
            let physical = devices.filter {
                !$0.isVirtualDevice && [.builtInWideAngleCamera, .builtInUltraWideCamera,
                                       .builtInTelephotoCamera].contains($0.deviceType)
            }.sorted { $0.displayVideoZoomFactorMultiplier < $1.displayVideoZoomFactorMultiplier }
            if let selected = physical.last(where: {
                Double($0.minAvailableVideoZoomFactor * $0.displayVideoZoomFactorMultiplier)
                    <= settings.zoomFactor + 0.01
            }) ?? physical.first {
                return ResolvedCameraDevice(device: selected)
            }
        }
        if let lensID = settings.lensID,
           let lens = devices.first(where: { $0.uniqueID == lensID }) {
            return ResolvedCameraDevice(device: lens)
        }
        if position == .front {
            let defaultDevice = devices.first(where: { $0.deviceType == .builtInTrueDepthCamera })
                ?? devices.first(where: { $0.deviceType == .builtInWideAngleCamera })
                ?? devices.first
            if settings.lensID == nil,
               settings.singleCameraMode == .video,
               let defaultDevice,
               let resolvedDevice = automaticVideoDevice(
                   for: settings,
                   defaultDevice: defaultDevice,
                   candidates: devices
               ) {
                return resolvedDevice
            }
            return defaultDevice.map { ResolvedCameraDevice(device: $0) }
        }
        let preferredBackTypes: [AVCaptureDevice.DeviceType] = [
            .builtInTripleCamera,
            .builtInDualWideCamera,
            .builtInDualCamera,
            .builtInWideAngleCamera
        ]
        let defaultDevice = preferredBackTypes.lazy
            .compactMap { type in devices.first(where: { $0.deviceType == type }) }
            .first ?? devices.first
        if settings.lensID == nil,
           settings.singleCameraMode == .video,
           let defaultDevice,
           let resolvedDevice = automaticVideoDevice(
               for: settings,
               defaultDevice: defaultDevice,
               candidates: devices
           ) {
            return resolvedDevice
        }
        return defaultDevice.map { ResolvedCameraDevice(device: $0) }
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
        let enhanced = settings.singleCameraMode == .video && settings.enhancedMicrophoneEnabled
        if !enhanced, settings.videoResolution.isAutomatic { return nil }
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
            "reason": enhanced
                ? "automatic_device_missing_enhanced_microphone_format"
                : "automatic_device_missing_exact_format"
        ])
        return ResolvedCameraDevice(
            device: fallback.device,
            videoFormatInventory: fallback.inventory
        )
    }

    private func discoverDevices() -> [AVCaptureDevice] {
        CameraHardwareDiscovery.discoverVideoDevices()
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

private final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    private let settings: ShotGuideCaptureSettings
    private let capturedAt: Date
    private let lensPosition: Float?
    private let focusStackPlan: FocusStackPlan
    private let completion: (Result<CaptureResult, Error>) -> Void
    private var photoData: Data?
    private var metadata: [String: String] = [:]
    private var depthData: Data?
    private var portraitEffectsMatte: Data?
    private var calibrationData: Data?
    private var timestampSeconds: Double = 0
    private var livePhotoURL: URL?
    private var processingError: Error?
    private var didComplete = false

    init(
        settings: ShotGuideCaptureSettings,
        livePhotoURL: URL?,
        capturedAt: Date,
        lensPosition: Float?,
        focusStackPlan: FocusStackPlan,
        completion: @escaping (Result<CaptureResult, Error>) -> Void
    ) {
        self.settings = settings
        self.capturedAt = capturedAt
        self.lensPosition = lensPosition
        self.focusStackPlan = focusStackPlan
        self.livePhotoURL = livePhotoURL
        self.completion = completion
        super.init()
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        if let error {
            processingError = error
            return
        }
        guard let data = photo.fileDataRepresentation() else {
            processingError = CaptureError.captureFailed("사진 데이터가 없습니다.")
            return
        }
        photoData = data
        if photo.isRawPhoto, let pixelBuffer = photo.pixelBuffer {
            let pixelFormat = CVPixelBufferGetPixelFormatType(pixelBuffer)
            metadata["bayerRAW"] = String(AVCapturePhotoOutput.isBayerRAWPixelFormat(pixelFormat))
            metadata["appleProRAW"] = String(AVCapturePhotoOutput.isAppleProRAWPixelFormat(pixelFormat))
            metadata["rawPixelFormat"] = String(pixelFormat)
        }
        timestampSeconds = photo.timestamp.seconds
        let exifOrientation = (photo.metadata[kCGImagePropertyOrientation as String] as? NSNumber)
            .flatMap { CGImagePropertyOrientation(rawValue: $0.uint32Value) }
        if let value = photo.depthData {
            let sourcePixelFormat = CVPixelBufferGetPixelFormatType(value.depthDataMap)
            let orientedDepth = exifOrientation.map(value.applyingExifOrientation) ?? value
            let depthQualityIsUsable = value.depthDataQuality == .high
            metadata["depthDataAccuracy"] = String(describing: value.depthDataAccuracy)
            metadata["depthDataQuality"] = String(describing: value.depthDataQuality)
            metadata["depthDataSourcePixelFormat"] = String(sourcePixelFormat)
            let metricDepth: AVDepthData?
            if orientedDepth.depthDataType == kCVPixelFormatType_DepthFloat32 {
                metricDepth = orientedDepth
            } else if orientedDepth.availableDepthDataTypes.contains(kCVPixelFormatType_DepthFloat32) {
                metricDepth = orientedDepth.converting(
                    toDepthDataType: kCVPixelFormatType_DepthFloat32
                )
            } else {
                metricDepth = nil
            }
            if depthQualityIsUsable,
               let metricDepth,
               let normalized = PhotoDepthMapNormalizer.encode(metricDepth.depthDataMap) {
                depthData = normalized.data
                metadata["depthDataAvailable"] = "true"
                metadata["depthDataDelivered"] = "true"
                metadata["depthDataPixelFormat"] = String(kCVPixelFormatType_DepthFloat32)
                metadata["depthDataEncoding"] = "normalized_metric_depth_png"
                metadata["depthDataNearMeters"] = String(normalized.nearDepthMeters)
                metadata["depthDataFarMeters"] = String(normalized.farDepthMeters)
                metadata["depthDataValidPixelRatio"] = String(normalized.validPixelRatio)
            } else {
                metadata["depthDataAvailable"] = "false"
                metadata["depthDataDelivered"] = "true"
                if !depthQualityIsUsable {
                    metadata["depthDataEncoding"] = "quality_low_vision_fallback"
                } else {
                    metadata["depthDataEncoding"] = metricDepth == nil
                        ? "depth_float32_conversion_unsupported"
                        : "normalization_failed"
                }
            }
        } else {
            metadata["depthDataAvailable"] = "false"
            metadata["depthDataDelivered"] = "false"
        }
        if let value = photo.portraitEffectsMatte {
            let orientedMatte = exifOrientation.map(value.applyingExifOrientation) ?? value
            portraitEffectsMatte = auxiliaryImageData(from: orientedMatte.mattingImage)
            // PORFIX1003: report the mask actually serialized for processing.
            metadata["portraitEffectsMatteAvailable"] = String(portraitEffectsMatte != nil)
        } else {
            metadata["portraitEffectsMatteAvailable"] = "false"
        }
        if let value = photo.cameraCalibrationData {
            calibrationData = try? NSKeyedArchiver.archivedData(
                withRootObject: value,
                requiringSecureCoding: false
            )
            metadata["calibrationDataAvailable"] = "true"
        } else {
            metadata["calibrationDataAvailable"] = "false"
        }
        for (key, value) in photo.metadata {
            metadata[key] = String(describing: value)
        }
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingLivePhotoToMovieFileAt outputFileURL: URL,
        duration: CMTime,
        photoDisplayTime: CMTime,
        resolvedSettings: AVCaptureResolvedPhotoSettings,
        error: Error?
    ) {
        if let error {
            processingError = error
        } else {
            livePhotoURL = outputFileURL
        }
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishCapturingDeferredPhotoProxy deferredPhotoProxy: AVCaptureDeferredPhotoProxy?,
        error: Error?
    ) {
        if let error {
            processingError = error
            return
        }
        guard let data = deferredPhotoProxy?.fileDataRepresentation() else {
            processingError = CaptureError.captureFailed("지연 처리 사진 데이터가 없습니다.")
            return
        }
        photoData = data
        metadata["resourceType"] = "photoProxy"
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
        error: Error?
    ) {
        guard !didComplete else { return }
        didComplete = true
        if let error = error ?? processingError {
            completion(.failure(CaptureError.captureFailed(error.localizedDescription)))
            return
        }
        guard let photoData else {
            completion(.failure(CaptureError.captureFailed("사진 데이터가 없습니다.")))
            return
        }
        var resultMetadata = metadata
        resultMetadata["captureTimestampSeconds"] = String(timestampSeconds)
        resultMetadata["rawPhotoDimensions"] = "\(resolvedSettings.rawPhotoDimensions.width)x\(resolvedSettings.rawPhotoDimensions.height)"
        resultMetadata["focusStackFrameCountRecommended"] = String(focusStackPlan.frameCount)
        resultMetadata["focusStackCaptureExecuted"] = "false"
        if let lensPosition {
            resultMetadata["lensPosition"] = String(lensPosition)
        }
        let payload = PhotoCapturePayload(
            imageData: photoData,
            depthData: depthData,
            portraitEffectsMatte: portraitEffectsMatte,
            calibrationData: calibrationData,
            timestampSeconds: timestampSeconds,
            capturedAt: capturedAt,
            lensPosition: lensPosition,
            focusStackPlan: focusStackPlan
        )
        completion(.success(CaptureResult(
            kind: .photo,
            data: photoData,
            pairedVideoURL: livePhotoURL,
            mode: settings.mode,
            capturedAt: capturedAt,
            metadata: resultMetadata,
            photoPayload: payload
        )))
    }

    private func auxiliaryImageData(from pixelBuffer: CVPixelBuffer) -> Data? {
        let context = CIContext(options: [.cacheIntermediates: false])
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        guard let cgImage = context.createCGImage(image, from: image.extent) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, cgImage, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}

private final class CameraVideoDataMultiplexer: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let diagnosticLabel: String
    init(diagnosticLabel: String = "capture") { self.diagnosticLabel = diagnosticLabel; super.init() }
    private let lock = NSLock()
    private var sink: AVCaptureVideoDataOutputSampleBufferDelegate?
    private var sinkGeneration: CaptureGeneration?
    private var sinkRevision: UInt64 = 0
    private var sinkEarliestHostTime: TimeInterval = 0
    private var recorder: TimeLapseRecordingCoordinator?
    private var enhancedRecorder: EnhancedMicrophoneRecorder?
    private var horizonProcessor: HorizonLockFrameProcessor?
    private var horizonSink: HorizonLockMediaSink?
    private var horizonTransformObserver: (@Sendable (HorizonLockTransform) -> Void)?

    /// How far behind the host clock the frames arrive, sampled periodically.
    ///
    /// The recording's video track is `lastPTS - firstPTS` long, so its length
    /// only matches wall time when the frames arrive at the cadence the camera
    /// stamped on them. Sampling the staleness during *preview* as well as
    /// during recording separates a pipeline that always runs N frames deep
    /// (preview and recording show the same staleness, so the head of every
    /// take is footage captured before the record button) from a staleness
    /// that only appears at record time (a burst released by the format
    /// switch), which need different fixes.
    private var videoClock: CMClock?
    private var deliveryFrameCount = 0
    private var lagSamplesEmitted = 0

    func setVideoClock(_ clock: CMClock?) {
        lock.withLock { videoClock = clock }
    }

    func setEnhancedRecorder(_ recorder: EnhancedMicrophoneRecorder?) {
        lock.withLock { enhancedRecorder = recorder }
    }

    func setHorizonLock(
        processor: HorizonLockFrameProcessor?,
        sink: HorizonLockMediaSink?,
        transformObserver: (@Sendable (HorizonLockTransform) -> Void)?
    ) {
        lock.withLock {
            horizonProcessor = processor
            horizonSink = sink
            horizonTransformObserver = transformObserver
        }
    }

    func setHorizonTransformObserver(
        _ observer: (@Sendable (HorizonLockTransform) -> Void)?
    ) {
        lock.withLock { horizonTransformObserver = observer }
    }

    func setSink(_ sink: AVCaptureVideoDataOutputSampleBufferDelegate?, generation: CaptureGeneration? = nil) {
        lock.lock()
        if self.sink !== sink || sinkGeneration != generation {
            sinkRevision &+= 1
            sinkEarliestHostTime = ProcessInfo.processInfo.systemUptime
        }
        self.sink = sink
        sinkGeneration = generation
        lock.unlock()
    }

    func attach(_ recorder: TimeLapseRecordingCoordinator) {
        lock.lock()
        self.recorder = recorder
        lock.unlock()
    }

    func detach(_ recorder: TimeLapseRecordingCoordinator) {
        lock.lock()
        if self.recorder === recorder { self.recorder = nil }
        lock.unlock()
    }

    func detachAll() {
        lock.lock()
        recorder = nil
        enhancedRecorder = nil
        horizonProcessor = nil
        horizonSink = nil
        horizonTransformObserver = nil
        lock.unlock()
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        lock.lock()
        let sink = self.sink
        let sinkRevision = self.sinkRevision
        let earliest = sinkEarliestHostTime
        let clock = videoClock
        let recorder = self.recorder
        let enhancedRecorder = self.enhancedRecorder
        let horizonProcessor = self.horizonProcessor
        let horizonSink = self.horizonSink
        let horizonTransformObserver = self.horizonTransformObserver
        lock.unlock()
        if CameraPerformanceProbe.enabled { CameraPerformanceProbe.shared.frame(sampleBuffer) }
        sampleDeliveryLag(of: sampleBuffer)
        let deliveredSampleBuffer: CMSampleBuffer
        if let horizonProcessor {
            guard let frame = horizonProcessor.process(sampleBuffer) else { return }
            deliveredSampleBuffer = frame.sampleBuffer
            deliverPreview(sink, revision: sinkRevision, earliest: earliest, clock: clock,
                output: output, sample: deliveredSampleBuffer, connection: connection)
            horizonTransformObserver?(frame.transform)
            horizonSink?.appendVideo(deliveredSampleBuffer)
            recorder?.append(deliveredSampleBuffer)
        } else {
            deliveredSampleBuffer = sampleBuffer
            deliverPreview(sink, revision: sinkRevision, earliest: earliest, clock: clock,
                output: output, sample: deliveredSampleBuffer, connection: connection)
            recorder?.append(deliveredSampleBuffer)
            enhancedRecorder?.appendVideo(deliveredSampleBuffer)
        }
    }

    // ACTLAT1006: queued samples from a retired binding cannot populate the
    // next preview. Recording receives every sample independently of this gate.
    private func deliverPreview(_ sink: AVCaptureVideoDataOutputSampleBufferDelegate?, revision: UInt64,
                                earliest: TimeInterval, clock: CMClock?, output: AVCaptureOutput,
                                sample: CMSampleBuffer, connection: AVCaptureConnection) {
        guard let sink, lock.withLock({ sinkRevision == revision }) else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sample)
        let host = clock.map { CMSyncConvertTime(pts, from: $0, to: CMClockGetHostTimeClock()) } ?? pts
        guard host.isNumeric, host.seconds >= earliest else { return }
        sink.captureOutput?(output, didOutput: sample, from: connection)
    }

    /// Records how old the frame being forwarded is, every 30th frame.
    ///
    /// Negative `staleness_ms` means the frame was captured before it reached
    /// this delegate. A steady value is a pipeline that runs at a fixed depth;
    /// a value that only grows around the record button points at the format
    /// switch instead.
    private func sampleDeliveryLag(of sampleBuffer: CMSampleBuffer) {
        deliveryFrameCount += 1
        guard deliveryFrameCount % 30 == 0, lagSamplesEmitted < 240 else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard pts.isNumeric else { return }
        lock.lock()
        let clock = videoClock
        let recording = enhancedRecorder != nil
        lock.unlock()
        let converted = clock.map { CMSyncConvertTime(pts, from: $0, to: CMClockGetHostTimeClock()) } ?? pts
        guard converted.isNumeric else { return }
        lagSamplesEmitted += 1
        CameraDiagnostics.shared.record("video_delivery_lag", fields: [
            "path": diagnosticLabel,
            // Raw and converted side by side: if they agree the video really is
            // that far behind, if only the converted value is large then the
            // conversion (not the pipeline) is what is off.
            "raw_staleness_ms": String(
                format: "%.1f",
                (pts.seconds - CMClockGetTime(CMClockGetHostTimeClock()).seconds) * 1000
            ),
            "staleness_ms": String(
                format: "%.1f",
                (converted.seconds - CMClockGetTime(CMClockGetHostTimeClock()).seconds) * 1000
            ),
            "recording": recording ? "1" : "0",
            "frame_index": String(deliveryFrameCount)
        ])
    }
}


private final class CinematicMetadataMonitor: NSObject, AVCaptureMetadataOutputObjectsDelegate {
    private let continuation: AsyncStream<[CinematicSubject]>.Continuation
    private let lock = NSLock()
    private var currentObjectIDs: Set<Int> = []
    private var lastUpdateUptime: TimeInterval = 0

    init(continuation: AsyncStream<[CinematicSubject]>.Continuation) {
        self.continuation = continuation
        super.init()
    }

    deinit {
        continuation.finish()
    }

    func contains(objectID: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return ProcessInfo.processInfo.systemUptime - lastUpdateUptime < 1
            && currentObjectIDs.contains(objectID)
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        let subjects: [CinematicSubject] = metadataObjects.compactMap { object -> CinematicSubject? in
            guard object.objectID >= 0, !object.bounds.isEmpty else { return nil }
            let focusMode = switch object.cinematicVideoFocusMode {
            case .none: "none"
            case .strong: "strong"
            case .weak: "weak"
            @unknown default: "unknown"
            }
            return CinematicSubject(
                objectID: object.objectID,
                groupID: object.groupID,
                bounds: object.bounds,
                type: object.type.rawValue,
                focusMode: focusMode,
                isFixedFocus: object.isFixedFocus
            )
        }
        lock.lock()
        currentObjectIDs = Set(subjects.map { $0.objectID })
        lastUpdateUptime = ProcessInfo.processInfo.systemUptime
        lock.unlock()
        continuation.yield(subjects)
    }
}

private final class EnhancedMicrophoneAudioDelegate: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    let routeID: String
    private let label: String
    private var meter: AudioWaveformMeter?
    private var generation: AudioWaveformMeter.Generation?
    private let lock = NSLock()
    private var recorder: EnhancedMicrophoneRecorder?
    private var horizonSink: HorizonLockMediaSink?
    private var enabled = true
    private var external = false
    private var lastSampleUptime: TimeInterval = 0

    init(routeID: String, label: String, meter: AudioWaveformMeter?) {
        self.routeID = routeID
        self.label = label
        self.meter = meter
        generation = meter?.currentGeneration()
    }

    func setRecorder(_ recorder: EnhancedMicrophoneRecorder?) {
        lock.withLock { self.recorder = recorder }
    }

    func setHorizonLockSink(_ sink: HorizonLockMediaSink?) {
        lock.withLock { horizonSink = sink }
    }

    func setMeter(_ meter: AudioWaveformMeter) {
        lock.withLock {
            self.meter = meter
            self.generation = meter.currentGeneration()
        }
    }

    func setExternal(_ external: Bool, enabled: Bool) {
        lock.withLock {
            if self.external != external || self.enabled != enabled {
                lastSampleUptime = 0
            }
            self.external = external
            self.enabled = enabled
        }
    }

    func liveRouteID(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> String? {
        lock.withLock {
            guard enabled, lastSampleUptime > 0, now - lastSampleUptime < 1 else { return nil }
            return external ? "enhanced.external" : routeID
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let state = lock.withLock {
            if enabled { lastSampleUptime = ProcessInfo.processInfo.systemUptime }
            return (recorder, horizonSink, enabled, external, meter, generation)
        }
        guard state.2 else { return }
        let id = state.3 ? "enhanced.external" : routeID
        state.4?.consume(sampleBuffer, routeID: id, label: state.3 ? "External" : label,
                       generation: state.5)
        state.0?.appendAudio(sampleBuffer, routeID: id)
        state.1?.appendAudio(sampleBuffer, routeID: id)
    }
}

private final class AudioWaveformSampleBufferDelegate: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let meter: AudioWaveformMeter
    private let generation: AudioWaveformMeter.Generation
    private let routeID: String
    private let label: String
    private let isShared: Bool

    init(meter: AudioWaveformMeter, routeID: String, label: String, isShared: Bool) {
        self.meter = meter
        generation = meter.currentGeneration()
        self.routeID = routeID
        self.label = label
        self.isShared = isShared
        super.init()
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        meter.consume(
            sampleBuffer,
            routeID: routeID,
            label: label,
            isShared: isShared,
            generation: generation
        )
    }
}

private final class MovieRecordingDelegate: NSObject, AVCaptureFileOutputRecordingDelegate {
    private let didStart: (CMTime) -> Void
    private let didFinish: (URL?, Error?) -> Void

    init(
        didStart: @escaping (CMTime) -> Void,
        didFinish: @escaping (URL?, Error?) -> Void
    ) {
        self.didStart = didStart
        self.didFinish = didFinish
        super.init()
    }

    func fileOutput(
        _ output: AVCaptureFileOutput,
        didStartRecordingTo outputFileURL: URL,
        startPTS: CMTime,
        from connections: [AVCaptureConnection]
    ) {
        didStart(startPTS)
    }

    func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection],
        error: Error?
    ) {
        didFinish(outputFileURL, error)
    }
}
