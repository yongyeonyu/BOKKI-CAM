#if SHOTGUIDE_RECORDING_ACCEPTANCE
@preconcurrency import AVFoundation
@preconcurrency import Photos
import Foundation
import ImageIO
import CoreGraphics
import CoreMedia
import AudioToolbox

/// Read back exact Photos identifiers without exporting their resources into
/// the app container. Intended only for explicitly launched device acceptance.
internal enum CameraLongRunAssetValidation {
    private static let requestTimeout: Duration = .seconds(120)
    /// `-camera.validation.thumbnailSide 2048` exports larger pictures, to look at a saved result (e.g. a big merge; up to 12000 for a full-size merge, PHOTORES1119).
    private static let thumbnailSide: Int = {
        let asked = UserDefaults.standard.integer(forKey: "camera.validation.thumbnailSide")
        return asked >= 64 ? min(asked, 12000) : 320
    }()
    private static let videoThumbnailCount = 6

    static func validate(identifiers: [String], expectsAudio: Bool,
                         thumbnailDirectory: URL? = nil) async throws -> [[String: String]] {
        try Task.checkCancellation()
        let unique = Array(Set(identifiers)).sorted()
        guard !unique.isEmpty else {
            throw validationError("identifier_list_invalid", "At least one exact Photos identifier is required")
        }
        try requireReadWriteAccess()
        let task = Task.detached(priority: .utility) {
            try Task.checkCancellation()
            let fetched = PHAsset.fetchAssets(withLocalIdentifiers: unique, options: nil)
            guard fetched.count == unique.count else {
                throw validationError("asset_fetch_count_mismatch",
                    "Requested \(unique.count) exact Photos IDs; fetched \(fetched.count)")
            }
            var rows: [[String: String]] = []
            rows.reserveCapacity(unique.count)
            let thumbnailRun = UUID().uuidString
            if let thumbnailDirectory {
                try FileManager.default.createDirectory(at: thumbnailDirectory, withIntermediateDirectories: true)
            }
            for (index, identifier) in unique.enumerated() {
                try Task.checkCancellation()
                guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject,
                      asset.localIdentifier == identifier else {
                    throw validationError("asset_missing", "Exact Photos identifier did not resolve: \(identifier)")
                }
                let resources = PHAssetResource.assetResources(for: asset)
                guard resources.allSatisfy({ $0.assetLocalIdentifier == identifier }) else {
                    throw validationError("resource_identifier_mismatch", "Resource does not belong to requested asset")
                }
                if asset.mediaType == .video {
                    // Photos can need a moment after a file is added; this tells that apart from a bad file.
                    var attempt = 0
                    while true {
                        do {
                            rows.append(try await validateVideo(asset: asset, resources: resources,
                        expectsAudio: expectsAudio, thumbnailDirectory: thumbnailDirectory,
                        thumbnailStem: "\(thumbnailRun)-asset-\(index)"))
                            break
                        } catch let failure as NSError where failure.domain == AVFoundationErrorDomain && attempt < 3 {
                            attempt += 1
                            CameraDiagnostics.shared.record("video_photos_validation_retry", fields: [
                                "attempt": String(attempt), "code": String(failure.code), "name": resources.first?.originalFilename ?? ""
                            ])
                            if attempt == 1, let resource = resources.first(where: { $0.type == .video }), let thumbnailDirectory {
                                let copy = thumbnailDirectory.deletingLastPathComponent().deletingLastPathComponent()
                                    .appendingPathComponent("validation-failed.mov")
                                try? FileManager.default.removeItem(at: copy)
                                try? await PHAssetResourceManager.default().writeData(for: resource, toFile: copy, options: nil)
                            }
                            try await Task.sleep(for: .seconds(5))
                        }
                    }
                } else if asset.mediaType == .image {
                    rows.append(try await validatePhoto(asset: asset, resources: resources,
                        thumbnailDirectory: thumbnailDirectory,
                        thumbnailName: "\(thumbnailRun)-asset-\(index)-photo.jpg"))
                } else {
                    throw validationError("unsupported_asset_type", "Asset is neither a photo nor a video")
                }
            }
            return rows
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    /// Deletes only the supplied exact local identifiers and verifies that
    /// none remain fetchable. The caller must gate this with its run manifest.
    static func deleteVerifiedAssets(identifiers: [String]) async throws -> [String: String] {
        try Task.checkCancellation()
        let unique = Array(Set(identifiers)).sorted()
        guard !unique.isEmpty, unique.count == identifiers.count else {
            throw validationError("delete_identifier_list_invalid", "Delete requires a nonempty list of unique exact Photos IDs")
        }
        let task = Task.detached(priority: .utility) {
            try requireReadWriteAccess()
            let before = PHAsset.fetchAssets(withLocalIdentifiers: unique, options: nil)
            guard before.count == unique.count else {
                throw validationError("delete_preflight_count_mismatch",
                    "Refusing delete: requested \(unique.count) exact Photos IDs; fetched \(before.count)")
            }
            var resolved = Set<String>()
            before.enumerateObjects { asset, _, _ in resolved.insert(asset.localIdentifier) }
            guard resolved == Set(unique) else {
                throw validationError("delete_preflight_identifier_mismatch", "Fetched identifiers differ from allowlist")
            }
            try Task.checkCancellation()
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(before)
            }
            let remaining = PHAsset.fetchAssets(withLocalIdentifiers: unique, options: nil).count
            guard remaining == 0 else {
                throw validationError("delete_readback_incomplete", "\(remaining) requested assets remain fetchable")
            }
            return ["requested_count": String(unique.count), "deleted_count": String(unique.count),
                    "remaining_count": "0", "readback": "verified"]
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private static func validateVideo(asset: PHAsset, resources: [PHAssetResource],
                                      expectsAudio: Bool, thumbnailDirectory: URL?,
                                      thumbnailStem: String) async throws -> [String: String] {
        guard let resource = resources.first(where: { $0.type == .video })
                ?? resources.first(where: { $0.type == .fullSizeVideo }) else {
            throw validationError("video_resource_missing", "No original video resource for exact asset")
        }
        let options = PHVideoRequestOptions()
        options.version = .original
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = false
        let avAsset = try await withTimeout(requestTimeout, label: "request_avasset") {
            try await requestOriginalAVAsset(asset, options: options)
        }
        try Task.checkCancellation()
        let duration = try await avAsset.load(.duration).seconds
        guard duration.isFinite, duration > 0 else {
            throw validationError("video_duration_invalid", "Original AVAsset duration is not positive")
        }
        let videoTracks = try await avAsset.loadTracks(withMediaType: .video)
        guard let track = videoTracks.first else {
            throw validationError("video_track_missing", "Original AVAsset has no video track")
        }
        let nominalFPS = Double(try await track.load(.nominalFrameRate))
        let estimatedBitrate = Double(try await track.load(.estimatedDataRate))
        let descriptions = try await track.load(.formatDescriptions)
        let codec = descriptions.first.map { formatDescription -> String in
            let subtype = CMFormatDescriptionGetMediaSubType(formatDescription)
            return fourCC(subtype)
        } ?? "unknown"
        // IMPL1124: the file's colour tags, read here because large ProRes takes cannot be copied off.
        let colorTags = descriptions.first.map { CMFormatDescriptionGetExtensions($0) as NSDictionary? ?? [:] } ?? [:]
        func colorTag(_ key: CFString) -> String { colorTags[key] as? String ?? "untagged" }
        let audioTracks = try await avAsset.loadTracks(withMediaType: .audio)
        guard !expectsAudio || !audioTracks.isEmpty else {
            throw validationError("audio_track_missing", "Audio was expected but original AVAsset has no audio track")
        }
        let stream = try readCompressedVideoSamples(track: track, asset: avAsset, nominalFPS: nominalFPS)
        guard stream.sampleCount > 0 else {
            throw validationError("video_samples_missing", "Compressed video reader returned no samples")
        }
        let samplePoints = videoThumbnailTimes(duration: duration)
        let sampled = try await decodeVideoThumbnails(asset: avAsset, times: samplePoints,
            thumbnailDirectory: thumbnailDirectory, thumbnailStem: thumbnailStem)
        guard sampled.count == videoThumbnailCount else {
            throw validationError("video_thumbnail_count_mismatch", "Could not decode all six required timeline samples")
        }
        var audioSampleRates: [Double] = []
        if expectsAudio {
            for audioTrack in audioTracks {
                let descriptions = try await audioTrack.load(.formatDescriptions)
                let sampleRate = descriptions
                    .compactMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mSampleRate }
                    .first(where: { $0.isFinite && $0 > 0 }) ?? 48_000
                audioSampleRates.append(sampleRate)
            }
        }
        let audio = expectsAudio
            ? try readCompressedAudioSamples(tracks: audioTracks, sampleRates: audioSampleRates,
                                             asset: avAsset, videoDuration: duration)
            : AudioStreamReadback()
        return [
            "metric": "saved_asset", "media_type": "video",
            "validation_passed": String(stream.ptsRegressions == 0 && stream.decodeTimestampRegressions == 0
                && (!expectsAudio || (audio.durationFallbackSamples == 0 && audio.ptsRegressions == 0))),
            "photo_library_identifier": asset.localIdentifier,
            "original_filename": resource.originalFilename,
            "resource_type": String(resource.type.rawValue),
            "resource_uti": resource.uniformTypeIdentifier,
            "duration": String(duration), "width": String(asset.pixelWidth), "height": String(asset.pixelHeight),
            "duration_near_1800_seconds": String(abs(duration - 1_800) <= 5),
            "nominal_fps": String(nominalFPS), "codec": codec,
            "color_primaries": colorTag(kCMFormatDescriptionExtension_ColorPrimaries),
            "transfer_function": colorTag(kCMFormatDescriptionExtension_TransferFunction),
            "ycbcr_matrix": colorTag(kCMFormatDescriptionExtension_YCbCrMatrix),
            "estimated_bitrate": String(estimatedBitrate),
            "audio_track_count": String(audioTracks.count), "audio_expected": String(expectsAudio),
            "audio_samples": String(audio.sampleCount),
            "audio_first_pts": audio.firstPTS.map { String($0) } ?? "unavailable",
            "audio_last_end": audio.lastEnd.map { String($0) } ?? "unavailable",
            "audio_span_seconds": String(audio.spanSeconds),
            "audio_video_coverage_ratio": String(audio.coverageRatio),
            "audio_duration_sum_seconds": String(audio.durationSumSeconds),
            "audio_max_gap_seconds": String(audio.maxGapSeconds),
            "audio_duration_fallback_samples": String(audio.durationFallbackSamples),
            "audio_pts_regressions": String(audio.ptsRegressions),
            "video_sample_buffer_count": String(stream.bufferCount),
            "video_sample_count": String(stream.sampleCount), "video_frame_count": String(stream.sampleCount),
            "pts_regressions": String(stream.ptsRegressions),
            "decode_timestamp_regressions": String(stream.decodeTimestampRegressions),
            "decode_timestamp_sample_count": String(stream.decodedTimestampSamples),
            "max_pts_reorder_seconds": String(stream.maxPTSReorderSeconds),
            "sampled_frame_count": String(sampled.count),
            "sampled_nonblack_frame_count": String(sampled.filter(\.nonblack).count),
            "sampled_black_frame_count": String(sampled.filter { !$0.nonblack }.count),
            "sampled_timestamps_seconds": sampled.map { String($0.seconds) }.joined(separator: ";"),
            "thumbnail_count": String(sampled.compactMap(\.path).count),
            "thumbnail_paths": sampled.compactMap(\.path).joined(separator: ";"),
            "visual_quality_verdict": "not_assessed",
            "asset_delivery": "PhotoKit_AVAsset_version_original_no_resource_export"
        ]
    }

    private static func validatePhoto(asset: PHAsset, resources: [PHAssetResource],
                                      thumbnailDirectory: URL?, thumbnailName: String) async throws -> [String: String] {
        guard let resource = resources.first(where: { $0.type == .photo })
                ?? resources.first(where: { $0.type == .fullSizePhoto }) else {
            throw validationError("photo_resource_missing", "No original photo resource for exact asset")
        }
        let options = PHImageRequestOptions()
        options.version = .original
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = false
        let dataResult = try await withTimeout(requestTimeout, label: "request_original_photo") {
            try await requestOriginalPhotoData(asset, options: options)
        }
        try Task.checkCancellation()
        guard let source = CGImageSourceCreateWithData(dataResult.data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: thumbnailSide
              ] as CFDictionary) else {
            throw validationError("photo_decode_failed", "Original photo data could not produce a decoded thumbnail")
        }
        let luma = try thumbnailLuma(decoded)
        guard let encodedWidth = (properties[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue,
              let encodedHeight = (properties[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue else {
            throw validationError("photo_dimensions_missing", "Original image has no encoded pixel dimensions")
        }
        let orientationValue = (properties[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue
            ?? Int(dataResult.orientation.rawValue)
        let swapsAxes = (5...8).contains(orientationValue)
        let uprightWidth = swapsAxes ? encodedHeight : encodedWidth
        let uprightHeight = swapsAxes ? encodedWidth : encodedHeight
        // Deferred photo processing can publish the final 24 MP resource
        // before PHAsset's pixel dimensions leave the initial 12 MP proxy.
        // Re-fetch this exact asset for at most 20 seconds; do not accept a
        // genuinely mismatched final image or inspect another library item.
        var resolvedAsset = asset
        var elapsedSeconds = 0
        for delay in [5, 5, 10] where
            encodedWidth != resolvedAsset.pixelWidth || encodedHeight != resolvedAsset.pixelHeight {
            if uprightWidth == resolvedAsset.pixelWidth && uprightHeight == resolvedAsset.pixelHeight { break }
            try Task.checkCancellation()
            try await Task.sleep(for: .seconds(delay))
            elapsedSeconds += delay
            guard let refreshed = PHAsset.fetchAssets(withLocalIdentifiers: [asset.localIdentifier], options: nil).firstObject,
                  refreshed.localIdentifier == asset.localIdentifier else {
                throw validationError("photo_asset_missing_after_retry", "Exact photo disappeared during metadata refresh")
            }
            resolvedAsset = refreshed
        }
        let dimensionsMatchEncoded = encodedWidth == resolvedAsset.pixelWidth && encodedHeight == resolvedAsset.pixelHeight
        let dimensionsMatchUpright = uprightWidth == resolvedAsset.pixelWidth && uprightHeight == resolvedAsset.pixelHeight
        guard dimensionsMatchEncoded || dimensionsMatchUpright else {
            // PHOTODIM1111: name the values so a mismatch can be diagnosed from the report alone.
            throw validationError("photo_dimensions_mismatch",
                "Original image dimensions differ from PHAsset metadata: encoded \(encodedWidth)x\(encodedHeight) "
                    + "orientation \(orientationValue) asset \(resolvedAsset.pixelWidth)x\(resolvedAsset.pixelHeight) after \(elapsedSeconds)s")
        }
        var thumbnailPath: String?
        if let thumbnailDirectory {
            let url = thumbnailDirectory.appendingPathComponent(thumbnailName)
            try writeJPEG(decoded, to: url)
            thumbnailPath = url.path
        }
        return [
            "metric": "saved_asset", "media_type": "photo",
            "validation_passed": "true",
            "photo_library_identifier": asset.localIdentifier,
            "original_filename": resource.originalFilename,
            "resource_type": String(resource.type.rawValue),
            "resource_uti": dataResult.uti ?? resource.uniformTypeIdentifier,
            "width": String(resolvedAsset.pixelWidth), "height": String(resolvedAsset.pixelHeight),
            "photo_metadata_refresh_seconds": String(elapsedSeconds),
            "encoded_width": String(encodedWidth), "encoded_height": String(encodedHeight),
            "orientation_corrected_width": String(uprightWidth), "orientation_corrected_height": String(uprightHeight),
            "encoded_orientation": String(orientationValue),
            "dimension_match": dimensionsMatchEncoded ? "encoded" : "orientation_corrected",
            "decoded_thumbnail_width": String(decoded.width), "decoded_thumbnail_height": String(decoded.height),
            "sampled_luma_points": String(luma.sampleCount),
            "sampled_nonblack_points": String(luma.nonblackCount),
            "image_orientation": String(dataResult.orientation.rawValue),
            "visual_quality_verdict": "not_assessed",
            "thumbnail_path": thumbnailPath ?? "not_requested",
            "asset_delivery": "PhotoKit_original_image_data_no_resource_export"
        ]
    }

    private struct StreamReadback {
        var bufferCount = 0
        var sampleCount = 0
        var ptsRegressions = 0
        var decodeTimestampRegressions = 0
        var decodedTimestampSamples = 0
        var lastDTS: Double?
        var maximumPTS: Double?
        var maxPTSReorderSeconds = 0.0
    }

    private static func readCompressedVideoSamples(track: AVAssetTrack, asset: AVAsset,
                                                   nominalFPS: Double) throws -> StreamReadback {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw validationError("video_reader_output_rejected", "AVAssetReader cannot add compressed video output")
        }
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error ?? validationError("video_reader_start_failed", "AVAssetReader did not start")
        }
        defer { if reader.status == .reading { reader.cancelReading() } }
        var result = StreamReadback()
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            let count = CMSampleBufferGetNumSamples(sample)
            guard count > 0 else { continue }
            let pts = CMSampleBufferGetOutputPresentationTimeStamp(sample).seconds
            guard pts.isFinite else {
                reader.cancelReading()
                throw validationError("video_pts_invalid", "Compressed video sample has nonfinite output PTS")
            }
            // Compressed HEVC samples arrive in decode order; B-frames can
            // legitimately move PTS backward. Count only PTS inversions larger
            // than a bounded 64-frame reorder allowance, and independently
            // verify decode timestamp order where DTS is present.
            if let maximum = result.maximumPTS {
                let backward = maximum - pts
                result.maxPTSReorderSeconds = max(result.maxPTSReorderSeconds, backward)
                let reorderAllowance = max(1.0, nominalFPS > 0 ? 64.0 / nominalFPS : 1.0)
                if backward > reorderAllowance { result.ptsRegressions += 1 }
                result.maximumPTS = max(maximum, pts)
            } else {
                result.maximumPTS = pts
            }
            let dts = CMSampleBufferGetDecodeTimeStamp(sample).seconds
            if dts.isFinite {
                result.decodedTimestampSamples += 1
                if let previous = result.lastDTS, dts <= previous { result.decodeTimestampRegressions += 1 }
                result.lastDTS = dts
            }
            result.bufferCount += 1
            result.sampleCount += count
        }
        guard reader.status == .completed else {
            throw reader.error ?? validationError("video_reader_incomplete", "Compressed video readback did not complete")
        }
        return result
    }

    private struct AudioStreamReadback {
        var sampleCount = 0
        var firstPTS: Double?
        var lastEnd: Double?
        var spanSeconds: Double = 0
        var coverageRatio: Double = 0
        var durationSumSeconds: Double = 0
        var maxGapSeconds: Double = 0
        var durationFallbackSamples = 0
        var ptsRegressions = 0
    }

    private static func readCompressedAudioSamples(tracks: [AVAssetTrack], sampleRates: [Double], asset: AVAsset,
                                                    videoDuration: Double) throws -> AudioStreamReadback {
        guard !tracks.isEmpty, sampleRates.count == tracks.count, videoDuration.isFinite, videoDuration > 0 else {
            throw validationError("audio_tracks_missing", "Audio validation requires at least one track and a valid video duration")
        }
        var result = AudioStreamReadback()
        for (index, track) in tracks.enumerated() {
            let sampleRate = sampleRates[index]
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else {
                throw validationError("audio_reader_output_rejected", "AVAssetReader cannot add compressed audio output")
            }
            reader.add(output)
            guard reader.startReading() else {
                throw reader.error ?? validationError("audio_reader_start_failed", "Compressed audio reader did not start")
            }
            defer { if reader.status == .reading { reader.cancelReading() } }
            var trackSamples = 0
            var trackFirstPTS: Double?
            var trackLastEnd: Double?
            var trackPreviousEnd: Double?
            var trackPreviousPTS: Double?
            var trackDurationSum = 0.0
            var trackMaxGap = 0.0
            var trackDurationFallbacks = 0
            while let sample = output.copyNextSampleBuffer() {
                try Task.checkCancellation()
                let count = CMSampleBufferGetNumSamples(sample)
                guard count > 0 else { continue }
                let pts = CMSampleBufferGetOutputPresentationTimeStamp(sample).seconds
                guard pts.isFinite else {
                    reader.cancelReading()
                    throw validationError("audio_pts_invalid", "Compressed audio sample has nonfinite output PTS")
                }
                let sampleDuration = CMSampleBufferGetOutputDuration(sample).seconds
                let durationIsSupported = sampleDuration.isFinite && sampleDuration > 0
                let span = durationIsSupported ? sampleDuration : Double(count) / sampleRate
                let end = pts + span
                if !durationIsSupported { trackDurationFallbacks += 1 }
                if let previousPTS = trackPreviousPTS, pts < previousPTS { result.ptsRegressions += 1 }
                if let previousEnd = trackPreviousEnd { trackMaxGap = max(trackMaxGap, max(0, pts - previousEnd)) }
                trackPreviousPTS = pts
                trackPreviousEnd = end
                trackFirstPTS = min(trackFirstPTS ?? pts, pts)
                trackLastEnd = max(trackLastEnd ?? end, end)
                trackSamples += count
                trackDurationSum += span
            }
            guard reader.status == .completed else {
                throw reader.error ?? validationError("audio_reader_incomplete", "Compressed audio readback did not complete")
            }
            guard trackSamples > 0, let first = trackFirstPTS, let lastEnd = trackLastEnd else {
                throw validationError("audio_samples_missing", "Expected compressed audio track contained no samples")
            }
            let tolerance = 2.0
            let trackSpan = lastEnd - first
            guard abs(first) <= tolerance, abs(lastEnd - videoDuration) <= tolerance,
                  trackSpan >= videoDuration - max(videoDuration * 0.01, 0.3), trackMaxGap <= 0.25 else {
                throw validationError("audio_video_coverage_incomplete",
                    "Audio coverage \(trackSpan)s at [\(first), \(lastEnd)], max gap \(trackMaxGap)s does not meet 99%/2s/0.25s limits for video duration \(videoDuration)s")
            }
            result.sampleCount += trackSamples
            result.firstPTS = min(result.firstPTS ?? first, first)
            result.lastEnd = max(result.lastEnd ?? lastEnd, lastEnd)
            result.durationSumSeconds += trackDurationSum
            result.maxGapSeconds = max(result.maxGapSeconds, trackMaxGap)
            result.durationFallbackSamples += trackDurationFallbacks
        }
        if let first = result.firstPTS, let last = result.lastEnd {
            result.spanSeconds = last - first
            result.coverageRatio = result.spanSeconds / videoDuration
        }
        guard result.sampleCount > 0 else {
            throw validationError("audio_samples_missing", "Expected compressed audio stream contained no samples")
        }
        return result
    }

    private struct ThumbnailResult {
        let seconds: Double
        let nonblack: Bool
        let path: String?
    }

    private static func videoThumbnailTimes(duration: Double) -> [Double] {
        guard duration > 0 else { return [] }
        let start = min(0.15, duration / 2)
        let end = max(start, duration - 0.15)
        guard videoThumbnailCount > 1 else { return [start] }
        return (0..<videoThumbnailCount).map { index in
            start + (end - start) * Double(index) / Double(videoThumbnailCount - 1)
        }
    }

    private static func decodeVideoThumbnails(asset: AVAsset, times: [Double],
                                              thumbnailDirectory: URL?, thumbnailStem: String) async throws -> [ThumbnailResult] {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: thumbnailSide, height: thumbnailSide)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.05, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.05, preferredTimescale: 600)
        var values: [ThumbnailResult] = []
        values.reserveCapacity(times.count)
        for (index, seconds) in times.enumerated() {
            try Task.checkCancellation()
            let time = CMTime(seconds: seconds, preferredTimescale: 600)
            let generated = try await withTimeout(requestTimeout, label: "video_thumbnail") {
                try await withTaskCancellationHandler {
                    try await generator.image(at: time)
                } onCancel: {
                    generator.cancelAllCGImageGeneration()
                }
            }
            let image = generated.image
            let actualSeconds = generated.actualTime.seconds
            guard actualSeconds.isFinite else {
                throw validationError("video_thumbnail_time_invalid", "Image generator returned a nonfinite actual timestamp")
            }
            let luma = try thumbnailLuma(image)
            var path: String?
            if let thumbnailDirectory {
                let url = thumbnailDirectory.appendingPathComponent("\(thumbnailStem)-frame-\(index).jpg")
                try writeJPEG(image, to: url)
                path = url.path
            }
            values.append(ThumbnailResult(seconds: actualSeconds, nonblack: luma.nonblackCount > 0, path: path))
        }
        return values
    }

    private struct LumaReadback {
        let sampleCount: Int
        let nonblackCount: Int
    }

    private static func thumbnailLuma(_ image: CGImage) throws -> LumaReadback {
        let width = min(thumbnailSide, image.width)
        let height = min(thumbnailSide, image.height)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let created = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                            | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard created else { throw validationError("thumbnail_context_failed", "Could not create thumbnail bitmap") }
        var samples = 0
        var nonblack = 0
        for y in Swift.stride(from: 0, to: height, by: max(1, height / 32)) {
            for x in Swift.stride(from: 0, to: width, by: max(1, width / 32)) {
                let offset = (y * width + x) * 4
                let r = Double(bytes[offset]), g = Double(bytes[offset + 1]), b = Double(bytes[offset + 2])
                let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
                samples += 1
                if luma > 20 { nonblack += 1 }
            }
        }
        return LumaReadback(sampleCount: samples, nonblackCount: nonblack)
    }

    private static func writeJPEG(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil) else {
            throw validationError("thumbnail_destination_failed", "Could not create requested thumbnail output")
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.78] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: url)
            throw validationError("thumbnail_write_failed", "Could not write requested thumbnail")
        }
    }

    private struct OriginalPhotoData {
        let data: Data
        let uti: String?
        let orientation: CGImagePropertyOrientation
    }

    private static func requestOriginalAVAsset(_ asset: PHAsset, options: PHVideoRequestOptions) async throws -> AVAsset {
        let manager = PHImageManager.default()
        let state = PhotoRequestState<AVAsset>(manager: manager)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                state.install(continuation)
                let id = manager.requestAVAsset(forVideo: asset, options: options) { returnedAsset, _, info in
                    if (info?[PHImageCancelledKey] as? Bool) == true {
                        state.finish(.failure(CancellationError()))
                    } else if let error = info?[PHImageErrorKey] as? Error {
                        state.finish(.failure(error))
                    } else if (info?[PHImageResultIsInCloudKey] as? Bool) == true {
                        state.finish(.failure(validationError("photos_video_in_cloud", "Network access is disabled; video is not local")))
                    } else if let returnedAsset {
                        state.finish(.success(returnedAsset))
                    } else {
                        state.finish(.failure(validationError("photos_avasset_nil", "PhotoKit returned no original AVAsset")))
                    }
                }
                state.setRequestID(id)
            }
        } onCancel: { state.cancel() }
    }

    private static func requestOriginalPhotoData(_ asset: PHAsset,
                                                  options: PHImageRequestOptions) async throws -> OriginalPhotoData {
        let manager = PHImageManager.default()
        let state = PhotoRequestState<OriginalPhotoData>(manager: manager)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                state.install(continuation)
                let id = manager.requestImageDataAndOrientation(for: asset, options: options) { data, uti, orientation, info in
                    if (info?[PHImageCancelledKey] as? Bool) == true {
                        state.finish(.failure(CancellationError()))
                    } else if let error = info?[PHImageErrorKey] as? Error {
                        state.finish(.failure(error))
                    } else if (info?[PHImageResultIsInCloudKey] as? Bool) == true {
                        state.finish(.failure(validationError("photos_image_in_cloud", "Network access is disabled; image is not local")))
                    } else if let data {
                        state.finish(.success(OriginalPhotoData(data: data, uti: uti, orientation: orientation)))
                    } else {
                        state.finish(.failure(validationError("photos_image_data_nil", "PhotoKit returned no original image data")))
                    }
                }
                state.setRequestID(id)
            }
        } onCancel: { state.cancel() }
    }

    private final class PhotoRequestState<Value>: @unchecked Sendable {
        private let lock = NSLock()
        private let manager: PHImageManager
        private var continuation: CheckedContinuation<Value, Error>?
        private var requestID: PHImageRequestID?
        private var completed = false
        private var cancelled = false

        init(manager: PHImageManager) { self.manager = manager }

        func install(_ continuation: CheckedContinuation<Value, Error>) {
            lock.lock()
            let wasCancelled = cancelled
            if !completed && !wasCancelled { self.continuation = continuation }
            lock.unlock()
            if wasCancelled { continuation.resume(throwing: CancellationError()) }
        }

        func setRequestID(_ requestID: PHImageRequestID) {
            lock.lock()
            self.requestID = requestID
            let shouldCancel = cancelled || completed
            lock.unlock()
            if shouldCancel { manager.cancelImageRequest(requestID) }
        }

        func finish(_ result: Result<Value, Error>) {
            lock.lock()
            guard !completed else { lock.unlock(); return }
            completed = true
            let continuation = self.continuation
            self.continuation = nil
            lock.unlock()
            continuation?.resume(with: result)
        }

        func cancel() {
            lock.lock()
            guard !completed else { lock.unlock(); return }
            cancelled = true
            completed = true
            let continuation = self.continuation
            self.continuation = nil
            let requestID = self.requestID
            lock.unlock()
            if let requestID { manager.cancelImageRequest(requestID) }
            continuation?.resume(throwing: CancellationError())
        }
    }

    private static func requireReadWriteAccess() throws {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else {
            throw validationError("photos_readwrite_required", "Photos read-write access is required; status=\(status.rawValue)")
        }
    }

    private static func withTimeout<T: Sendable>(_ duration: Duration, label: String,
                                                 operation: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(for: duration)
                throw validationError("timeout_\(label)", "Timed out after \(duration)")
            }
            guard let result = try await group.next() else {
                throw validationError("timeout_\(label)", "Operation produced no result")
            }
            group.cancelAll()
            return result
        }
    }

    private static func fourCC(_ value: FourCharCode) -> String {
        let chars: [UInt8] = [
            UInt8((value >> 24) & 0xff), UInt8((value >> 16) & 0xff),
            UInt8((value >> 8) & 0xff), UInt8(value & 0xff)
        ]
        let text = String(bytes: chars, encoding: .macOSRoman) ?? ""
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? String(format: "0x%08x", value) : text
    }

    private static func validationError(_ code: String, _ message: String) -> NSError {
        NSError(domain: "CameraLongRunAssetValidation.\(code)", code: 1,
                userInfo: [NSLocalizedDescriptionKey: message])
    }
}
#endif
