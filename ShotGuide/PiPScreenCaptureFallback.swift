#if !targetEnvironment(simulator)
@preconcurrency import AVFoundation
@preconcurrency import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import CameraCore
import CameraHardwareKit
import CameraQualityRender
import MultiCameraModes
import ScreenCaptureKit
import Metal
import VideoToolbox

/// RTPIPH1006: records the already-composited current-app preview only when its
/// captured pixels meet the selected native movie contract. The two camera
/// originals remain the recovery source whenever this candidate fails.
final class PiPScreenCaptureFallback: NSObject, RealtimePiPRecordingSink, @unchecked Sendable {
    private struct ScreenFrame {
        let pixelBuffer: CVPixelBuffer
        let presentationSeconds: Double
        let bytes: Int
    }

    private struct MainFrame {
        let presentationSeconds: Double
    }

    private struct PendingVideo {
        let pixelBuffer: CVPixelBuffer
        let presentationTime: CMTime
        let seconds: Double
    }

    private struct PendingAudio {
        let sampleBuffer: CMSampleBuffer
        let bytes: Int
    }

    private enum ScreenCaptureFailure: Error, LocalizedError {
        case unavailableOnIOS26
        case invalidRequest
        case pickerTimedOut
        case streamStartTimedOut
        case pickerCancelled
        case pickerUnavailable
        case invalidCaptureGeometry
        case sourcePTSNotHostClock
        case unusableFrameStatus(String)
        case invalidFrame
        case unverifiedColor
        case blankCameraSurface
        case cadenceMismatch
        case audioMissing
        case writerUnavailable(String)
        case writerBackpressure
        case cancelled

        var errorDescription: String? {
            switch self {
            case .unavailableOnIOS26: "screen_capture_unsupported_ios26"
            case .invalidRequest: "screen_capture_invalid_request"
            case .pickerTimedOut: "screen_capture_picker_timeout"
            case .streamStartTimedOut: "screen_capture_stream_start_timeout"
            case .pickerCancelled: "screen_capture_picker_cancelled"
            case .pickerUnavailable: "screen_capture_picker_unavailable"
            case .invalidCaptureGeometry: "screen_capture_invalid_capture_geometry"
            case .sourcePTSNotHostClock: "screen_capture_pts_not_host_clock"
            case .unusableFrameStatus(let reason): "screen_capture_frame_\(reason)"
            case .invalidFrame: "screen_capture_invalid_frame"
            case .unverifiedColor: "screen_capture_color_contract_unverified"
            case .blankCameraSurface: "screen_capture_camera_surface_blank"
            case .cadenceMismatch: "screen_capture_cadence_mismatch"
            case .audioMissing: "screen_capture_selected_audio_missing_or_unpaired"
            case .writerUnavailable(let message): "screen_capture_writer_unavailable:\(message)"
            case .writerBackpressure: "screen_capture_writer_backpressure"
            case .cancelled: "screen_capture_cancelled"
            }
        }
    }

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "com.taption.shotguide.multicam.screen-pip", qos: .userInitiated)
    private let outputURL: URL
    private let region: PiPScreenCaptureRegion
    private let mainSide: DualCaptureCameraSide
    private let mainAudioRouteID: String?
    private let outputSize: CGSize
    private let selectedFrameRate: Double
    private let codec: AVVideoCodecType
    private let bitrate: Int
    private let metadata: [AVMetadataItem]
    private let captureWidth: Int
    private let captureHeight: Int
    private let captureContentRect: CGRect
    private let captureScale: CGFloat
    private let renderContext: CIContext
    private let colorSpace: CGColorSpace
    private let maximumInFlightCallbacks = 24
    private let maximumRetainedBytes = 96 * 1024 * 1024
    private let maximumQueuedScreenFrames = 120
    private let maximumPendingVideoFrames = 8
    private let maximumPendingAudioSamples = 96

    private var streamStorage: AnyObject?
    @available(iOS 27.0, *) private var stream: SCStream? {
        get { streamStorage as? SCStream }
        set { streamStorage = newValue }
    }
    private var acceptingSamples = true
    private var inFlightCallbacks = 0
    private var retainedBytes = 0
    private var storedFailure: String?
    private var outputOwned = false
    private var finishStarted = false
    private var finished = false
    private var writerFinishStarted = false
    private var finishContinuation: CheckedContinuation<URL?, Never>?

    // All fields below are confined to queue.
    private var screenFrames: [ScreenFrame] = []
    private var screenFramesBytes = 0
    private var mainFrames: [MainFrame] = []
    private var firstNativeSeconds: Double?
    private var lastNativeSeconds: Double?
    private var lastScreenSeconds: Double?
    private var lastSelectedScreenSeconds: Double?
    private var firstScreenSeconds: Double?
    private var screenCallbackCount = 0
    private var nativeMainCallbackCount = 0
    private var selectedFrameCount = 0
    private var maximumSelectedGap = 0.0
    private var previousSelectedSeconds: Double?
    private var firstSelectedSeconds: Double?
    private var observedPixelFormat: String?
    private var observedColorDescription: String?
    private var observedOrientation = "unavailable"
    private var observedCaptureSize: CGSize?
    private var observedCropSize: CGSize?
    private var audioSamples: [PendingAudio] = []
    private var audioSamplesBytes = 0
    private var firstAudioSeconds: Double?
    private var lastAudioEndSeconds: Double?
    private var appendedAudioSampleCount = 0
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    /// AUDIT1113 (B2): no valid writer setting for the microphone format; the PiP is silent.
    private var audioSettingsUnavailable = false
    private var pixelAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var pendingVideo: [PendingVideo] = []
    private var pendingVideoBytes = 0
    private var pendingWriterAudio: [PendingAudio] = []
    private var pendingWriterAudioBytes = 0
    private var writerDrainScheduled = false
    private var pendingVideoDrainScheduled = false
    private var drainingAtEnd = false
    private var finishTimeoutScheduled = false

    private init(outputURL: URL, region: PiPScreenCaptureRegion, mainSide: DualCaptureCameraSide,
                 mainAudioRouteID: String?, outputSize: CGSize, frameRate: Double,
                 codec: AVVideoCodecType, bitrate: Int, metadata: [AVMetadataItem],
                 captureWidth: Int, captureHeight: Int, contentRect: CGRect, scale: CGFloat) {
        self.outputURL = outputURL
        self.region = region
        self.mainSide = mainSide
        self.mainAudioRouteID = mainAudioRouteID
        self.outputSize = outputSize
        selectedFrameRate = frameRate
        self.codec = codec
        self.bitrate = bitrate
        self.metadata = metadata
        self.captureWidth = captureWidth
        self.captureHeight = captureHeight
        captureContentRect = contentRect
        captureScale = scale
        // STABOPT1214 (W2 S6): reuse shared realtime CIContext.
        renderContext = CameraGPUResources.context(.realtime)
        colorSpace = CGColorSpace(name: CGColorSpace.itur_709) ?? CGColorSpaceCreateDeviceRGB()
        super.init()
    }

    /// RTPIPH1006: the system picker is a required user authorization step.
    /// The stream is armed here; recording time still begins at native main PTS.
    @MainActor
    static func prepare(outputURL: URL, region: PiPScreenCaptureRegion, mainSide: DualCaptureCameraSide,
                        mainAudioRouteID: String?, outputSize: CGSize, frameRate: Double,
                        codec: AVVideoCodecType, bitrate: Int, metadata: [AVMetadataItem]) async throws -> PiPScreenCaptureFallback {
        guard #available(iOS 27.0, *) else { throw ScreenCaptureFailure.unavailableOnIOS26 }
        guard outputSize.width.isFinite, outputSize.height.isFinite,
              outputSize.width >= 2, outputSize.height >= 2,
              frameRate.isFinite, frameRate > 0, bitrate > 0,
              outputSize.width.rounded() == outputSize.width,
              outputSize.height.rounded() == outputSize.height,
              codec == .h264 || codec == .hevc,
              !FileManager.default.fileExists(atPath: outputURL.path),
              region.rectInScreenPoints.width > 0, region.rectInScreenPoints.height > 0,
              region.screenSizeInPoints.width > 0, region.screenSizeInPoints.height > 0,
              region.nativeScale.isFinite, region.nativeScale > 0 else {
            throw ScreenCaptureFailure.invalidRequest
        }
        let screenRect = CGRect(origin: .zero, size: region.screenSizeInPoints)
        let nativeSize = CGSize(width: region.screenSizeInPoints.width * region.nativeScale,
                                height: region.screenSizeInPoints.height * region.nativeScale)
        _ = try ScreenPiPQualityPolicy.pixelCrop(region: region.rectInScreenPoints,
            contentRect: screenRect, capturedSize: nativeSize, outputSize: outputSize)

        let picker = SCContentSharingPicker.shared
        guard picker.isAvailable else { throw ScreenCaptureFailure.pickerUnavailable }
        let priorPickerActive = picker.isActive
        let waiter = CurrentApplicationPickerWaiter()
        picker.add(waiter)
        picker.isActive = true
        defer {
            picker.remove(waiter)
            picker.isActive = priorPickerActive
        }
        let filter = try await waiter.select(using: picker)

        let scale = CGFloat(filter.pointPixelScale)
        guard scale.isFinite, scale > 0,
              abs(scale - region.nativeScale) <= 0.01,
              filter.contentRect.width > 0, filter.contentRect.height > 0 else {
            throw ScreenCaptureFailure.invalidCaptureGeometry
        }
        let width = Int((filter.contentRect.width * scale).rounded())
        let height = Int((filter.contentRect.height * scale).rounded())
        guard CGFloat(width) >= outputSize.width, CGFloat(height) >= outputSize.height else {
            throw ScreenPiPQualityPolicy.Failure.rasterBelowSelection
        }
        let captureSize = CGSize(width: width, height: height)
        let localRegion = region.rectInScreenPoints.offsetBy(dx: -filter.contentRect.minX,
                                                              dy: -filter.contentRect.minY)
        _ = try ScreenPiPQualityPolicy.pixelCrop(region: localRegion, contentRect: CGRect(origin: .zero,
            size: filter.contentRect.size), capturedSize: captureSize, outputSize: outputSize)

        let fallback = PiPScreenCaptureFallback(outputURL: outputURL, region: region, mainSide: mainSide,
            mainAudioRouteID: mainAudioRouteID, outputSize: outputSize, frameRate: frameRate,
            codec: codec, bitrate: bitrate, metadata: metadata, captureWidth: width,
            captureHeight: height, contentRect: filter.contentRect, scale: scale)
        let configuration = SCStreamConfiguration()
        configuration.width = width
        configuration.height = height
        configuration.captureDynamicRange = .SDR
        let stream = SCStream(filter: filter, configuration: configuration, delegate: fallback)
        fallback.stream = stream
        do {
            try stream.addStreamOutput(fallback, type: .screen,
                sampleHandlerQueue: DispatchQueue(label: "com.taption.shotguide.multicam.screen-pip-callback"))
            try await Self.start(stream, owner: fallback, timeout: .seconds(30))
            return fallback
        } catch {
            await fallback.stopAndDiscard()
            throw error
        }
    }

    var failureReason: String? {
        lock.lock(); defer { lock.unlock() }
        return storedFailure
    }

    var hostStartSeconds: Double? {
        queue.sync { firstNativeSeconds }
    }

    var readback: [String: String] {
        queue.sync {
            ["renderer": "core_image_\(MTLCreateSystemDefaultDevice() == nil ? "cpu" : "metal")",
             "hardware_encoder": "unverified",
             "capture_api": "ScreenCaptureKit_current_application",
             "capture_raster": "\(observedCaptureSize?.width ?? 0)x\(observedCaptureSize?.height ?? 0)",
             "crop_raster": "\(observedCropSize?.width ?? 0)x\(observedCropSize?.height ?? 0)",
             "pixel_format": observedPixelFormat ?? "unavailable",
             "color": observedColorDescription ?? "unavailable",
             "capture_orientation": observedOrientation,
             "codec": codec.rawValue,
             "selected_fps": String(selectedFrameRate),
             "screen_callback_fps": screenCallbackFPS,
             "selected_frames": String(selectedFrameCount),
             "native_main_frames": String(nativeMainCallbackCount),
             "audio_samples": String(appendedAudioSampleCount),
             "maximum_selected_gap_seconds": String(maximumSelectedGap),
             "source_epoch_seconds": String(firstNativeSeconds ?? 0)]
        }
    }

    func enqueueVideo(_ sampleBuffer: CMSampleBuffer, side: DualCaptureCameraSide) {
        guard side == mainSide else { return }
        let bytes = Self.sampleByteEstimate(sampleBuffer)
        admit(sampleBuffer, byteCount: bytes) { [self] sample in processNativeMain(sample) }
    }

    func enqueueAudio(_ sampleBuffer: CMSampleBuffer, routeID: String) {
        guard routeID == mainAudioRouteID, mainAudioRouteID != nil else { return }
        let bytes = max(1, CMSampleBufferGetTotalSampleSize(sampleBuffer))
        admit(sampleBuffer, byteCount: bytes) { [self] sample in processAudio(sample) }
    }

    func finish() async -> URL? {
        let start = beginFinish()
        guard start.started else { return nil }
        let capture = start.capture
        return await withCheckedContinuation { continuation in
            queue.async { self.finishContinuation = continuation }
            Task { [weak self] in
                guard let self else { return }
                if #available(iOS 27.0, *), let capture = capture as? SCStream {
                    await Self.stop(capture, timeout: .seconds(5))
                }
                self.queue.async {
                    self.processAvailablePairs(endOfStream: true)
                    self.finishOnQueue()
                }
            }
        }
    }

    func cancel() {
        lock.lock()
        acceptingSamples = false
        let capture: AnyObject?
        if #available(iOS 27.0, *) { capture = stream } else { capture = nil }
        lock.unlock()
        Task { [weak self] in
            if #available(iOS 27.0, *), let capture = capture as? SCStream {
                await Self.stop(capture, timeout: .seconds(5))
            }
            self?.queue.async { self?.failOnQueue(ScreenCaptureFailure.cancelled) }
        }
    }

    @available(iOS 27.0, *)
    fileprivate func receive(_ sampleBuffer: CMSampleBuffer, ofType type: SCStreamOutputType) {
        guard type == .screen else { return }
        let bytes = Self.sampleByteEstimate(sampleBuffer)
        admit(sampleBuffer, byteCount: bytes) { [self] sample in processScreen(sample) }
    }

    fileprivate func streamStopped(_ error: Error) {
        lock.lock()
        if storedFailure == nil { storedFailure = "screen_capture_stream_stopped:\(error.localizedDescription)" }
        lock.unlock()
        queue.async { [self] in failOnQueue(error) }
    }

    private func admit(_ sample: CMSampleBuffer, byteCount: Int, process: @escaping (CMSampleBuffer) -> Void) {
        lock.lock()
        guard acceptingSamples, storedFailure == nil else { lock.unlock(); return }
        guard inFlightCallbacks < maximumInFlightCallbacks,
              byteCount > 0, byteCount <= maximumRetainedBytes,
              retainedBytes <= maximumRetainedBytes - byteCount else {
            storedFailure = ScreenCaptureFailure.writerBackpressure.localizedDescription
            lock.unlock()
            queue.async { [self] in failOnQueue(ScreenCaptureFailure.writerBackpressure) }
            return
        }
        inFlightCallbacks += 1
        retainedBytes += byteCount
        lock.unlock()
        queue.async { [self] in
            defer { self.releaseAdmission(byteCount) }
            guard self.failureReason == nil, !self.finished else { return }
            process(sample)
        }
    }

    private func releaseAdmission(_ byteCount: Int) {
        lock.lock()
        inFlightCallbacks = max(0, inFlightCallbacks - 1)
        retainedBytes = max(0, retainedBytes - byteCount)
        lock.unlock()
    }

    private func beginFinish() -> (started: Bool, capture: AnyObject?) {
        lock.lock(); defer { lock.unlock() }
        guard !finishStarted else { return (false, nil) }
        finishStarted = true
        acceptingSamples = false
        if #available(iOS 27.0, *) { return (true, stream) }
        return (true, nil)
    }

    private func closeAdmission() {
        lock.lock(); acceptingSamples = false; lock.unlock()
    }

    @available(iOS 27.0, *)
    private func processScreen(_ sample: CMSampleBuffer) {
        guard failureReason == nil,
              let imageBuffer = CMSampleBufferGetImageBuffer(sample) else {
            failOnQueue(ScreenCaptureFailure.invalidFrame); return
        }
        let pts = CMSampleBufferGetPresentationTimeStamp(sample)
        guard pts.isNumeric, pts.seconds.isFinite,
              abs(CMClockGetTime(CMClockGetHostTimeClock()).seconds - pts.seconds) <= 1 else {
            failOnQueue(ScreenCaptureFailure.sourcePTSNotHostClock); return
        }
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let attachment = attachments.first,
              let statusNumber = attachment[.status] as? NSNumber,
              let status = SCFrameStatus(rawValue: statusNumber.intValue) else {
            failOnQueue(ScreenCaptureFailure.invalidFrame); return
        }
        if status == .started, firstNativeSeconds == nil { return }
        guard status == .complete else {
            let reason = status == .blank ? "blank" : status == .idle ? "idle" : status == .suspended ? "suspended" : "started_or_stopped"
            failOnQueue(ScreenCaptureFailure.unusableFrameStatus(reason)); return
        }
        let pixelFormat = CVPixelBufferGetPixelFormatType(imageBuffer)
        guard pixelFormat == kCVPixelFormatType_32BGRA
                || pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                || pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange else {
            failOnQueue(ScreenCaptureFailure.unverifiedColor); return
        }
        var colorDescription = ""
        guard Self.hasSupportedSDRColor(imageBuffer, formatDescription: CMSampleBufferGetFormatDescription(sample),
                                        description: &colorDescription) else {
            failOnQueue(ScreenCaptureFailure.unverifiedColor); return
        }
        guard let contentRect = attachment[.contentRect] as? CGRect,
              let screenRect = attachment[.screenRect] as? CGRect,
              let scaleNumber = attachment[.scaleFactor] as? NSNumber,
              let orientationNumber = attachment[.videoOrientation] as? NSNumber else {
            failOnQueue(ScreenCaptureFailure.invalidCaptureGeometry); return
        }
        guard orientationNumber.uint32Value == CGImagePropertyOrientation.up.rawValue else {
            failOnQueue(ScreenCaptureFailure.invalidCaptureGeometry); return
        }
        let scale = CGFloat(scaleNumber.doubleValue)
        let capturedSize = CGSize(width: CVPixelBufferGetWidth(imageBuffer), height: CVPixelBufferGetHeight(imageBuffer))
        guard abs(scale - captureScale) <= 0.01,
              abs(capturedSize.width - CGFloat(captureWidth)) <= 2,
              abs(capturedSize.height - CGFloat(captureHeight)) <= 2,
              abs(contentRect.width - captureContentRect.width) <= 2,
              abs(contentRect.height - captureContentRect.height) <= 2 else {
            failOnQueue(ScreenCaptureFailure.invalidCaptureGeometry); return
        }
        let localRegion = region.rectInScreenPoints.offsetBy(dx: -screenRect.minX + contentRect.minX,
                                                              dy: -screenRect.minY + contentRect.minY)
        let crop: CGRect
        do {
            crop = try ScreenPiPQualityPolicy.pixelCrop(region: localRegion, contentRect: contentRect,
                capturedSize: capturedSize, outputSize: outputSize)
        } catch {
            failOnQueue(error); return
        }
        if let lastScreenSeconds, pts.seconds <= lastScreenSeconds + 0.000_001 {
            failOnQueue(ScreenCaptureFailure.unusableFrameStatus("pts_regression")); return
        }
        lastScreenSeconds = pts.seconds
        firstScreenSeconds = firstScreenSeconds ?? pts.seconds
        screenCallbackCount += 1
        observedCaptureSize = capturedSize
        observedCropSize = crop.size
        observedPixelFormat = String(format: "0x%08x", pixelFormat)
        observedColorDescription = colorDescription
        observedOrientation = "up"
        guard !isBlank(imageBuffer, crop: crop) else {
            failOnQueue(ScreenCaptureFailure.blankCameraSurface); return
        }
        guard let croppedBuffer = renderCrop(imageBuffer, crop: crop) else {
            failOnQueue(ScreenCaptureFailure.invalidFrame); return
        }
        let queuedBytes = CVPixelBufferGetBytesPerRow(croppedBuffer) * CVPixelBufferGetHeight(croppedBuffer)
        guard queuedBytes <= maximumRetainedBytes - screenFramesBytes else {
            failOnQueue(ScreenCaptureFailure.writerBackpressure); return
        }
        let queued = ScreenFrame(pixelBuffer: croppedBuffer, presentationSeconds: pts.seconds, bytes: queuedBytes)
        screenFrames.append(queued)
        screenFramesBytes += queuedBytes
        if firstNativeSeconds == nil { discardScreenFrames(count: max(0, screenFrames.count - 3)) }
        if screenFrames.count > maximumQueuedScreenFrames {
            failOnQueue(ScreenCaptureFailure.writerBackpressure); return
        }
        processAvailablePairs()
    }

    private func processNativeMain(_ sample: CMSampleBuffer) {
        guard CMSampleBufferGetImageBuffer(sample) != nil else {
            failOnQueue(ScreenCaptureFailure.invalidFrame); return
        }
        let pts = CMSampleBufferGetPresentationTimeStamp(sample)
        guard pts.isNumeric, pts.seconds.isFinite,
              abs(CMClockGetTime(CMClockGetHostTimeClock()).seconds - pts.seconds) <= 1 else {
            failOnQueue(ScreenCaptureFailure.sourcePTSNotHostClock); return
        }
        if let lastNativeSeconds, pts.seconds <= lastNativeSeconds + 0.000_001 {
            failOnQueue(ScreenCaptureFailure.unusableFrameStatus("native_pts_regression")); return
        }
        firstNativeSeconds = firstNativeSeconds ?? pts.seconds
        lastNativeSeconds = pts.seconds
        nativeMainCallbackCount += 1
        mainFrames.append(MainFrame(presentationSeconds: pts.seconds))
        if mainFrames.count > maximumQueuedScreenFrames {
            failOnQueue(ScreenCaptureFailure.writerBackpressure); return
        }
        processAvailablePairs()
    }

    private func processAudio(_ sample: CMSampleBuffer) {
        guard CMSampleBufferGetNumSamples(sample) > 0,
              let format = CMSampleBufferGetFormatDescription(sample),
              CMAudioFormatDescriptionGetStreamBasicDescription(format) != nil,
              CMSampleBufferGetPresentationTimeStamp(sample).isNumeric else {
            failOnQueue(ScreenCaptureFailure.audioMissing); return
        }
        let sampleBytes = max(1, CMSampleBufferGetTotalSampleSize(sample))
        if writer != nil {
            appendAudio(sample, byteCount: sampleBytes)
        } else {
            if audioSamples.count >= maximumPendingAudioSamples {
                failOnQueue(ScreenCaptureFailure.writerBackpressure); return
            }
            guard sampleBytes <= 16 * 1024 * 1024 - audioSamplesBytes else {
                failOnQueue(ScreenCaptureFailure.writerBackpressure); return
            }
            audioSamples.append(PendingAudio(sampleBuffer: sample, bytes: sampleBytes))
            audioSamplesBytes += sampleBytes
        }
        if let pts = Self.timestamp(sample) {
            firstAudioSeconds = firstAudioSeconds.map { min($0, pts) } ?? pts
            let duration = CMSampleBufferGetDuration(sample).seconds
            let end = pts + (duration.isFinite && duration > 0 ? duration : 0)
            lastAudioEndSeconds = lastAudioEndSeconds.map { max($0, end) } ?? end
        }
        processAvailablePairs()
    }

    private func processAvailablePairs(endOfStream: Bool = false) {
        guard failureReason == nil, let origin = firstNativeSeconds else { return }
        while let main = mainFrames.first {
            guard endOfStream || screenFrames.last.map({ $0.presentationSeconds >= main.presentationSeconds }) == true else { return }
            guard let screenIndex = screenFrames.lastIndex(where: { $0.presentationSeconds <= main.presentationSeconds }) else {
                if endOfStream { failOnQueue(ScreenCaptureFailure.cadenceMismatch) }
                return
            }
            let screen = screenFrames[screenIndex]
            let screenDelta = main.presentationSeconds - screen.presentationSeconds
            guard screenDelta >= -0.001, screenDelta <= 1.5 / selectedFrameRate else {
                failOnQueue(ScreenCaptureFailure.cadenceMismatch); return
            }
            if let lastSelectedScreenSeconds, screen.presentationSeconds <= lastSelectedScreenSeconds + 0.000_001 {
                failOnQueue(ScreenCaptureFailure.cadenceMismatch); return
            }
            let rendered = screen.pixelBuffer
            let outputSeconds = main.presentationSeconds - origin
            guard outputSeconds >= 0, outputSeconds.isFinite else {
                failOnQueue(ScreenCaptureFailure.cadenceMismatch); return
            }
            let time = CMTime(seconds: outputSeconds, preferredTimescale: 60_000)
            if writer == nil {
                guard mainAudioRouteID == nil || audioSamples.contains(where: { Self.usableAudio($0.sampleBuffer) }) else {
                    pendingVideo.append(PendingVideo(pixelBuffer: rendered, presentationTime: time, seconds: main.presentationSeconds))
                    pendingVideoBytes += Int(outputSize.width * outputSize.height * 4)
                    // RELREVIEW1124: `failOnQueue` empties `mainFrames`; the `removeFirst` below would trap on it.
                    if pendingVideo.count > maximumPendingVideoFrames { failOnQueue(ScreenCaptureFailure.audioMissing); return }
                    if pendingVideoBytes > 64 * 1024 * 1024 { failOnQueue(ScreenCaptureFailure.writerBackpressure); return }
                    mainFrames.removeFirst()
                    lastSelectedScreenSeconds = screen.presentationSeconds
                    continue
                }
                guard startWriter(audioSample: audioSamples.first(where: { Self.usableAudio($0.sampleBuffer) })?.sampleBuffer) else { return }
            }
            pendingVideo.append(PendingVideo(pixelBuffer: rendered, presentationTime: time, seconds: main.presentationSeconds))
            pendingVideoBytes += Int(outputSize.width * outputSize.height * 4)
            if pendingVideo.count > maximumPendingVideoFrames {
                failOnQueue(ScreenCaptureFailure.writerBackpressure); return
            }
            if pendingVideoBytes > 64 * 1024 * 1024 {
                failOnQueue(ScreenCaptureFailure.writerBackpressure); return
            }
            mainFrames.removeFirst()
            lastSelectedScreenSeconds = screen.presentationSeconds
            drainVideo()
            if failureReason != nil { return }
            // Discard screen callbacks older than the next eligible source frame.
        if let nextMain = mainFrames.first {
                discardScreenFrames(through: nextMain.presentationSeconds - 1.5 / selectedFrameRate)
            } else if screenFrames.count > 3 {
                discardScreenFrames(count: screenFrames.count - 3)
            }
        }
        if endOfStream, !mainFrames.isEmpty { failOnQueue(ScreenCaptureFailure.cadenceMismatch) }
    }

    private func startWriter(audioSample: CMSampleBuffer?) -> Bool {
        guard !FileManager.default.fileExists(atPath: outputURL.path) else {
            failOnQueue(ScreenCaptureFailure.writerUnavailable("output_exists")); return false
        }
        do {
            // W4 (LITE1103): use shared CameraMovieWriterFactory for validated input creation.
            let writer = try CameraMovieWriterFactory.makeWriter(
                outputURL: outputURL,
                fileType: .mov,
                metadata: metadata,
                removesExistingFile: false
            )
            // AUDIT1113: a killed take keeps this PiP derivative up to its last fragment.
            RecordingMovieFragments.apply(to: writer)
            let video = try CameraMovieWriterFactory.addValidatedInput(
                to: writer,
                mediaType: .video,
                outputSettings: [
                    AVVideoCodecKey: codec,
                    AVVideoWidthKey: Int(outputSize.width),
                    AVVideoHeightKey: Int(outputSize.height),
                    AVVideoCompressionPropertiesKey: [
                        AVVideoAverageBitRateKey: bitrate,
                        AVVideoExpectedSourceFrameRateKey: selectedFrameRate,
                        AVVideoMaxKeyFrameIntervalKey: max(1, Int(selectedFrameRate * 2))
                    ],
                    AVVideoColorPropertiesKey: [
                        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
                    ]
                ],
                expectsMediaDataInRealTime: true
            )
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(outputSize.width),
                kCVPixelBufferHeightKey as String: Int(outputSize.height),
                kCVPixelBufferIOSurfacePropertiesKey as String: [:],
                kCVPixelBufferMetalCompatibilityKey as String: true
            ])
            var audio: AVAssetWriterInput?
            if let mainAudioRouteID {
                guard let audioSample, Self.usableAudio(audioSample),
                      let audioFormat = CMSampleBufferGetFormatDescription(audioSample) else {
                    failOnQueue(ScreenCaptureFailure.audioMissing); return false
                }
                // AUDIT1113 (B2): validated settings; a microphone format the encoder cannot take
                // gives a silent PiP instead of an uncatchable exception.
                if let settings = SafeAudioWriterSettings.resolve(
                    sourceFormat: audioFormat, writer: writer, label: "screen_pip") {
                    audio = try CameraMovieWriterFactory.addValidatedInput(
                        to: writer,
                        mediaType: .audio,
                        outputSettings: settings,
                        sourceFormatHint: audioFormat,
                        expectsMediaDataInRealTime: true
                    )
                } else {
                    audioSettingsUnavailable = true
                }
                _ = mainAudioRouteID
            }
            outputOwned = true
            guard writer.startWriting() else {
                failOnQueue(ScreenCaptureFailure.writerUnavailable(writer.error?.localizedDescription ?? "start")); return false
            }
            writer.startSession(atSourceTime: .zero)
            self.writer = writer
            videoInput = video
            audioInput = audio
            pixelAdaptor = adaptor
            for sample in audioSamples where Self.usableAudio(sample.sampleBuffer) {
                appendAudio(sample.sampleBuffer, byteCount: sample.bytes)
            }
            audioSamples.removeAll(keepingCapacity: false)
            audioSamplesBytes = 0
            drainVideo()
            if let audioInput { drainAudio(audioInput) }
            return true
        } catch {
            failOnQueue(ScreenCaptureFailure.writerUnavailable(error.localizedDescription))
            return false
        }
    }

    private func renderCrop(_ source: CVPixelBuffer, crop: CGRect) -> CVPixelBuffer? {
        guard let pool = pixelAdaptor?.pixelBufferPool else {
            // The writer/adaptor may be awaiting the first selected audio route.
            var buffer: CVPixelBuffer?
            let status = CVPixelBufferCreate(kCFAllocatorDefault, Int(outputSize.width), Int(outputSize.height),
                kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
            guard status == kCVReturnSuccess, let buffer else { return nil }
            return render(CIImage(cvPixelBuffer: source), crop: crop, into: buffer)
        }
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer) == kCVReturnSuccess,
              let buffer else { return nil }
        return render(CIImage(cvPixelBuffer: source), crop: crop, into: buffer)
    }

    private func drainVideo() {
        guard !finished, failureReason == nil, let writer else { return }
        guard writer.status == .writing else {
            if writer.status == .failed || writer.status == .cancelled {
                failOnQueue(ScreenCaptureFailure.writerUnavailable(writer.error?.localizedDescription ?? "video_terminal"))
            }
            return
        }
        guard let input = videoInput, let adaptor = pixelAdaptor else { return }
        while input.isReadyForMoreMediaData, !pendingVideo.isEmpty {
            let frame = pendingVideo.removeFirst()
            pendingVideoBytes = max(0, pendingVideoBytes - Int(outputSize.width * outputSize.height * 4))
            guard adaptor.append(frame.pixelBuffer, withPresentationTime: frame.presentationTime) else {
                failOnQueue(ScreenCaptureFailure.writerUnavailable(writer.error?.localizedDescription ?? "video_append")); return
            }
            if let previousSelectedSeconds { maximumSelectedGap = max(maximumSelectedGap, frame.seconds - previousSelectedSeconds) }
            firstSelectedSeconds = firstSelectedSeconds ?? frame.seconds
            previousSelectedSeconds = frame.seconds
            selectedFrameCount += 1
        }
        if !pendingVideo.isEmpty, !pendingVideoDrainScheduled {
            pendingVideoDrainScheduled = true
            queue.asyncAfter(deadline: .now() + .milliseconds(4)) { [weak self] in
                guard let self else { return }
                self.pendingVideoDrainScheduled = false
                guard !self.finished, self.writer?.status == .writing else {
                    self.finishWriterIfDrained()
                    return
                }
                self.drainVideo()
                self.finishWriterIfDrained()
            }
        }
    }

    private func appendAudio(_ sample: CMSampleBuffer, byteCount: Int) {
        guard let input = audioInput, let origin = firstNativeSeconds,
              let pts = Self.timestamp(sample), pts >= origin,
              let shifted = Self.retimed(sample, originSeconds: origin) else { return }
        guard byteCount > 0, byteCount <= 16 * 1024 * 1024 - pendingWriterAudioBytes else {
            failOnQueue(ScreenCaptureFailure.writerBackpressure); return
        }
        pendingWriterAudio.append(PendingAudio(sampleBuffer: shifted, bytes: byteCount))
        pendingWriterAudioBytes += byteCount
        drainAudio(input)
    }

    private func drainAudio(_ input: AVAssetWriterInput) {
        guard !finished, failureReason == nil, let writer else { return }
        guard writer.status == .writing else {
            if writer.status == .failed || writer.status == .cancelled {
                failOnQueue(ScreenCaptureFailure.writerUnavailable(writer.error?.localizedDescription ?? "audio_terminal"))
            }
            return
        }
        while input.isReadyForMoreMediaData, !pendingWriterAudio.isEmpty {
            let pending = pendingWriterAudio.removeFirst()
            pendingWriterAudioBytes = max(0, pendingWriterAudioBytes - pending.bytes)
            guard input.append(pending.sampleBuffer) else {
                failOnQueue(ScreenCaptureFailure.writerUnavailable(writer.error?.localizedDescription ?? "audio_append")); return
            }
            appendedAudioSampleCount += 1
        }
        if !pendingWriterAudio.isEmpty, !writerDrainScheduled {
            writerDrainScheduled = true
            queue.asyncAfter(deadline: .now() + .milliseconds(4)) { [weak self] in
                guard let self else { return }
                self.writerDrainScheduled = false
                guard !self.finished, self.writer?.status == .writing else {
                    self.finishWriterIfDrained()
                    return
                }
                if let input = self.audioInput { self.drainAudio(input) }
                self.finishWriterIfDrained()
            }
        }
    }

    private func finishOnQueue() {
        guard !finished else { finishContinuation?.resume(returning: nil); finishContinuation = nil; return }
        if let reason = failureReason {
            failOnQueue(NSError(domain: "RTPIPH1006", code: 1,
                userInfo: [NSLocalizedDescriptionKey: reason])); return
        }
        processAvailablePairs(endOfStream: true)
        guard failureReason == nil, firstNativeSeconds != nil, lastNativeSeconds != nil,
              mainFrames.isEmpty, writer != nil else { failOnQueue(ScreenCaptureFailure.cadenceMismatch); return }
        drainingAtEnd = true
        drainVideo()
        if let audioInput { drainAudio(audioInput) }
        finishWriterIfDrained()
        if !finishTimeoutScheduled {
            finishTimeoutScheduled = true
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(20))
                self?.queue.async {
                    guard let self, self.finishStarted, !self.finished,
                          self.writer?.status != .completed else { return }
                    self.failOnQueue(ScreenCaptureFailure.writerUnavailable("finish_timeout"))
                }
            }
        }
    }

    private func finishWriterIfDrained() {
        guard drainingAtEnd, !finished, !writerFinishStarted, pendingVideo.isEmpty, pendingWriterAudio.isEmpty,
              let writer, let videoInput else { return }
        guard let origin = firstNativeSeconds, let end = lastNativeSeconds,
              selectedFrameCount > 1, let firstSelectedSeconds, let lastSelected = previousSelectedSeconds else {
            failOnQueue(ScreenCaptureFailure.cadenceMismatch); return
        }
        do {
            try ScreenPiPQualityPolicy.validateCadence(frameCount: selectedFrameCount,
                firstPTS: firstSelectedSeconds, lastPTS: lastSelected,
                selectedFPS: selectedFrameRate, maximumGap: maximumSelectedGap,
                nativeStartPTS: origin, nativeEndPTS: end)
        } catch { failOnQueue(error); return }
        if mainAudioRouteID != nil, !audioSettingsUnavailable {
            guard appendedAudioSampleCount > 0, let audioStart = firstAudioSeconds, let audioEnd = lastAudioEndSeconds,
                  audioStart <= origin + 1.5 / selectedFrameRate,
                  audioEnd >= end - 1.5 / selectedFrameRate else {
                failOnQueue(ScreenCaptureFailure.audioMissing); return
            }
        }
        drainingAtEnd = false
        writerFinishStarted = true
        videoInput.markAsFinished()
        audioInput?.markAsFinished()
        let writerBox = UncheckedSendableBox(writer)
        writer.finishWriting { [weak self] in
            guard let self else { return }
            self.queue.async {
                let writer = writerBox.value
                guard !self.finished else { return }
                guard writer.status == .completed,
                      let attrs = try? FileManager.default.attributesOfItem(atPath: self.outputURL.path),
                      let bytes = (attrs[.size] as? NSNumber)?.int64Value, bytes > 0 else {
                    self.failOnQueue(ScreenCaptureFailure.writerUnavailable(writer.error?.localizedDescription ?? "finish")); return
                }
                self.finished = true
                let url = self.outputURL
                let continuation = self.finishContinuation
                self.finishContinuation = nil
                continuation?.resume(returning: url)
            }
        }
    }

    private func failOnQueue(_ error: Error) {
        guard !finished else { return }
        lock.lock()
        if storedFailure == nil { storedFailure = error.localizedDescription }
        let reason = storedFailure
        lock.unlock()
        if writer?.status != .completed { writer?.cancelWriting() }
        if outputOwned { try? FileManager.default.removeItem(at: outputURL); outputOwned = false }
        screenFrames.removeAll(); screenFramesBytes = 0
        mainFrames.removeAll(); audioSamples.removeAll(); audioSamplesBytes = 0
        pendingVideo.removeAll(); pendingVideoBytes = 0; pendingWriterAudio.removeAll(); pendingWriterAudioBytes = 0
        finished = true
        if let continuation = finishContinuation {
            finishContinuation = nil
            continuation.resume(returning: nil)
        }
        _ = reason
    }

    @available(iOS 27.0, *)
    private func stopAndDiscard() async {
        closeAdmission()
        if let capture = stream { await Self.stop(capture, timeout: .seconds(5)) }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { self.failOnQueue(ScreenCaptureFailure.cancelled); continuation.resume() }
        }
    }

    private func screenCallbackFPSValue() -> Double {
        guard screenCallbackCount > 1, let firstScreenSeconds, let lastScreenSeconds,
              lastScreenSeconds > firstScreenSeconds else { return 0 }
        return Double(screenCallbackCount - 1) / (lastScreenSeconds - firstScreenSeconds)
    }

    private var screenCallbackFPS: String { String(screenCallbackFPSValue()) }

    private func discardScreenFrames(through seconds: Double) {
        while let first = screenFrames.first, first.presentationSeconds < seconds {
            screenFramesBytes = max(0, screenFramesBytes - first.bytes)
            screenFrames.removeFirst()
        }
    }

    private func discardScreenFrames(count: Int) {
        let removing = min(count, screenFrames.count)
        if removing > 0 {
            screenFramesBytes = max(0, screenFramesBytes - screenFrames.prefix(removing).reduce(0) { $0 + $1.bytes })
            screenFrames.removeFirst(removing)
        }
    }

    private static func sampleByteEstimate(_ sample: CMSampleBuffer) -> Int {
        if let buffer = CMSampleBufferGetImageBuffer(sample) {
            let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
            let (pixels, overflow) = width.multipliedReportingOverflow(by: height)
            guard !overflow else { return Int.max }
            let (bytes, byteOverflow) = pixels.multipliedReportingOverflow(by: 4)
            return byteOverflow ? Int.max : bytes
        }
        return max(1, CMSampleBufferGetTotalSampleSize(sample))
    }

    private static func timestamp(_ sample: CMSampleBuffer) -> Double? {
        let time = CMSampleBufferGetPresentationTimeStamp(sample)
        return time.isNumeric && time.seconds.isFinite ? time.seconds : nil
    }

    private static func usableAudio(_ sample: CMSampleBuffer) -> Bool {
        CMSampleBufferGetNumSamples(sample) > 0 && CMSampleBufferGetFormatDescription(sample) != nil
            && timestamp(sample) != nil
    }

    private static func retimed(_ sample: CMSampleBuffer, originSeconds: Double) -> CMSampleBuffer? {
        guard CMSampleBufferGetNumSamples(sample) > 0 else { return nil }
        var timing = CMSampleTimingInfo()
        guard CMSampleBufferGetSampleTimingInfo(sample, at: 0, timingInfoOut: &timing) == noErr else { return nil }
        let seconds = timing.presentationTimeStamp.seconds - originSeconds
        guard seconds.isFinite, seconds >= 0 else { return nil }
        timing.presentationTimeStamp = CMTime(seconds: seconds,
            preferredTimescale: max(600, timing.presentationTimeStamp.timescale))
        if timing.decodeTimeStamp.isNumeric { timing.decodeTimeStamp = .invalid }
        var output: CMSampleBuffer?
        guard CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: sample,
            sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &output) == noErr else { return nil }
        return output
    }

    private static func hasSupportedSDRColor(_ buffer: CVPixelBuffer, formatDescription: CMFormatDescription?,
                                              description: inout String) -> Bool {
        let primaries = CVBufferCopyAttachment(buffer, kCVImageBufferColorPrimariesKey, nil) as? String
        let transfer = CVBufferCopyAttachment(buffer, kCVImageBufferTransferFunctionKey, nil) as? String
        let matrix = CVBufferCopyAttachment(buffer, kCVImageBufferYCbCrMatrixKey, nil) as? String
        let extensions = formatDescription.flatMap(CMFormatDescriptionGetExtensions) as? [String: Any]
        let formatPrimaries = extensions?[kCMFormatDescriptionExtension_ColorPrimaries as String] as? String
        let formatTransfer = extensions?[kCMFormatDescriptionExtension_TransferFunction as String] as? String
        let formatMatrix = extensions?[kCMFormatDescriptionExtension_YCbCrMatrix as String] as? String
        let resolvedPrimaries = primaries ?? formatPrimaries
        let resolvedTransfer = transfer ?? formatTransfer
        let resolvedMatrix = matrix ?? formatMatrix
        guard resolvedPrimaries != nil, resolvedTransfer != nil, resolvedMatrix != nil else { return false }
        let values = [resolvedPrimaries, resolvedTransfer, resolvedMatrix]
        if values.compactMap({ $0 }).contains(where: { value in
            value == (kCVImageBufferColorPrimaries_ITU_R_2020 as String)
                || value == (kCVImageBufferTransferFunction_ITU_R_2100_HLG as String)
                || value == (kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String)
        }) { return false }
        let acceptedPrimaries = [nil, kCVImageBufferColorPrimaries_ITU_R_709_2 as String,
                                 kCVImageBufferColorPrimaries_SMPTE_C as String,
                                 kCVImageBufferColorPrimaries_EBU_3213 as String]
        let acceptedTransfers = [nil, kCVImageBufferTransferFunction_ITU_R_709_2 as String,
                                 kCVImageBufferTransferFunction_sRGB as String]
        let acceptedMatrices = [nil, kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String]
        guard acceptedPrimaries.contains(resolvedPrimaries), acceptedTransfers.contains(resolvedTransfer),
              acceptedMatrices.contains(resolvedMatrix) else { return false }
        description = "primaries=\(primaries ?? formatPrimaries ?? "unspecified"),transfer=\(transfer ?? formatTransfer ?? "unspecified"),matrix=\(matrix ?? formatMatrix ?? "unspecified")"
        return true
    }

    private func isBlank(_ buffer: CVPixelBuffer, crop: CGRect) -> Bool {
        let y = CGFloat(CVPixelBufferGetHeight(buffer)) - crop.maxY
        let cropped = CIImage(cvPixelBuffer: buffer).cropped(to: CGRect(x: crop.minX, y: y,
            width: crop.width, height: crop.height))
        guard let average = CIFilter(name: "CIAreaAverage") else { return true }
        average.setValue(cropped, forKey: kCIInputImageKey)
        average.setValue(CIVector(cgRect: cropped.extent), forKey: kCIInputExtentKey)
        guard let output = average.outputImage else { return true }
        var rgba = [UInt8](repeating: 0, count: 4)
        renderContext.render(output, toBitmap: &rgba, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                             format: .RGBA8, colorSpace: colorSpace)
        return max(rgba[0], max(rgba[1], rgba[2])) < 3
    }

    private func render(_ input: CIImage, crop: CGRect, into buffer: CVPixelBuffer) -> CVPixelBuffer? {
        let sourceHeight: CGFloat
        if let extentHeight = input.extent.height.isFinite ? input.extent.height as CGFloat? : nil { sourceHeight = extentHeight }
        else { return nil }
        let rect = CGRect(x: crop.minX, y: sourceHeight - crop.maxY, width: crop.width, height: crop.height)
        guard rect.width >= outputSize.width, rect.height >= outputSize.height else { return nil }
        let cropped = input.cropped(to: rect).transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
        let scaled = cropped.transformed(by: CGAffineTransform(scaleX: outputSize.width / rect.width,
                                                               y: outputSize.height / rect.height))
        renderContext.render(scaled, to: buffer,
            bounds: CGRect(x: 0, y: 0, width: outputSize.width, height: outputSize.height), colorSpace: colorSpace)
        return buffer
    }

    @available(iOS 27.0, *)
    private static func stop(_ stream: SCStream, timeout: Duration) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let gate = CompletionGate(continuation)
            stream.stopCapture { _ in gate.finish() }
            Task {
                try? await Task.sleep(for: timeout)
                gate.finish()
            }
        }
    }

    @available(iOS 27.0, *)
    private static func start(_ stream: SCStream, owner: PiPScreenCaptureFallback, timeout: Duration) async throws {
        try await withCheckedThrowingContinuation { continuation in
            let gate = StreamStartGate(continuation)
            stream.startCapture { error in
                if let error {
                    _ = gate.resolve(.failure(error))
                } else if !gate.resolve(.success(())) {
                    Task { await owner.stopAndDiscard() }
                }
            }
            Task {
                try? await Task.sleep(for: timeout)
                if gate.resolve(.failure(ScreenCaptureFailure.streamStartTimedOut)) {
                    await owner.stopAndDiscard()
                }
            }
        }
    }
}

@available(iOS 27.0, *)
private final class CurrentApplicationPickerWaiter: NSObject, SCContentSharingPickerObserver, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<SCContentFilter, Error>?
    private var timeoutTask: Task<Void, Never>?
    private var completed = false
    private var terminalResult: Result<SCContentFilter, Error>?

    @MainActor
    func select(using picker: SCContentSharingPicker) async throws -> SCContentFilter {
        try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                guard install(continuation) else { return }
                let timeout = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(30))
                    self?.finish(.failure(PickerTimeout.error))
                }
                guard installTimeout(timeout) else { return }
                #if targetEnvironment(macCatalyst)
                picker.present()
                #else
                picker.presentForCurrentApplication()
                #endif
            }
        } onCancel: { [weak self] in self?.finish(.failure(CancellationError())) }
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        finish(.success(filter))
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        finish(.failure(PickerCancelled.error))
    }

    func contentSharingPickerStartDidFailWithError(_ error: Error) {
        finish(.failure(error))
    }

    private func finish(_ result: Result<SCContentFilter, Error>) {
        lock.lock()
        guard !completed else { lock.unlock(); return }
        completed = true
        terminalResult = result
        let continuation = self.continuation
        self.continuation = nil
        let timeout = timeoutTask
        timeoutTask = nil
        lock.unlock()
        timeout?.cancel()
        continuation?.resume(with: result)
    }

    private func install(_ continuation: CheckedContinuation<SCContentFilter, Error>) -> Bool {
        lock.lock()
        if completed, let result = terminalResult {
            terminalResult = nil
            lock.unlock()
            continuation.resume(with: result)
            return false
        }
        self.continuation = continuation
        lock.unlock()
        return true
    }

    private func installTimeout(_ task: Task<Void, Never>) -> Bool {
        lock.lock()
        if completed { lock.unlock(); task.cancel(); return false }
        timeoutTask = task
        lock.unlock()
        return true
    }
}

@available(iOS 27.0, *)
extension PiPScreenCaptureFallback: SCStreamOutput, SCStreamDelegate {
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        receive(sampleBuffer, ofType: type)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        streamStopped(error)
    }
}

private final class CompletionGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?
    init(_ continuation: CheckedContinuation<Void, Never>) { self.continuation = continuation }
    func finish() {
        lock.lock(); let continuation = self.continuation; self.continuation = nil; lock.unlock()
        continuation?.resume()
    }
}

@available(iOS 27.0, *)
private final class StreamStartGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var completed = false

    init(_ continuation: CheckedContinuation<Void, Error>) { self.continuation = continuation }

    @discardableResult
    func resolve(_ result: Result<Void, Error>) -> Bool {
        lock.lock()
        guard !completed else { lock.unlock(); return false }
        completed = true
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(with: result)
        return true
    }
}

private enum PickerTimeout { static let error = NSError(domain: "RTPIPH1006", code: 30, userInfo: [NSLocalizedDescriptionKey: "screen_capture_picker_timeout"]) }
private enum PickerCancelled { static let error = NSError(domain: "RTPIPH1006", code: 31, userInfo: [NSLocalizedDescriptionKey: "screen_capture_picker_cancelled"]) }
#endif
