import CoreGraphics
import CoreImage
import Foundation

/// STAR1114 (user: "a starlight effect too"): the cross-screen filter. Every strong point of light throws
/// short rays evenly around itself, so lamps become stars. Built with `CameraLightStreak`'s trails, one
/// set per ray, from brighter lights only (a lit wall should not grow rays).
public struct CameraStarlight: Equatable, Sendable, Codable {
    /// Rays per light: 4, 6 or 8.
    public var points: Int
    /// Turn of the whole star in degrees; 0 puts one ray to the right.
    public var angleDegrees: Double
    /// Ray length as a fraction of the picture's short side, 0…`maximumLength`.
    public var length: Double
    /// Brightness of the rays, 0…1.
    public var intensity: Double

    public static let allowedPoints = [4, 6, 8]
    public static let maximumLength = 0.6
    public static let `default` = CameraStarlight(points: 4, angleDegrees: 45, length: 0.18, intensity: 0.6)

    public init(points: Int, angleDegrees: Double, length: Double, intensity: Double) {
        self.points = points
        self.angleDegrees = angleDegrees
        self.length = length
        self.intensity = intensity
    }

    /// Values brought into range: the nearest allowed ray count, the angle wrapped to one step between rays.
    public var normalized: CameraStarlight {
        let count = Self.allowedPoints.min { abs($0 - points) < abs($1 - points) } ?? 4
        let step = 360 / Double(count)
        var angle = angleDegrees.isFinite ? angleDegrees.truncatingRemainder(dividingBy: step) : 0
        if angle < 0 { angle += step }
        return CameraStarlight(points: count, angleDegrees: angle,
                               length: length.isFinite ? min(max(length, 0), Self.maximumLength) : 0,
                               intensity: intensity.isFinite ? min(max(intensity, 0), 1) : 0)
    }

    public var isEmpty: Bool { normalized.length <= 0.001 || normalized.intensity <= 0.001 }

    /// The picture with its stars. `canvas` is the picture's frame; an unbounded one returns the picture as it is.
    public func apply(to image: CIImage, canvas: CGRect) -> CIImage {
        guard let plan = trailPlan else { return image }
        return CameraLightStreak.render(image, canvas: canvas, anglesDegrees: plan.anglesDegrees, length: plan.length,
                                        threshold: plan.threshold, gain: plan.gain, surroundCut: plan.surroundCut,
                                        surroundEase: plan.surroundEase)
    }

    /// What is drawn, as numbers; nil when nothing is. The video renderer draws from the same plan.
    public var trailPlan: CameraLightTrailPlan? {
        let value = normalized
        guard !value.isEmpty else { return nil }
        let step = 360 / Double(value.points)
        let angles = (0..<value.points).map { value.angleDegrees + Double($0) * step }
        return CameraLightTrailPlan(anglesDegrees: angles, length: value.length, threshold: 0.8,
                                    gain: value.intensity * 4.0, surroundCut: 12)
    }
}
