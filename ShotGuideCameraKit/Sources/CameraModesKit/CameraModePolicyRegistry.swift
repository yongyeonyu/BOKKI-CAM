import CameraContracts
import MultiCameraModes
import MultiPhotoModeKit
import StillModes
import VideoModes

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

/// Output topology selected for the app's single-camera capture session.
public struct SingleCameraGraphDescriptor: Equatable, Sendable {
    public let mode: CameraMode
    public let photoOutput: Bool
    public let movieOutput: Bool
    public let videoDataOutput: Bool
    public let metadataOutput: Bool
    public let audioInput: Bool

    init(
        mode: CameraMode,
        photoOutput: Bool,
        movieOutput: Bool,
        videoDataOutput: Bool,
        metadataOutput: Bool,
        audioInput: Bool
    ) {
        self.mode = mode
        self.photoOutput = photoOutput
        self.movieOutput = movieOutput
        self.videoDataOutput = videoDataOutput
        self.metadataOutput = metadataOutput
        self.audioInput = audioInput
    }
}

public enum SingleCameraGraphPolicy {
    /// CRTFX1015A: do not add/remove audio or change its movie/spatial topology
    /// while the old capture graph is running. Same-topology format changes stay warm.
    public static func requiresStoppedAudioTransition(
        from previous: SingleCameraGraphDescriptor, to next: SingleCameraGraphDescriptor
    ) -> Bool {
        if previous.audioInput != next.audioInput { return true }
        guard previous.audioInput || next.audioInput else { return false }
        return previous.movieOutput != next.movieOutput
            || (previous.mode == .video) != (next.mode == .video)
            || previous.metadataOutput != next.metadataOutput
    }

    public static func descriptor(
        for settings: CaptureSettings,
        livePhotoEnabled: Bool,
        enhancedMicrophoneEnabled: Bool,
        horizonLockEnabled: Bool,
        sharesMovieData: Bool = false
    ) -> SingleCameraGraphDescriptor {
        let mode = settings.mode
        let recordsVideo = mode.requiresVideoRecording
        // IP11V1013A: only the plain Video writer can share its preview source.
        let usesSharedMovieData = sharesMovieData && mode == .video
        let usesDirectTimeLapseWriter = mode == .timeLapse
        let usesEnhancedAudioWriter = mode == .video
            && (enhancedMicrophoneEnabled || horizonLockEnabled)
        // Photo Horizon Lock preview needs live frames for the rotatable renderer.
        let photoHorizonPreview = mode.isPhotoMode && horizonLockEnabled

        return SingleCameraGraphDescriptor(
            mode: mode,
            photoOutput: mode != .cinematic,
            movieOutput: recordsVideo && !usesDirectTimeLapseWriter && !usesEnhancedAudioWriter && !usesSharedMovieData,
            videoDataOutput: usesEnhancedAudioWriter || photoHorizonPreview || usesSharedMovieData,
            // QRLIVE1018A: photo modes read QR codes from the live preview.
            metadataOutput: mode == .cinematic || mode.isPhotoMode,
            audioInput: recordsVideo && !usesDirectTimeLapseWriter
                ? settings.includeAudio
                : mode.isPhotoMode && livePhotoEnabled
        )
    }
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
        case .slowMotion, .spatialVideo, .cinematic, .timeLapse, .video:
            VideoModeSelectionPolicy.applySelectionDefaults(for: mode, to: &settings)
        case .dualCapture, .dualAspect, .creator:
            MultiCameraModeSelectionPolicy.applySelectionDefaults(for: mode, to: &settings)
        case .portrait:
            StillModeSelectionPolicy.applySelectionDefaults(for: mode, to: &settings)
        case .pano:
            // PANDEL1001: migrate legacy callers to ordinary Photo.
            settings.mode = .photo
            StillModeSelectionPolicy.applySelectionDefaults(for: .photo, to: &settings)
        case .multiPhoto:
            MultiPhotoModeSelectionPolicy.applySelectionDefaults(to: &settings)
        case .photo, .spatialPhoto:
            StillModeSelectionPolicy.applySelectionDefaults(for: mode, to: &settings)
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
        return MultiCameraModeSelectionPolicy.graphFamily(
            for: mode,
            dualAspectUsesIndependentLenses: dualAspectUsesIndependentLenses
        )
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
        // timeLapse and slowMotion are no longer standalone modes: interval
        // capture is a video floating-menu item (VIDTLAP924) and 240fps is a
        // video frame-rate option (VIDSLOW924). The enum cases and their
        // capture pipelines remain for reuse from within video mode.
        .init(mode: .cinematic, group: .video, requirement: .cinematic),
        .init(mode: .video, group: .video, requirement: .camera),
        .init(mode: .dualCapture, group: .multiCamera, requirement: .dualCapture),
        .init(mode: .multiPhoto, group: .multiCamera, requirement: .multiPhoto),
        .init(mode: .dualAspect, group: .multiCamera, requirement: .dualAspect),
        .init(mode: .creator, group: .multiCamera, requirement: .creator),
        .init(mode: .photo, group: .still, requirement: .camera),
        .init(mode: .portrait, group: .still, requirement: .depth),
        .init(mode: .spatialPhoto, group: .still, requirement: .spatialPhoto)
    ]
}
