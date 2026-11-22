import CoreImage
import XCTest
@testable import CameraLUTRender

/// LOGFILM1122: the Apple Log curve and the film look around a LUT.
final class CameraLogFilmLookTests: XCTestCase {
    private let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!])

    /// A flat image of raw code values, read without colour management.
    private func codes(_ r: Float, _ g: Float, _ b: Float, size: CGFloat = 8) -> CIImage {
        let pixel: [Float] = [r, g, b, 1]
        let data = Data(bytes: pixel, count: 16)
        return CIImage(bitmapData: data, bytesPerRow: 16, size: CGSize(width: 1, height: 1), format: .RGBAf, colorSpace: nil)
            .clampedToExtent().cropped(to: CGRect(x: 0, y: 0, width: size, height: size))
    }

    private func pixel(_ image: CIImage, in name: CFString, at point: CGPoint = CGPoint(x: 4, y: 4)) -> [Float] {
        var out = [Float](repeating: 0, count: 4)
        context.render(image, toBitmap: &out, rowBytes: 16, bounds: CGRect(origin: point, size: CGSize(width: 1, height: 1)),
                       format: .RGBAf, colorSpace: CGColorSpace(name: name))
        return out
    }

    func testCurveRoundTripsAndIsContinuousAtTheJoin() {
        for linear in [0.0, 0.001, 0.0099, 0.01, 0.0101, 0.18, 1, 4, 12] {
            let back = CameraAppleLog.linear(fromEncoded: CameraAppleLog.encoded(fromLinear: linear))
            XCTAssertEqual(back, linear, accuracy: max(1e-6, linear * 1e-6))
        }
        // The toe and the log segment meet at the same code value.
        XCTAssertEqual(CameraAppleLog.encoded(fromLinear: 0.01), CameraAppleLog.pt, accuracy: 1e-6)
        XCTAssertEqual(CameraAppleLog.encoded(fromLinear: 0.01 - 1e-9), CameraAppleLog.pt, accuracy: 1e-5)
        // 18% grey sits a little under the middle of the range; black is above code 0.
        XCTAssertEqual(CameraAppleLog.encoded(fromLinear: 0.18), 0.488, accuracy: 0.002)
        XCTAssertEqual(CameraAppleLog.encoded(fromLinear: 0), 0.1505, accuracy: 0.001)
        // Monotonic, and broken input is black instead of NaN.
        var last = -1.0
        for step in 0...200 {
            let value = CameraAppleLog.linear(fromEncoded: Double(step) / 200)
            XCTAssertGreaterThanOrEqual(value, last)
            last = value
        }
        XCTAssertEqual(CameraAppleLog.linear(fromEncoded: .nan), 0)
        XCTAssertEqual(CameraAppleLog.linear(fromEncoded: -1), 0)
        XCTAssertEqual(CameraAppleLog.encoded(fromLinear: .infinity), 0)
    }

    func testKernelDecodesCodeValuesToRec2020SceneLight() throws {
        let grey = Float(CameraAppleLog.encoded(fromLinear: 0.18))
        let bright = Float(CameraAppleLog.encoded(fromLinear: 3))
        let toe = Float(CameraAppleLog.encoded(fromLinear: 0.004))
        let linear = try XCTUnwrap(CameraAppleLog.linearImage(fromCodeValues: codes(grey, bright, toe)))
        let out = pixel(linear, in: CGColorSpace.extendedLinearITUR_2020)
        XCTAssertEqual(out[0], 0.18, accuracy: 0.002)
        // Above white survives: nothing clips before the shoulder.
        XCTAssertEqual(out[1], 3, accuracy: 0.02)
        XCTAssertEqual(out[2], 0.004, accuracy: 0.0005)
        // Grey stays grey in another gamut.
        let neutral = try XCTUnwrap(CameraAppleLog.linearImage(fromCodeValues: codes(grey, grey, grey)))
        let srgb = pixel(neutral, in: CGColorSpace.extendedLinearSRGB)
        for channel in 0..<3 { XCTAssertEqual(srgb[channel], 0.18, accuracy: 0.003) }
    }

    func testShoulderKeepsHighlightsBelowWhiteAndInOrder() throws {
        func developed(_ light: Double, rolloff: Float) throws -> Float {
            let code = Float(CameraAppleLog.encoded(fromLinear: light))
            let image = try XCTUnwrap(CameraLogFilmLook.sceneImage(
                fromAppleLogCodeValues: codes(code, code, code), options: CameraFilmLookOptions(rolloff: rolloff)))
            return pixel(image, in: CGColorSpace.extendedLinearSRGB)[1]
        }
        // Without the shoulder the light is kept as it is, above white.
        XCTAssertEqual(try developed(4, rolloff: 0), 4, accuracy: 0.05)
        // With it, 1, 2 and 4 times white are three different tones under white.
        let one = try developed(1, rolloff: 1), two = try developed(2, rolloff: 1), four = try developed(4, rolloff: 1)
        XCTAssertLessThan(one, two)
        XCTAssertLessThan(two, four)
        XCTAssertLessThanOrEqual(four, 1.0)
        XCTAssertEqual(Double(two), CameraFilmRolloff.value(2, strength: 1), accuracy: 0.01)
        // Mid-tones are not touched.
        XCTAssertEqual(try developed(0.18, rolloff: 1), 0.18, accuracy: 0.003)
    }

    func testTenBitStepsStayDistinctThroughTheChain() throws {
        // Two neighbouring 10-bit codes in the highlights must not collapse into one value.
        let a = Float(600.0 / 1023), b = Float(601.0 / 1023)
        func green(_ code: Float) throws -> Float {
            let image = try XCTUnwrap(CameraLogFilmLook.developed(fromAppleLogCodeValues: codes(code, code, code)))
            return pixel(image, in: CGColorSpace.extendedLinearSRGB)[1]
        }
        XCTAssertGreaterThan(try green(b), try green(a))
    }

    func testLookClosureAndOutputSpacesAreApplied() throws {
        let code = Float(CameraAppleLog.encoded(fromLinear: 0.18))
        var called = false
        let image = try XCTUnwrap(CameraLogFilmLook.developed(fromAppleLogCodeValues: codes(code, code, code)) {
            called = true
            return $0.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 1])
        })
        XCTAssertTrue(called)
        XCTAssertEqual(pixel(image, in: CGColorSpace.extendedLinearSRGB)[1], 0.36, accuracy: 0.006)
        // 18% grey lifted a stop, written for a Rec. 709 file and for a Display P3 one: grey in both.
        for output in CameraFilmLookOutput.allCases {
            var out = [Float](repeating: 0, count: 4)
            context.render(image, toBitmap: &out, rowBytes: 16, bounds: CGRect(x: 4, y: 4, width: 1, height: 1),
                           format: .RGBAf, colorSpace: output.colorSpace)
            XCTAssertEqual(out[0], out[1], accuracy: 0.004, output.rawValue)
            XCTAssertEqual(out[2], out[1], accuracy: 0.004, output.rawValue)
            XCTAssertGreaterThan(out[1], 0.5)
            XCTAssertLessThan(out[1], 0.75)
        }
    }

    func testGrainMovesBetweenFramesAndLeavesTheMeanAlone() throws {
        let code = Float(CameraAppleLog.encoded(fromLinear: 0.18))
        let source = codes(code, code, code, size: 64)
        let options = CameraFilmLookOptions(grain: 1)
        func greens(_ frame: Int) throws -> [Float] {
            let image = try XCTUnwrap(CameraLogFilmLook.developed(fromAppleLogCodeValues: source, options: options, frameIndex: frame))
            var out = [Float](repeating: 0, count: 64 * 64 * 4)
            context.render(image, toBitmap: &out, rowBytes: 64 * 16, bounds: source.extent, format: .RGBAf,
                           colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
            return stride(from: 1, to: out.count, by: 4).map { out[$0] }
        }
        let first = try greens(0), second = try greens(1)
        XCTAssertNotEqual(first, second)
        XCTAssertGreaterThan(first.max()! - first.min()!, 0.01)
        XCTAssertEqual(first.reduce(0, +) / Float(first.count), 0.18, accuracy: 0.01)
        XCTAssertTrue(first.allSatisfy(\.isFinite))
        // No grain, no halation: the finish returns the image it was given.
        let plain = CIImage(color: .gray).cropped(to: source.extent)
        XCTAssertTrue(CameraLogFilmLook.finished(plain, canvas: source.extent, options: .standard) === plain)
    }

    func testOptionsAreClampedAndCanBeReducedForTheViewfinder() {
        let wild = CameraFilmLookOptions(exposureEV: .nan, rolloff: 9, halation: -2, grain: .infinity)
        XCTAssertEqual(wild, CameraFilmLookOptions(exposureEV: 0, rolloff: 1, halation: 0, grain: 0))
        let full = CameraFilmLookOptions(exposureEV: 0.5, rolloff: 0.7, halation: 0.4, grain: 0.3)
        let noGlow = full.reduced(keepsHalation: false, keepsGrain: true)
        XCTAssertEqual(noGlow, CameraFilmLookOptions(exposureEV: 0.5, rolloff: 0.7, halation: 0, grain: 0.3))
        // Brightness (exposure, shoulder) is never part of the reduction.
        let colourOnly = full.reduced(keepsHalation: false, keepsGrain: false)
        XCTAssertEqual(colourOnly.exposureEV, full.exposureEV)
        XCTAssertEqual(colourOnly.rolloff, full.rolloff)
        XCTAssertEqual(colourOnly.grain, 0)
    }
}
