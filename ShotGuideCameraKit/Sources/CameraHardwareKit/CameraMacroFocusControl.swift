@preconcurrency import AVFoundation

#if os(iOS)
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
#else
/// macOS 빌드용 스텁 — TEST1024A.
///
/// 이 타깃은 macOS에서 **테스트 컴파일**만 되면 된다. 매크로 포커스 제어는
/// 실제 카메라가 있는 iOS 기기에서만 의미가 있으며, macOS에서는 이 타입을 호출하는
/// 런타임(MultiPhotoModeRuntime·DualAspectModeRuntime)이 구동되지 않는다.
/// 따라서 여기서는 아무 동작도 하지 않고 "지원 안 함"을 돌려준다.
///
/// 이 스텁이 없으면 macOS 빌드가 `builtInUltraWideCamera` 등 iOS 전용 API에서 실패해
/// 패키지 테스트 타깃 전체를 호스트에서 돌릴 수 없다(출시 전 점검 #14).
public enum CameraMacroFocusControl {
    public static func supportsControl(
        for device: AVCaptureDevice,
        prioritizesPhysicalLens: Bool = false
    ) -> Bool {
        false
    }

    public static func applyToLockedDevice(
        _ device: AVCaptureDevice,
        enabled: Bool = true,
        prioritizesPhysicalLens: Bool = false
    ) {}
}
#endif
