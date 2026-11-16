@preconcurrency import AVFoundation
import CameraCore
import CameraHardwareKit
import CoreGraphics
import CoreImage
import CoreMedia
import Foundation
import CameraContracts
import CameraMediaProcessing
import MultiCameraRecordingPolicy
import VideoToolbox

/// Starts both movies and route WAVs on one source capture epoch.
///
/// Metadata, diagnostics, and localized capture errors are supplied by the app
/// at the package boundary; the writer remains independently testable.
public final class DualCaptureRecordingCoordinator: @unchecked Sendable {
    private enum VideoAppendResult {
        case accepted
        case rejected(String)
        /// REVMC1116 (#4): the frame never reached the writer (a scaled copy could not be made).
        /// The writer is untouched, so this costs one frame, never the side.
        case dropped(String)
    }

    private let lock = NSLock()
    private let videoAppendGroup = DispatchGroup()
    /// REVMC1116 (#2): segment writers whose rotation finish is still running.
    private let segmentRotationFinishGroup = DispatchGroup()
    private var rotationFinishingWriters: Set<ObjectIdentifier> = []
    private let audioAppendGroup = DispatchGroup()
    private let frontWriterLock = NSLock()
    private let backWriterLock = NSLock()
    private let stemWriterLocks: [String: NSLock]
    private let frontURL: URL
    private let backURL: URL
    private let audioRoutes: [DualCaptureAudioRouteDescriptor]
    private let frontAudioRouteID: String?
    private let backAudioRouteID: String?
    private let stemURLs: [String: URL]
    private let videoCodec: AVVideoCodecType
    private let hdrEnabled: Bool
    private let frontFrameRate: Double
    private let backFrameRate: Double
    private let bitrateMultiplier: Double
    private let storageBudget: DualCaptureStorageBudget
    private let isCriticalResourcePressure: @Sendable () -> Bool
    private let synchronizationClock: CMClock?
    private let requestedCaptureStart: CMTime?
    private var requestedCaptureStop: CMTime?
    private var frontStopBoundaryReached = false
    private var backStopBoundaryReached = false
    private let videoRotationAngle: CGFloat
    private let frontVideoRotationAngle: CGFloat
    private let backVideoRotationAngle: CGFloat
    private let frontVideoMirrored: Bool
    private let backVideoMirrored: Bool
    private let frontMetadataItems: ([String: String]) -> [AVMetadataItem]
    private let backMetadataItems: ([String: String]) -> [AVMetadataItem]
    private let recordingConfiguration: DualRecordingConfiguration?
    private let diagnosticRecorder: (String, [String: String]) -> Void
    private let diagnosticErrorRecorder: (Error, String, [String: String]) -> Void
    private let captureErrorFactory: (String) -> Error
    private let durationToleranceSeconds = 0.35
    private var frontWriter: AVAssetWriter?
    private var backWriter: AVAssetWriter?
    private var stemWriters: [String: AVAssetWriter] = [:]
    /// AUDIT1113 (B2): routes whose WAV stem had no valid writer setting (no file is claimed for them).
    private var unwritableStemRouteIDs: Set<String> = []
    /// REVMC1116 (#6): routes whose WAV stem writer failed (during the take or at finish).
    private var failedStemRouteIDs: Set<String> = []
    private var frontInput: AVAssetWriterInput?
    private var backInput: AVAssetWriterInput?
    private var frontAudioInput: AVAssetWriterInput?
    private var backAudioInput: AVAssetWriterInput?
    private var stemInputs: [String: AVAssetWriterInput] = [:]
    private var frontFirst: CMTime?
    private var backFirst: CMTime?
    private var audioFirstByRoute: [String: CMTime] = [:]
    private var frontWrittenFirst: CMTime?
    private var backWrittenFirst: CMTime?
    private var audioWrittenFirstByRoute: [String: CMTime] = [:]
    private var commonStart: CMTime?
    private var frontPending: [CMSampleBuffer] = []
    private var backPending: [CMSampleBuffer] = []
    private var audioPendingByRoute: [String: [CMSampleBuffer]] = [:]
    private var frontCount = 0
    private var backCount = 0
    private var audioCounts: [String: Int] = [:]
    private var audioInputEndByRoute: [String: Double] = [:]
    private var audioInputGapSecondsByRoute: [String: Double] = [:]
    private var audioInputGapCountByRoute: [String: Int] = [:]
    private var readinessBeganAt: Date?
    private var didStart = false
    private var didFinish = false
    private var acceptsSamples = true
    private var startupError: Error?
    /// AUDIT1113 (A4): a failure confined to one side. That side stops taking frames; the other
    /// side keeps recording and is finished normally (`DualCaptureSideDeliveryPolicy`).
    private var sideFailures: [DualCaptureCameraSide: Error] = [:]
    private let pendingVideoLimit = 1
    private let pendingAudioLimit = 1_024
    private let pendingAudioDurationSeconds = 6.0
    private var videoAppendAttempts = 0
    private var videoBackPressureDrops = 0
    private var toleratedBackPressureDrops = 0
    private var largestLoggedBackPressureGapSeconds = 0.0
    private var audioAppendAttempts = 0
    private var audioBackPressureDrops = 0
    private var videoAppendFailureReasons: [String: Int] = [:]
    private var storagePressureController = DualCaptureStoragePressureController()
    private var appliedVideoBitsPerSecond = 0
    private var lastStoragePressureObservationUptime: TimeInterval = 0
    private var lastPressureObservationVideoAttempts = 0
    private var lastPressureObservationVideoDrops = 0
    private var latestStorageBackPressureRate = 0.0
    private let segmentRenderContext = CIContext(options: [.cacheIntermediates: false])
    private var frontPixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var backPixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var frontAudioFormatDescription: CMFormatDescription?
    private var backAudioFormatDescription: CMFormatDescription?
    private var baseFrontSegmentProfile: DualCaptureSegmentProfile?
    private var baseBackSegmentProfile: DualCaptureSegmentProfile?
    private var frontSegmentProfile: DualCaptureSegmentProfile?
    private var backSegmentProfile: DualCaptureSegmentProfile?
    private var frontSegmentStart: CMTime?
    private var backSegmentStart: CMTime?
    private var frontSegmentIndex = 0
    private var backSegmentIndex = 0
    private var frontSegmentURLs: [URL] = []
    private var backSegmentURLs: [URL] = []
    private var pendingSegmentState: DualCaptureStoragePressureState?
    private var pendingSegmentSides: Set<DualCaptureCameraSide> = []
    private var frontLastOutputPTS: CMTime?
    private var backLastOutputPTS: CMTime?
    private var segmentFrameRateDrops = 0
    /// REVMC1116 (#4): frames skipped because no scaled copy could be made.
    private var convertedFrameDrops = 0
    private var segmentTransitionCount = 0

    public init(
        frontURL: URL,
        backURL: URL,
        audioRoutes: [DualCaptureAudioRouteDescriptor],
        frontAudioRouteID: String?,
        backAudioRouteID: String?,
        stemURLs: [String: URL],
        videoCodec: AVVideoCodecType,
        hdrEnabled: Bool,
        frontFrameRate: Double,
        backFrameRate: Double,
        bitrateMultiplier: Double = 1,
        videoRotationAngle: CGFloat,
        frontVideoRotationAngle: CGFloat? = nil,
        backVideoRotationAngle: CGFloat? = nil,
        frontVideoMirrored: Bool = false,
        backVideoMirrored: Bool = false,
        frontMetadataItems: @escaping ([String: String]) -> [AVMetadataItem] = { _ in [] },
        backMetadataItems: @escaping ([String: String]) -> [AVMetadataItem] = { _ in [] },
        diagnosticRecorder: @escaping (String, [String: String]) -> Void = { _, _ in },
        diagnosticErrorRecorder: @escaping (Error, String, [String: String]) -> Void = { _, _, _ in },
        captureErrorFactory: @escaping (String) -> Error = { MultiCameraRuntimeError.captureFailed($0) },
        recordingConfiguration: DualRecordingConfiguration? = nil,
        storageBudget: DualCaptureStorageBudget? = nil,
        isCriticalResourcePressure: @escaping @Sendable () -> Bool = {
            ProcessInfo.processInfo.thermalState == .critical
        },
        synchronizationClock: CMClock? = nil,
        requestedCaptureStart: CMTime? = nil
    ) {
        self.frontURL = frontURL
        self.synchronizationClock = synchronizationClock
        self.requestedCaptureStart = requestedCaptureStart ?? synchronizationClock.map { CMClockGetTime($0) }
        self.backURL = backURL
        self.audioRoutes = audioRoutes
        stemWriterLocks = Dictionary(uniqueKeysWithValues: audioRoutes.map {
            ($0.routeID, NSLock())
        })
        self.frontAudioRouteID = frontAudioRouteID
        self.backAudioRouteID = backAudioRouteID
        self.stemURLs = stemURLs
        self.videoCodec = videoCodec
        self.hdrEnabled = hdrEnabled
        self.frontFrameRate = frontFrameRate
        self.backFrameRate = backFrameRate
        self.bitrateMultiplier = min(max(bitrateMultiplier, 0.35), 1)
        self.storageBudget = storageBudget ?? DualCaptureStorageBudget(
            measuredWriteBytesPerSecond: nil
        )
        self.isCriticalResourcePressure = isCriticalResourcePressure
        self.videoRotationAngle = videoRotationAngle
        self.frontVideoRotationAngle = frontVideoRotationAngle ?? videoRotationAngle
        self.backVideoRotationAngle = backVideoRotationAngle ?? videoRotationAngle
        self.frontVideoMirrored = frontVideoMirrored
        self.backVideoMirrored = backVideoMirrored
        self.recordingConfiguration = recordingConfiguration
        self.frontMetadataItems = frontMetadataItems
        self.backMetadataItems = backMetadataItems
        self.diagnosticRecorder = diagnosticRecorder
        self.diagnosticErrorRecorder = diagnosticErrorRecorder
        self.captureErrorFactory = captureErrorFactory
    }

    private func record(_ event: String, fields: [String: String] = [:]) {
        diagnosticRecorder(event, fields)
    }

    private func record(error: Error, event: String, fields: [String: String] = [:]) {
        diagnosticErrorRecorder(error, event, fields)
    }

    /// REVMC1116 (#6): only stems that have a file to deliver: neither unwritable (B2) nor failed.
    /// Read it again after `finish()`; before that a stem failure is not known yet.
    public func stagingAudioFilesByRouteID() -> [String: URL] {
        let excluded = lock.withLock { unwritableStemRouteIDs.union(failedStemRouteIDs) }
        return Self.deliverableStemURLs(stemURLs, excluding: excluded)
    }

    static func deliverableStemURLs(_ stemURLs: [String: URL], excluding: Set<String>) -> [String: URL] {
        stemURLs.filter { !excluding.contains($0.key) }
    }

    /// REVMC1116 (#6): stems whose writer did not complete, whether it failed during the take or at finish.
    static func failedStemRouteIDs(statusByRoute: [String: AVAssetWriter.Status]) -> Set<String> {
        Set(statusByRoute.filter { $0.value != .completed }.keys)
    }

    /// The synchronized writer epoch once both video routes and the eligible
    /// audio routes have established the recording start. A nil value means
    /// incoming samples are still preroll and must not establish a derivative
    /// movie's timeline origin.
    public var commonStartSeconds: Double? {
        lock.lock()
        defer { lock.unlock() }
        guard let commonStart, commonStart.isNumeric else { return nil }
        let seconds = commonStart.seconds
        return seconds.isFinite ? seconds : nil
    }

    @discardableResult
    public func appendVideo(_ sampleBuffer: CMSampleBuffer, side: DualCaptureCameraSide) -> Bool {
        lock.lock()
        // REVIEW1111: the stop boundary is noted before the failure check, so Stop on a failed take does not wait
        // its full timeout for a boundary that could never be recorded.
        guard acceptsSamples, !didFinish,
              let timestamp = sampleTimestamp(sampleBuffer),
              acceptsVideoTimestampLocked(timestamp, side: side), startupError == nil,
              sideFailures[side] == nil else {
            lock.unlock()
            return false
        }
        let writerLock: NSLock
        switch side {
        case .front:
            if frontFirst == nil {
                frontFirst = timestamp
                record("multicam_first_video_sample", fields: [
                    "side": "front",
                    "pts_seconds": String(timestamp.seconds)
                ])
            }
            if !didStart {
                frontPending.append(sampleBuffer)
                if frontPending.count > pendingVideoLimit {
                    frontPending.removeFirst(frontPending.count - pendingVideoLimit)
                }
            }
            writerLock = frontWriterLock
        case .back:
            if backFirst == nil {
                backFirst = timestamp
                record("multicam_first_video_sample", fields: [
                    "side": "back",
                    "pts_seconds": String(timestamp.seconds)
                ])
            }
            if !didStart {
                backPending.append(sampleBuffer)
                if backPending.count > pendingVideoLimit {
                    backPending.removeFirst(backPending.count - pendingVideoLimit)
                }
            }
            writerLock = backWriterLock
        }
        if !didStart {
            startIfReadyLocked()
            lock.unlock()
            return true
        }
        videoAppendGroup.enter()
        lock.unlock()
        defer { videoAppendGroup.leave() }
        return appendVideoConcurrently(
            sampleBuffer,
            side: side,
            writerLock: writerLock
        )
    }

    public func appendAudio(
        _ sampleBuffer: CMSampleBuffer,
        routeID: String
    ) -> DualCaptureAudioAppendResult {
        lock.lock()
        guard !didFinish, startupError == nil,
              audioRoutes.contains(where: { $0.routeID == routeID }),
              let timestamp = sampleTimestamp(sampleBuffer),
              requestedCaptureStart.map({ !($0.isNumeric) || timestamp >= $0 }) ?? true,
              requestedCaptureStop.map({ timestamp < $0 }) ?? true else {
            lock.unlock()
            return .ignored
        }
        let duration = CMSampleBufferGetDuration(sampleBuffer).seconds
        if duration.isFinite, duration > 0 {
            if let previousEnd = audioInputEndByRoute[routeID] {
                let gap = timestamp.seconds - previousEnd
                if gap > 0.002 {
                    audioInputGapSecondsByRoute[routeID, default: 0] += gap
                    audioInputGapCountByRoute[routeID, default: 0] += 1
                    if audioInputGapCountByRoute[routeID, default: 0] <= 5 {
                        record("multicam_audio_input_gap", fields: [
                            "route_id": routeID,
                            "previous_end_seconds": String(previousEnd),
                            "pts_seconds": String(timestamp.seconds),
                            "gap_seconds": String(gap),
                            "writer_started": String(didStart),
                            "epoch_seconds": commonStart.map { String($0.seconds) } ?? "none"
                        ])
                    }
                }
            }
            audioInputEndByRoute[routeID] = timestamp.seconds + duration
        }
        if audioFirstByRoute[routeID] == nil {
            audioFirstByRoute[routeID] = timestamp
            record("multicam_first_audio_sample", fields: [
                "route_id": routeID,
                "pts_seconds": String(timestamp.seconds)
            ])
        }
        if !didStart {
            audioPendingByRoute[routeID, default: []].append(sampleBuffer)
            if let count = audioPendingByRoute[routeID]?.count, count > pendingAudioLimit {
                audioPendingByRoute[routeID]?.removeFirst(count - pendingAudioLimit)
            }
            let cutoff = timestamp - CMTime(seconds: pendingAudioDurationSeconds, preferredTimescale: 1_000_000)
            audioPendingByRoute[routeID]?.removeAll {
                sampleTimestamp($0).map { $0 < cutoff } ?? true
            }
            startIfReadyLocked()
            lock.unlock()
            return .queued
        }
        audioAppendGroup.enter()
        lock.unlock()
        defer { audioAppendGroup.leave() }
        let result = appendAudioSampleConcurrently(sampleBuffer, routeID: routeID)
        if result == .accepted {
            lock.withLock {
                recordAcceptedAudioLocked(routeID: routeID, timestamp: timestamp)
            }
        }
        return result
    }

    public func stopAcceptingSamples() {
        lock.withLock { acceptsSamples = false }
    }

    /// ACTPER1005: stabilization delays delivery, not capture timestamps. Keep
    /// receiving until each sensor has crossed the stop boundary; do not encode
    /// those boundary-marker frames or post-stop audio.
    public func requestCaptureStop(at sourceTime: CMTime) {
        guard sourceTime.isNumeric else { return }
        lock.withLock { requestedCaptureStop = sourceTime }
    }

    public var captureStopBoundaryReached: Bool {
        lock.withLock { requestedCaptureStop != nil && frontStopBoundaryReached && backStopBoundaryReached }
    }

    public func acceptsVideoSourceSample(_ sample: CMSampleBuffer, side: DualCaptureCameraSide) -> Bool {
        lock.withLock {
            guard let timestamp = sampleTimestamp(sample) else { return false }
            return acceptsVideoTimestampLocked(timestamp, side: side)
        }
    }

    private func acceptsVideoTimestampLocked(_ timestamp: CMTime, side: DualCaptureCameraSide) -> Bool {
        if let requestedCaptureStop, timestamp >= requestedCaptureStop {
            if side == .front { frontStopBoundaryReached = true } else { backStopBoundaryReached = true }
            return false
        }
        return requestedCaptureStart.map { !$0.isNumeric || timestamp >= $0 } ?? true
    }

    public func finish() async throws -> DualCaptureRecordingResult {
        var finishContext = try lock.withLock {
            guard !self.didFinish else {
                throw captureErrorFactory("The multi-camera recording has already finished.")
            }
            self.didFinish = true
            if let startupError = self.startupError, !self.didStart { throw startupError }
            guard self.didStart,
                  let commonStart = self.commonStart,
                  let frontFirst = self.frontFirst,
                  let backFirst = self.backFirst else {
                throw captureErrorFactory("The first frames from both multi-camera sides were not received.")
            }
            return (
                commonStart: commonStart,
                frontFirst: frontFirst,
                backFirst: backFirst,
                frontVideoInput: self.frontInput,
                backVideoInput: self.backInput,
                frontAudioInput: self.frontAudioInput,
                backAudioInput: self.backAudioInput,
                stemInputs: self.stemInputs,
                frontSegmentURLs: self.frontSegmentURLs,
                backSegmentURLs: self.backSegmentURLs,
                writers: [self.frontWriter, self.backWriter].compactMap { $0 }
                    + Array(self.stemWriters.values)
            )
        }
        let recordingStart = finishContext.commonStart
        var writers = finishContext.writers

        let videoDrainBeganAt = ProcessInfo.processInfo.systemUptime
        guard await waitForGroup(videoAppendGroup, timeout: 5) else {
            writers.forEach { RecordingWriterFinishOwner.cancelPreservingOutput($0) }
            _ = await waitForGroup(videoAppendGroup, timeout: 1)
            let error = captureErrorFactory("Finishing the multi-camera video writer input took longer than 5 seconds.")
            record(error: error, event: "multicam_video_append_drain_timed_out")
            throw error
        }
        let videoDrainMilliseconds = max(
            0,
            (ProcessInfo.processInfo.systemUptime - videoDrainBeganAt) * 1_000
        )
        // REVMC1116 (#2): a segment rotation whose finish outlived its 5 s wait is still running;
        // let it end before the side writers are read (it is never finished a second time).
        if !(await waitForGroup(segmentRotationFinishGroup, timeout: 5)) {
            record("multicam_segment_rotation_finish_still_running", fields: ["audit": "AUDIT1113"])
        }
        // MCLOCK1019: an append that was in flight when finish() began can still rotate the
        // segment. Re-read the writers, inputs and segment URLs after the video drain so a
        // rotated-in writer is finished and its segment is not missing from the result.
        let (appendError, failedSidesAtDrain, sideWriters, stemWritersByRoute, rotationFinishing, refreshed) = lock.withLock {
            (startupError, sideFailures,
             (front: self.frontWriter, back: self.backWriter), self.stemWriters, self.rotationFinishingWriters, (
                frontVideoInput: self.frontInput,
                backVideoInput: self.backInput,
                frontAudioInput: self.frontAudioInput,
                backAudioInput: self.backAudioInput,
                stemInputs: self.stemInputs,
                frontSegmentURLs: self.frontSegmentURLs,
                backSegmentURLs: self.backSegmentURLs,
                writers: [self.frontWriter, self.backWriter].compactMap { $0 }
                    + Array(self.stemWriters.values)))
        }
        finishContext.frontVideoInput = refreshed.frontVideoInput
        finishContext.backVideoInput = refreshed.backVideoInput
        finishContext.frontAudioInput = refreshed.frontAudioInput
        finishContext.backAudioInput = refreshed.backAudioInput
        finishContext.stemInputs = refreshed.stemInputs
        finishContext.frontSegmentURLs = refreshed.frontSegmentURLs
        finishContext.backSegmentURLs = refreshed.backSegmentURLs
        finishContext.writers = refreshed.writers
        writers = refreshed.writers
        if let appendError {
            writers.forEach { RecordingWriterFinishOwner.cancelPreservingOutput($0) }
            throw appendError
        }
        var failedSides = failedSidesAtDrain
        // AUDIT1113 (A4): a side failure (even on both sides) no longer cancels the take here; each side
        // is finished or salvaged below and `DualCaptureSideDeliveryPolicy.outcome` decides.

        // AUDIT1113: only a writer that is still writing can be finished; a `.failed` side writer keeps
        // its fragmented bytes and is salvaged below.
        frontWriterLock.withLock {
            if sideWriters.front?.status == .writing { finishContext.frontVideoInput?.markAsFinished() }
        }
        backWriterLock.withLock {
            if sideWriters.back?.status == .writing { finishContext.backVideoInput?.markAsFinished() }
        }

        guard await waitForGroup(audioAppendGroup, timeout: 5) else {
            writers.forEach { RecordingWriterFinishOwner.cancelPreservingOutput($0) }
            let error = captureErrorFactory("Finishing the multi-camera audio writer input took longer than 5 seconds.")
            record(error: error, event: "multicam_audio_append_drain_timed_out")
            throw error
        }
        frontWriterLock.withLock {
            if sideWriters.front?.status == .writing { finishContext.frontAudioInput?.markAsFinished() }
        }
        backWriterLock.withLock {
            if sideWriters.back?.status == .writing { finishContext.backAudioInput?.markAsFinished() }
        }
        for routeID in finishContext.stemInputs.keys.sorted() {
            guard let input = finishContext.stemInputs[routeID],
                  let writerLock = stemWriterLocks[routeID] else {
                continue
            }
            writerLock.withLock { input.markAsFinished() }
        }

        let statistics = lock.withLock {
            let snapshot = (
                frontCount: frontCount,
                backCount: backCount,
                frontWrittenFirst: frontWrittenFirst,
                backWrittenFirst: backWrittenFirst,
                audioCounts: audioCounts,
                audioInputEndByRoute: audioInputEndByRoute,
                audioInputGapSecondsByRoute: audioInputGapSecondsByRoute,
                audioInputGapCountByRoute: audioInputGapCountByRoute,
                audioWrittenFirstByRoute: audioWrittenFirstByRoute,
                videoAppendFailureReasons: videoAppendFailureReasons,
                videoAppendAttempts: videoAppendAttempts,
                audioAppendAttempts: audioAppendAttempts,
                audioBackPressureDrops: audioBackPressureDrops,
                segmentTransitionCount: segmentTransitionCount,
                segmentFrameRateDrops: segmentFrameRateDrops,
                frontSegmentCount: frontSegmentURLs.count,
                backSegmentCount: backSegmentURLs.count
            )
            frontWriter = nil
            backWriter = nil
            stemWriters.removeAll()
            return snapshot
        }

        let writerFinishBeganAt = ProcessInfo.processInfo.systemUptime
        let writersToFinish = writers.filter {
            $0.status == .writing && !rotationFinishing.contains(ObjectIdentifier($0))
        }
        try await finishWriters(writersToFinish)
        let writerFinishMilliseconds = max(
            0,
            (ProcessInfo.processInfo.systemUptime - writerFinishBeganAt) * 1_000
        )
        // REVMC1116 (#6, AUDIT1113 A4): a movie writer that fails while finishing ends only its side
        // (salvaged from fragments below); the other side is delivered. A WAV stem that failed, now or
        // during the take, is dropped from the result; the movies do not depend on it.
        let finishedWriterIDs = Set(writersToFinish.map(ObjectIdentifier.init))
        for (side, writer) in [(DualCaptureCameraSide.front, sideWriters.front), (.back, sideWriters.back)] {
            guard let writer, finishedWriterIDs.contains(ObjectIdentifier(writer)),
                  writer.status != .completed else { continue }
            let error = writer.error
                ?? captureErrorFactory("The multi-camera \(side.rawValue) writer did not complete: \(writer.status.rawValue)")
            record(error: error, event: "multicam_writer_finish_failed", fields: [
                "audit": "AUDIT1113", "side": side.rawValue, "other_side_continues": "true"
            ])
            if failedSides[side] == nil { failedSides[side] = error }
        }
        let failedStems = Self.failedStemRouteIDs(statusByRoute: stemWritersByRoute.mapValues(\.status))
        if !failedStems.isEmpty {
            record("multicam_audio_stem_dropped", fields: [
                "audit": "AUDIT1113", "route_ids": failedStems.sorted().joined(separator: ","),
                "movies_kept": "true"
            ])
        }
        lock.withLock { failedStemRouteIDs = failedStems }

        let mediaFinalizeBeganAt = ProcessInfo.processInfo.systemUptime
        let frontSegmentsToFinalize = finishContext.frontSegmentURLs
        let backSegmentsToFinalize = finishContext.backSegmentURLs
        let frontState = Self.sideState(failure: failedSides[.front], writer: sideWriters.front)
        let backState = Self.sideState(failure: failedSides[.back], writer: sideWriters.back)
        let frontFailedOutput = frontState == .writerFailed ? sideWriters.front?.outputURL : nil
        let backFailedOutput = backState == .writerFailed ? sideWriters.back?.outputURL : nil
        async let frontDelivery = deliverSide(
            segments: frontSegmentsToFinalize, destination: frontURL, side: .front,
            state: frontState, hasWrittenFrames: statistics.frontWrittenFirst != nil,
            failedWriterOutput: frontFailedOutput
        )
        async let backDelivery = deliverSide(
            segments: backSegmentsToFinalize, destination: backURL, side: .back,
            state: backState, hasWrittenFrames: statistics.backWrittenFirst != nil,
            failedWriterOutput: backFailedOutput
        )
        let deliveries = await (front: frontDelivery, back: backDelivery)
        let takeOutcome = DualCaptureSideDeliveryPolicy.outcome(
            front: frontState, frontPlayable: deliveries.front.playable,
            back: backState, backPlayable: deliveries.back.playable
        )
        var partialSideReasons: [DualCaptureCameraSide: String] = [:]
        var alignmentSkippedReasons: [String: String] = [:]
        if let reason = deliveries.front.alignmentSkipped { alignmentSkippedReasons["front"] = reason }
        if let reason = deliveries.back.alignmentSkipped { alignmentSkippedReasons["back"] = reason }
        switch takeOutcome {
        case .bothSides(let partialFront, let partialBack):
            if partialFront {
                partialSideReasons[.front] = failedSides[.front].map { "\($0.localizedDescription)" } ?? "side_failed"
            }
            if partialBack {
                partialSideReasons[.back] = failedSides[.back].map { "\($0.localizedDescription)" } ?? "side_failed"
            }
            if partialFront || partialBack {
                record("multicam_take_kept_with_partial_side", fields: [
                    "audit": "AUDIT1113",
                    "front_state": "\(frontState)",
                    "back_state": "\(backState)",
                    "front_salvaged": String(deliveries.front.salvaged),
                    "back_salvaged": String(deliveries.back.salvaged)
                ])
            }
        case .oneSide(let keptFront):
            let missing: DualCaptureCameraSide = keptFront ? .back : .front
            let reason = (keptFront ? deliveries.back.reason : deliveries.front.reason)
                ?? failedSides[missing]?.localizedDescription ?? "no playable video"
            record("multicam_take_kept_one_side", fields: [
                "audit": "AUDIT1113",
                "kept_side": keptFront ? "front" : "back",
                "missing_side": missing.rawValue,
                "reason": reason
            ])
            throw DualCaptureSideMissingError(
                missingSide: missing, keptSide: keptFront ? .front : .back,
                keptVideoURL: keptFront ? frontURL : backURL, reason: reason
            )
        case .none:
            let reason = deliveries.front.reason ?? deliveries.back.reason
                ?? "The first actually recorded multi-camera video frame was not received."
            throw captureErrorFactory(reason)
        }
        guard let frontFirstSample = statistics.frontWrittenFirst,
              let backFirstSample = statistics.backWrittenFirst else {
            throw captureErrorFactory("The first actually recorded multi-camera video frame was not received.")
        }
        let mediaFinalizeMilliseconds = max(
            0,
            (ProcessInfo.processInfo.systemUptime - mediaFinalizeBeganAt) * 1_000
        )

        let audioFirstSeconds = statistics.audioWrittenFirstByRoute.values.map(\.seconds)
        let audioFirstMinimum = audioFirstSeconds.min()
        let audioFirstMaximum = audioFirstSeconds.max()
        let videoAppendFailures = statistics.videoAppendFailureReasons
            .keys
            .sorted()
            .map { reason in
                "\(reason)=\(statistics.videoAppendFailureReasons[reason, default: 0])"
            }
            .joined(separator: ",")
        record("multicam_recording_finished", fields: [
            "common_start_seconds": String(recordingStart.seconds),
            "front_first_seconds": String(frontFirstSample.seconds),
            "back_first_seconds": String(backFirstSample.seconds),
            "audio_first_seconds": audioFirstMinimum.map { String($0) } ?? "none",
            "audio_first_skew_ms": String(
                format: "%.3f",
                max(0, (audioFirstMaximum ?? 0) - (audioFirstMinimum ?? 0)) * 1_000
            ),
            "audio_route_count": String(statistics.audioWrittenFirstByRoute.count),
            "front_frame_count": String(statistics.frontCount),
            "back_frame_count": String(statistics.backCount),
            "audio_sample_count": String(statistics.audioCounts.values.reduce(0, +)),
            "video_append_attempts": String(statistics.videoAppendAttempts),
            "audio_append_attempts": String(statistics.audioAppendAttempts),
            "audio_append_failures": String(statistics.audioBackPressureDrops),
            "segment_transition_count": String(statistics.segmentTransitionCount),
            "segment_frame_rate_drops": String(statistics.segmentFrameRateDrops),
            "front_segment_count": String(statistics.frontSegmentCount),
            "back_segment_count": String(statistics.backSegmentCount),
            "video_append_drain_ms": String(format: "%.3f", videoDrainMilliseconds),
            "writer_finish_ms": String(format: "%.3f", writerFinishMilliseconds),
            "media_finalize_ms": String(format: "%.3f", mediaFinalizeMilliseconds),
            "video_append_failures": videoAppendFailures
        ])
        for route in audioRoutes {
            record("multicam_audio_input_timeline", fields: [
                "role": route.role.rawValue,
                "last_end_seconds": String(statistics.audioInputEndByRoute[route.routeID] ?? 0),
                "gap_seconds": String(statistics.audioInputGapSecondsByRoute[route.routeID] ?? 0),
                "gap_count": String(statistics.audioInputGapCountByRoute[route.routeID] ?? 0),
                "accepted_buffer_count": String(statistics.audioCounts[route.routeID] ?? 0)
            ])
        }
        let exportsPerRouteWAV = recordingConfiguration?.audio.savePerRouteWAV == true
        let deliverableStemURLs = stagingAudioFilesByRouteID()
        let audioStems = audioRoutes.compactMap { route -> DualCaptureAudioStem? in
            guard let first = statistics.audioWrittenFirstByRoute[route.routeID] else { return nil }
            return DualCaptureAudioStem(
                routeID: route.routeID,
                role: route.role,
                sourcePosition: route.sourcePosition,
                firstSampleSeconds: first.seconds,
                sampleCount: statistics.audioCounts[route.routeID, default: 0],
                fileURL: exportsPerRouteWAV
                    ? deliverableStemURLs[route.routeID] : nil
            )
        }
        let compatibilityAudioURL = audioStems.compactMap(\.fileURL).first
        return DualCaptureRecordingResult(
            commonStartSeconds: recordingStart.seconds,
            frontFirstSampleSeconds: frontFirstSample.seconds,
            backFirstSampleSeconds: backFirstSample.seconds,
            audioFirstSampleSeconds: audioStems.map(\.firstSampleSeconds).min(),
            frontFrameCount: statistics.frontCount,
            backFrameCount: statistics.backCount,
            audioSampleCount: statistics.audioCounts.values.reduce(0, +),
            frontVideoURL: frontURL,
            backVideoURL: backURL,
            audioURL: compatibilityAudioURL,
            audioStems: audioStems,
            recordingConfiguration: recordingConfiguration,
            partialSideReasons: partialSideReasons,
            alignmentSkippedReasons: alignmentSkippedReasons
        )
    }

    /// REVMC1116 (#2): the per-side record of a segment rotation that threw. The side stops taking
    /// samples; its pending rotation is dropped so the other side's rotation can still complete.
    private func noteSegmentRotationFailureLocked(side: DualCaptureCameraSide, error: Error) {
        if sideFailures[side] == nil { sideFailures[side] = error }
        pendingSegmentSides.remove(side)
        if pendingSegmentSides.isEmpty { pendingSegmentState = nil }
    }

    /// REVMC1116 (#2) test seam: a segment rotation on `side` threw, as `rotateSegmentIfNeeded` would.
    func injectSegmentRotationFailure(_ side: DualCaptureCameraSide) {
        let error = captureErrorFactory("Injected \(side.rawValue) segment rotation failure.")
        lock.withLock { noteSegmentRotationFailureLocked(side: side, error: error) }
    }

    /// AUDIT1113 test seam: end one side as a real append failure would. `breakWriter` also cancels
    /// that side's writer, so its file is gone (the "nothing playable" case).
    func injectSideFailure(_ side: DualCaptureCameraSide, breakWriter: Bool) {
        let writer: AVAssetWriter? = lock.withLock {
            if sideFailures[side] == nil {
                sideFailures[side] = captureErrorFactory("Injected \(side.rawValue) side failure.")
            }
            return side == .front ? frontWriter : backWriter
        }
        guard breakWriter, let writer else { return }
        (side == .front ? frontWriterLock : backWriterLock).withLock { writer.cancelWriting() }
    }

    public func backPressureRate() -> Double {
        lock.lock()
        defer { lock.unlock() }
        guard videoAppendAttempts > 0 else { return 0 }
        return Double(videoBackPressureDrops) / Double(videoAppendAttempts)
    }

    public func audioBackPressureRate() -> Double {
        lock.lock()
        defer { lock.unlock() }
        guard audioAppendAttempts > 0 else { return 0 }
        return Double(audioBackPressureDrops) / Double(audioAppendAttempts)
    }

    private func startIfReadyLocked() {
        guard !didStart, startupError == nil, let frontFirst, let backFirst else { return }
        let expectedAudioRouteIDs = Set(audioRoutes.map(\.routeID))
        let availableAudioRouteIDs = Set(audioFirstByRoute.keys)
        let missingAudioRouteIDs = expectedAudioRouteIDs.subtracting(availableAudioRouteIDs)
        if readinessBeganAt == nil { readinessBeganAt = Date() }
        if !missingAudioRouteIDs.isEmpty,
           Date().timeIntervalSince(readinessBeganAt ?? Date()) < 0.75 {
            return
        }
        if !missingAudioRouteIDs.isEmpty {
            let required = Set([frontAudioRouteID, backAudioRouteID].compactMap { $0 })
                .union(stemURLs.keys)
            let missingRequired = missingAudioRouteIDs.intersection(required)
            if !missingRequired.isEmpty {
                // RVWAP1015A: a late required input cannot be added after
                // startWriting. Fail explicitly rather than save a silent take.
                startupError = captureErrorFactory("The required multi-camera audio input is not ready. Please start recording again.")
                record("multicam_required_audio_start_failed", fields: [
                    "missing_required_route_count": String(missingRequired.count),
                    "grace_milliseconds": "750"
                ])
                return
            }
            record("multicam_silent_audio_routes_dropped", fields: [
                "route_ids": missingAudioRouteIDs.sorted().joined(separator: ","),
                "grace_milliseconds": "750"
            ])
        }
        guard let frontSample = frontPending.first,
              let backSample = backPending.first,
              let frontFormat = CMSampleBufferGetFormatDescription(frontSample),
              let backFormat = CMSampleBufferGetFormatDescription(backSample) else { return }
        let frontSegmentURL = segmentURL(for: .front, index: 0)
        let backSegmentURL = segmentURL(for: .back, index: 0)
        var createdWriters: [AVAssetWriter] = []
        do {
            let frontWriter = try AVAssetWriter(outputURL: frontSegmentURL, fileType: .mov)
            let backWriter = try AVAssetWriter(outputURL: backSegmentURL, fileType: .mov)
            // AUDIT1113: a killed take keeps both originals up to the last fragment.
            // WAV stems below cannot carry fragments; A1 covers the movie originals only.
            RecordingMovieFragments.apply(to: frontWriter)
            RecordingMovieFragments.apply(to: backWriter)
            let frontDimensions = CMVideoFormatDescriptionGetDimensions(frontFormat)
            let backDimensions = CMVideoFormatDescriptionGetDimensions(backFormat)
            let frontOutputWidth = recordingConfiguration?.front.map { descriptor in
                descriptor.width > 0
                    ? min(descriptor.width, Int(frontDimensions.width))
                    : Int(frontDimensions.width)
            } ?? Int(frontDimensions.width)
            let frontOutputHeight = recordingConfiguration?.front.map { descriptor in
                descriptor.height > 0
                    ? min(descriptor.height, Int(frontDimensions.height))
                    : Int(frontDimensions.height)
            } ?? Int(frontDimensions.height)
            let backOutputWidth = recordingConfiguration?.back.map { descriptor in
                descriptor.width > 0
                    ? min(descriptor.width, Int(backDimensions.width))
                    : Int(backDimensions.width)
            } ?? Int(backDimensions.width)
            let backOutputHeight = recordingConfiguration?.back.map { descriptor in
                descriptor.height > 0
                    ? min(descriptor.height, Int(backDimensions.height))
                    : Int(backDimensions.height)
            } ?? Int(backDimensions.height)
            let frontNeedsResize = Int(frontDimensions.width) != frontOutputWidth
                || Int(frontDimensions.height) != frontOutputHeight
            let backNeedsResize = Int(backDimensions.width) != backOutputWidth
                || Int(backDimensions.height) != backOutputHeight
            // CRITFL1005: a startup write estimate is advisory, not permission
            // to lower the selected recording quality before actual critical pressure.
            let bitratePlan = DualCaptureBitratePlanner.plan(
                frontDimensions: DualCaptureVideoDimensions(
                    width: frontOutputWidth,
                    height: frontOutputHeight
                ),
                frontFrameRate: frontFrameRate,
                backDimensions: DualCaptureVideoDimensions(
                    width: backOutputWidth,
                    height: backOutputHeight
                ),
                backFrameRate: backFrameRate,
                codec: videoCodec == .hevc ? .hevc : .other,
                bitrateMultiplier: bitrateMultiplier
            )
            let appliedAggregateBitsPerSecond =
                bitratePlan.appliedFrontBitsPerSecond + bitratePlan.appliedBackBitsPerSecond
            appliedVideoBitsPerSecond = appliedAggregateBitsPerSecond
            let frontProfile = DualCaptureSegmentProfile(
                width: frontOutputWidth,
                height: frontOutputHeight,
                frameRate: frontFrameRate,
                videoBitsPerSecond: bitratePlan.appliedFrontBitsPerSecond
            )
            let backProfile = DualCaptureSegmentProfile(
                width: backOutputWidth,
                height: backOutputHeight,
                frameRate: backFrameRate,
                videoBitsPerSecond: bitratePlan.appliedBackBitsPerSecond
            )
            baseFrontSegmentProfile = frontProfile
            baseBackSegmentProfile = backProfile
            frontSegmentProfile = frontProfile
            backSegmentProfile = backProfile
            let storageState = storageBudget.state(for: appliedAggregateBitsPerSecond)
            record("multicam_storage_budget", fields: [
                "measured_write_bytes_per_second": storageBudget.measuredWriteBytesPerSecond.map {
                    String(format: "%.1f", $0)
                } ?? "unknown",
                "safe_write_bits_per_second": storageBudget.safeWriteBitsPerSecond.map(String.init)
                    ?? "unknown",
                "reserved_non_video_bits_per_second": String(
                    storageBudget.reservedNonVideoBitsPerSecond
                ),
                "maximum_video_bits_per_second": storageBudget.maximumVideoBitsPerSecond.map(
                    String.init
                ) ?? "unknown",
                "required_bits_per_second": String(
                    storageBudget.requiredBitsPerSecond(
                        videoBitsPerSecond: appliedAggregateBitsPerSecond
                    )
                ),
                "applied_video_bits_per_second": String(appliedAggregateBitsPerSecond),
                "state": storageState,
                "adaptation_action": storagePressureController.adaptationAction.rawValue,
                "safe_fraction": String(format: "%.2f", DualCaptureStorageBudget.safeWriteFraction)
            ])
            record("multicam_encoding_bitrate_plan", fields: [
                "front_requested_bps": String(bitratePlan.requestedFrontBitsPerSecond),
                "back_requested_bps": String(bitratePlan.requestedBackBitsPerSecond),
                "front_applied_bps": String(bitratePlan.appliedFrontBitsPerSecond),
                "back_applied_bps": String(bitratePlan.appliedBackBitsPerSecond),
                "aggregate_limit_bps": "none",
                "constrained": String(bitratePlan.wasConstrained),
                "storage_budget_state": storageState,
                "storage_budget_advisory": "true",
                "video_sink": "direct_append",
                "encoder_realtime": "true",
                "prioritize_encoding_speed": String(bitratePlan.wasConstrained)
            ])
            frontWriter.metadata = frontMetadataItems([
                "width": String(frontOutputWidth),
                "height": String(frontOutputHeight),
                "frameRate": String(frontFrameRate)
            ])
            backWriter.metadata = backMetadataItems([
                "width": String(backOutputWidth),
                "height": String(backOutputHeight),
                "frameRate": String(backFrameRate)
            ])
            createdWriters.append(contentsOf: [frontWriter, backWriter])
            let frontInput: AVAssetWriterInput
            let frontPixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
            if frontNeedsResize {
                let input = AVAssetWriterInput(
                    mediaType: .video,
                    outputSettings: videoSettings(
                        for: frontFormat,
                        frameRate: frontFrameRate,
                        bitRate: bitratePlan.appliedFrontBitsPerSecond,
                        prioritizeEncodingSpeed: bitratePlan.wasConstrained,
                        outputWidth: frontOutputWidth,
                        outputHeight: frontOutputHeight
                    )
                )
                frontPixelBufferAdaptor = AVAssetWriterInputPixelBufferAdaptor(
                    assetWriterInput: input,
                    sourcePixelBufferAttributes: [
                        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                        kCVPixelBufferWidthKey as String: frontOutputWidth,
                        kCVPixelBufferHeightKey as String: frontOutputHeight,
                        kCVPixelBufferIOSurfacePropertiesKey as String: [:]
                    ]
                )
                frontInput = input
            } else {
                frontInput = AVAssetWriterInput(
                    mediaType: .video,
                    outputSettings: videoSettings(
                        for: frontFormat,
                        frameRate: frontFrameRate,
                        bitRate: bitratePlan.appliedFrontBitsPerSecond,
                        prioritizeEncodingSpeed: bitratePlan.wasConstrained
                    ),
                    sourceFormatHint: frontFormat
                )
                frontPixelBufferAdaptor = nil
            }
            let backInput: AVAssetWriterInput
            let backPixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
            if backNeedsResize {
                let input = AVAssetWriterInput(
                    mediaType: .video,
                    outputSettings: videoSettings(
                        for: backFormat,
                        frameRate: backFrameRate,
                        bitRate: bitratePlan.appliedBackBitsPerSecond,
                        prioritizeEncodingSpeed: bitratePlan.wasConstrained,
                        outputWidth: backOutputWidth,
                        outputHeight: backOutputHeight
                    )
                )
                backPixelBufferAdaptor = AVAssetWriterInputPixelBufferAdaptor(
                    assetWriterInput: input,
                    sourcePixelBufferAttributes: [
                        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                        kCVPixelBufferWidthKey as String: backOutputWidth,
                        kCVPixelBufferHeightKey as String: backOutputHeight,
                        kCVPixelBufferIOSurfacePropertiesKey as String: [:]
                    ]
                )
                backInput = input
            } else {
                backInput = AVAssetWriterInput(
                    mediaType: .video,
                    outputSettings: videoSettings(
                        for: backFormat,
                        frameRate: backFrameRate,
                        bitRate: bitratePlan.appliedBackBitsPerSecond,
                        prioritizeEncodingSpeed: bitratePlan.wasConstrained
                    ),
                    sourceFormatHint: backFormat
                )
                backPixelBufferAdaptor = nil
            }
            frontInput.transform = Self.videoTransform(
                angle: frontVideoRotationAngle,
                width: CGFloat(frontOutputWidth),
                height: CGFloat(frontOutputHeight),
                mirror: frontVideoMirrored
            )
            backInput.transform = Self.videoTransform(
                angle: backVideoRotationAngle,
                width: CGFloat(backOutputWidth),
                height: CGFloat(backOutputHeight),
                mirror: backVideoMirrored
            )
            frontInput.expectsMediaDataInRealTime = true
            backInput.expectsMediaDataInRealTime = true
            guard frontWriter.canAdd(frontInput), backWriter.canAdd(backInput) else {
                throw captureErrorFactory("The multi-camera video writer input could not be added.")
            }
            frontWriter.add(frontInput)
            backWriter.add(backInput)

            var frontAudioInput: AVAssetWriterInput?
            var backAudioInput: AVAssetWriterInput?
            var frontAudioFormatDescription: CMFormatDescription?
            var backAudioFormatDescription: CMFormatDescription?
            if let routeID = frontAudioRouteID,
               let sample = audioPendingByRoute[routeID]?.first,
               let format = CMSampleBufferGetFormatDescription(sample),
               let settings = resolvedAudioSettings(for: format, codec: .movieAAC,
                                                    writer: frontWriter, label: "front_movie") {
                let input = AVAssetWriterInput(
                    mediaType: .audio,
                    outputSettings: settings,
                    sourceFormatHint: format
                )
                input.expectsMediaDataInRealTime = true
                guard frontWriter.canAdd(input) else {
                    throw captureErrorFactory("The front video audio input could not be added.")
                }
                frontWriter.add(input)
                frontAudioInput = input
                frontAudioFormatDescription = format
            }
            if let routeID = backAudioRouteID,
               let sample = audioPendingByRoute[routeID]?.first,
               let format = CMSampleBufferGetFormatDescription(sample),
               let settings = resolvedAudioSettings(for: format, codec: .movieAAC,
                                                    writer: backWriter, label: "back_movie") {
                let input = AVAssetWriterInput(
                    mediaType: .audio,
                    outputSettings: settings,
                    sourceFormatHint: format
                )
                input.expectsMediaDataInRealTime = true
                guard backWriter.canAdd(input) else {
                    throw captureErrorFactory("The back video audio input could not be added.")
                }
                backWriter.add(input)
                backAudioInput = input
                backAudioFormatDescription = format
            }

            var stemWriters: [String: AVAssetWriter] = [:]
            var stemInputs: [String: AVAssetWriterInput] = [:]
            for route in audioRoutes where stemURLs[route.routeID] != nil {
                guard let url = stemURLs[route.routeID],
                      let sample = audioPendingByRoute[route.routeID]?.first,
                      let format = CMSampleBufferGetFormatDescription(sample) else { continue }
                let writer = try AVAssetWriter(outputURL: url, fileType: .wav)
                // AUDIT1113 (B2): a stem the writer cannot take is skipped; the movies keep recording.
                guard let settings = resolvedAudioSettings(
                    for: format, codec: .linearPCM(bitDepth: 24), writer: writer,
                    label: "stem_\(route.routeID)") else {
                    unwritableStemRouteIDs.insert(route.routeID)
                    continue
                }
                createdWriters.append(writer)
                let input = AVAssetWriterInput(
                    mediaType: .audio,
                    outputSettings: settings,
                    sourceFormatHint: format
                )
                input.expectsMediaDataInRealTime = true
                guard writer.canAdd(input) else {
                    throw captureErrorFactory("The microphone WAV input could not be added.")
                }
                writer.add(input)
                stemWriters[route.routeID] = writer
                stemInputs[route.routeID] = input
            }

            // MCTIM1015A: late microphone startup must not discard captured video.
            // Keep audio on its original PTS; the leading gap is real, not a
            // reason to shift both camera tracks forward to the audio epoch.
            let retainedFirstSamples = [frontPending.first, backPending.first].compactMap { $0 }.compactMap(sampleTimestamp)
            let firstSampleEpoch = (retainedFirstSamples + [requestedCaptureStart].compactMap { $0 })
                .filter(\.isNumeric).max() ?? max(frontFirst, backFirst)
            guard frontWriter.startWriting() else {
                throw frontWriter.error ?? captureErrorFactory("The front video writer could not be started.")
            }
            guard backWriter.startWriting() else {
                throw backWriter.error ?? captureErrorFactory("The back video writer could not be started.")
            }
            for writer in stemWriters.values {
                guard writer.startWriting() else {
                    throw writer.error ?? captureErrorFactory("The microphone WAV writer could not be started.")
                }
            }
            // ACTPER1005: a stabilized frame may arrive seconds after its PTS.
            // Writer readiness is diagnostic wall time, never the media epoch.
            let writerReadyTime = synchronizationClock.map { CMClockGetTime($0) } ?? firstSampleEpoch
            let epoch = firstSampleEpoch
            record("multicam_writer_ready_epoch", fields: [
                "first_sample_epoch_seconds": String(firstSampleEpoch.seconds),
                "epoch_seconds": String(epoch.seconds),
                "writer_ready_seconds": String(writerReadyTime.seconds),
                "initialization_seconds": String((writerReadyTime - firstSampleEpoch).seconds),
                "delivery_and_initialization_seconds": String((writerReadyTime - firstSampleEpoch).seconds),
                "epoch_policy": "source_pts"
            ])
            frontWriter.startSession(atSourceTime: epoch)
            backWriter.startSession(atSourceTime: epoch)
            stemWriters.values.forEach { $0.startSession(atSourceTime: epoch) }
            self.frontWriter = frontWriter
            self.backWriter = backWriter
            self.stemWriters = stemWriters
            self.frontInput = frontInput
            self.backInput = backInput
            self.frontAudioInput = frontAudioInput
            self.backAudioInput = backAudioInput
            self.frontAudioFormatDescription = frontAudioFormatDescription
            self.backAudioFormatDescription = backAudioFormatDescription
            self.frontPixelBufferAdaptor = frontPixelBufferAdaptor
            self.backPixelBufferAdaptor = backPixelBufferAdaptor
            self.frontSegmentStart = epoch
            self.backSegmentStart = epoch
            self.frontSegmentIndex = 0
            self.backSegmentIndex = 0
            self.frontSegmentURLs = [frontSegmentURL]
            self.backSegmentURLs = [backSegmentURL]
            self.frontLastOutputPTS = nil
            self.backLastOutputPTS = nil
            self.pendingSegmentState = nil
            self.pendingSegmentSides.removeAll()
            self.segmentFrameRateDrops = 0
            self.segmentTransitionCount = 0
            self.stemInputs = stemInputs
            commonStart = epoch
            didStart = true
            frontPending.forEach { sample in
                appendVideoIfAtOrAfterEpoch(
                    sample,
                    to: self.frontInput,
                    adaptor: self.frontPixelBufferAdaptor,
                    profile: self.frontSegmentProfile,
                    epoch: epoch,
                    side: .front
                )
            }
            backPending.forEach { sample in
                appendVideoIfAtOrAfterEpoch(
                    sample,
                    to: self.backInput,
                    adaptor: self.backPixelBufferAdaptor,
                    profile: self.backSegmentProfile,
                    epoch: epoch,
                    side: .back
                )
            }
            for (routeID, samples) in audioPendingByRoute {
                samples.forEach { sample in
                    guard let timestamp = sampleTimestamp(sample), timestamp >= epoch else { return }
                    _ = appendAudioSampleLocked(sample, routeID: routeID)
                }
            }
            frontPending.removeAll(keepingCapacity: false)
            backPending.removeAll(keepingCapacity: false)
            audioPendingByRoute.removeAll(keepingCapacity: false)
        } catch {
            startupError = error
            createdWriters.forEach { $0.cancelWriting() }
            ([frontURL, backURL, frontSegmentURL, backSegmentURL] + Array(stemURLs.values)).forEach {
                try? FileManager.default.removeItem(at: $0)
            }
            frontPending.removeAll(keepingCapacity: false)
            backPending.removeAll(keepingCapacity: false)
            audioPendingByRoute.removeAll(keepingCapacity: false)
            record(error: error, event: "multicam_writer_start_failed")
        }
    }

    private func appendAudioSampleLocked(
        _ sampleBuffer: CMSampleBuffer,
        routeID: String
    ) -> DualCaptureAudioAppendResult {
        var targetCount = 0
        var acceptedCount = 0
        if routeID == frontAudioRouteID, let frontAudioInput {
            targetCount += 1
            if appendLocked(sampleBuffer, to: frontAudioInput) { acceptedCount += 1 }
        }
        if routeID == backAudioRouteID, let backAudioInput {
            targetCount += 1
            if appendLocked(sampleBuffer, to: backAudioInput) { acceptedCount += 1 }
        }
        if let stemInput = stemInputs[routeID] {
            targetCount += 1
            if appendLocked(sampleBuffer, to: stemInput) { acceptedCount += 1 }
        }
        guard targetCount > 0 else { return .ignored }
        let result = acceptedCount == targetCount ? DualCaptureAudioAppendResult.accepted : .dropped
        if result == .accepted, let timestamp = sampleTimestamp(sampleBuffer) {
            recordAcceptedAudioLocked(routeID: routeID, timestamp: timestamp)
        }
        return result
    }

    private func recordAcceptedAudioLocked(routeID: String, timestamp: CMTime) {
        if audioWrittenFirstByRoute[routeID] == nil {
            audioWrittenFirstByRoute[routeID] = timestamp
        }
        audioCounts[routeID, default: 0] += 1
    }

    private func appendAudioSampleConcurrently(
        _ sampleBuffer: CMSampleBuffer,
        routeID: String
    ) -> DualCaptureAudioAppendResult {
        var targetCount = 0
        var acceptedCount = 0
        // MCLOCK1019: segment rotation replaces the audio inputs under `lock`; read them in
        // the same snapshot as the segment starts so a rotation cannot hand us a finished input.
        // AUDIT1113: a side that stopped taking video no longer takes audio either, so its movie
        // does not grow an audio tail past its last frame.
        let (frontStart, backStart, audioStart, frontAudioInput, backAudioInput, stemInputs) = lock.withLock {
            (frontSegmentStart, backSegmentStart, commonStart,
             sideFailures[.front] == nil ? self.frontAudioInput : nil,
             sideFailures[.back] == nil ? self.backAudioInput : nil, self.stemInputs)
        }
        if routeID == frontAudioRouteID, let frontAudioInput {
            targetCount += 1
            if appendConcurrently(
                sampleBuffer,
                to: frontAudioInput,
                writerLock: frontWriterLock,
                minimumTimestamp: frontStart
            ) { acceptedCount += 1 }
        }
        if routeID == backAudioRouteID, let backAudioInput {
            targetCount += 1
            if appendConcurrently(
                sampleBuffer,
                to: backAudioInput,
                writerLock: backWriterLock,
                minimumTimestamp: backStart
            ) { acceptedCount += 1 }
        }
        if let stemInput = stemInputs[routeID], let writerLock = stemWriterLocks[routeID] {
            targetCount += 1
            if appendConcurrently(
                sampleBuffer,
                to: stemInput,
                writerLock: writerLock,
                minimumTimestamp: audioStart
            ) { acceptedCount += 1 }
        }
        guard targetCount > 0 else { return .ignored }
        return acceptedCount == targetCount ? .accepted : .dropped
    }

    private func appendLocked(_ sampleBuffer: CMSampleBuffer, to input: AVAssetWriterInput?) -> Bool {
        guard let input else { return false }
        audioAppendAttempts += 1
        guard input.isReadyForMoreMediaData else {
            audioBackPressureDrops += 1
            return false
        }
        guard input.append(sampleBuffer) else {
            audioBackPressureDrops += 1
            return false
        }
        return true
    }

    private func appendVideoLocked(
        _ sampleBuffer: CMSampleBuffer,
        to input: AVAssetWriterInput?,
        adaptor: AVAssetWriterInputPixelBufferAdaptor? = nil,
        profile: DualCaptureSegmentProfile? = nil
    ) -> Bool {
        videoAppendAttempts += 1
        let result = appendVideoSample(
            sampleBuffer,
            to: input,
            adaptor: adaptor,
            profile: profile
        )
        switch result {
        case .accepted:
            return true
        case let .rejected(reason):
            videoBackPressureDrops += 1
            videoAppendFailureReasons[reason, default: 0] += 1
            return false
        case let .dropped(reason):
            videoAppendFailureReasons[reason, default: 0] += 1
            return false
        }
    }

    private func appendVideoConcurrently(
        _ sampleBuffer: CMSampleBuffer,
        side: DualCaptureCameraSide,
        writerLock: NSLock
    ) -> Bool {
        writerLock.lock()
        var pressureTransition: DualCaptureStoragePressureTransition?
        lock.lock()
        let canAppend = acceptsSamples && !didFinish && startupError == nil && sideFailures[side] == nil
        let shouldRotate = canAppend && shouldRotateSegmentLocked(
            side: side,
            timestamp: sampleTimestamp(sampleBuffer)
        )
        lock.unlock()
        guard canAppend else {
            writerLock.unlock()
            return false
        }
        if shouldRotate {
            do {
                try rotateSegmentIfNeeded(side: side, sampleBuffer: sampleBuffer)
            } catch {
                // REVMC1116 (#2, AUDIT1113 A4): a failed rotation ends only this side. Its finished
                // segments (and the current writer, still writing or failed) are delivered by finish().
                lock.withLock { noteSegmentRotationFailureLocked(side: side, error: error) }
                writerLock.unlock()
                record(error: error, event: "multicam_segment_transition_failed", fields: [
                    "audit": "AUDIT1113", "side": side.rawValue, "other_side_continues": "true"
                ])
                return false
            }
        }

        lock.lock()
        let currentInput: AVAssetWriterInput?
        let currentAdaptor: AVAssetWriterInputPixelBufferAdaptor?
        let currentProfile: DualCaptureSegmentProfile?
        let lastOutputPTS: CMTime?
        let segmentStart: CMTime?
        switch side {
        case .front:
            currentInput = frontInput
            currentAdaptor = frontPixelBufferAdaptor
            currentProfile = frontSegmentProfile
            lastOutputPTS = frontLastOutputPTS
            segmentStart = frontSegmentStart
        case .back:
            currentInput = backInput
            currentAdaptor = backPixelBufferAdaptor
            currentProfile = backSegmentProfile
            lastOutputPTS = backLastOutputPTS
            segmentStart = backSegmentStart
        }
        let canAppendAfterRotation = !didFinish && startupError == nil && sideFailures[side] == nil
        if canAppendAfterRotation,
           let timestamp = sampleTimestamp(sampleBuffer),
           let segmentStart,
           timestamp < segmentStart {
            videoAppendAttempts += 1
            videoAppendFailureReasons["before_segment_start", default: 0] += 1
            lock.unlock()
            writerLock.unlock()
            return false
        }
        let shouldDropForStoragePressure = canAppendAfterRotation
            && storagePressureController.adaptationAction == .dropVideoFrames
        if shouldDropForStoragePressure {
            videoAppendAttempts += 1
            videoBackPressureDrops += 1
            videoAppendFailureReasons["storage_emergency_drop", default: 0] += 1
            pressureTransition = observeStoragePressureLocked(
                now: ProcessInfo.processInfo.systemUptime
            )
        }
        let timestamp = sampleTimestamp(sampleBuffer)
        let shouldDropForSegmentFrameRate: Bool
        if let timestamp,
           let currentProfile,
           let lastOutputPTS,
           currentProfile.frameRate > 0 {
            shouldDropForSegmentFrameRate = timestamp.seconds - lastOutputPTS.seconds
                < (1 / currentProfile.frameRate) - 0.001
        } else {
            shouldDropForSegmentFrameRate = false
        }
        if shouldDropForSegmentFrameRate {
            videoAppendAttempts += 1
            segmentFrameRateDrops += 1
            videoAppendFailureReasons["segment_frame_rate_drop", default: 0] += 1
            lock.unlock()
            writerLock.unlock()
            return false
        }
        lock.unlock()
        if !canAppendAfterRotation {
            writerLock.unlock()
            return false
        }
        if shouldDropForStoragePressure {
            writerLock.unlock()
            record("multicam_storage_emergency_drop", fields: [
                "reason": "storage_pressure",
                "applied_video_bits_per_second": String(appliedVideoBitsPerSecond)
            ])
            recordStoragePressureTransition(pressureTransition)
            return false
        }
        let result = appendVideoSample(
            sampleBuffer,
            to: currentInput,
            adaptor: currentAdaptor,
            profile: currentProfile
        )
        lock.lock()
        videoAppendAttempts += 1
        if case let .dropped(reason) = result {
            // REVMC1116 (#4): one frame is missing from this side; the side keeps recording.
            videoAppendFailureReasons[reason, default: 0] += 1
            convertedFrameDrops += 1
            if convertedFrameDrops <= 5 {
                record("multicam_segment_frame_conversion_dropped", fields: [
                    "side": "\(side)", "reason": reason, "drops": String(convertedFrameDrops)
                ])
            }
        }
        if case let .rejected(reason) = result {
            videoBackPressureDrops += 1
            videoAppendFailureReasons[reason, default: 0] += 1
            // MCBP1029: a momentary encoder back-pressure rejection costs one frame, not a
            // frozen interval; it is dropped and logged. Longer gaps keep the RVWAP1015A rule.
            let gapSinceLastAccepted = timestamp.flatMap { stamp in lastOutputPTS.map { stamp.seconds - $0.seconds } }
            let sinceSegmentStart = timestamp.flatMap { stamp in segmentStart.map { stamp.seconds - $0.seconds } }
            if DualCaptureVideoAppendRejectionPolicy.tolerates(
                reason: reason,
                gapSinceLastAcceptedSeconds: gapSinceLastAccepted,
                secondsSinceSegmentStart: sinceSegmentStart
            ) {
                toleratedBackPressureDrops += 1
                videoAppendFailureReasons["input_not_ready_tolerated", default: 0] += 1
                if toleratedBackPressureDrops <= 5 {
                    record("multicam_video_back_pressure_drop_tolerated", fields: [
                        "side": "\(side)",
                        "attempts": String(videoAppendAttempts),
                        "tolerated_drops": String(toleratedBackPressureDrops),
                        "gap_ms": gapSinceLastAccepted.map { String(format: "%.1f", $0 * 1_000) } ?? "none",
                        "since_segment_start_ms": sinceSegmentStart.map { String(format: "%.1f", $0 * 1_000) } ?? "none"
                    ])
                }
            } else if DualCaptureVideoAppendRejectionPolicy.keepsTake(reason: reason) {
                // LITE1103 (user: a take must save): a long encoder stall leaves a gap in the movie; it no
                // longer loses the take. iPhone 11 Pro stalled 500 ms at 5:45 of a 10-minute 4K+4K take.
                let gap = gapSinceLastAccepted ?? 0
                if gap >= largestLoggedBackPressureGapSeconds + 0.5 {
                    largestLoggedBackPressureGapSeconds = gap
                    record("multicam_video_back_pressure_gap_kept", fields: [
                        "side": "\(side)",
                        "attempts": String(videoAppendAttempts),
                        "back_pressure_drops": String(videoBackPressureDrops),
                        "gap_ms": String(format: "%.1f", gap * 1_000)
                    ])
                }
            } else {
                // RVWAP1015A: a rejected native frame must not produce a successful
                // movie with a frozen/absent video interval and continued audio.
                // AUDIT1113 (A4): that rule now ends only THIS side (its movie stops at the last
                // accepted frame); the other side keeps recording and both are delivered.
                if sideFailures[side] == nil {
                    // MCDIAG1019: say what failed and how far into the take, so a lost take is
                    // explainable from the log (back-pressure vs. a writer or conversion failure).
                    record("multicam_video_append_rejected", fields: [
                        "side": "\(side)",
                        "reason": reason,
                        "attempts": String(videoAppendAttempts),
                        "back_pressure_drops": String(videoBackPressureDrops),
                        "tolerated_drops": String(toleratedBackPressureDrops),
                        "gap_ms": gapSinceLastAccepted.map { String(format: "%.1f", $0 * 1_000) } ?? "none"
                    ])
                }
                if sideFailures[side] == nil {
                    sideFailures[side] = captureErrorFactory("Multi-camera \(side.rawValue) video input failed: \(reason). The recording file is kept.")
                    record("multicam_side_failed_other_side_continues", fields: [
                        "audit": "AUDIT1113",
                        "side": side.rawValue,
                        "reason": reason,
                        "failed_side_count": String(sideFailures.count)
                    ])
                }
            }
        }
        pressureTransition = observeStoragePressureLocked(
            now: ProcessInfo.processInfo.systemUptime
        )
        if case .accepted = result, let timestamp {
            switch side {
            case .front:
                frontLastOutputPTS = timestamp
                recordAcceptedVideoLocked(side: .front, timestamp: timestamp)
            case .back:
                backLastOutputPTS = timestamp
                recordAcceptedVideoLocked(side: .back, timestamp: timestamp)
            }
        }
        lock.unlock()
        writerLock.unlock()
        recordStoragePressureTransition(pressureTransition)
        if case .accepted = result { return true }
        return false
    }

    private func appendVideoSample(
        _ sampleBuffer: CMSampleBuffer,
        to input: AVAssetWriterInput?,
        adaptor: AVAssetWriterInputPixelBufferAdaptor?,
        profile: DualCaptureSegmentProfile?
    ) -> VideoAppendResult {
        guard let input else { return .rejected("missing_video_input") }
        guard input.isReadyForMoreMediaData else { return .rejected("input_not_ready") }
        if let adaptor {
            guard let timestamp = sampleTimestamp(sampleBuffer),
                  let sourceBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
                  let profile else {
                return .rejected("segment_pixel_buffer_conversion_failed")
            }
            // REVMC1116 (#4): the copy comes from the adaptor's pool; a failed copy is a dropped frame.
            guard let destinationBuffer = makeDownscaledPixelBuffer(
                from: sourceBuffer,
                width: profile.width,
                height: profile.height,
                pool: adaptor.pixelBufferPool
            ) else {
                return .dropped("segment_pixel_buffer_conversion_failed")
            }
            return adaptor.append(destinationBuffer, withPresentationTime: timestamp)
                ? .accepted
                : .rejected("sample_buffer_append_failed")
        }
        return input.append(sampleBuffer)
            ? .accepted
            : .rejected("sample_buffer_append_failed")
    }

    private func shouldRotateSegmentLocked(
        side: DualCaptureCameraSide,
        timestamp: CMTime?
    ) -> Bool {
        guard let timestamp,
              let pendingSegmentState,
              pendingSegmentSides.contains(side) else { return false }
        let currentProfile: DualCaptureSegmentProfile?
        let baseProfile: DualCaptureSegmentProfile?
        let segmentStart: CMTime?
        switch side {
        case .front:
            currentProfile = frontSegmentProfile
            baseProfile = baseFrontSegmentProfile
            segmentStart = frontSegmentStart
        case .back:
            currentProfile = backSegmentProfile
            baseProfile = baseBackSegmentProfile
            segmentStart = backSegmentStart
        }
        guard let currentProfile,
              let baseProfile,
              let segmentStart,
              timestamp.seconds >= segmentStart.seconds
                + DualCaptureSegmentProfilePlanner.segmentDurationSeconds else {
            return false
        }
        return DualCaptureSegmentProfilePlanner.profile(
            for: pendingSegmentState,
            base: baseProfile
        ) != currentProfile
    }

    private func rotateSegmentIfNeeded(
        side: DualCaptureCameraSide,
        sampleBuffer: CMSampleBuffer
    ) throws {
        guard let timestamp = sampleTimestamp(sampleBuffer),
              let sampleFormat = CMSampleBufferGetFormatDescription(sampleBuffer) else {
            throw captureErrorFactory("The segment transition sample format could not be determined.")
        }
        let currentWriter: AVAssetWriter
        let currentVideoInput: AVAssetWriterInput
        let currentAudioInput: AVAssetWriterInput?
        let audioFormat: CMFormatDescription?
        let nextProfile: DualCaptureSegmentProfile
        let nextIndex: Int
        let outputURL: URL
        let pendingState: DualCaptureStoragePressureState
        lock.lock()
        guard let state = pendingSegmentState,
              pendingSegmentSides.contains(side) else {
            lock.unlock()
            return
        }
        switch side {
        case .front:
            guard let writer = frontWriter,
                  let input = frontInput,
                  let base = baseFrontSegmentProfile,
                  let current = frontSegmentProfile else {
                lock.unlock()
                throw captureErrorFactory("The front segment state is not ready.")
            }
            currentWriter = writer
            currentVideoInput = input
            currentAudioInput = frontAudioInput
            audioFormat = frontAudioFormatDescription
            nextProfile = DualCaptureSegmentProfilePlanner.profile(for: state, base: base)
            nextIndex = frontSegmentIndex + 1
            outputURL = segmentURL(for: .front, index: nextIndex)
            if nextProfile == current {
                lock.unlock()
                return
            }
        case .back:
            guard let writer = backWriter,
                  let input = backInput,
                  let base = baseBackSegmentProfile,
                  let current = backSegmentProfile else {
                lock.unlock()
                throw captureErrorFactory("The back segment state is not ready.")
            }
            currentWriter = writer
            currentVideoInput = input
            currentAudioInput = backAudioInput
            audioFormat = backAudioFormatDescription
            nextProfile = DualCaptureSegmentProfilePlanner.profile(for: state, base: base)
            nextIndex = backSegmentIndex + 1
            outputURL = segmentURL(for: .back, index: nextIndex)
            if nextProfile == current {
                lock.unlock()
                return
            }
        }
        pendingState = state
        lock.unlock()

        currentVideoInput.markAsFinished()
        currentAudioInput?.markAsFinished()
        let finished = DispatchSemaphore(value: 0)
        let rotationWaitStarted = ProcessInfo.processInfo.systemUptime
        // REVMC1116 (#2): a finish that outlives the wait below is still owned here; finish() waits
        // for it and never calls finishWriting on that writer a second time.
        let writerID = ObjectIdentifier(currentWriter)
        lock.withLock { _ = rotationFinishingWriters.insert(writerID) }
        let rotationGroup = segmentRotationFinishGroup
        rotationGroup.enter()
        currentWriter.finishWriting { [weak self] in
            if let self { self.lock.withLock { _ = self.rotationFinishingWriters.remove(writerID) } }
            finished.signal()
            rotationGroup.leave()
        }
        guard finished.wait(timeout: .now() + 5) == .success else {
            throw captureErrorFactory("The multi-camera segment writer took longer than 5 seconds to finish.")
        }
        // MCDIAG1019: this wait happens with the writer lock held; log it when it is noticeable.
        let rotationWait = ProcessInfo.processInfo.systemUptime - rotationWaitStarted
        if rotationWait > 0.25 {
            record("multicam_segment_rotation_wait", fields: [
                "side": "\(side)", "seconds": String(format: "%.2f", rotationWait)
            ])
        }
        guard currentWriter.status == .completed else {
            throw currentWriter.error
                ?? captureErrorFactory("The multi-camera segment writer did not complete.")
        }

        let next: (writer: AVAssetWriter, input: AVAssetWriterInput,
                   adaptor: AVAssetWriterInputPixelBufferAdaptor?, audioInput: AVAssetWriterInput?)
        do {
            next = try makeVideoSegmentWriter(
                side: side,
                outputURL: outputURL,
                format: sampleFormat,
                profile: nextProfile,
                audioFormat: audioFormat,
                startTime: timestamp
            )
        } catch {
            // The finished segment stays in the side's list; a half-made next segment is not kept.
            try? FileManager.default.removeItem(at: outputURL)
            throw error
        }
        lock.lock()
        switch side {
        case .front:
            frontWriter = next.writer
            frontInput = next.input
            frontAudioInput = next.audioInput
            frontPixelBufferAdaptor = next.adaptor
            frontSegmentProfile = nextProfile
            frontSegmentStart = timestamp
            frontSegmentIndex = nextIndex
            frontSegmentURLs.append(outputURL)
            frontLastOutputPTS = nil
        case .back:
            backWriter = next.writer
            backInput = next.input
            backAudioInput = next.audioInput
            backPixelBufferAdaptor = next.adaptor
            backSegmentProfile = nextProfile
            backSegmentStart = timestamp
            backSegmentIndex = nextIndex
            backSegmentURLs.append(outputURL)
            backLastOutputPTS = nil
        }
        pendingSegmentSides.remove(side)
        if pendingSegmentSides.isEmpty {
            pendingSegmentState = nil
            appliedVideoBitsPerSecond = (frontSegmentProfile?.videoBitsPerSecond ?? 0)
                + (backSegmentProfile?.videoBitsPerSecond ?? 0)
        }
        segmentTransitionCount += 1
        let aggregateBitsPerSecond = appliedVideoBitsPerSecond
        lock.unlock()
        record("multicam_storage_segment_transition", fields: [
            "side": side.rawValue,
            "from_state": pendingState.rawValue,
            "segment_index": String(nextIndex),
            "width": String(nextProfile.width),
            "height": String(nextProfile.height),
            "frame_rate": String(nextProfile.frameRate),
            "video_bits_per_second": String(nextProfile.videoBitsPerSecond),
            "aggregate_video_bits_per_second": String(aggregateBitsPerSecond),
            "segment_duration_target_seconds": String(
                DualCaptureSegmentProfilePlanner.segmentDurationSeconds
            )
        ])
    }

    private func makeVideoSegmentWriter(
        side: DualCaptureCameraSide,
        outputURL: URL,
        format: CMFormatDescription,
        profile: DualCaptureSegmentProfile,
        audioFormat: CMFormatDescription?,
        startTime: CMTime
    ) throws -> (
        writer: AVAssetWriter,
        input: AVAssetWriterInput,
        adaptor: AVAssetWriterInputPixelBufferAdaptor?,
        audioInput: AVAssetWriterInput?
    ) {
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
        RecordingMovieFragments.apply(to: writer)   // AUDIT1113
        let sourceDimensions = CMVideoFormatDescriptionGetDimensions(format)
        let needsResize = Int(sourceDimensions.width) != profile.width
            || Int(sourceDimensions.height) != profile.height
        let metadata = side == .front ? frontMetadataItems : backMetadataItems
        writer.metadata = metadata([
            "width": String(profile.width),
            "height": String(profile.height),
            "frameRate": String(profile.frameRate),
            "segment": "true"
        ])
        let input: AVAssetWriterInput
        let adaptor: AVAssetWriterInputPixelBufferAdaptor?
        if needsResize {
            let scaledInput = AVAssetWriterInput(
                mediaType: .video,
                outputSettings: videoSettings(
                    for: format,
                    frameRate: profile.frameRate,
                    bitRate: profile.videoBitsPerSecond,
                    prioritizeEncodingSpeed: true,
                    outputWidth: profile.width,
                    outputHeight: profile.height
                )
            )
            adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: scaledInput,
                sourcePixelBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                    kCVPixelBufferWidthKey as String: profile.width,
                    kCVPixelBufferHeightKey as String: profile.height,
                    kCVPixelBufferIOSurfacePropertiesKey as String: [:]
                ]
            )
            input = scaledInput
        } else {
            input = AVAssetWriterInput(
                mediaType: .video,
                outputSettings: videoSettings(
                    for: format,
                    frameRate: profile.frameRate,
                    bitRate: profile.videoBitsPerSecond,
                    prioritizeEncodingSpeed: true
                ),
                sourceFormatHint: format
            )
            adaptor = nil
        }
        input.transform = Self.videoTransform(
            angle: side == .front ? frontVideoRotationAngle : backVideoRotationAngle,
            width: needsResize ? CGFloat(profile.width) : CGFloat(sourceDimensions.width),
            height: needsResize ? CGFloat(profile.height) : CGFloat(sourceDimensions.height),
            mirror: side == .front ? frontVideoMirrored : backVideoMirrored
        )
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else {
            throw captureErrorFactory("The multi-camera segment video input could not be added.")
        }
        writer.add(input)

        var audioInput: AVAssetWriterInput?
        if let audioFormat,
           let settings = resolvedAudioSettings(for: audioFormat, codec: .movieAAC,
                                                writer: writer, label: "\(side.rawValue)_segment") {
            let candidate = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: settings,
                sourceFormatHint: audioFormat
            )
            candidate.expectsMediaDataInRealTime = true
            guard writer.canAdd(candidate) else {
                throw captureErrorFactory("The multi-camera segment audio input could not be added.")
            }
            writer.add(candidate)
            audioInput = candidate
        }
        guard writer.startWriting() else {
            throw writer.error ?? captureErrorFactory("The multi-camera segment writer could not be started.")
        }
        writer.startSession(atSourceTime: startTime)
        return (writer, input, adaptor, audioInput)
    }

    /// REVMC1116 (#4): the scaled copy is taken from the adaptor's pool (recycled IOSurfaces, no
    /// per-frame allocation). Only before the writer has made its pool is a buffer created directly.
    func makeDownscaledPixelBuffer(
        from source: CVPixelBuffer,
        width: Int,
        height: Int,
        pool: CVPixelBufferPool?
    ) -> CVPixelBuffer? {
        guard width > 0, height > 0 else { return nil }
        var destination: CVPixelBuffer?
        let status: CVReturn
        if let pool {
            status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &destination)
        } else {
            status = CVPixelBufferCreate(
                kCFAllocatorDefault,
                width,
                height,
                kCVPixelFormatType_32BGRA,
                [
                    kCVPixelBufferIOSurfacePropertiesKey as String: [:],
                    kCVPixelBufferMetalCompatibilityKey as String: true
                ] as CFDictionary,
                &destination
            )
        }
        guard status == kCVReturnSuccess, let destination,
              CVPixelBufferGetWidth(destination) == width,
              CVPixelBufferGetHeight(destination) == height else { return nil }
        segmentRenderContext.render(CIImage(cvPixelBuffer: source), to: destination)
        return destination
    }

    private func segmentURL(for side: DualCaptureCameraSide, index: Int) -> URL {
        let name = side == .front ? "front" : "back"
        return frontURL.deletingLastPathComponent()
            .appendingPathComponent("\(name).segment-\(String(format: "%04d", index)).mov")
    }

    private func recordStoragePressureTransition(
        _ transition: DualCaptureStoragePressureTransition?
    ) {
        guard let transition else { return }
        let latestBackPressureRate = lock.withLock { latestStorageBackPressureRate }
        record("multicam_storage_pressure_transition", fields: [
            "from": transition.from.rawValue,
            "to": transition.to.rawValue,
            "action": transition.action.rawValue,
            "reason": transition.reason,
            "required_bits_per_second": String(
                storageBudget.requiredBitsPerSecond(
                    videoBitsPerSecond: appliedVideoBitsPerSecond
                )
            ),
            "safe_video_bits_per_second": storageBudget.maximumVideoBitsPerSecond.map(String.init)
                ?? "unknown",
            "back_pressure_rate": String(format: "%.4f", latestBackPressureRate)
        ])
    }

    private func observeStoragePressureLocked(
        now: TimeInterval
    ) -> DualCaptureStoragePressureTransition? {
        guard appliedVideoBitsPerSecond > 0,
              now - lastStoragePressureObservationUptime >= 2 else {
            return nil
        }
        lastStoragePressureObservationUptime = now
        let attemptsSinceLastObservation = max(
            0,
            videoAppendAttempts - lastPressureObservationVideoAttempts
        )
        let dropsSinceLastObservation = max(
            0,
            videoBackPressureDrops - lastPressureObservationVideoDrops
        )
        lastPressureObservationVideoAttempts = videoAppendAttempts
        lastPressureObservationVideoDrops = videoBackPressureDrops
        let rate = attemptsSinceLastObservation > 0
            ? Double(dropsSinceLastObservation) / Double(attemptsSinceLastObservation)
            : 0
        latestStorageBackPressureRate = rate
        let transition = storagePressureController.observe(
            requiredBitsPerSecond: storageBudget.requiredBitsPerSecond(
                videoBitsPerSecond: appliedVideoBitsPerSecond
            ),
            safeVideoBitsPerSecond: storageBudget.maximumVideoBitsPerSecond,
            backPressureRate: rate,
            now: now,
            critical: isCriticalResourcePressure()
        )
        if let transition {
            scheduleSegmentAdaptationLocked(for: transition.to)
        }
        return transition
    }

    private func scheduleSegmentAdaptationLocked(
        for state: DualCaptureStoragePressureState
    ) {
        let frontTarget = baseFrontSegmentProfile.map {
            DualCaptureSegmentProfilePlanner.profile(for: state, base: $0)
        }
        let backTarget = baseBackSegmentProfile.map {
            DualCaptureSegmentProfilePlanner.profile(for: state, base: $0)
        }
        var sides = Set<DualCaptureCameraSide>()
        if let frontTarget, frontTarget != frontSegmentProfile {
            sides.insert(.front)
        }
        if let backTarget, backTarget != backSegmentProfile {
            sides.insert(.back)
        }
        if sides.isEmpty {
            pendingSegmentState = nil
            pendingSegmentSides.removeAll()
        } else {
            pendingSegmentState = state
            pendingSegmentSides = sides
        }
    }

    private func waitForGroup(_ group: DispatchGroup, timeout: TimeInterval) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: group.wait(timeout: .now() + timeout) == .success)
            }
        }
    }

    private func finishWriters(_ writers: [AVAssetWriter]) async throws {
        let completed = await RecordingWriterFinishOwner(writers: writers).finish()
        guard completed || writers.allSatisfy({ $0.status == .completed }) else {
            let error = captureErrorFactory("The multi-camera file finalization callback exceeded 30 seconds. The completed recording file is kept.")
            record(error: error, event: "multicam_writer_finish_timed_out")
            throw error
        }
    }

    private struct SideDelivery: Sendable {
        var playable: Bool
        var salvaged = false
        var alignmentSkipped: String?
        var reason: String?
    }

    private static func sideState(failure: Error?, writer: AVAssetWriter?) -> DualCaptureSideDeliveryPolicy.SideState {
        guard failure != nil else { return .healthy }
        return writer?.status == .failed ? .writerFailed : .stoppedWriterWriting
    }

    /// AUDIT1113 (A4): produce one side's movie as far as it can be played. A finished (or early
    /// finished) side is merged and aligned as before; an alignment failure keeps the merged movie
    /// un-aligned. A failed writer's fragmented segment is re-muxed into an ordinary movie. A side
    /// that cannot be played keeps its bytes (segments, or the recovery link) and is reported missing.
    private func deliverSide(
        segments: [URL],
        destination: URL,
        side: DualCaptureCameraSide,
        state: DualCaptureSideDeliveryPolicy.SideState,
        hasWrittenFrames: Bool,
        failedWriterOutput: URL?
    ) async -> SideDelivery {
        guard hasWrittenFrames else {
            // A `.failed` writer has nothing to cancel; its bytes only get the recovery name.
            if let failedWriterOutput { _ = CaptureCallbackDeadline.preservedIncompleteOutput(at: failedWriterOutput) }
            return SideDelivery(playable: false, reason: "no video frame was recorded")
        }
        let action = DualCaptureSideDeliveryPolicy.action(for: state)
        do {
            try await mergeVideoSegments(segments, to: destination, side: side.rawValue,
                                         remuxSingleSegment: action == .salvageFragments)
        } catch {
            // The segments are only removed after a successful merge, so the bytes stay on disk.
            if let failedWriterOutput { _ = CaptureCallbackDeadline.preservedIncompleteOutput(at: failedWriterOutput) }
            record(error: error, event: "multicam_side_delivery_failed", fields: [
                "audit": "AUDIT1113", "side": side.rawValue, "action": "\(action)",
                "segment_count": String(segments.count)
            ])
            return SideDelivery(playable: false, reason: error.localizedDescription)
        }
        var delivery = SideDelivery(playable: true, salvaged: action == .salvageFragments)
        if action == .salvageFragments {
            record("multicam_side_salvaged_from_fragments", fields: [
                "audit": "AUDIT1113", "side": side.rawValue, "segment_count": String(segments.count)
            ])
        }
        do {
            try await alignMovieAudioToVideo(at: destination, side: side.rawValue)
        } catch {
            // DualCaptureSideDeliveryPolicy.alignmentFailureKeepsTake: the finished movie is kept as is.
            delivery.alignmentSkipped = error.localizedDescription
            record(error: error, event: "multicam_audio_alignment_skipped", fields: [
                "audit": "AUDIT1113", "side": side.rawValue, "movie_kept": "true"
            ])
        }
        return delivery
    }

    /// AUDIT1113: `remuxSingleSegment` re-muxes even one segment (instead of moving it), which turns
    /// a failed writer's fragmented file into an ordinary movie that ends at its last fragment.
    public func mergeVideoSegments(
        _ segments: [URL],
        to destination: URL,
        side: String,
        remuxSingleSegment: Bool = false
    ) async throws {
        guard !segments.isEmpty else {
            throw captureErrorFactory("The \(side) segment is missing.")
        }
        try? FileManager.default.removeItem(at: destination)
        if segments.count == 1, !remuxSingleSegment {
            try FileManager.default.moveItem(at: segments[0], to: destination)
            record("multicam_storage_segments_merged", fields: [
                "side": side,
                "segment_count": "1",
                "merge_mode": "move"
            ])
            return
        }

        let composition = AVMutableComposition()
        guard let compositionVideo = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw captureErrorFactory("The \(side) segment merge video track could not be created.")
        }
        var compositionAudio: AVMutableCompositionTrack?
        var cursor = CMTime.zero
        var videoRanges: [(CMTimeRange, CGSize, CGAffineTransform)] = []
        var firstVideoFormatDescription: CMFormatDescription?
        var firstVideoNaturalSize: CGSize?
        var firstVideoTransform: CGAffineTransform?
        var firstVideoFrameRate: Float?
        var maximumVideoFrameRate: Float = 0
        var canPassThroughVideo = true
        for segment in segments {
            let asset = AVURLAsset(url: segment)
            guard let video = try await asset.loadTracks(withMediaType: .video).first else {
                throw captureErrorFactory("The \(side) segment has no video track.")
            }
            let range = try await video.load(.timeRange)
            guard range.duration.isNumeric, range.duration.seconds > 0 else {
                throw captureErrorFactory("The \(side) segment duration is not valid.")
            }
            try compositionVideo.insertTimeRange(range, of: video, at: cursor)
            if let audio = try await asset.loadTracks(withMediaType: .audio).first {
                if compositionAudio == nil {
                    compositionAudio = composition.addMutableTrack(
                        withMediaType: .audio,
                        preferredTrackID: kCMPersistentTrackID_Invalid
                    )
                }
                let audioRange = try await audio.load(.timeRange)
                let videoStartSeconds = range.start.seconds
                let videoEndSeconds = CMTimeRangeGetEnd(range).seconds
                let audioStartSeconds = audioRange.start.seconds
                let audioEndSeconds = CMTimeRangeGetEnd(audioRange).seconds
                guard videoStartSeconds.isFinite,
                      videoEndSeconds.isFinite,
                      audioStartSeconds.isFinite,
                      audioEndSeconds.isFinite,
                      audioEndSeconds > audioStartSeconds else {
                    continue
                }
                let sourceStartSeconds = max(videoStartSeconds, audioStartSeconds)
                let sourceEndSeconds = min(videoEndSeconds, audioEndSeconds)
                if sourceEndSeconds > sourceStartSeconds {
                    let clippedAudioRange = CMTimeRange(
                        start: CMTime(seconds: sourceStartSeconds, preferredTimescale: 600),
                        duration: CMTime(
                            seconds: sourceEndSeconds - sourceStartSeconds,
                            preferredTimescale: 600
                        )
                    )
                    let insertionOffset = CMTime(
                        seconds: max(0, audioStartSeconds - videoStartSeconds),
                        preferredTimescale: 600
                    )
                    try compositionAudio?.insertTimeRange(
                        clippedAudioRange,
                        of: audio,
                        at: cursor + insertionOffset
                    )
                }
            }
            let naturalSize = try await video.load(.naturalSize)
            let preferredTransform = try await video.load(.preferredTransform)
            let frameRate = try await video.load(.nominalFrameRate)
            if frameRate.isFinite, frameRate > 0 {
                maximumVideoFrameRate = max(maximumVideoFrameRate, frameRate)
            }
            if let formatDescription = try await video.load(.formatDescriptions).first {
                if let firstVideoFormatDescription,
                   !CMFormatDescriptionEqual(
                        firstVideoFormatDescription,
                        otherFormatDescription: formatDescription
                    ) {
                    canPassThroughVideo = false
                } else if firstVideoFormatDescription == nil {
                    firstVideoFormatDescription = formatDescription
                }
            } else {
                canPassThroughVideo = false
            }
            if let firstVideoNaturalSize {
                canPassThroughVideo = canPassThroughVideo && naturalSize == firstVideoNaturalSize
            } else {
                firstVideoNaturalSize = naturalSize
            }
            if let firstVideoTransform {
                canPassThroughVideo = canPassThroughVideo && preferredTransform == firstVideoTransform
            } else {
                firstVideoTransform = preferredTransform
            }
            if let firstVideoFrameRate {
                canPassThroughVideo = canPassThroughVideo
                    && abs(frameRate - firstVideoFrameRate) <= 0.001
            } else {
                firstVideoFrameRate = frameRate
            }
            let displayRect = CGRect(origin: .zero, size: naturalSize)
                .applying(preferredTransform)
                .standardized
            guard displayRect.width > 0, displayRect.height > 0 else {
                throw captureErrorFactory("The \(side) segment orientation information is not valid.")
            }
            videoRanges.append((
                CMTimeRange(start: cursor, duration: range.duration),
                displayRect.size,
                preferredTransform
            ))
            cursor = cursor + range.duration
        }

        if canPassThroughVideo, let preferredTransform = firstVideoTransform {
            compositionVideo.preferredTransform = preferredTransform
            if let exporter = AVAssetExportSession(
                asset: composition,
                presetName: AVAssetExportPresetPassthrough
            ) {
                let metadata = side == "front" ? frontMetadataItems([:]) : backMetadataItems([:])
                exporter.metadata = metadata
                do {
                    // REVTOP1027: `export(to:as:)` throws on failure; the deprecated
                    // `status`/`error` reads that followed it are gone.
                    try await exporter.export(to: destination, as: .mov)
                    for segment in segments {
                        try? FileManager.default.removeItem(at: segment)
                    }
                    record("multicam_storage_segments_merged", fields: [
                        "side": side,
                        "segment_count": String(segments.count),
                        "merge_mode": "passthrough",
                        "duration_seconds": String(format: "%.3f", cursor.seconds)
                    ])
                    return
                } catch {
                    try? FileManager.default.removeItem(at: destination)
                    record(error: error, event: "multicam_passthrough_merge_fallback")
                }
            }
            compositionVideo.preferredTransform = .identity
        }

        let renderWidth = max(
            2,
            videoRanges.map { $0.1.width }.max() ?? 2
        )
        let renderHeight = max(
            2,
            videoRanges.map { $0.1.height }.max() ?? 2
        )
        let renderSize = CGSize(
            width: CGFloat(Int(renderWidth.rounded(.up)) & ~1),
            height: CGFloat(Int(renderHeight.rounded(.up)) & ~1)
        )
        // REVTOP1027: iOS 26 `Configuration` values replace the deprecated mutable types. The
        // one layer carries every segment's transform keyframe, as the shared mutable layer did.
        var layerConfiguration = AVVideoCompositionLayerInstruction.Configuration(
            assetTrack: compositionVideo
        )
        for (range, displaySize, preferredTransform) in videoRanges {
            let scale = min(
                renderSize.width / max(displaySize.width, 1),
                renderSize.height / max(displaySize.height, 1)
            )
            let transform = preferredTransform.concatenating(
                CGAffineTransform(scaleX: scale, y: scale)
            ).concatenating(
                CGAffineTransform(
                    translationX: (renderSize.width - displaySize.width * scale) / 2,
                    y: (renderSize.height - displaySize.height * scale) / 2
                )
            )
            layerConfiguration.setTransform(transform, at: range.start)
        }
        let layerInstruction = AVVideoCompositionLayerInstruction(configuration: layerConfiguration)
        let instructions = videoRanges.map { range, _, _ in
            AVVideoCompositionInstruction(configuration: .init(
                layerInstructions: [layerInstruction],
                timeRange: range
            ))
        }
        var compositionConfiguration = AVVideoComposition.Configuration()
        compositionConfiguration.instructions = instructions
        compositionConfiguration.renderSize = renderSize
        compositionConfiguration.frameDuration = maximumVideoFrameRate > 0
            ? CMTime(seconds: 1 / Double(maximumVideoFrameRate), preferredTimescale: 60_000)
            : CMTime(value: 1, timescale: 60)
        let videoComposition = AVVideoComposition(configuration: compositionConfiguration)
        guard let exporter = AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetHighestQuality
        ) else {
            throw captureErrorFactory("The \(side) segment merge exporter could not be created.")
        }
        exporter.videoComposition = videoComposition
        let metadata = side == "front" ? frontMetadataItems([:]) : backMetadataItems([:])
        exporter.metadata = metadata
        try await exporter.export(to: destination, as: .mov)
        for segment in segments {
            try? FileManager.default.removeItem(at: segment)
        }
        record("multicam_storage_segments_merged", fields: [
            "side": side,
            "segment_count": String(segments.count),
            "merge_mode": "composition",
            "duration_seconds": String(format: "%.3f", cursor.seconds),
            "render_width": String(Int(renderSize.width)),
            "render_height": String(Int(renderSize.height))
        ])
    }

    private func alignMovieAudioToVideo(at url: URL, side: String) async throws {
        let asset = AVURLAsset(url: url)
        guard let video = try await asset.loadTracks(withMediaType: .video).first else {
            throw captureErrorFactory("The \(side) video has no video track.")
        }
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard !audioTracks.isEmpty else { return }
        let videoRange = try await video.load(.timeRange)
        let videoStartSeconds = videoRange.start.seconds
        let videoEndSeconds = CMTimeRangeGetEnd(videoRange).seconds
        guard videoRange.start.isNumeric,
              videoRange.duration.isNumeric,
              videoRange.duration.seconds > 0,
              videoStartSeconds.isFinite,
              videoEndSeconds.isFinite else {
            throw captureErrorFactory("The \(side) video track time is not valid.")
        }

        var audioRanges: [(AVAssetTrack, CMTimeRange)] = []
        var longestAudioEndSeconds = -Double.greatestFiniteMagnitude
        for audio in audioTracks {
            let range = try await audio.load(.timeRange)
            let audioStartSeconds = range.start.seconds
            let audioEndSeconds = CMTimeRangeGetEnd(range).seconds
            guard range.start.isNumeric,
                  range.duration.isNumeric,
                  range.duration.seconds > 0,
                  audioStartSeconds.isFinite,
                  audioEndSeconds.isFinite,
                  audioEndSeconds > audioStartSeconds else {
                throw captureErrorFactory("The \(side) audio track time is not valid.")
            }
            audioRanges.append((audio, range))
            longestAudioEndSeconds = max(longestAudioEndSeconds, audioEndSeconds)
        }
        let audioTailSeconds = longestAudioEndSeconds - videoEndSeconds
        guard audioTailSeconds > durationToleranceSeconds else { return }

        let composition = AVMutableComposition()
        guard let compositionVideo = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw captureErrorFactory("The \(side) audio-aligned video track could not be created.")
        }
        try compositionVideo.insertTimeRange(videoRange, of: video, at: .zero)
        compositionVideo.preferredTransform = try await video.load(.preferredTransform)

        var trimmedAudioTrackCount = 0
        for (audio, range) in audioRanges {
            let audioStartSeconds = range.start.seconds
            let audioEndSeconds = CMTimeRangeGetEnd(range).seconds
            let sourceStartSeconds = max(videoStartSeconds, audioStartSeconds)
            let sourceEndSeconds = min(videoEndSeconds, audioEndSeconds)
            guard sourceEndSeconds > sourceStartSeconds else { continue }
            guard let compositionAudio = composition.addMutableTrack(
                withMediaType: .audio,
                preferredTrackID: kCMPersistentTrackID_Invalid
            ) else {
                throw captureErrorFactory("The \(side) audio-aligned track could not be created.")
            }
            let clippedRange = CMTimeRange(
                start: CMTime(seconds: sourceStartSeconds, preferredTimescale: 600),
                duration: CMTime(
                    seconds: sourceEndSeconds - sourceStartSeconds,
                    preferredTimescale: 600
                )
            )
            let insertionTime = CMTime(
                seconds: max(0, audioStartSeconds - videoStartSeconds),
                preferredTimescale: 600
            )
            try compositionAudio.insertTimeRange(
                clippedRange,
                of: audio,
                at: insertionTime
            )
            trimmedAudioTrackCount += 1
        }
        guard trimmedAudioTrackCount > 0 else {
            throw captureErrorFactory("The \(side) audio alignment result is empty.")
        }

        let temporaryURL = url.deletingLastPathComponent().appendingPathComponent(
            ".\(url.deletingPathExtension().lastPathComponent)-aligned-\(UUID().uuidString).mov"
        )
        defer { try? FileManager.default.removeItem(at: temporaryURL) }
        guard let exporter = AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetPassthrough
        ) else {
            throw captureErrorFactory("The \(side) audio alignment exporter could not be created.")
        }
        exporter.metadata = try await asset.load(.metadata)
        try await exporter.export(to: temporaryURL, as: .mov)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: temporaryURL)
        record("multicam_recording_audio_aligned", fields: [
            "side": side,
            "video_end_seconds": String(format: "%.6f", videoEndSeconds),
            "audio_end_seconds": String(format: "%.6f", longestAudioEndSeconds),
            "trimmed_tail_seconds": String(format: "%.6f", audioTailSeconds),
            "trimmed_audio_track_count": String(trimmedAudioTrackCount),
            "export_preset": AVAssetExportPresetPassthrough
        ])
    }

    private func appendConcurrently(
        _ sampleBuffer: CMSampleBuffer,
        to input: AVAssetWriterInput?,
        writerLock: NSLock,
        minimumTimestamp: CMTime? = nil
    ) -> Bool {
        guard let input else { return false }
        writerLock.lock()
        defer { writerLock.unlock() }
        if let minimumTimestamp = minimumTimestamp,
           let timestamp = sampleTimestamp(sampleBuffer),
           timestamp < minimumTimestamp {
            return false
        }
        lock.lock()
        let canAppend = !didFinish && startupError == nil
        lock.unlock()
        guard canAppend else { return false }
        let accepted = input.isReadyForMoreMediaData && input.append(sampleBuffer)
        lock.lock()
        audioAppendAttempts += 1
        if !accepted { audioBackPressureDrops += 1 }
        lock.unlock()
        return accepted
    }

    private func appendVideoIfAtOrAfterEpoch(
        _ sampleBuffer: CMSampleBuffer,
        to input: AVAssetWriterInput?,
        adaptor: AVAssetWriterInputPixelBufferAdaptor?,
        profile: DualCaptureSegmentProfile?,
        epoch: CMTime,
        side: DualCaptureCameraSide
    ) {
        guard let timestamp = sampleTimestamp(sampleBuffer), timestamp >= epoch else { return }
        guard appendVideoLocked(
            sampleBuffer,
            to: input,
            adaptor: adaptor,
            profile: profile
        ) else { return }
        recordAcceptedVideoLocked(side: side, timestamp: timestamp)
    }

    private func recordAcceptedVideoLocked(side: DualCaptureCameraSide, timestamp: CMTime) {
        switch side {
        case .front:
            if frontWrittenFirst == nil { frontWrittenFirst = timestamp }
            frontCount += 1
        case .back:
            if backWrittenFirst == nil { backWrittenFirst = timestamp }
            backCount += 1
        }
    }

    private func sampleTimestamp(_ sampleBuffer: CMSampleBuffer) -> CMTime? {
        let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        return timestamp.isNumeric ? timestamp : nil
    }

    private func videoSettings(
        for format: CMFormatDescription,
        frameRate: Double,
        bitRate: Int,
        prioritizeEncodingSpeed: Bool,
        outputWidth: Int? = nil,
        outputHeight: Int? = nil
    ) -> [String: Any] {
        let dimensions = CMVideoFormatDescriptionGetDimensions(format)
        var compressionProperties: [String: Any] = [
            AVVideoAverageBitRateKey: bitRate,
            AVVideoExpectedSourceFrameRateKey: Int(frameRate.rounded()),
            AVVideoAllowFrameReorderingKey: false,
            kVTCompressionPropertyKey_RealTime as String: true
        ]
        if prioritizeEncodingSpeed {
            compressionProperties[kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality as String] = true
        }
        if hdrEnabled, videoCodec == .hevc {
            compressionProperties[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel
        }
        var settings: [String: Any] = [
            AVVideoCodecKey: videoCodec,
            AVVideoWidthKey: outputWidth ?? Int(dimensions.width),
            AVVideoHeightKey: outputHeight ?? Int(dimensions.height),
            AVVideoCompressionPropertiesKey: compressionProperties
        ]
        settings[AVVideoColorPropertiesKey] = hdrEnabled
            ? [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020
            ]
            : [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        return settings
    }

    private static func videoTransform(
        angle: CGFloat,
        format: CMFormatDescription,
        mirror: Bool = false
    ) -> CGAffineTransform {
        let dimensions = CMVideoFormatDescriptionGetDimensions(format)
        return videoTransform(
            angle: angle,
            width: CGFloat(dimensions.width),
            height: CGFloat(dimensions.height),
            mirror: mirror
        )
    }

    private static func videoTransform(
        angle: CGFloat,
        width: CGFloat,
        height: CGFloat,
        mirror: Bool = false
    ) -> CGAffineTransform {
        switch (Int(angle.rounded()).quotientAndRemainder(dividingBy: 360).remainder, mirror) {
        case (90, false), (-270, false):
            return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: height, ty: 0)
        case (90, true), (-270, true):
            return CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
        case (180, false), (-180, false):
            return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: width, ty: height)
        case (180, true), (-180, true):
            return CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: height)
        case (270, false), (-90, false):
            return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: width)
        case (270, true), (-90, true):
            return CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: height, ty: width)
        case (_, true):
            return CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: width, ty: 0)
        default:
            return .identity
        }
    }

    /// AUDIT1113 (B2): Bluetooth HFP (16/24 kHz mono), 96 kHz interfaces and 3+ channel
    /// microphones made the old fixed settings raise an uncatchable exception in
    /// `AVAssetWriterInput`. `nil` means this file is written without that audio track.
    private func resolvedAudioSettings(
        for format: CMFormatDescription,
        codec: AudioWriterSettingsResolver.Codec,
        writer: AVAssetWriter,
        label: String
    ) -> [String: Any]? {
        let source = AudioWriterSettingsResolver.SourceFormat(formatDescription: format)
        guard let resolution = AudioWriterSettingsResolver.resolve(
            source: source, codec: codec, writer: writer
        ) else {
            record("multicam_audio_writer_settings_unavailable", fields: [
                "writer": label,
                "source_sample_rate": source.map { String($0.sampleRate) } ?? "unknown",
                "source_channels": source.map { String($0.channelCount) } ?? "unknown",
                "result": "recording_without_this_audio_track"
            ])
            return nil
        }
        var fields = resolution.diagnosticFields(source: source)
        fields["writer"] = label
        record("multicam_audio_writer_settings_resolved", fields: fields)
        return resolution.settings
    }
}
