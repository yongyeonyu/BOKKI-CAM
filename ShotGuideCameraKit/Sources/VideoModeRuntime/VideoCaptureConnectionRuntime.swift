import AVFoundation
import CoreGraphics
import VideoModes

public enum VideoCaptureConnectionRuntime {
    @discardableResult
    public static func apply(
        rotationAngle: CGFloat?,
        mirrored: Bool?,
        stabilization: VideoConnectionStabilizationPreference?,
        to connection: AVCaptureConnection
    ) -> VideoStabilizationConnectionReadback? {
        if let rotationAngle, connection.isVideoRotationAngleSupported(rotationAngle) {
            connection.videoRotationAngle = rotationAngle
        }
        if let mirrored, connection.isVideoMirroringSupported {
            connection.isVideoMirrored = mirrored
        }
        guard let stabilization else { return nil }
        return VideoStabilizationConnectionRuntime.apply(stabilization, to: connection)
    }
}
