import Foundation

/// RTPIPH1006: display capture is only a fallback when it preserves the chosen
/// movie contract. Enlarging preview pixels is never a native-raster substitute.
public enum ScreenPiPQualityPolicy {
    public enum Failure: String, Error, Equatable, Sendable {
        case invalidGeometry = "screen_capture_invalid_geometry"
        case regionOutsideCapture = "screen_capture_region_outside_content"
        case rasterBelowSelection = "screen_capture_raster_below_selected_output"
        case aspectMismatch = "screen_capture_aspect_mismatch"
        case cadenceMismatch = "screen_capture_cadence_mismatch"
        case incompleteCoverage = "screen_capture_incomplete_take"
        case hdrUnsupported = "screen_capture_hdr_contract_unverified"
    }

    public static func pixelCrop(region: CGRect, contentRect: CGRect,
                                 capturedSize: CGSize, outputSize: CGSize) throws -> CGRect {
        let values = [region.minX, region.minY, region.width, region.height,
                      contentRect.minX, contentRect.minY, contentRect.width, contentRect.height,
                      capturedSize.width, capturedSize.height, outputSize.width, outputSize.height]
        guard values.allSatisfy(\.isFinite), region.width > 0, region.height > 0,
              contentRect.width > 0, contentRect.height > 0, capturedSize.width >= 2,
              capturedSize.height >= 2, outputSize.width >= 2, outputSize.height >= 2 else {
            throw Failure.invalidGeometry
        }
        guard contentRect.contains(region) else { throw Failure.regionOutsideCapture }
        let sx = capturedSize.width / contentRect.width, sy = capturedSize.height / contentRect.height
        // Round inward: do not include a neighbouring toolbar/safe-area pixel.
        let left = ceil((region.minX - contentRect.minX) * sx)
        let top = ceil((region.minY - contentRect.minY) * sy)
        let right = floor((region.maxX - contentRect.minX) * sx)
        let bottom = floor((region.maxY - contentRect.minY) * sy)
        let crop = CGRect(x: left, y: top, width: right - left, height: bottom - top)
        guard crop.width >= outputSize.width, crop.height >= outputSize.height else {
            throw Failure.rasterBelowSelection
        }
        guard abs(crop.width / crop.height - outputSize.width / outputSize.height)
                * outputSize.height <= 2 else { throw Failure.aspectMismatch }
        return crop
    }

    public static func validateCadence(frameCount: Int, firstPTS: Double, lastPTS: Double,
                                       selectedFPS: Double, maximumGap: Double,
                                       nativeStartPTS: Double, nativeEndPTS: Double) throws {
        guard frameCount > 1, firstPTS.isFinite, lastPTS.isFinite, lastPTS > firstPTS,
              selectedFPS.isFinite, selectedFPS > 0, maximumGap.isFinite, maximumGap >= 0,
              nativeStartPTS.isFinite, nativeEndPTS.isFinite else { throw Failure.cadenceMismatch }
        let actualFPS = Double(frameCount - 1) / (lastPTS - firstPTS)
        guard abs(actualFPS - selectedFPS) <= max(0.25, selectedFPS * 0.02),
              maximumGap <= 1.5 / selectedFPS else { throw Failure.cadenceMismatch }
        let tolerance = 1.5 / selectedFPS
        guard firstPTS - nativeStartPTS <= tolerance, nativeEndPTS - lastPTS <= tolerance,
              firstPTS >= nativeStartPTS - tolerance, lastPTS <= nativeEndPTS + tolerance else {
            throw Failure.incompleteCoverage
        }
    }
}
