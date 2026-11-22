import CoreImage
import XCTest
@testable import CameraLUTRender

/// CINEMA1122: step printing and shutter angle, the two effects that need the frames before.
final class CameraCinemaTemporalTests: XCTestCase {
    override func setUpWithError() throws { try Cinema.requiresGPU() }

    private let w = 480, h = 270

    // MARK: 4 Step printing

    func testStepPrintingLeavesAFadingLightTrailOfEarlierFrames() {
        let stack = CameraCinemaStack(stepPrinting: CameraStepPrinting(trailFrames: 3, intensity: 0.8, holdFrames: 1, blend: 0))
        let processor = CameraCinemaProcessor(temporal: true)
        let a = Cinema.discs(w, h, [(100, 135, 10)]), b = Cinema.discs(w, h, [(200, 135, 10)]), c = Cinema.discs(w, h, [(300, 135, 10)])
        _ = processor.process(a.image, canvas: a.canvas, stack: stack)
        _ = processor.process(b.image, canvas: b.canvas, stack: stack)
        let out = Cinema.read(processor.process(c.image, canvas: c.canvas, stack: stack), w, h)
        XCTAssertEqual(out.at(300, 135).r, 1, accuracy: 0.01, "the live frame stays")
        XCTAssertEqual(out.at(200, 135).r, 0.8, accuracy: 0.03, "the frame before: the first trail weight")
        XCTAssertEqual(out.at(100, 135).r, 0.8 * Float(CameraStepPrinting.decay), accuracy: 0.03, "two back: fainter")
        XCTAssertEqual(out.at(20, 20).r, 0.02, accuracy: 0.002, "the dark stays dark")
        XCTAssertEqual(processor.lastReport.steps, ["stepPrinting"])
    }

    func testStepPrintingHoldsFramesAndTrailCountIsHonoured() {
        var step = CameraStepPrinting(trailFrames: 2, intensity: 0.8, holdFrames: 2, blend: 0)
        var stack = CameraCinemaStack(stepPrinting: step)
        let processor = CameraCinemaProcessor(temporal: true)
        let frames = (0..<8).map { Cinema.discs(w, h, [(Double(30 + $0 * 55), 135, 10)]) }
        var outs: [Cinema.Frame] = []
        for frame in frames { outs.append(Cinema.read(processor.process(frame.image, canvas: frame.canvas, stack: stack), w, h)) }
        // Frame 1 is held from frame 0: its own dot (at x=85) is not drawn, frame 0's is.
        XCTAssertEqual(outs[1].at(30, 135).r, 1, accuracy: 0.01)
        XCTAssertLessThan(outs[1].at(85, 135).r, 0.1, "hold: the new frame is not printed yet")
        // Prints are frames 0, 2, 4, 6. Frame 7 holds print 6 and has two earlier prints (4 and 2) as trails; print 0 is gone.
        XCTAssertEqual(outs[7].at(30 + 6 * 55, 135).r, 1, accuracy: 0.01)
        XCTAssertEqual(outs[7].at(30 + 4 * 55, 135).r, 0.8, accuracy: 0.03, "first trail")
        XCTAssertEqual(outs[7].at(30 + 2 * 55, 135).r, 0.8 * Float(CameraStepPrinting.decay), accuracy: 0.03, "second trail")
        XCTAssertLessThan(outs[7].at(30, 135).r, 0.1, "older than the trail count: gone")
        // The recording is never cut: every frame came out at full size.
        XCTAssertTrue(outs.allSatisfy { $0.width == w && $0.height == h })
        step.trailFrames = 99
        stack.stepPrinting = step
        XCTAssertEqual(stack.normalized.stepPrinting.trailFrames, 6)
    }

    func testStepPrintingAStillIsUntouchedAndSkippedUnderHeat() {
        let stack = CameraCinemaStack(stepPrinting: CameraStepPrinting(trailFrames: 3, intensity: 1, holdFrames: 2, blend: 0.5))
        let a = Cinema.discs(w, h, [(100, 135, 10)])
        let still = stack.apply(to: a.image, canvas: a.canvas)
        XCTAssertEqual(Cinema.maxDifference(Cinema.read(still, w, h), a), 0, accuracy: 0.002)
        let hot = CameraCinemaProcessor(temporal: true, load: .reduced)
        let out = Cinema.read(hot.process(a.image, canvas: a.canvas, stack: stack), w, h)
        XCTAssertEqual(Cinema.maxDifference(out, a), 0, accuracy: 0.002, "a hot phone skips it but still returns the frame")
        XCTAssertEqual(hot.lastReport.steps, [])
    }

    func testStepPrintingIsCleanAndSerializes() throws {
        let processor = CameraCinemaProcessor(temporal: true)
        let stack = CameraCinemaStack(stepPrinting: CameraStepPrinting(trailFrames: 6, intensity: 1, holdFrames: 3, blend: 1))
        let frame = Cinema.hostile(w, h)
        for _ in 0..<4 { Cinema.assertClean(Cinema.read(processor.process(frame.image, canvas: frame.canvas, stack: stack), w, h), "step") }
        let value = CameraStepPrinting(trailFrames: 5, intensity: 0.55, holdFrames: 3, blend: 0.4)
        XCTAssertEqual(try Cinema.roundTrip(value), value)
        XCTAssertEqual(CameraStepPrinting(trailFrames: 0, intensity: .nan, holdFrames: -3, blend: 9).normalized.trailFrames, 2)
        XCTAssertEqual(CameraStepPrinting(trailFrames: 3, intensity: .nan, holdFrames: -3, blend: 9).normalized.holdFrames, 1)
    }

    // MARK: 5 Shutter angle

    /// A soft bright disc that moves by `shift` pixels: the kind of picture optical flow can follow.
    private func blob(centre x: Double) -> Cinema.Frame {
        Cinema.Frame(width: w, height: h) { px, py in
            let d = hypot(Double(px) - x, Double(py) - 135)
            let v = Float(0.05 + 0.85 * max(0, min(1, (60 - d) / 16)))
            return (v, v, v)
        }
    }

    func testShutterAngleBlursAlongTheMotionAndLeavesAStillSceneAlone() {
        func run(_ angle: CameraShutterAngle.Angle, from: Double, to: Double) -> (Cinema.Frame, Cinema.Frame) {
            let stack = CameraCinemaStack(shutterAngle: CameraShutterAngle(angle: angle, intensity: 1, maxBlur: 0.05))
            let processor = CameraCinemaProcessor(temporal: true)
            autoreleasepool { _ = processor.process(blob(centre: from).image, canvas: CGRect(x: 0, y: 0, width: w, height: h), stack: stack) }
            let current = blob(centre: to)
            return (current, autoreleasepool { Cinema.read(processor.process(current.image, canvas: current.canvas, stack: stack), w, h) })
        }
        let (still, stillOut) = run(.degrees360, from: 240, to: 240)
        XCTAssertEqual(Cinema.maxDifference(still, stillOut), 0, accuracy: 0.003, "no motion, no blur")
        let (moving, full) = run(.degrees360, from: 232, to: 240)
        // Along the motion (x) the disc's side edges are smeared; its top and bottom edges, which run with the motion, are not.
        func patch(_ f: Cinema.Frame, xs: ClosedRange<Int>, ys: ClosedRange<Int>) -> Float {
            var total: Float = 0
            for y in ys { for x in xs { total += abs(f.at(x, y).r - moving.at(x, y).r) } }
            return total
        }
        let side = patch(full, xs: 280...310, ys: 125...145), top = patch(full, xs: 230...250, ys: 65...95)
        XCTAssertGreaterThan(side, 1.0, "blur along the motion")
        XCTAssertLessThan(top, side / 4, "none across it")
        let (_, eighth) = run(.degrees45, from: 232, to: 240)
        let (_, half) = run(.degrees180, from: 232, to: 240)
        func change(_ f: Cinema.Frame) -> Float { patch(f, xs: 280...310, ys: 125...145) }
        // 45° of an 8 px move is a 1 px blur on a soft edge: too small to see, so only the order is asserted for it.
        XCTAssertGreaterThan(change(half), 0.05, "180° draws a visible blur")
        XCTAssertLessThanOrEqual(change(eighth), change(half))
        XCTAssertLessThan(change(half), change(full))
    }

    func testShutterAngleIsCleanKeepsHdrAndSerializes() throws {
        let stack = CameraCinemaStack(shutterAngle: CameraShutterAngle(angle: .degrees360, intensity: 1, maxBlur: 0.08))
        let processor = CameraCinemaProcessor(temporal: true)
        let frame = Cinema.hostile(w, h)
        // The first frame has no earlier one, so it passes as it came; from the second on the blur is drawn.
        _ = processor.process(frame.image, canvas: frame.canvas, stack: stack)
        for _ in 0..<3 { Cinema.assertClean(Cinema.read(processor.process(frame.image, canvas: frame.canvas, stack: stack), w, h), "shutter") }
        let hdr = Cinema.flat(w, h, 3, 3, 3)
        _ = processor.process(hdr.image, canvas: hdr.canvas, stack: stack)
        XCTAssertGreaterThanOrEqual(Cinema.read(processor.process(hdr.image, canvas: hdr.canvas, stack: stack), w, h).at(100, 100).r, 2.99)
        let value = CameraShutterAngle(angle: .degrees45, intensity: 0.7, maxBlur: 0.02)
        XCTAssertEqual(try Cinema.roundTrip(value), value)
        XCTAssertEqual(CameraShutterAngle.Angle.degrees180.fraction, 0.5)
        XCTAssertEqual(CameraShutterAngle.Angle.degrees45.fraction, 0.125, accuracy: 1e-9)
        XCTAssertTrue(CameraShutterAngle.off.isEmpty)
    }
}
