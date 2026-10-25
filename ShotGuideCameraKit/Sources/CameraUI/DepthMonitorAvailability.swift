import Foundation

/// Whether the live depth monitor can actually run for the current settings.
///
/// LIDAR1025: the monitor is fed only by the rear LiDAR depth camera. The stored
/// preference survives a switch to the front camera, but the monitor itself must
/// not: the front path never delivers a depth frame, so leaving the overlay up
/// showed a stale preview on top of a live front image.
///
/// Keeping the predicate in one place matters because three call sites have to
/// agree: the overlay that draws the preview, the toggle's status, and the
/// toggle's own on/off readback.
public enum DepthMonitorAvailability {
    /// The hardware and camera side can run the monitor at all.
    public static func isSupported(isRearCamera: Bool, hasRearLiDARDepth: Bool) -> Bool {
        isRearCamera && hasRearLiDARDepth
    }

    /// The monitor is on *and* the current camera side can run it.
    public static func isActive(enabled: Bool, isRearCamera: Bool, hasRearLiDARDepth: Bool) -> Bool {
        enabled && isSupported(isRearCamera: isRearCamera, hasRearLiDARDepth: hasRearLiDARDepth)
    }

    /// Reason shown on the control when the monitor cannot run here.
    public static func reason(isRearCamera: Bool) -> String {
        isRearCamera
            ? "Rear depth needs a LiDAR sensor"
            : "Depth monitor is available on the rear camera only"
    }
}
