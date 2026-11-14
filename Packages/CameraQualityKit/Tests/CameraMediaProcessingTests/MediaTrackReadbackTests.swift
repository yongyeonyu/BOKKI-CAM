@preconcurrency import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import XCTest
@testable import CameraMediaProcessing

final class MediaTrackReadbackTests: XCTestCase {
    private struct VideoSampleTimelineSummary: CustomStringConvertible {
        let sampleCount: Int
        let maximumDistinctPTSIntervalSeconds: Double
        let maximumSampleHoldSeconds: Double
        let longestHoldStartSeconds: Double

        var description: String {
            "samples=\(sampleCount), maxDistinctPTSInterval=\(maximumDistinctPTSIntervalSeconds), " +
                "maxHold=\(maximumSampleHoldSeconds) at PTS \(longestHoldStartSeconds)"
        }
    }

    // REVTOP1027: the three `*_recording_track_readback` events read these exact keys.
    func testTimelineDiagnosticFieldsFormatSharedKeys() {
        let readback = MovieTrackReadback(
            durationSeconds: 1,
            video: MediaSampleTimeline(
                sampleCount: 30, firstPresentationSeconds: 0.1, minimumPresentationSeconds: 0.1,
                lastPresentationSeconds: 0.966, maximumEndSeconds: 1, maximumRegressionSeconds: 0.002
            ),
            audio: [MediaSampleTimeline(
                sampleCount: 48_000, firstPresentationSeconds: 0.2, minimumPresentationSeconds: 0.2,
                lastPresentationSeconds: 0.99, maximumEndSeconds: 1.2, maximumRegressionSeconds: 0
            )]
        )
        XCTAssertEqual(readback.timelineDiagnosticFields, [
            "duration_seconds": "1.0",
            "video_sample_count": "30",
            "audio_sample_count": "48000",
            "audio_track_count": "1",
            "video_start_seconds": "0.100000",
            "video_last_pts_seconds": "0.966000",
            "video_end_seconds": "1.000000",
            "video_max_pts_regression_ms": "2.000",
            "audio_start_seconds": "0.200000",
            "audio_end_seconds": "1.200000",
            "audio_video_start_skew_ms": "100.000"
        ])

        let silent = MovieTrackReadback(durationSeconds: 1, video: readback.video, audio: [])
        XCTAssertEqual(silent.timelineDiagnosticFields["audio_start_seconds"], "none")
        XCTAssertEqual(silent.timelineDiagnosticFields["audio_end_seconds"], "none")
        XCTAssertEqual(silent.timelineDiagnosticFields["audio_video_start_skew_ms"], "none")
    }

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

    /// AUDIT1113 (C3): a take recorded without sound because the microphone was declined passes the
    /// readback the services run (they pass `expectsAudio: false` for a planned silent take); the same
    /// movie still fails when sound was required.
    func testPlannedSilentTakeWithoutAudioTrackPassesReadback() async throws {
        let rootURL = try makeTemporaryDirectory(named: "CameraMediaReadbackPlannedSilent")
        defer { try? FileManager.default.removeItem(at: rootURL) }
        let movieURL = rootURL.appendingPathComponent("silent.mov")
        try makeVideo(at: movieURL, duration: 1.0)

        let readback = try await MediaTrackReadback.validateMovie(
            at: movieURL, expectsAudio: false, label: "silent take")
        XCTAssertEqual(readback.audio.count, 0)
        XCTAssertGreaterThan(readback.video.sampleCount, 0)
        do {
            _ = try await MediaTrackReadback.validateMovie(at: movieURL, expectsAudio: true, label: "silent take")
            XCTFail("A take that required sound must fail without an audio track")
        } catch let error as MediaTrackReadbackError {
            XCTAssertEqual(error, .missingTrack(kind: .audio, label: "silent take"))
        }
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

        XCTAssertEqual(error.localizedDescription, "The 테스트 MOV audio and video start PTS do not match.")
        XCTAssertEqual(evidence.skewSeconds, 0.2, accuracy: 0.0001)
        XCTAssertEqual(error, .audioVideoSkew(evidence))
    }

    /// LATEAUDIO1114: audio that starts half a second after the picture is rejected by the strict rule and accepted
    /// by a caller that allows late audio (the single-camera save does).
    func testLateAudioStartIsAcceptedOnlyWithAnAllowance() async throws {
        let rootURL = try makeTemporaryDirectory(named: "CameraMediaReadbackLateAudio")
        defer { try? FileManager.default.removeItem(at: rootURL) }
        let videoURL = rootURL.appendingPathComponent("video.mov")
        let audioURL = rootURL.appendingPathComponent("audio.wav")
        let movieURL = rootURL.appendingPathComponent("late-audio.mov")
        try makeVideo(at: videoURL, duration: 1.0)
        try makeWAV(at: audioURL, duration: 0.5)
        try muxAudioWithOffset(videoURL: videoURL, audioURL: audioURL, audioStartSeconds: 0.5, outputURL: movieURL)
        do {
            _ = try await MediaTrackReadback.validateMovie(at: movieURL, expectsAudio: true, label: "late audio")
            XCTFail("The strict rule rejects late audio")
        } catch is MediaTrackReadbackError {}
        let accepted = try await MediaTrackReadback.validateMovie(
            at: movieURL, expectsAudio: true, label: "late audio", lateAudioStartAllowanceSeconds: 1.5)
        XCTAssertEqual(accepted.audio.count, 1)
        do {
            _ = try await MediaTrackReadback.validateMovie(
                at: movieURL, expectsAudio: true, label: "late audio", lateAudioStartAllowanceSeconds: 0.2)
            XCTFail("An allowance shorter than the delay still rejects")
        } catch is MediaTrackReadbackError {}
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
            guard case .sampleRangeMismatch(let label, let detail) = error else {
                return XCTFail("Expected a range mismatch, got \(error)")
            }
            XCTAssertEqual(label, "시작 skew fixture audio 1")
            XCTAssertTrue(detail.contains("track_end="), "the log detail carries the measured ends")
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

    func testOptInForwardGapReadbackAcceptsStationaryContinuousVideo() async throws {
        let rootURL = try makeTemporaryDirectory(named: "CameraMediaReadbackStationaryContinuous")
        defer { try? FileManager.default.removeItem(at: rootURL) }
        let videoURL = rootURL.appendingPathComponent("video.mov")
        let audioURL = rootURL.appendingPathComponent("audio.wav")
        let movieURL = rootURL.appendingPathComponent("continuous-stationary.mov")
        let timestamps = (0..<60).map { Double($0) / 10 }
        try makeVideo(at: videoURL, timestamps: timestamps, sampleDuration: 0.1)
        try makeWAV(at: audioURL, duration: 6.0)
        try await makeMovieWithAudio(videoURL: videoURL, audioURL: audioURL, outputURL: movieURL)

        let readback = try await MediaTrackReadback.validateMovie(
            at: movieURL,
            expectsAudio: true,
            label: "정지 픽셀 연속 영상",
            maximumVideoForwardPTSGapSeconds: 1.0
        )

        XCTAssertEqual(readback.video.maximumEndSeconds, readback.lastAudioEndSeconds ?? -1, accuracy: 0.05)
        XCTAssertEqual(
            MediaTrackReadback.maximumForwardPTSGapSeconds(
                for: timestamps.map { (startSeconds: $0, endSeconds: $0 + 0.1) }
            ),
            0.1,
            accuracy: 0.000_001
        )
    }

    func testOptInForwardGapReadbackRejectsInternalVideoHoleWithMatchingAudioEnd() async throws {
        let rootURL = try makeTemporaryDirectory(named: "CameraMediaReadbackInternalVideoGap")
        defer { try? FileManager.default.removeItem(at: rootURL) }
        let videoURL = rootURL.appendingPathComponent("video.mov")
        let audioURL = rootURL.appendingPathComponent("audio.wav")
        let movieURL = rootURL.appendingPathComponent("internal-video-gap.mov")
        let timestamps = (Array(0..<20) + Array(50..<60)).map { Double($0) / 10 }
        try makeVideo(at: videoURL, timestamps: timestamps, sampleDuration: 0.1)
        try makeWAV(at: audioURL, duration: 6.0)
        try await makeMovieWithAudio(videoURL: videoURL, audioURL: audioURL, outputURL: movieURL)
        let encodedVideoSummary = try await videoSampleTimelineSummary(at: movieURL)
        print("Internal video-gap fixture encoded video: \(encodedVideoSummary)")
        XCTAssertEqual(encodedVideoSummary.sampleCount, timestamps.count)
        XCTAssertEqual(encodedVideoSummary.maximumDistinctPTSIntervalSeconds, 3.1, accuracy: 0.05)
        XCTAssertEqual(encodedVideoSummary.maximumSampleHoldSeconds, 3.1, accuracy: 0.05)
        XCTAssertEqual(encodedVideoSummary.longestHoldStartSeconds, 1.9, accuracy: 0.05)

        // Legacy callers keep the prior behavior; the new opt-in contract
        // rejects the same valid A/V container because its held frame and PTS
        // interval are 3.1 seconds despite matching audio/video track ends.
        let legacyReadback = try await MediaTrackReadback.validateMovie(
            at: movieURL,
            expectsAudio: true,
            label: "legacy gap fixture"
        )
        XCTAssertEqual(
            legacyReadback.video.maximumEndSeconds,
            legacyReadback.lastAudioEndSeconds ?? -1,
            accuracy: 0.05
        )

        do {
            _ = try await MediaTrackReadback.validateMovie(
                at: movieURL,
                expectsAudio: true,
                label: "내부 video gap fixture",
                maximumVideoForwardPTSGapSeconds: 1.0
            )
            XCTFail("Expected the opt-in video PTS gap validation to fail")
        } catch let error as MediaTrackReadbackError {
            guard case .videoForwardPTSGap(let label, let gapSeconds, let maximumAllowedSeconds) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(label, "내부 video gap fixture video")
            XCTAssertEqual(gapSeconds, 3.1, accuracy: 0.05)
            XCTAssertEqual(maximumAllowedSeconds, 1.0, accuracy: 0.000_001)
        }
    }

    func testForwardGapCalculationUsesPresentationOrderAndSampleDuration() {
        let reorderedContiguousIntervals: [(startSeconds: Double, endSeconds: Double)] = [
            (0.2, 0.3), (0.0, 0.1), (0.1, 0.2)
        ]
        let longDurationFrameIntervals: [(startSeconds: Double, endSeconds: Double)] = [
            (0.0, 3.0), (0.1, 0.2)
        ]

        XCTAssertEqual(
            MediaTrackReadback.maximumForwardPTSGapSeconds(for: reorderedContiguousIntervals),
            0.1,
            accuracy: 0.000_001
        )
        XCTAssertEqual(
            MediaTrackReadback.maximumForwardPTSGapSeconds(for: longDurationFrameIntervals),
            3.0,
            accuracy: 0.000_001
        )
        XCTAssertEqual(
            MediaTrackReadback.maximumForwardPTSGapSeconds(for: [(1.0, 1.0), (1.0, 1.0)]),
            0,
            accuracy: 0.000_001
        )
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
                .samplePTSRegression(label: "PTS regression fixture video")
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
        try makeVideo(at: url, timestamps: times, sampleDuration: 0.1)
    }

    private func makeVideo(
        at url: URL,
        timestamps: [Double],
        sampleDuration: TimeInterval
    ) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: 160,
                AVVideoHeightKey: 120,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 500_000,
                    AVVideoExpectedSourceFrameRateKey: 10,
                    AVVideoAllowFrameReorderingKey: false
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
        for timestamp in timestamps {
            try waitUntilAnyInputReady([input], writer: writer, context: "video fixture")
            var timing = CMSampleTimingInfo(
                duration: CMTime(seconds: sampleDuration, preferredTimescale: 600),
                presentationTimeStamp: CMTime(seconds: timestamp, preferredTimescale: 600),
                decodeTimeStamp: .invalid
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

    private func videoSampleTimelineSummary(at url: URL) async throws -> VideoSampleTimelineSummary {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        guard reader.canAdd(output) else {
            throw fixtureError("encoded video sample diagnostics reader를 구성할 수 없습니다.")
        }
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error ?? fixtureError("encoded video sample diagnostics reader를 시작할 수 없습니다.")
        }

        var samples: [(presentationSeconds: Double, holdSeconds: Double)] = []
        while let sample = output.copyNextSampleBuffer() {
            guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
            let presentationTime = CMSampleBufferGetOutputPresentationTimeStamp(sample)
            guard presentationTime.isNumeric, presentationTime.seconds.isFinite else {
                throw fixtureError("encoded video sample diagnostics에서 output PTS가 유효하지 않습니다.")
            }
            let duration = CMSampleBufferGetOutputDuration(sample)
            let holdSeconds = duration.isNumeric && duration.seconds.isFinite
                ? max(0, duration.seconds)
                : 0
            samples.append((presentationTime.seconds, holdSeconds))
        }
        guard reader.status == .completed else {
            throw reader.error ?? fixtureError(
                "encoded video sample diagnostics reader가 완료 전에 종료됐습니다 (\(reader.status.rawValue))."
            )
        }
        let ordered = samples.sorted { $0.presentationSeconds < $1.presentationSeconds }
        var maximumDistinctPTSInterval = 0.0
        var previousDistinctPTS: Double?
        for sample in ordered {
            if let previousDistinctPTS, sample.presentationSeconds > previousDistinctPTS {
                maximumDistinctPTSInterval = max(
                    maximumDistinctPTSInterval,
                    sample.presentationSeconds - previousDistinctPTS
                )
            }
            if previousDistinctPTS.map({ sample.presentationSeconds > $0 }) ?? true {
                previousDistinctPTS = sample.presentationSeconds
            }
        }
        let longestHold = ordered.max { $0.holdSeconds < $1.holdSeconds }
        return VideoSampleTimelineSummary(
            sampleCount: samples.count,
            maximumDistinctPTSIntervalSeconds: maximumDistinctPTSInterval,
            maximumSampleHoldSeconds: longestHold?.holdSeconds ?? 0,
            longestHoldStartSeconds: longestHold?.presentationSeconds ?? 0
        )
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
        let videoTrackFormats = try await videoTrack.load(.formatDescriptions)
        let videoReader = try AVAssetReader(asset: videoAsset)
        let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: nil)
        guard videoReader.canAdd(videoOutput) else {
            throw fixtureError("A/V fixture video reader를 구성할 수 없습니다.")
        }
        videoReader.add(videoOutput)
        guard videoReader.startReading() else {
            throw videoReader.error ?? fixtureError("A/V fixture video reader를 시작할 수 없습니다.")
        }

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

        var videoSampleDiagnostics: [String] = []
        var nextVideo = try nextSample(
            from: videoOutput,
            reader: videoReader,
            diagnostics: &videoSampleDiagnostics,
            context: "A/V fixture video"
        )
        let videoFormat = nextVideo.flatMap { CMSampleBufferGetFormatDescription($0) }
            ?? videoTrackFormats.first
        guard let videoFormat else {
            throw fixtureError(
                "A/V fixture에 압축 video format hint가 없습니다. " +
                    "trackFormats=\(formatDescriptionSummary(videoTrackFormats)); " +
                    "samples=\(videoSampleDiagnostics.joined(separator: "; "))"
            )
        }
        guard nextVideo != nil else {
            throw fixtureError(
                "A/V fixture video reader에서 실제 미디어 sample이 없습니다. " +
                    "trackFormats=\(formatDescriptionSummary(videoTrackFormats)); " +
                    "samples=\(videoSampleDiagnostics.joined(separator: "; "))"
            )
        }
        var audioSampleDiagnostics: [String] = []
        var nextAudio = try nextSample(
            from: audioOutput,
            reader: audioReader,
            diagnostics: &audioSampleDiagnostics,
            context: "A/V fixture audio"
        )
        guard nextAudio != nil else {
            throw fixtureError(
                "A/V fixture audio sample이 없습니다. " +
                    "samples=\(audioSampleDiagnostics.joined(separator: "; "))"
            )
        }

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
        let videoInput = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: nil,
            sourceFormatHint: videoFormat
        )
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

        while nextVideo != nil || nextAudio != nil {
            guard writer.status == .writing else {
                throw writer.error ?? fixtureError("A/V fixture writer 상태가 writing이 아닙니다 (\(writer.status.rawValue)).")
            }
            let videoReady = nextVideo != nil && videoInput.isReadyForMoreMediaData
            let audioReady = nextAudio != nil && audioInput.isReadyForMoreMediaData
            if !videoReady && !audioReady {
                var activeInputs: [AVAssetWriterInput] = []
                if nextVideo != nil { activeInputs.append(videoInput) }
                if nextAudio != nil { activeInputs.append(audioInput) }
                try waitUntilAnyInputReady(activeInputs, writer: writer,
                                           context: "A/V fixture")
                continue
            }

            let useVideo: Bool
            if videoReady && audioReady, let video = nextVideo, let audio = nextAudio {
                let videoPTS = try samplePresentationTime(video, context: "A/V fixture video")
                let audioPTS = try samplePresentationTime(audio, context: "A/V fixture audio")
                useVideo = videoPTS <= audioPTS
            } else {
                // A blocked earlier track must not starve the other ready input.
                useVideo = videoReady
            }

            if useVideo, let sample = nextVideo {
                guard videoInput.append(sample) else {
                    throw writer.error ?? fixtureError("A/V fixture video sample을 기록할 수 없습니다.")
                }
                var diagnostics: [String] = []
                nextVideo = try nextSample(
                    from: videoOutput,
                    reader: videoReader,
                    input: videoInput,
                    diagnostics: &diagnostics,
                    context: "A/V fixture video"
                )
            } else if let sample = nextAudio {
                guard audioInput.append(sample) else {
                    throw writer.error ?? fixtureError("A/V fixture audio sample을 기록할 수 없습니다.")
                }
                var diagnostics: [String] = []
                nextAudio = try nextSample(
                    from: audioOutput,
                    reader: audioReader,
                    input: audioInput,
                    diagnostics: &diagnostics,
                    context: "A/V fixture audio"
                )
            }
        }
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

    private func waitUntilAnyInputReady(
        _ inputs: [AVAssetWriterInput],
        writer: AVAssetWriter,
        context: String,
        timeout: TimeInterval = 10
    ) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !inputs.contains(where: \.isReadyForMoreMediaData) {
            guard writer.status == .writing else {
                throw writer.error ?? fixtureError("\(context) writer가 writing 상태가 아닙니다 (\(writer.status.rawValue)).")
            }
            guard Date() < deadline else {
                throw writer.error ?? fixtureError("\(context) writer readiness 대기가 \(timeout)초를 넘었습니다.")
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.005))
        }
        guard writer.status == .writing else {
            throw writer.error ?? fixtureError("\(context) append 전 writer가 writing 상태가 아닙니다 (\(writer.status.rawValue)).")
        }
    }

    private func nextSample(
        from output: AVAssetReaderTrackOutput,
        reader: AVAssetReader,
        input: AVAssetWriterInput? = nil,
        diagnostics: inout [String],
        context: String
    ) throws -> CMSampleBuffer? {
        var emptySampleCount = 0
        while let sample = output.copyNextSampleBuffer() {
            let summary = sampleSummary(sample)
            if diagnostics.isEmpty {
                diagnostics.append("firstObserved=\(summary)")
            }
            guard CMSampleBufferGetNumSamples(sample) > 0 else {
                emptySampleCount += 1
                continue
            }
            diagnostics.append("firstMedia=\(summary)")
            if emptySampleCount > 0 {
                diagnostics.append("emptySamplesSkipped=\(emptySampleCount)")
            }
            return sample
        }
        guard reader.status == .completed else {
            throw reader.error ?? fixtureError("\(context) reader가 완료 전에 종료됐습니다 (\(reader.status.rawValue)).")
        }
        if emptySampleCount > 0 {
            diagnostics.append("emptySamplesSkippedBeforeEOF=\(emptySampleCount)")
        }
        input?.markAsFinished()
        return nil
    }

    private func sampleSummary(_ sample: CMSampleBuffer) -> String {
        let formatDescription = CMSampleBufferGetFormatDescription(sample)
        let format = formatDescription.map {
            "0x\(String(CMFormatDescriptionGetMediaSubType($0), radix: 16))"
        } ?? "nil"
        return "count=\(CMSampleBufferGetNumSamples(sample)), " +
            "PTS=\(timeSummary(CMSampleBufferGetPresentationTimeStamp(sample))), " +
            "outputPTS=\(timeSummary(CMSampleBufferGetOutputPresentationTimeStamp(sample))), " +
            "DTS=\(timeSummary(CMSampleBufferGetDecodeTimeStamp(sample))), " +
            "format=\(format)"
    }

    private func timeSummary(_ time: CMTime) -> String {
        guard time.isNumeric else { return "invalid" }
        return String(format: "%.6f", time.seconds)
    }

    private func formatDescriptionSummary(_ descriptions: [CMFormatDescription]) -> String {
        guard !descriptions.isEmpty else { return "[]" }
        return "[" + descriptions.map {
            "0x\(String(CMFormatDescriptionGetMediaSubType($0), radix: 16))"
        }.joined(separator: ", ") + "]"
    }

    private func samplePresentationTime(_ sample: CMSampleBuffer, context: String) throws -> CMTime {
        let outputPTS = CMSampleBufferGetOutputPresentationTimeStamp(sample)
        if outputPTS.isNumeric { return outputPTS }
        let presentationPTS = CMSampleBufferGetPresentationTimeStamp(sample)
        guard presentationPTS.isNumeric else {
            throw fixtureError("\(context) sample PTS가 유효하지 않습니다.")
        }
        return presentationPTS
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
