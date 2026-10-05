import SwiftUI

/// A head-and-shoulders framing guide; it is never baked into the photo.
public struct PortraitCompositionGuide: View {
    private let contentRotationDegrees: Double

    public init(contentRotationDegrees: Double = 0) {
        self.contentRotationDegrees = contentRotationDegrees.isFinite
            ? contentRotationDegrees.truncatingRemainder(dividingBy: 360) : 0
    }

    public var body: some View {
        GeometryReader { geometry in
            // PORGRD1005: phone UI can stay portrait while the viewer holds it
            // sideways. Lay out in viewer space before rotating back into the
            // preview canvas, so a quarter turn cannot crop the shoulders.
            let isQuarterTurn = Int(abs(contentRotationDegrees.rounded())) % 180 == 90
            let viewerSize = isQuarterTurn
                ? CGSize(width: geometry.size.height, height: geometry.size.width)
                : geometry.size
            // Keep the original upright silhouette proportions when a wide
            // preview replaces a tall one; do not stretch the head sideways.
            let uprightSize = CGSize(width: min(viewerSize.width, viewerSize.height),
                                     height: max(viewerSize.width, viewerSize.height))
            let scale = min(viewerSize.width / max(uprightSize.width, 1),
                            viewerSize.height / max(uprightSize.height, 1))
            let size = CGSize(width: uprightSize.width * scale, height: uprightSize.height * scale)
            Path { path in
                let head = CGRect(x: size.width * 0.32, y: size.height * 0.16,
                                  width: size.width * 0.36, height: size.height * 0.30)
                path.addEllipse(in: head)
                path.move(to: CGPoint(x: size.width * 0.15, y: size.height * 0.75))
                path.addQuadCurve(to: CGPoint(x: size.width * 0.85, y: size.height * 0.75),
                                  control: CGPoint(x: size.width * 0.5, y: size.height * 0.28))
                path.move(to: CGPoint(x: size.width * 0.34, y: size.height * 0.29))
                path.addLine(to: CGPoint(x: size.width * 0.66, y: size.height * 0.29))
            }
            .stroke(.white.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [5, 5]))
            .shadow(color: .black.opacity(0.8), radius: 1)
            .frame(width: size.width, height: size.height)
            .rotationEffect(.degrees(contentRotationDegrees))
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .transaction { $0.animation = nil }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .accessibilityIdentifier("shotguide.portrait.guide.overlay")
    }
}
