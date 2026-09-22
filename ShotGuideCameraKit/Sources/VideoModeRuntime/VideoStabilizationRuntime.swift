import AVFoundation
import VideoModes

public struct VideoStabilizationConnectionReadback: Sendable {
    public let preferredModeRawValue: Int
    public let activeModeRawValue: Int

    public init(preferredModeRawValue: Int, activeModeRawValue: Int) {
        self.preferredModeRawValue = preferredModeRawValue
        self.activeModeRawValue = activeModeRawValue
    }
}

public enum VideoStabilizationConnectionRuntime {
    @discardableResult
    public static func apply(
        _ preference: VideoConnectionStabilizationPreference,
        to connection: AVCaptureConnection
    ) -> VideoStabilizationConnectionReadback? {
#if os(iOS) || os(tvOS) || targetEnvironment(macCatalyst)
        guard connection.isVideoStabilizationSupported else { return nil }
        switch preference {
        case .off: connection.preferredVideoStabilizationMode = .off
        case .standard: connection.preferredVideoStabilizationMode = .standard
        case .cinematic: connection.preferredVideoStabilizationMode = .cinematic
        case .cinematicExtended: connection.preferredVideoStabilizationMode = .cinematicExtended
        case .automatic: connection.preferredVideoStabilizationMode = .auto
        }
        return VideoStabilizationConnectionReadback(
            preferredModeRawValue: connection.preferredVideoStabilizationMode.rawValue,
            activeModeRawValue: connection.activeVideoStabilizationMode.rawValue
        )
#else
        nil
#endif
    }
}
