#if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
// REFACTOR1117: test-only probe; not compiled into Release.
import CameraMediaProcessing
import CameraMediaProcessing
import CameraQualityRender
import CoreImage
import CoreVideo
import Foundation
import LUTKit
import UIKit
import UIKit

/// LUTRECIPE1102: `-ShotGuideUITestRecipeBench` times the per-pixel colour formula against the cube alone
/// on this device's GPU, and checks the formula on the software context too. Writes
/// `Documents/LUTRECIPE1102/bench.json`.
enum CameraLUTRecipeBench {
    private static func frame(width: Int, height: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary, &buffer)
        guard let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let row = CVPixelBufferGetBytesPerRow(buffer)
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        DispatchQueue.concurrentPerform(iterations: height) { y in
            let line = base + y * row
            for x in 0..<width {
                line[x * 4] = UInt8(truncatingIfNeeded: x * 255 / width)
                line[x * 4 + 1] = UInt8(truncatingIfNeeded: y * 255 / height)
                line[x * 4 + 2] = UInt8(truncatingIfNeeded: (x + y) / 7)
                line[x * 4 + 3] = 255
            }
        }
        return buffer
    }

    static func run(looks: [CameraLUTItem]) {
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LUTRECIPE1102", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let band = CameraLUTRecipe.Band(hue: 29, full: 15, fade: 30, hueShift: 4, chroma: 1.2, lightness: 0.01)
        let twoBands = CameraLUTRecipe(bands: [band, band], baseChroma: 0.2, skinProtection: 0.6)
        let sixBands = CameraLUTRecipe(bands: Array(repeating: band, count: 6), baseChroma: 0.2, contrast: 0.1, skinProtection: 0.6)
        let look = looks.first { $0.id == "shotguide-berlin_gray" } ?? looks.first { !$0.isIdentity }
        var rows: [[String: String]] = []
        func save(_ state: String) {
            let body: [String: Any] = ["state": state, "environment": CameraPerformanceProbe.environment(), "rows": rows]
            if let data = try? JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: directory.appendingPathComponent("bench.json"))
            }
        }
        guard let look, let prepared = CameraLUTRenderer.prepareCubeData(for: look) else { return save("no_look") }
        let cases: [(String, CameraLUTRecipe?, Bool)] = [
            ("cube", nil, true), ("cube_again", nil, true), ("cube_face_glow", nil, true), ("formula_2_bands_cube", twoBands, true),
            ("formula_6_bands_cube", sixBands, true), ("formula_6_bands_alone", sixBands, false)
        ]
        let context = CameraGPUResources.context(.realtime)
        let display = CGColorSpace(name: CGColorSpace.displayP3)!
        for (width, height) in [(3840, 2160), (1920, 1080)] {
            guard let source = frame(width: width, height: height), let target = frame(width: width, height: height) else {
                return save("no_buffer")
            }
            let input = CIImage(cvPixelBuffer: source, options: [.colorSpace: display])
            // Rounds of every case in turn, so heat falls on all of them alike. GPU time from Core Image itself.
            var wall: [String: [Double]] = [:], gpu: [String: [Double]] = [:]
            for _ in 0..<4 {
            for (name, recipe, cube) in cases {
                var image = recipe?.apply(to: input, amount: 1) ?? input
                if cube {
                    guard let graded = CameraLUTRenderer.filteredImage(
                        image, item: look, intensity: 1, colorSpace: display, preparedCubeData: prepared) else { return save("no_grade") }
                    image = graded
                }
                if name == "cube_face_glow" {   // FACEGLOW1102: one face a third of the frame's height
                    image = CameraLUTFaceGuard.softGlow(image, strength: 0.4, faces: [CGRect(x: 0.4, y: 0.33, width: 0.19, height: 0.33)],
                                                        canvas: input.extent)
                }
                for index in 0..<16 {
                    let destination = CIRenderDestination(pixelBuffer: target)
                    destination.colorSpace = display
                    let start = ProcessInfo.processInfo.systemUptime
                    guard let task = try? context.startTask(toRender: image, to: destination),
                          let info = try? task.waitUntilCompleted() else { return save("render_failed_\(name)") }
                    if index > 0 {
                        wall[name, default: []].append((ProcessInfo.processInfo.systemUptime - start) * 1000)
                        gpu[name, default: []].append(info.kernelExecutionTime * 1000)
                    }
                }
            }
            }
            for (name, _, _) in cases {
                func median(_ values: [Double]?) -> String {
                    let sorted = (values ?? []).sorted()
                    return sorted.isEmpty ? "-" : String(format: "%.2f", sorted[sorted.count / 2])
                }
                rows.append(["case": name, "size": "\(width)x\(height)", "wall_median_ms": median(wall[name]),
                             "gpu_median_ms": median(gpu[name])])
            }
            save("running")
        }
        // The look also renders on software contexts; the same pixel must come out.
        let pixel = CIImage(color: CIColor(red: 0.7, green: 0.35, blue: 0.25)).cropped(to: CGRect(x: 0, y: 0, width: 4, height: 4))
        func read(_ context: CIContext) -> [Float] {
            var out = [Float](repeating: 0, count: 4)
            out.withUnsafeMutableBytes {
                context.render(twoBands.apply(to: pixel, amount: 1), toBitmap: $0.baseAddress!, rowBytes: 16,
                               bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: display)
            }
            return out
        }
        rows.append(["case": "pixel_gpu", "rgb": "\(read(context))"])
        rows.append(["case": "pixel_software", "rgb": "\(read(CameraGPUResources.context(.software)))"])
        save("done")
    }
}

/// LUTRECIPE1102 (user: tuning against the chart, driven by command): `-ShotGuideUITestRecipeChart` asks BOKKI
/// Chart for colour after colour, shoots each at one locked exposure and records what the sensor saw, what
/// Apple's processing made of it and what each look makes of that. Nothing goes to Photos. Colours and looks
/// come from `Documents/LUTRECIPE1102/chart-plan.json`, `{"targets":[{"label":"…","p3":[r,g,b]}],"looks":["id"]}`;
/// by default the chart's patches, the skin scale, a hue ring and the recipe looks.
/// Writes `Documents/LUTRECIPE1102/chart.json`; photos stay in `Documents/CALIB1101/latest`.
extension CameraCaptureController {
    private struct RecipeChartPlan: Decodable {
        struct Target: Decodable { var label: String; var p3: [Double] }
        var targets: [Target]?
        var looks: [String]?
    }

    func runRecipeChartProbe() async {
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LUTRECIPE1102", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let plan = (try? Data(contentsOf: directory.appendingPathComponent("chart-plan.json")))
            .flatMap { try? JSONDecoder().decode(RecipeChartPlan.self, from: $0) }
        var rows: [[String: Any]] = []
        var header: [String: Any] = [:]
        func save(_ state: String) {
            let body: [String: Any] = ["state": state, "environment": CameraPerformanceProbe.environment(),
                                       "header": header, "rows": rows]
            if let data = try? JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: directory.appendingPathComponent("chart.json"))
            }
        }
        let link = CameraCalibrationLink(displayName: UIDevice.current.name)
        var locked = false
        // A measuring run leaves the camera as it found it.
        var restore: (settings: ShotGuideCaptureSettings, look: String)?
        do {
            save("waiting_for_camera")
            while availableLUTs.isEmpty { try await Task.sleep(for: .milliseconds(200)) }
            restore = (settings, selectedLUTIdentifier)
            setMode(.photo)
            var waited = 0
            while !(accessState == .ready && !isBusy && !isModeTransitioning && hasActiveCaptureSession && settings.mode == .photo) {
                try await Task.sleep(for: .milliseconds(200))
                waited += 1
                if waited > 150 { throw CameraCalibrationRunError.notPhotoMode }
            }
            if let wide = availableLenses.first(where: { $0.position == .back && $0.kind == .wide && !$0.isVirtualDevice }) {
                var pinned = settings
                pinned.lensID = wide.id
                pinned.zoomFactor = wide.minimumZoomFactor
                applySettings(pinned)
                try await Task.sleep(for: .seconds(2))
            }
            selectEditingLUT("shotguide-berlin_gray")   // A look must be selected; the shots do not depend on it.
            _ = await prepareCalibrationRAW(true)
            save("looking_for_chart")
            let chart = try await link.connect(device: CameraCalibrationStore.deviceModel, timeout: 60)
            header = ["chart_device": chart.device, "brightness_locked": chart.display.brightnessLocked,
                      "true_tone": chart.display.trueTone as Any, "night_shift": chart.display.nightShift as Any]
            let list = try await link.show(.chart(id: CalibrationProtocol.defaultChartID),
                                           step: CalibrationStep(index: 0, total: 0, label: "Colour list", phase: .setup))
            try await link.captured(seq: list.seq, ok: true)
            var targets = plan?.targets?.map { (label: $0.label, p3: $0.p3) } ?? []
            if targets.isEmpty {
                targets = list.patches.map { ($0.name, $0.p3) } + CalibrationSkinTones.tones.map { ($0.name, $0.p3) }
                for hue in stride(from: 0.0, to: 360, by: 30) {
                    var (r, g, b, a) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
                    UIColor(hue: hue / 360, saturation: 0.75, brightness: 0.8, alpha: 1).getRed(&r, green: &g, blue: &b, alpha: &a)
                    targets.append(("Hue \(Int(hue))", [Double(r), Double(g), Double(b)]))
                }
            }
            let lookIDs = plan?.looks ?? ["shotguide-berlin_gray", "shotguide-dublin_green", "shotguide-helsinki_blue"]
            let looks = lookIDs.compactMap { id in availableLUTs.first { $0.id == id } }
            let shots = CameraCalibrationShotFolder()
            let total = 2 + targets.count
            var index = 0
            func show(_ p3: [Double], _ label: String) async throws -> (seq: Int, step: CalibrationStep) {
                index += 1
                let step = CalibrationStep(index: index, total: total, label: label, phase: .measure)
                let shown = try await link.show(.flat(p3: p3), step: step)
                try await Task.sleep(for: .seconds(1))
                return (shown.seq, step)
            }
            func raw(_ data: Data) async throws -> CameraCalibrationAnalysis.LinearBitmap {
                try await CameraCalibrationRunner.linearBitmap(data)
            }
            save("metering")
            _ = try await link.show(.flat(p3: [1, 1, 1]), step: CalibrationStep(index: 0, total: 0, label: "Metering", phase: .setup))
            try await Task.sleep(for: .seconds(2))
            try await setCalibrationLocks(true)
            locked = true
            let shownWhite = try await show([1, 1, 1], "White")
            let white = try await raw(try await captureCalibrationRAW().data)
            try await link.captured(seq: shownWhite.seq, ok: true, step: shownWhite.step)
            let shownBlack = try await show([0, 0, 0], "Black")
            let black = try await raw(try await captureCalibrationRAW().data)
            try await link.captured(seq: shownBlack.seq, ok: true, step: shownBlack.step)
            let corners = try CameraCalibrationAnalysis.screenCorners(white: white, black: black)
            let field = CameraCalibrationAnalysis.flatField(white: white, black: black, corners: corners)
            let display = CGColorSpace(name: CGColorSpace.displayP3)!
            let context = CameraGPUResources.context(.realtime)
            for target in targets {
                save("measuring")
                let shown = try await show(target.p3, target.label)
                let rawShot = try await captureCalibrationRAW()
                let stats = CameraCalibrationAnalysis.flatStats(try await raw(rawShot.data), field: field)
                let processed = try await captureCalibrationProcessed()
                shots.keep(processed.data, index: index, label: target.label)
                guard let photo = CIImage(data: processed.data, options: [.applyOrientationProperty: true]) else {
                    throw CameraCalibrationRunError.noPhoto
                }
                func p3(_ image: CIImage) throws -> [Double] {
                    let mean = try CameraCalibrationAnalysis.measureFlat(photo: image, fraction: 0.15, context: context)
                    return [mean.x, mean.y, mean.z]
                }
                var outputs: [String: [Double]] = [:]
                for look in looks {
                    if let graded = CameraLUTRenderer.filteredImage(photo, item: look, intensity: 1, colorSpace: display) {
                        outputs[look.id] = try p3(graded)
                    }
                }
                rows.append(["label": target.label, "sent_p3": target.p3,
                             "raw_linear_p3": [stats.mean.x, stats.mean.y, stats.mean.z], "raw_uneven": stats.unevenness,
                             "photo_p3": try p3(photo), "iso": rawShot.iso, "shutter": rawShot.duration, "looks": outputs])
                try await link.captured(seq: shown.seq, ok: true, step: shown.step)
            }
            link.end()
            save("done")
        } catch {
            link.end()
            header["error"] = error.localizedDescription
            save("failed")
        }
        if locked { try? await setCalibrationLocks(false) }
        _ = await prepareCalibrationRAW(false)
        if let restore {
            selectEditingLUT(restore.look)
            setMode(restore.settings.mode)
            applySettings(restore.settings)
        }
    }
}
#endif
