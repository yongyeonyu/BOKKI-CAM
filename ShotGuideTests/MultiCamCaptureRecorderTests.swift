@preconcurrency import AVFoundation
import struct CameraCore.CaptureFormatDescriptor
import struct CameraCore.DualRecordingConfiguration
import CoreVideo
import XCTest
@testable import ShotGuide

final class MultiCamCaptureRecorderTests: XCTestCase {
    func testALLRUN9072QueuedAudioDrainsAfterStopAcceptingBeforeFinish() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ALLRUN9072-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let route = DualCaptureAudioRouteDescriptor(
            routeID: "shared",
            role: .aggregate,
            sourcePosition: "unspecified"
        )
        let coordinator = DualCaptureRecordingCoordinator(
            frontURL: directory.appendingPathComponent("front.mov"),
            backURL: directory.appendingPathComponent("back.mov"),
            audioRoutes: [route],
            frontAudioRouteID: route.routeID,
            backAudioRouteID: route.routeID,
            stemURLs: [:],
            videoCodec: .h264,
            hdrEnabled: false,
            frontFrameRate: 30,
            backFrameRate: 30,
            videoRotationAngle: 0
        )

        let initialAudio = try makeAudioSample(
            presentationTimeStamp: .zero,
            sampleCount: 480
        )
        coordinator.appendAudio(initialAudio, routeID: route.routeID)

        let pixelBuffer = try makePixelBuffer(width: 160, height: 120)
        let videoFormat = try makeVideoFormat(for: pixelBuffer)
        for pts in [0, 1, 2] {
            let sample = try makeVideoSample(
                pixelBuffer: pixelBuffer,
                format: videoFormat,
                presentationTimeStamp: CMTime(value: Int64(pts), timescale: 30)
            )
            coordinator.appendVideo(sample, side: .front)
            coordinator.appendVideo(sample, side: .back)
        }

        let queuedAudio = try makeAudioSample(
            presentationTimeStamp: CMTime(value: 3, timescale: 30),
            sampleCount: 480
        )
        let callbackQueue = DispatchQueue(label: "ALLRUN9072.audio-callback")
        let callbackEntered = DispatchSemaphore(value: 0)
        let releaseCallback = DispatchSemaphore(value: 0)
        callbackQueue.async {
            callbackEntered.signal()
            releaseCallback.wait()
            coordinator.appendAudio(queuedAudio, routeID: route.routeID)
        }
        callbackEntered.wait()

        coordinator.stopAcceptingSamples()
        releaseCallback.signal()
        callbackQueue.sync {}

        let manifest = try await coordinator.finish()
        XCTAssertEqual(manifest.audioSampleCount, 2)
        XCTAssertEqual(manifest.frontFrameCount, 3)
        XCTAssertEqual(manifest.backFrameCount, 3)
    }

    func testALLRUN9072RecorderMatchesTargetDimensionsWithoutUpscaling() async throws {
        let directory = try makeTemporaryDirectory(prefix: "ALLRUN9072-dimensions")
        defer { try? FileManager.default.removeItem(at: directory) }

        let recordingConfiguration = DualRecordingConfiguration(
            front: CaptureFormatDescriptor(
                width: 80,
                height: 60,
                frameRate: 30,
                codec: "h264"
            ),
            back: CaptureFormatDescriptor(
                width: 320,
                height: 240,
                frameRate: 30,
                codec: "h264"
            )
        )
        let coordinator = makeVideoCoordinator(
            directory: directory,
            recordingConfiguration: recordingConfiguration
        )
        let pixelBuffer = try makePixelBuffer(width: 160, height: 120)
        let videoFormat = try makeVideoFormat(for: pixelBuffer)
        try appendThreeVideoFrames(
            to: coordinator,
            pixelBuffer: pixelBuffer,
            format: videoFormat
        )

        let manifest = try await coordinator.finish()
        try await assertVideoDimensions(
            at: manifest.frontVideoURL,
            width: 80,
            height: 60
        )
        try await assertVideoDimensions(
            at: manifest.backVideoURL,
            width: 160,
            height: 120
        )
    }

    func testALLRUN9072RecorderRotationIsIndependentPerSide() async throws {
        let directory = try makeTemporaryDirectory(prefix: "ALLRUN9072-rotation")
        defer { try? FileManager.default.removeItem(at: directory) }

        let coordinator = makeVideoCoordinator(
            directory: directory,
            frontRotation: 90,
            backRotation: 0
        )
        let pixelBuffer = try makePixelBuffer(width: 160, height: 120)
        let videoFormat = try makeVideoFormat(for: pixelBuffer)
        try appendThreeVideoFrames(
            to: coordinator,
            pixelBuffer: pixelBuffer,
            format: videoFormat
        )

        let manifest = try await coordinator.finish()
        let frontTrack = try await videoTrack(at: manifest.frontVideoURL)
        let frontTransform = try await frontTrack.load(.preferredTransform)
        XCTAssertEqual(frontTransform.a, 0, accuracy: 0.001)
        XCTAssertEqual(frontTransform.b, 1, accuracy: 0.001)
        XCTAssertEqual(frontTransform.c, -1, accuracy: 0.001)
        XCTAssertEqual(frontTransform.d, 0, accuracy: 0.001)
        XCTAssertEqual(frontTransform.tx, 120, accuracy: 0.001)
        XCTAssertEqual(frontTransform.ty, 0, accuracy: 0.001)

        let backTrack = try await videoTrack(at: manifest.backVideoURL)
        let backTransform = try await backTrack.load(.preferredTransform)
        XCTAssertEqual(backTransform.a, 1, accuracy: 0.001)
        XCTAssertEqual(backTransform.b, 0, accuracy: 0.001)
        XCTAssertEqual(backTransform.c, 0, accuracy: 0.001)
        XCTAssertEqual(backTransform.d, 1, accuracy: 0.001)
        XCTAssertEqual(backTransform.tx, 0, accuracy: 0.001)
        XCTAssertEqual(backTransform.ty, 0, accuracy: 0.001)
    }

    private func makeTemporaryDirectory(prefix: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func makeVideoCoordinator(
        directory: URL,
        recordingConfiguration: DualRecordingConfiguration? = nil,
        frontRotation: CGFloat = 0,
        backRotation: CGFloat = 0
    ) -> DualCaptureRecordingCoordinator {
        DualCaptureRecordingCoordinator(
            frontURL: directory.appendingPathComponent("front.mov"),
            backURL: directory.appendingPathComponent("back.mov"),
            audioRoutes: [],
            frontAudioRouteID: nil,
            backAudioRouteID: nil,
            stemURLs: [:],
            videoCodec: .h264,
            hdrEnabled: false,
            frontFrameRate: 30,
            backFrameRate: 30,
            videoRotationAngle: 0,
            frontVideoRotationAngle: frontRotation,
            backVideoRotationAngle: backRotation,
            recordingConfiguration: recordingConfiguration
        )
    }

    private func appendThreeVideoFrames(
        to coordinator: DualCaptureRecordingCoordinator,
        pixelBuffer: CVPixelBuffer,
        format: CMVideoFormatDescription
    ) throws {
        for value in 0..<3 {
            let sample = try makeVideoSample(
                pixelBuffer: pixelBuffer,
                format: format,
                presentationTimeStamp: CMTime(value: Int64(value), timescale: 30)
            )
            coordinator.appendVideo(sample, side: .front)
            coordinator.appendVideo(sample, side: .back)
        }
    }

    private func videoTrack(at url: URL) async throws -> AVAssetTrack {
        let tracks = try await AVURLAsset(url: url).loadTracks(withMediaType: .video)
        return try XCTUnwrap(tracks.first)
    }

    private func assertVideoDimensions(
        at url: URL,
        width: Int,
        height: Int
    ) async throws {
        let track = try await videoTrack(at: url)
        let size = try await track.load(.naturalSize)
        XCTAssertEqual(Int(size.width.rounded()), width)
        XCTAssertEqual(Int(size.height.rounded()), height)
    }

    private func makePixelBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let pixelBuffer else {
            throw NSError(domain: "MultiCamCaptureRecorderTests", code: Int(status))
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
            throw NSError(domain: "MultiCamCaptureRecorderTests", code: Int(status))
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
            throw NSError(domain: "MultiCamCaptureRecorderTests", code: Int(status))
        }
        return sample
    }

    private func makeAudioSample(
        presentationTimeStamp: CMTime,
        sampleCount: Int
    ) throws -> CMSampleBuffer {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: 48_000,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2,
            mFramesPerPacket: 1,
            mBytesPerFrame: 2,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 16,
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
            throw NSError(domain: "MultiCamCaptureRecorderTests", code: Int(status))
        }

        let data = Data(repeating: 0, count: sampleCount * 2)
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
            throw NSError(domain: "MultiCamCaptureRecorderTests", code: Int(status))
        }
        status = try data.withUnsafeBytes { bytes in
            let source = try XCTUnwrap(bytes.baseAddress)
            return CMBlockBufferReplaceDataBytes(
                with: source,
                blockBuffer: blockBuffer,
                offsetIntoDestination: 0,
                dataLength: data.count
            )
        }
        guard status == kCMBlockBufferNoErr else {
            throw NSError(domain: "MultiCamCaptureRecorderTests", code: Int(status))
        }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: Int64(sampleCount), timescale: 48_000),
            presentationTimeStamp: presentationTimeStamp,
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        var sampleSize = 2
        status = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: format,
            sampleCount: sampleCount,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sample
        )
        guard status == noErr, let sample else {
            throw NSError(domain: "MultiCamCaptureRecorderTests", code: Int(status))
        }
        return sample
    }
}
