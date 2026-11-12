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
    public static func fit(matches: [LensPairMatch], order: Int = 1) throws -> LensPairDistortionFit {
        let order = min(max(order, 1), 2)
        var used = matches.filter {
            $0.idealX.isFinite && $0.idealY.isFinite && $0.capturedX.isFinite && $0.capturedY.isFinite
        }
        guard used.count >= minimumMatches else { throw LensPairDistortionFitError.tooFewMatches }

        var parameters = try solve(used, order: order)
        // Two rounds of dropping matches that sit far off the rest (moving things, wrong patches).
        for _ in 0..<2 {
            let errors = used.map { error($0, parameters) }
            let median = errors.sorted()[errors.count / 2]
            // Never tighter than about a third of a pixel on a 2000-pixel picture: below that it is matching noise.
            let limit = max(4 * median, 1.5e-4)
            let kept = zip(used, errors).filter { $0.1 <= limit }.map(\.0)
            guard kept.count < used.count, kept.count >= minimumMatches else { break }
            used = kept
            parameters = try solve(used, order: order)
        }

        let maximumS = used.map { match -> Double in
            let x = parameters[0] * match.idealX + parameters[1]
            let y = parameters[0] * match.idealY + parameters[2]
            return x * x + y * y
        }.max() ?? 0
        guard maximumS >= minimumReach else { throw LensPairDistortionFitError.tooNarrow }

        let errors = used.map { error($0, parameters) }
        let plain = try solve(used, order: 0)
        let plainErrors = used.map { error($0, plain) }
        func rms(_ values: [Double]) -> Double {
            (values.reduce(0) { $0 + $1 * $1 } / Double(max(1, values.count))).squareRoot()
        }
        return LensPairDistortionFit(
            coefficients: Array(parameters[3..<(3 + order)]),
            scale: parameters[0], shiftX: parameters[1], shiftY: parameters[2],
            rmsResidual: rms(errors), maximumResidual: errors.max() ?? 0,
            rmsResidualWithoutDistortion: rms(plainErrors),
            usedMatches: used.count, rejectedMatches: matches.count - used.count,
            maximumS: maximumS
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

    static func error(_ match: LensPairMatch, _ parameters: [Double]) -> Double {
        let point = predicted(match, parameters)
        let dx = point.x - match.capturedX, dy = point.y - match.capturedY
        return (dx * dx + dy * dy).squareRoot()
    }

    /// Damped least squares over scale, shift and the first `order` coefficients.
    private static func solve(_ matches: [LensPairMatch], order: Int) throws -> [Double] {
        let free = 3 + order
        var parameters = [1.0, 0, 0, 0, 0]
        func cost(_ values: [Double]) -> Double {
            matches.reduce(0) { sum, match in
                let e = error(match, values)
                return sum + e * e
            }
        }
        var current = cost(parameters)
        var damping = 1e-4
        var converged = false
        for _ in 0..<80 {
            var normal = [[Double]](repeating: [Double](repeating: 0, count: free), count: free)
            var gradient = [Double](repeating: 0, count: free)
            for match in matches {
                let base = predicted(match, parameters)
                var jx = [Double](repeating: 0, count: free), jy = jx
                for index in 0..<free {
                    var moved = parameters
                    let step = 1e-6
                    moved[index] += step
                    let point = predicted(match, moved)
                    jx[index] = (point.x - base.x) / step
                    jy[index] = (point.y - base.y) / step
                }
                let rx = base.x - match.capturedX, ry = base.y - match.capturedY
                for row in 0..<free {
                    gradient[row] += jx[row] * rx + jy[row] * ry
                    for column in 0..<free { normal[row][column] += jx[row] * jx[column] + jy[row] * jy[column] }
                }
            }
            var improved = false
            for _ in 0..<12 {
                var damped = normal
                for index in 0..<free { damped[index][index] *= 1 + damping }
                guard let step = solveLinear(damped, gradient.map { -$0 }) else { damping *= 10; continue }
                var next = parameters
                for index in 0..<free { next[index] += step[index] }
                let nextCost = cost(next)
                if nextCost.isFinite, nextCost <= current {
                    let gain = current - nextCost
                    parameters = next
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
