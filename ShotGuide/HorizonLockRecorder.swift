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

    init(
        outputURL: URL,
        videoSettings: [String: Any],
        metadata: [AVMetadataItem],
        includeAudio: Bool = true,
        trackTransform: CGAffineTransform = .identity
    ) throws {
        guard !FileManager.default.fileExists(atPath: outputURL.path) else {
            throw HorizonLockRecorderError.writer("Horizon Lock output URL already exists.")
        }
        self.outputURL = outputURL
        requestedVideoSettings = videoSettings
        self.metadata = metadata
        self.includeAudio = includeAudio
        self.trackTransform = trackTransform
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
        if originSourceSeconds == nil { originSourceSeconds = sourceSeconds }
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
        guard originSourceSeconds != nil else {
            guard pendingAudio.count < 96 else {
                droppedAudioSamples += 1
                return
            }
            pendingAudio.append(PendingAudio(sampleBuffer: sampleBuffer, sourceSeconds: sourceSeconds))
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
            "dropped_audio_samples": String(droppedAudioSamples)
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
                droppedAudioSamples: droppedAudioSamples
            )
        }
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
        // The frame processor has already applied the fixed crop. Preserve
        // that reduced native raster even when callers requested larger
        // settings; never upscale it in the writer.
        settings[AVVideoWidthKey] = outputDimensions.width
        settings[AVVideoHeightKey] = outputDimensions.height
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

    private func appendAudioSample(_ sampleBuffer: CMSampleBuffer, sourceSeconds: Double) throws {
        guard let input = audioInput,
              let retimed = retimedSampleBuffer(sampleBuffer, outputSeconds: rebasedSeconds(for: sourceSeconds)) else {
            throw HorizonLockRecorderError.invalidSample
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
        return max(0, sourceSeconds - origin - pauseOffsetSeconds)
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
        guard outputSeconds.isFinite else { return nil }
        var timing = CMSampleTimingInfo(
            duration: CMSampleBufferGetDuration(sampleBuffer),
            presentationTimeStamp: CMTime(seconds: max(0, outputSeconds), preferredTimescale: 600),
            decodeTimeStamp: .invalid
        )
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
            isShared: isShared
        )
        lock.withLock { sink }?.appendAudio(sampleBuffer, routeID: routeID)
    }
}
