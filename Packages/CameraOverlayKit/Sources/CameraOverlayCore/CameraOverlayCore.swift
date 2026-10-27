import CameraContracts
import Foundation

public struct NormalizedRect: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = min(max(0, x), 1)
        self.y = min(max(0, y), 1)
        self.width = min(max(0, width), 1 - self.x)
        self.height = min(max(0, height), 1 - self.y)
    }
}

public enum DualPreviewLayout: String, Codable, CaseIterable, Sendable {
    case pip
    case speaker
    case equalSplit
}

public struct DualPreviewFrames: Codable, Equatable, Sendable {
    public let main: NormalizedRect
    public let sub: NormalizedRect

    public init(main: NormalizedRect, sub: NormalizedRect) {
        self.main = main
        self.sub = sub
    }
}

public struct OverlayLayoutEngine: Sendable {
    public init() {}

    public func frames(for layout: DualPreviewLayout, subSize: (width: Double, height: Double) = (0.30, 0.22), subOrigin: (x: Double, y: Double) = (0.66, 0.05)) -> DualPreviewFrames {
        switch layout {
        case .pip:
            return DualPreviewFrames(
                main: NormalizedRect(x: 0, y: 0, width: 1, height: 1),
                sub: NormalizedRect(x: subOrigin.x, y: subOrigin.y, width: subSize.width, height: subSize.height)
            )
        case .speaker:
            return DualPreviewFrames(
                main: NormalizedRect(x: 0, y: 0, width: 0.70, height: 1),
                sub: NormalizedRect(x: 0.70, y: 0, width: 0.30, height: 1)
            )
        case .equalSplit:
            return DualPreviewFrames(
                main: NormalizedRect(x: 0, y: 0, width: 0.5, height: 1),
                sub: NormalizedRect(x: 0.5, y: 0, width: 0.5, height: 1)
            )
        }
    }
}

/// The prompt placement choices are intentionally independent from the camera
/// pane layout. They are persisted by the Creator screen only and are not a
/// video-rendering setting.
public enum CreatorPromptLayout: String, Codable, CaseIterable, Identifiable, Sendable {
    case top
    case bottom
    case side

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .top: "Prompt Top"
        case .bottom: "Prompt Bottom"
        case .side: "Prompt Side"
        }
    }
}

public struct CreatorPromptLayoutGeometry: Equatable, Sendable {
    public let prompt: NormalizedRect
    public let camera: NormalizedRect

    public init(prompt: NormalizedRect, camera: NormalizedRect) {
        self.prompt = prompt
        self.camera = camera
    }
}

/// Places the Creator prompt inside the area left after the camera controls,
/// menu, and keyboard have been removed by the caller.
public struct CreatorPromptLayoutEngine: Sendable {
    public init() {}

    public func geometry(
        for layout: CreatorPromptLayout,
        in available: NormalizedRect,
        physicalOrientation: CameraPhysicalOrientation = .portrait,
        contentRotationDegrees: Double = 0,
        promptFraction: Double = 0.35
    ) -> CreatorPromptLayoutGeometry {
        let fraction = promptFraction.isFinite ? min(0.6, max(0.2, promptFraction)) : 0.35
        // PRMBTM1002: bottom is relative to the viewer, even while the app's
        // interface stays portrait and only camera content rotates.
        if physicalOrientation == .landscapeLeft || physicalOrientation == .landscapeRight {
            let angle = (contentRotationDegrees.truncatingRemainder(dividingBy: 360) + 360)
                .truncatingRemainder(dividingBy: 360)
            switch angle {
            case 90:
                return CreatorPromptLayoutGeometry(
                    prompt: NormalizedRect(x: available.x, y: available.y,
                                           width: available.width * fraction, height: available.height),
                    camera: NormalizedRect(x: available.x + available.width * fraction, y: available.y,
                                           width: available.width * (1 - fraction), height: available.height)
                )
            case 270:
                return CreatorPromptLayoutGeometry(
                    prompt: NormalizedRect(x: available.x + available.width * (1 - fraction), y: available.y,
                                           width: available.width * fraction, height: available.height),
                    camera: NormalizedRect(x: available.x, y: available.y,
                                           width: available.width * (1 - fraction), height: available.height)
                )
            case 180:
                return geometry(for: .top, in: available, promptFraction: fraction)
            default:
                return geometry(for: .bottom, in: available, promptFraction: fraction)
            }
        }
        let prompt = promptRect(for: layout, in: available, promptFraction: fraction)
        let camera: NormalizedRect
        switch layout {
        case .top:
            camera = NormalizedRect(
                x: available.x,
                y: available.y + prompt.height,
                width: available.width,
                height: available.height - prompt.height
            )
        case .bottom:
            camera = NormalizedRect(
                x: available.x,
                y: available.y,
                width: available.width,
                height: available.height - prompt.height
            )
        case .side:
            camera = NormalizedRect(
                x: available.x,
                y: available.y,
                width: available.width - prompt.width,
                height: available.height
            )
        }
        return CreatorPromptLayoutGeometry(prompt: prompt, camera: camera)
    }

    public func promptRect(
        for layout: CreatorPromptLayout,
        in available: NormalizedRect,
        promptFraction: Double = 0.35
    ) -> NormalizedRect {
        let fraction = promptFraction.isFinite ? min(0.6, max(0.2, promptFraction)) : 0.35
        switch layout {
        case .top:
            return NormalizedRect(
                x: available.x,
                y: available.y,
                width: available.width,
                height: available.height * fraction
            )
        case .bottom:
            return NormalizedRect(
                x: available.x,
                y: available.y + available.height * (1 - fraction),
                width: available.width,
                height: available.height * fraction
            )
        case .side:
            return NormalizedRect(
                x: available.x + available.width * 0.60,
                y: available.y,
                width: available.width * 0.40,
                height: available.height
            )
        }
    }
}

public struct CropRect: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct AspectCropCalculator: Sendable {
    public init() {}

    public func centeredCrop(sourceWidth: Double, sourceHeight: Double, target: AspectRatio) -> CropRect {
        guard sourceWidth > 0, sourceHeight > 0 else { return CropRect(x: 0, y: 0, width: 0, height: 0) }
        let targetRatio: Double
        switch target {
        case .fourByThree: targetRatio = 4.0 / 3.0
        case .sixteenByNine: targetRatio = 16.0 / 9.0
        case .nineBySixteen: targetRatio = 9.0 / 16.0
        case .oneByOne: targetRatio = 1
        }
        let sourceRatio = sourceWidth / sourceHeight
        if sourceRatio > targetRatio {
            let width = sourceHeight * targetRatio
            return CropRect(x: (sourceWidth - width) / 2, y: 0, width: width, height: sourceHeight)
        }
        let height = sourceWidth / targetRatio
        return CropRect(x: 0, y: (sourceHeight - height) / 2, width: sourceWidth, height: height)
    }

    public func crop(
        sourceWidth: Double,
        sourceHeight: Double,
        target: AspectRatio,
        centerX: Double,
        centerY: Double
    ) -> CropRect {
        let centered = centeredCrop(
            sourceWidth: sourceWidth,
            sourceHeight: sourceHeight,
            target: target
        )
        guard centered.width > 0, centered.height > 0 else { return centered }
        let normalizedX = min(max(centerX, 0), 1)
        let normalizedY = min(max(centerY, 0), 1)
        return CropRect(
            x: min(max(sourceWidth * normalizedX - centered.width / 2, 0), sourceWidth - centered.width),
            y: min(max(sourceHeight * normalizedY - centered.height / 2, 0), sourceHeight - centered.height),
            width: centered.width,
            height: centered.height
        )
    }
}

public enum OverlayQuarterTurn: Int, Codable, CaseIterable, Sendable {
    case degrees0 = 0
    case degrees90 = 90
    case degrees180 = 180
    case degrees270 = 270
}

public struct OverlayProjectionRect: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x.isFinite ? x : 0
        self.y = y.isFinite ? y : 0
        self.width = max(0, width.isFinite ? width : 0)
        self.height = max(0, height.isFinite ? height : 0)
    }
}

public struct OverlayProjectedPoint: Equatable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public struct OverlayProjectedPath: Equatable, Sendable {
    public let points: [OverlayProjectedPoint]
    public let closed: Bool
    public let lineWidth: Double
    public let kind: OverlayVectorPathKind

    public init(
        points: [OverlayProjectedPoint],
        closed: Bool,
        lineWidth: Double,
        kind: OverlayVectorPathKind
    ) {
        self.points = points
        self.closed = closed
        self.lineWidth = lineWidth
        self.kind = kind
    }
}

/// Converts one upright, normalized overlay document into a concrete preview
/// pane. Capture services never receive the projected paths.
public struct OverlayVectorProjector: Sendable {
    public init() {}

    public func project(
        _ document: OverlayVectorDocument,
        in rect: OverlayProjectionRect,
        rotation: OverlayQuarterTurn = .degrees0,
        mirrored: Bool = false
    ) -> [OverlayProjectedPath] {
        document.paths.compactMap { path in
            guard path.isRenderable else { return nil }
            // OVLDRAW1027: a smooth closed path leaves here as its sampled outline, so every
            // renderer and the hit tester draw it as an ordinary closed polyline.
            let smooth = path.kind == .smoothClosed
            let points = smooth ? OverlaySmoothCurve.sampled(path.points) : path.points
            return OverlayProjectedPath(
                points: points.map {
                    let normalized = transform($0, rotation: rotation, mirrored: mirrored)
                    return OverlayProjectedPoint(
                        x: rect.x + normalized.x * rect.width,
                        y: rect.y + normalized.y * rect.height
                    )
                },
                closed: smooth || path.closed,
                lineWidth: path.lineWidth,
                kind: smooth ? .freehand : path.kind
            )
        }
    }

    public func transform(
        _ point: OverlayNormalizedPoint,
        rotation: OverlayQuarterTurn,
        mirrored: Bool
    ) -> OverlayNormalizedPoint {
        let rotated: OverlayNormalizedPoint
        switch rotation {
        case .degrees0:
            rotated = point
        case .degrees90:
            rotated = OverlayNormalizedPoint(x: 1 - point.y, y: point.x)
        case .degrees180:
            rotated = OverlayNormalizedPoint(x: 1 - point.x, y: 1 - point.y)
        case .degrees270:
            rotated = OverlayNormalizedPoint(x: point.y, y: 1 - point.x)
        }
        guard mirrored else { return rotated }
        return OverlayNormalizedPoint(x: 1 - rotated.x, y: rotated.y)
    }
}

public struct OverlayVectorHitTester: Sendable {
    public init() {}

    public func topmostPathIndex(
        in document: OverlayVectorDocument,
        at point: OverlayProjectedPoint,
        projectionRect: OverlayProjectionRect,
        tolerance: Double = 24
    ) -> Int? {
        let hitTolerance = max(0, tolerance.isFinite ? tolerance : 0)
        for index in document.paths.indices.reversed() {
            let sourcePath = document.paths[index]
            guard sourcePath.isRenderable,
                  let projectedPath = OverlayVectorProjector().project(
                    OverlayVectorDocument(paths: [sourcePath], version: document.version),
                    in: projectionRect
                  ).first else { continue }
            let strokeTolerance = hitTolerance + projectedPath.lineWidth / 2
            if minimumDistance(from: point, to: projectedPath) <= strokeTolerance {
                return index
            }
        }
        return nil
    }

    private func minimumDistance(
        from point: OverlayProjectedPoint,
        to path: OverlayProjectedPath
    ) -> Double {
        let points: [OverlayProjectedPoint]
        if path.kind == .cubicBezier, path.points.count >= 4 {
            points = sampledCubicBezier(path.points)
        } else {
            points = path.points
        }
        guard points.count >= 2 else { return .greatestFiniteMagnitude }

        var distance = zip(points, points.dropFirst()).reduce(Double.greatestFiniteMagnitude) {
            min($0, distanceFromPoint(point, toSegmentFrom: $1.0, to: $1.1))
        }
        if path.closed, let first = points.first, let last = points.last {
            distance = min(distance, distanceFromPoint(point, toSegmentFrom: last, to: first))
        }
        return distance
    }

    private func sampledCubicBezier(_ points: [OverlayProjectedPoint]) -> [OverlayProjectedPoint] {
        let start = points[0]
        let control1 = points[1]
        let control2 = points[2]
        let end = points[3]
        return (0...40).map { step in
            let t = Double(step) / 40
            let inverse = 1 - t
            return OverlayProjectedPoint(
                x: inverse * inverse * inverse * start.x
                    + 3 * inverse * inverse * t * control1.x
                    + 3 * inverse * t * t * control2.x
                    + t * t * t * end.x,
                y: inverse * inverse * inverse * start.y
                    + 3 * inverse * inverse * t * control1.y
                    + 3 * inverse * t * t * control2.y
                    + t * t * t * end.y
            )
        }
    }

    private func distanceFromPoint(
        _ point: OverlayProjectedPoint,
        toSegmentFrom start: OverlayProjectedPoint,
        to end: OverlayProjectedPoint
    ) -> Double {
        let segmentX = end.x - start.x
        let segmentY = end.y - start.y
        let lengthSquared = segmentX * segmentX + segmentY * segmentY
        guard lengthSquared > 0 else {
            return hypot(point.x - start.x, point.y - start.y)
        }
        let projection = ((point.x - start.x) * segmentX + (point.y - start.y) * segmentY)
            / lengthSquared
        let clamped = min(max(projection, 0), 1)
        let nearestX = start.x + clamped * segmentX
        let nearestY = start.y + clamped * segmentY
        return hypot(point.x - nearestX, point.y - nearestY)
    }
}
