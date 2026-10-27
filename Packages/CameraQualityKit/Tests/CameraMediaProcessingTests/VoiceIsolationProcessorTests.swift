@preconcurrency import AVFoundation
import XCTest
@testable import CameraMediaProcessing

// REVTOP1027: the isolation pass must keep the take's length (latency trimmed, tail flushed)
// so the processed voice stays in sync when it is muxed back under the picture.
final class VoiceIsolationProcessorTests: XCTestCase {
    func testIsolatedAudioKeepsTheSourceDuration() async throws {
        try XCTSkipUnless(VoiceIsolationProcessor.isAvailable, "AUSoundIsolation is not available here")
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoiceIsolation-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let source = directory.appendingPathComponent("source.caf")
        let seconds = 2.0
        try writeToneWithNoise(to: source, seconds: seconds)

        let output = directory.appendingPathComponent("isolated.m4a")
        let start = try await VoiceIsolationProcessor.isolateVoice(from: source, to: output)
        XCTAssertEqual(start, 0, accuracy: 0.001)

        let file = try AVAudioFile(forReading: output)
        let duration = Double(file.length) / file.processingFormat.sampleRate
        // AAC framing adds up to one packet (1024 frames ≈ 21 ms at 48 kHz) at the end.
        XCTAssertEqual(duration, seconds, accuracy: 0.05)
    }

    func testAMovieWithoutAudioIsRejected() async throws {
        try XCTSkipUnless(VoiceIsolationProcessor.isAvailable, "AUSoundIsolation is not available here")
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).caf")
        do {
            _ = try await VoiceIsolationProcessor.isolateVoice(
                from: missing,
                to: missing.appendingPathExtension("m4a")
            )
            XCTFail("Expected a failure for a file without audio")
        } catch {}
    }

    private func writeToneWithNoise(to url: URL, seconds: Double) throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let frames = AVAudioFrameCount(seconds * 48_000)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        var seed: UInt32 = 1
        for index in 0..<Int(frames) {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let noise = Float(Int32(bitPattern: seed)) / Float(Int32.max) * 0.05
            samples[index] = 0.2 * sin(Float(index) * 2 * .pi * 220 / 48_000) + noise
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
    }
}
