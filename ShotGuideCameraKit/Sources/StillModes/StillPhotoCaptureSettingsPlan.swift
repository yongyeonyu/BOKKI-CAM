import CameraContracts

public enum StillPhotoCaptureEncoding: Equatable, Sendable {
    case appleProRAW(pixelFormat: UInt32)
    case heif
    case jpeg
    case automatic
}

public enum StillPhotoCaptureFlashMode: String, Equatable, Sendable {
    case off
    case auto
    case on
}

public enum StillPhotoCaptureSettingsPlanError: Error, Equatable, Sendable {
    case appleProRAWUnavailable
}

public struct StillPhotoCaptureSettingsFacts: Sendable {
    public let requestedCodec: PhotoCodec
    public let appleProRAWPixelFormat: UInt32?
    public let supportsHEIF: Bool
    public let supportsJPEG: Bool
    public let requestedFlashMode: StillPhotoCaptureFlashMode
    public let isRequestedFlashModeSupported: Bool
    public let requestsDepthData: Bool
    public let isDepthDataDeliveryEnabled: Bool
    public let isPortraitEffectsMatteDeliveryEnabled: Bool
    public let requestedQualityPrioritization: StillPhotoOutputQualityPrioritization
    public let effectiveQuality: StillPhotoOutputQualityLevel
    public let maximumQualityPrioritization: StillPhotoOutputQualityPrioritization
    public let supportsVirtualDeviceFusion: Bool
    public let isContentAwareDistortionCorrectionEnabled: Bool
    public let supportsContentAwareDistortionCorrection: Bool

    public init(
        requestedCodec: PhotoCodec,
        appleProRAWPixelFormat: UInt32?,
        supportsHEIF: Bool,
        supportsJPEG: Bool,
        requestedFlashMode: StillPhotoCaptureFlashMode,
        isRequestedFlashModeSupported: Bool,
        requestsDepthData: Bool,
        isDepthDataDeliveryEnabled: Bool,
        isPortraitEffectsMatteDeliveryEnabled: Bool,
        requestedQualityPrioritization: StillPhotoOutputQualityPrioritization,
        effectiveQuality: StillPhotoOutputQualityLevel,
        maximumQualityPrioritization: StillPhotoOutputQualityPrioritization,
        supportsVirtualDeviceFusion: Bool,
        isContentAwareDistortionCorrectionEnabled: Bool,
        supportsContentAwareDistortionCorrection: Bool
    ) {
        self.requestedCodec = requestedCodec
        self.appleProRAWPixelFormat = appleProRAWPixelFormat
        self.supportsHEIF = supportsHEIF
        self.supportsJPEG = supportsJPEG
        self.requestedFlashMode = requestedFlashMode
        self.isRequestedFlashModeSupported = isRequestedFlashModeSupported
        self.requestsDepthData = requestsDepthData
        self.isDepthDataDeliveryEnabled = isDepthDataDeliveryEnabled
        self.isPortraitEffectsMatteDeliveryEnabled = isPortraitEffectsMatteDeliveryEnabled
        self.requestedQualityPrioritization = requestedQualityPrioritization
        self.effectiveQuality = effectiveQuality
        self.maximumQualityPrioritization = maximumQualityPrioritization
        self.supportsVirtualDeviceFusion = supportsVirtualDeviceFusion
        self.isContentAwareDistortionCorrectionEnabled = isContentAwareDistortionCorrectionEnabled
        self.supportsContentAwareDistortionCorrection = supportsContentAwareDistortionCorrection
    }
}

public struct StillPhotoCaptureSettingsPlan: Equatable, Sendable {
    public let encoding: StillPhotoCaptureEncoding
    public let flashMode: StillPhotoCaptureFlashMode?
    public let isDepthDataDeliveryEnabled: Bool
    public let embedsDepthDataInPhoto: Bool
    public let embedsPortraitEffectsMatteInPhoto: Bool
    public let photoQualityPrioritization: StillPhotoOutputQualityPrioritization
    public let isAutoVirtualDeviceFusionEnabled: Bool
    public let isAutoContentAwareDistortionCorrectionEnabled: Bool

    public static func resolve(
        facts: StillPhotoCaptureSettingsFacts
    ) throws -> Self {
        let encoding: StillPhotoCaptureEncoding
        switch facts.requestedCodec {
        case .raw:
            guard let pixelFormat = facts.appleProRAWPixelFormat else {
                throw StillPhotoCaptureSettingsPlanError.appleProRAWUnavailable
            }
            encoding = .appleProRAW(pixelFormat: pixelFormat)
        case .heif:
            encoding = facts.supportsHEIF ? .heif : .automatic
        case .jpeg:
            encoding = facts.supportsJPEG ? .jpeg : .automatic
        }

        let requestedPrioritization: StillPhotoOutputQualityPrioritization
        if facts.requestedQualityPrioritization == .speed || facts.effectiveQuality == .economy {
            requestedPrioritization = .speed
        } else if facts.effectiveQuality == .balanced {
            requestedPrioritization = .balanced
        } else {
            requestedPrioritization = .quality
        }
        let prioritization = rank(requestedPrioritization) <= rank(facts.maximumQualityPrioritization)
            ? requestedPrioritization
            : facts.maximumQualityPrioritization
        let embedsDepthData = facts.requestsDepthData && facts.isDepthDataDeliveryEnabled
        let usesProcessedPhoto: Bool
        switch facts.requestedCodec {
        case .raw: usesProcessedPhoto = false
        case .heif, .jpeg: usesProcessedPhoto = true
        }

        return Self(
            encoding: encoding,
            flashMode: facts.isRequestedFlashModeSupported ? facts.requestedFlashMode : nil,
            isDepthDataDeliveryEnabled: embedsDepthData,
            embedsDepthDataInPhoto: embedsDepthData,
            embedsPortraitEffectsMatteInPhoto: embedsDepthData
                && facts.isPortraitEffectsMatteDeliveryEnabled,
            photoQualityPrioritization: prioritization,
            isAutoVirtualDeviceFusionEnabled: usesProcessedPhoto
                && facts.supportsVirtualDeviceFusion,
            isAutoContentAwareDistortionCorrectionEnabled: usesProcessedPhoto
                && facts.isContentAwareDistortionCorrectionEnabled
                && facts.supportsContentAwareDistortionCorrection
        )
    }

    private static func rank(
        _ prioritization: StillPhotoOutputQualityPrioritization
    ) -> Int {
        switch prioritization {
        case .speed: 0
        case .balanced: 1
        case .quality: 2
        }
    }
}
