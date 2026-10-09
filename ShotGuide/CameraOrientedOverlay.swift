import CameraUI
import SwiftUI

/// HUDLAN1009: rotate controls inside the image while the camera canvas remains fixed.
struct CameraOrientedOverlay<Content: View>: View {
    let bounds: CGRect
    let rotationDegrees: Double
    @ViewBuilder let content: (CGSize) -> Content

    var body: some View {
        let size = HUDLandscapeLayout.canvasSize(in: bounds.size, rotationDegrees: rotationDegrees)
        content(size)
            .frame(width: size.width, height: size.height)
            .rotationEffect(.degrees(rotationDegrees))
            .position(x: bounds.midX, y: bounds.midY)
    }
}

struct CameraLandscapeOverlayModifier: ViewModifier {
    let bounds: (CGSize) -> CGRect
    let rotationDegrees: Double

    @ViewBuilder func body(content: Content) -> some View {
        if HUDLandscapeLayout.isQuarterTurn(rotationDegrees) {
            // HUDLAN1009: preview and HUD frames include safe areas. Read this
            // canvas there too, rather than adding the controls' safe-top offset.
            GeometryReader { proxy in
                CameraOrientedOverlay(bounds: bounds(proxy.size), rotationDegrees: rotationDegrees) { _ in content }
            }
            .ignoresSafeArea()
        } else {
            content
        }
    }
}
