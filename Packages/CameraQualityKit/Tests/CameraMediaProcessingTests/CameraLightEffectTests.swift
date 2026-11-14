import CoreGraphics
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import CameraMediaProcessing
import CameraLUTCore
import CameraLUTRender

/// GLOW1114 / STAR1114: the Light setting, its stored values, and the effect drawn as the picture is seen.
final class CameraLightEffectTests: XCTestCase {
    private let context = CIContext(options: [.cacheIntermediates: false])
    /// Upright picture: 400 x 300, one small lamp at (100, 150).
    private let uprightSize = CGSize(width: 400, height: 300)
    private let lamp = CGPoint(x: 100, y: 150)

    // MARK: Setting

    func testDefaultIsOffAndEachEffectKeepsItsValuesAcrossModes() {
        var settings = CameraLightEffectSettings.default
        XCTAssertEqual(settings.mode, .off)
        XCTAssertNil(settings.activeEffect)
        XCTAssertEqual(settings.glow, CameraLightStreak.default)
        XCTAssertEqual(settings.starlight, CameraStarlight.default)

        settings.mode = .glow
        settings.glow.angleDegrees = 270
        XCTAssertEqual(settings.activeEffect, .glow(CameraLightStreak(angleDegrees: 270, length: 0.5, intensity: 0.6)))
        settings.mode = .starlight
        settings.starlight.points = 6
        XCTAssertEqual(settings.activeEffect?.mode, .starlight)
        settings.mode = .glow
        XCTAssertEqual(settings.activeEffect, .glow(CameraLightStreak(angleDegrees: 270, length: 0.5, intensity: 0.6)))
        settings.mode = .starlight
        guard case .starlight(let star)? = settings.activeEffect else { return XCTFail("starlight expected") }
        XCTAssertEqual(star.points, 6)
    }

    func testStarlightTurnIsFixedAndEmptyEffectIsOff() {
        let settings = CameraLightEffectSettings(
            mode: .starlight, glow: .default,
            starlight: CameraStarlight(points: 8, angleDegrees: 10, length: 0.2, intensity: 0.5))
        guard case .starlight(let star)? = settings.activeEffect else { return XCTFail("starlight expected") }
        // Eight rays repeat every 45°, so the fixed 45° turn reads back as 0° once normalized: the same star.
        let fixed = CameraStarlight(points: 8, angleDegrees: CameraStarlight.default.angleDegrees,
                                    length: 0.2, intensity: 0.5).normalized
        XCTAssertEqual(star, fixed)
        XCTAssertEqual(settings.starlight, fixed)
        let six = CameraLightEffectSettings(mode: .starlight, glow: .default,
                                            starlight: CameraStarlight(points: 6, angleDegrees: 0, length: 0.2, intensity: 0.5))
        XCTAssertEqual(six.starlight.angleDegrees, CameraStarlight.default.angleDegrees)
        let silent = CameraLightEffectSettings(
            mode: .glow, glow: CameraLightStreak(angleDegrees: 0, length: 0.5, intensity: 0), starlight: .default)
        XCTAssertNil(silent.activeEffect)
    }

    func testStoredValuesRoundTrip() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "GLOW1114.roundTrip"))
        defer { defaults.removePersistentDomain(forName: "GLOW1114.roundTrip") }
        XCTAssertEqual(CameraLightEffectSettings(defaults: defaults), .default)
        let value = CameraLightEffectSettings(
            mode: .starlight,
            glow: CameraLightStreak(angleDegrees: 123, length: 0.9, intensity: 0.3),
            starlight: CameraStarlight(points: 6, angleDegrees: 45, length: 0.25, intensity: 0.7))
        value.save(to: defaults)
        XCTAssertEqual(CameraLightEffectSettings(defaults: defaults), value)
    }

    /// `-camera.photo.light.mode glow -camera.photo.light.glow.angle 270 …` arrive as text.
    func testLaunchArgumentTextIsRead() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "GLOW1114.arguments"))
        defer { defaults.removePersistentDomain(forName: "GLOW1114.arguments") }
        defaults.set("glow", forKey: CameraLightEffectSettings.Key.mode)
        defaults.set("270", forKey: CameraLightEffectSettings.Key.glowAngle)
        defaults.set("1.2", forKey: CameraLightEffectSettings.Key.glowLength)
        defaults.set("0.8", forKey: CameraLightEffectSettings.Key.glowIntensity)
        defaults.set("6", forKey: CameraLightEffectSettings.Key.starPoints)
        defaults.set("9", forKey: CameraLightEffectSettings.Key.starLength)
        let settings = CameraLightEffectSettings(defaults: defaults)
        XCTAssertEqual(settings.mode, .glow)
        XCTAssertEqual(settings.glow, CameraLightStreak(angleDegrees: 270, length: 1.2, intensity: 0.8))
        XCTAssertEqual(settings.starlight.points, 6)
        XCTAssertEqual(settings.starlight.length, CameraStarlight.maximumLength, "held to its limit")
        defaults.set("bogus", forKey: CameraLightEffectSettings.Key.mode)
        XCTAssertEqual(CameraLightEffectSettings(defaults: defaults).mode, .off)
    }

    func testManifestCodingKeepsTheEffect() throws {
        let effects: [CameraLightEffect] = [
            .glow(CameraLightStreak(angleDegrees: 90, length: 0.4, intensity: 0.5)),
            .starlight(CameraStarlight(points: 8, angleDegrees: 45, length: 0.2, intensity: 0.6))
        ]
        for effect in effects {
            let decoded = try JSONDecoder().decode(CameraLightEffect.self, from: JSONEncoder().encode(effect))
            XCTAssertEqual(decoded, effect)
        }
    }

    // MARK: Orientation

    func testScreenToPhotoTurn() {
        XCTAssertEqual(CameraLightEffect.screenToPhotoTurn(captureRotationDegrees: 90, previewRotationDegrees: 90), 0)
        XCTAssertEqual(CameraLightEffect.screenToPhotoTurn(captureRotationDegrees: 0, previewRotationDegrees: 90), 270)
        XCTAssertEqual(CameraLightEffect.screenToPhotoTurn(captureRotationDegrees: 180, previewRotationDegrees: 90), 90)
        XCTAssertEqual(CameraLightEffect.screenToPhotoTurn(captureRotationDegrees: 270, previewRotationDegrees: 90), 180)
        XCTAssertEqual(CameraLightEffect.orientation(forClockwiseTurn: 90), .right)
        XCTAssertEqual(CameraLightEffect.orientation(forClockwiseTurn: -90), .left)
        XCTAssertEqual(CameraLightEffect.orientation(forClockwiseTurn: 0), .up)
    }

    /// The trail runs right as the picture is seen, whatever way the raster is stored.
    func testGlowRunsRightAsSeenForEveryStoredOrientation() throws {
        let glow = CameraLightEffect.glow(CameraLightStreak(angleDegrees: 0, length: 0.5, intensity: 1))
        for orientation in [CGImagePropertyOrientation.up, .right, .left, .down] {
            let stored = storedRaster(of: scene(), orientation: orientation)
            let result = glow.applyUpright(to: stored, orientation: orientation)
            XCTAssertEqual(result.extent, stored.extent, "\(orientation)")
            let seen = CameraLightEffect.upright(result, orientation)
            XCTAssertEqual(seen.extent.size, uprightSize, "\(orientation)")
            let right = try luminance(seen, at: CGPoint(x: lamp.x + 45, y: lamp.y))
            let left = try luminance(seen, at: CGPoint(x: lamp.x - 45, y: lamp.y))
            let up = try luminance(seen, at: CGPoint(x: lamp.x, y: lamp.y + 45))
            XCTAssertGreaterThan(right, 0.08, "\(orientation): trail to the right")
            XCTAssertLessThan(left, 0.02, "\(orientation): nothing to the left")
            XCTAssertLessThan(up, 0.02, "\(orientation): nothing above")
        }
    }

    func testGlowAt90RunsUpAsSeenInAStoredSidewaysPhoto() throws {
        let glow = CameraLightEffect.glow(CameraLightStreak(angleDegrees: 90, length: 0.5, intensity: 1))
        let stored = storedRaster(of: scene(), orientation: .right)
        let seen = CameraLightEffect.upright(glow.applyUpright(to: stored, orientation: .right), .right)
        // Core Image is y-up: "up as seen" is +y.
        XCTAssertGreaterThan(try luminance(seen, at: CGPoint(x: lamp.x, y: lamp.y + 45)), 0.08)
        XCTAssertLessThan(try luminance(seen, at: CGPoint(x: lamp.x + 45, y: lamp.y)), 0.02)
    }

    /// Six rays are not symmetric under a quarter turn, so a stored-sideways photo shows whether the star
    /// was drawn upright: a ray at 45° + 60° k, nothing at 15°.
    func testStarlightSixPointsIsDrawnUpright() throws {
        let star = CameraLightEffect.starlight(CameraStarlight(points: 6, angleDegrees: 45, length: 0.3, intensity: 1))
        let stored = storedRaster(of: scene(lampAt: CGPoint(x: 200, y: 150)), orientation: .right)
        let seen = CameraLightEffect.upright(star.applyUpright(to: stored, orientation: .right), .right)
        func along(_ degrees: Double) throws -> Double {
            let r = 40.0, a = degrees * .pi / 180
            return try luminance(seen, at: CGPoint(x: 200 + r * cos(a), y: 150 + r * sin(a)))
        }
        XCTAssertGreaterThan(try along(45), try along(15) + 0.03)
        XCTAssertGreaterThan(try along(105), try along(75) + 0.03)
    }

    // MARK: Encoded photos

    /// A still stored sideways (tag 6) keeps its tag, size and gain map; the trail runs right as seen.
    func testEncoderKeepsTheFileAndDrawsAsSeen() throws {
        let stored = storedRaster(of: scene(), orientation: .right)
        let encoded = try encodeHEIC(stored, orientation: 6, withGainMap: true)
        guard hasGainMap(encoded) else { throw XCTSkip("fixture carries no gain map on this OS") }
        let glow = CameraLightEffect.glow(CameraLightStreak(angleDegrees: 0, length: 0.5, intensity: 1))
        let output = try XCTUnwrap(CameraLightEffectEncoder.apply(glow, to: encoded, context: context))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(output as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.heic.identifier)
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        XCTAssertEqual(properties[kCGImagePropertyOrientation] as? Int, 6)
        XCTAssertEqual(properties[kCGImagePropertyPixelWidth] as? Int, Int(stored.extent.width))
        XCTAssertEqual(properties[kCGImagePropertyPixelHeight] as? Int, Int(stored.extent.height))
        XCTAssertTrue(hasGainMap(output), "HDR gain map kept")
        let seen = try XCTUnwrap(CIImage(data: output, options: [.applyOrientationProperty: true]))
        let origin = seen.extent.origin
        XCTAssertGreaterThan(try luminance(seen, at: CGPoint(x: origin.x + lamp.x + 45, y: origin.y + lamp.y)), 0.08)
        XCTAssertLessThan(try luminance(seen, at: CGPoint(x: origin.x + lamp.x - 45, y: origin.y + lamp.y)), 0.03)
        XCTAssertNil(CameraLightEffectEncoder.apply(.glow(CameraLightStreak(angleDegrees: 0, length: 0, intensity: 1)),
                                                    to: encoded, context: context), "an empty effect writes nothing")
        XCTAssertNil(CameraLightEffectEncoder.apply(glow, to: Data("not a photo".utf8), context: context))
    }

    /// The look's path draws the effect on its upright picture and writes it upright (tag 1).
    func testLookPathDrawsTheEffectAsSeen() throws {
        let stored = storedRaster(of: scene(), orientation: .right)
        let encoded = try encodeHEIC(stored, orientation: 6, withGainMap: false)
        let glow = CameraLightEffect.glow(CameraLightStreak(angleDegrees: 0, length: 0.5, intensity: 1))
        let identity = LUTCatalog.identity3D(size: 17)
        let plain = try CameraEncodedImageProcessor().process(originalData: encoded, lut: identity, intensity: 1,
                                                              outputFormat: .heif)
        let lit = try CameraEncodedImageProcessor().process(originalData: encoded, lut: identity, intensity: 1,
                                                            outputFormat: .heif, lightEffect: glow)
        let plainImage = try XCTUnwrap(CIImage(data: plain.data, options: [.applyOrientationProperty: true]))
        let seen = try XCTUnwrap(CIImage(data: lit.data, options: [.applyOrientationProperty: true]))
        XCTAssertEqual(seen.extent.size, uprightSize)
        let probe = CGPoint(x: seen.extent.minX + lamp.x + 45, y: seen.extent.minY + lamp.y)
        XCTAssertGreaterThan(try luminance(seen, at: probe), try luminance(plainImage, at: probe) + 0.06)
        let left = CGPoint(x: seen.extent.minX + lamp.x - 45, y: seen.extent.minY + lamp.y)
        XCTAssertLessThan(try luminance(seen, at: left), 0.03)
    }

    // MARK: Helpers

    /// Black picture with one white lamp, upright.
    private func scene(lampAt point: CGPoint? = nil) -> CIImage {
        let center = point ?? lamp
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: CGRect(origin: .zero, size: uprightSize))
        let dot = CIImage(color: CIColor(red: 1, green: 1, blue: 1))
            .cropped(to: CGRect(x: center.x - 3, y: center.y - 3, width: 6, height: 6))
        return dot.composited(over: black).cropped(to: black.extent)
    }

    /// The raster a camera would store so that `orientation` shows `upright`.
    private func storedRaster(of upright: CIImage, orientation: CGImagePropertyOrientation) -> CIImage {
        CameraLightEffect.storedRaster(upright, orientation: orientation, origin: .zero)
    }

    /// HEIC with `orientation`; `withGainMap` adds an HDR gain map the way a camera still carries one.
    private func encodeHEIC(_ image: CIImage, orientation: Int, withGainMap: Bool) throws -> Data {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let plain: Data
        if withGainMap {
            let gain = CIImage(color: CIColor(red: 0.8, green: 0.8, blue: 0.8)).cropped(to: image.extent)
            guard let data = context.heifRepresentation(of: image, format: .RGBA8, colorSpace: space,
                                                        options: [.hdrGainMapImage: gain]) else {
                throw XCTSkip("Core Image cannot write a gain map here")
            }
            plain = data
        } else {
            plain = try XCTUnwrap(context.heifRepresentation(of: image, format: .RGBA8, colorSpace: space))
        }
        let source = try XCTUnwrap(CGImageSourceCreateWithData(plain as CFData, nil))
        let encoded = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(encoded, UTType.heic.identifier as CFString, 1, nil))
        CGImageDestinationAddImageFromSource(destination, source, 0,
                                             [kCGImagePropertyOrientation: orientation] as CFDictionary)
        CameraAuxiliaryImageData.copy(from: source, to: destination)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return encoded as Data
    }

    private func hasGainMap(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return [kCGImageAuxiliaryDataTypeHDRGainMap, kCGImageAuxiliaryDataTypeISOGainMap].contains {
            CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, $0) != nil
        }
    }

    private func luminance(_ image: CIImage, at point: CGPoint) throws -> Double {
        var pixel = [Float](repeating: 0, count: 4)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.linearSRGB))
        context.render(image, toBitmap: &pixel, rowBytes: 16,
                       bounds: CGRect(x: point.x.rounded(.down), y: point.y.rounded(.down), width: 1, height: 1),
                       format: .RGBAf, colorSpace: space)
        return Double(max(pixel[0], max(pixel[1], pixel[2])))
    }
}
