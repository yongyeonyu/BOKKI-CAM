import CoreGraphics
import CoreImage
import Foundation
import Metal

/// CINEMA1122 (1): a Black Pro-Mist filter. Only the highlights above `threshold` are spread, wide and soft, so the
/// shadows keep their gradation: a pixel with no highlight near it comes out exactly as it went in. The spread
/// light is laid on like screen below 1 and added above it, so an HDR highlight is not clipped.
///
/// Not `CameraGlow`: `CameraGlow.diffusion` is a photo-only Core Image effect with its own caps; this one is a
/// Metal pass that runs on video frames too and has the real filter's three grades. They are not meant to be
/// stacked; a caller picks one of the two.
public struct CameraBlackProMist: Hashable, Sendable, Codable {
    /// The filter's grade: how strong its spread is.
    public enum Grade: String, Hashable, Sendable, Codable, CaseIterable {
        case eighth, quarter, half

        /// The weight of the spread light at intensity 1.
        public var gain: Double {
            switch self {
            case .eighth: 0.35
            case .quarter: 0.6
            case .half: 1.0
            }
        }
        /// The spread grows a little with the grade.
        var radiusScale: Double {
            switch self {
            case .eighth: 0.8
            case .quarter: 1.0
            case .half: 1.3
            }
        }
        /// The name on the filter: 1/8, 1/4, 1/2.
        public var title: String {
            switch self {
            case .eighth: "1/8"
            case .quarter: "1/4"
            case .half: "1/2"
            }
        }
    }

    public var grade: Grade
    /// Blur radius, a fraction of the short side.
    public var radius: Double
    /// Brightness (0…1) where spreading starts.
    public var threshold: Double
    /// Strength, 0…1. 0 is off.
    public var intensity: Double

    public static let ranges: [String: ClosedRange<Double>] = ["radius": 0.005...0.08, "threshold": 0.2...0.95, "intensity": 0...1]
    /// Off, with the values the effect uses once it is switched on.
    public static let off = CameraBlackProMist(grade: .quarter, radius: 0.02, threshold: 0.55, intensity: 0)

    public init(grade: Grade = .quarter, radius: Double = 0.02, threshold: Double = 0.55, intensity: Double = 0.6) {
        self.grade = grade
        self.radius = radius
        self.threshold = threshold
        self.intensity = intensity
    }

    private enum CodingKeys: String, CodingKey { case grade, radius, threshold, intensity }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Self.off
        grade = (try? c.decodeIfPresent(Grade.self, forKey: .grade)).flatMap { $0 } ?? d.grade
        radius = try c.decodeIfPresent(Double.self, forKey: .radius) ?? d.radius
        threshold = try c.decodeIfPresent(Double.self, forKey: .threshold) ?? d.threshold
        intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? d.intensity
    }

    public var normalized: CameraBlackProMist {
        let d = Self.off
        func hold(_ v: Double, _ key: String, _ fallback: Double) -> Double {
            CameraLightHold.clamp(v, Self.ranges[key]!, fallback: fallback)
        }
        return CameraBlackProMist(grade: grade, radius: hold(radius, "radius", d.radius),
                                  threshold: hold(threshold, "threshold", d.threshold),
                                  intensity: hold(intensity, "intensity", d.intensity))
    }

    public var isEmpty: Bool { normalized.intensity <= 0.001 }

    /// The picture with the mist. Stills and single frames; a take uses `CameraCinemaProcessor`.
    public func apply(to image: CIImage, canvas: CGRect) -> CIImage {
        CameraCinemaStack(blackProMist: self).apply(to: image, canvas: canvas)
    }

    func encode(run: CameraCinemaRun, source: MTLTexture, destination: MTLTexture, load: CameraCinemaLoad) -> Bool {
        let value = normalized
        let short = Double(min(run.width, run.height))
        let cap = max(load.radiusCap, 0.005)
        let sigma = max(1, min(value.radius * value.grade.radiusScale, cap) * short)
        let low = Float(value.threshold)
        guard let wide = run.blurLayer(of: source, mode: 1, low: low, high: low + 0.25, sigmaX: sigma, sigmaY: sigma),
              let tight = run.blurLayer(of: source, mode: 1, low: low, high: low + 0.25, sigmaX: sigma * 0.4, sigmaY: sigma * 0.4)
        else { return false }
        run.dispatch("cinemaMist", [source, tight, wide, destination], [Float(value.intensity * value.grade.gain)])
        run.release(tight)
        run.release(wide)
        return true
    }
}
