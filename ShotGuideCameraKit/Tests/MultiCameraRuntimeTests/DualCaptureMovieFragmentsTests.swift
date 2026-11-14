@preconcurrency import AVFoundation
import CoreVideo
import Foundation
import XCTest
@testable import MultiCameraRuntime

/// AUDIT1113 (A1): Multi Camera / Dual Aspect originals survive a killed process.
final class DualCaptureMovieFragmentsTests: XCTestCase {
    private let frames = 360   // 12 s at 30 fps: more than two 5 s fragments
    private let sourceStart = CMTime(value: 50_000, timescale: 1)

    func testAUDIT1113AbandonedMultiCameraOriginalsPlayUpToTheirLastFragment() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let coordinator = makeCoordinator(directory: directory)
        try await feed(coordinator)
        for side in ["front", "back"] {
            let segment = directory.appendingPathComponent("\(side).segment-0000.mov")
            let snapshot = try await settledCopy(of: segment, to: directory.appendingPathComponent("\(side)-killed.mov"))
            let asset = AVURLAsset(url: snapshot)
            let isPlayable = try await asset.load(.isPlayable)
            XCTAssertTrue(isPlayable, side)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            XCTAssertEqual(tracks.count, 1, side)
            let duration = try await asset.load(.duration).seconds
            XCTAssertGreaterThanOrEqual(duration, Double(frames) / 30 - 5, "\(side) abandoned duration \(duration)")
        }
    }

    func testAUDIT1113FinishedMultiCameraOriginalsAreOrdinaryMovies() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let coordinator = makeCoordinator(directory: directory)
        try await feed(coordinator)
        coordinator.stopAcceptingSamples()
        _ = try await coordinator.finish()
        for side in ["front", "back"] {
            let asset = AVURLAsset(url: directory.appendingPathComponent("\(side).mov"))
            let containsFragments = try await asset.load(.containsFragments)
            XCTAssertFalse(containsFragments, side)
            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            let video = try XCTUnwrap(videoTracks.first)
            let range = try await video.load(.timeRange)
            XCTAssertEqual(range.duration.seconds, Double(frames) / 30, accuracy: 0.1, side)
        }
    }

    private func makeCoordinator(directory: URL) -> DualCaptureRecordingCoordinator {
        DualCaptureRecordingCoordinator(
            frontURL: directory.appendingPathComponent("front.mov"),
            backURL: directory.appendingPathComponent("back.mov"),
            audioRoutes: [], frontAudioRouteID: nil, backAudioRouteID: nil, stemURLs: [:],
            videoCodec: .h264, hdrEnabled: false, frontFrameRate: 30, backFrameRate: 30,
            videoRotationAngle: 0, isCriticalResourcePressure: { false }, requestedCaptureStart: sourceStart)
    }

    private func feed(_ coordinator: DualCaptureRecordingCoordinator) async throws {
        let pixels = try makePixelBuffer(width: 160, height: 120)
        var format: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
            imageBuffer: pixels, formatDescriptionOut: &format), noErr)
        let videoFormat = try XCTUnwrap(format)
        for frame in 0..<frames {
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
                presentationTimeStamp: sourceStart + CMTime(value: Int64(frame), timescale: 30),
                decodeTimeStamp: .invalid)
            var sample: CMSampleBuffer?
            XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
                imageBuffer: pixels, formatDescription: videoFormat, sampleTiming: &timing,
                sampleBufferOut: &sample), noErr)
            let buffer = try XCTUnwrap(sample)
            _ = coordinator.appendVideo(buffer, side: .front)
            _ = coordinator.appendVideo(buffer, side: .back)
            try await Task.sleep(for: .milliseconds(3))   // stay under encoder back-pressure
        }
    }

    private func settledCopy(of url: URL, to copy: URL) async throws -> URL {
        var size = -1
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(100))
            let current = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
            if current == size { break }
            size = current
        }
        try FileManager.default.copyItem(at: url, to: copy)
        return copy
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("AUDIT1113-dual-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func makePixelBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer), kCVReturnSuccess)
        let pixels = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(pixels, [])
        memset(CVPixelBufferGetBaseAddress(pixels), 127, CVPixelBufferGetDataSize(pixels))
        CVPixelBufferUnlockBaseAddress(pixels, [])
        return pixels
    }
}
