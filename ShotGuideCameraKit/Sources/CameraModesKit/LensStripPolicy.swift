import CameraContracts

// LIBDEV1028B: the zoom strip under the preview (which numbers it shows, which lens a tap
// picks, which numbers lock while recording), as pure rules.
//
// These rules used to live in `CameraControlsView` and `CameraZoomPreset`, where only a phone
// could exercise them. The FIX26-1028 zoom strip bug (numbers changing with every tap) was a
// wrong answer from them. The view now passes plain lens values and the active device's
// presets, and draws what this policy returns. Number formatting stays in the view.

/// One lens on the current side, described without AVFoundation. Zooms are display zooms
/// (1.0 = wide).
public struct LensStripLens: Equatable, Sendable {
    public let id: String
    public let kind: CameraDeviceKind
    public let isVirtual: Bool
    /// The switch-over zoom of this lens (0.5 for an ultra wide).
    public let minimumZoom: Double
    public let maximumZoom: Double

    public init(id: String, kind: CameraDeviceKind, isVirtual: Bool, minimumZoom: Double, maximumZoom: Double = 1) {
        self.id = id
        self.kind = kind
        self.isVirtual = isVirtual
        self.minimumZoom = minimumZoom
        self.maximumZoom = maximumZoom
    }
}

public enum LensStripPolicy {
    /// A preset is shown as selected when the zoom is this close to it.
    public static let selectionTolerance = 0.06

    /// Video, the photo modes, and not front Portrait (which always runs on TrueDepth and
    /// offers only its own zoom range).
    public static func usesSideWideStrip(mode: CameraMode, isFront: Bool) -> Bool {
        (mode == .video || mode.isPhotoMode) && !(mode == .portrait && isFront)
    }

    /// The numbers on the strip.
    ///
    /// - Parameters:
    ///   - activePresets: the active device's own presets; used as-is outside the side-wide
    ///     strip modes, and as the base of the fallback list.
    ///   - sideLenses: the capability's lenses on the current side, virtual ones included.
    ///   - fallbackLenses: the discovered lenses on the current side, used when `sideLenses`
    ///     has no physical lens.
    public static func presets(
        mode: CameraMode,
        isFront: Bool,
        zoomFactor: Double,
        activePresets: [Double],
        sideLenses: [LensStripLens],
        fallbackLenses: [LensStripLens]
    ) -> [Double] {
        // FRPORT1029: front Portrait runs on TrueDepth, whose own presets (1/2/4/8) are digital
        // crops with no lens behind them; the strip shows 1x only.
        if mode == .portrait, isFront { return [1] }
        let existing = activePresets.isEmpty ? [zoomFactor] : activePresets
        guard usesSideWideStrip(mode: mode, isFront: isFront) else { return existing }
        let stable = stablePresets(
            physical: sideLenses.filter { !$0.isVirtual },
            maximumZoom: sideLenses.map(\.maximumZoom).max() ?? 1
        )
        let strip = stable.isEmpty
            ? mergingPhysicalLenses(existing, lenses: fallbackLenses.filter { !$0.isVirtual })
            : stable
        // NIGHT1123 (menu sweep, iPhone 11 Pro): back Portrait delivers depth, which caps the zoom
        // (2x there). 4x and 8x stayed on the strip and did nothing ("Limited"). Portrait keeps only the
        // numbers its active camera can reach.
        if mode == .portrait, let low = activePresets.min(), let reach = activePresets.max() {
            let reachable = strip.filter { $0 >= low - 0.01 && $0 <= reach + 0.01 }
            if !reachable.isEmpty { return reachable }
        }
        return strip
    }

    /// FIX26-1028 (zoom strip): the strip belongs to the camera side, not to the active lens.
    /// The active device's own presets shrank to [1, 2] on the pinned wide lens and to [4, 8]
    /// on the telephoto, so the numbers changed with every tap. This list is every physical
    /// lens's switch-over zoom plus the 1x/2x/4x/8x crops the best lens can reach.
    public static func stablePresets(physical: [LensStripLens], maximumZoom: Double) -> [Double] {
        let lenses = physical.filter { !$0.isVirtual }
        guard !lenses.isEmpty else { return [] }
        var factors = Set(lenses.map { rounded($0.minimumZoom) })
        for crop in [1.0, 2.0, 4.0, 8.0] where crop <= maximumZoom + 0.01 { factors.insert(crop) }
        return factors.sorted()
    }

    /// HZLENS0001: the device's presets with each physical lens's system switch-over zoom;
    /// below 1x only the ultra wide's own number is kept.
    public static func mergingPhysicalLenses(_ presets: [Double], lenses: [LensStripLens]) -> [Double] {
        let physical = lenses.filter { !$0.isVirtual }
        let ultraWide = physical.first { $0.kind == .ultraWide }
        let base = presets.filter { ultraWide == nil || $0 >= 1 }
        let systemFactors = physical.filter { $0.kind != .ultraWide }.map(\.minimumZoom)
            + (ultraWide.map { [$0.minimumZoom] } ?? [])
        return Set((base + systemFactors).map(rounded)).sorted()
    }

    /// The lens a tap on `preset` selects: the physical lens with the highest switch-over zoom
    /// at or below it (0.5 ultra wide, 1 and 2 wide, 4 and 8 telephoto). Nil keeps the lens.
    public static func lensID(
        forPreset preset: Double,
        mode: CameraMode,
        isFront: Bool,
        lenses: [LensStripLens]
    ) -> String? {
        guard usesSideWideStrip(mode: mode, isFront: isFront) else { return nil }
        return lenses
            .filter { !$0.isVirtual && $0.minimumZoom <= preset + 0.01 }
            .max { $0.minimumZoom < $1.minimumZoom }?
            .id
    }

    /// While recording, a preset that would switch to another physical lens is locked.
    public static func presetIsLockedWhileRecording(
        _ preset: Double,
        mode: CameraMode,
        currentLensID: String?,
        lenses: [LensStripLens]
    ) -> Bool {
        guard mode == .video || mode.isPhotoMode else { return false }
        return lenses.contains { !$0.isVirtual && $0.id != currentLensID && rounded($0.minimumZoom) == preset }
    }

    /// SNSMNU1028A: the zoom a lens chosen elsewhere (the sensor menu) lands on, so the strip
    /// highlights the number that selects the same lens. Choosing 4x Telephoto used to keep
    /// zoom 1: the strip lit 1x and the readback said "Limited".
    public static func zoom(forLens lens: LensStripLens) -> Double { rounded(lens.minimumZoom) }

    public static func isSelected(_ preset: Double, zoomFactor: Double) -> Bool {
        abs(zoomFactor - preset) < selectionTolerance
    }

    private static func rounded(_ value: Double) -> Double { (value * 10).rounded() / 10 }
}
