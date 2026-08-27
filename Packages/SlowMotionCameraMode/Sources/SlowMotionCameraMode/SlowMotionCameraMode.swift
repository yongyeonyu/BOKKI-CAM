import CameraContracts
public enum SlowMotionModeError: Error, Equatable { case unsupported; case formatUnavailable }
public struct SlowMotionModePolicy: Sendable {
    public init() {}
    public func validated(_ settings: CaptureSettings, capability: CaptureCapability) throws -> CaptureSettings {
        guard capability.supportsSlowMotion else { throw SlowMotionModeError.unsupported }
        guard let format = capability.formats.filter({ $0.maximumFrameRate >= settings.frameRate }).max(by: { $0.width * $0.height < $1.width * $1.height }) else { throw SlowMotionModeError.formatUnavailable }
        var result = settings
        result.mode = .slowMotion
        result.width = min(result.width, format.width)
        result.height = min(result.height, format.height)
        result.frameRate = min(result.frameRate, format.maximumFrameRate)
        return result
    }
}
