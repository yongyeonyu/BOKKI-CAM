@preconcurrency import AVFoundation
import CameraCore
import CoreMedia
import CoreVideo
import Foundation
import VideoModeRuntime

// RFC0191006: frame delivery owner; CameraCaptureService retains and configures it.
final class CameraVideoDataMultiplexer: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let diagnosticLabel: String
    init(diagnosticLabel: String = "capture") { self.diagnosticLabel = diagnosticLabel; super.init() }
    private let lock = NSLock()
    private var sink: AVCaptureVideoDataOutputSampleBufferDelegate?
    private var sinkGeneration: CaptureGeneration?
    private var sinkRevision: UInt64 = 0
    private var sinkEarliestHostTime: TimeInterval = 0
    private var recorder: TimeLapseRecordingCoordinator?
    private var horizonProcessor: HorizonLockFrameProcessor?
    private var horizonSink: HorizonLockMediaSink?
    private var recordingStopHostSeconds: Double?
    private var horizonTransformObserver: (@Sendable (HorizonLockTransform) -> Void)?
    private var liveGrader: LiveLUTFrameGrader?
    private var droppedFrames: [String: Int] = [:]
    private var lastDropReportUptime = 0.0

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
    private var latestVideoHostSeconds: Double?
    var latestVideoHostPTSSeconds: Double? { lock.withLock { latestVideoHostSeconds } }
    struct VideoFormat: @unchecked Sendable {
        let description: CMFormatDescription
        let width: Int
        let height: Int
    }
    private var videoFormat: VideoFormat?
    var latestVideoFormat: VideoFormat? { lock.withLock { videoFormat } }
    private var deliveryFrameCount = 0
    private var lagSamplesEmitted = 0

    func setVideoClock(_ clock: CMClock?) {
        lock.withLock { videoClock = clock; latestVideoHostSeconds = nil; videoFormat = nil }
    }

    func setHorizonLock(
        processor: HorizonLockFrameProcessor?,
        sink: HorizonLockMediaSink?,
        transformObserver: (@Sendable (HorizonLockTransform) -> Void)?
    ) {
        lock.withLock {
            if sink != nil { recordingStopHostSeconds = nil }
            horizonProcessor = processor
            horizonSink = sink
            horizonTransformObserver = transformObserver
        }
    }

    func setRecordingStopHostSeconds(_ seconds: Double) {
        guard seconds.isFinite else { return }
        lock.withLock { recordingStopHostSeconds = seconds }
    }

    /// SAVEHW1101: set before the take's sink and cleared with it, so every recorded frame is graded once.
    func setLiveGrader(_ grader: LiveLUTFrameGrader?) {
        lock.withLock { liveGrader = grader }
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
        horizonProcessor = nil
        horizonSink = nil
        recordingStopHostSeconds = nil
        horizonTransformObserver = nil
        liveGrader = nil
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
        let horizonProcessor = self.horizonProcessor
        let horizonSink = self.horizonSink
        let horizonTransformObserver = self.horizonTransformObserver
        let liveGrader = self.liveGrader
        lock.unlock()
        // IP11V1013A: a scalar clock observation lets the direct writer drain
        // the capture frames preceding stop without retaining another buffer.
        let capturedPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let capturedHost = clock.map {
            CMSyncConvertTime(capturedPTS, from: $0, to: CMClockGetHostTimeClock()).seconds
        } ?? capturedPTS.seconds
        if capturedHost.isFinite { lock.withLock { latestVideoHostSeconds = capturedHost } }
        // OISAU1014A: retain only format metadata, never a second frame buffer.
        if let format = CMSampleBufferGetFormatDescription(sampleBuffer),
           let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) {
            let width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels)
            lock.withLock {
                if videoFormat?.width != width || videoFormat?.height != height
                    || (videoFormat.map({ !CFEqual($0.description, format) }) ?? true) {
                    videoFormat = VideoFormat(description: format, width: width, height: height)
                }
            }
        }
        let callbackStart = CameraPerformanceProbe.enabled ? ProcessInfo.processInfo.systemUptime : nil
        if callbackStart != nil { LiteSignposts.frameCallbackBegin() }
        defer {
            if let callbackStart {
                LiteSignposts.frameCallbackEnd()
                CameraPerformanceProbe.shared.recordLatency(.callbackWork,
                    milliseconds: (ProcessInfo.processInfo.systemUptime - callbackStart) * 1_000)
            }
        }
        if CameraPerformanceProbe.enabled { CameraPerformanceProbe.shared.frame(sampleBuffer, captureClock: clock) }
        sampleDeliveryLag(of: sampleBuffer)
        let deliveredSampleBuffer: CMSampleBuffer
        if let horizonProcessor {
            // HZORIG1031: the untouched sensor frame for the companion original, before leveling.
            (horizonSink as? HorizonCompanionMediaSink)?.appendRawVideo(sampleBuffer)
            guard let frame = horizonProcessor.process(sampleBuffer) else { return }
            deliveredSampleBuffer = frame.sampleBuffer
            // HZPREV1031: like Photo, the viewfinder shows the whole sensor frame (levelled and cropped by the
            // view); only the recording gets the processed raster.
            deliverPreview(sink, revision: sinkRevision, earliest: earliest, clock: clock,
                output: output, sample: sampleBuffer, connection: connection)
            horizonTransformObserver?(frame.transform)
            horizonSink?.appendVideo(deliveredSampleBuffer)
            recorder?.append(deliveredSampleBuffer)
        } else {
            deliveredSampleBuffer = sampleBuffer
            deliverPreview(sink, revision: sinkRevision, earliest: earliest, clock: clock,
                output: output, sample: deliveredSampleBuffer, connection: connection)
            // IP11V1013A: an untransformed direct writer shares this sensor tap.
            // SAVEHW1101: only the writer's copy carries the look; the viewfinder applies its own.
            if let horizonSink {
                let recordingFrame = liveGrader?.grade(deliveredSampleBuffer) ?? deliveredSampleBuffer
                // Serialize admission with Stop. A callback can snapshot the
                // sink before Stop and finish grading afterward; its timestamp
                // must still be checked against the final boundary.
                lock.withLock {
                    guard self.horizonSink === horizonSink,
                          recordingStopHostSeconds.map({ capturedHost < $0 }) ?? true else { return }
                    horizonSink.appendVideo(recordingFrame)
                }
            }
            recorder?.append(deliveredSampleBuffer)
        }
    }

    /// COREHW1101: frames AVFoundation dropped before this delegate saw them, by its own reason. The
    /// recording's PTS gaps show that a frame is missing; only this says whether we were late
    /// (`FrameWasLate`), held too many buffers (`OutOfBuffer`) or the system stalled (`Discontinuity`).
    func captureOutput(
        _ output: AVCaptureOutput,
        didDrop sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        let attachment = CMGetAttachment(sampleBuffer, key: kCMSampleBufferAttachmentKey_DroppedFrameReason,
                                         attachmentModeOut: nil)
        let reason = attachment as? String ?? "unknown"
        let now = ProcessInfo.processInfo.systemUptime
        let report = lock.withLock { () -> (counts: [String: Int], recording: Bool)? in
            droppedFrames[reason, default: 0] += 1
            guard now - lastDropReportUptime >= 1 else { return nil }
            lastDropReportUptime = now
            return (droppedFrames, horizonSink != nil)
        }
        guard let report else { return }
        CameraDiagnostics.shared.record("video_frames_dropped", fields: [
            "path": diagnosticLabel,
            "recording": String(report.recording),
            "total_by_reason": report.counts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
        ])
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
        let recording = recorder != nil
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
