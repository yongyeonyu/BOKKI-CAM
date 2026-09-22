import CoreImage
import CoreVideo
import Foundation
import Vision

public enum CameraPersonMaskRenderer {
    public static func backgroundMask(
        for source: CIImage,
        quality: VNGeneratePersonSegmentationRequest.QualityLevel,
        usesCPUOnly: Bool = false,
        maximumDimension: CGFloat = 0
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

        let personMask = CIImage(cvPixelBuffer: observation.pixelBuffer)
        return CameraMaskCompositor.normalizedMask(personMask, to: source.extent)
            .applyingFilter("CIColorInvert")
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 1.5])
            .cropped(to: source.extent)
    }

    public static func analysisImage(_ source: CIImage, maximumDimension: CGFloat) -> CIImage {
        let largest = max(source.extent.width, source.extent.height)
        guard maximumDimension > 0, largest > maximumDimension else { return source }
        let scale = maximumDimension / largest
        return source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    }
}
