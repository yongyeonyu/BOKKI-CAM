import CameraContracts

public enum PhotoModeError: Error, Equatable {
    case cameraUnavailable
    case rawUnsupported
}

public struct PhotoModePolicy: Sendable {
    public init() {}

    public func validated(
        _ settings: CaptureSettings,
        capability: CaptureCapability
    ) throws -> CaptureSettings {
        guard capability.supports(.photo) else { throw PhotoModeError.cameraUnavailable }
        guard settings.photoCodec != .raw || capability.supportsRAW else {
            throw PhotoModeError.rawUnsupported
        }
        var result = settings
        result.mode = .photo
        result.includeAudio = false
        result.frameRate = 0
        return result
    }
}
