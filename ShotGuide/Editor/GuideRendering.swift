import SwiftUI

extension GuideColor {
    var swiftUIColor: Color {
        Color(red: red, green: green, blue: blue, opacity: alpha)
    }
}

struct GuideLayerDrawing: View {
    let layer: GuideLayer

    var body: some View {
        let style = layer.editorStyle
        Group {
            switch layer.editorKind {
            case .point:
                Circle().fill(style.color.swiftUIColor)
            case .crosshair:
                CrosshairShape().stroke(style.color.swiftUIColor, lineWidth: max(1, style.lineWidth * 300))
            case .line:
                Rectangle().fill(style.color.swiftUIColor).frame(height: max(1, style.lineWidth * 300))
            case .circle:
                Circle().stroke(style.color.swiftUIColor, lineWidth: max(1, style.lineWidth * 300))
            case .rectangle:
                Rectangle().stroke(style.color.swiftUIColor, lineWidth: max(1, style.lineWidth * 300))
            }
        }
        .opacity(style.opacity)
    }
}

struct GuideOverlayView: View {
    let layers: [GuideLayer]

    var body: some View {
        GeometryReader { proxy in
            ForEach(layers) { layer in
                let transform = layer.editorTransform
                GuideLayerDrawing(layer: layer)
                    .frame(
                        width: max(12, transform.size.width * proxy.size.width),
                        height: max(12, transform.size.height * proxy.size.height)
                    )
                    .position(
                        x: transform.center.x * proxy.size.width,
                        y: transform.center.y * proxy.size.height
                    )
                    .rotationEffect(.radians(transform.rotation))
            }
        }
        .allowsHitTesting(false)
    }
}

struct CrosshairShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: .init(x: rect.midX, y: rect.minY))
        path.addLine(to: .init(x: rect.midX, y: rect.maxY))
        path.move(to: .init(x: rect.minX, y: rect.midY))
        path.addLine(to: .init(x: rect.maxX, y: rect.midY))
        return path
    }
}
