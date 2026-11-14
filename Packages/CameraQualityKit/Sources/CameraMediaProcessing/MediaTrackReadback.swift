@preconcurrency import AVFoundation
import CoreMedia
import Foundation

public struct MediaSampleTimeline: Equatable, Sendable {
    public let sampleCount: Int
    public let firstPresentationSeconds: Double
    public let minimumPresentationSeconds: Double
    public let lastPresentationSeconds: Double
    public let maximumEndSeconds: Double
    public let maximumRegressionSeconds: Double

    public init(
        sampleCount: Int,
        firstPresentationSeconds: Double,
        minimumPresentationSeconds: Double,
        lastPresentationSeconds: Double,
        maximumEndSeconds: Double,
        maximumRegressionSeconds: Double
    ) {
        self.sampleCount = sampleCount
        self.firstPresentationSeconds = firstPresentationSeconds
        self.minimumPresentationSeconds = minimumPresentationSeconds
        self.lastPresentationSeconds = lastPresentationSeconds
        self.maximumEndSeconds = maximumEndSeconds
        self.maximumRegressionSeconds = maximumRegressionSeconds
    }
}

public struct MovieTrackReadback: Equatable, Sendable {
    public let durationSeconds: Double
    public let video: MediaSampleTimeline
    public let audio: [MediaSampleTimeline]

    public init(
        durationSeconds: Double,
        video: MediaSampleTimeline,
        audio: [MediaSampleTimeline]
    ) {
        self.durationSeconds = durationSeconds
        self.video = video
        self.audio = audio
    }

    public var firstAudioPresentationSeconds: Double? {
        audio.map(\.minimumPresentationSeconds).min()
    }

    public var lastAudioEndSeconds: Double? {
        audio.map(\.maximumEndSeconds).max()
    }

    public var audioSampleCount: Int {
        audio.reduce(0) { $0 + $1.sampleCount }
    }

    /// REVTOP1027: the timeline keys shared by every `*_recording_track_readback`
    /// diagnostic (single, dual-aspect and multi-camera). Callers merge in their own
    /// geometry, frame-rate and decode keys.
    public var timelineDiagnosticFields: [String: String] {
        let videoStart = video.minimumPresentationSeconds
        let audioStart = firstAudioPresentationSeconds
        return [
            "duration_seconds": String(durationSeconds),
            "video_sample_count": String(video.sampleCount),
            "audio_sample_count": String(audioSampleCount),
            "audio_track_count": String(audio.count),
            "video_start_seconds": String(format: "%.6f", videoStart),
            "video_last_pts_seconds": String(format: "%.6f", video.lastPresentationSeconds),
            "video_end_seconds": String(format: "%.6f", video.maximumEndSeconds),
            "video_max_pts_regression_ms": String(
                format: "%.3f",
                video.maximumRegressionSeconds * 1_000
            ),
            "audio_start_seconds": audioStart.map { String(format: "%.6f", $0) } ?? "none",
            "audio_end_seconds": lastAudioEndSeconds.map { String(format: "%.6f", $0) } ?? "none",
            "audio_video_start_skew_ms": audioStart.map {
                String(format: "%.3f", abs($0 - videoStart) * 1_000)
            } ?? "none"
        ]
    }
}

public struct MediaTrackSkewEvidence: Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        case start
        case end
    }

    public let label: String
    public let kind: Kind
    public let video: MediaSampleTimeline
    public let audio: [MediaSampleTimeline]
    public let audioStartSeconds: Double
    public let audioEndSeconds: Double
    public let toleranceSeconds: Double

    public init(
        label: String,
        kind: Kind,
        video: MediaSampleTimeline,
        audio: [MediaSampleTimeline],
        audioStartSeconds: Double,
        audioEndSeconds: Double,
        toleranceSeconds: Double
    ) {
        self.label = label
        self.kind = kind
        self.video = video
        self.audio = audio
        self.audioStartSeconds = audioStartSeconds
        self.audioEndSeconds = audioEndSeconds
        self.toleranceSeconds = toleranceSeconds
    }

    public var skewSeconds: Double {
        switch kind {
        case .start:
            abs(audioStartSeconds - video.minimumPresentationSeconds)
        case .end:
            abs(audioEndSeconds - video.maximumEndSeconds)
        }
    }
}

public enum MediaTrackReadbackError: Error, Equatable, LocalizedError, Sendable {
    case missingTrack(kind: TrackKind, label: String)
    case assetLoad(label: String, reason: String)
    case invalidAssetDuration(label: String)
    case invalidTrackTimeRange(label: String)
    case readerSetup(label: String, reason: String)
    case readerStart(label: String, reason: String)
    case invalidSamplePTS(label: String)
    case incompleteReadback(label: String, reason: String)
    case emptyTrack(label: String)
    case sampleStartPTSNotZero(label: String)
    case samplePTSRegression(label: String)
    case videoForwardPTSGap(label: String, gapSeconds: Double, maximumAllowedSeconds: Double)
    case invalidVideoForwardGapLimit(label: String)
    /// `detail` is for the log only (sample and track ends in seconds); the message shown does not carry it.
    case sampleRangeMismatch(label: String, detail: String = "")
    case audioDurationMismatch(label: String)
    case audioVideoSkew(MediaTrackSkewEvidence)

    public enum TrackKind: String, Equatable, Sendable {
        case video
        case audio
    }

    public var errorDescription: String? {
        switch self {
        case .missingTrack(let kind, let label):
            switch kind {
            case .video: "The \(label) has no video track."
            case .audio: "The \(label) has no audio track."
            }
        case .assetLoad(let label, let reason):
            "The \(label) media could not be read: \(reason)"
        case .invalidAssetDuration(let label):
            "The \(label) duration is not valid."
        case .invalidTrackTimeRange(let label):
            "The \(label) track time is not valid."
        case .readerSetup(let label, let reason):
            reason.isEmpty ? "The \(label) sample reader could not be configured." : reason
        case .readerStart(let label, let reason):
            reason.isEmpty ? "The \(label) sample reader could not be started." : reason
        case .invalidSamplePTS(let label):
            "The \(label) sample PTS is not valid."
        case .incompleteReadback(let label, let reason):
            reason.isEmpty ? "The \(label) sample readback did not complete." : reason
        case .emptyTrack(let label):
            "The \(label) has no samples."
        case .sampleStartPTSNotZero(let label):
            "The \(label) sample start PTS is not zero-based."
        case .samplePTSRegression(let label):
            "The \(label) sample PTS went backwards."
        case .videoForwardPTSGap(let label, let gapSeconds, let maximumAllowedSeconds):
            "The \(label) video sample gap or hold time exceeded the allowed range (\(gapSeconds) s > \(maximumAllowedSeconds) s)."
        case .invalidVideoForwardGapLimit(let label):
            "The \(label) video sample gap threshold is not valid."
        case .sampleRangeMismatch(let label, _):
            "The \(label) sample PTS does not match the track range."
        case .audioDurationMismatch(let label):
            "The \(label) does not match the video duration."
        case .audioVideoSkew(let evidence):
            switch evidence.kind {
            case .start: "The \(evidence.label) audio and video start PTS do not match."
            case .end: "The \(evidence.label) audio and video durations do not match."
            }
        }
    }
}

public enum MediaTrackReadback {
    public static let startToleranceSeconds = 0.12
    public static let durationToleranceSeconds = 0.35

    private static let audioRegressionToleranceSeconds = 0.001
    private static let videoRegressionToleranceSeconds = 0.25
    private static let audioUnderrunToleranceSeconds = 2.0

    public static func acceptsAudioEndOverrun(_ endOverrunSeconds: Double) -> Bool {
        endOverrunSeconds > 0
            ? endOverrunSeconds <= durationToleranceSeconds
            : -endOverrunSeconds <= audioUnderrunToleranceSeconds
    }

    public static func validateMovie(
        at url: URL,
        expectsAudio: Bool,
        label: String,
        maximumVideoForwardPTSGapSeconds: Double? = nil,
        lateAudioStartAllowanceSeconds: Double = 0
    ) async throws -> MovieTrackReadback {
        // LATEAUDIO1114: audio that begins after the picture (the microphone path came up late) is still in sync; it
        // has silence at its head. A caller that saves such a take passes how late it accepts. 0 keeps the strict rule.
        let lateAudio = lateAudioStartAllowanceSeconds.isFinite ? max(0, lateAudioStartAllowanceSeconds) : 0
        if let maximumVideoForwardPTSGapSeconds,
           (!maximumVideoForwardPTSGapSeconds.isFinite || maximumVideoForwardPTSGapSeconds < 0) {
            throw MediaTrackReadbackError.invalidVideoForwardGapLimit(label: label)
        }
        let asset = AVURLAsset(url: url)
        let videoTracks: [AVAssetTrack]
        do {
            videoTracks = try await asset.loadTracks(withMediaType: .video)
        } catch {
            throw MediaTrackReadbackError.assetLoad(label: label, reason: error.localizedDescription)
        }
        guard let videoTrack = videoTracks.first else {
            throw MediaTrackReadbackError.missingTrack(kind: .video, label: label)
        }

        let audioTracks: [AVAssetTrack]
        do {
            audioTracks = try await asset.loadTracks(withMediaType: .audio)
        } catch {
            throw MediaTrackReadbackError.assetLoad(label: label, reason: error.localizedDescription)
        }
        guard !expectsAudio || !audioTracks.isEmpty else {
            throw MediaTrackReadbackError.missingTrack(kind: .audio, label: label)
        }

        let duration: CMTime
        do {
            duration = try await asset.load(.duration)
        } catch {
            throw MediaTrackReadbackError.assetLoad(label: label, reason: error.localizedDescription)
        }
        guard duration.isNumeric, duration.seconds.isFinite, duration.seconds > 0 else {
            throw MediaTrackReadbackError.invalidAssetDuration(label: label)
        }

        let videoReadback = try await timeline(
            asset: asset,
            track: videoTrack,
            label: "\(label) video",
            measureForwardGaps: maximumVideoForwardPTSGapSeconds != nil
        )
        let video = videoReadback.timeline
        try validate(
            video,
            label: "\(label) video",
            regressionToleranceSeconds: videoRegressionToleranceSeconds
        )
        if let maximumVideoForwardPTSGapSeconds,
           let maximumForwardGap = videoReadback.maximumForwardGapSeconds,
           maximumForwardGap > maximumVideoForwardPTSGapSeconds {
            throw MediaTrackReadbackError.videoForwardPTSGap(
                label: "\(label) video",
                gapSeconds: maximumForwardGap,
                maximumAllowedSeconds: maximumVideoForwardPTSGapSeconds
            )
        }
        var audio: [MediaSampleTimeline] = []
        for (index, track) in audioTracks.enumerated() {
            let trackReadback = try await timeline(
                asset: asset,
                track: track,
                label: "\(label) audio \(index + 1)",
                lateStartAllowanceSeconds: lateAudio
            )
            let summary = trackReadback.timeline
            try validate(
                summary,
                label: "\(label) audio \(index + 1)",
                regressionToleranceSeconds: audioRegressionToleranceSeconds,
                lateStartAllowanceSeconds: lateAudio
            )
            audio.append(summary)
        }

        if let audioStart = audio.map(\.minimumPresentationSeconds).min() {
            let startSkew = abs(audioStart - video.minimumPresentationSeconds)
            let late = audioStart - video.minimumPresentationSeconds
            guard startSkew <= startToleranceSeconds || (late > 0 && late <= startToleranceSeconds + lateAudio) else {
                throw MediaTrackReadbackError.audioVideoSkew(
                    MediaTrackSkewEvidence(
                        label: label,
                        kind: .start,
                        video: video,
                        audio: audio,
                        audioStartSeconds: audioStart,
                        audioEndSeconds: audio.map(\.maximumEndSeconds).max() ?? audioStart,
                        toleranceSeconds: startToleranceSeconds
                    )
                )
            }
        }
        if let audioEnd = audio.map(\.maximumEndSeconds).max() {
            let endOverrun = audioEnd - video.maximumEndSeconds
            let toleranceSeconds = endOverrun > 0
                ? durationToleranceSeconds
                : audioUnderrunToleranceSeconds
            guard acceptsAudioEndOverrun(endOverrun) else {
                throw MediaTrackReadbackError.audioVideoSkew(
                    MediaTrackSkewEvidence(
                        label: label,
                        kind: .end,
                        video: video,
                        audio: audio,
                        audioStartSeconds: audio.map(\.minimumPresentationSeconds).min() ?? audioEnd,
                        audioEndSeconds: audioEnd,
                        toleranceSeconds: toleranceSeconds
                    )
                )
            }
        }
        return MovieTrackReadback(
            durationSeconds: duration.seconds,
            video: video,
            audio: audio
        )
    }

    public static func validateAudio(
        at url: URL,
        expectedDurationSeconds: Double,
        label: String
    ) async throws -> MediaSampleTimeline {
        let asset = AVURLAsset(url: url)
        let audioTracks: [AVAssetTrack]
        do {
            audioTracks = try await asset.loadTracks(withMediaType: .audio)
        } catch {
            throw MediaTrackReadbackError.assetLoad(label: label, reason: error.localizedDescription)
        }
        guard let track = audioTracks.first else {
            throw MediaTrackReadbackError.missingTrack(kind: .audio, label: label)
        }
        let duration: CMTime
        do {
            duration = try await asset.load(.duration)
        } catch {
            throw MediaTrackReadbackError.assetLoad(label: label, reason: error.localizedDescription)
        }
        guard duration.isNumeric, duration.seconds.isFinite, duration.seconds > 0 else {
            throw MediaTrackReadbackError.invalidAssetDuration(label: label)
        }
        let trackReadback = try await timeline(asset: asset, track: track, label: label)
        let summary = trackReadback.timeline
        try validate(
            summary,
            label: label,
            regressionToleranceSeconds: audioRegressionToleranceSeconds
        )
        guard abs(summary.maximumEndSeconds - expectedDurationSeconds) <= durationToleranceSeconds else {
            throw MediaTrackReadbackError.audioDurationMismatch(label: label)
        }
        return summary
    }

    private struct TimelineReadback {
        let timeline: MediaSampleTimeline
        let maximumForwardGapSeconds: Double?
    }

    /// The same timeline as the reader pass, stepped through the sample table in decode order.
    /// Nil when the track has no cursors or the table does not fit the track's time range.
    private static func sampleTableTimeline(
        track: AVAssetTrack, timeRange: CMTimeRange, measureForwardGaps: Bool,
        startToleranceSeconds: Double, durationToleranceSeconds: Double, fileSize: Int64?
    ) async -> TimelineReadback? {
        guard (try? await track.load(.canProvideSampleCursors)) == true,
              let cursor = track.makeSampleCursorAtFirstSampleInDecodeOrder() else { return nil }
        var sampleCount = 0
        var first = 0.0
        var minimum = Double.greatestFiniteMagnitude
        var last = 0.0
        var maximumEnd = -Double.greatestFiniteMagnitude
        var previous: Double?
        var maximumRegression = 0.0
        var sampleIntervals: [(startSeconds: Double, endSeconds: Double)] = []
        repeat {
            // A table pointing past the end of the file means lost media: the full read below reports it.
            if let fileSize {
                let storage = cursor.currentChunkStorageRange
                guard storage.offset < 0 || storage.offset + storage.length <= fileSize else { return nil }
            }
            let presentationTime = cursor.presentationTimeStamp
            guard presentationTime.isNumeric, presentationTime.seconds.isFinite else { return nil }
            let presentationSeconds = presentationTime.seconds
            if sampleCount == 0 { first = presentationSeconds }
            minimum = min(minimum, presentationSeconds)
            if let previous { maximumRegression = max(maximumRegression, previous - presentationSeconds) }
            previous = presentationSeconds
            last = presentationSeconds
            let duration = cursor.currentSampleDuration
            let endSeconds = duration.isNumeric && duration.seconds.isFinite
                ? presentationSeconds + max(0, duration.seconds)
                : presentationSeconds
            maximumEnd = max(maximumEnd, endSeconds)
            if measureForwardGaps { sampleIntervals.append((presentationSeconds, endSeconds)) }
            sampleCount += 1
        } while cursor.stepInDecodeOrder(byCount: 1) == 1
        guard sampleCount > 0,
              abs(minimum - timeRange.start.seconds) <= startToleranceSeconds,
              abs(maximumEnd - CMTimeRangeGetEnd(timeRange).seconds) <= durationToleranceSeconds else { return nil }
        return TimelineReadback(
            timeline: MediaSampleTimeline(
                sampleCount: sampleCount, firstPresentationSeconds: first, minimumPresentationSeconds: minimum,
                lastPresentationSeconds: last, maximumEndSeconds: maximumEnd, maximumRegressionSeconds: maximumRegression
            ),
            maximumForwardGapSeconds: measureForwardGaps ? maximumForwardPTSGapSeconds(for: sampleIntervals) : nil
        )
    }

    private static func timeline(
        asset: AVAsset,
        track: AVAssetTrack,
        label: String,
        measureForwardGaps: Bool = false,
        lateStartAllowanceSeconds: Double = 0
    ) async throws -> TimelineReadback {
        let timeRange: CMTimeRange
        do {
            timeRange = try await track.load(.timeRange)
        } catch {
            throw MediaTrackReadbackError.assetLoad(label: label, reason: error.localizedDescription)
        }
        guard timeRange.start.isNumeric,
              timeRange.duration.isNumeric,
              timeRange.start.seconds.isFinite,
              timeRange.duration.seconds.isFinite,
              timeRange.duration.seconds > 0 else {
            throw MediaTrackReadbackError.invalidTrackTimeRange(label: label)
        }

        // SAVEHW1101 (user: saving is slow): the sample table holds every timestamp, so a take is
        // checked without reading its media. The full read grew with take length (5–6 s for 10
        // minutes of 4K). Tables that do not line up with the track go through the full read below.
        // Audio stays on the reader: it is small, and the reader applies the AAC trim the table lacks.
        if track.mediaType == .video, let fromTable = await sampleTableTimeline(
            track: track, timeRange: timeRange, measureForwardGaps: measureForwardGaps,
            startToleranceSeconds: startToleranceSeconds, durationToleranceSeconds: durationToleranceSeconds,
            fileSize: (asset as? AVURLAsset).flatMap { asset in
                (try? FileManager.default.attributesOfItem(atPath: asset.url.path))?[.size] as? Int64
            }
        ) {
            return fromTable
        }

        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            throw MediaTrackReadbackError.readerSetup(label: label, reason: error.localizedDescription)
        }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw MediaTrackReadbackError.readerSetup(label: label, reason: "")
        }
        reader.add(output)
        guard reader.startReading() else {
            throw MediaTrackReadbackError.readerStart(
                label: label,
                reason: reader.error?.localizedDescription ?? ""
            )
        }

        var sampleCount = 0
        var first = 0.0
        var minimum = Double.greatestFiniteMagnitude
        var last = 0.0
        var maximumEnd = -Double.greatestFiniteMagnitude
        var previous: Double?
        var maximumRegression = 0.0
        var sampleIntervals: [(startSeconds: Double, endSeconds: Double)] = []
        while let sample = output.copyNextSampleBuffer() {
            guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
            let presentationTime = CMSampleBufferGetOutputPresentationTimeStamp(sample)
            guard presentationTime.isNumeric, presentationTime.seconds.isFinite else {
                reader.cancelReading()
                throw MediaTrackReadbackError.invalidSamplePTS(label: label)
            }
            let presentationSeconds = presentationTime.seconds
            if sampleCount == 0 { first = presentationSeconds }
            minimum = min(minimum, presentationSeconds)
            if let previous {
                maximumRegression = max(maximumRegression, previous - presentationSeconds)
            }
            previous = presentationSeconds
            last = presentationSeconds
            let sampleDuration = CMSampleBufferGetOutputDuration(sample)
            let endSeconds = sampleDuration.isNumeric && sampleDuration.seconds.isFinite
                ? presentationSeconds + max(0, sampleDuration.seconds)
                : presentationSeconds
            maximumEnd = max(maximumEnd, endSeconds)
            if measureForwardGaps {
                sampleIntervals.append((startSeconds: presentationSeconds, endSeconds: endSeconds))
            }
            sampleCount += 1
        }
        guard reader.status == .completed else {
            throw MediaTrackReadbackError.incompleteReadback(
                label: label,
                reason: reader.error?.localizedDescription ?? ""
            )
        }
        guard sampleCount > 0 else {
            throw MediaTrackReadbackError.emptyTrack(label: label)
        }

        let trackStart = timeRange.start.seconds
        let trackEnd = CMTimeRangeGetEnd(timeRange).seconds
        let lateStart = minimum - trackStart
        guard abs(lateStart) <= startToleranceSeconds
                || (lateStart > 0 && lateStart <= startToleranceSeconds + lateStartAllowanceSeconds),
              abs(maximumEnd - trackEnd) <= durationToleranceSeconds else {
            throw MediaTrackReadbackError.sampleRangeMismatch(
                label: label,
                detail: String(format: "samples=%d first=%.4f last_end=%.4f track_start=%.4f track_end=%.4f", sampleCount,
                               minimum, maximumEnd, trackStart, trackEnd))
        }
        return TimelineReadback(
            timeline: MediaSampleTimeline(
                sampleCount: sampleCount,
                firstPresentationSeconds: first,
                minimumPresentationSeconds: minimum,
                lastPresentationSeconds: last,
                maximumEndSeconds: maximumEnd,
                maximumRegressionSeconds: maximumRegression
            ),
            maximumForwardGapSeconds: measureForwardGaps
                ? maximumForwardPTSGapSeconds(for: sampleIntervals)
                : nil
        )
    }

    // Sort by presentation time to ignore decode-order reordering. Measure
    // both the distance between distinct PTS values and each sample's hold
    // duration so a long encoded still frame cannot hide a missing interval.
    static func maximumForwardPTSGapSeconds(
        for intervals: [(startSeconds: Double, endSeconds: Double)]
    ) -> Double {
        let ordered = intervals.sorted { lhs, rhs in
            if lhs.startSeconds == rhs.startSeconds {
                return lhs.endSeconds < rhs.endSeconds
            }
            return lhs.startSeconds < rhs.startSeconds
        }
        var previousDistinctPTS: Double?
        var maximumAdjacentPTSInterval = 0.0
        var maximumSampleHoldDuration = 0.0
        for interval in ordered {
            maximumSampleHoldDuration = max(
                maximumSampleHoldDuration,
                max(0, interval.endSeconds - interval.startSeconds)
            )
            if let previousDistinctPTS, interval.startSeconds > previousDistinctPTS {
                maximumAdjacentPTSInterval = max(
                    maximumAdjacentPTSInterval,
                    interval.startSeconds - previousDistinctPTS
                )
            }
            if previousDistinctPTS.map({ interval.startSeconds > $0 }) ?? true {
                previousDistinctPTS = interval.startSeconds
            }
        }
        return max(maximumAdjacentPTSInterval, maximumSampleHoldDuration)
    }

    private static func validate(
        _ timeline: MediaSampleTimeline,
        label: String,
        regressionToleranceSeconds: Double,
        lateStartAllowanceSeconds: Double = 0
    ) throws {
        let start = timeline.minimumPresentationSeconds
        guard abs(start) <= startToleranceSeconds
                || (start > 0 && start <= startToleranceSeconds + lateStartAllowanceSeconds) else {
            throw MediaTrackReadbackError.sampleStartPTSNotZero(label: label)
        }
        guard timeline.maximumRegressionSeconds <= regressionToleranceSeconds else {
            throw MediaTrackReadbackError.samplePTSRegression(label: label)
        }
    }
}
