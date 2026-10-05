import CameraMediaProcessing
import CoreImage
import XCTest

// PORFIX1003: subject-confidence masks must interpolate lighting, never
// extrapolate the bright high-key background into negative face/hair pixels.
final class PortraitLightingIntegrityTests: XCTestCase {
    private let extent = CGRect(x: 0, y: 0, width: 64, height: 64)
    private let context = CIContext(options: [.cacheIntermediates: false])

    func testHighKeyMonoRetainsDarkSubjectDetailWithOpaquePersonMask() {
        let person = CIImage(color: .white).cropped(to: extent)
        var clippedSamples = 0
        var previousTone = -1
        for value in [0.0, 0.04, 0.08, 0.12, 0.20, 0.32, 0.55, 0.80] {
            let source = CIImage(color: CIColor(red: value, green: value * 0.8, blue: value * 0.65))
                .cropped(to: extent)
            let result = PortraitLightingRenderer.render(image: source, effect: .highKeyMono,
                intensity: 1, personMask: person)
            let actual = pixel(result.image)
            // PORALB1004: verify visible tonal detail rather than copying the
            // renderer's filter parameters into the expected value.
            if actual[0] == 0 { clippedSamples += 1 }
            XCTAssertGreaterThan(Int(actual[0]), previousTone,
                                 "Distinct subject tones must remain distinct: \(value)")
            XCTAssertLessThan(actual[0], 245, "An opaque person must remain distinct from the white background")
            if value <= 0.08 {
                XCTAssertLessThan(actual[0], 90, "Lifting shadows must preserve dark hair detail")
            }
            for channel in 1..<3 {
                XCTAssertEqual(Double(actual[channel]), Double(actual[0]), accuracy: 1,
                               "High-key Mono must preserve neutral subject tones")
            }
            XCTAssertEqual(actual[3], 255)
            previousTone = Int(actual[0])
        }
        XCTAssertEqual(clippedSamples, 0, "Hair and face shadows must not become clipped black islands")
    }

    func testStudioDoesNotChangePixelsOutsidePersonMask() {
        let person = CIImage(color: .black).cropped(to: extent)
        for value in [0.04, 0.20, 0.60] {
            let source = CIImage(color: CIColor(red: value, green: value * 0.7, blue: value * 0.5))
                .cropped(to: extent)
            let output = PortraitLightingRenderer.render(image: source, effect: .studio,
                intensity: 1, personMask: person)
            let original = pixel(source)
            let actual = pixel(output.image)
            for channel in 0..<4 {
                XCTAssertEqual(Double(actual[channel]), Double(original[channel]), accuracy: 1,
                    "Zero person confidence must preserve the background")
            }
        }
    }

    func testLightingControlsPreserveTranslucentSubjectAlpha() {
        let person = CIImage(color: .white).cropped(to: extent)
        for alpha in [0.25, 0.5, 0.75] {
            let source = CIImage(color: CIColor(red: 0.30, green: 0.18, blue: 0.10, alpha: alpha))
                .cropped(to: extent)
            let original = floatPixel(source)
            for effect in PortraitLightingEffect.allCases.dropFirst() {
                let result = PortraitLightingRenderer.render(image: source, effect: effect,
                    intensity: 1, personMask: person)
                let actual = floatPixel(result.image)
                XCTAssertTrue(actual.allSatisfy(\.isFinite), effect.rawValue)
                // Default GPU working precision and the soft confidence mask
                // can introduce sub-8-bit rounding at an otherwise opaque mask.
                XCTAssertEqual(actual[3], original[3], accuracy: 1.0 / 1024,
                               "Lighting must preserve subject opacity: \(effect)")
            }
        }
    }

    func testOutOfRangePersonConfidenceIsBoundedToTheLightingEndpoints() {
        let source = CIImage(color: CIColor(red: 0.12, green: 0.09, blue: 0.06)).cropped(to: extent)
        for (value, endpoint) in [(-0.25, 0.0), (1.25, 1.0)] {
            let invalid = CIImage(color: CIColor(red: value, green: value, blue: value)).cropped(to: extent)
            let valid = CIImage(color: CIColor(red: endpoint, green: endpoint, blue: endpoint)).cropped(to: extent)
            let actual = PortraitLightingRenderer.render(image: source, effect: .highKeyMono,
                intensity: 1, personMask: invalid)
            let expected = PortraitLightingRenderer.render(image: source, effect: .highKeyMono,
                intensity: 1, personMask: valid)
            for (a, b) in zip(floatPixel(actual.image), floatPixel(expected.image)) {
                XCTAssertEqual(Double(a), Double(b), accuracy: 0.00001,
                    "Mask confidence \(value) must not extrapolate the two lighting branches")
            }
        }
    }

    private func pixel(_ image: CIImage) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 4)
        context.render(image, toBitmap: &bytes, rowBytes: 4,
            bounds: CGRect(x: 32, y: 32, width: 1, height: 1), format: .RGBA8,
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return bytes
    }

    private func floatPixel(_ image: CIImage) -> [Float] {
        var values = [Float](repeating: 0, count: 4)
        context.render(image, toBitmap: &values, rowBytes: 16,
            bounds: CGRect(x: 32, y: 32, width: 1, height: 1), format: .RGBAf,
            colorSpace: CGColorSpace(name: CGColorSpace.linearSRGB))
        return values
    }
}
