@preconcurrency import AVFoundation
import Foundation

/// PIPBG1003A: replace provisional live audio with the complete microphone mix
/// while retaining compressed video packets, resolution, codec and HDR tags.
public enum VideoAudioPassthroughMuxer {
    public struct MuxError: LocalizedError, Sendable {
        public let message: String
        public var errorDescription: String? { message }
        public init(_ message: String) { self.message = message }
    }

    public static func replaceAudio(videoURL: URL, audioURL: URL, destination: URL,
                                    videoStartSeconds: Double = 0, audioStartSeconds: Double = 0,
                                    audioOffsetSeconds: Double = 0) async throws -> URL {
        try Task.checkCancellation()
        guard videoStartSeconds.isFinite, audioStartSeconds.isFinite,
              audioOffsetSeconds.isFinite, videoStartSeconds >= 0,
              audioStartSeconds >= 0, audioOffsetSeconds >= 0 else {
            throw MuxError("Invalid synchronized mux offset")
        }
        let videoAsset = AVURLAsset(url: videoURL), audioAsset = AVURLAsset(url: audioURL)
        let videoTracks = try await videoAsset.loadTracks(withMediaType: .video)
        let audioTracks = try await audioAsset.loadTracks(withMediaType: .audio)
        guard !videoTracks.isEmpty, !audioTracks.isEmpty else {
            throw MuxError("No synchronized video/audio overlap; originals retained")
        }
        func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 60_000) }
        let composition = AVMutableComposition()
        var outputDuration = 0.0
        for track in videoTracks {
            let range = try await track.load(.timeRange)
            guard range.isValid, range.start.isNumeric, range.duration.isNumeric else {
                throw MuxError("Video track has an invalid time range")
            }
            let rangeStart = range.start.seconds
            let rangeEnd = rangeStart + range.duration.seconds
            let sourceStart = max(videoStartSeconds, rangeStart)
            let sourceEnd = rangeEnd
            let destinationStart = sourceStart - videoStartSeconds
            let duration = sourceEnd - sourceStart
            guard duration.isFinite, duration > 0 else {
                throw MuxError("Video track does not overlap requested source range")
            }
            guard let target = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw MuxError("Cannot add passthrough video") }
            target.preferredTransform = try await track.load(.preferredTransform)
            try target.insertTimeRange(
                CMTimeRange(start: time(sourceStart), duration: time(duration)),
                of: track,
                at: time(destinationStart)
            )
            outputDuration = max(outputDuration, destinationStart + duration)
        }
        guard outputDuration.isFinite, outputDuration > 0 else {
            throw MuxError("No video frames in the requested source range")
        }

        var insertedAudioTrackCount = 0
        for track in audioTracks {
            let range = try await track.load(.timeRange)
            guard range.isValid, range.start.isNumeric, range.duration.isNumeric else {
                throw MuxError("Audio track has an invalid time range")
            }
            // `audioStartSeconds` is a trim point in the audio asset's timeline.
            // The audio destination offset is independent: a positive offset leaves
            // leading silence while preserving the complete video timeline.
            let requestedEnd = audioStartSeconds + max(0, outputDuration - audioOffsetSeconds)
            let sourceStart = max(audioStartSeconds, range.start.seconds)
            let sourceEnd = min(range.start.seconds + range.duration.seconds, requestedEnd)
            let duration = sourceEnd - sourceStart
            guard duration.isFinite, duration > 0 else { continue }
            guard let target = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw MuxError("Cannot add complete microphone mix") }
            let destinationStart = audioOffsetSeconds + (sourceStart - audioStartSeconds)
            try target.insertTimeRange(
                CMTimeRange(start: time(sourceStart), duration: time(duration)),
                of: track,
                at: time(destinationStart)
            )
            insertedAudioTrackCount += 1
        }
        guard insertedAudioTrackCount > 0 else {
            throw MuxError("No final-mix audio samples overlap the video timeline")
        }
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else { throw MuxError("Cannot create passthrough mux") }
        exporter.metadata = try await videoAsset.load(.metadata)
        exporter.timeRange = CMTimeRange(start: .zero, duration: time(outputDuration))
        do {
            // REVTOP1027: the export session is used from both closures by design; the box says so.
            let exporterBox = ExportSessionBox(exporter)
            try await withTaskCancellationHandler(operation: { @Sendable in
                try await exporterBox.value.export(to: destination, as: .mov)
                try Task.checkCancellation()
            }, onCancel: { exporterBox.value.cancelExport() })
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        return destination
    }
}

/// REVTOP1027: lets the cancellation handler reach the same export session as the operation.
private struct ExportSessionBox: @unchecked Sendable {
    let value: AVAssetExportSession
    init(_ value: AVAssetExportSession) { self.value = value }
}
