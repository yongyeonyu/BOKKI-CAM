@preconcurrency import AVFoundation
import CameraContracts
import Foundation

/// Optional journal addition; absent on all pre-AirPods jobs.
public struct AirPodsMovieAudioPlan: Codable, Sendable {
    public let take: AirPodsAudioJournal.Take
    public let videoHostStartSeconds: Double?
    public init(take: AirPodsAudioJournal.Take, videoHostStartSeconds: Double?) {
        self.take = take
        self.videoHostStartSeconds = videoHostStartSeconds
    }

    /// Own copies alongside the durable job; never remove the recoverable source take here.
    public func staged(in directory: URL) throws -> Self {
        let root = directory.appendingPathComponent("microphone-inputs", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var stagedTake = take
        for trackIndex in stagedTake.tracks.indices {
            for segmentIndex in stagedTake.tracks[trackIndex].segments.indices {
                let segment = stagedTake.tracks[trackIndex].segments[segmentIndex]
                let destination = root.appendingPathComponent("track-\(trackIndex)-segment-\(segmentIndex).caf")
                if segment.fileURL.standardizedFileURL != destination.standardizedFileURL {
                    if !FileManager.default.fileExists(atPath: destination.path) {
                        try FileManager.default.copyItem(at: segment.fileURL, to: destination)
                    }
                    let oldSize = try segment.fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize
                    let newSize = try destination.resourceValues(forKeys: [.fileSizeKey]).fileSize
                    guard oldSize == newSize else {
                        throw AirPodsMovieAudio.RenderError("Incomplete staged microphone segment.")
                    }
                }
                stagedTake.tracks[trackIndex].segments[segmentIndex] = .init(
                    fileURL: destination, hostStartSeconds: segment.hostStartSeconds,
                    frameCount: segment.frameCount, sampleRate: segment.sampleRate,
                    inputUID: segment.inputUID, discontinuity: segment.discontinuity)
            }
        }
        return Self(take: stagedTake, videoHostStartSeconds: videoHostStartSeconds)
    }

}

public enum AirPodsMovieAudio {
    public struct RenderError: LocalizedError {
        public let message: String
        public var errorDescription: String? { message }
        init(_ message: String) { self.message = message }
    }
    public static func render(source: URL, destination: URL, plan: AirPodsMovieAudioPlan,
                       outputStartOffset: Double = 0, durationMultiplier: Double = 1) async throws -> URL {
        guard durationMultiplier.isFinite, durationMultiplier > 0 else {
            throw RenderError("Invalid audio timeline scale.")
        }
        if let failure = plan.take.failure { throw RenderError(failure) }
        guard let videoOrigin = plan.videoHostStartSeconds, videoOrigin.isFinite, outputStartOffset.isFinite else {
            throw RenderError("The recording has no verified audio/video clock anchor.")
        }
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration)
        guard duration.isNumeric, duration.seconds > 0 else {
            throw RenderError("The recorded video has no valid duration.")
        }
        let composition = AVMutableComposition()
        let range = CMTimeRange(start: .zero, duration: duration)
        let videos = try await asset.loadTracks(withMediaType: .video)
        guard !videos.isEmpty else { throw RenderError("The recorded video is missing.") }
        for video in videos {
            guard let target = composition.addMutableTrack(withMediaType: .video,
                preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw RenderError("Cannot create the video track.")
            }
            try target.insertTimeRange(range, of: video, at: .zero)
            target.preferredTransform = try await video.load(.preferredTransform)
        }
        let pauses = plan.take.pauseIntervals.map {
            AudioPauseInterval(hostStartTime: $0.hostStartSeconds, hostEndTime: $0.hostEndSeconds)
        }
        let end = plan.take.tracks.flatMap(\.segments).map {
            $0.hostStartSeconds + Double($0.frameCount) / $0.sampleRate
        }.filter(\.isFinite).max() ?? videoOrigin
        let timeline = AudioTimelinePolicy.segments(recordingStartHostTime: videoOrigin,
            recordingEndHostTime: max(end, videoOrigin + duration.seconds / durationMultiplier), pauses: pauses)
        var writtenRoles: [String] = []
        for track in plan.take.tracks {
            guard let target = composition.addMutableTrack(withMediaType: .audio,
                preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw RenderError("Cannot create an independent microphone track.")
            }
            var inserted = false
            for segment in track.segments {
                guard segment.sampleRate.isFinite, segment.sampleRate > 0, segment.frameCount > 0,
                      segment.hostStartSeconds.isFinite else { continue }
                let audio = AVURLAsset(url: segment.fileURL)
                guard let input = try await audio.loadTracks(withMediaType: .audio).first else {
                    throw RenderError("A microphone segment is missing its audio track.")
                }
                let available = try await input.load(.timeRange)
                let segmentEnd = segment.hostStartSeconds + min(Double(segment.frameCount) / segment.sampleRate,
                                                                 available.duration.seconds)
                for span in timeline {
                    let start = max(segment.hostStartSeconds, span.sourceHostStartTime,
                                    span.sourceHostStartTime + outputStartOffset - span.outputStartTime)
                    let stop = min(segmentEnd, span.sourceHostEndTime,
                                   span.sourceHostStartTime + duration.seconds / durationMultiplier + outputStartOffset - span.outputStartTime)
                    guard stop > start else { continue }
                    let inputStart = available.start.seconds + start - segment.hostStartSeconds
                    let outputStart = span.outputStartTime + start - span.sourceHostStartTime - outputStartOffset
                    try target.insertTimeRange(CMTimeRange(start: time(inputStart), duration: time(stop - start)),
                                               of: input, at: time(max(0, outputStart)))
                    inserted = true
                }
            }
            if inserted {
                if durationMultiplier != 1 {
                    target.scaleTimeRange(CMTimeRange(start: .zero,
                        duration: time(duration.seconds / durationMultiplier)), toDuration: duration)
                }
                writtenRoles.append(track.role.rawValue)
            }
            else { composition.removeTrack(target) }
        }
        guard !writtenRoles.isEmpty else {
            throw RenderError("No microphone samples overlap this video; originals are preserved.")
        }
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw RenderError("Cannot create the independent audio track exporter.")
        }
        exporter.metadata = try await asset.load(.metadata)
        exporter.timeRange = range
        try await exporter.export(to: destination, as: .mov)
        let namedMovie = AVMutableMovie(url: destination, options: nil)
        let mutableAudio = namedMovie.tracks(withMediaType: .audio)
        guard mutableAudio.count == writtenRoles.count else {
            throw RenderError("Independent audio track naming failed.")
        }
        for (track, role) in zip(mutableAudio, writtenRoles) {
            let name = AVMutableMetadataItem()
            name.identifier = .quickTimeUserDataTrackName
            name.value = role as NSString
            track.metadata = [name]
        }
        try namedMovie.writeHeader(to: destination, fileType: .mov, options: .addMovieHeaderToDestination)
        let result = AVURLAsset(url: destination)
        let audioTracks = try await result.loadTracks(withMediaType: .audio)
        guard audioTracks.count == writtenRoles.count,
              !(try await result.loadTracks(withMediaType: .video)).isEmpty else {
            throw RenderError("Saved microphone track readback does not match the recorded sources.")
        }
        var names: [String] = []
        for audio in audioTracks {
            let metadata = try await audio.load(.metadata)
            if let item = metadata.first(where: { $0.identifier == .quickTimeUserDataTrackName }),
               let name = try await item.load(.stringValue) { names.append(name) }
        }
        guard names == writtenRoles else {
            throw RenderError("Saved microphone track names do not match the recorded sources.")
        }
        return destination
    }

    private static func time(_ seconds: Double) -> CMTime {
        CMTime(seconds: seconds, preferredTimescale: 1_000_000)
    }
}
