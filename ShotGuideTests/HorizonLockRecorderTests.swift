@preconcurrency import AVFoundation
import AudioToolbox
import CameraCore
import CoreMedia
import CoreVideo
import Foundation
import XCTest
@testable import ShotGuide

final class HorizonLockRecorderTests: XCTestCase {
    func testCROPBOX001WriterAspectCropIsCenterOnlyAcrossRotations() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        for forceLandscape in [false, true] {
            for degrees in [0.0, 90.0, -90.0, 180.0] {
                let url = directory.appendingPathComponent("writer-crop-\(forceLandscape)-\(degrees).mov")
                let transform = CGAffineTransform(rotationAngle: degrees * .pi / 180)
                let recorder = try HorizonLockRecorder(
                    outputURL: url,
                    videoSettings: [
                        AVVideoCodecKey: AVVideoCodecType.h264,
                        AVVideoWidthKey: 1_920,
                        AVVideoHeightKey: 1_080
                    ],
                    metadata: [],
                    includeAudio: false,
                    trackTransform: transform,
                    finalDisplayAspectRatio: 4.0 / 3.0,
                    forceLandscape: forceLandscape
                )
                let buffer = try makeAspectCropPatternPixelBuffer(width: 384, height: 216)
                for index in 0..<12 {
                    recorder.appendVideo(try makeVideoSample(
                        pixelBuffer: buffer,
                        presentationTimeStamp: CMTime(value: Int64(index), timescale: 30)
                    ))
                }
                _ = try await recorder.finish()
                XCTAssertTrue(recorder.didApplyFinalAspectCrop)

                let asset = AVURLAsset(url: url)
                let tracks = try await asset.loadTracks(withMediaType: .video)
                let track = try XCTUnwrap(tracks.first)
                let frameRate = try await track.load(.nominalFrameRate)
                XCTAssertEqual(frameRate, 30, accuracy: 1)
                let reader = try AVAssetReader(asset: asset)
                let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
                ])
                reader.add(output)
                XCTAssertTrue(reader.startReading())
                var decodedFrames = 0
                while let sample = output.copyNextSampleBuffer() {
                    let pixel = try XCTUnwrap(CMSampleBufferGetImageBuffer(sample))
                    let expected = forceLandscape && (degrees == 90.0 || degrees == -90.0)
                        ? CGSize(width: 162, height: 216)
                        : CGSize(width: 288, height: 216)
                    XCTAssertEqual(CVPixelBufferGetWidth(pixel), Int(expected.width))
                    XCTAssertEqual(CVPixelBufferGetHeight(pixel), Int(expected.height))
                    assertGreenPixel(atX: 1, y: 1, in: pixel, file: #filePath, line: #line)
                    assertGreenPixel(
                        atX: CVPixelBufferGetWidth(pixel) - 2,
                        y: CVPixelBufferGetHeight(pixel) - 2,
                        in: pixel,
                        file: #filePath,
                        line: #line
                    )
                    decodedFrames += 1
                }
                XCTAssertEqual(reader.status, .completed)
                XCTAssertEqual(decodedFrames, 12)
            }
        }
    }

    func testHZBLACK001AspectCropKeepsRotatedRecordedPixels() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        for degrees in [0.0, 90.0, -90.0, 180.0] {
            let url = directory.appendingPathComponent("rotation-\(degrees).mov")
            let recorder = try HorizonLockRecorder(outputURL: url,
                videoSettings: [AVVideoCodecKey: AVVideoCodecType.h264], metadata: [],
                includeAudio: false, trackTransform: CGAffineTransform(rotationAngle: degrees * .pi / 180))
            let buffer = try makePixelBuffer(width: 192, height: 108)
            for index in 0..<12 {
                recorder.appendVideo(try makeVideoSample(pixelBuffer: buffer,
                    presentationTimeStamp: CMTime(value: Int64(index), timescale: 30)))
            }
            _ = try await recorder.finish()
            let cropped = try await CameraCaptureService.applyVideoAspectCropIfNeeded(at: url, aspect: .fourByThree)
            let asset = AVURLAsset(url: cropped)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(tracks.first)
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track,
                outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            reader.add(output)
            XCTAssertTrue(reader.startReading())
            var count = 0
            while let sample = output.copyNextSampleBuffer() {
                let pixel = try XCTUnwrap(CMSampleBufferGetImageBuffer(sample))
                CVPixelBufferLockBaseAddress(pixel, .readOnly)
                let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(pixel)).assumingMemoryBound(to: UInt8.self)
                let offset = CVPixelBufferGetHeight(pixel) / 2 * CVPixelBufferGetBytesPerRow(pixel)
                    + CVPixelBufferGetWidth(pixel) / 2 * 4
                XCTAssertGreaterThan(Int(base[offset + 2]), 100, "Black crop at \(degrees) degrees")
                CVPixelBufferUnlockBaseAddress(pixel, .readOnly)
                count += 1
            }
            XCTAssertEqual(reader.status, .completed)
            XCTAssertEqual(count, 12)
        }
    }

    func testALLTMP0001PortraitAspectCropPreserves60FPS() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("portrait60.mov")
        let recorder = try HorizonLockRecorder(outputURL: url,
            videoSettings: [AVVideoCodecKey: AVVideoCodecType.hevc], metadata: [],
            includeAudio: false, trackTransform: CGAffineTransform(rotationAngle: .pi / 2))
        let buffer = try makePixelBuffer(width: 3840, height: 2160)
        for index in 0..<60 {
            recorder.appendVideo(try makeVideoSample(pixelBuffer: buffer,
                presentationTimeStamp: CMTime(value: Int64(index), timescale: 60)))
            try await Task.sleep(for: .milliseconds(17))
        }
        _ = try await recorder.finish()
        let original = AVURLAsset(url: url)
        let beforeTracks = try await original.loadTracks(withMediaType: .video)
        let beforeTrack = try XCTUnwrap(beforeTracks.first)
        let beforeFPS = try await beforeTrack.load(.nominalFrameRate)
        let beforeDuration = try await original.load(.duration)
        XCTAssertGreaterThan(beforeFPS, 58)
        let cropped = try await CameraCaptureService.applyVideoAspectCropIfNeeded(at: url, aspect: .fourByThree)
        let result = AVURLAsset(url: cropped)
        let afterTracks = try await result.loadTracks(withMediaType: .video)
        let afterTrack = try XCTUnwrap(afterTracks.first)
        let afterFPS = try await afterTrack.load(.nominalFrameRate)
        let afterDuration = try await result.load(.duration)
        XCTAssertEqual(afterFPS, beforeFPS, accuracy: 1)
        XCTAssertEqual(afterDuration.seconds, beforeDuration.seconds, accuracy: 0.04)
        let size = try await afterTrack.load(.naturalSize)
        XCTAssertEqual(size.width, 2160)
        XCTAssertEqual(size.height, 2880)
    }

    func testPRTLAN0001LandscapeCropPreservesPixelsWithoutUpscale() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        for degrees in [0.0, 90.0, -90.0, 180.0] {
            let url = directory.appendingPathComponent("rotation-\(degrees).mov")
            let recorder = try HorizonLockRecorder(outputURL: url,
                videoSettings: [AVVideoCodecKey: AVVideoCodecType.h264], metadata: [],
                includeAudio: false, trackTransform: CGAffineTransform(rotationAngle: degrees * .pi / 180))
            let buffer = try makePixelBuffer(width: 192, height: 108)
            for index in 0..<12 {
                recorder.appendVideo(try makeVideoSample(pixelBuffer: buffer,
                    presentationTimeStamp: CMTime(value: Int64(index), timescale: 30)))
            }
            _ = try await recorder.finish()
            let cropped = try await CameraCaptureService.applyVideoAspectCropIfNeeded(at: url, aspect: .fourByThree, forceLandscape: true)
            let asset = AVURLAsset(url: cropped)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(tracks.first)
            let dimensions = try await track.load(.naturalSize)
            XCTAssertEqual(dimensions, degrees == 90 || degrees == -90
                ? CGSize(width: 108, height: 80) : CGSize(width: 144, height: 108))
            XCTAssertGreaterThan(dimensions.width, dimensions.height)
            XCTAssertLessThanOrEqual(dimensions.width, degrees == 90 || degrees == -90 ? 108 : 192)
            XCTAssertEqual(dimensions.width / dimensions.height, 4.0 / 3.0, accuracy: 0.025)
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track,
                outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            reader.add(output)
            XCTAssertTrue(reader.startReading())
            var count = 0
            while let sample = output.copyNextSampleBuffer() {
                let pixel = try XCTUnwrap(CMSampleBufferGetImageBuffer(sample))
                CVPixelBufferLockBaseAddress(pixel, .readOnly)
                let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(pixel)).assumingMemoryBound(to: UInt8.self)
                let offset = CVPixelBufferGetHeight(pixel) / 2 * CVPixelBufferGetBytesPerRow(pixel)
                    + CVPixelBufferGetWidth(pixel) / 2 * 4
                XCTAssertGreaterThan(Int(base[offset + 2]), 100, "Black crop at \(degrees) degrees")
                CVPixelBufferUnlockBaseAddress(pixel, .readOnly)
                count += 1
            }
            XCTAssertEqual(reader.status, .completed)
            XCTAssertEqual(count, 12)
        }
    }

    func testCROPBOX001NearMatchingAspectStillSavesTheDisplayedPixelDimensions() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("near-four-thirds.mov")
        let recorder = try HorizonLockRecorder(outputURL: url,
            videoSettings: [AVVideoCodecKey: AVVideoCodecType.h264], metadata: [], includeAudio: false)
        let buffer = try makePixelBuffer(width: 384, height: 290)
        for index in 0..<12 {
            recorder.appendVideo(try makeVideoSample(pixelBuffer: buffer,
                presentationTimeStamp: CMTime(value: Int64(index), timescale: 30)))
        }
        _ = try await recorder.finish()
        let cropped = try await CameraCaptureService.applyVideoAspectCropIfNeeded(
            at: url, aspect: .fourByThree, forceLandscape: true)
        let tracks = try await AVURLAsset(url: cropped).loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let size = try await track.load(.naturalSize)
        XCTAssertEqual(size, CGSize(width: 384, height: 288))
    }

    func testVIDHZ913A1IncludeAudioOffUsesProcessedCropDimensionsWithoutUpscale() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("video-only.mov")
        let recorder = try HorizonLockRecorder(
            outputURL: url,
            videoSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: 320,
                AVVideoHeightKey: 240
            ],
            metadata: [],
            includeAudio: false
        )
        let outputDimensions = HorizonLockGeometry.outputDimensions(
            width: 160,
            height: 120,
            maximumCorrectionDegrees: HorizonLockMode.lock360.fixedCropMaximumDegrees
        )
        let pixelBuffer = try makePixelBuffer(
            width: outputDimensions.width,
            height: outputDimensions.height
        )
        recorder.appendVideo(try makeVideoSample(
            pixelBuffer: pixelBuffer,
            presentationTimeStamp: .zero
        ))

        _ = try await recorder.finish()
        let asset = AVURLAsset(url: url)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let videoTrack = try XCTUnwrap(videoTracks.first)
        let naturalSize = try await videoTrack.load(.naturalSize)
        XCTAssertEqual(naturalSize.width, CGFloat(outputDimensions.width), accuracy: 1)
        XCTAssertEqual(naturalSize.height, CGFloat(outputDimensions.height), accuracy: 1)
        XCTAssertTrue(audioTracks.isEmpty)
        XCTAssertEqual(recorder.readback.writtenVideoFrames, 1)
    }

    // AUDIT1113 (A4): a take with video but no audio (microphone route died) is a saved, silent take.
    func testAUDIT1113IncludeAudioOnWithoutAudioSavesSilentTake() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("missing-audio.mov")
        let recorder = try HorizonLockRecorder(
            outputURL: url,
            videoSettings: [AVVideoCodecKey: AVVideoCodecType.h264],
            metadata: [],
            includeAudio: true
        )
        let pixelBuffer = try makePixelBuffer(width: 160, height: 120)
        recorder.appendVideo(try makeVideoSample(
            pixelBuffer: pixelBuffer,
            presentationTimeStamp: .zero
        ))

        let finished = try await recorder.finish()
        XCTAssertEqual(finished, url)
        XCTAssertTrue(recorder.finishedWithoutAudio)
        let asset = AVURLAsset(url: finished)
        let isPlayable = try await asset.load(.isPlayable)
        XCTAssertTrue(isPlayable)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(videoTracks.count, 1)
    }

    func testRVWAP1015AHorizonVideoBudgetFailsInsteadOfReportingDroppedFramesAsSuccess() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("bounded-video.mov")
        let recorder = try HorizonLockRecorder(outputURL: url,
            videoSettings: [AVVideoCodecKey: AVVideoCodecType.h264], metadata: [],
            includeAudio: false, maximumPendingVideoBytes: 1)
        let pixel = try makePixelBuffer(width: 160, height: 120)
        recorder.appendVideo(try makeVideoSample(pixelBuffer: pixel, presentationTimeStamp: .zero))
        do {
            _ = try await recorder.finish()
            XCTFail("A full raster exceeding the budget cannot be reported as a saved take")
        } catch let error as HorizonLockRecorderError {
            XCTAssertTrue(error.localizedDescription.contains("bounded memory"))
        }
        XCTAssertEqual(recorder.readback.writtenVideoFrames, 0)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    func testVIDHZ913A1IncludeAudioWritesSyntheticPCMAndKeepsAVDurationsSane() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("audio.mov")
        let recorder = try HorizonLockRecorder(
            outputURL: url,
            videoSettings: [AVVideoCodecKey: AVVideoCodecType.h264],
            metadata: [],
            includeAudio: true
        )
        let pixelBuffer = try makePixelBuffer(width: 160, height: 120)
        recorder.appendVideo(try makeVideoSample(
            pixelBuffer: pixelBuffer,
            presentationTimeStamp: .zero
        ))
        recorder.appendAudio(
            try makeStereoAudioSample(
                presentationTimeStamp: .zero,
                frameCount: 960
            ),
            routeID: "single.back"
        )
        recorder.appendAudio(
            try makeStereoAudioSample(
                presentationTimeStamp: CMTime(value: 960, timescale: 48_000),
                frameCount: 960
            ),
            routeID: "single.back"
        )
        recorder.appendVideo(try makeVideoSample(
            pixelBuffer: pixelBuffer,
            presentationTimeStamp: CMTime(value: 1, timescale: 30)
        ))

        _ = try await recorder.finish()
        let asset = AVURLAsset(url: url)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let videoTrack = try XCTUnwrap(videoTracks.first)
        let audioTrack = try XCTUnwrap(audioTracks.first)
        let videoRange = try await videoTrack.load(.timeRange)
        let audioRange = try await audioTrack.load(.timeRange)
        XCTAssertGreaterThan(recorder.readback.writtenAudioSamples, 0)
        XCTAssertGreaterThan(audioRange.duration.seconds, 0.02)
        XCTAssertEqual(videoRange.start.seconds, audioRange.start.seconds, accuracy: 0.02)
        XCTAssertLessThan(
            abs(videoRange.duration.seconds - audioRange.duration.seconds),
            0.06,
            "synthetic A/V tracks should have comparable durations"
        )
    }

    func testMCHZN27001RecorderReadsBackNonzeroSourceOriginAndRetimesVideoToZero() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("nonzero-origin.mov")
        let recorder = try HorizonLockRecorder(
            outputURL: url,
            videoSettings: [AVVideoCodecKey: AVVideoCodecType.h264],
            metadata: [],
            includeAudio: false
        )
        let pixelBuffer = try makePixelBuffer(width: 160, height: 120)
        let origin = CMTime(value: 10_125, timescale: 1_000)
        recorder.appendVideo(try makeVideoSample(pixelBuffer: pixelBuffer, presentationTimeStamp: origin))
        recorder.appendVideo(try makeVideoSample(
            pixelBuffer: pixelBuffer,
            presentationTimeStamp: origin + CMTime(value: 1, timescale: 30)
        ))

        _ = try await recorder.finish()

        XCTAssertEqual(
            try XCTUnwrap(recorder.readback.videoTimelineOriginSeconds),
            origin.seconds,
            accuracy: 0.000_001
        )
        let outputPTS = try await readVideoTiming(from: url)
        XCTAssertEqual(outputPTS.count, 2)
        XCTAssertEqual(outputPTS[0].seconds, 0, accuracy: 0.002)
        XCTAssertEqual(outputPTS[1].seconds, 1.0 / 30.0, accuracy: 0.003)
    }

    /// FIRSTFRAME1114: the single-camera writer's movie starts on its first picture. The time recording was prepared
    /// only keeps earlier frames out; audio that came before the first picture is left out, not written ahead of it.
    func testFIRSTFRAME1114MovieStartsOnItsFirstPictureWhenTheFirstFrameIsLate() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("first-frame.mov")
        let prepared = 10.0
        let recorder = try HorizonLockRecorder(
            outputURL: url,
            videoSettings: [AVVideoCodecKey: AVVideoCodecType.h264],
            metadata: [],
            includeAudio: true,
            sourceTimelineOriginProvider: { prepared },
            startsOnFirstVideoFrame: true
        )
        let pixelBuffer = try makePixelBuffer(width: 160, height: 120)
        // A frame from before recording was prepared is not part of the take.
        recorder.appendVideo(try makeVideoSample(
            pixelBuffer: pixelBuffer, presentationTimeStamp: CMTime(seconds: prepared - 1.0 / 30.0, preferredTimescale: 600)))
        // Audio runs from the prepared time; the first picture comes three frames later.
        for index in 0..<8 {
            recorder.appendAudio(try makeStereoAudioSample(
                presentationTimeStamp: CMTime(seconds: prepared + Double(index) * 0.02, preferredTimescale: 48_000),
                frameCount: 960), routeID: "front")
        }
        let first = prepared + 0.1
        for index in 0..<4 {
            recorder.appendVideo(try makeVideoSample(
                pixelBuffer: pixelBuffer, presentationTimeStamp: CMTime(seconds: first + Double(index) / 30.0, preferredTimescale: 600)))
        }
        _ = try await recorder.finish()

        XCTAssertEqual(try XCTUnwrap(recorder.readback.videoTimelineOriginSeconds), first, accuracy: 0.000_01)
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let video = try XCTUnwrap(tracks.first)
        let segments = try await video.load(.segments)
        XCTAssertFalse(segments.contains { $0.isEmpty }, "no empty stretch at the head of the picture")
        let range = try await video.load(.timeRange)
        XCTAssertEqual(range.start.seconds, 0, accuracy: 0.002)
        let outputPTS = try await readVideoTiming(from: url)
        XCTAssertEqual(outputPTS.count, 4)
        XCTAssertEqual(outputPTS[0].seconds, 0, accuracy: 0.002)
    }

    func testMCHZN27001SharedTimelineOriginSkipsPrerollAndPreservesAVOffset() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("shared-origin.mov")
        let sharedOrigin = 10.0
        var availableOrigin: Double?
        let recorder = try HorizonLockRecorder(
            outputURL: url,
            videoSettings: [AVVideoCodecKey: AVVideoCodecType.h264],
            metadata: [],
            includeAudio: true,
            sourceTimelineOriginProvider: { availableOrigin }
        )
        let pixelBuffer = try makePixelBuffer(width: 160, height: 120)

        // Audio may reach its route delegate before both raw video routes
        // have selected the common writer epoch. It stays queued until video
        // establishes the provider's common origin.
        recorder.appendAudio(
            try makeStereoAudioSample(
                presentationTimeStamp: CMTime(seconds: sharedOrigin + 0.02, preferredTimescale: 48_000),
                frameCount: 960
            ),
            routeID: "front"
        )
        recorder.appendVideo(try makeVideoSample(
            pixelBuffer: pixelBuffer,
            presentationTimeStamp: CMTime(seconds: sharedOrigin - 0.5, preferredTimescale: 30)
        ))

        // Preview/preroll samples before the coordinator epoch is known must
        // not start this derivative writer or define a camera-specific zero.
        availableOrigin = sharedOrigin
        recorder.appendVideo(try makeVideoSample(
            pixelBuffer: pixelBuffer,
            presentationTimeStamp: CMTime(seconds: sharedOrigin - 1.0 / 30.0, preferredTimescale: 30)
        ))
        // The shared origin is known now, but the first post-origin-video
        // candidate was preroll and did not create the writer. Audio arriving
        // in this window must remain queued until a valid video starts it.
        recorder.appendAudio(
            try makeStereoAudioSample(
                presentationTimeStamp: CMTime(seconds: sharedOrigin + 0.04, preferredTimescale: 48_000),
                frameCount: 960
            ),
            routeID: "front"
        )
        recorder.appendVideo(try makeVideoSample(
            pixelBuffer: pixelBuffer,
            presentationTimeStamp: CMTime(seconds: sharedOrigin, preferredTimescale: 30)
        ))
        recorder.appendVideo(try makeVideoSample(
            pixelBuffer: pixelBuffer,
            presentationTimeStamp: CMTime(seconds: sharedOrigin + 1.0 / 30.0, preferredTimescale: 30)
        ))

        _ = try await recorder.finish()

        XCTAssertEqual(
            try XCTUnwrap(recorder.readback.videoTimelineOriginSeconds),
            sharedOrigin,
            accuracy: 0.000_001
        )
        XCTAssertEqual(recorder.readback.writtenVideoFrames, 2)
        XCTAssertEqual(recorder.readback.writtenAudioSamples, 2)
        let videoPTS = try await readVideoTiming(from: url)
        XCTAssertEqual(videoPTS.count, 2)
        XCTAssertEqual(videoPTS[0].seconds, 0, accuracy: 0.002)
        XCTAssertEqual(videoPTS[1].seconds - videoPTS[0].seconds, 1.0 / 30.0, accuracy: 0.003)
        let audioTime = try await firstAudibleAudioTime(from: url)
        let firstAudioTime = try XCTUnwrap(audioTime)
        XCTAssertEqual(firstAudioTime.seconds - videoPTS[0].seconds, 0.02, accuracy: 0.01)
    }

    func testMCHZN27001DropsAudioBeforeVideoOriginAndRetimesLaterAudioWithoutClamping() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("origin-audio.mov")
        let recorder = try HorizonLockRecorder(
            outputURL: url,
            videoSettings: [AVVideoCodecKey: AVVideoCodecType.h264],
            metadata: [],
            includeAudio: true
        )
        let pixelBuffer = try makePixelBuffer(width: 160, height: 120)
        // This packet is queued before the first corrected video frame arrives.
        recorder.appendAudio(
            try makeStereoAudioSample(presentationTimeStamp: CMTime(seconds: 9.98, preferredTimescale: 48_000), frameCount: 960),
            routeID: "front"
        )
        recorder.appendVideo(try makeVideoSample(
            pixelBuffer: pixelBuffer,
            presentationTimeStamp: CMTime(seconds: 10, preferredTimescale: 30)
        ))
        recorder.appendAudio(
            try makeStereoAudioSample(presentationTimeStamp: CMTime(seconds: 10.02, preferredTimescale: 48_000), frameCount: 960),
            routeID: "front"
        )
        recorder.appendVideo(try makeVideoSample(
            pixelBuffer: pixelBuffer,
            presentationTimeStamp: CMTime(seconds: 10 + 1.0 / 30.0, preferredTimescale: 48_000)
        ))

        _ = try await recorder.finish()

        XCTAssertEqual(recorder.readback.receivedAudioSamples, 2)
        XCTAssertEqual(recorder.readback.droppedAudioSamples, 1)
        XCTAssertEqual(recorder.readback.writtenAudioSamples, 1)
        let audioStart = try await firstAudibleAudioTime(from: url)
        let videoPTS = try await readVideoTiming(from: url)
        let firstAudioTime = try XCTUnwrap(audioStart)
        let firstVideoPTS = try XCTUnwrap(videoPTS.first)
        XCTAssertEqual(firstVideoPTS.seconds, 0, accuracy: 0.002)
        XCTAssertEqual(firstAudioTime.seconds - firstVideoPTS.seconds, 0.02, accuracy: 0.01)
    }

    func testMCHZN27001CorrectedRoleOffsetsPreservePositiveAndNegativeOrigins() {
        let manifest = DualCaptureSyncManifest(
            commonStartSeconds: 40,
            frontFirstSampleSeconds: 40.03,
            backFirstSampleSeconds: 40.02,
            audioFirstSampleSeconds: 40.01,
            frontFrameCount: 2,
            backFrameCount: 2,
            audioSampleCount: 2,
            frontVideoURL: URL(fileURLWithPath: "/tmp/front.mov"),
            backVideoURL: URL(fileURLWithPath: "/tmp/back.mov"),
            audioURL: nil
        )
        let take = DualCaptureTake(
            frontVideoURL: manifest.frontVideoURL,
            backVideoURL: manifest.backVideoURL,
            audioURL: nil,
            audioStemURLs: [],
            stagingAudioFilesByRouteID: [:],
            manifest: manifest,
            readback: nil,
            frontHorizonFirstSourceSeconds: 40.125,
            backHorizonFirstSourceSeconds: 39.75
        )

        XCTAssertEqual(
            try XCTUnwrap(take.horizonTimelineOffsetsFromCommonStart[.front]),
            0.125,
            accuracy: 0.000_001
        )
        XCTAssertEqual(
            try XCTUnwrap(take.horizonTimelineOffsetsFromCommonStart[.back]),
            -0.25,
            accuracy: 0.000_001
        )
    }

    func testVIDHZ913A1PauseResumeDropsPausedFramesAndKeepsTimelineContinuous() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("pause.mov")
        let recorder = try HorizonLockRecorder(
            outputURL: url,
            videoSettings: [AVVideoCodecKey: AVVideoCodecType.h264],
            metadata: [],
            includeAudio: false
        )
        let pixelBuffer = try makePixelBuffer(width: 160, height: 120)
        recorder.appendVideo(try makeVideoSample(
            pixelBuffer: pixelBuffer,
            presentationTimeStamp: .zero
        ))
        recorder.setPaused(true)
        recorder.appendVideo(try makeVideoSample(
            pixelBuffer: pixelBuffer,
            presentationTimeStamp: CMTime(seconds: 1, preferredTimescale: 30)
        ))
        recorder.setPaused(false)
        recorder.appendVideo(try makeVideoSample(
            pixelBuffer: pixelBuffer,
            presentationTimeStamp: CMTime(seconds: 2, preferredTimescale: 30)
        ))

        _ = try await recorder.finish()
        XCTAssertEqual(recorder.readback.receivedVideoFrames, 2)
        XCTAssertEqual(recorder.readback.writtenVideoFrames, 2)

        let samples = try await readVideoTiming(from: url)
        guard samples.count == 2 else {
            XCTFail("pause test must write exactly two video samples")
            return
        }
        let firstPTS = samples[0].seconds
        let secondPTS = samples[1].seconds
        XCTAssertEqual(firstPTS, 0, accuracy: 0.01)
        XCTAssertEqual(secondPTS - firstPTS, 1.0 / 30.0, accuracy: 0.015)

        // Compressed AVAssetReader sample durations may be invalid/NaN. Use
        // the asset and track time ranges as the authoritative end timing.
        let asset = AVURLAsset(url: url)
        let assetDuration = try await asset.load(.duration)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let videoTrack = try XCTUnwrap(videoTracks.first)
        let videoTimeRange = try await videoTrack.load(.timeRange)
        let assetDurationSeconds = assetDuration.seconds
        let trackStartSeconds = videoTimeRange.start.seconds
        let trackDurationSeconds = videoTimeRange.duration.seconds
        let trackEndSeconds = trackStartSeconds + trackDurationSeconds
        guard assetDuration.isNumeric,
              videoTimeRange.start.isNumeric,
              videoTimeRange.duration.isNumeric,
              assetDurationSeconds.isFinite,
              trackStartSeconds.isFinite,
              trackDurationSeconds.isFinite,
              trackEndSeconds.isFinite else {
            XCTFail("pause recording must expose finite asset and video-track timing")
            return
        }

        XCTAssertEqual(trackStartSeconds, firstPTS, accuracy: 0.02)
        XCTAssertEqual(trackEndSeconds - trackStartSeconds, 2.0 / 30.0, accuracy: 0.02)
        XCTAssertEqual(trackDurationSeconds, 2.0 / 30.0, accuracy: 0.02)
        XCTAssertEqual(assetDurationSeconds, 2.0 / 30.0, accuracy: 0.02)
        XCTAssertEqual(assetDurationSeconds, trackDurationSeconds, accuracy: 0.02)
        XCTAssertLessThan(assetDurationSeconds, 0.1, "the two-second pause must be removed")
    }

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("VIDHZ913A1-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makePixelBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let pixelBuffer else {
            throw HorizonLockRecorderTestError.pixelBuffer
        }
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        if let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) {
            let base = baseAddress.assumingMemoryBound(to: UInt8.self)
            let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
            for y in 0..<height {
                for x in 0..<width {
                    let pixel = base.advanced(by: y * bytesPerRow + x * 4)
                    pixel[0] = UInt8(100 + x % 80)
                    pixel[1] = UInt8(100 + y % 80)
                    pixel[2] = 200
                    pixel[3] = 255
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
        return pixelBuffer
    }

    private func makeAspectCropPatternPixelBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        let pixelBuffer = try makePixelBuffer(width: width, height: height)
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(pixelBuffer))
            .assumingMemoryBound(to: UInt8.self)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        for y in 0..<height {
            for x in 0..<width {
                let pixel = base.advanced(by: y * bytesPerRow + x * 4)
                if x < 40 {
                    pixel[0] = 0; pixel[1] = 0; pixel[2] = 220
                } else if x >= width - 40 {
                    pixel[0] = 220; pixel[1] = 0; pixel[2] = 0
                } else {
                    pixel[0] = 0; pixel[1] = 210; pixel[2] = 0
                }
                pixel[3] = 255
            }
        }
        return pixelBuffer
    }

    private func assertGreenPixel(
        atX x: Int,
        y: Int,
        in pixelBuffer: CVPixelBuffer,
        file: StaticString,
        line: UInt
    ) {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            XCTFail("Missing decoded pixel buffer base address", file: file, line: line)
            return
        }
        let base = baseAddress.assumingMemoryBound(to: UInt8.self)
        let offset = y * CVPixelBufferGetBytesPerRow(pixelBuffer) + x * 4
        XCTAssertGreaterThan(Int(base[offset + 1]), 100, "Crop should retain center green", file: file, line: line)
        XCTAssertLessThan(Int(base[offset]), 80, "Crop should exclude right blue edge", file: file, line: line)
        XCTAssertLessThan(Int(base[offset + 2]), 80, "Crop should exclude left red edge", file: file, line: line)
    }

    private func makeVideoSample(
        pixelBuffer: CVPixelBuffer,
        presentationTimeStamp: CMTime
    ) throws -> CMSampleBuffer {
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &format
        ) == noErr, let format else {
            throw HorizonLockRecorderTestError.format
        }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: presentationTimeStamp,
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: format,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        ) == noErr, let sampleBuffer else {
            throw HorizonLockRecorderTestError.sampleBuffer
        }
        return sampleBuffer
    }

    private func readVideoTiming(
        from url: URL
    ) async throws -> [CMTime] {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]
        )
        guard reader.canAdd(output) else {
            throw HorizonLockRecorderTestError.reader("video reader output")
        }
        reader.add(output)
        guard reader.startReading() else {
            throw HorizonLockRecorderTestError.reader(
                reader.error?.localizedDescription ?? "video reader start"
            )
        }
        var samples: [CMTime] = []
        while let sample = output.copyNextSampleBuffer() {
            samples.append(CMSampleBufferGetPresentationTimeStamp(sample))
        }
        guard reader.status == .completed else {
            throw HorizonLockRecorderTestError.reader(
                reader.error?.localizedDescription ?? "video reader did not complete"
            )
        }
        return samples
    }

    private func firstAudibleAudioTime(from url: URL) async throws -> CMTime? {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let track = try XCTUnwrap(tracks.first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsNonInterleaved: false
        ])
        guard reader.canAdd(output) else {
            throw HorizonLockRecorderTestError.reader("audio reader output")
        }
        reader.add(output)
        guard reader.startReading() else {
            throw HorizonLockRecorderTestError.reader(
                reader.error?.localizedDescription ?? "audio reader start"
            )
        }
        var firstAudibleTime: CMTime?
        while let sample = output.copyNextSampleBuffer() {
            guard firstAudibleTime == nil,
                  let description = CMSampleBufferGetFormatDescription(sample),
                  let format = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
                  let data = CMSampleBufferGetDataBuffer(sample),
                  format.mSampleRate > 0, format.mChannelsPerFrame > 0 else { continue }
            var values = [Float](repeating: 0, count: CMBlockBufferGetDataLength(data) / MemoryLayout<Float>.size)
            let status = values.withUnsafeMutableBytes { destination in
                CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: destination.count,
                                           destination: destination.baseAddress!)
            }
            guard status == kCMBlockBufferNoErr else { throw HorizonLockRecorderTestError.audioBuffer }
            // Decoder output may contain leading silence even when its buffer
            // PTS is zero. Measure the audible fixture, not AAC packet padding.
            if let index = values.firstIndex(where: { abs($0) > 0.02 }) {
                let frame = index / Int(format.mChannelsPerFrame)
                firstAudibleTime = CMTimeAdd(CMSampleBufferGetPresentationTimeStamp(sample),
                    CMTime(seconds: Double(frame) / format.mSampleRate,
                           preferredTimescale: CMTimeScale(format.mSampleRate)))
            }
        }
        guard reader.status == .completed else {
            throw HorizonLockRecorderTestError.reader(
                reader.error?.localizedDescription ?? "audio reader did not complete"
            )
        }
        return firstAudibleTime
    }

    private func makeStereoAudioSample(
        presentationTimeStamp: CMTime,
        frameCount: Int
    ) throws -> CMSampleBuffer {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: 48_000,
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
            throw HorizonLockRecorderTestError.audioFormat
        }

        var samples = [Float](repeating: 0, count: frameCount * 2)
        for frame in 0..<frameCount {
            let phase = Float(2 * Double.pi * 440 * Double(frame) / 48_000)
            samples[frame * 2] = sin(phase) * 0.25
            samples[frame * 2 + 1] = sin(phase) * 0.25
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
            throw HorizonLockRecorderTestError.audioBuffer
        }
        status = try data.withUnsafeBytes { bytes in
            guard let source = bytes.baseAddress else {
                throw HorizonLockRecorderTestError.audioBuffer
            }
            return CMBlockBufferReplaceDataBytes(
                with: source,
                blockBuffer: blockBuffer,
                offsetIntoDestination: 0,
                dataLength: data.count
            )
        }
        guard status == kCMBlockBufferNoErr else {
            throw HorizonLockRecorderTestError.audioBuffer
        }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 48_000),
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
            throw HorizonLockRecorderTestError.audioSample
        }
        return sample
    }
}

private enum HorizonLockRecorderTestError: Error {
    case pixelBuffer
    case format
    case sampleBuffer
    case reader(String)
    case audioFormat
    case audioBuffer
    case audioSample
}


// OISAU1014A: exercise a blocked encoder independently of the real camera.
extension HorizonLockRecorderTests {
    func testOISAU1014ABufferedSinkReturnsWhileEncoderIsBlockedAndDrainsInOrder() async throws {
        let pixels = try makePixelBuffer(width: 64, height: 64)
        let first = try makeVideoSample(pixelBuffer: pixels, presentationTimeStamp: CMTime(value: 1, timescale: 30))
        let second = try makeVideoSample(pixelBuffer: pixels, presentationTimeStamp: CMTime(value: 2, timescale: 30))
        let recorder = OISBlockedRecorder()
        let sink = try BufferedMovieMediaSink(recorder: recorder, format: try XCTUnwrap(CMSampleBufferGetFormatDescription(first)),
            width: 64, height: 64, maximumVideoBuffers: 2)
        let start = ProcessInfo.processInfo.systemUptime
        sink.appendVideo(first)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 0.1)
        XCTAssertEqual(recorder.started.wait(timeout: .now() + 2), .success)
        sink.appendVideo(second)
        recorder.release.signal()
        _ = try await sink.finish()
        XCTAssertEqual(recorder.times, [1.0 / 30.0, 2.0 / 30.0])
        XCTAssertTrue(recorder.finished)
    }

    func testOISAU1014ABufferedSinkExhaustionFailsInsteadOfSavingDroppedFrames() async throws {
        let pixels = try makePixelBuffer(width: 64, height: 64)
        let sample = try makeVideoSample(pixelBuffer: pixels, presentationTimeStamp: .zero)
        let recorder = OISBlockedRecorder()
        let sink = try BufferedMovieMediaSink(recorder: recorder, format: try XCTUnwrap(CMSampleBufferGetFormatDescription(sample)),
            width: 64, height: 64, maximumVideoBuffers: 2)
        sink.appendVideo(sample)
        XCTAssertEqual(recorder.started.wait(timeout: .now() + 2), .success)
        sink.appendVideo(sample)
        sink.appendVideo(sample)
        recorder.release.signal()
        do { _ = try await sink.finish(); XCTFail("Exhausted buffers must not produce a successful take") }
        catch { XCTAssertTrue(error.localizedDescription.contains("bounded buffers")) }
        XCTAssertTrue(recorder.finished, "Already admitted bytes must finalize for local recovery")
        XCTAssertFalse(recorder.cancelled)
    }
}

private final class OISBlockedRecorder: HorizonLockMediaSink, @unchecked Sendable {
    let started = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var capturedTimes: [Double] = []
    private var didFinish = false
    private var didCancel = false
    var times: [Double] { lock.withLock { capturedTimes } }
    var finished: Bool { lock.withLock { didFinish } }
    var cancelled: Bool { lock.withLock { didCancel } }
    func appendVideo(_ sample: CMSampleBuffer) {
        if lock.withLock({ capturedTimes.isEmpty }) {
            started.signal()
            _ = release.wait(timeout: .now() + 3)
        }
        lock.withLock { capturedTimes.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds) }
    }
    func appendAudio(_ sample: CMSampleBuffer, routeID: String) {}
    func setPaused(_ paused: Bool) {}
    func cancel() { lock.withLock { didCancel = true } }
    func finish() async throws -> URL {
        lock.withLock { didFinish = true }
        return FileManager.default.temporaryDirectory.appendingPathComponent("OISAU1014A-test-only.mov")
    }
}

extension HorizonLockRecorderTests {
    func testOISAU1014ABufferedWriterPreservesSourceOriginForExternalAudio() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let sample = try makeVideoSample(pixelBuffer: makePixelBuffer(width: 160, height: 120),
            presentationTimeStamp: CMTime(value: 1_260, timescale: 30))
        let format = try XCTUnwrap(CMSampleBufferGetFormatDescription(sample))
        let recorder = try HorizonLockRecorder(outputURL: directory.appendingPathComponent("buffered-origin.mov"),
            videoSettings: [AVVideoCodecKey: AVVideoCodecType.h264], metadata: [], includeAudio: false,
            sourceTimelineOriginProvider: { 42 })
        try recorder.prepareVideo(format: format, width: 160, height: 120)
        let sink: HorizonLockMediaSink = try BufferedMovieMediaSink(recorder: recorder, format: format,
            width: 160, height: 120, frameRate: 30, minimumSourceSeconds: 42)
        XCTAssertEqual(sink.videoTimelineOriginSeconds, 42)
        sink.appendVideo(sample)
        let url = try await sink.finish()
        XCTAssertEqual(sink.videoTimelineOriginSeconds, 42)
        let tracks = try await AVURLAsset(url: url).loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let range = try await track.load(.timeRange)
        XCTAssertEqual(range.start.seconds, 0, accuracy: 0.001)
    }

    func testOISAU1014ABufferedPacingHoldsLastFrameWithoutShorteningTimeline() async throws {
        let pixels = try makePixelBuffer(width: 64, height: 64)
        let first = try makeVideoSample(pixelBuffer: pixels, presentationTimeStamp: .zero)
        let later = try makeVideoSample(pixelBuffer: pixels, presentationTimeStamp: CMTime(value: 4, timescale: 30))
        let recorder = OISBlockedRecorder()
        recorder.release.signal()
        let sink = try BufferedMovieMediaSink(recorder: recorder, format: try XCTUnwrap(CMSampleBufferGetFormatDescription(first)),
            width: 64, height: 64, maximumVideoBuffers: 2, frameRate: 30, minimumSourceSeconds: 0)
        sink.appendVideo(first)
        sink.appendVideo(later)
        _ = try await sink.finish()
        XCTAssertEqual(recorder.times.count, 5)
        for (index, value) in recorder.times.enumerated() { XCTAssertEqual(value, Double(index) / 30, accuracy: 0.000001) }
        XCTAssertTrue(recorder.finished)
    }

    // AUDIT1113 (A4): a source pause longer than the 1 s pacing limit stays a gap; the take is saved.
    func testAUDIT1113BufferedPacingKeepsLongGapAndSavesTake() async throws {
        let pixels = try makePixelBuffer(width: 64, height: 64)
        let first = try makeVideoSample(pixelBuffer: pixels, presentationTimeStamp: .zero)
        let afterGap = try makeVideoSample(pixelBuffer: pixels, presentationTimeStamp: CMTime(value: 90, timescale: 30))
        let recorder = OISBlockedRecorder()
        recorder.release.signal()
        let sink = try BufferedMovieMediaSink(recorder: recorder, format: try XCTUnwrap(CMSampleBufferGetFormatDescription(first)),
            width: 64, height: 64, maximumVideoBuffers: 2, frameRate: 30, minimumSourceSeconds: 0)
        sink.appendVideo(first)
        sink.appendVideo(afterGap)
        _ = try await sink.finish()
        XCTAssertEqual(recorder.times.count, 2, "no held copies are synthesized across a long gap")
        XCTAssertEqual(recorder.times.last ?? 0, 3, accuracy: 0.000001)
        XCTAssertEqual(sink.completedPacingMetadata["keptSourceGapCount"], "1")
        XCTAssertTrue(recorder.finished)
    }
}

// RECFAIL1116: a mid-take writer failure is reported once and, when reported, the admitted part is the take.
extension HorizonLockRecorderTests {
    func testRECFAIL1116ReportedBufferedFailureFinishesAdmittedPartAsTake() async throws {
        let pixels = try makePixelBuffer(width: 64, height: 64)
        let sample = try makeVideoSample(pixelBuffer: pixels, presentationTimeStamp: .zero)
        let recorder = OISBlockedRecorder()
        let sink = try BufferedMovieMediaSink(recorder: recorder, format: try XCTUnwrap(CMSampleBufferGetFormatDescription(sample)),
            width: 64, height: 64, maximumVideoBuffers: 2)
        let reports = RECFAIL1116FailureReports()
        let reported = expectation(description: "failure reported")
        sink.setFailureHandler { error in
            reports.add(error.localizedDescription)
            reported.fulfill()
        }
        sink.appendVideo(sample)
        XCTAssertEqual(recorder.started.wait(timeout: .now() + 2), .success)
        sink.appendVideo(sample)
        sink.appendVideo(sample)
        sink.appendVideo(sample)
        await fulfillment(of: [reported], timeout: 2)
        recorder.release.signal()
        let url = try await sink.finish()
        XCTAssertEqual(url.lastPathComponent, "OISAU1014A-test-only.mov")
        XCTAssertEqual(reports.messages.count, 1, "the failure is reported once")
        XCTAssertTrue(reports.messages.first?.contains("bounded buffers") == true)
        XCTAssertTrue(sink.endedEarlyFailureDescription?.contains("bounded buffers") == true)
        XCTAssertTrue(recorder.finished)
        XCTAssertFalse(recorder.cancelled)
    }

    func testRECFAIL1116UnreportedBufferedFailureHasNoEndedEarlyReason() async throws {
        let pixels = try makePixelBuffer(width: 64, height: 64)
        let sample = try makeVideoSample(pixelBuffer: pixels, presentationTimeStamp: .zero)
        let recorder = OISBlockedRecorder()
        let sink = try BufferedMovieMediaSink(recorder: recorder, format: try XCTUnwrap(CMSampleBufferGetFormatDescription(sample)),
            width: 64, height: 64, maximumVideoBuffers: 1)
        sink.appendVideo(sample)
        XCTAssertEqual(recorder.started.wait(timeout: .now() + 2), .success)
        sink.appendVideo(sample)
        recorder.release.signal()
        XCTAssertNil(sink.endedEarlyFailureDescription)
        do { _ = try await sink.finish(); XCTFail("An unreported failure still fails the take") }
        catch { XCTAssertTrue(error.localizedDescription.contains("bounded buffers")) }
    }

    func testRECFAIL1116HorizonCompanionReportsOnlyPrimaryFailures() {
        let primary = RECFAIL1116HandlerSink()
        let companion = RECFAIL1116HandlerSink()
        let pair = HorizonCompanionMediaSink(primary: primary, companion: companion)
        pair.setFailureHandler { _ in }
        XCTAssertTrue(primary.hasHandler)
        XCTAssertFalse(companion.hasHandler, "a failed original companion must not stop the leveled take")
    }

    func testRECFAIL1116RecorderWithoutReportKeepsBudgetFailure() async throws {
        // The unreported path is unchanged: an over-budget first picture still fails the take.
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let recorder = try HorizonLockRecorder(outputURL: directory.appendingPathComponent("unreported.mov"),
            videoSettings: [AVVideoCodecKey: AVVideoCodecType.h264], metadata: [],
            includeAudio: false, maximumPendingVideoBytes: 1)
        recorder.appendVideo(try makeVideoSample(pixelBuffer: try makePixelBuffer(width: 160, height: 120),
                                                 presentationTimeStamp: .zero))
        XCTAssertNil(recorder.endedEarlyFailureDescription)
        do { _ = try await recorder.finish(); XCTFail("over-budget picture") } catch {}
    }
}

private final class RECFAIL1116FailureReports: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []
    var messages: [String] { lock.withLock { values } }
    func add(_ message: String) { lock.withLock { values.append(message) } }
}

private final class RECFAIL1116HandlerSink: HorizonLockMediaSink, @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (@Sendable (Error) -> Void)?
    var hasHandler: Bool { lock.withLock { handler != nil } }
    func appendVideo(_ sampleBuffer: CMSampleBuffer) {}
    func appendAudio(_ sampleBuffer: CMSampleBuffer, routeID: String) {}
    func setPaused(_ paused: Bool) {}
    func finish() async throws -> URL { FileManager.default.temporaryDirectory }
    func cancel() {}
    func setFailureHandler(_ handler: (@Sendable (Error) -> Void)?) { lock.withLock { self.handler = handler } }
}
