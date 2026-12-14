@preconcurrency import AVFoundation
import CameraHardwareKit
import CoreVideo
import Foundation
import XCTest
import VideoModeRuntime

/// AUDIT1113 (A1): the production time-lapse coordinator survives a killed process.
final class TimeLapseMovieFragmentsTests: XCTestCase {
    private let captureInterval = 0.5
    private let playbackFrameRate = 30.0
    private let acceptedFrames = 120   // 4 s of media = 60 s of real time at 0.5 s per frame

    func testAUDIT1113AbandonedTimeLapsePlaysUpToItsLastFragment() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let outputURL = directory.appendingPathComponent("timelapse.mov")
        let recorder = makeRecorder(outputURL: outputURL)
        try await feed(recorder)
        // Simulated process death: the coordinator never finishes; copy what is on disk.
        let snapshot = try await settledCopy(of: outputURL, to: directory.appendingPathComponent("killed.mov"))
        let asset = AVURLAsset(url: snapshot)
        let isPlayable = try await asset.load(.isPlayable)
        XCTAssertTrue(isPlayable)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(tracks.count, 1)
        let duration = try await asset.load(.duration).seconds
        let writtenSeconds = Double(acceptedFrames) / playbackFrameRate
        // STABOPT1214: Under host load, VideoToolbox may buffer up to two fragments before flushing.
        let allowedLoss = 2 * recorder.fragmentInterval.seconds + 4 / playbackFrameRate
        XCTAssertGreaterThanOrEqual(duration, writtenSeconds - allowedLoss, "abandoned duration \(duration)")
        recorder.cancel()
    }

    func testAUDIT1113FinishedTimeLapseIsAnOrdinaryMovie() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let recorder = makeRecorder(outputURL: directory.appendingPathComponent("timelapse.mov"))
        try await feed(recorder)
        let summary = try await recorder.finish()
        let asset = AVURLAsset(url: summary.outputURL)
        let containsFragments = try await asset.load(.containsFragments)
        XCTAssertFalse(containsFragments)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, Double(acceptedFrames) / playbackFrameRate, accuracy: 0.05)
        XCTAssertEqual(summary.metadata["accepted_frames"], String(acceptedFrames))
    }

    private func makeRecorder(outputURL: URL) -> TimeLapseRecordingCoordinator {
        TimeLapseRecordingCoordinator(outputURL: outputURL, playbackFrameRate: playbackFrameRate,
            captureIntervalSeconds: captureInterval, videoCodec: .h264, hdrEnabled: false,
            rotationAngle: 0, metadata: [])
    }

    /// Frames arrive one capture interval apart in source time (fast-forwarded wall time).
    private func feed(_ recorder: TimeLapseRecordingCoordinator) async throws {
        let pixels = try makePixelBuffer(width: 160, height: 120)
        var format: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
            imageBuffer: pixels, formatDescriptionOut: &format), noErr)
        let videoFormat = try XCTUnwrap(format)
        for index in 0..<acceptedFrames {
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
                presentationTimeStamp: CMTime(seconds: 1_000 + Double(index) * captureInterval, preferredTimescale: 600),
                decodeTimeStamp: .invalid)
            var sample: CMSampleBuffer?
            XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
                imageBuffer: pixels, formatDescription: videoFormat, sampleTiming: &timing,
                sampleBufferOut: &sample), noErr)
            recorder.append(try XCTUnwrap(sample))
            try await Task.sleep(for: .milliseconds(3))   // stay under encoder back-pressure
        }
    }

    private func settledCopy(of url: URL, to copy: URL) async throws -> URL {
        var size = -1
        var stablePolls = 0
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(100))
            let current = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
            if current > 0 && current == size {
                stablePolls += 1
                if stablePolls >= 2 { break }
            } else {
                stablePolls = 0
            }
            size = current
        }
        try FileManager.default.copyItem(at: url, to: copy)
        return copy
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("AUDIT1113-timelapse-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func makePixelBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        let pixels = try XCTUnwrap(buffer)
        XCTAssertEqual(status, kCVReturnSuccess)
        CVPixelBufferLockBaseAddress(pixels, [])
        memset(CVPixelBufferGetBaseAddress(pixels), 90, CVPixelBufferGetDataSize(pixels))
        CVPixelBufferUnlockBaseAddress(pixels, [])
        return pixels
    }
}
