import CameraLUTRender
import CameraQualityRender
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// GLOW1114 / STAR1114 (user): the "Light" choice for saved photos. Off, Glow (light trails one way) or
/// Starlight (rays around each light); the two effects are never on together. Kept neutral ("light
/// effect") so video can reuse the same setting later.
public enum CameraLightEffectMode: String, Codable, Sendable, CaseIterable {
    case off
    case glow
    case starlight
}

/// GLOW1114: the effect a capture carries, with its values. Applied as the picture is seen upright.
///
/// CINEMA1122: a capture can also carry the cinema techniques (`CameraCinemaStack`), alone or after Glow or Starlight.
/// They are drawn after the light effect, on the same upright picture. The encoder keeps the stored pixel grid, so a
/// scope crop is not drawn here (`CameraCinemaStack.apply` is the place for a crop); the time effects (step printing,
/// shutter angle) need earlier frames and are not drawn on a still.
public enum CameraLightEffect: Equatable, Sendable, Codable {
    case glow(CameraLightStreak)
    case starlight(CameraStarlight)
    case cinema(CameraCinemaStack)
    case glowCinema(CameraLightStreak, CameraCinemaStack)
    case starlightCinema(CameraStarlight, CameraCinemaStack)

    /// The effect for a capture: the chosen light effect (if any) and the cinema stack (if it draws anything).
    public static func combined(_ light: CameraLightEffect?, cinema: CameraCinemaStack?) -> CameraLightEffect? {
        let stack = cinema.flatMap { $0.isEmpty ? nil : $0 }
        switch (light, stack) {
        case (nil, nil): return nil
        case (let light?, nil): return light
        case (nil, let stack?): return .cinema(stack)
        case (let light?, let stack?):
            switch light {
            case .glow(let value), .glowCinema(let value, _): return .glowCinema(value, stack)
            case .starlight(let value), .starlightCinema(let value, _): return .starlightCinema(value, stack)
            case .cinema: return .cinema(stack)
            }
        }
    }

    var streak: CameraLightStreak? {
        switch self {
        case .glow(let value), .glowCinema(let value, _): value
        default: nil
        }
    }

    var star: CameraStarlight? {
        switch self {
        case .starlight(let value), .starlightCinema(let value, _): value
        default: nil
        }
    }

    /// The cinema techniques this capture carries, if any.
    public var cinemaStack: CameraCinemaStack? {
        switch self {
        case .cinema(let stack), .glowCinema(_, let stack), .starlightCinema(_, let stack): stack
        default: nil
        }
    }

    /// The light effect alone (Glow or Starlight), without the cinema stack.
    public var lightOnly: CameraLightEffect? {
        if let streak { return .glow(streak) }
        if let star { return .starlight(star) }
        return nil
    }

    /// Glow or Starlight; `.off` when the capture carries cinema techniques only.
    public var mode: CameraLightEffectMode {
        if streak != nil { return .glow }
        if star != nil { return .starlight }
        return .off
    }

    public var isEmpty: Bool {
        (streak?.isEmpty ?? true) && (star?.isEmpty ?? true) && (cinemaStack?.isEmpty ?? true)
    }

    /// LIGHTVID1114: the effect as numbers, for the video renderer; nil when it draws nothing. Cinema techniques are not
    /// part of the trail renderer.
    public var trailPlan: CameraLightTrailPlan? {
        streak?.trailPlan ?? star?.trailPlan
    }

    /// Extended sRGB: the same encoded values, but Display P3 colours and highlights above 1 are not clipped.
    static let stillUntaggedSpace = CGColorSpace(name: CGColorSpace.extendedSRGB)

    /// The effect on an upright picture; `canvas` is the picture's frame.
    public func apply(to image: CIImage, canvas: CGRect) -> CIImage {
        var output = image
        if let streak { output = streak.apply(to: output, canvas: canvas) }
        if let star { output = star.apply(to: output, canvas: canvas) }
        if var stack = cinemaStack, !stack.isEmpty {
            // The pixel grid stays: a crop is not drawn here.
            if stack.anamorphic.scope == .crop { stack.anamorphic.scope = .off }
            // RELREVIEW1123: a still is drawn in a colour-managed context; an untagged input (a look's filter output)
            // is read as sRGB, or its tones shifted (iPhone 11 Pro, Mist-only photo darker and harder than without).
            output = stack.apply(to: output, canvas: canvas, untaggedSpace: CameraLightEffect.stillUntaggedSpace)
        }
        return output
    }

    /// GLOW1114: `stored` is a raster shown upright through `orientation` (an EXIF tag, or the turn from the
    /// screen to the photo). The effect is drawn on the upright picture, so 0° is right and 90° is up as
    /// the person sees it, and the result is turned back into the stored raster at the same origin.
    public func applyUpright(to stored: CIImage, orientation: CGImagePropertyOrientation) -> CIImage {
        guard orientation != .up else { return apply(to: stored, canvas: stored.extent) }
        let upright = Self.upright(stored, orientation)
        return Self.storedRaster(apply(to: upright, canvas: upright.extent), orientation: orientation,
                                 origin: stored.extent.origin)
    }

    static func upright(_ stored: CIImage, _ orientation: CGImagePropertyOrientation) -> CIImage {
        let turned = stored.oriented(orientation)
        return turned.transformed(by: CGAffineTransform(translationX: -turned.extent.minX, y: -turned.extent.minY))
    }

    static func storedRaster(_ upright: CIImage, orientation: CGImagePropertyOrientation, origin: CGPoint) -> CIImage {
        let back = upright.oriented(orientation.inverseTurn)
        return back.transformed(by: CGAffineTransform(translationX: origin.x - back.extent.minX,
                                                      y: origin.y - back.extent.minY))
    }

    /// Values for the diagnostics line, in a fixed English format.
    public var diagnosticFields: [String: String] {
        func number(_ value: Double) -> String {
            String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), value)
        }
        var fields: [String: String] = [:]
        if let raw = streak {
            let value = raw.normalized
            fields = ["light_mode": "glow", "angle": number(value.angleDegrees), "length": number(value.length),
                      "intensity": number(value.intensity)]
        } else if let raw = star {
            let value = raw.normalized
            fields = ["light_mode": "starlight", "points": String(value.points), "angle": number(value.angleDegrees),
                      "length": number(value.length), "intensity": number(value.intensity)]
        }
        if let stack = cinemaStack {
            fields.merge(stack.diagnosticFields) { current, _ in current }
        }
        return fields
    }

    /// Fields written into the saved file's metadata next to the look's own.
    public var metadataFields: [String: String] {
        let fields = diagnosticFields
        var result: [String: String] = [:]
        if mode != .off { result["lightEffect"] = mode.rawValue }
        for (key, name) in [("angle", "lightEffectAngle"), ("points", "lightEffectPoints"),
                            ("length", "lightEffectLength"), ("intensity", "lightEffectIntensity")] {
            if let value = fields[key] { result[name] = value }
        }
        if let stack = cinemaStack, !stack.isEmpty {
            // CINEMA1122: the values are kept with the file so they can be read back (and opened in BOKKI Filter).
            result["cinemaEffect"] = stack.diagnosticFields.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ";")
        }
        return result
    }

    /// RELFIX1125: `metadataFields` for a still whose cinema frame may have been skipped (no GPU, no buffer):
    /// the file must not say a technique is in pixels that went through untouched.
    public func metadataFields(cinemaDrawn: Bool) -> [String: String] {
        var fields = metadataFields
        if !cinemaDrawn { fields["cinemaEffect"] = nil }
        return fields
    }

    /// RELFIX1125: whether a still's cinema frames (`CameraCinemaReportCapture`) reached the picture.
    public static func cinemaDrawn(_ reports: [CameraCinemaReport]) -> Bool {
        reports.last.map { $0.skipped == nil } ?? false
    }

    /// GLOW1114: clockwise turn, in degrees, from the preview as drawn on screen to the photo the same
    /// moment would save. Both angles are AVFoundation rotation angles (clockwise, from the sensor).
    public static func screenToPhotoTurn(captureRotationDegrees: Double, previewRotationDegrees: Double) -> Int {
        let turn = Int(((captureRotationDegrees - previewRotationDegrees) / 90).rounded()) * 90
        return ((turn % 360) + 360) % 360
    }

    /// The EXIF orientation that shows a raster turned by `clockwiseDegrees` (0/90/180/270) upright.
    public static func orientation(forClockwiseTurn clockwiseDegrees: Int) -> CGImagePropertyOrientation {
        switch ((clockwiseDegrees % 360) + 360) % 360 {
        case 90: .right
        case 180: .down
        case 270: .left
        default: .up
        }
    }
}

/// GLOW1114: the "Light" setting: one mode plus each effect's own values, so switching between Glow and
/// Starlight keeps both. Starlight's turn is fixed (`CameraStarlight.default.angleDegrees`).
public struct CameraLightEffectSettings: Equatable, Sendable, Codable {
    public var mode: CameraLightEffectMode
    public var glow: CameraLightStreak
    public var starlight: CameraStarlight

    public static let `default` = CameraLightEffectSettings(mode: .off, glow: .default, starlight: .default)

    public init(mode: CameraLightEffectMode, glow: CameraLightStreak, starlight: CameraStarlight) {
        self.mode = mode
        self.glow = glow.normalized
        var star = starlight
        star.angleDegrees = CameraStarlight.default.angleDegrees
        self.starlight = star.normalized
    }

    /// The effect a capture taken now carries; nil when the mode is off or the chosen effect draws nothing.
    public var activeEffect: CameraLightEffect? {
        let effect: CameraLightEffect
        switch mode {
        case .off: return nil
        case .glow: effect = .glow(glow.normalized)
        case .starlight:
            var star = starlight
            star.angleDegrees = CameraStarlight.default.angleDegrees
            effect = .starlight(star.normalized)
        }
        return effect.isEmpty ? nil : effect
    }

    // MARK: Stored values (UserDefaults). A launch argument of the same name wins for that run.

    public enum Key {
        public static let mode = "camera.photo.light.mode"
        public static let glowAngle = "camera.photo.light.glow.angle"
        public static let glowLength = "camera.photo.light.glow.length"
        public static let glowIntensity = "camera.photo.light.glow.intensity"
        public static let starPoints = "camera.photo.light.star.points"
        public static let starLength = "camera.photo.light.star.length"
        public static let starIntensity = "camera.photo.light.star.intensity"
        public static let all = [mode, glowAngle, glowLength, glowIntensity, starPoints, starLength, starIntensity]
    }

    /// Reads numbers stored as numbers, or passed as text by `-key value` launch arguments.
    public init(defaults: UserDefaults) {
        func number(_ key: String) -> Double? {
            switch defaults.object(forKey: key) {
            case let value as NSNumber: value.doubleValue
            case let value as String: Double(value.trimmingCharacters(in: .whitespaces))
            default: nil
            }
        }
        let base = Self.default
        self.init(
            mode: defaults.string(forKey: Key.mode).flatMap { CameraLightEffectMode(rawValue: $0.lowercased()) }
                ?? base.mode,
            glow: CameraLightStreak(angleDegrees: number(Key.glowAngle) ?? base.glow.angleDegrees,
                                    length: number(Key.glowLength) ?? base.glow.length,
                                    intensity: number(Key.glowIntensity) ?? base.glow.intensity),
            starlight: CameraStarlight(points: number(Key.starPoints).map { Int($0.rounded()) } ?? base.starlight.points,
                                       angleDegrees: base.starlight.angleDegrees,
                                       length: number(Key.starLength) ?? base.starlight.length,
                                       intensity: number(Key.starIntensity) ?? base.starlight.intensity)
        )
    }

    public func save(to defaults: UserDefaults) {
        defaults.set(mode.rawValue, forKey: Key.mode)
        defaults.set(glow.angleDegrees, forKey: Key.glowAngle)
        defaults.set(glow.length, forKey: Key.glowLength)
        defaults.set(glow.intensity, forKey: Key.glowIntensity)
        defaults.set(starlight.points, forKey: Key.starPoints)
        defaults.set(starlight.length, forKey: Key.starLength)
        defaults.set(starlight.intensity, forKey: Key.starIntensity)
    }
}

/// GLOW1114: draws a light effect into an encoded HEIC/JPEG still that has no look, keeping what the
/// look's own path keeps: the stored pixel grid and orientation tag, metadata, colour space, bit depth,
/// the HDR gain map, depth and mattes (the effect moves no pixel, so they still line up). A requested
/// date-back stamp is drawn after the effect in the same pass, so the letters get no trails and the
/// photo is decoded and encoded once.
public enum CameraLightEffectEncoder {
    /// nil when the data is not a HEIC/JPEG still or the render fails; the caller keeps its own bytes.
    public static func apply(_ effect: CameraLightEffect, to data: Data, stampFields: [String: String] = [:],
                             context: CIContext = CameraGPUResources.context(.background)) -> Data? {
        guard !effect.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String?,
              type == UTType.heic.identifier || type == UTType.jpeg.identifier,
              let stored = CIImage(data: data, options: [.applyOrientationProperty: false]) else { return nil }
        var properties = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        let orientation = (properties[kCGImagePropertyOrientation] as? UInt32)
            .flatMap(CGImagePropertyOrientation.init(rawValue:)) ?? .up
        let canvas = stored.extent
        let upright = CameraLightEffect.upright(stored, orientation)
        var finished = effect.apply(to: upright, canvas: upright.extent)
        if let stamp = CameraFilmStampEncoder.stamp(fields: stampFields, properties: properties) {
            finished = CameraFilmStampRenderer.apply(stamp, to: finished)
        }
        let back = CameraLightEffect.storedRaster(finished, orientation: orientation, origin: .zero)
            .cropped(to: CGRect(origin: .zero, size: canvas.size))
        // The source's own colour space when it is RGB (Display P3 from the camera), else Display P3.
        let space = stored.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
            ?? CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        let deep = type == UTType.heic.identifier && ((properties[kCGImagePropertyDepth] as? Int) ?? 8) > 8
        guard let rendered = context.createCGImage(back, from: back.extent, format: deep ? .RGBA16 : .RGBA8,
                                                   colorSpace: space) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type as CFString, 1, nil) else { return nil }
        properties[kCGImageDestinationLossyCompressionQuality] = 1.0   // PHOTOQ1101: no compression
        CGImageDestinationAddImage(destination, rendered, properties as CFDictionary)
        CameraAuxiliaryImageData.copy(from: source, to: destination)   // HDRKEEP1101: same pixel grid
        guard CGImageDestinationFinalize(destination) else { return nil }
        return CameraColorReference.carrying(from: source, into: output as Data)   // COLORREF1118
    }
}

extension CGImagePropertyOrientation {
    /// GLOW1114: the orientation that turns an upright picture back into the stored raster. Quarter turns
    /// swap; half turns and mirrors are their own inverse.
    var inverseTurn: CGImagePropertyOrientation {
        switch self {
        case .right: .left
        case .left: .right
        default: self
        }
    }
}
