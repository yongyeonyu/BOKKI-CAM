@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import MultiCameraModes
import MultiCameraRuntime

/// MULTILUT1103 (user: the cameras' files stay original): what the live composite receives for a frame.
public typealias MultiCameraCompositeFrameTransform = @Sendable (
    CMSampleBuffer,
    DualCaptureCameraSide
) -> CMSampleBuffer
public typealias MultiCameraRealtimeVideoSampleHandler = @Sendable (
    CMSampleBuffer,
    DualCaptureCameraSide
) -> Void

public typealias MultiCameraRealtimeAudioSampleHandler = @Sendable (
    CMSampleBuffer,
    String
) -> Void

public final class MultiCameraFrameTelemetry: @unchecked Sendable {
    public struct Totals: Sendable {
        public let delivered: Int
        public let dropped: Int
        public let droppedReasons: [String: Int]

        public var droppedFrameRate: Double {
            let total = delivered + dropped
            return total > 0 ? Double(dropped) / Double(total) : 0
        }
    }

    private let lock = NSLock()
    private var intervalDelivered = 0
    private var intervalDropped = 0
    private var totalDelivered = 0
    private var totalDropped = 0
    private var intervalDroppedReasons: [String: Int] = [:]
    private var totalDroppedReasons: [String: Int] = [:]
    // MCPREV1006: measure camera-queue occupancy separately from media PTS.
    private struct CallbackCadence {
        var count = 0
        var firstArrival: TimeInterval?
        var lastArrival: TimeInterval?
        var lastPTS: Double?
        var maximumArrivalGap = 0.0
        var maximumPTSGap = 0.0
        var maximumDuration = 0.0
        var totalDuration = 0.0
        var arrivalStalls = 0
        var lastDiagnostic = 0.0
    }
    private var callbackCadence: [DualCaptureCameraSide: CallbackCadence] = [:]

    public init() {}

    public func reset() {
        lock.lock()
        intervalDelivered = 0
        intervalDropped = 0
        totalDelivered = 0
        totalDropped = 0
        intervalDroppedReasons.removeAll(keepingCapacity: true)
        totalDroppedReasons.removeAll(keepingCapacity: true)
        callbackCadence.removeAll(keepingCapacity: true)
        lock.unlock()
    }

    public func recordVideoCallback(
        side: DualCaptureCameraSide, pts: Double, began: TimeInterval, ended: TimeInterval
    ) -> [String: String]? {
        lock.lock()
        defer { lock.unlock() }
        var cadence = callbackCadence[side] ?? CallbackCadence()
        if let last = cadence.lastArrival {
            let gap = max(0, began - last)
            cadence.maximumArrivalGap = max(cadence.maximumArrivalGap, gap)
            if gap > 0.1 { cadence.arrivalStalls += 1 }
        }
        if pts.isFinite, let last = cadence.lastPTS, pts > last {
            cadence.maximumPTSGap = max(cadence.maximumPTSGap, pts - last)
        }
        cadence.firstArrival = cadence.firstArrival ?? began
        cadence.lastArrival = began
        if pts.isFinite { cadence.lastPTS = pts }
        let duration = max(0, ended - began)
        cadence.maximumDuration = max(cadence.maximumDuration, duration)
        cadence.totalDuration += duration
        cadence.count += 1
        let shouldLog = ended - cadence.lastDiagnostic >= 1
        if shouldLog { cadence.lastDiagnostic = ended }
        callbackCadence[side] = cadence
        return shouldLog ? Self.fields(cadence, side: side) : nil
    }

    public func callbackCadenceReadback() -> [String: String] {
        lock.lock()
        defer { lock.unlock() }
        return callbackCadence.reduce(into: [:]) { result, entry in
            for (key, value) in Self.fields(entry.value, side: entry.key) {
                result[entry.key.rawValue + "_" + key] = value
            }
        }
    }

    private static func fields(_ cadence: CallbackCadence, side: DualCaptureCameraSide) -> [String: String] {
        let span = (cadence.lastArrival ?? 0) - (cadence.firstArrival ?? 0)
        return [
            "side": side.rawValue,
            "callbacks": String(cadence.count),
            "arrival_fps": span > 0 ? String(Double(max(0, cadence.count - 1)) / span) : "pending",
            "arrival_gap_max_ms": String(cadence.maximumArrivalGap * 1_000),
            "arrival_stalls_over_100ms": String(cadence.arrivalStalls),
            "pts_gap_max_ms": String(cadence.maximumPTSGap * 1_000),
            "callback_max_ms": String(cadence.maximumDuration * 1_000),
            "callback_mean_ms": String(cadence.totalDuration * 1_000 / Double(max(1, cadence.count)))
        ]
    }

    public func recordDelivered(side: DualCaptureCameraSide) {
        lock.lock()
        intervalDelivered += 1
        totalDelivered += 1
        lock.unlock()
    }

    public func recordDropped(side: DualCaptureCameraSide, reason: String) {
        lock.lock()
        intervalDropped += 1
        totalDropped += 1
        let key = "\(side.rawValue)_\(reason)"
        intervalDroppedReasons[key, default: 0] += 1
        totalDroppedReasons[key, default: 0] += 1
        lock.unlock()
    }

    public func intervalDroppedFrameRateAndReset() -> Double {
        lock.lock()
        defer { lock.unlock() }
        let total = intervalDelivered + intervalDropped
        let rate = total > 0 ? Double(intervalDropped) / Double(total) : 0
        intervalDelivered = 0
        intervalDropped = 0
        intervalDroppedReasons.removeAll(keepingCapacity: true)
        return rate
    }

    public func totals() -> Totals {
        lock.lock()
        defer { lock.unlock() }
        return Totals(
            delivered: totalDelivered,
            dropped: totalDropped,
            droppedReasons: totalDroppedReasons
        )
    }
}

public final class MultiCameraSampleBufferDelegate: NSObject,
    AVCaptureVideoDataOutputSampleBufferDelegate,
    AVCaptureAudioDataOutputSampleBufferDelegate,
    @unchecked Sendable {
    private let side: DualCaptureCameraSide?
    private let audioRouteID: String?
    private let recorder: DualCaptureRecordingCoordinator?
    private let videoProcessingQueue: MultiCameraRecordingFrameQueue?
    private let frameTelemetry: MultiCameraFrameTelemetry?
    private let previewFrameSink: (any MultiCameraPreviewFrameSink)?
    private let horizonFrameProcessor: MultiCameraHorizonFrameProcessor?
    private let horizonFrameSink: MultiCameraHorizonFrameSink?
    private let horizonFrameStatusHandler: MultiCameraHorizonFrameStatusHandler?
    private let horizonAudioSampleHandler: MultiCameraHorizonAudioSampleHandler?
    private let compositeFrameTransform: MultiCameraCompositeFrameTransform?
    private let realtimeVideoSampleHandler: MultiCameraRealtimeVideoSampleHandler?
    private let realtimeAudioSampleHandler: MultiCameraRealtimeAudioSampleHandler?
    private let horizonGeneration: UInt64
    private let waveformSampleHandler: MultiCameraWaveformSampleHandler?
    private let waveformRouteID: String?
    private let waveformLabel: String?
    private let waveformIsShared: Bool
    private let waveformGeneration: UInt64
    private let recordDiagnostic: @Sendable (String, [String: String]) -> Void
    private var didRecordWaveformWriterBridge = false
    private let callbackLock = NSLock()
    private var acceptingVideoCallbacks = true

    public init(
        side: DualCaptureCameraSide?,
        audioRouteID: String? = nil,
        recorder: DualCaptureRecordingCoordinator? = nil,
        frameTelemetry: MultiCameraFrameTelemetry? = nil,
        previewFrameSink: (any MultiCameraPreviewFrameSink)? = nil,
        horizonFrameProcessor: MultiCameraHorizonFrameProcessor? = nil,
        horizonFrameSink: MultiCameraHorizonFrameSink? = nil,
        horizonFrameStatusHandler: MultiCameraHorizonFrameStatusHandler? = nil,
        horizonAudioSampleHandler: MultiCameraHorizonAudioSampleHandler? = nil,
        compositeFrameTransform: MultiCameraCompositeFrameTransform? = nil,
        realtimeVideoSampleHandler: MultiCameraRealtimeVideoSampleHandler? = nil,
        realtimeAudioSampleHandler: MultiCameraRealtimeAudioSampleHandler? = nil,
        horizonGeneration: UInt64 = 0,
        waveformSampleHandler: MultiCameraWaveformSampleHandler? = nil,
        waveformRouteID: String? = nil,
        waveformLabel: String? = nil,
        waveformIsShared: Bool = false,
        waveformGeneration: UInt64 = 0,
        recordDiagnostic: @escaping @Sendable (String, [String: String]) -> Void = { _, _ in }
    ) {
        self.side = side
        self.audioRouteID = audioRouteID
        self.recorder = recorder
        videoProcessingQueue = side.flatMap { side in
            recorder == nil ? nil : MultiCameraRecordingFrameQueue(
                label: "com.taption.shotguide.multicam.recording.\(side.rawValue)"
            )
        }
        self.frameTelemetry = frameTelemetry
        self.previewFrameSink = previewFrameSink
        self.horizonFrameProcessor = horizonFrameProcessor
        self.horizonFrameSink = horizonFrameSink
        self.horizonFrameStatusHandler = horizonFrameStatusHandler
        self.horizonAudioSampleHandler = horizonAudioSampleHandler
        self.compositeFrameTransform = compositeFrameTransform
        self.realtimeVideoSampleHandler = realtimeVideoSampleHandler
        self.realtimeAudioSampleHandler = realtimeAudioSampleHandler
        self.horizonGeneration = horizonGeneration
        self.waveformSampleHandler = waveformSampleHandler
        self.waveformRouteID = waveformRouteID
        self.waveformLabel = waveformLabel
        self.waveformIsShared = waveformIsShared
        self.waveformGeneration = waveformGeneration
        self.recordDiagnostic = recordDiagnostic
    }

    public func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        if let side {
            guard isAcceptingVideoCallbacks else { return }
            let callbackBegan = ProcessInfo.processInfo.systemUptime
            defer {
                if let fields = frameTelemetry?.recordVideoCallback(
                    side: side,
                    pts: CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds,
                    began: callbackBegan, ended: ProcessInfo.processInfo.systemUptime
                ) {
                    recordDiagnostic("multicam_recording_preview_cadence", fields)
                }
            }
            if let videoProcessingQueue {
                // MCPREV1006: the copied pixels belong to this app, so neither
                // writer startup nor PiP/Horizon holds AVFoundation's pool.
                let previewsImmediately = horizonFrameProcessor == nil
                videoProcessingQueue.submit(sampleBuffer, preview: previewsImmediately ? { [self] frame in
                    previewFrameSink?.captureOutput(output, didOutput: frame, from: connection)
                } : nil) { [self] frame in
                    processVideo(frame, output: output, connection: connection,
                                 side: side, alreadyPreviewed: previewsImmediately)
                }
            } else {
                processVideo(sampleBuffer, output: output, connection: connection,
                             side: side, alreadyPreviewed: false)
            }
        } else if let audioRouteID {
            if let waveformSampleHandler,
               let waveformRouteID,
               let waveformLabel {
                waveformSampleHandler(
                    sampleBuffer,
                    waveformRouteID,
                    waveformLabel,
                    waveformIsShared,
                    waveformGeneration
                )
            }
            let appendResult = recorder?.appendAudio(sampleBuffer, routeID: audioRouteID)
            // RTPIPH1006: startup PCM is admitted to the raw take even while
            // its writers are preparing. The live derivative needs it too.
            if appendResult == .accepted || appendResult == .queued {
                realtimeAudioSampleHandler?(sampleBuffer, audioRouteID)
            }
            if recorder == nil || appendResult != .ignored {
                horizonAudioSampleHandler?(sampleBuffer, audioRouteID)
            }
            if !didRecordWaveformWriterBridge,
               waveformSampleHandler != nil,
               appendResult == .accepted {
                let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                if timestamp.isNumeric {
                    didRecordWaveformWriterBridge = true
                    recordDiagnostic("audio_waveform_writer_same_sample", [
                        "role": Self.waveformDiagnosticRole(
                            routeID: waveformRouteID,
                            isShared: waveformIsShared
                        ),
                        "pts_seconds": String(format: "%.6f", timestamp.seconds),
                        "writer_disposition": appendResult?.rawValue ?? "unknown"
                    ])
                }
            }
        }
    }

    private func processVideo(_ sample: CMSampleBuffer, output: AVCaptureOutput,
                              connection: AVCaptureConnection, side: DualCaptureCameraSide,
                              alreadyPreviewed: Bool) {
        // Preserve one source admission for originals and derivatives, even
        // when stop is requested while the full-quality worker is draining.
        if let recorder, !recorder.appendVideo(sample, side: side) {
            if !alreadyPreviewed { previewFrameSink?.captureOutput(output, didOutput: sample, from: connection) }
            return
        }
        if let realtimeVideoSampleHandler {
            realtimeVideoSampleHandler(compositeFrameTransform?(sample, side) ?? sample, side)
        }
        frameTelemetry?.recordDelivered(side: side)
        guard let horizonFrameProcessor else {
            if !alreadyPreviewed { previewFrameSink?.captureOutput(output, didOutput: sample, from: connection) }
            return
        }
        switch horizonFrameProcessor(sample, side, horizonGeneration) {
        case let .corrected(corrected):
            horizonFrameSink?(corrected, side, horizonGeneration)
            // HZPREV1031: the viewfinder shows the whole sensor frame, levelled and cropped by the view;
            // only the recording receives the corrected raster.
            previewFrameSink?.captureOutput(output, didOutput: sample, from: connection)
            horizonFrameStatusHandler?(side, horizonGeneration, true, nil)
        case let .pending(reason), let .failed(reason):
            previewFrameSink?.captureOutput(output, didOutput: sample, from: connection)
            horizonFrameStatusHandler?(side, horizonGeneration, false, reason)
        }
    }

    public func drainVideoProcessing() async { await videoProcessingQueue?.drain() }

    public func videoProcessingReadback() -> [String: String] {
        videoProcessingQueue?.readback() ?? [:]
    }

    public func captureOutput(
        _ output: AVCaptureOutput,
        didDrop sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let side else { return }
        guard isAcceptingVideoCallbacks else { return }
        frameTelemetry?.recordDropped(side: side, reason: Self.droppedFrameReason(sampleBuffer))
    }

    /// Called before detaching this delegate. The capture queues are drained
    /// by the owner afterward, so no late callback can append to a later take.
    public func stopAcceptingVideoCallbacks() {
        callbackLock.lock()
        acceptingVideoCallbacks = false
        callbackLock.unlock()
    }

    private var isAcceptingVideoCallbacks: Bool {
        callbackLock.lock()
        defer { callbackLock.unlock() }
        return acceptingVideoCallbacks
    }

    private static func waveformDiagnosticRole(routeID: String?, isShared: Bool) -> String {
        let route = routeID?.lowercased() ?? ""
        if route.contains("front") { return "front" }
        if route.contains("back") { return "back" }
        if route.contains("unused") { return "unused" }
        return isShared ? "shared" : "microphone"
    }

    private static func droppedFrameReason(_ sampleBuffer: CMSampleBuffer) -> String {
        guard let reason = CMGetAttachment(
            sampleBuffer,
            key: kCMSampleBufferAttachmentKey_DroppedFrameReason,
            attachmentModeOut: nil
        ) as? String else { return "unknown" }
        if reason == kCMSampleBufferDroppedFrameReason_FrameWasLate as String {
            return "frame_was_late"
        }
        if reason == kCMSampleBufferDroppedFrameReason_OutOfBuffers as String {
            return "out_of_buffers"
        }
        if reason == kCMSampleBufferDroppedFrameReason_Discontinuity as String {
            return "discontinuity"
        }
        return "other"
    }
}
