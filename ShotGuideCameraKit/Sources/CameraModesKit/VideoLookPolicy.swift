import CameraContracts

/// POLICYPKG1112: what a look needs from the picture, as plain facts the app reads off its LUT item.
public struct VideoLookTraits: Equatable, Sendable {
    /// The look changes the picture (not the identity, not an empty cube).
    public var hasEffect: Bool
    /// The look is a 3D cube.
    public var isThreeDimensional: Bool
    /// The look's style, when it has one, can be graded per pixel while recording. `nil`: the look has no style.
    public var styleGradesLive: Bool?
    /// PHOTOONLY1111: the look is fixed to the photo frame.
    public var isPhotoOnly: Bool

    public init(hasEffect: Bool, isThreeDimensional: Bool, styleGradesLive: Bool?, isPhotoOnly: Bool) {
        self.hasEffect = hasEffect
        self.isThreeDimensional = isThreeDimensional
        self.styleGradesLive = styleGradesLive
        self.isPhotoOnly = isPhotoOnly
    }
}

/// POLICYPKG1112: the settings and state of the take a look is asked about.
public struct VideoLookTake: Equatable, Sendable {
    public var mode: CameraMode
    public var isSingleSensorCreator: Bool
    /// DALIVE1107: Dual Aspect is cropped from one lens (shared sensor crop, no independent lenses).
    public var dualAspectSharesOneSensor: Bool
    /// HWGATE1105: this phone grades this look live at the take's frame rate.
    public var deviceAllowsLiveGrade: Bool
    /// HWGATE1105: this phone composes Multi Camera's picture while recording.
    public var composesPiPInRealtime: Bool
    public var timeLapseIntervalSeconds: Double
    public var isProRes: Bool
    public var hdrEnabled: Bool
    public var intensity: Double
    public var horizonLockEnabled: Bool
    public var hasRegionalLUT: Bool
    public var hasSoftwareAperture: Bool
    /// LOGFILM1122: the camera delivers Apple Log.
    public var sourceIsLog: Bool
    /// LOGFILM1122: on a Log source, the look goes into the file (true) or only onto the viewfinder (false).
    public var logLookBaked: Bool

    public init(
        mode: CameraMode, isSingleSensorCreator: Bool, dualAspectSharesOneSensor: Bool,
        deviceAllowsLiveGrade: Bool, composesPiPInRealtime: Bool,
        timeLapseIntervalSeconds: Double, isProRes: Bool, hdrEnabled: Bool, intensity: Double,
        horizonLockEnabled: Bool, hasRegionalLUT: Bool, hasSoftwareAperture: Bool,
        sourceIsLog: Bool = false, logLookBaked: Bool = false
    ) {
        self.sourceIsLog = sourceIsLog
        self.logLookBaked = logLookBaked
        self.mode = mode
        self.isSingleSensorCreator = isSingleSensorCreator
        self.dualAspectSharesOneSensor = dualAspectSharesOneSensor
        self.deviceAllowsLiveGrade = deviceAllowsLiveGrade
        self.composesPiPInRealtime = composesPiPInRealtime
        self.timeLapseIntervalSeconds = timeLapseIntervalSeconds
        self.isProRes = isProRes
        self.hdrEnabled = hdrEnabled
        self.intensity = intensity
        self.horizonLockEnabled = horizonLockEnabled
        self.hasRegionalLUT = hasRegionalLUT
        self.hasSoftwareAperture = hasSoftwareAperture
    }
}

/// POLICYPKG1112: where a look is part of a video take. Moved unchanged from `CameraCaptureController`.
public enum VideoLookPolicy {
    /// VIDLIVE1112 (user): a look that can never be graded while recording, whatever the settings, fails this. The
    /// picker marks it with the photo icon.
    /// VIDGRAIN1112 (user: as many looks in video as can be): grain and colour noise are graded live (Porto, Manila
    /// without its sharpening), and Seoul records without its face glow, which needs a blur. A style that smooths
    /// or draws (STYLIZE1102) still looks at neighbouring pixels and stays a photo look.
    public static func canGradeLive(_ look: VideoLookTraits) -> Bool {
        look.hasEffect && look.isThreeDimensional && (look.styleGradesLive ?? true) && !look.isPhotoOnly
    }

    /// VIDSTYLE1112 (user, 11/12: the painted looks in video, graded after the take): a style that smooths or draws
    /// cannot run per pixel while recording, so a plain Video take with one is recorded as shot and graded once it
    /// stops, the same picture as the photo. This is the one exception to VIDLIVE1112's "live or not at all"; the save
    /// takes as long as the grade. Not a photo-only look (Naples' print is fixed to the frame), not Time-lapse.
    public static func gradesAfterTake(
        _ look: VideoLookTraits, timeLapseIntervalSeconds: Double, isProRes: Bool
    ) -> Bool {
        guard look.hasEffect, look.isThreeDimensional, !look.isPhotoOnly,
              look.styleGradesLive == false else { return false }
        return timeLapseIntervalSeconds <= 0 && !isProRes
    }

    /// The picker's video mark: the look can be in a video, live or after the take.
    public static func worksInVideo(
        _ look: VideoLookTraits, timeLapseIntervalSeconds: Double, isProRes: Bool
    ) -> Bool {
        canGradeLive(look)
            || gradesAfterTake(look, timeLapseIntervalSeconds: timeLapseIntervalSeconds, isProRes: isProRes)
    }

    /// DALIVE1107 (idea 1): a one-lens Dual Aspect records one sensor file like Video, so it can grade live too.
    public static func isSingleCameraLiveMode(
        mode: CameraMode, isSingleSensorCreator: Bool, dualAspectSharesOneSensor: Bool
    ) -> Bool {
        mode == .video || isSingleSensorCreator || (mode == .dualAspect && dualAspectSharesOneSensor)
    }

    /// The look itself and the take's settings allow the GPU to grade every frame while it records.
    /// SAVEHW1101: only a plain full-frame LUT qualifies; regional/background LUT, aperture blur and denoise still
    /// need the ungraded frames.
    public static func gradesLive(_ look: VideoLookTraits, take: VideoLookTake) -> Bool {
        // LOGFILM1122: a Log original is never graded; its look is on the viewfinder only.
        if take.sourceIsLog, !take.logLookBaked { return false }
        guard canGradeLive(look),
              take.deviceAllowsLiveGrade, take.timeLapseIntervalSeconds <= 0,
              // LOGLIVE1124 (user decision): a look baked into Apple Log is graded live, and Apple Log is ProRes 4:2:2.
              !take.isProRes || (take.sourceIsLog && take.logLookBaked),
              // A partial look over HLG highlights did not match the export (mean ΔE 1.3); the full look does.
              !take.hdrEnabled || take.intensity >= 1,
              !take.hasRegionalLUT, !take.hasSoftwareAperture,
              !SingleCameraVideoSavePolicy.permitsAutomaticDenoiseCopy(
                  mode: take.mode, isSingleSensorCreator: take.isSingleSensorCreator) else { return false }
        return true
    }

    /// LOGFILM1122 (user: record the Log original, see the look while shooting): the look is drawn on the viewfinder
    /// and the file is the camera's own Log picture, ProRes included. This is the one place a look is on the viewfinder
    /// and not in the take (VIDLIVE1112 otherwise), and only because the user chose to keep the original.
    public static func monitorsLog(_ look: VideoLookTraits, take: VideoLookTake) -> Bool {
        take.sourceIsLog && !take.logLookBaked && take.mode == .video && canGradeLive(look)
            && take.timeLapseIntervalSeconds <= 0 && !take.hasRegionalLUT && !take.hasSoftwareAperture
    }

    /// MULTILUT1103: both sensor files and the composite are graded on the GPU, where the phone composes live.
    public static func multiCameraGradesLive(
        _ look: VideoLookTraits, composesPiPInRealtime: Bool, horizonLockEnabled: Bool,
        hasRegionalLUT: Bool, hasSoftwareAperture: Bool
    ) -> Bool {
        composesPiPInRealtime && !horizonLockEnabled && !hasRegionalLUT && !hasSoftwareAperture && canGradeLive(look)
    }

    /// VIDLIVE1112 (user: a LUT video is saved with the look, graded live, with no question and no encode after Stop):
    /// in a mode that records video, a look applies only where it is graded while recording. Anywhere else it is no
    /// look, on the viewfinder and in the take.
    public static func applies(_ look: VideoLookTraits, take: VideoLookTake) -> Bool {
        if take.sourceIsLog {
            // Log is a plain Video feature. A baked look follows the live-grade rules; a monitored one needs only a
            // look the viewfinder can draw per pixel, and is never graded after the take (the file stays Log).
            guard take.mode == .video else { return false }
            return take.logLookBaked ? gradesLive(look, take: take) : monitorsLog(look, take: take)
        }
        if isSingleCameraLiveMode(
            mode: take.mode, isSingleSensorCreator: take.isSingleSensorCreator,
            dualAspectSharesOneSensor: take.dualAspectSharesOneSensor
        ) {
            return gradesLive(look, take: take)
                || (take.mode == .video && gradesAfterTake(
                    look, timeLapseIntervalSeconds: take.timeLapseIntervalSeconds, isProRes: take.isProRes))
        }
        switch take.mode {
        case .dualCapture, .creator:
            return multiCameraGradesLive(
                look, composesPiPInRealtime: take.composesPiPInRealtime, horizonLockEnabled: take.horizonLockEnabled,
                hasRegionalLUT: take.hasRegionalLUT, hasSoftwareAperture: take.hasSoftwareAperture)
        default:
            // Cinematic, Dual Aspect with two lenses: no live grade.
            return false
        }
    }
}
