@preconcurrency import AVFoundation
import AudioToolbox
import CoreMedia
import CoreGraphics
import Foundation

final class EnhancedMicrophoneRecorder: @unchecked Sendable {
    private enum RecorderError: Error, LocalizedError {
        case alreadyFinished
        case invalidSample(String)
        case missingVideo
        case missingAudio
        case writer(String)
        case boundedBufferOverflow(String)

        var errorDescription: String? {
            switch self {
            case .alreadyFinished:
                return "Enhanced microphone recorder가 이미 종료되었습니다."
            case .invalidSample(let message):
                return message
            case .missingVideo:
                return "Enhanced microphone recording에 유효한 영상이 없습니다."
            case .missingAudio:
                return "Enhanced microphone recording에 유효한 오디오가 없습니다."
            case .writer(let message):
                return message
            case .boundedBufferOverflow(let message):
                return message
            }
        }
    }

    private struct NormalizedAudio {
        let samples: [Float]
        let durationSeconds: Double
    }

    private struct PendingAudioSample {
        let routeID: String
        let sourceSeconds: Double
        let audio: NormalizedAudio
    }

    private struct AudioFormatSignature: Equatable {
        let sampleRate: Double
        let formatID: AudioFormatID
        let formatFlags: AudioFormatFlags
        let channels: UInt32
        let bytesPerFrame: UInt32
        let bitsPerChannel: UInt32
    }

    private struct RouteConverterState {
        let signature: AudioFormatSignature
        let converter: AVAudioConverter
    }

    private struct RouteBuffer {
        var startFrame: Int64
        var samples: [Float] = []
        var previousFrame: (left: Float, right: Float)?

        var endFrame: Int64 {
            startFrame + Int64(samples.count / 2)
        }
    }

    private struct MixedAudioChunk {
        let startFrame: Int64
        let samples: [Float]

        var frameCount: Int {
            samples.count / 2
        }
    }

    private static let sampleRate = 48_000.0
    private static let channelCount = 2
    private static let mixBlockFrameCount = 480
    private static let mixLookaheadFrameCount = 480
    private static let maximumRouteCount = 3
    private static let maximumRouteBufferedFrames = 96_000
    private static let maximumPendingAudioFrames = 96_000
    private static let maximumPreVideoAudioFrames = 96_000
    private static let maximumPendingVideoCount = 2
    private static let routeRetirementGapSeconds = 1.0

    private let lock = NSLock()
    private let outputURL: URL
    private let videoSettings: [String: Any]
    private let videoTransform: CGAffineTransform
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var mixedAudioFormatDescription: CMAudioFormatDescription?
    private let fusionEngine = ClearSceneSelectiveFusionEngine()
    private var routeConverters: [String: RouteConverterState] = [:]
    private var routeLastInputEndSeconds: [String: Double] = [:]

    private var didFinish = false
    private var paused = false
    private var videoPauseNeedsAlignment = false
    private var audioPauseNeedsAlignment = false
    private var videoPauseAnchorSourceSeconds: Double?
    private var audioPauseAnchorSourceSeconds: Double?
    private var videoPauseOffsetSeconds = 0.0
    private var audioPauseOffsetSeconds = 0.0
    private var originSourceSeconds: Double?
    private var audioOriginSourceSeconds: Double?
    private var audioOriginOutputSeconds: Double?
    private var lastAcceptedVideoSourceEndSeconds: Double?
    private var lastAcceptedAudioSourceEndSeconds: Double?
    private var failure: Error?

    private var routeBuffers: [String: RouteBuffer] = [:]
    private var pendingPreVideoAudio: [PendingAudioSample] = []
    private var pendingPreVideoAudioFrames = 0
    private var mixCursorFrame: Int64?
    private var pendingAudio: [MixedAudioChunk] = []
    private var pendingAudioFrames = 0
    private var pendingVideo: [CMSampleBuffer] = []
    private var lastScheduledAudioEndFrame: Int64?
    private var lastScheduledVideoPTS: Double?
    private var lastWrittenVideoPTS: Double?
    private var droppedVideoCount = 0

    private var receivedVideoCount = 0
    private var writtenVideoCount = 0
    private var writtenAudioFrameCount: Int64 = 0
    private var receivedValidAudio = false

    init(
        outputURL: URL,
        videoSettings: [String: Any],
        metadata: [AVMetadataItem],
        transform: CGAffineTransform = .identity
    ) throws {
        self.outputURL = outputURL
        self.videoSettings = videoSettings
        self.videoTransform = transform

        if FileManager.default.fileExists(atPath: outputURL.path) {
            throw RecorderError.writer("Enhanced microphone output URL이 이미 존재합니다.")
        }
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
        writer.metadata = metadata
        self.writer = writer
    }

    func appendVideo(_ sampleBuffer: CMSampleBuffer) {
        lock.lock()
        defer { lock.unlock() }

        guard !didFinish, !paused, failure == nil else { return }
        receivedVideoCount += 1

        guard CMSampleBufferGetNumSamples(sampleBuffer) > 0,
              let sourceFormat = CMSampleBufferGetFormatDescription(sampleBuffer),
              let sourceSeconds = numericSeconds(
                  CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
              ) else {
            recordFailure(RecorderError.invalidSample("Enhanced microphone video sample의 timing 또는 format이 없습니다."))
            return
        }

        applyPendingVideoPauseAlignment(for: sourceSeconds)
        if originSourceSeconds == nil {
            originSourceSeconds = sourceSeconds
        }
        guard let retimedSeconds = outputSeconds(for: sourceSeconds), retimedSeconds >= -0.000_001 else {
            recordVideoDrop(reason: "before_recording_epoch")
            return
        }
        let outputSeconds = max(0, retimedSeconds)
        if let previous = lastScheduledVideoPTS, outputSeconds <= previous + 0.000_001 {
            recordVideoDrop(reason: "late_video_timestamp")
            return
        }

        do {
            if videoInput == nil {
                try startWriter(sourceFormat: sourceFormat)
            }
            guard let retimed = retimedVideoSample(sampleBuffer, outputSeconds: outputSeconds) else {
                recordFailure(RecorderError.invalidSample("Enhanced microphone video timing을 보정할 수 없습니다."))
                return
            }
            pendingVideo.append(retimed)
            lastScheduledVideoPTS = outputSeconds
            let duration = max(0, durationSeconds(of: sampleBuffer))
            lastAcceptedVideoSourceEndSeconds = sourceSeconds + duration
            if pendingVideo.count > Self.maximumPendingVideoCount {
                pendingVideo.removeLast()
                recordVideoDrop(reason: "writer_back_pressure")
            }
            flushPendingVideo()
            flushPendingAudio()
        } catch {
            recordFailure(error)
        }
    }

    func appendAudio(_ sampleBuffer: CMSampleBuffer, routeID: String) {
        lock.lock()
        defer { lock.unlock() }
        guard !didFinish, !paused, failure == nil, originSourceSeconds != nil else { return }

        let normalized: NormalizedAudio
        do {
            normalized = try normalizeAudio(sampleBuffer, routeID: routeID)
        } catch {
            recordFailure(error)
            return
        }
        guard !didFinish, !paused, failure == nil else { return }
        guard !routeID.isEmpty else {
            recordFailure(RecorderError.invalidSample("Enhanced microphone audio routeID가 비어 있습니다."))
            return
        }
        guard !normalized.samples.isEmpty else {
            recordFailure(RecorderError.invalidSample("Enhanced microphone audio sample이 비어 있습니다."))
            return
        }

        guard let sourceSeconds = numericSeconds(
            CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        ) else {
            recordFailure(RecorderError.invalidSample("Enhanced microphone audio sample의 timing이 없습니다."))
            return
        }
        applyPendingAudioPauseAlignment(for: sourceSeconds)
        if audioOriginSourceSeconds == nil {
            audioOriginSourceSeconds = sourceSeconds
            audioOriginOutputSeconds = max(0, lastScheduledVideoPTS ?? 0)
            CameraDiagnostics.shared.record("enhanced_microphone_clock_aligned", fields: [
                "video_origin_seconds": String(format: "%.6f", originSourceSeconds ?? 0),
                "audio_origin_seconds": String(format: "%.6f", sourceSeconds),
                "audio_output_seconds": String(format: "%.6f", audioOriginOutputSeconds ?? 0)
            ])
        }
        guard let exactStartFrame = exactAudioOutputFrame(sourceSeconds: sourceSeconds) else { return }

        var samples = normalized.samples
        if exactStartFrame < 0 {
            let framesToTrim = min(samples.count / 2, Int(ceil(-exactStartFrame)))
            samples.removeFirst(framesToTrim * 2)
            guard !samples.isEmpty else { return }
        }
        let integerStartFrame = Int64(floor(max(0, exactStartFrame)))
        let external = routeID.hasSuffix("external")
        if external != routeBuffers.keys.contains(where: { $0.hasSuffix("external") }), !routeBuffers.isEmpty {
            routeBuffers.removeAll()
            routeConverters = routeConverters.filter { $0.key == routeID }
        }
        if routeBuffers[routeID] == nil, routeBuffers.count >= Self.maximumRouteCount {
            if let oldest = routeBuffers.min(by: { $0.value.endFrame < $1.value.endFrame }),
               integerStartFrame - oldest.value.endFrame > 2_400 {
                routeBuffers.removeValue(forKey: oldest.key)
                routeConverters.removeValue(forKey: oldest.key)
            } else {
                routeConverters.removeValue(forKey: routeID)
                return
            }
        }
        let fraction = max(0, exactStartFrame - floor(exactStartFrame))
        if fraction > 0.000_001 {
            let previousFrame = routeBuffers[routeID]?.previousFrame
            samples = ClearSceneFractionalDelay.apply(
                samples,
                fraction: fraction,
                previousFrame: previousFrame
            )
        }
        insert(samples: samples, at: integerStartFrame, routeID: routeID)
        if let last = samples.last,
           samples.count >= 2,
           var route = routeBuffers[routeID] {
            route.previousFrame = (
                left: samples[samples.count - 2],
                right: last
            )
            routeBuffers[routeID] = route
        }
        receivedValidAudio = true
        let audioEndSeconds = sourceSeconds + normalized.durationSeconds
        lastAcceptedAudioSourceEndSeconds = max(
            lastAcceptedAudioSourceEndSeconds ?? audioEndSeconds,
            audioEndSeconds
        )
        drainMix(final: false)
        flushPendingAudio()
    }

    func setPaused(_ paused: Bool) {
        lock.lock()
        defer { lock.unlock() }
        guard !didFinish, self.paused != paused else { return }

        self.paused = paused
        if paused {
            drainMix(final: true)
            flushPendingAudio()
            for state in routeConverters.values { state.converter.reset() }
            videoPauseAnchorSourceSeconds = lastAcceptedVideoSourceEndSeconds
            audioPauseAnchorSourceSeconds = lastAcceptedAudioSourceEndSeconds
            videoPauseNeedsAlignment = videoPauseAnchorSourceSeconds != nil
            audioPauseNeedsAlignment = audioPauseAnchorSourceSeconds != nil
        } else {
            videoPauseNeedsAlignment = videoPauseAnchorSourceSeconds != nil
            audioPauseNeedsAlignment = audioPauseAnchorSourceSeconds != nil
        }
    }

    func cancel() {
        lock.lock()
        guard !didFinish else {
            lock.unlock()
            return
        }
        didFinish = true
        let writer = self.writer
        self.writer = nil
        videoInput = nil
        audioInput = nil
        pendingAudio.removeAll()
        pendingVideo.removeAll()
        routeBuffers.removeAll()
        lock.unlock()

        writer?.cancelWriting()
        removeOutputFile()
    }

    func finish() async throws -> URL {
        let (initialFailure, writer, initialVideoInput, initialAudioInput) = try lock.withLock {
            guard !didFinish else { throw RecorderError.alreadyFinished }
            didFinish = true
            drainMix(final: true)
            flushPendingVideo()
            flushPendingAudio()
            return (failure, self.writer, videoInput, audioInput)
        }

        if let initialFailure {
            cleanup(writer)
            throw initialFailure
        }
        guard let writer, let initialVideoInput, let initialAudioInput else {
            cleanup(writer)
            throw RecorderError.missingVideo
        }

        do {
            for _ in 0..<500 {
                let (currentFailure, pending) = lock.withLock {
                    drainMix(final: true)
                    flushPendingVideo()
                    flushPendingAudio()
                    return (failure, pendingVideo.isEmpty && pendingAudio.isEmpty)
                }

                if let currentFailure {
                    cleanup(writer)
                    throw currentFailure
                }
                if pending { break }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
        } catch {
            cleanup(writer)
            throw error
        }

        let (finalFailure, hasWrittenVideo, hasWrittenAudio, hasPendingMedia) = lock.withLock {
            (failure, writtenVideoCount > 0, writtenAudioFrameCount > 0,
             !pendingVideo.isEmpty || !pendingAudio.isEmpty)
        }

        if let finalFailure {
            cleanup(writer)
            throw finalFailure
        }
        guard hasWrittenVideo else {
            cleanup(writer)
            throw RecorderError.missingVideo
        }
        guard receivedValidAudio, hasWrittenAudio else {
            cleanup(writer)
            throw RecorderError.missingAudio
        }
        guard !hasPendingMedia else {
            cleanup(writer)
            throw RecorderError.boundedBufferOverflow("Enhanced microphone media writer가 종료 전에 pending buffer를 비우지 못했습니다.")
        }

        initialVideoInput.markAsFinished()
        initialAudioInput.markAsFinished()
        await withCheckedContinuation { continuation in
            writer.finishWriting {
                continuation.resume()
            }
        }
        guard writer.status == .completed else {
            let error = writer.error.map {
                RecorderError.writer($0.localizedDescription)
            } ?? RecorderError.writer("Enhanced microphone writer가 완료되지 않았습니다.")
            cleanup(writer)
            throw error
        }

        lock.withLock { self.writer = nil }
        CameraDiagnostics.shared.record("enhanced_microphone_recording_finished", fields: [
            "video_frames": String(writtenVideoCount), "video_drops": String(droppedVideoCount),
            "audio_frames": String(writtenAudioFrameCount), "audio_channels": String(Self.channelCount)
        ])
        return outputURL
    }

    private func startWriter(sourceFormat: CMFormatDescription) throws {
        guard let writer else {
            throw RecorderError.writer("Enhanced microphone writer가 없습니다.")
        }

        let videoInput = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: videoSettings,
            sourceFormatHint: sourceFormat
        )
        videoInput.expectsMediaDataInRealTime = true
        videoInput.transform = videoTransform

        let audioInput = AVAssetWriterInput(
            mediaType: .audio,
            outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: Self.sampleRate,
                AVNumberOfChannelsKey: Self.channelCount,
                AVEncoderBitRateKey: 192_000
            ]
        )
        audioInput.expectsMediaDataInRealTime = true

        guard writer.canAdd(videoInput), writer.canAdd(audioInput) else {
            throw RecorderError.writer("Enhanced microphone writer 입력을 추가할 수 없습니다.")
        }
        writer.add(videoInput)
        writer.add(audioInput)
        guard writer.startWriting() else {
            throw RecorderError.writer(
                writer.error?.localizedDescription ?? "Enhanced microphone writer를 시작할 수 없습니다."
            )
        }
        writer.startSession(atSourceTime: .zero)
        self.videoInput = videoInput
        self.audioInput = audioInput
    }

    private func normalizeAudio(
        _ sampleBuffer: CMSampleBuffer,
        routeID: String
    ) throws -> NormalizedAudio {
        guard CMSampleBufferGetNumSamples(sampleBuffer) > 0,
              CMSampleBufferDataIsReady(sampleBuffer),
              let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer),
              var streamDescription = CMAudioFormatDescriptionGetStreamBasicDescription(
                  formatDescription
              )?.pointee else {
            throw RecorderError.invalidSample("Enhanced microphone audio sample의 PCM format이 없습니다.")
        }
        guard streamDescription.mFormatID == kAudioFormatLinearPCM,
              streamDescription.mSampleRate.isFinite,
              (8_000...192_000).contains(streamDescription.mSampleRate),
              streamDescription.mChannelsPerFrame > 0,
              streamDescription.mChannelsPerFrame <= 2 else {
            throw RecorderError.invalidSample("Enhanced microphone은 1~2채널 linear PCM audio만 지원합니다.")
        }

        let inputFrameCount = CMSampleBufferGetNumSamples(sampleBuffer)
        guard inputFrameCount <= 65_536 else {
            throw RecorderError.invalidSample("Enhanced microphone audio sample frame 수가 너무 큽니다.")
        }
        guard let sourceFormat = AVAudioFormat(streamDescription: &streamDescription),
              let sourceBuffer = AVAudioPCMBuffer(
                  pcmFormat: sourceFormat,
                  frameCapacity: AVAudioFrameCount(inputFrameCount)
              ) else {
            throw RecorderError.invalidSample("Enhanced microphone source PCM buffer를 구성할 수 없습니다.")
        }
        sourceBuffer.frameLength = AVAudioFrameCount(inputFrameCount)
        let copyStatus = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer,
            at: 0,
            frameCount: Int32(inputFrameCount),
            into: sourceBuffer.mutableAudioBufferList
        )
        guard copyStatus == noErr else {
            throw RecorderError.invalidSample("Enhanced microphone PCM data를 복사할 수 없습니다.")
        }

        guard let destinationFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Self.sampleRate,
            channels: AVAudioChannelCount(Self.channelCount),
            interleaved: true
        ) else {
            throw RecorderError.invalidSample("Enhanced microphone resampler를 구성할 수 없습니다.")
        }

        let signature = AudioFormatSignature(
            sampleRate: streamDescription.mSampleRate,
            formatID: streamDescription.mFormatID,
            formatFlags: streamDescription.mFormatFlags,
            channels: streamDescription.mChannelsPerFrame,
            bytesPerFrame: streamDescription.mBytesPerFrame,
            bitsPerChannel: streamDescription.mBitsPerChannel
        )
        let converter: AVAudioConverter
        if let state = routeConverters[routeID], state.signature == signature {
            converter = state.converter
        } else {
            routeConverters[routeID]?.converter.reset()
            guard let newConverter = AVAudioConverter(
                from: sourceFormat,
                to: destinationFormat
            ) else {
                throw RecorderError.invalidSample("Enhanced microphone resampler를 구성할 수 없습니다.")
            }
            converter = newConverter
            converter.primeMethod = .none
            routeConverters[routeID] = RouteConverterState(
                signature: signature,
                converter: newConverter
            )
        }

        let outputCapacity = AVAudioFrameCount(
            max(
                1,
                Int(ceil(Double(inputFrameCount) * Self.sampleRate / streamDescription.mSampleRate)) + 4
            )
        )
        guard let outputBuffer = AVAudioPCMBuffer(
            pcmFormat: destinationFormat,
            frameCapacity: outputCapacity
        ) else {
            throw RecorderError.invalidSample("Enhanced microphone output PCM buffer를 구성할 수 없습니다.")
        }
        var suppliedInput = false
        var conversionError: NSError?
        let conversionStatus = converter.convert(to: outputBuffer, error: &conversionError) {
            _, inputStatus in
            guard !suppliedInput else {
                inputStatus.pointee = .noDataNow
                return nil
            }
            suppliedInput = true
            inputStatus.pointee = .haveData
            return sourceBuffer
        }
        guard conversionStatus == .haveData || conversionStatus == .inputRanDry,
              outputBuffer.frameLength > 0 else {
            throw RecorderError.invalidSample(
                "Enhanced microphone PCM resampling에 실패했습니다: \(conversionError?.localizedDescription ?? "알 수 없는 converter 오류")"
            )
        }

        let frameCount = Int(outputBuffer.frameLength)
        guard frameCount > 0 else {
            throw RecorderError.invalidSample("Enhanced microphone resampling 결과가 비어 있습니다.")
        }
        let outputList = UnsafeMutableAudioBufferListPointer(outputBuffer.mutableAudioBufferList)
        guard outputList.count == 1,
              outputList[0].mNumberChannels == UInt32(Self.channelCount),
              let data = outputList[0].mData else {
            throw RecorderError.invalidSample("Enhanced microphone stereo PCM output이 interleaved가 아닙니다.")
        }
        let pointer = data.assumingMemoryBound(to: Float.self)
        let samples = Array(
            UnsafeBufferPointer(start: pointer, count: frameCount * Self.channelCount)
        )
        return NormalizedAudio(
            samples: samples,
            durationSeconds: Double(inputFrameCount) / streamDescription.mSampleRate
        )
    }

    private func insert(samples: [Float], at startFrame: Int64, routeID: String) {
        guard !samples.isEmpty else { return }
        var route = routeBuffers[routeID] ?? RouteBuffer(startFrame: startFrame)
        var adjustedStartFrame = startFrame
        var adjustedSamples = samples

        if route.samples.isEmpty {
            if routeBuffers[routeID] != nil, startFrame < route.startFrame {
                return
            }
            route.startFrame = startFrame
        }
        if adjustedStartFrame < route.startFrame {
            let dropFrames = min(
                adjustedSamples.count / 2,
                Int(route.startFrame - adjustedStartFrame)
            )
            if dropFrames >= adjustedSamples.count / 2 { return }
            adjustedSamples = Array(adjustedSamples.dropFirst(dropFrames * 2))
            adjustedStartFrame += Int64(dropFrames)
        }

        if adjustedStartFrame > route.endFrame {
            let gapFrames = adjustedStartFrame - route.endFrame
            if gapFrames > Int64(Self.maximumRouteBufferedFrames) {
                route.startFrame = adjustedStartFrame
                route.samples = adjustedSamples
            } else {
                route.samples.append(contentsOf: repeatElement(
                    Float.zero,
                    count: Int(gapFrames) * Self.channelCount
                ))
                route.samples.append(contentsOf: adjustedSamples)
            }
        } else {
            let overlapFrames = max(0, route.endFrame - adjustedStartFrame)
            let incomingFrames = adjustedSamples.count / Self.channelCount
            if overlapFrames >= Int64(incomingFrames) { return }
            if overlapFrames > 0 {
                adjustedSamples = Array(
                    adjustedSamples.dropFirst(Int(overlapFrames) * Self.channelCount)
                )
            }
            route.samples.append(contentsOf: adjustedSamples)
        }

        let frameCount = route.samples.count / Self.channelCount
        if frameCount > Self.maximumRouteBufferedFrames {
            let dropFrames = frameCount - Self.maximumRouteBufferedFrames
            route.samples.removeFirst(dropFrames * Self.channelCount)
            route.startFrame += Int64(dropFrames)
        }
        routeBuffers[routeID] = route
    }

    private func drainMix(final: Bool) {
        while failure == nil {
            let availableRoutes = routeBuffers.values.filter { !$0.samples.isEmpty }
            guard !availableRoutes.isEmpty else { return }
            if mixCursorFrame == nil {
                mixCursorFrame = availableRoutes.map(\.startFrame).min()
            }
            guard let cursor = mixCursorFrame else { return }
            guard let maximumEndFrame = availableRoutes.map(\.endFrame).max(), cursor < maximumEndFrame else {
                return
            }

            let overlappingRoutes = routeBuffers.filter { _, route in
                route.startFrame < maximumEndFrame && route.endFrame > cursor
            }
            if overlappingRoutes.isEmpty {
                if let nextStart = availableRoutes
                    .map(\.startFrame)
                    .filter({ $0 > cursor })
                    .min() {
                    mixCursorFrame = nextStart
                    continue
                }
                return
            }

            let availableFrames = maximumEndFrame - cursor
            if !final,
               availableFrames < Int64(Self.mixBlockFrameCount + Self.mixLookaheadFrameCount) {
                return
            }
            let frameCount = Int(
                min(Int64(Self.mixBlockFrameCount), availableFrames)
            )
            guard frameCount > 0 else { return }

            let blocks = overlappingRoutes.map { routeID, route in
                ClearSceneAudioRouteBlock(
                    routeID: routeID,
                    samples: blockSamples(
                        from: route,
                        startFrame: cursor,
                        frameCount: frameCount
                    )
                )
            }
            let fused = fusionEngine.process(blocks)
            guard fused.samples.count >= frameCount * Self.channelCount else {
                recordFailure(RecorderError.invalidSample("Enhanced microphone fusion 결과가 비어 있습니다."))
                return
            }
            enqueueMixedAudio(
                samples: Array(fused.samples.prefix(frameCount * Self.channelCount)),
                startFrame: cursor
            )
            guard failure == nil else { return }
            mixCursorFrame = cursor + Int64(frameCount)
            trimRouteBuffers(before: mixCursorFrame ?? cursor)
        }
    }

    private func blockSamples(
        from route: RouteBuffer,
        startFrame: Int64,
        frameCount: Int
    ) -> [Float] {
        var output = [Float](repeating: 0, count: frameCount * Self.channelCount)
        let overlapStart = max(startFrame, route.startFrame)
        let overlapEnd = min(startFrame + Int64(frameCount), route.endFrame)
        guard overlapEnd > overlapStart else { return output }

        let sourceOffset = Int(overlapStart - route.startFrame) * Self.channelCount
        let destinationOffset = Int(overlapStart - startFrame) * Self.channelCount
        let copyCount = Int(overlapEnd - overlapStart) * Self.channelCount
        output.replaceSubrange(
            destinationOffset..<(destinationOffset + copyCount),
            with: route.samples[sourceOffset..<(sourceOffset + copyCount)]
        )
        return output
    }

    private func trimRouteBuffers(before frame: Int64) {
        for routeID in routeBuffers.keys {
            guard var route = routeBuffers[routeID], !route.samples.isEmpty else { continue }
            let dropFrames = min(
                route.samples.count / Self.channelCount,
                max(0, Int(frame - route.startFrame))
            )
            if dropFrames > 0 {
                route.samples.removeFirst(dropFrames * Self.channelCount)
                route.startFrame += Int64(dropFrames)
            }
            routeBuffers[routeID] = route
        }
    }

    private func enqueueMixedAudio(samples: [Float], startFrame: Int64) {
        guard samples.count >= Self.channelCount else { return }
        var adjustedSamples = samples
        var adjustedStartFrame = startFrame

        if let lastEnd = lastScheduledAudioEndFrame {
            if adjustedStartFrame < lastEnd {
                let dropFrames = min(
                    adjustedSamples.count / Self.channelCount,
                    Int(lastEnd - adjustedStartFrame)
                )
                if dropFrames >= adjustedSamples.count / Self.channelCount { return }
                adjustedSamples = Array(adjustedSamples.dropFirst(dropFrames * Self.channelCount))
                adjustedStartFrame += Int64(dropFrames)
            }
        }
        guard !adjustedSamples.isEmpty else { return }

        let chunk = MixedAudioChunk(startFrame: adjustedStartFrame, samples: adjustedSamples)
        pendingAudio.append(chunk)
        pendingAudioFrames += chunk.frameCount
        lastScheduledAudioEndFrame = adjustedStartFrame + Int64(chunk.frameCount)
        guard pendingAudioFrames <= Self.maximumPendingAudioFrames else {
            recordFailure(RecorderError.boundedBufferOverflow("Enhanced microphone audio writer back pressure가 한도를 초과했습니다."))
            return
        }
        flushPendingAudio()
    }

    private func flushPendingVideo() {
        guard let videoInput else { return }
        while !pendingVideo.isEmpty {
            guard videoInput.isReadyForMoreMediaData else { return }
            let sample = pendingVideo[0]
            guard videoInput.append(sample) else {
                recordFailure(RecorderError.writer(
                    writer?.error?.localizedDescription ?? "Enhanced microphone video sample append에 실패했습니다."
                ))
                return
            }
            pendingVideo.removeFirst()
            writtenVideoCount += 1
            lastWrittenVideoPTS = numericSeconds(
                CMSampleBufferGetPresentationTimeStamp(sample)
            )
        }
    }

    private func flushPendingAudio() {
        guard let audioInput else { return }
        while !pendingAudio.isEmpty {
            guard audioInput.isReadyForMoreMediaData else { return }
            let chunk = pendingAudio[0]
            let sample: CMSampleBuffer
            do {
                sample = try makeAudioSample(chunk)
            } catch {
                recordFailure(error)
                return
            }
            guard audioInput.append(sample) else {
                recordFailure(RecorderError.writer(
                    writer?.error?.localizedDescription ?? "Enhanced microphone audio sample append에 실패했습니다."
                ))
                return
            }
            pendingAudio.removeFirst()
            pendingAudioFrames -= chunk.frameCount
            writtenAudioFrameCount += Int64(chunk.frameCount)
        }
    }

    private func makeAudioSample(_ chunk: MixedAudioChunk) throws -> CMSampleBuffer {
        if mixedAudioFormatDescription == nil {
            var streamDescription = AudioStreamBasicDescription(
                mSampleRate: Self.sampleRate,
                mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagIsFloat
                    | kAudioFormatFlagIsPacked
                    | kAudioFormatFlagsNativeEndian
                    | kAudioFormatFlagIsNonInterleaved,
                mBytesPerPacket: UInt32(MemoryLayout<Float>.size * Self.channelCount),
                mFramesPerPacket: 1,
                mBytesPerFrame: UInt32(MemoryLayout<Float>.size * Self.channelCount),
                mChannelsPerFrame: UInt32(Self.channelCount),
                mBitsPerChannel: UInt32(MemoryLayout<Float>.size * 8),
                mReserved: 0
            )
            streamDescription.mFormatFlags = kAudioFormatFlagsNativeFloatPacked
            var formatDescription: CMAudioFormatDescription?
            let status = CMAudioFormatDescriptionCreate(
                allocator: kCFAllocatorDefault,
                asbd: &streamDescription,
                layoutSize: 0,
                layout: nil,
                magicCookieSize: 0,
                magicCookie: nil,
                extensions: nil,
                formatDescriptionOut: &formatDescription
            )
            guard status == noErr, let formatDescription else {
                throw RecorderError.writer("Enhanced microphone output PCM format을 구성할 수 없습니다.")
            }
            mixedAudioFormatDescription = formatDescription
        }

        let data = chunk.samples.withUnsafeBytes { Data($0) }
        var blockBuffer: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: data.count,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: data.count,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard status == kCMBlockBufferNoErr, let blockBuffer else {
            throw RecorderError.writer("Enhanced microphone PCM block buffer를 구성할 수 없습니다.")
        }
        status = data.withUnsafeBytes { bytes in
            guard let source = bytes.baseAddress else { return kCMBlockBufferBadCustomBlockSourceErr }
            return CMBlockBufferReplaceDataBytes(
                with: source,
                blockBuffer: blockBuffer,
                offsetIntoDestination: 0,
                dataLength: data.count
            )
        }
        guard status == kCMBlockBufferNoErr else {
            throw RecorderError.writer("Enhanced microphone PCM block buffer에 데이터를 쓸 수 없습니다.")
        }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 48_000),
            presentationTimeStamp: CMTime(value: chunk.startFrame, timescale: 48_000),
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        var sampleSize = MemoryLayout<Float>.size * Self.channelCount
        status = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: mixedAudioFormatDescription,
            sampleCount: chunk.frameCount,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sample
        )
        guard status == noErr, let sample else {
            throw RecorderError.writer("Enhanced microphone output audio sample을 구성할 수 없습니다.")
        }
        return sample
    }

    private func retimedVideoSample(
        _ sampleBuffer: CMSampleBuffer,
        outputSeconds: Double
    ) -> CMSampleBuffer? {
        var timing = CMSampleTimingInfo()
        guard CMSampleBufferGetSampleTimingInfo(
            sampleBuffer,
            at: 0,
            timingInfoOut: &timing
        ) == noErr else {
            return nil
        }
        let preferredTimescale = max(
            600,
            Int(timing.presentationTimeStamp.timescale)
        )
        timing.presentationTimeStamp = CMTime(
            seconds: outputSeconds,
            preferredTimescale: Int32(preferredTimescale)
        )
        var retimed: CMSampleBuffer?
        let status = CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: sampleBuffer,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleBufferOut: &retimed
        )
        return status == noErr ? retimed : nil
    }

    private func applyPendingVideoPauseAlignment(for sourceSeconds: Double) {
        guard videoPauseNeedsAlignment else { return }
        if let anchor = videoPauseAnchorSourceSeconds {
            videoPauseOffsetSeconds += max(0, sourceSeconds - anchor)
        }
        videoPauseNeedsAlignment = false
        videoPauseAnchorSourceSeconds = nil
    }

    private func applyPendingAudioPauseAlignment(for sourceSeconds: Double) {
        guard audioPauseNeedsAlignment else { return }
        if let anchor = audioPauseAnchorSourceSeconds {
            audioPauseOffsetSeconds += max(0, sourceSeconds - anchor)
        }
        audioPauseNeedsAlignment = false
        audioPauseAnchorSourceSeconds = nil
    }

    private func outputSeconds(for sourceSeconds: Double) -> Double? {
        guard let originSourceSeconds else { return nil }
        return sourceSeconds - originSourceSeconds - videoPauseOffsetSeconds
    }

    private func exactAudioOutputFrame(sourceSeconds: Double) -> Double? {
        guard let audioOriginSourceSeconds, let audioOriginOutputSeconds else { return nil }
        return (
            audioOriginOutputSeconds
                + sourceSeconds
                - audioOriginSourceSeconds
                - audioPauseOffsetSeconds
        ) * Self.sampleRate
    }

    private func durationSeconds(of sampleBuffer: CMSampleBuffer) -> Double {
        let duration = CMSampleBufferGetDuration(sampleBuffer)
        let seconds = CMTimeGetSeconds(duration)
        return seconds.isFinite && seconds > 0 ? seconds : 0
    }

    private func numericSeconds(_ time: CMTime) -> Double? {
        let seconds = CMTimeGetSeconds(time)
        guard time.isNumeric, seconds.isFinite else { return nil }
        return seconds
    }

    private func recordFailure(_ error: Error) {
        if failure == nil {
            failure = error
        }
    }

    private func recordVideoDrop(reason: String) {
        droppedVideoCount += 1
        if droppedVideoCount == 1 || droppedVideoCount.isMultiple(of: 30) {
            CameraDiagnostics.shared.record("enhanced_microphone_video_drop", fields: [
                "reason": reason, "count": String(droppedVideoCount)
            ])
        }
    }

    private func cleanup(_ writer: AVAssetWriter?) {
        writer?.cancelWriting()
        removeOutputFile()
    }

    private func removeOutputFile() {
        try? FileManager.default.removeItem(at: outputURL)
    }
}
