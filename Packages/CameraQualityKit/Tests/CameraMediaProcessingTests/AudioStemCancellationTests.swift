@preconcurrency import AVFoundation
import CameraMediaProcessing
import XCTest

final class AudioStemCancellationTests: XCTestCase {
    func testAlreadyCancelledAlignmentDoesNoIOAndPreservesSource() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RELPKG1005-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("original.wav")
        let bytes = Data("user source must survive cancellation".utf8)
        try bytes.write(to: source)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await AudioStemBoundaryAligner.align(sourceURL: source, expectedDurationSeconds: 1)
        }
        do {
            _ = try await task.value
            XCTFail("A cancelled task must not open or decode the source")
        } catch is CancellationError {
            // RELPKG1005: cancellation wins before unsupported-file handling.
        }
        XCTAssertEqual(try Data(contentsOf: source), bytes)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["original.wav"])
    }

    func testReusableBufferKeepsPCMFramesAcrossFullAndPartialChunks() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RELPKG1005-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("original.wav")
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16,
            sampleRate: 48_000, channels: 1, interleaved: true))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32_000))
        buffer.frameLength = 32_000
        let samples = try XCTUnwrap(buffer.int16ChannelData)[0]
        for index in 0..<32_000 { samples[index] = Int16(index % 20_000 - 10_000) }
        let output = try AVAudioFile(forWriting: source, settings: format.settings,
            commonFormat: .pcmFormatInt16, interleaved: true)
        try output.write(from: buffer)
        output.close()
        let original = try Data(contentsOf: source)
        let frames = 2 * 8_192 + 113
        let result = try await AudioStemBoundaryAligner.align(sourceURL: source,
            expectedDurationSeconds: Double(frames) / 48_000)
        XCTAssertEqual(result.alignedFrameCount, Int64(frames))
        XCTAssertEqual(result.bitsPerChannel, 16)
        let aligned = try AVAudioFile(forReading: result.outputURL,
            commonFormat: .pcmFormatInt16, interleaved: true)
        let readback = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: aligned.processingFormat,
            frameCapacity: AVAudioFrameCount(frames)))
        try aligned.read(into: readback)
        XCTAssertEqual(readback.frameLength, AVAudioFrameCount(frames))
        let actual = try XCTUnwrap(readback.int16ChannelData)[0]
        for index in 0..<frames {
            XCTAssertEqual(actual[index], samples[index], "PCM prefix differs at \(index)")
        }
        XCTAssertEqual(try Data(contentsOf: source), original)
    }
}
