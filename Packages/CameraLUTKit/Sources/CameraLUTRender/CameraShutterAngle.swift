import CoreGraphics
import CoreImage
import Foundation
import Metal

/// CINEMA1122 (5): the motion blur a film camera's shutter angle gives. The blur's length is how far a thing moved
/// between two frames times the part of the frame time the shutter is open: 360° is the whole frame (long, smeared),
/// 180° is the film standard (half), 45° is the crisp, staccato look of a battle scene (an eighth).
///
/// The motion is found from the frames themselves: a Lucas-Kanade optical flow on the luma of both frames reduced
/// to about 240 across (1/8, or 1/4 under 1400 wide), so it follows displacements up to roughly 16 full-size
/// pixels a frame; faster motion is under-estimated (the blur is shorter than the real one, never wrong in
/// direction). Flat areas have no flow and are left exactly as they were. The blur is averaged in linear light.
/// A time effect: a single still has no earlier frame and is returned as it is.
public struct CameraShutterAngle: Hashable, Sendable, Codable {
    /// The shutter's opening.
    public enum Angle: String, Hashable, Sendable, Codable, CaseIterable {
        case degrees45, degrees180, degrees360

        /// The part of a frame the shutter is open.
        public var fraction: Double {
            switch self {
            case .degrees45: 45.0 / 360
            case .degrees180: 0.5
            case .degrees360: 1
            }
        }
        public var title: String {
            switch self {
            case .degrees45: "45°"
            case .degrees180: "180°"
            case .degrees360: "360°"
            }
        }
    }

    public var angle: Angle
    /// Strength, 0…1: how much of the measured blur is drawn. 0 is off.
    public var intensity: Double
    /// Longest blur, a fraction of the picture's width.
    public var maxBlur: Double

    public static let ranges: [String: ClosedRange<Double>] = ["intensity": 0...1, "maxBlur": 0.005...0.08]
    public static let off = CameraShutterAngle(angle: .degrees180, intensity: 0, maxBlur: 0.03)

    public init(angle: Angle = .degrees180, intensity: Double = 1, maxBlur: Double = 0.03) {
        self.angle = angle
        self.intensity = intensity
        self.maxBlur = maxBlur
    }

    private enum CodingKeys: String, CodingKey { case angle, intensity, maxBlur }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Self.off
        angle = (try? c.decodeIfPresent(Angle.self, forKey: .angle)).flatMap { $0 } ?? d.angle
        intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? d.intensity
        maxBlur = try c.decodeIfPresent(Double.self, forKey: .maxBlur) ?? d.maxBlur
    }

    public var normalized: CameraShutterAngle {
        let d = Self.off
        func hold(_ v: Double, _ key: String, _ fallback: Double) -> Double {
            CameraLightHold.clamp(v, Self.ranges[key]!, fallback: fallback)
        }
        return CameraShutterAngle(angle: angle, intensity: hold(intensity, "intensity", d.intensity),
                                  maxBlur: hold(maxBlur, "maxBlur", d.maxBlur))
    }

    public var isEmpty: Bool { normalized.intensity <= 0.001 }

    /// A single picture has no earlier frame, so it comes back as it is.
    public func apply(to image: CIImage, canvas: CGRect) -> CIImage { image }

    func encode(run: CameraCinemaRun, source: MTLTexture, destination: MTLTexture, load: CameraCinemaLoad) -> Bool {
        let value = normalized
        let state = run.state
        let factor = run.width >= 1400 ? 8 : 4
        let coarseWidth = max(1, (run.width + factor - 1) / factor), coarseHeight = max(1, (run.height + factor - 1) / factor)
        guard let luma = run.texture(coarseWidth, coarseHeight) else { return false }
        run.dispatch("cinemaLuma", [source, luma], [])
        defer { run.release(luma) }
        guard let previous = state.previousLuma, previous.width == coarseWidth, previous.height == coarseHeight else {
            // The first frame has nothing to compare with: remember it and pass.
            guard let keep = run.gpu.makeStateTexture(width: coarseWidth, height: coarseHeight) else { return false }
            run.copy(luma, to: keep)
            state.previousLuma = keep
            return false
        }
        guard let flow = run.texture(coarseWidth, coarseHeight) else { return false }
        run.dispatch("cinemaFlow", [luma, previous, flow], [3, 0.002])
        run.copy(luma, to: previous)
        let scale = Float(Double(factor) * value.angle.fraction * value.intensity)
        run.dispatch("cinemaMotionBlur", [source, flow, destination], [scale, Float(value.maxBlur * Double(run.width)), 0.2])
        run.release(flow)
        return true
    }
}
