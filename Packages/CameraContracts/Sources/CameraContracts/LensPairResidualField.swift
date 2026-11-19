import Foundation

// MERGEAUTO1119 (local warp): what a global homography and k1 cannot take out. Things at different
// distances sit in different places for the two lenses (parallax), so after the global fit the matches
// still disagree by a few pixels, by amounts that change from place to place. This field is those
// disagreements spread smoothly over the picture: a Nadaraya-Watson average of the residuals with a
// Gaussian weight (the same idea as the moving least squares of "As-Projective-As-Possible Image
// Stitching with Moving DLT", Zaragoza et al., CVPR 2013, with a translation per cell instead of a
// homography), shrunk towards zero where there are no matches, so the warp fades out away from the
// part of the picture that was measured.
//
// Lengths are in units of the ultra-wide picture's long side from its centre, x right and y down, the
// frame of `LensPairMatch`. `displacement(atX:y:)` is how far to move the sampling position of the
// (globally aligned) ultra-wide at an ideal point: `out(p) = aligned(p + displacement(p))`.
public struct LensPairResidualField: Equatable, Sendable {
    public let columns: Int
    public let rows: Int
    /// Extent of the grid, long-side units.
    public let minX: Double
    public let minY: Double
    public let maxX: Double
    public let maxY: Double
    /// Row-major, `columns * rows` pairs (x, y), row 0 at `minY`.
    public let values: [Double]
    /// Largest displacement in the grid, long-side units.
    public let maximumDisplacement: Double
    public let usedMatches: Int

    public struct Options: Equatable, Sendable {
        /// Width of the Gaussian, long-side units.
        public var sigma: Double
        /// Weight of "no displacement" in the average, in units of one match at distance 0.
        public var prior: Double
        /// Largest displacement allowed, long-side units; a residual beyond it is a wrong match.
        public var maximumDisplacement: Double
        public var columns: Int
        public var rows: Int
        /// How far past the matches the grid reaches, long-side units.
        public var margin: Double

        public init(
            sigma: Double = 0.06, prior: Double = 1.0, maximumDisplacement: Double = 0.006,
            columns: Int = 64, rows: Int = 48, margin: Double = 0.3
        ) {
            self.sigma = max(0.005, sigma)
            self.prior = max(0, prior)
            self.maximumDisplacement = max(0, maximumDisplacement)
            self.columns = min(max(8, columns), 256)
            self.rows = min(max(8, rows), 256)
            self.margin = max(0, margin)
        }

        public static let `default` = Options()
    }

    public static let minimumMatches = 24

    /// `nil` when there are too few matches, or none of them disagree enough to matter.
    public static func fit(
        matches: [LensPairMatch],
        alignment: LensPairAlignment,
        options: Options = .default
    ) -> LensPairResidualField? {
        var points: [(x: Double, y: Double, dx: Double, dy: Double)] = []
        for match in matches {
            let model = alignment.captured(idealX: match.idealX, idealY: match.idealY)
            let dx = match.capturedX - model.x, dy = match.capturedY - model.y
            guard model.x.isFinite, model.y.isFinite, dx.isFinite, dy.isFinite else { continue }
            points.append((match.idealX, match.idealY, dx, dy))
        }
        guard points.count >= minimumMatches else { return nil }
        // Residuals that are far off the rest are wrong matches (a patch on a moving thing, repeated texture).
        let sizes = points.map { ($0.dx * $0.dx + $0.dy * $0.dy).squareRoot() }
        let median = sizes.sorted()[sizes.count / 2]
        let limit = min(options.maximumDisplacement, max(4 * median, 1.5e-4))
        let used = zip(points, sizes).filter { $0.1 <= limit }.map(\.0)
        guard used.count >= minimumMatches else { return nil }

        let xs = used.map(\.x), ys = used.map(\.y)
        let minX = xs.min()! - options.margin, maxX = xs.max()! + options.margin
        let minY = ys.min()! - options.margin, maxY = ys.max()! + options.margin
        var values = [Double](repeating: 0, count: options.columns * options.rows * 2)
        let twoSigmaSquared = 2 * options.sigma * options.sigma
        var largest = 0.0
        for row in 0..<options.rows {
            let y = minY + (maxY - minY) * Double(row) / Double(options.rows - 1)
            for column in 0..<options.columns {
                let x = minX + (maxX - minX) * Double(column) / Double(options.columns - 1)
                var weightSum = options.prior, sumX = 0.0, sumY = 0.0
                for point in used {
                    let dx = point.x - x, dy = point.y - y
                    let weight = exp(-(dx * dx + dy * dy) / twoSigmaSquared)
                    weightSum += weight
                    sumX += weight * point.dx
                    sumY += weight * point.dy
                }
                let valueX = sumX / weightSum, valueY = sumY / weightSum
                values[(row * options.columns + column) * 2] = valueX
                values[(row * options.columns + column) * 2 + 1] = valueY
                largest = max(largest, (valueX * valueX + valueY * valueY).squareRoot())
            }
        }
        // Under a quarter of a pixel on a 4000-pixel picture nothing would be seen.
        guard largest >= 0.25 / 4000 else { return nil }
        return LensPairResidualField(
            columns: options.columns, rows: options.rows,
            minX: minX, minY: minY, maxX: maxX, maxY: maxY,
            values: values, maximumDisplacement: largest, usedMatches: used.count
        )
    }

    /// Bilinear in the grid; held at the edge value outside it, which the margin makes close to zero.
    public func displacement(atX x: Double, y: Double) -> (x: Double, y: Double) {
        let fx = min(max((x - minX) / (maxX - minX), 0), 1) * Double(columns - 1)
        let fy = min(max((y - minY) / (maxY - minY), 0), 1) * Double(rows - 1)
        let column = min(Int(fx), columns - 2), row = min(Int(fy), rows - 2)
        let tx = fx - Double(column), ty = fy - Double(row)
        func value(_ column: Int, _ row: Int, _ channel: Int) -> Double { values[(row * columns + column) * 2 + channel] }
        func channel(_ index: Int) -> Double {
            let top = value(column, row, index) * (1 - tx) + value(column + 1, row, index) * tx
            let bottom = value(column, row + 1, index) * (1 - tx) + value(column + 1, row + 1, index) * tx
            return top * (1 - ty) + bottom * ty
        }
        return (channel(0), channel(1))
    }
}
