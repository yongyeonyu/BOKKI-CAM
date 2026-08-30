import CoreGraphics
import Foundation

public enum CameraGridPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case off
    case thirds
    case fourByFour
    case centerCross
    case square
    case goldenRatio

    public var id: String { rawValue }

    public var localizationKey: String {
        switch self {
        case .off: "camera.grid.off"
        case .thirds: "camera.grid.thirds"
        case .fourByFour: "camera.grid.fourByFour"
        case .centerCross: "camera.grid.centerCross"
        case .square: "camera.grid.square"
        case .goldenRatio: "camera.grid.goldenRatio"
        }
    }

    public var symbolName: String {
        switch self {
        case .off: "square"
        case .thirds: "square.grid.3x3"
        case .fourByFour: "square.grid.4x3.fill"
        case .centerCross: "plus"
        case .square: "viewfinder"
        case .goldenRatio: "rectangle.split.3x1"
        }
    }

    public var isVisible: Bool { self != .off }

    public var normalizedSegments: [(CGPoint, CGPoint)] {
        switch self {
        case .off:
            return []
        case .thirds:
            return lineSegments(fractions: [1.0 / 3.0, 2.0 / 3.0])
        case .fourByFour:
            return lineSegments(fractions: [0.25, 0.5, 0.75])
        case .centerCross:
            return lineSegments(fractions: [0.5])
        case .square:
            return [
                (CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0)),
                (CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1)),
                (CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)),
                (CGPoint(x: 0, y: 1), CGPoint(x: 0, y: 0))
            ]
        case .goldenRatio:
            let phi = 0.6180339887
            return lineSegments(fractions: [1 - phi, phi])
        }
    }

    public func segments(in size: CGSize) -> [(CGPoint, CGPoint)] {
        guard self != .square else {
            let side = min(size.width, size.height)
            let origin = CGPoint(
                x: (size.width - side) / 2,
                y: (size.height - side) / 2
            )
            return [
                (CGPoint(x: origin.x, y: origin.y), CGPoint(x: origin.x + side, y: origin.y)),
                (CGPoint(x: origin.x + side, y: origin.y), CGPoint(x: origin.x + side, y: origin.y + side)),
                (CGPoint(x: origin.x + side, y: origin.y + side), CGPoint(x: origin.x, y: origin.y + side)),
                (CGPoint(x: origin.x, y: origin.y + side), CGPoint(x: origin.x, y: origin.y))
            ]
        }
        return normalizedSegments.map { start, end in
            (
                CGPoint(x: start.x * size.width, y: start.y * size.height),
                CGPoint(x: end.x * size.width, y: end.y * size.height)
            )
        }
    }

    private func lineSegments(fractions: [CGFloat]) -> [(CGPoint, CGPoint)] {
        fractions.flatMap { fraction in
            [
                (CGPoint(x: fraction, y: 0), CGPoint(x: fraction, y: 1)),
                (CGPoint(x: 0, y: fraction), CGPoint(x: 1, y: fraction))
            ]
        }
    }
}

public enum CameraOverlayGridSlot: Int, CaseIterable, Identifiable, Codable, Sendable {
    case one = 1
    case two
    case three
    case four
    case five

    public var id: Int { rawValue }
    public var title: String { "오버레이 그리드 \(rawValue)" }
}

public struct CameraGridSelectionState: Equatable, Sendable {
    public let preset: CameraGridPreset
    public let overlaySlot: CameraOverlayGridSlot?

    public init(preset: CameraGridPreset, overlaySlot: CameraOverlayGridSlot?) {
        self.preset = preset
        self.overlaySlot = overlaySlot
    }
}

public enum CameraGridSelectionMigration {
    public static func resolve(
        overlaySlotRawValue: Int?,
        presetRawValue: String?,
        legacyEnabled: Bool?
    ) -> CameraGridSelectionState {
        if let overlaySlotRawValue,
           let slot = CameraOverlayGridSlot(rawValue: overlaySlotRawValue) {
            return CameraGridSelectionState(preset: .off, overlaySlot: slot)
        }
        if let presetRawValue,
           let preset = CameraGridPreset(rawValue: presetRawValue) {
            return CameraGridSelectionState(preset: preset, overlaySlot: nil)
        }
        return CameraGridSelectionState(
            preset: legacyEnabled == true ? .thirds : .off,
            overlaySlot: nil
        )
    }
}

public enum CameraUIControlMetrics {
    public static let modeItemWidth: CGFloat = 68
    public static let modeItemSpacing: CGFloat = 2
    public static let modeItemStride: CGFloat = modeItemWidth + modeItemSpacing
    public static let modeTextWidth: CGFloat = 56
    public static let modePillHeight: CGFloat = 34
    public static let modeItemHeight: CGFloat = 42
    public static let modePickerHeight: CGFloat = 48
    public static let photoShutterOuterDiameter: CGFloat = 82
    public static let photoShutterInnerDiameter: CGFloat = 68
    public static let videoShutterDiameter: CGFloat = 78

    public static func modePickerContentWidth(itemCount: Int) -> CGFloat {
        guard itemCount > 0 else { return modeItemWidth }
        return CGFloat(itemCount) * modeItemWidth
            + CGFloat(itemCount - 1) * modeItemSpacing
    }
}

public enum CameraUIAccessibilityID {
    public static let controls = "shotguide.camera.controls"
    public static let modePicker = "shotguide.camera.modePicker"
    public static let capture = "shotguide.capture"
    public static let captureModeLabel = "shotguide.camera.capture.modeLabel"
    public static let overlayGridPreview = "shotguide.camera.overlayGrid.preview"

    public static func modeButton(modeID: String) -> String {
        "shotguide.camera.mode.\(modeID)"
    }
}
