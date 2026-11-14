// DISTTABLE1112 (tuning): measures the ultra-wide's leftover distortion from one Multi Photo pair.
//
// Build (from the repository root; top-level code has to be in a file called main.swift):
//   mkdir -p /tmp/tune && cp Scripts/tune_lens_pair.swift /tmp/tune/main.swift && swiftc -O /tmp/tune/main.swift \
//     Packages/CameraContracts/Sources/CameraContracts/LensPairDistortionFitter.swift -o /tmp/tune/tune_lens_pair
// Which exported file is which lens:
//   tune_lens_pair --identify a.jpg,b.jpg,c.jpg,d.jpg --zoom 2.0651
// Whole run on a phone (shoot, pull, measure): Scripts/tune_lens_pair_device.sh
// Measure:
//   tune_lens_pair --wide wide.jpg --ultra ultra.jpg --zoom 2.0651 [--grid 11] [--order 1] [--json out.json]
// Self-check (makes an ultra-wide picture with known values out of a wide one):
//   tune_lens_pair --wide wide.jpg --zoom 2.0651 --synth out.png --k1 -0.08 [--scale 1.02] [--shift 0.003,-0.002]
//
// Lengths are in units of the ultra-wide picture's long side, about its centre, y down, as in the table.
// The scene must be far away (several metres or more): close things sit in different places for the two
// lenses and would be read as distortion.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct Gray {
    var width: Int
    var height: Int
    var pixels: [Float]

    func at(_ x: Int, _ y: Int) -> Float { pixels[y * width + x] }

    /// Bilinear; outside the picture reads `outside`.
    func sample(_ x: Double, _ y: Double, outside: Float = 0.5) -> Float {
        guard x >= 0, y >= 0, x <= Double(width - 1), y <= Double(height - 1) else { return outside }
        let x0 = min(Int(x), width - 2), y0 = min(Int(y), height - 2)
        let fx = Float(x - Double(x0)), fy = Float(y - Double(y0))
        let top = at(x0, y0) * (1 - fx) + at(x0 + 1, y0) * fx
        let bottom = at(x0, y0 + 1) * (1 - fx) + at(x0 + 1, y0 + 1) * fx
        return top * (1 - fy) + bottom * fy
    }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(1)
}

/// The picture upright (EXIF applied), as grey, drawn at `size` (its own size when nil).
func loadGray(_ path: String, size: (Int, Int)? = nil) -> Gray {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { fail("cannot open \(path)") }
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: 16_384,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { fail("cannot decode \(path)") }
    let width = size?.0 ?? image.width, height = size?.1 ?? image.height
    var bytes = [UInt8](repeating: 0, count: width * height)
    let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
        guard let context = CGContext(
            data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpace(name: CGColorSpace.linearGray)!, bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return false }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return true
    }
    guard drawn else { fail("cannot draw \(path)") }
    return Gray(width: width, height: height, pixels: bytes.map { Float($0) / 255 })
}

func writePNG(_ gray: Gray, _ path: String) {
    let bytes = gray.pixels.map { UInt8(max(0, min(255, ($0 * 255).rounded()))) }
    guard let provider = CGDataProvider(data: Data(bytes) as CFData),
          let image = CGImage(
              width: gray.width, height: gray.height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: gray.width,
              space: CGColorSpace(name: CGColorSpace.linearGray)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
              provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
          ),
          let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { fail("cannot write \(path)") }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { fail("cannot write \(path)") }
}

func shrink(_ gray: Gray, by factor: Int) -> Gray {
    let width = gray.width / factor, height = gray.height / factor
    var pixels = [Float](repeating: 0, count: width * height)
    for y in 0..<height {
        for x in 0..<width {
            var sum: Float = 0
            for dy in 0..<factor { for dx in 0..<factor { sum += gray.at(x * factor + dx, y * factor + dy) } }
            pixels[y * width + x] = sum / Float(factor * factor)
        }
    }
    return Gray(width: width, height: height, pixels: pixels)
}

struct PatchMatch {
    var dx: Double
    var dy: Double
    var score: Double
    var contrast: Double
    var atBorder: Bool
}

/// Finds the `size` square of `reference` at (rx, ry) inside `target` near (tx, ty), within `search` pixels.
func matchPatch(reference: Gray, rx: Int, ry: Int, target: Gray, tx: Int, ty: Int, size: Int, search: Int, step: Int) -> PatchMatch? {
    guard rx >= 0, ry >= 0, rx + size <= reference.width, ry + size <= reference.height,
          tx - search >= 0, ty - search >= 0, tx + size + search <= target.width, ty + size + search <= target.height
    else { return nil }
    var samples: [Float] = []
    samples.reserveCapacity((size / step + 1) * (size / step + 1))
    var y = 0
    while y < size {
        var x = 0
        while x < size { samples.append(reference.at(rx + x, ry + y)); x += step }
        y += step
    }
    let count = Float(samples.count)
    let mean = samples.reduce(0, +) / count
    let variance = samples.reduce(0) { $0 + ($1 - mean) * ($1 - mean) }
    guard variance > 0 else { return nil }
    let side = 2 * search + 1
    var scores = [Double](repeating: -1, count: side * side)
    for oy in -search...search {
        for ox in -search...search {
            var sum: Float = 0, sumSquares: Float = 0, cross: Float = 0
            var index = 0
            var y = 0
            while y < size {
                let row = (ty + oy + y) * target.width + tx + ox
                var x = 0
                while x < size {
                    let value = target.pixels[row + x]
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
            scores[(oy + search) * side + ox + search] = Double((cross - sum * mean) / (variance * targetVariance).squareRoot())
        }
    }
    guard let best = scores.indices.max(by: { scores[$0] < scores[$1] }) else { return nil }
    let bx = best % side, by = best / side
    let atBorder = bx == 0 || by == 0 || bx == side - 1 || by == side - 1
    var subX = 0.0, subY = 0.0
    if !atBorder {
        func peak(_ a: Double, _ b: Double, _ c: Double) -> Double {
            let denominator = a - 2 * b + c
            return denominator < 0 ? max(-0.5, min(0.5, 0.5 * (a - c) / denominator)) : 0
        }
        subX = peak(scores[by * side + bx - 1], scores[best], scores[by * side + bx + 1])
        subY = peak(scores[(by - 1) * side + bx], scores[best], scores[(by + 1) * side + bx])
    }
    return PatchMatch(
        dx: Double(bx - search) + subX, dy: Double(by - search) + subY, score: scores[best],
        contrast: Double((variance / count).squareRoot()), atBorder: atBorder
    )
}

// MARK: - Arguments

var options: [String: String] = [:]
var arguments = Array(CommandLine.arguments.dropFirst())
while !arguments.isEmpty {
    let key = arguments.removeFirst()
    guard key.hasPrefix("--"), !arguments.isEmpty else { fail("unexpected argument \(key)") }
    options[String(key.dropFirst(2))] = arguments.removeFirst()
}
// MARK: - Which file is which lens

// The exported files of one take come in no fixed order (11/12: wide was file 2 in one take and file 0 in
// the next). `--identify a.jpg,b.jpg,c.jpg,d.jpg --zoom z` works it out from the pictures: the merged photo
// holds the wide's own pixels in its middle, so that pair matches almost perfectly; the ultra-wide is the
// remaining picture that contains the wide best.
if let list = options["identify"] {
    guard let zoom = options["zoom"].flatMap(Double.init), zoom > 1 else { fail("--identify needs --zoom") }
    let paths = list.split(separator: ",").map(String.init)
    guard paths.count >= 2 else { fail("--identify a.jpg,b.jpg,...") }
    // IDZOOM1113: the ratio differs by phone (iPhone 11 Pro 1.93, iPhone 18 Pro Max 1.82) and the merged
    // photo is built with the phone's own ratio, so one fixed ratio missed it on the iPhone 18 (best match
    // 0.85 against the 0.9 needed). Every pair is tried at the given ratio and at a few around it.
    let zooms = ([zoom] + [1.75, 1.82, 1.9, 1.93, 2.0, 2.07]).filter { $0 > 1 }
    func containment(inner: String, outer: String) -> Double {
        zooms.map { containment(inner: inner, outer: outer, zoom: $0) }.max() ?? -1
    }
    /// How well `inner`, shrunk by `zoom`, is found in the middle of `outer` (-1…1).
    func containment(inner: String, outer: String, zoom: Double) -> Double {
        let probe = loadGray(outer)
        let width = max(64, probe.width * 384 / max(probe.width, probe.height))
        let height = max(64, probe.height * 384 / max(probe.width, probe.height))
        let big = loadGray(outer, size: (width, height))
        let smallWidth = Int((Double(width) / zoom).rounded()), smallHeight = Int((Double(height) / zoom).rounded())
        let small = loadGray(inner, size: (smallWidth, smallHeight))
        let size = min(smallWidth, smallHeight) * 3 / 4
        let rx = (smallWidth - size) / 2, ry = (smallHeight - size) / 2
        let originX = (width - smallWidth) / 2, originY = (height - smallHeight) / 2
        let search = max(4, min(originX + rx, originY + ry, 24) - 1)
        return matchPatch(reference: small, rx: rx, ry: ry, target: big, tx: originX + rx, ty: originY + ry,
                          size: size, search: search, step: 1)?.score ?? -1
    }
    var scores: [[Double]] = paths.map { _ in paths.map { _ in -1 } }
    for inner in paths.indices {
        for outer in paths.indices where inner != outer {
            scores[inner][outer] = containment(inner: paths[inner], outer: paths[outer])
        }
    }
    for inner in paths.indices {
        FileHandle.standardError.write((paths.indices.map { String(format: "%5.2f", scores[inner][$0]) }.joined(separator: " ") + "\n").data(using: .utf8)!)
    }
    // The merged photo holds the wide's own pixels in its middle: that pair matches almost perfectly and
    // no other pair does (11/12: 0.99 against 0.87 at best). A telephoto shot also sits inside the wide at
    // about this zoom, so "contained by others" alone picked the telephoto as the wide.
    var best = (inner: 0, outer: 1, score: -1.0)
    for inner in paths.indices {
        for outer in paths.indices where inner != outer && scores[inner][outer] > best.score {
            best = (inner, outer, scores[inner][outer])
        }
    }
    guard best.score >= 0.9 else { fail("cannot find the merged photo of this take (best match \(best.score))") }
    let threshold = options["min-score"].flatMap(Double.init) ?? 0.5
    let others = paths.indices.filter { $0 != best.inner && $0 != best.outer }
        .sorted { scores[best.inner][$0] > scores[best.inner][$1] }
    guard let ultra = others.first, scores[best.inner][ultra] >= threshold else {
        fail("cannot tell which picture is the ultra-wide (scene too close or too plain)")
    }
    print("wide=\(paths[best.inner])")
    print("merged=\(paths[best.outer])")
    print("ultra=\(paths[ultra])")
    exit(0)
}

guard let widePath = options["wide"], let zoom = options["zoom"].flatMap(Double.init), zoom > 1 else {
    fail("usage: tune_lens_pair --wide wide.jpg --ultra ultra.jpg --zoom 2.0651 [--grid 11] [--order 1] [--json out.json]")
}

let wideFull = loadGray(widePath)

// MARK: - Self-check picture

if let synthPath = options["synth"] {
    let k1 = options["k1"].flatMap(Double.init) ?? -0.08
    let k2 = options["k2"].flatMap(Double.init) ?? 0
    let scale = options["scale"].flatMap(Double.init) ?? 1
    let shift = (options["shift"] ?? "0,0").split(separator: ",").compactMap { Double($0) }
    guard shift.count == 2 else { fail("--shift x,y") }
    let width = wideFull.width, height = wideFull.height
    let longSide = Double(max(width, height))
    var out = Gray(width: width, height: height, pixels: [Float](repeating: 0.5, count: width * height))
    for y in 0..<height {
        for x in 0..<width {
            // Captured point q; find the straight point d with d * f(|d|^2) = q.
            let qx = (Double(x) - Double(width - 1) / 2) / longSide, qy = (Double(y) - Double(height - 1) / 2) / longSide
            var dx = qx, dy = qy
            for _ in 0..<12 {
                let s = dx * dx + dy * dy
                let factor = 1 + k1 * s + k2 * s * s
                dx = qx / factor
                dy = qy / factor
            }
            // d = scale * w + shift, and w is the wide picture shrunk by the zoom ratio.
            let wx = (dx - shift[0]) / scale, wy = (dy - shift[1]) / scale
            let sx = wx * longSide * zoom + Double(width - 1) / 2, sy = wy * longSide * zoom + Double(height - 1) / 2
            // A soft texture outside the wide picture, so the edge is not a hard line.
            out.pixels[y * width + x] = wideFull.sample(sx, sy, outside: 0.5)
        }
    }
    writePNG(out, synthPath)
    print("synth \(synthPath) k1=\(k1) k2=\(k2) scale=\(scale) shift=\(shift[0]),\(shift[1])")
    exit(0)
}

// MARK: - Measure

guard let ultraPath = options["ultra"] else { fail("--ultra is required") }
let ultra = loadGray(ultraPath)
let longSide = Double(max(ultra.width, ultra.height))
// The wide picture at the ultra-wide's scale: `zoom` times smaller, centred.
let smallWidth = Int((Double(ultra.width) / zoom).rounded()), smallHeight = Int((Double(ultra.height) / zoom).rounded())
let wide = loadGray(widePath, size: (smallWidth, smallHeight))
let originX = (ultra.width - smallWidth) / 2, originY = (ultra.height - smallHeight) / 2

// Coarse: the middle half of the wide picture, at a quarter of the size, over a wide range.
let coarseFactor = 4
let coarseWide = shrink(wide, by: coarseFactor), coarseUltra = shrink(ultra, by: coarseFactor)
let coarseSize = min(coarseWide.width, coarseWide.height) / 2
let coarseSearch = max(8, min(Int(longSide / 24) / coarseFactor,
                               min(originX, originY) / coarseFactor + min(coarseWide.width, coarseWide.height) / 4 - 2))
let coarseRX = (coarseWide.width - coarseSize) / 2, coarseRY = (coarseWide.height - coarseSize) / 2
guard let coarse = matchPatch(
    reference: coarseWide, rx: coarseRX, ry: coarseRY, target: coarseUltra,
    tx: originX / coarseFactor + coarseRX, ty: originY / coarseFactor + coarseRY,
    size: coarseSize, search: coarseSearch, step: 1
) else { fail("the pictures are too small to match") }
let coarseDX = Int((coarse.dx * Double(coarseFactor)).rounded()), coarseDY = Int((coarse.dy * Double(coarseFactor)).rounded())

let grid = max(5, options["grid"].flatMap(Int.init) ?? 11)
let order = options["order"].flatMap(Int.init) ?? 1
let patch = max(32, Int(longSide / 28))
let search = options["search"].flatMap(Int.init) ?? max(8, Int(longSide / 160))
let minimumScore = options["min-score"].flatMap(Double.init) ?? 0.6
var matches: [LensPairMatch] = []
var rows: [[String: Double]] = []
var weak = 0
for row in 0..<grid {
    for column in 0..<grid {
        let rx = Int(Double(smallWidth - patch) * Double(column) / Double(grid - 1))
        let ry = Int(Double(smallHeight - patch) * Double(row) / Double(grid - 1))
        guard let found = matchPatch(
            reference: wide, rx: rx, ry: ry, target: ultra,
            tx: originX + rx + coarseDX, ty: originY + ry + coarseDY, size: patch, search: search, step: 2
        ), !found.atBorder, found.score >= minimumScore, found.contrast >= 0.01 else { weak += 1; continue }
        let centreX = Double(rx) + Double(patch - 1) / 2, centreY = Double(ry) + Double(patch - 1) / 2
        // The shrunk wide picture is a whole number of pixels, so its real ratio is not exactly `zoom`.
        let idealX = (centreX - Double(smallWidth - 1) / 2) * (Double(ultra.width) / zoom / Double(smallWidth)) / longSide
        let idealY = (centreY - Double(smallHeight - 1) / 2) * (Double(ultra.height) / zoom / Double(smallHeight)) / longSide
        let capturedX = (Double(originX + coarseDX) + centreX + found.dx - Double(ultra.width - 1) / 2) / longSide
        let capturedY = (Double(originY + coarseDY) + centreY + found.dy - Double(ultra.height - 1) / 2) / longSide
        matches.append(LensPairMatch(idealX: idealX, idealY: idealY, capturedX: capturedX, capturedY: capturedY))
        rows.append(["ideal_x": idealX, "ideal_y": idealY, "captured_x": capturedX, "captured_y": capturedY, "score": found.score])
    }
}

var report: [String: Any] = [
    "wide": widePath, "ultra": ultraPath, "zoom": zoom,
    "ultra_size": [ultra.width, ultra.height], "patch": patch, "search": search,
    "coarse_shift_px": [coarseDX, coarseDY], "coarse_score": coarse.score,
    "patches": grid * grid, "matched": matches.count, "weak": weak,
]
do {
    // --parallax automatic finds the direction itself (recommended indoors).
    // --parallax horizontal|vertical: the lenses sit apart along that direction of the picture, and the
    // scene has things at different distances (a room). Matches are then judged across it only.
    let axis = LensPairParallaxAxis(rawValue: options["parallax"] ?? "none") ?? .none
    let fit = try LensPairDistortionFitter.fit(matches: matches, order: order, parallaxAxis: axis)
    report["fit"] = [
        "coefficients": fit.coefficients, "scale": fit.scale, "shift": [fit.shiftX, fit.shiftY],
        "rms_px": fit.rmsResidual * longSide, "max_px": fit.maximumResidual * longSide,
        "rms_px_without_distortion": fit.rmsResidualWithoutDistortion * longSide,
        "used": fit.usedMatches, "rejected": fit.rejectedMatches, "maximum_s": fit.maximumS,
        "parallax_angle_degrees": fit.parallaxAngleDegrees ?? NSNull(),
    ] as [String: Any]
    print(String(format: "matched %d/%d (weak %d, rejected %d)  coarse %d,%d px score %.2f",
                 matches.count, grid * grid, weak, fit.rejectedMatches, coarseDX, coarseDY, coarse.score))
    print("coefficients \(fit.coefficients.map { String(format: "%.5f", $0) }.joined(separator: ", "))"
        + String(format: "  scale %.5f  shift %.5f, %.5f", fit.scale, fit.shiftX, fit.shiftY))
    if let angle = fit.parallaxAngleDegrees { print(String(format: "parallax axis %.0f degrees (ignored)", angle)) }
    print(String(format: "error %.2f px rms, %.2f px max (%.2f px rms with scale and shift only), measured up to s=%.3f",
                 fit.rmsResidual * longSide, fit.maximumResidual * longSide,
                 fit.rmsResidualWithoutDistortion * longSide, fit.maximumS))
} catch {
    report["error"] = "\(error)"
    print("matched \(matches.count)/\(grid * grid) (weak \(weak))  coarse \(coarseDX),\(coarseDY) px score \(String(format: "%.2f", coarse.score))")
    print("no fit: \(error)")
}
report["matches"] = rows
if let jsonPath = options["json"],
   let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
    try? data.write(to: URL(fileURLWithPath: jsonPath))
}
