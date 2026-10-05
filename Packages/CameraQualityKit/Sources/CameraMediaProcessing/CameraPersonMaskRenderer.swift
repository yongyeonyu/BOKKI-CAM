import CoreImage
import CoreVideo
import Foundation
import Vision

public enum CameraPersonMaskRenderer {
    public static func backgroundMask(
        for source: CIImage,
        quality: VNGeneratePersonSegmentationRequest.QualityLevel,
        usesCPUOnly: Bool = false,
        maximumDimension: CGFloat = 0,
        requiresPerson: Bool = false,
        feathersEdges: Bool = true
    ) throws -> CIImage? {
        guard !source.extent.isEmpty else { return nil }

        let request = VNGeneratePersonSegmentationRequest()
        request.usesCPUOnly = usesCPUOnly
        request.qualityLevel = quality
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        let handler = VNImageRequestHandler(
            ciImage: analysisImage(source, maximumDimension: maximumDimension),
            options: [:]
        )
        try handler.perform([request])
        guard let observation = request.results?.first else { return nil }
        // PORTRA1003: Vision can return an empty person mask. Portrait must
        // leave the scene sharp rather than treating the entire scene as background.
        if requiresPerson, !containsPerson(observation.pixelBuffer) { return nil }

        let personMask = CIImage(cvPixelBuffer: observation.pixelBuffer)
        let background = CameraMaskCompositor.normalizedMask(personMask, to: source.extent)
            .applyingFilter("CIColorInvert")
        // PORQLT1004: Portrait owns a single canonical feather. Keep the
        // established smoothing for generic LUT/video consumers.
        guard feathersEdges else { return background.cropped(to: source.extent) }
        return background
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 1.5])
            .cropped(to: source.extent)
    }

    public static func containsPerson(_ mask: CVPixelBuffer) -> Bool {
        guard CVPixelBufferGetPixelFormatType(mask) == kCVPixelFormatType_OneComponent8,
              CVPixelBufferLockBaseAddress(mask, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mask) else { return false }
        let width = CVPixelBufferGetWidth(mask)
        let height = CVPixelBufferGetHeight(mask)
        let stride = CVPixelBufferGetBytesPerRow(mask)
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var foreground = 0
        var samples = 0
        for y in Swift.stride(from: 0, to: height, by: max(1, height / 64)) {
            for x in Swift.stride(from: 0, to: width, by: max(1, width / 64)) {
                samples += 1
                if bytes[y * stride + x] >= 128 { foreground += 1 }
            }
        }
        return samples > 0 && foreground >= max(3, samples / 200)
    }

    public static func analysisImage(_ source: CIImage, maximumDimension: CGFloat) -> CIImage {
        let largest = max(source.extent.width, source.extent.height)
        guard maximumDimension > 0, largest > maximumDimension else { return source }
        let scale = maximumDimension / largest
        return source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    }
}
