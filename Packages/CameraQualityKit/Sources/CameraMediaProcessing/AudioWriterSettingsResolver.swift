@preconcurrency import AVFoundation
import AudioToolbox
import CoreMedia
import Foundation

/// AUDIT1113 (B2), extends AIRCRASH1018A: the single validated path for every audio
/// `AVAssetWriterInput` in the app and packages.
///
/// `AVAssetWriterInput(mediaType: .audio, outputSettings:...)` raises an Objective-C exception, which
/// Swift cannot catch, for settings the encoder or container rejects. Measured on macOS 26 / Xcode 26 SDK:
/// - more than two channels without `AVChannelLayoutKey` raises ("Missing required key AVChannelLayoutKey")
///   although `AVAssetWriter.canApply(outputSettings:forMediaType:)` returns `true` for it, so `canApply`
///   alone is not enough;
/// - AAC above 48 kHz (64/88.2/96/192 kHz) raises; `canApply` does report this one;
/// - AAC with an MPEG layout that is not an AAC layout (`MPEG_3_0_A`, `MPEG_5_1_A`) raises;
/// - AAC above eight channels, a zero sample rate or zero channels raise.
///
/// Rules applied here:
/// 1. Settings follow the source the writer will actually receive (sample rate, channel count). The
///    channel count is never changed by the writer (3-channel AirPods input into 2-channel AAC failed
///    with -11800/-12780, HZAUD1108). A caller that trims channels itself passes `maximumChannels`.
/// 2. AAC sample rate: the source rate when AAC supports it, otherwise the nearest supported rate
///    (96/192 kHz interfaces become 48 kHz, 88.2 kHz becomes 44.1 kHz); the writer resamples.
/// 3. More than two channels: an AAC layout tag (AAC_3_0 ... AAC_7_1) for AAC, `DiscreteInOrder` for PCM.
/// 4. AAC bitrate: the requested rate scaled by channel count, clamped to the bitrates the
///    AAC encoder lists for that rate and channel count; omitted when the encoder cannot be asked.
/// 5. Every candidate passes the structural checks above and `canApply`. The first one that passes
///    is used; otherwise `nil`, and the caller records without that audio track (never crashes and
///    never loses the video).
public enum AudioWriterSettingsResolver {
    /// What the writer input will receive.
    public struct SourceFormat: Sendable, Equatable {
        public var sampleRate: Double
        public var channelCount: Int

        public init(sampleRate: Double, channelCount: Int) {
            self.sampleRate = sampleRate
            self.channelCount = channelCount
        }

        /// The format of a capture or reader sample buffer.
        public init?(formatDescription: CMFormatDescription) {
            guard CMFormatDescriptionGetMediaType(formatDescription) == kCMMediaType_Audio,
                  let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription)?.pointee
            else { return nil }
            self.init(sampleRate: asbd.mSampleRate, channelCount: Int(asbd.mChannelsPerFrame))
        }
    }

    public enum Codec: Sendable, Equatable {
        /// AAC for movie audio. `bitRatePerTwoChannels` keeps the previous 192 kb/s stereo default.
        case aac(bitRatePerTwoChannels: Int)
        /// Integer little-endian interleaved PCM (WAV/CAF stems).
        case linearPCM(bitDepth: Int)

        public static let movieAAC = Codec.aac(bitRatePerTwoChannels: 192_000)
    }

    public struct Resolution: @unchecked Sendable {
        public let settings: [String: Any]
        /// Which candidate was accepted: `derived`, `derived_no_bitrate`, `48k`, `44k`, or a caller label.
        public let choice: String
        public let outputSampleRate: Double
        public let outputChannelCount: Int
        public let bitRate: Int?
        /// Candidates refused before the accepted one, with the reason.
        public let rejected: [String]

        /// Flat fields for a diagnostics event.
        public func diagnosticFields(source: SourceFormat?) -> [String: String] {
            [
                "choice": choice,
                "source_sample_rate": source.map { String($0.sampleRate) } ?? "unknown",
                "source_channels": source.map { String($0.channelCount) } ?? "unknown",
                "sample_rate": String(outputSampleRate),
                "channels": String(outputChannelCount),
                "bit_rate": bitRate.map(String.init) ?? "encoder_default",
                "rejected": rejected.joined(separator: ";")
            ]
        }
    }

    /// AAC encoder sample rates (Apple AAC-LC). Above 48 kHz the writer raises.
    public static let aacSampleRates: [Double] = [8_000, 11_025, 12_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000]
    public static let maximumAACChannels = 8
    public static let maximumPCMChannels = 64

    /// Resolves settings against a real writer (`canApply` on the writer's file type).
    public static func resolve(
        source: SourceFormat?,
        codec: Codec = .movieAAC,
        maximumChannels: Int? = nil,
        requested: [(label: String, settings: [String: Any])] = [],
        writer: AVAssetWriter
    ) -> Resolution? {
        resolve(source: source, codec: codec, maximumChannels: maximumChannels, requested: requested) {
            writer.canApply(outputSettings: $0, forMediaType: .audio)
        }
    }

    /// Resolves settings with an injected `canApply` (tests).
    public static func resolve(
        source: SourceFormat?,
        codec: Codec = .movieAAC,
        maximumChannels: Int? = nil,
        requested: [(label: String, settings: [String: Any])] = [],
        canApply: ([String: Any]) -> Bool
    ) -> Resolution? {
        var rejected: [String] = []
        for candidate in requested + candidates(source: source, codec: codec, maximumChannels: maximumChannels) {
            if let reason = structuralRejection(candidate.settings) {
                rejected.append("\(candidate.label):\(reason)")
                continue
            }
            guard canApply(candidate.settings) else {
                rejected.append("\(candidate.label):can_apply_false")
                continue
            }
            return Resolution(
                settings: candidate.settings,
                choice: candidate.label,
                outputSampleRate: (candidate.settings[AVSampleRateKey] as? NSNumber)?.doubleValue ?? 0,
                outputChannelCount: (candidate.settings[AVNumberOfChannelsKey] as? NSNumber)?.intValue ?? 0,
                bitRate: (candidate.settings[AVEncoderBitRateKey] as? NSNumber)?.intValue,
                rejected: rejected
            )
        }
        return nil
    }

    /// Channel count the writer will be given for this source (after the caller's own trim).
    public static func outputChannelCount(source: SourceFormat?, maximumChannels: Int?) -> Int {
        let sourceChannels = source?.channelCount ?? 2
        let bounded = max(1, sourceChannels)
        guard let maximumChannels else { return bounded }
        return min(bounded, max(1, maximumChannels))
    }

    /// Nearest AAC sample rate. Families are kept (88.2 kHz -> 44.1 kHz, 96/192 kHz -> 48 kHz).
    public static func aacSampleRate(for sourceRate: Double) -> Double {
        guard sourceRate.isFinite, sourceRate > 0 else { return 48_000 }
        if aacSampleRates.contains(sourceRate) { return sourceRate }
        if sourceRate > 48_000 {
            return sourceRate.truncatingRemainder(dividingBy: 11_025) == 0 ? 44_100 : 48_000
        }
        return aacSampleRates.min(by: { abs($0 - sourceRate) < abs($1 - sourceRate) }) ?? 48_000
    }

    /// AAC layout tag for a channel count above two (the MPEG "A" variants raise for AAC).
    public static func aacChannelLayoutTag(channels: Int) -> AudioChannelLayoutTag? {
        switch channels {
        case 3: kAudioChannelLayoutTag_AAC_3_0
        case 4: kAudioChannelLayoutTag_AAC_4_0
        case 5: kAudioChannelLayoutTag_AAC_5_0
        case 6: kAudioChannelLayoutTag_AAC_5_1
        case 7: kAudioChannelLayoutTag_AAC_6_1
        case 8: kAudioChannelLayoutTag_AAC_7_1
        default: nil
        }
    }

    /// The AAC bitrate the encoder accepts closest to (and not above, when possible) `target`.
    public static func clampedAACBitRate(target: Int, sampleRate: Double, channels: Int) -> Int? {
        let available = availableAACBitRates(sampleRate: sampleRate, channels: channels)
        guard !available.isEmpty else { return nil }
        return available.last(where: { $0 <= target }) ?? available.first
    }

    /// Encoder bitrates for AAC-LC at this rate and channel count (AudioToolbox).
    public static func availableAACBitRates(sampleRate: Double, channels: Int) -> [Int] {
        guard sampleRate > 0, channels > 0 else { return [] }
        var input = AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(4 * channels), mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(4 * channels), mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 32, mReserved: 0)
        var output = AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatMPEG4AAC, mFormatFlags: 0,
            mBytesPerPacket: 0, mFramesPerPacket: 1_024, mBytesPerFrame: 0,
            mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 0, mReserved: 0)
        var converter: AudioConverterRef?
        guard AudioConverterNew(&input, &output, &converter) == noErr, let converter else { return [] }
        defer { AudioConverterDispose(converter) }
        if let tag = aacChannelLayoutTag(channels: channels) {
            var layout = AudioChannelLayout()
            layout.mChannelLayoutTag = tag
            _ = AudioConverterSetProperty(converter, kAudioConverterOutputChannelLayout,
                                          UInt32(MemoryLayout<AudioChannelLayout>.size), &layout)
        }
        var size: UInt32 = 0
        guard AudioConverterGetPropertyInfo(converter, kAudioConverterApplicableEncodeBitRates, &size, nil) == noErr,
              size > 0 else { return [] }
        var ranges = [AudioValueRange](repeating: AudioValueRange(),
                                       count: Int(size) / MemoryLayout<AudioValueRange>.size)
        guard AudioConverterGetProperty(converter, kAudioConverterApplicableEncodeBitRates, &size, &ranges) == noErr
        else { return [] }
        return Set(ranges.map { Int($0.mMaximum) }.filter { $0 > 0 }).sorted()
    }

    static func channelLayoutData(_ tag: AudioChannelLayoutTag) -> Data {
        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = tag
        return Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size)
    }

    /// Settings `AVAssetWriterInput` raises for even when `canApply` passes them.
    static func structuralRejection(_ settings: [String: Any]) -> String? {
        guard let format = (settings[AVFormatIDKey] as? NSNumber)?.uint32Value else { return "no_format" }
        let rate = (settings[AVSampleRateKey] as? NSNumber)?.doubleValue
        let channels = (settings[AVNumberOfChannelsKey] as? NSNumber)?.intValue
        if let rate, !(rate.isFinite && rate >= 8_000 && rate <= 192_000) { return "sample_rate_\(rate)" }
        if let channels, channels < 1 { return "channels_\(channels)" }
        if let channels, channels > 2, settings[AVChannelLayoutKey] == nil { return "layout_missing_\(channels)ch" }
        if format == kAudioFormatMPEG4AAC {
            if let rate, !aacSampleRates.contains(rate) { return "aac_rate_\(Int(rate))" }
            if let channels, channels > maximumAACChannels { return "aac_channels_\(channels)" }
            if let channels, channels > 2,
               let data = settings[AVChannelLayoutKey] as? Data,
               let tag = layoutTag(data), tag != aacChannelLayoutTag(channels: channels) {
                return "aac_layout_\(tag)"
            }
        }
        if format == kAudioFormatLinearPCM, let channels, channels > maximumPCMChannels {
            return "pcm_channels_\(channels)"
        }
        return nil
    }

    private static func layoutTag(_ data: Data) -> AudioChannelLayoutTag? {
        guard data.count >= MemoryLayout<AudioChannelLayoutTag>.size else { return nil }
        return data.withUnsafeBytes { $0.loadUnaligned(as: AudioChannelLayoutTag.self) }
    }

    private static func candidates(
        source: SourceFormat?,
        codec: Codec,
        maximumChannels: Int?
    ) -> [(label: String, settings: [String: Any])] {
        let channels = outputChannelCount(source: source, maximumChannels: maximumChannels)
        let sourceRate = source?.sampleRate ?? 48_000
        switch codec {
        case .aac(let perTwoChannels):
            let derivedRate = aacSampleRate(for: sourceRate)
            func aac(rate: Double, bitRate: Bool) -> [String: Any] {
                var settings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: rate,
                    AVNumberOfChannelsKey: channels
                ]
                if bitRate {
                    let target = max(perTwoChannels, perTwoChannels * channels / 2)
                    if let clamped = clampedAACBitRate(target: target, sampleRate: rate, channels: channels) {
                        settings[AVEncoderBitRateKey] = clamped
                    }
                }
                if let tag = aacChannelLayoutTag(channels: channels) {
                    settings[AVChannelLayoutKey] = channelLayoutData(tag)
                }
                return settings
            }
            var list: [(String, [String: Any])] = [
                ("derived", aac(rate: derivedRate, bitRate: true)),
                ("derived_no_bitrate", aac(rate: derivedRate, bitRate: false))
            ]
            if derivedRate != 48_000 { list.append(("48k", aac(rate: 48_000, bitRate: true))) }
            if derivedRate != 44_100 { list.append(("44k", aac(rate: 44_100, bitRate: true))) }
            return list.map { (label: $0.0, settings: $0.1) }
        case .linearPCM(let bitDepth):
            func pcm(rate: Double) -> [String: Any] {
                var settings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVSampleRateKey: rate,
                    AVNumberOfChannelsKey: channels,
                    AVLinearPCMBitDepthKey: bitDepth,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsNonInterleaved: false
                ]
                if channels > 2 {
                    settings[AVChannelLayoutKey] = channelLayoutData(
                        kAudioChannelLayoutTag_DiscreteInOrder | AudioChannelLayoutTag(channels))
                }
                return settings
            }
            let derivedRate = sourceRate.isFinite && sourceRate >= 8_000 && sourceRate <= 192_000 ? sourceRate : 48_000
            var list: [(String, [String: Any])] = [("derived", pcm(rate: derivedRate))]
            if derivedRate != 48_000 { list.append(("48k", pcm(rate: 48_000))) }
            return list.map { (label: $0.0, settings: $0.1) }
        }
    }
}
