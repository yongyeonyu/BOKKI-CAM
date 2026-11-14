import Foundation

// DISTTABLE1112: per-device, per-lens radial distortion used to straighten a
// lens before two lenses are merged. Stage 1 fills it from what the device
// reports (AVCameraCalibrationData); a chart (stage 2) or a user calibration
// (stage 3) later adds a refinement on top without changing this format.
//
// One model only, the one `CameraMetalImageKernels.radialUndistortion` runs:
// the corrected picture's pixel `p` reads the captured picture at
//     c + d * (1 + k1 s + k2 s^2 + k3 s^3),   d = p - c,   s = |d|^2 / R^2
// where `c` is the distortion centre and `R` is the long side of the picture.

public enum LensDistortionSource: String, Codable, CaseIterable, Hashable, Sendable {
    /// Reported by the device itself.
    case device
    /// Measured from ordinary wide / ultra-wide photo pairs (`LensPairDistortionFitter`), no chart.
    case measured
    /// Measured from a chart.
    case chart
    /// Measured by the user's own calibration.
    case user

    /// A later stage beats an earlier one.
    public var priority: Int {
        switch self {
        case .device: 0
        case .measured: 1
        case .chart: 2
        case .user: 3
        }
    }
}

/// What the picture the values describe had already been through.
public enum LensDistortionImageState: String, Codable, Hashable, Sendable {
    /// Straight from the lens: the device's own geometric correction was off.
    case uncorrected
    /// As delivered with the device's own geometric correction on.
    case deviceCorrected
}

/// Stage 2 / 3 slot: a small correction added to the entry's own values.
public struct LensDistortionRefinement: Codable, Equatable, Sendable {
    public let source: LensDistortionSource
    public let version: String
    /// The pictures the refinement was measured on.
    public let imageState: LensDistortionImageState
    /// Added term by term to the entry's coefficients (same convention).
    public let coefficientDeltas: [Double]
    /// Added to the entry's normalised centre.
    public let centerDeltaX: Double
    public let centerDeltaY: Double
    public let residualPixels: Double?

    public init(
        source: LensDistortionSource,
        version: String,
        imageState: LensDistortionImageState,
        coefficientDeltas: [Double],
        centerDeltaX: Double = 0,
        centerDeltaY: Double = 0,
        residualPixels: Double? = nil
    ) {
        self.source = source
        self.version = version
        self.imageState = imageState
        self.coefficientDeltas = coefficientDeltas.filter(\.isFinite)
        self.centerDeltaX = centerDeltaX.isFinite ? centerDeltaX : 0
        self.centerDeltaY = centerDeltaY.isFinite ? centerDeltaY : 0
        self.residualPixels = residualPixels
    }
}

public struct LensDistortionEntry: Codable, Equatable, Sendable {
    /// Hardware model, for example "iPhone12,3".
    public let deviceModel: String
    public let role: MultiCameraRole
    public let source: LensDistortionSource
    public let version: String
    /// The pictures `coefficients` apply to.
    public let imageState: LensDistortionImageState
    /// k1, k2, k3 in the kernel's convention (see the top of this file).
    public let coefficients: [Double]
    /// Distortion centre as a fraction of the sensor picture, top-left origin, sensor (landscape) orientation.
    public let centerX: Double
    public let centerY: Double
    /// Size the values were measured at; `R` is its long side.
    public let referenceWidth: Int
    public let referenceHeight: Int
    public let focalLengthPixels: Double?
    /// RMS / largest distance between the fitted curve and the reported one, in reference pixels.
    public let fitResidualPixels: Double?
    public let fitMaximumResidualPixels: Double?
    public let refinement: LensDistortionRefinement?

    public init(
        deviceModel: String,
        role: MultiCameraRole,
        source: LensDistortionSource,
        version: String = LensDistortionTable.currentVersion,
        imageState: LensDistortionImageState,
        coefficients: [Double],
        centerX: Double = 0.5,
        centerY: Double = 0.5,
        referenceWidth: Int,
        referenceHeight: Int,
        focalLengthPixels: Double? = nil,
        fitResidualPixels: Double? = nil,
        fitMaximumResidualPixels: Double? = nil,
        refinement: LensDistortionRefinement? = nil
    ) {
        self.deviceModel = deviceModel
        self.role = role
        self.source = source
        self.version = version
        self.imageState = imageState
        self.coefficients = coefficients.filter(\.isFinite)
        self.centerX = centerX.isFinite ? centerX : 0.5
        self.centerY = centerY.isFinite ? centerY : 0.5
        self.referenceWidth = max(0, referenceWidth)
        self.referenceHeight = max(0, referenceHeight)
        self.focalLengthPixels = focalLengthPixels
        self.fitResidualPixels = fitResidualPixels
        self.fitMaximumResidualPixels = fitMaximumResidualPixels
        self.refinement = refinement
    }

    public func refined(by refinement: LensDistortionRefinement?) -> LensDistortionEntry {
        LensDistortionEntry(
            deviceModel: deviceModel, role: role, source: source, version: version, imageState: imageState,
            coefficients: coefficients, centerX: centerX, centerY: centerY,
            referenceWidth: referenceWidth, referenceHeight: referenceHeight,
            focalLengthPixels: focalLengthPixels, fitResidualPixels: fitResidualPixels,
            fitMaximumResidualPixels: fitMaximumResidualPixels, refinement: refinement
        )
    }
}

public struct LensDistortionTable: Codable, Equatable, Sendable {
    public static let currentVersion = "disttable-v1"

    public let version: String
    public let entries: [LensDistortionEntry]

    public init(version: String = LensDistortionTable.currentVersion, entries: [LensDistortionEntry] = []) {
        self.version = version
        self.entries = entries
    }

    public func entry(deviceModel: String, role: MultiCameraRole) -> LensDistortionEntry? {
        entries.first { $0.deviceModel == deviceModel && $0.role == role }
    }

    /// Values shipped with the app; a lens without an entry is merged exactly as before.
    ///
    /// iPhone 11 Pro ultra-wide (11/13): what is left after iOS's own correction, from four pairs of one
    /// room scene with `tune_lens_pair --zoom 1.93 --parallax automatic`: k1 0.080, 0.096, 0.105, 0.106,
    /// error 2.0…3.2 px rms on a 4032 px picture. Only the part across the lenses' baseline (about 67
    /// degrees) could be judged, and the scene was indoors: to be measured again on a far scene.
    public static let bundled = LensDistortionTable(entries: [
        LensDistortionEntry(
            deviceModel: "iPhone12,3", role: .backUltraWide, source: .measured, imageState: .deviceCorrected,
            coefficients: [0.10], referenceWidth: 4032, referenceHeight: 3024, fitResidualPixels: 2.5
        )
    ])
}

/// The values one picture is straightened with.
public struct ResolvedLensDistortion: Codable, Equatable, Sendable {
    public let role: MultiCameraRole
    /// The highest stage that contributed.
    public let source: LensDistortionSource
    public let version: String
    public let coefficients: [Double]
    public let centerX: Double
    public let centerY: Double
    public let referenceWidth: Int
    public let referenceHeight: Int
    public let fitResidualPixels: Double?

    public init(
        role: MultiCameraRole,
        source: LensDistortionSource,
        version: String = LensDistortionTable.currentVersion,
        coefficients: [Double],
        centerX: Double = 0.5,
        centerY: Double = 0.5,
        referenceWidth: Int,
        referenceHeight: Int,
        fitResidualPixels: Double? = nil
    ) {
        self.role = role
        self.source = source
        self.version = version
        self.coefficients = coefficients.filter(\.isFinite)
        self.centerX = centerX.isFinite ? centerX : 0.5
        self.centerY = centerY.isFinite ? centerY : 0.5
        self.referenceWidth = max(0, referenceWidth)
        self.referenceHeight = max(0, referenceHeight)
        self.fitResidualPixels = fitResidualPixels
    }

    /// k1, k2, k3, padded with zeros.
    public var kernelCoefficients: (Double, Double, Double) {
        func value(_ index: Int) -> Double { coefficients.indices.contains(index) ? coefficients[index] : 0 }
        return (value(0), value(1), value(2))
    }

    public var isIdentity: Bool {
        !coefficients.contains { abs($0) > LensDistortionGeometry.negligibleCoefficient }
    }
}

public struct LensDistortionResolution: Equatable, Sendable {
    public enum Reason: String, Sendable {
        case applied
        case noEntry = "no_entry"
        /// The values describe pictures in another state, for example a raw-lens table while the device already corrects.
        case imageStateMismatch = "image_state_mismatch"
        case identity
        case invalid
    }

    public let distortion: ResolvedLensDistortion?
    public let reason: Reason
}

public enum LensDistortionResolver {
    /// - Parameters:
    ///   - live: values the device reported for this lens in this run, if any.
    ///   - imageState: what the pictures to be merged have been through.
    /// A chart or user entry in the table beats live device values; live device values beat a
    /// device entry in the table; the table's refinement stays on top of either.
    public static func resolve(
        table: LensDistortionTable = .bundled,
        deviceModel: String,
        role: MultiCameraRole,
        live: LensDistortionEntry? = nil,
        imageState: LensDistortionImageState
    ) -> LensDistortionResolution {
        let stored = table.entry(deviceModel: deviceModel, role: role)
        let liveEntry = live.flatMap { $0.role == role ? $0 : nil }
        let base: LensDistortionEntry?
        if let stored, let liveEntry {
            base = stored.source.priority > liveEntry.source.priority ? stored : liveEntry
        } else {
            base = stored ?? liveEntry
        }
        guard let base else { return LensDistortionResolution(distortion: nil, reason: .noEntry) }
        let refinement = stored?.refinement ?? liveEntry?.refinement

        var coefficients = [0.0, 0.0, 0.0]
        var centerX = base.centerX
        var centerY = base.centerY
        var source: LensDistortionSource?
        var residual: Double?
        if base.imageState == imageState {
            for (index, value) in base.coefficients.prefix(3).enumerated() { coefficients[index] += value }
            source = base.source
            residual = base.fitResidualPixels
        }
        if let refinement, refinement.imageState == imageState {
            for (index, value) in refinement.coefficientDeltas.prefix(3).enumerated() { coefficients[index] += value }
            centerX += refinement.centerDeltaX
            centerY += refinement.centerDeltaY
            source = source.map { $0.priority >= refinement.source.priority ? $0 : refinement.source }
                ?? refinement.source
            residual = refinement.residualPixels ?? residual
        }
        guard let source else { return LensDistortionResolution(distortion: nil, reason: .imageStateMismatch) }
        guard base.referenceWidth > 1, base.referenceHeight > 1,
              (0...1).contains(centerX), (0...1).contains(centerY) else {
            return LensDistortionResolution(distortion: nil, reason: .invalid)
        }
        let resolved = ResolvedLensDistortion(
            role: role, source: source, version: base.version, coefficients: coefficients,
            centerX: centerX, centerY: centerY,
            referenceWidth: base.referenceWidth, referenceHeight: base.referenceHeight,
            fitResidualPixels: residual
        )
        guard !resolved.isIdentity else { return LensDistortionResolution(distortion: nil, reason: .identity) }
        let diagonal = (Double(base.referenceWidth) * Double(base.referenceWidth)
            + Double(base.referenceHeight) * Double(base.referenceHeight)).squareRoot()
        let radius = Double(max(base.referenceWidth, base.referenceHeight))
        guard LensDistortionGeometry.isMonotonic(coefficients: coefficients, maximumRadius: diagonal / radius) else {
            return LensDistortionResolution(distortion: nil, reason: .invalid)
        }
        return LensDistortionResolution(distortion: resolved, reason: .applied)
    }
}

/// Where the model sits on one delivered picture, in that picture's pixels (top-left origin).
public struct LensDistortionPlacement: Equatable, Sendable {
    public let centerX: Double
    public let centerY: Double
    public let radius: Double
}

/// Top-left origin, in pixels.
public struct LensDistortionRect: Equatable, Sendable {
    public let minX: Double
    public let minY: Double
    public let maxX: Double
    public let maxY: Double

    public var width: Double { maxX - minX }
    public var height: Double { maxY - minY }
}

public enum LensDistortionGeometry {
    public static let negligibleCoefficient = 0.000_001

    /// 1 + k1 s + k2 s^2 + k3 s^3.
    public static func factor(_ coefficients: [Double], s: Double) -> Double {
        var result = 1.0
        var power = s
        for value in coefficients.prefix(3) {
            result += value * power
            power *= s
        }
        return result
    }

    /// True when the warp never folds: the sampled radius `r * factor(r^2)` grows with `r`
    /// from the centre to `maximumRadius` (in units of `R`).
    public static func isMonotonic(coefficients: [Double], maximumRadius: Double, samples: Int = 256) -> Bool {
        guard maximumRadius.isFinite, maximumRadius > 0, coefficients.allSatisfy(\.isFinite) else { return false }
        func value(_ index: Int) -> Double { coefficients.indices.contains(index) ? coefficients[index] : 0 }
        let k1 = value(0), k2 = value(1), k3 = value(2)
        for index in 0...max(1, samples) {
            let radius = maximumRadius * Double(index) / Double(max(1, samples))
            let s = radius * radius
            // d/dr [r f(r^2)] = f(s) + 2 s f'(s)
            let slope = 1 + 3 * k1 * s + 5 * k2 * s * s + 7 * k3 * s * s * s
            guard slope.isFinite, slope > 0.05 else { return false }
        }
        return true
    }

    /// Moves a normalised point of the sensor picture (top-left origin) to where it lands
    /// once the picture is turned upright by its EXIF orientation.
    public static func orientedPoint(x: Double, y: Double, exifOrientation: Int) -> (x: Double, y: Double) {
        switch exifOrientation {
        case 2: (1 - x, y)
        case 3: (1 - x, 1 - y)
        case 4: (x, 1 - y)
        case 5: (y, x)
        case 6: (1 - y, x)
        case 7: (1 - y, 1 - x)
        case 8: (y, 1 - x)
        default: (x, y)
        }
    }

    /// The model on an upright picture of `imageWidth` x `imageHeight`. The picture is taken to be the
    /// reference frame scaled to fill it and cropped about the middle, so a resized or
    /// aspect-cropped photo keeps the same lens geometry.
    ///
    /// MERGEHZ1113: a picture Horizon levelled (`leveling`) is not the reference frame scaled to fill: it
    /// is the picture before levelling, at the same pixel scale, turned about its centre and cut smaller.
    /// The scale (and so the radius) then comes from the size before levelling, and a distortion centre
    /// away from the middle is turned with the picture. `nil` = as before.
    public static func placement(
        _ distortion: ResolvedLensDistortion,
        imageWidth: Double,
        imageHeight: Double,
        exifOrientation: Int = 1,
        leveling: MultiPhotoHorizonLeveling? = nil
    ) -> LensDistortionPlacement? {
        guard imageWidth > 1, imageHeight > 1, distortion.referenceWidth > 1, distortion.referenceHeight > 1 else {
            return nil
        }
        let swapsAxes = (5...8).contains(exifOrientation)
        // Reference size as it appears in the upright picture.
        let referenceWidth = Double(swapsAxes ? distortion.referenceHeight : distortion.referenceWidth)
        let referenceHeight = Double(swapsAxes ? distortion.referenceWidth : distortion.referenceHeight)
        let usableLeveling = leveling.flatMap { $0.isUsable ? $0 : nil }
        let source = usableLeveling?.uprightSourceSize(exifOrientation: exifOrientation)
            ?? (width: imageWidth, height: imageHeight)
        let scale = max(source.width / referenceWidth, source.height / referenceHeight)
        let centre = orientedPoint(x: distortion.centerX, y: distortion.centerY, exifOrientation: exifOrientation)
        let radius = max(referenceWidth, referenceHeight) * scale
        guard scale.isFinite, scale > 0, radius >= 1 else { return nil }
        var offset = (x: (centre.x - 0.5) * referenceWidth * scale, y: (centre.y - 0.5) * referenceHeight * scale)
        if let usableLeveling {
            offset = MultiPhotoHorizonLeveling.levelledUprightVector(
                x: offset.x, y: offset.y, rollRadians: usableLeveling.rollRadians, exifOrientation: exifOrientation
            )
        }
        return LensDistortionPlacement(
            centerX: imageWidth / 2 + offset.x,
            centerY: imageHeight / 2 + offset.y,
            radius: radius
        )
    }

    /// Largest rectangle, shrunk about the distortion centre, whose pixels all read inside the
    /// captured picture. A lens that pulls its corners in (barrel) keeps the whole picture;
    /// one that pushes them out loses a band at the edge.
    public static func validRect(
        imageWidth: Double,
        imageHeight: Double,
        placement: LensDistortionPlacement,
        coefficients: [Double]
    ) -> LensDistortionRect {
        let full = LensDistortionRect(minX: 0, minY: 0, maxX: imageWidth, maxY: imageHeight)
        guard imageWidth > 2, imageHeight > 2, placement.radius > 0 else { return full }
        let centerX = min(max(placement.centerX, 1), imageWidth - 1)
        let centerY = min(max(placement.centerY, 1), imageHeight - 1)
        func rect(_ fraction: Double) -> LensDistortionRect {
            LensDistortionRect(
                minX: (centerX - fraction * centerX).rounded(.up),
                minY: (centerY - fraction * centerY).rounded(.up),
                maxX: (centerX + fraction * (imageWidth - centerX)).rounded(.down),
                maxY: (centerY + fraction * (imageHeight - centerY)).rounded(.down)
            )
        }
        func readsInside(_ candidate: LensDistortionRect) -> Bool {
            guard candidate.width >= 2, candidate.height >= 2 else { return true }
            let steps = 64
            for index in 0...steps {
                let t = Double(index) / Double(steps)
                // Centres of the outermost pixels.
                let x = candidate.minX + 0.5 + t * (candidate.width - 1)
                let y = candidate.minY + 0.5 + t * (candidate.height - 1)
                for point in [
                    (x, candidate.minY + 0.5), (x, candidate.maxY - 0.5),
                    (candidate.minX + 0.5, y), (candidate.maxX - 0.5, y)
                ] {
                    let dx = point.0 - placement.centerX, dy = point.1 - placement.centerY
                    let s = (dx * dx + dy * dy) / (placement.radius * placement.radius)
                    let f = factor(coefficients, s: s)
                    let sourceX = placement.centerX + dx * f, sourceY = placement.centerY + dy * f
                    guard sourceX >= 0, sourceX <= imageWidth, sourceY >= 0, sourceY <= imageHeight else {
                        return false
                    }
                }
            }
            return true
        }
        if readsInside(full) { return full }
        var low = 0.0, high = 1.0
        for _ in 0..<24 {
            let middle = (low + high) / 2
            if readsInside(rect(middle)) { low = middle } else { high = middle }
        }
        let result = rect(low)
        return result.width >= 2 && result.height >= 2 ? result : full
    }
}

// MARK: - Device values

/// What AVCameraCalibrationData reports for one lens, copied out as plain numbers.
public struct LensCalibrationSample: Codable, Equatable, Sendable {
    /// Row-major 3x3: fx 0 ox / 0 fy oy / 0 0 1, in reference pixels.
    public let intrinsicMatrix: [Double]
    public let referenceWidth: Int
    public let referenceHeight: Int
    /// Distortion centre in reference pixels, top-left origin.
    public let distortionCenterX: Double
    public let distortionCenterY: Double
    /// Radial magnification from the centre to the farthest corner; 0 = none.
    public let lookupTable: [Double]
    public let inverseLookupTable: [Double]
    /// Millimetres per reference pixel.
    public let pixelSize: Double
    /// Row-major 3x4 [R|t], t in millimetres.
    public let extrinsicMatrix: [Double]?

    public init(
        intrinsicMatrix: [Double],
        referenceWidth: Int,
        referenceHeight: Int,
        distortionCenterX: Double,
        distortionCenterY: Double,
        lookupTable: [Double],
        inverseLookupTable: [Double] = [],
        pixelSize: Double = 0,
        extrinsicMatrix: [Double]? = nil
    ) {
        self.intrinsicMatrix = intrinsicMatrix
        self.referenceWidth = referenceWidth
        self.referenceHeight = referenceHeight
        self.distortionCenterX = distortionCenterX
        self.distortionCenterY = distortionCenterY
        self.lookupTable = lookupTable
        self.inverseLookupTable = inverseLookupTable
        self.pixelSize = pixelSize
        self.extrinsicMatrix = extrinsicMatrix
    }

    public var focalLengthPixels: Double? {
        guard intrinsicMatrix.count == 9, intrinsicMatrix[0].isFinite, intrinsicMatrix[0] > 0 else { return nil }
        return intrinsicMatrix[0]
    }
}

public struct LensDistortionFit: Codable, Equatable, Sendable {
    /// k1, k2, k3 in the kernel's convention.
    public let coefficients: [Double]
    /// Number of terms kept (1...3).
    public let order: Int
    public let rmsResidualPixels: Double
    public let maximumResidualPixels: Double
}

public enum LensDistortionFitError: Error, Equatable, Sendable {
    case tooFewSamples
    case nonFiniteValues
    case invalidGeometry
    /// The reported curve itself folds back, so it cannot be a lens.
    case tableNotMonotonic
    /// No polynomial of order 1...3 follows the curve without folding.
    case fitNotMonotonic
}

public enum LensDistortionFitter {
    /// Fits the kernel's even polynomial to an AVFoundation lookup table.
    ///
    /// The table holds the magnification `m` at radii spread evenly from the centre to the farthest
    /// corner (`rMax`); a corrected point `p` reads the captured picture at `c + (1 + m(|p - c|)) (p - c)`
    /// (the reference code in AVCameraCalibrationData.h). That is the kernel's direction, so
    /// `m(rho) = a1 rho^2 + a2 rho^4 + a3 rho^6` with `rho = r / rMax` is fitted by least squares on
    /// the pixel displacement and rescaled to the kernel's radius: `k_j = a_j (R / rMax)^(2j)`.
    public static func fit(
        lookupTable: [Double],
        centerX: Double,
        centerY: Double,
        referenceWidth: Int,
        referenceHeight: Int,
        maximumOrder: Int = 3
    ) throws -> LensDistortionFit {
        guard lookupTable.count >= 4 else { throw LensDistortionFitError.tooFewSamples }
        guard lookupTable.allSatisfy(\.isFinite), centerX.isFinite, centerY.isFinite else {
            throw LensDistortionFitError.nonFiniteValues
        }
        let width = Double(referenceWidth), height = Double(referenceHeight)
        guard width > 1, height > 1 else { throw LensDistortionFitError.invalidGeometry }
        let farthestX = max(centerX, width - centerX), farthestY = max(centerY, height - centerY)
        let maximumRadius = (farthestX * farthestX + farthestY * farthestY).squareRoot()
        guard maximumRadius.isFinite, maximumRadius > 1 else { throw LensDistortionFitError.invalidGeometry }

        let count = lookupTable.count
        let radii = (0..<count).map { Double($0) / Double(count - 1) }
        // The curve the table draws must itself grow outwards.
        for index in 1..<count {
            let previous = radii[index - 1] * (1 + lookupTable[index - 1])
            let current = radii[index] * (1 + lookupTable[index])
            guard current > previous else { throw LensDistortionFitError.tableNotMonotonic }
        }

        let kernelRadius = max(width, height)
        let rescale = (kernelRadius * kernelRadius) / (maximumRadius * maximumRadius)
        for order in stride(from: min(max(maximumOrder, 1), 3), through: 1, by: -1) {
            guard let terms = solve(radii: radii, values: lookupTable, order: order) else { continue }
            var coefficients = [0.0, 0.0, 0.0]
            var power = rescale
            for index in 0..<order {
                coefficients[index] = terms[index] * power
                power *= rescale
            }
            guard coefficients.allSatisfy(\.isFinite),
                  LensDistortionGeometry.isMonotonic(
                      coefficients: coefficients, maximumRadius: maximumRadius / kernelRadius
                  ) else { continue }
            var squares = 0.0, largest = 0.0
            for (radius, value) in zip(radii, lookupTable) {
                var fitted = 0.0
                var radiusPower = radius * radius
                for term in terms {
                    fitted += term * radiusPower
                    radiusPower *= radius * radius
                }
                let error = abs(fitted - value) * radius * maximumRadius
                squares += error * error
                largest = max(largest, error)
            }
            return LensDistortionFit(
                coefficients: coefficients, order: order,
                rmsResidualPixels: (squares / Double(count)).squareRoot(),
                maximumResidualPixels: largest
            )
        }
        throw LensDistortionFitError.fitNotMonotonic
    }

    /// A table entry from what the device reported. The device's table describes the lens itself,
    /// so the entry applies to pictures taken with the device's own correction off.
    public static func entry(
        deviceModel: String,
        role: MultiCameraRole,
        sample: LensCalibrationSample
    ) throws -> LensDistortionEntry {
        let fit = try fit(
            lookupTable: sample.lookupTable,
            centerX: sample.distortionCenterX, centerY: sample.distortionCenterY,
            referenceWidth: sample.referenceWidth, referenceHeight: sample.referenceHeight
        )
        return LensDistortionEntry(
            deviceModel: deviceModel, role: role, source: .device, imageState: .uncorrected,
            coefficients: fit.coefficients,
            centerX: sample.distortionCenterX / Double(sample.referenceWidth),
            centerY: sample.distortionCenterY / Double(sample.referenceHeight),
            referenceWidth: sample.referenceWidth, referenceHeight: sample.referenceHeight,
            focalLengthPixels: sample.focalLengthPixels,
            fitResidualPixels: fit.rmsResidualPixels,
            fitMaximumResidualPixels: fit.maximumResidualPixels
        )
    }

    /// Weighted least squares for `m(rho) = sum a_j rho^(2j)`; the weight `rho^2` makes it the
    /// pixel displacement `m * rho` that is minimised.
    private static func solve(radii: [Double], values: [Double], order: Int) -> [Double]? {
        var matrix = [[Double]](repeating: [Double](repeating: 0, count: order + 1), count: order)
        for (radius, value) in zip(radii, values) {
            let weight = radius * radius
            let basis = (1...order).map { pow(radius, Double(2 * $0)) }
            for row in 0..<order {
                for column in 0..<order { matrix[row][column] += weight * basis[row] * basis[column] }
                matrix[row][order] += weight * basis[row] * value
            }
        }
        for pivot in 0..<order {
            guard let best = (pivot..<order).max(by: { abs(matrix[$0][pivot]) < abs(matrix[$1][pivot]) }),
                  abs(matrix[best][pivot]) > 1e-14 else { return nil }
            matrix.swapAt(pivot, best)
            for row in 0..<order where row != pivot {
                let scale = matrix[row][pivot] / matrix[pivot][pivot]
                guard scale != 0 else { continue }
                for column in pivot...order { matrix[row][column] -= scale * matrix[pivot][column] }
            }
        }
        let result = (0..<order).map { matrix[$0][order] / matrix[$0][$0] }
        return result.allSatisfy(\.isFinite) ? result : nil
    }
}

/// Whether one photo request may ask for calibration data. AVFoundation raises an exception when it
/// is asked for outside these conditions, so the answer is decided here and recorded.
public enum LensCalibrationDeliveryPolicy {
    public struct Decision: Equatable, Sendable {
        public let isEnabled: Bool
        public let reason: String
    }

    public static func decision(outputSupportsDelivery: Bool, constituentDeviceCount: Int) -> Decision {
        guard outputSupportsDelivery else {
            return Decision(isEnabled: false, reason: "output_unsupported")
        }
        guard constituentDeviceCount >= 2 else {
            return Decision(isEnabled: false, reason: "needs_two_constituent_devices")
        }
        return Decision(isEnabled: true, reason: "enabled")
    }
}

// MARK: - Probe report (`Documents/DISTTABLE1112/distortion.json`)

public struct LensDistortionProbeLens: Codable, Equatable, Sendable {
    public var deviceModel: String
    public var role: String
    public var deviceType: String
    /// Multi Photo's own photo output for this lens.
    public var multiPhotoDeliverySupported: Bool?
    public var multiPhotoDeliveryEnabled: Bool?
    public var multiPhotoGeometricCorrectionSupported: Bool?
    public var multiPhotoGeometricCorrectionEnabled: Bool?
    /// The probe's own measuring capture.
    public var deliverySupported: Bool
    public var deliveryEnabled: Bool
    public var delivered: Bool
    public var sample: LensCalibrationSample?
    public var fit: LensDistortionFit?
    public var fitError: String?
    /// What could not be obtained, in plain words.
    public var missing: [String]

    public init(deviceModel: String, role: String, deviceType: String = "") {
        self.deviceModel = deviceModel
        self.role = role
        self.deviceType = deviceType
        self.deliverySupported = false
        self.deliveryEnabled = false
        self.delivered = false
        self.missing = []
    }

    /// The table entry these values give, or `nil` when the lens was not measured.
    public var tableEntry: LensDistortionEntry? {
        guard let role = MultiCameraRole(rawValue: role), let sample else { return nil }
        return try? LensDistortionFitter.entry(deviceModel: deviceModel, role: role, sample: sample)
    }
}

public struct LensDistortionProbeReport: Codable, Equatable, Sendable {
    public var state: String
    public var deviceModel: String
    public var virtualDeviceType: String?
    public var notes: [String]
    public var lenses: [LensDistortionProbeLens]

    public init(state: String, deviceModel: String) {
        self.state = state
        self.deviceModel = deviceModel
        self.notes = []
        self.lenses = []
    }

    /// Entries to paste into `LensDistortionTable.bundled`.
    public var tableEntries: [LensDistortionEntry] { lenses.compactMap(\.tableEntry) }
}
