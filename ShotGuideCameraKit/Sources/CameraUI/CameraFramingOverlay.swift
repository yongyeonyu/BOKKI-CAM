import CameraContracts
import CameraOverlayCore
import CoreGraphics
import Foundation
import SwiftUI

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
            let visibleRect = aspectFitRect(in: proxy.size)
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
                dash: gridPreset == .goldenRatio ? [] : [5, 5]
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
        guard case .preset(.goldenRatio) = layer.kind,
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
        Canvas { context, _ in
            let projected = OverlayVectorProjector().project(
                document,
                in: OverlayProjectionRect(
                    x: rect.minX,
                    y: rect.minY,
                    width: rect.width,
                    height: rect.height
                )
            )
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
                let style = pathStrokeStyles[pathIndex]
                    ?? CameraOverlayStrokeStyle(vectorPath: sourcePath)
                context.stroke(
                    path,
                    with: .color(style.color.swiftUIColor),
                    style: strokeStyle(style, fallbackLineWidth: projectedPath.lineWidth)
                )
            }
        }
        .mask(Rectangle().path(in: rect))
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
