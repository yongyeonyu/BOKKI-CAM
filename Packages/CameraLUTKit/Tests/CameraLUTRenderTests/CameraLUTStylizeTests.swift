import CameraLUTCore
import CoreImage
import XCTest
@testable import CameraLUTRender

/// STYLIZE1102: the comic and sketch finishes.
final class CameraLUTStylizeTests: XCTestCase {
    private let context = CIContext()
    private let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!

    /// A left-to-right ramp in red and a step down the middle of its height.
    private func scene(_ size: Int) -> CIImage {
        var pixels = [Float]()
        for y in 0..<size {
            for x in 0..<size {
                let t = Float(x) / Float(size - 1)
                pixels += y < size / 2 ? [0.05 + 0.6 * t, 0.15, 0.1, 1] : [0.05, 0.1, 0.1 + 0.6 * t, 1]
            }
        }
        return CIImage(bitmapData: pixels.withUnsafeBytes { Data($0) }, bytesPerRow: size * 16,
                       size: CGSize(width: size, height: size), format: .RGBAf, colorSpace: linear)
    }

    private func values(_ image: CIImage, _ size: Int) -> [SIMD3<Float>] {
        var out = [Float](repeating: 0, count: size * size * 4)
        out.withUnsafeMutableBytes {
            context.render(image, toBitmap: $0.baseAddress!, rowBytes: size * 16,
                           bounds: CGRect(x: 0, y: 0, width: size, height: size), format: .RGBAf, colorSpace: linear)
        }
        return (0..<size * size).map { SIMD3(out[$0 * 4], out[$0 * 4 + 1], out[$0 * 4 + 2]) }
    }

    /// How far colour moves over eight pixels along a row away from the scene's edge, sorted: clumped colour
    /// barely moves on most of the row and jumps in a few places, where a ramp moves the same everywhere.
    private func moves(_ pixels: [SIMD3<Float>], _ size: Int) -> [Float] {
        let row = size / 4 * size
        var moves = [Float]()
        for x in 8..<size {
            let step: SIMD3<Float> = pixels[row + x] - pixels[row + x - 8]
            moves.append(max(abs(step.x), abs(step.y), abs(step.z)))
        }
        return moves.sorted()
    }

    func testColoursClumpIntoFewAndInkFollowsTheEdge() {
        let size = 256, image = scene(size), canvas = image.extent
        let ramp = moves(values(image, size), size)
        var washes = CameraLUTStylize.sketch
        washes.hatch = 0   // hatching moves colour on purpose
        for (style, flatness) in [(CameraLUTStylize.comic, Float(0.7)), (washes, Float(1))] {   // washes have soft steps
            let out = values(style.apply(to: image, canvas: canvas, amount: 1), size)
            let clumped = moves(out, size)
            XCTAssertLessThan(clumped[clumped.count / 2], ramp[ramp.count / 2] * flatness)
            XCTAssertGreaterThan(clumped.last!, ramp.last! * 1.5)
        }
        let comic = values(CameraLUTStylize.comic.apply(to: image, canvas: canvas, amount: 1), size)
        func luma(_ p: SIMD3<Float>) -> Float { 0.2126 * p.x + 0.7152 * p.y + 0.0722 * p.z }
        let onEdge = (0..<size).map { luma(comic[size / 2 * size + $0]) }.reduce(0, +)
        let away = (0..<size).map { luma(comic[size / 4 * size + $0]) }.reduce(0, +)
        XCTAssertLessThan(onEdge, away)
    }

    func testIntensityMixesWithThePicture() {
        let size = 64, image = scene(size), canvas = image.extent
        let source = values(image, size)
        let full = values(CameraLUTStylize.comic.apply(to: image, canvas: canvas, amount: 1), size)
        let half = values(CameraLUTStylize.comic.apply(to: image, canvas: canvas, amount: 0.5), size)
        for i in stride(from: 0, to: size * size, by: 37) {
            XCTAssertEqual(half[i].x, (source[i].x + full[i].x) / 2, accuracy: 0.03)
        }
        XCTAssertEqual(values(CameraLUTStylize.comic.apply(to: image, canvas: canvas, amount: 0), size)[100].x, source[100].x, accuracy: 0.001)
    }

    func testPictureLooksTheSameAtAnyResolution() {
        // A 1080p preview, a 4K frame and a thumbnail draw the same picture; only its sharpness differs.
        let big = scene(1600), small = scene(400)
        let a = CameraLUTStylize.comic.apply(to: big, canvas: big.extent, amount: 1)
            .transformed(by: CGAffineTransform(scaleX: 0.25, y: 0.25))
        let b = values(CameraLUTStylize.comic.apply(to: small, canvas: small.extent, amount: 1), 400)
        let c = values(a, 400)
        var total: Float = 0
        for (x, y) in zip(b, c) {
            total += abs(x.x - y.x) + abs(x.y - y.y) + abs(x.z - y.z)
        }
        let difference = total / Float(b.count)
        XCTAssertLessThan(difference, 0.05)
    }

    func testWatercolorHoldsStillAndLeavesPaperInTheLights() {
        let size = 128, image = scene(size), canvas = image.extent
        let first = values(CameraLUTStylize.watercolor.apply(to: image, canvas: canvas, amount: 1), size)
        let second = values(CameraLUTStylize.watercolor.apply(to: image, canvas: canvas, amount: 1), size)
        XCTAssertEqual(first, second)   // the paper does not change from one frame to the next
        let bright = CIImage(color: CIColor(red: 0.8, green: 0.78, blue: 0.75)).cropped(to: canvas)
        let lit = values(CameraLUTStylize.watercolor.apply(to: bright, canvas: canvas, amount: 1), size)
        XCTAssertGreaterThan(lit[size * size / 2].y, 0.88)
    }

    func testWatercolorDrawsNoInk() {
        let size = 256, image = scene(size), canvas = image.extent
        func darkest(_ pixels: [SIMD3<Float>]) -> Float { pixels.map { 0.2126 * $0.x + 0.7152 * $0.y + 0.0722 * $0.z }.min()! }
        XCTAssertGreaterThan(darkest(values(CameraLUTStylize.watercolor.apply(to: image, canvas: canvas, amount: 1), size)),
                             darkest(values(CameraLUTStylize.comic.apply(to: image, canvas: canvas, amount: 1), size)) + 0.02)
    }

    func testEveryStyleDrawsAndHoldsItsPatternStill() {
        let size = 128, image = scene(size), canvas = image.extent
        for style in [CameraLUTStylize.comic, .animation, .sketch, .watercolor, .oil, .game, .colourSteps, .pop] {
            let first = values(style.apply(to: image, canvas: canvas, amount: 1), size)
            XCTAssertEqual(first, values(style.apply(to: image, canvas: canvas, amount: 1), size))
            XCTAssertNotEqual(first, values(image, size))
        }
    }

    func testFilmGrainMovesBetweenFramesAndStaysSmall() {
        let size = 128, image = CIImage(color: CIColor(red: 0.3, green: 0.3, blue: 0.3)).cropped(to: CGRect(x: 0, y: 0, width: size, height: size))
        let a = values(CameraLUTStylize.film.apply(to: image, canvas: image.extent, amount: 1), size)
        let b = values(CameraLUTStylize.film.apply(to: image, canvas: image.extent, amount: 1), size)
        XCTAssertNotEqual(a, b)
        let mean = a.map(\.x).reduce(0, +) / Float(a.count)
        XCTAssertLessThan(a.map { abs($0.x - mean) }.max()! / mean, 0.35)
    }

    func testOldCameraNoiseStaysInTheDark() {
        let size = 64, canvas = CGRect(x: 0, y: 0, width: size, height: size)
        let dark = CIImage(color: CIColor(red: 0.03, green: 0.03, blue: 0.03)).cropped(to: canvas)
        let lit = CIImage(color: CIColor(red: 0.7, green: 0.7, blue: 0.7)).cropped(to: canvas)
        func spread(_ pixels: [SIMD3<Float>]) -> Float { pixels.map { abs($0.x - $0.y) }.max()! }
        XCTAssertGreaterThan(spread(values(CameraLUTStylize.digicam.apply(to: dark, canvas: canvas, amount: 1), size)), 0.005)
        XCTAssertLessThan(spread(values(CameraLUTStylize.digicam.apply(to: lit, canvas: canvas, amount: 1), size)), 0.001)
    }

    func testAnimationKeepsSkinAndSkySmooth() {
        // A skin tone and a sky colour, each as a lightness ramp: no steps in either, where other colours step.
        func ramp(_ top: SIMD3<Float>) -> CIImage {
            var pixels = [Float]()
            for _ in 0..<64 { for x in 0..<256 { let t = 0.45 + 0.55 * Float(x) / 255; pixels += [top.x * t, top.y * t, top.z * t, 1] } }
            return CIImage(bitmapData: pixels.withUnsafeBytes { Data($0) }, bytesPerRow: 256 * 16,
                           size: CGSize(width: 256, height: 64), format: .RGBAf, colorSpace: linear)
        }
        // The share of the ramp where the output keeps following the source, where a stepped colour sits still.
        func following(_ top: SIMD3<Float>, _ style: CameraLUTStylize = .animation) -> Double {
            let image = ramp(top)
            var out = [Float](repeating: 0, count: 256 * 64 * 4)
            let drawn = style.apply(to: image, canvas: image.extent, amount: 1)
            out.withUnsafeMutableBytes {
                context.render(drawn, toBitmap: $0.baseAddress!, rowBytes: 256 * 16, bounds: image.extent, format: .RGBAf, colorSpace: linear)
            }
            let row = 32 * 256 * 4
            let moving = (40..<216).filter { abs(out[row + ($0 + 4) * 4 + 1] - out[row + $0 * 4 + 1]) > 0.0015 }
            return Double(moving.count) / 176
        }
        let green = following([0.2, 0.8, 0.15])
        XCTAssertGreaterThan(following([0.75, 0.5, 0.38]), green + 0.1)   // skin
        XCTAssertGreaterThan(following([0.35, 0.55, 0.95]), green + 0.1)  // sky
        XCTAssertGreaterThan(following([0.75, 0.5, 0.38], .colourSteps), following([0.2, 0.8, 0.15], .colourSteps))   // no blotches on skin
    }

    func testColourStepsLoudenPrimariesAndLeaveOthersCalm() {
        let canvas = CGRect(x: 0, y: 0, width: 32, height: 32)
        func flat(_ c: SIMD3<Float>) -> CIImage {
            var pixels = [Float]()
            for _ in 0..<(32 * 32) { pixels += [c.x, c.y, c.z, 1] }
            return CIImage(bitmapData: pixels.withUnsafeBytes { Data($0) }, bytesPerRow: 32 * 16, size: canvas.size, format: .RGBAf, colorSpace: linear)
        }
        func spread(_ p: SIMD3<Float>) -> Float { max(p.x, p.y, p.z) - min(p.x, p.y, p.z) }
        let red: SIMD3<Float> = [0.5, 0.08, 0.07], violet: SIMD3<Float> = [0.3, 0.12, 0.42]
        XCTAssertGreaterThan(spread(values(CameraLUTStylize.colourSteps.apply(to: flat(red), canvas: canvas, amount: 1), 32)[500]), spread(red) * 1.3)
        XCTAssertLessThan(spread(values(CameraLUTStylize.colourSteps.apply(to: flat(violet), canvas: canvas, amount: 1), 32)[500]), spread(violet) * 1.25)
    }

    func testOffsetCanvasStaysInPlace() {
        let size = 64
        let image = scene(size).transformed(by: CGAffineTransform(translationX: 30, y: -20))
        let out = CameraLUTStylize.comic.apply(to: image, canvas: image.extent, amount: 1)
        XCTAssertEqual(out.extent, image.extent)
        let placed = values(out.transformed(by: CGAffineTransform(translationX: -30, y: 20)), size)
        let plain = values(CameraLUTStylize.comic.apply(to: scene(size), canvas: scene(size).extent, amount: 1), size)
        XCTAssertEqual(placed[size * 10 + 20].x, plain[size * 10 + 20].x, accuracy: 0.02)
    }

    func testStylizedLooksStayOffTheLiveLatticeAndKeepTheirFinish() throws {
        for id in ["shotguide-brussels_comic", "shotguide-florence_sketch", "shotguide-mumbai_watercolor", "shotguide-rio_animation",
                   "shotguide-mexico_city_oil", "shotguide-montreal_game", "shotguide-porto_film", "shotguide-manila_digicam", "shotguide-cape_town_steps", "shotguide-new_york_pop"] {
            let finish = try XCTUnwrap(CameraLUTFinish.finish(forIdentifier: id))
            XCTAssertNotNil(finish.stylize)
            XCTAssertFalse(finish.isEmpty)
        }
    }
}
