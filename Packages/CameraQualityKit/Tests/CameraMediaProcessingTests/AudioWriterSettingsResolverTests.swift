@preconcurrency import AVFoundation
import AudioToolbox
import CoreMedia
import Foundation
import XCTest
@testable import CameraMediaProcessing

/// AUDIT1113 (B2): every resolved setting must be accepted by `canApply`, must not raise in
/// `AVAssetWriterInput.init`, and must actually write the awkward microphone formats a Bluetooth
/// headset, a USB interface or AirPods deliver.
final class AudioWriterSettingsResolverTests: XCTestCase {
    private enum SampleLayout: String, CaseIterable {
        case int16Interleaved, float32Interleaved, float32NonInterleaved, int32NonInterleaved
    }

    private let rates: [Double] = [8_000, 16_000, 24_000, 44_100, 48_000, 96_000, 192_000]
    private let channelCounts = [1, 2, 3, 4, 6]

    func testAACMovieWritesEveryAwkwardSourceFormat() throws {
        try runMatrix(codec: .movieAAC, fileType: .mov, fileExtension: "mov")
    }

    func testLinearPCMStemWritesEveryAwkwardSourceFormat() throws {
        try runMatrix(codec: .linearPCM(bitDepth: 24), fileType: .wav, fileExtension: "wav")
    }

    /// RELREVIEW1124 (V1): the resolver's fallback candidates (`48k`, `44k`) set a rate that differs from the buffers'.
    /// Measured here, on the real writer: does `append` still succeed and does the file finish?
    func testFallbackRateCandidatesAcceptBuffersAtAnotherSampleRate() throws {
        var outcomes: [String] = []
        for (codecName, fileType, ext) in [("aac", AVFileType.mov, "mov"), ("pcm", AVFileType.wav, "wav")] {
            for (sourceRate, outputRate) in [(44_100.0, 48_000.0), (48_000.0, 44_100.0)] {
                let format = try makeSourceFormat(rate: sourceRate, channels: 2, layout: .int16Interleaved)
                let writer = try makeWriter(fileType: fileType, fileExtension: ext)
                let settings: [String: Any] = codecName == "aac" ? [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: outputRate, AVNumberOfChannelsKey: 2
                ] : [
                    AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: outputRate, AVNumberOfChannelsKey: 2,
                    AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsNonInterleaved: false
                ]
                let label = "\(codecName) \(Int(sourceRate))->\(Int(outputRate))"
                guard writer.canApply(outputSettings: settings, forMediaType: .audio) else {
                    outcomes.append("\(label): canApply false"); continue
                }
                let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings, sourceFormatHint: format)
                input.expectsMediaDataInRealTime = false
                writer.add(input)
                XCTAssertTrue(writer.startWriting(), label)
                writer.startSession(atSourceTime: .zero)
                var appended = 0
                for chunk in 0..<4 {
                    let sample = try makeSample(format: format, rate: sourceRate, channels: 2, layout: .int16Interleaved,
                                                frames: Int(sourceRate / 40), start: chunk * Int(sourceRate / 40))
                    while !input.isReadyForMoreMediaData { usleep(1_000) }
                    if input.append(sample) { appended += 1 }
                }
                input.markAsFinished()
                let finished = expectation(description: label)
                writer.finishWriting { finished.fulfill() }
                wait(for: [finished], timeout: 20)
                XCTAssertEqual(appended, 4, "\(label): \(String(describing: writer.error))")
                XCTAssertEqual(writer.status, .completed, label)
                outcomes.append("\(label): appended \(appended)/4, status \(writer.status.rawValue)")
                try? FileManager.default.removeItem(at: writer.outputURL)
            }
        }
        XCTAssertEqual(outcomes.count, 4, "every case ran: \(outcomes)")
    }

    func testOldFixedSettingsAreRejectedBeforeTheWriterCanRaise() {
        // The pre-AUDIT1113 Multi Camera settings: source rate/channels, 192 kb/s, no layout.
        let threeChannel: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000.0,
            AVNumberOfChannelsKey: 3, AVEncoderBitRateKey: 192_000
        ]
        XCTAssertEqual(AudioWriterSettingsResolver.structuralRejection(threeChannel), "layout_missing_3ch")
        let interface96k: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 96_000.0,
            AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000
        ]
        XCTAssertEqual(AudioWriterSettingsResolver.structuralRejection(interface96k), "aac_rate_96000")
        // A caller-supplied candidate that fails is skipped, not used.
        let resolution = AudioWriterSettingsResolver.resolve(
            source: .init(sampleRate: 48_000, channelCount: 3),
            requested: [("old", threeChannel)], canApply: { _ in true })
        XCTAssertEqual(resolution?.choice, "derived")
        XCTAssertEqual(resolution?.rejected, ["old:layout_missing_3ch"])
    }

    func testRulesForRateChannelsAndBitrate() throws {
        XCTAssertEqual(AudioWriterSettingsResolver.aacSampleRate(for: 96_000), 48_000)
        XCTAssertEqual(AudioWriterSettingsResolver.aacSampleRate(for: 192_000), 48_000)
        XCTAssertEqual(AudioWriterSettingsResolver.aacSampleRate(for: 88_200), 44_100)
        XCTAssertEqual(AudioWriterSettingsResolver.aacSampleRate(for: 16_000), 16_000)
        XCTAssertEqual(AudioWriterSettingsResolver.aacSampleRate(for: 0), 48_000)
        XCTAssertEqual(AudioWriterSettingsResolver.aacSampleRate(for: 7_000), 8_000)

        let stereo = try XCTUnwrap(AudioWriterSettingsResolver.resolve(
            source: .init(sampleRate: 48_000, channelCount: 2), canApply: { _ in true }))
        XCTAssertEqual(stereo.bitRate, 192_000, "the existing 48 kHz stereo quality is unchanged")
        XCTAssertNil(stereo.settings[AVChannelLayoutKey])

        let narrowband = try XCTUnwrap(AudioWriterSettingsResolver.resolve(
            source: .init(sampleRate: 8_000, channelCount: 1), canApply: { _ in true }))
        let narrowbandRates = AudioWriterSettingsResolver.availableAACBitRates(sampleRate: 8_000, channels: 1)
        XCTAssertFalse(narrowbandRates.isEmpty)
        XCTAssertEqual(narrowband.bitRate, narrowbandRates.last, "192 kb/s is clamped to the 8 kHz mono maximum")
        XCTAssertLessThan(narrowband.bitRate ?? .max, 192_000)

        let sixChannel = try XCTUnwrap(AudioWriterSettingsResolver.resolve(
            source: .init(sampleRate: 48_000, channelCount: 6), canApply: { _ in true }))
        XCTAssertNotNil(sixChannel.settings[AVChannelLayoutKey])
        XCTAssertEqual(sixChannel.outputChannelCount, 6, "the writer never changes the channel count")

        let trimmed = try XCTUnwrap(AudioWriterSettingsResolver.resolve(
            source: .init(sampleRate: 48_000, channelCount: 3), maximumChannels: 2, canApply: { _ in true }))
        XCTAssertEqual(trimmed.outputChannelCount, 2)
    }

    func testUnsupportedSourcesResolveToNoAudioInsteadOfRaising() throws {
        let writer = try makeWriter(fileType: .mov, fileExtension: "mov")
        XCTAssertNil(AudioWriterSettingsResolver.resolve(
            source: .init(sampleRate: 48_000, channelCount: 9), writer: writer))
        XCTAssertNil(AudioWriterSettingsResolver.resolve(
            source: .init(sampleRate: 48_000, channelCount: 2), canApply: { _ in false }))
    }

    // MARK: - Matrix

    private func runMatrix(
        codec: AudioWriterSettingsResolver.Codec,
        fileType: AVFileType,
        fileExtension: String
    ) throws {
        for rate in rates {
            for channels in channelCounts {
                for layout in SampleLayout.allCases {
                    let label = "\(Int(rate))Hz \(channels)ch \(layout.rawValue) \(fileExtension)"
                    let format = try makeSourceFormat(rate: rate, channels: channels, layout: layout)
                    let source = try XCTUnwrap(AudioWriterSettingsResolver.SourceFormat(formatDescription: format))
                    let writer = try makeWriter(fileType: fileType, fileExtension: fileExtension)
                    let resolution = try XCTUnwrap(
                        AudioWriterSettingsResolver.resolve(source: source, codec: codec, writer: writer), label)
                    XCTAssertTrue(writer.canApply(outputSettings: resolution.settings, forMediaType: .audio), label)
                    XCTAssertEqual(resolution.outputChannelCount, channels, label)
                    // Raises (and fails the run) if the resolver let an invalid setting through.
                    let input = AVAssetWriterInput(
                        mediaType: .audio, outputSettings: resolution.settings, sourceFormatHint: format)
                    input.expectsMediaDataInRealTime = false
                    XCTAssertTrue(writer.canAdd(input), label)
                    writer.add(input)
                    XCTAssertTrue(writer.startWriting(), "\(label): \(String(describing: writer.error))")
                    writer.startSession(atSourceTime: .zero)
                    let frames = Int(rate / 10)
                    var appended = 0
                    for chunk in 0..<4 {
                        let sample = try makeSample(format: format, rate: rate, channels: channels,
                                                    layout: layout, frames: frames / 4,
                                                    start: chunk * (frames / 4))
                        while !input.isReadyForMoreMediaData { usleep(1_000) }
                        if input.append(sample) { appended += 1 }
                    }
                    XCTAssertEqual(appended, 4, "\(label): \(String(describing: writer.error))")
                    input.markAsFinished()
                    let finished = expectation(description: label)
                    writer.finishWriting { finished.fulfill() }
                    wait(for: [finished], timeout: 20)
                    XCTAssertEqual(writer.status, .completed, "\(label): \(String(describing: writer.error))")
                    try? FileManager.default.removeItem(at: writer.outputURL)
                }
            }
        }
    }

    private func makeWriter(fileType: AVFileType, fileExtension: String) throws -> AVAssetWriter {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("audio-resolver-\(UUID().uuidString).\(fileExtension)")
        return try AVAssetWriter(outputURL: url, fileType: fileType)
    }

    private func asbd(rate: Double, channels: Int, layout: SampleLayout) -> AudioStreamBasicDescription {
        let bytes: UInt32
        var flags: AudioFormatFlags
        switch layout {
        case .int16Interleaved: bytes = 2; flags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked
        case .float32Interleaved, .float32NonInterleaved:
            bytes = 4; flags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked
        case .int32NonInterleaved: bytes = 4; flags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked
        }
        let nonInterleaved = layout == .float32NonInterleaved || layout == .int32NonInterleaved
        if nonInterleaved { flags |= kAudioFormatFlagIsNonInterleaved }
        let frameBytes = nonInterleaved ? bytes : bytes * UInt32(channels)
        return AudioStreamBasicDescription(
            mSampleRate: rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: flags,
            mBytesPerPacket: frameBytes, mFramesPerPacket: 1, mBytesPerFrame: frameBytes,
            mChannelsPerFrame: UInt32(channels), mBitsPerChannel: bytes * 8, mReserved: 0)
    }

    /// Capture-like source: no channel layout, like a microphone array that reports discrete channels.
    private func makeSourceFormat(rate: Double, channels: Int, layout: SampleLayout) throws -> CMAudioFormatDescription {
        var description = asbd(rate: rate, channels: channels, layout: layout)
        var format: CMAudioFormatDescription?
        let status = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault, asbd: &description, layoutSize: 0, layout: nil,
            magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
        XCTAssertEqual(status, noErr)
        return try XCTUnwrap(format)
    }

    private func makeSample(
        format: CMAudioFormatDescription,
        rate: Double,
        channels: Int,
        layout: SampleLayout,
        frames: Int,
        start: Int
    ) throws -> CMSampleBuffer {
        let description = asbd(rate: rate, channels: channels, layout: layout)
        let nonInterleaved = description.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        let bufferCount = nonInterleaved ? channels : 1
        let bytesPerBuffer = Int(description.mBytesPerFrame) * frames
        let list = AudioBufferList.allocate(maximumBuffers: bufferCount)
        defer {
            for buffer in list { buffer.mData?.deallocate() }
            free(list.unsafeMutablePointer)
        }
        for index in 0..<bufferCount {
            let data = UnsafeMutableRawPointer.allocate(byteCount: bytesPerBuffer, alignment: 16)
            let samplesPerBuffer = nonInterleaved ? frames : frames * channels
            for sampleIndex in 0..<samplesPerBuffer {
                let frame = nonInterleaved ? sampleIndex : sampleIndex / channels
                let value = sin(2 * Double.pi * 440 * Double(start + frame) / rate) * 0.25
                switch layout {
                case .int16Interleaved:
                    data.storeBytes(of: Int16(value * Double(Int16.max)), toByteOffset: sampleIndex * 2, as: Int16.self)
                case .int32NonInterleaved:
                    data.storeBytes(of: Int32(value * Double(Int32.max)), toByteOffset: sampleIndex * 4, as: Int32.self)
                case .float32Interleaved, .float32NonInterleaved:
                    data.storeBytes(of: Float(value), toByteOffset: sampleIndex * 4, as: Float.self)
                }
            }
            list[index] = AudioBuffer(
                mNumberChannels: nonInterleaved ? 1 : UInt32(channels),
                mDataByteSize: UInt32(bytesPerBuffer), mData: data)
        }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(rate)),
            presentationTimeStamp: CMTime(value: CMTimeValue(start), timescale: CMTimeScale(rate)),
            decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        XCTAssertEqual(CMSampleBufferCreate(
            allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: false,
            makeDataReadyCallback: nil, refcon: nil, formatDescription: format,
            sampleCount: frames, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample), noErr)
        let buffer = try XCTUnwrap(sample)
        XCTAssertEqual(CMSampleBufferSetDataBufferFromAudioBufferList(
            buffer, blockBufferAllocator: kCFAllocatorDefault, blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: 0, bufferList: list.unsafePointer), noErr)
        return buffer
    }
}
