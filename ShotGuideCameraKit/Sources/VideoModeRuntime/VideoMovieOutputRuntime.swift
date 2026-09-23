#if os(iOS) || targetEnvironment(macCatalyst)
import AVFoundation
import VideoModes

public enum VideoMovieOutputRuntime {
    @discardableResult
    public static func configure(
        to output: AVCaptureMovieFileOutput,
        codec: AVVideoCodecType,
        stabilization: VideoConnectionStabilizationPreference,
        spatialVideoRequested: Bool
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
        // the enclosing session configuration is still open.
        let desiredSpatial = spatialVideoRequested && output.isSpatialVideoCaptureSupported
        if output.isSpatialVideoCaptureEnabled != desiredSpatial {
            output.isSpatialVideoCaptureEnabled = desiredSpatial
        }
        return readback
    }
}
#endif
