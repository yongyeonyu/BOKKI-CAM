import AVFoundation
import CoreVideo
import XCTest
@testable import CameraMediaProcessing

/// QUEUEHOLD1102: an export holds still while the camera records, then finishes with every frame.
final class CompositedVideoWriterPauseTests: XCTestCase {
    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var on: Bool {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    private func makeMovie(frames: Int) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: 160, AVVideoHeightKey: 120
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 160, kCVPixelBufferHeightKey as String: 120
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for index in 0..<frames {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &buffer)
            adaptor.append(try XCTUnwrap(buffer), withPresentationTime: CMTime(value: CMTimeValue(index), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        return url
    }

    func testExportHoldsWhileGatedAndFinishesWithEveryFrame() async throws {
        let source = try await makeMovie(frames: 30)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        let asset = AVURLAsset(url: source)
        let track = try await asset.loadTracks(withMediaType: .video)[0]
        var configuration = AVVideoComposition.Configuration()
        configuration.renderSize = CGSize(width: 160, height: 120)
        configuration.frameDuration = CMTime(value: 1, timescale: 30)
        let composition = AVVideoComposition(configuration: {
            configuration.instructions = [{
                var instruction = AVVideoCompositionInstruction.Configuration()
                instruction.timeRange = CMTimeRange(start: .zero, duration: CMTime(value: 30, timescale: 30))
                instruction.layerInstructions = [AVVideoCompositionLayerInstruction(
                    configuration: AVVideoCompositionLayerInstruction.Configuration(assetTrack: track))]
                return AVVideoCompositionInstruction(configuration: instruction)
            }()]
            return configuration
        }())
        let hold = Flag()
        hold.on = true
        CompositedExportPause.install { hold.on }
        defer { CompositedExportPause.install { false } }
        let done = Flag()
        let duration = try await asset.load(.duration)
        let export = Task {
            try await CompositedVideoWriter.export(
                composition: asset, videoComposition: composition, mainVideoTrack: track, duration: duration,
                outputURL: output, metadata: [], requestedBitRate: nil, keepsSourceQuality: true, progress: nil)
            done.on = true
        }
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(done.on, "the export must wait while the camera records")
        XCTAssertTrue(CompositedExportPause.hasPausableExport)
        hold.on = false
        try await export.value
        XCTAssertFalse(CompositedExportPause.hasPausableExport)
        let result = AVURLAsset(url: output)
        let reader = try AVAssetReader(asset: result)
        let out = AVAssetReaderTrackOutput(track: try await result.loadTracks(withMediaType: .video)[0], outputSettings: nil)
        reader.add(out)
        reader.startReading()
        var frames = 0
        while let sample = out.copyNextSampleBuffer() { frames += CMSampleBufferGetNumSamples(sample) }
        XCTAssertEqual(frames, 30)
    }

    /// TLHANG1111: the crop a stopping take waits on finishes while the gate is still on.
    func testNonHoldingExportFinishesWhileGatedAndIsNotPausable() async throws {
        let source = try await makeMovie(frames: 11)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        let asset = AVURLAsset(url: source)
        let track = try await asset.loadTracks(withMediaType: .video)[0]
        var configuration = AVVideoComposition.Configuration()
        configuration.renderSize = CGSize(width: 120, height: 120)
        configuration.frameDuration = CMTime(value: 1, timescale: 30)
        var instruction = AVVideoCompositionInstruction.Configuration()
        instruction.timeRange = CMTimeRange(start: .zero, duration: CMTime(value: 11, timescale: 30))
        instruction.layerInstructions = [AVVideoCompositionLayerInstruction(
            configuration: AVVideoCompositionLayerInstruction.Configuration(assetTrack: track))]
        configuration.instructions = [AVVideoCompositionInstruction(configuration: instruction)]
        let composition = AVVideoComposition(configuration: configuration)
        CompositedExportPause.install { true }
        defer { CompositedExportPause.install { false } }
        let wrote = try await CompositedVideoWriter.exportKeepingSourceQuality(
            asset: asset, videoComposition: composition, outputURL: output, metadata: [], holdsForCapture: false)
        XCTAssertTrue(wrote)
        XCTAssertFalse(CompositedExportPause.hasPausableExport)
        let result = AVURLAsset(url: output)
        let reader = try AVAssetReader(asset: result)
        let out = AVAssetReaderTrackOutput(track: try await result.loadTracks(withMediaType: .video)[0], outputSettings: nil)
        reader.add(out)
        reader.startReading()
        var frames = 0
        while let sample = out.copyNextSampleBuffer() { frames += CMSampleBufferGetNumSamples(sample) }
        XCTAssertEqual(frames, 11)
    }
}
