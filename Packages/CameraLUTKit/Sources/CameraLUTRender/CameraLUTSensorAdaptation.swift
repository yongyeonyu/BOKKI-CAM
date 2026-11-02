import CoreGraphics
import CoreImage
import Foundation

/// SENSLUT1101 (user: "our edge is controlling the sensor directly — fine-tune the looks with
/// maths others cannot do"): what the sensor reported for this picture. A filter app only sees
/// finished pixels; the camera knows the gain it ran at and the light it balanced for.
public struct CameraLUTSensorContext: Equatable, Sendable {
    /// Sensor gain as ISO.
    public var iso: Double?
    /// Exposure time in seconds.
    public var exposureSeconds: Double?
    /// Correlated colour temperature the sensor white-balanced for, in kelvin.
    public var colorTemperature: Double?

    public init(iso: Double? = nil, exposureSeconds: Double? = nil, colorTemperature: Double? = nil) {
        self.iso = iso
        self.exposureSeconds = exposureSeconds
        self.colorTemperature = colorTemperature
    }

    /// `sensorISO=…;sensorExposure=…;sensorCCT=…` fields, the form the photo's EXIF user comment
    /// carries them in so a still processed later still knows its sensor state.
    public var fields: [String: String] {
        var out: [String: String] = [:]
        if let iso { out["sensorISO"] = String(format: "%.0f", iso) }
        if let exposureSeconds { out["sensorExposure"] = String(format: "%.6f", exposureSeconds) }
        if let colorTemperature { out["sensorCCT"] = String(format: "%.0f", colorTemperature) }
        return out
    }

    /// Reads the fields back from an EXIF user comment (`BOKKI CAM;…;key=value;…`).
    public init?(userComment: String) {
        var values: [String: Double] = [:]
        for part in userComment.split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1)
            if pair.count == 2, let value = Double(pair[1]) { values[String(pair[0])] = value }
        }
        guard values["sensorISO"] != nil || values["sensorCCT"] != nil else { return nil }
        self.init(iso: values["sensorISO"], exposureSeconds: values["sensorExposure"],
                  colorTemperature: values["sensorCCT"])
    }
}

/// SENSLUT1101: two corrections driven by the sensor state, applied after the look.
///
/// 1. Gain: at high ISO the look's colour in the shadows is mostly colour noise, so shadow
///    saturation is pulled back (ISO 400 → none, ISO 3200 → 55 %), leaving midtones and highlights.
/// 2. Light: a look that warms a neutral grey, shot under already-warm light (tungsten, 2800–4500 K),
///    would stack its warmth on the light's — the cause of orange faces indoors. The look's own
///    warm shift, measured from its cube at mid grey, is taken back by up to 70 %; likewise a cool
///    look under cool light (6500–9000 K).
public enum CameraLUTSensorAdaptation {
    static func smooth(_ x: Double, _ a: Double, _ b: Double) -> Double {
        let t = min(1, max(0, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    /// 0 at ISO 400 or below, 1 at ISO 3200 and above.
    public static func noiseWeight(iso: Double?) -> Double {
        guard let iso, iso > 0 else { return 0 }
        return smooth(log2(iso / 400) / 3, 0, 1)
    }

    /// The look's warm (+) or cool (−) shift of a neutral mid grey: output red − blue at 0.5.
    public static func lookWarmth(_ cube: CameraPreparedLUTCube) -> Double {
        // LUTRECIPE1102: a look that is a formula alone has its warmth in the formula.
        if let recipe = CameraLUTRecipe.recipe(forIdentifier: cube.identifier), recipe.replacesCube {
            let grey = recipe.evaluate(sRGB: SIMD3(repeating: 0.5))
            return grey.x - grey.z
        }
        let n = cube.dimension
        guard n > 1 else { return 0 }
        let i = n / 2
        let index = (i * n * n + i * n + i) * 4                 // red fastest, blue slowest
        // LUTFACE1103: runs on every preview frame; reads the two values without copying the cube.
        return cube.rgbaFloatData.withUnsafeBytes { raw -> Double in
            let floats = raw.bindMemory(to: Float.self)
            guard index + 2 < floats.count else { return 0 }
            return Double(floats[index] - floats[index + 2])
        }
    }

    /// How much of the look's warmth to take back, signed like the warmth it cancels.
    public static func warmthCorrection(lookWarmth: Double, colorTemperature: Double?) -> Double {
        guard let cct = colorTemperature, cct > 0 else { return 0 }
        if lookWarmth > 0 {
            return 0.7 * smooth(4500 - cct, 0, 1700) * lookWarmth      // warm look, warm light
        } else if lookWarmth < 0 {
            return 0.7 * smooth(cct - 6500, 0, 2500) * lookWarmth      // cool look, cool light
        }
        return 0
    }

    public static func apply(
        to image: CIImage,
        cube: CameraPreparedLUTCube,
        context: CameraLUTSensorContext,
        amount: Double,
        canvas: CGRect
    ) -> CIImage {
        var output = image
        let correction = warmthCorrection(lookWarmth: lookWarmth(cube), colorTemperature: context.colorTemperature) * amount
        if abs(correction) > 0.002 {
            // Channel gains, like a white-balance move: red down, blue up, green untouched. Gains scale
            // with brightness, so blacks stay black (an offset turned dark hair blue in linear light).
            // The warmth is a difference at mid grey (0.5), so the relative change is about twice it.
            let k = min(0.35, 1.6 * abs(correction)) * (correction > 0 ? 1 : -1)
            output = output.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1 - k, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 1 + k, w: 0)
            ]).applyingFilter("CIColorClamp")
        }
        let noise = noiseWeight(iso: context.iso) * amount
        if noise > 0.01, !canvas.isInfinite {
            let calmer = output.applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 1 - 0.55 * noise
            ])
            // Shadow mask from luminance: 1 in the deep shadows, 0 from about 40 % grey (sRGB) up — CI works in linear light.
            let shadows = output
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: -0.2126 * 8.0, y: -0.7152 * 8.0, z: -0.0722 * 8.0, w: 0),
                    "inputGVector": CIVector(x: -0.2126 * 8.0, y: -0.7152 * 8.0, z: -0.0722 * 8.0, w: 0),
                    "inputBVector": CIVector(x: -0.2126 * 8.0, y: -0.7152 * 8.0, z: -0.0722 * 8.0, w: 0),
                    "inputBiasVector": CIVector(x: 1.0, y: 1.0, z: 1.0, w: 0)
                ])
                .applyingFilter("CIColorClamp")
            output = calmer.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: output, kCIInputMaskImageKey: shadows
            ]).cropped(to: canvas)
        }
        return output
    }
}

/// SENSLUT1101: the live sensor state for streams (preview, and the take's state for video export),
/// updated by the capture service a few times a second.
public final class CameraLUTSensorState: @unchecked Sendable {
    public static let shared = CameraLUTSensorState()
    private let lock = NSLock()
    private var value: CameraLUTSensorContext?

    public var current: CameraLUTSensorContext? { lock.withLock { value } }

    public func update(_ context: CameraLUTSensorContext?) {
        lock.withLock { value = context }
    }
}
