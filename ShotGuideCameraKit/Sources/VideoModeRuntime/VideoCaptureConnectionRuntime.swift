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
            // RELFIX1123: setting `isVideoMirrored` while automatic mirroring is on raises an
            // Objective-C exception Swift cannot catch.
            if connection.automaticallyAdjustsVideoMirroring { connection.automaticallyAdjustsVideoMirroring = false }
            connection.isVideoMirrored = mirrored
        }
        guard let stabilization else { return nil }
        return VideoStabilizationConnectionRuntime.apply(stabilization, to: connection)
    }
}
