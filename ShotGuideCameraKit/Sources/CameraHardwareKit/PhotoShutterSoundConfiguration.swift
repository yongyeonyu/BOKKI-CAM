@preconcurrency import AVFoundation

/// Configures the system shutter without changing the photo capture format.
public struct PhotoShutterSoundConfiguration: Equatable, Sendable {
    public let isSupported: Bool
    public let isEnabled: Bool

    public static func apply(
        to settings: AVCapturePhotoSettings,
        output: AVCapturePhotoOutput
    ) -> Self {
#if !os(visionOS) && !os(watchOS)
        // SHMUTE1005: an unsupported YES request throws an Objective-C
        // exception at capture time. Read the current output for every request.
        let supported = output.isShutterSoundSuppressionSupported
        settings.isShutterSoundSuppressionEnabled = supported
        return Self(
            isSupported: supported,
            isEnabled: settings.isShutterSoundSuppressionEnabled
        )
#else
        return Self(isSupported: false, isEnabled: false)
#endif
    }

    public var diagnosticFields: [String: String] {
        [
            "shutter_sound_suppression_requested": "true",
            "shutter_sound_suppression_supported": String(isSupported),
            "shutter_sound_suppression_enabled": String(isEnabled),
            "shutter_sound_suppression_reason": isSupported
                ? "supported" : "system_not_supported"
        ]
    }
}
