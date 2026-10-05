@preconcurrency import AVFoundation
import Foundation

/// Trims long linear PCM audio stems to a video boundary while preserving the
/// source file and its WAV encoding settings.
public enum AudioStemBoundaryAligner {
    public struct Result: Sendable {
        public let outputURL: URL
        public let originalDurationSeconds: Double
        public let alignedDurationSeconds: Double
        public let originalFrameCount: Int64
        public let alignedFrameCount: Int64
        public let trimmedFrameCount: Int64
        public let sampleRate: Double
        public let channelCount: Int
        public let bitsPerChannel: Int
        public let isFloat: Bool

        public var trimmedDurationSeconds: Double {
            originalDurationSeconds - alignedDurationSeconds
        }
    }

    public enum AlignmentError: LocalizedError, Sendable {
        case invalidExpectedDuration
        case processingFailed(String)
        case unreadableSource(String)
        case unsupportedFormat(String)
        case emptySource
        case boundaryBelowOneFrame
        case invalidFrameCount
        case incompleteRead
        case outputMismatch

        public var errorDescription: String? {
            switch self {
            case .invalidExpectedDuration:
                "오디오 stem 경계 길이는 유한한 양수여야 합니다."
            case let .processingFailed(reason):
                "오디오 stem 경계 정렬에 실패했습니다: \(reason)"
            case let .unreadableSource(reason):
                "오디오 stem을 열 수 없습니다: \(reason)"
            case let .unsupportedFormat(reason):
                "오디오 stem 형식은 PCM trim을 지원하지 않습니다: \(reason)"
            case .emptySource:
                "오디오 stem에 PCM 프레임이 없습니다."
            case .boundaryBelowOneFrame:
                "오디오 stem 경계가 한 PCM 프레임보다 짧습니다."
            case .invalidFrameCount:
                "오디오 stem 경계의 PCM 프레임 수를 계산할 수 없습니다."
            case .incompleteRead:
                "오디오 stem을 요청한 경계까지 읽지 못했습니다."
            case .outputMismatch:
                "정렬된 오디오 stem의 PCM 형식 또는 길이가 원본 설정과 다릅니다."
            }
        }
    }

    /// Trims only when the source exceeds the expected duration. A shortened
    /// source is returned unchanged; no silence is added.
    ///
    /// File decoding and writing run on a utility-priority detached task so
    /// callers can invoke this from a UI actor without blocking it.
    public static func align(
        sourceURL: URL,
        expectedDurationSeconds: Double
    ) async throws -> Result {
        guard expectedDurationSeconds.isFinite, expectedDurationSeconds > 0 else {
            throw AlignmentError.invalidExpectedDuration
        }
        // RELPKG1005: an unstructured I/O worker needs explicit cancellation
        // ownership, including a result completed just before cancellation.
        try Task.checkCancellation()
        let worker = Task.detached(priority: .utility) {
            try Task.checkCancellation()
            return try alignSynchronously(
                sourceURL: sourceURL,
                expectedDurationSeconds: expectedDurationSeconds
            )
        }
        return try await withTaskCancellationHandler {
            let result = try await worker.value
            if Task.isCancelled {
                if result.outputURL != sourceURL {
                    await Task.detached(priority: .utility) {
                        try? FileManager.default.removeItem(at: result.outputURL)
                    }.value
                }
                throw CancellationError()
            }
            return result
        } onCancel: {
            worker.cancel()
        }
    }

    private static func alignSynchronously(
        sourceURL: URL,
        expectedDurationSeconds: Double
    ) throws -> Result {
        try Task.checkCancellation()
        let source: AVAudioFile
        do {
            source = try AVAudioFile(forReading: sourceURL)
        } catch {
            throw AlignmentError.unreadableSource(error.localizedDescription)
        }

        let sourceFormat = source.fileFormat
        let description = sourceFormat.streamDescription
        guard description.pointee.mFormatID == kAudioFormatLinearPCM else {
            throw AlignmentError.unsupportedFormat("linear PCM이 아닙니다.")
        }
        let pcm = description.pointee
        let isFloat = pcm.mFormatFlags & kAudioFormatFlagIsFloat != 0
        let bitsPerChannel = Int(pcm.mBitsPerChannel)
        let processingCommonFormat: AVAudioCommonFormat
        if isFloat {
            switch bitsPerChannel {
            case 32: processingCommonFormat = .pcmFormatFloat32
            case 64: processingCommonFormat = .pcmFormatFloat64
            default:
                throw AlignmentError.unsupportedFormat("지원하지 않는 부동소수점 PCM 깊이 \(bitsPerChannel)bit")
            }
        } else {
            switch bitsPerChannel {
            case 8, 24, 32: processingCommonFormat = .pcmFormatInt32
            case 16: processingCommonFormat = .pcmFormatInt16
            default:
                throw AlignmentError.unsupportedFormat("지원하지 않는 정수 PCM 깊이 \(bitsPerChannel)bit")
            }
        }

        let sampleRate = pcm.mSampleRate
        let channelCount = Int(pcm.mChannelsPerFrame)
        guard sampleRate.isFinite, sampleRate > 0, channelCount > 0 else {
            throw AlignmentError.unsupportedFormat("유효하지 않은 sample rate 또는 channel count")
        }
        let originalFrameCount = source.length
        guard originalFrameCount > 0 else { throw AlignmentError.emptySource }
        let originalDuration = Double(originalFrameCount) / sampleRate
        let requestedFrameValue = expectedDurationSeconds * sampleRate
        // Double(Int64.max) rounds up to 2^63, which is outside Int64's range.
        guard requestedFrameValue.isFinite, requestedFrameValue < Double(Int64.max) else {
            throw AlignmentError.invalidFrameCount
        }
        let targetFrameCount = Int64(requestedFrameValue.rounded(.down))
        if targetFrameCount >= originalFrameCount {
            return Result(
                outputURL: sourceURL,
                originalDurationSeconds: originalDuration,
                alignedDurationSeconds: originalDuration,
                originalFrameCount: originalFrameCount,
                alignedFrameCount: originalFrameCount,
                trimmedFrameCount: 0,
                sampleRate: sampleRate,
                channelCount: channelCount,
                bitsPerChannel: bitsPerChannel,
                isFloat: isFloat
            )
        }
        guard targetFrameCount > 0 else { throw AlignmentError.boundaryBelowOneFrame }

        let processingFormat: AVAudioFormat
        do {
            source.framePosition = 0
            let reopened = try AVAudioFile(
                forReading: sourceURL,
                commonFormat: processingCommonFormat,
                interleaved: true
            )
            processingFormat = reopened.processingFormat
            guard processingFormat.sampleRate == sampleRate,
                  Int(processingFormat.channelCount) == channelCount else {
                throw AlignmentError.unsupportedFormat("PCM processing format이 source와 다릅니다.")
            }
            return try writeTrimmedCopy(
                source: reopened,
                sourceURL: sourceURL,
                sourceSettings: sourceFormat.settings,
                sourceFormat: sourceFormat,
                processingFormat: processingFormat,
                expectedFrames: targetFrameCount,
                originalFrames: originalFrameCount,
                originalDuration: originalDuration,
                sampleRate: sampleRate,
                channelCount: channelCount,
                bitsPerChannel: bitsPerChannel,
                isFloat: isFloat
            )
        } catch let error as CancellationError {
            throw error
        } catch let error as AlignmentError {
            throw error
        } catch {
            throw AlignmentError.processingFailed(error.localizedDescription)
        }
    }

    private static func writeTrimmedCopy(
        source: AVAudioFile,
        sourceURL: URL,
        sourceSettings: [String: Any],
        sourceFormat: AVAudioFormat,
        processingFormat: AVAudioFormat,
        expectedFrames: Int64,
        originalFrames: Int64,
        originalDuration: Double,
        sampleRate: Double,
        channelCount: Int,
        bitsPerChannel: Int,
        isFloat: Bool
    ) throws -> Result {
        let suffix = sourceURL.pathExtension.isEmpty ? "wav" : sourceURL.pathExtension
        let outputURL = sourceURL
            .deletingLastPathComponent()
            .appendingPathComponent("\(sourceURL.deletingPathExtension().lastPathComponent)-aligned-\(UUID().uuidString).\(suffix)")

        do {
            let output = try AVAudioFile(
                forWriting: outputURL,
                settings: sourceSettings,
                commonFormat: processingFormat.commonFormat,
                interleaved: processingFormat.isInterleaved
            )
            // RELPKG1005: reuse one bounded PCM buffer instead of allocating
            // another buffer for every 8,192-frame chunk of a long recording.
            guard let buffer = AVAudioPCMBuffer(
                pcmFormat: processingFormat,
                frameCapacity: AVAudioFrameCount(min(expectedFrames, 8_192))
            ) else {
                throw AlignmentError.unsupportedFormat("PCM buffer를 만들 수 없습니다.")
            }
            var remaining = expectedFrames
            while remaining > 0 {
                try Task.checkCancellation()
                let requested = AVAudioFrameCount(min(remaining, 8_192))
                try source.read(into: buffer, frameCount: requested)
                guard buffer.frameLength > 0 else { throw AlignmentError.incompleteRead }
                try output.write(from: buffer)
                remaining -= Int64(buffer.frameLength)
            }
            output.close()
            try Task.checkCancellation()

            let aligned = try AVAudioFile(forReading: outputURL)
            guard aligned.fileFormat.streamDescription.pointee.mFormatID == kAudioFormatLinearPCM,
                  Int(aligned.fileFormat.streamDescription.pointee.mBitsPerChannel) == bitsPerChannel,
                  aligned.fileFormat.sampleRate == sourceFormat.sampleRate,
                  Int(aligned.fileFormat.channelCount) == channelCount,
                  aligned.length == expectedFrames else {
                throw AlignmentError.outputMismatch
            }
            try Task.checkCancellation()

            return Result(
                outputURL: outputURL,
                originalDurationSeconds: originalDuration,
                alignedDurationSeconds: Double(expectedFrames) / sampleRate,
                originalFrameCount: originalFrames,
                alignedFrameCount: expectedFrames,
                trimmedFrameCount: originalFrames - expectedFrames,
                sampleRate: sampleRate,
                channelCount: channelCount,
                bitsPerChannel: bitsPerChannel,
                isFloat: isFloat
            )
        } catch {
            try? FileManager.default.removeItem(at: outputURL)
            throw error
        }
    }
}
