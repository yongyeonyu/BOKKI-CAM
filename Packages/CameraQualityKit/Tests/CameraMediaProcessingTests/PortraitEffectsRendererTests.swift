import CameraMediaProcessing
import CoreImage
import CoreVideo
import XCTest

final class PortraitEffectsRendererTests: XCTestCase {
    func testPORTRA1003DefaultsAndOldPartialConfiguration() throws {
        let defaults = PortraitEffectsConfiguration()
        XCTAssertEqual(defaults.effectiveApertureFNumber, 2.8)
        XCTAssertTrue(defaults.facePriorityEnabled)
        XCTAssertTrue(defaults.compositionGuideEnabled)
        let old = try JSONDecoder().decode(PortraitEffectsConfiguration.self, from: Data(#"{"backgroundBlurEnabled":false}"#.utf8))
        XCTAssertNil(old.effectiveApertureFNumber)
        XCTAssertFalse(old.requiresRendering(lighting: .natural, intensity: 1))
        XCTAssertTrue(old.requiresRendering(lighting: .studio, intensity: 0.5))
        XCTAssertEqual(old.apertureFNumber, 2.8)
    }

    func testPORTRA1003InvalidAperturesAreBoundedAndMaximumDisablesBlur() {
        XCTAssertEqual(PortraitEffectsConfiguration(apertureFNumber: .nan).effectiveApertureFNumber, 2.8)
        XCTAssertEqual(PortraitEffectsConfiguration(apertureFNumber: -4).effectiveApertureFNumber, 1.4)
        XCTAssertNil(PortraitEffectsConfiguration(apertureFNumber: 20).effectiveApertureFNumber)
        let small = PortraitEffectsRenderer.blurRadius(fNumber: 2.8, extent: CGRect(x: 0, y: 0, width: 1920, height: 1440))
        let large = PortraitEffectsRenderer.blurRadius(fNumber: 2.8, extent: CGRect(x: 0, y: 0, width: 3840, height: 2880))
        XCTAssertEqual(large, small * 2, accuracy: 0.001, "The saved high-resolution image needs equivalent relative blur")
        XCTAssertEqual(PortraitEffectsRenderer.blurRadius(fNumber: 16, extent: CGRect(x: 0, y: 0, width: 1920, height: 1440)), 0)
    }

    func testPORTRA1003BlurChangesBackgroundAndPreservesSubjectAndRaster() throws {
        let extent = CGRect(x: 0, y: 0, width: 512, height: 256)
        let source = CIImage(color: .black).cropped(to: extent)
        let stripe = CIImage(color: .white).cropped(to: CGRect(x: 330, y: 0, width: 3, height: 256))
        let subject = CIImage(color: CIColor(red: 0.8, green: 0.3, blue: 0.1))
            .cropped(to: CGRect(x: 0, y: 0, width: 256, height: 256))
        let image = stripe.composited(over: subject.composited(over: source))
        let background = CIImage(color: .white).cropped(to: CGRect(x: 256, y: 0, width: 256, height: 256))
            .composited(over: CIImage(color: .black).cropped(to: extent))
        let result = PortraitEffectsRenderer.render(image: image, backgroundMask: background,
            apertureFNumber: 2.8, lighting: .natural, lightingIntensity: 1)
        XCTAssertTrue(result.backgroundBlurApplied)
        XCTAssertFalse(result.lightingStatus.applied)
        XCTAssertEqual(result.image.extent, extent)
        for (actual, expected) in zip(pixel(result.image, x: 100, y: 128), pixel(image, x: 100, y: 128)) {
            XCTAssertEqual(Double(actual), Double(expected), accuracy: 1, "Allow one 8-bit color-rounding level")
        }
        XCTAssertLessThan(pixel(result.image, x: 331, y: 128)[0], pixel(image, x: 331, y: 128)[0])
        XCTAssertGreaterThan(pixel(result.image, x: 325, y: 128)[0], 0)
    }

    func testPORTRA1003LightingAloneWorksAndOffPreservesPixels() {
        let extent = CGRect(x: 0, y: 0, width: 64, height: 32)
        let image = CIImage(color: CIColor(red: 0.5, green: 0.3, blue: 0.1)).cropped(to: extent)
        let background = CIImage(color: .black).cropped(to: extent)
        let lighting = PortraitEffectsRenderer.render(image: image, backgroundMask: background,
            apertureFNumber: nil, lighting: .studio, lightingIntensity: 0.8, maskSource: .portraitEffectsMatte)
        XCTAssertFalse(lighting.backgroundBlurApplied)
        XCTAssertTrue(lighting.lightingStatus.applied)
        XCTAssertEqual(lighting.lightingStatus.maskSource, .portraitEffectsMatte)
        XCTAssertNotEqual(pixel(lighting.image, x: 8, y: 8), pixel(image, x: 8, y: 8))
        let off = PortraitEffectsRenderer.render(image: image, backgroundMask: background,
            apertureFNumber: nil, lighting: .natural, lightingIntensity: 1)
        XCTAssertFalse(off.backgroundBlurApplied)
        XCTAssertEqual(pixel(off.image, x: 8, y: 8), pixel(image, x: 8, y: 8))
    }

    func testPORTRA1003EmptyVisionMaskDoesNotCountAsPerson() throws {
        var mask: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault, 64, 64, kCVPixelFormatType_OneComponent8, nil, &mask), kCVReturnSuccess)
        let buffer = try XCTUnwrap(mask)
        CVPixelBufferLockBaseAddress(buffer, [])
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
        let row = CVPixelBufferGetBytesPerRow(buffer)
        memset(base, 0, row * 64)
        CVPixelBufferUnlockBaseAddress(buffer, [])
        XCTAssertFalse(CameraPersonMaskRenderer.containsPerson(buffer))
        CVPixelBufferLockBaseAddress(buffer, [])
        for y in 20..<44 { for x in 20..<44 { base[y * row + x] = 255 } }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        XCTAssertTrue(CameraPersonMaskRenderer.containsPerson(buffer))
    }

    private func pixel(_ image: CIImage, x: Int, y: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 4)
        CIContext(options: [.cacheIntermediates: false]).render(image, toBitmap: &bytes, rowBytes: 4,
            bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB())
        return bytes
    }
}
