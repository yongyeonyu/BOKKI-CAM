import CoreGraphics
import CoreImage
import Foundation
import Metal

/// CINEMA1122 (7): a split diopter. A half lens in front of the camera lets two depths be sharp at once; here a dividing
/// line with an angle and a position keeps one side sharp and puts the other out of focus, with a feather band
/// where the blur grows from nothing to full (a light blur first, then the full one).
///
/// Not `CameraBokeh` (a depth-keyed background blur with discs): this blur is the plain Gaussian of the whole
/// picture on one side of a line, on a Metal pass that also runs on video frames. Angle 0 is a vertical line
/// (left and right), 90° a horizontal one (top and bottom), measured clockwise on the picture as seen.
public struct CameraSplitDiopter: Hashable, Sendable, Codable {
    /// Which side of the line is out of focus.
    public enum Side: String, Hashable, Sendable, Codable, CaseIterable {
        /// The side the line's normal points to (right of a vertical line, below a horizontal one).
        case far
        /// The other side.
        case near
    }

    /// Strength, 0…1. 0 is off.
    public var intensity: Double
    /// The line's angle in degrees, -90…90.
    public var angleDegrees: Double
    /// Where the line crosses the picture, 0…1 across the normal (0.5 = the middle).
    public var position: Double
    /// Feather band width, a fraction of the short side.
    public var feather: Double
    /// Blur radius on the soft side, a fraction of the short side.
    public var radius: Double
    public var blurredSide: Side

    public static let ranges: [String: ClosedRange<Double>] = [
        "intensity": 0...1, "angleDegrees": -90...90, "position": 0...1, "feather": 0.01...0.4, "radius": 0.004...0.06
    ]
    public static let off = CameraSplitDiopter(intensity: 0, angleDegrees: 0, position: 0.5, feather: 0.12, radius: 0.02,
                                               blurredSide: .far)

    public init(intensity: Double = 0.8, angleDegrees: Double = 0, position: Double = 0.5, feather: Double = 0.12,
                radius: Double = 0.02, blurredSide: Side = .far) {
        self.intensity = intensity
        self.angleDegrees = angleDegrees
        self.position = position
        self.feather = feather
        self.radius = radius
        self.blurredSide = blurredSide
    }

    private enum CodingKeys: String, CodingKey { case intensity, angleDegrees, position, feather, radius, blurredSide }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Self.off
        intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? d.intensity
        angleDegrees = try c.decodeIfPresent(Double.self, forKey: .angleDegrees) ?? d.angleDegrees
        position = try c.decodeIfPresent(Double.self, forKey: .position) ?? d.position
        feather = try c.decodeIfPresent(Double.self, forKey: .feather) ?? d.feather
        radius = try c.decodeIfPresent(Double.self, forKey: .radius) ?? d.radius
        blurredSide = (try? c.decodeIfPresent(Side.self, forKey: .blurredSide)).flatMap { $0 } ?? d.blurredSide
    }

    public var normalized: CameraSplitDiopter {
        let d = Self.off
        func hold(_ v: Double, _ key: String, _ fallback: Double) -> Double {
            CameraLightHold.clamp(v, Self.ranges[key]!, fallback: fallback)
        }
        return CameraSplitDiopter(
            intensity: hold(intensity, "intensity", d.intensity), angleDegrees: hold(angleDegrees, "angleDegrees", d.angleDegrees),
            position: hold(position, "position", d.position), feather: hold(feather, "feather", d.feather),
            radius: hold(radius, "radius", d.radius), blurredSide: blurredSide)
    }

    public var isEmpty: Bool { normalized.intensity <= 0.001 }

    public func apply(to image: CIImage, canvas: CGRect) -> CIImage {
        CameraCinemaStack(splitDiopter: self).apply(to: image, canvas: canvas)
    }

    func encode(run: CameraCinemaRun, source: MTLTexture, destination: MTLTexture, load: CameraCinemaLoad) -> Bool {
        let value = normalized
        let short = Double(min(run.width, run.height))
        let sigma = max(1, min(value.radius, max(load.radiusCap, 0.004)) * short)
        guard let heavy = run.blurLayer(of: source, mode: 0, low: 0, high: 0, sigmaX: sigma, sigmaY: sigma),
              let light = run.blurLayer(of: source, mode: 0, low: 0, high: 0, sigmaX: sigma * 0.3, sigmaY: sigma * 0.3)
        else { return false }
        let angle = value.angleDegrees * .pi / 180
        run.dispatch("cinemaDiopter", [source, light, heavy, destination], [
            Float(cos(angle)), Float(sin(angle)), Float(value.position), Float(max(1, value.feather * short)),
            Float(value.intensity), value.blurredSide == .far ? 1 : -1])
        run.release(light)
        run.release(heavy)
        return true
    }
}
