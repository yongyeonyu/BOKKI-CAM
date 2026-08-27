import CameraContracts

public enum SpatialPhotoModeError: Error, Equatable { case unsupported }

public struct SpatialPhotoModePolicy: Sendable {
    public init() {}
    public func validated(_ settings: CaptureSettings, capability: CaptureCapability) throws -> CaptureSettings {
        guard capability.supportsSpatialPhoto else { throw SpatialPhotoModeError.unsupported }
        var result = settings
        result.mode = .spatialPhoto
        result.position = .back
        result.includeAudio = false
        result.frameRate = 0
        return result
    }
}
