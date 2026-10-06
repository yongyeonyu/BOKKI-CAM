@preconcurrency import AVFoundation
import AVFAudio
import struct CameraCore.CaptureFormatDescriptor
import struct CameraCore.DualRecordingConfiguration
import CoreGraphics
import CoreVideo
@preconcurrency import CoreMedia
import CameraContracts
import MultiCameraRuntime
import XCTest

private struct QueuedSampleBuffer: @unchecked Sendable {
    let sampleBuffer: CMSampleBuffer
}

final class MultiCamCaptureRecorderTests: XCTestCase {
    func testACTPER1005DelayedSourceFramesRemainWritableAfterWriterReadiness() async throws {
        let directory = try makeTemporaryDirectory(prefix: "ACTPER1005-delayed-source")
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = CMClockGetHostTimeClock()
        let sourceStart = CMClockGetTime(clock) - CMTime(seconds: 2, preferredTimescale: 1_000_000)
        let coordinator = DualCaptureRecordingCoordinator(
            frontURL: directory.appendingPathComponent("front.mov"),
            backURL: directory.appendingPathComponent("back.mov"),
            audioRoutes: [], frontAudioRouteID: nil, backAudioRouteID: nil, stemURLs: [:],
            videoCodec: .h264, hdrEnabled: false, frontFrameRate: 30, backFrameRate: 30,
            videoRotationAngle: 0, synchronizationClock: clock, requestedCaptureStart: sourceStart)
        let pixels = try makePixelBuffer(width: 160, height: 120)
        let format = try makeVideoFormat(for: pixels)
        for frame in 0..<6 {
            let sample = try makeVideoSample(pixelBuffer: pixels, format: format,
                presentationTimeStamp: sourceStart + CMTime(value: Int64(frame), timescale: 30))
            coordinator.appendVideo(sample, side: .front)
            coordinator.appendVideo(sample, side: .back)
        }
        let result = try await coordinator.finish()
        XCTAssertGreaterThan(result.frontFrameCount, 0)
        XCTAssertGreaterThan(result.backFrameCount, 0)
        XCTAssertEqual(result.commonStartSeconds, sourceStart.seconds, accuracy: 0.001)
    }

    func testACTPER1005StopBoundaryExcludesMarkerFramesAndWaitsForBothSensors() throws {
        let directory = try makeTemporaryDirectory(prefix: "ACTPER1005-stop-boundary")
        defer { try? FileManager.default.removeItem(at: directory) }
        let origin = CMTime(value: 1, timescale: 1)
        let end = CMTime(value: 11, timescale: 10)
        let coordinator = DualCaptureRecordingCoordinator(
            frontURL: directory.appendingPathComponent("front.mov"),
            backURL: directory.appendingPathComponent("back.mov"),
            audioRoutes: [], frontAudioRouteID: nil, backAudioRouteID: nil, stemURLs: [:],
            videoCodec: .h264, hdrEnabled: false, frontFrameRate: 30, backFrameRate: 30,
            videoRotationAngle: 0, requestedCaptureStart: origin)
        let pixels = try makePixelBuffer(width: 160, height: 120)
        let format = try makeVideoFormat(for: pixels)
        let preStart = try makeVideoSample(pixelBuffer: pixels, format: format,
            presentationTimeStamp: origin - CMTime(value: 1, timescale: 30))
        let inside = try makeVideoSample(pixelBuffer: pixels, format: format,
            presentationTimeStamp: origin + CMTime(value: 1, timescale: 30))
        let marker = try makeVideoSample(pixelBuffer: pixels, format: format, presentationTimeStamp: end)
        coordinator.requestCaptureStop(at: end)
        XCTAssertFalse(coordinator.acceptsVideoSourceSample(preStart, side: .front))
        XCTAssertTrue(coordinator.acceptsVideoSourceSample(inside, side: .front))
        XCTAssertFalse(coordinator.acceptsVideoSourceSample(marker, side: .front))
        XCTAssertFalse(coordinator.captureStopBoundaryReached)
        XCTAssertFalse(coordinator.acceptsVideoSourceSample(marker, side: .back))
        XCTAssertTrue(coordinator.captureStopBoundaryReached)
    }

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
        _ = coordinator.appendAudio(initialAudio, routeID: route.routeID)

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

        let queuedAudio = QueuedSampleBuffer(
            sampleBuffer: try makeAudioSample(
                presentationTimeStamp: CMTime(value: 3, timescale: 30),
                sampleCount: 480
            )
        )
        let callbackQueue = DispatchQueue(label: "ALLRUN9072.audio-callback")
        let releaseCallback = DispatchSemaphore(value: 0)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            callbackQueue.async {
                continuation.resume()
                releaseCallback.wait()
                _ = coordinator.appendAudio(queuedAudio.sampleBuffer, routeID: route.routeID)
            }
        }
        coordinator.stopAcceptingSamples()
        releaseCallback.signal()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            callbackQueue.async {
                continuation.resume()
            }
        }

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

    func testMultiCamStopRejectsLateFrames() async throws {
        let directory = try makeTemporaryDirectory(prefix: "MCS-stop-late-frames")
        defer { try? FileManager.default.removeItem(at: directory) }
        let coordinator = makeVideoCoordinator(directory: directory)
        let pixelBuffer = try makePixelBuffer(width: 160, height: 120)
        let videoFormat = try makeVideoFormat(for: pixelBuffer)
        for index in [0, 1, 30] {
            if index == 30 { coordinator.stopAcceptingSamples() }
            let sample = try makeVideoSample(
                pixelBuffer: pixelBuffer,
                format: videoFormat,
                presentationTimeStamp: CMTime(value: Int64(index), timescale: 30)
            )
            coordinator.appendVideo(sample, side: .front)
            coordinator.appendVideo(sample, side: .back)
        }
        let result = try await coordinator.finish()
        XCTAssertEqual(result.frontFrameCount, 2)
        XCTAssertEqual(result.backFrameCount, 2)
    }

    func testMultiCamSegmentMergePreservesCompatibleVideoAndHandlesFormatChanges() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MCSAV90501-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let coordinator = DualCaptureRecordingCoordinator(
            frontURL: directory.appendingPathComponent("front.mov"),
            backURL: directory.appendingPathComponent("back.mov"),
            audioRoutes: [], frontAudioRouteID: nil, backAudioRouteID: nil,
            stemURLs: [:], videoCodec: .h264, hdrEnabled: false,
            frontFrameRate: 30, backFrameRate: 30, videoRotationAngle: 0
        )
        let rotation = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 120, ty: 0)
        let audioURL = directory.appendingPathComponent("tone.wav")
        try makeWAV(at: audioURL, duration: 0.1)
        let audioAsset = AVURLAsset(url: audioURL)
        defer { withExtendedLifetime(audioAsset) {} }
        let audioTracks = try await audioAsset.loadTracks(withMediaType: .audio)
        let sourceAudio = try XCTUnwrap(audioTracks.first)
        for mixedSize in [false, true] {
            let first = directory.appendingPathComponent("first-\(mixedSize).mov")
            let second = directory.appendingPathComponent("second-\(mixedSize).mov")
            let output = directory.appendingPathComponent("merged-\(mixedSize).mov")
            try makeVideoFixture(at: first, width: 160, height: 120, transform: rotation)
            try makeVideoFixture(
                at: second,
                width: mixedSize ? 80 : 160,
                height: 120,
                transform: rotation
            )
            for segment in [first, second] {
                let raw = segment.appendingPathExtension("raw.mov")
                try FileManager.default.moveItem(at: segment, to: raw)
                let rawAsset = AVURLAsset(url: raw)
                let rawTracks = try await rawAsset.loadTracks(withMediaType: .video)
                let rawVideo = try XCTUnwrap(rawTracks.first)
                let rawDuration = try await rawAsset.load(.duration)
                let composition = AVMutableComposition()
                let video = try XCTUnwrap(composition.addMutableTrack(
                    withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid
                ))
                let audio = try XCTUnwrap(composition.addMutableTrack(
                    withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid
                ))
                let range = CMTimeRange(start: .zero, duration: rawDuration)
                try video.insertTimeRange(range, of: rawVideo, at: .zero)
                video.preferredTransform = rotation
                try audio.insertTimeRange(range, of: sourceAudio, at: .zero)
                let exporter = try XCTUnwrap(AVAssetExportSession(
                    asset: composition, presetName: AVAssetExportPresetPassthrough
                ))
                try await exporter.export(to: segment, as: .mov)
            }
            let source = AVURLAsset(url: first)
            let firstDuration = try await source.load(.duration)
            let secondDuration = try await AVURLAsset(url: second).load(.duration)
            try await coordinator.mergeVideoSegments([first, second], to: output, side: "front")
            let merged = AVURLAsset(url: output)
            let tracks = try await merged.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(tracks.first)
            let duration = try await merged.load(.duration)
            let mergedAudioTracks = try await merged.loadTracks(withMediaType: .audio)
            XCTAssertEqual(mergedAudioTracks.count, 1)
            let mergedAudio = try XCTUnwrap(mergedAudioTracks.first)
            let audioRange = try await mergedAudio.load(.timeRange)
            XCTAssertEqual(audioRange.duration.seconds, duration.seconds, accuracy: 1.0 / 30)
            let transform = try await track.load(.preferredTransform)
            let size = try await track.load(.naturalSize)
            XCTAssertEqual(tracks.count, 1)
            XCTAssertEqual(duration.seconds, (firstDuration + secondDuration).seconds, accuracy: 1.0 / 30)
            let displaySize = CGRect(origin: .zero, size: size).applying(transform).standardized.size
            XCTAssertEqual(displaySize.width, 120, accuracy: 1)
            XCTAssertEqual(displaySize.height, 160, accuracy: 1)
            if !mixedSize { XCTAssertEqual(transform, rotation) }
            let reader = try AVAssetReader(asset: merged)
            let decoded = AVAssetReaderTrackOutput(track: track, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
            reader.add(decoded)
            XCTAssertTrue(reader.startReading())
            var frameCount = 0
            while let sample = decoded.copyNextSampleBuffer() {
                XCTAssertNotNil(CMSampleBufferGetImageBuffer(sample))
                frameCount += 1
            }
            XCTAssertEqual(reader.status, .completed)
            XCTAssertEqual(frameCount, 6)
            XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: second.path))
        }
    }


    private func makeTemporaryDirectory(prefix: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func makeWAV(at url: URL, duration: TimeInterval) throws {
        let format = try XCTUnwrap(AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: 48_000,
            channels: 1,
            interleaved: true
        ))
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

    private func makeVideoFixture(
        at url: URL,
        width: Int,
        height: Int,
        transform: CGAffineTransform
    ) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 500_000,
                AVVideoExpectedSourceFrameRateKey: 30
            ]
        ])
        input.transform = transform
        guard writer.canAdd(input) else { throw MultiCameraRuntimeError.captureFailed("fixture input") }
        writer.add(input)
        guard writer.startWriting() else {
            throw writer.error ?? MultiCameraRuntimeError.captureFailed("fixture writer")
        }
        writer.startSession(atSourceTime: .zero)
        let pixelBuffer = try makePixelBuffer(width: width, height: height)
        let format = try makeVideoFormat(for: pixelBuffer)
        for index in 0..<3 {
            while !input.isReadyForMoreMediaData {
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            }
            let sample = try makeVideoSample(
                pixelBuffer: pixelBuffer,
                format: format,
                presentationTimeStamp: CMTime(value: Int64(index), timescale: 30)
            )
            guard input.append(sample) else {
                throw writer.error ?? MultiCameraRuntimeError.captureFailed("fixture sample")
            }
        }
        input.markAsFinished()
        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting { semaphore.signal() }
        guard semaphore.wait(timeout: .now() + 10) == .success,
              writer.status == .completed else {
            throw writer.error ?? MultiCameraRuntimeError.captureFailed("fixture finish")
        }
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
