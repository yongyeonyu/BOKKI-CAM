#if os(iOS) || targetEnvironment(macCatalyst)
import AVFoundation

public struct VideoDataOutputBufferReadback: Sendable {
    public let automaticDimensions: Bool
    public let previewSizedDelivery: Bool
}

public enum VideoDataOutputBufferRuntime {
    @discardableResult
    public static func configure(
        to output: AVCaptureVideoDataOutput,
        automaticDimensions: Bool,
        disablePreviewSizedDelivery: Bool
    ) -> VideoDataOutputBufferReadback {
        output.automaticallyConfiguresOutputBufferDimensions = automaticDimensions
        if disablePreviewSizedDelivery {
            output.deliversPreviewSizedOutputBuffers = false
        }
        return VideoDataOutputBufferReadback(
            automaticDimensions: output.automaticallyConfiguresOutputBufferDimensions,
            previewSizedDelivery: output.deliversPreviewSizedOutputBuffers
        )
    }
}
#endif
