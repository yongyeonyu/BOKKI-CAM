@preconcurrency import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import CameraCore
import CameraHardwareKit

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
    private let requestedAudioSettings: [String: Any]?
    /// Track transform (rotation) baked into the recorded file so a portrait
    /// take is stored upright. Fixed at start from the capture orientation, so
    /// the video stays locked to the orientation recording began in.
    private let trackTransform: CGAffineTransform
    /// Target aspect in the upright/displayed movie coordinate space. Nil
    /// preserves the full processed Horizon raster.
    private let finalDisplayAspectRatio: CGFloat?
    private let forceLandscape: Bool
    private let sourceTimelineOriginProvider: (() -> Double?)?
    /// FIRSTFRAME1114 (QA 11/14): the movie's zero is its first picture. The shared single-camera writer used the
    /// moment recording was prepared as zero; the first frame arrived about 0.1 s later (three frames at 30 fps on
    /// iPhone 18 Pro Max), so every take began with an empty stretch that plays as black. With this set, the
    /// provider's time is only the earliest frame accepted, and audio waits for the first picture.
    private let startsOnFirstVideoFrame: Bool
    private var earliestSourceSeconds: Double?
    private let videoMediaTimeScale: CMTimeScale?
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    /// PAIDQA1120 D4: raster dimensions the active writer was configured with; mismatched frames are dropped.
    private var expectedVideoDimensions: (width: Int, height: Int)?
    private var loggedDimensionMismatch = false
    private var originSourceSeconds: Double?
    private var pauseAnchorSourceSeconds: Double?
    private var pauseOffsetSeconds = 0.0
    private var pauseNeedsAlignment = false
    private var lastAcceptedSourceEndSeconds: Double?
    private var lastVideoOutputSeconds: Double?
    private var lastAudioSourceEndSeconds: Double?
    private var lastAudioOutputEndSeconds: Double?
    private var firstAudioOutputSeconds: Double?
    private var totalAudioInputDurationSeconds = 0.0
    private var paddedAudioGapCount = 0
    private var paddedAudioDurationSeconds = 0.0
    private var pendingVideo: [CMSampleBuffer] = []
    private var pendingVideoBytes = 0
    /// RECFAIL1116: queued samples per pixel buffer. A held (repeated) frame shares its pixel buffer with the
    /// copy before it, so its bytes are counted once, not once per copy.
    private var pendingVideoBufferUses: [ObjectIdentifier: Int] = [:]
    private let maximumPendingVideoBytes: Int
    private let maximumPendingVideoCount = 12
    private var pendingAudio: [PendingAudio] = []
    private var receivedVideoFrames = 0
    private var writtenVideoFrames = 0
    private var receivedAudioSamples = 0
    private var writtenAudioSamples = 0
    private var droppedVideoFrames = 0
    private var droppedAudioSamples = 0
    private var failure: Error?
    /// RECFAIL1116: the failure that stopped accepting media while the take was running, once it was reported
    /// to a failure handler (whose owner stops the take there). Unreported failures still fail `finish`.
    private var midTakeFailure: Error?
    private var failureHandler: (@Sendable (Error) -> Void)?
    private var paused = false
    private var didFinish = false
    private var writerAppliedFinalAspectCrop = false
    /// AUDIT1113: the take finished as a silent movie although audio was requested.
    private var finishedWithoutAudioValue = false

    init(
        outputURL: URL,
        videoMediaTimeScale: CMTimeScale? = nil,
        videoSettings: [String: Any],
        metadata: [AVMetadataItem],
        includeAudio: Bool = true,
        audioSettings: [String: Any]? = nil,
        trackTransform: CGAffineTransform = .identity,
        finalDisplayAspectRatio: CGFloat? = nil,
        forceLandscape: Bool = false,
        sourceTimelineOriginProvider: (() -> Double?)? = nil,
        startsOnFirstVideoFrame: Bool = false,
        maximumPendingVideoBytes: Int = 96 * 1_024 * 1_024
    ) throws {
        guard maximumPendingVideoBytes > 0 else { throw HorizonLockRecorderError.invalidSample }
        guard !FileManager.default.fileExists(atPath: outputURL.path) else {
            throw HorizonLockRecorderError.writer("Horizon Lock output URL already exists.")
        }
        self.outputURL = outputURL
        self.videoMediaTimeScale = videoMediaTimeScale
        requestedVideoSettings = videoSettings
        self.metadata = metadata
        self.includeAudio = includeAudio
        requestedAudioSettings = audioSettings
        self.trackTransform = trackTransform
        self.finalDisplayAspectRatio = finalDisplayAspectRatio
        self.forceLandscape = forceLandscape
        self.sourceTimelineOriginProvider = sourceTimelineOriginProvider
        self.startsOnFirstVideoFrame = startsOnFirstVideoFrame
        self.maximumPendingVideoBytes = maximumPendingVideoBytes
    }

    deinit {
        // AUDIT1113: released without finish or cancel (for example a Horizon companion whose
        // primary failed): hand the fragmented bytes off under the recovery name.
        if let writer, writtenVideoFrames > 0, writer.status == .writing || writer.status == .failed {
            _ = CaptureCallbackDeadline.preservedIncompleteOutput(at: outputURL)
        }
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
        if originSourceSeconds == nil, startsOnFirstVideoFrame {
            if earliestSourceSeconds == nil, let sourceTimelineOriginProvider {
                guard let earliest = sourceTimelineOriginProvider(), earliest.isFinite else { return }
                earliestSourceSeconds = earliest
            }
            if let earliestSourceSeconds, sourceSeconds < earliestSourceSeconds - 0.000_001 {
                droppedVideoFrames += 1   // a frame from before recording was started
                return
            }
            originSourceSeconds = sourceSeconds
        }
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
            if let expected = expectedVideoDimensions,
               let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
                let actualWidth = CVPixelBufferGetWidth(pixelBuffer)
                let actualHeight = CVPixelBufferGetHeight(pixelBuffer)
                if actualWidth != expected.width || actualHeight != expected.height {
                    droppedVideoFrames += 1
                    if !loggedDimensionMismatch {
                        loggedDimensionMismatch = true
                        CameraDiagnostics.shared.record("horizon_writer_frame_dimensions_mismatch", fields: [
                            "expected_width": String(expected.width),
                            "expected_height": String(expected.height),
                            "actual_width": String(actualWidth),
                            "actual_height": String(actualHeight)
                        ])
                    }
                    return
                }
            }
            guard let retimed = retimedSampleBuffer(sampleBuffer, outputSeconds: outputSeconds) else {
                throw HorizonLockRecorderError.invalidSample
            }
            flushPendingVideo()
            let bufferID = Self.pixelBufferID(retimed)
            let isHeldCopy = bufferID.map { pendingVideoBufferUses[$0] != nil } ?? false
            let bytes = isHeldCopy ? 0 : Self.retainedVideoBytes(retimed)
            guard pendingVideo.count < maximumPendingVideoCount,
                  bytes <= maximumPendingVideoBytes - pendingVideoBytes else {
                // RECFAIL1116: a held copy of a picture already queued is dropped during a short encoder
                // stall (the picture before it stays on screen); only a new picture over the bound fails.
                if isHeldCopy {
                    droppedVideoFrames += 1
                    return
                }
                throw HorizonLockRecorderError.writer("Horizon video writer backlog exceeded its bounded memory; take retained.")
            }
            pendingVideo.append(retimed)
            pendingVideoBytes += bytes
            if let bufferID { pendingVideoBufferUses[bufferID, default: 0] += 1 }
            lastVideoOutputSeconds = outputSeconds
            updateAcceptedSourceEnd(
                sourceSeconds + max(0, CMTimeGetSeconds(CMSampleBufferGetDuration(sampleBuffer)))
            )
            flushPendingVideo()
            flushPendingAudio()
        } catch {
            recordFailure(error)
        }
    }

    private var audioOutputChannels: Int?
    /// AUDIT1113 (B2): no valid writer setting for this microphone; the take is silent.
    private var audioWriterUnavailable = false

    func appendAudio(_ sampleBuffer: CMSampleBuffer, routeID: String) {
        lock.lock()
        defer { lock.unlock() }
        guard includeAudio, !audioWriterUnavailable, !didFinish, failure == nil, !paused,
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
            // REVIEW1111: older queued audio goes in first; a new sample never overtakes it.
            flushPendingAudio()
            if pendingAudio.isEmpty {
                try appendAudioSample(sampleBuffer, sourceSeconds: sourceSeconds)
            } else if pendingAudio.count < 96 {
                pendingAudio.append(PendingAudio(sampleBuffer: sampleBuffer, sourceSeconds: sourceSeconds))
            } else {
                droppedAudioSamples += 1
            }
        } catch {
            recordFailure(error)
        }
    }

    func setFailureHandler(_ handler: (@Sendable (Error) -> Void)?) {
        lock.withLock { failureHandler = handler }
    }

    var endedEarlyFailureDescription: String? {
        lock.withLock { midTakeFailure?.localizedDescription }
    }

    /// RECFAIL1116: keeps the first failure and, while the take is running, reports it once so the take is
    /// stopped there instead of running on silently until the user's stop. Called with `lock` held.
    private func recordFailure(_ error: Error) {
        guard failure == nil else { return }
        failure = error
        guard !didFinish else { return }
        CameraDiagnostics.shared.record(error: error, event: "horizon_lock_writer_failed_mid_take", fields: [
            "audit": "RECFAIL1116",
            "written_video_frames": String(writtenVideoFrames),
            "writer_status": writer.map { String($0.status.rawValue) } ?? "none",
            "reported": String(failureHandler != nil)
        ])
        guard let handler = failureHandler else { return }
        failureHandler = nil
        midTakeFailure = error
        DispatchQueue.global(qos: .userInitiated).async { handler(error) }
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
        pendingVideoBytes = 0
        pendingVideoBufferUses.removeAll()
        pendingAudio.removeAll()
        lock.unlock()
        writer?.cancelWriting()
        removeOutputFile()
    }

    func finish() async throws -> URL {
        // RELFIX1123: the writer itself failed (`.failed`) after the take was stopped at that failure.
        var failedWriterKeepsPartial = false
        let preparation: Result<
            (AVAssetWriter, AVAssetWriterInput, AVAssetWriterInput?),
            Error
        > = lock.withLock {
            guard !didFinish else {
                return .failure(HorizonLockRecorderError.alreadyFinished)
            }
            didFinish = true
            // RECFAIL1116: a take stopped by a mid-take failure keeps what the healthy writer already
            // holds: media stopped at the failure, so the movie simply ends there.
            if failure != nil, midTakeFailure != nil, writer?.status == .writing,
               writtenVideoFrames + pendingVideo.count > 0 {
                failure = nil
            }
            flushPendingVideo()
            flushPendingAudio()
            if let failure {
                failedWriterKeepsPartial = midTakeFailure != nil && writer?.status == .failed && writtenVideoFrames > 0
                return .failure(failure)
            }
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
            if failedWriterKeepsPartial, let partial = await keepFailedWriterPartial(reason: error) {
                return partial
            }
            await cleanupFinishingWriter()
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
                await cleanupFinishingWriter()
                throw failure
            }
            do {
                try await Task.sleep(nanoseconds: 10_000_000)
            } catch {
                // REVIEW1111: `didFinish` is already set, so `cancel()` would no longer close the writer.
                await cleanupFinishingWriter()
                throw error
            }
        }
        let finalState = lock.withLock {
            (failure, writtenVideoFrames, writtenAudioSamples, !pendingVideo.isEmpty || !pendingAudio.isEmpty)
        }
        if let failure = finalState.0 {
            await cleanupFinishingWriter()
            throw failure
        }
        // AUDIT1113 (A4): only a take without a single video frame fails. A take whose audio never
        // arrived (microphone route died) is a finished, silent movie and is saved as such.
        let acceptance = RecordingTakeAcceptancePolicy.outcome(
            writtenVideoFrames: finalState.1, writtenAudioSamples: finalState.2, audioRequested: includeAudio)
        guard acceptance != .failedNoVideo else {
            cleanup()   // No video was written: nothing playable to keep.
            throw HorizonLockRecorderError.missingVideo
        }
        if acceptance == .silent {
            let audioCounts = lock.withLock { () -> (Int, Int) in
                finishedWithoutAudioValue = true
                return (receivedAudioSamples, droppedAudioSamples)
            }
            CameraDiagnostics.shared.record("horizon_lock_take_saved_without_audio", fields: [
                "audit": "AUDIT1113",
                "received_audio_samples": String(audioCounts.0),
                "dropped_audio_samples": String(audioCounts.1),
                "written_video_frames": String(finalState.1)
            ])
        }
        guard !finalState.3 else {
            await cleanupFinishingWriter()
            throw HorizonLockRecorderError.pendingMedia
        }

        state.1.markAsFinished()
        state.2?.markAsFinished()
        let writer = state.0
        let finishCompleted = await RecordingWriterFinishOwner(writers: [writer]).finish()
        guard finishCompleted || writer.status == .completed else {
            throw HorizonLockRecorderError.writer("Video writer finish callback exceeded 30 seconds; recovery media retained.")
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
            "writer_final_aspect_crop_applied": String(didApplyFinalAspectCrop),
            "audio_source_channels": audioSourceChannels.map(String.init) ?? "none",
            "audio_output_channels": audioOutputChannels.map(String.init) ?? "none",
            "last_video_output_ms": lastVideoOutputSeconds.map { String($0 * 1_000) } ?? "none",
            "last_audio_source_minus_origin_ms": lastAudioSourceEndSeconds.flatMap { audio in
                originSourceSeconds.map { String((audio - $0) * 1_000) }
            } ?? "none",
            "last_audio_output_ms": lastAudioOutputEndSeconds.map { String($0 * 1_000) } ?? "none",
            "first_audio_output_ms": firstAudioOutputSeconds.map { String($0 * 1_000) } ?? "none",
            "audio_input_duration_ms": String(totalAudioInputDurationSeconds * 1_000),
            "audio_gap_count": String(paddedAudioGapCount),
            "audio_gap_padding_ms": String(paddedAudioDurationSeconds * 1_000)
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

    /// SAVEHW1101: the raster this writer keeps of a frame, for a grade whose finish follows the canvas.
    func finalCanvas(for frame: CGSize) -> CGSize {
        guard let finalDisplayAspectRatio,
              let crop = finalCropDimensions(source: frame, displayAspectRatio: finalDisplayAspectRatio) else { return frame }
        return crop
    }

    var didApplyFinalAspectCrop: Bool {
        lock.withLock { writerAppliedFinalAspectCrop }
    }

    var finishedWithoutAudio: Bool {
        lock.withLock { finishedWithoutAudioValue }
    }

    /// The source time of the movie's zero; before the first picture of a `startsOnFirstVideoFrame` take, the
    /// earliest time a frame is accepted from.
    var videoTimelineOriginSeconds: Double? {
        lock.withLock { originSourceSeconds ?? earliestSourceSeconds }
    }

    // OISAU1014A: construct encoder inputs before attaching to live callbacks.
    // Existing roll/timeline callers retain their lazy first-sample behavior.
    func prepareVideo(format: CMFormatDescription, width: Int, height: Int) throws {
        lock.lock()
        defer { lock.unlock() }
        guard writer == nil, !didFinish, receivedVideoFrames == 0, failure == nil else {
            throw HorizonLockRecorderError.invalidSample
        }
        try startWriter(format: format, width: width, height: height)
        if let origin = sourceTimelineOriginProvider?(), origin.isFinite {
            if startsOnFirstVideoFrame { earliestSourceSeconds = origin } else { originSourceSeconds = origin }
        }
    }

    private func startWriter(format: CMFormatDescription, sampleBuffer: CMSampleBuffer) throws {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            throw HorizonLockRecorderError.invalidSample
        }
        try startWriter(format: format, width: CVPixelBufferGetWidth(pixelBuffer), height: CVPixelBufferGetHeight(pixelBuffer))
    }

    private func startWriter(format: CMFormatDescription, width: Int, height: Int) throws {
        let outputDimensions = HorizonLockOutputDimensions(width: width, height: height)
        guard outputDimensions.isValid else {
            throw HorizonLockRecorderError.invalidSample
        }
        let writer = try CameraMovieWriterFactory.makeWriter(
            outputURL: outputURL,
            fileType: .mov,
            metadata: metadata,
            removesExistingFile: true
        )
        // AUDIT1113: Horizon, live LUT and 4K60/crop shared-movie takes survive a killed process.
        RecordingMovieFragments.apply(to: writer)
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
        // OISAU1014A: real-time writers use presentation order. Native HEVC
        // B-frame reorder at 12MP exceeded the recording readback's PTS bound.
        // WRITERKEY1121: ProRes takes no frame-reordering key; passing it raised an Objective-C exception
        // (a crash Swift cannot catch) in the writer input. Same family as PRORESINT1121.
        let codecName = (settings[AVVideoCodecKey] as? AVVideoCodecType)?.rawValue ?? settings[AVVideoCodecKey] as? String
        if codecName == AVVideoCodecType.h264.rawValue || codecName == AVVideoCodecType.hevc.rawValue {
            var compression = settings[AVVideoCompressionPropertiesKey] as? [String: Any] ?? [:]
            compression[AVVideoAllowFrameReorderingKey] = false
            settings[AVVideoCompressionPropertiesKey] = compression
        }
        // A set the codec rejects becomes a failed take instead of a crash.
        // Bake the capture orientation into the track so a portrait take is
        // stored upright. Horizon Lock delivers a raw (landscape-raster) crop
        // with no rotation metadata, so without this the saved file came out
        // sideways even though the preview was correct.
        let videoInput: AVAssetWriterInput
        do {
            videoInput = try CameraMovieWriterFactory.addValidatedInput(
                to: writer,
                mediaType: .video,
                outputSettings: settings,
                sourceFormatHint: format,
                expectsMediaDataInRealTime: true,
                transform: trackTransform
            )
        } catch {
            throw HorizonLockRecorderError.writer(error.localizedDescription)
        }
        if let videoMediaTimeScale { videoInput.mediaTimeScale = videoMediaTimeScale }   // APICAM1105
        let audioInput: AVAssetWriterInput?
        if includeAudio {
            // AIRCRASH1018A: validated first; invalid AAC settings for the active microphone
            // (for example AirPods) used to raise an exception and abort the app.
            // AUDIT1113 (B2): settings follow the first queued microphone sample when there is one;
            // with no valid setting the take is recorded without sound (A4 silent take).
            let resolvedAudioSettings = SafeAudioWriterSettings.resolve(
                requested: requestedAudioSettings,
                sourceFormat: pendingAudio.first.flatMap { CMSampleBufferGetFormatDescription($0.sampleBuffer) },
                writer: writer, label: "horizon_lock")
            if let resolvedAudioSettings {
                audioOutputChannels = resolvedAudioSettings[AVNumberOfChannelsKey] as? Int
                do {
                    audioInput = try CameraMovieWriterFactory.addValidatedInput(
                        to: writer,
                        mediaType: .audio,
                        outputSettings: resolvedAudioSettings,
                        expectsMediaDataInRealTime: true
                    )
                } catch {
                    throw HorizonLockRecorderError.writer(error.localizedDescription)
                }
            } else {
                audioWriterUnavailable = true
                pendingAudio.removeAll()
                audioInput = nil
            }
        } else {
            audioInput = nil
        }
        guard writer.startWriting() else {
            throw HorizonLockRecorderError.writer(
                writer.error?.localizedDescription ?? "Horizon Lock writer could not start."
            )
        }
        writer.startSession(atSourceTime: .zero)
        self.writer = writer
        self.videoInput = videoInput
        self.audioInput = audioInput
        expectedVideoDimensions = (width: outputDimensions.width, height: outputDimensions.height)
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

    /// HZAUD1108 (iPhone 18 with AirPods connected, Video + Horizon): the microphone delivered 3-channel
    /// L R C PCM into a 2-channel AAC input, the writer failed with -11800/-12780 and the take was lost.
    /// Keeps the first channels (L, or L R) when the source has more than the file can hold.
    // HZAUD1108 readback: channel counts of the last audio sample seen and of the file, for the finished log.
    private var audioSourceChannels: Int?

    private func narrowedSample(from sampleBuffer: CMSampleBuffer) -> CMSampleBuffer {
        if let format = CMSampleBufferGetFormatDescription(sampleBuffer),
           let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee {
            audioSourceChannels = Int(asbd.mChannelsPerFrame)
        }
        guard let outputChannels = audioOutputChannels, (1...2).contains(outputChannels),
              let format = CMSampleBufferGetFormatDescription(sampleBuffer),
              let source = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
              source.mFormatID == kAudioFormatLinearPCM, Int(source.mChannelsPerFrame) > outputChannels,
              source.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0,
              let block = CMSampleBufferGetDataBuffer(sampleBuffer) else { return sampleBuffer }
        let channels = Int(source.mChannelsPerFrame)
        let frameBytes = Int(source.mBytesPerFrame)
        let frames = CMSampleBufferGetNumSamples(sampleBuffer)
        let sampleBytes = frameBytes / channels
        guard sampleBytes > 0, CMBlockBufferGetDataLength(block) >= frames * frameBytes else { return sampleBuffer }
        var input = [UInt8](repeating: 0, count: frames * frameBytes)
        guard CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: input.count, destination: &input) == noErr
        else { return sampleBuffer }
        let outputFrameBytes = sampleBytes * outputChannels
        var output = [UInt8](repeating: 0, count: frames * outputFrameBytes)
        for frame in 0..<frames {
            for byte in 0..<outputFrameBytes { output[frame * outputFrameBytes + byte] = input[frame * frameBytes + byte] }
        }
        var stereo = source
        stereo.mChannelsPerFrame = UInt32(outputChannels)
        stereo.mBytesPerFrame = UInt32(outputFrameBytes)
        stereo.mBytesPerPacket = UInt32(outputFrameBytes)
        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = outputChannels == 1 ? kAudioChannelLayoutTag_Mono : kAudioChannelLayoutTag_Stereo
        var stereoFormat: CMAudioFormatDescription?
        var outputBlock: CMBlockBuffer?
        var result: CMSampleBuffer?
        guard CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &stereo,
                                             layoutSize: MemoryLayout<AudioChannelLayout>.size, layout: &layout,
                                             magicCookieSize: 0, magicCookie: nil, extensions: nil,
                                             formatDescriptionOut: &stereoFormat) == noErr,
              let stereoFormat,
              CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil,
                                                 blockLength: output.count, blockAllocator: kCFAllocatorDefault,
                                                 customBlockSource: nil, offsetToData: 0, dataLength: output.count,
                                                 flags: kCMBlockBufferAssureMemoryNowFlag,
                                                 blockBufferOut: &outputBlock) == noErr,
              let outputBlock,
              CMBlockBufferReplaceDataBytes(with: output, blockBuffer: outputBlock, offsetIntoDestination: 0,
                                            dataLength: output.count) == noErr,
              CMAudioSampleBufferCreateReadyWithPacketDescriptions(
                allocator: kCFAllocatorDefault, dataBuffer: outputBlock, formatDescription: stereoFormat,
                sampleCount: frames, presentationTimeStamp: CMSampleBufferGetPresentationTimeStamp(sampleBuffer),
                packetDescriptions: nil, sampleBufferOut: &result) == noErr,
              let result else { return sampleBuffer }
        return result
    }

    /// `queuesWhenNotReady` is false for a sample that is already at the head of `pendingAudio` (REVIEW1111: queuing it
    /// again put a copy at the tail on every flush).
    private func appendAudioSample(_ originalSample: CMSampleBuffer, sourceSeconds: Double,
                                   queuesWhenNotReady: Bool = true) throws {
        let sampleBuffer = narrowedSample(from: originalSample)
        guard !isBeforeTimelineOrigin(sourceSeconds),
              let input = audioInput else {
            if isBeforeTimelineOrigin(sourceSeconds) { droppedAudioSamples += 1 }
            else { throw HorizonLockRecorderError.invalidSample }
            return
        }
        let outputSeconds = rebasedSeconds(for: sourceSeconds)
        guard let retimed = retimedSampleBuffer(sampleBuffer, outputSeconds: outputSeconds) else {
            throw HorizonLockRecorderError.invalidSample
        }
        guard input.isReadyForMoreMediaData else {
            guard queuesWhenNotReady else { return }
            guard pendingAudio.count < 96 else {
                droppedAudioSamples += 1
                return
            }
            pendingAudio.append(PendingAudio(sampleBuffer: sampleBuffer, sourceSeconds: sourceSeconds))
            return
        }
        // AAC output packs PCM consecutively even when the capture buffers'
        // PTS contain short gaps. Keep the original samples at their source
        // times by writing silence only for missing microphone frames.
        if let previousEnd = lastAudioOutputEndSeconds,
           let padding = silentAudioGap(before: sampleBuffer, from: previousEnd, to: outputSeconds) {
            guard input.append(padding.sample) else {
                throw HorizonLockRecorderError.writer(writer?.error?.localizedDescription
                    ?? "Audio gap padding could not be written.")
            }
            paddedAudioGapCount += 1
            paddedAudioDurationSeconds += padding.duration
            totalAudioInputDurationSeconds += padding.duration
            lastAudioOutputEndSeconds = previousEnd + padding.duration
            if !input.isReadyForMoreMediaData {
                guard queuesWhenNotReady else { return }
                guard pendingAudio.count < 96 else { droppedAudioSamples += 1; return }
                pendingAudio.append(PendingAudio(sampleBuffer: sampleBuffer, sourceSeconds: sourceSeconds))
                return
            }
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
        let durationSeconds = max(0, CMTimeGetSeconds(CMSampleBufferGetDuration(sampleBuffer)))
        if firstAudioOutputSeconds == nil { firstAudioOutputSeconds = outputSeconds }
        totalAudioInputDurationSeconds += durationSeconds
        lastAudioSourceEndSeconds = sourceSeconds + durationSeconds
        lastAudioOutputEndSeconds = outputSeconds + durationSeconds
        updateAcceptedSourceEnd(
            sourceSeconds + durationSeconds
        )
    }

    private func silentAudioGap(before sample: CMSampleBuffer, from start: Double, to end: Double)
        -> (sample: CMSampleBuffer, duration: Double)? {
        let gap = end - start
        guard gap.isFinite, gap >= 0.001, gap <= 0.5,
              let format = CMSampleBufferGetFormatDescription(sample),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
              asbd.mFormatID == kAudioFormatLinearPCM,
              asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0,
              asbd.mSampleRate.isFinite, (8_000...192_000).contains(asbd.mSampleRate),
              asbd.mBytesPerFrame > 0 else { return nil }
        let frames = Int((gap * asbd.mSampleRate).rounded())
        guard frames > 0, frames <= Int(asbd.mSampleRate / 2),
              frames <= Int.max / Int(asbd.mBytesPerFrame) else { return nil }
        let bytes = frames * Int(asbd.mBytesPerFrame)
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil,
                  blockLength: bytes, blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
                  offsetToData: 0, dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag,
                  blockBufferOut: &block) == noErr,
              let block else { return nil }
        let zero = [UInt8](repeating: 0, count: bytes)
        guard CMBlockBufferReplaceDataBytes(with: zero, blockBuffer: block, offsetIntoDestination: 0,
                  dataLength: bytes) == noErr else { return nil }
        var padding: CMSampleBuffer?
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
                  allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
                  sampleCount: frames,
                  presentationTimeStamp: CMTime(seconds: start, preferredTimescale: 1_000_000_000),
                  packetDescriptions: nil, sampleBufferOut: &padding) == noErr,
              let padding else { return nil }
        return (padding, Double(frames) / asbd.mSampleRate)
    }

    private func flushPendingVideo() {
        guard let input = videoInput else { return }
        while !pendingVideo.isEmpty, input.isReadyForMoreMediaData {
            let sample = pendingVideo.removeFirst()
            releasePendingVideoBytes(of: sample)
            guard input.append(sample) else {
                recordFailure(HorizonLockRecorderError.writer(
                    writer?.error?.localizedDescription ?? "Horizon Lock video could not be appended."
                ))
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
                try appendAudioSample(pending.sampleBuffer, sourceSeconds: pending.sourceSeconds,
                                      queuesWhenNotReady: false)
            } catch {
                recordFailure(error)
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
        // RVWAP1015A: preserve failed takes; user cancel still removes its transient output.
        RecordingWriterFinishOwner.cancelPreservingOutput(detachWriter())
    }

    /// AUDIT1113: the recorder (not the writer) gave up after `didFinish` stopped every append.
    /// A writer still `.writing` is finished into a complete movie before the recovery hand-off;
    /// a `.failed` one keeps its fragmented bytes. The take is still reported as failed.
    private func cleanupFinishingWriter() async {
        let writer = detachWriter()
        let status = writer.map { String($0.status.rawValue) } ?? "none"
        let recovery = await RecordingWriterFinishOwner.finishPreservingOutput(writer)
        CameraDiagnostics.shared.record("horizon_lock_take_abandoned", fields: [
            "audit": "AUDIT1113",
            "writer_status_before": status,
            "writer_status_after": writer.map { String($0.status.rawValue) } ?? "none",
            "recovery_file": recovery?.lastPathComponent ?? "none"
        ])
    }

    /// RELFIX1123: the screen said "The part already recorded is saved", but a `.failed` writer threw here and its
    /// fragments waited for the next launch's adoption. Its fragmented movie (`RecordingMovieFragments`) is
    /// handed on as the take under the writer's own name, so Stop stages and queues it in this session; the stop
    /// path makes the self-contained copy for Photos. A file with no readable picture keeps the recovery path.
    private func keepFailedWriterPartial(reason: Error) async -> URL? {
        guard await DeferredCaptureProcessing.isCompleteMovie(outputURL) else { return nil }
        // A failed writer never writes or unlinks again; detaching it leaves the bytes in place (no recovery
        // link: the take is this one file).
        let writer = detachWriter()
        let frames = lock.withLock { writtenVideoFrames }
        CameraDiagnostics.shared.record(error: reason, event: "RELFIX1123_failed_writer_partial_kept", fields: [
            "written_video_frames": String(frames),
            "writer_status": writer.map { String($0.status.rawValue) } ?? "none",
            "bytes": String(DeferredCaptureProcessing.fileSize(outputURL) ?? 0)
        ])
        return outputURL
    }

    private func detachWriter() -> AVAssetWriter? {
        lock.withLock {
            let retained = writer
            writer = nil
            videoInput = nil
            audioInput = nil
            pendingVideo.removeAll()
            pendingVideoBytes = 0
            pendingVideoBufferUses.removeAll()
            pendingAudio.removeAll()
            return retained
        }
    }

    private static func pixelBufferID(_ sample: CMSampleBuffer) -> ObjectIdentifier? {
        CMSampleBufferGetImageBuffer(sample).map { ObjectIdentifier($0) }
    }

    /// RECFAIL1116: a pixel buffer's bytes leave the backlog with its last queued copy.
    private func releasePendingVideoBytes(of sample: CMSampleBuffer) {
        guard let id = Self.pixelBufferID(sample) else {
            pendingVideoBytes -= Self.retainedVideoBytes(sample)
            return
        }
        let uses = (pendingVideoBufferUses[id] ?? 1) - 1
        if uses > 0 {
            pendingVideoBufferUses[id] = uses
        } else {
            pendingVideoBufferUses[id] = nil
            pendingVideoBytes -= Self.retainedVideoBytes(sample)
        }
    }

    private static func retainedVideoBytes(_ sample: CMSampleBuffer) -> Int {
        if let image = CMSampleBufferGetImageBuffer(sample) {
            let allocated = CVPixelBufferGetDataSize(image)
            if allocated > 0 { return allocated }
            if CVPixelBufferIsPlanar(image) {
                return max(1, (0..<CVPixelBufferGetPlaneCount(image)).reduce(0) {
                    $0 + CVPixelBufferGetBytesPerRowOfPlane(image, $1) * CVPixelBufferGetHeightOfPlane(image, $1)
                })
            }
            return max(1, CVPixelBufferGetBytesPerRow(image) * CVPixelBufferGetHeight(image))
        }
        return max(1, CMSampleBufferGetTotalSampleSize(sample))
    }

    private func removeOutputFile() {
        try? FileManager.default.removeItem(at: outputURL)
    }
}

final class HorizonLockAudioSampleBufferDelegate: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let meter: AudioWaveformMeter?
    private let meterGeneration: AudioWaveformMeter.Generation?
    private let routeID: String
    private let label: String
    private let isShared: Bool
    private let sourceClock: CMClock?
    private let lock = NSLock()
    private var sink: HorizonLockMediaSink?
    // Audio callbacks can arrive after the user stops a take. Keep the sink
    // attached while the delayed video frames drain, but never admit audio
    // whose source timestamp starts after that stop request.
    private var stopHostSeconds: Double?
    private var latestDeliveredHostEndSeconds: Double?
    private var latestDeliveredSourceEndSeconds: Double?

    var latestAudioHostEndSeconds: Double? { lock.withLock { latestDeliveredHostEndSeconds } }
    var latestAudioSourceEndSeconds: Double? { lock.withLock { latestDeliveredSourceEndSeconds } }

    init(
        meter: AudioWaveformMeter?,
        routeID: String,
        label: String,
        isShared: Bool,
        sourceClock: CMClock? = nil,
        sink: HorizonLockMediaSink
    ) {
        self.meter = meter
        meterGeneration = meter?.currentGeneration()
        self.routeID = routeID
        self.label = label
        self.isShared = isShared
        self.sourceClock = sourceClock
        self.sink = sink
        super.init()
    }

    func setSink(_ sink: HorizonLockMediaSink?) {
        lock.withLock { self.sink = sink }
    }

    func stopAtHostSeconds(_ seconds: Double) {
        guard seconds.isFinite else { return }
        lock.withLock { stopHostSeconds = seconds }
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
        // AIRMONO1018A: during an AirPods dual-route take the movie carries the AirPods microphone
        // in both channels instead of iPhone-left / AirPods-right.
        var written = sampleBuffer
        if let channel = AirPodsTrackRecorder.shared.airPodsChannelIndex,
           let remapped = AudioChannelRemap.duplicating(channel: channel, in: sampleBuffer) {
            written = remapped
        }
        let pts = CMSampleBufferGetPresentationTimeStamp(written)
        let hostPTS = sourceClock.map {
            CMSyncConvertTime(pts, from: $0, to: CMClockGetHostTimeClock())
        } ?? pts
        let target = lock.withLock { () -> HorizonLockMediaSink? in
            if let stopHostSeconds {
                guard hostPTS.isNumeric, hostPTS.seconds < stopHostSeconds else { return nil }
            }
            return sink
        }
        target?.appendAudio(written, routeID: routeID)
        if target != nil, hostPTS.isNumeric {
            let duration = CMSampleBufferGetDuration(written)
            let end = hostPTS.seconds + (duration.isNumeric ? max(0, duration.seconds) : 0)
            lock.withLock {
                latestDeliveredHostEndSeconds = end
                if pts.isNumeric { latestDeliveredSourceEndSeconds = pts.seconds + (duration.isNumeric ? max(0, duration.seconds) : 0) }
            }
        }
        LiveVoiceTap.shared.consume(sampleBuffer)   // REALTIME1116
    }
}


// OISAU1014A: slow first encoder submission must not hold the sensor callback.
// Copy into a bounded private pool so queued samples do not exhaust AVFoundation's
// own camera buffers. Overflow fails the take instead of claiming a lower FPS.
final class BufferedMovieMediaSink: HorizonLockMediaSink, @unchecked Sendable {
    private let recorder: HorizonLockMediaSink
    private let queue = DispatchQueue(label: "ShotGuide.shared-movie.encoder", qos: .userInitiated)
    private let lock = NSLock()
    private var pool: CVPixelBufferPool?
    private let maximumVideoBuffers: Int
    private var pendingVideo = 0
    private var pendingAudio = 0
    private var peakVideo = 0
    private var cancelled = false
    private var failure: Error?
    private var finishing = false
    private var failureHandler: (@Sendable (Error) -> Void)?
    /// RECFAIL1116: the failure reached a handler whose owner stopped the take there.
    private var failureReported = false
    private var pacing: RegularVideoFramePacing?
    private let minimumSourceSeconds: Double?
    private var lastVideo: CMSampleBuffer?
    private var paused = false
    private var repeatedVideoFrames = 0
    private var uniqueVideoFrames = 0
    private var keptSourceGaps = 0
    private var longestKeptSourceGapSeconds = 0.0
    // HFRDR1024E: a frame that cannot be copied is dropped and counted, not
    // turned into a whole-take failure.
    private var droppedVideoFrames = 0
    private var dropReasons: [String: Int] = [:]

    init(recorder: HorizonLockMediaSink, format: CMFormatDescription? = nil,
         width: Int = 0, height: Int = 0, maximumVideoBuffers: Int = 12,
         frameRate: Double? = nil, minimumSourceSeconds: Double? = nil) throws {
        self.recorder = recorder
        self.maximumVideoBuffers = maximumVideoBuffers
        pacing = frameRate.flatMap { RegularVideoFramePacing(frameRate: $0) }
        self.minimumSourceSeconds = minimumSourceSeconds
        guard maximumVideoBuffers > 0 else {
            throw HorizonLockRecorderError.invalidSample
        }
        if let format {
            pool = try Self.makePool(format: format, width: width, height: height)
        }
    }

    private static func makePool(format: CMFormatDescription, width: Int, height: Int) throws -> CVPixelBufferPool {
        guard width > 0, height > 0 else { throw HorizonLockRecorderError.invalidSample }
        var created: CVPixelBufferPool?
        let status = CVPixelBufferPoolCreate(kCFAllocatorDefault,
            [kCVPixelBufferPoolMinimumBufferCountKey: 2] as CFDictionary,
            [kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height,
             kCVPixelBufferPixelFormatTypeKey: CMFormatDescriptionGetMediaSubType(format),
             kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary,
            &created)
        guard status == kCVReturnSuccess, let created else {
            throw HorizonLockRecorderError.writer("Shared movie buffer pool could not be prepared: \(status)")
        }
        return created
    }

    private func reserve(video: Bool) -> Bool {
        lock.withLock {
            guard !cancelled, failure == nil else { return false }
            guard video ? pendingVideo < maximumVideoBuffers : pendingAudio < 96 else {
                recordFailure(HorizonLockRecorderError.writer("Shared movie encoder backlog exceeded its bounded buffers."))
                return false
            }
            if video { pendingVideo += 1; peakVideo = max(peakVideo, pendingVideo) }
            else { pendingAudio += 1 }
            return true
        }
    }

    private func release(video: Bool) {
        lock.withLock { if video { pendingVideo -= 1 } else { pendingAudio -= 1 } }
    }

    /// RECFAIL1116: keeps the first failure and reports it once while the take runs. Called with `lock` held.
    private func recordFailure(_ error: Error) {
        guard failure == nil else { return }
        failure = error
        guard !finishing, !cancelled else { return }
        CameraDiagnostics.shared.record(error: error, event: "shared_movie_failed_mid_take", fields: [
            "audit": "RECFAIL1116", "peak_video_buffers": String(peakVideo)])
        guard let handler = failureHandler else { return }
        failureHandler = nil
        failureReported = true
        DispatchQueue.global(qos: .userInitiated).async { handler(error) }
    }

    func setFailureHandler(_ handler: (@Sendable (Error) -> Void)?) {
        lock.withLock { failureHandler = handler }
        recorder.setFailureHandler(handler)
    }

    var endedEarlyFailureDescription: String? {
        lock.withLock { failureReported ? failure?.localizedDescription : nil } ?? recorder.endedEarlyFailureDescription
    }

    func appendVideo(_ sampleBuffer: CMSampleBuffer) {
        guard reserve(video: true) else { return }
        // HFRDR1024E: one uncopyable frame must not discard the take. The frame
        // is dropped with a reason so a sustained failure is still diagnosable.
        var reason: String?
        guard let copied = copyVideo(sampleBuffer, failure: &reason) else {
            release(video: true)
            recordDroppedVideoFrame(reason: reason ?? "unknown")
            return
        }
        queue.async { [self] in
            defer { release(video: true) }
            guard lock.withLock({ !cancelled && failure == nil }) else { return }
            appendPacedVideo(copied)
        }
    }

    private func recordDroppedVideoFrame(reason: String) {
        let (count, shouldLog) = lock.withLock { () -> (Int, Bool) in
            droppedVideoFrames += 1
            dropReasons[reason, default: 0] += 1
            let count = droppedVideoFrames
            return (count, count == 1 || count % 60 == 0)
        }
        guard shouldLog else { return }
        CameraDiagnostics.shared.record("shared_movie_frame_dropped", fields: [
            "dropped_video_frames": String(count),
            "drop_reason": reason,
            "buffer_limit": String(maximumVideoBuffers)
        ])
    }

    func appendAudio(_ sampleBuffer: CMSampleBuffer, routeID: String) {
        guard reserve(video: false) else { return }
        queue.async { [self] in
            defer { release(video: false) }
            guard lock.withLock({ !cancelled && failure == nil }) else { return }
            recorder.appendAudio(sampleBuffer, routeID: routeID)
        }
    }

    func setPaused(_ paused: Bool) {
        queue.async { [self] in
            self.paused = paused
            pacing?.reset()
            lastVideo = nil
            recorder.setPaused(paused)
        }
    }

    func finish() async throws -> URL {
        lock.withLock { finishing = true }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { continuation.resume() }
        }
        let state = lock.withLock { (failure, cancelled, peakVideo, droppedVideoFrames, dropReasons) }
        let failureWasReported = lock.withLock { failureReported }
        CameraDiagnostics.shared.record("shared_movie_encoder_queue_drained", fields: [
            "peak_video_buffers": String(state.2), "buffer_limit": String(maximumVideoBuffers),
            "failed": String(state.0 != nil),
            "unique_source_video_frames": String(uniqueVideoFrames),
            "held_video_frames": String(repeatedVideoFrames),
            "dropped_video_frames": String(state.3),
            "drop_reasons": Self.describeDropReasons(state.4)])
        guard !state.1 else { throw HorizonLockRecorderError.alreadyFinished }
        if let error = state.0, failureWasReported {
            // RECFAIL1116: the failure was reported when it happened and the take was stopped there, so the
            // media admitted before it is the whole take: finish it as the take. The writer's own error wins
            // when it cannot finish (its bytes are then kept under the recovery name, AUDIT1113).
            do {
                let finished = try await recorder.finish()
                CameraDiagnostics.shared.record("shared_movie_finished_after_mid_take_failure", fields: [
                    "audit": "RECFAIL1116", "reason": error.localizedDescription])
                return finished
            } catch {
                CameraDiagnostics.shared.record(error: error, event: "shared_movie_finish_after_failure_failed")
                throw error
            }
        }
        if let error = state.0 {
            // RVWAP1015A: no owner stopped the take at this failure, so it stays a failed take: the admitted
            // media is finished for local recovery under the name adoption looks for (AUDIT1113).
            if let finished = try? await recorder.finish(),
               CaptureCallbackDeadline.preservedIncompleteOutput(at: finished) != nil {
                try? FileManager.default.removeItem(at: finished)
            }
            throw error
        }
        return try await recorder.finish()
    }

    func cancel() {
        lock.withLock { cancelled = true }
        recorder.cancel()
    }

    var didApplyFinalAspectCrop: Bool { recorder.didApplyFinalAspectCrop }
    var videoTimelineOriginSeconds: Double? { recorder.videoTimelineOriginSeconds }
    var finishedWithoutAudio: Bool { recorder.finishedWithoutAudio }

    var completedPacingMetadata: [String: String] {
        var fields = ["uniqueSourceVideoFrames": String(uniqueVideoFrames),
                      "heldVideoFrames": String(repeatedVideoFrames)]
        // AUDIT1113: source pauses longer than the pacing limit that were kept as gaps.
        if keptSourceGaps > 0 {
            fields["keptSourceGapCount"] = String(keptSourceGaps)
            fields["longestKeptSourceGapSeconds"] = String(format: "%.3f", longestKeptSourceGapSeconds)
        }
        return fields
    }

    private func appendPacedVideo(_ sample: CMSampleBuffer) {
        let sourceSeconds = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        guard !paused, minimumSourceSeconds.map({ sourceSeconds >= $0 }) ?? true,
              var pacing else {
            recorder.appendVideo(sample)
            return
        }
        let plan = pacing.plan(sourceSeconds: sourceSeconds)
        self.pacing = pacing
        switch plan {
        case .invalid:
            lock.withLock { recordFailure(HorizonLockRecorderError.writer("Shared movie source gap exceeds its pacing limit.")) }
        case .resume(let gapSeconds, let current):
            // AUDIT1113 (A4): a pause longer than the pacing limit (camera stalled, still shutter, thermal
            // throttle) stays a gap in the movie instead of failing the whole take; audio is untouched.
            keptSourceGaps += 1
            longestKeptSourceGapSeconds = max(longestKeptSourceGapSeconds, gapSeconds)
            CameraDiagnostics.shared.record("shared_movie_source_gap_kept", fields: [
                "audit": "AUDIT1113",
                "gap_seconds": String(format: "%.3f", gapSeconds),
                "kept_gap_count": String(keptSourceGaps),
                "pacing_limit_seconds": "1"
            ])
            guard let currentSample = pacedCopy(sample, at: current, duration: pacing.frameDuration) else { return }
            recorder.appendVideo(currentSample)
            uniqueVideoFrames += 1
            lastVideo = sample
        case .skip:
            break
        case .emit(let repeatedStart, let count, let current):
            if count > 0, let lastVideo {
                for index in 0..<count {
                    guard let held = pacedCopy(lastVideo, at: repeatedStart + Double(index) * pacing.frameDuration,
                                               duration: pacing.frameDuration) else { return }
                    recorder.appendVideo(held)
                    repeatedVideoFrames += 1
                }
            }
            guard let currentSample = pacedCopy(sample, at: current, duration: pacing.frameDuration) else { return }
            recorder.appendVideo(currentSample)
            uniqueVideoFrames += 1
            lastVideo = sample
        }
    }

    private func pacedCopy(_ sample: CMSampleBuffer, at seconds: Double, duration: Double) -> CMSampleBuffer? {
        var timing = CMSampleTimingInfo(duration: CMTime(seconds: duration, preferredTimescale: 1_000_000_000),
            presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: 1_000_000_000), decodeTimeStamp: .invalid)
        var copy: CMSampleBuffer?
        guard CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: sample,
            sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &copy) == noErr else {
            lock.withLock { recordFailure(HorizonLockRecorderError.invalidSample) }
            return nil
        }
        return copy
    }

    private static func describeDropReasons(_ reasons: [String: Int]) -> String {
        reasons.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: ";")
    }

    private func copyVideo(_ sample: CMSampleBuffer, failure: inout String?) -> CMSampleBuffer? {
        guard let source = CMSampleBufferGetImageBuffer(sample) else {
            failure = "missing_image_buffer"
            return nil
        }
        guard let format = CMSampleBufferGetFormatDescription(sample) else {
            failure = "missing_format_description"
            return nil
        }
        // A Horizon frame may be smaller than the source sensor. Create its
        // private pool from the actual first processed frame, never upscale it.
        let creation = lock.withLock { () -> (CVPixelBufferPool?, String?) in
            if let pool { return (pool, nil) }
            do {
                let created = try Self.makePool(format: format, width: CVPixelBufferGetWidth(source),
                    height: CVPixelBufferGetHeight(source))
                self.pool = created
                return (created, nil)
            } catch {
                return (nil, "\(error)")
            }
        }
        guard let pool = creation.0 else {
            failure = "pool_creation(\(creation.1 ?? "unknown"))"
            return nil
        }
        var allocated: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(kCFAllocatorDefault, pool,
            [kCVPixelBufferPoolAllocationThresholdKey: maximumVideoBuffers] as CFDictionary, &allocated)
        guard status == kCVReturnSuccess, let destination = allocated else {
            failure = "pool_allocation(\(status))"
            return nil
        }
        let sourceWidth = CVPixelBufferGetWidth(source)
        let sourceHeight = CVPixelBufferGetHeight(source)
        guard sourceWidth == CVPixelBufferGetWidth(destination),
              sourceHeight == CVPixelBufferGetHeight(destination) else {
            failure = "geometry(\(sourceWidth)x\(sourceHeight)->\(CVPixelBufferGetWidth(destination))x\(CVPixelBufferGetHeight(destination)))"
            return nil
        }
        guard CVPixelBufferLockBaseAddress(source, .readOnly) == kCVReturnSuccess else {
            failure = "source_lock"
            return nil
        }
        defer { CVPixelBufferUnlockBaseAddress(source, .readOnly) }
        guard CVPixelBufferLockBaseAddress(destination, []) == kCVReturnSuccess else {
            failure = "destination_lock"
            return nil
        }
        defer { CVPixelBufferUnlockBaseAddress(destination, []) }
        let planes = CVPixelBufferGetPlaneCount(source)
        guard planes == CVPixelBufferGetPlaneCount(destination) else {
            failure = "plane_mismatch"
            return nil
        }
        for plane in 0..<max(1, planes) {
            let src = planes > 0 ? CVPixelBufferGetBaseAddressOfPlane(source, plane) : CVPixelBufferGetBaseAddress(source)
            let dst = planes > 0 ? CVPixelBufferGetBaseAddressOfPlane(destination, plane) : CVPixelBufferGetBaseAddress(destination)
            guard let src, let dst else {
                failure = "plane_address(\(plane))"
                return nil
            }
            let srcStride = planes > 0 ? CVPixelBufferGetBytesPerRowOfPlane(source, plane) : CVPixelBufferGetBytesPerRow(source)
            let dstStride = planes > 0 ? CVPixelBufferGetBytesPerRowOfPlane(destination, plane) : CVPixelBufferGetBytesPerRow(destination)
            let rows = planes > 0 ? CVPixelBufferGetHeightOfPlane(source, plane) : CVPixelBufferGetHeight(source)
            for row in 0..<rows { memcpy(dst.advanced(by: row * dstStride), src.advanced(by: row * srcStride), min(srcStride, dstStride)) }
        }
        CVBufferPropagateAttachments(source, destination)
        var timing = CMSampleTimingInfo()
        guard CMSampleBufferGetSampleTimingInfo(sample, at: 0, timingInfoOut: &timing) == noErr else {
            failure = "timing"
            return nil
        }
        var result: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: destination,
            formatDescription: format, sampleTiming: &timing, sampleBufferOut: &result) == noErr else {
            failure = "sample_buffer"
            return nil
        }
        if let result { CMPropagateAttachments(sample, destination: result) }
        return result
    }
}
