@preconcurrency import AVFoundation
import CameraContracts
import CoreVideo
import Foundation
import XCTest
@testable import CameraMediaProcessing

final class AirPodsMovieAudioTests: XCTestCase {
    func testRendersTwoIndependentlyNamedAudioTracksIntoMOV() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let video = directory.appendingPathComponent("source.mov")
        let phone = directory.appendingPathComponent("iphone.caf")
        let airPods = directory.appendingPathComponent("airpods.caf")
        let output = directory.appendingPathComponent("dual-audio.mov")
        let fixtureTransform = CGAffineTransform(rotationAngle: .pi / 2)
        try makeVideo(at: video, duration: 2, transform: fixtureTransform)
        try makeCAF(at: phone, duration: 2, frequency: 440)
        try makeCAF(at: airPods, duration: 2, frequency: 880)

        _ = try await AirPodsMovieAudio.render(
            source: video,
            destination: output,
            plan: plan(videoOrigin: 100, segments: [
                segment(phone, role: .iPhone, hostStart: 100, duration: 2),
                segment(airPods, role: .AirPods, hostStart: 100, duration: 2)
            ])
        )

        let asset = AVURLAsset(url: output)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(videoTracks.count, 1)
        XCTAssertEqual(audioTracks.count, 2)
        let namedMovie = AVMutableMovie(url: output, options: nil)
        let namedTracks = namedMovie.tracks(withMediaType: .audio)
        var names: [String] = []
        for track in namedTracks {
            if let item = track.metadata.first(where: { $0.identifier == .quickTimeUserDataTrackName }),
               let name = try await item.load(.stringValue) {
                names.append(name)
            }
        }
        XCTAssertEqual(Set(names), Set([AirPodsAudioJournal.Role.iPhone.rawValue,
                                        AirPodsAudioJournal.Role.AirPods.rawValue]))
        for track in audioTracks {
            let range = try await track.load(.timeRange)
            XCTAssertEqual(range.duration.seconds, 2, accuracy: 0.06)
            let samples = try readFloatSamples(from: track, in: asset)
            XCTAssertGreaterThan(samples.count, 90_000, "Each named track must contain its own signal samples.")
            let trackMetadata = try await track.load(.metadata)
            let nameItem = try XCTUnwrap(trackMetadata.first {
                $0.identifier == .quickTimeUserDataTrackName
            })
            let loadedRole = try await nameItem.load(.stringValue)
            let role = try XCTUnwrap(loadedRole)
            let expectedHz: Double
            switch role {
            case AirPodsAudioJournal.Role.iPhone.rawValue: expectedHz = 440
            case AirPodsAudioJournal.Role.AirPods.rawValue: expectedHz = 880
            default: XCTFail("Unexpected audio track name: \(role)"); continue
            }
            let measuredHz = positiveZeroCrossingFrequency(samples, sampleRate: 48_000)
            XCTAssertEqual(measuredHz, expectedHz, accuracy: 20,
                           "Each independently named output track must preserve its distinct source tone.")
        }

        let sourceAsset = AVURLAsset(url: video)
        let sourceVideoTracks = try await sourceAsset.loadTracks(withMediaType: .video)
        let sourceVideo = try XCTUnwrap(sourceVideoTracks.first)
        let outputVideo = try XCTUnwrap(videoTracks.first)
        let sourceTransform = try await sourceVideo.load(.preferredTransform)
        let outputTransform = try await outputVideo.load(.preferredTransform)
        XCTAssertEqual(outputTransform, sourceTransform,
                       "The audio mux must preserve the source video orientation transform.")
    }

    /// REVIEW1130 QK-02: the WAV copy (now with a writer-status check while waiting) still writes the whole take.
    func testAirPodsWAVLastsAsLongAsTheVideo() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let video = directory.appendingPathComponent("source.mov")
        let airPods = directory.appendingPathComponent("airpods.caf")
        let output = directory.appendingPathComponent("airpods.wav")
        try makeVideo(at: video, duration: 2)
        try makeCAF(at: airPods, duration: 2, frequency: 880)

        _ = try await AirPodsMovieAudio.renderAirPodsWAV(
            video: video, destination: output,
            plan: plan(videoOrigin: 100, segments: [segment(airPods, role: .AirPods, hostStart: 100, duration: 2)])
        )
        let duration = try await AVURLAsset(url: output).load(.duration)
        XCTAssertEqual(duration.seconds, 2, accuracy: 0.06)
    }

    func testPauseIsRemovedFromSeparateAudioSegments() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let video = directory.appendingPathComponent("source.mov")
        let first = directory.appendingPathComponent("phone-before-pause.caf")
        let second = directory.appendingPathComponent("phone-after-pause.caf")
        let output = directory.appendingPathComponent("pause-removed.mov")
        try makeVideo(at: video, duration: 2)
        try makeCAF(at: first, duration: 1, frequency: 440)
        try makeCAF(at: second, duration: 1, frequency: 440)
        let takePlan = plan(videoOrigin: 100, segments: [
            segment(first, role: .iPhone, hostStart: 100, duration: 1),
            segment(second, role: .iPhone, hostStart: 102, duration: 1)
        ], pauses: [AirPodsAudioJournal.PauseInterval(
            hostStartSeconds: 101, hostEndSeconds: 102
        )])

        _ = try await AirPodsMovieAudio.render(
            source: video,
            destination: output,
            plan: takePlan,
        )

        let asset = AVURLAsset(url: output)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(audioTracks.count, 1)
        let audioTrack = try XCTUnwrap(audioTracks.first)
        let range = try await audioTrack.load(.timeRange)
        XCTAssertEqual(range.start.seconds, 0, accuracy: 0.02)
        XCTAssertEqual(range.duration.seconds, 2, accuracy: 0.06)
    }

    func testCorrectedOutputOffsetDropsAudioPrerollAndRetainsClipDuration() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let video = directory.appendingPathComponent("source.mov")
        let phone = directory.appendingPathComponent("phone-preroll.caf")
        let output = directory.appendingPathComponent("offset.mov")
        try makeVideo(at: video, duration: 2)
        try makeCAF(at: phone, duration: 3, frequency: 440)

        _ = try await AirPodsMovieAudio.render(
            source: video,
            destination: output,
            plan: plan(videoOrigin: 100, segments: [
                segment(phone, role: .iPhone, hostStart: 99.5, duration: 3)
            ]),
            outputStartOffset: 0.5
        )

        let asset = AVURLAsset(url: output)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let audioTrack = try XCTUnwrap(audioTracks.first)
        let range = try await audioTrack.load(.timeRange)
        XCTAssertEqual(range.start.seconds, 0, accuracy: 0.02)
        XCTAssertEqual(range.duration.seconds, 2, accuracy: 0.06)
    }

    func testSlowMotionMultiplierKeepsAudioTrackAlignedToExportedVideoDuration() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let video = directory.appendingPathComponent("slow-source.mov")
        let phone = directory.appendingPathComponent("iphone.caf")
        let output = directory.appendingPathComponent("slow-dual-audio.mov")
        try makeVideo(at: video, duration: 2)
        try makeCAF(at: phone, duration: 2, frequency: 440)

        _ = try await AirPodsMovieAudio.render(
            source: video,
            destination: output,
            plan: plan(videoOrigin: 100, segments: [
                segment(phone, role: .iPhone, hostStart: 100, duration: 2)
            ]),
            durationMultiplier: 2
        )

        let asset = AVURLAsset(url: output)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(audioTracks.count, 1)
        let audioTrack = try XCTUnwrap(audioTracks.first)
        let range = try await audioTrack.load(.timeRange)
        XCTAssertEqual(range.duration.seconds, 2, accuracy: 0.06)
    }

    func testDeferredPlanStagesRecoverableCAFInputsAndRoundTripsTheirURLs() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let sourceCAF = directory.appendingPathComponent("source-phone.caf")
        try makeCAF(at: sourceCAF, duration: 0.25, frequency: 440)
        let sourceSegment = segment(sourceCAF, role: .iPhone, hostStart: 100, duration: 0.25)
        let sourcePlan = plan(videoOrigin: 100, segments: [sourceSegment])
        let jobDirectory = directory.appendingPathComponent("deferred-job", isDirectory: true)

        let stagedPlan = try sourcePlan.staged(in: jobDirectory)
        let stagedSegment = try XCTUnwrap(stagedPlan.take.tracks.first?.segments.first)
        XCTAssertTrue(stagedSegment.fileURL.path.hasPrefix(
            jobDirectory.appendingPathComponent("microphone-inputs", isDirectory: true).path
        ))
        XCTAssertTrue(FileManager.default.fileExists(atPath: stagedSegment.fileURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceCAF.path), "Staging must preserve the recoverable source take.")
        XCTAssertEqual(try Data(contentsOf: stagedSegment.fileURL), try Data(contentsOf: sourceCAF))

        let data = try JSONEncoder().encode(stagedPlan)
        let restored = try JSONDecoder().decode(AirPodsMovieAudioPlan.self, from: data)
        let restoredSegment = try XCTUnwrap(restored.take.tracks.first?.segments.first)
        XCTAssertEqual(restoredSegment.fileURL, stagedSegment.fileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: restoredSegment.fileURL.path))
    }

    func testRejectsMissingClockAnchorTakeFailureAndNonOverlappingAudio() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let video = directory.appendingPathComponent("source.mov")
        let phone = directory.appendingPathComponent("iphone.caf")
        try makeVideo(at: video, duration: 1)
        try makeCAF(at: phone, duration: 1, frequency: 440)

        do {
            _ = try await AirPodsMovieAudio.render(
                source: video,
                destination: directory.appendingPathComponent("no-anchor.mov"),
                plan: plan(videoOrigin: nil, segments: [segment(phone, role: .iPhone, hostStart: 0, duration: 1)])
            )
            XCTFail("Expected a missing clock anchor to fail")
        } catch let error as AirPodsMovieAudio.RenderError {
            XCTAssertTrue(error.localizedDescription.contains("clock anchor"))
        }

        let failed = AirPodsMovieAudioPlan(
            take: AirPodsAudioJournal.Take(mode: .dualRoute,
                tracks: [AirPodsAudioJournal.Track(role: .iPhone, inputUID: "iPhone",
                    segments: [segment(phone, role: .iPhone, hostStart: 0, duration: 1)])],
                failure: "Audio file write failed"),
            videoHostStartSeconds: 0
        )
        do {
            _ = try await AirPodsMovieAudio.render(
                source: video,
                destination: directory.appendingPathComponent("failed-take.mov"),
                plan: failed
            )
            XCTFail("Expected a failed audio take to fail")
        } catch let error as AirPodsMovieAudio.RenderError {
            XCTAssertEqual(error.localizedDescription, "Audio file write failed")
        }

        do {
            _ = try await AirPodsMovieAudio.render(
                source: video,
                destination: directory.appendingPathComponent("no-overlap.mov"),
                plan: plan(videoOrigin: 0, segments: [segment(phone, role: .iPhone, hostStart: 3, duration: 1)])
            )
            XCTFail("Expected non-overlapping audio to fail")
        } catch let error as AirPodsMovieAudio.RenderError {
            XCTAssertTrue(error.localizedDescription.contains("No microphone samples overlap"))
        }
    }

    func testRejectsMissingCAFSegmentWithoutCreatingOutput() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let video = directory.appendingPathComponent("source.mov")
        let missing = directory.appendingPathComponent("missing.caf")
        let output = directory.appendingPathComponent("missing-audio.mov")
        try makeVideo(at: video, duration: 1)

        do {
            _ = try await AirPodsMovieAudio.render(
                source: video,
                destination: output,
                plan: plan(videoOrigin: 100, segments: [segment(missing, role: .iPhone, hostStart: 100, duration: 1)])
            )
            XCTFail("Expected a missing CAF segment to fail")
        } catch {
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        }
    }

    private func plan(videoOrigin: Double?, segments: [AirPodsAudioJournal.Segment],
                      pauses: [AirPodsAudioJournal.PauseInterval] = []) -> AirPodsMovieAudioPlan {
        let tracks = Dictionary(grouping: segments, by: { $0.inputUID == "AirPods" ? AirPodsAudioJournal.Role.AirPods : .iPhone })
            .map { role, values in
                AirPodsAudioJournal.Track(role: role, inputUID: role.rawValue, segments: values)
            }
            .sorted { $0.role.rawValue < $1.role.rawValue }
        return AirPodsMovieAudioPlan(
            take: AirPodsAudioJournal.Take(mode: .dualRoute, tracks: tracks, pauseIntervals: pauses),
            videoHostStartSeconds: videoOrigin
        )
    }

    private func segment(_ url: URL, role: AirPodsAudioJournal.Role, hostStart: Double,
                         duration: Double) -> AirPodsAudioJournal.Segment {
        AirPodsAudioJournal.Segment(
            fileURL: url,
            hostStartSeconds: hostStart,
            frameCount: Int64(48_000 * duration),
            sampleRate: 48_000,
            inputUID: role.rawValue
        )
    }

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("AirPodsMovieAudioTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeCAF(at url: URL, duration: Double, frequency: Double) throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let file = try AVAudioFile(forWriting: url, settings: format.settings,
                                   commonFormat: .pcmFormatFloat32, interleaved: false)
        let frames = AVAudioFrameCount(48_000 * duration)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let samples = try XCTUnwrap(buffer.floatChannelData?.pointee)
        for index in 0..<Int(frames) {
            samples[index] = Float(sin(Double(index) * 2 * .pi * frequency / 48_000) * 0.4)
        }
        try file.write(from: buffer)
    }

    private func readFloatSamples(from track: AVAssetTrack, in asset: AVAsset) throws -> [Float] {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        guard reader.canAdd(output) else { throw fixtureError("cannot add PCM track reader") }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? fixtureError("cannot start PCM track reader") }

        var samples: [Float] = []
        while let sampleBuffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sampleBuffer) else {
                throw fixtureError("decoded audio sample has no PCM data")
            }
            let byteCount = CMBlockBufferGetDataLength(block)
            guard byteCount.isMultiple(of: MemoryLayout<Float>.size) else {
                throw fixtureError("decoded audio data is not packed float PCM")
            }
            let oldCount = samples.count
            samples.append(contentsOf: repeatElement(0, count: byteCount / MemoryLayout<Float>.size))
            let status = samples.withUnsafeMutableBytes { bytes in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: byteCount,
                                           destination: bytes.baseAddress!.advanced(by: oldCount * MemoryLayout<Float>.size))
            }
            guard status == kCMBlockBufferNoErr else { throw fixtureError("cannot copy decoded PCM samples") }
        }
        guard reader.status == .completed else { throw reader.error ?? fixtureError("PCM track reader did not complete") }
        return samples
    }

    private func positiveZeroCrossingFrequency(_ samples: [Float], sampleRate: Double) -> Double {
        guard samples.count > 1 else { return 0 }
        var crossings = 0
        for index in 1..<samples.count where samples[index - 1] <= 0 && samples[index] > 0 {
            crossings += 1
        }
        return Double(crossings) * sampleRate / Double(samples.count)
    }

    private func makeVideo(at url: URL, duration: Double, transform: CGAffineTransform = .identity) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 160,
            AVVideoHeightKey: 120
        ])
        input.transform = transform
        guard writer.canAdd(input) else { throw fixtureError("cannot add video input") }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? fixtureError("cannot start video writer") }
        writer.startSession(atSourceTime: .zero)
        let buffer = try makePixelBuffer(width: 160, height: 120)
        var formatDescription: CMVideoFormatDescription?
        let formatStatus = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: buffer,
            formatDescriptionOut: &formatDescription
        )
        guard formatStatus == noErr, let description = formatDescription else {
            throw fixtureError("cannot create video format description")
        }
        let count = Int((duration * 10).rounded())
        for frameIndex in 0..<count {
            let readinessDeadline = Date().addingTimeInterval(5)
            while !input.isReadyForMoreMediaData, Date() < readinessDeadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.005))
            }
            guard input.isReadyForMoreMediaData else {
                throw writer.error ?? fixtureError("video writer input did not become ready")
            }
            let pts = CMTime(value: Int64(frameIndex), timescale: 10)
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 10),
                                            presentationTimeStamp: pts, decodeTimeStamp: .invalid)
            var sample: CMSampleBuffer?
            let status = CMSampleBufferCreateReadyWithImageBuffer(
                allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescription: description,
                sampleTiming: &timing, sampleBufferOut: &sample
            )
            guard status == noErr, let sample, input.append(sample) else {
                throw writer.error ?? fixtureError("cannot append video fixture frame")
            }
        }
        input.markAsFinished()
        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting { semaphore.signal() }
        guard semaphore.wait(timeout: .now() + 10) == .success, writer.status == .completed else {
            throw writer.error ?? fixtureError("cannot finish video fixture")
        }
    }

    private func makePixelBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        var value: CVPixelBuffer?
        let status = CVPixelBufferCreate(kCFAllocatorDefault, width, height,
            kCVPixelFormatType_32BGRA, nil, &value)
        guard status == kCVReturnSuccess, let value else { throw fixtureError("cannot create pixel buffer") }
        CVPixelBufferLockBaseAddress(value, [])
        if let base = CVPixelBufferGetBaseAddress(value) {
            memset(base, 0x80, CVPixelBufferGetDataSize(value))
        }
        CVPixelBufferUnlockBaseAddress(value, [])
        return value
    }

    private func fixtureError(_ message: String) -> NSError {
        NSError(domain: "AirPodsMovieAudioTests", code: 1,
                userInfo: [NSLocalizedDescriptionKey: message])
    }
}
