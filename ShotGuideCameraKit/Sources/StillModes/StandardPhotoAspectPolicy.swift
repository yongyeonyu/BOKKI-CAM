/// The ratios this app can actually save, so a raster outside them is not a
/// resolution the user can meaningfully pick.
///
/// The photo resolution list is built straight from the device's
/// `supportedMaxPhotoDimensions`, which is whatever rasters the sensor advertises.
/// That set can carry a crop the app has no name for — a 33:67-shaped raster, or a
/// 3:2 one the app would silently crop back to 4:3. Those rows only mislead: the
/// saved photo never comes out in that shape. Everything with a standard ratio is
/// kept, so the list still shows every resolution the sensor really offers.
public enum StandardPhotoAspectPolicy {
    /// 4:3, 16:9, 1:1 and their portrait orientations. These are exactly the
    /// values of `CameraAspectRatio`, in both directions.
    public static let standardRatios: [Double] = [
        4.0 / 3.0,  // 4:3
        3.0 / 4.0,  // 3:4
        16.0 / 9.0, // 16:9
        9.0 / 16.0, // 9:16
        1.0         // 1:1
    ]

    /// Relative tolerance. Sensor rasters are exact multiples of these ratios
    /// (4032x3024, 5712x4284, 8064x6048), so this only absorbs rounding in a
    /// vendor raster; it stays far below the gap to 3:2 (1.50) or 5:4 (1.25).
    public static let tolerance: Double = 0.02

    public static func isStandard(width: Int, height: Int) -> Bool {
        guard width > 0, height > 0 else { return false }
        let ratio = Double(width) / Double(height)
        return standardRatios.contains { abs(ratio - $0) <= tolerance }
    }

    /// Keeps the caller's order. When the filter would empty the list the input
    /// is returned unchanged — a camera that only advertises an exotic raster
    /// still needs one selectable resolution.
    public static func filtering<T>(
        _ items: [T],
        raster: (T) -> (width: Int, height: Int)
    ) -> [T] {
        let kept = items.filter {
            let size = raster($0)
            return isStandard(width: size.width, height: size.height)
        }
        return kept.isEmpty ? items : kept
    }
}
