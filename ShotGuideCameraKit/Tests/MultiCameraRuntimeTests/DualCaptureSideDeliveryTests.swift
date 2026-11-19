@preconcurrency import AVFoundation
import CameraContracts
import CoreVideo
import Foundation
import MultiCameraRecordingPolicy
import XCTest
@testable import MultiCameraRuntime

/// AUDIT1113 (A4): one side of a Multi Camera / Dual Aspect take failing must not cost the other side.
final class DualCaptureSideDeliveryTests: XCTestCase {
    private let frames = 180   // 6 s at 30 fps
    private let sourceStart = CMTime(value: 70_000, timescale: 1)

    // MARK: policy

    func testAUDIT1113SideActionsFollowWriterState() {
        XCTAssertEqual(DualCaptureSideDeliveryPolicy.action(for: .healthy), .finishNormally)
        XCTAssertEqual(DualCaptureSideDeliveryPolicy.action(for: .stoppedWriterWriting), .finishEarly)
        XCTAssertEqual(DualCaptureSideDeliveryPolicy.action(for: .writerFailed), .salvageFragments)
    }

    func testAUDIT1113TakeOutcomeForEveryFailureCombination() {
        typealias P = DualCaptureSideDeliveryPolicy
        XCTAssertEqual(P.outcome(front: .healthy, frontPlayable: true, back: .healthy, backPlayable: true),
                       .bothSides(partialFront: false, partialBack: false))
        XCTAssertEqual(P.outcome(front: .healthy, frontPlayable: true, back: .stoppedWriterWriting, backPlayable: true),
                       .bothSides(partialFront: false, partialBack: true))
        XCTAssertEqual(P.outcome(front: .writerFailed, frontPlayable: true, back: .healthy, backPlayable: true),
                       .bothSides(partialFront: true, partialBack: false))
        XCTAssertEqual(P.outcome(front: .healthy, frontPlayable: true, back: .writerFailed, backPlayable: false),
                       .oneSide(keptFront: true))
        XCTAssertEqual(P.outcome(front: .writerFailed, frontPlayable: false, back: .healthy, backPlayable: true),
                       .oneSide(keptFront: false))
        XCTAssertEqual(P.outcome(front: .writerFailed, frontPlayable: false, back: .writerFailed, backPlayable: false),
                       .none)
        XCTAssertTrue(P.alignmentFailureKeepsTake())
    }

    // MARK: coordinator (runs on the Mac with synthetic frames)

    func testAUDIT1113FailedSideWithLiveWriterEndsEarlyAndBothMoviesAreDelivered() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let coordinator = makeCoordinator(directory: directory)
        try await feed(coordinator, frames: 0..<90)
        coordinator.injectSideFailure(.back, breakWriter: false)
        try await feed(coordinator, frames: 90..<frames)
        coordinator.stopAcceptingSamples()
        let result = try await coordinator.finish()
        XCTAssertNotNil(result.partialSideReasons[.back])
        XCTAssertNil(result.partialSideReasons[.front])
        let front = try await videoDuration(result.frontVideoURL)
        let back = try await videoDuration(result.backVideoURL)
        XCTAssertEqual(front, Double(frames) / 30, accuracy: 0.1, "the healthy side is complete")
        XCTAssertEqual(back, 90.0 / 30, accuracy: 0.15, "the failed side ends at its last accepted frame")
    }

    // PAIDQA1120: a take that writes nothing is visible while it runs, not only at Stop.
    func testPAIDQA1120HealthReportsARecorderThatWritesNothing() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let coordinator = makeCoordinator(directory: directory)
        XCTAssertEqual(coordinator.health, .waitingForFirstFrames)
        XCTAssertNil(coordinator.health.failureMessage(elapsedSeconds: 1))
        XCTAssertNotNil(coordinator.health.failureMessage(
            elapsedSeconds: DualCaptureRecorderHealth.startGraceSeconds))

        try await feed(coordinator, frames: 0..<30)
        XCTAssertEqual(coordinator.health, .writing)
        coordinator.injectSideFailure(.front, breakWriter: false)
        XCTAssertEqual(coordinator.health, .writing, "one failed side keeps the take")
        coordinator.injectSideFailure(.back, breakWriter: false)
        guard case .failed = coordinator.health else { return XCTFail("both sides failed") }
        XCTAssertNotNil(coordinator.health.failureMessage(elapsedSeconds: 0))
        coordinator.stopAcceptingSamples()
        _ = try? await coordinator.finish()
        XCTAssertEqual(coordinator.health, .writing, "a finished recorder reports nothing")
    }

    func testAUDIT1113BothSidesFailingStillDeliverWhatEachRecorded() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let coordinator = makeCoordinator(directory: directory)
        try await feed(coordinator, frames: 0..<60)
        coordinator.injectSideFailure(.front, breakWriter: false)
        try await feed(coordinator, frames: 60..<120)
        coordinator.injectSideFailure(.back, breakWriter: false)
        try await feed(coordinator, frames: 120..<frames)
        coordinator.stopAcceptingSamples()
        let result = try await coordinator.finish()
        XCTAssertEqual(Set(result.partialSideReasons.keys), [.front, .back])
        let front = try await videoDuration(result.frontVideoURL)
        let back = try await videoDuration(result.backVideoURL)
        XCTAssertEqual(front, 2, accuracy: 0.15)
        XCTAssertEqual(back, 4, accuracy: 0.15)
    }

    func testAUDIT1113SideWithoutPlayableMovieIsReportedMissingAndTheOtherIsKept() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let coordinator = makeCoordinator(directory: directory)
        try await feed(coordinator, frames: 0..<60)
        coordinator.injectSideFailure(.front, breakWriter: true)
        try await feed(coordinator, frames: 60..<frames)
        coordinator.stopAcceptingSamples()
        do {
            _ = try await coordinator.finish()
            XCTFail("a side with no movie must be reported, not delivered")
        } catch let error as DualCaptureSideMissingError {
            XCTAssertEqual(error.missingSide, .front)
            XCTAssertEqual(error.keptSide, .back)
            let kept = try await videoDuration(error.keptVideoURL)
            XCTAssertEqual(kept, Double(frames) / 30, accuracy: 0.1, "the healthy side was finished normally")
        }
    }

    func testAUDIT1113FailedWriterFragmentsAreRemuxedIntoAnOrdinaryMovie() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let coordinator = makeCoordinator(directory: directory)
        try await feed(coordinator, frames: 0..<frames)
        // The bytes an abandoned (failed) writer leaves: a fragmented movie without a final header.
        let segment = directory.appendingPathComponent("back.segment-0000.mov")
        let abandoned = try await settledCopy(of: segment, to: directory.appendingPathComponent("abandoned.mov"))
        let salvaged = directory.appendingPathComponent("salvaged.mov")
        try await coordinator.mergeVideoSegments([abandoned], to: salvaged, side: "back", remuxSingleSegment: true)
        let asset = AVURLAsset(url: salvaged)
        let containsFragments = try await asset.load(.containsFragments)
        XCTAssertFalse(containsFragments, "the salvaged side is an ordinary movie")
        let duration = try await videoDuration(salvaged)
        XCTAssertGreaterThanOrEqual(duration, 1, "plays up to its last complete fragment")
        coordinator.stopAcceptingSamples()
        _ = try? await coordinator.finish()
    }

    // MARK: REVMC1116

    func testREVMC1116SegmentRotationFailureEndsOnlyThatSide() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let coordinator = makeCoordinator(directory: directory)
        try await feed(coordinator, frames: 0..<90)
        coordinator.injectSegmentRotationFailure(.back)
        try await feed(coordinator, frames: 90..<frames)
        coordinator.stopAcceptingSamples()
        let result = try await coordinator.finish()   // was: the global error cancelled both sides
        XCTAssertNotNil(result.partialSideReasons[.back])
        XCTAssertNil(result.partialSideReasons[.front])
        let front = try await videoDuration(result.frontVideoURL)
        let back = try await videoDuration(result.backVideoURL)
        XCTAssertEqual(front, Double(frames) / 30, accuracy: 0.1, "the other side keeps recording")
        XCTAssertEqual(back, 90.0 / 30, accuracy: 0.15, "the finished segment of the failed side is delivered")
    }

    func testREVMC1116FailedOrUnwritableStemsAreNotDelivered() {
        let stems = ["a": URL(fileURLWithPath: "/tmp/a.wav"), "b": URL(fileURLWithPath: "/tmp/b.wav"),
                     "c": URL(fileURLWithPath: "/tmp/c.wav")]
        let failed = DualCaptureRecordingCoordinator.failedStemRouteIDs(
            statusByRoute: ["a": .completed, "b": .failed, "c": .cancelled])
        XCTAssertEqual(failed, ["b", "c"])
        XCTAssertEqual(DualCaptureRecordingCoordinator.deliverableStemURLs(stems, excluding: failed), ["a": stems["a"]!])
        XCTAssertEqual(DualCaptureRecordingCoordinator.deliverableStemURLs(stems, excluding: []), stems)
    }

    func testREVMC1116SegmentCopyComesFromTheAdaptorPool() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let coordinator = makeCoordinator(directory: directory)
        let source = try makePixelBuffer(width: 160, height: 120)
        let pool = try makePool(width: 80, height: 60)
        let scaled = try XCTUnwrap(coordinator.makeDownscaledPixelBuffer(from: source, width: 80, height: 60, pool: pool))
        XCTAssertEqual(CVPixelBufferGetWidth(scaled), 80)
        XCTAssertEqual(CVPixelBufferGetHeight(scaled), 60)
        // A pool of the wrong size, or an impossible size, gives no copy: a dropped frame, not a failed side.
        XCTAssertNil(coordinator.makeDownscaledPixelBuffer(from: source, width: 64, height: 48, pool: pool))
        XCTAssertNil(coordinator.makeDownscaledPixelBuffer(from: source, width: 0, height: 48, pool: nil))
        XCTAssertNotNil(coordinator.makeDownscaledPixelBuffer(from: source, width: 64, height: 48, pool: nil))
    }

    private func makePool(width: Int, height: Int) throws -> CVPixelBufferPool {
        var pool: CVPixelBufferPool?
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        XCTAssertEqual(CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary, &pool),
                       kCVReturnSuccess)
        return try XCTUnwrap(pool)
    }

    // MARK: helpers

    private func makeCoordinator(directory: URL) -> DualCaptureRecordingCoordinator {
        DualCaptureRecordingCoordinator(
            frontURL: directory.appendingPathComponent("front.mov"),
            backURL: directory.appendingPathComponent("back.mov"),
            audioRoutes: [], frontAudioRouteID: nil, backAudioRouteID: nil, stemURLs: [:],
            videoCodec: .h264, hdrEnabled: false, frontFrameRate: 30, backFrameRate: 30,
            videoRotationAngle: 0, isCriticalResourcePressure: { false }, requestedCaptureStart: sourceStart)
    }

    private func feed(_ coordinator: DualCaptureRecordingCoordinator, frames range: Range<Int>) async throws {
        let pixels = try makePixelBuffer(width: 160, height: 120)
        var format: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
            imageBuffer: pixels, formatDescriptionOut: &format), noErr)
        let videoFormat = try XCTUnwrap(format)
        for frame in range {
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
            try await Task.sleep(for: .milliseconds(3))
        }
    }

    private func videoDuration(_ url: URL) async throws -> Double {
        let tracks = try await AVURLAsset(url: url).loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        return try await track.load(.timeRange).duration.seconds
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
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("AUDIT1113-side-\(UUID())")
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
