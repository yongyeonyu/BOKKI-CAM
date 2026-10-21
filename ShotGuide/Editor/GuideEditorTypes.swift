import Foundation

enum GuideEditorLayerKind: String, CaseIterable, Identifiable {
    case point, crosshair, line, circle, rectangle

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

extension GuideLayer {
    var editorKind: GuideEditorLayerKind {
        switch self {
        case .point: .point
        case .crosshair: .crosshair
        case .line: .line
        case .circle: .circle
        case .rectangle: .rectangle
        }
    }

    var editorTransform: GuideTransform {
        switch self {
        case let .point(_, value):
            return value.transform
        case let .crosshair(_, value):
            return value.transform
        case let .circle(_, value):
            return value.transform
        case let .rectangle(_, value):
            return value.transform
        case let .line(_, value):
            let dx = value.end.x - value.start.x
            let dy = value.end.y - value.start.y
            return .init(
                center: .init(x: (value.start.x + value.end.x) / 2, y: (value.start.y + value.end.y) / 2),
                size: .init(width: max(0.03, hypot(dx, dy)), height: 0.03),
                rotation: atan2(dy, dx)
            )
        }
    }

    var editorStyle: GuideStyle {
        switch self {
        case let .point(_, value): value.style
        case let .crosshair(_, value): value.style
        case let .line(_, value): value.style
        case let .circle(_, value): value.style
        case let .rectangle(_, value): value.style
        }
    }

    func replacing(transform: GuideTransform? = nil, style: GuideStyle? = nil) -> GuideLayer {
        // A style-only change must not rebuild a line from the 0.03-clamped editor transform.
        if transform == nil, case let .line(id, value) = self {
            return .line(id: id, value: .init(start: value.start, end: value.end, style: style ?? value.style))
        }
        let transform = transform ?? editorTransform
        let style = style ?? editorStyle
        switch self {
        case let .point(id, _):
            return .point(id: id, value: .init(transform: transform, style: style))
        case let .crosshair(id, _):
            return .crosshair(id: id, value: .init(transform: transform, style: style))
        case let .line(id, _):
            let halfLength = transform.size.width / 2
            let dx = cos(transform.rotation) * halfLength
            let dy = sin(transform.rotation) * halfLength
            return .line(
                id: id,
                value: .init(
                    start: .init(x: transform.center.x - dx, y: transform.center.y - dy),
                    end: .init(x: transform.center.x + dx, y: transform.center.y + dy),
                    style: style
                )
            )
        case let .circle(id, _):
            return .circle(id: id, value: .init(transform: transform, style: style))
        case let .rectangle(id, _):
            return .rectangle(id: id, value: .init(transform: transform, style: style))
        }
    }
}
