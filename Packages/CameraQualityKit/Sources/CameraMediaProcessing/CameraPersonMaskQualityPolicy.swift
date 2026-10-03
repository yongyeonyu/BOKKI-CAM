import Vision

public enum CameraPersonMaskQualityPolicy {
    public enum UseCase: Sendable {
        case stillPhoto
        case livePreview
        case portraitPreview
        case videoFrame
    }

    public static func quality(
        for useCase: UseCase
    ) -> VNGeneratePersonSegmentationRequest.QualityLevel {
        switch useCase {
        case .stillPhoto:
            .accurate
        case .portraitPreview:
            // PORMAT1003: portrait outlines need semantic detail; keep the
            // fast budget for generic LUT/video masks and cap analysis size.
            .balanced
        case .livePreview, .videoFrame:
            .fast
        }
    }
}
