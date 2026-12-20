import CameraContracts
import CameraLUTCore
import CoreImage
import XCTest
@testable import CameraLUTRender

final class CameraAdaptiveLookTests: XCTestCase {
    let context = CIContext(options: [.cacheIntermediates: false])
    let space = CGColorSpace(name: CGColorSpace.displayP3)!
    let rect = CGRect(x: 0, y: 0, width: 128, height: 64)

    func scene(_ exposure: Int) -> CIImage {
        var data = [UInt8]()
        for y in 0..<64 {
            for x in 0..<128 {
                let l = (x * 2 + exposure)
                let v = y < 32 ? l : 60 + exposure
                let warm = (y % 16 < 8 ? x % 40 : 0)
                data += [UInt8(clamping: v + warm), UInt8(clamping: v), UInt8(clamping: v - warm), 255]
            }
        }
        return CIImage(bitmapData: Data(data), bytesPerRow: 512, size: rect.size, format: .RGBA8, colorSpace: space)
    }

    func pixels(_ image: CIImage) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 128 * 64 * 4)
        context.render(image, toBitmap: &bytes, rowBytes: 512, bounds: rect, format: .RGBA8, colorSpace: space)
        return bytes
    }

    func delta(_ a: [UInt8], _ b: [UInt8]) -> Int {
        zip(a,b).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) }
    }

    func testMovieMatchingProtectsBlackWhiteAndZero() {
        let input = scene(0)
        XCTAssertEqual(pixels(input), pixels(CameraAdaptiveLook.matchMovie(input, amount: 0)))
        for color in [CIColor.black, CIColor.white] {
            let patch = CIImage(color: color).cropped(to: rect)
            XCTAssertEqual(pixels(patch), pixels(CameraAdaptiveLook.matchMovie(patch, amount: 1)))
        }
        let mid = CIImage(color: CIColor(red: 0.6, green: 0.6, blue: 0.6)).cropped(to: rect)
        let output = pixels(CameraAdaptiveLook.matchMovie(mid, amount: 0.8))
        XCTAssertLessThan(output[0], pixels(mid)[0])
        XCTAssertEqual(output[0], output[1])
        XCTAssertEqual(output[1], output[2])
    }

    func testSeoulRespondsToSurroundingLight() throws {
        let center = CIImage(color: CIColor(red: 0.32, green: 0.32, blue: 0.32))
            .cropped(to: CGRect(x: 48, y: 16, width: 32, height: 32))
        func sample(_ light: CIColor) -> UInt8 {
            let input = center.composited(over: CIImage(color: light).cropped(to: rect))
            let output = CameraAdaptiveLook.apply(input, source: input, id: "shotguide-summer_platform", amount: 1)
            return pixels(output)[(32 * 128 + 64) * 4]
        }
        XCTAssertGreaterThan(sample(.black), sample(.white))
    }

    func testPhotoMovieAgreement() throws {
        let root = (0..<5).reduce(URL(fileURLWithPath: #filePath)) { path, _ in path.deletingLastPathComponent() }
        let cubes = CameraLUTPresets.load(cubesIn: root.appendingPathComponent("ShotGuide/LUTs"), onSkipped: nil)
        let photo = CameraLUTRenderer(), video = CameraLUTRenderer()
        let hdr = CameraImageColorContract(input: .rec2020HLG10Video, working: .rec2020HLG10Video, output: .rec2020HLG10Video)
        for name in ["summer_platform", "otaru_snow", "jeonju_table", "golden_years_film", "tokyo_street"] {
            let lut = try XCTUnwrap(cubes.first { $0.descriptor.identifier == "shotguide-" + name })
            let prepared = try video.prepare(lut)
            let image = scene(0)
            for amount in [0.0, 0.8, 1.0] {
                func frame(_ source: CIImage) throws -> [UInt8] {
                    pixels(try video.filteredImage(source, lut: lut, intensity: amount, preparedCube: prepared,
                        canvas: source.extent, includesCorrection: false, division: .off, adaptiveLook: true))
                }
                let still = pixels(try photo.filteredImage(image, lut: lut, intensity: amount, includesCorrection: false, adaptiveLook: true))
                let old = pixels(try photo.filteredImage(image, lut: lut, intensity: amount, includesCorrection: false))
                let movie = try frame(image)
                let clamped = try video.filteredImage(image.clampedToExtent(), lut: lut, intensity: amount,
                    preparedCube: prepared, canvas: rect, recipeTable: .required, includesCorrection: false,
                    division: .off, adaptiveLook: true)
                XCTAssertLessThanOrEqual(delta(still,pixels(clamped.cropped(to: rect))), 1)
                let changed = delta(old, still)
                let step = try delta(movie, frame(scene(1)))
                let repeatError = try delta(movie, frame(image))
                print("ADAPT1218", name, amount, "photo/movie", delta(still,movie), "old/new", changed, "repeat", repeatError, "step", step)
                XCTAssertEqual(delta(still,movie), 0)
                XCTAssertEqual(repeatError, 0)
                if amount == 0 { XCTAssertEqual(delta(still,pixels(image)), 0) }
                else { XCTAssertGreaterThan(changed, 0) }
                for enabled in [false,true] {
                    let contract: CameraImageColorContract = enabled ? hdr : .displayP3SDR
                    let reference = try photo.filteredImage(image, lut: lut, intensity: amount, colorContract: contract)
                    let candidate = try photo.filteredImage(image, lut: lut, intensity: amount, colorContract: contract, adaptiveLook: enabled)
                    XCTAssertEqual(delta(pixels(reference),pixels(candidate)), 0)
                }
                let previousStep = try delta(old,pixels(photo.filteredImage(scene(1), lut: lut, intensity: amount, includesCorrection: false)))
                XCTAssertLessThanOrEqual(step, previousStep + 2)
            }
        }
    }
}
