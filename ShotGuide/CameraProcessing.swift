@preconcurrency import AVFoundation
import CameraCore
import CameraOverlayKit
import CoreImage
import CoreVideo
import Foundation
import ImageIO
import ImagePipeline
import LUTKit
@preconcurrency import UIKit
import UniformTypeIdentifiers
import Vision

struct DualAspectDerivative: Codable, Equatable, Sendable {
    let aspectRatio: String
    let fileURL: URL
    let cropX: Double
    let cropY: Double
    let cropWidth: Double
    let cropHeight: Double
    let outputWidth: Int
    let outputHeight: Int
}

struct DualAspectCaptureSet: Codable, Equatable, Sendable {
    let captureID: String
    let masterURL: URL
    let vertical: DualAspectDerivative
    let horizontal: DualAspectDerivative
    let manifestURL: URL
}

struct UnusedAudioCompanionMovie: Equatable, Sendable {
    let wavURL: URL
    let movieURL: URL
}

struct MediaSampleTimeline: Equatable, Sendable {
    let sampleCount: Int
    let firstPresentationSeconds: Double
    let minimumPresentationSeconds: Double
    let lastPresentationSeconds: Double
    let maximumEndSeconds: Double
    let maximumRegressionSeconds: Double
}

struct MovieTrackReadback: Equatable, Sendable {
    let durationSeconds: Double
    let video: MediaSampleTimeline
    let audio: [MediaSampleTimeline]

    var firstAudioPresentationSeconds: Double? {
        audio.map(\.minimumPresentationSeconds).min()
    }

    var lastAudioEndSeconds: Double? {
        audio.map(\.maximumEndSeconds).max()
    }

    var audioSampleCount: Int {
        audio.reduce(0) { $0 + $1.sampleCount }
    }
}

enum MediaTrackReadback {
    private static let startToleranceSeconds = 0.12
    static let durationToleranceSeconds = 0.35
    private static let audioRegressionToleranceSeconds = 0.001
    private static let videoRegressionToleranceSeconds = 0.25

    static func validateMovie(
        at url: URL,
        expectsAudio: Bool,
        label: String
    ) async throws -> MovieTrackReadback {
        let asset = AVURLAsset(url: url)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw CaptureError.captureFailed("\(label) 영상 트랙이 없습니다.")
        }
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard !expectsAudio || !audioTracks.isEmpty else {
            throw CaptureError.captureFailed("\(label) 오디오 트랙이 없습니다.")
        }
        let duration = try await asset.load(.duration)
        guard duration.isNumeric, duration.seconds.isFinite, duration.seconds > 0 else {
            throw CaptureError.captureFailed("\(label) 재생 시간이 유효하지 않습니다.")
        }

        let video = try await timeline(asset: asset, track: videoTrack, label: "\(label) 영상")
        try validate(
            video,
            label: "\(label) 영상",
            regressionToleranceSeconds: videoRegressionToleranceSeconds
        )
        var audio: [MediaSampleTimeline] = []
        for (index, track) in audioTracks.enumerated() {
            let summary = try await timeline(
                asset: asset,
                track: track,
                label: "\(label) 오디오 \(index + 1)"
            )
            try validate(
                summary,
                label: "\(label) 오디오 \(index + 1)",
                regressionToleranceSeconds: audioRegressionToleranceSeconds
            )
            audio.append(summary)
        }

        if let audioStart = audio.map(\.minimumPresentationSeconds).min() {
            let startSkew = abs(audioStart - video.minimumPresentationSeconds)
            guard startSkew <= startToleranceSeconds else {
                throw CaptureError.captureFailed("\(label) 오디오와 영상 시작 PTS가 일치하지 않습니다.")
            }
        }
        if let audioEnd = audio.map(\.maximumEndSeconds).max() {
            let endSkew = abs(audioEnd - video.maximumEndSeconds)
            guard endSkew <= durationToleranceSeconds else {
                throw CaptureError.captureFailed("\(label) 오디오와 영상 길이가 일치하지 않습니다.")
            }
        }
        return MovieTrackReadback(
            durationSeconds: duration.seconds,
            video: video,
            audio: audio
        )
    }

    static func validateAudio(
        at url: URL,
        expectedDurationSeconds: Double,
        label: String
    ) async throws -> MediaSampleTimeline {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw CaptureError.captureFailed("\(label) 오디오 트랙이 없습니다.")
        }
        let duration = try await asset.load(.duration)
        guard duration.isNumeric, duration.seconds.isFinite, duration.seconds > 0 else {
            throw CaptureError.captureFailed("\(label) 재생 시간이 유효하지 않습니다.")
        }
        let summary = try await timeline(asset: asset, track: track, label: label)
        try validate(
            summary,
            label: label,
            regressionToleranceSeconds: audioRegressionToleranceSeconds
        )
        guard abs(summary.maximumEndSeconds - expectedDurationSeconds) <= durationToleranceSeconds else {
            throw CaptureError.captureFailed("\(label)와 영상 길이가 일치하지 않습니다.")
        }
        return summary
    }

    private static func timeline(
        asset: AVAsset,
        track: AVAssetTrack,
        label: String
    ) async throws -> MediaSampleTimeline {
        let timeRange = try await track.load(.timeRange)
        guard timeRange.start.isNumeric,
              timeRange.duration.isNumeric,
              timeRange.start.seconds.isFinite,
              timeRange.duration.seconds.isFinite,
              timeRange.duration.seconds > 0 else {
            throw CaptureError.captureFailed("\(label) 트랙 시간이 유효하지 않습니다.")
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw CaptureError.captureFailed("\(label) sample reader를 구성할 수 없습니다.")
        }
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error ?? CaptureError.captureFailed("\(label) sample reader를 시작할 수 없습니다.")
        }

        var sampleCount = 0
        var first = 0.0
        var minimum = Double.greatestFiniteMagnitude
        var last = 0.0
        var maximumEnd = -Double.greatestFiniteMagnitude
        var previous: Double?
        var maximumRegression = 0.0
        while let sample = output.copyNextSampleBuffer() {
            guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
            let presentationTime = CMSampleBufferGetOutputPresentationTimeStamp(sample)
            guard presentationTime.isNumeric, presentationTime.seconds.isFinite else {
                reader.cancelReading()
                throw CaptureError.captureFailed("\(label) sample PTS가 유효하지 않습니다.")
            }
            let presentationSeconds = presentationTime.seconds
            if sampleCount == 0 { first = presentationSeconds }
            minimum = min(minimum, presentationSeconds)
            if let previous {
                maximumRegression = max(maximumRegression, previous - presentationSeconds)
            }
            previous = presentationSeconds
            last = presentationSeconds
            let sampleDuration = CMSampleBufferGetOutputDuration(sample)
            let endSeconds = sampleDuration.isNumeric && sampleDuration.seconds.isFinite
                ? presentationSeconds + max(0, sampleDuration.seconds)
                : presentationSeconds
            maximumEnd = max(maximumEnd, endSeconds)
            sampleCount += 1
        }
        guard reader.status == .completed else {
            throw reader.error ?? CaptureError.captureFailed("\(label) sample readback이 완료되지 않았습니다.")
        }
        guard sampleCount > 0 else {
            throw CaptureError.captureFailed("\(label) sample이 없습니다.")
        }

        let trackStart = timeRange.start.seconds
        let trackEnd = CMTimeRangeGetEnd(timeRange).seconds
        guard abs(minimum - trackStart) <= startToleranceSeconds,
              abs(maximumEnd - trackEnd) <= durationToleranceSeconds else {
            throw CaptureError.captureFailed("\(label) sample PTS와 트랙 범위가 일치하지 않습니다.")
        }
        return MediaSampleTimeline(
            sampleCount: sampleCount,
            firstPresentationSeconds: first,
            minimumPresentationSeconds: minimum,
            lastPresentationSeconds: last,
            maximumEndSeconds: maximumEnd,
            maximumRegressionSeconds: maximumRegression
        )
    }

    private static func validate(
        _ timeline: MediaSampleTimeline,
        label: String,
        regressionToleranceSeconds: Double
    ) throws {
        guard abs(timeline.minimumPresentationSeconds) <= startToleranceSeconds else {
            throw CaptureError.captureFailed("\(label) sample 시작 PTS가 0 기준이 아닙니다.")
        }
        guard timeline.maximumRegressionSeconds <= regressionToleranceSeconds else {
            throw CaptureError.captureFailed("\(label) sample PTS가 역행했습니다.")
        }
    }
}

enum AudioCompanionMovieBackground: Sendable {
    case black
    case white
}

struct AudioCompanionMovieReadback: Equatable, Sendable {
    let durationSeconds: Double
    let audioStartSeconds: Double
    let videoStartSeconds: Double
    let bitsPerChannel: UInt32
}

enum AudioCompanionMovieReadbackValidator {
    static func validate(
        at url: URL,
        background: AudioCompanionMovieBackground
    ) async throws -> AudioCompanionMovieReadback {
        try Task.checkCancellation()
        let asset = AVURLAsset(url: url)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard videoTracks.count == 1, audioTracks.count == 1,
              let videoTrack = videoTracks.first,
              let audioTrack = audioTracks.first else {
            throw CaptureError.captureFailed("오디오 동반 MOV의 track 구성이 올바르지 않습니다.")
        }
        let audioDescriptions = try await audioTrack.load(.formatDescriptions)
        guard let audioDescription = audioDescriptions.first,
              let stream = CMAudioFormatDescriptionGetStreamBasicDescription(
                audioDescription
              )?.pointee,
              stream.mFormatID == kAudioFormatLinearPCM,
              stream.mBitsPerChannel == 24 else {
            throw CaptureError.captureFailed("오디오 동반 MOV가 24-bit PCM이 아닙니다.")
        }
        let audioRange = try await audioTrack.load(.timeRange)
        let videoRange = try await videoTrack.load(.timeRange)
        guard audioRange.start.isNumeric,
              videoRange.start.isNumeric,
              abs(audioRange.start.seconds) <= 0.005,
              abs(videoRange.start.seconds) <= 0.005,
              audioRange.duration.isNumeric,
              videoRange.duration.isNumeric,
              audioRange.duration.seconds > 0,
              abs(audioRange.duration.seconds - videoRange.duration.seconds) <= 0.35 else {
            throw CaptureError.captureFailed("오디오 동반 MOV의 공통 PTS 또는 길이가 올바르지 않습니다.")
        }

        let audioReader = try AVAssetReader(asset: asset)
        let audioOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
        guard audioReader.canAdd(audioOutput) else {
            throw CaptureError.captureFailed("오디오 동반 MOV의 audio readback을 구성할 수 없습니다.")
        }
        audioReader.add(audioOutput)
        guard audioReader.startReading(),
              let firstAudioSample = audioOutput.copyNextSampleBuffer(),
              abs(CMSampleBufferGetPresentationTimeStamp(firstAudioSample).seconds) <= 0.005 else {
            throw audioReader.error
                ?? CaptureError.captureFailed("오디오 동반 MOV의 첫 audio sample을 확인할 수 없습니다.")
        }
        audioReader.cancelReading()

        let videoReader = try AVAssetReader(asset: asset)
        let videoOutput = AVAssetReaderTrackOutput(
            track: videoTrack,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]
        )
        guard videoReader.canAdd(videoOutput) else {
            throw CaptureError.captureFailed("오디오 동반 MOV의 video readback을 구성할 수 없습니다.")
        }
        videoReader.add(videoOutput)
        guard videoReader.startReading(),
              let firstVideoSample = videoOutput.copyNextSampleBuffer(),
              let pixelBuffer = CMSampleBufferGetImageBuffer(firstVideoSample) else {
            throw videoReader.error
                ?? CaptureError.captureFailed("오디오 동반 MOV의 첫 video frame을 확인할 수 없습니다.")
        }
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly)
            videoReader.cancelReading()
        }
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            throw CaptureError.captureFailed("오디오 동반 MOV의 pixel을 읽을 수 없습니다.")
        }
        let bytes = baseAddress.assumingMemoryBound(to: UInt8.self)
        let x = CVPixelBufferGetWidth(pixelBuffer) / 2
        let y = CVPixelBufferGetHeight(pixelBuffer) / 2
        let offset = y * CVPixelBufferGetBytesPerRow(pixelBuffer) + x * 4
        let channels = [bytes[offset], bytes[offset + 1], bytes[offset + 2]]
        switch background {
        case .black:
            guard channels.allSatisfy({ $0 < 16 }) else {
                throw CaptureError.captureFailed("미배정 route MOV가 순수 검정 화면이 아닙니다.")
            }
        case .white:
            guard channels.allSatisfy({ $0 > 235 }) else {
                throw CaptureError.captureFailed("최종 mix MOV가 순수 흰 화면이 아닙니다.")
            }
        }
        return AudioCompanionMovieReadback(
            durationSeconds: audioRange.duration.seconds,
            audioStartSeconds: audioRange.start.seconds,
            videoStartSeconds: videoRange.start.seconds,
            bitsPerChannel: stream.mBitsPerChannel
        )
    }
}

actor AudioCompanionMovieProcessor {
    func process(
        wavURL: URL,
        metadataSnapshot: CaptureMetadataSnapshot? = nil
    ) async throws -> UnusedAudioCompanionMovie {
        let outputURL = wavURL.deletingPathExtension()
            .appendingPathExtension("audio.mov")
        try await render(
            sourceURLs: [wavURL],
            outputURL: outputURL,
            backgroundGray: 0,
            metadataSnapshot: metadataSnapshot,
            context: "미사용 마이크 동반 MOV"
        )
        _ = try await AudioCompanionMovieReadbackValidator.validate(
            at: outputURL,
            background: .black
        )
        return UnusedAudioCompanionMovie(wavURL: wavURL, movieURL: outputURL)
    }

    func processFinalMix(
        sources: [DualCaptureAudioOutputSource],
        outputURL: URL,
        metadataSnapshot: CaptureMetadataSnapshot? = nil
    ) async throws -> URL {
        guard !sources.isEmpty else {
            throw CaptureError.captureFailed("최종 믹스에 사용할 실제 마이크 입력이 없습니다.")
        }
        try await render(
            sourceURLs: sources.map(\.sourceURL),
            outputURL: outputURL,
            backgroundGray: 1,
            metadataSnapshot: metadataSnapshot,
            context: "최종 믹스 동반 MOV"
        )
        _ = try await AudioCompanionMovieReadbackValidator.validate(
            at: outputURL,
            background: .white
        )
        return outputURL
    }

    private func render(
        sourceURLs: [URL],
        outputURL: URL,
        backgroundGray: CGFloat,
        metadataSnapshot: CaptureMetadataSnapshot?,
        context: String
    ) async throws {
        try Task.checkCancellation()
        var seenURLs = Set<URL>()
        let uniqueSourceURLs = sourceURLs.filter { seenURLs.insert($0).inserted }
        let composition = AVMutableComposition()
        var compositionTracks: [AVMutableCompositionTrack] = []
        var duration = CMTime.zero
        for sourceURL in uniqueSourceURLs {
            let asset = AVURLAsset(url: sourceURL)
            guard let sourceTrack = try await asset.loadTracks(withMediaType: .audio).first else {
                throw CaptureError.captureFailed("\(context)의 오디오 트랙을 찾을 수 없습니다.")
            }
            let sourceRange = try await sourceTrack.load(.timeRange)
            guard sourceRange.duration.isNumeric, sourceRange.duration.seconds > 0,
                  let compositionTrack = composition.addMutableTrack(
                    withMediaType: .audio,
                    preferredTrackID: kCMPersistentTrackID_Invalid
                  ) else {
                throw CaptureError.captureFailed("\(context)의 오디오 길이가 올바르지 않습니다.")
            }
            try compositionTrack.insertTimeRange(sourceRange, of: sourceTrack, at: .zero)
            compositionTracks.append(compositionTrack)
            if CMTimeCompare(sourceRange.duration, duration) > 0 {
                duration = sourceRange.duration
            }
        }
        guard !compositionTracks.isEmpty, duration.isNumeric, duration.seconds > 0 else {
            throw CaptureError.captureFailed("\(context)의 유효한 오디오 입력이 없습니다.")
        }

        let audioMix = AVMutableAudioMix()
        let volume = Float(1) / Float(compositionTracks.count)
        audioMix.inputParameters = compositionTracks.map { track in
            let parameters = AVMutableAudioMixInputParameters(track: track)
            parameters.setVolume(volume, at: .zero)
            return parameters
        }
        let reader = try AVAssetReader(asset: composition)
        let readerAudioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let audioOutput = AVAssetReaderAudioMixOutput(
            audioTracks: compositionTracks,
            audioSettings: readerAudioSettings
        )
        audioOutput.audioMix = audioMix
        audioOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(audioOutput) else {
            throw CaptureError.captureFailed("\(context) reader를 구성할 수 없습니다.")
        }
        reader.add(audioOutput)

        try? FileManager.default.removeItem(at: outputURL)
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
        writer.metadata = metadataSnapshot?.quickTimeMetadataItems ?? []
        let videoInput = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: 1_280,
                AVVideoHeightKey: 720,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 450_000,
                    AVVideoExpectedSourceFrameRateKey: 1,
                    AVVideoMaxKeyFrameIntervalKey: 1
                ]
            ]
        )
        videoInput.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 1_280,
                kCVPixelBufferHeightKey as String: 720,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:]
            ]
        )
        let writerAudioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 24,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let audioInput = AVAssetWriterInput(
            mediaType: .audio,
            outputSettings: writerAudioSettings
        )
        audioInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(videoInput), writer.canAdd(audioInput) else {
            throw CaptureError.captureFailed("\(context) writer를 구성할 수 없습니다.")
        }
        writer.add(videoInput)
        writer.add(audioInput)
        guard writer.startWriting() else {
            throw writer.error ?? CaptureError.captureFailed("\(context) writer를 시작할 수 없습니다.")
        }
        guard reader.startReading() else {
            writer.cancelWriting()
            throw reader.error ?? CaptureError.captureFailed("\(context) reader를 시작할 수 없습니다.")
        }
        writer.startSession(atSourceTime: .zero)
        var didComplete = false
        defer {
            if !didComplete {
                if reader.status == .reading { reader.cancelReading() }
                if writer.status == .writing { writer.cancelWriting() }
                try? FileManager.default.removeItem(at: outputURL)
            }
        }

        let frame = try makeSolidFrame(gray: backgroundGray, context: context)
        try await append(
            frame,
            to: adaptor,
            input: videoInput,
            writer: writer,
            reader: reader,
            at: .zero,
            context: context
        )
        let lastFrameTime = CMTime(
            seconds: max(duration.seconds - 1.0 / 30.0, 1.0 / 30.0),
            preferredTimescale: 600
        )
        try await append(
            frame,
            to: adaptor,
            input: videoInput,
            writer: writer,
            reader: reader,
            at: lastFrameTime,
            context: context
        )
        videoInput.markAsFinished()

        while let sampleBuffer = audioOutput.copyNextSampleBuffer() {
            try Task.checkCancellation()
            try await waitUntilReadyForMediaData(
                audioInput,
                writer: writer,
                reader: reader,
                context: "\(context) 오디오"
            )
            guard audioInput.append(sampleBuffer) else {
                throw writer.error ?? CaptureError.captureFailed("\(context)에 오디오를 기록할 수 없습니다.")
            }
        }
        guard reader.status == .completed else {
            throw reader.error ?? CaptureError.captureFailed("\(context) 읽기가 완료되지 않았습니다.")
        }
        audioInput.markAsFinished()
        writer.endSession(atSourceTime: duration)
        try Task.checkCancellation()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw writer.error ?? CaptureError.captureFailed("\(context)가 완료되지 않았습니다.")
        }
        didComplete = true
    }

    private func append(
        _ buffer: CVPixelBuffer,
        to adaptor: AVAssetWriterInputPixelBufferAdaptor,
        input: AVAssetWriterInput,
        writer: AVAssetWriter,
        reader: AVAssetReader,
        at time: CMTime,
        context: String
    ) async throws {
        try await waitUntilReadyForMediaData(
            input,
            writer: writer,
            reader: reader,
            context: "영상"
        )
        guard adaptor.append(buffer, withPresentationTime: time) else {
            throw CaptureError.captureFailed("\(context)의 단색 화면을 기록할 수 없습니다.")
        }
    }

    private func waitUntilReadyForMediaData(
        _ input: AVAssetWriterInput,
        writer: AVAssetWriter?,
        reader: AVAssetReader?,
        context: String
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while !input.isReadyForMoreMediaData {
            try Task.checkCancellation()
            if writer?.status == .failed || writer?.status == .cancelled
                || reader?.status == .failed || reader?.status == .cancelled {
                throw writer?.error ?? reader?.error
                    ?? CaptureError.captureFailed("\(context) 입력이 중단되었습니다.")
            }
            guard clock.now < deadline else {
                throw CaptureError.captureFailed(
                    "\(context) 입력 대기가 5초를 초과했습니다."
                )
            }
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    private func makeSolidFrame(gray: CGFloat, context: String) throws -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            1_280,
            720,
            kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let pixelBuffer else {
            throw CaptureError.captureFailed("\(context) frame buffer를 만들 수 없습니다.")
        }
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer),
              let context = CGContext(
                data: baseAddress,
                width: 1_280,
                height: 720,
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue
                    | CGImageAlphaInfo.premultipliedFirst.rawValue
              ) else {
            throw CaptureError.captureFailed("\(context) 화면을 만들 수 없습니다.")
        }
        context.setFillColor(CGColor(gray: min(max(gray, 0), 1), alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1_280, height: 720))
        return pixelBuffer
    }
}

actor DualAspectVideoProcessor {
    func process(
        sourceURL: URL,
        aspectRatio: CameraAspectRatio,
        metadataSnapshot: CaptureMetadataSnapshot? = nil
    ) async throws -> DualAspectDerivative {
        let target: AspectRatio = switch aspectRatio {
        case .fourByThree: .fourByThree
        case .sixteenByNine: .sixteenByNine
        case .oneByOne: .oneByOne
        case .nineBySixteen: .nineBySixteen
        }
        let directory = try makeDirectory(captureID: UUID().uuidString)
        let outputURL = directory.appendingPathComponent("video-\(aspectRatio.rawValue.replacingOccurrences(of: ":", with: "x")).mov")
        let derivative = try await export(
            sourceURL: sourceURL,
            targetRatio: Self.ratio(for: target),
            aspectRatioLabel: target.rawValue,
            preferredOutputSize: nil,
            expectsPortrait: target == .nineBySixteen,
            center: CGPoint(x: 0.5, y: 0.5),
            outputURL: outputURL,
            metadataSnapshot: metadataSnapshot
        )
        try? FileManager.default.removeItem(at: sourceURL)
        return derivative
    }

    func process(
        sourceURL: URL,
        verticalResolution: CaptureVideoResolution = .hd1080,
        horizontalResolution: CaptureVideoResolution = .hd1080,
        verticalCenter: CGPoint = CGPoint(x: 0.5, y: 0.5),
        horizontalCenter: CGPoint = CGPoint(x: 0.5, y: 0.5),
        metadataSnapshot: CaptureMetadataSnapshot? = nil
    ) async throws -> DualAspectCaptureSet {
        let captureID = UUID().uuidString
        let directory = try makeDirectory(captureID: captureID)
        let masterURL = directory.appendingPathComponent("master.mov")
        try FileManager.default.copyItem(at: sourceURL, to: masterURL)

        let verticalURL = directory.appendingPathComponent("vertical-9x16.mov")
        let horizontalURL = directory.appendingPathComponent("horizontal-16x9.mov")
        let verticalOutput = Self.outputDescriptor(
            resolution: verticalResolution,
            portrait: true
        )
        let horizontalOutput = Self.outputDescriptor(
            resolution: horizontalResolution,
            portrait: false
        )
        async let vertical = export(
            sourceURL: masterURL,
            targetRatio: verticalOutput.ratio,
            aspectRatioLabel: verticalOutput.label,
            preferredOutputSize: verticalOutput.size,
            expectsPortrait: true,
            center: verticalCenter,
            outputURL: verticalURL,
            metadataSnapshot: metadataSnapshot?.addingMediaFields(["outputRole": "vertical"])
        )
        async let horizontal = export(
            sourceURL: masterURL,
            targetRatio: horizontalOutput.ratio,
            aspectRatioLabel: horizontalOutput.label,
            preferredOutputSize: horizontalOutput.size,
            expectsPortrait: false,
            center: horizontalCenter,
            outputURL: horizontalURL,
            metadataSnapshot: metadataSnapshot?.addingMediaFields(["outputRole": "horizontal"])
        )
        let derivatives = try await (vertical, horizontal)
        let manifestURL = directory.appendingPathComponent("dual-aspect.json")
        let set = DualAspectCaptureSet(
            captureID: captureID,
            masterURL: masterURL,
            vertical: derivatives.0,
            horizontal: derivatives.1,
            manifestURL: manifestURL
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(set).write(to: manifestURL, options: .atomic)
        try? FileManager.default.removeItem(at: sourceURL)
        return set
    }

    func process(
        verticalSourceURL: URL,
        horizontalSourceURL: URL,
        verticalResolution: CaptureVideoResolution = .hd1080,
        horizontalResolution: CaptureVideoResolution = .hd1080,
        verticalCenter: CGPoint = CGPoint(x: 0.5, y: 0.5),
        horizontalCenter: CGPoint = CGPoint(x: 0.5, y: 0.5),
        metadataSnapshot: CaptureMetadataSnapshot? = nil
    ) async throws -> (vertical: DualAspectDerivative, horizontal: DualAspectDerivative) {
        let captureID = UUID().uuidString
        let directory = try makeDirectory(captureID: captureID)
        let verticalURL = directory.appendingPathComponent("vertical-9x16.mov")
        let horizontalURL = directory.appendingPathComponent("horizontal-16x9.mov")
        let verticalOutput = Self.outputDescriptor(
            resolution: verticalResolution,
            portrait: true
        )
        let horizontalOutput = Self.outputDescriptor(
            resolution: horizontalResolution,
            portrait: false
        )
        let vertical = try await export(
            sourceURL: verticalSourceURL,
            targetRatio: verticalOutput.ratio,
            aspectRatioLabel: verticalOutput.label,
            preferredOutputSize: verticalOutput.size,
            expectsPortrait: true,
            center: verticalCenter,
            outputURL: verticalURL,
            metadataSnapshot: metadataSnapshot?.addingMediaFields(["outputRole": "vertical"])
        )
        let horizontal = try await export(
            sourceURL: horizontalSourceURL,
            targetRatio: horizontalOutput.ratio,
            aspectRatioLabel: horizontalOutput.label,
            preferredOutputSize: horizontalOutput.size,
            expectsPortrait: false,
            center: horizontalCenter,
            outputURL: horizontalURL,
            metadataSnapshot: metadataSnapshot?.addingMediaFields(["outputRole": "horizontal"])
        )
        try? FileManager.default.removeItem(at: verticalSourceURL)
        if horizontalSourceURL != verticalSourceURL {
            try? FileManager.default.removeItem(at: horizontalSourceURL)
        }
        return (vertical, horizontal)
    }

    private func export(
        sourceURL: URL,
        targetRatio: CGFloat,
        aspectRatioLabel: String,
        preferredOutputSize: CGSize?,
        expectsPortrait: Bool?,
        center: CGPoint,
        outputURL: URL,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws -> DualAspectDerivative {
        let asset = AVURLAsset(url: sourceURL)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw CaptureError.captureFailed("동시비율 원본 영상 트랙을 찾을 수 없습니다.")
        }
        let naturalSize = try await videoTrack.load(.naturalSize)
        let preferredTransform = try await videoTrack.load(.preferredTransform)
        let duration = try await asset.load(.duration)
        let nominalFrameRate = try await videoTrack.load(.nominalFrameRate)
        let displayRect = CGRect(origin: .zero, size: naturalSize)
            .applying(preferredTransform)
            .standardized
        guard displayRect.width > 0, displayRect.height > 0, duration.isNumeric else {
            throw CaptureError.captureFailed("동시비율 원본 영상의 크기 또는 시간이 유효하지 않습니다.")
        }
        let crop = Self.cropRect(
            source: displayRect,
            targetRatio: targetRatio,
            center: center
        )
        let maximumOutput = displayRect.size
        let composition = AVMutableComposition()
        guard let compositionVideo = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else { throw CaptureError.captureFailed("동시비율 영상 트랙을 만들 수 없습니다.") }
        try compositionVideo.insertTimeRange(
            CMTimeRange(start: .zero, duration: duration),
            of: videoTrack,
            at: .zero
        )
        let sourceAudio = try await asset.loadTracks(withMediaType: .audio).first
        if let sourceAudio,
           let compositionAudio = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
           ) {
            try compositionAudio.insertTimeRange(
                CMTimeRange(start: .zero, duration: duration),
                of: sourceAudio,
                at: .zero
            )
        }

        let outputSize = Self.outputSize(
            crop: crop,
            preferred: preferredOutputSize,
            maximum: maximumOutput
        )
        let normalizedOrientation = preferredTransform.concatenating(
            CGAffineTransform(translationX: -displayRect.minX, y: -displayRect.minY)
        )
        let cropped = normalizedOrientation.concatenating(
            CGAffineTransform(translationX: -crop.minX, y: -crop.minY)
        )
        let scale = outputSize.width / crop.width
        let transform = cropped.concatenating(CGAffineTransform(scaleX: scale, y: scale))

        let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: compositionVideo)
        layerInstruction.setTransform(transform, at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        instruction.layerInstructions = [layerInstruction]
        let videoComposition = AVMutableVideoComposition()
        videoComposition.instructions = [instruction]
        videoComposition.renderSize = outputSize
        videoComposition.frameDuration = CMTime(
            value: 1,
            timescale: max(1, CMTimeScale(nominalFrameRate.rounded()))
        )

        guard let exporter = AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetHEVCHighestQuality
        ) else { throw CaptureError.captureFailed("동시비율 영상 인코더를 만들 수 없습니다.") }
        exporter.videoComposition = videoComposition
        exporter.metadata = metadataSnapshot?.quickTimeMetadataItems ?? []
        try await exporter.export(to: outputURL, as: .mov)
        try await Self.validateOutput(
            at: outputURL,
            expectsPortrait: expectsPortrait,
            expectedSize: outputSize,
            expectsAudio: sourceAudio != nil
        )
        return DualAspectDerivative(
            aspectRatio: aspectRatioLabel,
            fileURL: outputURL,
            cropX: crop.minX,
            cropY: crop.minY,
            cropWidth: crop.width,
            cropHeight: crop.height,
            outputWidth: Int(outputSize.width),
            outputHeight: Int(outputSize.height)
        )
    }

    private static func validateOutput(
        at url: URL,
        expectsPortrait: Bool?,
        expectedSize: CGSize,
        expectsAudio: Bool
    ) async throws {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw CaptureError.captureFailed("동시비율 결과 영상 트랙을 확인할 수 없습니다.")
        }
        let readback = try await MediaTrackReadback.validateMovie(
            at: url,
            expectsAudio: expectsAudio,
            label: "동시비율 결과"
        )
        let naturalSize = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let isIdentity = abs(transform.a - 1) < 0.001
            && abs(transform.b) < 0.001
            && abs(transform.c) < 0.001
            && abs(transform.d - 1) < 0.001
            && abs(transform.tx) < 0.001
            && abs(transform.ty) < 0.001
        let hasExpectedRaster = expectsPortrait.map {
            $0 ? naturalSize.height > naturalSize.width : naturalSize.width > naturalSize.height
        } ?? true
        guard isIdentity,
              hasExpectedRaster,
              abs(naturalSize.width - expectedSize.width) < 1,
              abs(naturalSize.height - expectedSize.height) < 1 else {
            throw CaptureError.captureFailed("동시비율 결과 영상이 실제 방향 또는 identity transform 조건을 만족하지 않습니다.")
        }
        let videoStart = readback.video.minimumPresentationSeconds
        let audioStart = readback.firstAudioPresentationSeconds
        CameraDiagnostics.shared.record("dual_aspect_recording_track_readback", fields: [
            "file_extension": url.pathExtension.lowercased(),
            "encoded_width": String(Int(naturalSize.width.rounded())),
            "encoded_height": String(Int(naturalSize.height.rounded())),
            "duration_seconds": String(readback.durationSeconds),
            "video_sample_count": String(readback.video.sampleCount),
            "audio_sample_count": String(readback.audioSampleCount),
            "audio_track_count": String(readback.audio.count),
            "video_start_seconds": String(format: "%.6f", videoStart),
            "video_last_pts_seconds": String(
                format: "%.6f",
                readback.video.lastPresentationSeconds
            ),
            "video_end_seconds": String(format: "%.6f", readback.video.maximumEndSeconds),
            "video_max_pts_regression_ms": String(
                format: "%.3f",
                readback.video.maximumRegressionSeconds * 1_000
            ),
            "audio_start_seconds": audioStart.map { String(format: "%.6f", $0) } ?? "none",
            "audio_end_seconds": readback.lastAudioEndSeconds.map {
                String(format: "%.6f", $0)
            } ?? "none",
            "audio_video_start_skew_ms": audioStart.map {
                String(format: "%.3f", abs($0 - videoStart) * 1_000)
            } ?? "none"
        ])
    }

    private static func outputSize(
        crop: CGRect,
        preferred: CGSize?,
        maximum: CGSize
    ) -> CGSize {
        let requested = preferred ?? crop.size
        let scale = min(
            1,
            crop.width / max(requested.width, 1),
            crop.height / max(requested.height, 1),
            maximum.width / max(requested.width, 1),
            maximum.height / max(requested.height, 1)
        )
        let width = max(2, Int((requested.width * scale).rounded(.down)) & ~1)
        let height = max(2, Int((requested.height * scale).rounded(.down)) & ~1)
        return CGSize(width: width, height: height)
    }

    private static func cropRect(
        source: CGRect,
        targetRatio: CGFloat,
        center: CGPoint
    ) -> CGRect {
        let ratio = max(targetRatio, 0.01)
        let sourceRatio = source.width / max(source.height, 1)
        let size: CGSize
        if sourceRatio > ratio {
            size = CGSize(width: source.height * ratio, height: source.height)
        } else {
            size = CGSize(width: source.width, height: source.width / ratio)
        }
        let overflowX = max(0, source.width - size.width)
        let overflowY = max(0, source.height - size.height)
        return CGRect(
            x: source.minX + overflowX * min(max(center.x, 0), 1),
            y: source.minY + overflowY * min(max(center.y, 0), 1),
            width: size.width,
            height: size.height
        ).integral
    }

    private static func outputDescriptor(
        resolution: CaptureVideoResolution,
        portrait: Bool
    ) -> (size: CGSize, ratio: CGFloat, label: String) {
        let fallback = resolution.isAutomatic ? CaptureVideoResolution.hd1080 : resolution
        let width = portrait ? min(fallback.width, fallback.height) : max(fallback.width, fallback.height)
        let height = portrait ? max(fallback.width, fallback.height) : min(fallback.width, fallback.height)
        let divisor = greatestCommonDivisor(width, height)
        return (
            CGSize(width: width, height: height),
            CGFloat(width) / CGFloat(max(height, 1)),
            "\(width / divisor):\(height / divisor)"
        )
    }

    private static func ratio(for target: AspectRatio) -> CGFloat {
        switch target {
        case .fourByThree: 4.0 / 3.0
        case .sixteenByNine: 16.0 / 9.0
        case .oneByOne: 1
        case .nineBySixteen: 9.0 / 16.0
        }
    }

    private static func greatestCommonDivisor(_ lhs: Int, _ rhs: Int) -> Int {
        var a = abs(lhs)
        var b = abs(rhs)
        while b != 0 { (a, b) = (b, a % b) }
        return max(a, 1)
    }

    private func makeDirectory(captureID: String) throws -> URL {
        let root = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("ShotGuide/DualAspect", isDirectory: true)
        let directory = root.appendingPathComponent("Take-\(captureID)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

struct CameraLUTItem: Identifiable, Equatable, Sendable {
    let cube: CubeLUT

    var id: String { cube.descriptor.identifier }
    var name: String { cube.descriptor.name }
    var isIdentity: Bool { id == "identity" }
    var isUserImported: Bool { cube.descriptor.source == .userImported }
}

struct CameraLUTImportResult: Sendable {
    let items: [CameraLUTItem]
    let importedIdentifier: String
}

actor CameraLUTLibrary {
    private var cached: [CameraLUTItem]?

    func load() throws -> [CameraLUTItem] {
        if let cached { return cached }
        var items = Self.builtIns
        let directory = try libraryDirectory()
        let urls = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ).filter { $0.pathExtension.lowercased() == "cube" }
        for url in urls.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard let text = try? String(contentsOf: url, encoding: .utf8),
                  let cube = try? CubeLUTParser().parse(
                    text,
                    identifier: "user-\(url.deletingPathExtension().lastPathComponent)",
                    name: url.deletingPathExtension().lastPathComponent,
                    source: .userImported
                  ) else { continue }
            items.append(CameraLUTItem(cube: cube))
        }
        cached = items
        return items
    }

    func importCube(from sourceURL: URL) throws -> CameraLUTImportResult {
        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer { if didAccess { sourceURL.stopAccessingSecurityScopedResource() } }
        guard sourceURL.pathExtension.lowercased() == "cube" else {
            throw CubeLUTError.unsupportedDirective("file_extension")
        }
        let text = try String(contentsOf: sourceURL, encoding: .utf8)
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        _ = try CubeLUTParser().parse(
            text,
            identifier: "user-\(baseName)",
            name: baseName,
            source: .userImported
        )
        let directory = try libraryDirectory()
        var destination = directory.appendingPathComponent("\(baseName).cube")
        var suffix = 2
        while FileManager.default.fileExists(atPath: destination.path) {
            destination = directory.appendingPathComponent("\(baseName)-\(suffix).cube")
            suffix += 1
        }
        guard let data = text.data(using: .utf8) else {
            throw CaptureError.captureFailed("LUT 파일을 UTF-8로 저장할 수 없습니다.")
        }
        try data.write(to: destination, options: .atomic)
        cached = nil
        let items = try load()
        let importedIdentifier = "user-\(destination.deletingPathExtension().lastPathComponent)"
        guard items.contains(where: { $0.id == importedIdentifier }) else {
            throw CaptureError.captureFailed("가져온 LUT를 라이브러리에서 확인할 수 없습니다.")
        }
        return CameraLUTImportResult(
            items: items,
            importedIdentifier: importedIdentifier
        )
    }

    private func libraryDirectory() throws -> URL {
        let root = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("ShotGuide/LUTs", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private static var builtIns: [CameraLUTItem] {
        [
            CameraLUTItem(cube: LUTCatalog.identity3D(size: 17)),
            CameraLUTItem(cube: creativeCube(
                identifier: "shotguide-warm",
                name: "ShotGuide Warm"
            ) { red, green, blue in
                (min(1, red * 1.035 + 0.012), min(1, green * 1.008), max(0, blue * 0.965))
            }),
            CameraLUTItem(cube: creativeCube(
                identifier: "shotguide-cool",
                name: "ShotGuide Cool"
            ) { red, green, blue in
                (max(0, red * 0.97), min(1, green * 1.005), min(1, blue * 1.04 + 0.008))
            }),
            CameraLUTItem(cube: creativeCube(
                identifier: "shotguide-contrast",
                name: "ShotGuide Contrast"
            ) { red, green, blue in
                func contrast(_ value: Double) -> Double {
                    min(1, max(0, (value - 0.5) * 1.12 + 0.5))
                }
                return (contrast(red), contrast(green), contrast(blue))
            })
        ]
    }

    private static func creativeCube(
        identifier: String,
        name: String,
        size: Int = 17,
        transform: (Double, Double, Double) -> (Double, Double, Double)
    ) -> CubeLUT {
        var values: [LUTRGB] = []
        let divisor = Double(size - 1)
        for blueIndex in 0..<size {
            for greenIndex in 0..<size {
                for redIndex in 0..<size {
                    let transformed = transform(
                        Double(redIndex) / divisor,
                        Double(greenIndex) / divisor,
                        Double(blueIndex) / divisor
                    )
                    values.append(try! LUTRGB(
                        red: transformed.0,
                        green: transformed.1,
                        blue: transformed.2
                    ))
                }
            }
        }
        return try! CubeLUT(
            descriptor: LUTDescriptor(
                identifier: identifier,
                name: name,
                source: .builtIn,
                dimension: .threeD,
                size: size
            ),
            title: name,
            domainMinimum: try! LUTRGB(red: 0, green: 0, blue: 0),
            domainMaximum: try! LUTRGB(red: 1, green: 1, blue: 1),
            values: values
        )
    }
}

enum CameraLUTRenderer {
    static func apply(
        _ item: CameraLUTItem,
        intensity: Double,
        to imageData: Data,
        codec: CapturePhotoCodec
    ) throws -> Data {
        guard item.cube.descriptor.dimension == .threeD else {
            throw CaptureError.unsupported("1D LUT은 사진 저장 처리에 아직 사용할 수 없습니다.")
        }
        switch codec {
        case .jpeg:
            return try CameraEncodedImageProcessor().process(
                originalData: imageData,
                lut: item.cube,
                intensity: intensity,
                outputFormat: .jpeg,
                colorContract: .displayP3SDR
            ).data
        case .heif:
            return try CameraEncodedImageProcessor().process(
                originalData: imageData,
                lut: item.cube,
                intensity: intensity,
                outputFormat: .heif,
                colorContract: .displayP3SDR
            ).data
        case .raw:
            throw CaptureError.unsupported("RAW 원본에는 LUT를 직접 합성하지 않습니다.")
        }
    }

    static func filteredImage(
        _ source: CIImage,
        item: CameraLUTItem,
        intensity: Double,
        colorContract: CameraImageColorContract,
        preparedCubeData: CameraPreparedLUTCube? = nil
    ) -> CIImage? {
        try? SharedCameraLUTRenderer.shared.filteredImage(
            source,
            lut: item.cube,
            intensity: intensity,
            colorContract: colorContract,
            preparedCube: preparedCubeData
        )
    }

    static func filteredImage(
        _ source: CIImage,
        item: CameraLUTItem,
        intensity: Double,
        colorSpace: CGColorSpace? = nil,
        preparedCubeData: CameraPreparedLUTCube? = nil
    ) -> CIImage? {
        let descriptor = colorDescriptor(for: colorSpace)
        let contract = CameraImageColorContract(
            input: descriptor,
            working: descriptor,
            output: descriptor
        )
        return filteredImage(
            source,
            item: item,
            intensity: intensity,
            colorContract: contract,
            preparedCubeData: preparedCubeData
        )
    }

    static func prepareCubeData(for item: CameraLUTItem) -> CameraPreparedLUTCube? {
        try? SharedCameraLUTRenderer.shared.prepare(item.cube)
    }

    private static func colorDescriptor(
        for colorSpace: CGColorSpace?
    ) -> CameraColorDescriptor {
        guard let name = colorSpace?.name else { return .displayP3SDR8Full }
        if name == CGColorSpace.sRGB || name == CGColorSpace.extendedSRGB {
            return .sRGBSDR8Full
        }
        if name == CGColorSpace.itur_709 {
            return .rec709SDR8Video
        }
        if name == CGColorSpace.itur_2100_HLG {
            return .rec2020HLG10Video
        }
        if name == CGColorSpace.itur_2100_PQ {
            return .rec2020HDR10Video
        }
        if name == CGColorSpace.displayP3_HLG {
            return .displayP3HLG10Video
        }
        if name == CGColorSpace.displayP3_PQ {
            return .displayP3HDR10Video
        }
        return .displayP3SDR8Full
    }
}

struct CameraVideoColorProfile: Equatable, Sendable {
    let colorContract: CameraImageColorContract
    let colorPrimaries: String
    let transferFunction: String
    let yCbCrMatrix: String

    static func resolve(
        colorPrimaries: String?,
        transferFunction: String?,
        yCbCrMatrix: String?
    ) -> CameraVideoColorProfile {
        let primaries = colorPrimaries ?? AVVideoColorPrimaries_ITU_R_709_2
        let transfer = transferFunction ?? AVVideoTransferFunction_ITU_R_709_2
        let matrix = yCbCrMatrix ?? AVVideoYCbCrMatrix_ITU_R_709_2
        let gamut: CameraColorGamut
        if primaries == AVVideoColorPrimaries_P3_D65 {
            gamut = .displayP3
        } else if primaries == AVVideoColorPrimaries_ITU_R_2020 {
            gamut = .rec2020
        } else {
            gamut = .rec709
        }
        let transferValue: CameraTransferFunction
        if transfer == AVVideoTransferFunction_ITU_R_2100_HLG {
            transferValue = .hlg
        } else if transfer == AVVideoTransferFunction_SMPTE_ST_2084_PQ {
            transferValue = .pq
        } else if transfer == AVVideoTransferFunction_Linear {
            transferValue = .linear
        } else {
            transferValue = .rec709
        }
        let isLinearHDR = transferValue == .linear && gamut == .rec2020
        let isHDR = transferValue == .hlg || transferValue == .pq || isLinearHDR
        let descriptor = CameraColorDescriptor(
            gamut: gamut,
            transferFunction: transferValue,
            range: .video,
            bitDepth: isLinearHDR ? .sixteenFloat : (isHDR ? .ten : .eight),
            dynamicRange: isHDR ? .hdr : .sdr
        )
        return CameraVideoColorProfile(
            colorContract: CameraImageColorContract(
                input: descriptor,
                working: descriptor,
                output: descriptor
            ),
            colorPrimaries: primaries,
            transferFunction: transfer,
            yCbCrMatrix: matrix
        )
    }

    static func read(from description: CMFormatDescription?) -> CameraVideoColorProfile {
        guard let description else {
            return resolve(colorPrimaries: nil, transferFunction: nil, yCbCrMatrix: nil)
        }
        let extensions = CMFormatDescriptionGetExtensions(description) as NSDictionary? ?? [:]
        return resolve(
            colorPrimaries: extensions[kCMFormatDescriptionExtension_ColorPrimaries] as? String,
            transferFunction: extensions[kCMFormatDescriptionExtension_TransferFunction] as? String,
            yCbCrMatrix: extensions[kCMFormatDescriptionExtension_YCbCrMatrix] as? String
        )
    }
}

struct RideHUDVideoLayout: Codable, Equatable, Sendable {
    let normalizedX: Double
    let normalizedY: Double
    let scale: Double
    let opacity: Double

    static func current(defaults: UserDefaults = .standard) -> RideHUDVideoLayout {
        RideHUDVideoLayout(
            normalizedX: (defaults.object(forKey: "camera.rideHUD.normalizedX") as? NSNumber)?.doubleValue ?? 0.70,
            normalizedY: (defaults.object(forKey: "camera.rideHUD.normalizedY") as? NSNumber)?.doubleValue ?? 0.40,
            scale: min(
                max((defaults.object(forKey: "camera.rideHUD.scale") as? NSNumber)?.doubleValue ?? 1, 0.75),
                1.45
            ),
            opacity: min(
                max((defaults.object(forKey: "camera.rideHUD.opacity") as? NSNumber)?.doubleValue ?? 1, 0.35),
                1
            )
        )
    }
}

struct RideHUDVideoResult: Equatable, Sendable {
    let sourceURL: URL
    let fileURL: URL
    let style: RideHUDStyle
    let telemetrySampleCount: Int
}

private final class RideHUDOverlayCache: @unchecked Sendable {
    private let images = NSCache<NSString, CIImage>()

    init(countLimit: Int) {
        images.countLimit = countLimit
    }

    func image(for key: NSString, make: () -> CIImage) -> CIImage {
        if let image = images.object(forKey: key) { return image }
        let image = make()
        images.setObject(image, forKey: key)
        return image
    }
}

actor RideHUDVideoProcessor {
    private let context = CIContext(options: [.cacheIntermediates: false])

    func process(
        sourceURL: URL,
        style: RideHUDStyle,
        measurementSystem: RideMeasurementSystem,
        timeline: RideTelemetryTimeline,
        commonStartSeconds: Double,
        layout: RideHUDVideoLayout,
        metadataSnapshot: CaptureMetadataSnapshot? = nil
    ) async throws -> RideHUDVideoResult {
        guard !timeline.samples.isEmpty else {
            throw CaptureError.captureFailed("HUD 텔레메트리 샘플이 없습니다.")
        }
        let asset = AVURLAsset(url: sourceURL)
        guard try await asset.loadTracks(withMediaType: .video).first != nil else {
            throw CaptureError.captureFailed("HUD 합성용 영상 트랙을 찾을 수 없습니다.")
        }
        let duration = try await asset.load(.duration)
        guard duration.isNumeric, duration.seconds > 0 else {
            throw CaptureError.captureFailed("HUD 합성용 영상 길이가 유효하지 않습니다.")
        }
        let sourceAudio = try await asset.loadTracks(withMediaType: .audio).first
        let renderContext = context
        let cache = RideHUDOverlayCache(countLimit: 24)
        let videoComposition = try await AVMutableVideoComposition(applyingFiltersTo: asset) { request in
            let source = request.sourceImage.clampedToExtent()
            let mediaSeconds = max(0, request.compositionTime.seconds)
            guard let state = timeline.state(
                atMediaSeconds: mediaSeconds,
                commonStartSeconds: commonStartSeconds
            ) else {
                return AVCIImageFilteringResult(
                    resultImage: source.cropped(to: request.sourceImage.extent),
                    ciContext: renderContext
                )
            }
            let cacheKey = "\(style.rawValue)-\(Int((mediaSeconds * 5).rounded(.down)))" as NSString
            let overlay = cache.image(for: cacheKey) {
                Self.makeOverlay(
                    style: style,
                    state: state,
                    measurementSystem: measurementSystem,
                    sourceExtent: request.sourceImage.extent,
                    layout: layout
                )
            }
            let result = overlay.composited(over: source).cropped(to: request.sourceImage.extent)
            return AVCIImageFilteringResult(resultImage: result, ciContext: renderContext)
        }

        let outputURL = try outputDirectory().appendingPathComponent(
            "RideHUD-\(style.rawValue)-\(UUID().uuidString).mov"
        )
        guard let exporter = AVAssetExportSession(
            asset: asset,
            presetName: AVAssetExportPresetHEVCHighestQuality
        ) else {
            throw CaptureError.captureFailed("HUD 합성 영상 인코더를 만들 수 없습니다.")
        }
        exporter.videoComposition = videoComposition
        exporter.metadata = metadataSnapshot?.addingMediaFields([
            "rideHUDStyle": style.rawValue,
            "rideHUDTelemetrySampleCount": String(timeline.samples.count),
            "rideHUDCommonStartSeconds": String(commonStartSeconds),
            "rideHUDUnits": measurementSystem.rawValue,
            "guideComposited": "false"
        ]).quickTimeMetadataItems ?? []
        try await exporter.export(to: outputURL, as: .mov)
        try await Self.validate(
            outputURL,
            expectedDuration: duration.seconds,
            expectsAudio: sourceAudio != nil
        )
        return RideHUDVideoResult(
            sourceURL: sourceURL,
            fileURL: outputURL,
            style: style,
            telemetrySampleCount: timeline.samples.count
        )
    }

    private func outputDirectory() throws -> URL {
        let directory = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("ShotGuide/RideHUD", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func makeOverlay(
        style: RideHUDStyle,
        state: RideTelemetryState,
        measurementSystem: RideMeasurementSystem,
        sourceExtent: CGRect,
        layout: RideHUDVideoLayout
    ) -> CIImage {
        let baseSize = style == .speedometer
            ? CGSize(width: 320, height: 240)
            : CGSize(width: 540, height: 960)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: baseSize, format: format).image { renderer in
            switch style {
            case .speedometer:
                drawSpeedometer(
                    in: renderer.cgContext,
                    size: baseSize,
                    state: state,
                    measurementSystem: measurementSystem,
                    opacity: layout.opacity
                )
            case .dashboard:
                drawDashboard(
                    in: renderer.cgContext,
                    size: baseSize,
                    state: state,
                    measurementSystem: measurementSystem,
                    opacity: layout.opacity
                )
            }
        }
        guard let cgImage = image.cgImage else { return .empty() }
        var overlay = CIImage(cgImage: cgImage)
        let baseWidthRatio = style == .speedometer ? 0.34 : 1
        let targetWidth = sourceExtent.width * baseWidthRatio * layout.scale
        let scale = targetWidth / max(baseSize.width, 1)
        overlay = overlay.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let renderedSize = CGSize(width: baseSize.width * scale, height: baseSize.height * scale)
        if style == .dashboard {
            let originX = sourceExtent.midX - renderedSize.width / 2
            let originY = sourceExtent.midY - renderedSize.height / 2
            return overlay.transformed(
                by: CGAffineTransform(translationX: originX, y: originY)
            )
        }
        let centerX = sourceExtent.minX + sourceExtent.width * layout.normalizedX
        let centerYFromTop = sourceExtent.height * layout.normalizedY
        let originX = min(
            max(centerX - renderedSize.width / 2, sourceExtent.minX),
            sourceExtent.maxX - renderedSize.width
        )
        let originY = min(
            max(sourceExtent.maxY - centerYFromTop - renderedSize.height / 2, sourceExtent.minY),
            sourceExtent.maxY - renderedSize.height
        )
        return overlay.transformed(by: CGAffineTransform(translationX: originX, y: originY))
    }

    private static func drawSpeedometer(
        in context: CGContext,
        size: CGSize,
        state: RideTelemetryState,
        measurementSystem: RideMeasurementSystem,
        opacity: Double
    ) {
        let center = CGPoint(x: size.width * 0.46, y: size.height * 0.48)
        let radius = min(size.width, size.height) * 0.36
        context.setFillColor(UIColor.black.withAlphaComponent(0.58 * opacity).cgColor)
        context.fillEllipse(in: CGRect(
            x: center.x - radius - 20,
            y: center.y - radius - 20,
            width: radius * 2 + 40,
            height: radius * 2 + 40
        ))
        context.setLineCap(.round)
        context.setStrokeColor(UIColor.white.withAlphaComponent(0.96 * opacity).cgColor)
        context.setLineWidth(8)
        context.addArc(
            center: center,
            radius: radius,
            startAngle: 0.72 * .pi,
            endAngle: 2.28 * .pi,
            clockwise: false
        )
        context.strokePath()
        for index in 0...16 {
            let angle = 0.72 * Double.pi + (1.56 * Double.pi * Double(index) / 16)
            let inner = radius - (index.isMultiple(of: 4) ? 18 : 11)
            context.move(to: CGPoint(
                x: center.x + cos(angle) * inner,
                y: center.y + sin(angle) * inner
            ))
            context.addLine(to: CGPoint(
                x: center.x + cos(angle) * radius,
                y: center.y + sin(angle) * radius
            ))
        }
        context.setLineWidth(3)
        context.strokePath()

        let speed = state.speedMetersPerSecond.map(measurementSystem.speed(fromMetersPerSecond:))
        let value = speed.map { String(format: $0 >= 100 ? "%.0f" : "%.1f", $0) } ?? "--"
        drawText(
            value,
            in: CGRect(x: 48, y: 76, width: 210, height: 74),
            font: .monospacedDigitSystemFont(ofSize: 58, weight: .bold),
            color: UIColor(red: 0.05, green: 0.93, blue: 0.94, alpha: opacity),
            alignment: .center
        )
        drawText(
            measurementSystem.speedUnit.uppercased(),
            in: CGRect(x: 100, y: 145, width: 106, height: 28),
            font: .monospacedSystemFont(ofSize: 17, weight: .semibold),
            color: UIColor.white.withAlphaComponent(0.9 * opacity),
            alignment: .center
        )
    }

    private static func drawDashboard(
        in context: CGContext,
        size: CGSize,
        state: RideTelemetryState,
        measurementSystem: RideMeasurementSystem,
        opacity: Double
    ) {
        let speed = state.speedMetersPerSecond.map(measurementSystem.speed(fromMetersPerSecond:))
        let altitude = state.altitudeMeters.map(measurementSystem.altitude(fromMeters:))
        let distance = measurementSystem.distance(fromMeters: state.distanceMeters)
        let pace = state.speedMetersPerSecond.flatMap(
            measurementSystem.paceSecondsPerUnit(fromMetersPerSecond:)
        )
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "yyyy/MM/dd\nHH:mm:ss"
        drawText(
            dateFormatter.string(from: state.timestamp),
            in: CGRect(x: 24, y: 70, width: 210, height: 74),
            font: .italicSystemFont(ofSize: 24),
            color: UIColor.white.withAlphaComponent(opacity),
            alignment: .left
        )
        drawMetric("고도", value: altitude.map { String(format: "%.0f", $0) } ?? "--", unit: measurementSystem.altitudeUnit, frame: CGRect(x: 24, y: 195, width: 190, height: 100), opacity: opacity)
        drawMetric("경사도", value: state.gradePercent.map { String(format: "%.0f", $0) } ?? "--", unit: "%", frame: CGRect(x: 24, y: 330, width: 190, height: 100), opacity: opacity)
        drawMetric("총 거리", value: String(format: "%.2f", distance), unit: measurementSystem.distanceUnit, frame: CGRect(x: 24, y: 465, width: 220, height: 100), opacity: opacity)
        drawMetric("속도", value: speed.map { String(format: "%.1f", $0) } ?? "--", unit: measurementSystem.speedUnit, frame: CGRect(x: 320, y: 160, width: 196, height: 100), opacity: opacity, alignment: .right)
        drawMetric("페이스", value: pace.map(formatPace) ?? "--", unit: "/\(measurementSystem.distanceUnit)", frame: CGRect(x: 310, y: 305, width: 206, height: 100), opacity: opacity, alignment: .right)
        if let heartRate = state.heartRateBPM {
            drawMetric("심박수", value: String(format: "%.0f", heartRate), unit: "BPM", frame: CGRect(x: 320, y: 450, width: 196, height: 100), opacity: opacity, alignment: .right)
        }
    }

    private static func drawMetric(
        _ title: String,
        value: String,
        unit: String,
        frame: CGRect,
        opacity: Double,
        alignment: NSTextAlignment = .left
    ) {
        let accent = UIColor(red: 0.04, green: 0.90, blue: 0.92, alpha: opacity)
        let lineY = alignment == .left ? frame.minY : frame.minY
        let lineX = alignment == .left ? frame.minX : frame.maxX - 58
        let context = UIGraphicsGetCurrentContext()
        context?.setFillColor(accent.cgColor)
        context?.fill(CGRect(x: lineX, y: lineY, width: 58, height: 2))
        drawText(title, in: frame.offsetBy(dx: 0, dy: 10), font: .systemFont(ofSize: 19, weight: .medium), color: UIColor.white.withAlphaComponent(0.82 * opacity), alignment: alignment)
        drawText(value, in: frame.offsetBy(dx: 0, dy: 35), font: .italicSystemFont(ofSize: 40), color: UIColor.white.withAlphaComponent(opacity), alignment: alignment)
        drawText(unit.uppercased(), in: frame.offsetBy(dx: 0, dy: 75), font: .systemFont(ofSize: 14, weight: .semibold), color: UIColor.white.withAlphaComponent(0.9 * opacity), alignment: alignment)
    }

    private static func drawText(
        _ text: String,
        in frame: CGRect,
        font: UIFont,
        color: UIColor,
        alignment: NSTextAlignment
    ) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byClipping
        (text as NSString).draw(
            in: frame,
            withAttributes: [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: paragraph
            ]
        )
    }

    private static func formatPace(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "--" }
        let rounded = Int(seconds.rounded())
        return String(format: "%d'%02d\"", rounded / 60, rounded % 60)
    }

    private static func validate(
        _ url: URL,
        expectedDuration: Double,
        expectsAudio: Bool
    ) async throws {
        let asset = AVURLAsset(url: url)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let duration = try await asset.load(.duration)
        guard videoTracks.count == 1,
              duration.isNumeric,
              abs(duration.seconds - expectedDuration) <= 0.35,
              !expectsAudio || audioTracks.count == 1 else {
            throw CaptureError.captureFailed("HUD 합성 영상 readback이 원본 트랙과 일치하지 않습니다.")
        }
    }
}

struct CameraLUTVideoResult: Sendable {
    let sourceURL: URL
    let derivativeURL: URL
    let lutIdentifier: String
    let intensity: Double
}

actor CameraLUTVideoProcessor {
    private let context = CIContext(options: [.cacheIntermediates: false])

    func process(
        sourceURL: URL,
        item: CameraLUTItem,
        intensity: Double,
        metadataSnapshot: CaptureMetadataSnapshot? = nil
    ) async throws -> CameraLUTVideoResult {
        guard !item.isIdentity else {
            return CameraLUTVideoResult(
                sourceURL: sourceURL,
                derivativeURL: sourceURL,
                lutIdentifier: item.id,
                intensity: 0
            )
        }
        let asset = AVURLAsset(url: sourceURL)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw CaptureError.captureFailed("LUT 영상 트랙을 찾을 수 없습니다.")
        }
        let colorProfile = CameraVideoColorProfile.read(
            from: try await videoTrack.load(.formatDescriptions).first
        )
        _ = try await asset.load(.duration)
        let amount = min(max(intensity, 0), 1)
        let renderContext = context
        let videoComposition = try await AVMutableVideoComposition(
            applyingFiltersTo: asset
        ) { request in
            let source = request.sourceImage.clampedToExtent()
            guard let filtered = CameraLUTRenderer.filteredImage(
                source,
                item: item,
                intensity: amount,
                colorContract: colorProfile.colorContract
            ) else {
                return AVCIImageFilteringResult(
                    resultImage: source.cropped(to: request.sourceImage.extent),
                    ciContext: renderContext
                )
            }
            return AVCIImageFilteringResult(
                resultImage: filtered.cropped(to: request.sourceImage.extent),
                ciContext: renderContext
            )
        }
        videoComposition.colorPrimaries = colorProfile.colorPrimaries
        videoComposition.colorTransferFunction = colorProfile.transferFunction
        videoComposition.colorYCbCrMatrix = colorProfile.yCbCrMatrix
        let directory = try outputDirectory()
        let outputURL = directory.appendingPathComponent(
            "LUT-\(item.id)-\(UUID().uuidString).mov"
        )
        guard let exporter = AVAssetExportSession(
            asset: asset,
            presetName: AVAssetExportPresetHEVCHighestQuality
        ) else { throw CaptureError.captureFailed("LUT 영상 인코더를 만들 수 없습니다.") }
        exporter.videoComposition = videoComposition
        exporter.metadata = metadataSnapshot?.addingMediaFields([
            "lutIdentifier": item.id,
            "lutIntensity": String(amount)
        ]).quickTimeMetadataItems ?? []
        try await exporter.export(to: outputURL, as: .mov)
        return CameraLUTVideoResult(
            sourceURL: sourceURL,
            derivativeURL: outputURL,
            lutIdentifier: item.id,
            intensity: amount
        )
    }

    private func outputDirectory() throws -> URL {
        let directory = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("ShotGuide/LUTVideos", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

/// A processing preset owned by ShotGuide. These names do not claim parity with
/// Apple's private camera algorithms.
enum CameraProcessingStyle: String, CaseIterable, Codable, Hashable {
    case natural
    case warm
    case cool
    case highContrast
    case monochrome
}

enum CameraProcessingQuality: String, CaseIterable, Codable, Hashable {
    case economy
    case balanced
    case enhanced
    case maximum
}

/// Identifies the implementation that produced a result. The native cases
/// refer to a caller-provided AVFoundation result; this module never claims to
/// reproduce Apple's private ISP.
enum CameraProcessingPipeline: String, Codable, Hashable {
    case nativeSystem
    case shotGuideCoreImage
    case shotGuideBurst
    case nativeFallback
}

enum CameraProcessingFallbackReason: String, Codable, Hashable {
    case none
    case thermalPressure
    case memoryPressure
    case unsupportedFormat
    case motionOrGhosting
    case processingFailure
}

/// Explicit opt-in controls for the on-device processing pipeline.
struct CameraProcessingOptions: Codable {
    var quality: CameraProcessingQuality = .balanced
    var automaticAdjustment = true
    var hdrLikeTone = true
    var lowLightRecovery = true
    var portraitDepth = true
    var style: CameraProcessingStyle = .natural
    var pipeline: CameraProcessingPipeline = .shotGuideCoreImage
    var fallbackReason: CameraProcessingFallbackReason = .none

    init(
        quality: CameraProcessingQuality = .balanced,
        automaticAdjustment: Bool = true,
        hdrLikeTone: Bool = true,
        lowLightRecovery: Bool = true,
        portraitDepth: Bool = true,
        style: CameraProcessingStyle = .natural,
        pipeline: CameraProcessingPipeline = .shotGuideCoreImage,
        fallbackReason: CameraProcessingFallbackReason = .none
    ) {
        self.quality = quality
        self.automaticAdjustment = automaticAdjustment
        self.hdrLikeTone = hdrLikeTone
        self.lowLightRecovery = lowLightRecovery
        self.portraitDepth = portraitDepth
        self.style = style
        self.pipeline = pipeline
        self.fallbackReason = fallbackReason
    }
}

struct CameraQualityDecision: Codable {
    let requested: CameraProcessingQuality
    let effective: CameraProcessingQuality
    let thermalState: String
    let lowPowerMode: Bool
    let memoryPressure: Bool
    let requiresNativeFallback: Bool

    var shouldUseExpensiveFilters: Bool {
        effective == .enhanced || effective == .maximum
    }

    var shouldUsePortraitDepth: Bool {
        effective != .economy
    }

    init(
        requested: CameraProcessingQuality,
        effective: CameraProcessingQuality,
        thermalState: String,
        lowPowerMode: Bool,
        memoryPressure: Bool = false,
        requiresNativeFallback: Bool = false
    ) {
        self.requested = requested
        self.effective = effective
        self.thermalState = thermalState
        self.lowPowerMode = lowPowerMode
        self.memoryPressure = memoryPressure
        self.requiresNativeFallback = requiresNativeFallback
    }
}

/// Reads system thermal state only to reduce local processing cost. It never
/// changes capture authorization and never accesses private sensor APIs.
enum CameraQualityPolicy {
    static func decision(
        requested: CameraProcessingQuality,
        processInfo: ProcessInfo = .processInfo
    ) -> CameraQualityDecision {
        decision(
            requested: requested,
            thermalState: processInfo.thermalState,
            lowPowerMode: processInfo.isLowPowerModeEnabled,
            memoryPressure: false
        )
    }

    static func decision(
        requested: CameraProcessingQuality,
        thermalState: ProcessInfo.ThermalState,
        lowPowerMode: Bool,
        memoryPressure: Bool = false
    ) -> CameraQualityDecision {
        let thermalName: String
        let thermalLimit: CameraProcessingQuality

        switch thermalState {
        case .nominal:
            thermalName = "nominal"
            thermalLimit = .maximum
        case .fair:
            thermalName = "fair"
            thermalLimit = .enhanced
        case .serious:
            thermalName = "serious"
            thermalLimit = .balanced
        case .critical:
            thermalName = "critical"
            thermalLimit = .economy
        @unknown default:
            thermalName = "unknown"
            thermalLimit = .balanced
        }

        let effective = minimumQuality(requested, thermalLimit)
        let powerLimited = lowPowerMode && effective.rawValue != CameraProcessingQuality.economy.rawValue
        let finalQuality = powerLimited ? minimumQuality(effective, .balanced) : effective
        let requiresNativeFallback = memoryPressure || thermalState == .critical

        return CameraQualityDecision(
            requested: requested,
            effective: finalQuality,
            thermalState: thermalName,
            lowPowerMode: lowPowerMode,
            memoryPressure: memoryPressure,
            requiresNativeFallback: requiresNativeFallback
        )
    }

    private static func minimumQuality(
        _ lhs: CameraProcessingQuality,
        _ rhs: CameraProcessingQuality
    ) -> CameraProcessingQuality {
        let order: [CameraProcessingQuality] = [.economy, .balanced, .enhanced, .maximum]
        let index = min(order.firstIndex(of: lhs) ?? 1, order.firstIndex(of: rhs) ?? 1)
        return order[index]
    }
}

struct FrameProcessingMetadata: Codable {
    let identifier: UUID
    let createdAt: Date
    let inputWidth: Int
    let inputHeight: Int
    let effectiveQuality: CameraProcessingQuality
    let thermalState: String
    let lowPowerMode: Bool
    let appliedFeatures: [String]
    let portraitDepthApplied: Bool
    let sourceIsUnmodified: Bool
    let pipeline: CameraProcessingPipeline
    let fallbackReason: CameraProcessingFallbackReason

    init(
        identifier: UUID = UUID(),
        createdAt: Date = Date(),
        inputWidth: Int,
        inputHeight: Int,
        decision: CameraQualityDecision,
        appliedFeatures: [String],
        portraitDepthApplied: Bool,
        pipeline: CameraProcessingPipeline = .shotGuideCoreImage,
        fallbackReason: CameraProcessingFallbackReason = .none
    ) {
        self.identifier = identifier
        self.createdAt = createdAt
        self.inputWidth = inputWidth
        self.inputHeight = inputHeight
        self.effectiveQuality = decision.effective
        self.thermalState = decision.thermalState
        self.lowPowerMode = decision.lowPowerMode
        self.appliedFeatures = appliedFeatures
        self.portraitDepthApplied = portraitDepthApplied
        self.sourceIsUnmodified = true
        self.pipeline = pipeline
        self.fallbackReason = fallbackReason
    }
}

struct FrameProcessingResult {
    let image: CIImage
    let metadata: FrameProcessingMetadata
}

/// Per-sensor calibration values are intentionally data-only. They can be
/// populated from public DNG metadata or an explicitly measured lab profile;
/// no sensor register or private ISP access is implied.
struct CameraNoiseProfile: Codable, Equatable {
    var shotNoiseCoefficient: Double
    var readNoiseVariance: Double
    var hotPixelThreshold: Double

    init(shotNoiseCoefficient: Double = 0, readNoiseVariance: Double = 0, hotPixelThreshold: Double = 0) {
        self.shotNoiseCoefficient = max(0, shotNoiseCoefficient)
        self.readNoiseVariance = max(0, readNoiseVariance)
        self.hotPixelThreshold = max(0, hotPixelThreshold)
    }
}

struct CameraColorCalibrationProfile: Codable, Equatable {
    var colorMatrix: [Double]
    var forwardMatrix: [Double]
    var asShotNeutral: [Double]

    init(colorMatrix: [Double] = [], forwardMatrix: [Double] = [], asShotNeutral: [Double] = []) {
        self.colorMatrix = colorMatrix
        self.forwardMatrix = forwardMatrix
        self.asShotNeutral = asShotNeutral
    }
}

struct CameraLensCalibrationProfile: Codable, Equatable {
    var shadingGrid: [Double]
    var distortionLookupTable: [Double]
    var focalLengthMillimeters: Double?

    init(shadingGrid: [Double] = [], distortionLookupTable: [Double] = [], focalLengthMillimeters: Double? = nil) {
        self.shadingGrid = shadingGrid
        self.distortionLookupTable = distortionLookupTable
        self.focalLengthMillimeters = focalLengthMillimeters
    }
}

struct CameraCalibrationProfile: Codable, Equatable {
    var identifier: String
    var deviceModel: String
    var lensIdentifier: String
    var width: Int
    var height: Int
    var isoMinimum: Double
    var isoMaximum: Double
    var blackLevel: [Double]
    var whiteLevel: Double?
    var noise: CameraNoiseProfile
    var color: CameraColorCalibrationProfile
    var lens: CameraLensCalibrationProfile
    var source: String

    var isUsable: Bool {
        width > 0 && height > 0 && isoMinimum >= 0 && isoMaximum >= isoMinimum
    }
}

enum CameraDNGMetadataReader {
    static func profile(from data: Data, lensIdentifier: String) -> CameraCalibrationProfile? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return nil }
        return profile(properties: properties, lensIdentifier: lensIdentifier)
    }

    static func profile(
        properties: [CFString: Any],
        lensIdentifier: String
    ) -> CameraCalibrationProfile? {
        guard let dng = properties[kCGImagePropertyDNGDictionary] as? [CFString: Any],
              let width = number(properties[kCGImagePropertyPixelWidth]).map(Int.init),
              let height = number(properties[kCGImagePropertyPixelHeight]).map(Int.init),
              width > 0,
              height > 0
        else { return nil }

        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let isoValues = numbers(exif?[kCGImagePropertyExifISOSpeedRatings])
        let noiseValues = numbers(dng[kCGImagePropertyDNGNoiseProfile])
        let shotCoefficients = stride(from: 0, to: noiseValues.count, by: 2).map { noiseValues[$0] }
        let readVariances = stride(from: 1, to: noiseValues.count, by: 2).map { noiseValues[$0] }
        let lensInfo = numbers(dng[kCGImagePropertyDNGLensInfo])
        let uniqueModel = dng[kCGImagePropertyDNGUniqueCameraModel] as? String
        let localizedModel = dng[kCGImagePropertyDNGLocalizedCameraModel] as? String
        let model = uniqueModel ?? localizedModel ?? "Unknown iPhone camera"
        let isoMinimum = isoValues.min() ?? 0
        let isoMaximum = isoValues.max() ?? isoMinimum

        return CameraCalibrationProfile(
            identifier: "\(model)|\(lensIdentifier)|\(width)x\(height)",
            deviceModel: model,
            lensIdentifier: lensIdentifier,
            width: width,
            height: height,
            isoMinimum: isoMinimum,
            isoMaximum: isoMaximum,
            blackLevel: numbers(dng[kCGImagePropertyDNGBlackLevel]),
            whiteLevel: number(dng[kCGImagePropertyDNGWhiteLevel]),
            noise: CameraNoiseProfile(
                shotNoiseCoefficient: average(shotCoefficients),
                readNoiseVariance: average(readVariances)
            ),
            color: CameraColorCalibrationProfile(
                colorMatrix: numbers(dng[kCGImagePropertyDNGColorMatrix1]),
                forwardMatrix: numbers(dng[kCGImagePropertyDNGForwardMatrix1]),
                asShotNeutral: numbers(dng[kCGImagePropertyDNGAsShotNeutral])
            ),
            lens: CameraLensCalibrationProfile(
                distortionLookupTable: numbers(dng[kCGImagePropertyDNGWarpRectilinear]),
                focalLengthMillimeters: lensInfo.first
            ),
            source: "public_dng_metadata"
        )
    }

    private static func numbers(_ value: Any?) -> [Double] {
        if let number = value as? NSNumber { return [number.doubleValue] }
        if let values = value as? [NSNumber] { return values.map(\.doubleValue) }
        if let values = value as? [Any] {
            return values.compactMap(number)
        }
        return []
    }

    private static func number(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }

    private static func average(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        return values.reduce(0, +) / Double(values.count)
    }
}

enum CameraBurstExposureStrategy: String, Codable, Hashable {
    case constantExposure
    case bracketed
    case nativeSingleFrame
}

struct CameraBurstFramePlan: Codable, Equatable {
    var strategy: CameraBurstExposureStrategy
    var frameCount: Int
    var exposureValues: [Double]
    var maximumDuration: TimeInterval
    var requiresStableScene: Bool

    init(
        strategy: CameraBurstExposureStrategy = .nativeSingleFrame,
        frameCount: Int = 1,
        exposureValues: [Double] = [0],
        maximumDuration: TimeInterval = 0,
        requiresStableScene: Bool = false
    ) {
        self.strategy = strategy
        self.frameCount = max(1, frameCount)
        self.exposureValues = exposureValues
        self.maximumDuration = max(0, maximumDuration)
        self.requiresStableScene = requiresStableScene
    }
}

struct CameraBurstAlignmentMetadata: Codable, Equatable {
    var referenceFrameIndex: Int
    var alignedFrameCount: Int
    var rejectedFrameIndices: [Int]
    var meanResidualPixels: Double
    var ghostingRejected: Bool

    var isReliable: Bool {
        alignedFrameCount > 1 && meanResidualPixels <= 30.6 && !ghostingRejected
    }
}

struct CameraBurstMergeDecision: Codable, Equatable {
    var accepted: Bool
    var outputPipeline: CameraProcessingPipeline
    var reason: CameraProcessingFallbackReason
    var detail: String
}

struct CameraBurstMergeResult {
    let image: CIImage
    let alignment: CameraBurstAlignmentMetadata
    let decision: CameraBurstMergeDecision
}

struct FocusStackMergeResult {
    let data: Data
    let referenceFrameIndex: Int
    let alignedFrameCount: Int
    let rejectedFrameIndices: [Int]
}

/// Aligns close-focus stills with Vision and combines the locally sharpest
/// regions with Core Image. Callers keep the native reference frame and use
/// this encoded image only when at least two frames pass registration gates.
final class FocusStackMerger {
    private let context: CIContext
    private let colorSpace = CGColorSpace(name: CGColorSpace.displayP3)
        ?? CGColorSpaceCreateDeviceRGB()

    init(context: CIContext = CIContext(options: [.cacheIntermediates: false])) {
        self.context = context
    }

    func merge(
        imageData: [Data],
        codec: CapturePhotoCodec
    ) async throws -> FocusStackMergeResult? {
        guard codec != .raw, imageData.count >= 2 else { return nil }
        let images = imageData.compactMap {
            CIImage(data: $0, options: [.applyOrientationProperty: true])
        }
        guard images.count == imageData.count else {
            throw CaptureError.captureFailed("초점 합성 프레임을 읽을 수 없습니다.")
        }

        let referenceIndex = images.count / 2
        let reference = images[referenceIndex]
        let maximumTranslation = max(reference.extent.width, reference.extent.height) * 0.06
        var accepted: [(index: Int, image: CIImage)] = [(referenceIndex, reference)]
        var rejected: [Int] = []

        for (index, image) in images.enumerated() where index != referenceIndex {
            do {
                let handler = TargetedImageRequestHandler(source: reference, target: image)
                let observation = try await handler.perform(TrackTranslationalImageRegistrationRequest())
                let transform = observation.alignmentTransform
                guard observation.confidence >= 0.28,
                      hypot(transform.tx, transform.ty) <= maximumTranslation else {
                    rejected.append(index)
                    continue
                }
                let aligned = observation
                    .applyTransform(to: image.clampedToExtent())
                    .cropped(to: reference.extent)
                accepted.append((index, aligned))
            } catch {
                rejected.append(index)
            }
        }

        guard accepted.count >= 2 else { return nil }
        accepted.sort { $0.index < $1.index }
        var composite = accepted[0].image
        var accumulatedSharpness = sharpnessMap(composite)
        for candidate in accepted.dropFirst() {
            let candidateSharpness = sharpnessMap(candidate.image)
            let preference = candidateSharpness
                .applyingFilter(
                    "CISubtractBlendMode",
                    parameters: [kCIInputBackgroundImageKey: accumulatedSharpness]
                )
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: 12, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: 12, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: 12, w: 0)
                ])
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 1.5])
                .cropped(to: reference.extent)
            composite = candidate.image
                .applyingFilter("CIBlendWithMask", parameters: [
                    kCIInputBackgroundImageKey: composite,
                    kCIInputMaskImageKey: preference
                ])
                .cropped(to: reference.extent)
            accumulatedSharpness = candidateSharpness
                .applyingFilter(
                    "CIMaximumCompositing",
                    parameters: [kCIInputBackgroundImageKey: accumulatedSharpness]
                )
                .cropped(to: reference.extent)
        }

        let output: Data
        switch codec {
        case .jpeg:
            guard let encoded = context.jpegRepresentation(
                of: composite,
                colorSpace: colorSpace,
                options: [
                    kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.98
                ]
            ) else { throw CaptureError.captureFailed("초점 합성 JPEG를 인코딩할 수 없습니다.") }
            output = encoded
        case .heif:
            guard let encoded = context.heifRepresentation(
                of: composite,
                format: .RGBA8,
                colorSpace: colorSpace,
                options: [
                    kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.98
                ]
            ) else { throw CaptureError.captureFailed("초점 합성 HEIF를 인코딩할 수 없습니다.") }
            output = encoded
        case .raw:
            return nil
        }
        return FocusStackMergeResult(
            data: output,
            referenceFrameIndex: referenceIndex,
            alignedFrameCount: accepted.count,
            rejectedFrameIndices: rejected.sorted()
        )
    }

    private func sharpnessMap(_ image: CIImage) -> CIImage {
        let blurred = image
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 1.8])
            .cropped(to: image.extent)
        return image
            .applyingFilter(
                "CIDifferenceBlendMode",
                parameters: [kCIInputBackgroundImageKey: blurred]
            )
            .applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 0,
                kCIInputContrastKey: 3.5
            ])
            .cropped(to: image.extent)
    }
}

/// Internal quality-lab merger. Vision performs public-API frame registration,
/// and Core Image averages only frames that pass motion and residual gates.
/// Production capture keeps AVFoundation's native result until this candidate
/// passes the objective and blind-comparison adoption gate.
final class CameraBurstMerger {
    private let context: CIContext
    private let colorSpace = CGColorSpaceCreateDeviceRGB()

    init(context: CIContext = CIContext(options: [.cacheIntermediates: false])) {
        self.context = context
    }

    func merge(pixelBuffers: [CVPixelBuffer]) async -> CameraBurstMergeResult? {
        let frames = Array(pixelBuffers.suffix(8))
        guard frames.count >= 2,
              let first = frames.first,
              frames.allSatisfy({
                  CVPixelBufferGetWidth($0) == CVPixelBufferGetWidth(first)
                      && CVPixelBufferGetHeight($0) == CVPixelBufferGetHeight(first)
              })
        else { return nil }

        let referenceIndex = frames.count / 2
        let referenceBuffer = frames[referenceIndex]
        let reference = CIImage(cvPixelBuffer: referenceBuffer)
        let maximumTranslation = max(reference.extent.width, reference.extent.height) * 0.08
        var aligned: [CIImage] = [reference]
        var residuals: [Double] = []
        var rejected: [Int] = []

        for (index, frame) in frames.enumerated() where index != referenceIndex {
            do {
                let handler = TargetedImageRequestHandler(source: referenceBuffer, target: frame)
                let observation = try await handler.perform(TrackTranslationalImageRegistrationRequest())
                let transform = observation.alignmentTransform
                let translation = hypot(transform.tx, transform.ty)
                let registered = observation
                    .applyTransform(to: CIImage(cvPixelBuffer: frame).clampedToExtent())
                    .cropped(to: reference.extent)
                let residual = try meanAbsoluteDifference(reference, registered)

                guard observation.confidence >= 0.25,
                      translation <= maximumTranslation,
                      residual <= 0.12 else {
                    rejected.append(index)
                    continue
                }
                aligned.append(registered)
                residuals.append(residual)
            } catch {
                rejected.append(index)
            }
        }

        let residual = residuals.isEmpty ? 0 : residuals.reduce(0, +) / Double(residuals.count)
        let alignment = CameraBurstAlignmentMetadata(
            referenceFrameIndex: referenceIndex,
            alignedFrameCount: aligned.count,
            rejectedFrameIndices: rejected,
            meanResidualPixels: residual * 255,
            ghostingRejected: aligned.count < 2
        )
        guard aligned.count >= 2 else {
            return CameraBurstMergeResult(
                image: reference,
                alignment: alignment,
                decision: CameraBurstMergeDecision(
                    accepted: false,
                    outputPipeline: .nativeFallback,
                    reason: .motionOrGhosting,
                    detail: "No second frame passed registration and ghosting gates."
                )
            )
        }

        return CameraBurstMergeResult(
            image: average(aligned).cropped(to: reference.extent),
            alignment: alignment,
            decision: CameraBurstMergeDecision(
                accepted: true,
                outputPipeline: .shotGuideBurst,
                reason: .none,
                detail: "Merged \(aligned.count) registered frames."
            )
        )
    }

    private func meanAbsoluteDifference(_ lhs: CIImage, _ rhs: CIImage) throws -> Double {
        let difference = lhs
            .applyingFilter("CIDifferenceBlendMode", parameters: [kCIInputBackgroundImageKey: rhs])
            .applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: lhs.extent)])
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(
            difference,
            toBitmap: &pixel,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: colorSpace
        )
        return (Double(pixel[0]) + Double(pixel[1]) + Double(pixel[2])) / (3 * 255)
    }

    private func average(_ images: [CIImage]) -> CIImage {
        let weight = CGFloat(1) / CGFloat(images.count)
        let weightedImages = images.map { weighted($0, by: weight) }
        return weightedImages.dropFirst().reduce(weightedImages[0]) { partial, image in
                image.applyingFilter(
                    "CIAdditionCompositing",
                    parameters: [kCIInputBackgroundImageKey: partial]
                )
            }
    }

    private func weighted(_ image: CIImage, by weight: CGFloat) -> CIImage {
        image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: weight, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: weight, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: weight, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: weight)
        ])
    }
}

/// Objective metrics used by the internal quality lab. Higher is better for
/// SNR, MTF50, dynamic range, and blind preference; lower is better for the
/// remaining error metrics.
struct CameraQualityMetrics: Codable, Equatable {
    var snr: Double?
    var mtf50: Double?
    var dynamicRangeStops: Double?
    var deltaE2000: Double?
    var ghostingScore: Double?
    var temporalFlicker: Double?
    var droppedFrameRate: Double?
    var blindPreference: Double?
}

struct CameraQualityGateResult: Codable, Equatable {
    var passed: Bool
    var reasons: [String]
}

struct CameraQualityAdoptionGate: Codable, Equatable {
    var minimumBlindPreference: Double = 0.60
    var maximumRegressionFraction: Double = 0.05

    func evaluate(candidate: CameraQualityMetrics, baseline: CameraQualityMetrics) -> CameraQualityGateResult {
        var reasons: [String] = []
        func checkHigher(_ name: String, _ candidate: Double?, _ baseline: Double?) {
            guard let candidate, let baseline, baseline > 0 else { return }
            if candidate < baseline * (1 - maximumRegressionFraction) { reasons.append("\(name)_regressed") }
        }
        func checkLower(_ name: String, _ candidate: Double?, _ baseline: Double?) {
            guard let candidate, let baseline, baseline > 0 else { return }
            if candidate > baseline * (1 + maximumRegressionFraction) { reasons.append("\(name)_regressed") }
        }
        checkHigher("snr", candidate.snr, baseline.snr)
        checkHigher("mtf50", candidate.mtf50, baseline.mtf50)
        checkHigher("dynamic_range", candidate.dynamicRangeStops, baseline.dynamicRangeStops)
        checkLower("delta_e", candidate.deltaE2000, baseline.deltaE2000)
        checkLower("ghosting", candidate.ghostingScore, baseline.ghostingScore)
        checkLower("temporal_flicker", candidate.temporalFlicker, baseline.temporalFlicker)
        checkLower("dropped_frames", candidate.droppedFrameRate, baseline.droppedFrameRate)
        if let preference = candidate.blindPreference, preference < minimumBlindPreference {
            reasons.append("blind_preference_below_gate")
        }
        return CameraQualityGateResult(passed: reasons.isEmpty, reasons: reasons)
    }
}

enum FrameProcessingError: LocalizedError {
    case invalidPixelBuffer
    case unableToCreateImage
    case unableToRender

    var errorDescription: String? {
        switch self {
        case .invalidPixelBuffer:
            return "The camera pixel buffer has no valid dimensions."
        case .unableToCreateImage:
            return "The camera pixel buffer could not be represented as a CIImage."
        case .unableToRender:
            return "The processed image could not be rendered to the requested pixel buffer."
        }
    }
}

/// A small, synchronous contract suitable for invocation from the camera
/// sample-buffer queue. Implementations must not write to the input buffer.
protocol FrameProcessor: AnyObject {
    func process(
        pixelBuffer: CVPixelBuffer,
        depthPixelBuffer: CVPixelBuffer?,
        options: CameraProcessingOptions
    ) throws -> FrameProcessingResult

    func render(
        _ result: FrameProcessingResult,
        to outputPixelBuffer: CVPixelBuffer
    ) throws
}

/// Core Image portrait renderer backed by the depth and matte buffers that
/// AVFoundation exposes on supported devices. The input image is never
/// mutated; callers can keep the native encoded photo as a fallback.
final class DepthBokehRenderer {
    private let context: CIContext

    init(context: CIContext = CIContext(options: [.cacheIntermediates: false])) {
        self.context = context
    }

    func render(
        image: CIImage,
        depthPixelBuffer: CVPixelBuffer,
        portraitEffectsMattePixelBuffer: CVPixelBuffer? = nil,
        radius: Double = 4
    ) -> CIImage? {
        let depth = normalizedMask(CIImage(cvPixelBuffer: depthPixelBuffer), to: image.extent)
        guard let depth, !depth.extent.isEmpty else { return nil }

        var mask = depth
        if let mattePixelBuffer = portraitEffectsMattePixelBuffer {
            let matte = normalizedMask(
                CIImage(cvPixelBuffer: mattePixelBuffer),
                to: image.extent
            )?.applyingFilter("CIColorInvert")
            if let matte {
                mask = matte.applyingFilter("CIMultiplyCompositing", parameters: [
                    kCIInputBackgroundImageKey: mask
                ]).cropped(to: image.extent)
            }
        }

        let blur = CIFilter(name: "CIMaskedVariableBlur")
        blur?.setValue(image, forKey: kCIInputImageKey)
        blur?.setValue(mask, forKey: "inputMask")
        blur?.setValue(min(max(radius, 0), 24), forKey: kCIInputRadiusKey)
        return blur?.outputImage?.cropped(to: image.extent)
    }

    /// Convenience path for payloads persisted by `PhotoCapturePayload`.
    /// Data is expected to contain an image representation of the auxiliary
    /// map (PNG/HEIF/TIFF), never private sensor-register data.
    func render(
        imageData: Data,
        depthData: Data?,
        portraitEffectsMatteData: Data? = nil,
        radius: Double = 4
    ) -> Data? {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let depthData,
              let depthSource = CGImageSourceCreateWithData(depthData as CFData, nil),
              let depthImage = CGImageSourceCreateImageAtIndex(depthSource, 0, nil),
              let depthBuffer = makePixelBuffer(from: depthImage),
              let rendered = render(
                  image: CIImage(cgImage: image),
                  depthPixelBuffer: depthBuffer,
                  portraitEffectsMattePixelBuffer: portraitEffectsMatteData.flatMap {
                      guard let matteSource = CGImageSourceCreateWithData($0 as CFData, nil),
                            let matteImage = CGImageSourceCreateImageAtIndex(matteSource, 0, nil)
                      else { return nil }
                      return makePixelBuffer(from: matteImage)
                  },
                  radius: radius
              ),
              let outputImage = context.createCGImage(rendered, from: rendered.extent) else {
            return nil
        }

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            UTType.heic.identifier as CFString,
            1,
            nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, outputImage, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    private func normalizedMask(_ image: CIImage, to extent: CGRect) -> CIImage? {
        guard !image.extent.isEmpty else { return nil }
        let scaled = image
            .oriented(.up)
            .transformed(by: CGAffineTransform(
                scaleX: extent.width / max(image.extent.width, 1),
                y: extent.height / max(image.extent.height, 1)
            ))
            .cropped(to: extent)
        return scaled.applyingFilter("CIColorControls", parameters: [
            kCIInputSaturationKey: 0,
            kCIInputContrastKey: 1.2
        ])
    }

    private func makePixelBuffer(from image: CGImage) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            image.width,
            image.height,
            kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
            &buffer
        )
        guard status == kCVReturnSuccess, let buffer else { return nil }
        context.render(
            CIImage(cgImage: image),
            to: buffer,
            bounds: CGRect(x: 0, y: 0, width: image.width, height: image.height),
            colorSpace: CGColorSpaceCreateDeviceGray()
        )
        return buffer
    }
}

/// Public-API Core Image processing. It is intentionally conservative: it
/// applies local tone and color operations, and only uses depth when the caller
/// already has a permitted depth buffer. It does not acquire camera frames.
final class CameraFrameProcessor: FrameProcessor {
    private let context: CIContext
    private let qualityRenderer: CameraQualityRenderer

    init(
        context: CIContext = CIContext(options: [.cacheIntermediates: false]),
        qualityRenderer: CameraQualityRenderer = .shared
    ) {
        self.context = context
        self.qualityRenderer = qualityRenderer
    }

    func process(
        pixelBuffer: CVPixelBuffer,
        depthPixelBuffer: CVPixelBuffer? = nil,
        options: CameraProcessingOptions = CameraProcessingOptions()
    ) throws -> FrameProcessingResult {
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        guard width > 0, height > 0 else { throw FrameProcessingError.invalidPixelBuffer }

        let input = CIImage(cvPixelBuffer: pixelBuffer)
        guard !input.extent.isEmpty else { throw FrameProcessingError.unableToCreateImage }

        let decision = CameraQualityPolicy.decision(requested: options.quality)
        if options.pipeline == .nativeFallback {
            let metadata = FrameProcessingMetadata(
                inputWidth: width,
                inputHeight: height,
                decision: decision,
                appliedFeatures: [],
                portraitDepthApplied: false,
                pipeline: .nativeFallback,
                fallbackReason: options.fallbackReason == .none ? .processingFailure : options.fallbackReason
            )
            return FrameProcessingResult(image: input, metadata: metadata)
        }
        let baseResult = try qualityRenderer.process(
            input,
            options: CameraQualityRenderOptions(
                quality: decision.effective.renderQuality,
                style: .natural,
                automaticAdjustment: options.automaticAdjustment,
                hdrLikeTone: options.hdrLikeTone,
                lowLightRecovery: options.lowLightRecovery
            ),
            colorContract: .displayP3SDR
        )
        var image = baseResult.image
        var appliedFeatures = baseResult.appliedFeatures

        var portraitDepthApplied = false
        if options.portraitDepth,
           decision.shouldUsePortraitDepth,
           let depthPixelBuffer,
           let portraitImage = applyPortraitDepth(to: image, depthPixelBuffer: depthPixelBuffer) {
            image = portraitImage
            portraitDepthApplied = true
            appliedFeatures.append("shotguide_portrait_depth")
        }

        let styleResult = try qualityRenderer.process(
            image,
            options: CameraQualityRenderOptions(
                quality: decision.effective.renderQuality,
                style: options.style.renderStyle
            ),
            colorContract: .displayP3SDR
        )
        image = styleResult.image
        appliedFeatures.append(contentsOf: styleResult.appliedFeatures)

        let metadata = FrameProcessingMetadata(
            inputWidth: width,
            inputHeight: height,
            decision: decision,
            appliedFeatures: appliedFeatures,
            portraitDepthApplied: portraitDepthApplied,
            pipeline: options.pipeline,
            fallbackReason: .none
        )
        return FrameProcessingResult(image: image, metadata: metadata)
    }

    func render(
        _ result: FrameProcessingResult,
        to outputPixelBuffer: CVPixelBuffer
    ) throws {
        guard CVPixelBufferGetWidth(outputPixelBuffer) > 0,
              CVPixelBufferGetHeight(outputPixelBuffer) > 0 else {
            throw FrameProcessingError.unableToRender
        }

        let bounds = CGRect(
            x: 0,
            y: 0,
            width: CVPixelBufferGetWidth(outputPixelBuffer),
            height: CVPixelBufferGetHeight(outputPixelBuffer)
        )
        try SharedCameraLUTRenderer.shared.render(
            result.image,
            to: outputPixelBuffer,
            bounds: bounds,
            colorContract: .displayP3SDR
        )
    }

    private func applyPortraitDepth(
        to image: CIImage,
        depthPixelBuffer: CVPixelBuffer
    ) -> CIImage? {
        return DepthBokehRenderer(context: context).render(
            image: image,
            depthPixelBuffer: depthPixelBuffer,
            radius: 4
        )
    }
}

private extension CameraProcessingQuality {
    var renderQuality: CameraRenderQuality {
        switch self {
        case .economy: .economy
        case .balanced: .balanced
        case .enhanced: .enhanced
        case .maximum: .maximum
        }
    }
}

private extension CameraProcessingStyle {
    var renderStyle: CameraRenderStyle {
        switch self {
        case .natural: .natural
        case .warm: .warm
        case .cool: .cool
        case .highContrast: .highContrast
        case .monochrome: .monochrome
        }
    }
}
