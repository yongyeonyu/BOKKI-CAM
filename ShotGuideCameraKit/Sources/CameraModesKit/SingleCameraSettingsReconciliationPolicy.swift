import CameraContracts

public struct SingleCameraResolution: Equatable, Sendable {
    public let width: Int
    public let height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    public var isAutomatic: Bool {
        width == 0 || height == 0
    }
}

public struct SingleCameraResolutionFallback: Equatable, Sendable {
    public let requested: SingleCameraResolution
    public let applied: SingleCameraResolution

    public init(
        requested: SingleCameraResolution,
        applied: SingleCameraResolution
    ) {
        self.requested = requested
        self.applied = applied
    }
}

public struct SingleCameraSettingsReconciliationFacts: Equatable, Sendable {
    public let mode: CameraMode
    public let requestedPhotoResolution: SingleCameraResolution
    public let activePhotoResolution: SingleCameraResolution?
    public let supportedPhotoResolutions: [SingleCameraResolution]
    public let requestedVideoResolution: SingleCameraResolution
    public let activeVideoResolution: SingleCameraResolution?
    public let requestedFrameRate: Double
    public let appliedFrameRate: Double?
    public let requestedZoomFactor: Double
    public let appliedZoomFactor: Double?

    public init(
        mode: CameraMode,
        requestedPhotoResolution: SingleCameraResolution,
        activePhotoResolution: SingleCameraResolution? = nil,
        supportedPhotoResolutions: [SingleCameraResolution] = [],
        requestedVideoResolution: SingleCameraResolution,
        activeVideoResolution: SingleCameraResolution? = nil,
        requestedFrameRate: Double,
        appliedFrameRate: Double? = nil,
        requestedZoomFactor: Double,
        appliedZoomFactor: Double? = nil
    ) {
        self.mode = mode
        self.requestedPhotoResolution = requestedPhotoResolution
        self.activePhotoResolution = activePhotoResolution
        self.supportedPhotoResolutions = supportedPhotoResolutions
        self.requestedVideoResolution = requestedVideoResolution
        self.activeVideoResolution = activeVideoResolution
        self.requestedFrameRate = requestedFrameRate
        self.appliedFrameRate = appliedFrameRate
        self.requestedZoomFactor = requestedZoomFactor
        self.appliedZoomFactor = appliedZoomFactor
    }
}

public struct SingleCameraSettingsReconciliationResult: Equatable, Sendable {
    public let portraitPhotoResolution: SingleCameraResolution?
    public let photoResolutionFallback: SingleCameraResolutionFallback?
    public let videoResolutionFallback: SingleCameraResolutionFallback?
    public let slowMotionFrameRate: Double?
    public let cinematicFrameRate: Double?
    public let cinematicZoomFactor: Double?

    public init(
        portraitPhotoResolution: SingleCameraResolution?,
        photoResolutionFallback: SingleCameraResolutionFallback?,
        videoResolutionFallback: SingleCameraResolutionFallback?,
        slowMotionFrameRate: Double?,
        cinematicFrameRate: Double?,
        cinematicZoomFactor: Double?
    ) {
        self.portraitPhotoResolution = portraitPhotoResolution
        self.photoResolutionFallback = photoResolutionFallback
        self.videoResolutionFallback = videoResolutionFallback
        self.slowMotionFrameRate = slowMotionFrameRate
        self.cinematicFrameRate = cinematicFrameRate
        self.cinematicZoomFactor = cinematicZoomFactor
    }
}

public enum SingleCameraSettingsReconciliationPolicy {
    public static func reconcile(
        _ facts: SingleCameraSettingsReconciliationFacts
    ) -> SingleCameraSettingsReconciliationResult {
        var effectivePhotoResolution = facts.requestedPhotoResolution
        var portraitPhotoResolution: SingleCameraResolution?
        if facts.mode == .portrait,
           let applied = facts.activePhotoResolution,
           applied != effectivePhotoResolution {
            portraitPhotoResolution = applied
            effectivePhotoResolution = applied
        }

        var photoResolutionFallback: SingleCameraResolutionFallback?
        if facts.mode.isPhotoMode,
           !facts.supportedPhotoResolutions.isEmpty,
           !facts.supportedPhotoResolutions.contains(effectivePhotoResolution),
           let highestSupported = facts.supportedPhotoResolutions.last {
            photoResolutionFallback = SingleCameraResolutionFallback(
                requested: effectivePhotoResolution,
                applied: highestSupported
            )
        }

        var videoResolutionFallback: SingleCameraResolutionFallback?
        if [.video, .cinematic, .slowMotion, .timeLapse].contains(facts.mode),
           let applied = facts.activeVideoResolution,
           !facts.requestedVideoResolution.isAutomatic,
           applied != facts.requestedVideoResolution {
            videoResolutionFallback = SingleCameraResolutionFallback(
                requested: facts.requestedVideoResolution,
                applied: applied
            )
        }

        var slowMotionFrameRate: Double?
        if facts.mode == .slowMotion,
           let applied = facts.appliedFrameRate,
           applied != facts.requestedFrameRate {
            slowMotionFrameRate = applied
        }

        var cinematicFrameRate: Double?
        if facts.mode == .cinematic,
           let applied = facts.appliedFrameRate,
           applied.isFinite,
           applied > 0,
           abs(applied - facts.requestedFrameRate) > 0.1 {
            cinematicFrameRate = applied.rounded()
        }

        var cinematicZoomFactor: Double?
        if facts.mode == .cinematic,
           let applied = facts.appliedZoomFactor,
           abs(applied - facts.requestedZoomFactor) > 0.01 {
            cinematicZoomFactor = applied
        }

        return SingleCameraSettingsReconciliationResult(
            portraitPhotoResolution: portraitPhotoResolution,
            photoResolutionFallback: photoResolutionFallback,
            videoResolutionFallback: videoResolutionFallback,
            slowMotionFrameRate: slowMotionFrameRate,
            cinematicFrameRate: cinematicFrameRate,
            cinematicZoomFactor: cinematicZoomFactor
        )
    }
}
