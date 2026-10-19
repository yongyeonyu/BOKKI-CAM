import CameraContracts
import CoreGraphics
import Foundation

public struct CameraOverlayColor: Codable, Equatable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = Self.clamp(red)
        self.green = Self.clamp(green)
        self.blue = Self.clamp(blue)
        self.alpha = Self.clamp(alpha)
    }

    public static let white = CameraOverlayColor(red: 1, green: 1, blue: 1)
    public static let gridWhite = CameraOverlayColor(red: 1, green: 1, blue: 1, alpha: 0.62)
    public static let pathYellow = CameraOverlayColor(red: 1, green: 1, blue: 0, alpha: 0.88)

    private static func clamp(_ value: Double) -> Double {
        min(max(value.isFinite ? value : 0, 0), 1)
    }
}

public struct CameraOverlayStrokeStyle: Codable, Equatable, Sendable {
    public let color: CameraOverlayColor
    public let lineWidth: Double?
    public let dash: [Double]

    public init(
        color: CameraOverlayColor,
        lineWidth: Double? = nil,
        dash: [Double] = []
    ) {
        self.color = color
        self.lineWidth = lineWidth.map { min(max($0.isFinite ? $0 : 0, 0), 100) }
        self.dash = dash.compactMap { value in
            guard value.isFinite, value > 0 else { return nil }
            return min(value, 100)
        }
    }

    public init(vectorPath: OverlayVectorPath) {
        self.init(
            color: CameraOverlayColor(
                red: vectorPath.strokeColor.red,
                green: vectorPath.strokeColor.green,
                blue: vectorPath.strokeColor.blue,
                alpha: vectorPath.strokeColor.alpha
            ),
            lineWidth: vectorPath.lineWidth,
            dash: vectorPath.dashPattern
        )
    }

    public static let defaultGrid = CameraOverlayStrokeStyle(
        color: .gridWhite,
        lineWidth: 1,
        dash: [5, 5]
    )

    public static let goldenRatioGuide = CameraOverlayStrokeStyle(
        color: .gridWhite,
        lineWidth: 1,
        dash: []
    )

    public static let defaultPath = CameraOverlayStrokeStyle(
        color: .pathYellow
    )
}

public typealias CameraOverlayPathStrokeOverrides = [Int: CameraOverlayStrokeStyle]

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
            return goldenRatioGuideSegments(in: CGSize(width: 1, height: 1))
        }
    }

    public func segments(in size: CGSize) -> [(CGPoint, CGPoint)] {
        if self == .goldenRatio {
            return goldenRatioGuideSegments(in: size)
        }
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

    /// Builds the familiar Golden Ratio Card without bundling an image asset.
    /// Repeatedly removing a square from a golden rectangle creates the divider
    /// lines; quarter-circle samples inside those squares form one continuous
    /// Fibonacci spiral. The outer card border is deliberately omitted.
    private func goldenRatioGuideSegments(in size: CGSize) -> [(CGPoint, CGPoint)] {
        guard size.width > 0, size.height > 0 else { return [] }

        let phi = CGFloat((1 + sqrt(5.0)) / 2)
        let isLandscape = size.width >= size.height
        func project(_ point: CGPoint) -> CGPoint {
            let normalizedX = point.x / phi
            if isLandscape {
                return CGPoint(
                    x: normalizedX * size.width,
                    y: point.y * size.height
                )
            }
            return CGPoint(
                x: (1 - point.y) * size.width,
                y: normalizedX * size.height
            )
        }

        var remaining = CGRect(x: 0, y: 0, width: phi, height: 1)
        var result: [(CGPoint, CGPoint)] = []
        let arcSegmentCount = 16

        for iteration in 0..<9 {
            let direction = iteration % 4
            let square: CGRect
            let divider: (CGPoint, CGPoint)

            switch direction {
            case 0:
                let side = remaining.height
                square = CGRect(x: remaining.minX, y: remaining.minY, width: side, height: side)
                divider = (
                    CGPoint(x: square.maxX, y: remaining.minY),
                    CGPoint(x: square.maxX, y: remaining.maxY)
                )
                remaining = CGRect(
                    x: square.maxX,
                    y: remaining.minY,
                    width: remaining.width - side,
                    height: remaining.height
                )
            case 1:
                let side = remaining.width
                square = CGRect(x: remaining.minX, y: remaining.minY, width: side, height: side)
                divider = (
                    CGPoint(x: remaining.minX, y: square.maxY),
                    CGPoint(x: remaining.maxX, y: square.maxY)
                )
                remaining = CGRect(
                    x: remaining.minX,
                    y: square.maxY,
                    width: remaining.width,
                    height: remaining.height - side
                )
            case 2:
                let side = remaining.height
                square = CGRect(
                    x: remaining.maxX - side,
                    y: remaining.minY,
                    width: side,
                    height: side
                )
                divider = (
                    CGPoint(x: square.minX, y: remaining.minY),
                    CGPoint(x: square.minX, y: remaining.maxY)
                )
                remaining = CGRect(
                    x: remaining.minX,
                    y: remaining.minY,
                    width: remaining.width - side,
                    height: remaining.height
                )
            default:
                let side = remaining.width
                square = CGRect(
                    x: remaining.minX,
                    y: remaining.maxY - side,
                    width: side,
                    height: side
                )
                divider = (
                    CGPoint(x: remaining.minX, y: square.minY),
                    CGPoint(x: remaining.maxX, y: square.minY)
                )
                remaining = CGRect(
                    x: remaining.minX,
                    y: remaining.minY,
                    width: remaining.width,
                    height: remaining.height - side
                )
            }

            result.append((project(divider.0), project(divider.1)))

            let center: CGPoint
            let startAngle: CGFloat
            let endAngle: CGFloat
            switch direction {
            case 0:
                center = CGPoint(x: square.minX, y: square.minY)
                startAngle = .pi / 2
                endAngle = 0
            case 1:
                center = CGPoint(x: square.maxX, y: square.minY)
                startAngle = .pi
                endAngle = .pi / 2
            case 2:
                center = CGPoint(x: square.maxX, y: square.maxY)
                startAngle = -.pi / 2
                endAngle = -.pi
            default:
                center = CGPoint(x: square.minX, y: square.maxY)
                startAngle = 0
                endAngle = -.pi / 2
            }

            var previous = CGPoint(
                x: center.x + square.width * cos(startAngle),
                y: center.y + square.width * sin(startAngle)
            )
            for step in 1...arcSegmentCount {
                let progress = CGFloat(step) / CGFloat(arcSegmentCount)
                let angle = startAngle + (endAngle - startAngle) * progress
                let next = CGPoint(
                    x: center.x + square.width * cos(angle),
                    y: center.y + square.width * sin(angle)
                )
                result.append((project(previous), project(next)))
                previous = next
            }
        }

        return result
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
    public var title: String { "Overlay grid \(rawValue)" }
}

public struct CameraGridSelectionState: Equatable, Sendable {
    public let preset: CameraGridPreset
    public let overlaySlot: CameraOverlayGridSlot?
    public let nByNDimension: Int?

    public init(
        preset: CameraGridPreset,
        overlaySlot: CameraOverlayGridSlot?,
        nByNDimension: Int? = nil
    ) {
        self.preset = preset
        self.overlaySlot = overlaySlot
        self.nByNDimension = nByNDimension
    }
}

public enum CameraGridSelectionMigration {
    public static func resolve(
        overlaySlotRawValue: Int?,
        presetRawValue: String?,
        legacyEnabled: Bool?,
        nByNDimension: Int? = nil
    ) -> CameraGridSelectionState {
        let overlaySlot = overlaySlotRawValue.flatMap(CameraOverlayGridSlot.init(rawValue:))
        let dynamicDimension: Int? = nByNDimension.flatMap { dimension -> Int? in
            guard dimension >= CameraGridLayerKind.minimumDimension else { return nil }
            return min(dimension, CameraGridLayerKind.maximumDimension)
        }
        let preset = presetRawValue.flatMap(CameraGridPreset.init(rawValue:))
            ?? (legacyEnabled == true ? .thirds : .off)
        return CameraGridSelectionState(
            preset: dynamicDimension == nil ? preset : .off,
            overlaySlot: overlaySlot,
            nByNDimension: dynamicDimension
        )
    }
}

public enum CameraGridLayerKind: Codable, Equatable, Sendable {
    case preset(CameraGridPreset)
    case nByN(Int)

    public static let minimumDimension = 5
    public static let maximumDimension = 32

    public var resolvedDimension: Int? {
        guard case let .nByN(dimension) = self else { return nil }
        return min(max(dimension, Self.minimumDimension), Self.maximumDimension)
    }

    public func segments(in size: CGSize) -> [(CGPoint, CGPoint)] {
        switch self {
        case let .preset(preset):
            return preset.segments(in: size)
        case let .nByN(dimension):
            let resolvedDimension = min(
                max(dimension, Self.minimumDimension),
                Self.maximumDimension
            )
            let fractions = (1..<resolvedDimension).map { CGFloat($0) / CGFloat(resolvedDimension) }
            return fractions.flatMap { fraction in
                [
                    (CGPoint(x: fraction * size.width, y: 0), CGPoint(x: fraction * size.width, y: size.height)),
                    (CGPoint(x: 0, y: fraction * size.height), CGPoint(x: size.width, y: fraction * size.height))
                ]
            }
        }
    }
}

public struct CameraGridLayer: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let kind: CameraGridLayerKind
    public let strokeStyle: CameraOverlayStrokeStyle
    public let isVisible: Bool

    public init(
        id: String = UUID().uuidString,
        kind: CameraGridLayerKind,
        strokeStyle: CameraOverlayStrokeStyle = .defaultGrid,
        isVisible: Bool = true
    ) {
        self.id = id
        self.kind = kind
        self.strokeStyle = strokeStyle
        self.isVisible = isVisible
    }

    public init(
        id: String = UUID().uuidString,
        preset: CameraGridPreset,
        strokeStyle: CameraOverlayStrokeStyle = .defaultGrid,
        isVisible: Bool = true
    ) {
        self.init(
            id: id,
            kind: .preset(preset),
            strokeStyle: preset == .goldenRatio && strokeStyle == .defaultGrid
                ? .goldenRatioGuide
                : strokeStyle,
            isVisible: isVisible
        )
    }

    public init(
        id: String = UUID().uuidString,
        dimension: Int,
        strokeStyle: CameraOverlayStrokeStyle = .defaultGrid,
        isVisible: Bool = true
    ) {
        self.init(
            id: id,
            kind: .nByN(dimension),
            strokeStyle: strokeStyle,
            isVisible: isVisible
        )
    }

    public var resolvedDimension: Int? { kind.resolvedDimension }

    public var isRenderable: Bool {
        guard isVisible else { return false }
        switch kind {
        case let .preset(preset):
            return preset.isVisible
        case .nByN:
            return true
        }
    }

    public func segments(in size: CGSize) -> [(CGPoint, CGPoint)] {
        kind.segments(in: size)
    }

    public static func nByN(
        _ dimension: Int,
        id: String = UUID().uuidString,
        strokeStyle: CameraOverlayStrokeStyle = .defaultGrid,
        isVisible: Bool = true
    ) -> CameraGridLayer {
        CameraGridLayer(
            id: id,
            dimension: dimension,
            strokeStyle: strokeStyle,
            isVisible: isVisible
        )
    }
}

public enum CameraUIControlMetrics {
    /// Shared gap for the capture rail. The mode rail and shutter affordances
    /// use the same value so their visual rhythm stays aligned.
    public static let captureRailGap: CGFloat = 2
    public static let modeItemWidth: CGFloat = 76
    public static let modeItemSpacing: CGFloat = 12
    public static let modeItemStride: CGFloat = modeItemWidth + modeItemSpacing
    public static let modeTextWidth: CGFloat = 56
    public static let modePillHeight: CGFloat = 34
    public static let modeItemHeight: CGFloat = 42
    public static let modePickerHeight: CGFloat = 48
    public static let modeTextToShutterGap: CGFloat = 4
    public static let resolutionRulerHeight: CGFloat = 24
    public static let resolutionRulerTickSpacing: CGFloat = 12
    public static let audioWidgetVisualMargin: CGFloat = 3
    public static let photoShutterOuterDiameter: CGFloat = 82
    public static let photoShutterInnerDiameter: CGFloat = 68
    public static let videoShutterDiameter: CGFloat = 78
    public static let topActionRowHeight: CGFloat = 38
    public static let topBarBottomSpacing: CGFloat = 22
    public static let topBarHeight = topActionRowHeight + topBarBottomSpacing
    public static let topBarContentHorizontalPadding: CGFloat = 8
    public static let topBarOuterMargin: CGFloat = 8
    // CRLAYT1006: mode/context menus and docked microphones share one top edge.
    public static let secondaryMenuTopPadding: CGFloat = 52
    public static let dockedPortraitAudioWidgetWidth: CGFloat = 42
    public static let secondaryMenuAudioLeadingInset = audioWidgetVisualMargin
        + dockedPortraitAudioWidgetWidth + topBarOuterMargin
    public static let trailingStatusItemSize: CGFloat = 38
    public static let trailingStatusSpacing: CGFloat = 6
    public static let trailingStatusHorizontalPadding: CGFloat = 8
    public static let bottomControlsHeight: CGFloat = 218
    // UIPAN1018A: taller panel so a mode's rows fit without scrolling on a phone.
    public static let expandedPanelMaximumHeight: CGFloat = 460
    public static let expandedPanelLandscapeMaximumHeight: CGFloat = 160
    public static let expandedPanelBottomSpacing: CGFloat = 10
    public static let bottomControlsCornerRadius: CGFloat = 42

    // CameraUI owns the bottom control geometry; feature flows must not reposition it.
    public static let sideControlVerticalOffset: CGFloat = -41
    public static let shutterVerticalOffset: CGFloat = -22
    public static let modePickerVerticalOffset: CGFloat = -53
    // Keep the capture rail within the safe edge while using the remaining bottom space.
    public static let bottomControlsVerticalOffset: CGFloat = 57

    public static func expandedPanelHeight(availableHeight: CGFloat) -> CGFloat {
        expandedPanelHeight(
            availableHeight: availableHeight,
            maximumHeight: expandedPanelMaximumHeight
        )
    }

    public static func expandedPanelHeight(
        availableWidth: CGFloat,
        availableHeight: CGFloat
    ) -> CGFloat {
        expandedPanelHeight(
            availableHeight: availableHeight,
            maximumHeight: availableWidth > availableHeight
                ? expandedPanelLandscapeMaximumHeight
                : expandedPanelMaximumHeight
        )
    }

    private static func expandedPanelHeight(
        availableHeight: CGFloat,
        maximumHeight: CGFloat
    ) -> CGFloat {
        min(
            maximumHeight,
            max(
                0,
                availableHeight
                    - topBarHeight
                    - bottomControlsHeight
                    - expandedPanelBottomSpacing
            )
        )
    }

    public static func modePickerContentWidth(itemCount: Int) -> CGFloat {
        guard itemCount > 0 else { return modeItemWidth }
        return CGFloat(itemCount) * modeItemWidth
            + CGFloat(itemCount - 1) * modeItemSpacing
    }
}

public struct CameraUILayoutSnapshot: Equatable, Sendable {
    public let previewTop: CGFloat
    public let contextBarTop: CGFloat
    public let multiCameraBarTop: CGFloat
    public let bottomControlsTop: CGFloat

    public init(
        size: CGSize,
        safeTop: CGFloat,
        safeBottom: CGFloat,
        keyboardHeight: CGFloat = 0,
        bottomControlsHeight: CGFloat = CameraUIControlMetrics.bottomControlsHeight
    ) {
        let portrait = size.height >= size.width
        let resolvedBottom = max(safeBottom, keyboardHeight)
        contextBarTop = safeTop + (portrait ? 66 : 32)
        previewTop = contextBarTop + (portrait ? 52 : 50)
        multiCameraBarTop = safeTop + (portrait ? 88 : 32)
        bottomControlsTop = max(
            previewTop,
            size.height - resolvedBottom - bottomControlsHeight
        )
    }
}

public enum CameraUIAccessibilityID {
    public static let controls = "shotguide.camera.controls"
    public static let modePicker = "shotguide.camera.modePicker"
    public static let capture = "shotguide.capture"
    public static let photoDuringRecording = "shotguide.capture.photoDuringRecording"
    public static let captureModeLabel = "shotguide.camera.capture.modeLabel"
    public static let expandedPanel = "shotguide.camera.expandedPanel"
    public static let overlayGridPreview = "shotguide.camera.overlayGrid.preview"

    public static func modeButton(modeID: String) -> String {
        "shotguide.camera.mode.\(modeID)"
    }
}
