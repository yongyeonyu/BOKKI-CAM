import CameraContracts
import CameraLUTCore
import CoreGraphics
import CoreImage
import XCTest
@testable import CameraLUTRender

/// SENSLUT1101: the sensor-driven corrections move only what they are meant to move.
final class CameraLUTSensorAdaptationTests: XCTestCase {
    private let contract = CameraImageColorContract(input: .sRGBSDR8Full, working: .sRGBSDR8Full,
                                                    output: .sRGBSDR8Full)

    private func warmLUT() throws -> CubeLUT {
        let text = (0..<(17 * 17 * 17)).map { i -> String in
            let r = Double(i % 17) / 16, g = Double((i / 17) % 17) / 16, b = Double(i / 289) / 16
            return "\(min(1, r + 0.08)) \(g) \(max(0, b - 0.08))"          // warms everything
        }.joined(separator: "\n")
        return try CubeLUTParser().parse("LUT_3D_SIZE 17\n" + text, identifier: "warm", name: "w", source: .builtIn)
    }

    func testUserCommentRoundTrip() {
        let context = CameraLUTSensorContext(iso: 1600, exposureSeconds: 1.0 / 30, colorTemperature: 3100)
        let comment = "BOKKI CAM;iOS 27;" + context.fields.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
            .joined(separator: ";")
        let parsed = CameraLUTSensorContext(userComment: comment)
        XCTAssertEqual(parsed?.iso, 1600)
        XCTAssertEqual(parsed?.colorTemperature, 3100)
        XCTAssertEqual(parsed?.exposureSeconds ?? 0, 1.0 / 30, accuracy: 0.000_01)
        XCTAssertNil(CameraLUTSensorContext(userComment: "BOKKI CAM;iOS 27;captureType=photo"))
    }

    func testWarmLookUnderTungstenGivesBackPartOfItsWarmth() throws {
        let canvas = CGRect(x: 0, y: 0, width: 64, height: 64)
        let grey = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: canvas)
        let renderer = CameraLUTRenderer()
        let lut = try warmLUT()
        func warmth(_ cct: Double?) throws -> Double {
            let out = try renderer.filteredImage(grey, lut: lut, intensity: 1, colorContract: contract,
                                                 sensor: CameraLUTSensorContext(colorTemperature: cct))
            let p = try pixel(out)
            return p[0] - p[2]
        }
        let daylight = try warmth(5600), tungsten = try warmth(2900)
        XCTAssertGreaterThan(daylight, 0.1)
        XCTAssertLessThan(tungsten, daylight * 0.6, "a warm look must not stack fully on warm light")
        XCTAssertGreaterThan(tungsten, 0, "the look keeps some of its character")
    }

    func testHighISOCalmsShadowColourOnly() throws {
        let canvas = CGRect(x: 0, y: 0, width: 64, height: 64)
        let renderer = CameraLUTRenderer()
        let lut = try warmLUT()
        func chroma(_ value: Double, iso: Double) throws -> Double {
            let source = CIImage(color: CIColor(red: value * 1.2, green: value, blue: value * 0.7)).cropped(to: canvas)
            let p = try pixel(try renderer.filteredImage(source, lut: lut, intensity: 1, colorContract: contract,
                                                         sensor: CameraLUTSensorContext(iso: iso)))
            return p.max()! - p.min()!
        }
        XCTAssertLessThan(try chroma(0.12, iso: 3200), try chroma(0.12, iso: 100) * 0.75)
        XCTAssertEqual(try chroma(0.7, iso: 3200), try chroma(0.7, iso: 100), accuracy: 0.01)
    }

    /// Writes a/b renders (no sensor vs given sensor) when SENS_RENDER_DIR, SENS_PHOTO, SENS_LUT,
    /// and SENS_ISO / SENS_CCT are set.
    func testRenderSensorSampleWhenRequested() throws {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["SENS_RENDER_DIR"], let photo = env["SENS_PHOTO"], let lutPath = env["SENS_LUT"],
              let source = CIImage(contentsOf: URL(fileURLWithPath: photo), options: [.applyOrientationProperty: true]) else {
            throw XCTSkip("set SENS_RENDER_DIR, SENS_PHOTO, SENS_LUT")
        }
        let stem = URL(fileURLWithPath: lutPath).deletingPathExtension().lastPathComponent
        let lut = try CubeLUTParser().parse(String(contentsOfFile: lutPath, encoding: .utf8),
                                            identifier: "shotguide-" + stem, name: stem, source: .builtIn)
        let scale = 640 / max(source.extent.width, source.extent.height)
        let small = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let sensor = CameraLUTSensorContext(iso: env["SENS_ISO"].flatMap(Double.init),
                                            colorTemperature: env["SENS_CCT"].flatMap(Double.init))
        let context = CIContext()
        for (tag, s) in [("off", CameraLUTSensorContext?.none), ("on", sensor)] {
            let image = try CameraLUTRenderer().filteredImage(small, lut: lut, intensity: 1, colorContract: contract, sensor: s)
            try context.writePNGRepresentation(of: image, to: URL(fileURLWithPath: "\(out)/\(env["SENS_TAG"] ?? stem)_\(tag).png"),
                                               format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        }
    }

    private func pixel(_ image: CIImage) throws -> [Double] {
        var rgba = [Float](repeating: 0, count: 4)
        CIContext().render(image.cropped(to: CGRect(x: 10, y: 10, width: 1, height: 1))
            .transformed(by: CGAffineTransform(translationX: -10, y: -10)),
                           toBitmap: &rgba, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                           format: .RGBAf, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return rgba.prefix(3).map(Double.init)
    }
}
