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
