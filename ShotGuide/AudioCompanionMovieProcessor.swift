import Accelerate
@preconcurrency import AVFoundation
import CameraCore
import CameraMediaProcessing
import CameraQualityCore
import CoreGraphics
import CoreText
import CoreVideo
import Foundation

// RFC0041006: Own PCM readback, companion rendering and partial-output cleanup.
struct UnusedAudioCompanionMovie: Equatable, Sendable {
    let wavURL: URL
    let movieURL: URL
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

struct ClearSceneFinalMixReport: Equatable, Sendable {
    let rawInputRouteCount: Int
    /// Maximum number of routes retained by ClearScene in any processed block.
    let inputRouteCount: Int
    let processedFrameCount: Int64
    let voiceSelections: [String: Int]
    let ambientSelections: [String: Int]
    let duplicateRouteDetections: Int
    let droppedRouteIDs: [String]
    let fallbackReasons: [String: Int]
    let noiseAttenuationBlocks: Int
    let singleReferenceBlocks: Int
    let outputWriteCount: Int
    /// Media-relative presentation time of the earliest selected source route.
    /// The WAV sample at t=0 corresponds to the recording manifest's common
    /// start epoch plus this offset.
    let commonOriginSeconds: Double
}

struct FinalMixMovieResult: Equatable, Sendable {
    let movieURL: URL
    /// Media-relative offset used as WAV sample zero by ClearScene.
    let commonOriginSeconds: Double
}

private final class ClearScenePCMStream {
    let routeID: String
    private let reader: AVAssetReader
    private let output: AVAssetReaderTrackOutput
    private let originSeconds: Double
    private var samples: [Float] = []
    private var sampleOffset = 0
    private var decodedTimelineEndFrame = 0
    private var finished = false
    private var previousSourceFrame: (left: Float, right: Float)?
    private let sampleRate = 48_000.0
    private let channelCount = 2

    private init(
        routeID: String,
        reader: AVAssetReader,
        output: AVAssetReaderTrackOutput,
        originSeconds: Double
    ) {
        self.routeID = routeID
        self.reader = reader
        self.output = output
        self.originSeconds = originSeconds
    }

    static func firstAudioPTS(source: DualCaptureAudioOutputSource) async throws -> Double {
        let asset = AVURLAsset(url: source.sourceURL)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw CaptureError.captureFailed("The final mix route \(source.routeID) has no audio.")
        }
        let timeRange = try await track.load(.timeRange)
        return timeRange.start.isNumeric ? timeRange.start.seconds : 0
    }

    static func make(
        source: DualCaptureAudioOutputSource,
        commonOriginSeconds: Double
    ) async throws -> ClearScenePCMStream {
        let asset = AVURLAsset(url: source.sourceURL)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw CaptureError.captureFailed("The final mix route \(source.routeID) has no audio.")
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
        )
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw CaptureError.captureFailed("The final mix route \(source.routeID) reader could not be configured.")
        }
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error
                ?? CaptureError.captureFailed("The final mix route \(source.routeID) reader could not be started.")
        }
        return ClearScenePCMStream(
            routeID: source.routeID,
            reader: reader,
            output: output,
            originSeconds: commonOriginSeconds
        )
    }

    func read(frameCount: Int) throws -> (samples: [Float], validFrameCount: Int) {
        let requestedSampleCount = frameCount * channelCount
        while availableSampleCount < requestedSampleCount, !finished {
            try decodeNextBuffer()
        }
        let validSampleCount = min(requestedSampleCount, availableSampleCount)
        var block = [Float](repeating: 0, count: requestedSampleCount)
        if validSampleCount > 0 {
            block.replaceSubrange(
                0..<validSampleCount,
                with: samples[sampleOffset..<(sampleOffset + validSampleCount)]
            )
            sampleOffset += validSampleCount
            compactIfNeeded()
        }
        return (block, validSampleCount / channelCount)
    }

    private var availableSampleCount: Int {
        samples.count - sampleOffset
    }

    private func decodeNextBuffer() throws {
        guard let sampleBuffer = output.copyNextSampleBuffer() else {
            finished = true
            if reader.status == .failed {
                throw reader.error ?? CaptureError.captureFailed("Reading the final mix route failed.")
            }
            return
        }
        guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        let byteCount = CMBlockBufferGetDataLength(blockBuffer)
        guard byteCount >= MemoryLayout<Float>.size * channelCount else { return }
        var decoded = [Float](repeating: 0, count: byteCount / MemoryLayout<Float>.size)
        let copyStatus = decoded.withUnsafeMutableBytes { bytes in
            CMBlockBufferCopyDataBytes(
                blockBuffer,
                atOffset: 0,
                dataLength: byteCount,
                destination: bytes.baseAddress!
            )
        }
        guard copyStatus == kCMBlockBufferNoErr else {
            throw CaptureError.captureFailed("The final mix PCM buffer could not be copied.")
        }
        let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let exactStartFrame = timestamp.isNumeric
            ? max(0, (timestamp.seconds - originSeconds) * sampleRate)
            : Double(decodedTimelineEndFrame)
        let startFrame = timestamp.isNumeric
            ? Int(floor(exactStartFrame))
            : decodedTimelineEndFrame
        if startFrame > decodedTimelineEndFrame {
            previousSourceFrame = nil
            samples.append(contentsOf: repeatElement(
                Float.zero,
                count: (startFrame - decodedTimelineEndFrame) * channelCount
            ))
            decodedTimelineEndFrame = startFrame
        }
        let decodedFrameCount = decoded.count / channelCount
        let lastDecodedFrame = decodedFrameCount > 0
            ? (
                left: decoded[(decodedFrameCount - 1) * channelCount],
                right: decoded[(decodedFrameCount - 1) * channelCount + 1]
            )
            : nil
        if timestamp.isNumeric {
            decoded = ClearSceneFractionalDelay.apply(
                decoded,
                fraction: exactStartFrame - floor(exactStartFrame),
                previousFrame: previousSourceFrame
            )
        }
        previousSourceFrame = lastDecodedFrame
        let overlapFrames = max(0, decodedTimelineEndFrame - startFrame)
        if overlapFrames < decodedFrameCount {
            samples.append(contentsOf: decoded.dropFirst(overlapFrames * channelCount))
            decodedTimelineEndFrame += decodedFrameCount - overlapFrames
        }
    }

    private func compactIfNeeded() {
        guard sampleOffset >= 48_000 * channelCount else { return }
        samples.removeFirst(sampleOffset)
        sampleOffset = 0
    }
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
            throw CaptureError.captureFailed("The track layout of the audio companion MOV is not valid.")
        }
        let audioDescriptions = try await audioTrack.load(.formatDescriptions)
        guard let audioDescription = audioDescriptions.first,
              let stream = CMAudioFormatDescriptionGetStreamBasicDescription(
                audioDescription
              )?.pointee,
              stream.mFormatID == kAudioFormatLinearPCM,
              stream.mBitsPerChannel == 24 else {
            throw CaptureError.captureFailed("The audio companion MOV is not 24-bit PCM.")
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
            throw CaptureError.captureFailed("The common PTS or duration of the audio companion MOV is not valid.")
        }

        let audioReader = try AVAssetReader(asset: asset)
        let audioOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
        guard audioReader.canAdd(audioOutput) else {
            throw CaptureError.captureFailed("The audio readback of the audio companion MOV could not be configured.")
        }
        audioReader.add(audioOutput)
        guard audioReader.startReading(),
              let firstAudioSample = audioOutput.copyNextSampleBuffer(),
              abs(CMSampleBufferGetPresentationTimeStamp(firstAudioSample).seconds) <= 0.005 else {
            throw audioReader.error
                ?? CaptureError.captureFailed("The first audio sample of the audio companion MOV could not be verified.")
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
            throw CaptureError.captureFailed("The video readback of the audio companion MOV could not be configured.")
        }
        videoReader.add(videoOutput)
        guard videoReader.startReading(),
              let firstVideoSample = videoOutput.copyNextSampleBuffer(),
              let pixelBuffer = CMSampleBufferGetImageBuffer(firstVideoSample) else {
            throw videoReader.error
                ?? CaptureError.captureFailed("The first video frame of the audio companion MOV could not be verified.")
        }
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly)
            videoReader.cancelReading()
        }
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            throw CaptureError.captureFailed("The pixels of the audio companion MOV could not be read.")
        }
        let bytes = baseAddress.assumingMemoryBound(to: UInt8.self)
        let x = 16
        let y = 16
        let offset = y * CVPixelBufferGetBytesPerRow(pixelBuffer) + x * 4
        let channels = [bytes[offset], bytes[offset + 1], bytes[offset + 2]]
        switch background {
        case .black:
            guard channels.allSatisfy({ $0 < 16 }) else {
                throw CaptureError.captureFailed("The unassigned route MOV is not a pure black frame.")
            }
        case .white:
            guard channels.allSatisfy({ $0 > 235 }) else {
                throw CaptureError.captureFailed("The final mix MOV is not a pure white frame.")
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
        displayLines: [String] = [],
        metadataSnapshot: CaptureMetadataSnapshot? = nil
    ) async throws -> UnusedAudioCompanionMovie {
        let outputURL = wavURL.deletingPathExtension()
            .appendingPathExtension("audio.mov")
        try await render(
            sourceURLs: [wavURL],
            outputURL: outputURL,
            backgroundGray: 0,
            displayLines: displayLines,
            metadataSnapshot: metadataSnapshot,
            context: "Unused microphone companion MOV"
        )
        do {
            _ = try await AudioCompanionMovieReadbackValidator.validate(
                at: outputURL,
                background: .black
            )
        } catch {
            try? FileManager.default.removeItem(at: outputURL)
            throw error
        }
        return UnusedAudioCompanionMovie(wavURL: wavURL, movieURL: outputURL)
    }

    func processFinalMix(
        sources: [DualCaptureAudioOutputSource],
        outputURL: URL,
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        controls: ClearSceneFusionControls = .default,
        displayLines: [String] = []
    ) async throws -> URL {
        try await processFinalMixWithReport(
            sources: sources,
            outputURL: outputURL,
            metadataSnapshot: metadataSnapshot,
            controls: controls,
            displayLines: displayLines
        ).movieURL
    }

    func processFinalMixWithReport(
        sources: [DualCaptureAudioOutputSource],
        outputURL: URL,
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        controls: ClearSceneFusionControls = .default,
        displayLines: [String] = []
    ) async throws -> FinalMixMovieResult {
        guard !sources.isEmpty else {
            throw CaptureError.captureFailed("There is no actual microphone input for the final mix.")
        }
        let beganAt = ProcessInfo.processInfo.systemUptime
        let clearSceneURL = outputURL.deletingLastPathComponent()
            .appendingPathComponent(".clearscene-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: clearSceneURL) }
        let report = try await renderClearSceneMix(
            sources: sources,
            outputURL: clearSceneURL,
            controls: controls
        )
        let mixCompletedAt = ProcessInfo.processInfo.systemUptime
        CameraDiagnostics.shared.record("clearscene_final_mix_rendered", fields: [
            "algorithm": ClearSceneSynchronizedMixer.algorithm,
            "raw_input_route_count": String(report.rawInputRouteCount),
            "selected_input_route_count": String(report.inputRouteCount),
            "input_route_count": String(report.inputRouteCount),
            "noise_reduction": "0.000",
            "bypassed": "false",
            "processed_frame_count": String(report.processedFrameCount),
            "duplicate_route_detections": String(report.duplicateRouteDetections),
            "dropped_route_ids": report.droppedRouteIDs.joined(separator: ","),
            "fallback_reasons": report.fallbackReasons
                .sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value)" }
                .joined(separator: ","),
            "noise_attenuation_blocks": String(report.noiseAttenuationBlocks),
            "single_reference_blocks": String(report.singleReferenceBlocks),
            "output_write_count": String(report.outputWriteCount),
            "elapsed_milliseconds": String(
                format: "%.3f",
                max(0, mixCompletedAt - beganAt) * 1_000
            )
        ])
        try await render(
            sourceURLs: [clearSceneURL],
            outputURL: outputURL,
            backgroundGray: 1,
            displayLines: displayLines,
            metadataSnapshot: metadataSnapshot?.addingMediaFields([
                "audioAlgorithm": ClearSceneSynchronizedMixer.algorithm,
                "audioInputRouteCount": String(report.rawInputRouteCount),
                "audioRawInputRouteCount": String(report.rawInputRouteCount),
                "audioSelectedRouteCount": String(report.inputRouteCount),
                "audioProcessedFrameCount": String(report.processedFrameCount),
                "audioNoiseReduction": "0.000",
                "audioBypassed": "false",
                "audioDroppedRouteIDs": report.droppedRouteIDs.joined(separator: ","),
                "audioFallbackReasons": report.fallbackReasons
                    .sorted { $0.key < $1.key }
                    .map { "\($0.key)=\($0.value)" }
                    .joined(separator: ",")
            ]),
            context: "Final mix companion MOV"
        )
        do {
            _ = try await AudioCompanionMovieReadbackValidator.validate(
                at: outputURL,
                background: .white
            )
        } catch {
            try? FileManager.default.removeItem(at: outputURL)
            throw error
        }
        let completedAt = ProcessInfo.processInfo.systemUptime
        CameraDiagnostics.shared.record("clearscene_final_mix_movie_completed", fields: [
            "mix_milliseconds": String(
                format: "%.3f",
                max(0, mixCompletedAt - beganAt) * 1_000
            ),
            "movie_milliseconds": String(
                format: "%.3f",
                max(0, completedAt - mixCompletedAt) * 1_000
            ),
            "total_milliseconds": String(
                format: "%.3f",
                max(0, completedAt - beganAt) * 1_000
            )
        ])
        return FinalMixMovieResult(
            movieURL: outputURL,
            commonOriginSeconds: report.commonOriginSeconds
        )
    }

    /// Returns the same media-relative origin used to place sample zero in a
    /// ClearScene mix. This is safe to call when reusing an already-rendered mix
    /// after recovering its journal entry.
    func finalMixCommonOriginSeconds(
        sources: [DualCaptureAudioOutputSource]
    ) async throws -> Double {
        let selection = try selectClearSceneSources(sources)
        var routeStartSeconds: [Double] = []
        for source in selection.selected {
            try Task.checkCancellation()
            routeStartSeconds.append(try await ClearScenePCMStream.firstAudioPTS(source: source))
        }
        guard let commonOriginSeconds = routeStartSeconds.min(), commonOriginSeconds.isFinite else {
            throw CaptureError.captureFailed("The common audio start time of the final mix could not be calculated.")
        }
        return commonOriginSeconds
    }

    private func selectClearSceneSources(
        _ sources: [DualCaptureAudioOutputSource]
    ) throws -> (unique: [DualCaptureAudioOutputSource], selected: [DualCaptureAudioOutputSource]) {
        var seenRouteIDs = Set<String>()
        var seenURLs = Set<URL>()
        let uniqueSources = sources.filter {
            !$0.routeID.isEmpty
                && seenRouteIDs.insert($0.routeID).inserted
                && seenURLs.insert($0.sourceURL).inserted
        }
        guard !uniqueSources.isEmpty else {
            throw CaptureError.captureFailed("There is no unique microphone input for the final mix.")
        }
        // OMNMX1015A: Every distinct delivered input contributes to the mix.
        return (uniqueSources, uniqueSources)
    }

    private func renderClearSceneMix(
        sources: [DualCaptureAudioOutputSource],
        outputURL: URL,
        controls: ClearSceneFusionControls
    ) async throws -> ClearSceneFinalMixReport {
        let selection = try selectClearSceneSources(sources)
        let uniqueSources = selection.unique
        let selectedSources = selection.selected
        var routeStartSeconds: [Double] = []
        for source in selectedSources {
            try Task.checkCancellation()
            routeStartSeconds.append(try await ClearScenePCMStream.firstAudioPTS(source: source))
        }
        let commonOriginSeconds = routeStartSeconds.min() ?? 0
        var streams: [ClearScenePCMStream] = []
        for source in selectedSources {
            try Task.checkCancellation()
            streams.append(try await ClearScenePCMStream.make(
                source: source,
                commonOriginSeconds: commonOriginSeconds
            ))
        }
        guard let outputFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 48_000,
            channels: 2,
            interleaved: false
        ) else {
            throw CaptureError.captureFailed("The ClearScene output format could not be configured.")
        }
        try? FileManager.default.removeItem(at: outputURL)
        let outputFile = try AVAudioFile(
            forWriting: outputURL,
            settings: outputFormat.settings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        // MULTILUT1103: half a second per block; the mix is per sample, so the block size does not change it.
        let blockFrameCount = 24_000
        let outputBatchFrameCount = 24_000
        // OMNMX1015A: Preserve the NR controls API for recovery compatibility;
        // controls currently cannot enable NR or select just one input.
        // let engine = ClearSceneSelectiveFusionEngine()
        var maximumInputRouteCount = 0
        var processedFrames: Int64 = 0
        var voiceSelections: [String: Int] = [:]
        var ambientSelections: [String: Int] = [:]
        var duplicateRouteDetections = 0
        var droppedRouteIDs = Set<String>()
        var fallbackReasons: [String: Int] = [:]
        var noiseAttenuationBlocks = 0
        var singleReferenceBlocks = 0
        var outputWriteCount = 0
        var pendingOutputSamples: [Float] = []
        pendingOutputSamples.reserveCapacity(outputBatchFrameCount * 2)

        func flushOutput() throws {
            let frameCount = pendingOutputSamples.count / 2
            guard frameCount > 0 else { return }
            guard let buffer = AVAudioPCMBuffer(
                    pcmFormat: outputFormat,
                    frameCapacity: AVAudioFrameCount(frameCount)
                  ),
                  let channels = buffer.floatChannelData else {
                throw CaptureError.captureFailed("The ClearScene PCM output buffer could not be created.")
            }
            buffer.frameLength = AVAudioFrameCount(frameCount)
            var split = DSPSplitComplex(realp: channels[0], imagp: channels[1])
            pendingOutputSamples.withUnsafeBytes { bytes in
                vDSP_ctoz(bytes.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(frameCount))
            }
            try outputFile.write(from: buffer)
            outputWriteCount += 1
            pendingOutputSamples.removeAll(keepingCapacity: true)
        }

        while true {
            try Task.checkCancellation()
            var routeBlocks: [ClearSceneAudioRouteBlock] = []
            var validFrameCount = 0
            for stream in streams {
                let block = try stream.read(frameCount: blockFrameCount)
                validFrameCount = max(validFrameCount, block.validFrameCount)
                routeBlocks.append(
                    ClearSceneAudioRouteBlock(routeID: stream.routeID, samples: block.samples)
                )
            }
            guard validFrameCount > 0 else { break }
            if validFrameCount < blockFrameCount {
                routeBlocks = routeBlocks.map {
                    ClearSceneAudioRouteBlock(
                        routeID: $0.routeID,
                        samples: Array($0.samples.prefix(validFrameCount * 2))
                    )
                }
            }
            // OMNMX1015A: NR and selective fusion are temporarily disabled.
            // let fused = engine.process(routeBlocks, controls: controls)
            let fused = ClearSceneSynchronizedMixer.process(routeBlocks)
            maximumInputRouteCount = max(maximumInputRouteCount, fused.decision.inputRouteCount)
            guard fused.samples.count == validFrameCount * 2 else {
                throw CaptureError.captureFailed("The ClearScene PCM block could not be configured.")
            }
            pendingOutputSamples.append(contentsOf: fused.samples)
            if pendingOutputSamples.count >= outputBatchFrameCount * 2 {
                try flushOutput()
            }
            processedFrames += Int64(validFrameCount)
            if let routeID = fused.decision.voiceRouteID {
                voiceSelections[routeID, default: 0] += 1
            }
            if let routeID = fused.decision.ambientRouteID {
                ambientSelections[routeID, default: 0] += 1
            }
            duplicateRouteDetections += fused.decision.duplicateRouteIDs.count
            droppedRouteIDs.formUnion(fused.decision.droppedRouteIDs)
            if let reason = fused.decision.fallbackReason {
                fallbackReasons[reason, default: 0] += 1
            }
            if fused.decision.highConfidenceNoiseAttenuation { noiseAttenuationBlocks += 1 }
            if fused.decision.usedSingleReferenceFallback { singleReferenceBlocks += 1 }
        }
        try flushOutput()
        guard processedFrames > 0 else {
            throw CaptureError.captureFailed("The ClearScene final mix has no valid PCM frames.")
        }
        return ClearSceneFinalMixReport(
            rawInputRouteCount: uniqueSources.count,
            inputRouteCount: maximumInputRouteCount,
            processedFrameCount: processedFrames,
            voiceSelections: voiceSelections,
            ambientSelections: ambientSelections,
            duplicateRouteDetections: duplicateRouteDetections,
            droppedRouteIDs: droppedRouteIDs.sorted(),
            fallbackReasons: fallbackReasons,
            noiseAttenuationBlocks: noiseAttenuationBlocks,
            singleReferenceBlocks: singleReferenceBlocks,
            outputWriteCount: outputWriteCount,
            commonOriginSeconds: commonOriginSeconds
        )
    }

    private func render(
        sourceURLs: [URL],
        outputURL: URL,
        backgroundGray: CGFloat,
        displayLines: [String],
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
                throw CaptureError.captureFailed("The audio track of \(context) could not be found.")
            }
            let sourceRange = try await sourceTrack.load(.timeRange)
            guard sourceRange.duration.isNumeric, sourceRange.duration.seconds > 0,
                  let compositionTrack = composition.addMutableTrack(
                    withMediaType: .audio,
                    preferredTrackID: kCMPersistentTrackID_Invalid
                  ) else {
                throw CaptureError.captureFailed("The audio duration of \(context) is not valid.")
            }
            try compositionTrack.insertTimeRange(sourceRange, of: sourceTrack, at: .zero)
            compositionTracks.append(compositionTrack)
            if CMTimeCompare(sourceRange.duration, duration) > 0 {
                duration = sourceRange.duration
            }
        }
        guard !compositionTracks.isEmpty, duration.isNumeric, duration.seconds > 0 else {
            throw CaptureError.captureFailed("\(context) has no valid audio input.")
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
            throw CaptureError.captureFailed("The \(context) reader could not be configured.")
        }
        reader.add(audioOutput)

        // W4 (LITE1103): use shared CameraMovieWriterFactory for validated video/audio inputs.
        let writer = try CameraMovieWriterFactory.makeWriter(
            outputURL: outputURL,
            fileType: .mov,
            metadata: metadataSnapshot?.quickTimeMetadataItems ?? []
        )
        let videoInput: AVAssetWriterInput
        do {
            videoInput = try CameraMovieWriterFactory.addValidatedInput(
                to: writer,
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
                ],
                expectsMediaDataInRealTime: false
            )
        } catch {
            throw CaptureError.captureFailed("The \(context) writer could not be configured.")
        }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 1_280,
                kCVPixelBufferHeightKey as String: 720,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:]
            ]
        )
        // AUDIT1113 (B2): the one validated audio writer path (48 kHz stereo 24-bit PCM, as before).
        guard let writerAudioSettings = AudioWriterSettingsResolver.resolve(
            source: .init(sampleRate: 48_000, channelCount: 2),
            codec: .linearPCM(bitDepth: 24), writer: writer
        )?.settings else {
            throw CaptureError.captureFailed("The \(context) audio writer settings are not supported.")
        }
        let audioInput: AVAssetWriterInput
        do {
            audioInput = try CameraMovieWriterFactory.addValidatedInput(
                to: writer,
                mediaType: .audio,
                outputSettings: writerAudioSettings,
                expectsMediaDataInRealTime: false
            )
        } catch {
            throw CaptureError.captureFailed("The \(context) writer could not be configured.")
        }
        guard writer.startWriting() else {
            throw writer.error ?? CaptureError.captureFailed("The \(context) writer could not be started.")
        }
        guard reader.startReading() else {
            writer.cancelWriting()
            throw reader.error ?? CaptureError.captureFailed("The \(context) reader could not be started.")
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

        let frame = try makeSolidFrame(gray: backgroundGray, displayLines: displayLines, context: context)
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
                context: "\(context) audio"
            )
            guard audioInput.append(sampleBuffer) else {
                throw writer.error ?? CaptureError.captureFailed("Audio could not be written to \(context).")
            }
        }
        guard reader.status == .completed else {
            throw reader.error ?? CaptureError.captureFailed("Reading \(context) did not complete.")
        }
        audioInput.markAsFinished()
        writer.endSession(atSourceTime: duration)
        try Task.checkCancellation()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw writer.error ?? CaptureError.captureFailed("\(context) did not complete.")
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
            context: "Video"
        )
        guard adaptor.append(buffer, withPresentationTime: time) else {
            throw CaptureError.captureFailed("The solid-color frame of \(context) could not be written.")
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
                    ?? CaptureError.captureFailed("The \(context) input was interrupted.")
            }
            guard clock.now < deadline else {
                throw CaptureError.captureFailed(
                    "Waiting for the \(context) input exceeded 5 seconds."
                )
            }
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    private struct AudioCompanionTextLayoutLine {
        let line: CTLine
        let ascent: CGFloat
        let descent: CGFloat
        let leading: CGFloat
        let lineSpacing: CGFloat
        let blockSpacingAfter: CGFloat
    }

    private func makeAudioCompanionTextLayout(
        displayLines: [String],
        sourceFontSize: CGFloat,
        descriptiveFontSize: CGFloat,
        foregroundColor: CGColor,
        maxWidth: CGFloat
    ) -> (lines: [AudioCompanionTextLayoutLine], height: CGFloat) {
        let blocks: [(text: String, fontSize: CGFloat)] = displayLines.prefix(3).enumerated().compactMap { index, text in
            guard !text.isEmpty else { return nil }
            return (text: text, fontSize: index == 2 ? descriptiveFontSize : sourceFontSize)
        }
        var layoutLines: [AudioCompanionTextLayoutLine] = []
        layoutLines.reserveCapacity(blocks.count)

        for (blockIndex, block) in blocks.enumerated() {
            let font = CTFontCreateUIFontForLanguage(.system, block.fontSize, nil)
                ?? CTFontCreateWithName("Helvetica" as CFString, block.fontSize, nil)
            let attributedText = NSAttributedString(
                string: block.text,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): foregroundColor
                ]
            )
            let typesetter = CTTypesetterCreateWithAttributedString(attributedText)
            let stringLength = attributedText.length
            var start = 0
            var wrappedLines: [CTLine] = []

            while start < stringLength {
                let suggestedLength = CTTypesetterSuggestLineBreak(
                    typesetter,
                    start,
                    Double(maxWidth)
                )
                let lineLength = min(
                    max(1, Int(suggestedLength)),
                    stringLength - start
                )
                wrappedLines.append(CTTypesetterCreateLine(
                    typesetter,
                    CFRange(location: start, length: lineLength)
                ))
                start += lineLength
            }

            let lineSpacing = ceil(block.fontSize * 0.2)
            let blockSpacingAfter: CGFloat = blockIndex == blocks.count - 1 ? 0 : 14
            for (lineIndex, line) in wrappedLines.enumerated() {
                var ascent: CGFloat = 0
                var descent: CGFloat = 0
                var leading: CGFloat = 0
                CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
                layoutLines.append(
                    AudioCompanionTextLayoutLine(
                        line: line,
                        ascent: ascent,
                        descent: descent,
                        leading: leading,
                        lineSpacing: lineSpacing,
                        blockSpacingAfter: lineIndex == wrappedLines.count - 1
                            ? blockSpacingAfter
                            : 0
                    )
                )
            }
        }

        let height = layoutLines.reduce(CGFloat.zero) { height, line in
            height
                + line.ascent
                + line.descent
                + max(line.leading, 0)
                + line.lineSpacing
                + line.blockSpacingAfter
        }
        return (layoutLines, height)
    }

    private func makeSolidFrame(gray: CGFloat, displayLines: [String], context: String) throws -> CVPixelBuffer {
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
            throw CaptureError.captureFailed("The \(context) frame buffer could not be created.")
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
            throw CaptureError.captureFailed("The \(context) frame could not be created.")
        }
        context.setFillColor(CGColor(gray: min(max(gray, 0), 1), alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1_280, height: 720))
        let foregroundColor = CGColor(gray: gray < 0.5 ? 1 : 0, alpha: 1)
        let textBounds = CGRect(x: 80, y: 80, width: 1_120, height: 560)
        var sourceFontSize: CGFloat = 34
        var descriptiveFontSize: CGFloat = 30
        let minimumSourceFontSize: CGFloat = 18
        let minimumDescriptiveFontSize: CGFloat = 17
        var layout = makeAudioCompanionTextLayout(
            displayLines: displayLines,
            sourceFontSize: sourceFontSize,
            descriptiveFontSize: descriptiveFontSize,
            foregroundColor: foregroundColor,
            maxWidth: textBounds.width
        )
        while layout.height > textBounds.height
                && (sourceFontSize > minimumSourceFontSize
                    || descriptiveFontSize > minimumDescriptiveFontSize) {
            sourceFontSize = max(minimumSourceFontSize, sourceFontSize - 1)
            descriptiveFontSize = max(minimumDescriptiveFontSize, descriptiveFontSize - 1)
            layout = makeAudioCompanionTextLayout(
                displayLines: displayLines,
                sourceFontSize: sourceFontSize,
                descriptiveFontSize: descriptiveFontSize,
                foregroundColor: foregroundColor,
                maxWidth: textBounds.width
            )
        }

        var top = textBounds.midY + layout.height / 2
        for line in layout.lines {
            let width = CGFloat(CTLineGetTypographicBounds(line.line, nil, nil, nil))
            let baseline = top - line.ascent
            context.textPosition = CGPoint(
                x: textBounds.midX - width / 2,
                y: baseline
            )
            CTLineDraw(line.line, context)
            top = baseline
                - line.descent
                - max(line.leading, 0)
                - line.lineSpacing
                - line.blockSpacingAfter
        }
        return pixelBuffer
    }
}
