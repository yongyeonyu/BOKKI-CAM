// STRUCT1101: the one recording readback used by single-camera and multicam.
//
// Before this file the two services each had a `validate…TrackReadback` with a different algorithm.
// The stricter checks of both are kept: the multicam checks (non-empty file, decoded image at ~10% of
// the take with a zero-time fallback) and the common track-timeline/geometry validation. The
// internal forward PTS gap (MCFRZ1015A) is a parameter: multicam passes 1 s; single-camera passes none
// until a device run shows real takes stay inside it. The single-camera first-frame AVAssetReader
// decode is replaced by the image-generator decode, which decodes a real frame through the display
// transform.
import AVFoundation
import CameraMediaProcessing
import Foundation

enum RecordingReadbackVerifier {
    struct Result {
        let fileBytes: Int64
        let timeline: MovieTrackReadback
        let geometry: MediaTrackGeometry
        let nominalFrameRate: Float
        let estimatedDataRate: Float
        let measuredFrameRate: Double
        let videoDecode: Bool
    }

    /// Internal video hole limit. Multicam takes use 1 s (MCFRZ1015A). Single-camera takes keep no
    /// limit for now: a 1 s limit there is stricter than before and is not yet device-verified, and
    /// time-lapse takes are sparse by design.
    static let multiCamForwardGapLimitSeconds: Double? = 1
    static let singleCameraForwardGapLimitSeconds: Double? = nil
    /// LATEAUDIO1114 (QA 11/14, iPhone 11 Pro): the first plain Video take after launch had audio starting 0.48 s
    /// after the picture and was reported as "Capture failed". Such a take is saved; its head is silent.
    static let singleCameraLateAudioStartAllowanceSeconds = 1.5

    static func verify(
        at url: URL,
        label: String,
        expectsAudio: Bool,
        maximumVideoForwardPTSGapSeconds: Double?,
        lateAudioStartAllowanceSeconds: Double = 0
    ) async throws -> Result {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let fileSize = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        guard fileSize > 0 else {
            throw CaptureError.captureFailed("The \(label) video file is empty.")
        }
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw CaptureError.captureFailed("The \(label) video has no video track.")
        }
        let timeline = try await MediaTrackReadback.validateMovie(
            at: url,
            expectsAudio: expectsAudio,
            label: label,
            maximumVideoForwardPTSGapSeconds: maximumVideoForwardPTSGapSeconds,
            lateAudioStartAllowanceSeconds: lateAudioStartAllowanceSeconds
        )
        let videoDecode = try await validateVideoFrameDecode(at: url, durationSeconds: timeline.durationSeconds)
        async let naturalSize = track.load(.naturalSize)
        async let transform = track.load(.preferredTransform)
        async let frameRate = track.load(.nominalFrameRate)
        async let dataRate = track.load(.estimatedDataRate)
        let values = try await (naturalSize, transform, frameRate, dataRate)
        let geometry = try MediaTrackGeometryValidator.validate(
            naturalSize: values.0,
            preferredTransform: values.1
        )
        let measuredDuration = max(
            timeline.video.maximumEndSeconds - timeline.video.minimumPresentationSeconds,
            0
        )
        let measuredFrameRate = measuredDuration > 0
            ? Double(timeline.video.sampleCount) / measuredDuration
            : 0
        return Result(
            fileBytes: fileSize,
            timeline: timeline,
            geometry: geometry,
            nominalFrameRate: values.2,
            estimatedDataRate: values.3,
            measuredFrameRate: measuredFrameRate,
            videoDecode: videoDecode
        )
    }

    static func validateVideoFrameDecode(at url: URL, durationSeconds: Double) async throws -> Bool {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let previewSeconds = durationSeconds.isFinite
            ? min(max(durationSeconds * 0.1, 0.05), 0.5)
            : 0
        do {
            _ = try await generator.image(
                at: CMTime(seconds: previewSeconds, preferredTimescale: 600)
            )
            return true
        } catch {
            _ = try await generator.image(at: .zero)
            return true
        }
    }

    static func failureFields(at url: URL) async -> [String: String] {
        var fields: [String: String] = [
            "file_exists": String(FileManager.default.fileExists(atPath: url.path))
        ]
        if let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
           let fileSize = attributes[.size] as? NSNumber {
            fields["file_bytes"] = String(fileSize.int64Value)
        }
        let asset = AVURLAsset(url: url)
        if let duration = try? await asset.load(.duration), duration.isNumeric,
           duration.seconds.isFinite {
            fields["file_duration_seconds"] = String(format: "%.6f", duration.seconds)
        }
        guard let videoTracks = try? await asset.loadTracks(withMediaType: .video),
              let video = videoTracks.first,
              let videoRange = try? await video.load(.timeRange),
              videoRange.start.isNumeric,
              videoRange.duration.isNumeric else {
            return fields
        }
        let videoEndSeconds = CMTimeRangeGetEnd(videoRange).seconds
        fields["video_track_start_seconds"] = String(
            format: "%.6f",
            videoRange.start.seconds
        )
        fields["video_track_end_seconds"] = String(format: "%.6f", videoEndSeconds)
        guard let audioTracks = try? await asset.loadTracks(withMediaType: .audio) else {
            return fields
        }
        var longestAudioEndSeconds: Double?
        for audio in audioTracks {
            guard let range = try? await audio.load(.timeRange),
                  range.start.isNumeric,
                  range.duration.isNumeric else { continue }
            let endSeconds = CMTimeRangeGetEnd(range).seconds
            guard endSeconds.isFinite else { continue }
            longestAudioEndSeconds = max(longestAudioEndSeconds ?? endSeconds, endSeconds)
        }
        if let longestAudioEndSeconds {
            fields["audio_track_end_seconds"] = String(
                format: "%.6f",
                longestAudioEndSeconds
            )
            fields["audio_video_end_skew_ms"] = String(
                format: "%.3f",
                abs(longestAudioEndSeconds - videoEndSeconds) * 1_000
            )
        }
        return fields
    }
}
