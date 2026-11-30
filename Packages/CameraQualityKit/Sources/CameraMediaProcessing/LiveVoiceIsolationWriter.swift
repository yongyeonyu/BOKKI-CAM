@preconcurrency import AVFoundation
import AudioToolbox
import Foundation

/// REALTIME1116 (user: "실시간으로 구현", measured before any device gets it): Voice Clear while the take records.
/// The microphone's samples go through the same `AUSoundIsolation` voice model the after-Stop pass uses
/// (`VoiceIsolationProcessor`), one buffer at a time on a queue of their own, into a second audio file. After Stop the
/// Voice Clear copy is only a packet copy of the video with this audio, instead of decoding and isolating the whole take.
///
/// The capture callback only copies the samples out (it never waits on the voice model). A buffer the queue cannot take
/// in time is written as silence of the same length, so the voice never drifts from the picture; such buffers are counted.
public final class LiveVoiceIsolationWriter: @unchecked Sendable {
    public struct Result: Sendable {
        public let url: URL
        /// The first sample's time, as `hostSeconds` gave it.
        public let firstSampleSeconds: Double
        public let audioSeconds: Double
        /// Time spent in the voice model and the encoder; below `audioSeconds` means it kept up.
        public let processingSeconds: Double
        public let silencedBuffers: Int
        public let maximumBacklog: Int
    }

    public static var isAvailable: Bool { VoiceIsolationProcessor.isAvailable }

    private static let sampleRate = VoiceIsolationProcessor.sampleRate
    private static let renderFrames = VoiceIsolationProcessor.renderFrames

    private let outputURL: URL
    private let hostSeconds: @Sendable (CMTime) -> Double
    private let maximumBacklog: Int
    private let queue = DispatchQueue(label: "com.taption.shotguide.voice.live", qos: .userInitiated)
    private let lock = NSLock()
    // Under `lock`.
    private var backlog = 0
    private var peakBacklog = 0
    private var silenced = 0
    private var accepting = true
    private var firstSeconds: Double?
    private var nextExpectedSeconds: Double?
    private var paused = false
    private var resuming = false
    // Only on `queue`.
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var file: AVAudioFile?
    private var rendered: AVAudioPCMBuffer?
    private var format: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var converterSource: AVAudioFormat?
    private var framesToSkip: AVAudioFramePosition = 0
    private var latencyFrames: AVAudioFramePosition = 0
    private var inputFrames: AVAudioFramePosition = 0
    private var writtenFrames: AVAudioFramePosition = 0
    private var processing: Double = 0
    private var failure: Error?

    public init(outputURL: URL, maximumBacklog: Int = 48, hostSeconds: @escaping @Sendable (CMTime) -> Double) {
        self.outputURL = outputURL
        self.maximumBacklog = maximumBacklog
        self.hostSeconds = hostSeconds
    }

    /// SPEED11130 QK-01: the movie leaves a paused span out, so samples that arrive while paused are dropped and
    /// the gap across the pause is not filled with silence. Without this the voice ran ahead of the picture by the
    /// paused time after every resume.
    public func setPaused(_ value: Bool) {
        lock.withLock {
            if paused && !value { resuming = true }
            paused = value
        }
    }

    /// Called on the capture audio queue. Returns at once.
    public func append(_ sample: CMSampleBuffer) {
        let frames = CMSampleBufferGetNumSamples(sample)
        guard frames > 0, let description = CMSampleBufferGetFormatDescription(sample) else { return }
        let source = AVAudioFormat(cmAudioFormatDescription: description)
        let seconds = hostSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
        guard seconds.isFinite, source.sampleRate > 0 else { return }
        // A gap in the capture (an interruption) is filled with silence so later samples keep their place.
        var gapFrames: AVAudioFramePosition = 0
        var droppedWhilePaused = false
        let admitted: Bool = lock.withLock {
            guard accepting else { return false }
            if paused { droppedWhilePaused = true; return false }
            if resuming { resuming = false; nextExpectedSeconds = nil }
            if firstSeconds == nil { firstSeconds = seconds }
            if let expected = nextExpectedSeconds, seconds - expected > 0.05 {
                gapFrames = AVAudioFramePosition(((seconds - expected) * Self.sampleRate).rounded())
            }
            nextExpectedSeconds = seconds + Double(frames) / source.sampleRate
            if backlog >= maximumBacklog { silenced += 1; return false }
            backlog += 1
            peakBacklog = max(peakBacklog, backlog)
            return true
        }
        guard !droppedWhilePaused, lock.withLock({ accepting }) else { return }
        let outputFrames = AVAudioFramePosition((Double(frames) * Self.sampleRate / source.sampleRate).rounded())
        guard admitted, let copy = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(frames)) else {
            // REVIEW1130 QK-06: an admitted buffer that could not be copied frees its backlog slot, or 48 such
            // failures would silence the rest of the take.
            if admitted { lock.withLock { backlog -= 1; silenced += 1 } }
            queue.async { [self] in silence(gapFrames + outputFrames) }
            return
        }
        copy.frameLength = AVAudioFrameCount(frames)
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(frames),
                                                           into: copy.mutableAudioBufferList) == noErr else {
            lock.withLock { backlog -= 1; silenced += 1 }
            queue.async { [self] in silence(gapFrames + outputFrames) }
            return
        }
        let box = UncheckedPCM(copy)
        queue.async { [self] in
            if gapFrames > 0 { silence(gapFrames) }
            process(box.buffer)
            lock.withLock { backlog -= 1 }
        }
    }

    /// Flushes the voice model and closes the file.
    public func finish() async throws -> Result {
        lock.withLock { accepting = false }
        return try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                do {
                    if failure == nil, latencyFrames > 0 { silenceIntoModel(latencyFrames) }
                    if let failure { throw failure }
                    guard inputFrames > 0, writtenFrames > 0, let first = lock.withLock({ firstSeconds }) else {
                        throw VoiceIsolationProcessor.Failure("No live audio reached Voice Clear")
                    }
                    engine?.stop()
                    file = nil   // closes the AAC file
                    let counts = lock.withLock { (silenced, peakBacklog) }
                    continuation.resume(returning: Result(
                        url: outputURL, firstSampleSeconds: first, audioSeconds: Double(inputFrames) / Self.sampleRate,
                        processingSeconds: processing, silencedBuffers: counts.0, maximumBacklog: counts.1))
                } catch {
                    engine?.stop()
                    file = nil
                    // REVIEW1130 QK-04: nobody can use a half-written voice file; do not leave it in temp.
                    try? FileManager.default.removeItem(at: outputURL)
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public func cancel() {
        lock.withLock { accepting = false }
        queue.async { [self] in
            engine?.stop(); file = nil
            try? FileManager.default.removeItem(at: outputURL)
        }
    }

    // MARK: - Queue

    private func process(_ input: AVAudioPCMBuffer) {
        guard failure == nil else { return }
        let started = CFAbsoluteTimeGetCurrent()
        defer { processing += CFAbsoluteTimeGetCurrent() - started }
        do {
            if engine == nil { try start(channels: min(max(input.format.channelCount, 1), 2)) }
            guard let format, let converted = try convert(input, to: format) else { return }
            VoiceIsolationProcessor.schedule(converted, on: player!)
            inputFrames += AVAudioFramePosition(converted.frameLength)
            try render(AVAudioFramePosition(converted.frameLength))
        } catch {
            failure = error
        }
    }

    /// Silence for samples that were never copied: it goes through the model too, so the latency trim stays right.
    private func silence(_ frames: AVAudioFramePosition) {
        guard frames > 0, failure == nil, engine != nil else { return }
        let started = CFAbsoluteTimeGetCurrent()
        defer { processing += CFAbsoluteTimeGetCurrent() - started }
        inputFrames += frames
        silenceIntoModel(frames)
    }

    private func silenceIntoModel(_ frames: AVAudioFramePosition) {
        guard let format, let player else { return }
        var remaining = frames
        while remaining > 0, failure == nil {
            let chunk = AVAudioFrameCount(min(remaining, AVAudioFramePosition(Self.renderFrames)))
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return }
            buffer.frameLength = chunk
            VoiceIsolationProcessor.schedule(buffer, on: player)
            do { try render(AVAudioFramePosition(chunk)) } catch { failure = error }
            remaining -= AVAudioFramePosition(chunk)
        }
    }

    private func start(channels: AVAudioChannelCount) throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Self.sampleRate, channels: channels) else {
            throw VoiceIsolationProcessor.Failure("Unsupported audio format")
        }
        let engine = AVAudioEngine(), player = AVAudioPlayerNode()
        let isolation = AVAudioUnitEffect(audioComponentDescription: VoiceIsolationProcessor.componentDescription)
        engine.attach(player); engine.attach(isolation)
        engine.connect(player, to: isolation, format: format)
        engine.connect(isolation, to: engine.mainMixerNode, format: format)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: Self.renderFrames)
        AudioUnitSetParameter(isolation.audioUnit, AudioUnitParameterID(kAUSoundIsolationParam_WetDryMixPercent),
                              kAudioUnitScope_Global, 0, 100, 0)
        AudioUnitSetParameter(isolation.audioUnit, AudioUnitParameterID(kAUSoundIsolationParam_SoundToIsolate),
                              kAudioUnitScope_Global, 0,
                              AudioUnitParameterValue(kAUSoundIsolationSoundType_HighQualityVoice), 0)
        try engine.start()
        player.play()
        try? FileManager.default.removeItem(at: outputURL)
        file = try AVAudioFile(forWriting: outputURL, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Self.sampleRate,
            AVNumberOfChannelsKey: Int(channels), AVEncoderBitRateKey: channels == 1 ? 128_000 : 192_000
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        rendered = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: Self.renderFrames)
        latencyFrames = AVAudioFramePosition((isolation.auAudioUnit.latency * Self.sampleRate).rounded())
        framesToSkip = latencyFrames
        self.engine = engine; self.player = player; self.format = format
    }

    private func convert(_ input: AVAudioPCMBuffer, to format: AVAudioFormat) throws -> AVAudioPCMBuffer? {
        if input.format == format { return input }
        if converter == nil || converterSource != input.format {
            converter = AVAudioConverter(from: input.format, to: format)
            converter?.downmix = input.format.channelCount > format.channelCount
            converterSource = input.format
        }
        guard let converter else { throw VoiceIsolationProcessor.Failure("The microphone format cannot be converted") }
        let capacity = AVAudioFrameCount((Double(input.frameLength) * format.sampleRate / input.format.sampleRate).rounded(.up)) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, state in
            if supplied { state.pointee = .noDataNow; return nil }
            supplied = true; state.pointee = .haveData; return input
        }
        if status == .error { throw error ?? VoiceIsolationProcessor.Failure("The microphone audio could not be converted") }
        return output.frameLength > 0 ? output : nil
    }

    private func render(_ frames: AVAudioFramePosition) throws {
        guard let engine, let rendered else { return }
        var remaining = frames
        while remaining > 0 {
            let chunk = AVAudioFrameCount(min(remaining, AVAudioFramePosition(Self.renderFrames)))
            let status = try engine.renderOffline(chunk, to: rendered)
            guard status == .success else {
                throw VoiceIsolationProcessor.Failure("Voice isolation rendering stopped (\(status.rawValue))")
            }
            remaining -= AVAudioFramePosition(rendered.frameLength)
            try write(rendered)
        }
    }

    private func write(_ buffer: AVAudioPCMBuffer) throws {
        guard let file else { return }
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
}

private struct UncheckedPCM: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer
    init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
}
