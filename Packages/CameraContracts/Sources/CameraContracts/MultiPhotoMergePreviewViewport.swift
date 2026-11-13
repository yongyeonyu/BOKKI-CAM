import CoreGraphics
import Foundation

// MERGEZOOM1113: zoom and pan of the merge preview while the lens alignment panel is open, so the
// edge between the wide and the ultra-wide can be checked up close.
//
// "Content" is the rectangle the ultra-wide picture is drawn in at 1x (letterboxing removed). A content
// point is normalised to it, 0…1 from the top-left. Zooming keeps that rectangle's place on screen
// and shows a smaller part of the picture inside it:
//     screen = content.mid + (point - centre) * content.size * scale

public struct MultiPhotoMergePreviewViewport: Equatable, Sendable {
    public static let scaleRange: ClosedRange<Double> = 1...8

    public let scale: Double
    /// The content point shown in the middle.
    public let centerX: Double
    public let centerY: Double

    public static let identity = MultiPhotoMergePreviewViewport()

    /// The scale is kept in `scaleRange` and the centre where the picture still fills the content
    /// rectangle, so it can never be dragged away from it.
    public init(scale: Double = 1, centerX: Double = 0.5, centerY: Double = 0.5) {
        let clampedScale = scale.isFinite
            ? min(max(scale, Self.scaleRange.lowerBound), Self.scaleRange.upperBound)
            : 1
        let half = 0.5 / clampedScale
        func clamped(_ value: Double) -> Double {
            value.isFinite ? min(max(value, half), 1 - half) : 0.5
        }
        self.scale = clampedScale
        self.centerX = clamped(centerX)
        self.centerY = clamped(centerY)
    }

    public var isIdentity: Bool { self == .identity }

    /// Where a content point is on screen.
    public func screenPoint(forContentPoint point: CGPoint, content: CGRect) -> CGPoint {
        CGPoint(
            x: content.midX + (point.x - CGFloat(centerX)) * content.width * CGFloat(scale),
            y: content.midY + (point.y - CGFloat(centerY)) * content.height * CGFloat(scale)
        )
    }

    /// The content point under a screen point (outside 0…1 when the point is off the picture).
    public func contentPoint(forScreenPoint point: CGPoint, content: CGRect) -> CGPoint {
        guard content.width > 0, content.height > 0 else { return CGPoint(x: centerX, y: centerY) }
        return CGPoint(
            x: CGFloat(centerX) + (point.x - content.midX) / (content.width * CGFloat(scale)),
            y: CGFloat(centerY) + (point.y - content.midY) / (content.height * CGFloat(scale))
        )
    }

    /// Where a rectangle laid out at 1x (screen coordinates) is drawn now. Everything that belongs to
    /// the picture (the wide box, its outline, the grid) goes through this, so it moves as one.
    public func screenRect(forUnzoomedRect rect: CGRect, content: CGRect) -> CGRect {
        let factor = CGFloat(scale)
        let pivotX = content.minX + CGFloat(centerX) * content.width
        let pivotY = content.minY + CGFloat(centerY) * content.height
        return CGRect(
            x: content.midX + (rect.minX - pivotX) * factor,
            y: content.midY + (rect.minY - pivotY) * factor,
            width: rect.width * factor,
            height: rect.height * factor
        )
    }

    /// The part of a view laid out at 1x that the same view shows now, as a unit rectangle of the view
    /// (top-left origin). The renderer draws that part across the whole view.
    public func visibleUnitRect(ofView view: CGRect, content: CGRect) -> CGRect {
        guard view.width > 0, view.height > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        let factor = CGFloat(scale)
        let pivotX = content.minX + CGFloat(centerX) * content.width
        let pivotY = content.minY + CGFloat(centerY) * content.height
        // The 1x point drawn at the view's top-left corner.
        let originX = pivotX + (view.minX - content.midX) / factor
        let originY = pivotY + (view.minY - content.midY) / factor
        return CGRect(
            x: (originX - view.minX) / view.width,
            y: (originY - view.minY) / view.height,
            width: 1 / factor,
            height: 1 / factor
        )
    }

    /// The viewport at `scale` that shows `contentPoint` under `screenPoint` (as far as the limits allow).
    /// A pinch keeps the point that was under the fingers under them; a drag does the same at one scale.
    public static func placing(
        contentPoint: CGPoint,
        atScreenPoint screenPoint: CGPoint,
        scale: Double,
        content: CGRect
    ) -> MultiPhotoMergePreviewViewport {
        let clamped = MultiPhotoMergePreviewViewport(scale: scale).scale
        guard content.width > 0, content.height > 0 else { return MultiPhotoMergePreviewViewport(scale: clamped) }
        return MultiPhotoMergePreviewViewport(
            scale: clamped,
            centerX: Double(contentPoint.x - (screenPoint.x - content.midX) / (content.width * CGFloat(clamped))),
            centerY: Double(contentPoint.y - (screenPoint.y - content.midY) / (content.height * CGFloat(clamped)))
        )
    }

    /// "x,y" (0…1 each) as a content point; `nil` when it is not two numbers.
    public static func contentPoint(fromArgument text: String?) -> CGPoint? {
        guard let parts = text?.split(separator: ",", omittingEmptySubsequences: false), parts.count == 2,
              let x = Double(parts[0].trimmingCharacters(in: .whitespaces)),
              let y = Double(parts[1].trimmingCharacters(in: .whitespaces)),
              x.isFinite, y.isFinite else { return nil }
        return CGPoint(x: min(max(x, 0), 1), y: min(max(y, 0), 1))
    }
}
