import CoreGraphics
import CameraQualityRender
import CoreImage
import Foundation
import simd

/// CALIB1101: turns a still of the Checker screen into per-patch measurements, ΔE2000 and a
/// correction matrix. Pure maths on a bitmap, so it runs and is tested on the Mac host.
public enum CameraCalibrationAnalysis {
    public enum Failure: Error, Equatable, LocalizedError {
        case chartNotFound(String)
        case notEnoughPatches

        public var errorDescription: String? {
            switch self {
            case .chartNotFound(let why): "The BOKKI Chart screen was not found in the photo (\(why)). Fill the frame with the whole screen."
            case .notEnoughPatches: "Too few patches could be read."
            }
        }
    }

    // MARK: Screen geometry (Checker side, origin top-left, pixels)

    /// The four fiducial centres on the Checker screen: top-left, top-right, bottom-right, bottom-left.
    public static func fiducialCentres(width: Double, height: Double) -> [SIMD2<Double>] {
        let short = min(width, height)
        let size = 0.06 * short, inset = 0.02 * short
        let a = inset + size / 2
        return [SIMD2(a, a), SIMD2(width - a, a), SIMD2(width - a, height - a), SIMD2(a, height - a)]
    }

    /// A patch's rectangle on the Checker screen for the full-screen-fill layout.
    public static func patchRect(row: Int, column: Int, layout: CalibrationLayout,
                                 width: Double, height: Double) -> CGRect {
        let short = min(width, height)
        let margin = layout.marginFraction * short
        let g = layout.gapFraction
        let cols = Double(layout.columns), rows = Double(layout.rows)
        let pw = (width - 2 * margin) / (cols + (cols - 1) * g)
        let ph = (height - 2 * margin) / (rows + (rows - 1) * g)
        return CGRect(x: margin + Double(column) * pw * (1 + g), y: margin + Double(row) * ph * (1 + g),
                      width: pw, height: ph)
    }

    /// The Checker canvas size for a layout: the display in the orientation the grid was drawn.
    public static func canvasSize(display: CalibrationDisplayInfo, layout: CalibrationLayout) -> SIMD2<Double> {
        let a = Double(min(display.widthPx, display.heightPx)), b = Double(max(display.widthPx, display.heightPx))
        return layout.orientation == "landscape" ? SIMD2(b, a) : SIMD2(a, b)
    }

    // MARK: Photo

    /// A photo raster the screen finder and flat reader can sample, origin top-left.
    public protocol Raster {
        var width: Int { get }
        var height: Int { get }
        func rgb(_ x: Int, _ y: Int) -> SIMD3<Double>
    }

    /// An RGBA8 bitmap of the photo in Display P3 (gamma-encoded), origin top-left.
    public struct Bitmap: Raster, @unchecked Sendable {
        public let width: Int
        public let height: Int
        public let pixels: [UInt8]

        public init?(image: CIImage, context: CIContext = CameraGPUResources.context(.background)) {
            let extent = image.extent.integral
            guard extent.width > 0, extent.height > 0, !extent.isInfinite,
                  let space = CGColorSpace(name: CGColorSpace.displayP3) else { return nil }
            width = Int(extent.width)
            height = Int(extent.height)
            var buffer = [UInt8](repeating: 0, count: width * height * 4)
            // `render(toBitmap:)` writes the top of the image into row 0 already (no extra flip).
            let placed = image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            context.render(placed, toBitmap: &buffer, rowBytes: width * 4,
                           bounds: CGRect(x: 0, y: 0, width: width, height: height), format: .RGBA8, colorSpace: space)
            pixels = buffer
        }

        public func rgb(_ x: Int, _ y: Int) -> SIMD3<Double> {
            let i = (min(max(y, 0), height - 1) * width + min(max(x, 0), width - 1)) * 4
            return SIMD3(Double(pixels[i]), Double(pixels[i + 1]), Double(pixels[i + 2])) / 255
        }
    }

    /// CALIBV2-1101: a RAW photo developed without tone mapping, as linear Display P3 floats.
    public struct LinearBitmap: Raster, Sendable {
        public let width: Int
        public let height: Int
        public let pixels: [Float]

        /// Renders `image` (Core Image working space) scaled to at most `maxDimension` pixels.
        /// CALIBHEAT1101 (user: the phone got hot): the shared Metal context, not a new one per shot.
        public init?(image: CIImage, maxDimension: Double = 1200,
                     context: CIContext = CameraGPUResources.context(.background)) {
            let scale = min(1, maxDimension / max(image.extent.width, image.extent.height))
            let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let extent = scaled.extent.integral
            guard extent.width > 0, extent.height > 0, !extent.isInfinite,
                  let space = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3) else { return nil }
            width = Int(extent.width)
            height = Int(extent.height)
            var buffer = [Float](repeating: 0, count: width * height * 4)
            let placed = scaled.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            context.render(placed, toBitmap: &buffer, rowBytes: width * 16,
                           bounds: CGRect(x: 0, y: 0, width: width, height: height), format: .RGBAf, colorSpace: space)
            pixels = buffer
        }

        public init(width: Int, height: Int, pixels: [Float]) {
            self.width = width
            self.height = height
            self.pixels = pixels
        }

        public func rgb(_ x: Int, _ y: Int) -> SIMD3<Double> {
            let i = (min(max(y, 0), height - 1) * width + min(max(x, 0), width - 1)) * 4
            return SIMD3(Double(pixels[i]), Double(pixels[i + 1]), Double(pixels[i + 2]))
        }
    }

    /// CALIBV2-1101: a DNG developed for measuring — no boost, local tone mapping or EDR, so screen
    /// brightness reaches the numbers in proportion (the HEIC pipeline pulled every grey to ~0.8).
    public static func developRAW(_ data: Data, maxDimension: Double = 1200) -> CIImage? {
        guard let filter = CIRAWFilter(imageData: data, identifierHint: nil) else { return nil }
        // CALIBHEAT1101: demosaic straight at the measuring size (the GPU's reduced-size path)
        // instead of developing all 12–48 MP and throwing most of it away.
        let native = max(filter.nativeSize.width, filter.nativeSize.height)
        if native > 0 { filter.scaleFactor = Float(min(1, maxDimension / native)) }
        filter.boostAmount = 0
        filter.boostShadowAmount = 0
        filter.localToneMapAmount = 0
        filter.extendedDynamicRangeAmount = 0
        filter.exposure = 0
        filter.baselineExposure = 0
        filter.isGamutMappingEnabled = false
        return filter.outputImage
    }

    /// The four fiducial centroids in the photo (TL, TR, BR, BL), found as the bright blobs at the
    /// extreme corners of the bright content. Works on a ≤ 900 px copy of the coordinates.
    public static func findFiducials(in bitmap: Bitmap) throws -> [SIMD2<Double>] {
        let step = max(1, max(bitmap.width, bitmap.height) / 900)
        let w = bitmap.width / step, h = bitmap.height / step
        var lum = [Double](repeating: 0, count: w * h)
        var peak = 0.0
        for y in 0..<h { for x in 0..<w {
            let v = bitmap.luma(x * step, y * step)
            lum[y * w + x] = v
            peak = max(peak, v)
        } }
        guard peak > 0.3 else { throw Failure.chartNotFound("too dark") }
        let threshold = peak * 0.7
        var bright = [Bool](repeating: false, count: w * h)
        for i in 0..<lum.count { bright[i] = lum[i] >= threshold }
        // Extreme bright pixel per diagonal direction.
        let directions: [SIMD2<Double>] = [SIMD2(-1, -1), SIMD2(1, -1), SIMD2(1, 1), SIMD2(-1, 1)]
        var seeds: [Int] = []
        for d in directions {
            var best = -Double.infinity, bestIndex = -1
            for y in 0..<h { for x in 0..<w where bright[y * w + x] {
                let score = d.x * Double(x) + d.y * Double(y)
                if score > best { best = score; bestIndex = y * w + x }
            } }
            guard bestIndex >= 0 else { throw Failure.chartNotFound("no bright corners") }
            seeds.append(bestIndex)
        }
        var centres: [SIMD2<Double>] = []
        var areas: [Int] = []
        let limit = w * h / 20
        for seed in seeds {
            var visited = Set<Int>([seed]), stack = [seed]
            var sum = SIMD2<Double>(0, 0)
            while let i = stack.popLast() {
                sum += SIMD2(Double(i % w), Double(i / w))
                guard visited.count < limit else { break }
                for n in [i - 1, i + 1, i - w, i + w] where n >= 0 && n < w * h && bright[n] && !visited.contains(n) {
                    if abs(n % w - i % w) > 1 { continue }
                    visited.insert(n)
                    stack.append(n)
                }
            }
            guard visited.count < limit else { throw Failure.chartNotFound("corner marker merges with the picture") }
            areas.append(visited.count)
            centres.append(sum / Double(visited.count) * Double(step) + SIMD2(Double(step) / 2, Double(step) / 2))
        }
        guard let small = areas.min(), let large = areas.max(), small >= 4, Double(large) / Double(small) < 3.5 else {
            throw Failure.chartNotFound("corner markers differ in size")
        }
        return centres
    }

    /// Homography H (row-major 3×3) with H·[sx, sy, 1] ∝ [px, py, 1].
    public static func homography(from source: [SIMD2<Double>], to target: [SIMD2<Double>]) -> [Double]? {
        guard source.count == 4, target.count == 4 else { return nil }
        var a = [[Double]](), b = [Double]()
        for (s, t) in zip(source, target) {
            a.append([s.x, s.y, 1, 0, 0, 0, -s.x * t.x, -s.y * t.x]); b.append(t.x)
            a.append([0, 0, 0, s.x, s.y, 1, -s.x * t.y, -s.y * t.y]); b.append(t.y)
        }
        guard let h = solve(a, b) else { return nil }
        return h + [1]
    }

    static func apply(_ h: [Double], _ p: SIMD2<Double>) -> SIMD2<Double> {
        let w = h[6] * p.x + h[7] * p.y + h[8]
        return SIMD2((h[0] * p.x + h[1] * p.y + h[2]) / w, (h[3] * p.x + h[4] * p.y + h[5]) / w)
    }

    /// Gaussian elimination with partial pivoting.
    static func solve(_ matrix: [[Double]], _ vector: [Double]) -> [Double]? {
        var a = matrix, b = vector
        let n = b.count
        for col in 0..<n {
            guard let pivot = (col..<n).max(by: { abs(a[$0][col]) < abs(a[$1][col]) }), abs(a[pivot][col]) > 1e-12 else {
                return nil
            }
            a.swapAt(col, pivot); b.swapAt(col, pivot)
            for row in 0..<n where row != col {
                let f = a[row][col] / a[col][col]
                if f == 0 { continue }
                for k in col..<n { a[row][k] -= f * a[col][k] }
                b[row] -= f * b[col]
            }
        }
        return (0..<n).map { b[$0] / a[$0][$0] }
    }

    /// Average P3 (gamma) colour of each patch's inner half, sampled on a 9×9 grid through `h`.
    public static func samplePatches(in bitmap: Bitmap, homography h: [Double], layout: CalibrationLayout,
                                     patches: [CalibrationPatch], canvas: SIMD2<Double>) -> [SIMD3<Double>] {
        patches.map { patch in
            let r = patchRect(row: patch.row, column: patch.column, layout: layout, width: canvas.x, height: canvas.y)
            let inner = r.insetBy(dx: r.width / 4, dy: r.height / 4)
            var sum = SIMD3<Double>(0, 0, 0)
            for j in 0..<9 { for i in 0..<9 {
                let s = SIMD2(Double(inner.minX) + Double(inner.width) * (Double(i) + 0.5) / 9,
                              Double(inner.minY) + Double(inner.height) * (Double(j) + 0.5) / 9)
                let p = apply(h, s)
                sum += bitmap.rgb(Int(p.x), Int(p.y))
            } }
            return sum / 81
        }
    }

    /// One photo of the chart → measured P3 per patch. The Checker may be held in any of four
    /// rotations relative to the camera, so each corner order is tried and the one whose patches
    /// sit closest to their targets wins (a wrong order lands on other patches, far off target).
    public static func measure(photo: CIImage, display: CalibrationDisplayInfo, layout: CalibrationLayout,
                               patches: [CalibrationPatch], context: CIContext = CIContext()) throws -> [SIMD3<Double>] {
        guard let bitmap = Bitmap(image: photo, context: context) else { throw Failure.chartNotFound("unreadable photo") }
        let found = try findFiducials(in: bitmap)
        let canvas = canvasSize(display: display, layout: layout)
        let screen = fiducialCentres(width: canvas.x, height: canvas.y)
        let targets = patches.map { lab(p3: SIMD3($0.p3[0], $0.p3[1], $0.p3[2])) }
        var best: (score: Double, values: [SIMD3<Double>])?
        for turn in 0..<4 {
            let rotated = (0..<4).map { found[($0 + turn) % 4] }
            guard let h = homography(from: screen, to: rotated) else { continue }
            let values = samplePatches(in: bitmap, homography: h, layout: layout, patches: patches, canvas: canvas)
            let score = zip(values, targets).map { deltaE2000(lab(p3: $0), $1) }.reduce(0, +)
            if best == nil || score < best!.score { best = (score, values) }
        }
        guard let best else { throw Failure.chartNotFound("screen corners do not form a rectangle") }
        return best.values
    }

    /// The Checker screen's four corners (TL, TR, BR, BL as seen in the photo), found from two
    /// photos at locked exposure: the screen all white and all black. Only the screen changes
    /// between them, so lamps, windows and reflections in the room drop out.
    public static func screenCorners<R: Raster>(white: R, black: R) throws -> [SIMD2<Double>] {
        guard white.width == black.width, white.height == black.height else {
            throw Failure.chartNotFound("photos differ in size")
        }
        let step = max(1, max(white.width, white.height) / 600)
        let w = white.width / step, h = white.height / step
        var diff = [Double](repeating: 0, count: w * h)
        for y in 0..<h { for x in 0..<w {
            diff[y * w + x] = white.luma(x * step, y * step) - black.luma(x * step, y * step)
        } }
        let peak = diff.sorted()[Int(Double(diff.count - 1) * 0.995)]
        // Linear RAW metered on the white screen sits near mid-grey, so the floor is low.
        guard peak > 0.02 else { throw Failure.chartNotFound("the screen did not change between white and black") }
        let lit = diff.map { $0 >= peak * 0.5 }
        // The screen is the largest lit region; stray reflections are small.
        var label = [Int](repeating: -1, count: w * h)
        var best: [Int] = []
        for start in 0..<(w * h) where lit[start] && label[start] < 0 {
            var region: [Int] = [], stack = [start]
            label[start] = start
            while let i = stack.popLast() {
                region.append(i)
                let x = i % w
                for n in [x > 0 ? i - 1 : -1, x < w - 1 ? i + 1 : -1, i - w, i + w]
                where n >= 0 && n < w * h && lit[n] && label[n] < 0 {
                    label[n] = start
                    stack.append(n)
                }
            }
            if region.count > best.count { best = region }
        }
        guard Double(best.count) > Double(w * h) * 0.08 else {
            throw Failure.chartNotFound("the screen is too small in the frame")
        }
        let directions: [SIMD2<Double>] = [SIMD2(-1, -1), SIMD2(1, -1), SIMD2(1, 1), SIMD2(-1, 1)]
        return directions.map { d in
            let i = best.max { d.x * Double($0 % w) + d.y * Double($0 / w) < d.x * Double($1 % w) + d.y * Double($1 / w) }!
            return SIMD2(Double(i % w) + 0.5, Double(i / w) + 0.5) * Double(step)
        }
    }

    /// Chart photo → measured P3 per patch, using screen corners from `screenCorners`. As with
    /// `measure(photo:…)`, each of the four rotations is tried and the closest match wins.
    public static func measure(chart bitmap: Bitmap, corners: [SIMD2<Double>], display: CalibrationDisplayInfo,
                               layout: CalibrationLayout, patches: [CalibrationPatch]) throws -> [SIMD3<Double>] {
        let canvas = canvasSize(display: display, layout: layout)
        let screen = [SIMD2(0, 0), SIMD2(canvas.x, 0), SIMD2(canvas.x, canvas.y), SIMD2(0, canvas.y)]
        let targets = patches.map { lab(p3: SIMD3($0.p3[0], $0.p3[1], $0.p3[2])) }
        var best: (score: Double, values: [SIMD3<Double>])?
        for turn in 0..<4 {
            let rotated = (0..<4).map { corners[($0 + turn) % 4] }
            guard let h = homography(from: screen, to: rotated) else { continue }
            let values = samplePatches(in: bitmap, homography: h, layout: layout, patches: patches, canvas: canvas)
            let score = zip(values, targets).map { deltaE2000(lab(p3: $0), $1) }.reduce(0, +)
            if best == nil || score < best!.score { best = (score, values) }
        }
        guard let best else { throw Failure.chartNotFound("screen corners do not form a rectangle") }
        return best.values
    }

    /// Full-screen colour photo → its P3, averaged over the middle half of the screen quad.
    public static func measureFlat<R: Raster>(_ bitmap: R, corners: [SIMD2<Double>]) -> SIMD3<Double> {
        flatStats(bitmap, corners: corners).mean
    }

    /// CALIBV2-1101: the flat's mean and how uneven it is (std / mean of luminance over the samples).
    /// A still phone sees one colour there; a moved phone puts bezel or room into the samples.
    public static func flatStats<R: Raster>(_ bitmap: R, corners: [SIMD2<Double>])
        -> (mean: SIMD3<Double>, unevenness: Double) {
        var values: [SIMD3<Double>] = []
        values.reserveCapacity(225)
        for j in 0..<15 { for i in 0..<15 {
            let u = 0.25 + 0.5 * (Double(i) + 0.5) / 15, v = 0.25 + 0.5 * (Double(j) + 0.5) / 15
            let top = corners[0] + (corners[1] - corners[0]) * u
            let bottom = corners[3] + (corners[2] - corners[3]) * u
            let p = top + (bottom - top) * v
            values.append(bitmap.rgb(Int(p.x), Int(p.y)))
        } }
        let mean = values.reduce(SIMD3<Double>(0, 0, 0), +) / Double(values.count)
        let lumas = values.map(luminance)
        let m = luminance(mean)
        let variance = lumas.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(lumas.count)
        return (mean, m > 1e-6 ? sqrt(variance) / m : 0)
    }

    static func luminance(_ c: SIMD3<Double>) -> Double { (p3ToXYZ * c).y }

    /// CALIBFF1101: the white and black shots sampled at the flat positions. Dividing each flat by
    /// them (per position) removes lens vignetting and screen fall-off, which made a still phone
    /// read 9–12 % uneven and look like it had moved.
    public struct FlatField: Sendable {
        public let white: [SIMD3<Double>]
        public let black: [SIMD3<Double>]
        let corners: [SIMD2<Double>]
    }

    /// The 15 × 15 positions over the middle half of the screen quad, each a 5 × 5 pixel average.
    static func flatSamples<R: Raster>(_ bitmap: R, corners: [SIMD2<Double>]) -> [SIMD3<Double>] {
        var values: [SIMD3<Double>] = []
        values.reserveCapacity(225)
        for j in 0..<15 { for i in 0..<15 {
            let u = 0.25 + 0.5 * (Double(i) + 0.5) / 15, v = 0.25 + 0.5 * (Double(j) + 0.5) / 15
            let top = corners[0] + (corners[1] - corners[0]) * u
            let bottom = corners[3] + (corners[2] - corners[3]) * u
            let p = top + (bottom - top) * v
            var sum = SIMD3<Double>(0, 0, 0)
            for dy in -2...2 { for dx in -2...2 { sum += bitmap.rgb(Int(p.x) + dx, Int(p.y) + dy) } }
            values.append(sum / 25)
        } }
        return values
    }

    public static func flatField<R: Raster>(white: R, black: R, corners: [SIMD2<Double>]) -> FlatField {
        FlatField(white: flatSamples(white, corners: corners), black: flatSamples(black, corners: corners), corners: corners)
    }

    /// The flat as linear P3 with the white screen at luminance 1 and the black screen at 0, taken
    /// position by position, and how uneven that ratio is (std / mean) — near 0 for a still phone.
    public static func flatStats<R: Raster>(_ bitmap: R, field: FlatField) -> (mean: SIMD3<Double>, unevenness: Double) {
        let samples = flatSamples(bitmap, corners: field.corners)
        var normalised: [SIMD3<Double>] = []
        for (k, v) in samples.enumerated() {
            let span = luminance(field.white[k] - field.black[k])
            guard span > 1e-5 else { continue }
            normalised.append((v - field.black[k]) / span)
        }
        guard !normalised.isEmpty else { return (SIMD3(0, 0, 0), 1) }
        let mean = normalised.reduce(SIMD3<Double>(0, 0, 0), +) / Double(normalised.count)
        let m = luminance(mean)
        let lumas = normalised.map(luminance)
        let variance = lumas.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(lumas.count)
        // Near-black flats have almost no signal; judge them against a floor instead of their own mean.
        return (mean, sqrt(variance) / max(m, 0.05))
    }

    /// Luminance (Y) of a linear Display P3 colour.
    public static func luminanceOf(_ c: SIMD3<Double>) -> Double { luminance(c) }

    /// CALIBV2-1101: weighted least squares M·measured ≈ target on linear values, pulled toward the
    /// identity by `ridge` (relative to the weighted signal) so a few noisy patches cannot swing it.
    public static func fitLinearMatrix(measured: [SIMD3<Double>], target: [SIMD3<Double>], weights: [Double],
                                       ridge: Double = 0.02) -> simd_double3x3? {
        guard measured.count >= 6, measured.count == target.count, weights.count == measured.count else { return nil }
        var mmT = simd_double3x3(0), tmT = simd_double3x3(0)
        var energy = 0.0
        for ((m, t), w) in zip(zip(measured, target), weights) {
            mmT += w * simd_double3x3(columns: (m * m.x, m * m.y, m * m.z))
            tmT += w * simd_double3x3(columns: (t * m.x, t * m.y, t * m.z))
            energy += w * simd_length_squared(m)
        }
        let lambda = ridge * energy / 3
        mmT += lambda * matrix_identity_double3x3
        tmT += lambda * matrix_identity_double3x3
        guard abs(mmT.determinant) > 1e-12 else { return nil }
        return tmT * mmT.inverse
    }

    /// One photo of a full-screen colour (`flat` target) → its measured P3: the average of the
    /// centre `fraction` of the frame, which lies on the screen whenever the screen fills the frame.
    /// Every pixel there shows the same colour, so no corner markers or geometry are needed.
    public static func measureFlat(photo: CIImage, fraction: Double = 0.3,
                                   context: CIContext = CIContext()) throws -> SIMD3<Double> {
        let e = photo.extent
        let centre = CGRect(x: e.midX - e.width * fraction / 2, y: e.midY - e.height * fraction / 2,
                            width: e.width * fraction, height: e.height * fraction)
        guard let bitmap = Bitmap(image: photo.cropped(to: centre), context: context) else {
            throw Failure.chartNotFound("unreadable photo")
        }
        let step = max(1, max(bitmap.width, bitmap.height) / 200)
        var sum = SIMD3<Double>(0, 0, 0), count = 0.0
        for y in stride(from: 0, to: bitmap.height, by: step) {
            for x in stride(from: 0, to: bitmap.width, by: step) { sum += bitmap.rgb(x, y); count += 1 }
        }
        guard count > 0 else { throw Failure.notEnoughPatches }
        return sum / count
    }

    // MARK: Colour

    static func decode(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    static func encode(_ v: Double) -> Double {
        let c = min(max(v, 0), 1)
        return c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055
    }
    public static func linear(_ p3: SIMD3<Double>) -> SIMD3<Double> { SIMD3(decode(p3.x), decode(p3.y), decode(p3.z)) }
    public static func gamma(_ lin: SIMD3<Double>) -> SIMD3<Double> { SIMD3(encode(lin.x), encode(lin.y), encode(lin.z)) }

    /// Display P3 (linear) → XYZ (D65).
    static let p3ToXYZ = simd_double3x3(rows: [
        SIMD3(0.4865709, 0.2656677, 0.1982173),
        SIMD3(0.2289746, 0.6917385, 0.0792869),
        SIMD3(0.0000000, 0.0451134, 1.0439444),
    ])

    public static func lab(p3 gammaP3: SIMD3<Double>) -> SIMD3<Double> {
        let xyz = p3ToXYZ * linear(gammaP3)
        let white = SIMD3(0.95047, 1.0, 1.08883)
        func f(_ t: Double) -> Double { t > 216.0 / 24389 ? cbrt(t) : (24389.0 / 27 * t + 16) / 116 }
        let fx = f(xyz.x / white.x), fy = f(xyz.y / white.y), fz = f(xyz.z / white.z)
        return SIMD3(116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz))
    }

    /// CIEDE2000.
    public static func deltaE2000(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
        let (l1, a1, b1) = (a.x, a.y, a.z), (l2, a2, b2) = (b.x, b.y, b.z)
        let c1 = hypot(a1, b1), c2 = hypot(a2, b2), cm = (c1 + c2) / 2
        let g = 0.5 * (1 - sqrt(pow(cm, 7) / (pow(cm, 7) + pow(25, 7))))
        let a1p = (1 + g) * a1, a2p = (1 + g) * a2
        let c1p = hypot(a1p, b1), c2p = hypot(a2p, b2)
        func hue(_ x: Double, _ y: Double) -> Double {
            guard x != 0 || y != 0 else { return 0 }
            let h = atan2(y, x) * 180 / .pi
            return h < 0 ? h + 360 : h
        }
        let h1p = hue(a1p, b1), h2p = hue(a2p, b2)
        let dLp = l2 - l1, dCp = c2p - c1p
        var dhp = 0.0
        if c1p * c2p != 0 {
            dhp = h2p - h1p
            if dhp > 180 { dhp -= 360 } else if dhp < -180 { dhp += 360 }
        }
        let dHp = 2 * sqrt(c1p * c2p) * sin(dhp * .pi / 360)
        let lpm = (l1 + l2) / 2, cpm = (c1p + c2p) / 2
        var hpm = h1p + h2p
        if c1p * c2p != 0 {
            if abs(h1p - h2p) > 180 { hpm += h1p + h2p < 360 ? 360 : -360 }
            hpm /= 2
        }
        let t = 1 - 0.17 * cos((hpm - 30) * .pi / 180) + 0.24 * cos(2 * hpm * .pi / 180)
            + 0.32 * cos((3 * hpm + 6) * .pi / 180) - 0.20 * cos((4 * hpm - 63) * .pi / 180)
        let dTheta = 30 * exp(-pow((hpm - 275) / 25, 2))
        let rc = 2 * sqrt(pow(cpm, 7) / (pow(cpm, 7) + pow(25, 7)))
        let sl = 1 + 0.015 * pow(lpm - 50, 2) / sqrt(20 + pow(lpm - 50, 2))
        let sc = 1 + 0.045 * cpm, sh = 1 + 0.015 * cpm * t
        let rt = -sin(2 * dTheta * .pi / 180) * rc
        return sqrt(pow(dLp / sl, 2) + pow(dCp / sc, 2) + pow(dHp / sh, 2) + rt * (dCp / sc) * (dHp / sh))
    }

    /// Least-squares 3×3 matrix M (linear P3) with M·measured ≈ target, over all patches.
    public static func fitMatrix(measured: [SIMD3<Double>], target: [SIMD3<Double>]) -> simd_double3x3? {
        guard measured.count >= 6, measured.count == target.count else { return nil }
        var mmT = simd_double3x3(0), tmT = simd_double3x3(0)
        for (m, t) in zip(measured.map(linear), target.map(linear)) {
            mmT += simd_double3x3(columns: (m * m.x, m * m.y, m * m.z))
            tmT += simd_double3x3(columns: (t * m.x, t * m.y, t * m.z))
        }
        guard abs(mmT.determinant) > 1e-12 else { return nil }
        return tmT * mmT.inverse
    }
}

extension CameraCalibrationAnalysis.Raster {
    func luma(_ x: Int, _ y: Int) -> Double {
        let c = rgb(x, y)
        return 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z
    }
}
