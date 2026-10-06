import Foundation

/// CRTDUA1005: tile the remaining camera area without changing the capture layout.
public enum DualPreviewTilingGeometry {
    public struct Frames: Equatable, Sendable {
        public let main: CGRect
        public let secondary: CGRect
    }

    public static func frames(
        in bounds: CGRect,
        mainFraction: CGFloat = 0.5,
        spacing: CGFloat = 0
    ) -> Frames {
        guard bounds.minX.isFinite, bounds.minY.isFinite,
              bounds.width.isFinite, bounds.height.isFinite,
              bounds.width > 0, bounds.height > 0 else {
            return Frames(main: .zero, secondary: .zero)
        }
        let fraction = mainFraction.isFinite ? min(0.9, max(0.1, mainFraction)) : 0.5
        let gap = spacing.isFinite ? min(max(0, spacing), min(bounds.width, bounds.height) / 8) : 0
        if bounds.width >= bounds.height {
            let main = CGRect(x: bounds.minX, y: bounds.minY,
                              width: (bounds.width - gap) * fraction, height: bounds.height)
            return Frames(main: main, secondary: CGRect(
                x: main.maxX + gap, y: bounds.minY,
                width: bounds.maxX - main.maxX - gap, height: bounds.height
            ))
        }
        let main = CGRect(x: bounds.minX, y: bounds.minY,
                          width: bounds.width, height: (bounds.height - gap) * fraction)
        return Frames(main: main, secondary: CGRect(
            x: bounds.minX, y: main.maxY + gap,
            width: bounds.width, height: bounds.maxY - main.maxY - gap
        ))
    }
}
