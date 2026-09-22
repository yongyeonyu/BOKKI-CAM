import Vision

public enum CameraPersonMaskQualityPolicy {
    public enum UseCase: Sendable {
        case stillPhoto
        case livePreview
        case videoFrame
    }

    public static func quality(
        for useCase: UseCase
    ) -> VNGeneratePersonSegmentationRequest.QualityLevel {
        switch useCase {
        case .stillPhoto:
            .accurate
        case .livePreview, .videoFrame:
            .fast
        }
    }
}
