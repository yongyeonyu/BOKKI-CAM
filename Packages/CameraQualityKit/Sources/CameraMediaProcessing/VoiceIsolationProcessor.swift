@preconcurrency import AVFoundation
import AudioToolbox
import Foundation

/// REVTOP1027 (decided 2026-10-27: "Apple voice isolation, after capture, automatic with the
/// enhanced microphone, original kept"): runs a finished take's audio through Apple's on-device
/// voice isolation unit (`AUSoundIsolation`, high-quality voice model) and returns a movie whose
/// video packets are copied unchanged and whose audio is the isolated voice.
///
/// It is an offline pass on the background processing queue, so capture speed is unchanged.
/// The audio is decoded at 48 kHz float, streamed through an `AVAudioEngine` in offline manual
/// rendering, and re-encoded as AAC. The unit's processing latency is trimmed from the start so
/// the voice stays in sync with the picture.
public enum VoiceIsolationProcessor {
    public struct Failure: LocalizedError, Sendable {
        public let message: String
        public var errorDescription: String? { message }
        public init(_ message: String) { self.message = message }
    }

    static let sampleRate = 48_000.0
    static let renderFrames: AVAudioFrameCount = 4_096

    static var componentDescription: AudioComponentDescription {
        AudioComponentDescription(
            componentType: kAudioUnitType_Effect,
            componentSubType: kAudioUnitSubType_AUSoundIsolation,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
    }

    /// Whether this OS ships the voice isolation unit at all.
    public static var isAvailable: Bool {
        var description = componentDescription
        return AudioComponentFindNext(nil, &description) != nil
    }

    /// Writes the isolated audio of `movieURL` to `audioURL` (AAC, `.m4a`).
    /// Returns the presentation time of the source audio track's first sample, which is where
    /// the isolated audio starts on the movie timeline.
    public static func isolateVoice(from movieURL: URL, to audioURL: URL) async throws -> Double {
        guard isAvailable else { throw Failure("Voice isolation is not available on this device") }
        let asset = AVURLAsset(url: movieURL)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw Failure("The recording has no audio track")
        }
        let timeRange = try await track.load(.timeRange)
        let descriptions = try await track.load(.formatDescriptions)
        let sourceChannels = descriptions.first
            .flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mChannelsPerFrame }
            .map(Int.init) ?? 1
        let channels = AVAudioChannelCount(min(max(sourceChannels, 1), 2))
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channels) else {
            throw Failure("Unsupported audio format")
        }

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: Int(channels),
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: true,
            AVLinearPCMIsBigEndianKey: false
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw Failure("The audio track cannot be decoded") }
        reader.add(output)

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let isolation = AVAudioUnitEffect(audioComponentDescription: componentDescription)
        engine.attach(player)
        engine.attach(isolation)
        engine.connect(player, to: isolation, format: format)
        engine.connect(isolation, to: engine.mainMixerNode, format: format)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: renderFrames)
        let unit = isolation.audioUnit
        AudioUnitSetParameter(unit, AudioUnitParameterID(kAUSoundIsolationParam_WetDryMixPercent),
                              kAudioUnitScope_Global, 0, 100, 0)
        AudioUnitSetParameter(unit, AudioUnitParameterID(kAUSoundIsolationParam_SoundToIsolate),
                              kAudioUnitScope_Global, 0,
                              AudioUnitParameterValue(kAUSoundIsolationSoundType_HighQualityVoice), 0)
        try engine.start()
        defer { engine.stop() }
        player.play()

        try? FileManager.default.removeItem(at: audioURL)
        let file = try AVAudioFile(forWriting: audioURL, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: Int(channels),
            AVEncoderBitRateKey: channels == 1 ? 128_000 : 192_000
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let rendered = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: renderFrames) else {
            throw Failure("Could not allocate the render buffer")
        }

        let latencyFrames = AVAudioFramePosition((isolation.auAudioUnit.latency * sampleRate).rounded())
        var framesToSkip = latencyFrames
        var inputFrames: AVAudioFramePosition = 0
        var writtenFrames: AVAudioFramePosition = 0

        func render(_ frames: AVAudioFramePosition) throws {
            var remaining = frames
            while remaining > 0 {
                let chunk = AVAudioFrameCount(min(remaining, AVAudioFramePosition(renderFrames)))
                let status = try engine.renderOffline(chunk, to: rendered)
                guard status == .success else { throw Failure("Voice isolation rendering stopped (\(status.rawValue))") }
                remaining -= AVAudioFramePosition(rendered.frameLength)
                try write(rendered)
            }
        }
        func write(_ buffer: AVAudioPCMBuffer) throws {
            var offset = AVAudioFrameCount(0)
            if framesToSkip > 0 {
                let skipped = AVAudioFrameCount(min(framesToSkip, AVAudioFramePosition(buffer.frameLength)))
                framesToSkip -= AVAudioFramePosition(skipped)
                offset = skipped
            }
            let count = buffer.frameLength - offset
            guard count > 0 else { return }
            if offset == 0 {
                try file.write(from: buffer)
            } else {
                guard let tail = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: count),
                      let source = buffer.floatChannelData, let destination = tail.floatChannelData else { return }
                for channel in 0..<Int(buffer.format.channelCount) {
                    destination[channel].update(from: source[channel] + Int(offset), count: Int(count))
                }
                tail.frameLength = count
                try file.write(from: tail)
            }
            writtenFrames += AVAudioFramePosition(count)
        }

        guard reader.startReading() else {
            throw reader.error ?? Failure("The audio track could not be read")
        }
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let buffer = pcmBuffer(from: sample, format: format) else { continue }
            schedule(buffer, on: player)
            inputFrames += AVAudioFramePosition(buffer.frameLength)
            try render(AVAudioFramePosition(buffer.frameLength))
        }
        if reader.status == .failed {
            throw reader.error ?? Failure("The audio track could not be read")
        }
        // Flush the unit's latency so the last of the voice is not cut off.
        if latencyFrames > 0, let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(latencyFrames)) {
            silence.frameLength = AVAudioFrameCount(latencyFrames)
            schedule(silence, on: player)
            try render(latencyFrames)
        }
        guard inputFrames > 0, writtenFrames > 0 else { throw Failure("The audio track was empty") }
        return timeRange.start.isNumeric ? max(0, timeRange.start.seconds) : 0
    }

    /// Returns a movie with `movieURL`'s video and the isolated voice in `outputURL`.
    /// `originalAudioURL`, when given, receives the untouched source audio (`.m4a`).
    public static func process(
        movieURL: URL,
        outputURL: URL,
        workingDirectory: URL,
        originalAudioURL: URL?
    ) async throws -> URL {
        try FileManager.default.createDirectory(at: workingDirectory, withIntermediateDirectories: true)
        let isolatedAudio = workingDirectory.appendingPathComponent("isolated-voice.m4a")
        let audioStart = try await isolateVoice(from: movieURL, to: isolatedAudio)
        if let originalAudioURL {
            try await exportOriginalAudio(from: movieURL, to: originalAudioURL)
        }
        try? FileManager.default.removeItem(at: outputURL)
        return try await VideoAudioPassthroughMuxer.replaceAudio(
            videoURL: movieURL,
            audioURL: isolatedAudio,
            destination: outputURL,
            audioOffsetSeconds: audioStart
        )
    }

    /// REALTIME1116: the Voice Clear copy from audio isolated while the take recorded (`LiveVoiceIsolationWriter`).
    /// `liveAudioOffsetSeconds` is where the live audio's first sample falls on the movie timeline; a negative value
    /// (the microphone started before the first frame) trims that much from the live audio's head.
    public static func processWithLiveVoice(
        movieURL: URL,
        liveAudioURL: URL,
        liveAudioOffsetSeconds: Double,
        outputURL: URL,
        originalAudioURL: URL?
    ) async throws -> URL {
        guard liveAudioOffsetSeconds.isFinite, abs(liveAudioOffsetSeconds) < 5 else {
            throw Failure("The live Voice Clear audio is not aligned with the video")
        }
        if let originalAudioURL {
            try await exportOriginalAudio(from: movieURL, to: originalAudioURL)
        }
        try? FileManager.default.removeItem(at: outputURL)
        return try await VideoAudioPassthroughMuxer.replaceAudio(
            videoURL: movieURL,
            audioURL: liveAudioURL,
            destination: outputURL,
            audioStartSeconds: max(0, -liveAudioOffsetSeconds),
            audioOffsetSeconds: max(0, liveAudioOffsetSeconds)
        )
    }

    /// Keeps the untouched source audio next to the processed take ("original preserved").
    static func exportOriginalAudio(from movieURL: URL, to audioURL: URL) async throws {
        try FileManager.default.createDirectory(
            at: audioURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: audioURL)
        guard let exporter = AVAssetExportSession(
            asset: AVURLAsset(url: movieURL), presetName: AVAssetExportPresetAppleM4A
        ) else { throw Failure("The original audio exporter could not be created") }
        try await exporter.export(to: audioURL, as: .m4a)
    }

    /// In offline manual rendering a scheduled buffer is consumed only when this code renders
    /// it, so the async `scheduleBuffer` would never return here. Schedule without waiting.
    static func schedule(_ buffer: AVAudioPCMBuffer, on player: AVAudioPlayerNode) {
        player.scheduleBuffer(buffer, completionHandler: nil)
    }

    static func pcmBuffer(from sample: CMSampleBuffer, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sample))
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sample, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList)
        return status == noErr ? buffer : nil
    }
}
