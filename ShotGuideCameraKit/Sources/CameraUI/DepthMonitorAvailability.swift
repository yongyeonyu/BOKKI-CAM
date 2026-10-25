import Foundation

/// Whether the live depth monitor can actually run for the current settings.
///
/// DPTMON1018A: the monitor is fed by the device the session runs on.
/// LIDAR1025: depth is a *per-device* fact, not a per-side one. The rear side substitutes its
/// LiDAR depth camera (`depthMonitorDeviceSubstitute`), so any rear lens can run the monitor.
/// The front has no such substitute, so only the selected lens counts: front TrueDepth delivers
/// depth frames, a front ultra wide does not. Saying "rear only" hid a working TrueDepth
/// monitor; saying "front is always fine" promised frames that could never arrive.
///
/// Keeping the predicate in one place matters because three call sites have to agree: the
/// overlay that draws the preview, the toggle's status, and the toggle's own on/off readback.
public enum DepthMonitorAvailability {
    /// The device the session is about to run on can deliver depth frames.
    public static func isSupported(hasDepthDevice: Bool) -> Bool {
        hasDepthDevice
    }

    /// The monitor is on *and* the current device can deliver frames.
    public static func isActive(enabled: Bool, hasDepthDevice: Bool) -> Bool {
        enabled && isSupported(hasDepthDevice: hasDepthDevice)
    }

    /// Reason shown on the control when the monitor cannot run here.
    public static func reason(isRearCamera: Bool) -> String {
        isRearCamera
            ? "Rear depth needs a LiDAR sensor"
            : "This front lens has no depth sensor"
    }
}
