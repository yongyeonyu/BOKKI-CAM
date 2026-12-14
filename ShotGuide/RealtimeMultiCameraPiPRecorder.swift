@preconcurrency import AVFoundation
@preconcurrency import CoreImage
import CoreMedia
import CameraCore
import CameraHardwareKit
import CameraQualityRender
import Foundation
import MultiCameraModes
import MultiCameraModeRuntime
import Metal
import VideoToolbox

protocol RealtimePiPRecordingSink: AnyObject, Sendable {
    var failureReason: String? { get }
    var hostStartSeconds: Double? { get }
    var readback: [String: String] { get }
    func enqueueVideo(_ sampleBuffer: CMSampleBuffer, side: DualCaptureCameraSide)
    func enqueueAudio(_ sampleBuffer: CMSampleBuffer, routeID: String)
    func finish() async -> URL?
    func cancel()
}

struct PiPScreenCaptureRegion: Sendable {
    let rectInScreenPoints: CGRect
    let screenSizeInPoints: CGSize
    let nativeScale: CGFloat
}

/// RTPIPH1006: immutable screen coordinates; camera callbacks never touch UIKit.
final class PiPScreenCaptureSurfaceStore: @unchecked Sendable {
    static let shared = PiPScreenCaptureSurfaceStore()
    private let lock = NSLock()
    private var region: PiPScreenCaptureRegion?
    func update(_ region: PiPScreenCaptureRegion?) { lock.lock(); self.region = region; lock.unlock() }
    func snapshot() -> PiPScreenCaptureRegion? { lock.lock(); defer { lock.unlock() }; return region }
}

struct RealtimeMultiCameraPiPRecordingRequest: Sendable {
    let state: RealtimeMultiCameraPiPState
    let admissionFailure: String?
    let screenCaptureRegion: PiPScreenCaptureRegion?

    init(state: RealtimeMultiCameraPiPState, admissionFailure: String? = nil,
         screenCaptureRegion: PiPScreenCaptureRegion? = nil) {
        self.state = state
        self.admissionFailure = admissionFailure
        self.screenCaptureRegion = screenCaptureRegion
    }
}

/// PIPBG1003A: A foreground-only real-time derivative. It accepts capture
/// samples on a bounded serial queue and never blocks either AVCapture queue.
/// The two source movies remain the authoritative take if any part of this
/// derivative cannot keep up or preserve frame alignment.
final class RealtimeMultiCameraPiPRecorder: RealtimePiPRecordingSink, @unchecked Sendable {
    private struct QueuedVideo {
        let sampleBuffer: CMSampleBuffer
        let seconds: Double
        let bytes: Int
    }

    private struct SynchronizedPair {
        let main: CMSampleBuffer
        let sub: CMSampleBuffer
        let seconds: Double
        let mainBytes: Int
    }

    private let lock = NSLock()
    private let queue = DispatchQueue(
        label: "com.taption.shotguide.multicam.realtime-pip",
        qos: .userInitiated
    )
    private let state: RealtimeMultiCameraPiPState
    private let outputURL: URL
    private let mainSide: DualCaptureCameraSide
    private let mainAudioRouteID: String?
    private let sourceTimelineOriginProvider: (@Sendable () -> Double?)?
    private var sourceTimelineOriginSeconds: Double?
    private let expectedFrontSize: CGSize
    private let expectedBackSize: CGSize
    private let frontRotationDegrees: CGFloat
    private let backRotationDegrees: CGFloat
    private let frontFrameRate: Double
    private let backFrameRate: Double
    private let frameRate: Double
    private let codec: AVVideoCodecType
    private let bitrate: Int
    private let metadata: [AVMetadataItem]
    private let maximumQueuedCallbacks: Int
    private let maximumPendingFramesPerSide: Int
    private let callbackByteBudget: Int
    private let maximumOutputBuffers: Int
    private var queuedCallbacks = 0
    // RTPIPH1006: one reservation follows an input through both the callback
    // FIFO and the pairing queues; actual planar strides determine its size.
    private var retainedVideoBytes = 0
    private var peakRetainedVideoBytes = 0
    private var acceptingSamples = true
    private var storedFailure: String?
    private var frontFrames: [QueuedVideo] = []
    private var backFrames: [QueuedVideo] = []
    private var pendingSynchronizedPair: SynchronizedPair?
    private var pendingAudio: [CMSampleBuffer] = []
    private var pendingAudioBytes = 0
    private var firstRealtimeAudioSeconds: Double?
    private var maximumObservedPendingAudioCount = 0
    private var startupPrerollFrameCount = 0
    private var firstVideoSeconds: Double?
    private var lastVideoSeconds: Double?
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    /// AUDIT1113 (B2): the microphone format has no valid writer setting; the PiP is silent.
    private var audioSettingsUnavailable = false
    private var hardwareEncoder: RealtimeHardwareVideoEncoder?
    private let renderContext: CIContext
    private let renderDeviceName: String
    private var pendingCompressedVideo: [CMSampleBuffer] = []
    private var pendingWriterAudio: [CMSampleBuffer] = []
    private var videoDrainRequested = false
    private var audioDrainRequested = false
    private var encodedFrameCount = 0
    private var startupMainFramesOutsideCommonWindow = 0
    private var completingEncoder = false
    private var encodingCompleted = false
    private var finishCompletion: ((URL?) -> Void)?
    private var videoBlockedAt: TimeInterval?
    private var audioBlockedAt: TimeInterval?
    private var renderedFrameCount = 0
    private var maximumObservedSkewSeconds = 0.0
    private var repeatedSubFrames = 0
    private var cachedHUDOverlay: CIImage?
    private var cachedHUDTime = -Double.infinity
    private var cachedHUDSignature: RideHUDOverlaySignature?
    private var hudOverlayDraws = 0
    private var isFinished = false

    init(
        state: RealtimeMultiCameraPiPState,
        outputURL: URL,
        mainSide: DualCaptureCameraSide,
        mainAudioRouteID: String?,
        frontSize: CGSize,
        backSize: CGSize,
        frontRotationDegrees: CGFloat,
        backRotationDegrees: CGFloat,
        frontFrameRate: Double,
        backFrameRate: Double,
        codec: AVVideoCodecType,
        bitrate: Int,
        metadata: [AVMetadataItem],
        sourceTimelineOriginProvider: (@Sendable () -> Double?)? = nil
    ) throws {
        guard !FileManager.default.fileExists(atPath: outputURL.path) else {
            throw CaptureError.configurationFailed("Realtime PiP output already exists.")
        }
        guard frontSize.width >= 2, frontSize.height >= 2,
              backSize.width >= 2, backSize.height >= 2,
              [frontSize.width, frontSize.height, backSize.width, backSize.height].allSatisfy({
                  $0.isFinite && $0 <= CGFloat(Int32.max)
              }),
              (frontSize.width * frontSize.height + backSize.width * backSize.height) <= CGFloat(Int.max / 8),
              bitrate > 0, frontFrameRate.isFinite, backFrameRate.isFinite,
              frontFrameRate > 0, backFrameRate > 0 else {
            throw CaptureError.configurationFailed("Realtime PiP capture dimensions or frame rate are invalid.")
        }
        self.state = state
        self.outputURL = outputURL
        self.mainSide = mainSide
        self.mainAudioRouteID = mainAudioRouteID
        self.sourceTimelineOriginProvider = sourceTimelineOriginProvider
        expectedFrontSize = frontSize
        expectedBackSize = backSize
        self.frontRotationDegrees = frontRotationDegrees
        self.backRotationDegrees = backRotationDegrees
        self.frontFrameRate = frontFrameRate
        self.backFrameRate = backFrameRate
        frameRate = mainSide == .front ? frontFrameRate : backFrameRate
        self.codec = codec
        self.bitrate = bitrate
        self.metadata = metadata
        let budget = min(192 * 1_024 * 1_024, max(64 * 1_024 * 1_024,
            Int(ProcessInfo.processInfo.physicalMemory / 64)))
        callbackByteBudget = budget
        maximumPendingFramesPerSide = 12
        maximumQueuedCallbacks = 2 * maximumPendingFramesPerSide + 8
        // RTPIPH1006: require a real Metal device and query the actual VT encoder.
        // There is no fixed megapixel cap and no silent raster/FPS/bitrate reduction.
        // STABOPT1214 (W2 S6): reuse shared Metal device and realtime CIContext.
        guard let gpu = CameraGPUResources.shared else {
            throw CaptureError.unsupported("realtime_pip_gpu_unavailable")
        }
        renderDeviceName = gpu.device.name
        renderContext = gpu.ciContext(.realtime)
        let sourceSize = mainSide == .front ? frontSize : backSize
        let rotation = mainSide == .front ? frontRotationDegrees : backRotationDegrees
        let canvas = Self.rotatedSize(sourceSize, by: rotation)
        maximumOutputBuffers = min(12, max(3, budget / max(1, Int(canvas.width * canvas.height * 2))))
        hardwareEncoder = try RealtimeHardwareVideoEncoder(width: Int(canvas.width), height: Int(canvas.height),
            codec: codec == .hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264,
            bitRate: bitrate, frameRate: frameRate)
    }

    var failureReason: String? {
        lock.lock()
        defer { lock.unlock() }
        return storedFailure
    }

    /// PIPBG1003A: Source-clock origin for this live video track. Call after
    /// `finish()` so the serial writer queue has completed all frame updates.
    var hostStartSeconds: Double? {
        queue.sync { firstVideoSeconds }
    }

    var readback: [String: String] {
        queue.sync {
            var fields: [String: String] = ["hud_overlay_draws": String(hudOverlayDraws), "renderer": "metal_core_image", "gpu": renderDeviceName,
             "hardware_encoder": String(hardwareEncoder?.usesHardwareEncoder ?? false),
             "codec": codec.rawValue, "bitrate": String(bitrate), "fps": String(frameRate),
             "rendered_frames": String(renderedFrameCount), "encoded_frames": String(encodedFrameCount),
             "callback_byte_budget": String(callbackByteBudget),
             "maximum_pending_frames_per_side": String(maximumPendingFramesPerSide),
             "maximum_output_buffers": String(maximumOutputBuffers),
             "pairing_max_skew_seconds": String(maximumObservedSkewSeconds),
             "pairing_repeated_sub_frames": String(repeatedSubFrames),
             "startup_preroll_frames": String(startupPrerollFrameCount),
             "maximum_pending_audio_samples": String(maximumObservedPendingAudioCount),
             "startup_frames_outside_common_window": String(startupMainFramesOutsideCommonWindow)]
            fields["source_timeline_origin"] = sourceTimelineOriginSeconds.map { String($0) } ?? "independent"
            fields["first_realtime_audio_pts"] = firstRealtimeAudioSeconds.map { String($0) } ?? "none"
            lock.lock()
            fields["retained_video_bytes"] = String(retainedVideoBytes)
            fields["peak_retained_video_bytes"] = String(peakRetainedVideoBytes)
            lock.unlock()
            return fields
        }
    }

    func enqueueVideo(_ sampleBuffer: CMSampleBuffer, side: DualCaptureCameraSide) {
        let bytes = CMSampleBufferGetImageBuffer(sampleBuffer).map { CVPixelBufferGetDataSize($0) } ?? 0
        guard enqueueCallback(videoBytes: bytes) else { return }
        queue.async { [self] in
            var transferredReservation = false
            defer { callbackDidFinish(videoBytes: transferredReservation ? 0 : bytes) }
            guard failureReason == nil, !isFinished else { return }
            transferredReservation = acceptVideo(sampleBuffer, side: side, bytes: bytes)
        }
    }

    func enqueueAudio(_ sampleBuffer: CMSampleBuffer, routeID: String) {
        guard routeID == mainAudioRouteID, enqueueCallback() else { return }
        queue.async { [self] in
            defer { callbackDidFinish() }
            guard failureReason == nil, !isFinished else { return }
            acceptAudio(sampleBuffer)
        }
    }

    func finish() async -> URL? {
        await CaptureCallbackDeadline.value(timeout: 15, timeoutValue: Optional<URL>.none,
            onTimeout: { [self] in
                lock.lock()
                if storedFailure == nil { storedFailure = "realtime_pip_finish_timeout" }
                lock.unlock()
                queue.async { [self] in fail("realtime_pip_finish_timeout") }
            }) { completion in
            lock.lock()
            acceptingSamples = false
            lock.unlock()
            queue.async { [self] in
                finishOnQueue { result in
                    completion(result)
                }
            }
        }
    }

    func cancel() {
        lock.lock()
        acceptingSamples = false
        lock.unlock()
        queue.async { [self] in
            fail("cancelled")
        }
    }

    private func enqueueCallback(videoBytes: Int = 0) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard acceptingSamples, storedFailure == nil else { return false }
        guard queuedCallbacks < maximumQueuedCallbacks,
              videoBytes <= callbackByteBudget - retainedVideoBytes else {
            storedFailure = "writer_backpressure"
            return false
        }
        queuedCallbacks += 1
        retainedVideoBytes += videoBytes
        peakRetainedVideoBytes = max(peakRetainedVideoBytes, retainedVideoBytes)
        return true
    }

    private func callbackDidFinish(videoBytes: Int = 0) {
        lock.lock()
        queuedCallbacks = max(0, queuedCallbacks - 1)
        retainedVideoBytes = max(0, retainedVideoBytes - videoBytes)
        lock.unlock()
    }

    private func releaseVideoReservation(_ bytes: Int) {
        lock.lock()
        retainedVideoBytes = max(0, retainedVideoBytes - bytes)
        lock.unlock()
    }

    private func acceptVideo(_ sampleBuffer: CMSampleBuffer, side: DualCaptureCameraSide, bytes: Int) -> Bool {
        let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard timestamp.isNumeric, timestamp.seconds.isFinite,
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            fail("invalid_video_sample")
            return false
        }
        _ = resolveSourceTimelineOrigin()
        if let origin = sourceTimelineOriginSeconds, timestamp.seconds < origin {
            startupPrerollFrameCount += 1
            return false
        }
        let format = CVPixelBufferGetPixelFormatType(buffer)
        if format == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            || format == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange {
            fail("hdr_realtime_renderer_unsupported")
            return false
        }
        for (key, expected) in [(kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2),
                                (kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2),
                                (kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2)] {
            if let value = CVBufferCopyAttachment(buffer, key, nil) as? String, value != expected as String {
                fail("source_color_requires_quality_preserving_deferred_renderer")
                return false
            }
        }
        let frame = QueuedVideo(sampleBuffer: sampleBuffer, seconds: timestamp.seconds, bytes: bytes)
        if side == mainSide {
            guard lastVideoSeconds.map({ frame.seconds > $0 + 0.000_001 }) ?? true else {
                fail("main_timestamp_regression")
                return false
            }
            lastVideoSeconds = frame.seconds
        }
        let inserted = insert(frame, side: side)
        pairAvailableFrames()
        return inserted
    }

    private func insert(_ frame: QueuedVideo, side: DualCaptureCameraSide) -> Bool {
        let frames = side == .front ? frontFrames : backFrames
        guard frames.last.map({ frame.seconds > $0.seconds + 0.000_001 }) ?? true else {
            fail(side == mainSide ? "main_timestamp_regression" : "sub_timestamp_regression")
            return false
        }
        if side == .front { frontFrames.append(frame) } else { backFrames.append(frame) }
        if frames.count + 1 > maximumPendingFramesPerSide {
            fail("frame_synchronization_backpressure")
        }
        return true
    }

    private func discardPrefix(_ count: Int, side: DualCaptureCameraSide) {
        guard count > 0 else { return }
        let bytes: Int
        if side == .front {
            bytes = frontFrames.prefix(count).reduce(0) { $0 + $1.bytes }
            frontFrames.removeFirst(count)
        } else {
            bytes = backFrames.prefix(count).reduce(0) { $0 + $1.bytes }
            backFrames.removeFirst(count)
        }
        releaseVideoReservation(bytes)
    }

    private func pairAvailableFrames(endOfStream: Bool = false) {
        guard failureReason == nil, pendingSynchronizedPair == nil else { return }
        // RTPIPH1006: stabilized camera delivery may lag the audio clock. Only
        // the authoritative two-source writer may establish the take's epoch.
        guard resolveSourceTimelineOrigin() else {
            if endOfStream { fail("source_timeline_origin_unavailable") }
            return
        }
        while !frontFrames.isEmpty, !backFrames.isEmpty {
            let mainFrames = mainSide == .front ? frontFrames : backFrames
            let subFrames = mainSide == .front ? backFrames : frontFrames
            let main = mainFrames[0]
            // Both independent sensors start on their own clock. Frames before
            // their intersection are outside the raw take's common window.
            if firstVideoSeconds == nil, main.seconds < subFrames[0].seconds {
                discardPrefix(1, side: mainSide)
                startupMainFramesOutsideCommonWindow += 1
                continue
            }
            let subIndex: Int
            let skew: Double
            switch RealtimeVideoPairingPolicy.select(
                mainSeconds: main.seconds, mainFrameRate: frameRate, subFrameRate: oppositeFrameRate,
                subSampleCount: subFrames.count, requiresLookahead: !endOfStream,
                timestamp: { subFrames[$0].seconds }
            ) {
            case .waitForSubframe: return
            case .failure(let reason): fail(reason.rawValue); return
            case .pair(let index, let seconds): subIndex = index; skew = seconds
            }
            let sub = subFrames[subIndex]
            if mainSide == .front {
                frontFrames.removeFirst()
                discardPrefix(subIndex, side: .back)
            } else {
                backFrames.removeFirst()
                discardPrefix(subIndex, side: .front)
            }
            maximumObservedSkewSeconds = max(maximumObservedSkewSeconds, skew)
            if skew > 1.5 / oppositeFrameRate { repeatedSubFrames += 1 }
            let pair = SynchronizedPair(
                main: main.sampleBuffer,
                sub: sub.sampleBuffer,
                seconds: main.seconds,
                mainBytes: main.bytes
            )
            guard pendingSynchronizedPair == nil else {
                fail("writer_start_backpressure")
                return
            }
            pendingSynchronizedPair = pair
            if writer == nil && (mainAudioRouteID == nil || pendingAudio.contains(where: Self.hasUsableAudioFormat)) {
                do { try startWriter(for: pair) }
                catch { fail("writer_start_failed: \(String(describing: error as NSError))") }
            }
            guard failureReason == nil else { return }
            // Retain the first video pair until the selected audio route has
            // delivered its format. New frames stay in the bounded queues.
            guard writer != nil else { return }
            renderAndReleasePendingPair(pair)
        }
    }

    private func renderAndReleasePendingPair(_ pair: SynchronizedPair) {
        renderAndAppend(pair)
        // A renderer failure has already cleared and released this pair.
        guard pendingSynchronizedPair != nil else { return }
        pendingSynchronizedPair = nil
        releaseVideoReservation(pair.mainBytes)
    }

    private var oppositeFrameRate: Double {
        // A single input's tolerance is bounded by the slower camera cadence.
        mainSide == .front ? backFrameRate : frontFrameRate
    }

    private func resolveSourceTimelineOrigin() -> Bool {
        guard let sourceTimelineOriginProvider else { return true }
        if sourceTimelineOriginSeconds != nil { return true }
        guard let origin = sourceTimelineOriginProvider() else { return false }
        guard origin.isFinite else { fail("invalid_source_timeline_origin"); return false }
        sourceTimelineOriginSeconds = origin
        let frontPreroll = frontFrames.prefix { $0.seconds < origin }.count
        let backPreroll = backFrames.prefix { $0.seconds < origin }.count
        discardPrefix(frontPreroll, side: .front); discardPrefix(backPreroll, side: .back)
        startupPrerollFrameCount += frontPreroll + backPreroll
        return true
    }

    private func acceptAudio(_ sampleBuffer: CMSampleBuffer) {
        guard CMSampleBufferGetNumSamples(sampleBuffer) > 0,
              CMSampleBufferGetPresentationTimeStamp(sampleBuffer).isNumeric,
              CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds.isFinite else {
            fail("invalid_audio_sample")
            return
        }
        let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        firstRealtimeAudioSeconds = firstRealtimeAudioSeconds ?? timestamp
        if writer == nil {
            // Bound PCM by bytes and time rather than eight callback packets.
            // This preserves the same startup window as the original writers
            // without retaining several seconds of high-resolution video.
            let bytes = CMSampleBufferGetTotalSampleSize(sampleBuffer)
            let pendingStart = pendingAudio.first.map { CMSampleBufferGetPresentationTimeStamp($0).seconds }
            guard pendingAudio.count < 1_024, bytes <= 16 * 1_024 * 1_024 - pendingAudioBytes,
                  pendingStart.map({ timestamp - $0 <= 6 }) ?? true else {
                fail("audio_start_backpressure")
                return
            }
            pendingAudio.append(sampleBuffer)
            pendingAudioBytes += bytes
            maximumObservedPendingAudioCount = max(maximumObservedPendingAudioCount, pendingAudio.count)
            if let pair = pendingSynchronizedPair,
               pendingAudio.contains(where: Self.hasUsableAudioFormat) {
                do { try startWriter(for: pair) }
                catch { fail("writer_start_failed: \(String(describing: error as NSError))") }
                if writer != nil {
                    renderAndReleasePendingPair(pair)
                    pairAvailableFrames()
                }
            }
            return
        }
        appendAudioSample(sampleBuffer)
    }

    private func startWriter(for pair: SynchronizedPair) throws {
        guard let mainBuffer = CMSampleBufferGetImageBuffer(pair.main),
              CMSampleBufferGetFormatDescription(pair.main) != nil else {
            throw CaptureError.configurationFailed("Realtime PiP main format is missing.")
        }
        let sourceSize = CGSize(
            width: CVPixelBufferGetWidth(mainBuffer),
            height: CVPixelBufferGetHeight(mainBuffer)
        )
        let expectedSize = mainSide == .front ? expectedFrontSize : expectedBackSize
        guard abs(sourceSize.width - expectedSize.width) < 1,
              abs(sourceSize.height - expectedSize.height) < 1 else {
            throw CaptureError.configurationFailed("Realtime PiP source raster changed during recording.")
        }
        let rotation = mainSide == .front ? frontRotationDegrees : backRotationDegrees
        let canvasSize = Self.rotatedSize(sourceSize, by: rotation)
        guard let hardwareEncoder, canvasSize.width == CGFloat(hardwareEncoder.width),
              canvasSize.height == CGFloat(hardwareEncoder.height) else {
            throw CaptureError.configurationFailed("Realtime PiP encoder raster does not match the source.")
        }
        // W4 (LITE1103): use shared CameraMovieWriterFactory for writer creation and validated inputs.
        let writer = try CameraMovieWriterFactory.makeWriter(
            outputURL: outputURL,
            fileType: .mov,
            metadata: metadata,
            removesExistingFile: false
        )
        // AUDIT1113: a killed take keeps the live PiP up to its last fragment. A recorder
        // failure still deletes this derivative; the front/back originals are the take.
        RecordingMovieFragments.apply(to: writer)
        // Compressed VT samples are muxed directly. No second encode at stop.
        let videoInput: AVAssetWriterInput
        do {
            videoInput = try CameraMovieWriterFactory.addValidatedInput(
                to: writer,
                mediaType: .video,
                outputSettings: nil,
                expectsMediaDataInRealTime: true,
                transform: .identity
            )
        } catch {
            throw CaptureError.configurationFailed("Realtime PiP writer inputs could not be added.")
        }
        let audioInput: AVAssetWriterInput?
        if mainAudioRouteID != nil,
           let audioSample = pendingAudio.first(where: Self.hasUsableAudioFormat),
           let audioFormat = CMSampleBufferGetFormatDescription(audioSample) {
            // AUDIT1113 (B2): validated settings; a source the encoder cannot take records the
            // live PiP without sound instead of raising an uncatchable exception.
            if let settings = SafeAudioWriterSettings.resolve(
                sourceFormat: audioFormat, writer: writer, label: "realtime_pip") {
                audioInput = try? CameraMovieWriterFactory.addValidatedInput(
                    to: writer,
                    mediaType: .audio,
                    outputSettings: settings,
                    sourceFormatHint: audioFormat,
                    expectsMediaDataInRealTime: true
                )
            } else {
                audioInput = nil
                audioSettingsUnavailable = true
            }
        } else {
            audioInput = nil
        }
        guard audioInput != nil || mainAudioRouteID == nil || audioSettingsUnavailable else {
            throw CaptureError.configurationFailed("Realtime PiP writer inputs could not be added.")
        }
        guard writer.startWriting() else {
            throw writer.error ?? CaptureError.configurationFailed("Realtime PiP writer could not start.")
        }
        writer.startSession(atSourceTime: .zero)
        self.writer = writer
        self.videoInput = videoInput
        self.audioInput = audioInput
        firstVideoSeconds = pair.seconds
        let stagedAudio = pendingAudio
        pendingAudio.removeAll(keepingCapacity: true)
        pendingAudioBytes = 0
        stagedAudio.forEach(appendAudioSample)
    }

    private func renderAndAppend(_ pair: SynchronizedPair) {
        guard failureReason == nil,
              videoInput != nil, let hardwareEncoder,
              writer != nil, let origin = firstVideoSeconds else {
            fail("video_writer_unavailable")
            return
        }
        guard let mainBuffer = CMSampleBufferGetImageBuffer(pair.main),
              let subBuffer = CMSampleBufferGetImageBuffer(pair.sub) else {
            fail("invalid_synchronized_pair")
            return
        }
        let snapshot = state.snapshot(atHostTimeSeconds: pair.seconds)
        guard let snapshot,
              snapshot.configuration.mode == .pictureInPicture,
              (snapshot.configuration.mainPane == .front ? DualCaptureCameraSide.front : .back) == mainSide else {
            fail("pip_configuration_changed")
            return
        }
        if snapshot.hasMissingRequiredDashboardMap {
            fail("dashboard_map_snapshot_unavailable")
            return
        }
        let mainRotation = mainSide == .front ? frontRotationDegrees : backRotationDegrees
        let subRotation = mainSide == .front ? backRotationDegrees : frontRotationDegrees
        let mainTransform = CGAffineTransform(rotationAngle: mainRotation * .pi / 180)
        let subTransform = CGAffineTransform(rotationAngle: subRotation * .pi / 180)
        let canvasSize = Self.rotatedSize(
            CGSize(width: CVPixelBufferGetWidth(mainBuffer), height: CVPixelBufferGetHeight(mainBuffer)),
            by: mainRotation
        )
        let canvas = CGRect(origin: .zero, size: canvasSize)
        var output = DualCapturePiPCompositor.composeFrame(
            main: CIImage(cvPixelBuffer: mainBuffer),
            sub: CIImage(cvPixelBuffer: subBuffer),
            canvasExtent: canvas,
            configuration: snapshot.configuration,
            mainTransform: mainTransform,
            subTransform: subTransform
        )
        if let style = snapshot.hudStyle,
           let timestamp = snapshot.presentationTimestamp(atHostSeconds: pair.seconds) {
            // PIPBG1003A: telemetry changes at sensor cadence; reuse its bitmap
            // between updates instead of redrawing large HUD text at video FPS.
            // GPSHUD1004: GPS loss or recovery shows on the next frame.
            if cachedHUDOverlay == nil || pair.seconds - cachedHUDTime >= 0.2
                || cachedHUDSignature?.hasLocation != (snapshot.hudState != nil) {
                cachedHUDTime = pair.seconds
                let signature = RideHUDOverlaySignature(state: snapshot.hudState, timestamp: timestamp,
                                                        mapImage: snapshot.mapImage)
                if cachedHUDOverlay == nil || signature != cachedHUDSignature {
                    cachedHUDOverlay = RideHUDVideoProcessor.makeOverlayFrame(style: style, state: snapshot.hudState,
                        timestamp: timestamp,
                        measurementSystem: snapshot.measurementSystem, sourceExtent: canvas,
                        layout: snapshot.hudLayout, mapImage: snapshot.mapImage)
                    cachedHUDSignature = signature
                    hudOverlayDraws += 1
                }
            }
            let overlay = cachedHUDOverlay!
            output = overlay.composited(over: output).cropped(to: canvas)
        }
        var pixelBuffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(kCFAllocatorDefault,
            hardwareEncoder.pixelBufferPool,
            [kCVPixelBufferPoolAllocationThresholdKey: maximumOutputBuffers] as CFDictionary,
            &pixelBuffer) == kCVReturnSuccess, let pixelBuffer else {
            fail("output_pixel_buffer_unavailable")
            return
        }
        renderContext.render(
            output,
            to: pixelBuffer,
            bounds: canvas,
            colorSpace: CGColorSpace(name: CGColorSpace.itur_709) ?? CGColorSpaceCreateDeviceRGB()
        )
        let outputSeconds = pair.seconds - origin
        guard outputSeconds >= 0, outputSeconds.isFinite else { fail("invalid_output_clock"); return }
        do {
            try hardwareEncoder.encode(pixelBuffer,
                presentationTime: CMTime(seconds: outputSeconds, preferredTimescale: 60_000),
                duration: CMTime(seconds: 1 / frameRate, preferredTimescale: 60_000)) { [weak self] status, flags, sample in
                guard let self else { return }
                let sampleBox = UncheckedSendableBox(sample)
                self.queue.async {
                    let sample = sampleBox.value
                    guard self.failureReason == nil else { return }
                    guard status == noErr, !flags.contains(.frameDropped), let sample,
                          let format = CMSampleBufferGetFormatDescription(sample) else {
                        self.fail("hardware_encoded_frame_failed:\(status)"); return
                    }
                    let dimensions = CMVideoFormatDescriptionGetDimensions(format)
                    guard dimensions.width == hardwareEncoder.width, dimensions.height == hardwareEncoder.height,
                          self.pendingCompressedVideo.count < 32 else {
                        self.fail("encoded_raster_or_backpressure_mismatch"); return
                    }
                    self.pendingCompressedVideo.append(sample)
                    self.drainCompressedVideo()
                }
            }
            renderedFrameCount += 1
        } catch {
            fail(String(describing: error))
        }
    }

    private func drainCompressedVideo() {
        guard !isFinished, failureReason == nil, let input = videoInput else { return }
        guard writer?.status == .writing else { fail("video_writer_terminal_error"); return }
        while input.isReadyForMoreMediaData, !pendingCompressedVideo.isEmpty {
            guard input.append(pendingCompressedVideo.removeFirst()) else {
                fail(writer?.error?.localizedDescription ?? "video_append_failed"); return
            }
            encodedFrameCount += 1
        }
        if !pendingCompressedVideo.isEmpty, !videoDrainRequested {
            videoBlockedAt = videoBlockedAt ?? ProcessInfo.processInfo.systemUptime
            guard ProcessInfo.processInfo.systemUptime - (videoBlockedAt ?? 0) < 15 else {
                fail("video_writer_backpressure_timeout"); return
            }
            videoDrainRequested = true
            // Live sources cannot keep a requestMediaDataWhenReady block active
            // while empty. Retry only a bounded, nonempty writer queue.
            queue.asyncAfter(deadline: .now() + .milliseconds(2)) { [weak self] in
                guard let self else { return }
                self.videoDrainRequested = false
                self.drainCompressedVideo()
            }
        }
        if pendingCompressedVideo.isEmpty { videoBlockedAt = nil }
        finishWriterIfDrained()
    }

    private func appendAudioSample(_ sampleBuffer: CMSampleBuffer) {
        guard failureReason == nil,
              let audioInput,
              let origin = firstVideoSeconds else {
            if writer != nil, mainAudioRouteID != nil, !audioSettingsUnavailable { fail("audio_writer_unavailable") }
            return
        }
        guard let pts = sampleTimestamp(sampleBuffer), pts >= origin,
              let retimed = Self.retimed(sampleBuffer, originSeconds: origin) else {
            return
        }
        guard pendingWriterAudio.count < 64 else { fail("audio_writer_backpressure"); return }
        pendingWriterAudio.append(retimed)
        drainWriterAudio(audioInput)
    }

    private func drainWriterAudio(_ input: AVAssetWriterInput) {
        guard !isFinished, failureReason == nil else { return }
        guard writer?.status == .writing else { fail("audio_writer_terminal_error"); return }
        while input.isReadyForMoreMediaData, !pendingWriterAudio.isEmpty {
            guard input.append(pendingWriterAudio.removeFirst()) else {
                fail(writer?.error?.localizedDescription ?? "audio_append_failed"); return
            }
        }
        if !pendingWriterAudio.isEmpty, !audioDrainRequested {
            audioBlockedAt = audioBlockedAt ?? ProcessInfo.processInfo.systemUptime
            guard ProcessInfo.processInfo.systemUptime - (audioBlockedAt ?? 0) < 15 else {
                fail("audio_writer_backpressure_timeout"); return
            }
            audioDrainRequested = true
            let inputBox = UncheckedSendableBox(input)
            queue.asyncAfter(deadline: .now() + .milliseconds(2)) { [weak self] in
                guard let self else { return }
                self.audioDrainRequested = false
                self.drainWriterAudio(inputBox.value)
            }
        }
        if pendingWriterAudio.isEmpty { audioBlockedAt = nil }
        finishWriterIfDrained()
    }

    private func finishOnQueue(completion: @escaping (URL?) -> Void) {
        guard !isFinished else {
            completion(nil)
            return
        }
        pairAvailableFrames(endOfStream: true)
        if failureReason != nil {
            cleanupFailedOutput()
            completion(nil)
            return
        }
        guard writer != nil, videoInput != nil, renderedFrameCount > 0 else {
            fail("no_realtime_frames")
            cleanupFailedOutput()
            completion(nil)
            return
        }
        let pendingMainFrames = mainSide == .front ? frontFrames : backFrames
        guard pendingMainFrames.isEmpty, pendingSynchronizedPair == nil else {
            fail("trailing_main_frame_unpaired")
            completion(nil)
            return
        }
        releasePendingVideoFrames()
        completingEncoder = true
        finishCompletion = completion
        do { try hardwareEncoder?.complete() }
        catch { fail(String(describing: error)); return }
        // VT complete has emitted every callback; drain their queued consumers
        // before finishing passthrough. A slow writer waits without losing frames.
        queue.async { [self] in
            encodingCompleted = true
            drainCompressedVideo()
            if let audioInput { drainWriterAudio(audioInput) }
            finishWriterIfDrained()
        }
    }

    private func finishWriterIfDrained() {
        guard completingEncoder, encodingCompleted, !isFinished,
              pendingCompressedVideo.isEmpty, pendingWriterAudio.isEmpty,
              let writer, let videoInput, let completion = finishCompletion else { return }
        guard encodedFrameCount == renderedFrameCount else {
            fail("hardware_encoder_frame_count_mismatch"); return
        }
        isFinished = true
        finishCompletion = nil
        videoInput.markAsFinished(); audioInput?.markAsFinished()
        let writerBox = UncheckedSendableBox(writer)
        writer.finishWriting { [self] in
            // REVTOP1027: the inner closure captures `self` explicitly (Swift 6 capture rule).
            queue.async { [self] in
                let writer = writerBox.value
                guard writer.status == .completed,
                      let attributes = try? FileManager.default.attributesOfItem(atPath: outputURL.path),
                      let fileSize = (attributes[.size] as? NSNumber)?.int64Value,
                      fileSize > 0 else {
                    let message = writer.error?.localizedDescription ?? "writer_finish_failed"
                    fail("writer_finish_failed: \(message)")
                    completion(nil)
                    return
                }
                completion(outputURL)
            }
        }
    }

    private func sampleTimestamp(_ sampleBuffer: CMSampleBuffer) -> Double? {
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        return time.isNumeric && time.seconds.isFinite ? time.seconds : nil
    }

    private static func hasUsableAudioFormat(_ sampleBuffer: CMSampleBuffer) -> Bool {
        CMSampleBufferGetNumSamples(sampleBuffer) > 0
            && CMSampleBufferGetFormatDescription(sampleBuffer) != nil
            && CMSampleBufferGetPresentationTimeStamp(sampleBuffer).isNumeric
    }

    private static func retimed(_ sampleBuffer: CMSampleBuffer, originSeconds: Double) -> CMSampleBuffer? {
        guard CMSampleBufferGetNumSamples(sampleBuffer) > 0 else { return nil }
        var timing = CMSampleTimingInfo()
        guard CMSampleBufferGetSampleTimingInfo(
            sampleBuffer,
            at: 0,
            timingInfoOut: &timing
        ) == noErr else { return nil }
        let outputSeconds = timing.presentationTimeStamp.seconds - originSeconds
        guard outputSeconds.isFinite, outputSeconds >= 0 else { return nil }
        timing.presentationTimeStamp = CMTime(
            seconds: outputSeconds,
            preferredTimescale: Int32(max(600, Int(timing.presentationTimeStamp.timescale)))
        )
        timing.decodeTimeStamp = .invalid
        var retimedBuffer: CMSampleBuffer?
        guard CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: sampleBuffer,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleBufferOut: &retimedBuffer
        ) == noErr else { return nil }
        return retimedBuffer
    }

    private static func rotatedSize(_ size: CGSize, by degrees: CGFloat) -> CGSize {
        let bounds = CGRect(origin: .zero, size: size)
            .applying(CGAffineTransform(rotationAngle: degrees * .pi / 180))
            .standardized
        return CGSize(width: max(2, floor(bounds.width / 2) * 2), height: max(2, floor(bounds.height / 2) * 2))
    }

    private func fail(_ reason: String) {
        guard !(isFinished && writer?.status == .completed) else { return }
        lock.lock()
        if storedFailure == nil { storedFailure = reason }
        lock.unlock()
        writer?.cancelWriting()
        cleanupFailedOutput()
        if let completion = finishCompletion {
            finishCompletion = nil; isFinished = true; completion(nil)
        }
    }

    private func cleanupFailedOutput() {
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try? FileManager.default.removeItem(at: outputURL)
        }
        writer = nil
        videoInput = nil
        audioInput = nil
        pendingCompressedVideo.removeAll(); pendingWriterAudio.removeAll()
        releasePendingVideoFrames()
        pendingAudio.removeAll(); pendingAudioBytes = 0
    }

    private func releasePendingVideoFrames() {
        let bytes = frontFrames.reduce(0) { $0 + $1.bytes }
            + backFrames.reduce(0) { $0 + $1.bytes }
            + (pendingSynchronizedPair?.mainBytes ?? 0)
        frontFrames.removeAll(); backFrames.removeAll(); pendingSynchronizedPair = nil
        releaseVideoReservation(bytes)
    }
}
