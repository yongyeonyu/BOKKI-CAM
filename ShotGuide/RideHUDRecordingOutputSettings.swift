import Foundation
import CameraCore

// HUDSAV1005: keep saved mode profiles from restoring the old preview-only default.
enum RideHUDRecordingOutputPreferences {
    static func explicitSelectionKey(for mode: CameraMode) -> String {
        "camera.rideHUD.explicitOutputSelection." + mode.rawValue
    }

    static func recordExplicitSelection(for mode: CameraMode, defaults: UserDefaults = .standard,
                                        persists: Bool) {
        guard persists else { return }
        defaults.set(true, forKey: explicitSelectionKey(for: mode))
    }
}

extension ShotGuideCaptureSettings {
    mutating func setRideHUDEnabledForRecording(_ enabled: Bool) {
        rideHUDEnabled = enabled
        rideHUDDerivedOutput = rideHUDDerivedOutput.settingHUDEnabled(enabled)
    }

    mutating func restoreRideHUDRecordingOutputPreference(defaults: UserDefaults = .standard) {
        rideHUDDerivedOutput = .restored(rideHUDDerivedOutput, hudEnabled: rideHUDEnabled,
            explicitlySelected: defaults.bool(forKey: RideHUDRecordingOutputPreferences.explicitSelectionKey(for: mode)))
    }
}
