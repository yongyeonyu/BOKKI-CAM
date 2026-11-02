@preconcurrency import AVFoundation
import CoreImage
import XCTest
@testable import CameraMediaProcessing

/// SAVEHW1101: opt-in. `WRITER_COLOR_SOURCE=<movie> WRITER_COLOR_OUT=<dir>` writes one movie through
/// the export preset and one through `CompositedVideoWriter`, same composition, to compare frames.
final class CompositedVideoWriterColorTests: XCTestCase {
    func testWriteBothWaysWhenRequested() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let source = environment["WRITER_COLOR_SOURCE"], let out = environment["WRITER_COLOR_OUT"] else {
            throw XCTSkip("Set WRITER_COLOR_SOURCE and WRITER_COLOR_OUT.")
        }
        let asset = AVURLAsset(url: URL(fileURLWithPath: source))
        let track = try await asset.loadTracks(withMediaType: .video)[0]
        let profile = CMFormatDescriptionGetExtensions(try await track.load(.formatDescriptions)[0]) as NSDictionary? ?? [:]
        let composition = try await AVMutableVideoComposition(applyingFiltersTo: asset) { request in
            AVCIImageFilteringResult(resultImage: request.sourceImage.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 0.2]))
        }
        composition.colorPrimaries = profile[kCMFormatDescriptionExtension_ColorPrimaries] as? String
        composition.colorTransferFunction = profile[kCMFormatDescriptionExtension_TransferFunction] as? String
        composition.colorYCbCrMatrix = profile[kCMFormatDescriptionExtension_YCbCrMatrix] as? String
        let preset = URL(fileURLWithPath: out).appendingPathComponent("preset.mov")
        let writer = URL(fileURLWithPath: out).appendingPathComponent("writer.mov")
        try? FileManager.default.removeItem(at: preset)
        try? FileManager.default.removeItem(at: writer)
        let exporter = try XCTUnwrap(AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHEVCHighestQuality))
        exporter.videoComposition = composition
        try await exporter.export(to: preset, as: .mov)
        try await CompositedVideoWriter.export(
            composition: asset, videoComposition: composition, mainVideoTrack: track,
            duration: try await asset.load(.duration), outputURL: writer, metadata: [],
            requestedBitRate: nil, keepsSourceQuality: true, progress: nil)
    }

    /// The shapes HUD, Dual Aspect and the stop-path crop hand over: a layer-instruction crop of a
    /// file, and the same crop of an `AVMutableComposition`. Rate follows the raster; audio stays.
    func testCropKeepsRatePerPixelWhenRequested() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let source = environment["WRITER_COLOR_SOURCE"], let out = environment["WRITER_COLOR_OUT"] else {
            throw XCTSkip("Set WRITER_COLOR_SOURCE and WRITER_COLOR_OUT.")
        }
        let asset = AVURLAsset(url: URL(fileURLWithPath: source))
        let track = try await asset.loadTracks(withMediaType: .video)[0]
        let duration = try await asset.load(.duration)
        let edit = AVMutableComposition()
        for type in [AVMediaType.video, .audio] {
            guard let sourceTrack = try await asset.loadTracks(withMediaType: type).first,
                  let target = edit.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            try target.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: sourceTrack, at: .zero)
        }
        let size = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let shown = CGRect(origin: .zero, size: size).applying(transform).standardized
        let render = CGSize(width: Int(shown.width / 2) * 2, height: Int(shown.width * 9 / 32) * 2)
        for (name, input, inputTrack) in [("crop-file", asset as AVAsset, track),
                                          ("crop-edit", edit as AVAsset, try await edit.loadTracks(withMediaType: .video)[0])] {
            var layer = AVVideoCompositionLayerInstruction.Configuration(assetTrack: inputTrack)
            layer.setTransform(transform.concatenating(CGAffineTransform(translationX: -shown.minX, y: -shown.minY - (shown.height - render.height) / 2)), at: .zero)
            var configuration = AVVideoComposition.Configuration()
            configuration.instructions = [AVVideoCompositionInstruction(configuration: .init(
                layerInstructions: [AVVideoCompositionLayerInstruction(configuration: layer)],
                timeRange: CMTimeRange(start: .zero, duration: duration)))]
            configuration.renderSize = render
            configuration.frameDuration = CMTime(value: 1, timescale: 30)
            let url = URL(fileURLWithPath: out).appendingPathComponent(name + ".mov")
            try? FileManager.default.removeItem(at: url)
            let wrote = try await CompositedVideoWriter.exportKeepingSourceQuality(
                asset: input, videoComposition: AVVideoComposition(configuration: configuration), outputURL: url,
                metadata: [], diagnostics: { print($0, $1) })
            XCTAssertTrue(wrote, name)
        }
    }
}
