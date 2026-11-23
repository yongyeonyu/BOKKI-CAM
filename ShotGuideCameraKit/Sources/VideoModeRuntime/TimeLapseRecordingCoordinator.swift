@preconcurrency import AVFoundation
import CameraHardwareKit
import CoreGraphics
import CoreMedia
import CoreVideo
import Darwin
import Foundation
import VideoToolbox
import VideoModes

public enum TimeLapseRecordingError: Error, Equatable, LocalizedError, Sendable {
    case notRecording
    case noFrames
    case captureFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notRecording:
            "No recording is in progress."
        case .noFrames:
            "There are no valid frames to record for the time-lapse."
        case .captureFailed(let message):
            message
        }
    }
}

public struct TimeLapseRecordingSummary: Sendable {
    public let outputURL: URL
    public let metadata: [String: String]
}

public final class TimeLapseRecordingCoordinator: @unchecked Sendable {
    private struct Candidate {
        let sampleBuffer: CMSampleBuffer
        let sourceSeconds: Double
    }

    private enum AppendResult {
        case written
        case unavailable
        case discarded
        case failed
    }

    private struct FinishState {
        let failure: TimeLapseRecordingError?
        let writer: AVAssetWriter?
        let input: AVAssetWriterInput?
        let writtenFrameCount: Int
        let receivedFrameCount: Int
        let cadenceDropCount: Int
        let invalidFrameCount: Int
        let formatDropCount: Int
        let retimedDropCount: Int
        let backPressureDropCount: Int
        let firstSourceSeconds: Double?
        let lastSourceSeconds: Double?
        let selectedIntervalSeconds: Double
        /// RELFIX1123
        let failureReported: Bool
    }

    private let lock = NSLock()
    private let outputURL: URL
    private let playbackFrameRate: Double
    private let captureIntervalSeconds: Double
    private let videoCodec: AVVideoCodecType
    private let hdrEnabled: Bool
    private let rotationAngle: CGFloat
    private let metadata: [AVMetadataItem]
    private let frameAcceptancePolicy: TimeLapseFrameAcceptancePolicy
    private var writer: AVAssetWriter?
    private var writerInput: AVAssetWriterInput?
    private var sourceFormatDescription: CMFormatDescription?
    private var pixelBufferPool: CVPixelBufferPool?
    private var pendingCandidate: Candidate?
    private var firstSourceSeconds: Double?
    private var lastSourceSeconds: Double?
    private var lastSelectedElapsedSeconds: Double?
    private var selectedIntervalSeconds = 0.5
    private var receivedFrameCount = 0
    private var cadenceDropCount = 0
    private var invalidFrameCount = 0
    private var formatDropCount = 0
    private var retimedDropCount = 0
    private var backPressureDropCount = 0
    private var writtenFrameCount = 0
    private var writerFailure: TimeLapseRecordingError?
    private var didFinish = false
    /// PAIDQA1120: called once, off the lock, when the writer stops accepting frames mid-take.
    private var failureHandler: (@Sendable (Error) -> Void)?
    /// RELFIX1123: the failure reached the handler, whose owner stopped the take there.
    private var failureReported = false
    /// TLHANG1111: step records for the iPhone 18 interval-shot hang. Set once before the first frame.
    public var trace: (@Sendable (String, [String: String]) -> Void)?

    public init(
        outputURL: URL,
        playbackFrameRate: Double,
        captureIntervalSeconds: Double,
        videoCodec: AVVideoCodecType,
        hdrEnabled: Bool,
        rotationAngle: CGFloat,
        metadata: [AVMetadataItem]
    ) {
        self.outputURL = outputURL
        self.playbackFrameRate = max(1, playbackFrameRate)
        self.captureIntervalSeconds = TimeLapseCadence.resolveCaptureInterval(captureIntervalSeconds)
        selectedIntervalSeconds = self.captureIntervalSeconds
        self.videoCodec = videoCodec
        self.hdrEnabled = hdrEnabled
        self.rotationAngle = rotationAngle
        self.metadata = metadata
        frameAcceptancePolicy = TimeLapseFrameAcceptancePolicy(
            cadence: TimeLapseCadence(
                captureInterval: self.captureIntervalSeconds,
                playbackFrameRate: self.playbackFrameRate
            )
        )
    }

    /// PAIDQA1120: a failed writer used to drop every later frame while the take kept "recording"
    /// until Stop. The handler lets the owner stop and save what was written.
    public func setFailureHandler(_ handler: (@Sendable (Error) -> Void)?) {
        lock.lock()
        failureHandler = handler
        lock.unlock()
    }

    /// RELFIX1123: the mid-take failure already reported to the handler, or nil (for an owner whose observer
    /// was installed after the report).
    public var reportedFailureDescription: String? {
        lock.lock()
        defer { lock.unlock() }
        return failureReported ? writerFailure?.localizedDescription : nil
    }

    /// RELFIX1123: in `TimeLapseRecordingSummary.metadata` when the take ended at a writer failure that was
    /// reported while recording. The movie is then the failed writer's fragmented file (`fragmentInterval`),
    /// readable up to its last complete fragment; the owner checks it before using it as the take.
    public static let endedEarlyMetadataKey = "writer_failed_mid_take"

    public func append(_ sampleBuffer: CMSampleBuffer) {
        lock.lock()
        var reportFailure: (() -> Void)?
        defer {
            if let failure = writerFailure, !didFinish, let handler = failureHandler {
                failureHandler = nil
                failureReported = true
                reportFailure = { handler(failure) }
            }
            lock.unlock()
            reportFailure?()
        }
        guard !didFinish, writerFailure == nil else { return }

        receivedFrameCount += 1
        guard let format = CMSampleBufferGetFormatDescription(sampleBuffer) else {
            invalidFrameCount += 1
            return
        }
        guard formatMatchesSource(format),
              let timestamp = timestampSeconds(from: sampleBuffer) else {
            formatDropCount += 1
            return
        }
        if firstSourceSeconds == nil {
            firstSourceSeconds = timestamp
            sourceFormatDescription = format
            createPixelBufferPool(for: sampleBuffer)
        }
        lastSourceSeconds = timestamp
        let elapsed = max(0, timestamp - (firstSourceSeconds ?? timestamp))
        let decision = frameAcceptancePolicy.evaluate(
            frame: TimeLapseFrameTimestamp(seconds: elapsed),
            lastAcceptedFrame: lastSelectedElapsedSeconds.map {
                TimeLapseFrameTimestamp(seconds: $0)
            }
        )
        guard decision == .accepted else {
            cadenceDropCount += 1
            return
        }
        lastSelectedElapsedSeconds = elapsed

        let selectedSample = pooledSampleBuffer(from: sampleBuffer, format: format) ?? sampleBuffer
        let candidate = Candidate(sampleBuffer: selectedSample, sourceSeconds: timestamp)
        if writer == nil {
            do {
                try startWriter(format: format)
            } catch {
                writerFailure = captureError(for: error)
                return
            }
        }
        flushPendingCandidate()
        guard writerFailure == nil else { return }
        switch appendCandidate(candidate) {
        case .written, .discarded:
            break
        case .unavailable:
            pendingCandidate = candidate
            backPressureDropCount += 1
        case .failed:
            pendingCandidate = nil
        }
    }

    public func finish() async throws -> TimeLapseRecordingSummary {
        let finishStartedAt = ProcessInfo.processInfo.systemUptime
        trace?("timelapse_coordinator_finish_entered", [:])
        let state = try beginFinish()
        trace?("timelapse_coordinator_finish_state", [
            "written_frames": String(state.writtenFrameCount),
            "received_frames": String(state.receivedFrameCount),
            "cadence_dropped_frames": String(state.cadenceDropCount),
            "format_dropped_frames": String(state.formatDropCount),
            "back_pressure_drops": String(state.backPressureDropCount),
            "has_writer": String(state.writer != nil),
            "writer_status": state.writer.map { String($0.status.rawValue) } ?? "none",
            "failure": state.failure?.localizedDescription ?? "none"
        ])

        if let failure = state.failure {
            // RELFIX1123: the take was stopped at this failure ("The part already recorded is saved."). A failed
            // writer keeps its fragments under its own name; they are the take, handed on now instead of only
            // to the next launch's adoption. A writer that never wrote a frame stays a failed take.
            if state.failureReported, state.writtenFrameCount > 0, let writer = state.writer, writer.status == .failed {
                var metadata = summaryMetadata(state, finishStartedAt: finishStartedAt)
                metadata[Self.endedEarlyMetadataKey] = failure.localizedDescription
                trace?("timelapse_failed_writer_partial_kept", [
                    "written_frames": String(state.writtenFrameCount), "reason": failure.localizedDescription])
                return TimeLapseRecordingSummary(outputURL: outputURL, metadata: metadata)
            }
            RecordingWriterFinishOwner.cancelPreservingOutput(state.writer)
            throw failure
        }
        guard let writer = state.writer,
              let input = state.input,
              state.writtenFrameCount > 0 else {
            state.writer?.cancelWriting()
            removeOutputFile()
            throw TimeLapseRecordingError.noFrames
        }

        input.markAsFinished()
        trace?("timelapse_writer_finish_requested", ["writer_status": String(writer.status.rawValue)])
        let finishCompleted = await RecordingWriterFinishOwner(writers: [writer]).finish()
        trace?("timelapse_writer_finish_returned", [
            "completed": String(finishCompleted), "writer_status": String(writer.status.rawValue),
            "writer_error": writer.error?.localizedDescription ?? "none"
        ])
        guard finishCompleted || writer.status == .completed else {
            throw TimeLapseRecordingError.captureFailed("Time-lapse writer finish callback exceeded 30 seconds; recovery media retained.")
        }
        guard writer.status == .completed else {
            let error = TimeLapseRecordingError.captureFailed(
                writer.error?.localizedDescription ?? "The time-lapse writer did not complete."
            )
            RecordingWriterFinishOwner.cancelPreservingOutput(writer)
            throw error
        }

        return TimeLapseRecordingSummary(outputURL: outputURL,
                                         metadata: summaryMetadata(state, finishStartedAt: finishStartedAt))
    }

    private func summaryMetadata(_ state: FinishState, finishStartedAt: TimeInterval) -> [String: String] {
        let sourceDuration = max(0, (state.lastSourceSeconds ?? 0) - (state.firstSourceSeconds ?? 0))
        let outputDuration = Double(state.writtenFrameCount) / playbackFrameRate
        return [
            "capture_duration_seconds": String(sourceDuration),
            "selected_interval_seconds": String(state.selectedIntervalSeconds),
            "playback_frame_rate": String(playbackFrameRate),
            "received_frames": String(state.receivedFrameCount),
            "accepted_frames": String(state.writtenFrameCount),
            "cadence_dropped_frames": String(state.cadenceDropCount),
            "invalid_frames": String(state.invalidFrameCount),
            "format_dropped_frames": String(state.formatDropCount),
            "retimed_dropped_frames": String(state.retimedDropCount),
            "back_pressure_drops": String(state.backPressureDropCount),
            "output_duration_seconds": String(outputDuration),
            "writer_finish_milliseconds": String(
                (ProcessInfo.processInfo.systemUptime - finishStartedAt) * 1_000
            )
        ]
    }

    private func beginFinish() throws -> FinishState {
        lock.lock()
        guard !didFinish else {
            lock.unlock()
            throw TimeLapseRecordingError.notRecording
        }
        didFinish = true
        flushPendingCandidate()
        let failure = writerFailure
        let writer = self.writer
        let input = writerInput
        let writtenFrameCount = self.writtenFrameCount
        let receivedFrameCount = self.receivedFrameCount
        let cadenceDropCount = self.cadenceDropCount
        let invalidFrameCount = self.invalidFrameCount
        let formatDropCount = self.formatDropCount
        let retimedDropCount = self.retimedDropCount
        let backPressureDropCount = self.backPressureDropCount
        let firstSourceSeconds = self.firstSourceSeconds
        let lastSourceSeconds = self.lastSourceSeconds
        let selectedIntervalSeconds = self.selectedIntervalSeconds
        let failureReported = self.failureReported
        lock.unlock()
        return FinishState(
            failure: failure,
            writer: writer,
            input: input,
            writtenFrameCount: writtenFrameCount,
            receivedFrameCount: receivedFrameCount,
            cadenceDropCount: cadenceDropCount,
            invalidFrameCount: invalidFrameCount,
            formatDropCount: formatDropCount,
            retimedDropCount: retimedDropCount,
            backPressureDropCount: backPressureDropCount,
            firstSourceSeconds: firstSourceSeconds,
            lastSourceSeconds: lastSourceSeconds,
            selectedIntervalSeconds: selectedIntervalSeconds,
            failureReported: failureReported
        )
    }

    public func cancel() {
        lock.lock()
        didFinish = true
        let writer = self.writer
        self.writer = nil
        writerInput = nil
        pendingCandidate = nil
        lock.unlock()
        writer?.cancelWriting()
        removeOutputFile()
    }

    private func startWriter(format: CMFormatDescription) throws {
        try? FileManager.default.removeItem(at: outputURL)
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
        writer.metadata = metadata
        // AUDIT1113: a killed time-lapse keeps every fragment written so far.
        RecordingMovieFragments.apply(to: writer, interval: fragmentInterval)
        // PRORESINT1121: the writer input raises an Objective-C exception (a crash Swift cannot catch)
        // for settings its codec does not take, so a rejected set becomes a failed take instead.
        let settings = videoSettings(for: format)
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else {
            throw TimeLapseRecordingError.captureFailed("The time-lapse codec settings are not supported.")
        }
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: settings,
            sourceFormatHint: format
        )
        input.expectsMediaDataInRealTime = true
        input.transform = videoTransform(angle: rotationAngle, format: format)
        guard writer.canAdd(input) else {
            throw TimeLapseRecordingError.captureFailed("The time-lapse writer input could not be added.")
        }
        writer.add(input)
        guard writer.startWriting() else {
            throw writer.error ?? TimeLapseRecordingError.captureFailed("The time-lapse writer could not be started.")
        }
        writer.startSession(atSourceTime: .zero)
        self.writer = writer
        writerInput = input
    }

    /// AUDIT1113: media-time fragment interval bounding the real time a killed take loses.
    public var fragmentInterval: CMTime {
        RecordingMovieFragments.timeLapseInterval(
            captureIntervalSeconds: captureIntervalSeconds, playbackFrameRate: playbackFrameRate)
    }

    private func appendCandidate(_ candidate: Candidate) -> AppendResult {
        guard let input = writerInput else { return .failed }
        // PAIDQA1120: a failed writer never becomes ready again; say so instead of waiting forever.
        if let writer, writer.status == .failed {
            writerFailure = TimeLapseRecordingError.captureFailed(
                writer.error?.localizedDescription ?? "The interval video writer failed.")
            return .failed
        }
        guard input.isReadyForMoreMediaData else { return .unavailable }
        guard let sampleBuffer = retimedSampleBuffer(candidate.sampleBuffer) else {
            retimedDropCount += 1
            return .discarded
        }
        guard input.append(sampleBuffer) else {
            if let error = writer?.error {
                writerFailure = TimeLapseRecordingError.captureFailed(error.localizedDescription)
                return .failed
            }
            return .unavailable
        }
        writtenFrameCount += 1
        return .written
    }

    private func flushPendingCandidate() {
        guard let pendingCandidate else { return }
        switch appendCandidate(pendingCandidate) {
        case .written, .discarded, .failed:
            self.pendingCandidate = nil
        case .unavailable:
            break
        }
    }

    private func retimedSampleBuffer(_ sampleBuffer: CMSampleBuffer) -> CMSampleBuffer? {
        let timescale = Int32(max(1, min(Double(Int32.max), playbackFrameRate).rounded()))
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: timescale),
            presentationTimeStamp: CMTime(value: CMTimeValue(writtenFrameCount), timescale: timescale),
            decodeTimeStamp: .invalid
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

    private func formatMatchesSource(_ format: CMFormatDescription) -> Bool {
        guard let sourceFormatDescription else { return true }
        let sourceDimensions = CMVideoFormatDescriptionGetDimensions(sourceFormatDescription)
        let dimensions = CMVideoFormatDescriptionGetDimensions(format)
        return sourceDimensions.width == dimensions.width
            && sourceDimensions.height == dimensions.height
            && CMFormatDescriptionGetMediaSubType(sourceFormatDescription)
                == CMFormatDescriptionGetMediaSubType(format)
    }

    private func timestampSeconds(from sampleBuffer: CMSampleBuffer) -> Double? {
        let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let seconds = CMTimeGetSeconds(timestamp)
        guard timestamp.isNumeric, seconds.isFinite, seconds >= 0 else { return nil }
        return seconds
    }

    private func createPixelBufferPool(for sampleBuffer: CMSampleBuffer) {
        guard pixelBufferPool == nil,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: CVPixelBufferGetPixelFormatType(pixelBuffer),
            kCVPixelBufferWidthKey as String: CVPixelBufferGetWidth(pixelBuffer),
            kCVPixelBufferHeightKey as String: CVPixelBufferGetHeight(pixelBuffer),
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        var pool: CVPixelBufferPool?
        let status = CVPixelBufferPoolCreate(
            kCFAllocatorDefault,
            [
                kCVPixelBufferPoolMinimumBufferCountKey as String: 2
            ] as CFDictionary,
            attributes as CFDictionary,
            &pool
        )
        if status == kCVReturnSuccess { pixelBufferPool = pool }
    }

    private func pooledSampleBuffer(
        from sampleBuffer: CMSampleBuffer,
        format: CMFormatDescription
    ) -> CMSampleBuffer? {
        guard let source = CMSampleBufferGetImageBuffer(sampleBuffer),
              let pool = pixelBufferPool else { return nil }
        var destination: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(
            kCFAllocatorDefault,
            pool,
            [
                kCVPixelBufferPoolAllocationThresholdKey as String: 2
            ] as CFDictionary,
            &destination
        )
        guard status == kCVReturnSuccess, let destination,
              copyPixelBuffer(source, to: destination) else {
            return nil
        }
        var timing = CMSampleTimingInfo(
            duration: CMSampleBufferGetDuration(sampleBuffer),
            presentationTimeStamp: CMSampleBufferGetPresentationTimeStamp(sampleBuffer),
            decodeTimeStamp: CMSampleBufferGetDecodeTimeStamp(sampleBuffer)
        )
        var pooledSample: CMSampleBuffer?
        let sampleStatus = CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: destination,
            formatDescription: format,
            sampleTiming: &timing,
            sampleBufferOut: &pooledSample
        )
        guard sampleStatus == noErr else {
            return nil
        }
        return pooledSample
    }

    private func copyPixelBuffer(_ source: CVPixelBuffer, to destination: CVPixelBuffer) -> Bool {
        guard CVPixelBufferGetWidth(source) == CVPixelBufferGetWidth(destination),
              CVPixelBufferGetHeight(source) == CVPixelBufferGetHeight(destination),
              CVPixelBufferGetPixelFormatType(source) == CVPixelBufferGetPixelFormatType(destination),
              CVPixelBufferLockBaseAddress(source, .readOnly) == kCVReturnSuccess else {
            return false
        }
        defer { CVPixelBufferUnlockBaseAddress(source, .readOnly) }
        guard CVPixelBufferLockBaseAddress(destination, []) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(destination, []) }

        let planeCount = CVPixelBufferGetPlaneCount(source)
        if planeCount > 0 {
            for plane in 0..<planeCount {
                guard let sourceBase = CVPixelBufferGetBaseAddressOfPlane(source, plane),
                      let destinationBase = CVPixelBufferGetBaseAddressOfPlane(destination, plane) else {
                    return false
                }
                let sourceBytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(source, plane)
                let destinationBytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(destination, plane)
                let rowBytes = min(sourceBytesPerRow, destinationBytesPerRow)
                let height = min(
                    CVPixelBufferGetHeightOfPlane(source, plane),
                    CVPixelBufferGetHeightOfPlane(destination, plane)
                )
                for row in 0..<height {
                    memcpy(
                        destinationBase.advanced(by: row * destinationBytesPerRow),
                        sourceBase.advanced(by: row * sourceBytesPerRow),
                        rowBytes
                    )
                }
            }
        } else {
            guard let sourceBase = CVPixelBufferGetBaseAddress(source),
                  let destinationBase = CVPixelBufferGetBaseAddress(destination) else {
                return false
            }
            let sourceBytesPerRow = CVPixelBufferGetBytesPerRow(source)
            let destinationBytesPerRow = CVPixelBufferGetBytesPerRow(destination)
            let rowBytes = min(sourceBytesPerRow, destinationBytesPerRow)
            let height = min(CVPixelBufferGetHeight(source), CVPixelBufferGetHeight(destination))
            for row in 0..<height {
                memcpy(
                    destinationBase.advanced(by: row * destinationBytesPerRow),
                    sourceBase.advanced(by: row * sourceBytesPerRow),
                    rowBytes
                )
            }
        }
        return true
    }

    func videoSettings(for format: CMFormatDescription) -> [String: Any] {
        let dimensions = CMVideoFormatDescriptionGetDimensions(format)
        let pixelsPerSecond = Double(dimensions.width) * Double(dimensions.height) * playbackFrameRate
        let bitsPerPixel = videoCodec == .hevc ? 0.11 : 0.18
        let bitRate = Int(min(max(5_000_000, pixelsPerSecond * bitsPerPixel), 140_000_000))
        var settings: [String: Any] = [
            AVVideoCodecKey: videoCodec,
            AVVideoWidthKey: Int(dimensions.width),
            AVVideoHeightKey: Int(dimensions.height)
        ]
        // PRORESINT1121: ProRes has a fixed bitrate and no frame reordering; passing those keys crashed
        // the take on iPhone 18 Pro Max (Video + interval + ProRes, 11/21).
        if videoCodec == .h264 || videoCodec == .hevc {
            var compressionProperties: [String: Any] = [
                AVVideoAverageBitRateKey: bitRate,
                AVVideoExpectedSourceFrameRateKey: Int(playbackFrameRate.rounded()),
                AVVideoAllowFrameReorderingKey: false
            ]
            if hdrEnabled, videoCodec == .hevc {
                compressionProperties[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel
            }
            settings[AVVideoCompressionPropertiesKey] = compressionProperties
        }
        if hdrEnabled {
            settings[AVVideoColorPropertiesKey] = [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020
            ]
        }
        return settings
    }

    private func videoTransform(angle: CGFloat, format: CMFormatDescription) -> CGAffineTransform {
        let dimensions = CMVideoFormatDescriptionGetDimensions(format)
        let width = CGFloat(dimensions.width)
        let height = CGFloat(dimensions.height)
        switch Int(angle.rounded()).quotientAndRemainder(dividingBy: 360).remainder {
        case 90, -270:
            return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: height, ty: 0)
        case 180, -180:
            return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: width, ty: height)
        case 270, -90:
            return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: width)
        default:
            return .identity
        }
    }

    private func captureError(for error: Error) -> TimeLapseRecordingError {
        if let error = error as? TimeLapseRecordingError { return error }
        return .captureFailed(error.localizedDescription)
    }

    private func removeOutputFile() {
        try? FileManager.default.removeItem(at: outputURL)
    }
}
