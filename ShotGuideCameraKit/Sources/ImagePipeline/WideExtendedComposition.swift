import CameraContracts
import CameraMediaProcessing
import CameraQualityRender
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

// WIDEBIG1112: one big photo from the wide and ultra-wide shots of a Multi
// Photo take. The wide shot is the reference and keeps its own pixels in the
// middle; the ultra-wide shot is upscaled around it, registered against the
// wide, colour-matched and blended through a feathered edge.

public struct WideExtendedCompositionOptions: Equatable, Sendable {
    public var maximumOutputPixels: Int64
    /// Feather width as a fraction of the wide's short side, inside the wide's edge.
    public var featherFraction: Double
    /// Wider feather used when the registration could not be trusted.
    public var lowConfidenceFeatherFraction: Double
    public var minimumConfidence: Double
    /// Search range for the wide inside the ultra-wide, as a fraction of the wide's footprint.
    public var maximumShiftFraction: Double
    /// Scale search range around the calibrated zoom ratio.
    public var maximumScaleDeviation: Double

    public init(
        maximumOutputPixels: Int64 = WideExtendedCompositionPolicy.maximumOutputPixels,
        featherFraction: Double = 0.05,
        lowConfidenceFeatherFraction: Double = 0.12,
        minimumConfidence: Double = 0.25,
        maximumShiftFraction: Double = 0.12,
        maximumScaleDeviation: Double = 0.04
    ) {
        self.maximumOutputPixels = max(1, maximumOutputPixels)
        self.featherFraction = min(max(featherFraction, 0.01), 0.25)
        self.lowConfidenceFeatherFraction = min(max(lowConfidenceFeatherFraction, self.featherFraction), 0.4)
        self.minimumConfidence = min(max(minimumConfidence, 0), 1)
        self.maximumShiftFraction = min(max(maximumShiftFraction, 0.01), 0.3)
        self.maximumScaleDeviation = min(max(maximumScaleDeviation, 0), 0.1)
    }

    public static let `default` = WideExtendedCompositionOptions()
}

public struct WideExtendedCompositionDiagnostics: Codable, Equatable, Sendable {
    public let canvasWidth: Int
    public let canvasHeight: Int
    /// Rectangle the wide shot occupies in the output (top-left origin).
    public let wideOriginX: Int
    public let wideOriginY: Int
    public let wideWidth: Int
    public let wideHeight: Int
    public let zoomRatio: Double
    /// 1 = wide at native density; below 1 = the pixel cap scaled everything.
    public let appliedScale: Double
    /// Movement applied to the ultra-wide from its calibrated position, in output pixels (x right, y down).
    public let shiftX: Double
    public let shiftY: Double
    /// Measured size of the wide inside the ultra-wide relative to the calibrated ratio.
    public let registrationScale: Double
    public let confidence: Double
    public let usedRegistration: Bool
    public let featherPixels: Double
    public let gainRed: Double
    public let gainGreen: Double
    public let gainBlue: Double
    public var captureSkewMilliseconds: Double?
    /// DISTTABLE1112: where the ultra-wide's distortion values came from; `nil` when none were applied.
    public var distortionSource: String?
    public var ultraWideDistortionCoefficients: [Double]?
    public var wideDistortionCoefficients: [Double]?
    /// Distance between the fitted curve and the reported one, in reference pixels.
    public var distortionFitResidualPixels: Double?
    /// Why each lens did or did not get distortion values ("backWide:no_entry,…").
    public var distortionStatus: String?
    /// MERGEADJ1113: the user's adjustment the merge ran with (sensor frame; 0, 0, 1, 0 = untouched).
    /// `shiftX` / `shiftY` are measured from the adjusted position.
    public var adjustment: MultiPhotoMergeAdjustment?

    public var fields: [String: String] {
        func number(_ value: Double, _ digits: Int = 3) -> String {
            String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), value)
        }
        var result = [
            "canvas": "\(canvasWidth)x\(canvasHeight)",
            "wide_rect": "\(wideOriginX),\(wideOriginY),\(wideWidth)x\(wideHeight)",
            "zoom_ratio": number(zoomRatio, 4),
            "applied_scale": number(appliedScale, 4),
            "shift_x": number(shiftX, 1),
            "shift_y": number(shiftY, 1),
            "registration_scale": number(registrationScale, 4),
            "confidence": number(confidence),
            "used_registration": String(usedRegistration),
            "feather_pixels": number(featherPixels, 1),
            "gain_rgb": [gainRed, gainGreen, gainBlue].map { number($0) }.joined(separator: ",")
        ]
        if let captureSkewMilliseconds {
            result["skew_ms"] = number(captureSkewMilliseconds, 1)
        }
        result["distortion_source"] = distortionSource ?? "none"
        if let ultraWideDistortionCoefficients {
            result["distortion_ultra_wide"] = ultraWideDistortionCoefficients.map { number($0, 6) }.joined(separator: ",")
        }
        if let wideDistortionCoefficients {
            result["distortion_wide"] = wideDistortionCoefficients.map { number($0, 6) }.joined(separator: ",")
        }
        if let distortionFitResidualPixels {
            result["distortion_fit_residual_px"] = number(distortionFitResidualPixels)
        }
        if let distortionStatus {
            result["distortion_status"] = distortionStatus
        }
        if let adjustment {
            result.merge(adjustment.diagnosticFields) { _, new in new }
        }
        return result
    }
}

/// DISTTABLE1112: lens distortion to remove from each shot before they are registered and blended.
/// A lens left `nil` is used as it is.
public struct WideExtendedDistortionInput: Equatable, Sendable {
    public var wide: ResolvedLensDistortion?
    public var ultraWide: ResolvedLensDistortion?
    /// EXIF orientation each picture was turned upright from (the table is in sensor orientation).
    public var wideOrientation: Int
    public var ultraWideOrientation: Int

    public init(
        wide: ResolvedLensDistortion? = nil,
        ultraWide: ResolvedLensDistortion? = nil,
        wideOrientation: Int = 1,
        ultraWideOrientation: Int = 1
    ) {
        self.wide = wide
        self.ultraWide = ultraWide
        self.wideOrientation = wideOrientation
        self.ultraWideOrientation = ultraWideOrientation
    }

    public var isEmpty: Bool { wide == nil && ultraWide == nil }
}

/// MERGEADJ1113: where the wide is taken to sit inside the ultra-wide before the two are matched, and
/// where it stays when they cannot be: the wide's centre relative to the ultra-wide's centre, as a
/// fraction of the ultra-wide's width (x right) and height (y UP), both pictures upright.
public struct WideExtendedNominalOffset: Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double = 0, y: Double = 0) {
        self.x = x.isFinite ? x : 0
        self.y = y.isFinite ? y : 0
    }

    public static let zero = WideExtendedNominalOffset()
}

/// DISTTABLE1112 / MERGEADJ1113: one place that straightens a picture with a lens table entry, used by
/// the merge and by the merge preview so both show the same geometry.
public enum LensDistortionImageCorrection {
    /// `image` straightened with the radial kernel (`CameraMetalImageKernels.radialUndistortion`, radius =
    /// long side) and where the model sat on it. `exifOrientation` is the turn that made `image` upright
    /// from the sensor picture; the picture is taken to be the table's reference frame scaled to fill
    /// and cropped about the middle. `nil` when there is nothing to straighten.
    public static func undistorted(
        _ image: CIImage,
        _ distortion: ResolvedLensDistortion,
        exifOrientation: Int
    ) -> (image: CIImage, placement: LensDistortionPlacement)? {
        let extent = image.extent
        guard !distortion.isIdentity,
              let placement = LensDistortionGeometry.placement(
                  distortion, imageWidth: Double(extent.width), imageHeight: Double(extent.height),
                  exifOrientation: exifOrientation
              ) else { return nil }
        let coefficients = distortion.kernelCoefficients
        // The table's centre is measured from the top-left; this maps it to working space.
        let center = CameraMetalImageKernels.workingSpaceCenter(
            legacySamplerCenter: CGPoint(x: placement.centerX, y: placement.centerY),
            extent: extent
        )
        guard let corrected = CameraMetalImageKernels.radialUndistortion(
            image,
            center: center,
            radius: CGFloat(placement.radius),
            coefficients: (CGFloat(coefficients.0), CGFloat(coefficients.1), CGFloat(coefficients.2))
        ) else { return nil }
        return (corrected.cropped(to: extent), placement)
    }
}

public struct WideExtendedComposite {
    /// Output image with its origin at (0, 0).
    public let image: CIImage
    public let colorSpace: CGColorSpace
    public let diagnostics: WideExtendedCompositionDiagnostics
}

public struct WideExtendedCompositionResult: Sendable {
    public let data: Data
    public let asset: MultiPhotoCompositionAsset
    public let diagnostics: WideExtendedCompositionDiagnostics
}

public enum WideExtendedCompositionError: Error, LocalizedError, Equatable, Sendable {
    case blocked(String)
    case missingData(MultiCameraRole)
    case invalidImageData(MultiCameraRole)
    case orientationMismatch
    case invalidDimensions
    case renderFailed
    case encodingFailed

    public var errorDescription: String? {
        switch self {
        case .blocked(let reason): reason
        case .missingData(let role): "wide_extended_missing_data=\(role.rawValue)"
        case .invalidImageData(let role): "wide_extended_invalid_image=\(role.rawValue)"
        case .orientationMismatch: "wide_extended_orientation_mismatch"
        case .invalidDimensions: "wide_extended_invalid_dimensions"
        case .renderFailed: "wide_extended_render_failed"
        case .encodingFailed: "wide_extended_encoding_failed"
        }
    }
}

public final class WideExtendedCompositionCore: @unchecked Sendable {
    public static let algorithmVersion = "shotguide.rear2.wide-extended.v1"

    private let context: CIContext

    public init(context: CIContext? = nil) {
        self.context = context ?? CIContext(options: [.cacheIntermediates: false])
    }

    public static func assetID(takeID: String) -> String { "rear2-wide-extended-\(takeID)" }

    // MARK: Encoded take

    public func process(
        take: MultiPhotoTake,
        dataByAssetID: [String: Data],
        calibration: MultiPhotoCalibrationProfile?,
        options: WideExtendedCompositionOptions = .default,
        outputFormat: MultiPhotoOutputFormat = .heif
    ) throws -> WideExtendedCompositionResult {
        if let reason = WideExtendedCompositionPolicy.blockReason(for: take) {
            throw WideExtendedCompositionError.blocked(reason)
        }
        guard let wideAsset = take.assets.first(where: { $0.role == .backWide }),
              let ultraWideAsset = take.assets.first(where: { $0.role == .backUltraWide }) else {
            throw WideExtendedCompositionError.blocked("wide_extended_role_missing")
        }
        guard let wideData = dataByAssetID[wideAsset.id] else {
            throw WideExtendedCompositionError.missingData(.backWide)
        }
        guard let ultraWideData = dataByAssetID[ultraWideAsset.id] else {
            throw WideExtendedCompositionError.missingData(.backUltraWide)
        }
        guard let wide = CIImage(data: wideData, options: [.applyOrientationProperty: true]) else {
            throw WideExtendedCompositionError.invalidImageData(.backWide)
        }
        guard let ultraWide = CIImage(data: ultraWideData, options: [.applyOrientationProperty: true]) else {
            throw WideExtendedCompositionError.invalidImageData(.backUltraWide)
        }
        // DISTTABLE1112: only a lens with a table entry is straightened; without one this is `nil`
        // and the merge runs exactly as before.
        var distortion: WideExtendedDistortionInput?
        // MERGEADJ1113: the user's adjustment. Its size change is already in `zoomRatio(calibration:)`;
        // its k1 change is added to the ultra-wide's table values (or stands alone without an entry), and
        // its offset, turned from the sensor frame to this photo's own orientation, is where the wide is
        // taken to sit.
        let adjustment = calibration?.mergeAdjustment ?? .identity
        if calibration?.lensDistortion?.isEmpty == false || adjustment.ultraWideK1Delta != 0 {
            let input = WideExtendedDistortionInput(
                wide: calibration?.lensDistortion(for: .backWide),
                ultraWide: adjustment.ultraWideDistortion(
                    base: calibration?.lensDistortion(for: .backUltraWide),
                    photoWidth: Int(ultraWide.extent.width),
                    photoHeight: Int(ultraWide.extent.height)
                ),
                wideOrientation: Self.exifOrientation(of: wideData),
                ultraWideOrientation: Self.exifOrientation(of: ultraWideData)
            )
            distortion = input.isEmpty ? nil : input
        }
        var nominalOffset = WideExtendedNominalOffset.zero
        if adjustment.offsetX != 0 || adjustment.offsetY != 0 {
            let offset = adjustment.registrationOffset(
                ultraWideWidth: Double(ultraWide.extent.width),
                ultraWideHeight: Double(ultraWide.extent.height),
                exifOrientation: Self.exifOrientation(of: ultraWideData)
            )
            nominalOffset = WideExtendedNominalOffset(x: offset.x, y: offset.y)
        }
        let composite = try compose(
            wide: wide,
            ultraWide: ultraWide,
            zoomRatio: WideExtendedCompositionPolicy.zoomRatio(calibration: calibration),
            options: options,
            distortion: distortion,
            nominalOffset: nominalOffset
        )
        var diagnostics = composite.diagnostics
        diagnostics.adjustment = adjustment
        diagnostics.distortionStatus = calibration?.lensDistortionStatus?
            .sorted { $0.key < $1.key }
            .map { "\($0.key):\($0.value)" }
            .joined(separator: ",")
        diagnostics.captureSkewMilliseconds = WideExtendedCompositionPolicy
            .captureSkewNanoseconds(in: take)
            .map { Double($0) / 1_000_000 }
        let bounds = CGRect(x: 0, y: 0, width: diagnostics.canvasWidth, height: diagnostics.canvasHeight)
        guard let rendered = context.createCGImage(
            composite.image,
            from: bounds,
            format: .RGBA8,
            colorSpace: composite.colorSpace
        ) else {
            throw WideExtendedCompositionError.renderFailed
        }
        let data = try encode(rendered, format: outputFormat)
        let asset = MultiPhotoCompositionAsset(
            id: Self.assetID(takeID: take.takeID),
            sourceAssetIDs: [wideAsset.id, ultraWideAsset.id],
            targetFOV: .wideExtended,
            referenceRole: .backWide,
            calibrationVersion: calibration?.version ?? MultiPhotoCalibrationProfile.baseline.version,
            dimensions: MultiPhotoDimensions(width: rendered.width, height: rendered.height),
            registrationResidualPixels: (1 - diagnostics.confidence) * 2,
            confidence: diagnostics.confidence,
            byteCount: data.count
        )
        return WideExtendedCompositionResult(data: data, asset: asset, diagnostics: diagnostics)
    }

    // MARK: Images

    /// `wide` and `ultraWide` must already be oriented the same way.
    public func compose(
        wide: CIImage,
        ultraWide: CIImage,
        zoomRatio: Double,
        options: WideExtendedCompositionOptions = .default,
        distortion: WideExtendedDistortionInput? = nil,
        nominalOffset: WideExtendedNominalOffset = .zero
    ) throws -> WideExtendedComposite {
        var wideSource = normalized(wide)
        var ultraSource = normalized(ultraWide)
        // DISTTABLE1112: straighten each lens that has table values, before anything is measured.
        // The picture keeps its size; `valid` is the part that still holds real pixels.
        var wideValid: CGRect?
        var ultraValid: CGRect?
        var appliedWide: ResolvedLensDistortion?
        var appliedUltraWide: ResolvedLensDistortion?
        if let distortion {
            if let entry = distortion.wide,
               let corrected = undistorted(wideSource, entry, orientation: distortion.wideOrientation) {
                wideSource = corrected.image
                wideValid = corrected.valid
                appliedWide = entry
            }
            if let entry = distortion.ultraWide,
               let corrected = undistorted(ultraSource, entry, orientation: distortion.ultraWideOrientation) {
                ultraSource = corrected.image
                ultraValid = corrected.valid
                appliedUltraWide = entry
            }
        }
        let wideSize = wideSource.extent.size
        let ultraSize = ultraSource.extent.size
        guard wideSize.width >= 16, wideSize.height >= 16,
              ultraSize.width >= 16, ultraSize.height >= 16 else {
            throw WideExtendedCompositionError.invalidDimensions
        }
        guard (wideSize.width >= wideSize.height) == (ultraSize.width >= ultraSize.height) else {
            throw WideExtendedCompositionError.orientationMismatch
        }
        guard let canvas = WideExtendedCompositionPolicy.canvas(
            wide: MultiPhotoDimensions(width: Int(wideSize.width), height: Int(wideSize.height)),
            zoomRatio: zoomRatio,
            maximumPixels: options.maximumOutputPixels
        ) else {
            throw WideExtendedCompositionError.invalidDimensions
        }
        let ratio = canvas.zoomRatio
        let placedWidth = CGFloat(canvas.wideDimensions.width)
        let placedHeight = CGFloat(canvas.wideDimensions.height)
        let wideRect = CGRect(x: 0, y: 0, width: placedWidth, height: placedHeight)
        // Part of the wide that is blended in: all of it unless straightening emptied its edge.
        var blendRect = wideRect
        if let wideValid, wideValid != wideSource.extent {
            let scaleX = placedWidth / wideSize.width, scaleY = placedHeight / wideSize.height
            let minX = (wideValid.minX * scaleX).rounded(.up), minY = (wideValid.minY * scaleY).rounded(.up)
            let scaled = CGRect(
                x: minX, y: minY,
                width: (wideValid.maxX * scaleX).rounded(.down) - minX,
                height: (wideValid.maxY * scaleY).rounded(.down) - minY
            ).intersection(wideRect)
            if !scaled.isNull, scaled.width >= 16, scaled.height >= 16 { blendRect = scaled }
        }

        // (1) The wide keeps its own pixels unless the pixel cap applies.
        let placedWide = canvas.appliedScale < 1
            ? resampled(wideSource, scaleX: placedWidth / wideSize.width, scaleY: placedHeight / wideSize.height)
                .cropped(to: wideRect)
            : wideSource

        // (3) Where the wide sits inside the ultra-wide.
        // MERGEADJ1113: the search starts from the user's position, and that position is kept when the
        // two pictures cannot be matched. With no adjustment this is the exact centre, as before.
        let unmatched = Registration(
            offsetX: nominalOffset.x, offsetY: nominalOffset.y, scale: 1, confidence: 0, gains: (1, 1, 1)
        )
        let registration = register(
            wide: wideSource, ultraWide: ultraSource, ratio: ratio, options: options, center: nominalOffset
        )
        let nominalCanvas = CGRect(
            x: -(CGFloat(canvas.dimensions.width) - placedWidth) / 2,
            y: -(CGFloat(canvas.dimensions.height) - placedHeight) / 2,
            width: CGFloat(canvas.dimensions.width),
            height: CGFloat(canvas.dimensions.height)
        )
        var usedRegistration = registration.confidence >= options.minimumConfidence
        var placement = ultraWidePlacement(
            ultraSize: ultraSize, wideRect: wideRect, ratio: ratio,
            registration: usedRegistration ? registration : unmatched, valid: ultraValid
        )
        var outputRect = nominalCanvas.intersection(placement.coverage)
        if usedRegistration, !outputRect.contains(wideRect) {
            // A placement that cannot even surround the wide is not a registration.
            usedRegistration = false
            placement = ultraWidePlacement(
                ultraSize: ultraSize, wideRect: wideRect, ratio: ratio, registration: unmatched, valid: ultraValid
            )
            outputRect = nominalCanvas.intersection(placement.coverage)
        }
        guard !outputRect.isNull, outputRect.contains(wideRect) else {
            throw WideExtendedCompositionError.invalidDimensions
        }
        let nominal = ultraWidePlacement(
            ultraSize: ultraSize, wideRect: wideRect, ratio: ratio, registration: unmatched, valid: ultraValid
        )

        // (2) Ultra-wide stretched to the canvas (Lanczos), then moved by whole pixels.
        var stretched = resampled(ultraSource, scaleX: placement.scaleX, scaleY: placement.scaleY)
        stretched = stretched.transformed(by: CGAffineTransform(
            translationX: placement.translation.x,
            y: placement.translation.y
        ))
        // (4) Ultra-wide colour and exposure follow the wide.
        let gains = registration.gains
        // WIDEBIG1112 (iPhone 11 Pro, 11/12): one gain for the whole frame left the wide as a bright box. The
        // ultra-wide was far darker than the wide and darker still towards its edges, and the clamp (0.65…1.55)
        // could not close the gap. The gain is now a smooth map: wide over ultra-wide where they overlap, both
        // blurred so detail and parallax do not print through, held at its edge value outside the overlap. The
        // two pictures then meet at the same brightness all along the seam.
        stretched = Self.locallyMatched(stretched, to: placedWide, overlap: blendRect, fallback: gains)

        // (5)/(6) Feathered edge inside the wide; wider when the registration is not trusted.
        let fraction = usedRegistration ? options.featherFraction : options.lowConfidenceFeatherFraction
        let feather = max(2, min(placedWidth, placedHeight) * CGFloat(fraction))
        let mask = featherMask(wideRect: blendRect, feather: feather, canvas: outputRect)
        guard let blend = CIFilter(name: "CIBlendWithMask") else {
            throw WideExtendedCompositionError.renderFailed
        }
        blend.setValue(placedWide, forKey: kCIInputImageKey)
        blend.setValue(stretched, forKey: kCIInputBackgroundImageKey)
        blend.setValue(mask, forKey: kCIInputMaskImageKey)
        guard let blended = blend.outputImage else {
            throw WideExtendedCompositionError.renderFailed
        }
        let output = blended
            .cropped(to: outputRect)
            .transformed(by: CGAffineTransform(translationX: -outputRect.minX, y: -outputRect.minY))

        var diagnostics = WideExtendedCompositionDiagnostics(
            canvasWidth: Int(outputRect.width),
            canvasHeight: Int(outputRect.height),
            wideOriginX: Int(-outputRect.minX),
            wideOriginY: Int(outputRect.maxY - wideRect.maxY),
            wideWidth: Int(placedWidth),
            wideHeight: Int(placedHeight),
            zoomRatio: ratio,
            appliedScale: canvas.appliedScale,
            shiftX: Double(placement.translation.x - nominal.translation.x),
            shiftY: Double(-(placement.translation.y - nominal.translation.y)),
            registrationScale: usedRegistration ? registration.scale : 1,
            confidence: registration.confidence,
            usedRegistration: usedRegistration,
            featherPixels: Double(feather),
            gainRed: gains.red,
            gainGreen: gains.green,
            gainBlue: gains.blue
        )
        if appliedWide != nil || appliedUltraWide != nil {
            func coefficients(_ entry: ResolvedLensDistortion?) -> [Double]? {
                entry.map { [$0.kernelCoefficients.0, $0.kernelCoefficients.1, $0.kernelCoefficients.2] }
            }
            diagnostics.distortionSource = (appliedUltraWide ?? appliedWide)?.source.rawValue
            diagnostics.ultraWideDistortionCoefficients = coefficients(appliedUltraWide)
            diagnostics.wideDistortionCoefficients = coefficients(appliedWide)
            diagnostics.distortionFitResidualPixels = (appliedUltraWide ?? appliedWide)?.fitResidualPixels
        }
        return WideExtendedComposite(
            image: output,
            colorSpace: outputColorSpace(for: wide),
            diagnostics: diagnostics
        )
    }

    // MARK: Geometry

    private struct Placement {
        let scaleX: CGFloat
        let scaleY: CGFloat
        let translation: CGPoint
        /// Whole-pixel area the stretched ultra-wide covers, in the wide's coordinates.
        let coverage: CGRect
    }

    private func ultraWidePlacement(
        ultraSize: CGSize,
        wideRect: CGRect,
        ratio: Double,
        registration: Registration,
        valid: CGRect? = nil
    ) -> Placement {
        // Footprint of the wide inside the ultra-wide, in ultra-wide pixels.
        let footprintWidth = ultraSize.width * CGFloat(registration.scale / ratio)
        let footprintHeight = ultraSize.height * CGFloat(registration.scale / ratio)
        let footprintMinX = ultraSize.width * CGFloat(0.5 + registration.offsetX) - footprintWidth / 2
        let footprintMinY = ultraSize.height * CGFloat(0.5 + registration.offsetY) - footprintHeight / 2
        let scaleX = wideRect.width / footprintWidth
        let scaleY = wideRect.height / footprintHeight
        // Whole pixels only: a fractional move would resample the stretched image a second time.
        let translation = CGPoint(
            x: (-footprintMinX * scaleX).rounded(),
            y: (-footprintMinY * scaleY).rounded()
        )
        var extent = CGRect(
            x: translation.x,
            y: translation.y,
            width: ultraSize.width * scaleX,
            height: ultraSize.height * scaleY
        )
        if let valid {
            // DISTTABLE1112: only the part of the straightened ultra-wide that holds real pixels.
            extent = CGRect(
                x: translation.x + valid.minX * scaleX,
                y: translation.y + valid.minY * scaleY,
                width: valid.width * scaleX,
                height: valid.height * scaleY
            )
        }
        let minX = extent.minX.rounded(.up), minY = extent.minY.rounded(.up)
        let coverage = CGRect(
            x: minX,
            y: minY,
            width: max(0, (extent.maxX + 0.001).rounded(.down) - minX),
            height: max(0, (extent.maxY + 0.001).rounded(.down) - minY)
        )
        return Placement(scaleX: scaleX, scaleY: scaleY, translation: translation, coverage: coverage)
    }

    /// DISTTABLE1112: the same radial kernel and convention the three-lens renderers use
    /// (`CameraMetalImageKernels.radialUndistortion`, radius = long side). `image` starts at (0, 0).
    private func undistorted(
        _ image: CIImage,
        _ distortion: ResolvedLensDistortion,
        orientation: Int
    ) -> (image: CIImage, valid: CGRect)? {
        let extent = image.extent
        guard let corrected = LensDistortionImageCorrection.undistorted(
            image, distortion, exifOrientation: orientation
        ) else { return nil }
        let coefficients = distortion.kernelCoefficients
        let valid = LensDistortionGeometry.validRect(
            imageWidth: Double(extent.width), imageHeight: Double(extent.height),
            placement: corrected.placement, coefficients: [coefficients.0, coefficients.1, coefficients.2]
        )
        return (
            corrected.image,
            CGRect(
                x: extent.minX + valid.minX, y: extent.maxY - valid.maxY,
                width: valid.width, height: valid.height
            )
        )
    }

    static func exifOrientation(of data: Data) -> Int {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let value = properties[kCGImagePropertyOrientation] as? Int, (1...8).contains(value) else {
            return 1
        }
        return value
    }

    private func normalized(_ image: CIImage) -> CIImage {
        let extent = image.extent.integral
        return image
            .cropped(to: extent)
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
    }

    /// Lanczos resample about the origin; edges are replicated so the border stays opaque.
    private func resampled(_ image: CIImage, scaleX: CGFloat, scaleY: CGFloat) -> CIImage {
        let extent = image.extent
        let target = CGRect(x: 0, y: 0, width: extent.width * scaleX, height: extent.height * scaleY)
        return image
            .clampedToExtent()
            .applyingFilter("CILanczosScaleTransform", parameters: [
                kCIInputScaleKey: scaleY,
                kCIInputAspectRatioKey: scaleX / scaleY
            ])
            .cropped(to: target)
    }

    /// 1 in the middle of the wide, falling smoothly to 0 exactly at its edge.
    private func featherMask(wideRect: CGRect, feather: CGFloat, canvas: CGRect) -> CIImage {
        func ramp(from start: CGPoint, to end: CGPoint) -> CIImage {
            CIFilter(name: "CISmoothLinearGradient", parameters: [
                "inputPoint0": CIVector(x: start.x, y: start.y),
                "inputPoint1": CIVector(x: end.x, y: end.y),
                "inputColor0": CIColor.black,
                "inputColor1": CIColor.white
            ])?.outputImage ?? CIImage(color: .white)
        }
        let ramps = [
            ramp(from: CGPoint(x: wideRect.minX, y: 0), to: CGPoint(x: wideRect.minX + feather, y: 0)),
            ramp(from: CGPoint(x: wideRect.maxX, y: 0), to: CGPoint(x: wideRect.maxX - feather, y: 0)),
            ramp(from: CGPoint(x: 0, y: wideRect.minY), to: CGPoint(x: 0, y: wideRect.minY + feather)),
            ramp(from: CGPoint(x: 0, y: wideRect.maxY), to: CGPoint(x: 0, y: wideRect.maxY - feather))
        ]
        let product = ramps.dropFirst().reduce(ramps[0]) { partial, next in
            next.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: partial])
        }
        return product
            .cropped(to: wideRect)
            .composited(over: CIImage(color: .black))
            .cropped(to: canvas)
    }

    private func outputColorSpace(for wide: CIImage) -> CGColorSpace {
        if let space = wide.colorSpace, space.model == .rgb, space.supportsOutput {
            return space
        }
        return CGColorSpace(name: CGColorSpace.sRGB)!
    }

    // MARK: Registration

    struct Registration: Equatable {
        /// Centre of the wide inside the ultra-wide, as a fraction of the ultra-wide (x right, y up).
        var offsetX: Double
        var offsetY: Double
        /// Size of the wide's footprint relative to the calibrated one.
        var scale: Double
        var confidence: Double
        var gains: (red: Double, green: Double, blue: Double)

        static let identity = Registration(offsetX: 0, offsetY: 0, scale: 1, confidence: 0, gains: (1, 1, 1))

        static func == (lhs: Registration, rhs: Registration) -> Bool {
            lhs.offsetX == rhs.offsetX && lhs.offsetY == rhs.offsetY && lhs.scale == rhs.scale
                && lhs.confidence == rhs.confidence && lhs.gains == rhs.gains
        }
    }

    /// Working-space thumbnail; row 0 is the top of the image.
    private struct Raster {
        let width: Int
        let height: Int
        let red: [Float]
        let green: [Float]
        let blue: [Float]
        let luminance: [Float]
    }

    private struct Candidate {
        var scale: Double
        var shiftX: Double
        var shiftY: Double
        var cost: Double
    }

    private static let coarseLongSide: CGFloat = 96
    private static let fineLongSide: CGFloat = 384

    func register(
        wide: CIImage,
        ultraWide: CIImage,
        ratio: Double,
        options: WideExtendedCompositionOptions,
        center: WideExtendedNominalOffset = .zero
    ) -> Registration {
        let wideSize = wide.extent.size
        let ultraSize = ultraWide.extent.size
        let wideLongSide = max(wideSize.width, wideSize.height)
        // Both thumbnails share one pixel scale, so the calibrated footprint has the wide thumbnail's size.
        func rasters(longSide: CGFloat) -> (wide: Raster, ultraWide: Raster)? {
            let factor = min(1, longSide / wideLongSide)
            let wideWidth = max(8, Int((wideSize.width * factor).rounded()))
            let wideHeight = max(8, Int((wideSize.height * factor).rounded()))
            let ultraWidth = max(8, Int((CGFloat(wideWidth) * CGFloat(ratio)).rounded()))
            let ultraHeight = max(8, Int((CGFloat(wideHeight) * CGFloat(ratio)).rounded()))
            guard let wideRaster = raster(wide, width: wideWidth, height: wideHeight),
                  let ultraRaster = raster(ultraWide, width: ultraWidth, height: ultraHeight) else { return nil }
            return (wideRaster, ultraRaster)
        }
        guard let coarse = rasters(longSide: Self.coarseLongSide) else { return .identity }
        // MERGEADJ1113: the search is centred on `center`; in thumbnail pixels, row 0 at the top.
        func base(_ raster: Raster) -> (x: Double, y: Double) {
            (center.x * Double(raster.width), -center.y * Double(raster.height))
        }
        let coarseBase = base(coarse.ultraWide)

        // Coarse: every scale, every second pixel of shift.
        let deviation = options.maximumScaleDeviation
        let scaleSteps = Int((deviation / 0.01).rounded())
        let scales = (-scaleSteps...scaleSteps).map { 1 + Double($0) * 0.01 }
        let footprintWidth = Double(coarse.ultraWide.width) / ratio
        let radius = max(2, Int((footprintWidth * options.maximumShiftFraction).rounded(.up)))
        let luminanceGain = Self.luminanceGain(
            wide: coarse.wide, ultraWide: coarse.ultraWide, ratio: ratio,
            shiftX: coarseBase.x, shiftY: coarseBase.y
        )
        var best = Candidate(scale: 1, shiftX: coarseBase.x, shiftY: coarseBase.y, cost: .infinity)
        var surface: [Double: [Double]] = [:]
        for scale in scales {
            var costs: [Double] = []
            for shiftY in stride(from: -radius, through: radius, by: 2) {
                for shiftX in stride(from: -radius, through: radius, by: 2) {
                    let candidateX = coarseBase.x + Double(shiftX), candidateY = coarseBase.y + Double(shiftY)
                    let cost = Self.cost(
                        wide: coarse.wide, ultraWide: coarse.ultraWide, ratio: ratio,
                        scale: scale, shiftX: candidateX, shiftY: candidateY,
                        step: 2, gain: luminanceGain
                    )
                    guard cost.isFinite else { continue }
                    costs.append(cost)
                    if cost < best.cost {
                        best = Candidate(scale: scale, shiftX: candidateX, shiftY: candidateY, cost: cost)
                    }
                }
            }
            surface[scale] = costs
        }
        guard best.cost.isFinite else { return .identity }
        let coarseBest = best
        best = Self.refine(
            best, wide: coarse.wide, ultraWide: coarse.ultraWide, ratio: ratio,
            scaleStep: 0.005, scaleSteps: deviation > 0 ? 1 : 0, shiftRadius: 2, step: 1,
            gain: luminanceGain, scaleLimit: deviation
        )

        // Fine: a larger thumbnail around the coarse answer.
        var finest = coarse
        if let fine = rasters(longSide: Self.fineLongSide),
           Double(fine.wide.width) >= Double(coarse.wide.width) * 1.5 {
            let factor = Double(fine.wide.width) / Double(coarse.wide.width)
            let start = Candidate(
                scale: best.scale,
                shiftX: (best.shiftX * factor).rounded(),
                shiftY: (best.shiftY * factor).rounded(),
                cost: .infinity
            )
            let step = max(1, Int((Double(fine.wide.width) / 64).rounded()))
            best = Self.refine(
                start, wide: fine.wide, ultraWide: fine.ultraWide, ratio: ratio,
                scaleStep: 0.0025, scaleSteps: deviation > 0 ? 2 : 0,
                shiftRadius: Int((factor * 1.5).rounded(.up)), step: step,
                gain: luminanceGain, scaleLimit: deviation
            )
            finest = fine
        }
        guard best.cost.isFinite else { return .identity }
        best = Self.subpixel(best, wide: finest.wide, ultraWide: finest.ultraWide, ratio: ratio, gain: luminanceGain)

        // Confidence: a clear minimum, a small residual, and enough texture to mean something.
        let costs = surface[coarseBest.scale] ?? []
        let mean = costs.isEmpty ? 0 : costs.reduce(0, +) / Double(costs.count)
        let distinct = mean > 0.000_001 ? min(max((mean - coarseBest.cost) / mean, 0), 1) : 0
        let residual = min(max(1 - best.cost / 0.2, 0), 1)
        let texture = min(max(Self.contrast(coarse.wide) / 0.03, 0), 1)
        var confidence = distinct * residual * texture
        if abs(coarseBest.shiftX - coarseBase.x) >= Double(radius) - 0.5
            || abs(coarseBest.shiftY - coarseBase.y) >= Double(radius) - 0.5 {
            confidence *= 0.5   // the minimum sits on the search border
        }

        let gains = Self.colorGains(
            wide: finest.wide, ultraWide: finest.ultraWide, ratio: ratio,
            candidate: confidence >= options.minimumConfidence
                ? best
                : Candidate(scale: 1, shiftX: base(finest.ultraWide).x, shiftY: base(finest.ultraWide).y, cost: 0)
        )
        return Registration(
            offsetX: best.shiftX / Double(finest.ultraWide.width),
            offsetY: -best.shiftY / Double(finest.ultraWide.height),
            scale: best.scale,
            confidence: confidence.isFinite ? confidence : 0,
            gains: gains
        )
    }

    private func raster(_ image: CIImage, width: Int, height: Int) -> Raster? {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0, width > 0, height > 0 else { return nil }
        let scaled = resampled(
            image,
            scaleX: CGFloat(width) / extent.width,
            scaleY: CGFloat(height) / extent.height
        )
        var pixels = [Float](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            // No colour space: the values stay in the context's working space, where the gains are applied.
            context.render(
                scaled,
                toBitmap: base,
                rowBytes: width * 4 * MemoryLayout<Float>.size,
                bounds: CGRect(x: 0, y: 0, width: width, height: height),
                format: .RGBAf,
                colorSpace: nil
            )
        }
        let count = width * height
        var red = [Float](repeating: 0, count: count)
        var green = [Float](repeating: 0, count: count)
        var blue = [Float](repeating: 0, count: count)
        var luminance = [Float](repeating: 0, count: count)
        for index in 0..<count {
            let r = pixels[index * 4], g = pixels[index * 4 + 1], b = pixels[index * 4 + 2]
            guard r.isFinite, g.isFinite, b.isFinite else { continue }
            red[index] = r
            green[index] = g
            blue[index] = b
            // Square root: close to perceptual, so shadows count as much as highlights.
            luminance[index] = min(max(0.2126 * r + 0.7152 * g + 0.0722 * b, 0), 4).squareRoot()
        }
        return Raster(width: width, height: height, red: red, green: green, blue: blue, luminance: luminance)
    }

    /// Visits the ultra-wide position under every `step`-th wide pixel for one candidate.
    private static func forEachSample(
        wide: Raster,
        ultraWide: Raster,
        ratio: Double,
        scale: Double,
        shiftX: Double,
        shiftY: Double,
        step: Int,
        _ body: (_ wideIndex: Int, _ index: Int, _ fractionX: Float, _ fractionY: Float) -> Void
    ) -> Int {
        let footprintWidth = Double(ultraWide.width) * scale / ratio
        let footprintHeight = Double(ultraWide.height) * scale / ratio
        let originX = Double(ultraWide.width) / 2 + shiftX - footprintWidth / 2
        let originY = Double(ultraWide.height) / 2 + shiftY - footprintHeight / 2
        let stepX = footprintWidth / Double(wide.width)
        let stepY = footprintHeight / Double(wide.height)
        var visited = 0
        var row = step / 2
        while row < wide.height {
            let positionY = originY + (Double(row) + 0.5) * stepY - 0.5
            let baseY = Int(positionY.rounded(.down))
            if baseY >= 0, baseY + 1 < ultraWide.height {
                let fractionY = Float(positionY - Double(baseY))
                var column = step / 2
                while column < wide.width {
                    let positionX = originX + (Double(column) + 0.5) * stepX - 0.5
                    let baseX = Int(positionX.rounded(.down))
                    if baseX >= 0, baseX + 1 < ultraWide.width {
                        body(
                            row * wide.width + column,
                            baseY * ultraWide.width + baseX,
                            Float(positionX - Double(baseX)),
                            fractionY
                        )
                        visited += 1
                    }
                    column += step
                }
            }
            row += step
        }
        return visited
    }

    @inline(__always)
    private static func bilinear(
        _ values: UnsafeBufferPointer<Float>,
        width: Int,
        index: Int,
        fractionX: Float,
        fractionY: Float
    ) -> Float {
        let top = values[index] + (values[index + 1] - values[index]) * fractionX
        let bottom = values[index + width] + (values[index + width + 1] - values[index + width]) * fractionX
        return top + (bottom - top) * fractionY
    }

    /// Mean absolute luminance difference; infinite when too little of the wide lands inside the ultra-wide.
    private static func cost(
        wide: Raster,
        ultraWide: Raster,
        ratio: Double,
        scale: Double,
        shiftX: Double,
        shiftY: Double,
        step: Int,
        gain: Float
    ) -> Double {
        var sum: Float = 0
        let expected = ((wide.width + step - 1) / step) * ((wide.height + step - 1) / step)
        let visited = wide.luminance.withUnsafeBufferPointer { widePointer in
            ultraWide.luminance.withUnsafeBufferPointer { ultraPointer in
                forEachSample(
                    wide: wide, ultraWide: ultraWide, ratio: ratio,
                    scale: scale, shiftX: shiftX, shiftY: shiftY, step: step
                ) { wideIndex, index, fractionX, fractionY in
                    let candidate = bilinear(
                        ultraPointer, width: ultraWide.width, index: index,
                        fractionX: fractionX, fractionY: fractionY
                    )
                    sum += abs(widePointer[wideIndex] - candidate * gain)
                }
            }
        }
        guard visited > 0, visited * 10 >= expected * 9 else { return .infinity }
        return Double(sum) / Double(visited)
    }

    private static func refine(
        _ start: Candidate,
        wide: Raster,
        ultraWide: Raster,
        ratio: Double,
        scaleStep: Double,
        scaleSteps: Int,
        shiftRadius: Int,
        step: Int,
        gain: Float,
        scaleLimit: Double
    ) -> Candidate {
        var best = start
        best.cost = .infinity
        for scaleIndex in -scaleSteps...scaleSteps {
            let scale = min(max(start.scale + Double(scaleIndex) * scaleStep, 1 - scaleLimit), 1 + scaleLimit)
            for offsetY in -shiftRadius...shiftRadius {
                for offsetX in -shiftRadius...shiftRadius {
                    let shiftX = start.shiftX + Double(offsetX)
                    let shiftY = start.shiftY + Double(offsetY)
                    let value = cost(
                        wide: wide, ultraWide: ultraWide, ratio: ratio,
                        scale: scale, shiftX: shiftX, shiftY: shiftY, step: step, gain: gain
                    )
                    if value < best.cost {
                        best = Candidate(scale: scale, shiftX: shiftX, shiftY: shiftY, cost: value)
                    }
                }
            }
        }
        return best
    }

    /// Parabola through the neighbours of the best whole-pixel shift.
    private static func subpixel(
        _ best: Candidate,
        wide: Raster,
        ultraWide: Raster,
        ratio: Double,
        gain: Float
    ) -> Candidate {
        func value(_ deltaX: Double, _ deltaY: Double) -> Double {
            cost(
                wide: wide, ultraWide: ultraWide, ratio: ratio, scale: best.scale,
                shiftX: best.shiftX + deltaX, shiftY: best.shiftY + deltaY, step: 1, gain: gain
            )
        }
        func vertex(_ before: Double, _ centre: Double, _ after: Double) -> Double {
            let curvature = before - 2 * centre + after
            guard before.isFinite, after.isFinite, centre.isFinite, curvature > 0.000_000_1 else { return 0 }
            return min(max(0.5 * (before - after) / curvature, -0.5), 0.5)
        }
        let centre = value(0, 0)
        var result = best
        result.shiftX += vertex(value(-1, 0), centre, value(1, 0))
        result.shiftY += vertex(value(0, -1), centre, value(0, 1))
        result.cost = centre.isFinite ? centre : best.cost
        return result
    }

    private static func luminanceGain(
        wide: Raster, ultraWide: Raster, ratio: Double, shiftX: Double = 0, shiftY: Double = 0
    ) -> Float {
        var wideSum: Float = 0
        var ultraSum: Float = 0
        let visited = wide.luminance.withUnsafeBufferPointer { widePointer in
            ultraWide.luminance.withUnsafeBufferPointer { ultraPointer in
                forEachSample(
                    wide: wide, ultraWide: ultraWide, ratio: ratio,
                    scale: 1, shiftX: shiftX, shiftY: shiftY, step: 1
                ) { wideIndex, index, fractionX, fractionY in
                    wideSum += widePointer[wideIndex]
                    ultraSum += bilinear(
                        ultraPointer, width: ultraWide.width, index: index,
                        fractionX: fractionX, fractionY: fractionY
                    )
                }
            }
        }
        guard visited > 0, ultraSum > 0.000_1, wideSum > 0.000_1 else { return 1 }
        return min(max(wideSum / ultraSum, 0.5), 2)
    }

    private static func contrast(_ raster: Raster) -> Double {
        guard !raster.luminance.isEmpty else { return 0 }
        let mean = raster.luminance.reduce(0, +) / Float(raster.luminance.count)
        let deviation = raster.luminance.reduce(Float(0)) { $0 + abs($1 - mean) }
        return Double(deviation / Float(raster.luminance.count))
    }

    /// The ultra-wide multiplied by a smooth gain map so it meets `wide` at the same brightness and colour over
    /// `overlap`. Falls back to the per-channel `fallback` gains when the map cannot be built.
    static func locallyMatched(
        _ ultraWide: CIImage,
        to wide: CIImage,
        overlap: CGRect,
        fallback: (red: Double, green: Double, blue: Double)
    ) -> CIImage {
        func uniform(_ image: CIImage) -> CIImage {
            image.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: CGFloat(fallback.red), y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: CGFloat(fallback.green), z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: CGFloat(fallback.blue), w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)
            ])
        }
        let short = min(overlap.width, overlap.height)
        guard short >= 16, !ultraWide.extent.isInfinite, ultraWide.extent.contains(overlap.insetBy(dx: 1, dy: 1)) else {
            return uniform(ultraWide)
        }
        // Low frequencies only: about a sixth of the overlap's short side.
        let sigma = Double(short) / 6
        func smooth(_ image: CIImage) -> CIImage {
            image.cropped(to: overlap).clampedToExtent()
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: sigma])
                .cropped(to: overlap)
        }
        // A small floor keeps deep shadow from producing a huge ratio.
        func floored(_ image: CIImage) -> CIImage {
            image.applyingFilter("CIColorMatrix", parameters: ["inputBiasVector": CIVector(x: 0.004, y: 0.004, z: 0.004, w: 0)])
        }
        // CIDivideBlendMode gives background / source and clamps the result to 1, so a gain above 1 cannot be held
        // in one map. Two maps, each at most 1: `darken` = wide / ultra-wide (where the ultra-wide is brighter) and
        // `lift` = ultra-wide / wide (where it is darker); the picture is multiplied by the first and divided by
        // the second. `lift` is floored at 1/8, so nothing is brightened more than eight times (three stops).
        // SEAMGAIN1112 (iPhone 11 Pro, 11/12): the limit was three times, in linear light, which is only about
        // 1.6 times as seen. An ultra-wide two stops under the wide (dim room) stayed darker than the wide all
        // round it and the wide showed as a bright box with a hard-looking edge.
        let smoothWide = floored(smooth(wide)), smoothUltra = floored(smooth(ultraWide))
        func extended(_ map: CIImage) -> CIImage {
            // Outside the overlap a map keeps the value it has on the overlap's edge, softened once more.
            map.cropped(to: overlap).clampedToExtent()
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: sigma / 2])
                .cropped(to: ultraWide.extent)
        }
        let darken = extended(smoothUltra.applyingFilter("CIDivideBlendMode", parameters: [
            kCIInputBackgroundImageKey: smoothWide
        ]).applyingFilter("CIColorClamp", parameters: [
            "inputMinComponents": CIVector(x: 0.125, y: 0.125, z: 0.125, w: 1),
            "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)
        ]))
        let lift = extended(smoothWide.applyingFilter("CIDivideBlendMode", parameters: [
            kCIInputBackgroundImageKey: smoothUltra
        ]).applyingFilter("CIColorClamp", parameters: [
            "inputMinComponents": CIVector(x: 0.125, y: 0.125, z: 0.125, w: 1),
            "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)
        ]))
        let darkened = ultraWide.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: darken])
        return lift.applyingFilter("CIDivideBlendMode", parameters: [kCIInputBackgroundImageKey: darkened])
            .cropped(to: ultraWide.extent)
    }

    /// Per-channel gain that takes the ultra-wide's overlap to the wide's, clamped like MultiPhotoCompositionProcessor.
    private static func colorGains(
        wide: Raster,
        ultraWide: Raster,
        ratio: Double,
        candidate: Candidate
    ) -> (red: Double, green: Double, blue: Double) {
        func gain(_ wideChannel: [Float], _ ultraChannel: [Float]) -> Double {
            var wideSum: Double = 0
            var ultraSum: Double = 0
            let visited = wideChannel.withUnsafeBufferPointer { widePointer in
                ultraChannel.withUnsafeBufferPointer { ultraPointer in
                    forEachSample(
                        wide: wide, ultraWide: ultraWide, ratio: ratio, scale: candidate.scale,
                        shiftX: candidate.shiftX, shiftY: candidate.shiftY, step: 1
                    ) { wideIndex, index, fractionX, fractionY in
                        wideSum += Double(widePointer[wideIndex])
                        ultraSum += Double(bilinear(
                            ultraPointer, width: ultraWide.width, index: index,
                            fractionX: fractionX, fractionY: fractionY
                        ))
                    }
                }
            }
            guard visited > 0 else { return 1 }
            let reference = wideSum / Double(visited)
            let source = ultraSum / Double(visited)
            guard reference.isFinite, source.isFinite else { return 1 }
            return min(max(reference / max(source, 0.005), 0.65), 1.55)
        }
        return (
            gain(wide.red, ultraWide.red),
            gain(wide.green, ultraWide.green),
            gain(wide.blue, ultraWide.blue)
        )
    }

    // MARK: Encoding

    private func encode(_ image: CGImage, format: MultiPhotoOutputFormat) throws -> Data {
        let output = NSMutableData()
        let type = format == .heif ? UTType.heic : UTType.jpeg
        guard let destination = CGImageDestinationCreateWithData(
            output,
            type.identifier as CFString,
            1,
            nil
        ) else {
            throw WideExtendedCompositionError.encodingFailed
        }
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: 1,
            kCGImagePropertyHasAlpha: false,
            kCGImageDestinationLossyCompressionQuality: 1.0  // PHOTOQ1101 (user: no compression)
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw WideExtendedCompositionError.encodingFailed
        }
        return output as Data
    }
}
