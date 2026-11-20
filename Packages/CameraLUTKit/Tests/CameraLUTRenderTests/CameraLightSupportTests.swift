import CoreImage
import XCTest
@testable import CameraLUTRender

/// LIGHT1120: the shared helper, the seed generator and the opt-in 48 MP timing.
final class CameraLightSupportTests: XCTestCase {
    func testBrightestPointFindsASingleBrightDot() {
        let canvas = CGRect(x: 0, y: 0, width: 600, height: 400)
        for (x, y) in [(0.2, 0.3), (0.8, 0.7), (0.5, 0.5)] {
            let point = CameraLightPlacement.brightestPoint(in: LightTest.scene(width: 600, height: 400, dots: [(x, y, 4)]), canvas: canvas)
            XCTAssertNotNil(point)
            XCTAssertEqual(point?.x ?? -1, x, accuracy: 0.02)
            XCTAssertEqual(point?.y ?? -1, y, accuracy: 0.02)
        }
        let viaEffects = CameraSunRays.brightestPoint(in: LightTest.scene(width: 600, height: 400, dots: [(0.2, 0.3, 4)]), canvas: canvas)
        XCTAssertEqual(viaEffects?.x ?? -1, 0.2, accuracy: 0.02)
        XCTAssertEqual(CameraLensFlare.brightestPoint(in: LightTest.scene(width: 600, height: 400, dots: [(0.2, 0.3, 4)]), canvas: canvas)?.y ?? -1, 0.3, accuracy: 0.02)
    }

    func testBrightestPointOfADarkPictureIsNil() {
        let canvas = CGRect(x: 0, y: 0, width: 600, height: 400)
        XCTAssertNil(CameraLightPlacement.brightestPoint(in: LightTest.scene(width: 600, height: 400, dots: [], background: 0.3), canvas: canvas))
        XCTAssertNil(CameraLightPlacement.brightestPoint(in: CIImage(color: .white), canvas: .infinite))
    }

    func testBrightestPointWithOffsetCanvas() {
        let canvas = CGRect(x: 100, y: 50, width: 600, height: 400)
        let image = LightTest.scene(width: 600, height: 400, dots: [(0.25, 0.75, 4)]).transformed(by: CGAffineTransform(translationX: 100, y: 50))
        let point = CameraLightPlacement.brightestPoint(in: image, canvas: canvas)
        XCTAssertEqual(point?.x ?? -1, 0.25, accuracy: 0.02)
        XCTAssertEqual(point?.y ?? -1, 0.75, accuracy: 0.02)
    }

    func testRandomIsDeterministic() {
        var a = CameraLightRandom(seed: 12), b = CameraLightRandom(seed: 12), c = CameraLightRandom(seed: 13)
        let first = (0..<5).map { _ in a.next() }
        XCTAssertEqual(first, (0..<5).map { _ in b.next() })
        XCTAssertNotEqual(first, (0..<5).map { _ in c.next() })
        var pinned = CameraLightRandom(seed: 0)
        XCTAssertEqual(pinned.next(), 0xE220_A839_7B1D_CDAF)   // SplitMix64 reference value for seed 0
    }

    /// Opt in with `BOKKI_BENCH=1`: every effect at its range maximum on one 48 MP picture.
    func testFortyEightMegapixelTiming() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BOKKI_BENCH"] == "1", "set BOKKI_BENCH=1 to run")
        let canvas = CGRect(x: 0, y: 0, width: 8064, height: 6048)
        let source = LightTest.scene(width: 8064, height: 6048, dots: [(0.3, 0.3, 40), (0.7, 0.6, 30)], background: 0.2)
        let mask = CIImage(color: CIColor.white).cropped(to: CGRect(x: 0, y: 0, width: 768, height: 576))
        let effects: [(String, (CIImage) -> CIImage)] = [
            ("leak", { CameraLightLeak(edge: 0.5, size: 1.2, hue: 1, intensity: 1, seed: 9).apply(to: $0, canvas: canvas) }),
            ("sunRays", { CameraSunRays(center: nil, length: 1.5, rays: 1, warmth: 1, intensity: 1).apply(to: $0, canvas: canvas) }),
            ("flare", { CameraLensFlare(center: nil, ghosts: 8, spread: 1.5, shape: 1, halo: 1, tint: 1, intensity: 1).apply(to: $0, canvas: canvas) }),
            ("bokeh", { CameraBokeh(size: 0.08, shape: .star, threshold: 0.5, intensity: 1, backgroundBlur: 1).apply(to: $0, canvas: canvas, keep: mask) })
        ]
        for (name, run) in effects {
            let began = ProcessInfo.processInfo.systemUptime
            var data = [UInt8](repeating: 0, count: 8064 * 6048 * 4)
            LightTest.context.render(run(source), toBitmap: &data, rowBytes: 8064 * 4, bounds: canvas, format: .RGBA8, colorSpace: nil)
            let seconds = ProcessInfo.processInfo.systemUptime - began
            print("BENCH light_\(name)_48mp \(String(format: "%.2f", seconds)) s")
            XCTAssertLessThan(seconds, 20, name)
        }
    }
}
