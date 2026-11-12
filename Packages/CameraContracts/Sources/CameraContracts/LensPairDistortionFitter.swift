import Foundation

// DISTTABLE1112 (tuning): measures what is left of one lens's distortion from a pair of pictures of the
// same scene, the other lens being taken as straight. Used to tune the table from a chart or from a
// user's own calibration shots (stages 2 and 3); both feed the same matches in.
//
// This file uses Foundation only, so `Scripts/tune_lens_pair.swift` can be compiled together with it.
//
// Same model as the table (`LensDistortionTable.swift`): a point that should sit at `d` from the centre
// of the picture is found in the captured picture at `d * (1 + k1 s + k2 s^2)`, `s = |d|^2`, with
// lengths in units of the picture's long side. The straight lens gives `d = scale * w + shift`.

/// One spot seen by both lenses. Lengths are in units of the measured picture's long side, from its
/// centre, x to the right and y down.
public struct LensPairMatch: Codable, Equatable, Sendable {
    /// Where the straight lens says the spot belongs.
    public let idealX: Double
    public let idealY: Double
    /// Where the measured lens actually shows it.
    public let capturedX: Double
    public let capturedY: Double

    public init(idealX: Double, idealY: Double, capturedX: Double, capturedY: Double) {
        self.idealX = idealX
        self.idealY = idealY
        self.capturedX = capturedX
        self.capturedY = capturedY
    }
}

public struct LensPairDistortionFit: Codable, Equatable, Sendable {
    /// k1, k2 of the measured lens, in the table's convention.
    public let coefficients: [Double]
    /// How much larger the scene is in the measured picture than the straight lens predicted.
    public let scale: Double
    public let shiftX: Double
    public let shiftY: Double
    /// Error left after the fit, in units of the long side.
    public let rmsResidual: Double
    public let maximumResidual: Double
    /// Error with scale and shift only (no distortion), for comparison.
    public let rmsResidualWithoutDistortion: Double
    public let usedMatches: Int
    public let rejectedMatches: Int
    /// Largest `s` any used match reached: the values are only measured up to there.
    public let maximumS: Double
    /// Direction of the parallax axis the fit ignored, in degrees from the picture's x axis; nil when none.
    public let parallaxAngleDegrees: Double?
}

/// Direction in which the two lenses sit apart, as it appears in the pictures. Things at different
/// distances are displaced along it (parallax) by amounts no lens model explains, so matches are judged
/// only across it. `none` is for a scene that is far away everywhere, or flat.
public enum LensPairParallaxAxis: String, Codable, Sendable {
    case none
    case horizontal
    case vertical
    /// Worked out from the matches: the direction in which they disagree most once scale and shift are
    /// taken out. The lenses of a phone usually sit apart on a diagonal (iPhone 11 Pro: about 66 degrees).
    case automatic
}

public enum LensPairDistortionFitError: Error, Equatable, Sendable {
    case tooFewMatches
    /// The matches all sit too close to the centre to tell distortion from scale.
    case tooNarrow
    case notConverged
}

public enum LensPairDistortionFitter {
    public static let minimumMatches = 12
    /// Below this reach (`s`), distortion and scale cannot be told apart.
    public static let minimumReach = 0.01

    /// - Parameter order: 1 fits k1 only, 2 fits k1 and k2.
    public static func fit(
        matches: [LensPairMatch], order: Int = 1, parallaxAxis: LensPairParallaxAxis = .none
    ) throws -> LensPairDistortionFit {
        let order = min(max(order, 1), 2)
        var used = matches.filter {
            $0.idealX.isFinite && $0.idealY.isFinite && $0.capturedX.isFinite && $0.capturedY.isFinite
        }
        guard used.count >= minimumMatches else { throw LensPairDistortionFitError.tooFewMatches }

        // Unit vector across the parallax axis: only that part of each match is judged.
        var normal: (x: Double, y: Double)?
        switch parallaxAxis {
        case .none: normal = nil
        case .horizontal: normal = (0, 1)
        case .vertical: normal = (1, 0)
        case .automatic:
            let plain = try solve(used, order: 0, normal: nil)
            var sxx = 0.0, syy = 0.0, sxy = 0.0
            for match in used {
                let point = predicted(match, plain)
                let dx = point.x - match.capturedX, dy = point.y - match.capturedY
                sxx += dx * dx; syy += dy * dy; sxy += dx * dy
            }
            let angle = 0.5 * atan2(2 * sxy, sxx - syy)
            normal = (-sin(angle), cos(angle))
        }

        var parameters = try solve(used, order: order, normal: normal)
        // Two rounds of dropping matches that sit far off the rest (moving things, wrong patches).
        for _ in 0..<2 {
            let errors = used.map { error($0, parameters, normal) }
            let median = errors.sorted()[errors.count / 2]
            // Never tighter than about a third of a pixel on a 2000-pixel picture: below that it is matching noise.
            let limit = max(4 * median, 1.5e-4)
            let kept = zip(used, errors).filter { $0.1 <= limit }.map(\.0)
            guard kept.count < used.count, kept.count >= minimumMatches else { break }
            used = kept
            parameters = try solve(used, order: order, normal: normal)
        }

        let maximumS = used.map { match -> Double in
            let x = parameters[0] * match.idealX + parameters[1]
            let y = parameters[0] * match.idealY + parameters[2]
            return x * x + y * y
        }.max() ?? 0
        guard maximumS >= minimumReach else { throw LensPairDistortionFitError.tooNarrow }

        let errors = used.map { error($0, parameters, normal) }
        let plain = try solve(used, order: 0, normal: normal)
        let plainErrors = used.map { error($0, plain, normal) }
        func rms(_ values: [Double]) -> Double {
            (values.reduce(0) { $0 + $1 * $1 } / Double(max(1, values.count))).squareRoot()
        }
        return LensPairDistortionFit(
            coefficients: Array(parameters[3..<(3 + order)]),
            scale: parameters[0], shiftX: parameters[1], shiftY: parameters[2],
            rmsResidual: rms(errors), maximumResidual: errors.max() ?? 0,
            rmsResidualWithoutDistortion: rms(plainErrors),
            usedMatches: used.count, rejectedMatches: matches.count - used.count,
            maximumS: maximumS,
            // The axis is the normal turned a quarter; reported in 0..<180.
            parallaxAngleDegrees: normal.map { normal in
                let degrees = atan2(-normal.x, normal.y) * 180 / .pi
                let wrapped = degrees.truncatingRemainder(dividingBy: 180)
                return wrapped < 0 ? wrapped + 180 : wrapped
            }
        )
    }

    /// Where the model puts a match's spot in the captured picture. `parameters` = scale, shiftX, shiftY, k1, k2.
    static func predicted(_ match: LensPairMatch, _ parameters: [Double]) -> (x: Double, y: Double) {
        let x = parameters[0] * match.idealX + parameters[1]
        let y = parameters[0] * match.idealY + parameters[2]
        let s = x * x + y * y
        let factor = 1 + parameters[3] * s + parameters[4] * s * s
        return (x * factor, y * factor)
    }

    /// Distance between the model and the match; with `normal`, only the part along it.
    static func error(_ match: LensPairMatch, _ parameters: [Double], _ normal: (x: Double, y: Double)? = nil) -> Double {
        let point = predicted(match, parameters)
        let dx = point.x - match.capturedX, dy = point.y - match.capturedY
        if let normal { return abs(dx * normal.x + dy * normal.y) }
        return (dx * dx + dy * dy).squareRoot()
    }

    /// Damped least squares over scale, shift and the first `order` coefficients. With `normal`, the shift
    /// along the parallax axis cannot be measured (every match has its own), so one shift along `normal`
    /// is fitted instead of two.
    private static func solve(_ matches: [LensPairMatch], order: Int, normal: (x: Double, y: Double)?) throws -> [Double] {
        let shiftCount = normal == nil ? 2 : 1
        let free = 1 + shiftCount + order
        func unpack(_ q: [Double]) -> [Double] {
            var parameters = [q[0], 0, 0, 0, 0]
            if let normal {
                parameters[1] = q[1] * normal.x
                parameters[2] = q[1] * normal.y
            } else {
                parameters[1] = q[1]
                parameters[2] = q[2]
            }
            for index in 0..<order { parameters[3 + index] = q[1 + shiftCount + index] }
            return parameters
        }
        /// One or two residuals of a match.
        func residuals(_ match: LensPairMatch, _ q: [Double]) -> (Double, Double) {
            let point = predicted(match, unpack(q))
            let dx = point.x - match.capturedX, dy = point.y - match.capturedY
            if let normal { return (dx * normal.x + dy * normal.y, 0) }
            return (dx, dy)
        }
        func cost(_ q: [Double]) -> Double {
            matches.reduce(0) { sum, match in
                let r = residuals(match, q)
                return sum + r.0 * r.0 + r.1 * r.1
            }
        }
        var q = [Double](repeating: 0, count: free)
        q[0] = 1
        var current = cost(q)
        var damping = 1e-4
        var converged = false
        for _ in 0..<80 {
            var normalMatrix = [[Double]](repeating: [Double](repeating: 0, count: free), count: free)
            var gradient = [Double](repeating: 0, count: free)
            for match in matches {
                let base = residuals(match, q)
                var j0 = [Double](repeating: 0, count: free), j1 = j0
                for index in 0..<free {
                    var moved = q
                    let step = 1e-6
                    moved[index] += step
                    let r = residuals(match, moved)
                    j0[index] = (r.0 - base.0) / step
                    j1[index] = (r.1 - base.1) / step
                }
                for row in 0..<free {
                    gradient[row] += j0[row] * base.0 + j1[row] * base.1
                    for column in 0..<free { normalMatrix[row][column] += j0[row] * j0[column] + j1[row] * j1[column] }
                }
            }
            var improved = false
            for _ in 0..<12 {
                var damped = normalMatrix
                for index in 0..<free { damped[index][index] *= 1 + damping }
                guard let step = solveLinear(damped, gradient.map { -$0 }) else { damping *= 10; continue }
                var next = q
                for index in 0..<free { next[index] += step[index] }
                let nextCost = cost(next)
                if nextCost.isFinite, nextCost <= current {
                    let gain = current - nextCost
                    q = next
                    current = nextCost
                    damping = max(damping / 10, 1e-12)
                    improved = true
                    if gain <= 1e-18 + 1e-12 * current { converged = true }
                    break
                }
                damping *= 10
            }
            if !improved { converged = true }
            if converged { break }
        }
        let parameters = unpack(q)
        guard converged, parameters.allSatisfy(\.isFinite), parameters[0] > 0 else {
            throw LensPairDistortionFitError.notConverged
        }
        return parameters
    }

    private static func solveLinear(_ matrix: [[Double]], _ vector: [Double]) -> [Double]? {
        let count = vector.count
        var a = matrix, b = vector
        for column in 0..<count {
            var pivot = column
            for row in (column + 1)..<max(column + 1, count) where abs(a[row][column]) > abs(a[pivot][column]) {
                pivot = row
            }
            guard abs(a[pivot][column]) > 1e-300 else { return nil }
            a.swapAt(column, pivot)
            b.swapAt(column, pivot)
            for row in 0..<count where row != column {
                let ratio = a[row][column] / a[column][column]
                guard ratio != 0 else { continue }
                for index in column..<count { a[row][index] -= ratio * a[column][index] }
                b[row] -= ratio * b[column]
            }
        }
        return (0..<count).map { b[$0] / a[$0][$0] }
    }
}
