import CoreImage
import XCTest
@testable import CameraLUTRender

/// CINEMA1122: the stack and its place in `CameraLUTRecipe`, the thermal plan, and the cost of the blur passes.
final class CameraCinemaStackTests: XCTestCase {
    private func everything() -> CameraCinemaStack {
        CameraCinemaStack(
            blackProMist: CameraBlackProMist(grade: .half, radius: 0.03, threshold: 0.7, intensity: 0.4),
            halation: CameraHalation(stock: .cineStill800T, threshold: 0.5, radius: 0.025, intensity: 0.5),
            anamorphic: CameraAnamorphic(intensity: 0.8, streakLength: 0.4, streakTint: 0.3, edgeDistortion: 0.2,
                                         chromaticAberration: 0.3, ovalSqueeze: 1.9, scope: .guide),
            stepPrinting: CameraStepPrinting(trailFrames: 5, intensity: 0.6, holdFrames: 3, blend: 0.2),
            shutterAngle: CameraShutterAngle(angle: .degrees360, intensity: 0.9, maxBlur: 0.04),
            print: CameraCinemaPrint(intensity: 0.5, splitTone: 0.4, bleachBypass: 0.7),
            splitDiopter: CameraSplitDiopter(intensity: 0.7, angleDegrees: 25, position: 0.4, feather: 0.2, radius: 0.03, blurredSide: .near))
    }

    func testStackRoundTripsAndAFreshStackIsEmpty() throws {
        let stack = everything()
        XCTAssertEqual(try JSONDecoder().decode(CameraCinemaStack.self, from: JSONEncoder().encode(stack)), stack)
        XCTAssertTrue(CameraCinemaStack().isEmpty)
        XCTAssertFalse(stack.isEmpty)
        XCTAssertTrue(stack.hasTemporalEffect)
        XCTAssertEqual(try JSONDecoder().decode(CameraCinemaStack.self, from: Data("{}".utf8)), CameraCinemaStack())
        // A section from a newer version with a value this one does not know reads as that effect's default.
        let odd = try JSONDecoder().decode(CameraCinemaStack.self, from: Data("{\"halation\":{\"stock\":\"future\",\"intensity\":0.5},\"unknownEffect\":{}}".utf8))
        XCTAssertEqual(odd.halation.stock, .kodak2383)
        XCTAssertEqual(odd.halation.intensity, 0.5)
    }

    func testRecipeCarriesTheStackAndOldRecipesAreUnchanged() throws {
        var recipe = CameraLUTRecipe(warmth: 0.01)
        XCTAssertNil(recipe.cinema)
        let plain = try JSONEncoder().encode(recipe)
        XCTAssertFalse(String(decoding: plain, as: UTF8.self).contains("cinema"), "no field when there is none: old recipes keep their bytes")
        XCTAssertEqual(try JSONDecoder().decode(CameraLUTRecipe.self, from: plain), recipe)
        recipe.cinema = everything()
        let stored = try JSONEncoder().encode(recipe)
        let back = try JSONDecoder().decode(CameraLUTRecipe.self, from: stored)
        XCTAssertEqual(back, recipe)
        XCTAssertEqual(back.cinema, everything())
        XCTAssertNotEqual(back.hashValue, CameraLUTRecipe(warmth: 0.01).hashValue)
        // The cinema stack is not part of the look's formula.
        var onlyCinema = CameraLUTRecipe()
        onlyCinema.cinema = everything()
        XCTAssertTrue(onlyCinema.isIdentity)
        // A recipe saved with a stack that is garbled still opens, without the stack.
        let garbled = try JSONDecoder().decode(CameraLUTRecipe.self, from: Data("{\"warmth\":0.02,\"cinema\":{\"print\":\"bad\"}}".utf8))
        XCTAssertEqual(garbled.warmth, 0.02)
        XCTAssertEqual(garbled.cinema, CameraCinemaStack())
    }

    func testPresetsAreFourNamedStacksWithoutAChineseCity() {
        XCTAssertEqual(CameraCinemaPreset.allCases.map(\.title), ["Neo Noir", "Cyber Anamorphic", "Night Step Printing", "Action 45° Bleach"])
        for preset in CameraCinemaPreset.allCases {
            XCTAssertFalse(preset.stack.isEmpty, preset.title)
            XCTAssertEqual(CameraCinemaPreset.matching(preset.stack), preset)
            for banned in ["Hong Kong", "Macau", "Macao", "홍콩", "마카오"] { XCTAssertFalse(preset.title.contains(banned)) }
        }
        XCTAssertTrue(CameraCinemaPreset.nightStepPrinting.stack.hasTemporalEffect)
        XCTAssertEqual(CameraCinemaPreset.action45BleachBypass.stack.shutterAngle.angle, .degrees45)
        XCTAssertGreaterThanOrEqual(CameraCinemaPreset.action45BleachBypass.stack.print.bleachBypass, 0.7)
    }

    func testThermalLoadPlansLighterWorkAndNeverDropsTheFrame() {
        let stack = everything().normalized
        XCTAssertEqual(CameraCinemaLoad(thermalState: .nominal), .full)
        XCTAssertEqual(CameraCinemaLoad(thermalState: .fair), .full)
        XCTAssertEqual(CameraCinemaLoad(thermalState: .serious), .reduced)
        XCTAssertEqual(CameraCinemaLoad(thermalState: .critical), .minimal)
        let full = stack.plan(load: .full, temporal: true).map(\.rawValue)
        XCTAssertEqual(full, ["shutterAngle", "stepPrinting", "splitDiopter", "anamorphic", "blackProMist", "halation", "print"])
        let reduced = stack.plan(load: .reduced, temporal: true).map(\.rawValue)
        XCTAssertFalse(reduced.contains("stepPrinting") || reduced.contains("shutterAngle"), "serious: the time effects go first")
        XCTAssertTrue(reduced.contains("halation"))
        XCTAssertEqual(stack.plan(load: .minimal, temporal: true).map(\.rawValue), ["anamorphic", "print"], "critical: colour and the guide only")
        XCTAssertEqual(stack.plan(load: .full, temporal: false).filter { $0 == .stepPrinting || $0 == .shutterAngle }, [], "a still has no frames before")
        XCTAssertLessThan(CameraCinemaLoad.reduced.radiusCap, CameraCinemaLoad.full.radiusCap)
        XCTAssertEqual(CameraCinemaLoad.minimal.radiusCap, 0)
    }

    func testAFrameStillComesOutWhenTheLoadIsCritical() throws {
        try Cinema.requiresGPU()
        let frame = Cinema.discs(480, 270, [(240, 135, 12)])
        let processor = CameraCinemaProcessor(temporal: true, load: .minimal)
        let out = Cinema.read(processor.process(frame.image, canvas: frame.canvas, stack: everything()), 480, 270)
        Cinema.assertClean(out, "critical")
        XCTAssertEqual(processor.lastReport.steps, ["anamorphic", "print"])
        // RELFIX1123: a 24 MP picture (above `CameraCinemaGPU.maximumPixels`) is no longer skipped: its layers run on
        // a 4032-pixel copy and its colour stage at full size.
        let huge = CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 6000, height: 4000))
        let same = processor.process(huge, canvas: huge.extent, stack: everything())
        XCTAssertEqual(same.extent, huge.extent)
        XCTAssertNil(processor.lastReport.skipped)
        XCTAssertEqual(processor.lastReport.layerLongEdge, 4032)
    }

    // MARK: Downsample passes and buffer reuse

    func testBlurRunsOnAReducedCopyAndAFrameAllocatesNothingAfterTheFirst() throws {
        try Cinema.requiresGPU()
        let gpu = try XCTUnwrap(CameraCinemaGPU.shared)
        let frame = Cinema.discs(1920, 1080, [(960, 540, 20), (300, 300, 8)])
        let stack = CameraCinemaStack(blackProMist: CameraBlackProMist(grade: .half, radius: 0.08, intensity: 1),
                                      halation: CameraHalation(intensity: 1), print: CameraCinemaPrint(intensity: 1))
        let processor = CameraCinemaProcessor(temporal: true)
        for _ in 0..<2 { autoreleasepool { _ = Cinema.read(processor.process(frame.image, canvas: frame.canvas, stack: stack), 1920, 1080) } }
        let before = gpu.allocationCounts
        for _ in 0..<6 { autoreleasepool { _ = Cinema.read(processor.process(frame.image, canvas: frame.canvas, stack: stack), 1920, 1080) } }
        let after = gpu.allocationCounts
        XCTAssertEqual(after.textures, before.textures, "scratch textures are reused")
        XCTAssertLessThanOrEqual(after.buffers - before.buffers, 2, "picture buffers come from the pool (a few may be new while earlier frames are held)")
        XCTAssertNil(processor.lastReport.skipped)
        // A wide blur is built on a small copy: sigma 86 px at 1080 goes down 4 levels (1/16).
        let run = try XCTUnwrap(CameraCinemaRun(gpu: gpu, width: 1920, height: 1080, state: CameraCinemaTemporalState()))
        let source = try XCTUnwrap(run.fullTexture())
        let layer = try XCTUnwrap(run.blurLayer(of: source, mode: 0, low: 0, high: 0, sigmaX: 86, sigmaY: 86))
        XCTAssertEqual(layer.width, 120)
        XCTAssertEqual(layer.height, 68)
        XCTAssertTrue(run.finish())
    }

    func testBenchmarkEachEffectOnAFullHDFrame() throws {
        try Cinema.requiresGPU()
        let frame = Cinema.discs(1920, 1080, [(960, 540, 24), (400, 300, 10), (1500, 800, 10)])
        let stacks: [(String, CameraCinemaStack)] = [
            ("mist", CameraCinemaStack(blackProMist: CameraBlackProMist(intensity: 1))),
            ("halation", CameraCinemaStack(halation: CameraHalation(intensity: 1))),
            ("anamorphic", CameraCinemaStack(anamorphic: CameraAnamorphic(intensity: 1, scope: .guide))),
            ("step", CameraCinemaStack(stepPrinting: CameraStepPrinting(trailFrames: 6, intensity: 1))),
            ("shutter", CameraCinemaStack(shutterAngle: CameraShutterAngle(angle: .degrees360, intensity: 1))),
            ("print", CameraCinemaStack(print: CameraCinemaPrint(intensity: 1, splitTone: 1, bleachBypass: 1))),
            ("diopter", CameraCinemaStack(splitDiopter: CameraSplitDiopter(intensity: 1)))
        ]
        let input = frame.image
        var lines: [String] = []
        for (name, stack) in stacks {
            let processor = CameraCinemaProcessor(temporal: true)
            let ctx = CameraCinemaGPU.shared!.ciContext
            // Time only the GPU work: render to a throwaway buffer is skipped; process() itself returns after the
            // command buffer completes, so a call is the cost of the effect plus one buffer render.
            for _ in 0..<2 { autoreleasepool { _ = processor.process(input, canvas: frame.canvas, stack: stack) } }
            let start = DispatchTime.now()
            let frames = 12
            for _ in 0..<frames { autoreleasepool { _ = processor.process(input, canvas: frame.canvas, stack: stack) } }
            XCTAssertNil(processor.lastReport.skipped, "\(name) ran")
            let millis = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e6 / Double(frames)
            _ = ctx
            lines.append("\(name): \(String(format: "%.1f", millis)) ms/frame (1920x1080, includes the input render)")
            XCTAssertLessThan(millis, 400, "\(name) is far too slow for a 1080p frame")
        }
        print("CINEMA1122 benchmark\n" + lines.joined(separator: "\n"))
    }
}
