@preconcurrency import AVFoundation
import AudioToolbox
import CoreMedia
import CoreGraphics
import CameraQualityCore
import Foundation

final class EnhancedMicrophoneRecorder: @unchecked Sendable {
    private enum RecorderError: Error, LocalizedError {
        case alreadyFinished
        case invalidSample(String)
        case missingVideo
        case missingAudio
        case writer(String)
        case boundedBufferOverflow(String)

        var errorDescription: String? {
            switch self {
            case .alreadyFinished:
                return "Enhanced microphone recorder가 이미 종료되었습니다."
            case .invalidSample(let message):
                return message
            case .missingVideo:
                return "Enhanced microphone recording에 유효한 영상이 없습니다."
            case .missingAudio:
                return "Enhanced microphone recording에 유효한 오디오가 없습니다."
            case .writer(let message):
                return message
            case .boundedBufferOverflow(let message):
                return message
            }
        }
    }

    private struct NormalizedAudio {
        let samples: [Float]
        let durationSeconds: Double
    }

    private struct PendingAudioSample {
        let routeID: String
        let sourceSeconds: Double
        let audio: NormalizedAudio
    }

    private struct AudioFormatSignature: Equatable {
        let sampleRate: Double
        let formatID: AudioFormatID
        let formatFlags: AudioFormatFlags
        let channels: UInt32
        let bytesPerFrame: UInt32
        let bitsPerChannel: UInt32
    }

    private struct RouteConverterState {
        let signature: AudioFormatSignature
        let converter: AVAudioConverter
    }

    private struct RouteBuffer {
        var startFrame: Int64
        var samples: [Float] = []
        var previousFrame: (left: Float, right: Float)?

        var endFrame: Int64 {
            startFrame + Int64(samples.count / 2)
        }
    }

    private struct MixedAudioChunk {
        let startFrame: Int64
        let samples: [Float]

        var frameCount: Int {
            samples.count / 2
        }
    }

    private static let sampleRate = 48_000.0
    private static let channelCount = 2
    private static let mixBlockFrameCount = 480
    private static let mixLookaheadFrameCount = 480
    private static let maximumRouteCount = 3
    private static let maximumRouteBufferedFrames = 96_000
    private static let maximumPendingAudioFrames = 96_000
    private static let maximumPreVideoAudioFrames = 96_000
    private static let maximumPendingVideoCount = 2
    /// How long after arming the pre-roll gate may keep dropping frames before
    /// it gives up and anchors on the first delivered frame instead.
    ///
    /// The backlog it exists to remove is ~48 frames and drains in well under a
    /// second, so this only has to be comfortably larger than that. It is also
    /// the safety net: if the capture clock were ever offset from the host
    /// clock by more than this, the take keeps its (skewed) opening rather than
    /// coming out empty.
    private static let epochFallbackWindowSeconds = 1.2
    /// Upper bound on how long `finish` waits for the in-flight frames that
    /// are still inside the capture pipeline when the user taps stop.
    private static let maximumTailDrainSeconds = 1.6
    private static let routeRetirementGapSeconds = 1.0

    private let lock = NSLock()
    private let outputURL: URL
    private let videoSettings: [String: Any]
    private let videoTransform: CGAffineTransform
    /// Clock domain of the incoming video presentation timestamps.
    ///
    /// `AVCaptureVideoDataOutput` timestamps are expressed in
    /// `AVCaptureSession.synchronizationClock`, which is not guaranteed to run
    /// at the same rate as the host clock. The audio tap timestamps in the host
    /// clock instead. Writing both domains straight into one writer makes the
    /// two tracks disagree about how long the recording was — measured at
    /// ~0.78 s over a 5.5 s take, which is what rejected the recording — so the
    /// video timestamps are converted into the host clock on ingest.
    private let videoClock: CMClock?
    private let expectedAudioRouteIDs: Set<String>
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var mixedAudioFormatDescription: CMAudioFormatDescription?
    private let fusionEngine = ClearSceneSelectiveFusionEngine()
    private var routeConverters: [String: RouteConverterState] = [:]
    private var routeLastInputEndSeconds: [String: Double] = [:]

    private var didFinish = false
    private var paused = false
    private var videoPauseNeedsAlignment = false
    private var audioPauseNeedsAlignment = false
    private var videoPauseAnchorSourceSeconds: Double?
    private var audioPauseAnchorSourceSeconds: Double?
    private var videoPauseOffsetSeconds = 0.0
    private var audioPauseOffsetSeconds = 0.0
    private var audioOriginSourceSeconds: Double?
    private var audioOriginOutputSeconds: Double?
    private var videoOriginHostSeconds: Double?
    private var audioOriginHostSeconds: Double?
    private var createdAtHostSeconds = 0.0
    private var lastWrittenVideoHostSeconds: Double?
    private var lastAcceptedAudioHostSeconds: Double?

    /// Gap statistics for consecutive accepted video frames.
    ///
    /// The video track's length is `lastPTS - firstPTS`, which only matches the
    /// real recording length when the frames are evenly spaced. Any stall — a
    /// dropped frame, an overloaded delegate, a mid-recording reconfig — shows
    /// up here as missing PTS coverage rather than as a dropped-frame counter,
    /// which is why the recorder could report `video_drops = 0` while still
    /// writing a track 0.63 s longer than the recording actually ran.
    private var previousAcceptedVideoSourceSeconds: Double?
    private var maximumVideoSourceGapSeconds = 0.0
    private var maximumVideoSourceGapAtSeconds = 0.0
    private var videoSourceGapCount = 0
    private var videoSourceGapTotalSeconds = 0.0
    private var lastAcceptedVideoSourceEndSeconds: Double?
    private var lastAcceptedAudioSourceEndSeconds: Double?
    private var failure: Error?

    /// Per-frame arrival cadence, measured twice: once on the host clock (when
    /// the frame actually reached this recorder) and once in the frame's own PTS
    /// domain (when the camera says it was captured).
    ///
    /// A video track is `lastPTS - firstPTS` long, so the track duration only
    /// matches wall time when the two cadences agree. Comparing them per frame
    /// splits the single "the track is too long" symptom into three causes that
    /// need different fixes:
    ///   * host steps even, PTS steps evenly larger  -> timestamp rate error
    ///   * host steps bursty (near zero, then large) -> a queue is draining
    ///   * PTS steps mostly even with a few big jumps -> frames really dropped
    private var previousAcceptedVideoHostSeconds: Double?
    private var videoHostStepCount = 0
    private var videoHostStepTotalSeconds = 0.0
    private var videoHostStepMinimumSeconds: Double?
    private var videoHostStepMaximumSeconds: Double?
    private var videoSourceStepCount = 0
    private var videoSourceStepTotalSeconds = 0.0
    private var videoSourceStepMinimumSeconds: Double?
    private var videoSourceStepMaximumSeconds: Double?
    private var videoSourceStepSlowCount = 0
    private var videoSourceStepFastCount = 0
    private var videoCadenceSamples: [String] = []
    private var lastWrittenVideoSourceStepAnchor: Double?
    /// Host-clock instant the recording starts at. Frames captured before it are
    /// pre-roll and are dropped rather than written as the opening of the take.
    private var epochSourceSeconds = 0.0
    private var epochFellBack = false
    private var firstAcceptedVideoSourceSeconds: Double?
    /// Anchors for the part of the take that actually reaches the file.
    /// `firstAcceptedVideoSourceSeconds` is set on the first frame the pipeline
    /// hands over, and that frame is pre-roll that then gets dropped, so any
    /// span built on it still carries the discarded head. These two are set on
    /// the first frame that survives the epoch check instead, which is where
    /// the written take really begins.
    private var firstTimelineVideoSourceSeconds: Double?
    private var firstTimelineVideoHostSeconds: Double?
    /// Host-clock instant the user asked to stop, set while draining so the
    /// microphone stops with the stop request instead of with the video tap.
    private var audioStopHostSeconds: Double?

    private var routeBuffers: [String: RouteBuffer] = [:]
    private var pendingPreVideoAudio: [PendingAudioSample] = []
    private var pendingPreVideoAudioFrames = 0
    private var mixCursorFrame: Int64?
    private var mixOriginFrame: Int64?
    private var mixFallbackRouteIDs: Set<String> = []
    private var pendingAudio: [MixedAudioChunk] = []
    private var pendingAudioFrames = 0
    private var pendingVideo: [CMSampleBuffer] = []
    private var lastScheduledAudioEndFrame: Int64?
    private var lastScheduledVideoPTS: Double?
    private var lastWrittenVideoPTS: Double?
    private var droppedVideoCount = 0

    private var receivedVideoCount = 0
    private var writtenVideoCount = 0
    private var writtenAudioFrameCount: Int64 = 0
    private var receivedValidAudio = false

    init(
        outputURL: URL,
        videoSettings: [String: Any],
        metadata: [AVMetadataItem],
        transform: CGAffineTransform = .identity,
        videoClock: CMClock? = nil,
        expectedAudioRouteIDs: Set<String> = []
    ) throws {
        self.outputURL = outputURL
        self.videoSettings = videoSettings
        self.videoTransform = transform
        self.videoClock = videoClock
        self.expectedAudioRouteIDs = expectedAudioRouteIDs
        // The recorder is created when recording starts, so this is the
        // reference point for "how much pre-roll did the video tap hand us".
        self.createdAtHostSeconds = Self.hostSeconds()
        self.epochSourceSeconds = self.createdAtHostSeconds

        if FileManager.default.fileExists(atPath: outputURL.path) {
            throw RecorderError.writer("Enhanced microphone output URL이 이미 존재합니다.")
        }
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
        guard writer.canApply(outputSettings: videoSettings, forMediaType: .video) else {
            throw RecorderError.writer("Enhanced microphone video encoding settings are unsupported.")
        }
        writer.metadata = metadata
        self.writer = writer
    }

    var audioVideoHostOrigin: Double? {
        lock.withLock { firstTimelineVideoSourceSeconds == nil ? nil : epochSourceSeconds }
    }

    func appendVideo(_ sampleBuffer: CMSampleBuffer) {
        lock.lock()
        defer { lock.unlock() }

        guard !didFinish, !paused, failure == nil else { return }
        receivedVideoCount += 1

        guard CMSampleBufferGetNumSamples(sampleBuffer) > 0,
              let sourceFormat = CMSampleBufferGetFormatDescription(sampleBuffer),
              let sourceSeconds = hostVideoSeconds(
                  CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
              ) else {
            recordFailure(RecorderError.invalidSample("Enhanced microphone video sample의 timing 또는 format이 없습니다."))
            return
        }

        let arrivalHostSeconds = Self.hostSeconds()
        // The recording epoch is the moment the recorder was armed, not the
        // first frame that happened to arrive — the capture pipeline runs about
        // 48 frames deep, so the first frames it hands over were captured
        // before the record button was pressed. Anything older than the epoch
        // falls out at the `before_recording_epoch` check below.
        //
        // Safety net: if the capture clock were offset from the host clock
        // enough that no frame is ever newer than the epoch, fall back to
        // anchoring on the first delivered frame so the take is short rather
        // than empty.
        // Without a video clock the source timestamps live in an arbitrary
        // timebase, so comparing them with the host-clock epoch is meaningless:
        // every frame would look older than the recorder and the whole take
        // would be discarded as pre-roll (`missingVideo` on finish). Anchor on
        // the first delivered frame instead — the behaviour this recorder had
        // before the epoch existed.
        if firstAcceptedVideoSourceSeconds == nil, videoClock == nil {
            epochSourceSeconds = sourceSeconds
        } else if firstAcceptedVideoSourceSeconds == nil,
                  sourceSeconds < epochSourceSeconds,
                  arrivalHostSeconds - createdAtHostSeconds >= Self.epochFallbackWindowSeconds {
            epochSourceSeconds = sourceSeconds
            epochFellBack = true
            CameraDiagnostics.shared.record("enhanced_microphone_epoch_fallback", fields: [
                "since_armed_seconds": String(
                    format: "%.6f", arrivalHostSeconds - createdAtHostSeconds
                ),
                "staleness_seconds": String(format: "%.6f", createdAtHostSeconds - sourceSeconds)
            ])
        }

        applyPendingVideoPauseAlignment(for: sourceSeconds)
        if firstAcceptedVideoSourceSeconds == nil {
            firstAcceptedVideoSourceSeconds = sourceSeconds
            videoOriginHostSeconds = arrivalHostSeconds
        }
        guard let retimedSeconds = outputSeconds(for: sourceSeconds), retimedSeconds >= -0.000_001 else {
            recordVideoDrop(reason: "before_recording_epoch")
            return
        }
        if firstTimelineVideoSourceSeconds == nil {
            firstTimelineVideoSourceSeconds = sourceSeconds
            firstTimelineVideoHostSeconds = arrivalHostSeconds
        }
        let outputSeconds = max(0, retimedSeconds)
        if let previous = lastScheduledVideoPTS, outputSeconds <= previous + 0.000_001 {
            recordVideoDrop(reason: "late_video_timestamp")
            return
        }
        // Two nominal frame intervals is already a stall at 60 fps, so 0.1 s is
        // a deliberately generous threshold that cannot be reached by jitter.
        if let previous = previousAcceptedVideoSourceSeconds {
            let gap = sourceSeconds - previous
            if gap > 0.1 {
                videoSourceGapCount += 1
                videoSourceGapTotalSeconds += gap
                if gap > maximumVideoSourceGapSeconds {
                    maximumVideoSourceGapSeconds = gap
                    maximumVideoSourceGapAtSeconds = outputSeconds
                }
            }
        }
        previousAcceptedVideoSourceSeconds = sourceSeconds
        recordVideoCadence(sourceSeconds: sourceSeconds)

        do {
            if videoInput == nil {
                try startWriter(sourceFormat: sourceFormat)
            }
            guard let retimed = retimedVideoSample(sampleBuffer, outputSeconds: outputSeconds) else {
                recordFailure(RecorderError.invalidSample("Enhanced microphone video timing을 보정할 수 없습니다."))
                return
            }
            pendingVideo.append(retimed)
            lastScheduledVideoPTS = outputSeconds
            let duration = hostVideoDuration(of: sampleBuffer)
            lastAcceptedVideoSourceEndSeconds = sourceSeconds + duration
            if pendingVideo.count > Self.maximumPendingVideoCount {
                pendingVideo.removeLast()
                recordVideoDrop(reason: "writer_back_pressure")
            }
            flushPendingVideo()
            flushPendingAudio()
        } catch {
            recordFailure(error)
        }
    }

    func appendAudio(_ sampleBuffer: CMSampleBuffer, routeID: String) {
        lock.lock()
        defer { lock.unlock() }
        guard !didFinish, !paused, failure == nil else { return }

        let normalized: NormalizedAudio
        do {
            normalized = try normalizeAudio(sampleBuffer, routeID: routeID)
        } catch {
            recordFailure(error)
            return
        }
        guard !didFinish, !paused, failure == nil else { return }
        guard !routeID.isEmpty else {
            recordFailure(RecorderError.invalidSample("Enhanced microphone audio routeID가 비어 있습니다."))
            return
        }
        guard !normalized.samples.isEmpty else {
            recordFailure(RecorderError.invalidSample("Enhanced microphone audio sample이 비어 있습니다."))
            return
        }

        guard let sourceSeconds = numericSeconds(
            CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        ) else {
            recordFailure(RecorderError.invalidSample("Enhanced microphone audio sample의 timing이 없습니다."))
            return
        }
        // The microphone tap is nearly live (measured ~0.07 s behind) while the
        // video tap runs ~0.8 s deep, so during the stop-time drain below the
        // audio would keep going for the whole drain and end up longer than the
        // video it is supposed to match. Stop taking audio at the stop instant.
        if let stop = audioStopHostSeconds, sourceSeconds >= stop { return }
        applyPendingAudioPauseAlignment(for: sourceSeconds)
        if audioOriginSourceSeconds == nil {
            audioOriginSourceSeconds = sourceSeconds
            audioOriginHostSeconds = Self.hostSeconds()
            // With a video clock both taps are expressed on the host clock, so
            // the audio keeps its true offset from the recording epoch. Without
            // one the audio timestamps live in their own domain and subtracting
            // the video epoch from them is meaningless — rebase onto the video
            // timeline instead, which is what aligned the two tracks before the
            // epoch existed.
            audioOriginOutputSeconds = videoClock == nil
                ? max(0, lastScheduledVideoPTS ?? 0)
                : max(0, sourceSeconds - epochSourceSeconds)
            // The origin gap alone cannot say whether the microphone genuinely
            // started late or whether the audio tap timestamps in a different
            // domain than the video tap. Comparing each tap's first PTS against
            // the host clock at hand-over time separates the two: a matching
            // PTS-minus-host difference across taps means one shared clock (so
            // the gap is a real delay), a difference equal to the gap means the
            // taps are timestamped in different domains.
            let videoHost = videoOriginHostSeconds ?? 0
            let audioHost = audioOriginHostSeconds ?? 0
            CameraDiagnostics.shared.record("enhanced_microphone_clock_aligned", fields: [
                "video_origin_seconds": String(format: "%.6f", firstAcceptedVideoSourceSeconds ?? 0),
                "audio_origin_seconds": String(format: "%.6f", sourceSeconds),
                "audio_output_seconds": String(format: "%.6f", audioOriginOutputSeconds ?? 0),
                "origin_gap_seconds": String(
                    format: "%.6f",
                    sourceSeconds - (firstAcceptedVideoSourceSeconds ?? sourceSeconds)
                ),
                "video_source_minus_host": String(
                    format: "%.6f",
                    (firstAcceptedVideoSourceSeconds ?? 0) - videoHost
                ),
                "audio_source_minus_host": String(
                    format: "%.6f",
                    sourceSeconds - audioHost
                ),
                "audio_first_host_after_video_first_host": String(
                    format: "%.6f",
                    audioHost - videoHost
                )
            ])
        }
        guard let exactStartFrame = exactAudioOutputFrame(sourceSeconds: sourceSeconds) else { return }

        var samples = normalized.samples
        if exactStartFrame < 0 {
            let framesToTrim = min(samples.count / 2, Int(ceil(-exactStartFrame)))
            samples.removeFirst(framesToTrim * 2)
            guard !samples.isEmpty else { return }
        }
        let integerStartFrame = Int64(floor(max(0, exactStartFrame)))
        let external = routeID.hasSuffix("external")
        if external != routeBuffers.keys.contains(where: { $0.hasSuffix("external") }), !routeBuffers.isEmpty {
            routeBuffers.removeAll()
            routeConverters = routeConverters.filter { $0.key == routeID }
        }
        if routeBuffers[routeID] == nil, routeBuffers.count >= Self.maximumRouteCount {
            if let oldest = routeBuffers.min(by: { $0.value.endFrame < $1.value.endFrame }),
               integerStartFrame - oldest.value.endFrame > 2_400 {
                routeBuffers.removeValue(forKey: oldest.key)
                routeConverters.removeValue(forKey: oldest.key)
            } else {
                routeConverters.removeValue(forKey: routeID)
                return
            }
        }
        let fraction = max(0, exactStartFrame - floor(exactStartFrame))
        if fraction > 0.000_001 {
            let previousFrame = routeBuffers[routeID]?.previousFrame
            samples = ClearSceneFractionalDelay.apply(
                samples,
                fraction: fraction,
                previousFrame: previousFrame
            )
        }
        insert(samples: samples, at: integerStartFrame, routeID: routeID)
        if let last = samples.last,
           samples.count >= 2,
           var route = routeBuffers[routeID] {
            route.previousFrame = (
                left: samples[samples.count - 2],
                right: last
            )
            routeBuffers[routeID] = route
        }
        receivedValidAudio = true
        lastAcceptedAudioHostSeconds = Self.hostSeconds()
        let audioEndSeconds = sourceSeconds + normalized.durationSeconds
        lastAcceptedAudioSourceEndSeconds = max(
            lastAcceptedAudioSourceEndSeconds ?? audioEndSeconds,
            audioEndSeconds
        )
        drainMix(final: false)
        flushPendingAudio()
    }

    func setPaused(_ paused: Bool) {
        lock.lock()
        defer { lock.unlock() }
        guard !didFinish, self.paused != paused else { return }

        self.paused = paused
        if paused {
            drainMix(final: true)
            flushPendingAudio()
            for state in routeConverters.values { state.converter.reset() }
            videoPauseAnchorSourceSeconds = lastAcceptedVideoSourceEndSeconds
            audioPauseAnchorSourceSeconds = lastAcceptedAudioSourceEndSeconds
            videoPauseNeedsAlignment = videoPauseAnchorSourceSeconds != nil
            audioPauseNeedsAlignment = audioPauseAnchorSourceSeconds != nil
        } else {
            videoPauseNeedsAlignment = videoPauseAnchorSourceSeconds != nil
            audioPauseNeedsAlignment = audioPauseAnchorSourceSeconds != nil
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
        pendingAudio.removeAll()
        pendingVideo.removeAll()
        routeBuffers.removeAll()
        lock.unlock()

        writer?.cancelWriting()
        removeOutputFile()
    }

    /// Waits for the frames that are still inside the capture pipeline.
    ///
    /// The pipeline runs about 48 frames deep, so when the user taps stop the
    /// last ~0.8 s of footage is still in flight and is normally thrown away.
    /// This has to run while the recorder is still attached to the video tap —
    /// `CameraCaptureService` detaches it before calling `finish`, so the wait
    /// is a separate step it calls first.
    func drainToPresent() async {
        let stopHostSeconds = Self.hostSeconds()
        lock.withLock { audioStopHostSeconds = stopHostSeconds }
        var drainedSeconds = 0.0
        while drainedSeconds < Self.maximumTailDrainSeconds {
            let caughtUp = lock.withLock {
                previousAcceptedVideoSourceSeconds.map { $0 >= stopHostSeconds } ?? true
            }
            if caughtUp { break }
            try? await Task.sleep(nanoseconds: 10_000_000)
            drainedSeconds += 0.01
        }
        CameraDiagnostics.shared.record("enhanced_microphone_tail_drain", fields: [
            "drain_seconds": String(format: "%.3f", drainedSeconds),
            "caught_up": String(drainedSeconds < Self.maximumTailDrainSeconds)
        ])
    }

    func finish() async throws -> URL {
        let (initialFailure, writer, initialVideoInput, initialAudioInput) = try lock.withLock {
            guard !didFinish else { throw RecorderError.alreadyFinished }
            didFinish = true
            drainMix(final: true)
            flushPendingVideo()
            flushPendingAudio()
            return (failure, self.writer, videoInput, audioInput)
        }

        if let initialFailure {
            cleanup(writer)
            throw initialFailure
        }
        guard let writer, let initialVideoInput, let initialAudioInput else {
            cleanup(writer)
            throw RecorderError.missingVideo
        }

        do {
            for _ in 0..<500 {
                let (currentFailure, pending) = lock.withLock {
                    drainMix(final: true)
                    flushPendingVideo()
                    flushPendingAudio()
                    return (failure, pendingVideo.isEmpty && pendingAudio.isEmpty)
                }

                if let currentFailure {
                    cleanup(writer)
                    throw currentFailure
                }
                if pending { break }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
        } catch {
            cleanup(writer)
            throw error
        }

        let (finalFailure, hasWrittenVideo, hasWrittenAudio, hasPendingMedia) = lock.withLock {
            (failure, writtenVideoCount > 0, writtenAudioFrameCount > 0,
             !pendingVideo.isEmpty || !pendingAudio.isEmpty)
        }

        if let finalFailure {
            cleanup(writer)
            throw finalFailure
        }
        guard hasWrittenVideo else {
            cleanup(writer)
            throw RecorderError.missingVideo
        }
        guard receivedValidAudio, hasWrittenAudio else {
            cleanup(writer)
            throw RecorderError.missingAudio
        }
        guard !hasPendingMedia else {
            cleanup(writer)
            throw RecorderError.boundedBufferOverflow("Enhanced microphone media writer가 종료 전에 pending buffer를 비우지 못했습니다.")
        }

        initialVideoInput.markAsFinished()
        initialAudioInput.markAsFinished()
        await withCheckedContinuation { continuation in
            writer.finishWriting {
                continuation.resume()
            }
        }
        guard writer.status == .completed else {
            let error = writer.error.map {
                RecorderError.writer($0.localizedDescription)
            } ?? RecorderError.writer("Enhanced microphone writer가 완료되지 않았습니다.")
            cleanup(writer)
            throw error
        }

        lock.withLock { self.writer = nil }
        let counters = lock.withLock {
            (
                video: writtenVideoCount,
                drops: droppedVideoCount,
                audioFrames: writtenAudioFrameCount,
                receivedVideo: receivedVideoCount,
                lastWrittenVideoPTS: lastWrittenVideoPTS,
                lastAudioEndFrame: lastScheduledAudioEndFrame,
                videoSourceFirst: firstAcceptedVideoSourceSeconds,
                videoSourceLast: lastAcceptedVideoSourceEndSeconds,
                videoTimelineSourceFirst: firstTimelineVideoSourceSeconds,
                videoTimelineHostFirst: firstTimelineVideoHostSeconds,
                audioSourceFirst: audioOriginSourceSeconds,
                audioSourceLast: audioOriginSourceSeconds.map { first in
                    lastScheduledAudioEndFrame.map { first + Double($0) / Self.sampleRate } ?? first
                },
                createdAtHost: createdAtHostSeconds,
                videoFirstHost: videoOriginHostSeconds,
                videoLastHost: lastWrittenVideoHostSeconds,
                audioFirstHost: audioOriginHostSeconds,
                audioLastHost: lastAcceptedAudioHostSeconds,
                maxVideoGap: maximumVideoSourceGapSeconds,
                maxVideoGapAtSeconds: maximumVideoSourceGapAtSeconds,
                videoGapCount: videoSourceGapCount,
                videoGapTotalSeconds: videoSourceGapTotalSeconds,
                hostStepCount: videoHostStepCount,
                hostStepAverage: Self.averageStep(total: videoHostStepTotalSeconds, count: videoHostStepCount),
                hostStepMinimum: videoHostStepMinimumSeconds,
                hostStepMaximum: videoHostStepMaximumSeconds,
                sourceStepCount: videoSourceStepCount,
                sourceStepAverage: Self.averageStep(total: videoSourceStepTotalSeconds, count: videoSourceStepCount),
                sourceStepMinimum: videoSourceStepMinimumSeconds,
                sourceStepMaximum: videoSourceStepMaximumSeconds,
                sourceStepSlowCount: videoSourceStepSlowCount,
                sourceStepFastCount: videoSourceStepFastCount,
                cadenceSamples: videoCadenceSamples.joined(separator: ","),
                epochFellBack: epochFellBack
            )
        }
        CameraDiagnostics.shared.record("enhanced_microphone_recording_finished", fields: [
            "video_frames": String(counters.video), "video_drops": String(counters.drops),
            "audio_frames": String(counters.audioFrames), "audio_channels": String(Self.channelCount),
            "received_video_frames": String(counters.receivedVideo),
            "last_written_video_pts": counters.lastWrittenVideoPTS.map {
                String(format: "%.6f", $0)
            } ?? "none",
            "last_scheduled_audio_end_seconds": counters.lastAudioEndFrame.map {
                String(format: "%.6f", Double($0) / Self.sampleRate)
            } ?? "none",
            // The two source windows are what decide whether the microphone
            // started late or simply carries a shifted clock. They are reported
            // in the taps' own PTS domains, so their difference is meaningful
            // only together with the host-clock deltas above.
            "video_source_first": counters.videoSourceFirst.map {
                String(format: "%.6f", $0)
            } ?? "none",
            "video_source_last": counters.videoSourceLast.map {
                String(format: "%.6f", $0)
            } ?? "none",
            "video_source_span": counters.videoSourceFirst.flatMap { first in
                counters.videoSourceLast.map { String(format: "%.6f", $0 - first) }
            } ?? "none",
            "audio_source_first": counters.audioSourceFirst.map {
                String(format: "%.6f", $0)
            } ?? "none",
            "audio_source_last": counters.audioSourceLast.map {
                String(format: "%.6f", $0)
            } ?? "none",
            "audio_source_span": counters.audioSourceFirst.flatMap { first in
                counters.audioSourceLast.map { String(format: "%.6f", $0 - first) }
            } ?? "none",
            // Real-time windows, in host-clock seconds. These are what separate
            // "the video tap handed over footage captured before recording
            // started" from "the audio tap stopped early": the source windows
            // above are in each tap's own PTS domain, so only the host clock can
            // place them on a common timeline.
            "video_first_host_before_created": counters.videoFirstHost.map {
                String(format: "%.6f", counters.createdAtHost - $0)
            } ?? "none",
            "video_last_host_before_finish": counters.videoLastHost.map {
                String(format: "%.6f", Self.hostSeconds() - $0)
            } ?? "none",
            "audio_first_host_before_created": counters.audioFirstHost.map {
                String(format: "%.6f", counters.createdAtHost - $0)
            } ?? "none",
            "audio_last_host_before_finish": counters.audioLastHost.map {
                String(format: "%.6f", Self.hostSeconds() - $0)
            } ?? "none",
            "video_first_host_to_audio_first_host": counters.videoFirstHost.flatMap { videoFirst in
                counters.audioFirstHost.map { String(format: "%.6f", $0 - videoFirst) }
            } ?? "none",
            "video_last_host_to_audio_last_host": counters.videoLastHost.flatMap { videoLast in
                counters.audioLastHost.map { String(format: "%.6f", $0 - videoLast) }
            } ?? "none",
            // Wall-clock length of the whole recording, measured on the host
            // clock. Both taps' PTS domains are hardware clocks whose rate need
            // not match the host clock, so this is the only figure that can
            // arbitrate between the two source spans.
            "recording_host_span": String(
                format: "%.6f",
                Self.hostSeconds() - counters.createdAtHost
            ),
            // PTS-minus-host at the last frame, to compare against the same
            // figure recorded at the first frame by `clock_aligned`. If the two
            // agree, the gap between the taps is a pure clock offset and both
            // spans should have matched. If the last-frame figure is smaller,
            // the pipeline drained a backlog during the recording, which is what
            // inflates the video track beyond the true recording length.
            "video_source_last_minus_host": counters.videoLastHost.flatMap { host in
                counters.videoSourceLast.map { String(format: "%.6f", $0 - host) }
            } ?? "none",
            "audio_source_last_minus_host": counters.audioLastHost.flatMap { host in
                counters.audioSourceLast.map { String(format: "%.6f", $0 - host) }
            } ?? "none",
            "video_max_gap_seconds": String(format: "%.6f", counters.maxVideoGap),
            "video_max_gap_at_output_seconds": String(
                format: "%.6f", counters.maxVideoGapAtSeconds
            ),
            "video_gap_count": String(counters.videoGapCount),
            "video_gap_total_seconds": String(format: "%.6f", counters.videoGapTotalSeconds),
            // Per-frame cadence: the first number of each pair is the host-clock
            // gap between two frames reaching this recorder, the second is the
            // gap the camera's own timestamps claim. A 60 fps capture should
            // show both at ~0.0167; a stretched track shows the second larger
            // than the first on every single frame.
            "video_host_span": counters.videoFirstHost.flatMap { first in
                counters.videoLastHost.map { String(format: "%.6f", $0 - first) }
            } ?? "none",
            "video_host_step_count": String(counters.hostStepCount),
            "video_host_step_avg_ms": Self.milliseconds(counters.hostStepAverage),
            "video_host_step_min_ms": Self.milliseconds(counters.hostStepMinimum),
            "video_host_step_max_ms": Self.milliseconds(counters.hostStepMaximum),
            "video_source_step_count": String(counters.sourceStepCount),
            "video_source_step_avg_ms": Self.milliseconds(counters.sourceStepAverage),
            "video_source_step_min_ms": Self.milliseconds(counters.sourceStepMinimum),
            "video_source_step_max_ms": Self.milliseconds(counters.sourceStepMaximum),
            "video_source_step_slow_count": String(counters.sourceStepSlowCount),
            "video_source_step_fast_count": String(counters.sourceStepFastCount),
            "video_cadence_samples": counters.cadenceSamples.isEmpty ? "none" : counters.cadenceSamples,
            "video_epoch_fell_back": String(counters.epochFellBack),
            // Spans measured from the first frame that survived the epoch check.
            // The `video_*_span` pair above starts at the first frame the
            // pipeline handed over, which is pre-roll that is dropped, so those
            // two keep the discarded head and must not be compared against the
            // recording duration. These two are the ones to compare.
            "video_timeline_source_span": counters.videoTimelineSourceFirst.flatMap { first in
                counters.videoSourceLast.map { String(format: "%.6f", $0 - first) }
            } ?? "none",
            "video_timeline_host_span": counters.videoTimelineHostFirst.flatMap { first in
                counters.videoLastHost.map { String(format: "%.6f", $0 - first) }
            } ?? "none"
        ])
        await recordTrackRanges(for: outputURL)
        return outputURL
    }

    /// Records the finished movie's real track time ranges.
    ///
    /// The aggregate counters above cannot stand in for the track lengths: they
    /// count appended samples, whereas the player-visible length is the track's
    /// end PTS minus its start PTS, and the two diverge whenever samples are
    /// retimed, reordered, or dropped at the tail. This output is later merged
    /// with the camera's video and re-validated by `MediaTrackReadback`, so
    /// knowing these ranges is what separates "the recorder wrote a skewed
    /// movie" from "the skew was introduced downstream by the merge".
    private func recordTrackRanges(for url: URL) async {
        var fields: [String: String] = [:]
        let asset = AVURLAsset(url: url)
        do {
            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            fields["video_track_count"] = String(videoTracks.count)
            fields["audio_track_count"] = String(audioTracks.count)

            var videoEnd: Double?
            if let videoTrack = videoTracks.first {
                let range = try await videoTrack.load(.timeRange)
                if range.start.isNumeric, range.duration.isNumeric {
                    let end = (range.start + range.duration).seconds
                    fields["video_track_start"] = String(format: "%.6f", range.start.seconds)
                    fields["video_track_end"] = String(format: "%.6f", end)
                    fields["video_track_duration"] = String(format: "%.6f", range.duration.seconds)
                    videoEnd = end
                }
            }
            if let audioTrack = audioTracks.first {
                let range = try await audioTrack.load(.timeRange)
                if range.start.isNumeric, range.duration.isNumeric {
                    let end = (range.start + range.duration).seconds
                    fields["audio_track_start"] = String(format: "%.6f", range.start.seconds)
                    fields["audio_track_end"] = String(format: "%.6f", end)
                    fields["audio_track_duration"] = String(format: "%.6f", range.duration.seconds)
                    if let videoEnd {
                        fields["av_end_skew_seconds"] = String(format: "%.6f", end - videoEnd)
                    }
                }
            }
        } catch {
            fields["track_range_error"] = error.localizedDescription
        }
        CameraDiagnostics.shared.record("enhanced_microphone_track_ranges", fields: fields)
    }

    private func startWriter(sourceFormat: CMFormatDescription) throws {
        guard let writer else {
            throw RecorderError.writer("Enhanced microphone writer가 없습니다.")
        }

        // OMNASP1009: capture connections can physically rotate the buffer.
        // MultiCam's fallback settings still describe the unrotated sensor;
        // encoding that portrait buffer into landscape dimensions stretches it.
        let dimensions = CMVideoFormatDescriptionGetDimensions(sourceFormat)
        let requestedWidth = (videoSettings[AVVideoWidthKey] as? NSNumber)?.intValue ?? 0
        let requestedHeight = (videoSettings[AVVideoHeightKey] as? NSNumber)?.intValue ?? 0
        let width = Int(dimensions.width), height = Int(dimensions.height)
        guard width > 0, height > 0,
              (width == requestedWidth && height == requestedHeight)
                || (width == requestedHeight && height == requestedWidth) else {
            throw RecorderError.invalidSample("Enhanced microphone video raster differs from requested encoding dimensions.")
        }
        var encodingSettings = videoSettings
        encodingSettings[AVVideoWidthKey] = width
        encodingSettings[AVVideoHeightKey] = height
        CameraDiagnostics.shared.record("enhanced_microphone_video_raster_applied", fields: [
            "requested_dimensions": "\(requestedWidth)x\(requestedHeight)",
            "source_dimensions": "\(width)x\(height)",
            "encoded_dimensions": "\(width)x\(height)",
            "rotation_radians": String(atan2(videoTransform.b, videoTransform.a))
        ])
        let videoInput = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: encodingSettings,
            sourceFormatHint: sourceFormat
        )
        videoInput.expectsMediaDataInRealTime = true
        videoInput.transform = videoTransform

        let audioInput = AVAssetWriterInput(
            mediaType: .audio,
            outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: Self.sampleRate,
                AVNumberOfChannelsKey: Self.channelCount,
                AVEncoderBitRateKey: 192_000
            ]
        )
        audioInput.expectsMediaDataInRealTime = true

        guard writer.canAdd(videoInput), writer.canAdd(audioInput) else {
            throw RecorderError.writer("Enhanced microphone writer 입력을 추가할 수 없습니다.")
        }
        writer.add(videoInput)
        writer.add(audioInput)
        guard writer.startWriting() else {
            throw RecorderError.writer(
                writer.error?.localizedDescription ?? "Enhanced microphone writer를 시작할 수 없습니다."
            )
        }
        writer.startSession(atSourceTime: .zero)
        self.videoInput = videoInput
        self.audioInput = audioInput
    }

    private func normalizeAudio(
        _ sampleBuffer: CMSampleBuffer,
        routeID: String
    ) throws -> NormalizedAudio {
        guard CMSampleBufferGetNumSamples(sampleBuffer) > 0,
              CMSampleBufferDataIsReady(sampleBuffer),
              let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer),
              var streamDescription = CMAudioFormatDescriptionGetStreamBasicDescription(
                  formatDescription
              )?.pointee else {
            throw RecorderError.invalidSample("Enhanced microphone audio sample의 PCM format이 없습니다.")
        }
        guard streamDescription.mFormatID == kAudioFormatLinearPCM,
              streamDescription.mSampleRate.isFinite,
              (8_000...192_000).contains(streamDescription.mSampleRate),
              streamDescription.mChannelsPerFrame > 0,
              streamDescription.mChannelsPerFrame <= 2 else {
            throw RecorderError.invalidSample("Enhanced microphone은 1~2채널 linear PCM audio만 지원합니다.")
        }

        let inputFrameCount = CMSampleBufferGetNumSamples(sampleBuffer)
        guard inputFrameCount <= 65_536 else {
            throw RecorderError.invalidSample("Enhanced microphone audio sample frame 수가 너무 큽니다.")
        }
        guard let sourceFormat = AVAudioFormat(streamDescription: &streamDescription),
              let sourceBuffer = AVAudioPCMBuffer(
                  pcmFormat: sourceFormat,
                  frameCapacity: AVAudioFrameCount(inputFrameCount)
              ) else {
            throw RecorderError.invalidSample("Enhanced microphone source PCM buffer를 구성할 수 없습니다.")
        }
        sourceBuffer.frameLength = AVAudioFrameCount(inputFrameCount)
        let copyStatus = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer,
            at: 0,
            frameCount: Int32(inputFrameCount),
            into: sourceBuffer.mutableAudioBufferList
        )
        guard copyStatus == noErr else {
            throw RecorderError.invalidSample("Enhanced microphone PCM data를 복사할 수 없습니다.")
        }

        guard let destinationFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Self.sampleRate,
            channels: AVAudioChannelCount(Self.channelCount),
            interleaved: true
        ) else {
            throw RecorderError.invalidSample("Enhanced microphone resampler를 구성할 수 없습니다.")
        }

        let signature = AudioFormatSignature(
            sampleRate: streamDescription.mSampleRate,
            formatID: streamDescription.mFormatID,
            formatFlags: streamDescription.mFormatFlags,
            channels: streamDescription.mChannelsPerFrame,
            bytesPerFrame: streamDescription.mBytesPerFrame,
            bitsPerChannel: streamDescription.mBitsPerChannel
        )
        let converter: AVAudioConverter
        if let state = routeConverters[routeID], state.signature == signature {
            converter = state.converter
        } else {
            routeConverters[routeID]?.converter.reset()
            guard let newConverter = AVAudioConverter(
                from: sourceFormat,
                to: destinationFormat
            ) else {
                throw RecorderError.invalidSample("Enhanced microphone resampler를 구성할 수 없습니다.")
            }
            converter = newConverter
            converter.primeMethod = .none
            routeConverters[routeID] = RouteConverterState(
                signature: signature,
                converter: newConverter
            )
        }

        let outputCapacity = AVAudioFrameCount(
            max(
                1,
                Int(ceil(Double(inputFrameCount) * Self.sampleRate / streamDescription.mSampleRate)) + 4
            )
        )
        guard let outputBuffer = AVAudioPCMBuffer(
            pcmFormat: destinationFormat,
            frameCapacity: outputCapacity
        ) else {
            throw RecorderError.invalidSample("Enhanced microphone output PCM buffer를 구성할 수 없습니다.")
        }
        var suppliedInput = false
        var conversionError: NSError?
        let conversionStatus = converter.convert(to: outputBuffer, error: &conversionError) {
            _, inputStatus in
            guard !suppliedInput else {
                inputStatus.pointee = .noDataNow
                return nil
            }
            suppliedInput = true
            inputStatus.pointee = .haveData
            return sourceBuffer
        }
        guard conversionStatus == .haveData || conversionStatus == .inputRanDry,
              outputBuffer.frameLength > 0 else {
            throw RecorderError.invalidSample(
                "Enhanced microphone PCM resampling에 실패했습니다: \(conversionError?.localizedDescription ?? "알 수 없는 converter 오류")"
            )
        }

        let frameCount = Int(outputBuffer.frameLength)
        guard frameCount > 0 else {
            throw RecorderError.invalidSample("Enhanced microphone resampling 결과가 비어 있습니다.")
        }
        let outputList = UnsafeMutableAudioBufferListPointer(outputBuffer.mutableAudioBufferList)
        guard outputList.count == 1,
              outputList[0].mNumberChannels == UInt32(Self.channelCount),
              let data = outputList[0].mData else {
            throw RecorderError.invalidSample("Enhanced microphone stereo PCM output이 interleaved가 아닙니다.")
        }
        let pointer = data.assumingMemoryBound(to: Float.self)
        let samples = Array(
            UnsafeBufferPointer(start: pointer, count: frameCount * Self.channelCount)
        )
        return NormalizedAudio(
            samples: samples,
            durationSeconds: Double(inputFrameCount) / streamDescription.mSampleRate
        )
    }

    private func insert(samples: [Float], at startFrame: Int64, routeID: String) {
        guard !samples.isEmpty else { return }
        var route = routeBuffers[routeID] ?? RouteBuffer(startFrame: startFrame)
        var adjustedStartFrame = startFrame
        var adjustedSamples = samples

        if route.samples.isEmpty {
            if routeBuffers[routeID] != nil, startFrame < route.startFrame {
                return
            }
            route.startFrame = startFrame
        }
        if adjustedStartFrame < route.startFrame {
            let dropFrames = min(
                adjustedSamples.count / 2,
                Int(route.startFrame - adjustedStartFrame)
            )
            if dropFrames >= adjustedSamples.count / 2 { return }
            adjustedSamples = Array(adjustedSamples.dropFirst(dropFrames * 2))
            adjustedStartFrame += Int64(dropFrames)
        }

        if adjustedStartFrame > route.endFrame {
            let gapFrames = adjustedStartFrame - route.endFrame
            if gapFrames > Int64(Self.maximumRouteBufferedFrames) {
                route.startFrame = adjustedStartFrame
                route.samples = adjustedSamples
            } else {
                route.samples.append(contentsOf: repeatElement(
                    Float.zero,
                    count: Int(gapFrames) * Self.channelCount
                ))
                route.samples.append(contentsOf: adjustedSamples)
            }
        } else {
            let overlapFrames = max(0, route.endFrame - adjustedStartFrame)
            let incomingFrames = adjustedSamples.count / Self.channelCount
            if overlapFrames >= Int64(incomingFrames) { return }
            if overlapFrames > 0 {
                adjustedSamples = Array(
                    adjustedSamples.dropFirst(Int(overlapFrames) * Self.channelCount)
                )
            }
            route.samples.append(contentsOf: adjustedSamples)
        }

        let frameCount = route.samples.count / Self.channelCount
        if frameCount > Self.maximumRouteBufferedFrames {
            let dropFrames = frameCount - Self.maximumRouteBufferedFrames
            route.samples.removeFirst(dropFrames * Self.channelCount)
            route.startFrame += Int64(dropFrames)
        }
        routeBuffers[routeID] = route
    }

    private func drainMix(final: Bool) {
        while failure == nil {
            let availableRoutes = routeBuffers.values.filter { !$0.samples.isEmpty }
            guard !availableRoutes.isEmpty else { return }
            if mixCursorFrame == nil {
                mixCursorFrame = availableRoutes.map(\.startFrame).min()
                mixOriginFrame = mixCursorFrame
            }
            guard let cursor = mixCursorFrame else { return }
            guard let maximumEndFrame = availableRoutes.map(\.endFrame).max(), cursor < maximumEndFrame else {
                return
            }

            let overlappingRoutes = routeBuffers.filter { _, route in
                route.startFrame < maximumEndFrame && route.endFrame > cursor
            }
            if overlappingRoutes.isEmpty {
                if let nextStart = availableRoutes
                    .map(\.startFrame)
                    .filter({ $0 > cursor })
                    .min() {
                    mixCursorFrame = nextStart
                    continue
                }
                return
            }

            // OMNASP1009: the fastest callback must not consume PCM that the
            // other configured microphones have not delivered yet.
            let externalIDs = routeBuffers.keys.filter { $0.hasSuffix("external") }
            let expectedIDs = externalIDs.isEmpty ? expectedAudioRouteIDs : Set(externalIDs)
            let routeEnds = expectedIDs.isEmpty ? routeBuffers.values.map { Optional($0.endFrame) }
                : expectedIDs.map { routeBuffers[$0]?.endFrame }
            let mixEnd = AudioRouteMixWindow.endFrame(routeEnds: routeEnds, maximumEnd: maximumEndFrame,
                origin: mixOriginFrame ?? cursor, maximumLag: Int64(Self.sampleRate * Self.routeRetirementGapSeconds),
                final: final)
            if !final {
                let lagLimit = Int64(Self.sampleRate * Self.routeRetirementGapSeconds)
                let lagging = Set(expectedIDs.filter {
                    maximumEndFrame - (routeBuffers[$0]?.endFrame ?? mixOriginFrame ?? cursor) >= lagLimit
                })
                if lagging != mixFallbackRouteIDs {
                    mixFallbackRouteIDs = lagging
                    CameraDiagnostics.shared.record("enhanced_microphone_mix_input_timing_changed", fields: [
                        "reason": lagging.isEmpty ? "inputs_caught_up" : "audio_input_lag_timeout",
                        "lagging_route_ids": lagging.sorted().joined(separator: ","),
                        "wait_limit_seconds": String(Self.routeRetirementGapSeconds)
                    ])
                }
            }
            let availableFrames = mixEnd - cursor
            guard availableFrames > 0 else { return }
            if !final,
               availableFrames < Int64(Self.mixBlockFrameCount + Self.mixLookaheadFrameCount) {
                return
            }
            let frameCount = Int(
                min(Int64(Self.mixBlockFrameCount), availableFrames)
            )
            guard frameCount > 0 else { return }

            let blocks = overlappingRoutes.keys.sorted().compactMap { routeID -> ClearSceneAudioRouteBlock? in
                guard let route = overlappingRoutes[routeID] else { return nil }
                return ClearSceneAudioRouteBlock(
                    routeID: routeID,
                    samples: blockSamples(
                        from: route,
                        startFrame: cursor,
                        frameCount: frameCount
                    )
                )
            }
            let fused = fusionEngine.process(blocks)
            guard fused.samples.count >= frameCount * Self.channelCount else {
                recordFailure(RecorderError.invalidSample("Enhanced microphone fusion 결과가 비어 있습니다."))
                return
            }
            enqueueMixedAudio(
                samples: Array(fused.samples.prefix(frameCount * Self.channelCount)),
                startFrame: cursor
            )
            guard failure == nil else { return }
            mixCursorFrame = cursor + Int64(frameCount)
            trimRouteBuffers(before: mixCursorFrame ?? cursor)
        }
    }

    private func blockSamples(
        from route: RouteBuffer,
        startFrame: Int64,
        frameCount: Int
    ) -> [Float] {
        var output = [Float](repeating: 0, count: frameCount * Self.channelCount)
        let overlapStart = max(startFrame, route.startFrame)
        let overlapEnd = min(startFrame + Int64(frameCount), route.endFrame)
        guard overlapEnd > overlapStart else { return output }

        let sourceOffset = Int(overlapStart - route.startFrame) * Self.channelCount
        let destinationOffset = Int(overlapStart - startFrame) * Self.channelCount
        let copyCount = Int(overlapEnd - overlapStart) * Self.channelCount
        output.replaceSubrange(
            destinationOffset..<(destinationOffset + copyCount),
            with: route.samples[sourceOffset..<(sourceOffset + copyCount)]
        )
        return output
    }

    private func trimRouteBuffers(before frame: Int64) {
        for routeID in routeBuffers.keys {
            guard var route = routeBuffers[routeID], !route.samples.isEmpty else { continue }
            let dropFrames = min(
                route.samples.count / Self.channelCount,
                max(0, Int(frame - route.startFrame))
            )
            if dropFrames > 0 {
                route.samples.removeFirst(dropFrames * Self.channelCount)
                route.startFrame += Int64(dropFrames)
            }
            routeBuffers[routeID] = route
        }
    }

    private func enqueueMixedAudio(samples: [Float], startFrame: Int64) {
        guard samples.count >= Self.channelCount else { return }
        var adjustedSamples = samples
        var adjustedStartFrame = startFrame

        if let lastEnd = lastScheduledAudioEndFrame {
            if adjustedStartFrame < lastEnd {
                let dropFrames = min(
                    adjustedSamples.count / Self.channelCount,
                    Int(lastEnd - adjustedStartFrame)
                )
                if dropFrames >= adjustedSamples.count / Self.channelCount { return }
                adjustedSamples = Array(adjustedSamples.dropFirst(dropFrames * Self.channelCount))
                adjustedStartFrame += Int64(dropFrames)
            }
        }
        guard !adjustedSamples.isEmpty else { return }

        let chunk = MixedAudioChunk(startFrame: adjustedStartFrame, samples: adjustedSamples)
        pendingAudio.append(chunk)
        pendingAudioFrames += chunk.frameCount
        lastScheduledAudioEndFrame = adjustedStartFrame + Int64(chunk.frameCount)
        guard pendingAudioFrames <= Self.maximumPendingAudioFrames else {
            recordFailure(RecorderError.boundedBufferOverflow("Enhanced microphone audio writer back pressure가 한도를 초과했습니다."))
            return
        }
        flushPendingAudio()
    }

    private func flushPendingVideo() {
        guard let videoInput else { return }
        while !pendingVideo.isEmpty {
            guard videoInput.isReadyForMoreMediaData else { return }
            let sample = pendingVideo[0]
            guard videoInput.append(sample) else {
                recordFailure(RecorderError.writer(
                    writer?.error?.localizedDescription ?? "Enhanced microphone video sample append에 실패했습니다."
                ))
                return
            }
            pendingVideo.removeFirst()
            writtenVideoCount += 1
            lastWrittenVideoPTS = numericSeconds(
                CMSampleBufferGetPresentationTimeStamp(sample)
            )
            lastWrittenVideoHostSeconds = Self.hostSeconds()
        }
    }

    private func flushPendingAudio() {
        guard let audioInput else { return }
        while !pendingAudio.isEmpty {
            guard audioInput.isReadyForMoreMediaData else { return }
            let chunk = pendingAudio[0]
            let sample: CMSampleBuffer
            do {
                sample = try makeAudioSample(chunk)
            } catch {
                recordFailure(error)
                return
            }
            guard audioInput.append(sample) else {
                recordFailure(RecorderError.writer(
                    writer?.error?.localizedDescription ?? "Enhanced microphone audio sample append에 실패했습니다."
                ))
                return
            }
            pendingAudio.removeFirst()
            pendingAudioFrames -= chunk.frameCount
            writtenAudioFrameCount += Int64(chunk.frameCount)
        }
    }

    private func makeAudioSample(_ chunk: MixedAudioChunk) throws -> CMSampleBuffer {
        if mixedAudioFormatDescription == nil {
            var streamDescription = AudioStreamBasicDescription(
                mSampleRate: Self.sampleRate,
                mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagIsFloat
                    | kAudioFormatFlagIsPacked
                    | kAudioFormatFlagsNativeEndian
                    | kAudioFormatFlagIsNonInterleaved,
                mBytesPerPacket: UInt32(MemoryLayout<Float>.size * Self.channelCount),
                mFramesPerPacket: 1,
                mBytesPerFrame: UInt32(MemoryLayout<Float>.size * Self.channelCount),
                mChannelsPerFrame: UInt32(Self.channelCount),
                mBitsPerChannel: UInt32(MemoryLayout<Float>.size * 8),
                mReserved: 0
            )
            streamDescription.mFormatFlags = kAudioFormatFlagsNativeFloatPacked
            var formatDescription: CMAudioFormatDescription?
            let status = CMAudioFormatDescriptionCreate(
                allocator: kCFAllocatorDefault,
                asbd: &streamDescription,
                layoutSize: 0,
                layout: nil,
                magicCookieSize: 0,
                magicCookie: nil,
                extensions: nil,
                formatDescriptionOut: &formatDescription
            )
            guard status == noErr, let formatDescription else {
                throw RecorderError.writer("Enhanced microphone output PCM format을 구성할 수 없습니다.")
            }
            mixedAudioFormatDescription = formatDescription
        }

        let data = chunk.samples.withUnsafeBytes { Data($0) }
        var blockBuffer: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: data.count,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: data.count,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard status == kCMBlockBufferNoErr, let blockBuffer else {
            throw RecorderError.writer("Enhanced microphone PCM block buffer를 구성할 수 없습니다.")
        }
        status = data.withUnsafeBytes { bytes in
            guard let source = bytes.baseAddress else { return kCMBlockBufferBadCustomBlockSourceErr }
            return CMBlockBufferReplaceDataBytes(
                with: source,
                blockBuffer: blockBuffer,
                offsetIntoDestination: 0,
                dataLength: data.count
            )
        }
        guard status == kCMBlockBufferNoErr else {
            throw RecorderError.writer("Enhanced microphone PCM block buffer에 데이터를 쓸 수 없습니다.")
        }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 48_000),
            presentationTimeStamp: CMTime(value: chunk.startFrame, timescale: 48_000),
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        var sampleSize = MemoryLayout<Float>.size * Self.channelCount
        status = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: mixedAudioFormatDescription,
            sampleCount: chunk.frameCount,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sample
        )
        guard status == noErr, let sample else {
            throw RecorderError.writer("Enhanced microphone output audio sample을 구성할 수 없습니다.")
        }
        return sample
    }

    private func retimedVideoSample(
        _ sampleBuffer: CMSampleBuffer,
        outputSeconds: Double
    ) -> CMSampleBuffer? {
        var timing = CMSampleTimingInfo()
        guard CMSampleBufferGetSampleTimingInfo(
            sampleBuffer,
            at: 0,
            timingInfoOut: &timing
        ) == noErr else {
            return nil
        }
        let preferredTimescale = max(
            600,
            Int(timing.presentationTimeStamp.timescale)
        )
        timing.presentationTimeStamp = CMTime(
            seconds: outputSeconds,
            preferredTimescale: Int32(preferredTimescale)
        )
        var retimed: CMSampleBuffer?
        let status = CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: sampleBuffer,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleBufferOut: &retimed
        )
        return status == noErr ? retimed : nil
    }

    private func applyPendingVideoPauseAlignment(for sourceSeconds: Double) {
        guard videoPauseNeedsAlignment else { return }
        if let anchor = videoPauseAnchorSourceSeconds {
            videoPauseOffsetSeconds += max(0, sourceSeconds - anchor)
        }
        videoPauseNeedsAlignment = false
        videoPauseAnchorSourceSeconds = nil
    }

    private func applyPendingAudioPauseAlignment(for sourceSeconds: Double) {
        guard audioPauseNeedsAlignment else { return }
        if let anchor = audioPauseAnchorSourceSeconds {
            audioPauseOffsetSeconds += max(0, sourceSeconds - anchor)
        }
        audioPauseNeedsAlignment = false
        audioPauseAnchorSourceSeconds = nil
    }

    private func outputSeconds(for sourceSeconds: Double) -> Double? {
        return sourceSeconds - epochSourceSeconds - videoPauseOffsetSeconds
    }

    private func exactAudioOutputFrame(sourceSeconds: Double) -> Double? {
        guard let audioOriginSourceSeconds, let audioOriginOutputSeconds else { return nil }
        return (
            audioOriginOutputSeconds
                + sourceSeconds
                - audioOriginSourceSeconds
                - audioPauseOffsetSeconds
        ) * Self.sampleRate
    }

    private func durationSeconds(of sampleBuffer: CMSampleBuffer) -> Double {
        let duration = CMSampleBufferGetDuration(sampleBuffer)
        let seconds = CMTimeGetSeconds(duration)
        return seconds.isFinite && seconds > 0 ? seconds : 0
    }

    private func numericSeconds(_ time: CMTime) -> Double? {
        let seconds = CMTimeGetSeconds(time)
        guard time.isNumeric, seconds.isFinite else { return nil }
        return seconds
    }

    /// Converts a video presentation timestamp into host-clock seconds.
    ///
    /// Falls back to the raw timestamp when no clock was supplied or the
    /// conversion is unavailable, so a session that already timestamps in the
    /// host clock keeps its previous behaviour. `CMSyncConvertTime` applies the
    /// source clock's rate as well as its offset, so a clock that runs at a
    /// different rate produces corrected *spacing*, not just a shifted origin.
    private func hostVideoSeconds(_ time: CMTime) -> Double? {
        guard time.isNumeric else { return nil }
        guard let videoClock else { return numericSeconds(time) }
        let converted = CMSyncConvertTime(
            time,
            from: videoClock,
            to: CMClockGetHostTimeClock()
        )
        guard converted.isNumeric else { return numericSeconds(time) }
        let seconds = CMTimeGetSeconds(converted)
        return seconds.isFinite ? seconds : numericSeconds(time)
    }

    /// Frame duration expressed on the host clock, for the same reason the
    /// presentation timestamps are converted.
    private func hostVideoDuration(of sampleBuffer: CMSampleBuffer) -> Double {
        let duration = CMSampleBufferGetDuration(sampleBuffer)
        guard duration.isNumeric, duration.seconds > 0, videoClock != nil else {
            return max(0, durationSeconds(of: sampleBuffer))
        }
        let presentationTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard let start = hostVideoSeconds(presentationTime),
              let end = hostVideoSeconds(presentationTime + duration),
              end > start else {
            return max(0, durationSeconds(of: sampleBuffer))
        }
        return end - start
    }

    /// Accumulates the per-frame arrival cadence described at the field
    /// declarations. Called from `appendVideo`, which already holds the lock.
    private func recordVideoCadence(sourceSeconds: Double) {
        let host = Self.hostSeconds()
        defer { previousAcceptedVideoHostSeconds = host }

        var hostStep: Double?
        if let previousHost = previousAcceptedVideoHostSeconds {
            let step = host - previousHost
            guard step >= 0 else { return }
            hostStep = step
            videoHostStepCount += 1
            videoHostStepTotalSeconds += step
            videoHostStepMinimumSeconds = min(videoHostStepMinimumSeconds ?? step, step)
            videoHostStepMaximumSeconds = max(videoHostStepMaximumSeconds ?? step, step)
        }
        var sourceStep: Double?
        if let previousSource = lastWrittenVideoSourceStepAnchor {
            let step = sourceSeconds - previousSource
            guard step >= 0 else { return }
            sourceStep = step
            videoSourceStepCount += 1
            videoSourceStepTotalSeconds += step
            videoSourceStepMinimumSeconds = min(videoSourceStepMinimumSeconds ?? step, step)
            videoSourceStepMaximumSeconds = max(videoSourceStepMaximumSeconds ?? step, step)
            // 20 ms is 50 fps, 15 ms is 66 fps: at a nominal 60 fps a healthy
            // step is 16.7 ms and sits between the two.
            if step > 0.020 { videoSourceStepSlowCount += 1 }
            if step < 0.015 { videoSourceStepFastCount += 1 }
        }
        lastWrittenVideoSourceStepAnchor = sourceSeconds
        if videoCadenceSamples.count < 10, let hostStep, let sourceStep {
            videoCadenceSamples.append(
                String(format: "%.4f/%.4f", hostStep, sourceStep)
            )
        }
    }

    /// Host-clock "now", sampled at the moment a sample is handed to the recorder.
    ///
    /// Sample PTS values come from the capture session and are only meaningful
    /// relative to the tap that produced them. Pairing each tap's first PTS with
    /// the host clock at hand-over separates a real capture delay from a
    /// timestamp-domain offset between the audio and video taps.
    private static func hostSeconds() -> Double {
        CMClockGetTime(CMClockGetHostTimeClock()).seconds
    }

    private nonisolated static func averageStep(total: Double, count: Int) -> Double? {
        count > 0 ? total / Double(count) : nil
    }

    private nonisolated static func milliseconds(_ seconds: Double?) -> String {
        guard let seconds else { return "none" }
        return String(format: "%.3f", seconds * 1000)
    }

    private func recordFailure(_ error: Error) {
        if failure == nil {
            failure = error
        }
    }

    private func recordVideoDrop(reason: String) {
        droppedVideoCount += 1
        if droppedVideoCount == 1 || droppedVideoCount.isMultiple(of: 30) {
            CameraDiagnostics.shared.record("enhanced_microphone_video_drop", fields: [
                "reason": reason, "count": String(droppedVideoCount)
            ])
        }
    }

    private func cleanup(_ writer: AVAssetWriter?) {
        writer?.cancelWriting()
        removeOutputFile()
    }

    private func removeOutputFile() {
        try? FileManager.default.removeItem(at: outputURL)
    }
}
