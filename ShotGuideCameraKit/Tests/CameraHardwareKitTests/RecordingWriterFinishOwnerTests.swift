@preconcurrency import AVFoundation
import CameraHardwareKit
import CoreVideo
import Foundation
import Testing

struct RecordingWriterFinishOwnerTests {
    @Test func aRealVideoWriterFinishesWithoutLosingItsMovie() async throws {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent("RECSP1015A-writer-\(UUID())")
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: directory) }
        let url = directory.appendingPathComponent("take.mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64
        ])
        writer.add(input)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
            sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        #expect(CVPixelBufferCreate(kCFAllocatorDefault, 64, 64, kCVPixelFormatType_32BGRA,
            nil, &buffer) == kCVReturnSuccess)
        let pixel = try #require(buffer)
        CVPixelBufferLockBaseAddress(pixel, [])
        if let address = CVPixelBufferGetBaseAddress(pixel) {
            address.initializeMemory(as: UInt8.self, repeating: 0,
                count: CVPixelBufferGetBytesPerRow(pixel) * 64)
        }
        CVPixelBufferUnlockBaseAddress(pixel, [])
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while !input.isReadyForMoreMediaData, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(adaptor.append(pixel, withPresentationTime: .zero))
        writer.endSession(atSourceTime: CMTime(value: 1, timescale: 30))
        input.markAsFinished()
        let owner = RecordingWriterFinishOwner(writers: [writer])
        #expect(await owner.finish())
        #expect(writer.status == .completed)
        // RVWAP1015A: an error cleanup after a completed writer must not unlink it.
        #expect(RecordingWriterFinishOwner.cancelPreservingOutput(writer))
        let attributes = try manager.attributesOfItem(atPath: url.path)
        #expect((attributes[.size] as? NSNumber)?.intValue ?? 0 > 0)
        #expect(try manager.contentsOfDirectory(atPath: directory.path) == ["take.mov"])
    }
}
