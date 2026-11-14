import Foundation

// MERGEHZ1113: what Horizon did to one Multi Photo picture before it was stored, so the wide +
// ultra-wide merge can place and straighten a levelled pair as it does an untouched one.
//
// `HorizonLeveling.level` works on the stored raster (the picture as the sensor delivers it, EXIF tag
// kept): it turns the raster about its centre by `rollRadians` with
// `CGAffineTransform.rotated(by:)` in Core Image's space (origin bottom-left, y UP), where a positive
// angle is counter-clockwise, and then cuts a centred window out of it WITHOUT resampling. So:
// - the pixel scale is unchanged (the zoom ratio between two levelled lenses is what it was);
// - the picture is smaller, so a length given as a fraction of the long side must use the long side
//   BEFORE levelling (`sourceLongSide`);
// - a vector v from the picture's centre becomes R(roll) * v. In the y-UP space that is
//       (x cos - y sin, x sin + y cos).
//   The sensor frame used by `MultiPhotoMergeAdjustment` and the lens table has y DOWN
//   (y_down = -y_up), which turns the same rotation into
//       x' =  x cos + y sin
//       y' = -x sin + y cos
//   Both lines follow from `level`'s own transform; no device convention is involved.
// - turning the raster upright by its EXIF orientation is a rotation (1, 3, 6, 8), which commutes
//   with R(roll), or a mirror (2, 4, 5, 7), which reverses the sense of the angle.

public struct MultiPhotoHorizonLeveling: Codable, Equatable, Sendable {
    /// The angle `HorizonLeveling.level` turned the stored raster by (after the 0.5 degree rule and the
    /// fixed-crop clamp). Zero when only the fixed crop was cut.
    public let rollRadians: Double
    /// Stored raster size in pixels before levelling.
    public let sourceWidth: Int
    public let sourceHeight: Int

    public init(rollRadians: Double, sourceWidth: Int, sourceHeight: Int) {
        self.rollRadians = rollRadians.isFinite ? rollRadians : 0
        self.sourceWidth = max(0, sourceWidth)
        self.sourceHeight = max(0, sourceHeight)
    }

    public var isUsable: Bool { sourceWidth > 1 && sourceHeight > 1 }
    public var sourceLongSide: Double { Double(max(sourceWidth, sourceHeight)) }
    public var rollDegrees: Double { rollRadians * 180 / .pi }

    /// The size before levelling as it appears once the picture is turned upright.
    public func uprightSourceSize(exifOrientation: Int) -> (width: Double, height: Double) {
        (5...8).contains(exifOrientation)
            ? (Double(sourceHeight), Double(sourceWidth))
            : (Double(sourceWidth), Double(sourceHeight))
    }

    /// A vector from the centre of the stored raster (sensor frame: x right, y down) as it is after levelling.
    public static func levelledSensorVector(
        x: Double, y: Double, rollRadians roll: Double
    ) -> (x: Double, y: Double) {
        guard roll != 0, roll.isFinite else { return (x, y) }
        return (x * cos(roll) + y * sin(roll), -x * sin(roll) + y * cos(roll))
    }

    /// The inverse: a vector measured on the levelled raster, as it was before levelling.
    public static func unlevelledSensorVector(
        x: Double, y: Double, rollRadians roll: Double
    ) -> (x: Double, y: Double) {
        levelledSensorVector(x: x, y: y, rollRadians: -roll)
    }

    /// The same for a vector of the upright picture (x right, y down): a mirrored orientation
    /// reverses the sense of the angle.
    public static func levelledUprightVector(
        x: Double, y: Double, rollRadians roll: Double, exifOrientation: Int
    ) -> (x: Double, y: Double) {
        let mirrored = [2, 4, 5, 7].contains(exifOrientation)
        return levelledSensorVector(x: x, y: y, rollRadians: mirrored ? -roll : roll)
    }
}

extension MultiPhotoMergeAdjustment {
    /// `registrationOffset(ultraWideWidth:ultraWideHeight:exifOrientation:)` for an ultra-wide picture
    /// that Horizon levelled: `width` x `height` is the levelled upright picture. The stored offset is
    /// turned by the applied roll and measured in the pixels of the picture before levelling.
    /// `leveling == nil` is the untouched picture, exactly as before.
    public func registrationOffset(
        ultraWideWidth width: Double,
        ultraWideHeight height: Double,
        exifOrientation: Int,
        leveling: MultiPhotoHorizonLeveling?
    ) -> (x: Double, y: Double) {
        guard let leveling, leveling.isUsable else {
            return registrationOffset(
                ultraWideWidth: width, ultraWideHeight: height, exifOrientation: exifOrientation
            )
        }
        guard width > 0, height > 0 else { return (0, 0) }
        let levelled = MultiPhotoHorizonLeveling.levelledSensorVector(
            x: offsetX, y: offsetY, rollRadians: leveling.rollRadians
        )
        let upright = Self.uprightVector(fromSensorX: levelled.x, y: levelled.y, exifOrientation: exifOrientation)
        let longSide = leveling.sourceLongSide
        return (upright.x * longSide / width, -upright.y * longSide / height)
    }

    /// The inverse of `registrationOffset(…leveling:)`: a position in the merge's own terms (fraction of
    /// the picture's width, x right, and of its height, y UP) as an offset in the sensor frame of the
    /// picture before levelling, a fraction of its long side.
    public static func sensorOffset(
        fromRegistrationX x: Double,
        y: Double,
        ultraWideWidth width: Double,
        ultraWideHeight height: Double,
        exifOrientation: Int,
        leveling: MultiPhotoHorizonLeveling? = nil
    ) -> (x: Double, y: Double) {
        let usable = leveling.flatMap { $0.isUsable ? $0 : nil }
        let longSide = usable?.sourceLongSide ?? max(width, height)
        guard longSide > 0 else { return (0, 0) }
        let sensor = sensorVector(
            fromUprightX: x * width / longSide, y: -y * height / longSide, exifOrientation: exifOrientation
        )
        guard let usable else { return sensor }
        return MultiPhotoHorizonLeveling.unlevelledSensorVector(
            x: sensor.x, y: sensor.y, rollRadians: usable.rollRadians
        )
    }
}
