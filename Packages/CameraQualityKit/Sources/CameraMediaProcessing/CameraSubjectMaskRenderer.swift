import CoreImage
import Foundation
import Vision

/// PHAPQ01010: software aperture needs a foreground subject, including objects.
/// An empty person silhouette must never turn the whole image into background.
public enum CameraSubjectMaskRenderer {
    private static let validationContext = CIContext(options: [
        .cacheIntermediates: false, .useSoftwareRenderer: true
    ])

    public static func backgroundMask(
        for source: CIImage,
        usesCPUOnly: Bool = false,
        maximumDimension: CGFloat = 1024
    ) throws -> CIImage? {
        guard !source.extent.isEmpty else { return nil }
        let analysis = CameraPersonMaskRenderer.analysisImage(source, maximumDimension: maximumDimension)
        let request = VNGenerateForegroundInstanceMaskRequest()
        CameraPersonMaskRenderer.restrictToCPU(request, when: usesCPUOnly)
        let handler = VNImageRequestHandler(ciImage: analysis, options: [:])
        try handler.perform([request])
        guard let observation = request.results?.first, !observation.allInstances.isEmpty else { return nil }
        let foreground = CIImage(cvPixelBuffer: try observation.generateMask(forInstances: observation.allInstances))
        let background = CameraMaskCompositor.normalizedMask(foreground, to: source.extent)
            .applyingFilter("CIColorInvert")
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 1.5])
            .cropped(to: source.extent)
        return validatedBackgroundMask(background)
    }

    /// Sample on the segmentation/processing worker, never the display callback.
    /// Reject an all-background map and an all-foreground map with no blur region.
    public static func validatedBackgroundMask(_ mask: CIImage) -> CIImage? {
        guard !mask.extent.isEmpty else { return nil }
        let side = 64
        let extent = CGRect(x: 0, y: 0, width: side, height: side)
        // Clamp before resampling so transparent crop edges cannot look like a subject.
        let scaleX = extent.width / mask.extent.width
        let scaleY = extent.height / mask.extent.height
        let sample = mask.clampedToExtent().transformed(by: CGAffineTransform(
            a: scaleX, b: 0, c: 0, d: scaleY,
            tx: -mask.extent.minX * scaleX, ty: -mask.extent.minY * scaleY
        )).cropped(to: extent)
        var values = [Float](repeating: 0, count: side * side)
        values.withUnsafeMutableBytes {
            validationContext.render(sample, toBitmap: $0.baseAddress!,
                rowBytes: side * MemoryLayout<Float>.stride,
                bounds: extent, format: .Lf, colorSpace: nil)
        }
        let minimumCount = max(3, values.count / 200)
        var foregroundCount = 0
        var backgroundCount = 0
        for value in values where value.isFinite {
            if value < 0.5 { foregroundCount += 1 }
            else { backgroundCount += 1 }
        }
        guard foregroundCount >= minimumCount, backgroundCount >= minimumCount else { return nil }
        return mask
    }
}
