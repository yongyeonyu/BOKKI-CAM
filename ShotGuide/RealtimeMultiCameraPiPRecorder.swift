@preconcurrency import AVFoundation
@preconcurrency import CoreImage
import CoreMedia
import CameraCore
import Foundation
import MultiCameraModes
import VideoToolbox

struct RealtimeMultiCameraPiPRecordingRequest: Sendable {
    let state: RealtimeMultiCameraPiPState
    let admissionFailure: String?

    init(state: RealtimeMultiCameraPiPState, admissionFailure: String? = nil) {
        self.state = state
        self.admissionFailure = admissionFailure
    }
}

/// PIPBG1003A: A foreground-only real-time derivative. It accepts capture
/// samples on a bounded serial queue and never blocks either AVCapture queue.
/// The two source movies remain the authoritative take if any part of this
/// derivative cannot keep up or preserve frame alignment.
final class RealtimeMultiCameraPiPRecorder: @unchecked Sendable {
    private struct QueuedVideo {
        let sampleBuffer: CMSampleBuffer
        let seconds: Double
    }

    private struct SynchronizedPair {
        let main: CMSampleBuffer
        let sub: CMSampleBuffer
        let seconds: Double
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
    private let maximumQueuedCallbacks = 4
    private let maximumPendingFramesPerSide = 2
    private var queuedCallbacks = 0
    private var acceptingSamples = true
    private var storedFailure: String?
    private var frontFrames: [QueuedVideo] = []
    private var backFrames: [QueuedVideo] = []
    private var pendingSynchronizedPair: SynchronizedPair?
    private var pendingAudio: [CMSampleBuffer] = []
    private var firstVideoSeconds: Double?
    private var lastVideoSeconds: Double?
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private let renderContext = CIContext(options: [.cacheIntermediates: false])
    private var renderedFrameCount = 0
    private var maximumObservedSkewSeconds = 0.0
    private var cachedHUDOverlay: CIImage?
    private var cachedHUDTime = -Double.infinity
    private var cachedHUDHasLocation: Bool?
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
        metadata: [AVMetadataItem]
    ) throws {
        guard !FileManager.default.fileExists(atPath: outputURL.path) else {
            throw CaptureError.configurationFailed("Realtime PiP output already exists.")
        }
        guard frontSize.width >= 2, frontSize.height >= 2,
              backSize.width >= 2, backSize.height >= 2,
              bitrate > 0, frontFrameRate.isFinite, backFrameRate.isFinite,
              frontFrameRate > 0, backFrameRate > 0 else {
            throw CaptureError.configurationFailed("Realtime PiP capture dimensions or frame rate are invalid.")
        }
        self.state = state
        self.outputURL = outputURL
        self.mainSide = mainSide
        self.mainAudioRouteID = mainAudioRouteID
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

    func enqueueVideo(_ sampleBuffer: CMSampleBuffer, side: DualCaptureCameraSide) {
        guard enqueueCallback() else { return }
        queue.async { [self] in
            defer { callbackDidFinish() }
            guard failureReason == nil, !isFinished else { return }
            acceptVideo(sampleBuffer, side: side)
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
        await withCheckedContinuation { continuation in
            lock.lock()
            acceptingSamples = false
            lock.unlock()
            queue.async { [self] in
                finishOnQueue { result in
                    continuation.resume(returning: result)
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

    private func enqueueCallback() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard acceptingSamples, storedFailure == nil else { return false }
        guard queuedCallbacks < maximumQueuedCallbacks else {
            storedFailure = "writer_backpressure"
            return false
        }
        queuedCallbacks += 1
        return true
    }

    private func callbackDidFinish() {
        lock.lock()
        queuedCallbacks = max(0, queuedCallbacks - 1)
        lock.unlock()
    }

    private func acceptVideo(_ sampleBuffer: CMSampleBuffer, side: DualCaptureCameraSide) {
        let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard timestamp.isNumeric, timestamp.seconds.isFinite,
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            fail("invalid_video_sample")
            return
        }
        let format = CVPixelBufferGetPixelFormatType(buffer)
        if format == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            || format == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange {
            fail("hdr_realtime_renderer_unsupported")
            return
        }
        for (key, expected) in [(kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2),
                                (kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2),
                                (kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2)] {
            if let value = CVBufferCopyAttachment(buffer, key, nil) as? String, value != expected as String {
                fail("source_color_requires_quality_preserving_deferred_renderer")
                return
            }
        }
        let frame = QueuedVideo(sampleBuffer: sampleBuffer, seconds: timestamp.seconds)
        if side == mainSide {
            guard lastVideoSeconds.map({ frame.seconds > $0 + 0.000_001 }) ?? true else {
                fail("main_timestamp_regression")
                return
            }
            lastVideoSeconds = frame.seconds
            if side == .front {
                insert(frame, into: &frontFrames, isMainQueue: true)
            } else {
                insert(frame, into: &backFrames, isMainQueue: true)
            }
        } else {
            if side == .front {
                insert(frame, into: &frontFrames, isMainQueue: false)
            } else {
                insert(frame, into: &backFrames, isMainQueue: false)
            }
        }
        pairAvailableFrames()
    }

    private func insert(_ frame: QueuedVideo, into frames: inout [QueuedVideo], isMainQueue: Bool) {
        guard frames.last.map({ frame.seconds > $0.seconds + 0.000_001 }) ?? true else {
            fail(isMainQueue ? "main_timestamp_regression" : "sub_timestamp_regression")
            return
        }
        frames.append(frame)
        if frames.count > maximumPendingFramesPerSide {
            fail("frame_synchronization_backpressure")
        }
    }

    private func pairAvailableFrames() {
        guard failureReason == nil, pendingSynchronizedPair == nil else { return }
        while !frontFrames.isEmpty, !backFrames.isEmpty {
            let mainFrames = mainSide == .front ? frontFrames : backFrames
            let subFrames = mainSide == .front ? backFrames : frontFrames
            let main = mainFrames[0]
            let subIndex: Int
            let skew: Double
            switch RealtimeVideoPairingPolicy.select(
                mainSeconds: main.seconds, mainFrameRate: frameRate, subFrameRate: oppositeFrameRate,
                subSampleCount: subFrames.count, timestamp: { subFrames[$0].seconds }
            ) {
            case .waitForSubframe: return
            case .failure(let reason): fail(reason.rawValue); return
            case .pair(let index, let seconds): subIndex = index; skew = seconds
            }
            let sub = subFrames[subIndex]
            if mainSide == .front {
                frontFrames.removeFirst()
                if subIndex > 0 { backFrames.removeFirst(subIndex) }
            } else {
                backFrames.removeFirst()
                if subIndex > 0 { frontFrames.removeFirst(subIndex) }
            }
            maximumObservedSkewSeconds = max(maximumObservedSkewSeconds, skew)
            let pair = SynchronizedPair(
                main: main.sampleBuffer,
                sub: sub.sampleBuffer,
                seconds: main.seconds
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
            renderAndAppend(pair)
            pendingSynchronizedPair = nil
        }
    }

    private var oppositeFrameRate: Double {
        // A single input's tolerance is bounded by the slower camera cadence.
        mainSide == .front ? backFrameRate : frontFrameRate
    }

    private func acceptAudio(_ sampleBuffer: CMSampleBuffer) {
        guard CMSampleBufferGetNumSamples(sampleBuffer) > 0,
              CMSampleBufferGetPresentationTimeStamp(sampleBuffer).isNumeric else {
            fail("invalid_audio_sample")
            return
        }
        if writer == nil {
            guard pendingAudio.count < 8 else {
                fail("audio_start_backpressure")
                return
            }
            pendingAudio.append(sampleBuffer)
            if let pair = pendingSynchronizedPair,
               pendingAudio.contains(where: Self.hasUsableAudioFormat) {
                do { try startWriter(for: pair) }
                catch { fail("writer_start_failed: \(String(describing: error as NSError))") }
                if writer != nil {
                    renderAndAppend(pair)
                    pendingSynchronizedPair = nil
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
        guard canvasSize.width >= 2, canvasSize.height >= 2,
              Double(canvasSize.width * canvasSize.height) * frameRate <= 72_000_000 else {
            throw CaptureError.configurationFailed("Realtime PiP raster exceeds the foreground rendering budget.")
        }
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
        writer.metadata = metadata
        let settings: [String: Any] = [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: Int(canvasSize.width),
            AVVideoHeightKey: Int(canvasSize.height),
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoExpectedSourceFrameRateKey: Int(frameRate.rounded()),
                AVVideoAllowFrameReorderingKey: false,
                kVTCompressionPropertyKey_RealTime as String: true
            ]
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        videoInput.expectsMediaDataInRealTime = true
        videoInput.transform = .identity
        let audioInput: AVAssetWriterInput?
        if mainAudioRouteID != nil,
           let audioSample = pendingAudio.first(where: Self.hasUsableAudioFormat),
           let audioFormat = CMSampleBufferGetFormatDescription(audioSample) {
            let streamDescription = CMAudioFormatDescriptionGetStreamBasicDescription(audioFormat)?.pointee
            let channels = Int(streamDescription?.mChannelsPerFrame ?? 1)
            let sampleRate = streamDescription?.mSampleRate ?? 48_000
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: channels,
                AVEncoderBitRateKey: 192_000
            ], sourceFormatHint: audioFormat)
            input.expectsMediaDataInRealTime = true
            audioInput = input
        } else {
            audioInput = nil
        }
        guard audioInput != nil || mainAudioRouteID == nil,
              writer.canAdd(videoInput), audioInput.map({ writer.canAdd($0) }) ?? true else {
            throw CaptureError.configurationFailed("Realtime PiP writer inputs could not be added.")
        }
        writer.add(videoInput)
        if let audioInput { writer.add(audioInput) }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(canvasSize.width),
                kCVPixelBufferHeightKey as String: Int(canvasSize.height),
                kCVPixelBufferIOSurfacePropertiesKey as String: [:]
            ]
        )
        guard writer.startWriting() else {
            throw writer.error ?? CaptureError.configurationFailed("Realtime PiP writer could not start.")
        }
        writer.startSession(atSourceTime: .zero)
        self.writer = writer
        self.videoInput = videoInput
        self.audioInput = audioInput
        pixelBufferAdaptor = adaptor
        firstVideoSeconds = pair.seconds
        let stagedAudio = pendingAudio
        pendingAudio.removeAll(keepingCapacity: true)
        stagedAudio.forEach(appendAudioSample)
    }

    private func renderAndAppend(_ pair: SynchronizedPair) {
        guard failureReason == nil,
              let input = videoInput,
              let adaptor = pixelBufferAdaptor,
              let writer,
              let origin = firstVideoSeconds,
              input.isReadyForMoreMediaData else {
            fail("video_writer_backpressure")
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
            let hasLocation = snapshot.hudState != nil
            if cachedHUDOverlay == nil || pair.seconds - cachedHUDTime >= 0.2
                || cachedHUDHasLocation != hasLocation {
                cachedHUDOverlay = RideHUDVideoProcessor.makeOverlayFrame(style: style, state: snapshot.hudState,
                    timestamp: timestamp,
                    measurementSystem: snapshot.measurementSystem, sourceExtent: canvas,
                    layout: snapshot.hudLayout, mapImage: snapshot.mapImage)
                cachedHUDTime = pair.seconds
                cachedHUDHasLocation = hasLocation
            }
            let overlay = cachedHUDOverlay!
            output = overlay.composited(over: output).cropped(to: canvas)
        }
        var pixelBuffer: CVPixelBuffer?
        guard let pixelBufferPool = adaptor.pixelBufferPool,
              CVPixelBufferPoolCreatePixelBuffer(
            kCFAllocatorDefault,
            pixelBufferPool,
            &pixelBuffer
        ) == kCVReturnSuccess, let pixelBuffer else {
            fail("output_pixel_buffer_unavailable")
            return
        }
        renderContext.render(
            output,
            to: pixelBuffer,
            bounds: canvas,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        let outputSeconds = pair.seconds - origin
        guard outputSeconds >= 0, outputSeconds.isFinite,
              adaptor.append(
                pixelBuffer,
                withPresentationTime: CMTime(seconds: outputSeconds, preferredTimescale: 60_000)
              ) else {
            fail(writer.error.map { "video_append_failed: \($0.localizedDescription)" } ?? "video_append_failed")
            return
        }
        renderedFrameCount += 1
    }

    private func appendAudioSample(_ sampleBuffer: CMSampleBuffer) {
        guard failureReason == nil,
              let audioInput,
              let origin = firstVideoSeconds,
              audioInput.isReadyForMoreMediaData else {
            if writer != nil { fail("audio_writer_backpressure") }
            return
        }
        guard let pts = sampleTimestamp(sampleBuffer), pts >= origin,
              let retimed = Self.retimed(sampleBuffer, originSeconds: origin) else {
            return
        }
        guard audioInput.append(retimed) else {
            fail(writer?.error.map { "audio_append_failed: \($0.localizedDescription)" } ?? "audio_append_failed")
            return
        }
    }

    private func finishOnQueue(completion: @escaping (URL?) -> Void) {
        guard !isFinished else {
            completion(nil)
            return
        }
        isFinished = true
        if failureReason != nil {
            cleanupFailedOutput()
            completion(nil)
            return
        }
        guard let writer, let videoInput, renderedFrameCount > 0 else {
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
        videoInput.markAsFinished()
        audioInput?.markAsFinished()
        writer.finishWriting { [self] in
            queue.async {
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
        lock.lock()
        if storedFailure == nil { storedFailure = reason }
        lock.unlock()
        writer?.cancelWriting()
        cleanupFailedOutput()
    }

    private func cleanupFailedOutput() {
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try? FileManager.default.removeItem(at: outputURL)
        }
        writer = nil
        videoInput = nil
        audioInput = nil
        pixelBufferAdaptor = nil
    }
}
