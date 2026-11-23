@preconcurrency import AVFoundation
import Foundation
import NaturalLanguage
import Observation
import Speech

// VOICEFOLLOW1116: on-device speech recognition in the iPhone's language that tells the prompter
// what was just said. Audio comes from the capture graph (CreatorSpeechAudioTap); nothing leaves
// the device except Apple's one-time speech model download for that language.
@MainActor @Observable
final class CreatorVoiceFollower {
    enum State: Equatable {
        case idle
        case preparing
        case listening
        /// The iPhone's language has no on-device speech model, or the model could not be installed.
        case unavailable
    }

    private(set) var state: State = .idle
    private(set) var localeIdentifier: String?
    @ObservationIgnored var onTranscript: ((String, Bool) -> Void)?

    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    @ObservationIgnored private var analyzer: SpeechAnalyzer?
    @ObservationIgnored private var generation = 0
    /// True only when the iPhone's language has no on-device model; a failed take tries again next time.
    @ObservationIgnored private var unsupported = false

    /// Installs the speech model for the iPhone's language ahead of the first take. Quiet no-op when
    /// the language is unsupported or the model is already there.
    static func prepareModel(script: String = "") async {
        guard let recognizer = await Recognizer.make(for: recognitionLocale(forScript: script)) else { return }
        do {
            guard let request = try await AssetInventory.assetInstallationRequest(supporting: [recognizer.module]) else { return }
            CameraDiagnostics.shared.record("creator_voice_model_prefetch", fields: [
                "locale": recognizer.locale.identifier, "model": recognizer.kind
            ])
            try await request.downloadAndInstall()
        } catch {
            CameraDiagnostics.shared.record("creator_voice_model_prefetch_failed", fields: [
                "locale": recognizer.locale.identifier, "model": recognizer.kind, "error": String(describing: error)
            ])
        }
    }

    /// SpeechTranscriber for the iPhone's language; nil where the chip or language has no model.
    private struct Recognizer {
        let module: any SpeechModule
        let locale: Locale
        let kind: String
        let results: @Sendable () -> AsyncThrowingStream<(String, Bool), Error>

        static func make(for requested: Locale) async -> Recognizer? {
            if let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requested) {
                let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                                    reportingOptions: [.volatileResults, .fastResults],
                                                    attributeOptions: [])
                return Recognizer(module: transcriber, locale: locale, kind: "speech") {
                    stream { continuation in
                        for try await result in transcriber.results {
                            continuation.yield((String(result.text.characters), result.isFinal))
                        }
                    }
                }
            }
            // VOICEFOLLOW1116: DictationTranscriber was tried for chips without SpeechTranscriber (iPhone 11 Pro).
            // During a recording it recognized the first phrase and then stalled, which leaves the
            // script frozen; those iPhones keep the timed speed instead.
            return nil
        }

        private static func stream(
            _ body: @escaping @Sendable (AsyncThrowingStream<(String, Bool), Error>.Continuation) async throws -> Void
        ) -> AsyncThrowingStream<(String, Bool), Error> {
            AsyncThrowingStream { continuation in
                let task = Task {
                    do { try await body(continuation); continuation.finish() } catch { continuation.finish(throwing: error) }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }
    }

    func start(script: String = "") {
        guard runTask == nil else { return }
        generation += 1
        let current = generation
        state = .preparing
        runTask = Task { [weak self] in
            await self?.run(generation: current, script: script)
        }
    }

    func stop() {
        generation += 1
        runTask?.cancel()
        runTask = nil
        CreatorSpeechAudioTap.shared.setSink(nil)
        continuation?.finish()
        continuation = nil
        if let analyzer {
            Task { await analyzer.cancelAndFinishNow() }
        }
        analyzer = nil
        if !unsupported { state = .idle }
    }

    private func run(generation current: Int, script: String) async {
        let started = ProcessInfo.processInfo.systemUptime
        guard let recognizer = await Recognizer.make(for: Self.recognitionLocale(forScript: script)) else {
            finish(.unavailable, generation: current, reason: "locale_unsupported", started: started)
            return
        }
        let locale = recognizer.locale
        let transcriber = recognizer.module
        localeIdentifier = locale.identifier
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                // The model is not on the phone yet: this take keeps the timed speed while it downloads,
                // so the script never waits on the network. The next take listens.
                CameraDiagnostics.shared.record("creator_voice_model_download", fields: ["locale": locale.identifier])
                Task.detached(priority: .utility) { try? await request.downloadAndInstall() }
                finish(.unavailable, generation: current, reason: "model_downloading", started: started)
                return
            }
            guard generation == current, !Task.isCancelled else { return }
            guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
                finish(.unavailable, generation: current, reason: "no_audio_format", started: started)
                return
            }
            let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(128))
            let converter = CreatorSpeechAudioConverter(target: format)
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            try await analyzer.prepareToAnalyze(in: format)
            guard generation == current, !Task.isCancelled else {
                await analyzer.cancelAndFinishNow()
                return
            }
            self.analyzer = analyzer
            self.continuation = continuation
            if let testFile = Self.testAudioFile() {
                Self.feed(file: testFile, target: format, into: continuation)
            } else {
                CreatorSpeechAudioTap.shared.setSink { sampleBuffer in
                    if let buffer = converter.convert(sampleBuffer) {
                        continuation.yield(AnalyzerInput(buffer: buffer))
                    }
                }
            }
            try await analyzer.start(inputSequence: stream)
            guard generation == current, !Task.isCancelled else { return }
            state = .listening
            CameraDiagnostics.shared.record("creator_voice_listening", fields: [
                "locale": locale.identifier,
                "model": recognizer.kind,
                "sample_rate": String(format.sampleRate),
                "prepare_ms": String(Int((ProcessInfo.processInfo.systemUptime - started) * 1000))
            ])
            var results = 0
            for try await (text, isFinal) in recognizer.results() {
                guard generation == current else { break }
                results += 1
                if isFinal {
                    var fields = ["characters": String(text.count)]
                    #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
                    fields["text"] = String(text.prefix(80))
                    #endif
                    CameraDiagnostics.shared.record("creator_voice_final", fields: fields)
                }
                onTranscript?(text, isFinal)
            }
            CameraDiagnostics.shared.record("creator_voice_stopped",
                                            fields: converter.stats().merging(["results": String(results)]) { _, new in new })
        } catch {
            guard generation == current else { return }
            finish(.unavailable, generation: current, reason: String(describing: error), started: started)
        }
    }

    /// VOICELANG1123 (user): the recogniser has to hear the language the script is written in. It used the
    /// iPhone's language, so a Korean script read on an English iPhone was heard as English words
    /// ("It's had a name, but it's touch given...", 0 matches) and the reader never moved. The script's
    /// dominant language wins when it is clear; otherwise the iPhone's language is kept.
    static func recognitionLocale(forScript script: String) -> Locale {
        let device = deviceLocale
        let sample = String(script.prefix(2_000))
        guard sample.count >= 8 else { return device }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        guard let language = recognizer.dominantLanguage,
              (recognizer.languageHypotheses(withMaximum: 1)[language] ?? 0) >= 0.6 else { return device }
        if device.language.languageCode?.identifier == language.rawValue.split(separator: "-").first.map(String.init) {
            return device
        }
        return Locale(identifier: language.rawValue)
    }

    /// The iPhone's language; Debug acceptance can stand in another with `-ShotGuideUITestVoiceFollowLocale`.
    private static var deviceLocale: Locale {
        LaunchArguments.value(after: .uiTestVoiceFollowLocale).map(Locale.init(identifier:)) ?? .current
    }

    /// Debug acceptance only: `-ShotGuideUITestVoiceFollowFile voice.wav` (in Documents) replaces the
    /// microphone with a known recording so alignment can be checked on a device without a speaker.
    private static func testAudioFile() -> URL? {
        guard let name = LaunchArguments.value(after: .uiTestVoiceFollowFile) else { return nil }
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(name)
    }

    private static func feed(file url: URL, target: AVAudioFormat,
                             into continuation: AsyncStream<AnalyzerInput>.Continuation) {
        Task.detached(priority: .userInitiated) {
            guard let file = try? AVAudioFile(forReading: url),
                  let converter = AVAudioConverter(from: file.processingFormat, to: target) else {
                CameraDiagnostics.shared.record("creator_voice_test_file_failed", fields: ["file": url.lastPathComponent])
                return
            }
            let chunk = AVAudioFrameCount(file.processingFormat.sampleRate / 10)
            var fed = 0
            while !Task.isCancelled {
                guard let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunk),
                      (try? file.read(into: input, frameCount: chunk)) != nil, input.frameLength > 0 else { break }
                let capacity = AVAudioFrameCount(Double(input.frameLength) * target.sampleRate / input.format.sampleRate) + 16
                guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { break }
                var supplied = false
                _ = converter.convert(to: output, error: nil) { _, status in
                    if supplied { status.pointee = .noDataNow; return nil }
                    supplied = true
                    status.pointee = .haveData
                    return input
                }
                if output.frameLength > 0 { continuation.yield(AnalyzerInput(buffer: output)); fed += 1 }
                try? await Task.sleep(for: .milliseconds(100))  // real time, like a microphone
            }
            CameraDiagnostics.shared.record("creator_voice_test_file_fed", fields: ["buffers": String(fed)])
        }
    }

    private func finish(_ state: State, generation current: Int, reason: String, started: TimeInterval) {
        guard generation == current else { return }
        CreatorSpeechAudioTap.shared.setSink(nil)
        continuation?.finish()
        continuation = nil
        analyzer = nil
        runTask = nil
        unsupported = reason == "locale_unsupported"
        self.state = state
        CameraDiagnostics.shared.record("creator_voice_unavailable", fields: [
            "reason": reason,
            "device_locale": Locale.current.identifier,
            "elapsed_ms": String(Int((ProcessInfo.processInfo.systemUptime - started) * 1000))
        ])
    }
}
