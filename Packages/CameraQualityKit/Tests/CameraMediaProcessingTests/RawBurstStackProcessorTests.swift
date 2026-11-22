import CameraLUTRender
import CoreImage
import XCTest
@testable import CameraMediaProcessing

/// RAWSTACK1122: the processor's entry for several Bayer frames of one camera.
final class RawBurstStackProcessorTests: XCTestCase {
    private let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!

    /// A flat grey mosaic at `level` of white with a little noise that differs per `seed`.
    private func mosaic(width: Int = 96, height: Int = 64, level: Double, seed: Int) throws -> BayerRawImage {
        let metadata = BayerRawMetadata(width: width, height: height, cfaPattern: .rggb, blackLevel: [64, 64, 64, 64], whiteLevel: 1023)
        var state = UInt32(truncatingIfNeeded: seed &* 2_654_435_761 &+ 12345)
        let samples = (0..<(width * height)).map { _ -> UInt16 in
            state = state &* 1_664_525 &+ 1_013_904_223
            let noise = (Double(state >> 16) / 65536 - 0.5) * 24
            return UInt16(min(max(64 + level * 959 + noise, 0), 1023))
        }
        return try XCTUnwrap(BayerRawImage(metadata: metadata, samples: samples))
    }

    private func green(_ image: CIImage) -> [Float] {
        let width = Int(image.extent.width), height = Int(image.extent.height)
        var pixels = [Float](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes {
            CameraRawBurstStacker.context.render(
                image, toBitmap: $0.baseAddress!, rowBytes: width * 16, bounds: image.extent, format: .RGBAf, colorSpace: space)
        }
        return stride(from: 1, to: pixels.count, by: 4).map { pixels[$0] }
    }

    private func spread(_ values: [Float]) -> Float {
        let mean = values.reduce(0, +) / Float(values.count)
        return (values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(values.count)).squareRoot()
    }

    func testThreeFramesMergeIntoOneQuieterFrame() throws {
        try XCTSkipIf(CameraBayerDebayer.shared == nil, "no Metal device")
        let frames = try (0..<3).map { try mosaic(level: 0.3, seed: $0) }
        let linear = BayerDevelopSettings(exposureEV: 0, highlightRolloff: 0)
        let processor = MultiPhotoCompositionProcessor.shared
        let one = try processor.stackBayerBurst(rawFrames: [frames[0]], settings: linear)
        let three = try processor.stackBayerBurst(rawFrames: frames, settings: linear)
        XCTAssertEqual(one.mergedFrameCount, 1)
        XCTAssertEqual(three.readableFrameCount, 3)
        XCTAssertEqual(three.mergedFrameCount, 3)
        XCTAssertEqual(three.cfaPattern, .rggb)
        XCTAssertEqual(three.image.extent, one.image.extent)
        let single = green(one.image), merged = green(three.image)
        XCTAssertTrue(merged.allSatisfy(\.isFinite))
        XCTAssertEqual(merged.reduce(0, +) / Float(merged.count), single.reduce(0, +) / Float(single.count), accuracy: 0.01)
        XCTAssertLessThan(spread(merged), spread(single) * 0.8)
    }

    func testAFrameOfAnotherSizeIsLeftOutAndABracketKeepsTheHighlight() throws {
        try XCTSkipIf(CameraBayerDebayer.shared == nil, "no Metal device")
        let processor = MultiPhotoCompositionProcessor.shared
        let linear = BayerDevelopSettings(exposureEV: 0, highlightRolloff: 0)
        let odd = try processor.stackBayerBurst(
            rawFrames: [try mosaic(level: 0.3, seed: 1), try mosaic(width: 64, height: 64, level: 0.3, seed: 2)], settings: linear)
        XCTAssertEqual(odd.readableFrameCount, 1)
        XCTAssertEqual(odd.mergedFrameCount, 1)
        // The scene is 2.4 x white: clipped in the metered frame, held two stops under.
        let bracket = try processor.stackBayerBurst(
            rawFrames: [try mosaic(level: 1, seed: 3), try mosaic(level: 0.6, seed: 4)], exposureStops: [0, -2], settings: linear)
        let recovered = green(bracket.image)
        XCTAssertEqual(recovered[recovered.count / 2], 2.4, accuracy: 0.2)
        // The shoulder then brings it back under white, with the values still apart.
        let rolled = MultiPhotoCompositionProcessor.finishedStack(bracket.image, settings: BayerDevelopSettings(highlightRolloff: 0.5))
        XCTAssertLessThanOrEqual(green(rolled).max() ?? 2, 1.001)
    }

    func testNoFramesOrAnUnreadableReferenceThrows() {
        let processor = MultiPhotoCompositionProcessor.shared
        XCTAssertThrowsError(try processor.stackBayerBurst(dngFrames: []))
        XCTAssertThrowsError(try processor.stackBayerBurst(dngFrames: [Data([1, 2, 3])]))
        XCTAssertThrowsError(try processor.stackBayerBurst(rawFrames: []))
    }

    func testTheFrameBudgetFollowsWhatMemoryAllows() {
        let megabyte: UInt64 = 1_048_576
        // 12 MP: 97 MB a frame in 16-bit float.
        func budget(_ available: UInt64?) -> Int {
            MultiPhotoCompositionProcessor.stackFrameBudget(width: 4032, height: 3024, wanted: 3, availableBytes: available)
        }
        XCTAssertEqual(budget(nil), 3)
        XCTAssertEqual(budget(2_000 * megabyte), 3)
        XCTAssertEqual(budget(900 * megabyte), 2)
        XCTAssertEqual(budget(400 * megabyte), 1)
        XCTAssertEqual(budget(0), 1)
        XCTAssertEqual(MultiPhotoCompositionProcessor.stackFrameBudget(width: 4032, height: 3024, wanted: 9, availableBytes: nil), 4)
        XCTAssertEqual(MultiPhotoCompositionProcessor.stackFrameBudget(width: 0, height: 0, wanted: 0, availableBytes: megabyte), 1)
    }
}
