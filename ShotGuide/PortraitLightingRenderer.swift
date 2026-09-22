import CameraMediaProcessing
import CoreImage
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Keeps capture-codec and image-metadata work at the app boundary while the
/// reusable CIImage renderer lives in CameraMediaProcessing.
extension PortraitLightingRenderer {
    static func render(
        imageData: Data,
        effect: PortraitLightingEffect,
        intensity: Double,
        depthData: Data? = nil,
        portraitEffectsMatteData: Data? = nil,
        codec: CapturePhotoCodec,
        segmentationQuality: VNGeneratePersonSegmentationRequest.QualityLevel =
            CameraPersonMaskQualityPolicy.quality(for: .stillPhoto)
    ) -> (data: Data, status: PortraitLightingStatus) {
        let amount = min(max(intensity, 0), 1)
        guard codec != .raw || effect == .natural || amount == 0 else {
            return (
                imageData,
                .unavailable(effect: effect, intensity: amount, reason: .unsupportedCodec)
            )
        }
        guard let source = CIImage(data: imageData, options: [.applyOrientationProperty: true]) else {
            return (
                imageData,
                .unavailable(effect: effect, intensity: amount, reason: .invalidSource)
            )
        }
        let result = PortraitLightingRenderer.render(
            image: source,
            effect: effect,
            intensity: amount,
            depthPixelBuffer: depthData.flatMap(pixelBuffer(from:)),
            portraitEffectsMattePixelBuffer: portraitEffectsMatteData.flatMap(pixelBuffer(from:)),
            segmentationQuality: segmentationQuality
        )
        guard result.status.applied else { return (imageData, result.status) }
        guard let encoded = encode(result.image, codec: codec, sourceData: imageData) else {
            return (
                imageData,
                .unavailable(effect: effect, intensity: amount, reason: .renderFailed)
            )
        }
        return (encoded, result.status)
    }

    private static func pixelBuffer(from data: Data) -> CVPixelBuffer? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            image.width,
            image.height,
            kCVPixelFormatType_OneComponent8,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
            &buffer
        )
        guard status == kCVReturnSuccess, let buffer else { return nil }
        let context = CIContext(options: [.cacheIntermediates: false])
        context.render(
            CIImage(cgImage: image),
            to: buffer,
            bounds: CGRect(x: 0, y: 0, width: image.width, height: image.height),
            colorSpace: CGColorSpaceCreateDeviceGray()
        )
        return buffer
    }

    private static func encode(_ image: CIImage, codec: CapturePhotoCodec, sourceData: Data) -> Data? {
        let context = CIContext(options: [.cacheIntermediates: false])
        guard let outputImage = context.createCGImage(
            image,
            from: image.extent,
            format: .RGBA8,
            colorSpace: CGColorSpace(name: CGColorSpace.displayP3)!
        ) else { return nil }
        let output = NSMutableData()
        let type = codec == .heif ? UTType.heic : UTType.jpeg
        guard let destination = CGImageDestinationCreateWithData(
            output,
            type.identifier as CFString,
            1,
            nil
        ) else { return nil }
        var properties = CGImageSourceCreateWithData(sourceData as CFData, nil).flatMap {
            CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [String: Any]
        } ?? [:]
        properties[kCGImagePropertyOrientation as String] = 1
        properties[kCGImagePropertyPixelWidth as String] = outputImage.width
        properties[kCGImagePropertyPixelHeight as String] = outputImage.height
        properties[kCGImageDestinationLossyCompressionQuality as String] = 0.95
        CGImageDestinationAddImage(destination, outputImage, properties as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}
