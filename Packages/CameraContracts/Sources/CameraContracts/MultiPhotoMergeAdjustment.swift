import Foundation

// MERGEADJ1113: the user's own correction for the wide + ultra-wide merge, set by eye on the merge
// preview and applied to the preview and to the saved photo alike.
//
// Frames:
// - Sensor frame: the picture as the sensor delivers it (landscape), x right, y down. The two lenses
//   are fixed to the phone body, so the offset is stored here and does not depend on how the phone is held.
// - Upright frame: the sensor picture turned by an EXIF orientation (a photo's own tag, or the turn the
//   preview draws with), x right, y down.
// Offsets are a fraction of the ultra-wide picture's long side in both frames, so a turn only swaps
// and negates the two numbers.

public struct MultiPhotoMergeAdjustment: Codable, Equatable, Sendable {
    public enum Field: String, CaseIterable, Sendable {
        case offsetX
        case offsetY
        case scale
        case ultraWideK1Delta
    }

    /// One press: 0.0005 of the long side, about 2 px on a 4032 px photo.
    public static let offsetStep = 0.0005
    public static let scaleStep = 0.001
    public static let k1Step = 0.005
    public static let offsetLimit = 0.05
    public static let scaleRange: ClosedRange<Double> = 0.95...1.05
    public static let k1DeltaLimit = 0.30
    /// Long side the offsets are shown against ("+6 px").
    public static let displayLongSidePixels = 4032.0
    /// UserDefaults key (a JSON string); also read from a launch argument of the same name.
    public static let defaultsKey = "camera.multiPhoto.mergeAdjustment"

    /// Centre of the wide relative to the centre of the ultra-wide, sensor frame, fraction of the
    /// ultra-wide picture's long side. 0 = the sensor centre.
    public let offsetX: Double
    public let offsetY: Double
    /// Multiplier on the wide / ultra-wide zoom ratio.
    public let scale: Double
    /// Added to the lens table's k1 for the ultra-wide.
    public let ultraWideK1Delta: Double

    public static let identity = MultiPhotoMergeAdjustment()

    public init(offsetX: Double = 0, offsetY: Double = 0, scale: Double = 1, ultraWideK1Delta: Double = 0) {
        func clamped(_ value: Double, _ range: ClosedRange<Double>, fallback: Double) -> Double {
            value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : fallback
        }
        self.offsetX = clamped(offsetX, -Self.offsetLimit...Self.offsetLimit, fallback: 0)
        self.offsetY = clamped(offsetY, -Self.offsetLimit...Self.offsetLimit, fallback: 0)
        self.scale = clamped(scale, Self.scaleRange, fallback: 1)
        self.ultraWideK1Delta = clamped(ultraWideK1Delta, -Self.k1DeltaLimit...Self.k1DeltaLimit, fallback: 0)
    }

    private enum CodingKeys: String, CodingKey {
        case offsetX, offsetY, scale, ultraWideK1Delta
    }

    /// A missing value is the default, and every value is clamped.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            offsetX: try values.decodeIfPresent(Double.self, forKey: .offsetX) ?? 0,
            offsetY: try values.decodeIfPresent(Double.self, forKey: .offsetY) ?? 0,
            scale: try values.decodeIfPresent(Double.self, forKey: .scale) ?? 1,
            ultraWideK1Delta: try values.decodeIfPresent(Double.self, forKey: .ultraWideK1Delta) ?? 0
        )
    }

    public var isIdentity: Bool { self == .identity }

    // MARK: Steps

    /// Moves one value by whole steps. The result is always `index * step` (for `scale`, `1 + index * step`),
    /// so any number of presses up and down lands on the same values again.
    public func stepped(_ field: Field, by steps: Int) -> MultiPhotoMergeAdjustment {
        func moved(_ value: Double, origin: Double, step: Double, limit: Int) -> Double {
            let current = Int(((value - origin) / step).rounded())
            let index = min(max(current + steps, -limit), limit)
            return origin + Double(index) * step
        }
        let offsetSteps = Int((Self.offsetLimit / Self.offsetStep).rounded())
        switch field {
        case .offsetX:
            return MultiPhotoMergeAdjustment(
                offsetX: moved(offsetX, origin: 0, step: Self.offsetStep, limit: offsetSteps),
                offsetY: offsetY, scale: scale, ultraWideK1Delta: ultraWideK1Delta
            )
        case .offsetY:
            return MultiPhotoMergeAdjustment(
                offsetX: offsetX,
                offsetY: moved(offsetY, origin: 0, step: Self.offsetStep, limit: offsetSteps),
                scale: scale, ultraWideK1Delta: ultraWideK1Delta
            )
        case .scale:
            let limit = Int(((Self.scaleRange.upperBound - 1) / Self.scaleStep).rounded())
            return MultiPhotoMergeAdjustment(
                offsetX: offsetX, offsetY: offsetY,
                scale: moved(scale, origin: 1, step: Self.scaleStep, limit: limit),
                ultraWideK1Delta: ultraWideK1Delta
            )
        case .ultraWideK1Delta:
            let limit = Int((Self.k1DeltaLimit / Self.k1Step).rounded())
            return MultiPhotoMergeAdjustment(
                offsetX: offsetX, offsetY: offsetY, scale: scale,
                ultraWideK1Delta: moved(ultraWideK1Delta, origin: 0, step: Self.k1Step, limit: limit)
            )
        }
    }

    /// Moves the wide by whole steps right (`right`) and down (`down`) as seen in a picture turned
    /// upright by `exifOrientation`.
    public func steppedUpright(right: Int, down: Int, exifOrientation: Int) -> MultiPhotoMergeAdjustment {
        let sensor = Self.sensorVector(
            fromUprightX: Double(right), y: Double(down), exifOrientation: exifOrientation
        )
        return stepped(.offsetX, by: Int(sensor.x.rounded())).stepped(.offsetY, by: Int(sensor.y.rounded()))
    }

    // MARK: Frames

    /// The offset as it appears in a picture turned upright by `exifOrientation` (x right, y down).
    public func uprightOffset(exifOrientation: Int) -> (x: Double, y: Double) {
        Self.uprightVector(fromSensorX: offsetX, y: offsetY, exifOrientation: exifOrientation)
    }

    /// A displacement of the sensor picture as it appears once the picture is turned upright. The linear
    /// part of `LensDistortionGeometry.orientedPoint`, in one unit for both axes.
    public static func uprightVector(
        fromSensorX x: Double, y: Double, exifOrientation: Int
    ) -> (x: Double, y: Double) {
        switch exifOrientation {
        case 2: (-x, y)
        case 3: (-x, -y)
        case 4: (x, -y)
        case 5: (y, x)
        case 6: (-y, x)
        case 7: (-y, -x)
        case 8: (y, -x)
        default: (x, y)
        }
    }

    /// The inverse of `uprightVector`.
    public static func sensorVector(
        fromUprightX x: Double, y: Double, exifOrientation: Int
    ) -> (x: Double, y: Double) {
        switch exifOrientation {
        case 2: (-x, y)
        case 3: (-x, -y)
        case 4: (x, -y)
        case 5: (y, x)
        case 6: (y, -x)
        case 7: (-y, -x)
        case 8: (-y, x)
        default: (x, y)
        }
    }

    /// EXIF orientation of a picture drawn turned clockwise by `degrees` (nearest quarter turn, no mirror).
    public static func exifOrientation(clockwiseDegrees degrees: Double) -> Int {
        guard degrees.isFinite else { return 1 }
        let turns = ((Int((degrees / 90).rounded()) % 4) + 4) % 4
        switch turns {
        case 1: return 6
        case 2: return 3
        case 3: return 8
        default: return 1
        }
    }

    // MARK: Merge inputs

    /// Where the merge puts the wide inside an upright ultra-wide picture of `width` x `height` when the
    /// two pictures cannot be matched, in the merge's own terms: a fraction of the ultra-wide's width
    /// (x right) and of its height (y UP).
    public func registrationOffset(
        ultraWideWidth width: Double, ultraWideHeight height: Double, exifOrientation: Int
    ) -> (x: Double, y: Double) {
        guard width > 0, height > 0 else { return (0, 0) }
        let upright = uprightOffset(exifOrientation: exifOrientation)
        let longSide = max(width, height)
        // `0 * n` keeps a zero offset exactly zero, so an untouched adjustment changes nothing.
        return (upright.x * longSide / width, -upright.y * longSide / height)
    }

    /// The ultra-wide's distortion values with the user's k1 change added. `base` is what the lens table
    /// gives for this lens as its pictures are now (`nil` = no entry). A change on a lens without an
    /// entry makes one: centre in the middle, reference = the photo's size (long side first, as the
    /// sensor delivers it). Returns `base` untouched when there is no change, or when the result would
    /// fold the picture over itself.
    public func ultraWideDistortion(
        base: ResolvedLensDistortion?,
        photoWidth: Int,
        photoHeight: Int
    ) -> ResolvedLensDistortion? {
        guard ultraWideK1Delta != 0 else { return base }
        let referenceWidth = base?.referenceWidth ?? max(photoWidth, photoHeight)
        let referenceHeight = base?.referenceHeight ?? min(photoWidth, photoHeight)
        guard referenceWidth > 1, referenceHeight > 1 else { return base }
        let kernel = base?.kernelCoefficients ?? (0, 0, 0)
        let coefficients = [kernel.0 + ultraWideK1Delta, kernel.1, kernel.2]
        let diagonal = (Double(referenceWidth) * Double(referenceWidth)
            + Double(referenceHeight) * Double(referenceHeight)).squareRoot()
        guard LensDistortionGeometry.isMonotonic(
            coefficients: coefficients,
            maximumRadius: diagonal / Double(max(referenceWidth, referenceHeight))
        ) else { return base }
        return ResolvedLensDistortion(
            role: .backUltraWide,
            source: .user,
            version: base?.version ?? LensDistortionTable.currentVersion,
            coefficients: coefficients,
            centerX: base?.centerX ?? 0.5,
            centerY: base?.centerY ?? 0.5,
            referenceWidth: referenceWidth,
            referenceHeight: referenceHeight,
            fitResidualPixels: base?.fitResidualPixels
        )
    }

    // MARK: Storage and readout

    /// JSON as stored under `defaultsKey`.
    public var jsonString: String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) }
    }

    /// `nil` when `string` is not an adjustment.
    public init?(jsonString string: String?) {
        guard let string, let data = string.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(MultiPhotoMergeAdjustment.self, from: data) else { return nil }
        self = decoded
    }

    /// Log fields, the same names the merge records.
    public var diagnosticFields: [String: String] {
        func number(_ value: Double, _ digits: Int) -> String {
            String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), value)
        }
        return [
            "adjust_offset_x": number(offsetX, 4),
            "adjust_offset_y": number(offsetY, 4),
            "adjust_scale": number(scale, 3),
            "adjust_k1_delta": number(ultraWideK1Delta, 3)
        ]
    }

    /// An offset as pixels on a `displayLongSidePixels` photo: "0 px", "+6 px", "-2 px".
    public static func pixelLabel(forOffset offset: Double) -> String {
        let pixels = Int((offset * displayLongSidePixels).rounded())
        return pixels > 0 ? "+\(pixels) px" : "\(pixels) px"
    }
}
