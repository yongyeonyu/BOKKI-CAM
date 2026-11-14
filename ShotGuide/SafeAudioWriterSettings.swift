import AVFoundation
import CameraMediaProcessing

/// AIRCRASH1018A: `AVAssetWriterInput(mediaType: .audio, outputSettings:)` raises an Objective-C
/// exception (uncatchable in Swift, so it aborts the app) when the AAC settings do not suit the
/// source. Connected AirPods deliver a different microphone format (mono, other sample rate), and
/// settings that worked for the built-in microphone crashed the take.
///
/// AUDIT1113 (B2): the rules now live in `AudioWriterSettingsResolver` (CameraMediaProcessing), which
/// every app and package audio writer uses. `canApply` alone is not enough: it accepts more than two
/// channels without `AVChannelLayoutKey`, which still raises. This type only adds the app's
/// diagnostics. A `nil` result means "write this file without the audio track".
enum SafeAudioWriterSettings {
    /// Settings for a writer fed with samples of `sourceFormat` (Multi Camera PiP, screen PiP).
    static func resolve(
        sourceFormat: CMFormatDescription,
        codec: AudioWriterSettingsResolver.Codec = .movieAAC,
        writer: AVAssetWriter,
        label: String
    ) -> [String: Any]? {
        let source = AudioWriterSettingsResolver.SourceFormat(formatDescription: sourceFormat)
        let resolution = AudioWriterSettingsResolver.resolve(source: source, codec: codec, writer: writer)
        report(resolution, source: source, label: label, extra: [:])
        return resolution?.settings
    }

    /// Horizon Lock: the writer is created before the microphone format may be known, so the
    /// first queued sample is used when present and the audio session otherwise. Horizon trims the
    /// samples to the resolved channel count itself (HZAUD1108), so at most two channels are asked for.
    static func resolve(
        requested: [String: Any]?,
        sourceFormat: CMFormatDescription?,
        writer: AVAssetWriter,
        label: String
    ) -> [String: Any]? {
        let session = AVAudioSession.sharedInstance()
        let source = sourceFormat.flatMap(AudioWriterSettingsResolver.SourceFormat.init(formatDescription:))
            ?? AudioWriterSettingsResolver.SourceFormat(
                sampleRate: session.sampleRate.isFinite && session.sampleRate >= 8_000 ? session.sampleRate : 48_000,
                channelCount: max(1, session.inputNumberOfChannels))
        let maximumChannels = 2
        var requestedCandidates: [(label: String, settings: [String: Any])] = []
        // The capture output's recommended settings come first, as before, when Horizon can trim to them.
        if let requested,
           let channels = (requested[AVNumberOfChannelsKey] as? NSNumber)?.intValue,
           (1...maximumChannels).contains(channels) {
            requestedCandidates.append(("requested", requested))
        }
        let resolution = AudioWriterSettingsResolver.resolve(
            source: source, codec: .movieAAC, maximumChannels: maximumChannels,
            requested: requestedCandidates, writer: writer)
        report(resolution, source: source, label: label, extra: [
            "session_rate": String(session.sampleRate),
            "session_channels": String(session.inputNumberOfChannels),
            "input": session.currentRoute.inputs.map(\.portType.rawValue).joined(separator: ",")
        ])
        return resolution?.settings
    }

    private static func report(
        _ resolution: AudioWriterSettingsResolver.Resolution?,
        source: AudioWriterSettingsResolver.SourceFormat?,
        label: String,
        extra: [String: String]
    ) {
        guard let resolution else {
            CameraDiagnostics.shared.record("writer_audio_settings_none_valid", fields: extra.merging([
                "writer": label,
                "source_sample_rate": source.map { String($0.sampleRate) } ?? "unknown",
                "source_channels": source.map { String($0.channelCount) } ?? "unknown",
                "result": "recording_without_this_audio_track"
            ]) { current, _ in current })
            return
        }
        var fields = resolution.diagnosticFields(source: source).merging(extra) { current, _ in current }
        fields["writer"] = label
        CameraDiagnostics.shared.record("writer_audio_settings_resolved", fields: fields)
    }
}
