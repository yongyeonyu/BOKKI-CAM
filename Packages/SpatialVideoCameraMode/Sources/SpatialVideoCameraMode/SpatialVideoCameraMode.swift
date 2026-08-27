import CameraContracts

public enum SpatialVideoModeError: Error, Equatable { case unsupported }

public struct SpatialVideoModePolicy: Sendable {
    public init() {}
    public func validated(_ settings: CaptureSettings, capability: CaptureCapability) throws -> CaptureSettings {
        guard capability.supportsSpatialVideo else { throw SpatialVideoModeError.unsupported }
        var result = settings
        result.mode = .spatialVideo
        result.position = .back
        result.includeAudio = settings.includeAudio && capability.supportsAudio
        result.stabilizationEnabled = settings.stabilizationEnabled && capability.supportsVideoStabilization
        return result
    }
}
