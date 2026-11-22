import Foundation

/// LOGFILM1122: how much of a look's finish the viewfinder draws. The recording is not part of
/// this: it keeps every effect, and a lower level never changes a frame that is saved.
public enum PreviewEffectLevel: Int, Comparable, CaseIterable, Codable, Sendable {
    /// The colour only: no glow, no grain.
    case colourOnly = 0
    /// Grain stays; halation, bloom and local tone (each a blur of the frame) are skipped.
    case withoutGlow = 1
    case full = 2

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    public var drawsGlow: Bool { self == .full }
    public var drawsGrain: Bool { self >= .withoutGlow }
}

/// LOGFILM1122: lowers the viewfinder's effects in steps when the phone is hot or the viewfinder
/// falls behind, and brings them back in steps once it keeps up. It holds values only; the preview
/// reports each frame and reads the level. `VideoFrameBindingPolicy` decides whether frames reach the
/// preview at all; this decides how much is drawn on the ones that do.
public struct PreviewEffectLoadGuard: Equatable, Sendable {
    /// Late or skipped viewfinder frames in a row before one step down.
    public static let dropsPerStep = 3
    /// On-time frames in a row before one step back up.
    public static let framesPerRecovery = 120

    public private(set) var level: PreviewEffectLevel = .full
    private var consecutiveDrops = 0
    private var consecutiveOnTime = 0

    public init() {}

    /// The most the heat allows: everything while nominal or fair, no glow when serious, colour only
    /// when critical.
    public static func ceiling(for thermalState: ProcessInfo.ThermalState) -> PreviewEffectLevel {
        switch thermalState {
        case .nominal, .fair: .full
        case .serious: .withoutGlow
        case .critical: .colourOnly
        @unknown default: .withoutGlow
        }
    }

    /// Call once per viewfinder frame. `dropped` is true when the frame was late or skipped because
    /// the one before it was still drawing. Returns the level to draw this frame with.
    @discardableResult
    public mutating func record(dropped: Bool, thermalState: ProcessInfo.ThermalState) -> PreviewEffectLevel {
        let ceiling = Self.ceiling(for: thermalState)
        if dropped {
            consecutiveOnTime = 0
            consecutiveDrops += 1
            if consecutiveDrops >= Self.dropsPerStep {
                consecutiveDrops = 0
                level = PreviewEffectLevel(rawValue: level.rawValue - 1) ?? .colourOnly
            }
        } else {
            consecutiveDrops = 0
            consecutiveOnTime += 1
            if consecutiveOnTime >= Self.framesPerRecovery {
                consecutiveOnTime = 0
                level = PreviewEffectLevel(rawValue: level.rawValue + 1) ?? .full
            }
        }
        // Heat lowers at once and is never waited out by frame counts.
        if level > ceiling {
            level = ceiling
            consecutiveOnTime = 0
        }
        return level
    }
}
