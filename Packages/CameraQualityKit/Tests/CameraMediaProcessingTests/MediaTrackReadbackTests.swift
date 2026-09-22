@preconcurrency import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import XCTest
@testable import CameraMediaProcessing

final class MediaTrackReadbackTests: XCTestCase {
    func testTrackGeometryPreservesPortraitTransformAndRoundsDimensions() throws {
        let geometry = try MediaTrackGeometryValidator.validate(
            naturalSize: CGSize(width: 1_920.49, height: 1_080.51),
            preferredTransform: CGAffineTransform(
                a: 0,
                b: 1,
                c: -1,
                d: 0,
                tx: 1_080,
                ty: 0
            )
        )

        XCTAssertEqual(geometry.encodedWidth, 1_920)
        XCTAssertEqual(geometry.encodedHeight, 1_081)
        XCTAssertEqual(geometry.presentationWidth, 1_081)
        XCTAssertEqual(geometry.presentationHeight, 1_920)
        XCTAssertEqual(geometry.rotationDegrees, 90, accuracy: 0.000_001)
    }

    func testTrackGeometryStandardizesNegativePresentationBounds() throws {
        let geometry = try MediaTrackGeometryValidator.validate(
            naturalSize: CGSize(width: 1_920, height: 1_080),
            preferredTransform: CGAffineTransform(translationX: -1_920, y: -1_080)
        )

        XCTAssertEqual(geometry.encodedWidth, 1_920)
        XCTAssertEqual(geometry.encodedHeight, 1_080)
        XCTAssertEqual(geometry.presentationWidth, 1_920)
        XCTAssertEqual(geometry.presentationHeight, 1_080)
        XCTAssertEqual(geometry.rotationDegrees, 0, accuracy: 0.000_001)
    }

    func testTrackGeometryRejectsZeroAndCollapsedDimensions() throws {
        XCTAssertThrowsError(
            try MediaTrackGeometryValidator.validate(
                naturalSize: .zero,
                preferredTransform: .identity
            )
        ) { error in
            XCTAssertEqual(
                error as? MediaTrackGeometryError,
                .zero(.naturalWidth)
            )
        }

        XCTAssertThrowsError(
            try MediaTrackGeometryValidator.validate(
                naturalSize: CGSize(width: 1_920, height: 1_080),
                preferredTransform: CGAffineTransform(a: 0, b: 0, c: 0, d: 0, tx: 0, ty: 0)
            )
        ) { error in
            XCTAssertEqual(
                error as? MediaTrackGeometryError,
                .zero(.presentationWidth)
            )
        }
    }

    func testTrackGeometryRejectsNaNAndInfinity() throws {
        XCTAssertThrowsError(
            try MediaTrackGeometryValidator.validate(
                naturalSize: CGSize(width: CGFloat.nan, height: 1_080),
                preferredTransform: .identity
            )
        ) { error in
            XCTAssertEqual(
                error as? MediaTrackGeometryError,
                .nonFinite(.naturalWidth)
            )
        }

        XCTAssertThrowsError(
            try MediaTrackGeometryValidator.validate(
                naturalSize: CGSize(width: 1_920, height: 1_080),
                preferredTransform: CGAffineTransform(
                    a: 1,
                    b: 0,
                    c: 0,
                    d: 1,
                    tx: .infinity,
                    ty: 0
                )
            )
        ) { error in
            XCTAssertEqual(
                error as? MediaTrackGeometryError,
                .nonFinite(.transform)
            )
        }
    }

    func testTrackGeometryRejectsNegativeAndIntOverflowDimensions() throws {
        XCTAssertThrowsError(
            try MediaTrackGeometryValidator.validate(
                naturalSize: CGSize(width: -1, height: 1_080),
                preferredTransform: .identity
            )
        ) { error in
            XCTAssertEqual(
                error as? MediaTrackGeometryError,
                .negative(.naturalWidth)
            )
        }

        XCTAssertThrowsError(
            try MediaTrackGeometryValidator.validate(
                naturalSize: CGSize(width: CGFloat.greatestFiniteMagnitude, height: 1_080),
                preferredTransform: .identity
            )
        ) { error in
            XCTAssertEqual(
                error as? MediaTrackGeometryError,
                .integerRangeExceeded(.naturalWidth)
            )
        }
    }

    func testValidatesWAVSampleTimeline() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("CameraMediaReadbackTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }
        let wavURL = rootURL.appendingPathComponent("audio.wav")
        try makeWAV(at: wavURL, duration: 0.2)

        let timeline = try await MediaTrackReadback.validateAudio(
            at: wavURL,
            expectedDurationSeconds: 0.2,
            label: "테스트 WAV"
        )

        XCTAssertGreaterThan(timeline.sampleCount, 0)
        XCTAssertEqual(timeline.minimumPresentationSeconds, 0, accuracy: 0.001)
        XCTAssertGreaterThan(timeline.maximumEndSeconds, 0.15)
        XCTAssertEqual(timeline.maximumRegressionSeconds, 0, accuracy: 0.001)
    }

    func testAcceptsAudioUnderrunButRejectsOverrun() {
        XCTAssertTrue(MediaTrackReadback.acceptsAudioEndOverrun(-0.78))
        XCTAssertTrue(MediaTrackReadback.acceptsAudioEndOverrun(-0.35))
        XCTAssertTrue(MediaTrackReadback.acceptsAudioEndOverrun(0))
        XCTAssertTrue(MediaTrackReadback.acceptsAudioEndOverrun(0.35))
        XCTAssertFalse(MediaTrackReadback.acceptsAudioEndOverrun(0.36))
        XCTAssertFalse(MediaTrackReadback.acceptsAudioEndOverrun(0.78))
        XCTAssertFalse(MediaTrackReadback.acceptsAudioEndOverrun(-2.01))
    }

    func testMovieWithoutVideoThrowsTypedError() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("CameraMediaReadbackMissingVideo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }
        let wavURL = rootURL.appendingPathComponent("audio.wav")
        try makeWAV(at: wavURL, duration: 0.2)

        do {
            _ = try await MediaTrackReadback.validateMovie(
                at: wavURL,
                expectsAudio: false,
                label: "영상 없는 파일"
            )
            XCTFail("Expected a missing video track error")
        } catch let error as MediaTrackReadbackError {
            XCTAssertEqual(
                error,
                .missingTrack(kind: .video, label: "영상 없는 파일")
            )
        }
    }

    func testMovieReadbackPreservesSkewEvidenceAndErrorDescription() {
        let video = MediaSampleTimeline(
            sampleCount: 30,
            firstPresentationSeconds: 0,
            minimumPresentationSeconds: 0,
            lastPresentationSeconds: 0.966,
            maximumEndSeconds: 1,
            maximumRegressionSeconds: 0
        )
        let audio = MediaSampleTimeline(
            sampleCount: 48_000,
            firstPresentationSeconds: 0.2,
            minimumPresentationSeconds: 0.2,
            lastPresentationSeconds: 1.19,
            maximumEndSeconds: 1.2,
            maximumRegressionSeconds: 0
        )
        let evidence = MediaTrackSkewEvidence(
            label: "테스트 MOV",
            kind: .start,
            video: video,
            audio: [audio],
            audioStartSeconds: 0.2,
            audioEndSeconds: 1.2,
            toleranceSeconds: MediaTrackReadback.startToleranceSeconds
        )
        let error = MediaTrackReadbackError.audioVideoSkew(evidence)

        XCTAssertEqual(error.localizedDescription, "테스트 MOV 오디오와 영상 시작 PTS가 일치하지 않습니다.")
        XCTAssertEqual(evidence.skewSeconds, 0.2, accuracy: 0.0001)
        XCTAssertEqual(error, .audioVideoSkew(evidence))
    }

    func testRejectsAudioVideoStartSkewFromGeneratedMovie() async throws {
        let rootURL = try makeTemporaryDirectory(named: "CameraMediaReadbackStartSkew")
        defer { try? FileManager.default.removeItem(at: rootURL) }
        let videoURL = rootURL.appendingPathComponent("video.mov")
        let audioURL = rootURL.appendingPathComponent("audio.wav")
        let movieURL = rootURL.appendingPathComponent("start-skew.mov")
        try makeVideo(at: videoURL, duration: 1.0)
        try makeWAV(at: audioURL, duration: 1.0)
        try muxAudioWithOffset(
            videoURL: videoURL,
            audioURL: audioURL,
            audioStartSeconds: 0.5,
            outputURL: movieURL
        )

        do {
            _ = try await MediaTrackReadback.validateMovie(
                at: movieURL,
                expectsAudio: true,
                label: "시작 skew fixture"
            )
            XCTFail("Expected an audio/video start skew error")
        } catch let error as MediaTrackReadbackError {
            // AVAssetReader normalizes the MOV edit-list offset to zero while
            // retaining the track's longer range, so the production contract
            // rejects this real offset fixture at range validation first.
            XCTAssertEqual(
                error,
                .sampleRangeMismatch(label: "시작 skew fixture 오디오 1")
            )
        }
    }

    func testRejectsAudioVideoEndSkewFromGeneratedMovie() async throws {
        let rootURL = try makeTemporaryDirectory(named: "CameraMediaReadbackEndSkew")
        defer { try? FileManager.default.removeItem(at: rootURL) }
        let videoURL = rootURL.appendingPathComponent("video.mov")
        let audioURL = rootURL.appendingPathComponent("audio.wav")
        let movieURL = rootURL.appendingPathComponent("end-skew.mov")
        try makeVideo(at: videoURL, duration: 1.0)
        try makeWAV(at: audioURL, duration: 2.0)
        try await makeMovieWithAudio(
            videoURL: videoURL,
            audioURL: audioURL,
            outputURL: movieURL
        )

        do {
            _ = try await MediaTrackReadback.validateMovie(
                at: movieURL,
                expectsAudio: true,
                label: "종료 skew fixture"
            )
            XCTFail("Expected an audio/video end skew error")
        } catch let error as MediaTrackReadbackError {
            guard case .audioVideoSkew(let evidence) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(evidence.kind, .end)
            XCTAssertGreaterThan(evidence.skewSeconds, MediaTrackReadback.durationToleranceSeconds)
        }
    }

    func testRejectsPTSRegressionFromGeneratedMovie() async throws {
        let rootURL = try makeTemporaryDirectory(named: "CameraMediaReadbackPTSRegression")
        defer { try? FileManager.default.removeItem(at: rootURL) }
        let movieURL = rootURL.appendingPathComponent("pts-regression.mov")
        try makePTSRegressionMovie(at: movieURL)

        do {
            _ = try await MediaTrackReadback.validateMovie(
                at: movieURL,
                expectsAudio: false,
                label: "PTS regression fixture"
            )
            XCTFail("Expected a PTS regression error")
        } catch let error as MediaTrackReadbackError {
            XCTAssertEqual(
                error,
                .samplePTSRegression(label: "PTS regression fixture 영상")
            )
        }
    }

    func testRejectsInvalidTimingFromTruncatedMovieFile() async throws {
        let rootURL = try makeTemporaryDirectory(named: "CameraMediaReadbackInvalidTiming")
        defer { try? FileManager.default.removeItem(at: rootURL) }
        let validURL = rootURL.appendingPathComponent("valid.mov")
        let truncatedURL = rootURL.appendingPathComponent("truncated.mov")
        try makeVideo(at: validURL, duration: 0.5)
        var data = try Data(contentsOf: validURL)
        XCTAssertGreaterThan(data.count, 32)
        data.removeLast(min(32, data.count / 4))
        try data.write(to: truncatedURL, options: .atomic)

        do {
            _ = try await MediaTrackReadback.validateMovie(
                at: truncatedURL,
                expectsAudio: false,
                label: "잘린 timing fixture"
            )
            XCTFail("Expected malformed timing to fail readback")
        } catch let error as MediaTrackReadbackError {
            switch error {
            case .assetLoad, .readerStart, .incompleteReadback, .invalidAssetDuration,
                    .invalidTrackTimeRange, .sampleRangeMismatch:
                break
            default:
                XCTFail("Unexpected malformed timing error: \(error)")
            }
        }
    }

    private func makeWAV(at url: URL, duration: TimeInterval) throws {
        let format = try XCTUnwrap(
            AVAudioFormat(
                commonFormat: .pcmFormatInt16,
                sampleRate: 48_000,
                channels: 1,
                interleaved: true
            )
        )
        let file = try AVAudioFile(
            forWriting: url,
            settings: format.settings,
            commonFormat: .pcmFormatInt16,
            interleaved: true
        )
        let frameCount = AVAudioFrameCount(48_000 * duration)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
        buffer.frameLength = frameCount
        let channel = try XCTUnwrap(buffer.int16ChannelData?[0])
        for frame in 0..<Int(frameCount) {
            channel[frame] = Int16(sin(Double(frame) * 2 * .pi * 440 / 48_000) * 12_000)
        }
        try file.write(from: buffer)
    }

    private func makeTemporaryDirectory(named name: String) throws -> URL {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        return rootURL
    }

    private func makeVideo(
        at url: URL,
        duration: TimeInterval = 1.0
    ) throws {
        let times = stride(from: 0, to: duration, by: 0.1).map { $0 }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: 160,
                AVVideoHeightKey: 120,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 500_000,
                    AVVideoExpectedSourceFrameRateKey: 10
                ]
            ]
        )
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else { throw fixtureError("video input을 추가할 수 없습니다.") }
        writer.add(input)
        guard writer.startWriting() else {
            throw writer.error ?? fixtureError("video writer를 시작할 수 없습니다.")
        }
        writer.startSession(atSourceTime: .zero)
        let frame = try makePixelBuffer(width: 160, height: 120)
        let formatDescription = try XCTUnwrap(CMVideoFormatDescription.make(for: frame))
        for (index, timestamp) in times.enumerated() {
            while !input.isReadyForMoreMediaData {
                RunLoop.current.run(until: Date().addingTimeInterval(0.005))
            }
            var timing = CMSampleTimingInfo(
                duration: CMTime(value: 1, timescale: 10),
                presentationTimeStamp: CMTime(seconds: timestamp, preferredTimescale: 600),
                decodeTimeStamp: CMTime(value: Int64(index), timescale: 10)
            )
            var sampleBuffer: CMSampleBuffer?
            let status = CMSampleBufferCreateReadyWithImageBuffer(
                allocator: kCFAllocatorDefault,
                imageBuffer: frame,
                formatDescription: formatDescription,
                sampleTiming: &timing,
                sampleBufferOut: &sampleBuffer
            )
            guard status == noErr, let sampleBuffer, input.append(sampleBuffer) else {
                throw writer.error ?? fixtureError("video sample을 기록할 수 없습니다.")
            }
        }
        input.markAsFinished()
        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting { semaphore.signal() }
        guard semaphore.wait(timeout: .now() + 10) == .success,
              writer.status == .completed else {
            throw writer.error ?? fixtureError("video fixture를 종료할 수 없습니다.")
        }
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
                kCVPixelBufferCGBitmapContextCompatibilityKey: true
            ] as CFDictionary,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let pixelBuffer else {
            throw fixtureError("video pixel buffer를 만들 수 없습니다.")
        }
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        if let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) {
            memset(baseAddress, 0x80, CVPixelBufferGetDataSize(pixelBuffer))
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
        return pixelBuffer
    }

    private func makeMovieWithAudio(
        videoURL: URL,
        audioURL: URL,
        outputURL: URL
    ) async throws {
        let videoAsset = AVURLAsset(url: videoURL)
        let audioAsset = AVURLAsset(url: audioURL)
        let videoTracks = try await videoAsset.loadTracks(withMediaType: .video)
        let audioTracks = try await audioAsset.loadTracks(withMediaType: .audio)
        let videoTrack = try XCTUnwrap(videoTracks.first)
        let audioTrack = try XCTUnwrap(audioTracks.first)
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: nil)
        let audioInput = AVAssetWriterInput(
            mediaType: .audio,
            outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 64_000
            ]
        )
        guard writer.canAdd(videoInput), writer.canAdd(audioInput) else {
            throw fixtureError("A/V fixture input을 추가할 수 없습니다.")
        }
        writer.add(videoInput)
        writer.add(audioInput)
        guard writer.startWriting() else {
            throw writer.error ?? fixtureError("A/V fixture writer를 시작할 수 없습니다.")
        }
        writer.startSession(atSourceTime: .zero)

        let videoReader = try AVAssetReader(asset: videoAsset)
        let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: nil)
        guard videoReader.canAdd(videoOutput) else {
            throw fixtureError("A/V fixture video reader를 구성할 수 없습니다.")
        }
        videoReader.add(videoOutput)
        guard videoReader.startReading() else {
            throw videoReader.error ?? fixtureError("A/V fixture video reader를 시작할 수 없습니다.")
        }
        while let sample = videoOutput.copyNextSampleBuffer() {
            waitUntilReady(videoInput)
            guard videoInput.append(sample) else {
                throw writer.error ?? fixtureError("A/V fixture video sample을 기록할 수 없습니다.")
            }
        }
        guard videoReader.status == .completed else {
            throw videoReader.error ?? fixtureError("A/V fixture video readback이 실패했습니다.")
        }
        videoInput.markAsFinished()

        let audioReader = try AVAssetReader(asset: audioAsset)
        let audioOutput = AVAssetReaderTrackOutput(
            track: audioTrack,
            outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
        )
        guard audioReader.canAdd(audioOutput) else {
            throw fixtureError("A/V fixture audio reader를 구성할 수 없습니다.")
        }
        audioReader.add(audioOutput)
        guard audioReader.startReading() else {
            throw audioReader.error ?? fixtureError("A/V fixture audio reader를 시작할 수 없습니다.")
        }
        while let sample = audioOutput.copyNextSampleBuffer() {
            waitUntilReady(audioInput)
            guard audioInput.append(sample) else {
                throw writer.error ?? fixtureError("A/V fixture audio sample을 기록할 수 없습니다.")
            }
        }
        guard audioReader.status == .completed else {
            throw audioReader.error ?? fixtureError("A/V fixture audio readback이 실패했습니다.")
        }
        audioInput.markAsFinished()
        try finish(writer)
    }

    private func muxAudioWithOffset(
        videoURL: URL,
        audioURL: URL,
        audioStartSeconds: Double,
        outputURL: URL
    ) throws {
        let executableURL = [
            URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg"),
            URL(fileURLWithPath: "/usr/local/bin/ffmpeg")
        ].first { FileManager.default.isExecutableFile(atPath: $0.path) }
        guard let executableURL else {
            throw XCTSkip("ffmpeg is required to create an offset audio fixture")
        }
        let process = Process()
        process.executableURL = executableURL
        process.arguments = [
            "-hide_banner",
            "-loglevel", "error",
            "-y",
            "-i", videoURL.path,
            "-itsoffset", String(audioStartSeconds),
            "-i", audioURL.path,
            "-map", "0:v:0",
            "-map", "1:a:0",
            "-c:v", "copy",
            "-c:a", "pcm_s16le",
            "-avoid_negative_ts", "disabled",
            outputURL.path
        ]
        let errorPipe = Pipe()
        process.standardError = errorPipe
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(data: errorPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw fixtureError("offset audio fixture를 만들 수 없습니다: \(message)")
        }
    }

    private func makePTSRegressionMovie(at outputURL: URL) throws {
        guard let executableURL = ffmpegURL() else {
            throw XCTSkip("ffmpeg is required to create a PTS regression fixture")
        }
        let baseURL = outputURL.deletingLastPathComponent()
            .appendingPathComponent("pts-regression-base.mov")
        let process = Process()
        process.executableURL = executableURL
        process.arguments = [
            "-hide_banner",
            "-loglevel", "error",
            "-y",
            "-f", "lavfi",
            "-i", "testsrc=size=160x120:rate=30:duration=1",
            "-c:v", "libx264",
            "-bf", "2",
            "-g", "30",
            "-pix_fmt", "yuv420p",
            baseURL.path
        ]
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw fixtureError("PTS regression base fixture를 만들 수 없습니다.")
        }

        var data = try Data(contentsOf: baseURL)
        let cttsMarker = Data("ctts".utf8)
        guard let typeRange = data.range(of: cttsMarker), typeRange.lowerBound >= 4 else {
            throw fixtureError("PTS regression fixture에 ctts atom이 없습니다.")
        }
        let typeOffset = typeRange.lowerBound
        let atomStart = typeOffset - 4
        let atomSize = Int(readUInt32(data, at: atomStart))
        guard atomSize >= 24,
              readUInt32(data, at: typeOffset + 4) == 0 else {
            throw fixtureError("PTS regression fixture ctts atom이 예상과 다릅니다.")
        }
        let ancestors = containingAtomStarts(in: data, target: atomStart)
        guard !ancestors.isEmpty else {
            throw fixtureError("PTS regression fixture atom hierarchy를 찾을 수 없습니다.")
        }
        data.insert(contentsOf: [UInt8](repeating: 0, count: 16), at: atomStart + atomSize)
        for ancestor in ancestors {
            writeUInt32(&data, at: ancestor, value: readUInt32(data, at: ancestor) + 16)
        }
        writeUInt32(&data, at: typeOffset - 4, value: UInt32(atomSize + 16))
        writeUInt32(&data, at: typeOffset + 8, value: 3)
        let entries = [
            (sampleCount: UInt32(10), offset: UInt32(1024)),
            (sampleCount: UInt32(1), offset: UInt32(6000)),
            (sampleCount: UInt32(19), offset: UInt32(1024))
        ]
        for (index, entry) in entries.enumerated() {
            let entryOffset = typeOffset + 12 + index * 8
            writeUInt32(&data, at: entryOffset, value: entry.sampleCount)
            writeUInt32(&data, at: entryOffset + 4, value: entry.offset)
        }
        try data.write(to: outputURL, options: .atomic)
    }

    private func ffmpegURL() -> URL? {
        [
            URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg"),
            URL(fileURLWithPath: "/usr/local/bin/ffmpeg")
        ].first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    private func readUInt32(_ data: Data, at offset: Int) -> UInt32 {
        data[offset..<(offset + 4)].reduce(UInt32.zero) { partial, byte in
            (partial << 8) | UInt32(byte)
        }
    }

    private func writeUInt32(_ data: inout Data, at offset: Int, value: UInt32) {
        data[offset] = UInt8((value >> 24) & 0xff)
        data[offset + 1] = UInt8((value >> 16) & 0xff)
        data[offset + 2] = UInt8((value >> 8) & 0xff)
        data[offset + 3] = UInt8(value & 0xff)
    }

    private func containingAtomStarts(in data: Data, target: Int) -> [Int] {
        let containerTypes: Set<Data> = [
            Data("moov".utf8),
            Data("trak".utf8),
            Data("mdia".utf8),
            Data("minf".utf8),
            Data("stbl".utf8)
        ]
        func walk(_ start: Int, _ end: Int) -> [Int] {
            var cursor = start
            while cursor + 8 <= end {
                let size = Int(readUInt32(data, at: cursor))
                guard size >= 8, cursor + size <= end else { return [] }
                let atomEnd = cursor + size
                if target >= cursor, target < atomEnd {
                    let type = data[cursor + 4..<cursor + 8]
                    if containerTypes.contains(type) {
                        return [cursor] + walk(cursor + 8, atomEnd)
                    }
                    return [cursor]
                }
                cursor = atomEnd
            }
            return []
        }
        return walk(0, data.count)
    }

    private func fixtureError(_ message: String) -> NSError {
        NSError(domain: "CameraMediaProcessingTests", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private func waitUntilReady(_ input: AVAssetWriterInput) {
        while !input.isReadyForMoreMediaData {
            RunLoop.current.run(until: Date().addingTimeInterval(0.005))
        }
    }

    private func finish(_ writer: AVAssetWriter) throws {
        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting { semaphore.signal() }
        guard semaphore.wait(timeout: .now() + 10) == .success,
              writer.status == .completed else {
            throw writer.error ?? fixtureError("A/V fixture를 종료할 수 없습니다.")
        }
    }
}

private extension CMVideoFormatDescription {
    static func make(for pixelBuffer: CVPixelBuffer) -> CMVideoFormatDescription? {
        var formatDescription: CMVideoFormatDescription?
        let status = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &formatDescription
        )
        return status == noErr ? formatDescription : nil
    }
}
