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

// REFACTOR1117: finishing each side, merging rotated segments and trimming the audio tail, moved unchanged
// out of DualCaptureRecordingCoordinator.swift.
extension DualCaptureRecordingCoordinator {
    func waitForGroup(_ group: DispatchGroup, timeout: TimeInterval) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: group.wait(timeout: .now() + timeout) == .success)
            }
        }
    }

    func finishWriters(_ writers: [AVAssetWriter]) async throws {
        let completed = await RecordingWriterFinishOwner(writers: writers).finish()
        guard completed || writers.allSatisfy({ $0.status == .completed }) else {
            let error = captureErrorFactory("The multi-camera file finalization callback exceeded 30 seconds. The completed recording file is kept.")
            record(error: error, event: "multicam_writer_finish_timed_out")
            throw error
        }
    }

    struct SideDelivery: Sendable {
        var playable: Bool
        var salvaged = false
        var alignmentSkipped: String?
        var reason: String?
    }

    static func sideState(failure: Error?, writer: AVAssetWriter?) -> DualCaptureSideDeliveryPolicy.SideState {
        guard failure != nil else { return .healthy }
        return writer?.status == .failed ? .writerFailed : .stoppedWriterWriting
    }

    /// AUDIT1113 (A4): produce one side's movie as far as it can be played. A finished (or early
    /// finished) side is merged and aligned as before; an alignment failure keeps the merged movie
    /// un-aligned. A failed writer's fragmented segment is re-muxed into an ordinary movie. A side
    /// that cannot be played keeps its bytes (segments, or the recovery link) and is reported missing.
    func deliverSide(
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
}
