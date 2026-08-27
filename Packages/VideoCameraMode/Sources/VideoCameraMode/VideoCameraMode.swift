import CameraContracts

public enum VideoModeError: Error, Equatable {
    case cameraUnavailable
    case formatUnavailable
    case proResUnsupported
}

public struct VideoModePolicy: Sendable {
    public init() {}

    public func validated(
        _ settings: CaptureSettings,
        capability: CaptureCapability
    ) throws -> CaptureSettings {
        guard capability.supports(.video) else { throw VideoModeError.cameraUnavailable }
        guard settings.videoCodec != .proRes422 || capability.supportsProRes else {
            throw VideoModeError.proResUnsupported
        }
        guard let format = capability.formats
            .filter({ $0.width >= settings.width && $0.height >= settings.height })
            .filter({ $0.minimumFrameRate <= settings.frameRate && settings.frameRate <= $0.maximumFrameRate })
            .min(by: { ($0.width * $0.height) < ($1.width * $1.height) })
        else { throw VideoModeError.formatUnavailable }
        var result = settings
        result.mode = .video
        result.width = min(settings.width, format.width)
        result.height = min(settings.height, format.height)
        result.hdrEnabled = settings.hdrEnabled && capability.supportsHDR && format.supportsHDR
        result.stabilizationEnabled = settings.stabilizationEnabled && capability.supportsVideoStabilization
        result.includeAudio = settings.includeAudio && capability.supportsAudio
        return result
    }
}
