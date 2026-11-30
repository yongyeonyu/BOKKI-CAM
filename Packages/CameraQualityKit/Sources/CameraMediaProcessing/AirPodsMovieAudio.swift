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
            let inserted = try await insertAligned(track, into: target, timeline: timeline,
                outputStartOffset: outputStartOffset, sourceSeconds: duration.seconds / durationMultiplier)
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
        // REVIEW1130 QK-04: a failed export or readback no longer leaves a partial movie behind. A file
        // that was already at `destination` before this call is never removed here.
        let destinationExisted = FileManager.default.fileExists(atPath: destination.path)
        do {
            try await exportNamedMovie(exporter: exporter, destination: destination, writtenRoles: writtenRoles)
        } catch {
            if !destinationExisted { try? FileManager.default.removeItem(at: destination) }
            throw error
        }
        return destination
    }

    private static func exportNamedMovie(exporter: AVAssetExportSession, destination: URL,
                                         writtenRoles: [String]) async throws {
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
    }

    /// Inserts one recorded microphone track into `target`, aligned to the video timeline
    /// (pauses removed, clipped to the video's span). Returns whether any samples overlapped.
    static func insertAligned(_ track: AirPodsAudioJournal.Track, into target: AVMutableCompositionTrack,
                              timeline: [AudioTimelineSegment], outputStartOffset: Double,
                              sourceSeconds: Double) async throws -> Bool {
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
                               span.sourceHostStartTime + sourceSeconds + outputStartOffset - span.outputStartTime)
                guard stop > start else { continue }
                let inputStart = available.start.seconds + start - segment.hostStartSeconds
                let outputStart = span.outputStartTime + start - span.sourceHostStartTime - outputStartOffset
                try target.insertTimeRange(CMTimeRange(start: time(inputStart), duration: time(stop - start)),
                                           of: input, at: time(max(0, outputStart)))
                inserted = true
            }
        }
        return inserted
    }

    /// AIRWAV1019: writes the AirPods microphone alone as a 16-bit PCM WAV that starts at the
    /// video's first frame and lasts as long as the video, so it lines up when both are placed
    /// at zero in an editor. The movie itself is not changed.
    public static func renderAirPodsWAV(video: URL, destination: URL, plan: AirPodsMovieAudioPlan) async throws -> URL {
        if let failure = plan.take.failure { throw RenderError(failure) }
        guard let videoOrigin = plan.videoHostStartSeconds, videoOrigin.isFinite else {
            throw RenderError("The recording has no verified audio/video clock anchor.")
        }
        guard let airPods = plan.take.tracks.first(where: { $0.role == .AirPods }) else {
            throw RenderError("This recording has no AirPods track.")
        }
        let duration = try await AVURLAsset(url: video).load(.duration)
        guard duration.isNumeric, duration.seconds > 0 else {
            throw RenderError("The recorded video has no valid duration.")
        }
        let pauses = plan.take.pauseIntervals.map {
            AudioPauseInterval(hostStartTime: $0.hostStartSeconds, hostEndTime: $0.hostEndSeconds)
        }
        let end = airPods.segments.map { $0.hostStartSeconds + Double($0.frameCount) / $0.sampleRate }
            .filter(\.isFinite).max() ?? videoOrigin
        let timeline = AudioTimelinePolicy.segments(recordingStartHostTime: videoOrigin,
            recordingEndHostTime: max(end, videoOrigin + duration.seconds), pauses: pauses)
        let composition = AVMutableComposition()
        guard let target = composition.addMutableTrack(withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw RenderError("Cannot create the AirPods audio track.")
        }
        guard try await insertAligned(airPods, into: target, timeline: timeline,
                                      outputStartOffset: 0, sourceSeconds: duration.seconds) else {
            throw RenderError("No AirPods samples overlap this video.")
        }
        let sampleRate = airPods.segments.first?.sampleRate ?? 48_000
        try? FileManager.default.removeItem(at: destination)
        let writer = try AVAssetWriter(outputURL: destination, fileType: .wav)
        // AUDIT1113 (B2): the one validated audio writer path. A recorded rate the writer cannot take
        // (zero, non-finite) becomes 48 kHz; the reader resamples to the same settings.
        guard let pcm = AudioWriterSettingsResolver.resolve(
            source: .init(sampleRate: sampleRate, channelCount: 1),
            codec: .linearPCM(bitDepth: 16), writer: writer
        )?.settings else {
            throw RenderError("The AirPods WAV settings are not supported.")
        }
        let reader = try AVAssetReader(asset: composition)
        reader.timeRange = CMTimeRange(start: .zero, duration: duration)
        let output = AVAssetReaderAudioMixOutput(audioTracks: [target], audioSettings: pcm)
        guard reader.canAdd(output) else { throw RenderError("Cannot read the AirPods audio.") }
        reader.add(output)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: pcm)
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else { throw RenderError("Cannot write the AirPods WAV.") }
        writer.add(input)
        // REVIEW1130 QK-02/QK-04: every failure after this point (including cancellation) stops the
        // reader and writer and removes the partial WAV.
        do {
            try await copyWAV(reader: reader, output: output, writer: writer, input: input)
        } catch {
            if reader.status == .reading { reader.cancelReading() }
            if writer.status == .writing { writer.cancelWriting() }
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        return destination
    }

    private static func copyWAV(reader: AVAssetReader, output: AVAssetReaderOutput,
                                writer: AVAssetWriter, input: AVAssetWriterInput) async throws {
        guard reader.startReading(), writer.startWriting() else {
            throw RenderError(reader.error?.localizedDescription ?? writer.error?.localizedDescription
                ?? "Cannot start the AirPods WAV export.")
        }
        writer.startSession(atSourceTime: .zero)
        while let buffer = output.copyNextSampleBuffer() {
            while !input.isReadyForMoreMediaData {
                // A failed or cancelled writer never becomes ready again; stop instead of waiting forever.
                guard writer.status == .writing else {
                    throw RenderError(writer.error?.localizedDescription ?? "AirPods WAV write failed.")
                }
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            guard input.append(buffer) else {
                throw RenderError(writer.error?.localizedDescription ?? "AirPods WAV write failed.")
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard reader.status == .completed, writer.status == .completed else {
            throw RenderError(reader.error?.localizedDescription ?? writer.error?.localizedDescription
                ?? "The AirPods WAV export did not complete.")
        }
    }

    private static func time(_ seconds: Double) -> CMTime {
        CMTime(seconds: seconds, preferredTimescale: 1_000_000)
    }
}
