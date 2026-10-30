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
    // PORTRA1003: resolve one subject mask, then blur and light in one encode.
    // The native payload remains untouched for the original-first save queue.
    static func renderPortraitPhoto(
        imageData: Data,
        apertureFNumber: Double?,
        effect: PortraitLightingEffect,
        intensity: Double,
        depthData: Data? = nil,
        depthIsDisparity: Bool = false,
        portraitEffectsMatteData: Data? = nil,
        codec: CapturePhotoCodec
    ) -> (data: Data, status: PortraitLightingStatus, backgroundBlurApplied: Bool, maskSource: String) {
        let amount = intensity.isFinite ? min(max(intensity, 0), 1) : 0
        guard codec != .raw else {
            return (imageData, .unavailable(effect: effect, intensity: amount, reason: .unsupportedCodec), false, "unavailable")
        }
        guard let image = CIImage(data: imageData, options: [.applyOrientationProperty: true]) else {
            return (imageData, .unavailable(effect: effect, intensity: amount, reason: .invalidSource), false, "unavailable")
        }
        guard apertureFNumber != nil || (effect != .natural && amount > 0) else {
            return (imageData, PortraitLightingRenderer.render(image: image, effect: effect, intensity: amount).status, false, "off")
        }
        let portraitMask = portraitEffectsMatteData.flatMap({ CIImage(data: $0) }).map {
            CameraMaskCompositor.normalizedMask($0, to: image.extent)
                .applyingFilter("CIColorInvert")
        }
        // OFFBLUR1030: Apple's depth blur (CIDepthBlurEffect) when the still has depth, the
        // portrait matte and an aperture. Lighting effects keep the older path.
        let foregroundMatte = portraitEffectsMatteData.flatMap { CIImage(data: $0) }.map {
            CameraMaskCompositor.normalizedMask($0, to: image.extent)
        }
        if let fNumber = apertureFNumber, effect == .natural,
           let depthData, let depthImage = CIImage(data: depthData, options: [.applyOrientationProperty: true]) {
            let disparity = depthIsDisparity ? depthImage : depthImage.applyingFilter("CIColorInvert")
            if let blurred = PortraitDepthBlurRenderer.render(image: image, disparity: disparity,
                                                              matte: foregroundMatte, fNumber: fNumber),
               let encoded = encode(blurred, codec: codec, sourceData: imageData) {
                return (encoded, PortraitLightingRenderer.render(image: image, effect: effect, intensity: amount).status,
                        true, "depth_blur_ci")
            }
        }
        // PORMAT1003: depth metadata remains available to the capture pipeline,
        // but its normalized midpoint/invalid holes cannot define a person.
        let resolvedMask = CameraMaskCompositor.selectPortraitBackgroundMask(
            portraitEffectsMatteMask: portraitMask,
            visionMask: try? CameraPersonMaskRenderer.backgroundMask(
                for: image,
                quality: CameraPersonMaskQualityPolicy.quality(for: .stillPhoto),
                maximumDimension: 2048,
                requiresPerson: true,
                feathersEdges: false
            )
        )
        guard let resolvedMask else {
            return (imageData, .unavailable(effect: effect, intensity: amount, reason: .personMaskUnavailable), false, "unavailable")
        }
        let mask = resolvedMask.mask
        let source = resolvedMask.source
        let result = PortraitEffectsRenderer.render(
            image: image, backgroundMask: mask, apertureFNumber: apertureFNumber,
            lighting: effect, lightingIntensity: amount, maskSource: source
        )
        guard result.backgroundBlurApplied || result.lightingStatus.applied else {
            return (imageData, result.lightingStatus, false, source.rawValue)
        }
        guard let encoded = encode(result.image, codec: codec, sourceData: imageData) else {
            return (imageData, .unavailable(effect: effect, intensity: amount, reason: .renderFailed), false, source.rawValue)
        }
        return (encoded, result.lightingStatus, result.backgroundBlurApplied, source.rawValue)
    }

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
        let amount = intensity.isFinite ? min(max(intensity, 0), 1) : 0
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

/// OFFBLUR1030: Apple's `CIDepthBlurEffect` for Portrait. The depth plane supplies the blur
/// falloff, the portrait matte keeps hair and edges on the subject, and the aperture is the
/// shot's f-number. Used for stills and the live preview; callers fall back to the older
/// mask blur when this returns nil.
enum PortraitDepthBlurRenderer {
    /// - Parameters:
    ///   - disparity: depth as disparity, oriented like `image` (larger = nearer).
    ///   - matte: subject matte with white = person, or nil when only depth is available.
    static func render(
        image: CIImage,
        disparity: CIImage,
        matte: CIImage?,
        fNumber: Double
    ) -> CIImage? {
        let extent = image.extent.integral
        guard extent.width > 1, extent.height > 1, fNumber.isFinite, extent.width.isFinite else { return nil }
        let depthExtent = disparity.extent
        guard depthExtent.width > 0, depthExtent.height > 0, depthExtent.width.isFinite else { return nil }
        // Map the depth plane onto the image's extent (its raster can be smaller).
        let fitted = disparity
            .transformed(by: CGAffineTransform(translationX: -depthExtent.minX, y: -depthExtent.minY))
            .transformed(by: CGAffineTransform(
                scaleX: extent.width / depthExtent.width,
                y: extent.height / depthExtent.height
            ))
            .transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
            .cropped(to: extent)
        var inputs: [String: Any] = [
            kCIInputImageKey: image.cropped(to: extent),
            "inputDisparityImage": fitted,
            "inputAperture": min(max(fNumber, 1.4), 16),
            "inputScaleFactor": 1.0
        ]
        if let matte {
            // OFFBLUR1030b: the person matte keeps hair and edges sharp, as Apple's portrait does.
            let matteExtent = matte.extent
            let fittedMatte: CIImage
            if matteExtent.width > 0, matteExtent.height > 0 {
                fittedMatte = matte
                    .transformed(by: CGAffineTransform(translationX: -matteExtent.minX, y: -matteExtent.minY))
                    .transformed(by: CGAffineTransform(scaleX: extent.width / matteExtent.width,
                                                       y: extent.height / matteExtent.height))
                    .transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
                    .cropped(to: extent)
            } else {
                fittedMatte = matte.cropped(to: extent)
            }
            inputs["inputMatteImage"] = fittedMatte
        }
        guard let filter = CIFilter(name: "CIDepthBlurEffect", parameters: inputs),
              let output = filter.outputImage else { return nil }
        return output.cropped(to: extent)
    }
}
