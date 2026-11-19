import CoreGraphics
import Foundation
import CameraContracts

/// BUBHAP1003: the level drawing and haptics use the same displayed coordinates.
public enum BubbleLevelProjection {
    /// LEVELWIDE1120: the bubble reaches the edge of its frame at this tilt. 22.5° is 1.5 times the earlier 15°;
    /// the frame is drawn 1.5 times larger as well, so the movement per degree stays the same and the range grows.
    public static let fullScaleGravity = sin(22.5 * .pi / 180)

    public static func offset(
        bubbleX: Double, bubbleY: Double, gravity: SIMD3<Double>,
        physicalOrientation: CameraPhysicalOrientation? = nil,
        contentRotationDegrees: Double = 0
    ) -> CGPoint {
        guard contentRotationDegrees.isFinite else { return CGPoint(x: Double.nan, y: Double.nan) }
        let horizontal: Double
        let vertical: Double
        if let physicalOrientation {
            guard gravity.x.isFinite, gravity.y.isFinite, gravity.z.isFinite else {
                return CGPoint(x: Double.nan, y: Double.nan)
            }
            let projection = hypot(gravity.x, gravity.y)
            if projection < 0.25 { horizontal = 0 }
            else {
                switch physicalOrientation {
                case .portrait: horizontal = gravity.x / projection
                case .portraitUpsideDown: horizontal = -gravity.x / projection
                case .landscapeLeft: horizontal = -gravity.y / projection
                case .landscapeRight: horizontal = gravity.y / projection
                }
            }
            vertical = gravity.z
        } else {
            guard bubbleX.isFinite, bubbleY.isFinite else { return CGPoint(x: Double.nan, y: Double.nan) }
            horizontal = bubbleX
            vertical = bubbleY
        }
        let x = min(1, max(-1, horizontal / fullScaleGravity))
        let y = min(1, max(-1, vertical / fullScaleGravity))
        let angle = contentRotationDegrees * .pi / 180
        return CGPoint(x: x * cos(angle) - y * sin(angle),
                       y: x * sin(angle) + y * cos(angle))
    }
}
