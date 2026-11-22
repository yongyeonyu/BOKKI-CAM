import CoreGraphics
import CoreImage
import Foundation
import Metal

/// CINEMA1122 (2): film halation. Light from a bright area passes through the film base, bounces off the
/// pressure plate and exposes the emulsion again beside the highlight: a red-orange rim around bright edges.
/// Worked out in linear light (the picture is decoded in the kernel), with the highlight's own core spared so it
/// shows as a rim and not as a veil.
///
/// Relation to `CameraLUTFinish.halation`: that one is part of a look (a fixed 0.75 threshold and radius, in the
/// picture's own encoding, scaled by the look's amount). This one is the user's effect, with its own threshold,
/// radius and the colour of two stocks. A look that already has halation and a picture with this effect on get
/// both; `CameraLUTFinish.softened(halationBy:)` with `CameraHalation.finishHalationFactor` lowers the look's share
/// so the two do not add up.
public struct CameraHalation: Hashable, Sendable, Codable {
    /// Whose halation: it sets the colour and how tight the rim is.
    public enum Stock: String, Hashable, Sendable, Codable, CaseIterable {
        /// Kodak Vision / 2383 print: broad, orange-red.
        case kodak2383
        /// CineStill 800T (no remjet layer): strong, tight, red.
        case cineStill800T

        public var title: String {
            switch self {
            case .kodak2383: "Kodak 2383"
            case .cineStill800T: "CineStill 800T"
            }
        }
        /// Weights of red, green and blue in the rim.
        var tint: (Double, Double, Double) {
            switch self {
            case .kodak2383: (1.0, 0.38, 0.06)
            case .cineStill800T: (1.0, 0.16, 0.03)
            }
        }
        var gain: Double {
            switch self {
            case .kodak2383: 1.1
            case .cineStill800T: 1.9
            }
        }
        var radiusScale: Double {
            switch self {
            case .kodak2383: 1.0
            case .cineStill800T: 0.7
            }
        }
    }

    public var stock: Stock
    /// Linear brightness (0…1) where a highlight starts to bleed.
    public var threshold: Double
    /// Blur radius, a fraction of the short side.
    public var radius: Double
    /// Strength, 0…1. 0 is off.
    public var intensity: Double

    public static let ranges: [String: ClosedRange<Double>] = ["threshold": 0.1...1, "radius": 0.004...0.06, "intensity": 0...1]
    public static let off = CameraHalation(stock: .kodak2383, threshold: 0.6, radius: 0.02, intensity: 0)

    public init(stock: Stock = .kodak2383, threshold: Double = 0.6, radius: Double = 0.02, intensity: Double = 0.6) {
        self.stock = stock
        self.threshold = threshold
        self.radius = radius
        self.intensity = intensity
    }

    private enum CodingKeys: String, CodingKey { case stock, threshold, radius, intensity }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Self.off
        stock = (try? c.decodeIfPresent(Stock.self, forKey: .stock)).flatMap { $0 } ?? d.stock
        threshold = try c.decodeIfPresent(Double.self, forKey: .threshold) ?? d.threshold
        radius = try c.decodeIfPresent(Double.self, forKey: .radius) ?? d.radius
        intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? d.intensity
    }

    public var normalized: CameraHalation {
        let d = Self.off
        func hold(_ v: Double, _ key: String, _ fallback: Double) -> Double {
            CameraLightHold.clamp(v, Self.ranges[key]!, fallback: fallback)
        }
        return CameraHalation(stock: stock, threshold: hold(threshold, "threshold", d.threshold),
                              radius: hold(radius, "radius", d.radius), intensity: hold(intensity, "intensity", d.intensity))
    }

    public var isEmpty: Bool { normalized.intensity <= 0.001 }

    /// The share of a look's own halation to keep when this effect is on: 1 with it off, 0.25 at full strength.
    public var finishHalationFactor: Double { 1 - 0.75 * normalized.intensity }

    public func apply(to image: CIImage, canvas: CGRect) -> CIImage {
        CameraCinemaStack(halation: self).apply(to: image, canvas: canvas)
    }

    func encode(run: CameraCinemaRun, source: MTLTexture, destination: MTLTexture, load: CameraCinemaLoad) -> Bool {
        let value = normalized
        let short = Double(min(run.width, run.height))
        let cap = max(load.radiusCap, 0.004)
        let sigma = max(1, min(value.radius * value.stock.radiusScale, cap) * short)
        let low = Float(value.threshold)
        guard let wide = run.blurLayer(of: source, mode: 2, low: low, high: low + 0.2, sigmaX: sigma, sigmaY: sigma),
              let tight = run.blurLayer(of: source, mode: 2, low: low, high: low + 0.2, sigmaX: sigma * 0.35, sigmaY: sigma * 0.35)
        else { return false }
        let tint = value.stock.tint
        run.dispatch("cinemaHalation", [source, tight, wide, destination],
                     [Float(value.intensity * value.stock.gain), Float(tint.0), Float(tint.1), Float(tint.2), low])
        run.release(tight)
        run.release(wide)
        return true
    }
}
