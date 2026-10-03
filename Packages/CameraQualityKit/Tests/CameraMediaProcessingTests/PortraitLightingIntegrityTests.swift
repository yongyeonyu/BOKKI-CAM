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
        for value in [0.0, 0.04, 0.08, 0.12, 0.20, 0.32, 0.55, 0.80] {
            let source = CIImage(color: CIColor(red: value, green: value * 0.8, blue: value * 0.65))
                .cropped(to: extent)
            let result = PortraitLightingRenderer.render(image: source, effect: .highKeyMono,
                intensity: 1, personMask: person)
            let actual = pixel(result.image)
            // An opaque person mask must select the subject branch exactly.
            let subject = source.applyingFilter("CIColorControls", parameters: [
                kCIInputBrightnessKey: 0.10, kCIInputContrastKey: 1.12,
                kCIInputSaturationKey: 0
            ])
            let expected = pixel(subject)
            XCTAssertGreaterThan(expected[0], 0, "High-key lifts even very dark hair")
            if actual[0] == 0 { clippedSamples += 1 }
            for channel in 0..<3 {
                XCTAssertEqual(Double(actual[channel]), Double(expected[channel]), accuracy: 1,
                    "A bright background must not subtract from subject tone \(value)")
            }
            XCTAssertEqual(actual[3], 255)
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
