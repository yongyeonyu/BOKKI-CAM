@preconcurrency import AVFoundation
import XCTest
@testable import CameraMediaProcessing

// REALTIME1116: the live Voice Clear file must be as long as what the microphone delivered, gaps included, so it can
// replace the take's audio without moving the voice against the picture.
final class LiveVoiceIsolationWriterTests: XCTestCase {
    func testLiveVoiceKeepsTheCapturedDuration() async throws {
        try XCTSkipUnless(LiveVoiceIsolationWriter.isAvailable, "AUSoundIsolation is not available here")
        let result = try await feed(seconds: 2, sampleRate: 48_000, gapAfterSeconds: nil, backlog: 10_000)
        XCTAssertEqual(result.firstSampleSeconds, 100, accuracy: 0.0001)
        XCTAssertEqual(result.audioSeconds, 2, accuracy: 0.03)
        XCTAssertEqual(try duration(result.url), 2, accuracy: 0.05)
        XCTAssertEqual(result.silencedBuffers, 0)
    }

    func testABurstTheModelCannotTakeIsSilenceOfTheSameLength() async throws {
        try XCTSkipUnless(LiveVoiceIsolationWriter.isAvailable, "AUSoundIsolation is not available here")
        // Two seconds handed over at once, far faster than the model starts: the overflow is silence, not lost time.
        let result = try await feed(seconds: 2, sampleRate: 48_000, gapAfterSeconds: nil, backlog: 4)
        XCTAssertGreaterThan(result.silencedBuffers, 0)
        XCTAssertEqual(try duration(result.url), 2, accuracy: 0.05)
    }

    func testAConvertedMicrophoneWithAGapStaysInPlace() async throws {
        try XCTSkipUnless(LiveVoiceIsolationWriter.isAvailable, "AUSoundIsolation is not available here")
        // 44.1 kHz input, and half a second missing after the first second.
        let result = try await feed(seconds: 2, sampleRate: 44_100, gapAfterSeconds: 1, backlog: 10_000)
        XCTAssertEqual(try duration(result.url), 2.5, accuracy: 0.06)
    }

    func testNoAudioIsAFailure() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).m4a")
        let writer = LiveVoiceIsolationWriter(outputURL: url) { $0.seconds }
        do { _ = try await writer.finish(); XCTFail("Expected a failure without audio") } catch {}
    }

    /// REVIEW1130 QK-04: a failed finish does not leave a voice file in temp (the writer owns its output URL).
    func testAFailedFinishRemovesItsOutputFile() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).m4a")
        XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: Data([0, 1, 2])))
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let writer = LiveVoiceIsolationWriter(outputURL: url) { $0.seconds }
        do { _ = try await writer.finish(); XCTFail("Expected a failure without audio") } catch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    /// SPEED11130 QK-01: the movie drops a paused span, so the live voice must too (it used to keep the paused
    /// samples, or fill the pause with silence, and run ahead of the picture after every resume).
    func testAPausedSpanIsLeftOutLikeTheMovie() async throws {
        try XCTSkipUnless(LiveVoiceIsolationWriter.isAvailable, "AUSoundIsolation is not available here")
        // 3 s delivered: 1 s, 1 s while paused, then 1.5 s of host time later (a gap) 1 s more after resume.
        let result = try await feed(seconds: 3, sampleRate: 48_000, gapAfterSeconds: nil, backlog: 10_000,
                                    pause: (from: 1, to: 2, gapAfterResume: 1.5))
        XCTAssertEqual(try duration(result.url), 2, accuracy: 0.06)
        XCTAssertEqual(result.audioSeconds, 2, accuracy: 0.06)
    }

    private func feed(seconds: Double, sampleRate: Double, gapAfterSeconds: Double?, backlog: Int,
                      pause: (from: Double, to: Double, gapAfterResume: Double)? = nil) async throws -> LiveVoiceIsolationWriter.Result {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LiveVoice-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let writer = LiveVoiceIsolationWriter(outputURL: directory.appendingPathComponent("live.m4a"),
                                              maximumBacklog: backlog) { $0.seconds }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1))
        let chunk = 1_024
        let total = Int(seconds * sampleRate)
        var index = 0
        var time = 100.0
        var seed: UInt32 = 1
        while index < total {
            let frames = min(chunk, total - index)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
            buffer.frameLength = AVAudioFrameCount(frames)
            let samples = try XCTUnwrap(buffer.floatChannelData?[0])
            for offset in 0..<frames {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                samples[offset] = 0.2 * sin(Float(index + offset) * 2 * .pi * 220 / Float(sampleRate))
                    + Float(Int32(bitPattern: seed)) / Float(Int32.max) * 0.05
            }
            if let pause {
                let at = Double(index) / sampleRate
                if at >= pause.from, at < pause.to { writer.setPaused(true) }
                if at >= pause.to, Double(index - frames) / sampleRate < pause.to {
                    writer.setPaused(false)
                    time += pause.gapAfterResume
                }
            }
            writer.append(try sample(buffer, at: time))
            index += frames
            time += Double(frames) / sampleRate
            if let gap = gapAfterSeconds, index >= Int(gap * sampleRate), index - frames < Int(gap * sampleRate) {
                time += 0.5
            }
        }
        return try await writer.finish()
    }

    private func sample(_ buffer: AVAudioPCMBuffer, at seconds: Double) throws -> CMSampleBuffer {
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(buffer.format.sampleRate)),
                                        presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: 48_000),
                                        decodeTimeStamp: .invalid)
        var output: CMSampleBuffer?
        XCTAssertEqual(CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil,
                                            refcon: nil, formatDescription: buffer.format.formatDescription,
                                            sampleCount: CMItemCount(buffer.frameLength), sampleTimingEntryCount: 1,
                                            sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil,
                                            sampleBufferOut: &output), noErr)
        let sample = try XCTUnwrap(output)
        XCTAssertEqual(CMSampleBufferSetDataBufferFromAudioBufferList(sample, blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil, flags: 0, bufferList: buffer.audioBufferList), noErr)
        return sample
    }

    private func duration(_ url: URL) throws -> Double {
        let file = try AVAudioFile(forReading: url)
        return Double(file.length) / file.processingFormat.sampleRate
    }
}
