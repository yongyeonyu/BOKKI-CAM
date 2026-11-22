import CoreGraphics
import CoreImage
import Foundation
import Metal

/// CINEMA1122 (4): step printing. Each source frame is printed more than once (`holdFrames`), so the motion steps,
/// and the frames before it linger as fading, lightening ghosts (`trailFrames`): the stutter and light trails of
/// a Wong Kar-wai night. A time effect: it needs the earlier frames of a take (`CameraCinemaProcessor` keeps them in a
/// ring of at most 7 half-float textures); a single still has none and is returned as it is.
///
/// The recording is never cut: a frame always comes out. When the device runs hot the effect is skipped and the ring
/// is cleared, so a stale frame is not drawn as a trail when it comes back.
public struct CameraStepPrinting: Hashable, Sendable, Codable {
    /// How many earlier frames leave a trail, 2…6.
    public var trailFrames: Int
    /// Strength of the first trail, 0…1. 0 is off. Each older frame is 0.72 times the one before.
    public var intensity: Double
    /// How many frames each printed frame is held, 1…4 (1 = every frame is new).
    public var holdFrames: Int
    /// How much the held picture dissolves toward the live one between prints, 0 (a hard step) … 1.
    public var blend: Double

    public static let trailRange = 2...6
    public static let holdRange = 1...4
    public static let ranges: [String: ClosedRange<Double>] = ["intensity": 0...1, "blend": 0...1]
    public static let decay = 0.72
    public static let off = CameraStepPrinting(trailFrames: 4, intensity: 0, holdFrames: 2, blend: 0.25)

    public init(trailFrames: Int = 4, intensity: Double = 0.6, holdFrames: Int = 2, blend: Double = 0.25) {
        self.trailFrames = trailFrames
        self.intensity = intensity
        self.holdFrames = holdFrames
        self.blend = blend
    }

    private enum CodingKeys: String, CodingKey { case trailFrames, intensity, holdFrames, blend }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Self.off
        trailFrames = try c.decodeIfPresent(Int.self, forKey: .trailFrames) ?? d.trailFrames
        intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? d.intensity
        holdFrames = try c.decodeIfPresent(Int.self, forKey: .holdFrames) ?? d.holdFrames
        blend = try c.decodeIfPresent(Double.self, forKey: .blend) ?? d.blend
    }

    public var normalized: CameraStepPrinting {
        let d = Self.off
        func hold(_ v: Double, _ key: String, _ fallback: Double) -> Double {
            CameraLightHold.clamp(v, Self.ranges[key]!, fallback: fallback)
        }
        return CameraStepPrinting(
            trailFrames: min(max(trailFrames, Self.trailRange.lowerBound), Self.trailRange.upperBound),
            intensity: hold(intensity, "intensity", d.intensity),
            holdFrames: min(max(holdFrames, Self.holdRange.lowerBound), Self.holdRange.upperBound),
            blend: hold(blend, "blend", d.blend))
    }

    public var isEmpty: Bool { normalized.intensity <= 0.001 }

    /// The weight of the trail `index` frames back (1 is the newest earlier frame).
    public func trailWeight(_ index: Int) -> Double { normalized.intensity * pow(Self.decay, Double(index - 1)) }

    /// A single picture has no earlier frames, so it comes back as it is.
    public func apply(to image: CIImage, canvas: CGRect) -> CIImage { image }

    func encode(run: CameraCinemaRun, source: MTLTexture, destination: MTLTexture, load: CameraCinemaLoad) -> Bool {
        let value = normalized
        let state = run.state
        let hold = value.holdFrames
        let capture = state.frames.isEmpty || state.stepFrame % hold == 0
        if capture {
            let target: MTLTexture
            if state.frames.count >= value.trailFrames + 1, let oldest = state.frames.popLast() {
                target = oldest
            } else if let made = run.gpu.makeStateTexture(width: run.width, height: run.height) {
                target = made
            } else { return false }
            run.copy(source, to: target)
            state.frames.insert(target, at: 0)
        }
        while state.frames.count > value.trailFrames + 1 { state.frames.removeLast() }
        let phase = Double(state.stepFrame % hold) / Double(hold)
        state.stepFrame += 1
        let trails = Array(state.frames.dropFirst())
        var textures: [MTLTexture] = [state.frames[0], source]
        for index in 0..<6 { textures.append(index < trails.count ? trails[index] : source) }
        textures.append(destination)
        var params: [Float] = [Float(capture ? 0 : value.blend * (phase + 1.0 / Double(hold)))]
        for index in 1...6 { params.append(index <= trails.count ? Float(trailWeight(index)) : 0) }
        run.dispatch("cinemaStep", textures, params)
        return true
    }
}
