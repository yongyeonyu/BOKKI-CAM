/// Which photo rasters the sensor menu keeps on the main resolution page and
/// which it folds behind "More…".
///
/// The resolution page is a single scrollable list built from whatever the
/// sensor advertises through `supportedMaxPhotoDimensions`, and a current sensor
/// advertises a dozen or more rasters. Most of them are intermediate crop
/// variants a user never picks between, and they push the two or three choices
/// that actually matter off the first screen.
///
/// The split is an explicit list per mode and position, not a size threshold,
/// because on these sensors the largest raster is not the primary one: on the
/// back sensor 5712x4284 (24MP) is a secondary choice while 4032x3024 (12MP) is
/// the one users pick, so "keep the biggest ones on top" would put the wrong rows
/// there. A threshold also cannot express that the front sensor hides
/// 4032x2268 but keeps its 12MP raster.
///
/// A raster is compared by its two sides, so 1024x768 and 768x1024 are the same
/// entry — the sensor advertises one orientation and the label rotates it.
public enum PhotoResolutionMenuPolicy {
    public enum Mode: Sendable {
        case photo
        case portrait
        /// FIX26-1028 (#5, #7): the video modes fold their 4:3 intermediates too.
        case video
    }

    public enum Position: Sendable {
        case back
        case front
    }

    /// A raster identified by its sides, independent of orientation.
    public struct Raster: Hashable, Sendable {
        public let short: Int
        public let long: Int

        public init(width: Int, height: Int) {
            precondition(width > 0 && height > 0)
            self.short = min(width, height)
            self.long = max(width, height)
        }
    }

    /// True when the raster belongs behind "More…" for this mode and position.
    /// A raster outside the list — including one this device does not advertise —
    /// stays on the main page.
    public static func isMore(
        width: Int,
        height: Int,
        mode: Mode,
        position: Position
    ) -> Bool {
        guard width > 0, height > 0 else { return false }
        return moreRasters(mode: mode, position: position)
            .contains(Raster(width: width, height: height))
    }

    public static func moreRasters(mode: Mode, position: Position) -> Set<Raster> {
        switch (mode, position) {
        case (.photo, .back): return backPhoto
        case (.photo, .front): return frontPhoto
        case (.portrait, .back): return backPortrait
        case (.portrait, .front): return frontPortrait
        case (.video, .back): return backVideo
        case (.video, .front): return frontVideo
        }
    }

    /// 1944x2592 and 2448x3264 are listed even though the current back sensor
    /// does not advertise them; older sensors do, and the same fold applies.
    private static let backPhoto: Set<Raster> = [
        Raster(width: 768, height: 1_024),
        Raster(width: 1_080, height: 1_440),
        Raster(width: 1_188, height: 2_112),
        Raster(width: 1_512, height: 2_016),
        Raster(width: 1_944, height: 2_592),
        Raster(width: 2_448, height: 3_264),
        Raster(width: 2_376, height: 4_224),
        Raster(width: 4_284, height: 5_712)
    ]

    private static let frontPhoto: Set<Raster> = [
        Raster(width: 768, height: 1_024),
        Raster(width: 1_136, height: 2_016),
        Raster(width: 1_512, height: 2_016),
        Raster(width: 2_316, height: 3_088),
        Raster(width: 2_268, height: 4_032)
    ]

    private static let backPortrait: Set<Raster> = [
        Raster(width: 768, height: 1_024),
        Raster(width: 1_080, height: 1_440),
        Raster(width: 1_188, height: 2_112),
        Raster(width: 1_512, height: 2_016),
        Raster(width: 2_376, height: 4_224),
        Raster(width: 4_284, height: 5_712)
    ]

    /// Portrait keeps the same front list as photo.
    private static let frontPortrait = frontPhoto

    /// FIX26-1028 (#5): video keeps 16:9 and the two main 4:3 rasters on the first page.
    private static let backVideo: Set<Raster> = [
        Raster(width: 1_080, height: 1_440),
        Raster(width: 1_944, height: 2_592),
        Raster(width: 2_448, height: 3_264)
    ]

    /// FIX26-1028 (#7).
    private static let frontVideo: Set<Raster> = [
        Raster(width: 1_080, height: 1_440),
        Raster(width: 2_316, height: 3_088)
    ]
}
