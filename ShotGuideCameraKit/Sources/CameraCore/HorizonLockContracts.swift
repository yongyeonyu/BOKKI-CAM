import Foundation

/// Per-frame horizon correction mode and the geometry policy it requires.
public enum HorizonLockMode: String, CaseIterable, Codable, Sendable {
    case off
    case lock360 = "360_lock"

    public static let level: Self = .lock360
    public static let full360: Self = .lock360

    /// Legacy persisted level values decode to the current unified lock.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw {
        case "level_15", "level_30", "level_60", "level_90":
            self = .lock360
        default:
            self = HorizonLockMode(rawValue: raw) ?? .off
        }
    }

    public var isEnabled: Bool { self != .off }

    /// Horizon Lock is orientation agnostic and does not re-reference by screen cardinal.
    public var usesOrientationReference: Bool {
        switch self {
        case .off, .lock360: false
        }
    }

    /// The unified lock follows full continuous roll instead of a bounded level angle.
    public var levelClampDegrees: Double? { nil }

    public var maximumCorrectionDegrees: Double {
        switch self {
        case .off: 0
        case .lock360: .infinity
        }
    }

    /// FIX26-1028 (#14, decided 2026-10-28: "no corner at any angle"): the crop covers the
    /// full quarter turn, so no roll ever exposes a corner. Beyond 90° the geometry repeats.
    public var fixedCropMaximumDegrees: Double {
        switch self {
        case .off: 0
        case .lock360: 90
        }
    }
}

/// Response shaping used by the Horizon Lock frame stabilizer.
public enum HorizonLockResponsiveness: String, CaseIterable, Codable, Sendable {
    case fast
    case medium
    case slow

    /// Output low-pass time constant in seconds.
    public var smoothingTau: Double {
        switch self {
        case .fast: 0.03
        case .medium: 0.06
        case .slow: 0.12
        }
    }

    /// Maximum applied-offset change per second as a fraction of source size.
    public var slewFractionPerSecond: Double {
        switch self {
        case .fast: 4.0
        case .medium: 2.5
        case .slow: 1.5
        }
    }
}

public struct HorizonLockOutputDimensions: Equatable, Sendable {
    public let width: Int
    public let height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    public var isValid: Bool { width > 0 && height > 0 }
}

public struct HorizonLockSupport: Equatable, Sendable {
    public let mode: HorizonLockMode
    public let isSupported: Bool
    public let reason: String?
    public let sourceWidth: Int
    public let sourceHeight: Int
    public let frameRate: Double
    /// HZFIX1029: the user's fixed leveling angle; nil keeps the mode's default crop.
    public var fixedCropMaximumDegrees: Double? = nil

    /// Horizon rendering is a fixed crop from the selected source dimensions.
    public var outputDimensions: HorizonLockOutputDimensions {
        let dimensions = HorizonLockGeometry.outputDimensions(
            width: sourceWidth,
            height: sourceHeight,
            maximumCorrectionDegrees: fixedCropMaximumDegrees ?? mode.fixedCropMaximumDegrees
        )
        return HorizonLockOutputDimensions(width: dimensions.width, height: dimensions.height)
    }

    public static func supported(
        mode: HorizonLockMode,
        width: Int = 0,
        height: Int = 0,
        frameRate: Double = 0
    ) -> Self {
        Self(
            mode: mode,
            isSupported: true,
            reason: nil,
            sourceWidth: width,
            sourceHeight: height,
            frameRate: frameRate
        )
    }

    public static func unsupported(_ mode: HorizonLockMode, reason: String) -> Self {
        Self(
            mode: mode,
            isSupported: false,
            reason: reason,
            sourceWidth: 0,
            sourceHeight: 0,
            frameRate: 0
        )
    }
}
