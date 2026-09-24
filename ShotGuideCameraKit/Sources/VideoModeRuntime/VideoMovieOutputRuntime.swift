#if os(iOS) || targetEnvironment(macCatalyst)
import AVFoundation
import VideoModes

public enum VideoMovieOutputRuntime {
    public struct SpatialReadback: Sendable {
        public let requested: Bool
        public let supported: Bool
        public let enabled: Bool
    }

    @discardableResult
    public static func configure(
        to output: AVCaptureMovieFileOutput,
        codec: AVVideoCodecType,
        stabilization: VideoConnectionStabilizationPreference,
        spatialVideoRequested: Bool,
        spatialReadback: ((SpatialReadback) -> Void)? = nil
    ) -> VideoStabilizationConnectionReadback? {
        guard let connection = output.connection(with: .video) else { return nil }
        if output.availableVideoCodecTypes.contains(codec),
           output.supportedOutputSettingsKeys(for: connection).contains(AVVideoCodecKey) {
            output.setOutputSettings([AVVideoCodecKey: codec], for: connection)
        }

        let readback = VideoCaptureConnectionRuntime.apply(
            rotationAngle: nil,
            mirrored: nil,
            stabilization: stabilization,
            to: connection
        )
        // Setting isSpatialVideoCaptureEnabled fires a synchronous KVO-driven
        // graph commit; skip a no-op write so it cannot re-enter commit while
        // the enclosing session configuration is still open. The movie output's
        // spatial support requires a spatial-capable activeFormat AND a
        // Cinematic-family stabilization mode on this connection (applied above).
        let supported = output.isSpatialVideoCaptureSupported
        let desiredSpatial = spatialVideoRequested && supported
        if output.isSpatialVideoCaptureEnabled != desiredSpatial {
            output.isSpatialVideoCaptureEnabled = desiredSpatial
        }
        spatialReadback?(SpatialReadback(
            requested: spatialVideoRequested,
            supported: supported,
            enabled: output.isSpatialVideoCaptureEnabled
        ))
        return readback
    }
}
#endif
