import CameraMediaProcessing
import CoreImage
import CoreVideo
import XCTest

final class PortraitEffectsRendererTests: XCTestCase {
    // PORQLT1004: replacing the background must not blur the foreground a
    // second time at a translucent hair/shoulder edge.
    func testPORQLT1004IsolatedLightingKeepsSubjectTextureIndependentOfAperture() {
        let extent = CGRect(x: 0, y: 0, width: 256, height: 128)
        let stripe = CIImage(color: .white).cropped(to: CGRect(x: 127, y: 0, width: 2, height: 128))
        let source = stripe.composited(over: CIImage(color: .black).cropped(to: extent))
        let softMask = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: extent)
        for style in [PortraitLightingEffect.stage, .stageMono, .highKeyMono] {
            let sharp = PortraitEffectsRenderer.render(image: source, backgroundMask: softMask,
                apertureFNumber: nil, lighting: style, lightingIntensity: 1).image
            let blurred = PortraitEffectsRenderer.render(image: source, backgroundMask: softMask,
                apertureFNumber: 1.4, lighting: style, lightingIntensity: 1).image
            for x in [122, 126, 127, 128, 130, 134] {
                for (actual, expected) in zip(pixel(blurred, x: x, y: 64), pixel(sharp, x: x, y: 64)) {
                    XCTAssertEqual(Double(actual), Double(expected), accuracy: 1,
                                   "\(style.rawValue) must light the original subject, not a pre-blended blur")
                }
            }
        }
    }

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
        // APRPOR1017C: f/16 stays defined (zero blur) so the preview path never switches at the slider's end.
        XCTAssertEqual(PortraitEffectsConfiguration(apertureFNumber: 20).effectiveApertureFNumber, 16)
        XCTAssertNil(PortraitEffectsConfiguration(backgroundBlurEnabled: false, apertureFNumber: 2.8).effectiveApertureFNumber)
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

    // PORMAT1003: blurring the entire RGB frame leaks skin/shirt color into
    // nearby background, even when the subject mask is otherwise correct.
    func testPORMAT1003BrightSubjectDoesNotBleedIntoBackgroundBlur() {
        let extent = CGRect(x: 0, y: 0, width: 512, height: 256)
        let background = CIImage(color: CIColor(red: 0, green: 0.7, blue: 0.2)).cropped(to: extent)
        let subject = CIImage(color: CIColor(red: 1, green: 0, blue: 0))
            .cropped(to: CGRect(x: 0, y: 0, width: 256, height: 256))
        let source = subject.composited(over: background)
        let mask = CIImage(color: .white).cropped(to: CGRect(x: 256, y: 0, width: 256, height: 256))
            .composited(over: CIImage(color: .black).cropped(to: extent))
        let output = PortraitEffectsRenderer.render(image: source, backgroundMask: mask,
            apertureFNumber: 1.4, lighting: .natural, lightingIntensity: 1)
        XCTAssertTrue(output.backgroundBlurApplied)
        for x in [261, 267, 280] {
            let actual = pixel(output.image, x: x, y: 128)
            let expected = pixel(background, x: x, y: 128)
            for channel in 0..<3 {
                XCTAssertEqual(Double(actual[channel]), Double(expected[channel]), accuracy: 2,
                    "Subject color must not contaminate background \(x - 256) pixels past the outline")
            }
        }
        XCTAssertEqual(pixel(output.image, x: 200, y: 128), pixel(source, x: 200, y: 128))
    }

    func testPORQLT1004MixedEdgeColorCannotSeedBackgroundBlur() {
        let extent = CGRect(x: 0, y: 0, width: 512, height: 128)
        let green = CIImage(color: CIColor(red: 0, green: 0.7, blue: 0.2)).cropped(to: extent)
        let mixed = CIImage(color: CIColor(red: 0.5, green: 0.35, blue: 0.1))
            .cropped(to: CGRect(x: 247, y: 0, width: 16, height: 128))
        let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0))
            .cropped(to: CGRect(x: 0, y: 0, width: 247, height: 128))
        let source = red.composited(over: mixed.composited(over: green))
        let edge = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5))
            .cropped(to: CGRect(x: 247, y: 0, width: 16, height: 128))
        let mask = CIImage(color: .white).cropped(to: CGRect(x: 263, y: 0, width: 249, height: 128))
            .composited(over: edge.composited(over: CIImage(color: .black).cropped(to: extent)))
        let output = PortraitEffectsRenderer.render(image: source, backgroundMask: mask,
            apertureFNumber: 1.4, lighting: .natural, lightingIntensity: 1)
        for x in [268, 274, 280] {
            for (actual, expected) in zip(pixel(output.image, x: x, y: 64), pixel(green, x: x, y: 64)) {
                XCTAssertEqual(Double(actual), Double(expected), accuracy: 2,
                               "A soft foreground edge must not tint the nearby green background red")
            }
        }
    }

    func testPORMAT1003HardMatteBoundaryReceivesSmallSmoothTransition() {
        let extent = CGRect(x: 0, y: 0, width: 1920, height: 64)
        let mask = CIImage(color: .white).cropped(to: CGRect(x: 960, y: 0, width: 960, height: 64))
            .composited(over: CIImage(color: .black).cropped(to: extent))
        // A narrow bright stripe exposes whether the final blend jumps at the
        // matte boundary instead of making a small transition in both directions.
        let source = CIImage(color: .white).cropped(to: CGRect(x: 950, y: 0, width: 20, height: 64))
            .composited(over: CIImage(color: .black).cropped(to: extent))
        let output = PortraitEffectsRenderer.render(image: source, backgroundMask: mask,
            apertureFNumber: 1.4, lighting: .natural, lightingIntensity: 1)
        let inside = pixel(output.image, x: 959, y: 32)[0]
        let outside = pixel(output.image, x: 960, y: 32)[0]
        XCTAssertLessThan(inside, 250, "The last subject edge pixel should be gently feathered")
        XCTAssertLessThan(abs(Int(inside) - Int(outside)), 85, "No hard cutout step at the matte boundary")
        XCTAssertEqual(pixel(output.image, x: 930, y: 32), pixel(source, x: 930, y: 32))
    }

    func testPORMAT1003BackgroundConfidenceCannotExtrapolateBlur() {
        let extent = CGRect(x: 0, y: 0, width: 256, height: 64)
        let source = CIImage(color: .white).cropped(to: CGRect(x: 128, y: 0, width: 4, height: 64))
            .composited(over: CIImage(color: .black).cropped(to: extent))
        for (weight, endpoint) in [(-0.25, 0.0), (1.25, 1.0)] {
            let mask = CIImage(color: CIColor(red: weight, green: weight, blue: weight)).cropped(to: extent)
            let valid = CIImage(color: CIColor(red: endpoint, green: endpoint, blue: endpoint)).cropped(to: extent)
            let actual = PortraitEffectsRenderer.render(image: source, backgroundMask: mask,
                apertureFNumber: 1.4, lighting: .natural, lightingIntensity: 1)
            let expected = PortraitEffectsRenderer.render(image: source, backgroundMask: valid,
                apertureFNumber: 1.4, lighting: .natural, lightingIntensity: 1)
            for x in [118, 129, 143] {
                var a = [Float](repeating: 0, count: 4)
                var b = a
                let context = CIContext(options: [.cacheIntermediates: false])
                for (image, which) in [(actual.image, 0), (expected.image, 1)] {
                    var values = [Float](repeating: 0, count: 4)
                    context.render(image, toBitmap: &values, rowBytes: 16,
                        bounds: CGRect(x: x, y: 32, width: 1, height: 1), format: .RGBAf,
                        colorSpace: CGColorSpace(name: CGColorSpace.linearSRGB))
                    if which == 0 { a = values } else { b = values }
                }
                for (a, b) in zip(a, b) {
                    XCTAssertEqual(Double(a), Double(b), accuracy: 0.0001)
                    XCTAssertTrue(a.isFinite)
                }
            }
        }
    }

    func testPORMAT1003BackgroundBlurKeepsLinearHDRHighlights() throws {
        let extent = CGRect(x: 0, y: 0, width: 128, height: 64)
        let colorSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
        let color = try XCTUnwrap(CIColor(red: 2.4, green: 1.2, blue: 0.3, alpha: 1, colorSpace: colorSpace))
        let source = CIImage(color: color)
            .cropped(to: extent)
        let output = PortraitEffectsRenderer.render(image: source,
            backgroundMask: CIImage(color: .white).cropped(to: extent),
            apertureFNumber: 1.4, lighting: .natural, lightingIntensity: 1)
        XCTAssertTrue(output.backgroundBlurApplied)
        let actual = floatPixel(output.image)
        let expected = floatPixel(source)
        XCTAssertGreaterThan(actual[0], 2, "The weighted blur must not clamp HDR to SDR")
        for (actual, expected) in zip(actual, expected) {
            XCTAssertEqual(Double(actual), Double(expected), accuracy: 0.002)
        }
    }

    func testPORMAT1003BlurPreservesUniformPremultipliedAlpha() {
        let extent = CGRect(x: 0, y: 0, width: 128, height: 64)
        let source = CIImage(color: CIColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 0.35)).cropped(to: extent)
        for weight in [CGFloat(0), CGFloat(1)] {
            let output = PortraitEffectsRenderer.render(image: source,
                backgroundMask: CIImage(color: CIColor(red: weight, green: weight, blue: weight)).cropped(to: extent),
                apertureFNumber: 1.4, lighting: .natural, lightingIntensity: 1)
            for (actual, expected) in zip(floatPixel(output.image), floatPixel(source)) {
                XCTAssertEqual(Double(actual), Double(expected), accuracy: 0.002)
            }
        }
    }

    private func floatPixel(_ image: CIImage) -> [Float] {
        var values = [Float](repeating: 0, count: 4)
        CIContext(options: [.cacheIntermediates: false]).render(image, toBitmap: &values, rowBytes: 16,
            bounds: CGRect(x: 64, y: 32, width: 1, height: 1), format: .RGBAf,
            colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        return values
    }

    private func pixel(_ image: CIImage, x: Int, y: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 4)
        CIContext(options: [.cacheIntermediates: false]).render(image, toBitmap: &bytes, rowBytes: 4,
            bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB())
        return bytes
    }
}
