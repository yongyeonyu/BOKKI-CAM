@testable import CameraLUTRender
import CoreImage
import XCTest

/// RAWSTACK1122: the multi-frame merge, on synthetic frames whose true scene is known.
final class CameraRawBurstStackTests: XCTestCase {
    private let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!

    /// A value in 0..<1 that depends only on its three inputs.
    private func hash(_ a: Int, _ b: Int, _ c: Int) -> Float {
        var h = UInt32(truncatingIfNeeded: a &* 374_761_393 &+ b &* 668_265_263 &+ c &* 2_147_483_647)
        h = (h ^ (h >> 13)) &* 1_274_126_177
        h ^= h >> 16
        return Float(h & 0xFFFF) / 65536
    }

    /// Blocks of two sizes: no repeating pattern, so only one shift fits.
    private func scene(_ x: Int, _ y: Int) -> Float {
        0.12 + 0.28 * hash(x >> 4, y >> 4, 1) + 0.22 * hash(x >> 6, y >> 6, 2)
    }

    private func image(_ width: Int, _ height: Int, _ value: (Int, Int) -> Float) -> CIImage {
        var pixels = [Float](repeating: 1, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let v = value(x, y), i = (y * width + x) * 4
                pixels[i] = v
                pixels[i + 1] = v
                pixels[i + 2] = v
            }
        }
        let data = pixels.withUnsafeBufferPointer { Data(buffer: $0) }
        return CIImage(
            bitmapData: data, bytesPerRow: width * 16, size: CGSize(width: width, height: height), format: .RGBAf,
            colorSpace: space)
    }

    /// Red channel, top row first.
    private func values(_ image: CIImage) -> [Float] {
        let width = Int(image.extent.width), height = Int(image.extent.height)
        var pixels = [Float](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes {
            CameraRawBurstStacker.context.render(
                image, toBitmap: $0.baseAddress!, rowBytes: width * 16, bounds: image.extent, format: .RGBAf,
                colorSpace: space)
        }
        return stride(from: 0, to: pixels.count, by: 4).map { pixels[$0] }
    }

    private func rms(_ a: [Float], _ truth: (Int, Int) -> Float, width: Int, rows: Range<Int>, columns: Range<Int>) -> Float {
        var sum: Float = 0
        for y in rows { for x in columns { let d = a[y * width + x] - truth(x, y); sum += d * d } }
        return (sum / Float(rows.count * columns.count)).squareRoot()
    }

    func testModesNameTheirFramesAndTheReferenceComesFirst() {
        XCTAssertEqual(RawBurstStackMode.off.exposureBiases, [0])
        XCTAssertEqual(RawBurstStackMode.uniform3.exposureBiases, [0, 0, 0])
        XCTAssertEqual(RawBurstStackMode.hdrBracket3.exposureBiases, [0, -2, 1])
        XCTAssertEqual(RawBurstStackMode.hdrBracket3.exposureBiases[RawBurstStackMode.referenceIndex], 0)
        XCTAssertEqual(RawBurstStackMode.allCases.map(\.rawValue), ["off", "uniform3", "hdrBracket3"])
        XCTAssertLessThanOrEqual(RawBurstStackMode.allCases.map(\.frameCount).max() ?? 0, RawBurstStackMode.maximumFrameCount)
    }

    func testThreeStillFramesCarryLessNoiseThanOne() throws {
        let w = 256, h = 192
        let frames = (0..<3).map { n in
            RawBurstFrame(image: image(w, h) { x, y in self.scene(x, y) + (self.hash(x, y, 10 + n) - 0.5) * 0.06 })
        }
        let result = try XCTUnwrap(CameraRawBurstStacker.stack(frames))
        XCTAssertEqual(result.mergedFrameCount, 3)
        XCTAssertEqual(result.offsets, [.zero, .zero, .zero])
        let single = rms(values(frames[0].image), scene, width: w, rows: 8..<(h - 8), columns: 8..<(w - 8))
        let stacked = rms(values(result.image), scene, width: w, rows: 8..<(h - 8), columns: 8..<(w - 8))
        XCTAssertLessThan(stacked, single * 0.7, "single \(single) stacked \(stacked)")
    }

    func testSomethingThatMovedShowsOnlyWhereTheReferenceHasIt() throws {
        let w = 256, h = 192
        func frame(objectAt ox: Int, _ oy: Int) -> CIImage {
            image(w, h) { x, y in (ox..<(ox + 40)).contains(x) && (oy..<(oy + 40)).contains(y) ? 0.9 : self.scene(x, y) }
        }
        let reference = frame(objectAt: 40, 60)
        let frames = [reference, frame(objectAt: 150, 70), frame(objectAt: 160, 80)].map { RawBurstFrame(image: $0) }
        let result = try XCTUnwrap(CameraRawBurstStacker.stack(frames))
        let merged = values(result.image), expected = values(reference)
        // The whole frame, the two places the object was later included, is the reference's picture.
        var worst: Float = 0
        for i in merged.indices { worst = max(worst, abs(merged[i] - expected[i])) }
        XCTAssertLessThan(worst, 0.04, "a ghost of \(worst) is left")
    }

    func testNotANumberAndInfiniteSamplesNeverReachTheResult() throws {
        let w = 128, h = 96
        let bad: [Float] = [.nan, .infinity, -.infinity, .greatestFiniteMagnitude]
        let frames = (0..<3).map { n in
            RawBurstFrame(image: image(w, h) { x, y in
                (x + y * 3 + n) % 97 == 0 ? bad[(x + n) % bad.count] : self.scene(x, y)
            }, exposureBias: n == 1 ? .nan : 0)
        }
        let result = try XCTUnwrap(CameraRawBurstStacker.stack(frames))
        let merged = values(result.image)
        XCTAssertTrue(merged.allSatisfy(\.isFinite))
        XCTAssertTrue(merged.allSatisfy { $0 >= -4 && $0 <= 64 })
    }

    func testAClippedReferenceTakesItsHighlightFromTheDarkerFrame() throws {
        let w = 256, h = 192
        func truth(_ x: Int, _ y: Int) -> Float { (96..<160).contains(x) && (64..<128).contains(y) ? 2.4 : scene(x, y) }
        let frames = RawBurstStackMode.hdrBracket3.exposureBiases.map { bias in
            RawBurstFrame(image: image(w, h) { x, y in min(truth(x, y) * pow(2, bias), 1) }, exposureBias: bias)
        }
        let result = try XCTUnwrap(CameraRawBurstStacker.stack(frames))
        let merged = values(result.image)
        let highlight = rms(merged, truth, width: w, rows: 76..<116, columns: 108..<148)
        XCTAssertLessThan(highlight, 0.06, "the highlight came back as \(merged[96 * w + 128])")
        XCTAssertGreaterThan(merged[96 * w + 128], 2.2)
        let rest = rms(merged, truth, width: w, rows: 8..<48, columns: 8..<80)
        XCTAssertLessThan(rest, 0.01)
        // Uniform frames all clipped there: nothing to recover, the reference stays.
        let uniform = (0..<3).map { _ in RawBurstFrame(image: frames[0].image) }
        let flat = values(try XCTUnwrap(CameraRawBurstStacker.stack(uniform)).image)
        XCTAssertEqual(flat[96 * w + 128], 1, accuracy: 0.01)
    }

    func testAShiftedFrameIsMovedBackOntoTheReference() throws {
        for (w, h, sx, sy) in [(320, 240, 6, -4), (1600, 1200, 37, -21)] {
            let reference = image(w, h) { x, y in self.scene(x, y) }
            // The camera moved: what was at (x, y) is now at (x + sx, y + sy).
            let moved = image(w, h) { x, y in self.scene(x - sx, y - sy) }
            let result = try XCTUnwrap(CameraRawBurstStacker.stack([RawBurstFrame(image: reference), RawBurstFrame(image: moved)]))
            XCTAssertEqual(result.offsets[1], CGVector(dx: -sx, dy: sy), "\(w)x\(h)")
            XCTAssertEqual(result.mergedFrameCount, 2)
            let error = rms(values(result.image), scene, width: w, rows: 60..<(h - 60), columns: 60..<(w - 60))
            XCTAssertLessThan(error, 0.005, "\(w)x\(h)")
            let unaligned = try XCTUnwrap(CameraRawBurstStacker.stack(
                [RawBurstFrame(image: reference), RawBurstFrame(image: moved)], options: .init(aligns: false)))
            XCTAssertEqual(unaligned.offsets[1], .zero)
        }
    }

    func testOneFrameOrAFrameOfAnotherSizeLeavesTheReferenceAlone() throws {
        let reference = image(64, 48) { x, y in self.scene(x, y) }
        let alone = try XCTUnwrap(CameraRawBurstStacker.stack([RawBurstFrame(image: reference)]))
        XCTAssertEqual(alone.mergedFrameCount, 1)
        let other = image(48, 48) { _, _ in 0.9 }
        let mixed = try XCTUnwrap(CameraRawBurstStacker.stack([RawBurstFrame(image: reference), RawBurstFrame(image: other)]))
        XCTAssertEqual(mixed.mergedFrameCount, 1)
        let a = values(mixed.image), b = values(reference)
        for i in a.indices { XCTAssertEqual(a[i], b[i], accuracy: 0.002) }
        XCTAssertNil(CameraRawBurstStacker.stack([]))
        XCTAssertNil(CameraRawBurstStacker.stack([RawBurstFrame(image: reference)], referenceIndex: 3))
    }

    func testOptionsRefuseValuesThatWouldBreakTheMerge() {
        let options = RawBurstStackOptions(clipLevel: .nan, ghostStart: 0.5, ghostEnd: 0.1, noiseFloor: -1)
        XCTAssertEqual(options.clipLevel, 0.95)
        XCTAssertGreaterThan(options.ghostEnd, options.ghostStart)
        XCTAssertGreaterThan(options.noiseFloor, 0)
    }
}
