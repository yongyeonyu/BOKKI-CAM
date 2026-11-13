import Foundation

// WIDEBIG1112: Multi Photo "Merge" choice. The wide shot stays at its native
// pixel density in the middle and the ultra-wide shot is stretched around it.

public enum MultiPhotoMergeMode: String, Codable, CaseIterable, Hashable, Sendable {
    case off
    case wideExtended
}

/// Canvas the wide + ultra-wide merge renders into.
public struct WideExtendedCanvas: Codable, Equatable, Sendable {
    /// Full output size (ultra-wide field of view at the wide's density).
    public let dimensions: MultiPhotoDimensions
    /// Size the wide shot occupies in the middle of the canvas.
    public let wideDimensions: MultiPhotoDimensions
    /// 1 when the wide keeps its native density, below 1 when the pixel cap applied.
    public let appliedScale: Double
    public let zoomRatio: Double

    public init(
        dimensions: MultiPhotoDimensions,
        wideDimensions: MultiPhotoDimensions,
        appliedScale: Double,
        zoomRatio: Double
    ) {
        self.dimensions = dimensions
        self.wideDimensions = wideDimensions
        self.appliedScale = appliedScale
        self.zoomRatio = zoomRatio
    }
}

public enum WideExtendedCompositionPolicy {
    public static let requiredRoles: [MultiCameraRole] = [.backWide, .backUltraWide]
    /// Only memory limits the output; 64 MP is the agreed ceiling.
    public static let maximumOutputPixels: Int64 = 64_000_000
    /// Two rear lenses do not need the 50 ms three-lens rule; the measured skew is recorded. iPhone 11 Pro takes its
    /// lenses in turn and measured 895 ms between the two (11/12); the user chose to allow that phone, knowing a
    /// moving subject can break at the seam, so the limit is 1.5 s.
    public static let maximumCaptureSkewNanoseconds: Int64 = 1_500_000_000
    public static let baselineZoomRatio = 2.0
    public static let zoomRatioRange: ClosedRange<Double> = 1.2...4

    /// ZOOMMEAS1113: wide / ultra-wide size ratio measured from Multi Photo pairs, by device model.
    /// iPhone 11 Pro (11/13, `Scripts/tune_lens_pair.swift`, five pairs over two scenes): 1.92…1.94, while
    /// the formats' fields of view give 2.065. The ultra-wide photo is delivered with iOS's own distortion
    /// correction, which changes its field of view. The 7% gap was beyond what registration may correct
    /// (4%), so the ultra-wide stayed about 3% too large and straight edges broke at the seam.
    public static let measuredZoomRatios: [String: Double] = ["iPhone12,3": 1.93]

    /// "iPhone12,3" on a phone; the host's own model elsewhere, which matches no entry.
    public static let currentDeviceModel: String = {
        var size = 0
        sysctlbyname("hw.machine", nil, &size, nil, 0)
        guard size > 0 else { return "" }
        var buffer = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.machine", &buffer, &size, nil, 0)
        return String(cString: buffer)
    }()

    /// wideZoom / ultraWideZoom. Falls back to the baseline 2.0 when a lens is
    /// missing from the profile, so the merge works without measured calibration.
    public static func zoomRatio(
        calibration: MultiPhotoCalibrationProfile?,
        deviceModel: String = currentDeviceModel
    ) -> Double {
        let ratio = unadjustedZoomRatio(calibration: calibration, deviceModel: deviceModel)
        // MERGEADJ1113: the user's size correction, kept inside the range the merge accepts.
        guard let scale = calibration?.mergeAdjustment?.scale, scale != 1 else { return ratio }
        return min(max(ratio * scale, zoomRatioRange.lowerBound), zoomRatioRange.upperBound)
    }

    private static func unadjustedZoomRatio(
        calibration: MultiPhotoCalibrationProfile?,
        deviceModel: String
    ) -> Double {
        // ZOOMMEAS1113: a ratio measured from this model's own photos beats the one worked out from the
        // formats' fields of view.
        if let measured = measuredZoomRatios[deviceModel], zoomRatioRange.contains(measured) { return measured }
        guard let wide = calibration?.calibration(for: .backWide)?.zoomFactor,
              let ultraWide = calibration?.calibration(for: .backUltraWide)?.zoomFactor,
              wide.isFinite, ultraWide.isFinite, wide > 0, ultraWide > 0 else {
            return baselineZoomRatio
        }
        let ratio = wide / ultraWide
        guard ratio.isFinite, zoomRatioRange.contains(ratio) else { return baselineZoomRatio }
        return ratio
    }

    public static func canvas(
        wide: MultiPhotoDimensions,
        zoomRatio: Double,
        maximumPixels: Int64 = maximumOutputPixels
    ) -> WideExtendedCanvas? {
        guard wide.width > 1, wide.height > 1, maximumPixels > 0 else { return nil }
        let ratio = zoomRatio.isFinite && zoomRatioRange.contains(zoomRatio) ? zoomRatio : baselineZoomRatio
        var scale = 1.0
        var result = canvas(wide: wide, ratio: ratio, scale: scale)
        if result.dimensions.pixelCount > maximumPixels {
            scale = (Double(maximumPixels) / Double(result.dimensions.pixelCount)).squareRoot()
            result = canvas(wide: wide, ratio: ratio, scale: scale)
            // Rounding can land a few pixels over the cap; step down until it holds.
            while result.dimensions.pixelCount > maximumPixels, scale > 0.01 {
                scale *= 0.999
                result = canvas(wide: wide, ratio: ratio, scale: scale)
            }
        }
        guard result.wideDimensions.width > 1, result.wideDimensions.height > 1 else { return nil }
        return result
    }

    private static func canvas(wide: MultiPhotoDimensions, ratio: Double, scale: Double) -> WideExtendedCanvas {
        let wideWidth = scale >= 1 ? wide.width : max(2, Int((Double(wide.width) * scale).rounded(.down)))
        let wideHeight = scale >= 1 ? wide.height : max(2, Int((Double(wide.height) * scale).rounded(.down)))
        // The margin on each side is a whole number of pixels, so the wide's pixels are not resampled.
        func extended(_ value: Int) -> Int {
            let full = Int((Double(value) * ratio).rounded())
            return (full - value) % 2 == 0 ? full : full - 1
        }
        return WideExtendedCanvas(
            dimensions: MultiPhotoDimensions(width: extended(wideWidth), height: extended(wideHeight)),
            wideDimensions: MultiPhotoDimensions(width: wideWidth, height: wideHeight),
            appliedScale: min(1, Double(wideWidth) / Double(wide.width)),
            zoomRatio: ratio
        )
    }

    /// Distance between the wide and ultra-wide shutters.
    /// MERGESYNC1113: read from the photos' own capture times. It used the time each photo finished
    /// processing, which only happened to be close (iPhone 11 Pro, 11/13: shutters 763 ms apart, 662 ms
    /// reported) and would hide a real improvement or a real delay.
    public static func captureSkewNanoseconds(in take: MultiPhotoTake) -> Int64? {
        guard let wide = take.assets.first(where: { $0.role == .backWide }),
              let ultraWide = take.assets.first(where: { $0.role == .backUltraWide }) else { return nil }
        return abs(wide.captureTimestamp.offset(to: ultraWide.captureTimestamp))
    }

    /// `nil` when the take can be merged.
    public static func blockReason(for take: MultiPhotoTake) -> String? {
        for role in requiredRoles where take.assets.filter({ $0.role == role }).count != 1 {
            return "wide_extended_role_missing_or_duplicated=\(role.rawValue)"
        }
        guard let skew = captureSkewNanoseconds(in: take) else { return "wide_extended_role_missing" }
        guard skew <= maximumCaptureSkewNanoseconds else {
            return "wide_extended_capture_skew_ms=\(skew / 1_000_000)"
        }
        return nil
    }

    /// The request for one shot, or `nil` when the merge is off or a lens is not selected.
    public static func request(
        mode: MultiPhotoMergeMode,
        selectedRoles: [MultiCameraRole],
        wideDimensions: MultiPhotoDimensions,
        calibration: MultiPhotoCalibrationProfile?
    ) -> MultiPhotoCompositionRequest? {
        guard mode == .wideExtended,
              requiredRoles.allSatisfy(selectedRoles.contains) else { return nil }
        let ratio = zoomRatio(calibration: calibration)
        guard let canvas = canvas(wide: wideDimensions, zoomRatio: ratio) else { return nil }
        return MultiPhotoCompositionRequest(
            targetFOV: .wideExtended,
            outputDimensions: canvas.dimensions,
            calibration: calibration ?? .baseline
        )
    }
}
