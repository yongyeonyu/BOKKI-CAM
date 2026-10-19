import CameraContracts
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum MultiPhotoCompositionError: Error, LocalizedError, Equatable, Sendable {
    case missingRole(MultiCameraRole)
    case calibrationUnavailable
    case invalidImageData(MultiCameraRole)
    case renderFailed
    case encodingFailed
    case memoryLimitExceeded

    public var errorDescription: String? {
        switch self {
        case .missingRole(let role): "The multi-photo original is missing: \(role.rawValue)"
        case .calibrationUnavailable: "There is no multi-camera calibration profile."
        case .invalidImageData(let role): "The multi-photo original could not be interpreted: \(role.rawValue)"
        case .renderFailed: "Multi-camera composite rendering failed."
        case .encodingFailed: "Encoding the multi-camera composite image failed."
        case .memoryLimitExceeded: "The multi-camera composite result exceeded the memory limit."
        }
    }
}

public struct MultiPhotoCompositionResult: Sendable {
    public let data: Data
    public let asset: MultiPhotoCompositionAsset

    public init(data: Data, asset: MultiPhotoCompositionAsset) {
        self.data = data
        self.asset = asset
    }
}

/// Produces one target-FOV image from the three rear physical sensors.
/// Calibration supplies the fixed-lens geometry; the processor deliberately
/// uses a confidence-weighted nested-FOV blend instead of pretending that the
/// three rear lenses are a side-by-side panorama.
public final class MultiPhotoCompositionProcessor: @unchecked Sendable {
    // CIContext is thread-safe; per-request filters and images stay local.
    public static let shared = MultiPhotoCompositionProcessor()

    private static let requiredRoles: [MultiCameraRole] = [
        .backUltraWide,
        .backWide,
        .backTelephoto
    ]

    private static let radialUndistortionKernel = CIKernel(source: """
        kernel vec4 radialUndistort(sampler image, vec2 center, float radius, vec4 coefficients) {
            vec2 normalized = (samplerCoord(image) - center) / radius;
            float radiusSquared = dot(normalized, normalized);
            float radiusFourth = radiusSquared * radiusSquared;
            float factor = 1.0
                + coefficients.x * radiusSquared
                + coefficients.y * radiusFourth
                + coefficients.z * radiusFourth * radiusSquared;
            return sample(image, center + normalized * radius * factor);
        }
        """)

    private let context: CIContext
    private let colorSpace: CGColorSpace

    public init(context: CIContext? = nil) {
        self.context = context ?? CIContext(options: [.cacheIntermediates: false])
        self.colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpace(name: CGColorSpace.sRGB)!
    }

    public func process(
        originalDataByRole: [MultiCameraRole: Data],
        assetIDsByRole: [MultiCameraRole: String],
        request: MultiPhotoCompositionRequest,
        outputFormat: MultiPhotoOutputFormat = .heif
    ) throws -> MultiPhotoCompositionResult {
        for role in Self.requiredRoles {
            guard originalDataByRole[role] != nil else {
                throw MultiPhotoCompositionError.missingRole(role)
            }
            guard request.calibration.calibration(for: role) != nil else {
                throw MultiPhotoCompositionError.calibrationUnavailable
            }
        }

        let images = try Dictionary(uniqueKeysWithValues: Self.requiredRoles.map { role in
            guard let data = originalDataByRole[role],
                  let image = CIImage(
                    data: data,
                    options: [.applyOrientationProperty: true]
                  ) else {
                throw MultiPhotoCompositionError.invalidImageData(role)
            }
            return (role, image)
        })
        let referenceRole = request.targetFOV.referenceRole
        guard let reference = images[referenceRole] else {
            throw MultiPhotoCompositionError.missingRole(referenceRole)
        }
        let referenceExtent = reference.extent.integral
        guard !referenceExtent.isEmpty else {
            throw MultiPhotoCompositionError.invalidImageData(referenceRole)
        }

        let outputWidth = request.outputDimensions.map(\.width).flatMap { $0 > 0 ? $0 : nil }
            ?? Int(referenceExtent.width)
        let outputHeight = request.outputDimensions.map(\.height).flatMap { $0 > 0 ? $0 : nil }
            ?? Int(referenceExtent.height)
        guard outputWidth > 0, outputHeight > 0 else {
            throw MultiPhotoCompositionError.renderFailed
        }
        let canvas = CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight)

        let referenceColor = averageColor(reference)
        var warpedByRole: [MultiCameraRole: CIImage] = [:]
        for role in Self.requiredRoles {
            guard let image = images[role],
                  let calibration = request.calibration.calibration(for: role) else {
                throw MultiPhotoCompositionError.calibrationUnavailable
            }
            let normalized = exposureNormalized(
                image,
                sourceColor: role == referenceRole ? referenceColor : averageColor(image),
                referenceColor: referenceColor
            )
            warpedByRole[role] = warp(
                normalized,
                calibration: calibration,
                targetZoomFactor: request.targetFOV.zoomFactor,
                canvas: canvas
            )
        }

        guard let referenceImage = warpedByRole[referenceRole] else {
            throw MultiPhotoCompositionError.renderFailed
        }
        var composite = referenceImage
            .composited(over: CIImage(color: .black).cropped(to: canvas))
            .cropped(to: canvas)
        var observedResiduals: [Double] = []

        let auxiliaryRoles = Self.requiredRoles.filter { $0 != referenceRole }
        for role in auxiliaryRoles {
            guard let candidate = warpedByRole[role],
                  let calibration = request.calibration.calibration(for: role) else {
                continue
            }
            let confidence = overlapConfidence(
                candidate: candidate,
                background: composite,
                canvas: canvas,
                residuals: &observedResiduals
            )
            // A large registration residual is treated as a single-source
            // region. Keeping the reference image avoids averaging a moving
            // subject or a parallax edge into a visible ghost.
            guard confidence >= 0.2 else { continue }
            let mask = confidenceMask(
                for: candidate,
                canvas: canvas,
                sourceZoomFactor: calibration.zoomFactor,
                targetZoomFactor: request.targetFOV.zoomFactor,
                confidence: confidence
            )
            guard let blend = CIFilter(name: "CIBlendWithMask") else {
                throw MultiPhotoCompositionError.renderFailed
            }
            blend.setValue(candidate, forKey: kCIInputImageKey)
            blend.setValue(composite, forKey: kCIInputBackgroundImageKey)
            blend.setValue(mask, forKey: "inputMaskImage")
            composite = (blend.outputImage ?? composite).cropped(to: canvas)
        }

        guard let rendered = context.createCGImage(composite, from: canvas) else {
            throw MultiPhotoCompositionError.renderFailed
        }
        let data = try encode(rendered, format: outputFormat)
        let dimensions = MultiPhotoDimensions(width: rendered.width, height: rendered.height)
        let confidence = compositionConfidence(
            request: request,
            targetDimensions: dimensions,
            observedResiduals: observedResiduals
        )
        let residual = observedResiduals.isEmpty
            ? max(0, (1 - confidence) * 2)
            : observedResiduals.reduce(0, +) / Double(observedResiduals.count)
        let sourceAssetIDs = Self.requiredRoles.compactMap { assetIDsByRole[$0] }
        guard sourceAssetIDs.count == Self.requiredRoles.count,
              Set(sourceAssetIDs).count == Self.requiredRoles.count else {
            throw MultiPhotoCompositionError.renderFailed
        }
        let asset = MultiPhotoCompositionAsset(
            id: "composition-\(request.targetFOV.rawValue)",
            sourceAssetIDs: sourceAssetIDs,
            targetFOV: request.targetFOV,
            referenceRole: referenceRole,
            calibrationVersion: request.calibrationVersion,
            dimensions: dimensions,
            registrationResidualPixels: residual,
            confidence: confidence,
            byteCount: data.count
        )
        return MultiPhotoCompositionResult(data: data, asset: asset)
    }

    private func exposureNormalized(
        _ image: CIImage,
        sourceColor source: (red: CGFloat, green: CGFloat, blue: CGFloat),
        referenceColor: (red: CGFloat, green: CGFloat, blue: CGFloat)
    ) -> CIImage {
        let gain = { (reference: CGFloat, candidate: CGFloat) in
            min(max(reference / max(candidate, 0.02), 0.65), 1.55)
        }
        return image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: gain(referenceColor.red, source.red), y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: gain(referenceColor.green, source.green), z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: gain(referenceColor.blue, source.blue), w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)
        ])
    }

    private func warp(
        _ image: CIImage,
        calibration: MultiPhotoLensCalibration,
        targetZoomFactor: Double,
        canvas: CGRect
    ) -> CIImage {
        let corrected = undistorted(image, calibration: calibration)
        let extent = corrected.extent
        let coverage = CGFloat(targetZoomFactor / calibration.zoomFactor * calibration.scale)
        let scale = min(
            canvas.width * coverage / max(extent.width, 1),
            canvas.height * coverage / max(extent.height, 1)
        )
        let matrix = calibration.extrinsicTransform.matrix
        let principalPointOffsetX = calibration.intrinsic.principalPointX - 0.5
        let principalPointOffsetY = calibration.intrinsic.principalPointY - 0.5
        var transform = CGAffineTransform(
            translationX: -extent.midX,
            y: -extent.midY
        )
        transform = transform.rotated(
            by: CGFloat((calibration.rotationDegrees + calibration.orientationDegrees) * .pi / 180)
        )
        transform = transform.scaledBy(
            x: calibration.isMirrored ? -scale : scale,
            y: scale
        )
        transform = transform.translatedBy(
            x: canvas.midX + canvas.width * CGFloat(calibration.offsetX + principalPointOffsetX),
            y: canvas.midY + canvas.height * CGFloat(calibration.offsetY + principalPointOffsetY)
        )
        if matrix.count == 16 {
            let extrinsic = CGAffineTransform(
                a: CGFloat(matrix[0]),
                b: CGFloat(matrix[1]),
                c: CGFloat(matrix[4]),
                d: CGFloat(matrix[5]),
                tx: canvas.width * CGFloat(matrix[12]),
                ty: canvas.height * CGFloat(matrix[13])
            )
            transform = transform.concatenating(extrinsic)
        }
        return corrected.transformed(by: transform)
    }

    private func undistorted(
        _ image: CIImage,
        calibration: MultiPhotoLensCalibration
    ) -> CIImage {
        let coefficients = calibration.intrinsic.distortionCoefficients
        guard let kernel = Self.radialUndistortionKernel,
              coefficients.contains(where: { abs($0) > 0.000001 }) else {
            return image
        }
        let extent = image.extent
        let center = CIVector(
            x: extent.minX + extent.width * CGFloat(calibration.intrinsic.principalPointX),
            y: extent.minY + extent.height * CGFloat(calibration.intrinsic.principalPointY)
        )
        let radius = max(1, max(extent.width, extent.height))
        let coefficient = { (index: Int) -> CGFloat in
            coefficients.indices.contains(index) ? CGFloat(coefficients[index]) : 0
        }
        let vector = CIVector(
            x: coefficient(0),
            y: coefficient(1),
            z: coefficient(2),
            w: 0
        )
        return kernel.apply(
            extent: extent,
            roiCallback: { _, rect in rect },
            arguments: [image, center, NSNumber(value: Double(radius)), vector]
        ) ?? image
    }

    private func confidenceMask(
        for candidate: CIImage,
        canvas: CGRect,
        sourceZoomFactor: Double,
        targetZoomFactor: Double,
        confidence: CGFloat
    ) -> CIImage {
        let valid = candidate.extent.intersection(canvas)
        guard !valid.isNull, !valid.isEmpty else {
            return CIImage(color: .black).cropped(to: canvas)
        }
        guard let gradient = CIFilter(name: "CIRadialGradient") else {
            return CIImage(color: CIColor.white).cropped(to: canvas)
        }
        let radius0 = max(1, min(valid.width, valid.height) * 0.28)
        gradient.setValue(CIVector(x: valid.midX, y: valid.midY), forKey: "inputCenter")
        gradient.setValue(radius0, forKey: "inputRadius0")
        gradient.setValue(
            max(radius0 + 1, max(valid.width, valid.height) * 0.58),
            forKey: "inputRadius1"
        )
        gradient.setValue(CIColor.white, forKey: "inputColor0")
        gradient.setValue(CIColor.clear, forKey: "inputColor1")
        let mask = (gradient.outputImage ?? CIImage(color: CIColor.white))
            .cropped(to: canvas)
        let detailWeight: CGFloat = sourceZoomFactor >= targetZoomFactor ? 0.78 : 0.12
        let weight = detailWeight * min(max(confidence, 0.05), 1)
        return mask.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: weight, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: weight, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: weight, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: weight)
        ])
    }

    private func averageColor(_ image: CIImage) -> (red: CGFloat, green: CGFloat, blue: CGFloat) {
        let average = image
            .clampedToExtent()
            .applyingFilter("CIAreaAverage", parameters: [
                kCIInputExtentKey: CIVector(cgRect: image.extent)
            ])
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(
            average,
            toBitmap: &pixel,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: colorSpace
        )
        return (
            CGFloat(pixel[0]) / 255,
            CGFloat(pixel[1]) / 255,
            CGFloat(pixel[2]) / 255
        )
    }

    private func overlapConfidence(
        candidate: CIImage,
        background: CIImage,
        canvas: CGRect,
        residuals: inout [Double]
    ) -> CGFloat {
        let overlap = candidate.extent.intersection(canvas)
        guard !overlap.isNull, !overlap.isEmpty,
              let difference = CIFilter(name: "CIDifferenceBlendMode") else {
            return 0.05
        }
        difference.setValue(candidate, forKey: kCIInputImageKey)
        difference.setValue(background, forKey: kCIInputBackgroundImageKey)
        let differenceImage = (difference.outputImage ?? candidate).cropped(to: overlap)
        let average = differenceImage
            .clampedToExtent()
            .applyingFilter("CIAreaAverage", parameters: [
                kCIInputExtentKey: CIVector(cgRect: overlap)
            ])
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(
            average,
            toBitmap: &pixel,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: colorSpace
        )
        let residual = (
            0.2126 * Double(pixel[0])
                + 0.7152 * Double(pixel[1])
                + 0.0722 * Double(pixel[2])
        ) / 255
        residuals.append(residual * Double(min(overlap.width, overlap.height)))
        return CGFloat(max(0.05, 1 - min(0.85, residual * 2)))
    }

    private func compositionConfidence(
        request: MultiPhotoCompositionRequest,
        targetDimensions: MultiPhotoDimensions,
        observedResiduals: [Double]
    ) -> Double {
        let maxDimension = Double(max(targetDimensions.width, targetDimensions.height))
        let calibrationPenalty = request.calibration.lenses.values.reduce(0.0) { partial, lens in
            partial + min(0.12, abs(lens.offsetX) + abs(lens.offsetY))
        }
        let residualPenalty = observedResiduals.reduce(0, +) / Double(max(1, observedResiduals.count))
        return min(
            0.98,
            max(
                0.05,
                0.9
                    - calibrationPenalty
                    - min(0.65, residualPenalty / max(maxDimension, 1))
                    - min(0.08, 1 / max(maxDimension, 1))
            )
        )
    }

    private func encode(
        _ image: CGImage,
        format: MultiPhotoOutputFormat
    ) throws -> Data {
        let output = NSMutableData()
        let type = format == .heif ? UTType.heic : UTType.jpeg
        guard let destination = CGImageDestinationCreateWithData(
            output,
            type.identifier as CFString,
            1,
            nil
        ) else {
            throw MultiPhotoCompositionError.encodingFailed
        }
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: 1,
            kCGImagePropertyHasAlpha: false,
            kCGImageDestinationLossyCompressionQuality: 0.97
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw MultiPhotoCompositionError.encodingFailed
        }
        return output as Data
    }
}
