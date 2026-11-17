import CameraContracts
import CameraLUTCore
import CoreGraphics
import CoreImage
import XCTest
@testable import CameraLUTRender

/// HDRCUBE1116: a look keeps HDR highlights above 1 and colours outside sRGB; SDR inside the cube's
/// gamut renders as it did before the fix.
final class CameraLUTCubeRangeTests: XCTestCase {
    private var bundledCubes: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("ShotGuide/LUTs", isDirectory: true)
    }

    private func gap(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        max(abs(a.x - b.x), abs(a.y - b.y), abs(a.z - b.z))
    }

    private let linearSRGB = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    private func cubeFiles() throws -> [(name: String, lut: CubeLUT)] {
        let urls = try FileManager.default.contentsOfDirectory(at: bundledCubes, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == CubeLUTBinary.fileExtension }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertGreaterThan(urls.count, 20)
        return try urls.map { url in
            let name = url.deletingPathExtension().lastPathComponent
            return (name, try CubeLUTBinary.decode(try Data(contentsOf: url), identifier: "shotguide-\(name)",
                                                   name: name, source: .builtIn))
        }
    }

    private func image(_ colors: [SIMD3<Float>], colorSpace: CGColorSpace) -> CIImage {
        var data = [Float]()
        for c in colors { data += [c.x, c.y, c.z, 1] }
        return CIImage(bitmapData: data.withUnsafeBytes { Data($0) }, bytesPerRow: colors.count * 16,
                       size: CGSize(width: colors.count, height: 1), format: .RGBAf, colorSpace: colorSpace)
    }

    private func renderFloat(_ image: CIImage, _ context: CIContext, colorSpace: CGColorSpace) -> [SIMD3<Float>] {
        let width = Int(image.extent.width)
        var out = [Float](repeating: 0, count: width * 4)
        out.withUnsafeMutableBytes {
            context.render(image, toBitmap: $0.baseAddress!, rowBytes: width * 16, bounds: image.extent,
                           format: .RGBAf, colorSpace: colorSpace)
        }
        return (0..<width).map { SIMD3(out[$0 * 4], out[$0 * 4 + 1], out[$0 * 4 + 2]) }
    }

    private func render8(_ image: CIImage, _ context: CIContext) -> [UInt8] {
        let width = Int(image.extent.width)
        var out = [UInt8](repeating: 0, count: width * 4)
        out.withUnsafeMutableBytes {
            context.render(image, toBitmap: $0.baseAddress!, rowBytes: width * 4, bounds: image.extent,
                           format: .RGBA8, colorSpace: sRGB)
        }
        return out
    }

    /// Every 0…1 sRGB colour on a 17-step grid, plus a fine grey ramp.
    private var sdrColors: [SIMD3<Float>] {
        var colors = [SIMD3<Float>]()
        let n = 17
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            colors.append(SIMD3(Float(r), Float(g), Float(b)) / Float(n - 1))
        } } }
        for i in 0...255 { colors.append(SIMD3(repeating: Float(i) / 255)) }
        return colors
    }

    // MARK: SDR regression

    func testSDRMatchesTheClippedCubeForEveryBundledCube() throws {
        let contexts: [(String, CIContext)] = [
            ("default", CIContext(options: [.cacheIntermediates: false])),
            ("half", CIContext(options: [.cacheIntermediates: false, .workingFormat: CIFormat.RGBAh])),
            ("linearP3", CIContext(options: [.cacheIntermediates: false,
                                             .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!]))
        ]
        let colors = sdrColors
        let input = image(colors, colorSpace: sRGB)
        let renderer = CameraLUTRenderer()
        let cubes = try cubeFiles()
        var summary: [String: (bytes: Int, largest: Int, drift: Float)] = [:]
        for (name, lut) in cubes {
            let prepared = try renderer.prepare(lut)
            let old = try CameraLUTRenderer.clippedCubeStage(input, cube: prepared)
            let new = try CameraLUTRenderer.cubeStage(input, cube: prepared)
            for (label, context) in contexts {
                let oldBytes = render8(old, context), newBytes = render8(new, context)
                let differing = zip(oldBytes, newBytes).filter { $0 != $1 }.count
                let largest = zip(oldBytes, newBytes).map { abs(Int($0) - Int($1)) }.max() ?? 0
                // Float noise of the extra colour-space round trip (about 1e-7) moves a value that sits exactly
                // on a half step of 8 bits (e.g. 114.5/255) by one level: a handful of bytes, never two levels.
                XCTAssertLessThanOrEqual(largest, 1, "\(name) \(label)")
                XCTAssertLessThanOrEqual(differing, oldBytes.count / 1000, "\(name) \(label): \(differing) bytes differ")
                let drift = zip(renderFloat(old, context, colorSpace: linearSRGB), renderFloat(new, context, colorSpace: linearSRGB))
                    .map { gap($0, $1) }.max() ?? 0
                XCTAssertLessThan(drift, label == "default" ? 1e-5 : 2e-3, "\(name) \(label)")
                let entry = summary[label] ?? (0, 0, 0)
                summary[label] = (entry.bytes + differing, max(entry.largest, largest), max(entry.drift, drift))
            }
        }
        for (label, entry) in summary.sorted(by: { $0.key < $1.key }) {
            print("HDRCUBE1116 SDR \(label): \(cubes.count) cubes x \(colors.count * 4) bytes, \(entry.bytes) differ, "
                  + "largest \(entry.largest) level, float \(entry.drift)")
        }
    }

    func testIdentityCubeReturnsHDRAndWideGamutUnchanged() throws {
        let renderer = CameraLUTRenderer()
        let prepared = try renderer.prepare(LUTCatalog.identity3D(size: 17, identifier: "probe"))
        let colors: [SIMD3<Float>] = [[2, 2, 2], [4, 1, 0.5], [-0.2249, 1.0421, -0.0786], [1.6605, -0.1246, -0.0182], [0.3, 0.4, 0.5]]
        let output = renderFloat(try CameraLUTRenderer.cubeStage(image(colors, colorSpace: linearSRGB), cube: prepared),
                                 CIContext(), colorSpace: linearSRGB)
        // Half-float intermediates: about 1e-3 of the value.
        for (a, b) in zip(colors, output) { XCTAssertLessThan(gap(a, b), 2e-3 * max(1, a.max()), "\(a) → \(b)") }
    }

    // MARK: HDR

    /// Seoul (`summer_platform`) used to turn 2× SDR white into about 0.94.
    func testSeoulKeepsHighlightsAboveOne() throws {
        let lut = try XCTUnwrap(cubeFiles().first { $0.name == "summer_platform" }).lut
        let renderer = CameraLUTRenderer()
        let prepared = try renderer.prepare(lut)
        let input = image([[1, 1, 1], [2, 2, 2], [4, 4, 4]], colorSpace: linearSRGB)
        let context = CIContext()
        let old = renderFloat(try CameraLUTRenderer.clippedCubeStage(input, cube: prepared), context, colorSpace: linearSRGB)
        let new = renderFloat(try CameraLUTRenderer.cubeStage(input, cube: prepared), context, colorSpace: linearSRGB)
        XCTAssertLessThan(old[1].max(), 1.0, "the clipped cube no longer clips; the test lost its point")
        XCTAssertGreaterThan(new[1].max(), 1.0)
        XCTAssertGreaterThan(new[2].max(), new[1].max() * 1.9)
        XCTAssertLessThan(gap(new[1], new[0] * 2), 4e-3)

        // Display P3 green keeps its negative red in linear sRGB; the clipped cube cut it to sRGB.
        let green = image([[-0.2249, 1.0421, -0.0786] * 0.6], colorSpace: linearSRGB)
        let clippedGreen = renderFloat(try CameraLUTRenderer.clippedCubeStage(green, cube: prepared), context, colorSpace: linearSRGB)[0]
        let keptGreen = renderFloat(try CameraLUTRenderer.cubeStage(green, cube: prepared), context, colorSpace: linearSRGB)[0]
        XCTAssertGreaterThanOrEqual(clippedGreen.min(), -0.001)
        XCTAssertLessThan(keptGreen.min(), -0.05)
    }

    private let hdrContract = CameraImageColorContract(
        input: .rec2020HLG10Video, working: .rec2020HLG10Video, output: .rec2020HLG10Video)

    /// Every listed look through the whole `filteredImage`: highlights stay above 1 and grow with the
    /// input, and Display P3 / Rec.2020 primaries stay outside sRGB unless the look takes the colour out.
    func testEveryLookKeepsHDRHighlightsAndWideGamut() throws {
        let looks = CameraLUTPresets.load(cubesIn: bundledCubes, onSkipped: nil).filter { $0.descriptor.identifier.hasPrefix("shotguide-") }
        XCTAssertGreaterThan(looks.count, 20)
        let p3Green: SIMD3<Float> = [-0.2249, 1.0421, -0.0786] * 0.6
        let rec2020Red: SIMD3<Float> = [1.6605, -0.1246, -0.0182] * 0.6
        let input = image([[1, 1, 1], [2, 2, 2], [4, 4, 4], p3Green, rec2020Red], colorSpace: linearSRGB)
        let context = CIContext()
        let renderer = CameraLUTRenderer()
        var report: [String] = []
        for lut in looks {
            let graded = try renderer.filteredImage(input, lut: lut, intensity: 1, colorContract: hdrContract,
                                                    canvas: input.extent, includesFinish: false)
            let out = renderFloat(graded, context, colorSpace: linearSRGB)
            let id = lut.descriptor.identifier
            report.append("\(id): 1×=\(out[0]) 2×=\(out[1]) 4×=\(out[2]) p3G=\(out[3]) r2020=\(out[4])")
            // A look that turns white to black (an inverted one) has no highlight to keep.
            let white = out[0].max()
            if white > 0.05 {
                if white > 0.5 { XCTAssertGreaterThan(out[1].max(), 1.0, "\(id) clips 2× white: \(out[1])") }
                XCTAssertGreaterThan(out[1].max(), white * 1.8, "\(id) flattens 2× white: \(out[1])")
                XCTAssertGreaterThan(out[2].max(), out[1].max() * 1.5, "\(id) flattens 4× white: \(out[2])")
            }
            // The part outside sRGB still reaches the output unless the look takes the colour out: the clipped
            // cube gave every input beyond the sRGB edge the edge's value.
            let edge = image([[0, 1.0421, 0] * 0.6, [1.6605, 0, 0] * 0.6], colorSpace: linearSRGB)
            let atEdge = renderFloat(try renderer.filteredImage(edge, lut: lut, intensity: 1, colorContract: hdrContract,
                                                                canvas: edge.extent, includesFinish: false),
                                     context, colorSpace: linearSRGB)
            for (index, color) in [(3, "P3 green"), (4, "Rec.2020 red")] where out[index].max() - out[index].min() > 0.15 {
                XCTAssertGreaterThan(gap(out[index], atEdge[index - 3]), 0.01,
                                     "\(id) renders \(color) as its sRGB edge: \(out[index]) vs \(atEdge[index - 3])")
            }
        }
        print(report.joined(separator: "\n"))
    }
}
