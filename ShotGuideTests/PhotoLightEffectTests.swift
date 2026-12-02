import CameraCore
import CameraLUTRender
import CameraMediaProcessing
import CameraQualityRender
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import LUTKit
import QuartzCore
import UniformTypeIdentifiers
import XCTest
@testable import ShotGuide

/// GLOW1114 / STAR1114: the Light setting as the app stores it, and the saved-photo path with the effect
/// on and off, driven with a synthetic photo (no camera).
final class PhotoLightEffectTests: XCTestCase {
    private let context = CIContext(options: [.cacheIntermediates: false])
    /// Upright picture 400 x 300 with one lamp at (100, 150); stored sideways (tag 6) like a portrait shot.
    private let uprightSize = CGSize(width: 400, height: 300)
    private let lamp = CGPoint(x: 100, y: 150)

    // MARK: Setting

    func testControllerSettingRoundTripAndLaunchArgumentText() throws {
        let name = "GLOW1114.app.settings"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(CameraCaptureController.loadPhotoLightEffect(defaults: defaults), .default)
        XCTAssertNil(CameraCaptureController.loadPhotoLightEffect(defaults: defaults).activeEffect, "off by default")

        // `-camera.photo.light.mode starlight -camera.photo.light.star.points 6 …` reach UserDefaults as text.
        defaults.set("starlight", forKey: "camera.photo.light.mode")
        defaults.set("6", forKey: "camera.photo.light.star.points")
        defaults.set("0.3", forKey: "camera.photo.light.star.length")
        defaults.set("270", forKey: "camera.photo.light.glow.angle")
        let fromArguments = CameraCaptureController.loadPhotoLightEffect(defaults: defaults)
        XCTAssertEqual(fromArguments.mode, .starlight)
        XCTAssertEqual(fromArguments.starlight.points, 6)
        XCTAssertEqual(fromArguments.starlight.length, 0.3, accuracy: 0.000_1)
        XCTAssertEqual(fromArguments.glow.angleDegrees, 270, "Glow keeps its own values while Starlight is chosen")

        var changed = fromArguments
        changed.mode = .glow
        changed.glow.intensity = 0.25
        changed.save(to: defaults)
        XCTAssertEqual(CameraCaptureController.loadPhotoLightEffect(defaults: defaults), changed)
    }

    /// LIGHTPREV1127: the Photo and Portrait viewfinder draws the effect the next still carries.
    @MainActor
    func testPhotoViewfinderDrawsTheLightEffectOfTheNextStill() throws {
        guard !CameraCaptureController.shouldPersistCapturePreferences(arguments: ProcessInfo.processInfo.arguments) else {
            throw XCTSkip("Run with -ShotGuideUITestNoPreferencePersistence")
        }
        let controller = CameraCaptureController()
        controller.photoCinema = CameraCinemaStack()
        var light = controller.photoLightEffect
        light.mode = .glow
        controller.photoLightEffect = light
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .photo
        XCTAssertNotNil(controller.viewfinderLightEffect(for: settings))
        XCTAssertTrue(controller.singlePreviewFrameDeliveryRequired(for: settings))
        settings.mode = .portrait
        XCTAssertNotNil(controller.viewfinderLightEffect(for: settings))
        settings.photoCodec = .raw
        XCTAssertNil(controller.viewfinderLightEffect(for: settings))
        settings.photoCodec = .heif
        settings.mode = .multiPhoto
        XCTAssertNil(controller.viewfinderLightEffect(for: settings))
        light.mode = .off
        controller.photoLightEffect = light
        settings.mode = .photo
        XCTAssertNil(controller.viewfinderLightEffect(for: settings))
    }

    // MARK: Saved photo

    /// Off: the job carries no effect, the processed still has no light fields, and its pixels are the original's.
    @MainActor
    /// RELFIX1125: a queued job's metadata may still carry a renamed or merged look id.
    func testWrittenMetadataNamesTodaysLook() {
        let fields = CaptureMetadataSnapshot.currentLookFields(["lutIdentifier": "shotguide-hong_kong_street", "lutIntensity": "1"])
        XCTAssertEqual(fields, ["lutIdentifier": "shotguide-tokyo_street", "lutIntensity": "1"])
        XCTAssertEqual(CaptureMetadataSnapshot.currentLookFields(["captureMode": "video"]), ["captureMode": "video"])
    }

    func testOffLeavesTheProcessedStillAsBefore() async throws {
        let original = try makeLampJPEG()
        let processing = DeferredPhotoProcessing()
        let id = try await processing.enqueueSinglePhoto(
            nativeResult: CaptureResult(kind: .photo, data: original, mode: .photo),
            lutCube: LUTCatalog.identity3D(size: 2), intensity: 0, codec: .jpeg, backgroundOnly: false,
            metadataSnapshot: CaptureMetadataSnapshot.current(location: nil), storagePolicy: .processedOnly, saveToPhotos: false, lightEffect: nil)
        defer { removeJobDirectory(id) }
        _ = try await processing.processPriority(takeID: id)
        let manifest = try readManifest(id)
        XCTAssertNil(manifest["lightEffect"])
        let processed = try derivative(id, manifest)
        XCTAssertNil(processed.range(of: Data("lightEffect".utf8)))
        let seen = try XCTUnwrap(CIImage(data: processed, options: [.applyOrientationProperty: true]))
        let originalSeen = try XCTUnwrap(CIImage(data: original, options: [.applyOrientationProperty: true]))
        let probe = CGPoint(x: lamp.x + 45, y: lamp.y)
        XCTAssertEqual(try luminance(seen, at: probe), try luminance(originalSeen, at: probe), accuracy: 0.01)

        // Keep-originals storage with no look and no effect still makes no processed still at all.
        let keepID = try await processing.enqueueSinglePhoto(
            nativeResult: CaptureResult(kind: .photo, data: original, mode: .photo),
            lutCube: LUTCatalog.identity3D(size: 2), intensity: 0, codec: .jpeg, backgroundOnly: false,
            metadataSnapshot: nil, storagePolicy: .originalAndProcessed, saveToPhotos: false)
        defer { removeJobDirectory(keepID) }
        _ = try await processing.processPriority(takeID: keepID)
        XCTAssertTrue((try readManifest(keepID)["derivativeFiles"] as? [String: String] ?? [:]).isEmpty)
    }

    /// Glow with no look, original kept: a processed still is made, the original file is untouched, and the
    /// trail runs right as the photo is seen although it is stored sideways.
    @MainActor
    func testGlowWithoutLookDrawsAsSeenAndKeepsTheOriginal() async throws {
        let original = try makeLampJPEG()
        let processing = DeferredPhotoProcessing()
        let glow = CameraLightEffect.glow(CameraLightStreak(angleDegrees: 0, length: 0.5, intensity: 1))
        let id = try await processing.enqueueSinglePhoto(
            nativeResult: CaptureResult(kind: .photo, data: original, mode: .photo),
            lutCube: LUTCatalog.identity3D(size: 2), intensity: 0, codec: .jpeg, backgroundOnly: false,
            metadataSnapshot: nil, storagePolicy: .originalAndProcessed, saveToPhotos: false, lightEffect: glow)
        defer { removeJobDirectory(id) }
        _ = try await processing.processPriority(takeID: id)
        let manifest = try readManifest(id)
        XCTAssertEqual(manifest["stage"] as? String, "completed")
        XCTAssertNotNil(manifest["lightEffect"])
        let originalPath = try XCTUnwrap((manifest["originalFiles"] as? [String: String])?["original"])
        XCTAssertEqual(try Data(contentsOf: jobDirectory(id).appendingPathComponent(originalPath)), original)

        let processed = try derivative(id, manifest)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(processed as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.jpeg.identifier, "JPEG stays JPEG")
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        XCTAssertEqual(properties[kCGImagePropertyOrientation] as? Int, 6, "stored raster and tag kept")
        XCTAssertEqual(properties[kCGImagePropertyPixelWidth] as? Int, 300, "full size kept")
        try assertTrailRunsRight(processed)
    }

    /// With a look, the effect is drawn in the look's render (written upright) and still runs right as seen.
    @MainActor
    func testGlowAfterALookDrawsAsSeen() async throws {
        let original = try makeLampJPEG()
        let processing = DeferredPhotoProcessing()
        let glow = CameraLightEffect.glow(CameraLightStreak(angleDegrees: 0, length: 0.5, intensity: 1))
        let id = try await processing.enqueueSinglePhoto(
            nativeResult: CaptureResult(kind: .photo, data: original, mode: .photo),
            lutCube: try makeWarmLUT(), intensity: 1, codec: .jpeg, backgroundOnly: false,
            metadataSnapshot: CaptureMetadataSnapshot.current(location: nil), storagePolicy: .processedOnly, saveToPhotos: false, lightEffect: glow)
        defer { removeJobDirectory(id) }
        _ = try await processing.processPriority(takeID: id)
        let processed = try derivative(id, try readManifest(id))
        XCTAssertNotNil(processed.range(of: Data("lightEffect".utf8)), "the file says it has the effect")
        try assertTrailRunsRight(processed)
    }

    @MainActor
    func testRAWJobCarriesNoEffect() async throws {
        let original = try makeLampJPEG()
        let processing = DeferredPhotoProcessing()
        let id = try await processing.enqueueSinglePhoto(
            nativeResult: CaptureResult(kind: .photo, data: original, mode: .photo),
            lutCube: LUTCatalog.identity3D(size: 2), intensity: 0, codec: .raw, backgroundOnly: false,
            metadataSnapshot: nil, storagePolicy: .originalAndProcessed, saveToPhotos: false,
            lightEffect: .starlight(.default))
        defer { removeJobDirectory(id) }
        XCTAssertNil(try readManifest(id)["lightEffect"])
    }

    // MARK: Video cost

    /// Time to draw the effect on one video frame, printed for the device it runs on. This is the Core Image
    /// path as photos use it, drawn into a video pixel buffer; it decides whether video can take the effect live.
    func testVideoFrameCostIsReported() throws {
        let gpu = CameraGPUResources.context(.realtime)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.itur_709))
        for (name, size) in [("1080p", CGSize(width: 1920, height: 1080)), ("4K", CGSize(width: 3840, height: 2160))] {
            var buffer: CVPixelBuffer?
            XCTAssertEqual(CVPixelBufferCreate(nil, Int(size.width), Int(size.height),
                                               kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                               [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer), kCVReturnSuccess)
            var source: CVPixelBuffer?
            XCTAssertEqual(CVPixelBufferCreate(nil, Int(size.width), Int(size.height),
                                               kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                               [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &source), kCVReturnSuccess)
            let target = try XCTUnwrap(buffer), input = try XCTUnwrap(source)
            let canvas = CGRect(origin: .zero, size: size)
            var scene = CIImage(color: CIColor(red: 0.02, green: 0.02, blue: 0.04)).cropped(to: canvas)
            for index in 0..<24 {
                let x = Double(index % 6) / 6 * size.width + 90, y = Double(index / 6) / 4 * size.height + 70
                scene = CIImage(color: CIColor(red: 1, green: 0.9, blue: 0.7))
                    .cropped(to: CGRect(x: x, y: y, width: 14, height: 14)).composited(over: scene)
            }
            gpu.render(scene, to: input, bounds: canvas, colorSpace: space)
            let effects: [(String, CameraLightEffect?)] = [
                ("copy", nil), ("glow", .glow(.default)),
                ("star4", .starlight(.default)),
                ("star8", .starlight(CameraStarlight(points: 8, angleDegrees: 45, length: 0.18, intensity: 0.6)))
            ]
            for (label, effect) in effects {
                var times: [Double] = []
                for _ in 0..<24 {
                    let start = CACurrentMediaTime()
                    let frame = CIImage(cvPixelBuffer: input)
                    let lit = effect?.applyUpright(to: frame, orientation: .up) ?? frame
                    let task = try gpu.startTask(toRender: lit, to: CIRenderDestination(pixelBuffer: target))
                    _ = try task.waitUntilCompleted()
                    times.append((CACurrentMediaTime() - start) * 1_000)
                }
                let steady = times.dropFirst(4).sorted()
                print(String(format: "LIGHTVIDEOCOST %@ %@ median_ms=%.1f worst_ms=%.1f", name, label,
                             steady[steady.count / 2], steady.last ?? 0))
            }
        }
    }

    // MARK: Video renderer (LIGHTVID1114)

    private func makeVideoBuffer(_ size: CGSize) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, Int(size.width), Int(size.height),
                                           kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                           [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer), kCVReturnSuccess)
        let made = try XCTUnwrap(buffer)
        CVBufferSetAttachment(made, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(made, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(made, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        return made
    }

    /// The video renderer draws the trail the way the take is watched: right, up, and right through a turned raster.
    func testVideoRendererDrawsTheTrailAsTheTakeIsWatched() throws {
        let size = CGSize(width: 1920, height: 1080)
        let canvas = CGRect(origin: .zero, size: size)
        let lamp = CGPoint(x: 600, y: 540)
        let input = try makeVideoBuffer(size), output = try makeVideoBuffer(size)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.itur_709))
        let scene = CIImage(color: CIColor(red: 1, green: 1, blue: 1))
            .cropped(to: CGRect(x: lamp.x - 8, y: lamp.y - 8, width: 16, height: 16))
            .composited(over: CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: canvas))
        CameraGPUResources.context(.realtime).render(scene, to: input, bounds: canvas, colorSpace: space)

        // (angle as watched, turn a player applies, where the trail lies in the raster, y up)
        let cases: [(Double, Double, CGPoint)] = [
            (0, 0, CGPoint(x: 150, y: 0)), (90, 0, CGPoint(x: 0, y: 150)),
            (0, 90, CGPoint(x: 0, y: 150)), (180, 0, CGPoint(x: -150, y: 0))
        ]
        for (angle, turn, offset) in cases {
            let glow = CameraLightEffect.glow(CameraLightStreak(angleDegrees: angle, length: 0.5, intensity: 1))
            let renderer = try XCTUnwrap(LiveLightTrailRenderer(effect: glow, displayRotationDegrees: turn))
            XCTAssertTrue(renderer.render(source: input, destination: output), "angle \(angle) turn \(turn)")
            let seen = CIImage(cvPixelBuffer: output)
            let along = try luminance(seen, at: CGPoint(x: lamp.x + offset.x, y: lamp.y + offset.y))
            let against = try luminance(seen, at: CGPoint(x: lamp.x - offset.x, y: lamp.y - offset.y))
            let across = try luminance(seen, at: CGPoint(x: lamp.x + offset.y, y: lamp.y + offset.x))
            XCTAssertGreaterThan(along, 0.03, "trail along angle \(angle) turn \(turn)")
            XCTAssertLessThan(against, 0.01, "no trail behind, angle \(angle) turn \(turn)")
            XCTAssertLessThan(across, 0.01, "no trail across, angle \(angle) turn \(turn)")
            XCTAssertGreaterThan(try luminance(seen, at: lamp), 0.8, "the lamp itself stays")
        }

        // Starlight: four rays at 45 degrees, none straight right.
        let star = try XCTUnwrap(LiveLightTrailRenderer(effect: .starlight(.default), displayRotationDegrees: 0))
        XCTAssertTrue(star.render(source: input, destination: output))
        let seen = CIImage(cvPixelBuffer: output)
        for sign in [(1.0, 1.0), (-1.0, 1.0), (1.0, -1.0), (-1.0, -1.0)] {
            XCTAssertGreaterThan(try luminance(seen, at: CGPoint(x: lamp.x + 30 * sign.0, y: lamp.y + 30 * sign.1)), 0.03)
        }
        XCTAssertLessThan(try luminance(seen, at: CGPoint(x: lamp.x + 60, y: lamp.y)), 0.01)
    }

    /// LIGHT2_1120: the video trail takes the plan's tint like the photo does: same brightness, colour moved to the hue
    /// (hue 0 = blue); with tint 0 the frame is what it was before the field existed.
    func testVideoRendererTintPaintsTheTrailAndZeroTintIsUnchanged() throws {
        let size = CGSize(width: 1920, height: 1080)
        let canvas = CGRect(origin: .zero, size: size)
        let lamp = CGPoint(x: 600, y: 540)
        let input = try makeVideoBuffer(size), plain = try makeVideoBuffer(size), zero = try makeVideoBuffer(size)
        let tinted = try makeVideoBuffer(size)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.itur_709))
        // A warm lamp, so an untinted trail is red-heavy and a blue tint is plainly different.
        let scene = CIImage(color: CIColor(red: 1, green: 0.8, blue: 0.4))
            .cropped(to: CGRect(x: lamp.x - 8, y: lamp.y - 8, width: 16, height: 16))
            .composited(over: CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: canvas))
        CameraGPUResources.context(.realtime).render(scene, to: input, bounds: canvas, colorSpace: space)
        let spot = CGPoint(x: lamp.x + 150, y: lamp.y)

        func draw(_ streak: CameraLightStreak, into buffer: CVPixelBuffer) throws -> CIImage {
            let renderer = try XCTUnwrap(LiveLightTrailRenderer(effect: .glow(streak), displayRotationDegrees: 0))
            XCTAssertTrue(renderer.render(source: input, destination: buffer))
            return CIImage(cvPixelBuffer: buffer)
        }
        let base = try draw(CameraLightStreak(angleDegrees: 0, length: 0.5, intensity: 1), into: plain)
        let off = try draw(CameraLightStreak(angleDegrees: 0, length: 0.5, intensity: 1, tint: 0, hue: 0.7), into: zero)
        let blue = try draw(CameraLightStreak(angleDegrees: 0, length: 0.5, intensity: 1, tint: 1, hue: 0), into: tinted)

        let a = try rgb(base, at: spot), b = try rgb(off, at: spot), c = try rgb(blue, at: spot)
        XCTAssertGreaterThan(max(a.0, a.1, a.2), 0.03, "there is a trail to colour")
        XCTAssertEqual(a.0, b.0, accuracy: 0.0005); XCTAssertEqual(a.1, b.1, accuracy: 0.0005); XCTAssertEqual(a.2, b.2, accuracy: 0.0005)
        XCTAssertGreaterThan(a.0, a.2, "the plain trail keeps the warm lamp's colour")
        XCTAssertGreaterThan(c.2, c.0 + 0.02, "full blue tint paints the trail blue")
        XCTAssertGreaterThan(try luminance(blue, at: lamp), 0.8, "the lamp itself stays")
    }

    /// ENGFILTER1202 (BOKKI Filter asked whether video draws Trails' Colour and Hue): the same Trails setting drawn by the
    /// photo path (`CameraLightStreak.apply`, Core Image) and by the video path (`LiveLightTrailRenderer`, Metal) gives a
    /// trail of the same colour. The two build on different working sizes, so brightness is not compared, only the
    /// colour's direction (each channel over the brightest) a little way along the trail.
    func testVideoTrailColourMatchesThePhotoTrailForTintAndHue() throws {
        let size = CGSize(width: 1920, height: 1080)
        let canvas = CGRect(origin: .zero, size: size)
        let lamp = CGPoint(x: 600, y: 540)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.itur_709))
        // A warm lamp, so the untinted trail and every painted one are plainly different colours.
        let scene = CIImage(color: CIColor(red: 1, green: 0.8, blue: 0.4))
            .cropped(to: CGRect(x: lamp.x - 8, y: lamp.y - 8, width: 16, height: 16))
            .composited(over: CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: canvas))
        let input = try makeVideoBuffer(size)
        CameraGPUResources.context(.realtime).render(scene, to: input, bounds: canvas, colorSpace: space)
        let photoInput = CIImage(cvPixelBuffer: input)
        let spot = CGPoint(x: lamp.x + 120, y: lamp.y)
        func direction(_ c: (Double, Double, Double)) -> [Double] {
            let top = max(c.0, c.1, c.2, 1e-6)
            return [c.0 / top, c.1 / top, c.2 / top]
        }
        // Hue 0 is blue, 1/3 red, 2/3 green, 0.1 violet (0.6, 0, 1), 0.5 yellow (1, 1, 0) (`CameraLightTrailPlan.tintColor`);
        // tint 0 keeps the lamp's own colour, a part tint mixes the two.
        for (tint, hue) in [(0.0, 0.0), (1.0, 0.0), (1.0, 1.0 / 3), (1.0, 2.0 / 3), (1.0, 0.1), (0.6, 0.0), (0.5, 0.5), (0.3, 0.1)] {
            let streak = CameraLightStreak(angleDegrees: 0, length: 0.5, intensity: 1, tint: tint, hue: hue)
            let photo = try rgb(streak.apply(to: photoInput, canvas: canvas), at: spot)
            let renderer = try XCTUnwrap(LiveLightTrailRenderer(effect: .glow(streak), displayRotationDegrees: 0))
            let output = try makeVideoBuffer(size)
            XCTAssertTrue(renderer.render(source: input, destination: output))
            let video = try rgb(CIImage(cvPixelBuffer: output), at: spot)
            XCTAssertGreaterThan(max(photo.0, photo.1, photo.2), 0.02, "photo trail reaches the spot (tint \(tint), hue \(hue))")
            XCTAssertGreaterThan(max(video.0, video.1, video.2), 0.02, "video trail reaches the spot (tint \(tint), hue \(hue))")
            let a = direction(photo), b = direction(video)
            print("ENGFILTER1202 trail tint \(tint) hue \(hue): photo \(a) video \(b)")
            for channel in 0..<3 {
                XCTAssertEqual(a[channel], b[channel], accuracy: 0.1,
                               "channel \(channel) at tint \(tint), hue \(hue): photo \(photo), video \(video)")
            }
        }
    }

    /// Time the video renderer takes per frame, printed for the device it runs on.
    func testVideoRendererCostIsReported() throws {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.itur_709))
        for (name, size) in [("1080p", CGSize(width: 1920, height: 1080)), ("4K", CGSize(width: 3840, height: 2160))] {
            let input = try makeVideoBuffer(size), output = try makeVideoBuffer(size)
            let canvas = CGRect(origin: .zero, size: size)
            var scene = CIImage(color: CIColor(red: 0.02, green: 0.02, blue: 0.04)).cropped(to: canvas)
            for index in 0..<24 {
                let x = Double(index % 6) / 6 * size.width + 90, y = Double(index / 6) / 4 * size.height + 70
                scene = CIImage(color: CIColor(red: 1, green: 0.9, blue: 0.7))
                    .cropped(to: CGRect(x: x, y: y, width: 14, height: 14)).composited(over: scene)
            }
            CameraGPUResources.context(.realtime).render(scene, to: input, bounds: canvas, colorSpace: space)
            let effects: [(String, CameraLightEffect)] = [
                ("glow", .glow(.default)), ("glow_long", .glow(CameraLightStreak(angleDegrees: 30, length: 1.5, intensity: 0.6))),
                ("star4", .starlight(.default)),
                ("star8", .starlight(CameraStarlight(points: 8, angleDegrees: 45, length: 0.6, intensity: 0.6)))
            ]
            for (label, effect) in effects {
                let renderer = try XCTUnwrap(LiveLightTrailRenderer(effect: effect, displayRotationDegrees: 90))
                var times: [Double] = []
                for _ in 0..<40 {
                    let start = CACurrentMediaTime()
                    XCTAssertTrue(renderer.render(source: input, destination: output))
                    times.append((CACurrentMediaTime() - start) * 1_000)
                }
                let steady = times.dropFirst(6).sorted()
                print(String(format: "LIGHTVIDEOCOST metal %@ %@ median_ms=%.2f worst_ms=%.2f", name, label,
                             steady[steady.count / 2], steady.last ?? 0))
            }
        }
    }

    // MARK: Helpers

    private func assertTrailRunsRight(_ data: Data, file: StaticString = #filePath, line: UInt = #line) throws {
        let seen = try XCTUnwrap(CIImage(data: data, options: [.applyOrientationProperty: true]))
        XCTAssertEqual(seen.extent.size, uprightSize, file: file, line: line)
        let o = seen.extent.origin
        let right = try luminance(seen, at: CGPoint(x: o.x + lamp.x + 45, y: o.y + lamp.y))
        let left = try luminance(seen, at: CGPoint(x: o.x + lamp.x - 45, y: o.y + lamp.y))
        let up = try luminance(seen, at: CGPoint(x: o.x + lamp.x, y: o.y + lamp.y + 45))
        XCTAssertGreaterThan(right, 0.08, "trail to the right as seen", file: file, line: line)
        XCTAssertLessThan(left, 0.04, file: file, line: line)
        XCTAssertLessThan(up, 0.04, file: file, line: line)
    }

    /// A JPEG stored sideways (tag 6) whose upright picture is black with one white lamp.
    private func makeLampJPEG() throws -> Data {
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: CGRect(origin: .zero, size: uprightSize))
        let dot = CIImage(color: CIColor(red: 1, green: 1, blue: 1))
            .cropped(to: CGRect(x: lamp.x - 3, y: lamp.y - 3, width: 6, height: 6))
        let upright = dot.composited(over: black).cropped(to: black.extent)
        // Tag 6 shows the raster turned a quarter clockwise, so the raster is the picture turned back.
        let turned = upright.oriented(.left)
        let stored = turned.transformed(by: CGAffineTransform(translationX: -turned.extent.minX, y: -turned.extent.minY))
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let cg = try XCTUnwrap(context.createCGImage(stored, from: stored.extent, format: .RGBA8, colorSpace: space))
        let encoded = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(encoded, UTType.jpeg.identifier as CFString, 1, nil))
        // The tag must be an integer: written as one literal with the quality, Swift makes it 6.0 and ImageIO drops it.
        let options: [CFString: Any] = [kCGImagePropertyOrientation: 6 as Int,
                                        kCGImageDestinationLossyCompressionQuality: 1.0 as Double]
        CGImageDestinationAddImage(destination, cg, options as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let data = encoded as Data
        let check = try XCTUnwrap(CIImage(data: data, options: [.applyOrientationProperty: true]))
        XCTAssertGreaterThan(try luminance(check, at: CGPoint(x: check.extent.minX + lamp.x, y: check.extent.minY + lamp.y)), 0.8,
                             "fixture lamp sits where the test expects it")
        return data
    }

    /// A gentle warm look (red up, blue down) so the look path really runs.
    private func makeWarmLUT() throws -> CubeLUT {
        let size = 9
        var rows: [String] = []
        for b in 0..<size { for g in 0..<size { for r in 0..<size {
            let red = min(1, Double(r) / Double(size - 1) * 1.05)
            rows.append("\(red) \(Double(g) / Double(size - 1)) \(Double(b) / Double(size - 1) * 0.95)")
        } } }
        return try CubeLUTParser().parse("LUT_3D_SIZE \(size)\n" + rows.joined(separator: "\n"),
                                         identifier: "glow1114-warm")
    }

    private func derivative(_ id: String, _ manifest: [String: Any]) throws -> Data {
        let path = try XCTUnwrap((manifest["derivativeFiles"] as? [String: String])?["processed"])
        return try Data(contentsOf: jobDirectory(id).appendingPathComponent(path))
    }

    private func luminance(_ image: CIImage, at point: CGPoint) throws -> Double {
        var pixel = [Float](repeating: 0, count: 4)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.linearSRGB))
        context.render(image, toBitmap: &pixel, rowBytes: 16,
                       bounds: CGRect(x: point.x.rounded(.down), y: point.y.rounded(.down), width: 1, height: 1),
                       format: .RGBAf, colorSpace: space)
        return Double(max(pixel[0], max(pixel[1], pixel[2])))
    }

    private func rgb(_ image: CIImage, at point: CGPoint) throws -> (Double, Double, Double) {
        var pixel = [Float](repeating: 0, count: 4)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.linearSRGB))
        context.render(image, toBitmap: &pixel, rowBytes: 16,
                       bounds: CGRect(x: point.x.rounded(.down), y: point.y.rounded(.down), width: 1, height: 1),
                       format: .RGBAf, colorSpace: space)
        return (Double(pixel[0]), Double(pixel[1]), Double(pixel[2]))
    }

    private func readManifest(_ takeID: String) throws -> [String: Any] {
        let url = try jobDirectory(takeID).appendingPathComponent("manifest.json")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private func jobDirectory(_ takeID: String) throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: false)
        return support.appendingPathComponent("ShotGuide/DeferredPhotos/\(takeID)")
    }

    private func removeJobDirectory(_ takeID: String) {
        guard let directory = try? jobDirectory(takeID) else { return }
        try? FileManager.default.removeItem(at: directory)
    }
}

/// SPEED11130: a Cinema photo's EXIF comment must survive the lossless metadata copy instead of forcing a re-encode.
final class CinemaUserCommentLosslessTests: XCTestCase {
    func testSPEED11130CinemaShutterCommentIsASCIIAndCopiesLosslessly() throws {
        let raw = "BOKKI CAM;Version 27.2;cinemaEffect=cinema_print=0.55;cinema_shutter=180°@1.00;mode=photo"
        let comment = CaptureMetadataSnapshot.asciiUserComment(raw)
        XCTAssertEqual(comment, "BOKKI CAM;Version 27.2;cinemaEffect=cinema_print=0.55;cinema_shutter=180deg@1.00;mode=photo")
        XCTAssertTrue(comment.unicodeScalars.allSatisfy(\.isASCII))
        XCTAssertEqual(CaptureMetadataSnapshot.asciiUserComment("a한b"), "a?b")
        let context = try XCTUnwrap(CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 256,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.7, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        let heic = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(heic, "public.heic" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        var failure: String?
        let copied = EncodedPhotoMetadataWriter.copying(
            heic as Data, updating: [kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: comment]],
            onFailure: { failure = $0 })
        XCTAssertNotNil(copied)
        XCTAssertNil(failure)
        // The unchanged comment is what used to send every Cinema photo to a full re-encode.
        var oldFailure: String?
        _ = EncodedPhotoMetadataWriter.copying(
            heic as Data, updating: [kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: raw]],
            onFailure: { oldFailure = $0 })
        XCTAssertNotNil(oldFailure)
    }

    /// REVIEW1130 S6: the cached EXIF and GPS formatters write what a formatter made per call wrote, also when
    /// several photos are stamped at once.
    func testREVIEW1130CachedMetadataDateFormattersMatchFreshOnesAcrossThreads() {
        func fresh(_ format: String, _ zone: TimeZone) -> DateFormatter {
            let formatter = DateFormatter()
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = zone
            formatter.dateFormat = format
            return formatter
        }
        let utc = TimeZone(secondsFromGMT: 0)!
        let dates = (0..<64).map { Date(timeIntervalSince1970: 1_790_000_000 + Double($0) * 3_601.123456) }
        let exif = dates.map { fresh("yyyy:MM:dd HH:mm:ss", .current).string(from: $0) }
        let gpsTime = dates.map { fresh("HH:mm:ss.SSSSSS", utc).string(from: $0) }
        let gpsDate = dates.map { fresh("yyyy:MM:dd", utc).string(from: $0) }
        let mismatches = NSLock()
        var failures = 0
        DispatchQueue.concurrentPerform(iterations: dates.count * 4) { iteration in
            let index = iteration % dates.count
            let location = CaptureLocationSnapshot(latitude: 37.5, longitude: 127, altitude: nil, horizontalAccuracy: 5,
                                                   verticalAccuracy: nil, timestamp: dates[index])
            let gps = location.imageGPSDictionary
            let matches = CaptureMetadataSnapshot.exifDate(dates[index]) == exif[index]
                && gps[kCGImagePropertyGPSTimeStamp] as? String == gpsTime[index]
                && gps[kCGImagePropertyGPSDateStamp] as? String == gpsDate[index]
            if !matches { mismatches.lock(); failures += 1; mismatches.unlock() }
        }
        XCTAssertEqual(failures, 0)
    }
}
