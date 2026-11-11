import SwiftUI

/// GRIDICON1112 (user): a grid menu row's icon is a small picture of that grid's own lines in a portrait frame,
/// so a guide (and the direction of a spiral or diagonal) can be read before it is chosen.
public struct CameraGridPresetThumbnail: View {
    public static let size = CGSize(width: 18, height: 24)

    private let segments: [(CGPoint, CGPoint)]
    private let selected: Bool

    public init(preset: CameraGridPreset, selected: Bool = false) {
        segments = preset.segments(in: Self.size)
        self.selected = selected
    }

    /// An N×N grid.
    public init(dimension: Int, selected: Bool = false) {
        segments = Self.nByNSegments(dimension: dimension, in: Self.size)
        self.selected = selected
    }

    public var body: some View {
        let color = selected ? Color.yellow : Color.white
        Canvas { context, _ in
            var path = Path()
            for (start, end) in segments {
                path.move(to: start)
                path.addLine(to: end)
            }
            context.clip(to: Path(roundedRect: CGRect(origin: .zero, size: Self.size), cornerRadius: 2.5))
            context.stroke(path, with: .color(color.opacity(0.9)), lineWidth: 1)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(color.opacity(selected ? 0.18 : 0), in: RoundedRectangle(cornerRadius: 2.5))
        .overlay(RoundedRectangle(cornerRadius: 2.5).stroke(color.opacity(selected ? 1 : 0.55), lineWidth: 1.2))
        .accessibilityHidden(true)
    }

    static func nByNSegments(dimension: Int, in size: CGSize) -> [(CGPoint, CGPoint)] {
        guard dimension > 1 else { return [] }
        return (1..<dimension).flatMap { index -> [(CGPoint, CGPoint)] in
            let f = CGFloat(index) / CGFloat(dimension)
            return [
                (CGPoint(x: f * size.width, y: 0), CGPoint(x: f * size.width, y: size.height)),
                (CGPoint(x: 0, y: f * size.height), CGPoint(x: size.width, y: f * size.height))
            ]
        }
    }
}
