import CoreImage
import XCTest
@testable import CameraLUTRender

/// CINEMA1122: Black Pro-Mist, halation, anamorphic, print and split diopter on stills: what each does, that it
/// stays finite with alpha 1, that its values survive a save, and that its blur stays cheap.
final class CameraCinemaStillEffectTests: XCTestCase {
    override func setUpWithError() throws { try Cinema.requiresGPU() }

    private let w = 480, h = 320

    // MARK: 1 Black Pro-Mist

    func testMistSpreadsHighlightsAndKeepsShadowsExactly() {
        let source = Cinema.discs(w, h, [(240, 160, 14)])
        let out = Cinema.read(CameraBlackProMist(grade: .half, radius: 0.03, threshold: 0.5, intensity: 1).apply(to: source.image, canvas: source.canvas), w, h)
        XCTAssertGreaterThan(out.at(240 + 22, 160).r, source.at(240 + 22, 160).r + 0.03, "light spreads beside the lamp")
        XCTAssertEqual(out.at(8, 8).r, source.at(8, 8).r, accuracy: 0.002, "a shadow with no highlight near it is kept")
        XCTAssertEqual(out.at(240, 160).r, 1, accuracy: 0.01, "the lamp itself is not dimmed")
        let flat = Cinema.flat(w, h, 0.04, 0.04, 0.04)
        let flatOut = Cinema.read(CameraBlackProMist(intensity: 1).apply(to: flat.image, canvas: flat.canvas), w, h)
        XCTAssertLessThan(Cinema.maxDifference(flat, flatOut), 0.002, "a dark flat picture is not lifted")
    }

    func testMistGradesAreOrderedAndHdrIsNotClipped() {
        let source = Cinema.discs(w, h, [(240, 160, 14)])
        func halo(_ grade: CameraBlackProMist.Grade) -> Float {
            Cinema.read(CameraBlackProMist(grade: grade, radius: 0.03, threshold: 0.5, intensity: 1).apply(to: source.image, canvas: source.canvas), w, h).at(240 + 22, 160).r
        }
        XCTAssertLessThan(halo(.eighth), halo(.quarter))
        XCTAssertLessThan(halo(.quarter), halo(.half))
        let hdr = Cinema.flat(w, h, 3, 3, 3)
        let out = Cinema.read(CameraBlackProMist(intensity: 1).apply(to: hdr.image, canvas: hdr.canvas), w, h)
        XCTAssertGreaterThanOrEqual(out.at(100, 100).r, 3, "values above 1 stay")
    }

    func testMistIsCleanOnHostilePixelsAndSerializes() throws {
        let frame = Cinema.hostile(w, h)
        Cinema.assertClean(Cinema.read(CameraBlackProMist(intensity: 1).apply(to: frame.image, canvas: frame.canvas), w, h), "mist")
        let value = CameraBlackProMist(grade: .half, radius: 0.033, threshold: 0.7, intensity: 0.45)
        XCTAssertEqual(try Cinema.roundTrip(value), value)
        XCTAssertEqual(try JSONDecoder().decode(CameraBlackProMist.self, from: Data("{}".utf8)), .off, "a missing key reads as its default")
        XCTAssertEqual(try JSONDecoder().decode(CameraBlackProMist.self, from: Data("{\"grade\":\"nope\"}".utf8)).grade, .quarter, "an unknown grade reads as the default")
        XCTAssertEqual(CameraBlackProMist(radius: .nan, threshold: .infinity, intensity: 7).normalized.intensity, 1)
        XCTAssertTrue(CameraBlackProMist.off.isEmpty)
    }

    // MARK: 2 Halation

    func testHalationDrawsARedOrangeRimAndSparesTheDarkAndTheCore() {
        let source = Cinema.discs(w, h, [(240, 160, 16)])
        let out = Cinema.read(CameraHalation(stock: .kodak2383, threshold: 0.5, radius: 0.025, intensity: 1).apply(to: source.image, canvas: source.canvas), w, h)
        let rim = out.at(240 + 22, 160), was = source.at(240 + 22, 160)
        XCTAssertGreaterThan(rim.r - was.r, rim.g - was.g, "red leads")
        XCTAssertGreaterThan(rim.g - was.g, rim.b - was.b, "then orange")
        XCTAssertGreaterThan(rim.r - was.r, 0.02)
        XCTAssertEqual(out.at(8, 8).r, source.at(8, 8).r, accuracy: 0.002)
        let dark = Cinema.flat(w, h, 0.1, 0.1, 0.1)
        XCTAssertLessThan(Cinema.maxDifference(dark, Cinema.read(CameraHalation(intensity: 1).apply(to: dark.image, canvas: dark.canvas), w, h)), 0.002)
        // The core is not veiled over the lamp: it stays white to the eye.
        XCTAssertGreaterThan(out.at(240, 160).g, 0.97)
    }

    func testHalationStocksDifferAndFinishIsSoftened() {
        let source = Cinema.discs(w, h, [(240, 160, 16)])
        func rim(_ stock: CameraHalation.Stock) -> (r: Float, b: Float) {
            let o = Cinema.read(CameraHalation(stock: stock, threshold: 0.5, radius: 0.025, intensity: 1).apply(to: source.image, canvas: source.canvas), w, h).at(240 + 22, 160)
            return (o.r, o.b)
        }
        let kodak = rim(.kodak2383), cine = rim(.cineStill800T)
        XCTAssertNotEqual(kodak.r, cine.r)
        XCTAssertLessThan(cine.b, kodak.b + 0.0001, "800T is the redder rim")
        let finish = CameraLUTFinish(halation: 0.8)
        XCTAssertEqual(finish.softened(halationBy: CameraHalation(intensity: 1).finishHalationFactor).halation, 0.2, accuracy: 1e-9)
        XCTAssertEqual(finish.softened(halationBy: CameraHalation.off.finishHalationFactor).halation, 0.8, accuracy: 1e-9)
        XCTAssertEqual(finish.softened(halationBy: .nan).halation, 0.8, accuracy: 1e-9)
    }

    func testHalationIsCleanOnHostilePixelsAndSerializes() throws {
        let frame = Cinema.hostile(w, h)
        Cinema.assertClean(Cinema.read(CameraHalation(intensity: 1).apply(to: frame.image, canvas: frame.canvas), w, h), "halation")
        let value = CameraHalation(stock: .cineStill800T, threshold: 0.4, radius: 0.03, intensity: 0.7)
        XCTAssertEqual(try Cinema.roundTrip(value), value)
        let hdr = Cinema.flat(w, h, 4, 4, 4)
        XCTAssertGreaterThanOrEqual(Cinema.read(CameraHalation(intensity: 1).apply(to: hdr.image, canvas: hdr.canvas), w, h).at(50, 50).r, 3.9)
    }

    // MARK: 3 Anamorphic

    func testAnamorphicStreaksSidewaysAndFringesTheEdges() {
        let source = Cinema.discs(w, h, [(240, 160, 8)])
        let lens = CameraAnamorphic(intensity: 1, streakLength: 0.5, streakTint: -1, edgeDistortion: 0, chromaticAberration: 0, ovalSqueeze: 1)
        let out = Cinema.read(lens.apply(to: source.image, canvas: source.canvas), w, h)
        XCTAssertGreaterThan(out.at(240 + 60, 160).b - source.at(240 + 60, 160).b, 0.02, "a streak beside the light")
        XCTAssertGreaterThan(out.at(240 + 60, 160).b, out.at(240, 160 + 60).b + 0.02, "sideways more than up and down")
        XCTAssertGreaterThan(out.at(240 + 60, 160).b, out.at(240 + 60, 160).r, "blue")
        // Fringing: a white bar near a corner gets its red and blue edges apart; the centre does not.
        let bar = Cinema.Frame(width: w, height: h) { x, _ in (x >= 440 && x < 460) || (x >= 230 && x < 250) ? (1, 1, 1) : (0.02, 0.02, 0.02) }
        let fringe = CameraAnamorphic(intensity: 1, streakLength: 0, edgeDistortion: 0, chromaticAberration: 1, ovalSqueeze: 1)
        let f = Cinema.read(fringe.apply(to: bar.image, canvas: bar.canvas), w, h)
        let edge = (0..<12).map { abs(f.at(430 + $0, 160).r - f.at(430 + $0, 160).b) }.max() ?? 0
        let middle = (0..<12).map { abs(f.at(222 + $0, 160).r - f.at(222 + $0, 160).b) }.max() ?? 0
        XCTAssertGreaterThan(edge, 0.05)
        XCTAssertLessThan(middle, edge / 3)
    }

    func testAnamorphicOvalLightsAreTallAndScopeCropsOrGuides() {
        let source = Cinema.discs(w, h, [(240, 160, 6)])
        let oval = CameraAnamorphic(intensity: 1, streakLength: 0, edgeDistortion: 0, chromaticAberration: 0, ovalSqueeze: 2)
        let o = Cinema.read(oval.apply(to: source.image, canvas: source.canvas), w, h)
        XCTAssertGreaterThan(o.at(240, 160 + 18).r, o.at(240 + 18, 160).r, "the halo is taller than wide")
        let crop = CameraAnamorphic(intensity: 0, scope: .crop)
        let cropped = crop.apply(to: source.image, canvas: source.canvas)
        XCTAssertEqual(cropped.extent.width, 480)
        XCTAssertEqual(Double(cropped.extent.height), (480 / 2.39).rounded(.down), accuracy: 1)
        let flatFrame = Cinema.flat(w, h, 0.5, 0.5, 0.5)
        let guide = Cinema.read(CameraAnamorphic(intensity: 0, scope: .guide).apply(to: flatFrame.image, canvas: flatFrame.canvas), w, h)
        XCTAssertLessThan(guide.at(240, 4).r, 0.1, "bar")
        XCTAssertEqual(guide.at(240, 160).r, 0.5, accuracy: 0.002, "the scope band keeps the picture")
        XCTAssertNil(CameraAnamorphic(scope: .crop).cropRect(for: CGRect(x: 0, y: 0, width: 1000, height: 400)), "already wider than scope")
    }

    func testAnamorphicIsCleanOnHostilePixelsAndSerializes() throws {
        let frame = Cinema.hostile(w, h)
        Cinema.assertClean(Cinema.read(CameraAnamorphic(intensity: 1, scope: .guide).apply(to: frame.image, canvas: frame.canvas), w, h), "anamorphic")
        let value = CameraAnamorphic(intensity: 0.7, streakLength: 0.4, streakTint: 0.5, edgeDistortion: 0.3, chromaticAberration: 0.2, ovalSqueeze: 1.8, scope: .crop)
        XCTAssertEqual(try Cinema.roundTrip(value), value)
        XCTAssertEqual(try JSONDecoder().decode(CameraAnamorphic.self, from: Data("{\"scope\":\"bogus\"}".utf8)).scope, .off)
    }

    // MARK: 6 Kodak 2383 print and bleach bypass

    func testPrintCurveSplitToneAndBleach() {
        let ramp = Cinema.Frame(width: 16, height: 8) { x, _ in [(0.25, 0.25, 0.25), (0.5, 0.5, 0.5), (0.75, 0.75, 0.75), (0.1, 0.1, 0.1)][x / 4] }
        let curve = Cinema.read(CameraCinemaPrint(intensity: 1, splitTone: 0, bleachBypass: 0).apply(to: ramp.image, canvas: ramp.canvas), 16, 8)
        XCTAssertLessThan(curve.at(1, 1).r, 0.25 - 0.02, "toe")
        XCTAssertEqual(curve.at(5, 1).r, 0.5, accuracy: 0.01, "the middle stays")
        XCTAssertGreaterThan(curve.at(9, 1).r, 0.75 + 0.02, "shoulder")
        let split = Cinema.read(CameraCinemaPrint(intensity: 1, splitTone: 1, bleachBypass: 0).apply(to: ramp.image, canvas: ramp.canvas), 16, 8)
        XCTAssertGreaterThan(split.at(13, 1).b, split.at(13, 1).r, "teal shadows")
        XCTAssertGreaterThan(split.at(9, 1).r, split.at(9, 1).b, "amber lights")
        let red = Cinema.flat(8, 8, 0.8, 0.2, 0.2)
        let bleached = Cinema.read(CameraCinemaPrint(intensity: 0, splitTone: 0, bleachBypass: 1).apply(to: red.image, canvas: red.canvas), 8, 8).at(4, 4)
        XCTAssertLessThan(bleached.r - bleached.b, 0.6 - 0.1, "colour is taken out")
        let none = Cinema.read(CameraCinemaPrint(intensity: 0, splitTone: 1, bleachBypass: 0).apply(to: red.image, canvas: red.canvas), 8, 8)
        XCTAssertLessThan(Cinema.maxDifference(none, red), 0.002, "off is off (original preserved)")
    }

    func testPrintKeepsHdrAndIsCleanAndSerializes() throws {
        let hdr = Cinema.flat(16, 16, 2.5, 2.5, 2.5)
        XCTAssertGreaterThanOrEqual(Cinema.read(CameraCinemaPrint(intensity: 1, splitTone: 0, bleachBypass: 0).apply(to: hdr.image, canvas: hdr.canvas), 16, 16).at(3, 3).r, 2.4)
        let frame = Cinema.hostile(w, h)
        Cinema.assertClean(Cinema.read(CameraCinemaPrint(intensity: 1, splitTone: 1, bleachBypass: 1).apply(to: frame.image, canvas: frame.canvas), w, h), "print")
        let value = CameraCinemaPrint(intensity: 0.4, splitTone: 0.3, bleachBypass: 0.9)
        XCTAssertEqual(try Cinema.roundTrip(value), value)
    }

    // MARK: 7 Split diopter

    func testDiopterKeepsOneSideSharpAndBlursTheOther() {
        let stripes = Cinema.Frame(width: w, height: h) { x, _ in x % 2 == 0 ? (0.9, 0.9, 0.9) : (0.1, 0.1, 0.1) }
        let out = Cinema.read(CameraSplitDiopter(intensity: 1, angleDegrees: 0, position: 0.5, feather: 0.1, radius: 0.02, blurredSide: .far).apply(to: stripes.image, canvas: stripes.canvas), w, h)
        func contrast(_ f: Cinema.Frame, _ x: Int) -> Float { abs(f.at(x, 100).r - f.at(x + 1, 100).r) }
        XCTAssertEqual(contrast(out, 20), 0.8, accuracy: 0.001, "the near side is untouched")
        XCTAssertLessThan(contrast(out, 440), 0.15, "the far side is out of focus")
        let near = Cinema.read(CameraSplitDiopter(intensity: 1, angleDegrees: 0, position: 0.5, feather: 0.1, radius: 0.02, blurredSide: .near).apply(to: stripes.image, canvas: stripes.canvas), w, h)
        XCTAssertLessThan(contrast(near, 20), 0.15)
        XCTAssertEqual(contrast(near, 440), 0.8, accuracy: 0.001)
        // Turned a quarter, the line is horizontal.
        let rows = Cinema.Frame(width: w, height: h) { _, y in y % 2 == 0 ? (0.9, 0.9, 0.9) : (0.1, 0.1, 0.1) }
        let r = Cinema.read(CameraSplitDiopter(intensity: 1, angleDegrees: 90, position: 0.5, feather: 0.1, radius: 0.02, blurredSide: .far).apply(to: rows.image, canvas: rows.canvas), w, h)
        XCTAssertEqual(abs(r.at(100, 20).r - r.at(100, 21).r), 0.8, accuracy: 0.001)
        XCTAssertLessThan(abs(r.at(100, 300).r - r.at(100, 301).r), 0.15)
    }

    func testDiopterFeatherIsGradualAndPositionMovesTheLine() {
        let stripes = Cinema.Frame(width: w, height: h) { x, _ in x % 2 == 0 ? (0.9, 0.9, 0.9) : (0.1, 0.1, 0.1) }
        let value = CameraSplitDiopter(intensity: 1, angleDegrees: 0, position: 0.5, feather: 0.3, radius: 0.02, blurredSide: .far)
        let out = Cinema.read(value.apply(to: stripes.image, canvas: stripes.canvas), w, h)
        func contrast(_ x: Int) -> Float { abs(out.at(x, 100).r - out.at(x + 1, 100).r) }
        XCTAssertGreaterThan(contrast(200), contrast(240) - 0.0001, "contrast falls across the band")
        XCTAssertGreaterThan(contrast(240), contrast(280) - 0.0001)
        var moved = value; moved.position = 0.9
        let m = Cinema.read(moved.apply(to: stripes.image, canvas: stripes.canvas), w, h)
        XCTAssertEqual(abs(m.at(300, 100).r - m.at(301, 100).r), 0.8, accuracy: 0.001, "the sharp side is wider now")
    }

    func testDiopterIsCleanOnHostilePixelsAndSerializes() throws {
        let frame = Cinema.hostile(w, h)
        Cinema.assertClean(Cinema.read(CameraSplitDiopter(intensity: 1, angleDegrees: 30).apply(to: frame.image, canvas: frame.canvas), w, h), "diopter")
        let value = CameraSplitDiopter(intensity: 0.6, angleDegrees: -35, position: 0.3, feather: 0.2, radius: 0.03, blurredSide: .near)
        XCTAssertEqual(try Cinema.roundTrip(value), value)
        XCTAssertEqual(CameraSplitDiopter(angleDegrees: 900, position: -4).normalized.angleDegrees, 90)
    }
}
