import CoreImage
import XCTest
@testable import CameraLUTRender

/// RELFIX1123: the reduced path of `CameraCinemaProcessor`: the blur, glow, lens and time layers run on a reduced
/// copy, the print and the picture's own detail stay at full size. Takes use it above `spatialLongEdge`, stills above
/// `CameraCinemaGPU.maximumPixels` (24 and 48 MP).
final class CameraCinemaReducedPathTests: XCTestCase {
    private let w = 960, h = 540

    /// A one-pixel checkerboard (detail no reduced copy can hold) with a lamp.
    private func detailed(lamp: (Double, Double, Double)? = (700, 270, 18)) -> Cinema.Frame {
        Cinema.Frame(width: w, height: h) { x, y in
            if let lamp, hypot(Double(x) + 0.5 - lamp.0, Double(y) + 0.5 - lamp.1) <= lamp.2 { return (1, 1, 1) }
            let v: Float = (x + y) % 2 == 0 ? 0.30 : 0.42
            return (v, v, v)
        }
    }

    /// A picture with nothing finer than the reduced copy holds: a slow gradient and a soft lamp.
    private func smooth() -> Cinema.Frame {
        Cinema.Frame(width: w, height: h) { x, y in
            let d = hypot(Double(x) - 640, Double(y) - 250)
            let lamp = Float(1.2 * exp(-d * d / (2 * 40 * 40)))
            return (0.1 + 0.3 * Float(x) / Float(w) + lamp, 0.15 + 0.2 * Float(y) / Float(h) + lamp, 0.2 + lamp)
        }
    }

    private func reduced(edge: Double = 320, temporal: Bool = false) -> CameraCinemaProcessor {
        let processor = CameraCinemaProcessor(temporal: temporal)
        processor.spatialLongEdge = edge
        return processor
    }

    /// Largest checkerboard step between neighbours in a row band (how much one-pixel detail is left).
    private func detail(_ frame: Cinema.Frame, xs: Range<Int>, y: Int) -> Float {
        xs.dropLast().map { abs(frame.at($0, y).g - frame.at($0 + 1, y).g) }.max() ?? 0
    }

    // MARK: Pure parts

    func testStagesSplitIntoColourAtFullSizeAndLayersOnTheCopy() {
        XCTAssertEqual(CameraCinemaStep.allCases.filter(\.isColour), [.print])
        XCTAssertEqual(CameraCinemaStep.allCases.filter(\.replacesPicture), [.shutterAngle, .stepPrinting, .splitDiopter])
        // The keep weight is taken after the last replacing step: the light layers must all come after it.
        let order = CameraCinemaStep.allCases
        let lastReplacing = order.lastIndex(where: \.replacesPicture)!
        for step in [CameraCinemaStep.anamorphic, .blackProMist, .halation, .print] {
            XCTAssertGreaterThan(order.firstIndex(of: step)!, lastReplacing, "\(step) runs after the replacing steps")
        }
        let every = CameraCinemaStack(blackProMist: CameraBlackProMist(intensity: 1), halation: CameraHalation(intensity: 1),
                                      anamorphic: CameraAnamorphic(intensity: 1), stepPrinting: CameraStepPrinting(intensity: 1),
                                      shutterAngle: CameraShutterAngle(intensity: 1), print: CameraCinemaPrint(intensity: 1),
                                      splitDiopter: CameraSplitDiopter(intensity: 1))
        XCTAssertEqual(every.plan(load: .full, temporal: true), order, "plan order is the case order")
    }

    func testLayerSizeFollowsTheTakeEdgeAndBoundsLargeStills() {
        func size(_ width: Int, _ height: Int, _ edge: Double?) -> [Int]? {
            CameraCinemaProcessor.layerSize(width: width, height: height, requestedLongEdge: edge,
                                            pixelLimit: CameraCinemaGPU.maximumPixels,
                                            largePictureLongEdge: CameraCinemaProcessor.largeStillLongEdge).map { [$0.width, $0.height] }
        }
        XCTAssertEqual(size(3840, 2160, 1440), [1440, 810], "4K take")
        XCTAssertEqual(size(2160, 3840, 1440), [810, 1440], "upright 4K take")
        XCTAssertEqual(size(1920, 1080, 1440), [1440, 810], "1080p take")
        XCTAssertNil(size(1280, 720, 1440), "a take at or below the edge runs at its own size")
        XCTAssertNil(size(4032, 3024, nil), "a 12 MP still runs at its own size, as before")
        XCTAssertEqual(size(8064, 6048, nil), [4032, 3024], "48 MP still")
        XCTAssertEqual(size(6048, 8064, nil), [3024, 4032], "upright 48 MP still")
        XCTAssertEqual(size(6000, 4000, nil), [4032, 2688], "24 MP still")
        XCTAssertEqual(size(8064, 6048, 1440), [1440, 1080], "the smaller edge wins")
        XCTAssertNil(size(3840, 2160, .nan))
        for edge in [1440.0, nil] {
            if let s = size(16384, 2000, edge) { XCTAssertLessThanOrEqual(s[0] * s[1], CameraCinemaGPU.maximumPixels) }
        }
    }

    // MARK: GPU

    func testLightLayersKeepTheFullSizeDetailAndStillAddTheGlow() throws {
        try Cinema.requiresGPU()
        let source = detailed()
        let stack = CameraCinemaStack(blackProMist: CameraBlackProMist(grade: .half, radius: 0.03, threshold: 0.5, intensity: 1),
                                      halation: CameraHalation(threshold: 0.5, intensity: 1))
        let processor = reduced()
        let out = Cinema.read(processor.process(source.image, canvas: source.canvas, stack: stack), w, h)
        XCTAssertNil(processor.lastReport.skipped)
        XCTAssertEqual(processor.lastReport.layerLongEdge, 320)
        Cinema.assertClean(out, "reduced light layers")
        XCTAssertEqual(detail(out, xs: 20..<200, y: 60), detail(source, xs: 20..<200, y: 60), accuracy: 0.01,
                       "one-pixel detail far from the lamp is kept")
        XCTAssertGreaterThan(detail(out, xs: 730..<760, y: 270), 0.08, "detail is kept beside the lamp as well")
        let full = Cinema.read(CameraCinemaProcessor(temporal: false).process(source.image, canvas: source.canvas, stack: stack), w, h)
        let near = (out.at(735, 270).g + out.at(736, 270).g) / 2, nearFull = (full.at(735, 270).g + full.at(736, 270).g) / 2
        XCTAssertGreaterThan(near, (source.at(735, 270).g + source.at(736, 270).g) / 2 + 0.03, "the glow is added")
        XCTAssertEqual(near, nearFull, accuracy: 0.06, "as much glow as the full-size chain draws")
    }

    func testPrintRunsAtFullSizeAndMatchesTheFullSizeChain() throws {
        try Cinema.requiresGPU()
        let source = detailed()
        let stack = CameraCinemaStack(print: CameraCinemaPrint(intensity: 1, splitTone: 0.8, bleachBypass: 0.6))
        let processor = reduced()
        let out = Cinema.read(processor.process(source.image, canvas: source.canvas, stack: stack), w, h)
        // NEXT1128: stills with only colour steps take the composite too; a take's processor runs the one-pass chain.
        let chain = CameraCinemaProcessor(temporal: true)
        let full = Cinema.read(chain.process(source.image, canvas: source.canvas, stack: stack), w, h)
        let still = CameraCinemaProcessor(temporal: false)
        let direct = Cinema.read(still.process(source.image, canvas: source.canvas, stack: stack), w, h)
        XCTAssertNil(processor.lastReport.skipped)
        XCTAssertNil(chain.lastReport.skipped)
        XCTAssertNil(still.lastReport.skipped)
        XCTAssertNil(still.lastReport.layerLongEdge)
        XCTAssertLessThan(Cinema.maxDifference(out, full), 0.002, "colour only: the same picture, pixel for pixel")
        XCTAssertLessThan(Cinema.maxDifference(direct, full), 0.002, "a colour-only still matches the one-pass chain")
        XCTAssertGreaterThan(Cinema.maxDifference(out, source), 0.02, "and the print did draw")
    }

    func testEveryLayerOnASmoothPictureLooksLikeTheFullSizeChain() throws {
        try Cinema.requiresGPU()
        let source = smooth()
        let stack = CameraCinemaStack(
            blackProMist: CameraBlackProMist(grade: .quarter, radius: 0.02, threshold: 0.6, intensity: 0.6),
            halation: CameraHalation(threshold: 0.6, radius: 0.02, intensity: 0.5),
            anamorphic: CameraAnamorphic(intensity: 0.8, streakLength: 0.3, edgeDistortion: 1, chromaticAberration: 1, scope: .guide),
            print: CameraCinemaPrint(intensity: 0.6, splitTone: 0.6, bleachBypass: 0.3),
            splitDiopter: CameraSplitDiopter(intensity: 1))
        let processor = reduced(edge: 480)
        let out = Cinema.read(processor.process(source.image, canvas: source.canvas, stack: stack), w, h)
        let full = Cinema.read(CameraCinemaProcessor(temporal: false).process(source.image, canvas: source.canvas, stack: stack), w, h)
        XCTAssertNil(processor.lastReport.skipped)
        Cinema.assertClean(out, "reduced, every layer")
        var total: Float = 0
        for i in stride(from: 0, to: out.data.count, by: 4) { total += abs(out.data[i + 1] - full.data[i + 1]) }
        XCTAssertLessThan(total / Float(w * h), 0.012, "mean difference from the full-size chain")
        XCTAssertEqual(out.at(480, 20).g, full.at(480, 20).g, accuracy: 0.03, "the scope guide's bar is as dark")
    }

    func testDiopterBlursTheFullSizeDetailOnItsSoftSide() throws {
        try Cinema.requiresGPU()
        let source = detailed(lamp: nil)
        // A vertical line in the middle; which side is soft is read from the full-size chain.
        let stack = CameraCinemaStack(splitDiopter: CameraSplitDiopter(intensity: 1, angleDegrees: 0, position: 0.5, feather: 0.02))
        let out = Cinema.read(reduced().process(source.image, canvas: source.canvas, stack: stack), w, h)
        let full = Cinema.read(CameraCinemaProcessor(temporal: false).process(source.image, canvas: source.canvas, stack: stack), w, h)
        let sides = [(20..<200), (760..<940)]
        let fullDetail = sides.map { detail(full, xs: $0, y: 270) }
        let soft = fullDetail[0] < fullDetail[1] ? 0 : 1
        XCTAssertLessThan(detail(out, xs: sides[soft], y: 270), 0.03, "the soft side has no one-pixel detail left")
        XCTAssertEqual(detail(out, xs: sides[1 - soft], y: 270), detail(source, xs: sides[1 - soft], y: 270), accuracy: 0.01,
                       "the sharp side keeps it")
    }

    func testTimeEffectsStillDrawOnTheReducedCopy() throws {
        try Cinema.requiresGPU()
        let processor = reduced(temporal: true)
        let stack = CameraCinemaStack(stepPrinting: CameraStepPrinting(trailFrames: 3, intensity: 1, holdFrames: 1, blend: 0))
        var last = Cinema.flat(w, h, 0, 0, 0)
        for frame in 0..<4 {
            let moving = Cinema.Frame(width: w, height: h) { x, y in
                if hypot(Double(x) - Double(200 + frame * 120), Double(y) - 270) <= 24 { return (1, 1, 1) }
                let v: Float = (x + y) % 2 == 0 ? 0.05 : 0.12
                return (v, v, v)
            }
            last = Cinema.read(processor.process(moving.image, canvas: moving.canvas, stack: stack), w, h)
            XCTAssertNil(processor.lastReport.skipped)
            XCTAssertEqual(processor.lastReport.steps, ["stepPrinting"])
        }
        XCTAssertGreaterThan(last.at(440, 270).g, 0.3, "an earlier frame's disc trails behind")
        XCTAssertEqual(detail(last, xs: 20..<120, y: 60), 0.07, accuracy: 0.01, "a still corner keeps its full-size detail")
    }

    func testLargeStillsTakeTheTechniquesOnAReducedCopy() throws {
        try Cinema.requiresGPU()
        // The real bound is 16.8 M pixels (24 and 48 MP stills are above it); a lowered bound keeps the test small.
        let processor = CameraCinemaProcessor(temporal: false, load: .full, pixelLimit: 200_000, largePictureLongEdge: 400)
        let source = detailed()
        let stack = CameraCinemaStack(blackProMist: CameraBlackProMist(grade: .half, radius: 0.03, threshold: 0.5, intensity: 1),
                                      print: CameraCinemaPrint(intensity: 0.5))
        let out = Cinema.read(processor.process(source.image, canvas: source.canvas, stack: stack), w, h)
        XCTAssertNil(processor.lastReport.skipped, "an oversized still is drawn, not skipped")
        XCTAssertEqual(processor.lastReport.layerLongEdge, 400)
        XCTAssertGreaterThan(Cinema.maxDifference(out, source), 0.02)
        XCTAssertGreaterThan(detail(out, xs: 20..<200, y: 60), 0.08, "at its own resolution")
        // The scope crop of a still still applies.
        var scoped = stack
        scoped.anamorphic = CameraAnamorphic(intensity: 0, scope: .crop)
        let cropped = processor.process(source.image, canvas: source.canvas, stack: scoped)
        XCTAssertEqual(Double(cropped.extent.width / cropped.extent.height), CameraAnamorphic.scopeAspect, accuracy: 0.01)
    }

    func testColourManagedContextsDrawTheReducedPathLikeTheFullSizeChain() throws {
        try Cinema.requiresGPU()
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let base = smooth()
        let tagged = CIImage(bitmapData: Data(bytes: base.data, count: base.data.count * 4), bytesPerRow: w * 16,
                             size: CGSize(width: w, height: h), format: .RGBAf, colorSpace: space)
        let stack = CameraCinemaStack(blackProMist: CameraBlackProMist(intensity: 0.6), print: CameraCinemaPrint(intensity: 0.8))
        let managed = CIContext(options: [.cacheIntermediates: false])
        for context in [managed, Cinema.context] {
            func read(_ image: CIImage) -> [Float] {
                var data = [Float](repeating: 0, count: w * h * 4)
                context.render(image, toBitmap: &data, rowBytes: w * 16, bounds: base.canvas, format: .RGBAf, colorSpace: space)
                return data
            }
            let out = read(reduced(edge: 480).process(tagged, canvas: base.canvas, stack: stack))
            let full = read(CameraCinemaProcessor(temporal: false).process(tagged, canvas: base.canvas, stack: stack))
            let mean = zip(out, full).map { abs($0 - $1) }.reduce(0, +) / Float(out.count)
            XCTAssertLessThan(mean, 0.01, "same encoding on both paths (\(context === managed ? "managed" : "unmanaged"))")
        }
    }

    /// RELREVIEW1123: a still reaches the stack as a filter output (no colour space) inside a managed context. Read as
    /// sRGB, both paths match the tagged picture; read raw, the full-size chain was 0.20 off and the reduced one 0.06.
    func testAnUntaggedStillReadAsSRGBMatchesTheTaggedPictureOnBothPaths() throws {
        try Cinema.requiresGPU()
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let base = smooth()
        let tagged = CIImage(bitmapData: Data(bytes: base.data, count: base.data.count * 4), bytesPerRow: w * 16,
                             size: CGSize(width: w, height: h), format: .RGBAf, colorSpace: space)
        let untagged = tagged.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 0.01])
        XCTAssertNil(untagged.colorSpace)
        let stack = CameraCinemaStack(blackProMist: CameraBlackProMist(intensity: 0.6), print: CameraCinemaPrint(intensity: 0.8))
        let managed = CIContext(options: [.cacheIntermediates: false])
        func read(_ image: CIImage) -> [Float] {
            var data = [Float](repeating: 0, count: w * h * 4)
            managed.render(image, toBitmap: &data, rowBytes: w * 16, bounds: base.canvas, format: .RGBAf, colorSpace: space)
            return data
        }
        func diff(_ a: [Float], _ b: [Float]) -> Float { zip(a, b).map { abs($0 - $1) }.reduce(0, +) / Float(a.count) }
        let truth = read(CameraCinemaProcessor(temporal: false).process(tagged, canvas: base.canvas, stack: stack))
        let full = read(CameraCinemaProcessor(temporal: false)
            .process(untagged, canvas: base.canvas, stack: stack, untaggedSpace: space))
        let reducedOut = read(reduced(edge: 480).process(untagged, canvas: base.canvas, stack: stack, untaggedSpace: space))
        XCTAssertLessThan(diff(full, truth), 0.01)
        XCTAssertLessThan(diff(reducedOut, truth), 0.01)
    }

    // MARK: Thread safety and memory

    func testTheSharedStillsProcessorReportsSafelyFromManyThreads() throws {
        try Cinema.requiresGPU()
        let frame = Cinema.discs(96, 64, [(48, 32, 6)])
        let stacks = [CameraCinemaStack(print: CameraCinemaPrint(intensity: 1)),
                      CameraCinemaStack(blackProMist: CameraBlackProMist(intensity: 1))]
        let image = frame.image, canvas = frame.canvas
        DispatchQueue.concurrentPerform(iterations: 24) { index in
            let stack = stacks[index % 2]
            _ = Cinema.read(stack.apply(to: image, canvas: canvas), 96, 64)
            let report = CameraCinemaProcessor.stills.lastReport
            XCTAssertTrue(report.steps == ["print"] || report.steps == ["blackProMist"], "\(report.steps)")
        }
        XCTAssertNil(CameraCinemaProcessor.stills.lastReport.skipped)
    }

    // RELREVIEW1124: a picture's report is the one its own frame made, not whoever drew last on the shared processor.
    func testAPicturesReportIsItsOwnWhenAnotherPictureIsDrawnAfterIt() throws {
        try Cinema.requiresGPU()
        let frame = Cinema.discs(96, 64, [(48, 32, 6)])
        let a = CameraCinemaStack(blackProMist: CameraBlackProMist(intensity: 1))
        let b = CameraCinemaStack(print: CameraCinemaPrint(intensity: 1))
        let first = CameraCinemaProcessor.stills.processWithReport(frame.image, canvas: frame.canvas, stack: a)
        let second = CameraCinemaProcessor.stills.processWithReport(frame.image, canvas: frame.canvas, stack: b)
        XCTAssertEqual(first.report.steps, ["blackProMist"])
        XCTAssertEqual(second.report.steps, ["print"])
        XCTAssertEqual(CameraCinemaProcessor.stills.lastReport.steps, ["print"], "lastReport stays the last drawer")
    }

    func testReportCaptureSeesOnlyTheFramesDrawnOnItsOwnThread() throws {
        try Cinema.requiresGPU()
        let frame = Cinema.discs(96, 64, [(48, 32, 6)])
        let image = frame.image, canvas = frame.canvas
        let stacks = [CameraCinemaStack(print: CameraCinemaPrint(intensity: 1)),
                      CameraCinemaStack(blackProMist: CameraBlackProMist(intensity: 1))]
        DispatchQueue.concurrentPerform(iterations: 24) { index in
            let expected = index % 2 == 0 ? "print" : "blackProMist"
            let (_, reports) = CameraCinemaReportCapture.capture {
                _ = stacks[index % 2].apply(to: image, canvas: canvas)
            }
            XCTAssertEqual(reports.map(\.steps), [[expected]])
        }
    }

    func testAStillLeavesNoPoolsBehindAndAPurgeEmptiesThem() throws {
        try Cinema.requiresGPU()
        let gpu = try XCTUnwrap(CameraCinemaGPU.shared)
        let frame = Cinema.discs(640, 360, [(320, 180, 12)])
        let stack = CameraCinemaStack(blackProMist: CameraBlackProMist(intensity: 1), halation: CameraHalation(intensity: 1))
        let take = CameraCinemaProcessor(temporal: true)
        _ = Cinema.read(take.process(frame.image, canvas: frame.canvas, stack: stack), 640, 360)
        XCTAssertGreaterThan(gpu.pooledCounts.textures, 0, "a take keeps its scratch textures for the next frame")
        CameraCinemaProcessor.releaseGPUMemory()
        XCTAssertEqual(gpu.pooledCounts.textures, 0)
        XCTAssertLessThanOrEqual(gpu.pooledCounts.pools, 1, "only the take's output pool is kept (RELREVIEW1123)")
        _ = Cinema.read(stack.apply(to: frame.image, canvas: frame.canvas), 640, 360)
        XCTAssertEqual(gpu.pooledCounts.textures, 0, "a still trims its scratch textures")
        XCTAssertEqual(gpu.pooledCounts.pools, 0, "and its buffer pools")
        // A take still runs after a purge.
        _ = Cinema.read(take.process(frame.image, canvas: frame.canvas, stack: stack), 640, 360)
        XCTAssertNil(take.lastReport.skipped)
    }
}
