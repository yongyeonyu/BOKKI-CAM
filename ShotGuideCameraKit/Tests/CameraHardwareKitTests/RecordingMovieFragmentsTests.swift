@preconcurrency import AVFoundation
import CameraCore
import CameraHardwareKit
import CoreVideo
import Foundation
import Testing

/// AUDIT1113 (A1): a real-time writer configured by `RecordingMovieFragments` leaves a playable
/// file when it never finishes, and an ordinary movie when it does.
struct RecordingMovieFragmentsTests {
    static let writtenSeconds = 12.0   // more than two production fragment intervals
    static let sessionStart = CMTime(value: 86_400, timescale: 1)   // a capture-clock epoch, like MultiCam

    @Test func anAbandonedWriterLeavesAFilePlayableUpToItsLastFragment() async throws {
        let fixture = try MovieWriterFixture()
        defer { fixture.remove() }
        let writer = try await fixture.writeVideoAndAudio(seconds: Self.writtenSeconds, start: Self.sessionStart)
        // Simulated process death: snapshot the bytes the live writer has put on disk.
        let snapshot = try await fixture.settledCopy(of: writer.outputURL, named: "killed.mov")
        try await Self.expectPlayable(snapshot, atLeast: Self.writtenSeconds - RecordingMovieFragments.realTimeIntervalSeconds,
                                      audio: true)
        writer.cancelWriting()
    }

    /// Control: the same abandoned take without fragments (the code before AUDIT1113) is lost.
    @Test func withoutFragmentsTheSameAbandonedTakeIsUnplayable() async throws {
        let fixture = try MovieWriterFixture()
        defer { fixture.remove() }
        let writer = try await fixture.writeVideoAndAudio(seconds: Self.writtenSeconds, start: Self.sessionStart,
                                                          fragmented: false)
        let snapshot = try await fixture.settledCopy(of: writer.outputURL, named: "killed.mov")
        #expect(!MovieWriterFixture.topLevelAtoms(snapshot).contains("moov"))
        #expect(((try? await AVURLAsset(url: snapshot).load(.isPlayable)) ?? false) == false)
        writer.cancelWriting()
    }

    @Test func abandoningAWritingWriterHandsOffAPlayableRecoveryFile() async throws {
        let fixture = try MovieWriterFixture()
        defer { fixture.remove() }
        let writer = try await fixture.writeVideoAndAudio(seconds: Self.writtenSeconds, start: Self.sessionStart)
        try await Task.sleep(for: .milliseconds(300))
        let recovery = try #require(RecordingWriterFinishOwner.preservedOutput(cancelling: writer))
        #expect(writer.status == .cancelled)
        #expect(!FileManager.default.fileExists(atPath: writer.outputURL.path)) // cancelWriting unlinked it
        #expect(CaptureCallbackDeadline.isIncompleteOutputRecovery(recovery))
        #expect(recovery.deletingLastPathComponent() == writer.outputURL.deletingLastPathComponent())
        #expect(recovery.pathExtension == "mov")
        try await Self.expectPlayable(recovery, atLeast: Self.writtenSeconds - RecordingMovieFragments.realTimeIntervalSeconds,
                                      audio: true)
    }

    @Test func aRecorderOwnedFailureFinishesTheWriterIntoACompleteRecoveryMovie() async throws {
        let fixture = try MovieWriterFixture()
        defer { fixture.remove() }
        let writer = try await fixture.writeVideoAndAudio(seconds: Self.writtenSeconds, start: Self.sessionStart)
        let recovery = try #require(await RecordingWriterFinishOwner.finishPreservingOutput(writer))
        #expect(writer.status == .completed)
        #expect(!FileManager.default.fileExists(atPath: writer.outputURL.path))
        #expect(CaptureCallbackDeadline.isIncompleteOutputRecovery(recovery))
        try await Self.expectRegularMovie(recovery, seconds: Self.writtenSeconds, audio: true)
    }

    @Test func aNormallyFinishedFragmentedWriterIsAnOrdinaryMovie() async throws {
        let fixture = try MovieWriterFixture()
        defer { fixture.remove() }
        let writer = try await fixture.writeVideoAndAudio(seconds: Self.writtenSeconds, start: Self.sessionStart)
        writer.inputs.forEach { $0.markAsFinished() }
        #expect(await RecordingWriterFinishOwner(writers: [writer]).finish())
        #expect(writer.status == .completed)
        try await Self.expectRegularMovie(writer.outputURL, seconds: Self.writtenSeconds, audio: true)
        // A completed writer is never re-linked or unlinked by error cleanup.
        #expect(RecordingWriterFinishOwner.preservedOutput(cancelling: writer) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.directory.path) == ["take.mov"])
    }

    @Test func fragmentsAreOnlyConfiguredForMovieContainersBeforeWriting() throws {
        let fixture = try MovieWriterFixture()
        defer { fixture.remove() }
        let wav = try AVAssetWriter(outputURL: fixture.directory.appendingPathComponent("stem.wav"), fileType: .wav)
        RecordingMovieFragments.apply(to: wav)
        #expect(!wav.movieFragmentInterval.isValid)
        let mov = try AVAssetWriter(outputURL: fixture.directory.appendingPathComponent("a.mov"), fileType: .mov)
        RecordingMovieFragments.apply(to: mov)
        #expect(mov.movieFragmentInterval == RecordingMovieFragments.realTimeInterval)
        #expect(mov.initialMovieFragmentInterval.seconds == RecordingMovieFragments.initialIntervalSeconds)
    }

    /// A take killed before its first 5 s fragment still has a movie header after 1 s.
    @Test func aShortAbandonedTakeIsStillPlayable() async throws {
        let fixture = try MovieWriterFixture()
        defer { fixture.remove() }
        let writer = try await fixture.writeVideoAndAudio(seconds: 3.5, start: Self.sessionStart)
        let snapshot = try await fixture.settledCopy(of: writer.outputURL, named: "killed.mov")
        try await Self.expectPlayable(snapshot, atLeast: RecordingMovieFragments.initialIntervalSeconds, audio: true)
        writer.cancelWriting()
    }

    @Test func timeLapseFragmentsBoundRealTimeLossNotMediaTime() {
        func frames(_ capture: Double, _ fps: Double = 30) -> Double {
            RecordingMovieFragments.timeLapseInterval(captureIntervalSeconds: capture, playbackFrameRate: fps).seconds * fps
        }
        #expect(abs(frames(0.5) - 10) < 0.01)   // 10 frames = 5 s of real time
        #expect(abs(frames(1) - 5) < 0.01)
        #expect(abs(frames(2) - 2) < 0.01)
        for capture in [5.0, 10, 30] { #expect(abs(frames(capture) - 1) < 0.01) }   // one frame per fragment
        #expect(RecordingMovieFragments.timeLapseInterval(captureIntervalSeconds: .nan, playbackFrameRate: 0).seconds > 0)
    }

    @Test func recoveryNamesFollowOneContract() {
        let directory = URL(fileURLWithPath: "/tmp/take", isDirectory: true)
        #expect(CaptureCallbackDeadline.isIncompleteOutputRecovery(
            directory.appendingPathComponent("front.segment-0000.unfinished-\(UUID().uuidString).mov")))
        #expect(CaptureCallbackDeadline.isIncompleteOutputRecovery(
            directory.appendingPathComponent("microphone.unfinished-\(UUID().uuidString).wav")))
        #expect(!CaptureCallbackDeadline.isIncompleteOutputRecovery(directory.appendingPathComponent("front.segment-0000.mov")))
        #expect(!CaptureCallbackDeadline.isIncompleteOutputRecovery(directory.appendingPathComponent("a.unfinished-x.mov")))
    }

    static func expectPlayable(_ url: URL, atLeast minimumSeconds: Double, audio: Bool) async throws {
        let asset = AVURLAsset(url: url)
        #expect(try await asset.load(.isPlayable))
        #expect(try await asset.loadTracks(withMediaType: .video).count == 1)
        if audio { #expect(try await asset.loadTracks(withMediaType: .audio).count == 1) }
        let duration = try await asset.load(.duration).seconds
        #expect(duration >= minimumSeconds, "abandoned duration \(duration) s")
        try await expectOrientationAndMetadata(asset)
    }

    /// The first fragment's movie header already carries the track transform and writer metadata.
    static func expectOrientationAndMetadata(_ asset: AVURLAsset) async throws {
        let video = try #require(try await asset.loadTracks(withMediaType: .video).first)
        #expect(try await video.load(.preferredTransform) == MovieWriterFixture.portrait)
        let software = AVMetadataItem.metadataItems(from: try await asset.load(.metadata),
                                                    filteredByIdentifier: .quickTimeMetadataSoftware)
        #expect(try await software.first?.load(.stringValue) == "AUDIT1113")
    }

    static func expectRegularMovie(_ url: URL, seconds: Double, audio: Bool) async throws {
        let asset = AVURLAsset(url: url)
        #expect(try await asset.load(.isPlayable))
        #expect(try await !asset.load(.containsFragments))
        #expect(!MovieWriterFixture.topLevelAtoms(url).contains("moof"))
        let video = try #require(try await asset.loadTracks(withMediaType: .video).first)
        if audio { #expect(try await asset.loadTracks(withMediaType: .audio).count == 1) }
        let range = try await video.load(.timeRange)
        #expect(abs(range.start.seconds) < 0.001)   // the session epoch is not baked into the movie
        #expect(abs(range.duration.seconds - seconds) < 0.1, "video duration \(range.duration.seconds)")
        #expect(abs(try await asset.load(.duration).seconds - seconds) < 0.1)
        try await expectOrientationAndMetadata(asset)
    }
}

/// A small H.264 + AAC writer configured exactly like the app's real-time writers.
struct MovieWriterFixture {
    let directory: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("AUDIT1113-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func remove() { try? FileManager.default.removeItem(at: directory) }

    func writeVideoAndAudio(seconds: Double, start: CMTime, fragmented: Bool = true) async throws -> AVAssetWriter {
        let writer = try AVAssetWriter(outputURL: directory.appendingPathComponent("take.mov"), fileType: .mov)
        if fragmented { RecordingMovieFragments.apply(to: writer) }
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 120,
            AVVideoCompressionPropertiesKey: [AVVideoAllowFrameReorderingKey: false]
        ])
        video.expectsMediaDataInRealTime = true
        video.transform = Self.portrait   // app writers bake orientation into the track
        let item = AVMutableMetadataItem()
        item.identifier = .quickTimeMetadataSoftware
        item.value = "AUDIT1113" as NSString
        writer.metadata = [item]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 160, kCVPixelBufferHeightKey as String: 120
        ])
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000
        ])
        audio.expectsMediaDataInRealTime = true
        writer.add(video)
        writer.add(audio)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: start)
        let audioFormat = try Self.pcmFormat()
        let frames = Int(seconds * 30)
        var audioCursor = 0
        for frame in 0..<frames {
            try await waitUntilReady(video)
            let pts = start + CMTime(value: CMTimeValue(frame), timescale: 30)
            guard let pool = adaptor.pixelBufferPool else { throw CocoaError(.fileWriteUnknown) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer)
            let pixels = try #require(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            memset(CVPixelBufferGetBaseAddress(pixels), Int32(frame % 251), CVPixelBufferGetDataSize(pixels))
            CVPixelBufferUnlockBaseAddress(pixels, [])
            #expect(adaptor.append(pixels, withPresentationTime: pts))
            // Interleave 1/30 s of audio per frame, as a live capture would.
            let audioEnd = (frame + 1) * 1_600
            while audioCursor < audioEnd {
                try await waitUntilReady(audio)
                let sample = try Self.silence(format: audioFormat, frames: 1_024,
                    at: start + CMTime(value: CMTimeValue(audioCursor), timescale: 48_000))
                #expect(audio.append(sample))
                audioCursor += 1_024
            }
        }
        return writer
    }

    /// The writer flushes on its own queue; copy once the file stops growing.
    func settledCopy(of url: URL, named name: String) async throws -> URL {
        var size = -1
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(100))
            let current = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
            if current == size { break }
            size = current
        }
        let copy = directory.appendingPathComponent(name)
        try FileManager.default.copyItem(at: url, to: copy)
        return copy
    }

    private func waitUntilReady(_ input: AVAssetWriterInput) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !input.isReadyForMoreMediaData {
            guard ContinuousClock.now < deadline else { throw CocoaError(.fileWriteUnknown) }
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    static let portrait = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 120, ty: 0)

    static func pcmFormat() throws -> CMAudioFormatDescription {
        var description = AudioStreamBasicDescription(
            mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1,
            mBitsPerChannel: 16, mReserved: 0)
        var format: CMAudioFormatDescription?
        let status = CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &description,
            layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil,
            formatDescriptionOut: &format)
        guard status == noErr, let format else { throw NSError(domain: "AUDIT1113", code: Int(status)) }
        return format
    }

    static func silence(format: CMAudioFormatDescription, frames: Int, at pts: CMTime) throws -> CMSampleBuffer {
        var block: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil,
            blockLength: frames * 2, blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
            offsetToData: 0, dataLength: frames * 2, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard status == noErr, let block else { throw NSError(domain: "AUDIT1113", code: Int(status)) }
        CMBlockBufferFillDataBytes(with: 0, blockBuffer: block, offsetIntoDestination: 0, dataLength: frames * 2)
        var sample: CMSampleBuffer?
        status = CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: kCFAllocatorDefault,
            dataBuffer: block, formatDescription: format, sampleCount: frames, presentationTimeStamp: pts,
            packetDescriptions: nil, sampleBufferOut: &sample)
        guard status == noErr, let sample else { throw NSError(domain: "AUDIT1113", code: Int(status)) }
        return sample
    }

    static func topLevelAtoms(_ url: URL) -> [String] {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return [] }
        var offset = 0
        var atoms: [String] = []
        while offset + 8 <= data.count {
            func integer(_ range: Range<Int>) -> UInt64 { data[range].reduce(0) { $0 << 8 | UInt64($1) } }
            var size = Int(integer(offset..<offset + 4))
            atoms.append(String(bytes: data[offset + 4..<offset + 8], encoding: .ascii) ?? "?")
            if size == 1, offset + 16 <= data.count { size = Int(integer(offset + 8..<offset + 16)) }
            if size == 0 { break }
            guard size >= 8 else { break }
            offset += size
        }
        return atoms
    }
}
