import CameraPreviewKit
import CameraQualityCore
import LUTKit
import CameraMediaProcessing
import CameraQualityRender
import CoreImage
import CoreVideo
import Foundation
import UIKit

/// SAVEHW1101: `-ShotGuideUITestLiveLUTParity` compares the Metal grade with the Core Image grade the
/// deferred export uses, for every look, on synthetic frames in each capture format, on this device's
/// GPU. Writes `Documents/SAVEHW1101/parity.json`.
enum LiveLUTParityProbe {
    private final class BackgroundFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        private var observer: NSObjectProtocol?
        init() {
            observer = NotificationCenter.default.addObserver(
                forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil
            ) { [weak self] _ in self?.lock.withLock { self?.value = true } }
        }
        deinit { observer.map(NotificationCenter.default.removeObserver) }
        var isSet: Bool { lock.withLock { value } }
    }

    private struct Format {
        let name: String, pixelFormat: OSType, primaries: CFString, transfer: CFString, matrix: CFString
    }

    private static let formats = [
        Format(name: "420f_p3", pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
               primaries: kCVImageBufferColorPrimaries_P3_D65, transfer: kCVImageBufferTransferFunction_ITU_R_709_2,
               matrix: kCVImageBufferYCbCrMatrix_ITU_R_709_2),
        Format(name: "420v_709", pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
               primaries: kCVImageBufferColorPrimaries_ITU_R_709_2, transfer: kCVImageBufferTransferFunction_ITU_R_709_2,
               matrix: kCVImageBufferYCbCrMatrix_ITU_R_709_2),
        Format(name: "x420_p3", pixelFormat: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
               primaries: kCVImageBufferColorPrimaries_P3_D65, transfer: kCVImageBufferTransferFunction_ITU_R_709_2,
               matrix: kCVImageBufferYCbCrMatrix_ITU_R_709_2),
        Format(name: "x420_hlg", pixelFormat: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
               primaries: kCVImageBufferColorPrimaries_ITU_R_2020, transfer: kCVImageBufferTransferFunction_ITU_R_2100_HLG,
               matrix: kCVImageBufferYCbCrMatrix_ITU_R_2020)
    ]

    static func run(looks: [CameraLUTItem]) {
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SAVEHW1101", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let context = CameraGPUResources.context(.realtime)
        var rows: [[String: String]] = []
        func save(_ state: String) {
            let body: [String: Any] = ["state": state, "environment": CameraPerformanceProbe.environment(), "rows": rows]
            if let data = try? JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: directory.appendingPathComponent("parity.json"))
            }
        }
        let sensor = CameraLUTSensorContext(iso: 1600, exposureSeconds: 1.0 / 60, colorTemperature: 3400)
        let faces = [CGRect(x: 0.4, y: 0.35, width: 0.2, height: 0.3)]
        // Skin against a green scene and against a warm one: some correction and little.
        let apart = CameraLUTFaceColors(face: SIMD3(0.8, 0.6, 0.5), background: SIMD3(0.25, 0.45, 0.25))
        let close = CameraLUTFaceColors(face: SIMD3(0.8, 0.6, 0.5), background: SIMD3(0.7, 0.55, 0.45))
        // The owner holds these phones: never work on behind their back or on a hot device.
        let background = BackgroundFlag()
        func mustStop() -> String? {
            if background.isSet { return "stopped_background" }
            return ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue ? "stopped_thermal" : nil
        }
        // Frame cost at 4K on this GPU, for the look with the most finish.
        for format in formats {
            guard let source = makeSource(format, width: 3840, height: 2160, context: context),
                  let destination = makeBuffer(like: source),
                  let look = looks.first(where: { $0.id == "shotguide-hong_kong_90s" }) ?? looks.first(where: { !$0.isIdentity }),
                  let grader = LiveLUTMetalGrader(item: look, intensity: 1, sensor: sensor) else { continue }
            let prepareStart = ProcessInfo.processInfo.systemUptime
            _ = grader.render(source: source, destination: destination, faces: faces)
            let prepareMilliseconds = (ProcessInfo.processInfo.systemUptime - prepareStart) * 1000
            var samples: [Double] = []
            for _ in 0..<60 {
                let start = ProcessInfo.processInfo.systemUptime
                _ = grader.render(source: source, destination: destination, faces: faces)
                samples.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            }
            samples.sort()
            rows.append(["look": look.id, "format": format.name, "case": "frame_cost_4k",
                         "first_frame_with_bake_ms": String(format: "%.1f", prepareMilliseconds),
                         "p50_ms": String(format: "%.2f", samples[30]), "p95_ms": String(format: "%.2f", samples[57])])
        }
        save("running")
        // `-ShotGuideUITestLiveLUTParity <text>` keeps the formats whose name contains it.
        let only = LaunchArguments.value(after: .uiTestLiveLUTParity).flatMap { $0.hasPrefix("-") ? nil : $0 }
        for format in formats where only.map({ format.name.contains($0) }) ?? true {
            guard let source = makeSource(format, width: 1920, height: 1080, context: context) else { continue }
            for look in looks where !look.isIdentity && look.cube.descriptor.dimension == .threeD {
                if let reason = mustStop() {
                    save(reason)
                    return
                }
                for (name, sensorCase, faceCase, colorCase, intensity) in [
                    ("plain", nil, [], nil, 1.0), ("sensor_faces", sensor, faces, nil, 1.0),
                    ("faces_apart", nil, faces, apart, 1.0), ("faces_close", nil, faces, close, 1.0), ("half", nil, [], nil, 0.5)
                ] as [(String, CameraLUTSensorContext?, [CGRect], CameraLUTFaceColors?, Double)] {
                    autoreleasepool {
                        var row = ["look": look.id, "format": format.name, "case": name]
                        defer { rows.append(row) }
                        guard let metal = makeBuffer(like: source), let core = makeBuffer(like: source),
                              let grader = LiveLUTMetalGrader(item: look, intensity: intensity, sensor: sensorCase) else {
                            row["error"] = "setup"
                            return
                        }
                        guard grader.render(source: source, destination: metal, faces: faceCase, faceColors: colorCase) else {
                            row["error"] = "render"
                            return
                        }
                        // The space Core Image and AVFoundation read and write a buffer with these tags in.
                        let colorSpace = (CVBufferCopyAttachments(source, .shouldPropagate) as NSDictionary?)
                            .flatMap { CVImageBufferCreateColorSpaceFromAttachments($0)?.takeRetainedValue() }
                        let extent = CGRect(x: 0, y: 0, width: 1920, height: 1080)
                        guard let image = CameraLUTRenderer.filteredImage(
                            CIImage(cvPixelBuffer: source), item: look, intensity: intensity,
                            colorContract: CameraVideoColorProfile.read(from: source).colorContract,
                            preparedCubeData: CameraLUTRenderer.prepareCubeData(for: look),
                            canvas: extent, faces: faceCase, faceColors: colorCase, sensor: sensorCase) else {
                            row["error"] = "core_image"
                            return
                        }
                        context.render(image, to: core, bounds: extent, colorSpace: colorSpace)
                        context.clearCaches()
                        let distances = compare(metal, core, context: context)
                        row["mean"] = String(format: "%.3f", distances.mean)
                        row["p99"] = String(format: "%.3f", distances.p99)
                        row["max"] = String(format: "%.3f", distances.max)
                        row["smooth_p99"] = String(format: "%.3f", distances.smoothP99)
                        row["smooth_max"] = String(format: "%.3f", distances.smoothMax)
                        if name == "plain", format.name == "420f_p3", distances.p99 > 1 {
                            writeJPEG(metal, to: directory.appendingPathComponent("\(look.id)-metal.jpg"), context: context)
                            writeJPEG(core, to: directory.appendingPathComponent("\(look.id)-core.jpg"), context: context)
                        }
                    }
                }
                save("running")
            }
        }
        save("completed")
    }

    private static func attributes() -> CFDictionary {
        [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary
    }

    private static func makeBuffer(like source: CVPixelBuffer) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, CVPixelBufferGetWidth(source), CVPixelBufferGetHeight(source),
                                  CVPixelBufferGetPixelFormatType(source), attributes(), &buffer) == kCVReturnSuccess,
              let buffer else { return nil }
        if let attachments = CVBufferCopyAttachments(source, .shouldPropagate) {
            CVBufferSetAttachments(buffer, attachments, .shouldPropagate)
        }
        return buffer
    }

    /// Hue across, brightness down, a grey strip, and a bright disc for the glows to catch.
    private static func makeSource(_ format: Format, width: Int, height: Int, context: CIContext) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, format.pixelFormat, attributes(), &buffer) == kCVReturnSuccess,
              let buffer else { return nil }
        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, format.primaries, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, format.transfer, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, format.matrix, .shouldPropagate)
        var pixels = [Float](repeating: 1, count: width * height * 4)
        for y in 0..<height {
            let v = 1 - Float(y) / Float(height - 1)
            for x in 0..<width {
                let i = (y * width + x) * 4
                let u = Float(x) / Float(width - 1)
                var rgb: SIMD3<Float>
                if u < 0.08 {
                    rgb = SIMD3(repeating: v)
                } else {
                    let h = (u - 0.08) / 0.92 * 6
                    let c = v * 0.8
                    let m = v - c
                    let t = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1))
                    switch Int(h) {
                    case 0: rgb = SIMD3(c, t, 0)
                    case 1: rgb = SIMD3(t, c, 0)
                    case 2: rgb = SIMD3(0, c, t)
                    case 3: rgb = SIMD3(0, t, c)
                    case 4: rgb = SIMD3(t, 0, c)
                    default: rgb = SIMD3(c, 0, t)
                    }
                    rgb += SIMD3(repeating: m)
                }
                let dx = (u - 0.75) * Float(width) / Float(height), dy = v - 0.7
                if dx * dx + dy * dy < 0.01 { rgb = SIMD3(repeating: 1) }
                (pixels[i], pixels[i + 1], pixels[i + 2]) = (rgb.x, rgb.y, rgb.z)
            }
        }
        guard let colorSpace = CameraVideoColorProfile.sourceColorSpace(for: buffer) else { return nil }
        let image = CIImage(bitmapData: pixels.withUnsafeBytes { Data($0) }, bytesPerRow: width * 16,
                            size: CGSize(width: width, height: height), format: .RGBAf, colorSpace: colorSpace)
        context.render(image, to: buffer, bounds: image.extent, colorSpace: colorSpace)
        return buffer
    }

    /// CIEDE2000 of every 4th pixel, both read through the same conversion to Display P3.
    private static func compare(_ a: CVPixelBuffer, _ b: CVPixelBuffer, context: CIContext)
        -> (mean: Double, p99: Double, max: Double, smoothP99: Double, smoothMax: Double) {
        guard let p3 = CGColorSpace(name: CGColorSpace.displayP3) else { return (.nan, .nan, .nan, .nan, .nan) }
        let width = CVPixelBufferGetWidth(a), height = CVPixelBufferGetHeight(a)
        func read(_ buffer: CVPixelBuffer) -> [Float] {
            var out = [Float](repeating: 0, count: width * height * 4)
            out.withUnsafeMutableBytes {
                context.render(CIImage(cvPixelBuffer: buffer), toBitmap: $0.baseAddress!, rowBytes: width * 16,
                               bounds: CGRect(x: 0, y: 0, width: width, height: height), format: .RGBAf, colorSpace: p3)
            }
            return out
        }
        let first = read(a), second = read(b)
        var distances: [Double] = []
        // Away from the hard edges of the test picture, where 4:2:0 chroma upsampling decides the result.
        var smooth: [Double] = []
        for y in stride(from: 2, to: height, by: 4) {
            for x in stride(from: 2, to: width, by: 4) {
                let i = (y * width + x) * 4
                func value(_ v: [Float]) -> SIMD3<Double> {
                    SIMD3(Double(min(max(v[i], 0), 1)), Double(min(max(v[i + 1], 0), 1)), Double(min(max(v[i + 2], 0), 1)))
                }
                let distance = CameraCalibrationAnalysis.deltaE2000(
                    CameraCalibrationAnalysis.lab(p3: value(first)), CameraCalibrationAnalysis.lab(p3: value(second)))
                distances.append(distance)
                let u = Float(x) / Float(width - 1), v = 1 - Float(y) / Float(height - 1)
                let dx = (u - 0.75) * Float(width) / Float(height), dy = v - 0.7
                let radius = (dx * dx + dy * dy).squareRoot()
                if abs(u - 0.08) > 0.01, abs(radius - 0.1) > 0.012, v > 0.02, x > 16, x < width - 16, y > 16 { smooth.append(distance) }
            }
        }
        distances.sort()
        smooth.sort()
        guard !distances.isEmpty, !smooth.isEmpty else { return (.nan, .nan, .nan, .nan, .nan) }
        return (distances.reduce(0, +) / Double(distances.count), distances[distances.count * 99 / 100], distances[distances.count - 1],
                smooth[smooth.count * 99 / 100], smooth[smooth.count - 1])
    }

    private static func writeJPEG(_ buffer: CVPixelBuffer, to url: URL, context: CIContext) {
        guard let p3 = CGColorSpace(name: CGColorSpace.displayP3) else { return }
        try? context.writeJPEGRepresentation(of: CIImage(cvPixelBuffer: buffer), to: url, colorSpace: p3)
    }
}
