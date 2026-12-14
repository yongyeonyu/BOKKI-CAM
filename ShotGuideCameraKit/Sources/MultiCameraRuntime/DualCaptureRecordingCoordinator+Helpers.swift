@preconcurrency import AVFoundation
import CameraContracts
import CameraCore
import CoreImage
import CoreMedia
import CoreVideo
import Foundation

/// W4 (LITE1103): extracted helper methods from `DualCaptureRecordingCoordinator`
/// so no single source file exceeds 2,000 lines.
extension DualCaptureRecordingCoordinator {
    /// WRITERKEY1126: `AVAssetWriterInput` raises an Objective-C exception for settings the writer cannot take.
    func writableVideoInput(
        _ writer: AVAssetWriter, settings: [String: Any], sourceFormatHint: CMFormatDescription? = nil
    ) throws -> AVAssetWriterInput {
        var canApply = false
        do {
            try runCatchingObjCException {
                canApply = writer.canApply(outputSettings: settings, forMediaType: .video)
            }
        } catch {
            throw captureErrorFactory("The multi-camera video writer cannot use these video settings.")
        }
        guard canApply else {
            throw captureErrorFactory("The multi-camera video writer cannot use these video settings.")
        }
        var created: AVAssetWriterInput?
        do {
            try runCatchingObjCException {
                created = AVAssetWriterInput(mediaType: .video, outputSettings: settings, sourceFormatHint: sourceFormatHint)
            }
        } catch {
            throw captureErrorFactory("The multi-camera video writer cannot use these video settings.")
        }
        guard let created else {
            throw captureErrorFactory("The multi-camera video writer cannot use these video settings.")
        }
        return created
    }

    /// REVMC1116 (#4): the scaled copy is taken from the adaptor's pool (recycled IOSurfaces, no
    /// per-frame allocation). Only before the writer has made its pool is a buffer created directly.
    func makeDownscaledPixelBuffer(
        from source: CVPixelBuffer,
        width: Int,
        height: Int,
        pool: CVPixelBufferPool?
    ) -> CVPixelBuffer? {
        guard width > 0, height > 0 else { return nil }
        var destination: CVPixelBuffer?
        let status: CVReturn
        if let pool {
            status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &destination)
        } else {
            status = CVPixelBufferCreate(
                kCFAllocatorDefault,
                width,
                height,
                kCVPixelFormatType_32BGRA,
                [
                    kCVPixelBufferIOSurfacePropertiesKey as String: [:],
                    kCVPixelBufferMetalCompatibilityKey as String: true
                ] as CFDictionary,
                &destination
            )
        }
        guard status == kCVReturnSuccess, let destination,
              CVPixelBufferGetWidth(destination) == width,
              CVPixelBufferGetHeight(destination) == height else { return nil }
        segmentRenderContext.render(CIImage(cvPixelBuffer: source), to: destination)
        return destination
    }

    func segmentURL(for side: DualCaptureCameraSide, index: Int) -> URL {
        let name = side == .front ? "front" : "back"
        return frontURL.deletingLastPathComponent()
            .appendingPathComponent("\(name).segment-\(String(format: "%04d", index)).mov")
    }

    func sampleTimestamp(_ sampleBuffer: CMSampleBuffer) -> CMTime? {
        let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        return timestamp.isNumeric ? timestamp : nil
    }
}
