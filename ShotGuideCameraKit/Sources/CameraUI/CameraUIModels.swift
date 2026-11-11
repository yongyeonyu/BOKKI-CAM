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
    /// COMPGRID1112 (user): the golden ratio card with its spiral's eye toward one corner of the frame, in either
    /// orientation. `goldenRatio` is lower right.
    case goldenRatio
    case goldenRatioLowerLeft
    case goldenRatioUpperRight
    case goldenRatioUpperLeft
    /// One diagonal and the perpendiculars to it from the other two corners: falling (↘) or rising (↗).
    case goldenTriangle
    case goldenTriangleRising
    /// A 45° line from each corner (the diagonal method).
    case diagonalMethod
    /// Hambidge's armature: both diagonals, their reciprocals from each corner, and the lines through where the
    /// reciprocals meet the frame.
    case dynamicSymmetry
    /// GRIDADD1112 (user): lines at 0.382 and 0.618 of each side, closer to the centre than thirds.
    case phiGrid
    /// GRIDADD1112 (user): food guides. A plate circle in the middle for top-down shots, and three plates in a
    /// triangle (one main dish, two sides) for the rule of odds.
    case foodPlate
    case foodThreePlates
    /// GRIDADD1112 (user): where a social post will crop the frame, as a centred portrait rectangle.
    case crop4x5
    case crop9x16

    public var id: String { rawValue }

    /// The golden ratio card's four orientations, as the menu lists them.
    public static let goldenRatioFamily: [CameraGridPreset] = [.goldenRatio, .goldenRatioLowerLeft, .goldenRatioUpperRight,
                                                               .goldenRatioUpperLeft]
    public static let goldenTriangleFamily: [CameraGridPreset] = [.goldenTriangle, .goldenTriangleRising]
    public static let foodFamily: [CameraGridPreset] = [.foodPlate, .foodThreePlates]
    public static let socialCropFamily: [CameraGridPreset] = [.crop4x5, .crop9x16]
    /// The families, each one menu row whose choices open in their own list.
    public static let menuFamilies: [[CameraGridPreset]] = [goldenRatioFamily, goldenTriangleFamily, foodFamily,
                                                            socialCropFamily]
    /// The rows of the grid menu that pick a preset directly; the families each have a row of their own.
    public static let directMenuPresets: [CameraGridPreset] = [.thirds, .phiGrid, .fourByFour, .centerCross, .square,
                                                               .diagonalMethod, .dynamicSymmetry]

    /// Drawn as solid lines: guides made of curves and diagonals read badly dashed.
    public var drawsSolid: Bool {
        Self.goldenRatioFamily.contains(self) || Self.goldenTriangleFamily.contains(self)
            || self == .diagonalMethod || self == .dynamicSymmetry || Self.foodFamily.contains(self)
    }

    public var localizationKey: String {
        switch self {
        case .off: "camera.grid.off"
        case .thirds: "camera.grid.thirds"
        case .fourByFour: "camera.grid.fourByFour"
        case .centerCross: "camera.grid.centerCross"
        case .square: "camera.grid.square"
        case .goldenRatio, .goldenRatioLowerLeft, .goldenRatioUpperRight, .goldenRatioUpperLeft: "camera.grid.goldenRatio"
        case .goldenTriangle, .goldenTriangleRising: "camera.grid.goldenTriangle"
        case .diagonalMethod: "camera.grid.diagonalMethod"
        case .dynamicSymmetry: "camera.grid.dynamicSymmetry"
        case .phiGrid: "camera.grid.phiGrid"
        case .foodPlate, .foodThreePlates: "camera.grid.food"
        case .crop4x5, .crop9x16: "camera.grid.socialCrop"
        }
    }

    /// The choice inside a family's menu.
    public var orientationTitle: String {
        switch self {
        case .goldenRatio: "Spiral lower right"
        case .goldenRatioLowerLeft: "Spiral lower left"
        case .goldenRatioUpperRight: "Spiral upper right"
        case .goldenRatioUpperLeft: "Spiral upper left"
        case .goldenTriangle: "Diagonal ↘"
        case .goldenTriangleRising: "Diagonal ↗"
        case .foodPlate: "Plate, top down"
        case .foodThreePlates: "Three plates"
        case .crop4x5: "4:5 post"
        case .crop9x16: "9:16 story"
        default: ""
        }
    }

    public var symbolName: String {
        switch self {
        case .off: "square"
        case .thirds: "square.grid.3x3"
        case .fourByFour: "square.grid.4x3.fill"
        case .centerCross: "plus"
        case .square: "viewfinder"
        case .goldenRatio, .goldenRatioLowerLeft, .goldenRatioUpperRight, .goldenRatioUpperLeft: "rectangle.split.3x1"
        case .goldenTriangle, .goldenTriangleRising: "triangle"
        case .diagonalMethod: "xmark"
        case .dynamicSymmetry: "square.split.diagonal.2x2"
        case .phiGrid: "square.grid.3x3"
        case .foodPlate, .foodThreePlates: "circle"
        case .crop4x5, .crop9x16: "crop"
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
        case .phiGrid:
            let minor = (3 - sqrt(5.0)) / 2
            return lineSegments(fractions: [CGFloat(minor), CGFloat(1 - minor)])
        case .square:
            return [
                (CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0)),
                (CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1)),
                (CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)),
                (CGPoint(x: 0, y: 1), CGPoint(x: 0, y: 0))
            ]
        case .goldenRatio, .goldenRatioLowerLeft, .goldenRatioUpperRight, .goldenRatioUpperLeft,
             .goldenTriangle, .goldenTriangleRising, .diagonalMethod, .dynamicSymmetry,
             .foodPlate, .foodThreePlates, .crop4x5, .crop9x16:
            return segments(in: CGSize(width: 1, height: 1))
        }
    }

    public func segments(in size: CGSize) -> [(CGPoint, CGPoint)] {
        if Self.goldenRatioFamily.contains(self) {
            return orientedGoldenRatioSegments(in: size)
        }
        switch self {
        case .goldenTriangle, .goldenTriangleRising: return goldenTriangleSegments(in: size)
        case .diagonalMethod: return diagonalMethodSegments(in: size)
        case .dynamicSymmetry: return dynamicSymmetrySegments(in: size)
        case .foodPlate, .foodThreePlates: return foodSegments(in: size)
        case .crop4x5: return portraitCropSegments(widthOverHeight: 4.0 / 5.0, in: size)
        case .crop9x16: return portraitCropSegments(widthOverHeight: 9.0 / 16.0, in: size)
        default: break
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

    /// COMPGRID1112: the card flipped so the spiral's eye sits toward the chosen corner, whichever way the frame is held.
    private func orientedGoldenRatioSegments(in size: CGSize) -> [(CGPoint, CGPoint)] {
        let base = goldenRatioGuideSegments(in: size)
        // The unflipped card's eye: lower right in landscape, lower left in portrait.
        let eyeRight = size.width >= size.height
        let wantsRight = self == .goldenRatio || self == .goldenRatioUpperRight
        let wantsBottom = self == .goldenRatio || self == .goldenRatioLowerLeft
        let flipX = eyeRight != wantsRight, flipY = !wantsBottom
        func map(_ p: CGPoint) -> CGPoint {
            CGPoint(x: flipX ? size.width - p.x : p.x, y: flipY ? size.height - p.y : p.y)
        }
        return base.map { (map($0.0), map($0.1)) }
    }

    /// The foot of the perpendicular from `p` to the line through `a` and `b`.
    private static func foot(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGPoint {
        let d = CGPoint(x: b.x - a.x, y: b.y - a.y)
        let t = ((p.x - a.x) * d.x + (p.y - a.y) * d.y) / max(d.x * d.x + d.y * d.y, .ulpOfOne)
        return CGPoint(x: a.x + t * d.x, y: a.y + t * d.y)
    }

    /// From `p` along `direction` to where it leaves the frame.
    private static func ray(_ p: CGPoint, _ direction: CGPoint, in size: CGSize) -> CGPoint {
        var t = CGFloat.greatestFiniteMagnitude
        if direction.x > 0 { t = min(t, (size.width - p.x) / direction.x) }
        if direction.x < 0 { t = min(t, -p.x / direction.x) }
        if direction.y > 0 { t = min(t, (size.height - p.y) / direction.y) }
        if direction.y < 0 { t = min(t, -p.y / direction.y) }
        guard t.isFinite, t < .greatestFiniteMagnitude else { return p }
        return CGPoint(x: p.x + t * direction.x, y: p.y + t * direction.y)
    }

    /// One diagonal, and from each of the other two corners the perpendicular to it.
    private func goldenTriangleSegments(in size: CGSize) -> [(CGPoint, CGPoint)] {
        guard size.width > 0, size.height > 0 else { return [] }
        let tl = CGPoint.zero, tr = CGPoint(x: size.width, y: 0)
        let bl = CGPoint(x: 0, y: size.height), br = CGPoint(x: size.width, y: size.height)
        // y grows downward: ↘ runs top left to bottom right.
        let (a, b, others) = self == .goldenTriangle ? (tl, br, [tr, bl]) : (bl, tr, [tl, br])
        return [(a, b)] + others.map { ($0, Self.foot($0, a, b)) }
    }

    /// A 45° line from each corner, as far as the frame allows.
    private func diagonalMethodSegments(in size: CGSize) -> [(CGPoint, CGPoint)] {
        guard size.width > 0, size.height > 0 else { return [] }
        let corners: [(CGPoint, CGPoint)] = [
            (.zero, CGPoint(x: 1, y: 1)), (CGPoint(x: size.width, y: 0), CGPoint(x: -1, y: 1)),
            (CGPoint(x: 0, y: size.height), CGPoint(x: 1, y: -1)), (CGPoint(x: size.width, y: size.height), CGPoint(x: -1, y: -1))
        ]
        return corners.map { ($0.0, Self.ray($0.0, $0.1, in: size)) }
    }

    /// Both diagonals; from each corner the reciprocal (perpendicular to the diagonal it is not on) to the frame's edge;
    /// and the lines across the frame through where the reciprocals meet it.
    private func dynamicSymmetrySegments(in size: CGSize) -> [(CGPoint, CGPoint)] {
        guard size.width > 0, size.height > 0 else { return [] }
        let w = size.width, h = size.height
        let tl = CGPoint.zero, tr = CGPoint(x: w, y: 0), bl = CGPoint(x: 0, y: h), br = CGPoint(x: w, y: h)
        var result: [(CGPoint, CGPoint)] = [(tl, br), (tr, bl)]
        // A corner's reciprocal is perpendicular to the diagonal through its neighbours.
        let reciprocals: [(corner: CGPoint, diagonal: (CGPoint, CGPoint))] = [
            (tl, (tr, bl)), (br, (tr, bl)), (tr, (tl, br)), (bl, (tl, br))
        ]
        var crossings: [CGPoint] = []
        for item in reciprocals {
            let foot = Self.foot(item.corner, item.diagonal.0, item.diagonal.1)
            let end = Self.ray(item.corner, CGPoint(x: foot.x - item.corner.x, y: foot.y - item.corner.y), in: size)
            result.append((item.corner, end))
            crossings.append(end)
        }
        // Where a reciprocal meets the long sides, a line across the short way.
        for point in crossings {
            if w >= h, point.y <= 0.5 || point.y >= h - 0.5 {
                result.append((CGPoint(x: point.x, y: 0), CGPoint(x: point.x, y: h)))
            } else if h > w, point.x <= 0.5 || point.x >= w - 0.5 {
                result.append((CGPoint(x: 0, y: point.y), CGPoint(x: w, y: point.y)))
            }
        }
        return result
    }

    /// A circle drawn as short chords.
    private static func circle(center: CGPoint, radius: CGFloat, chords: Int = 48) -> [(CGPoint, CGPoint)] {
        let points = (0...chords).map { step -> CGPoint in
            let angle = CGFloat(step) / CGFloat(chords) * 2 * .pi
            return CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
        }
        return zip(points, points.dropFirst()).map { ($0, $1) }
    }

    /// Plate: a centred circle and a short cross at its middle. Three plates: a main plate on the lower-left third
    /// point and two smaller ones, all inside the frame in either orientation.
    private func foodSegments(in size: CGSize) -> [(CGPoint, CGPoint)] {
        guard size.width > 0, size.height > 0 else { return [] }
        let w = size.width, h = size.height, m = min(w, h)
        if self == .foodPlate {
            let center = CGPoint(x: w / 2, y: h / 2), tick = m * 0.04
            return Self.circle(center: center, radius: m * 0.36) + [
                (CGPoint(x: center.x - tick, y: center.y), CGPoint(x: center.x + tick, y: center.y)),
                (CGPoint(x: center.x, y: center.y - tick), CGPoint(x: center.x, y: center.y + tick))
            ]
        }
        return Self.circle(center: CGPoint(x: w / 3, y: h * 2 / 3), radius: m * 0.22)
            + Self.circle(center: CGPoint(x: w * 2 / 3, y: h / 3), radius: m * 0.13)
            + Self.circle(center: CGPoint(x: w * 0.74, y: h * 0.74), radius: m * 0.1)
    }

    /// The largest centred rectangle of a portrait aspect; only its sides inside the frame are drawn.
    private func portraitCropSegments(widthOverHeight ratio: CGFloat, in size: CGSize) -> [(CGPoint, CGPoint)] {
        guard size.width > 0, size.height > 0 else { return [] }
        let w = size.width, h = size.height
        if w / h > ratio {
            let cropWidth = h * ratio, x0 = (w - cropWidth) / 2
            return [(CGPoint(x: x0, y: 0), CGPoint(x: x0, y: h)),
                    (CGPoint(x: x0 + cropWidth, y: 0), CGPoint(x: x0 + cropWidth, y: h))]
        }
        let cropHeight = w / ratio, y0 = (h - cropHeight) / 2
        return [(CGPoint(x: 0, y: y0), CGPoint(x: w, y: y0)),
                (CGPoint(x: 0, y: y0 + cropHeight), CGPoint(x: w, y: y0 + cropHeight))]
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

            // Each quarter circle is centred on the square's corner that touches the remaining rectangle, so every
            // centre lies on the inner side of the curve and the arcs join tangent with no cusp (y grows downward).
            let center: CGPoint
            let startAngle: CGFloat
            let endAngle: CGFloat
            switch direction {
            case 0:
                center = CGPoint(x: square.maxX, y: square.maxY)
                startAngle = .pi
                endAngle = 3 * .pi / 2
            case 1:
                center = CGPoint(x: square.minX, y: square.maxY)
                startAngle = -.pi / 2
                endAngle = 0
            case 2:
                center = CGPoint(x: square.minX, y: square.minY)
                startAngle = 0
                endAngle = .pi / 2
            default:
                center = CGPoint(x: square.maxX, y: square.minY)
                startAngle = .pi / 2
                endAngle = .pi
            }

            // The arc lies inside its square; clamping keeps rounding (cos 3π/2 ≠ 0) from stepping past the frame edge.
            func arcPoint(_ angle: CGFloat) -> CGPoint {
                CGPoint(
                    x: min(max(center.x + square.width * cos(angle), square.minX), square.maxX),
                    y: min(max(center.y + square.width * sin(angle), square.minY), square.maxY)
                )
            }
            var previous = arcPoint(startAngle)
            for step in 1...arcSegmentCount {
                let progress = CGFloat(step) / CGFloat(arcSegmentCount)
                let next = arcPoint(startAngle + (endAngle - startAngle) * progress)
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
            return Self.evenSegments(dimension: resolvedDimension, in: size)
        }
    }

    /// The inner lines of an even `dimension` × `dimension` grid: each vertical, then its horizontal.
    static func evenSegments(dimension: Int, in size: CGSize) -> [(CGPoint, CGPoint)] {
        (1..<max(dimension, 1)).flatMap { index -> [(CGPoint, CGPoint)] in
            let fraction = CGFloat(index) / CGFloat(dimension)
            return [
                (CGPoint(x: fraction * size.width, y: 0), CGPoint(x: fraction * size.width, y: size.height)),
                (CGPoint(x: 0, y: fraction * size.height), CGPoint(x: size.width, y: fraction * size.height))
            ]
        }
    }
}

public struct CameraGridLayer: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let kind: CameraGridLayerKind
    public let strokeStyle: CameraOverlayStrokeStyle
    public let isVisible: Bool
    /// GRIDROT1112 (user): clockwise quarter turns from the portrait screen to the frame as the phone is held. The
    /// grid is laid out in that frame (so a spiral's corner or a diagonal's direction stays where the photo will
    /// show it) and turned back onto the screen. Not saved.
    public private(set) var uprightQuarterTurns = 0

    private enum CodingKeys: String, CodingKey { case id, kind, strokeStyle, isVisible }

    /// The same layer laid out for a phone turned by `degrees` (0 portrait, ±90 landscape, 180 upside down), the
    /// angle the controls rotate by to stay upright.
    public func upright(forContentRotationDegrees degrees: Double) -> CameraGridLayer {
        var copy = self
        let turns = Int((degrees / 90).rounded()) % 4
        copy.uprightQuarterTurns = turns < 0 ? turns + 4 : turns
        return copy
    }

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
            strokeStyle: CameraGridPreset.goldenRatioFamily.contains(preset) && strokeStyle == .defaultGrid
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

    /// GRIDNIGHT1112: the style the line is drawn with. Guides of curves and diagonals read badly dashed, so a
    /// solid preset on the default style is drawn solid on every preview, not only the single one.
    public var displayStrokeStyle: CameraOverlayStrokeStyle {
        guard case .preset(let preset) = kind, preset.drawsSolid, strokeStyle == .defaultGrid else { return strokeStyle }
        return CameraOverlayStrokeStyle(color: .gridWhite, lineWidth: strokeStyle.lineWidth, dash: [])
    }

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
        let w = size.width, h = size.height
        switch uprightQuarterTurns {
        case 1:
            // Clockwise: the held frame's (u, v) lands at (w - v, u).
            return kind.segments(in: CGSize(width: h, height: w)).map {
                (CGPoint(x: w - $0.0.y, y: $0.0.x), CGPoint(x: w - $0.1.y, y: $0.1.x))
            }
        case 2:
            return kind.segments(in: size).map {
                (CGPoint(x: w - $0.0.x, y: h - $0.0.y), CGPoint(x: w - $0.1.x, y: h - $0.1.y))
            }
        case 3:
            return kind.segments(in: CGSize(width: h, height: w)).map {
                (CGPoint(x: $0.0.y, y: h - $0.0.x), CGPoint(x: $0.1.y, y: h - $0.1.x))
            }
        default:
            return kind.segments(in: size)
        }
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
