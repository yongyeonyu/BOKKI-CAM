@testable import CameraLUTRender
import CoreImage
import XCTest

/// ENGFILTER1202: what one slider step of the light effects costs, as BOKKI Filter draws them (a fresh effect value on
/// the same photo, rendered for the screen). Skipped unless `BOKKI_BENCH=1`:
/// `BOKKI_BENCH=1 swift test -c release -Xswiftc -enable-testing --package-path Packages/CameraLUTKit --filter CameraLightBenchmarkTests`
///
/// This Mac is shared and often loaded, so each case reports three numbers: wall time (median), the GPU kernel time
/// Core Image measures for the final render (`CIRenderInfo.kernelExecutionTime`, median) and the pixels its kernels
/// processed (exact, does not depend on load). Before and after run in turns so load falls on both alike.
final class CameraLightBenchmarkTests: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BOKKI_BENCH"] == "1", "set BOKKI_BENCH=1 to run")
    }

    private let context = CIContext(options: [.cacheIntermediates: false])

    /// A night street: a dark textured picture with lamps of several sizes and colours.
    static func nightScene(_ extent: CGRect) -> CIImage {
        let noise = CIFilter(name: "CIRandomGenerator")!.outputImage!
            .transformed(by: CGAffineTransform(scaleX: 9, y: 9))
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0.12, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0.1, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0.14, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: 0.03, y: 0.03, z: 0.05, w: 1)
            ])
        var scene = noise.cropped(to: extent)
        let short = min(extent.width, extent.height)
        for index in 0..<30 {
            let x = extent.minX + CGFloat((index * 37) % 100) / 100 * extent.width
            let y = extent.minY + CGFloat((index * 61) % 100) / 100 * extent.height
            let side = short * CGFloat([0.004, 0.008, 0.015, 0.03][index % 4])
            let colour = [CIColor(red: 1, green: 0.85, blue: 0.6), CIColor(red: 1, green: 0.3, blue: 0.2),
                          CIColor(red: 0.7, green: 0.9, blue: 1), CIColor(red: 1, green: 1, blue: 1)][index % 4]
            scene = CIImage(color: colour).cropped(to: CGRect(x: x, y: y, width: side, height: side)).composited(over: scene)
        }
        return scene.cropped(to: extent)
    }

    private struct Sample { var wall: Double; var kernel: Double; var pixels: Int }

    private func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }

    func testLightEffectSliderStep() throws {
        let space = CGColorSpace(name: CGColorSpace.displayP3)!
        for (name, extent) in [("preview_1440x1920", CGRect(x: 0, y: 0, width: 1440, height: 1920)),
                               ("photo_3024x4032", CGRect(x: 0, y: 0, width: 3024, height: 4032))] {
            // Held in a buffer, as the app holds its decoded photo.
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, Int(extent.width), Int(extent.height), kCVPixelFormatType_64RGBAHalf,
                                [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &buffer)
            let target = try XCTUnwrap(buffer)
            context.render(Self.nightScene(extent), to: target, bounds: extent, colorSpace: space)
            let photo = CIImage(cvPixelBuffer: target)
            let keep = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 300, height: 400))
                .composited(over: CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 600, height: 800)))
            let rowBytes = Int(extent.width) * 4
            var bytes = [UInt8](repeating: 0, count: rowBytes * Int(extent.height))
            /// The whole step: building the effect (with any read-back it makes) and rendering it for the screen.
            func step(_ make: () -> CIImage) -> Sample {
                bytes.withUnsafeMutableBytes { raw in
                    let began = ProcessInfo.processInfo.systemUptime
                    let image = make()
                    let destination = CIRenderDestination(bitmapData: raw.baseAddress!, width: Int(extent.width),
                                                          height: Int(extent.height), bytesPerRow: rowBytes, format: .RGBA8)
                    destination.colorSpace = space
                    let info = try? context.startTask(toRender: image, to: destination).waitUntilCompleted()
                    return Sample(wall: (ProcessInfo.processInfo.systemUptime - began) * 1_000,
                                  kernel: (info?.kernelExecutionTime ?? 0) * 1_000, pixels: info?.pixelsProcessed ?? 0)
                }
            }
            var turn = 0.0
            func next() -> Double { turn += 1; return turn.truncatingRemainder(dividingBy: 10) / 100 }
            func report(_ label: String, _ samples: [Sample]) {
                print(String(format: "BENCH %@_%@ wall %.2f ms, kernel %.2f ms, pixels %.2f M", name, label,
                             median(samples.map(\.wall)), median(samples.map(\.kernel)), Double(samples[0].pixels) / 1e6))
            }
            func pair(_ label: String, before: () -> CIImage, after: () -> CIImage) {
                var a: [Sample] = [], b: [Sample] = []
                _ = step(before); _ = step(after)
                for _ in 0..<11 {
                    autoreleasepool { a.append(step(before)) }
                    autoreleasepool { b.append(step(after)) }
                }
                report("\(label)_before", a)
                report("\(label)_after", b)
            }
            report("none", (0..<11).map { _ in step { photo } })
            pair("bokeh_balls", before: {
                CameraBokeh(size: 0.03 + next() * 0.05, intensity: 0.6).render(photo, canvas: extent, keep: nil, halving: false)
            }, after: {
                CameraBokeh(size: 0.03 + next() * 0.05, intensity: 0.6).render(photo, canvas: extent, keep: nil, halving: true)
            })
            pair("bokeh_star_balls", before: {
                CameraBokeh(size: 0.03 + next() * 0.05, shape: .star, intensity: 0.6).render(photo, canvas: extent, keep: nil, halving: false)
            }, after: {
                CameraBokeh(size: 0.03 + next() * 0.05, shape: .star, intensity: 0.6).render(photo, canvas: extent, keep: nil, halving: true)
            })
            pair("bokeh_background_blur", before: {
                CameraBokeh(size: 0, intensity: 0, backgroundBlur: 0.5 + next()).render(photo, canvas: extent, keep: keep, halving: false)
            }, after: {
                CameraBokeh(size: 0, intensity: 0, backgroundBlur: 0.5 + next()).render(photo, canvas: extent, keep: keep, halving: true)
            })
            let light = CameraLensFlare.default.light(in: photo, canvas: extent)
            pair("flare_auto", before: {
                CameraLensFlare(intensity: 0.5 + next()).apply(to: photo, canvas: extent)
            }, after: {
                CameraLensFlare(intensity: 0.5 + next()).apply(to: photo, canvas: extent, light: light)
            })
            let placedLight = CameraLensFlare(center: CGPoint(x: 0.3, y: 0.4)).light(in: photo, canvas: extent)
            pair("flare_placed", before: {
                CameraLensFlare(center: CGPoint(x: 0.3, y: 0.4), intensity: 0.5 + next()).apply(to: photo, canvas: extent)
            }, after: {
                CameraLensFlare(center: CGPoint(x: 0.3, y: 0.4), intensity: 0.5 + next()).apply(to: photo, canvas: extent, light: placedLight)
            })
            report("prism", (0..<11).map { _ in step { CameraPrism(intensity: 0.5 + next()).apply(to: photo, canvas: extent) } })
        }
    }
}
