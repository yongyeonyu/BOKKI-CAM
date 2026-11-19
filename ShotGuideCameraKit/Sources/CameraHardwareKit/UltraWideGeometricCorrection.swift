@preconcurrency import AVFoundation
import Foundation

/// UWGDC1119: the "geometric distortion correction" switch for the 0.5x ultra-wide sensor.
///
/// One process-wide value, set from the app's settings. `apply(to:)` configures any device that
/// contains the ultra-wide sensor (the lens itself or a virtual device built on it); wide and
/// telephoto devices are never touched.
public enum UltraWideGeometricCorrection {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var correctionEnabled = true

    /// The wanted state. `true` (the system default) keeps the correction on.
    public static var isCorrectionEnabled: Bool {
        lock.withLock { correctionEnabled }
    }

    /// Stores the wanted state without touching any device (used when settings load at launch).
    public static func store(_ enabled: Bool) {
        lock.withLock { correctionEnabled = enabled }
    }

    // PAIDQA1120: the device calls exist only on iOS; the stored value stays available so the
    // package still builds and tests on the Mac host.
    #if os(iOS)
    /// Stores the wanted state and applies it to the ultra-wide devices that already exist.
    public static func setCorrectionEnabled(_ enabled: Bool) {
        store(enabled)
        let types: [AVCaptureDevice.DeviceType] = [
            .builtInUltraWideCamera, .builtInDualWideCamera, .builtInTripleCamera
        ]
        let devices = AVCaptureDevice.DiscoverySession(
            deviceTypes: types, mediaType: .video, position: .unspecified
        ).devices
        for device in devices { apply(to: device) }
    }

    public static func containsUltraWide(_ device: AVCaptureDevice) -> Bool {
        switch device.deviceType {
        case .builtInUltraWideCamera, .builtInDualWideCamera, .builtInTripleCamera: true
        default: false
        }
    }

    /// Sets the device to the wanted state when it has the ultra-wide sensor and supports the switch.
    /// Call it outside `lockForConfiguration`. Returns whether the device now matches the wanted state.
    @discardableResult
    public static func apply(to device: AVCaptureDevice) -> Bool {
        guard containsUltraWide(device), device.isGeometricDistortionCorrectionSupported else { return false }
        let wanted = isCorrectionEnabled
        if device.isGeometricDistortionCorrectionEnabled == wanted { return true }
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            device.isGeometricDistortionCorrectionEnabled = wanted
            return true
        } catch {
            return false
        }
    }

    /// Same as `apply(to:)` for a caller that already holds `lockForConfiguration` on `device`.
    public static func applyWhileLocked(_ device: AVCaptureDevice) {
        guard containsUltraWide(device), device.isGeometricDistortionCorrectionSupported else { return }
        let wanted = isCorrectionEnabled
        if device.isGeometricDistortionCorrectionEnabled != wanted {
            device.isGeometricDistortionCorrectionEnabled = wanted
        }
    }

    /// Fields for diagnostics events: what the device supports and what it is set to.
    public static func diagnosticFields(for device: AVCaptureDevice) -> [String: String] {
        let format = device.activeFormat
        return [
            "correction_supported": String(device.isGeometricDistortionCorrectionSupported),
            "correction_enabled": String(device.isGeometricDistortionCorrectionEnabled),
            "correction_wanted": String(isCorrectionEnabled),
            "fov": String(format: "%.3f", format.videoFieldOfView),
            "fov_corrected": String(format: "%.3f", format.geometricDistortionCorrectedVideoFieldOfView)
        ]
    }
    #endif
}
