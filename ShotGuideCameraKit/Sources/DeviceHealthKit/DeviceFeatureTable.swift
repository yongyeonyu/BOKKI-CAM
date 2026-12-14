import Foundation

/// HWGATE1105 (user): phones with the same chip and memory get the same features. Spec sources and the
/// reasons per model are in `docs/device-feature-table.md`. AVFoundation discovery still decides what a
/// camera can do at runtime; this table only says what the app chooses to run on it.
public struct DeviceFeatures: Equatable, Sendable {
    public enum Evidence: String, Sendable {
        /// Run on this model with no frame lost.
        case measured
        /// Same chip and memory as a measured model.
        case sameHardware
        /// A newer chip than a measured model, with at least its memory.
        case newerThanMeasured
        /// No measurement to stand on; the feature stays off.
        case unmeasured
    }

    /// Highest frame rate a take grades its LUT while recording. 0 means off.
    public let liveLUTMaxFrameRate: Double
    public let composesPiPInRealtime: Bool
    public let evidence: Evidence
    /// Multi Camera with Horizon Lock recorded 23 fps of 30 on iPhone 11 Pro, twice.
    public var allowsMultiCamHorizon = true
    /// MPCOMP1106: a Multi Photo merge needs its three shots within 50 ms. On iPhone 11 Pro all 34 measured takes,
    /// cool or hot, missed it (969 ms apart on 2026-11-06), so the merge never ran and the take stayed in the queue.
    public var composesMultiPhoto = true
    /// LUTLIVE1105: a look with bloom or halation blurs the frame first. nil means the same limit as any look.
    public var liveLUTMaxFrameRateWithGlow: Double?
    /// LUTPIXEL1111 (user: high-end phones only): a formula look is computed per pixel on the GPU while it records
    /// and on the viewfinder, instead of read from a 65³ table. iPhone 18 Pro and Pro Max only.
    public var gradesFormulaPerPixel = false
    /// REALTIME1116 (user: as live as performance allows, per device): a Multi Camera take with a look, HUD or
    /// layout finishes on its own right after Stop (live where the recorder could, otherwise in the queue) instead
    /// of asking "Finish?" (FINISH1105). On only where the encoder headroom was measured or is the same hardware.
    public var finishesMultiCameraWithoutAsking = false

    /// REALTIME1116: Voice Clear isolates the voice while the take records instead of after Stop. On every iPhone in
    /// this table and every newer one (all A13 or later; user decision 2026-11-17). iPhone 11 Pro: stop to saved
    /// 6.1-7.4 s -> 1.4-2.7 s, voice work about 24% of the audio's length, no silenced buffer, no extra video drops.
    public var isolatesVoiceLive = false

    /// CINEMA60FPS1122: highest frame rate a Video take draws the Light effect and the cinema techniques at.
    /// iPhone 11 Pro needs 17.5 to 26.5 ms a frame at 30 fps, so it stays at 30. iPhone 18 Pro Max at 4K60 took
    /// 9.1 to 9.5 ms with no frame undrawn or dropped (2026-11-22, 8 s takes). 60 on A16 and later
    /// (`DeviceFeatureTable.videoEffect60Models`).
    public var videoEffectMaxFrameRate: Double = 30

    /// NEXT1126 (user decision 2026-12-14): on A13 devices (iPhone 11 class), 4K30 Cinema exceeded
    /// the 33 ms frame budget (~60.8 ms/frame), so live Cinema video is capped at 1080p short side.
    public var cinemaVideoMaxShortSide: Int?

    public func allowsLiveLUT(frameRate: Double, hasGlow: Bool = false) -> Bool {
        let limit = hasGlow ? liveLUTMaxFrameRateWithGlow ?? liveLUTMaxFrameRate : liveLUTMaxFrameRate
        if limit == .infinity { return true }
        return frameRate > 0 && frameRate <= limit + 0.5
    }

    /// REALTIME1116 (user: every phone that grades looks live draws the Video GPS HUD live too, even if frames drop).
    /// Any other take keeps its clean original and gets a HUD copy after Stop, without asking.
    /// iPhone 11 Pro (2026-11-17, 3 x 60 s each, look + HUD): 4K30 lost about 4% of frames late, 4K60 about half,
    /// so its live HUD stops at 30 fps (`liveHUDMaxFrameRate`) and a 60 fps take gets its HUD copy after Stop.
    public var liveHUDMaxFrameRate: Double?

    public func drawsVideoHUDLive(frameRate: Double) -> Bool {
        guard allowsLiveLUT(frameRate: frameRate) else { return false }
        guard let limit = liveHUDMaxFrameRate else { return true }
        return frameRate <= limit + 0.5
    }

    static let off = DeviceFeatures(liveLUTMaxFrameRate: 0, composesPiPInRealtime: false, evidence: .unmeasured)
}

public enum DeviceFeatureTable {
    /// 4K60 needs about 16.7 ms a frame. On iPhone 11 Pro every look with bloom or halation lost 131 to 663 frames
    /// of about 3,660 at 4K60; every look without them lost 13 or fewer.
    private static let a13Live = DeviceFeatures(liveLUTMaxFrameRate: 60, composesPiPInRealtime: false, evidence: .measured,
                                                allowsMultiCamHorizon: false, composesMultiPhoto: false,
                                                liveLUTMaxFrameRateWithGlow: 30, cinemaVideoMaxShortSide: 1_080,
                                                liveHUDMaxFrameRate: 30)
    private static let upTo30 = DeviceFeatures(liveLUTMaxFrameRate: 30, composesPiPInRealtime: false, evidence: .newerThanMeasured)
    /// LIVECOMP1107 (user, 2026-11-07): Multi Camera composes while recording on iPhone 15 Pro and later. Only
    /// iPhone 18 Pro Max was measured; heat and lost frames on these are still to be checked.
    private static let upTo30Composing = DeviceFeatures(liveLUTMaxFrameRate: 30, composesPiPInRealtime: true,
                                                        evidence: .newerThanMeasured)
    private static let a20Pro = DeviceFeatures(liveLUTMaxFrameRate: .infinity, composesPiPInRealtime: true, evidence: .sameHardware,
                                               gradesFormulaPerPixel: true, finishesMultiCameraWithoutAsking: true)

    private static let rows: [(models: [String], features: DeviceFeatures)] = [
        // iPhone 11 Pro: a composite never started at any memory budget.
        (["iPhone12,3"], a13Live),
        (["iPhone12,1", "iPhone12,5"], DeviceFeatures(liveLUTMaxFrameRate: 60, composesPiPInRealtime: false, evidence: .sameHardware,
                                                      allowsMultiCamHorizon: false, composesMultiPhoto: false,
                                                      liveLUTMaxFrameRateWithGlow: 30, cinemaVideoMaxShortSide: 1_080)),
        // iPhone SE (2nd): the same chip with 3 GB, not measured.
        (["iPhone12,8"], DeviceFeatures(liveLUTMaxFrameRate: 0, composesPiPInRealtime: false, evidence: .unmeasured,
                                        allowsMultiCamHorizon: false, composesMultiPhoto: false,
                                        cinemaVideoMaxShortSide: 1_080)),
        // iPhone 12 to 15, SE (3rd).
        (["iPhone13,1", "iPhone13,2", "iPhone13,3", "iPhone13,4",
          "iPhone14,2", "iPhone14,3", "iPhone14,4", "iPhone14,5", "iPhone14,6", "iPhone14,7", "iPhone14,8",
          "iPhone15,2", "iPhone15,3", "iPhone15,4", "iPhone15,5"], upTo30),
        // iPhone 15 Pro, 15 Pro Max, 16 to 17, Air, 16e, 17e.
        (["iPhone16,1", "iPhone16,2",
          "iPhone17,1", "iPhone17,2", "iPhone17,3", "iPhone17,4", "iPhone17,5",
          "iPhone18,1", "iPhone18,2", "iPhone18,3", "iPhone18,4", "iPhone18,5"], upTo30Composing),
        // iPhone 18 Pro Max is sold under two identifiers; this one was measured.
        (["iPhone19,7"], DeviceFeatures(liveLUTMaxFrameRate: .infinity, composesPiPInRealtime: true, evidence: .measured,
                                        gradesFormulaPerPixel: true, finishesMultiCameraWithoutAsking: true)),
        (["iPhone19,2", "iPhone19,3"], a20Pro),
        // iPhone Duo: the chip of an 18 Pro in a foldable body that has not run any of this.
        (["iPhone19,4"], upTo30)
    ]

    /// UNLISTED1114 (owner decision 11/14): an iPhone that is not listed (a model newer than this table) grades live
    /// up to 30 fps like iPhone 12 to 17, so video looks and the video Light effect do not vanish on a new phone
    /// until an update. It does not compose Multi Camera while recording. Every iPad and anything else stays off.
    static let unlistedPhone = DeviceFeatures(liveLUTMaxFrameRate: 30, composesPiPInRealtime: false, evidence: .unmeasured)

    /// CINEMA60FPS1122 (user decision 2026-11-22: iPhone 14 Pro and later): A16 and newer draw the video Light effect
    /// and the cinema techniques at 60 fps. Only iPhone 18 Pro Max was measured; the others stand on chip class.
    /// A look at 60 fps still needs `liveLUTMaxFrameRate`, so on a 30 fps row the effect draws only with no look.
    static let videoEffect60Models: Set<String> = [
        "iPhone15,2", "iPhone15,3", "iPhone15,4", "iPhone15,5", "iPhone16,1", "iPhone16,2",
        "iPhone17,1", "iPhone17,2", "iPhone17,3", "iPhone17,4", "iPhone17,5",
        "iPhone18,1", "iPhone18,2", "iPhone18,3", "iPhone18,4", "iPhone18,5",
        "iPhone19,2", "iPhone19,3", "iPhone19,4", "iPhone19,7"
    ]

    public static func features(machineIdentifier: String) -> DeviceFeatures {
        let row = rows.first(where: { $0.models.contains(machineIdentifier) })?.features
        var features = row ?? (machineIdentifier.hasPrefix("iPhone") ? unlistedPhone : .off)
        // An iPhone newer than this table is newer than iPhone 14 Pro.
        if videoEffect60Models.contains(machineIdentifier) || (row == nil && machineIdentifier.hasPrefix("iPhone")) {
            features.videoEffectMaxFrameRate = 60
        }
        features.isolatesVoiceLive = machineIdentifier.hasPrefix("iPhone")   // REALTIME1116: A13 and later
        return features
    }
}
