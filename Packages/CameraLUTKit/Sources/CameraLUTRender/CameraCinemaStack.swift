import CoreGraphics
import CoreImage
import Foundation
import Metal

/// CINEMA1122: the order the seven techniques run in, as a camera and a lab would: the shutter and the step
/// printer work on the frames themselves, then the lens (split diopter, anamorphic), the filter in front of it (Pro-Mist),
/// the film (halation), and the print last.
enum CameraCinemaStep: String, CaseIterable {
    case shutterAngle, stepPrinting, splitDiopter, anamorphic, blackProMist, halation, print

    /// RELFIX1123: per-pixel colour only (no neighbour is read), so it runs at the picture's full size on the reduced
    /// path (`CameraCinemaProcessor.spatialLongEdge`). Every other step blurs, spreads light, warps or reads earlier
    /// frames and runs on the reduced copy.
    var isColour: Bool { self == .print }

    /// RELFIX1123: replaces the picture where it draws (a motion blur, a held frame, an out-of-focus side), so the
    /// full-size picture's own detail must fade there; the light layers only add to it.
    var replacesPicture: Bool { self == .shutterAngle || self == .stepPrinting || self == .splitDiopter }

    func encode(_ stack: CameraCinemaStack, run: CameraCinemaRun, source: MTLTexture, destination: MTLTexture,
                load: CameraCinemaLoad) -> Bool {
        switch self {
        case .shutterAngle: stack.shutterAngle.encode(run: run, source: source, destination: destination, load: load)
        case .stepPrinting: stack.stepPrinting.encode(run: run, source: source, destination: destination, load: load)
        case .splitDiopter: stack.splitDiopter.encode(run: run, source: source, destination: destination, load: load)
        case .anamorphic: stack.anamorphic.encode(run: run, source: source, destination: destination, load: load)
        case .blackProMist: stack.blackProMist.encode(run: run, source: source, destination: destination, load: load)
        case .halation: stack.halation.encode(run: run, source: source, destination: destination, load: load)
        case .print: stack.print.encode(run: run, source: source, destination: destination, load: load)
        }
    }
}

/// CINEMA1122 (user: seven theatrical film-camera techniques as Metal compute kernels): the seven effects with their
/// values, saved with a look as `CameraLUTRecipe.cinema` (non-destructive: the picture is never changed in the
/// recipe, only drawn from it) so BOKKI Filter opens the same values and can change them.
///
/// Every field has a default that means "off", and a field a later version adds does not make saved values
/// unreadable. The stack draws on stills with `apply(to:canvas:)` and on takes through a `CameraCinemaProcessor`.
public struct CameraCinemaStack: Hashable, Sendable, Codable {
    public var blackProMist: CameraBlackProMist
    public var halation: CameraHalation
    public var anamorphic: CameraAnamorphic
    public var stepPrinting: CameraStepPrinting
    public var shutterAngle: CameraShutterAngle
    public var print: CameraCinemaPrint
    public var splitDiopter: CameraSplitDiopter

    public init(blackProMist: CameraBlackProMist = .off, halation: CameraHalation = .off, anamorphic: CameraAnamorphic = .off,
                stepPrinting: CameraStepPrinting = .off, shutterAngle: CameraShutterAngle = .off,
                print: CameraCinemaPrint = .off, splitDiopter: CameraSplitDiopter = .off) {
        self.blackProMist = blackProMist
        self.halation = halation
        self.anamorphic = anamorphic
        self.stepPrinting = stepPrinting
        self.shutterAngle = shutterAngle
        self.print = print
        self.splitDiopter = splitDiopter
    }

    private enum CodingKeys: String, CodingKey {
        case blackProMist, halation, anamorphic, stepPrinting, shutterAngle, print, splitDiopter
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        blackProMist = (try? c.decodeIfPresent(CameraBlackProMist.self, forKey: .blackProMist)).flatMap { $0 } ?? .off
        halation = (try? c.decodeIfPresent(CameraHalation.self, forKey: .halation)).flatMap { $0 } ?? .off
        anamorphic = (try? c.decodeIfPresent(CameraAnamorphic.self, forKey: .anamorphic)).flatMap { $0 } ?? .off
        stepPrinting = (try? c.decodeIfPresent(CameraStepPrinting.self, forKey: .stepPrinting)).flatMap { $0 } ?? .off
        shutterAngle = (try? c.decodeIfPresent(CameraShutterAngle.self, forKey: .shutterAngle)).flatMap { $0 } ?? .off
        print = (try? c.decodeIfPresent(CameraCinemaPrint.self, forKey: .print)).flatMap { $0 } ?? .off
        splitDiopter = (try? c.decodeIfPresent(CameraSplitDiopter.self, forKey: .splitDiopter)).flatMap { $0 } ?? .off
    }

    public var normalized: CameraCinemaStack {
        CameraCinemaStack(blackProMist: blackProMist.normalized, halation: halation.normalized, anamorphic: anamorphic.normalized,
                          stepPrinting: stepPrinting.normalized, shutterAngle: shutterAngle.normalized,
                          print: print.normalized, splitDiopter: splitDiopter.normalized)
    }

    /// True when nothing is drawn (every strength is 0 and the scope frame is off).
    public var isEmpty: Bool {
        blackProMist.isEmpty && halation.isEmpty && anamorphic.isEmpty && stepPrinting.isEmpty && shutterAngle.isEmpty
            && print.isEmpty && splitDiopter.isEmpty
    }

    /// True when a time effect (step printing, shutter angle) is on, so a take needs a `CameraCinemaProcessor`.
    public var hasTemporalEffect: Bool { !stepPrinting.isEmpty || !shutterAngle.isEmpty }

    /// The steps a frame runs at `load`: a still skips the time effects; `reduced` skips them too; `minimal` keeps
    /// only the print and the scope guide.
    func plan(load: CameraCinemaLoad, temporal: Bool) -> [CameraCinemaStep] {
        var steps: [CameraCinemaStep] = []
        let timeEffects = temporal && load == .full
        if timeEffects, !shutterAngle.isEmpty { steps.append(.shutterAngle) }
        if timeEffects, !stepPrinting.isEmpty { steps.append(.stepPrinting) }
        if load < .minimal, !splitDiopter.isEmpty { steps.append(.splitDiopter) }
        if anamorphic.drawsLens && load < .minimal || anamorphic.scope == .guide { steps.append(.anamorphic) }
        if load < .minimal, !blackProMist.isEmpty { steps.append(.blackProMist) }
        if load < .minimal, !halation.isEmpty { steps.append(.halation) }
        if !print.isEmpty { steps.append(.print) }
        return steps
    }

    /// A still (or one frame with no memory): the time effects are not drawn. For a take use `CameraCinemaProcessor`.
    /// RELREVIEW1123: `untaggedSpace` — see `CameraCinemaProcessor.process`.
    public func apply(to image: CIImage, canvas: CGRect, load: CameraCinemaLoad = .full,
                      untaggedSpace: CGColorSpace? = nil) -> CIImage {
        let processor = CameraCinemaProcessor.stills
        // `load` is a property of a processor; a still call uses a throwaway one when it is not full.
        if load == .full { return processor.process(image, canvas: canvas, stack: self, untaggedSpace: untaggedSpace) }
        return CameraCinemaProcessor(temporal: false, load: load)
            .process(image, canvas: canvas, stack: self, untaggedSpace: untaggedSpace)
    }

    /// Values for the diagnostics line, in a fixed English format.
    public var diagnosticFields: [String: String] {
        let value = normalized
        func number(_ v: Double) -> String { String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), v) }
        var fields: [String: String] = [:]
        if !value.blackProMist.isEmpty { fields["cinema_mist"] = "\(value.blackProMist.grade.title)@\(number(value.blackProMist.intensity))" }
        if !value.halation.isEmpty { fields["cinema_halation"] = "\(value.halation.stock.rawValue)@\(number(value.halation.intensity))" }
        if !value.anamorphic.isEmpty { fields["cinema_anamorphic"] = "\(number(value.anamorphic.intensity)) scope=\(value.anamorphic.scope.rawValue)" }
        if !value.stepPrinting.isEmpty { fields["cinema_step"] = "\(value.stepPrinting.trailFrames)f@\(number(value.stepPrinting.intensity))" }
        if !value.shutterAngle.isEmpty { fields["cinema_shutter"] = "\(value.shutterAngle.angle.title)@\(number(value.shutterAngle.intensity))" }
        if !value.print.isEmpty { fields["cinema_print"] = "\(number(value.print.intensity)) bleach=\(number(value.print.bleachBypass))" }
        if !value.splitDiopter.isEmpty { fields["cinema_diopter"] = "\(number(value.splitDiopter.intensity)) angle=\(Int(value.splitDiopter.angleDegrees))" }
        return fields
    }
}

/// CINEMA1122 (user): the four ready-made combinations. Each is a `CameraCinemaStack`, so a preset is nothing but
/// values and a caller can change any of them afterwards.
public enum CameraCinemaPreset: String, CaseIterable, Hashable, Sendable, Codable {
    case neoNoir, cyberAnamorphic, nightStepPrinting, action45BleachBypass

    /// The name shown to people (English).
    public var title: String {
        switch self {
        case .neoNoir: "Neo Noir"
        case .cyberAnamorphic: "Cyber Anamorphic"
        case .nightStepPrinting: "Night Step Printing"
        case .action45BleachBypass: "Action 45° Bleach"
        }
    }

    public var stack: CameraCinemaStack {
        switch self {
        case .neoNoir:
            CameraCinemaStack(
                blackProMist: CameraBlackProMist(grade: .eighth, radius: 0.018, threshold: 0.6, intensity: 0.6),
                halation: CameraHalation(stock: .cineStill800T, threshold: 0.55, radius: 0.016, intensity: 0.45),
                print: CameraCinemaPrint(intensity: 0.8, splitTone: 0.9, bleachBypass: 0.3))
        case .cyberAnamorphic:
            CameraCinemaStack(
                halation: CameraHalation(stock: .cineStill800T, threshold: 0.6, radius: 0.02, intensity: 0.5),
                // The scope frame is left off: a preset must not darken or cut a picture's frame on its own.
                anamorphic: CameraAnamorphic(intensity: 0.85, streakLength: 0.45, streakTint: -0.9, edgeDistortion: 0.5,
                                             chromaticAberration: 0.6, ovalSqueeze: 1.8, scope: .off),
                print: CameraCinemaPrint(intensity: 0.5, splitTone: 0.8, bleachBypass: 0))
        case .nightStepPrinting:
            CameraCinemaStack(
                blackProMist: CameraBlackProMist(grade: .quarter, radius: 0.022, threshold: 0.55, intensity: 0.5),
                stepPrinting: CameraStepPrinting(trailFrames: 5, intensity: 0.7, holdFrames: 2, blend: 0.3),
                print: CameraCinemaPrint(intensity: 0.4, splitTone: 0.6, bleachBypass: 0))
        case .action45BleachBypass:
            CameraCinemaStack(
                shutterAngle: CameraShutterAngle(angle: .degrees45, intensity: 1, maxBlur: 0.03),
                print: CameraCinemaPrint(intensity: 0.55, splitTone: 0.3, bleachBypass: 0.8))
        }
    }

    /// The preset whose values `stack` still has, if any.
    public static func matching(_ stack: CameraCinemaStack) -> CameraCinemaPreset? {
        allCases.first { $0.stack.normalized == stack.normalized }
    }
}
