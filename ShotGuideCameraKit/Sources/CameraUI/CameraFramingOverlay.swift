import CameraContracts
import CameraOverlayCore
import CoreGraphics
import Foundation
import SwiftUI

/// GRIDPLACE1112 (user): where the preview is actually drawn, in a named coordinate space shared with the layers above it.
/// The camera lays the preview out below its top bar, so a grid centred in the whole screen sat about 37 pt too low.
public struct CameraPreviewPlacement: Equatable, Sendable {
    public let frame: CGRect
    public let coordinateSpace: String

    public init(frame: CGRect, coordinateSpace: String) {
        self.frame = frame
        self.coordinateSpace = coordinateSpace
    }

    /// The preview's rectangle in the coordinates of the view `proxy` reads, with the grid's aspect fitted inside.
    public func localRect(in proxy: GeometryProxy, aspectRatio: CGFloat?) -> CGRect? {
        guard !frame.isEmpty else { return nil }
        let origin = proxy.frame(in: .named(coordinateSpace)).origin
        return CameraFramingOverlay.visibleRect(aspectRatio: aspectRatio,
                                                within: frame.offsetBy(dx: -origin.x, dy: -origin.y))
    }
}

/// OVLTAP1111 (user: a custom grid touched on the preview opens its editor, within a narrow range): a clear layer whose
/// hit area is only a thin band along the grid's lines, so every other touch passes through to the preview.
public struct CameraOverlayTapTarget: View {
    /// Half the band, in points, on each side of a line.
    public static let reach: CGFloat = 9

    private let document: OverlayVectorDocument
    private let visibleAspectRatio: CGFloat?
    private let placement: CameraPreviewPlacement?
    private let onTap: () -> Void

    public init(document: OverlayVectorDocument, visibleAspectRatio: CGFloat?, placement: CameraPreviewPlacement? = nil,
                onTap: @escaping () -> Void) {
        self.document = document
        self.visibleAspectRatio = visibleAspectRatio
        self.placement = placement
        self.onTap = onTap
    }

    public var body: some View {
        GeometryReader { proxy in
            let rect = placement?.localRect(in: proxy, aspectRatio: visibleAspectRatio)
                ?? CameraFramingOverlay.visibleRect(aspectRatio: visibleAspectRatio, in: proxy.size)
            let band = CameraFramingOverlay.projectedPaths(document, in: rect).reduce(into: Path()) { band, item in
                band.addPath(item.path.strokedPath(StrokeStyle(lineWidth: Self.reach * 2, lineCap: .round, lineJoin: .round)))
            }
            Color.clear
                .contentShape(band)
                .onTapGesture(perform: onTap)
                .accessibilityElement()
                .accessibilityLabel("Edit Overlay Grid")
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("shotguide.camera.overlayGrid.previewTapTarget")
        }
    }
}

public struct CameraFramingOverlay: View {
    public nonisolated static let overlayPhotoOpacity = 0.5

    private let gridPreset: CameraGridPreset
    private let overlayDocument: OverlayVectorDocument?
    private let overlayPhoto: CGImage?
    private let gridLayers: [CameraGridLayer]
    private let pathStrokeStyles: CameraOverlayPathStrokeOverrides
    private let usesLayerComposition: Bool
    private let levelEnabled: Bool
    private var levelAngle: Angle
    /// Level alignment stage for the bar tint: 0 = off (yellow), 1 = aligned
    /// (green, ≤2°), 2 = precise (blue, ≤0.5°). Defaults 0 so existing callers
    /// are unaffected.
    private var levelStage: Int
    private var visibleAspectRatio: CGFloat?
    /// GRIDPLACE1112: when set, the grid is drawn on the preview where it is, not centred in this view.
    private var placement: CameraPreviewPlacement?
    /// OVLPROP1112: draw the overlay at the proportions it was drawn in instead of stretching it to this frame.
    private var keepsOverlayProportions = false

    /// OVLPROP1112: the overlay keeps its own proportions, filling this frame and clipped at its edges.
    public func keepingOverlayProportions(_ keeps: Bool = true) -> CameraFramingOverlay {
        var copy = self
        copy.keepsOverlayProportions = keeps
        return copy
    }

    /// Overlays saved before their frame was recorded were drawn on the photo preview.
    public static let legacyOverlayAspectRatio: CGFloat = 3.0 / 4.0

    /// OVLPROP1112 (user): in a frame of another shape (a Multi Camera pane), an overlay is scaled evenly so a
    /// circle stays a circle. Like the camera's own crop of the same scene, it fills the frame around its centre
    /// and its edges past the frame are cut off.
    public static func proportionalOverlayRect(for document: OverlayVectorDocument, in rect: CGRect) -> CGRect {
        guard rect.width > 0, rect.height > 0 else { return rect }
        let source = document.aspectRatio.map { CGFloat($0) } ?? legacyOverlayAspectRatio
        let target = rect.width / rect.height
        if source > target {
            let width = rect.height * source
            return CGRect(x: rect.midX - width / 2, y: rect.minY, width: width, height: rect.height)
        }
        let height = rect.width / source
        return CGRect(x: rect.minX, y: rect.midY - height / 2, width: rect.width, height: height)
    }

    /// GRIDPLACE1112: the same overlay drawn on the preview's own rectangle.
    public func placed(on placement: CameraPreviewPlacement?) -> CameraFramingOverlay {
        var copy = self
        copy.placement = placement
        return copy
    }

    public init(
        gridPreset: CameraGridPreset = .off,
        overlayDocument: OverlayVectorDocument? = nil,
        overlayPhoto: CGImage? = nil,
        levelEnabled: Bool,
        levelAngle: Angle = .zero,
        levelStage: Int = 0,
        visibleAspectRatio: CGFloat? = nil
    ) {
        self.gridPreset = gridPreset
        self.overlayDocument = overlayDocument
        self.overlayPhoto = overlayPhoto
        self.gridLayers = []
        self.pathStrokeStyles = [:]
        self.usesLayerComposition = false
        self.levelEnabled = levelEnabled
        self.levelAngle = levelAngle
        self.levelStage = levelStage
        self.visibleAspectRatio = visibleAspectRatio
    }

    public init(
        gridLayers: [CameraGridLayer],
        overlayDocument: OverlayVectorDocument? = nil,
        overlayPhoto: CGImage? = nil,
        levelEnabled: Bool,
        levelAngle: Angle = .zero,
        levelStage: Int = 0,
        visibleAspectRatio: CGFloat? = nil,
        pathStrokeStyles: CameraOverlayPathStrokeOverrides = [:]
    ) {
        self.gridPreset = .off
        self.overlayDocument = overlayDocument
        self.overlayPhoto = overlayPhoto
        self.gridLayers = gridLayers
        self.pathStrokeStyles = pathStrokeStyles
        self.usesLayerComposition = true
        self.levelEnabled = levelEnabled
        self.levelAngle = levelAngle
        self.levelStage = levelStage
        self.visibleAspectRatio = visibleAspectRatio
    }

    public init(gridEnabled: Bool, levelEnabled: Bool, levelAngle: Angle = .zero) {
        self.init(
            gridPreset: gridEnabled ? .thirds : .off,
            overlayDocument: nil,
            overlayPhoto: nil,
            levelEnabled: levelEnabled,
            levelAngle: levelAngle
        )
    }

    public var body: some View {
        GeometryReader { proxy in
            let visibleRect = placement?.localRect(in: proxy, aspectRatio: visibleAspectRatio) ?? aspectFitRect(in: proxy.size)
            ZStack {
                if let overlayPhoto {
                    Image(decorative: overlayPhoto, scale: 1, orientation: .up)
                        .resizable()
                        .scaledToFit()
                        .frame(width: visibleRect.width, height: visibleRect.height)
                        .position(x: visibleRect.midX, y: visibleRect.midY)
                        .opacity(Self.overlayPhotoOpacity)
                }
                if usesLayerComposition {
                    if !visibleGridLayers.isEmpty {
                        composedGridLayers(in: visibleRect)
                    }
                    if let overlayDocument, !overlayDocument.isEmpty {
                        vectorOverlay(
                            overlayDocument,
                            in: visibleRect,
                            pathStrokeStyles: pathStrokeStyles
                        )
                    }
                } else if let overlayDocument, !overlayDocument.isEmpty {
                    vectorOverlay(overlayDocument, in: visibleRect)
                } else if gridPreset.isVisible {
                    grid(in: visibleRect)
                }
                if levelEnabled {
                    Capsule()
                        .fill(levelStage >= 2 ? Color.blue : (levelStage == 1 ? Color.green : Color.yellow))
                        .frame(width: min(proxy.size.width * 0.34, 150), height: 2)
                        .rotationEffect(levelAngle)
                        .shadow(color: .black.opacity(0.48), radius: 2)
                        .animation(.easeInOut(duration: 0.15), value: levelStage)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(localized(hasVisibleFraming
            ? "camera.accessibility.framingVisible"
            : "camera.accessibility.framingHidden"))
        .accessibilityValue(accessibilityValue)
        .accessibilityIdentifier(CameraUIAccessibilityID.overlayGridPreview)
    }

    private var visibleGridLayers: [CameraGridLayer] {
        gridLayers.filter(\.isRenderable)
    }

    private var hasVisibleFraming: Bool {
        if usesLayerComposition {
            return overlayPhoto != nil
                || !visibleGridLayers.isEmpty
                || overlayDocument?.isEmpty == false
                || levelEnabled
        }
        return overlayPhoto != nil
            || gridPreset.isVisible
            || overlayDocument?.isEmpty == false
            || levelEnabled
    }

    private var accessibilityValue: String {
        var values: [String] = []
        if usesLayerComposition, !visibleGridLayers.isEmpty {
            values.append("\(visibleGridLayers.count) grid layers")
        }
        if overlayPhoto != nil {
            values.append("50% overlay photo")
        }
        if let overlayDocument {
            values.append("\(overlayDocument.paths.count) custom overlay paths")
        }
        return values.joined(separator: ", ")
    }

    private func grid(in rect: CGRect) -> some View {
        Path { path in
            for (start, end) in gridPreset.segments(in: rect.size) {
                path.move(to: CGPoint(x: rect.minX + start.x, y: rect.minY + start.y))
                path.addLine(to: CGPoint(x: rect.minX + end.x, y: rect.minY + end.y))
            }
        }
        .stroke(
            .white.opacity(0.62),
            style: StrokeStyle(
                lineWidth: 1,
                lineCap: .round,
                lineJoin: .round,
                dash: gridPreset.drawsSolid ? [] : [5, 5]
            )
        )
    }

    private func composedGridLayers(in rect: CGRect) -> some View {
        Canvas { context, _ in
            for layer in visibleGridLayers {
                var path = Path()
                for (start, end) in layer.segments(in: rect.size) {
                    path.move(to: CGPoint(x: rect.minX + start.x, y: rect.minY + start.y))
                    path.addLine(to: CGPoint(x: rect.minX + end.x, y: rect.minY + end.y))
                }
                let layerStyle = goldenRatioStrokeStyle(for: layer)
                context.stroke(
                    path,
                    with: .color(layerStyle.color.swiftUIColor),
                    style: strokeStyle(layerStyle, fallbackLineWidth: 1)
                )
            }
        }
        .mask(Rectangle().path(in: rect))
    }

    private func goldenRatioStrokeStyle(for layer: CameraGridLayer) -> CameraOverlayStrokeStyle {
        guard case .preset(let preset) = layer.kind, preset.drawsSolid,
              layer.strokeStyle == .defaultGrid else {
            return layer.strokeStyle
        }
        return CameraOverlayStrokeStyle(
            color: .gridWhite,
            lineWidth: layer.strokeStyle.lineWidth,
            dash: []
        )
    }

    private func vectorOverlay(
        _ document: OverlayVectorDocument,
        in rect: CGRect,
        pathStrokeStyles: CameraOverlayPathStrokeOverrides = [:]
    ) -> some View {
        let drawRect = keepsOverlayProportions ? Self.proportionalOverlayRect(for: document, in: rect) : rect
        return Canvas { context, _ in
            for item in Self.projectedPaths(document, in: drawRect) {
                let sourcePath = document.paths[item.pathIndex]
                let style = pathStrokeStyles[item.pathIndex]
                    ?? CameraOverlayStrokeStyle(vectorPath: sourcePath)
                context.stroke(
                    item.path,
                    with: .color(style.color.swiftUIColor),
                    style: strokeStyle(style, fallbackLineWidth: item.lineWidth)
                )
            }
        }
        .mask(Rectangle().path(in: rect))
    }

    /// The document's renderable paths as drawn in `rect`, each with its index in the document.
    /// OVLTAP1111: the preview's tap target uses the same shapes, so a tap lands on the line that is drawn.
    public static func projectedPaths(_ document: OverlayVectorDocument, in rect: CGRect)
        -> [(pathIndex: Int, path: Path, lineWidth: Double)] {
        let projected = OverlayVectorProjector().project(
            document,
            in: OverlayProjectionRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
        )
        var result: [(pathIndex: Int, path: Path, lineWidth: Double)] = []
        var projectedIndex = 0
        for (pathIndex, sourcePath) in document.paths.enumerated() {
            guard sourcePath.isRenderable, projectedIndex < projected.count else { continue }
            let projectedPath = projected[projectedIndex]
            projectedIndex += 1
            var path = Path()
            guard let first = projectedPath.points.first else { continue }
            path.move(to: CGPoint(x: first.x, y: first.y))
            if projectedPath.kind == .cubicBezier, projectedPath.points.count >= 4 {
                path.addCurve(
                    to: CGPoint(x: projectedPath.points[3].x, y: projectedPath.points[3].y),
                    control1: CGPoint(x: projectedPath.points[1].x, y: projectedPath.points[1].y),
                    control2: CGPoint(x: projectedPath.points[2].x, y: projectedPath.points[2].y)
                )
            } else {
                for point in projectedPath.points.dropFirst() {
                    path.addLine(to: CGPoint(x: point.x, y: point.y))
                }
            }
            if projectedPath.closed { path.closeSubpath() }
            result.append((pathIndex, path, projectedPath.lineWidth))
        }
        return result
    }

    private func strokeStyle(
        _ style: CameraOverlayStrokeStyle,
        fallbackLineWidth: Double
    ) -> StrokeStyle {
        StrokeStyle(
            lineWidth: CGFloat(max(0.75, style.lineWidth ?? fallbackLineWidth)),
            lineCap: .round,
            lineJoin: .round,
            dash: style.dash.map { CGFloat($0) }
        )
    }

    private func aspectFitRect(in size: CGSize) -> CGRect {
        Self.visibleRect(aspectRatio: visibleAspectRatio, in: size)
    }

    /// OVLFIT1029: the rectangle the grid and overlay document are drawn into. The overlay
    /// editor maps its touches through the same rule, so a saved grid lands where it was drawn.
    /// GRIDPLACE1112: the same fit inside a given rectangle.
    public static func visibleRect(aspectRatio: CGFloat?, within frame: CGRect) -> CGRect {
        visibleRect(aspectRatio: aspectRatio, in: frame.size).offsetBy(dx: frame.minX, dy: frame.minY)
    }

    public static func visibleRect(aspectRatio visibleAspectRatio: CGFloat?, in size: CGSize) -> CGRect {
        guard let visibleAspectRatio,
              visibleAspectRatio.isFinite,
              visibleAspectRatio > 0,
              size.width > 0,
              size.height > 0 else {
            return CGRect(origin: .zero, size: size)
        }
        let containerRatio = size.width / size.height
        if visibleAspectRatio > containerRatio {
            let height = size.width / visibleAspectRatio
            return CGRect(x: 0, y: (size.height - height) / 2, width: size.width, height: height)
        }
        let width = size.height * visibleAspectRatio
        return CGRect(x: (size.width - width) / 2, y: 0, width: width, height: size.height)
    }

    private func localized(_ key: String) -> String {
        String(localized: String.LocalizationValue(key), bundle: .module)
    }
}

private extension CameraOverlayColor {
    var swiftUIColor: Color {
        Color(red: red, green: green, blue: blue, opacity: alpha)
    }
}
