import CoreGraphics
import Foundation

/// BAYERZERO1121: which colour sits on each photosite of the sensor's 2 x 2 tile.
public enum BayerCFAPattern: String, CaseIterable, Codable, Sendable {
    case rggb, bggr, grbg, gbrg

    /// Colour per tile position (row-major: top-left, top-right, bottom-left, bottom-right);
    /// 0 red, 1 green, 2 blue — the numbering of the DNG `CFAPattern` tag.
    public var colors: [Int] {
        switch self {
        case .rggb: [0, 1, 1, 2]
        case .bggr: [2, 1, 1, 0]
        case .grbg: [1, 0, 2, 1]
        case .gbrg: [1, 2, 0, 1]
        }
    }

    public init?(colors: [Int]) {
        guard let match = Self.allCases.first(where: { $0.colors == colors }) else { return nil }
        self = match
    }
}

/// BAYERZERO1121: what a DNG says about its sensor, read from the file's own tags.
public struct BayerRawMetadata: Equatable, Sendable {
    public var width: Int
    public var height: Int
    public var cfaPattern: BayerCFAPattern
    /// Black level per tile position (same order as `BayerCFAPattern.colors`).
    public var blackLevel: [Double]
    public var whiteLevel: Double
    /// Camera values of a neutral grey (`AsShotNeutral`); empty when the file has none.
    public var asShotNeutral: [Double]
    /// XYZ → camera, 9 values row-major.
    public var colorMatrix1: [Double]?
    public var colorMatrix2: [Double]?
    /// White-balanced camera → XYZ (D50), 9 values row-major.
    public var forwardMatrix1: [Double]?
    public var forwardMatrix2: [Double]?
    public var calibrationIlluminant1: Int?
    public var calibrationIlluminant2: Int?
    /// TIFF orientation, 1...8.
    public var orientation: Int
    /// The part of the frame meant to be shown, in sensor pixels from the top-left.
    public var defaultCrop: CGRect?

    public init(
        width: Int,
        height: Int,
        cfaPattern: BayerCFAPattern,
        blackLevel: [Double] = [0, 0, 0, 0],
        whiteLevel: Double = 65535,
        asShotNeutral: [Double] = [],
        colorMatrix1: [Double]? = nil,
        colorMatrix2: [Double]? = nil,
        forwardMatrix1: [Double]? = nil,
        forwardMatrix2: [Double]? = nil,
        calibrationIlluminant1: Int? = nil,
        calibrationIlluminant2: Int? = nil,
        orientation: Int = 1,
        defaultCrop: CGRect? = nil
    ) {
        self.width = width
        self.height = height
        self.cfaPattern = cfaPattern
        self.blackLevel = Self.fourLevels(blackLevel)
        self.whiteLevel = whiteLevel.isFinite ? whiteLevel : 65535
        self.asShotNeutral = asShotNeutral
        self.colorMatrix1 = colorMatrix1
        self.colorMatrix2 = colorMatrix2
        self.forwardMatrix1 = forwardMatrix1
        self.forwardMatrix2 = forwardMatrix2
        self.calibrationIlluminant1 = calibrationIlluminant1
        self.calibrationIlluminant2 = calibrationIlluminant2
        self.orientation = (1...8).contains(orientation) ? orientation : 1
        self.defaultCrop = defaultCrop
    }

    /// Reads the tags of the Bayer image inside a DNG; nil when the file is not a Bayer DNG
    /// (Apple ProRAW and other already-demosaiced files have no colour filter array).
    public init?(dngData: Data) {
        guard let file = DNGFile(dngData), let metadata = file.metadata else { return nil }
        self = metadata
    }

    static func fourLevels(_ levels: [Double]) -> [Double] {
        let clean = levels.map { $0.isFinite ? $0 : 0 }
        switch clean.count {
        case 0: return [0, 0, 0, 0]
        case 4...: return Array(clean[0..<4])
        default: return [Double](repeating: clean[0], count: 4)
        }
    }

    /// 1 / (white - black) per tile position; never infinite.
    public var normalizationScale: [Double] {
        blackLevel.map { 1 / max(whiteLevel - $0, 1) }
    }

    /// Gains that make the as-shot neutral grey equal in all three channels. The smallest is 1,
    /// so a channel the sensor clipped stays at white after the gain and highlights stay neutral.
    public var whiteBalanceGains: [Double] {
        guard asShotNeutral.count >= 3 else { return [1, 1, 1] }
        let neutral = Array(asShotNeutral[0..<3])
        guard neutral.allSatisfy({ $0.isFinite && $0 > 0 }), let largest = neutral.max() else { return [1, 1, 1] }
        return neutral.map { min(largest / $0, 64) }
    }

    /// White-balanced camera RGB → linear sRGB primaries (D65), 9 values row-major. A neutral
    /// camera value maps to an equal-channel sRGB value. Identity when the file has no matrices.
    public var cameraToLinearSRGB: [Double] {
        let matrix: BayerMatrix3?
        if let forward = Self.preferred(forwardMatrix1, forwardMatrix2, calibrationIlluminant1, calibrationIlluminant2) {
            matrix = BayerMatrix3.xyzD50ToLinearSRGB * forward
        } else if let color = Self.preferred(colorMatrix1, colorMatrix2, calibrationIlluminant1, calibrationIlluminant2),
                  let cameraToXYZ = color.inverse {
            // Un-white-balance, go to XYZ, then move the scene white to D65.
            let gains = whiteBalanceGains
            let unbalance = BayerMatrix3.diagonal(1 / gains[0], 1 / gains[1], 1 / gains[2])
            let toXYZ = cameraToXYZ * unbalance
            let white = toXYZ.apply([1, 1, 1])
            matrix = BayerMatrix3.adaptation(from: white, to: BayerMatrix3.d65).map {
                BayerMatrix3.xyzD65ToLinearSRGB * $0 * toXYZ
            }
        } else {
            matrix = nil
        }
        guard let matrix else { return BayerMatrix3.identity.values }
        // One overall scale so camera white is sRGB white.
        let white = matrix.apply([1, 1, 1])
        let luminance = 0.2126 * white[0] + 0.7152 * white[1] + 0.0722 * white[2]
        guard luminance.isFinite, luminance > 0.0001 else { return BayerMatrix3.identity.values }
        let scaled = matrix.values.map { $0 / luminance }
        return scaled.allSatisfy(\.isFinite) ? scaled : BayerMatrix3.identity.values
    }

    /// The matrix calibrated for daylight (D65, illuminant 21) when the file has one.
    private static func preferred(_ first: [Double]?, _ second: [Double]?, _ illuminant1: Int?, _ illuminant2: Int?)
        -> BayerMatrix3? {
        let a = first.flatMap(BayerMatrix3.init(values:))
        let b = second.flatMap(BayerMatrix3.init(values:))
        if illuminant1 == 21, let a { return a }
        if illuminant2 == 21, let b { return b }
        return b ?? a
    }
}

/// A 3 x 3 matrix, row-major.
struct BayerMatrix3: Equatable {
    var values: [Double]

    init?(values: [Double]) {
        guard values.count == 9, values.allSatisfy(\.isFinite) else { return nil }
        self.values = values
    }

    private init(_ values: [Double]) { self.values = values }

    static let identity = BayerMatrix3([1, 0, 0, 0, 1, 0, 0, 0, 1])
    static let d65: [Double] = [0.95047, 1, 1.08883]
    static let xyzD65ToLinearSRGB = BayerMatrix3([
        3.2404542, -1.5371385, -0.4985314,
        -0.9692660, 1.8760108, 0.0415560,
        0.0556434, -0.2040259, 1.0572252
    ])
    /// Bradford D50 → D65 folded into XYZ → sRGB.
    static let xyzD50ToLinearSRGB = BayerMatrix3([
        3.1338561, -1.6168667, -0.4906146,
        -0.9787684, 1.9161415, 0.0334540,
        0.0719453, -0.2289914, 1.4052427
    ])
    private static let bradford = BayerMatrix3([
        0.8951, 0.2664, -0.1614,
        -0.7502, 1.7135, 0.0367,
        0.0389, -0.0685, 1.0296
    ])

    static func diagonal(_ a: Double, _ b: Double, _ c: Double) -> BayerMatrix3 {
        BayerMatrix3([a, 0, 0, 0, b, 0, 0, 0, c])
    }

    /// Bradford chromatic adaptation between two XYZ whites; nil for an unusable white.
    static func adaptation(from source: [Double], to destination: [Double]) -> BayerMatrix3? {
        guard let back = bradford.inverse else { return nil }
        let from = bradford.apply(source), to = bradford.apply(destination)
        guard from.allSatisfy({ $0.isFinite && abs($0) > 1e-6 }) else { return nil }
        return back * diagonal(to[0] / from[0], to[1] / from[1], to[2] / from[2]) * bradford
    }

    func apply(_ v: [Double]) -> [Double] {
        (0..<3).map { row in
            values[row * 3] * v[0] + values[row * 3 + 1] * v[1] + values[row * 3 + 2] * v[2]
        }
    }

    static func * (lhs: BayerMatrix3, rhs: BayerMatrix3) -> BayerMatrix3 {
        var out = [Double](repeating: 0, count: 9)
        for row in 0..<3 {
            for column in 0..<3 {
                out[row * 3 + column] = (0..<3).reduce(0) { $0 + lhs.values[row * 3 + $1] * rhs.values[$1 * 3 + column] }
            }
        }
        return BayerMatrix3(out)
    }

    var inverse: BayerMatrix3? {
        let m = values
        let c00 = m[4] * m[8] - m[5] * m[7]
        let c01 = m[5] * m[6] - m[3] * m[8]
        let c02 = m[3] * m[7] - m[4] * m[6]
        let determinant = m[0] * c00 + m[1] * c01 + m[2] * c02
        guard determinant.isFinite, abs(determinant) > 1e-12 else { return nil }
        let d = 1 / determinant
        return BayerMatrix3([
            c00 * d, (m[2] * m[7] - m[1] * m[8]) * d, (m[1] * m[5] - m[2] * m[4]) * d,
            c01 * d, (m[0] * m[8] - m[2] * m[6]) * d, (m[2] * m[3] - m[0] * m[5]) * d,
            c02 * d, (m[1] * m[6] - m[0] * m[7]) * d, (m[0] * m[4] - m[1] * m[3]) * d
        ])
    }
}
