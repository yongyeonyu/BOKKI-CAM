import CoreGraphics
import CoreImage
import Foundation
import Metal

/// CINEMA1122 (6): a Kodak 2383 print and bleach bypass, the last stage of a film chain. The 2383 S-curve (a toe and
/// a shoulder, contrast in the middle), a split tone (teal in the shadows, amber in the lights, with the luma held),
/// and a Bleach Bypass mixer that lays the picture over its own luma and takes colour out, as skipping the bleach
/// bath leaves the silver in the print. Per-pixel only, no blur: it is the cheapest of the seven and stays on
/// under thermal `critical`. Values above 1 are carried through, never clipped.
///
/// Not `CameraLUTRecipe.contrast` / `shadowWarmth` / `highlightWarmth`: those are part of a look's formula in OKLab
/// before the cube; this is a user stage after the look, on the encoded picture.
public struct CameraCinemaPrint: Hashable, Sendable, Codable {
    /// The 2383 S-curve, 0…1. 0 is off.
    public var intensity: Double
    /// Teal shadows and amber lights, 0…1.
    public var splitTone: Double
    /// Bleach bypass, 0…1.
    public var bleachBypass: Double

    public static let ranges: [String: ClosedRange<Double>] = ["intensity": 0...1, "splitTone": 0...1, "bleachBypass": 0...1]
    public static let off = CameraCinemaPrint(intensity: 0, splitTone: 0.6, bleachBypass: 0)

    public init(intensity: Double = 0.7, splitTone: Double = 0.6, bleachBypass: Double = 0) {
        self.intensity = intensity
        self.splitTone = splitTone
        self.bleachBypass = bleachBypass
    }

    private enum CodingKeys: String, CodingKey { case intensity, splitTone, bleachBypass }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Self.off
        intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? d.intensity
        splitTone = try c.decodeIfPresent(Double.self, forKey: .splitTone) ?? d.splitTone
        bleachBypass = try c.decodeIfPresent(Double.self, forKey: .bleachBypass) ?? d.bleachBypass
    }

    public var normalized: CameraCinemaPrint {
        let d = Self.off
        func hold(_ v: Double, _ key: String, _ fallback: Double) -> Double {
            CameraLightHold.clamp(v, Self.ranges[key]!, fallback: fallback)
        }
        return CameraCinemaPrint(intensity: hold(intensity, "intensity", d.intensity),
                                 splitTone: hold(splitTone, "splitTone", d.splitTone),
                                 bleachBypass: hold(bleachBypass, "bleachBypass", d.bleachBypass))
    }

    /// The print draws when its curve or its bleach mixer is up; the split tone follows the curve's strength.
    public var isEmpty: Bool { normalized.intensity <= 0.001 && normalized.bleachBypass <= 0.001 }

    public func apply(to image: CIImage, canvas: CGRect) -> CIImage {
        CameraCinemaStack(print: self).apply(to: image, canvas: canvas)
    }

    func encode(run: CameraCinemaRun, source: MTLTexture, destination: MTLTexture, load: CameraCinemaLoad) -> Bool {
        let value = normalized
        run.dispatch("cinemaPrint", [source, destination],
                     [Float(value.intensity), Float(value.splitTone * max(value.intensity, value.bleachBypass)),
                      Float(value.bleachBypass)])
        return true
    }
}
