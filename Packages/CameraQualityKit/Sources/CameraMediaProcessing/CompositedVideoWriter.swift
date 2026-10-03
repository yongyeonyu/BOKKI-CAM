@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import VideoToolbox

/// FINREV1003: One reader/writer pass for PiP plus HUD. It keeps the selected
/// main camera's codec, canvas, nominal cadence, color tags and estimated rate;
/// compressed audio samples pass through without a second audio encode.
public enum CompositedVideoWriter {
    public struct ExportError: LocalizedError, Sendable {
        public let message: String
        public var errorDescription: String? { message }
        public init(_ message: String) { self.message = message }
    }

    public static func isHDR(_ formatDescription: CMFormatDescription) -> Bool {
        let extensions = CMFormatDescriptionGetExtensions(formatDescription) as NSDictionary? ?? [:]
        guard let transferFunction = extensions[kCMFormatDescriptionExtension_TransferFunction] as? String else {
            return false
        }
        return transferFunction == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String)
            || transferFunction == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String)
    }

    public static func export(
        composition: AVComposition,
        videoComposition: AVVideoComposition,
        mainVideoTrack: AVAssetTrack,
        duration: CMTime,
        outputURL: URL,
        metadata: [AVMetadataItem],
        requestedBitRate: Int?,
        progress: (@Sendable (Double) -> Void)?
    ) async throws {
        let descriptions = try await mainVideoTrack.load(.formatDescriptions)
        guard let sourceFormat = descriptions.first else {
            throw ExportError("선택된 메인 카메라의 출력 형식을 읽을 수 없습니다.")
        }
        let codec: AVVideoCodecType
        switch CMFormatDescriptionGetMediaSubType(sourceFormat) {
        case kCMVideoCodecType_H264: codec = .h264
        case kCMVideoCodecType_HEVC: codec = .hevc
        default:
            throw ExportError("선택된 메인 카메라의 코덱을 합성 인코더가 지원하지 않습니다.")
        }
        let extensions = CMFormatDescriptionGetExtensions(sourceFormat) as NSDictionary? ?? [:]
        let transferFunction = extensions[kCMFormatDescriptionExtension_TransferFunction] as? String
        let isHDR = isHDR(sourceFormat)
        let pixelFormat = isHDR
            ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            : kCVPixelFormatType_32BGRA

        let reader = try AVAssetReader(asset: composition)
        reader.timeRange = CMTimeRange(start: .zero, duration: duration)
        let videoTracks = try await composition.loadTracks(withMediaType: .video)
        guard !videoTracks.isEmpty else {
            throw ExportError("PiP 합성 입력에 영상 트랙이 없습니다.")
        }
        let videoOutput = AVAssetReaderVideoCompositionOutput(
            videoTracks: videoTracks,
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: Int(pixelFormat)]
        )
        videoOutput.videoComposition = videoComposition
        guard reader.canAdd(videoOutput) else {
            throw ExportError("PiP 영상 reader 출력을 추가할 수 없습니다.")
        }
        reader.add(videoOutput)

        let audioTrack = try await composition.loadTracks(withMediaType: .audio).first
        let audioOutput: AVAssetReaderTrackOutput?
        let audioInput: AVAssetWriterInput?
        if let audioTrack {
            let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
            guard reader.canAdd(output) else {
                throw ExportError("PiP 오디오 reader 출력을 추가할 수 없습니다.")
            }
            reader.add(output)
            audioOutput = output
            let audioDescriptions = try await audioTrack.load(.formatDescriptions)
            let input = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: nil,
                sourceFormatHint: audioDescriptions.first
            )
            input.expectsMediaDataInRealTime = false
            audioInput = input
        } else {
            audioOutput = nil
            audioInput = nil
        }

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
        writer.metadata = metadata
        let estimatedDataRate = try await mainVideoTrack.load(.estimatedDataRate)
        let nominalRate = try await mainVideoTrack.load(.nominalFrameRate)
        var compression: [String: Any] = [:]
        if isHDR {
            compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel
            compression[kVTCompressionPropertyKey_HDRMetadataInsertionMode as String] = kVTHDRMetadataInsertionMode_Auto
        }
        let targetBitRate: Double
        if let requestedBitRate, requestedBitRate > 0 {
            targetBitRate = Double(requestedBitRate)
        } else {
            targetBitRate = Double(estimatedDataRate)
        }
        if targetBitRate.isFinite, targetBitRate > 0 {
            compression[AVVideoAverageBitRateKey] = Int(targetBitRate.rounded())
        }
        if nominalRate.isFinite, nominalRate > 0 {
            compression[AVVideoExpectedSourceFrameRateKey] = Int(nominalRate.rounded())
        }
        var videoSettings: [String: Any] = [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: Int(videoComposition.renderSize.width),
            AVVideoHeightKey: Int(videoComposition.renderSize.height)
        ]
        if !compression.isEmpty {
            videoSettings[AVVideoCompressionPropertiesKey] = compression
        }
        var colorProperties: [String: String] = [:]
        if let value = extensions[kCMFormatDescriptionExtension_ColorPrimaries] as? String {
            colorProperties[AVVideoColorPrimariesKey] = value
        }
        if let transferFunction {
            colorProperties[AVVideoTransferFunctionKey] = transferFunction
        }
        if let value = extensions[kCMFormatDescriptionExtension_YCbCrMatrix] as? String {
            colorProperties[AVVideoYCbCrMatrixKey] = value
        }
        if !colorProperties.isEmpty {
            videoSettings[AVVideoColorPropertiesKey] = colorProperties
        }
        let videoInput = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: videoSettings,
            sourceFormatHint: sourceFormat
        )
        videoInput.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: Int(pixelFormat),
                kCVPixelBufferWidthKey as String: Int(videoComposition.renderSize.width),
                kCVPixelBufferHeightKey as String: Int(videoComposition.renderSize.height),
                kCVPixelBufferIOSurfacePropertiesKey as String: [:]
            ]
        )
        guard writer.canAdd(videoInput) else {
            throw ExportError("PiP 영상 writer 입력을 추가할 수 없습니다.")
        }
        writer.add(videoInput)
        if let audioInput {
            guard writer.canAdd(audioInput) else {
                throw ExportError("PiP 오디오 writer 입력을 추가할 수 없습니다.")
            }
            writer.add(audioInput)
        }
        guard writer.startWriting() else {
            throw writer.error ?? ExportError("PiP writer를 시작할 수 없습니다.")
        }
        guard reader.startReading() else {
            writer.cancelWriting()
            throw reader.error ?? ExportError("PiP reader를 시작할 수 없습니다.")
        }
        writer.startSession(atSourceTime: .zero)

        do {
            try await withTaskCancellationHandler {
                var pendingAudio: CMSampleBuffer?
                var audioEnded = audioOutput == nil
                let clock = ContinuousClock()
                var lastProgressAt = clock.now
                while let videoSample = videoOutput.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard let imageBuffer = CMSampleBufferGetImageBuffer(videoSample) else {
                    throw ExportError("PiP 합성 결과 프레임에 픽셀 버퍼가 없습니다.")
                }
                while !videoInput.isReadyForMoreMediaData {
                    try Task.checkCancellation()
                    if writer.status == .failed {
                        throw writer.error ?? ExportError("PiP video writer stopped accepting frames.")
                    }
                    try await Task.sleep(for: .milliseconds(2))
                }
                let presentationTime = CMSampleBufferGetPresentationTimeStamp(videoSample)
                guard adaptor.append(imageBuffer, withPresentationTime: presentationTime) else {
                    throw writer.error ?? ExportError("PiP 영상 프레임을 저장할 수 없습니다.")
                }
                let now = clock.now
                if duration.seconds > 0,
                   presentationTime.isNumeric,
                   lastProgressAt.duration(to: now) >= .milliseconds(100) {
                    progress?(min(0.99, max(0, presentationTime.seconds / duration.seconds)))
                    lastProgressAt = now
                }

                while let audioOutput, let audioInput, !audioEnded {
                    if pendingAudio == nil {
                        pendingAudio = audioOutput.copyNextSampleBuffer()
                        if pendingAudio == nil {
                            audioEnded = true
                            break
                        }
                    }
                    guard let sample = pendingAudio else { break }
                    let audioPTS = CMSampleBufferGetPresentationTimeStamp(sample)
                    let videoEnd = CMTimeAdd(presentationTime, CMSampleBufferGetDuration(videoSample))
                    if audioPTS.isNumeric, CMTimeCompare(audioPTS, videoEnd) > 0 { break }
                    while !audioInput.isReadyForMoreMediaData {
                        try Task.checkCancellation()
                        if writer.status == .failed {
                            throw writer.error ?? ExportError("PiP audio writer stopped accepting samples.")
                        }
                        try await Task.sleep(for: .milliseconds(2))
                    }
                    guard audioInput.append(sample) else {
                        throw writer.error ?? ExportError("PiP 오디오 샘플을 저장할 수 없습니다.")
                    }
                    pendingAudio = nil
                }
            }
            while let audioOutput, let audioInput, !audioEnded {
                if pendingAudio == nil {
                    pendingAudio = audioOutput.copyNextSampleBuffer()
                    if pendingAudio == nil {
                        audioEnded = true
                        break
                    }
                }
                guard let sample = pendingAudio else { break }
                while !audioInput.isReadyForMoreMediaData {
                    try Task.checkCancellation()
                    if writer.status == .failed {
                        throw writer.error ?? ExportError("PiP audio writer stopped accepting samples.")
                    }
                    try await Task.sleep(for: .milliseconds(2))
                }
                guard audioInput.append(sample) else {
                    throw writer.error ?? ExportError("PiP 오디오 샘플을 저장할 수 없습니다.")
                }
                pendingAudio = nil
            }
            guard reader.status == .completed else {
                throw reader.error ?? ExportError("PiP reader가 완료되지 않았습니다.")
            }
            try Task.checkCancellation()
            videoInput.markAsFinished()
            audioInput?.markAsFinished()
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                writer.finishWriting {
                    if writer.status == .completed {
                        continuation.resume()
                    } else {
                        continuation.resume(throwing: writer.error ?? ExportError("PiP 파일을 마무리하지 못했습니다."))
                    }
                }
            }
            progress?(1)
            } onCancel: {
                reader.cancelReading()
                writer.cancelWriting()
            }
        } catch {
            reader.cancelReading()
            writer.cancelWriting()
            throw error
        }
    }
}
