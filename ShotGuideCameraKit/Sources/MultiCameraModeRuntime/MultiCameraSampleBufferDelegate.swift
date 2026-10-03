@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import MultiCameraModes
import MultiCameraRuntime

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

    public init() {}

    public func reset() {
        lock.lock()
        intervalDelivered = 0
        intervalDropped = 0
        totalDelivered = 0
        totalDropped = 0
        intervalDroppedReasons.removeAll(keepingCapacity: true)
        totalDroppedReasons.removeAll(keepingCapacity: true)
        lock.unlock()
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
    private let frameTelemetry: MultiCameraFrameTelemetry?
    private let previewFrameSink: (any MultiCameraPreviewFrameSink)?
    private let horizonFrameProcessor: MultiCameraHorizonFrameProcessor?
    private let horizonFrameSink: MultiCameraHorizonFrameSink?
    private let horizonFrameStatusHandler: MultiCameraHorizonFrameStatusHandler?
    private let horizonAudioSampleHandler: MultiCameraHorizonAudioSampleHandler?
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
        self.frameTelemetry = frameTelemetry
        self.previewFrameSink = previewFrameSink
        self.horizonFrameProcessor = horizonFrameProcessor
        self.horizonFrameSink = horizonFrameSink
        self.horizonFrameStatusHandler = horizonFrameStatusHandler
        self.horizonAudioSampleHandler = horizonAudioSampleHandler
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
            // The original stream is committed first and stays independent of
            // Horizon processing failures or delayed render work.
            recorder?.appendVideo(sampleBuffer, side: side)
            // PIPBG1003A realtime rendering only enqueues this retained sample on its
            // own bounded queue; it never renders or waits on the camera queue.
            realtimeVideoSampleHandler?(sampleBuffer, side)
            frameTelemetry?.recordDelivered(side: side)
            guard let horizonFrameProcessor else {
                previewFrameSink?.captureOutput(output, didOutput: sampleBuffer, from: connection)
                return
            }
            switch horizonFrameProcessor(sampleBuffer, side, horizonGeneration) {
            case let .corrected(correctedBuffer):
                horizonFrameSink?(correctedBuffer, side, horizonGeneration)
                previewFrameSink?.captureOutput(output, didOutput: correctedBuffer, from: connection)
                horizonFrameStatusHandler?(side, horizonGeneration, true, nil)
            case let .pending(reason):
                previewFrameSink?.captureOutput(output, didOutput: sampleBuffer, from: connection)
                horizonFrameStatusHandler?(side, horizonGeneration, false, reason)
            case let .failed(reason):
                // Keep the viewfinder live with the original, while exposing
                // that the corrected stream failed instead of calling it level.
                previewFrameSink?.captureOutput(output, didOutput: sampleBuffer, from: connection)
                horizonFrameStatusHandler?(side, horizonGeneration, false, reason)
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
            if appendResult == .accepted {
                realtimeAudioSampleHandler?(sampleBuffer, audioRouteID)
            }
            horizonAudioSampleHandler?(sampleBuffer, audioRouteID)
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
