public enum StillPhotoOutputQualityLevel: String, Equatable, Sendable {
    case economy
    case balanced
    case enhanced
    case maximum
}

public enum StillPhotoOutputQualityPrioritization: String, Equatable, Sendable {
    case speed
    case balanced
    case quality

    /// NIGHTAUTO1027: in a night scene a balanced capture is raised to quality so the
    /// system's multi-frame fusion runs. Speed is an explicit choice (burst, quick take) and
    /// is kept; nothing is raised past what the output supports.
    public func upgradedForNight(_ isNight: Bool, maximum: Self) -> Self {
        guard isNight, self == .balanced, maximum == .quality else { return self }
        return .quality
    }
}

public struct StillPhotoOutputQualityFacts: Equatable, Sendable {
    public let usesProcessedPhoto: Bool
    public let effectiveQuality: StillPhotoOutputQualityLevel
    public let requestedPhotoPixels: Int
    public let supportsZeroShutterLag: Bool
    public let supportsResponsiveCapture: Bool
    public let supportsDeferredPhotoDelivery: Bool
    public let supportsContentAwareDistortionCorrection: Bool
    public let supportsHEVC: Bool
    /// TFIX1026A: true when the capture pipeline has to bake work of its own
    /// (a LUT, a regional LUT, a software aperture, portrait lighting) into the
    /// pixels. Apple's deferred delivery hands the finished image back to the
    /// system, so a proxy capture cannot carry that work.
    public let requiresBakedEffects: Bool

    public init(
        usesProcessedPhoto: Bool,
        effectiveQuality: StillPhotoOutputQualityLevel,
        requestedPhotoPixels: Int,
        supportsZeroShutterLag: Bool,
        supportsResponsiveCapture: Bool,
        supportsDeferredPhotoDelivery: Bool,
        supportsContentAwareDistortionCorrection: Bool,
        supportsHEVC: Bool,
        requiresBakedEffects: Bool = false
    ) {
        self.usesProcessedPhoto = usesProcessedPhoto
        self.effectiveQuality = effectiveQuality
        self.requestedPhotoPixels = requestedPhotoPixels
        self.supportsZeroShutterLag = supportsZeroShutterLag
        self.supportsResponsiveCapture = supportsResponsiveCapture
        self.supportsDeferredPhotoDelivery = supportsDeferredPhotoDelivery
        self.supportsContentAwareDistortionCorrection = supportsContentAwareDistortionCorrection
        self.supportsHEVC = supportsHEVC
        self.requiresBakedEffects = requiresBakedEffects
    }
}

public struct StillPhotoOutputQualityState: Equatable, Sendable {
    public let maxPhotoQualityPrioritization: StillPhotoOutputQualityPrioritization
    public let isZeroShutterLagEnabled: Bool
    public let isResponsiveCaptureEnabled: Bool
    public let isFastCapturePrioritizationEnabled: Bool
    public let isAutoDeferredPhotoDeliveryEnabled: Bool
    public let isContentAwareDistortionCorrectionEnabled: Bool

    public init(
        maxPhotoQualityPrioritization: StillPhotoOutputQualityPrioritization,
        isZeroShutterLagEnabled: Bool,
        isResponsiveCaptureEnabled: Bool,
        isFastCapturePrioritizationEnabled: Bool,
        isAutoDeferredPhotoDeliveryEnabled: Bool,
        isContentAwareDistortionCorrectionEnabled: Bool
    ) {
        self.maxPhotoQualityPrioritization = maxPhotoQualityPrioritization
        self.isZeroShutterLagEnabled = isZeroShutterLagEnabled
        self.isResponsiveCaptureEnabled = isResponsiveCaptureEnabled
        self.isFastCapturePrioritizationEnabled = isFastCapturePrioritizationEnabled
        self.isAutoDeferredPhotoDeliveryEnabled = isAutoDeferredPhotoDeliveryEnabled
        self.isContentAwareDistortionCorrectionEnabled = isContentAwareDistortionCorrectionEnabled
    }
}

public struct StillPhotoOutputQualityChanges: OptionSet, Equatable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let maxPhotoQualityPrioritization = Self(rawValue: 1 << 0)
    public static let zeroShutterLag = Self(rawValue: 1 << 1)
    public static let responsiveCapture = Self(rawValue: 1 << 2)
    public static let fastCapturePrioritization = Self(rawValue: 1 << 3)
    public static let autoDeferredPhotoDelivery = Self(rawValue: 1 << 4)
    public static let contentAwareDistortionCorrection = Self(rawValue: 1 << 5)
}

public struct StillPhotoOutputQualityPlan: Equatable, Sendable {
    public let maxPhotoQualityPrioritization: StillPhotoOutputQualityPrioritization
    public let isZeroShutterLagEnabled: Bool
    public let isResponsiveCaptureEnabled: Bool
    public let isFastCapturePrioritizationEnabled: Bool
    public let isAutoDeferredPhotoDeliveryEnabled: Bool
    public let isContentAwareDistortionCorrectionEnabled: Bool

    public init(
        maxPhotoQualityPrioritization: StillPhotoOutputQualityPrioritization,
        isZeroShutterLagEnabled: Bool,
        isResponsiveCaptureEnabled: Bool,
        isFastCapturePrioritizationEnabled: Bool,
        isAutoDeferredPhotoDeliveryEnabled: Bool,
        isContentAwareDistortionCorrectionEnabled: Bool
    ) {
        self.maxPhotoQualityPrioritization = maxPhotoQualityPrioritization
        self.isZeroShutterLagEnabled = isZeroShutterLagEnabled
        self.isResponsiveCaptureEnabled = isResponsiveCaptureEnabled
        self.isFastCapturePrioritizationEnabled = isFastCapturePrioritizationEnabled
        self.isAutoDeferredPhotoDeliveryEnabled = isAutoDeferredPhotoDeliveryEnabled
        self.isContentAwareDistortionCorrectionEnabled = isContentAwareDistortionCorrectionEnabled
    }

    public static func resolve(
        facts: StillPhotoOutputQualityFacts
    ) -> Self {
        let zeroShutterLag = facts.usesProcessedPhoto
            && facts.effectiveQuality != .economy
            && facts.supportsZeroShutterLag
        let responsiveCapture = zeroShutterLag && facts.supportsResponsiveCapture
        let deferredPhotoDelivery = facts.usesProcessedPhoto
            && facts.supportsDeferredPhotoDelivery
            // SAVEHW1101 (user): no pixel window of our own. It kept 48 MP and automatic
            // resolution out of Apple's deferred path, so the shutter waited ~3 s for work the
            // ISP can finish later. The output itself decides shot by shot whether to use it.
            && facts.supportsHEVC
            // TFIX1026A: a proxy is a placeholder that Photos later replaces with
            // the system's own render, so anything this app bakes (LUT, regional
            // LUT, software aperture, portrait lighting) is thrown away. A baked shot
            // saved as `.photoProxy` comes out ungraded.
            && !facts.requiresBakedEffects
        let contentAwareDistortionCorrection = facts.usesProcessedPhoto
            && facts.supportsContentAwareDistortionCorrection

        return Self(
            maxPhotoQualityPrioritization: .quality,
            isZeroShutterLagEnabled: zeroShutterLag,
            isResponsiveCaptureEnabled: responsiveCapture,
            isFastCapturePrioritizationEnabled: false,
            isAutoDeferredPhotoDeliveryEnabled: deferredPhotoDelivery,
            isContentAwareDistortionCorrectionEnabled: contentAwareDistortionCorrection
        )
    }

    public func changes(
        from current: StillPhotoOutputQualityState
    ) -> StillPhotoOutputQualityChanges {
        var changes: StillPhotoOutputQualityChanges = []
        if maxPhotoQualityPrioritization != current.maxPhotoQualityPrioritization {
            changes.insert(.maxPhotoQualityPrioritization)
        }
        if isZeroShutterLagEnabled != current.isZeroShutterLagEnabled {
            changes.insert(.zeroShutterLag)
        }
        if isResponsiveCaptureEnabled != current.isResponsiveCaptureEnabled {
            changes.insert(.responsiveCapture)
        }
        if isFastCapturePrioritizationEnabled != current.isFastCapturePrioritizationEnabled {
            changes.insert(.fastCapturePrioritization)
        }
        if isAutoDeferredPhotoDeliveryEnabled != current.isAutoDeferredPhotoDeliveryEnabled {
            changes.insert(.autoDeferredPhotoDelivery)
        }
        if isContentAwareDistortionCorrectionEnabled != current.isContentAwareDistortionCorrectionEnabled {
            changes.insert(.contentAwareDistortionCorrection)
        }
        return changes
    }
}
