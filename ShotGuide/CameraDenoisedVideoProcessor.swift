@preconcurrency import AVFoundation
import CameraCore
import CameraQualityCore
import CameraQualityRender
import CoreImage
import Foundation

actor CameraDenoisedVideoProcessor {
    nonisolated static let maximumRenderAttemptCount = 4

    private let renderer = CameraQualityRenderer()
    private let audioProcessor = AudioCompanionMovieProcessor()
    private let context: CIContext

    init(usesSoftwareRenderer: Bool = false) {
        context = CIContext(options: [.cacheIntermediates: false, .useSoftwareRenderer: usesSoftwareRenderer])
    }

    func process(
        sourceURL: URL,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws -> URL {
        let asset = AVURLAsset(url: sourceURL)
        guard let sourceTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw CaptureError.captureFailed("노이즈 제거 원본 영상 트랙을 찾을 수 없습니다.")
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
        let renderedFrameCount = try await renderVideoWithRecovery(
            sourceURL: sourceURL,
            width: width,
            height: height,
            outputURL: silentURL
        )
        CameraDiagnostics.shared.record("video_denoise_render_completed", fields: [
            "duration_ms": String(Int(Date().timeIntervalSince(renderStartedAt) * 1_000)),
            "frame_count": String(renderedFrameCount),
            "width": String(width),
            "height": String(height)
        ])

        let hasAudio = try await !AVURLAsset(url: sourceURL)
            .loadTracks(withMediaType: .audio).isEmpty
        if hasAudio {
            let audioStartedAt = Date()
            _ = try await audioProcessor.processFinalMix(
                sources: [DualCaptureAudioOutputSource(
                    routeID: "single",
                    role: .aggregate,
                    sourceURL: sourceURL
                )],
                outputURL: audioURL,
                metadataSnapshot: metadataSnapshot
            )
            CameraDiagnostics.shared.record("video_denoise_audio_completed", fields: [
                "duration_ms": String(Int(Date().timeIntervalSince(audioStartedAt) * 1_000))
            ])
        }
        let muxStartedAt = Date()
        try await mux(
            videoURL: silentURL,
            audioURL: hasAudio ? audioURL : nil,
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
    ) async throws -> Int {
        var attempt = 1
        while true {
            do {
                let asset = AVURLAsset(url: sourceURL)
                guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                    throw CaptureError.captureFailed("노이즈 제거 원본 영상 트랙을 찾을 수 없습니다.")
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
    ) async throws -> Int {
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
            throw CaptureError.captureFailed("노이즈 제거 reader를 구성할 수 없습니다.")
        }
        reader.add(output)
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.hevc,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height
            ]
        )
        input.transform = try await track.load(.preferredTransform)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:]
            ]
        )
        guard writer.canAdd(input) else {
            throw CaptureError.captureFailed("노이즈 제거 writer를 구성할 수 없습니다.")
        }
        writer.add(input)
        guard reader.startReading(), writer.startWriting() else {
            throw reader.error ?? writer.error
                ?? CaptureError.captureFailed("노이즈 제거 처리를 시작할 수 없습니다.")
        }
        writer.startSession(atSourceTime: .zero)
        guard let pixelBufferPool = adaptor.pixelBufferPool else {
            throw CaptureError.captureFailed("노이즈 제거 출력 buffer pool을 만들 수 없습니다.")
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
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let sourceBuffer = CMSampleBufferGetImageBuffer(sample) else { continue }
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
            while !input.isReadyForMoreMediaData {
                try Task.checkCancellation()
                if writer.status == .failed || writer.status == .cancelled || writer.status == .completed {
                    throw writer.error ?? CaptureError.captureFailed("노이즈 제거 writer가 종료되었습니다.")
                }
                if reader.status == .failed || reader.status == .cancelled {
                    throw reader.error ?? CaptureError.captureFailed("노이즈 제거 reader가 종료되었습니다.")
                }
                try await Task.sleep(for: .milliseconds(2))
            }
            var buffer: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil, pixelBufferPool, &buffer) == kCVReturnSuccess,
                  let buffer else {
                throw CaptureError.captureFailed("노이즈 제거 출력 buffer를 만들 수 없습니다.")
            }
            context.render(
                result.image,
                to: buffer,
                bounds: CGRect(x: 0, y: 0, width: width, height: height),
                colorSpace: CGColorSpaceCreateDeviceRGB()
            )
            guard adaptor.append(buffer, withPresentationTime: outputPTS) else {
                throw writer.error ?? CaptureError.captureFailed("노이즈 제거 frame을 기록할 수 없습니다.")
            }
            renderedFrameCount += 1
            previous = current
        }
        input.markAsFinished()
        await withCheckedContinuation { continuation in
            writer.finishWriting { continuation.resume() }
        }
        guard reader.status == .completed, writer.status == .completed else {
            throw reader.error ?? writer.error
                ?? CaptureError.captureFailed("노이즈 제거 영상 기록을 완료하지 못했습니다.")
        }
        return renderedFrameCount
    }

    private func mux(
        videoURL: URL,
        audioURL: URL?,
        outputURL: URL,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws {
        let videoAsset = AVURLAsset(url: videoURL)
        guard let video = try await videoAsset.loadTracks(withMediaType: .video).first else {
            throw CaptureError.captureFailed("노이즈 제거 결과 트랙이 없습니다.")
        }
        let duration = try await videoAsset.load(.duration)
        let composition = AVMutableComposition()
        guard let compositionVideo = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else { throw CaptureError.captureFailed("노이즈 제거 결과를 병합할 수 없습니다.") }
        try compositionVideo.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: video, at: .zero)
        compositionVideo.preferredTransform = try await video.load(.preferredTransform)
        if let audioURL {
            let audioAsset = AVURLAsset(url: audioURL)
            if let audio = try await audioAsset.loadTracks(withMediaType: .audio).first,
               let compositionAudio = composition.addMutableTrack(
                   withMediaType: .audio,
                   preferredTrackID: kCMPersistentTrackID_Invalid
               ) {
                let audioDuration = min(duration, try await audioAsset.load(.duration))
                try compositionAudio.insertTimeRange(
                    CMTimeRange(start: .zero, duration: audioDuration),
                    of: audio,
                    at: .zero
                )
            }
        }
        try? FileManager.default.removeItem(at: outputURL)
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw CaptureError.captureFailed("노이즈 제거 결과 exporter를 만들 수 없습니다.")
        }
        exporter.metadata = metadataSnapshot?.addingMediaFields([
            "videoNoiseReduction": "temporal_v1",
            "audioNoiseReduction": audioURL == nil ? "unavailable" : "ClearSceneSelectiveFusion.v1"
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
