import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Vision

public struct FocusStackMergeResult: Sendable {
    public let data: Data
    public let referenceFrameIndex: Int
    public let alignedFrameCount: Int
    public let rejectedFrameIndices: [Int]
}

public enum FocusStackMergeError: Error, Equatable, LocalizedError, Sendable {
    case invalidImageData
    case jpegEncodingFailed
    case heifEncodingFailed

    public var errorDescription: String? {
        switch self {
        case .invalidImageData: "The focus stack frames could not be read."
        case .jpegEncodingFailed: "The focus stack JPEG could not be encoded."
        case .heifEncodingFailed: "The focus stack HEIF could not be encoded."
        }
    }
}

/// Aligns close-focus stills with Vision and combines the locally sharpest
/// regions with Core Image. Callers retain native-frame selection and fallback.
public final class FocusStackMerger {
    private let context: CIContext
    private let colorSpace = CGColorSpace(name: CGColorSpace.displayP3)
        ?? CGColorSpaceCreateDeviceRGB()

    public init(context: CIContext = CIContext(options: [.cacheIntermediates: false])) {
        self.context = context
    }

    public func merge(
        imageData: [Data],
        outputFormat: CameraImageOutputFormat
    ) async throws -> FocusStackMergeResult? {
        guard imageData.count >= 2 else { return nil }
        let images = imageData.compactMap {
            CIImage(data: $0, options: [.applyOrientationProperty: true])
        }
        guard images.count == imageData.count else {
            throw FocusStackMergeError.invalidImageData
        }

        let referenceIndex = images.count / 2
        let reference = images[referenceIndex]
        let maximumTranslation = max(reference.extent.width, reference.extent.height) * 0.06
        var accepted: [(index: Int, image: CIImage)] = [(referenceIndex, reference)]
        var rejected: [Int] = []

        for (index, image) in images.enumerated() where index != referenceIndex {
            do {
                let handler = TargetedImageRequestHandler(source: reference, target: image)
                let observation = try await handler.perform(TrackTranslationalImageRegistrationRequest())
                let transform = observation.alignmentTransform
                guard observation.confidence >= 0.28,
                      hypot(transform.tx, transform.ty) <= maximumTranslation else {
                    rejected.append(index)
                    continue
                }
                let aligned = observation
                    .applyTransform(to: image.clampedToExtent())
                    .cropped(to: reference.extent)
                accepted.append((index, aligned))
            } catch {
                rejected.append(index)
            }
        }

        guard accepted.count >= 2 else { return nil }
        accepted.sort { $0.index < $1.index }
        var composite = accepted[0].image
        var accumulatedSharpness = sharpnessMap(composite)
        for candidate in accepted.dropFirst() {
            let candidateSharpness = sharpnessMap(candidate.image)
            let preference = candidateSharpness
                .applyingFilter(
                    "CISubtractBlendMode",
                    parameters: [kCIInputBackgroundImageKey: accumulatedSharpness]
                )
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: 12, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: 12, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: 12, w: 0)
                ])
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 1.5])
                .cropped(to: reference.extent)
            composite = candidate.image
                .applyingFilter("CIBlendWithMask", parameters: [
                    kCIInputBackgroundImageKey: composite,
                    kCIInputMaskImageKey: preference
                ])
                .cropped(to: reference.extent)
            accumulatedSharpness = candidateSharpness
                .applyingFilter(
                    "CIMaximumCompositing",
                    parameters: [kCIInputBackgroundImageKey: accumulatedSharpness]
                )
                .cropped(to: reference.extent)
        }

        let output: Data
        switch outputFormat {
        case .jpeg:
            guard let encoded = context.jpegRepresentation(
                of: composite,
                colorSpace: colorSpace,
                options: [
                    kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.98
                ]
            ) else { throw FocusStackMergeError.jpegEncodingFailed }
            output = encoded
        case .heif:
            guard let encoded = context.heifRepresentation(
                of: composite,
                format: .RGBA8,
                colorSpace: colorSpace,
                options: [
                    kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.98
                ]
            ) else { throw FocusStackMergeError.heifEncodingFailed }
            output = encoded
        }
        return FocusStackMergeResult(
            data: output,
            referenceFrameIndex: referenceIndex,
            alignedFrameCount: accepted.count,
            rejectedFrameIndices: rejected.sorted()
        )
    }

    private func sharpnessMap(_ image: CIImage) -> CIImage {
        let blurred = image
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 1.8])
            .cropped(to: image.extent)
        return image
            .applyingFilter(
                "CIDifferenceBlendMode",
                parameters: [kCIInputBackgroundImageKey: blurred]
            )
            .applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 0,
                kCIInputContrastKey: 3.5
            ])
            .cropped(to: image.extent)
    }
}
