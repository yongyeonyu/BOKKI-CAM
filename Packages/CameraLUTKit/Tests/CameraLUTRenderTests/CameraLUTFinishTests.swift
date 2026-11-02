import CameraContracts
import CameraLUTCore
import CoreGraphics
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Vision
import XCTest
@testable import CameraLUTRender

/// LUTFORM1101: the runtime finish is scale-free, bounded and skipped when it cannot be placed.
final class CameraLUTFinishTests: XCTestCase {
    private let contract = CameraImageColorContract(input: .sRGBSDR8Full, working: .sRGBSDR8Full,
                                                    output: .sRGBSDR8Full)

    func testVignetteDarkensCornersOnlyAndBloomKeepsMidGreyNearlyUnchanged() throws {
        let canvas = CGRect(x: 0, y: 0, width: 400, height: 300)
        let grey = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: canvas)
        let finished = CameraLUTFinish(vignette: 0.4, bloom: 0.3).apply(to: grey, canvas: canvas, amount: 1)
        let centre = try pixel(finished, at: CGPoint(x: 200, y: 150))
        let corner = try pixel(finished, at: CGPoint(x: 2, y: 2))
        XCTAssertEqual(centre, 0.5, accuracy: 0.03)
        XCTAssertLessThan(corner, centre - 0.08)
    }

    func testUnboundedCanvasAndZeroAmountLeaveTheImageAlone() throws {
        let canvas = CGRect(x: 0, y: 0, width: 64, height: 64)
        let grey = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5))
        let finish = CameraLUTFinish(vignette: 1)
        XCTAssertEqual(try pixel(finish.apply(to: grey, canvas: .infinite, amount: 1).cropped(to: canvas),
                                 at: CGPoint(x: 1, y: 1)), 0.5, accuracy: 0.01)
        XCTAssertEqual(try pixel(finish.apply(to: grey.cropped(to: canvas), canvas: canvas, amount: 0),
                                 at: CGPoint(x: 1, y: 1)), 0.5, accuracy: 0.01)
    }

    func testFinishLooksSameAtPreviewAndFullResolution() throws {
        let finish = CameraLUTFinish(vignette: 0.3, bloom: 0.3, halation: 0.3, paper: 0.6)
        func corner(_ size: CGFloat) throws -> Double {
            let canvas = CGRect(x: 0, y: 0, width: size, height: size * 0.75)
            let grey = CIImage(color: CIColor(red: 0.6, green: 0.6, blue: 0.6)).cropped(to: canvas)
            return try pixel(finish.apply(to: grey, canvas: canvas, amount: 1),
                             at: CGPoint(x: size * 0.1, y: size * 0.075), box: size * 0.02)
        }
        XCTAssertEqual(try corner(480), try corner(1920), accuracy: 0.03)
    }

    /// Writes before/after sheets for every bundled look on real photos when LUTFORM_RENDER_DIR is
    /// set (LUTS_DIR = ShotGuide/LUTs, PHOTOS_DIR = folder of JPEGs). Visual check only.
    func testRenderLookSheetsWhenRequested() throws {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["LUTFORM_RENDER_DIR"], let luts = env["LUTS_DIR"], let photos = env["PHOTOS_DIR"] else {
            throw XCTSkip("set LUTFORM_RENDER_DIR, LUTS_DIR and PHOTOS_DIR to render sheets")
        }
        let renderer = CameraLUTRenderer()
        let context = CIContext()
        let names = (try FileManager.default.contentsOfDirectory(atPath: photos)).filter { $0.hasSuffix(".jpg") }.sorted()
        for file in CameraLUTFinish.table.keys.sorted() {
            let stem = String(file.dropFirst("shotguide-".count))
            let text = try String(contentsOfFile: "\(luts)/\(stem).cube", encoding: .utf8)
            let lut = try CubeLUTParser().parse(text, identifier: file, name: stem, source: .builtIn)
            for photo in names {
                guard let source = CIImage(contentsOf: URL(fileURLWithPath: "\(photos)/\(photo)")) else { continue }
                let scale = 480 / max(source.extent.width, source.extent.height)
                let small = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                let graded = try renderer.filteredImage(small, lut: lut, intensity: 1, colorContract: contract)
                let url = URL(fileURLWithPath: "\(out)/\(stem)__\(photo).png")
                try context.writePNGRepresentation(of: graded, to: url, format: .RGBA8,
                                                   colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            }
        }
    }

    /// Halation adds warm light around a bright highlight and leaves a dark area alone.
    func testHalationWarmsAroundHighlights() throws {
        let canvas = CGRect(x: 0, y: 0, width: 300, height: 300)
        let dark = CIImage(color: CIColor(red: 0.1, green: 0.1, blue: 0.1)).cropped(to: canvas)
        let spot = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: CGRect(x: 140, y: 140, width: 20, height: 20))
        let scene = spot.composited(over: dark)
        let out = CameraLUTFinish(halation: 0.8).apply(to: scene, canvas: canvas, amount: 1)
        XCTAssertGreaterThan(try pixel(out, at: CGPoint(x: 164, y: 150)), try pixel(scene, at: CGPoint(x: 164, y: 150)) + 0.02)
        XCTAssertEqual(try pixel(out, at: CGPoint(x: 10, y: 10)), try pixel(scene, at: CGPoint(x: 10, y: 10)), accuracy: 0.01)
    }

    /// LUTFACE1101: a face region gets the look more lightly; outside the ellipse nothing changes.
    func testFaceGuardSoftensOnlyInsideTheFace() throws {
        let canvas = CGRect(x: 0, y: 0, width: 400, height: 400)
        let skin = CIImage(color: CIColor(red: 0.80, green: 0.60, blue: 0.48)).cropped(to: canvas)
        let text = (0..<(17 * 17 * 17)).map { i -> String in
            let r = Double(i % 17) / 16, g = Double((i / 17) % 17) / 16, b = Double(i / 289) / 16
            return "\(min(1, r * 1.3)) \(g * 0.7) \(b * 0.5)"            // strong orange push
        }.joined(separator: "\n")
        let lut = try CubeLUTParser().parse("LUT_3D_SIZE 17\n" + text, identifier: "shotguide-amsterdam_cross",
                                            name: "t", source: .builtIn)
        let renderer = CameraLUTRenderer()
        let face = CGRect(x: 0.35, y: 0.35, width: 0.3, height: 0.3)
        let plain = try renderer.filteredImage(skin, lut: lut, intensity: 1, colorContract: contract)
        let guarded = try renderer.filteredImage(skin, lut: lut, intensity: 1, colorContract: contract, faces: [face])
        // LUTFACE1102: a face that sits with its background keeps the look; one that stands out is corrected.
        let cube = try renderer.prepare(lut)
        let skinColor = SIMD3<Double>(0.80, 0.60, 0.48)
        let same = CameraLUTFaceColors(face: skinColor, background: skinColor)
        let apart = CameraLUTFaceColors(face: skinColor, background: SIMD3(0.20, 0.45, 0.85))
        XCTAssertEqual(CameraLUTFaceGuard.weight(colors: same, cube: cube, amount: 1), 0, accuracy: 0.001)
        XCTAssertEqual(CameraLUTFaceGuard.weight(colors: apart, cube: cube, amount: 1), 1, accuracy: 0.001)
        let unweighted = try renderer.filteredImage(skin, lut: lut, intensity: 1, colorContract: contract,
                                                    faces: [face], faceColors: same)
        XCTAssertEqual(try pixel(unweighted, at: CGPoint(x: 200, y: 200)), try pixel(plain, at: CGPoint(x: 200, y: 200)),
                       accuracy: 0.002)
        let original = try pixel(skin, at: CGPoint(x: 200, y: 200))
        XCTAssertLessThan(abs(try pixel(guarded, at: CGPoint(x: 200, y: 200)) - original),
                          abs(try pixel(plain, at: CGPoint(x: 200, y: 200)) - original))
        XCTAssertEqual(try pixel(guarded, at: CGPoint(x: 10, y: 10)), try pixel(plain, at: CGPoint(x: 10, y: 10)),
                       accuracy: 0.002)
    }

    /// Writes plain vs face-guarded renders of every guarded look on the selfies in FACE_PHOTOS_DIR.
    func testRenderFaceGuardSheetsWhenRequested() throws {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["LUTFORM_RENDER_DIR"], let luts = env["LUTS_DIR"], let photos = env["FACE_PHOTOS_DIR"] else {
            throw XCTSkip("set LUTFORM_RENDER_DIR, LUTS_DIR and FACE_PHOTOS_DIR")
        }
        let renderer = CameraLUTRenderer()
        let context = CIContext()
        for photo in try FileManager.default.contentsOfDirectory(atPath: photos).filter({ $0.hasSuffix(".jpg") }).sorted() {
            guard let source = CIImage(contentsOf: URL(fileURLWithPath: "\(photos)/\(photo)"),
                                       options: [.applyOrientationProperty: true]) else { continue }
            let scale = 480 / max(source.extent.width, source.extent.height)
            let small = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let request = VNDetectFaceRectanglesRequest()
            try VNImageRequestHandler(ciImage: small).perform([request])
            let faces = (request.results ?? []).map(\.boundingBox)
            print("FACES", photo, faces)
            for file in CameraLUTFaceGuard.strength.keys.sorted() {
                let stem = String(file.dropFirst("shotguide-".count))
                let text = try String(contentsOfFile: "\(luts)/\(stem).cube", encoding: .utf8)
                let lut = try CubeLUTParser().parse(text, identifier: file, name: stem, source: .builtIn)
                for (tag, list) in [("plain", [CGRect]()), ("face", faces)] {
                    let graded = try renderer.filteredImage(small, lut: lut, intensity: 1, colorContract: contract, faces: list)
                    try context.writePNGRepresentation(of: graded, to: URL(fileURLWithPath: "\(out)/\(stem)__\(tag)__\(photo).png"),
                                                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
                }
            }
        }
    }

    private func pixel(_ image: CIImage, at point: CGPoint, box: CGFloat = 2) throws -> Double {
        var rgba = [Float](repeating: 0, count: 4)
        let area = CGRect(x: point.x, y: point.y, width: box, height: box)
        let average = image.cropped(to: area).applyingFilter("CIAreaAverage", parameters: [
            kCIInputExtentKey: CIVector(cgRect: area)
        ])
        CIContext().render(average, toBitmap: &rgba, rowBytes: 16,
                           bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf,
                           colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return Double(rgba[0] + rgba[1] + rgba[2]) / 3
    }
}
