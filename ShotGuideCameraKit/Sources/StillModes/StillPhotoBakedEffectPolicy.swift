/// TFIX1026A: does this still capture have to bake work of its own into the
/// pixels?
///
/// `AVCapturePhotoOutput.isAutoDeferredPhotoDeliveryEnabled` hands the finished
/// image back to the system: the app receives an `AVCaptureDeferredPhotoProxy`
/// and Photos later swaps in its own render. Every app-side pass is therefore
/// either applied to a placeholder or skipped outright:
///
/// - `CameraCaptureController.capturePhoto` renders the LUT on the proxy bytes
///   and publishes them, so the photo arrives ungraded once Photos replaces them.
/// - `CameraCaptureService.transformedPhotoResult`,
///   `horizonLevelledPhotoResult` and `portraitLightingProcessedResult` all
///   bail out with `resourceType != "photoProxy"`, so an aspect crop, horizon
///   levelling and portrait lighting silently do nothing.
///
/// Only the resolutions inside Apple's deferred pixel window are affected, which
/// is why a 12MP or 48MP capture looks right while a 24MP one does not. The
/// capture pipeline must therefore turn deferred delivery off for every capture
/// that bakes something, not only for the LUT case that was reported.
public struct StillPhotoBakedEffectFacts: Equatable, Sendable {
    /// A creative LUT (or the cube a reel selection resolves to) is selected.
    public let hasCreativeLUT: Bool
    /// A regional/background LUT mask carries an actual effect.
    public let regionalLUTHasEffect: Bool
    /// Software depth of field is active (no physical variable aperture).
    public let softwareApertureActive: Bool
    /// Portrait Lighting has to be rendered into the pixels.
    public let portraitRenderingRequired: Bool
    /// HEIF/JPEG capture. Apple ProRAW is a mosaic this app never renders into.
    public let usesProcessedPhoto: Bool
    /// Photo mode with an aspect other than 4:3: the raster is cropped on save.
    public let cropsPhotoAspect: Bool
    /// Portrait mode whose saved size is not the 4:3 raster (e.g. 4032x4032).
    public let portraitCropsAspect: Bool
    /// Horizon Lock in any photo mode: the still is levelled after capture.
    public let horizonLockEnabled: Bool

    public init(
        hasCreativeLUT: Bool,
        regionalLUTHasEffect: Bool,
        softwareApertureActive: Bool,
        portraitRenderingRequired: Bool,
        usesProcessedPhoto: Bool,
        cropsPhotoAspect: Bool,
        portraitCropsAspect: Bool,
        horizonLockEnabled: Bool
    ) {
        self.hasCreativeLUT = hasCreativeLUT
        self.regionalLUTHasEffect = regionalLUTHasEffect
        self.softwareApertureActive = softwareApertureActive
        self.portraitRenderingRequired = portraitRenderingRequired
        self.usesProcessedPhoto = usesProcessedPhoto
        self.cropsPhotoAspect = cropsPhotoAspect
        self.portraitCropsAspect = portraitCropsAspect
        self.horizonLockEnabled = horizonLockEnabled
    }
}

public enum StillPhotoBakedEffectPolicy {
    /// Long/short ratio of a 4:3 sensor still.
    public static let fourByThreeRatio: Double = 4.0 / 3.0
    /// Tolerance for the ratio comparison. The 4032x3024, 5712x4284 and
    /// 8064x6048 rasters all land within 0.001 of 4:3.
    public static let ratioTolerance: Double = 0.01

    public static func requiresBakedEffects(
        _ facts: StillPhotoBakedEffectFacts
    ) -> Bool {
        // Apple ProRAW keeps the mosaic and this app never renders into it.
        guard facts.usesProcessedPhoto else { return false }
        return facts.hasCreativeLUT
            || facts.regionalLUTHasEffect
            || facts.softwareApertureActive
            || facts.portraitRenderingRequired
            || facts.cropsPhotoAspect
            || facts.portraitCropsAspect
            || facts.horizonLockEnabled
    }

    /// True when a portrait still's saved size is not the 4:3 raster, i.e. the
    /// capture has to be cropped (`APRPOR1018A`).
    public static func portraitCropsAspect(longShortRatio: Double) -> Bool {
        abs(longShortRatio - fourByThreeRatio) > ratioTolerance
    }
}
