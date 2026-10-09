@preconcurrency import AVFoundation

public enum CameraMacroFocusControl {
    public static func supportsControl(for device: AVCaptureDevice, prioritizesPhysicalLens: Bool = false) -> Bool {
        if device.deviceType == .builtInUltraWideCamera {
            return device.isFocusModeSupported(.continuousAutoFocus) && device.isAutoFocusRangeRestrictionSupported
        }
        return device.isVirtualDevice && !prioritizesPhysicalLens
            && device.primaryConstituentDeviceSwitchingBehavior != .unsupported
            && device.supportedFallbackPrimaryConstituentDevices.contains {
                $0.deviceType == .builtInUltraWideCamera && $0.isFocusModeSupported(.continuousAutoFocus)
            }
    }

    /// The caller owns the device configuration lock.
    public static func applyToLockedDevice(_ device: AVCaptureDevice, enabled: Bool = true, prioritizesPhysicalLens: Bool = false) {
        let allowsFallback = CameraMacroFocusPolicy.allowsFallback(
            enabled: enabled, prioritizesPhysicalLens: prioritizesPhysicalLens)
        if device.isVirtualDevice, device.primaryConstituentDeviceSwitchingBehavior != .unsupported {
            device.setPrimaryConstituentDeviceSwitchingBehavior(
                prioritizesPhysicalLens ? .restricted : .auto, restrictedSwitchingBehaviorConditions: [])
            // Disable only macro fallback; keep telephoto-to-wide fallback available.
            device.fallbackPrimaryConstituentDevices = prioritizesPhysicalLens ? []
                : device.supportedFallbackPrimaryConstituentDevices.filter {
                    allowsFallback || $0.deviceType != .builtInUltraWideCamera
                }
        }
        guard device.isAutoFocusRangeRestrictionSupported else { return }
        device.autoFocusRangeRestriction = CameraMacroFocusPolicy.scanRange(
            enabled: enabled, isPhysicalUltraWide: device.deviceType == .builtInUltraWideCamera) == .far ? .far : .none
        // The SDK requires reapplying autofocus for the new scan range to take effect.
        if device.focusMode == .continuousAutoFocus { device.focusMode = .continuousAutoFocus }
        else if device.focusMode == .autoFocus { device.focusMode = .autoFocus }
    }
}
