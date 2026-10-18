import AVFoundation

/// AIRCRASH1018A: `AVAssetWriterInput(mediaType: .audio, outputSettings:)` raises an Objective-C
/// exception (uncatchable in Swift, so it aborts the app) when the AAC settings do not suit the
/// source. Connected AirPods deliver a different microphone format (mono, other sample rate), and
/// settings that worked for the built-in microphone crashed the take. Settings are validated with
/// `canApply` first; the first candidate the writer accepts is used.
enum SafeAudioWriterSettings {
    static func resolve(
        requested: [String: Any]?,
        fallback: [String: Any],
        writer: AVAssetWriter,
        label: String
    ) -> [String: Any] {
        let session = AVAudioSession.sharedInstance()
        let rate = session.sampleRate.isFinite && session.sampleRate >= 8_000 ? session.sampleRate : 48_000
        let channels = max(1, min(2, session.inputNumberOfChannels))
        func aac(rate: Double, channels: Int) -> [String: Any] {
            [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate,
             AVNumberOfChannelsKey: channels, AVEncoderBitRateKey: 64_000 * channels]
        }
        var candidates: [(String, [String: Any])] = []
        if let requested { candidates.append(("requested", requested)) }
        candidates.append(("fallback", fallback))
        candidates.append(("session_rate_channels", aac(rate: rate, channels: channels)))
        candidates.append(("48k_mono", aac(rate: 48_000, channels: 1)))
        candidates.append(("44k_mono", aac(rate: 44_100, channels: 1)))
        for (name, settings) in candidates where writer.canApply(outputSettings: settings, forMediaType: .audio) {
            CameraDiagnostics.shared.record("writer_audio_settings_resolved", fields: [
                "writer": label, "choice": name,
                "format": String(describing: settings[AVFormatIDKey] ?? "?"),
                "sample_rate": String(describing: settings[AVSampleRateKey] ?? "?"),
                "channels": String(describing: settings[AVNumberOfChannelsKey] ?? "?"),
                "bit_rate": String(describing: settings[AVEncoderBitRateKey] ?? "?"),
                "session_rate": String(session.sampleRate),
                "session_channels": String(session.inputNumberOfChannels),
                "input": session.currentRoute.inputs.map(\.portType.rawValue).joined(separator: ",")
            ])
            return settings
        }
        CameraDiagnostics.shared.record("writer_audio_settings_none_valid", fields: ["writer": label])
        return aac(rate: 44_100, channels: 1)
    }
}
