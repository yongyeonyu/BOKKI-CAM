import Foundation

// MERGEAUTO1119: automatic alignment of the ultra-wide to the wide for the big merge, worked out from the
// two photos of one take. Foundation only.
//
// The merge's own registration finds a shift and one scale. What is left between the two lenses is a small
// rotation and tilt (the lenses are not exactly parallel: `H∞ = K_w R K_u⁻¹`), the perspective of a near
// plane such as a floor seen at an angle (`H = K_w (R − t nᵀ/d) K_u⁻¹`), and the ultra-wide's leftover
// radial distortion. All of the first two are a homography, so the model is
//
//     captured = D_k1(H · ideal),   D_k1(x) = x · (1 + k1 |x|²)
//
// with lengths in units of the ultra-wide picture's long side, from its centre, x right and y down: the
// convention of `LensPairMatch` and of the lens table. `ideal` is where the registration says a spot of the
// wide belongs in the ultra-wide; `captured` is where it is found.
//
// References: Hartley & Zisserman, Multiple View Geometry (homographies between two views); Fitzgibbon,
// CVPR 2001 and Kukelova et al., CVPR 2015 (homography with radial distortion); Levenberg–Marquardt with
// trimmed residuals for the fit.

/// A grey picture, row 0 at the top.
public struct LensPairGrayImage: Sendable {
    public let width: Int
    public let height: Int
    public let pixels: [Float]

    public init(width: Int, height: Int, pixels: [Float]) {
        self.width = max(0, width)
        self.height = max(0, height)
        self.pixels = pixels
    }

    var isUsable: Bool { width > 0 && height > 0 && pixels.count == width * height }

    /// Bilinear; `nil` outside the picture.
    func sample(_ x: Double, _ y: Double) -> Float? {
        guard x >= 0, y >= 0, x <= Double(width - 1), y <= Double(height - 1) else { return nil }
        let x0 = min(Int(x), width - 2), y0 = min(Int(y), height - 2)
        guard x0 >= 0, y0 >= 0 else { return nil }
        let fx = Float(x - Double(x0)), fy = Float(y - Double(y0))
        let base = y0 * width + x0
        let top = pixels[base] + (pixels[base + 1] - pixels[base]) * fx
        let bottom = pixels[base + width] + (pixels[base + width + 1] - pixels[base + width]) * fx
        return top + (bottom - top) * fy
    }
}

/// Where the registration puts the wide inside the ultra-wide picture, in ultra-wide pixels (top-left
/// origin, may be fractional).
public struct LensPairFootprint: Equatable, Sendable {
    public let originX: Double
    public let originY: Double
    public let width: Double
    public let height: Double

    public init(originX: Double, originY: Double, width: Double, height: Double) {
        self.originX = originX
        self.originY = originY
        self.width = width
        self.height = height
    }
}

public enum LensPairAlignmentModel: String, Codable, Sendable {
    /// Nothing is changed.
    case none
    /// Shift, one scale and a turn, with k1.
    case similarity
    /// The full homography, with k1.
    case homography
}

public struct LensPairAlignment: Codable, Equatable, Sendable {
    public let model: LensPairAlignmentModel
    /// Row-major 3×3, `h[8] == 1`. Identity for `.none`.
    public let homography: [Double]
    /// Added to the ultra-wide's k1.
    public let k1Delta: Double
    /// Error of the used matches before and after, in units of the long side.
    public let rmsResidualBefore: Double
    public let rmsResidual: Double
    public let usedMatches: Int
    public let rejectedMatches: Int
    /// Why a simpler model, or none, was chosen; `nil` when the full model was used.
    public let reason: String?

    public init(
        model: LensPairAlignmentModel, homography: [Double], k1Delta: Double,
        rmsResidualBefore: Double, rmsResidual: Double, usedMatches: Int, rejectedMatches: Int, reason: String?
    ) {
        self.model = model
        self.homography = homography.count == 9 ? homography : Self.identityHomography
        self.k1Delta = k1Delta
        self.rmsResidualBefore = rmsResidualBefore
        self.rmsResidual = rmsResidual
        self.usedMatches = usedMatches
        self.rejectedMatches = rejectedMatches
        self.reason = reason
    }

    public static let identityHomography: [Double] = [1, 0, 0, 0, 1, 0, 0, 0, 1]

    public static func none(_ reason: String, matches: Int = 0) -> LensPairAlignment {
        LensPairAlignment(
            model: .none, homography: identityHomography, k1Delta: 0,
            rmsResidualBefore: 0, rmsResidual: 0, usedMatches: matches, rejectedMatches: 0, reason: reason
        )
    }

    public var isIdentity: Bool { model == .none }

    /// Turn of the picture in degrees (from the upper-left 2×2 of the homography).
    public var rotationDegrees: Double { atan2(homography[3], homography[0]) * 180 / .pi }

    /// `ideal` → where the model finds it in the captured picture. Long-side units about the centre.
    public func captured(idealX x: Double, idealY y: Double) -> (x: Double, y: Double) {
        LensPairAlignmentFitter.predicted(x, y, homography: homography, k1: k1Delta)
    }

    /// `ideal` → the point of the picture after its distortion was taken out (`H · ideal` alone).
    public func projected(idealX x: Double, idealY y: Double) -> (x: Double, y: Double) {
        LensPairAlignmentFitter.predicted(x, y, homography: homography, k1: 0)
    }
}

/// What the fit may do. Past these the answer is taken to be a wrong match set, not a lens.
public struct LensPairAlignmentLimits: Equatable, Sendable {
    public var maximumRotationDegrees: Double
    /// Scale change, either way.
    public var maximumScaleDeviation: Double
    /// Shift, in units of the long side.
    public var maximumShift: Double
    /// The two perspective terms (per unit of the long side).
    public var maximumPerspective: Double
    public var maximumK1Delta: Double

    public init(
        maximumRotationDegrees: Double = 2,
        maximumScaleDeviation: Double = 0.03,
        maximumShift: Double = 0.02,
        maximumPerspective: Double = 0.04,
        maximumK1Delta: Double = 0.1
    ) {
        self.maximumRotationDegrees = maximumRotationDegrees
        self.maximumScaleDeviation = maximumScaleDeviation
        self.maximumShift = maximumShift
        self.maximumPerspective = maximumPerspective
        self.maximumK1Delta = maximumK1Delta
    }

    public static let `default` = LensPairAlignmentLimits()
    /// The user placed the pictures by hand: the automatic step only trims what is left.
    public static let afterManualAdjustment = LensPairAlignmentLimits(
        maximumRotationDegrees: 1, maximumScaleDeviation: 0.01, maximumShift: 0.006,
        maximumPerspective: 0.02, maximumK1Delta: 0.03
    )
}

// MARK: Matching

public enum LensPairMatcher {
    public struct Options: Equatable, Sendable {
        public var grid: Int
        public var patch: Int
        public var search: Int
        public var sampleStep: Int
        public var minimumScore: Double
        public var minimumContrast: Double
        /// Rows of patches laid along the inside of the wide's edge, on top of the grid; 0 = the grid alone.
        /// The two pictures are only seen side by side along that edge, so that is where the fit has to be
        /// right: with rings, most of the matches come from there.
        public var seamRings: Int

        public init(
            grid: Int = 11, patch: Int = 32, search: Int = 12, sampleStep: Int = 2,
            minimumScore: Double = 0.6, minimumContrast: Double = 0.01, seamRings: Int = 0
        ) {
            self.seamRings = min(max(0, seamRings), 4)
            self.grid = max(3, grid)
            self.patch = max(8, patch)
            self.search = max(2, search)
            self.sampleStep = max(1, sampleStep)
            self.minimumScore = minimumScore
            self.minimumContrast = minimumContrast
        }

        public static let `default` = Options()
    }

    /// Patches of `wide` on a grid, each looked for in `ultraWide` around where `footprint` puts it
    /// (normalised cross-correlation, sub-pixel peak). `wide` must already be at the ultra-wide's pixel
    /// scale: its size is the footprint's, rounded.
    public static func matches(
        wide: LensPairGrayImage,
        ultraWide: LensPairGrayImage,
        footprint: LensPairFootprint,
        options: Options = .default
    ) -> [LensPairMatch] {
        guard wide.isUsable, ultraWide.isUsable, footprint.width > 1, footprint.height > 1 else { return [] }
        let patch = min(options.patch, min(wide.width, wide.height) / 3)
        guard patch >= 8 else { return [] }
        let longSide = Double(max(ultraWide.width, ultraWide.height))
        // The wide raster is a whole number of pixels; its real scale against the footprint is kept.
        let stepX = footprint.width / Double(wide.width), stepY = footprint.height / Double(wide.height)
        var result: [LensPairMatch] = []
        // Top-left corners of the patches: the grid, then the rings along the edge.
        var corners: [(x: Int, y: Int)] = []
        for row in 0..<options.grid {
            for column in 0..<options.grid {
                corners.append((
                    Int((Double(wide.width - patch) * Double(column) / Double(options.grid - 1)).rounded()),
                    Int((Double(wide.height - patch) * Double(row) / Double(options.grid - 1)).rounded())
                ))
            }
        }
        for ring in 0..<options.seamRings {
            let inset = ring * patch
            let spanX = wide.width - patch - 2 * inset, spanY = wide.height - patch - 2 * inset
            guard spanX > patch, spanY > patch else { break }
            // Half a patch apart, so neighbours overlap and a weak one is covered by the next.
            let countX = max(2, spanX * 2 / patch), countY = max(2, spanY * 2 / patch)
            for index in 0...countX {
                let x = inset + spanX * index / countX
                corners.append((x, inset))
                corners.append((x, inset + spanY))
            }
            for index in 1..<countY {
                let y = inset + spanY * index / countY
                corners.append((inset, y))
                corners.append((inset + spanX, y))
            }
        }
        result.reserveCapacity(corners.count)
        do {
            for (rx, ry) in corners {
                // Centre of the patch in wide pixels, and where it belongs in the ultra-wide.
                let centreX = Double(rx) + Double(patch - 1) / 2, centreY = Double(ry) + Double(patch - 1) / 2
                let idealPixelX = footprint.originX + (centreX + 0.5) * stepX - 0.5
                let idealPixelY = footprint.originY + (centreY + 0.5) * stepY - 0.5
                let tx = Int((idealPixelX - Double(patch - 1) / 2).rounded())
                let ty = Int((idealPixelY - Double(patch - 1) / 2).rounded())
                guard let found = matchPatch(
                    reference: wide, rx: rx, ry: ry, target: ultraWide, tx: tx, ty: ty,
                    size: patch, search: options.search, step: options.sampleStep
                ), !found.atBorder, found.score >= options.minimumScore,
                      found.contrast >= options.minimumContrast else { continue }
                let capturedPixelX = Double(tx) + Double(patch - 1) / 2 + found.dx
                let capturedPixelY = Double(ty) + Double(patch - 1) / 2 + found.dy
                result.append(LensPairMatch(
                    idealX: (idealPixelX - Double(ultraWide.width - 1) / 2) / longSide,
                    idealY: (idealPixelY - Double(ultraWide.height - 1) / 2) / longSide,
                    capturedX: (capturedPixelX - Double(ultraWide.width - 1) / 2) / longSide,
                    capturedY: (capturedPixelY - Double(ultraWide.height - 1) / 2) / longSide
                ))
            }
        }
        return result
    }

    struct PatchMatch {
        var dx: Double
        var dy: Double
        var score: Double
        var contrast: Double
        var atBorder: Bool
    }

    /// The `size` square of `reference` at (rx, ry), looked for in `target` around (tx, ty).
    static func matchPatch(
        reference: LensPairGrayImage, rx: Int, ry: Int,
        target: LensPairGrayImage, tx: Int, ty: Int,
        size: Int, search: Int, step: Int
    ) -> PatchMatch? {
        guard rx >= 0, ry >= 0, rx + size <= reference.width, ry + size <= reference.height,
              tx - search >= 0, ty - search >= 0,
              tx + size + search <= target.width, ty + size + search <= target.height else { return nil }
        var samples: [Float] = []
        samples.reserveCapacity((size / step + 1) * (size / step + 1))
        var y = 0
        while y < size {
            var x = 0
            let row = (ry + y) * reference.width + rx
            while x < size { samples.append(reference.pixels[row + x]); x += step }
            y += step
        }
        let count = Float(samples.count)
        let mean = samples.reduce(0, +) / count
        let variance = samples.reduce(0) { $0 + ($1 - mean) * ($1 - mean) }
        guard variance > 0 else { return nil }
        let side = 2 * search + 1
        var scores = [Double](repeating: -1, count: side * side)
        target.pixels.withUnsafeBufferPointer { pixels in
            samples.withUnsafeBufferPointer { samples in
                for oy in -search...search {
                    for ox in -search...search {
                        var sum: Float = 0, sumSquares: Float = 0, cross: Float = 0
                        var index = 0
                        var y = 0
                        while y < size {
                            let row = (ty + oy + y) * target.width + tx + ox
                            var x = 0
                            while x < size {
                                let value = pixels[row + x]
                                sum += value
                                sumSquares += value * value
                                cross += value * samples[index]
                                index += 1
                                x += step
                            }
                            y += step
                        }
                        let targetVariance = sumSquares - sum * sum / count
                        guard targetVariance > 0 else { continue }
                        scores[(oy + search) * side + ox + search] =
                            Double((cross - sum * mean) / (variance * targetVariance).squareRoot())
                    }
                }
            }
        }
        guard let best = scores.indices.max(by: { scores[$0] < scores[$1] }), scores[best] > -1 else { return nil }
        let bx = best % side, by = best / side
        let atBorder = bx == 0 || by == 0 || bx == side - 1 || by == side - 1
        var subX = 0.0, subY = 0.0
        if !atBorder {
            func vertex(_ before: Double, _ centre: Double, _ after: Double) -> Double {
                let denominator = before - 2 * centre + after
                guard denominator < -1e-9 else { return 0 }
                return min(max(0.5 * (before - after) / denominator, -0.5), 0.5)
            }
            subX = vertex(scores[best - 1], scores[best], scores[best + 1])
            subY = vertex(scores[best - side], scores[best], scores[best + side])
        }
        return PatchMatch(
            dx: Double(bx - search) + subX, dy: Double(by - search) + subY,
            score: scores[best], contrast: Double((variance / count).squareRoot()), atBorder: atBorder
        )
    }
}

// MARK: Fit

public enum LensPairAlignmentFitter {
    public static let minimumMatchesForSimilarity = 16
    public static let minimumMatchesForHomography = 40
    /// A fit must cut the error of its own matches at least this much to be worth applying.
    public static let minimumImprovement = 0.85
    /// Never tighter than this when dropping matches: below it the difference is matching noise.
    static let residualFloor = 1.5e-4

    public static func predicted(_ x: Double, _ y: Double, homography h: [Double], k1: Double) -> (x: Double, y: Double) {
        let w = h[6] * x + h[7] * y + h[8]
        guard abs(w) > 1e-9 else { return (.nan, .nan) }
        let px = (h[0] * x + h[1] * y + h[2]) / w, py = (h[3] * x + h[4] * y + h[5]) / w
        let factor = 1 + k1 * (px * px + py * py)
        return (px * factor, py * factor)
    }

    /// The simplest model the matches support, held to `limits`. Never throws: with too little to go on,
    /// or an answer past the limits, the result is `.none` with the reason.
    public static func fit(
        matches: [LensPairMatch], limits: LensPairAlignmentLimits = .default
    ) -> LensPairAlignment {
        let usable = matches.filter {
            $0.idealX.isFinite && $0.idealY.isFinite && $0.capturedX.isFinite && $0.capturedY.isFinite
        }
        guard usable.count >= minimumMatchesForSimilarity else {
            return .none("too_few_matches", matches: usable.count)
        }
        var reason: String?
        if usable.count >= minimumMatchesForHomography, coversAllQuadrants(usable) {
            switch attempt(.homography, usable, limits) {
            case .success(let fit): return fit
            case .failure(let why): reason = why.text
            }
        } else {
            reason = usable.count < minimumMatchesForHomography ? "few_matches" : "matches_not_spread"
        }
        switch attempt(.similarity, usable, limits) {
        case .success(let fit):
            return LensPairAlignment(
                model: fit.model, homography: fit.homography, k1Delta: fit.k1Delta,
                rmsResidualBefore: fit.rmsResidualBefore, rmsResidual: fit.rmsResidual,
                usedMatches: fit.usedMatches, rejectedMatches: fit.rejectedMatches, reason: reason
            )
        case .failure(let why):
            return .none([reason, why.text].compactMap { $0 }.joined(separator: ";"), matches: usable.count)
        }
    }

    private struct Rejection: Error { let text: String }

    private static func coversAllQuadrants(_ matches: [LensPairMatch]) -> Bool {
        let centreX = matches.reduce(0) { $0 + $1.idealX } / Double(matches.count)
        let centreY = matches.reduce(0) { $0 + $1.idealY } / Double(matches.count)
        var counts = [0, 0, 0, 0]
        for match in matches {
            counts[(match.idealX >= centreX ? 1 : 0) + (match.idealY >= centreY ? 2 : 0)] += 1
        }
        return counts.allSatisfy { $0 >= 4 }
    }

    /// `q` → (homography, k1). Similarity: a, b, tx, ty, k1. Homography: eight terms, k1.
    private static func unpack(_ model: LensPairAlignmentModel, _ q: [Double]) -> (h: [Double], k1: Double) {
        switch model {
        case .none: return (LensPairAlignment.identityHomography, 0)
        case .similarity: return ([1 + q[0], -q[1], q[2], q[1], 1 + q[0], q[3], 0, 0, 1], q[4])
        case .homography:
            return ([1 + q[0], q[1], q[2], q[3], 1 + q[4], q[5], q[6], q[7], 1], q[8])
        }
    }

    private static func errors(_ matches: [LensPairMatch], _ h: [Double], _ k1: Double) -> [Double] {
        matches.map { match in
            let point = predicted(match.idealX, match.idealY, homography: h, k1: k1)
            let dx = point.x - match.capturedX, dy = point.y - match.capturedY
            return (dx * dx + dy * dy).squareRoot()
        }
    }

    private static func rms(_ values: [Double]) -> Double {
        (values.reduce(0) { $0 + $1 * $1 } / Double(max(1, values.count))).squareRoot()
    }

    private static func attempt(
        _ model: LensPairAlignmentModel, _ matches: [LensPairMatch], _ limits: LensPairAlignmentLimits
    ) -> Result<LensPairAlignment, Rejection> {
        var used = matches
        guard var q = solve(model, used) else { return .failure(Rejection(text: "\(model.rawValue)_not_converged")) }
        // Two rounds of dropping matches far off the rest: moving things, repeated texture, parallax.
        for _ in 0..<2 {
            let (h, k1) = unpack(model, q)
            let all = errors(used, h, k1)
            let median = all.sorted()[all.count / 2]
            let limit = max(4 * median, residualFloor)
            let kept = zip(used, all).filter { $0.1 <= limit }.map(\.0)
            let minimum = model == .homography ? minimumMatchesForHomography : minimumMatchesForSimilarity
            guard kept.count < used.count, kept.count >= minimum else { break }
            used = kept
            guard let next = solve(model, used) else {
                return .failure(Rejection(text: "\(model.rawValue)_not_converged"))
            }
            q = next
        }
        let (h, k1) = unpack(model, q)
        guard h.allSatisfy(\.isFinite), k1.isFinite else {
            return .failure(Rejection(text: "\(model.rawValue)_not_finite"))
        }
        // Limits, read off the matrix.
        let scale = (h[0] * h[4] - h[1] * h[3]).magnitude.squareRoot()
        let rotation = atan2(h[3], h[0]) * 180 / .pi
        if abs(rotation) > limits.maximumRotationDegrees { return .failure(Rejection(text: "\(model.rawValue)_rotation")) }
        if abs(scale - 1) > limits.maximumScaleDeviation { return .failure(Rejection(text: "\(model.rawValue)_scale")) }
        if max(abs(h[2]), abs(h[5])) > limits.maximumShift { return .failure(Rejection(text: "\(model.rawValue)_shift")) }
        if max(abs(h[6]), abs(h[7])) > limits.maximumPerspective {
            return .failure(Rejection(text: "\(model.rawValue)_perspective"))
        }
        if abs(k1) > limits.maximumK1Delta { return .failure(Rejection(text: "\(model.rawValue)_k1")) }
        let before = rms(errors(used, LensPairAlignment.identityHomography, 0))
        let after = rms(errors(used, h, k1))
        guard after <= before * minimumImprovement else {
            return .failure(Rejection(text: "\(model.rawValue)_no_gain"))
        }
        return .success(LensPairAlignment(
            model: model, homography: h, k1Delta: k1,
            rmsResidualBefore: before, rmsResidual: after,
            usedMatches: used.count, rejectedMatches: matches.count - used.count, reason: nil
        ))
    }

    /// Levenberg–Marquardt from the identity (the registration already put the pictures within a few
    /// pixels). The matches reach only as far as the wide does, so the terms that grow outside it (the two
    /// perspective terms and k1) carry a small weight towards zero: without it they are free to bend the
    /// part of the ultra-wide nobody measured. The weight: a term of size q moves the unmeasured edge by about
    /// q/4 (perspective) or q/8 (k1); a tenth of that counts as an error of every match.
    private static func solve(_ model: LensPairAlignmentModel, _ matches: [LensPairMatch]) -> [Double]? {
        let free: Int
        var priors: [(index: Int, weight: Double)] = []
        let total = Double(matches.count)
        switch model {
        case .none: return []
        case .similarity:
            free = 5
            priors = [(4, 0.0125)]
        case .homography:
            free = 9
            priors = [(6, 0.025), (7, 0.025), (8, 0.0125)]
        }
        func cost(_ q: [Double]) -> Double {
            let (h, k1) = unpack(model, q)
            var sum = 0.0
            for match in matches {
                let point = predicted(match.idealX, match.idealY, homography: h, k1: k1)
                let dx = point.x - match.capturedX, dy = point.y - match.capturedY
                sum += dx * dx + dy * dy
            }
            for prior in priors { sum += total * prior.weight * prior.weight * q[prior.index] * q[prior.index] }
            return sum
        }
        var q = [Double](repeating: 0, count: free)
        var current = cost(q)
        guard current.isFinite else { return nil }
        var damping = 1e-4
        var converged = false
        for _ in 0..<60 {
            var normalMatrix = [[Double]](repeating: [Double](repeating: 0, count: free), count: free)
            var gradient = [Double](repeating: 0, count: free)
            let (h, k1) = unpack(model, q)
            for match in matches {
                let base = predicted(match.idealX, match.idealY, homography: h, k1: k1)
                let r0 = base.x - match.capturedX, r1 = base.y - match.capturedY
                var j0 = [Double](repeating: 0, count: free), j1 = j0
                for index in 0..<free {
                    var moved = q
                    let step = 1e-6
                    moved[index] += step
                    let (mh, mk) = unpack(model, moved)
                    let point = predicted(match.idealX, match.idealY, homography: mh, k1: mk)
                    j0[index] = (point.x - base.x) / step
                    j1[index] = (point.y - base.y) / step
                }
                for row in 0..<free {
                    gradient[row] += j0[row] * r0 + j1[row] * r1
                    for column in 0..<free { normalMatrix[row][column] += j0[row] * j0[column] + j1[row] * j1[column] }
                }
            }
            for prior in priors {
                let weight = total * prior.weight * prior.weight
                normalMatrix[prior.index][prior.index] += weight
                gradient[prior.index] += weight * q[prior.index]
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
                    if gain <= 1e-20 + 1e-10 * current { converged = true }
                    break
                }
                damping *= 10
            }
            if !improved { converged = true }
            if converged { break }
        }
        return converged && q.allSatisfy(\.isFinite) ? q : nil
    }

    static func solveLinear(_ matrix: [[Double]], _ vector: [Double]) -> [Double]? {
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

    /// Inverse of a 3×3, row-major; `nil` when it has none.
    public static func inverse(_ m: [Double]) -> [Double]? {
        guard m.count == 9 else { return nil }
        let c0 = m[4] * m[8] - m[5] * m[7], c1 = m[5] * m[6] - m[3] * m[8], c2 = m[3] * m[7] - m[4] * m[6]
        let determinant = m[0] * c0 + m[1] * c1 + m[2] * c2
        guard abs(determinant) > 1e-12 else { return nil }
        return [
            c0, m[2] * m[7] - m[1] * m[8], m[1] * m[5] - m[2] * m[4],
            c1, m[0] * m[8] - m[2] * m[6], m[2] * m[3] - m[0] * m[5],
            c2, m[1] * m[6] - m[0] * m[7], m[0] * m[4] - m[1] * m[3]
        ].map { $0 / determinant }
    }

    // MARK: Seam error

    /// How well the two pictures agree along the inside of the wide's edge, with `alignment` applied:
    /// the mean absolute difference of the two, block by block, each block with its own mean taken out
    /// (so a brightness difference between the lenses does not count). Lower is better; `nil` when too
    /// little of the band could be read. `wide` is at the ultra-wide's pixel scale, as for the matcher.
    public static func seamError(
        wide: LensPairGrayImage,
        ultraWide: LensPairGrayImage,
        footprint: LensPairFootprint,
        alignment: LensPairAlignment?,
        field: LensPairResidualField? = nil,
        bandFraction: Double = 0.12,
        block: Int = 12
    ) -> Double? {
        guard wide.isUsable, ultraWide.isUsable, wide.width >= block * 4, wide.height >= block * 4 else { return nil }
        let longSide = Double(max(ultraWide.width, ultraWide.height))
        let stepX = footprint.width / Double(wide.width), stepY = footprint.height / Double(wide.height)
        let band = max(block, Int((Double(min(wide.width, wide.height)) * bandFraction).rounded()))
        let h = alignment?.homography ?? LensPairAlignment.identityHomography
        let k1 = alignment?.k1Delta ?? 0
        let halfWidth = Double(ultraWide.width - 1) / 2, halfHeight = Double(ultraWide.height - 1) / 2
        var total = 0.0
        var blocks = 0
        var widePatch = [Float](repeating: 0, count: block * block)
        var ultraPatch = widePatch
        var by = 2
        while by + block <= wide.height - 2 {
            var bx = 2
            while bx + block <= wide.width - 2 {
                let inBand = bx < band || by < band || bx + block > wide.width - band || by + block > wide.height - band
                if inBand {
                    var complete = true
                    var index = 0
                    outer: for y in 0..<block {
                        for x in 0..<block {
                            let px = footprint.originX + (Double(bx + x) + 0.5) * stepX - 0.5
                            let py = footprint.originY + (Double(by + y) + 0.5) * stepY - 0.5
                            var idealX = (px - halfWidth) / longSide, idealY = (py - halfHeight) / longSide
                            if let field {
                                let moved = field.displacement(atX: idealX, y: idealY)
                                idealX += moved.x
                                idealY += moved.y
                            }
                            let point = predicted(idealX, idealY, homography: h, k1: k1)
                            guard let value = ultraWide.sample(
                                point.x * longSide + halfWidth, point.y * longSide + halfHeight
                            ) else { complete = false; break outer }
                            widePatch[index] = wide.pixels[(by + y) * wide.width + bx + x]
                            ultraPatch[index] = value
                            index += 1
                        }
                    }
                    if complete {
                        let count = Float(block * block)
                        let wideMean = widePatch.reduce(0, +) / count, ultraMean = ultraPatch.reduce(0, +) / count
                        var sum: Float = 0
                        for index in 0..<(block * block) {
                            sum += abs((widePatch[index] - wideMean) - (ultraPatch[index] - ultraMean))
                        }
                        total += Double(sum / count)
                        blocks += 1
                    }
                }
                bx += block
            }
            by += block
        }
        guard blocks >= 8 else { return nil }
        return total / Double(blocks)
    }
}
