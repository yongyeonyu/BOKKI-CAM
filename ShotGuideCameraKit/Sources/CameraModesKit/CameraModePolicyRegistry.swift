import CameraContracts

public enum CameraModePolicyGroup: String, Codable, CaseIterable, Sendable {
    case still
    case video
    case multiCamera
    case panorama
}

public enum CameraModeRequirement: String, Codable, Sendable {
    case camera
    case depth
    case panorama
    case spatialPhoto
    case cinematic
    case slowMotion
    case spatialVideo
    case dualCapture
    case multiPhoto
    case dualAspect
    case creator
}

public struct CameraModePolicyDescriptor: Codable, Equatable, Hashable, Sendable {
    public let mode: CameraMode
    public let group: CameraModePolicyGroup
    public let requirement: CameraModeRequirement

    public init(
        mode: CameraMode,
        group: CameraModePolicyGroup,
        requirement: CameraModeRequirement
    ) {
        self.mode = mode
        self.group = group
        self.requirement = requirement
    }
}

public enum CameraModePolicyRegistryError: Error, Equatable, Sendable {
    case duplicateMode(CameraMode)
}

public struct CameraModePolicyRegistry: Sendable {
    public static let standard = CameraModePolicyRegistry()

    public let descriptors: [CameraModePolicyDescriptor]

    public init() {
        descriptors = Self.standardDescriptors
    }

    public init(validating descriptors: [CameraModePolicyDescriptor]) throws {
        var modes = Set<CameraMode>()
        for descriptor in descriptors where !modes.insert(descriptor.mode).inserted {
            throw CameraModePolicyRegistryError.duplicateMode(descriptor.mode)
        }
        self.descriptors = descriptors
    }

    public func descriptor(for mode: CameraMode) -> CameraModePolicyDescriptor? {
        descriptors.first { $0.mode == mode }
    }

    public func supports(_ mode: CameraMode, capability: CaptureCapability) -> Bool {
        guard let descriptor = descriptor(for: mode) else { return false }
        return switch descriptor.requirement {
        case .camera: capability.hasFrontCamera || capability.hasBackCamera
        case .depth: capability.supportsDepth
        case .panorama: capability.supportsPano
        case .spatialPhoto: capability.supportsSpatialPhoto
        case .cinematic: capability.supportsCinematic
        case .slowMotion: capability.supportsSlowMotion
        case .spatialVideo: capability.supportsSpatialVideo
        case .dualCapture: capability.supportsDualCapture
        case .multiPhoto: capability.supportsMultiPhoto
        case .dualAspect: capability.supportsDualAspect
        case .creator: capability.supportsCreator
        }
    }

    public func availableModes(for capability: CaptureCapability) -> [CameraMode] {
        guard capability.hasFrontCamera || capability.hasBackCamera else { return [] }
        return descriptors.compactMap { descriptor in
            supports(descriptor.mode, capability: capability) ? descriptor.mode : nil
        }
    }

    public func settingsBySelecting(
        _ mode: CameraMode,
        from current: CaptureSettings
    ) -> CaptureSettings {
        var settings = current
        settings.mode = mode

        switch mode {
        case .slowMotion:
            settings.width = 1_920
            settings.height = 1_080
            settings.frameRate = max(settings.frameRate, 120)
        case .spatialVideo:
            settings.width = 1_920
            settings.height = 1_080
            settings.frameRate = 30
            settings.stabilizationEnabled = true
        case .cinematic:
            settings.frameRate = 30
            settings.stabilizationEnabled = true
        case .timeLapse:
            settings.videoCodec = .hevc
            settings.frameRate = 30
        case .video, .dualCapture, .dualAspect, .creator:
            if settings.frameRate > 60 { settings.frameRate = 30 }
        case .portrait:
            settings.aspectRatio = .fourByThree
        case .pano, .multiPhoto:
            settings.position = .back
            settings.aspectRatio = .fourByThree
        case .photo, .spatialPhoto:
            break
        }

        if mode == .timeLapse {
            settings.includeAudio = false
        } else if mode.requiresVideoRecording {
            settings.includeAudio = true
        }
        return settings
    }

    public func graphFamily(
        for mode: CameraMode,
        dualAspectUsesIndependentLenses: Bool
    ) -> CaptureGraphFamily {
        if mode == .multiPhoto { return .multiPhoto }
        if mode == .dualAspect, dualAspectUsesIndependentLenses { return .dualAspect }
        if mode.usesMultiCamSession { return .multiCam }
        return .single
    }

    public func graphPlan(
        settings: CaptureSettings,
        generation: CaptureGeneration,
        secondaryLensID: String?,
        dualAspectUsesIndependentLenses: Bool
    ) -> CaptureGraphPlan {
        let family = graphFamily(
            for: settings.mode,
            dualAspectUsesIndependentLenses: dualAspectUsesIndependentLenses
        )
        let signature = CaptureGraphSignature(
            family: family,
            primaryPosition: settings.position,
            primaryLensID: settings.lensID,
            secondaryLensID: family == .multiCam ? secondaryLensID : nil
        )
        return CaptureGraphPlan(
            generation: generation,
            signature: signature,
            settings: settings
        )
    }

    private static let standardDescriptors: [CameraModePolicyDescriptor] = [
        .init(mode: .timeLapse, group: .video, requirement: .camera),
        .init(mode: .slowMotion, group: .video, requirement: .slowMotion),
        .init(mode: .cinematic, group: .video, requirement: .cinematic),
        .init(mode: .video, group: .video, requirement: .camera),
        .init(mode: .dualCapture, group: .multiCamera, requirement: .dualCapture),
        .init(mode: .multiPhoto, group: .multiCamera, requirement: .multiPhoto),
        .init(mode: .dualAspect, group: .multiCamera, requirement: .dualAspect),
        .init(mode: .creator, group: .multiCamera, requirement: .creator),
        .init(mode: .photo, group: .still, requirement: .camera),
        .init(mode: .portrait, group: .still, requirement: .depth),
        .init(mode: .spatialPhoto, group: .still, requirement: .spatialPhoto),
        .init(mode: .spatialVideo, group: .video, requirement: .spatialVideo),
        .init(mode: .pano, group: .panorama, requirement: .panorama)
    ]
}
