import CoreGraphics
import CoreImage
import XCTest
@testable import CameraMediaProcessing
import CameraLUTRender

/// CINEMA1122: a capture that carries cinema techniques, alone or with Glow or Starlight.
final class CameraLightEffectCinemaTests: XCTestCase {
    private let stack = CameraCinemaStack(print: CameraCinemaPrint(intensity: 1, splitTone: 0, bleachBypass: 0))

    func testCombinedKeepsLightAndCinemaTogetherAndDropsAnEmptyStack() {
        XCTAssertNil(CameraLightEffect.combined(nil, cinema: nil))
        XCTAssertNil(CameraLightEffect.combined(nil, cinema: CameraCinemaStack()), "an empty stack draws nothing")
        let glow = CameraLightEffect.glow(CameraLightStreak(angleDegrees: 30, length: 0.4, intensity: 0.5))
        XCTAssertEqual(CameraLightEffect.combined(glow, cinema: CameraCinemaStack()), glow)
        XCTAssertEqual(CameraLightEffect.combined(nil, cinema: stack), .cinema(stack))
        let both = CameraLightEffect.combined(glow, cinema: stack)
        XCTAssertEqual(both?.mode, .glow)
        XCTAssertEqual(both?.cinemaStack, stack)
        XCTAssertEqual(both?.lightOnly, glow)
        XCTAssertEqual(CameraLightEffect.combined(both, cinema: nil), both, "the light effect keeps its place")
        XCTAssertEqual(CameraLightEffect.cinema(stack).mode, .off)
        XCTAssertNil(CameraLightEffect.cinema(stack).trailPlan, "the trail renderer does not draw cinema techniques")
    }

    func testCodableRoundTripAndMetadata() throws {
        let star = CameraLightEffect.starlightCinema(CameraStarlight(points: 6, angleDegrees: 0, length: 0.4, intensity: 0.5),
                                                    CameraCinemaPreset.neoNoir.stack)
        XCTAssertEqual(try JSONDecoder().decode(CameraLightEffect.self, from: JSONEncoder().encode(star)), star)
        XCTAssertEqual(star.metadataFields["lightEffect"], "starlight")
        XCTAssertNotNil(star.metadataFields["cinemaEffect"])
        let only = CameraLightEffect.cinema(CameraCinemaPreset.neoNoir.stack)
        XCTAssertNil(only.metadataFields["lightEffect"], "no light effect is named when there is none")
        XCTAssertTrue(only.metadataFields["cinemaEffect"]?.contains("cinema_print=") == true)
        // A value saved before cinema existed still reads.
        let old = CameraLightEffect.glow(CameraLightStreak.default)
        XCTAssertEqual(try JSONDecoder().decode(CameraLightEffect.self, from: JSONEncoder().encode(old)), old)
    }

    func testASkippedCinemaFrameIsNotWrittenIntoTheMetadata() {
        let star = CameraLightEffect.starlightCinema(CameraStarlight(points: 6, angleDegrees: 0, length: 0.4, intensity: 0.5), stack)
        XCTAssertNotNil(star.metadataFields(cinemaDrawn: true)["cinemaEffect"])
        XCTAssertNil(star.metadataFields(cinemaDrawn: false)["cinemaEffect"])
        XCTAssertEqual(star.metadataFields(cinemaDrawn: false)["lightEffect"], "starlight")
        XCTAssertFalse(CameraLightEffect.cinemaDrawn([]))
        XCTAssertFalse(CameraLightEffect.cinemaDrawn([CameraCinemaReport(skipped: "pool")]))
        XCTAssertTrue(CameraLightEffect.cinemaDrawn([CameraCinemaReport(steps: ["print"])]))
    }

    func testCinemaIsDrawnAfterTheLightAndAScopeCropIsNotDrawnHere() throws {
        try XCTSkipIf(!CameraCinemaProcessor.stills.isAvailable, "no Metal device")
        let canvas = CGRect(x: 0, y: 0, width: 64, height: 48)
        let grey = CIImage(color: CIColor(red: 0.25, green: 0.25, blue: 0.25)).cropped(to: canvas)
        let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        func red(_ image: CIImage) -> Float {
            var pixel = [Float](repeating: 0, count: 4)
            context.render(image, toBitmap: &pixel, rowBytes: 16, bounds: CGRect(x: 10, y: 10, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
            return pixel[0]
        }
        let drawn = CameraLightEffect.cinema(stack).applyUpright(to: grey, orientation: .up)
        XCTAssertLessThan(red(drawn), 0.25 - 0.02, "the 2383 curve darkens the toe")
        var crop = stack
        crop.anamorphic.scope = .crop
        let kept = CameraLightEffect.cinema(crop).apply(to: grey, canvas: canvas)
        XCTAssertEqual(kept.extent, canvas, "the pixel grid is kept")
        XCTAssertEqual(CameraLightEffect.cinema(stack).applyUpright(to: grey, orientation: .right).extent.size, CGSize(width: 64, height: 48))
    }
}
