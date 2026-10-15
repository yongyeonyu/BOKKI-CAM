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
    case sampleRangeMismatch(label: String)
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
            case .video: "\(label) 영상 트랙이 없습니다."
            case .audio: "\(label) 오디오 트랙이 없습니다."
            }
        case .assetLoad(let label, let reason):
            "\(label) 미디어를 읽을 수 없습니다: \(reason)"
        case .invalidAssetDuration(let label):
            "\(label) 재생 시간이 유효하지 않습니다."
        case .invalidTrackTimeRange(let label):
            "\(label) 트랙 시간이 유효하지 않습니다."
        case .readerSetup(let label, let reason):
            reason.isEmpty ? "\(label) sample reader를 구성할 수 없습니다." : reason
        case .readerStart(let label, let reason):
            reason.isEmpty ? "\(label) sample reader를 시작할 수 없습니다." : reason
        case .invalidSamplePTS(let label):
            "\(label) sample PTS가 유효하지 않습니다."
        case .incompleteReadback(let label, let reason):
            reason.isEmpty ? "\(label) sample readback이 완료되지 않았습니다." : reason
        case .emptyTrack(let label):
            "\(label) sample이 없습니다."
        case .sampleStartPTSNotZero(let label):
            "\(label) sample 시작 PTS가 0 기준이 아닙니다."
        case .samplePTSRegression(let label):
            "\(label) sample PTS가 역행했습니다."
        case .videoForwardPTSGap(let label, let gapSeconds, let maximumAllowedSeconds):
            "\(label) 영상 sample 간격 또는 hold 시간이 허용 범위를 넘었습니다 (\(gapSeconds)초 > \(maximumAllowedSeconds)초)."
        case .invalidVideoForwardGapLimit(let label):
            "\(label) 영상 sample 간격 기준이 유효하지 않습니다."
        case .sampleRangeMismatch(let label):
            "\(label) sample PTS와 트랙 범위가 일치하지 않습니다."
        case .audioDurationMismatch(let label):
            "\(label)와 영상 길이가 일치하지 않습니다."
        case .audioVideoSkew(let evidence):
            switch evidence.kind {
            case .start: "\(evidence.label) 오디오와 영상 시작 PTS가 일치하지 않습니다."
            case .end: "\(evidence.label) 오디오와 영상 길이가 일치하지 않습니다."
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
        maximumVideoForwardPTSGapSeconds: Double? = nil
    ) async throws -> MovieTrackReadback {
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
            label: "\(label) 영상",
            measureForwardGaps: maximumVideoForwardPTSGapSeconds != nil
        )
        let video = videoReadback.timeline
        try validate(
            video,
            label: "\(label) 영상",
            regressionToleranceSeconds: videoRegressionToleranceSeconds
        )
        if let maximumVideoForwardPTSGapSeconds,
           let maximumForwardGap = videoReadback.maximumForwardGapSeconds,
           maximumForwardGap > maximumVideoForwardPTSGapSeconds {
            throw MediaTrackReadbackError.videoForwardPTSGap(
                label: "\(label) 영상",
                gapSeconds: maximumForwardGap,
                maximumAllowedSeconds: maximumVideoForwardPTSGapSeconds
            )
        }
        var audio: [MediaSampleTimeline] = []
        for (index, track) in audioTracks.enumerated() {
            let trackReadback = try await timeline(
                asset: asset,
                track: track,
                label: "\(label) 오디오 \(index + 1)"
            )
            let summary = trackReadback.timeline
            try validate(
                summary,
                label: "\(label) 오디오 \(index + 1)",
                regressionToleranceSeconds: audioRegressionToleranceSeconds
            )
            audio.append(summary)
        }

        if let audioStart = audio.map(\.minimumPresentationSeconds).min() {
            let startSkew = abs(audioStart - video.minimumPresentationSeconds)
            guard startSkew <= startToleranceSeconds else {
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

    private static func timeline(
        asset: AVAsset,
        track: AVAssetTrack,
        label: String,
        measureForwardGaps: Bool = false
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
        guard abs(minimum - trackStart) <= startToleranceSeconds,
              abs(maximumEnd - trackEnd) <= durationToleranceSeconds else {
            throw MediaTrackReadbackError.sampleRangeMismatch(label: label)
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
        regressionToleranceSeconds: Double
    ) throws {
        guard abs(timeline.minimumPresentationSeconds) <= startToleranceSeconds else {
            throw MediaTrackReadbackError.sampleStartPTSNotZero(label: label)
        }
        guard timeline.maximumRegressionSeconds <= regressionToleranceSeconds else {
            throw MediaTrackReadbackError.samplePTSRegression(label: label)
        }
    }
}
