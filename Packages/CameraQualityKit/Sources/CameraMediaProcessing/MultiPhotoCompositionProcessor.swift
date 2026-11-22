import CameraContracts
import CameraLUTRender
import CameraQualityRender
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import os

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

    // REVTOP1027: the CIKL `radialUndistort` warp now runs as a Metal compute
    // kernel with a conservative ROI (CameraMetalImageKernels).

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
        let corrected = CameraMetalImageKernels.undistorted(image, calibration: calibration)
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
            kCGImageDestinationLossyCompressionQuality: 1.0  // PHOTOQ1101 (user: no compression)
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw MultiPhotoCompositionError.encodingFailed
        }
        return output as Data
    }
}

// MARK: - RAWSTACK1122: several Bayer frames of one camera into one picture

/// What `stackBayerBurst` did, for the capture log and the develop recipe.
public struct RawBurstStackOutput {
    /// Scene light after the exposure, the highlight shoulder and the grain; upright, 16-bit float.
    public let image: CIImage
    /// Frames that were handed in and could be read as Bayer RAW.
    public let readableFrameCount: Int
    /// Frames in the merge, the reference included. 1 means the reference alone was developed.
    public let mergedFrameCount: Int
    /// The shift of each readable frame against the reference, in pixels.
    public let offsets: [CGVector]
    public let cfaPattern: BayerCFAPattern
}

extension MultiPhotoCompositionProcessor {
    /// How many frames of this size fit in what the process may still allocate. Every frame is held
    /// as 16-bit float RGBA (8 bytes a pixel); the merge itself peaked at about 4.7 more frames'
    /// worth on a Mac (result, finished copy and Core Image's working bands), so four are set aside
    /// and only 70% of what is free is counted on.
    public static func stackFrameBudget(width: Int, height: Int, wanted: Int, availableBytes: UInt64?) -> Int {
        let wanted = min(max(wanted, 1), RawBurstStackMode.maximumFrameCount)
        guard let availableBytes, width > 0, height > 0 else { return wanted }
        let frameBytes = UInt64(width) * UInt64(height) * 8
        let usable = availableBytes / 10 * 7
        guard usable > frameBytes * 5 else { return 1 }
        return min(wanted, max(1, Int((usable - frameBytes * 4) / frameBytes)))
    }

    private static var availableMemory: UInt64? {
        #if os(iOS)
        let bytes = os_proc_available_memory()
        return bytes > 0 ? UInt64(bytes) : nil
        #else
        return nil
        #endif
    }

    /// Develops each DNG with the app's own demosaic (no shoulder, no exposure change), merges them on
    /// the first one (`CameraRawBurstStacker`), then applies `settings` and `grain` to the merged
    /// frame. `exposureStops` is how each frame was exposed against the others; missing entries count
    /// as 0. A frame that cannot be read, or that memory has no room for, is left out; if the
    /// reference itself cannot be read the call throws.
    public func stackBayerBurst(
        dngFrames: [Data], exposureStops: [Float] = [], settings: BayerDevelopSettings = .standard, grain: Double = 0,
        options: RawBurstStackOptions = .standard
    ) throws -> RawBurstStackOutput {
        guard let first = dngFrames.first, let reference = BayerRawImage(dngData: first) else {
            throw MultiPhotoCompositionError.renderFailed
        }
        // Later frames are decoded one at a time, only when their turn comes.
        return try stackBayerBurst(
            frameCount: dngFrames.count, frame: { $0 == 0 ? reference : BayerRawImage(dngData: dngFrames[$0]) },
            exposureStops: exposureStops, settings: settings, grain: grain, options: options)
    }

    /// The same for frames that are already decoded mosaics.
    public func stackBayerBurst(
        rawFrames: [BayerRawImage], exposureStops: [Float] = [], settings: BayerDevelopSettings = .standard,
        grain: Double = 0, options: RawBurstStackOptions = .standard
    ) throws -> RawBurstStackOutput {
        try stackBayerBurst(
            frameCount: rawFrames.count, frame: { rawFrames[$0] }, exposureStops: exposureStops, settings: settings,
            grain: grain, options: options)
    }

    private func stackBayerBurst(
        frameCount: Int, frame: (Int) -> BayerRawImage?, exposureStops: [Float], settings: BayerDevelopSettings,
        grain: Double, options: RawBurstStackOptions
    ) throws -> RawBurstStackOutput {
        guard let debayer = CameraBayerDebayer.shared, frameCount > 0, let reference = frame(0) else {
            throw MultiPhotoCompositionError.renderFailed
        }
        let linearSettings = BayerDevelopSettings(exposureEV: 0, highlightRolloff: 0)
        let budget = Self.stackFrameBudget(
            width: reference.metadata.width, height: reference.metadata.height, wanted: frameCount,
            availableBytes: Self.availableMemory)
        var frames: [RawBurstFrame] = []
        for index in 0..<frameCount where frames.count < budget {
            let raw = index == 0 ? reference : frame(index)
            guard let raw, raw.metadata.width == reference.metadata.width, raw.metadata.height == reference.metadata.height,
                  raw.metadata.cfaPattern == reference.metadata.cfaPattern,
                  let image = debayer.linearImage(from: raw, settings: linearSettings) else {
                if index == 0 { throw MultiPhotoCompositionError.renderFailed }
                continue
            }
            frames.append(RawBurstFrame(image: image, exposureBias: exposureStops.indices.contains(index) ? exposureStops[index] : 0))
        }
        guard let stacked = CameraRawBurstStacker.stack(frames, referenceIndex: 0, options: options) else {
            throw MultiPhotoCompositionError.renderFailed
        }
        return RawBurstStackOutput(
            image: Self.finishedStack(stacked.image, settings: settings, grain: grain),
            readableFrameCount: frames.count, mergedFrameCount: stacked.mergedFrameCount, offsets: stacked.offsets,
            cfaPattern: reference.metadata.cfaPattern)
    }

    /// The steps after the merge: exposure, the film highlight shoulder, then grain.
    public static func finishedStack(_ image: CIImage, settings: BayerDevelopSettings, grain: Double = 0) -> CIImage {
        let exposed = settings.exposureEV == 0
            ? image : image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: settings.exposureEV])
        let rolled = CameraFilmRolloff.apply(to: exposed, strength: settings.highlightRolloff)
        return CameraLogFilmLook.finished(
            rolled, canvas: image.extent, options: CameraFilmLookOptions(rolloff: 0, grain: grain))
    }
}
