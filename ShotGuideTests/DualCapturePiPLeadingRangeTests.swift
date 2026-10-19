@preconcurrency import AVFoundation
@testable import ShotGuide
import CameraCore
import CoreImage
import CoreVideo
import XCTest

final class DualCapturePiPLeadingRangeTests: XCTestCase {
    func testRawPiPStartsAtSharedRealMediaAndRendersFirstFrame() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let frontURL = directory.appendingPathComponent("front-leading.mov")
        let backURL = directory.appendingPathComponent("back-leading.mov")
        try makeVideo(at: frontURL, firstPTS: 0.1, frameCount: 6)
        try makeVideo(at: backURL, firstPTS: 0.2, frameCount: 6)
        let configuration = MultiCamPreviewConfiguration(
            mode: .pictureInPicture,
            mainPane: .back,
            pipRect: MultiCamPreviewNormalizedRect(x: 0.1, y: 0.1, width: 0.35, height: 0.35),
            pipMask: .circle
        )

        let outputURL = try await DualCapturePiPVideoProcessor(usesSoftwareRenderer: true).process(
            frontURL: frontURL,
            backURL: backURL,
            configuration: configuration,
            finalMixAudioURL: nil,
            metadataSnapshot: nil
        )

        XCTAssertTrue(FileManager.default.fileExists(atPath: frontURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: backURL.path))
        let output = AVURLAsset(url: outputURL)
        let tracks = try await output.loadTracks(withMediaType: .video)
        let video = try XCTUnwrap(tracks.first)
        let range = try await video.load(.timeRange)
        XCTAssertEqual(range.start.seconds, 0, accuracy: 0.001)
        XCTAssertEqual(range.duration.seconds, 0.1, accuracy: 0.01)

        try assertFirstFrameIsNonblack(in: output)
    }

    func testRawPiPDelayedAACDoesNotShortenVideoOverlap() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let frontURL = directory.appendingPathComponent("front-leading.mov")
        let backURL = directory.appendingPathComponent("back-leading.mov")
        let audioURL = directory.appendingPathComponent("delayed-final-mix.m4a")
        try makeVideo(at: frontURL, firstPTS: 0.1, frameCount: 60)
        try makeVideo(at: backURL, firstPTS: 0.2, frameCount: 60)
        try makeAACFile(at: audioURL, durationSeconds: 2)
        let configuration = MultiCamPreviewConfiguration(
            mode: .pictureInPicture,
            mainPane: .back,
            pipRect: MultiCamPreviewNormalizedRect(x: 0.1, y: 0.1, width: 0.35, height: 0.35),
            pipMask: .circle
        )

        let outputURL = try await DualCapturePiPVideoProcessor(usesSoftwareRenderer: true).process(
            frontURL: frontURL,
            backURL: backURL,
            configuration: configuration,
            finalMixAudioURL: audioURL,
            metadataSnapshot: nil,
            finalMixAudioOffsetFromCommonStart: 0.3
        )

        let output = AVURLAsset(url: outputURL)
        let videoTracks = try await output.loadTracks(withMediaType: .video)
        let audioTracks = try await output.loadTracks(withMediaType: .audio)
        let videoTrack = try XCTUnwrap(videoTracks.first)
        let audioTrack = try XCTUnwrap(audioTracks.first)
        let videoRange = try await videoTrack.load(.timeRange)
        let audioRange = try await audioTrack.load(.timeRange)
        // Track timeRange includes a leading empty edit. Check the real audio
        // segment and encoded sample rather than mistaking that edit for sound.
        let audioSegments = try await audioTrack.load(.segments)
        let firstAudioSegment = try XCTUnwrap(audioSegments.first { !$0.isEmpty })
        let audioReader = try AVAssetReader(asset: output)
        let audioOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
        guard audioReader.canAdd(audioOutput) else {
            throw TestError.fixture("cannot read exported AAC")
        }
        audioReader.add(audioOutput)
        guard audioReader.startReading() else {
            throw audioReader.error ?? TestError.fixture("cannot start exported AAC reader")
        }
        var firstAudioPTS: CMTime?
        while let sample = audioOutput.copyNextSampleBuffer() {
            let isEmptyEdit = (CMGetAttachment(
                sample, key: kCMSampleBufferAttachmentKey_EmptyMedia, attachmentModeOut: nil
            ) as? NSNumber)?.boolValue == true
            if !isEmptyEdit, CMSampleBufferGetTotalSampleSize(sample) > 0 {
                // AAC may retain source PTS before a trim/edit; output PTS is
                // the timestamp the writer and decoder present to the user.
                firstAudioPTS = CMSampleBufferGetOutputPresentationTimeStamp(sample)
                break
            }
        }
        audioReader.cancelReading()
        XCTAssertEqual(videoRange.start.seconds, 0, accuracy: 0.001)
        XCTAssertEqual(videoRange.duration.seconds, 1.9, accuracy: 0.02)
        XCTAssertEqual(firstAudioSegment.timeMapping.target.start.seconds, 0.1, accuracy: 0.03)
        XCTAssertEqual(try XCTUnwrap(firstAudioPTS).seconds, 0.1, accuracy: 0.03)
        XCTAssertGreaterThan(audioRange.duration.seconds, 1.7)
        XCTAssertLessThanOrEqual(audioRange.end.seconds, videoRange.end.seconds + 0.02)
        try assertFirstFrameIsNonblack(in: output)
    }

    func testRawPiPRejectsInternalVideoGapWithoutDiscardingLaterMedia() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let continuousSourceURL = directory.appendingPathComponent("source.mov")
        let gappedURL = directory.appendingPathComponent("front-gapped.mov")
        let backURL = directory.appendingPathComponent("back.mov")
        try makeVideo(at: continuousSourceURL, firstPTS: 0, frameCount: 12)
        try makeVideo(at: backURL, firstPTS: 0, frameCount: 12)
        try await makeVideoWithInternalGap(sourceURL: continuousSourceURL, outputURL: gappedURL)
        let originalBytes = try Data(contentsOf: gappedURL)
        let configuration = MultiCamPreviewConfiguration(
            mode: .pictureInPicture,
            mainPane: .back,
            pipRect: MultiCamPreviewNormalizedRect(x: 0.1, y: 0.1, width: 0.35, height: 0.35),
            pipMask: .circle
        )

        do {
            _ = try await DualCapturePiPVideoProcessor(usesSoftwareRenderer: true).process(
                frontURL: gappedURL,
                backURL: backURL,
                configuration: configuration,
                finalMixAudioURL: nil,
                metadataSnapshot: nil
            )
            XCTFail("raw PiP must not bridge an internal video gap")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("continuously decodable"))
            XCTAssertEqual(try Data(contentsOf: gappedURL), originalBytes)
            XCTAssertTrue(FileManager.default.fileExists(atPath: backURL.path))
        }
    }

    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DualCapturePiPLeadingRange-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func makeVideo(at url: URL, firstPTS: Double, frameCount: Int) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 160,
            AVVideoHeightKey: 120,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 500_000]
        ])
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else { throw TestError.fixture("cannot add video input") }
        writer.add(input)
        guard writer.startWriting() else {
            throw writer.error ?? TestError.fixture("cannot start video writer")
        }
        writer.startSession(atSourceTime: .zero)
        let pixelBuffer = try makePixelBuffer()
        guard let format = makeFormatDescription(for: pixelBuffer) else {
            throw TestError.fixture("cannot create video format")
        }
        for index in 0..<frameCount {
            while !input.isReadyForMoreMediaData {
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            }
            var timing = CMSampleTimingInfo(
                duration: CMTime(value: 1, timescale: 30),
                presentationTimeStamp: CMTime(
                    seconds: firstPTS + Double(index) / 30,
                    preferredTimescale: 60_000
                ),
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
            guard status == noErr, let sample, input.append(sample) else {
                throw writer.error ?? TestError.fixture("cannot append video sample")
            }
        }
        input.markAsFinished()
        let finished = DispatchSemaphore(value: 0)
        writer.finishWriting { finished.signal() }
        guard finished.wait(timeout: .now() + 10) == .success,
              writer.status == .completed else {
            throw writer.error ?? TestError.fixture("video writer did not finish")
        }
    }

    private func makeVideoWithInternalGap(sourceURL: URL, outputURL: URL) async throws {
        let source = AVURLAsset(url: sourceURL)
        let sourceTracks = try await source.loadTracks(withMediaType: .video)
        let sourceTrack = try XCTUnwrap(sourceTracks.first)
        let composition = AVMutableComposition()
        let targetTrack = try XCTUnwrap(composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ))
        try targetTrack.insertTimeRange(
            CMTimeRange(start: .zero, duration: CMTime(value: 3, timescale: 30)),
            of: sourceTrack,
            at: .zero
        )
        try targetTrack.insertTimeRange(
            CMTimeRange(start: CMTime(value: 6, timescale: 30), duration: CMTime(value: 3, timescale: 30)),
            of: sourceTrack,
            at: CMTime(value: 6, timescale: 30)
        )
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw TestError.fixture("cannot create gap fixture exporter")
        }
        try await exporter.export(to: outputURL, as: .mov)
    }

    private func makeAACFile(at url: URL, durationSeconds: Double) throws {
        let sampleRate = 48_000.0
        let frameCount = AVAudioFrameCount(durationSeconds * sampleRate)
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000
        ])
        let format = file.processingFormat
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
        buffer.frameLength = frameCount
        guard let samples = buffer.floatChannelData?.pointee else {
            throw TestError.fixture("AAC fixture does not expose float PCM input")
        }
        for index in 0..<Int(frameCount) {
            samples[index] = Float(sin(Double(index) * 2 * .pi * 440 / sampleRate) * 0.2)
        }
        try file.write(from: buffer)
        file.close()
    }

    private func assertFirstFrameIsNonblack(in asset: AVAsset) throws {
        let frame = try AVAssetImageGenerator(asset: asset).copyCGImage(at: .zero, actualTime: nil)
        XCTAssertGreaterThan(frame.width, 0)
        XCTAssertGreaterThan(frame.height, 0)
        var rgba = [UInt8](repeating: 0, count: frame.width * frame.height * 4)
        rgba.withUnsafeMutableBytes { bytes in
            CIContext().render(
                CIImage(cgImage: frame),
                toBitmap: bytes.baseAddress!,
                rowBytes: frame.width * 4,
                bounds: CGRect(x: 0, y: 0, width: frame.width, height: frame.height),
                format: .RGBA8,
                colorSpace: CGColorSpaceCreateDeviceRGB()
            )
        }
        let hasVisiblePixel = stride(from: 0, to: rgba.count, by: 4).contains { index in
            rgba[index] > 20 || rgba[index + 1] > 20 || rgba[index + 2] > 20
        }
        XCTAssertTrue(hasVisiblePixel, "the first composed frame must contain the nonblack source image")
    }

    private func makePixelBuffer() throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            160,
            120,
            kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
            &buffer
        )
        guard status == kCVReturnSuccess, let buffer else {
            throw TestError.fixture("cannot create pixel buffer")
        }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        for y in 0..<CVPixelBufferGetHeight(buffer) {
            for x in 0..<CVPixelBufferGetWidth(buffer) {
                let index = y * rowBytes + x * 4
                base[index] = 32
                base[index + 1] = 110
                base[index + 2] = 210
                base[index + 3] = 255
            }
        }
        return buffer
    }

    private func makeFormatDescription(for buffer: CVPixelBuffer) -> CMVideoFormatDescription? {
        var format: CMVideoFormatDescription?
        let status = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: buffer,
            formatDescriptionOut: &format
        )
        return status == noErr ? format : nil
    }

    private enum TestError: LocalizedError {
        case fixture(String)
        var errorDescription: String? {
            guard case let .fixture(message) = self else { return nil }
            return message
        }
    }
}
