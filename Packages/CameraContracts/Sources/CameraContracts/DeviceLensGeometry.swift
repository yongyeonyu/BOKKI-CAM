import Foundation

// DEVCAL1113: what one phone itself reports about its rear lenses, and the wide + ultra-wide merge
// defaults worked out from it. Every unit is calibrated at the factory, so these values differ from
// phone to phone; the per-model table (`WideExtendedCompositionPolicy.measuredZoomRatios`) is only the
// fallback for a phone that has not reported yet.
//
// Frames (the same ones `MultiPhotoMergeAdjustment` uses):
// - Picture: the frame as the sensor delivers it (landscape, not rotated, not mirrored), origin at the
//   upper left, x right, y down. The intrinsic matrix is given in this frame
//   (`kCMSampleBufferAttachmentKey_CameraIntrinsicMatrix`: "The origin is the upper left of the frame").
// - Camera: the pinhole frame the intrinsic matrix projects from, u = fx * X / Z + cx and
//   v = fy * Y / Z + cy. With fx, fy > 0 this is X towards picture-right, Y towards picture-down,
//   Z out of the lens.

/// One lens' intrinsic matrix as delivered with a preview frame.
public struct LensIntrinsicsReading: Codable, Equatable, Sendable {
    /// Focal length in pixels of the frame the matrix came with.
    public let focalLengthX: Double
    public let focalLengthY: Double
    /// Optical centre in pixels from the frame's upper left.
    public let principalPointX: Double
    public let principalPointY: Double
    public let frameWidth: Int
    public let frameHeight: Int
    /// `AVCaptureDevice.lensPosition` when the frame was read (0…1); the focal length follows focus.
    public let lensPosition: Double?
    /// Host uptime in seconds when the frame was read.
    public let uptimeSeconds: Double

    public init(
        focalLengthX: Double,
        focalLengthY: Double,
        principalPointX: Double,
        principalPointY: Double,
        frameWidth: Int,
        frameHeight: Int,
        lensPosition: Double? = nil,
        uptimeSeconds: Double
    ) {
        self.focalLengthX = focalLengthX
        self.focalLengthY = focalLengthY
        self.principalPointX = principalPointX
        self.principalPointY = principalPointY
        self.frameWidth = frameWidth
        self.frameHeight = frameHeight
        self.lensPosition = lensPosition
        self.uptimeSeconds = uptimeSeconds
    }

    /// Positive, finite, and an optical centre inside the frame.
    public var isSane: Bool {
        guard frameWidth > 1, frameHeight > 1,
              focalLengthX.isFinite, focalLengthY.isFinite, focalLengthX > 0, focalLengthY > 0,
              principalPointX.isFinite, principalPointY.isFinite else { return false }
        return (0...Double(frameWidth)).contains(principalPointX)
            && (0...Double(frameHeight)).contains(principalPointY)
    }

    public func isFresh(at uptime: Double, maximumAge: Double = DeviceLensGeometry.maximumReadingAgeSeconds) -> Bool {
        uptimeSeconds.isFinite && uptime.isFinite && uptime - uptimeSeconds <= maximumAge
            && uptime - uptimeSeconds >= -maximumAge
    }
}

/// `AVCaptureDevice.extrinsicMatrix(from:to:)`: X_to = R * X_from + t.
public struct LensExtrinsics: Codable, Equatable, Sendable {
    /// 3x3 rotation, column-major (nine values).
    public let rotation: [Double]
    /// Millimetres.
    public let translation: [Double]

    public init(rotation: [Double], translation: [Double]) {
        self.rotation = rotation
        self.translation = translation
    }

    /// The matrix's twelve values, column by column: three rotation columns, then the translation.
    public init?(columnMajor values: [Double]) {
        guard values.count == 12 else { return nil }
        self.init(rotation: Array(values[0..<9]), translation: Array(values[9..<12]))
    }

    /// Finite, and close enough to a rotation (columns of unit length, right-handed).
    public var isSane: Bool {
        guard rotation.count == 9, translation.count == 3,
              rotation.allSatisfy(\.isFinite), translation.allSatisfy(\.isFinite) else { return false }
        for column in 0..<3 {
            let length = (0..<3).reduce(0.0) { $0 + rotation[column * 3 + $1] * rotation[column * 3 + $1] }
            guard abs(length - 1) < 0.02 else { return false }
        }
        let r = rotation
        let determinant = r[0] * (r[4] * r[8] - r[7] * r[5])
            - r[3] * (r[1] * r[8] - r[7] * r[2])
            + r[6] * (r[1] * r[5] - r[4] * r[2])
        return abs(determinant - 1) < 0.05
    }

    /// A direction (or a point with `subtractingTranslation`) of the "to" camera in the "from" camera's
    /// frame: R^T * (v - t).
    public func inFromFrame(
        _ vector: (x: Double, y: Double, z: Double), subtractingTranslation: Bool = false
    ) -> (x: Double, y: Double, z: Double) {
        let r = rotation
        let x = vector.x - (subtractingTranslation ? translation[0] : 0)
        let y = vector.y - (subtractingTranslation ? translation[1] : 0)
        let z = vector.z - (subtractingTranslation ? translation[2] : 0)
        return (
            r[0] * x + r[1] * y + r[2] * z,
            r[3] * x + r[4] * y + r[5] * z,
            r[6] * x + r[7] * y + r[8] * z
        )
    }
}

/// The latest values the capture service holds; fixed fields so a preview frame does not allocate.
public struct DeviceLensGeometrySnapshot: Codable, Equatable, Sendable {
    public var deviceModel: String
    public var wide: LensIntrinsicsReading?
    public var ultraWide: LensIntrinsicsReading?
    public var telephoto: LensIntrinsicsReading?
    /// Static factory values, read once per session graph.
    public var ultraWideToWide: LensExtrinsics?
    public var telephotoToWide: LensExtrinsics?

    public init(
        deviceModel: String = WideExtendedCompositionPolicy.currentDeviceModel,
        wide: LensIntrinsicsReading? = nil,
        ultraWide: LensIntrinsicsReading? = nil,
        telephoto: LensIntrinsicsReading? = nil,
        ultraWideToWide: LensExtrinsics? = nil,
        telephotoToWide: LensExtrinsics? = nil
    ) {
        self.deviceModel = deviceModel
        self.wide = wide
        self.ultraWide = ultraWide
        self.telephoto = telephoto
        self.ultraWideToWide = ultraWideToWide
        self.telephotoToWide = telephotoToWide
    }

    public mutating func setIntrinsics(_ reading: LensIntrinsicsReading?, for role: MultiCameraRole) {
        switch role {
        case .backWide: wide = reading
        case .backUltraWide: ultraWide = reading
        case .backTelephoto: telephoto = reading
        default: break
        }
    }
}

public enum DeviceLensGeometry {
    /// A reading older than this is not "live": the lens may have refocused since.
    public static let maximumReadingAgeSeconds = 2.0

    /// Wide / ultra-wide size ratio from the two focal lengths, each as a fraction of its own frame's
    /// width, so feeds of different sizes compare. `nil` unless both readings are sane, fresh at
    /// `uptime` (`nil` = not checked), of the same shape within 1%, and the ratio is one the merge accepts.
    public static func zoomRatio(
        wide: LensIntrinsicsReading?,
        ultraWide: LensIntrinsicsReading?,
        uptime: Double? = nil
    ) -> Double? {
        guard let wide, let ultraWide, usable(wide, ultraWide, uptime: uptime) else { return nil }
        let ratio = (wide.focalLengthX / Double(wide.frameWidth))
            / (ultraWide.focalLengthX / Double(ultraWide.frameWidth))
        guard ratio.isFinite, WideExtendedCompositionPolicy.zoomRatioRange.contains(ratio) else { return nil }
        return ratio
    }

    /// Where the centre of the wide picture lands in the ultra-wide picture, measured from the
    /// ultra-wide picture's centre, for a subject far away. Same convention as
    /// `MultiPhotoMergeAdjustment.offsetX / offsetY`: sensor frame, x right, y down, a fraction of the
    /// ultra-wide picture's long side.
    ///
    /// Derivation (pinhole, subject at infinity so the distance between the lenses drops out):
    /// 1. The centre pixel of the wide picture, (Ww/2, Hw/2), looks along
    ///        d_w = ((Ww/2 - cx_w) / fx_w, (Hw/2 - cy_w) / fy_w, 1)          (wide camera frame)
    ///    which is the optical axis (0, 0, 1) when the optical centre is the picture's centre.
    /// 2. `extrinsicMatrix(from: ultraWide, to: wide)` gives X_w = R * X_u + t, so a direction goes back
    ///    with the transpose:  d_u = R^T * d_w                                (ultra-wide camera frame)
    /// 3. The ultra-wide projects it to
    ///        u = fx_u * d_u.x / d_u.z + cx_u,   v = fy_u * d_u.y / d_u.z + cy_u
    /// 4. offset = ((u - Wu/2), (v - Hu/2)) / max(Wu, Hu)
    ///
    /// To first order this is three terms, per axis:
    ///        + (cx_u - Wu/2)                    the ultra-wide's own optical centre
    ///        - (cx_w - Ww/2) * fx_u / fx_w      the wide's optical centre, shrunk by the zoom ratio
    ///        + fx_u * (R^T e_z)                 the angle between the two optical axes
    ///
    /// Signs. The first two terms follow from the intrinsic matrix alone and its documented origin
    /// (upper left): a wide whose optical centre is right of its picture centre has its picture centre
    /// LEFT of the axis, hence the minus. The third term uses the documented direction of the matrix
    /// (X_to = [R | t] * X_from) and assumes the extrinsic's camera axes are the intrinsic matrix's own
    /// (X picture-right, Y picture-down, Z forward). Apple's headers do not state that last part, so the
    /// rotation term's sign is what `wide_extended_device_check` has to confirm on a phone.
    ///
    /// The distance between the lenses (t) is NOT included: its effect depends on how far the subject
    /// is (`parallaxPerInverseMetre`). The wide's optical centre also moves with optical stabilisation,
    /// so the second term is only as steady as the frame it was read from.
    ///
    /// `ultraWideToWide == nil` leaves the rotation out (principal points only) when
    /// `requiresRotation` is false; by default the offset is then unknown.
    public static func wideCentreOffset(
        wide: LensIntrinsicsReading?,
        ultraWide: LensIntrinsicsReading?,
        ultraWideToWide: LensExtrinsics?,
        uptime: Double? = nil,
        requiresRotation: Bool = true
    ) -> (x: Double, y: Double)? {
        guard let wide, let ultraWide, usable(wide, ultraWide, uptime: uptime) else { return nil }
        var direction = (
            x: (Double(wide.frameWidth) / 2 - wide.principalPointX) / wide.focalLengthX,
            y: (Double(wide.frameHeight) / 2 - wide.principalPointY) / wide.focalLengthY,
            z: 1.0
        )
        if let ultraWideToWide, ultraWideToWide.isSane {
            direction = ultraWideToWide.inFromFrame(direction)
        } else if requiresRotation {
            return nil
        }
        guard direction.z.isFinite, direction.z > 0.5 else { return nil }
        let u = ultraWide.focalLengthX * direction.x / direction.z + ultraWide.principalPointX
        let v = ultraWide.focalLengthY * direction.y / direction.z + ultraWide.principalPointY
        let longSide = Double(max(ultraWide.frameWidth, ultraWide.frameHeight))
        let x = (u - Double(ultraWide.frameWidth) / 2) / longSide
        let y = (v - Double(ultraWide.frameHeight) / 2) / longSide
        // Beyond what the user's own adjustment may reach, the reading is not believed.
        guard x.isFinite, y.isFinite,
              abs(x) <= MultiPhotoMergeAdjustment.offsetLimit,
              abs(y) <= MultiPhotoMergeAdjustment.offsetLimit else { return nil }
        return (x, y)
    }

    /// How the centre offset changes for a subject on the wide's optical axis at a distance of
    /// 1 / (this many metres): offset(distance) = `wideCentreOffset` + this / distanceInMetres. Same
    /// frame and unit as the offset. The wide lens sits at -R^T * t in the ultra-wide camera's frame,
    /// and a near subject is pulled towards it.
    public static func parallaxPerInverseMetre(
        ultraWide: LensIntrinsicsReading?,
        ultraWideToWide: LensExtrinsics?
    ) -> (x: Double, y: Double)? {
        guard let ultraWide, ultraWide.isSane, let ultraWideToWide, ultraWideToWide.isSane else { return nil }
        let position = ultraWideToWide.inFromFrame((0, 0, 0), subtractingTranslation: true)
        let longSide = Double(max(ultraWide.frameWidth, ultraWide.frameHeight))
        return (
            ultraWide.focalLengthX * position.x / 1000 / longSide,
            ultraWide.focalLengthY * position.y / 1000 / longSide
        )
    }

    /// Direction in the ultra-wide picture (x right, y down, unit length) in which the wide lens sits,
    /// and the distance between the two lenses across the optical axis in millimetres. Diagnostics only.
    public static func baselineDirection(
        ultraWideToWide: LensExtrinsics?
    ) -> (x: Double, y: Double, millimetres: Double)? {
        guard let ultraWideToWide, ultraWideToWide.isSane else { return nil }
        let position = ultraWideToWide.inFromFrame((0, 0, 0), subtractingTranslation: true)
        let length = (position.x * position.x + position.y * position.y).squareRoot()
        guard length.isFinite, length > 0.000_001 else { return nil }
        return (position.x / length, position.y / length, length)
    }

    private static func usable(
        _ wide: LensIntrinsicsReading, _ ultraWide: LensIntrinsicsReading, uptime: Double?
    ) -> Bool {
        guard wide.isSane, ultraWide.isSane else { return false }
        if let uptime {
            guard wide.isFresh(at: uptime), ultraWide.isFresh(at: uptime) else { return false }
        }
        let wideAspect = Double(wide.frameWidth) / Double(wide.frameHeight)
        let ultraWideAspect = Double(ultraWide.frameWidth) / Double(ultraWide.frameHeight)
        return abs(wideAspect / ultraWideAspect - 1) <= 0.01
    }
}

/// One phone's own merge defaults, as stored between launches.
public struct DeviceLensDefaults: Codable, Equatable, Sendable {
    public static let deviceSource = "device"
    /// UserDefaults key (a JSON string).
    public static let defaultsKey = "camera.multiPhoto.deviceLensDefaults"
    /// UWGDC1119: the ultra-wide's focal length differs with its own geometric correction (iPhone 11 Pro,
    /// 11/19: the live wide/ultra-wide ratio is about 1.94 with it on and 2.00 with it off), so the kept
    /// reading is stored per state; one state's value is never used for the other.
    public static func defaultsKey(ultraWideCorrectionEnabled: Bool) -> String {
        ultraWideCorrectionEnabled ? defaultsKey : defaultsKey + ".uncorrected"
    }
    /// Launch / defaults switch: YES lets the device's centre offset move the merge. Off until the
    /// offset's sign is confirmed on a phone.
    public static let centreOffsetSwitchKey = "camera.multiPhoto.deviceCentreOffset"
    /// A stored value is rewritten within a session only when the ratio moved by more than this.
    public static let storeRatioTolerance = 0.002

    /// Wide / ultra-wide size ratio.
    public let zoomRatio: Double
    /// `DeviceLensGeometry.wideCentreOffset`; `nil` when the phone did not report the angle between its lenses.
    public let offsetX: Double?
    public let offsetY: Double?
    public let source: String
    public let deviceModel: String
    /// Seconds since 1970.
    public let readAt: Double
    /// The numbers the values were worked out from.
    public let raw: DeviceLensGeometrySnapshot?

    public init(
        zoomRatio: Double,
        offsetX: Double? = nil,
        offsetY: Double? = nil,
        source: String = DeviceLensDefaults.deviceSource,
        deviceModel: String,
        readAt: Double,
        raw: DeviceLensGeometrySnapshot? = nil
    ) {
        self.zoomRatio = zoomRatio
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.source = source
        self.deviceModel = deviceModel
        self.readAt = readAt
        self.raw = raw
    }

    /// From what the capture service holds right now; `nil` unless the ratio can be read from fresh values.
    public init?(snapshot: DeviceLensGeometrySnapshot, uptime: Double, readAt: Double) {
        guard let ratio = DeviceLensGeometry.zoomRatio(
            wide: snapshot.wide, ultraWide: snapshot.ultraWide, uptime: uptime
        ) else { return nil }
        let offset = DeviceLensGeometry.wideCentreOffset(
            wide: snapshot.wide, ultraWide: snapshot.ultraWide,
            ultraWideToWide: snapshot.ultraWideToWide, uptime: uptime
        )
        self.init(
            zoomRatio: ratio, offsetX: offset?.x, offsetY: offset?.y,
            deviceModel: snapshot.deviceModel, readAt: readAt, raw: snapshot
        )
    }

    /// Usable as this phone's default: read from a device of `deviceModel`, with a ratio the merge accepts.
    public func isValid(for deviceModel: String) -> Bool {
        source == Self.deviceSource && self.deviceModel == deviceModel
            && zoomRatio.isFinite && WideExtendedCompositionPolicy.zoomRatioRange.contains(zoomRatio)
            && (offsetX ?? 0).isFinite && (offsetY ?? 0).isFinite
    }

    /// Whether `self` should replace what is stored (`stored`, last written this session or `nil`).
    public func shouldStore(replacing stored: DeviceLensDefaults?) -> Bool {
        guard let stored, stored.deviceModel == deviceModel, stored.zoomRatio > 0 else { return true }
        return abs(zoomRatio / stored.zoomRatio - 1) > Self.storeRatioTolerance
    }

    public var jsonString: String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) }
    }

    public init?(jsonString string: String?) {
        guard let string, let data = string.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(DeviceLensDefaults.self, from: data) else { return nil }
        self = decoded
    }
}

/// The device values one merge (and the merge preview) runs on, carried by the calibration profile.
public struct MultiPhotoDeviceLensBase: Codable, Equatable, Sendable {
    public enum Origin: String, Codable, Sendable {
        /// Read from the running preview at this moment.
        case live
        /// The last reading kept from an earlier moment or launch.
        case stored
    }

    public let defaults: DeviceLensDefaults
    public let origin: Origin
    /// `true` when the device's centre offset is the base the user's offset is added to.
    public let usesCentreOffset: Bool

    public init(defaults: DeviceLensDefaults, origin: Origin, usesCentreOffset: Bool = false) {
        self.defaults = defaults
        self.origin = origin
        self.usesCentreOffset = usesCentreOffset
    }

    /// Live reading first, then the stored one; either must belong to `deviceModel`.
    public static func resolved(
        live: DeviceLensDefaults?,
        stored: DeviceLensDefaults?,
        deviceModel: String,
        usesCentreOffset: Bool
    ) -> MultiPhotoDeviceLensBase? {
        if let live, live.isValid(for: deviceModel) {
            return MultiPhotoDeviceLensBase(defaults: live, origin: .live, usesCentreOffset: usesCentreOffset)
        }
        if let stored, stored.isValid(for: deviceModel) {
            return MultiPhotoDeviceLensBase(defaults: stored, origin: .stored, usesCentreOffset: usesCentreOffset)
        }
        return nil
    }

    /// `true` when the merge preview would visibly change: the ratio by more than 0.05%, or the applied
    /// centre offset by more than half an adjustment step.
    public func isNoticeablyDifferent(from other: MultiPhotoDeviceLensBase?) -> Bool {
        guard let other, let ratio = zoomRatio, let otherRatio = other.zoomRatio else { return true }
        if abs(ratio / otherRatio - 1) > 0.0005 { return true }
        let offset = appliedCentreOffset, otherOffset = other.appliedCentreOffset
        let limit = MultiPhotoMergeAdjustment.offsetStep / 2
        return abs(offset.x - otherOffset.x) > limit || abs(offset.y - otherOffset.y) > limit
    }

    /// The ratio, when it is one the merge accepts.
    public var zoomRatio: Double? {
        let ratio = defaults.zoomRatio
        return ratio.isFinite && WideExtendedCompositionPolicy.zoomRatioRange.contains(ratio) ? ratio : nil
    }

    /// The centre offset the merge starts from (sensor frame, fraction of the long side); zero while the
    /// switch is off or the phone did not report one.
    public var appliedCentreOffset: (x: Double, y: Double) {
        guard usesCentreOffset, let x = defaults.offsetX, let y = defaults.offsetY,
              x.isFinite, y.isFinite else { return (0, 0) }
        return (x, y)
    }

    /// Where the wide is placed: the device's offset (when applied) plus the user's own. Size and k1 are
    /// the user's, untouched.
    public func placement(adding adjustment: MultiPhotoMergeAdjustment) -> MultiPhotoMergeAdjustment {
        let base = appliedCentreOffset
        guard base.x != 0 || base.y != 0 else { return adjustment }
        return MultiPhotoMergeAdjustment(
            offsetX: adjustment.offsetX + base.x,
            offsetY: adjustment.offsetY + base.y,
            scale: adjustment.scale,
            ultraWideK1Delta: adjustment.ultraWideK1Delta
        )
    }

    /// Log fields recorded with every merge.
    public var diagnosticFields: [String: String] {
        Self.diagnosticFields(for: self)
    }

    /// `device_source` is `none` without a reading.
    public static func diagnosticFields(for base: MultiPhotoDeviceLensBase?) -> [String: String] {
        func number(_ value: Double?, _ digits: Int) -> String {
            guard let value, value.isFinite else { return "none" }
            return String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), value)
        }
        guard let base else {
            return [
                "device_source": "none", "device_zoom_ratio": "none",
                "device_offset_x": "none", "device_offset_y": "none",
                "device_offset_applied": "false", "wide_lens_position": "none"
            ]
        }
        return [
            "device_source": base.origin.rawValue,
            "device_zoom_ratio": number(base.defaults.zoomRatio, 4),
            "device_offset_x": number(base.defaults.offsetX, 5),
            "device_offset_y": number(base.defaults.offsetY, 5),
            "device_offset_applied": String(base.usesCentreOffset && base.defaults.offsetX != nil),
            "wide_lens_position": number(base.defaults.raw?.wide?.lensPosition, 4)
        ]
    }
}
