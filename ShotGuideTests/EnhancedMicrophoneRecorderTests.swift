@preconcurrency import AVFoundation
import AudioToolbox
import CoreMedia
import CoreVideo
import XCTest
@testable import ShotGuide

final class EnhancedMicrophoneRecorderTests: XCTestCase {
    func testIPHAUD914AAlignsIndependentAudioAndVideoClockEpochs() async throws {
        let directory = try makeTemporaryDirectory(prefix: "IPHAUD914A-clock")
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("clock.mov")
        let recorder = try makeRecorder(outputURL: url)
        let pixels = try makePixelBuffer(width: 160, height: 120)
        let format = try makeVideoFormat(for: pixels)

        recorder.appendVideo(try makeVideoSample(
            pixelBuffer: pixels, format: format,
            presentationTimeStamp: CMTime(seconds: 100, preferredTimescale: 48_000)
        ))
        recorder.appendAudio(try makeStereoAudioSample(
            presentationTimeStamp: CMTime(seconds: 101.5, preferredTimescale: 48_000),
            sampleRate: 48_000, frameCount: 4_800,
            leftAmplitude: 0.3, rightAmplitude: 0.3
        ), routeID: "enhanced.front")
        recorder.appendVideo(try makeVideoSample(
            pixelBuffer: pixels, format: format,
            presentationTimeStamp: CMTime(seconds: 100.1, preferredTimescale: 48_000)
        ))

        _ = try await recorder.finish()
        let asset = AVURLAsset(url: url)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let video = try XCTUnwrap(videoTracks.first)
        let audio = try XCTUnwrap(audioTracks.first)
        let videoRange = try await video.load(.timeRange)
        let audioRange = try await audio.load(.timeRange)
        XCTAssertLessThanOrEqual(abs(videoRange.start.seconds - audioRange.start.seconds), 0.05)
        XCTAssertLessThanOrEqual(abs(CMTimeRangeGetEnd(videoRange).seconds - CMTimeRangeGetEnd(audioRange).seconds), 0.1)
    }

    func testAudioBeforeFirstVideoAndCrossingEpochDoesNotAbort() async throws {
        let directory = try makeTemporaryDirectory(prefix: "MICEN913A1-epoch")
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("epoch.mov")
        let recorder = try makeRecorder(outputURL: url)
        let pcm = try makeStereoAudioSample(presentationTimeStamp: .zero, sampleRate: 48_000,
                                           frameCount: 1_440, leftAmplitude: 0.3, rightAmplitude: 0.3)
        recorder.appendAudio(pcm, routeID: "front")
        let pixels = try makePixelBuffer(width: 160, height: 120)
        recorder.appendVideo(try makeVideoSample(pixelBuffer: pixels, format: makeVideoFormat(for: pixels),
                                               presentationTimeStamp: CMTime(value: 480, timescale: 48_000)))
        recorder.appendAudio(pcm, routeID: "front")
        _ = try await recorder.finish()
        let audio = try await AVURLAsset(url: url).loadTracks(withMediaType: .audio)
        let range = try await XCTUnwrap(audio.first).load(.timeRange)
        XCTAssertLessThanOrEqual(range.duration.seconds, 0.04)
        XCTAssertGreaterThan(range.duration.seconds, 0.005)
    }

    func testExternalInputReplacesThreeRoutesAndPreservesOppositePhaseStereo() async throws {
        let directory = try makeTemporaryDirectory(prefix: "MICEN913A1-external")
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("external.mov")
        let recorder = try makeRecorder(outputURL: url)
        let pixels = try makePixelBuffer(width: 160, height: 120)
        let format = try makeVideoFormat(for: pixels)
        recorder.appendVideo(try makeVideoSample(pixelBuffer: pixels, format: format, presentationTimeStamp: .zero))
        for route in ["enhanced.front", "enhanced.back", "enhanced.omni"] {
            recorder.appendAudio(try makeStereoAudioSample(presentationTimeStamp: .zero, sampleRate: 48_000,
                frameCount: 960, leftAmplitude: 0.1, rightAmplitude: 0.1), routeID: route)
        }
        recorder.appendAudio(try makeStereoAudioSample(presentationTimeStamp: CMTime(value: 4_800, timescale: 48_000),
            sampleRate: 48_000, frameCount: 4_800, leftAmplitude: 0.5, rightAmplitude: -0.5), routeID: "enhanced.external")
        recorder.appendVideo(try makeVideoSample(pixelBuffer: pixels, format: format,
            presentationTimeStamp: CMTime(value: 5, timescale: 30)))
        _ = try await recorder.finish()
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let track = try XCTUnwrap(tracks.first)
        let range = try await track.load(.timeRange)
        XCTAssertGreaterThan(range.duration.seconds, 0.17, "A fourth external route must not be discarded")
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false
        ])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var channelEnergy: Float = 0
        var downmixEnergy: Float = 0
        while let sample = output.copyNextSampleBuffer() {
            guard CMSampleBufferGetPresentationTimeStamp(sample).seconds >= 0.12,
                  let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var values = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
            let status = values.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!)
            }
            XCTAssertEqual(status, noErr)
            for index in stride(from: 0, to: values.count - 1, by: 2) {
                channelEnergy += values[index] * values[index] + values[index + 1] * values[index + 1]
                downmixEnergy += pow(values[index] + values[index + 1], 2)
            }
        }
        XCTAssertEqual(reader.status, .completed)
        XCTAssertGreaterThan(channelEnergy, 1, "External stereo must remain audible")
        XCTAssertLessThan(downmixEnergy, channelEnergy * 0.1, "Opposite-phase channels must remain separate")
    }

    func testExistingOutputIsNotOverwritten() throws {
        let directory = try makeTemporaryDirectory(prefix: "MICEN913A1-existing")
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("existing.mov")
        let original = Data("preserve-existing".utf8)
        try original.write(to: url)
        XCTAssertThrowsError(try makeRecorder(outputURL: url))
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    func testMissingAudioThrowsAndRemovesOutput() async throws {
        let directory = try makeTemporaryDirectory(prefix: "MICEN913A1-missing-audio")
        defer { try? FileManager.default.removeItem(at: directory) }
        let outputURL = directory.appendingPathComponent("missing-audio.mov")
        let recorder = try makeRecorder(outputURL: outputURL)
        let pixelBuffer = try makePixelBuffer(width: 160, height: 120)
        let format = try makeVideoFormat(for: pixelBuffer)
        recorder.appendVideo(
            try makeVideoSample(
                pixelBuffer: pixelBuffer,
                format: format,
                presentationTimeStamp: .zero
            )
        )

        do {
            _ = try await recorder.finish()
            XCTFail("finish() must throw when no audio was received")
        } catch {
            XCTAssertFalse(FileManager.default.fileExists(atPath: outputURL.path))
        }
    }

    func testStereoPCMResamplesToStereoAACAndPreservesVideoDimensions() async throws {
        let directory = try makeTemporaryDirectory(prefix: "MICEN913A1-stereo")
        defer { try? FileManager.default.removeItem(at: directory) }
        let outputURL = directory.appendingPathComponent("stereo.mov")
        let recorder = try makeRecorder(outputURL: outputURL)
        let pixelBuffer = try makePixelBuffer(width: 160, height: 120)
        let videoFormat = try makeVideoFormat(for: pixelBuffer)

        recorder.appendVideo(
            try makeVideoSample(
                pixelBuffer: pixelBuffer,
                format: videoFormat,
                presentationTimeStamp: .zero
            )
        )
        recorder.appendAudio(
            try makeStereoAudioSample(
                presentationTimeStamp: .zero,
                sampleRate: 44_100,
                frameCount: 441,
                leftAmplitude: 0.35,
                rightAmplitude: 0.2
            ),
            routeID: "front"
        )
        recorder.appendVideo(
            try makeVideoSample(
                pixelBuffer: pixelBuffer,
                format: videoFormat,
                presentationTimeStamp: CMTime(value: 1, timescale: 30)
            )
        )
        recorder.appendAudio(
            try makeStereoAudioSample(
                presentationTimeStamp: CMTime(value: 480, timescale: 48_000),
                sampleRate: 48_000,
                frameCount: 480,
                leftAmplitude: 0.35,
                rightAmplitude: 0.2
            ),
            routeID: "front"
        )

        _ = try await recorder.finish()
        let asset = AVURLAsset(url: outputURL)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let videoTrack = try XCTUnwrap(videoTracks.first)
        let audioTrack = try XCTUnwrap(audioTracks.first)
        let naturalSize = try await videoTrack.load(.naturalSize)
        XCTAssertEqual(Int(naturalSize.width.rounded()), 160)
        XCTAssertEqual(Int(naturalSize.height.rounded()), 120)

        let descriptions = try await audioTrack.load(.formatDescriptions)
        let audioDescription = try XCTUnwrap(descriptions.first)
        let stream = try XCTUnwrap(
            CMAudioFormatDescriptionGetStreamBasicDescription(audioDescription)?.pointee
        )
        XCTAssertEqual(stream.mChannelsPerFrame, 2)
        XCTAssertEqual(stream.mFormatID, kAudioFormatMPEG4AAC)
    }

    func testDuplicateRouteBufferIsNotWrittenTwiceAndAvailableRouteFallsBack() async throws {
        let directory = try makeTemporaryDirectory(prefix: "MICEN913A1-duplicate")
        defer { try? FileManager.default.removeItem(at: directory) }
        let outputURL = directory.appendingPathComponent("duplicate.mov")
        let recorder = try makeRecorder(outputURL: outputURL)
        let pixelBuffer = try makePixelBuffer(width: 160, height: 120)
        let videoFormat = try makeVideoFormat(for: pixelBuffer)
        recorder.appendVideo(
            try makeVideoSample(
                pixelBuffer: pixelBuffer,
                format: videoFormat,
                presentationTimeStamp: .zero
            )
        )

        let block = try makeStereoAudioSample(
            presentationTimeStamp: .zero,
            sampleRate: 48_000,
            frameCount: 480,
            leftAmplitude: 0.4,
            rightAmplitude: 0.4
        )
        recorder.appendAudio(block, routeID: "shared")
        recorder.appendAudio(block, routeID: "shared")
        recorder.appendAudio(
            try makeStereoAudioSample(
                presentationTimeStamp: CMTime(value: 480, timescale: 48_000),
                sampleRate: 48_000,
                frameCount: 480,
                leftAmplitude: 0.4,
                rightAmplitude: 0.4
            ),
            routeID: "shared"
        )

        _ = try await recorder.finish()
        let audioTracks = try await AVURLAsset(url: outputURL).loadTracks(withMediaType: .audio)
        let audioTrack = try XCTUnwrap(audioTracks.first)
        let timeRange = try await audioTrack.load(.timeRange)
        XCTAssertEqual(timeRange.duration.seconds, 0.02, accuracy: 0.01)
    }

    func testPauseAppliesOneOffsetToVideoAndAudio() async throws {
        let directory = try makeTemporaryDirectory(prefix: "MICEN913A1-pause")
        defer { try? FileManager.default.removeItem(at: directory) }
        let outputURL = directory.appendingPathComponent("pause.mov")
        let recorder = try makeRecorder(outputURL: outputURL)
        let pixelBuffer = try makePixelBuffer(width: 160, height: 120)
        let videoFormat = try makeVideoFormat(for: pixelBuffer)

        recorder.appendVideo(
            try makeVideoSample(
                pixelBuffer: pixelBuffer,
                format: videoFormat,
                presentationTimeStamp: .zero
            )
        )
        recorder.appendAudio(
            try makeStereoAudioSample(
                presentationTimeStamp: CMTime(value: 480_000, timescale: 48_000),
                sampleRate: 48_000,
                frameCount: 480,
                leftAmplitude: 0.3,
                rightAmplitude: 0.3
            ),
            routeID: "front"
        )

        recorder.setPaused(true)
        recorder.appendVideo(
            try makeVideoSample(
                pixelBuffer: pixelBuffer,
                format: videoFormat,
                presentationTimeStamp: CMTime(value: 1, timescale: 30)
            )
        )
        recorder.appendAudio(
            try makeStereoAudioSample(
                presentationTimeStamp: CMTime(value: 528_000, timescale: 48_000),
                sampleRate: 48_000,
                frameCount: 480,
                leftAmplitude: 0.3,
                rightAmplitude: 0.3
            ),
            routeID: "front"
        )
        recorder.setPaused(false)

        recorder.appendVideo(
            try makeVideoSample(
                pixelBuffer: pixelBuffer,
                format: videoFormat,
                presentationTimeStamp: CMTime(value: 60, timescale: 30)
            )
        )
        recorder.appendAudio(
            try makeStereoAudioSample(
                presentationTimeStamp: CMTime(value: 576_000, timescale: 48_000),
                sampleRate: 48_000,
                frameCount: 480,
                leftAmplitude: 0.3,
                rightAmplitude: 0.3
            ),
            routeID: "front"
        )

        _ = try await recorder.finish()
        let asset = AVURLAsset(url: outputURL)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let videoTrack = try XCTUnwrap(videoTracks.first)
        let audioTrack = try XCTUnwrap(audioTracks.first)
        let videoRange = try await videoTrack.load(.timeRange)
        let audioRange = try await audioTrack.load(.timeRange)
        XCTAssertLessThan(videoRange.duration.seconds, 0.2)
        XCTAssertLessThan(audioRange.duration.seconds, 0.05)
        XCTAssertEqual(videoRange.start.seconds, audioRange.start.seconds, accuracy: 0.02)
    }

    func testCancelRemovesPartialOutput() throws {
        let directory = try makeTemporaryDirectory(prefix: "MICEN913A1-cancel")
        defer { try? FileManager.default.removeItem(at: directory) }
        let outputURL = directory.appendingPathComponent("cancel.mov")
        let recorder = try makeRecorder(outputURL: outputURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.path) == false)
        recorder.cancel()
        XCTAssertFalse(FileManager.default.fileExists(atPath: outputURL.path))
    }

    private func makeRecorder(outputURL: URL) throws -> EnhancedMicrophoneRecorder {
        try EnhancedMicrophoneRecorder(
            outputURL: outputURL,
            videoSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: 160,
                AVVideoHeightKey: 120
            ],
            metadata: []
        )
    }

    private func makeTemporaryDirectory(prefix: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func makePixelBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            [
                kCVPixelBufferCGImageCompatibilityKey: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey: true,
                kCVPixelBufferIOSurfacePropertiesKey: [:]
            ] as CFDictionary,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let pixelBuffer else {
            throw NSError(domain: "EnhancedMicrophoneRecorderTests", code: Int(status))
        }
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        if let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) {
            memset(baseAddress, 127, CVPixelBufferGetDataSize(pixelBuffer))
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
        return pixelBuffer
    }

    private func makeVideoFormat(for pixelBuffer: CVPixelBuffer) throws -> CMVideoFormatDescription {
        var format: CMVideoFormatDescription?
        let status = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &format
        )
        guard status == noErr, let format else {
            throw NSError(domain: "EnhancedMicrophoneRecorderTests", code: Int(status))
        }
        return format
    }

    private func makeVideoSample(
        pixelBuffer: CVPixelBuffer,
        format: CMVideoFormatDescription,
        presentationTimeStamp: CMTime
    ) throws -> CMSampleBuffer {
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: presentationTimeStamp,
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        let status = CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: format,
            sampleTiming: &timing,
            sampleBufferOut: &sample
        )
        guard status == noErr, let sample else {
            throw NSError(domain: "EnhancedMicrophoneRecorderTests", code: Int(status))
        }
        return sample
    }

    private func makeStereoAudioSample(
        presentationTimeStamp: CMTime,
        sampleRate: Double,
        frameCount: Int,
        leftAmplitude: Float,
        rightAmplitude: Float
    ) throws -> CMSampleBuffer {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagsNativeFloatPacked,
            mBytesPerPacket: UInt32(MemoryLayout<Float>.size * 2),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(MemoryLayout<Float>.size * 2),
            mChannelsPerFrame: 2,
            mBitsPerChannel: 32,
            mReserved: 0
        )
        var format: CMAudioFormatDescription?
        var status = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &format
        )
        guard status == noErr, let format else {
            throw NSError(domain: "EnhancedMicrophoneRecorderTests", code: Int(status))
        }

        var samples = [Float](repeating: 0, count: frameCount * 2)
        for frame in 0..<frameCount {
            let phase = Float(2 * Double.pi * 440 * Double(frame) / sampleRate)
            samples[frame * 2] = sin(phase) * leftAmplitude
            samples[frame * 2 + 1] = sin(phase) * rightAmplitude
        }
        let data = samples.withUnsafeBytes { Data($0) }
        var blockBuffer: CMBlockBuffer?
        status = CMBlockBufferCreateWithMemoryBlock(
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
            throw NSError(domain: "EnhancedMicrophoneRecorderTests", code: Int(status))
        }
        status = try data.withUnsafeBytes { bytes in
            guard let source = bytes.baseAddress else {
                throw NSError(domain: "EnhancedMicrophoneRecorderTests", code: -1)
            }
            return CMBlockBufferReplaceDataBytes(
                with: source,
                blockBuffer: blockBuffer,
                offsetIntoDestination: 0,
                dataLength: data.count
            )
        }
        guard status == kCMBlockBufferNoErr else {
            throw NSError(domain: "EnhancedMicrophoneRecorderTests", code: Int(status))
        }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(sampleRate)),
            presentationTimeStamp: presentationTimeStamp,
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        var sampleSize = MemoryLayout<Float>.size * 2
        status = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: format,
            sampleCount: frameCount,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sample
        )
        guard status == noErr, let sample else {
            throw NSError(domain: "EnhancedMicrophoneRecorderTests", code: Int(status))
        }
        return sample
    }
}
