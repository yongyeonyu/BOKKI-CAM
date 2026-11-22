import CoreGraphics
import CoreImage
import Foundation
import Metal

/// CINEMA1122 (3): an anamorphic lens. A horizontal blue or amber streak from the lights, a little barrel
/// distortion and lateral colour fringing that grow toward the edges, and oval (tall) out-of-focus lights. The 2.39:1
/// scope frame is a guide (dark bars) or a crop.
///
/// Not `CameraLensFlare` (balls and a ghost chain along the light's line) or `CameraLightStreak` (a glow at any angle,
/// drawn from the light itself): this is the one lens, with all its signs together, on a Metal pass that also runs on
/// video frames. A caller does not stack it with `CameraLightStreak`.
public struct CameraAnamorphic: Hashable, Sendable, Codable {
    /// What the 2.39:1 frame does.
    public enum Scope: String, Hashable, Sendable, Codable, CaseIterable {
        case off
        /// The bars are drawn dark over the picture; the size is kept (right for video).
        case guide
        /// The picture is cut to 2.39:1 (stills only; a take keeps its size and uses the guide).
        case crop
    }

    /// Scope's aspect ratio.
    public static let scopeAspect = 2.39

    /// Master strength of the lens's signs, 0…1. 0 is off.
    public var intensity: Double
    /// Streak length, a fraction of the picture's width. 0 draws no streak.
    public var streakLength: Double
    /// -1 = blue, 0 = white, 1 = amber.
    public var streakTint: Double
    /// Barrel distortion at the corners, 0…1 (up to about 1.6 % of the half width).
    public var edgeDistortion: Double
    /// Lateral colour fringe at the corners, 0…1 (up to about 0.5 %).
    public var chromaticAberration: Double
    /// How much taller than wide the out-of-focus lights are, 1…2 (2 is the usual 2x squeeze). 1 is round.
    public var ovalSqueeze: Double
    public var scope: Scope

    public static let ranges: [String: ClosedRange<Double>] = [
        "intensity": 0...1, "streakLength": 0...0.8, "streakTint": -1...1, "edgeDistortion": 0...1,
        "chromaticAberration": 0...1, "ovalSqueeze": 1...2
    ]
    public static let off = CameraAnamorphic(intensity: 0, streakLength: 0.35, streakTint: -0.8, edgeDistortion: 0.4,
                                             chromaticAberration: 0.4, ovalSqueeze: 1.6, scope: .off)

    public init(intensity: Double = 0.6, streakLength: Double = 0.35, streakTint: Double = -0.8, edgeDistortion: Double = 0.4,
                chromaticAberration: Double = 0.4, ovalSqueeze: Double = 1.6, scope: Scope = .off) {
        self.intensity = intensity
        self.streakLength = streakLength
        self.streakTint = streakTint
        self.edgeDistortion = edgeDistortion
        self.chromaticAberration = chromaticAberration
        self.ovalSqueeze = ovalSqueeze
        self.scope = scope
    }

    private enum CodingKeys: String, CodingKey {
        case intensity, streakLength, streakTint, edgeDistortion, chromaticAberration, ovalSqueeze, scope
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Self.off
        intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? d.intensity
        streakLength = try c.decodeIfPresent(Double.self, forKey: .streakLength) ?? d.streakLength
        streakTint = try c.decodeIfPresent(Double.self, forKey: .streakTint) ?? d.streakTint
        edgeDistortion = try c.decodeIfPresent(Double.self, forKey: .edgeDistortion) ?? d.edgeDistortion
        chromaticAberration = try c.decodeIfPresent(Double.self, forKey: .chromaticAberration) ?? d.chromaticAberration
        ovalSqueeze = try c.decodeIfPresent(Double.self, forKey: .ovalSqueeze) ?? d.ovalSqueeze
        scope = (try? c.decodeIfPresent(Scope.self, forKey: .scope)).flatMap { $0 } ?? d.scope
    }

    public var normalized: CameraAnamorphic {
        let d = Self.off
        func hold(_ v: Double, _ key: String, _ fallback: Double) -> Double {
            CameraLightHold.clamp(v, Self.ranges[key]!, fallback: fallback)
        }
        return CameraAnamorphic(
            intensity: hold(intensity, "intensity", d.intensity), streakLength: hold(streakLength, "streakLength", d.streakLength),
            streakTint: hold(streakTint, "streakTint", d.streakTint), edgeDistortion: hold(edgeDistortion, "edgeDistortion", d.edgeDistortion),
            chromaticAberration: hold(chromaticAberration, "chromaticAberration", d.chromaticAberration),
            ovalSqueeze: hold(ovalSqueeze, "ovalSqueeze", d.ovalSqueeze), scope: scope)
    }

    /// True when the lens signs draw anything (the scope frame is separate).
    public var drawsLens: Bool { normalized.intensity > 0.001 }
    /// True when only the scope frame is on.
    public var drawsScope: Bool { scope != .off }
    public var isEmpty: Bool { !drawsLens && !drawsScope }

    /// The 2.39:1 band of the canvas when the scope is `crop` and the picture is taller than 2.39:1; else nil.
    public func cropRect(for canvas: CGRect) -> CGRect? {
        guard scope == .crop, canvas.width > 1, canvas.height > 1, Double(canvas.width / canvas.height) < Self.scopeAspect else { return nil }
        let height = (Double(canvas.width) / Self.scopeAspect).rounded(.down)
        return CGRect(x: canvas.minX, y: canvas.midY - height / 2, width: canvas.width, height: height).integral
            .intersection(canvas)
    }

    public func apply(to image: CIImage, canvas: CGRect) -> CIImage {
        CameraCinemaStack(anamorphic: self).apply(to: image, canvas: canvas)
    }

    /// The streak light: highlights blurred along the width only.
    func encode(run: CameraCinemaRun, source: MTLTexture, destination: MTLTexture, load: CameraCinemaLoad) -> Bool {
        let value = normalized
        let width = Double(run.width), height = Double(run.height)
        let aspect = width / height
        var streak: MTLTexture?
        var oval: MTLTexture?
        if value.drawsLens, load < .minimal {
            let length = value.streakLength * width * (load == .reduced ? 0.5 : 1)
            if value.streakLength > 0.001 {
                streak = run.blurLayer(of: source, mode: 1, low: 0.7, high: 0.95, sigmaX: max(1, length / 2), sigmaY: 0)
            }
            let sigma = max(1, min(0.012, load.radiusCap) * min(width, height))
            oval = run.blurLayer(of: source, mode: 1, low: 0.75, high: 0.98, sigmaX: sigma, sigmaY: sigma * value.ovalSqueeze)
        }
        // A layer that is not drawn is bound to the picture itself; its gain is 0.
        let black = source
        let tintBlue = (0.35, 0.62, 1.0), tintAmber = (1.0, 0.72, 0.30), white = (1.0, 1.0, 1.0)
        let t = value.streakTint
        let end = t < 0 ? tintBlue : tintAmber
        let mix = abs(t)
        let tint = (white.0 + (end.0 - white.0) * mix, white.1 + (end.1 - white.1) * mix, white.2 + (end.2 - white.2) * mix)
        let on = value.drawsLens && load < .minimal
        let strength = value.intensity
        let visibleHalf = value.scope == .guide ? min(0.5, 0.5 * aspect / Self.scopeAspect) : 0.5
        run.dispatch("cinemaAnamorphic", [source, streak ?? black, oval ?? black, destination], [
            on && load == .full ? Float(0.016 * value.edgeDistortion * strength) : 0,
            on && load == .full ? Float(0.005 * value.chromaticAberration * strength) : 0,
            streak == nil ? 0 : Float(1.4 * strength), Float(tint.0), Float(tint.1), Float(tint.2),
            oval == nil ? 0 : Float(0.5 * strength), Float(aspect), Float(visibleHalf), value.scope == .guide ? 0.88 : 0])
        if let streak { run.release(streak) }
        if let oval { run.release(oval) }
        return true
    }
}
