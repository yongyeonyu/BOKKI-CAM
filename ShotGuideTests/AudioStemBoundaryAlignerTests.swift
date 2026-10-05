@preconcurrency import AVFoundation
@testable import ShotGuide
import CameraMediaProcessing
import CoreVideo
import MultiCameraRuntime
import XCTest

final class AudioStemBoundaryAlignerTests: XCTestCase {
    func testRELPKG1005LaterStemFailureRemovesOnlyGeneratedCopies() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let frontVideo = directory.appendingPathComponent("front.mov")
        let backVideo = directory.appendingPathComponent("back.mov")
        try makeVideo(at: frontVideo, frameCount: 4)
        try makeVideo(at: backVideo, frameCount: 4)
        let valid = directory.appendingPathComponent("front.wav")
        let invalid = directory.appendingPathComponent("back.wav")
        try makePCM24WAV(at: valid, frameCount: 48_000)
        try Data("invalid second route".utf8).write(to: invalid)
        let originalValid = try Data(contentsOf: valid)
        let originalInvalid = try Data(contentsOf: invalid)
        let before = Set(try FileManager.default.contentsOfDirectory(atPath: directory.path))
        let stems = [
            DualCaptureAudioStem(routeID: "front", role: .frontCamera, sourcePosition: "front",
                firstSampleSeconds: 10, sampleCount: 100, fileURL: valid),
            DualCaptureAudioStem(routeID: "back", role: .backCamera, sourcePosition: "back",
                firstSampleSeconds: 10, sampleCount: 100, fileURL: invalid)
        ]
        let manifest = makeManifest(front: frontVideo, back: backVideo, audioURL: valid, stems: stems)
        do {
            _ = try await MultiCamCaptureAudioAlignment.align(manifest: manifest,
                stagingFiles: ["front": valid, "back": invalid])
            XCTFail("The invalid second route must fail the take alignment")
        } catch let error as AudioStemBoundaryAligner.AlignmentError {
            guard case .unreadableSource = error else { return XCTFail("Unexpected error: \(error)") }
        }
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: directory.path)), before)
        XCTAssertEqual(try Data(contentsOf: valid), originalValid)
        XCTAssertEqual(try Data(contentsOf: invalid), originalInvalid)
    }

    func testTrimsPCM24ToVideoBoundaryPreservingPrefixAndOriginal() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let sourceURL = directory.appendingPathComponent("unused.wav")
        let sourceFrames: AVAudioFrameCount = 48_000 * 3 + 21_600
        try makePCM24WAV(at: sourceURL, frameCount: sourceFrames)
        let originalData = try Data(contentsOf: sourceURL)
        let expectedDuration = 3.031667
        let expectedFrames = Int64((expectedDuration * 48_000).rounded(.down))

        let result = try await AudioStemBoundaryAligner.align(
            sourceURL: sourceURL,
            expectedDurationSeconds: expectedDuration
        )

        XCTAssertNotEqual(result.outputURL, sourceURL)
        XCTAssertTrue(result.outputURL.lastPathComponent.contains("-aligned-"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.outputURL.path))
        XCTAssertEqual(result.originalFrameCount, Int64(sourceFrames))
        XCTAssertEqual(result.alignedFrameCount, expectedFrames)
        XCTAssertEqual(result.trimmedFrameCount, Int64(sourceFrames) - expectedFrames)
        XCTAssertEqual(result.sampleRate, 48_000, accuracy: 0.001)
        XCTAssertEqual(result.channelCount, 1)
        XCTAssertEqual(result.bitsPerChannel, 24)
        XCTAssertFalse(result.isFloat)
        XCTAssertEqual(result.alignedDurationSeconds, Double(expectedFrames) / 48_000, accuracy: 0.000_001)
        XCTAssertEqual(try Data(contentsOf: sourceURL), originalData, "source WAV must remain unchanged")

        let alignedFile = try AVAudioFile(
            forReading: result.outputURL,
            commonFormat: .pcmFormatInt32,
            interleaved: true
        )
        XCTAssertEqual(alignedFile.length, expectedFrames)
        XCTAssertEqual(alignedFile.fileFormat.streamDescription.pointee.mFormatID, kAudioFormatLinearPCM)
        XCTAssertEqual(alignedFile.fileFormat.streamDescription.pointee.mBitsPerChannel, 24)
        try assertSamePCM24Prefix(
            sourceURL: sourceURL,
            alignedURL: result.outputURL,
            frameCount: expectedFrames
        )
    }

    func testShortPCMSourceIsReturnedUnchangedWithoutPadding() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let sourceURL = directory.appendingPathComponent("short.wav")
        try makePCM24WAV(at: sourceURL, frameCount: 4_800)
        let originalData = try Data(contentsOf: sourceURL)

        let result = try await AudioStemBoundaryAligner.align(
            sourceURL: sourceURL,
            expectedDurationSeconds: 0.2
        )

        XCTAssertEqual(result.outputURL, sourceURL)
        XCTAssertEqual(result.originalFrameCount, 4_800)
        XCTAssertEqual(result.alignedFrameCount, 4_800)
        XCTAssertEqual(result.trimmedFrameCount, 0)
        XCTAssertEqual(result.alignedDurationSeconds, 0.1, accuracy: 0.000_001)
        XCTAssertEqual(try Data(contentsOf: sourceURL), originalData)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["short.wav"])
    }

    // WAVFIX1004: exercise the app's route-keyed handoff, including the exact
    // overrun class seen in diagnostic 89D8B1A1, rather than only the PCM helper.
    func testWAVFIX1004MixedRoutesTrimTailAndPreserveRolesBeforeStrictReadback() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let frontVideo = directory.appendingPathComponent("front.mov")
        let backVideo = directory.appendingPathComponent("back.mov")
        try makeVideo(at: frontVideo, frameCount: 90)
        try makeVideo(at: backVideo, frameCount: 91)
        let frontAudio = directory.appendingPathComponent("front.wav")
        let backAudio = directory.appendingPathComponent("back.wav")
        let auxiliaryAudio = directory.appendingPathComponent("aux.wav")
        try makePCM24WAV(at: frontAudio, frameCount: 144_000)
        try makePCM24WAV(at: backAudio, frameCount: 165_600)
        try makePCM24WAV(at: auxiliaryAudio, frameCount: 165_600)
        let originals = try [frontAudio, backAudio, auxiliaryAudio].map { try Data(contentsOf: $0) }
        let stems = [
            DualCaptureAudioStem(routeID: "front", role: .frontCamera, sourcePosition: "front",
                                 firstSampleSeconds: 10, sampleCount: 300, fileURL: frontAudio),
            DualCaptureAudioStem(routeID: "back", role: .backCamera, sourcePosition: "back",
                                 firstSampleSeconds: 10, sampleCount: 345, fileURL: backAudio),
            DualCaptureAudioStem(routeID: "aux", role: .unused, sourcePosition: "bottom",
                                 firstSampleSeconds: 10, sampleCount: 345, fileURL: auxiliaryAudio)
        ]
        let manifest = makeManifest(front: frontVideo, back: backVideo,
                                    audioURL: auxiliaryAudio, stems: stems)
        let expectedEnd = 91.0 / 30
        do {
            _ = try await MediaTrackReadback.validateAudio(
                at: auxiliaryAudio, expectedDurationSeconds: expectedEnd, label: "Aux 마이크 WAV")
            XCTFail("the unaligned recording must reproduce the strict duration mismatch")
        } catch let error as MediaTrackReadbackError {
            XCTAssertEqual(error, .audioDurationMismatch(label: "Aux 마이크 WAV"))
        }

        let result = try await MultiCamCaptureAudioAlignment.align(
            manifest: manifest, stagingFiles: ["front": frontAudio, "back": backAudio, "aux": auxiliaryAudio])

        XCTAssertEqual(result.stagingFiles["front"], frontAudio, "short audio must retain its actual PCM")
        XCTAssertNotEqual(result.stagingFiles["back"], backAudio)
        XCTAssertNotEqual(result.stagingFiles["aux"], auxiliaryAudio)
        XCTAssertEqual(result.manifest.audioURL, result.stagingFiles["aux"])
        XCTAssertEqual(result.manifest.frontVideoURL, frontVideo)
        XCTAssertEqual(result.manifest.backVideoURL, backVideo)
        XCTAssertEqual(result.manifest.commonStartSeconds, manifest.commonStartSeconds)
        XCTAssertEqual(result.manifest.commonEpoch, manifest.commonEpoch)
        XCTAssertEqual(result.manifest.resultRoles, manifest.resultRoles)
        for (index, stem) in result.manifest.audioStems.enumerated() {
            XCTAssertEqual(stem.routeID, stems[index].routeID)
            XCTAssertEqual(stem.role, stems[index].role)
            XCTAssertEqual(stem.sourcePosition, stems[index].sourcePosition)
            XCTAssertEqual(stem.firstSampleSeconds, stems[index].firstSampleSeconds)
            XCTAssertEqual(stem.sampleCount, stems[index].sampleCount)
            XCTAssertEqual(stem.fileURL, result.stagingFiles[stem.routeID])
            XCTAssertEqual(try Data(contentsOf: XCTUnwrap(stems[index].fileURL)), originals[index])
            let alignedURL = try XCTUnwrap(result.stagingFiles[stem.routeID])
            let readback = try await MediaTrackReadback.validateAudio(
                at: alignedURL, expectedDurationSeconds: expectedEnd, label: stem.routeID)
            XCTAssertGreaterThan(readback.sampleCount, 0)
            XCTAssertEqual(readback.maximumRegressionSeconds, 0, accuracy: 0.001)
            if stem.routeID != "front" {
                XCTAssertEqual(readback.maximumEndSeconds, expectedEnd, accuracy: 1 / 48_000)
                try assertSamePCM24Prefix(sourceURL: try XCTUnwrap(stems[index].fileURL),
                                         alignedURL: alignedURL, frameCount: 145_600)
            }
        }
    }

    func testWAVFIX1004NonExportedStagingRouteAlignsShortTakeAndIsIdempotent() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let frontVideo = directory.appendingPathComponent("front.mov")
        let backVideo = directory.appendingPathComponent("back.mov")
        try makeVideo(at: frontVideo, frameCount: 3)
        try makeVideo(at: backVideo, frameCount: 4)
        let auxiliaryAudio = directory.appendingPathComponent("aux.wav")
        try makePCM24WAV(at: auxiliaryAudio, frameCount: 31_200)
        let originalData = try Data(contentsOf: auxiliaryAudio)
        let stem = DualCaptureAudioStem(routeID: "aux", role: .unused, sourcePosition: "bottom",
                                       firstSampleSeconds: 10, sampleCount: 65, fileURL: nil)
        let manifest = makeManifest(front: frontVideo, back: backVideo, audioURL: nil, stems: [stem])
        let result = try await MultiCamCaptureAudioAlignment.align(
            manifest: manifest, stagingFiles: ["aux": auxiliaryAudio])
        let alignedURL = try XCTUnwrap(result.stagingFiles["aux"])
        XCTAssertNotEqual(alignedURL, auxiliaryAudio)
        XCTAssertNil(result.manifest.audioURL, "private staging must not enable per-route WAV export")
        XCTAssertEqual(result.manifest.audioStems, [stem])
        XCTAssertEqual(try Data(contentsOf: auxiliaryAudio), originalData)
        let readback = try await MediaTrackReadback.validateAudio(
            at: alignedURL, expectedDurationSeconds: 4.0 / 30, label: "Aux 마이크 WAV")
        XCTAssertEqual(readback.maximumEndSeconds, 4.0 / 30, accuracy: 1 / 48_000)
        try assertSamePCM24Prefix(sourceURL: auxiliaryAudio, alignedURL: alignedURL, frameCount: 6_400)

        let repeated = try await MultiCamCaptureAudioAlignment.align(
            manifest: result.manifest, stagingFiles: result.stagingFiles)
        XCTAssertEqual(repeated.stagingFiles, result.stagingFiles)
        XCTAssertEqual(repeated.manifest, result.manifest)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 4)
    }

    func testRejectsInvalidBoundaryAndNonPCMSource() async throws {
        do {
            _ = try await AudioStemBoundaryAligner.align(
                sourceURL: URL(fileURLWithPath: "/missing.wav"),
                expectedDurationSeconds: .infinity
            )
            XCTFail("non-finite boundary should be rejected before opening a source")
        } catch let error as AudioStemBoundaryAligner.AlignmentError {
            guard case .invalidExpectedDuration = error else {
                return XCTFail("unexpected error: \(error)")
            }
        }

        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let pcmURL = directory.appendingPathComponent("overflow.wav")
        try makePCM24WAV(at: pcmURL, frameCount: 480)
        do {
            _ = try await AudioStemBoundaryAligner.align(
                sourceURL: pcmURL,
                expectedDurationSeconds: .greatestFiniteMagnitude
            )
            XCTFail("frame count overflow should be rejected without converting to Int64")
        } catch let error as AudioStemBoundaryAligner.AlignmentError {
            guard case .invalidFrameCount = error else {
                return XCTFail("unexpected error: \(error)")
            }
        }

        let compressedURL = directory.appendingPathComponent("compressed.m4a")
        try makeAACFile(at: compressedURL)
        do {
            _ = try await AudioStemBoundaryAligner.align(
                sourceURL: compressedURL,
                expectedDurationSeconds: 0.1
            )
            XCTFail("compressed audio must fail visibly instead of being transcoded")
        } catch let error as AudioStemBoundaryAligner.AlignmentError {
            guard case .unsupportedFormat = error else {
                return XCTFail("unexpected error: \(error)")
            }
        }
    }

    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AudioStemBoundaryAligner-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func makeManifest(front: URL, back: URL, audioURL: URL?,
                              stems: [DualCaptureAudioStem]) -> DualCaptureSyncManifest {
        DualCaptureSyncManifest(commonStartSeconds: 10, frontFirstSampleSeconds: 10,
                                backFirstSampleSeconds: 10, audioFirstSampleSeconds: 10,
                                frontFrameCount: 90, backFrameCount: 91,
                                audioSampleCount: stems.reduce(0) { $0 + $1.sampleCount },
                                frontVideoURL: front, backVideoURL: back, audioURL: audioURL,
                                audioStems: stems, commonEpoch: 17, resultRoles: ["front", "back", "pip"])
    }

    private func makeVideo(at url: URL, frameCount: Int) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 120
        ])
        input.expectsMediaDataInRealTime = false
        XCTAssertTrue(writer.canAdd(input))
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var pixelBuffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault, 160, 120, kCVPixelFormatType_32BGRA,
                                          [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
                                          &pixelBuffer), kCVReturnSuccess)
        let buffer = try XCTUnwrap(pixelBuffer)
        CVPixelBufferLockBaseAddress(buffer, [])
        memset(try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)), 128, CVPixelBufferGetDataSize(buffer))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        var format: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescriptionOut: &format), noErr)
        let videoFormat = try XCTUnwrap(format)
        let deadline = Date().addingTimeInterval(10)
        for index in 0..<frameCount {
            while !input.isReadyForMoreMediaData, Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.001))
            }
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
                                            presentationTimeStamp: CMTime(value: Int64(index), timescale: 30),
                                            decodeTimeStamp: .invalid)
            var sample: CMSampleBuffer?
            XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(
                allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescription: videoFormat,
                sampleTiming: &timing, sampleBufferOut: &sample), noErr)
            guard input.append(try XCTUnwrap(sample)) else {
                throw writer.error ?? NSError(domain: "WAVFIX1004Fixture", code: 1,
                                              userInfo: [NSLocalizedDescriptionKey: "Fixture video append failed."])
            }
        }
        input.markAsFinished()
        let finished = DispatchSemaphore(value: 0)
        writer.finishWriting { finished.signal() }
        XCTAssertEqual(finished.wait(timeout: .now() + 10), .success)
        XCTAssertEqual(writer.status, .completed, writer.error?.localizedDescription ?? "finish failed")
    }

    private func makePCM24WAV(at url: URL, frameCount: AVAudioFrameCount) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 24,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let format = try XCTUnwrap(AVAudioFormat(
            commonFormat: .pcmFormatInt32,
            sampleRate: 48_000,
            channels: 1,
            interleaved: true
        ))
        let file = try AVAudioFile(
            forWriting: url,
            settings: settings,
            commonFormat: .pcmFormatInt32,
            interleaved: true
        )
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
        buffer.frameLength = frameCount
        let samples = try XCTUnwrap(buffer.int32ChannelData?[0])
        for index in 0..<Int(frameCount) {
            samples[index] = Int32((index % 20_000) - 10_000) << 8
        }
        try file.write(from: buffer)
        file.close()
    }

    private func assertSamePCM24Prefix(
        sourceURL: URL,
        alignedURL: URL,
        frameCount: Int64
    ) throws {
        let source = try AVAudioFile(
            forReading: sourceURL,
            commonFormat: .pcmFormatInt32,
            interleaved: true
        )
        let aligned = try AVAudioFile(
            forReading: alignedURL,
            commonFormat: .pcmFormatInt32,
            interleaved: true
        )
        let chunkSize: AVAudioFrameCount = 8_192
        var remaining = frameCount
        while remaining > 0 {
            let requested = AVAudioFrameCount(min(remaining, Int64(chunkSize)))
            let sourceBuffer = try XCTUnwrap(AVAudioPCMBuffer(
                pcmFormat: source.processingFormat,
                frameCapacity: requested
            ))
            let alignedBuffer = try XCTUnwrap(AVAudioPCMBuffer(
                pcmFormat: aligned.processingFormat,
                frameCapacity: requested
            ))
            try source.read(into: sourceBuffer, frameCount: requested)
            try aligned.read(into: alignedBuffer, frameCount: requested)
            XCTAssertEqual(sourceBuffer.frameLength, requested)
            XCTAssertEqual(alignedBuffer.frameLength, requested)
            let sourceSamples = try XCTUnwrap(sourceBuffer.int32ChannelData?[0])
            let alignedSamples = try XCTUnwrap(alignedBuffer.int32ChannelData?[0])
            for index in 0..<Int(requested) {
                XCTAssertEqual(alignedSamples[index], sourceSamples[index])
            }
            remaining -= Int64(requested)
        }
    }

    private func makeAACFile(at url: URL) throws {
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000
        ])
        let format = file.processingFormat
        let frames: AVAudioFrameCount = 4_800
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        if let samples = buffer.floatChannelData?[0] {
            for index in 0..<Int(frames) {
                samples[index] = Float(sin(Double(index) * 2 * .pi * 440 / 48_000) * 0.2)
            }
        }
        try file.write(from: buffer)
        file.close()
    }
}
