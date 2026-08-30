import CameraContracts
import CameraOverlayCore
import Foundation
import SwiftUI

public struct CameraFramingOverlay: View {
    private let gridPreset: CameraGridPreset
    private let overlayDocument: OverlayVectorDocument?
    private let levelEnabled: Bool
    private var levelAngle: Angle
    private var visibleAspectRatio: CGFloat?

    public init(
        gridPreset: CameraGridPreset = .off,
        overlayDocument: OverlayVectorDocument? = nil,
        levelEnabled: Bool,
        levelAngle: Angle = .zero,
        visibleAspectRatio: CGFloat? = nil
    ) {
        self.gridPreset = gridPreset
        self.overlayDocument = overlayDocument
        self.levelEnabled = levelEnabled
        self.levelAngle = levelAngle
        self.visibleAspectRatio = visibleAspectRatio
    }

    public init(gridEnabled: Bool, levelEnabled: Bool, levelAngle: Angle = .zero) {
        self.init(
            gridPreset: gridEnabled ? .thirds : .off,
            overlayDocument: nil,
            levelEnabled: levelEnabled,
            levelAngle: levelAngle
        )
    }

    public var body: some View {
        GeometryReader { proxy in
            let visibleRect = aspectFitRect(in: proxy.size)
            ZStack {
                if let overlayDocument, !overlayDocument.isEmpty {
                    vectorOverlay(overlayDocument, in: visibleRect)
                } else if gridPreset.isVisible {
                    grid(in: visibleRect)
                }
                if levelEnabled {
                    Capsule()
                        .fill(.yellow)
                        .frame(width: min(proxy.size.width * 0.34, 150), height: 2)
                        .rotationEffect(levelAngle)
                        .shadow(color: .black.opacity(0.48), radius: 2)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(localized(gridPreset.isVisible || overlayDocument?.isEmpty == false || levelEnabled
            ? "camera.accessibility.framingVisible"
            : "camera.accessibility.framingHidden"))
        .accessibilityValue(overlayDocument.map { "사용자 오버레이 경로 \($0.paths.count)개" } ?? "")
        .accessibilityIdentifier(CameraUIAccessibilityID.overlayGridPreview)
    }

    private func grid(in rect: CGRect) -> some View {
        Path { path in
            for (start, end) in gridPreset.segments(in: rect.size) {
                path.move(to: CGPoint(x: rect.minX + start.x, y: rect.minY + start.y))
                path.addLine(to: CGPoint(x: rect.minX + end.x, y: rect.minY + end.y))
            }
        }
        .stroke(.white.opacity(0.62), style: StrokeStyle(lineWidth: 1, dash: [5, 5]))
    }

    private func vectorOverlay(
        _ document: OverlayVectorDocument,
        in rect: CGRect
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
            for projectedPath in projected {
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
                context.stroke(
                    path,
                    with: .color(.yellow.opacity(0.88)),
                    style: StrokeStyle(
                        lineWidth: max(0.75, projectedPath.lineWidth),
                        lineCap: .round,
                        lineJoin: .round
                    )
                )
            }
        }
        .mask(Rectangle().path(in: rect))
    }

    private func aspectFitRect(in size: CGSize) -> CGRect {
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
