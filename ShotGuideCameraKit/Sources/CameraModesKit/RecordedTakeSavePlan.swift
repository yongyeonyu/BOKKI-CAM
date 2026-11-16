/// POLICYPKG1112: what a finished video take saves and what it still renders, decided from plain facts about the
/// take. Moved unchanged from `CameraCaptureController.finishRecording`.
public struct RecordedTakeSavePlan: Equatable, Sendable {
    public struct Facts: Equatable, Sendable {
        public var usesMultiCam: Bool
        /// A composite was made while recording.
        public var hasRealtimeComposition: Bool
        /// The sensor files were graded while recording.
        public var framesGradedLive: Bool
        /// A look is selected and it is neither the identity nor an empty cube.
        public var lookHasEffect: Bool
        public var lookIntensity: Double
        /// Horizon produced leveled copies.
        public var hasCorrectedVideos: Bool
        public var hasHUD: Bool
        public var regionalLUTHasEffect: Bool
        public var hasSoftwareAperture: Bool
        public var isPictureInPicture: Bool
        public var lutBakedLive: Bool
        /// Dual Aspect cropped from one sensor file.
        public var hasSharedDualAspectPlan: Bool
        /// REALTIME1116: the device finishes a Multi Camera take without asking (`DeviceFeatures`).
        public var finishesWithoutAsking: Bool

        public init(
            usesMultiCam: Bool, hasRealtimeComposition: Bool, framesGradedLive: Bool, lookHasEffect: Bool,
            lookIntensity: Double, hasCorrectedVideos: Bool, hasHUD: Bool, regionalLUTHasEffect: Bool,
            hasSoftwareAperture: Bool, isPictureInPicture: Bool, lutBakedLive: Bool, hasSharedDualAspectPlan: Bool,
            finishesWithoutAsking: Bool = false
        ) {
            self.usesMultiCam = usesMultiCam
            self.hasRealtimeComposition = hasRealtimeComposition
            self.framesGradedLive = framesGradedLive
            self.lookHasEffect = lookHasEffect
            self.lookIntensity = lookIntensity
            self.hasCorrectedVideos = hasCorrectedVideos
            self.hasHUD = hasHUD
            self.regionalLUTHasEffect = regionalLUTHasEffect
            self.hasSoftwareAperture = hasSoftwareAperture
            self.isPictureInPicture = isPictureInPicture
            self.lutBakedLive = lutBakedLive
            self.hasSharedDualAspectPlan = hasSharedDualAspectPlan
            self.finishesWithoutAsking = finishesWithoutAsking
        }
    }

    /// LITE1103 (user): a Multi Camera take saves at Stop. Only a composite made while recording is kept;
    /// anything that would render afterwards moves to BOKKI Filter. Settings stay in the movie and sidecars.
    public let originalsOnly: Bool
    /// VIDLIVE1112 (user): a look in a video take is graded while it records or not at all; sensor files already
    /// graded are not graded again.
    public let lutEffect: Bool
    /// FINISH1105 (user): Multi Camera's composite waits for a yes, with the originals already in Photos. A Horizon
    /// take is excepted: its leveled copies are what reach Photos, and holding them back would save nothing.
    /// VIDLIVE1112 (user: no question for a look): a plain Video take is never asked about its look.
    public let awaitsFinishApproval: Bool
    /// REALTIME1116: the same take on a device that finishes without asking; it renders right after Stop.
    public let finishesWithoutAsking: Bool
    /// LITE1103: an originals-only take nobody is asked about renders nothing after Stop.
    public let dropsFinish: Bool
    public let compositesPiP: Bool
    /// OUTDEF1103: an approved composite grades in its one encode.
    public let compositesLUTInPiP: Bool
    /// DALIVE1107: a live-graded Dual Aspect still saves only its two crops in Processed (OUTDEF1102).
    public let keepsEveryOriginal: Bool

    public init(_ facts: Facts) {
        originalsOnly = facts.usesMultiCam && !facts.hasRealtimeComposition
        lutEffect = !facts.framesGradedLive && facts.lookHasEffect && facts.lookIntensity > 0
        let hasFinish = originalsOnly && !facts.hasCorrectedVideos
            && (lutEffect || facts.hasHUD || facts.regionalLUTHasEffect
                || facts.hasSoftwareAperture || facts.isPictureInPicture)
        finishesWithoutAsking = hasFinish && facts.finishesWithoutAsking
        awaitsFinishApproval = hasFinish && !facts.finishesWithoutAsking
        dropsFinish = originalsOnly && !hasFinish
        compositesPiP = !dropsFinish && facts.isPictureInPicture
        compositesLUTInPiP = hasFinish && compositesPiP && lutEffect
        // REALTIME1116: a single-camera HUD video is an extra copy; the take without the HUD is kept.
        keepsEveryOriginal = (((facts.lutBakedLive && !facts.hasSharedDualAspectPlan) || originalsOnly)
            && !facts.hasCorrectedVideos) || (!facts.usesMultiCam && facts.hasHUD)
    }
}
