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
    /// AUDIT1113 (B3): short side, in pixels, of the grid the brightness maps are worked out on; 0 = full
    /// resolution. Only used when the overlap is at least twice this size.
    public var gainMapShortSide: Int
    /// MERGEAUTO1119: after the registration, the ultra-wide is fitted to the wide with a homography and a
    /// k1 correction worked out from the two pictures (`LensPairAlignmentFitter`), when that lowers the
    /// error along the seam.
    public var automaticAlignment: Bool
    /// Long side of the ultra-wide thumbnail the fit works on.
    public var automaticAlignmentLongSide: Int

    public init(
        maximumOutputPixels: Int64 = WideExtendedCompositionPolicy.maximumOutputPixels,
        featherFraction: Double = 0.05,
        lowConfidenceFeatherFraction: Double = 0.12,
        minimumConfidence: Double = 0.25,
        maximumShiftFraction: Double = 0.12,
        maximumScaleDeviation: Double = 0.04,
        gainMapShortSide: Int = 192,
        automaticAlignment: Bool = true,
        automaticAlignmentLongSide: Int = 768
    ) {
        self.maximumOutputPixels = max(1, maximumOutputPixels)
        self.featherFraction = min(max(featherFraction, 0.01), 0.25)
        self.lowConfidenceFeatherFraction = min(max(lowConfidenceFeatherFraction, self.featherFraction), 0.4)
        self.minimumConfidence = min(max(minimumConfidence, 0), 1)
        self.maximumShiftFraction = min(max(maximumShiftFraction, 0.01), 0.3)
        self.maximumScaleDeviation = min(max(maximumScaleDeviation, 0), 0.1)
        self.gainMapShortSide = max(0, gainMapShortSide)
        self.automaticAlignment = automaticAlignment
        self.automaticAlignmentLongSide = min(max(256, automaticAlignmentLongSide), 2048)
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
    /// DEVCAL1113: where the two pictures matched best, whether or not the match was trusted: the wide's
    /// centre relative to the ultra-wide's plain centre, as a fraction of the ultra-wide's width (x right)
    /// and height (y UP), both pictures upright.
    public var measuredOffsetX: Double?
    public var measuredOffsetY: Double?
    /// DEVCAL1113: the phone's own lens values the merge ran on; `nil` = none were available.
    public var deviceLens: MultiPhotoDeviceLensBase?
    /// DEVCAL1113: `wide_extended_device_check`, the phone's prediction next to the measurement.
    public var deviceCheckFields: [String: String]?
    /// MERGEHZ1113: what Horizon did to the ultra-wide picture before the merge; `nil` = not levelled.
    public var horizonLeveling: MultiPhotoHorizonLeveling?
    /// `true` when the two pictures were not levelled alike, which the merge cannot make up for.
    public var horizonMismatch: Bool?
    /// AUDIT1113 (B3): decode + compose + render + encode time, and the process footprint around it (MB).
    /// `peak_memory_mb` is the process's high-water mark after the merge: this merge's own peak when
    /// `peak_memory_raised` is true, otherwise the merge stayed below an earlier peak.
    public var renderMilliseconds: Double?
    public var memoryStartMegabytes: Double?
    public var memoryEndMegabytes: Double?
    public var peakMemoryMegabytes: Double?
    public var peakMemoryRaisedByMerge: Bool?
    /// Core Image render budget of the merge's own context; `nil` when the caller's context was used.
    public var renderBudgetMegabytes: Int?
    /// MERGEAUTO1119: what the automatic step found; `model == .none` when it changed nothing (see `reason`).
    /// `nil` when it did not run.
    public var automaticAlignment: LensPairAlignment?
    /// `true` when the fit was applied to the ultra-wide.
    public var automaticAlignmentApplied: Bool?
    /// Error along the inside of the wide's edge before and after the automatic step
    /// (`LensPairAlignmentFitter.seamError`, lower is better). Equal when nothing was applied.
    public var seamErrorBefore: Double?
    public var seamError: Double?
    /// MERGEAUTO1119 (local warp): largest move of the ultra-wide's pixels by the local warp, in pixels of
    /// the ultra-wide picture; `nil` when there was none.
    public var localWarpPixels: Double?
    public var localWarpMatches: Int?

    /// AUDIT1113: fields that change from run to run; left out when two merges are compared.
    public static let performanceFieldKeys: Set<String> = [
        "render_ms", "memory_start_mb", "memory_end_mb", "peak_memory_mb", "peak_memory_raised"
    ]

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
        // DEVCAL1113: `device_source` = live | stored | none.
        result.merge(MultiPhotoDeviceLensBase.diagnosticFields(for: deviceLens)) { _, new in new }
        result.merge(Self.horizonFields(horizonLeveling, mismatch: horizonMismatch)) { _, new in new }
        if let renderMilliseconds { result["render_ms"] = number(renderMilliseconds, 0) }
        if let memoryStartMegabytes { result["memory_start_mb"] = number(memoryStartMegabytes, 0) }
        if let memoryEndMegabytes { result["memory_end_mb"] = number(memoryEndMegabytes, 0) }
        if let peakMemoryMegabytes { result["peak_memory_mb"] = number(peakMemoryMegabytes, 0) }
        if let peakMemoryRaisedByMerge { result["peak_memory_raised"] = String(peakMemoryRaisedByMerge) }
        result["render_budget_mb"] = renderBudgetMegabytes.map(String.init) ?? "shared_context"
        // MERGEAUTO1119
        if let fit = automaticAlignment {
            result["auto_model"] = automaticAlignmentApplied == true ? fit.model.rawValue : "none"
            result["auto_fit"] = fit.model.rawValue
            if let reason = fit.reason { result["auto_reason"] = reason }
            result["auto_matches"] = "\(fit.usedMatches)"
            result["auto_rejected"] = "\(fit.rejectedMatches)"
            if fit.model != .none {
                result["auto_rotation_deg"] = number(fit.rotationDegrees, 3)
                result["auto_k1_delta"] = number(fit.k1Delta, 4)
                result["auto_perspective"] = "\(number(fit.homography[6], 4)),\(number(fit.homography[7], 4))"
                // Error of the matches in pixels of a 4032-pixel ultra-wide.
                result["auto_rms_px"] = "\(number(fit.rmsResidualBefore * 4032, 2))>\(number(fit.rmsResidual * 4032, 2))"
            }
        }
        if let localWarpPixels {
            result["local_warp_px"] = number(localWarpPixels, 1)
            result["local_warp_matches"] = String(localWarpMatches ?? 0)
        }
        if let seamErrorBefore { result["seam_error_before"] = number(seamErrorBefore, 5) }
        if let seamError { result["seam_error"] = number(seamError, 5) }
        return result
    }

    /// MERGEHZ1113: `none` when the pair was not levelled.
    static func horizonFields(_ leveling: MultiPhotoHorizonLeveling?, mismatch: Bool?) -> [String: String] {
        var result = [
            "horizon_roll_degrees": leveling.map {
                String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), $0.rollDegrees)
            } ?? "none",
            "horizon_source_long_side": leveling.map { String(Int($0.sourceLongSide)) } ?? "none"
        ]
        if mismatch == true { result["horizon_mismatch"] = "true" }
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
    /// MERGEHZ1113: what Horizon did to each picture; `nil` = as captured.
    public var wideLeveling: MultiPhotoHorizonLeveling?
    public var ultraWideLeveling: MultiPhotoHorizonLeveling?

    public init(
        wide: ResolvedLensDistortion? = nil,
        ultraWide: ResolvedLensDistortion? = nil,
        wideOrientation: Int = 1,
        ultraWideOrientation: Int = 1,
        wideLeveling: MultiPhotoHorizonLeveling? = nil,
        ultraWideLeveling: MultiPhotoHorizonLeveling? = nil
    ) {
        self.wide = wide
        self.ultraWide = ultraWide
        self.wideOrientation = wideOrientation
        self.ultraWideOrientation = ultraWideOrientation
        self.wideLeveling = wideLeveling
        self.ultraWideLeveling = ultraWideLeveling
    }

    public var isEmpty: Bool {
        wide == nil && ultraWide == nil && wideLeveling == nil && ultraWideLeveling == nil
    }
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
    /// and cropped about the middle, unless Horizon levelled it (`leveling`, MERGEHZ1113): then it is the
    /// picture before levelling at the same pixel scale, turned and cut. `nil` when there is nothing to
    /// straighten.
    public static func undistorted(
        _ image: CIImage,
        _ distortion: ResolvedLensDistortion,
        exifOrientation: Int,
        leveling: MultiPhotoHorizonLeveling? = nil
    ) -> (image: CIImage, placement: LensDistortionPlacement)? {
        let extent = image.extent
        guard !distortion.isIdentity,
              let placement = LensDistortionGeometry.placement(
                  distortion, imageWidth: Double(extent.width), imageHeight: Double(extent.height),
                  exifOrientation: exifOrientation, leveling: leveling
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

    /// AUDIT1113 (B3): what a context this core makes for itself may allocate per render, in megabytes
    /// (`CIContextOption.memoryTarget`). 45 MP iPhone 11 Pro merge on a Mac, rise in footprint over the call:
    /// unbounded ~2.0 GB, 128 MB ~1.3 GB, 64 MB ~1.0 GB. Too small a budget does not fail, it renders wrong: 48 MP
    /// sources at 64 MB came out mostly black (mean error 76 levels), at 128 MB within 1 level. The budget is
    /// therefore at least 128 MB and at least one source picture as RGBA8 (48 MP: 185 MB).
    public static let minimumRenderMemoryTargetMegabytes = 128

    /// MERGEBLK1119: the output canvas counts too. On the phone (iPhone 11 Pro, build 135, 12 MP sources, 42.6 MP
    /// canvas = 162 MB as RGBA8) a 128 MB and a 160 MB budget rendered everything outside the wide black, with no
    /// error; 192, 256, 512 and 2048 MB rendered it whole. The Mac renders it whole at 128 MB, so only the phone
    /// shows it. The budget is therefore the canvas as RGBA8 plus half again.
    public static let outputBudgetFactor = 1.5

    public static func renderMemoryTargetMegabytes(largestSourcePixels: Int, outputPixels: Int = 0) -> Int {
        let sourceMegabytes = (Double(max(0, largestSourcePixels)) * 4 / 1_048_576).rounded(.up)
        let outputMegabytes = (Double(max(0, outputPixels)) * 4 / 1_048_576 * outputBudgetFactor).rounded(.up)
        return max(minimumRenderMemoryTargetMegabytes, Int(sourceMegabytes), Int(outputMegabytes))
    }

    private let context: CIContext
    /// The core made `context` itself, so each `process` call gets a context of its own, budgeted for its
    /// sources and released when the call returns.
    private let ownsContext: Bool
    private let usesSoftwareRenderer: Bool
    /// `render_budget_mb` for the diagnostics; `nil` for a context handed in.
    private let renderBudgetMegabytes: Int?

    /// `context == nil`: the core makes its own GPU contexts with a bounded render budget. A context handed
    /// in is used as it is (a context's budget cannot be changed after it is made).
    public convenience init(context: CIContext? = nil) {
        if let context {
            self.init(context: context, ownsContext: false, usesSoftwareRenderer: false, budget: nil)
        } else {
            self.init(usesSoftwareRenderer: false)
        }
    }

    /// AUDIT1113: contexts of the core's own on the renderer the caller needs (the software renderer when
    /// the app may be in the background, where GPU work is refused), with the bounded render budget.
    public convenience init(usesSoftwareRenderer: Bool) {
        let budget = Self.minimumRenderMemoryTargetMegabytes
        self.init(
            context: Self.makeContext(usesSoftwareRenderer: usesSoftwareRenderer, memoryTargetMegabytes: budget),
            ownsContext: true, usesSoftwareRenderer: usesSoftwareRenderer, budget: budget
        )
    }

    private init(context: CIContext, ownsContext: Bool, usesSoftwareRenderer: Bool, budget: Int?) {
        self.context = context
        self.ownsContext = ownsContext
        self.usesSoftwareRenderer = usesSoftwareRenderer
        self.renderBudgetMegabytes = budget
    }

    public static func makeContext(usesSoftwareRenderer: Bool, memoryTargetMegabytes: Int) -> CIContext {
        CIContext(options: [
            .cacheIntermediates: false,
            .useSoftwareRenderer: usesSoftwareRenderer,
            .priorityRequestLow: true,
            .memoryTarget: max(minimumRenderMemoryTargetMegabytes, memoryTargetMegabytes)
        ])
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
        // MERGEHZ1113: with Horizon on, each picture was turned about its centre and cut smaller before
        // it reached the merge, at its own pixel scale. The zoom ratio is therefore unchanged; what
        // changes is where the wide is taken to sit (the offset turns with the picture and is counted in
        // the pixels before levelling) and the size the lens model is laid over.
        let wideLeveling = wideAsset.horizonLeveling.flatMap { $0.isUsable ? $0 : nil }
        let ultraWideLeveling = ultraWideAsset.horizonLeveling.flatMap { $0.isUsable ? $0 : nil }
        if calibration?.lensDistortion?.isEmpty == false || adjustment.ultraWideK1Delta != 0
            || wideLeveling != nil || ultraWideLeveling != nil {
            let input = WideExtendedDistortionInput(
                wide: calibration?.lensDistortion(for: .backWide),
                ultraWide: adjustment.ultraWideDistortion(
                    base: calibration?.lensDistortion(for: .backUltraWide),
                    photoWidth: ultraWideLeveling?.sourceWidth ?? Int(ultraWide.extent.width),
                    photoHeight: ultraWideLeveling?.sourceHeight ?? Int(ultraWide.extent.height)
                ),
                wideOrientation: Self.exifOrientation(of: wideData),
                ultraWideOrientation: Self.exifOrientation(of: ultraWideData),
                wideLeveling: wideLeveling,
                ultraWideLeveling: ultraWideLeveling
            )
            distortion = input.isEmpty ? nil : input
        }
        if distortion == nil, options.automaticAlignment {
            // MERGEAUTO1119: the automatic step may add a k1 of its own and needs the picture's orientation.
            distortion = WideExtendedDistortionInput(
                wideOrientation: Self.exifOrientation(of: wideData),
                ultraWideOrientation: Self.exifOrientation(of: ultraWideData)
            )
        }
        // DEVCAL1113: with `camera.multiPhoto.deviceCentreOffset` on, the phone's own centre offset is
        // the base and the user's offset is added to it; otherwise this is the user's adjustment alone.
        let placementAdjustment = calibration?.mergePlacementAdjustment ?? adjustment
        let ultraWideOrientation = Self.exifOrientation(of: ultraWideData)
        var nominalOffset = WideExtendedNominalOffset.zero
        if placementAdjustment.offsetX != 0 || placementAdjustment.offsetY != 0 {
            let offset = placementAdjustment.registrationOffset(
                ultraWideWidth: Double(ultraWide.extent.width),
                ultraWideHeight: Double(ultraWide.extent.height),
                exifOrientation: ultraWideOrientation,
                leveling: ultraWideLeveling
            )
            nominalOffset = WideExtendedNominalOffset(x: offset.x, y: offset.y)
        }
        // AUDIT1113: footprint and time of the merge itself, for `wide_extended_composition_completed`.
        let startMemory = ProcessMemoryFootprint.current()
        let startTime = DispatchTime.now().uptimeNanoseconds
        // AUDIT1113 (B3): a context for this merge alone, budgeted for its sources and released with it.
        let worker: WideExtendedCompositionCore
        if ownsContext {
            let largest = Int(max(wide.extent.width * wide.extent.height, ultraWide.extent.width * ultraWide.extent.height))
            let canvasPixels = WideExtendedCompositionPolicy.canvas(
                wide: MultiPhotoDimensions(width: Int(wide.extent.width), height: Int(wide.extent.height)),
                zoomRatio: WideExtendedCompositionPolicy.zoomRatio(calibration: calibration),
                maximumPixels: options.maximumOutputPixels
            ).map { Int($0.dimensions.pixelCount) } ?? 0
            let budget = Self.renderMemoryTargetMegabytes(largestSourcePixels: largest, outputPixels: canvasPixels)
            worker = WideExtendedCompositionCore(
                context: Self.makeContext(usesSoftwareRenderer: usesSoftwareRenderer, memoryTargetMegabytes: budget),
                ownsContext: false, usesSoftwareRenderer: usesSoftwareRenderer, budget: budget
            )
        } else {
            worker = self
        }
        let context = worker.context
        defer { context.clearCaches() }
        var composed: WideExtendedComposite?
        try autoreleasepool {
            composed = try worker.compose(
                wide: wide,
                ultraWide: ultraWide,
                zoomRatio: WideExtendedCompositionPolicy.zoomRatio(calibration: calibration),
                options: options,
                distortion: distortion,
                nominalOffset: nominalOffset,
                manuallyAdjusted: adjustment != .identity
            )
        }
        guard let composite = composed else { throw WideExtendedCompositionError.renderFailed }
        var diagnostics = composite.diagnostics
        diagnostics.adjustment = adjustment
        diagnostics.deviceLens = calibration?.deviceLens
        diagnostics.horizonLeveling = ultraWideLeveling
        if wideLeveling != nil || ultraWideLeveling != nil {
            let difference = abs((wideLeveling?.rollRadians ?? .infinity) - (ultraWideLeveling?.rollRadians ?? .infinity))
            diagnostics.horizonMismatch = !(difference < 0.000_1)
        }
        diagnostics.deviceCheckFields = Self.deviceCheckFields(
            diagnostics: diagnostics,
            ultraWideWidth: Double(ultraWide.extent.width),
            ultraWideHeight: Double(ultraWide.extent.height),
            ultraWideOrientation: ultraWideOrientation
        )
        diagnostics.distortionStatus = calibration?.lensDistortionStatus?
            .sorted { $0.key < $1.key }
            .map { "\($0.key):\($0.value)" }
            .joined(separator: ",")
        diagnostics.captureSkewMilliseconds = WideExtendedCompositionPolicy
            .captureSkewNanoseconds(in: take)
            .map { Double($0) / 1_000_000 }
        let bounds = CGRect(x: 0, y: 0, width: diagnostics.canvasWidth, height: diagnostics.canvasHeight)
        // AUDIT1113 (B3): the same call as before, so the encoder gets the same picture (no EXIF, no gain map,
        // orientation 1, quality 1.0, as before). Core Image renders it while the encoder reads it, in pieces
        // bounded by the context's render budget; a strip-by-strip source or `heifRepresentation` measured no
        // lower (the HEIF encoder holds the whole picture either way) and changed the encoded bytes.
        var encoded: Data?
        var renderedSize = MultiPhotoDimensions(width: 0, height: 0)
        try autoreleasepool {
            guard let rendered = context.createCGImage(
                composite.image,
                from: bounds,
                format: .RGBA8,
                colorSpace: composite.colorSpace
            ) else {
                throw WideExtendedCompositionError.renderFailed
            }
            renderedSize = MultiPhotoDimensions(width: rendered.width, height: rendered.height)
            encoded = try encode(rendered, format: outputFormat)
        }
        guard let data = encoded else { throw WideExtendedCompositionError.encodingFailed }
        let endMemory = ProcessMemoryFootprint.current()
        diagnostics.renderMilliseconds = Double(DispatchTime.now().uptimeNanoseconds - startTime) / 1_000_000
        diagnostics.memoryStartMegabytes = startMemory.footprintMegabytes
        diagnostics.memoryEndMegabytes = endMemory.footprintMegabytes
        // The process's own high-water mark; it is this merge's peak when the merge raised it.
        diagnostics.peakMemoryMegabytes = endMemory.lifetimePeakMegabytes
        diagnostics.peakMemoryRaisedByMerge = endMemory.lifetimePeakMegabytes > startMemory.lifetimePeakMegabytes
        diagnostics.renderBudgetMegabytes = worker.renderBudgetMegabytes
        let asset = MultiPhotoCompositionAsset(
            id: Self.assetID(takeID: take.takeID),
            sourceAssetIDs: [wideAsset.id, ultraWideAsset.id],
            targetFOV: .wideExtended,
            referenceRole: .backWide,
            calibrationVersion: calibration?.version ?? MultiPhotoCalibrationProfile.baseline.version,
            dimensions: renderedSize,
            registrationResidualPixels: (1 - diagnostics.confidence) * 2,
            confidence: diagnostics.confidence,
            byteCount: data.count
        )
        return WideExtendedCompositionResult(data: data, asset: asset, diagnostics: diagnostics)
    }

    /// DEVCAL1113: one line per merge that puts the phone's own prediction next to what the two pictures
    /// said. Both are given twice:
    /// - `*_offset_x / _y`: the wide's centre relative to the ultra-wide's plain centre, sensor frame
    ///   (x right, y down), fraction of the long side, the unit of the Adjust panel's stored offsets;
    /// - `*_shift_x / _y`: the same thing as `shift_x / shift_y` would report it against the plain centre
    ///   (output pixels, picture upright, x right, y down, the ultra-wide's movement, so the sign is the
    ///   opposite of the offset's).
    /// `measured_*` is the registration's own answer and is only worth reading when `used_registration`
    /// is true. The prediction is for a far subject; `parallax_1m_*` is how much the offset changes for
    /// a subject one metre away (divide by the distance in metres).
    /// MERGEHZ1113: on a pair Horizon levelled, `width` x `height` is the levelled picture; the offsets
    /// are turned back and counted against the long side before levelling, so they compare with takes
    /// that were not levelled. The `*_shift_*` values stay in the output's own (levelled) pixels.
    static func deviceCheckFields(
        diagnostics: WideExtendedCompositionDiagnostics,
        ultraWideWidth width: Double,
        ultraWideHeight height: Double,
        ultraWideOrientation orientation: Int
    ) -> [String: String] {
        func number(_ value: Double, _ digits: Int) -> String {
            String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), value)
        }
        // Output pixels the stretched ultra-wide spans.
        let spanX = Double(diagnostics.wideWidth) * diagnostics.zoomRatio
        let spanY = Double(diagnostics.wideHeight) * diagnostics.zoomRatio
        let leveling = diagnostics.horizonLeveling
        var fields = MultiPhotoDeviceLensBase.diagnosticFields(for: diagnostics.deviceLens)
        fields.merge(WideExtendedCompositionDiagnostics.horizonFields(
            leveling, mismatch: diagnostics.horizonMismatch
        )) { _, new in new }
        fields["used_registration"] = String(diagnostics.usedRegistration)
        fields["confidence"] = number(diagnostics.confidence, 3)
        fields["registration_scale"] = number(diagnostics.registrationScale, 4)
        fields["zoom_ratio"] = number(diagnostics.zoomRatio, 4)
        fields["shift_x"] = number(diagnostics.shiftX, 1)
        fields["shift_y"] = number(diagnostics.shiftY, 1)
        fields["ultra_wide_orientation"] = String(orientation)
        fields["canvas_span"] = "\(Int(spanX.rounded()))x\(Int(spanY.rounded()))"
        if let adjustment = diagnostics.adjustment {
            fields["adjust_offset_x"] = number(adjustment.offsetX, 5)
            fields["adjust_offset_y"] = number(adjustment.offsetY, 5)
        }
        var measuredSensor: (x: Double, y: Double)?
        if let x = diagnostics.measuredOffsetX, let y = diagnostics.measuredOffsetY, max(width, height) > 0 {
            let sensor = MultiPhotoMergeAdjustment.sensorOffset(
                fromRegistrationX: x, y: y, ultraWideWidth: width, ultraWideHeight: height,
                exifOrientation: orientation, leveling: leveling
            )
            measuredSensor = sensor
            fields["measured_offset_x"] = number(sensor.x, 5)
            fields["measured_offset_y"] = number(sensor.y, 5)
            fields["measured_shift_x"] = number(-x * spanX, 1)
            fields["measured_shift_y"] = number(y * spanY, 1)
        }
        if let device = diagnostics.deviceLens,
           let offsetX = device.defaults.offsetX, let offsetY = device.defaults.offsetY {
            let predicted = MultiPhotoMergeAdjustment(offsetX: offsetX, offsetY: offsetY).registrationOffset(
                ultraWideWidth: width, ultraWideHeight: height, exifOrientation: orientation, leveling: leveling
            )
            fields["predicted_shift_x"] = number(-predicted.x * spanX, 1)
            fields["predicted_shift_y"] = number(predicted.y * spanY, 1)
            if let measuredSensor {
                fields["difference_offset_x"] = number(measuredSensor.x - offsetX, 5)
                fields["difference_offset_y"] = number(measuredSensor.y - offsetY, 5)
            }
            if let parallax = DeviceLensGeometry.parallaxPerInverseMetre(
                ultraWide: device.defaults.raw?.ultraWide, ultraWideToWide: device.defaults.raw?.ultraWideToWide
            ) {
                fields["parallax_1m_offset_x"] = number(parallax.x, 5)
                fields["parallax_1m_offset_y"] = number(parallax.y, 5)
            }
        }
        return fields
    }

    // MARK: Images

    /// `wide` and `ultraWide` must already be oriented the same way.
    public func compose(
        wide: CIImage,
        ultraWide: CIImage,
        zoomRatio: Double,
        options: WideExtendedCompositionOptions = .default,
        distortion: WideExtendedDistortionInput? = nil,
        nominalOffset: WideExtendedNominalOffset = .zero,
        manuallyAdjusted: Bool = false
    ) throws -> WideExtendedComposite {
        var wideSource = normalized(wide)
        var ultraSource = normalized(ultraWide)
        let ultraOriginal = ultraSource
        // DISTTABLE1112: straighten each lens that has table values, before anything is measured.
        // The picture keeps its size; `valid` is the part that still holds real pixels.
        var wideValid: CGRect?
        var ultraValid: CGRect?
        var appliedWide: ResolvedLensDistortion?
        var appliedUltraWide: ResolvedLensDistortion?
        if let distortion {
            if let entry = distortion.wide,
               let corrected = undistorted(
                   wideSource, entry, orientation: distortion.wideOrientation, leveling: distortion.wideLeveling
               ) {
                wideSource = corrected.image
                wideValid = corrected.valid
                appliedWide = entry
            }
            if let entry = distortion.ultraWide,
               let corrected = undistorted(
                   ultraSource, entry, orientation: distortion.ultraWideOrientation,
                   leveling: distortion.ultraWideLeveling
               ) {
                ultraSource = corrected.image
                ultraValid = corrected.valid
                appliedUltraWide = entry
            }
        }
        // MERGEHZ1113: levelling cuts its window on whole pixels, rounded outwards, so the outermost ring
        // of a turned picture can be part empty (dark). That ring is not used.
        func withoutLevelledEdge(_ valid: CGRect?, _ image: CIImage, _ leveling: MultiPhotoHorizonLeveling?) -> CGRect? {
            guard let leveling, leveling.isUsable, leveling.rollRadians != 0 else { return valid }
            let inset = (valid ?? image.extent).insetBy(dx: 1, dy: 1)
            return inset.width >= 16 && inset.height >= 16 ? inset : valid
        }
        wideValid = withoutLevelledEdge(wideValid, wideSource, distortion?.wideLeveling)
        ultraValid = withoutLevelledEdge(ultraValid, ultraSource, distortion?.ultraWideLeveling)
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
        // MERGEAUTO1119: what shift and scale cannot take out (a turn or tilt between the lenses, the
        // perspective of a near plane, leftover distortion) is fitted from the two pictures and taken out of
        // the ultra-wide, so everything below works on a picture the registration is right for.
        var automatic: AutomaticAlignmentOutcome?
        var localWarpPixels: Double?
        var localWarpMatches: Int?
        if options.automaticAlignment {
            var outcome = automaticAlignment(
                wide: wideSource, ultraWide: ultraSource, ratio: ratio,
                registration: registration.confidence >= options.minimumConfidence ? registration : unmatched,
                limits: manuallyAdjusted ? .afterManualAdjustment : .default,
                longSide: CGFloat(options.automaticAlignmentLongSide)
            )
            if outcome.accepted, let warped = aligned(
                ultraOriginal: ultraOriginal, corrected: ultraSource, valid: ultraValid,
                alignment: outcome.alignment, distortion: distortion, applied: appliedUltraWide
            ) {
                ultraSource = warped.image
                ultraValid = warped.valid
                if let entry = warped.entry { appliedUltraWide = entry }
                if let field = outcome.field {
                    if let warp = localWarp(ultra: ultraSource, valid: ultraValid, field: field) {
                        ultraSource = warp.image
                        ultraValid = warp.valid
                        localWarpPixels = warp.pixels
                        localWarpMatches = field.usedMatches
                    } else {
                        outcome.field = nil
                    }
                }
            } else if outcome.accepted {
                outcome.accepted = false
                outcome.seamAfter = outcome.seamBefore
            }
            automatic = outcome
        }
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
        stretched = Self.locallyMatched(
            stretched, to: placedWide, overlap: blendRect, fallback: gains,
            mapShortSide: options.gainMapShortSide, context: context
        )

        // (5)/(6) Feathered edge inside the wide; wider when the registration is not trusted.
        var fraction = usedRegistration ? options.featherFraction : options.lowConfidenceFeatherFraction
        if usedRegistration, let seam = automatic?.seamAfter ?? automatic?.seamBefore {
            // MERGEAUTO1119: what the alignment could not take out (parallax, depth steps) shows at the seam, so
            // the blend widens with the measured seam error: nothing below 0.03, the low-confidence width at 0.08.
            let share = min(max((seam - Self.featherWidenFromSeamError) / Self.featherWidenSpan, 0), 1)
            fraction += (options.lowConfidenceFeatherFraction - fraction) * share
        }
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
        diagnostics.measuredOffsetX = registration.offsetX
        diagnostics.measuredOffsetY = registration.offsetY
        if let automatic {
            diagnostics.automaticAlignment = automatic.alignment
            diagnostics.automaticAlignmentApplied = automatic.accepted
            diagnostics.seamErrorBefore = automatic.seamBefore
            diagnostics.seamError = automatic.seamAfter
            diagnostics.localWarpPixels = localWarpPixels
            diagnostics.localWarpMatches = localWarpMatches
        }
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

    // MARK: Automatic alignment (MERGEAUTO1119)

    struct AutomaticAlignmentOutcome {
        var alignment: LensPairAlignment
        var accepted: Bool
        var seamBefore: Double?
        var seamAfter: Double?
        /// What shift, scale, turn and k1 cannot take out; `nil` when there is none worth applying.
        var field: LensPairResidualField?
    }

    /// A fit must lower the seam error at least this much to be applied.
    static let automaticAlignmentMinimumSeamGain = 0.97
    static let featherWidenFromSeamError = 0.03
    static let featherWidenSpan = 0.05

    /// Matches the two pictures on a grid, fits the homography and k1 that are left after `registration`,
    /// and says whether applying them lowers the error along the seam.
    func automaticAlignment(
        wide: CIImage,
        ultraWide: CIImage,
        ratio: Double,
        registration: Registration,
        limits: LensPairAlignmentLimits,
        longSide: CGFloat
    ) -> AutomaticAlignmentOutcome {
        let ultraSize = ultraWide.extent.size
        let factor = min(1, longSide / max(ultraSize.width, ultraSize.height))
        let ultraWidth = max(8, Int((ultraSize.width * factor).rounded()))
        let ultraHeight = max(8, Int((ultraSize.height * factor).rounded()))
        // Footprint of the wide in the ultra-wide thumbnail, as the registration has it (row 0 at the top).
        let footprintWidth = Double(ultraWidth) * registration.scale / ratio
        let footprintHeight = Double(ultraHeight) * registration.scale / ratio
        let footprint = LensPairFootprint(
            originX: Double(ultraWidth) * (0.5 + registration.offsetX) - footprintWidth / 2,
            originY: Double(ultraHeight) * (0.5 - registration.offsetY) - footprintHeight / 2,
            width: footprintWidth, height: footprintHeight
        )
        let wideWidth = Int(footprintWidth.rounded()), wideHeight = Int(footprintHeight.rounded())
        guard wideWidth >= 96, wideHeight >= 96,
              let wideRaster = raster(wide, width: wideWidth, height: wideHeight),
              let ultraRaster = raster(ultraWide, width: ultraWidth, height: ultraHeight) else {
            return AutomaticAlignmentOutcome(alignment: .none("too_small"), accepted: false)
        }
        let wideGray = LensPairGrayImage(width: wideWidth, height: wideHeight, pixels: wideRaster.luminance)
        let ultraGray = LensPairGrayImage(width: ultraWidth, height: ultraHeight, pixels: ultraRaster.luminance)
        let scale = Double(max(ultraWidth, ultraHeight)) / 1024
        let matches = LensPairMatcher.matches(
            wide: wideGray, ultraWide: ultraGray, footprint: footprint,
            options: LensPairMatcher.Options(
                grid: 5, patch: max(16, Int((32 * scale).rounded())), search: max(4, Int((12 * scale).rounded())),
                seamRings: 2
            )
        )
        let fit = LensPairAlignmentFitter.fit(matches: matches, limits: limits)
        let before = LensPairAlignmentFitter.seamError(
            wide: wideGray, ultraWide: ultraGray, footprint: footprint, alignment: nil
        )
        guard fit.model != .none else {
            return AutomaticAlignmentOutcome(alignment: fit, accepted: false, seamBefore: before, seamAfter: before)
        }
        let after = LensPairAlignmentFitter.seamError(
            wide: wideGray, ultraWide: ultraGray, footprint: footprint, alignment: fit
        )
        guard let before, let after, after <= before * Self.automaticAlignmentMinimumSeamGain else {
            return AutomaticAlignmentOutcome(
                alignment: LensPairAlignment(
                    model: fit.model, homography: fit.homography, k1Delta: fit.k1Delta,
                    rmsResidualBefore: fit.rmsResidualBefore, rmsResidual: fit.rmsResidual,
                    usedMatches: fit.usedMatches, rejectedMatches: fit.rejectedMatches,
                    reason: [fit.reason, "seam_not_better"].compactMap { $0 }.joined(separator: ";")
                ),
                accepted: false, seamBefore: before, seamAfter: before
            )
        }
        var outcome = AutomaticAlignmentOutcome(alignment: fit, accepted: true, seamBefore: before, seamAfter: after)
        // The rest is parallax: a smooth local move, kept only if it lowers the seam error again.
        if let field = LensPairResidualField.fit(matches: matches, alignment: fit),
           let withField = LensPairAlignmentFitter.seamError(
               wide: wideGray, ultraWide: ultraGray, footprint: footprint, alignment: fit, field: field
           ), withField <= after * Self.automaticAlignmentMinimumSeamGain {
            outcome.field = field
            outcome.seamAfter = withField
        }
        return outcome
    }

    /// MERGEAUTO1119 (local warp): the ultra-wide sampled at `p + field(p)`. The field is a float picture
    /// the size of the grid, stretched over the ultra-wide with linear sampling (red/green = x/y moves in
    /// working-space pixels, y up) and read by `CameraMetalImageKernels.displacementWarp`.
    private func localWarp(
        ultra: CIImage, valid: CGRect?, field: LensPairResidualField
    ) -> (image: CIImage, valid: CGRect?, pixels: Double)? {
        let extent = ultra.extent
        let longSide = Double(max(extent.width, extent.height))
        let pixels = field.maximumDisplacement * longSide
        guard pixels.isFinite, pixels > 0.25 else { return nil }
        let width = field.columns, height = field.rows
        let rowBytes = width * 4 * MemoryLayout<Float>.size
        var data = Data(count: rowBytes * height)
        data.withUnsafeMutableBytes { raw in
            let buffer = raw.bindMemory(to: Float.self)
            for index in 0..<(width * height) {
                buffer[index * 4] = Float(field.values[index * 2] * longSide)
                buffer[index * 4 + 1] = Float(-field.values[index * 2 + 1] * longSide)   // working space is y up
                buffer[index * 4 + 2] = 0
                buffer[index * 4 + 3] = 1
            }
        }
        // Grid point (column, row) sits at the long-side position (minX + ..., minY + ...), y down.
        func workingX(_ value: Double) -> Double { Double(extent.minX) + Double(extent.width) / 2 + value * longSide }
        func workingY(_ value: Double) -> Double { Double(extent.minY) + Double(extent.height) / 2 - value * longSide }
        let stepX = (workingX(field.maxX) - workingX(field.minX)) / Double(width - 1)
        let stepY = (workingY(field.minY) - workingY(field.maxY)) / Double(height - 1)
        let bottom = workingY(field.maxY)
        let map = CIImage(
            bitmapData: data, bytesPerRow: rowBytes, size: CGSize(width: width, height: height),
            format: .RGBAf, colorSpace: nil
        )
        .samplingLinear()
        .transformed(by: CGAffineTransform(scaleX: CGFloat(stepX), y: CGFloat(stepY)))
        .transformed(by: CGAffineTransform(
            translationX: CGFloat(workingX(field.minX) - 0.5 * stepX), y: CGFloat(bottom - 0.5 * stepY)
        ))
        .clampedToExtent()
        .cropped(to: extent)
        guard let warped = CameraMetalImageKernels.displacementWarp(
            ultra, displacement: map, maximumDisplacement: CGFloat(pixels) + 1
        ) else { return nil }
        // Its edge pixels now come from up to `pixels` away: the real picture ends that much sooner.
        let inset = pixels.rounded(.up) + 1
        let base = valid ?? extent
        let inner = base.insetBy(dx: CGFloat(inset), dy: CGFloat(inset))
        return (warped, inner.width >= 16 && inner.height >= 16 ? inner : valid, pixels)
    }

    /// The ultra-wide with `alignment` taken out: its k1 change is added to the distortion already applied
    /// (one radial pass from the picture as captured), then the picture is moved by the inverse homography.
    /// `nil` when the change cannot be applied; the merge then goes on as it was.
    private func aligned(
        ultraOriginal: CIImage,
        corrected: CIImage,
        valid: CGRect?,
        alignment: LensPairAlignment,
        distortion: WideExtendedDistortionInput?,
        applied: ResolvedLensDistortion?
    ) -> (image: CIImage, valid: CGRect, entry: ResolvedLensDistortion?)? {
        var image = corrected
        var validRect = valid ?? corrected.extent
        var entry: ResolvedLensDistortion?
        if abs(alignment.k1Delta) > LensDistortionGeometry.negligibleCoefficient {
            let leveling = distortion?.ultraWideLeveling
            let photoWidth = leveling?.sourceWidth ?? Int(ultraOriginal.extent.width)
            let photoHeight = leveling?.sourceHeight ?? Int(ultraOriginal.extent.height)
            let referenceWidth = applied?.referenceWidth ?? max(photoWidth, photoHeight)
            let referenceHeight = applied?.referenceHeight ?? min(photoWidth, photoHeight)
            guard referenceWidth > 1, referenceHeight > 1 else { return nil }
            let kernel = applied?.kernelCoefficients ?? (0, 0, 0)
            let coefficients = [kernel.0 + alignment.k1Delta, kernel.1, kernel.2]
            let diagonal = (Double(referenceWidth) * Double(referenceWidth)
                + Double(referenceHeight) * Double(referenceHeight)).squareRoot()
            guard LensDistortionGeometry.isMonotonic(
                coefficients: coefficients,
                maximumRadius: diagonal / Double(max(referenceWidth, referenceHeight))
            ) else { return nil }
            let combined = ResolvedLensDistortion(
                role: .backUltraWide,
                source: applied?.source ?? .measured,
                version: applied?.version ?? LensDistortionTable.currentVersion,
                coefficients: coefficients,
                centerX: applied?.centerX ?? 0.5,
                centerY: applied?.centerY ?? 0.5,
                referenceWidth: referenceWidth,
                referenceHeight: referenceHeight,
                fitResidualPixels: applied?.fitResidualPixels
            )
            guard let result = undistorted(
                ultraOriginal, combined, orientation: distortion?.ultraWideOrientation ?? 1, leveling: leveling
            ) else { return nil }
            image = result.image
            validRect = result.valid
            entry = combined
        }
        guard alignment.homography != LensPairAlignment.identityHomography else {
            return (image, validRect, entry)
        }
        // U'(q) = V(H q): every point x of V goes to H⁻¹ x. Long-side units about the centre, y down.
        guard let inverse = LensPairAlignmentFitter.inverse(alignment.homography) else { return nil }
        let extent = image.extent
        let longSide = Double(max(extent.width, extent.height))
        func moved(_ point: CGPoint) -> CGPoint {
            let x = (Double(point.x - extent.minX) - Double(extent.width) / 2) / longSide
            let y = (Double(extent.height) / 2 - Double(point.y - extent.minY)) / longSide
            let target = LensPairAlignmentFitter.predicted(x, y, homography: inverse, k1: 0)
            let movedX: Double = target.x * longSide + Double(extent.width) / 2
            let movedY: Double = Double(extent.height) / 2 - target.y * longSide
            return CGPoint(x: extent.minX + CGFloat(movedX), y: extent.minY + CGFloat(movedY))
        }
        let corners = [
            CGPoint(x: extent.minX, y: extent.maxY), CGPoint(x: extent.maxX, y: extent.maxY),
            CGPoint(x: extent.maxX, y: extent.minY), CGPoint(x: extent.minX, y: extent.minY)
        ].map(moved)
        guard corners.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        let warped = image.applyingFilter("CIPerspectiveTransform", parameters: [
            "inputTopLeft": CIVector(cgPoint: corners[0]),
            "inputTopRight": CIVector(cgPoint: corners[1]),
            "inputBottomRight": CIVector(cgPoint: corners[2]),
            "inputBottomLeft": CIVector(cgPoint: corners[3])
        ])
        // What still holds real pixels: the moved corners of the valid part, taken inwards.
        let validCorners = [
            CGPoint(x: validRect.minX, y: validRect.maxY), CGPoint(x: validRect.maxX, y: validRect.maxY),
            CGPoint(x: validRect.maxX, y: validRect.minY), CGPoint(x: validRect.minX, y: validRect.minY)
        ].map(moved)
        let minX = max(validCorners[0].x, validCorners[3].x).rounded(.up) + 1
        let maxX = min(validCorners[1].x, validCorners[2].x).rounded(.down) - 1
        let minY = max(validCorners[2].y, validCorners[3].y).rounded(.up) + 1
        let maxY = min(validCorners[0].y, validCorners[1].y).rounded(.down) - 1
        let inner = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).intersection(extent)
        guard !inner.isNull, inner.width >= 16, inner.height >= 16 else { return nil }
        return (warped.cropped(to: extent), inner, entry)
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
        orientation: Int,
        leveling: MultiPhotoHorizonLeveling? = nil
    ) -> (image: CIImage, valid: CGRect)? {
        let extent = image.extent
        guard let corrected = LensDistortionImageCorrection.undistorted(
            image, distortion, exifOrientation: orientation, leveling: leveling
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
    /// AUDIT1113 (B3): with `mapShortSide > 0` and a `context`, the two maps are worked out on a grid whose
    /// overlap is `mapShortSide` pixels on its short side, rendered once into small float bitmaps and stretched
    /// back over the canvas. Built at full resolution the maps took ~9.4 GB on a Mac for one 45 MP iPhone 11 Pro
    /// merge (four large blurs over the whole canvas, no intermediates kept). The maps are blurred by a sixth of
    /// the overlap's short side, so a grid ~16 times coarser holds them: against the full-resolution maps the
    /// merged picture differs by 0.05 level on average (at most 2) on a textured 1024x768 test and by 0.17
    /// (at most 5) on a 12 MP pair, where Core Image's own ~500 px blur is itself no longer exact (a step blurred
    /// by 500 px is up to 12% off; by 250 px or less, 0.2%).
    /// `mapShortSide == 0` (or no context) builds them at full resolution as before.
    static func locallyMatched(
        _ ultraWide: CIImage,
        to wide: CIImage,
        overlap: CGRect,
        fallback: (red: Double, green: Double, blue: Double),
        mapShortSide: Int = 0,
        context: CIContext? = nil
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
        var maps: (darken: CIImage, lift: CIImage)?
        if mapShortSide > 0, CGFloat(mapShortSide) * 2 <= short, let context {
            maps = reducedGainMaps(
                ultraWide, to: wide, overlap: overlap, sigma: sigma, mapShortSide: mapShortSide, context: context
            )
        }
        let (darken, lift) = maps ?? gainMaps(
            ultraWide: ultraWide, wide: wide, overlap: overlap, extent: ultraWide.extent, sigma: sigma
        )
        let darkened = ultraWide.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: darken])
        return lift.applyingFilter("CIDivideBlendMode", parameters: [kCIInputBackgroundImageKey: darkened])
            .cropped(to: ultraWide.extent)
    }

    /// The `darken` and `lift` maps over `extent`, from pictures that hold real pixels over `overlap`.
    /// `sourcesHeldAtEdge`: the pictures already continue past `overlap` with its edge pixels (the coarse grid
    /// holds them at full resolution, so the edge it holds is the real edge row, not a grid average of it).
    private static func gainMaps(
        ultraWide: CIImage,
        wide: CIImage,
        overlap: CGRect,
        extent: CGRect,
        sigma: Double,
        sourcesHeldAtEdge: Bool = false
    ) -> (darken: CIImage, lift: CIImage) {
        func smooth(_ image: CIImage) -> CIImage {
            (sourcesHeldAtEdge ? image : image.cropped(to: overlap).clampedToExtent())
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
                .cropped(to: extent)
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
        return (darken, lift)
    }

    /// AUDIT1113: `gainMaps` on a coarse grid. The overlap lands exactly on whole grid pixels; each picture is
    /// held at the overlap's edge at full resolution (as `smooth` does) before it is reduced with Lanczos, the
    /// blurs are scaled with the grid, and the result is rendered once in the context's working space and
    /// stretched back with linear sampling. `nil` when the grid would not be smaller or the render fails.
    private static func reducedGainMaps(
        _ ultraWide: CIImage,
        to wide: CIImage,
        overlap: CGRect,
        sigma: Double,
        mapShortSide: Int,
        context: CIContext
    ) -> (darken: CIImage, lift: CIImage)? {
        let factor = CGFloat(mapShortSide) / min(overlap.width, overlap.height)
        let gridWidth = max(8, (overlap.width * factor).rounded()), gridHeight = max(8, (overlap.height * factor).rounded())
        let scaleX = gridWidth / overlap.width, scaleY = gridHeight / overlap.height
        guard scaleX < 1, scaleY < 1 else { return nil }
        let gridOverlap = CGRect(x: 0, y: 0, width: gridWidth, height: gridHeight)
        // Each picture is held at the overlap's edge at full resolution, as the full-resolution maps do, so
        // past the edge it repeats the real edge row. Repeating a grid pixel instead (a grid average of the
        // rows near the edge) moved the held value: on a textured 1024x768 test up to 10 levels outside the
        // wide. Six grid pixels out (twice the Lanczos reach of 3) the grid holds nothing but that edge row, so
        // it is cut there and held: past it nothing changes, and the full-resolution work stays within six grid
        // pixels of the overlap instead of covering the whole canvas. (A pre-blur against aliasing changed the
        // result by under 0.01 level on average and cost ~0.4-1.5 GB more on a Mac, so there is none.)
        let heldGrid = gridOverlap.insetBy(dx: -6, dy: -6)
        func reduced(_ image: CIImage) -> CIImage {
            image.cropped(to: overlap).clampedToExtent()
                .transformed(by: CGAffineTransform(translationX: -overlap.minX, y: -overlap.minY))
                .applyingFilter("CILanczosScaleTransform", parameters: [
                    kCIInputScaleKey: scaleY,
                    kCIInputAspectRatioKey: scaleX / scaleY
                ])
                .cropped(to: heldGrid)
                .clampedToExtent()
        }
        // The canvas on the grid, rounded outwards with a margin for the linear stretch back.
        let gridExtent = ultraWide.extent
            .offsetBy(dx: -overlap.minX, dy: -overlap.minY)
            .applying(CGAffineTransform(scaleX: scaleX, y: scaleY))
            .integral
            .insetBy(dx: -2, dy: -2)
        let maps = gainMaps(
            ultraWide: reduced(ultraWide), wide: reduced(wide), overlap: gridOverlap, extent: gridExtent,
            sigma: sigma * Double(scaleX + scaleY) / 2, sourcesHeldAtEdge: true
        )
        let width = Int(gridExtent.width), height = Int(gridExtent.height)
        let rowBytes = width * 4 * MemoryLayout<Float>.size
        func materialized(_ map: CIImage) -> CIImage? {
            var pixels = Data(count: rowBytes * height)
            let rendered: Bool = pixels.withUnsafeMutableBytes { buffer in
                guard let base = buffer.baseAddress else { return false }
                // No colour space: the values stay in the working space the maps are applied in.
                context.render(
                    map, toBitmap: base, rowBytes: rowBytes, bounds: gridExtent, format: .RGBAf, colorSpace: nil
                )
                return true
            }
            guard rendered else { return nil }
            return CIImage(
                bitmapData: pixels, bytesPerRow: rowBytes,
                size: CGSize(width: width, height: height), format: .RGBAf, colorSpace: nil
            )
            .transformed(by: CGAffineTransform(translationX: gridExtent.minX, y: gridExtent.minY))
            .clampedToExtent()
            .samplingLinear()
            .transformed(by: CGAffineTransform(scaleX: 1 / scaleX, y: 1 / scaleY))
            .transformed(by: CGAffineTransform(translationX: overlap.minX, y: overlap.minY))
            .cropped(to: ultraWide.extent)
        }
        guard let darken = materialized(maps.darken), let lift = materialized(maps.lift) else { return nil }
        return (darken, lift)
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
