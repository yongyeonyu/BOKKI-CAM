@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import CameraCore

enum HorizonLockRecorderError: LocalizedError {
    case alreadyFinished
    case invalidSample
    case missingVideo
    case missingAudio
    case writer(String)
    case pendingMedia

    var errorDescription: String? {
        switch self {
        case .alreadyFinished: "Horizon Lock recorder is already finished."
        case .invalidSample: "Horizon Lock received an invalid media sample."
        case .missingVideo: "Horizon Lock recording contains no video frames."
        case .missingAudio: "Horizon Lock recording contains no audio frames."
        case .writer(let message): message
        case .pendingMedia: "Horizon Lock media was still pending when recording ended."
        }
    }
}

struct HorizonLockRecordingReadback: Sendable {
    let receivedVideoFrames: Int
    let writtenVideoFrames: Int
    let receivedAudioSamples: Int
    let writtenAudioSamples: Int
    let droppedVideoFrames: Int
    let droppedAudioSamples: Int
    /// Original capture-clock PTS used as this movie's local zero. MultiCam
    /// derivatives share the original recording epoch; standalone recordings
    /// continue to use their first corrected video frame.
    let videoTimelineOriginSeconds: Double?
}

/// A real-time writer for normal Video + audio. Video samples have already
/// passed through HorizonLockFrameProcessor, so this writer never uses a
/// static track transform for horizon correction.
final class HorizonLockRecorder: HorizonLockMediaSink, @unchecked Sendable {
    private struct PendingAudio {
        let sampleBuffer: CMSampleBuffer
        let sourceSeconds: Double
    }

    private let lock = NSLock()
    private let outputURL: URL
    private let requestedVideoSettings: [String: Any]
    private let metadata: [AVMetadataItem]
    private let includeAudio: Bool
    /// Track transform (rotation) baked into the recorded file so a portrait
    /// take is stored upright. Fixed at start from the capture orientation, so
    /// the video stays locked to the orientation recording began in.
    private let trackTransform: CGAffineTransform
    /// Target aspect in the upright/displayed movie coordinate space. Nil
    /// preserves the full processed Horizon raster.
    private let finalDisplayAspectRatio: CGFloat?
    private let forceLandscape: Bool
    private let sourceTimelineOriginProvider: (() -> Double?)?
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var originSourceSeconds: Double?
    private var pauseAnchorSourceSeconds: Double?
    private var pauseOffsetSeconds = 0.0
    private var pauseNeedsAlignment = false
    private var lastAcceptedSourceEndSeconds: Double?
    private var lastVideoOutputSeconds: Double?
    private var pendingVideo: [CMSampleBuffer] = []
    private var pendingAudio: [PendingAudio] = []
    private var receivedVideoFrames = 0
    private var writtenVideoFrames = 0
    private var receivedAudioSamples = 0
    private var writtenAudioSamples = 0
    private var droppedVideoFrames = 0
    private var droppedAudioSamples = 0
    private var failure: Error?
    private var paused = false
    private var didFinish = false
    private var writerAppliedFinalAspectCrop = false

    init(
        outputURL: URL,
        videoSettings: [String: Any],
        metadata: [AVMetadataItem],
        includeAudio: Bool = true,
        trackTransform: CGAffineTransform = .identity,
        finalDisplayAspectRatio: CGFloat? = nil,
        forceLandscape: Bool = false,
        sourceTimelineOriginProvider: (() -> Double?)? = nil
    ) throws {
        guard !FileManager.default.fileExists(atPath: outputURL.path) else {
            throw HorizonLockRecorderError.writer("Horizon Lock output URL already exists.")
        }
        self.outputURL = outputURL
        requestedVideoSettings = videoSettings
        self.metadata = metadata
        self.includeAudio = includeAudio
        self.trackTransform = trackTransform
        self.finalDisplayAspectRatio = finalDisplayAspectRatio
        self.forceLandscape = forceLandscape
        self.sourceTimelineOriginProvider = sourceTimelineOriginProvider
    }

    func appendVideo(_ sampleBuffer: CMSampleBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard !didFinish, failure == nil, !paused,
              let sourceSeconds = timestampSeconds(from: sampleBuffer),
              let format = CMSampleBufferGetFormatDescription(sampleBuffer),
              CMSampleBufferGetNumSamples(sampleBuffer) > 0 else {
            if !didFinish, !paused { droppedVideoFrames += 1 }
            return
        }
        receivedVideoFrames += 1
        if originSourceSeconds == nil {
            if let sourceTimelineOriginProvider {
                guard let commonOrigin = sourceTimelineOriginProvider(), commonOrigin.isFinite else {
                    // The synchronized recording epoch has not been chosen.
                    // Ignore preview/preroll frames rather than letting one
                    // camera establish an earlier, role-specific zero.
                    return
                }
                originSourceSeconds = commonOrigin
            } else {
                originSourceSeconds = sourceSeconds
            }
        }
        guard !isBeforeTimelineOrigin(sourceSeconds) else {
            droppedVideoFrames += 1
            return
        }
        let outputSeconds = rebasedSeconds(for: sourceSeconds)
        if let lastVideoOutputSeconds, outputSeconds <= lastVideoOutputSeconds + 0.000_001 {
            droppedVideoFrames += 1
            return
        }
        do {
            if writer == nil { try startWriter(format: format, sampleBuffer: sampleBuffer) }
            guard let retimed = retimedSampleBuffer(sampleBuffer, outputSeconds: outputSeconds) else {
                throw HorizonLockRecorderError.invalidSample
            }
            pendingVideo.append(retimed)
            lastVideoOutputSeconds = outputSeconds
            updateAcceptedSourceEnd(
                sourceSeconds + max(0, CMTimeGetSeconds(CMSampleBufferGetDuration(sampleBuffer)))
            )
            flushPendingVideo()
            flushPendingAudio()
        } catch {
            failure = error
        }
    }

    func appendAudio(_ sampleBuffer: CMSampleBuffer, routeID: String) {
        lock.lock()
        defer { lock.unlock() }
        guard includeAudio, !didFinish, failure == nil, !paused,
              CMSampleBufferGetNumSamples(sampleBuffer) > 0,
              let sourceSeconds = timestampSeconds(from: sampleBuffer) else {
            if !didFinish, !paused { droppedAudioSamples += 1 }
            return
        }
        _ = routeID
        receivedAudioSamples += 1
        guard originSourceSeconds != nil, writer != nil, audioInput != nil else {
            guard pendingAudio.count < 96 else {
                droppedAudioSamples += 1
                return
            }
            pendingAudio.append(PendingAudio(sampleBuffer: sampleBuffer, sourceSeconds: sourceSeconds))
            return
        }
        guard !isBeforeTimelineOrigin(sourceSeconds) else {
            // Keep audio on the selected source-clock origin instead of
            // clamping earlier samples to zero and shifting them ahead.
            droppedAudioSamples += 1
            return
        }
        do {
            try appendAudioSample(sampleBuffer, sourceSeconds: sourceSeconds)
            flushPendingAudio()
        } catch {
            failure = error
        }
    }

    func setPaused(_ paused: Bool) {
        lock.lock()
        defer { lock.unlock() }
        guard !didFinish, self.paused != paused else { return }
        self.paused = paused
        if paused {
            pauseAnchorSourceSeconds = lastAcceptedSourceEndSeconds ?? originSourceSeconds
            pauseNeedsAlignment = pauseAnchorSourceSeconds != nil
        } else {
            pauseNeedsAlignment = pauseAnchorSourceSeconds != nil
        }
    }

    func cancel() {
        lock.lock()
        guard !didFinish else {
            lock.unlock()
            return
        }
        didFinish = true
        let writer = self.writer
        self.writer = nil
        videoInput = nil
        audioInput = nil
        pendingVideo.removeAll()
        pendingAudio.removeAll()
        lock.unlock()
        writer?.cancelWriting()
        removeOutputFile()
    }

    func finish() async throws -> URL {
        let preparation: Result<
            (AVAssetWriter, AVAssetWriterInput, AVAssetWriterInput?),
            Error
        > = lock.withLock {
            guard !didFinish else {
                return .failure(HorizonLockRecorderError.alreadyFinished)
            }
            didFinish = true
            flushPendingVideo()
            flushPendingAudio()
            if let failure { return .failure(failure) }
            guard let writer, let videoInput else {
                return .failure(HorizonLockRecorderError.missingVideo)
            }
            return .success((writer, videoInput, audioInput))
        }
        let state: (AVAssetWriter, AVAssetWriterInput, AVAssetWriterInput?)
        switch preparation {
        case .success(let prepared):
            state = prepared
        case .failure(let error):
            if let recorderError = error as? HorizonLockRecorderError,
               case .alreadyFinished = recorderError {
                throw error
            }
            cleanup()
            throw error
        }

        for _ in 0..<500 {
            let pending = lock.withLock { () -> Bool in
                flushPendingVideo()
                flushPendingAudio()
                return !pendingVideo.isEmpty || !pendingAudio.isEmpty
            }
            if !pending { break }
            if let failure = lock.withLock({ failure }) {
                cleanup()
                throw failure
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let finalState = lock.withLock {
            (failure, writtenVideoFrames, writtenAudioSamples, !pendingVideo.isEmpty || !pendingAudio.isEmpty)
        }
        if let failure = finalState.0 {
            cleanup()
            throw failure
        }
        guard finalState.1 > 0 else {
            cleanup()
            throw HorizonLockRecorderError.missingVideo
        }
        guard !includeAudio || finalState.2 > 0 else {
            cleanup()
            throw HorizonLockRecorderError.missingAudio
        }
        guard !finalState.3 else {
            cleanup()
            throw HorizonLockRecorderError.pendingMedia
        }

        state.1.markAsFinished()
        state.2?.markAsFinished()
        await withCheckedContinuation { continuation in
            state.0.finishWriting { continuation.resume() }
        }
        guard state.0.status == .completed else {
            let error = HorizonLockRecorderError.writer(
                state.0.error?.localizedDescription ?? "Horizon Lock writer did not complete."
            )
            cleanup()
            throw error
        }
        CameraDiagnostics.shared.record("horizon_lock_recording_finished", fields: [
            "received_video_frames": String(receivedVideoFrames),
            "written_video_frames": String(writtenVideoFrames),
            "received_audio_samples": String(receivedAudioSamples),
            "written_audio_samples": String(writtenAudioSamples),
            "dropped_video_frames": String(droppedVideoFrames),
            "dropped_audio_samples": String(droppedAudioSamples),
            "writer_final_aspect_crop_applied": String(didApplyFinalAspectCrop)
        ])
        return outputURL
    }

    var readback: HorizonLockRecordingReadback {
        lock.withLock {
            HorizonLockRecordingReadback(
                receivedVideoFrames: receivedVideoFrames,
                writtenVideoFrames: writtenVideoFrames,
                receivedAudioSamples: receivedAudioSamples,
                writtenAudioSamples: writtenAudioSamples,
                droppedVideoFrames: droppedVideoFrames,
                droppedAudioSamples: droppedAudioSamples,
                videoTimelineOriginSeconds: originSourceSeconds
            )
        }
    }

    var didApplyFinalAspectCrop: Bool {
        lock.withLock { writerAppliedFinalAspectCrop }
    }

    private func startWriter(format: CMFormatDescription, sampleBuffer: CMSampleBuffer) throws {
        try? FileManager.default.removeItem(at: outputURL)
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
        writer.metadata = metadata
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            throw HorizonLockRecorderError.invalidSample
        }
        let outputDimensions = HorizonLockOutputDimensions(
            width: CVPixelBufferGetWidth(pixelBuffer),
            height: CVPixelBufferGetHeight(pixelBuffer)
        )
        guard outputDimensions.isValid else {
            throw HorizonLockRecorderError.invalidSample
        }
        var settings = requestedVideoSettings
        var writerDimensions = CGSize(
            width: CGFloat(outputDimensions.width),
            height: CGFloat(outputDimensions.height)
        )
        if let finalDisplayAspectRatio,
           let cropDimensions = finalCropDimensions(
               source: CGSize(
                   width: CGFloat(outputDimensions.width),
                   height: CGFloat(outputDimensions.height)
               ),
               displayAspectRatio: finalDisplayAspectRatio
           ), cropDimensions.width <= CGFloat(outputDimensions.width),
           cropDimensions.height <= CGFloat(outputDimensions.height),
           (cropDimensions.width < CGFloat(outputDimensions.width)
                || cropDimensions.height < CGFloat(outputDimensions.height)) {
            writerDimensions = cropDimensions
            settings[AVVideoScalingModeKey] = AVVideoScalingModeResizeAspectFill
            writerAppliedFinalAspectCrop = true
        }
        // The frame processor has already applied the fixed crop. Preserve
        // that reduced native raster even when callers requested larger
        // settings; never upscale it in the writer.
        settings[AVVideoWidthKey] = Int(writerDimensions.width)
        settings[AVVideoHeightKey] = Int(writerDimensions.height)
        if settings[AVVideoCodecKey] == nil { settings[AVVideoCodecKey] = AVVideoCodecType.h264 }
        let videoInput = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: settings,
            sourceFormatHint: format
        )
        videoInput.expectsMediaDataInRealTime = true
        // Bake the capture orientation into the track so a portrait take is
        // stored upright. Horizon Lock delivers a raw (landscape-raster) crop
        // with no rotation metadata, so without this the saved file came out
        // sideways even though the preview was correct.
        videoInput.transform = trackTransform
        let audioInput: AVAssetWriterInput?
        if includeAudio {
            let input = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: 48_000,
                    AVNumberOfChannelsKey: 2,
                    AVEncoderBitRateKey: 192_000
                ]
            )
            input.expectsMediaDataInRealTime = true
            audioInput = input
        } else {
            audioInput = nil
        }
        guard writer.canAdd(videoInput), audioInput.map({ writer.canAdd($0) }) ?? true else {
            throw HorizonLockRecorderError.writer("Horizon Lock writer inputs could not be added.")
        }
        writer.add(videoInput)
        if let audioInput { writer.add(audioInput) }
        guard writer.startWriting() else {
            throw HorizonLockRecorderError.writer(
                writer.error?.localizedDescription ?? "Horizon Lock writer could not start."
            )
        }
        writer.startSession(atSourceTime: .zero)
        self.writer = writer
        self.videoInput = videoInput
        self.audioInput = audioInput
    }

    /// Maps the same upright center-crop decision used by the movie exporter
    /// back to the unrotated sample-buffer raster. AVAssetWriter's aspect-fill
    /// scaling then crops at encode time, avoiding a second movie re-encode.
    private func finalCropDimensions(
        source: CGSize,
        displayAspectRatio: CGFloat
    ) -> CGSize? {
        guard displayAspectRatio.isFinite, displayAspectRatio > 0,
              source.width > 0, source.height > 0 else { return nil }
        let displayed = CGRect(origin: .zero, size: source)
            .applying(trackTransform).standardized
        guard displayed.width > 0, displayed.height > 0 else { return nil }
        let displayRatio = forceLandscape
            ? displayAspectRatio
            : (displayed.height > displayed.width ? 1 / displayAspectRatio : displayAspectRatio)
        let displayedCrop = VideoFramingGeometry.cropRect(
            source: displayed.size,
            ratio: displayRatio
        )
        guard displayedCrop.width > 0, displayedCrop.height > 0 else { return nil }
        let quarterTurn = abs(trackTransform.b) > abs(trackTransform.a)
        let rasterCrop = quarterTurn
            ? CGSize(width: displayedCrop.height, height: displayedCrop.width)
            : displayedCrop.size
        guard rasterCrop.width <= source.width, rasterCrop.height <= source.height else { return nil }
        return rasterCrop
    }

    private func appendAudioSample(_ sampleBuffer: CMSampleBuffer, sourceSeconds: Double) throws {
        guard !isBeforeTimelineOrigin(sourceSeconds),
              let input = audioInput,
              let retimed = retimedSampleBuffer(sampleBuffer, outputSeconds: rebasedSeconds(for: sourceSeconds)) else {
            if isBeforeTimelineOrigin(sourceSeconds) { droppedAudioSamples += 1 }
            else { throw HorizonLockRecorderError.invalidSample }
            return
        }
        guard input.isReadyForMoreMediaData else {
            guard pendingAudio.count < 96 else {
                droppedAudioSamples += 1
                return
            }
            pendingAudio.append(PendingAudio(sampleBuffer: sampleBuffer, sourceSeconds: sourceSeconds))
            return
        }
        guard input.append(retimed) else {
            var fields: [String: String] = [:]
            if let format = CMSampleBufferGetFormatDescription(sampleBuffer),
               let description = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee {
                fields["source_channels"] = String(description.mChannelsPerFrame)
                fields["source_sample_rate"] = String(description.mSampleRate)
                fields["source_format_id"] = String(description.mFormatID)
                fields["source_format_flags"] = String(description.mFormatFlags)
                var layoutSize = 0
                if let layout = CMAudioFormatDescriptionGetChannelLayout(format, sizeOut: &layoutSize) {
                    fields["source_channel_layout"] = String(layout.pointee.mChannelLayoutTag)
                }
            }
            if let error = writer?.error {
                CameraDiagnostics.shared.record(error: error,
                    event: "horizon_lock_audio_append_failed", fields: fields)
            }
            throw HorizonLockRecorderError.writer(
                writer?.error?.localizedDescription ?? "Horizon Lock audio could not be appended."
            )
        }
        writtenAudioSamples += 1
        updateAcceptedSourceEnd(
            sourceSeconds + max(0, CMTimeGetSeconds(CMSampleBufferGetDuration(sampleBuffer)))
        )
    }

    private func flushPendingVideo() {
        guard let input = videoInput else { return }
        while !pendingVideo.isEmpty, input.isReadyForMoreMediaData {
            let sample = pendingVideo.removeFirst()
            guard input.append(sample) else {
                failure = HorizonLockRecorderError.writer(
                    writer?.error?.localizedDescription ?? "Horizon Lock video could not be appended."
                )
                return
            }
            writtenVideoFrames += 1
        }
    }

    private func flushPendingAudio() {
        guard originSourceSeconds != nil, !pendingAudio.isEmpty else { return }
        while !pendingAudio.isEmpty {
            let pending = pendingAudio[0]
            if isBeforeTimelineOrigin(pending.sourceSeconds) {
                pendingAudio.removeFirst()
                droppedAudioSamples += 1
                continue
            }
            let before = writtenAudioSamples
            do {
                try appendAudioSample(pending.sampleBuffer, sourceSeconds: pending.sourceSeconds)
            } catch {
                failure = error
                return
            }
            if writtenAudioSamples == before { return }
            pendingAudio.removeFirst()
        }
    }

    private func rebasedSeconds(for sourceSeconds: Double) -> Double {
        if pauseNeedsAlignment, let pauseAnchorSourceSeconds {
            pauseOffsetSeconds += max(0, sourceSeconds - pauseAnchorSourceSeconds)
            pauseNeedsAlignment = false
            self.pauseAnchorSourceSeconds = nil
        }
        let origin = originSourceSeconds ?? sourceSeconds
        return sourceSeconds - origin - pauseOffsetSeconds
    }

    /// Media before the chosen source-clock origin is not shifted forward.
    /// A straddling audio packet is dropped whole; AVCapture audio packets are
    /// short, and dropping one preserves subsequent source-clock offsets.
    private func isBeforeTimelineOrigin(_ sourceSeconds: Double) -> Bool {
        guard let originSourceSeconds else { return false }
        return sourceSeconds < originSourceSeconds - 0.000_001
    }

    private func updateAcceptedSourceEnd(_ sourceEnd: Double) {
        guard sourceEnd.isFinite else { return }
        lastAcceptedSourceEndSeconds = max(lastAcceptedSourceEndSeconds ?? sourceEnd, sourceEnd)
    }

    private func timestampSeconds(from sampleBuffer: CMSampleBuffer) -> Double? {
        let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let seconds = CMTimeGetSeconds(timestamp)
        return timestamp.isNumeric && seconds.isFinite ? seconds : nil
    }

    private func retimedSampleBuffer(
        _ sampleBuffer: CMSampleBuffer,
        outputSeconds: Double
    ) -> CMSampleBuffer? {
        guard outputSeconds.isFinite, outputSeconds >= 0 else { return nil }
        var timing = CMSampleTimingInfo()
        guard CMSampleBufferGetSampleTimingInfo(
            sampleBuffer, at: 0, timingInfoOut: &timing
        ) == noErr else { return nil }
        // The duration belongs to one sample (one PCM frame for audio), not
        // to the whole buffer. Preserve it while moving the presentation time.
        timing.presentationTimeStamp = CMTime(
            seconds: outputSeconds,
            preferredTimescale: max(600, timing.presentationTimeStamp.timescale)
        )
        timing.decodeTimeStamp = .invalid
        var result: CMSampleBuffer?
        let status = CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: sampleBuffer,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleBufferOut: &result
        )
        return status == noErr ? result : nil
    }

    private func cleanup() {
        writer?.cancelWriting()
        writer = nil
        removeOutputFile()
    }

    private func removeOutputFile() {
        try? FileManager.default.removeItem(at: outputURL)
    }
}

/// Keeps the existing EnhancedMicrophoneRecorder audio fusion, pause/resume,
/// and LUT handoff intact while feeding it the physically transformed video
/// samples produced by HorizonLockFrameProcessor.
final class HorizonLockEnhancedRecorder: HorizonLockMediaSink, @unchecked Sendable {
    private let recorder: EnhancedMicrophoneRecorder

    init(
        outputURL: URL,
        videoSettings: [String: Any],
        metadata: [AVMetadataItem],
        trackTransform: CGAffineTransform = .identity
    ) throws {
        recorder = try EnhancedMicrophoneRecorder(
            outputURL: outputURL,
            videoSettings: videoSettings,
            metadata: metadata,
            transform: trackTransform
        )
    }

    func appendVideo(_ sampleBuffer: CMSampleBuffer) {
        recorder.appendVideo(sampleBuffer)
    }

    func appendAudio(_ sampleBuffer: CMSampleBuffer, routeID: String) {
        recorder.appendAudio(sampleBuffer, routeID: routeID)
    }

    func setPaused(_ paused: Bool) {
        recorder.setPaused(paused)
    }

    func finish() async throws -> URL {
        try await recorder.finish()
    }

    func cancel() {
        recorder.cancel()
    }
}

final class HorizonLockAudioSampleBufferDelegate: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let meter: AudioWaveformMeter?
    private let meterGeneration: AudioWaveformMeter.Generation?
    private let routeID: String
    private let label: String
    private let isShared: Bool
    private let lock = NSLock()
    private var sink: HorizonLockMediaSink?

    init(
        meter: AudioWaveformMeter?,
        routeID: String,
        label: String,
        isShared: Bool,
        sink: HorizonLockMediaSink
    ) {
        self.meter = meter
        meterGeneration = meter?.currentGeneration()
        self.routeID = routeID
        self.label = label
        self.isShared = isShared
        self.sink = sink
        super.init()
    }

    func setSink(_ sink: HorizonLockMediaSink?) {
        lock.withLock { self.sink = sink }
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        _ = output
        _ = connection
        meter?.consume(
            sampleBuffer,
            routeID: routeID,
            label: label,
            isShared: isShared,
            generation: meterGeneration
        )
        lock.withLock { sink }?.appendAudio(sampleBuffer, routeID: routeID)
    }
}
