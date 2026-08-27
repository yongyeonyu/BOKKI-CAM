import CameraContracts

public enum PortraitModeError: Error, Equatable {
    case depthUnavailable
}

public struct PortraitModePolicy: Sendable {
    public init() {}

    public func validated(
        _ settings: CaptureSettings,
        capability: CaptureCapability
    ) throws -> CaptureSettings {
        guard capability.supportsDepth else { throw PortraitModeError.depthUnavailable }
        var result = settings
        result.mode = .portrait
        result.includeAudio = false
        result.frameRate = 0
        return result
    }
}
