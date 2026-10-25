import Foundation

/// Whether the live depth monitor can actually run for the current settings.
///
/// DPTMON1018A: the monitor is fed by the device the session runs on.
/// LIDAR1025: depth is a *per-device* fact, not a per-side one. The rear side substitutes its
/// LiDAR depth camera (`depthMonitorDeviceSubstitute`), so the wide/virtual rear lens runs the
/// monitor. The front has no such substitute, so only the selected lens counts: front TrueDepth
/// delivers depth frames, a front ultra wide does not. Saying "rear only" hid a working TrueDepth
/// monitor; saying "front is always fine" promised frames that could never arrive.
///
/// LIDAR1025A: the rear is not "any lens" either — the substitute refuses an explicit ultra
/// wide/tele lens and any zoom at or past 1.95x, and the panel then froze on its last sample.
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
    ///
    /// A rear device that has the LiDAR sensor but is stuck on a lens the substitute refuses is
    /// not a missing-sensor case, so it must not borrow that sentence.
    public static func reason(isRearCamera: Bool, hasRearLiDAR: Bool = true) -> String {
        guard isRearCamera else { return "This front lens has no depth sensor" }
        return hasRearLiDAR
            ? "This lens can't reach the LiDAR sensor"
            : "Rear depth needs a LiDAR sensor"
    }
}
