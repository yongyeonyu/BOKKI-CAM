@preconcurrency import AVFoundation
import CameraCore
import CameraQualityCore
import CameraQualityRender
import CoreImage
import Foundation

actor CameraDenoisedVideoProcessor {
    nonisolated static let maximumRenderAttemptCount = 4

    private let renderer = CameraQualityRenderer()
    // OMNMX1015A: A normal microphone must not enter the Omni NR path.
    // private let audioProcessor = AudioCompanionMovieProcessor()
    private let context: CIContext

    init(usesSoftwareRenderer: Bool = false) {
        // HWPATH-H3: shared low-priority (or CPU) context instead of one per export.
        context = CameraGPUResources.context(usesSoftwareRenderer ? .software : .background)
    }

    func process(
        sourceURL: URL,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws -> URL {
        let asset = AVURLAsset(url: sourceURL)
        guard let sourceTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw CaptureError.captureFailed("The source video track for noise reduction could not be found.")
        }
        let size = try await sourceTrack.load(.naturalSize)
        let width = max(2, Int(abs(size.width).rounded()))
        let height = max(2, Int(abs(size.height).rounded()))
        let directory = sourceURL.deletingLastPathComponent()
        let silentURL = directory.appendingPathComponent(".denoised-\(UUID().uuidString).mov")
        let audioURL = directory.appendingPathComponent(".suppressed-\(UUID().uuidString).mov")
        let outputURL = directory.appendingPathComponent("denoised.mov")
        let processingStartedAt = Date()
        CameraDiagnostics.shared.record("video_denoise_started", fields: [
            "width": String(width),
            "height": String(height)
        ])
        defer {
            try? FileManager.default.removeItem(at: silentURL)
            try? FileManager.default.removeItem(at: audioURL)
        }
        let renderStartedAt = Date()
        let rendered = try await renderVideoWithRecovery(
            sourceURL: sourceURL,
            width: width,
            height: height,
            outputURL: silentURL
        )
        let renderedFrameCount = rendered.frameCount
        CameraDiagnostics.shared.record("video_denoise_render_completed", fields: [
            "duration_ms": String(Int(Date().timeIntervalSince(renderStartedAt) * 1_000)),
            "frame_count": String(renderedFrameCount),
            "width": String(width),
            "height": String(height)
        ])

        // VIDBLK926C: on low-end devices (A13) the temporal render can emit an
        // all-black output while still reporting frames. Reject it only when
        // the SOURCE is visibly not black (DNZBLK2901): a genuinely dark night
        // clip rendered dark is a valid result, and rejecting it made the same
        // queue job fail and auto-retry forever.
        let renderedLuma = try await Self.maximumSampledLuma(url: silentURL, context: context)
        if let renderedLuma, renderedLuma <= 2.0 {
            let sourceLuma = try await Self.maximumSampledLuma(url: sourceURL, context: context)
            // REVCOD2901: an unmeasurable source keeps the original, as before.
            if (sourceLuma ?? .infinity) > 8.0 {
                CameraDiagnostics.shared.record("video_denoise_black_output_rejected", fields: [
                    "width": String(width),
                    "height": String(height),
                    "frame_count": String(renderedFrameCount),
                    "rendered_luma": String(format: "%.2f", renderedLuma),
                    "source_luma": sourceLuma.map { String(format: "%.2f", $0) } ?? "unsampled"
                ])
                throw CaptureError.captureFailed("The noise reduction result is a black frame, so the original is kept.")
            }
            CameraDiagnostics.shared.record("video_denoise_dark_source_accepted", fields: [
                "rendered_luma": String(format: "%.2f", renderedLuma),
                "source_luma": String(format: "%.2f", sourceLuma ?? 0)
            ])
        }

        let hasAudio = try await !AVURLAsset(url: sourceURL)
            .loadTracks(withMediaType: .audio).isEmpty
        if hasAudio {
            let audioStartedAt = Date()
            // OMNMX1015A: Preserve the old NR call without decoding/re-encoding
            // ordinary audio or making a redundant companion movie.
            // _ = try await audioProcessor.processFinalMix(
            //     sources: [DualCaptureAudioOutputSource(
            //         routeID: "single", role: .aggregate, sourceURL: sourceURL
            //     )], outputURL: audioURL, metadataSnapshot: metadataSnapshot
            // )
            CameraDiagnostics.shared.record("video_denoise_audio_passthrough", fields: [
                "duration_ms": String(Int(Date().timeIntervalSince(audioStartedAt) * 1_000))
            ])
        }
        let muxStartedAt = Date()
        try await mux(
            videoURL: silentURL,
            audioURL: hasAudio ? sourceURL : nil,
            audioStartOffset: rendered.firstVideoPTS ?? .zero,
            outputURL: outputURL,
            metadataSnapshot: metadataSnapshot
        )
        CameraDiagnostics.shared.record("video_denoise_completed", fields: [
            "duration_ms": String(Int(Date().timeIntervalSince(processingStartedAt) * 1_000)),
            "mux_duration_ms": String(Int(Date().timeIntervalSince(muxStartedAt) * 1_000)),
            "frame_count": String(renderedFrameCount)
        ])
        return outputURL
    }

    /// Brightest average luma (0-255) across frames sampled at 10/50/90%, or
    /// nil when no frame could be decoded.
    nonisolated static func maximumSampledLuma(url: URL, context: CIContext) async throws -> Double? {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        guard duration.seconds.isFinite, duration.seconds > 0 else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .positiveInfinity
        generator.requestedTimeToleranceAfter = .positiveInfinity
        var maximum: Double?
        for fraction in [0.1, 0.5, 0.9] {
            let time = CMTime(seconds: duration.seconds * fraction, preferredTimescale: 600)
            guard let cgImage = try? await generator.image(at: time).image else { continue }
            let ciImage = CIImage(cgImage: cgImage)
            let extent = ciImage.extent
            guard let averageFilter = CIFilter(name: "CIAreaAverage", parameters: [
                kCIInputImageKey: ciImage,
                kCIInputExtentKey: CIVector(cgRect: extent)
            ]), let output = averageFilter.outputImage else { continue }
            var pixel = [UInt8](repeating: 0, count: 4)
            context.render(
                output,
                toBitmap: &pixel,
                rowBytes: 4,
                bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                format: .RGBA8,
                colorSpace: CGColorSpaceCreateDeviceRGB()
            )
            let luma = 0.299 * Double(pixel[0]) + 0.587 * Double(pixel[1]) + 0.114 * Double(pixel[2])
            maximum = max(maximum ?? 0, luma)
        }
        return maximum
    }

    nonisolated static func mediaServicesRetryDelayMilliseconds(
        after error: Error,
        failedAttempt: Int
    ) -> Int? {
        guard failedAttempt > 0,
              failedAttempt < maximumRenderAttemptCount else { return nil }
        let nsError = error as NSError
        guard nsError.domain == AVFoundationErrorDomain,
              nsError.code == AVError.mediaServicesWereReset.rawValue else { return nil }
        return switch failedAttempt {
        case 1: 750
        case 2: 1_500
        case 3: 3_000
        default: nil
        }
    }

    private func renderVideoWithRecovery(
        sourceURL: URL,
        width: Int,
        height: Int,
        outputURL: URL
    ) async throws -> (frameCount: Int, firstVideoPTS: CMTime?) {
        var attempt = 1
        while true {
            do {
                let asset = AVURLAsset(url: sourceURL)
                guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                    throw CaptureError.captureFailed("The source video track for noise reduction could not be found.")
                }
                return try await renderVideo(
                    asset: asset,
                    track: track,
                    width: width,
                    height: height,
                    outputURL: outputURL
                )
            } catch {
                guard !Task.isCancelled,
                      let delayMilliseconds = Self.mediaServicesRetryDelayMilliseconds(
                        after: error,
                        failedAttempt: attempt
                      ) else {
                    CameraDiagnostics.shared.record(
                        error: error,
                        event: "video_denoise_render_failed",
                        fields: ["attempt": String(attempt)]
                    )
                    throw error
                }
                CameraDiagnostics.shared.record(
                    error: error,
                    event: "video_denoise_media_services_retry",
                    fields: [
                        "failed_attempt": String(attempt),
                        "retry_delay_ms": String(delayMilliseconds)
                    ]
                )
                try await Task.sleep(for: .milliseconds(delayMilliseconds))
                attempt += 1
            }
        }
    }

    private func renderVideo(
        asset: AVAsset,
        track: AVAssetTrack,
        width: Int,
        height: Int,
        outputURL: URL
    ) async throws -> (frameCount: Int, firstVideoPTS: CMTime?) {
        try? FileManager.default.removeItem(at: outputURL)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]
        )
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw CaptureError.captureFailed("The noise reduction reader could not be configured.")
        }
        reader.add(output)
        // W4 (LITE1103): use shared CameraMovieWriterFactory for validated input creation.
        let writer = try CameraMovieWriterFactory.makeWriter(
            outputURL: outputURL,
            fileType: .mov,
            removesExistingFile: false
        )
        let input: AVAssetWriterInput
        do {
            input = try CameraMovieWriterFactory.addValidatedInput(
                to: writer,
                mediaType: .video,
                outputSettings: [
                    AVVideoCodecKey: AVVideoCodecType.hevc,
                    AVVideoWidthKey: width,
                    AVVideoHeightKey: height
                ],
                expectsMediaDataInRealTime: false,
                transform: try await track.load(.preferredTransform)
            )
        } catch {
            throw CaptureError.captureFailed("The noise reduction writer could not be configured.")
        }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:]
            ]
        )
        guard reader.startReading(), writer.startWriting() else {
            throw reader.error ?? writer.error
                ?? CaptureError.captureFailed("Noise reduction processing could not be started.")
        }
        defer {
            if writer.status == .writing { writer.cancelWriting() }
            if reader.status == .reading { reader.cancelReading() }
        }
        writer.startSession(atSourceTime: .zero)
        guard let pixelBufferPool = adaptor.pixelBufferPool else {
            throw CaptureError.captureFailed("The noise reduction output buffer pool could not be created.")
        }
        let profile = NoiseProfileSnapshot.captureStart(
            captureID: UUID().uuidString,
            mediaKind: .video,
            inputKind: .video,
            inputSource: .nativeISP,
            estimatedVariance: 0.12,
            strength: .automatic,
            maximumFrameWindow: 2
        )
        var previous: CIImage?
        var firstPTS: CMTime?
        var renderedFrameCount = 0
        while true {
            try Task.checkCancellation()
            while !input.isReadyForMoreMediaData {
                try Task.checkCancellation()
                if writer.status == .failed || writer.status == .cancelled || writer.status == .completed {
                    throw writer.error ?? CaptureError.captureFailed("The noise reduction writer has finished.")
                }
                if reader.status == .failed || reader.status == .cancelled {
                    throw reader.error ?? CaptureError.captureFailed("The noise reduction reader has finished.")
                }
                try await Task.sleep(for: .milliseconds(2))
            }
            // IP11OPT001: drain Core Image/AVFoundation temporaries for each frame.
            // Backpressure waits stay outside the pool; only the previous source
            // image intentionally survives for the unchanged temporal filter.
            let consumedFrame = try autoreleasepool {
                guard let sample = output.copyNextSampleBuffer() else { return false }
                guard let sourceBuffer = CMSampleBufferGetImageBuffer(sample) else { return true }
                let current = CIImage(cvPixelBuffer: sourceBuffer)
                let result = try renderer.process(
                    current,
                    options: CameraQualityRenderOptions(
                        quality: .balanced,
                        automaticAdjustment: false,
                        hdrLikeTone: false,
                        lowLightRecovery: false
                    ),
                    colorContract: .displayP3SDR,
                    noiseProfile: profile,
                    frameWindow: previous.map { [current, $0] } ?? [current],
                    ghostConfidence: 1,
                    occlusionConfidence: 1
                )
                let pts = CMSampleBufferGetPresentationTimeStamp(sample)
                if firstPTS == nil { firstPTS = pts }
                let outputPTS = CMTimeSubtract(pts, firstPTS ?? .zero)
                var buffer: CVPixelBuffer?
                guard CVPixelBufferPoolCreatePixelBuffer(nil, pixelBufferPool, &buffer) == kCVReturnSuccess,
                      let buffer else {
                    throw CaptureError.captureFailed("The noise reduction output buffer could not be created.")
                }
                context.render(
                    result.image,
                    to: buffer,
                    bounds: CGRect(x: 0, y: 0, width: width, height: height),
                    colorSpace: CGColorSpaceCreateDeviceRGB()
                )
                guard adaptor.append(buffer, withPresentationTime: outputPTS) else {
                    throw writer.error ?? CaptureError.captureFailed("A noise reduction frame could not be written.")
                }
                renderedFrameCount += 1
                previous = current
                return true
            }
            if !consumedFrame { break }
        }
        input.markAsFinished()
        await withCheckedContinuation { continuation in
            writer.finishWriting { continuation.resume() }
        }
        guard reader.status == .completed, writer.status == .completed else {
            throw reader.error ?? writer.error
                ?? CaptureError.captureFailed("Noise reduction video writing did not complete.")
        }
        return (frameCount: renderedFrameCount, firstVideoPTS: firstPTS)
    }

    private func mux(
        videoURL: URL,
        audioURL: URL?,
        audioStartOffset: CMTime,
        outputURL: URL,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws {
        let videoAsset = AVURLAsset(url: videoURL)
        guard let video = try await videoAsset.loadTracks(withMediaType: .video).first else {
            throw CaptureError.captureFailed("The noise reduction result has no track.")
        }
        let duration = try await videoAsset.load(.duration)
        let composition = AVMutableComposition()
        guard let compositionVideo = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else { throw CaptureError.captureFailed("The noise reduction result could not be merged.") }
        try compositionVideo.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: video, at: .zero)
        compositionVideo.preferredTransform = try await video.load(.preferredTransform)
        if let audioURL {
            let audioAsset = AVURLAsset(url: audioURL)
            if let audio = try await audioAsset.loadTracks(withMediaType: .audio).first,
               let compositionAudio = composition.addMutableTrack(
                   withMediaType: .audio,
                   preferredTrackID: kCMPersistentTrackID_Invalid
               ) {
                // REVIEW1111: denoised video is rebased to .zero from firstVideoPTS; start audio at the same offset.
                let sourceAudioDuration = try await audioAsset.load(.duration)
                let start = audioStartOffset.isNumeric && audioStartOffset > .zero && audioStartOffset < sourceAudioDuration
                    ? audioStartOffset
                    : .zero
                let availableAudio = CMTimeSubtract(sourceAudioDuration, start)
                let audioDuration = min(duration, availableAudio)
                if audioDuration.isNumeric, audioDuration > .zero {
                    try compositionAudio.insertTimeRange(
                        CMTimeRange(start: start, duration: audioDuration),
                        of: audio,
                        at: .zero
                    )
                }
            }
        }
        try? FileManager.default.removeItem(at: outputURL)
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw CaptureError.captureFailed("The noise reduction result exporter could not be created.")
        }
        exporter.metadata = metadataSnapshot?.addingMediaFields([
            "videoNoiseReduction": "temporal_v1",
            "audioNoiseReduction": audioURL == nil ? "unavailable" : "disabled"
        ]).quickTimeMetadataItems ?? []
        do {
            try Task.checkCancellation()
            try await withTaskCancellationHandler {
                try await exporter.export(to: outputURL, as: .mov)
                try Task.checkCancellation()
            } onCancel: {
                exporter.cancelExport()
            }
        } catch {
            exporter.cancelExport()
            try? FileManager.default.removeItem(at: outputURL)
            if Task.isCancelled {
                throw CancellationError()
            }
            throw error
        }
    }

}
